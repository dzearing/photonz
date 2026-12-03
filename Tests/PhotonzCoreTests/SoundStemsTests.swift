import CoreGraphics
import Foundation
import PhotonzCore
import Testing

/// A piece of music that carries its parts (drums, bass, chords and pads,
/// lead and voices) as stems that add back up to it (`SoundStems.swift`).
///
/// The whole point is that the one plan both the player and the export read
/// (`AudioMix.swift`) plays the stems in place of the take, each at its own
/// level, so muting the drums is heard and exported the same way.
@Suite("Music in stems: each part its own level, mute and solo")
struct SoundStemsTests {

    static let take = SoundRef(durationMS: 10_000)
    static let drums = SoundRef(durationMS: 10_000)
    static let bass = SoundRef(durationMS: 10_000)
    static let chords = SoundRef(durationMS: 10_000)
    static let lead = SoundRef(durationMS: 10_000)

    static func stems() -> [SoundStem] {
        [SoundStem(part: .drums, sound: drums), SoundStem(part: .bass, sound: bass),
         SoundStem(part: .chords, sound: chords), SoundStem(part: .lead, sound: lead)]
    }

    static func document(stems: [SoundStem]? = SoundStemsTests.stems(), atMS: Int = 1000) -> (PhotonzDocument, UUID) {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 100, height: 100), layers: [])
        let id = doc.addSound(take, name: "Music, take 1", atMS: atMS, stoppingWithThePicture: false)
        doc.updateLayer(id: id) { $0.soundStems = stems }
        return (doc, id)
    }

    // MARK: - What plays

    @Test("Untouched, every stem plays where the take would, at the take's level, each on its own fader")
    func everyStemPlaysInPlaceOfTheTake() {
        let (doc, id) = Self.document()
        let mix = doc.audioMix()
        #expect(mix.count == 4)
        #expect(Set(mix.map(\.sound.id)) == Set(Self.stems().map(\.sound.id)))
        #expect(!mix.contains { $0.sound.id == Self.take.id })
        for segment in mix {
            #expect(segment.layerID == id)
            #expect(segment.startMS == 1000)
            #expect(segment.lengthMS == 10_000)
            #expect(segment.sourceInMS == 0)
            #expect(segment.gain(atMS: 5000) == 1)
            #expect(segment.stems?.whole == Self.take)
            #expect(segment.stems?.parts == Self.stems().map(\.sound))
        }
        // A player keeps one fader per voice of a layer: four stems, four.
        #expect(Set(mix.map(\.voice)).count == 4)
    }

    @Test("A layer with no stems plays exactly as it always did")
    func noStemsIsTheOldMix() {
        let (doc, _) = Self.document(stems: nil)
        let mix = doc.audioMix()
        #expect(mix.count == 1)
        #expect(mix.first?.sound == Self.take)
        #expect(mix.first?.stems == nil)
        #expect(mix.first?.voice == 0)
    }

    @Test("A muted stem is not heard, and nothing else changes")
    func mutedStemIsLeftOut() {
        var (doc, id) = Self.document()
        doc.updateLayer(id: id) { $0.setStem(.drums, muted: true) }
        let mix = doc.audioMix()
        #expect(mix.count == 3)
        #expect(!mix.contains { $0.sound == Self.drums })
        // The fader each stem is on does not move when another goes quiet.
        let (whole, _) = Self.document()
        let voices = Dictionary(uniqueKeysWithValues: whole.audioMix().map { ($0.sound.id, $0.voice) })
        for segment in mix { #expect(voices[segment.sound.id] == segment.voice) }
    }

    @Test("Solo plays only the soloed stems; a stem both muted and soloed stays quiet")
    func soloPlaysOnlyTheSoloed() {
        var (doc, id) = Self.document()
        doc.updateLayer(id: id) { $0.setStem(.bass, soloed: true) }
        #expect(doc.audioMix().map(\.sound) == [Self.bass])
        doc.updateLayer(id: id) { $0.setStem(.drums, soloed: true) }
        #expect(Set(doc.audioMix().map(\.sound)) == [Self.bass, Self.drums])
        doc.updateLayer(id: id) { $0.setStem(.drums, muted: true) }
        #expect(doc.audioMix().map(\.sound) == [Self.bass])
    }

    @Test("Every stem muted is silence, not the take")
    func allMutedIsSilence() {
        var (doc, id) = Self.document()
        for part in SoundStemPart.allCases { doc.updateLayer(id: id) { $0.setStem(part, muted: true) } }
        #expect(doc.audioMix().isEmpty)
    }

    @Test("A stem's own level multiplies the clip's, keyed points and all, on the layer's own clock")
    func stemLevelMultipliesTheClipLevel() throws {
        var (doc, id) = Self.document()
        doc.updateLayer(id: id) {
            $0.setSoundLevel(AudioLevel(gain: 0.5))
            // The drums out for the first two seconds of the layer, back by three.
            $0.setStem(.drums, level: AudioLevel(points: [AudioLevelPoint(atMS: 2000, gain: 0),
                                                           AudioLevelPoint(atMS: 3000, gain: 1)]))
        }
        let mix = doc.audioMix()
        let drums = try #require(mix.first { $0.sound == Self.drums })
        let bass = try #require(mix.first { $0.sound == Self.bass })
        #expect(drums.gain(atMS: 1000 + 1000) == 0)
        #expect(abs(drums.gain(atMS: 1000 + 2500) - 0.25) < 0.0001)
        #expect(drums.gain(atMS: 1000 + 6000) == 0.5)
        #expect(bass.gain(atMS: 1000 + 1000) == 0.5)
        #expect(bass.gain(atMS: 1000 + 6000) == 0.5)
    }

    @Test("A stem whose level is pulled all the way down is left out of the mix")
    func silentStemLevelIsLeftOut() {
        var (doc, id) = Self.document()
        doc.updateLayer(id: id) { $0.setStem(.lead, level: AudioLevel(gain: 0)) }
        #expect(!doc.audioMix().contains { $0.sound == Self.lead })
        #expect(doc.audioMix().count == 3)
    }

    @Test("An EQ or compressor on the clip is heard on every stem, each from its own shaped copy")
    func effectsReachEveryStem() throws {
        var (doc, id) = Self.document()
        doc.updateLayer(id: id) {
            var level = AudioLevel()
            level.addEffect(.eq)
            level.eq = SoundEQ(lowCutHz: 120, lowDB: 0, highDB: 3)
            $0.setSoundLevel(level)
        }
        let mix = doc.audioMix()
        #expect(mix.count == 4)
        for segment in mix {
            let cleaning = try #require(segment.sound.cleaning)
            #expect(cleaning.eq?.lowCutHz == 120)
            #expect(Self.stems().map(\.sound.id).contains(cleaning.sourceID))
            // Measured against the take as it is shaped, among stems shaped alike.
            #expect(segment.stems?.whole.cleaning?.sourceID == Self.take.id)
            #expect(segment.stems?.parts.contains(segment.sound) == true)
        }
    }

    @Test("A clip cut into pieces plays every stem in every piece")
    func piecesTimesStems() {
        var (doc, id) = Self.document()
        let split = doc.splitClip(id, atMS: 4000)
        #expect(split)
        let mix = doc.audioMix()
        #expect(mix.count == 8)
        let starts = Dictionary(grouping: mix, by: \.startMS).mapValues(\.count)
        #expect(starts == [1000: 4, 4000: 4])
    }

    @Test("A muted or outsoloed track silences every stem on it")
    func mutedTrackSilencesStems() throws {
        var (doc, id) = Self.document()
        doc.materializeTracks()
        let track = try #require(doc.trackID(ofClip: id))
        doc.updateTrack(track) { $0.isMuted = true }
        #expect(doc.audioMix().isEmpty)
    }

    // MARK: - Kept, copied and found again

    @Test("A document never given stems is written exactly as before")
    func noStemsWritesNothingNew() throws {
        let (doc, _) = Self.document(stems: nil)
        let json = try #require(String(data: JSONEncoder().encode(doc), encoding: .utf8))
        #expect(!json.contains("soundStems"))
    }

    @Test("Stems, their levels, mutes and solos come back from a saved document")
    func stemsRoundTrip() throws {
        var (doc, id) = Self.document()
        doc.updateLayer(id: id) {
            $0.setStem(.drums, muted: true)
            $0.setStem(.bass, soloed: true)
            $0.setStem(.chords, level: AudioLevel(gain: 0.25))
        }
        let back = try JSONDecoder().decode(PhotonzDocument.self, from: JSONEncoder().encode(doc))
        #expect(back.layer(id: id)?.soundStems == doc.layer(id: id)?.soundStems)
    }

    @Test("A copy of a clip carries its stems")
    func copyCarriesStems() throws {
        let (doc, id) = Self.document()
        let layer = try #require(doc.layer(id: id))
        #expect(layer.duplicated().soundStems == layer.soundStems)
    }

    @Test("A project's media list names every stem's file, so a saved edit finds them again")
    func projectMediaListsStems() {
        let (doc, _) = Self.document()
        let sounds = ProjectMedia.references(in: doc).compactMap { media -> UUID? in
            if case .sound(let sound) = media { return sound.id }
            return nil
        }
        for stem in Self.stems() { #expect(sounds.contains(stem.sound.id)) }
        #expect(sounds.contains(Self.take.id))
    }

    @Test("Stems are named the way a person says them")
    func partNames() {
        #expect(SoundStemPart.drums.name == "Drums")
        #expect(SoundStemPart.bass.name == "Bass")
        #expect(SoundStemPart.chords.name == "Chords and pads")
        #expect(SoundStemPart.lead.name == "Lead and voices")
        #expect(SoundStemPart.allCases.map(\.shortName) == ["Drums", "Bass", "Chords", "Lead"])
        #expect(SoundStemPart(word: "vocals") == .lead)
        #expect(SoundStemPart(word: "other") == .chords)
        #expect(SoundStemPart(word: "Drums") == .drums)
        #expect(SoundStemPart(word: "kazoo") == nil)
    }

    // MARK: - How loud it gets

    @Test("Four stems at their level read as loud as the take they add up to, not four times")
    func headroomCountsStemsAsTheirTake() {
        let (doc, _) = Self.document()
        let mix = doc.audioMix()
        func flat(_ level: Float) -> Waveform {
            Waveform(peaks: Array(repeating: level, count: 10_000 / Waveform.bucketMS))
        }
        // Each stem peaks near the take on its own; together they are the take.
        let peaks: [UUID: Waveform] = [Self.take.id: flat(0.9), Self.drums.id: flat(0.8),
                                       Self.bass.id: flat(0.6), Self.chords.id: flat(0.5),
                                       Self.lead.id: flat(0.1)]
        let reading = AudioHeadroom.reading(of: mix, peaks: peaks)
        #expect(abs(reading.peak - 0.9) < 0.001)
        #expect(!reading.isOver)
        // The stems' own peaks, added, would have said it was over.
        let naive = 0.8 + 0.6 + 0.5 + 0.1
        #expect(naive > 1)
    }

    @Test("With the drums muted the rest read as their share of the take")
    func headroomWithAStemMuted() {
        var (doc, id) = Self.document()
        doc.updateLayer(id: id) { $0.setStem(.drums, muted: true) }
        func flat(_ level: Float) -> Waveform {
            Waveform(peaks: Array(repeating: level, count: 10_000 / Waveform.bucketMS))
        }
        let peaks: [UUID: Waveform] = [Self.take.id: flat(1.0), Self.drums.id: flat(0.5),
                                       Self.bass.id: flat(0.25), Self.chords.id: flat(0.25),
                                       Self.lead.id: flat(0)]
        let reading = AudioHeadroom.reading(of: doc.audioMix(), peaks: peaks)
        #expect(abs(reading.peak - 0.5) < 0.001)
    }

    @Test("Where the take's shape is not read yet, each stem counts at its own peak")
    func headroomFallsBackToEachStem() {
        let (doc, _) = Self.document()
        func flat(_ level: Float) -> Waveform {
            Waveform(peaks: Array(repeating: level, count: 10_000 / Waveform.bucketMS))
        }
        let peaks: [UUID: Waveform] = [Self.drums.id: flat(0.2), Self.bass.id: flat(0.2),
                                       Self.chords.id: flat(0.2), Self.lead.id: flat(0.2)]
        let reading = AudioHeadroom.reading(of: doc.audioMix(), peaks: peaks)
        #expect(abs(reading.peak - 0.8) < 0.001)
    }

    @Test("The sounds a mix reads to measure itself include each stem's take and siblings")
    func soundsToMeasure() {
        var (doc, id) = Self.document()
        doc.updateLayer(id: id) { $0.setStem(.drums, muted: true) }
        let measured = Set(doc.audioMix().flatMap(\.soundsToMeasure).map(\.id))
        #expect(measured == Set([Self.take, Self.drums, Self.bass, Self.chords, Self.lead].map(\.id)))
    }
}

/// An agent reaches the stems the way it reaches a sound's level: set_sound
/// with a stem, and read_document lists each stem (acceptance 4 of
/// `music-comes-as-stems-drums-bass-chords-lead-and`).
@Suite("Music in stems: what an agent reads and sets")
struct SoundStemsAgentTests {

    static let context = AgentDocumentRead.Context(id: "d1", title: "T", file: nil, playheadMS: 0, canUndo: false, canRedo: false)

    static func request(_ json: String) throws -> Result<AgentRequest, AgentToolError> {
        AgentTools.request(tool: "set_sound", arguments: try AgentJSON.parse(Data(json.utf8)))
    }

    static func document() -> (PhotonzDocument, UUID) {
        var doc = PhotonzDocument.emptyVideo(size: CGSize(width: 1920, height: 1080), lengthMS: 20_000)
        let id = doc.addSound(SoundStemsTests.take, name: "Music, take 1", atMS: 2000, stoppingWithThePicture: false)
        doc.updateLayer(id: id) { $0.soundStems = SoundStemsTests.stems() }
        return (doc, id)
    }

    @Test("set_sound takes a stem by its name, and mute and solo with it")
    func asked() throws {
        guard case .setSound(_, let change) = try Self.request(#"{"layer": "L", "stem": "drums", "muted": true}"#).get()
        else { Issue.record("not set_sound"); return }
        #expect(change.stem == .drums && change.muted == true)
        guard case .setSound(_, let other) = try Self.request(#"{"layer": "L", "stem": "Chords and pads", "soloed": false, "volumeDB": -6}"#).get()
        else { Issue.record("not set_sound"); return }
        #expect(other.stem == .chords && other.soloed == false && other.volumeDB == -6)
        guard case .failure(let kazoo) = try Self.request(#"{"layer": "L", "stem": "kazoo", "muted": true}"#)
        else { Issue.record("a stem called kazoo was taken"); return }
        #expect(kazoo.message.contains("drums, bass, chords"))
        guard case .failure(let bare) = try Self.request(#"{"layer": "L", "muted": true}"#)
        else { Issue.record("mute with no stem was taken"); return }
        #expect(bare.message.contains("stem"))
    }

    @Test("A stem's volume and level line land on the stem, its mute and solo too, and the clip's own level is left alone")
    func landsOnTheStem() throws {
        var (doc, id) = Self.document()
        let stem = try doc.agentStemChange(AgentSoundChange(layer: id.uuidString, volumeDB: -6, level: [
            .init(atMS: 4000, dB: -90), .init(atMS: 4010, dB: -90), .init(atMS: 8000, dB: -90), .init(atMS: 8010, dB: 0),
        ], stem: .drums, muted: false)).get()
        #expect(stem.part == .drums)
        #expect(abs((stem.level?.gain ?? 1) - 0.5012) < 0.001)
        // The drums out from 4 to 8 s on the video's clock: 2 to 6 s of the clip.
        #expect(stem.level?.gain(atLayerMS: 4000) == 0)
        #expect(stem.muted == nil)
        doc.updateLayer(id: id) { $0.replaceStem(stem) }
        #expect(doc.layer(id: id)?.soundLevel == nil)
        let gone = doc.audioMix().first { $0.sound == SoundStemsTests.drums }
        #expect(gone?.gain(atMS: 6000) == 0)
        #expect((gone?.gain(atMS: 9000) ?? 0) > 0.49)

        let muted = try doc.agentStemChange(AgentSoundChange(layer: id.uuidString, stem: .bass, muted: true)).get()
        doc.updateLayer(id: id) { $0.replaceStem(muted) }
        #expect(!doc.audioMix().contains { $0.sound == SoundStemsTests.bass })
    }

    @Test("A stem refuses what it has no row for, and a clip with no stems says so")
    func refusals() throws {
        let (doc, id) = Self.document()
        guard case .failure(let eq) = doc.agentStemChange(AgentSoundChange(layer: id.uuidString, eq: .set(.init(lowCutHz: 80)), stem: .bass))
        else { Issue.record("an EQ on a stem was taken"); return }
        #expect(eq.message.contains("whole clip"))
        var plain = PhotonzDocument.emptyVideo(size: CGSize(width: 1920, height: 1080), lengthMS: 20_000)
        let voice = plain.addSound(SoundRef(durationMS: 5000), name: "Voice", atMS: 0)
        guard case .failure(let none) = plain.agentStemChange(AgentSoundChange(layer: voice.uuidString, stem: .drums, muted: true))
        else { Issue.record("a stem of a voice was taken"); return }
        #expect(none.message.contains("no stems"))
    }

    @Test("read_document lists a clip's stems with their mutes, solos and levels, on the video's clock")
    func readBack() throws {
        var (doc, id) = Self.document()
        doc.updateLayer(id: id) {
            $0.setStem(.drums, muted: true)
            $0.setStem(.bass, level: AudioLevel(gain: 0.5, points: [AudioLevelPoint(atMS: 1000, gain: 1), AudioLevelPoint(atMS: 2000, gain: 0)]))
        }
        let clip = try #require(AgentDocumentRead.make(doc, context: Self.context).tracks?.flatMap(\.clips).first { $0.layer == id.uuidString })
        let stems = try #require(clip.stems)
        #expect(stems.map(\.stem) == ["drums", "bass", "chords", "lead"])
        #expect(stems[0].muted == true && stems[0].volumeDB == nil)
        #expect(stems[1].volumeDB == -6)
        #expect(stems[1].level?.map(\.seconds) == [3, 4])
        #expect(stems[2].muted == nil && stems[2].level == nil)
        #expect(stems[3].name == "Lead and voices")
    }
}
