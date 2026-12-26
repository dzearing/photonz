import Foundation

// MARK: - Offset: a face's outline copied a set distance inside or outside it
//
// SketchUp's Offset tool. Inward, the copy is cut into the face, so the inset
// is a face of its own, ready to push in or through (a window recess, a
// picture frame's opening). Outward, the copy is drawn round the face: on the
// face it sits in (a rectangle drawn on a wall), or as a free frame round a
// lone face on the ground. A face of a solid has nothing outside it in its own
// plane to draw on, so outward there is refused rather than leaving lines
// hanging in the air (SketchUp would; our solids stay sound), and the reason
// names what stops it (`ModelerOffsetStop`).
//
// The outline copied is the one the face shows, cut back where its edges are
// rounded or bevelled (`ModelerBody.seenSides`): never where its edges were
// before. The copy is worked out in `ModelerOffsetPath.swift`.

extension ModelerBody {

    /// The outline of `faceID` copied `distance` outside it (positive) or
    /// inside it (negative), corners sharp or `round`ed. Inward returns the
    /// inset face; outward the ring between the copy and the face. Nothing
    /// changes when it cannot be done: `tooFewCorners` when it is so far in
    /// the outline folds over, `cannotOffset` when it runs off the face it is
    /// drawn on, meets another shape there, or has no face to be drawn on (out
    /// of a face of a solid).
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
            guard distance > 0 else { throw ModelerError.cannotOffset(.noFaceThere) }
            let path = try OffsetPath(ring, plane: plane, by: distance, round: round, radius: radius)
            let samples = path.samples(detail: .coarse)
            return try placeCopy(build(path), outline: samples, in: faceID)
        }
        guard let (sides, _) = seenSides(faceID) else { throw ModelerError.notAFlatFace }
        let path = try OffsetPath(sides, plane: plane, by: distance, round: round, radius: radius)
        let samples = path.samples(detail: .coarse)
        if distance < 0 {
            return try placeCopy(build(path), outline: samples, in: faceID)
        }
        // Outward: on the face this one is an island in, else round a lone face.
        let ground = offsetGround(faceID)
        switch ground {
        case .face(let host):
            return try placeCopy(build(path), outline: samples, in: host)
        case .loose:
            return addFace(.plane(plane), [build(path), outer.reversed().map(\.reversed)])
        case .beside, .nothing:
            throw ModelerError.cannotOffset(offsetStop(samples, on: ground) ?? .runsOff)
        }
    }

    /// `place`, saying what stopped the copy.
    private mutating func placeCopy(_ loop: [Coedge], outline: [Vec3], in host: Int) throws -> Int {
        do {
            return try place(loop, outline: outline, in: host)
        } catch ModelerError.outsideFace {
            throw ModelerError.cannotOffset(offsetStop(outline, on: .face(host)) ?? .runsOff)
        }
    }

    // MARK: What a copy is drawn on

    /// What lies round a face, for its outline to be copied outward onto.
    enum OffsetGround: Hashable, Sendable {
        /// The face it was drawn on, all the way round.
        case face(Int)
        /// Nothing, and it is no part of a solid: the copy is a free frame.
        case loose
        /// Flat with it along some of its sides only (these faces and
        /// itself): a door down to the wall's edge, half of a split top.
        case beside([Int])
        /// Nothing in its plane: a face of a solid.
        case nothing
    }

    func offsetGround(_ faceID: Int, hole: Int = 0) -> OffsetGround {
        if hole > 0 { return .face(faceID) }
        guard let f = faces[faceID], case .plane(let plane) = f.surface, let outer = f.loops.first else { return .nothing }
        let own = Set(outer.map(\.edge))
        var shared = false
        var flat: [Int] = []
        for (id, other) in faces where id != faceID {
            for (i, l) in other.loops.enumerated() where l.contains(where: { own.contains($0.edge) }) {
                shared = true
                guard case .plane(let p) = other.surface, p.coincidence(with: plane), p.normal.dot(plane.normal) > 0 else { continue }
                if i > 0, Set(l.map(\.edge)) == own { return .face(id) }
                if !flat.contains(id) { flat.append(id) }
            }
        }
        return !shared ? .loose : flat.isEmpty ? .nothing : .beside(flat.sorted() + [faceID])
    }

    /// What stops a copy with this outline on `ground`; nil when it lies clear
    /// on it. With `soft`, the face ends where its rounds and bevels begin,
    /// as it is seen.
    func offsetStop(_ outline: [Vec3], on ground: OffsetGround, soft: ModelerSoftened? = nil) -> ModelerOffsetStop? {
        switch ground {
        case .nothing: return .noFaceThere
        case .loose: return nil
        case .face(let host):
            guard case .plane(let plane)? = faces[host]?.surface, let loops = faces[host]?.loops else { return .noFaceThere }
            let points = outline.map(plane.local)
            let rings = loops.map { polygon(of: $0, detail: .coarse).map(plane.local) }
            guard let whole = rings.first else { return .noFaceThere }
            let seen = soft == nil ? nil : seenSides(host, soft: soft).map { Self.ring($0.sides, detail: .standard) }
            guard points.allSatisfy({ ModelerTriangulate.contains(whole, $0, strictly: true) }), !ModelerTriangulate.crosses(points, whole),
                  seen.map({ s in points.allSatisfy { ModelerTriangulate.contains(s, $0, strictly: false) } && !ModelerTriangulate.crosses(points, s) }) ?? true
            else { return .runsOff }
            let met = rings.dropFirst().contains { hole in
                points.contains { ModelerTriangulate.contains(hole, $0, strictly: false) } || ModelerTriangulate.crosses(points, hole)
            }
            return met ? .crosses : nil
        case .beside(let flat):
            // Never clear of the lines between them.
            let on: [(plane: ModelerPlane, ring: [ModelerTriangulate.Point])] = flat.compactMap { id in
                guard case .plane(let p)? = faces[id]?.surface, let l = faces[id]?.loops.first else { return nil }
                return (p, polygon(of: l, detail: .coarse).map(p.local))
            }
            let all = outline.indices.flatMap { i in [outline[i], (outline[i] + outline[(i + 1) % outline.count]) / 2] }
            let isOn = all.allSatisfy { p in on.contains { ModelerTriangulate.contains($0.ring, $0.plane.local(p), strictly: false) } }
            return isOn ? .crosses : .runsOff
        }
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

    /// An outline copied outside a face, or round a hole.
    var offsetsOutward: Bool {
        switch self {
        case .offset(_, let d, _, _), .offsetHole(_, _, let d, _, _): d > 0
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
