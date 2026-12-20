import Foundation
import PhotonzCore

/// What make_music, list_music_takes and place_music do in the running app
/// (`MusicMaking.swift`): Sequence > Make Music's request, its takes, and its
/// Use button. A placed take lands as one step to undo.
@MainActor
enum AgentMusicWork {

    typealias Failure = AgentWork.Failure
    typealias Answer = AgentWork.Answer

    static func answer(_ request: AgentRequest) async throws -> Answer {
        switch request {
        case .makeMusic(let id, let call):
            let editor = try video(id)
            let made = try await editor.makeMusic(call)
            return .json(Made(seconds: made.seconds, takes: takes(of: editor), placed: placed(in: editor),
                              note: call.note))
        case .listMusicTakes(let id):
            let editor = try video(id)
            return .json(Listed(takes: takes(of: editor), placed: placed(in: editor)))
        case .placeMusic(let id, let take, let seconds, let peak, let layer):
            let editor = try video(id)
            guard editor.music.takes.indices.contains(take - 1) else {
                throw Failure(editor.music.takes.isEmpty
                              ? "place_music: no music has been made for this video yet. make_music makes some."
                              : "place_music: there are \(editor.music.takes.count) takes; take counts from 1.")
            }
            guard let (_, fit) = await editor.placeMusicTakeFitted(take - 1, seconds: seconds, peakSeconds: peak,
                                                                     asLayer: layer) else {
                throw Failure("place_music: take \(take) could not go under the edit.")
            }
            return .json(Listed(takes: takes(of: editor), placed: placed(in: editor), recut: fit.map(Recut.init)))
        case .listMusicPresets:
            return .json(PresetList(presets: MusicPresets.library.presets.map(PresetInfo.init)))
        case .listMusicGenres:
            return .json(MusicGenreListing(MusicFamily.all))
        case .placeMusicPreset(let id, let call):
            let editor = try video(id)
            let library = MusicPresets.library
            guard let (preset, note) = library.pick(named: call.preset) else {
                throw Failure("place_music_preset: there is no preset called \(call.preset). list_music_presets lists "
                              + (library.presets.isEmpty ? "none on this build." : "them: "
                                 + library.presets.map(\.id).joined(separator: ", ") + "."))
            }
            guard let (clip, fit) = await editor.placeMusicPreset(preset, seconds: call.seconds,
                                                                  peakSeconds: call.peakSeconds) else {
                throw Failure("place_music_preset: \(preset.name) could not go under the edit at that length.")
            }
            let track = editor.document?.trackID(ofClip: clip)
            return .json(PresetPlaced(
                preset: preset.id, clip: clip.uuidString, track: track.flatMap { editor.document?.track(id: $0)?.name },
                trackID: track?.uuidString, startSeconds: Double(editor.musicStartMS) / 1000,
                seconds: fit.seconds, bpm: preset.bpm, peakSeconds: fit.cueAt.map(Self.round),
                finalHitSeconds: fit.fadesDown ? nil : Self.round(fit.endAt),
                fadeOutSeconds: fit.fadesDown ? Self.round(fit.fadeOut) : nil,
                sections: fit.sections.map { PresetSection(kind: $0.kind, atSeconds: Self.round($0.at)) },
                bars: fit.bars.map(Self.round), beats: fit.beats.map(Self.round),
                joins: fit.joins.map(Self.round), note: note))
        case .addSoundEffect(let id, let kind, let seconds):
            let editor = try video(id)
            guard editor.musicForEffects != nil else {
                throw Failure("add_sound_effect: there is no music under this video to cut one from. "
                              + "make_music, place_music_preset or add_clip with a song puts some there first.")
            }
            let at = seconds.map { Int(($0 * 1000).rounded()) } ?? editor.documentTimeMS
            guard let id = await editor.addMusicEffect(kind, atMS: at), let document = editor.document,
                  let layer = document.layer(id: id), let time = layer.time else {
                throw Failure("add_sound_effect: no \(kind.rawValue) could be cut from the music at that moment.")
            }
            let track = document.trackID(ofClip: id)
            return .json(EffectPlaced(
                clip: id.uuidString, kind: kind.rawValue, track: track.flatMap { document.track(id: $0)?.name },
                startSeconds: Self.round(Double(time.inMS) / 1000), endSeconds: Self.round(Double(time.outMS) / 1000),
                landsAtSeconds: Self.round(Double(at) / 1000),
                gainDB: Self.round(layer.soundLevel?.clipGainDB ?? 0),
                fromSongSeconds: layer.musicEffect.map { Self.round(Double($0.sourceMS) / 1000) }))
        default:
            throw Failure("That is not a music tool.")
        }
    }

    private static func video(_ id: String?) throws -> EditorState {
        let editor = try AgentDocuments.editor(id).get()
        let document = try AgentWork.document(of: editor)
        guard document.hasTime else {
            throw Failure("\(AgentWork.title(of: editor)) is a picture, not a video. new_video makes one.")
        }
        guard Experiments.shared.makeMusicEnabled else { throw Failure("Make Music is switched off in this build.") }
        return editor
    }

    struct Take: Encodable {
        let take: Int
        let file: String
        /// What the model was started from: the same words, length, tempo and
        /// seed make the same take again.
        let seed: Int
        let bpm: Double?
        let beats: [Double]
        let endsSeconds: Double
        let realEnding: Bool
        let endsWithinBeat: Bool
        let peakSeconds: Double?
        let jumpDB: Double?
        let inUse: Bool
    }

    struct Placed: Encodable {
        let take: Int
        let clip: String
        let track: String?
        let trackID: String?
        let inSeconds: Double
        let outSeconds: Double
    }

    struct Made: Encodable {
        let seconds: Double
        let takes: [Take]
        let placed: Placed?
        /// The genre asked for is retired, and what was made instead.
        let note: String?
    }

    struct Listed: Encodable {
        let takes: [Take]
        let placed: Placed?
        var recut: Recut? = nil
    }

    /// How a take was re-cut to the edit, on the music's own clock (from
    /// where it starts): where its hit, sections and joins land.
    struct Recut: Encodable {
        let seconds: Double
        let peakSeconds: Double?
        /// Nil when the cut fades down instead (its hit would not land).
        let finalHitSeconds: Double?
        /// How long it fades down at the end, when it does.
        let fadeOutSeconds: Double?
        let sections: [PresetSection]
        let joins: [Double]
        let pieces: Int
        let drumsOutUntilSeconds: Double?

        init(_ fit: MusicTakeFit) {
            seconds = AgentMusicWork.round(fit.fit.seconds)
            peakSeconds = fit.cueAt.map(AgentMusicWork.round)
            finalHitSeconds = fit.fit.fadesDown ? nil : AgentMusicWork.round(fit.fit.endAt)
            fadeOutSeconds = fit.fit.fadesDown ? AgentMusicWork.round(fit.fit.fadeOut) : nil
            sections = fit.fit.sections.map { PresetSection(kind: $0.kind, atSeconds: AgentMusicWork.round($0.at)) }
            joins = fit.joins.map(AgentMusicWork.round)
            pieces = fit.pieces.count
            drumsOutUntilSeconds = fit.drums.flatMap { $0.points.last.map { Double($0.atMS + fit.delayMS) / 1000 } }
        }
    }

    struct PresetSection: Encodable {
        let kind: String
        let atSeconds: Double
    }

    struct PresetInfo: Encodable {
        let id: String
        let name: String
        let bpm: Double?
        let key: String?
        let builds: Bool
        let sourceSeconds: Double
        let sections: [PresetSection]

        init(_ p: MusicPreset) {
            id = p.id
            name = p.name
            bpm = p.bpm
            key = p.key
            builds = p.cueBar != nil
            sourceSeconds = p.seconds
            sections = p.sections.compactMap { s in
                p.bars.indices.contains(s.startBar) ? PresetSection(kind: s.kind, atSeconds: AgentMusicWork.round(p.bars[s.startBar])) : nil
            }
        }
    }

    struct PresetList: Encodable {
        let presets: [PresetInfo]
    }

    /// What add_sound_effect answers.
    struct EffectPlaced: Encodable {
        let clip: String
        let kind: String
        let track: String?
        let startSeconds: Double
        let endSeconds: Double
        let landsAtSeconds: Double
        let gainDB: Double
        let fromSongSeconds: Double?
    }

    struct PresetPlaced: Encodable {
        let preset: String
        let clip: String
        let track: String?
        let trackID: String?
        let startSeconds: Double
        let seconds: Double
        let bpm: Double?
        let peakSeconds: Double?
        /// Nil when the music fades down instead (its hit would not land).
        let finalHitSeconds: Double?
        /// How long it fades down at the end, when it does.
        let fadeOutSeconds: Double?
        let sections: [PresetSection]
        let bars: [Double]
        let beats: [Double]
        let joins: [Double]
        /// The preset asked for is retired, and what plays instead.
        let note: String?
    }

    nonisolated static func round(_ t: Double) -> Double { (t * 1000).rounded() / 1000 }

    private static func takes(of editor: EditorState) -> [Take] {
        let inUse = editor.placedMusicTake
        return editor.music.takes.enumerated().map { index, take in
            Take(take: index + 1, file: take.path, seed: take.seed, bpm: take.bpm, beats: take.beats, endsSeconds: take.ends,
                 realEnding: take.realEnding, endsWithinBeat: take.endsWithinBeat, peakSeconds: take.peak,
                 jumpDB: take.jump, inUse: inUse == index)
        }
    }

    private static func placed(in editor: EditorState) -> Placed? {
        guard let index = editor.placedMusicTake, let clip = editor.music.placedClip,
              let document = editor.document, let time = document.layer(id: clip)?.time else { return nil }
        let track = document.trackID(ofClip: clip)
        return Placed(take: index + 1, clip: clip.uuidString, track: track.flatMap { document.track(id: $0)?.name },
                      trackID: track?.uuidString, inSeconds: Double(time.inMS) / 1000,
                      outSeconds: Double(time.outMS) / 1000)
    }
}
