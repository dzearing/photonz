import CoreGraphics

/// Stretch's handles as the view shows them and the pointer finds them.
extension SculptStretch {

    /// The handles a view shows: not one of a side seen nearly end on, which
    /// could only be guessed at, nor one `covered` by the clay.
    public func shown(_ camera: ModelerCamera, covered: (Vec3) -> Bool = { _ in false }) -> [Handle] {
        Handle.all.filter { h in
            if case .side(let axis, _) = h, abs(Self.axis(axis).dot(camera.forward)) > 0.94 { return false }
            return !covered(place(h))
        }
    }

    /// The handle nearest `at` on a screen `size`, if one is near enough.
    public func handle(at p: CGPoint, camera: ModelerCamera, in size: CGSize, of shown: [Handle]? = nil) -> Handle? {
        (shown ?? self.shown(camera)).compactMap { h -> (Handle, Double)? in
            guard let q = camera.project(place(h), in: size) else { return nil }
            let far = hypot(Double(q.x - p.x), Double(q.y - p.y))
            return far <= Self.reach ? (h, far) : nil
        }.min { $0.1 < $1.1 }?.0
    }

    /// The box and the handles as they are drawn, `lit` the one under the
    /// pointer or in hand.
    public func marks(_ shown: [Handle], after factors: Vec3 = Vec3(1, 1, 1), about: Vec3 = .zero, lit: Handle? = nil) -> [ModelerMark] {
        func corner(_ k: Int) -> Vec3 { place(.corner(k), after: factors, about: about) }
        let edges = (0..<8).flatMap { k in [1, 2, 4].filter { k & $0 == 0 }.map { (k, k | $0) } }
        return edges.map { .line([corner($0), corner($1)], .accent, opacity: 0.55, width: 1.25, round: true) } + shown.map { h in
            let at = place(h, after: factors, about: about), isLit = h == lit
            let fill = isLit ? ModelerMark.Ink.accent : .white, rim = ModelerMark.Rim(isLit ? .white : .accent, width: 2)
            if case .corner = h { return .tile(at, half: isLit ? 6 : 4.5, diamond: false, fill: fill, rim: rim) }
            return .dot(at, radius: isLit ? 8 : 6, fill: fill, opacity: 1, rim: rim)
        }
    }

    /// The scale that keeps the clay taken hold of at `hit` under the pointer
    /// along `ray`: away from the rest of it lengthens it that way, toward it
    /// shortens it. A drag has no depth, so the way of the box seen most end
    /// on is left alone, and one the drag hardly goes along is too. The far
    /// side stays where it is; with `both`, or across the middle of a sculpt
    /// that is alike on both sides, the two sides go together.
    public func scale(holding hit: Vec3, to ray: ModelerRay, camera: ModelerCamera, both: Bool = false) -> (about: Vec3, factors: Vec3) {
        let mid = (low + high) * 0.5, span = high - low
        let across = middle.map { abs($0.normal.x) > 0.99 ? $0.onto(mid) : mid } ?? mid
        let leftOut = (0..<3).max { abs(Self.pick(camera.forward, $0)) < abs(Self.pick(camera.forward, $1)) } ?? 2
        let still = (mid, Vec3(1, 1, 1))
        guard let t = ray.hit(ModelerPlane(origin: hit, normal: camera.forward)), abs(Self.pick(ray.direction, leftOut)) > 1e-3 else { return still }
        var by = ray.point(at: t) - hit
        by = by - ray.direction * (Self.pick(by, leftOut) / Self.pick(ray.direction, leftOut))
        var about = [0.0, 0, 0], more = [0.0, 0, 0]
        for a in 0..<3 {
            let isMirrored = a == 0 && middle != nil, h = Self.pick(hit, a), m = Self.pick(mid, a), wide = Self.pick(span, a), go = Self.pick(by, a)
            about[a] = isMirrored ? across.x : both ? m : h >= m ? Self.pick(low, a) : Self.pick(high, a)
            guard a != leftOut, wide > 1e-9 else { continue }
            var lever = h - about[a]
            // Held near what stays put a hair would be a long way; right at
            // the middle, either way is out.
            if abs(lever) < wide * 0.04 { lever = go < 0 ? -1e-9 : 1e-9 }
            if abs(lever) < wide * 0.25 { lever = lever < 0 ? -wide * 0.25 : wide * 0.25 }
            more[a] = go / lever
        }
        // What the drag hardly goes along is not meant.
        let most = more.map(abs).max() ?? 0
        let f = more.map { v -> Double in
            let t = min(max((abs(v) / max(most, 1e-12) - 0.2) / 0.2, 0), 1)
            return min(max(1 + v * t * t * (3 - 2 * t), Self.least), Self.most)
        }
        return (Vec3(about[0], about[1], about[2]), Vec3(f[0], f[1], f[2]))
    }
}
