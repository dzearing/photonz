import Foundation

// MARK: - The sums behind surfaces made from curves
//
// A surface made from curves (`ModelerSkin`) is worked out exactly rather
// than fitted: at any place on it the point, its slopes and its curvature come
// together from one calculation (`SkinJet`), so a seam can be made tangent or
// curvature matched by solving for it instead of nudging points until it
// looks right, and so a seam can be measured.

/// A number that varies over a surface's two directions (a, b), carried with
/// its first and second slopes.
struct SkinScalar: Sendable {
    var f: Double
    var a = 0.0, b = 0.0
    var aa = 0.0, ab = 0.0, bb = 0.0

    init(_ f: Double, a: Double = 0, b: Double = 0, aa: Double = 0, ab: Double = 0, bb: Double = 0) {
        (self.f, self.a, self.b, self.aa, self.ab, self.bb) = (f, a, b, aa, ab, bb)
    }

    static func + (x: SkinScalar, y: SkinScalar) -> SkinScalar {
        SkinScalar(x.f + y.f, a: x.a + y.a, b: x.b + y.b, aa: x.aa + y.aa, ab: x.ab + y.ab, bb: x.bb + y.bb)
    }
    static func - (x: SkinScalar, y: SkinScalar) -> SkinScalar { x + y * -1 }
    static func + (x: SkinScalar, k: Double) -> SkinScalar {
        var o = x
        o.f += k
        return o
    }
    static func * (x: SkinScalar, k: Double) -> SkinScalar {
        SkinScalar(x.f * k, a: x.a * k, b: x.b * k, aa: x.aa * k, ab: x.ab * k, bb: x.bb * k)
    }
    static func * (x: SkinScalar, y: SkinScalar) -> SkinScalar {
        SkinScalar(x.f * y.f,
                   a: x.a * y.f + x.f * y.a,
                   b: x.b * y.f + x.f * y.b,
                   aa: x.aa * y.f + 2 * x.a * y.a + x.f * y.aa,
                   ab: x.ab * y.f + x.a * y.b + x.b * y.a + x.f * y.ab,
                   bb: x.bb * y.f + 2 * x.b * y.b + x.f * y.bb)
    }

    /// A function of this number, given its value and first two slopes here.
    func through(_ v: Double, _ d1: Double, _ d2: Double) -> SkinScalar {
        SkinScalar(v, a: d1 * a, b: d1 * b,
                   aa: d2 * a * a + d1 * aa, ab: d2 * a * b + d1 * ab, bb: d2 * b * b + d1 * bb)
    }

    var inverse: SkinScalar {
        let r = 1 / f
        return through(r, -r * r, 2 * r * r * r)
    }
    var root: SkinScalar {
        let r = f.squareRoot()
        return through(r, 0.5 / r, -0.25 / (r * f))
    }
    var cubed: SkinScalar { through(f * f * f, 3 * f * f, 6 * f) }
    var squared: SkinScalar { through(f * f, 2 * f, 2) }
}

/// A point of a surface with its first and second slopes in both directions.
struct SkinJet: Sendable {
    var p: Vec3
    var a = Vec3.zero, b = Vec3.zero
    var aa = Vec3.zero, ab = Vec3.zero, bb = Vec3.zero

    static let zero = SkinJet(p: .zero)

    static func + (x: SkinJet, y: SkinJet) -> SkinJet {
        SkinJet(p: x.p + y.p, a: x.a + y.a, b: x.b + y.b, aa: x.aa + y.aa, ab: x.ab + y.ab, bb: x.bb + y.bb)
    }
    static func - (x: SkinJet, y: SkinJet) -> SkinJet {
        SkinJet(p: x.p - y.p, a: x.a - y.a, b: x.b - y.b, aa: x.aa - y.aa, ab: x.ab - y.ab, bb: x.bb - y.bb)
    }
    static func * (x: SkinJet, k: SkinScalar) -> SkinJet {
        SkinJet(p: x.p * k.f,
                a: x.a * k.f + x.p * k.a,
                b: x.b * k.f + x.p * k.b,
                aa: x.aa * k.f + x.a * (2 * k.a) + x.p * k.aa,
                ab: x.ab * k.f + x.a * k.b + x.b * k.a + x.p * k.ab,
                bb: x.bb * k.f + x.b * (2 * k.b) + x.p * k.bb)
    }

    func dot(_ y: SkinJet) -> SkinScalar {
        SkinScalar(p.dot(y.p),
                   a: a.dot(y.p) + p.dot(y.a),
                   b: b.dot(y.p) + p.dot(y.b),
                   aa: aa.dot(y.p) + 2 * a.dot(y.a) + p.dot(y.aa),
                   ab: ab.dot(y.p) + a.dot(y.b) + b.dot(y.a) + p.dot(y.ab),
                   bb: bb.dot(y.p) + 2 * b.dot(y.b) + p.dot(y.bb))
    }

    func cross(_ y: SkinJet) -> SkinJet {
        SkinJet(p: p.cross(y.p),
                a: a.cross(y.p) + p.cross(y.a),
                b: b.cross(y.p) + p.cross(y.b),
                aa: aa.cross(y.p) + a.cross(y.a) * 2 + p.cross(y.aa),
                ab: ab.cross(y.p) + a.cross(y.b) + b.cross(y.a) + p.cross(y.ab),
                bb: bb.cross(y.p) + b.cross(y.b) * 2 + p.cross(y.bb))
    }

    var normalized: SkinJet { self * dot(self).root.inverse }

    /// The way the surface faces: at right angles to both its directions.
    var normal: Vec3 { a.cross(b).normalized }

    /// How much the surface bends away from its own flat, going `d` (a
    /// direction in the surface, any length), read against `n`.
    func bend(along d: Vec3, normal n: Vec3) -> Double {
        // d as so much of each of the two directions, by least squares.
        let g11 = a.dot(a), g12 = a.dot(b), g22 = b.dot(b)
        let det = g11 * g22 - g12 * g12
        guard abs(det) > 1e-30 else { return 0 }
        let r1 = d.dot(a), r2 = d.dot(b)
        let s = (r1 * g22 - r2 * g12) / det, t = (r2 * g11 - r1 * g12) / det
        return n.dot(aa * (s * s) + ab * (2 * s * t) + bb * (t * t))
    }
}

// MARK: Smooth runs through points

/// A smooth run through values at places (a cubic spline), as the slope at
/// each place: neither its slope nor its curvature jumps anywhere.
enum SkinSpline {
    enum End { case slope(Vec3), open }

    /// The slope at each place. `open` ends run on as the points nearest them
    /// do (a parabola through three, a straight line through two).
    static func slopes(_ x: [Double], _ y: [Vec3], start: End = .open, end: End = .open) -> [Vec3] {
        let n = x.count
        guard n >= 2 else { return [.zero] }
        let h = (0..<n - 1).map { x[$0 + 1] - x[$0] }
        let d = (0..<n - 1).map { (y[$0 + 1] - y[$0]) / h[$0] }
        if n == 2, case .open = start, case .open = end { return [d[0], d[0]] }
        if n == 3, case .open = start, case .open = end {
            let c = (d[1] - d[0]) / (h[0] + h[1])
            return [d[0] - c * h[0], d[0] + c * h[0], d[1] + c * h[1]]
        }
        var lower = [Double](repeating: 0, count: n), mid = lower, upper = lower
        var rhs = [Vec3](repeating: .zero, count: n)
        for i in 1..<max(1, n - 1) {
            lower[i] = h[i]
            mid[i] = 2 * (h[i - 1] + h[i])
            upper[i] = h[i - 1]
            rhs[i] = (d[i - 1] * h[i] + d[i] * h[i - 1]) * 3
        }
        switch start {
        case .slope(let s): (mid[0], upper[0], rhs[0]) = (1, 0, s)
        case .open:
            if n == 2 {
                (mid[0], upper[0], rhs[0]) = (1, 0, d[0])
            } else if n == 3 {
                // One curve shape over the first run: no jerk at the start.
                (mid[0], upper[0], rhs[0]) = (2, 1, d[0] * 3)
            } else {
                let w = h[0] + h[1]
                (mid[0], upper[0]) = (h[1], w)
                rhs[0] = (d[0] * ((h[0] + 2 * w) * h[1]) + d[1] * (h[0] * h[0])) / w
            }
        }
        switch end {
        case .slope(let s): (mid[n - 1], lower[n - 1], rhs[n - 1]) = (1, 0, s)
        case .open:
            if n == 2 {
                (mid[n - 1], lower[n - 1], rhs[n - 1]) = (1, 0, d[0])
            } else if n == 3 {
                (mid[n - 1], lower[n - 1], rhs[n - 1]) = (2, 1, d[n - 2] * 3)
            } else {
                let a = h[n - 3], b = h[n - 2], w = a + b
                (mid[n - 1], lower[n - 1]) = (a, w)
                rhs[n - 1] = (d[n - 3] * (b * b) + d[n - 2] * ((2 * w + b) * a)) / w
            }
        }
        return solve(lower, mid, upper, rhs)
    }

    /// The slopes of a closed run: `y` does not repeat its first value, and
    /// `h` is the gap after each.
    static func ringSlopes(_ h: [Double], _ y: [Vec3]) -> [Vec3] {
        let n = y.count
        guard n >= 3 else { return [Vec3](repeating: .zero, count: n) }
        let d = (0..<n).map { (y[($0 + 1) % n] - y[$0]) / h[$0] }
        var lower = [Double](repeating: 0, count: n), mid = lower, upper = lower
        var rhs = [Vec3](repeating: .zero, count: n)
        for i in 0..<n {
            let b = (i + n - 1) % n
            lower[i] = h[i]
            mid[i] = 2 * (h[b] + h[i])
            upper[i] = h[b]
            rhs[i] = (d[b] * h[i] + d[i] * h[b]) * 3
        }
        // The corners of the ring folded in (Sherman and Morrison).
        let alpha = upper[n - 1], beta = lower[0], gamma = -mid[0]
        mid[0] -= gamma
        mid[n - 1] -= alpha * beta / gamma
        let x = solve(lower, mid, upper, rhs)
        var u = [Vec3](repeating: .zero, count: n)
        u[0] = Vec3(gamma, 0, 0)
        u[n - 1] = Vec3(alpha, 0, 0)
        let z = solve(lower, mid, upper, u).map(\.x)
        let k = (x[0] + x[n - 1] * (beta / gamma)) / (1 + z[0] + beta * z[n - 1] / gamma)
        return (0..<n).map { x[$0] - k * z[$0] }
    }

    private static func solve(_ lower: [Double], _ mid: [Double], _ upper: [Double], _ rhs: [Vec3]) -> [Vec3] {
        let n = mid.count
        var c = upper, r = rhs
        c[0] = upper[0] / mid[0]
        r[0] = rhs[0] / mid[0]
        for i in 1..<n {
            let m = mid[i] - lower[i] * c[i - 1]
            c[i] = upper[i] / m
            r[i] = (rhs[i] - r[i - 1] * lower[i]) / m
        }
        for i in stride(from: n - 2, through: 0, by: -1) { r[i] = r[i] - r[i + 1] * c[i] }
        return r
    }

    /// The point, slope and bend `f` (0 to 1) along one run of length `h`.
    static func at(_ p0: Vec3, _ m0: Vec3, _ p1: Vec3, _ m1: Vec3, h: Double, _ f: Double) -> (Vec3, Vec3, Vec3) {
        let d = p1 - p0
        let a = m0 * h, b = m1 * h
        let c2 = d * 3 - a * 2 - b, c3 = a + b - d * 2
        return (p0 + (a + (c2 + c3 * f) * f) * f,
                (a + (c2 * 2 + c3 * (3 * f)) * f) / h,
                (c2 * 2 + c3 * (6 * f)) / (h * h))
    }
}

/// How much each of a row of curves says at a place between them: 1 at its
/// own, 0 at the others, smooth between.
struct SkinShares: Sendable {
    let at: [Double]
    private let slopes: [[Double]]

    init(_ at: [Double]) {
        self.at = at
        slopes = at.indices.map { i in
            SkinSpline.slopes(at, at.indices.map { Vec3($0 == i ? 1 : 0, 0, 0) }).map(\.x)
        }
    }

    func callAsFunction(_ v: SkinScalar) -> [SkinScalar] {
        var k = 0
        while k < at.count - 2, v.f > at[k + 1] { k += 1 }
        let h = at[k + 1] - at[k]
        let f = (v.f - at[k]) / h
        return at.indices.map { i in
            let r = SkinSpline.at(Vec3(i == k ? 1 : 0, 0, 0), Vec3(slopes[i][k], 0, 0),
                                  Vec3(i == k + 1 ? 1 : 0, 0, 0), Vec3(slopes[i][k + 1], 0, 0), h: h, f)
            return v.through(r.0.x, r.1.x, r.2.x)
        }
    }
}

/// One set of places read as another, both rising: how far along one curve
/// matches how far along the surface.
struct SkinMatch: Sendable, Hashable {
    var from: [Double]
    var to: [Double]
    /// Joins meet at corners, so each stretch runs evenly on its own.
    var even: Bool
    private var slopes: [Double] = []

    init?(_ from: [Double], _ to: [Double], even: Bool = false) {
        guard from.count == to.count, from.count >= 2,
              zip(from, from.dropFirst()).allSatisfy({ $1 - $0 > 1e-9 }),
              zip(to, to.dropFirst()).allSatisfy({ $1 - $0 > 1e-9 }) else { return nil }
        self.from = from
        self.to = to
        self.even = even
        guard !even, from.count > 2 else {
            self.even = true
            return
        }
        slopes = SkinSpline.slopes(from, to.map { Vec3($0, 0, 0) }).map(\.x)
        // A smooth match that would run backwards is eased until it does not.
        for i in from.indices {
            var limit = Double.infinity
            if i > 0 { limit = min(limit, 3 * (to[i] - to[i - 1]) / (from[i] - from[i - 1])) }
            if i < from.count - 1 { limit = min(limit, 3 * (to[i + 1] - to[i]) / (from[i + 1] - from[i])) }
            slopes[i] = min(max(slopes[i], 0), limit)
        }
    }

    func callAsFunction(_ u: SkinScalar) -> SkinScalar {
        var k = 0
        while k < from.count - 2, u.f > from[k + 1] { k += 1 }
        let h = from[k + 1] - from[k], f = (u.f - from[k]) / h
        if even {
            let s = (to[k + 1] - to[k]) / h
            return u.through(to[k] + s * (u.f - from[k]), s, 0)
        }
        let r = SkinSpline.at(Vec3(to[k], 0, 0), Vec3(slopes[k], 0, 0), Vec3(to[k + 1], 0, 0), Vec3(slopes[k + 1], 0, 0), h: h, f)
        return u.through(r.0.x, r.1.x, r.2.x)
    }

    func callAsFunction(_ u: Double) -> Double { self(SkinScalar(u)).f }

    /// The place this match reads as `t`.
    func inverse(_ t: Double) -> Double {
        var lo = from[0], hi = from[from.count - 1]
        if t <= to[0] { return lo }
        if t >= to[to.count - 1] { return hi }
        for _ in 0..<52 {
            let m = (lo + hi) / 2
            if self(m) < t { lo = m } else { hi = m }
        }
        return (lo + hi) / 2
    }
}
