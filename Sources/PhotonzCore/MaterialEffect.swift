import CoreGraphics
import Foundation

// MARK: - A layer drawn as a lit solid

/// What a solid's surface is made of, which decides how the scene light
/// catches it.
public enum MaterialFinish: String, CaseIterable, Hashable, Codable, Sendable {
    /// Clay or soft plastic: shaded by the light, no shine.
    case matte
    /// Polished plastic or paint: shaded, with a tight bright highlight where
    /// the surface faces the light.
    case glossy
    /// Frosted glass: lightly shaded, milky, with a broad soft highlight and a
    /// bright rim along the edge that faces the light.
    case frosted

    public var title: String {
        switch self {
        case .matte: return "Matte"
        case .glossy: return "Glossy"
        case .frosted: return "Frosted"
        }
    }
}

/// A layer lit as a rounded solid by the scene light (`EffectKind.material`).
///
/// The surface is worked out from the layer's own outline, whatever drew it:
/// it rises from the edge and curves over to flat `curve` points in, so a
/// circle becomes a sphere, a fully rounded box a pill, a ring a tube bent
/// round, and a rounded box with a small curve a block with a flat top. Then
/// each point of it is lit by the document's one light (`SceneLight`), the
/// same light its shadows come from, so the bright side of every solid and
/// the side its shadow falls away from always agree. Non-destructive: drawn
/// at render time over what the layer paints, never baked into it.
public struct MaterialEffect: Hashable, Codable, Sendable {
    public var finish: MaterialFinish
    /// How far in from the edge the surface curves before it is flat, in
    /// document points, or nil for the whole of the shorter half, which makes
    /// any shape as round as it can be.
    public var roundness: Double?
    /// Whether it draws at all. Off keeps the finish.
    public var isOn: Bool

    /// How far the Roundness slider goes.
    public static let roundnessRange: ClosedRange<Double> = 0...400

    public init(finish: MaterialFinish = .glossy, roundness: Double? = nil, isOn: Bool = true) {
        self.finish = finish
        self.roundness = roundness.map { $0.isFinite ? min(max($0, 0), Self.roundnessRange.upperBound) : 0 }
        self.isOn = isOn
    }

    /// Whether it changes what the layer looks like.
    public var paints: Bool { isOn }

    /// How far in the surface curves on a layer of this size, in document
    /// points: the roundness asked for, never more than half the shorter side,
    /// since a curve past the middle has nothing to curve into.
    public func curve(forBox size: CGSize) -> Double {
        let half = Double(min(abs(size.width), abs(size.height))) / 2
        guard let roundness else { return half }
        return min(roundness, half)
    }

    /// Where the light comes from, as a unit vector in the layer's own frame
    /// with y up (the way the picture is drawn) and z out of the picture
    /// towards the viewer.
    ///
    /// The light belongs to the scene, so a layer turned on screen sees it
    /// from further round the other way: a layer turned 30 degrees clockwise
    /// has the light 30 degrees further counter-clockwise in its own frame.
    /// `layerRotationDegrees` is the layer's turn as the document states it,
    /// clockwise on screen.
    public static func lightDirection(_ light: SceneLight,
                                      layerRotationDegrees: Double) -> (x: Double, y: Double, z: Double) {
        let bounded = light.bounded
        let around = (bounded.angle + (layerRotationDegrees.isFinite ? layerRotationDegrees : 0)) * .pi / 180
        let up = bounded.altitude * .pi / 180
        return (x: cos(up) * cos(around), y: cos(up) * sin(around), z: sin(up))
    }
}

extension LayerStyle {

    /// The material that draws, or nil when there is none or it is off.
    public var material: MaterialEffect? {
        effects.compactMap(\.material).first(where: \.paints)
    }

    /// The material at a place in the list, or nil when the entry there is
    /// something else.
    public func materialEffect(at index: Int) -> MaterialEffect? { effect(at: index)?.material }

    /// Changes one material in place, and does nothing at all when the entry
    /// there is not one.
    public mutating func updateMaterialEffect(at index: Int, _ mutate: (inout MaterialEffect) -> Void) {
        guard var material = materialEffect(at: index) else { return }
        mutate(&material)
        effects[index] = .material(material)
    }
}

// MARK: - Props

/// The simple rounded solids a launch film sets its pieces among: each is a
/// plain shape wearing a Material, lifted a little off the set so the scene
/// light throws its shadow. Being a shape, every one is resized, recoloured,
/// keyed and turned like any other.
public enum PropKind: String, CaseIterable, Hashable, Codable, Sendable {
    case pill
    case tube
    case ring
    case sphere
    case block

    public var title: String {
        switch self {
        case .pill: return "Pill"
        case .tube: return "Tube"
        case .ring: return "Ring"
        case .sphere: return "Sphere"
        case .block: return "Block"
        }
    }

    /// How far off the set a new prop stands, in points: enough for its
    /// shadow to show beside it, close enough to read as resting there.
    public static let lift: Double = 40

    /// The size a new one is made at, in points.
    public var size: CGSize {
        switch self {
        case .pill: return CGSize(width: 320, height: 112)
        case .tube: return CGSize(width: 88, height: 340)
        case .ring: return CGSize(width: 240, height: 240)
        case .sphere: return CGSize(width: 220, height: 220)
        case .block: return CGSize(width: 280, height: 200)
        }
    }

    /// What it is painted, a different soft colour for each so a set of them
    /// reads as a set rather than as one thing five times.
    public var colorHex: String {
        switch self {
        case .pill: return "#FF7A59"
        case .tube: return "#7B61FF"
        case .ring: return "#FFC53D"
        case .sphere: return "#4C9AFF"
        case .block: return "#ECE6DD"
        }
    }

    /// The finish it is made in.
    public var finish: MaterialFinish {
        switch self {
        case .pill, .ring, .sphere: return .glossy
        case .tube: return .frosted
        case .block: return .matte
        }
    }

    /// The thickness of a ring's band, in points.
    static let ringBand: CGFloat = 40
    /// How round a block's edges are, in points: well short of its middle, so
    /// it has a flat top.
    static let blockCurve: CGFloat = 28

    /// A new prop of this kind, its middle at `center` (document points).
    public func layer(centeredAt center: CGPoint) -> Layer {
        let size = self.size
        let frame = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                           width: size.width, height: size.height)
        let short = min(size.width, size.height)
        var shape: AnnotationContent
        var roundness: Double?
        switch self {
        case .pill, .tube:
            shape = AnnotationContent(shape: .rectangle, strokeWidth: 0, colorHex: colorHex,
                                      cornerRadii: CornerRadii(short / 2), fillColorHex: colorHex)
        case .block:
            shape = AnnotationContent(shape: .rectangle, strokeWidth: 0, colorHex: colorHex,
                                      cornerRadii: CornerRadii(Self.blockCurve), fillColorHex: colorHex)
            roundness = Double(Self.blockCurve)
        case .sphere:
            shape = AnnotationContent(shape: .ellipse, strokeWidth: 0, colorHex: colorHex, fillColorHex: colorHex)
        case .ring:
            shape = AnnotationContent(shape: .ellipse, strokeWidth: 0, colorHex: colorHex, fillColorHex: nil)
            roundness = Double(Self.ringBand / 2)
        }
        shape.end = CGPoint(x: size.width, y: size.height)
        var layer = Layer(name: title, content: .annotation(shape), frame: frame)
        layer.style.effects = [.material(MaterialEffect(finish: finish, roundness: roundness))]
        if self == .ring {
            layer.style.borderWidth = Self.ringBand
            layer.style.borderColorHex = colorHex
            layer.style.borderPosition = .inside
        }
        layer.turn3D = LayerTurn3D(depth: Self.lift)
        return layer
    }
}
