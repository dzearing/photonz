import Foundation
import PhotonzCore
import PhotonzRender

// MARK: - Parts in the modelling view
//
// SketchUp's groups (`ModelerParts.swift`): the session works on ONE body at
// a time, the model's loose body or the part opened by a double click, and
// everything else is drawn round it (`surroundings`), dimmed inside a part.
// A click at the top level on a part picks it whole; a double click enters
// it; Esc or a click on nothing leaves. Make Group (Cmd G) makes a part from
// the loose geometry picked, or wraps picked parts in a group.

/// What the drawing round the worked body depends on.
struct SurroundingsKey: Equatable {
    var modeled: ModeledSolid
    var openPart: UUID?
    var carried: Set<UUID> = []
}

/// Parts picked whole that Move, Rotate or Scale is carrying: the rows
/// picked, the parts inside them, and the picks that name them in the body
/// the session works on while they move.
struct PartCarry: Equatable {
    var rows: [UUID]
    var parts: Set<UUID>
    var picks: [ModelerPick]
}

extension ModelerController {

    /// The model's parts tree as the document has it.
    var partTree: ModelerPartTree {
        guard let layerID, let editor else { return ModelerPartTree() }
        return editor.modelParts(layerID)
    }

    /// The part being worked on, when one is open.
    var openPartNode: ModelerPart? { openPart.flatMap { partTree.node($0) } }

    /// Where the viewport header says you are: the groups round the open
    /// part and the part, outermost first; empty at the top level.
    var partTrail: [String] {
        guard let openPart, let node = partTree.node(openPart) else { return [] }
        return partTree.ancestors(of: openPart).map(\.name) + [node.name]
    }

    /// The body the session works on, read from `layer`: the open part's,
    /// else the loose one.
    func workedBody(of layer: Layer) -> ModelerBody? {
        guard let editor else { return nil }
        if let openPart, let node = layer.model?.modeled?.partTree.node(openPart) {
            return editor.partBody(node)
        }
        return editor.modeledBody(of: layer)
    }

    /// Everything shown round the worked body; nil when there is nothing.
    var surroundings: ModelerAssembly? {
        guard let editor, let layerID, let modeled = editor.document?.layer(id: layerID)?.model?.modeled,
              modeled.parts != nil else { return nil }
        // Hide Rest of Model: inside a part, nothing round it at all.
        if openPart != nil, view.hidesRestOfModel { return nil }
        let carried = carrying?.parts ?? []
        let key = SurroundingsKey(modeled: modeled, openPart: openPart, carried: carried)
        if let kept = surroundingsCache, kept.key == key { return kept.assembly }
        let made = editor.assembledModel(modeled, leavingOut: openPart, loose: openPart != nil, leaving: carried)
        surroundingsCache = (key, made)
        return made
    }

    /// What the view draws round the worked body: the parts but the
    /// plants, and the plants apart, each where its box stands, to be drawn
    /// as plants (`ModelerViewport.plants`). The box is still what is picked
    /// and snapped to (`surroundings`).
    var drawnSurroundings: DrawnSurroundings {
        guard let editor, let layerID, let modeled = editor.document?.layer(id: layerID)?.model?.modeled,
              modeled.parts != nil else { return DrawnSurroundings() }
        if openPart != nil, view.hidesRestOfModel { return DrawnSurroundings() }
        let all = modeled.partTree.parts
        let plants = Set(all.filter { $0.growth != nil }.map(\.id))
        guard !plants.isEmpty else { return DrawnSurroundings(body: surroundings?.body) }
        let carried = carrying?.parts ?? []
        let key = SurroundingsKey(modeled: modeled, openPart: openPart, carried: carried)
        if let kept = drawnSurroundingsCache, kept.key == key { return kept.drawn }
        let rest = editor.assembledModel(modeled, leavingOut: openPart, loose: openPart != nil,
                                         leaving: carried.union(plants))
        let others = Set(all.map(\.id)).subtracting(plants)
        let grown = editor.assembledModel(modeled, leavingOut: openPart, loose: false, leaving: carried.union(others))
        let made = DrawnSurroundings(body: rest.body, plants: ModelerViewport.plantCopies(grown))
        drawnSurroundingsCache = (key, made)
        return made
    }

    /// The plant parts picked whole, or inside a group picked whole.
    var pickedPlants: Set<UUID> {
        guard !pickedParts.isEmpty else { return [] }
        return Set(pickedParts.flatMap { partTree.parts(in: $0) }.filter { $0.growth != nil }.map(\.id))
    }

    /// Hands the session the parts round the body, so a shape drawn on one
    /// lands on its face (as a face of its own) and drawing snaps to their
    /// corners. Only when they changed: the session is observed.
    func syncSurroundings() {
        let round = surroundings?.body
        guard session.surroundings?.body != round else { return }
        quietly { $0.setSurroundings(round) }
    }

    /// The part under `ray` in the surroundings, when it is nearer than
    /// anything of the worked body.
    func partUnder(_ ray: ModelerRay) -> ModelerPart? {
        guard let round = surroundings, !round.body.faces.isEmpty || round.body.sculpts != nil else { return nil }
        // A face or a sculpt, whichever is nearer.
        let face = ModelerPicker(round.body).face(along: ray)
        let soft = round.body.sculpt(along: ray)
        guard let t = [face?.t, soft?.hit.distance].compactMap({ $0 }).min() else { return nil }
        if let own = session.picker.face(along: ray), own.t <= t { return nil }
        if let own = session.body.sculpt(along: ray), own.hit.distance <= t { return nil }
        guard let owner = soft?.hit.distance == t ? soft?.id : face?.face, let part = round.part(owning: owner) else { return nil }
        // At the top level a click on a part in a group picks the group
        // round it, outermost first (Layers' rule: a group is one thing
        // until you step in).
        if openPart == nil, let outer = partTree.ancestors(of: part.id).first { return outer }
        return part
    }

    /// Whether anything of the model is under `ray`.
    func anythingUnder(_ ray: ModelerRay) -> Bool {
        if session.picker.face(along: ray) != nil || session.under(ray) != nil || session.body.sculpt(along: ray) != nil { return true }
        guard let round = surroundings else { return false }
        if round.body.sculpt(along: ray) != nil { return true }
        return ModelerPicker(round.body).face(along: ray) != nil
    }

    // MARK: Picking and entering

    /// A Select click, before the session's own picking. True when it was a
    /// part's: picked whole on one click, entered on two. A click on
    /// nothing inside a part leaves it.
    func selectClick(_ ray: ModelerRay, clicks: Int, change: ModelerPickChange) -> Bool {
        if let part = partUnder(ray) {
            if clicks >= 2 {
                enter(part.id)
            } else {
                pickPart(part.id, change)
            }
            return true
        }
        if !pickedParts.isEmpty, change == .replace {
            pickedParts = []
            bump()
        }
        // A double click on a sculpt takes up the brushes on it.
        if clicks == 2, change == .replace, let soft = session.body.sculpt(along: ray),
           session.picker.face(along: ray).map({ $0.t > soft.hit.distance }) ?? true {
            setTool(.sculpt)
            return true
        }
        if openPart != nil, clicks == 1, change == .replace, !anythingUnder(ray) {
            leavePart()
            return true
        }
        return false
    }

    /// Picks a part or group whole (a click on it, or its row in Layers).
    func pickPart(_ id: UUID, _ change: ModelerPickChange = .replace) {
        switch change {
        case .replace: pickedParts = [id]
        default:
            if let i = pickedParts.firstIndex(of: id) { pickedParts.remove(at: i) } else { pickedParts.append(id) }
        }
        self.change { $0.clearPick() }
        bump()
    }

    /// Picks these rows whole, as they are (a drag in Layers that moved them).
    func pickParts(_ ids: [UUID]) {
        pickedParts = ids
        self.change { $0.clearPick() }
        bump()
    }

    /// Enters a part to work on it alone, or a group to pick inside it.
    func enter(_ id: UUID) {
        sculpting.finish()
        guard let layerID, let editor, let layer = editor.document?.layer(id: layerID),
              let node = partTree.node(id) else { return }
        guard partTree.isEditable(id) else {
            say("\(node.name) is locked")
            return
        }
        if node.isGroup {
            // A group opens to show its parts; the first is entered.
            guard let first = partTree.parts(in: id).first(where: { partTree.isShown($0.id) }) else { return }
            enter(first.id)
            return
        }
        openPart = id
        pickedParts = []
        if let body = workedBody(of: layer) {
            change { $0.replaceBody(body) }
        }
        change { $0.clearPick() }
        bump()
    }

    /// Back to the top level: the loose body worked on, every part whole.
    func leavePart() {
        sculpting.finish()
        guard let left = openPart, let layerID, let editor, let layer = editor.document?.layer(id: layerID) else { return }
        openPart = nil
        pickedParts = [left]
        if let body = editor.modeledBody(of: layer) { change { $0.replaceBody(body) } }
        change { $0.clearPick() }
        bump()
    }

    // MARK: Make Group

    /// Cmd G: the loose geometry picked becomes a part; parts picked are
    /// wrapped in a group. True when something was made.
    @discardableResult
    func makeGroup() -> Bool {
        guard let editor, let layerID else {
            say("Draw something first")
            return false
        }
        if pickedParts.count >= 1 {
            guard let group = editor.groupModelParts(layerID, pickedParts) else { return false }
            pickedParts = [group]
            bump()
            say("Grouped")
            return true
        }
        guard openPart == nil else {
            say("Leave the part to group it")
            return false
        }
        guard !session.picks.isEmpty, let made = editor.makePart(layerID, from: session.worked) else {
            say("Pick something to group")
            return false
        }
        if let layer = editor.document?.layer(id: layerID), let body = editor.modeledBody(of: layer) {
            change { $0.replaceBody(body) }
        }
        change { $0.clearPick() }
        pickedParts = [made]
        bump()
        say("Made a part")
        return true
    }

    /// Shift Cmd G: the picked groups come apart.
    @discardableResult
    func ungroup() -> Bool {
        guard let editor, let layerID else { return false }
        let groups = pickedParts.filter { partTree.node($0)?.isGroup == true }
        guard !groups.isEmpty else { return false }
        var freed: [UUID] = []
        for g in groups { freed += editor.ungroupModelPart(layerID, g) }
        pickedParts = freed
        bump()
        return true
    }

    /// Whether Make Group would do something now.
    var canMakeGroup: Bool {
        !pickedParts.isEmpty || (openPart == nil && !session.picks.isEmpty && layerID != nil)
    }

    var canUngroup: Bool { pickedParts.contains { partTree.node($0)?.isGroup == true } }

    /// The faces of the picked parts in the surroundings, for the pick's
    /// highlight.
    var pickedPartFaces: Set<Int> {
        guard !pickedParts.isEmpty, let round = surroundings else { return [] }
        let inside = Set(pickedParts.flatMap { partTree.parts(in: $0).map(\.id) })
        return Set(round.body.faces.keys.filter { round.part(owning: $0).map { inside.contains($0.id) } ?? false })
    }

    /// The numbers their drawn surfaces are named by, so a picked part is lit
    /// whole whether it is made of faces or is a sculpt.
    var pickedPartNumbers: Set<Int> {
        guard !pickedParts.isEmpty, let round = surroundings else { return [] }
        return round.numbers(of: Set(pickedParts.flatMap { partTree.parts(in: $0).map(\.id) }))
    }

    // MARK: Components

    /// Make Component on the parts picked whole: copies made after (Move
    /// with Option) share each part's body, so changing one changes all.
    @discardableResult
    func makeComponent() -> Bool {
        guard let editor, let layerID, !pickedParts.isEmpty else {
            say("Pick a part first")
            return false
        }
        guard !editor.makeModelComponent(layerID, pickedParts).isEmpty else { return false }
        bump()
        say("Component")
        return true
    }

    /// Make Unique on the copies picked: each stops following the others.
    @discardableResult
    func makeUnique() -> Bool {
        guard let editor, let layerID, editor.makeModelPartUnique(layerID, pickedParts) else { return false }
        bump()
        say("Unique")
        return true
    }

    var canMakeComponent: Bool { pickedParts.contains { !partTree.isComponent($0) } }

    var canMakeUnique: Bool { pickedParts.contains { partTree.holdsComponent($0) } }

    // MARK: Move, Rotate and Scale on parts picked whole

    /// A press with Move, Rotate or Scale while parts are picked whole at
    /// the top level: the parts join the worked body for the length of the
    /// move, picked whole, so the session's own Move (its snapping, axis
    /// locks, typed distances and Option copies) carries them. Where it
    /// lands goes through the parts tree (`landCarry`), never the kernel's
    /// joining, so a part set down on another stays a part.
    func carryPickedParts() {
        guard carrying == nil, openPart == nil, !pickedParts.isEmpty, session.draft == nil,
              [.move, .rotate, .scale].contains(session.tool),
              let editor, let layerID, let layer = editor.document?.layer(id: layerID),
              let modeled = layer.model?.modeled, let loose = editor.modeledBody(of: layer) else { return }
        let tree = modeled.partTree
        let parts = EditorState.distinctParts(pickedParts, in: tree).filter { tree.isShown($0.id) }
        guard !parts.isEmpty else { return }
        guard parts.allSatisfy({ tree.isEditable($0.id) }) else {
            say("Locked")
            return
        }
        var carried = ModelerBody()
        for part in parts {
            if let body = editor.partBody(part) { carried = carried.placing(body) }
        }
        guard !carried.isEmpty else { return }
        let shift = loose.placingShift
        let together = loose.placing(carried)
        let picks = carried.faces.keys.sorted().map { ModelerPick.face($0 + shift) }
            + carried.edges.keys.sorted().map { ModelerPick.edge($0 + shift) }
        carrying = PartCarry(rows: pickedParts, parts: Set(parts.map(\.id)), picks: picks)
        // Not `change`: its redraw would see a carry with no move under way
        // yet and end it. The press that follows redraws.
        quietly {
            $0.replaceBody(together)
            $0.pickExactly(picks)
        }
    }

    /// The carry ends: with `steps` (the session's Move landing) the parts
    /// are moved or copied in the tree, one undo step; without, nothing
    /// moved. Either way the worked body is the loose one again.
    func landCarry(_ steps: [ModelerStep]?) {
        guard let carry = carrying else { return }
        carrying = nil
        guard let editor, let layerID else { return }
        var landed: [UUID]?
        var copied = false
        if let steps, steps.count == 1, case .transform(_, let motion, let shares) = steps[0] {
            if shares.isEmpty {
                landed = editor.moveModelParts(layerID, carry.rows, by: motion) ? carry.rows : nil
                if landed == nil { say("A copy can move and turn, but not stretch alone") }
            } else {
                landed = editor.copyModelParts(layerID, carry.rows, by: motion, shares: shares)
                copied = landed != nil
            }
        }
        let loose = editor.document?.layer(id: layerID).flatMap { editor.modeledBody(of: $0) }
        let made = copied ? session.lastCopy : nil
        quietly {
            if let loose { $0.replaceBody(loose) }
            $0.clearPick()
            // Kept for x5, though its picks name the carried parts.
            $0.rememberCopy(made)
        }
        lastPartCopy = copied ? carry : nil
        if let landed {
            pickedParts = landed
            if copied { say("Copied") }
        }
        bump()
    }

    /// Return after a copy of parts with x5 or /5 typed: the session hands
    /// back its array as a transform of the carried picks; the parts are
    /// copied that many more times instead. True when it was theirs.
    func landPartArray(_ steps: [ModelerStep]) -> Bool {
        guard let made = lastPartCopy, steps.count == 1, case .transform(let picks, let motion, let shares) = steps[0],
              picks == made.picks, !shares.isEmpty, let editor, let layerID else { return false }
        lastPartCopy = nil
        if let copies = editor.copyModelParts(layerID, made.rows, by: motion, shares: shares) {
            pickedParts = Array(copies.suffix(made.rows.count))
            say("\(copies.count + 1) copies")
        }
        bump()
        return true
    }
}

/// What the modelling view draws round the worked body: every part but the
/// plants as one body, and the plants to be grown in their boxes.
struct DrawnSurroundings: Equatable {
    var body: ModelerBody?
    var plants: [ModelerViewport.PlantCopy] = []
}
