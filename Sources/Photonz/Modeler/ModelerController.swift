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
final class ModelerController: Identifiable {
    /// One sitting's own: New 3D Layer in the 3D view swaps one for another.
    let id = UUID()
    private(set) var session: ModelerSession
    /// The layer being modelled; nil until the first step of a new one.
    private(set) var layerID: UUID?
    private(set) var colorHex: String
    /// A refusal, shown for a moment at the foot of the view.
    private(set) var notice: String?
    /// Bumped whenever the body or what is being drawn changes, so the
    /// scene redraws.
    private(set) var revision = 0
    /// The blueprint Select picked: what Delete, the panel and a drag act
    /// on (`ModelerController+Blueprints.swift`).
    var pickedBlueprint: UUID?
    /// The picked blueprint while a drag moves it, drawn from here until
    /// the drag lets go and lands as one undo step.
    var movingBlueprint: ModelerBlueprint?
    /// Its corner in hand, or under the pointer.
    var litBlueprintCorner: Int?
    /// Set Size under way: the points clicked on the blueprint and what is
    /// typed for the distance between them.
    var sizing: BlueprintSizing?

    @ObservationIgnored weak var editor: EditorState?
    /// The 3D views' redraw, run after every change (`ModelerStage`).
    @ObservationIgnored var redraw: (() -> Void)?
    @ObservationIgnored private var noticeClock: Task<Void, Never>?
    @ObservationIgnored private var noticeHeld = false
    /// Position Pattern is on: a drag on a face moves its pattern
    /// (`ModelerController+PatternPlace.swift`).
    var positioningPattern = false
    /// The Position Pattern drag under way, if any.
    @ObservationIgnored var patternDrag: PatternPlaceDrag?
    /// The clay as a guide's card last saw it (`ModelerController+Guide.swift`).
    @ObservationIgnored var guideOutline: GuideOutline?
    /// The scene the viewports share, made by the first of them.
    @ObservationIgnored private(set) var stage: ModelerStage?

    // MARK: Parts (`ModelerController+Parts.swift`)

    /// The part being worked on alone (double click to enter, Esc to
    /// leave); nil is the model's loose body.
    var openPart: UUID?
    /// The parts and groups picked whole, at the top level or in Layers.
    var pickedParts: [UUID] = []
    /// How tall the model's part rows stand in Layers (`ModelPartRows`), so
    /// the Layers area counts them when it sizes itself and its grab bar.
    var partRowsHeight: CGFloat = 0
    /// What is drawn round the body being worked on: every other shown part
    /// (and, inside a part, the loose body), dimmed inside a part.
    @ObservationIgnored var surroundingsCache: (key: SurroundingsKey, assembly: ModelerAssembly)?
    /// What the view draws round the worked body, plants apart
    /// (`ModelerController+Parts.swift`, `drawnSurroundings`).
    @ObservationIgnored var drawnSurroundingsCache: (key: SurroundingsKey, drawn: DrawnSurroundings)?
    /// Parts picked whole and being carried by Move, Rotate or Scale: drawn
    /// with the worked body while the move is under way, landed through the
    /// parts tree (`ModelerController+Parts.swift`).
    var carrying: PartCarry?
    /// The parts Move last copied with Option, so x5 or /5 typed after it
    /// makes more of them.
    @ObservationIgnored var lastPartCopy: PartCarry?
    /// Set Hinge under way on a part or group: the next two clicks in the
    /// viewport on its edges hinge it (`ModelerController+Hinge.swift`).
    var hingeSetting: ModelerHingeSetting?
    /// The Sculpt tool's balls and brushes (`ModelerSculpting.swift`).
    @ObservationIgnored private(set) lazy var sculpting = ModelerSculpting(controller: self)

    /// What to start with was passed over: a tool was taken up instead
    /// (`ModelerController+Start.swift`).
    var startsPassed = false
    /// Shape was picked: its shapes are shown.
    var choosingShape = false

    /// A part put in before anything was drawn began the model: this view
    /// works on it from here.
    func startedWith(_ layer: UUID) {
        if layerID == nil { layerID = layer }
        syncFromDocument()
    }

    init(editor: EditorState, layerID: UUID?, body: ModelerBody, guides: [ModelerGuide] = [], colorHex: String,
         settings: ModelerViewSettings) {
        self.editor = editor
        self.layerID = layerID
        self.colorHex = colorHex
        var opened = ModelerSession(body: body, guides: guides)
        opened.worksTypedAhead = true
        session = opened
        keptGuides = opened.guides
        view = settings
        activePane = settings.active
        // Each viewport opens where it last saw this model, or at its own
        // view framing it (`ModelerViewSettings.startCamera`).
        let bounds = body.bounds()
        let left = layerID.flatMap { editor.document?.layer(id: $0)?.model?.seenThrough?.camera }
        cameras = (0..<ModelerViewSettings.paneCount).map { pane in
            layerID.flatMap { settings.camera(for: $0, pane: pane) }
                ?? (pane == settings.leavingPane ? left : nil) ?? settings.startCamera(pane: pane, bounds: bounds)
        }
        session.camera = cameras[activePane]
        noteSculpts()
        refreshTitles()
        refreshPickFacts()
    }

    /// The model has a sculpt somewhere, so there is clay to choose.
    private(set) var hasSculpt = false

    private func noteSculpts() {
        let has = !(session.body.sculpts ?? [:]).isEmpty || !(surroundings?.body.sculpts ?? [:]).isEmpty
        if has != hasSculpt { hasSculpt = has }
    }

    /// The scene the viewports share; the first viewport makes it.
    func sharedStage() -> ModelerStage {
        if let stage { return stage }
        let made = ModelerStage(controller: self)
        stage = made
        SculptClays.shared.follow(made)
        redraw = { [weak made] in made?.redraw() }
        return made
    }

    /// The guides as the document has them: when the session's differ, the
    /// tape measure laid one or Delete took one, and the document is told.
    @ObservationIgnored private var keptGuides: [ModelerGuide] = []
    /// Steps a new model took before it had anything to draw (a lone line
    /// drawn first, to sweep from later): held in the view until a step
    /// leaves faces to draw, then landed with it as the model's first undo.
    private var heldSteps: [ModelerStep] = []
    var holdsSteps: Bool { !heldSteps.isEmpty }
    /// The held steps as they were before each change to them, and those
    /// taken back: ⌘Z and ⇧⌘Z while nothing is in the document yet.
    private var heldUndo: [[ModelerStep]] = []
    private var heldRedo: [[ModelerStep]] = []

    func bump() {
        // A carry that ended without landing (Esc, another tool) puts the
        // loose body back.
        if carrying != nil, session.draft == nil {
            landCarry(nil)
            return
        }
        if session.guides != keptGuides { keepGuides() }
        // Begun: emptied again, it asks again.
        if (startsPassed || choosingShape), !isBlankModel { (startsPassed, choosingShape) = (false, false) }
        syncSurroundings()
        sculpting.follow()
        noteSculpts()
        revision &+= 1
        refreshTitles()
        refreshPickFacts()
        let picks = session.picked != nil || session.skinPick != nil
        if picks != hasPick { hasPick = picks }
        if session.pickMode != pickMode { pickMode = session.pickMode }
        redraw?()
        workTypedAhead()
    }

    /// A typed size is being worked out off the main thread
    /// (`ModelerController+Typed.swift`), and what it made, cut and ready to
    /// draw, for the redraw that shows it.
    @ObservationIgnored var isWorkingTyped = false
    @ObservationIgnored var cutAhead: (body: ModelerBody, shape: ModelerViewport.Shape)?

    /// When a brush, a camera or the pointer over a sculpt last did anything:
    /// slow work nobody sees waits for a rest (`EditorState.landStroke`).
    @ObservationIgnored var lastWorked = ContinuousClock.now

    // MARK: Moving around (`ModelerNavigation.swift`)

    /// The view cubes on screen, painted into the scene as a camera moves
    /// (`ModelerStage.drawOver`).
    @ObservationIgnored var cubes: [WeakCube] = []

    struct WeakCube {
        weak var view: ModelerViewCubeNSView?
    }

    /// Whether the person has been shown how to move around, kept with the
    /// app's settings (it is about them, not the model).
    private(set) var navigation: ModelerNavigationHint = ModelerController.savedNavigation()
    /// Help ▸ Modelling Controls asked for the card, with every key.
    private(set) var showsAllControls = false

    static let navigationKey = "modeler.navigationHint"

    private static func savedNavigation() -> ModelerNavigationHint {
        guard let data = UserDefaults.standard.data(forKey: navigationKey),
              let hint = try? JSONDecoder().decode(ModelerNavigationHint.self, from: data) else {
            return ModelerNavigationHint()
        }
        return hint
    }

    private func keepNavigation(_ next: ModelerNavigationHint) {
        guard next != navigation else { return }
        navigation = next
        if let data = try? JSONEncoder().encode(next) { UserDefaults.standard.set(data, forKey: Self.navigationKey) }
    }

    /// The card naming orbit, pan and zoom is up.
    var showsNavigationCard: Bool { showsAllControls || navigation.showsCard }

    /// A person orbited, panned or zoomed, with `pointer` when it is known:
    /// the first-time card goes, and the tool bar's reminder forgets it.
    func moved(_ move: ModelerMove, with pointer: ModelerPointerKind? = nil) {
        if move != .orbit { turnedFrom[activePane] = nil }
        var next = navigation
        next.moved(move, with: pointer)
        keepNavigation(next)
    }

    /// The card's close button, or Escape on it.
    func closeNavigationCard() {
        showsAllControls = false
        var next = navigation
        next.dismissed = true
        keepNavigation(next)
    }

    /// Help ▸ Modelling Controls: the card with every key, until closed.
    func showAllControls() {
        showsAllControls = true
    }

    /// The card's Trackpad or Mouse.
    func setNavigationPointer(_ pointer: ModelerPointerKind) {
        var next = navigation
        next.pointer = pointer
        keepNavigation(next)
    }

    /// A click on the view cube: a face's standard view, or the view from
    /// between a corner's or an edge's faces.
    func showCube(_ spot: ModelerViewCube.Spot, pane: Int) {
        activate(pane)
        if let standard = spot.standardView {
            show(standard)
        } else {
            let square = session.camera.kept(over: turnedFrom[activePane])
            fly(to: ModelerViewCube.camera(for: spot, from: session.camera))
            turnedFrom[activePane] = square
        }
    }

    /// Option double click, or a double click with the middle button: the
    /// view slides to look at `point`.
    func centre(on point: Vec3) {
        fly(to: session.camera.centred(on: point))
    }

    /// The corners each viewport sees, kept until the body, its camera, its
    /// size or how it is drawn changes (`ModelerPicker.visiblePoints`).
    @ObservationIgnored private var cornersSeen: [Int: (body: ModelerBody, camera: ModelerCamera, size: CGSize, through: Bool,
                                                         corners: [(pick: ModelerPick, at: CGPoint)])] = [:]

    func visibleCorners(pane: Int, size: CGSize) -> [(pick: ModelerPick, at: CGPoint)] {
        let camera = camera(of: pane)
        let through = view.panes.indices.contains(pane) && view.panes[pane].display.picksThroughFaces
        if let kept = cornersSeen[pane], kept.camera == camera, kept.size == size, kept.through == through,
           kept.body == session.body {
            return kept.corners
        }
        let corners = session.picker.visiblePoints(camera: camera, in: size, throughFaces: through)
        cornersSeen[pane] = (session.body, camera, size, through, corners)
        return corners
    }

    /// Every cage point and whether the smooth surface hides it, kept per
    /// viewport until the cages or the eye change: a dragged pick does not
    /// ask all of a big cage's again each frame.
    func cagePoints(pane: Int) -> [ModelerCagePoint] {
        let eye = camera(of: pane).eye
        if let kept = cagePointsSeen[pane], kept.eye == eye, kept.cages == session.body.cages { return kept.points }
        let points = session.cagePicker.points(seenFrom: eye)
        cagePointsSeen[pane] = (session.body.cages, eye, points)
        return points
    }

    /// The dots drawn on those points, kept as long: thousands on a big cage.
    func cageDots(pane: Int) -> [ModelerMark] {
        let points = cagePoints(pane: pane), picked = session.cagePick
        if let kept = cageDotsMade[pane], kept.picked == picked, kept.points == points { return kept.dots }
        let dots = ModelerMark.dots(points, picked: picked)
        cageDotsMade[pane] = (points, picked, dots)
        return dots
    }

    @ObservationIgnored private var cageDotsMade: [Int: (points: [ModelerCagePoint], picked: ModelerCagePick?, dots: [ModelerMark])] = [:]
    @ObservationIgnored private var cagePointsSeen: [Int: (cages: [Int: ModelerCage]?, eye: Vec3,
                                                           points: [ModelerCagePoint])] = [:]

    /// Picked edges cut into pieces in front of and behind the faces, kept
    /// per viewport until the body, the pick or the camera changes, so a
    /// pointer moving over the view does not cut them again.
    @ObservationIgnored private var piecesCut: [Int: (key: PiecesKey, runs: [[Vec3]: [([Vec3], Bool)]])] = [:]

    struct PiecesKey: Equatable {
        var body: ModelerBody
        var picks: [ModelerPick]
        var camera: ModelerCamera
        var through: Bool
    }

    func pieces(of run: [Vec3], pane: Int, hidden: (Vec3) -> Bool) -> [([Vec3], Bool)] {
        let through = view.panes.indices.contains(pane) && view.panes[pane].display.picksThroughFaces
        let key = PiecesKey(body: session.body, picks: session.picks, camera: camera(of: pane), through: through)
        if piecesCut[pane]?.key != key { piecesCut[pane] = (key, [:]) }
        if let kept = piecesCut[pane]?.runs[run] { return kept }
        let cut = ModelerMark.pieces(run, hidden: hidden)
        piecesCut[pane]?.runs[run] = cut
        return cut
    }

    /// What Select picks, for the headers: changed only when it changes.
    private(set) var pickMode: ModelerPickKind?

    /// What each header wears, changed only when it reads differently, so
    /// an orbit does not draw the headers again.
    func refreshTitles() {
        let titles = (0..<ModelerViewSettings.paneCount).map { view.title(of: camera(of: $0), for: layerID, picture: pictureCamera) }
        if titles != viewTitles { viewTitles = titles }
        let flat = (0..<ModelerViewSettings.paneCount).map { camera(of: $0).parallel }
        if flat != parallels { parallels = flat }
        if session.camera.fieldOfView != fieldOfView { fieldOfView = session.camera.fieldOfView }
    }

    // MARK: What the panel says about the pick

    /// The picked face, edge or the whole model, by name and size
    /// (`ModelerPickInspector`). Changed only when the body or the pick
    /// changes, so an orbit does not draw the panel again.
    private(set) var pickFacts: ModelerPickFacts.Facts = .model(.init(faces: 0, width: 0, depth: 0, height: 0))
    @ObservationIgnored private var factsOf: (body: ModelerBody, picks: [ModelerPick], parts: [ModelerPick: Set<ModelerSoftPart>], mode: ModelerPickKind?)?

    /// The same for picked curves and surfaces; nil with none picked.
    private(set) var skinFacts: ModelerSkinFacts?
    @ObservationIgnored private var skinFactsOf: (body: ModelerBody, pick: ModelerSkinPick?)?

    /// The gap, roll, depth and thickness of what is in hand; nil with
    /// nothing in hand that can have them.
    private(set) var finishFacts: ModelerFinishFacts?
    @ObservationIgnored private var finishFactsOf: (body: ModelerBody, pick: ModelerSkinPick?, cage: Int?, picks: Bool)?

    /// The parts picked whole, with what a typed number can change of them
    /// (`ModelerController+Pick`); nil with none picked.
    private(set) var partFacts: ModelerPartFacts?
    /// The whole model's size and count of parts, when it has parts.
    private(set) var wholeFacts: ModelerWholeFacts?
    @ObservationIgnored private var partFactsOf: (modeled: ModeledSolid?, picked: [UUID], open: UUID?)?

    /// The smooth body the panel is about, picked or alone in the model.
    private(set) var smoothFacts: ModelerSmoothFacts?
    @ObservationIgnored private var smoothFactsOf: (body: ModelerBody, pick: ModelerCagePick?, bare: Bool)?

    /// The sizes of the pick, and the places of a picked point, that a typed
    /// number can change; the panel draws the rest as plain text.
    private(set) var sizable: Set<ModelerPickFacts.Dimension> = []
    private(set) var pointSettable: Set<ModelerBoxValue> = []

    private func refreshPartFacts() {
        let modeled = layerID.flatMap { editor?.document?.layer(id: $0)?.model?.modeled }
        if let of = partFactsOf, of.picked == pickedParts, of.open == openPart, of.modeled == modeled { return }
        partFactsOf = (modeled, pickedParts, openPart)
        let parts = readPartFacts(), whole = pickedParts.isEmpty ? readWholeModel() : wholeFacts
        if parts != partFacts { partFacts = parts }
        if whole != wholeFacts { wholeFacts = whole }
    }

    private func refreshSmoothFacts() {
        let bare = session.picks.isEmpty && session.skinPick == nil
        if let of = smoothFactsOf, of.pick == session.cagePick, of.bare == bare, of.body == session.body { return }
        smoothFactsOf = (session.body, session.cagePick, bare)
        let facts = session.smoothFacts
        if facts != smoothFacts { smoothFacts = facts }
    }

    private func refreshPickFacts() {
        refreshPartFacts()
        refreshSmoothFacts()
        let hand = (session.body, session.skinPick, session.cagePick?.cage, session.picks.isEmpty)
        if finishFactsOf.map({ $0.pick != hand.1 || $0.cage != hand.2 || $0.picks != hand.3 || $0.body != hand.0 }) ?? true {
            finishFactsOf = (hand.0, hand.1, hand.2, hand.3)
            let facts = session.finishFacts
            if facts != finishFacts { finishFacts = facts }
        }
        if skinFactsOf.map({ $0.pick != session.skinPick || (session.skinPick != nil && $0.body != session.body) }) ?? true {
            skinFactsOf = (session.body, session.skinPick)
            let facts = session.skinFacts
            if facts != skinFacts { skinFacts = facts }
        }
        if let factsOf, factsOf.picks == session.picks, factsOf.parts == session.pickedParts, factsOf.mode == session.pickMode, factsOf.body == session.body { return }
        factsOf = (session.body, session.picks, session.pickedParts, session.pickMode)
        let facts = session.pickFacts
        if facts != pickFacts { pickFacts = facts }
        // A line of a round is read, never sized as the edge it replaced.
        let one = session.picks.count < 2 && session.pickedParts.isEmpty
        let sizes = one ? ModelerPickFacts.sizable(session.picked, in: session.body) : []
        if sizes != sizable { sizable = sizes }
        var places: Set<ModelerBoxValue> = []
        if one, let pick = session.picked, let p = session.picker.place(of: pick) {
            places = Set(ModelerBoxValue.places.filter {
                ModelerPickFacts.pointSteps($0, to: $0.read((p, p)) + 0.05, of: pick, in: session.body) != nil
            })
        }
        if places != pointSettable { pointSettable = places }
    }

    /// A size typed into the panel: the push-pulls that make it so, run as
    /// one undo step (the steps an agent's model_solid takes), or a short
    /// notice when no push reaches it.
    func setSize(_ dimension: ModelerPickFacts.Dimension, to metres: Double) {
        guard let steps = ModelerPickFacts.steps(setting: dimension, to: metres, of: session.picked, in: session.body)
        else {
            say("Can't size that here")
            return
        }
        apply(steps)
    }

    // MARK: Viewports

    /// The viewport View's rows and keys act on: the session's camera is its.
    private(set) var activePane: Int
    /// The other viewports' cameras; the active one's is the session's.
    @ObservationIgnored private var cameras: [ModelerCamera]
    /// The viewport the pointer is over: where the size being drawn and the
    /// snap hint are shown.
    private(set) var pointerPane: Int?
    /// The box Select is being dragged out as in one viewport, in its view
    /// points, until the button comes up (`ModelerMark.box`).
    private(set) var pickBox: (pane: Int, from: CGPoint, to: CGPoint)?
    /// The pick as the box began: the box changes it, live, from there.
    private var pickBoxBase: (picks: [ModelerPick], parts: [ModelerPick: Set<ModelerSoftPart>]) = ([], [:])

    /// Select's drag from empty space in viewport `pane` (a view `size`
    /// big) has reached `to`: the pick follows the box as it grows and
    /// shrinks (`ModelerSession.pickBox`).
    func dragPickBox(pane: Int, from: CGPoint, to: CGPoint, size: CGSize, _ change: ModelerPickChange) {
        if pickBox == nil {
            pickBoxBase = (session.picks, session.pickedParts)
            pickedBlueprint = nil
        }
        pickBox = (pane, from, to)
        let camera = camera(of: pane)
        let base = pickBoxBase
        self.change { $0.pickBox(from: from, to: to, camera: camera, size: size, change, over: base.picks, parts: base.parts) }
    }

    /// The button came up: the pick the box made stays, the box goes.
    func endPickBox() {
        pickBox = nil
        pickBoxBase = ([], [:])
        stage?.drawOver()
    }

    /// Where viewport `pane` looks from.
    func camera(of pane: Int) -> ModelerCamera {
        pane == activePane ? session.camera : cameras.indices.contains(pane) ? cameras[pane] : session.camera
    }

    /// A press, a scroll or a header's control in `pane` makes it the one
    /// View's rows act on (outlined in four-up).
    func activate(_ pane: Int) {
        guard pane != activePane, (0..<ModelerViewSettings.paneCount).contains(pane) else { return }
        editor?.changeModelerView { $0.activate(pane) }
    }

    func pointer(in pane: Int?) {
        guard pane != pointerPane else { return }
        pointerPane = pane
        stage?.drawOver()
    }

    /// The document's active viewport changed: the session takes its camera,
    /// and the one it leaves is kept with the document.
    private func switchActive(to pane: Int) {
        guard pane != activePane, cameras.indices.contains(pane) else { return }
        flight?.cancel()
        flight = nil
        keepCamera()
        cameras[activePane] = session.camera
        activePane = pane
        session.camera = cameras[pane]
    }

    // MARK: Where the view looks from

    /// What each header's View pull-down wears: the standard view, a saved
    /// view, or Custom (`ModelerViewSettings.title`), in reading order.
    private(set) var viewTitles: [String] = Array(repeating: ModelerStandardView.iso.title, count: ModelerViewSettings.paneCount)
    /// Which viewports are parallel, in reading order.
    private(set) var parallels: [Bool] = Array(repeating: false, count: ModelerViewSettings.paneCount)
    /// The camera the model is left at: the perspective viewport's of four.
    var leavingCamera: ModelerCamera {
        let all = (0..<ModelerViewSettings.paneCount).map { camera(of: $0) }
        return editor?.modelerView.leavingCamera(all) ?? session.camera
    }

    /// The active viewport's.
    var viewTitle: String { viewTitles[activePane] }
    var isParallel: Bool { parallels[activePane] }
    private(set) var fieldOfView = ModelerCamera.start.fieldOfView
    /// Something is picked for Frame Selection.
    private(set) var hasPick = false
    /// Save View… is asking for a name.
    var isNamingView = false

    @ObservationIgnored private var flight: Task<Void, Never>?
    /// The flat view the drag under way turned out of.
    @ObservationIgnored private var leftFlat: ModelerStandardView?
    /// Each viewport's flat view, as it was when it was turned out of or left
    /// for Iso, while nothing but turning has happened since.
    @ObservationIgnored private var turnedFrom: [Int: ModelerCamera] = [:]
    @ObservationIgnored private var keeping: Task<Void, Never>?

    /// Moves the camera to `camera` with a short eased move, then keeps it
    /// with the document. With Reduce Motion on it is there at once.
    func fly(to camera: ModelerCamera) {
        flight?.cancel()
        turnedFrom[activePane] = nil
        let from = session.camera
        if from.isAt(camera) || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            moveCamera { $0 = camera }
            keepCamera()
            return
        }
        flight = Task { @MainActor [weak self] in
            let clock = ContinuousClock()
            let start = clock.now
            let length = Duration.seconds(ModelerCamera.moveSeconds)
            while !Task.isCancelled {
                let t = min((clock.now - start) / length, 1)
                self?.moveCamera { $0 = ModelerCamera.blend(from, camera, ModelerCamera.ease(t)) }
                if t >= 1 { break }
                try? await Task.sleep(for: .milliseconds(8))
            }
            guard !Task.isCancelled else { return }
            self?.flight = nil
            self?.keepCamera()
        }
    }

    /// A person orbited, panned or zoomed: a move under way stops where it
    /// is, and the camera is kept once they pause.
    func cameraMovedByHand() {
        flight?.cancel()
        flight = nil
        keeping?.cancel()
        keeping = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.keepCamera()
        }
    }

    /// Writes the camera into the document, so the model opens where it was
    /// last looked at. Not an undo step (`changeModelerView`).
    func keepCamera() {
        keeping?.cancel()
        cameraRests &+= 1
        guard let editor, let layerID else { return }
        let camera = session.camera, pane = activePane
        guard editor.modelerView.camera(for: layerID, pane: pane) != camera else { return }
        editor.changeModelerView { $0.setCamera(camera, for: layerID, pane: pane) }
    }

    /// View ▸ Standard Views and the header's View pull-down. Iso also
    /// resets the view: perspective, the lens it opened with, the whole
    /// model framed.
    func show(_ standard: ModelerStandardView) {
        if standard == .iso {
            var camera = session.camera.looking(from: .iso)
            camera.fieldOfView = ModelerCamera.start.fieldOfView
            // Front, a look from the corner and Front again is the Front that
            // was left, not one at the corner's size.
            let square = session.camera.kept(over: turnedFrom[activePane])
            fly(to: framedAll(camera))
            turnedFrom[activePane] = square
        } else {
            let there = session.camera.looking(from: standard, turnedFrom: turnedFrom[activePane])
            fly(to: there)
            // Asked for twice, the second time on the way there, it is still
            // the view that was left and not wherever the first had got to.
            turnedFrom[activePane] = there
        }
    }

    /// A view saved by name; false when there is none.
    @discardableResult
    func showSaved(named name: String) -> Bool {
        guard let layerID, let saved = view.savedView(named: name, for: layerID, picture: pictureCamera) else { return false }
        fly(to: saved.camera)
        return true
    }

    var savedViews: [ModelerSavedView] { layerID.map { view.savedViews(for: $0, picture: pictureCamera) } ?? [] }

    /// Where the picture of this model is taken from while it is a place in
    /// the sun and sky; nil otherwise.
    var pictureCamera: ModelerCamera? {
        guard let layerID, let document = editor?.document, document.hasDaylight else { return nil }
        return document.layer(id: layerID)?.model?.placeCamera
    }

    /// Saves where the view looks from as `name`, for this model.
    func saveView(named name: String) {
        guard let editor, let layerID else { return }
        let camera = session.camera
        editor.changeModelerView { $0.saveView(name, camera: camera, for: layerID) }
    }

    /// The name Save View… offers: View 1, View 2, … the first not taken.
    var suggestedViewName: String {
        let taken = Set(savedViews.map { $0.name.lowercased() })
        var n = 1
        while taken.contains("view \(n)") { n += 1 }
        return "View \(n)"
    }

    /// Perspective or parallel, sized alike so the switch does not jump.
    func setParallel(_ parallel: Bool) {
        flight?.cancel()
        change { $0.camera.parallel = parallel }
        keepCamera()
    }

    func setFieldOfView(_ degrees: Double) {
        change { $0.camera.setFieldOfView(degrees) }
        cameraMovedByHand()
    }

    /// The worked body and the parts drawn round it, which count too: a
    /// model built all of parts has an empty loose body.
    var wholeBody: ModelerBody { surroundings.map { session.body.placing($0.body) } ?? session.body }

    /// The camera, looking from where it does, moved to see the whole model.
    private func framedAll(_ camera: ModelerCamera) -> ModelerCamera {
        if let (lo, hi) = wholeBody.framingBounds() { return camera.framing(lo, hi) }
        var empty = camera
        empty.target = ModelerCamera.start.target
        empty.distance = ModelerCamera.start.distance
        return empty
    }

    /// Frame All: the whole model, from where the view already looks.
    func frameAll() {
        fly(to: framedAll(session.camera))
    }

    /// Frame Selection: what is picked, from where the view already looks.
    func frameSelection() {
        if session.picks.isEmpty, !pickedParts.isEmpty, let round = surroundings {
            // Parts picked whole: their faces in what is drawn round the body.
            let points = ModelerPicking.points(of: pickedPartFaces.map { .face($0) }, in: round.body)
            guard var lo = points.first else { return }
            var hi = lo
            for p in points {
                lo = Vec3(min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z))
                hi = Vec3(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z))
            }
            fly(to: session.camera.framing(lo, hi))
            return
        }
        guard let (lo, hi) = session.pickedBounds() else { return }
        fly(to: session.camera.framing(lo, hi))
    }

    /// Zoom In and Zoom Out while modelling: toward the middle of the view.
    func zoom(in closer: Bool) {
        flight?.cancel()
        turnedFrom[activePane] = nil
        moveCamera { $0.zoom(by: closer ? 0.8 : 1.25, toward: nil, in: .zero) }
        cameraMovedByHand()
    }

    /// How the view looks at the model, as the document keeps it.
    private(set) var view: ModelerViewSettings

    /// The document's view settings changed (or were read on opening).
    func viewChanged(_ settings: ModelerViewSettings) {
        view = settings
        switchActive(to: settings.active)
        change {
            $0.seesThrough = settings.display.picksThroughFaces
            $0.showsGuides = settings.showsGuides
            $0.units = settings.units
        }
    }

    /// The layer's materials and pictures, for Textured: what it wears and
    /// shows on each face, and the scene's light, as the document has it now.
    var dress: ModelerViewport.Dress {
        guard let editor, let layerID, let document = editor.document, let layer = document.layer(id: layerID),
              let model = layer.model else { return ModelerViewport.Dress(light: editor?.document?.light) }
        // The pictures the canvas puts on its faces, found as it finds them
        // (`DocumentRenderer.modelImage`): a still picture's pixels on the
        // face it names.
        var pictures: [String: CGImage] = [:]
        for screen in model.screens ?? [] {
            guard let source = document.layer(id: screen.source), case .image(let ref) = source.content,
                  source.model == nil, let picture = editor.store.image(for: ref) else { continue }
            pictures[screen.material] = picture
        }
        return ModelerViewport.Dress(worn: model.worn ?? [], pictures: pictures, light: document.light)
    }

    /// Bumped on every move of a camera, and read only by Display ▸ Rendered,
    /// which asks for a new picture then. **Nothing drawn over the model reads
    /// it**: SwiftUI reaches the screen on its own clock, frames away from the
    /// model's, so what is drawn over the model is part of the scene
    /// (`ModelerStageOver.swift`; `ModelerOverlayGlueTests` holds this).
    private(set) var cameraRevision = 0
    /// Bumped when a moved camera comes to rest (`keepCamera`): what only
    /// needs the camera where it settles reads this, not `cameraRevision`.
    private(set) var cameraRests = 0

    /// A move of the active viewport's camera and nothing else (an orbit, a
    /// pan, a zoom, a step of a fly-to): the camera moves and SceneKit draws
    /// it at the next refresh. The session changes under the observation
    /// that every view of it watches, through its own storage, so no view
    /// that reads the session is drawn again for a move of the camera
    /// (`orbiting-a-model-is-a-true-120-fps-on-a-promotio`: each orbit move
    /// cost 0.1 ms and the SwiftUI pass it set off most of a frame).
    func moveCamera(_ work: (inout ModelerCamera) -> Void) {
        var camera = _session.camera
        work(&camera)
        guard camera != _session.camera else { return }
        if flight == nil, let left = _session.camera.standardView, camera.standardView == nil {
            turnedFrom[activePane] = _session.camera.kept(over: turnedFrom[activePane])
            leftFlat = left
        }
        _session.camera = camera
        cameraMoved()
    }

    /// A drag that turned the view ends. Begun off the clay by a hair it took
    /// the picture behind away without a word: how to get back is said now,
    /// not as it starts, when nobody is reading.
    func turnEnded() {
        defer { leftFlat = nil }
        guard let left = leftFlat, session.tool == .sculpt, session.camera.standardView == nil,
              shownBlueprints.contains(where: { $0.view == left && !$0.inPerspective }) else { return }
        say(left.wayBack, for: Self.newsStays)
    }

    /// What follows a camera move: the headers when what they say changed,
    /// and the 3D views with everything drawn over them.
    private func cameraMoved() {
        cameraRevision &+= 1
        refreshTitles()
        if let stage { stage.cameraMoved() } else { redraw?() }
        sculpting.viewMoved()
    }

    /// Changes the session, and redraws.
    func change(_ work: (inout ModelerSession) -> Void) {
        let asked = !session.askedPieces.isEmpty
        work(&session)
        // What Make Sharp asked for is picked, or let go: so are its words.
        if asked, session.askedPieces.isEmpty { dropWords() }
        bump()
    }

    /// Changes the session without a redraw (the caller redraws).
    func quietly(_ work: (inout ModelerSession) -> Void) {
        work(&session)
    }

    /// Changes the session and runs whatever steps it hands back.
    /// Letting go of the pointer ends the press that began it, so `letsGo`
    /// leaves up what that press said ("Blended 2 shapes").
    func act(letsGo: Bool = false, _ work: (inout ModelerSession) -> [ModelerStep]?) {
        if !letsGo { dropWords() }
        let asked = session.ask
        let steps = work(&session)
        // Landed: what to type is done with.
        if let asked, session.ask == nil, steps != nil { say(asked.kind.title) }
        if carrying != nil, session.draft == nil {
            landCarry(steps)
            return
        }
        bump()
        if let steps, !landPartArray(steps) { apply(steps) }
    }

    /// Model > Draw > Divide with a count: the picked edge divided at once.
    func dividePicked(into n: Int) {
        act { session in session.dividePickedStep(into: n).map { [$0] } }
    }

    /// The right-click menu's Divide: the count follows the pointer along
    /// the edge, a typed count and Return lands it.
    func startDivide(edge: Int) {
        change { _ = $0.startDivide(edge: edge) }
    }

    func setTool(_ tool: ModelerTool) {
        if positioningPattern, tool != .select { setPositioningPattern(false) }
        let was = session.tool
        if isBlankModel, !tool.movesTheView { (startsPassed, choosingShape) = (true, false) }
        if was == .sculpt, tool != .sculpt { sculpting.ended() }
        dropWords()
        change { $0.setTool(tool) }
        if was != .sculpt, tool == .sculpt { sculpting.began() }
    }

    /// Keys 1, 2, 3, the viewport header and Model ▸ Pick:
    /// Select in hand, picking only `mode` (nil: an edge, else a face).
    func setPickMode(_ mode: ModelerPickKind?) {
        if session.tool == .sculpt { setTool(.select) }
        change {
            if $0.tool != .select { $0.setTool(.select) }
            $0.setPickMode(mode)
        }
    }

    /// A key's mode, or none again when it is the mode already held
    /// (Blender's keys pick one; a second press goes back to picking both
    /// edges and faces, SketchUp's way).
    func togglePickMode(_ mode: ModelerPickKind) {
        setPickMode(session.pickMode == mode && session.tool == .select ? nil : mode)
    }

    /// An arrow key or its menu row: holds `axis` as the way the line being
    /// drawn runs, or lets go of it.
    func holdAxis(_ axis: ModelerAxis) {
        guard session.holdsAnAxis else { return }
        var held = false
        let stands = ModelerSession.standsAcross.contains(session.tool)
        let penWasAcross = stands && session.draft == nil ? session.penStandsAcross : nil
        change { held = $0.lockAxis(axis) }
        if !held { say("That axis is off this face") }
        // The Pen, Rectangle or Circle stood upright before its first point
        // says so: nothing on screen shows the plane until the first click.
        if held, stands, session.draft == nil {
            if let axis = session.penStandsAcross {
                say("\(session.tool.title) stands across \(axis.title)")
            } else if penWasAcross != nil {
                say("\(session.tool.title) lies on faces again")
            }
        }
    }

    /// Shift held while a line is drawn holds the way it points.
    @ObservationIgnored private var shiftDown = false

    func shift(_ down: Bool) {
        guard down != shiftDown else { return }
        shiftDown = down
        change { $0.setShift(down) }
    }

    /// Where the tool's options stand (`ModelerController+Options.swift`).
    var optionsPlace = ModelerOptionsPlace.overBar
    /// The shape as the pointer last rested, and when it last moved.
    @ObservationIgnored var rested: ModelerDraft?
    @ObservationIgnored var pointerMovedAt: TimeInterval = 0
    /// Option tapped with Offset in hand rounds its corners, or makes them
    /// sharp again (SketchUp's tools toggle on a modifier tap the same way).
    @ObservationIgnored var optionTap = ModelerOptionTap()
    @ObservationIgnored var optionWasDown = false
    @ObservationIgnored var pressesAtOption: [UInt32] = []
    @ObservationIgnored private var optionDown = false

    func option(_ down: Bool) {
        guard down != optionDown else { return }
        optionDown = down
        // Move and Rotate copy with Option held; the preview shows which.
        if down, [.move, .rotate].contains(session.tool) {
            change { $0.toggleCopying() }
            say(session.copyFace ? "Copy" : "Move")
        }
    }

    /// Model ▸ Shape ▸ Keep Level, and Option with Follow Path in hand.
    func toggleSweepHold() {
        change { $0.toggleSweepHold() }
        say(session.sweepHold == .level ? "Keep level" : "Turn with the path")
    }

    /// The right-click menu's Keep Level on a sweep: level hold, or turning
    /// with the path, one step.
    func switchHold(of sweep: Int) {
        guard let step = session.body.switchingHold(of: sweep) else { return }
        apply([step])
        say(session.body.sweeps?[sweep]?.hold == .level ? "Keep level" : "Turn with the path")
    }

    /// The right-click menu's Blend on a blended sweep: where along the
    /// path its change of shape happens, one step.
    func setBlend(of sweep: Int, ease: ModelerBlendEase) {
        guard let steps = session.blendSteps(ease, of: sweep) else { return }
        apply(steps)
        say("Blend: \(ease.label)")
    }

    /// The right-click menu's Blend > Draw a Curve: where along the path the
    /// change happens, by a curve the person drew, one step.
    func setBlend(of sweep: Int, curve: EasingCurve) {
        apply([.blendSweep(sweep, ease: nil, turns: nil, curve: curve)])
        say("Blend: Drawn Curve")
    }

    /// The right-click menu's Turn Seam: every shape after the start turned
    /// round its outline by `by` of the way round, one step.
    func turnBlendSeam(of sweep: Int, by: Double) {
        guard let step = ModelerSession.turnSeam(of: sweep, by: by, in: session.body) else { return }
        apply([step])
        say("Seam turned")
    }

    /// Reverse Faces: the open surface `face` is part of turned over, its
    /// back made its front (a closed solid's faces already face out).
    func reverseFaces(_ face: Int) {
        guard session.body.canReverseFaces(of: face) else { return }
        apply([.reverse(.id(face))])
        say("Faces reversed")
    }

    // MARK: Curves and surfaces

    /// A command on picked curves and surfaces (the Model menu, their
    /// right-click menu, its key): one step, and what it leaves picked.
    func runSkin(_ command: ModelerSkinCommand) {
        // These two show their number first.
        if command == .cutPanel { return ask(.cutPanel) }
        if command == .soften { return ask(.soften) }
        guard let steps = session.skinCommand(command) else {
            say(command.need)
            return
        }
        let was = session.body
        let pick = session.skinPick
        let surfaces = Set((was.skins ?? [:]).keys), cages = Set((was.cages ?? [:]).keys)
        apply(steps)
        guard session.body != was else { return }
        switch command {
        case .surface:
            // The new surface, its edges ready to be told how to meet.
            let made = (session.body.skins ?? [:]).keys.filter { !surfaces.contains($0) }.sorted()
            change { $0.pickSkins(made) }
            say(made.first.flatMap { session.body.skins?[$0]?.kind.word.capitalized } ?? command.title)
        case .makeSmooth:
            if let id = (session.body.cages ?? [:]).keys.first(where: { !cages.contains($0) }) {
                change { $0.setCagePick(ModelerCagePick(cage: id)) }
            }
            say("Smooth")
        case .join:
            change { $0.setSkinPick(pick) }
            let join = session.body.joins(detail: .coarse).last
            say(join?.closed == true ? "Solid" : "Joined, still open")
        case .trim:
            change { $0.pickSkins(pick?.surfaces ?? []) }
            say(command.title)
        case .sectionsSolid:
            let made = (session.body.skins ?? [:]).keys.filter { !surfaces.contains($0) }.sorted()
            change { $0.pickSkins(made.first.map { [$0] } ?? []) }
            say("Solid")
        case .separate, .meetTouching, .meetTangent, .meetCurvature, .soften, .putBack, .cutPanel, .keepHeight, .removeTrim,
             .removeCut, .keepPanel, .turnLeft, .turnRight:
            change { $0.setSkinPick(pick) }
            say(command.title)
        }
    }

    // MARK: Smooth objects

    /// A cage command on the pick (the Model menu, the cage's right-click
    /// menu, its key): one step, and what it leaves picked.
    /// Extrude, Inset, Slide and Crease with no `amount` follow the pointer
    /// until Return or a click lands them.
    func runCage(_ command: ModelerCageCommand, amount: Double? = nil) {
        if command == .loopCut {
            startLoopCut()
            return
        }
        if command.isPulled, amount == nil {
            var started = false
            change { started = $0.startCagePull(command) }
            say(started ? command.title : command.need)
            return
        }
        guard let made = session.cageCommand(command, amount: amount) else {
            say(command.need)
            return
        }
        let before = Set(session.body.cages?.keys.map { $0 } ?? [])
        apply(made.steps)
        if command == .makeSmooth {
            // The new smooth object, its faces ready to shape.
            if let id = session.body.cages?.keys.first(where: { !before.contains($0) }) {
                change { $0.setCagePick(ModelerCagePick(cage: id)) }
                say("Smooth")
            }
            return
        }
        change { $0.setCagePick(made.after) }
        say(command.title)
    }

    /// Loop Cut: a ring shows across the picked edge; a typed count and
    /// Return (or a click) lands it.
    func startLoopCut() {
        var started = false
        change { started = $0.startCageLoopCut() }
        say(started ? "Type a count, then Return" : ModelerCageCommand.loopCut.need)
    }

    /// Loop Cut at once, `count` rings (an agent's).
    func loopCut(count: Int) {
        guard let made = session.cageCommand(.loopCut), case .cage(let id, .loopCut(let edge, _))? = made.steps.first
        else { return }
        apply([.cage(id, .loopCut(edge, count: min(max(count, 1), 64)))])
    }

    /// The smooth object's levels in the view and for render.
    func setSmoothness(view: Int?, render: Int?) {
        guard let step = session.cageLevelsStep(view: view, render: render) else { return }
        let pick = session.cagePick
        apply([step])
        change { $0.setCagePick(pick) }
    }

    /// The picked face Reverse Faces would turn over, if one can be.
    var reversibleFace: Int? { session.reversibleFace }

    /// The right-click menu's Follow Path: the face under the pointer is the
    /// profile, and the next click picks the path.
    func followFrom(_ ray: ModelerRay) {
        change { $0.followFrom(ray) }
    }

    /// Model ▸ Shape ▸ Round Corners, and Option with Offset in hand.
    func toggleRoundCorners() {
        change { $0.toggleRoundCorners() }
        say(session.roundsCorners ? "Round corners" : "Sharp corners")
    }

    /// Runs `steps` as one undo step on the layer (making it if need be).
    func apply(_ steps: [ModelerStep]) { apply(steps, material: nil) }

    /// Steps that change how it is worked on, not what it is: no undo step.
    /// False when there is no model in the document to run them on.
    func restate(_ steps: [ModelerStep]) -> Bool {
        guard let layerID, heldSteps.isEmpty, let body = editor?.restateModel(layerID, steps: steps, part: openPart) else { return false }
        session.replaceBody(body)
        bump()
        return true
    }

    /// The same, a new model made of `material`.
    func apply(_ steps: [ModelerStep], material: NaturalMaterial?) {
        guard let editor else { return }
        let held = layerID == nil ? heldSteps : []
        do {
            let before = session.body
            let (id, body) = try editor.modelSolid(layerID, steps: held + steps, colorHex: colorHex,
                                                    material: material.map { .some($0) }, part: openPart)
            layerID = id
            heldSteps = []
            heldUndo = []
            heldRedo = []
            session.replaceBody(body)
            bump()
            if let words = ModelerSession.followNotice(steps, before: before, after: body)
                ?? ModelerSession.deleteNotice(steps, before: before)
                ?? ModelerSession.roundsNotice(steps, before: before) { say(words) }
        } catch {
            var trial = session.body
            var label = ModelerSession.cannot
            do {
                try trial.run(steps)
                // A new model with only lines and paths so far (a Line
                // click lands a loose edge): nothing to draw yet, so the
                // view holds them until a face closes.
                if layerID == nil, openPart == nil, trial.holdsOnlyLines || trial.isBlank {
                    heldUndo.append(held)
                    heldRedo = []
                    heldSteps = trial.isBlank ? [] : held + steps
                    session.replaceBody(trial)
                    bump()
                    return
                }
            } catch let failure as ModelerStepFailure {
                if let reason = failure.reason {
                    let all = held + steps
                    label = ModelerSession.label(for: reason, of: all.indices.contains(failure.step - 1) ? all[failure.step - 1] : steps.last)
                }
            } catch {}
            say(label)
        }
    }

    /// ⌘Z and ⇧⌘Z on lines held in the view (no face yet, so the
    /// document has nothing of them): the last one drawn or deleted, back.
    var canUndoHeld: Bool { layerID == nil && !heldUndo.isEmpty }
    var canRedoHeld: Bool { layerID == nil && !heldRedo.isEmpty }

    func undoHeld() -> Bool {
        // A stroke under the button is given up; one still landing lands, to
        // be what is undone.
        if sculpting.cancel() { return true }
        sculpting.finish()
        guard canUndoHeld, let steps = heldUndo.popLast() else { return false }
        heldRedo.append(heldSteps)
        holdAgain(steps)
        return true
    }

    func redoHeld() -> Bool {
        guard canRedoHeld, let steps = heldRedo.popLast() else { return false }
        heldUndo.append(heldSteps)
        holdAgain(steps)
        return true
    }

    private func holdAgain(_ steps: [ModelerStep]) {
        heldSteps = steps
        var body = ModelerBody()
        try? body.run(steps)
        session.replaceBody(body)
        bump()
    }

    /// Writes the session's guides into the document, one undo step. A model
    /// with no layer yet keeps them until its first step makes one.
    private func keepGuides() {
        guard let editor, let layerID, editor.setModelerGuides(layerID, session.guides) else { return }
        keptGuides = session.guides
    }

    /// Edit ▸ Delete Guides.
    func deleteAllGuides() {
        change { $0.deleteAllGuides() }
    }

    /// The body as the document now has it, after an undo or a redo.
    func syncFromDocument() {
        guard let editor else { return }
        guard let layerID else { return }
        let guides = editor.document?.layer(id: layerID)?.model?.modeled?.guides ?? []
        if guides != keptGuides || guides != session.guides {
            keptGuides = guides
            session.replaceGuides(guides)
            bump()
        }
        guard let layer = editor.document?.layer(id: layerID), layer.model?.modeled != nil else {
            // Undone past the first step: the layer is gone, so a new one
            // starts with the next step.
            self.layerID = nil
            session.replaceBody(ModelerBody())
            bump()
            return
        }
        if let openPart, !editor.modelParts(layerID).parts.contains(where: { $0.id == openPart }) {
            // Undone past the part's making: back to the loose body.
            self.openPart = nil
        }
        pickedParts = pickedParts.filter { editor.modelParts(layerID).node($0) != nil }
        if let body = workedBody(of: layer), body != session.body {
            session.replaceBody(body)
            bump()
        } else {
            // The parts round it may have changed (hidden, moved, undone).
            bump()
        }
    }

    /// How long something to act on stays up, that nobody was looking for.
    static let newsStays = 5.0

    func say(_ words: String, for seconds: Double = 2.4) {
        notice = words
        noticeHeld = false
        noticeClock?.cancel()
        noticeClock = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    /// A hint that stays up until something takes it down (a mode's).
    func hold(_ words: String) {
        noticeClock?.cancel()
        noticeHeld = true
        notice = words
    }

    /// What was said of the last thing done goes as the next one starts, so
    /// one tool's refusal is never read as another's. A mode's hint stays.
    private func dropWords() {
        if notice != nil, !noticeHeld { clearNotice() }
    }

    /// What the view says over the tool bar: what has just been said, else
    /// why the tool in hand cannot do what is asked of it (`refusal`).
    var words: String? { notice ?? session.refusal }

    /// Takes a hint down before its time, when what it asked for is over.
    func clearNotice() {
        noticeClock?.cancel()
        notice = nil
    }

    // MARK: Keys

    /// The cage command a plain key runs with part of a smooth object
    /// picked: I Inset, ⌥E Extrude, ⌥G Slide, ⇧E Crease, ⌥M Merge (read off the key's
    /// place, so Option's character does not hide it).
    static func cageKey(_ event: NSEvent, _ flags: NSEvent.ModifierFlags) -> ModelerCageCommand? {
        switch (event.keyCode, flags) {
        case (34, []): .inset
        case (14, .option): .extrude
        case (14, .shift): .crease
        case (5, .option): .slide
        case (46, .option): .merge
        default: nil
        }
    }

    /// The digit a key carries, by its place on the keyboard (a number pad's
    /// too), whatever Shift or Option print on it.
    static func digit(of event: NSEvent) -> Character? {
        let codes: [UInt16: Character] = [29: "0", 18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7",
                                          28: "8", 25: "9", 82: "0", 83: "1", 84: "2", 85: "3", 86: "4", 87: "5",
                                          88: "6", 89: "7", 91: "8", 92: "9"]
        return codes[event.keyCode]
    }

    /// A key pressed while the modelling view is up. Every plain key is the
    /// view's (so no picture tool's letter fires under it); a key with
    /// Command goes on to the menus (Undo, Save).
    func keyDown(_ event: NSEvent) -> Bool {
        optionTap.spoil()
        // An open chooser has its keys before the view has them.
        if sculpting.chooser.took(event) || sculpting.gallery.took(event) { return true }
        if sculpting.keyWhileSetting(event) { return true }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        // Control and a digit: View ▸ Display's rows, taken here so they work
        // whatever the menu bar was last drawn with.
        if flags == .control, let ch = event.charactersIgnoringModifiers?.first,
           let mode = ModelerDisplay.allCases.first(where: { $0.keyDigit == ch }) {
            editor?.run(.modelerDisplay, ["mode": .string(mode.rawValue)])
            return true
        }
        // ⌃⌥Q, View ▸ Four Viewports: four from one, the active one alone
        // from four (Blender's Toggle Quad View), read off the key's place.
        if flags == [.control, .option], event.keyCode == 12 {
            editor?.run(.modelerLayout)
            return true
        }
        // The same for View's camera rows: ⌥⌘ and a number pad digit for a
        // standard view (Shift for the opposite side), ⌥⌘5 the projection,
        // ⌘0 Frame All, ⇧⌘0 Frame Selection (UX-PATTERNS §7). The digit is
        // read off the key, so Shift's symbol on it does not hide it.
        if flags.contains(.command), !flags.contains(.control), let digit = Self.digit(of: event) {
            let shift = flags.contains(.shift)
            if flags.contains(.option) {
                if digit == "5", !shift {
                    editor?.run(.modelerProjection)
                    return true
                }
                if let standard = ModelerStandardView.allCases.first(where: { $0.keyDigit == digit && $0.keyShift == shift }) {
                    editor?.run(.modelerView, ["view": .string(standard.rawValue)])
                    return true
                }
            } else if digit == "0" {
                editor?.run(shift ? .modelerFrameSelection : .modelerFrameAll)
                return true
            }
        }
        // A smooth object's commands on its picked parts, Blender's keys:
        // ⌃R Loop Cut and ⌃X Dissolve, and below, I, ⌥E and ⇧E.
        if flags == .control, session.draft == nil, !session.cageCommandUnderWay,
           let command: ModelerCageCommand = event.keyCode == 15 ? .loopCut : event.keyCode == 7 ? .dissolve : nil,
           session.cageCommand(command) != nil {
            runCage(command)
            return true
        }
        guard flags.intersection([.command, .control]).isEmpty else { return false }
        // ⇧Z, SketchUp's Zoom Extents: Frame All, as ⌘0 is.
        if flags == .shift, event.keyCode == 6, session.typed.isEmpty {
            editor?.run(.modelerFrameAll)
            return true
        }
        // Sculpting has letters of its own; Space goes on to Select.
        if session.tool == .sculpt, sculpting.key(event) { return true }
        if session.draft == nil, !session.cageCommandUnderWay, session.cagePick != nil, let command = Self.cageKey(event, flags),
           session.cageCommand(command) != nil {
            runCage(command)
            return true
        }
        // Picked curves and surfaces: ⇧S Surface, ⇧T Trim, J Join.
        if session.draft == nil, session.typed.isEmpty, session.skinPick != nil,
           let command: ModelerSkinCommand = event.keyCode == 1 && flags == .shift ? .surface
            : event.keyCode == 17 && flags == .shift ? .trim : event.keyCode == 38 && flags.isEmpty ? .join : nil {
            runSkin(command)
            return true
        }
        // ⇧P Cut Panel along a picked curve, ⇧H Shell on picked faces.
        if session.draft == nil, session.typed.isEmpty, flags == .shift, event.keyCode == 35, session.skinPick != nil {
            ask(.cutPanel)
            return true
        }
        if session.typed.isEmpty, flags == .shift, event.keyCode == 4, session.shellFaces != nil {
            shell(nil)
            return true
        }
        // Set Size's distance, and Delete on a picked blueprint.
        if blueprintKey(event) { return true }
        // Escape drops Set Hinge before anything else.
        if hingeSetting != nil, event.keyCode == 53 {
            cancelHinge()
            return true
        }
        // Return, Enter or Escape ends Position Pattern before anything else.
        if positioningPattern, [36, 76, 53].contains(event.keyCode) {
            setPositioningPattern(false)
            return true
        }
        let option = event.modifierFlags.contains(.option)
        if !session.hasOption(option) { change { $0.holdOption(option) } }
        switch event.keyCode {
        case 53: // Escape: drop what is being drawn, leave the part, or leave the view
            if session.draft != nil || !session.typed.isEmpty || session.lastCopy != nil || session.measured != nil
            || session.refusal != nil
            || session.cageCommandUnderWay {
                change { $0.cancel() }
            } else if openPart != nil {
                leavePart()
            } else if stepBackToStarts() {
                break
            } else {
                editor?.closeModeler()
            }
            return true
        case 36, 76: // Return, Enter
            act { $0.enter() }
            return true
        case 51, 117: // Delete: what was typed, else whatever is picked
            deletePressed()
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
        // 1, 2, 3 with nothing being drawn: pick points, edges or faces.
        if session.draft == nil, let digit = Self.digit(of: event), let mode = ModelerPickKind.forDigit(digit) {
            togglePickMode(mode)
            return true
        }
        if let tool = ModelerTool.tool(forLetter: ch) {
            setTool(tool)
        }
        return true
    }
}

extension EditorState {

    /// Layer > New 3D Layer: always a new, empty one, whatever is picked. In
    /// the 3D view already, the one being worked on is done first, and the
    /// new one takes its place in the same pass: the page never shows between.
    func startNew3DLayer() {
        let isModelling = modeler != nil
        closeModeler()
        openModeler(new: true, fromPicture: !isModelling)
    }

    /// Whether Layer > 3D Tools > Edit 3D Layer has one picked to step into.
    var canEditPickedModel: Bool {
        modeler == nil && Experiments.shared.modelerEnabled
            && ModelerDoor.stepsIn(model: selectedLayerID.flatMap { document?.layer(id: $0)?.model })
    }

    /// The modelling view in place of the canvas, on the picked modelled
    /// solid or a new one (always a new one when `new`).
    func openModeler(new: Bool = false, fromPicture: Bool = true) {
        guard document != nil, modeler == nil, Experiments.shared.modelerEnabled else { return }
        // The one picked is not the one about to be made.
        if new, canEditPickedModel { selectedLayerID = nil }
        var layerID: UUID?
        var body = ModelerBody()
        var colour = ModeledSolid.defaultColor
        var guides: [ModelerGuide] = []
        if let id = selectedLayerID, let layer = document?.layer(id: id), let modeled = layer.model?.modeled,
           let start = modeledBody(of: layer) {
            layerID = id
            body = start
            colour = modeled.colorHex
            guides = modeled.guides ?? []
        }
        // The picture's bar fades out over the modelling bar while that
        // one's glass reshapes from it (`ModelingView.toolBar`).
        if fromPicture, toolBarWidth > 0 {
            modelerBarArrival = toolBarWidth
            pictureBarLeaving = true
            pictureBarFaded = false
            // A backstop only: the modelling view lets the bar go itself.
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1))
                self?.pictureBarLeaving = false
            }
        }
        modeler = ModelerController(editor: self, layerID: layerID, body: body, guides: guides, colorHex: colour,
                                    settings: modelerView)
        modeler?.viewChanged(modelerView)
        // Clay comes back to its brushes, a skeleton to its balls.
        if let desk = ModelerDoor.sculpting(body, left: layerID.flatMap { modelerView.sculptDesk(for: $0) }) {
            modeler?.sculpting.resume(desk)
        }
    }

    /// The 3D Layer entry on a picture's tool bar (`ModelerDoor`): the
    /// picked modelled solid, else a new model with Rectangle in hand.
    func enterModelling() {
        openModeler()
    }

    /// A double click on a modelled solid, on the canvas or on its thumbnail
    /// in Layers: pick it and step into it. Anything else is left alone.
    @discardableResult
    func stepIntoModel(id: UUID) -> Bool {
        guard modeler == nil, Experiments.shared.modelerEnabled,
              ModelerDoor.stepsIn(model: document?.layer(id: id)?.model) else { return false }
        selectedLayerID = id
        openModeler()
        return modeler != nil
    }

    /// How the modelling view looks at the model: kept with the document
    /// (`PhotonzDocument.modelerView`), its defaults when nothing was kept.
    var modelerView: ModelerViewSettings { document?.modelerView ?? ModelerViewSettings() }

    /// View ▸ Display, the header's Display menu, ⌃1 to ⌃5.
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

    /// A model stands on the picture the way it was last looked at, unless
    /// somebody turned it there themselves. How it is shown, not an edit: no
    /// undo step, so one Undo still takes back the last thing done to the
    /// model, and every step back shows it from the same side.
    private func showAsSeen(_ id: UUID, _ camera: ModelerCamera) -> Bool {
        let isNew = modelBegunHere == id
        guard let layer = document?.layer(id: id), layer.takesItsAngleFromTheView(isNew: isNew), let modeled = layer.model?.modeled,
              let bounds = assembledModel(modeled).body.bounds() else { return false }
        return applyOutsideHistory { $0.standAsSeen(id, from: camera, bounds: bounds, isNew: isNew) }
    }

    /// Back to the canvas, with what was modelled picked.
    func closeModeler() {
        guard let modeler else { return }
        modeler.sculpting.finish()
        modeler.keepCamera()
        if let id = modeler.layerID, modeler.openPart == nil {
            changeModelerView { $0.setSculptDesk(modeler.sculpting.isActive ? modeler.sculpting.desk : nil, for: id) }
        }
        let made = modeler.layerID, camera = modeler.leavingCamera
        let turned = made.map { showAsSeen($0, camera) } ?? false
        pictureBarLeaving = false
        pictureBarFaded = false
        modelerBarArrival = nil
        self.modeler = nil
        // What the canvas left undrawn while this view stood in front of it.
        if let document, document.hasDaylight { submit(document) }
        // A change outside history draws nothing by itself.
        if turned { rerender() }
        modelerBodies.drawPosterNow()
        SculptMesh.forgetBounds()
        modelBegunHere = nil
        if let made, document?.layer(id: made) != nil { selectedLayerID = made }
    }
}
