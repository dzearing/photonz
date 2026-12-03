import CoreGraphics
import Foundation
import PhotonzCore

/// Rebuild as Pieces, Pull Apart and Put Back Together (Next): a capture of an
/// app's screen becomes clean pieces in one step (boxes as shapes, words as
/// real text, the rest as cut-outs, all in one set with the repaired capture
/// at the bottom), and the set comes apart in depth and goes back together.
///
/// The taking apart is Separate into Layers' own sweep (`EditorState+Separate`)
/// landed through `PhotonzDocument.rebuildAsPieces`; the words are the batch
/// reading Read the Words already does. Pulling apart is
/// `PhotonzDocument.pullApart` (`PullApart.swift`).
///
/// Task: take-an-app-s-screen-apart-into-clean-pieces-tha.
@MainActor
extension EditorState {

    /// Whether Rebuild as Pieces applies: any picture Separate into Layers
    /// takes, the locked Background included.
    func canRebuildAsPieces(id: UUID) -> Bool {
        canSeparateIntoLayers(id: id)
    }

    /// Takes the picture apart and reads every line of words in it, in one
    /// command. The sweep and the reading both run off the main thread.
    func rebuildAsPieces(id: UUID) {
        guard canRebuildAsPieces(id: id), !separationsInFlight.contains(id) else { return }
        rebuildsInFlight.insert(id)
        separateIntoLayers(id: id)
        // Separate refused before starting (nothing in flight): nothing to land.
        if !separationsInFlight.contains(id) { rebuildsInFlight.remove(id) }
    }

    /// Lands a rebuild: the pieces and the repaired capture in one set, then
    /// the words in every run read into real text.
    func landRebuild(id: UUID, patched: ImageRef, pieces: [PhotonzDocument.SeparatedPiece],
                     sourceName: String) {
        let name = String(format: NSLocalizedString("%@ pieces", comment: "name of the group a rebuilt capture lands in"),
                          sourceName)
        var made: (group: UUID, pieces: [UUID])?
        perform { made = $0.rebuildAsPieces(id: id, patched: patched, pieces: pieces, named: name) }
        guard let made, let document else { return }
        readWordsOffRuns()
        multiSelectedLayerIDs = []
        selectedLayerID = made.group
        // The set arrives open one level, so the list shows what it is made
        // of; the cards inside stay shut until somebody opens one.
        expandedGroupIDs.insert(made.group)
        let runs = document.layer(id: made.group)?.selfAndDescendants
            .filter(\.holdsWordsToRead).map(\.id) ?? []
        if !runs.isEmpty { turnIntoTextForLayers(ids: Set(runs)) }
    }

    // MARK: Pull Apart, Put Back Together

    /// The group Pull Apart and Put Back Together act on: the one picked, or
    /// the group holding the one picked.
    var pullApartTarget: UUID? {
        guard Experiments.shared.turnInDepthEnabled, let document, let id = selectedLayerID else { return nil }
        if document.canPullApart(groupID: id) { return id }
        return document.parentID(of: id).flatMap { document.canPullApart(groupID: $0) ? $0 : nil }
    }

    var canPullApart: Bool {
        guard let id = pullApartTarget, let document else { return false }
        return !document.isPulledApart(groupID: id, atDocumentTimeMS: documentTimeMS)
    }

    var canPutBackTogether: Bool {
        guard let id = pullApartTarget, let document else { return false }
        return document.isPulledApart(groupID: id, atDocumentTimeMS: documentTimeMS)
            || (document.hasTime && document.isPulledApart(groupID: id,
                                                           atDocumentTimeMS: documentTimeMS + PullApart.durationMS))
    }

    /// Layer > Pull Apart: the set turns toward the viewer and every piece
    /// comes forward of what it sits on. In a video, a one second move from
    /// the playhead.
    func pullApart(groupID given: UUID? = nil) {
        guard let id = given ?? pullApartTarget else { return }
        let time = documentTimeMS
        perform { $0.pullApart(groupID: id, atDocumentTimeMS: time) }
    }

    // MARK: Simplify

    /// The set Simplify acts on: the outermost group holding what is picked,
    /// or the picked group itself, and the pieces picked inside it.
    var simplifyTarget: (set: UUID, hiding: Set<UUID>)? {
        guard Experiments.shared.separateIntoLayersEnabled, let document,
              let id = selectedLayerID else { return nil }
        var root = id
        while let parent = document.parentID(of: root) { root = parent }
        guard document.canSimplify(groupID: root) else { return nil }
        var picked = multiSelectedLayerIDs
        picked.insert(id)
        picked.remove(root)
        return (root, picked)
    }

    var canSimplifyPieces: Bool { simplifyTarget != nil }

    /// Layer > Simplify: the picked pieces go out of sight and every line of
    /// words left in the set grows a quarter, in one undo step. The set ends
    /// up picked, so pressing it again grows the words again and hides
    /// nothing more.
    func simplifyPieces() {
        guard let target = simplifyTarget else { return }
        perform { $0.simplify(groupID: target.set, hiding: target.hiding) }
        multiSelectedLayerIDs = []
        selectedLayerID = target.set
    }

    /// Layer > Put Back Together: every piece flat again, the set facing the
    /// viewer. In a video, a one second move from the playhead.
    func putBackTogether(groupID given: UUID? = nil) {
        guard let id = given ?? pullApartTarget else { return }
        let time = documentTimeMS
        perform { $0.putBackTogether(groupID: id, atDocumentTimeMS: time) }
    }
}
