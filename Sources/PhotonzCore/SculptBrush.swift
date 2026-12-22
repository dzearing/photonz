import Foundation

// MARK: - Brushes on a sculpt
//
// A stroke is a brush drawn along a path of points on the surface. It is
// laid down as dabs a fifth of the brush's radius apart (closer when the
// detail is fine), each moving the points inside the brush by how near the
// middle they are (the falloff), and after every dab the triangles under it
// are remade to the detail size (`SculptEditMesh.refine`), so a pull of any
// length keeps even triangles.
//
// How far a brush moves the surface does not depend on how many dabs make
// the stroke: each dab does its share of a whole pass. One pass of draw at
// strength 1 raises the middle of the path by about half the radius.
//
// Symmetry repeats the stroke mirrored across x = 0 (and y = 0, z = 0 when
// asked). Each point takes the brush nearest it, so a stroke along the
// middle is not done twice.

/// What a brush does.
public enum SculptBrush: String, CaseIterable, Codable, Sendable {
    /// Raises the surface along the path (inverted, cuts in).
    case draw
    /// Builds up flat layers, like clay pressed on (inverted, scrapes).
    case clay
    /// Swells the surface outward along its own normals (inverted, shrinks).
    case inflate
    /// Evens out bumps.
    case smooth
    /// Levels the surface to its average plane.
    case flatten
    /// Draws the surface in toward the path, sharpening a line.
    case pinch
    /// Cuts a sharp groove (inverted, a sharp ridge).
    case crease
    /// Picks up the surface at the path's first point and carries it along.
    case grab
    /// Pulls the surface out along the path, a horn or a limb, adding
    /// triangles as it stretches.
    case snakeHook

    /// Brushes whose path is a pull through space after its first point,
    /// not a line on the surface.
    public var drags: Bool { self == .grab || self == .snakeHook }
}

/// How a brush's pull fades from its middle to its edge.
public enum SculptFalloff: String, CaseIterable, Codable, Sendable {
    /// A soft round fade.
    case smooth
    /// Strong in the middle, fading quickly.
    case sharp
    /// Even across most of the brush, fading only at its rim.
    case flat

    public var title: String { rawValue.capitalized }

    /// The share of the pull at `t` of the radius out from the middle.
    func weight(_ t: Float) -> Float {
        guard t < 1 else { return 0 }
        let u = max(0, t)
        switch self {
        case .smooth: return 1 - u * u * (3 - 2 * u)
        case .sharp: return (1 - u) * (1 - u) * (1 - u)
        case .flat:
            guard u > 0.7 else { return 1 }
            let v = (u - 0.7) / 0.3
            return 1 - v * v * (3 - 2 * v)
        }
    }
}

/// The planes a stroke is mirrored across.
public struct SculptSymmetry: OptionSet, Hashable, Codable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    /// Across x = 0, left to right.
    public static let x = SculptSymmetry(rawValue: 1)
    public static let y = SculptSymmetry(rawValue: 2)
    public static let z = SculptSymmetry(rawValue: 4)
}

/// One brush stroke.
public struct SculptStroke: Hashable, Sendable {
    public var brush: SculptBrush
    /// Where the brush goes, metres. For draw-like brushes, points on (or
    /// near) the surface; for grab and snake hook, the first point picks
    /// the surface and the rest are where it is pulled to.
    public var path: [Vec3]
    /// The brush's radius, metres.
    public var radius: Double
    /// 0 to 1.
    public var strength: Double
    public var invert: Bool
    public var falloff: SculptFalloff
    public var symmetry: SculptSymmetry
    /// A pen's pressure at each path point, 0 to 1, scaling the strength.
    public var pressure: [Double]?
    /// The triangle size the stroke remakes the surface to, metres; nil
    /// picks the sculpt's detail or a quarter of the radius, whichever is
    /// finer.
    public var detail: Double?

    public init(brush: SculptBrush, path: [Vec3], radius: Double, strength: Double = 0.5, invert: Bool = false,
                falloff: SculptFalloff = .smooth, symmetry: SculptSymmetry = .x, pressure: [Double]? = nil, detail: Double? = nil) {
        self.brush = brush
        self.path = path
        self.radius = radius
        self.strength = strength
        self.invert = invert
        self.falloff = falloff
        self.symmetry = symmetry
        self.pressure = pressure
        self.detail = detail
    }
}

extension SculptMesh {

    /// The mesh with `stroke` laid on it. `detail` is the sculpt's own
    /// triangle size, used when the stroke names none.
    public func stroked(_ stroke: SculptStroke, detail sculptDetail: Double? = nil) throws -> SculptMesh {
        guard !triangles.isEmpty else { throw SculptError("the sculpt has no surface to stroke") }
        guard let first = stroke.path.first else { throw SculptError("a stroke needs a path of at least one point") }
        guard stroke.radius > 0, stroke.radius.isFinite else { throw SculptError("a brush's radius is above 0") }
        guard (0...1).contains(stroke.strength) else { throw SculptError("strength is 0 to 1") }
        if stroke.brush.drags, stroke.path.count < 2 {
            throw SculptError("\(stroke.brush.rawValue) needs two points or more: where it picks up the surface and where it pulls it to")
        }
        let target = Float(stroke.detail ?? min(sculptDetail ?? .infinity, stroke.radius / 4))
        guard target > 0, target.isFinite else { throw SculptError("detail is above 0") }

        var edit = SculptEditMesh(self)
        edit.ceiling = max(Float(sculptDetail ?? 0), target) * 1.5
        let start = SIMD3(Float(first.x), Float(first.y), Float(first.z))
        guard let seed = edit.nearest(to: start) else { throw SculptError("the sculpt has no surface to stroke") }
        let gap = sculptLength(edit.positions[seed] - start)
        let reach = max(Float(stroke.radius), target * 3)
        guard gap <= reach else {
            throw SculptError(String(format: "the stroke starts %.3f m from the sculpt's surface; start its path on the surface (the answer's bounds say where it is)", gap))
        }
        var brush = SculptBrushRun(stroke: stroke, target: target)
        brush.setFrames(edit, at: start, reach: reach)
        if stroke.brush == .grab {
            brush.grab(&edit)
        } else {
            brush.dabs(&edit)
        }
        edit.mendTouched(detail: target)
        let out = edit.mesh
        guard out.quality.closed else { throw SculptError("the stroke tore the surface; try a smaller radius or a shorter pull") }
        return out
    }
}

/// One stroke being laid down.
struct SculptBrushRun {
    let stroke: SculptStroke
    let target: Float
    var frames: [Frame] = []
    /// What grab picked up: each point, whose frame it follows, its share.
    var carried: [(Int, Int, Float)] = []

    struct Frame {
        /// Multiplies a point to mirror it: (1, 1, 1) for the stroke as drawn.
        var sign: SIMD3<Float>
        var seed: Int
        var center: SIMD3<Float>
    }

    init(stroke: SculptStroke, target: Float) {
        self.stroke = stroke
        self.target = target
    }

    static func mirrors(_ s: SculptSymmetry) -> [SIMD3<Float>] {
        var out: [SIMD3<Float>] = [SIMD3(1, 1, 1)]
        for (axis, flag) in [(0, SculptSymmetry.x), (1, .y), (2, .z)] where s.contains(flag) {
            out += out.map { v in
                var m = v
                m[axis] = -m[axis]
                return m
            }
        }
        return out
    }

    var radius: Float { Float(stroke.radius) }

    /// The brush and each of its mirrors, on the surface at `start`; a mirror
    /// further than `reach` from the surface is left out.
    mutating func setFrames(_ edit: SculptEditMesh, at start: SIMD3<Float>, reach: Float) {
        frames = Self.mirrors(stroke.symmetry).compactMap { sign in
            let at = start * sign
            guard let s = edit.nearest(to: at), sculptLength(edit.positions[s] - at) <= reach else { return nil }
            return Frame(sign: sign, seed: s, center: edit.positions[s])
        }
    }

    /// Where the path is at each dab, and the pressure there.
    func samples(spacing: Float) -> [(SIMD3<Float>, Float)] {
        let pts = stroke.path.map { SIMD3(Float($0.x), Float($0.y), Float($0.z)) }
        func pressure(_ i: Int, _ f: Float) -> Float {
            guard let p = stroke.pressure, !p.isEmpty else { return 1 }
            let a = Float(p[min(i, p.count - 1)]), b = Float(p[min(i + 1, p.count - 1)])
            return max(0, min(1, a + (b - a) * f))
        }
        // Evenly along the whole path, however many points draw it: a dab at
        // least for each point would press a finely drawn path in deeper.
        var ends: [Float] = [0]
        for i in 0..<(pts.count - 1) { ends.append(ends[i] + sculptLength(pts[i + 1] - pts[i])) }
        let total = ends[pts.count - 1]
        var out: [(SIMD3<Float>, Float)] = [(pts[0], pressure(0, 0))]
        guard total > 0 else { return out }
        let n = max(1, Int((total / spacing).rounded(.up)))
        var i = 0
        for k in 1...n {
            let far = total * Float(k) / Float(n)
            while i < pts.count - 2, ends[i + 1] < far { i += 1 }
            let run = ends[i + 1] - ends[i]
            let f = run > 0 ? min(1, (far - ends[i]) / run) : 1
            out.append((k == n ? pts[pts.count - 1] : pts[i] + (pts[i + 1] - pts[i]) * f, pressure(i, f)))
        }
        return out
    }

    // MARK: Dabs along the surface (and the snake hook's pull)

    /// How far apart the dabs are: a fifth of the brush apart; a pull steps
    /// a tenth of the radius, so an edge in the fading band stretches by at
    /// most about a third a step (the fade runs over half the radius) and a
    /// split keeps up at any detail.
    var spacing: Float { stroke.brush.drags ? radius * 0.1 : radius * 0.2 }

    mutating func dabs(_ edit: inout SculptEditMesh) {
        let points = samples(spacing: spacing)
        // Each dab does its share of a pass: a one-point stroke is one
        // whole dab.
        let share = points.count == 1 ? 1 : spacing / radius
        var previous = points[0].0
        for (k, (at, pressure)) in points.enumerated() {
            let move = at - previous
            previous = at
            if stroke.brush == .snakeHook {
                guard k > 0 else { continue }
                pull(&edit, by: move)
                continue
            }
            dab(&edit, at: at, ahead: k + 1 < points.count ? points[k + 1].0 - at : move, pressure: pressure, share: share)
        }
    }

    /// One dab at `at`, the stroke going `ahead` from there, doing `share`
    /// of a whole pass.
    mutating func dab(_ edit: inout SculptEditMesh, at: SIMD3<Float>, ahead: SIMD3<Float>, pressure: Float, share: Float) {
        let sign: Float = stroke.invert ? -1 : 1
        // Find each frame's centre on the surface as it now is.
        for f in frames.indices {
            let q = at * frames[f].sign
            let s = edit.walk(from: frames[f].seed, toward: q)
            frames[f].seed = s
            let n = edit.normal(at: s)
            frames[f].center = q - n * sculptDot(q - edit.positions[s], n)
        }
        let owned = regions(edit)
        guard !owned.isEmpty else { return }
        let w0 = Float(stroke.strength) * pressure
        // Which way the stroke is going here: pinch and crease pull
        // across it, toward its line, never along it (that bunches
        // points into slivers at each dab).
        let travel = sculptLength(ahead) > 0 ? ahead / sculptLength(ahead) : SIMD3<Float>.zero
        // Each frame's average plane under the brush.
        var planes: [(c: SIMD3<Float>, n: SIMD3<Float>)] = frames.map { _ in (.zero, .zero) }
        var totals = [Float](repeating: 0, count: frames.count)
        for (p, f, w) in owned {
            planes[f].c += edit.positions[p] * w
            planes[f].n += edit.normal(at: p) * w
            totals[f] += w
        }
        for f in planes.indices where totals[f] > 0 {
            planes[f].c /= totals[f]
            let l = sculptLength(planes[f].n)
            planes[f].n = l > 0 ? planes[f].n / l : SIMD3(0, 1, 0)
        }
        // A pull toward the stroke's line that stops a third of a
        // triangle short of it, so points from either side never land
        // on top of each other (a pinch that cannot be joined away).
        let floor = target / 3
        func gather(_ toward: SIMD3<Float>, _ k: Float) -> SIMD3<Float> {
            let dist = sculptLength(toward)
            guard dist > floor, k > 0 else { return k < 0 ? toward * k : .zero }
            return toward / dist * min(dist * k, dist - floor)
        }
        var moves: [(Int, SIMD3<Float>)] = []
        moves.reserveCapacity(owned.count)
        for (p, f, fall) in owned {
            let w = fall * w0
            let pos = edit.positions[p]
            let (c, n) = planes[f]
            let height = sculptDot(pos - c, n)
            var toCentre = frames[f].center - pos
            toCentre -= n * sculptDot(toCentre, n)
            // Level with the surface, or taking it out would put back some of
            // what was just taken out along the normal: a crest pinched
            // along its length sank a little at every dab.
            var along = travel * frames[f].sign
            along -= n * sculptDot(along, n)
            let run = sculptDot(along, along)
            if run > 1e-6 { toCentre -= along * (sculptDot(toCentre, along) / run) }
            var d = SIMD3<Float>.zero
            switch stroke.brush {
            case .draw:
                d = n * (sign * 0.5 * radius * w * share)
            case .inflate:
                d = edit.normal(at: p) * (sign * 0.4 * radius * w * share)
            case .clay:
                // Press toward a plane a little above (or below) the
                // average, only where the surface has not reached it.
                let level = sign * 0.15 * radius
                if (level - height) * sign > 0 { d = n * ((level - height) * min(1, w * share * 4)) }
            case .smooth:
                guard let mid = edit.neighbourMean(p) else { continue }
                d = (mid - pos) * min(1, w * share * 5)
            case .flatten:
                d = n * (-height * min(1, w * share * 3))
            case .pinch:
                d = gather(toCentre, sign * w * share * 0.8)
            case .crease:
                d = n * (-sign * 0.3 * radius * w * share) + gather(toCentre, w * share * 0.6)
            case .grab, .snakeHook:
                break
            }
            // Clay and flatten press points onto a plane, which squashes
            // the walls of any finer detail under them into slivers:
            // they smooth a little as they go, as sculpting apps do.
            if stroke.brush == .clay || stroke.brush == .flatten {
                if let mid = edit.neighbourMean(p) { d += (mid - pos) * min(1, w * share * 2) }
            }
            moves.append((p, pos + d))
        }
        for (p, to) in moves { edit.move(p, to: to) }
        let gathers = stroke.brush == .pinch || stroke.brush == .crease
        let lines = frames.map { ($0.center, travel * $0.sign) }
        edit.refine(edit.withRing(owned.map(\.0)), detail: target, ease: !gathers, easeAlong: gathers && frames.count == 1 ? travel : nil,
                    keeps: gathers ? { p in
                        // How far from the nearest brush's line.
                        lines.reduce(Float.infinity) { best, line in
                            let d = p - line.0
                            let off = d - line.1 * sculptDot(d, line.1)
                            return min(best, sculptDot(off, off))
                        }
                    } : nil)
        reseed(edit, near: owned.map(\.0))
    }

    /// The snake hook: the surface round each frame's tip moves with it.
    mutating func pull(_ edit: inout SculptEditMesh, by move: SIMD3<Float>) {
        for f in frames.indices {
            let s = edit.walk(from: frames[f].seed, toward: frames[f].center)
            frames[f].seed = s
        }
        // The brush is a tube along the pull, not a ball: a point's share is
        // how far it is from the line of the pull, so the tip keeps its
        // width as it goes instead of thinning to a needle (a ball's points
        // round the tip lag a little each step until it is a spike). Points more
        // than a radius behind the tip are left.
        let length = sculptLength(move)
        guard length > 0 else { return }
        var best: [Int: (Int, Float)] = [:]
        for (f, frame) in frames.enumerated() {
            let along = move * frame.sign / length
            let c = frame.center
            func across(_ p: SIMD3<Float>) -> Float {
                let d = p - c
                return sculptLength(d - along * sculptDot(d, along))
            }
            for p in edit.within(from: frame.seed, { q in
                across(q) < radius && sculptDot(q - c, along) > -radius
            }) {
                let back = max(0, -sculptDot(edit.positions[p] - c, along))
                // Full strength out to half the radius, the falloff beyond:
                // a tube thinner than a few triangles would fold into a line.
                let out = max(0, across(edit.positions[p]) / radius - 0.5) * 2
                // The same behind the tip: the cap's rim keeps up, or the
                // tube narrows a little every step.
                let behind = max(0, back / radius - 0.5) * 2
                let w = stroke.falloff.weight(out) * SculptFalloff.smooth.weight(behind)
                if let was = best[p], was.1 >= w { continue }
                best[p] = (f, w)
            }
        }
        let owned = best.map { ($0.key, $0.value.0, $0.value.1) }.filter { $0.2 > 0 }.sorted { $0.0 < $1.0 }
        for (p, f, fall) in owned {
            edit.move(p, to: edit.positions[p] + move * frames[f].sign * fall)
        }
        for f in frames.indices { frames[f].center += move * frames[f].sign }
        // The very tip holds still while the triangles behind it are
        // remade, or joining and easing would drag it back.
        let lead = Set(owned.filter { $0.2 >= 0.95 }.map(\.0))
        edit.refine(edit.withRing(owned.map(\.0)), detail: target, pinned: lead)
        reseed(edit, near: owned.map(\.0))
    }

    /// The points under every frame's brush, each given to the frame whose
    /// centre is nearest, with its falloff there.
    func regions(_ edit: SculptEditMesh) -> [(Int, Int, Float)] {
        var best: [Int: (Int, Float)] = [:]
        for (f, frame) in frames.enumerated() {
            for p in edit.within(radius, of: frame.center, from: frame.seed) {
                let d = sculptLength(edit.positions[p] - frame.center)
                if let was = best[p], was.1 <= d { continue }
                best[p] = (f, d)
            }
        }
        return best.map { p, v in (p, v.0, stroke.falloff.weight(v.1 / radius)) }.filter { $0.2 > 0 }.sorted { $0.0 < $1.0 }
    }

    /// A frame whose point was joined away takes the nearest of those the
    /// brush worked on.
    mutating func reseed(_ edit: SculptEditMesh, near: [Int]) {
        for f in frames.indices where edit.deadPoint[frames[f].seed] {
            let c = frames[f].center
            var best: Int?, bestD = Float.infinity
            for p in near where !edit.deadPoint[p] {
                let d = sculptDot(edit.positions[p] - c, edit.positions[p] - c)
                if d < bestD { (best, bestD) = (p, d) }
            }
            frames[f].seed = best ?? edit.nearest(to: c) ?? frames[f].seed
        }
    }

    // MARK: Grab

    /// Picks up the points under each frame's brush at the start and
    /// carries them along the path, a little at a time so the triangles
    /// can keep up.
    mutating func grab(_ edit: inout SculptEditMesh) {
        pickUp(edit)
        let points = samples(spacing: spacing)
        var previous = points[0].0
        for (at, _) in points.dropFirst() {
            carry(&edit, by: at - previous)
            previous = at
        }
    }

    /// What each point under the brushes will carry: its share of the pull
    /// and whose frame it follows.
    mutating func pickUp(_ edit: SculptEditMesh) {
        carried = regions(edit).map { ($0.0, $0.1, $0.2) }
    }

    /// The points picked up, moved on by `move`.
    mutating func carry(_ edit: inout SculptEditMesh, by move: SIMD3<Float>) {
        for (p, f, w) in carried { edit.move(p, to: edit.positions[p] + move * frames[f].sign * w) }
        let before = edit.positions.count
        let lead = Set(carried.filter { $0.2 >= 0.5 }.map(\.0))
        let patch = edit.refine(edit.withRing(carried.map(\.0)), detail: target, pinned: lead)
        guard edit.positions.count > before || carried.contains(where: { edit.deadPoint[$0.0] }) else { return }
        // New points carry the share of the points round them.
        var share: [Int: (Int, Float)] = [:]
        share.reserveCapacity(carried.count)
        for (p, f, w) in carried where !edit.deadPoint[p] { share[p] = (f, w) }
        for p in patch where p >= before {
            let ns = edit.neighbours(p).filter { $0 < before }
            guard !ns.isEmpty else { continue }
            let w = ns.reduce(Float(0)) { $0 + (share[$1]?.1 ?? 0) } / Float(ns.count)
            guard w > 0 else { continue }
            let most = ns.max { (share[$0]?.1 ?? 0) < (share[$1]?.1 ?? 0) }.flatMap { share[$0]?.0 } ?? 0
            share[p] = (most, w)
        }
        carried = share.map { ($0.key, $0.value.0, $0.value.1) }.sorted { $0.0 < $1.0 }
    }
}
