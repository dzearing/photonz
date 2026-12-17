import Foundation

// MARK: - Flat polygons into triangles
//
// Ear clipping with holes bridged in (Eberly's method): the outline runs
// anticlockwise, each hole clockwise; a hole is joined to the outline by a
// cut from its rightmost corner to a corner of the outline it can see, and the
// one loop that results is clipped an ear at a time. Corners in a straight
// line are dropped without a sliver. Used for drawing the modeler's faces and
// for its checks.

public enum ModelerTriangulate {
    public typealias Point = (Double, Double)

    /// The area a loop encloses, positive when anticlockwise.
    public static func signedArea(_ p: [Point]) -> Double {
        guard p.count >= 3 else { return 0 }
        var s = 0.0
        for i in p.indices {
            let a = p[i], b = p[(i + 1) % p.count]
            s += a.0 * b.1 - b.0 * a.1
        }
        return s / 2
    }

    static func cross(_ o: Point, _ a: Point, _ b: Point) -> Double {
        (a.0 - o.0) * (b.1 - o.1) - (a.1 - o.1) * (b.0 - o.0)
    }

    /// Whether `q` is inside the loop; `strictly` leaves out points on it.
    public static func contains(_ loop: [Point], _ q: Point, strictly: Bool) -> Bool {
        guard loop.count >= 3 else { return false }
        let scale = extent(loop)
        let eps = 1e-9 * max(1, scale)
        for i in loop.indices {
            if onSegment(q, loop[i], loop[(i + 1) % loop.count], eps) { return !strictly }
        }
        var inside = false
        var j = loop.count - 1
        for i in loop.indices {
            let a = loop[i], b = loop[j]
            if (a.1 > q.1) != (b.1 > q.1) {
                let x = (b.0 - a.0) * (q.1 - a.1) / (b.1 - a.1) + a.0
                if q.0 < x { inside.toggle() }
            }
            j = i
        }
        return inside
    }

    static func extent(_ p: [Point]) -> Double {
        guard let f = p.first else { return 0 }
        var lo = f, hi = f
        for q in p {
            lo = (min(lo.0, q.0), min(lo.1, q.1))
            hi = (max(hi.0, q.0), max(hi.1, q.1))
        }
        return max(hi.0 - lo.0, hi.1 - lo.1)
    }

    static func onSegment(_ q: Point, _ a: Point, _ b: Point, _ eps: Double) -> Bool {
        let dx = b.0 - a.0, dy = b.1 - a.1
        let len2 = dx * dx + dy * dy
        guard len2 > 0 else { return abs(q.0 - a.0) <= eps && abs(q.1 - a.1) <= eps }
        let t = ((q.0 - a.0) * dx + (q.1 - a.1) * dy) / len2
        guard t >= -eps, t <= 1 + eps else { return false }
        let px = a.0 + dx * t - q.0, py = a.1 + dy * t - q.1
        return px * px + py * py <= eps * eps
    }

    /// Whether two segments cross at a point inside both (touching at an end
    /// does not count).
    static func properlyCross(_ a: Point, _ b: Point, _ c: Point, _ d: Point, _ eps: Double) -> Bool {
        let d1 = cross(c, d, a), d2 = cross(c, d, b), d3 = cross(a, b, c), d4 = cross(a, b, d)
        let scale = eps
        return ((d1 > scale && d2 < -scale) || (d1 < -scale && d2 > scale))
            && ((d3 > scale && d4 < -scale) || (d3 < -scale && d4 > scale))
    }

    /// Whether any two sides of a loop that do not meet at a corner cross or
    /// touch.
    public static func crossesItself(_ p: [Point]) -> Bool {
        let n = p.count
        guard n >= 4 else { return false }
        let eps = 1e-12 * max(1, extent(p)) * max(1, extent(p))
        for i in 0..<(n - 2) {
            let a = p[i], b = p[(i + 1) % n]
            for j in (i + 2)..<n {
                if i == 0 && j == n - 1 { continue }
                if properlyCross(a, b, p[j], p[(j + 1) % n], eps) { return true }
            }
        }
        return false
    }

    /// Whether any side of one loop crosses a side of the other.
    public static func crosses(_ p: [Point], _ q: [Point]) -> Bool {
        let eps = 1e-12 * max(1, extent(p + q)) * max(1, extent(p + q))
        for i in p.indices {
            let a = p[i], b = p[(i + 1) % p.count]
            for j in q.indices where properlyCross(a, b, q[j], q[(j + 1) % q.count], eps) { return true }
        }
        return false
    }

    /// Whether a segment crosses a side of the loop anywhere but its own ends.
    static func segmentCrossesInterior(_ s: (Point, Point), _ loop: [Point]) -> Bool {
        let eps = 1e-12 * max(1, extent(loop)) * max(1, extent(loop))
        for j in loop.indices where properlyCross(s.0, s.1, loop[j], loop[(j + 1) % loop.count], eps) { return true }
        return false
    }

    /// Triangles over an outline with holes, as index triples into the outline
    /// followed by each hole in turn. Wound anticlockwise.
    public static func triangulate(outer: [Point], holes: [[Point]] = []) -> [(Int, Int, Int)] {
        var points = outer
        var ring = Array(outer.indices)
        if signedArea(outer) < 0 { ring.reverse() }
        // Holes, rightmost first, each wound clockwise.
        var holeRings: [[Int]] = []
        for h in holes where h.count >= 3 {
            var r = Array(points.count..<(points.count + h.count))
            points += h
            if signedArea(h) > 0 { r.reverse() }
            holeRings.append(r)
        }
        holeRings.sort { a, b in
            (a.map { points[$0].0 }.max() ?? 0) > (b.map { points[$0].0 }.max() ?? 0)
        }
        for h in holeRings { ring = bridge(ring, h, points) }
        return clip(ring, points, bridged: !holeRings.isEmpty)
    }

    /// Joins a clockwise hole into an anticlockwise outline by a cut from the
    /// hole's rightmost corner to a corner of the outline it can see.
    static func bridge(_ ring: [Int], _ hole: [Int], _ pts: [Point]) -> [Int] {
        guard let mi = hole.indices.max(by: { pts[hole[$0]].0 < pts[hole[$1]].0 }) else { return ring }
        let m = pts[hole[mi]]
        var bestX = Double.infinity
        var bestEdge = -1
        let n = ring.count
        for i in 0..<n {
            let a = pts[ring[i]], b = pts[ring[(i + 1) % n]]
            // Only sides seen from inside: in an anticlockwise loop those run
            // upward. (A cut already made is walked both ways; this picks the
            // copy of it that faces the hole.)
            guard a.1 <= m.1, m.1 <= b.1, a.1 < b.1 else { continue }
            let x = a.0 + (m.1 - a.1) * (b.0 - a.0) / (b.1 - a.1)
            if x >= m.0, x < bestX {
                bestX = x
                bestEdge = i
            }
        }
        guard bestEdge >= 0 else { return ring + hole }
        let ea = ring[bestEdge], eb = ring[(bestEdge + 1) % n]
        var p = pts[ea].0 > pts[eb].0 ? bestEdge : (bestEdge + 1) % n
        let i = (bestX, m.1)
        let pp = pts[ring[p]]
        // A reflex corner inside the triangle (m, i, p) would block the cut;
        // take the one at the shallowest angle instead.
        var bestAngle = Double.infinity
        for k in 0..<n where k != p {
            let q = pts[ring[k]]
            let prev = pts[ring[(k + n - 1) % n]], next = pts[ring[(k + 1) % n]]
            guard cross(prev, q, next) < 0 else { continue }
            guard pointInTriangle(q, m, i, pp) || pointInTriangle(q, m, pp, i) else { continue }
            let angle = abs(atan2(q.1 - m.1, q.0 - m.0))
            if angle < bestAngle {
                bestAngle = angle
                p = k
            }
        }
        var out: [Int] = []
        out.reserveCapacity(n + hole.count + 2)
        out += ring[0...p]
        for k in 0...hole.count { out.append(hole[(mi + k) % hole.count]) }
        out.append(ring[p])
        if p + 1 < n { out += ring[(p + 1)...] }
        return out
    }

    /// Inside the triangle or within `on` (a cross product, so an area) of
    /// one of its sides.
    static func pointInTriangle(_ q: Point, _ a: Point, _ b: Point, _ c: Point, on: Double) -> Bool {
        let d1 = cross(a, b, q), d2 = cross(b, c, q), d3 = cross(c, a, q)
        let neg = d1 < -on || d2 < -on || d3 < -on
        let pos = d1 > on || d2 > on || d3 > on
        return !(neg && pos)
    }

    static func pointInTriangle(_ q: Point, _ a: Point, _ b: Point, _ c: Point) -> Bool {
        let d1 = cross(a, b, q), d2 = cross(b, c, q), d3 = cross(c, a, q)
        let neg = d1 < 0 || d2 < 0 || d3 < 0
        let pos = d1 > 0 || d2 > 0 || d3 > 0
        return !(neg && pos)
    }

    /// Clips ears off one anticlockwise loop (which may visit a point twice
    /// along a cut) until it is gone.
    static func clip(_ start: [Int], _ pts: [Point], bridged: Bool) -> [(Int, Int, Int)] {
        var ring = start
        var out: [(Int, Int, Int)] = []
        let scale = extent(start.map { pts[$0] })
        let eps = 1e-14 * max(1, scale * scale)
        var i = 0
        var stall = 0
        func same(_ a: Int, _ b: Int) -> Bool {
            a == b || (pts[a].0 == pts[b].0 && pts[a].1 == pts[b].1)
        }
        while ring.count > 3 {
            let n = ring.count
            i %= n
            let ia = ring[(i + n - 1) % n], ib = ring[i], ic = ring[(i + 1) % n]
            let a = pts[ia], b = pts[ib], c = pts[ic]
            let turn = cross(a, b, c)
            if abs(turn) <= eps {
                // Doubling straight back (a cut's two sides), or a point said
                // twice: no area to keep. A corner part way along a straight
                // side is kept: the face beside it has that corner too (a
                // line drawn up to the side, a cylinder's rim unrolled flat),
                // and leaving it out opens a crack along the side. It is a
                // corner of a later ear's triangle instead. Only a ring with
                // no other ear left drops it.
                let onward = (b.0 - a.0) * (c.0 - b.0) + (b.1 - a.1) * (c.1 - b.1) > 0
                if !onward || same(ia, ib) || same(ib, ic) || stall > n {
                    ring.remove(at: i)
                    stall = 0
                } else {
                    i += 1
                    stall += 1
                }
                continue
            }
            var ear = turn > 0
            if ear {
                for k in ring where !same(k, ia) && !same(k, ib) && !same(k, ic) {
                    let q = pts[k]
                    // A corner on the ear's edge blocks it as one inside does
                    // (the ear would cover it, a crack beside the next face),
                    // with room for the rounding a turned face's corners carry.
                    if pointInTriangle(q, a, b, c, on: eps * 100) {
                        ear = false
                        break
                    }
                }
            }
            if ear && bridged {
                // The cut that closes the ear must not cross any side (a side
                // can pass right through a triangle with no corner inside it).
                for k in 0..<n {
                    let u = ring[k], w = ring[(k + 1) % n]
                    if same(u, ia) || same(u, ic) || same(w, ia) || same(w, ic) { continue }
                    if properlyCross(a, c, pts[u], pts[w], eps) || properlyCross(a, b, pts[u], pts[w], eps)
                        || properlyCross(b, c, pts[u], pts[w], eps) {
                        ear = false
                        break
                    }
                }
            }
            if ear || stall > n {
                out.append((ia, ib, ic))
                ring.remove(at: i)
                stall = 0
            } else {
                i += 1
                stall += 1
            }
        }
        if ring.count == 3, abs(cross(pts[ring[0]], pts[ring[1]], pts[ring[2]])) > eps {
            out.append((ring[0], ring[1], ring[2]))
        }
        return out
    }
}
