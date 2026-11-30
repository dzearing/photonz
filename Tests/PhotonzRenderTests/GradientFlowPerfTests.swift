import CoreGraphics
import Foundation
import PhotonzCore
import PhotonzRender
import Testing

/// Words whose colours flow are drawn again on every frame they are up
/// (`TextColorFlow.swift`), where words that held still were drawn once. The
/// Gradient Word title's words at 1080p have to fit that inside a small share
/// of a 60 fps frame.
@Suite("Flowing colours cost", .serialized)
struct GradientFlowPerfTests {

    /// 0.81 ms a frame on the calibration machine (2026-11-30), a twentieth
    /// of a 60 fps frame: the same draw the wash paid for 1.6 s before, now
    /// paid for as long as the title is up. Twice that crosses the budget.
    @Test func drawingFlowingWordsFitsInAFrame() throws {
        let page = BuiltInTitle.gradientWord.layer(in: CGSize(width: 1920, height: 1080))
        let words = try #require(page.selfAndDescendants.first { $0.name == "Title" })
        var text = try #require(words.text)
        let size = words.frame.size
        _ = TextRasterizer.rasterize(text, size: size, scale: 1)
        var shift = 0.0
        let reading = PerfClock.calibrated(rounds: 15, rulerRounds: 3) { _ in
            shift += 0.013
            text.fillShift = shift.truncatingRemainder(dividingBy: 1)
            _ = TextRasterizer.rasterize(text, size: size, scale: 1)
        }
        let each = MachineSpeed.median(of: reading.subject) ?? .infinity
        print("[perf] Gradient Word's flowing words at 1080p: \(String(format: "%.2f", each))ms per frame")
        PerfClock.check("Gradient Word's flowing words at 1080p", ms: reading.medianMS, rulerMS: reading.rulerMS,
                        baselineMS: 1, tolerance: 2)
    }
}
