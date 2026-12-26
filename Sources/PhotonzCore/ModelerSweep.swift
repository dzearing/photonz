import Foundation

// MARK: - Follow Path: a profile swept along a path
//
// A flat profile (a moulding's outline: straight runs, arcs and Bezier curves,
// holes allowed) carried along a path in 3D (straight runs, arcs, Bezier
// curves and helices, open or closed) into a solid. SketchUp calls this Follow
// Me. What it gets wrong on curves, and what this does instead:
//
// * No twist. The profile is carried by a rotation-minimising frame: at every
//   joint of the path the frame turns by the smallest rotation that takes the
//   way in to the way out (the discrete form of the double-reflection frame,
//   Wang et al. 2008), so on a 3D path the profile never spins about the
//   path. Or it is held level: its up stays as near world up as the path
//   allows, so a handrail stays upright down a spiral. A closed path's frame
//   is turned back evenly along its length so its two ends meet.
// * Clean mitres. Every joint's cross-section lies on the plane halving the
//   angle between the way in and the way out, and each profile point runs in a
//   straight line between joints, so at a sharp corner (inner or outer, any
//   angle under 170 degrees) the two runs meet exactly, and on a straight run
//   the cross-section cut square to the path is the drawn profile.
// * Tight bends trimmed, not folded. Where the path bends tighter than the
//   profile reaches (a joint's inner mitre point would run backwards past the
//   next one), each profile point's track is trimmed the way an offset curve
//   is: the backwards run is cut out and the track goes straight to where its
//   line in meets its line out. The folded part never becomes inside-out or
//   overlapping faces, and the sweep says where it trimmed.
// * True curves kept. The profile and path are stored as the curves they are;
//   triangles are made at whatever smoothness is asked for when drawing.
//
// Pure value types, no rendering: `ModelerBody` keeps its sweeps and adds them
// to its mesh. Tests: `ModelerSweepTests`.

/// A point on a profile: across (to the right, looking along the path) and up.
public struct ModelerXY: Hashable, Codable, Sendable {
    public var x: Double
    public var y: Double
    public init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }
    var v3: Vec3 { Vec3(x, y, 0) }
}

/// One stretch of a profile's outline.
public enum ModelerProfileSegment: Hashable, Codable, Sendable {
    case line(to: ModelerXY)
    /// A cubic Bezier: two handles, then where it ends.
    case curve(ModelerXY, ModelerXY, to: ModelerXY)
    /// An arc of a true circle through a middle point.
    case arc(through: ModelerXY, to: ModelerXY)
}

/// A closed loop of a profile; it closes back to its start with a straight
/// run when the last stretch does not end there.
public struct ModelerProfileLoop: Hashable, Codable, Sendable {
    public var start: ModelerXY
    public var segments: [ModelerProfileSegment]
    public init(start: ModelerXY, segments: [ModelerProfileSegment]) {
        self.start = start
        self.segments = segments
    }

    /// A loop of straight sides through `points`.
    public static func polygon(_ points: [ModelerXY]) -> ModelerProfileLoop {
        ModelerProfileLoop(start: points.first ?? ModelerXY(0, 0), segments: points.dropFirst().map { .line(to: $0) })
    }

    /// A true circle (two half arcs).
    public static func circle(centre c: ModelerXY, radius r: Double) -> ModelerProfileLoop {
        ModelerProfileLoop(start: ModelerXY(c.x + r, c.y), segments: [
            .arc(through: ModelerXY(c.x, c.y + r), to: ModelerXY(c.x - r, c.y)),
            .arc(through: ModelerXY(c.x, c.y - r), to: ModelerXY(c.x + r, c.y)),
        ])
    }
}

/// The flat shape that is swept: its outline, and any holes in it. Its origin
/// (0, 0) is the point that rides along the path.
public struct ModelerProfile: Hashable, Codable, Sendable {
    public var outline: ModelerProfileLoop
    public var holes: [ModelerProfileLoop]
    public init(outline: ModelerProfileLoop, holes: [ModelerProfileLoop] = []) {
        self.outline = outline
        self.holes = holes
    }
}

/// One stretch of a path.
public enum ModelerPathSegment: Hashable, Codable, Sendable {
    case line(to: Vec3)
    /// A cubic Bezier: two handles, then where it ends.
    case curve(Vec3, Vec3, to: Vec3)
    /// An arc of a true circle through a middle point.
    case arc(through: Vec3, to: Vec3)
    /// Round the axis through `centre` along `axis`, from wherever the path
    /// is, `turns` times while rising `rise` along the axis (negative goes
    /// down). Right handed unless `leftHanded`.
    case helix(centre: Vec3, axis: Vec3, turns: Double, rise: Double, leftHanded: Bool)
}

/// Where the profile travels.
public struct ModelerSweepPath: Hashable, Codable, Sendable {
    public var start: Vec3
    public var segments: [ModelerPathSegment]
    /// The path closes back to its start (a ring round a room): no ends, no seam.
    public var closed: Bool
    public init(start: Vec3, segments: [ModelerPathSegment], closed: Bool = false) {
        self.start = start
        self.segments = segments
        self.closed = closed
    }

    /// A spiral: `turns` turns of `radius` round a level axis standing at
    /// `centre`, rising `rise` (negative goes down), starting on the +x side.
    public static func helix(centre: Vec3, radius: Double, rise: Double, turns: Double,
                             leftHanded: Bool = false) -> ModelerSweepPath {
        ModelerSweepPath(start: centre + Vec3(radius, 0, 0),
                         segments: [.helix(centre: centre, axis: Vec3(0, 1, 0), turns: turns, rise: rise, leftHanded: leftHanded)])
    }
}

/// How the profile is held as it travels.
public enum ModelerSweepHold: String, Hashable, Codable, Sendable {
    /// It turns with the path and never spins about it (a tube, a banked rail).
    case follow
    /// Its up stays as near world up as the path allows (a handrail down a spiral).
    case level
}

/// A profile swept along a path: what is kept, so the sweep can be reshaped.
public struct ModelerSweep: Hashable, Codable, Sendable {
    public var profile: ModelerProfile
    public var path: ModelerSweepPath
    public var hold: ModelerSweepHold
    /// Ends closed with the profile's face; false leaves them open. A closed
    /// path has no ends.
    public var capped: Bool
    /// The shapes the profile turns into along the way (`ModelerBlend.swift`);
    /// nil carries the profile unchanged.
    public var blend: ModelerBlend?

    public init(profile: ModelerProfile, path: ModelerSweepPath, hold: ModelerSweepHold = .follow, capped: Bool = true,
                blend: ModelerBlend? = nil) {
        self.profile = profile
        self.path = path
        self.hold = hold
        self.capped = capped
        self.blend = blend
    }
}

/// A sweep as triangles, with what a check or a person needs to know about it.
public struct ModelerSweepMesh: Sendable {
    public var positions: [Vec3] = []
    public var normals: [Vec3] = []
    /// Metres along the path and round the profile.
    public var uvs: [(Double, Double)] = []
    /// Wound anticlockwise seen from outside.
    public var triangles: [(Int, Int, Int)] = []
    /// Where on the path a tight bend was trimmed (the middle of each run of
    /// trimmed joints).
    public var trimmedAt: [Vec3] = []
    /// The edges a person sees: the tracks of the profile's corners, and the
    /// cross-section at each end and sharp corner of the path.
    public var edgeLines: [[Vec3]] = []
    /// Each profile point's place at each joint of the path, after trimming
    /// (`tracks[joint][point]`); for checks.
    var tracks: [[Vec3]] = []
    /// The path as joints, the frame of each run between them, and whether
    /// each joint is a sharp corner.
    var joints: [Vec3] = []
    var runs: [(d: Vec3, up: Vec3, across: Vec3)] = []
    var corner: [Bool] = []
    var closed = false
    /// The profile as flat points, loop by loop, and which of them (counted
    /// across every loop) are corners.
    var profile2D: [[ModelerXY]] = []
    var profileCorner: [Bool] = []

    /// Every triangle as its three corners.
    public var corners: [(Vec3, Vec3, Vec3)] {
        triangles.map { (positions[$0.0], positions[$0.1], positions[$0.2]) }
    }

    /// How many flat faces its surface is (a wedge from a line to a square:
    /// 5, a box: 6), its triangles grouped by the plane they lie in, within
    /// 0.01 degree; nil when it is more than `limit` of them, as a curved or
    /// twisted surface is.
    public func flatFaces(limit: Int = 32) -> Int? {
        let size = max(1e-9, ModelerSweep.extent(positions))
        let level = cos(0.01 * Double.pi / 180)
        var planes: [(n: Vec3, d: Double)] = []
        for t in triangles {
            let a = positions[t.0]
            let c = (positions[t.1] - a).cross(positions[t.2] - a)
            guard c.length > 1e-12 * size * size else { continue }
            let n = c.normalized, d = n.dot(a)
            if planes.contains(where: { $0.n.dot(n) > level && abs($0.d - d) < 1e-6 * size }) { continue }
            planes.append((n, d))
            if planes.count > limit { return nil }
        }
        return planes.count
    }
}

// MARK: Turning curves into points

enum ModelerCurveSampler {

    /// Turn `v` about unit `axis` by `angle`.
    static func rotate(_ v: Vec3, about axis: Vec3, by angle: Double) -> Vec3 {
        let c = cos(angle), s = sin(angle)
        return v * c + axis.cross(v) * s + axis * (axis.dot(v) * (1 - c))
    }

    /// The circle through three points: centre, unit axis (the way a, b, c
    /// turn round it) and the angle from a to c; nil when they are in line.
    static func circle(_ a: Vec3, _ b: Vec3, _ c: Vec3) -> (centre: Vec3, axis: Vec3, radius: Double, sweep: Double)? {
        let ab = b - a, ac = c - a
        let n = ab.cross(ac)
        let nn = n.dot(n)
        let scale = max(ab.length, ac.length)
        guard nn > 1e-18 * scale * scale * scale * scale else { return nil }
        let rel = (ac.cross(n) * ab.dot(ab) + n.cross(ab) * ac.dot(ac)) / (2 * nn)
        let centre = a + rel
        let axis = n.normalized
        let ra = a - centre, rc = c - centre
        var sweep = atan2(axis.dot(ra.cross(rc)), ra.dot(rc))
        if sweep <= 0 { sweep += 2 * .pi }
        return (centre, axis, rel.length, sweep)
    }

    /// The points after `p0` along `seg` (its end included), and its tangent
    /// where it starts and where it ends.
    static func sample(_ seg: ModelerPathSegment, from p0: Vec3, detail: ModelerDetail)
        -> (points: [Vec3], startTangent: Vec3, endTangent: Vec3) {
        switch seg {
        case .line(let to):
            let d = (to - p0).normalized
            return ([to], d, d)
        case .curve(let c1, let c2, let to):
            var out: [Vec3] = []
            flatten(p0, c1, c2, to, detail: detail, depth: 0, into: &out)
            let t0 = firstNonZero([c1 - p0, c2 - p0, to - p0])
            let t1 = firstNonZero([to - c2, to - c1, to - p0])
            return (out, t0, t1)
        case .arc(let through, let to):
            guard let circ = circle(p0, through, to) else {
                let d = (to - p0).normalized
                return ([to], d, d)
            }
            let n = detail.segments(radius: circ.radius, sweep: circ.sweep)
            let r0 = p0 - circ.centre
            var out: [Vec3] = []
            for k in 1...n {
                out.append(k == n ? to : circ.centre + rotate(r0, about: circ.axis, by: circ.sweep * Double(k) / Double(n)))
            }
            let t0 = circ.axis.cross(r0).normalized
            let t1 = circ.axis.cross(to - circ.centre).normalized
            return (out, t0, t1)
        case .helix(let centre, let rawAxis, let turns, let rise, let leftHanded):
            let axis = rawAxis.normalized
            let rel = p0 - centre
            let r0 = rel - axis * rel.dot(axis)
            let radius = r0.length
            let total = 2 * Double.pi * turns
            let spin: Double = (leftHanded ? -1 : 1) * (rise >= 0 ? 1 : -1)
            guard radius > 1e-9, abs(total) > 0 else {
                let to = p0 + axis * rise
                let d = (to - p0).normalized
                return ([to], d, d)
            }
            let n = max(3, detail.segments(radius: radius, sweep: abs(total)))
            var out: [Vec3] = []
            func point(_ t: Double) -> Vec3 {
                p0 - r0 + rotate(r0, about: axis, by: spin * total * t) + axis * (rise * t)
            }
            func tangent(_ t: Double) -> Vec3 {
                (axis.cross(rotate(r0, about: axis, by: spin * total * t)) * (spin * total) + axis * rise).normalized
            }
            for k in 1...n { out.append(point(Double(k) / Double(n))) }
            return (out, tangent(0), tangent(1))
        }
    }

    static func firstNonZero(_ vs: [Vec3]) -> Vec3 {
        for v in vs where v.length > 1e-12 { return v.normalized }
        return .zero
    }

    /// A cubic cut into straight pieces until each strays under the chord and
    /// turns under the largest angle `detail` allows.
    static func flatten(_ p0: Vec3, _ c1: Vec3, _ c2: Vec3, _ p3: Vec3, detail: ModelerDetail, depth: Int, into out: inout [Vec3]) {
        let chord = p3 - p0
        let len = chord.length
        func off(_ p: Vec3) -> Double {
            guard len > 1e-12 else { return (p - p0).length }
            let d = chord * (1 / len)
            let rel = p - p0
            return (rel - d * rel.dot(d)).length
        }
        let a = c1 - p0, b = p3 - c2
        var turn = 0.0
        if a.length > 1e-12, b.length > 1e-12 {
            turn = acos(max(-1, min(1, a.normalized.dot(b.normalized))))
        }
        let flat = max(off(c1), off(c2)) <= detail.chord * 0.75 && turn <= detail.maxAngle
        if flat || depth >= 14 {
            out.append(p3)
            return
        }
        let m01 = (p0 + c1) * 0.5, m12 = (c1 + c2) * 0.5, m23 = (c2 + p3) * 0.5
        let m012 = (m01 + m12) * 0.5, m123 = (m12 + m23) * 0.5
        let mid = (m012 + m123) * 0.5
        flatten(p0, m01, m012, mid, detail: detail, depth: depth + 1, into: &out)
        flatten(mid, m123, m23, p3, detail: detail, depth: depth + 1, into: &out)
    }

    /// The angle, in radians, between two directions.
    static func angle(_ a: Vec3, _ b: Vec3) -> Double {
        guard a.length > 0, b.length > 0 else { return 0 }
        return acos(max(-1, min(1, a.normalized.dot(b.normalized))))
    }
}

extension ModelerSweepPath {

    /// A tangent turn larger than this at a joint between stretches is a
    /// sharp corner (mitred, and shaded flat on each side).
    static let cornerAngle = 0.5 * Double.pi / 180

    /// The path as joints, with which are sharp corners. A closed path's
    /// joints do not repeat the start. Zero-length stretches are dropped.
    func joints(detail: ModelerDetail) -> (points: [Vec3], corner: [Bool]) {
        var pts = [start]
        var corner = [false]
        var lastTangent: Vec3?
        var firstTangent: Vec3?
        var segs = segments
        let size = max(1e-9, Self.extent(of: start, segs))
        let tol = 1e-9 * size
        var cursor = start
        // A closed path whose stretches do not end at its start closes with a line.
        if closed, let end = Self.end(of: start, segs), (end - start).length > tol {
            segs.append(.line(to: start))
        }
        for seg in segs {
            let s = ModelerCurveSampler.sample(seg, from: cursor, detail: detail)
            var added = false
            for p in s.points where (p - (pts.last ?? p)).length > tol {
                if !added, let lt = lastTangent {
                    // The joint before this stretch's first new point.
                    corner[corner.count - 1] = ModelerCurveSampler.angle(lt, s.startTangent) > Self.cornerAngle
                }
                pts.append(p)
                corner.append(false)
                added = true
            }
            if let last = s.points.last { cursor = last }
            if added {
                if firstTangent == nil { firstTangent = s.startTangent }
                lastTangent = s.endTangent
            }
        }
        if closed, pts.count > 2, let last = pts.last, (last - start).length <= max(tol, 1e-9) {
            pts.removeLast()
            corner.removeLast()
            if let lt = lastTangent, let ft = firstTangent {
                corner[0] = ModelerCurveSampler.angle(lt, ft) > Self.cornerAngle
            }
        }
        return (pts, corner)
    }

    /// The same path walked from its end to its start; nil for a closed
    /// path or one with a helix.
    public func reversed() -> ModelerSweepPath? {
        guard !closed, let end = Self.end(of: start, segments) else { return nil }
        var starts = [start]
        for s in segments { starts.append(Self.end(of: starts[starts.count - 1], [s]) ?? start) }
        var out: [ModelerPathSegment] = []
        for (i, s) in segments.enumerated().reversed() {
            let from = starts[i]
            switch s {
            case .line: out.append(.line(to: from))
            case .curve(let a, let b, _): out.append(.curve(b, a, to: from))
            case .arc(let through, _): out.append(.arc(through: through, to: from))
            case .helix: return nil
            }
        }
        return ModelerSweepPath(start: end, segments: out)
    }

    static func end(of start: Vec3, _ segs: [ModelerPathSegment]) -> Vec3? {
        var p = start
        for s in segs {
            switch s {
            case .line(let to), .curve(_, _, let to), .arc(_, let to): p = to
            case .helix(let centre, let rawAxis, let turns, let rise, let leftHanded):
                let axis = rawAxis.normalized
                let rel = p - centre
                let r0 = rel - axis * rel.dot(axis)
                let spin: Double = (leftHanded ? -1 : 1) * (rise >= 0 ? 1 : -1)
                p = p - r0 + ModelerCurveSampler.rotate(r0, about: axis, by: spin * 2 * .pi * turns) + axis * rise
            }
        }
        return segs.isEmpty ? nil : p
    }

    static func extent(of start: Vec3, _ segs: [ModelerPathSegment]) -> Double {
        var lo = start, hi = start
        func take(_ p: Vec3) {
            lo = Vec3(min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z))
            hi = Vec3(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z))
        }
        for s in segs {
            switch s {
            case .line(let to): take(to)
            case .curve(let a, let b, let to): take(a); take(b); take(to)
            case .arc(let a, let to): take(a); take(to)
            case .helix(let centre, _, _, let rise, _): take(centre); take(centre + Vec3(0, rise, 0))
            }
        }
        return (hi - lo).length
    }
}

extension ModelerProfileLoop {
    /// The loop as flat points, and which are corners (where the outline's
    /// direction breaks; a smooth joint between stretches is not one).
    func points(detail: ModelerDetail) -> (points: [ModelerXY], corner: [Bool]) {
        let path = ModelerSweepPath(start: start.v3, segments: segments.map {
            switch $0 {
            case .line(let to): return .line(to: to.v3)
            case .curve(let a, let b, let to): return .curve(a.v3, b.v3, to: to.v3)
            case .arc(let through, let to): return .arc(through: through.v3, to: to.v3)
            }
        }, closed: true)
        let j = path.joints(detail: detail)
        return (j.points.map { ModelerXY($0.x, $0.y) }, j.corner)
    }
}

// MARK: Sweeping

extension ModelerSweep {

    /// The largest turn at one joint that can still be mitred.
    static let sharpestTurn = 170 * Double.pi / 180

    /// The up of each run's frame (at right angles to the run): carried with
    /// the smallest turn from run to run (`follow`), or as near world up as
    /// the run allows (`level`). A level hold on an upright run, where up has
    /// no meaning, carries the frame of the nearest run that has one, so a
    /// path that starts straight up and then turns level keeps the profile
    /// square through the turn. A closed path's frame is turned back evenly
    /// so its ends meet.
    static func ups(runs D: [Vec3], lengths: [Double], closed: Bool, hold: ModelerSweepHold) -> [Vec3] {
        let S = D.count
        guard S > 0 else { return [] }
        let worldUp = Vec3(0, 1, 0)
        func level(_ d: Vec3) -> Vec3? {
            let u = worldUp - d * worldUp.dot(d)
            return u.length > 1e-6 ? u.normalized : nil
        }
        func minimalTurn(_ v: Vec3, from a: Vec3, to b: Vec3) -> Vec3 {
            let k = a.cross(b)
            let s = k.length
            guard s > 1e-15 else { return v }
            return ModelerCurveSampler.rotate(v, about: k * (1 / s), by: atan2(s, a.dot(b)))
        }
        func square(_ u: Vec3, to d: Vec3) -> Vec3 { (u - d * u.dot(d)).normalized }
        var U: [Vec3] = []
        var first = level(D[0]) ?? D[0].anyPerpendicular
        if hold == .level, level(D[0]) == nil, let k = D.firstIndex(where: { level($0) != nil }), let l = level(D[k]) {
            // Upright to begin with: the first level run's frame, carried back.
            var u = l
            for s in stride(from: k, to: 0, by: -1) { u = square(minimalTurn(u, from: D[s], to: D[s - 1]), to: D[s - 1]) }
            first = u
        }
        U.append(first)
        for s in 1..<max(1, S) {
            let carried = minimalTurn(U[s - 1], from: D[s - 1], to: D[s])
            if hold == .level, let l = level(D[s]) {
                U.append(l)
            } else {
                U.append(square(carried, to: D[s]))
            }
        }
        if closed, hold == .follow, S > 1 {
            // Turn the frame back evenly so the last run meets the first.
            let back = minimalTurn(U[S - 1], from: D[S - 1], to: D[0])
            let twist = atan2(D[0].dot(U[0].cross(back)), U[0].dot(back))
            let total = lengths.reduce(0, +)
            var along = 0.0
            for s in 0..<S {
                let share = (along + lengths[s] / 2) / max(total, 1e-12)
                U[s] = ModelerCurveSampler.rotate(U[s], about: D[s], by: -twist * share).normalized
                along += lengths[s]
            }
        }
        return U
    }

    /// Where the sweep starts and its frame there: along the path, up and
    /// across, as the profile's (x, y) are read (`ModelerFollowFace`).
    static func startFrame(of path: ModelerSweepPath, hold: ModelerSweepHold,
                           detail: ModelerDetail = .standard) -> (origin: Vec3, along: Vec3, up: Vec3, across: Vec3)? {
        let C = path.joints(detail: detail).points
        guard C.count >= 2 else { return nil }
        let closed = path.closed && C.count >= 3
        let V = C.count
        let S = closed ? V : V - 1
        var D: [Vec3] = []
        var lengths: [Double] = []
        for s in 0..<S {
            let v = C[(s + 1) % V] - C[s]
            D.append(v.normalized)
            lengths.append(v.length)
        }
        guard let up = ups(runs: D, lengths: lengths, closed: closed, hold: hold).first else { return nil }
        return (C[0], D[0], up, D[0].cross(up).normalized)
    }

    /// The sweep as triangles at `detail`. Throws when the path has fewer than
    /// two distinct points, the profile has no area, or a corner turns back
    /// on itself more sharply than a mitre can meet.
    public func mesh(detail: ModelerDetail = .standard) throws -> ModelerSweepMesh {
        // The profile, outline anticlockwise and holes clockwise; a blend's
        // shapes all read at the same places round their outlines.
        var loops: [[ModelerXY]] = []
        var loopCorners: [[Bool]] = []

        // The path as joints and runs; a blend's cut finer along the way, so
        // its change of shape is smooth, with a joint where each shape stands.
        var (C, sharp) = path.joints(detail: detail)
        guard C.count >= 2 else { throw ModelerError.tooFewCorners }
        if let blend { (C, sharp) = Self.subdivided(C, sharp, stops: [0] + blend.sections.map { min(1, $0.at) }, detail: detail) }
        let closed = path.closed && C.count >= 3
        let V = C.count
        let S = closed ? V : V - 1
        var D: [Vec3] = []
        var runLength: [Double] = []
        for s in 0..<S {
            let v = C[(s + 1) % V] - C[s]
            D.append(v.normalized)
            runLength.append(v.length)
        }
        for i in 0..<V where closed || (i > 0 && i < V - 1) {
            let din = D[(i - 1 + S) % S], dout = D[i % S]
            if ModelerCurveSampler.angle(din, dout) > Self.sharpestTurn {
                throw ModelerError.wouldBreak("the path turns back on itself at a corner too sharp to mitre")
            }
        }

        // The frame of each run.
        let U = Self.ups(runs: D, lengths: runLength, closed: closed, hold: hold)
        let X = (0..<S).map { D[$0].cross(U[$0]).normalized }

        // Along the path, metres to each joint.
        var along = [0.0]
        for s in 0..<S { along.append(along[s] + runLength[s]) }
        let total = max(along[S], 1e-12)

        // A blend whose shapes keep the facing they were drawn with: each is
        // read in its joint's frame tilted onto its plane, and the tilt runs
        // smoothly from shape to shape (`tilts`, a turn per joint in its
        // run's across and up).
        var tilts: [ModelerXY]?
        var blendToMatch = blend
        var startToMatch = profile
        if let blend, blend.keepsFacing, !closed {
            func joint(at t: Double) -> Int {
                (0..<V).min { abs(along[$0] / total - t) < abs(along[$1] / total - t) } ?? 0
            }
            func run(of i: Int) -> Int { min(i, S - 1) }
            var places = [0.0]
            var local = [[ModelerXY(0, 0)]]
            if let f = blend.startFacing {
                let t = ModelerBlend.tilt(along: D[0], across: X[0], up: U[0], to: f)
                local[0] = [t.local]
                startToMatch = ModelerBlend.reread(profile, from: f, across: t.across, up: t.up)
            }
            for k in blend.sections.indices {
                let section = blend.sections[k]
                places.append(min(1, section.at))
                guard let f = section.facing else { local.append([ModelerXY(0, 0)]); continue }
                let r = run(of: joint(at: min(1, section.at)))
                let t = ModelerBlend.tilt(along: D[r], across: X[r], up: U[r], to: f)
                local.append([t.local])
                blendToMatch?.sections[k].profile = ModelerBlend.reread(section.profile, from: f, across: t.across, up: t.up)
            }
            let slopes = ModelerBlendMatch.slopes(local, at: places)
            tilts = (0..<V).map { ModelerBlendMatch.through(local, slopes: slopes, at: places, amount: { $0 }, t: along[$0] / total).first ?? ModelerXY(0, 0) }
        }

        let match = try blendToMatch.map { try ModelerBlendMatch(start: startToMatch, blend: $0, detail: detail) }
        if let match {
            guard !path.closed else { throw ModelerError.wouldBreak("a blend needs a path with two ends") }
            loops = [match.rows[0]]
            loopCorners = [match.cornerAny]
        }
        for (li, loop) in (match == nil ? [profile.outline] + profile.holes : []).enumerated() {
            var (pts, corner) = loop.points(detail: detail)
            guard pts.count >= 3 else {
                if li == 0 { throw ModelerError.tooFewCorners }
                continue
            }
            let area = ModelerTriangulate.signedArea(pts.map { ($0.x, $0.y) })
            guard abs(area) > 1e-14 else {
                if li == 0 { throw ModelerError.tooFewCorners }
                continue
            }
            if (li == 0) != (area > 0) {
                pts.reverse()
                corner.reverse()
            }
            loops.append(pts)
            loopCorners.append(corner)
        }
        // A profile whose sides cross (a corner dragged past a side) has no
        // inside to sweep.
        // A line (a wedge's edge, a panel's side) has no inside to cross.
        for (i, a) in loops.enumerated() where !Self.isLine(a) {
            let pa = a.map { ($0.x, $0.y) }
            let crossed = ModelerTriangulate.crossesItself(pa)
                || loops[(i + 1)...].contains { ModelerTriangulate.crosses(pa, $0.map { ($0.x, $0.y) }) }
            if crossed { throw ModelerError.wouldBreak("the profile would cross itself") }
        }
        if let match {
            for row in match.rows.dropFirst() where !Self.isLine(row) && ModelerTriangulate.crossesItself(row.map { ($0.x, $0.y) }) {
                throw ModelerError.wouldBreak("the profile would cross itself")
            }
        }
        let flat = loops.flatMap { $0 }

        // The profile at each joint: the same everywhere, or a blend's shape
        // that far along.
        let shapes: [[ModelerXY]] = match.map { m in (0..<V).map { m.shape(at: along[$0] / total) } } ?? [flat]
        func shape(_ i: Int) -> [ModelerXY] { match == nil ? flat : shapes[i] }
        if match != nil {
            for row in shapes where !Self.isLine(row) && ModelerTriangulate.crossesItself(row.map { ($0.x, $0.y) }) {
                throw ModelerError.wouldBreak("the shapes would cross themselves part way along")
            }
        }

        // Each profile point at each joint, on the plane halving the turn there.
        func offset(_ s: Int, _ p: ModelerXY) -> Vec3 { X[s] * p.x + U[s] * p.y }
        func lineBase(_ s: Int, _ p: ModelerXY) -> Vec3 { C[s] + offset(s, p) }
        var tracks = [[Vec3]](repeating: [], count: V)
        for i in 0..<V {
            let hasIn = closed || i > 0, hasOut = closed || i < V - 1
            let sin = (i - 1 + S) % S, sout = i % S
            let b: Vec3 = hasIn && hasOut ? (D[sin] + D[sout]).normalized : (hasIn ? D[sin] : D[sout])
            var row: [Vec3] = []
            row.reserveCapacity(flat.count)
            for p in shape(i) {
                var sum = Vec3.zero
                var n = 0.0
                if hasIn {
                    let o = offset(sin, p)
                    sum = sum + C[i] + o - D[sin] * (o.dot(b) / D[sin].dot(b))
                    n += 1
                }
                if hasOut {
                    let o = offset(sout, p)
                    sum = sum + C[i] + o - D[sout] * (o.dot(b) / D[sout].dot(b))
                    n += 1
                }
                row.append(sum * (1 / n))
            }
            // A shape kept as drawn: the cross-section here turned by the
            // tilt about the path, so at an end it lies in the shape's plane.
            if let tilts {
                let r = min(i, S - 1)
                let t = tilts[i]
                let angle = hypot(t.x, t.y)
                if angle > 1e-12 {
                    let axis = (X[r] * t.x + U[r] * t.y) * (1 / angle)
                    row = row.map { C[i] + ModelerCurveSampler.rotate($0 - C[i], about: axis, by: angle) }
                }
            }
            tracks[i] = row
        }
        // Turned on a lathe: a profile that reaches the middle of the ring it
        // goes round meets itself there. Mitred it would land just past the
        // middle and never close, so each joint's row is laid straight out
        // from the middle instead: how far out and how far along the axle each
        // point is, read once in the frame of the standard detail, so a ring
        // tipped with its part is the same shape however finely it is drawn.
        let axle = match == nil && closed && !sharp.contains(true) ? Self.axle(of: C) : nil
        var onAxle = [Bool](repeating: false, count: flat.count)
        if let axle, let start = Self.startFrame(of: path, hold: hold) {
            let outward = start.along.cross(axle.direction).normalized
            let reach = flat.map { p in
                let o = start.across * p.x + start.up * p.y
                return ModelerXY(o.dot(outward), o.dot(axle.direction))
            }
            func row(_ i: Int) -> [Vec3] {
                let out = (C[i] - axle.centre).normalized
                return reach.map { C[i] + out * $0.x + axle.direction * $0.y }
            }
            onAxle = row(0).map { axle.distance($0) < 1e-6 * axle.radius }
            if onAxle.contains(true) {
                for i in 0..<V { tracks[i] = zip(row(i), onAxle).map { $1 ? axle.nearest($0) : $0 } }
            }
        }
        let turned = onAxle.contains(true)
        let laid = tracks

        // Trim the folds: each point's track never runs backwards.
        let size = max(1e-9, Self.extent(C + (match?.rows.flatMap { $0 } ?? flat).map { $0.v3 }))
        let eps = 1e-9 * size
        var trimmedJoints = [Bool](repeating: false, count: V)
        for (j, p) in flat.enumerated() where !turned {
            var col = tracks.map { $0[j] }
            let ranges = Self.trimFolds(&col, runs: D, closed: closed, eps: eps, lineIn: { s in
                guard match != nil else { return (lineBase(s, p), D[s]) }
                if tilts != nil {
                    // Tilted: the point runs from where it was laid at one joint to the next.
                    let a = laid[s][j], d = laid[(s + 1) % V][j] - a
                    return (a, d.length > 1e-15 ? d : D[s])
                }
                // A blended point runs from its place on one joint's shape to
                // its place on the next one's.
                let a = lineBase(s, shapes[s][j]), b = C[(s + 1) % V] + offset(s, shapes[(s + 1) % V][j])
                let d = b - a
                return (a, d.length > 1e-15 ? d : D[s])
            })
            guard !ranges.isEmpty else { continue }
            for i in 0..<V { tracks[i][j] = col[i] }
            for r in ranges { for i in r { trimmedJoints[i % V] = true } }
        }

        var out = ModelerSweepMesh()
        out.tracks = tracks
        out.joints = C
        out.runs = (0..<S).map { (D[$0], U[$0], X[$0]) }
        out.corner = sharp
        out.closed = closed
        out.profile2D = loops
        out.profileCorner = loopCorners.flatMap { $0 }
        // Where it trimmed: the middle of each run of trimmed joints.
        var i = 0
        while i < V {
            guard trimmedJoints[i] else { i += 1; continue }
            var k = i
            while k + 1 < V, trimmedJoints[k + 1] { k += 1 }
            out.trimmedAt.append(C[(i + k) / 2])
            i = k + 1
        }

        // The sides: one strip per profile edge per run, normals shared where
        // both the profile and the path are smooth.
        // Rows: one per joint, two at a sharp one (the run before and the
        // run after each get their own normals). rowIn is the row a run
        // ending at a joint uses, rowOut the row a run starting there uses.
        var rowIn = [Int](repeating: 0, count: V), rowOut = [Int](repeating: 0, count: V)
        var rowJoint: [Int] = []
        var rowAlong: [Double] = []
        for i in 0..<V {
            rowIn[i] = rowJoint.count
            rowJoint.append(i)
            rowAlong.append(i == 0 && closed ? along[S] : along[i])
            if sharp[i] || (closed && i == 0) {
                rowOut[i] = rowJoint.count
                rowJoint.append(i)
                rowAlong.append(along[i])
            } else {
                rowOut[i] = rowIn[i]
            }
        }
        var normalSum: [Vec3] = []
        var base = 0
        for (li, loop) in loops.enumerated() {
            let m = loop.count
            var round = [0.0]
            for k in 0..<m {
                let a = loop[k], b = loop[(k + 1) % m]
                round.append(round[k] + hypot(b.x - a.x, b.y - a.y))
            }
            // Columns, the same way round the profile: colIn is what the edge
            // ending at a point uses, colOut the edge starting there.
            var colIn = [Int](repeating: 0, count: m), colOut = [Int](repeating: 0, count: m)
            var colPoint: [Int] = []
            var colRound: [Double] = []
            for k in 0..<m {
                colIn[k] = colPoint.count
                colPoint.append(k)
                colRound.append(k == 0 ? round[m] : round[k])
                if loopCorners[li][k] || k == 0 {
                    colOut[k] = colPoint.count
                    colPoint.append(k)
                    colRound.append(round[k])
                } else {
                    colOut[k] = colIn[k]
                }
            }
            // A smooth closing point of the profile shares its normal across
            // the seam (its two columns differ only in where the texture wraps).
            let first = out.positions.count
            let cols = colPoint.count
            for r in rowJoint.indices {
                let i = rowJoint[r]
                for c in 0..<cols {
                    out.positions.append(tracks[i][base + colPoint[c]])
                    out.uvs.append((rowAlong[r], colRound[c]))
                    normalSum.append(.zero)
                }
            }
            func id(_ r: Int, _ c: Int) -> Int { first + r * cols + c }
            // A sheet between lines is one side only: out along the lines.
            let sides = match?.sheet == true ? (match?.halfColumn ?? m) : m
            for k in 0..<sides {
                let k1 = (k + 1) % m
                let c0 = colOut[k], c1 = colIn[k1]
                for s in 0..<S {
                    let b = (s + 1) % V
                    let r0 = rowOut[s], r1 = rowIn[b]
                    let va = id(r0, c0), vb = id(r1, c0), vc = id(r1, c1), vd = id(r0, c1)
                    for t in [(va, vb, vc), (va, vc, vd)] {
                        let pa = out.positions[t.0], pb = out.positions[t.1], pc = out.positions[t.2]
                        let n = (pb - pa).cross(pc - pa)
                        guard n.length > 1e-12 * size * size else { continue }
                        out.triangles.append(t)
                        normalSum[t.0] = normalSum[t.0] + n
                        normalSum[t.1] = normalSum[t.1] + n
                        normalSum[t.2] = normalSum[t.2] + n
                    }
                }
            }
            if match != nil {
                Self.slopeNormals(&normalSum, tracks: tracks, sharp: sharp, corner: loopCorners[li], sides: sides,
                                  rowIn: rowIn, rowOut: rowOut, colIn: colIn, colOut: colOut, id: id)
            }
            // Smooth seams that are only texture seams share one normal.
            for r in rowJoint.indices {
                for k in 0..<m where !loopCorners[li][k] && colIn[k] != colOut[k] {
                    let a = id(r, colIn[k]), b = id(r, colOut[k])
                    let n = normalSum[a] + normalSum[b]
                    normalSum[a] = n
                    normalSum[b] = n
                }
            }
            // A blend's corner that is smooth in another of its shapes is a
            // crease whose shading softens toward that shape.
            if let match {
                for r in rowJoint.indices {
                    let t = along[rowJoint[r]] / total
                    for k in 0..<m where loopCorners[li][k] && colIn[k] != colOut[k] {
                        let crease = match.creaseAmount(k, at: t)
                        guard crease < 1 else { continue }
                        let a = id(r, colIn[k]), b = id(r, colOut[k])
                        let na = normalSum[a].normalized, nb = normalSum[b].normalized
                        let mid = (na + nb).normalized
                        normalSum[a] = na * crease + mid * (1 - crease)
                        normalSum[b] = nb * crease + mid * (1 - crease)
                    }
                }
            }
            if closed {
                for c in 0..<cols where !sharp[0] {
                    let a = id(rowIn[0], c), b = id(rowOut[0], c)
                    let n = normalSum[a] + normalSum[b]
                    normalSum[a] = n
                    normalSum[b] = n
                }
            }
            // A ball's pole looks straight along the axle all round, where a
            // cone's point keeps the way each side leans.
            if turned, let axle {
                for c in 0..<cols where onAxle[base + colPoint[c]] {
                    for r in rowJoint.indices {
                        let n = normalSum[id(r, c)], lean = n.normalized.dot(axle.direction)
                        if abs(lean) > 0.95 { normalSum[id(r, c)] = axle.direction * (lean > 0 ? n.length : -n.length) }
                    }
                }
            }
            base += m
        }
        out.normals = normalSum.map { $0.normalized }
        // Drop corners no triangle uses (the extra row at an open end).
        var used = [Bool](repeating: false, count: out.positions.count)
        for t in out.triangles { used[t.0] = true; used[t.1] = true; used[t.2] = true }
        if used.contains(false) {
            var remap = [Int](repeating: -1, count: used.count)
            var positions: [Vec3] = [], normals: [Vec3] = [], uvs: [(Double, Double)] = []
            for i in used.indices where used[i] {
                remap[i] = positions.count
                positions.append(out.positions[i])
                normals.append(out.normals[i])
                uvs.append(out.uvs[i])
            }
            out.positions = positions
            out.normals = normals
            out.uvs = uvs
            out.triangles = out.triangles.map { (remap[$0.0], remap[$0.1], remap[$0.2]) }
        }

        // The ends.
        if !closed, capped {
            let plainTris = ModelerTriangulate.triangulate(outer: loops[0].map { ($0.x, $0.y) },
                                                           holes: loops.dropFirst().map { $0.map { ($0.x, $0.y) } })
            for (joint, square) in [(0, -D[0]), (V - 1, D[S - 1])] {
                // A line at an end (a wedge's edge) closes on itself: no cap.
                if let match, match.degenerate[joint == 0 ? 0 : match.degenerate.count - 1] { continue }
                // A shape kept as drawn faces the way it was drawn.
                var facing = square
                if let t = tilts?[joint], hypot(t.x, t.y) > 1e-12 {
                    let r = min(joint, S - 1), angle = hypot(t.x, t.y)
                    facing = ModelerCurveSampler.rotate(square, about: (X[r] * t.x + U[r] * t.y) * (1 / angle), by: angle).normalized
                }
                // A blend's end is its own shape, read at every column (so
                // it meets the sides corner for corner).
                var flat = flat
                var tris = plainTris
                if match != nil { (flat, tris) = Self.capTriangles(shape(joint)) }
                let row = tracks[joint]
                var ids: [Int] = []
                for (j, p) in flat.enumerated() {
                    // A cap's added middle lies on the cap's plane, placed
                    // from the tracks of the corners round it.
                    let place: Vec3 = j < row.count ? row[j] : Self.capPoint(p, tracks: row, shape: shape(joint))
                    out.positions.append(place)
                    out.normals.append(facing)
                    out.uvs.append((p.x, p.y))
                    ids.append(out.positions.count - 1)
                }
                for t in tris {
                    let a = flat[t.0], b = flat[t.1], c = flat[t.2]
                    let ccw = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x) > 0
                    // Anticlockwise on the profile faces back along the path.
                    let backwards = joint == 0
                    let tri = ccw == backwards ? (ids[t.0], ids[t.1], ids[t.2]) : (ids[t.0], ids[t.2], ids[t.1])
                    let pa = out.positions[tri.0], pb = out.positions[tri.1], pc = out.positions[tri.2]
                    guard (pb - pa).cross(pc - pa).length > 1e-12 * size * size else { continue }
                    out.triangles.append(tri)
                }
            }
        }

        // The edges a person sees.
        base = 0
        for (li, loop) in loops.enumerated() {
            let drawn = match?.cornerAll ?? loopCorners[li]
            for k in loop.indices where drawn[k] && !onAxle[base + k] {
                var line = (0..<V).map { tracks[$0][base + k] }
                if closed, let f = line.first { line.append(f) }
                out.edgeLines.append(line)
            }
            for i in 0..<V where (!closed && (i == 0 || i == V - 1)) || sharp[i] {
                var ring = (0..<loop.count).map { tracks[i][base + $0] }
                // A sheet's edge, or a line a wedge ends on, is drawn once, not out and back.
                if let match, match.sheet || (i == 0 && match.degenerate[0]) || (i == V - 1 && match.degenerate[match.degenerate.count - 1]) {
                    out.edgeLines.append(Array(ring[0...min(match.sheet ? match.halfColumn : Self.turnBack(ring), ring.count - 1)]))
                    continue
                }
                if let f = ring.first { ring.append(f) }
                out.edgeLines.append(ring)
            }
            base += loop.count
        }
        return out
    }

    /// The line a ring of joints goes round: where it passes, its way and
    /// how far out the joints are.
    struct Axle {
        var centre: Vec3
        var direction: Vec3
        var radius: Double

        func nearest(_ p: Vec3) -> Vec3 { centre + direction * (p - centre).dot(direction) }
        func distance(_ p: Vec3) -> Double { (p - nearest(p)).length }
    }

    /// The axle of closed joints that lie evenly round one circle; nil for
    /// any other path.
    static func axle(of joints: [Vec3]) -> Axle? {
        guard joints.count >= 6 else { return nil }
        let centre = joints.reduce(.zero, +) * (1 / Double(joints.count))
        let radius = (joints[0] - centre).length
        var spin = Vec3.zero
        for (i, p) in joints.enumerated() { spin = spin + (p - centre).cross(joints[(i + 1) % joints.count] - centre) }
        guard radius > 1e-9, spin.length > 1e-12 else { return nil }
        let axle = Axle(centre: centre, direction: spin.normalized, radius: radius)
        let isRound = joints.allSatisfy {
            let d = $0 - centre
            return abs(d.length - radius) < 1e-6 * radius && abs(d.dot(axle.direction)) < 1e-6 * radius
        }
        return isRound ? axle : nil
    }

    /// Whether a row of profile points only runs out along a line or a curve
    /// and back (no area): a blend's line end, or any row of a sheet.
    static func isLine(_ row: [ModelerXY]) -> Bool {
        var per = 0.0
        for i in row.indices {
            let a = row[i], b = row[(i + 1) % row.count]
            per += hypot(b.x - a.x, b.y - a.y)
        }
        return abs(ModelerTriangulate.signedArea(row.map { ($0.x, $0.y) })) <= 1e-9 * per * per
    }

    /// The point a run out along a line and back turns back at: the furthest
    /// from its start.
    static func turnBack(_ ring: [Vec3]) -> Int {
        guard let first = ring.first else { return 0 }
        return ring.indices.max { (ring[$0] - first).length < (ring[$1] - first).length } ?? 0
    }

    /// The sweep as triangles, refused unless it is a sound solid: watertight
    /// (or open only at ends left open on purpose) and passing through itself
    /// nowhere. A path that comes back closer to itself than the profile
    /// reaches (a U-turn narrower than the moulding, a crossing with no
    /// clearance) would overlap, and is refused with that reason rather than
    /// left tangled.
    public func validated(detail: ModelerDetail = .standard) throws -> ModelerSweepMesh {
        let m = try cachedMesh(detail: detail)
        let size = Self.extent(m.positions)
        try Self.expectSound(m, size: size, ends: capped || m.closed)
        // Checked at a coarser cut than drawn when the drawn one is large: a
        // fold or an overlap shows at any detail.
        let check = m.triangles.count > 30_000 ? try cachedMesh(detail: .coarse) : m
        if ModelerMeshSoundness.crossings(check.corners, size: size) > 0 {
            throw Self.overlapsItself
        }
        return m
    }

    static let overlapsItself = ModelerError.wouldBreak("the path comes back closer to itself than the profile reaches, so the sweep would overlap itself")

    static func expectSound(_ m: ModelerSweepMesh, size: Double, ends: Bool) throws {
        let sound = ModelerMeshSoundness(mesh: m, size: size)
        guard sound.tangledEdges == 0, !ends || sound.openEdges == 0 else {
            throw ModelerError.wouldBreak("the sweep would not close into a sound solid")
        }
    }

    /// The check run on every move of the pointer while a person drags a
    /// path point of `old` to make this sweep: at the coarse cut, nothing
    /// passes through anything in the part of the sweep the drag changed
    /// (`reshapedRegion`). `old` was sound, so nothing outside that part can
    /// have started passing through anything. A drag that changes what the
    /// region cannot bound is checked whole. The watertight count is left to
    /// the landing: moving a point keeps the same rings and tracks, so an
    /// edge can only open or tangle where the sweep folds, which is an
    /// overlap this check sees. The full check (`validated`) runs where the
    /// point lands. Measured on 2026-12-15 with the sources built -O, a 200
    /// stretch moulding: 41 ms for the full check, under 2 ms for this one.
    public func checkedWhileDragging(from old: ModelerSweep) throws {
        let m = try cachedMesh(detail: .coarse)
        let size = Self.extent(m.positions)
        var corners = m.corners
        if let region = Self.reshapedRegion(from: old, to: self) {
            corners = corners.filter { t in
                max(t.0.x, t.1.x, t.2.x) >= region.lo.x && min(t.0.x, t.1.x, t.2.x) <= region.hi.x
                    && max(t.0.y, t.1.y, t.2.y) >= region.lo.y && min(t.0.y, t.1.y, t.2.y) <= region.hi.y
                    && max(t.0.z, t.1.z, t.2.z) >= region.lo.z && min(t.0.z, t.1.z, t.2.z) <= region.hi.z
            }
        }
        if ModelerMeshSoundness.crossings(corners, size: size) > 0 { throw Self.overlapsItself }
    }

    /// The box round every part of `new` a reshape from `old` can have
    /// changed: the stretches that changed and one either side of each (their
    /// mitres at the shared corners move), grown by four times the profile's
    /// reach, which holds a mitre at a turn of up to 150 degrees; a sharper
    /// one is trimmed back inside it. Nil when the change is not one of the
    /// path's stretches moving (a new profile, hold, ends, a stretch added or
    /// taken away, a helix moved), so the caller checks it whole.
    static func reshapedRegion(from old: ModelerSweep, to new: ModelerSweep) -> (lo: Vec3, hi: Vec3)? {
        // A blend's shape at every joint hangs on how far along the whole
        // path it is, so any change to a blend's path is checked whole.
        guard old.blend == nil, new.blend == nil,
              old.profile == new.profile, old.hold == new.hold, old.capped == new.capped,
              old.path.closed == new.path.closed, old.path.segments.count == new.path.segments.count else { return nil }
        let segs = new.path.segments
        let n = segs.count
        guard n > 0 else { return nil }
        var changed = Set<Int>()
        if old.path.start != new.path.start {
            changed.insert(0)
            if new.path.closed { changed.insert(n - 1) }
        }
        for i in 0..<n where old.path.segments[i] != segs[i] { changed.insert(i) }
        guard !changed.isEmpty else { return nil }
        // The level hold carries an upright run's frame from its neighbour,
        // and the follow hold carries every frame on from the start, so only
        // a level hold with no upright run near the change stays local.
        guard new.hold == .level else { return nil }
        var starts = [new.path.start]
        for s in segs { starts.append(ModelerSweepPath.end(of: starts[starts.count - 1], [s]) ?? starts[starts.count - 1]) }
        var near = Set<Int>()
        for i in changed {
            for j in (i - 2)...(i + 2) {
                if new.path.closed { near.insert(((j % n) + n) % n) } else if j >= 0, j < n { near.insert(j) }
            }
        }
        var lo = Vec3(.infinity, .infinity, .infinity), hi = Vec3(-.infinity, -.infinity, -.infinity)
        func take(_ p: Vec3) {
            lo = Vec3(min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z))
            hi = Vec3(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z))
        }
        for i in near {
            if case .helix = segs[i] { return nil }
            let p0 = starts[i]
            let run = ModelerCurveSampler.sample(segs[i], from: p0, detail: .coarse)
            take(p0)
            var last = p0
            for p in run.points {
                // An upright run takes its frame from further along.
                let d = p - last
                if d.length > 0, abs(d.normalized.y) > 0.99 { return nil }
                take(p)
                last = p
            }
        }
        var reach = 0.0
        for loop in [new.profile.outline] + new.profile.holes {
            for p in loop.points(detail: .coarse).points { reach = max(reach, (p.x * p.x + p.y * p.y).squareRoot()) }
        }
        let grow = Vec3(1, 1, 1) * (reach * 4 + 1e-6)
        return (lo - grow, hi + grow)
    }

    /// `mesh(detail:)`, kept for the last few sweeps asked for: a drag asks
    /// for the same sweep's triangles to check it, draw it and draw its
    /// edges, and makes them once.
    public func cachedMesh(detail: ModelerDetail = .standard) throws -> ModelerSweepMesh {
        if let m = ModelerSweepMeshCache.shared.mesh(self, detail) { return m }
        let m = try mesh(detail: detail)
        ModelerSweepMeshCache.shared.keep(self, detail, m)
        return m
    }

    static func extent(_ pts: [Vec3]) -> Double {
        guard var lo = pts.first else { return 0 }
        var hi = lo
        for p in pts {
            lo = Vec3(min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z))
            hi = Vec3(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z))
        }
        return (hi - lo).length
    }

    /// An open path's joints with more between them, so a blend changes
    /// shape smoothly: every run cut so the path has at least as many rows
    /// as `detail` gives a half circle (16 coarse, 48 drawn), and a joint
    /// put where each of `stops` (fractions of the length) falls. The joints
    /// added are never sharp.
    static func subdivided(_ C: [Vec3], _ sharp: [Bool], stops: [Double], detail: ModelerDetail) -> ([Vec3], [Bool]) {
        guard C.count >= 2 else { return (C, sharp) }
        var along = [0.0]
        for i in 1..<C.count { along.append(along[i - 1] + (C[i] - C[i - 1]).length) }
        let total = along[C.count - 1]
        guard total > 0 else { return (C, sharp) }
        let rows = min(256, max(8, Int((Double.pi / max(detail.maxAngle, 1e-6)).rounded(.up))))
        let least = detail.maxAngle < 0.1 && C.count == 2 ? 3 : 1
        var pts = [C[0]], corner = [sharp[0]]
        for i in 1..<C.count {
            let a = along[i - 1], b = along[i]
            // The shapes standing inside this run, and each stretch between
            // them cut evenly (an uneven row shades unevenly).
            let marks = [a] + stops.map { $0 * total }.filter { $0 > a + 1e-6 * total && $0 < b - 1e-6 * total }.sorted() + [b]
            func add(_ c: Double) {
                pts.append(C[i - 1] + (C[i] - C[i - 1]) * ((c - a) / (b - a)))
                corner.append(false)
            }
            for (m0, m1) in zip(marks, marks.dropFirst()) {
                let n = max(m1 - m0 > 0.02 * total ? least : 1, Int(((m1 - m0) / total * Double(rows) - 1e-9).rounded(.up)))
                for j in stride(from: 1, to: n, by: 1) { add(m0 + (m1 - m0) * Double(j) / Double(n)) }
                if m1 < b { add(m1) }
            }
            pts.append(C[i])
            corner.append(sharp[i])
        }
        return (pts, corner)
    }

    /// Triangles closing a flat loop whose points may lie in a straight line
    /// (a blend reads a square at a circle's places too): the triangulator
    /// drops such points, so a triangle whose sides skipped some is fanned
    /// from its middle through all of them, and the cap meets the sides
    /// point for point. The middles are added after the loop's own points.
    static func capTriangles(_ loop: [ModelerXY]) -> (points: [ModelerXY], triangles: [(Int, Int, Int)]) {
        let pts = loop.map { ($0.x, $0.y) }
        let n = pts.count
        var points = loop
        var out: [(Int, Int, Int)] = []
        for t in ModelerTriangulate.triangulate(outer: pts) {
            let corners = [t.0, t.1, t.2]
            var ring: [Int] = []
            for e in 0..<3 {
                let a = corners[e], b = corners[(e + 1) % 3]
                ring.append(a)
                // Walked the way the loop goes, the points this side skipped.
                let gap = (b - a + n) % n
                guard gap > 1, gap < n - 1 else { continue }
                let between = (1..<gap).map { (a + $0) % n }
                let pa = pts[a], pb = pts[b]
                let len2 = (pb.0 - pa.0) * (pb.0 - pa.0) + (pb.1 - pa.1) * (pb.1 - pa.1)
                let straight = between.allSatisfy { k in
                    let c = ModelerTriangulate.cross(pa, pb, pts[k])
                    return c * c <= 1e-18 * max(len2 * len2, 1e-36)
                }
                if straight { ring += between }
            }
            guard ring.count > 3 else { out.append(t); continue }
            let mid = ModelerXY((pts[t.0].0 + pts[t.1].0 + pts[t.2].0) / 3, (pts[t.0].1 + pts[t.1].1 + pts[t.2].1) / 3)
            let m = points.count
            points.append(mid)
            for k in ring.indices { out.append((m, ring[k], ring[(k + 1) % ring.count])) }
        }
        return (points, out)
    }

    /// A point of an end's shape placed where the end's tracks put that
    /// shape: the flat-to-3D map fitted through three of its points.
    static func capPoint(_ p: ModelerXY, tracks: [Vec3], shape: [ModelerXY]) -> Vec3 {
        // Three points of the shape far apart and not in line.
        let n = shape.count
        guard n >= 3 else { return tracks.first ?? .zero }
        let i0 = 0
        var i1 = 1, best = 0.0
        for k in 1..<n {
            let d = hypot(shape[k].x - shape[i0].x, shape[k].y - shape[i0].y)
            if d > best { best = d; i1 = k }
        }
        var i2 = 2
        best = 0
        for k in 0..<n {
            let c = abs(ModelerTriangulate.cross((shape[i0].x, shape[i0].y), (shape[i1].x, shape[i1].y), (shape[k].x, shape[k].y)))
            if c > best { best = c; i2 = k }
        }
        // p = a + s (b - a) + t (c - a) in the flat, then the same in 3D.
        let a = shape[i0], b = shape[i1], c = shape[i2]
        let e1 = (b.x - a.x, b.y - a.y), e2 = (c.x - a.x, c.y - a.y)
        let det = e1.0 * e2.1 - e1.1 * e2.0
        guard abs(det) > 1e-30 else { return tracks[i0] }
        let q = (p.x - a.x, p.y - a.y)
        let s = (q.0 * e2.1 - q.1 * e2.0) / det
        let t = (e1.0 * q.1 - e1.1 * q.0) / det
        return tracks[i0] + (tracks[i1] - tracks[i0]) * s + (tracks[i2] - tracks[i0]) * t
    }

    /// Where along the path a fraction `at` of its length lies, and the
    /// frame there (the run it falls in; at a joint, the run leaving it, and
    /// at the end the last run's), as the profile's (x, y) are read.
    public static func frame(of path: ModelerSweepPath, hold: ModelerSweepHold, at: Double,
                             detail: ModelerDetail = .standard) -> (origin: Vec3, along: Vec3, up: Vec3, across: Vec3)? {
        let C = path.joints(detail: detail).points
        guard C.count >= 2 else { return nil }
        let closed = path.closed && C.count >= 3
        let V = C.count
        let S = closed ? V : V - 1
        var D: [Vec3] = []
        var lengths: [Double] = []
        for s in 0..<S {
            let v = C[(s + 1) % V] - C[s]
            D.append(v.normalized)
            lengths.append(v.length)
        }
        let U = ups(runs: D, lengths: lengths, closed: closed, hold: hold)
        guard !U.isEmpty else { return nil }
        let goal = min(1, max(0, at)) * lengths.reduce(0, +)
        var walked = 0.0
        for s in 0..<S {
            if goal < walked + lengths[s] || s == S - 1 {
                let t = lengths[s] > 0 ? min(1, max(0, (goal - walked) / lengths[s])) : 0
                let origin = C[s] + (C[(s + 1) % V] - C[s]) * t
                return (origin, D[s], U[s], D[s].cross(U[s]).normalized)
            }
            walked += lengths[s]
        }
        return nil
    }

    /// Trims one point's track where it runs backwards: consecutive joints
    /// whose step goes against the path are merged into one place, where the
    /// track's line in meets its line out, until no step runs backwards.
    /// Returns the joint ranges merged (indices may pass the end on a closed
    /// path; take them modulo the joint count).
    static func trimFolds(_ track: inout [Vec3], runs D: [Vec3], closed: Bool, eps: Double,
                          lineIn: (Int) -> (Vec3, Vec3)) -> [ClosedRange<Int>] {
        let V = track.count
        let S = D.count
        guard V >= 2 else { return [] }
        // Quick look: nothing runs backwards, nothing to do.
        var any = false
        for s in 0..<S where (track[(s + 1) % V] - track[s]).dot(D[s]) < -eps {
            any = true
            break
        }
        guard any else { return [] }
        // A closed path starts at the joint whose steps either side go most
        // clearly forwards, and is walked as an open one.
        var start = 0
        if closed {
            var best = -Double.infinity
            for i in 0..<V {
                let fwd = (track[(i + 1) % V] - track[i]).dot(D[i % S])
                let back = (track[i] - track[(i - 1 + V) % V]).dot(D[(i - 1 + S) % S])
                if min(fwd, back) > best {
                    best = min(fwd, back)
                    start = i
                }
            }
        }
        let count = closed ? V + 1 : V
        func joint(_ k: Int) -> Int { (start + k) % V }
        // Groups of walked positions k (0..<count), each with one place.
        var lo = Array(0..<count)
        var hi = Array(0..<count)
        var pos = (0..<count).map { track[joint($0)] }
        func run(after k: Int) -> Int { closed ? (start + k) % S : k }
        var g = 0
        while g < lo.count - 1 {
            let s = run(after: hi[g])
            if (pos[g + 1] - pos[g]).dot(D[s]) < -eps {
                let nlo = lo[g], nhi = hi[g + 1]
                let hasIn = closed || nlo > 0
                let hasOut = closed || nhi < count - 1
                var place: Vec3
                if hasIn, hasOut {
                    let a = lineIn(closed ? (start + nlo - 1 + S) % S : nlo - 1)
                    let b = lineIn(run(after: nhi))
                    place = closest(a, b) ?? (pos[g] + pos[g + 1]) * 0.5
                } else if hasIn {
                    place = pos[g + 1]
                } else {
                    place = pos[g]
                }
                lo[g] = nlo
                hi[g] = nhi
                pos[g] = place
                lo.remove(at: g + 1)
                hi.remove(at: g + 1)
                pos.remove(at: g + 1)
                g = max(0, g - 1)
            } else {
                g += 1
            }
        }
        var ranges: [ClosedRange<Int>] = []
        for gi in lo.indices {
            for k in lo[gi]...hi[gi] { track[joint(k)] = pos[gi] }
            if hi[gi] > lo[gi] { ranges.append((start + lo[gi])...(start + hi[gi])) }
        }
        if closed, let lastLo = lo.last, let lastHi = hi.last, lastHi == lastLo, let firstHi = hi.first, firstHi > 0 {
            // The start was walked twice; the trimmed walk's place wins.
            track[start] = pos[0]
        }
        return ranges
    }

    /// Where two lines come closest (the middle of their nearest points);
    /// nil when they run side by side.
    static func closest(_ a: (Vec3, Vec3), _ b: (Vec3, Vec3)) -> Vec3? {
        let (p, d) = a, (q, e) = b
        let r = p - q
        let dd = d.dot(d), ee = e.dot(e), de = d.dot(e)
        let den = dd * ee - de * de
        guard den > 1e-12 * dd * ee else { return nil }
        let t = (de * e.dot(r) - ee * d.dot(r)) / den
        let u = (dd * e.dot(r) - de * d.dot(r)) / den
        return ((p + d * t) + (q + e * u)) * 0.5
    }
}

// MARK: Checking a mesh

/// What a triangle mesh's soundness check found.
public struct ModelerMeshSoundness: Hashable, Sendable {
    /// Edges with a triangle on only one side.
    public var openEdges: Int
    /// Edges walked the same way twice, or by more than two triangles: a fold
    /// or a face turned inside out against its neighbour.
    public var tangledEdges: Int
    /// Specks (a triangle whose longest side is under 1e-4 of the model's
    /// size) and needles (one whose height is under 1e-4 of its longest side).
    public var slivers: Int
    /// The thinnest triangle's height over its longest side.
    public var thinnest: Double
    public var volume: Double

    public var watertight: Bool { openEdges == 0 && tangledEdges == 0 }

    /// Welds corners that are the same point, then counts every edge each way.
    public init(triangles: [(Vec3, Vec3, Vec3)], size: Double) {
        var positions: [Vec3] = []
        positions.reserveCapacity(triangles.count * 3)
        for (a, b, c) in triangles {
            positions.append(a)
            positions.append(b)
            positions.append(c)
        }
        self.init(positions: positions, triangles: triangles.indices.map { ($0 * 3, $0 * 3 + 1, $0 * 3 + 2) }, size: size)
    }

    /// The same count read from a mesh's shared corners: each corner is
    /// welded once rather than once per triangle that uses it, which is most
    /// of the cost on a long sweep.
    public init(mesh: ModelerSweepMesh, size: Double) {
        self.init(positions: mesh.positions, triangles: mesh.triangles, size: size)
    }

    init(positions: [Vec3], triangles: [(Int, Int, Int)], size: Double) {
        let q = 1e-9 * max(size, 1e-6)
        struct P: Hashable { var x: Int64; var y: Int64; var z: Int64 }
        var ids: [P: Int32] = [:]
        ids.reserveCapacity(positions.count)
        let weld: [Int] = positions.map { v in
            let key = P(x: Int64((v.x / q).rounded()), y: Int64((v.y / q).rounded()), z: Int64((v.z / q).rounded()))
            if let i = ids[key] { return Int(i) }
            let i = Int32(ids.count)
            ids[key] = i
            return Int(i)
        }
        // Edges as one number each, a then b, counted each way.
        func key(_ a: Int, _ b: Int) -> UInt64 { UInt64(UInt32(truncatingIfNeeded: a)) << 32 | UInt64(UInt32(truncatingIfNeeded: b)) }
        var count: [UInt64: Int32] = [:]
        count.reserveCapacity(triangles.count * 3)
        var vol = 0.0
        var thin = 0
        var thinnestSeen = Double.infinity
        let small = 1e-4 * size
        for (ta, tb, tc) in triangles {
            let ia = weld[ta], ib = weld[tb], ic = weld[tc]
            guard ia != ib, ib != ic, ia != ic else { continue }
            let a = positions[ta], b = positions[tb], c = positions[tc]
            let area = (b - a).cross(c - a).length / 2
            let longest = max((b - a).length, (c - b).length, (a - c).length)
            let aspect = longest > 0 ? 2 * area / (longest * longest) : 0
            thinnestSeen = min(thinnestSeen, aspect)
            if longest < small || aspect < 1e-4 { thin += 1 }
            vol += a.dot(b.cross(c)) / 6
            count[key(ia, ib), default: 0] += 1
            count[key(ib, ic), default: 0] += 1
            count[key(ic, ia), default: 0] += 1
        }
        var open = 0, tangled = 0
        for (e, n) in count {
            if n > 1 { tangled += 1; continue }
            let back = count[(e << 32) | (e >> 32)] ?? 0
            if back == 0 { open += 1 } else if back > 1 { tangled += 1 }
        }
        openEdges = open
        tangledEdges = tangled
        slivers = thin
        thinnest = thinnestSeen
        volume = vol
    }
}

extension ModelerMeshSoundness {

    /// Pairs of triangles that pass through each other (not counting ones
    /// that share a corner): a fold or an overlap a watertight count cannot
    /// see. Triangles are bucketed on a grid so this stays quick.
    public static func crossings(_ tris: [(Vec3, Vec3, Vec3)], size: Double) -> Int {
        guard !tris.isEmpty else { return 0 }
        let tol = 1e-9 * max(size, 1e-6)
        func same(_ a: Vec3, _ b: Vec3) -> Bool { (a - b).length <= tol }
        // Boxes in a tree split at the median, so each triangle meets only
        // the few whose boxes touch its own.
        struct Box { var lo: Vec3; var hi: Vec3 }
        let boxes: [Box] = tris.map { t in
            Box(lo: Vec3(min(t.0.x, t.1.x, t.2.x) - tol, min(t.0.y, t.1.y, t.2.y) - tol, min(t.0.z, t.1.z, t.2.z) - tol),
                hi: Vec3(max(t.0.x, t.1.x, t.2.x) + tol, max(t.0.y, t.1.y, t.2.y) + tol, max(t.0.z, t.1.z, t.2.z) + tol))
        }
        func touch(_ a: Box, _ b: Box) -> Bool {
            a.lo.x <= b.hi.x && b.lo.x <= a.hi.x && a.lo.y <= b.hi.y && b.lo.y <= a.hi.y && a.lo.z <= b.hi.z && b.lo.z <= a.hi.z
        }
        struct Node { var box: Box; var left: Int; var right: Int; var first: Int; var count: Int }
        var nodes: [Node] = []
        var order = Array(tris.indices)
        func build(_ from: Int, _ to: Int) -> Int {
            var b = boxes[order[from]]
            for k in from..<to {
                let o = boxes[order[k]]
                b.lo = Vec3(min(b.lo.x, o.lo.x), min(b.lo.y, o.lo.y), min(b.lo.z, o.lo.z))
                b.hi = Vec3(max(b.hi.x, o.hi.x), max(b.hi.y, o.hi.y), max(b.hi.z, o.hi.z))
            }
            let id = nodes.count
            nodes.append(Node(box: b, left: -1, right: -1, first: from, count: to - from))
            guard to - from > 8 else { return id }
            let e = b.hi - b.lo
            let axis = e.x >= e.y && e.x >= e.z ? 0 : (e.y >= e.z ? 1 : 2)
            func key(_ i: Int) -> Double {
                let c = boxes[i]
                switch axis {
                case 0: return c.lo.x + c.hi.x
                case 1: return c.lo.y + c.hi.y
                default: return c.lo.z + c.hi.z
                }
            }
            order[from..<to].sort { key($0) < key($1) }
            let mid = (from + to) / 2
            let l = build(from, mid)
            let r = build(mid, to)
            nodes[id].left = l
            nodes[id].right = r
            return id
        }
        _ = build(0, tris.count)
        // Whether segment p-q passes through the inside of triangle t.
        func pierces(_ p: Vec3, _ q: Vec3, _ t: (Vec3, Vec3, Vec3)) -> Bool {
            let e1 = t.1 - t.0, e2 = t.2 - t.0
            let n = e1.cross(e2)
            let dp = (p - t.0).dot(n), dq = (q - t.0).dot(n)
            let nn = n.length
            guard nn > 0 else { return false }
            let eps = tol * nn
            guard (dp > eps && dq < -eps) || (dp < -eps && dq > eps) else { return false }
            let x = p + (q - p) * (dp / (dp - dq))
            // Strictly inside the triangle.
            let c0 = (t.1 - t.0).cross(x - t.0).dot(n)
            let c1 = (t.2 - t.1).cross(x - t.1).dot(n)
            let c2 = (t.0 - t.2).cross(x - t.2).dot(n)
            let m = tol * nn * max(e1.length, e2.length)
            return c0 > m && c1 > m && c2 > m
        }
        var count = 0
        var stack: [Int] = []
        for i in tris.indices {
            stack.removeAll(keepingCapacity: true)
            stack.append(0)
            while let n = stack.popLast() {
                let node = nodes[n]
                guard touch(node.box, boxes[i]) else { continue }
                if node.left >= 0 {
                    stack.append(node.left)
                    stack.append(node.right)
                    continue
                }
                for k in node.first..<(node.first + node.count) {
                    let j = order[k]
                    guard j > i, touch(boxes[i], boxes[j]) else { continue }
                    let a = tris[i], b = tris[j]
                    // Corners compared and edges tried in place: no arrays
                    // made per pair, which is most of the work otherwise.
                    func shares(_ p: Vec3) -> Bool { same(p, b.0) || same(p, b.1) || same(p, b.2) }
                    if shares(a.0) || shares(a.1) || shares(a.2) { continue }
                    if pierces(a.0, a.1, b) || pierces(a.1, a.2, b) || pierces(a.2, a.0, b)
                        || pierces(b.0, b.1, a) || pierces(b.1, b.2, a) || pierces(b.2, b.0, a) {
                        count += 1
                    }
                }
            }
        }
        return count
    }
}

/// The last sweeps' triangles (`ModelerSweep.cachedMesh`), behind a
/// lock: the app asks from the main thread and agents from theirs, and the
/// sweep and mesh stored are themselves Sendable values.
final class ModelerSweepMeshCache: @unchecked Sendable {
    static let shared = ModelerSweepMeshCache()
    private let lock = NSLock()
    private var kept: [(sweep: ModelerSweep, detail: ModelerDetail, mesh: ModelerSweepMesh)] = []
    /// Bounded by what it holds, not by how many: a machine of two hundred
    /// pipes and rings asks for every one of them again at each change, and
    /// fewer kept than it has means all of them worked out each time. About
    /// 50 MB at the most.
    private static let most = 800_000
    private var held = 0

    func letGo() {
        lock.lock()
        defer { lock.unlock() }
        (kept, held) = ([], 0)
    }

    func mesh(_ sweep: ModelerSweep, _ detail: ModelerDetail) -> ModelerSweepMesh? {
        lock.lock()
        defer { lock.unlock() }
        guard let k = kept.firstIndex(where: { $0.detail == detail && $0.sweep == sweep }) else { return nil }
        let hit = kept.remove(at: k)
        kept.append(hit)
        return hit.mesh
    }

    func keep(_ sweep: ModelerSweep, _ detail: ModelerDetail, _ mesh: ModelerSweepMesh) {
        lock.lock()
        defer { lock.unlock() }
        for k in kept.indices.reversed() where kept[k].detail == detail && kept[k].sweep == sweep {
            held -= kept.remove(at: k).mesh.triangles.count
        }
        kept.append((sweep, detail, mesh))
        held += mesh.triangles.count
        while kept.count > 8, held > Self.most { held -= kept.removeFirst().mesh.triangles.count }
    }
}
