import Foundation

// MARK: - The triangles of a solid made from numbers
//
// Pure geometry for `SolidPrimitive`: a lathe for everything round (a sphere,
// a cylinder, a cone, a ring, a plinth, a turned profile), a block rounded
// by pushing a box's surface out from its inner box, a slab cut to a convex
// outline for an arch, and sheets (a draped cloth, a curtain) given a thin
// thickness so every solid is closed. Triangles wind counter-clockwise seen
// from outside, normals point out.

/// Vector helpers on Float triples, without the simd module.
@inline(__always) func meshDot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { a.x * b.x + a.y * b.y + a.z * b.z }
@inline(__always) func meshCross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
    SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}
@inline(__always) func meshLength(_ a: SIMD3<Float>) -> Float { meshDot(a, a).squareRoot() }
@inline(__always) func meshNormalized(_ a: SIMD3<Float>, or fallback: SIMD3<Float> = SIMD3(0, 1, 0)) -> SIMD3<Float> {
    let l = meshLength(a)
    return l > 1e-12 && l.isFinite ? a / l : fallback
}

public struct PrimitiveMesh: Hashable, Sendable {
    /// How finely a solid is cut into triangles: coarse for working out where
    /// things rest, fine for drawing.
    public enum Detail: Hashable, Sendable {
        case coarse, fine

        /// Steps round a full turn.
        var around: Int { self == .coarse ? 32 : 120 }
        /// Steps round a quarter turn of a rounded edge.
        var arc: Int { self == .coarse ? 4 : 12 }
        /// Steps along a sheet's longer side.
        var sheet: Int { self == .coarse ? 48 : 160 }
    }

    /// One named surface: every three indices are a triangle.
    public struct Surface: Hashable, Sendable {
        public var name: String
        public var indices: [UInt32]

        public init(name: String, indices: [UInt32]) {
            self.name = name
            self.indices = indices
        }
    }

    public var positions: [SIMD3<Float>] = []
    public var normals: [SIMD3<Float>] = []
    public var uvs: [SIMD2<Float>] = []
    public var surfaces: [Surface] = []
    /// Width, height and depth.
    public var extent: SIMD3<Float> = .zero

    public init() {}

    public var triangleCount: Int { surfaces.reduce(0) { $0 + $1.indices.count / 3 } }
    public var surfaceNames: [String] { surfaces.map(\.name) }

    /// The lowest and highest corner of the box round it.
    public var bounds: (SIMD3<Float>, SIMD3<Float>) {
        guard let first = positions.first else { return (.zero, .zero) }
        var lo = first, hi = first
        for p in positions {
            lo = SIMD3(min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z))
            hi = SIMD3(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z))
        }
        return (lo, hi)
    }

    /// Every corner of the named surface.
    public func points(of surface: String) -> [SIMD3<Float>] {
        guard let s = surfaces.first(where: { $0.name == surface }) else { return [] }
        var seen = Set<UInt32>()
        return s.indices.compactMap { seen.insert($0).inserted ? positions[Int($0)] : nil }
    }

    // MARK: Building

    @discardableResult
    mutating func vertex(_ p: SIMD3<Float>, _ n: SIMD3<Float>, _ uv: SIMD2<Float> = .zero) -> UInt32 {
        positions.append(p)
        normals.append(meshNormalized(n))
        uvs.append(uv)
        return UInt32(positions.count - 1)
    }

    /// A triangle on `surface`, left out where it has no area.
    mutating func triangle(_ surface: String, _ a: UInt32, _ b: UInt32, _ c: UInt32) {
        let pa = positions[Int(a)], pb = positions[Int(b)], pc = positions[Int(c)]
        guard meshLength(meshCross(pb - pa, pc - pa)) > 1e-10 else { return }
        if let i = surfaces.firstIndex(where: { $0.name == surface }) {
            surfaces[i].indices += [a, b, c]
        } else {
            surfaces.append(Surface(name: surface, indices: [a, b, c]))
        }
    }

    /// The same for a mesh of thousands of surfaces: `places` is where each is,
    /// by name, kept by whoever builds the mesh from empty. Looked for one by
    /// one, 24,576 faces took 0.8 s to cut.
    mutating func triangle(_ surface: String, _ a: UInt32, _ b: UInt32, _ c: UInt32, places: inout [String: Int]) {
        let pa = positions[Int(a)], pb = positions[Int(b)], pc = positions[Int(c)]
        guard meshLength(meshCross(pb - pa, pc - pa)) > 1e-10 else { return }
        if let i = places[surface] {
            surfaces[i].indices += [a, b, c]
        } else {
            places[surface] = surfaces.count
            surfaces.append(Surface(name: surface, indices: [a, b, c]))
        }
    }

    /// Two triangles over a quad wound a, b, c, d.
    mutating func quad(_ surface: String, _ a: UInt32, _ b: UInt32, _ c: UInt32, _ d: UInt32) {
        triangle(surface, a, b, c)
        triangle(surface, a, c, d)
    }

    /// Moved so the middle of its box is the origin, its extent measured.
    mutating func centre() {
        let (lo, hi) = bounds
        let middle = (lo + hi) / 2
        for i in positions.indices { positions[i] -= middle }
        extent = hi - lo
    }

    /// Another mesh's triangles added, surfaces of one name joined.
    mutating func append(_ other: PrimitiveMesh) {
        let offset = UInt32(positions.count)
        positions += other.positions
        normals += other.normals
        uvs += other.uvs
        for s in other.surfaces {
            let moved = s.indices.map { $0 + offset }
            if let i = surfaces.firstIndex(where: { $0.name == s.name }) {
                surfaces[i].indices += moved
            } else {
                surfaces.append(Surface(name: s.name, indices: moved))
            }
        }
    }

    mutating func translate(_ by: SIMD3<Float>) {
        for i in positions.indices { positions[i] += by }
    }

    // MARK: Making

    static func make(_ b: SolidPrimitive.Bounded, detail: Detail) -> PrimitiveMesh {
        var mesh: PrimitiveMesh
        let h = Float(b.height), d = Float(b.depth), round = Float(b.roundness)
        switch b.kind {
        case .sphere:
            mesh = lathe(sphereProfile(detail), detail: detail)
        case .box:
            mesh = roundedBox(size: SIMD3(1, h, d), radius: round * min(1, h, d) / 2, detail: detail,
                              top: nil, rest: "Box")
        case .cylinder, .pedestal:
            if b.kind == .pedestal, b.square {
                mesh = roundedBox(size: SIMD3(1, h, d), radius: round * min(1, h, d) / 2, detail: detail,
                                  top: "Top", rest: "Side")
            } else {
                mesh = lathe(plinthProfile(height: h, bevel: round * min(0.5, h / 2), detail: detail),
                             detail: detail)
            }
        case .cone:
            mesh = lathe(coneProfile(height: h, bevel: round * 0.25, detail: detail), detail: detail)
        case .torus:
            mesh = lathe(torusProfile(tube: Float(b.thickness), detail: detail), detail: detail)
        case .arch:
            mesh = arch(height: max(h, 0.55), depth: d, bevel: round * min(d / 2, 0.25), detail: detail)
        case .turned:
            mesh = lathe(turnedProfile(b.profile), detail: detail)
        case .cloth:
            mesh = ClothDrape.mesh(b, detail: detail)
        case .curtain:
            mesh = curtain(height: h, depth: d, seed: b.seed, detail: detail)
        }
        mesh.centre()
        return mesh
    }

    // MARK: The lathe

    /// A point of a profile turned on the lathe: out from the axis, up, the
    /// surface the step from it to the next belongs to, and its normal in
    /// (out, up), or nil to take it from its neighbours.
    struct LathePoint {
        var r: Float
        var y: Float
        var surface: String
        var normal: SIMD2<Float>?
    }

    /// An arc of `steps` steps round (cr, cy), radius `radius`, from angle
    /// `from` to `to` degrees (0 is out, 90 up), normals pointing out of it.
    static func arc(_ cr: Float, _ cy: Float, _ radius: Float, from: Float, to: Float, steps: Int,
                    surface: String) -> [LathePoint] {
        guard radius > 1e-6 else { return [] }
        return (0...max(steps, 1)).map { i in
            let a = (from + (to - from) * Float(i) / Float(max(steps, 1))) * .pi / 180
            return LathePoint(r: cr + radius * cos(a), y: cy + radius * sin(a), surface: surface,
                              normal: SIMD2(cos(a), sin(a)))
        }
    }

    static func sphereProfile(_ detail: Detail) -> [LathePoint] {
        arc(0, 0, 0.5, from: -90, to: 90, steps: detail.around / 2, surface: "Sphere")
    }

    /// A cylinder or plinth: base, its rounded foot, side, rounded shoulder, top.
    static func plinthProfile(height h: Float, bevel b: Float, detail: Detail) -> [LathePoint] {
        var points: [LathePoint] = [LathePoint(r: 0, y: 0, surface: "Base", normal: SIMD2(0, -1)),
                                    LathePoint(r: 0.5 - b, y: 0, surface: "Side", normal: SIMD2(0, -1))]
        if b > 1e-5 {
            points += arc(0.5 - b, b, b, from: -90, to: 0, steps: detail.arc, surface: "Side").dropFirst()
            points += arc(0.5 - b, h - b, b, from: 0, to: 90, steps: detail.arc, surface: "Side")
        } else {
            points += [LathePoint(r: 0.5, y: 0, surface: "Side", normal: SIMD2(1, 0)),
                       LathePoint(r: 0.5, y: h, surface: "Side", normal: SIMD2(1, 0)),
                       LathePoint(r: 0.5, y: h, surface: "Side", normal: SIMD2(0, 1))]
        }
        points[points.count - 1].surface = "Top"
        points.append(LathePoint(r: 0, y: h, surface: "Top", normal: SIMD2(0, 1)))
        return points
    }

    static func coneProfile(height h: Float, bevel b: Float, detail: Detail) -> [LathePoint] {
        // The slant's outward normal.
        let slant = meshNormalized(SIMD3(h, 0.5, 0))
        let slantAngle = atan2(slant.y, slant.x) * 180 / .pi
        var points: [LathePoint] = [LathePoint(r: 0, y: 0, surface: "Base", normal: SIMD2(0, -1))]
        if b > 1e-5 {
            points.append(LathePoint(r: 0.5 - b, y: 0, surface: "Side", normal: SIMD2(0, -1)))
            // The rim rounds over from the base to the slant; its middle is
            // where a circle of radius b touches both.
            let t = b * tan((90 - slantAngle) / 2 * .pi / 180)
            let cr = 0.5 - t, cy = b
            points[points.count - 1].r = cr
            points += arc(cr, cy, b, from: -90, to: slantAngle, steps: detail.arc, surface: "Side").dropFirst()
        } else {
            points.append(LathePoint(r: 0.5, y: 0, surface: "Side", normal: SIMD2(0, -1)))
            points.append(LathePoint(r: 0.5, y: 0, surface: "Side", normal: SIMD2(slant.x, slant.y)))
        }
        points.append(LathePoint(r: 0, y: h, surface: "Side", normal: SIMD2(slant.x, slant.y)))
        return points
    }

    static func torusProfile(tube: Float, detail: Detail) -> [LathePoint] {
        // The ring is a unit wide: the tube's radius is its share of that,
        // halved, and it turns round a circle out to the rest.
        let r = tube / 2, centre = 0.5 - r
        return arc(centre, 0, r, from: -90, to: 270, steps: detail.around / 2, surface: "Torus")
    }

    /// The person's profile: closed onto the axis, wound outward, creased
    /// where it turns sharply and smooth where it curves.
    static func turnedProfile(_ given: [ProfilePoint]) -> [LathePoint] {
        var points = given.map { SIMD2(Float($0.radius), Float($0.height)) }
        if let first = points.first, first.x > 1e-6 { points.insert(SIMD2(0, first.y), at: 0) }
        if let last = points.last, last.x > 1e-6 { points.append(SIMD2(0, last.y)) }
        // Counter-clockwise in (out, up) faces out; a profile drawn the other
        // way round is turned about.
        var area: Float = 0
        for i in points.indices {
            let a = points[i], b = points[(i + 1) % points.count]
            area += a.x * b.y - b.x * a.y
        }
        if area < 0 { points.reverse() }
        // Drop repeats.
        var clean: [SIMD2<Float>] = []
        for p in points where clean.last.map({ abs($0.x - p.x) + abs($0.y - p.y) > 1e-6 }) ?? true { clean.append(p) }
        guard clean.count >= 2 else { return sphereProfile(.coarse) }
        // Each step's outward normal: (up, -out) of its direction.
        let stepNormals: [SIMD2<Float>] = zip(clean, clean.dropFirst()).map { a, b in
            let d = b - a
            let n = SIMD2(d.y, -d.x)
            let l = (n.x * n.x + n.y * n.y).squareRoot()
            return l > 1e-9 ? n / l : SIMD2(0, 1)
        }
        var out: [LathePoint] = []
        let crease: Float = cos(35 * .pi / 180)
        for i in clean.indices {
            let before = i > 0 ? stepNormals[i - 1] : nil
            let after = i < stepNormals.count ? stepNormals[i] : nil
            switch (before, after) {
            case let (b?, a?) where b.x * a.x + b.y * a.y >= crease:
                let m = b + a
                let l = (m.x * m.x + m.y * m.y).squareRoot()
                out.append(LathePoint(r: clean[i].x, y: clean[i].y, surface: "Turned", normal: l > 1e-9 ? m / l : a))
            case let (b?, a?):
                out.append(LathePoint(r: clean[i].x, y: clean[i].y, surface: "Turned", normal: b))
                out.append(LathePoint(r: clean[i].x, y: clean[i].y, surface: "Turned", normal: a))
            case let (b?, nil):
                out.append(LathePoint(r: clean[i].x, y: clean[i].y, surface: "Turned", normal: b))
            case let (nil, a?):
                out.append(LathePoint(r: clean[i].x, y: clean[i].y, surface: "Turned", normal: a))
            case (nil, nil):
                break
            }
        }
        return out
    }

    /// Turns a profile round the up axis. A point repeated (the same place,
    /// another normal or surface) is a crease: no triangles span it.
    static func lathe(_ profile: [LathePoint], detail: Detail) -> PrimitiveMesh {
        var mesh = PrimitiveMesh()
        let steps = detail.around
        var rings: [[UInt32]] = []
        for (k, p) in profile.enumerated() {
            let n = p.normal ?? SIMD2(0, 1)
            var ring: [UInt32] = []
            for j in 0...steps {
                let a = Float(j) / Float(steps) * 2 * .pi
                let (s, c) = (sin(a), cos(a))
                // On the axis a ring is one point; its normal still turns.
                ring.append(mesh.vertex(SIMD3(p.r * s, p.y, p.r * c), SIMD3(n.x * s, n.y, n.x * c),
                                        SIMD2(Float(j) / Float(steps), Float(k) / Float(max(profile.count - 1, 1)))))
            }
            rings.append(ring)
        }
        for k in 0..<max(profile.count - 1, 0) {
            let p = profile[k], q = profile[k + 1]
            // A crease: the same place twice.
            if abs(p.r - q.r) < 1e-7, abs(p.y - q.y) < 1e-7 { continue }
            for j in 0..<steps {
                mesh.quad(p.surface, rings[k][j], rings[k][j + 1], rings[k + 1][j + 1], rings[k + 1][j])
            }
        }
        return mesh
    }

    // MARK: A rounded block

    /// A block `size` big with every edge rounded over by `radius`: each of
    /// its faces is a grid laid on the box, pushed out from the box inside
    /// it by `radius`. The faces facing up are `top` when it is given.
    static func roundedBox(size: SIMD3<Float>, radius: Float, detail: Detail, top: String?,
                           rest: String) -> PrimitiveMesh {
        var mesh = PrimitiveMesh()
        let half = size / 2
        let r = min(max(radius, 0), min(half.x, half.y, half.z))
        let inner = half - SIMD3(repeating: r)
        // Coordinates along one side: through the rounded strips finely,
        // across the flat once.
        func steps(_ h: Float) -> [Float] {
            guard r > 1e-6 else { return [-h, h] }
            let n = detail.arc
            var out: [Float] = []
            for i in 0...n { out.append(-h + r * Float(i) / Float(n)) }
            if h - r > -h + r + 1e-6 {
                for i in 0...n { out.append(h - r + r * Float(i) / Float(n)) }
            } else {
                out.removeLast()
                for i in 1...n { out.append(h - r + r * Float(i) / Float(n)) }
            }
            return out
        }
        let axes: [(n: SIMD3<Float>, u: SIMD3<Float>, v: SIMD3<Float>)] = [
            (SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1)),
            (SIMD3(-1, 0, 0), SIMD3(0, 0, 1), SIMD3(0, 1, 0)),
            (SIMD3(0, 1, 0), SIMD3(0, 0, 1), SIMD3(1, 0, 0)),
            (SIMD3(0, -1, 0), SIMD3(1, 0, 0), SIMD3(0, 0, 1)),
            (SIMD3(0, 0, 1), SIMD3(1, 0, 0), SIMD3(0, 1, 0)),
            (SIMD3(0, 0, -1), SIMD3(0, 1, 0), SIMD3(1, 0, 0)),
        ]
        for (n, u, v) in axes {
            let surface = (top != nil && n.y > 0.5) ? (top ?? rest) : rest
            let hn = meshDot(SIMD3(Swift.abs(n.x), Swift.abs(n.y), Swift.abs(n.z)), half), hu = meshDot(u, half), hv = meshDot(v, half)
            let us = steps(hu), vs = steps(hv)
            var grid: [[UInt32]] = []
            for (i, cu) in us.enumerated() {
                var row: [UInt32] = []
                for (j, cv) in vs.enumerated() {
                    let onBox = n * hn + u * cu + v * cv
                    let clamped = SIMD3(min(max(onBox.x, -inner.x), inner.x), min(max(onBox.y, -inner.y), inner.y),
                                        min(max(onBox.z, -inner.z), inner.z))
                    let out = onBox - clamped
                    let dir = meshLength(out) > 1e-7 && r > 1e-6 ? meshNormalized(out, or: n) : n
                    let p = r > 1e-6 ? clamped + dir * r : onBox
                    row.append(mesh.vertex(p, dir, SIMD2(Float(i) / Float(us.count - 1), Float(j) / Float(vs.count - 1))))
                }
                grid.append(row)
            }
            for i in 0..<(us.count - 1) {
                for j in 0..<(vs.count - 1) {
                    mesh.quad(surface, grid[i][j], grid[i + 1][j], grid[i + 1][j + 1], grid[i][j + 1])
                }
            }
        }
        return mesh
    }

    // MARK: An arch

    /// A panel with a round top, a unit wide and `height` tall, `depth`
    /// thick, its faces' edges rounded over by `bevel`: the outline is
    /// shrunk in toward the round of the edge and stepped forward.
    static func arch(height: Float, depth: Float, bevel: Float, detail: Detail) -> PrimitiveMesh {
        var mesh = PrimitiveMesh()
        let springing = height - 0.5
        // The outline at `inset`, as runs that are smooth inside: the foot
        // (straight), then up the right, over the top and down the left.
        func outline(_ inset: Float) -> [[(p: SIMD2<Float>, n: SIMD2<Float>)]] {
            let w = 0.5 - inset, foot = inset
            let bottom = [(SIMD2(-w, foot), SIMD2<Float>(0, -1)), (SIMD2(w, foot), SIMD2<Float>(0, -1))]
            var round: [(p: SIMD2<Float>, n: SIMD2<Float>)] = [(SIMD2(w, foot), SIMD2(1, 0))]
            let arcSteps = detail.around / 2
            for i in 0...arcSteps {
                let a = Float(i) / Float(arcSteps) * .pi
                round.append((SIMD2(w * cos(a), springing + w * sin(a)), SIMD2(cos(a), sin(a))))
            }
            round.append((SIMD2(-w, foot), SIMD2(-1, 0)))
            return [bottom.map { (p: $0.0, n: $0.1) }, round]
        }
        let levels = bevel > 1e-5 ? detail.arc : 0
        // Levels from the back cap's edge, round the back bevel, along the
        // side, round the front bevel to the front cap's edge.
        var rings: [(inset: Float, z: Float, nz: Float, side: Float)] = []
        for k in 0...levels {
            let t = levels == 0 ? 0 : Float(levels - k) / Float(levels) * .pi / 2
            rings.append((bevel * (1 - cos(t)), -(depth / 2 - bevel + bevel * sin(t)), -sin(t), cos(t)))
        }
        for k in 0...levels {
            let t = levels == 0 ? 0 : Float(k) / Float(levels) * .pi / 2
            rings.append((bevel * (1 - cos(t)), depth / 2 - bevel + bevel * sin(t), sin(t), cos(t)))
        }
        let runCount = outline(0).count
        for run in 0..<runCount {
            var grid: [[UInt32]] = []
            for ring in rings {
                let points = outline(ring.inset)[run]
                grid.append(points.map { pt in
                    mesh.vertex(SIMD3(pt.p.x, pt.p.y, ring.z), SIMD3(pt.n.x * ring.side, pt.n.y * ring.side, ring.nz))
                })
            }
            for l in 0..<(grid.count - 1) {
                for i in 0..<(grid[l].count - 1) {
                    mesh.quad("Arch", grid[l][i], grid[l][i + 1], grid[l + 1][i + 1], grid[l + 1][i])
                }
            }
        }
        // The caps: a fan over the outline at the bevel's full inset.
        for front in [false, true] {
            let z = front ? depth / 2 : -depth / 2
            let n = SIMD3<Float>(0, 0, front ? 1 : -1)
            let ring = outline(bevel).flatMap { $0.dropLast() }
            let centre = mesh.vertex(SIMD3(0, springing * 0.6, z), n)
            let ids = ring.map { mesh.vertex(SIMD3($0.p.x, $0.p.y, z), n) }
            for i in ids.indices {
                let a = ids[i], b = ids[(i + 1) % ids.count]
                if front { mesh.triangle("Arch", centre, a, b) } else { mesh.triangle("Arch", centre, b, a) }
            }
        }
        return mesh
    }

    // MARK: Sheets

    /// A sheet's grid (rows of points, each row along u) given a thickness:
    /// its top along the grid's own facing, its underside, and the strip
    /// round its edge, so it is closed. Normals are smoothed over the grid.
    static func shell(_ grid: [[SIMD3<Float>]], thickness: Float, surface: String) -> PrimitiveMesh {
        var mesh = PrimitiveMesh()
        let rows = grid.count, cols = grid.first?.count ?? 0
        guard rows >= 2, cols >= 2 else { return mesh }
        var normals = Array(repeating: Array(repeating: SIMD3<Float>.zero, count: cols), count: rows)
        for j in 0..<rows {
            for i in 0..<cols {
                let du = grid[j][min(i + 1, cols - 1)] - grid[j][max(i - 1, 0)]
                let dv = grid[min(j + 1, rows - 1)][i] - grid[max(j - 1, 0)][i]
                normals[j][i] = meshNormalized(meshCross(du, dv), or: SIMD3(0, 0, 1))
            }
        }
        let half = thickness / 2
        var top: [[UInt32]] = [], under: [[UInt32]] = []
        for j in 0..<rows {
            var t: [UInt32] = [], u: [UInt32] = []
            for i in 0..<cols {
                let p = grid[j][i], n = normals[j][i]
                let uv = SIMD2(Float(i) / Float(cols - 1), Float(j) / Float(rows - 1))
                t.append(mesh.vertex(p + n * half, n, uv))
                u.append(mesh.vertex(p - n * half, -n, uv))
            }
            top.append(t)
            under.append(u)
        }
        for j in 0..<(rows - 1) {
            for i in 0..<(cols - 1) {
                mesh.quad(surface, top[j][i], top[j][i + 1], top[j + 1][i + 1], top[j + 1][i])
                mesh.quad(surface, under[j][i], under[j + 1][i], under[j + 1][i + 1], under[j][i + 1])
            }
        }
        // The edge: its own corners, facing out across the sheet.
        func edge(_ cells: [(Int, Int)], outward: (Int, Int) -> SIMD3<Float>, flip: Bool) {
            var ids: [(UInt32, UInt32)] = []
            for (j, i) in cells {
                let p = grid[j][i], n = normals[j][i], o = outward(j, i)
                ids.append((mesh.vertex(p + n * half, o), mesh.vertex(p - n * half, o)))
            }
            for k in 0..<(ids.count - 1) {
                let (at, ab) = ids[k], (bt, bb) = ids[k + 1]
                if flip { mesh.quad(surface, at, ab, bb, bt) } else { mesh.quad(surface, at, bt, bb, ab) }
            }
        }
        let first = (0..<cols).map { (0, $0) }, last = (0..<cols).map { (rows - 1, $0) }
        let left = (0..<rows).map { ($0, 0) }, right = (0..<rows).map { ($0, cols - 1) }
        edge(first, outward: { j, i in meshNormalized(grid[j][i] - grid[j + 1][i]) }, flip: true)
        edge(last, outward: { j, i in meshNormalized(grid[j][i] - grid[j - 1][i]) }, flip: false)
        edge(left, outward: { j, i in meshNormalized(grid[j][i] - grid[j][i + 1]) }, flip: false)
        edge(right, outward: { j, i in meshNormalized(grid[j][i] - grid[j][i - 1]) }, flip: true)
        return mesh
    }

    /// A small, steady hash of an integer to 0...1.
    static func hash01(_ n: Int) -> Float {
        var x = UInt64(bitPattern: Int64(n)) &* 0x9E37_79B9_7F4A_7C15
        x ^= x >> 31
        x = x &* 0xBF58_476D_1CE4_E5B9
        x ^= x >> 29
        return Float(x % 1_000_003) / 1_000_003
    }

    /// A curtain a unit wide and `height` tall hanging in pleats `depth`
    /// deep (a share of its width): fuller toward the hem, each pleat a
    /// little wider or narrower than the next as real cloth hangs.
    static func curtain(height: Float, depth: Float, seed: Int, detail: Detail) -> PrimitiveMesh {
        let cols = detail.sheet, rows = max(detail.sheet / 3, 12)
        let pleats = 7 + Int(hash01(seed * 7 + 1) * 4)
        let amplitude = depth / 2
        let phase = hash01(seed * 13 + 5) * 2 * .pi
        var grid: [[SIMD3<Float>]] = []
        for j in 0..<rows {
            let v = Float(j) / Float(rows - 1)   // 0 at the hem, 1 at the top
            let y = v * height
            var row: [SIMD3<Float>] = []
            for i in 0..<cols {
                let u = Float(i) / Float(cols - 1)
                // Uneven pleats: the phase runs a little fast and slow.
                let wobble = 0.35 * sin(u * 2.3 * .pi + phase) + 0.2 * sin(u * 5.1 * .pi + phase * 1.7)
                let theta = (u * Float(pleats) + wobble) * 2 * .pi
                // Gathered at the top, falling open toward the hem.
                let fullness = 0.45 + 0.55 * (1 - v)
                let drift = 0.25 * (1 - v) * sin(u * 3.1 * .pi + phase)
                let z = amplitude * fullness * sin(theta + drift)
                // Pleats take up width: the cloth's x swings as it folds.
                row.append(SIMD3(u - 0.5, y, z))
            }
            grid.append(row)
        }
        return shell(grid, thickness: 0.006, surface: "Curtain")
    }

    // MARK: A sweep

    /// A seamless backdrop: a floor `depth` deep that curves up by `radius`
    /// into a wall `height` tall, `width` across, `thickness` thick behind
    /// and under. Its floor's top is at y 0 and its wall's face at z 0
    /// before it is centred. One surface, Backdrop.
    public static func sweep(width: Float, height: Float, depth: Float, radius: Float, thickness: Float,
                             detail: Detail = .fine) -> PrimitiveMesh {
        let r = min(max(radius, 0), min(height, depth) * 0.95)
        // The profile in (z, y), wall top to floor front, with its normals.
        var profile: [(p: SIMD2<Float>, n: SIMD2<Float>)] = [(SIMD2(0, height), SIMD2(1, 0))]
        if r > 1e-5 {
            let steps = detail.arc * 3
            for i in 0...steps {
                let a = Float(i) / Float(steps) * .pi / 2
                profile.append((SIMD2(r - r * cos(a), r - r * sin(a)), SIMD2(cos(a), sin(a))))
            }
        } else {
            profile.append((SIMD2(0, 0), SIMD2(1, 0)))
            profile.append((SIMD2(0, 0), SIMD2(0, 1)))
        }
        profile.append((SIMD2(depth, 0), SIMD2(0, 1)))
        let columns = 2
        // A grid across x of the front face and the back (moved in along the
        // normal by the thickness), as a shell's rows run along the profile.
        var rowsFront: [[SIMD3<Float>]] = []
        for pt in profile {
            rowsFront.append((0...columns).map { i in
                SIMD3(-width / 2 + width * Float(i) / Float(columns), pt.p.y, pt.p.x)
            })
        }
        var mesh = PrimitiveMesh()
        var front: [[UInt32]] = [], back: [[UInt32]] = []
        for (k, pt) in profile.enumerated() {
            let n = SIMD3<Float>(0, pt.n.y, pt.n.x)
            front.append(rowsFront[k].map { mesh.vertex($0, n) })
            back.append(rowsFront[k].map { mesh.vertex($0 - n * thickness, -n) })
        }
        for k in 0..<(profile.count - 1) {
            if profile[k].p == profile[k + 1].p { continue }
            for i in 0..<columns {
                mesh.quad("Backdrop", front[k][i + 1], front[k][i], front[k + 1][i], front[k + 1][i + 1])
                mesh.quad("Backdrop", back[k][i], back[k][i + 1], back[k + 1][i + 1], back[k + 1][i])
            }
        }
        // The two ends, and the wall's top and the floor's front edge.
        for side in [0, columns] {
            let o = SIMD3<Float>(side == 0 ? -1 : 1, 0, 0)
            let ids = profile.indices.map { k -> (UInt32, UInt32) in
                let n = SIMD3<Float>(0, profile[k].n.y, profile[k].n.x)
                let p = rowsFront[k][side]
                return (mesh.vertex(p, o), mesh.vertex(p - n * thickness, o))
            }
            for k in 0..<(ids.count - 1) {
                if profile[k].p == profile[k + 1].p { continue }
                let (af, ab) = ids[k], (bf, bb) = ids[k + 1]
                if side == 0 { mesh.quad("Backdrop", af, ab, bb, bf) } else { mesh.quad("Backdrop", af, bf, bb, ab) }
            }
        }
        for (k, o) in [(0, SIMD3<Float>(0, 1, 0)), (profile.count - 1, SIMD3<Float>(0, 0, 1))] {
            let n = SIMD3<Float>(0, profile[k].n.y, profile[k].n.x)
            let ids = rowsFront[k].map { p in (mesh.vertex(p, o), mesh.vertex(p - n * thickness, o)) }
            for i in 0..<columns {
                let (af, ab) = ids[i], (bf, bb) = ids[i + 1]
                if k == 0 { mesh.quad("Backdrop", af, bf, bb, ab) } else { mesh.quad("Backdrop", af, ab, bb, bf) }
            }
        }
        mesh.centre()
        return mesh
    }
}
