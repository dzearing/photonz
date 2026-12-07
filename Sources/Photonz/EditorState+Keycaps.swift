import CoreGraphics
import Foundation
import PhotonzCore
import PhotonzMedia

// Keycaps and callouts on a recording (`Keycaps.swift`, `FootagePin.swift`):
// the Keycaps row on the clip's Properties draws the shortcuts the recording
// kept, and Add Callout on the canvas's right-click pins a label to the spot
// clicked. Every change is an ordinary edit, so Command Z takes it back.
extension EditorState {

    /// The recording clip the Keycaps row speaks for: the clip the Clicks row
    /// speaks for, since both are settings of what the recorder took down.
    var keycapClip: Layer? { clickEffectClip }

    /// The clip's keycaps as they stand, or how new ones start.
    func keycaps(ofClip id: UUID) -> KeycapEffect {
        document?.layer(id: id)?.keycaps ?? KeycapEffect()
    }

    /// The shortcuts the clip shows: the kept copy, or the record beside the file.
    func keystrokes(ofClip id: UUID) -> [RecordedKeystroke] {
        guard let layer = document?.layer(id: id) else { return [] }
        return layer.keystrokes(recorded: recordedPointerTrack(ofClip: id)?.keystrokes)
    }

    /// Why the Keycaps row cannot be turned on, for its tooltip, or nil when it can.
    func keycapsUnavailableReason(onClip id: UUID) -> String? {
        keystrokes(ofClip: id).isEmpty ? "No shortcuts were kept. Turn on Keep Shortcuts before recording." : nil
    }

    /// Change the clip's keycaps: one edit, keeping the recorded shortcuts in
    /// the document the first time they are turned on.
    func changeKeycaps(onClip id: UUID, _ change: @escaping (inout KeycapEffect) -> Void) {
        guard !isClipLocked(id) else { return }
        let recorded = recordedPointerTrack(ofClip: id)?.keystrokes
        perform { $0.setKeycaps(onClip: id, recorded: recorded, change) }
    }

    func setKeycapsOn(_ on: Bool, onClip id: UUID) {
        guard !on || keycapsUnavailableReason(onClip: id) == nil else { return }
        changeKeycaps(onClip: id) { $0.isOn = on }
    }

    // MARK: Callouts

    /// Whether Add Callout can pin to this clip at the playhead.
    func canAddCallout(toClip id: UUID) -> Bool {
        guard documentHasTime, !isClipLocked(id), let layer = document?.layer(id: id),
              layer.movie != nil, let time = layer.time else { return false }
        return time.contains(ms: documentTimeMS)
    }

    /// Pin a callout to the spot of a clip's recording under a canvas point,
    /// at the playhead, and pick it so its label can be typed straight away.
    @discardableResult
    func addCallout(toClip id: UUID, at canvasPoint: CGPoint) -> UUID? {
        guard canAddCallout(toClip: id) else { return nil }
        let ms = documentTimeMS
        var made: UUID?
        perform { made = $0.addCallout(toClip: id, atMS: ms, canvasPoint: canvasPoint) }
        if let made { selectLayer(made) }
        return made
    }
}
