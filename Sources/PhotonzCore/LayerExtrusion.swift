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
public enum ExtrusionFinish: String, CaseIterable, Hashable, Codable, Sendable {
    /// Soft, no shine: painted plastic, card.
    case matte
    /// A clear coat over the colour: the shine of a glossy logo.
    case gloss
    /// The colour as metal: brushed gold, chrome when it is light.
    case metal

    /// As the panel and an agent say it.
    public var title: String {
        switch self {
        case .matte: "Matte"
        case .gloss: "Gloss"
        case .metal: "Metal"
        }
    }

    /// How rough the surface is, 0 a mirror and 1 chalk.
    public var roughness: Double {
        switch self {
        case .matte: 0.85
        case .gloss: 0.22
        case .metal: 0.3
        }
    }

    /// Whether the surface is metal (its colour tints its reflections).
    public var isMetal: Bool { self == .metal }
}

/// What makes a layer a solid: how far it is pushed back, how much of its
/// edge is bevelled, and its finish. Lengths are in the layer's own points.
public struct Extrusion: Hashable, Codable, Sendable {
    /// How deep the block is, front face to back.
    public var depth: Double
    /// How far the bevel rounds into each edge, front and back. Never more
    /// than half the depth, or the two bevels would meet.
    public var bevel: Double
    public var finish: ExtrusionFinish

    public static let deepest: Double = 4000

    public init(depth: Double, bevel: Double, finish: ExtrusionFinish) {
        let d = depth.isFinite ? min(max(depth, 1), Self.deepest) : 1
        self.depth = d
        self.bevel = bevel.isFinite ? min(max(bevel, 0), d / 2) : 0
        self.finish = finish
    }

    /// The tip and swing a square-on layer is given when it is extruded, so
    /// the block reads as a block straight away (Photoshop shows a new
    /// extrusion from an angle for the same reason).
    public static let standardTip: Double = 12
    public static let standardSwing: Double = -22

    /// A new extrusion for a layer `size` big: about a third as deep as the
    /// layer is short, with a small bevel, in gloss.
    public static func standard(for size: CGSize) -> Extrusion {
        let short = Double(min(size.width, size.height))
        let depth = max(2, (short * 0.35).rounded())
        let bevel = max(0.5, (depth * 0.08 * 2).rounded() / 2)
        return Extrusion(depth: depth, bevel: bevel, finish: .gloss)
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
    /// plus `roomMargin`. A block reaching past the eye gets a box's width.
    public static func room(box: CGRect, depth: Double, pose: ModelPose, view: ModelView) -> CGFloat {
        var minX = box.minX, maxX = box.maxX, minY = box.minY, maxY = box.maxY
        for corner in corners(box: box, depth: depth, pose: pose) {
            guard let seen = view.projectOntoPlane(corner) else { return max(box.width, box.height) }
            minX = min(minX, seen.x); maxX = max(maxX, seen.x)
            minY = min(minY, seen.y); maxY = max(maxY, seen.y)
        }
        let reach = max(box.minX - minX, maxX - box.maxX, box.minY - minY, maxY - box.maxY, 0)
        return min(reach.rounded(.up) + roomMargin, max(box.width, box.height) * 2)
    }
}

extension Layer {

    /// Whether this layer's content has an outline to push back into a solid:
    /// words, shapes, paths, painted strokes and still pictures (a logo with
    /// a clear background extrudes as its shape). Not a clip, a model, a
    /// group or anything that draws what is below it.
    public var canExtrude: Bool {
        guard model == nil, movie == nil else { return false }
        switch content {
        case .text, .annotation, .path, .paint: return true
        case .image: return true
        case .zoomCallout, .lens, .measure, .collage, .group, .sound: return false
        }
    }

    /// Whether this layer is drawn as a solid by the model renderer: a model,
    /// or a layer extruded into one.
    public var isSolid: Bool { model != nil || (extrusion != nil && canExtrude) }

    /// The extrusion this layer is drawn with, nil where it cannot carry one.
    public var drawnExtrusion: Extrusion? { canExtrude ? extrusion : nil }
}

extension PhotonzDocument {

    /// Extrudes the layer `id` into a solid, or makes it flat again with nil,
    /// as one change. A layer square on to the camera is given the standard
    /// tip and swing so the block reads as one, and a document with no light
    /// is given the standard one (a solid with no light on it reads as flat).
    /// False where the layer cannot be extruded.
    @discardableResult
    public mutating func extrude(_ id: UUID, _ extrusion: Extrusion?) -> Bool {
        guard let layer = layer(id: id), layer.canExtrude else { return false }
        updateLayer(id: id) { layer in
            layer.extrusion = extrusion
            guard extrusion != nil else { return }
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
