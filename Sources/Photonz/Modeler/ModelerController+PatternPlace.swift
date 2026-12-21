import Foundation
import PhotonzCore

// MARK: - Position Pattern
//
// SketchUp's Position Texture (`PatternDrag`): on from a face's right-click
// menu or Model > Shape while the model wears a pattern. A drag on a face then
// carries that face's pattern with the pointer, a Shift drag turns it about
// the face's middle in 15 degree steps (Option with Shift turns it freely),
// and each drag lands as one undo step. Return, Escape, a press off the
// model, another tool or leaving the view ends it.

extension ModelerController {

    /// Whether the model being worked on wears a pattern anywhere, so
    /// Position Pattern has something to move.
    var canPositionPattern: Bool {
        guard let layerID, let model = editor?.document?.layer(id: layerID)?.model else { return false }
        return model.worn?.contains { $0.pattern != nil } == true
    }

    /// Position Pattern on, or off again.
    func setPositioningPattern(_ on: Bool) {
        guard on != positioningPattern else { return }
        if on {
            guard canPositionPattern else { return }
            if session.tool != .select { setTool(.select) }
            positioningPattern = true
            hold(Self.positionHint)
        } else {
            positioningPattern = false
            patternDrag = nil
            clearNotice()
        }
        bump()
    }

    /// What the notice says while Position Pattern is on.
    static let positionHint = "Drag moves \u{00B7} \u{21E7} drag turns"

    /// A press while Position Pattern is on: on a face showing a pattern it
    /// starts a drag and is the press's; anywhere else Position Pattern ends
    /// and the press goes on as usual.
    func pressPattern(_ ray: ModelerRay) -> Bool {
        guard positioningPattern else { return false }
        guard let editor, let layerID, let model = editor.document?.layer(id: layerID)?.model,
              let hit = session.picker.surface(along: ray), let face = hit.face, let plane = hit.plane else {
            setPositioningPattern(false)
            return false
        }
        let surface = surfaceName("Face", face)
        // The face's own pattern, else the whole model's that it shows.
        guard let pattern = model.pattern(for: surface) else {
            say("No pattern on this face")
            return true
        }
        let middle = session.body.outline(of: face).map { pts in
            pts.reduce(Vec3.zero, +) * (1 / Double(max(pts.count, 1)))
        } ?? hit.point
        patternDrag = PatternPlaceDrag(
            drag: PatternDrag(start: model.placement(for: surface), plane: plane, from: hit.point, pivot: middle,
                              kind: pattern.kind),
            surface: surface, mark: editor.beginOneUndoStep())
        return true
    }

    /// The pointer moved with the press held: the pattern follows it, or
    /// turns with it under Shift.
    func dragPattern(_ ray: ModelerRay, shift: Bool, option: Bool) {
        guard let held = patternDrag, let editor, let layerID, let at = held.drag.point(along: ray) else { return }
        let placement = shift ? held.drag.turned(to: at, snapping: !option) : held.drag.slid(to: at)
        if shift, !held.drag.canTurn, !held.saidCannotTurn {
            say("Use Turn in the panel")
            patternDrag?.saidCannotTurn = true
        }
        editor.placeModelPattern(layer: layerID, surface: held.surface, placement: placement)
    }

    /// The press let go: the drag's edits are one undo step.
    func releasePattern() {
        guard let held = patternDrag else { return }
        patternDrag = nil
        editor?.endOneUndoStep(since: held.mark)
        hold(Self.positionHint)
    }
}

/// One Position Pattern drag in the modelling view: the drag, the surface it
/// moves the pattern on, and the undo mark it folds into one step.
struct PatternPlaceDrag {
    var drag: PatternDrag
    var surface: String
    var mark: History.Mark?
    var saidCannotTurn = false
}

extension EditorState {

    /// Puts the pattern on `surface` of the model `layer` where `placement`
    /// says (`ModelContent.placePattern`). Nothing lands when nothing moved.
    func placeModelPattern(layer: UUID, surface: String?, placement: MaterialPlacement) {
        guard var probe = document?.layer(id: layer)?.model else { return }
        let before = probe
        probe.placePattern(placement, on: surface)
        guard probe != before else { return }
        perform { doc in doc.updateLayer(id: layer) { $0.model?.placePattern(placement, on: surface) } }
    }
}
