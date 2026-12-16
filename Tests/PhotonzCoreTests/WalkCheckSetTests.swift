import Foundation
import Testing

/// The walk check is the lean set of end-to-end walks the go loop runs after a
/// task lands code (`Scripts/walk-check.json`, `queue/bin/walk-check.sh`).
///
/// It exists because the whole set had grown to 1,337 walks and about 7.5
/// hours, and in the 30 days to 2026-12-16 the loop spent about 92 hours of
/// wall clock running walks, for about seven real bugs found. The user, that
/// day: "this is the absolute largest waste of time and tokens. 7 1/2 hour test
/// run is not acceptable". The set grew one walk at a time, about ten a day,
/// each one reasonable on its own, so what holds it small has to be a number a
/// runner cannot talk past: these tests.
@Suite("The walk check stays lean")
struct WalkCheckSetTests {

    private static var root: URL {
        URL(fileURLWithPath: #filePath)          // Tests/PhotonzCoreTests/…
            .deletingLastPathComponent()          // Tests/PhotonzCoreTests
            .deletingLastPathComponent()          // Tests
            .deletingLastPathComponent()          // repo root
    }

    private struct Entry: Decodable { let walk: String; let surface: String; let why: String }
    private struct WalkSet: Decodable {
        let ceiling: Int
        let folderCeiling: Int
        let walks: [Entry]
    }

    private static func load() throws -> WalkSet {
        let url = root.appendingPathComponent("Scripts/walk-check.json")
        return try JSONDecoder().decode(WalkSet.self, from: Data(contentsOf: url))
    }

    private static func walkFiles() throws -> [String] {
        try FileManager.default
            .contentsOfDirectory(atPath: root.appendingPathComponent("Scripts/playtest").path)
            .filter { $0.hasSuffix(".json") }
    }

    @Test("The set is at most sixty walks, and the ceiling itself cannot be raised past that")
    func atMostSixty() throws {
        let set = try Self.load()
        #expect(set.ceiling <= 60, """
            Scripts/walk-check.json raises its ceiling to \(set.ceiling). Sixty is the most the \
            user agreed to on 2026-12-16 (the set has to run in under 15 minutes). Check \
            anything else with a unit or render test in Scripts/test.sh instead.
            """)
        #expect(set.walks.count <= set.ceiling, """
            The walk check names \(set.walks.count) walks, over its ceiling of \(set.ceiling). \
            A walk joins it only as a new journey through a surface no test can follow; take \
            one out to put one in, and check the rest with a unit or render test.
            """)
    }

    @Test("Every walk in the set exists, once, and says which surface it covers and why")
    func everyEntryIsReal() throws {
        let set = try Self.load()
        let files = Set(try Self.walkFiles())
        var seen = Set<String>()
        for entry in set.walks {
            #expect(files.contains("\(entry.walk).json"),
                    "Scripts/walk-check.json names \(entry.walk), and there is no Scripts/playtest/\(entry.walk).json")
            #expect(seen.insert(entry.walk).inserted, "\(entry.walk) is in the walk check twice")
            #expect(!entry.surface.isEmpty && !entry.why.isEmpty,
                    "\(entry.walk) needs a surface and a reason to be in the walk check")
        }
    }

    // The folder itself only ever shrinks. Until 2026-12-16 about ten walks a
    // day were added, mostly by runners checking their own change; those are
    // unit or render tests now. A new journey walk takes the place of a
    // retired one: delete a walk the set does not run (its check is covered
    // by a test, or it checks something that no longer exists) to add one.
    @Test("The walk folder never grows past its ceiling")
    func folderOnlyShrinks() throws {
        let set = try Self.load()
        let count = try Self.walkFiles().count
        #expect(count <= set.folderCeiling, """
            Scripts/playtest holds \(count) walks, over its ceiling of \(set.folderCeiling). \
            A walk is added only for a new end-to-end journey, and then in place of one the \
            walk check does not run: delete a retired walk to make room. Anything else is \
            checked with a unit or render test in Scripts/test.sh.
            """)
    }
}
