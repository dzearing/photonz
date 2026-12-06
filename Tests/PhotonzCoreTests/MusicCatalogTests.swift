import Foundation
@testable import PhotonzCore
import Testing

/// The Genre menu in depth (the user, 2026-12-03: "piano abstract, quiet low
/// tones, soft wind and relaxing beach sounds"): families the way production
/// music libraries file them, each with its sub-genres, music and sound beds
/// with no melody at all, found in two steps or by words.
@Suite("Music: the genre catalog")
struct MusicCatalogTests {
    @Test func atLeastFortyEntriesInFamiliesWithTheSizzleSetKept() {
        let all = MusicGenre.catalog
        #expect(all.count >= 40)
        #expect(Set(all.map(\.id)).count == all.count, "ids are unique")
        #expect(Set(all.map(\.name)).count == all.count, "names are unique")
        // Today's thirteen are all still there, word for word.
        for g in MusicGenre.sizzle {
            #expect(all.contains(g), "\(g.id)")
        }
        // Every entry sits in exactly one family, in the family's order.
        #expect(MusicFamily.all.flatMap(\.genres) == all)
        for family in MusicFamily.all {
            #expect(!family.genres.isEmpty, "\(family.id)")
            for g in family.genres { #expect(g.family == family.id, "\(g.id)") }
        }
    }

    @Test func theFamiliesAProductionLibraryFilesThemUnder() {
        #expect(MusicFamily.all.map(\.name) == [
            "Piano", "Ambient", "Soundscapes", "Lo-fi and chill", "Acoustic and folk", "Cinematic underscore",
            "Corporate and tech", "Epic", "Electronic and dance",
        ])
        let ids = Set(MusicGenre.catalog.map(\.id))
        // The four the user named.
        for id in ["abstract-piano", "low-drones", "wind", "beach"] { #expect(ids.contains(id), "\(id)") }
    }

    @Test func soundscapesAreSoundWithNoMusicAndNoBeat() {
        let scapes = MusicGenre.catalog.filter { $0.kind == .soundscape }
        #expect(scapes.count >= 6)
        for g in scapes {
            #expect(g.family == "soundscapes", "\(g.id)")
            #expect(g.bpm == nil, "\(g.id) has a tempo")
            #expect(!g.builds, "\(g.id) builds")
            #expect(g.energy == .low, "\(g.id)")
            let words = g.words.lowercased()
            #expect(words.contains("no music"), "\(g.id)")
            #expect(words.contains("field recording") || words.contains("room tone"), "\(g.id)")
            for w in ["instrumental", "melody", "chord", "drums", "synth", "piano"] {
                #expect(!words.contains(w), "\(g.id) says \(w)")
            }
        }
        #expect(MusicGenre.catalog.filter { $0.family == "soundscapes" }.allSatisfy { $0.kind == .soundscape })
    }

    @Test func bedsAndQuietMusicNeverBuild() {
        // A bed (held music with no beat to keep) has no tempo and no drop;
        // nothing low in energy builds either.
        for g in MusicGenre.catalog where g.kind == .bed {
            #expect(g.bpm == nil, "\(g.id)")
            #expect(!g.builds, "\(g.id)")
        }
        for g in MusicGenre.catalog where g.energy == .low {
            #expect(!g.builds, "\(g.id)")
            for w in ["riser", "impact", "drop", "climax"] {
                #expect(!g.words.lowercased().contains(w), "\(g.id) says \(w)")
            }
        }
        // Every family but Epic and Electronic and dance holds at least one
        // quiet entry, so a video that needs calm finds it anywhere.
        for family in MusicFamily.all where !["epic", "electronic"].contains(family.id) {
            #expect(family.genres.contains { $0.energy == .low }, "\(family.id)")
        }
    }

    @Test func everyEntrySaysWhatItIsUsedUnder() {
        for g in MusicGenre.catalog {
            #expect(!g.usedUnder.isEmpty, "\(g.id)")
            #expect(g.usedUnder.count <= 30, "\(g.id): \(g.usedUnder)")
            #expect(g.name.count <= 30, "\(g.id)")
            if let bpm = g.bpm { #expect((60...180).contains(bpm), "\(g.id)") }
            // Music says instrumental (no singing); a soundscape says no music.
            if g.kind != .soundscape { #expect(g.words.lowercased().hasSuffix("instrumental"), "\(g.id)") }
            // Never muffled (the user, 2026-11-30).
            #expect(!g.words.lowercased().contains("filter"), "\(g.id)")
        }
    }

    @Test func searchFindsByNameFamilyAndWords() {
        #expect(MusicGenre.search("piano").first?.id == "abstract-piano")
        #expect(MusicGenre.search("beach").map(\.id) == ["beach"])
        #expect(MusicGenre.search("WAVES").map(\.id).contains("beach"))
        #expect(MusicGenre.search("low tones").map(\.id).contains("low-drones"))
        #expect(MusicGenre.search("lofi").map(\.id).contains("lofi"))
        #expect(MusicGenre.search("lo-fi").map(\.id).contains("lofi"))
        // A family's name finds the whole family.
        #expect(Set(MusicGenre.search("soundscapes").map(\.id)) == Set(MusicFamily.all.first { $0.id == "soundscapes" }?.genres.map(\.id) ?? []))
        // Names first: a word in the name outranks one in the words.
        #expect(MusicGenre.search("epic").first?.id == "epic")
        #expect(MusicGenre.search("").isEmpty)
        #expect(MusicGenre.search("zzzz").isEmpty)
    }

    @Test func anEntryIsFoundByItsIdOrNameAnyCase() {
        #expect(MusicGenre.named("Abstract piano")?.id == "abstract-piano")
        #expect(MusicGenre.named("abstract-piano")?.id == "abstract-piano")
        #expect(MusicGenre.named("beach and WAVES")?.id == "beach")
        #expect(MusicGenre.named("drum and bass")?.id == "drum-and-bass")
        #expect(MusicGenre.named("nope") == nil)
        // The genre the request's words are, word for word.
        #expect(MusicGenre.holding(words: MusicGenre.named("rain")?.words ?? "")?.id == "rain")
        #expect(MusicGenre.holding(words: "some words of my own") == nil)
    }

    /// Scripts/music-model/styles.json is how the music tools know each
    /// entry: its words (so the master finds its own numbers from the
    /// request), its kind, and the mastering numbers its references measure.
    @Test func theMusicToolsKnowEveryEntry() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Scripts/music-model/styles.json")
        let root = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any] ?? [:]
        let styles = root["styles"] as? [String: [String: Any]] ?? [:]
        for g in MusicGenre.catalog {
            let s = try #require(styles[g.id], "styles.json has no \(g.id)")
            #expect(s["words"] as? String == g.words, "\(g.id)")
            #expect(s["kind"] as? String == g.kind.rawValue, "\(g.id)")
            #expect(s["family"] as? String == g.family, "\(g.id)")
        }
        #expect(Set(styles.keys) == Set(MusicGenre.catalog.map(\.id)))
    }

    /// With PHOTONZ_WRITE_MUSIC_CATALOG=<file>, writes the catalog as JSON
    /// for Scripts/music-score/depth.py, which merges it into styles.json
    /// with each entry's measured numbers.
    @Test func writesTheCatalogWhenAsked() throws {
        guard let path = ProcessInfo.processInfo.environment["PHOTONZ_WRITE_MUSIC_CATALOG"] else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(MusicGenre.catalog).write(to: URL(fileURLWithPath: path))
    }

    /// The user on the Listen round, 2026-12-04: of an abstract piano take,
    /// "down an octave for more abstract and not so noisy and distracting";
    /// of the low drones reference, "this is not in any way low drones". The
    /// music tools rank takes on register only when the words ask for a low
    /// one (Scripts/music-model/register.py asked_low), so both entries say so.
    @Test func abstractPianoAndLowDronesAskForTheLowRegister() throws {
        let piano = try #require(MusicGenre.named("abstract-piano")).words.lowercased()
        #expect(piano.contains("low register"))
        #expect(piano.contains("no high notes"))
        let drones = try #require(MusicGenre.named("low-drones")).words.lowercased()
        #expect(drones.contains("low tones") && drones.contains("drone"))
    }
}
