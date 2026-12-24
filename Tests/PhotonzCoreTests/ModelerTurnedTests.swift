import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// A sculpt lands on the picture the way it was looked at.
@Suite("A sculpt lands as it was seen")
struct ModelerTurnedTests {
    private let canvas = CGSize(width: 1920, height: 1080)
    private let bounds = (Vec3(-0.5, 0, -1.5), Vec3(0.5, 1, 1.5))
    private let frame = CGRect(x: 760, y: 340, width: 400, height: 400)

    private func from(_ yaw: Double) -> ModelerCamera { ModelerCamera(target: .zero, yaw: yaw, pitch: 0.4, distance: 10) }

    @Test("Each point stands across the picture where the view had it", arguments: [0.6, -0.8, .pi / 2, 2.5])
    func across(_ yaw: Double) throws {
        let way = try #require(ModelerPlacement.turned(frame, bounds: bounds, seenFrom: from(yaw), in: canvas))
        let a = way.degrees * .pi / 180, right = from(yaw).right
        for p in [Vec3(0.5, 0, 0), Vec3(0, 0, 1.5), Vec3(0.3, 0, -1)] {
            // As `PosedSolid` swings a point.
            #expect(abs(p.x * cos(a) + p.z * sin(a) - p.dot(right)) < 0.02)
        }
    }

    @Test("From the front nothing turns, and a long one seen from the side still fits")
    func fits() throws {
        #expect(ModelerPlacement.turned(frame, bounds: bounds, seenFrom: from(0.02), in: canvas) == nil)
        #expect(try #require(ModelerPlacement.turned(frame, bounds: bounds, seenFrom: from(0.6), in: canvas)).frame == frame, "there is room")
        let big = CGRect(x: 560, y: 140, width: 800, height: 800)
        let way = try #require(ModelerPlacement.turned(big, bounds: bounds, seenFrom: from(.pi / 2), in: canvas))
        #expect(way.frame.width * 3 < canvas.width && abs(way.frame.width - way.frame.height) < 2 && abs(way.frame.midX - 960) < 1)
    }
}
