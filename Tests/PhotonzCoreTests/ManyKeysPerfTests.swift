import Foundation
@testable import PhotonzCore
import Testing

/// Writing a long run of keys, each with its own curve, in one call: a motion
/// worked out frame by frame (a spring, a flight along a path) laid on one
/// value. Until 2026-12-18 every key re-sorted every key of the motion once
/// for each stretch it has, so 900 keys on one value took over a minute in
/// the app. Read against the CPU ruler (`CPUYardstick`).
@Suite("Many keys speed", .serialized)
struct ManyKeysPerfTests {

    @Test("300 keys with a curve each land on one value in under 400 ms, every stretch on its own curve")
    func manyKeys() throws {
        let part = UUID()
        let curves: [EasingCurve] = [.linear, .easeIn, .easeOut, .easeInOut]
        var keys: [(atMS: Int, value: Double, curve: EasingCurve?)] = []
        for index in 0..<300 { keys.append((atMS: index * 33, value: Double((index * 37) % 101), curve: curves[index % 4])) }
        var made = ModeledSolid(body: ModelRef(fileExtension: "pzsolid"))
        let ms = CPUYardstick.calibratedMS(rounds: 3) {
            made = ModeledSolid(body: ModelRef(fileExtension: "pzsolid"))
            made.settingPartKeys(part, .moveX, keys)
        }
        let motion = try #require(made.partMotion(part, .moveX))
        #expect(motion.keyframes.count == 300)
        for index in 0..<299 { #expect(motion.stretchCurve(index) == curves[index % 4], "stretch \(index)") }
        print("Many keys speed: 300 keys on one value \(String(format: "%.0f", ms)) ms")
        if PerfGate.isOn { #expect(ms < 400, "300 keys \(ms) ms") }
    }
}
