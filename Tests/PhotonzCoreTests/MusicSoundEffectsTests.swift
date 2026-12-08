import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// Sound effects cut from the video's own music (task
/// `sound-effects-made-from-the-video-s-own-music-a`): which bit of the song
/// one is cut from, where it lands, how loud it is set against the music, and
/// the track it goes on. The cutting itself is `PhotonzMedia`'s.
@Suite("Sound effects made from the video's own music")
struct MusicSoundEffectsTests {

    static func video(musicAt inMS: Int = 2_000, sourceIn: Int = 0, gainDB: Double = 0)
        -> (PhotonzDocument, UUID) {
        var document = PhotonzDocument(canvasSize: CGSize(width: 640, height: 360))
        document.durationMS = 40_000
        let ref = SoundRef(durationMS: 33_000)
        let time = LayerTime(inMS: inMS, outMS: inMS + 30_000, sourceInMS: sourceIn, sourceLengthMS: 33_000)
        var layer = Layer.sound(ref, name: "Song", time: time)
        if gainDB != 0 { layer.soundLevel = AudioLevel(clipGainDB: gainDB) }
        document.addLayer(layer)
        return (document, layer.id)
    }

    // MARK: The kinds

    @Test("Each kind lands where an editor lays it, at the level the reel method set")
    func kinds() {
        #expect(MusicEffectKind.allCases.map(\.title) == ["Tap", "Whoosh", "Riser", "Hit"])
        #expect(MusicEffectKind.tap.landing == .start)
        #expect(MusicEffectKind.whoosh.landing == .peak)
        #expect(MusicEffectKind.riser.landing == .end)
        #expect(MusicEffectKind.hit.landing == .start)
        #expect(MusicEffectKind.tap.overDB == -5)
        #expect(MusicEffectKind.whoosh.overDB == -4)
        #expect(MusicEffectKind.riser.overDB == 0)
        #expect(MusicEffectKind.hit.overDB == 2)
        #expect(MusicEffectKind(said: "impact") == .hit)
        #expect(MusicEffectKind(said: "Whoosh") == .whoosh)
        #expect(MusicEffectKind(said: "swell") == .riser)
        #expect(MusicEffectKind(said: "click") == .tap)
        #expect(MusicEffectKind(said: "kazoo") == nil)
    }

    // MARK: Where in the song

    @Test("The song heard at a moment: its file, where in it, and how loud it plays there")
    func heard() throws {
        let (document, id) = Self.video(musicAt: 2_000, sourceIn: 1_000, gainDB: -6)
        let heard = try #require(document.musicHeard(atMS: 5_000, musicLayer: id))
        #expect(heard.sourceMS == 4_000)
        #expect(heard.sound == document.layer(id: id)?.sound)
        #expect(abs(heard.gainDB - -6) < 0.01)
        #expect(heard.speed == 1)
        // Before the song starts, the first moment of it that plays.
        let early = try #require(document.musicHeard(atMS: 0, musicLayer: id))
        #expect(early.sourceMS == 1_000)
        #expect(early.isOutside)
    }

    @Test("A song cut into pieces is read where the piece under the moment reads")
    func heardInPieces() throws {
        var (document, id) = Self.video(musicAt: 0)
        let split = document.splitClip(id, atMS: 10_000)
        #expect(split)
        let heard = try #require(document.musicHeard(atMS: 12_000, musicLayer: id))
        #expect(heard.sourceMS == 12_000)
    }

    // MARK: Which moment of the song

    @Test("An attack is a 5 ms block well over the 40 ms before it, not still rising")
    func onsets() {
        var blocks = [Double](repeating: -60, count: 100)
        blocks[20] = -20; blocks[21] = -25
        blocks[50] = -30; blocks[51] = -22    // still rising at 50: the attack is 51
        blocks[53] = -21                      // too close behind 51
        blocks[90] = -55                      // not 9 dB over what came before
        let found = MusicEffectPicking.onsets(blockDB: blocks, minimumGapBlocks: 10)
        #expect(found == [20, 51])
    }

    @Test("The best moment not already used is chosen, and a used one is never chosen twice")
    func choosing() {
        let candidates: [MusicEffectPicking.Candidate] = [
            .init(score: 3, seconds: 4), .init(score: 9, seconds: 2), .init(score: 5, seconds: 7),
        ]
        #expect(MusicEffectPicking.choose(candidates, avoiding: [], apart: 1) == 2)
        #expect(MusicEffectPicking.choose(candidates, avoiding: [2.4], apart: 1) == 7)
        #expect(MusicEffectPicking.choose(candidates, avoiding: [2, 7.5], apart: 1) == 4)
        // All used: the next in turn, so it is still a different moment from the last.
        #expect(MusicEffectPicking.choose(candidates, avoiding: [2, 4, 7], apart: 1, turn: 1) == 7)
        #expect(MusicEffectPicking.choose([], avoiding: [], apart: 1) == nil)
    }

    // MARK: How loud

    @Test("The level is set from the loudest 400 ms of the effect against the music in the same 400 ms")
    func level() throws {
        let rate = 48_000.0
        let n = Int(rate * 2)
        // Music: a steady 1 kHz tone. Effect: silent but for a burst at 1 s.
        let music = (0..<n).map { Float(0.1 * sin(2 * .pi * 1_000 * Double($0) / rate)) }
        var effect = [Float](repeating: 0, count: n)
        for i in Int(rate)..<Int(rate * 1.4) { effect[i] = Float(0.4 * sin(2 * .pi * 1_000 * Double(i) / rate)) }
        let reading = try #require(MusicEffectLevel.loudest(effect: [effect, effect], music: [music, music],
                                                            sampleRate: rate))
        // Four times the amplitude is 12 dB.
        #expect(abs(reading.effectLUFS - reading.musicLUFS - 12) < 0.3)
        #expect(abs(Double(reading.startFrame) / rate - 1.0) < 0.06)
        // To land 5 under it comes down 17.
        #expect(abs(MusicEffectLevel.gainDB(reading, over: -5) - -17) < 0.3)
    }

    @Test("An effect over silence (no music there) is set by its own loudness instead")
    func levelOverSilence() throws {
        let rate = 48_000.0
        let effect = (0..<Int(rate)).map { Float(0.5 * sin(2 * .pi * 500 * Double($0) / rate)) }
        let reading = try #require(MusicEffectLevel.loudest(effect: [effect], music: [[Float](repeating: 0, count: effect.count)],
                                                            sampleRate: rate))
        #expect(reading.musicLUFS == MusicEffectLevel.quietMusicLUFS)
    }

    // MARK: Placing it

    @Test("A whoosh's peak lands on the moment, on a Sound Effects track of its own, one step")
    func placing() throws {
        var (document, music) = Self.video()
        let ref = SoundRef(durationMS: 800)
        let link = MusicEffectLink(kind: .whoosh, music: try #require(document.layer(id: music)?.sound?.id),
                                   sourceMS: 9_000, landsAtMS: 6_000)
        let placedId = document.placeMusicEffect(ref, link: link, landMS: 640, clipGainDB: -9)
        let id = try #require(placedId)
        let layer = try #require(document.layer(id: id))
        #expect(layer.time?.inMS == 5_360)
        #expect(layer.time?.outMS == 6_160)
        #expect(layer.name == "Whoosh")
        #expect(layer.musicEffect == link)
        #expect(layer.soundLevel?.clipGainDB == -9)
        let track = try #require(document.trackID(ofClip: id))
        #expect(track != document.trackID(ofClip: music))
        #expect(document.track(id: track)?.name == MusicEffectLink.trackName)
        #expect(document.track(id: track)?.kind == .audio)
        // No empty track is left behind on the way.
        #expect(document.timelineTracks.allSatisfy { !document.clipIDs(onTrack: $0.id).isEmpty
                                                     || !document.linkedSoundClipIDs(onTrack: $0.id).isEmpty })
        // The next one goes on the same track where it fits.
        var later = link
        later.landsAtMS = 9_000
        let placedSecond = document.placeMusicEffect(SoundRef(durationMS: 90), link: later, landMS: 0, clipGainDB: 0)
        let second = try #require(placedSecond)
        #expect(document.trackID(ofClip: second) == track)
        // One overlapping it gets a second effects track rather than sitting on the music.
        let placedThird = document.placeMusicEffect(SoundRef(durationMS: 800), link: link, landMS: 0, clipGainDB: 0)
        let third = try #require(placedThird)
        #expect(document.trackID(ofClip: third) != track)
        #expect(document.trackID(ofClip: third) != document.trackID(ofClip: music))
    }

    @Test("A riser landing near the start loses its head, not its landing")
    func placingAtTheStart() throws {
        var (document, music) = Self.video()
        let link = MusicEffectLink(kind: .riser, music: try #require(document.layer(id: music)?.sound?.id),
                                   sourceMS: 2_000, landsAtMS: 500)
        let placedId = document.placeMusicEffect(SoundRef(durationMS: 2_000), link: link, landMS: 2_000,
                                                        clipGainDB: 0)
        let id = try #require(placedId)
        let time = try #require(document.layer(id: id)?.time)
        #expect(time.inMS == 0)
        #expect(time.outMS == 500)
        #expect(time.sourceInMS == 1_500)
    }

    @Test("What was already cut from a song is known, so the next is different")
    func used() throws {
        var (document, music) = Self.video()
        let song = try #require(document.layer(id: music)?.sound?.id)
        #expect(document.musicEffectVariant(.tap, music: song) == 0)
        _ = document.placeMusicEffect(SoundRef(durationMS: 90), link: MusicEffectLink(kind: .tap, music: song,
                                      sourceMS: 3_000, landsAtMS: 1_000), landMS: 0, clipGainDB: 0)
        _ = document.placeMusicEffect(SoundRef(durationMS: 90), link: MusicEffectLink(kind: .hit, music: song,
                                      sourceMS: 8_000, landsAtMS: 4_000), landMS: 0, clipGainDB: 0)
        #expect(document.musicEffectVariant(.tap, music: song) == 1)
        #expect(document.musicEffectVariant(.whoosh, music: song) == 0)
        #expect(document.musicEffectSourcesMS(music: song).sorted() == [3_000, 8_000])
    }

    @Test("A link is written and read back, and a copy of the layer keeps it")
    func codable() throws {
        let link = MusicEffectLink(kind: .hit, music: UUID(), sourceMS: 1_234, landsAtMS: 5_000, variant: 2)
        let data = try JSONEncoder().encode(link)
        #expect(try JSONDecoder().decode(MusicEffectLink.self, from: data) == link)
        var layer = Layer.sound(SoundRef(durationMS: 100), name: "Hit", time: LayerTime(inMS: 0, outMS: 100))
        layer.musicEffect = link
        #expect(layer.reidentified().musicEffect == link)
    }

    // MARK: An agent's call

    @Test("add_sound_effect is read as a kind and a moment, and says what it needs")
    func agentCall() throws {
        func call(_ json: String) throws -> Result<AgentRequest, AgentToolError> {
            AgentTools.request(tool: "add_sound_effect", arguments: try AgentJSON.parse(Data(json.utf8)))
        }
        guard case .success(.addSoundEffect(nil, .whoosh, 9.375)) = try call(#"{"kind": "whoosh", "seconds": 9.375}"#)
        else { Issue.record("a whoosh at 9.375 s was not read: \(try call(#"{"kind": "whoosh", "seconds": 9.375}"#))"); return }
        guard case .success(.addSoundEffect(nil, .hit, nil)) = try call(#"{"kind": "hit"}"#)
        else { Issue.record("a hit at the playhead was not read"); return }
        guard case .failure(let error) = try call(#"{"kind": "kazoo"}"#) else {
            Issue.record("an unknown kind was taken"); return
        }
        #expect(error.message.contains("tap, whoosh, riser, hit"))
        #expect(AgentMusicTime.fields["add_sound_effect"] == ["seconds"])
    }
}
