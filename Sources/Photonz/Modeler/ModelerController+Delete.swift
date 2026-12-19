import PhotonzCore

// MARK: - Delete
//
// Delete and Forward Delete, Edit ▸ Delete, the right-click's Delete and
// `modeler_delete` all land here. What goes is worked out in PhotonzCore
// (`ModelerDelete.swift`); it is one undo step whatever was picked.

extension ModelerController {

    /// Whether something is picked that Delete could act on.
    var canDelete: Bool {
        session.picked != nil || session.cagePick != nil || session.skinPick != nil || session.pickedGuide != nil
            || !pickedParts.isEmpty || pickedBlueprint != nil
    }

    /// The key: the last character typed while a size is being typed, else
    /// what is picked. With neither it does nothing.
    func deletePressed() {
        if session.draft != nil || session.cageCommandUnderWay || !session.typed.isEmpty {
            change { $0.deleteTyped() }
        } else {
            deletePicked()
        }
    }

    /// Takes whatever is picked: a guide, a blueprint, parts picked whole,
    /// or lines, faces and corners of the body.
    func deletePicked() {
        if session.pickedGuide != nil {
            change { $0.deletePickedGuide() }
        } else if let id = pickedBlueprint {
            deleteBlueprint(id)
        } else if !pickedParts.isEmpty, session.picks.isEmpty {
            deletePickedParts()
        } else if let steps = takeDeletion() {
            // What the last Delete said is over with this one.
            clearNotice()
            apply(steps)
        } else if session.picked != nil || session.cagePick != nil || session.skinPick != nil {
            say(session.deleteRefusal)
        }
    }

    private func takeDeletion() -> [ModelerStep]? {
        var steps: [ModelerStep]?
        change { steps = $0.deletePick() }
        return steps
    }

    /// A right-click on `target`: it is picked, unless it is part of the pick
    /// already, so what the menu's Delete would take is lit while it is up.
    func pickUnderMenu(_ target: ModelerPick) {
        if !pickedParts.isEmpty { pickedParts = [] }
        if pickedBlueprint != nil { pickBlueprint(nil) }
        change { $0.pickForDelete(target) }
    }

    /// The parts picked whole, in one step; a locked one stays.
    private func deletePickedParts() {
        guard let editor, let layerID else { return }
        let going = pickedParts.filter { partTree.isEditable($0) }
        guard !going.isEmpty else {
            say("That part is locked")
            return
        }
        editor.changeModelParts(layerID) { tree in
            for id in going { tree.remove(id) }
        }
        pickedParts = pickedParts.filter { !going.contains($0) }
        bump()
    }
}
