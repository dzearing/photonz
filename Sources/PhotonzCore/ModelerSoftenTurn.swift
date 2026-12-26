import Foundation

// MARK: - Rounds running round a corner that is itself round
//
// Where three softened edges meet and all take one size, the corner is a ball
// (`fillCorner`). Where they do not, one of two things is what a person
// expects, and both are what a ball rolled along the edges leaves:
//
// * Two of them run round the third. A small round on the rim of a box with a
//   big round up its corner follows the big one's curve at its own width, and
//   the flat face inside it keeps a curved corner. Past a bevel it follows the
//   cut, mitred where the cut turns.
// * The third runs up between two bigger ones and dies out where they meet.
//
// Each is worked out exactly, as rows of points across the corner.

extension ModelerBody {

    /// One softened corner built as rounds running round it.
    struct SoftTurn {
        /// The edge the other two run round, or that runs up between them.
        var over: Int
        /// The edges on its left and right.
        var left: Int
        var right: Int
        /// The face the other two share.
        var face: Int
        /// Whether `over` runs up between the other two.
        var diesOut: Bool
        /// Places across `over` (its left face to its right), and in each from
        /// `face` out to `over`'s own surface.
        var rows: [[Vec3]]
        /// The facings at a row's places, on the way into the row and on from
        /// it: different where a bevel turns.
        var facings: [(into: [Vec3], on: [Vec3])]
        /// The middles of the curves it ends on: `over`'s, the left's, the
        /// right's and the one on `face`.
        var middles: (over: Vec3, left: Vec3, right: Vec3, face: Vec3)
        /// Flat steps from `face` out, rather than a curve.
        var stepped: Bool
        /// Flat steps both ways: each piece faces the way it lies.
        var flat = false

        /// The edges the patch belongs to: picking it picks them.
        var edges: Set<Int> { diesOut ? [over] : [left, right] }
        /// The curve it leaves on `face`; nil when it comes to a point there.
        func rim(_ tolerance: Double) -> [Vec3]? {
            let run = rows.compactMap(\.first)
            guard let a = run.first, run.contains(where: { ($0 - a).length > tolerance }) else { return nil }
            return run
        }
    }

    /// Which edge of the three softened at a corner the others run round, or
    /// runs up between them; nil for a corner that is a plain ball, or not one
    /// this can follow.
    static func softTurnRoles(_ edges: [SoftEdge], at v: Int) -> (over: SoftEdge, left: SoftEdge, right: SoftEdge, face: Int, diesOut: Bool)? {
        // One whose radius changes along it keeps the blended corner.
        guard edges.count == 3, edges.allSatisfy({ $0.along == nil }) else { return nil }
        func roles(_ x: SoftEdge) -> (left: SoftEdge, right: SoftEdge, face: Int)? {
            let others = edges.filter { $0.id != x.id }
            guard let y = others.first(where: { $0.left == x.left || $0.right == x.left }),
                  let z = others.first(where: { $0.left == x.right || $0.right == x.right }), y.id != z.id else { return nil }
            let a = y.left == x.left ? y.right : y.left
            guard a == (z.left == x.right ? z.right : z.left), a != x.left, a != x.right else { return nil }
            // The two run on as one, so they are one kind.
            guard y.shape == z.shape, y.segments == z.segments, abs(y.weight / sin(y.theta / 2) - z.weight / sin(z.theta / 2)) < 1e-9,
                  y.matchesBend == z.matchesBend, y.isOutside == z.isOutside else { return nil }
            return (y, z, a)
        }
        func made(_ x: SoftEdge, diesOut: Bool) -> (over: SoftEdge, left: SoftEdge, right: SoftEdge, face: Int, diesOut: Bool)? {
            roles(x).map { (x, $0.left, $0.right, $0.face, diesOut) }
        }
        // One corner bending the other way from the rest is run round.
        let outside = edges.filter(\.isOutside)
        if outside.count == 1 { return made(outside[0], diesOut: false) }
        if outside.count == 2, let odd = edges.first(where: { !$0.isOutside }) { return made(odd, diesOut: false) }
        let sizes = edges.map { ($0, $0.ball(at: v)) }.sorted { $0.1 < $1.1 }
        let near = 1e-6 * sizes[2].1
        if sizes[2].1 - sizes[0].1 <= near {
            // One ball, or one that is another kind from the two it is between.
            func fullness(_ g: SoftEdge) -> Double { g.weight / sin(g.theta / 2) }
            if edges.allSatisfy({ $0.shape == edges[0].shape && abs(fullness($0) - fullness(edges[0])) < 1e-9 && $0.matchesBend == edges[0].matchesBend }) {
                return nil
            }
            return edges.lazy.compactMap { made($0, diesOut: false) }.first
        }
        if sizes[2].1 - sizes[1].1 <= near, sizes[1].1 - sizes[0].1 > near {
            guard let out = made(sizes[0].0, diesOut: true),
                  abs(out.left.theta - out.right.theta) < 1e-9 else { return nil }
            return out
        }
        return made(sizes[2].0, diesOut: false)
    }

    /// The corner `v` built that way; nil when the rounds do not fit round it.
    func softTurn(_ edges: [SoftEdge], at v: Int, tolerance tol: Double) -> SoftTurn? {
        guard let r = Self.softTurnRoles(edges, at: v), case .plane(let plane)? = faces[r.face]?.surface else { return nil }
        var turn = r.diesOut ? dyingOut(r.over, r.left, r.right, face: r.face, normal: plane.normal, at: v)
            : runningRound(r.over, r.left, r.right, face: r.face, normal: plane.normal, at: v, tol)
        // Places that come together are one place, not a hair apart.
        for k in (turn?.rows ?? []).indices.dropFirst() {
            for j in turn?.rows[k].indices ?? 0..<0 {
                if let a = turn?.rows[k - 1][j], let b = turn?.rows[k][j], (a - b).length < tol { turn?.rows[k][j] = a }
            }
        }
        return turn
    }

    /// `y` and `z` run round `x`, on the face with normal `n`.
    private func runningRound(_ x: SoftEdge, _ y: SoftEdge, _ z: SoftEdge, face: Int, normal n: Vec3, at v: Int, _ tol: Double) -> SoftTurn? {
        let pv = position(v), up = x.d.dot(n)
        guard abs(up) > 1e-6 else { return nil }
        let bend = x.shape == .bevel, stepped = y.shape == .bevel
        let sign: Double = y.isOutside ? -1 : 1
        let (from, to) = (y.size(at: v), z.size(at: v))
        /// Into the face, square to where a surface facing `m` meets it.
        func into(_ m: Vec3) -> Vec3 { ((m - n * m.dot(n)) * sign).normalized }
        /// The round's section where `x`'s surface faces `m`.
        func section(_ m: Vec3, _ size: Double) -> SoftEdge? {
            let wA = into(m), wS = ((n - m * n.dot(m)) * sign).normalized
            let theta = acos(max(-1, min(1, wA.dot(wS))))
            guard theta > 0.5 * .pi / 180, theta < .pi - 0.5 * .pi / 180 else { return nil }
            var g = y
            (g.left, g.right, g.nL, g.nR, g.wL, g.wR, g.d, g.theta) = (face, face, n, m, wA, wS, wA.cross(wS).normalized, theta)
            (g.setback, g.radius) = stepped ? (size, size * tan(theta / 2)) : (size / tan(theta / 2), size)
            g.weight = y.weight / sin(y.theta / 2) * sin(theta / 2)
            return g
        }
        /// Where `x`'s surface meets the face, `u` across it.
        func foot(_ u: Double) -> Vec3 {
            let p = x.point(u, at: pv, back: x.setback(at: v))
            return p - x.d * ((p - pv).dot(n) / up)
        }
        let across = x.params, out = y.params
        // How `x` faces on the way to each place across it and on from it.
        let last = across.count - 1
        var ways: [(Vec3, Vec3)] = across.map { let m = x.normal($0); return (m, m) }
        if bend {
            let cuts = (0..<last).map { x.normal((across[$0] + across[$0 + 1]) / 2) }
            ways = across.indices.map { ($0 == 0 ? x.nL : cuts[$0 - 1], $0 == last ? x.nR : cuts[$0]) }
            guard ways.allSatisfy({ abs($0.0.dot(n) - x.nL.dot(n)) < 1e-6 && abs($0.1.dot(n) - x.nL.dot(n)) < 1e-6 }) else { return nil }
        }
        func size(_ u: Double) -> Double { from + (to - from) * u * u * (3 - 2 * u) }
        func row(_ u: Double, _ way: (Vec3, Vec3)) -> (at: (Double) -> Vec3, before: SoftEdge, after: SoftEdge)? {
            guard let a = section(way.0, size(u)), let b = section(way.1, size(u)) else { return nil }
            let m = foot(u), mitre = (a.wL + b.wL).normalized, reach = mitre.dot(a.wL)
            guard reach > 0.05 else { return nil }
            return ({ t in
                let q = a.point(t, at: .zero)
                return bend ? m + mitre * (q.dot(a.wL) / reach) + n * q.dot(n) : m + q
            }, a, b)
        }
        var rows: [[Vec3]] = [], facings: [(into: [Vec3], on: [Vec3])] = []
        for (k, u) in across.enumerated() {
            guard let r = row(u, ways[k]) else { return nil }
            rows.append(out.map(r.at))
            func faced(_ g: SoftEdge) -> [Vec3] {
                stepped ? out.indices.dropLast().map { g.normal((out[$0] + out[$0 + 1]) / 2) } : out.map(g.normal)
            }
            facings.append((faced(r.before), bend ? faced(r.after) : faced(r.before)))
        }
        // It fits when every line along it runs forward, the innermost too.
        for (k, (a, b)) in zip(rows, rows.dropFirst()).enumerated() {
            let way = foot(across[k + 1]) - foot(across[k])
            guard way.length > tol else { return nil }
            for (p, q) in zip(a, b) where (q - p).dot(way) < -tol * way.length { return nil }
        }
        guard let end0 = row(0, ways[0]), let end1 = row(1, ways[last]) else { return nil }
        func middle(_ curve: (Double) -> Vec3, _ n: Int, cut: Bool) -> Vec3 {
            guard cut, n % 2 == 1 else { return curve(0.5) }
            return (curve(Double(n / 2) / Double(n)) + curve(Double(n / 2 + 1) / Double(n))) * 0.5
        }
        func along(_ t: Double) -> Vec3 {
            if bend, last % 2 == 1 { return (rows[last / 2][t == 0 ? 0 : out.count - 1] + rows[last / 2 + 1][t == 0 ? 0 : out.count - 1]) * 0.5 }
            if last % 2 == 0 { return rows[last / 2][t == 0 ? 0 : out.count - 1] }
            let m = x.normal(0.5)
            return row(0.5, (m, m))?.at(t) ?? foot(0.5)
        }
        return SoftTurn(over: x.id, left: y.id, right: z.id, face: face, diesOut: false, rows: rows, facings: facings,
                        middles: (along(1), middle(end0.at, y.segments, cut: stepped), middle(end1.at, y.segments, cut: stepped), along(0)),
                        stepped: stepped)
    }

    /// `x` runs up between `y` and `z`, both one size and bigger, as its ball
    /// rolls up the line they meet along until it reaches the face.
    private func dyingOut(_ x: SoftEdge, _ y: SoftEdge, _ z: SoftEdge, face: Int, normal n: Vec3, at v: Int) -> SoftTurn? {
        let pv = position(v), dy = y.start == v ? y.d : y.d * -1, dz = z.start == v ? z.d : z.d * -1
        let apart = 1 - pow(dy.dot(dz), 2)
        guard apart > 1e-6 else { return nil }
        /// A side round's place and facing, from the face (0) to the wall (1),
        /// where it runs out: in the flat cut through its two corners along
        /// `x`, which is where a ball rolled up between the two touches it.
        func contact(_ g: SoftEdge, _ along: Vec3, _ wall: Vec3) -> (_ t: Double) -> (p: Vec3, n: Vec3) {
            let own = { (t: Double) in g.left == face ? t : 1 - t }
            let back = g.setback(at: v)
            // Its corners on the face and on the wall.
            let into = g.left == face ? g.wL : g.wR
            let high = pv + into * back + along * reach(back)
            let cut = (high - wall).cross(x.d).normalized
            return { t in
                let q = g.point(own(t), at: pv, back: back)
                let lean = along.dot(cut)
                return (abs(lean) > 1e-9 ? q + along * ((wall - q).dot(cut) / lean) : q, g.normal(own(t)))
            }
        }
        /// How far along each the other's setback puts the corner on the face.
        func reach(_ back: Double) -> Double { back * (1 + dy.dot(dz)) / apart.squareRoot() }
        /// The corner on a wall: `x`'s setback one way, the side's down it.
        func wallCorner(_ g: SoftEdge) -> Vec3 {
            let (across, down) = g.left == x.left || g.right == x.left ? (x.wL, x.d) : (x.wR, x.d)
            let w = g.left == face ? g.wR : g.wL, p = pv + across * x.setback(at: v)
            return p + down * ((g.setback(at: v) - (p - pv).dot(w)) / down.dot(w))
        }
        let (atY, atZ) = (contact(y, dy, wallCorner(y)), contact(z, dz, wallCorner(z)))
        func place(_ u: Double, _ t: Double) -> (p: Vec3, n: Vec3) {
            let (a, b) = (atY(t), atZ(t)), middle = (a.p + b.p) * 0.5, bisector = (a.n + b.n).normalized
            // `x`'s own section, its corner where the two facings cross.
            let m = middle + bisector * (a.n.dot(a.p - middle) / max(a.n.dot(bisector), 1e-9))
            guard (a.p - b.p).length > 1e-9 * x.setback, (a.p - m).length > 1e-12 else { return (middle, bisector) }
            var g = x
            (g.wL, g.wR, g.nL, g.nR) = ((a.p - m).normalized, (b.p - m).normalized, a.n, b.n)
            g.d = g.wL.cross(g.wR).normalized
            g.weight = x.weight / sin(x.theta / 2) * sin(acos(max(-1, min(1, g.wL.dot(g.wR)))) / 2)
            return (g.point(u, at: m, back: (a.p - m).length), g.normal(u))
        }
        let across = x.params, out = y.params
        let bend = x.shape == .bevel, stepped = y.shape == .bevel
        let rows = across.map { u in out.map { place(u, $0).p } }
        /// The facings of one place across, or of the flat step there.
        func faced(_ u: Double) -> [Vec3] {
            stepped ? out.indices.dropLast().map { place(u, (out[$0] + out[$0 + 1]) / 2).n } : out.map { place(u, $0).n }
        }
        let facings = across.indices.map { k -> (into: [Vec3], on: [Vec3]) in
            guard bend else { let ns = faced(across[k]); return (ns, ns) }
            return (faced(k == 0 ? 0 : (across[k - 1] + across[k]) / 2), faced(k + 1 == across.count ? 1 : (across[k] + across[k + 1]) / 2))
        }
        /// Halfway along a curve cut into `n`: on its middle piece when flat.
        func middle(_ n: Int, _ cut: Bool, _ curve: (Double) -> Vec3) -> Vec3 {
            cut && n % 2 == 1 ? (curve(Double(n / 2) / Double(n)) + curve(Double(n / 2 + 1) / Double(n))) * 0.5 : curve(0.5)
        }
        return SoftTurn(over: x.id, left: y.id, right: z.id, face: face, diesOut: true, rows: rows, facings: facings,
                        middles: (middle(x.segments, bend) { place($0, 1).p }, middle(y.segments, stepped) { place(0, $0).p },
                                  middle(z.segments, stepped) { place(1, $0).p }, place(0, 0).p),
                        stepped: stepped, flat: bend && stepped)
    }

    /// The patch as triangles.
    static func fillTurn(_ out: inout [ModelerSoftened.Triangle], _ turn: SoftTurn, vertex: Int) {
        let owner = ModelerSoftened.Owner.corner(vertex: vertex, face: turn.face)
        for k in turn.rows.indices.dropLast() {
            let (a, b) = (turn.rows[k], turn.rows[k + 1]), (na, nb) = (turn.facings[k].on, turn.facings[k + 1].into)
            for j in a.indices.dropLast() {
                let next = turn.stepped ? j : j + 1
                if turn.flat {
                    var m = (b[j + 1] - a[j]).cross(a[j + 1] - b[j]).normalized
                    if m.dot(na[j] + nb[j]) < 0 { m = m * -1 }
                    addOriented(&out, owner, (a[j], m), (b[j], m), (b[j + 1], m))
                    addOriented(&out, owner, (a[j], m), (b[j + 1], m), (a[j + 1], m))
                    continue
                }
                addOriented(&out, owner, (a[j], na[j]), (b[j], nb[j]), (b[j + 1], nb[next]))
                addOriented(&out, owner, (a[j], na[j]), (b[j + 1], nb[next]), (a[j + 1], na[next]))
            }
        }
    }

    /// The rounds that run on into each other round a corner, cut into as
    /// many pieces as each other so their sections meet point for point.
    static func matchTurns(_ soft: inout [Int: SoftEdge]) {
        var at: [Int: [Int]] = [:]
        for g in soft.values { at[g.start, default: []].append(g.id); at[g.end, default: []].append(g.id) }
        for _ in 0..<soft.count {
            var changed = false
            for (v, ids) in at where ids.count == 3 {
                var edges = ids.sorted().compactMap { soft[$0] }
                // Pieces aside, are two of them one kind?
                let most = edges.filter { $0.shape == .round && !$0.isFaceted }.map(\.segments).max() ?? 0
                for i in edges.indices where edges[i].shape == .round && !edges[i].isFaceted { edges[i].segments = most }
                guard let r = softTurnRoles(edges, at: v), let y = soft[r.left.id], let z = soft[r.right.id], y.segments != z.segments else { continue }
                let n = max(y.segments, z.segments)
                soft[y.id]?.segments = n
                soft[z.id]?.segments = n
                changed = true
            }
            if !changed { return }
        }
    }
}

extension ModelerBody.SoftEdge {
    /// An outside corner, the material inside it; false for a crease.
    var isOutside: Bool { wL.dot(nR) < 0 }
    /// Its size at one of its ends: a round's radius, a bevel's cut.
    func size(at v: Int) -> Double { shape == .bevel ? setback(at: v) : ball(at: v) }
    /// The radius of the ball that touches both faces where it meets them.
    func ball(at v: Int) -> Double { setback(at: v) * tan(theta / 2) }
}
