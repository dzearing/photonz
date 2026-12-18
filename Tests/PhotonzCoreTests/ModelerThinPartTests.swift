import Foundation
@testable import PhotonzCore
import Testing

/// Parts far thinner than one step of a curve, found by the random runs
/// (`ModelerFuzzTests`).
@Suite("Parts thinner than a step of the curve")
struct ModelerThinPartTests {

    /// A round side whose top rim carries a tower as wide as a hair: rungs
    /// fanned over it covered ground outside the outline, and the face
    /// measured 2.77 cut coarsely and 2.03 cut finely.
    @Test("A round face with a hair-thin tower on its rim is cut to its own area")
    func aTowerOnTheRim() throws {
        let steps = 32
        var flat: [(Double, Double)] = []
        for k in 0...steps {
            let a = Double(k) / Double(steps) * 2 * .pi
            flat.append((a, 0))
        }
        for k in stride(from: steps, through: 0, by: -1) {
            let a = Double(k) / Double(steps) * 2 * .pi
            flat.append((a, 0.5))
            if k == 20 {
                flat.append((a - 0.001, 0.5))
                flat.append((a - 0.001, 1))
                flat.append((a - 0.004, 1))
                flat.append((a - 0.004, 0.5))
            }
        }
        func area(_ t: (Int, Int, Int)) -> Double {
            let a = flat[t.0], b = flat[t.1], c = flat[t.2]
            return abs((b.0 - a.0) * (c.1 - a.1) - (b.1 - a.1) * (c.0 - a.0)) / 2
        }
        let holds = abs(ModelerTriangulate.signedArea(flat))
        if let rungs = ModelerBody.ladder(flat) {
            #expect(abs(rungs.map(area).reduce(0, +) - holds) < 1e-6)
        }
        let c = ModelerCylinder(origin: .zero, axis: Vec3(0, 1, 0), radius: 1, outward: true)
        let body = ModelerBody()
        let loop = flat.map { c.point(angle: $0.0, height: $0.1) }
        let cut = body.cylinderTriangles(loop, on: c).map { ($0.1 - $0.0).cross($0.2 - $0.0).length / 2 }.reduce(0, +)
        #expect(abs(cut - holds) < 0.02)
    }

    /// A corner a hair inside a true circle lies outside the straight
    /// segments that stand for it, so a sound face was refused as crossing.
    @Test("A line's corner just inside a circle is no crossing")
    func aCornerJustInsideACircle() throws {
        var b = ModelerBody()
        let disc = try b.draw(.circle(centre: .zero, radius: 1), on: .plane(.ground))
        func at(_ angle: Double, _ r: Double = 1) -> Vec3 { Vec3(cos(angle) * r, 0, sin(angle) * r) }
        // Halfway between two corners of the coarse cut, 1e-4 in from the circle.
        let middle = 4.5 * 2 * .pi / 32
        try b.drawLine([at(middle - 1.2), at(middle, 1 - 1e-4), at(middle + 1.2)], on: disc)
        #expect(b.faces.count == 2)
        #expect(b.check().isEmpty)
        // A line that really leaves the disc is still told apart.
        var wrong = b
        let tip = try #require(wrong.vertices.first { abs($0.value.position.length - (1 - 1e-4)) < 1e-9 }?.key)
        wrong.vertices[tip]?.position = at(middle, 1.001)
        #expect(!wrong.check().isEmpty)
    }
}
