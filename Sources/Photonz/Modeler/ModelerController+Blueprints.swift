import AppKit
import PhotonzCore
import PhotonzRender

// MARK: - Blueprints, in the modelling view
//
// The document's reference drawings (`ModelerBlueprint`) as the viewports
// use them: dropped on a viewport (or View ▸ Blueprints ▸ Add Blueprint…) a
// picture stands in that viewport's view; Select picks an unlocked one where
// no part of the model is under the pointer, and a drag on the picked one
// slides it in its plane; Set Size (its right-click menu) takes two clicks
// on it and the distance typed between them; Delete takes the picked one
// away. Every change is one undo step through the editor. A locked one
// never takes a click: only its right-click menu still finds it, to unlock.

/// Set Size under way: two points clicked on a blueprint, in its pixels, and
/// the distance typed for them.
struct BlueprintSizing: Equatable {
    var id: UUID
    var first: CGPoint?
    var second: CGPoint?
    /// Where the pointer is on the blueprint, for the line to the second point.
    var hover: CGPoint?
    var typed = ""

    /// The second end of the line drawn: the point clicked, else the pointer.
    var end: CGPoint? { second ?? hover }
}

extension ModelerController {

    /// The words the view says while Set Size waits (chrome copy, short).
    enum BlueprintWords {
        static let clickTwo = "Click two points on it"
        static let typeDistance = "Type the distance"
        static let offIt = "Click on the blueprint"
        static let notADistance = "Type a distance, like 2.45"
        static let dropped = "Drag a corner to size it"
    }

    /// The document's blueprints as the view draws them: the one a drag is
    /// moving where the drag has it.
    var blueprints: [ModelerBlueprint] {
        let kept = editor?.document?.blueprints ?? []
        guard let moving = movingBlueprint else { return kept }
        return kept.map { $0.id == moving.id ? moving : $0 }
    }

    /// The blueprints the viewports may show: none while View ▸ Show ▸
    /// Blueprints is off.
    var shownBlueprints: [ModelerBlueprint] { view.showsBlueprints ? blueprints : [] }

    /// Each viewport's camera, in reading order; nil for one not on screen.
    var paneCameras: [ModelerCamera?] {
        (0..<ModelerViewSettings.paneCount).map { view.visiblePanes.contains($0) ? camera(of: $0) : nil }
    }

    func blueprint(_ id: UUID?) -> ModelerBlueprint? {
        guard let id else { return nil }
        return blueprints.first { $0.id == id }
    }

    /// The blueprint a click along `ray` in `pane` lands on; locked ones too
    /// with `takingLocked`.
    func blueprint(under ray: ModelerRay, pane: Int, takingLocked: Bool = false) -> ModelerBlueprint? {
        let id = ModelerBlueprint.pick(ray, in: shownBlueprints, camera: camera(of: pane), takingLocked: takingLocked)
        return blueprint(id)
    }

    // MARK: Adding

    /// A picture file let go on viewport `pane`, `size` points big: it
    /// stands in that viewport's view, picked.
    @discardableResult
    func dropBlueprint(_ url: URL, pane: Int, size: CGSize) -> Bool {
        guard let editor else { return false }
        let camera = camera(of: pane)
        do {
            let made = try editor.addBlueprint(from: url) { ref, name in
                ModelerBlueprint.placed(ref, name: name, camera: camera, in: size)
            }
            if !view.showsBlueprints { editor.changeModelerView { $0.showsBlueprints = true } }
            pickBlueprint(made.id)
            say(BlueprintWords.dropped)
            return true
        } catch let failure as EditorState.BlueprintFailure {
            say(failure.words)
        } catch {}
        return false
    }

    /// View ▸ Blueprints ▸ Add Blueprint…: a picture chosen in an open
    /// panel goes into the active viewport.
    func chooseBlueprint() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.message = "Choose a drawing to trace over"
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        let pane = activePane
        let size = stage?.size(of: pane) ?? CGSize(width: 1000, height: 800)
        for url in panel.urls { dropBlueprint(url, pane: pane, size: size) }
    }

    // MARK: Picking and moving

    /// Picks the blueprint `id` (nil picks none); the model's picks go.
    func pickBlueprint(_ id: UUID?) {
        guard pickedBlueprint != id else { return }
        pickedBlueprint = id
        if id != nil, !session.picks.isEmpty || session.pickedGuide != nil { change { $0.clearPick() } }
        bump()
    }

    /// Select's click: the model first (it stands in front), then an
    /// unlocked blueprint under the pointer; nothing picks nothing.
    func pickAfterModel(_ ray: ModelerRay, pane: Int) {
        if !session.picks.isEmpty || session.pickedGuide != nil {
            pickBlueprint(nil)
            return
        }
        pickBlueprint(blueprint(under: ray, pane: pane)?.id)
    }

    /// True when a press at `ray` lands on the picked, unlocked blueprint,
    /// which a drag then moves.
    func pressesPickedBlueprint(_ ray: ModelerRay, pane: Int) -> Bool {
        guard let id = pickedBlueprint, let picked = blueprint(id), !picked.locked else { return false }
        return blueprint(under: ray, pane: pane)?.id == id
    }

    /// Whether viewport `pane` draws `b`, flat or standing.
    func isShown(_ b: ModelerBlueprint, pane: Int) -> Bool {
        shownBlueprints.contains { $0.id == b.id } && [.behind, .standing].contains {
            ModelerViewport.blueprintCategories(b, as: $0, cameras: paneCameras) & ModelerViewport.Category.blueprint(pane) != 0
        }
    }

    /// The picked blueprint's corner under the pointer, which a drag sizes it
    /// by.
    func blueprintCorner(at p: CGPoint, pane: Int, size: CGSize) -> Int? {
        guard sizing == nil, let picked = blueprint(pickedBlueprint), !picked.locked, isShown(picked, pane: pane) else { return nil }
        return picked.corner(at: p, camera: camera(of: pane), in: size)
    }

    /// The pointer is at `p` with no button down.
    func hoverBlueprint(at p: CGPoint, pane: Int, size: CGSize) {
        guard pickedBlueprint != nil || litBlueprintCorner != nil else { return }
        let corner = blueprintCorner(at: p, pane: pane, size: size)
        guard corner != litBlueprintCorner else { return }
        litBlueprintCorner = corner
        bump()
    }

    /// The corner of `start`, as it was when it was taken hold of, is drawn
    /// to where `ray` has it.
    func sizeBlueprint(_ start: ModelerBlueprint, corner: Int, to ray: ModelerRay) {
        movingBlueprint = start.sized(corner: corner, to: ray)
        bump()
    }

    func moveBlueprint(from: CGPoint, to: CGPoint, pane: Int, size: CGSize) {
        guard let id = pickedBlueprint, let start = movingBlueprint ?? blueprint(id) else { return }
        movingBlueprint = start.dragged(from: from, to: to, camera: camera(of: pane), in: size)
        bump()
    }

    /// The drag let go: where it left the blueprint lands as one undo step.
    func endBlueprintMove() {
        guard let moved = movingBlueprint else { return }
        movingBlueprint = nil
        editor?.changeBlueprint(moved.id) {
            $0.centre = moved.centre
            $0.metresPerPixel = moved.metresPerPixel
        }
        bump()
    }

    // MARK: Changing one

    func setBlueprintLocked(_ id: UUID, _ locked: Bool) {
        editor?.changeBlueprint(id) { $0.locked = locked }
        if locked, pickedBlueprint == id { pickedBlueprint = nil }
        bump()
    }

    func setBlueprintOpacity(_ id: UUID, _ opacity: Double) {
        editor?.changeBlueprint(id) { $0.setOpacity(opacity) }
        bump()
    }

    func setBlueprintInPerspective(_ id: UUID, _ shown: Bool) {
        editor?.changeBlueprint(id) { $0.inPerspective = shown }
        bump()
    }

    /// A quarter turn about its middle, clockwise or back.
    func turnBlueprint(_ id: UUID, clockwise: Bool) {
        editor?.changeBlueprint(id) { $0.turn(clockwise: clockwise) }
        bump()
    }

    /// Mirrored across, its middle kept.
    func flipBlueprint(_ id: UUID) {
        editor?.changeBlueprint(id) { $0.flipped.toggle() }
        bump()
    }

    /// The panel's Width, typed: its middle stays where it was.
    func setBlueprintWidth(_ id: UUID, _ metres: Double) {
        editor?.changeBlueprint(id) { $0 = $0.withWidth(metres) }
        bump()
    }

    func deleteBlueprint(_ id: UUID) {
        if sizing?.id == id { sizing = nil }
        if pickedBlueprint == id { pickedBlueprint = nil }
        editor?.removeBlueprint(id)
        bump()
    }

    /// The document's blueprints changed under the view (an undo, an agent).
    func blueprintsChanged() {
        let ids = Set((editor?.document?.blueprints ?? []).map(\.id))
        if let id = pickedBlueprint, !ids.contains(id) { pickedBlueprint = nil }
        if let id = sizing?.id, !ids.contains(id) { sizing = nil }
        bump()
    }

    // MARK: Set Size

    /// Set Size on blueprint `id`: two clicks on it, then the distance.
    func startSizing(_ id: UUID) {
        guard let b = blueprint(id), !b.locked else { return }
        sizing = BlueprintSizing(id: id)
        pickedBlueprint = id
        say(BlueprintWords.clickTwo)
        bump()
    }

    /// A press while Set Size waits: the first point, then the second.
    func sizingClick(_ ray: ModelerRay) {
        guard var s = sizing, let b = blueprint(s.id) else { return }
        guard let pixel = b.hit(ray) else {
            say(BlueprintWords.offIt)
            return
        }
        if s.first == nil || s.second != nil {
            s = BlueprintSizing(id: s.id, first: pixel)
        } else {
            s.second = pixel
            say(BlueprintWords.typeDistance)
        }
        sizing = s
        bump()
    }

    func sizingHover(_ ray: ModelerRay) {
        guard var s = sizing, s.second == nil, let b = blueprint(s.id) else { return }
        let hover = b.hit(ray)
        guard hover != s.hover else { return }
        s.hover = hover
        sizing = s
        bump()
    }

    /// Return: the typed distance between the two points sets the size.
    func finishSizing() {
        guard let s = sizing, let a = s.first, let c = s.second, let b = blueprint(s.id) else { return }
        guard let metres = ModelerTyped.values(s.typed, bare: view.units.unit.metres)?.first,
              let sized = b.sized(from: a, to: c, distance: metres) else {
            say(BlueprintWords.notADistance)
            return
        }
        endSizing()
        editor?.changeBlueprint(b.id) { $0 = sized }
    }

    /// Set Size is over: its line and its hint go together.
    func endSizing() {
        sizing = nil
        clearNotice()
        bump()
    }

    /// What the view shows beside Set Size's line: what is typed, else how
    /// far apart the two points are at the blueprint's size now, and the
    /// middle of the line.
    var sizingReadout: (words: String, at: Vec3)? {
        guard let s = sizing, let a = s.first, let c = s.end, let b = blueprint(s.id) else { return nil }
        let p = b.point(atPixel: a), q = b.point(atPixel: c)
        let words = s.typed.isEmpty ? view.units.words((q - p).length) : s.typed
        return (words, p.mixed(with: q, by: 0.5))
    }

    // MARK: Keys

    /// Set Size's typing, Return and Escape; Delete and Escape on a picked
    /// blueprint. True when the key was the blueprint's.
    func blueprintKey(_ event: NSEvent) -> Bool {
        if var s = sizing {
            switch event.keyCode {
            case 53: // Escape
                endSizing()
            case 36, 76: // Return, Enter
                finishSizing()
            case 51, 117: // Delete: what was typed
                if !s.typed.isEmpty {
                    s.typed.removeLast()
                    sizing = s
                    bump()
                }
            default:
                guard s.second != nil, let ch = event.characters?.first,
                      ch.isNumber || " .,/'\"mcinftk".contains(ch) else { return true }
                s.typed.append(ch)
                sizing = s
                bump()
            }
            return true
        }
        guard let id = pickedBlueprint, session.draft == nil, session.typed.isEmpty else { return false }
        switch event.keyCode {
        case 51, 117: // Delete
            deleteBlueprint(id)
            return true
        case 53: // Escape: let go of it before leaving the view
            pickBlueprint(nil)
            return true
        default:
            return false
        }
    }
}
