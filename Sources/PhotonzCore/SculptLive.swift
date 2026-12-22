import Foundation

// MARK: - A sculpt held open while a person brushes it
//
// An agent's stroke is laid whole (`SculptMesh.stroked`): the mesh is read
// in, stroked and packed out. A person's stroke grows as the pointer moves,
// on a mesh of hundreds of thousands of triangles that has to be on screen
// again within a frame, so the mesh stays open between strokes (reading one
// of 650,000 triangles in costs a fifth of a second), each move lays only its
// own dabs, and what is handed out to be drawn is only the points and
// triangles that changed.
//
// It is the same brush as an agent's (`SculptBrushRun.dab`), so the two make
// the same marks. Whoever owns one uses it from one thread at a time.

/// Where a ray meets a sculpt.
public struct SculptHit: Hashable, Sendable {
    public var point: Vec3
    /// Which way the surface faces there, unit length.
    public var normal: Vec3
    /// How far along the ray.
    public var distance: Double
}

/// What to draw again: points by their number, triangles by theirs. A
/// triangle that is gone comes back with its corners all alike, which draws
/// nothing, so numbers never move.
public struct SculptChange: Sendable {
    public struct Point: Sendable {
        public var index: UInt32
        public var position: SIMD3<Float>
        public var normal: SIMD3<Float>
        /// How masked it is, 0 to 255.
        public var mask: UInt8 = 0
        /// On a hard edge, such as the rim of a cut.
        public var hard = false
    }

    public struct Triangle: Sendable {
        public var index: UInt32
        public var corners: SIMD3<UInt32>
    }

    public var points: [Point] = []
    public var triangles: [Triangle] = []
    /// How many numbers there are now, gone ones included.
    public var pointCount = 0
    public var triangleCount = 0

    public var isEmpty: Bool { points.isEmpty && triangles.isEmpty }
}

/// A lazy stroke: the brush is towed behind the pointer on a line this long,
/// so a shaking hand draws a steady curve. A line of 0 follows the pointer.
public struct SculptSteady: Hashable, Sendable {
    public var length: Double
    private var at: Vec3?

    public init(length: Double) { self.length = length }

    public mutating func follow(_ pointer: Vec3) -> Vec3 {
        guard length > 0, let was = at else {
            at = pointer
            return pointer
        }
        let pull = pointer - was
        let far = pull.length
        if far > length { at = was + pull * ((far - length) / far) }
        return at ?? pointer
    }
}

public final class SculptLive {
    private var edit: SculptEditMesh
    public let detail: Double
    private var run: SculptBrushRun?
    /// Where the last dab was laid, and where the pointer was last.
    private var last: SIMD3<Float> = .zero
    private var pointer: SIMD3<Float> = .zero
    private var pressure: Float = 1
    private var dabs = 0
    /// How many points there were when the stroke began.
    private var began = 0

    public init(_ mesh: SculptMesh, detail: Double) {
        edit = SculptEditMesh(mesh)
        edit.log = SculptChangeLog()
        self.detail = detail
    }

    public var isStroking: Bool { run != nil }
    public var triangleCount: Int { edit.triangles.count }

    /// The sculpt as it is now, packed.
    public var mesh: SculptMesh { edit.mesh }

    /// Whether so much of it is gone that it is worth opening afresh.
    public var isMostlyGone: Bool {
        edit.triangles.count > 20_000 && edit.deadTriangle.lazy.filter { $0 }.count * 2 > edit.triangles.count
    }

    // MARK: Finding the surface

    /// The nearest place `ray` meets the surface from outside.
    public func hit(_ ray: ModelerRay) -> SculptHit? {
        guard let first = SculptRayCast.first(ray, triangles: edit.triangles, positions: edit.positions, dead: edit.deadTriangle)
        else { return nil }
        let tri = edit.triangles[first.triangle]
        return SculptRayCast.hit(ray, first.t, edit.normal(at: Int(tri.x)) + edit.normal(at: Int(tri.y)) + edit.normal(at: Int(tri.z)))
    }

    // MARK: A stroke

    /// Puts the brush down at `at`, a point on the surface. The stroke's own
    /// path and pressure are not read: they come from `move`.
    public func begin(_ stroke: SculptStroke, at: Vec3, pressure: Double = 1) throws {
        guard stroke.radius > 0, stroke.radius.isFinite else { throw SculptError("a brush's radius is above 0") }
        var stroke = stroke
        stroke.path = [at]
        // Two strokes of skin side by side are never the same scales.
        if stroke.shape.seed == nil {
            let p = Self.float(at) * 1_000
            stroke.shape.seed = Int(SculptNoise.mix(p.x.bitPattern ^ SculptNoise.mix(p.y.bitPattern ^ SculptNoise.mix(p.z.bitPattern))))
        }
        let target = Float(stroke.target(detail: detail))
        guard target > 0, target.isFinite else { throw SculptError("detail is above 0") }
        edit.ceiling = max(Float(detail), target) * 1.5
        edit.startStroke()
        let start = Self.float(at)
        var brush = SculptBrushRun(stroke: stroke, target: target)
        brush.setFrames(edit, at: start, reach: max(Float(stroke.radius), target * 3))
        guard !brush.frames.isEmpty else { throw SculptError("the brush is off the sculpt") }
        if stroke.brush.carries { brush.pickUp(edit) }
        began = edit.positions.count
        run = brush
        (last, pointer) = (start, start)
        self.pressure = Float(max(0, min(1, pressure)))
        dabs = 0
    }

    /// The pointer is at `to` now: a point on the surface, or for a brush
    /// that drags, where the surface it holds is pulled to. Lays the dabs
    /// between, and says how many. With `until` (a `DispatchTime` in
    /// nanoseconds) it stops there, part of the way: `isBehind` then, and
    /// the same move again goes on from where it got to.
    @discardableResult
    public func move(to: Vec3, pressure said: Double = 1, until: UInt64 = .max) -> Int {
        guard var brush = run else { return 0 }
        run = nil
        defer { run = brush }
        let to = Self.float(to), pen = Float(max(0, min(1, said)))
        let spacing = brush.spacing
        pointer = to
        isBehind = false
        var laid = 0
        func isLate() -> Bool { until != .max && DispatchTime.now().uptimeNanoseconds >= until }
        // A brush that drags follows the pointer all the way; one that
        // paints lays a dab each time it has gone a spacing further.
        if brush.stroke.brush.drags {
            let total = to - last
            let n = Int((sculptLength(total) / spacing).rounded(.up))
            guard n > 0 else { return 0 }
            for k in 1...n {
                if brush.stroke.brush.carries { brush.carry(&edit, by: total / Float(n)) } else { brush.pull(&edit, by: total / Float(n)) }
                laid += 1
                if k < n, isLate() {
                    isBehind = true
                    last += total * (Float(k) / Float(n))
                    dabs += laid
                    return laid
                }
            }
            last = to
        } else {
            while true {
                let left = to - last
                let far = sculptLength(left)
                guard far >= spacing else { break }
                let step = left * (spacing / far)
                pressure += (pen - pressure) * min(1, spacing / far)
                brush.dab(&edit, at: last, ahead: step, pressure: pressure, share: spacing / brush.radius)
                last += step
                laid += 1
                if far >= spacing * 2, isLate() {
                    isBehind = true
                    break
                }
            }
        }
        dabs += laid
        return laid
    }

    /// The last move ran out of time before it got there.
    public private(set) var isBehind = false

    /// The brush is lifted and set down at `to` in the same stroke: nothing
    /// is laid between.
    public func jump(to: Vec3) {
        guard isStroking else { return }
        (last, pointer) = (Self.float(to), Self.float(to))
    }

    /// Lifts the brush. False when it left no mark (a grab that never
    /// moved). Throws when the surface tore: the sculpt is then not to be
    /// kept, and is opened again from the one before.
    public func end() throws -> Bool {
        guard var brush = run else { return false }
        run = nil
        if !brush.stroke.brush.drags {
            // The last dab of a stroke, or the one whole dab of a click.
            brush.dab(&edit, at: last, ahead: dabs == 0 ? .zero : pointer - last, pressure: pressure,
                      share: dabs == 0 ? 1 : brush.spacing / brush.radius)
            dabs += 1
        }
        guard dabs > 0 else { return false }
        if brush.stroke.brush.carries { brush.remake(&edit) }
        brush.finish(&edit)
        if brush.stroke.brush.drags, !brush.stroke.brush.grows { edit.settle(newerThan: began, tip: brush.tip) }
        edit.minds = brush.stroke.brush != .mask
        defer { edit.minds = true }
        edit.mendTouched(detail: brush.target, everywhere: false)
        guard edit.isSoundWhereTouched else { throw SculptError("the stroke tore the surface; try a smaller brush or a shorter pull") }
        return true
    }

    // MARK: What to draw

    /// Everything, for a view that has drawn none of it.
    public func everything() -> SculptChange {
        edit.log?.clear()
        return change(points: Array(edit.positions.indices), triangles: Array(edit.triangles.indices))
    }

    /// What changed since this was last asked.
    public func takeChanges() -> SculptChange {
        guard let log = edit.log, !(log.points.isEmpty && log.triangles.isEmpty) else {
            return SculptChange(pointCount: edit.positions.count, triangleCount: edit.triangles.count)
        }
        edit.log?.clear()
        // A point that moved turns the normals of the points round it, and a
        // triangle that went leaves its old corners' turned too.
        var turned = log.points.filter { !edit.deadPoint[$0] }
        turned += log.triangles.lazy.flatMap { t -> [Int] in
            let tri = self.edit.triangles[t]
            return [Int(tri.x), Int(tri.y), Int(tri.z)]
        }.filter { !self.edit.deadPoint[$0] }
        let unique = Array(Set(turned)).sorted()
        return change(points: edit.withRing(unique), triangles: log.triangles)
    }

    private func change(points: [Int], triangles: [Int]) -> SculptChange {
        var out = SculptChange(pointCount: edit.positions.count, triangleCount: edit.triangles.count)
        out.points.reserveCapacity(points.count)
        for p in points where !edit.deadPoint[p] {
            let normal = edit.normal(at: p)
            out.points.append(.init(index: UInt32(p), position: edit.positions[p], normal: normal,
                                    mask: edit.mask.isEmpty ? 0 : edit.mask[p], hard: edit.isHard(p, normal)))
        }
        out.triangles.reserveCapacity(triangles.count)
        for t in triangles {
            out.triangles.append(.init(index: UInt32(t), corners: edit.deadTriangle[t] ? .zero : edit.triangles[t]))
        }
        return out
    }

    private static func float(_ v: Vec3) -> SIMD3<Float> { SIMD3(Float(v.x), Float(v.y), Float(v.z)) }
    private static func vec(_ v: SIMD3<Float>) -> Vec3 { Vec3(Double(v.x), Double(v.y), Double(v.z)) }
}

// MARK: A ray and a mesh

enum SculptRayCast {
    /// The nearest triangle `ray` meets from outside, and how far along.
    /// Every triangle is read, on every core: about half a millisecond for
    /// 500,000.
    static func first(_ ray: ModelerRay, triangles: [SIMD3<UInt32>], positions: [SIMD3<Float>],
                      dead: [Bool] = []) -> (t: Float, triangle: Int)? {
        let o = SIMD3(Float(ray.origin.x), Float(ray.origin.y), Float(ray.origin.z))
        let d = SIMD3(Float(ray.direction.x), Float(ray.direction.y), Float(ray.direction.z))
        let n = triangles.count
        guard n > 0 else { return nil }
        let chunk = max(8_192, (n + 15) / 16)
        let chunks = (n + chunk - 1) / chunk
        var best = [(t: Float, triangle: Int)](repeating: (.infinity, -1), count: chunks)
        triangles.withUnsafeBufferPointer { triangles in
            positions.withUnsafeBufferPointer { positions in
                dead.withUnsafeBufferPointer { dead in
                    best.withUnsafeMutableBufferPointer { best in
                        // Each pass writes its own slot and reads arrays
                        // nothing changes meanwhile.
                        nonisolated(unsafe) let best = best
                        nonisolated(unsafe) let triangles = triangles, positions = positions, dead = dead
                        DispatchQueue.concurrentPerform(iterations: chunks) { c in
                            var near = Float.infinity, which = -1
                            for i in (c * chunk)..<min(n, (c + 1) * chunk) where dead.isEmpty || !dead[i] {
                                let tri = triangles[i]
                                let a = positions[Int(tri.x)]
                                let e1 = positions[Int(tri.y)] - a, e2 = positions[Int(tri.z)] - a
                                let p = sculptCross(d, e2)
                                let det = sculptDot(e1, p)
                                // Facing the eye only.
                                guard det > 1e-20 else { continue }
                                let s = o - a
                                let u = sculptDot(s, p)
                                guard u >= 0, u <= det else { continue }
                                let q = sculptCross(s, e1)
                                let v = sculptDot(d, q)
                                guard v >= 0, u + v <= det else { continue }
                                let t = sculptDot(e2, q) / det
                                if t > 0, t < near { (near, which) = (t, i) }
                            }
                            best[c] = (near, which)
                        }
                    }
                }
            }
        }
        guard let first = best.min(by: { $0.t < $1.t }), first.triangle >= 0 else { return nil }
        return first
    }

    static func hit(_ ray: ModelerRay, _ t: Float, _ normal: SIMD3<Float>) -> SculptHit {
        let l = sculptLength(normal)
        let n = Vec3(Double(normal.x), Double(normal.y), Double(normal.z))
        return SculptHit(point: ray.point(at: Double(t)), normal: l > 0 ? n * (1 / Double(l)) : ray.direction * -1, distance: Double(t))
    }
}

extension SculptMesh {
    /// The nearest place `ray` meets the surface from outside.
    public func hit(_ ray: ModelerRay) -> SculptHit? {
        guard let first = SculptRayCast.first(ray, triangles: triangles, positions: positions) else { return nil }
        let t = triangles[first.triangle]
        let a = positions[Int(t.x)]
        return SculptRayCast.hit(ray, first.t, sculptCross(positions[Int(t.y)] - a, positions[Int(t.z)] - a))
    }
}

extension ModelerBody {
    /// The sculpt `ray` meets first.
    public func sculpt(along ray: ModelerRay) -> (id: Int, hit: SculptHit)? {
        (sculpts ?? [:]).compactMap { id, s in s.mesh.hit(ray).map { (id: id, hit: $0) } }
            .min { $0.hit.distance < $1.hit.distance }
    }

    /// The body with its sculpts left out: the modelling view draws each
    /// from buffers of its own.
    public var withoutSculpts: ModelerBody {
        guard sculpts != nil else { return self }
        var out = self
        out.sculpts = nil
        return out
    }
}
