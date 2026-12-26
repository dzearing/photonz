import Foundation
import PhotonzCore
import PhotonzRender

// MARK: - The pick, as Properties says it and changes it
//
// The rules are `ModelerPickPanel.swift`; this is where a value typed into
// the panel, or a button under it, becomes one undo step on the model.

/// The parts picked whole (or the one being worked on), as the panel reads
/// them. Worked out when the pick or the model changes, never on a redraw.
struct ModelerPartFacts: Equatable {
    var ids: [UUID]
    var heading: ModelerPartHeading
    /// The box round them; nil when none can be read.
    var low: Vec3?
    var high: Vec3?
    /// What a typed number can change; the rest is read.
    var settable: Set<ModelerBoxValue>
    var actions: [ModelerPickAction]

    var box: (Vec3, Vec3)? { low.flatMap { lo in high.map { (lo, $0) } } }
}

extension ModelerController {

    /// The parts the panel is about, read off the model as it stands.
    func readPartFacts() -> ModelerPartFacts? {
        guard let editor, !pickedParts.isEmpty else { return nil }
        let tree = partTree
        guard let heading = tree.heading(of: pickedParts) else { return nil }
        let parts = EditorState.distinctParts(pickedParts, in: tree)
        let held = parts.compactMap { part in editor.partBody(part).map { (id: part.id, body: $0) } }
        let bodies = held.map(\.body)
        let drawn = bodies.contains(where: \.hasCuts) ? drawnOutline() : nil
        // A cut body's size is read off the drawn model: measuring it here
        // would make every cut again.
        let boxes = held.compactMap { drawn?.box(of: $0.id) ?? $0.body.bounds() }
        var facts = ModelerPartFacts(ids: pickedParts, heading: heading, settable: [], actions: [])
        if let first = boxes.first {
            let box = boxes.dropFirst().reduce(first) { a, b in
                (Vec3(min(a.0.x, b.0.x), min(a.0.y, b.0.y), min(a.0.z, b.0.z)),
                 Vec3(max(a.1.x, b.1.x), max(a.1.y, b.1.y), max(a.1.z, b.1.z)))
            }
            facts.low = box.0
            facts.high = box.1
            if parts.allSatisfy({ tree.isEditable($0.id) }) {
                facts.settable = ModelerBoxValue.settable(bodies, box: box, holdsCopies: parts.contains { $0.component != nil })
            }
        }
        if pickedParts.count == 1, let row = tree.node(pickedParts[0]) {
            facts.actions = tree.isEditable(row.id)
                ? ModelerPickAction.part(isGroup: row.isGroup, hinged: row.pivot != nil, isComponent: tree.isComponent(row.id))
                : []
        } else {
            facts.actions = [.group, tree.isComponent(pickedParts[0]) ? .makeUnique : .makeComponent]
        }
        return facts
    }

    /// The whole model's box and how many parts it has, when it has parts:
    /// what nothing picked reads.
    func readWholeModel() -> ModelerWholeFacts? {
        guard openPart == nil, let editor, let layerID, let modeled = editor.document?.layer(id: layerID)?.model?.modeled,
              !modeled.partTree.isEmpty, let box = drawnOutline()?.box else { return nil }
        return ModelerWholeFacts(parts: modeled.partTree.parts.count, low: box.0, high: box.1)
    }

    /// The model as the picture draws it: its box and each part's, already
    /// known. Cutting every finish again to measure them took 40 seconds on a
    /// car of 277 pieces.
    private func drawnOutline() -> SolidOutline? {
        guard let editor, let layerID, let model = editor.document?.layer(id: layerID)?.model else { return nil }
        if let known = SolidOutlineBook.shared.outline(of: model.asset.id) { return known }
        ModelRenderer.shared.readOutline(of: model, store: editor.store)
        return SolidOutlineBook.shared.outline(of: model.asset.id)
    }

    /// A size or place typed for the parts picked whole: one undo step.
    func setPart(_ value: ModelerBoxValue, to metres: Double) {
        guard let facts = partFacts, let box = facts.box, let editor, let layerID else { return }
        let bodies = EditorState.distinctParts(facts.ids, in: partTree).compactMap { editor.partBody($0) }
        guard let motion = value.motion(to: metres, box: box, bodies: bodies),
              editor.moveModelParts(layerID, facts.ids, by: motion) else {
            say("Can't size that here")
            return
        }
        pickedParts = facts.ids
        bump()
    }

    /// A size typed for the smooth body.
    func setSmooth(_ size: ModelerBoxValue, to metres: Double) { applyKeepingCage(session.smoothSizeStep(size, to: metres)) }

    /// How smooth the smooth body is, the final picture with it.
    func setSmoothness(_ level: Int) { applyKeepingCage(session.smoothnessStep(level)) }

    private func applyKeepingCage(_ step: ModelerStep?) {
        guard let step else { return }
        let pick = session.cagePick
        apply([step])
        change { $0.setCagePick(pick) }
    }

    /// A place typed for the picked point.
    func setPoint(_ value: ModelerBoxValue, to metres: Double) {
        guard let pick = session.picked, pick.kind == .vertex,
              let steps = ModelerPickFacts.pointSteps(value, to: metres, of: pick, in: session.body) else {
            say("Can't move that here")
            return
        }
        apply(steps)
    }

    /// A button under the pick's values, or its row in the right-click menu.
    func run(_ action: ModelerPickAction) {
        switch action {
        case .divide: change { _ = $0.startDividePicked() }
        case .round: softenPicked(shape: .round)
        case .makeSharp: softenPicked(nil)
        case .pushPull: startOnPickedFace(.pushPull)
        case .offset: startOnPickedFace(.offset)
        case .editPart: pickedParts.first.map(enter)
        case .setHinge, .moveHinge: pickedParts.first.map(beginHinge)
        case .makeComponent: makeComponent()
        case .makeUnique: makeUnique()
        case .group: makeGroup()
        case .extrude, .inset, .loopCut, .slide, .crease, .merge, .dissolve: action.cageCommand.map { runCage($0) }
        }
    }

    private func startOnPickedFace(_ tool: ModelerTool) {
        if positioningPattern { setPositioningPattern(false) }
        change { $0.startOnPickedFace(tool) }
    }

    /// The model file's name for a surface of the body being worked on, a
    /// part's numbered in its own block.
    func surfaceName(_ kind: String, _ number: Int) -> String { partTree.surface(kind, number, in: openPart) }

    /// The surfaces of the parts the panel is about: picked whole, or the
    /// one open. Nil at the top level with none picked.
    func partSurfaces(_ model: ModelContent) -> [String]? {
        let ids = pickedParts.isEmpty ? openPart.map { [$0] } ?? [] : pickedParts
        return ids.isEmpty ? nil : partTree.surfaces(of: ids, in: model.materials)
    }
}

/// The whole model, parts and all, with nothing picked.
struct ModelerWholeFacts: Equatable {
    var parts: Int
    var low: Vec3
    var high: Vec3
}
