import Foundation

// MARK: - A round running out at a corner whose next edge is sharp
//
// Where two softened edges meet and the third edge there is sharp, each is cut
// straight along its own edge and what is left is what neither took. The two
// share a face; how deep a place on either is below that face says where they
// cross, so they end on one curve. The one that goes less deep ends there. The
// other carries on past it to the flat face the first ends on, and leaves its
// own curve in it: the top of a box follows a big rounded corner, or a
// bevelled one, past the end of a small round along the rim.

extension ModelerBody {

    /// One end of a softened edge: its points from its left face to its right,
    /// and where across the round each is.
    struct SoftEnd {
        var points: [Vec3]
        var across: [Double]
        /// The part of it drawn as its own curve, and that curve's middle.
        var curve: [Vec3]
        var middle: Vec3?
    }

    /// The corner built that way.
    struct SoftRunOut {
        /// The one that ends on the curve they share, and the one that runs on.
        var short: Int
        var long: Int
        var shortEnd: SoftEnd
        var longEnd: SoftEnd
        /// The flat face the longer one ends on, and the curve it leaves there
        /// from the short one's end to the sharp edge.
        var face: Int
        var rim: [Vec3]
        var isCurved: Bool
        /// Where the longer one meets the sharp edge.
        var tip: Vec3
    }

    /// Two softened edges at `v` running out where the third is sharp, `meet`
    /// where they meet on the face they share and `ends` where each meets its
    /// other face's own edge; nil for a corner this does not follow.
    func softRunOut(_ a: SoftEdge, _ b: SoftEdge, at v: Int, corners: [Int: Vec3], tolerance tol: Double) -> SoftRunOut? {
        guard let shared = [a.left, a.right].first(where: { $0 == b.left || $0 == b.right }),
              case .plane(let plane)? = faces[shared]?.surface, let start = corners[shared] else { return nil }
        let pv = position(v), n = plane.normal
        let (one, two) = (SoftSection(a, from: shared, at: v, corner: pv, normal: n), SoftSection(b, from: shared, at: v, corner: pv, normal: n))
        // One cut and one filled do not cross.
        guard one.reach * two.reach > 0, abs(one.edge.d.cross(two.edge.d).dot(n)) > 1e-6 else { return nil }
        let swap = abs(two.reach) < abs(one.reach) - tol || (abs(abs(one.reach) - abs(two.reach)) <= tol && two.edge.id < one.edge.id)
        let (s, l) = swap ? (two, one) : (one, two)
        guard case .plane(let flat)? = faces[s.far]?.surface, abs(l.edge.d.dot(flat.normal)) > 1e-6, let last = corners[l.far] else { return nil }

        /// Where the two are the same depth: `t` across the short one.
        func crossing(_ t: Double, _ u: Double) -> Vec3 {
            let p = s.point(t), q = l.point(u)
            return p + s.edge.d * ((q - p).cross(l.edge.d).dot(n) / s.edge.d.cross(l.edge.d).dot(n))
        }
        // Every place the short one is cut at, and those the long one has
        // where they are not beside one already: always, where it is flat
        // steps, and nearly always where the short one is, which has no places
        // of its own between its turns to draw the long one's curve with.
        var places = s.stops.map { t in (t: t, u: l.across(depth: s.depth(t))) }
        for u in l.stops where u > 0 && abs(l.depth(u)) < abs(s.reach) - tol {
            let t = s.across(depth: l.depth(u))
            guard let next = places.firstIndex(where: { $0.t > t }), next > 0 else { continue }
            let near = min(t - places[next - 1].t, places[next].t - t)
            guard near > (l.isStepped ? 1e-7 : s.isStepped ? 1e-6 : 0.25 / Double(max(1, s.stops.count - 1))) else { continue }
            places.insert((t, u), at: next)
        }
        var shared3 = places.map { crossing($0.t, $0.u) }
        guard let turn = places.last?.u, shared3.count >= 2 else { return nil }
        shared3[0] = start
        // Past the short one: on the flat face, to the sharp edge.
        func onFlat(_ u: Double) -> Vec3 {
            let p = l.point(u)
            return p + l.edge.d * ((pv - p).dot(flat.normal) / l.edge.d.dot(flat.normal))
        }
        var rest: [(u: Double, p: Vec3)] = []
        if let end = shared3.last, (end - last).length > tol {
            rest = [(turn, end)]
            let step = l.isStepped ? 1e-7 : 0.25 / Double(max(1, l.stops.count - 1))
            for u in l.stops where u > turn + step && u < 1 - step { rest.append((u, onFlat(u))) }
            rest.append((1, last))
        } else {
            shared3[shared3.count - 1] = last
            places[places.count - 1].u = 1
        }
        let rim = rest.map(\.p)
        func end(_ g: SoftSection, _ points: [Vec3], _ across: [Double], curve: [Vec3], middle: Vec3?) -> SoftEnd {
            g.edge.left == shared ? SoftEnd(points: points, across: across, curve: curve, middle: middle)
                : SoftEnd(points: points.reversed(), across: across.reversed().map { 1 - $0 }, curve: curve.reversed(), middle: middle)
        }
        let isCurved = !l.isStepped
        let mid = (s.isStepped || l.isStepped) ? nil : crossing(0.5, l.across(depth: s.depth(0.5)))
        return SoftRunOut(short: s.edge.id, long: l.edge.id,
                          shortEnd: end(s, shared3, places.map(\.t), curve: shared3, middle: mid),
                          longEnd: end(l, shared3 + rim.dropFirst(), places.map(\.u) + rest.dropFirst().map(\.u),
                                       // Two that go as deep end on the one curve.
                                       curve: rim.isEmpty ? shared3 : rim,
                                       middle: rim.isEmpty ? mid : isCurved ? onFlat((turn + 1) / 2) : nil),
                          face: s.far, rim: rim, isCurved: isCurved, tip: last)
    }

    /// A softened edge's section walked from the face it shares with another,
    /// 0 there and 1 on its other face, as it is drawn: a curve, or its steps.
    struct SoftSection {
        var edge: SoftEdge
        /// Its other face.
        var far: Int
        var isStepped: Bool
        /// The depth at its other face.
        var reach: Double
        /// Where it is cut into pieces.
        var stops: [Double]
        private var corner: Vec3
        private var normal: Vec3
        private var fromLeft: Bool
        private var back: Double

        init(_ g: SoftEdge, from face: Int, at v: Int, corner: Vec3, normal: Vec3) {
            edge = g
            (self.corner, self.normal) = (corner, normal)
            fromLeft = g.left == face
            far = g.left == face ? g.right : g.left
            isStepped = g.shape == .bevel || g.isFaceted
            back = g.setback(at: v)
            stops = g.params
            reach = 0
            reach = depth(1)
        }

        func point(_ t: Double) -> Vec3 {
            let u = fromLeft ? t : 1 - t
            guard isStepped else { return edge.point(u, at: corner, back: back) }
            // On the flat step it falls on.
            let n = Double(edge.segments), k = min(max((u * n).rounded(.down), 0), n - 1), part = u * n - k
            let p = edge.point(k / n, at: corner, back: back)
            return part == 0 ? p : p + (edge.point((k + 1) / n, at: corner, back: back) - p) * part
        }

        /// How far below the shared face it is there.
        func depth(_ t: Double) -> Double { (corner - point(t)).dot(normal) }

        /// Where it is that deep: it only ever goes deeper.
        func across(depth: Double) -> Double {
            if abs(depth) >= abs(reach) { return 1 }
            var lo = 0.0, hi = 1.0
            for _ in 0..<60 {
                let mid = (lo + hi) / 2
                if abs(self.depth(mid)) < abs(depth) { lo = mid } else { hi = mid }
            }
            return (lo + hi) / 2
        }
    }

    /// Whether every line along a strip runs from its start to its end.
    static func runsForward(_ g: SoftEdge, _ x: (points: [Vec3], across: [Double]), _ y: (points: [Vec3], across: [Double]), _ tol: Double) -> Bool {
        func along(_ e: (points: [Vec3], across: [Double]), _ u: Double) -> Double {
            let k = max(1, e.across.firstIndex { $0 >= u } ?? e.across.count - 1)
            let (a, b) = (e.across[k - 1], e.across[k]), t = b > a ? min(max((u - a) / (b - a), 0), 1) : 1
            return (e.points[k - 1] * (1 - t) + e.points[k] * t).dot(g.d)
        }
        return (x.across + y.across).allSatisfy { along(y, $0) - along(x, $0) >= -tol }
    }

    /// The strip between two ends cut at different places across it, in
    /// triangles; `facing` is the way it faces at a point of the first end or
    /// (`second`) the other, on a piece from `a` to `b` across it.
    static func fillStrip(_ out: inout [ModelerSoftened.Triangle], _ owner: ModelerSoftened.Owner,
                          _ x: (points: [Vec3], across: [Double]), _ y: (points: [Vec3], across: [Double]),
                          facing: (_ second: Bool, _ index: Int, _ a: Double, _ b: Double) -> Vec3) {
        var i = 0, j = 0
        while i + 1 < x.points.count || j + 1 < y.points.count {
            let nextX = i + 1 < x.points.count ? x.across[i + 1] : .infinity
            let nextY = j + 1 < y.points.count ? y.across[j + 1] : .infinity
            let a = min(x.across[i], y.across[j]), b = min(nextX, nextY), onX = nextX <= nextY
            let to = onX ? (x.points[i + 1], facing(false, i + 1, a, b)) : (y.points[j + 1], facing(true, j + 1, a, b))
            addOriented(&out, owner, (x.points[i], facing(false, i, a, b)), (y.points[j], facing(true, j, a, b)), to)
            if onX { i += 1 } else { j += 1 }
        }
    }
}
