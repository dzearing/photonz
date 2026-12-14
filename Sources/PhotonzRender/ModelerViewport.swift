import AppKit
import CoreGraphics
import Foundation
import PhotonzCore
import SceneKit

// MARK: - The modelling view's model, as its display mode draws it
//
// What the modelling view's SceneKit picture holds for the model itself
// (`ModelerDisplay`): the faces as each mode draws them, the edges facing the
// eye, and the hidden edges dashed. Built here, out of the app, so the cost of
// orbiting a big model in each mode is measured (`ModelerViewportPerfTests`)
// on exactly what the view draws.
//
// How hidden edges are told from visible ones, with no work on the CPU per
// frame: the dashed copy of every edge is drawn first over everything; the
// faces then go into depth alone, unseen; the whole edges are drawn last with
// the depth test, so only the ones nothing stands in front of come out whole
// over their own dashes. Faces sit a hair behind their own edges so an edge is
// never half hidden by the face it bounds.

public enum ModelerViewport {

    /// What a modelled solid wears and shows, face by face, for Textured.
    public struct Dress: Equatable {
        public var worn: [ModelWorn]
        public var pictures: [String: CGImage]

        public init(worn: [ModelWorn] = [], pictures: [String: CGImage] = [:]) {
            self.worn = worn
            self.pictures = pictures
        }

        public static func == (a: Dress, b: Dress) -> Bool {
            a.worn == b.worn && a.pictures.count == b.pictures.count
                && a.pictures.allSatisfy { key, image in b.pictures[key] === image }
        }
    }

    /// How to draw the model.
    public struct Look: Equatable {
        public var display: ModelerDisplay
        public var showsEdges: Bool
        public var colourHex: String
        /// The faces tinted with the accent: the one under the push-pull, or
        /// every face Select has picked.
        public var lit: Set<Int>
        public var dress: Dress
        /// The view's dark ground (light edges) or light one (dark edges).
        public var dark: Bool

        public init(display: ModelerDisplay, showsEdges: Bool = true, colourHex: String, lit: Set<Int> = [],
                    dress: Dress = Dress(), dark: Bool) {
            self.display = display
            self.showsEdges = showsEdges
            self.colourHex = colourHex
            self.lit = lit
            self.dress = dress
            self.dark = dark
        }

        /// Edges facing the eye: light on the dark ground, near black on the
        /// light one in Wireframe and X-ray; dark against the faces otherwise.
        public var edgeColour: NSColor {
            if display.showsHiddenEdges {
                return dark ? NSColor(srgbRed: 0.91, green: 0.92, blue: 0.945, alpha: 1) : NSColor(white: 0.1, alpha: 1)
            }
            return dark ? NSColor(white: 0.05, alpha: 1) : NSColor(white: 0.12, alpha: 1)
        }

        /// Hidden edges: the visible ones' colour, dimmed (the mock's 38 per
        /// cent).
        public var hiddenColour: NSColor { edgeColour.withAlphaComponent(dark ? 0.4 : 0.36) }
    }

    /// The order things are drawn in (`renderingOrder`).
    public enum Order {
        public static let seeThrough = 10
        public static let hidden = 15
        public static let depth = 18
        public static let edges = 20
        public static let onTop = 100
    }

    /// The model drawn: its faces (nil in Wireframe), its faces in depth
    /// alone (Wireframe and X-ray), its whole edges (when they show), and the
    /// edges as runs of points, for `hiddenEdges`.
    public struct Model {
        public var faces: SCNNode?
        public var depth: SCNNode?
        public var edges: SCNNode?
        public var runs: [[Vec3]]
        /// The triangles drawn, for a reading of the cost.
        public var triangles: Int
    }

    /// A body cut into what is drawn: its triangles and its edges as runs
    /// of points. Worked out once per body, so switching modes or lighting
    /// a face under the pointer never cuts it again.
    public struct Shape: Sendable {
        public let mesh: PrimitiveMesh
        public let runs: [[Vec3]]
        /// The corners as SceneKit takes them, worked out once: moved a hair
        /// in from their faces (`nudge`) and as they are, with normals and
        /// texture coordinates.
        let nudged: [SCNVector3]
        let exact: [SCNVector3]
        let normals: [SCNVector3]
        let uvs: [CGPoint]
        /// Every face's triangles in one list, for the modes that draw all
        /// faces alike.
        let all: [UInt32]

        public init(_ body: ModelerBody) {
            self.init(mesh: body.mesh(detail: .standard), runs: body.edgeLines(detail: .standard))
        }

        public init(mesh: PrimitiveMesh, runs: [[Vec3]]) {
            self.mesh = mesh
            self.runs = runs
            let e = mesh.extent
            let nudge = Float(max(Double(max(e.x, e.y, e.z)) * 0.0008, 1e-4))
            nudged = zip(mesh.positions, mesh.normals).map { p, n in
                let q = p - n * nudge
                return SCNVector3(q.x, q.y, q.z)
            }
            exact = mesh.positions.map { SCNVector3($0.x, $0.y, $0.z) }
            normals = mesh.normals.map { SCNVector3($0.x, $0.y, $0.z) }
            uvs = mesh.uvs.count == mesh.positions.count
                ? mesh.uvs.map { CGPoint(x: CGFloat($0.x), y: CGFloat(1 - $0.y)) } : []
            all = mesh.surfaces.flatMap(\.indices)
        }

        func sources(nudged: Bool, uvs: Bool = false) -> [SCNGeometrySource] {
            var out = [SCNGeometrySource(vertices: nudged ? self.nudged : exact), SCNGeometrySource(normals: normals)]
            if uvs, !self.uvs.isEmpty { out.append(SCNGeometrySource(textureCoordinates: self.uvs)) }
            return out
        }

        /// The faces in one element per thing they wear (`key`), in the
        /// order each first appears: 20,000 faces are a handful of draws,
        /// not 20,000. Where every face wears the same, the one list.
        func grouped<Key: Hashable>(by key: (String) -> Key) -> [(Key, SCNGeometryElement)] {
            var order: [Key] = []
            var indices: [Key: [UInt32]] = [:]
            for surface in mesh.surfaces where !surface.indices.isEmpty {
                let k = key(surface.name)
                if indices[k] == nil {
                    order.append(k)
                    indices[k] = []
                }
            }
            if order.count == 1, let only = order.first {
                return [(only, SCNGeometryElement(indices: all, primitiveType: .triangles))]
            }
            for surface in mesh.surfaces where !surface.indices.isEmpty {
                indices[key(surface.name), default: []] += surface.indices
            }
            return order.map { ($0, SCNGeometryElement(indices: indices[$0] ?? [], primitiveType: .triangles)) }
        }
    }

    public static func model(_ shape: Shape, look: Look) -> Model {
        let runs = shape.runs
        var made = Model(faces: nil, depth: nil, edges: nil, runs: runs, triangles: shape.mesh.triangleCount)
        guard !shape.mesh.positions.isEmpty else { return made }
        switch look.display {
        case .shaded:
            made.faces = shadedFaces(shape, colourHex: look.colourHex, lit: look.lit)
        case .textured:
            made.faces = texturedFaces(shape, colourHex: look.colourHex, lit: look.lit, dress: look.dress)
        case .xray:
            made.faces = seeThroughFaces(shape, colourHex: look.colourHex, lit: look.lit, dark: look.dark)
            made.depth = depthFaces(shape)
        case .wireframe:
            made.depth = depthFaces(shape)
        }
        if look.display.drawsEdges(showEdges: look.showsEdges), let node = lines(runs, colour: look.edgeColour) {
            node.renderingOrder = Order.edges
            made.edges = node
        }
        return made
    }

    /// The hidden edges: every edge cut into dashes about a hundredth of the
    /// camera's distance long, dimmed, drawn whatever stands in front of it.
    public static func hiddenEdges(_ runs: [[Vec3]], look: Look, distance: Double) -> SCNNode? {
        let dashes = ModelerDisplay.dashes(runs, length: max(distance * 0.009, 0.002))
        guard let node = lines(dashes, colour: look.hiddenColour, onTop: true) else { return nil }
        node.renderingOrder = Order.hidden
        return node
    }

    // MARK: Parts

    public static func colour(_ hex: String) -> NSColor {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return NSColor(white: 0.85, alpha: 1) }
        return NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                       blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    /// A flat colour, lit by nothing; `onTop` draws over whatever is there.
    public static func flat(_ colour: NSColor, onTop: Bool = false) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = colour
        m.isDoubleSided = true
        if onTop {
            m.readsFromDepthBuffer = false
            m.writesToDepthBuffer = false
        }
        return m
    }

    /// Runs of points as lines.
    public static func lines(_ runs: [[Vec3]], colour: NSColor, onTop: Bool = false) -> SCNNode? {
        var vertices: [SCNVector3] = []
        var indices: [UInt32] = []
        for run in runs where run.count > 1 {
            let start = UInt32(vertices.count)
            vertices += run.map { SCNVector3($0.x, $0.y, $0.z) }
            for i in 0..<(run.count - 1) { indices += [start + UInt32(i), start + UInt32(i + 1)] }
        }
        guard !indices.isEmpty else { return nil }
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices)],
                                   elements: [SCNGeometryElement(indices: indices, primitiveType: .line)])
        geometry.firstMaterial = flat(colour, onTop: onTop)
        let node = SCNNode(geometry: geometry)
        if onTop { node.renderingOrder = Order.onTop }
        return node
    }

    static func isLit(_ name: String, _ lit: Set<Int>) -> Bool {
        name.hasPrefix("Face") && Int(name.dropFirst(4)).map(lit.contains) == true
    }

    /// Plain lit solid: the faces in the model's colour, the face `lit`
    /// tinted with the accent.
    static func shadedFaces(_ shape: Shape, colourHex: String, lit: Set<Int>) -> SCNNode {
        let base = SCNMaterial()
        base.lightingModel = .lambert
        base.diffuse.contents = colour(colourHex)
        base.isDoubleSided = true
        let picked = SCNMaterial()
        picked.lightingModel = .lambert
        picked.diffuse.contents = colour(colourHex).blended(withFraction: 0.45, of: .controlAccentColor)
        picked.isDoubleSided = true
        let parts = shape.grouped { isLit($0, lit) }
        let geometry = SCNGeometry(sources: shape.sources(nudged: true), elements: parts.map(\.1))
        geometry.materials = parts.map { $0.0 ? picked : base }
        return SCNNode(geometry: geometry)
    }

    /// Each face in what it wears, the way the real-light picture dresses it
    /// (`ModelRenderer.wear`): the model's colour, a real material's colour,
    /// polish, metal and coat, or a picture shining on it, under the studio
    /// room the canvas's model is lit by.
    static func texturedFaces(_ shape: Shape, colourHex: String, lit: Set<Int>, dress: Dress) -> SCNNode {
        // Faces that wear the same thing are one draw: by their picture's
        // face (each picture is its own), else by their material, and the
        // lit face apart.
        struct Wearing: Hashable {
            var picture: String?
            var material: NaturalMaterial?
            var lit: Bool
        }
        let whole = dress.worn.first { $0.surface == nil }?.material
        let parts = shape.grouped { name in
            Wearing(picture: dress.pictures[name] == nil ? nil : name,
                    material: dress.worn.first(where: { $0.surface == name })?.material ?? whole,
                    lit: isLit(name, lit))
        }
        let geometry = SCNGeometry(sources: shape.sources(nudged: true, uvs: true), elements: parts.map(\.1))
        geometry.materials = parts.map { wearing, _ in
            let material = SCNMaterial()
            material.lightingModel = .physicallyBased
            material.diffuse.contents = colour(colourHex)
            material.roughness.contents = 0.55
            material.metalness.contents = 0
            material.isDoubleSided = true
            if let name = wearing.picture, let picture = dress.pictures[name] {
                material.name = name
                material.diffuse.contents = CGColor(gray: 0, alpha: 1)
                material.emission.contents = picture
                ModelRenderer.filtersAsAScreen(material.emission)
                material.roughness.contents = 0.2
            } else if let wears = wearing.material {
                ModelRenderer.wear(wears, on: material)
            }
            if wearing.lit, wearing.picture != nil {
                material.multiply.contents = NSColor.white.blended(withFraction: 0.45, of: .controlAccentColor)
            } else if wearing.lit {
                // The face under the push-pull glows with the accent over
                // whatever it wears, as Shaded tints it.
                material.emission.contents = NSColor.controlAccentColor.withAlphaComponent(1)
                material.emission.intensity = 0.45
            }
            return material
        }
        return SCNNode(geometry: geometry)
    }

    /// X-ray: every face, front and back, a faint veil of the model's colour
    /// that hides nothing; the face `lit` a stronger veil of the accent.
    static func seeThroughFaces(_ shape: Shape, colourHex: String, lit: Set<Int>, dark: Bool) -> SCNNode {
        func veil(_ colour: NSColor, _ alpha: CGFloat) -> SCNMaterial {
            let m = SCNMaterial()
            m.lightingModel = .constant
            m.diffuse.contents = colour
            m.transparency = alpha
            m.isDoubleSided = true
            m.writesToDepthBuffer = false
            m.blendMode = .alpha
            return m
        }
        // A ray through a box crosses two to four faces, so each is a thin
        // veil: the mock's 16 per cent comes out over a front and a back.
        let base = veil(colour(colourHex), dark ? 0.08 : 0.11)
        let picked = veil(.controlAccentColor, 0.28)
        let parts = shape.grouped { isLit($0, lit) }
        let geometry = SCNGeometry(sources: shape.sources(nudged: false), elements: parts.map(\.1))
        geometry.materials = parts.map { $0.0 ? picked : base }
        let node = SCNNode(geometry: geometry)
        node.renderingOrder = Order.seeThrough
        return node
    }

    /// The faces drawn into depth alone: unseen, they hide the edges behind
    /// them from the whole-edge pass, so those show only as dashes.
    static func depthFaces(_ shape: Shape) -> SCNNode {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.colorBufferWriteMask = []
        m.isDoubleSided = true
        let geometry = SCNGeometry(sources: shape.sources(nudged: true),
                                   elements: shape.grouped { _ in true }.map(\.1))
        geometry.materials = [m]
        let node = SCNNode(geometry: geometry)
        node.renderingOrder = Order.depth
        return node
    }
}

// MARK: Four viewports, one scene

extension ModelerViewport {

    /// Which viewports draw a node. The viewports share one scene; each
    /// one's camera draws only the nodes whose category it carries
    /// (`SCNCamera.categoryBitMask`), so one model drawn in Wireframe and
    /// once Shaded serves four views without cutting the body four times.
    public enum Category {
        /// Every viewport: what is being drawn, snap guides.
        public static let shared = 1
        /// What the key light lights and shadows: the model's faces and the
        /// floor its shadow falls on.
        public static let castsShadow = 2
        /// One drawing of the model (`ModelerViewSettings.drawings`), 0 to 3.
        public static func drawing(_ slot: Int) -> Int { 1 << (4 + min(max(slot, 0), 3)) }
        public static let grid = 1 << 8
        public static let axes = 1 << 9
        public static let floor = 1 << 10
        public static let hiddenEdges = 1 << 11
        /// The blueprints viewport `pane` (0 to 3) shows (`ModelerBlueprint`):
        /// a blueprint's node carries the bit of every viewport showing it.
        public static func blueprint(_ pane: Int) -> Int { 1 << (12 + min(max(pane, 0), 3)) }
    }

    /// Puts `node` and everything under it in `category` alone.
    public static func setCategory(_ node: SCNNode, _ category: Int) {
        node.categoryBitMask = category
        for child in node.childNodes { setCategory(child, category) }
    }

    /// Puts a drawing of the model (`model`) in its slot's category, the
    /// faces in the key light's too.
    public static func categorize(_ made: Model, slot: Int) {
        let bit = Category.drawing(slot)
        if let faces = made.faces { setCategory(faces, bit | Category.castsShadow) }
        if let depth = made.depth { setCategory(depth, bit) }
        if let edges = made.edges { setCategory(edges, bit) }
    }

    /// What viewport `pane`'s camera draws: everything shared, its drawing
    /// of the model, and what its Show rows and display mode put round it.
    /// The shadow's floor only with the eye above the ground, where it
    /// would otherwise hide the model.
    public static func cameraCategories(slot: Int, pane: ModelerPane, eyeAboveGround: Bool) -> Int {
        var mask = Category.shared | Category.drawing(slot)
        if pane.showsGrid { mask |= Category.grid }
        if pane.showsAxes { mask |= Category.axes }
        if pane.display.showsHiddenEdges { mask |= Category.hiddenEdges }
        if pane.showsGroundShadow, pane.display.drawsFaces, !pane.display.facesSeeThrough, eyeAboveGround {
            mask |= Category.floor
        }
        return mask
    }

    // MARK: Blueprints

    /// Where blueprints come in the drawing order: behind everything in
    /// their own view, before see-through faces standing in perspective.
    public enum BlueprintOrder {
        public static let behind = -100
        public static let standing = 5
    }

    /// A blueprint (`ModelerBlueprint`) as a viewport draws it: `picture`
    /// on a plane its size, square to its view, faded to its opacity, lit
    /// by nothing. Drawn `behind` (its own view) it neither reads nor writes
    /// depth and comes first, so the model, its edges and the grid all draw
    /// over it wherever it stands; standing (a perspective view) it is
    /// hidden by the faces in front of it and hides nothing.
    public static func blueprintNode(_ blueprint: ModelerBlueprint, picture: CGImage?, behind: Bool) -> SCNNode {
        let plane = SCNPlane(width: 1, height: 1)
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = picture ?? NSColor(white: 0.85, alpha: 1)
        // Mipmaps, so a 4K drawing shown small reads clean instead of
        // shimmering as the view moves.
        m.diffuse.mipFilter = .linear
        m.diffuse.minificationFilter = .linear
        m.diffuse.magnificationFilter = .linear
        m.blendMode = .alpha
        m.isDoubleSided = true
        m.writesToDepthBuffer = false
        m.readsFromDepthBuffer = !behind
        plane.materials = [m]
        let node = SCNNode(geometry: plane)
        node.name = "blueprint \(blueprint.id.uuidString)\(behind ? " behind" : "")"
        node.renderingOrder = behind ? BlueprintOrder.behind : BlueprintOrder.standing
        node.castsShadow = false
        fit(node, to: blueprint)
        return node
    }

    /// Puts a blueprint's node (`blueprintNode`) where `blueprint` stands,
    /// at its size and opacity, without making its picture again: a drag
    /// moves it every frame and costs nothing but the move.
    public static func fit(_ node: SCNNode, to blueprint: ModelerBlueprint) {
        if let plane = node.geometry as? SCNPlane {
            plane.width = CGFloat(blueprint.width)
            plane.height = CGFloat(blueprint.height)
            plane.firstMaterial?.transparency = CGFloat(blueprint.opacity)
        }
        let f = blueprint.frame
        func v(_ a: Vec3) -> SIMD4<Float> { SIMD4(Float(a.x), Float(a.y), Float(a.z), 0) }
        node.simdTransform = simd_float4x4(v(f.right), v(f.up), v(f.toward),
                                           SIMD4(Float(blueprint.centre.x), Float(blueprint.centre.y),
                                                 Float(blueprint.centre.z), 1))
    }

    /// The bits of the viewports that show `blueprint` `showing` that way,
    /// for the viewports' cameras in reading order.
    public static func blueprintCategories(_ blueprint: ModelerBlueprint, as showing: ModelerBlueprint.Showing,
                                           cameras: [ModelerCamera?]) -> Int {
        var mask = 0
        for (pane, camera) in cameras.enumerated() {
            if let camera, blueprint.showing(in: camera) == showing { mask |= Category.blueprint(pane) }
        }
        return mask
    }
}
