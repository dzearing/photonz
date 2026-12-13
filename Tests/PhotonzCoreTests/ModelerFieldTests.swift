import Foundation
import Testing
@testable import PhotonzCore

/// The kernel spike the modeler task asked for: two cylinders crossing at
/// right angles, joined, and the edge where they meet rounded. The result
/// must be one closed skin with no slivers, and the rounding must be a true
/// round of the radius asked for.
struct ModelerFieldTests {

    static let radius = 0.5
    static let fillet = 0.15
    static let crossing = ModelerField.union(
        .cylinder(centre: .zero, axis: Vec3(1, 0, 0), radius: radius, length: 3),
        .cylinder(centre: .zero, axis: Vec3(0, 0, 1), radius: radius, length: 3),
        round: fillet)

    @Test("Two crossing cylinders, joined with the meeting edge rounded, make one closed skin with no slivers")
    func crossingCylindersFilletedAreWatertight() {
        let cell = 0.03
        let bounds = LitBounds(min: Vec3(-1.6, -0.7, -1.6), max: Vec3(1.6, 0.7, 1.6))
        let skin = Self.crossing.mesh(bounds: bounds, cell: cell)
        let report = ModelerSkinReport(positions: skin.positions, triangles: skin.triangles, field: Self.crossing, sliverAngle: 5)
        print("[modeler-spike] crossing cylinders r \(Self.radius), fillet \(Self.fillet), cell \(cell): \(report.triangles) triangles, "
              + "open or tangled edges \(report.openOrTangledEdges), slivers under 5 deg \(report.slivers), "
              + "smallest angle \(report.smallestAngle), largest stray \(report.largestStray), volume \(report.volume)")
        #expect(report.openOrTangledEdges == 0)
        #expect(report.volume > 0)
        // Everywhere the skin is within half a cell of the true surface (the
        // sharp rims of the end caps are where it strays most: a known cost of
        // surface nets, which round a sharp edge to the size of a cell).
        #expect(report.largestStray < cell * 0.5)
        // No slivers where the rounding is.
        let rounded = skin.triangles.filter { t in
            let c = (skin.positions[t.0] + skin.positions[t.1] + skin.positions[t.2]) / 3
            return Self.inFillet(c)
        }
        let roundedReport = ModelerSkinReport(positions: skin.positions, triangles: rounded, field: Self.crossing, sliverAngle: 5)
        print("[modeler-spike] fillet band: \(roundedReport.triangles) triangles, slivers under 5 deg \(roundedReport.slivers), smallest angle \(roundedReport.smallestAngle), largest stray \(roundedReport.largestStray)")
        #expect(roundedReport.triangles > 100)
        // On the rounding itself the skin lies on the true surface to a small
        // part of a cell.
        #expect(roundedReport.largestStray < cell * 0.1)
        #expect(roundedReport.slivers == 0)
    }

    /// Whether a point on the skin is on the rounding: near both cylinders but
    /// on neither.
    static func inFillet(_ p: Vec3) -> Bool {
        let a = (Vec3(0, p.y, p.z)).length - radius
        let b = (Vec3(p.x, p.y, 0)).length - radius
        return a > 0.01 && b > 0.01 && a < fillet && b < fillet
    }

    @Test("The rounding is a true round: across the crease it keeps the radius asked for")
    func theRoundingKeepsItsRadius() {
        // In the plane y = 0 the two cylinders' sides are the lines |z| = r and
        // |x| = r; the rounded crease between them is a quarter circle of the
        // fillet radius whose centre sits at (r + f, 0, r + f).
        let c = Vec3(Self.radius + Self.fillet, 0, Self.radius + Self.fillet)
        for i in 0...8 {
            let t = Double(i) / 8 * .pi / 2
            let p = c - Vec3(cos(t), 0, sin(t)) * Self.fillet
            #expect(abs(Self.crossing.distance(p)) < 1e-12)
        }
    }

    @Test("Without the rounding the join meets in a sharp crease, so the rounding is doing the work")
    func withoutRoundingTheCreaseIsSharp() {
        let sharp = ModelerField.union(
            .cylinder(centre: .zero, axis: Vec3(1, 0, 0), radius: Self.radius, length: 3),
            .cylinder(centre: .zero, axis: Vec3(0, 0, 1), radius: Self.radius, length: 3),
            round: 0)
        let crease = Vec3(Self.radius, 0, Self.radius)
        #expect(abs(sharp.distance(crease)) < 1e-12)
        #expect(Self.crossing.distance(crease) < -0.01)
    }
}
