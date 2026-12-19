import PhotonzCore

// MARK: - Panels, thickness, shells and soft edges from the panel and menus
//
// The commands and what they make of the pick are
// `ModelerSession+Finish.swift`; every change here is one step, one undo.

extension ModelerController {

    /// The cuts in hand given new numbers.
    func setCuts(_ numbers: ModelerFinishStep.Numbers) {
        session.finishSteps(numbers).map(apply)
    }

    func setThickness(_ metres: Double) {
        session.thicknessSteps(metres).map(apply)
    }

    /// Shell on the picked faces: at once with a thickness, else following
    /// the pointer until a click, a number or Return.
    func shell(_ thickness: Double?) {
        if let thickness {
            guard let steps = session.shellSteps(thickness) else { return say("Pick the faces to leave open") }
            apply(steps)
            return
        }
        var started = false
        change { started = $0.startShell() }
        if !started { say("Pick the faces to leave open") }
    }

    /// The right-click's Shell on a face (or the picked faces, when it is
    /// one of them).
    func startShell(face: Int) {
        if !session.picks.contains(.face(face)) { change { $0.pickExactly([.face(face)]) } }
        shell(nil)
    }

    /// The picked edge two surfaces share softened with these radii; nil
    /// makes it sharp.
    func softenSeam(_ radii: [ModelerRadius]?, _ meets: ModelerSkin.Meeting) {
        session.softSeamSteps(radii: radii, meets: meets).map(apply)
    }
}
