import AppKit
import Observation
import PhotonzCore
import PhotonzRender

// MARK: - The modelling view's state in the app
//
// One sitting in the modelling view (`next-modeler`): the pure session
// (`ModelerSession`, which decides everything and is tested in PhotonzCore),
// the layer it writes to, and a short notice when the kernel refuses a step.
// Each step the session hands back lands through `EditorState.modelSolid`, so
// it is one undo, saved, and drawn on the canvas under real light like any
// modelled solid. The first step of a new model makes its layer.

@MainActor
@Observable
final class ModelerController {
    private(set) var session: ModelerSession
    /// The layer being modelled; nil until the first step of a new one.
    private(set) var layerID: UUID?
    private(set) var colorHex: String
    /// A refusal, shown for a moment at the foot of the view.
    private(set) var notice: String?
    /// Bumped whenever the body or what is being drawn changes, so the
    /// scene redraws.
    private(set) var revision = 0

    @ObservationIgnored weak var editor: EditorState?
    /// The 3D view's redraw, run after every change.
    @ObservationIgnored var redraw: (() -> Void)?
    @ObservationIgnored private var noticeClock: Task<Void, Never>?

    init(editor: EditorState, layerID: UUID?, body: ModelerBody, colorHex: String) {
        self.editor = editor
        self.layerID = layerID
        self.colorHex = colorHex
        session = ModelerSession(body: body)
    }

    private func bump() {
        revision &+= 1
        redraw?()
    }

    /// How the view looks at the model, as the document keeps it.
    private(set) var view = ModelerViewSettings()

    /// The document's view settings changed (or were read on opening).
    func viewChanged(_ settings: ModelerViewSettings) {
        view = settings
        change { $0.seesThrough = settings.display.picksThroughFaces }
    }

    /// The layer's materials and pictures, for Textured: what it wears and
    /// shows on each face, as the document has it now.
    var dress: ModelerViewport.Dress {
        guard let editor, let layerID, let document = editor.document, let layer = document.layer(id: layerID),
              let model = layer.model else { return ModelerViewport.Dress() }
        // The pictures the canvas puts on its faces, found as it finds them
        // (`DocumentRenderer.modelImage`): a still picture's pixels on the
        // face it names.
        var pictures: [String: CGImage] = [:]
        for screen in model.screens ?? [] {
            guard let source = document.layer(id: screen.source), case .image(let ref) = source.content,
                  source.model == nil, let picture = editor.store.image(for: ref) else { continue }
            pictures[screen.material] = picture
        }
        return ModelerViewport.Dress(worn: model.worn ?? [], pictures: pictures)
    }

    /// Changes the session, and redraws.
    func change(_ work: (inout ModelerSession) -> Void) {
        work(&session)
        bump()
    }

    /// Changes the session and runs whatever steps it hands back.
    func act(_ work: (inout ModelerSession) -> [ModelerStep]?) {
        let steps = work(&session)
        bump()
        if let steps { apply(steps) }
    }

    func setTool(_ tool: ModelerTool) {
        change { $0.setTool(tool) }
    }

    /// An arrow key or its menu row: holds `axis` as the way the line being
    /// drawn runs, or lets go of it.
    func holdAxis(_ axis: ModelerAxis) {
        guard case .line? = session.draft else { return }
        var held = false
        change { held = $0.lockAxis(axis) }
        if !held { say("That axis is off this face") }
    }

    /// Shift held while a line is drawn holds the way it points.
    @ObservationIgnored private var shiftDown = false

    func shift(_ down: Bool) {
        guard down != shiftDown else { return }
        shiftDown = down
        change { $0.setShift(down) }
    }

    /// Runs `steps` as one undo step on the layer (making it if need be).
    func apply(_ steps: [ModelerStep]) {
        guard let editor else { return }
        do {
            let (id, body) = try editor.modelSolid(layerID, steps: steps, colorHex: colorHex)
            layerID = id
            session.replaceBody(body)
            bump()
        } catch {
            var trial = session.body
            var label = "Can't do that here"
            do {
                try trial.run(steps)
            } catch let failure as ModelerStepFailure {
                if let reason = failure.reason { label = ModelerSession.label(for: reason) }
            } catch {}
            say(label)
        }
    }

    /// The body as the document now has it, after an undo or a redo.
    func syncFromDocument() {
        guard let editor else { return }
        guard let layerID else { return }
        guard let layer = editor.document?.layer(id: layerID), layer.model?.modeled != nil else {
            // Undone past the first step: the layer is gone, so a new one
            // starts with the next step.
            self.layerID = nil
            session.replaceBody(ModelerBody())
            bump()
            return
        }
        if let body = editor.modeledBody(of: layer), body != session.body {
            session.replaceBody(body)
            bump()
        }
    }

    func say(_ words: String) {
        notice = words
        noticeClock?.cancel()
        noticeClock = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2.4))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    // MARK: Keys

    /// A key pressed while the modelling view is up. Every plain key is the
    /// view's (so no picture tool's letter fires under it); a key with
    /// Command goes on to the menus (Undo, Save).
    func keyDown(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        // Control and a digit: View ▸ Display's rows, taken here so they work
        // whatever the menu bar was last drawn with.
        if flags == .control, let ch = event.charactersIgnoringModifiers?.first,
           let mode = ModelerDisplay.allCases.first(where: { $0.keyDigit == ch }) {
            editor?.run(.modelerDisplay, ["mode": .string(mode.rawValue)])
            return true
        }
        guard flags.intersection([.command, .control]).isEmpty else { return false }
        change { $0.copyFace = event.modifierFlags.contains(.option) }
        switch event.keyCode {
        case 53: // Escape: drop what is being drawn, or leave the view
            if session.draft != nil { change { $0.cancel() } } else { editor?.closeModeler() }
            return true
        case 36, 76: // Return, Enter
            act { $0.enter() }
            return true
        case 51, 117: // Delete
            change { $0.deleteTyped() }
            return true
        case 124, 123, 126: // Right, Left, Up: hold the red, green or blue axis
            let axis: ModelerAxis = event.keyCode == 124 ? .red : event.keyCode == 123 ? .green : .blue
            holdAxis(axis)
            return true
        case 125: // Down: let go of a held axis
            change { $0.unlock() }
            return true
        case 49: // Space: Select, unless a size is being typed
            if session.draft != nil, !session.typed.isEmpty {
                change { _ = $0.type(" ") }
            } else {
                setTool(.select)
            }
            return true
        default:
            break
        }
        guard let characters = event.charactersIgnoringModifiers, let ch = characters.first else { return true }
        var took = false
        change { took = $0.type(ch) }
        if took { return true }
        if let tool = ModelerTool.tool(forLetter: ch) {
            setTool(tool)
        }
        return true
    }
}

extension EditorState {

    /// Layer > Model a Solid: the modelling view in place of the canvas, on
    /// the picked modelled solid or a new one.
    func openModeler() {
        guard document != nil, modeler == nil, Experiments.shared.modelerEnabled else { return }
        var layerID: UUID?
        var body = ModelerBody()
        var colour = ModeledSolid.defaultColor
        if let id = selectedLayerID, let layer = document?.layer(id: id), let modeled = layer.model?.modeled,
           let start = modeledBody(of: layer) {
            layerID = id
            body = start
            colour = modeled.colorHex
        }
        modeler = ModelerController(editor: self, layerID: layerID, body: body, colorHex: colour)
        modeler?.viewChanged(modelerView)
    }

    /// How the modelling view looks at the model: kept with the document
    /// (`PhotonzDocument.modelerView`), its defaults when nothing was kept.
    var modelerView: ModelerViewSettings { document?.modelerView ?? ModelerViewSettings() }

    /// View ▸ Display, the header's Display menu, ⌃1 to ⌃4.
    func setModelerDisplay(_ mode: ModelerDisplay) {
        changeModelerView { $0.display = mode }
    }

    /// Changes how the modelling view looks at the model. A way of looking,
    /// not an edit: it is saved with the document but is no undo step, so
    /// Command Z never flips a model from Wireframe back to Shaded
    /// (`History.applyOutsideHistory`).
    func changeModelerView(_ change: (inout ModelerViewSettings) -> Void) {
        var next = modelerView
        change(&next)
        guard next != modelerView else { return }
        applyOutsideHistory { $0.modelerView = next }
        modeler?.viewChanged(next)
    }

    /// Back to the canvas, with what was modelled picked.
    func closeModeler() {
        guard let modeler else { return }
        let made = modeler.layerID
        self.modeler = nil
        if let made, document?.layer(id: made) != nil { selectedLayerID = made }
    }
}
