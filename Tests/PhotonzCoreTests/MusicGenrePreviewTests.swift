import Foundation
@testable import PhotonzCore
import Testing

/// A short preview to hear in the Genre picker before choosing (the
/// music-and-sound-in-depth task, acceptance 5): made once per entry by the
/// music model on this Mac, never stored with the app.
@Suite("Music: hearing a genre before choosing it")
struct MusicGenrePreviewTests {
    @Test func aPreviewIsOneShortTakeOfTheEntrysOwnWordsWithNoStems() throws {
        let g = try #require(MusicGenre.named("dance"))
        let r = try #require(MusicGenrePreview.request(for: g))
        #expect(r.prompt == g.words)
        #expect(r.seconds == MusicGenrePreview.seconds)
        #expect(r.bpm == g.bpm)
        #expect(r.peak == nil, "a preview is a taste, never a build")
        #expect(r.takes == 1)
        #expect(r.stems == false, "nothing to split for a taste")
        // Every entry makes one: a soundscape loops at any length, a bed has no tempo.
        for g in MusicGenre.catalog { #expect(MusicGenrePreview.request(for: g) != nil, "\(g.id)") }
    }

    @Test func aRequestLeavesStemsOutOfItsJSONUnlessAsked() throws {
        let plain = try #require(MusicRequest(prompt: "x", seconds: 30))
        let json = try #require(String(data: JSONEncoder().encode(plain), encoding: .utf8))
        #expect(!json.contains("stems"))
        let none = try #require(MusicRequest(prompt: "x", seconds: 30, stems: false))
        let said = try #require(String(data: JSONEncoder().encode(none), encoding: .utf8))
        #expect(said.contains("\"stems\":false"))
    }

    @Test func theFileIsNamedForTheEntryAndItsWords() throws {
        let g = try #require(MusicGenre.named("abstract-piano"))
        let name = MusicGenrePreview.fileName(for: g)
        #expect(name.hasPrefix("preview-abstract-piano-"))
        #expect(name.hasSuffix(".wav"))
        #expect(name == MusicGenrePreview.fileName(for: g), "the same each time")
        // New words for the entry make a new preview, never the old one.
        let changed = MusicGenre(id: g.id, name: g.name, words: g.words + ", warmer", bpm: g.bpm, builds: g.builds,
                                 family: g.family, kind: g.kind, energy: g.energy, usedUnder: g.usedUnder)
        #expect(MusicGenrePreview.fileName(for: changed) != name)
    }

    @Test func theFolderKeepsOnlyTheNewestPreviews() {
        let now = Date()
        let files = (0..<20).map { i in
            MusicGenrePreview.File(name: "preview-\(i).wav", modified: now.addingTimeInterval(Double(i)))
        } + [MusicGenrePreview.File(name: "notes.txt", modified: now)]
        let gone = MusicGenrePreview.overflow(files)
        #expect(gone.count == 20 - MusicGenrePreview.mostKept)
        // The oldest go first; anything not a preview is left alone.
        #expect(gone.contains("preview-0.wav"))
        #expect(!gone.contains("preview-19.wav"))
        #expect(!gone.contains("notes.txt"))
    }
}
