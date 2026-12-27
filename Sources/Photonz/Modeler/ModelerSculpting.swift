import AppKit
import Observation
import PhotonzCore
import PhotonzRender

// MARK: - Sculpting by hand in the modelling view
//
// `modeler.html`, "Sculpting: soft forms by hand, in the same model". The
// Sculpt tool (K) swaps the bar for balls and brushes. This holds what is in
// hand (`SculptDesk`), the balls being drawn (`SculptSketch`) and the sculpt
// being brushed, which a queue of its own keeps open (`SculptWorker`): a
// stroke is drawn as it is laid, and lands in the document as one undo step
// when the button comes up. All the deciding is in PhotonzCore, tested.

@MainActor
@Observable
final class ModelerSculpting {
    @ObservationIgnored unowned let controller: ModelerController
    /// The tool in hand and how each brush is set.
    private(set) var desk = SculptDesk()
    /// Every brush at once, opened from the bar.
    let chooser = SculptChooser()
    /// Every texture at once, opened from Texturing.
    let gallery = SculptGallery()
    /// The balls, while Balls is in hand.
    private(set) var sketch = SculptSketch()
    /// The sculpt being worked on; nil before there is one, and while balls
    /// for a new one are drawn.
    var sculptID: Int?
    /// The triangle size new skins and remeshes are made at; nil follows the
    /// balls, or the sculpt's own.
    private(set) var detail: Double?

    /// Where the brush would go, and how wide.
    @ObservationIgnored var ring: (hit: SculptHit, radius: Double)?
    /// An opening's line as far as it is drawn.
    @ObservationIgnored private(set) var edge: [Vec3] = []
    /// The pointer as last seen, to put the ring back after an undo.
    @ObservationIgnored var seen: (ray: ModelerRay, camera: ModelerCamera, at: CGPoint, size: CGSize)?
    /// The ball, rim or link under the pointer.
    @ObservationIgnored private(set) var hover: SculptSketch.Hit?
    /// A skin made of the balls as they are dragged, before they land.
    @ObservationIgnored private(set) var skin: SculptMesh?

    enum Drag { case stroke, balls, setting, lump, slide, stretch }
    @ObservationIgnored var drag: Drag?
    /// What is drawn in place of a sculpt, or beside them all, while the hand
    /// is down and until what it did has landed.
    @ObservationIgnored var standIns: [Int: SculptMesh] = [:]
    /// Add Clay and Stretch at work (`ModelerSculptHand.swift`).
    @ObservationIgnored var hand = Hand()
    /// How wide the lump under the button is, points, which Size reads while
    /// it is dragged: a drag makes a size of its own.
    var lumpWidth: Double?
    @ObservationIgnored private var strokeRadius = 0.0
    /// The brush being set by a drag, seen on the ring and beside it.
    private(set) var setting: Setting?
    struct Setting {
        /// The viewport it began in, and where, points from its top left.
        let pane: Int
        let at: CGPoint
        var drag: SculptBrushDrag
        /// Metres to a point where the ring is, and whether that is on the
        /// sculpt.
        let scale: Double
        let onSculpt: Bool
        /// Where the far side's ring stands, when it shows.
        let mirror: CGPoint?
    }
    /// The regions' colours are up.
    @ObservationIgnored private(set) var showsRegions = false
    /// The region Properties is about: the last one painted or clicked.
    var pickedRegion: Int?
    /// The part Insert puts down; nil the first there is.
    var insertPart: UUID?
    /// Symmetry turned on before there is a sculpt to have it.
    private var nextIsSymmetric = false
    @ObservationIgnored private var saidHowToSize = false
    @ObservationIgnored private var saidHowToAdd = false
    /// The tools whose first words have been said.
    @ObservationIgnored private var told: Set<SculptTool> = []
    @ObservationIgnored private var toldMeant: Set<SculptTool> = []
    /// Where the last press was, and how far it was dragged, points.
    @ObservationIgnored private var pressed = CGPoint.zero
    @ObservationIgnored private var wentFar = 0.0
    /// The ones whose other way round has been.
    @ObservationIgnored private var isTurned = false
    @ObservationIgnored private var toldTurned: Set<SculptTool> = []
    /// New balls were asked for beside a sculpt already brushed.
    @ObservationIgnored private var startsNew = false

    /// What the worker said, in order, until the main thread takes it.
    private final class Inbox: @unchecked Sendable {
        private let lock = NSLock()
        private var events: [SculptWorker.Event] = []
        func put(_ event: SculptWorker.Event) { lock.withLock { events.append(event) } }
        /// The dabs said so far, or what a stroke came to when that is next:
        /// a stroke that lands rebuilds the panels, and is never in one pass
        /// with drawing its last dab.
        func take() -> [SculptWorker.Event] {
            lock.withLock {
                let dabs = events.prefix { if case .progress = $0 { true } else { false } }
                let next = dabs.isEmpty ? events.prefix(1) : dabs
                events.removeFirst(next.count)
                return Array(next)
            }
        }
        var isEmpty: Bool { lock.withLock { events.isEmpty } }
    }

    /// Strokes let go of that have not landed yet.
    @ObservationIgnored private var landing = 0

    // The worker, and what it holds open.
    @ObservationIgnored private let inbox = Inbox()
    @ObservationIgnored private var worker: SculptWorker?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var open: (id: Int, mesh: SculptMesh)?

    // The skin worked out as balls are dragged: the newest wins.
    @ObservationIgnored private let skinner = DispatchQueue(label: "photonz.sculpt.skin", qos: .userInitiated)
    @ObservationIgnored private var skinning = false
    @ObservationIgnored private var skinWanted: SculptSkeleton?

    /// How the last stroke went, for a walk's log and the speed reading:
    /// dabs' own time and the time from a move to its picture, milliseconds.
    @ObservationIgnored private(set) var pace = Pace()
    struct Pace {
        var laid: [Double] = []
        var applied: [Double] = []
        /// From a move of the hand to its mark handed to the screen.
        var behind: [Double] = []
        var landed = 0.0
        var triangles = 0
    }

    init(controller: ModelerController) { self.controller = controller }

    /// What is in hand, for a walk's "Picked": the balls drawn, or how many
    /// strokes the sculpt has taken.
    var pickedText: String? {
        guard isActive else { return nil }
        if isDrawingBalls {
            let n = sketch.skeleton.balls.count
            return n == 1 ? "1 ball" : "\(n) balls"
        }
        guard let n = sculpt?.strokes else { return nil }
        return n == 1 ? "1 stroke" : "\(n) strokes"
    }

    #if PHOTONZ_PLAYTEST
    private func ms(_ all: [Double]) -> String {
        let s = all.sorted()
        guard let most = s.last else { return "none" }
        return String(format: "median %.1f, 95%% %.1f, slowest %.1f, of %d", s[s.count / 2], s[min(s.count - 1, s.count * 95 / 100)], most, s.count)
    }

    var isLanding: Bool { landing > 0 }
    /// The last stroke's own numbers, milliseconds.
    var paceText: String {
        "laying \(ms(pace.laid)); drawing it \(ms(pace.applied)); the mark behind the hand \(ms(pace.behind)); landing held the main thread \(String(format: "%.1f", pace.landed))"
    }

    /// What a scripted walk reads after each step.
    var report: [String: Any] {
        return ["tool": desk.tool.rawValue, "texture": desk.texture.title, "balls": sketch.skeleton.balls.count, "pickedBall": sketch.picked ?? -1,
                "sculpt": sculptID ?? -1, "triangles": sculpt?.mesh.triangles.count ?? 0, "strokes": sculpt?.strokes ?? 0,
                "size": desk.settings.size, "strength": desk.settings.strength, "setting": setting != nil,
                "framesMS": ms(ModelerFrameClock.shared.take()), "layingMS": ms(pace.laid), "drawingMS": ms(pace.applied), "behindMS": ms(pace.behind), "landing": landing, "landedMS": (pace.landed * 10).rounded() / 10]
    }
    #endif

    var isActive: Bool { controller.session.tool == .sculpt }
    var isDrawingBalls: Bool { isActive && desk.tool.isOfBalls }
    var isSlicing: Bool { isActive && desk.tool.slices }
    var isBrushing: Bool { drag == .stroke }
    private var body: ModelerBody { controller.session.body }
    /// Where `ray` meets the sculpt in hand, and the sculpt it meets first:
    /// asked of what is drawn, which finds its place at once however fine the
    /// sculpt is.
    func hit(_ ray: ModelerRay) -> SculptHit? {
        guard let id = sculptID, let stage = controller.stage else { return sculpt?.mesh.hit(ray) }
        return stage.hit(ray, sculpt: id)
    }
    func first(_ ray: ModelerRay) -> (id: Int, hit: SculptHit)? {
        controller.stage.map { $0.sculpt(along: ray) } ?? body.sculpt(along: ray)
    }
    var sculpt: ModelerSculpt? { sculptID.flatMap { body.sculpts?[$0] } }

    /// The cut being drawn (`ModelerSliceLine` draws it).
    fileprivate(set) var cutting: Cutting?
    @ObservationIgnored fileprivate var slicing: SliceWork?
    @ObservationIgnored fileprivate let slicer = DispatchQueue(label: "photonz.sculpt.slice", qos: .userInitiated)

    /// How thick Extract makes a plate; nil follows the sculpt's size.
    private var thickness: Double?
    func setThickness(_ metres: Double) { if metres > 0, metres.isFinite { thickness = metres } }
    /// A thirtieth of its longest side until one is typed.
    var shownThickness: Double? {
        thickness ?? sculpt?.mesh.bounds.map { lo, hi in
            let long = max(hi.x - lo.x, hi.y - lo.y, hi.z - lo.z) / 30, step = pow(10, floor(log10(max(long, 1e-6))))
            return max(1, (long / step).rounded()) * step
        }
    }

    /// Takes up another sculpt of the part.
    fileprivate func take(sculpt id: Int) {
        sculptID = id
        openForBrushing()
    }

    // MARK: Taking tools up

    /// The Sculpt tool was taken up: Balls with nothing to sculpt, or as they
    /// were left with a skeleton that can still change, else the last brush.
    func began() {
        SculptSamples.shared.start()
        settle()
        controller.change { $0.clearPick() }
        if body.sculpts == nil, !controller.hasAnything { desk.take(.balls) } else if !desk.tool.isOfBalls || !hasLooseBalls { desk.takeBrush() }
        reset()
        tint(desk.tool == .regions)
        controller.bump()
    }

    /// Sculpting goes on with the tools as they were left.
    func resume(_ left: SculptDesk) {
        controller.setTool(.sculpt)
        desk = left
        reset()
        tint(desk.tool == .regions)
        controller.bump()
    }

    /// Another tool was taken up.
    func ended() {
        chooser.set(open: false, for: self)
        gallery.close()
        cancel()
        finish()
        cutting = nil
        (ring, hover, startsNew) = (nil, nil, false)
        clearHand()
        hand = Hand()
        worker?.close()
        open = nil
        tint(false)
        nextIsSymmetric = false
    }

    func take(_ tool: SculptTool) {
        if !isActive { controller.setTool(.sculpt) }
        // Only balls can be moved, and there are none under clay.
        if tool == .moveBall, !isDrawingBalls, !hasLooseBalls {
            controller.say("Draw balls first")
            return
        }
        cancel()
        finish()
        desk.take(tool)
        startsNew = false
        reset()
        tint(tool == .regions)
        controller.bump()
        if tool == .balls, (sculpt?.strokes ?? 0) > 0 || (sculpt != nil && sculpt?.skeleton == nil) {
            // Its balls are gone under the strokes: new ones start another.
            startsNew = true
            nextIsSymmetric = false
            sculptID = nil
            sketch = SculptSketch()
            controller.bump()
            controller.say("Click to start new balls")
        } else {
            // What was said of the tool before goes with it.
            controller.clearNotice()
            tell(tool)
        }
        teach(.clayToolTaken(tool))
    }

    /// A guide running over this window hears what was done.
    func teach(_ happened: TutorialTrigger) {
        guard let editor = controller.editor else { return }
        TutorialController.shared.note(happened, from: editor)
    }

    /// Says what to do with `tool`, the first time it is taken up here.
    @discardableResult
    private func tell(_ tool: SculptTool) -> Bool {
        guard let words = tool.firstWords, told.insert(tool).inserted else { return false }
        controller.say(words)
        return true
    }

    private func tint(_ on: Bool) {
        guard on != showsRegions else { return }
        showsRegions = on
        controller.stage?.tintRegions(on)
        // What is drawn was written afresh: so is what the brush works on.
        if open != nil, sculpt?.mesh.region != nil { openForBrushing(again: true) }
    }

    func change(_ work: (inout SculptDesk) -> Void) {
        work(&desk)
        controller.stage?.drawSculpting()
    }

    /// Return, or its button: the balls put down, a brush taken up.
    func makeSkin() {
        guard isDrawingBalls, sculpt != nil else {
            controller.say("Draw balls first")
            return
        }
        desk.takeBrush()
        reset()
        tint(desk.tool == .regions)
        controller.bump()
        controller.clearNotice()
        told.insert(desk.tool)
        controller.say(desk.tool.firstWords ?? desk.tool.title)
    }

    var canMakeSkin: Bool { isDrawingBalls && sculpt != nil }

    /// The skeleton can still be changed: nothing has been done to its skin.
    /// One ball is only the clay Clay starts with.
    var canGoBackToBalls: Bool {
        isActive && !isDrawingBalls && hasLooseBalls
    }

    private var hasLooseBalls: Bool {
        guard let s = sculpt, let skeleton = s.skeleton else { return false }
        return (s.strokes ?? 0) == 0 && skeleton.balls.count > 1
    }

    /// Remesh: everything solid in the part one even skin.
    func remesh(detail: Double? = nil) {
        guard canRemesh else { return }
        cancel()
        finish()
        let losesLines = sculpt?.mesh.hasFiner(than: detail ?? shownDetail ?? 0) ?? false
        let before = Set((body.sculpts ?? [:]).keys)
        let was = body
        controller.apply([.sculpt(.remesh(detail: detail ?? shownDetail))] + (sculpt == nil && nextIsSymmetric ? [.sculpt(.symmetry(true, on: .last))] : []))
        guard body != was else { return }
        sculptID = (body.sculpts ?? [:]).keys.first { !before.contains($0) } ?? (body.sculpts ?? [:]).keys.max()
        self.detail = nil
        if isDrawingBalls { desk.takeBrush() }
        reset()
        controller.bump()
        if losesLines { controller.say("Fine lines softened. \u{2318}Z undoes", for: ModelerController.newsStays) } else { controller.say("One even skin") }
    }

    var canRemesh: Bool { body.holdsSurfaces }

    /// Whether what is worked on is hard, so the button reads Make Sculpt.
    var isHard: Bool { body.sculpts == nil && body.holdsSurfaces }

    func setDetail(_ metres: Double) {
        guard metres > 0, metres.isFinite else { return }
        detail = metres
        guard isDrawingBalls, sculptID != nil else { return }
        landBalls()
        // Balls are skinned only so fine: the field goes to what they got,
        // and says where finer is.
        if let made = sculpt?.detail, made > metres * 1.02 {
            detail = made
            controller.say("Remesh goes finer")
        }
    }

    /// The triangle size as the panel shows it.
    var shownDetail: Double? {
        detail ?? sculpt?.detail ?? (body.isBlank ? nil : body.bounds().map { lo, hi in max(hi.x - lo.x, hi.y - lo.y, hi.z - lo.z) / 100 })
    }

    // MARK: Following the body

    /// The body changed under it (a stroke landed, an undo, another part).
    func follow() {
        guard isActive else { return }
        settle()
        if drag == nil {
            reset()
            // The ring lies on the surface as it is now.
            if let seen, !isDrawingBalls { hover(seen.ray, camera: seen.camera, at: seen.at, size: seen.size) }
        }
    }

    /// The sculpt in hand, if it is still there; else the newest one.
    private func settle() {
        if startsNew { return }
        if sculptID.map({ body.sculpts?[$0] == nil }) ?? true { sculptID = body.sculpts?.keys.max() }
    }

    /// The balls, or the open mesh, brought up to the body.
    private func reset() {
        if isDrawingBalls {
            let kept = sculpt?.skeleton ?? SculptSkeleton(balls: [], mirror: nextIsSymmetric)
            if sketch.skeleton != kept {
                let picked = sketch.picked
                sketch = SculptSketch(kept)
                sketch.pick(picked)
            }
            skin = nil
        } else {
            openForBrushing()
        }
    }

    /// Hands the sculpt to the worker, unless it holds it already.
    func openForBrushing(again: Bool = false) {
        guard let id = sculptID, let s = sculpt else {
            open = nil
            return
        }
        if !again, let open, open.id == id, open.mesh == s.mesh { return }
        landing = 0
        let worker = worker ?? SculptWorker { [weak self, inbox] event in
            inbox.put(event)
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.hearSoon() } }
        }
        self.worker = worker
        generation += 1
        open = (id, s.mesh)
        worker.open(s.mesh, detail: s.detail, generation: generation)
        if again { controller.stage?.showSculpt(id, s.mesh, again: true) }
    }

    // MARK: What the worker says

    /// When it was last heard, and whether it is about to be again.
    private var heardAt: UInt64 = 0
    private var isHearing = false
    /// No more often than a display can show: every dab makes up what is
    /// drawn, and a frame may still be reading the last few.
    private static let between: UInt64 = 6_000_000

    private func hearSoon() {
        guard !isHearing else { return }
        let now = DispatchTime.now().uptimeNanoseconds, next = heardAt + Self.between
        guard now < next else { return hearNext() }
        isHearing = true
        DispatchQueue.main.asyncAfter(deadline: DispatchTime(uptimeNanoseconds: next)) { [weak self] in
            MainActor.assumeIsolated {
                self?.isHearing = false
                self?.hearNext()
            }
        }
    }

    private func hearNext() {
        hearSome()
        if !inbox.isEmpty { hearSoon() }
    }

    private func hearAll() { while !inbox.isEmpty { hearSome() } }

    private func hearSome() {
        let events = inbox.take()
        guard !events.isEmpty else { return }
        heardAt = DispatchTime.now().uptimeNanoseconds
        guard let stage = controller.stage else { return events.forEach(hear) }
        stage.takingBrushing { events.forEach(hear) }
    }

    /// Lands a stroke let go of but still being laid, before anything that
    /// would leave it behind: another tool, another part, an undo, Done.
    func finish() {
        endSetting()
        landSlice(waiting: true)
        guard landing > 0 else { return }
        worker?.wait()
        hearAll()
        landing = 0
    }

    private func hear(_ event: SculptWorker.Event) {
        switch event {
        case .progress(let p):
            guard p.generation == generation, let open else { return }
            let start = DispatchTime.now().uptimeNanoseconds
            controller.stage?.brushed(open.id, p.change)
            if let at = p.at, isBrushing { ring = (at, strokeRadius) }
            if let at = p.at, !edge.isEmpty { edge.append(at.point) }
            controller.stage?.drawSculpting()
            if p.milliseconds > 0 {
                pace.laid.append(p.milliseconds)
                let now = DispatchTime.now().uptimeNanoseconds
                pace.applied.append(Double(now - start) / 1e6)
                if p.sent > 0, now > p.sent { pace.behind.append(Double(now - p.sent) / 1e6) }
            }
        case .landed(let mesh, let g, let mostlyGone):
            guard g == generation, let open else { return }
            let wasBalls = canGoBackToBalls
            landing = max(landing - 1, 0)
            let start = DispatchTime.now().uptimeNanoseconds
            self.open = (open.id, mesh)
            controller.stage?.settled(open.id, mesh)
            controller.apply([.sculpt(.brushed(mesh, on: open.id))])
            teach(.clayWorked(desk.tool))
            if wasBalls {
                controller.say("The balls are clay now")
            } else if sayWhatWasMeant() {
            } else if let words = desk.tool.turnedWords, toldTurned.insert(desk.tool).inserted {
                controller.say(words)
            }
            if desk.tool == .regions, let at = ring?.hit.point { pickedRegion = mesh.region(at: at) }
            // Never under a stroke already begun: the next landing says so.
            if drag != .stroke, landing == 0, sculpt?.mesh != mesh || mostlyGone { openForBrushing(again: true) }
            pace.landed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
            pace.triangles = mesh.triangles.count
        case .nothing(let g):
            guard g == generation else { return }
            landing = max(landing - 1, 0)
        case .refused(let words, let g):
            guard g == generation else { return }
            if drag != .setting { drag = nil }
            openForBrushing(again: true)
            controller.say(words.contains("tore") ? "Too far for this brush" : "The brush is off the sculpt")
        }
    }

    // MARK: The pointer

    private func eye(_ camera: ModelerCamera, at point: Vec3, height: Double) -> SculptSketch.Eye {
        .init(forward: camera.forward, metresPerPoint: camera.metresPerPoint(at: point, height: height))
    }

    /// How big a point on the screen is among the balls: at the first one.
    private func eye(_ camera: ModelerCamera, height: Double) -> SculptSketch.Eye {
        eye(camera, at: sketch.skeleton.balls.first?.center ?? camera.target, height: height)
    }

    /// The first time a tool is rubbed along as if it were a brush, the brush
    /// that does that is named.
    func sayWhatWasMeant() -> Bool {
        guard let words = desk.tool.meantWords(dragged: wentFar, size: desk.settings.size), toldMeant.insert(desk.tool).inserted else { return false }
        controller.say(words, for: ModelerController.newsStays)
        return true
    }

    /// Option went down or came up: a tool it turns round says what it does
    /// now, for as long as the key is held.
    func optionHeld(_ on: Bool) {
        guard on != isTurned else { return }
        isTurned = on
        guard isActive, let words = desk.tool.turnedWords else { return }
        if on, drag == nil {
            toldTurned.insert(desk.tool)
            controller.hold(words)
        } else if controller.notice == words {
            controller.clearNotice()
        }
    }

    /// The pointer moved with no button down.
    func hover(_ ray: ModelerRay, camera: ModelerCamera, at p: CGPoint, size: CGSize) {
        guard setting == nil else { return }
        let height = Double(size.height)
        seen = (ray, camera, p, size)
        controller.lastWorked = .now
        if isDrawingBalls {
            let next = sketch.hit(ray, eye: eye(camera, height: height))
            guard next != hover else { return }
            hover = next
        } else if desk.tool == .stretch {
            hoverStretch(p, camera, size)
            return
        } else {
            // A slice is drawn over the view, with no ring on the surface.
            guard !isSlicing, let hit = hit(ray) ?? besideOutline(ray, camera, height)?.hit ?? lumpPlace(ray, camera) else {
                guard ring != nil else { return }
                ring = nil
                controller.stage?.drawSculpting()
                return
            }
            let wide = desk.settings.size / 2 * camera.metresPerPoint(at: hit.point, height: height)
            ring = (atOutline(hit, ray, wide) ?? hit, wide)
        }
        controller.stage?.drawSculpting()
    }

    /// The view moved under a pointer that stayed: the ring is as big as the
    /// size says and on what is under it now. Left as it was, a brush of 34
    /// points showed twice as wide after a pinch.
    func viewMoved() {
        guard isActive, drag == nil, setting == nil, ring != nil, let was = seen else { return }
        let camera = controller.camera(of: controller.pointerPane ?? controller.activePane)
        guard camera != was.camera else { return }
        hover(camera.ray(at: was.at, in: was.size), camera: camera, at: was.at, size: was.size)
    }

    /// The pointer left the view.
    func left() {
        guard setting == nil else { return }
        seen = nil
        unlightStretch()
        guard ring != nil || hover != nil else { return }
        (ring, hover) = (nil, nil)
        controller.stage?.drawSculpting()
    }

    /// The button went down. False when it is not the sculpt's: the drag
    /// turns the view.
    func press(_ ray: ModelerRay, camera: ModelerCamera, at p: CGPoint, size: CGSize, flags: NSEvent.ModifierFlags, pressure: Double) -> Bool {
        let height = Double(size.height)
        // A lump or a stretch let go of a moment ago lands first.
        landSlice(waiting: true)
        (pressed, wentFar) = (p, 0)
        if desk.tool == .addClay { return pressLump(ray, camera, p, size) }
        if desk.tool == .stretch { return pressStretch(ray, camera, p, size) }
        return isDrawingBalls ? pressBalls(ray, camera, height, flags) : pressBrush(ray, camera, height, flags, pressure)
    }

    private func pressBalls(_ ray: ModelerRay, _ camera: ModelerCamera, _ height: Double, _ flags: NSEvent.ModifierFlags) -> Bool {
        if sketch.isEmpty {
            // On something already there, the first ball sits on it.
            let under = body.sculpt(along: ray)?.hit.point ?? controller.session.picker.face(along: ray).map { ray.point(at: $0.t) }
            let target = under ?? camera.target
            sketch = SculptSketch(SculptSkeleton(balls: [], mirror: nextIsSymmetric))
            guard sketch.placeFirst(ray, target: target, eye: eye(camera, at: target, height: height)) else { return true }
            landBalls()
            return true
        }
        let eye = eye(camera, height: height)
        guard let hit = sketch.hit(ray, eye: eye) else {
            sketch.pick(nil)
            controller.stage?.drawSculpting()
            return false
        }
        drag = .balls
        sketch.press(hit, ray: ray, eye: eye, moving: flags.contains(.command) || desk.tool == .moveBall)
        hover = nil
        controller.stage?.drawSculpting()
        return true
    }

    /// How near the outline takes hold of the outline, of the ring's radius.
    private static let outline = 0.4

    /// The outline of the clay when `hit` is just inside it and the tool in
    /// hand takes hold of clay there.
    func atOutline(_ hit: SculptHit, _ ray: ModelerRay, _ radius: Double) -> SculptHit? {
        guard desk.tool.takesOutline else { return nil }
        return SculptOutline.near(hit, along: ray, reach: radius * Self.outline) { self.hit($0) }?.hit
    }

    /// How far off the clay a press is still on it, points: an outline is
    /// followed from beside it as often as from on it, and the view turning
    /// instead lost the place in it.
    private static let beside = 12.0

    /// The outline of the clay beside the pointer, when that is just off it.
    func besideOutline(_ ray: ModelerRay, _ camera: ModelerCamera, _ height: Double) -> (hit: SculptHit, by: Vec3)? {
        guard !isDrawingBalls, !isSlicing, desk.tool != .stretch, desk.tool != .opening, let box = sculpt?.mesh.bounds else { return nil }
        let scale = camera.metresPerPoint(at: (box.0 + box.1) * 0.5, height: height)
        let reach = max(Self.beside, desk.tool.takesOutline ? desk.settings.size / 2 * Self.outline : 0)
        return SculptOutline.beside(ray, reach: reach * scale) { self.hit($0) }
    }

    /// Whether a press along `ray` is the clay's: on it, or near enough to its
    /// outline for the tool in hand.
    func takes(_ ray: ModelerRay, camera: ModelerCamera, size: CGSize) -> Bool {
        first(ray) != nil || hit(ray) != nil || isDrawingBalls || isSlicing || besideOutline(ray, camera, Double(size.height)) != nil
    }

    /// A click beside the clay puts a lump down.
    var putsLumps: Bool { desk.tool == .addClay }

    private func pressBrush(_ ray: ModelerRay, _ camera: ModelerCamera, _ height: Double, _ flags: NSEvent.ModifierFlags,
                            _ pressure: Double) -> Bool {
        // Another sculpt nearer than the one in hand is taken up instead.
        // An eye standing out of the face is not: its lids are the face's.
        if desk.tool != .opening || sculptID == nil, let under = first(ray), under.id != sculptID {
            finish()
            sculptID = under.id
            openForBrushing()
        }
        guard let hit = hit(ray) ?? besideOutline(ray, camera, height)?.hit else {
            if let part = controller.sculptPartUnder(ray) {
                controller.enter(part)
                return pressBrush(ray, camera, height, flags, pressure)
            }
            guard controller.anythingUnder(ray) else { return false }
            controller.say("Not a sculpt yet. Make Sculpt first")
            return true
        }
        if desk.tool == .insert {
            insert(at: hit, scale: camera.metresPerPoint(at: hit.point, height: height))
            return true
        }
        // A locked or hidden part never gets here: it is not the open one.
        let scale = camera.metresPerPoint(at: hit.point, height: height)
        guard var stroke = desk.stroke(metresPerPoint: scale, detail: sculpt?.detail, across: middle, shift: flags.contains(.shift), option: flags.contains(.option)) else { return false }
        if stroke.brush == .opening {
            guard let ball = body.ball(near: ray, besides: sculptID) ?? controller.surroundings?.body.ball(near: ray, besides: nil) else {
                controller.say("Set a ball there first")
                return true
            }
            stroke.shape.ball = ball
            stroke.through = camera.forward
            edge = [hit.point]
        }
        if desk.tool != .mask, desk.tool != .regions, sculpt?.mesh.isCovered(at: hit.point) == true { controller.say("Masked here") }
        openForBrushing()
        drag = .stroke
        strokeRadius = stroke.radius
        ring = (hit, stroke.radius)
        pace = Pace()
        #if PHOTONZ_PLAYTEST
        ModelerFrameClock.shared.start()
        #endif
        worker?.begin(stroke, along: ray, forward: camera.forward, way: desk.way(shift: flags.contains(.shift), option: flags.contains(.option)),
                      outline: desk.tool.takesOutline ? stroke.radius * Self.outline : 0, beside: Self.beside * scale, line: desk.line(radius: stroke.radius), pressure: pressure)
        controller.stage?.drawSculpting()
        return true
    }

    func dragged(_ ray: ModelerRay, at p: CGPoint, option: Bool, pressure: Double) {
        seen?.ray = ray
        seen?.at = p
        wentFar = max(wentFar, hypot(p.x - pressed.x, p.y - pressed.y))
        switch drag {
        case .stroke: worker?.move(ray, pressure: pressure)
        case .balls:
            let was = sketch.skeleton
            sketch.move(ray)
            if sketch.skeleton != was { wantSkin() }
            controller.stage?.drawSculpting()
        case .lump: dragLump(to: p)
        case .slide: slideLump(ray)
        case .stretch: dragStretch(ray, p, both: option)
        case .setting, nil: break
        }
    }

    func released() {
        if cutting != nil {
            slice()
            return
        }
        switch drag {
        case .stroke:
            drag = nil
            edge = []
            #if PHOTONZ_PLAYTEST
            ModelerFrameClock.shared.stop()
            #endif
            landing += 1
            worker?.end()
        case .balls:
            drag = nil
            let had = sculpt?.skeleton?.balls.count ?? 0
            if sketch.release() { landBalls() } else { controller.stage?.drawSculpting() }
            // The first one grown: how to make one bigger is not to be seen.
            if !saidHowToSize, (sculpt?.skeleton?.balls.count ?? 0) > max(had, 1) {
                saidHowToSize = true
                controller.say("Drag a ball's edge to size it")
            } else if saidHowToSize, !saidHowToAdd, (sculpt?.skeleton?.balls.count ?? 0) > had {
                saidHowToAdd = true
                controller.say("Click a bar to add a ball")
            }
            // Drawn with symmetry on, and only one came of it.
            if let i = sketch.picked, sketch.skeleton.balls.count > had, sketch.skeleton.balls[i].alone == true { controller.say("Nothing across to grow from") }
        case .lump: landLump()
        case .slide: landSlide()
        case .stretch: landStretch()
        case .setting: endSetting()
        case nil: break
        }
    }

    /// Gives up what is under way. False with nothing to give up.
    @discardableResult
    func cancel() -> Bool {
        if cutting != nil {
            cutting = nil
            return true
        }
        guard let drag else { return false }
        self.drag = nil
        switch drag {
        case .stroke:
            edge = []
            // One let go of before it may still be on its way: that is kept.
            if landing > 0 {
                worker?.wait()
                hearAll()
            }
            openForBrushing(again: true)
        case .balls:
            sketch.cancel()
            skin = nil
            controller.bump()
        case .lump, .slide, .stretch: clearHand()
        case .setting:
            if let was = setting?.drag.start { desk.settings = was }
            endSetting()
        }
        return true
    }

    // MARK: Setting the brush with a drag

    /// Control and Option went down with the button: from here the drag sets
    /// the brush in hand, sideways its size and up and down its strength, on
    /// the sculpt or off it. False with no brush in hand.
    func beginSetting(at p: CGPoint, ray: ModelerRay, camera: ModelerCamera, size: CGSize, pane: Int) -> Bool {
        guard isActive, desk.tool.brush != nil, drag == nil else { return false }
        let under = hit(ray) ?? first(ray)?.hit
        // Off the sculpt the ring stands facing the eye, as deep as what the
        // view is turned about.
        let ahead = max(ray.direction.dot(camera.forward), 1e-6)
        let deep = max((camera.target - ray.origin).dot(camera.forward), 1e-3) / ahead
        let at = under ?? SculptHit(point: ray.origin + ray.direction * deep, normal: camera.forward * -1, distance: deep)
        let height = Double(size.height)
        seen = (ray, camera, p, size)
        drag = .setting
        setting = Setting(pane: pane, at: p, drag: SculptBrushDrag(desk.settings, at: p),
                          scale: camera.metresPerPoint(at: at.point, height: height), onSculpt: under != nil,
                          mirror: under != nil ? middle.flatMap { camera.project($0.over(at.point), in: size) } : nil)
        ring = (at, desk.settings.size / 2 * camera.metresPerPoint(at: at.point, height: height))
        // The ring stays where the drag began, so the pointer is put away as
        // Photoshop does: it would run over the values.
        NSCursor.hide()
        #if PHOTONZ_PLAYTEST
        ModelerFrameClock.shared.start()
        #endif
        controller.stage?.drawSculpting()
        return true
    }

    /// The hand moved to `p`. False when the drag is not setting the brush.
    func set(to p: CGPoint, ray: ModelerRay) -> Bool {
        guard var now = setting else { return false }
        seen?.ray = ray
        let was = now.drag
        now.drag.move(to: p)
        guard now.drag != was else { return true }
        setting = now
        guard now.drag.settings != was.settings else { return true }
        desk.settings = now.drag.settings
        ring?.radius = desk.settings.size / 2 * now.scale
        controller.stage?.drawSculpting()
        return true
    }

    /// The drag is over, its values kept or already put back; the ring goes
    /// to where the pointer is.
    private func endSetting() {
        guard setting != nil else { return }
        (drag, setting) = (nil, nil)
        NSCursor.unhide()
        #if PHOTONZ_PLAYTEST
        ModelerFrameClock.shared.stop()
        #endif
        if let seen { hover(seen.ray, camera: seen.camera, at: seen.at, size: seen.size) }
        controller.stage?.drawSculpting()
    }

    // MARK: Keys

    /// Every key while a drag sets the brush: Escape puts it back as it was,
    /// and the rest wait for the button to come up.
    func keyWhileSetting(_ event: NSEvent) -> Bool {
        guard setting != nil else { return false }
        if event.keyCode == 53 { cancel() }
        return true
    }

    /// A key while sculpting. Every plain one is taken: a letter that is no
    /// sculpting tool's does nothing rather than leaving for a hard tool.
    func key(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.option, .shift])
        switch event.keyCode {
        case 53:
            if !cancel() {
                let hadBalls = isDrawingBalls && hasLooseBalls
                controller.setTool(.select)
                if hadBalls { controller.say("Sculpt brings the balls back") }
            }
            return true
        case 36, 76:
            if isDrawingBalls { makeSkin() }
            return true
        case 51, 117:
            if isDrawingBalls { deleteBall() }
            return true
        case 49:
            return false
        case 33, 30:
            resize(up: event.keyCode == 30)
            return true
        case 16:
            if flags.isEmpty { toggleSymmetry() }
            return true
        default:
            if flags.isEmpty, let letter = event.charactersIgnoringModifiers?.first, let tool = SculptTool.tool(forLetter: letter) {
                // Its letter again: the textures.
                if tool == .texturing, desk.tool == tool { gallery.open(at: .brushes, for: self) } else { take(tool) }
            } else if flags == .shift, let letter = event.charactersIgnoringModifiers?.first, let tool = desk.cycled(forLetter: letter) {
                if tool == .texturing, desk.tool == tool { nextTexture() } else { take(tool) }
            }
            return true
        }
    }

    /// `[` and `]`: the brush, or the picked ball.
    func resize(up: Bool) {
        guard desk.tool != .stretch, !isSlicing else { return }
        if isDrawingBalls {
            guard let i = sketch.picked else { return }
            setRadius(sketch.skeleton.balls[i].radius * (up ? 1.1 : 1 / 1.1))
        } else {
            let was = desk.settings.size
            change { $0.settings.grow(up) }
            if let now = ring { ring = (now.hit, now.radius * desk.settings.size / was) }
            controller.stage?.drawSculpting()
        }
    }

    // MARK: Balls

    func setRadius(_ metres: Double) {
        if sketch.setRadius(metres) { landBalls() }
    }

    var canDeleteBall: Bool { isDrawingBalls && sketch.picked != nil && sketch.descendants(of: sketch.picked ?? 0).count < sketch.skeleton.balls.count }

    /// Picks the ball under `ray` (a right click on it).
    func pickBall(_ ray: ModelerRay, camera: ModelerCamera, height: Double) {
        guard let hit = sketch.hit(ray, eye: eye(camera, height: height)) else { return }
        sketch.pick(hit.spot.ball)
        controller.stage?.drawSculpting()
    }

    func deleteBall() {
        guard isDrawingBalls, sketch.picked != nil else { return }
        if sketch.deletePicked() { landBalls() } else { controller.say("The first ball holds the rest") }
    }

    /// The balls as they are now into the document, one undo step.
    private func landBalls() {
        let balls = sketch.skeleton, on = sculptID, picked = sketch.picked
        let had = Set((body.sculpts ?? [:]).keys)
        let was = body
        // Off first, so the body's follow takes up the sculpt just made.
        startsNew = false
        controller.apply([.sculpt(.skeleton(balls.balls, mirror: balls.mirror, middle: balls.middle, detail: detail ?? balls.suggestedDetail * 0.6,
                                            on: on.map { .id($0) }))])
        if body == was {
            // Refused: as the document has them.
            reset()
        } else if on == nil, let made = (body.sculpts ?? [:]).keys.first(where: { !had.contains($0) }), sculptID != made {
            sculptID = made
            reset()
        }
        sketch.pick(picked)
        skin = nil
        controller.bump()
    }

    /// The skin over the balls as they are dragged, worked out off the main
    /// thread at a coarser cut.
    private func wantSkin() {
        skinWanted = sketch.skeleton
        guard !skinning, let next = skinWanted else { return }
        (skinning, skinWanted) = (true, nil)
        skinner.async { [weak self] in
            let mesh = try? next.skin(detail: next.suggestedDetail * 1.6)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.skinning = false
                    guard self.drag == .balls else { return }
                    if let mesh {
                        self.skin = mesh
                        self.controller.stage?.redraw()
                    }
                    if self.skinWanted != nil { self.wantSkin() }
                }
            }
        }
    }
}

// MARK: - Symmetry

extension ModelerSculpting {

    /// What is done on one side is done on the other: the sculpt's own, or
    /// what the one about to be made will have.
    var isSymmetric: Bool { sculpt?.isSymmetric ?? nextIsSymmetric }

    /// Where its two sides meet; nil with symmetry off.
    var middle: SculptMiddle? {
        guard isSymmetric else { return nil }
        return sculpt?.ownMiddle ?? sketch.skeleton.plane
    }

    /// The middle of the clay with symmetry off, while a tool that puts a
    /// feature on it is over it: seen at an angle, a ball does not say where
    /// its middle is, and a nose goes there.
    var middleNearby: SculptMiddle? {
        guard isActive, !isSymmetric, !isDrawingBalls, drag == nil, desk.tool.takesOutline, let ring, let middle = sculpt?.ownMiddle,
              abs(middle.distance(ring.hit.point)) < ring.radius else { return nil }
        return middle
    }

    /// Whether the brush works both sides of the clay in hand; nil with none.
    var clayIsSymmetric: Bool? { isActive && !isDrawingBalls ? sculpt?.isSymmetric : nil }

    /// An undo or a redo went to clay kept from before symmetry was last
    /// switched: it stays as the person has it.
    func keepSymmetry(_ was: Bool?) {
        guard let was else { return }
        controller.syncFromDocument()
        guard let now = clayIsSymmetric, let id = sculptID else {
            if isActive, sculpt == nil { nextIsSymmetric = was }
            return
        }
        if now != was { _ = controller.restate([.sculpt(.symmetry(was, on: .id(id)))]) }
    }

    func toggleSymmetry() { setSymmetry(!isSymmetric) }

    func setSymmetry(_ on: Bool) {
        guard isActive, on != isSymmetric else { return }
        cancel()
        finish()
        if let id = sculptID, sculpt != nil {
            // Pairs of balls are one ball and its copy with it on: the one
            // picked is found again by where it is.
            let picked = isDrawingBalls ? sketch.picked.map { sketch.skeleton.balls[$0].center } : nil
            // On clay it says how the brush works, so Undo goes on to what was
            // done before it. On balls it adds or takes away balls.
            let step = [ModelerStep.sculpt(.symmetry(on, on: .id(id)))]
            if isDrawingBalls || !controller.restate(step) { controller.apply(step) }
            if let picked {
                let now = sketch.skeleton
                sketch.pick(now.balls.firstIndex { ($0.center - picked).length < 1e-9 } ?? now.balls.firstIndex { (now.plane.over($0.center) - picked).length < 1e-6 })
            }
        } else {
            nextIsSymmetric = on
            reset()
        }
        controller.bump()
        controller.stage?.redraw()
        controller.say(on ? "Symmetry on" : "Symmetry off")
        if on { teach(.claySymmetryOn) }
    }

    var canCopySide: Bool { isActive && sculpt != nil }

    /// What is on one side of the view put on the other too.
    func copySide(_ side: SculptSideWord) {
        guard canCopySide, let id = sculptID else { return }
        cancel()
        finish()
        guard let s = sculpt else { return }
        let across = s.ownMiddle, right = side.isRight(of: across, seenWith: controller.camera(of: controller.activePane).right)
        if s.skeleton != nil, (s.strokes ?? 0) == 0 {
            controller.apply([.sculpt(.copySide(right: right, on: .id(id)))])
            controller.stage?.redraw()
        } else {
            land(SliceWork { .brushed(try s.mesh.copied(right: right, across: across, detail: s.detail), on: id) })
        }
    }
}

// MARK: - Masks

extension ModelerSculpting {

    var isMasked: Bool { isActive && sculpt?.mesh.mask != nil }

    /// How much of the surface is covered, for the panel's note.
    var coveredText: String? {
        guard let mask = sculpt?.mesh.mask, !mask.isEmpty else { return nil }
        let share = Double(mask.reduce(0) { $0 + ($1 >= 128 ? 1 : 0) }) / Double(mask.count) * 100
        return share < 1 ? "Under 1% covered" : "\(Int(share.rounded()))% covered"
    }

    func changeMask(_ change: SculptMaskChange) {
        guard isMasked, let id = sculptID else { return }
        cancel()
        finish()
        controller.apply([.sculpt(.mask(change, on: .id(id)))])
    }

    /// The masked area lifted off as a part of its own.
    func extract(thickness: Double? = nil) {
        guard isMasked, let id = sculptID, let thick = thickness ?? shownThickness else { return }
        cancel()
        finish()
        let before = controller.partTree.parts.count
        controller.apply([.sculpt(.extract(thickness: thick, name: nil, on: .id(id)))])
        if controller.partTree.parts.count > before { controller.say("A part of its own, in Layers") }
    }
}

// MARK: - Slices

extension ModelerSculpting {

    /// A cut being drawn over one viewport.
    struct Cutting {
        let pane: Int
        let size: CGSize
        var drag: SculptSliceDrag
        var option: Bool
        var at: CGPoint
        /// What is on the line's left (inside a lasso) is what goes.
        var takesLeft = true
    }

    func pressSlice(at p: CGPoint, ray: ModelerRay, pane: Int, size: CGSize, flags: NSEvent.ModifierFlags) {
        finish()
        if let under = controller.session.body.sculpt(along: ray), under.id != sculptID { take(sculpt: under.id) }
        guard sculpt != nil else {
            controller.say(isHard ? "Not a sculpt yet. Make Sculpt first" : "Draw balls first")
            return
        }
        cutting = Cutting(pane: pane, size: size, drag: SculptSliceDrag(tool: desk.tool, from: p), option: flags.contains(.option), at: p)
    }

    /// The pointer moved, or Option or Shift changed under a still one.
    /// False when no slice is being drawn.
    @discardableResult
    func dragSlice(to p: CGPoint?, flags: NSEvent.ModifierFlags) -> Bool {
        guard var c = cutting else { return isSlicing }
        c.at = p ?? c.at
        c.option = flags.contains(.option)
        c.drag.move(to: c.at, shift: flags.contains(.shift))
        if c.drag.isCut, let mesh = sculpt?.mesh {
            c.takesLeft = mesh.takesLeft(c.drag.cut(camera: controller.camera(of: c.pane), size: c.size, option: c.option))
        }
        cutting = c
        return true
    }

    /// The button came up: cut off the main thread, landing as a stroke does.
    private func slice() {
        guard let c = cutting else { return }
        cutting = nil
        // Clicked, as if it took points: it is one drag.
        if !c.drag.isCut, let words = desk.tool.firstWords { controller.say(words) }
        guard c.drag.isCut, let id = sculptID, let s = sculpt else { return }
        let cut = c.drag.cut(camera: controller.camera(of: c.pane), size: c.size, option: c.option), across = middle
        land(SliceWork { .brushed(try s.mesh.sliced(cut, detail: s.detail, across: across), on: id) })
    }

    /// Runs what changes the whole sculpt off the main thread.
    func land(_ work: SliceWork) {
        slicing = work
        slicer.async { [weak self] in
            work.run()
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.landSlice(waiting: false) } }
        }
    }

    /// Lands the slice being worked out: when it is done, or now.
    func landSlice(waiting: Bool) {
        guard let work = slicing, let result = work.take(waiting: waiting) else { return }
        slicing = nil
        switch result {
        case .success(let step):
            standIns = [:]
            controller.apply([.sculpt(step)])
            landedByHand(step)
        case .failure(let error):
            clearHand()
            let words = (error as? SculptError)?.description ?? ""
            controller.say(words.contains("could not be joined") ? "Can't join there. Try beside it" : words.contains("the stretch") ? "Too far. Stretch it less" : words.contains("on that side") ? "Nothing on that side" : words.contains("hidden") ? "Show All Regions first"
                : words.contains("joined") ? "Can't join the sides there" : words.contains("meet") ? "The cut missed it" : words.contains("whole") ? "That would take all of it" : "Can't cut there. Move it a little")
        }
    }

    /// One slice, lump or stretch, worked out on a queue of its own and taken once.
    final class SliceWork: @unchecked Sendable {
        private let make: @Sendable () throws -> ModelerSculptStep
        private let done = NSCondition()
        private var result: Result<ModelerSculptStep, any Error>?

        init(make: @escaping @Sendable () throws -> ModelerSculptStep) { self.make = make }

        func run() {
            let made = Result { try make() }
            done.lock()
            result = made
            done.broadcast()
            done.unlock()
        }

        func take(waiting: Bool) -> Result<ModelerSculptStep, any Error>? {
            done.lock()
            defer { done.unlock() }
            while waiting, result == nil { done.wait() }
            return result
        }
    }
}

extension ModelerController {

    /// Anything drawn at all, here or in another part.
    var hasAnything: Bool { session.body.holdsSurfaces || surroundings?.body.holdsSurfaces == true }

    /// The part whose sculpt `ray` meets first, in front of anything hard.
    func sculptPartUnder(_ ray: ModelerRay) -> UUID? {
        guard let round = surroundings, let hit = round.body.sculpt(along: ray), let part = round.part(owning: hit.id),
              partTree.isEditable(part.id) else { return nil }
        if let hard = ModelerPicker(round.body).face(along: ray), hard.t < hit.hit.distance { return nil }
        return part.id
    }
}

#if PHOTONZ_PLAYTEST
import SceneKit

/// When each picture of the modelling view was drawn while a stroke was
/// under the button: the frame times a scripted walk reports.
final class ModelerFrameClock: NSObject, SCNSceneRendererDelegate, @unchecked Sendable {
    static let shared = ModelerFrameClock()
    private let lock = NSLock()
    private var drawn: [UInt64] = []
    private var isOn = false

    func start() { lock.withLock { (drawn, isOn) = ([], true) } }
    func stop() { lock.withLock { isOn = false } }
    /// Milliseconds between one picture and the next.
    func take() -> [Double] {
        lock.withLock { zip(drawn.dropFirst(), drawn).map { Double($0 - $1) / 1e6 } }
    }

    func renderer(_ renderer: any SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
        lock.withLock { if isOn { drawn.append(DispatchTime.now().uptimeNanoseconds) } }
    }
}
#endif
