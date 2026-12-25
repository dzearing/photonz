import Foundation

// MARK: - Offset: a face's outline copied a set distance inside or outside it
//
// SketchUp's Offset tool. Inward, the copy is cut into the face, so the inset
// is a face of its own, ready to push in or through (a window recess, a
// picture frame's opening). Outward, the copy is drawn round the face: on the
// face it sits in (a rectangle drawn on a wall), or as a free frame round a
// lone face on the ground. A face of a solid has nothing outside it in its own
// plane to draw on, so outward there is refused rather than leaving lines
// hanging in the air (SketchUp would; our solids stay sound).
//
// The outline copied is the one the face shows, cut back where its edges are
// rounded or bevelled (`ModelerBody.seenSides`): never where its edges were
// before. The copy is worked out in `ModelerOffsetPath.swift`.

extension ModelerBody {

    /// The outline of `faceID` copied `distance` outside it (positive) or
    /// inside it (negative), corners sharp or `round`ed. Inward returns the
    /// inset face; outward the ring between the copy and the face. Nothing
    /// changes when it cannot be done: `tooFewCorners` when it is so far in
    /// the outline folds over, `outsideFace` when it runs off the face it is
    /// drawn on (or out of a face of a solid).
    ///
    /// With `hole` (1 for the face's first hole, and so on) it is that hole's
    /// outline that is copied, outward only (away from the hole, into the
    /// face): a frame round a window cut through a wall. The frame is
    /// returned, the hole inside it.
    ///
    /// Rounded corners take `radius`, or `distance` when it is nil; one there
    /// is no room for is held to the largest that fits (`offsetCorner`).
    @discardableResult
    public mutating func offset(_ faceID: Int, hole: Int = 0, by distance: Double, round: Bool = false, radius: Double? = nil) throws -> Int {
        let saved = self
        do {
            let id = try offsetUnchecked(faceID, hole: hole, by: distance, round: round, radius: radius)
            if let problem = check(changedSince: saved).first { throw ModelerError.wouldBreak(problem) }
            return id
        } catch {
            self = saved
            throw error
        }
    }

    /// The copy `offset` would draw, as a closed run of points (the first
    /// repeated at the end), for a view to show while the distance is
    /// chosen; nil when it cannot be drawn.
    /// `soft` is the body's rounds as built, when the caller has them: a
    /// pointer moving asks this every frame.
    public func offsetOutline(_ faceID: Int, hole: Int = 0, by distance: Double, round: Bool, radius: Double? = nil, soft: ModelerSoftened? = nil) -> [Vec3]? {
        offsetCopy(faceID, hole: hole, by: distance, round: round, radius: radius, soft: soft)?.outline
    }

    /// `offsetOutline`, and the radius its corners came out with (nil when
    /// they are sharp, or there are none).
    public func offsetCopy(_ faceID: Int, hole: Int = 0, by distance: Double, round: Bool, radius: Double? = nil,
                           soft: ModelerSoftened? = nil) -> (outline: [Vec3], corner: ModelerOffsetCorner?)? {
        guard let (sides, plane) = seenSides(faceID, hole: hole, soft: soft),
              let path = try? OffsetPath(sides, plane: plane, by: distance, round: round, radius: radius) else { return nil }
        let pts = path.samples(detail: .standard)
        guard let first = pts.first else { return nil }
        return (pts + [first], path.corner)
    }

    /// Signed distance from `p` (on the face's plane) to the outline the face
    /// shows: negative inside, positive outside. Nil for a face that is not
    /// flat. With `sharp`, to where its edges were before any rounding (a
    /// shell's walls are as thick as they are in from there).
    public func offsetDistance(of p: Vec3, from faceID: Int, hole: Int = 0, soft: ModelerSoftened? = nil,
                               sharp: Bool = false) -> Double? {
        guard let (sides, plane) = seenSides(faceID, hole: hole, soft: soft, sharp: sharp), !sides.isEmpty else { return nil }
        let q = plane.local(p)
        let far = Self.distance(q, to: sides)
        return OffsetPath.isInside(q, sides, ring: Self.ring(sides, detail: .standard)) ? -far : far
    }

    /// What Offset works on when things are picked first (SketchUp's
    /// pre-selection): one face, or edges that are exactly one loop of a
    /// face, its outline (`hole` 0) before a hole's. Nil for anything else.
    public func offsetSource(for picks: [ModelerPick]) -> (face: Int, hole: Int)? {
        if picks.count == 1, case .face(let f) = picks[0], faces[f] != nil { return (f, 0) }
        var picked = Set<Int>()
        for p in picks {
            guard case .edge(let e) = p else { return nil }
            picked.insert(e)
        }
        guard !picked.isEmpty else { return nil }
        var hole: (face: Int, hole: Int)?
        for (fid, f) in faces.sorted(by: { $0.key < $1.key }) {
            guard case .plane = f.surface else { continue }
            for (li, l) in f.loops.enumerated() where Set(l.map(\.edge)) == picked {
                if li == 0 { return (fid, 0) }
                if hole == nil { hole = (fid, li) }
            }
        }
        return hole
    }

    static func distance2(_ q: (Double, Double), _ a: (Double, Double), _ b: (Double, Double)) -> Double {
        let dx = b.0 - a.0, dy = b.1 - a.1
        let len2 = dx * dx + dy * dy
        var t = len2 > 0 ? ((q.0 - a.0) * dx + (q.1 - a.1) * dy) / len2 : 0
        t = min(1, max(0, t))
        return hypot(q.0 - (a.0 + dx * t), q.1 - (a.1 + dy * t))
    }

    private mutating func offsetUnchecked(_ faceID: Int, hole: Int, by distance: Double, round: Bool, radius: Double?) throws -> Int {
        guard let f = faces[faceID] else { throw ModelerError.noSuchFace }
        guard case .plane(let plane) = f.surface, let outer = f.loops.first else { throw ModelerError.notAFlatFace }
        guard distance.isFinite, abs(distance) > Self.tolerance * 100 else { throw ModelerError.zeroDistance }
        if hole > 0 {
            // Round a hole: outward, on this face; into the hole there is
            // nothing to draw on.
            guard let (ring, _) = seenSides(faceID, hole: hole) else { throw ModelerError.noSuchFace }
            guard distance > 0 else { throw ModelerError.outsideFace }
            let path = try OffsetPath(ring, plane: plane, by: distance, round: round, radius: radius)
            let samples = path.samples(detail: .coarse)
            return try place(build(path), outline: samples, in: faceID)
        }
        guard let (sides, _) = seenSides(faceID) else { throw ModelerError.notAFlatFace }
        let path = try OffsetPath(sides, plane: plane, by: distance, round: round, radius: radius)
        let samples = path.samples(detail: .coarse)
        if distance < 0 {
            let loop = build(path)
            return try place(loop, outline: samples, in: faceID)
        }
        // Outward: on the face this one is an island in, else round a lone face.
        let edgeSet = Set(outer.map(\.edge))
        var host: Int?
        var shared = false
        for (fid, other) in faces where fid != faceID {
            for (li, l) in other.loops.enumerated() where l.contains(where: { edgeSet.contains($0.edge) }) {
                shared = true
                if li > 0, Set(l.map(\.edge)) == edgeSet, case .plane(let p)? = faces[fid]?.surface,
                   p.coincidence(with: plane), p.normal.dot(plane.normal) > 0 {
                    host = fid
                }
            }
        }
        if let host {
            let loop = build(path)
            return try place(loop, outline: samples, in: host)
        }
        guard !shared else { throw ModelerError.outsideFace }
        let loop = build(path)
        return addFace(.plane(plane), [loop, outer.reversed().map(\.reversed)])
    }

    /// The vertices and edges of an offset path, as a loop.
    private mutating func build(_ path: OffsetPath) -> [Coedge] {
        if case .circle(let c, let r) = path.shape {
            let v = addVertex(c + path.plane.u * r)
            return [Coedge(edge: addEdge(.arc(centre: c, axis: path.plane.normal, radius: r), v, v), forward: true)]
        }
        guard case .pieces(let pieces) = path.shape, !pieces.isEmpty else { return [] }
        // Each piece's start corner; a piece ends where the next begins.
        let starts = pieces.map { addVertex($0.start) }
        var loop: [Coedge] = []
        for (i, piece) in pieces.enumerated() {
            let a = starts[i], b = starts[(i + 1) % starts.count]
            loop.append(Coedge(edge: addEdge(piece.curve, a, b), forward: true))
        }
        return loop
    }
}

extension ModelerStep {
    /// An outline copied a distance inside or outside a face or a hole.
    var isOffset: Bool {
        switch self {
        case .offset, .offsetHole: true
        default: false
        }
    }

    /// An offset whose corners are rounded.
    var roundsCorners: Bool {
        switch self {
        case .offset(_, _, let round, _), .offsetHole(_, _, _, let round, _): round
        default: false
        }
    }
}

// MARK: - Corners held to what fits

extension ModelerBody {
    /// What to tell an agent of the offsets in `steps`, run on this body, whose
    /// corners were asked for rounder than fit: which step, and the radius they
    /// got. Empty when every radius asked for was made.
    public func heldCorners(_ steps: [ModelerStep]) -> [String] {
        func inner(_ step: ModelerStep) -> ModelerStep { if case .finish(.made(let made, _)) = step { made } else { step } }
        guard let final = steps.lastIndex(where: { inner($0).cornerRadius != nil }) else { return [] }
        var body = self, last: Int?, held: [String] = []
        for (i, step) in steps[...final].enumerated() {
            let copy: (outline: [Vec3], corner: ModelerOffsetCorner?)? = switch inner(step) {
            case .offset(let choice, let d, true, let radius?):
                (try? body.face(choice, last: last)).flatMap { body.offsetCopy($0, by: d, round: true, radius: radius) }
            case .offsetHole(let choice, let hole, let d, true, let radius?):
                (try? body.face(choice, last: last)).flatMap { body.offsetCopy($0, hole: hole, by: d, round: true, radius: radius) }
            default: nil
            }
            if let corner = copy?.corner, corner.isHeld, let asked = inner(step).cornerRadius {
                held.append(String(format: "step %d: radius %g held to %.4g, the largest that fits", i + 1, asked, corner.radius))
            }
            guard let made = try? body.runOne(step, last: last) else { break }
            last = made
        }
        return held
    }
}

extension ModelerStep {
    /// The radius asked for an offset's corners.
    var cornerRadius: Double? {
        switch self {
        case .offset(_, _, true, let radius), .offsetHole(_, _, _, true, let radius): radius
        default: nil
        }
    }
}
