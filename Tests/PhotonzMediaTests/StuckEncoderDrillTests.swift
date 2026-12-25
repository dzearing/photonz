import AVFoundation
import Foundation
import Testing
@testable import PhotonzMedia

/// Not a check of the app: a drill for `Scripts/test.sh`, which restarts the
/// Mac's video encoder helper on a GitHub runner when it stops answering.
///
/// In runs 51824744222 and 51834998154 (2026-12-25) every request for an
/// encoder was waiting for good on a helper (`VTEncoderXPCService`) that had
/// locked up, and the slice sat until its time ran out. Freezing the helper
/// does the same thing here, and the request answers as if nothing had
/// happened once the helper is gone: macOS starts another.
///
///     GITHUB_ACTIONS=true PHOTONZ_TEST_ENCODER_DRILL=1 Scripts/test.sh --filter StuckEncoderDrill
///
/// It freezes only a helper that this test started, and does nothing if it
/// cannot tell which one that is.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["PHOTONZ_TEST_ENCODER_DRILL"] == "1"))
struct StuckEncoderDrillTests {

    static func helpers() throws -> Set<Int32> {
        let find = Process(), out = Pipe()
        find.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        find.arguments = ["-x", "VTEncoderXPCService"]
        find.standardOutput = out
        try find.run()
        find.waitUntilExit()
        let said = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return Set(said.split(separator: "\n").compactMap { Int32($0) })
    }

    static func write() async throws {
        let url = try await VideoExportBudgetTests.scrollingText(seconds: 1, size: CGSize(width: 320, height: 240))
        try? FileManager.default.removeItem(at: url)
    }

    @Test func aWriteOnAFrozenHelperEndsOnceTheHelperIsRestarted() async throws {
        let before = try Self.helpers()
        try await Self.write()
        let mine = try Self.helpers().subtracting(before)
        try #require(mine.count == 1)
        for helper in mine { kill(helper, SIGSTOP) }
        try await Self.write()
        #expect(try Self.helpers().isDisjoint(with: mine))
    }
}
