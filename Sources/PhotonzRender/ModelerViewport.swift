import AppKit
import CoreGraphics
import Foundation
import PhotonzCore
import SceneKit

// MARK: - The modelling view's model, as its display mode draws it
//
// What the modelling view's SceneKit picture holds for the model itself
// (`ModelerDisplay`): the faces as each mode draws them, the edges facing the
// eye, and the hidden edges dotted. Built here, out of the app, so the cost of
// orbiting a big model in each mode is measured (`ModelerViewportPerfTests`)
// on exactly what the view draws.
//
// How hidden edges are told from visible ones, with no work on the CPU per
// frame: the dotted copy of every edge is drawn first over everything; the
// faces then go into depth alone, unseen; the whole edges are drawn last with
// the depth test, so only the ones nothing stands in front of come out whole
// over their own dots. Faces sit a hair behind their own edges so an edge is
// never half hidden by the face it bounds.

public enum ModelerViewport {

    /// What a modelled solid wears and shows, face by face, for Textured.
    public struct Dress: Equatable {
        public var worn: [ModelWorn]
        public var pictures: [String: CGImage]
        /// The scene's real light, which Textured is lit by; the studio
        /// where the document has none (`ModelerRoom.light(of:)`).
        public var light: SceneLight?

        public init(worn: [ModelWorn] = [], pictures: [String: CGImage] = [:], light: SceneLight? = nil) {
            self.worn = worn
            self.pictures = pictures
            self.light = light
        }

        public static func == (a: Dress, b: Dress) -> Bool {
            a.worn == b.worn && a.light == b.light && a.pictures.count == b.pictures.count
                && a.pictures.allSatisfy { key, image in b.pictures[key] === image }
        }
    }

    /// How to draw the model.
    public struct Look: Equatable {
        public var display: ModelerDisplay
        public var showsEdges: Bool
        public var colourHex: String
        /// The surfaces tinted with the accent, by name: the face under the
        /// push-pull, or every one Select has picked, with the rounds between
        /// them (`ModelerBody.surfaces(ofFaces:)`).
        public var lit: Set<String>
        /// The surfaces tinted red: what Make Sharp needs picked as well
        /// (`ModelerSession.askedSurfaces`).
        public var asked: Set<String> = []
        public var dress: Dress
        /// The clay sculpts are drawn in while Shaded (`SculptClay`); nil
        /// draws them in the model's own colour, as any other solid.
        public var clay: SculptClay.Look?
        /// The view's dark ground (light edges) or light one (dark edges).
        public var dark: Bool
        /// Pixels to a point on the screen drawn to, so an edge is as wide in
        /// points on a Retina screen as on any other.
        public var scale: CGFloat

        public init(display: ModelerDisplay, showsEdges: Bool = true, colourHex: String, lit: Set<String> = [],
                    dress: Dress = Dress(), dark: Bool, scale: CGFloat = 2) {
            self.display = display
            self.showsEdges = showsEdges
            self.colourHex = colourHex
            self.lit = lit
            self.dress = dress
            self.dark = dark
            self.scale = scale
        }

        /// How wide an edge facing the eye is drawn, in points: the mock's
        /// 1.25 where edges are the whole picture (Wireframe and X-ray), 1
        /// over faces (Shaded and Textured).
        public var edgeWidth: CGFloat { display.showsHiddenEdges ? 1.25 : 1 }

        /// A hidden edge's dots, in points on the screen: how long each is,
        /// how far from one's middle to the next's, and how wide. As wide as
        /// the edge facing the eye, so an edge's own dots never show past it.
        public static let dotLength: CGFloat = 1.75
        public static let dotSpacing: CGFloat = 5.25
        public var dotWidth: CGFloat { edgeWidth }

        /// Edges facing the eye: light on the dark ground, near black on the
        /// light one in Wireframe and X-ray; dark against the faces otherwise.
        public var edgeColour: NSColor {
            if display.showsHiddenEdges {
                return dark ? NSColor(srgbRed: 0.91, green: 0.92, blue: 0.945, alpha: 1) : NSColor(white: 0.1, alpha: 1)
            }
            return dark ? NSColor(white: 0.05, alpha: 1) : NSColor(white: 0.12, alpha: 1)
        }

        /// A line drawn that bounds no face yet: amber, a half wider than an
        /// edge, so one lying over a face it does not divide never passes
        /// for a split. Plain against the light faces and the dark ground,
        /// and none of the view's other colours (red draws, blue picks,
        /// magenta guides).
        public var looseColour: NSColor { NSColor(srgbRed: 0.88, green: 0.45, blue: 0.02, alpha: 1) }
        public var looseWidth: CGFloat { 1.5 }

        /// Hidden edges: the visible ones' colour, dimmed. Stronger than the
        /// dashes were until 2026-12-18 (which came out at 16 per cent on the
        /// dark ground): a dot is a third of the ink of a line, and at the
        /// dashes' strength the dots were lost, on the light ground most.
        public var hiddenColour: NSColor { edgeColour.withAlphaComponent(dark ? 0.4 : 0.6) }

        /// A smooth object's cage: a light blue grey wireframe floating over
        /// its surface, seen against the light faces and the dark ground
        /// alike, never as strong as a true edge.
        public var cageColour: NSColor {
            dark ? NSColor(srgbRed: 0.62, green: 0.7, blue: 0.84, alpha: 0.85)
                : NSColor(srgbRed: 0.3, green: 0.38, blue: 0.52, alpha: 0.8)
        }
    }

    /// The order things are drawn in (`renderingOrder`).
    public enum Order {
        /// The floor the model's shadow falls on (`ModelerGroundShadow`).
        public static let floor = -10
        /// The ground's lines: after the shadow floor, before the model,
        /// writing no depth, so a face covers them wherever it lies.
        public static let ground = -5
        public static let seeThrough = 10
        public static let hidden = 15
        public static let depth = 18
        public static let edges = 20
        public static let onTop = 100
        /// Picks, dots, sizes and hints (`ModelerMarkLayer`), over everything.
        public static let marks = 1_000
    }

    /// The model drawn: its faces (nil in Wireframe), its faces in depth
    /// alone (Wireframe and X-ray), its whole edges (when they show), and the
    /// edges as runs of points, for `hiddenEdges`.
    public struct Model {
        public var faces: SCNNode?
        public var depth: SCNNode?
        public var edges: SCNNode?
        /// The lines drawn that bound no face yet.
        public var loose: SCNNode?
        /// The cages of smooth objects, as a light wireframe.
        public var cage: SCNNode?
        /// What casts the faces' shadow, where the faces drawn are only those
        /// that can be seen (`ModelerSculptDrawing`). No viewport draws it.
        public var shadow: SCNNode?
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
        /// The lines that bound no face yet (`ModelerBody.looseLines`), not
        /// among `runs`.
        public let looseRuns: [[Vec3]]
        /// The cages of smooth objects, edge by edge.
        public let cageRuns: [[Vec3]]
        /// The corners as SceneKit takes them, worked out once, with normals
        /// and texture coordinates.
        let exact: [SCNVector3]
        /// How far faces are drawn behind their edges, away from the eye
        /// (`behindTheEdges`), in metres: 0.08 per cent of the model's size.
        public let nudge: Float
        /// How its sculpts bend at each corner, each against its own size, as
        /// a clay reads it (`wearClay`); empty with no sculpt. Worked out
        /// once: a big sculpt's take longer than drawing it.
        private let bends: Data
        /// The height of its lowest corner; nil when there is none.
        public let lowest: Float?
        let normals: [SCNVector3]
        let uvs: [CGPoint]
        /// The shade it throws on the floor, worked out when Textured asks.
        let floorShade: FloorShadeMemo
        /// Every face's triangles in one list, for the modes that draw all
        /// faces alike.
        let all: [UInt32]

        /// `sweepDetail` draws sweeps at another cut than the faces: coarse
        /// while a sweep's path point is dragged, so each move draws at 60 fps
        /// on a long path, and at full detail again where it lands.
        ///
        /// Without `drawsCages` the smooth objects are left out: the view
        /// draws each from buffers of its own (`ModelerCageDrawing`).
        public init(_ whole: ModelerBody, sweepDetail: ModelerDetail? = nil, drawsCages: Bool = true) {
            let body = drawsCages ? whole : whole.withoutCages
            // Smooth objects at their view level, as Blender's viewport
            // levels: the canvas and export draw the render level.
            self.init(mesh: body.mesh(detail: .standard, cageLevel: .view, sweepDetail: sweepDetail),
                      runs: body.edgeLines(detail: .standard, sweepDetail: sweepDetail, loose: false),
                      looseRuns: body.looseLines(detail: .standard),
                      cageRuns: body.cageLines())
        }

        public init(mesh: PrimitiveMesh, runs: [[Vec3]], looseRuns: [[Vec3]] = [], cageRuns: [[Vec3]] = [],
                    nudge said: Float? = nil) {
            self.init(mesh: mesh, runs: runs, looseRuns: looseRuns, cageRuns: cageRuns, nudge: said, shade: FloorShadeMemo())
        }

        init(mesh: PrimitiveMesh, runs: [[Vec3]], looseRuns: [[Vec3]] = [], cageRuns: [[Vec3]] = [],
             nudge said: Float? = nil, shade: FloorShadeMemo) {
            floorShade = shade
            self.mesh = mesh
            self.runs = runs
            self.looseRuns = looseRuns
            self.cageRuns = cageRuns
            let e = mesh.extent
            bends = Self.bends(of: mesh)
            let nudge = said ?? Float(max(Double(max(e.x, e.y, e.z)) * 0.0008, 1e-4))
            self.nudge = nudge
            exact = mesh.positions.map { SCNVector3($0.x, $0.y, $0.z) }
            normals = mesh.normals.map { SCNVector3($0.x, $0.y, $0.z) }
            uvs = mesh.uvs.count == mesh.positions.count
                ? mesh.uvs.map { CGPoint(x: CGFloat($0.x), y: CGFloat(1 - $0.y)) } : []
            all = mesh.surfaces.flatMap(\.indices)
            var low = Float.infinity
            for p in mesh.positions { low = min(low, p.y) }
            for p in looseRuns.joined() { low = min(low, Float(p.y)) }
            lowest = low.isFinite ? low : nil
        }

        private static func bends(of mesh: PrimitiveMesh) -> Data {
            let sculpts = mesh.surfaces.filter { PrimitiveMesh.isSculpt($0.name) }
            guard !sculpts.isEmpty else { return Data() }
            // The second number says a corner has had its size already.
            var bends = mesh.bends(PrimitiveMesh.isSculpt).map { SIMD2<Float>($0, 0) }
            for sculpt in sculpts {
                var lo = SIMD3<Float>(repeating: .infinity), hi = -lo
                for c in sculpt.indices { (lo, hi) = (pointwiseMin(lo, mesh.positions[Int(c)]), pointwiseMax(hi, mesh.positions[Int(c)])) }
                let e = hi - lo, size = max(e.x, e.y, e.z)
                guard size.isFinite else { continue }
                for c in sculpt.indices where bends[Int(c)].y == 0 { bends[Int(c)] = SIMD2(bends[Int(c)].x * size, 1) }
            }
            return bends.withUnsafeBytes { Data($0) }
        }

        /// The round faces by surface name, for boards to be rolled round
        /// (`MaterialPlacement.Round`), read off a few dozen corners of each.
        func rounds() -> [String: MaterialPlacement.Round] {
            var out: [String: MaterialPlacement.Round] = [:]
            var twice: Set<String> = []
            for surface in mesh.surfaces where !surface.indices.isEmpty {
                // A name on several runs of triangles is not one face.
                if out[surface.name] != nil { twice.insert(surface.name) }
                let corners = surface.indices
                let picked = stride(from: 0, to: corners.count, by: max(1, corners.count / 192)).map { Int(corners[$0]) }
                func vector(_ v: SIMD3<Float>) -> Vec3 { Vec3(Double(v.x), Double(v.y), Double(v.z)) }
                out[surface.name] = MaterialPlacement.Round(points: picked.map { vector(mesh.positions[$0]) },
                                                            normals: picked.map { vector(mesh.normals[$0]) })
            }
            return out.filter { !twice.contains($0.key) }
        }

        /// The timbers by surface name (`TimberFinder`), for a wood's grain to
        /// run along; none unless one is `wanted`.
        func timbers(_ wanted: Set<String>) -> [String: MaterialPlacement.Timber] {
            guard !wanted.isEmpty else { return [:] }
            func vector(_ v: SIMD3<Float>) -> Vec3 { Vec3(Double(v.x), Double(v.y), Double(v.z)) }
            var corners: [Vec3] = [], facing: [Vec3] = [], owner: [Int] = []
            for (i, surface) in mesh.surfaces.enumerated() {
                for c in surface.indices {
                    corners.append(vector(mesh.positions[Int(c)]))
                    facing.append(vector(mesh.normals[Int(c)]))
                }
                owner += [Int](repeating: i, count: surface.indices.count / 3)
            }
            let want = Set(mesh.surfaces.indices.filter { wanted.contains(mesh.surfaces[$0].name) && !mesh.surfaces[$0].indices.isEmpty })
            let found = TimberFinder.timbers(corners: corners, normals: facing, surface: owner, wanted: want) {
                ModelerAssembly.partNumber(ofSurface: mesh.surfaces[$0].name)
            }
            return found.reduce(into: [:]) { $0[mesh.surfaces[$1.key].name] = $1.value }
        }

        /// Every corner of the surface `name`.
        func corners(of name: String) -> [Vec3] {
            mesh.surfaces.filter { $0.name == name }.flatMap(\.indices).map {
                let p = mesh.positions[Int($0)]
                return Vec3(Double(p.x), Double(p.y), Double(p.z))
            }
        }

        /// `bends`: how the surface bends at each corner, for a sculpt drawn
        /// in clay (`wearClay`).
        func sources(uvs: Bool = false, bends: Bool = false) -> [SCNGeometrySource] {
            var out = [SCNGeometrySource(vertices: exact), SCNGeometrySource(normals: normals)]
            if uvs, !self.uvs.isEmpty { out.append(SCNGeometrySource(textureCoordinates: self.uvs)) }
            if bends {
                // The second set of texture coordinates, where a sculpt's own
                // drawing has them (`ModelerSculptDrawing.Corner`).
                let source = SCNGeometrySource(data: self.bends, semantic: .texcoord, vectorCount: exact.count, usesFloatComponents: true,
                                               componentsPerVector: 2, bytesPerComponent: 4, dataOffset: 0, dataStride: 8)
                out += [source, source]
            }
            return out
        }

        /// The faces in one element per thing they wear (`key`), in the
        /// order each first appears: 20,000 faces are a handful of draws,
        /// not 20,000. Where every face wears the same, the one list.
        func grouped<Key: Hashable>(by key: (String) -> Key) -> [(Key, SCNGeometryElement)] {
            var order: [Key] = []
            var indices: [Key: [UInt32]] = [:]
            let keys = mesh.surfaces.map { $0.indices.isEmpty ? nil : key($0.name) }
            for case let k? in keys {
                if indices[k] == nil {
                    order.append(k)
                    indices[k] = []
                }
            }
            if order.count == 1, let only = order.first {
                return [(only, SCNGeometryElement(indices: all, primitiveType: .triangles))]
            }
            for (surface, k) in zip(mesh.surfaces, keys) {
                if let k { indices[k, default: []] += surface.indices }
            }
            return order.map { ($0, SCNGeometryElement(indices: indices[$0] ?? [], primitiveType: .triangles)) }
        }
    }

    /// Where the ground's grid, axes and shadow floor are laid for `shape`:
    /// a hair under the ground, twice as far as faces are drawn behind
    /// their edges, so a face lying on the ground (pushed that hair away
    /// from an eye above) is never hidden by the shadow floor. Until
    /// 2026-12-15 the ground sat at 0 and a rectangle drawn on it vanished
    /// the moment it was finished.
    public static func groundHeight(below shape: Shape?) -> Float {
        guard let shape else { return 0 }
        return -2 * shape.nudge
    }

    public static func model(_ shape: Shape, look: Look) -> Model {
        let runs = shape.runs
        var made = Model(faces: nil, depth: nil, edges: nil, runs: runs + shape.looseRuns, triangles: shape.mesh.triangleCount)
        // Lines alone (a new model's first ones, or what a deleted face
        // leaves) have no faces to draw, and are drawn all the same.
        let hasFaces = !shape.mesh.positions.isEmpty
        switch look.display {
        case _ where !hasFaces:
            break
        case .shaded:
            made.faces = shadedFaces(shape, colourHex: look.colourHex, lit: look.lit, asked: look.asked, clay: look.clay)
        case .textured, .rendered:
            made.faces = texturedFaces(shape, colourHex: look.colourHex, lit: look.lit, asked: look.asked, dress: look.dress)
        case .xray:
            made.faces = seeThroughFaces(shape, colourHex: look.colourHex, lit: look.lit, asked: look.asked, dark: look.dark)
            made.depth = depthFaces(shape)
        case .wireframe:
            made.depth = depthFaces(shape)
        }
        if look.display.drawsEdges(showEdges: look.showsEdges),
           let node = lines(runs, colour: look.edgeColour, width: look.edgeWidth * look.scale) {
            node.renderingOrder = Order.edges
            made.edges = node
        }
        // A sculpt has no edges of its own: in Wireframe its triangles are.
        if look.display == .wireframe, let node = sculptLines(shape, look: look) {
            if let edges = made.edges { edges.addChildNode(node) } else { made.edges = node }
        }
        if let node = lines(shape.looseRuns, colour: look.looseColour, width: look.looseWidth * look.scale) {
            node.renderingOrder = Order.edges
            made.loose = node
        }
        if !shape.cageRuns.isEmpty, let node = lines(shape.cageRuns, colour: look.cageColour, width: look.scale) {
            node.renderingOrder = Order.edges
            // Behind the surface the cage's edges show too where a solid's
            // do, as the same dots: a ring cut round a body is followed all
            // the way round, and the far points have edges to them.
            if look.display.showsHiddenEdges, let behind = hiddenEdges(shape.cageRuns, look: look, keepsAll: true) {
                node.addChildNode(behind)
            }
            made.cage = node
        }
        return made
    }

    /// The lines of the triangles of every sculpt in `shape`; nil with none.
    private static func sculptLines(_ shape: Shape, look: Look) -> SCNNode? {
        let indices = shape.mesh.surfaces.filter { PrimitiveMesh.isSculpt($0.name) }.flatMap(\.indices)
        guard !indices.isEmpty else { return nil }
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: shape.mesh.positions.map { SCNVector3($0.x, $0.y, $0.z) })],
                                   elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
        geometry.materials = [ModelerSculptDrawing.triangleLines(look)]
        let node = SCNNode(geometry: geometry)
        node.renderingOrder = Order.edges
        return node
    }

    /// The ground's grid, a line every `spacing` 40 out each way, and the
    /// three axes, each axis a node of its own. The lines that lie ON the
    /// ground (the grid, red and green) are drawn before the model and write
    /// no depth, so a face on the ground covers them instead of fighting
    /// them for depth: at a modelling distance a hair between a face and a
    /// line is below what the depth buffer tells apart, and the grid came
    /// through a finished rectangle in dots (measured 2026-12-15). The axis
    /// standing up (blue) is drawn with the model, hidden by what stands in
    /// front of it.
    public static func ground(spacing: Double, axisColours: [ModelerAxis: NSColor],
                              gridColour: NSColor = NSColor(white: 0.5, alpha: 0.22)) -> (grid: SCNNode, axes: SCNNode) {
        var runs: [[Vec3]] = []
        let reach = 40.0 * spacing
        for i in -40...40 where i != 0 {
            let k = Double(i) * spacing
            runs.append([Vec3(k, 0, -reach), Vec3(k, 0, reach)])
            runs.append([Vec3(-reach, 0, k), Vec3(reach, 0, k)])
        }
        let grid = lines(runs, colour: gridColour) ?? SCNNode()
        underTheModel(grid)
        let axes = SCNNode()
        for axis in ModelerAxis.allCases {
            let d = axis.direction
            guard let line = lines([[d * -reach, d * reach]], colour: axisColours[axis] ?? .systemRed) else { continue }
            if abs(d.y) < 0.5 { underTheModel(line) }
            axes.addChildNode(line)
        }
        return (grid, axes)
    }

    /// A line on the ground drawn before the model, writing no depth.
    static func underTheModel(_ node: SCNNode) {
        node.renderingOrder = Order.ground
        node.geometry?.firstMaterial?.writesToDepthBuffer = false
        node.geometry?.firstMaterial?.readsFromDepthBuffer = false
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

    /// Runs of points as lines: one pixel wide, or `width` pixels wide
    /// (`wideLines`).
    public static func lines(_ runs: [[Vec3]], colour: NSColor, onTop: Bool = false, width: CGFloat? = nil) -> SCNNode? {
        if let width, width > 1 { return wideLines(runs, colour: colour, onTop: onTop, width: width) }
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

    /// The back of a face in Shaded: a cool blue grey, plainly not the
    /// model's own colour, the way SketchUp tells a face's back from its
    /// front.
    public static let backTint = SIMD3<Float>(0.42, 0.52, 0.68)

    /// Lights every face from the side the eye is on: a fragment seen from
    /// behind its face is lit with the normal turned toward the eye, so no
    /// face ever reads dark because its normal points away (an inward face,
    /// a flat face seen from below, the inside of a box). Which side is seen
    /// is read off the face's own normal, carried from the corners as it is
    /// (SceneKit turns the lighting normal of a back face round before a
    /// modifier sees it, so that one cannot tell). With `backTint`, the back
    /// is drawn in `backTint` (Shaded), as SketchUp tells a face's back from
    /// its front; without, only lit right (Textured and the pictures, where
    /// a face wears its material on both sides).
    public static func seenFromEitherSide(_ material: SCNMaterial, backTint tinted: Bool, nudge: Float,
                                          pattern: (MaterialPattern, MaterialPlacement)? = nil,
                                          carriesModel: Bool = false) {
        let t = backTint
        let tint = tinted
            ? "_surface.diffuse.rgb = mix(_surface.diffuse.rgb, float3(\(t.x), \(t.y), \(t.z)), 0.85);" : ""
        // A pattern made by code (`MaterialPatternShader`) laid where the
        // real-light picture lays it: measured in the model's own metres from
        // its origin, so a board lands in the same place in both.
        var declarations = ""
        var laying = ""
        if let (laid, place) = pattern {
            let names = MaterialPatternShader.bind(laid, placement: place, on: material)
            // Functions first, then the arguments, then the body: SceneKit
            // reads every line under `#pragma arguments` as an argument.
            declarations = MaterialPatternShader.source + "\n#pragma arguments\n"
                + MaterialPatternShader.argumentLines(names) + "\n"
            laying = MaterialPatternShader.surfaceBody(names)
        }
        let carried = pattern == nil && !carriesModel ? "" : """
            out.photonzModelPosition = _geometry.position.xyz;
            out.photonzModelNormal = _geometry.normal;
            """
        material.shaderModifiers = [
            .geometry: """
            #pragma varyings
            float3 photonzFaceNormal;
            \(pattern == nil && !carriesModel ? "" : "float3 photonzModelPosition;\nfloat3 photonzModelNormal;")
            #pragma body
            out.photonzFaceNormal = (scn_node.normalTransform * float4(_geometry.normal, 0.0)).xyz;
            \(carried)
            \(behindTheEdges(nudge))
            """,
            .surface: """
            \(declarations)#pragma body
            if (dot(in.photonzFaceNormal, _surface.view) < 0.0) {
                if (dot(_surface.normal, _surface.view) < 0.0) { _surface.normal = -_surface.normal; }
                \(tint)
            }
            \(laying)
            """,
        ]
    }

    /// Lights a material `seenFromEitherSide` made by the corners' normals as
    /// they were given, long or short. SceneKit makes each as long as the next
    /// before it mixes them across a triangle; a sculpt gives the points of a
    /// hard edge next to none, so the edge's two sides do not run together.
    /// A pixel whose corners are smoothed is read a little past the edge of
    /// its triangle, where a mix with next to nothing points backwards: it is
    /// turned round by the even mix, which also says which side is seen.
    static func litByNormalsAsGiven(_ material: SCNMaterial) {
        let facing = "out.photonzFaceNormal = (scn_node.normalTransform * float4(_geometry.normal, 0.0)).xyz;"
        guard var modifiers = material.shaderModifiers, let surface = modifiers[.surface],
              let geometry = modifiers[.geometry], geometry.contains(facing),
              let body = surface.range(of: "#pragma body") else { return }
        modifiers[.geometry] = geometry
            .replacingOccurrences(of: "float3 photonzFaceNormal;", with: "float3 photonzFaceNormal;\nfloat3 photonzGivenNormal;")
            .replacingOccurrences(of: facing, with: """
            out.photonzGivenNormal = (scn_node.normalTransform * float4(_geometry.normal, 0.0)).xyz;
            out.photonzFaceNormal = normalize(out.photonzGivenNormal);
            """)
        modifiers[.surface] = surface.replacingCharacters(in: body, with: """
        #pragma body
        float3 photonzGiven = in.photonzGivenNormal;
        _surface.normal = normalize(dot(photonzGiven, in.photonzFaceNormal) < 0.0 ? -photonzGiven : photonzGiven);
        """)
        material.shaderModifiers = modifiers
    }

    /// Moves a face's corners `nudge` metres away from the eye, so the edges
    /// that bound it are never half hidden by it, from whichever side it is
    /// seen. Until 2026-12-15 the faces were moved in along their own
    /// normals once, which is away from the eye only from the front: from
    /// behind (a flat face seen from below) the face came forward over its
    /// own edges, and a face on the ground sank under the ground's grid.
    static func behindTheEdges(_ nudge: Float) -> String { behind("\(nudge)") }

    /// Moves corners away from the eye by `nudge`, a number or an argument's
    /// name: the same place on the screen, further back.
    static func behind(_ nudge: String) -> String {
        """
        float4 photonzSeen = scn_node.modelViewTransform * float4(_geometry.position.xyz, 1.0);
        float3 photonzAway = scn_frame.projectionTransform[3][3] > 0.5
            ? float3(0.0, 0.0, -1.0) : normalize(photonzSeen.xyz);
        photonzSeen.xyz += photonzAway * \(nudge);
        _geometry.position = scn_node.inverseModelViewTransform * photonzSeen;
        """
    }

    /// Runs of points as lines `width` pixels wide, at any distance and
    /// zoom. Metal draws a line primitive one pixel wide whatever is asked,
    /// half a point on a Retina screen, so an edge on the boundary of a
    /// face fell half on the ground and barely read. Each segment is two
    /// triangles whose corners sit on its two ends, each corner carrying
    /// the other end (in its normal) and its side (in its first texture
    /// coordinate); the geometry modifier moves each corner sideways on the
    /// screen by half the width, so the depth along the line is the line's
    /// own and the faces behind it are untouched.
    static func wideLines(_ runs: [[Vec3]], colour: NSColor, onTop: Bool, width: CGFloat) -> SCNNode? {
        var here: [SCNVector3] = []
        var there: [SCNVector3] = []
        var sides: [CGPoint] = []
        var indices: [UInt32] = []
        for run in runs where run.count > 1 {
            for i in 0..<(run.count - 1) {
                let a = SCNVector3(run[i].x, run[i].y, run[i].z), b = SCNVector3(run[i + 1].x, run[i + 1].y, run[i + 1].z)
                let start = UInt32(here.count)
                here += [a, a, b, b]
                there += [b, b, a, a]
                // Seen from each end the other lies the opposite way, so a
                // side of +1 at b is the side of -1 at a: the corners go
                // round the band, a left, a right, b right, b left.
                sides += [CGPoint(x: 1, y: 0), CGPoint(x: -1, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: -1, y: 0)]
                indices += [start, start + 1, start + 2, start, start + 2, start + 3]
            }
        }
        guard !indices.isEmpty else { return nil }
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: here), SCNGeometrySource(normals: there),
                                             SCNGeometrySource(textureCoordinates: sides)],
                                   elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
        let material = flat(colour, onTop: onTop)
        material.shaderModifiers = [.geometry: """
        float4 photonzHere = scn_node.modelViewProjectionTransform * float4(_geometry.position.xyz, 1.0);
        float4 photonzThere = scn_node.modelViewProjectionTransform * float4(_geometry.normal, 1.0);
        float photonzNear = 1e-4;
        if (photonzThere.w < photonzNear && photonzHere.w > photonzNear) {
            float photonzT = (photonzHere.w - photonzNear) / (photonzHere.w - photonzThere.w);
            photonzThere = mix(photonzHere, photonzThere, photonzT);
        }
        float2 photonzPixels = 1.0 / scn_frame.inverseResolution;
        float2 photonzA = photonzHere.xy / max(photonzHere.w, photonzNear);
        float2 photonzB = photonzThere.xy / max(photonzThere.w, photonzNear);
        float2 photonzRun = (photonzB - photonzA) * photonzPixels;
        float photonzLength = length(photonzRun);
        float4 photonzSeen = scn_node.modelViewTransform * float4(_geometry.position.xyz, 1.0);
        if (photonzLength > 1e-6) {
            float2 photonzAcross = float2(-photonzRun.y, photonzRun.x) / photonzLength;
            float2 photonzShift = photonzAcross * (\(Float(width)) * 0.5) * 2.0 / photonzPixels
                * _geometry.texcoords[0].x * photonzHere.w;
            // Moved across in the eye's own space, not back through the
            // projection: its inverse, with the near plane a centimetre
            // out, loses millimetres of depth and the face behind won.
            photonzSeen.x += photonzShift.x / scn_frame.projectionTransform[0][0];
            photonzSeen.y += photonzShift.y / scn_frame.projectionTransform[1][1];
        }
        // Brought toward the eye by three times its half width, in what a
        // pixel measures at its depth: the band lies across the face it
        // bounds, and where that face tips toward the eye its far side is
        // nearer than the line, so without this the face took half the band.
        float photonzPixel = photonzHere.w * 2.0 * scn_frame.inverseResolution.y / scn_frame.projectionTransform[1][1];
        float3 photonzToward = scn_frame.projectionTransform[3][3] > 0.5
            ? float3(0.0, 0.0, 1.0) : -normalize(photonzSeen.xyz);
        photonzSeen.xyz += photonzToward * photonzPixel * \(Float(width) * 1.5);
        _geometry.position = scn_node.inverseModelViewTransform * photonzSeen;
        """]
        geometry.firstMaterial = material
        let node = SCNNode(geometry: geometry)
        if onTop { node.renderingOrder = Order.onTop }
        return node
    }

    /// What a face is tinted for: it is picked, or it is asked for.
    enum Tint: Hashable {
        case picked, asked

        init?(_ name: String, lit: Set<String>, asked: Set<String>) {
            if asked.contains(name) { self = .asked } else if lit.contains(name) { self = .picked } else { return nil }
        }

        var colour: NSColor {
            switch self {
            case .picked: .controlAccentColor
            case .asked: ModelerViewport.redline
            }
        }
    }

    /// The red of what a tool is about to do.
    public static let redline = NSColor(srgbRed: 1, green: 0x3B / 255, blue: 0x30 / 255, alpha: 1)

    /// Plain lit solid: the faces in the model's colour, those `lit` tinted
    /// with the accent and those `asked` for with red. A sculpt is drawn in
    /// `clay` when there is one.
    static func shadedFaces(_ shape: Shape, colourHex: String, lit: Set<String>, asked: Set<String> = [],
                            clay: SculptClay.Look? = nil) -> SCNNode {
        struct Wearing: Hashable { var tint: Tint?, isClay: Bool }
        func made(_ wearing: Wearing) -> SCNMaterial {
            let tint = wearing.tint
            let m = SCNMaterial()
            m.lightingModel = .lambert
            m.diffuse.contents = tint.map { colour(colourHex).blended(withFraction: 0.45, of: $0.colour) ?? $0.colour } ?? colour(colourHex)
            m.isDoubleSided = true
            seenFromEitherSide(m, backTint: true, nudge: shape.nudge)
            if wearing.isClay, let clay { wearClay(clay, tint: tint?.colour, size: 1, on: m) }
            return m
        }
        let parts = shape.grouped { Wearing(tint: Tint($0, lit: lit, asked: asked), isClay: clay != nil && PrimitiveMesh.isSculpt($0)) }
        let geometry = SCNGeometry(sources: shape.sources(bends: parts.contains { $0.0.isClay }), elements: parts.map(\.1))
        geometry.materials = parts.map { made($0.0) }
        return SCNNode(geometry: geometry)
    }

    /// Each face in what it wears, as the real-light picture dresses it
    /// (`LitMesh.wearing`) and in the same light (`TexturedShader`,
    /// `ModelerRoom`): the model's colour, a real material's colour, polish,
    /// metal, flake and coat, glass seen through, or a picture shining on it.
    static func texturedFaces(_ shape: Shape, colourHex: String, lit: Set<String>, asked: Set<String> = [], dress: Dress) -> SCNNode {
        // Faces that wear the same thing are one draw: by their picture's
        // face (each picture is its own), else by their material, and the
        // lit face apart.
        struct Wearing: Hashable {
            var picture: String?
            var material: NaturalMaterial?
            var pattern: MaterialPattern?
            var placement: MaterialPlacement?
            var finish: MaterialTuning?
            var tint: Tint?
            var seeThrough: Bool { picture == nil && (material == .tintedGlass || material == .clearGlass) }
        }
        let whole = dress.worn.first { $0.surface == nil }
        let rounds = dress.worn.contains { $0.pattern?.kind.liesOnFaces == true } ? shape.rounds() : [:]
        // What each surface wears, once: which wear a wood that runs along
        // its timber, and which start at a side.
        let entries = Dictionary(dress.worn.compactMap { w in w.surface.map { ($0, w) } }, uniquingKeysWith: { a, _ in a })
        let timbers: [String: MaterialPlacement.Timber] = dress.worn.contains { $0.pattern?.followsTimber == true }
            ? shape.timbers(Set(shape.mesh.surfaces.map(\.name).filter { (entries[$0] ?? whole)?.pattern?.followsTimber == true }))
            : [:]
        let parts = shape.grouped { name in
            let worn = dress.worn.first(where: { $0.surface == name }) ?? whole
            var placement = worn?.placement
            // Boards and photos are rolled round a round face, so each such
            // face is a draw of its own.
            if worn?.pattern?.kind.liesOnFaces == true, let round = rounds[name] {
                placement = (placement ?? MaterialPlacement()).rolled(round)
            }
            if worn?.pattern?.followsTimber == true, let timber = timbers[name] {
                var place = placement ?? MaterialPlacement()
                place.timber = timber
                placement = place
            }
            if placement?.start != nil { placement = placement?.started(at: shape.corners(of: name)) }
            return Wearing(picture: dress.pictures[name] == nil ? nil : name, material: worn?.material,
                           pattern: worn?.pattern, placement: placement, finish: worn?.finish,
                           tint: Tint(name, lit: lit, asked: asked))
        }
        let room = ModelerRoom.made(for: ModelerRoom.light(of: dress.light))
        let sheer = Set(dress.worn.filter { $0.material == .tintedGlass || $0.material == .clearGlass }.map(\.surface))
        let (shade, floor) = shape.floorShade.shade(shape.mesh, in: room, sheer: sheer) { name in
            guard !sheer.isEmpty else { return false }
            return sheer.contains(dress.worn.contains { $0.surface == name } ? name : nil)
        }
        func made(_ wearing: Wearing) -> SCNMaterial {
            let material = SCNMaterial()
            material.lightingModel = .physicallyBased
            material.isDoubleSided = true
            let laid = wearing.picture == nil && wearing.material != nil
                ? wearing.pattern.map { ($0, wearing.placement ?? MaterialPlacement()) } : nil
            seenFromEitherSide(material, backTint: false, nudge: shape.nudge, pattern: laid, carriesModel: true)
            var worn = wearing.material?.material(tintHex: colourHex, finish: wearing.finish)
                ?? LitMaterial(colorHex: colourHex, roughness: 0.55)
            if laid != nil { wearing.pattern?.wood?.finish?.dress(&worn) }
            let picture = wearing.picture.flatMap { dress.pictures[$0] }
            if picture != nil { worn = LitMaterial(colorHex: "#000000", roughness: 0.2) }
            worn = worn.bounded.dulledByWear
            let rgb = worn.rgb
            material.diffuse.contents = CGColor(srgbRed: CGFloat(rgb.x), green: CGFloat(rgb.y), blue: CGFloat(rgb.z),
                                                alpha: 1)
            material.roughness.contents = NSNumber(value: worn.roughness)
            material.metalness.contents = NSNumber(value: worn.metalness)
            if let picture {
                material.name = wearing.picture
                material.emission.contents = picture
                ModelRenderer.filtersAsAScreen(material.emission)
            }
            if let tint = wearing.tint, picture != nil {
                material.multiply.contents = NSColor.white.blended(withFraction: 0.45, of: tint.colour)
            } else if let tint = wearing.tint {
                // The face picked or under the push-pull glows with the accent
                // over whatever it wears: enough to find it, faint enough to
                // choose its finish by eye, and fainter the darker it is, or
                // a carbon weave was a blue one.
                material.emission.contents = tint.colour.withAlphaComponent(1)
                material.emission.intensity = Self.pickedGlow(over: worn.rgbLinear)
            }
            if let room {
                TexturedShader.lay(.init(material: worn, keepsPicture: picture != nil || wearing.tint != nil,
                                         hasPattern: laid != nil), room: room,
                                   shade: shade, floor: floor, on: material)
            }
            return material
        }
        let node = SCNNode()
        let solid = parts.filter { !$0.0.seeThrough }, glass = parts.filter(\.0.seeThrough)
        if !solid.isEmpty {
            let geometry = SCNGeometry(sources: shape.sources(uvs: true), elements: solid.map(\.1))
            geometry.materials = solid.map { made($0.0) }
            node.geometry = geometry
        }
        // Glass last, over what stands behind and inside it, its far side
        // before its near one.
        if !glass.isEmpty {
            let geometry = SCNGeometry(sources: shape.sources(uvs: true), elements: glass.map(\.1))
            geometry.materials = glass.map {
                let m = made($0.0)
                m.blendMode = .alpha
                m.transparencyMode = .dualLayer
                // Anything short of 1 and SceneKit blends it; how clear it
                // is is the shader's to say.
                m.transparency = 0.999
                m.writesToDepthBuffer = false
                return m
            }
            let pane = SCNNode(geometry: geometry)
            pane.renderingOrder = Order.seeThrough
            node.addChildNode(pane)
        }
        return node
    }

    /// How much of the accent lies over a picked face of this linear colour.
    static func pickedGlow(over colour: Vec3) -> CGFloat {
        let light = 0.2126 * colour.x + 0.7152 * colour.y + 0.0722 * colour.z
        return CGFloat(min(0.035 + 0.2 * max(light, 0), 0.18))
    }

    /// X-ray: every face, front and back, a faint veil of the model's colour
    /// that hides nothing; a face `lit` or `asked` for a stronger veil of its tint.
    static func seeThroughFaces(_ shape: Shape, colourHex: String, lit: Set<String>, asked: Set<String> = [], dark: Bool) -> SCNNode {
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
        let parts = shape.grouped { Tint($0, lit: lit, asked: asked) }
        let geometry = SCNGeometry(sources: shape.sources(), elements: parts.map(\.1))
        geometry.materials = parts.map { part in part.0.map { veil($0.colour, 0.28) } ?? base }
        let node = SCNNode(geometry: geometry)
        node.renderingOrder = Order.seeThrough
        return node
    }

    /// The faces drawn into depth alone: unseen, they hide the edges behind
    /// them from the whole-edge pass, so those show only as dots.
    static func depthFaces(_ shape: Shape) -> SCNNode {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.colorBufferWriteMask = []
        m.isDoubleSided = true
        m.shaderModifiers = [.geometry: behindTheEdges(shape.nudge)]
        let geometry = SCNGeometry(sources: shape.sources(),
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
        /// The floor a model reaching below the ground goes through
        /// (`ModelerGroundShadow`), and the light its shadow is cast by.
        public static let openFloor = 4
        /// One drawing of the model (`ModelerViewSettings.drawings`), 0 to 3.
        public static func drawing(_ slot: Int) -> Int { 1 << (4 + min(max(slot, 0), 3)) }
        public static let grid = 1 << 8
        public static let axes = 1 << 9
        public static let floor = 1 << 10
        public static let hiddenEdges = 1 << 11
        /// The blueprints viewport `pane` (0 to 3) shows (`ModelerBlueprint`):
        /// a blueprint's node carries the bit of every viewport showing it.
        public static func blueprint(_ pane: Int) -> Int { 1 << (12 + min(max(pane, 0), 3)) }
        /// What viewport `pane` alone draws over the model (`ModelerMarkLayer`).
        public static func overlay(_ pane: Int) -> Int { 1 << (16 + min(max(pane, 0), 3)) }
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
        if let shadow = made.shadow { setCategory(shadow, Category.castsShadow) }
        if let depth = made.depth { setCategory(depth, bit) }
        if let edges = made.edges { setCategory(edges, bit) }
        if let loose = made.loose { setCategory(loose, bit) }
        if let cage = made.cage { setCategory(cage, bit) }
    }

    /// What viewport `pane`'s camera draws: everything shared, its drawing
    /// of the model, and what its Show rows and display mode put round it.
    /// The shadow's floor only with the eye above the ground: from under it
    /// there is no shadow to see.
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
