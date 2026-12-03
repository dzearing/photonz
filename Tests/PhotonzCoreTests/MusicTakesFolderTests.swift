import Foundation
@testable import PhotonzCore
import Testing

/// The takes folder keeps a budget: every made take is kept on disk until the
/// folder outgrows it, then the oldest takes no edit was ever given go first.
@Suite("Music: the takes folder has a limit")
struct MusicTakesFolderTests {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let mb = 1_000_000

    func file(_ name: String, daysOld: Double, megabytes: Int = 5) -> MusicTakesFolder.File {
        MusicTakesFolder.File(name: name, bytes: megabytes * mb, modified: now.addingTimeInterval(-daysOld * 86_400))
    }

    @Test func underTheBudgetNothingGoes() {
        let files = (0..<10).map { file("music-\($0).wav", daysOld: Double(30 + $0)) }
        #expect(MusicTakesFolder.toRemove(files, kept: [], budgetBytes: 100 * mb, now: now).isEmpty)
    }

    @Test func overTheBudgetTheOldestGoFirstUntilItFits() {
        let files = (0..<30).map { file("music-\($0).wav", daysOld: Double(10 + $0)) }  // 150 MB
        let gone = MusicTakesFolder.toRemove(files, kept: [], budgetBytes: 100 * mb, now: now)
        #expect(gone.count == 10)
        #expect(Set(gone) == Set((20..<30).map { "music-\($0).wav" }))
    }

    @Test func aTakeAnEditWasGivenIsNeverRemoved() {
        let files = (0..<30).map { file("music-\($0).wav", daysOld: Double(10 + $0)) }
        let gone = MusicTakesFolder.toRemove(files, kept: ["music-29.wav", "music-28.wav"], budgetBytes: 100 * mb, now: now)
        #expect(!gone.contains("music-29.wav") && !gone.contains("music-28.wav"))
        #expect(gone.count == 10)
    }

    @Test func aRecentTakeStaysEvenOverTheBudget() {
        // The open editor's Music shelf still lists today's takes.
        let files = (0..<30).map { file("music-\($0).wav", daysOld: 0.5) }
        #expect(MusicTakesFolder.toRemove(files, kept: [], budgetBytes: 10 * mb, now: now).isEmpty)
    }

    @Test func onlyTakesAreEverRemoved() {
        let files = [file("kept.txt", daysOld: 90, megabytes: 200), file("notes.json", daysOld: 90, megabytes: 200),
                     file("music-1.wav", daysOld: 90)]
        #expect(MusicTakesFolder.toRemove(files, kept: [], budgetBytes: 1 * mb, now: now) == ["music-1.wav"])
    }

    @Test func theKeptListReadsAndWritesOneNamePerLine() {
        let list = MusicTakesFolder.keptList(adding: "/x/Music/music-2.wav", to: "music-1.wav\n")
        #expect(MusicTakesFolder.keptNames(list) == ["music-1.wav", "music-2.wav"])
        #expect(MusicTakesFolder.keptList(adding: "/x/Music/music-2.wav", to: list) == list)
    }

    @Test("A kept take keeps its stems, and a stem of a take nobody kept goes like the take")
    func stemsGoWithTheirTake() {
        #expect(MusicTakesFolder.takeName(of: "music-20261203-1-drums.wav") == "music-20261203-1.wav")
        #expect(MusicTakesFolder.takeName(of: "music-20261203-1-chords.wav") == "music-20261203-1.wav")
        #expect(MusicTakesFolder.takeName(of: "music-20261203-1.wav") == "music-20261203-1.wav")
        let files = ["music-1.wav", "music-1-drums.wav", "music-1-bass.wav", "music-2.wav", "music-2-drums.wav"]
            .map { file($0, daysOld: 30) }
        let gone = MusicTakesFolder.toRemove(files, kept: ["music-1.wav"], budgetBytes: 1 * mb, now: now)
        #expect(Set(gone) == ["music-2.wav", "music-2-drums.wav"])
    }
}
