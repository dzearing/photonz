import Foundation
import PhotonzCore
import PhotonzRender

// MARK: - A model's parts, changed as one undo step each
//
// Parts are bodies of their own beside the model's loose one
// (`ModelerParts.swift`), in groups the Layers list draws under the model.
// Every change here is one undo step and makes the model's picture again
// from what is shown (`settleModel`), so hiding a part hides it on the
// canvas and in the film too.

extension EditorState {

    /// The parts tree of a modelled layer; empty for anything else.
    func modelParts(_ layerID: UUID) -> ModelerPartTree {
        document?.layer(id: layerID)?.model?.modeled?.partTree ?? ModelerPartTree()
    }

    /// Changes `layerID`'s parts tree (and, when given, its loose body) as
    /// one undo step. False when it is no modelled solid or nothing changed.
    @discardableResult
    func changeModelParts(_ layerID: UUID, loose: ModelerBody? = nil,
                          _ change: (inout ModelerPartTree) throws -> Void) rethrows -> Bool {
        guard let layer = document?.layer(id: layerID), var modeled = layer.model?.modeled else { return false }
        var tree = modeled.partTree
        try change(&tree)
        guard tree != modeled.partTree || loose != nil else { return false }
        modeled.partTree = tree
        if let loose { modeled.body = keepModelerBody(loose) }
        return (try? settleModel(layer, modeled)) != nil
    }

    /// Make Group on geometry of the loose body: the pieces `picks` belong
    /// to leave it and become one new part, at the top of the list. Returns
    /// the new part's id; nil when nothing was picked.
    @discardableResult
    func makePart(_ layerID: UUID, from picks: [ModelerPick], name: String? = nil) -> UUID? {
        guard let layer = document?.layer(id: layerID), let loose = modeledBody(of: layer),
              let split = loose.takingPieces(of: picks), !split.taken.isEmpty else { return nil }
        let ref = keepModelerBody(split.taken)
        var made: UUID?
        changeModelParts(layerID, loose: split.left) { tree in
            let part = ModelerPart(name: name ?? tree.freshName("Part"), body: ref)
            tree.insert(part)
            made = part.id
        }
        return made
    }

    /// A new part made from `body`, at the top of `group` (the top list when
    /// nil). Returns its id.
    @discardableResult
    func addModelPart(_ layerID: UUID, body: ModelerBody, name: String, into group: UUID? = nil) -> UUID? {
        let ref = keepModelerBody(body)
        let part = ModelerPart(name: name, body: ref)
        guard changeModelParts(layerID, { $0.insert(part, into: group) }) else { return nil }
        return part.id
    }

    /// Make Group on parts: they are wrapped in a new group. Returns its id.
    @discardableResult
    func groupModelParts(_ layerID: UUID, _ ids: [UUID], name: String? = nil) -> UUID? {
        var made: UUID?
        changeModelParts(layerID) { tree in
            made = tree.group(ids, name: name ?? tree.freshName("Group"))
        }
        return made
    }

    /// Ungroup: the group's rows go back where it stood.
    @discardableResult
    func ungroupModelPart(_ layerID: UUID, _ id: UUID) -> [UUID] {
        var freed: [UUID] = []
        changeModelParts(layerID) { freed = $0.ungroup(id) }
        return freed
    }

    func renameModelPart(_ layerID: UUID, _ id: UUID, to name: String) {
        changeModelParts(layerID) { $0.rename(id, to: name) }
    }

    func setModelPartHidden(_ layerID: UUID, _ id: UUID, _ hidden: Bool) {
        changeModelParts(layerID) { $0.setHidden(id, hidden) }
    }

    func setModelPartLocked(_ layerID: UUID, _ id: UUID, _ locked: Bool) {
        changeModelParts(layerID) { $0.setLocked(id, locked) }
    }

    /// Option click on an eye: `id` alone, or everything again.
    func soloModelPart(_ layerID: UUID, _ id: UUID) {
        changeModelParts(layerID) { $0.solo(id) }
    }

    /// Moves, turns or sizes every part inside `id` (a part or a group) by
    /// `motion`, as one undo step: each part's body goes with it, and a
    /// component's copy moves its place, so the parts keep their places
    /// relative to each other. False when something could not follow.
    @discardableResult
    func moveModelParts(_ layerID: UUID, _ id: UUID, by motion: ModelerMotion) -> Bool {
        guard let layer = document?.layer(id: layerID), let modeled = layer.model?.modeled else { return false }
        var tree = modeled.partTree
        let moving = tree.parts(in: id)
        guard !moving.isEmpty, moving.allSatisfy({ tree.isEditable($0.id) }) else { return false }
        for part in moving {
            guard let body = partBody(part) else { return false }
            var moved = body
            do { try moved.moveWhole(motion) } catch { return false }
            if part.component != nil {
                // A copy keeps its shared body and stands somewhere new: the
                // place that takes the shared body to where it now is.
                guard let place = Self.place(for: part, after: motion) else { return false }
                tree.update(part.id) { $0.place = place.isIdentity ? nil : place }
            } else {
                let ref = keepModelerBody(moved)
                tree.update(part.id) { $0.body = ref }
            }
        }
        var next = modeled
        next.partTree = tree
        return (try? settleModel(layer, next)) != nil
    }

    /// Where a copy stands after `motion`: moves and turns about the upright
    /// carry over; anything else cannot (a copy is never stretched alone).
    static func place(for part: ModelerPart, after motion: ModelerMotion) -> ModelerPartPlace? {
        var place = part.place ?? .identity
        switch motion {
        case .move(let d):
            place.offset = place.offset + d
        case .rotate(let c, let axis, let deg):
            let up = axis.normalized
            guard abs(abs(up.y) - 1) < 1e-9 else { return nil }
            let degrees = up.y > 0 ? deg : -deg
            // Turned about c: the offset turns about c too.
            place.offset = ModelerMotion.rotate(centre: c, axis: Vec3(0, 1, 0), degrees: degrees).apply(place.offset)
            place.turn += degrees
        case .scale:
            return nil
        }
        return place
    }

    /// Make Component: a part becomes the first copy of a component. Returns
    /// the component's id.
    @discardableResult
    func makeModelComponent(_ layerID: UUID, _ id: UUID) -> UUID? {
        guard let part = modelParts(layerID).node(id), !part.isGroup else { return nil }
        if let existing = part.component { return existing }
        let component = UUID()
        changeModelParts(layerID) { $0.update(id) { $0.component = component } }
        return component
    }

    /// Another copy of `id`'s component (making it one first) standing at
    /// `place` relative to the shared body, put at the top of the same list.
    @discardableResult
    func copyModelComponent(_ layerID: UUID, _ id: UUID, at place: ModelerPartPlace, name: String? = nil) -> UUID? {
        guard let component = makeModelComponent(layerID, id), let source = modelParts(layerID).node(id) else { return nil }
        var copy = ModelerPart(name: name ?? modelParts(layerID).freshName(source.name), body: source.body ?? ModelRef(fileExtension: ModeledSolid.fileExtension))
        copy.component = component
        copy.place = place.isIdentity ? nil : place
        let parent = modelParts(layerID).parent(of: id)?.id
        guard changeModelParts(layerID, { $0.insert(copy, into: parent) }) else { return nil }
        return copy.id
    }

    /// Make Unique: a copy gets a body of its own, as it stands, and stops
    /// following the others.
    func makeModelPartUnique(_ layerID: UUID, _ id: UUID) {
        guard let part = modelParts(layerID).node(id), part.component != nil, let body = partBody(part) else { return }
        let ref = keepModelerBody(body)
        changeModelParts(layerID) { tree in
            tree.update(id) {
                $0.component = nil
                $0.place = nil
                $0.body = ref
            }
        }
    }
}

extension EditorState {

    /// model_solid with a part named: the steps work on that part's own body,
    /// or start a new part of that name (in `group`, made when missing), on
    /// `layerID`'s model or a new one. One undo step. Returns the layer, the
    /// part and its body as it now stands.
    @discardableResult
    func modelSolidPart(_ layerID: UUID?, part said: String, group: String?, steps: [ModelerStep],
                        colorHex: String? = nil, frame: CGRect? = nil, name: String? = nil,
                        material: NaturalMaterial?? = nil) throws -> (UUID, UUID, ModelerBody) {
        guard let document else { throw ModelerFailure(words: "no document is open.") }
        var existing: Layer?
        var modeled: ModeledSolid?
        if let layerID {
            guard let layer = document.layer(id: layerID), let kept = layer.model?.modeled else {
                throw ModelerFailure(words: "that layer is not a modelled solid; leave layer out to start one.")
            }
            existing = layer
            modeled = kept
        }
        let tree = modeled?.partTree ?? ModelerPartTree()
        let found = UUID(uuidString: said).flatMap { tree.node($0) } ?? tree.node(named: said)
        if let found {
            guard !found.isGroup else { throw ModelerFailure(words: "\(found.name) is a group; name one of its parts.") }
            guard let layerID else { throw ModelerFailure(words: "no model to find \(said) in.") }
            let (id, body) = try modelSolid(layerID, steps: steps, colorHex: colorHex, frame: frame, name: name,
                                            material: material, part: found.id)
            return (id, found.id, body)
        }
        // A new part: its body made from nothing by the steps.
        var body = ModelerBody()
        do {
            try body.run(steps)
        } catch let failure as ModelerStepFailure {
            throw ModelerFailure(words: "step \(failure.step): \(failure.words)")
        }
        let colour = colorHex ?? modeled?.colorHex ?? ModeledSolid.defaultColor
        var next = modeled ?? ModeledSolid(body: keepModelerBody(ModelerBody()), colorHex: colour)
        next.colorHex = colour
        var parts = next.partTree
        let made = ModelerPart(name: said, body: keepModelerBody(body))
        var into: UUID?
        if let group {
            if let g = parts.node(named: group), g.isGroup {
                into = g.id
            } else {
                let g = ModelerPart(group: group, children: [])
                parts.insert(g)
                into = g.id
            }
        }
        parts.insert(made, into: into)
        next.partTree = parts
        let id = try settleModel(existing, next, frame: frame, name: name, material: material)
        return (id, made.id, body)
    }
}
