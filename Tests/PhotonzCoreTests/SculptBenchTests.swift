import Foundation
import Testing

/// The sculpting speed bench is a script that compiles the sculpt files by
/// themselves. It once stopped compiling as they grew, unnoticed, and the lag
/// it would have caught reached a person's hand.
@Suite("The sculpting speed bench")
struct SculptBenchTests {
    @Test("It compiles with today's sculpt files")
    func compiles() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let run = Process(), said = Pipe()
        run.executableURL = URL(fileURLWithPath: "/bin/zsh")
        run.arguments = [root.appendingPathComponent("Scripts/perf/sculpt-bench.sh").path, "--check"]
        (run.standardOutput, run.standardError) = (said, said)
        try run.run()
        let words = String(decoding: said.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        run.waitUntilExit()
        #expect(run.terminationStatus == 0, "\(words.split(separator: "\n").filter { $0.contains("error") }.prefix(8).joined(separator: "\n"))")
    }
}
