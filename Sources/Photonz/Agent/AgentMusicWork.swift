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
            return .json(Made(seconds: made.seconds, takes: takes(of: editor), placed: placed(in: editor)))
        case .listMusicTakes(let id):
            let editor = try video(id)
            return .json(Listed(takes: takes(of: editor), placed: placed(in: editor)))
        case .placeMusic(let id, let take):
            let editor = try video(id)
            guard editor.music.takes.indices.contains(take - 1) else {
                throw Failure(editor.music.takes.isEmpty
                              ? "place_music: no music has been made for this video yet. make_music makes some."
                              : "place_music: there are \(editor.music.takes.count) takes; take counts from 1.")
            }
            guard await editor.placeMusicTake(take - 1) != nil else {
                throw Failure("place_music: take \(take) could not go under the edit.")
            }
            return .json(Listed(takes: takes(of: editor), placed: placed(in: editor)))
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
    }

    struct Listed: Encodable {
        let takes: [Take]
        let placed: Placed?
    }

    private static func takes(of editor: EditorState) -> [Take] {
        let inUse = editor.placedMusicTake
        return editor.music.takes.enumerated().map { index, take in
            Take(take: index + 1, file: take.path, bpm: take.bpm, beats: take.beats, endsSeconds: take.ends,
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
