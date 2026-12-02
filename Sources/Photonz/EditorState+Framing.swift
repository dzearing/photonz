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

    /// The room round one framed recording's card, as a share of the frame,
    /// or back to its look's own.
    func setFramingInset(_ share: Double?, onClip id: UUID) {
        guard !isClipLocked(id) else { return }
        perform { $0.setFramingInset(share, clips: [id]) }
        documentMomentChanged()
    }

    /// Whether a zoom on one framed recording grows its card to fill the frame.
    func setFramingZoomFillsFrame(_ on: Bool, onClip id: UUID) {
        guard !isClipLocked(id) else { return }
        perform { $0.setFramingZoomFillsFrame(on, clips: [id]) }
        documentMomentChanged()
    }
}
