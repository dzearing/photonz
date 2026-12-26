import Foundation
@testable import PhotonzCore

/// A model as a person sees it: only the triangles that are drawn, sorted by
/// the face or the round they belong to. What a tool should have done is
/// worked out from this (`ModelerExpected.swift`) and never from the body's
/// own outlines, sizes or offsets, so a tool that reads the model wrong
/// cannot agree with itself.
struct ComboSeen {
    typealias Tri = (Vec3, Vec3, Vec3)

    struct Face {
        var tris: [Tri] = []
        /// Twice the area, along the way it looks.
        var spin = Vec3.zero
        var moment = Vec3.zero
        var weight = 0.0
        var area: Double { weight / 2 }
        var normal: Vec3 { spin.normalized }
        var middle: Vec3 { weight > 0 ? moment * (1 / weight) : .zero }
        /// Whether it is flat: its triangles all look one way.
        var isFlat: Bool { spin.length > weight * (1 - 1e-9) }

        mutating func add(_ t: Tri) {
            let g = (t.1 - t.0).cross(t.2 - t.0), w = g.length
            tris.append(t)
            spin = spin + g
            moment = moment + (t.0 + t.1 + t.2) * (w / 3)
            weight += w
        }

        func contains(_ p: Vec3, slack: Double = 1e-9) -> Bool {
            let n = normal
            return tris.contains { t in
                [(t.0, t.1), (t.1, t.2), (t.2, t.0)].allSatisfy { a, b in
                    let e = b - a
                    return e.length < 1e-12 || e.cross(p - a).dot(n) >= -slack * e.length
                }
            }
        }

        /// How far it runs along `axis`.
        func extent(_ axis: Vec3) -> (lo: Double, hi: Double) {
            var lo = Double.infinity, hi = -Double.infinity
            for t in tris { for p in [t.0, t.1, t.2] { let d = p.dot(axis); lo = min(lo, d); hi = max(hi, d) } }
            return (lo, hi)
        }

        /// Its outline and holes, from its triangles alone: the sides only one
        /// of them has, walked end to end, the largest first.
        func rims() -> [[Vec3]] {
            var next: [ModelerSoftMesh.Key: [(Vec3, Vec3)]] = [:]
            for s in ModelerSoftMesh.gaps(tris) { next[ModelerSoftMesh.key(s.0), default: []].append(s) }
            var out: [[Vec3]] = []
            // The same order every run.
            for start in next.keys.sorted(by: { ($0.x, $0.y, $0.z) < ($1.x, $1.y, $1.z) }) {
                while let s = next[start]?.popLast() {
                    var ring = [s.0], at = ModelerSoftMesh.key(s.1), p = s.1
                    while at != start, let go = next[at]?.popLast() {
                        ring.append(p)
                        p = go.1
                        at = ModelerSoftMesh.key(p)
                    }
                    if ring.count >= 3 { out.append(ring) }
                }
            }
            let n = normal
            func size(_ r: [Vec3]) -> Double {
                abs(r.indices.reduce(0) { $0 + (r[$1] - r[0]).cross(r[($1 + 1) % r.count] - r[0]).dot(n) })
            }
            return out.sorted { size($0) > size($1) }
        }
    }

    /// The body, for which faces are joined to which and how softly.
    var body: ModelerBody
    /// How far what is drawn may stray from a true curve.
    var tol: Double
    var faces: [Int: Face] = [:]
    /// The points of the round or bevel drawn along each edge.
    var strips: [Int: [Vec3]] = [:]
    var lo = Vec3(.infinity, .infinity, .infinity), hi = Vec3(-.infinity, -.infinity, -.infinity)

    init(_ body: ModelerBody, detail: ModelerDetail = .standard, soft: ModelerSoftened? = nil, triangles: [ModelerTriangle]? = nil) {
        self.body = body
        tol = detail.chord + 1e-6
        if body.softenings?.isEmpty == false {
            for t in (soft ?? body.softened(detail: detail)).triangles {
                grow(t.p)
                switch t.owner {
                case .face(let f): faces[f, default: Face()].add(t.p)
                case .round(let e, _): strips[e, default: []] += [t.p.0, t.p.1, t.p.2]
                case .corner: break
                }
            }
        } else {
            for t in triangles ?? body.triangles(detail: detail) {
                grow((t.a, t.b, t.c))
                faces[t.face, default: Face()].add((t.a, t.b, t.c))
            }
        }
    }

    private mutating func grow(_ t: Tri) {
        for p in [t.0, t.1, t.2] {
            lo = Vec3(min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z))
            hi = Vec3(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z))
        }
    }

    /// The faces drawn in the plane through `p` looking along `n`.
    func flats(through p: Vec3, facing n: Vec3) -> [Int] {
        faces.keys.sorted().filter { id in
            guard let f = faces[id], f.isFlat, let q = f.tris.first?.0 else { return false }
            return f.normal.dot(n) > 1 - 1e-9 && abs((q - p).dot(n)) < 1e-6
        }
    }

    /// The faces sharing a corner with any of `ids` before any rounding.
    func beside(_ ids: some Sequence<Int>) -> Set<Int> {
        let corners = Set(ids.flatMap { ModelerPicking.vertices(of: $0, in: body) })
        return Set(body.faces.keys.filter { !corners.isDisjoint(with: ModelerPicking.vertices(of: $0, in: body)) })
    }

    /// How far `p` is from the nearest of some closed runs of points.
    static func gap(_ p: Vec3, _ rims: [[Vec3]]) -> Double {
        var best = Double.infinity
        for r in rims { for i in r.indices { best = min(best, Combo.segGap(p, r[i], r[(i + 1) % r.count])) } }
        return best
    }

    /// How far `p` is from a triangle.
    static func gap(_ p: Vec3, _ t: Tri) -> Double {
        let g = (t.1 - t.0).cross(t.2 - t.0)
        let edges = min(Combo.segGap(p, t.0, t.1), Combo.segGap(p, t.1, t.2), Combo.segGap(p, t.2, t.0))
        guard g.length > 1e-14 else { return edges }
        let n = g.normalized
        let inside = [(t.0, t.1), (t.1, t.2), (t.2, t.0)].allSatisfy { ($1 - $0).cross(p - $0).dot(n) >= 0 }
        return inside ? abs((p - t.0).dot(n)) : edges
    }

    /// The first thing hit going from `p` along `d`: how far off it is.
    func hit(from p: Vec3, along d: Vec3) -> Double? {
        var best: Double?
        for f in faces.values {
            for t in f.tris {
                let e1 = t.1 - t.0, e2 = t.2 - t.0, h = d.cross(e2), a = e1.dot(h)
                guard abs(a) > 1e-14 else { continue }
                let s = p - t.0, u = s.dot(h) / a, q = s.cross(e1), v = d.dot(q) / a
                guard u >= -1e-9, v >= -1e-9, u + v <= 1 + 1e-9 else { continue }
                let far = e2.dot(q) / a
                if far > 1e-6, far < best ?? .infinity { best = far }
            }
        }
        return best
    }
}

/// Points all the way round a closed run, not only its corners.
func comboAlong(_ ring: [Vec3], _ shares: [Double] = [0, 0.25, 0.5, 0.75]) -> [Vec3] {
    ring.indices.flatMap { i in shares.map { ring[i] + (ring[(i + 1) % ring.count] - ring[i]) * $0 } }
}
