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

    /// The side a drag begun on the clay at `hit` and going `by` on the screen
    /// takes: the way of the box that lies most along the drag, on the side
    /// the clay was taken hold of.
    public func handle(from hit: Vec3, dragged by: CGVector, camera: ModelerCamera, in size: CGSize) -> Handle? {
        guard let from = camera.project(hit, in: size) else { return nil }
        let far = hypot(Double(by.dx), Double(by.dy)), step = max((high - low).length * 0.05, 1e-6)
        guard far > 0 else { return nil }
        var best: (axis: Int, along: Double)?
        for a in 0..<3 {
            guard let to = camera.project(hit + Self.axis(a) * step, in: size) else { continue }
            let x = Double(to.x - from.x), y = Double(to.y - from.y), l = hypot(x, y)
            // Seen nearly end on, a way cannot be meant.
            guard l > 1e-6, l > step / max(camera.metresPerPoint(at: hit, height: Double(size.height)), 1e-12) * 0.25 else { continue }
            let along = abs(x * Double(by.dx) + y * Double(by.dy)) / (l * far)
            if along > best?.along ?? 0 { best = (a, along) }
        }
        guard let best else { return nil }
        return .side(axis: best.axis, high: Self.pick(hit, best.axis) >= Self.pick((low + high) * 0.5, best.axis))
    }
}
