import Foundation

// MARK: - Cloth dropped over a block
//
// A square sheet let fall over a plinth, a block or a ball and left to
// settle: a grid of points held at their spacing (and loosely against
// bending), pulled down, kept out of what is under them and off the floor,
// with friction where they touch. The sheet cannot shrink across itself, so
// where it has more cloth than room it buckles into folds, as cloth does.
// Steady: the same numbers always fall the same way; `seed` turns and
// nudges the sheet as it is dropped, so another seed is another fall.

enum ClothDrape {

    /// Points across the sheet while it falls. The finished sheet is then
    /// smoothed to the detail asked for.
    static let simulated = 40
    static let steps = 220
    static let passes = 4
    static let thickness: Float = 0.008

    /// The cloth over its support, both in one mesh: Cloth and Under. The
    /// support is a unit wide with its foot on y 0.
    static func mesh(_ b: SolidPrimitive.Bounded, detail: PrimitiveMesh.Detail) -> PrimitiveMesh {
        let key = Key(support: b.drapeOver, height: b.height, roundness: b.roundness, seed: b.seed)
        let sheet = memo.sheet(for: key) { simulate(key) }
        var mesh = PrimitiveMesh.shell(smoothed(sheet, times: detail == .fine ? 2 : 1),
                                       thickness: thickness, surface: "Cloth")
        var under = support(key, detail: detail)
        under.surfaces = under.surfaces.map { PrimitiveMesh.Surface(name: "Under", indices: $0.indices) }
        mesh.append(under)
        return mesh
    }

    struct Key: Hashable, Sendable {
        var support: DrapeSupport
        var height: Double
        var roundness: Double
        var seed: Int

        var supportHeight: Float { support == .sphere ? 1 : Float(height) }
        var bevel: Float { Float(roundness) * min(0.5, supportHeight / 2) }
    }

    /// The support as a solid, its foot on y 0.
    static func support(_ key: Key, detail: PrimitiveMesh.Detail) -> PrimitiveMesh {
        var mesh: PrimitiveMesh
        switch key.support {
        case .cylinder:
            mesh = PrimitiveMesh.lathe(PrimitiveMesh.plinthProfile(height: key.supportHeight, bevel: key.bevel,
                                                                   detail: detail), detail: detail)
        case .box:
            mesh = PrimitiveMesh.roundedBox(size: SIMD3(1, key.supportHeight, 1), radius: key.bevel, detail: detail,
                                            top: nil, rest: "Under")
            mesh.translate(SIMD3(0, key.supportHeight / 2, 0))
        case .sphere:
            mesh = PrimitiveMesh.lathe(PrimitiveMesh.sphereProfile(detail), detail: detail)
            mesh.translate(SIMD3(0, 0.5, 0))
        }
        return mesh
    }

    /// How far `p` is outside the support (negative inside).
    static func distance(_ p: SIMD3<Float>, _ key: Key) -> Float {
        let h = key.supportHeight, r = key.bevel
        switch key.support {
        case .cylinder:
            let dx = (p.x * p.x + p.z * p.z).squareRoot() - (0.5 - r)
            let dy = abs(p.y - h / 2) - (h / 2 - r)
            let outside = SIMD2(max(dx, 0), max(dy, 0))
            return min(max(dx, dy), 0) + (outside.x * outside.x + outside.y * outside.y).squareRoot() - r
        case .box:
            let q = SIMD3(abs(p.x) - (0.5 - r), abs(p.y - h / 2) - (h / 2 - r), abs(p.z) - (0.5 - r))
            let outside = SIMD3(max(q.x, 0), max(q.y, 0), max(q.z, 0))
            return meshLength(outside) + min(max(q.x, max(q.y, q.z)), 0) - r
        case .sphere:
            return meshLength(p - SIMD3(0, 0.5, 0)) - 0.5
        }
    }

    static func gradient(_ p: SIMD3<Float>, _ key: Key) -> SIMD3<Float> {
        let e: Float = 1e-3
        let g = SIMD3(distance(p + SIMD3(e, 0, 0), key) - distance(p - SIMD3(e, 0, 0), key),
                      distance(p + SIMD3(0, e, 0), key) - distance(p - SIMD3(0, e, 0), key),
                      distance(p + SIMD3(0, 0, e), key) - distance(p - SIMD3(0, 0, e), key))
        return meshNormalized(g)
    }

    /// The sheet let fall: rows of points.
    static func simulate(_ key: Key) -> [[SIMD3<Float>]] {
        let n = simulated
        let h = key.supportHeight
        // Big enough to fall past the edge most of the way to the floor.
        let side = 1 + 2 * max(h, 0.35) * 0.95
        let spacing = side / Float(n - 1)
        let turn = (12 + PrimitiveMesh.hash01(key.seed * 31 + 7) * 50) * .pi / 180
        let nudge = SIMD2(0.07 * (PrimitiveMesh.hash01(key.seed * 17 + 3) - 0.5),
                          0.07 * (PrimitiveMesh.hash01(key.seed * 23 + 11) - 0.5))
        let (s, c) = (sin(turn), cos(turn))
        var p = [SIMD3<Float>](repeating: .zero, count: n * n)
        for j in 0..<n {
            for i in 0..<n {
                let u = Float(i) * spacing - side / 2, v = Float(j) * spacing - side / 2
                let lift = 0.002 * PrimitiveMesh.hash01(key.seed * 1009 + j * n + i)
                p[j * n + i] = SIMD3(u * c - v * s + nudge.x, h + thickness * 2 + lift, u * s + v * c + nudge.y)
            }
        }
        var previous = p
        // Links: along, across and both diagonals, and every second point
        // along and across, held loosely, for a cloth's slight stiffness.
        struct Link { var a: Int32; var b: Int32; var rest: Float; var stiffness: Float }
        var links: [Link] = []
        func link(_ i0: Int, _ j0: Int, _ i1: Int, _ j1: Int, _ stiffness: Float) {
            guard i1 >= 0, i1 < n, j1 < n else { return }
            let a = j0 * n + i0, b = j1 * n + i1
            links.append(Link(a: Int32(a), b: Int32(b), rest: meshLength(p[a] - p[b]), stiffness: stiffness))
        }
        for j in 0..<n {
            for i in 0..<n {
                link(i, j, i + 1, j, 1)
                link(i, j, i, j + 1, 1)
                link(i, j, i + 1, j + 1, 0.7)
                link(i, j, i - 1, j + 1, 0.7)
                link(i, j, i + 2, j, 0.12)
                link(i, j, i, j + 2, 0.12)
            }
        }
        let gravity = SIMD3<Float>(0, -0.0011, 0)
        let floor = thickness
        for _ in 0..<steps {
            for k in p.indices {
                let now = p[k]
                p[k] = now + (now - previous[k]) * 0.985 + gravity
                previous[k] = now
            }
            for _ in 0..<passes {
                for l in links {
                    let a = Int(l.a), b = Int(l.b)
                    let d = p[b] - p[a]
                    let length = meshLength(d)
                    guard length > 1e-9 else { continue }
                    let fix = d * ((length - l.rest) / length * 0.5 * l.stiffness)
                    p[a] += fix
                    p[b] -= fix
                }
                for k in p.indices {
                    let gap = distance(p[k], key) - thickness
                    if gap < 0 {
                        p[k] -= gradient(p[k], key) * gap
                        // Friction: what touches mostly stops sliding.
                        previous[k] = p[k] - (p[k] - previous[k]) * 0.25
                    }
                    if p[k].y < floor {
                        p[k].y = floor
                        previous[k] = p[k] - (p[k] - previous[k]) * 0.1
                    }
                }
            }
        }
        return (0..<n).map { j in Array(p[(j * n)..<(j * n + n)]) }
    }

    /// The sheet with a point put between every two, by a smooth curve
    /// through its neighbours, `times` over.
    static func smoothed(_ grid: [[SIMD3<Float>]], times: Int) -> [[SIMD3<Float>]] {
        var g = grid
        for _ in 0..<max(times, 0) { g = doubled(g) }
        return g
    }

    static func doubled(_ grid: [[SIMD3<Float>]]) -> [[SIMD3<Float>]] {
        func line(_ points: [SIMD3<Float>]) -> [SIMD3<Float>] {
            guard points.count >= 2 else { return points }
            var out: [SIMD3<Float>] = []
            for i in 0..<(points.count - 1) {
                let p0 = points[max(i - 1, 0)], p1 = points[i], p2 = points[i + 1], p3 = points[min(i + 2, points.count - 1)]
                out.append(p1)
                // Catmull-Rom at the middle.
                out.append((p1 + p2) * 0.5625 - (p0 + p3) * 0.0625)
            }
            out.append(points[points.count - 1])
            return out
        }
        let rows = grid.map(line)
        guard let width = rows.first?.count else { return grid }
        var columns: [[SIMD3<Float>]] = []
        for i in 0..<width { columns.append(line(rows.map { $0[i] })) }
        return (0..<(columns.first?.count ?? 0)).map { j in columns.map { $0[j] } }
    }

    // MARK: Memo

    /// Falls already worked out, so a layer drawn again does not drop its
    /// cloth again. Few: each is a few thousand points.
    final class Memo: @unchecked Sendable {
        private let lock = NSLock()
        private var sheets: [Key: [[SIMD3<Float>]]] = [:]
        private var order: [Key] = []

        func sheet(for key: Key, make: () -> [[SIMD3<Float>]]) -> [[SIMD3<Float>]] {
            lock.lock()
            if let hit = sheets[key] { lock.unlock(); return hit }
            lock.unlock()
            let made = make()
            lock.lock()
            sheets[key] = made
            order.append(key)
            while order.count > 12 { sheets[order.removeFirst()] = nil }
            lock.unlock()
            return made
        }
    }

    static let memo = Memo()
}
