import Foundation
import PhotonzCore

// Sequence ▸ Cut on Every Beat and Cut on Every Bar (the music-drives-the-cut
// task, 2026-12-02): the clips are cut wherever the music Photonz heard has a
// beat or a bar, so a recording is laid out in pieces on the music, ready to
// be thrown away, moved or given a transition (`MusicSnap.swift`).

extension EditorState {

    /// The clips the cut is made in: the picked ones, else nil for every clip
    /// but the music itself.
    private var clipsToCutOnMusic: Set<UUID>? {
        guard let document else { return nil }
        var picked = multiSelectedLayerIDs
        if let one = selectedLayerID { picked.insert(one) }
        let timed = picked.filter { document.layer(id: $0)?.time != nil }
        return timed.isEmpty ? nil : timed
    }

    /// `clips` names the clips a right click was on; nil reads the pick.
    func canCutOnMusic(every: MusicGrid.Every, clips: Set<UUID>? = nil) -> Bool {
        guard Experiments.shared.cutRecordingEnabled, documentHasTime, let document,
              let grid = musicGrid else { return false }
        return document.canCutOnMusic(grid, every: every, clips: clips ?? clipsToCutOnMusic)
    }

    /// Cut on the Music, one level down in a clip's right-click menu: Every
    /// Beat and Every Bar, for the clips the click was on. None where no
    /// music has been heard or no beat falls inside them.
    func cutOnMusicMenuRows(_ targets: [UUID]) -> [MenuRow] {
        let clips = Set(targets)
        let rows: [MenuRow] = MusicGrid.Every.allCases.compactMap { every in
            guard canCutOnMusic(every: every, clips: clips) else { return nil }
            return .command(every == .beat ? "Every Beat" : "Every Bar") {
                self.cutOnMusic(every: every, clips: clips)
            }
        }
        return rows.isEmpty ? [] : [.submenu("Cut on the Music", rows)]
    }

    /// Cut the picked clips (or every clip but the music) on every beat or
    /// every bar, inside the In and Out where both are set. One undo step.
    func cutOnMusic(every: MusicGrid.Every, clips named: Set<UUID>? = nil) {
        guard canCutOnMusic(every: every, clips: named), let grid = musicGrid else { return }
        endTrimBeforeCutting()
        switchToEditForAnEdit()
        let clips = named ?? clipsToCutOnMusic
        perform { $0.cutOnMusic(grid, every: every, clips: clips) }
        selectedClipPieceIndex = nil
        documentMomentChanged()
    }
}
