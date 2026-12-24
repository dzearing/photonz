import Foundation
import Testing

/// A push of queue records or docs leaves the checks on a code change alone
/// (`.github/workflows/ci.yml` ignores it) and still runs the tests that read
/// those folders (`records.yml`, `Scripts/record-suites.sh`).
@Suite("A push of records does not cancel the checks on code")
struct RecordsWorkflowTests {

    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private static func text(_ path: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    /// The patterns under the push trigger's `paths:`, in order.
    private static func pushPaths(_ workflow: String) throws -> [String] {
        let lines = try text(".github/workflows/\(workflow)").components(separatedBy: "\n")
        let start = try #require(lines.firstIndex { $0.trimmingCharacters(in: .whitespaces) == "paths:" }, "\(workflow)")
        return lines[(start + 1)...].prefix { $0.hasPrefix("      - ") }
            .map { $0.dropFirst(8).trimmingCharacters(in: CharacterSet(charactersIn: "' ")) }
    }

    /// Whether a push of `file` alone starts a workflow with these patterns:
    /// the last one it matches decides, as GitHub reads them.
    private static func starts(_ patterns: [String], _ file: String) -> Bool {
        var runs = false
        for pattern in patterns {
            let out = pattern.hasPrefix("!")
            let bare = out ? String(pattern.dropFirst()) : pattern
            let matches = bare == "**" || bare == file || (bare.hasSuffix("/**") && file.hasPrefix(bare.dropLast(2)))
            if matches { runs = !out }
        }
        return runs
    }

    @Test("CI starts for code and not for records or docs", arguments: [
        ("Sources/PhotonzCore/Layer.swift", true), ("Tests/PhotonzCoreTests/LayerTests.swift", true),
        ("Package.swift", true), ("Scripts/test.sh", true), (".github/workflows/ci.yml", true),
        ("plugin/skills/photonz/SKILL.md", true), ("queue/bin/queue.mjs", true),
        ("queue/history.jsonl", false), ("queue/tasks/p1-high/a-task.json", false),
        ("docs/progress/log.md", false), ("CLAUDE.md", false),
    ])
    func ciStarts(file: String, starts: Bool) throws {
        #expect(Self.starts(try Self.pushPaths("ci.yml"), file) == starts, "\(file)")
    }

    @Test("What CI ignores in the queue and docs starts the records run, in a group of its own")
    func recordsStart() throws {
        let paths = try Self.pushPaths("records.yml")
        for file in ["queue/history.jsonl", "docs/design/overview.md"] {
            #expect(Self.starts(paths, file), "\(file)")
        }
        #expect(try Self.text(".github/workflows/records.yml").contains("group: records-"))
        #expect(try Self.text(".github/workflows/ci.yml").contains("group: ci-"))
    }

    #if os(macOS)
    @Test("The suites that read the queue or the docs are found")
    func suitesAreFound() throws {
        let process = Process(), out = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [Self.root.appendingPathComponent("Scripts/record-suites.sh").path]
        process.standardOutput = out
        try process.run()
        let said = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        let suites = said.split(separator: "\n").map(String.init)
        for suite in ["PhotonzCoreTests.ModelerReachTests", "PhotonzCoreTests.PanelKeepsOneMainActionTests",
                      "PhotonzCoreTests.FlagDefaultsReaderTests"] {
            #expect(suites.contains(suite), "\(suite) is not in: \(suites)")
        }
    }
    #endif
}
