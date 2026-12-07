import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// Glass under real light (`real-light-a-scene-rendered-by-modelled-light-
/// wi`, its glass item): a pane bends what is seen through it, and a glass
/// ball gathers light into a bright patch on the floor that moves with the
/// light. Every place measured is worked out in 3D (Snell's law, the line
/// from the light through the ball) and projected with the scene's camera.
@Suite("Real light, glass", .serialized)
struct LightTransportGlassTests {

    typealias Shot = LightTransportMeasureTests.Shot
    static let size = LightTransportMeasureTests.size

    static func shot(_ scene: LitScene) throws -> Shot {
        try LightTransportMeasureTests.shot(scene)
    }

    // MARK: A straight edge seen through glass is shifted

    /// Where the dark post's middle is along row `y`: halfway between its
    /// two edges, each found where the row crosses halfway from the post's
    /// dark to the wall's light, to a fraction of a pixel.
    static func postMiddle(_ shot: Shot, row y: Int, near x: Double) -> Double? {
        let row = shot.row(y)
        let lo = max(Int(x) - 70, 1), hi = min(Int(x) + 70, row.count - 2)
        guard lo < hi else { return nil }
        let window = row[lo...hi]
        guard let darkest = window.indices.min(by: { row[$0] < row[$1] }),
              let light = window.max(), let dark = window.min(), light > dark * 3 else { return nil }
        let mid = (light + dark) / 2
        func crossing(step: Int) -> Double? {
            var i = darkest
            while i + step >= lo && i + step <= hi {
                let a = row[i], b = row[i + step]
                if a < mid && b >= mid { return Double(i) + Double(step) * (mid - a) / (b - a) }
                i += step
            }
            return nil
        }
        guard let left = crossing(step: -1), let right = crossing(step: 1) else { return nil }
        return (left + right) / 2
    }

    @Test func aStraightEdgeSeenThroughAPaneIsShiftedByThePredictedAmount() throws {
        let scene = LitStudio.paneScene()
        let shot = try Self.shot(scene)
        let camera = scene.camera
        let postFront = -1.05
        let above = try #require(camera.project(Vec3(0, 1.6, postFront), in: Self.size))
        let clearMiddle = Self.postMiddle(shot, row: Int(above.y), near: above.x)
        if clearMiddle == nil {
            let r = shot.row(Int(above.y))
            print("[light] glass: row \(Int(above.y)) near \(Int(above.x)):",
                  stride(from: max(Int(above.x) - 140, 0), to: min(Int(above.x) + 140, r.count), by: 10)
                    .map { String(format: "%.3f", r[$0]) }.joined(separator: " "))
        }
        let clear = try #require(clearMiddle, "no post above the pane")
        // A sideways shift at the post is seen from the eye at the post's depth.
        let depth = camera.position.z - postFront
        let pixelsPerMetre = Double(Self.size.height) / (2 * depth * tan(camera.fieldOfView * .pi / 360))
        let predicted = LitGlass.sidewaysShift(thickness: LitStudio.paneThickness, tiltDegrees: LitStudio.paneTilt)
            * pixelsPerMetre
        var shifts: [Double] = []
        for y in [0.45, 0.6, 0.75] {
            let at = try #require(camera.project(Vec3(0, y, postFront), in: Self.size))
            let seen = try #require(Self.postMiddle(shot, row: Int(at.y), near: at.x), "no post through the pane at \(y)")
            shifts.append(seen - clear)
        }
        print(String(format: "[light] glass: post shifted %.1f, %.1f, %.1f px through the pane, predicted %.1f",
                     shifts[0], shifts[1], shifts[2], predicted))
        for s in shifts {
            #expect(abs(abs(s) - predicted) <= predicted * 0.2,
                    "shifted \(s) px, predicted \(predicted) px")
        }
        // A flat pane shifts a straight edge evenly: it stays straight.
        let spread = (shifts.max() ?? 0) - (shifts.min() ?? 0)
        #expect(spread < 2, "the edge through the pane bends: shifts \(shifts)")
        // Square on, the pane shifts nothing.
        let flat = try Self.shot(LitStudio.paneScene(tilt: 0))
        let atMid = try #require(camera.project(Vec3(0, 0.6, postFront), in: Self.size))
        let flatSeen = try #require(Self.postMiddle(flat, row: Int(atMid.y), near: atMid.x))
        let flatClear = try #require(Self.postMiddle(flat, row: Int(above.y), near: above.x))
        #expect(abs(flatSeen - flatClear) < 1.5, "a square-on pane shifted the post \(flatSeen - flatClear) px")
    }

    // MARK: A glass ball throws a bright patch that moves with the light

    struct Patch {
        var peak: Double
        var lit: Double
        /// The patch's middle on the floor.
        var centre: Vec3
        /// Where the line from the light through the ball's middle meets the floor.
        var predicted: Vec3
        /// How far the middle is from the floor line the light, the ball and
        /// the patch share, and along it from the ball's foot.
        var offLine: Double
        var along: Double
    }

    /// The bright patch near where the line from the light through the
    /// ball's middle meets the floor, and the light on the floor beside the
    /// ball's shadow. Ball, light and floor are mirror images of themselves
    /// across the upright plane through the light and the ball's middle, so
    /// the patch's middle has to lie on the line that plane draws on the
    /// floor, beyond the ball from the light.
    static func patch(lightX: Double) throws -> Patch {
        let scene = LitStudio.ballScene(lightX: lightX)
        let shot = try Self.shot(scene)
        let light = LitStudio.ballLight(x: lightX)
        let floor = LitPlane(point: .zero, normal: Vec3(0, 1, 0))
        let onFloor = try #require(light.shadow(of: LitStudio.ballCentre, on: floor))
        let predicted = try #require(scene.camera.project(onFloor, in: Self.size))
        let foot = Vec3(LitStudio.ballCentre.x, 0, LitStudio.ballCentre.z)
        let away = Vec3(foot.x - light.position.x, 0, foot.z - light.position.z).normalized
        let side = Vec3(-away.z, 0, away.x)
        let litPoint = try #require(scene.camera.project(onFloor + side * 0.7, in: Self.size))
        let lit = shot.mean(litPoint, radius: 4)
        var peak = 0.0
        var sx = 0.0, sy = 0.0, sw = 0.0
        let reach = 60
        for dy in stride(from: -reach, through: reach, by: 1) {
            for dx in stride(from: -reach, through: reach, by: 1) {
                let p = CGPoint(x: predicted.x + CGFloat(dx), y: predicted.y + CGFloat(dy))
                guard p.x >= 0, p.y >= 0, Int(p.x) < shot.width, Int(p.y) < shot.height else { continue }
                let v = Double(shot.linear[Int(p.y) * shot.width + Int(p.x)])
                if v > lit * 1.5 { let w = v - lit * 1.5; sx += Double(p.x) * w; sy += Double(p.y) * w; sw += w }
                if dx % 2 == 0 && dy % 2 == 0 { peak = max(peak, shot.mean(p, radius: 2)) }
            }
        }
        try #require(sw > 0, "no patch brighter than the lit floor near where it should be")
        // The patch's middle on screen, back onto the floor.
        let ray = scene.camera.ray(through: CGPoint(x: sx / sw, y: sy / sw), in: Self.size)
        let eye = scene.camera.position
        let centre = eye + ray * (-eye.y / ray.y)
        let rel = centre - foot
        return Patch(peak: peak, lit: lit, centre: centre, predicted: onFloor,
                     offLine: abs(rel.dot(side)), along: rel.dot(away))
    }

    @Test func aGlassBallGathersLightIntoAPatchBrighterThanTheLitFloorThatMovesWithTheLight() throws {
        let a = try Self.patch(lightX: -2.2)
        let b = try Self.patch(lightX: -1.6)
        for (name, p) in [("light at -2.2", a), ("light at -1.6", b)] {
            let predictedAlong = (p.predicted - Vec3(0, 0, 0)).length
            print(String(format: "[light] glass, %@: patch peak %.3f, lit floor %.3f (%.1f times); middle %.3f m off the light's line, %.3f m from the ball's foot along it (the line through the ball's middle lands %.3f m out)",
                         name, p.peak, p.lit, p.peak / max(p.lit, 1e-6), p.offLine, p.along, predictedAlong))
            #expect(p.peak >= p.lit * 2, "\(name): the patch is only \(p.peak / max(p.lit, 1e-6)) times the lit floor")
            #expect(p.offLine <= 0.02, "\(name): the patch is \(p.offLine) m off the line the light and ball share")
            #expect(p.along > LitStudio.ballRadius * 0.8 && abs(p.along - predictedAlong) <= predictedAlong * 0.3,
                    "\(name): the patch is \(p.along) m from the ball's foot, the light's line lands \(predictedAlong) m out")
        }
        // The light moved toward the ball and higher over it: the patch
        // comes in toward the ball's foot and turns with the light's line.
        let moved = (b.centre - a.centre).length
        print(String(format: "[light] glass: the patch moved %.3f m on the floor; the light's line moved %.3f m",
                     moved, (b.predicted - a.predicted).length))
        #expect(b.along < a.along - 0.05)
        #expect(abs(moved - (b.predicted - a.predicted).length) <= max(0.04, (b.predicted - a.predicted).length * 0.35))
    }

    @Test func aBallOfStoneThrowsNoPatch() throws {
        // The same ball, not glass: its shadow is dark where the glass one's
        // patch is, so the patch is the glass's doing.
        var scene = LitStudio.ballScene()
        if let i = scene.solids.firstIndex(where: { $0.name == "Ball" }) {
            scene.solids[i].material = LitMaterial(colorHex: "#B9B2A8", roughness: 0.8)
        }
        let shot = try Self.shot(scene)
        let light = LitStudio.ballLight(x: -2.2)
        let onFloor = try #require(light.shadow(of: LitStudio.ballCentre,
                                                on: LitPlane(point: .zero, normal: Vec3(0, 1, 0))))
        let at = try #require(scene.camera.project(onFloor, in: Self.size))
        let glass = try Self.patch(lightX: -2.2)
        let dark = shot.mean(at, radius: 3)
        print(String(format: "[light] glass: stone ball's shadow %.4f against the glass patch %.3f", dark, glass.peak))
        #expect(dark < glass.lit * 0.5)
    }
}
