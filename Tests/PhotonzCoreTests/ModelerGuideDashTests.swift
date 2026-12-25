import Foundation
@testable import PhotonzCore
import Testing

/// A guide's dashes stand on the model: they were laid out from the middle of
/// the view, at a length off the camera's distance, and crawled along the
/// guide at every pan and zoom.
@Suite("Modelling view: a guide's dashes stand still on the model")
struct ModelerGuideDashTests {
    static let guide = ModelerGuide.line(through: Vec3(0.35, 2, -0.5), along: Vec3(3, 0, 0))

    /// Where each dash starts along the guide, near its own point.
    static func starts(_ target: Vec3, _ distance: Double) -> [Double] {
        guide.dashes(about: target, distance: distance).compactMap { $0.first.map { $0.x - 0.35 } }.filter { abs($0) < 2 }
    }

    @Test("A pan leaves every dash where it was")
    func pan() {
        let still = Self.starts(.zero, 5.8)
        #expect(still.count > 10)
        for x in stride(from: 0.013, through: 1.7, by: 0.117) {
            let moved = Self.starts(Vec3(x, x / 3, -x), 5.8)
            #expect(moved.count == still.count)
            #expect(zip(moved, still).allSatisfy { abs($0 - $1) < 1e-6 }, "\(x)")
        }
    }

    @Test("A zoom changes them only when it has doubled, never a little at each step")
    func zoom() {
        let lengths = stride(from: 3.0, through: 12.0, by: 0.01).map(ModelerGuide.dashLength(at:))
        #expect(Set(lengths).count <= 3)
        #expect(zip(stride(from: 3.0, through: 12.0, by: 0.01), lengths).allSatisfy { (0.7...1.42).contains($1 / ($0 * 0.012)) })
        // The longer dashes start where every other one of the shorter did.
        let short = Self.starts(.zero, 4), long = Self.starts(.zero, 8)
        #expect(long.allSatisfy { l in short.contains { abs($0 - l) < 1e-6 } })
    }

    @Test("The guide runs well past the view both ways")
    func reach() {
        let xs = Self.guide.dashes(about: Vec3(50, 0, 0), distance: 10).flatMap { $0 }.map(\.x)
        #expect((xs.min() ?? 0) < 50 - 39 && (xs.max() ?? 0) > 50 + 39)
        #expect(ModelerGuide.point(.zero).dashes(about: .zero, distance: 5).isEmpty)
    }
}
