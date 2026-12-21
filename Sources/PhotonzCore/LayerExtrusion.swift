import CoreGraphics
import Foundation

// MARK: - Words and shapes extruded into a solid
//
// Photoshop's 3D > New 3D Extrusion from Selected Layer, and After Effects'
// extruded text: a headline, a logo or a shape pushed back into a block with
// a bevel on its edges, turned in space and lit by the scene light.
//
// The layer keeps its own content: words stay words you can retype, a shape
// stays a shape you can recolour. What makes it a solid is `Layer.extrusion`,
// how deep, how bevelled and what finish. The renderer draws the layer flat,
// traces its outline from its own coverage (`PictureEdge`), pushes that
// outline back by the depth and draws the block through the same model
// renderer as a model file: one camera, one light, the same turn handles. So
// anything with an outline extrudes the same way, in any font, with no
// geometry written for any particular subject.

/// How a solid's surface catches the light.
///
/// The first four are the restrained looks launch films use for type
/// (`3d-words-and-end-cards-that-look-designed-not-li`): a soft satin, brushed
/// metal, glass and a dark graphite block whose face keeps its colour. Matte,
/// gloss and metal are kept for documents made before them; gloss is the
/// clear-coated plastic the study found nowhere in 96 launch film end cards.
public enum ExtrusionFinish: String, CaseIterable, Hashable, Codable, Sendable {
    /// A soft sheen, no clear coat: anodised, painted metal. The standard.
    case satin
    /// The colour as metal, brushed: soft reflections, a crisp edge.
    case brushed
    /// Clear, tinted by the colour, its edges catching the light.
    case glass
    /// A dark block whose face keeps the words' colour, its chamfer a line
    /// of light.
    case graphite
    /// Soft, no shine: painted plastic, card.
    case matte
    /// A clear coat over the colour: the shine of a glossy logo.
    case gloss
    /// The colour as metal: polished gold, chrome when it is light.
    case metal

    /// As the panel and an agent say it.
    public var title: String {
        switch self {
        case .satin: "Satin"
        case .brushed: "Brushed Metal"
        case .glass: "Glass"
        case .graphite: "Graphite"
        case .matte: "Matte"
        case .gloss: "Gloss"
        case .metal: "Metal"
        }
    }

    /// How rough the face is, 0 a mirror and 1 chalk.
    public var roughness: Double {
        switch self {
        case .satin: 0.5
        case .brushed: 0.6
        case .glass: 0.06
        case .graphite: 0.45
        case .matte: 0.85
        case .gloss: 0.22
        case .metal: 0.3
        }
    }

    /// How rough the bevel or chamfer is. A restrained finish polishes its
    /// edge harder than its face, so the edge catches one line of light while
    /// the face stays calm, the way a machined edge does.
    public var edgeRoughness: Double {
        switch self {
        case .satin, .graphite: 0.16
        case .brushed: 0.14
        case .glass: 0.04
        case .matte, .gloss, .metal: roughness
        }
    }

    /// Whether the surface is metal (its colour tints its reflections).
    public var isMetal: Bool { self == .metal || self == .brushed }

    /// The looks a person or an agent picks from first, in order; the older
    /// three still read and still draw.
    public static let looks: [ExtrusionFinish] = [.satin, .brushed, .glass, .graphite]

    /// How deep a block of this finish is, as a share of its letters' height
    /// (a cap's height), and how far its chamfer reaches. Set from the study
    /// of launch film type and product shots: a slab, not a brick, with an
    /// edge that is a line, not a pillow (`queue/audits/2026-12-05-3d-words-study.md`).
    public var depthShare: Double {
        switch self {
        case .glass: 0.22
        case .brushed, .metal: 0.14
        case .satin, .graphite, .matte, .gloss: 0.16
        }
    }

    public var chamferShare: Double {
        switch self {
        case .glass: 0.04
        case .brushed, .metal: 0.025
        case .satin, .graphite, .matte, .gloss: 0.03
        }
    }
}

/// The shape of a solid's edge where the face meets the side.
public enum ExtrusionEdge: String, CaseIterable, Hashable, Codable, Sendable {
    /// A flat cut at 45 degrees: one crisp line of light. The standard.
    case chamfer
    /// A quarter round: a soft band of light.
    case round

    public var title: String {
        switch self {
        case .chamfer: "Chamfer"
        case .round: "Round"
        }
    }
}

/// What makes a layer a solid: how far it is pushed back, how much of its
/// edge is bevelled and in what shape, and its finish. Lengths are in the
/// layer's own points.
public struct Extrusion: Hashable, Codable, Sendable {
    /// How deep the block is, front face to back.
    public var depth: Double
    /// How far the bevel reaches into each edge, front and back. Never more
    /// than half the depth, or the two bevels would meet.
    public var bevel: Double
    public var finish: ExtrusionFinish
    /// The bevel's shape. Documents from before it was a choice read as
    /// round, which is how they were drawn.
    public var edge: ExtrusionEdge
    /// A real material by name, drawn in full under a real light; the
    /// painted look draws `finish`, which `wear` sets to the nearest one.
    /// Nil for a solid in one of the finishes alone.
    public var material: NaturalMaterial?
    /// How a material with fibres (fur, plush, felt) is tuned: nil wears
    /// the material's own look (`fibreLook`).
    public var fibres: FibreLook?

    public static let deepest: Double = 4000

    public init(depth: Double, bevel: Double, finish: ExtrusionFinish, edge: ExtrusionEdge = .chamfer,
                material: NaturalMaterial? = nil) {
        let d = depth.isFinite ? min(max(depth, 1), Self.deepest) : 1
        self.depth = d
        self.bevel = bevel.isFinite ? min(max(bevel, 0), d / 2) : 0
        self.finish = finish
        self.edge = edge
        self.material = material
    }

    private enum CodingKeys: String, CodingKey { case depth, bevel, finish, edge, material, fibres }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(depth: try c.decode(Double.self, forKey: .depth),
                  bevel: try c.decode(Double.self, forKey: .bevel),
                  finish: try c.decode(ExtrusionFinish.self, forKey: .finish),
                  edge: try c.decodeIfPresent(ExtrusionEdge.self, forKey: .edge) ?? .round,
                  material: try? c.decodeIfPresent(NaturalMaterial.self, forKey: .material))
        fibres = try? c.decodeIfPresent(FibreLook.self, forKey: .fibres)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(depth, forKey: .depth)
        try c.encode(bevel, forKey: .bevel)
        try c.encode(finish, forKey: .finish)
        try c.encode(edge, forKey: .edge)
        try c.encodeIfPresent(material, forKey: .material)
        try c.encodeIfPresent(fibres, forKey: .fibres)
    }

    /// The tip and swing a square-on layer is given when it is extruded, so
    /// the block reads as a block straight away (Photoshop shows a new
    /// extrusion from an angle for the same reason).
    public static let standardTip: Double = 12
    public static let standardSwing: Double = -22

    /// A block in `finish` for letters `letterHeight` points tall (a cap's
    /// height; for a shape, its shorter side): as deep and as chamfered as
    /// that finish's share of the height, never thinner than a point deep or
    /// a quarter point of chamfer.
    public static func look(_ finish: ExtrusionFinish, letterHeight: Double) -> Extrusion {
        let height = letterHeight.isFinite ? max(letterHeight, 1) : 1
        let depth = max(1, (height * finish.depthShare * 2).rounded() / 2)
        let bevel = max(0.25, (height * finish.chamferShare * 4).rounded() / 4)
        return Extrusion(depth: depth, bevel: bevel, finish: finish, edge: .chamfer)
    }

    /// A new extrusion for a layer `size` big that is not words: the
    /// standard satin look, sized by its shorter side.
    public static func standard(for size: CGSize) -> Extrusion {
        look(.satin, letterHeight: Double(min(size.width, size.height)))
    }

    /// A new extrusion for `layer`: words are sized by their letters, not
    /// their box (a headline's box is mostly air), anything else by its
    /// shorter side.
    public static func standard(for layer: Layer) -> Extrusion {
        look(.satin, letterHeight: layer.extrusionLetterHeight)
    }

    // MARK: Room to turn in

    /// Extra room kept past the turned block's outline, in the units of the
    /// box: for the bevel's highlight and the edge's soft pixels.
    public static let roomMargin: CGFloat = 4

    /// The eight corners of the block `depth` deep standing on `box`, turned
    /// by `pose` about the box's middle, in the document's space (x right,
    /// y down, z toward the viewer). Tip first, then swing, the order a
    /// turned card takes them: positive tip sends the top away, positive
    /// swing the right side.
    public static func corners(box: CGRect, depth: Double, pose: ModelPose) -> [Point3D] {
        let cx = Double(box.midX), cy = Double(box.midY)
        let hw = Double(box.width) / 2, hh = Double(box.height) / 2, hd = depth / 2
        let tip = pose.rotationX * .pi / 180, swing = pose.rotationY * .pi / 180
        var out: [Point3D] = []
        for x in [-hw, hw] {
            for y in [-hh, hh] {
                for z in [-hd, hd] {
                    // Tipping the top (negative y) away moves it to negative z.
                    let y1 = y * cos(tip) - z * sin(tip)
                    let z1 = y * sin(tip) + z * cos(tip)
                    // Swinging the right side (positive x) away moves it to negative z.
                    let x2 = x * cos(swing) + z1 * sin(swing)
                    let z2 = -x * sin(swing) + z1 * cos(swing)
                    out.append(Point3D(x: cx + x2, y: cy + y1, z: z2))
                }
            }
        }
        return out
    }

    /// How much room past `box` on each side the picture of the block needs,
    /// seen from `view`: just enough for every corner of the turned block,
    /// plus `roomMargin`, however deep it is and whatever way it is turned.
    public static func room(box: CGRect, depth: Double, pose: ModelPose, view: ModelView) -> CGFloat {
        var minX = box.minX, maxX = box.maxX, minY = box.minY, maxY = box.maxY
        let view = self.view(view, clearOf: box, depth: depth, pose: pose)
        for corner in corners(box: box, depth: depth, pose: pose) {
            guard let seen = view.projectOntoPlane(corner) else { continue }
            minX = min(minX, seen.x); maxX = max(maxX, seen.x)
            minY = min(minY, seen.y); maxY = max(maxY, seen.y)
        }
        let reach = max(box.minX - minX, maxX - box.maxX, box.minY - minY, maxY - box.maxY, 0)
        return reach.rounded(.up) + roomMargin
    }

    /// `view` with the eye in front of the whole turned block
    /// (`ModelView.clear(of:)`): what it is drawn from.
    public static func view(_ view: ModelView, clearOf box: CGRect, depth: Double, pose: ModelPose) -> ModelView {
        view.clear(of: corners(box: box, depth: depth, pose: pose).map(\.z).max() ?? 0)
    }
}

extension Layer {

    /// Whether this layer's content has an outline to push back into a solid:
    /// words, shapes, paths, painted strokes and still pictures (a logo with
    /// a clear background extrudes as its shape). Not a clip, a model, a
    /// group or anything that draws what is below it.
    public var canExtrude: Bool {
        guard model == nil, movie == nil, device == nil else { return false }
        switch content {
        case .text, .annotation, .path, .paint: return true
        case .image: return true
        case .zoomCallout, .lens, .measure, .collage, .group, .sound: return false
        }
    }

    /// Whether this layer is drawn as a solid by the model renderer: a model,
    /// a layer extruded into one, or a picture shown inside a device.
    public var isSolid: Bool { model != nil || (extrusion != nil && canExtrude) || drawnDevice != nil }

    /// The extrusion this layer is drawn with, nil where it cannot carry one.
    public var drawnExtrusion: Extrusion? { canExtrude ? extrusion : nil }

    /// The height a look's depth and chamfer are measured against: words'
    /// cap height (about 0.72 of their size in the faces Photonz sets type
    /// in), anything else its shorter side.
    public var extrusionLetterHeight: Double {
        if case .text(let text) = content, text.fontSize > 0 {
            return Double(text.fontSize) * 0.72
        }
        return Double(min(frame.width, frame.height))
    }
}

extension PhotonzDocument {

    /// Whether any layer, inside a group or not, is a solid (a model, a
    /// shape made from numbers, an extruded block, a drawn device): a scene
    /// for a camera and a light to act on, turned or not.
    public var holdsSolid: Bool { allLayers.contains(where: \.isSolid) }

    /// Extrudes the layer `id` into a solid, or makes it flat again with nil,
    /// as one change. A layer square on to the camera is given the standard
    /// tip and swing so the block reads as one, unless there is a floor for
    /// it to stand on (`hasLitFloor`), where the camera and the light show it
    /// is a block and a tipped one would lean; and a document with no light
    /// is given the standard one (a solid with no light on it reads as flat).
    /// False where the layer cannot be extruded.
    @discardableResult
    public mutating func extrude(_ id: UUID, _ extrusion: Extrusion?) -> Bool {
        guard let layer = layer(id: id), layer.canExtrude else { return false }
        let onFloor = hasLitFloor
        updateLayer(id: id) { layer in
            layer.extrusion = extrusion
            guard extrusion != nil, !onFloor else { return }
            var turn = layer.turn3D ?? LayerTurn3D()
            if abs(turn.rotationX) < 1e-9 && abs(turn.rotationY) < 1e-9 {
                turn.rotationX = Extrusion.standardTip
                turn.rotationY = Extrusion.standardSwing
                layer.turn3D = turn
            }
        }
        if extrusion != nil, light == nil { light = SceneLight() }
        return true
    }
}
