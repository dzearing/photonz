import CoreGraphics
import Foundation
import PhotonzCore
@testable import PhotonzMedia
import Testing

/// A film whose pictures are slow to make (a set under a real light, about a
/// second a frame at 720p) is written once and weighed as it landed, instead
/// of weighed first by writing stretches of it: the weigh wrote 14 of a 30
/// second reel's seconds before the file itself, eight minutes of a 27 minute
/// export (task `a-30-second-reel-lit-by-real-light-with-glass-in`,
/// 2026-12-13). One that lands over its budget is written again from itself,
/// held to it, which takes seconds and draws nothing.
@Suite("An export of slow pictures, weighed as it lands", .serialized)
struct SlowPicturesExportTests {

    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        func tick() { lock.withLock { n += 1 } }
        var count: Int { lock.withLock { n } }
    }

    static func counted(_ frames: @escaping DocumentMovieWriter.FrameSource,
                        _ counter: Counter) -> DocumentMovieWriter.FrameSource {
        { ms in counter.tick(); return await frames(ms) }
    }

    static func bytes(_ url: URL) -> Int {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    }

    /// Text scrolling at 300 pixels a second at Standard, which unheld lands
    /// about a fifth over its budget (`VideoExportSample.holdAbove`): each
    /// picture is drawn once, and the file still lands at its budget.
    @Test func eachPictureIsDrawnOnceAndABusyFilmStillLandsAtItsBudget() async throws {
        let plan = DocumentVideoExport.plan(durationMS: 4000, canvasSize: CGSize(width: 1280, height: 720),
                                            format: .mp4, quality: .standard)
        let budget = Int(Double(plan.videoBitsPerSecond) * Double(plan.durationMS) / 8000)
        #expect(budget > 0)
        let drawn = Counter()
        let frames = Self.counted(VideoExportBudgetTests.scrollingFrames(size: plan.size, pixelsPerSecond: 300),
                                  drawn)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("slow-pictures-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        try await DocumentMovieWriter.write(plan: plan, mix: [], soundURLs: [:], to: url,
                                            pictures: .images(frames), slowPictures: true)
        #expect(drawn.count == plan.frameCount, "drawn \(drawn.count) times for \(plan.frameCount) frames")
        let landed = Self.bytes(url)
        print("[slow pictures] landed \(landed) against a budget of \(budget)")
        #expect(Double(landed) <= Double(budget) * 1.08, "landed \(landed) against \(budget)")
    }

    /// A calm film under its budget is the file as first written.
    @Test func aCalmFilmIsWrittenOnce() async throws {
        let plan = DocumentVideoExport.plan(durationMS: 3000, canvasSize: CGSize(width: 640, height: 360),
                                            format: .mp4, quality: .high)
        let drawn = Counter()
        let frames = Self.counted(VideoExportBudgetTests.scrollingFrames(size: plan.size, pixelsPerSecond: 0),
                                  drawn)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("slow-calm-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        try await DocumentMovieWriter.write(plan: plan, mix: [], soundURLs: [:], to: url,
                                            pictures: .images(frames), slowPictures: true)
        #expect(drawn.count == plan.frameCount)
        #expect(Self.bytes(url) > 0)
    }
}
