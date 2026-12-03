import Foundation
import PhotonzCore

/// A music clip's stems on the timeline (`SoundStems.swift`, `StemLanes`):
/// mute, solo and each stem's fader, each one step to undo.
extension EditorState {

    /// Whether any of these clips comes in stems, which gives the track its
    /// arrow.
    func trackHasStems(_ layerIDs: [UUID]) -> Bool {
        guard documentHasTime, let document else { return false }
        return layerIDs.contains { document.clip($0) { $0.soundStems?.isEmpty == false } }
    }

    func toggleStemMuted(_ clip: UUID, _ part: SoundStemPart) {
        guard let stem = document?.layer(id: clip)?.stem(part), !isClipLocked(clip) else { return }
        changeStems(of: clip) { $0.setStem(part, muted: !stem.isMuted) }
    }

    func toggleStemSoloed(_ clip: UUID, _ part: SoundStemPart) {
        guard let stem = document?.layer(id: clip)?.stem(part), !isClipLocked(clip) else { return }
        changeStems(of: clip) { $0.setStem(part, soloed: !stem.isSoloed) }
    }

    /// A stem's fader, keeping the shape its level line has.
    func setStemGain(_ clip: UUID, _ part: SoundStemPart, gain: Double) {
        guard let stem = document?.layer(id: clip)?.stem(part), !isClipLocked(clip) else { return }
        var level = stem.level ?? AudioLevel()
        level.gain = AudioLevel.bounded(gain)
        changeStems(of: clip) { $0.setStem(part, level: level) }
    }

    private func changeStems(of clip: UUID, _ change: @escaping (inout Layer) -> Void) {
        perform { $0.updateLayer(id: clip, change) }
        followAudio()
    }
}
