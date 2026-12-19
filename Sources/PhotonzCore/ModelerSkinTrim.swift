import Foundation

// MARK: - Cutting a surface with a curve
//
// The curve is cast onto the surface (square to the plane it was drawn in, or
// to the nearest place when it lies in none), and cut there in the surface's
// own flat domain by the same imprint that cuts a line into a flat face, so a
// curve across an edge (a wheel arch biting into a fender's lower edge), a
// hole, or a line from side to side all cut the same way.

extension ModelerSkinSolved {

    /// The jet at (a, b), run on straight past the surface's edge.
    private func reaching(_ a: Double, _ b: Double) -> SkinJet {
        var (x, y) = (a, b)
        switch domain {
        case .square, .tube: (x, y) = (min(max(a, 0), 1), min(max(b, 0), 1))
        case .polygon, .disk:
            let r = hypot(a, b), most = domain == .disk ? 1.0 : 1.0
            if r > most { (x, y) = (a / r * most, b / r * most) }
        }
        var j = jet(x, y)
        j.p = j.p + j.a * (a - x) + j.b * (b - y)
        return j
    }

    /// Places to start a search from.
    private var scouts: [(Double, Double, Vec3)] {
        var out: [(Double, Double, Vec3)] = []
        for i in 0...24 {
            for k in 0...24 {
                var (a, b) = (Double(i) / 24, Double(k) / 24)
                if domain == .disk || (domain != .square && domain != .tube) {
                    (a, b) = (a * 2 - 1, b * 2 - 1)
                    guard hypot(a, b) <= 1 else { continue }
                }
                out.append((a, b, jet(a, b).p))
            }
        }
        return out
    }

    /// Where `p` lies on the surface: along `d` when given, else the nearest.
    private func cast(_ p: Vec3, along d: Vec3?, from scouts: [(Double, Double, Vec3)], near last: (Double, Double)?) -> (Double, Double)? {
        let axes = d.map { v -> (Vec3, Vec3) in
            let e = v.anyPerpendicular
            return (e, v.normalized.cross(e))
        }
        func off(_ q: Vec3) -> Double {
            let w = q - p
            guard let d else { return w.length }
            let n = d.normalized, along = w.dot(n)
            return (w - n * along).length + 0.02 * abs(along)
        }
        func search(_ start: (Double, Double)) -> ((Double, Double), Double) {
            var (a, b) = start
            var miss = Double.infinity
            for _ in 0..<24 {
                let j = reaching(a, b), w = j.p - p
                let r1: Double, r2: Double, m11: Double, m12: Double, m21: Double, m22: Double
                if let (e, f) = axes {
                    (r1, r2) = (w.dot(e), w.dot(f))
                    (m11, m12, m21, m22) = (j.a.dot(e), j.b.dot(e), j.a.dot(f), j.b.dot(f))
                } else {
                    (r1, r2) = (w.dot(j.a), w.dot(j.b))
                    (m11, m12, m22) = (j.a.dot(j.a), j.a.dot(j.b), j.b.dot(j.b))
                    m21 = m12
                }
                let det = m11 * m22 - m12 * m21
                guard abs(det) > 1e-14 * size * size else { break }
                let da = -(r1 * m22 - r2 * m12) / det, db = -(r2 * m11 - r1 * m21) / det
                let step = max(abs(da), abs(db)), k = step > 0.3 ? 0.3 / step : 1
                a += da * k
                b += db * k
                miss = step
                if step < 1e-12 { break }
            }
            return ((a, b), miss)
        }
        if let last {
            let r = search(last)
            if r.1 < 1e-6, hypot(r.0.0 - last.0, r.0.1 - last.1) < 0.3 { return r.0 }
        }
        guard let best = scouts.min(by: { off($0.2) < off($1.2) }) else { return nil }
        let r = search((best.0, best.1))
        return r.1 < 1e-6 ? r.0 : nil
    }

    /// The surface's pieces after its trims, each an outline and its holes.
    static func cut(_ solved: ModelerSkinSolved, _ trims: [ModelerSkin.Trim], paths: [Int: ModelerSweepPath]) throws
        -> (region: [[[SkinNode]]], edges: [[SkinNode]]) {
        let detail = ModelerDetail.standard
        let outline = solved.outline(detail)
        let scouts = solved.scouts
        // The domain laid on a plane, in its own proportions, big enough that
        // the imprint's smallest step is far below anything seen.
        let wide = 100.0
        let plane = ModelerPlane(origin: .zero, normal: Vec3(0, 0, 1), u: Vec3(1, 0, 0))
        func lay(_ a: Double, _ b: Double) -> Vec3 { Vec3(a * wide, b * wide, 0) }
        var body = ModelerBody()
        _ = try body.draw(.polygon(outline.map { lay($0.a, $0.b) }), on: .plane(plane))

        struct Place: Hashable { var x: Int, y: Int }
        func place(_ p: Vec3) -> Place { Place(x: Int((p.x * 1e4).rounded()), y: Int((p.y * 1e4).rounded())) }
        var known: [Place: SkinNode] = [:]
        for n in outline { known[place(lay(n.a, n.b))] = n }

        var cast: [[Vec3]] = []
        for (k, trim) in trims.enumerated() {
            guard let path = paths[trim.path], let curve = ModelerSkinCurve(path) else {
                throw skinRefusal("there is no drawn curve \(trim.path) to trim with")
            }
            let t = curve.samples(detail)
            let pts = (curve.closed ? Array(t.dropLast()) : t).map(curve.point)
            var along = trim.along
            if along == nil, let flat = ModelerBody.bestPlane(curve.closed ? pts : pts + [pts[0]]),
               pts.allSatisfy({ abs(flat.distance(to: $0)) < 1e-5 * curve.length }) {
                // A shape drawn lying on the surface itself is cast the same
                // way; a straight line has no plane to be square to.
                let off = pts.map { ModelerSkinCurve.gap($0, pts[0], pts[pts.count - 1]) }.max() ?? 0
                if curve.closed || off > 1e-3 * curve.length { along = flat.normal }
            }
            if let d = along, d.length < 1e-9 { throw skinRefusal("the way to cast curve \(trim.path) has no length") }
            var laid: [Vec3] = []
            var last: (Double, Double)?
            for p in pts {
                guard let at = solved.cast(p, along: along, from: scouts, near: last) else {
                    last = nil
                    continue
                }
                last = at
                laid.append(lay(min(max(at.0, -1.5), 2.5), min(max(at.1, -1.5), 2.5)))
            }
            cast.append(curve.closed ? laid + laid.prefix(1) : laid)
            let faces = body.faces.keys.sorted()
            guard laid.count >= 2 else { throw skinRefusal("curve \(trim.path) does not land on the surface") }
            for f in faces {
                if curve.closed {
                    _ = try? body.draw(.polygon(laid), on: .face(f))
                } else {
                    _ = try? body.drawLine(laid, on: f)
                }
            }
            guard body.faces.count > faces.count else {
                throw skinRefusal(curve.closed
                    ? "curve \(trim.path) does not cut the surface: cast on to it, it misses it or takes in all of it"
                    : "curve \(trim.path) does not cut the surface in two: it has to run from one edge to another, or past them")
            }
            // Which pieces are kept.
            let ring = laid.map(plane.local)
            func inside(_ f: Int) -> (Double, Double)? {
                guard let face = body.faces[f] else { return nil }
                guard let big = body.faceTriangles(f, face, detail: .coarse).max(by: {
                    ($0.1 - $0.0).cross($0.2 - $0.0).length < ($1.1 - $1.0).cross($1.2 - $1.0).length
                }) else { return nil }
                return plane.local((big.0 + big.1 + big.2) / 3)
            }
            var keep: [Int]
            switch trim.keep {
            case .inside, .outside:
                guard curve.closed else { throw skinRefusal("curve \(trim.path) is open, so it has no inside; say a point on the side to keep") }
                keep = body.faces.keys.filter { f in
                    guard let q = inside(f) else { return false }
                    return ModelerTriangulate.contains(ring, q, strictly: false) == (trim.keep == .inside)
                }
            case .near(let p):
                guard let at = solved.cast(p, along: nil, from: scouts, near: nil) else {
                    throw skinRefusal("the point to keep is nowhere near the surface")
                }
                let q = (at.0 * wide, at.1 * wide)
                func far(_ f: Int) -> Double {
                    guard let face = body.faces[f], let loop = face.loops.first else { return .infinity }
                    let outer = body.polygon(of: loop, detail: .coarse).map(plane.local)
                    if ModelerTriangulate.contains(outer, q, strictly: false),
                       !face.loops.dropFirst().contains(where: {
                           ModelerTriangulate.contains(body.polygon(of: $0, detail: .coarse).map(plane.local), q, strictly: true)
                       }) { return 0 }
                    return outer.map { hypot($0.0 - q.0, $0.1 - q.1) }.min() ?? .infinity
                }
                keep = body.faces.keys.sorted().min { far($0) < far($1) }.map { [$0] } ?? []
            }
            keep.sort()
            guard !keep.isEmpty else { throw skinRefusal("nothing of the surface is left after cutting it with curve \(trim.path)") }
            for f in body.faces.keys where !keep.contains(f) { body.faces[f] = nil }
            body.removeUnused()
            // New corners are this trim's.
            for f in keep {
                for l in body.faces[f]?.loops ?? [] {
                    for p in body.polygon(of: l, detail: .coarse) where known[place(p)] == nil {
                        let (a, b) = (p.x / wide, p.y / wide)
                        known[place(p)] = SkinNode(a: a, b: b, p: solved.jet(a, b).p, trim: k)
                    }
                }
            }
        }
        let region = body.faces.keys.sorted().map { f in
            (body.faces[f]?.loops ?? []).map { l in
                body.polygon(of: l, detail: .coarse).map { p in
                    known[place(p)] ?? SkinNode(a: p.x / wide, b: p.y / wide, p: solved.jet(p.x / wide, p.y / wide).p)
                }
            }
        }
        let edges = trimRuns(region) { a, b, k in
            // On the curve that was cast, not along the surface's own edge
            // beside where it crossed.
            let mid = lay((a.a + b.a) / 2, (a.b + b.b) / 2), line = cast[k]
            return zip(line, line.dropFirst()).contains { ModelerSkinCurve.gap(mid, $0, $1) < 1e-4 }
        }
        return (region, edges)
    }

    /// The edges its trims left, in order: runs of places and points.
    private static func trimRuns(_ region: [[[SkinNode]]], lies: (SkinNode, SkinNode, Int) -> Bool) -> [[SkinNode]] {
        var out: [[SkinNode]] = []
        for loops in region {
            for l in loops {
                let n = l.count
                // The stretch between two places is the trim's when either
                // end was left by it.
                let cuts = (0..<n).map { i -> Int? in
                    let a = l[i], b = l[(i + 1) % n]
                    return [a.trim, b.trim].compactMap { $0 }.first { lies(a, b, $0) }
                }
                func cut(_ i: Int) -> Int? { cuts[i % n] }
                guard (0..<n).contains(where: { cut($0) != nil }) else { continue }
                guard let start = (0..<n).first(where: { cut($0) != nil && cut(($0 + n - 1) % n) != cut($0) }) else {
                    out.append(l + [l[0]])
                    continue
                }
                var run: [SkinNode] = []
                var of: Int?
                for k in 0..<n {
                    let i = (start + k) % n, c = cut(i)
                    if c != of {
                        if run.count > 1 { out.append(run) }
                        run = c == nil ? [] : [l[i]]
                        of = c
                    }
                    if c != nil { run.append(l[(i + 1) % n]) }
                }
                if run.count > 1 { out.append(run) }
            }
        }
        return out
    }

    /// Side `i` as a curve another surface can be made from: an edge, or a
    /// cut a trim left.
    func edgeCurve(_ i: Int) -> ModelerSkinCurve? {
        if i >= ModelerSkin.trimSide {
            let k = i - ModelerSkin.trimSide
            return trimEdges.indices.contains(k) ? trimEdges[k].curve : nil
        }
        guard sides.indices.contains(i), !sides[i].collapsed, !(domain == .tube && i % 2 == 1) else { return nil }
        let r = sides[i].read
        guard r.curve.closed else {
            return r.flip ? r.curve.part(r.t0, r.t1).reversed : r.curve.part(r.t0, r.t1)
        }
        return r.curve
    }
}

extension ModelerSkinCurve {
    static func gap(_ p: Vec3, _ a: Vec3, _ b: Vec3) -> Double {
        let d = b - a, l = d.dot(d)
        let t = l > 0 ? min(max((p - a).dot(d) / l, 0), 1) : 0
        return (p - a - d * t).length
    }

    /// A smooth curve through points wherever they lie, cut at them.
    init?(cutAt points: [Vec3], closed: Bool) {
        var pts: [Vec3] = []
        for p in points where (p - (pts.last ?? p + Vec3(1, 0, 0))).length > 1e-9 { pts.append(p) }
        guard pts.count >= 2 else { return nil }
        let path = ModelerSweepPath(start: pts[0], segments: pts.dropFirst().map { .line(to: $0) }, closed: closed)
        guard var c = ModelerSkinCurve(path) else { return nil }
        // Where each point lies along it, found in order.
        var at: [Double] = [0]
        var run = 0.0
        let total = zip(pts, pts.dropFirst()).reduce(0) { $0 + ($1.1 - $1.0).length }
        for k in 1..<pts.count - 1 {
            run += (pts[k] - pts[k - 1]).length
            let guess = run / total
            var lo = max(at[at.count - 1], guess - 0.03), hi = min(1, guess + 0.03)
            for _ in 0..<48 {
                let a = lo + (hi - lo) / 3, b = hi - (hi - lo) / 3
                if (c.point(a) - pts[k]).length < (c.point(b) - pts[k]).length { hi = b } else { lo = a }
            }
            at.append((lo + hi) / 2)
        }
        c.cuts = at + [1]
        self = c
    }
}
