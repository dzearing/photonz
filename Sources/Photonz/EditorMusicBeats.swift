import Foundation
import Observation
import PhotonzCore

/// The music under an open video, as Photonz heard it: its beats, bars and
/// sections on the video's clock (`MusicGrid`), for the timeline to draw and
/// for every edit to catch on (the music-drives-the-cut task, 2026-12-02).
///
/// What was heard is kept by `MusicHearing`, once per song. This holds the
/// answers for the sounds in this window and the grid worked out from them,
/// worked out again only when the music in the document changes (a sound
/// added, moved, trimmed, cut or hidden), never on an edit to anything else.
@MainActor @Observable
final class EditorMusicBeats {
    /// What was heard, by sound id: written when an answer lands, which is
    /// what tells the timeline to draw the beats.
    private(set) var heard: [UUID: MusicAnalysis] = [:]

    @ObservationIgnored private var asking: Set<UUID> = []
    @ObservationIgnored private var kept: (key: Int, heardCount: Int, grid: MusicGrid?)?

    /// The music bars and beats are counted on in `document`, or nil where
    /// none has been heard (yet). Asks for any sound not heard yet, without
    /// waiting: the answer comes a moment later and the grid with it.
    func grid(for document: PhotonzDocument?) -> MusicGrid? {
        guard let document, document.hasTime else { return nil }
        var hasher = Hasher()
        var unheard: [SoundRef] = []
        // Read before anything is worked out, so a view that asked is told
        // when an answer lands.
        let heard = self.heard
        for layer in document.allLayers where layer.isSoundOnly {
            guard let ref = layer.sound else { continue }
            hasher.combine(layer.id)
            hasher.combine(ref.id)
            hasher.combine(layer.isVisible)
            hasher.combine(layer.time)
            hasher.combine(layer.cuts)
            hasher.combine(document.trackID(ofClip: layer.id))
            if heard[ref.id] == nil { unheard.append(ref) }
        }
        let key = hasher.finalize()
        if !unheard.isEmpty { listen(to: unheard) }
        if let kept, kept.key == key, kept.heardCount == heard.count { return kept.grid }
        let grid = document.musicGrid(heard)
        kept = (key, heard.count, grid)
        return grid
    }

    private func listen(to refs: [SoundRef]) {
        for ref in refs where !asking.contains(ref.id) {
            asking.insert(ref.id)
            Task { [weak self] in
                let analysis = await MusicHearing.shared.analysis(for: ref)
                guard let self else { return }
                // Asked once: a sound with no beat in it (a voice) is not
                // heard again every time the timeline draws.
                if let analysis { self.heard[ref.id] = analysis }
            }
        }
    }
}
