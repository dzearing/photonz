import Foundation
import PhotonzCore

/// The 3D section's Move row: give the picked piece one of the named moves at
/// the playhead (`PieceMove.swift`, task
/// `pieces-lifted-from-an-app-move-like-real-things`).
extension EditorState {

    /// The one piece a move can be given: a single picked layer on a video
    /// that is not the pointer.
    var pieceMoveLayer: Layer? {
        guard documentHasTime, let layer = keyLayer, !layer.isPointer, !layer.isSoundOnly else { return nil }
        return layer
    }

    /// The move the picked piece is making at the playhead.
    var pieceMoveAtPlayhead: PieceMove? {
        guard let layer = pieceMoveLayer else { return nil }
        return document?.pieceMove(of: layer.id, atMS: documentTimeMS)
    }

    /// Picks a move (nil: None) or an edge for the move at the playhead, as
    /// one undo step, on the beat where there is music.
    func pickPieceMove(_ kind: PieceMoveKind?, edge: PieceEdge? = nil) {
        guard let layer = pieceMoveLayer, var changed = document else { return }
        switch changed.pickPieceMove(kind, edge: edge, for: layer.id, atMS: documentTimeMS, music: musicGrid) {
        case .success:
            perform { $0 = changed }
        case .failure(let refused):
            NSLog("Photonz: Move refused: %@", refused.message)
        }
    }

    /// Whether a pointer's press starts the picked piece's move at the
    /// playhead: the Move row's Click switch.
    var pieceMoveIsClicked: Bool {
        guard let layer = pieceMoveLayer else { return false }
        return document?.pieceMoveClick(of: layer.id, atMS: documentTimeMS) != nil
    }

    /// Turns the Click switch on or off, as one undo step.
    func setPieceMoveClick(_ on: Bool) {
        guard let layer = pieceMoveLayer, var changed = document else { return }
        switch changed.setPieceMoveClick(on, for: layer.id, atMS: documentTimeMS) {
        case .success:
            perform { $0 = changed }
        case .failure(let refused):
            NSLog("Photonz: Click refused: %@", refused.message)
        }
    }
}
