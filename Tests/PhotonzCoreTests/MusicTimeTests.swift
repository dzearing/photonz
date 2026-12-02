import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// The music under a video, counted in bars and beats on the video's clock,
/// and a moment an agent writes as "bar 9 beat 1" (the beats task,
/// 2026-12-01).
@Suite("Music: bars and beats on the video's clock")
struct MusicTimeTests {

    /// 120 bpm, four to the bar, the first beat at 0.5 s: beats every 500 ms,
    /// bars every 2 s, 16 bars.
    static func song() -> MusicAnalysis {
        let beats = (0..<64).map { 500 + $0 * 500 }
        return MusicAnalysis(durationMS: 33_000, bpm: 120, beatsPerBar: 4, beatsMS: beats,
                             downbeats: Array(stride(from: 0, to: 64, by: 4)),
                             sections: [.init(kind: "intro", startBar: 0, endBar: 4),
                                        .init(kind: "drop", startBar: 4, endBar: 16)],
                             tempos: [.init(startMS: 500, bpm: 120)],
                             energy: (0..<132).map { $0 < 32 ? 0.3 : 0.9 })
    }

    static func video(soundAt inMS: Int, sourceIn: Int = 0, length: Int = 30_000) -> (PhotonzDocument, UUID) {
        var document = PhotonzDocument(canvasSize: CGSize(width: 640, height: 360))
        document.durationMS = 40_000
        let ref = SoundRef(durationMS: 33_000)
        let time = LayerTime(inMS: inMS, outMS: inMS + length, sourceInMS: sourceIn, sourceLengthMS: 33_000)
        let layer = Layer.sound(ref, name: "Song", time: time)
        document.addLayer(layer)
        return (document, layer.id)
    }

    @Test("Bar and beat are read from what an agent writes", arguments: [
        ("bar 9", 9, 1.0), ("bar 9 beat 1", 9, 1.0), ("Bar 12, beat 3", 12, 3.0), ("bar 2 beat 2.5", 2, 2.5),
        ("bar 0 beat 4", 0, 4.0),
    ])
    func parse(words: String, bar: Int, beat: Double) {
        let moment = MusicMoment(words)
        #expect(moment?.bar == bar)
        #expect(moment?.beat == beat)
    }

    @Test("Words that are not a bar are not one", arguments: ["9", "beat 3", "bar", "bar x", "bar 3 beat 0", "3.5s"])
    func notABar(words: String) {
        #expect(MusicMoment(words) == nil)
    }

    @Test("A song laid at 2 s counts its first heard downbeat as bar 1, on the video's clock")
    func grid() throws {
        let (document, id) = Self.video(soundAt: 2_000)
        let grid = try #require(document.musicGrid([document.layer(id: id)!.sound!.id: Self.song()]))
        #expect(grid.layerID == id)
        #expect(grid.beats.first?.ms == 2_500)
        #expect(grid.beats.first?.bar == 1)
        #expect(grid.beats.first?.beat == 1)
        #expect(try grid.ms(of: MusicMoment(bar: 5, beat: 1)).get() == 2_500 + 4 * 2_000)
        #expect(try grid.ms(of: MusicMoment(bar: 5, beat: 3)).get() == 2_500 + 4 * 2_000 + 1_000)
        #expect(try grid.ms(of: MusicMoment(bar: 5, beat: 2.5)).get() == 2_500 + 4 * 2_000 + 750)
    }

    @Test("A trimmed song counts bars from where it is heard, and a beat before the first downbeat is bar 0")
    func trimmed() throws {
        // Trimmed to start at 1.6 s of the file, laid at 0: the file's beats
        // at 2.0 and 2.5 s (its fourth beat of bar 1 and bar 2's first) are
        // heard at 0.4 s and 0.9 s.
        let (document, id) = Self.video(soundAt: 0, sourceIn: 1_600, length: 20_000)
        let grid = try #require(document.musicGrid([document.layer(id: id)!.sound!.id: Self.song()]))
        #expect(grid.beats.first?.ms == 400)
        #expect(grid.beats.first?.bar == 0)
        #expect(grid.beats.first?.beat == 4)
        #expect(try grid.ms(of: MusicMoment(bar: 1, beat: 1)).get() == 900)
        #expect(try grid.ms(of: MusicMoment(bar: 0, beat: 4)).get() == 400)
    }

    @Test("A song played at double speed has its beats twice as close")
    func faster() throws {
        var (document, id) = Self.video(soundAt: 0, length: 20_000)
        let sped = document.setClipSpeed(id, ofPiece: 0, percent: 200)
        #expect(sped)
        let grid = try #require(document.musicGrid([document.layer(id: id)!.sound!.id: Self.song()]))
        #expect(grid.beats.first?.ms == 250)
        #expect(grid.beats.count > 1)
        #expect(abs(grid.beats[1].ms - grid.beats[0].ms - 250) <= 1)
    }

    @Test("A bar past the music is refused with the bars there are")
    func pastTheEnd() throws {
        let (document, id) = Self.video(soundAt: 0)
        let grid = try #require(document.musicGrid([document.layer(id: id)!.sound!.id: Self.song()]))
        guard case .failure(let words) = grid.ms(of: MusicMoment(bar: 40, beat: 1)) else {
            Issue.record("bar 40 was given a time")
            return
        }
        #expect(words.message.contains("bar 1"))
        #expect(words.message.contains("15"))
    }

    @Test("Sections and energy follow the bars as heard")
    func sections() throws {
        let (document, id) = Self.video(soundAt: 1_000)
        let grid = try #require(document.musicGrid([document.layer(id: id)!.sound!.id: Self.song()]))
        #expect(grid.sections.first?.kind == "intro")
        #expect(grid.sections.first?.fromBar == 1)
        #expect(grid.sections.count == 2)
        #expect(grid.sections[1].fromBar == 5)
        #expect(grid.sections[1].inMS == 1_500 + 4 * 2_000)
        #expect(grid.barEnergy.count == grid.bars.count)
        #expect(grid.barEnergy[0] < grid.barEnergy[6])
    }

    @Test("The music counted on is the longest heard sound with a beat")
    func whichMusic() throws {
        var (document, id) = Self.video(soundAt: 0)
        let short = Layer.sound(SoundRef(durationMS: 5_000), name: "Whoosh",
                                time: LayerTime(inMS: 0, outMS: 5_000, sourceInMS: 0, sourceLengthMS: 5_000))
        document.addLayer(short)
        let analyses = [document.layer(id: id)!.sound!.id: Self.song(), short.sound!.id: Self.song()]
        #expect(document.musicGrid(analyses)?.layerID == id)
    }

    @Test("A loop laid twice end to end on one track counts its bars on from one copy into the next")
    func loopBed() throws {
        var document = PhotonzDocument(canvasSize: CGSize(width: 640, height: 360))
        document.durationMS = 40_000
        // A four bar loop at 120: beats every 500 ms from 0, 8 s long.
        let loop = MusicAnalysis(durationMS: 8_000, bpm: 120, beatsPerBar: 4, beatsMS: (0..<16).map { $0 * 500 },
                                 downbeats: [0, 4, 8, 12], sections: [.init(kind: "groove", startBar: 0, endBar: 4)],
                                 tempos: [.init(startMS: 0, bpm: 120)], energy: [Float](repeating: 0.5, count: 32))
        let ref = SoundRef(durationMS: 8_000)
        let first = document.addSound(ref, name: "Loop", atMS: 0)
        let second = document.addSound(ref, name: "Loop", atMS: 8_000)
        document.materializeTracks()
        let track = try #require(document.trackID(ofClip: first))
        document.updateLayer(id: second) { $0.trackID = track }
        let grid = try #require(document.musicGrid([ref.id: loop]))
        #expect(try grid.ms(of: MusicMoment(bar: 5)).get() == 8_000)
        #expect(try grid.ms(of: MusicMoment(bar: 6, beat: 2)).get() == 10_500)
        #expect(grid.bars.count == 8)
    }

    // MARK: Times an agent writes

    @Test("A cut written as a bar is cut at that bar's downbeat")
    func cutAtABar() throws {
        let (document, id) = Self.video(soundAt: 2_000)
        let analyses = [document.layer(id: id)!.sound!.id: Self.song()]
        let args: AgentJSON = ["seconds": "bar 5"]
        let resolved = try AgentMusicTime.resolve(tool: "cut", arguments: args, document: document, analyses: analyses).get()
        #expect(resolved["seconds"]?.doubleValue == 10.5)
    }

    @Test("Every key of set_keys may be written as a bar")
    func keysAtBars() throws {
        let (document, id) = Self.video(soundAt: 0)
        let analyses = [document.layer(id: id)!.sound!.id: Self.song()]
        let args: AgentJSON = ["layer": "x", "property": "opacity",
                               "keys": [["seconds": "bar 1", "value": 0], ["seconds": .number(3), "value": 100]]]
        let resolved = try AgentMusicTime.resolve(tool: "set_keys", arguments: args, document: document,
                                                  analyses: analyses).get()
        #expect(resolved["keys"]?.arrayValue?[0]["seconds"]?.doubleValue == 0.5)
        #expect(resolved["keys"]?.arrayValue?[1]["seconds"]?.doubleValue == 3.0)
    }

    @Test("A trim written as a bar keeps the clip's recording up to what plays at that bar")
    func trimToABar() throws {
        var (document, id) = Self.video(soundAt: 0)
        var clip = Layer.sound(SoundRef(durationMS: 60_000), name: "Talk",
                               time: LayerTime(inMS: 1_000, outMS: 21_000, sourceInMS: 5_000, sourceLengthMS: 60_000))
        clip.trackID = nil
        document.addLayer(clip)
        let analyses = [document.layer(id: id)!.sound!.id: Self.song()]
        let args: AgentJSON = ["clip": .string(clip.id.uuidString), "toSeconds": "bar 3"]
        let resolved = try AgentMusicTime.resolve(tool: "trim", arguments: args, document: document,
                                                  analyses: analyses).get()
        // Bar 3 is heard at 4.5 s; the clip, laid at 1 s reading from 5 s of
        // its recording, plays its 8.5 s there.
        #expect(resolved["toSeconds"]?.doubleValue == 8.5)
    }

    @Test("A bar with no music under the video says how to get some")
    func noMusic() {
        let document = PhotonzDocument(canvasSize: CGSize(width: 640, height: 360))
        let args: AgentJSON = ["seconds": "bar 5"]
        guard case .failure(let error) = AgentMusicTime.resolve(tool: "cut", arguments: args, document: document,
                                                                analyses: [:]) else {
            Issue.record("a bar resolved with no music")
            return
        }
        #expect(error.message.contains("music"))
    }

    @Test("A call with a bar in it is held for the music; one without is not")
    func requestWaits() {
        if case .success(.musicTime(let tool, _)) = AgentTools.request(tool: "cut", arguments: ["seconds": "bar 5"]) {
            #expect(tool == "cut")
        } else {
            Issue.record("cut at bar 5 was not held for the music")
        }
        if case .success(.cut) = AgentTools.request(tool: "cut", arguments: ["seconds": .number(2.5)]) {} else {
            Issue.record("cut at 2.5 s was held")
        }
        if case .failure(let error) = AgentTools.request(tool: "cut", arguments: ["seconds": "soon"]) {
            #expect(error.message.contains("bar"))
        } else {
            Issue.record("cut at soon was taken")
        }
    }
}
