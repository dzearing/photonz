import Foundation

// MARK: - Pushing, pulling and stretching clay by hand
//
// A drag on the screen has no depth, so what it does to clay seen face on has
// to be decided. Pull keeps the clay under the pointer and also brings it
// toward the eye, as far as the pointer has gone and as much as the surface
// faces the eye: a nose comes out of a face seen from the front, and an arm
// out of a side goes where it is drawn. Push presses straight in, deeper the
// further the drag goes, and never through the far side.

/// Where a press on clay carries what it holds.
public struct SculptCarry: Hashable, Sendable {
    public enum Way: Hashable, Sendable {
        /// Across the view, as a grab always went.
        case across
        /// After the pointer and out toward the eye.
        case out
        /// Straight in.
        case into
        /// Straight out: Push turned round.
        case raise
    }

    public let way: Way
    private let from: Vec3
    private let normal: Vec3
    private let forward: Vec3
    /// How far in the far side is; nil for clay with no end to it.
    private let room: Double?

    /// How deep a push goes for how far the hand has.
    static let depth = 1.0

    public init(_ way: Way, at hit: SculptHit, forward: Vec3, room: Double? = nil) {
        (self.way, from, normal, self.forward, self.room) = (way, hit.point, hit.normal, forward, room)
    }

    /// Where the brush's ring lies, the clay it holds being at `to`: round the
    /// dent it presses, and with the pointer where the clay goes with that.
    func ring(at to: Vec3) -> (point: Vec3, normal: Vec3) {
        way == .into || way == .raise ? (from, normal) : (to, forward * -1)
    }

    /// Where the clay taken hold of is, the pointer being along `ray`.
    public func to(_ ray: ModelerRay) -> Vec3? {
        // Where the pointer crosses the way through it that faces the view.
        let lean = ray.direction.dot(forward)
        guard abs(lean) > 1e-9 else { return nil }
        let t = (from - ray.origin).dot(forward) / lean
        guard t > 0 else { return nil }
        let at = ray.point(at: t), far = (at - from).length
        switch way {
        case .across: return at
        case .out:
            // Along the ray itself, so it stays under the pointer.
            let facing = max(0, -normal.dot(forward)), slant = max(0.2, lean)
            return at - ray.direction * min(far * facing / slant, t * 0.8)
        case .into:
            let deep = far * Self.depth
            // Eased to a stop short of the far side.
            guard let room, room > 0 else { return from - normal * deep }
            let most = room * 0.8
            return from - normal * (most * (1 - exp(-deep / most)))
        case .raise: return from + normal * (far * Self.depth)
        }
    }
}

extension SculptMesh {
    /// How far it is through the clay from `p` on the surface, going `way`.
    public func room(from p: Vec3, along way: Vec3) -> Double? {
        SculptRayCast.exit(ModelerRay(origin: p, direction: way), triangles: triangles, positions: positions)
    }
}

extension SculptRayCast {
    /// How far along `ray`, begun inside, the surface is left.
    static func exit(_ ray: ModelerRay, triangles: [SIMD3<UInt32>], positions: [SIMD3<Float>], dead: [Bool] = []) -> Double? {
        let cast = Ray(ray), n = triangles.count
        guard n > 0 else { return nil }
        let chunk = max(8_192, (n + 15) / 16)
        let near = sculptMap((n + chunk - 1) / chunk, least: 1) { c -> Float in
            var least = Float.infinity
            for i in (c * chunk)..<min(n, (c + 1) * chunk) where dead.isEmpty || !dead[i] {
                let t = triangles[i]
                // Turned round, so it is met from behind; not the one begun on.
                if let far = cast.meets(positions[Int(t.x)], positions[Int(t.z)], positions[Int(t.y)]), far > 1e-5, far < least { least = far }
            }
            return least
        }
        guard let least = near.min(), least.isFinite else { return nil }
        return Double(least)
    }
}

/// Clay taken hold of at its outline. A press a few points inside the outline
/// lands on clay that is already well round toward the eye, so a nose pulled
/// off the edge of a side view stood off to one side of the face. What is seen
/// there is the outline, so that is what is taken.
public enum SculptOutline {
    /// `hit` slid out to the outline, and how far the ray went with it; nil
    /// when the outline is further than `reach` metres off, or `hit` faces the
    /// eye and is simply what it looks like.
    public static func near(_ hit: SculptHit, along ray: ModelerRay, reach: Double, cast: (ModelerRay) -> SculptHit?) -> (hit: SculptHit, by: Vec3)? {
        let facing = -hit.normal.dot(ray.direction)
        guard reach > 0, facing < 0.6 else { return nil }
        let out = hit.normal + ray.direction * facing, l = out.length
        guard l > 1e-6 else { return nil }
        let way = out * (1 / l)
        func at(_ far: Double) -> SculptHit? {
            guard let found = cast(ModelerRay(origin: ray.origin + way * far, direction: ray.direction)) else { return nil }
            // Clay further back seen past the edge is off it.
            return found.distance - hit.distance > reach * 4 ? nil : found
        }
        guard at(reach) == nil else { return nil }
        var on = (0.0, hit), off = reach
        for _ in 0..<9 {
            let middle = (on.0 + off) / 2
            if let found = at(middle) { on = (middle, found) } else { off = middle }
        }
        return (on.1, way * on.0)
    }

    /// The outline nearest a press just outside it, and how far the ray goes
    /// to it; nil when it is further than `reach` metres off. A hand that
    /// follows an outline starts beside it as often as on it.
    public static func beside(_ ray: ModelerRay, reach: Double, cast: (ModelerRay) -> SculptHit?) -> (hit: SculptHit, by: Vec3)? {
        guard reach > 0, cast(ray) == nil else { return nil }
        var best: (hit: SculptHit, by: Vec3)?, near = reach
        for way in round(ray) {
            func at(_ far: Double) -> SculptHit? { cast(ModelerRay(origin: ray.origin + way * far, direction: ray.direction)) }
            // Only a way that beats the best so far is followed in.
            guard var on = at(near) else { continue }
            var off = 0.0, far = near
            for _ in 0..<9 {
                let middle = (off + far) / 2
                if let found = at(middle) { (far, on) = (middle, found) } else { off = middle }
            }
            (best, near) = ((on, way * far), far)
        }
        return best
    }

    /// Whether a ring of `radius` metres round `ray` lies partly off the clay.
    static func crosses(_ ray: ModelerRay, radius: Double, cast: (ModelerRay) -> SculptHit?) -> Bool {
        round(ray).contains { cast(ModelerRay(origin: ray.origin + $0 * radius, direction: ray.direction)) == nil }
    }

    /// Whether what is put down along `ray` is one thing on the middle, not
    /// one on each side: seen from the side, straight through the middle, a
    /// ring at the outline is round a chin or a neck. With clay all round it
    /// it is an ear.
    public static func takesMiddle(_ ray: ModelerRay, _ middle: SculptMiddle, radius: Double, cast: (ModelerRay) -> SculptHit?) -> Bool {
        abs(ray.direction.dot(middle.normal)) > side && crosses(ray, radius: radius * 0.85, cast: cast)
    }

    /// How straight along the mirror's normal counts as from the side: 25 degrees.
    static let side = 0.9

    /// Sixteen ways across `ray`.
    private static func round(_ ray: ModelerRay) -> [Vec3] {
        let side = abs(ray.direction.y) < 0.9 ? Vec3(0, 1, 0) : Vec3(1, 0, 0)
        let u = ray.direction.cross(side).normalized, v = ray.direction.cross(u).normalized
        return (0..<16).map { u * cos(Double($0) * .pi / 8) + v * sin(Double($0) * .pi / 8) }
    }
}

// MARK: - Stretch

/// A sculpt made taller, wider or thinner by a handle on its box, or by a drag
/// on the clay itself. What is masked stays put.
public struct SculptStretch: Hashable, Sendable {

    /// The middle of one side of the box, or a corner, which keeps the shape.
    public enum Handle: Hashable, Sendable {
        case side(axis: Int, high: Bool)
        case corner(Int)

        public static let all: [Handle] = (0..<3).flatMap { [.side(axis: $0, high: true), .side(axis: $0, high: false)] } + (0..<8).map(Handle.corner)
    }

    /// The box round what is not masked.
    public let low: Vec3, high: Vec3
    /// What it is alike about, across x; nil with symmetry off.
    public let middle: SculptMiddle?
    private let isMasked: Bool
    /// How far along the clay each point is from what is masked, and the
    /// masked points at its edge. Empty with nothing masked.
    private let away: [Float], rim: [Int]

    /// How near a handle the pointer has to be, points.
    public static let reach = 14.0
    static let least = 0.05, most = 20.0

    /// Nil when all of it is masked.
    public init?(_ mesh: SculptMesh, middle: SculptMiddle? = nil) {
        self.middle = middle
        isMasked = mesh.isMasked
        if isMasked, let mask = mesh.mask {
            var lo = SIMD3<Float>(repeating: .infinity), hi = -lo
            for (i, p) in mesh.positions.enumerated() where mask[i] < 128 {
                lo = SIMD3(min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z))
                hi = SIMD3(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z))
            }
            guard lo.x < hi.x else { return nil }
            (low, high) = (SculptMesh.vec(lo), SculptMesh.vec(hi))
            (away, rim) = Self.away(mesh, mask)
        } else {
            guard let (lo, hi) = mesh.bounds else { return nil }
            (low, high) = (lo, hi)
            (away, rim) = ([], [])
        }
    }

    /// The shortest way along the edges from what is masked to every point.
    private static func away(_ mesh: SculptMesh, _ mask: [UInt8]) -> ([Float], [Int]) {
        let p = mesh.positions
        // Every edge from both its ends, packed point by point.
        var start = [Int32](repeating: 0, count: p.count + 1)
        for t in mesh.triangles { for c in 0..<3 { start[Int(t[c]) + 1] += 2 } }
        for i in 1..<start.count { start[i] += start[i - 1] }
        var next = start, list = [Int32](repeating: 0, count: Int(start.last ?? 0))
        for t in mesh.triangles {
            for c in 0..<3 {
                let i = Int(t[c])
                list[Int(next[i])] = Int32(t[(c + 1) % 3])
                list[Int(next[i]) + 1] = Int32(t[(c + 2) % 3])
                next[i] += 2
            }
        }
        var far = [Float](repeating: .infinity, count: p.count), rim: [Int] = []
        var heap = SculptNearest()
        for i in p.indices where mask[i] >= 128 {
            far[i] = 0
            if (start[i]..<start[i + 1]).contains(where: { mask[Int(list[Int($0)])] < 128 }) {
                rim.append(i)
                heap.push(0, i)
            }
        }
        while let (d, i) = heap.pop() {
            guard d <= far[i] else { continue }
            for k in start[i]..<start[i + 1] {
                let q = Int(list[Int(k)]), to = d + sculptLength(p[q] - p[i])
                if to < far[q] {
                    far[q] = to
                    heap.push(to, q)
                }
            }
        }
        return (far, rim)
    }

    static func pick(_ v: Vec3, _ a: Int) -> Double { a == 0 ? v.x : a == 1 ? v.y : v.z }
    static func axis(_ a: Int) -> Vec3 { Vec3(a == 0 ? 1 : 0, a == 1 ? 1 : 0, a == 2 ? 1 : 0) }

    /// Where a handle stands, the box having gone by `motion`.
    public func place(_ handle: Handle, after factors: Vec3 = Vec3(1, 1, 1), about: Vec3 = .zero) -> Vec3 {
        let p: Vec3
        switch handle {
        case .side(let axis, let isHigh):
            let mid = (low + high) * 0.5
            let at = isHigh ? high : low
            p = Vec3(axis == 0 ? at.x : mid.x, axis == 1 ? at.y : mid.y, axis == 2 ? at.z : mid.z)
        case .corner(let k): p = Vec3(k & 1 != 0 ? high.x : low.x, k & 2 != 0 ? high.y : low.y, k & 4 != 0 ? high.z : low.z)
        }
        let d = p - about
        return about + Vec3(d.x * factors.x, d.y * factors.y, d.z * factors.z)
    }

    /// The scale that puts `handle`, taken hold of along `from`, where the
    /// pointer along `ray` has it. The other side stays where it is; with
    /// `both` (Option), or across the middle of a sculpt that is alike on both
    /// sides, the two go together.
    public func scale(_ handle: Handle, from: ModelerRay, to ray: ModelerRay, both: Bool = false) -> (about: Vec3, factors: Vec3) {
        let mid = (low + high) * 0.5
        let across = middle.map { abs($0.normal.x) > 0.99 ? $0.onto(mid) : mid }
        switch handle {
        case .side(let a, let isHigh):
            let way = Self.axis(a), at = place(handle)
            var about = isHigh ? low : high
            if both { about = mid }
            if a == 0, let across { about = across }
            let span = Self.pick(at - about, a)
            guard abs(span) > 1e-9, let s0 = Self.along(way, through: at, from), let s1 = Self.along(way, through: at, ray) else { return (about, Vec3(1, 1, 1)) }
            let f = min(max((span + s1 - s0) / span, Self.least), Self.most)
            return (about, Vec3(a == 0 ? f : 1, a == 1 ? f : 1, a == 2 ? f : 1))
        case .corner(let k):
            let at = place(handle)
            var about = place(.corner(7 - k))
            if both { about = mid }
            if let across { about = Vec3(across.x, about.y, about.z) }
            let out = at - about, long = out.length
            guard long > 1e-9, let s0 = Self.along(out * (1 / long), through: at, from), let s1 = Self.along(out * (1 / long), through: at, ray) else { return (about, Vec3(1, 1, 1)) }
            let f = min(max((long + s1 - s0) / long, Self.least), Self.most)
            return (about, Vec3(f, f, f))
        }
    }

    /// How far along the line through `at` it comes nearest `ray`.
    private static func along(_ way: Vec3, through at: Vec3, _ ray: ModelerRay) -> Double? {
        let w = at - ray.origin, b = way.dot(ray.direction), d = 1 - b * b
        guard d > 1e-4 else { return nil }
        return (b * ray.direction.dot(w) - way.dot(w)) / d
    }

    /// `mesh` with its points gone to where the stretch has them; what is
    /// masked less, and wholly masked not at all. Its triangles are as they
    /// were, for a picture while the hand is still down.
    public func stretched(_ mesh: SculptMesh, about: Vec3, factors: Vec3) -> SculptMesh {
        var out = mesh
        let c = SculptMesh.float(about), f = SculptMesh.float(factors)
        guard isMasked else {
            out.positions = mesh.positions.map { c + ($0 - c) * f }
            return out
        }
        guard let mask = mesh.mask, away.count == mask.count else { return out }
        // Eased in beside the mask, over twice as far as the clay there would
        // move, or its edge would tear into a step.
        let step = rim.reduce(Float(0)) { max($0, sculptLength((mesh.positions[$1] - c) * (f - 1))) }
        let most = away.reduce(Float(0)) { $1.isFinite ? max($0, $1) : $0 }
        let over = max(min(step * 2.2, most * 0.6), most * 0.02, 1e-6)
        out.positions = mesh.positions.indices.map { i in
            let p = mesh.positions[i], t = min(1, away[i] / over)
            let give = min(1 - Float(mask[i]) / 255, t * t * (3 - 2 * t))
            return p + (c + (p - c) * f - p) * give
        }
        return out
    }

    /// The same with its triangles made even again wherever they were drawn
    /// out or crowded.
    public func landed(_ mesh: SculptMesh, about: Vec3, factors: Vec3, detail: Double) throws -> SculptMesh {
        try even(mesh, to: stretched(mesh, about: about, factors: factors).positions, by: SculptMesh.float(factors), detail: Float(detail))
    }

    /// Clay pressed thin turns so tightly at its rim that no even triangles
    /// could follow it: made even there, the rim came out as teeth. The ones
    /// it was pressed with lie along the rim and follow it exactly, so they
    /// are kept.
    private func even(_ mesh: SculptMesh, to stretched: [SIMD3<Float>], by factors: SIMD3<Float>, detail: Float) throws -> SculptMesh {
        let half = detail / 2
        var edit = SculptEditMesh(mesh), to = stretched
        edit.minds = false
        edit.ceiling = detail * 1.5
        edit.startStroke()
        // How it turns once it is there, read before anything is remade.
        var there = edit
        for p in to.indices { there.place(p, at: to[p]) }
        var want = there.wanted(Array(to.indices), detail: detail, finest: half / 8)
        // The rim's long edges are split while it is as it was, where how it
        // curves is plain to read.
        edit.splitDrawnOut(&to, &want, over: detail * 4 / 3, within: half, by: factors)
        // What is masked keeps its very points.
        let moved = edit.positions.indices.filter { !isMasked || edit.positions[$0] != to[$0] }
        for p in moved { edit.move(p, to: to[p]) }
        let gone = Set(isMasked ? moved : []), pinned = isMasked ? Set(edit.positions.indices.filter { !gone.contains($0) }) : []
        let held = SculptOldSurface(edit, within: .infinity, of: [.zero], reach: detail * 2)
        edit.fixed = Set(moved.filter { want[$0] <= half })
        let loose = moved.filter { !edit.fixed.contains($0) }
        // The finest first: a coarser pass leaves alone what is already finer.
        var finest = detail
        for size in [half / 8, half / 4, half / 2, half, detail] {
            let part = loose.filter { (size == detail || want[$0] <= size * 1.42) && (size < half / 6 || want[$0] > size * 0.71) }
            guard !part.isEmpty else { continue }
            finest = min(finest, size)
            edit.forgetGrain()
            edit.refine(part, detail: size, pinned: pinned, curved: true)
        }
        edit.forgetGrain()
        edit.mendTouched(detail: finest)
        guard edit.isSoundWhereTouched else { throw SculptError("the stretch tore the surface; go less far") }
        // Joining and evening leaves points a little under the curve.
        guard let held else { return edit.mesh }
        let todo = edit.touchedAlive.filter { !pinned.contains($0) && !edit.fixed.contains($0) }
        let back = held.reading { held in sculptMap(todo.count) { held.onto(edit.positions[todo[$0]]) } }
        for (p, at) in zip(todo, back) {
            if let at, sculptLength(at - edit.positions[p]) < half { edit.move(p, to: at) }
        }
        return edit.mesh
    }
}

extension SculptEditMesh {
    /// Splits every edge that is longer than `long` once its ends are where
    /// `to` has them, on the curve it lies on now, where triangles as fine as
    /// `fine` are wanted. `factors` is what a small way here becomes there.
    mutating func splitDrawnOut(_ to: inout [SIMD3<Float>], _ want: inout [Float], over long: Float, within fine: Float, by factors: SIMD3<Float>) {
        var fresh = positions.indices.filter { want[$0] <= fine }
        for _ in 0..<12 {
            let some = fresh
            let todo = sculptGather(some.count) { part, out in
                for i in part {
                    let p = some[i]
                    for q in neighbours(p) {
                        let l = sculptLength(to[p] - to[q])
                        if l > long { out.append((min(p, q), max(p, q), l)) }
                    }
                }
            }.sorted { $0.2 != $1.2 ? $0.2 > $1.2 : ($0.0, $0.1) < ($1.0, $1.1) }
            fresh = []
            for (a, b, _) in todo {
                let middle = (positions[a] + positions[b]) * 0.5, on = bowed(a, b)
                guard positions[a] != to[a] || positions[b] != to[b], let m = split(a, b, at: on) else { continue }
                to.append((to[a] + to[b]) * 0.5 + (on - middle) * factors)
                want.append((want[a] + want[b]) * 0.5)
                if want[m] <= fine { fresh.append(m) }
            }
            if fresh.isEmpty { return }
        }
    }

    /// How big triangles may be at each of `points` and still follow how the
    /// surface turns there, between `finest` and `detail`, growing no faster
    /// than triangles can from one place to the next. By every point's number.
    func wanted(_ points: [Int], detail: Float, finest: Float) -> [Float] {
        let normals = reading { r in
            sculptMap(positions.count) { i -> SIMD3<Float> in
                let n = r.normal(at: i), l = sculptLength(n)
                return l > 0 ? n / l : .zero
            }
        }
        var want = [Float](repeating: detail, count: positions.count)
        let read = sculptMap(points.count) { i -> Float in
            let p = points[i]
            var bend: Float = 0
            for q in neighbours(p) {
                bend = max(bend, sculptLength(normals[p] - normals[q]) / max(sculptLength(positions[p] - positions[q]), finest * 0.25))
            }
            return min(detail, max(finest, 0.35 / max(bend, 1e-6)))
        }
        for (i, p) in points.enumerated() { want[p] = read[i] }
        var todo = SculptNearest()
        for p in points where want[p] < detail { todo.push(want[p], p) }
        while let (w, p) = todo.pop() {
            guard w <= want[p] else { continue }
            for q in neighbours(p) {
                let next = w + sculptLength(positions[p] - positions[q]) * 0.5
                if next < want[q] {
                    want[q] = next
                    todo.push(next, q)
                }
            }
        }
        return want
    }
}
