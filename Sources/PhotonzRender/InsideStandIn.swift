import CoreGraphics
import PhotonzCore

/// What a closed shape's inner glow and inner shadow read their inside from
/// when the shape's own fill does not cover it.
///
/// An inner cast is clipped to the layer's silhouette, and the silhouette of a
/// box drawn as an outline alone is its 2 point line: the glow landed on the
/// line and nowhere else, which reads as nothing happening (the user,
/// 2026-12-16: "if i apply an inner glow to an object without a fill, it
/// doesn't appear"). Photoshop draws a shape's inner effects inside the shape
/// even with its fill at nought, and so does this: the same layer, its inside
/// painted solid, is drawn down the same road the layer takes (its turn, its
/// reshape, its place in space) and its coverage is the inside the cast is
/// clipped to. Only its coverage is ever read, never its colour.
///
/// A shape whose fill already covers its inside needs none, so a filled shape
/// draws exactly what it always drew. What has no inside at all (an open path,
/// a line, an arrow, a highlight, words, a picture) keeps reading off what it
/// paints.
extension Layer {

    /// This layer with its inside painted solid, or nil when its inner effects
    /// should read off what it paints: it is not a closed shape, or its fill
    /// already covers its inside.
    var insideStandIn: Layer? {
        let solid = Paint(hex: "#000000")
        var copy = self
        switch content {
        case .annotation(var shape):
            guard shape.shape == .rectangle || shape.shape == .ellipse,
                  !Self.covers(shape.fill) else { return nil }
            shape.fill = solid
            copy.content = .annotation(shape)
        case .path(var path):
            guard path.isClosed, !Self.covers(path.fill) else { return nil }
            path.fill = solid
            copy.content = .path(path)
        default:
            return nil
        }
        return copy
    }

    /// Whether a fill paints every point of the inside it is given at full
    /// strength: a solid or a gradient with nothing see-through in it.
    private static func covers(_ fill: Paint?) -> Bool {
        guard let fill else { return false }
        let hexes = fill.isGradient ? fill.stops.map(\.hex) : [fill.hex]
        return hexes.allSatisfy { (RGBA(hex: $0)?.a ?? 1) >= 1 }
    }
}
