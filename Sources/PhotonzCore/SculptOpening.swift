import Foundation

// MARK: - Openings
//
// An eye is not dug and filled. The ball is set first and the lids are laid
// over it, so the ball fills the slit into its corners and no wall shows
// round it. The line drawn is the opening's edge. Skin outside it comes to
// rest on the ball, a lid thick, and eases back into the form around; at the
// line it rolls over; inside, it passes under the ball. The same goes for
// lips on a tooth, a nail in its bed or a stone in its setting.

extension SculptMesh {
    /// The round pieces of it, as balls: the eyes set for lids to go over.
    public var balls: [SculptBall] {
        var parent = Array(0..<positions.count)
        func root(_ i: Int) -> Int {
            var i = i
            while parent[i] != i {
                parent[i] = parent[parent[i]]
                i = parent[i]
            }
            return i
        }
        for t in triangles {
            parent[root(Int(t.y))] = root(Int(t.x))
            parent[root(Int(t.z))] = root(Int(t.x))
        }
        var box: [Int: (lo: SIMD3<Float>, hi: SIMD3<Float>)] = [:]
        for i in positions.indices {
            let p = positions[i], was = box[root(i)] ?? (p, p)
            box[root(i)] = (pointwiseMin(was.lo, p), pointwiseMax(was.hi, p))
        }
        // Round is as wide every way, and as far from the middle all over.
        var round = box.compactMapValues { b -> (at: SIMD3<Float>, radius: Float)? in
            let size = b.hi - b.lo, most = size.max(), least = size.min()
            return least > 0 && least > most * 0.88 ? ((b.lo + b.hi) / 2, (size.x + size.y + size.z) / 6) : nil
        }
        for i in positions.indices {
            let r = root(i)
            if let b = round[r], abs(sculptLength(positions[i] - b.at) - b.radius) > b.radius * 0.12 { round[r] = nil }
        }
        return round.sorted { $0.key < $1.key }.map {
            SculptBall(center: Vec3(Double($0.value.at.x), Double($0.value.at.y), Double($0.value.at.z)), radius: Double($0.value.radius))
        }
    }
}

extension ModelerBody {
    /// The ball `ray` goes to or close by, in any sculpt but `id`; the
    /// nearer side's where it passes two.
    public func ball(near ray: ModelerRay, besides id: Int?) -> SculptBall? {
        let way = ray.direction.normalized
        let all = (sculpts ?? [:]).sorted { $0.key < $1.key }.filter { $0.key != id }.flatMap { $0.value.mesh.balls }
            .map { ball -> (ball: SculptBall, off: Double, deep: Double) in
                let d = ball.center - ray.origin, deep = d.dot(way)
                return (ball, (d - way * deep).length / ball.radius, deep)
            }
            .filter { $0.off < 2.5 && $0.deep > 0 }
        guard let first = all.map(\.deep).min() else { return nil }
        return all.filter { $0.deep < first + $0.ball.radius * 2 }.min { $0.off < $1.off }?.ball
    }
}

struct SculptOpening {
    let center: SIMD3<Float>, radius: Float, lid: Float
    /// How far out from the edge the skin is drawn to the ball.
    let reach: Float
    /// The opening's edge on the lid, all the way round.
    private let edge: [SIMD3<Float>]
    /// The same laid flat, looking in at the ball.
    private let flat: [SIMD2<Float>]
    private let axis: SIMD3<Float>, u: SIMD3<Float>, v: SIMD3<Float>

    /// Nil where the line drawn is not round the ball at all.
    init?(line: [SIMD3<Float>], center: SIMD3<Float>, radius: Float, lid: Float, reach: Float, through: SIMD3<Float>?) {
        let out = radius + lid
        let edge: [SIMD3<Float>] = line.compactMap { p in
            let d = p - center
            if let way = through {
                // Where it is seen on the lid, and at its outline when past it.
                let back = -way / max(sculptLength(way), 1e-9), side = d - back * sculptDot(d, back), off = sculptLength(side)
                let on = min(off, out * 0.94), high = (out * out - on * on).squareRoot()
                return center + (off > 0 ? side * (on / off) : side) + back * high
            }
            let far = sculptLength(d)
            return far > radius * 0.05 ? center + d * (out / far) : nil
        }
        guard edge.count > 2 else { return nil }
        let middle = edge.reduce(SIMD3<Float>.zero, +) / Float(edge.count) - center, far = sculptLength(middle)
        guard far > out * 0.05 else { return nil }
        let axis = middle / far
        var u = sculptCross(abs(axis.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0), axis)
        u /= max(sculptLength(u), 1e-9)
        let v = sculptCross(axis, u)
        (self.center, self.radius, self.lid, self.reach, self.edge) = (center, radius, lid, reach, edge)
        (self.axis, self.u, self.v) = (axis, u, v)
        flat = edge.map { p in
            let d = p - center, h = max(sculptDot(d, axis), out * 0.05)
            return SIMD2(sculptDot(d, u) / h, sculptDot(d, v) / h)
        }
    }

    /// The opening a stroke draws, or its mirror.
    init?(_ stroke: SculptStroke, _ ball: SculptBall, edge: [SIMD3<Float>], sign: SIMD3<Float>) {
        func vector(_ v: Vec3) -> SIMD3<Float> { SIMD3(Float(v.x), Float(v.y), Float(v.z)) * sign }
        self.init(line: edge.map { $0 * sign }, center: vector(ball.center), radius: Float(ball.radius), lid: Float(stroke.shape.size ?? ball.radius * Self.lid),
                  reach: Float(stroke.radius), through: stroke.through.map(vector))
    }

    /// How thick a lid is when nobody says, a share of the ball's radius.
    static let lid = 0.12

    /// How far the way `d` leaves the ball from the opening's edge, along
    /// the lid; below 0 inside the opening.
    func off(_ d: SIMD3<Float>) -> Float {
        let q = center + d * (radius + lid)
        var least = Float.infinity, isIn = false
        let h = sculptDot(d, axis), at = SIMD2(sculptDot(d, u), sculptDot(d, v)) / max(h, 1e-6)
        for i in edge.indices {
            let j = i + 1 < edge.count ? i + 1 : 0
            let a = edge[i], e = edge[j] - a, l = sculptDot(e, e), t = l > 0 ? max(0, min(1, sculptDot(q - a, e) / l)) : 0
            let gap = q - a - e * t
            least = min(least, sculptDot(gap, gap))
            let b = flat[i], c = flat[j]
            if (b.y > at.y) != (c.y > at.y), at.x < (c.x - b.x) * (at.y - b.y) / (c.y - b.y) + b.x { isIn.toggle() }
        }
        return least.squareRoot() * (isIn && h > 0 ? -1 : 1)
    }

    /// How high the skin stands over the ball's middle, `off` from the edge.
    private func height(_ from: Float) -> Float {
        // The ball shows right up to the line drawn: the lid's roll is outside it.
        let off = from - lid * 0.37
        guard off < lid else { return radius + lid }
        if off >= 0 {
            // It rolls over toward the edge.
            let t = 1 - off / lid
            return radius + lid * (1 - 0.3 * t * t)
        }
        let t = min(1, -off / (lid * 0.9)), under = radius * 0.86
        return radius + lid * 0.7 - (radius + lid * 0.7 - under) * t * t * (3 - 2 * t)
    }

    func cut(_ edit: inout SculptEditMesh, detail: Float) {
        guard let seed = edit.nearest(to: center + axis * (radius + lid)) else { return }
        let out = radius + lid
        func way(_ p: SIMD3<Float>) -> (d: SIMD3<Float>, far: Float) {
            let d = p - center, far = sculptLength(d)
            return (far > 0 ? d / far : axis, far)
        }
        func patch(_ wide: Float) -> [Int] {
            edit.within(from: seed) { p in
                let (d, far) = way(p)
                return far > radius * 0.3 && far < out * 2.2 && sculptDot(d, axis) > -0.1 && off(d) < wide
            }
        }
        // The skin is laid on the ball, and eases back into the form.
        var points = edit.refine(patch(reach), detail: max(detail, lid * 0.5))
        let laid: [(Int, SIMD3<Float>)] = points.map { p in
            let (d, far) = way(edit.positions[p]), s = off(d), hold = min(lid * 2, reach * 0.5)
            let t = max(0, min(1, (s - hold) / max(reach - hold, 1e-6))), share = (1 - t * t * (3 - 2 * t)) * edit.give(p)
            return (p, center + d * (far + (height(s) - far) * share))
        }
        for (p, to) in laid { edit.move(p, to: to) }
        // The lid's edge turns in steeply: finer there, and set true again.
        for _ in 0..<4 {
            points = edit.refine(edit.withRing(patch(lid * 2)), detail: detail)
            let set: [(Int, SIMD3<Float>)] = points.compactMap { p in
                let (d, far) = way(edit.positions[p]), s = off(d)
                guard s < lid * 2 else { return nil }
                return (p, center + d * (far + (height(s) - far) * edit.give(p)))
            }
            for (p, to) in set { edit.move(p, to: to) }
        }
        // No skin is laid down inside, where the ball hides it.
        edit.keepSkin(patch(-lid * 0.25), firm: true)
    }
}
