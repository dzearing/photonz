import AppKit
import PhotonzCore

// A 3D model's box on the canvas (`SolidPlacement.swift`,
// `EditorState+SolidPlacement`). Every other layer's chrome is its stored box
// carried through its turn; a model's is the box round what is drawn, upright,
// so its corners are always on what a person sees, and a drag on one is read
// straight off the screen.

extension CanvasNSView {

    /// Whether `layer` is a 3D model placed by the box it is drawn in.
    func placesBySight(_ layer: Layer?) -> Bool {
        Experiments.shared.transformModesEnabled && layer?.isModel == true
            && layer?.model?.outline != nil
    }

    func placesBySight(_ id: UUID?) -> Bool {
        id.flatMap { document?.layer(id: $0) }.map { placesBySight($0) } ?? false
    }

    /// The box a person sees round `layer`, a canvas layer, in canvas points.
    func seenBox(of layer: Layer) -> CGRect {
        if placesBySight(layer), let box = document?.drawnSolidBox(of: layer.id) { return box }
        return layer.withoutSlack(layer.frame)
    }

    /// Where a model lands when its box is dragged to `target`. The last
    /// answer is kept: a drag asks for the same one to draw the box, the
    /// handles and the size beside the pointer.
    func settledSolidBox(of id: UUID, at target: CGRect) -> CGRect {
        if let kept = settledSolid[id], kept.target == target { return kept.box }
        let box = document?.settledSolidBox(of: id, drawnIn: target) ?? target
        settledSolid[id] = (target, box)
        return box
    }

    /// Where a layer's box really lands when a move takes it to `target`: the
    /// same box, but for a 3D model, which changes size before the eye.
    func landedBox(of id: UUID, at target: CGRect) -> CGRect {
        placesBySight(id) ? settledSolidBox(of: id, at: target) : target
    }

    /// Where every member of a group drag lands with the group's box at
    /// `origin`.
    func landedBoxes(_ plan: MultiLayerDrag, at origin: CGPoint) -> [UUID: CGRect] {
        let dx = origin.x - plan.bounds.minX, dy = origin.y - plan.bounds.minY
        return plan.members.reduce(into: [:]) { boxes, member in
            boxes[member.id] = landedBox(of: member.id, at: member.bounds.offsetBy(dx: dx, dy: dy))
        }
    }

    /// Where each member of the group in the hand sits right now, or nil
    /// before the drag moved.
    func liveOrigins(_ drag: MultiMoveDrag) -> [UUID: CGPoint]? {
        drag.moved ? landedBoxes(drag.plan, at: drag.snapped.origin).mapValues(\.origin) : nil
    }

    /// The box the group in the hand makes right now.
    func liveBounds(_ drag: MultiMoveDrag, at origin: CGPoint) -> CGRect {
        let asked = CGRect(origin: origin, size: drag.plan.bounds.size)
        guard drag.plan.members.contains(where: { placesBySight($0.id) }) else { return asked }
        return landedBoxes(drag.plan, at: origin).values.reduce(CGRect.null) { $0.union($1) }
    }

    /// The picked model's box with whatever is in the hand on it: a resize, a
    /// move, a turn, a roll or the camera's perspective.
    func liveSolidBox(of layer: Layer) -> CGRect? {
        let id = layer.id
        if let drag = resizeDrag, drag.layerID == id {
            return drag.frame == drag.startFrame ? drag.startFrame : settledSolidBox(of: id, at: drag.frame)
        }
        if let drag = moveDrag, drag.layerID == id {
            let target = CGRect(origin: drag.snapped.origin, size: drag.size)
            return drag.moved ? settledSolidBox(of: id, at: target) : selectedLayerFrame
        }
        let turning = spaceHandleDrag.flatMap { $0.layerID == id ? $0 : nil }
        let rolling = transformDrag.flatMap { $0.layerID == id ? $0 : nil }
        guard turning != nil || rolling != nil || livePerspective != nil, var shown = document else {
            return selectedLayerFrame
        }
        if let turning { shown.updateLayer(id: id) { $0.turn3D = turning.turn } }
        if let rolling { shown.updateLayer(id: id) { $0.transform = rolling.transform } }
        if let livePerspective {
            shown.setCameraValue(.cameraPerspective, livePerspective, atDocumentTimeMS: documentTimeMS)
        }
        return shown.drawnSolidBox(of: id)
    }

    /// The placing buttons the chip carries for `layer`.
    func offeredPlacements(for layer: Layer?) -> [PlacementAction] {
        layer?.isModel == true && Experiments.shared.transformModesEnabled ? PlacementAction.allCases : []
    }

    /// The chip's two placing icons, drawn as its modes are: a box standing on
    /// a line, and a box inside four corners.
    static func placementIcon(_ action: PlacementAction, in frame: CGRect) -> CGPath {
        let path = CGMutablePath()
        let s: CGFloat = 14 / 16
        let o = CGPoint(x: frame.midX - 7, y: frame.midY - 7)
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: o.x + x * s, y: o.y + y * s) }
        func box(_ x: CGFloat, _ y: CGFloat, _ side: CGFloat) {
            path.addRoundedRect(in: CGRect(origin: p(x, y), size: CGSize(width: side * s, height: side * s)),
                                cornerWidth: s, cornerHeight: s)
        }
        switch action {
        case .sitOnFloor:
            path.move(to: p(8, 1.2)); path.addLine(to: p(8, 4.6))
            path.move(to: p(6.2, 3)); path.addLine(to: p(8, 4.8)); path.addLine(to: p(9.8, 3))
            box(5, 6.6, 6)
            path.move(to: p(1.8, 14.2)); path.addLine(to: p(14.2, 14.2))
        case .frameToFit:
            box(5, 5, 6)
            for (x, y, dx, dy) in [(1.8, 1.8, 1.0, 1.0), (14.2, 1.8, -1, 1), (14.2, 14.2, -1, -1), (1.8, 14.2, 1, -1)]
                as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
                path.move(to: p(x + dx * 2.8, y)); path.addLine(to: p(x, y)); path.addLine(to: p(x, y + dy * 2.8))
            }
        }
        return path
    }
}
