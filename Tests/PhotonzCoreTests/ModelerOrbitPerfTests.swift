import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// Orbiting the modelling view at the display's rate
/// (`orbiting-a-model-is-a-true-120-fps-on-a-promotio`). A camera move is
/// the camera's own arithmetic and the four headers' titles worked out
/// again, nothing more: the model, the panel and Layers are not touched.
/// On 2026-12-17, before that, each move also ran the whole session's
/// observation, and the SwiftUI pass it set off held the main thread for
/// most of a frame: a mouse orbit of a rounded cube reached the screen at
/// about 65 moves a second on a 120 Hz display. Read against the CPU ruler
/// (`CPUYardstick`), so a busy machine does not turn it red.
/// Budget from half a microsecond, read on 2026-12-24 compiled optimised.
@Suite("Orbit speed", .serialized)
struct ModelerOrbitPerfTests {

    @Test("A camera move with its headers' titles costs microseconds, a 120 Hz frame being 8.3 ms")
    func cameraMove() {
        var camera = ModelerCamera.start
        let view = ModelerViewSettings()
        let size = CGSize(width: 1800, height: 1200)
        let model = UUID()
        var titles: [String] = []
        var k = 0
        let moveMS = CPUYardstick.calibratedMS(rounds: 5) {
            for _ in 0..<100 {
                k += 1
                switch k % 3 {
                case 0: camera.orbit(by: 3, 1, about: Vec3(0, 1, 0))
                case 1: camera.pan(by: 2, -1, in: size)
                default: camera.zoom(by: k % 2 == 0 ? 0.99 : 1.01, toward: CGPoint(x: 700, y: 500), in: size)
                }
                titles = (0..<ModelerViewSettings.paneCount).map { _ in view.title(of: camera, for: model) }
            }
        } / 100
        #expect(titles.count == ModelerViewSettings.paneCount)
        print("Orbit speed: a camera move and its titles \(String(format: "%.4f", moveMS)) ms")
        if PerfGate.isOn {
            #expect(moveMS < 0.005, "a camera move took \(moveMS) ms")
        }
    }

    /// Every move of the hand (orbit, pan, zoom, the view cube's drag, a
    /// fly-to's steps) goes through the controller's camera-only path,
    /// never through a change of the whole session, which every view of
    /// the session watches.
    @Test("Every hand camera move in the modelling view takes the camera-only path")
    func cameraOnlyPath() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let folder = root.appendingPathComponent("Sources/Photonz/Modeler")
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".swift") }
        #expect(!files.isEmpty)
        var offenders: [String] = []
        for file in files {
            let text = try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)
            for (n, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                for move in ["orbit(", "pan(", "zoom(", "zoomDrag(", "camera = ModelerCamera.blend"]
                where line.contains("change {") && line.contains("$0.camera.\(move)") || line.contains("change { $0.\(move)") {
                    offenders.append("\(file):\(n + 1)")
                }
            }
        }
        #expect(offenders.isEmpty, "camera moves through change: \(offenders)")
        let scene = try String(contentsOf: folder.appendingPathComponent("ModelerSceneView.swift"), encoding: .utf8)
        #expect(scene.contains("controller.moveCamera"))
    }
}
