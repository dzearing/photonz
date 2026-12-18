import CoreGraphics
import Foundation

// MARK: - Placing a 3D model in one press
//
// The two placing buttons on a picked 3D model's chip, the same two rows in
// its right click and the Layer menu: Sit on Floor and Frame to Fit. Both
// speak for the box the model is DRAWN in (`SolidPlacement.swift`), so what
// touches the floor is the lowest thing a person sees, not the edge of the
// frame the model is stored in.

extension PhotonzDocument {

    /// Whether the model layer `id` is told to stand on the lit floor.
    public func sitsOnLitFloor(_ id: UUID) -> Bool {
        hasLitFloor && layer(id: id)?.floorHold == .stands
    }

    /// Whether there is a floor under a real light to stand on.
    public var hasLitFloor: Bool { light?.real != nil && light?.floor != nil }

    /// Tells the model layer `id` to stand on the lit floor, or lets it go.
    public mutating func setSitsOnLitFloor(_ id: UUID, _ sits: Bool) {
        updateLayer(id: id) { $0.standOnFloor(sits) }
    }

    /// The picture a model is placed in, in canvas points: the screen it is
    /// on, or the whole canvas.
    func placingBounds(of id: UUID) -> CGRect {
        var walk = parentID(of: id)
        while let up = walk {
            if layer(id: up)?.isFrame == true, let frame = canvasFrame(of: up) { return frame }
            walk = parentID(of: up)
        }
        return CGRect(origin: .zero, size: canvasSize)
    }

    /// The frame to store (in canvas space) so the model layer `id` stands on
    /// the bottom of the picture it is in, where there is no lit floor.
    public func frameOnTheBottom(of id: UUID) -> CGRect? {
        let floor = placingBounds(of: id).maxY
        return placing(id) { $0.offsetBy(dx: 0, dy: floor - $0.maxY) }
    }

    /// The frame to store (in canvas space) so the model layer `id` is drawn
    /// where `goal` puts the box it is drawn in. A model's outline changes
    /// shape as it moves and grows before the eye, so the goal is asked again
    /// from where it landed until it holds still.
    func placing(_ id: UUID, _ goal: (CGRect) -> CGRect?) -> CGRect? {
        guard let origin = parentOrigin(of: id) else { return nil }
        var placed = self
        var frame: CGRect?
        for _ in 0..<6 {
            guard let box = placed.drawnSolidBox(of: id), let target = goal(box) else { return frame }
            if frame != nil, abs(box.minX - target.minX) < 0.05, abs(box.maxX - target.maxX) < 0.05,
               abs(box.minY - target.minY) < 0.05, abs(box.maxY - target.maxY) < 0.05 { break }
            guard let next = placed.solidFrame(of: id, drawnIn: target) else { return frame }
            frame = next
            placed.updateLayer(id: id) { $0.frame = next.offsetBy(dx: -origin.x, dy: -origin.y) }
        }
        return frame
    }

    /// How much of the picture's shorter side Frame to Fit leaves clear round
    /// a model.
    static let fitMargin: CGFloat = 0.08

    /// The frame to store (in canvas space) so the model layer `id` stands in
    /// the middle of the picture as big as goes, its proportions kept.
    public func frameToFit(of id: UUID) -> CGRect? {
        let bounds = placingBounds(of: id)
        let clear = min(bounds.width, bounds.height) * Self.fitMargin
        let room = bounds.insetBy(dx: clear, dy: clear)
        return placing(id) { box in
            guard box.width > 0.01, box.height > 0.01 else { return nil }
            let scale = min(room.width / box.width, room.height / box.height)
            let size = CGSize(width: box.width * scale, height: box.height * scale)
            return CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                          width: size.width, height: size.height)
        }
    }

    /// Where the model layer `id` ends up when it is dragged to fill `target`
    /// (`solidFrame(of:drawnIn:)`): the box it is really drawn in there, which
    /// the handles sit on, whatever the room or the camera made of the ask.
    public func settledSolidBox(of id: UUID, drawnIn target: CGRect) -> CGRect? {
        guard let frame = solidFrame(of: id, drawnIn: target), let origin = parentOrigin(of: id) else { return nil }
        var moved = self
        moved.updateLayer(id: id) { $0.frame = frame.offsetBy(dx: -origin.x, dy: -origin.y) }
        return moved.drawnSolidBox(of: id)
    }

    /// Moves layers to the origins `plan` works out. A 3D model's drawn box
    /// changes size as it crosses the picture, so where one is moving the plan
    /// is asked again from where things landed until they hold still.
    mutating func settleMoves(_ plan: (PhotonzDocument) -> [UUID: CGPoint]) {
        for _ in 0..<30 {
            let before = self, moves = plan(before)
            for (id, origin) in moves { moveLayer(id: id, toCanvasOrigin: origin) }
            guard self != before, moves.keys.contains(where: { before.drawnSolidBox(of: $0) != nil }) else { return }
        }
    }

    /// The boxes the Arrange commands line up, by what a person sees of each.
    private func arrangeBoxes(_ ids: [UUID]) -> [LayerArrangement.Box] {
        ids.compactMap { id in canvasContentBounds(of: id).map { LayerArrangement.Box(id: id, frame: $0) } }
    }

    /// Lines `ids` up on one edge or middle: of `container`, or of the box
    /// they made together when the command was given.
    public mutating func lineUp(_ ids: [UUID], to alignment: LayerAlignment, within container: CGRect? = nil) {
        guard let bounds = container ?? (ids.count > 1 ? LayerArrangement.bounds(of: arrangeBoxes(ids)) : nil) else { return }
        settleMoves { LayerArrangement.aligned($0.arrangeBoxes(ids), to: alignment, within: bounds) }
    }

    /// Spaces `ids` evenly between the two on the ends.
    public mutating func spaceOut(_ ids: [UUID], along axis: LayerDistribution) {
        settleMoves { LayerArrangement.distributed($0.arrangeBoxes(ids), along: axis) }
    }
}

extension Layer {
    /// Tells a 3D model to stand on a lit floor, or not, whichever of the two
    /// kinds of model it is.
    mutating func standOnFloor(_ stands: Bool) {
        if model?.primitive != nil { model?.primitive?.standsOnFloor = stands ? true : nil }
        else { model?.standsOnFloor = stands ? true : nil }
    }
}
