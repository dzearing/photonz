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
    /// A pane of clear glass: the picture keeps its colours, with a thin lit
    /// bevel round its edge, a soft sheen across its face, and, once it is
    /// turned in space, a visible thickness along the edges that come toward
    /// the viewer, lit by the same light. What a launch film makes of an app
    /// window set on a stage (`GlassSlab`).
    case glass

    public var title: String {
        switch self {
        case .matte: return "Matte"
        case .glossy: return "Glossy"
        case .frosted: return "Frosted"
        case .glass: return "Glass"
        }
    }

    /// Whether the finish is a flat pane rather than a rounded solid: its
    /// surface only curves at a thin bevel round the edge, whatever the size.
    public var isPane: Bool { self == .glass }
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
    /// How thick the layer stands once it is turned in space, in document
    /// points: the edge a turned pane shows along its sides. Nil is the
    /// finish's own (`thickness(forBox:)`): a share of the shorter side for
    /// Glass, none for the rest. Seen square on, it shows nothing.
    public var thickness: Double?

    /// How far the Roundness slider goes.
    public static let roundnessRange: ClosedRange<Double> = 0...400
    /// How far the Thickness slider goes.
    public static let thicknessRange: ClosedRange<Double> = 0...200

    public init(finish: MaterialFinish = .glossy, roundness: Double? = nil, isOn: Bool = true,
                thickness: Double? = nil) {
        self.finish = finish
        self.roundness = roundness.map { $0.isFinite ? min(max($0, 0), Self.roundnessRange.upperBound) : 0 }
        self.isOn = isOn
        self.thickness = thickness.map { $0.isFinite ? min(max($0, 0), Self.thicknessRange.upperBound) : 0 }
    }

    /// Whether it changes what the layer looks like.
    public var paints: Bool { isOn }

    /// How far in the surface curves on a layer of this size, in document
    /// points: the roundness asked for, never more than half the shorter side,
    /// since a curve past the middle has nothing to curve into. A pane left
    /// alone curves only at a thin bevel (`paneBevel(forBox:)`).
    public func curve(forBox size: CGSize) -> Double {
        let half = Double(min(abs(size.width), abs(size.height))) / 2
        guard let roundness else { return finish.isPane ? Self.paneBevel(forBox: size) : half }
        return min(roundness, half)
    }

    /// The bevel a pane's edge curves over when nobody set its roundness:
    /// about one part in seventy of its shorter side, at least 3 points, so a
    /// window shows a thin lit edge rather than a pillow.
    public static func paneBevel(forBox size: CGSize) -> Double {
        let short = Double(min(abs(size.width), abs(size.height)))
        return min(max(short / 70, 3), short / 2)
    }

    /// This material with a pane's bevel and thickness written down for a
    /// layer of this size, where they were left to the finish: what the
    /// panel's Glass and the plus's Glass arrive with, so the Roundness and
    /// Thickness sliders read the numbers the picture is drawn with. Any
    /// other finish, or one already set, comes back as it was.
    public func settled(forBox size: CGSize) -> MaterialEffect {
        guard finish.isPane else { return self }
        var settled = self
        if settled.roundness == nil { settled.roundness = (Self.paneBevel(forBox: size) * 10).rounded() / 10 }
        if settled.thickness == nil { settled.thickness = (thickness(forBox: size) * 10).rounded() / 10 }
        return settled
    }

    /// How thick the layer stands on a box of this size, in document points.
    /// Glass left alone is a twelfth of its shorter side, between 6 and 120
    /// points: a 1240 by 814 window is a 68 point pane, which turned the way a
    /// product shot turns it shows an edge 15 to 25 pixels wide at 1080. Every other finish
    /// is as thin as the layer unless somebody gives it a thickness.
    public func thickness(forBox size: CGSize) -> Double {
        if let thickness { return thickness }
        guard finish.isPane else { return 0 }
        let short = Double(min(abs(size.width), abs(size.height)))
        return min(max(short / 12, 6), 120)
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

    /// Where the light comes from in the scene itself, as a unit vector in the
    /// document's space: x right, y DOWN, z toward the viewer (`Space3D`).
    public static func sceneLightDirection(_ light: SceneLight) -> (x: Double, y: Double, z: Double) {
        let bounded = light.bounded
        let around = bounded.angle * .pi / 180
        let up = bounded.altitude * .pi / 180
        return (x: cos(up) * cos(around), y: -cos(up) * sin(around), z: sin(up))
    }

    /// The way to the camera in the layer's own frame (y up, z out of the
    /// picture), once turned on screen and in space: straight out of the
    /// picture with no turn in space.
    public static func viewDirection(layerRotationDegrees: Double, turn: Matrix3?) -> (x: Double, y: Double, z: Double) {
        guard let turn, turn != .identity, let back = turn.inverted else { return (0, 0, 1) }
        let local = back.apply(Point3D(x: 0, y: 0, z: 1))
        let length = (local.x * local.x + local.y * local.y + local.z * local.z).squareRoot()
        guard length > 1e-9, length.isFinite else { return (0, 0, 1) }
        let x = local.x / length, y = -local.y / length, z = local.z / length
        let turnBy = (layerRotationDegrees.isFinite ? layerRotationDegrees : 0) * .pi / 180
        return (x: x * cos(turnBy) - y * sin(turnBy), y: x * sin(turnBy) + y * cos(turnBy), z: z)
    }

    /// Where the light comes from in the layer's own frame (y up, z out of
    /// the picture) once the layer is turned in space as well as on screen:
    /// `turn` is the turn in space (`Affine3D.m`) its picture is carried
    /// through after its flat turn. A layer tipped back faces the light more
    /// squarely when the light is overhead, and its edges catch the light
    /// from further round as it swings. With no turn in space it is exactly
    /// `lightDirection(_:layerRotationDegrees:)`.
    public static func lightDirection(_ light: SceneLight, layerRotationDegrees: Double,
                                      turn: Matrix3?) -> (x: Double, y: Double, z: Double) {
        guard let turn, turn != .identity, let back = turn.inverted else {
            return lightDirection(light, layerRotationDegrees: layerRotationDegrees)
        }
        let scene = sceneLightDirection(light)
        let local = back.apply(Point3D(x: scene.x, y: scene.y, z: scene.z))
        let length = (local.x * local.x + local.y * local.y + local.z * local.z).squareRoot()
        guard length > 1e-9, length.isFinite else {
            return lightDirection(light, layerRotationDegrees: layerRotationDegrees)
        }
        // Into the picture's own frame, y up, then round by the flat turn the
        // way the light's angle is.
        let x = local.x / length, y = -local.y / length, z = local.z / length
        let turnBy = (layerRotationDegrees.isFinite ? layerRotationDegrees : 0) * .pi / 180
        return (x: x * cos(turnBy) - y * sin(turnBy), y: x * sin(turnBy) + y * cos(turnBy), z: z)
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
