import Foundation
import PhotonzCore

/// Keys on a clip, and the title presets
/// (`move-a-layer-from-a-to-b-grow-it-shrink-it-fade`, `ClipKeys.swift`).
///
/// A thin layer over the model: every change goes through `perform`, so a
/// dragged key, an ease, a deleted key and a preset are each one undo step.
extension EditorState {

    // MARK: The diamonds

    /// The diamonds a layer's clip carries, as the timeline is showing it.
    func clipKeyMarks(layerID: UUID) -> [ClipKeyMark] {
        guard documentHasKeyClock, let document = shownDocument ?? document else { return [] }
        return document.clipKeyMarks(layerID: layerID)
    }

    /// The same, for a clip's own bar, which only follows a drag it is in
    /// (`shownDocument(forClip:)`).
    func clipKeyMarks(onBarOf layerID: UUID) -> [ClipKeyMark] {
        guard documentHasKeyClock, let document = shownDocument(forClip: layerID) else { return [] }
        return document.clipKeyMarks(layerID: layerID)
    }

    /// A diamond let go somewhere else in time.
    func moveClipKeys(layerID: UUID, fromMS: Int, toMS: Int) {
        guard fromMS != toMS, !isClipLocked(layerID) else { return }
        selectLayer(layerID)
        perform { $0.moveClipKeys(layerID: layerID, fromMS: fromMS, toMS: toMS) }
    }

    /// A diamond clicked: the layer picked, and the playhead on the key, so the
    /// panel's diamonds light up on exactly what is keyed there.
    func pickClipKey(layerID: UUID, atMS ms: Int) {
        selectLayer(layerID)
        if isDocumentPlaying { pauseDocument() }
        scrubDocument(toMS: ms)
    }

    /// What a right click on a diamond offers: Premiere's four ways a key
    /// moves, ticked where every key there agrees, and Delete.
    func clipKeyMenuRows(layerID: UUID, atMS ms: Int) -> [MenuRow] {
        guard let document, !isClipLocked(layerID) else { return [] }
        // Animate ▸ first, as on the clip (`video-animate.html`).
        let animate = animateMenuRow(layerID: layerID).map { [$0, MenuRow.separator] } ?? []
        // A hollow moment has nothing to ease or copy yet.
        let mark = clipKeyMarks(layerID: layerID).first { $0.documentMS == ms }
        if mark?.isHollow == true {
            return animate + [
                .command("Go to Key") { self.pickClipKey(layerID: layerID, atMS: ms) },
                .separator,
                .command("Delete Key", destructive: true) {
                    self.selectLayer(layerID)
                    self.clearKeySelection()
                    self.perform { $0.removeKeyMoment(layerID: layerID, atDocumentTimeMS: ms) }
                },
            ]
        }
        let current = document.clipKeyEase(layerID: layerID, atMS: ms)
        var rows: [MenuRow] = animate + KeyEase.allCases.map { ease in
            .toggle(ease.menuTitle, isOn: current == ease) {
                self.selectLayer(layerID)
                self.perform { $0.easeClipKeys(layerID: layerID, atMS: ms, ease) }
            }
        }
        rows.append(.separator)
        rows.append(.command("Go to Key") { self.pickClipKey(layerID: layerID, atMS: ms) })
        rows.append(.separator)
        let refs = clipKeyMarks(layerID: layerID).first { $0.documentMS == ms }?.refs ?? []
        rows.append(.command(refs.count > 1 ? "Copy \(refs.count) Keys" : "Copy Key", KeyClipboardKeys.copy,
                             enabled: !refs.isEmpty) {
            self.copyKeys(layerID: layerID, refs)
        })
        rows.append(pasteKeysRow(layerID: layerID))
        rows.append(.separator)
        rows.append(.command("Delete Key", destructive: true) {
            self.selectLayer(layerID)
            self.clearKeySelection()
            self.perform { $0.removeKeyMoment(layerID: layerID, atDocumentTimeMS: ms) }
        })
        return rows
    }

    // MARK: Animate In and Out

    /// Animate In ▸ and Animate Out ▸, for anything placed in time: a title, a
    /// piece of clip art, a component. Empty for everything else.
    func titleAnimationMenuRows(layerID: UUID) -> [MenuRow] {
        guard documentHasKeyClock, !isClipLocked(layerID),
              let layer = document?.layer(id: layerID), layer.isPlacedInTime else { return [] }
        return [
            .submenu("Animate In", TitleAnimation.allCases.map { kind in
                .command(kind.title) { self.animate(kind, isIn: true, layerID: layerID) }
            }),
            .submenu("Animate Out", TitleAnimation.allCases.map { kind in
                .command(kind.title) { self.animate(kind, isIn: false, layerID: layerID) }
            }),
        ]
    }

    func animate(_ kind: TitleAnimation, isIn: Bool, layerID: UUID) {
        selectLayer(layerID)
        perform { document in
            if isIn {
                document.animateIn(kind, layerID: layerID)
            } else {
                document.animateOut(kind, layerID: layerID)
            }
        }
    }
}
