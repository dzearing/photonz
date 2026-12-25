import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// What sparks cost a frame, judged beside the same frame without them.
@Suite("Sparks speed", .serialized)
struct SparksPerfTests {
    @Test func threeHundredSparksCostNoMoreThanHalfAFrame() throws {
        // Three bursts of a hundred and more, all alive, and a trail.
        let effects = [SparksEffect(kind: .burst, amount: 100, life: 3, fires: .times, timesMS: [1440, 1480, 1510]),
                       SparksEffect(kind: .burst, amount: 60, life: 3, fires: .times, timesMS: [1500]),
                       SparksEffect(kind: .trail)]
        let watch = RealLightStageWatch()
        let store = ImageStore()
        func time(_ document: PhotonzDocument, finished: Bool) -> Double {
            let shown = document.drawn(atTimeMS: 1560)
            let renderer = DocumentRenderer()
            renderer.finishesRealLight = finished
            return DocumentRenderer.$watchesStage.withValue(watch) {
                let start = CFAbsoluteTimeGetCurrent()
                _ = renderer.render(shown, store: store)
                return (CFAbsoluteTimeGetCurrent() - start) * 1000
            }
        }
        let with = try SparksRenderTests.document(effects), without = try SparksRenderTests.document([])
        for finished in [false, true] {
            _ = time(without, finished: finished); _ = time(with, finished: finished)
            let alive = watch.last?.scene.sparks?.streaks.filter { !$0.isTrail }.count ?? 0
            #expect(alive >= 300, "\(alive) alive")
            var plain: [Double] = [], lit: [Double] = []
            for _ in 0..<MachineSpeed.rounds(5) {
                plain.append(time(without, finished: finished))
                lit.append(time(with, finished: finished))
            }
            let a = try #require(MachineSpeed.median(of: plain)), b = try #require(MachineSpeed.median(of: lit))
            print(String(format: "[sparks] %@ frame: %.1f ms without, %.1f ms with %d sparks, %.2f times", finished ? "finished" : "canvas", a, b, alive, b / a))
            if MachineSpeed.isGating { #expect(b <= a * 1.5, "\(a) ms without, \(b) ms with") }
        }
    }
}
