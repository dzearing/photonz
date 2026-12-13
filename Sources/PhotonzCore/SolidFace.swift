import CoreGraphics
import Foundation

// MARK: - The faces of a solid, for what is put on them
//
// Words, a picture or a clip put ON a solid (a terminal on a glass pane, a
// label on a crate) are part of it: drawn into the face by the renderer, so
// they move, turn, light and blur with the solid and never drift off it
// under a real lens (task `words-and-pictures-put-on-a-3d-pane-stay-on-it-t`).
// Before, words were their own layer standing a little in front of the
// glass, and a close-up's perspective slid them off it.
//
// A face is worked out from the solid's numbers, never from its mesh, so a
// solid made before faces had names has them too. The layer shown there is a
// `ModelScreen` whose surface is the face's title and whose `area` says where
// on the face it sits.

/// One flat face of a box, named as a person standing in front of it would.
public enum SolidFace: String, CaseIterable, Codable, Hashable, Sendable {
    case front, back, left, right, top, bottom

    /// Its name in the panel and to an agent: Front, Back, Left and so on.
    public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    /// The face named `title`, any case.
    public init?(title: String) {
        self.init(rawValue: title.lowercased())
    }

    /// Out of the solid, in its own space (y up, the front toward +z).
    public var normal: SIMD3<Double> {
        switch self {
        case .front: SIMD3(0, 0, 1)
        case .back: SIMD3(0, 0, -1)
        case .left: SIMD3(-1, 0, 0)
        case .right: SIMD3(1, 0, 0)
        case .top: SIMD3(0, 1, 0)
        case .bottom: SIMD3(0, -1, 0)
        }
    }

    /// The point of the face a picture's `s` (left to right) and `t` (top
    /// to bottom), each 0 to 1, lands on, seen from outside the face, for a
    /// solid `extent` big centred on its middle. The top is the face's
    /// upper edge; for the top and bottom, the back edge and the front edge.
    public func point(s: Double, t: Double, extent e: SIMD3<Double>) -> SIMD3<Double> {
        let h = e / 2
        switch self {
        case .front: return SIMD3((2 * s - 1) * h.x, (1 - 2 * t) * h.y, h.z)
        case .back: return SIMD3((1 - 2 * s) * h.x, (1 - 2 * t) * h.y, -h.z)
        case .left: return SIMD3(-h.x, (1 - 2 * t) * h.y, (2 * s - 1) * h.z)
        case .right: return SIMD3(h.x, (1 - 2 * t) * h.y, (1 - 2 * s) * h.z)
        case .top: return SIMD3((2 * s - 1) * h.x, h.y, (2 * t - 1) * h.z)
        case .bottom: return SIMD3((2 * s - 1) * h.x, -h.y, (1 - 2 * t) * h.z)
        }
    }

    /// The face's size in canvas points, for a solid `width` by `height`
    /// on the canvas and `depth` points front to back.
    public func size(width: Double, height: Double, depth: Double) -> CGSize {
        switch self {
        case .front, .back: CGSize(width: width, height: height)
        case .left, .right: CGSize(width: depth, height: height)
        case .top, .bottom: CGSize(width: width, height: depth)
        }
    }
}

extension SolidPrimitive {
    /// The flat faces something can be put on: a box's six.
    public var faces: [SolidFace] {
        kind == .box ? SolidFace.allCases : []
    }

    /// How far front to back it is, in points, for a solid `width` wide.
    public func depthInPoints(width: Double) -> Double {
        width * bounded.depth
    }
}

extension ModelContent {
    /// The names of the faces something can be put on (a solid box's).
    public var faceNames: [String] { (primitive?.faces ?? []).map(\.title) }

    /// Every name set_model's surface takes for a picture: the file's
    /// surfaces, then a solid's faces.
    public var showSurfaces: [String] { materials + faceNames }

    /// The face named `surface`, where it is one of this solid's.
    public func face(named surface: String) -> SolidFace? {
        guard let face = SolidFace(title: surface), primitive?.faces.contains(face) == true,
              face.title == surface else { return nil }
        return face
    }

    /// Keeps the screens the solid remade as `solid` (its surfaces now
    /// `materials`) still has a place for, and lets the rest go.
    public mutating func keepScreens(for solid: SolidPrimitive?, materials: [String]) {
        let faces = Set((solid?.faces ?? []).map(\.title))
        let kept = screens?.filter { materials.contains($0.material) || faces.contains($0.material) }
        screens = (kept?.isEmpty ?? true) ? nil : kept
    }
}

extension SolidFace {
    /// `area`, a place on a face as shares of it, kept on the face: as it is
    /// when it lies on it; slid on at its own size when it only hangs past
    /// an edge; shrunk to fit, its own shape kept, when it is bigger than the
    /// face. Until 2026-12-12 a screenshot filling a video's canvas, shown on
    /// a small pane, kept its whole size: its sheet hung past the pane on
    /// every side and through the floor of the lit set (Lamplighter pass 7).
    public static func keptOnFace(_ area: CGRect) -> CGRect {
        let a = area.standardized
        guard a.width.isFinite, a.height.isFinite, a.width > 0, a.height > 0,
              a.minX.isFinite, a.minY.isFinite else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        let slack = 1e-9
        if a.minX >= -slack, a.minY >= -slack, a.maxX <= 1 + slack, a.maxY <= 1 + slack { return area }
        let k = min(1, 1 / max(a.width, a.height))
        let w = a.width * k, h = a.height * k
        let x = min(max(a.midX - w / 2, 0), 1 - w)
        let y = min(max(a.midY - h / 2, 0), 1 - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }
}

extension Layer {
    /// Whether this layer can be shown on a solid's face: words, a picture,
    /// a clip, a shape, a path or a painting, standing on its own.
    public var canGoOnAFace: Bool {
        guard model == nil, device == nil, extrusion == nil else { return false }
        switch content {
        case .image, .text, .annotation, .path, .paint: return true
        default: return false
        }
    }
}

extension PhotonzDocument {
    /// Where `source` sits on `face` of the solid `solid`, as shares of the
    /// face (top-left origin): on the front, where it lies over the solid's
    /// box on the canvas; on the back, the same seen from behind; on any
    /// other face, its own shape as big as fits with a margin, in the middle.
    /// Never past the face's edges (`SolidFace.keptOnFace`): a screenshot
    /// filling the canvas, shown on a small pane, is fitted onto it whole.
    public static func faceArea(of source: CGRect, on face: SolidFace, of solid: Layer) -> CGRect {
        let box = solid.frame
        guard box.width > 0, box.height > 0, source.width > 0, source.height > 0 else {
            return CGRect(x: 0, y: 0, width: 1, height: 1)
        }
        let over = CGRect(x: (source.minX - box.minX) / box.width, y: (source.minY - box.minY) / box.height,
                          width: source.width / box.width, height: source.height / box.height)
        switch face {
        case .front:
            return SolidFace.keptOnFace(over)
        case .back:
            return SolidFace.keptOnFace(CGRect(x: 1 - over.maxX, y: over.minY, width: over.width, height: over.height))
        case .left, .right, .top, .bottom:
            let depth = solid.model?.primitive?.depthInPoints(width: Double(box.width)) ?? Double(box.width)
            let size = face.size(width: Double(box.width), height: Double(box.height), depth: depth)
            guard size.width > 0, size.height > 0 else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
            let fill = 0.85
            let k = min(fill * size.width / source.width, fill * size.height / source.height)
            let w = source.width * k / size.width, h = source.height * k / size.height
            return CGRect(x: (1 - w) / 2, y: (1 - h) / 2, width: w, height: h)
        }
    }
}
