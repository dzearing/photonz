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

    public init(point: Vec3, normal: Vec3, distance: Double) {
        (self.point, self.normal, self.distance) = (point, normal, distance)
    }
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
        /// The region it is in, 0 for none.
        public var region: UInt8 = 0
        /// How the surface bends there, one over metres: over 0 where it
        /// stands out, under 0 in a hollow (`SculptReader.bend`).
        public var bend: Float = 0
    }

    public struct Triangle: Sendable {
        public var index: UInt32
        public var corners: SIMD3<UInt32>
        /// Where it stands among the clumps (`SculptClumps`).
        public var place: UInt32
    }

    public var points: [Point] = []
    public var triangles: [Triangle] = []
    /// The clumps those are in, as they are now (`SculptClumps`).
    public var clumps: [(index: Int, bounds: SculptClumps.Bounds)] = []
    /// How many numbers there are now, gone ones included.
    public var pointCount = 0
    public var triangleCount = 0
    /// How many places the clumps have.
    public var placeCount = 0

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
    /// Its triangles in clumps, for a ray and for the view, and whether it
    /// has changed since they were read.
    private var clumps: SculptClumps
    private var isAhead = false
    /// The triangles a ray goes through, while a region is hidden.
    private var unseen: [Bool]?
    /// The clumps read again since the last change was handed out.
    private var touched: [Int] = []
    /// Every point's normal as last handed out: how a point bends is read off
    /// those of the points round it, most of which no change has reached.
    private var facing: [SIMD3<Float>] = []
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
        clumps = SculptClumps(mesh)
        edit.log = SculptChangeLog()
        if edit.hidesSome { unseen = edit.unseen }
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
        follow()
        guard let first = clumps.first(ray, triangles: edit.triangles, positions: edit.positions, dead: unseen ?? edit.deadTriangle)
        else { return nil }
        let tri = edit.triangles[first.triangle]
        return SculptRayCast.hit(ray, first.t, edit.normal(at: Int(tri.x)) + edit.normal(at: Int(tri.y)) + edit.normal(at: Int(tri.z)))
    }

    /// How far it is through the clay from `p` on the surface, going `way`.
    func room(from p: Vec3, along way: Vec3) -> Double? {
        follow()
        return SculptRayCast.exit(ModelerRay(origin: p, direction: way), triangles: edit.triangles, positions: edit.positions, dead: edit.deadTriangle)
    }

    /// Tells the clumps what the brush did since they last heard: before the
    /// log is cleared, and before a ray is cast.
    private func follow() {
        follow(edit)
    }

    private func follow(_ edit: SculptEditMesh) {
        guard isAhead, let log = edit.log else { return }
        isAhead = false
        if var now = unseen {
            unseen = nil
            now += repeatElement(true, count: edit.triangles.count - now.count)
            for t in log.triangles { now[t] = edit.deadTriangle[t] || edit.isOut(t) }
            unseen = now
        }
        touched += clumps.follow(edit, log, edit.scratch.near)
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
        if stroke.brush == .region, !stroke.invert {
            // On a region already there it goes on with that one.
            let here = edit.region.isEmpty ? 0 : Int(edit.region[brush.frames[0].seed])
            guard let next = here > 0 ? here : edit.nextRegion else { throw SculptError("a sculpt takes 255 regions") }
            brush.stroke.shape.region = next
        }
        if stroke.brush.carries { brush.pickUp(edit) }
        brush.hide?.makeRoom(edit.positions.count)
        isAhead = true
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
    /// `shown` is given what a dab of skin did on one side of a mirror before
    /// it is laid on the other: on fine skin each side takes half a frame, and
    /// the hand sees its own first.
    @discardableResult
    public func move(to: Vec3, pressure said: Double = 1, until: UInt64 = .max, shown: ((SculptChange) -> Void)? = nil) -> Int {
        guard var brush = run else { return 0 }
        run = nil
        isAhead = true
        defer { run = brush }
        let to = Self.float(to), pen = Float(max(0, min(1, said)))
        let spacing = brush.spacing
        pointer = to
        isBehind = false
        var laid = 0
        let between = shown.map { shown in
            { (edit: inout SculptEditMesh) in
                shown(self.takeChanges(&edit))
                self.isAhead = true
            }
        }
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
                brush.dab(&edit, at: last, ahead: step, pressure: pressure, share: spacing / brush.radius, between: between)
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
        isAhead = true
        if !brush.stroke.brush.drags {
            // The last dab of a stroke, or the one whole dab of a click.
            brush.dab(&edit, at: last, ahead: dabs == 0 ? .zero : pointer - last, pressure: pressure,
                      share: dabs == 0 ? 1 : brush.spacing / brush.radius)
            dabs += 1
        }
        guard dabs > 0 else { return false }
        if brush.stroke.brush.carries { brush.remake(&edit) }
        brush.finish(&edit)
        if brush.stroke.brush.drags, !brush.stroke.brush.grows, !brush.isTrue { edit.settle(newerThan: began, tip: brush.tip) }
        edit.minds = !brush.stroke.brush.marks
        defer { edit.minds = true }
        edit.mendTouched(detail: brush.fineness, everywhere: false)
        // Mending moves a point or two; those of a grab have a place to be.
        if brush.isTrue { brush.trueUp(&edit, edit.touchedAlive) }
        guard edit.isSoundWhereTouched else { throw SculptError("the stroke tore the surface; try a smaller brush or a shorter pull") }
        return true
    }

    // MARK: What to draw

    /// Everything, for a view that has drawn none of it.
    public func everything() -> SculptChange {
        follow()
        edit.log?.clear()
        return change(edit, points: Array(edit.positions.indices), triangles: Array(edit.triangles.indices))
    }

    /// What changed since this was last asked.
    public func takeChanges() -> SculptChange { takeChanges(&edit) }

    private func takeChanges(_ edit: inout SculptEditMesh) -> SculptChange {
        guard let log = edit.log, !(log.points.isEmpty && log.triangles.isEmpty) else {
            return SculptChange(pointCount: edit.positions.count, triangleCount: edit.triangles.count, placeCount: clumps.placeCount)
        }
        follow(edit)
        edit.log?.clear()
        // A point that moved turns the normals of the points round it, and a
        // triangle that went leaves its old corners' turned too.
        let isTurned = edit.scratch.seen
        isTurned.start(edit.positions.count)
        var turned: [Int] = []
        turned.reserveCapacity(log.points.count)
        for p in log.points where !edit.deadPoint[p] && isTurned.mark(p) { turned.append(p) }
        for t in log.triangles {
            let tri = edit.triangles[t]
            for c in 0..<3 where !edit.deadPoint[Int(tri[c])] && isTurned.mark(Int(tri[c])) { turned.append(Int(tri[c])) }
        }
        // Those two rings further out bend otherwise: a bend is read off the
        // points round it and off theirs.
        return change(edit, points: edit.withRing(edit.withRing(edit.withRing(turned))), triangles: log.triangles)
    }

    private func change(_ edit: SculptEditMesh, points: [Int], triangles: [Int]) -> SculptChange {
        var out = SculptChange(pointCount: edit.positions.count, triangleCount: edit.triangles.count, placeCount: clumps.placeCount)
        let points = points.filter { !edit.deadPoint[$0] }
        let mask = edit.mask, region = edit.region
        // Nothing was handed out before: every point's is wanted once.
        let turned = facing.isEmpty ? Array(edit.positions.indices) : points
        let now = edit.reading { r in sculptMap(turned.count) { r.normal(at: turned[$0]) } }
        facing += repeatElement(.zero, count: max(edit.positions.count - facing.count, 0))
        for (i, p) in turned.enumerated() { facing[p] = now[i] }
        out.points = facing.withUnsafeBufferPointer { facing in
            let facing = SculptFacing(each: facing)
            return edit.reading { r in
                sculptMap(points.count) { i in
                    let p = points[i], normal = facing.each[p]
                    return .init(index: UInt32(p), position: r.positions[p], normal: normal,
                                 mask: mask.isEmpty ? 0 : mask[p], hard: r.isHard(p, normal), region: region.isEmpty ? 0 : region[p],
                                 bend: r.bend(at: p, facing.each))
                }
            }
        }
        let mark = edit.scratch.near
        mark.start(clumps.bounds.count)
        out.clumps = touched.filter { mark.mark($0) }.map { ($0, clumps.bounds[$0]) }
        touched = []
        out.triangles = triangles.map { t in .init(index: UInt32(t), corners: edit.deadTriangle[t] || edit.isOut(t) ? .zero : edit.triangles[t],
                                                  place: UInt32(clumps.place(of: t))) }
        return out
    }

    private static func float(_ v: Vec3) -> SIMD3<Float> { SIMD3(Float(v.x), Float(v.y), Float(v.z)) }
    private static func vec(_ v: SIMD3<Float>) -> Vec3 { Vec3(Double(v.x), Double(v.y), Double(v.z)) }
}

// MARK: A ray and a mesh

enum SculptRayCast {
    /// A ray as the triangles are asked about it.
    struct Ray {
        let o: SIMD3<Float>
        let d: SIMD3<Float>
        /// 1 over `d`, for boxes. Never of nothing: a ray that keeps to a
        /// plane would be neither in nor out of a box that touches it.
        let over: SIMD3<Float>

        init(_ ray: ModelerRay) {
            o = SIMD3(Float(ray.origin.x), Float(ray.origin.y), Float(ray.origin.z))
            d = SIMD3(Float(ray.direction.x), Float(ray.direction.y), Float(ray.direction.z))
            let least = SIMD3<Float>(repeating: 1e-12)
            over = 1 / d.replacing(with: least, where: d .< least .& d .> -least)
        }

        /// How far along it meets the triangle, if it does and that faces it.
        @inline(__always)
        func meets(_ tri: SIMD3<UInt32>, _ positions: UnsafeBufferPointer<SIMD3<Float>>) -> Float? {
            meets(positions[Int(tri.x)], positions[Int(tri.y)], positions[Int(tri.z)])
        }

        @inline(__always)
        func meets(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) -> Float? {
            let e1 = b - a, e2 = c - a
            let p = sculptCross(d, e2)
            let det = sculptDot(e1, p)
            guard det > 1e-20 else { return nil }
            let s = o - a
            let u = sculptDot(s, p)
            guard u >= 0, u <= det else { return nil }
            let q = sculptCross(s, e1)
            let v = sculptDot(d, q)
            guard v >= 0, u + v <= det else { return nil }
            let t = sculptDot(e2, q) / det
            return t > 0 ? t : nil
        }
    }

    /// How much wider than its box a clump is read, for what a sum of
    /// `Float`s this far from the eye may be out by.
    static func slack(_ ray: Ray) -> SIMD3<Float> {
        SIMD3(repeating: max(1e-6, max(abs(ray.o.x), abs(ray.o.y), abs(ray.o.z)) * 4e-6))
    }

    /// The nearest triangle `ray` meets from outside, and how far along.
    /// Every triangle is read, on every core: about half a millisecond for
    /// 500,000. A sculpt held open asks `SculptClumps` instead.
    static func first(_ ray: ModelerRay, triangles: [SIMD3<UInt32>], positions: [SIMD3<Float>],
                      dead: [Bool] = []) -> (t: Float, triangle: Int)? {
        let cast = Ray(ray)
        let n = triangles.count
        guard n > 0 else { return nil }
        let chunk = max(8_192, (n + 15) / 16)
        let best = triangles.withUnsafeBufferPointer { triangles in
            positions.withUnsafeBufferPointer { positions in
                dead.withUnsafeBufferPointer { dead in
                    sculptMap((n + chunk - 1) / chunk, least: 1) { c -> (t: Float, triangle: Int) in
                        var near = Float.infinity, which = -1
                        for i in (c * chunk)..<min(n, (c + 1) * chunk) where dead.isEmpty || !dead[i] {
                            if let t = cast.meets(triangles[i], positions), t < near { (near, which) = (t, i) }
                        }
                        return (near, which)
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
