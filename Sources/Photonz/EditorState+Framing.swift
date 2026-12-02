import Foundation
import PhotonzCore

// A recording framed as a card on a designed backdrop
// (`RecordingFraming.swift`): the Frame row on a recording's Properties picks
// a look for it, or for every recording at once. Each change is one edit, so
// Command Z takes it back.
extension EditorState {

    /// The recording the Frame row speaks for: the one picked clip, when it
    /// plays a recording, in a window that offers framing (Next, with time).
    var framingClip: Layer? {
        guard Experiments.shared.recordingFramingEnabled, documentHasTime,
              let layer = keyLayer, layer.isFrameableRecording else { return nil }
        return layer
    }

    /// How many recordings the edit holds, for the row's "every recording"
    /// choice.
    var frameableRecordingCount: Int { document?.frameableRecordingIDs.count ?? 0 }

    /// Frame one recording as `look`, or take its framing off.
    func setFraming(_ look: FramingLook?, onClip id: UUID) {
        guard !isClipLocked(id) else { return }
        perform { $0.frameRecordings(look, clips: [id]) }
        documentMomentChanged()
    }

    /// Frame every recording in the edit as `look`, in one step.
    func setFramingOnEveryRecording(_ look: FramingLook?) {
        guard let ids = document?.frameableRecordingIDs.filter({ !isClipLocked($0) }), !ids.isEmpty else { return }
        perform { $0.frameRecordings(look, clips: ids) }
        documentMomentChanged()
    }
}
