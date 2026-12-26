import Foundation

// MARK: - Symmetry as the sculpt's own
//
// A sculpt says itself whether what is done on one side is done on the other,
// so it is kept with the document and turning it on for one leaves the next
// alone. Turning it on or off never moves the surface:
//
// * Off, the copies of a skeleton's balls become balls of their own.
// * On, balls that already stand across from each other are paired again, and
//   any other is left standing alone (`SculptBall.alone`), with nothing across.
//
// Making the two sides alike is a step of its own (`copied`).

extension SculptSkeleton {

    /// Whether ball `i` has a copy on the other side.
    public func hasCopy(_ i: Int) -> Bool {
        mirror && balls.indices.contains(i) && balls[i].alone != true && abs(plane.distance(balls[i].center)) > Self.middle
    }

    /// Whether what grows from ball `i` has something to grow from on the
    /// other side too: its copy, or the ball itself where it lies across the
    /// middle.
    func growsBothSides(_ i: Int) -> Bool {
        mirror && (balls[i].alone != true || abs(plane.distance(balls[i].center)) < balls[i].radius)
    }

    /// The same balls in the same places with symmetry on or off, and which
    /// of the new ones each old one is.
    func symmetric(_ on: Bool) -> (skeleton: SculptSkeleton, now: [Int]) {
        guard on != mirror else { return (self, Array(balls.indices)) }
        var out = self
        out.mirror = on
        guard on else {
            out.balls = mirroredBalls
            return (out, Array(balls.indices))
        }
        // A copy grows from the copy of its parent, so a pair whose far ball
        // has something of its own growing from it cannot be one ball again.
        var apart = Set<Int>()
        while true {
            let across = pairs(apart: apart)
            // The far ball of each pair, by its number.
            let far = Set(across.values)
            let stuck = balls.indices.filter { i in !far.contains(i) && balls[i].parent.map(far.contains) == true }
            guard stuck.isEmpty else {
                apart.formUnion(stuck.compactMap { balls[$0].parent })
                continue
            }
            var now = [Int](repeating: 0, count: balls.count), kept: [SculptBall] = []
            for (i, b) in balls.enumerated() where !far.contains(i) {
                var ball = b
                ball.parent = b.parent.map { now[$0] }
                let isMiddle = abs(plane.distance(b.center)) <= Self.middle
                ball.alone = isMiddle || across[i] != nil ? nil : true
                now[i] = kept.count
                kept.append(ball)
            }
            for (near, other) in across { now[other] = now[near] }
            out.balls = kept
            return (out, now)
        }
    }

    /// Balls that stand across the middle from each other and grow alike, the
    /// one that stays to the one that is its copy. `apart` are never one.
    private func pairs(apart: Set<Int>) -> [Int: Int] {
        var across: [Int: Int] = [:], taken = Set<Int>()
        func isMiddle(_ i: Int) -> Bool { abs(plane.distance(balls[i].center)) <= Self.middle }
        for i in balls.indices where !taken.contains(i) && !apart.contains(i) && !isMiddle(i) {
            let b = balls[i], at = plane.over(b.center), near = max(b.radius * 1e-4, Self.middle)
            for j in balls.indices where j > i && !taken.contains(j) && !apart.contains(j) {
                let o = balls[j]
                guard abs(o.radius - b.radius) < near, (o.center - at).length < near else { continue }
                // Which of the two stays: the one that grows from what does.
                let stays: Int?
                switch (b.parent, o.parent) {
                case (nil, nil): stays = i
                // Both from one ball, which has no copy of its own.
                case (let p?, let q?) where p == q: stays = taken.contains(p) ? nil : i
                case (let p?, let q?): stays = across[p] == q ? i : across[q] == p ? j : nil
                default: stays = nil
                }
                guard let stays else { continue }
                across[stays] = i + j - stays
                taken.formUnion([i, j])
                break
            }
        }
        return across
    }

    /// The balls on one side of the middle, on both: `right` says which side
    /// is kept. One that lies mostly across the middle is put on it.
    func copied(right: Bool) throws -> SculptSkeleton {
        let all = mirroredBalls, turn = right ? 1.0 : -1.0
        func side(_ i: Int) -> Double { plane.distance(all[i].center) * turn }
        func other(_ i: Int) -> Int? {
            let at = plane.over(all[i].center), near = max(all[i].radius * 1e-4, Self.middle)
            return all.indices.first { $0 != i && abs(all[$0].radius - all[i].radius) < near && (all[$0].center - at).length < near }
        }
        let twin = all.indices.map(other)
        func isMiddle(_ i: Int) -> Bool { twin[i] == nil && abs(side(i)) < all[i].radius / 2 }
        let stays = all.indices.map { isMiddle($0) || side($0) > Self.middle }
        guard stays.contains(true) else { throw SculptError("there is nothing on that side to copy") }
        /// What ball `i` grows from once the far side is gone.
        func root(_ i: Int) -> Int? {
            var at = all[i].parent
            while let p = at {
                if stays[p] { return p }
                if let t = twin[p], t != i, stays[t] { return t }
                at = all[p].parent
            }
            return nil
        }
        var left = all.indices.filter { stays[$0] }, now: [Int: Int] = [:], out: [SculptBall] = []
        let from = Dictionary(uniqueKeysWithValues: left.compactMap { i in root(i).map { (i, $0) } })
        while !left.isEmpty {
            // Every ball after the one it grows from; one going round in a
            // ring begins a trunk.
            let ready = left.filter { from[$0].map { now[$0] != nil } ?? true }
            for i in ready.isEmpty ? [left[0]] : ready {
                var ball = all[i]
                ball.center = isMiddle(i) ? plane.onto(ball.center) : ball.center
                ball.parent = from[i].flatMap { now[$0] }
                ball.alone = nil
                now[i] = out.count
                out.append(ball)
            }
            left.removeAll { now[$0] != nil }
        }
        return SculptSkeleton(balls: out, mirror: true, middle: middle).symmetric(mirror).skeleton
    }
}

/// The side that is kept when one is copied onto the other, as a view shows
/// it.
public enum SculptSideWord: String, CaseIterable, Sendable {
    case left, right

    public var title: String { self == .left ? "Copy Left to Right" : "Copy Right to Left" }

    /// Whether it is the sculpt's own right, seen by a camera whose right is
    /// `right`. Edge on, neither side is to the left: as from the front.
    public func isRight(of middle: SculptMiddle, seenWith right: Vec3) -> Bool {
        (self == .right) == (right.dot(middle.normal) > -0.05)
    }
}

extension ModelerSculpt {

    /// What is done on one side is done on the other.
    public var isSymmetric: Bool { symmetry ?? skeleton?.mirror ?? false }

    /// Its balls still say what it is: nothing has been brushed.
    var isBalls: Bool { skeleton != nil && (strokes ?? 0) == 0 }

    /// Where its two sides meet: where it was put, or for one that has not
    /// been asked, through its first ball or the middle of what it is, and on
    /// the model's own middle when it stands there.
    public var ownMiddle: SculptMiddle {
        if let middle = middle ?? skeleton?.middle { return middle }
        if isSymmetric { return .x }
        if let root = skeleton?.balls.first { return abs(root.center.x) < root.radius * 0.1 ? .x : SculptMiddle(x: root.center.x) }
        guard let (lo, hi) = mesh.bounds else { return .x }
        let c = (lo.x + hi.x) / 2
        return abs(c) < (hi.x - lo.x) / 8 ? .x : SculptMiddle(x: c)
    }

    /// The same surface with symmetry on or off.
    func symmetric(_ on: Bool) -> ModelerSculpt {
        guard on != isSymmetric else { return self }
        var out = self
        let at = ownMiddle, kept = at == .x ? nil : at
        out.middle = kept
        out.symmetry = on
        if isBalls, var balls = skeleton {
            balls.middle = kept
            out.skeleton = balls.symmetric(on).skeleton
        }
        return out
    }

    /// One side of it on both; whether symmetry is on stays as it was.
    func copied(right: Bool) throws -> ModelerSculpt {
        var out = self
        if isBalls, var balls = skeleton {
            let at = ownMiddle
            balls.middle = at == .x ? nil : at
            let made = try balls.copied(right: right)
            (out.mesh, out.detail) = try made.skinned(detail: detail)
            (out.skeleton, out.middle) = (made, balls.middle)
            return out
        }
        out.mesh = try mesh.copied(right: right, across: ownMiddle, detail: detail)
        out.strokes = (strokes ?? 0) + 1
        return out
    }
}

extension SculptMesh {

    /// The mesh with what is on one side of `middle` on both: cut along the
    /// middle, the far side thrown away and the near one put across, the two
    /// sharing every point on it.
    public func copied(right: Bool, across middle: SculptMiddle, detail: Double) throws -> SculptMesh {
        guard hidden == nil else { throw SculptError("part of the sculpt is hidden and would be changed unseen; show it all first") }
        // A middle that runs exactly along an edge can leave the sides joined
        // at more than a line: moved by a hundredth of a triangle it does not.
        for k in 0..<5 {
            let near = SculptMiddle(normal: middle.normal, offset: middle.offset + Double((k + 1) / 2) * (k % 2 == 0 ? -1 : 1) * detail * 0.013)
            let made = try copied(right: right, across: middle, cut: near)
            if made.quality.closed { return made }
        }
        throw SculptError("the two sides could not be joined there; smooth the middle a little")
    }

    private func copied(right: Bool, across middle: SculptMiddle, cut: SculptMiddle) throws -> SculptMesh {
        let turn = right ? 1.0 : -1.0
        var edit = SculptEditMesh(self)
        edit.minds = false
        // Above 0 stays.
        var off = positions.map { cut.distance(Self.vec($0)) * turn }
        guard off.contains(where: { $0 > 0 }) else { throw SculptError("there is nothing on that side to copy") }
        func crosses(_ a: Int, _ b: Int) -> Bool { (off[a] > 0 && off[b] < 0) || (off[a] < 0 && off[b] > 0) }
        func meeting(_ a: Int, _ b: Int) -> SIMD3<Float> {
            edit.positions[a] + (edit.positions[b] - edit.positions[a]) * Float(off[a] / (off[a] - off[b]))
        }
        // A point nearer the middle than a quarter of an edge across it slides
        // there along that edge, so no thin triangles are left beside it.
        var slides: [(share: Double, point: Int, to: Int)] = []
        for p in positions.indices where off[p] != 0 {
            var best = 0.25, to = -1
            for q in edit.neighbours(p) where crosses(p, q) {
                let share = abs(off[p]) / (abs(off[p]) + abs(off[q]))
                if share < best { (best, to) = (share, q) }
            }
            if to >= 0 { slides.append((best, p, to)) }
        }
        slides.sort { ($0.share, $0.point) < ($1.share, $1.point) }
        for s in slides where crosses(s.point, s.to) {
            edit.positions[s.point] = meeting(s.point, s.to)
            off[s.point] = 0
        }
        var crossing: [(Int, Int)] = []
        for t in triangles {
            for (a, b) in [(Int(t.x), Int(t.y)), (Int(t.y), Int(t.z)), (Int(t.z), Int(t.x))] where a < b && crosses(a, b) { crossing.append((a, b)) }
        }
        for (a, b) in crossing where edit.split(a, b, at: meeting(a, b)) != nil { off.append(0) }

        var out = SculptMesh()
        var near = [Int32](repeating: -1, count: off.count), far = near, from: [Int] = []
        func place(_ p: Int) {
            guard near[p] < 0 else { return }
            let at = Self.vec(edit.positions[p]), isOn = off[p] == 0
            near[p] = Int32(out.positions.count)
            out.positions.append(isOn ? Self.float(middle.onto(at)) : edit.positions[p])
            from.append(p)
            guard !isOn else {
                far[p] = near[p]
                return
            }
            far[p] = Int32(out.positions.count)
            out.positions.append(Self.float(middle.over(at)))
            from.append(p)
        }
        for t in edit.triangles {
            let c = [Int(t.x), Int(t.y), Int(t.z)]
            guard c.contains(where: { off[$0] > 0 }) else { continue }
            c.forEach(place)
            out.triangles.append(SIMD3(UInt32(near[c[0]]), UInt32(near[c[1]]), UInt32(near[c[2]])))
            out.triangles.append(SIMD3(UInt32(far[c[0]]), UInt32(far[c[2]]), UInt32(far[c[1]])))
        }
        guard !out.triangles.isEmpty else { throw SculptError("there is nothing on that side to copy") }
        if !edit.mask.isEmpty { out.mask = from.map { edit.mask[$0] } }
        if !edit.skinned.isEmpty { out.grown = from.map { edit.skinned[$0] } }
        if !edit.region.isEmpty { out.region = from.map { edit.region[$0] } }
        return out
    }
}
