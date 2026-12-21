import Foundation
import PhotonzCore

// MARK: - Set Hinge and Swing, from the window
//
// The agent hinges a door with key_part; a person does it here
// (`ModelerPartHinge.swift`). Set Hinge on a part or group (its row's
// right-click menu, or Properties) waits for two clicks on its edges, each
// taken to the edge's end when near it; the hinge is kept on the part. Swing
// in Properties then turns it about that hinge to the angle typed, one undo
// step, positive anticlockwise seen from the second point (key_part's rule).

/// Set Hinge under way: the row being hinged, the point the first click
/// took, and the edges a click is read against (the row's own bodies).
struct ModelerHingeSetting {
    var row: UUID
    var first: Vec3?
    var picker: ModelerPicker
    /// Its smooth objects' surfaces: a door skin made smooth has no edges.
    var cages: ModelerCagePicker
}

extension ModelerController {

    /// The hinge of the one row picked whole, when it has one.
    var pickedHinge: ModelerPartPivot? {
        guard pickedParts.count == 1, let id = pickedParts.first else { return nil }
        return partTree.node(id)?.pivot
    }

    /// Starts Set Hinge on `id`: picks it, and asks for two points on the
    /// edge it turns on.
    func beginHinge(_ id: UUID) {
        guard let editor, let layerID, let node = partTree.node(id) else { return }
        guard partTree.isEditable(id) else {
            say("\(node.name) is locked")
            return
        }
        if openPart != nil { leavePart() }
        let assembly = ModelerAssembly(loose: nil, tree: ModelerPartTree([node]), leaving: []) { ref in
            editor.storedModelerBody(ref)
        }
        guard !assembly.body.faces.isEmpty || !(assembly.body.cages ?? [:]).isEmpty else {
            say("\(node.name) has nothing to hinge on")
            return
        }
        pickedParts = [id]
        change { $0.clearPick() }
        hingeSetting = ModelerHingeSetting(row: id, first: nil, picker: ModelerPicker(assembly.body),
                                           cages: ModelerCagePicker(assembly.body))
        say("Click the hinge's first point")
        bump()
    }

    /// Drops Set Hinge without changing anything.
    func cancelHinge() {
        guard hingeSetting != nil else { return }
        hingeSetting = nil
        say("No hinge set")
        bump()
    }

    /// A viewport click while Set Hinge is under way. True when it was
    /// Set Hinge's: the first point taken, or the hinge made.
    func hingeClick(_ ray: ModelerRay) -> Bool {
        guard var setting = hingeSetting else { return false }
        guard let point = ModelerHingePoint.point(along: ray, in: setting.picker, cages: setting.cages) else {
            say("Click on \(partTree.node(setting.row)?.name ?? "the part")")
            return true
        }
        guard let first = setting.first else {
            setting.first = point
            hingeSetting = setting
            say("Click the hinge's second point")
            bump()
            return true
        }
        guard (point - first).length > ModelerBody.tolerance * 10 else {
            say("Click a second point along the edge")
            return true
        }
        hingeSetting = nil
        guard let editor, let layerID, editor.setModelPartHinge(layerID, setting.row, from: first, to: point) else {
            say("That hinge could not be set")
            bump()
            return true
        }
        pickedParts = [setting.row]
        say("Hinge set")
        bump()
        return true
    }

    /// Swings the one row picked whole to `degrees` open about its hinge.
    func swingPicked(to degrees: Double) {
        guard pickedParts.count == 1, let id = pickedParts.first, let editor, let layerID else { return }
        guard editor.swingModelPart(layerID, id, to: degrees) else { return }
        pickedParts = [id]
        bump()
    }

    /// The hinge line to draw: the one being set (from its first point to
    /// the second), else the picked row's, as a run of points.
    var hingeRun: [Vec3]? {
        if let setting = hingeSetting {
            guard let first = setting.first else { return nil }
            return [first]
        }
        guard let hinge = pickedHinge, pickedParts.count == 1, let id = pickedParts.first,
              let row = partTree.node(id), let editor, let box = editor.modelRowBounds(row) else { return nil }
        // The hinge drawn as long as the row is tall along it, centred on
        // where the row stands.
        let size = (box.1 - box.0).length
        let middle = (box.0 + box.1) * 0.5
        let centre = hinge.point + hinge.axis * (middle - hinge.point).dot(hinge.axis)
        return [centre - hinge.axis * (size * 0.5), centre + hinge.axis * (size * 0.5)]
    }

    /// The part a command names, else the one picked whole.
    func commandPart(_ name: String?) -> UUID? {
        if let name, !name.isEmpty { return partTree.node(named: name)?.id }
        guard pickedParts.count == 1 else { return nil }
        return pickedParts.first
    }

    /// Set Hinge from the menu bar or an agent: with `from` and `to`
    /// ("x, y, z" metres) the hinge is set at once, else the next two clicks
    /// set it; `swing` then turns it that far open.
    func hingeCommand(_ id: UUID, from: String?, to: String?, swing: Double?) {
        guard let editor, let layerID else { return }
        func point(_ words: String?) -> Vec3? {
            let n = (words ?? "").split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            return n.count == 3 ? Vec3(n[0], n[1], n[2]) : nil
        }
        if let a = point(from), let b = point(to) {
            guard editor.setModelPartHinge(layerID, id, from: a, to: b) else {
                say("That hinge could not be set")
                return
            }
            pickedParts = [id]
        } else if swing == nil || partTree.node(id)?.pivot == nil {
            beginHinge(id)
            return
        }
        if let swing { editor.swingModelPart(layerID, id, to: swing) }
        pickedParts = [id]
        bump()
    }
}
