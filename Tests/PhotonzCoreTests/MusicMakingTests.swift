import Foundation
@testable import PhotonzCore
import Testing

/// Making music for an edit (`docs/design/music-model.md`): what the Make
/// Music sheet shows while it waits, and the three tools an agent reaches it
/// through (make_music, list_music_takes, place_music).
@Suite("Music: making it for an edit")
struct MusicMakingTests {

    static func request(_ tool: String, _ json: String) throws -> Result<AgentRequest, AgentToolError> {
        AgentTools.request(tool: tool, arguments: try AgentJSON.parse(Data(json.utf8)))
    }

    static func refusal(_ tool: String, _ json: String) throws -> String? {
        guard case .failure(let error) = try request(tool, json) else { return nil }
        return error.message
    }

    // MARK: Progress

    @Test("The server's progress line reads as which take of how many")
    func progressReads() {
        #expect(MusicProgress(said: "take 2/3") == MusicProgress(take: 2, of: 3))
        #expect(MusicProgress(said: " take 1/1\n") == MusicProgress(take: 1, of: 1))
        #expect(MusicProgress(said: "done") == nil)
        #expect(MusicProgress(said: "") == nil)
        #expect(MusicProgress(said: "take 4/3") == nil, "a take past the last is nonsense")
        #expect(MusicProgress(said: "take 0/3") == nil)
    }

    @Test("Before a take is done, time left is the estimate less what has passed")
    func timeLeftFromTheEstimate() {
        // Measured on 2026-11-28: three takes of 30 s took 10 to 29 s, of 60 s 28 to 50 s.
        let thirty = MusicProgress.estimatedSeconds(seconds: 30, takes: 3)
        let sixty = MusicProgress.estimatedSeconds(seconds: 60, takes: 3)
        #expect((10...30).contains(thirty))
        #expect((28...50).contains(sixty))
        #expect(MusicProgress.estimatedSeconds(seconds: 60, takes: 1) < sixty)
        let first = MusicProgress(take: 1, of: 3)
        #expect(first.secondsLeft(elapsed: 0, seconds: 30) == thirty)
        #expect(first.secondsLeft(elapsed: 5, seconds: 30) == thirty - 5)
        // Running past the estimate never says zero or less while it works.
        #expect(first.secondsLeft(elapsed: 500, seconds: 30) >= 1)
    }

    @Test("Once takes are done, time left follows how long they really took")
    func timeLeftFromTheTakes() {
        // Two takes of three done in 20 s: the third will take about 10 more.
        let third = MusicProgress(take: 3, of: 3)
        #expect(abs(third.secondsLeft(elapsed: 20, seconds: 60, takeStartedAt: 20) - 10) < 0.01)
        #expect(abs(third.secondsLeft(elapsed: 24, seconds: 60, takeStartedAt: 20) - 6) < 0.01)
        #expect(third.fraction(elapsed: 20, seconds: 60, takeStartedAt: 20) > 0.6)
        #expect(third.fraction(elapsed: 20, seconds: 60, takeStartedAt: 20) < 0.7)
        #expect(MusicProgress(take: 1, of: 3).fraction(elapsed: 0, seconds: 60) == 0)
    }

    @Test("Time left reads as a short label")
    func timeLeftWords() {
        #expect(MusicProgress.leftWords(seconds: 42) == "About 42 s left")
        #expect(MusicProgress.leftWords(seconds: 0.4) == "About 1 s left")
        #expect(MusicProgress.leftWords(seconds: 75) == "About 1 min left")
        #expect(MusicProgress.leftWords(seconds: 150) == "About 3 min left")
        #expect(MusicProgress.leftWords(seconds: 42).count <= 30, "chrome copy budget")
    }

    @Test("Takes are kept where every build of Photonz finds them")
    func takesFolder() {
        let support = URL(fileURLWithPath: "/Users/someone/Library/Application Support")
        #expect(MusicModelPlan.takesFolder(support: support).path
                == "/Users/someone/Library/Application Support/Photonz/Music")
    }

    // MARK: The agent's tools

    @Test("make_music takes words, a length, a tempo, a peak and how many takes")
    func makeMusicIsAsked() throws {
        guard case .makeMusic(let doc, let call) = try Self.request("make_music", #"""
            {"document": "d2", "prompt": "an epic build that drops at the reveal", "seconds": 30,
             "bpm": 120, "peakSeconds": 20, "takes": 2, "place": false}
            """#).get() else { Issue.record("not make_music"); return }
        #expect(doc == "d2")
        #expect(call == AgentMusicCall(prompt: "an epic build that drops at the reveal", seconds: 30, bpm: 120,
                                       peakSeconds: 20, takes: 2, place: false))
        guard case .makeMusic(_, let bare) = try Self.request("make_music", #"{"prompt": "calm"}"#).get()
        else { Issue.record("not make_music"); return }
        #expect(bare == AgentMusicCall(prompt: "calm"))
        #expect(bare.place, "a take lands under the edit unless told not to")
    }

    @Test("make_music takes a genre by name: its words, its tempo, and no peak for one that never builds")
    func makeMusicTakesAGenre() throws {
        let beach = try #require(MusicGenre.named("beach"))
        guard case .makeMusic(_, let call) = try Self.request("make_music", #"{"genre": "Beach and waves"}"#).get()
        else { Issue.record("not make_music"); return }
        #expect(call.prompt == beach.words)
        #expect(call.bpm == nil)
        #expect(call.noPeak, "a soundscape never builds")
        let lofi = try #require(MusicGenre.named("lofi"))
        guard case .makeMusic(_, let lo) = try Self.request("make_music", #"{"genre": "lo-fi hip hop", "seconds": 20}"#).get()
        else { Issue.record("not make_music"); return }
        #expect(lo.prompt == lofi.words && lo.bpm == 80 && lo.seconds == 20)
        // An epic genre builds, and a tempo of the agent's own wins over the genre's.
        guard case .makeMusic(_, let epic) = try Self.request("make_music", #"{"genre": "epic", "bpm": 100}"#).get()
        else { Issue.record("not make_music"); return }
        #expect(!epic.noPeak && epic.bpm == 100)
        // Words of its own replace the genre's words; the tempo and peak stay the genre's.
        guard case .makeMusic(_, let own) = try Self.request("make_music",
                                                             #"{"genre": "abstract-piano", "prompt": "abstract piano, a little darker"}"#).get()
        else { Issue.record("not make_music"); return }
        #expect(own.prompt == "abstract piano, a little darker" && own.noPeak)
        // A genre it does not know names where the list is.
        #expect(try Self.refusal("make_music", #"{"genre": "polka"}"#)?.contains("list_music_genres") == true)
        #expect(try Self.refusal("make_music", #"{}"#)?.contains("prompt") == true)
    }

    @Test("list_music_genres lists the Genre menu, family by family")
    func listMusicGenres() throws {
        guard case .listMusicGenres = try Self.request("list_music_genres", "{}").get() else {
            Issue.record("not list_music_genres"); return
        }
        let listing = MusicGenreListing(MusicFamily.all)
        #expect(listing.families.count == MusicFamily.all.count)
        #expect(listing.families.flatMap(\.genres).count == MusicGenre.catalog.count)
        let wind = try #require(listing.families.flatMap(\.genres).first { $0.id == "wind" })
        #expect(wind.kind == "soundscape" && wind.bpm == nil && !wind.builds && wind.name == "Soft wind")
    }

    @Test("make_music can ask for music that stays even, with no big moment at all")
    func makeMusicCanStayEven() throws {
        // Ambient under a set of screens: no build even when the edit has a
        // Drop marker or an end card (the user, 2026-11-29).
        guard case .makeMusic(_, let calm) = try Self.request("make_music", #"{"prompt": "calm pads", "steady": true}"#).get()
        else { Issue.record("not make_music"); return }
        #expect(calm.noPeak)
        #expect(calm.peakSeconds == nil)
        #expect(try Self.refusal("make_music", #"{"prompt": "calm", "steady": true, "peakSeconds": 10}"#)?
            .contains("steady") == true)
        guard case .makeMusic(_, let built) = try Self.request("make_music", #"{"prompt": "epic"}"#).get()
        else { Issue.record("not make_music"); return }
        #expect(!built.noPeak)
    }

    @Test("make_music refuses what it cannot make, saying why")
    func makeMusicRefuses() throws {
        #expect(try Self.refusal("make_music", #"{}"#)?.contains("prompt") == true)
        #expect(try Self.refusal("make_music", #"{"prompt": "  "}"#)?.contains("prompt") == true)
        #expect(try Self.refusal("make_music", #"{"prompt": "calm", "seconds": 0.5}"#)?.contains("1") == true)
        #expect(try Self.refusal("make_music", #"{"prompt": "calm", "seconds": 400}"#)?.contains("380") == true)
        #expect(try Self.refusal("make_music", #"{"prompt": "calm", "bpm": 20}"#)?.contains("40") == true)
        #expect(try Self.refusal("make_music", #"{"prompt": "calm", "takes": 9}"#)?.contains("6") == true)
    }

    @Test("list_music_takes and place_music name the video and the take")
    func takesAreReached() throws {
        guard case .listMusicTakes(let doc) = try Self.request("list_music_takes", #"{"document": "d1"}"#).get()
        else { Issue.record("not list_music_takes"); return }
        #expect(doc == "d1")
        guard case .placeMusic(_, let take, let seconds, let peak, let layer) = try Self.request("place_music", #"{"take": 2}"#).get()
        else { Issue.record("not place_music"); return }
        #expect(take == 2 && seconds == nil && peak == nil && !layer)
        #expect(try Self.refusal("place_music", #"{}"#)?.contains("take") == true)
        #expect(try Self.refusal("place_music", #"{"take": 0}"#)?.contains("take") == true)
    }

    /// One take re-cut to another length with its hit on the reveal: the
    /// length and the moment reach the app, and nonsense is refused.
    @Test("place_music takes a length and a moment to re-cut the take to")
    func aTakeIsPlacedAtALengthAndMoment() throws {
        guard case .placeMusic(let doc, let take, let seconds, let peak, _) = try Self.request(
            "place_music", #"{"document": "d3", "take": 1, "seconds": 45, "peakSeconds": 33}"#).get()
        else { Issue.record("not place_music"); return }
        #expect(doc == "d3" && take == 1 && seconds == 45 && peak == 33)
        #expect(try Self.refusal("place_music", #"{"take": 1, "seconds": 2}"#)?.contains("4") == true)
        #expect(try Self.refusal("place_music", #"{"take": 1, "seconds": 20, "peakSeconds": 25}"#)?
            .contains("inside") == true)
    }

    /// Layers (music-and-sound-in-depth, acceptance 4: "a piano over a
    /// beach, a drone under wind"): a take can go on a sound track of its own
    /// beside the music already there instead of in its place.
    @Test("make_music and place_music can add a take as a layer, keeping the music there")
    func aTakeCanBeALayer() throws {
        guard case .makeMusic(_, let plain) = try Self.request("make_music", #"{"genre": "abstract-piano"}"#).get(),
              case .makeMusic(_, let layered) = try Self.request("make_music", #"{"genre": "beach", "layer": true}"#).get()
        else { Issue.record("not make_music"); return }
        #expect(!plain.layer)
        #expect(layered.layer && layered.place)
        guard case .placeMusic(_, _, _, _, let layer) = try Self.request("place_music", #"{"take": 1, "layer": true}"#).get()
        else { Issue.record("not place_music"); return }
        #expect(layer)
        #expect(try Self.refusal("make_music", #"{"genre": "beach", "layer": true, "place": false}"#)?
            .contains("layer") == true)
    }

    @Test("list_music_presets and place_music_preset reach the ready made music")
    func presetsAreReached() throws {
        #expect(try Self.request("list_music_presets", #"{}"#).get() == .listMusicPresets)
        guard case .placeMusicPreset(let doc, let call) = try Self.request(
            "place_music_preset", #"{"document": "d2", "preset": "Epic", "seconds": 30, "peakSeconds": 20}"#).get()
        else { Issue.record("not place_music_preset"); return }
        #expect(doc == "d2")
        #expect(call == AgentMusicPresetCall(preset: "Epic", seconds: 30, peakSeconds: 20))
        guard case .placeMusicPreset(_, let plain) = try Self.request("place_music_preset", #"{"preset": "ambient"}"#).get()
        else { Issue.record("not place_music_preset"); return }
        #expect(plain == AgentMusicPresetCall(preset: "ambient"))
        #expect(try Self.refusal("place_music_preset", #"{}"#)?.contains("preset") == true)
        #expect(try Self.refusal("place_music_preset", #"{"preset": "epic", "seconds": 2}"#)?.contains("4") == true)
        #expect(try Self.refusal("place_music_preset", #"{"preset": "epic", "seconds": 400}"#)?.contains("380") == true)
    }

    @Test("a preset is found by its id or its name, any case")
    func presetFoundByName() {
        let p = MusicPreset(id: "tense-epic", genre: "tense-epic", name: "Tense epic", file: "tense-epic.m4a",
                            seconds: 60, soundEnds: 59.9, bpm: 120, beatsPerBar: 4, bars: [0, 2], sections: [],
                            cueBar: nil, endBar: 1, joinFade: 0.012)
        let library = MusicPresetLibrary(presets: [p])
        #expect(library.preset(named: "tense-epic")?.id == "tense-epic")
        #expect(library.preset(named: "Tense Epic")?.id == "tense-epic")
        #expect(library.preset(named: " tense epic ")?.id == "tense-epic")
        #expect(library.preset(named: "horror") == nil)
    }

    @Test("a retired preset's name plays its stand-in and says so in one sentence, never silence")
    func retiredPresetPlaysItsStandIn() throws {
        func preset(_ id: String, _ name: String) -> MusicPreset {
            MusicPreset(id: id, genre: id, name: name, file: "\(id).m4a", seconds: 60, soundEnds: 59.9, bpm: 120,
                        beatsPerBar: 4, bars: [0, 2], sections: [], cueBar: 1, endBar: 1, joinFade: 0.012)
        }
        let library = MusicPresetLibrary(presets: [preset("epic", "Epic"), preset("dance", "Dance")])
        let asked = try #require(library.pick(named: "Fun"))
        #expect(asked.preset.id == "dance")
        #expect(asked.note == "The Fun cue is retired, so Dance plays instead.")
        let plain = try #require(library.pick(named: "epic"))
        #expect(plain.preset.id == "epic")
        #expect(plain.note == nil)
        #expect(library.pick(named: "horror") == nil)
        // The stand-in missing from this build: the first cue, and it says which.
        let short = MusicPresetLibrary(presets: [preset("epic", "Epic")])
        #expect(short.pick(named: "fun")?.preset.id == "epic")
        #expect(short.pick(named: "fun")?.note == "The Fun cue is retired, so Epic plays instead.")
        #expect(MusicPresetLibrary(presets: []).pick(named: "fun") == nil)
    }

    @Test("make_music asked for a retired genre makes its stand-in and says so")
    func retiredGenreMakesItsStandIn() throws {
        guard case .makeMusic(_, let call) = try Self.request("make_music", #"{"genre": "fun"}"#).get()
        else { Issue.record("not make_music"); return }
        let dance = try #require(MusicGenre.named("dance"))
        #expect(call.prompt == dance.words)
        #expect(call.bpm == dance.bpm)
        #expect(call.note == "The Fun cue is retired, so Dance plays instead.")
        guard case .makeMusic(_, let plain) = try Self.request("make_music", #"{"genre": "dance"}"#).get()
        else { Issue.record("not make_music"); return }
        #expect(plain.note == nil)
    }

    @Test("A call is tidied into what the model is sent, length from the edit when not said")
    func callBecomesARequest() throws {
        let call = AgentMusicCall(prompt: "playful", bpm: 128, peakSeconds: 12, takes: 2)
        let asked = try #require(call.request(editSeconds: 30, seed: 5))
        #expect(asked == MusicRequest(prompt: "playful", seconds: 30, bpm: 128, peak: 12, takes: 2, seed: 5))
        let long = AgentMusicCall(prompt: "calm", seconds: 45)
        #expect(long.request(editSeconds: 30, seed: 1)?.seconds == 45)
    }
}
