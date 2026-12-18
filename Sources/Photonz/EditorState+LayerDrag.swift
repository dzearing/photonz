import AppKit
import CoreGraphics
import Observation
import PhotonzCore
import PhotonzRender
import SwiftUI
import UniformTypeIdentifiers

// Dragging a layer on the canvas: option-drag to leave the original
// behind, and the frame, transform and endpoints a drag hands back.
//
// Split out of EditorState.swift; nothing here changed on the way over.
extension EditorState {
    // MARK: ⌥-drag: leave the original, carry a copy

    /// Live ⌥-drag from the canvas: every original stays exactly where it is
    /// and a copy of each travels with the pointer.
    ///
    /// Nothing is recorded here. The whole gesture lands as ONE undo step on
    /// mouse-up (`commitCopyDrag`), which is what makes a cancelled drag, or a
    /// press that never left the click tolerance, cost nothing at all — there
    /// is no half-made copy to take back.
    ///
    /// There is no floated sprite on purpose. A sprite is one layer lifted off
    /// a picture that HIDES it, and a copy drag needs the picture whole with
    /// the original still in it, so the composite re-renders per move the way a
    /// multi-selection drag already does.
    func previewCopyDrag(_ origins: [UUID: CGPoint]) {
        guard !origins.isEmpty, var doc = document else { return }
        // The rubber band that picked these described where they WERE, and it
        // is about to stop being the truth — same rule as a multi-drag.
        if selection != nil, !selectionTargetsPixels { setSelection(nil, captureLayers: false) }
        if dragPreview != nil { discardDragPreview() }
        // The numbers, the outline and the handles follow the COPY, even though
        // the copy has no id yet and the selection is still the original. The
        // copy is the thing under the pointer and the thing that will be
        // selected the moment you let go, so X and Y reading the original's
        // resting place would be the inspector describing something nobody is
        // touching. The copy is the same size in the same parent, so the
        // original's own box is all that is needed to say where it is.
        previewMoves = origins.reduce(into: [:]) { frames, move in
            if doc.layer(id: move.key)?.isModel == true {
                var there = doc
                there.moveLayer(id: move.key, toCanvasOrigin: move.value)
                frames[move.key] = there.canvasBounds(of: move.key)
                return
            }
            guard let size = doc.canvasBounds(of: move.key)?.size else { return }
            frames[move.key] = CGRect(origin: move.value, size: size)
        }
        doc.duplicateLayers(movingCopiesTo: origins)
        submit(doc)
    }

    /// Mouse-up on an ⌥-drag: the copies and where they landed go in as ONE
    /// undo step, so one ⌘Z leaves the document exactly as it was. The copies
    /// become the selection, so a follow-up nudge, restyle or arrange moves
    /// what you just made rather than what you made it from.
    func commitCopyDrag(_ origins: [UUID: CGPoint]) {
        previewMoves = [:]
        guard !origins.isEmpty else { return cancelCopyDrag() }
        discardDragPreview()
        var made: [UUID] = []
        var joined: [UUID] = []
        perform { document in
            made = document.duplicateLayers(movingCopiesTo: origins)
            // A copy dragged onto a screen joins it, exactly as the original
            // would have if it had been the thing that travelled.
            joined = document.adoptMovedLayers(ids: made)
        }
        guard !made.isEmpty else { return }
        revealJoinedScreens(joined)
        selectLayers(Set(made))
    }

    /// Esc, or a press that never travelled far enough to be a drag: nothing
    /// was ever recorded, so the only work is putting the real picture back.
    func cancelCopyDrag() {
        previewMoves = [:]
        discardDragPreview()
        rerender()
    }

    /// Live drag update (move or resize) in the layer's own parent space. With
    /// a CA preview active the canvas already shows the move, so this only
    /// records state; otherwise it renders the new frame without touching
    /// history.
    /// `flips` are the ways a handle dragged past the side opposite mirrors
    /// the layer inside its new box (`Handles.resizeFlipping`).
    func previewLayerFrame(id: UUID, frame: CGRect, flipping flips: Set<FlipAxis> = []) {
        let origin = document?.parentOrigin(of: id) ?? .zero
        previewMoves = [id: frame.offsetBy(dx: origin.x, dy: origin.y)]
        // A RESIZE (size change) of a layer whose look is sized in fixed points —
        // border/corner-radius/blur/shadow, or annotation strokes, text, callouts,
        // measures — can't be shown by scaling the drag sprite: the stroke would
        // stretch and, once the sprite's padding scales too, the anchored edge
        // would drift. Drop the sprite so the frame re-renders live each move
        // (moves keep their sprite — same-size scaling is faithful). The doc still
        // holds the pre-drag frame while a sprite is active, so a differing size
        // is exactly the resize signal.
        if dragPreview?.layerID == id, let layer = document?.layer(id: id),
           frame.size != layer.frame.size, !layer.resizeScalesUniformly {
            discardDragPreview()
        }
        // A floated sprite can be stretched but not mirrored, so a flipped
        // drag is drawn for real on every move, as a fixed-size look is.
        if !flips.isEmpty, dragPreview?.layerID == id { discardDragPreview() }
        // An alignment guide reads what is under it again on every move, so
        // it is drawn for real rather than floated as a picture of its old
        // verdict.
        if dragPreview?.layerID == id, document?.layer(id: id)?.alignmentGuideLine != nil {
            discardDragPreview()
        }
        guard dragPreview?.layerID != id else { return }
        guard var doc = document, doc.layer(id: id) != nil else { return }
        // A card that has been turned swings about the middle of what is in
        // it, so changing one piece would slide every other piece in the card
        // across the screen. Held still here as well as on the commit, or the
        // rest of the card would shuffle under the pointer for the whole drag
        // and snap back on mouse-up (`holdingTurnedPivots`).
        let byHand = Experiments.shared.placementEnabled
        foldingIntoKeys(id, in: &doc, onTheCanvas: true) { doc in
            doc.holdingTurnedPivots(above: id) { doc in
                doc.updateLayer(id: id) { $0 = $0.resized(to: frame, chosenByHand: byHand).mirroredInPlace(flips) }
            }
        }
        remeasureGuidesInPreview(&doc)
        submit(doc)
    }

    /// Mouse-up: one undoable step from the pre-drag frame to the final one.
    /// Committing back to the original frame is a recognized no-op (History
    /// skips it), which is how an Esc-cancelled drag restores the real render.
    /// `resized(to:)` remaps annotation endpoints so resize scales the shape.
    /// A captioned arrow then re-picks its pill spot: a whole-arrow drag or
    /// nudge that parks the tail at the picture's edge would otherwise carry
    /// the label off the picture, and one dragged back into the open gets its
    /// default spot behind the tail again. Captionless layers pass through.
    func commitLayerFrame(id: UUID, frame: CGRect, joiningScreens: Bool = false,
                          flipping flips: Set<FlipAxis> = []) {
        previewMoves = [:]
        dragPreviewGeneration += 1 // cancels an in-flight preview session
        clearPreviewAfterNextFrame = dragPreview != nil
        var joined: [UUID] = []
        // See `commitGeometry`: room down a text box is the placement
        // experiment's, because the Down row is the only place to spend it.
        let byHand = Experiments.shared.placementEnabled
        perform { document in
            let canvas = document.canvasSize
            // A keyed layer's move, resize or turn lands as keys at the
            // playhead rather than as a change to the layer
            // (`EditorState+PropertyKeys`), in this same step.
            foldingIntoKeys(id, in: &document, onTheCanvas: true) { document in
                // Every turned card above this layer keeps the pivot it had, so
                // resizing or moving one piece leaves the rest of the card
                // exactly where it is drawn (`holdingTurnedPivots`).
                document.holdingTurnedPivots(above: id) { document in
                    document.updateLayer(id: id) {
                        $0 = AnnotationBuilder.planningCaption(
                            $0.resized(to: frame, chosenByHand: byHand).mirroredInPlace(flips), canvas: canvas,
                            captionPillSize: $0.measuredCaptionPillSize)
                    }
                }
            }
            // In the SAME mutation as the move, so one undo puts the layer back
            // where it was and back in what held it.
            if joiningScreens { joined = document.adoptMovedLayers(ids: [id]) }
        }
        revealJoinedScreens(joined)
    }

    /// After a drop changed what holds a layer, open the screen it went into,
    /// so the layers list shows where it landed instead of losing it in a shut
    /// row. A layer that came OUT is already at the top level and needs
    /// nothing opened.
    func revealJoinedScreens(_ ids: [UUID]) {
        guard !ids.isEmpty, let document else { return }
        for id in ids { expandedGroupIDs.formUnion(document.ancestorIDs(of: id)) }
    }

    /// Live rotate/skew update: renders the turned layer without touching
    /// history.
    func previewLayerTransform(id: UUID, transform: LayerTransform) {
        // The A field reads this, BEFORE the guard below. While the canvas is
        // floating a sprite the document still holds the pre-drag angle, and a
        // panel reading that would sit on 0 for the whole drag and jump to 30
        // on mouse-up — the exact "numbers jump instead of following" the four
        // fields beside it already fixed with `previewMoves`.
        previewRotations[id] = transform.rotation
        // A turn re-renders the picture on every move rather than turning the
        // floated sprite. The sprite stood in for the layer here since June
        // 2026 without ever being shown for a turn, so the picture froze a few
        // moves into every turn while the outline went on turning (the user,
        // 2026-10-12). Shown, it would still be wrong in three ways: it floats
        // over everything above the layer, it turns about its own middle where
        // a motion may hang the layer elsewhere, and a layer seen in space is
        // not a flat picture at all. A full render per move measured 53 new
        // pictures a second on a recording, the same as the sprite managed.
        if dragPreview?.layerID == id { discardDragPreview() }
        guard var doc = document, doc.layer(id: id) != nil else { return }
        foldingIntoKeys(id, in: &doc, onTheCanvas: true) { $0.updateLayer(id: id) { $0.transform = transform } }
        submit(doc)
    }

    /// Mouse-up on a rotate/skew drag: one undo step. Committing the original
    /// transform is a History no-op (the Esc-cancel path).
    func commitLayerTransform(id: UUID, transform: LayerTransform) {
        // The document is about to hold the real angle, so the stand-in goes.
        // Esc comes through here too, committing the angle the drag started
        // from, which is how a cancelled turn puts the field back as well.
        previewRotations[id] = nil
        dragPreviewGeneration += 1
        clearPreviewAfterNextFrame = dragPreview != nil
        perform { document in
            foldingIntoKeys(id, in: &document, onTheCanvas: true) { $0.updateLayer(id: id) { $0.transform = transform } }
        }
    }

    /// Endpoint-drag commit from the canvas (document coords, ⇧ already
    /// applied). Rebuilds the layer's frame around the new endpoints in one
    /// undo step; committing the original endpoints is a History no-op (how
    /// an Esc-cancelled endpoint drag restores the real render).
    func commitAnnotationEndpoints(id: UUID, start: CGPoint, end: CGPoint) {
        let start = parentPoint(start, of: id)
        let end = parentPoint(end, of: id)
        previewMoves = [:]
        dragPreviewGeneration += 1
        clearPreviewAfterNextFrame = dragPreview != nil
        perform { document in
            // A moved tail can push the caption off the picture (or free the
            // room it was missing), so the pill re-picks its spot.
            let canvas = document.canvasSize
            document.updateLayer(id: id) {
                $0 = AnnotationBuilder.planningCaption(
                    AnnotationBuilder.updating($0, start: start, end: end), canvas: canvas,
                    captionPillSize: $0.measuredCaptionPillSize)
            }
        }
    }
}
