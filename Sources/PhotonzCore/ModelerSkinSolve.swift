import Foundation

// MARK: - Working a surface out from its curves
//
// Every kind of surface is one function of a place on it: four-sided ones
// over a square, boundaries of three or five and more sides over a polygon,
// a closed smooth curve over a disk. Each runs exactly through its curves.
// An edge matched to a neighbour then has a term added that is nothing at
// every edge, and at its own edge turns the surface's slope (and bend) to the
// neighbour's and fades to nothing inside, so the curves are still met
// exactly and the seam is solved for.

/// One curve read along one side of a surface, 0 to 1.
struct SkinRead: Sendable {
    var curve: ModelerSkinCurve
    var t0 = 0.0, t1 = 1.0
    var match: SkinMatch?
    /// Read from its far end.
    var flip = false
    /// What is added at each end so it meets its neighbours' ends exactly.
    var ends: (Vec3, Vec3) = (.zero, .zero)

    func t(_ s: SkinScalar) -> SkinScalar {
        var x = flip ? s * -1 + 1 : s
        if let match { x = match(x) }
        return x * (t1 - t0) + t0
    }

    func callAsFunction(_ s: SkinScalar) -> SkinJet {
        var r = curve(t(s))
        if ends.0 != .zero || ends.1 != .zero {
            r = r + SkinJet(p: ends.0) * (s * -1 + 1) + SkinJet(p: ends.1) * s
        }
        return r
    }

    func point(_ s: Double) -> Vec3 { self(SkinScalar(s)).p }

    /// The place along the side where the curve reads `t`; nil when the side
    /// does not reach it.
    func s(at t: Double) -> Double? {
        for turn in curve.closed ? [0.0, 1, -1, 2] : [0.0] {
            var x = (t + turn - t0) / (t1 - t0)
            guard x > -1e-7, x < 1 + 1e-7 else { continue }
            x = min(max(x, 0), 1)
            if let match { x = match.inverse(x) }
            return flip ? 1 - x : x
        }
        return nil
    }

    var flipped: SkinRead {
        var out = self
        out.flip.toggle()
        out.ends = (ends.1, ends.0)
        return out
    }

    /// Where the side turns a corner.
    var corners: [Double] {
        curve.corners.compactMap { s(at: $0) }.filter { $0 > 1e-6 && $0 < 1 - 1e-6 }.sorted()
    }

    /// A whole closed curve, with no ends: its cuts as they fall round it,
    /// the first again a whole turn on.
    func ring(_ detail: ModelerDetail) -> [Double] {
        var out = curve.samples(detail).dropLast().compactMap { s(at: $0) }.map { $0 > 1 - 1e-9 ? 0 : $0 }
        out.sort()
        var kept: [Double] = []
        for x in out where x - (kept.last ?? -1) > 1e-9 { kept.append(x) }
        return kept + [(kept.first ?? 0) + 1]
    }

    /// Where the side is cut at `detail`, its curve's own cuts.
    func samples(_ detail: ModelerDetail) -> [Double] {
        var out = curve.samples(detail).compactMap { s(at: $0) } + [0, 1]
        out.sort()
        var kept: [Double] = []
        for x in out where x - (kept.last ?? -1) > 1e-9 { kept.append(x) }
        if let last = kept.last, last < 1, 1 - last < 1e-6 { kept[kept.count - 1] = 1 }
        return kept
    }
}

/// One side of a surface, walked anticlockwise round its domain.
struct SkinSide: Sendable {
    var read: SkinRead
    /// The drawn path or other surface's edge it lies on; nil for an edge
    /// nothing was drawn for.
    var curve: ModelerSkin.Curve?
    /// It is a single point (two curves that meet there).
    var collapsed = false
}

/// Settled once made: its trims are cut while it is being made, before
/// anything else can see it.
final class ModelerSkinSolved: @unchecked Sendable {

    enum Domain: Hashable, Sendable {
        case square
        /// A square whose left and right are the same line: a loft through
        /// closed sections.
        case tube
        case polygon(Int)
        case disk
    }

    enum Base: Sendable {
        /// Families of curves across (read along a, placed along b) and up
        /// (read along b, placed along a), with the points they cross at.
        case woven(across: [SkinRead], SkinShares?, up: [SkinRead], SkinShares?, crossings: [[Vec3]])
        case rails(SkinRead, SkinRead, up: ModelerSkinCurve, sections: [RailSection], SkinShares?, keepsHeight: Bool)
        case polygon([SkinRead])
        case disk([SkinWave])
    }

    /// A section in its rails' own measure at the place it stands.
    struct RailSection: Sendable {
        var read: SkinRead
        var origin: Vec3, across: Vec3, up: Vec3, along: Vec3
        var width: Double
    }

    /// What is added near a side so it meets its neighbour.
    struct Fix: Sendable {
        var side: Int
        var slope: ModelerSkinCurve
        var bend: ModelerSkinCurve?
        /// What the two ends cannot have: the slope and bend the curves
        /// running into the corners already have there.
        var slopeEnds: (Vec3, Vec3)
        var bendEnds: (Vec3, Vec3)
        var shared: Bool
    }

    let id: Int
    let skin: ModelerSkin
    let domain: Domain
    let base: Base
    let sides: [SkinSide]
    let fixes: [Fix]
    /// Where the surface creases, along a and along b.
    let creasesA: [Double], creasesB: [Double]
    /// Drawn curves lying inside it: a family's middle curves, with the place
    /// they lie at.
    let inner: [(curve: ModelerSkin.Curve, read: SkinRead, at: Double, isAcross: Bool)]
    /// Whether the side its directions say faces forward is its back.
    let turnedOver: Bool
    /// Roughly how big it is, corner to corner.
    let size: Double
    /// What its trims left of it, each piece an outline and its holes; nil
    /// for all of it.
    private(set) var region: [[[SkinNode]]]?
    /// The cuts its trims left, as curves.
    private(set) var trimEdges: [(curve: ModelerSkinCurve, nodes: [SkinNode])] = []

    // MARK: Reading it

    /// The place, slopes and bends at (a, b) in its domain.
    func jet(_ a: Double, _ b: Double) -> SkinJet {
        Self.jet(a, b, base: base, domain: domain, fixes: fixes)
    }

    /// The same, a hair inside where the surface comes to a point and has no
    /// slope of its own.
    func firmJet(_ a: Double, _ b: Double) -> SkinJet {
        let j = jet(a, b)
        if j.a.cross(j.b).length > 1e-7 * size * size { return j }
        let (ca, cb) = Self.centre(domain)
        return jet(a + (ca - a) * 1e-3, b + (cb - b) * 1e-3)
    }

    /// The way it faces at (a, b), its front (`turnedOver` heeded).
    func normal(_ a: Double, _ b: Double) -> Vec3 {
        let n = firmJet(a, b).normal
        return turnedOver ? n * -1 : n
    }

    static func centre(_ domain: Domain) -> (Double, Double) {
        switch domain {
        case .square, .tube: (0.5, 0.5)
        case .polygon, .disk: (0, 0)
        }
    }

    /// The place in the domain `s` along side `i`, and the way in from it
    /// that keeps `s`, long enough to raise the side's depth by one.
    static func place(_ domain: Domain, side i: Int, _ s: Double) -> (at: (Double, Double), inward: (Double, Double)) {
        switch domain {
        case .square, .tube:
            switch i {
            case 0: return ((s, 0), (0, 1))
            case 1: return ((1, s), (-1, 0))
            case 2: return ((1 - s, 1), (0, -1))
            default: return ((0, 1 - s), (1, 0))
            }
        case .disk:
            let w = 2 * Double.pi * s
            return ((cos(w), sin(w)), (-cos(w), -sin(w)))
        case .polygon(let n):
            let v0 = corner(n, i), v1 = corner(n, i + 1)
            let at = (v0.0 + (v1.0 - v0.0) * s, v0.1 + (v1.1 - v0.1) * s)
            // Along the line that keeps s: s is one depth over the sum of two.
            let here = sideCoordinates(n, i, SkinScalar(at.0, a: 1), SkinScalar(at.1, b: 1))
            let (sa, sb, ha, hb) = (here.s.a, here.s.b, here.h.a, here.h.b)
            let det = sa * hb - sb * ha
            guard abs(det) > 1e-12 else { return (at, (0, 0)) }
            return (at, (-sb / det, sa / det))
        }
    }

    static func corner(_ n: Int, _ i: Int) -> (Double, Double) {
        let w = 2 * Double.pi * Double(i % n) / Double(n)
        return (cos(w), sin(w))
    }

    /// How far (x, y) is in from side `i` of the polygon.
    static func depth(_ n: Int, _ i: Int, _ x: SkinScalar, _ y: SkinScalar) -> SkinScalar {
        let w = 2 * Double.pi * (Double((i % n + n) % n) + 0.5) / Double(n)
        return x * -cos(w) + y * -sin(w) + cos(Double.pi / Double(n))
    }

    /// Along and in from side `i`: s is 0 to 1 along it, and h rises at the
    /// rate the next side leaves it.
    static func sideCoordinates(_ n: Int, _ i: Int, _ x: SkinScalar, _ y: SkinScalar) -> (s: SkinScalar, h: SkinScalar) {
        let before = depth(n, i - 1, x, y), after = depth(n, i + 1, x, y)
        let both = before + after
        // A triangle's far corner is on both: it says nothing about where
        // along this side it is, and counts for nothing here.
        let s = abs(both.f) > 1e-9 ? before * both.inverse : SkinScalar(0.5)
        let length = 2 * sin(Double.pi / Double(n))
        return (s, depth(n, i, x, y) * (1 / (length * sin(2 * Double.pi / Double(n)))))
    }

    static func jet(_ a: Double, _ b: Double, base: Base, domain: Domain, fixes: [Fix]) -> SkinJet {
        let x = SkinScalar(a, a: 1), y = SkinScalar(b, b: 1)
        var out = baseJet(x, y, base)
        for f in fixes { out = out + fixJet(f, x, y, domain) }
        return out
    }

    static func baseJet(_ x: SkinScalar, _ y: SkinScalar, _ base: Base) -> SkinJet {
        switch base {
        case .woven(let across, let alongB, let up, let alongA, let crossings):
            var out = SkinJet.zero
            let lb = alongB?(y) ?? [], la = alongA?(x) ?? []
            for (i, c) in across.enumerated() { out = out + c(x) * lb[i] }
            for (j, c) in up.enumerated() { out = out + c(y) * la[j] }
            for (i, row) in crossings.enumerated() {
                for (j, p) in row.enumerated() { out = out - SkinJet(p: p) * (lb[i] * la[j]) }
            }
            return out
        case .rails(let first, let second, let upRun, let sections, let shares, let keepsHeight):
            let A = first(y), X = second(y) - A
            let w = X.dot(X).root
            let U = upRun(y).normalized
            let W = U.cross(X * w.inverse)
            let l = shares?(y) ?? [SkinScalar(1)]
            var out = A
            for (k, sec) in sections.enumerated() {
                let q = sec.read(x) - SkinJet(p: sec.origin)
                let part = q.dot(SkinJet(p: sec.across)) * (1 / sec.width) * l[k]
                let scale = keepsHeight ? SkinScalar(1) : w * (1 / sec.width)
                out = out + X * part + U * (q.dot(SkinJet(p: sec.up)) * scale * l[k])
                    + W * (q.dot(SkinJet(p: sec.along)) * scale * l[k])
            }
            return out
        case .polygon(let reads):
            let n = reads.count
            let d = (0..<n).map { depth(n, $0, x, y) }
            let s = (0..<n).map { sideCoordinates(n, $0, x, y).s }
            // Each corner speaks for the two sides that meet there, and for
            // nothing at any other side.
            var weights: [SkinScalar] = []
            var sum = SkinScalar(0)
            for i in 0..<n {
                var w = SkinScalar(1)
                for j in 0..<n where j != i && j != (i + n - 1) % n { w = w * d[j].squared }
                weights.append(w)
                sum = sum + w
            }
            guard sum.f > 1e-40 else { return SkinJet(p: reads[0].point(0)) }
            let share = sum.inverse
            var out = SkinJet.zero
            for i in 0..<n {
                let b = (i + n - 1) % n
                let corner = reads[i](s[i]) + reads[b](s[b]) - SkinJet(p: reads[i].point(0))
                out = out + corner * (weights[i] * share)
            }
            return out
        case .disk(let waves):
            let depth = x.squared * -1 + y.squared * -1 + 1
            var out = SkinJet.zero, k = SkinScalar(1)
            for w in waves {
                out = out + w.at(x.f, y.f) * k
                k = k * depth
            }
            return out
        }
    }

    /// Rises from 0 with slope 1 and no bend, and is level again at 0 a
    /// `reach` in.
    private static func slopeFade(_ h: SkinScalar, _ reach: Double) -> SkinScalar {
        let x = h.f / reach
        guard x < 1 else { return SkinScalar(0) }
        return h.through(reach * (x - 6 * pow(x, 3) + 8 * pow(x, 4) - 3 * pow(x, 5)),
                         1 - 18 * x * x + 32 * pow(x, 3) - 15 * pow(x, 4),
                         (-36 * x + 96 * x * x - 60 * pow(x, 3)) / reach)
    }

    /// Rises from 0 with no slope and a bend of 1, and is level again at 0 a
    /// `reach` in.
    private static func bendFade(_ h: SkinScalar, _ reach: Double) -> SkinScalar {
        let x = h.f / reach
        guard x < 1 else { return SkinScalar(0) }
        return h.through(reach * reach * 0.5 * (x * x - 3 * pow(x, 3) + 3 * pow(x, 4) - pow(x, 5)),
                         reach * 0.5 * (2 * x - 9 * x * x + 12 * pow(x, 3) - 5 * pow(x, 4)),
                         0.5 * (2 - 18 * x + 36 * x * x - 20 * pow(x, 3)))
    }

    private static func fixJet(_ f: Fix, _ x: SkinScalar, _ y: SkinScalar, _ domain: Domain) -> SkinJet {
        let s: SkinScalar, h: SkinScalar
        var reach = 1.0
        var weight: SkinScalar?
        switch domain {
        case .square, .tube:
            switch f.side {
            case 0: (s, h) = (x, y)
            case 1: (s, h) = (y, x * -1 + 1)
            case 2: (s, h) = (x * -1 + 1, y * -1 + 1)
            default: (s, h) = (y * -1 + 1, x)
            }
            // How near the sides this one runs between, against its own pair.
            let u = (s * (s * -1 + 1)).cubed, v = (h * (h * -1 + 1)).cubed
            let sum = u + v
            weight = sum.f > 1e-40 ? u * sum.inverse : SkinScalar(0.5)
        case .polygon(let n):
            (s, h) = sideCoordinates(n, f.side, x, y)
            reach = n % 2 == 0 ? 2 * cos(.pi / Double(n)) : 1 + cos(.pi / Double(n))
            reach /= 2 * sin(.pi / Double(n)) * sin(2 * .pi / Double(n))
            var own = SkinScalar(1), sum = SkinScalar(0)
            for i in 0..<n {
                var w = SkinScalar(1)
                for j in 0..<n where j != i { w = w * depth(n, j, x, y).cubed }
                if i == f.side { own = w }
                sum = sum + w
            }
            weight = sum.f > 1e-60 ? own * sum.inverse : SkinScalar(0)
        case .disk:
            return .zero
        }
        func part(_ run: ModelerSkinCurve, _ ends: (Vec3, Vec3)) -> SkinJet {
            let whole = run(s)
            guard let weight else { return whole }
            if f.shared { return whole * weight }
            // Only what the corners cannot have is held back from them.
            let held = SkinJet(p: ends.0) * (s * -1 + 1) + SkinJet(p: ends.1) * s
            guard ends.0 != .zero || ends.1 != .zero else { return whole }
            return whole - held + held * weight
        }
        var out = part(f.slope, f.slopeEnds) * slopeFade(h, reach)
        if let bend = f.bend { out = out + part(bend, f.bendEnds) * bendFade(h, reach) }
        return out
    }

    /// Cuts it by its trims; called once, as it is made.
    func trim(by paths: [Int: ModelerSweepPath]) throws {
        guard let trims = skin.trims, !trims.isEmpty else { return }
        let cut = try Self.cut(self, trims, paths: paths)
        region = cut.region
        trimEdges = cut.edges.compactMap { run in
            ModelerSkinCurve(cutAt: run.map(\.p), closed: (run[0].p - run[run.count - 1].p).length < 1e-9).map { ($0, run) }
        }
    }

    // MARK: Sides

    /// Where curve `c` at `t` lies on it, with the way in from a side.
    func place(of c: ModelerSkin.Curve, _ t: Double) -> (at: (Double, Double), inward: (Double, Double)?)? {
        for (i, side) in sides.enumerated() where side.curve == c && !side.collapsed {
            if let s = side.read.s(at: t) {
                let p = Self.place(domain, side: i, s)
                return (p.at, p.inward)
            }
        }
        if case .side(let s, let side) = c, s == id {
            if side >= ModelerSkin.trimSide {
                let k = side - ModelerSkin.trimSide
                guard trimEdges.indices.contains(k), let cuts = trimEdges[k].curve.cuts else { return nil }
                let nodes = trimEdges[k].nodes
                var i = 0
                while i < cuts.count - 2, t > cuts[i + 1] { i += 1 }
                guard i + 1 < nodes.count else { return nil }
                let f = min(max((t - cuts[i]) / max(cuts[i + 1] - cuts[i], 1e-12), 0), 1)
                return ((nodes[i].a + (nodes[i + 1].a - nodes[i].a) * f, nodes[i].b + (nodes[i + 1].b - nodes[i].b) * f), nil)
            }
            guard sides.indices.contains(side) else { return nil }
            let p = Self.place(domain, side: side, t)
            return (p.at, p.inward)
        }
        for k in inner where k.curve == c {
            if let s = k.read.s(at: t) { return (k.isAcross ? (s, k.at) : (k.at, s), nil) }
        }
        return nil
    }

    // MARK: Making it

    init(id: Int, skin: ModelerSkin, domain: Domain, base: Base, sides given: [SkinSide],
         inner: [(curve: ModelerSkin.Curve, read: SkinRead, at: Double, isAcross: Bool)] = [],
         creasesA: [Double] = [], creasesB: [Double] = [], neighbours: [Int: ModelerSkinSolved]) throws {
        self.id = id
        self.skin = skin
        self.domain = domain
        self.inner = inner
        self.creasesA = creasesA
        self.creasesB = creasesB
        var lo = Vec3(.infinity, .infinity, .infinity), hi = lo * -1
        for side in given where side.curve != nil {
            for k in 0...8 {
                let p = side.read.point(Double(k) / 8)
                lo = Vec3(min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z))
                hi = Vec3(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z))
            }
        }
        let size = (hi - lo).length
        self.size = size

        // Sides matched to neighbours.
        var fixes: [Fix] = []
        var base = base
        let wanted = (skin.seams ?? []).filter { $0.meeting != .touch }
        func sideOf(_ c: ModelerSkin.Curve) -> [Int] { given.indices.filter { given[$0].curve == c && !given[$0].collapsed } }
        let matched = Set(wanted.flatMap { sideOf($0.curve) })
        for seam in wanted {
            let on = sideOf(seam.curve)
            guard !on.isEmpty else {
                throw skinRefusal("\(seam.curve.words) is not an edge of this surface, so it cannot be matched there")
            }
            guard let other = neighbours[seam.surface] else {
                throw skinRefusal("there is no surface \(seam.surface) to match")
            }
            for i in on {
                let made = try Self.match(side: i, given[i], to: other, seam: seam, base: base, domain: domain)
                if case .disk(let waves) = base {
                    base = .disk(waves + Self.diskWaves(waves[0], slope: made.slopes, bend: seam.meeting == .curvature ? made.bends : nil))
                    continue
                }
                let beside = given.count == 4 ? [(i + 1) % 4, (i + 3) % 4] : given.indices.filter { $0 != i }
                let corners = given[i].read.corners.map { Int(($0 * Double(made.slopes.count - 1)).rounded()) }
                func ends(_ v: [Vec3]) -> (Vec3, Vec3) {
                    func small(_ p: Vec3) -> Vec3 { p.length < 1e-9 * size ? .zero : p }
                    return (small(v[0]), small(v[v.count - 1]))
                }
                fixes.append(Fix(side: i, slope: ModelerSkinCurve(through: made.slopes, corners: corners),
                                 bend: seam.meeting == .curvature ? ModelerSkinCurve(through: made.bends, corners: corners) : nil,
                                 slopeEnds: ends(made.slopes), bendEnds: ends(made.bends),
                                 shared: given.count != 4 || beside.contains { matched.contains($0) }))
            }
        }
        self.base = base
        self.fixes = fixes

        // An edge nothing was drawn for, read off the surface.
        var sides = given
        for i in given.indices where given[i].curve == nil && !given[i].collapsed && domain != .tube {
            let n = 96
            let creases = i % 2 == 0 ? creasesA : creasesB
            let s = Self.evenPlaces(n, through: i == 0 || i == 1 ? creases : creases.map { 1 - $0 }.reversed())
            let pts = s.places.map { x -> Vec3 in
                let at = Self.place(domain, side: i, x).at
                return Self.jet(at.0, at.1, base: base, domain: domain, fixes: fixes).p
            }
            var curve = ModelerSkinCurve(through: pts, corners: s.corners)
            // Read by the side's own measure, creases where they are.
            for k in curve.pieces.indices {
                let ends = [0] + s.corners + [s.places.count - 1]
                curve.pieces[k].from = s.places[ends[k]]
                curve.pieces[k].to = s.places[ends[k + 1]]
            }
            sides[i].read = SkinRead(curve: curve)
            sides[i].collapsed = curve.length < 1e-7 * max(size, 1e-9)
        }
        self.sides = sides

        // Which side is its front: out of a tube, else up, toward the front
        // viewer, right.
        var sum = Vec3.zero
        var volume = 0.0
        let middle = (lo + hi) * 0.5
        for i in 1..<8 {
            for j in 1..<8 {
                var at = (Double(i) / 8, Double(j) / 8)
                if domain == .disk || (domain != .square && domain != .tube) { at = ((at.0 - 0.5) * 0.9, (at.1 - 0.5) * 0.9) }
                let q = Self.jet(at.0, at.1, base: base, domain: domain, fixes: fixes)
                let n = q.a.cross(q.b)
                guard n.x.isFinite, n.y.isFinite, n.z.isFinite, q.p.isFiniteVector else {
                    throw skinRefusal("these curves do not describe a surface")
                }
                sum = sum + n
                volume += n.dot(q.p - middle)
            }
        }
        if domain == .tube {
            turnedOver = volume < 0
        } else {
            let k = sum.length * 0.02
            turnedOver = abs(sum.y) > k ? sum.y < 0 : abs(sum.z) > k ? sum.z < 0 : sum.x < 0
        }
    }

    /// Places evenly along a side, landing on its creases.
    static func evenPlaces(_ n: Int, through creases: [Double]) -> (places: [Double], corners: [Int]) {
        var out = [0.0]
        var corners: [Int] = []
        let ends = [0] + creases + [1]
        for (a, b) in zip(ends, ends.dropFirst()) {
            let k = max(4, Int((Double(n) * (b - a)).rounded()))
            for i in 1...k { out.append(i == k ? b : a + (b - a) * Double(i) / Double(k)) }
            if b < 1 { corners.append(out.count - 1) }
        }
        return (out, corners)
    }

    /// What has to be added to the slope in from a side, and to the bend, for
    /// the surface to meet `other` there, at places evenly along it.
    private static func match(side i: Int, _ side: SkinSide, to other: ModelerSkinSolved, seam: ModelerSkin.Seam,
                              base: Base, domain: Domain) throws -> (slopes: [Vec3], bends: [Vec3]) {
        let n = domain == .disk ? diskSamples : 256
        var slopes: [Vec3] = [], bends: [Vec3] = []
        for k in 0...n {
            let s = Double(k) / Double(n)
            let t = side.read.t(SkinScalar(s)).f
            let wrapped = side.read.curve.closed ? t - t.rounded(.down) : t
            guard let there = other.place(of: seam.curve, wrapped) else {
                throw skinRefusal("surface \(other.id) does not run along \(seam.curve.words), so there is nothing to match")
            }
            let theirs = other.firmJet(there.at.0, there.at.1)
            let normal = theirs.normal
            let here = place(domain, side: i, s)
            let mine = baseJet(SkinScalar(here.at.0, a: 1), SkinScalar(here.at.1, b: 1), base)
            let (ga, gb) = here.inward
            let slope = mine.a * ga + mine.b * gb
            let bend = mine.aa * (ga * ga) + mine.ab * (2 * ga * gb) + mine.bb * (gb * gb)
            let reach = slope.length
            // The slope this surface would have anyway, laid in the
            // neighbour's own plane there.
            var want = slope - normal * normal.dot(slope)
            if want.length > 1e-12 { want = want * (reach / want.length) }
            if let inward = there.inward {
                // Running on away from the neighbour, never folded back.
                let step = side.read(SkinScalar(s, a: 1)).a
                var away = normal.cross(step).normalized
                if away.dot(theirs.a * inward.0 + theirs.b * inward.1) > 0 { away = away * -1 }
                let on = want.dot(away)
                if on < 0.25 * reach { want = want + away * (0.25 * reach - on) }
            }
            slopes.append(want - slope)
            bends.append(normal * (theirs.bend(along: want, normal: normal) - bend.dot(normal)))
        }
        return (slopes, bends)
    }
}

// MARK: A disk

/// A smooth fill of a closed curve: waves round the edge, each dying away
/// toward the middle the way a drumhead settles.
struct SkinWave: Sendable {
    var level: Vec3
    /// Each wave's cosine and sine part, from one round up.
    var parts: [(Vec3, Vec3)]

    static let count = 48

    init(_ round: [Vec3]) {
        let n = round.count
        var level = Vec3.zero
        for p in round { level = level + p }
        self.level = level / Double(n)
        let turn = (0..<n).map { i -> (Double, Double) in
            let w = 2 * Double.pi * Double(i) / Double(n)
            return (cos(w), sin(w))
        }
        parts = (1...Self.count).map { k in
            var c = Vec3.zero, s = Vec3.zero
            for i in 0..<n {
                let t = turn[(i * k) % n]
                c = c + round[i] * t.0
                s = s + round[i] * t.1
            }
            return (c * (2 / Double(n)), s * (2 / Double(n)))
        }
    }

    func at(_ x: Double, _ y: Double) -> SkinJet {
        // z to the k, its slope k z^(k-1) and bend k(k-1) z^(k-2).
        var out = SkinJet(p: level)
        var z0 = (0.0, 0.0), z1 = (0.0, 0.0), z2 = (1.0, 0.0)   // k-2, k-1, k
        for (i, part) in parts.enumerated() {
            let k = Double(i + 1)
            (z0, z1) = (z1, z2)
            z2 = (z1.0 * x - z1.1 * y, z1.0 * y + z1.1 * x)
            let (c, s) = part
            let d = (z1.0 * k, z1.1 * k), dd = (z0.0 * k * (k - 1), z0.1 * k * (k - 1))
            out.p = out.p + c * z2.0 + s * z2.1
            out.a = out.a + c * d.0 + s * d.1
            out.b = out.b - c * d.1 + s * d.0
            out.aa = out.aa + c * dd.0 + s * dd.1
            out.ab = out.ab - c * dd.1 + s * dd.0
            out.bb = out.bb - c * dd.0 - s * dd.1
        }
        return out
    }
}

extension ModelerSkinSolved {
    static let diskSamples = 256

    /// The waves to add, times one and two depths in, so the disk leaves its
    /// edge with the slope and bend asked for. `slope` and `bend` are what is
    /// missing from the plain fill going in (one place round repeated).
    static func diskWaves(_ plain: SkinWave, slope: [Vec3], bend: [Vec3]?) -> [SkinWave] {
        let n = slope.count - 1
        // Depth is 1 - r²: in from the edge it rises at 2 and bends at -2.
        let first = SkinWave((0..<n).map { slope[$0] * 0.5 })
        guard let bend else { return [first] }
        let second = (0..<n).map { i -> Vec3 in
            let w = 2 * Double.pi * Double(i) / Double(n)
            let j = first.at(cos(w), sin(w))
            let out = j.a * cos(w) + j.b * sin(w)
            // What the first waves already bend by, going in: 2 · 2 · (the
            // waves' slope in) - 2 · the waves.
            let have = out * -4 - j.p * 2
            return (bend[i] - have) / 8
        }
        return [first, SkinWave(second)]
    }
}

extension ModelerSkin.Curve {
    var words: String {
        switch self {
        case .path(let id): "curve \(id)"
        case .side(let s, let side): "the \(ModelerSkin.sideWord(side)) edge of surface \(s)"
        }
    }
}

extension ModelerSkin {
    /// What a side is called: a loft's start is its first section.
    static let sideWords = ["start", "right", "end", "left"]
    public static func sideWord(_ i: Int) -> String {
        i >= trimSide ? "trim \(i - trimSide + 1)" : i < 4 ? sideWords[i] : "\(i + 1)"
    }
    /// Sides from here on are the cuts trimming left, in order.
    public static let trimSide = 100
}
