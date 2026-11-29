import Foundation
import PhotonzCore

// A layer that ends or starts on a cut with a transition goes down or comes up
// with it (`TransitionCarry.swift`); Stay Through Transitions, on its
// right-click menu and in Clip beside the fades, keeps it at full strength.

extension EditorState {

    /// The picked layer a transition carries out or in, or nil where none is
    /// picked or the one picked meets no transition.
    var transitionCarriedLayerInHand: Layer? {
        guard let id = selectedLayerID, let document, document.transitionCarries(layerID: id) else { return nil }
        return document.layer(id: id)
    }

    /// Keep a layer through the transitions on its cuts, or let it go with
    /// them again. One undo step.
    func toggleStayThroughTransitions(_ id: UUID? = nil) {
        guard let id = id ?? transitionCarriedLayerInHand?.id,
              let stays = document?.layer(id: id).map({ $0.keepsThroughTransitions == true }) else { return }
        perform { $0.updateLayer(id: id) { $0.keepsThroughTransitions = stays ? nil : true } }
    }
}
