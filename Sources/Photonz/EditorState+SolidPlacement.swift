import CoreGraphics
import Foundation
import PhotonzCore
import PhotonzRender

// Placing a picked 3D model (Next, `next-transform-modes`). Its box, its
// handles and its numbers speak for what is DRAWN, not for the frame the model
// is stored in: a deep object turned, scaled or stood under a real light is
// drawn well outside that frame, and handles on the frame sat nowhere near the
// thing they moved. The sums are `SolidPlacement.swift` in PhotonzCore; this
// is where the document as it stands on the canvas meets them.

extension EditorState {

    /// Whether layer `id` is a 3D model placed by the box it is drawn in.
    func placesBySight(_ id: UUID) -> Bool {
        Experiments.shared.transformModesEnabled && document?.layer(id: id)?.isModel == true
    }

    /// The picked 3D model as it stands on the canvas right now, with a move,
    /// a resize or a turn in the hand on it.
    private func solidDocument(_ id: UUID) -> PhotonzDocument? {
        guard placesBySight(id), var shown = canvasGeometryDocument else { return nil }
        if let moving = previewMoves[id], let parent = shown.parentSpaceFrame(moving, of: id) {
            shown.updateLayer(id: id) { $0.frame = parent }
        }
        if let radians = previewRotations[id] { shown.updateLayer(id: id) { $0.transform.rotation = radians } }
        if let turning = spaceTurnPreview, turning.id == id { shown.updateLayer(id: id) { $0.turn3D = turning.turn } }
        return shown
    }

    /// The box layer `id` is drawn in, in canvas points, or nil for anything
    /// but a 3D model whose file has been read.
    func seenSolidBox(of id: UUID) -> CGRect? { solidDocument(id)?.drawnSolidBox(of: id) }

    /// ...in the space its numbers are shown in, its parent's.
    func seenSolidBoxInParent(of id: UUID) -> CGRect? {
        seenSolidBox(of: id).flatMap { document?.parentSpaceFrame($0, of: id) }
    }

    /// The frame to store, in its parent's space, so the model is drawn
    /// filling `box` (canvas points).
    func storedSolidFrame(_ box: CGRect, of id: UUID) -> CGRect? {
        guard placesBySight(id), let shown = canvasGeometryDocument,
              let frame = shown.solidFrame(of: id, drawnIn: box) else { return nil }
        return shown.parentSpaceFrame(frame, of: id)
    }

    /// Typed boxes (in each layer's parent space) as the frames to store:
    /// a 3D model's is worked back from the box it is drawn in, every other
    /// layer's is its own.
    func storingSolids(_ moves: [UUID: CGRect]) -> [UUID: CGRect] {
        var stored = moves
        for (id, box) in moves where placesBySight(id) {
            guard let origin = document?.parentOrigin(of: id),
                  let frame = storedSolidFrame(box.offsetBy(dx: origin.x, dy: origin.y), of: id) else { continue }
            stored[id] = frame
        }
        return stored
    }

    // MARK: One press

    /// The picked 3D models one of the placing buttons reaches.
    func placeableSolids(_ given: UUID? = nil) -> [UUID] {
        guard Experiments.shared.transformModesEnabled, let document else { return [] }
        let picked = actionableLayerIDs
        let ids = given.map { picked.contains($0) ? picked : [$0] } ?? picked
        return document.allLayers.filter { ids.contains($0.id) && $0.isModel && !$0.isLocked }.map(\.id)
    }

    /// Whether Sit on Floor is holding every one of these on a lit floor now,
    /// so the next press lets them go.
    func solidsSitOnFloor(_ ids: [UUID]) -> Bool {
        guard let document, !ids.isEmpty else { return false }
        return ids.allSatisfy { document.sitsOnLitFloor($0) }
    }

    /// The same two in a model's right click: Sit on Floor ticked while a lit
    /// floor holds it.
    func placeSolidRows(for id: UUID) -> [MenuRow] {
        let ids = placeableSolids(id)
        guard ids.contains(id) else { return [] }
        let sit = PlacementAction.sitOnFloor.title
        return [document?.hasLitFloor == true
                    ? .toggle(sit, isOn: solidsSitOnFloor(ids)) { self.place(.sitOnFloor, id) }
                    : .command(sit) { self.place(.sitOnFloor, id) },
                .command(PlacementAction.frameToFit.title) { self.place(.frameToFit, id) }]
    }

    /// Sit on Floor or Frame to Fit, on the chip, the right click, the Layer
    /// menu and for an agent: one undo step.
    @discardableResult
    func place(_ action: PlacementAction, _ given: UUID? = nil) -> Bool {
        let ids = placeableSolids(given)
        guard !ids.isEmpty, let document else { return false }
        ModelRenderer.readOutlines(in: document, store: store)
        discardDragPreview()
        previewMoves = [:]
        if action == .sitOnFloor, document.hasLitFloor {
            let sits = !solidsSitOnFloor(ids)
            perform { document in for id in ids { document.setSitsOnLitFloor(id, sits) } }
            return true
        }
        guard let shown = canvasGeometryDocument else { return false }
        let frames = ids.compactMap { id -> (UUID, CGRect)? in
            let frame = action == .sitOnFloor ? shown.frameOnTheBottom(of: id) : shown.frameToFit(of: id)
            return frame.flatMap { shown.parentSpaceFrame($0, of: id) }.map { (id, $0) }
        }
        guard !frames.isEmpty else { return false }
        perform { document in
            for (id, frame) in frames {
                self.foldingIntoKeys(id, in: &document, onTheCanvas: true) { document in
                    document.updateLayer(id: id) { $0 = $0.resized(to: frame) }
                }
            }
        }
        return true
    }
}
