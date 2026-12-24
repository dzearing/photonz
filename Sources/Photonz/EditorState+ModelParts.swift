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

    /// The box round every part inside `row` (itself when it is a part),
    /// where each stands, in the model's metres; nil when none can be read.
    func modelRowBounds(_ row: ModelerPart) -> (Vec3, Vec3)? {
        var box: (Vec3, Vec3)?
        for part in row.selfAndDescendants where !part.isGroup {
            guard let (lo, hi) = partBody(part)?.bounds() else { continue }
            guard let (l, h) = box else {
                box = (lo, hi)
                continue
            }
            box = (Vec3(min(l.x, lo.x), min(l.y, lo.y), min(l.z, lo.z)), Vec3(max(h.x, hi.x), max(h.y, hi.y), max(h.z, hi.z)))
        }
        return box
    }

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

    /// A row dragged in Layers: `ids` moved into `group` (the top list when
    /// nil) at `index`. False when it cannot go there.
    @discardableResult
    func regroupModelParts(_ layerID: UUID, _ ids: [UUID], into group: UUID?, at index: Int) -> Bool {
        var moved = false
        changeModelParts(layerID) { moved = $0.move(ids, into: group, at: index) }
        return moved
    }

    /// Rows dragged in Layers and let go at `spot`, one undo step.
    @discardableResult
    func dropModelParts(_ layerID: UUID, _ ids: [UUID], at spot: ModelerPartDrop) -> Bool {
        var moved = false
        changeModelParts(layerID) { moved = $0.drop(ids, at: spot) }
        return moved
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

    /// Moves, turns or sizes every part inside `ids` (parts or groups) by
    /// `motion`, as one undo step: each part's body goes with it, and a
    /// component's copy moves its place, so the parts keep their places
    /// relative to each other. False when something could not follow.
    @discardableResult
    func moveModelParts(_ layerID: UUID, _ ids: [UUID], by motion: ModelerMotion) -> Bool {
        guard let layer = document?.layer(id: layerID), let modeled = layer.model?.modeled else { return false }
        var tree = modeled.partTree
        let moving = Self.distinctParts(ids, in: tree)
        guard !moving.isEmpty, moving.allSatisfy({ tree.isEditable($0.id) }) else { return false }
        for part in moving {
            var carried = part
            guard carry(&carried, by: motion) else { return false }
            tree.update(part.id) { $0 = carried }
        }
        // A hinge goes with what it hinges, so a moved door still turns on
        // its own edge.
        for top in Self.outermost(ids, in: tree) {
            for row in tree.node(top)?.selfAndDescendants ?? [] where row.pivot != nil {
                tree.update(row.id) { $0.pivot = $0.pivot?.moved(by: motion) }
            }
        }
        var next = modeled
        next.partTree = tree
        return (try? settleModel(layer, next)) != nil
    }

    /// Hinges the row `id` on the line from `from` to `to`, kept on it, as
    /// one undo step (`ModelerPartHinge.swift`). False when the two points
    /// meet or the row cannot change.
    @discardableResult
    func setModelPartHinge(_ layerID: UUID, _ id: UUID, from: Vec3, to: Vec3) -> Bool {
        guard let hinge = ModelerPartPivot.hinge(from: from, to: to), modelParts(layerID).isEditable(id) else { return false }
        return changeModelParts(layerID) { $0.settingHinge(id, hinge) }
    }

    /// Swings the row `id` about its hinge to `degrees` open, as one undo
    /// step: its bodies turn by what is left, and it remembers how far it
    /// stands open. Positive is anticlockwise seen from the hinge's to end,
    /// the agent's key_part rule. False when it has no hinge, is there
    /// already, or cannot turn.
    @discardableResult
    func swingModelPart(_ layerID: UUID, _ id: UUID, to degrees: Double) -> Bool {
        guard let layer = document?.layer(id: layerID), let modeled = layer.model?.modeled else { return false }
        var tree = modeled.partTree
        guard let motion = tree.swingMotion(id, to: degrees) else { return false }
        let moving = Self.distinctParts([id], in: tree)
        guard !moving.isEmpty, moving.allSatisfy({ tree.isEditable($0.id) }) else { return false }
        for part in moving {
            var carried = part
            guard carry(&carried, by: motion) else { return false }
            tree.update(part.id) { $0 = carried }
        }
        // The hinges inside it turn with it; its own stays on its line.
        for row in tree.node(id)?.selfAndDescendants ?? [] where row.pivot != nil && row.id != id {
            tree.update(row.id) { $0.pivot = $0.pivot?.moved(by: motion) }
        }
        tree.update(id) { $0.swing = abs(degrees) < 1e-9 ? nil : degrees }
        var next = modeled
        next.partTree = tree
        return (try? settleModel(layer, next)) != nil
    }

    /// Copies of the rows `ids`, one for each share of `motion` (1 is one
    /// whole step away, 2 twice as far, 0.5 half way: Move's x5 and /5), as
    /// one undo step; the rows stay where they were. A component's copy
    /// shares its body with the rest. Returns the copies' top ids, nil when
    /// something could not follow.
    @discardableResult
    func copyModelParts(_ layerID: UUID, _ ids: [UUID], by motion: ModelerMotion, shares: [Double] = [1]) -> [UUID]? {
        guard let layer = document?.layer(id: layerID), let modeled = layer.model?.modeled, !shares.isEmpty else { return nil }
        var tree = modeled.partTree
        let tops = Self.outermost(ids, in: tree)
        guard !tops.isEmpty else { return nil }
        var made: [UUID] = []
        for top in tops {
            for share in shares {
                let step = motion.times(share)
                guard let copy = tree.duplicate(top, follow: { carry(&$0, by: step) }) else { return nil }
                made.append(copy)
            }
        }
        var next = modeled
        next.partTree = tree
        guard (try? settleModel(layer, next)) != nil else { return nil }
        return made
    }

    /// What a group of copies put on a surface is called after.
    static let copiesEnding = " Copies"

    /// Copies of the row `id`, one at each of `spots`, stood on the surface
    /// there: parts of their own, in a group named for the original, one
    /// undo step. Returns the copies; nil when one could not follow.
    @discardableResult
    func insertModelPart(_ layerID: UUID, _ id: UUID, at spots: [SculptInsert]) -> [UUID]? {
        var made: [UUID]?
        let changed = changeModelParts(layerID) { tree in
            made = insert(id, at: spots, in: &tree)
        }
        return changed ? made : nil
    }

    private func insert(_ id: UUID, at spots: [SculptInsert], in tree: inout ModelerPartTree) -> [UUID]? {
        guard let source = tree.node(id), let box = modelRowBounds(source), !spots.isEmpty else { return nil }
        let was = tree
        var made: [UUID] = []
        for spot in spots {
            // A group is reflected only if all of it can be, so its parts
            // stay where they were to each other.
            let inside = source.selfAndDescendants.filter { !$0.isGroup }
            let flips = spot.isMirrored && inside.allSatisfy { partBody($0)?.reflected != nil }
            let motions = spot.motions(low: box.0, high: box.1, reflected: flips)
            let copy = motions.isEmpty ? nil : tree.duplicate(id, follow: { part in
                guard var body = partBody(part) else { return false }
                if flips, let other = body.reflected { body = other }
                do { for m in motions { try body.moveWhole(m) } } catch { return false }
                // Sized for its place, so it shares no body with the rest.
                (part.body, part.component, part.place, part.hidden) = (keepModelerBody(body), nil, nil, false)
                return true
            })
            guard let copy else {
                tree = was
                return nil
            }
            tree.update(copy) { ($0.hidden, $0.locked) = (false, false) }
            made.append(copy)
        }
        let name = source.name + Self.copiesEnding
        let group: UUID
        if let there = tree.node(named: name), there.isGroup {
            group = there.id
        } else {
            let new = ModelerPart(group: name, children: [])
            tree.insert(new, into: tree.parent(of: id)?.id)
            group = new.id
        }
        tree.move(made, into: group, at: .max)
        return made
    }

    /// One part carried by `motion`: its own body moved, or, for a
    /// component's copy, its place. False when it cannot follow (a copy is
    /// never stretched alone).
    private func carry(_ part: inout ModelerPart, by motion: ModelerMotion) -> Bool {
        if part.component != nil {
            guard let place = (part.place ?? .identity).moved(by: motion) else { return false }
            part.place = place.isIdentity ? nil : place
            return true
        }
        guard var body = partBody(part) else { return false }
        do { try body.moveWhole(motion) } catch { return false }
        part.body = keepModelerBody(body)
        part.place = nil
        return true
    }

    /// The parts inside `ids`, each once.
    static func distinctParts(_ ids: [UUID], in tree: ModelerPartTree) -> [ModelerPart] {
        var seen = Set<UUID>()
        return ids.flatMap { tree.parts(in: $0) }.filter { seen.insert($0.id).inserted }
    }

    /// `ids` less any that sit inside another of them.
    static func outermost(_ ids: [UUID], in tree: ModelerPartTree) -> [UUID] {
        let set = Set(ids)
        return ids.filter { id in tree.node(id) != nil && !tree.ancestors(of: id).contains { set.contains($0.id) } }
    }

    /// Make Component: each part in the picked rows becomes a component,
    /// so copies made after share its body. Returns the components made.
    @discardableResult
    func makeModelComponent(_ layerID: UUID, _ ids: [UUID]) -> [UUID] {
        var made: [UUID] = []
        changeModelParts(layerID) { tree in
            for id in ids { made += tree.makeComponent(id) }
        }
        return made
    }

    /// Make Unique: each copy in the picked rows gets a body of its own,
    /// as it stands, and stops following the others.
    @discardableResult
    func makeModelPartUnique(_ layerID: UUID, _ ids: [UUID]) -> Bool {
        var changed = false
        changeModelParts(layerID) { tree in
            for id in ids {
                if tree.makeUnique(id, body: { part in partBody(part).map { keepModelerBody($0) } }) { changed = true }
            }
        }
        return changed
    }

    // MARK: An agent's arrange list

    /// model_solid's `arrange`: each action done to the parts named, in
    /// order, as ONE undo step with whatever steps came before it (the
    /// caller groups them). Throws the first name the model has not got or
    /// the first action that cannot be done; nothing is changed then.
    func arrangeModelParts(_ layerID: UUID, _ actions: [ModelerPartAction]) throws {
        guard let layer = document?.layer(id: layerID), let modeled = layer.model?.modeled else {
            throw ModelerFailure(words: "that layer is not a modelled solid.")
        }
        var tree = modeled.partTree
        for (i, action) in actions.enumerated() {
            func fail(_ words: String) -> ModelerFailure { ModelerFailure(words: "arrange \(i + 1): \(words)") }
            let rows: [ModelerPart]
            switch tree.rows(named: action.names) {
            case .success(let found): rows = found
            case .failure(let missing):
                let have = tree.all.map(\.name).joined(separator: ", ")
                throw fail("no part or group called \(missing.name)\(have.isEmpty ? "; the model has no parts yet" : " (it has \(have))").")
            }
            let ids = rows.map(\.id)
            switch action {
            case .hide: for id in ids { tree.setHidden(id, true) }
            case .show: for id in ids { tree.setHidden(id, false) }
            case .lock: for id in ids { tree.setLocked(id, true) }
            case .unlock: for id in ids { tree.setLocked(id, false) }
            case .solo: if let id = ids.first, !tree.isSolo(id) { tree.solo(id) }
            case .showAll: for row in tree.all { tree.setHidden(row.id, false) }
            case .group(_, let name):
                guard tree.group(ids, name: name ?? tree.freshName("Group")) != nil else {
                    throw fail("those rows are not in one list, so they cannot be grouped.")
                }
            case .ungroup:
                guard let id = ids.first, tree.node(id)?.isGroup == true else { throw fail("\(rows[0].name) is not a group.") }
                tree.ungroup(id)
            case .rename(_, let to): if let id = ids.first { tree.rename(id, to: to) }
            case .regroup(_, let into):
                var group: UUID?
                if let into {
                    guard let g = UUID(uuidString: into).flatMap({ tree.node($0) }) ?? tree.node(named: into), g.isGroup else {
                        throw fail("there is no group called \(into) (make one with group first).")
                    }
                    group = g.id
                }
                guard tree.move(ids, into: group, at: .max) else {
                    throw fail("a group cannot go inside itself or a group in it.")
                }
            case .component: for id in ids { tree.makeComponent(id) }
            case .insert(_, let put):
                guard let id = ids.first, let node = tree.node(id), let box = modelRowBounds(node) else { throw fail("\(rows[0].name) has nothing in it to insert.") }
                // The skin of everything but the part itself and copies of it.
                let own = Set(node.selfAndDescendants.map(\.id)), copies = tree.node(named: node.name + Self.copiesEnding)
                let ground = ([modeledBody(of: layer)] + tree.parts.filter { part in
                    !own.contains(part.id) && copies?.selfAndDescendants.contains { $0.id == part.id } != true
                }.map { partBody($0) }).compactMap { $0 }.filter { $0.sculpts != nil }
                let foot = max(box.1.x - box.0.x, box.1.z - box.0.z)
                guard let spots = put.spots(own: foot, surface: { p in
                    ground.compactMap { $0.sculptSurface(near: p) }.min { ($0.point - p).length < ($1.point - p).length }
                }) else { throw fail("there is no sculpt to put it on; say facing for anything else.") }
                guard insert(id, at: spots, in: &tree) != nil else { throw fail("\(node.name) could not be sized and turned to stand there.") }
            case .unique:
                for id in ids { tree.makeUnique(id, body: { part in partBody(part).map { keepModelerBody($0) } }) }
            case .move(_, let motion, let copies):
                guard ids.allSatisfy({ tree.parts(in: $0).allSatisfy { tree.isEditable($0.id) } }) else {
                    throw fail("a part named is locked.")
                }
                if copies == 0 {
                    for part in Self.distinctParts(ids, in: tree) {
                        var carried = part
                        guard carry(&carried, by: motion) else {
                            throw fail("\(part.name) is a component's copy; copies move and turn about the upright but never stretch alone (make it unique first).")
                        }
                        tree.update(part.id) { $0 = carried }
                    }
                } else {
                    for top in Self.outermost(ids, in: tree) {
                        for n in 1...copies {
                            let step = motion.times(Double(n))
                            guard tree.duplicate(top, follow: { carry(&$0, by: step) }) != nil else {
                                throw fail("a copy of \(tree.node(top)?.name ?? "it") could not follow that motion.")
                            }
                        }
                    }
                }
            }
        }
        var next = modeled
        next.partTree = tree
        try settleModel(layer, next)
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
                        material: NaturalMaterial?? = nil,
                        dress: AgentModelerCall? = nil) throws -> (UUID, UUID, ModelerBody) {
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
                                            material: material, dress: dress, part: found.id)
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
        let shells = body.takeExtracted()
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
        next.partTree = adding(shells, to: parts)
        let id = try settleModel(existing, next, frame: frame, name: name, material: material, dress: dress)
        return (id, made.id, body)
    }
}
