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

    /// Cut Panel, Soften Edge or Thicken: at once with a number, else shown
    /// with one until another is typed, or Return or a click lands it.
    /// `target` is the sweep under the pointer, for Thicken.
    func ask(_ kind: ModelerAsk.Kind, _ amount: Double? = nil, target: Int? = nil) {
        if let amount {
            act { $0.askNow(kind, amount) }
            return
        }
        var started = false
        change { started = $0.startAsk(kind, target: target) }
        say(started ? "Type a \(kind.label.lowercased()), then Return" : need(kind))
    }

    private func need(_ kind: ModelerAsk.Kind) -> String {
        switch kind {
        case .cutPanel: ModelerSkinCommand.cutPanel.need
        case .soften: ModelerSkinCommand.soften.need
        case .thicken: ModelerMenu.row(.modelerThicken)?.need ?? ""
        }
    }

    /// Whether Model ▸ Shape ▸ Blend has a blend to change, or (turning) a
    /// surface through closed curves.
    func canBlend(turning: Bool) -> Bool {
        session.blendInHand != nil || turning && session.suits(.turnLeft)
    }

    /// Model ▸ Shape ▸ Blend: where the change of shape happens, or the seam
    /// turned: a picked surface's first, else the only blend's.
    func blendCommand(ease: ModelerBlendEase?, turn: String?) {
        if let turn {
            if session.suits(.turnLeft) {
                runSkin(turn == "left" ? .turnLeft : .turnRight)
            } else if let sweep = session.blendInHand {
                turnBlendSeam(of: sweep, by: turn == "left" ? -ModelerSession.seamTurn : ModelerSession.seamTurn)
            }
        }
        if let ease, let sweep = session.blendInHand { setBlend(of: sweep, ease: ease) }
    }

    /// Model ▸ Shape ▸ Leave a Copy, Option tapped with Move or Rotate.
    func toggleLeaveCopy() {
        if positioningPattern { setPositioningPattern(false) }
        change { $0.toggleLeaveCopy() }
        say(session.leavesACopy ? "Copy" : "Move")
    }

    /// Model ▸ Shape ▸ Leave the Outline, Option held with Push Pull.
    func toggleLeaveOutline() {
        change { $0.toggleLeaveOutline() }
        say(session.leavesOutline ? "Leaves the outline" : "Push Pull")
    }

    /// The picked edge two surfaces share softened with these radii; nil
    /// makes it sharp.
    func softenSeam(_ radii: [ModelerRadius]?, _ meets: ModelerSkin.Meeting) {
        session.softSeamSteps(radii: radii, meets: meets).map(apply)
    }
}
