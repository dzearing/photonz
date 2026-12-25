import Foundation
@testable import PhotonzCore
import Testing

/// `ModelerCornerGrid` answers what asking every corner answers.
@Suite("Modeler: corners found by where they are")
struct ModelerCornerGridTests {

    @Test("The lowest corner on a line is the one a look at every corner finds, for flat, deep, long and tiny sets", arguments: 0..<24)
    func sameAsAll(_ seed: Int) {
        var g = ComboRandom(seed: UInt64(seed))
        func unit() -> Double { Double(g.next() % 9) / 8 }
        let scale = [Vec3(4, 0, 4), Vec3(3, 3, 3), Vec3(100, 0.1, 0.1), Vec3(1e-4, 1e-4, 1e-4)][seed % 4]
        let n = [1, 2, 30, 300][(seed / 4) % 4]
        let corners = (0..<n).map { ($0 * 3 + 1, Vec3(unit() * scale.x, unit() * scale.y, unit() * scale.z)) }.shuffled(using: &g)
        let grid = ModelerCornerGrid(corners)
        var found = 0
        for _ in 0..<200 {
            let a = corners[Int(g.next() % UInt64(n))].1
            let b = g.next() % 5 == 0 ? a * 1.5 + Vec3(0.3, -0.2, 0.1) : corners[Int(g.next() % UInt64(n))].1
            let ab = b - a, len2 = ab.dot(ab)
            guard len2 > 0 else { continue }
            func on(_ p: Vec3) -> Bool {
                let t = (p - a).dot(ab) / len2
                return t > 1e-6 && t < 1 - 1e-6 && (p - (a + ab * t)).length <= 1e-9
            }
            let all = corners.filter { on($0.1) }.map(\.0).min()
            #expect(grid.lowest(near: a, b, within: 2e-9, { _, p in on(p) }) == all)
            if all != nil { found += 1 }
        }
        if n == 300 { #expect(found > 10) }
    }

    @Test("No corners, no answer")
    func empty() {
        #expect(ModelerCornerGrid([]).lowest(near: .zero, Vec3(1, 1, 1), within: 1) { _, _ in true } == nil)
    }
}
