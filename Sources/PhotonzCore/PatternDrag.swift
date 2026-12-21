import Foundation

// MARK: - Position Pattern: a pattern dragged into place on a face
//
// SketchUp's Position Texture, by hand: in the modelling view, Position
// Pattern (a face's right-click menu, Model > Shape) lets a drag on a face
// carry its pattern with the pointer, so what was under the pointer at the
// press stays under it, and a Shift drag turn it about the face's middle, the
// way a hand turns a sheet of paper pinned at its centre. The drag works in
// the face's plane, so the pointer may run off the face and keep going
// (`materials-go-on-any-part-of-a-model-and-lie-on-i`).

/// One drag of a pattern on a face: where it lay at the press, the face's
/// plane, where the press landed on it and the middle it turns about.
public struct PatternDrag: Hashable, Sendable {
    public let start: MaterialPlacement
    public let plane: ModelerPlane
    public let from: Vec3
    public let pivot: Vec3
    /// What is dragged: boards and photos lie level along a standing face.
    public let kind: MaterialPattern.Kind

    public init(start: MaterialPlacement, plane: ModelerPlane, from: Vec3, pivot: Vec3,
                kind: MaterialPattern.Kind = .noise) {
        self.kind = kind
        self.start = start.bounded
        self.plane = plane
        self.from = plane.project(from)
        self.pivot = plane.project(pivot)
    }

    /// Where the pointer's ray meets the face's plane; nil when it runs
    /// alongside or away from it.
    public func point(along ray: ModelerRay) -> Vec3? {
        ray.hit(plane).map { plane.project(ray.point(at: $0)) }
    }

    /// The placement with the pattern carried from `from` to `to`: shifted
    /// along its run and across it. A face the pattern lies edge on to
    /// (a wall under a whole part's level boards) follows the hand along the
    /// run only, since nothing shifts a pattern out of its own surface.
    public func slid(to: Vec3) -> MaterialPlacement {
        let axes = start.axes(of: kind, on: plane.normal)
        let d = plane.project(to) - from
        var p = start
        p.shiftAlong += d.dot(axes.along)
        p.shiftAcross += d.dot(axes.across)
        return p.bounded
    }

    /// Whether the pattern lies on this face, so a turn about the face's
    /// middle turns what the face shows; a face it lies edge on to has
    /// nothing to turn.
    public var canTurn: Bool {
        abs(start.axes(facing: nil).facing.dot(plane.normal)) > 0.99
    }

    /// The placement turned by the angle the hand went round the middle,
    /// from `from` to `to`, the middle keeping its place in the pattern.
    /// `snapping` lands the turn on a whole 15 degrees.
    public func turned(to: Vec3, snapping: Bool) -> MaterialPlacement {
        guard canTurn else { return start }
        let a = from - pivot, b = plane.project(to) - pivot
        guard a.length > 1e-9, b.length > 1e-9 else { return start }
        let n = plane.normal
        let swept = atan2(a.cross(b).dot(n), a.dot(b)) * 180 / .pi
        // Seen from the face's side; a face looking the other way from the
        // pattern's own facing sees its turns the other way round.
        let facing = start.axes(facing: nil).facing
        var turn = start.turn + (facing.dot(n) < 0 ? -swept : swept)
        if snapping { turn = (turn / 15).rounded() * 15 }
        var p = start
        p.turn = turn
        p = p.bounded
        // The middle stays where it was in the pattern.
        let was = start.axes(facing: nil), now = p.axes(facing: nil)
        p.shiftAlong = pivot.dot(now.along) - (pivot.dot(was.along) - start.shiftAlong)
        p.shiftAcross = pivot.dot(now.across) - (pivot.dot(was.across) - start.shiftAcross)
        return p.bounded
    }
}

extension ModelContent {

    /// Puts the pattern on `surface` (nil the whole model) where `placement`
    /// says. A surface showing the whole model's pattern takes its own copy
    /// of the material and pattern first, so moving it moves that face
    /// alone, as Position Texture does in SketchUp; the placement is set as
    /// given, facing and all, so nothing jumps. A surface with no pattern is
    /// left alone.
    public mutating func placePattern(_ placement: MaterialPlacement, on surface: String?) {
        guard pattern(for: surface) != nil else { return }
        if let surface, ownMaterial(for: surface) == nil, let inherited = material(for: surface) {
            let whole = wornEntry(for: nil)
            wear(inherited, on: surface)
            setPattern(whole?.pattern, on: surface)
        }
        setPlacement(placement, on: surface)
    }
}
