import AppKit
import PhotonzCore

// MARK: - What an empty 3D layer starts with
//
// `ModelerStart` says what the four ways are and what each puts there; this
// does one. Each is one undo step, and an undo back to nothing asks again.

extension ModelerController {

    /// Nothing in the model at all: no body, no part, no line held.
    var isBlankModel: Bool { session.body.isBlank && !holdsSteps && openPart == nil && partTree.isEmpty }

    /// The four are up: until something is begun, or a tool is taken up.
    var showsStarts: Bool { isBlankModel && !startsPassed && session.draft == nil && session.typed.isEmpty }

    /// The view being worked in looks at the model squarely from `view`.
    func isSeen(from view: ModelerStandardView) -> Bool { camera(of: activePane).standardView == view }

    func begin(_ start: ModelerStart) {
        switch start {
        case .clay, .skeleton:
            apply(start.steps)
            guard !isBlankModel else { return }
            setTool(.sculpt)
            if start == .skeleton { sculpting.take(.balls) }
            // The clay fills the view, so the brush is small beside it.
            if start == .clay { frameAll() }
        case .draw: setTool(.rectangle)
        case .shape:
            choosingShape = true
            clearNotice()
        }
        if let next = start.next { say(next) }
    }

    /// Escape: from the shapes to the four, and from a tool taken up with
    /// nothing made yet. False when there is nothing to go back to.
    func stepBackToStarts() -> Bool {
        guard isBlankModel, choosingShape || startsPassed else { return false }
        if session.tool != .rectangle { setTool(.rectangle) }
        (startsPassed, choosingShape) = (false, false)
        clearNotice()
        return true
    }

    /// A ready shape: in the middle of an empty model, beside what is there
    /// otherwise, with Select in hand to go on with it.
    func add(_ shape: ModelerStartShape) {
        if session.tool == .sculpt || session.draft != nil { setTool(.select) }
        let was = isBlankModel ? nil : wholeBody.framingBounds()
        let place = shape.place(beside: was), before = revision
        apply(shape.steps(at: place.at, scale: place.scale), material: layerID == nil ? shape.material : nil)
        guard revision != before, !isBlankModel else { return }
        setTool(.select)
        if was != nil { frameAll() }
    }
}
