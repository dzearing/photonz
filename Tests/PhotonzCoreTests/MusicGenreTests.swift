import Foundation
@testable import PhotonzCore
import Testing

/// The genres Make Music offers are the ones a sizzle reel uses (the user,
/// 2026-11-29), and the music quality score's fixed request set is the same
/// list, so the eval judges exactly what a person picks.
@Suite("Music: the sizzle genres")
struct MusicGenreTests {
    @Test func theGenresTheUserNamedInTheirOrder() {
        #expect(MusicGenre.sizzle.map(\.id) == [
            "energetic", "epic", "dance", "tense-epic", "dark-epic", "emotional-epic", "heroic-epic",
            "dubstep", "trance", "ambient", "drum-and-bass", "electronic",
        ])
        #expect(Set(MusicGenre.sizzle.map(\.name)).count == 12)
    }

    /// The user, 2026-12-19, on three ad drafts scored with Fun: "i never
    /// want to hear that again, it's the worst music".
    @Test func funIsGoneAndWhatAsksForItGetsDance() throws {
        #expect(!MusicGenre.catalog.contains { $0.id == "fun" || $0.name == "Fun" })
        #expect(MusicGenre.named("fun") == nil)
        for asked in ["fun", "Fun", " FUN "] {
            let standIn = try #require(RetiredMusic.standIn(for: asked), "\(asked)")
            #expect(standIn.id == "dance")
            #expect(standIn.note == "The Fun cue is retired, so Dance plays instead.")
        }
        #expect(RetiredMusic.standIn(for: "epic") == nil)
        #expect(RetiredMusic.standIn(for: "") == nil)
        // A stand-in is music that is really there, never another retired one.
        for id in RetiredMusic.standIns.values { #expect(MusicGenre.named(id)?.builds == true, "\(id)") }
        for id in RetiredMusic.standIns.keys { #expect(MusicGenre.named(id) == nil, "\(id)") }
    }

    @Test func searchingForFunOrPlayfulFindsOtherMusic() {
        for asked in ["fun", "Fun", "playful"] {
            let found = MusicGenre.search(asked).map(\.id)
            #expect(!found.isEmpty, "\(asked) finds nothing")
            #expect(!found.contains("fun"))
        }
        #expect(MusicGenre.search("fun").map(\.id).contains("dance"))
    }

    /// The shelf's files: no entry and no audio left behind.
    @Test func noRetiredCueShipsInTheApp() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/MusicPresets")
        let library = try JSONDecoder().decode(
            MusicPresetLibrary.self, from: Data(contentsOf: folder.appendingPathComponent("presets.json")))
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        for (id, standIn) in RetiredMusic.standIns {
            #expect(!library.presets.contains { $0.id == id || $0.genre == id }, "\(id)")
            #expect(!files.contains("\(id).m4a"), "\(id)")
            #expect(library.presets.contains { $0.id == standIn }, "\(standIn)")
            #expect(library.pick(named: id)?.preset.id == standIn)
        }
        #expect(Set(files.filter { $0.hasSuffix(".m4a") }) == Set(library.presets.map(\.file)))
    }

    @Test func namesFitTheChromeBudget() {
        for g in MusicGenre.sizzle { #expect(g.name.count <= 30, "\(g.name)") }
    }

    @Test func noGenreAsksForWhatTheUserRuledOut() {
        // "Not kids toys commercials", and tense is anticipation, never horror.
        let out = ["lo-fi", "lofi", "ukulele", "glockenspiel", "whistl", "pizzicato", "marimba", "acoustic guitar",
                   "kid", "toy", "cartoon", "horror", "creepy", "scary", "heartbeat", "dissonan", "quirky"]
        for g in MusicGenre.sizzle {
            let words = g.words.lowercased()
            for w in out { #expect(!words.contains(w), "\(g.id) says \(w)") }
            #expect(words.hasSuffix("instrumental"), "\(g.id)")
        }
    }

    @Test func tenseEpicIsAnticipationAndDarkEpicIsItsOwnGenre() throws {
        let tense = try #require(MusicGenre.sizzle.first { $0.id == "tense-epic" })
        let dark = try #require(MusicGenre.sizzle.first { $0.id == "dark-epic" })
        #expect(!tense.words.lowercased().contains("dark"))
        #expect(tense.words.lowercased().contains("anticipation"))
        #expect(tense.words != dark.words)
    }

    /// The user, 2026-11-29: the emotional epic music under the OneDrive ad
    /// "is depressing". Every genre but the two dark ones and trance asks
    /// for an uplifting major key; trance asks for a driving, restrained
    /// sound, since major key trance read as "happy major trance" to them.
    @Test func everyGenreButTenseDarkTranceAndDubstepAsksForAMajorKey() {
        for g in MusicGenre.sizzle {
            let major = g.words.lowercased().contains("major key")
            #expect(major == !["tense-epic", "dark-epic", "trance", "dubstep"].contains(g.id), "\(g.id)")
        }
        let trance = MusicGenre.sizzle.first { $0.id == "trance" }?.words.lowercased() ?? ""
        for w in ["euphoric", "supersaw", "happy", "uplifting trance"] {
            #expect(!trance.contains(w), "trance says \(w)")
        }
    }

    /// The user, 2026-12-04, on two dubstep takes: "the chord progression is
    /// idiotic for dubstep. what is this happy hardcore??" and "dubstep is more
    /// gritty and epic and slightly dark or edgy". The words had asked for
    /// euphoric, bright major key chords, and the takes read C major with 80
    /// to 87 per cent major triads; the real dubstep cues measured are minor
    /// with 23 and 32 per cent (coherence.major_chords).
    @Test func dubstepAsksForDarkGrittyMinorNotEuphoricMajor() throws {
        let words = try #require(MusicGenre.sizzle.first { $0.id == "dubstep" }).words.lowercased()
        for w in ["minor key", "dark", "gritty", "edgy"] { #expect(words.contains(w), "dubstep says no \(w)") }
        for w in ["euphoric", "uplifting", "happy", "bright", "major"] { #expect(!words.contains(w), "dubstep says \(w)") }
    }

    /// The user, 2026-11-30, on the Copilot ad scored with Epic: "the epic
    /// syphonic orchestra? wrong music". Epic for a tech product launch is
    /// modern hybrid epic (pulsing synths, big drums, low end, a few
    /// cinematic strings at most), the sound under the brand references,
    /// never a film score orchestra.
    @Test func theEpicGenresAreModernHybridNotAFilmOrchestra() {
        let orchestra = ["orchestra", "symphon", "french horn", "horns", "brass", "choir", "timpani", "taiko",
                         "soaring strings", "film score"]
        for id in ["epic", "heroic-epic", "emotional-epic", "tense-epic", "dark-epic"] {
            let words = MusicGenre.sizzle.first { $0.id == id }?.words.lowercased() ?? ""
            for w in orchestra { #expect(!words.contains(w), "\(id) says \(w)") }
            #expect(words.contains("synth"), "\(id) names no synth")
            #expect(words.contains("drums"), "\(id) names no drums")
        }
        // Nor muffled: no genre asks the model for a filtered sound.
        for g in MusicGenre.sizzle { #expect(!g.words.lowercased().contains("filter"), "\(g.id)") }
    }

    @Test func ambientIsTheOneGenreWithNoBuild() {
        #expect(MusicGenre.sizzle.filter { !$0.builds }.map(\.id) == ["ambient"])
        let ambient = MusicGenre.sizzle.first { $0.id == "ambient" }?.words.lowercased() ?? ""
        for w in ["rise", "swell", "build", "riser", "impact", "drop", "arpeggio", "pulsing"] {
            #expect(!ambient.contains(w), "ambient says \(w)")
        }
        // A low end under the pads: without one, 2 of 3 takes had nothing
        // below 250 Hz (bass 37 dB under the whole) where real ambient cues
        // sit about 5 dB under (2026-12-01).
        #expect(ambient.contains("warm deep low pad"))
        // Soothing and soft, never struck notes: the user on 2026-12-01,
        // "piano and bells are not ambient", "Ambient should not have harsh
        // tones like piano notes, it needs to be soothing and soft".
        for w in ["piano", "bell", "sparkl", "chime", "pluck", "glocken", "mallet"] {
            #expect(!ambient.contains(w), "ambient says \(w)")
        }
        #expect(ambient.contains("soothing"))
        #expect(ambient.contains("soft"))
    }

    @Test func tempoIsTheGenresOwnOrLeftToTheModel() {
        for g in MusicGenre.sizzle {
            if let bpm = g.bpm { #expect((60...180).contains(bpm), "\(g.id)") }
        }
        #expect(MusicGenre.sizzle.first { $0.id == "drum-and-bass" }?.bpm == 172)
        #expect(MusicGenre.sizzle.first { $0.id == "trance" }?.bpm == 138)
    }

    /// Scripts/music-score/prompts.json is the score's fixed request set: one
    /// request per genre, word for word the genre the app offers.
    @Test func theScoresRequestSetIsTheGenreList() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Scripts/music-score/prompts.json")
        let list = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [[String: Any]] ?? []
        #expect(list.count == MusicGenre.sizzle.count)
        for (p, g) in zip(list, MusicGenre.sizzle) {
            #expect(p["id"] as? String == g.id)
            #expect(p["prompt"] as? String == g.words)
            #expect(p["name"] as? String == g.name)
            #expect((p["bpm"] as? Double) == g.bpm)
            // A genre with no build is asked for no peak.
            #expect((p["peak"] as? Double == nil) == !g.builds, "\(g.id)")
        }
        let lengths = list.compactMap { $0["seconds"] as? Double }
        #expect(lengths.min() == 15 && lengths.max() == 60)
    }
}
