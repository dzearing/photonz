import AppKit
import Combine
import CoreGraphics
import Observation
import PhotonzCore
import PhotonzMedia
import PhotonzRender
import SwiftUI
import UniformTypeIdentifiers

/// One editor window's state: the document it is holding, what is selected,
/// what tool is up, and every intent the UI can issue against it.
///
/// This file holds the state itself and the core of the window: opening and
/// saving, the viewport, tools, undo/redo, and rendering. Everything else is
/// grouped by what it is for and lives in `EditorState+<Area>.swift` beside
/// it, one extension per file. Add an intent to the file that names its area;
/// add a new area by adding a file.
///
/// One consequence of the split: a member two of those files share cannot stay
/// `private`, because `private` in Swift means "this file". Anything reached
/// from more than one of them is module-internal instead. The type is still
/// the only owner of its state; the compiler just cannot say so as narrowly.
@MainActor
@Observable
final class EditorState {
    private(set) var history: History? {
        didSet {
            let has = history != nil
            if hasDocument != has { hasDocument = has }
            let hasTime = history?.current.hasTime ?? false
            if documentHasTime != hasTime { documentHasTime = hasTime }
            noteWhatTheLookRowsSee()
            noteWhatTheMenuSees()
            noteWhatTheRulerSees(was: oldValue?.current)
        }
    }
    /// Moves on only when the document changes in a way the panel's look
    /// sections could show: anything at all apart from keys on where a layer
    /// is, how big and how turned (`sameApartFromPlacementKeys`). What those
    /// sections watch instead of the whole document; see `readingForTheLookRows`.
    private(set) var lookRowsRevision = 0
    /// The document `lookRowsRevision` last answered for.
    @ObservationIgnored private var lookRowsSaw: PhotonzDocument?
    /// Set for the pass of an edit marked by `catchUpOnTheNextPass`.
    @ObservationIgnored private var followsAPassLater = false
    /// True in the pass of an edit marked by `catchUpOnTheNextPass`.
    var isCatchingUpOnTheNextPass: Bool { followsAPassLater }
    /// A change the look sections could show came in that pass.
    @ObservationIgnored private var lookRowsOwed = false
    /// Moves on with every change to the document, a pass late for an edit
    /// marked by `catchUpOnTheNextPass`. What a read inside
    /// `readingALatePass` watches instead of the document.
    private(set) var latePassRevision = 0
    /// `latePassRevision` for the panel's own body, which an edit made while a
    /// video plays reaches a pass after the timeline (`catchUpOnTheNextPass`):
    /// in one pass, an undo of a blade held the window 16 ms.
    private var panelPassRevision = 0
    /// True while `readingALatePass` runs.
    static var readsALatePass = false
    /// The clip whose bar is being built (`readingForAClipBar`): a read of
    /// the document then watches that clip's own `ClipBarWatch` instead of
    /// `latePassRevision`, so an edit builds again only the bars it changed.
    static var readsForClipBar: UUID?
    /// One per clip whose bar has been drawn, moved on with
    /// `latePassRevision` when the edit changed what that bar draws
    /// (`ClipBarsChange`). Kept apart from the editor's own properties so a
    /// write to one wakes only that clip's bar.
    @ObservationIgnored private var clipBarWatches: [UUID: ClipBarWatch] = [:]
    /// The document the clip bars' watches last answered for.
    @ObservationIgnored private var clipBarsSaw: PhotonzDocument?

    /// The track whose row is being built (`readingForATrackRow`): a read of
    /// the document then watches that track's own watch.
    static var readsForTrackRow: UUID?
    /// One per track whose row has been drawn, moved on as the clip bars' are,
    /// for an edit that reached a clip on it (`tracksDrawn`).
    @ObservationIgnored private var trackRowWatches: [UUID: ClipBarWatch] = [:]

    private func trackRowWatch(_ id: UUID) -> ClipBarWatch {
        if let watch = trackRowWatches[id] { return watch }
        let watch = ClipBarWatch()
        trackRowWatches[id] = watch
        return watch
    }

    /// One per clip bar that has asked whether its clip is the single pick
    /// (`isClipPicked`), set when the pick moves onto it or off it.
    @ObservationIgnored private var clipPickWatches: [UUID: ClipPickWatch] = [:]

    /// Whether this clip is the single pick, watched for this clip alone.
    /// Every clip bar on the timeline asks; reading `selectedLayerID` for it
    /// built every full bar in sight again on every pick anywhere, seven to
    /// nine on the 6 minute reference edit
    /// (`a-long-edit-with-transitions-plays-scrubs-and-ed`, pass 11).
    func isClipPicked(_ id: UUID) -> Bool {
        if let watch = clipPickWatches[id] { return watch.isPicked }
        let watch = ClipPickWatch(isPicked: selectedLayerID == id)
        clipPickWatches[id] = watch
        return watch.isPicked
    }

    /// The single pick moved from `old` to `new`: tell the two bars.
    private func notePickMoved(from old: UUID?, to new: UUID?) {
        if let old, let watch = clipPickWatches[old], watch.isPicked { watch.isPicked = false }
        if let new, let watch = clipPickWatches[new], !watch.isPicked { watch.isPicked = true }
    }

    /// What a read of `selectedLayerID` watches: moves on when the pick does,
    /// and while a video plays a few passes after it (`tellOfThePick`).
    private var latePickRevision = 0
    /// The same for the timeline's rows and bars (`readingForATrackRow`,
    /// `readingForAClipBar`): a pass after it while a video plays.
    private var timelinePickRevision = 0
    /// The same for the panel's own body, a pass after the timeline.
    private var panelPickRevision = 0
    /// The same for Appearance, Effects and what else reads through
    /// `readingForTheLookRows`, a pass after everyone else.
    private var lookPickRevision = 0
    /// The panel is taking a let-go clip's sections down, a pass each
    /// (`PanelSectionDeparture.shedding`).
    @ObservationIgnored var panelIsShedding = false
    /// Who is being told of a pick made while a video plays.
    enum PickReader { case now, timeline, panel, everyoneElse, look }
    static var pickReader = PickReader.everyoneElse
    /// A pick is being told in pieces, and moved again before it was done.
    @ObservationIgnored private(set) var isTellingOfThePick = false
    @ObservationIgnored private var pickMovedAgain = false
    /// Answers of the panel's that depend on the playhead and the pick came
    /// due while a pick was being told (`watchPanelPlayhead`).
    @ObservationIgnored var panelPlayheadOwed = false
    /// The last pick was made while a video played, so the panel's pieces for
    /// it are not all there (`PanelPickLine`).
    @ObservationIgnored private(set) var pickedWhilePlaying = false

    /// Tells everything that shows the pick that it moved. While a video plays
    /// on Next it is told a step at a time: the canvas's handles, the two clip
    /// bars and the panel's name line in the click's own pass, then the
    /// timeline's rows, then the panel's body, then its sections and the rest,
    /// then Appearance and Effects, then the panel's answers
    /// that hang off the playhead. In one pass a pick from nothing on the
    /// 6 minute reference edit held the window 22 ms, where a frame is 16
    /// (`picking-letting-go-of-and-cutting-a-clip-while-a`, 2026-11-24).
    private func tellOfThePick(movedFrom old: UUID?) {
        guard old != _pickInHand else { return }
        pickedWhilePlaying = picksLandInPieces
        guard picksLandInPieces || isTellingOfThePick else {
            timelinePickRevision &+= 1
            panelPickRevision &+= 1
            latePickRevision &+= 1
            lookPickRevision &+= 1
            return
        }
        guard !isTellingOfThePick else {
            pickMovedAgain = true
            return
        }
        isTellingOfThePick = true
        // Each step has the pass after its own too: SwiftUI often builds in one
        // and lays out and commits in the next, and a step that landed on that
        // one read 19 ms where each alone is 8 to 11.
        func nextStep() async {
            await NextRunLoopPass.start()
            await NextRunLoopPass.start()
        }
        Task { @MainActor [weak self] in
            repeat {
                self?.pickMovedAgain = false
                await nextStep()
                self?.timelinePickRevision &+= 1
                await nextStep()
                self?.panelPickRevision &+= 1
                // A let-go clip's sections go one at a time, and are never
                // drawn with nothing picked; never waited for longer than
                // they take.
                var steps = 0
                repeat {
                    await nextStep()
                    steps += 1
                } while self?.panelIsShedding == true && steps < 24
                self?.latePickRevision &+= 1
                await nextStep()
                self?.lookPickRevision &+= 1
                await nextStep()
            } while self?.pickMovedAgain == true
            guard let self else { return }
            self.isTellingOfThePick = false
            if self.panelPlayheadOwed {
                self.panelPlayheadOwed = false
                self.watchPanelPlayhead()
            }
        }
    }

    /// Whether a pick is told in pieces: a video playing on Next.
    private var picksLandInPieces: Bool {
        isDocumentPlaying && documentHasTime && Experiments.shared.panelWaitsForPlayToStopEnabled
    }

    private func clipBarWatch(_ id: UUID) -> ClipBarWatch {
        if let watch = clipBarWatches[id] { return watch }
        let watch = ClipBarWatch()
        clipBarWatches[id] = watch
        return watch
    }

    /// Moves `latePassRevision` on, and with it the watch of every clip bar
    /// and track row whose drawing the document's change since the last move
    /// reaches.
    private func moveTheLatePassOn(panelLater: Bool = false) {
        latePassRevision &+= 1
        if !panelLater { panelPassRevision &+= 1 }
        let now = _history?.current
        defer { clipBarsSaw = now }
        guard !clipBarWatches.isEmpty || !trackRowWatches.isEmpty else { return }
        let change: ClipBarsChange
        switch (clipBarsSaw, now) {
        case (nil, nil): return
        case let (saw?, now?): change = now.clipBarsChange(since: saw)
        default: change = .every
        }
        switch change {
        case .every:
            for watch in clipBarWatches.values { watch.revision &+= 1 }
            if let now { clipBarWatches = clipBarWatches.filter { now.layer(id: $0.key) != nil } }
        case .only(let ids):
            for id in ids { clipBarWatches[id]?.revision &+= 1 }
        }
        if let now, let saw = clipBarsSaw, let tracks = now.tracksDrawn(differentlyBy: change, since: saw) {
            for id in tracks { trackRowWatches[id]?.revision &+= 1 }
        } else {
            for watch in trackRowWatches.values { watch.revision &+= 1 }
            if let now {
                let standing = Set(now.timelineTracks.map(\.id))
                trackRowWatches = trackRowWatches.filter { standing.contains($0.key) }
            }
        }
    }
    /// Which pictures in the document are one flat colour, by bitmap id, with
    /// the bitmap each answer was read off (`flatColorsRemembered`). Copy
    /// SVG's menu rows ask on every redraw, and a blank canvas is only known
    /// to be blank by reading every pixel of it.
    @ObservationIgnored var flatPictureMemo: [UUID: (bitmap: ObjectIdentifier, color: RGBA?)] = [:]
    /// The page Preview as Web Page last wrote for this window, rewritten as
    /// the drawing changes so the browser's Refresh shows the icon as it is
    /// now (`EditorState+WebPreview`).
    @ObservationIgnored var webPreview: WebPreview?
    @ObservationIgnored var webPreviewRewrite: Task<Void, Never>?
    /// The edited dot waiting to be put in the close button (`showEditedDot`).
    @ObservationIgnored private var editedDotWrite: Task<Void, Never>?

    /// Puts the edited dot in the window's close button, or takes it out.
    ///
    /// Setting it re-tiles the title bar, and AppKit then works out again
    /// which parts of the title bar a drag moves the window by, asking every
    /// SwiftUI host whether it takes the keyboard, which walks every control
    /// in the window: about 7 ms on the 6 minute reference edit, in the pass
    /// after the first edit since a save or the undo back to it
    /// (`a-long-edit-with-transitions-plays-scrubs-and-ed`, pass 24). On
    /// Next's videos, where the edit is already drawn in pieces
    /// (`catchUpOnTheNextPassOnAVideo`), it goes in a quarter second later,
    /// on a pass of its own; a pair of changes inside that time is one write,
    /// or none. The dot only ever shows what `hasUnsavedChanges` already
    /// says, which is what closing the window asks.
    func showEditedDot(_ dirty: Bool) {
        editedDotWrite?.cancel()
        editedDotWrite = nil
        guard documentHasTime, Experiments.shared.panelBuildsWhatYouSeeEnabled else {
            hostWindow?.isDocumentEdited = dirty
            return
        }
        editedDotWrite = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self else { return }
            self.editedDotWrite = nil
            if self.hostWindow?.isDocumentEdited != dirty { self.hostWindow?.isDocumentEdited = dirty }
        }
    }
    /// True while a look section is building its body, so that every read of
    /// `document` in it watches `lookRowsRevision` rather than `history`
    /// (`readingForTheLookRows`).
    static var readsForTheLookRows = false

    private func noteWhatTheLookRowsSee() {
        let now = history?.current
        let later = followsAPassLater
        switch (lookRowsSaw, now) {
        case (nil, nil): return
        // A write to the history that left the document as it was (a pick
        // carried into it before an edit, `flushSelectionToHistory`) is no
        // change to anything read through `document`. Counted as one, the
        // first edit after every pick rebuilt the whole timeline in its own
        // pass, before the edit marked it to follow a pass later: 18 clip
        // bars and every lane on the 6 minute reference edit
        // (`a-long-edit-with-transitions-plays-scrubs-and-ed`, pass 9).
        case let (saw?, now?) where saw == now: return
        case let (saw?, now?) where saw.sameApartFromPlacementKeys(now): break
        default:
            if later { lookRowsOwed = true } else { lookRowsRevision &+= 1 }
        }
        lookRowsSaw = now
        if !later { moveTheLatePassOn() }
    }

    /// Moves on only when what the timeline's ruler reads off the document
    /// changes: whether it has time, how long it is, and where a picked
    /// clip's Source ghost ends. A pass late for an edit marked by
    /// `catchUpOnTheNextPass`, with the rest of the timeline. What
    /// `rulerDocument` watches instead of the document.
    private(set) var rulerDocumentRevision = 0
    /// A change the ruler could show came in a pass that follows later.
    @ObservationIgnored private var rulerOwed = false

    /// What the ruler measures out of `document`, apart from the pick's
    /// Source ghost (`rulerGhostEndMS`).
    private func rulerFacts(_ document: PhotonzDocument?) -> [Int] {
        guard let document else { return [] }
        return [document.hasTime ? 1 : 0, document.timelineLengthMS]
    }

    private func noteWhatTheRulerSees(was: PhotonzDocument?) {
        let changed = rulerFacts(was) != rulerFacts(history?.current)
        // The ghost too follows a pass later, in the catch-up.
        if followsAPassLater {
            if changed { rulerOwed = true }
            return
        }
        noteTheRulerGhost()
        if changed { rulerDocumentRevision &+= 1 }
    }

    /// Where a picked clip's Source ghost runs past the end of the document,
    /// or nil where none does: the room the ruler leaves for it
    /// (`motionStripCycleMSPastAGlide`). Written only when that changes. The
    /// ruler had read the pick itself to work it out, so every clip bar, cut
    /// and tick that reads the ruler was built again for every pick of a
    /// clip: 20 to 22 bars on the 6 minute reference edit
    /// (`a-long-edit-with-transitions-plays-scrubs-and-ed`, pass 10).
    private(set) var rulerGhostEndMS: Int?

    /// Works `rulerGhostEndMS` out again, for the pick and document as they
    /// are now.
    func noteTheRulerGhost() {
        let document = _history?.current
        let length = max(1, document?.timelineLengthMS ?? 1)
        let past = sourceGhostsEndMS(in: document).flatMap { $0 > length ? $0 : nil }
        if rulerGhostEndMS != past { rulerGhostEndMS = past }
    }

    /// The document the timeline's ruler measures (`motionStripCycleMS`).
    ///
    /// The document as a hand is showing it while one is (a trim, a clip, a
    /// speed stop or a caption word in the hand), watched as a whole as
    /// before. Otherwise the stored document, watched only through
    /// `rulerDocumentRevision`: every clip bar, cut, click tick and zoom bar
    /// reads the ruler, and the ruler reading the whole document woke every
    /// one of them in the frame of every edit: nine reads of the document in
    /// ten made in a trim's own pass on the 6 minute reference edit
    /// (`a-long-edit-with-transitions-plays-scrubs-and-ed`, pass 9). The
    /// room it leaves for a picked clip's Source ghost is watched as
    /// `rulerGhostEndMS`.
    var rulerDocument: PhotonzDocument? {
        if rulerReadsTheHand { return shownDocument }
        _ = rulerDocumentRevision
        return _history?.current
    }

    /// Whether a hand holds the document the ruler measures: a trim, a clip,
    /// a speed stop or a caption word.
    var rulerReadsTheHand: Bool {
        trimSession != nil || clipBarDrag != nil || speedStopDrag != nil || captionWordDrag != nil
    }

    /// Every change to the document in this pass reaches the panel's look
    /// sections and whatever reads inside `readingALatePass` (the timeline's
    /// tracks) in the next pass (`NextRunLoopPass`), along with a pick made
    /// then. For an edit that hands the pick to something new a pass after it
    /// lands: what is built for the edit would be built again for the pick a
    /// frame later, so the edit's own frame draws the picture and the rest
    /// follows in the next. Finishing a new title on a video redrew the
    /// clip's Time, Captions and Transitions sections and every track row in
    /// Command Return's own pass (`an-editing-session-walk`, 2026-10-18).
    func catchUpOnTheNextPass() {
        guard !followsAPassLater else { return }
        followsAPassLater = true
        Task { @MainActor [weak self] in
            await NextRunLoopPass.start()
            guard let self else { return }
            self.followsAPassLater = false
            self.noteTheRulerGhost()
            if self.rulerOwed {
                self.rulerOwed = false
                self.rulerDocumentRevision &+= 1
            }
            let panelLater = self.picksLandInPieces
            self.drawsALateEdit = true
            self.moveTheLatePassOn(panelLater: panelLater)
            // Two passes, as a pick's steps: SwiftUI often builds in one and
            // lays out in the next, and one step landing on that read as one
            // pass of both (the hour-long edit's undo of a cut, 2026-11-25).
            await NextRunLoopPass.start()
            await NextRunLoopPass.start()
            self.drawsALateEdit = false
            if panelLater { self.panelPassRevision &+= 1 }
            guard self.lookRowsOwed else { return }
            await NextRunLoopPass.start()
            if self.lookRowsOwed {
                self.lookRowsOwed = false
                self.lookRowsRevision &+= 1
            }
        }
    }

    /// True while the timeline draws an edit a pass after it landed
    /// (`catchUpOnTheNextPass`): its pictures may follow a pass after that
    /// (`TimelinePaintedPicture`). Never while a hand is on a lane, whose
    /// bars have to move as one.
    @ObservationIgnored private(set) var drawsALateEdit = false

    /// Whether `event` is a button let go or a drag still moving: the edit it
    /// carries ends something the hand was holding on screen.
    static func isHandLettingGo(_ event: NSEvent?) -> Bool {
        guard let event else { return false }
        switch event.type {
        case .leftMouseUp, .rightMouseUp, .otherMouseUp, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            return true
        default:
            return false
        }
    }

    /// `catchUpOnTheNextPass` where the timeline and the panel are built in
    /// pieces: Next's videos (`next-panel-builds-what-you-see`). A key picked
    /// from Animate a property, and Undo and Redo, draw the picture in their
    /// own frame, and the timeline's tracks, the panel's section list and the
    /// Properties rows follow in the next. In one pass, keying Position on a
    /// typed title held the window 64 to 70 ms (`keyframe-anything-walk`,
    /// `an-editing-session-walk`) and undoing it 48 to 66 ms
    /// (`perf/animate-pick-cost-walk.json`, 2026-10-18).
    func catchUpOnTheNextPassOnAVideo() {
        guard documentHasTime, Experiments.shared.panelBuildsWhatYouSeeEnabled else { return }
        catchUpOnTheNextPass()
        // A tall timeline's rows move in the frames that follow.
        if let tracks = document?.tracks.count, tracks > TimelineRowsInSight.tallEdit {
            titleBarRegionLater.hold(hostWindow)
        }
    }
    @ObservationIgnored private let titleBarRegionLater = TitleBarRegionLater()

    /// Whether a document is open, changing only when that answer does. The
    /// window's shell asks this in a dozen places; asking `document != nil`
    /// instead made every edit (a mark, a nudge) re-run the whole editor
    /// body and everything under it (`a-long-captioned-recording-walk`).
    private(set) var hasDocument = false
    /// True where this document runs for a length of time. False for every
    /// screenshot, which is what keeps the transport, the timeline and the
    /// frame fetching out of the way of everything else. Changing only when
    /// that answer does, like `hasDocument`: two hundred places ask it (the
    /// window's mode, the panel's shelf, the timeline's toggle), and worked
    /// out from the document each of them was told of every edit; the
    /// panel's whole body ran again in the frame of every trim of a long
    /// video for it (`a-long-edit-with-transitions-plays-scrubs-and-ed`).
    private(set) var documentHasTime = false
    /// Which mode THIS window is in (Next, `next-window-modes`). Per window on
    /// purpose: a recording's window and a picture's window never share one,
    /// and a new window starts a picture in Image. See `EditorState+WindowMode`.
    var windowModeSession = WindowModeSession()
    let store = ImageStore()
    /// The modelled bodies read last (`EditorState+Modeler.swift`).
    let modelerBodies = ModelerBodyMemo()
    /// A stroke landed on a sculpt and the hand has not rested since: the
    /// canvas, which the modelling view stands in front of, its sharp tile and
    /// the model's thumbnails wait (`landStroke`). Drawing two million
    /// triangles for each took every core for seconds after each stroke.
    var canvasRests = false
    /// A place is a photograph that takes a second or two to trace, so the
    /// canvas behind the modelling view leaves the chip to that view's own
    /// and is drawn as it closes.
    var isCanvasResting: Bool { modeler != nil && (canvasRests || document?.hasDaylight == true) }
    /// The model this modelling view began: until the view closes its layer
    /// is kept on the picture as it grows (`ModelerPlacement.fitted`).
    @ObservationIgnored var modelBegunHere: UUID?
    /// Per-image detected UI edges, computed lazily on first use and reused for
    /// every measure-corner snap. Keyed by `ImageRef`, so it survives undo/redo.
    @ObservationIgnored let edgeMapCache = EdgeMapCache()
    /// Edge maps that finished analysis, ready for synchronous access during a
    /// drag. Observable so the canvas picks the map up when analysis lands.
    var readyEdgeMaps: [UUID: EdgeMapAnalyzer.Analysis] = [:]
    /// Refs whose analysis is in flight (don't kick it twice).
    @ObservationIgnored var edgeMapAnalysisPending: Set<UUID> = []
    /// Layers that Separate into Layers is reading right now. The command shows
    /// nothing while it works, so without this a second press before the first
    /// lands would separate the same picture twice and stack two sets of the
    /// same words (`EditorState+Separate`).
    @ObservationIgnored var separationsInFlight: Set<UUID> = []
    /// The separations in flight that are Rebuild as Pieces rather than a
    /// plain Separate into Layers (`EditorState+Pieces`).
    @ObservationIgnored var rebuildsInFlight: Set<UUID> = []
    /// What each separated picture still has in it, so the count the notice
    /// pill fades away with stays readable on the picture's own row
    /// (`SeparationLeftover`, `next-what-a-separation-left-behind`).
    ///
    /// Keyed by the BITMAP rather than by the layer, and observed so the row
    /// redraws when it lands. Separating replaces the picture's pixels with the
    /// repaired ones, which is a new `ImageRef`; undo puts the old one back, so
    /// the note follows the separation in and out of the undo history without
    /// the history knowing anything about it. Session chrome: it never enters
    /// the document.
    var separationLeftovers: [ImageRef: SeparationLeftover] = [:]
    /// The picture separated most recently, which is the one the foot of the
    /// layers list offers another batch of (`separationStillOffering`). A
    /// bitmap again, so the offer goes away the moment undo takes that picture
    /// out of the document.
    var lastSeparated: ImageRef?
    /// Whether a background reading pass is still working through the runs a
    /// separation just made. The find field says so rather than saying no layer
    /// says that, which would be a wrong answer a second early.
    var readingWordsOffPictures = false
    /// The pass itself, held so a second separation can call off the first
    /// rather than leaving both grinding away at once.
    @ObservationIgnored var wordReadingPass: Task<Void, Never>?
    /// The family the separated runs lying together turned out to be set in,
    /// so Turn into Text can set a label in the face the rest of its page is in
    /// rather than in whatever that one label's ink happened to score highest
    /// (`EditorState+ReadText`, `TextReading.pageFamily`).
    ///
    /// Keyed by the group the separation put the runs in, or nil for the runs
    /// it left loose on the canvas. A value of nil is a page that was asked and
    /// had nothing to say, which is remembered too so it is only asked once.
    /// Session chrome like the words above: counting a vote changes no pixel
    /// and costs no undo step.
    @ObservationIgnored var familyTheRunsAreSetIn: [UUID?: String?] = [:]
    /// The batch readings this window has already made, newest first, so the
    /// line counting what one gave up on can be asked for again long after it
    /// has faded (`TextReading.Remembered`, `EditorState+ReadText`).
    ///
    /// Several because one document can hold several screenshots, and a person
    /// who reads two pages and comes back to the first expects the first
    /// page's answer, not the second's. Capped at `readingsRemembered`, and
    /// session chrome like the vote above: it changes no pixel and costs no
    /// undo step.
    @ObservationIgnored var rememberedReadings: [TextReading.Remembered] = []
    /// Created lazily (not in init) so its frame-delivery closure can capture self.
    private var scheduler: RenderScheduler?
    /// The titles, scale and size the words were last drawn ahead for
    /// (`drawWordsAhead(of:contentScale:canvasSize:on:)`).
    @ObservationIgnored private var wordsDrawnAheadFor: WordsDrawnAheadKey?

    /// The composited document, refreshed asynchronously after every edit
    /// (latest-wins: rapid edits coalesce instead of queueing renders).
    private(set) var renderedImage: CGImage?

    /// How many composites have reached the canvas since the window opened.
    ///
    /// A drag is only as live as the number of pictures it puts on screen, and
    /// nothing else here counts them: the scheduler drops the frames it
    /// overtakes, so the moves a walk makes and the pictures a person sees are
    /// different numbers. A playtest reads this either side of a drag and
    /// divides by the time it took, which is how "the frame did not move while
    /// I dragged it" stops being a feeling and becomes a rate. Ignored by
    /// observation so counting costs no view rebuild.
    @ObservationIgnored private(set) var canvasFrameCount = 0

    /// A hand is dragging the time of day along its strip: places are traced
    /// quickly until it lets go (`SunSkyInspector`).
    @ObservationIgnored var dayInHand = false

    /// The moment of a recording the picture on the canvas was drawn at, and
    /// the document it was drawn from, which is not always where the playhead
    /// is: a hand scrubbing moves the playhead faster than a composite can
    /// follow. Nil before the first picture of a document with time lands.
    private(set) var shownMomentMS: Int?
    @ObservationIgnored private(set) var shownDrawnDocument: PhotonzDocument?
    /// A caret asked for at a moment the picture has not reached yet: a title
    /// page or name card just inserted, whose words are only where they rest
    /// once the canvas has drawn that moment (`EditorState+TitlePresets`).
    /// Opened over a picture still drawn at the old moment, the field sat
    /// where a sliding card started and the words landed off the frame.
    @ObservationIgnored var typeInOnceShown: (layerID: UUID, atMS: Int)?
    /// A chart just landed: the panel brings its Chart section into view and
    /// puts the keyboard in its first value (`EditorState+Charts`). Counts
    /// up once per ask; `chartFirstValueWaiting` is cleared by the cell that
    /// took the keyboard.
    var chartDataRequest = 0
    /// Layer ▸ Show Camera Settings or Show Light Settings asked for its
    /// section open and on screen (`EditorState+Space3D`).
    var sceneSectionRequest = SceneSectionRequest()
    @ObservationIgnored var chartFirstValueWaiting = false
    /// The last few composites of a document with time: how long each took to
    /// draw and how long from the ask to the picture. A walk reads them to say
    /// what a scrub costs (`expectScrubSmooth`).
    @ObservationIgnored private(set) var recentCompositeTimes: [(drawMS: Double, sinceAskedMS: Double)] = []

    /// Zoomed in, the canvas would be stretching one document-sized picture
    /// over four or sixteen screen pixels each, which is what makes a label you
    /// placed go soft while the one you are typing stays sharp. This is the
    /// part of the document you can see, drawn again at the resolution it is
    /// being shown at, laid over the stretched picture.
    private(set) var crispTile: CrispTile?
    /// The camera the tile was drawn for. It only goes on screen while that is
    /// still where the camera is, so a pan or a zoom never leaves a sharp copy
    /// of the old framing sitting in the wrong place.
    private(set) var crispTileViewport: Viewport?
    /// Its own renderer, so redrawing what you can see never competes for the
    /// content caches the interactive composite depends on.
    @ObservationIgnored private let tileRenderer = DocumentRenderer()
    @ObservationIgnored private var crispTileTask: Task<Void, Never>?
    /// The tile on screen was drawn for a moment the canvas has moved on
    /// from, and goes with the next picture to land (`refreshCrispTile`).
    @ObservationIgnored private var crispTileOutOfDate = false
    /// A brush stroke is landing: the sharp copy on screen stays up over the
    /// new composite until the one with the stroke in it replaces it, and that
    /// one is drawn straight away. The canvas holds the stroke's own overlay
    /// up until then (`CanvasNSView.settleBrushLandings`), so the picture never
    /// drops to the stretched composite in between, which made every stroke on
    /// the layer go soft for a tenth of a second and sharpen again (the user,
    /// 2026-10-25).
    @ObservationIgnored var crispTileForLandingStroke = false
    @ObservationIgnored private var crispTileKeptUntilReplaced = false
    /// A picture playing zoomed in is drawn sharp frame by frame: each frame's
    /// visible patch is asked of this, which draws one at a time and skips to
    /// the newest (`TileScheduler`). Without it every playing frame was the
    /// composite blown up, an icon at 800% playing as 24 grey blocks across.
    @ObservationIgnored private var playTileScheduler: TileScheduler?
    /// Which run of play tiles a delivered one belongs to. Moved on whenever
    /// the camera moves or the picture stops, so a tile drawn for the old
    /// framing or the last playing frame never lands after it.
    @ObservationIgnored private var playTileRun = 0
    @ObservationIgnored private var playTileViewport: Viewport?
    /// The tile on screen is a playing frame's: when play stops it stays up
    /// until the stopped picture's own tile replaces it, drawn straight away,
    /// so stopping never drops to the blocks for a tenth of a second.
    @ObservationIgnored private var playTileShowing = false
    /// Play tiles that reached the canvas, and what the last ones cost to
    /// draw, for a walk to read the rate a playing picture is kept sharp at.
    @ObservationIgnored private(set) var playTileCount = 0
    @ObservationIgnored private(set) var recentPlayTileMS: [Double] = []
    var isImporterPresented = false
    var isResizeDialogPresented = false
    var isCanvasSizeDialogPresented = false
    /// Live inspector visibility. The view drives this from BOTH the user's
    /// show/hide and the width-based auto-collapse, so it is transient — the
    /// persisted *preference* that survives relaunch (and feeds window sizing)
    /// is `inspectorPreferredVisible`, written only on an explicit toggle.
    var isLayersPanelVisible = EditorState.inspectorPreferredVisibleDefault
    /// True when the SHELL closed the dock because the window got too narrow,
    /// not the person. It lives here rather than in the view because the
    /// button that reopens the dock is in the window's title bar now, outside
    /// the editor's own view tree, and it has to be able to override this.
    /// Widening the window past the threshold puts the dock back only while
    /// this is true.
    var isInspectorAutoHidden = false
    /// Whether the right dock carries the Library shelf (Next,
    /// `next-library`). Its own switch, separate from the dock's: the dock is
    /// where someone who only redlines lives, so the Library is there only
    /// once View ▸ Show Library asks for it, and the answer persists.
    var isLibraryVisible = EditorState.libraryVisibleDefault {
        didSet { UserDefaults.standard.set(isLibraryVisible, forKey: Self.libraryVisibleKey) }
    }
    /// The Export sheet. A guide can point at it (`TutorialAnchor.dialog`), so
    /// its opening is an event a step can wait for, raised here rather than at
    /// the menu row because the sheet is opened from more than one place.
    var isExportDialogPresented = false {
        didSet { noteDialogOpened(.export, was: oldValue, now: isExportDialogPresented) }
    }
    #if PHOTONZ_PLAYTEST
    /// Probe only: the document last handed to the canvas to draw, as drawn at
    /// the playhead, so a walk can read what the picture was given (a zoom's
    /// window at a frame) rather than working it out again.
    @ObservationIgnored var playtestLastDrawn: PhotonzDocument?
    /// Probe only: the moment of the newest picture on the canvas drawn from
    /// the very frames that moment shows, rather than the nearest ones in
    /// hand while those are read (`MovieFramesInHand`). What the speed walk's
    /// scrub calls the frame under the hand (`SpeedWalk.ScrubTally`).
    @ObservationIgnored var playtestShownExactMomentMS: Int?
    /// The frames of recordings the picture on the canvas was drawn from,
    /// stand-ins and all, kept only while a speed walk's scrub asks
    /// (`playtestRecordsDrawnFrames`, `SpeedWalk.sightLags`).
    @ObservationIgnored var playtestShownFrameIDs: Set<UUID>?
    @ObservationIgnored var playtestRecordsDrawnFrames = false {
        didSet { playtestDrawnFrameIDs = [:]; playtestPicturesPutUp = [] }
    }
    /// Every picture of a moment put up on the canvas while a speed walk's
    /// scrub asks, in order: its moment, whether it was drawn from the very
    /// frames of that moment, and when it went up (`CACurrentMediaTime`), so
    /// the walk can say what was on screen at each refresh rather than at the
    /// moment its own look happened to come (`SpeedWalk.screenLags`).
    @ObservationIgnored var playtestPicturesPutUp: [(momentMS: Int, exact: Bool, at: CFTimeInterval)] = []
    /// ...worked out as each picture is asked for, by its moment, from the
    /// frames in hand right then.
    @ObservationIgnored var playtestDrawnFrameIDs: [Int: Set<UUID>] = [:]
    /// Probe only: handed every picture the canvas is given for a moment of a
    /// recording, as it is given, with the document it was drawn from and
    /// which of that document's pictures were in the store the render drew
    /// from (`expectTransitionPlaysAsExported`). Nil, the usual case, costs
    /// nothing.
    @ObservationIgnored var playtestPictureTap: ((CGImage, Int, PhotonzDocument, Set<UUID>) -> Void)?
    /// ...the pictures in the store each render drew from, by its ask.
    @ObservationIgnored var playtestTapPresent: [Int: Set<UUID>] = [:]
    /// Probe only: what Preview found, so a walk can claim it left it so.
    @ObservationIgnored var playtestDocumentBeforePreview: (document: PhotonzDocument, canUndo: Bool, canRedo: Bool)?
    /// Probe only: the Export sheet opens on SVG, because a walk cannot click
    /// inside a sheet to pick it (`PlaytestAction.exportDialogAsSVG`). Compiled
    /// out of every shipping build.
    var playtestOpensExportOnSVG = false
    /// Export opens on GIF, once, for a walk photographing a moving picture's
    /// GIF answer (`exportDialogAsGIF`).
    var playtestOpensExportOnGIF = false
    /// Probe only: the files Import Media… (or the first of them, Add Media
    /// at Playhead…) hands back instead of showing its Open panel, which a
    /// walk cannot click inside.
    var playtestImportPicks: [URL]?
    /// Probe only: where the Export sheet says the file is going, for the same
    /// reason. Nil leaves the sheet on whatever was last picked.
    var playtestExportDestination: SVGHandoff.Destination?
    /// Probe only: the picture format the Export sheet opens on, so a walk can
    /// photograph the quality slider that only JPEG and HEIC have
    /// (`PlaytestAction.exportDialogAsJPEG`). Nil leaves the sheet on whatever
    /// was last picked.
    var playtestOpensExportOnPicture: ImageCodec.Format?
    /// Probe only: the video format and size preset the Export sheet opens on
    /// for a document that has time, so a walk can photograph GIF and Small
    /// without clicking inside a sheet (`EditorState+VideoExport`). Nil leaves
    /// the sheet on whatever was last picked.
    var playtestOpensExportOnRecordingFormat: RecordingFormat?
    var playtestOpensExportAtQuality: VideoExportQuality?
    /// Probe only: the Size row the sheet opens on, for the same reason.
    var playtestOpensExportAtSize: VideoExportSize?
    /// Probe only: the Codec row the sheet opens on, for the same reason.
    var playtestOpensExportInCodec: VideoCodec?
    /// Probe only: the Range row opens on the Whole video rather than In to Out.
    var playtestOpensExportOnWholeVideo = false
    /// Probe only: open that same sheet on the picture instead, so a walk can
    /// photograph the frame answer without clicking inside a sheet
    /// (`PlaytestAction.exportDialogAsFrame`).
    var playtestOpensExportOnFrame = false
    #endif
    /// The "how big?" sheet the empty window's Blank canvas row opens.
    var isBlankCanvasDialogPresented = false
    /// Whether this window is the front door New Window opens (Next,
    /// `next-front-door`): nil until the window root says, so a scripted walk
    /// can tell a window to be the plain empty window instead.
    var frontDoorChoice: Bool?
    /// Set once the front door has been asked to close, so a second ask (a
    /// double click, Return on top of a click) does not start a second wait.
    @ObservationIgnored var frontDoorClosing: FrontDoorCloser?
    /// File ▸ New Video's size and length sheet.
    var isBlankVideoDialogPresented = false
    /// The size sheet Layer ▸ New Frame… opens (Next, `next-frames`).
    /// A guide points at it and waits for it, the same way Export does.
    var isNewFrameDialogPresented = false {
        didSet { noteDialogOpened(.newFrame, was: oldValue, now: isNewFrameDialogPresented) }
    }
    /// The X, Y, W, H and A boxes, open over the thing they are about
    /// (Next, `next-geometry-fields`, `EditorState+ExactPlacement.swift`).
    /// They used to be a section sitting open in the panel for every layer;
    /// now they are asked for, from the Layer menu or the layer's own row.
    var isExactPlacementPresented = false
    /// The transform values popover, while it is open (Next,
    /// `next-transform-bar`, `EditorState+TransformBar.swift`).
    var transformBar: TransformBarHold? {
        didSet {
            #if PHOTONZ_PLAYTEST
            if (oldValue == nil) != (transformBar == nil) { TransformBarMeter.shared.asked() }
            #endif
        }
    }
    /// Whether W and H in the transform values popover keep their
    /// proportion: on until the link between them is clicked, and it stays
    /// as left for as long as the window is open.
    var transformSizeLinked = true
    /// Where the tool bar's Info button is, in window points, so the popover
    /// it opens rises out of it (`TransformValuesPopover`). Nil while the
    /// button is not on the bar.
    var transformInfoAnchor: CGRect?
    /// The key the key values popover hangs from, while it is open (Next,
    /// `next-key-values`, `EditorState+KeyValues.swift`).
    var keyValuesAnchor: KeyValuesAnchor? {
        didSet { if keyValuesAnchor == nil { keyValuesAnchorFrame = nil } }
    }
    /// Where that key is drawn, in window points, reported by the key itself
    /// so the popover follows it as the timeline scrolls or the graph moves.
    var keyValuesAnchorFrame: CGRect?
    /// The curve and handles that key sits on, which the popover keeps off,
    /// reported by its lane (an empty list on a shut lane).
    var keyValuesClear: KeyValuesClear?
    /// Where the popover itself sits, in window points: a click outside it
    /// closes it, and a walk holds it off the key.
    var keyValuesPopoverFrame: CGRect?
    /// The layer Save as Preset… is naming, while its sheet is up
    /// (`EditorState+TitlePresets`).
    var titlePresetSaving: UUID?
    /// Sequence > Make Music: the sheet, the model's progress and the takes
    /// made for this edit (`EditorState+Music`).
    let music = EditorMusic()
    /// The pictures on the Library's title tiles, keyed by the preset, the
    /// frame shape and the size drawn (`LibraryTitleTile`).
    var titlePresetPictures: [String: CGImage] = [:]
    /// Library title tiles playing, by preset, size and the recording frame
    /// behind them (`EditorState+TitleRestyle`).
    var titlePresetReels: [String: VideoKit.PlayedReel] = [:]
    @ObservationIgnored var titlePresetReelsInFlight: Set<String> = []
    /// The recording's first frame as the title tiles picture it, and which
    /// recording it is of.
    var titleTileRecordingFrame: (movieID: UUID, ref: ImageRef)?
    @ObservationIgnored var titleTileRecordingReading: UUID?
    /// Where the Title section's Intensity slider is while it is being
    /// dragged, before it lets go (`EditorState+TitleRestyle`).
    var titleIntensityPreview: Double?
    /// Where the Title section's Speed slider for flowing colours is while it
    /// is being dragged, before it lets go (`TextColorFlow.swift`).
    var titleColorFlowSpeedPreview: Double?
    /// The moving look behind the title in hand while one of its knobs is
    /// being dragged, before it lets go.
    var titleLiveKnobPreview: LiveBackdrop?
    /// The Background picker's tiles are up.
    var titleBackgroundPickerOpen = false
    /// The Part section's Replay running: the one part of the title that
    /// moves while every other part is drawn at rest. Gone the moment
    /// playback stops.
    @ObservationIgnored var titlePartReplaying: (title: UUID, piece: UUID)?
    @ObservationIgnored var titlePresetPicturesInFlight: Set<String> = []
    /// A title tile held over the timeline, read off its drag once it arrives
    /// (`TitlePresetDrag.swift`).
    @ObservationIgnored var timelineTitleInAir: TitlePreset?
    /// The title tile the Library last handed to a drag, so the timeline can
    /// answer the moment it arrives, before the drag's own bytes are read.
    @ObservationIgnored var titleTileLifted: TitlePreset?
    /// A moving background off the Library's catalog held over the timeline,
    /// and the one the catalog last handed to a drag, the same pair a title
    /// keeps (`BackgroundDrag`).
    @ObservationIgnored var timelineBackgroundInAir: LiveLook?
    @ObservationIgnored var backgroundTileLifted: LiveLook?
    /// A component tile held over the timeline, read off its drag
    /// (`EditorState+ComponentTimelineDrop`).
    @ObservationIgnored var timelineComponentInAir: ComponentDrag.Payload?

    /// The user's persisted show/hide preference for the docked inspector.
    /// Distinct from `isLayersPanelVisible`: auto-collapse never touches this,
    /// so `sizeWindowToImage()` can reserve the pane's width for a fresh window
    /// even before layout has decided whether the pane is currently shown.
    var inspectorPreferredVisible = EditorState.inspectorPreferredVisibleDefault {
        didSet { UserDefaults.standard.set(inspectorPreferredVisible, forKey: Self.inspectorVisibleKey) }
    }

    // MARK: Persisted inspector state (shared with EditorView's @AppStorage)

    static let inspectorVisibleKey = "inspector.visible"
    static let libraryVisibleKey = "inspector.libraryVisible"
    /// Off until asked for: with the Library holding nothing but your
    /// captures, a dock that grew a new section on its own would be a change
    /// nobody asked for.
    static var libraryVisibleDefault: Bool {
        UserDefaults.standard.object(forKey: libraryVisibleKey) as? Bool ?? false
    }
    static let inspectorWidthKey = "inspector.width"
    /// Default matches EditorView's `@AppStorage("inspector.width")` seed.
    static let inspectorWidthDefault: CGFloat = 264
    /// A 1pt resize-handle border sits to the left of the panel content, so the
    /// pane occupies `width + 1` in the window (mirrors EditorView's layout).
    static let inspectorHandleWidth: CGFloat = 1

    static var inspectorPreferredVisibleDefault: Bool {
        UserDefaults.standard.object(forKey: inspectorVisibleKey) as? Bool ?? true
    }
    /// The persisted docked-inspector width, in points.
    static var persistedInspectorWidth: CGFloat {
        (UserDefaults.standard.object(forKey: inspectorWidthKey) as? Double).map { CGFloat($0) }
            ?? inspectorWidthDefault
    }

    /// Explicit user show/hide of the inspector (menu or in-window toggle):
    /// updates the live visibility AND persists the preference. Auto-collapse
    /// must NOT route through here — it only mutates `isLayersPanelVisible`.
    /// Explicit user show/hide of the Library shelf (the View menu). Showing
    /// it opens the dock too, because a shelf inside a hidden dock is a menu
    /// item that appears to do nothing; hiding it drops any tile that was
    /// picked, so the inspector is not left describing something off screen.
    ///
    /// In a picture's window (Image, Icon) the Library waits to be turned on
    /// there, so this writes that window mode's own choice and leaves the
    /// app-wide switch alone: design work opening the shelf no longer leaves
    /// it open in every picture after (`WindowMode.libraryWaitsToBeTurnedOn`,
    /// the user, 2026-10-18). Elsewhere it is the app-wide switch, and a
    /// choice in the Sections list that says otherwise is handed back to it,
    /// so the menu always does what it says.
    ///
    /// With no document yet the window's mode is not known (a guide asks for
    /// the shelf while its sample recording is still opening, and the window
    /// reads as a picture's until it arrives), so the ask goes to the
    /// app-wide switch, which a picture's window does not read anyway.
    ///
    /// A video's window shows the shelf until it is turned off there
    /// (`WindowMode.libraryShowsUntilTurnedOff`), so the other way round:
    /// hiding writes that mode's own no, showing hands it back to automatic,
    /// and the app-wide switch is left alone, so starting a video no longer
    /// turns the shelf on for design work after it.
    func setLibraryVisible(_ visible: Bool) {
        if hasDocument, activeWindowMode?.libraryWaitsToBeTurnedOn == true {
            if visible {
                setPanelSection(.library, shown: true)
            } else {
                useAutomaticPanelSection(.library)
            }
        } else if hasDocument, activeWindowMode?.libraryShowsUntilTurnedOff == true {
            if visible {
                useAutomaticPanelSection(.library)
            } else {
                setPanelSection(.library, shown: false)
            }
        } else {
            isLibraryVisible = visible
            if let chosen = panelChoices.choice(for: InspectorSectionID.library.rawValue),
               chosen != visible {
                useAutomaticPanelSection(.library)
            }
        }
        if visible {
            setInspectorVisible(true)
            // ...and ask the dock to scroll it into view. The dock is one tall
            // column and the shelf sits at the bottom of it, so on a normal
            // window opening the Library without this is a menu item that
            // changes nothing you can see.
            pendingLibraryReveal = true
        } else {
            selectedLibraryItemID = nil
            pendingLibraryReveal = false
            sectionTheFetchProduced = nil
            pendingLibraryTileID = nil
        }
    }

    /// True from the moment the app opens the Library shelf until the dock has
    /// put it on screen, whether you asked through the View menu or a command
    /// opened it for you. A flag rather than a call so it survives the dock
    /// being closed at the time: showing the Library opens the dock too, and
    /// the panel that has to do the scrolling is drawn a beat later.
    ///
    /// The dock clears it with `libraryRevealHandled()`, and it clears itself
    /// if the shelf is put away first. Scrolling is the dock's own business,
    /// so what happens next lives there (`DockReveal` decides whether anything
    /// needs to move at all).
    private(set) var pendingLibraryReveal = false

    /// A recording or a sound is held over the Library shelf, which will keep
    /// it: the shelf wears its ring while this is true.
    var isLibraryTakingFiles = false

    /// Bring the shelf forward for something that points at it: shown if it
    /// is not, and opened and scrolled into view if it is there folded, which
    /// a video's Library is until somebody opens it.
    func bringLibraryForward() {
        guard isLibraryShown else {
            setLibraryVisible(true)
            return
        }
        setInspectorVisible(true)
        pendingLibraryReveal = true
    }

    func libraryRevealHandled() {
        pendingLibraryReveal = false
        sectionTheFetchProduced = nil
    }

    /// How long to wait after something is taken off the shelf before asking
    /// the dock to bring the shelf back.
    ///
    /// A placement opens the sections named after what it just placed —
    /// Component, Appearance, Effects, Motion, Layout — and those arrive over
    /// several passes, with the dock's height budget settling behind them. Ask
    /// too early and the reveal measures a shelf nothing has pushed anywhere
    /// yet, decides nothing needs to move, and the new sections land on top of
    /// it a frame later. A shade longer than the arrival of the last of them.
    static let libraryFetchRevealDelay = 0.3

    /// Something has just been taken off the Library shelf and put in the
    /// picture. Ask the dock to put the shelf back where it was.
    ///
    /// Building a screen means fetching several things in a row, and the drop's
    /// own selection opens five sections ABOVE the shelf, which sits at the
    /// bottom of the dock. On a 900 point window that carried the Library 300
    /// points below the bottom edge, so the second component cost a long scroll
    /// and the third cost another (reported 2026-09-17). The shelf you are
    /// working out of is the thing that stays put.
    ///
    /// Only for a fetch FROM the shelf. A component born any other way — a
    /// copy, a paste, an undo — leaves the dock exactly where the reader left
    /// it. So does a fetch made with the Library hidden or the dock closed:
    /// `InspectorDockReveal.requestLibrary` makes that call, and `DockReveal`
    /// makes the one after it, which is that a shelf already on screen never
    /// moves at all.
    ///
    /// And it is a REQUEST, not an order. The thing the fetch just put down
    /// has first claim on the panel, so the dock brings the shelf back only as
    /// far as the new layer's own section can afford: see
    /// `InspectorDockReveal.applyLibrary` and `DockReveal.reveal`. Before that
    /// cap existed, a drop on a 900 point window scrolled the new component's
    /// section from 169 to -101 and you scrolled back up to it every time.
    func askForLibraryAfterFetching(produced: InspectorSectionID?) {
        guard Experiments.shared.libraryEnabled, isLibraryShown else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.libraryFetchRevealDelay) {
            guard self.isLibraryShown else { return }
            // Named before the reveal is armed, never after: the dock reads it
            // the instant the flag turns over. A fetch that never gets this far
            // leaves nothing behind for the NEXT reveal to be capped by.
            self.sectionTheFetchProduced = produced
            self.pendingLibraryReveal = true
        }
    }

    /// The section named after the thing the fetch just put down — Component,
    /// for everything that comes off the shelf today.
    ///
    /// This is the half of the rule the dock cannot work out for itself. The
    /// panel already knows which section is named after what is PICKED, and a
    /// drop picks what it placed, but the two lists are not the same: Component
    /// is one of the sections that say where a layer sits and what it is a copy
    /// of, not one of the sections named after a kind of layer. So the command
    /// that does the fetching says which section its work produced, and the
    /// dock caps the shelf's reveal at whatever that section can afford.
    private(set) var sectionTheFetchProduced: InspectorSectionID?

    /// The tile the shelf itself has to scroll to, until it has.
    ///
    /// Bringing the Library into view puts the SHELF on screen; it says nothing
    /// about where a tile sits inside the shelf's own scroll, and the shelf
    /// shows about two rows. A component you just made is listed after the ones
    /// already in the document, so with a handful saved it lands below that
    /// inner fold: the shelf is on screen and your work is not. A command that
    /// makes something the shelf holds names it here, and the shelf scrolls to
    /// it if it has to (`LibraryShelfLayout.tileReveal` decides whether it has
    /// to, so a tile already showing never moves).
    var pendingLibraryTileID: String?

    func libraryTileRevealHandled() { pendingLibraryTileID = nil }

    func setInspectorVisible(_ visible: Bool) {
        // Asking for the panel in View mode is asking for the editor.
        if visible { switchToEditForAnEdit() }
        isLayersPanelVisible = visible
        inspectorPreferredVisible = visible
        if visible { TutorialController.shared.note(.panelShown, from: self) }
        // A person's choice beats the shell's: asking for the dock on a narrow
        // window keeps it, and closing a dock the shell had already taken away
        // means it stays away when the window grows back.
        isInspectorAutoHidden = false
    }

    /// Whether the docked panel is actually on screen. The one answer the
    /// shell, the title bar's toggle and the canvas chrome all read, so they
    /// can never disagree about which state the button is showing.
    ///
    /// Asked through `hasDocument`, never the document: the editor's whole
    /// layout reads this first, and `document != nil` made every edit re-run
    /// that layout, the canvas's overlays, the tool bar and the timeline
    /// under it included (`a-long-edit-with-transitions-plays-scrubs-and-ed`,
    /// pass 25).
    var isInspectorShown: Bool {
        hasDocument && isLayersPanelVisible && !isInspectorAutoHidden && !isWatching
    }
    /// The panel built and out of sight while the window is in View, so it
    /// slides in with Edit rather than being built then (`EditModeArrival`).
    ///
    /// Only with `next-panel-with-the-slide`. A panel full of sections
    /// sliding in cost the slide about half its pictures on a five minute
    /// captioned recording (2026-10-02: 16 to 18 in its first 330ms, up to
    /// 40ms still, against 27 or 28 and 19ms without), so by default the
    /// panel slides in empty and its sections come in a pass each once it
    /// has landed.
    var isInspectorKeptBehindView: Bool {
        isWatching && isEditorKeptBehindView && document != nil && isLayersPanelVisible && !isInspectorAutoHidden
            && Experiments.shared.panelWithTheSlideEnabled
    }
    /// The tracks built and folded away under the transport while the window
    /// is in View, for the same reason.
    var areTracksKeptBehindView: Bool {
        isWatching && isEditorKeptBehindView && timelineTracksShown
    }

    /// Canvas camera. Nil until a document is open. All zoom/pan flows through
    /// `Viewport` (PhotonzCore) so the math stays tested.
    private(set) var viewport: Viewport? {
        didSet {
            // Move the camera and the sharp copy of what you were looking at is
            // about the wrong place; draw the new framing.
            if viewport != oldValue { refreshCrispTile() }
            // Zoomed in on a recording: the frame on screen was read for the
            // old zoom and is worth reading again at the new one.
            if viewport?.zoom != oldValue?.zoom {
                refetchMovieFramesForZoom()
                // ...and composited again if the zoom moved it to another
                // size (`CompositeScale`), or a zoom in would show the picture
                // composited for the zoom it left, stretched.
                let backing = hostWindow?.backingScaleFactor ?? 2
                if documentHasTime, let document = shownDocument,
                   CompositeScale.forShown((viewport?.zoom ?? 1) * backing)
                    != CompositeScale.forShown((oldValue?.zoom ?? 1) * backing) {
                    submit(document)
                }
            }
        }
    }
    /// The selected REGION (Photoshop-style) in document coordinates: any
    /// path — marquee rect, ellipse, wand blob, or boolean combinations.
    /// Nil = no selection. Distinct from layer selection; while a region
    /// exists, region ops (fill, copy, promote) target it.
    /// Every write lands in History as well, so the stack always knows the
    /// outline that is really on screen; whether that write is a STEP of its
    /// own is `setSelection(recording:)`.
    var selection: SelectionRegion? {
        didSet { noteSelectionForHistory() }
    }
    /// True when the region was made by a region tool (rect/ellipse/wand) —
    /// pixel semantics: ⌫ erases pixels, ⌘C copies the clipped composite,
    /// bucket fills the region. False for the arrow tool's marquee, which
    /// keeps its layer semantics (rubber-band capture, batch delete).
    private(set) var selectionTargetsPixels = false {
        didSet { noteSelectionForHistory() }
    }
    /// The marquee as History stores it: the outline, what it means, and the
    /// layers picked with it, which travel together because they are one thing
    /// on screen.
    var selectionSnapshot: SelectionSnapshot {
        SelectionSnapshot(region: selection, targetsPixels: selectionTargetsPixels,
                          picked: LayerPick(primary: selectedLayerID, multi: multiSelectedLayerIDs,
                                            piece: selectedClipPieceIndex))
    }
    /// The outline and the pick that the NEXT step on the stack should carry,
    /// waiting here until the stack actually needs it.
    ///
    /// It used to go into `history` the instant anything was picked, and
    /// `history` is the property `document` is computed from — so clicking a
    /// row in the layers panel wrote the one thing EVERY view in the window
    /// reads, and SwiftUI answered by re-running the editor's body and
    /// re-measuring every stack in it. Measured on a two-row document on
    /// 2026-09-14: about 48ms of main thread work for a click that changes an
    /// outline, three frames at sixty hertz (`layer-pick-latency-walk`).
    ///
    /// Nothing that draws reads `history.selection`. Only the stack does, and
    /// only when it is pushing a step or stepping over one. So the note waits
    /// here, off the observed path, and is handed over at that moment instead.
    @ObservationIgnored private var selectionAwaitingHistory: SelectionSnapshot?

    /// Remembers what the selection is now, for the stack, without touching it.
    private func noteSelectionForHistory() {
        guard history != nil else { return }
        selectionAwaitingHistory = selectionSnapshot
    }

    /// Hands the stack whatever the selection has done since it last looked.
    ///
    /// Called at every door into the stack, so a step, an undo and a redo all
    /// still record the outline that is really on screen — which is the whole
    /// promise the old eager write was keeping.
    private func flushSelectionToHistory() {
        // A pick an Undo or Redo still owes is handed over before anything
        // else reaches the stack, so the stack never records the clip it was
        // about to leave (`UndoPickFollows`).
        settleFollowingPick()
        guard let pending = selectionAwaitingHistory else { return }
        selectionAwaitingHistory = nil
        history?.syncSelection(pending)
    }
    /// Magic-wand color tolerance (Euclidean RGBA distance, 0–255 units).
    /// Persisted like the fill colors — a tuned tolerance outlives relaunch.
    var wandTolerance: Double = UserDefaults.standard.object(forKey: EditorState.wandToleranceKey)
        .flatMap { $0 as? Double } ?? 32 {
        didSet { UserDefaults.standard.set(wandTolerance, forKey: Self.wandToleranceKey) }
    }
    static let wandToleranceKey = "wand.tolerance"

    /// The paint bucket's three settings on a picture, named and defaulted as
    /// Photoshop's are (tolerance 32, anti-aliased, contiguous) and remembered
    /// like the wand's tolerance. `BucketFill` is what they steer.
    var bucketTolerance: Double = UserDefaults.standard.object(forKey: EditorState.bucketToleranceKey)
        .flatMap { $0 as? Double } ?? BucketFill.Options.photoshop.tolerance {
        didSet { UserDefaults.standard.set(bucketTolerance, forKey: Self.bucketToleranceKey) }
    }
    var bucketAntiAlias: Bool = UserDefaults.standard.object(forKey: EditorState.bucketAntiAliasKey)
        .flatMap { $0 as? Bool } ?? BucketFill.Options.photoshop.antiAlias {
        didSet { UserDefaults.standard.set(bucketAntiAlias, forKey: Self.bucketAntiAliasKey) }
    }
    var bucketContiguous: Bool = UserDefaults.standard.object(forKey: EditorState.bucketContiguousKey)
        .flatMap { $0 as? Bool } ?? BucketFill.Options.photoshop.contiguous {
        didSet { UserDefaults.standard.set(bucketContiguous, forKey: Self.bucketContiguousKey) }
    }
    static let bucketToleranceKey = "bucket.tolerance"
    static let bucketAntiAliasKey = "bucket.antiAlias"
    static let bucketContiguousKey = "bucket.contiguous"
    var bucketOptions: BucketFill.Options {
        BucketFill.Options(tolerance: bucketTolerance, contiguous: bucketContiguous,
                           antiAlias: bucketAntiAlias)
    }

    /// The grid you build against (Next, `next-canvas-grid`). A VIEW
    /// preference: remembered between launches, carried by no document, and
    /// drawn by the canvas rather than the renderer, so it never reaches an
    /// export, a copied picture or a redline sheet. Not the same thing as a
    /// screen's column overlay, which belongs to one frame and is saved with
    /// the document.
    /// One grid for the whole app, so two windows open side by side are never
    /// showing different ones, and switching it on in either switches it on in
    /// both. See `CanvasGridStore`.
    var canvasGrid: CanvasGridSettings {
        get { CanvasGridStore.shared.settings }
        set { CanvasGridStore.shared.settings = newValue }
    }
    static let canvasGridKey = CanvasGridStore.defaultsKey

    /// What the canvas should actually draw: nothing at all unless the feature
    /// is on, so with the feature off the canvas is exactly what it was.
    ///
    /// The grid being switched OFF is not nothing. The surround around the
    /// picture carries the grid either way, because that is the surface you are
    /// working on; the switch decides whether the PICTURE has it too. The
    /// canvas reads `isVisible` for that, so it needs the settings even when
    /// the answer is no.
    var drawnCanvasGrid: CanvasGridSettings? {
        // View mode is a player, not a surface being worked on: no grid in
        // the surround either (`ViewEditMode`).
        guard Experiments.shared.canvasGridEnabled, !isWatching else { return nil }
        // While the grid is being adjusted the canvas draws it as it would be
        // if you kept it, so the lines move under the two markers rather than
        // after them.
        return gridAdjustment?.liveSettings ?? canvasGrid
    }

    /// Live while the grid is being adjusted: the two markers, the cell
    /// slider, the guides being pinned, and the grid the canvas is drawing
    /// meanwhile. Nil the rest of the time, which is what every other surface
    /// reads to know the canvas has been taken over. See `CanvasGridAdjustment`.
    private(set) var gridAdjustment: CanvasGridAdjustment?

    var isAdjustingGrid: Bool { gridAdjustment != nil }

    /// The clip a click is being added to by hand, between choosing Add Click
    /// at Playhead and clicking the picture where it happened. Nil the rest of
    /// the time (`EditorState+Clicks`).
    var clickPlacementClip: UUID?
    @ObservationIgnored var clickPlacementEscape: Any?

    /// Whether the brush chooser over the tool bar is open, the tile the
    /// arrow keys have reached in it, and the group chip it is showing
    /// (`EditorState+Brush`, `BrushChooser`).
    var isBrushChooserOpen = false
    var brushChooserHighlight: BrushMedium?
    var brushChooserGroup: BrushGroup?
    @ObservationIgnored var brushChooserKeys: Any?

    /// Where the grid counts from, in document points. It belongs to the
    /// DOCUMENT: a zero point lined up with the content of one screenshot means
    /// nothing in the next picture you open. While the grid is being adjusted
    /// it is the marker you are holding instead, so the lines move under it.
    var canvasGridOrigin: CGPoint {
        gridAdjustment?.origin ?? document?.gridOrigin ?? .zero
    }

    /// The guides pinned onto this picture. Also the document's, for the same
    /// reason, and also the working copy while the grid is being adjusted.
    var canvasGuides: [CanvasGuide] {
        guard Experiments.shared.canvasGridEnabled else { return [] }
        return gridAdjustment?.guides ?? document?.guides ?? []
    }

    /// Whether the grid's settings are open on the canvas. They hang off the
    /// grid's chip in the floating tool bar, so this is what the View menu's
    /// Grid Settings row raises: one flag, one popover, whichever door was
    /// used. Per window, because the popover belongs to a window even though
    /// the settings it edits are the app's.
    var isGridSettingsPresented = false

    /// Whether the sizes are open under the tool bar's cell button. Its own
    /// flag, and its own popover: the size slider is the ONE thing that button
    /// opens, so it can never come up carrying the rest of the settings with
    /// it. Per window, like the settings it sits beside.
    var isGridCellSizesPresented = false

    /// Open the grid's settings: from the icon on the tool bar, from the View
    /// menu, from anywhere.
    ///
    /// It leaves the grid exactly as it found it. It used to switch the grid ON
    /// first, on the grounds that nobody tunes a grid they cannot see — but the
    /// switch that draws the grid is now the FIRST ROW of what this opens, so
    /// opening the settings is how you turn the grid on, and doing it for you
    /// would take that press away from you.
    func showGridSettings() {
        guard Experiments.shared.canvasGridEnabled else { return }
        isGridSettingsPresented = true
    }

    /// Take the canvas over to place the zero point and pin guides. Nothing is
    /// written to the settings or the document until you keep it, so leaving
    /// costs nothing and takes no undo step.
    func beginGridAdjustment() {
        guard Experiments.shared.canvasGridEnabled, let document else { return }
        // Only on a grid that is drawn. The whole mode is placing lines you can
        // see against the picture and pinning guides onto them; with the grid
        // off there is nothing on screen to place anything against. The gear is
        // not on the tool bar then, and the View menu's row is dimmed, so this
        // is the last of three doors saying the same thing.
        guard canvasGrid.isVisible else { return }
        // Two modes on one canvas is one mode too many: a live crop ends first.
        if cropRect != nil { cancelCrop() }
        if activeTool != .select { setTool(.select) }
        selectedLayerID = nil
        setSelection(nil, recording: false) // entering a mode, not an act on the marquee
        // The settings popover hangs off the chip in the tool bar, and adjusting
        // the grid takes that whole bar over: leaving it up would leave a
        // popover pointing at a control that is no longer there.
        isGridSettingsPresented = false
        isGridCellSizesPresented = false
        gridAdjustment = CanvasGridAdjustment(settings: canvasGrid,
                                              origin: document.gridOrigin,
                                              guides: document.guides)
    }

    func moveGridOrigin(to point: CGPoint) {
        gridAdjustment?.origin = point
    }

    func nudgeGridOrigin(by delta: CGVector) {
        gridAdjustment?.nudge(delta)
    }

    func setGridMinimumCell(_ cell: CGFloat) {
        gridAdjustment?.minimumCell = CanvasGridSettings.clamped(minimumCell: cell)
        // Outside the mode the same slider edits the grid directly.
        if gridAdjustment == nil {
            canvasGrid.minimumCell = CanvasGridSettings.clamped(minimumCell: cell)
            setCanvasGridVisible(true)
        }
    }

    // MARK: - Guides, while the grid is being adjusted

    /// The guide the mode is holding, or nil.
    var selectedGuideID: UUID? { gridAdjustment?.selectedGuideID }

    func pinGuide(_ line: CanvasGuideLine) { gridAdjustment?.pin(line) }

    func selectGuide(_ id: UUID?) { gridAdjustment?.select(id) }

    func moveSelectedGuide(to line: CanvasGuideLine) {
        gridAdjustment?.moveSelectedGuide(to: line)
    }

    func deleteSelectedGuide() { gridAdjustment?.deleteSelectedGuide() }

    func clearGuides() { gridAdjustment?.clearGuides() }

    var hasGuides: Bool { gridAdjustment?.hasGuides ?? !(document?.guides.isEmpty ?? true) }

    /// Keep everything the mode changed. The cell is an app preference and goes
    /// straight to the settings; the zero point and the guides belong to the
    /// picture, so they land in ONE undoable edit — which is what makes Clear
    /// Guides one step of undo rather than one per guide.
    func commitGridAdjustment() {
        guard let session = gridAdjustment else { return }
        isGridCellSizesPresented = false
        gridAdjustment = nil
        canvasGrid = session.committedSettings
        let origin = session.committedOrigin
        let guides = session.committedGuides
        perform(announcing: false) { document in
            document.gridOrigin = origin
            document.guides = guides
        }
    }

    func cancelGridAdjustment() {
        guard let session = gridAdjustment else { return }
        // \u{238B} takes one thing at a time, innermost first. With the sizes open
        // on the mode's own bar it closes those and the mode stays: pressing
        // escape to shut a popover and losing every guide you had pinned is
        // the kind of thing nobody presses escape a second time after.
        if isGridCellSizesPresented {
            isGridCellSizesPresented = false
            return
        }
        gridAdjustment = nil
        canvasGrid = session.cancelledSettings
        // The document was never touched, so there is nothing to put back and
        // no undo step to spend putting it.
    }

    /// Tells a running guide a sheet has just come up. Only the change from
    /// shut to open is an event: a sheet that is still open is not something
    /// the person did again.
    func noteDialogOpened(_ dialog: TutorialAnchor.Dialog, was: Bool, now: Bool) {
        guard now, !was else { return }
        TutorialController.shared.note(.dialogOpened(dialog), from: self)
    }

    func toggleCanvasGrid() { setCanvasGridVisible(!canvasGrid.isVisible) }

    /// Draw the grid, or stop drawing it. EVERY switch goes through here —
    /// \u{2318}', the View menu, the switch in the settings, the Canvas section — because
    /// switching it off has to take the grid's other controls with it.
    ///
    /// The cell button and the gear leave the tool bar the moment the lines do
    /// (`EditorChromeLayout.gridChipParts`). Two things were left holding onto
    /// a control that is no longer there: the sizes, which are a popover hung
    /// off the cell button, and adjust mode, which has taken the whole bar over
    /// to place a zero point on lines that are about to stop existing. So the
    /// sizes close and the mode is put back, in that order — the mode's own
    /// Escape closes the sizes first and stays, which is not what is wanted
    /// here. The SETTINGS stay open on purpose: the switch that was just
    /// pressed is in them.
    func setCanvasGridVisible(_ shown: Bool) {
        guard canvasGrid.isVisible != shown else { return }
        if !shown {
            isGridCellSizesPresented = false
            if isAdjustingGrid { cancelGridAdjustment() }
        }
        canvasGrid.isVisible = shown
        // A guide about drawing an icon waits for the lines, because a point
        // that sticks to them is the whole lesson.
        if shown { TutorialController.shared.note(.gridShown, from: self) }
    }

    func toggleSnapToGrid() { canvasGrid.snapsToGrid.toggle() }


    func setCanvasGridAxes(_ axes: CanvasGridAxes) { canvasGrid.axes = axes }

    /// Typing a spacing switches the grid ON: nobody sets a number for a grid
    /// they cannot see.
    func setCanvasGridSpacing(_ spacing: CGFloat) {
        canvasGrid.spacing = CanvasGridSettings.clamped(spacing: spacing)
        setCanvasGridVisible(true)
    }

    func setCanvasGridMajorEvery(_ every: Int) {
        canvasGrid.majorEvery = CanvasGridSettings.clamped(majorEvery: every)
        setCanvasGridVisible(true)
    }
    /// The active editor tool. A tool that makes something hands back to
    /// `.select` with what it made picked (`finishCreating`, user request
    /// 2026-08-21), except Measure in Size and Gap, which stays in hand so the
    /// next click measures the next thing (`finishMeasuring`, 2026-10-11).
    private(set) var activeTool: Tool = .select
    /// The pending crop rect (document coords) while the crop tool is active.
    var cropRect: CGRect?
    /// Crop aspect lock; the crop rect always honors it.
    var cropAspect: CropAspect = .free
    /// When set, crop mode targets this layer (non-destructive content crop)
    /// instead of the whole document.
    private(set) var cropTargetLayerID: UUID?
    /// Styling for new annotations, set from the style popover. Persisted so
    /// the user's color/width survive relaunches.
    var annotationStyles: AnnotationStyles = EditorState.loadAnnotationStyles()
    /// The fade each kind of drawn thing was last left with, and the effects
    /// of the kinds `annotationStyles` does not cover (`RememberedLooks`).
    /// Persisted beside it, so the next arrow fades in the morning too.
    var rememberedLooks: RememberedLooks = EditorState.loadRememberedLooks()
    /// The hand the next arrow is drawn with (`HandMadeArrow.swift`). Fresh
    /// every launch and moved on after every arrow, so two arrows drawn one
    /// after the other never wobble alike; the drag preview and the arrow it
    /// lands as share it, so nothing changes on release.
    var nextArrowSeed: UInt32 = UInt32.random(in: 1...UInt32.max)
    /// Styling for new text blocks on a still, set from the font picker.
    /// Persisted like annotation styles. Read it through `textStyles`, which
    /// hands a document with time its title look instead.
    var stillTextStyles: TextStyles = EditorState.loadTextStyles()
    /// The text tool's type for titles on the open video, once anybody has set
    /// any; nil means a new title still wears `TitleLook`. Per document and
    /// never saved, because the look is sized to this one picture.
    var titleTextStyles: TextStyles?
    /// The measure tool's persisted memory: colors, thickness, label size, unit.
    /// One for the whole app (`MeasureMemory`), saved as it changes, so the next
    /// caliper in any window, this session or after a relaunch, starts where
    /// the last one left off.
    // strokeWidth is in LOGICAL pixels (rendered ×pixelScale) so a 1px sizer line
    // aligns with the image's pixel grid.
    var measureStyles: MeasureStyles {
        get { MeasureMemory.shared.styles }
        set { MeasureMemory.shared.styles = newValue }
    }
    /// The zoom callout tool's persisted memory: box or circle. The Zoom
    /// Callout Tool section sets it, drawing a callout reads it, and changing a
    /// picked callout's shape absorbs into it the way every other style edit
    /// absorbs into the tool that drew it.
    var calloutStyles: CalloutStyles = EditorState.loadCalloutStyles()
    /// Template content for a new caliper. The axis, feet, and head offset are
    /// set per placement, so mode/start/end/headOffset here are placeholders.
    var measureStyle: MeasureContent { measureStyles.content }
    /// Recently committed colors, SHARED across annotations/text/borders (13.2).
    /// Recorded on commit only (never on live preview) and persisted.
    var recentColors: RecentColors = EditorState.loadRecentColors()
    /// The text layer being re-edited inline. Hidden from renders while the
    /// canvas's editor overlay visually replaces it.
    var editingTextLayerID: UUID?
    /// The arrow whose caption is being edited inline. Its pill (not the
    /// arrow) is suppressed from renders while the editor overlay stands in.
    var editingCaptionLayerID: UUID?
    /// Bumped when the tool bar asks the open caption field to close while
    /// keeping the tool in hand (re-picking the active tool). The canvas owns
    /// the draft, so it answers by committing with `keepTool`.
    private(set) var captionCloseRequest = 0

    /// A layer whose words are being read because somebody double clicked
    /// them and wants to type in them the moment they arrive
    /// (`readTheWordsThenType`). Nil for a reading asked for any other way,
    /// which is every Turn into Text off a menu.
    var typeAfterReading: UUID?

    /// An ask for the canvas to open its inline field over a layer, from
    /// somewhere that is not a click on the canvas. The token is what makes it
    /// an EVENT rather than a state: the canvas opens the field once per new
    /// token and never re-opens one the person has since closed.
    struct TypeInLayerRequest: Equatable, Sendable {
        let layerID: UUID
        let token: Int
    }

    /// The most recent ask, or nil if there has never been one.
    private(set) var typeInLayer: TypeInLayerRequest?
    /// The last ask from Edit ▸ Transform for the picked layer's grips to
    /// switch mode (`EditorState+Reshape.swift`).
    var transformModeRequest: TransformModeRequest?
    var transformModeRequestCount = 0
    /// The words the tag under the selection shows for a moment after a reset
    /// (`EditorState+TransformReset`).
    var transformResetSaid: TransformResetSaid?
    /// The camera's perspective while a scrub or the perspective slider is in
    /// the hand (nil otherwise), so the pill and the grips follow it; and
    /// where the perspective popover hangs (the pill's frame, nil closed).
    /// `PerspectivePopover.swift`.
    var cameraPerspectivePreview: Double?
    var perspectivePopoverAnchor: CGRect?
    private var typeInLayerCount = 0

    /// Asks the canvas to put the caret in this layer's words.
    func askToTypeIn(_ id: UUID) {
        typeInLayerCount += 1
        typeInLayer = TypeInLayerRequest(layerID: id, token: typeInLayerCount)
    }
    /// The layer targeted by click-to-select / drag-to-move. Nil = none.
    /// Any change to the primary selection dissolves a marquee multi-selection —
    /// the two never coexist.
    ///
    /// Every store this touches is written ONLY when it actually changes.
    /// `@Observable` tells the views about a write whether or not the value
    /// moved, and a click that set five unchanged properties re-ran every
    /// section of the inspector that reads any of them (measured 2026-09-03:
    /// part of a 40-60ms main-thread stall per click).
    ///
    /// Read anywhere but inside `readingThePickNow`, what is watched is
    /// `latePickRevision`: the value is always the live one, and a view is
    /// told it moved in the same pass, or while a video plays a little later
    /// (`tellOfThePick`).
    var selectedLayerID: UUID? {
        get {
            switch Self.pickReader {
            case .now: return pickInHand
            case .timeline: _ = timelinePickRevision
            case .panel: _ = panelPickRevision
            case .everyoneElse: _ = latePickRevision
            case .look: _ = lookPickRevision
            }
            return _pickInHand
        }
        set { pickInHand = newValue }
    }
    /// Where `selectedLayerID` is kept.
    private var pickInHand: UUID? {
        didSet {
            tellOfThePick(movedFrom: oldValue)
            if oldValue != selectedLayerID {
                notePickMoved(from: oldValue, to: selectedLayerID)
                if !multiSelectedLayerIDs.isEmpty { multiSelectedLayerIDs = [] }
                // Picking something else is another operation: the transform
                // values were about the layer that was in hand.
                if transformBar != nil { transformBar = nil }
                // A piece belongs to the clip it was picked on. Picking
                // something else lets it go, so ⌫ can never throw away a piece
                // of a clip nobody is looking at (`EditorState+ClipBar`).
                if pickedPieceShown != nil || piecePickOwed != nil { selectedClipPieceIndex = nil }
                // ...and so does a cut, for the same reason.
                if selectedClipCutIndex != nil { selectedClipCutIndex = nil }
                // ...and so does a cut between two clips.
                if selectedLayerID != nil, selectedEditPoint != nil { selectedEditPoint = nil }
                // ...and so does a zoom on another clip.
                if let zoom = selectedZoom, zoom.layerID != selectedLayerID { selectedZoom = nil }
                // ...and so do pieces a box picked and a picked gap
                // (`EditorState+TrackRange`). A range on some tracks stays:
                // a range and a pick are two things in hand at once, and the
                // range then acts on the pick (`EditorState+RangeSection`).
                if selectedLayerID != nil { letGoOfTimelinePicks(keepingRange: true) }
                // ...and so do tracks picked on their headers: a track left
                // picked under a clip would come back into hand the moment
                // the clip went, and a second ⌫ would take a track nobody was
                // looking at (`EditorState+Tracks`). What picks a track sets
                // it after the layer.
                if !selectedTrackIDs.isEmpty { selectedTrackIDs = [] }
                // ...and so do keys picked on another layer's lanes, so ⌫ can
                // never throw away keys nobody is looking at.
                if let keys = keySelection, keys.layerID != selectedLayerID { keySelection = nil }
                if let line = soundLinePick, line.layerID != selectedLayerID { soundLinePick = nil }
                // The chip that says what a path's points do belongs to the
                // path that was picked; the canvas lets those points go at the
                // same moment (`CanvasNSView.selectedLayerID`), so the line
                // goes back to its opening one rather than talking about a
                // point nobody has picked.
                if pathEditHint != nil { pathEditHint = nil }
                // A pivot waiting to be put down belongs to the turn that was
                // picked: the next press must not move another layer's.
                if motionPivotPlacement != nil { endPlacingMotionPivot() }
                // ...and so does the line saying a shape had just become one:
                // it is about the layer that was turned, not the next one.
                if turnedIntoPathNotice != nil { turnedIntoPathNotice = nil }
                // A fresh primary selection is what the next shift-click in
                // a list ranges from, wherever it came from (canvas, panel,
                // a new layer).
                rowSelection = ListSelection(selected: selectedLayerID.map { [$0] } ?? [],
                                             anchor: selectedLayerID)
                // The list agrees with the canvas: double clicking into a
                // group on the canvas opens the groups above it in the panel,
                // so the row that is selected is a row you can see.
                if let selectedLayerID { revealInLayersList(selectedLayerID) }
                // Which layers are picked is part of the step the stack is
                // about to push, so it follows the outline into History the
                // same way. It is never a step of its OWN: clicking a row must
                // not cost a press of ⌘Z (`SelectionSnapshot`). Noted rather
                // than handed over — see `noteSelectionForHistory`.
                noteSelectionForHistory()
                // A guide step waiting on "pick a layer" moves on here, from
                // the row or from the canvas, because both land in this one
                // place (`TutorialController`).
                if selectedLayerID != nil {
                    TutorialController.shared.note(.layerSelected, from: self)
                }
                // Which icon the previews strip is speaking for, re-decided
                // here rather than in its own body: a view cannot remember
                // anything while SwiftUI is reading it.
                noteIconPreviewFocus()
                // A picked clip's Source ghost can lengthen the ruler.
                noteTheRulerGhost()
            }
            // Selecting anything (or explicitly deselecting) drops the Canvas
            // pseudo-selection; selectCanvas() re-raises the flag afterwards.
            if isCanvasSelected { isCanvasSelected = false }
            // ...and drops the Library tile, for the same reason: one thing is
            // selected in this window at a time, wherever it was picked.
            // selectLibraryItem() re-raises it afterwards.
            if selectedLibraryItemID != nil { selectedLibraryItemID = nil }
            // A half-typed style name belongs to the row that opened it, and
            // that row is gone (Next, `next-styles`).
            if colorStyleNaming != nil { colorStyleNaming = nil }
            if isNamingTextStyle { isNamingTextStyle = false }
            if namingEffectStyleRow != nil { namingEffectStyleRow = nil }
            if namingSavedStrokeRow != nil { namingSavedStrokeRow = nil }
            // ...and so does a folded effect: the Effects list is about to be
            // some other shape's.
            forgetEffectFolds()
        }
    }
    /// The "Canvas" pseudo-layer selection: no layer is selected, the canvas
    /// boundary shows resize handles, and the inspector offers W/H. Mutually
    /// exclusive with any layer selection.
    private(set) var isCanvasSelected = false
    /// The marquee's rubber-band multi-selection (two or more layers). REAL
    /// state, not derived from the selection rect — so panel operations like
    /// hiding a member (which would make it fail a rect containment check)
    /// don't silently drop it from the selection.
    var multiSelectedLayerIDs: Set<UUID> = [] {
        didSet {
            // Whatever the selection just gained, asked for in one go: a
            // band that catches ten layers is one "show me these", and the
            // list answers by moving as little as it can, which is usually not
            // at all because one of them is already under your eyes.
            let gained = multiSelectedLayerIDs.subtracting(oldValue)
            if !gained.isEmpty { revealInLayersList(gained) }
            if multiSelectedLayerIDs != oldValue, transformBar != nil { transformBar = nil }
            if multiSelectedLayerIDs != oldValue { noteTheRulerGhost() }
            if !multiSelectedLayerIDs.isEmpty { letGoOfTimelinePicks(keepingRange: true) }
            if !multiSelectedLayerIDs.isEmpty, !selectedTrackIDs.isEmpty { selectedTrackIDs = [] }
            if !multiSelectedLayerIDs.isEmpty, selectedLibraryItemID != nil { selectedLibraryItemID = nil }
            // A half-typed style name belongs to the layers that were picked
            // when the field opened, and those are not the layers any more
            // (Next, `next-styles`).
            if multiSelectedLayerIDs != oldValue {
                // The line a join or a close left behind is about the layers
                // that were picked when it ran, so picking a different handful
                // takes it down, exactly as changing the single pick does.
                if turnedIntoPathNotice != nil { turnedIntoPathNotice = nil }
                colorStyleNaming = nil
                isNamingTextStyle = false
                namingEffectStyleRow = nil
                namingSavedStrokeRow = nil
                forgetEffectFolds()
                noteSelectionForHistory()
                // A guide step waiting on "pick a layer" moves on here as well
                // as at `selectedLayerID`. A rubber band round two layers puts
                // them HERE and leaves the single selection alone, so a step
                // that says "drag a box round both of them" would have watched
                // somebody do exactly that and not moved (measured on the probe
                // on 2026-09-13, where the panel read "2 layers" and the card
                // still said 2 of 6).
                if !multiSelectedLayerIDs.isEmpty {
                    TutorialController.shared.note(.layerSelected, from: self)
                }
            }
        }
    }
    /// The Library tile that is picked, by `LibraryEntry.id` (Next,
    /// `next-library`). It shares the layer selection's rule rather than
    /// running beside it: picking a tile clears the layer and canvas
    /// selection, and picking anything on the canvas or in the layers list
    /// clears the tile. So the inspector always describes exactly one thing.
    var selectedLibraryItemID: String? {
        didSet {
            if selectedLibraryItemID != oldValue { panelFollowsThePick() }
        }
    }
    /// The Library tile the dock is describing: the pick, a run loop pass
    /// behind it. Read it for whether the tile's section is in the dock; read
    /// the pick for everything else.
    ///
    /// Opening or closing that section is about 35ms of layout, and sharing a
    /// frame with it held the tile's own highlight up by that much
    /// (`library-tile-click-latency-walk`, 2026-10-10). So the tile lights up
    /// in the frame the click lands in and the dock catches up in the next.
    /// Moving the pick from tile to tile clears it on the way (picking clears
    /// the layer selection, which lets go of the tile), and following a pass
    /// behind means that dip never reaches the dock either.
    private(set) var panelLibraryItemID: String?
    @ObservationIgnored private var panelFollowPending = false

    private func panelFollowsThePick() {
        // No window, no frame to keep clear: tests and offscreen renders see
        // the dock agree with the pick at once.
        guard hostWindow != nil else {
            panelLibraryItemID = selectedLibraryItemID
            return
        }
        guard !panelFollowPending else { return }
        panelFollowPending = true
        Task { @MainActor [weak self] in
            await NextRunLoopPass.start()
            guard let self else { return }
            panelFollowPending = false
            if panelLibraryItemID != selectedLibraryItemID { panelLibraryItemID = selectedLibraryItemID }
        }
    }
    /// Which version each component's Library tile is set to place, by
    /// component id (Next, `next-components`). A component that holds a normal
    /// and a disabled drawing can hand you either one straight off the shelf,
    /// and the tile shows the one it would place.
    ///
    /// Deliberately NOT in the document: which version you are placing right
    /// now is a state of the tool, like the tool in your hand, and saving it
    /// would make two people open the same file set to different shelves. Read
    /// it through `shelfComponentVersion(of:)`, which falls back to the first
    /// version when the chosen one has since been deleted.
    var shelfComponentVersionChoice: [UUID: UUID] = [:]
    /// Row-click bookkeeping for the Layers and Measurements lists: the anchor
    /// a shift-click ranges from and the rows the last shift-click swept in.
    /// The selection itself lives in `selectedLayerID` /
    /// `multiSelectedLayerIDs`; this only remembers how the list got there,
    /// and is re-seeded from those stores before every click.
    var rowSelection = ListSelection()
    /// Frame overrides while a move drag is in flight — rendered as a preview,
    /// committed to history only on mouse-up. In CANVAS coordinates, which is
    /// the space the canvas drags in; for a layer sitting loose on the canvas
    /// that is the frame it stores, which is why nothing about a document
    /// without groups changes. Usually one layer; a multi-selection dragged on
    /// the canvas puts every layer it carries in here at once, so the numbers
    /// in the inspector track all of them rather than just one.
    var previewMoves: [UUID: CGRect] = [:]
    /// Alignment guides as they read right now, while one is being dragged or
    /// stretched: measured again on every move, so the Measurements row and
    /// the inspector say what the canvas chip says instead of the verdict
    /// from before the drag. Empty once the edit lands (`perform`) or is
    /// called off.
    var liveGuideLayers: [UUID: Layer] = [:]
    /// The setting a lens's slider is being pulled to right now (Next,
    /// `next-lens`), committed to history only when the slider is let go.
    /// It cannot ride in `previewMoves` because a blur strength is not a box:
    /// the canvas and the panel both read it from here while a pull is live, so
    /// the picture follows your finger and one pull is one step to undo.
    var lensAmountPreview: (id: UUID, amount: CGFloat)?
    /// Where that pull started, so the undo step spans the whole of it.
    var lensAmountBeforeDrag: CGFloat?
    /// A picked spotlight's settings while one of its sliders is under a
    /// finger (Dim, Blur or Feather), committed as one undo step on release,
    /// the same bargain the lens's own slider strikes.
    var spotlightPreview: (id: UUID, content: LensContent)?
    /// The band tint a picked callout's Fill opacity slider is being pulled to
    /// right now, committed to history only when the slider is let go.
    var calloutFillPreview: (id: UUID, opacity: CGFloat)?

    /// The pivot under the hand while the crosshair on the canvas is being
    /// dragged (`next-motion`). Kept out of the document so the whole drag is
    /// one step to undo rather than forty.
    var motionPivotPreview: (motionID: UUID, pivot: MotionPivot)?

    /// The turn whose pivot the next press on the canvas puts down, between
    /// choosing Somewhere else (or Y, or the move button) and that press. Nil
    /// the rest of the time (`EditorState+Motion`).
    var motionPivotPlacement: UUID?
    @ObservationIgnored var motionPivotPlacementEscape: Any?

    /// The curve of your own each stretch between two keys was last on, kept
    /// when a named one was picked over it, so the Curve dropdown's Custom can
    /// put it back (`CustomChoice`, `EditorState+BetweenKeys`). Keyed by the
    /// motion and the stretch's place in it; it lasts as long as the window.
    var ownStretchCurves: [String: CustomChoice<EasingCurve>] = [:]

    /// The middle of a motion path under the hand while its handle on the
    /// canvas is being dragged (`EditorState+MotionPath`). Kept out of the
    /// document for the pivot's reason: the whole bend is one step to undo.
    var motionPathPreview: MotionPathBendPreview?

    /// The colour under the hand while a motion's From or To is being chosen
    /// in the picker (`next-motion`). Kept out of the document for the reason
    /// the pivot drag is: sliding the hue wheel would otherwise write one undo
    /// step per frame. The swatch, the row's summary and the canvas all read
    /// it, so the picture follows the pull and the whole pick is one step.
    var motionValuePreview: (motionID: UUID, isFrom: Bool, value: MotionValue)?
    /// A lit key diamond was clicked on a value with more than one key, and
    /// the panel is asking whether to lose them (`EditorState+PropertyKeys`).
    var keyStopQuestion: KeyedProperty?
    /// The value last keyed, typed or stepped through, which the timeline
    /// bar's readout names ("Playhead Opacity 100% @ 4.12s", `video.html`).
    var activeKeyProperty: KeyedProperty?
    /// The curve a NEW key is given: the timeline bar's Easing dropdown
    /// (`video.html`, `#easeSel`). Kept between launches, like Premiere's own
    /// default keyframe interpolation.
    var newKeyEase: KeyEase = EditorState.newKeyEaseDefault {
        didSet { UserDefaults.standard.set(newKeyEase.rawValue, forKey: Self.newKeyEaseKey) }
    }
    static let newKeyEaseKey = "next.video.newKeyEase"
    static var newKeyEaseDefault: KeyEase {
        UserDefaults.standard.string(forKey: newKeyEaseKey).flatMap(KeyEase.init(rawValue:)) ?? .easeInAndOut
    }

    // MARK: Motion (`next-motion`)

    /// How far into one cycle of the loop the canvas is drawing, in
    /// milliseconds. Nought is the picture AS DRAWN, which is what you edit
    /// against: a canvas showing a layer somewhere other than where the
    /// document says it is would be a canvas you cannot drag anything on.
    var motionPlayheadMS: Int = 0
    /// A hand on a keyed picture's repeats mark (`EditorState+PictureKeys`).
    var keyLapDrag: KeyLapDrag?
    /// Whether the preview is running. The play button on the Motion header
    /// answers for this, and so does adding or changing a motion, because the
    /// answer to "did that do anything" should be on screen without being
    /// asked for.
    var isMotionPlaying = false
    /// The frame loop while the preview runs. Cancelled the moment the preview
    /// stops, the document closes, or everything has finished moving: a clock
    /// left running on a picture nobody is watching is a core spent on nothing.
    @ObservationIgnored var motionTask: Task<Void, Never>?
    /// When the running preview started, so the playhead is real time rather
    /// than a count of frames that drifts whenever one is dropped.
    @ObservationIgnored var motionStartedAt: Date?
    /// How fast the preview runs (`MotionSpeed.swift`). One rate for the whole
    /// window, because everything moving reads the one playhead: slow the clock
    /// and the LAG between two parts slows by the same factor, which is the
    /// only way ninety milliseconds can be judged at all. Not in the document
    /// and not remembered: how fast you watched something is not part of it.
    var motionSpeed: MotionSpeed = .full

    // MARK: The timing strip (`next-motion-strip`)

    /// Whether the strip across the bottom is open (`EditorState+MotionStrip`).
    /// Kept apart from whether there IS one: a document with nothing moving
    /// shows no strip whatever this says, and putting one away stays put for
    /// the next document that has something moving in it.
    ///
    /// Two strips, two states. An icon's timing strip is one remembered switch.
    /// A recording's timeline shows its tracks exactly while the window is in
    /// Edit mode (`ViewEditMode`), so a trim or a reframe that brings "the
    /// strip" up switches a recording to Edit, and every reader and writer
    /// goes through this one name.
    ///
    /// In Edit the tracks can also be closed from the transport's timeline
    /// toggle (`TimelineToggle`), which keeps the window in Edit.
    var isMotionStripOpen: Bool {
        get {
            documentHasTime ? TimelineToggle.isOn(mode: viewEditMode, tracksShown: timelineTracksShown)
                : isTimingStripOpen
        }
        set {
            if documentHasTime {
                if newValue {
                    setViewEditMode(.edit)
                    setTimelineTracksShown(true)
                } else {
                    setViewEditMode(.view)
                }
            } else {
                isTimingStripOpen = newValue
            }
        }
    }
    /// Whether a recording's tracks are up while the window is in Edit. Per
    /// window and never remembered, like the mode (`TimelineToggle`).
    private(set) var timelineTracksShown = true
    /// An icon's timing strip, open or put away.
    var isTimingStripOpen = EditorState.motionStripOpenDefault {
        didSet { UserDefaults.standard.set(isTimingStripOpen, forKey: Self.motionStripOpenKey) }
    }
    static let motionStripOpenKey = "motion.stripOpen"
    /// How tall the timeline dock's tracks area was dragged, or 0 for its
    /// own height (`TimelineDockHeight`).
    static let timelineHeightKey = "timeline.height"

    // MARK: View mode and Edit mode (`ViewEditMode`)

    /// What this window is set up for while it holds a document with time:
    /// a player, or the whole editor. Per window and never remembered: a
    /// recording opens in View every time, whatever the last one was left in.
    /// A picture ignores it (`isWatching`).
    private(set) var viewEditMode: ViewEditMode = .edit
    /// The window is trying the page rather than editing it (`ComponentPreview`,
    /// `EditorState+ComponentPreview`). Everything that folds away for View folds
    /// away for this too (`isWatching`).
    var isPreviewing = false
    /// All that has happened on the page in Preview. Read by the canvas's draw
    /// and written on every press, so observed by nobody: the note and the mode
    /// are what views read.
    @ObservationIgnored var previewSession = ComponentPreview()
    /// What the pill adds under the pointer, nil for nothing.
    var previewNote: String?
    /// Whether this picture has anything to preview, kept so the title bar
    /// reads a word that changes rarely rather than the whole document.
    var offersPreview = false
    /// How the window goes back when Preview ends.
    @ObservationIgnored var beforePreview: PreviewReturn?
    /// The layer picked when View put the handles away, handed back on Edit.
    @ObservationIgnored var pickedBeforeView: UUID?
    /// How far Edit mode has got arriving, a pass at a time: the ruler and
    /// the tool bar, the tracks' rows and the panel's sections each wait
    /// for their turn (`EditModeArrival`).
    /// Settled whenever nothing is arriving.
    private(set) var editArrival: EditModeArrival = .settled
    /// One pass on. Called by the editor view once the last stage has drawn,
    /// and by the stage itself if the view never does (`keepArriving`).
    /// `from` is the stage the caller saw: one that has already been left
    /// asks for nothing, so the two callers never move it on twice.
    func advanceEditArrival(animated: Bool = true, from stage: EditModeArrival? = nil) {
        if let stage, editArrival != stage { return }
        let at = editArrival
        guard let next = at.next else { return }
        if isWatching {
            // Behind View nothing is on screen to slide, and a pass while the
            // recording plays would cost the player a frame: wait for it to
            // stop.
            guard isEditorKeptBehindView else { return }
            if isDocumentPlaying {
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.buildBehindViewDelay) { [weak self] in
                    self?.advanceEditArrival(from: at)
                }
                return
            }
            editArrival = next
            keepArriving(after: next)
            return
        }
        // A piece still being built behind View when Cmd-2 came waits for the
        // slide to land, rather than landing in the middle of it.
        let slideLeft = editSlideLands.timeIntervalSinceNow
        if slideLeft > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + slideLeft) { [weak self] in
                self?.advanceEditArrival(from: at)
            }
            return
        }
        // On the same curve as the switch, so the tool bar that comes in
        // here slides up after the rest rather than appearing.
        if animated {
            withAnimation(.viewEditMode) { editArrival = next }
        } else {
            editArrival = next
        }
        keepArriving(after: next)
    }
    /// The editor view moves Edit's arrival on from
    /// `.onChange(of: editArrival)`, once each stage has drawn. About one
    /// recording in six opened straight into Edit, SwiftUI drew a stage and
    /// never ran that action, so the arrival stopped at the tracks' rows and
    /// the panel stayed empty, Show Library and all, until a pick
    /// (`animated-charts-walk`, 2026-11-19; a window shown as a person has it
    /// did the same). So a stage also asks for the next itself, two turns of
    /// the run loop later, by which time the view's ask has normally come;
    /// whichever comes second finds the stage already left (`from:`).
    private func keepArriving(after stage: EditModeArrival) {
        guard stage.next != nil, !stage.nextWaitsForTheSlide else { return }
        Task { @MainActor [weak self] in
            await NextRunLoopPass.start()
            await NextRunLoopPass.start()
            self?.advanceEditArrival(from: stage)
        }
    }
    /// Edit's pieces (the tool bar, the tracks, and the panel where
    /// `isInspectorKeptBehindView` says so) built and kept, out of sight,
    /// while the window is in View, so Cmd-2 has nothing left to build for
    /// them and they come in with the slide (`EditModeArrival`). False
    /// from a recording opening in View until the window has been still a
    /// moment; then the pieces arrive behind the player a pass at a time, and
    /// stay for as long as the window holds the recording.
    private(set) var isEditorKeptBehindView = false
    /// How long a recording that opened in View waits before Edit's pieces
    /// start to be built behind it (past the window's own opening), and how
    /// often a build that found the recording playing looks again.
    static let buildBehindViewDelay: Double = 0.6
    /// Edit's pieces kept behind View, hidden from accessibility. It follows
    /// the mode once the slide has landed rather than at the key: flipped
    /// in the key pass, it had every control in the panel and the tracks
    /// update itself before the slide's first frame.
    private(set) var editPiecesOutOfReach = false
    /// Edit's pieces kept behind View, no longer following the playhead
    /// (`AsleepBehindView`). They wake at the key, so the tracks are right by
    /// the slide's first frame, and fall asleep once the slide out has
    /// landed, so going back to View costs its first frame nothing.
    private(set) var editPiecesAsleep = false
    @ObservationIgnored private var outOfReachWait = 0
    private func putEditPiecesInReachOnceTheSlideLands() {
        outOfReachWait &+= 1
        let wait = outOfReachWait
        // Once the slide is drawn, not as its curve ends: coming within reach
        // has the panel, the tracks and the tool bar update themselves for
        // accessibility, a 15 to 27ms pass that held the slide's last frames
        // when it came at 0.25s (`ViewEditMode.landedSeconds`).
        DispatchQueue.main.asyncAfter(deadline: .now() + ViewEditMode.landedSeconds) { [weak self] in
            guard let self, self.outOfReachWait == wait else { return }
            let out = self.isWatching
            if self.editPiecesOutOfReach != out { self.editPiecesOutOfReach = out }
            if self.editPiecesAsleep != out { self.editPiecesAsleep = out }
        }
    }
    /// When the slide into Edit set off by the last switch lands.
    @ObservationIgnored private var editSlideLands = Date.distantPast
    /// How long until the slide into Edit lands; 0 once it has.
    var secondsUntilTheSlideLands: Double { max(0, editSlideLands.timeIntervalSinceNow) }
    /// Counts the stages sent to wait for a slide, so one left over from an
    /// earlier switch (View, Edit and back inside a quarter second) never
    /// lands in a later one.
    @ObservationIgnored private var editArrivalWait = 0
    /// One pass on, once the slide the key pass set off has landed
    /// (`EditModeArrival.nextWaitsForTheSlide`). In View there is no slide:
    /// the window waits a moment after opening, then starts building Edit
    /// behind the player.
    func advanceEditArrivalOnceTheSlideLands() {
        editArrivalWait &+= 1
        let wait = editArrivalWait
        let delay = isWatching ? Self.buildBehindViewDelay : ViewEditMode.landedSeconds
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.editArrivalWait == wait, self.editArrival.nextWaitsForTheSlide else { return }
            if self.isWatching, !self.isEditorKeptBehindView {
                // This pass mounts what the key pass would have (the panel's
                // empty body, the dock's bar), out of sight; the next one
                // goes on from there.
                self.isEditorKeptBehindView = true
                DispatchQueue.main.async { [weak self] in self?.advanceEditArrival() }
                return
            }
            self.advanceEditArrival()
        }
    }
    /// A walk that says the tracks are open (`setup.timelineOpen`) opens
    /// every recording in Edit, as a person who goes straight to editing does.
    static var walkOpensRecordingsInEdit = false

    /// What a recording's timeline opens at: twice its length, with room
    /// after the end (`TimelineZoom.opening`). A walk opens it at Fit unless
    /// it says `setup.timelineRoom`, because nearly every walk clicks at
    /// window points measured with the recording across the whole lane.
    static var openingTimelineZoom: TimelineZoom {
        #if PHOTONZ_PLAYTEST
        if PlaytestHarness.isDrivingAWalk, !walkOpensTimelinesWithRoom { return .fit }
        #endif
        return .opening
    }
    #if PHOTONZ_PLAYTEST
    static var walkOpensTimelinesWithRoom = false
    #endif

    /// The window is a player right now: no tool bar, no tracks, no panel, no
    /// handles. Everything that folds away in View reads this one answer.
    /// Preview reads the same: it is the same window with the same things gone.
    var isWatching: Bool { (documentHasTime && viewEditMode == .view) || isPreviewing }

    /// Switch between View and Edit. The picture refits to the room it now
    /// has, because in View it has the whole window and in Edit it shares it.
    func setViewEditMode(_ mode: ViewEditMode) {
        guard mode != viewEditMode else { return }
        if mode == .view {
            // The handles go with everything else. What was picked is kept
            // for Edit, which hands it back.
            pickedBeforeView = selectedLayerID
            if selectedLayerID != nil { selectedLayerID = nil }
            if timelineTool != .select { timelineTool = .select }
            if isTimelineBlade { isTimelineBlade = false }
            if activeTool != .select { setTool(.select) }
            takeTimelineKeyboard()
        }
        // The editor comes in over a few passes, not all in this one: on a
        // five minute captioned recording building it here held the window
        // for about 190ms before the slide could start (`EditModeArrival`).
        // Built behind View already, it simply slides in; and leaving for
        // View keeps it, out of sight, for the next time.
        var startArriving = false
        arrivesFromOpening = false
        // Into Edit from View, the window is laid out as Edit once, here, and
        // the picture, the panel and the dock are slid home as layers
        // (`ViewEditSlide`). Back to View, and anything else, still animates
        // the layout itself.
        let slide = mode == .edit ? layeredSlideIntoEdit() : nil
        if viewEditSlide != nil || slide != nil {
            viewEditSlide = slide
            if let slide {
                viewEditSlideRun &+= 1
                viewEditSlideLayers.begin(slide, toolBarDrop: EditorChromeLayout.toolBarHiddenDrop)
                endViewEditSlide(run: viewEditSlideRun)
            } else {
                viewEditSlideLayers.cancel()
            }
        }
        if mode == .edit {
            editSlideLands = Date(timeIntervalSinceNow: ViewEditMode.landedSeconds)
            if editPiecesAsleep { editPiecesAsleep = false }
            let switching = EditModeArrival.switchingToEdit(hasTime: documentHasTime,
                                                            keptBehindView: isEditorKeptBehindView,
                                                            current: editArrival)
            if editArrival != switching.arrival { editArrival = switching.arrival }
            startArriving = switching.startsArriving
        } else if documentHasTime {
            isEditorKeptBehindView = true
        }
        if slide != nil {
            // Not animated, not even by an animation a view hangs on what
            // changes here: the layout jumps to Edit's in this one pass, and
            // Core Animation slides the pieces home from there
            // (`ViewEditSlideEffects`).
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                viewEditMode = mode
                refitForViewEditMode()
            }
        } else {
            withAnimation(.viewEditMode) {
                viewEditMode = mode
                refitForViewEditMode()
            }
        }
        if startArriving { advanceEditArrivalOnceTheSlideLands() }
        putEditPiecesInReachOnceTheSlideLands()
        if mode == .edit, let picked = pickedBeforeView {
            pickedBeforeView = nil
            if selectedLayerID == nil, document?.layer(id: picked) != nil { selectedLayerID = picked }
        }
    }

    /// The slide into Edit under way, drawn as layers: where View had the
    /// picture and the dock, so the editor view can draw Edit's back there
    /// and slide it home (`ViewEditSlideEffects`). Nil while nothing slides.
    private(set) var viewEditSlide: ViewEditSlide?
    /// Counts the slides, so one overtaken by another switch never ends the
    /// next.
    private(set) var viewEditSlideRun = 0
    /// Runs the slide on the layers of the pieces that move. Never observed:
    /// the slide is Core Animation's, and SwiftUI is not told about it.
    @ObservationIgnored let viewEditSlideLayers = ViewEditSlideLayers()

    /// The slide the key into Edit sets off as layers, or nil to animate the
    /// layout as before: a document with time in View (not Preview), whose
    /// tool bar and tracks are already built behind it, with a picture on
    /// screen to slide.
    private func layeredSlideIntoEdit() -> ViewEditSlide? {
        guard documentHasTime, viewEditMode == .view, !isPreviewing, isEditorKeptBehindView,
              let viewport, canvasViewSize.width > 0, canvasViewSize.height > 0 else { return nil }
        return ViewEditSlide(from: viewport, dockHeightFrom: timelineDockFrame.height)
    }

    /// Lets the slide go once it has landed, so the canvas is clipped to its
    /// frame again. One overtaken by a later switch is left to that one.
    private func endViewEditSlide(run: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + ViewEditSlide.seconds + 0.02) { [weak self] in
            guard let self, self.viewEditSlideRun == run, self.viewEditSlide != nil else { return }
            self.viewEditSlideLayers.finish()
            self.viewEditSlide = nil
        }
    }

    /// Lands a document that has just opened in its mode, at once rather
    /// than animated: the window should open already being what it is.
    func openInItsMode(_ document: PhotonzDocument, forAGuide: Bool = false) {
        forgetPreview()
        if viewEditSlide != nil { viewEditSlideLayers.cancel(); viewEditSlide = nil }
        pickedBeforeView = nil
        editArrival = .settled
        arrivesFromOpening = false
        isEditorKeptBehindView = false
        timelineTracksShown = true
        viewEditMode = Self.walkOpensRecordingsInEdit
            ? .edit : ViewEditMode.opening(document, forAGuide: forAGuide)
        outOfReachWait &+= 1
        editPiecesOutOfReach = viewEditMode == .view && document.hasTime
        editPiecesAsleep = editPiecesOutOfReach
        // Opening to watch: nothing of Edit is built yet, and it starts
        // being built behind the player once the window has settled.
        if viewEditMode == .view, document.hasTime {
            editArrival = .start
            advanceEditArrivalOnceTheSlideLands()
        } else if document.hasTime {
            // Opening straight into Edit, the window comes up with its canvas,
            // the dock's bar and the panel's frame, and the ruler with the
            // tool bar, the tracks' rows and the panel's sections follow a
            // pass each once it has drawn (`arriveAfterTheWindowDraws`).
            // Built in the one pass, the hour-long reference edit held the
            // main thread about 400ms before its window showed; with the
            // ruler and tool bar in it too, the 6 and 20 minute edits' first
            // pass was 110 to 140ms against 50 to 65 without (2026-11-16).
            editArrival = .start
            arrivesFromOpening = true
            // A window whose tracks are tucked away never builds the grid
            // that says it has drawn: the rest comes in regardless.
            for wait in [0.5, 1.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                    self?.arriveAfterTheWindowDraws()
                }
            }
        }
        // The timeline holds the keyboard from the moment it shows, so a
        // recording plays on L at once (`TimelineKeyboard`). Taken here, as
        // the document lands, rather than by the dock's key catcher as it
        // joins the window: changed there, in the middle of SwiftUI putting
        // the window's views in, it set off a whole update of the window
        // nested inside that one, about 36ms of the 20 minute edit's
        // opening (2026-11-16).
        if document.hasTime, !timelineHasKeyboard { timelineHasKeyboard = true }
    }

    /// Whether the arrival under way is a window that opened straight into
    /// Edit, which goes on from its first stage once the window has drawn
    /// rather than once a slide lands (`arriveAfterTheWindowDraws`).
    @ObservationIgnored private var arrivesFromOpening = false

    /// A window made to open a file, until the file has landed in it: it is
    /// laid out empty and out of sight first, and the file comes a turn later
    /// (`ImageEditorRootView`, `OpeningVeil`).
    @ObservationIgnored var awaitsAFile = false

    /// Called once the timeline's dock has been built in a window that
    /// opened straight into Edit: the ruler and the tool bar come in on a
    /// pass of their own, the rows on the next, and the panel's sections a
    /// pass each after them.
    func arriveAfterTheWindowDraws() {
        let from = editArrival
        guard !isWatching, from == .timeline || (from == .start && arrivesFromOpening) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { [weak self] in
            guard let self, !self.isWatching, self.editArrival == from else { return }
            // Opening, the tool bar is simply there when the window shows:
            // nothing slides, since nothing was on screen before.
            self.advanceEditArrival(animated: !(from == .start && self.arrivesFromOpening))
            if self.editArrival.next == nil { self.arrivesFromOpening = false }
        }
    }

    /// The picture fitted to the room it has in this mode: the whole canvas
    /// in View, clear of the floating tool bar in Edit.
    func refitForViewEditMode() {
        guard let current = viewport, canvasViewSize.width > 0, canvasViewSize.height > 0 else { return }
        viewport = fittedViewport(documentSize: current.documentSize, in: canvasViewSize)
        appPlaced(viewport, fitted: true)
    }

    /// E: whichever of the two this window is not in.
    func toggleViewEditMode() { setViewEditMode(viewEditMode.toggled) }

    /// The timeline toggle on the transport, and ⌥⌘T: the tracks closed or
    /// open in Edit, and from View, Edit with the tracks up (`TimelineToggle`).
    func pressTimelineToggle() {
        let after = TimelineToggle.pressed(mode: viewEditMode, tracksShown: timelineTracksShown)
        setViewEditMode(after.mode)
        setTimelineTracksShown(after.tracksShown)
    }

    /// The tracks up or down, with the same animation View and Edit use, and
    /// the picture refitted to the room it now has.
    private func setTimelineTracksShown(_ shown: Bool) {
        guard shown != timelineTracksShown else { return }
        withAnimation(.viewEditMode) {
            timelineTracksShown = shown
            refitForViewEditMode()
        }
    }

    /// Something started an edit while the window was a player: it becomes
    /// the editor, so the edit has somewhere to show.
    func switchToEditForAnEdit() {
        if isPreviewing { return leavePreview() }
        guard isWatching else { return }
        setViewEditMode(.edit)
    }

    /// Open the first time, because a strip that had to be found before it
    /// could be seen would be a surface nobody knows is there. Putting it away
    /// is remembered.
    static var motionStripOpenDefault: Bool {
        UserDefaults.standard.object(forKey: motionStripOpenKey) as? Bool ?? true
    }
    /// The bar under a hand on the strip: kept out of the document so the whole
    /// drag is one step to undo, and read by BOTH the strip and the Start and
    /// Over fields in the side column so the two can never disagree.
    var motionTimingDrag: MotionTimingDrag?
    /// One KEY on a bar under a hand, kept out of the document for the same
    /// reason: the whole drag is one step to undo
    /// (`EditorState+MotionStrip`).
    var motionStopDrag: MotionStopDragState?
    /// A title part's bar under a hand on the timeline, kept out of the
    /// document so the whole drag is one undo step
    /// (`EditorState+TitlePartBars`).
    var titlePartDrag: TitlePartDrag?
    /// A part's bar under a hand on the timeline (a part of a logo, a group or
    /// a component), kept out of the document so the whole drag is one undo
    /// step (`EditorState+TimelineChildRows`).
    var partBarDrag: PartBarDrag?
    /// The timeline's tracks as last worked out, and the document they were
    /// worked out from (`timelineTrackRows`). The dock asks for them three or
    /// four times per draw, and on a talk with 170 captions each asking laid
    /// every track out again.
    @ObservationIgnored var timelineTrackRowsMemo: (document: PhotonzDocument, picked: UUID?,
                                                     open: Set<UUID>, rows: [TimelineTrackRowModel])?
    /// What the timeline's busy lanes paint, read off the document once and
    /// kept until it changes (`TimelinePaintedFacts`).
    @ObservationIgnored let timelinePaintedFacts = TimelinePaintedFacts()
    /// How tall a sound's own lane stands in this window: video-audio.html's
    /// 84, or 72 once the window is 880 wide or narrower
    /// (`SoundLaneShape.height(windowWidth:)`). The editor sets it from the
    /// window's width; the rows are worked out again when it changes.
    var timelineSoundLaneHeight: CGFloat = SoundLaneShape.height {
        didSet { if oldValue != timelineSoundLaneHeight { timelineTrackRowsMemo = nil } }
    }
    /// How far the timeline is opened out, and which stretch of the document
    /// is on screen (`EditorState+TimelineZoom`). Not in the document: how you
    /// are looking at a recording is not part of the recording, so it is
    /// nobody's undo step and two windows on one document may be looking at
    /// different seconds of it.
    ///
    /// Kept as its two numbers, so a view that reads only how far in it is (a
    /// clip's bar, drawn from its own start) is not drawn again on every frame
    /// of a scroll along time, which moves only where it is.
    var timelineZoom: TimelineZoom {
        get { TimelineZoom(scale: timelineZoomScale, startMS: timelineZoomStartMS) }
        set {
            // A change of scale is a zoom, and the painting lanes paint only
            // the window until the next move along (`TimelinePaint.paintedMS`).
            let isZoom = TimelinePaint.isZoom(from: timelineZoom, to: newValue)
            // What the lanes painted at rest, read before this write moves
            // it, for a hold that begins here (`TimelineHeldPainting.paintedMS`).
            let painted = isZoom && timelineHeldPainting == nil && !timelinePaintsTheWindow
                ? (stretch: timelineDrawnMS, leftEdge: timelineLeftEdgeRangeMS) : nil
            if isZoom {
                if !timelinePaintsTheWindow { timelinePaintsTheWindow = true }
            } else if newValue.startMS != timelineZoomStartMS, timelinePaintsTheWindow {
                timelinePaintsTheWindow = false
            }
            holdTimelinePainting(to: newValue, isZoom: isZoom, atRest: painted)
            LatePictures.showAll()
            if newValue.scale != timelineZoomScale { timelineZoomScale = newValue.scale }
            if newValue.startMS != timelineZoomStartMS { timelineZoomStartMS = newValue.startMS }
            let stretch = TimelineDrawnStretch(windowStartMS: newValue.startMS,
                                               visibleMS: newValue.visibleMS(documentMS: timelineLengthForZoomMS),
                                               stepShare: timelineDrawnStepShare)
            if stretch != timelineDrawnStretch { timelineDrawnStretch = stretch }
            let window = newValue.clamped(documentMS: timelineLengthForZoomMS)
            let rows = TimelineSight.rows(windowStartMS: window.startMS,
                                          visibleMS: window.visibleMS(documentMS: timelineLengthForZoomMS))
            if rows != timelineRowsSight { timelineRowsSight = rows }
            if !timelineZoomKeepsItsChoice {
                timelineWholeRecordingScale = newValue.showsWholeDocument ? newValue.scale : nil
            }
            noteTimelineLaneFrame()
        }
    }
    /// The share of the length the person last left the timeline at, when it
    /// showed the whole recording (Fit or wider): a change of length glides
    /// to the same share of the new one (`noteTimelineLength`). Nil when they
    /// left it on a stretch. Windows the app writes for itself through a
    /// change of length keep it.
    @ObservationIgnored var timelineWholeRecordingScale: Double? = EditorState.openingTimelineZoom.scale
    @ObservationIgnored var timelineZoomKeepsItsChoice = false
    /// The length the zoom was last measured against; nil until the document
    /// in the window has been seen once.
    @ObservationIgnored var timelineZoomMeasuredMS: Double?
    /// The length held while the timeline glides to a new one
    /// (`TimelineZoomGlide`).
    var timelineZoomGlideHeldMS: Int?
    @ObservationIgnored var timelineZoomGlide: (glide: TimelineZoomGlide, task: Task<Void, Never>)?
    private(set) var timelineZoomScale: Double = EditorState.openingTimelineZoom.scale
    private(set) var timelineZoomStartMS: Double = 0
    /// Where the window stood the last time it had moved half its own width:
    /// what a clip's bar is cut down to, so a scroll redraws a bar only that
    /// often and slides it in between (`timelineDrawnMS`).
    private(set) var timelineDrawnStretch = TimelineDrawnStretch(windowStartMS: 0, visibleMS: 1)
    /// How far the window goes before the drawn stretch moves, as a share
    /// of itself: a whole window where the lanes' painting of four windows
    /// still fits in one picture (`TimelineDrawnStretch.stepShare`).
    private var timelineDrawnStepShare: Double {
        let scale = Double(hostWindow?.backingScaleFactor ?? 2)
        return TimelineDrawnStretch.stepShare(lanePixels: Double(timelineLaneWidth) * scale,
                                              marginPixels: Double(TimelinePaintedPicture.margin) * 2 * scale,
                                              widestPixels: Double(TimelinePaintedPicture.widestPixels))
    }
    /// Whether the window's last move was a zoom: a painting lane then
    /// paints only the window, since every frame of a zoom paints it again
    /// anyway, and goes back to the wide stretch at the next move along
    /// (`TimelinePaint.paintedMS`).
    private(set) var timelinePaintsTheWindow = false
    /// The window the painting lanes last painted at, while a zoom stretches
    /// that painting to the window rather than painting again
    /// (`TimelinePaint.stretch`), and where the left edge could reach then;
    /// nil when they paint at the window itself. Let go a moment after the
    /// zoom stops, so what rests on screen is always freshly painted.
    var timelineHeldPainting: TimelineHeldPainting?
    @ObservationIgnored var timelineHeldPaintingSettle: Task<Void, Never>?
    /// What the lanes lay out against while the timeline moves, which holds
    /// still for frames at a time, a group of lanes after another; at rest
    /// they lay out against the window (`TimelineLaneWaves`,
    /// `noteTimelineLaneFrame`).
    @ObservationIgnored var timelineLaneWaves = TimelineLaneWaves()
    /// What each group of lanes stands on, one each so only its own lanes
    /// are told.
    @ObservationIgnored let timelineLaneGroups = (0..<TimelineLaneWaves.groupCount).map { _ in TimelineLaneGroup() }
    @ObservationIgnored var timelineLaneGroupOf: [UUID: Int] = [:]
    /// What a lane at rest is laid out from (`timelineRestFrame`).
    private(set) var timelineRest = TimelineRest()
    /// The lanes at rest are laid out where the window is now.
    func restTimelineWhereItIs() {
        let now = TimelineRest(zoom: timelineZoom, paintsTheWindow: timelinePaintsTheWindow,
                               drawnStretch: timelineDrawnStretch)
        if now != timelineRest { timelineRest = now }
    }
    /// A zoom has come to rest: the lanes paint the drawn stretch again.
    func letTheZoomsPaintingRest() {
        if timelinePaintsTheWindow { timelinePaintsTheWindow = false }
    }
    /// Whether the timeline is scrolling or zooming, read without being
    /// watched: for what is being drawn now anyway.
    var timelineMovesNow: Bool { timelineLaneWaves.frame != nil }
    /// The window and the next two steps of a scroll at the rate it goes: what
    /// a lane's last picture has to hold to stand while a new one is laid.
    @ObservationIgnored var timelineSoonMS: ClosedRange<Double>?
    @ObservationIgnored var timelineLastWindowStartMS: Double?
    @ObservationIgnored var timelineLaneFrameSettle: Task<Void, Never>?
    /// What a row outside the lanes (a clip's Zoom lane) is culled by: a wide
    /// sight that holds still for windows of a scroll at a time
    /// (`TimelineSight.rows`). Nil until the window is first written, and
    /// nothing is culled then.
    private(set) var timelineRowsSight: TimelineSight?
    /// How tall the timeline's rows are: a pinch grows them with time, ⇧
    /// alone, ⌘-scroll too (`EditorState+TimelineZoom`). Beside the document
    /// like the zoom, never in it.
    var timelineRowZoom: TimelineRowZoom = .compact
    /// Which way the pinch in hand zooms, read off the two fingers
    /// (`TimelinePinchSteer`). Sixty touches a second go through it, and
    /// nothing is drawn from it, so it is not watched.
    @ObservationIgnored var timelinePinchSteer = TimelinePinchSteer()
    /// Where the tracks are scrolled to, which a row zoom moves so the row
    /// under the pointer stays under it, and the tracks' scroller drags.
    var timelineTracksScroll = ScrollPosition(edge: .top)
    /// A track a pick or a key just opened rows in, to be scrolled on screen
    /// once it is laid out (`revealOpenedTimelineRow`). Nothing is drawn from
    /// it, so it is not watched.
    @ObservationIgnored var timelineRowToReveal: TimelineRowToReveal?
    /// How far down the tracks are scrolled, how tall they are and how tall
    /// their view is: what the tracks' scroller draws, and what a row zoom
    /// measures the pointer against.
    var timelineTracksScrollGeometry = TimelineTracksScrollGeometry()
    /// What a tall edit's far rows have waiting to be done (`TimelineRowInSight`).
    @ObservationIgnored private(set) lazy var timelineRowChores: TimelineRowChores = {
        let chores = TimelineRowChores()
        chores.editor = self
        return chores
    }()
    /// When a frame landing while it plays last drew the canvas, and whether
    /// one waits to (`movieFrameLanded`).
    @ObservationIgnored var landingDrawnAt: CFTimeInterval = 0
    @ObservationIgnored var landingWaits = false
    /// Where the ruler and the whole dock are in the window. Written as they
    /// lay out; read by a walk that proves a zoom moved neither.
    @ObservationIgnored var timelineRulerFrame: CGRect = .zero
    @ObservationIgnored var timelineDockFrame: CGRect = .zero
    /// The write of how this file's timeline was left, held back until a
    /// pinch has settled (`rememberTimelineView`).
    @ObservationIgnored var timelineViewMemoryWrite: Task<Void, Never>?

    // MARK: Time in the document (`docs/design/video.md`)

    /// Where the playhead is, in milliseconds from the document's first frame.
    ///
    /// Only means anything in a document that HAS time. In every other
    /// document it stays at nought and nothing reads it, which is what makes
    /// all of this free for a screenshot.
    ///
    /// Read while the menu bar's commands are being built, it is not watched
    /// (`EditorState+MenuPlayhead`): the menu would otherwise be built again on
    /// every frame of playback, and the bar flickered with it.
    var documentTimeMS: Int {
        get {
            if !Self.readingForTheMenu, !Self.readingAMenuOnTheTimeline, !Self.readingForThePanel {
                access(keyPath: \.documentTimeMS)
            }
            return storedDocumentTimeMS
        }
        set {
            let oldValue = storedDocumentTimeMS
            guard newValue != oldValue else { return }
            withMutation(keyPath: \.documentTimeMS) { storedDocumentTimeMS = newValue }
            // Framing a zoom is done at one moment: the playhead moving on, by
            // a scrub, a key or playing, puts the picture back to what the
            // zoom shows there (`EditorState+Zoom`).
            if zoomFraming { zoomFraming = false }
        }
    }
    @ObservationIgnored private var storedDocumentTimeMS = 0
    /// The playhead read without being watched, for something that asks for
    /// it when it needs it rather than being built again whenever it moves
    /// (the canvas, `CanvasView.documentTimeMS`).
    var documentTimeMSUnwatched: Int { storedDocumentTimeMS }
    /// The canvas's way of putting a playing frame straight up
    /// (`showPlayingPicture`), handed over when the canvas is made.
    @ObservationIgnored var playingPictures: ((CGImage, IOSurfaceRef?, PhotonzDocument?) -> Bool)?
    /// The picture on the canvas went up without SwiftUI being told
    /// (`showPlayingPicture`), so it is told once play stops or the hand lets
    /// go (`catchUpOnQuietPictures`).
    @ObservationIgnored private var pictureShownQuietly = false
    /// What the menu bar shows that depends on the playhead, written only when
    /// one of those answers changes (`EditorState+MenuPlayhead`).
    var menuPlayhead = MenuPlayhead()
    @ObservationIgnored var watchesMenuPlayhead = false
    /// The same for the panel's Time section: the clip, piece, cut and speed
    /// stop it is talking about, written only when one of them changes
    /// (`EditorState+PanelPlayhead`).
    var panelPlayhead = PanelPlayhead()
    /// The key diamond and Add Key's answers, beside it (`PanelKeyPlayhead`).
    var panelKeyPlayhead = PanelKeyPlayhead()
    @ObservationIgnored var watchesPanelPlayhead = false
    /// What the menu bar watches instead of the document while its body is
    /// built, moving on in the pass after the document does
    /// (`noteWhatTheMenuSees`).
    var menuDocumentRevision = 0
    @ObservationIgnored var menuDocumentCatchUpAsked = false
    /// Whether the document is playing.
    var isDocumentPlaying = false {
        didSet {
            // The panel's pieces that waited for play to stop land now
            // (`PanelPlayHold`).
            if oldValue, !isDocumentPlaying { panelPiecesMayLand.send() }
        }
    }
    /// The pointer is over the right hand panel, as its hover last said.
    @ObservationIgnored private(set) var pointerInPanel = false
    /// Said when the pieces a pick brought in may land after waiting for play
    /// to stop; the panel hears it and asks for its next catch-up
    /// (`InspectorPanel.catchUp`). The panel subscribes rather than leaving a
    /// closure here: a closure made in its body holds this editor, and every
    /// closed window's editor stayed in memory with its pictures that way
    /// (2026-11-23, `closed-windows-give-their-memory-back-walk`).
    @ObservationIgnored let panelPiecesMayLand = PassthroughSubject<Void, Never>()
    /// Whether a section or a set of rows the panel owes waits for play to
    /// stop (`PanelPlayHold`). Read where pieces are let in, never in a body.
    var panelPiecesWait: Bool {
        Experiments.shared.panelWaitsForPlayToStopEnabled
            && PanelPlayHold.waits(hasTime: documentHasTime, playing: isDocumentPlaying,
                                   pointerInPanel: pointerInPanel)
    }
    /// The pointer came into the panel or left it. Coming in while a video
    /// plays brings in what waited: somebody at the panel has come to use it.
    func notePointerInPanel(_ inside: Bool) {
        guard inside != pointerInPanel else { return }
        pointerInPanel = inside
        if inside, isDocumentPlaying { panelPiecesMayLand.send() }
    }
    /// True while this window holds a recording opened the moment it was
    /// stopped, whose file macOS is still closing: it shows the frame the
    /// recording ended on, and Play waits for the file
    /// (`EditorState+ClosingRecording`).
    var recordingStillLanding = false
    /// Play was pressed while the file was still landing: it starts the moment
    /// the file is there.
    var playWhenLanded = false
    /// Where the playhead waited while the file landed, so landing can tell
    /// whether anybody moved it.
    @ObservationIgnored var closingRecordingWaitingMS: Int?
    /// What the transport's play button shows: playing, or about to.
    var showsDocumentPlaying: Bool { isDocumentPlaying || playWhenLanded }
    /// Where a Play In to Out stops: the Out. Nil for plain play, which runs
    /// to the end.
    @ObservationIgnored var documentPlaybackStopMS: Int?
    /// How loud this window is listening: the speaker and the slider on the
    /// transport. How you are LISTENING, not part of the document, so it is
    /// not saved, not an undo step, and never reaches an export. The level is
    /// the person's, carried to every recording they open
    /// (`playerVolumeLevelKey`); a mute belongs to this window.
    var playerVolume = PlayerVolume(level: EditorState.rememberedPlayerLevel)
    /// Whether this window's sound is turned off at the speaker.
    var isDocumentMuted: Bool { playerVolume.isMuted }
    static let playerVolumeLevelKey = "player.volumeLevel"
    static var rememberedPlayerLevel: Double {
        UserDefaults.standard.object(forKey: playerVolumeLevelKey) as? Double ?? 1
    }
    /// The clock while it plays. Cancelled the moment it stops or the window
    /// closes: a timer left running on a picture nobody is watching is a core
    /// spent on nothing.
    @ObservationIgnored var documentPlaybackTask: Task<Void, Never>?
    /// When playing started and where the playhead was then, so the playhead
    /// is real time rather than a count of frames that drifts when one is
    /// dropped.
    @ObservationIgnored var documentPlaybackStartedAt: Date?
    @ObservationIgnored var documentPlaybackStartedAtMS: Int = 0
    /// A clock starting from rest is waiting for its first frames
    /// (`preRollWithSound`): the sound starts when it does, not before.
    @ObservationIgnored var documentClockWaiting = false
    /// The clock is past any wait for its first frames and stepping on its
    /// beat: every step calls `documentMomentChanged`, which draws the
    /// document as it is then (`clockDrawsTheNextMoment`).
    @ObservationIgnored var documentClockStepping = false
    /// Until when a clock that has just started, or is about to, may leave a
    /// clip out rather than draw it from another time (`startGoesWithout`).
    @ObservationIgnored var startGoesWithoutUntil = 0.0
    /// A hand is on the playhead: between `beginPlayheadDrag` and
    /// `endPlayheadDrag` (`EditorState+Time`).
    @ObservationIgnored var playheadInHand = false
    /// Which way the playhead last moved and how far one move took it, so
    /// frames are read ahead in the direction it is going and a frame still
    /// being read is stood in for from the side it came from.
    @ObservationIgnored var playheadTravel: MovieFramesInHand.Travel = .forward
    @ObservationIgnored var playheadStrideMS = MovieRef.frameStepMS
    /// How fast a hand on the playhead is moving it, which decides whether the
    /// frames it crosses are read a stretch at a time or one glimpse at a
    /// time (`MovieSweep.glimpses`).
    @ObservationIgnored var playheadPace = MovieSweep.HandPace()
    /// A hand on the playhead that has held still for `MovieSweep.settleMS`,
    /// which is when the frame under it is read sharp; and the wait that
    /// decides it, started again by every move (`EditorState+Time`).
    @ObservationIgnored var playheadSettled = true
    @ObservationIgnored var playheadSettleTask: Task<Void, Never>?
    /// The display's refresh, which paces the picture while a hand scrubs:
    /// at most one new picture asked for per refresh, however fast the moves
    /// come (`DisplayFrames`).
    @ObservationIgnored var scrubFrames: DisplayFrames?
    /// When a hand on the playhead asks for a picture, and which picture
    /// asked for is up (`ScrubPictureAsks`): each one is numbered as it is
    /// asked for and the number comes back with it as its render's tag.
    @ObservationIgnored var scrubAsks = ScrubPictureAsks()
    /// How fast, and which way, it is playing: 1 for Space and the Play
    /// button, anything on J and L's ladder for a shuttle, negative backwards
    /// (`EditorState+TimelineKeys`).
    var documentPlaybackRate: Double = 1
    /// The speed Space and the Play button play at, picked from the
    /// transport's speed menu or stepped with ⇧. and ⇧, (`PlaybackSpeed`).
    /// The window's own: 1x in every new one, never saved into the document,
    /// never seen by an export.
    var chosenPlaybackSpeed: Double = PlaybackSpeed.normal
    /// J, K and L's ladder, and whether K is down right now.
    @ObservationIgnored var timelineShuttle = TimelineShuttle()
    @ObservationIgnored var isShuttleKHeld = false
    /// The timeline has the keyboard: it has it the moment the timeline
    /// shows up, a press anywhere else in the window takes it away and a
    /// press in the dock hands it back. While it does, the Premiere keys
    /// that are also Photoshop tool letters mean the timeline's thing.
    var timelineHasKeyboard = false
    /// The timeline's own tool: Select, Track Select Forward (A) or the Blade
    /// (B). Per window, and Select in every new one.
    var timelineTool: TimelineTool = .select {
        // Another tool is another operation: the key values popover closes.
        didSet { if timelineTool != oldValue { dropKeyValues() } }
    }
    /// The Blade in hand, or put down for Select.
    var isTimelineBlade: Bool {
        get { timelineTool == .blade }
        set { timelineTool = newValue ? .blade : .select }
    }
    /// Clips catch on the playhead, the cuts and each other while they are
    /// dragged. S and the magnet in the timeline's bar switch it, Premiere's
    /// and Final Cut's key. Per window and on for every new one, as a fresh
    /// Premiere sequence is: an off switch left over from yesterday's fine
    /// placement would read as snapping being broken.
    var isTimelineSnapping = true
    /// Where a clip's pixels come from (`MovieFrames.swift`). Made on demand,
    /// so a window holding a screenshot never makes one.
    @ObservationIgnored var movieFramesStorage: MovieFrameFetcher?
    /// What a playing clock has looked over ahead of the playhead, kept from
    /// tick to tick so each one looks only at what is new (`MoviePlayPass`).
    /// Written every tick, so outside the observation graph.
    @ObservationIgnored var moviePlayLookahead = MoviePlayLookahead()

    /// Where this window's sound is played from, made the first time something
    /// asks to be heard (`EditorState+Audio.swift`). Held rather than made per
    /// press because an `AVAudioEngine` is not cheap to build, and outside the
    /// observation graph because nothing on screen is drawn from it.
    @ObservationIgnored var audioPlayerStorage: DocumentAudioPlayer?
    /// How many cleaned copies of sounds had landed when the sound last
    /// started, so a playthrough picks up one that lands mid-way.
    @ObservationIgnored var cleanedSoundsHeard = 0
    /// How many Normalizes are still measuring, which a scripted walk waits
    /// out before it reads the gain one set.
    @ObservationIgnored var soundsBeingNormalized = 0
    /// What a drag on the playhead sounds like, made the first time somebody
    /// drags one (`ScrubAudioPlayer.swift`). Its own engine because a scrub
    /// and a playthrough want opposite things from the same plan.
    @ObservationIgnored var scrubAudioStorage: ScrubAudioPlayer?
    /// When the scrub's sound was last got ready ahead of a drag
    /// (`getScrubSoundReady`), on the `CACurrentMediaTime` clock.
    @ObservationIgnored var scrubSoundReadiedAt: Double = -.infinity
    /// The document posed for the canvas at one moment
    /// (`canvasGeometryDocument`).
    @ObservationIgnored var canvasGeometryMemo: (document: PhotonzDocument, moment: Int, posed: PhotonzDocument)?
    /// How loud the mix gets, kept between asks (`EditorState+Audio.swift`).
    @ObservationIgnored var audioHeadroomReader = AudioHeadroomReader()
    /// The listening running in this window, or nil where none is
    /// (`EditorState+Captions`). It is what the Captions section's progress
    /// line is drawn from, so it is observed rather than ignored.
    var captionsBeingWritten: TranscriptionProgress?
    /// Bumped when the app-wide caption settings (Auto, the language) change,
    /// so a panel reading them draws again (`EditorState+Captions.swift`).
    var captionSettingsTick = 0
    /// The language the last captions written in this window were heard in,
    /// as a locale identifier, or nil before any were. Read by a walk.
    @ObservationIgnored var captionsHeardIn: String?
    /// The job doing the listening, so Stop can stop it.
    @ObservationIgnored var captionsTask: Task<Void, Never>?
    /// The job walking its progress readings onto this actor.
    @ObservationIgnored var captionsWatcher: Task<Void, Never>?

    /// The video export running in this window, or nil where none is
    /// (`EditorState+VideoExport`). It is what the progress sheet is drawn
    /// from, so it is observed rather than ignored.
    var videoExport: VideoExportRun?
    /// The job doing the writing, so Stop can stop it.
    @ObservationIgnored var videoExportTask: Task<Void, Never>?
    /// The trim in flight, where the Trim tool is in hand over a clip
    /// (`EditorState+Trim`). Held here rather than in the document, exactly as
    /// the crop rectangle is, so ⎋ throws it away without an undo step.
    var trimSession: ClipTrimSession?
    /// The recording this window was opened from, where it was opened from one.
    /// It is what Save, Export and Revert to Original act on, and it is how the
    /// window knows there is an untouched file behind the clip.
    var recordingURL: URL?
    /// The document the recording opened as, before anybody touched it: one
    /// clip, the whole length. It is what Revert to Original puts back
    /// (`EditorState+RevertRecording`), and nil for anything that was not
    /// opened from a recording.
    @ObservationIgnored var recordingAsOpened: PhotonzDocument?

    /// The files a project opened without, by name, because they were not
    /// where it was saved or beside it (`ProjectMedia`). Empty for everything
    /// else.
    var missingMediaNames: [String] = []

    /// Which PIECE of the picked clip is in hand, where the clip is cut into
    /// more than one (`EditorState+ClipBar`). Nil means the clip as a whole:
    /// a recording nobody has cut has no piece to pick.
    ///
    /// What every command and check reads. The views watch `pickedPieceShown`
    /// behind it, which a cut or an undo on a video writes one pass later
    /// (`pickPieceAPassLater`), so the piece's ring and the panel's rows for
    /// it are not built in the same frame as the cut itself.
    var selectedClipPieceIndex: Int? {
        get {
            // Read first whatever the owed pick says, so a view that asks is
            // still told when the pass that hands it over writes it.
            let shown = pickedPieceShown
            return piecePickOwed.map(\.index) ?? shown
        }
        set {
            piecePickOwed = nil
            if pickedPieceShown != newValue { pickedPieceShown = newValue }
            noteSelectionForHistory()
        }
    }
    /// The piece the views draw as picked (`selectedClipPieceIndex`).
    private(set) var pickedPieceShown: Int?
    /// A pick of a piece made but not yet shown: what `selectedClipPieceIndex`
    /// answers until the next pass writes it into `pickedPieceShown`.
    private struct OwedPiecePick {
        let token = UUID()
        let index: Int?
    }
    @ObservationIgnored private var piecePickOwed: OwedPiecePick?

    /// Picks a piece of the clip in hand now for every command (⌫ throws away
    /// this piece from the next key on) and for the views one pass later, on
    /// a video. A cut picking the piece before it held the window 42 to 45 ms
    /// in its own pass with the clip picked and 27 to 29 with the pick a pass
    /// later, the same as a trim; the undo after it 43 to 46 and 31 to 33
    /// (6 minute reference edit, 2026-11-15). Anything that picks in between
    /// wins: the owed pick is let go by any write to `selectedClipPieceIndex`.
    /// History is told the pick at once, as a pick made now would tell it,
    /// unless `tellingHistory` is false: an undo has already said what the
    /// step picked.
    func pickPieceAPassLater(_ index: Int?, tellingHistory: Bool = true) {
        // Next's videos only, where the timeline and panel already follow an
        // edit a pass later (`catchUpOnTheNextPassOnAVideo`).
        guard documentHasTime, Experiments.shared.panelBuildsWhatYouSeeEnabled else {
            if selectedClipPieceIndex != index { selectedClipPieceIndex = index }
            return
        }
        guard selectedClipPieceIndex != index else { return }
        let owed = OwedPiecePick(index: index)
        piecePickOwed = owed
        if tellingHistory { noteSelectionForHistory() }
        Task { @MainActor [weak self] in
            await NextRunLoopPass.start()
            guard let self, self.piecePickOwed?.token == owed.token else { return }
            self.piecePickOwed = nil
            if self.pickedPieceShown != owed.index { self.pickedPieceShown = owed.index }
        }
    }
    /// The keys picked on a layer's lanes (`EditorState+KeyLanes`). Picking
    /// keys, or nothing, puts down a row picked by its name.
    var keySelection: KeySelection? {
        didSet { if pickedKeyRow != nil { pickedKeyRow = nil } }
    }
    /// The row under a track picked by a click on its name, which ⌫ stops
    /// animating (`EditorState+OnlyAnimated`).
    var pickedKeyRow: KeyLaneRowID?
    /// The points and segments picked on a sound's volume line
    /// (`EditorState+SoundLine`).
    var soundLinePick: SoundLinePick?
    /// The segments of a sound's volume line Draw a Curve is drawing for,
    /// while its editor is open.
    var drawingSoundCurve: SoundLinePick?
    /// The tracks whose lanes somebody has closed with the arrow on the
    /// header. Open is the default, so a value keyed for the first time shows
    /// its lane at once, the way the mock draws it (`video-move-wt.html`).
    var closedKeyTracks: Set<UUID> = []
    /// The lanes opened into their curve, by the motion each one draws.
    var graphedKeyLanes: Set<UUID> = []
    /// An open graph zoomed taller or shorter than its fit, by the motion it
    /// draws (`EditorState+KeyGraphZoom`). None is fitted.
    var keyGraphZoom: [UUID: GraphValueRange] = [:]
    /// Where each open graph is, in the timeline wheel's own space, for ⌥ and
    /// the wheel over it (`EditorState+KeyGraphZoom`).
    @ObservationIgnored var keyGraphFrames: [KeyLaneRowID: CGRect] = [:]
    /// Picked keys on their way somewhere else in time, drawn where the hand
    /// has them until it lets go.
    var keyLaneDrag: KeyLaneDrag?
    /// A segment's curve copied with Copy Ease, for Paste Ease on another
    /// (`EditorState+KeyGraph`).
    var copiedStretchCurve: EasingCurve?
    /// The segments a segment's Draw a Curve is drawing for, while its
    /// editor is open on the graph.
    var drawingStretchCurve: KeySelection?
    /// The diamond picked on the timeline's Camera row, by where it sits on
    /// the document's clock (`EditorState+CameraRow`).
    var pickedCameraKeyMS: Int?
    /// A Camera row diamond on its way somewhere else in time: where it was
    /// taken from and how far the hand has carried it.
    var cameraKeyDrag: (fromMS: Int, byMS: Int)?
    /// What the NEXT hold will push (`HoldPush.swift`): the whole document, so
    /// a voice stays with the shot it belongs to, or the picture alone, so it
    /// runs on under the frozen frame.
    ///
    /// It lives in the window rather than in the document because it is not a
    /// property of the document: it is what you meant the last time you froze
    /// a frame, and it is offered again where the next freeze is made. Every
    /// hold carries its own answer once it exists.
    var holdPushChoice: HoldPush = .whenNobodySays
    /// Which CUT of the picked clip is in hand, named by the piece that arrives
    /// at it (`EditorState+ClipTransitions`). Nil means no cut is picked, which
    /// is every moment until somebody clicks a join.
    ///
    /// A cut and a piece are two different things to have picked, so picking
    /// one lets the other go: the panel is about what is in your hand, and a
    /// panel talking about both at once would be talking about neither.
    var selectedClipCutIndex: Int?
    /// The transition band under a hand: which cut, and how long it has been
    /// dragged to. Kept out of the document so the whole drag is one step to
    /// undo, exactly like the bar drag next door.
    var clipTransitionDrag: ClipTransitionDragSession?
    /// Escape called a band's drag off and the button is still down: the rest
    /// of that gesture does nothing, rather than taking hold again.
    @ObservationIgnored var clipTransitionDragCalledOff = false
    /// The clip's bar under a hand: which edge, what it was when it was
    /// grabbed, and where it has got to. Kept out of the document so a whole
    /// drag is one step to undo, exactly like the timing drag next door.
    var clipBarDrag: ClipBarDragSession? {
        didSet {
            // Only when they CHANGE, which is at the grab and the let go:
            // every move of the hand sets the session again, and a view that
            // reads one of these must not be woken by that.
            let ids = clipBarDrag.map { Set($0.along.keys).union([$0.layerID]) } ?? []
            if ids != clipBarInHandIDs { clipBarInHandIDs = ids }
            let held = clipBarDrag?.heldTimelineMS
            if held != clipBarHeldTimelineMS { clipBarHeldTimelineMS = held }
        }
    }
    /// The clips a bar drag has in hand, the grabbed one and any carried
    /// along. Set at the grab and cleared at the let go and nothing between,
    /// so a bar or a row that only needs to know whether it is IN the drag
    /// reads this and is left alone while somebody else's bar moves
    /// (`bar-end-follows-the-pointer-walk`).
    private(set) var clipBarInHandIDs: Set<UUID> = []
    /// How long the timeline is held at while a bar is under a hand, for the
    /// ruler: steady for the whole drag, where the session changes every move.
    private(set) var clipBarHeldTimelineMS: Int?
    /// The caption cue whose drag began on its light bar (`CaptionCueBar`).
    /// The drag picks the cue, and a picked cue is drawn as the full bar, so
    /// without this the view holding the gesture would be swapped out under
    /// the hand and the drag never let go.
    var carriedCaptionCueID: UUID?
    /// The one word of a caption open for typing, on the canvas or on the
    /// Words lane (`EditorState+CaptionWords`).
    var captionWordEdit: CaptionWordEditSession?
    /// A word chip on the Words lane under a hand. Kept out of the document so
    /// the whole drag is one step to undo, exactly like the bar drag above.
    var captionWordDrag: CaptionWordDragSession?
    /// A stop on a speed curve in the hand (`EditorState+SpeedCurve`).
    var speedStopDrag: SpeedStopDragSession?
    /// Escape, for as long as a word chip is in the hand.
    @ObservationIgnored var captionWordEscapeWatch: Any?
    /// The tracks picked in the timeline's gutter (`EditorState+Tracks`).
    var selectedTrackIDs: Set<UUID> = []
    /// Track groups folded shut in this window. How you are looking at the
    /// timeline, not what the document is, so it is never saved or undone.
    var collapsedTrackGroupIDs: Set<UUID> = []
    /// The track whose name is being typed over in its header.
    var renamingTrackID: UUID?
    /// The clip whose name is being typed over its bar on the timeline, after
    /// its right-click menu's Rename.
    var renamingClipID: UUID?
    /// Where the clip in hand would land if it were let go of now, while it is
    /// being carried up or down the timeline.
    var clipTrackDrop: ClipTrackDrop?
    /// Where each track's row is on screen, written by the rows as they lay
    /// out and read when a clip is carried over them. Not watched: nothing is
    /// drawn from it.
    @ObservationIgnored var trackDropRows: [UUID: TrackDropRow] = [:]
    /// Set for the length of one of a track menu's Add rows: whatever the edit
    /// makes lands on this track at this moment, in the same step
    /// (`EditorState+EmptyTracks`).
    @ObservationIgnored var landingTrack: (trackID: UUID, atMS: Int)?
    /// A sound or a recording held over the timeline: where it would land if
    /// it were let go of now, which the lanes draw as a ghost
    /// (`EditorState+TimelineDrop`).
    var timelineFileHover: TimelineFileHover? {
        didSet {
            // The picture on the pointer gives way to the ghost.
            if (oldValue == nil) != (timelineFileHover == nil) {
                TimelineDragPicture.ghost(timelineFileHover != nil, in: ObjectIdentifier(self))
            }
        }
    }
    /// The file behind that ghost, read off the drag once it arrives.
    @ObservationIgnored var timelineFileInAir: TimelineFileInAir?
    /// The picture each file brought into the Library was read as, so
    /// importing the same logo again finds its tile rather than a second
    /// bitmap (`EditorState+LibraryImport`).
    @ObservationIgnored var importedPictures: [URL: ImageRef] = [:]
    /// The Library picture tile over the timeline, by the id its drag carries
    /// (`EditorState+TimelinePicture`).
    @ObservationIgnored var timelinePictureInAir: UUID?
    /// A picture FILE carried from the Finder over the timeline, a PNG or an
    /// SVG, which lands as a shelf tile would (`EditorState+TimelinePicture`).
    @ObservationIgnored var timelinePictureFileInAir: URL?
    @ObservationIgnored var timelineFilePointer: TimelineFilePointer?
    /// The room the timeline makes past its end while a file of this length
    /// is in the air over it.
    var timelineDropRoomMS: Int? {
        didSet { if timelineDropRoomMS != oldValue { noteTimelineLength() } }
    }
    /// Where the tracks sit in the window, in SwiftUI's global space, and how
    /// wide a lane is. Written as they lay out; read to turn a place on a
    /// lane into a moment, and by a walk to find one.
    @ObservationIgnored var timelineTracksFrame: CGRect = .zero
    @ObservationIgnored var timelineLaneWidth: CGFloat = 0
    /// The part of the tracks on screen, in the same space: a right click
    /// in it picks what its menu is about, and leaves the playhead alone
    /// (`EditorState+TimelinePointing`).
    @ObservationIgnored var timelineTracksViewport: CGRect = .zero
    /// The moment the last right click on the tracks landed on, until the
    /// menu it opened has learned what it was over.
    @ObservationIgnored var timelineRightPressMS: Int?
    /// ...and how far down the tracks' own space it landed.
    @ObservationIgnored var timelineRightPressY: CGFloat = 0
    /// The moment the last right click on the tracks landed on, kept after
    /// the menu it opened is built: a graph's line reads it to tell which
    /// segment or point its menu is about (`KeyLanesView`), and SwiftUI may
    /// build that menu a turn after the press.
    @ObservationIgnored var timelineLastRightPressMS: Int?
    /// Counts right clicks on the tracks. Every timeline menu reads it, so
    /// each right click builds its menu afresh rather than reusing the last.
    var timelineRightPresses = 0
    /// A drag held near an edge of the timeline scrolls it that way
    /// (`TimelineEdgeScroll`): the box, a clip, a zoom bar.
    @ObservationIgnored let timelineEdgeScroll = TimelineEdgeScroll()
    /// Where the playhead was the last time the timeline's window followed
    /// it, so an edit that leaves the playhead still never moves the window.
    @ObservationIgnored var timelineFollowedMS: Int?
    /// The cut between two clips on one track that is picked
    /// (`comp-video.html` §02). Picking a layer lets it go.
    var selectedEditPoint: TimelineEditPoint?
    /// The cut opened into its two clips, one row each, under its track
    /// (`EditorState+ExpandedCut`). Nil while every cut is closed.
    var expandedCutPlace: TimelineCutPlace?
    /// The zoom region picked on a clip's Zoom lane (`EditorState+Zoom`).
    /// Picking another layer lets it go. With several picked it is the one
    /// clicked last, and setting it to one outside `pickedZooms` picks just
    /// that one.
    var selectedZoom: ClipZoomRef? {
        didSet {
            guard let zoom = selectedZoom else {
                if !pickedZooms.isEmpty { pickedZooms = [] }
                return
            }
            if !pickedZooms.contains(zoom) { pickedZooms = [zoom] }
        }
    }
    /// Every zoom picked: Shift or Command click adds to it, the Zoom lane's
    /// label picks the whole row. Always holds `selectedZoom` when there is one.
    var pickedZooms: Set<ClipZoomRef> = []
    /// The picked zoom's box is up over the whole picture to be moved or
    /// drawn again. Picking a zoom puts it up; the playhead moving takes it
    /// down, so a scrub always shows what the zoom does (`EditorState+Zoom`).
    var zoomFraming = false
    /// A zoom's bar or box under a hand: drawn as the hand has it, written
    /// down once on letting go (`EditorState+Zoom`).
    var zoomDrag: ZoomDragSession?
    /// A press on the picture that the zoom's box took, until it lets go.
    @ObservationIgnored var zoomBoxPress: ZoomBoxPress?
    /// The corner of the picked zoom's box lit under the resting pointer, so
    /// the box (drawn over the canvas) draws it lit like every other handle
    /// (`CanvasHandleHover`). Written only when it changes.
    var litZoomCorner: ResizeHandle?
    /// The cut whose transition picker is open, nil while none is
    /// (`EditorState+ClipTransitions`, "At this cut").
    var transitionPickerPlace: TimelineCutPlace?
    /// The cut between two clips the pointer is on by way of a picked clip's
    /// end grip, which covers it: lit as if the pointer were on the cut
    /// itself, since a click there opens its tiles. Written only when it
    /// changes.
    var editPointUnderGrip: TimelineCutPlace?
    /// The Freeze Frame popover while it is up, nil while it is not
    /// (`EditorState+FreezeAsk`).
    var freezeAsk: FreezeAsk?
    /// Whether that picker hangs off the panel's Add transition button rather
    /// than off the cut on the timeline. One picker, two places it can grow
    /// out of, and only the one that was clicked opens.
    var transitionPickerFromPanel = false
    /// A transition tile from the panel's Transitions group held over the
    /// timeline: the cut it would land on, drawn there as a ghost
    /// (`TransitionDrag.swift`).
    var timelineTransitionHover: TimelineTransitionHover?
    /// The kind on that drag, read off it once it arrives.
    @ObservationIgnored var timelineTransitionInAir: ClipTransitionKind?
    /// The tile the Transitions group last handed to a drag, so the timeline
    /// knows what is in the air the moment it arrives, before the drag's own
    /// bytes have been read (`TransitionDrag.swift`).
    @ObservationIgnored var transitionTileLifted: ClipTransitionKind?
    /// A tile clicked with no cut picked: every place it could go is lit on
    /// the timeline for a moment, so the click answers where to take it.
    var transitionSpotsFlash: ClipTransitionKind?
    @ObservationIgnored var transitionSpotsFlashTask: Task<Void, Never>?
    /// The tile picked in the Transitions group, which its plus menu acts on.
    /// Nil until one is clicked; the group then shows the cut's own kind, else
    /// the default.
    var transitionsGroupPick: ClipTransitionKind?
    /// A press on the ruler in progress: what it took hold of and where
    /// (`EditorState+RulerRange`).
    @ObservationIgnored var rulerPress: RulerPress?
    /// The range being drawn or reshaped on the ruler while the hand is down,
    /// which the band shows; written to the In and the Out on letting go.
    var rulerRangeDraft: Range<Int>?
    /// A marker being dragged along the ruler while the hand is down, which
    /// the ruler draws where it would land; moved there on letting go.
    var rulerMarkerDraft: RulerMarkerDraft?
    /// The range last drawn on the ruler, which is in hand for as long as the
    /// marks stay on it; a clip picked under it is picked as well
    /// (`EditorState+RangeSection`).
    var rulerRangeInHand: Range<Int>?
    /// Which window a range of time was copied in, so ⌘V lays it back in
    /// only where the pictures and recordings it reads are
    /// (`EditorState+RangeClipboard`).
    @ObservationIgnored let rangeClipboardOrigin = UUID()
    /// A press on empty track space, from the hand going down to it coming up
    /// (`EditorState+TrackRange`).
    @ObservationIgnored var lanePress: LanePress?
    /// The box, or the range on some tracks, being drawn while the hand is down.
    var laneBoxDraft: LaneBox?
    /// A stretch of time on some tracks, picked with ⌥ held or the Range tool.
    var trackRangeInHand: TrackRange?
    /// The gap between two clips a click on it picked (`EditorState+TimelineGap`).
    var timelineGapInHand: TimelineGap?
    /// The pieces of cut clips a box picked, where it picked more than one
    /// piece and not every piece of a clip.
    var timelinePicks: [TimelinePick] = []
    /// The zoom bars and keys a box picked beside its clips and pieces, and
    /// the pick of clips they were made beside (`EditorState+TrackRange`).
    /// They count only while that pick is still the one in hand.
    var boxExtras = TimelineBoxExtras()
    @ObservationIgnored var boxExtrasOwner: BoxPickOwner?
    /// Where each Zoom lane and each key lane is, down the tracks' own space,
    /// for working out which a box crosses.
    @ObservationIgnored var zoomLaneRows: [UUID: ClosedRange<CGFloat>] = [:]
    @ObservationIgnored var keyLaneRows: [KeyLaneRowID: ClosedRange<CGFloat>] = [:]
    /// The right click a line's menu (a key, a segment, a sound's level) last
    /// picked for, by its count (`timelineRightPresses`), so one right click
    /// picks once however often SwiftUI rebuilds the menu afterwards
    /// (`servesThisRightPress`).
    @ObservationIgnored var keyMenuPressServed = -1
    /// A bar or a key taken hold of that carries a box's whole pick, through
    /// the clip bar's own drag (`EditorState+TrackRange`).
    @ObservationIgnored var dragCarriesBoxPick = false
    /// A box's zooms and keys carried by the hand where the pick holds no
    /// clip to carry them by (`EditorState+TrackRange`).
    var boxExtrasDrag: BoxExtrasDrag?
    /// The Escape watch armed for exactly as long as a clip's bar is in hand.
    @ObservationIgnored var clipBarEscapeWatch: HeldDragKeys.Watch?
    /// Escape called a bar's drag off and the button is still down: the rest
    /// of that gesture does nothing, rather than taking hold again. The watch
    /// on the button coming up is what clears it.
    @ObservationIgnored var clipBarDragCalledOff: Any?
    /// The ⌥ watch armed while the pointer rests on a clip's bar, so the copy
    /// badge comes and goes with the key (`EditorState+ClipBar`).
    @ObservationIgnored var clipBarCopyCursorWatch: Any?
    /// The pieces of clip bars the pointer is over, each with its clip, and
    /// whether the copy badge is pushed onto the cursor stack right now.
    @ObservationIgnored var clipBarHovered: [String: UUID] = [:]
    @ObservationIgnored var clipBarCopyCursorShown = false
    /// The edge grips the pointer is on, and whether ⌘ is down while it is:
    /// what turns a grip Premiere's ripple yellow (`RippleEdgeDrag.swift`).
    @ObservationIgnored var clipBarGripHovered: Set<String> = []
    var clipBarCommandHeld = false
    /// ...and the one armed while a transition's band is.
    @ObservationIgnored var clipTransitionEscapeWatch: ClipTransitionEscapeWatch?
    /// The Escape watch armed for exactly as long as a bar is in hand
    /// (`EditorState+MotionStrip`). Held here because the strip is rebuilt on
    /// every move of the drag and a watch owned by a view that comes and goes
    /// would be armed twice and disarmed never.
    @ObservationIgnored var motionTimingEscapeWatch: HeldDragKeys.Watch?
    /// Bumped whenever the LENS TOOL's own memory changes, so the capsule over
    /// the tool bar and the panel's tool section redraw. The memory itself
    /// lives in UserDefaults, which nothing observes.
    var lensToolRevision: UInt = 0
    /// The component the Component insert tool placed or was set to last, by
    /// component id (`ComponentToolChoice`). Per window, like the shelf's pick.
    var componentToolMemory: UUID?
    /// The same for the rotate knob: the angle a turn in flight is at, in
    /// RADIANS, committed to history only on mouse-up. `previewMoves` cannot
    /// carry it because an angle is not in the box, and the panel needs it for
    /// the same reason it needs those: while the canvas floats a sprite the
    /// document still holds the pre-drag angle, and a field reading that would
    /// sit still through the whole turn and jump on mouse-up.
    var previewRotations: [UUID: CGFloat] = [:]
    /// The gap a component drag in the air is holding open: the group whose
    /// contents have moved aside, and the slot they made room for. A row that
    /// takes a piece has to SHOW the space it is about to give it, or the box
    /// drawn in the air is drawn on top of the neighbour it is displacing.
    /// Kept so the picture is worked out again only when the slot CHANGES:
    /// crossing a bar costs one render per gap, not one per mouse move.
    var componentDropRoom: (host: UUID, index: Int)?
    /// Cheap drag preview: underlay + sprite the canvas composites in Core
    /// Animation, so mouse moves cost zero Core Image work. Nil until the
    /// session's two renders finish (the full-submit path covers the gap).
    var dragPreview: DragPreview? {
        didSet {
            // A floated sprite is the one thing that stops the sharp copy of
            // what you can see being drawn (`refreshCrispTile` skips a drag),
            // so when the sprite comes down the sharp copy has to be asked for
            // again. Nothing else asks: a drag's own commit submits its
            // document while the sprite is still up, deliberately, so that the
            // layer does not flash back to where it started, which left the
            // canvas showing the document's own pixels blown up until the zoom
            // next changed. At 3200% on an icon frame that is a circle in
            // 1-document-pixel blocks, for as long as you care to look at it.
            if dragPreview == nil, oldValue != nil { refreshCrispTile() }
        }
    }
    /// Renders preview sessions off the scheduler's queue.
    let previewRenderer = DocumentRenderer()
    /// Draws the finished pictures that leave the app: an export, a copy.
    /// Kept white where nothing is drawn, at a cost the live canvas could not
    /// pay (`DocumentRenderer.forStills`).
    let stillRenderer = DocumentRenderer(forStills: true)
    var dragPreviewGeneration = 0
    /// Set on commit: the preview must survive until the post-commit frame
    /// lands, or the dragged layer would flash back to its pre-drag position.
    var clearPreviewAfterNextFrame = false
    /// Last known canvas view size, so a document opened before/after the first
    /// layout pass can still be fit correctly.
    private var canvasViewSize: CGSize = .zero
    /// The camera as the app last placed it on its own, so a resize can tell
    /// whether anybody has moved it since.
    @ObservationIgnored private var viewportTheAppPlaced: Viewport?
    /// Whether that camera was a FIT (on open, ⌘0) rather than a planned
    /// zoom like 100%. A fit nobody has touched keeps fitting as the window
    /// resizes, Preview-style, so a picture that fitted never ends up under
    /// the tool bar because the window got shorter.
    @ObservationIgnored private var viewportTheAppFitted = false

    /// The camera that shows the whole document in the canvas above the
    /// floating tool bar (`EditorChromeLayout.toolBarCovers(bar:)`).
    private func fittedViewport(documentSize: CGSize, in size: CGSize) -> Viewport {
        .fit(documentSize: documentSize, in: size, obscuredBottom: fitObscuredBottom)
    }

    /// What the floating tool bar covers at the foot of the canvas, which a
    /// fitted picture keeps clear of. Nothing in View mode, which has no bar,
    /// and in Preview the pill's strip, so the pill never sits on the page.
    private var fitObscuredBottom: CGFloat {
        if isPreviewing { return PreviewPill.covers }
        return isWatching ? 0 : EditorChromeLayout.toolBarCovers(bar: Experiments.shared.toolBar)
    }

    /// The camera and how it got there, for Preview to hand back.
    var cameraToReturnTo: (viewport: Viewport?, placed: Viewport?, fitted: Bool) {
        (viewport, viewportTheAppPlaced, viewportTheAppFitted)
    }

    /// Puts back the camera Preview took over, refitting instead when the
    /// window changed size while it was up.
    func returnCamera(_ camera: (viewport: Viewport?, placed: Viewport?, fitted: Bool)) {
        guard let saved = camera.viewport, saved.viewSize == canvasViewSize else {
            return refitForViewEditMode()
        }
        viewport = saved
        viewportTheAppPlaced = camera.placed
        viewportTheAppFitted = camera.fitted
    }

    /// Records a camera the app placed on its own, so a resize can tell
    /// whether anybody has moved it since.
    private func appPlaced(_ placed: Viewport?, fitted: Bool) {
        viewportTheAppPlaced = placed
        viewportTheAppFitted = placed != nil && fitted
    }

    var zoom: CGFloat { viewport?.zoom ?? 1 }

    /// The zoom control that comes up in the canvas's corner while somebody
    /// is zooming (`CanvasZoomControlView`). Its own observable object, so its
    /// fades redraw that one control and not the editor.
    let canvasZoomControl = CanvasZoomControlModel()

    /// The music under the video as Photonz heard it: beats, bars and
    /// sections for the timeline to draw and every edit to catch on
    /// (`EditorMusicBeats`).
    let musicBeats = EditorMusicBeats()

    /// The music bars and beats are counted on, where some has been heard.
    var musicGrid: MusicGrid? { musicBeats.grid(for: document) }

    /// A sound effect is being cut from the music (`EditorState+MusicEffects`),
    /// so Add Sound Effect waits for it rather than cutting two at once.
    var musicEffectInTheMaking = false

    var document: PhotonzDocument? {
        // A look section reads the document as it is, and is told it changed
        // only when something it could show did (`readingForTheLookRows`).
        if Self.readsForTheLookRows {
            _ = lookRowsRevision
            return _history?.current
        }
        if let clip = Self.readsForClipBar {
            _ = clipBarWatch(clip).revision
            return _history?.current
        }
        if let track = Self.readsForTrackRow {
            _ = trackRowWatch(track).revision
            return _history?.current
        }
        if Self.readsALatePass {
            if Self.pickReader == .panel { _ = panelPassRevision } else { _ = latePassRevision }
            return _history?.current
        }
        // The menu bar reads the document as it is, and is told it changed
        // a pass later (`EditorState+MenuPlayhead`, `menuDocumentRevision`).
        if Self.readingForTheMenu {
            _ = menuDocumentRevision
            return _history?.current
        }
        return history?.current
    }
    /// The undo history, read without being watched while the menu bar's
    /// body is built (it watches `menuDocumentRevision` then,
    /// `EditorState+MenuPlayhead`), and watched everywhere else.
    private var menuReadsHistory: History? {
        guard Self.readingForTheMenu else { return history }
        _ = menuDocumentRevision
        return _history
    }
    // Preview changes nothing, so it has nothing to undo, and the page being
    // tried is not to be taken back a step under the person trying it.
    var canUndo: Bool { !isPreviewing && (modeler?.canUndoHeld == true || menuReadsHistory?.canUndo ?? false) }
    var canRedo: Bool { !isPreviewing && (modeler?.canRedoHeld == true || menuReadsHistory?.canRedo ?? false) }

    /// The .photonz package backing this document; nil until first save (or
    /// always, for plain-image documents the user hasn't saved as a package).
    private(set) var documentURL: URL?

    /// The capture file this window was opened to edit, if it lives in the
    /// capture folder (phase 11.5). Lets "Save to Capture History" offer
    /// Override-in-place vs Save-as-new, and gives plain ⌘S its save-back target.
    private(set) var sourceCaptureURL: URL?

    /// The agent's capture center, captured at seed time so ⌘S on a history
    /// capture can save back into its file through the store (cache + reload).
    @ObservationIgnored private(set) weak var captureCenter: CaptureCenter?

    /// The file this window was opened from (screenshot/image/package), for the
    /// window title. Distinct from `documentURL`, which is only set once saved as
    /// a `.photonz` package.
    // Set from `EditorState+ClosingRecording` too, when a recording opened
    // before its file landed takes on the file.
    var openedFileURL: URL?

    /// "Untitled N" name for a brand-new (unsaved) window, assigned once at seed
    /// so windows are tellable apart in the ⌘` switcher / Window menu / Dock.
    private(set) var untitledName = "Untitled"
    private static var untitledCount = 0
    private static func nextUntitledName() -> String {
        untitledCount += 1
        return "Untitled \(untitledCount)"
    }

    /// The window title: the saved package name, else the opened file's name,
    /// else "Untitled N". Reactive — updates when the document is saved.
    var windowTitle: String {
        let name = (documentURL ?? openedFileURL)?.lastPathComponent ?? untitledName
        // Feature flag (phase 18): Next tags its windows so you can tell which
        // release a window belongs to. Off in Current, so nothing changes there.
        return Experiments.shared.decorated(windowTitle: name)
    }

    /// The quiet line a video window's title bar carries: name, picture size,
    /// length, saved or edited (`WindowTitleLine`). Nil for anything without
    /// time, which keeps its title bar exactly as it was. The name is the
    /// file's own, never the release tag `windowTitle` may add.
    var titleLine: WindowTitleLine? {
        // Edit Original's space says what you are editing instead.
        guard originalSpace == nil, let document, document.hasTime else { return nil }
        let file = documentURL ?? openedFileURL
        return WindowTitleLine(fileName: file?.lastPathComponent ?? untitledName,
                               pictureSize: document.canvasSize,
                               lengthMS: documentLengthMS, affordance: saveAffordance,
                               hasFile: file != nil || recordingURL != nil)
    }

    /// The .photonz document package type. The bundle's Info.plist exports
    /// the same identifier so Finder treats packages as files.
    static let photonzType = UTType(exportedAs: "com.photonz.document", conformingTo: .package)

    func openImage(at url: URL) {
        if url.pathExtension.lowercased() == "photonz" {
            openPackage(at: url)
            return
        }
        // ImageIO reads no SVG, so this is the one picture that needs asking
        // about before it is read as pixels and comes back as nothing.
        if Experiments.shared.openingAnSVG, SVGOpening.isSVGFile(url) {
            openSVG(at: url)
            return
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return }
        // A Retina screenshot embeds 144 DPI (2×); honor it so 100% = its on-
        // screen point size, not double (17.14).
        openCapture(image, pixelScale: Self.pixelScale(of: source))
    }

    /// The display scale implied by an image file's DPI metadata (2 for a Retina
    /// screenshot, else 1). See `DisplayScale`.
    private static func pixelScale(of source: CGImageSource) -> CGFloat {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let dpi = props[kCGImagePropertyDPIWidth] as? Double else { return 1 }
        return DisplayScale.pixelScale(forDPI: dpi)
    }

    /// Drag-and-drop / drop of an image URL (from the history overlay, Finder, …):
    /// when a document is already open, the image lands as a **new layer**
    /// (centered, aspect-fit) so it can be cropped/moved/styled; with no
    /// document open, it opens as a fresh document. `.photonz` packages always
    /// open as a document.
    ///
    /// `point` is where the drop landed, in canvas coordinates, when the drop
    /// came down on the canvas itself. A file dropped on a frame joins that
    /// frame; everywhere else the image lands centred on the canvas as it
    /// always has. Either way the new layer is named after the file, so a
    /// stack of placed pictures reads in the Layers list.
    ///
    /// `landing` is the slot in the LAYERS STACK a drop on the right hand
    /// panel pointed at — the one the drop line drew — so the picture arrives
    /// where the panel promised instead of always on top.
    ///
    /// Whatever route it came in by, the picture that just arrived is the thing
    /// you are now working on: it is picked and the pointer comes into your
    /// hand, because nudging what you just dropped into place is the next thing
    /// anyone does. Undo hands your tool back, exactly as it does for a paste
    /// (`handOverPointer`).
    func addImageLayerOrOpen(at url: URL, droppedAt point: CGPoint? = nil,
                             landingAt landing: LayerDrop? = nil) {
        // Let go on an empty window somebody already had open: a file that
        // cannot be read leaves them that window.
        if document == nil, Experiments.shared.openingAnSVG, SVGOpening.isSVGFile(url) {
            openSVG(at: url, keepingTheWindow: true)
            return
        }
        if url.pathExtension.lowercased() == "photonz" || document == nil {
            openImage(at: url)
            return
        }
        // A 3D model lands as a model layer where it was let go (Next).
        if Experiments.shared.droppingMedia, ModelFileKind.opens(url: url) {
            if let placed = addModel(from: url, centredAt: point) { handOverPointer(placed: placed, held: activeTool, carrying: pasteToolReturn) }
            return
        }
        // An SVG lands as the drawing it is, sharp at whatever size it is
        // shown (`VectorArt`), where media comes in at all (Next).
        let vector = Experiments.shared.droppingMedia && MediaFiles.isVector(url)
        var image: CGImage?
        var drawing: ImageRef?
        if vector {
            guard let ref = registerPicture(at: url) else { return }
            drawing = ref
        } else {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let picture = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return }
            image = picture
        }
        let tool = activeTool
        // The layer this lands clears the memory on its way through, so the run
        // it belongs to is carried across by hand, as the paste path does.
        let carried = pasteToolReturn
        // A marquee belonged to the moment before the drop, and one that points
        // at pixels changes what the very next drag means: it would move what
        // is inside the outline rather than the picture that just arrived. So
        // it goes, the same way a paste's does.
        if Experiments.shared.pasteHandsYouThePointerEnabled {
            setSelection(nil, recording: false)
        }
        let placed: UUID?
        if let drawing {
            placed = placeImage(drawing, at: point,
                                named: PlacedImageNaming.layerName(fileName: url.lastPathComponent),
                                landingAt: landing)
        } else if let image {
            placed = pasteImage(image, at: point, fileName: url.lastPathComponent, landingAt: landing)
        } else {
            placed = nil
        }
        guard let landed = placed else { return }
        handOverPointer(placed: landed, held: tool, carrying: carried)
    }

    /// Opens a CGImage (from a file or a screen capture) as a fresh document.
    /// `pixelScale` carries the capture's backing scale (2 for a Retina
    /// screenshot) so zoom and measures read in points.
    func openCapture(_ image: CGImage, pixelScale: CGFloat = 1) {
        let ref = store.register(image)
        installDocument(.withBaseImage(ref, pixelScale: pixelScale), url: nil)
    }

    /// Opens a recording as an ordinary document: one clip layer, the size of
    /// the picture, running the length of the file (`docs/design/video.md`).
    ///
    /// There is no second editor and no second model. What lands here is the
    /// same `PhotonzDocument` a screenshot lands as, so the layers list, the
    /// panel, the tools, undo, styling and effects all work on a clip without
    /// having been told video exists. The one thing different about it is that
    /// something in it occupies time, and that is what puts the timeline across
    /// the bottom and the transport under the picture.
    func openRecordingAsDocument(at url: URL,
                                 shaping shape: ((PhotonzDocument) -> PhotonzDocument)? = nil) {
        openedFileURL = url
        untitledName = url.deletingPathExtension().lastPathComponent
        // Deliberately NOT `sourceCaptureURL`. That is "Save writes the
        // flattened picture back over the file this came from", and the file
        // this came from is an eight second recording: ⌘S would have replaced
        // somebody's video with a PNG of one frame of it. Command S on a
        // recording saves a project instead (`saveDocument`), and the
        // recording on disk is never written over.
        // Stopped a moment ago and macOS is still closing the file: open on
        // the frame it ended on rather than waiting for it.
        // A tile saved with an edit opens as that edit, ready to change and
        // save over the same tile again.
        if shape == nil, openHistoryVideoProject(at: url) { return }
        if shape == nil, Experiments.shared.recordingReadyAtStop, let store = captureCenter?.store,
           openClosingRecording(at: url, from: store) {
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard let movie = await MovieLibrary.shared.movie(at: url) else {
                // The file was there when the door checked it and is not now,
                // or it stopped being readable in between. An empty window is
                // the one thing this must not leave behind, so it says what
                // happened and takes the window with it.
                onRecordingWouldNotOpen?(url)
                return
            }
            let name = url.deletingPathExtension().lastPathComponent
            var opened = PhotonzDocument.recording(movie, name: name)
            // The recording is the first thing on its Library shelf, under the
            // name it has on disk.
            opened.rememberMedia(.recording(movie), named: url.lastPathComponent)
            // A guide's sample adds what its lesson needs before anybody sees
            // it (`TutorialVideoSample`): the same edits a person would make,
            // so it opens as an ordinary document with no undo steps in it.
            if let shape { opened = shape(opened) }
            installDocument(opened, url: nil)
            recordingAsOpened = opened
            // After the install, which clears it: this window holds a
            // recording, so Save writes a project (see `saveAffordance`).
            recordingURL = url
            openedFileURL = url
            // A recording opens SAVED: nothing has been done to it yet, and a
            // window born with the edited dot on it would be lying.
            markSaved()
            // Back where you left it. A recording you had barely started, had
            // watched out, or have saved since starts at the top instead
            // (`RecordingPlaces`).
            documentTimeMS = Experiments.shared.openingARecording
                ? (RecordingPlaceStore.shared.moment(for: url, durationMS: movie.durationMS) ?? 0)
                : 0
            // The first frame, fetched before anybody presses anything, so the
            // window opens on the picture rather than on nothing.
            documentMomentChanged()
            // ...and the timeline as it was left: how far opened out, how tall
            // its rows (`TimelineViewMemory`). Not a guide's sample, whose
            // cards point at the tracks as the guide drew them.
            if shape == nil { restoreTimelineView() }
            // Open to watch: View mode, every time (`ViewEditMode`). A guide's
            // sample opens in Edit, because its cards point at the tracks.
            if let document {
                openInItsMode(document, forAGuide: shape != nil)
            }
            // Opened from Finder or the Dock: it plays as it appears.
            if shape == nil { playIfOpenedToWatch(url) }
            #if PHOTONZ_PLAYTEST
            PlaytestHarness.register(self)
            #endif
        }
    }

    /// Starts a picture from nothing: an opaque white canvas at `size`, which
    /// every tool can draw on immediately. The white is a real full-size
    /// bitmap, not a stretched swatch, so a marquee fill or an eraser stroke on
    /// the background redraws at full resolution.
    ///
    /// Downstream this is indistinguishable from an opened file — locked
    /// Background layer, window sized to the canvas, clean undo baseline — so
    /// save, export and history need to know nothing about it.
    ///
    /// `asIcon` is the sheet's Icon and App Icon rows: the canvas is the icon
    /// (`PhotonzDocument.madeAsIcon`).
    func newBlankCanvas(size: CGSize, asIcon: Bool = false) {
        let size = BlankCanvas.normalized(size)
        guard let white = SolidImage.make(size: size, hex: Self.blankCanvasBackgroundHex) else { return }
        let ref = store.register(white)
        var document = PhotonzDocument.withBaseImage(ref)
        document.madeAsIcon = asIcon
        installDocument(document, url: nil)
    }

    /// Starts a video from nothing (File ▸ New Video): an empty timeline of
    /// `size` and `lengthMS`, an empty V1 over an empty Audio track, and the
    /// Library open on Media so Import is right there (`video.html`, the New
    /// video on ramp, steps 1 and 2). No pixels at all: the frame is black
    /// until something lands on a track.
    ///
    /// The Library is HELD open rather than opened: nothing is written down,
    /// and once the timeline holds something the hold lets go and the shelf
    /// folds back to its header, so the first thing made gets the panel's
    /// room (a line's Appearance was a sliver under a 45 per cent shelf on a
    /// 1400 by 900 window, 2026-10-19), and one new video never leaves every
    /// video after it with its Library open.
    func newBlankVideo(size: CGSize, lengthMS: Int) {
        installDocument(.emptyVideo(size: size, lengthMS: lengthMS), url: nil)
        guard Experiments.shared.libraryEnabled else { return }
        setLibraryScope(.media)
        holdsLibraryOpenWhileEmpty = true
        if !isLibraryShown {
            setLibraryVisible(true)
            // Shown, not opened: the hold opens it (`isLibraryHeldOpen`).
            pendingLibraryReveal = false
        }
    }

    /// A new video's Library is held open on Media while its timeline is
    /// still empty (`newBlankVideo`).
    var holdsLibraryOpenWhileEmpty = false

    /// Whether the panel holds the Library open for now, never stored.
    var isLibraryHeldOpen: Bool {
        holdsLibraryOpenWhileEmpty && (document?.timelineClipLayers.isEmpty ?? false)
    }

    /// Starts a UI design (`ui-entry-wt.html`, steps 3 to 7): a 1280 by 800
    /// canvas holding a Login frame laid out as a column, and the Library
    /// open on Components so the next thing is dragging one onto it. The frame
    /// arrives with the document, so it is where history starts: undo after
    /// the first edit takes back that edit and never the frame.
    func newUIDesign() {
        // A UI design is building screens, so its window is in Design however
        // it was started: the front door, File ▸ New UI Design or a script.
        swapWindowMode(to: "design")
        Self.uiDesignCount += 1
        untitledName = UIStarter.documentName(number: Self.uiDesignCount)
        installDocument(UIStarter.document(measure: { TextRasterizer.naturalSize($0) }), url: nil)
        guard Experiments.shared.libraryEnabled else { return }
        UserDefaults.standard.set(LibraryScope.components.rawValue, forKey: LibraryPanel.scopeKey)
        setLibraryVisible(true)
    }

    private static var uiDesignCount = 0

    /// How this window opens another one holding a UI design. Set by the
    /// window root, like `openBlankCanvasWindow`.
    @ObservationIgnored var openUIDesignWindow: (() -> Void)?

    /// The empty window's Design UI row and File ▸ New UI Design: an empty
    /// window fills itself, a window already holding something keeps it and
    /// the design opens in a new one.
    func startUIDesign() {
        switch BlankCanvas.destination(windowHasDocument: document != nil, isFrontDoor: isFrontDoor) {
        case .thisWindow: newUIDesign()
        case .newWindow:
            openUIDesignWindow?()
            closeFrontDoorOnceTheEditorOpens()
        }
    }

    /// How this window opens another one holding a blank video. Set by the
    /// window root, like `openBlankCanvasWindow`.
    @ObservationIgnored var openBlankVideoWindow: ((CGSize, Int) -> Void)?

    /// Answers the New Video sheet: an empty window fills itself, a window
    /// already holding something keeps it and the video opens in a new one.
    func createBlankVideo(size: CGSize, lengthMS: Int) {
        switch BlankCanvas.destination(windowHasDocument: document != nil, isFrontDoor: isFrontDoor) {
        case .thisWindow: newBlankVideo(size: size, lengthMS: lengthMS)
        case .newWindow:
            openBlankVideoWindow?(size, lengthMS)
            closeFrontDoorOnceTheEditorOpens()
        }
    }

    /// How this window opens another one holding a blank canvas. Set once by
    /// the window root, which is where the app coordinator lives; the editor
    /// itself stays free of window plumbing.
    @ObservationIgnored var openBlankCanvasWindow: ((CGSize, String?, Bool) -> Void)?

    /// What happens when a recording this window was opened for cannot be read
    /// after all. Set by the window root, which is the only thing that can both
    /// say so in the corner and close the window this was going to fill.
    @ObservationIgnored var onRecordingWouldNotOpen: ((URL) -> Void)?

    /// An edited recording was saved into history and its video is being
    /// written: the corner says so, and copies it the moment it lands. Set by
    /// the window root.
    @ObservationIgnored var onSavedIntoHistory: ((URL) -> Void)?

    /// Opens a recording somewhere that is not this window. Set by the window
    /// root, for the same reason as the two above: the editor knows a recording
    /// has been let go on it and knows this is not the place for it, and
    /// nothing about opening a second window belongs in here.
    @ObservationIgnored var openRecordingInItsOwnWindow: ((URL) -> Void)?
    /// Opens Capture History (⇧⌘H), for the Library's "From Capture History".
    /// Set by the window root: History is the app's, not this window's.
    @ObservationIgnored var showCaptureHistory: (() -> Void)?

    /// Answers the New Canvas sheet, from whichever route opened it. An empty
    /// window fills itself; a window already holding a picture keeps it and the
    /// canvas arrives in a window of its own.
    ///
    /// `asking`, from the New window's Describe field, is a request Ask
    /// draws into the new canvas the moment it is up.
    ///
    /// `asIcon` says the picture is made as an icon, from the sheet's Icon and
    /// App Icon rows.
    func createBlankCanvas(size: CGSize, asking: String? = nil, asIcon: Bool = false) {
        switch BlankCanvas.destination(windowHasDocument: document != nil, isFrontDoor: isFrontDoor) {
        case .thisWindow:
            newBlankCanvas(size: size, asIcon: asIcon)
            if let asking, document != nil { ask.askOnceShown(asking, in: self) }
        case .newWindow:
            openBlankCanvasWindow?(size, asking, asIcon)
            closeFrontDoorOnceTheEditorOpens()
        }
    }

    /// What a blank canvas starts as. White, not transparent: it is what the
    /// canvas already looks like on screen and what it exports as, so there is
    /// no gap between the two.
    static let blankCanvasBackgroundHex = "#FFFFFF"

    /// Seeds a freshly created editor window from its window identity (phase
    /// 11.1). Called once when the window appears; window reuse (re-opening the
    /// same id) keeps the existing state, giving focus-existing for free, so
    /// this never reloads a window that already holds a document.
    func seed(from windowID: EditorWindowID, capture: CaptureCenter) {
        guard document == nil else { return }
        #if PHOTONZ_PLAYTEST
        PlaytestOpenTrace.mark("seed")
        #endif
        captureCenter = capture
        Self.seeded.add(self)
        seededFrom = windowID
        // An agent finds this window's document by the id it gets here.
        AgentDocuments.note(self)
        switch windowID {
        case .file(let url):
            openImageOrSidecar(at: url)
            openedFileURL = url
            if document != nil { RecentDocumentsStore.shared.note(url) }
            // A plain image keeps its layers in a sidecar, so the window's
            // document has no url of its own; the file it was opened from is
            // what its open groups are filed under, and it is known only now.
            restoreExpandedGroups()
            restoreTimelineView()
            // A file opened from the capture folder can round-trip back to history.
            if url.deletingLastPathComponent().standardizedFileURL == capture.store.directory.standardizedFileURL {
                sourceCaptureURL = url
            }
        case .clipboard:
            newFromClipboard()
            untitledName = Self.nextUntitledName()
        case .fresh:
            untitledName = Self.nextUntitledName() // empty editor; onboarding card guides next step
            #if PHOTONZ_PLAYTEST
            // An empty window has no canvas view, so nothing else announces it.
            // A walk that starts from a blank canvas needs to find it.
            PlaytestHarness.register(self)
            #endif
        case .blankCanvas(let id, let size):
            untitledName = Self.nextUntitledName()
            if let size {
                newBlankCanvas(size: size, asIcon: IconCanvasHandoff.take(id))
                // Made from the New window's Describe field: Ask draws what
                // was described into it.
                if let asking = AskHandoff.take(id), document != nil { ask.askOnceShown(asking, in: self) }
            } else {
                // Nobody has picked a size yet: this window opens empty and
                // asks. Only reached when the question came from a window with
                // no canvas of its own to ask over.
                isBlankCanvasDialogPresented = true
                #if PHOTONZ_PLAYTEST
                PlaytestHarness.register(self)
                #endif
            }
        case .blankVideo(_, let size, let lengthMS):
            untitledName = Self.nextUntitledName()
            if let size {
                newBlankVideo(size: size, lengthMS: lengthMS)
            } else {
                // Asked from somewhere with no window to hang the sheet on.
                isBlankVideoDialogPresented = true
                #if PHOTONZ_PLAYTEST
                PlaytestHarness.register(self)
                #endif
            }
        case .uiDesign:
            newUIDesign()
        case .tutorial(_, let guideID):
            untitledName = TutorialSampleScreen.documentName
            tutorialSample = TutorialCatalog.guide(id: guideID)?.sample
            // A guide started from the Tutorials window has to be able to find
            // the window already holding its sample, and an empty-window sample
            // never gets a canvas, so nothing else would announce this one.
            TutorialLauncher.register(self)
            openTutorialSample(for: guideID)
            #if PHOTONZ_PLAYTEST
            // A walk that starts a guide has to be able to take over the window
            // the guide opened for itself.
            PlaytestHarness.register(self)
            #endif
        case .video(let url):
            // A recording is a document (`docs/design/video.md`). It opens in
            // this window, with the same layers list, the same panel and the
            // same tools as a screenshot, and the only thing different about it
            // is that something in it occupies time.
            openRecordingAsDocument(at: url)
            RecentDocumentsStore.shared.note(url)
        }
    }

    /// The recording a video guide brings, written fresh and opened the way
    /// any recording opens, then made into what the guide's lesson needs.
    private func openTutorialRecording(_ sample: TutorialSample) {
        Task { @MainActor [weak self] in
            guard let written = await TutorialSampleVideos.write(sample), let self else { return }
            var broll: MovieRef?
            if let url = written.broll { broll = await MovieLibrary.shared.movie(at: url) }
            // A fresh file every time, so nowhere to pick up from: a place kept
            // from last time would open the guide half way down the clip.
            RecordingPlaceStore.shared.forget(url: written.recording)
            self.openRecordingAsDocument(at: written.recording) { opened in
                TutorialVideoSample.shaped(opened, for: sample, broll: broll)
            }
        }
    }

    /// The sample this window was opened to hold, when a guide opened it.
    /// Nil for every window somebody opened for themselves, which is what
    /// makes it safe for a finished guide to offer to close this one and how a
    /// second guide on the same track finds the window already holding its
    /// sample rather than opening another (`TutorialFinish`).
    private(set) var tutorialSample: TutorialSample?

    /// The picture a guide brings with it. A tutorial must never edit what you
    /// already have open, so it opens a window of its own holding a small made
    /// up screen: a card, a heading and a button, five layers to pick from.
    /// The drawing itself is data in PhotonzCore (`TutorialSampleScreen`); all
    /// that happens here is a white canvas under it.
    private func openTutorialSample(for guideID: String) {
        let sample = TutorialCatalog.guide(id: guideID)?.sample ?? .starterScreen
        // A guide about getting a picture IN has to start from nothing: the
        // card offering the ways in only exists while the window is empty.
        guard sample != .emptyWindow else { return }
        // A video guide brings a recording, and a recording is a document:
        // it opens here exactly as one from the Finder would.
        if sample.isVideo {
            openTutorialRecording(sample)
            return
        }
        let size = TutorialSampleScreen.canvasSize(for: sample)
        let page = TutorialSampleScreen.backgroundHex(for: sample)
        guard let blank = SolidImage.make(size: size, hex: page) else { return }
        var document = PhotonzDocument.withBaseImage(store.register(blank))
        // A redlining sample is a PICTURE, not a drawing. Measure reads the
        // pixels to find elements and gaps, so the screen is drawn once and
        // baked in; what is left live on top is only what the guide is about
        // (nothing, or the measurements it arrives with).
        let picture = TutorialSampleScreen.pictureLayers(for: sample)
        if !picture.isEmpty {
            var drawing = document
            drawing.layers.append(contentsOf: picture)
            if let flat = previewRenderer.render(drawing, store: store) {
                document = PhotonzDocument.withBaseImage(store.register(flat))
            }
        }
        document.layers.append(contentsOf: TutorialSampleScreen.layers(for: sample))
        installDocument(document, url: nil)
        if sample == .ballOfClay {
            startNew3DLayer()
            modeler?.begin(.clay)
        }
        // An icon sample is a 24 point square on a page the size of a screen,
        // which at the zoom a document opens at is a speck. The Icons track
        // teaches IN that square, so the camera goes and gets it, exactly as it
        // does for a frame made from a picked size. It has to wait for the
        // canvas to report its size, because there is no viewport to frame with
        // until then.
        if let icon = document.layers.first(where: { $0.isFrame && IconPreviews.isIconSize($0.frame.size) }) {
            // With a margin round it. It reads better than an icon framed edge
            // to edge, and it leaves a canvas step's card somewhere to sit: the
            // card is drawn INSIDE the picture and goes to the quiet part of it
            // (`TutorialCalloutLayout.insideSurface`), so an icon that filled
            // the canvas would leave no quiet part to find.
            let room = icon.frame.width / 3
            pendingFocusBox = icon.frame.insetBy(dx: -room, dy: -room)
        }
    }

    /// The document as it was last opened or saved — the clean baseline for
    /// close confirmation. Value equality means undoing back to the last save
    /// counts as clean again.
    @ObservationIgnored private var savedDocument: PhotonzDocument? { didSet { needsSavingMemo = nil } }

    /// The window hosting this editor, captured by `WindowCloseGuard` so the
    /// close confirmation can attach and the edited-dot can track dirtiness.
    @ObservationIgnored weak var hostWindow: NSWindow? {
        didSet {
            if hostWindow !== oldValue {
                watchHostWindowFullScreen()
                watchHostWindowClose()
                if handedItsFileOn { closeEmptyWindowHandedOn() }
            }
        }
    }

    /// This window was made to be handed a file (Finder, the Dock, `open`)
    /// that went to a window of its own instead: a recording. Empty, it is
    /// nothing anybody asked for, so it goes once it has a window to close.
    @ObservationIgnored private var handedItsFileOn = false

    /// A file this window was handed has gone to a window of its own. A window
    /// with no document of its own closes, now or once SwiftUI has given it its
    /// window (it has none yet when a launch-time open arrives); one holding a
    /// document stays as it was.
    func fileWentToItsOwnWindow() {
        guard document == nil else { return }
        handedItsFileOn = true
        closeEmptyWindowHandedOn()
    }

    private func closeEmptyWindowHandedOn() {
        guard handedItsFileOn, let hostWindow else { return }
        Task { @MainActor [weak self, weak hostWindow] in
            // A beat, for SwiftUI to finish the window it is building.
            try? await Task.sleep(for: .milliseconds(150))
            guard let self, self.document == nil, let hostWindow else { return }
            self.handedItsFileOn = false
            hostWindow.close()
        }
    }

    /// The window's close notice, so a closed editor gives its memory back.
    @ObservationIgnored private var closeWatch: NSObjectProtocol?
    /// Its window has closed and it has let go (`letGoOnClose`): a frame
    /// still on its way is dropped rather than kept.
    @ObservationIgnored private(set) var windowClosed = false

    private func watchHostWindowClose() {
        if let closeWatch { NotificationCenter.default.removeObserver(closeWatch) }
        closeWatch = nil
        guard let hostWindow else { return }
        closeWatch = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: hostWindow, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.letGoOnClose() }
        }
    }

    /// The window has closed: give back the pictures, the frames and every
    /// cache now, rather than whenever the last thing holding this editor lets
    /// go. Something always can: SwiftUI's menu commands keep the last focused
    /// editor, AppKit keeps a closed window a while, and on 2026-10-23 a
    /// probe that opened and closed a 12-megapixel picture five times was at
    /// 1.9 GB because every closed editor still held its store and its frame
    /// buffer. The document and its undo history stay (they hold no pixels),
    /// so nothing reading this editor after the close trips over a nil.
    func letGoOnClose() {
        if let closeWatch { NotificationCenter.default.removeObserver(closeWatch) }
        closeWatch = nil
        // First, before the window is gone: nothing it was playing goes on
        // without it (`EditorState+ClosePlayback`).
        stopEverythingPlayingForClose()
        // AppKit keeps a closed window a while, and its first responder is
        // the canvas, whose closures hold this editor.
        hostWindow?.makeFirstResponder(nil)
        windowClosed = true
        scheduler = nil
        renderedImage = nil
        crispTile = nil
        crispTileViewport = nil
        shownDrawnDocument = nil
        thumbnailCache = [:]
        flatPictureMemo = [:]
        timelineRowChores.letGo()
        tileRenderer.letGo()
        previewRenderer.letGo()
        movieFramesStorage?.stop()
        store.removeAll()
        modelerBodies.forget()
        canvasRests = false
        MemoryRelief.giveBackSoon()
    }

    /// Memory is short on the Mac: drop what is only kept to be quick, all of
    /// which is drawn again when next needed (`MemoryRelief`).
    func letGoOfCaches() {
        movieFramesStorage?.closeRestPasses()
        ask.card.letGoOfPictures()
        thumbnailCache = [:]
        flatPictureMemo = [:]
        tileRenderer.letGo()
        previewRenderer.letGo()
    }

    /// Every editor seeded with a document that is still alive.
    static var liveEditors: [EditorState] { seeded.allObjects }

    /// The window fills the screen right now, read off the window's own
    /// notices (`EditorState+FullScreen`), so the View menu's row and the
    /// player's controls follow it however full screen was reached.
    var isWindowFullScreen = false
    /// The player's controls faded away, and the pointer hidden over the
    /// picture, while a video is watched with nothing happening
    /// (`PlayerControlsFade`).
    var arePlayerControlsTuckedAway = false
    @ObservationIgnored var fullScreenNotices: [NSObjectProtocol] = []
    /// Where the window is sliding to, full screen or back, while it slides.
    @ObservationIgnored var fullScreenSlideTarget: Bool?
    /// Where a press made during the slide wants it to end up.
    @ObservationIgnored var fullScreenAskedDuringSlide: Bool?
    /// The one look at the pointer a player window takes, five times a
    /// second (`EditorState+PlayerControlsFade`).
    @ObservationIgnored var playerControlsWatch: Timer?
    /// Where that look last found the pointer over the window, in the
    /// window's own coordinates, or nil when it was somewhere else.
    @ObservationIgnored var playerPointerLastSeen: CGPoint?
    /// When a person last did something to the player (`CACurrentMediaTime`).
    @ObservationIgnored var playerIdleSince: CFTimeInterval = 0
    /// Whether it was playing at the last look, so play starting or stopping
    /// counts as something done.
    @ObservationIgnored var playerWasPlaying = false
    /// The faded controls are hiding the pointer too: it rests on the picture.
    @ObservationIgnored var playerHidesPointer = false
    /// What held the controls up at the last look, if anything.
    @ObservationIgnored var playerControlsHeldBy: String?

    /// Every editor a window has been seeded with, held weakly, so opening a
    /// file can find the window already holding it (`windowHolding`).
    @ObservationIgnored private static var seeded = NSHashTable<EditorState>.weakObjects()

    /// The open window whose document IS `url`: saved there, or opened from
    /// it. Opening that file again comes back to this window rather than
    /// putting the same file in a second one, the way any Mac app does.
    static func windowHolding(_ url: URL) -> NSWindow? {
        let file = url.standardizedFileURL
        return seeded.allObjects.first { editor in
            guard editor.document != nil, let window = editor.hostWindow, window.isVisible else { return false }
            return (editor.documentURL ?? editor.openedFileURL)?.standardizedFileURL == file
        }?.hostWindow
    }

    /// The throwaway editor `EditorWarmUp` builds at launch and never shows.
    /// Its canvas joins a window nobody sees, and it must never take that
    /// window as its own or announce itself as an open editor.
    @ObservationIgnored var isWarmUp = false

    /// The short id an agent names this window's document by (`AgentDocuments`).
    @ObservationIgnored var agentID: String?
    /// The window identity this editor was seeded from, nil for one that never
    /// was (a file handed to the app as it starts). An agent that opened a
    /// window finds its editor by this, never by "the first new one": two
    /// agents opening windows at the same moment would each take whichever
    /// came up first (`AgentDocuments.editor(seededFrom:)`).
    @ObservationIgnored var seededFrom: EditorWindowID?
    /// True while an agent's command runs (`AgentWork.runCommand`). A command
    /// that asks a person a question first (Turn into Picture, Turn into Path)
    /// does not ask an agent: the agent's one undo step is its way back.
    @ObservationIgnored var agentIsRunning = false
    /// Ask in this window: the composer, the plan and running it
    /// (`AskSession`, `docs/design/ask.md`). Observed through its own fields.
    @ObservationIgnored let ask = AskSession()

    /// Whether closing this window would lose work.
    var hasUnsavedChanges: Bool { saveAffordance.asksBeforeClosing }

    /// What Save means for this window right now: the ONE answer the File menu
    /// and the close confirmation both read, so they can never contradict each
    /// other (`SaveAffordance`). An image save is synchronous, so there is no
    /// commit in flight to report.
    var saveAffordance: SaveAffordance {
        // A recording that has never been saved as a project saves as one:
        // Command S on a video saves the project and never writes over the
        // recording (the card answered 2026-09-25). Save is live and opens the
        // save box, as it does on any untitled document, and an edited one's
        // close sheet offers Export beside Save (`unsavedRecording`). Once
        // saved it is an ordinary package and Save writes it in place.
        .forDocument(isLoaded: document != nil, hasChanges: documentNeedsSaving,
                     isSaving: false,
                     isUnsavedRecording: isRecordingDocument)
    }

    /// Kept for the document it was answered for: five views ask after every
    /// edit, and each answer compared every clip of an hour long edit.
    private var documentNeedsSaving: Bool {
        guard let document else { return false }
        if let kept = needsSavingMemo, kept.document.sharesWorkedOutAnswers(with: document),
           kept.document == document { return kept.answer }
        let answer = ClosePrompt.needsSavePrompt(current: document, savedBaseline: savedDocument)
        needsSavingMemo = (document, answer)
        return answer
    }
    @ObservationIgnored private var needsSavingMemo: (document: PhotonzDocument, answer: Bool)?

    /// The document was persisted somewhere the user considers safe (package
    /// save, capture-history save): the current state becomes the clean baseline.
    func markSaved() {
        savedDocument = document
    }

    /// A change that came from outside this document AND is not work anybody
    /// did: the words the app read off a picture in the background
    /// (`EditorState+RunWords`).
    ///
    /// It records no undo step, like anything else from outside, and it moves
    /// the clean baseline with it, which nothing else does. That second half
    /// is the whole point: a file must not acquire an edited dot, or a save
    /// prompt on close, because the app read something while nobody was
    /// looking. The reading rides along with the next save the person makes,
    /// and until then it is exactly as free as it was before it was written
    /// down.
    @discardableResult
    func applyWithoutMarkingEdited(_ update: (inout PhotonzDocument) -> Void) -> Bool {
        guard applyOutsideHistory(update) else { return false }
        if var baseline = savedDocument {
            update(&baseline)
            savedDocument = baseline
        }
        return true
    }

    // MARK: - State the intent extensions work on
    //
    // An extension cannot hold a stored property, so the state behind the
    // intents in the EditorState+*.swift files lives here with the rest of
    // the state. Each one sits next to the doc comment it arrived with.

    var storedMeasureToolMode: MeasureToolMode = {
        let raw = UserDefaults.standard.string(forKey: EditorState.measureModeKey) ?? ""
        return MeasureToolMode(rawValue: raw) ?? .distance
    }() {
        didSet { UserDefaults.standard.set(storedMeasureToolMode.rawValue, forKey: Self.measureModeKey) }
    }

    /// Which rung of the detected element ladder Size mode is showing, moved by
    /// `[` and `]`. Session chrome; clamped against the live candidate list by
    /// the canvas, so a level that outruns a simpler element just pins to its
    /// outermost rung.
    var measureCandidateLevel: Int = 0

    /// Current: once the first caliper lands in this document, the measure hint
    /// chip is gone for good — deleting every measurement doesn't bring it back.
    /// Session-scoped on purpose: hint state is chrome and never persists into
    /// the document.
    var measureHintDismissed = false

    /// Next (`next-measure-modes`): the mode hint that is up right now, if any.
    /// Raised on pickup and on every mode change, and dropped by its own clock
    /// (`MeasureModeHint.lifetime`) or by the measurement it was explaining.
    var measureModeHint: MeasureModeHint?
    var measureModeHintTimer: Task<Void, Never>?

    /// Next (`next-pen`): the line the Pen's chip is showing, which changes as
    /// the path grows. The canvas owns the session and pushes the line here, so
    /// the chip and the drawing can never disagree about how far along it is.
    var penHint: String?

    /// Next (`next-reshape-a-path`): the line the chip shows while a path's
    /// points are on the canvas, which changes with how many of them are
    /// picked. Nil when no path is showing its points, which is also what
    /// takes the chip down.
    var pathEditHint: String? {
        didSet {
            // "Turned into a path" is about a moment, and the moment is over
            // the instant the canvas has something to say about a point you
            // picked: from there on the chip belongs to the point in your hand.
            guard let pathEditHint, pathEditHint != PathEditHint.opening,
                  pathEditHint != PathEditHint.penOpening else { return }
            if turnedIntoPathNotice != nil { turnedIntoPathNotice = nil }
        }
    }

    /// Next (`next-turn-into-path`): the one line saying a shape has just
    /// BECOME a path, up from the turn until the first point is picked.
    ///
    /// It is here rather than pushed from the canvas because the canvas only
    /// knows what is picked, not how it got there (`PathEditHint.justTurned`).
    var turnedIntoPathNotice: String?

    /// The modelling view, while it is up in place of the canvas
    /// (`ModelingView`, `next-modeler`).
    var modeler: ModelerController?
    /// The room the modelling view's bar needs, 0 with the view closed: a
    /// window narrower than its bar cut Push off one end and Done off the other.
    var modelerBarRoom: CGFloat = 0
    /// The picture's tool bar is fading out over the modelling view's for the
    /// first moments of stepping in (`ModelerDoor`): one calm swap, never both
    /// tool sets at once and never no bar.
    var pictureBarLeaving = false
    /// The picture's bar has begun to fade: set by the modelling view once it
    /// has drawn, because opening it holds the main thread for a moment and a
    /// fade started at the click would be over before anybody saw it.
    var pictureBarFaded = false
    /// The picture's bar width when the modelling view opened: the modelling
    /// bar's glass starts there and reshapes to its own. Taken once.
    @ObservationIgnored var modelerBarArrival: CGFloat?

    /// Next (`next-measure-panel`): the "Copied" notice that is up right now,
    /// if any. Raised by Copy as Spec List, Copy Measurement and Copy Image,
    /// and dropped
    /// by its own clock (`CopyConfirmation.lifetime`). It shares the
    /// canvas-bottom slot with the mode hint: whichever was raised last is the
    /// one on screen, so two pills never stack.
    var copyConfirmation: CopyConfirmation?
    var copyConfirmationTimer: Task<Void, Never>?
    /// The pointer is resting on a pill that carries a button, so its clock is
    /// stopped (`holdCanvasNotice`). Nothing but a pill with a button holds.
    var canvasNoticeHeld = false

    /// The document as a notice carrying Undo left it (Next,
    /// `next-notices-say-what-happened`). The button undoes only while the
    /// document is still exactly this, so an edit made in the seconds the pill
    /// is up is never what its Undo takes off.
    @ObservationIgnored var canvasNoticeUndoes: PhotonzDocument?

    /// The saved colours this window has already said could not come along
    /// (`announceArmedColorStyleLeftBehind`). One line the first time you draw
    /// with a name this picture cannot give that part of the shape, and nothing
    /// on the nine shapes after it. Cleared when another document takes the
    /// window, because the sentence is about THIS one.
    var announcedColorStyleNotices: Set<AnnouncedColorStyleNotice> = []

    /// The tool options' Show filter. Session chrome like a temporary eye-off:
    /// never persisted, never in the model, and exports render the document
    /// itself so every visible layer stays in them regardless.
    var measureShowFilter: MeasureShowFilter = .all

    /// The floating tool bar's measured width, reported by the editor view so
    /// the legend can keep clear of it. Zero until the first measurement, and
    /// the placement then reserves the whole budget. Session chrome only.
    var toolBarWidth: CGFloat = 0

    /// The tool settings capsule's measured size, reported by the editor view.
    /// Zero when there is no capsule (the flag is off, or the tool in hand has
    /// nothing to set), which is what every bottom overlay tests to decide
    /// whether it has one more row to clear. Session chrome only.
    var toolSettingsSize: CGSize = .zero

    /// Where the bottom of the canvas put its pieces, in canvas view points:
    /// the modal tool's capsule, the notice pill and the caption boxes, as
    /// `CanvasFootStack` last laid them out. Read by walks, which fail if two
    /// of them overlap. Session chrome only.
    @ObservationIgnored var canvasFootReading = CanvasFootReading()

    /// The selected caliper's live label-size preview during a slider drag (no
    /// history); the canvas overlay reads it so the pill resizes live.
    var measureLabelPreview: (id: UUID, scale: CGFloat)?

    /// Photoshop-style foreground/background fill pair, shared across windows
    /// via UserDefaults. Defaults: black over white, like Photoshop's D.
    var foregroundFillHex: String = UserDefaults.standard.string(forKey: EditorState.foregroundFillKey) ?? "#000000" {
        didSet {
            UserDefaults.standard.set(foregroundFillHex, forKey: Self.foregroundFillKey)
            // Over a video a title starts white rather than in the foreground
            // colour, but a colour picked while the video is open is still the
            // colour the next title types in, as it is in Photoshop.
            if foregroundFillHex != oldValue, usesTitleLook, textStyles.colorHex != foregroundFillHex {
                textStyles.colorHex = foregroundFillHex
            }
        }
    }
    var backgroundFillHex: String = UserDefaults.standard.string(forKey: EditorState.backgroundFillKey) ?? "#FFFFFF" {
        didSet { UserDefaults.standard.set(backgroundFillHex, forKey: Self.backgroundFillKey) }
    }

    /// In-flight region content move: the region's pixels lifted from the
    /// target layer. `holed` is the layer bitmap with the region removed
    /// (transparent, or BG color on the locked Background); `content` is the
    /// extracted pixels; `contentFrame` is where they sit in DOC coords.
    var regionMove: (targetID: UUID, content: CGImage, contentFrame: CGRect,
                             holed: CGImage, copy: Bool)?

    /// The groups whose contents are showing in the layers list. Interface
    /// state, not document state: opening a group is not an edit, so it never
    /// touches the file or the undo stack, and it survives selection changes,
    /// undo and redo for as long as the window is open.
    ///
    /// It also survives quitting. Which groups a file had open is filed beside
    /// the document in the app's own settings (`OpenGroupMemory`), the same
    /// place the app already keeps which panels were showing and how wide they
    /// were, so a picture opens looking the way you left it without a byte of
    /// it living in the file.
    var expandedGroupIDs: Set<UUID> = [] {
        didSet {
            guard !isRestoringOpenGroups, expandedGroupIDs != oldValue else { return }
            rememberExpandedGroups()
        }
    }

    /// True only while the open groups are being reset or read back for a
    /// document that is arriving, so setting them up cannot overwrite the
    /// record of the file that is leaving.
    @ObservationIgnored var isRestoringOpenGroups = false

    /// The rows the layers list has been asked to bring into view, and the tick
    /// that says it is a FRESH ask.
    ///
    /// Picking something on the canvas and finding its row off the bottom of a
    /// long list is the list and the canvas saying two different things, so
    /// every path that moves the selection ends up here
    /// (`revealInLayersList`). The tick matters because the same layer can be
    /// asked for twice — pick it, scroll away by hand, pick something else,
    /// pick it again — and the second ask has to read as an ask rather than as
    /// an unchanged value.
    ///
    /// What the list does about it is the list's own business: a row already on
    /// screen never moves it (`LayerListMetrics.revealOffset`).
    var layersListReveal: LayersListReveal?

    /// One "show me these rows", and which ask it is.
    struct LayersListReveal: Equatable {
        var ids: Set<UUID>
        var tick: Int
    }

    /// The mark the right hand panel wears while something is held over it —
    /// who armed it, and the deadline that clears it when the drag ends without
    /// telling anyone. See `PanelDropMarking`.
    var panelDropMarking = PanelDropMarking()

    /// The row the layers list is holding while one is being carried up or
    /// down it, and the deadline that puts it down when the drag ends without
    /// telling anyone. It sits beside the panel's mark rather than inside the
    /// list because the two go stale for exactly the same reasons and one
    /// watch settles both. See `LayerRowInHand`.
    ///
    /// Not watched: the deadline in it is pushed out on every frame of a drag.
    /// The list reads the two published values under it instead, which change
    /// only when the picture does. See `publishRowInHand`.
    @ObservationIgnored var panelRowInHand = LayerRowInHand()

    /// The row being carried up or down the layers list right now, nil when the
    /// list is holding nothing. What decides whether a drag over a row is a
    /// reorder or something arriving from outside. Written only by
    /// `publishRowInHand`.
    var layerRowInHand: UUID?
    /// A row of the layers list lifted and carried by the pointer, with the
    /// rows around it opening the gap it will land in (Next). On the editor so
    /// a scripted walk drives the very drag a hand does. A constant: the
    /// session watches its own parts, so the editor never redraws for it.
    let layerRowDrag = LayerRowDragSession()
    /// A track lifted by its header and carried up or down the timeline, the
    /// same way (`TrackRowDragSession`).
    let trackRowDrag = TrackRowDragSession()

    /// Where the carried row would land, which is what the reorder line in the
    /// list draws. Written only by `publishRowInHand`.
    var layerRowLanding: LayerDrop?

    /// What the last right click on the picture was aimed at: the layer under
    /// the pointer and everything the menu about it acts on, or the canvas
    /// itself. Set by the canvas the instant the menu is asked for and read
    /// while it is being built, so the menu is about where the pointer WAS
    /// rather than about whatever was picked last. See `CanvasMenuAim` and
    /// `EditorState+CanvasMenu.swift`.
    ///
    /// Not watched: nothing on screen draws from it except the menu, and the
    /// menu is built fresh out of the tracking loop every time it opens. Left
    /// observable it would re-run the canvas body on every right click, which
    /// is exactly what `EditorCanvasSurface` exists to stop.
    @ObservationIgnored var canvasMenuAim: CanvasMenuAim = .canvas
    /// Where on the picture that right click landed, in document points, so a
    /// row like Punch In can aim at the spot the pointer was on. Not watched,
    /// for the same reason.
    @ObservationIgnored var canvasMenuPoint: CGPoint?

    /// The mark ONE row in the layers list wears while a saved text style is
    /// held over it, and the deadline that takes it away when the drag ends
    /// without telling anyone. A style aimed at a row lights up that row and
    /// not the whole panel, which is why it is its own mark rather than the
    /// panel's. See `StyleRowMarking`.
    ///
    /// Not watched: the deadline in it is pushed out on every frame of a drag.
    /// The list reads `layerRowStyleDrop` instead, which changes only when the
    /// picture does.
    @ObservationIgnored var styleRowMarking = StyleRowMarking()

    /// The row a style is over and what letting go there would do, which is
    /// what the row's ring and the line at the foot of the panel draw. Written
    /// only by `publishStyleRowDrop`.
    var layerRowStyleDrop: StyleRowDrop?

    /// The one line a colour drop target is saying right now, and where the
    /// target it is about sits in the window.
    ///
    /// Every colour target already works out the whole sentence before the
    /// pointer is let go — that is what `ColorDrop.answer` is — and until this
    /// existed nobody ever saw it: the swatch lit up and said nothing, and a
    /// swatch that stayed dark said nothing at all. One piece of state for all
    /// of them, because the pill is drawn once, over the whole window, rather
    /// than by each swatch inside a column too narrow to hold a sentence.
    /// Written only by `sayColorDrop(_:over:)`.
    var colorDropNote: ColorDropNote?

    /// The tick that keeps `panelDropMarking`, `panelRowInHand` and
    /// `styleRowMarking` honest, running only while there is a mark to take
    /// away or a row to put down. See `startPanelDropWatch`.
    @ObservationIgnored var panelDropWatch: Task<Void, Never>?

    /// The group the pointer is currently INSIDE, or nil for the canvas.
    ///
    /// A click picks the outermost thing you are not already inside, so this is
    /// the whole of what "inside" means: a double click sets it (going one
    /// level deeper), Escape clears one level of it, and clicking anywhere
    /// outside drops it. Nothing about it is stored in the document — step out
    /// and the tree is exactly what it was.
    var groupContextID: UUID?

    /// The icon frame the pointer is resting in, echoed up from the canvas
    /// while the pointer is over it (`next-icon-frames`). Nil when the pointer
    /// is out on bare canvas or over a screen.
    ///
    /// What it is for is the tool bar's Width row. The row reads the weight a
    /// line will really land at, and it learns which icon it is speaking for
    /// from whatever is picked inside that icon. Pick nothing at all and there
    /// was nothing left to ask, so the row went back to reading the armed 4
    /// while a line drawn into a 24 pixel frame still landed at 2.
    ///
    /// It KEEPS its last answer once the pointer leaves the canvas entirely,
    /// rather than going blank. Reading the Width row means reaching up to the
    /// tool bar, and a number that changed on the way to being read would be
    /// no better than the one this replaced.
    ///
    /// The icon previews strip reads it too, for the same reason and with the
    /// same memory behind it (`iconPreviewFrameID`).
    var pointerIconFrameID: UUID? {
        didSet {
            if oldValue != pointerIconFrameID { noteIconPreviewFocus() }
        }
    }

    /// The last icon frame the previews strip had an answer for, so that
    /// clicking empty canvas or pressing Escape does not take the pictures
    /// away at the one moment they are worth most. Maintained by
    /// `noteIconPreviewFocus()`; the rule that reads it is
    /// `PhotonzDocument.iconPreviewFrameID(picked:pointerIn:remembered:)`,
    /// which drops an icon that is no longer in the document.
    ///
    /// Per window and never written down: which icon you were last looking at
    /// is where you are right now, not something about the picture.
    var lastIconPreviewFrameID: UUID?

    /// A component whose Name field should be waiting for typing, set by the
    /// command that just made it. The Component section consumes it and puts it
    /// back to nil, so it fires once rather than every redraw.
    ///
    /// This is the New Folder idiom: the thing appears already named, with the
    /// name selected, so naming it is typing and ignoring it is fine. It is the
    /// Component section's field rather than the layers row because that field
    /// visibly IS a field, focus ring and all, and a row that silently became
    /// editable is a row nobody knows they can type in.
    var componentAwaitingName: UUID?

    /// What is typed in the layers list's find field, empty when nothing is
    /// (`next-find-a-layer`). While it holds anything the list shows only the
    /// layers whose row says it, flat and at any depth, so one label in a
    /// hundred and forty is reached by typing rather than by scrolling.
    ///
    /// Per window and never written down: a search is where you are looking
    /// right now, not something about the picture. Closing the window or
    /// opening another file leaves nothing behind.
    var layerSearchQuery = ""

    /// A layer whose row in the Layers or Measurements list should open its
    /// rename field, set by the Rename command. Whichever list is showing that
    /// row consumes it and puts it back to nil, so it fires once rather than
    /// every redraw. Same idiom as `componentAwaitingName` above, and the way a
    /// walk reaches a field that only exists while you are renaming.
    var layerAwaitingRename: UUID?

    /// Which color well has its picker open, by the key the well gives itself
    /// ("selection.fill", "shadow", "backdrop"). Nil means none.
    ///
    /// One field rather than a flag inside each well, for two reasons: two
    /// pickers can never be open at once, and a walk can open one from outside
    /// the dock, which the pointer cannot reach.
    var openColorWell: String? {
        didSet {
            // The let-go line belongs to the picker session that caused it:
            // opening another well, or shutting this one, is where it ends.
            if openColorWell != oldValue { toolColorStyleLetGo = nil }
        }
    }

    /// The saved colour the tool let go of inside the picker that is open right
    /// now, if it just let go of one (`ToolColorStyleNotice`).
    ///
    /// It stands in the row the name was in, so the answer arrives where the
    /// eye already is. The canvas pill cannot do this one: the picker that
    /// caused it is open on top of the canvas and covers the pill.
    var toolColorStyleLetGo: ToolColorStyleNotice?

    /// The color row that is asking for a name right now, raised by its Save as
    /// Style button and lowered when the name lands, when Escape drops it, or
    /// when the selection moves on. It lives here rather than inside the row so
    /// only one field is ever open, and so a walk can open one.
    var colorStyleNaming: ColorStyleNamingRequest?

    /// True while the Style row in the Text section is asking for a name. There
    /// is only ever one such row on screen — it speaks for whatever text is
    /// picked — so unlike the colour rows it needs no address, just a flag. It
    /// lives here for the same two reasons: one field open at a time, and a
    /// walk can open it.
    var isNamingTextStyle = false
    /// The Line row whose saved stroke is being named, or nil.
    var namingSavedStrokeRow: String?
    /// Whether the Pen's Width, and its ink, were set by hand on the tool bar
    /// since the last path landed. The icon's line gives way to both for the
    /// next path (`IconLine.swift`); a weight remembered from last week does
    /// not count, or that row's number would outrank every icon there is.
    var penKeepsOwnWidth = false
    var penKeepsOwnInk = false

    /// Which effect row's Style field is asking for a name right now, by
    /// `LayerEffectRow.id`. Unlike the text one it needs an address: the
    /// Effects list can hold several rows at once and each has its own Style
    /// row. It lives here for the same two reasons the others do: one field
    /// open at a time, and a walk can open it.
    var namingEffectStyleRow: String?

    /// Which effects in the Effects list are folded shut right now, by
    /// `LayerEffectRow.id`.
    ///
    /// An effect is a small pane with a chevron (2026-09-08), so it has to
    /// remember whether you folded it while you go on working on the layer.
    /// It lives here rather than in the row's own `@State` because a row is
    /// rebuilt every time anything about the selection changes, and because a
    /// row's id repeats from layer to layer — `shadow.0` is the first shadow of
    /// whatever is picked — so view state would silently carry a fold across to
    /// another shape.
    ///
    /// Emptied whenever the picked layers change, and whenever the list itself
    /// is added to, taken from or reordered. A `LayerEffect` carries no
    /// identity of its own, so a row is known by its PLACE: take the first of
    /// two shadows out and the survivor inherits the id of the one that left,
    /// which would show it folded because its neighbour was. Everything opening
    /// after a structural change is never wrong; a fold landing on the wrong
    /// effect is.
    private(set) var foldedEffectRows: Set<String> = []

    /// Whether one effect's settings are folded away.
    func isEffectFolded(_ row: LayerEffectRow) -> Bool {
        foldedEffectRows.contains(row.id)
    }

    /// The effect whose settings have just been opened and are waiting to be
    /// brought into view, by `LayerEffectRow.id`.
    ///
    /// Opening an effect is a command you just issued, so it may scroll the
    /// panel — the one thing the reveal rules allow to. Folding one is not:
    /// nothing appears, so nothing has to be found, and a panel that jumped
    /// every time you tidied a list away would be worse than the hunt this
    /// fixes.
    private(set) var effectToReveal: String?

    /// ⌘R has asked for the speeds of the piece in hand, and the panel's
    /// Speed dropdown has not opened yet (`EditorState+SpeedKey`). A flag
    /// rather than a count, because the dropdown may not exist when it is
    /// raised: a folded Time section, or a panel that was hidden, builds it a
    /// pass or two later, and it opens when it is built.
    var pendingClipSpeedChoices = false

    /// The speed stop picked on a clip's piece, for the panel's Speed stop
    /// rows (`EditorState+SpeedStops`). Nil, or a pick on another piece,
    /// means the stop nearest the playhead.
    var pickedSpeedStop: PickedSpeedStop?

    /// The effect you last opened, by `LayerEffectRow.id`, for as long as it
    /// stays open.
    ///
    /// `effectToReveal` above is a one-shot errand and is cleared the moment
    /// the panel has run it. This one lasts, because the panel keeps room for
    /// the effect you are working on for as long as you are working on it: let
    /// it go with the errand and the dock would draw the effect whole for a
    /// quarter of a second and then cut it in half again.
    ///
    /// Nil means nobody has said which one, and the dock falls back to the
    /// first open effect in the list. See `DockHeightBudget.paneListFloor`.
    private(set) var openedEffectRow: String?

    /// The chevron on an effect's heading.
    func toggleEffectFolded(_ row: LayerEffectRow) {
        if foldedEffectRows.contains(row.id) {
            foldedEffectRows.remove(row.id)
            effectToReveal = row.id
            openedEffectRow = row.id
        } else {
            foldedEffectRows.insert(row.id)
            // Folding the very effect that was still waiting to be shown: it
            // is gone again, so there is nothing left to scroll to.
            if effectToReveal == row.id { effectToReveal = nil }
            // ...and nothing left to keep room for, so the room goes back to
            // whatever is still open above it.
            if openedEffectRow == row.id { openedEffectRow = nil }
        }
    }

    /// The plus has just added an effect. The settings that came with it are as
    /// new to the panel as the ones a chevron opens, so they get the same two
    /// things: the room the Effects list keeps for the effect being worked on,
    /// and a scroll to put them on screen.
    ///
    /// Without this, adding a second effect to a short window showed its
    /// heading and left its Color, Kind, Size, Softness and Opacity below the
    /// bottom edge of the list, with nothing scrolling to them: you had added
    /// something and there was nothing to set on it.
    ///
    /// Called AFTER the add, because a row is known by its PLACE and the place
    /// does not exist until the effect does. The new one is the last of its
    /// kind: a countable effect is appended to the list, and a pinned one (a
    /// blur) is the only one of its kind there can be.
    func revealAddedEffect(_ kind: EffectKind) {
        guard let row = layerEffectRows.last(where: { $0.kind == kind }) else { return }
        effectToReveal = row.id
        openedEffectRow = row.id
    }

    /// The panel has dealt with the reveal, whether or not it had to move.
    func effectRevealHandled() { effectToReveal = nil }

    /// Counts the audio effects put on from the Audio Effects plus, so the
    /// panel can bring the row that just arrived into view: the section sits
    /// under the sound's other sections, and an add whose row lands below the
    /// panel's bottom edge changed nothing anybody could see but a count.
    private(set) var soundEffectsAdded = 0

    func revealAddedSoundEffect() { soundEffectsAdded += 1 }

    /// The Audio Effects rows whose settings are folded away. By kind, since
    /// a sound holds at most one of each, so a fold can never land on the
    /// wrong row the way a place-keyed picture effect's could.
    private(set) var foldedSoundEffects: Set<SoundEffectKind> = []

    func toggleSoundEffectFolded(_ kind: SoundEffectKind) {
        if foldedSoundEffects.contains(kind) {
            foldedSoundEffects.remove(kind)
        } else {
            foldedSoundEffects.insert(kind)
        }
    }

    /// Called when what the list holds, or which layers it speaks for, has
    /// changed under the folds. Written only when there is something to clear:
    /// `@Observable` tells every reader about a write whether or not the value
    /// moved, and this one sits on the selection's hot path.
    func forgetEffectFolds() {
        // A reveal is about one effect in one list; the list has just changed
        // under it, so the request goes with the folds it belonged to, and so
        // does the room the dock was keeping for it.
        if effectToReveal != nil { effectToReveal = nil }
        if openedEffectRow != nil { openedEffectRow = nil }
        guard !foldedEffectRows.isEmpty else { return }
        foldedEffectRows = []
    }

    /// The color let go of on the Library shelf that is waiting for a name.
    ///
    /// A second piece of state rather than a case of the request above,
    /// because the two have different lifetimes: a row's half-typed name
    /// belongs to the layers that were picked when it opened and goes when the
    /// selection moves on, while a color dropped on the shelf is about nothing
    /// but itself and stays put until it is named or dropped.
    var colorStyleShelfNaming: DroppedColorNaming?

    /// A colour drag in flight: the paint being pushed at the canvas frame by
    /// frame, held out of history until the drag is let go of.
    ///
    /// Deliberately NOT what `selectionPaint` reads. That reading is what the
    /// picker is opened on, and a picker reopened on its own live frames would
    /// hand the ramp's selection back to the first stop halfway through a pull.
    /// The document stays the opening colour for the whole gesture; only the
    /// canvas and the row's chip follow.
    var paintPreview: (slot: ColorSlot, ids: [UUID], paint: Paint)?
    /// The same thing for a colour knob on a copy, keyed by the knob rather
    /// than by a slot: the row paints the copies' answers, not their layers.
    var knobPaintPreview: (instances: [UUID], property: UUID, paint: Paint)?

    /// Exposes one layer inside an original as a knob.
    /// A knob the author just added and has not named yet, so its name field
    /// can take the focus with its text selected. Same New Folder idiom the
    /// component's own Name field follows: a knob lands with a name that says
    /// what it does ("Wording"), and saying what it IS is one word of typing.
    var componentPropertyAwaitingName: UUID?

    /// A version the author just added and has not named yet, so the Version
    /// field on the original's section can take the focus with its text
    /// selected. The same New Folder idiom as the component's own name: a
    /// version lands called "Version 2", and calling it "Disabled" is one word
    /// of typing.
    var componentVersionAwaitingName: UUID?

    /// A variant question the author just added beside the first and has not
    /// named yet, so its name field takes the focus with "Size" selected.
    var componentVariantPropertyAwaitingName: UUID?

    /// The piece somebody last tried to type over and could not, when the
    /// original could still be given a knob for it. It puts the offer on the
    /// copy's own section, which is what the notice tells them to look at: the
    /// piece itself is never selected, so there is nowhere else to put it.
    var wordingOffer: ComponentPiece?

    /// The size the next frame gets when it is dropped with a plain click, and
    /// what the New Frame dialog opens on: whatever you made last, so building
    /// a second phone screen costs one click.
    static let lastFrameSizeKey = "frames.lastSize"
    @ObservationIgnored
    @AppStorage(EditorState.lastFrameSizeKey) var lastFrameSizeRaw = ""

    /// Every copy this window has pasted off the clipboard as it stands now,
    /// in the order they landed. Pasting again steps past the last of them, so
    /// a run of ⌘V walks down the picture instead of stacking every copy in one
    /// spot where only the layers list shows anything happened (`PasteCascade`).
    ///
    /// The clipboard's change count is what makes it "the same paste again":
    /// copying anything else, here or in another app, starts the ladder over.
    var pasteLadder: (clipboard: Int, rungs: [(layer: UUID, frame: CGRect)])?

    /// The tool the last run of pastes took out of your hand, waiting to be
    /// given back if you undo that run (`PasteToolReturn`). Cleared by any
    /// other edit and by picking a tool yourself, so a tool never arrives back
    /// unasked.
    var pasteToolReturn: PasteToolReturn?

    // MARK: - Layered sidecar (rich format next to the flattened capture)

    /// The layered `.photonz` sidecar for a flattened media file: same folder,
    /// same basename. Saving a capture flattens it into the PNG; the sidecar is
    /// what lets the layers come back on the next edit.
    static func sidecarURL(for mediaURL: URL) -> URL {
        mediaURL.deletingPathExtension().appendingPathExtension("photonz")
    }

    private static func modificationDate(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    /// Opens an image file, preferring its layered sidecar when one exists and
    /// isn't stale (the PNG was rewritten by something else since the sidecar
    /// was saved — then the PNG is the truth and the layers are gone).
    private func openImageOrSidecar(at url: URL) {
        let sidecar = Self.sidecarURL(for: url)
        if url.pathExtension.lowercased() != "photonz",
           let sidecarDate = Self.modificationDate(sidecar),
           let mediaDate = Self.modificationDate(url),
           sidecarDate >= mediaDate.addingTimeInterval(-2),
           let document = try? PackageIO.read(from: sidecar, into: store) {
            // documentURL stays nil: ⌘S keeps meaning "save back to the capture
            // file (and refresh this sidecar)", not "save the package in place".
            installDocument(document, url: nil)
            return
        }
        openImage(at: url)
    }

    /// The window structure a clicked window's capture kept beside its file
    /// (in its layered sidecar), for the picture `ref` read from it. Nil when
    /// there is no sidecar, it is stale, or it kept none for a picture this
    /// size. Only the document is read, never its bitmaps.
    func keptStructure(besidePicture url: URL, ref: ImageRef) -> ScreenStructure? {
        let sidecar = Self.sidecarURL(for: url)
        guard url.pathExtension.lowercased() != "photonz",
              let sidecarDate = Self.modificationDate(sidecar),
              let mediaDate = Self.modificationDate(url),
              sidecarDate >= mediaDate.addingTimeInterval(-2),
              let saved = try? PackageIO.readDocument(from: sidecar) else { return nil }
        return ScreenStructure.kept(in: saved, forPixelSize: ref.pixelSize)
    }

    /// Auto-saves the layered document next to a flattened capture file, so
    /// reopening that capture recalls the layers instead of baked pixels.
    private func writeCaptureSidecar(nextTo mediaURL: URL) {
        guard let document else { return }
        try? PackageIO.write(document, store: store, to: Self.sidecarURL(for: mediaURL))
    }

    #if PHOTONZ_PLAYTEST
    /// Probe only: keeps the layers beside the picture this window was opened
    /// from, the same write a saved capture makes. A walk needs it because the
    /// ordinary Save As puts up a dialog, and a background process cannot
    /// answer one.
    func playtestSaveLayers() {
        guard let openedFileURL else { return }
        writeCaptureSidecar(nextTo: openedFileURL)
        markSaved()
    }
    #endif

    /// A "Save to Capture History" landed at `url` (override or save-as-new):
    /// adopt it as this window's source, refresh the layered sidecar, and mark
    /// the window clean.
    func savedToCaptureHistory(at url: URL) {
        sourceCaptureURL = url
        writeCaptureSidecar(nextTo: url)
        markSaved()
    }

    /// Edit Original's own space, while one is open: the document you came
    /// from, waiting under it (`EditorState+OriginalSpace`). Nil the rest of
    /// the time, which is almost always.
    var originalSpace: OriginalSpaceSession?

    /// Puts a different stack under the window, for Edit Original's space and
    /// for coming back out of it, and resets what belonged to the picture that
    /// was showing: the selection, a text box being typed in, previews and the
    /// thumbnails drawn of it. Hands back the stack it took away.
    @discardableResult
    func swapHistory(_ replacement: History, viewport camera: Viewport?) -> History? {
        let outgoing = history
        flushSelectionToHistory()
        history = replacement
        selection = nil
        selectionTargetsPixels = false
        selectedLayerID = nil
        groupContextID = nil
        activeTool = .select
        previewMoves = [:]
        dragPreview = nil
        editingTextLayerID = nil
        editingCaptionLayerID = nil
        stylePreview = nil
        paintPreview = nil
        knobPaintPreview = nil
        thumbnailCache = [:]
        shelfThumbnails = [:]
        iconPreviews = [:]
        dragPreviewGeneration += 1
        viewport = camera ?? fittedViewport(documentSize: replacement.current.canvasSize,
                                            in: canvasViewSize)
        rerender()
        return outgoing
    }

    /// Installs a freshly opened document, resetting every per-document bit
    /// of editor state.
    func installDocument(_ document: PhotonzDocument, url: URL?) {
        // The shelf first, so a file opened today comes up already wearing the
        // edits made to its shared components while it was closed, and the
        // history it starts with is the picture somebody is actually looking at
        // (`EditorState+SharedComponents`).
        var document = document
        let sharedReport = syncSharedComponentsOnOpen(&document)
        // A space Edit Original had open belongs to the picture going out.
        originalSpace = nil
        history = History(document: document)
        // A new document's length is its own, not a change of the last one's.
        timelineZoomMeasuredMS = nil
        savedDocument = document
        documentURL = url
        // The outgoing picture's open groups mean nothing to the incoming one,
        // and clearing them must not be mistaken for the user shutting them.
        withoutRememberingOpenGroups { expandedGroupIDs = [] }
        // Neither do the words read off the outgoing picture's runs. A file
        // opened with separated runs already in it is read again from here, so
        // its rows say their words the same as if it had just come apart.
        forgetWordsReadOffPictures()
        defer { readWordsOffRuns() }
        viewport = fittedViewport(documentSize: document.canvasSize, in: canvasViewSize)
        appPlaced(canvasViewSize == .zero ? nil : viewport, fitted: true)
        selection = nil
        selectionTargetsPixels = false
        selectedLayerID = nil
        activeTool = .select
        previewMoves = [:]
        dragPreview = nil
        editingTextLayerID = nil
        editingCaptionLayerID = nil
        titleTextStyles = nil
        stylePreview = nil
        paintPreview = nil
        knobPaintPreview = nil
        // "There is no Accent here" is about the picture that was open, so the
        // next one gets to say it once of its own.
        announcedColorStyleNotices = []
        thumbnailCache = [:]
        shelfThumbnails = [:]
        iconPreviews = [:]
        dragPreviewGeneration += 1
        rerender()
        // A document that arrives with motion in it ARRIVES MOVING, which is
        // the one rule for when the loop plays without being asked
        // (`EditorState+Motion`, `docs/design/layer-motion.md`). Three of the
        // Icons guides open on a bell that swings and say so on their first
        // card; so does any icon somebody saved moving and opened again, and
        // neither should have to press play to be told the truth.
        //
        // Stopped FIRST, for the picture going out: a preview left running
        // would keep drawing frames of a document that may have nothing in it
        // that moves, and `playMotionPreview` on a still document returns
        // without cancelling anything.
        pauseMotionPreview()
        // A keyed picture arrives at its first moment, stopped: it has a
        // playhead to say where you are, and Space plays it.
        documentTimeMS = 0
        if !document.isKeyedPicture { playMotionPreview() }
        // ...and the DOCUMENT's own clock, which is a different clock and has
        // to be stopped for the same reason: a window handed a screenshot while
        // a recording was playing in it would keep a timer running on a
        // document that has no time in it. The playhead goes back to the first
        // frame, and what recording this window holds is whatever the caller
        // sets AFTER this (`openRecordingAsDocument`).
        pauseDocument()
        documentTimeMS = 0
        // ...and the timeline goes back to the whole document, for the same
        // reason the playhead goes back to the first frame: how far you had
        // opened out the last recording says nothing about this one
        // (`EditorState+TimelineZoom`).
        endTimelineGlide()
        timelineZoom = Self.openingTimelineZoom
        timelineRowZoom = .compact
        timelineTracksScroll = ScrollPosition(edge: .top)
        // ...and whether it is a player or the editor is this document's
        // question too: an untouched recording opens in View, anything
        // already worked on opens in Edit (`ViewEditMode`). A picture answers
        // Edit, so a clip dropped into one lands on a timeline already showing
        // it.
        openInItsMode(document)
        // A project with time in it, opened from Finder to watch, plays.
        if let url { playIfOpenedToWatch(url) }
        // ...and so is whether an icon's window starts in Icon. The window
        // reads it here; nothing about the mode is in the file.
        startInIconModeIfAnIcon()
        recordingURL = nil
        // Size the window to the image (100% when it fits, reduced only when a
        // maxed window can't). The `.fit` above is the fallback for when there
        // is no host window yet — the real sizing runs once one is available.
        needsOpenSizing = true
        sizeWindowToImageIfReady()
        restoreExpandedGroups()
        restoreTimelineView()
        // ...and last, because it is the one thing here a person has to read:
        // a component whose shared original has been taken off the shelf.
        announceSharedComponents(sharedReport)
    }

    // MARK: - Fit window to image on open

    /// True from `installDocument` until the window has been sized to the image.
    @ObservationIgnored private var needsOpenSizing = false
    /// The display scale the open-sizing settled on, waiting to be applied to
    /// the viewport once the resulting canvas view size is known.
    @ObservationIgnored private var pendingOpenScale: CGFloat?

    /// A box the camera should go and get as soon as there is a viewport to do
    /// it with. Set when a tutorial opens a sample drawn at icon size.
    @ObservationIgnored private var pendingFocusBox: CGRect?

    /// Called when the canvas view lands in (or leaves) a window. Adopts the
    /// window and, for a just-opened document, hides it until it's been sized so
    /// it appears fully formed instead of snapping from SwiftUI's default size.
    func canvasDidMoveToWindow(_ window: NSWindow?) {
        guard !isWarmUp else { return }
        #if PHOTONZ_PLAYTEST
        PlaytestHarness.register(self)
        #endif
        // A guide that teaches over YOUR picture is started from the Tutorials
        // window, which is its own window and so has no focused editor to hand.
        // The registry is weak and compiled in for every build.
        TutorialLauncher.register(self)
        // A file handed to the app as it starts loads into a window that was
        // never seeded, so an agent finds this window from here as well.
        AgentDocuments.note(self)
        if let window {
            hostWindow = window
            // A fresh mount during an open: hide until sized (a re-open into an
            // already-visible window never reaches here — the canvas doesn't
            // remount — so it animates its resize instead).
            if needsOpenSizing {
                window.alphaValue = 0
                scheduleOpenRevealSafetyNet(for: window)
            }
        }
        sizeWindowToImageIfReady()
    }

    /// Hold the window at least `width` wide: its own minimum, which a
    /// person's resize respects, and, when it is already narrower (a video
    /// opened in a small window), widened now from its left edge. The column
    /// left of the panel cannot go below this without cutting what is in it
    /// (`EditorChromeLayout.editorWindowFloor`); SwiftUI's own minimum stops
    /// at the outer frame and never sees a floor inside the editor's
    /// GeometryReader, so the window is told directly.
    func holdWindowWidth(atLeast width: CGFloat) {
        guard let window = hostWindow, width > 0 else { return }
        var minimum = window.contentMinSize
        if minimum.width != width {
            minimum.width = max(EditorChromeLayout.minWindowWidth, width)
            window.contentMinSize = minimum
        }
        let content = window.contentRect(forFrameRect: window.frame)
        guard content.width < width - 0.5 else { return }
        var frame = window.frame
        frame.size.width += width - content.width
        if let visible = (window.screen ?? NSScreen.main)?.visibleFrame, frame.maxX > visible.maxX {
            frame.origin.x = max(visible.minX, visible.maxX - frame.width)
        }
        window.setFrame(frame, display: true)
    }

    /// Grow/shrink the host window to the just-opened image and record the zoom
    /// to apply once the canvas is laid out. No-op until a window + screen exist.
    private func sizeWindowToImageIfReady() {
        guard needsOpenSizing, let document,
              let window = hostWindow,
              let screen = window.screen ?? NSScreen.main else { return }
        needsOpenSizing = false

        let pixelScale = max(1, document.pixelScale)
        let imagePointSize = CGSize(width: document.canvasSize.width / pixelScale,
                                    height: document.canvasSize.height / pixelScale)
        let paneWidth = inspectorPreferredVisible
            ? Self.persistedInspectorWidth + Self.inspectorHandleWidth : 0

        // Usable window CONTENT area = the screen's visible frame minus this
        // window's chrome (title bar etc.). With a hidden title bar that's ~0,
        // but compute it so the math is correct on any window style.
        let frame = window.frame
        let content = window.contentRect(forFrameRect: frame)
        let chrome = CGSize(width: frame.width - content.width,
                            height: frame.height - content.height)
        let visible = screen.visibleFrame
        let maxContent = CGSize(width: max(1, visible.width - chrome.width),
                                height: max(1, visible.height - chrome.height))

        // Floor: the window won't go below its own enforced content minimum —
        // which is the SwiftUI `.frame(minWidth:minHeight:)` plus the hidden
        // title bar's band — so target that, not a smaller ideal the OS ignores.
        let minContent = CGSize(
            width: max(EditorChromeLayout.minWindowWidth, window.contentMinSize.width),
            height: max(EditorChromeLayout.minWindowHeight, window.contentMinSize.height))

        let plan = EditorWindowFit.plan(
            imagePointSize: imagePointSize,
            sidePaneWidth: paneWidth,
            maxContentSize: maxContent,
            minContentSize: minContent)
        pendingOpenScale = plan.imageScale

        // Content → frame, top-left anchored (windows grow down/right), clamped
        // back inside the visible frame.
        let frameSize = CGSize(width: plan.contentSize.width + chrome.width,
                               height: plan.contentSize.height + chrome.height)
        var origin = CGPoint(x: frame.minX, y: frame.maxY - frameSize.height)
        origin.x = min(max(origin.x, visible.minX), visible.maxX - frameSize.width)
        origin.y = min(max(origin.y, visible.minY), visible.maxY - frameSize.height)
        let target = CGRect(origin: origin, size: frameSize)

        // Snap while hidden (fresh window); animate a resize of a visible window
        // (opening another image into an existing one).
        let animate = window.isVisible && window.alphaValue >= 1
        window.setFrame(target, display: true, animate: animate)
    }

    /// Backstop: if the window is still hidden a beat after an open (canvas never
    /// reported a size, empty clipboard, …), reveal it anyway so it can't get
    /// stuck invisible.
    private func scheduleOpenRevealSafetyNet(for window: NSWindow) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak window] in
            guard let window, window.alphaValue < 1 else { return }
            window.alphaValue = 1
        }
    }

    /// Reveal the host window once the open-sizing zoom has been applied.
    func revealHostWindowIfHidden() {
        guard let window = hostWindow, window.alphaValue < 1 else { return }
        // Sized, laid out and zoomed, but a video's first frame is still on
        // its way (about 100ms more): shown now it would be an empty canvas,
        // so it shows the moment the frame is in hand, and after half a
        // second whatever has happened. Looked for rather than told: a hidden
        // window's canvas never draws, so nothing says a frame has landed.
        revealOnceThePictureIsIn(window, triesLeft: 30)
    }

    private func revealOnceThePictureIsIn(_ window: NSWindow, triesLeft: Int) {
        guard window.alphaValue < 1 else { return }
        guard firstPictureInHand || triesLeft <= 0 else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.016) { [weak self, weak window] in
                guard let self, let window else { return }
                self.revealOnceThePictureIsIn(window, triesLeft: triesLeft - 1)
            }
            return
        }
        #if PHOTONZ_PLAYTEST
        PlaytestWatchOpenLog.mark("revealed, picture in \(firstPictureInHand), tries left \(triesLeft)")
        #endif
        openRevealed = true
        window.alphaValue = 1
    }

    /// The window has been shown with what it opened in it
    /// (`revealHostWindowIfHidden`), so nothing hides it again.
    @ObservationIgnored var openRevealed = false

    // MARK: - Save / open packages

    /// ⌘S: saves the package in place; a document opened FROM a history capture
    /// (and never saved as a package) writes the flattened composite back into
    /// that capture file — history items are real files, and Save means "save
    /// back to where it came from". Everything else runs Save As.
    /// True where this window is holding a recording and has never been saved
    /// as a package (`docs/design/video.md` §7).
    var isRecordingDocument: Bool { recordingURL != nil && documentURL == nil }

    func saveDocument() {
        // What is saved is the document, so an open Edit Original space is
        // finished first: the file never holds half an edit.
        finishEditingOriginal()
        // Command S on a video saves the project, and a recording never saved
        // as one gets the save box first. Never the capture write-back below:
        // that flattens a picture over the file, and the file is a video.
        // A recording in history saves into history: the edit beside the
        // tile and the finished video over it (`EditorState+HistoryVideoSave`).
        if isRecordingDocument {
            if !saveRecordingIntoHistory() { saveDocumentAs() }
        } else if let documentURL {
            save(to: documentURL)
        } else if let sourceCaptureURL, let store = captureCenter?.store,
                  store.entries.contains(where: { $0.url == sourceCaptureURL }),
                  let image = compositeImage() {
            store.replace(at: sourceCaptureURL, with: image, scale: documentPixelScale)
            writeCaptureSidecar(nextTo: sourceCaptureURL)
            markSaved()
        } else {
            saveDocumentAs()
        }
    }

    /// ⇧⌘S. A recording opened as a document saves as a project: the whole
    /// edit in a package that points at the recordings and sounds it plays
    /// where they sit, and copies none of them (`ProjectMedia`).
    func saveDocumentAs() {
        finishEditingOriginal()
        guard document != nil else { return }
        #if PHOTONZ_PLAYTEST
        // A walk cannot answer a save box, so it says where the box would have
        // been pointed and the save goes there instead.
        if let url = Self.playtestSaveAsURL {
            save(to: url)
            return
        }
        #endif
        let panel = NSSavePanel()
        panel.allowedContentTypes = [Self.photonzType]
        panel.nameFieldStringValue = documentURL?.lastPathComponent
            ?? openedFileURL.map { $0.deletingPathExtension().lastPathComponent + ".photonz" }
            ?? "\(untitledName).photonz"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        save(to: url)
    }

    /// File > Save As with the place said outright, which is what an agent's
    /// `save_as` is: the save box answered with `url`. The window saves back
    /// there from then on, as it does after a person's Save As.
    func saveDocument(to url: URL) {
        finishEditingOriginal()
        save(to: url.standardizedFileURL)
    }

    /// Whether `path` is somewhere Save As can write a project: absolute,
    /// ending in .photonz, in a folder that is there.
    static func isProjectPath(_ path: String) -> Bool {
        let url = URL(fileURLWithPath: path)
        var isFolder: ObjCBool = false
        return path.hasPrefix("/") && url.pathExtension.lowercased() == "photonz"
            && FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path, isDirectory: &isFolder)
            && isFolder.boolValue
    }

    private func save(to url: URL) {
        guard let document else { return }
        do {
            // Where each recording and sound is, so opening the project finds
            // them again. A picture has none and writes exactly what it did.
            let media = ProjectMedia.table(for: document, project: url) {
                SoundLibrary.shared.url(forID: $0)
            }
            // A small picture of it goes in too, which is what the front
            // door's Recent draws for it (`next-recent-documents`).
            let preview = RecentDocumentsStore.shared.isEnabled ? compositeImage() : nil
            try PackageIO.write(document, store: store, media: media, preview: preview, to: url)
            documentURL = url
            markSaved()
            RecentDocumentsStore.shared.note(url)
            // Saved under a new name: the open groups belong to the new file
            // too, so it opens looking the way this window looks now.
            rememberExpandedGroups()
        } catch {
            presentError("Couldn't save the document.", error)
        }
    }

    func openPackage(at url: URL) {
        do {
            let document = try PackageIO.read(from: url, into: store)
            let filed = Self.fileProjectMedia(of: document, project: url)
            installDocument(filed.document, url: url)
            missingMediaNames = filed.missing
            if filed.document.hasTime {
                // The first frame, fetched before anybody presses anything,
                // exactly as a recording opened on its own does.
                documentMomentChanged()
                readChangedMedia()
            }
            tellAboutMissingMedia()
        } catch {
            presentError("Couldn't open the document.", error)
        }
    }

    /// A saved video: every recording and sound goes back on file under the id
    /// the project holds it by, BEFORE the install, so the first frame asked
    /// for already knows where to come from. One that is nowhere to be found
    /// leaves its clips blank and is named, rather than the whole project
    /// refusing to open.
    ///
    /// A recording whose file was replaced since the project was saved is put
    /// under a new id in the document handed back, so nothing made from the
    /// old one (a frame, a cleaned sound kept on disk) can be shown for it;
    /// `readChangedMedia` then reads what the new file says about itself.
    static func fileProjectMedia(of document: PhotonzDocument,
                                 project url: URL) -> (document: PhotonzDocument, missing: [String]) {
        let found = ProjectMedia.resolve((try? PackageIO.readMedia(from: url)) ?? [],
                                         project: url) {
            FileManager.default.fileExists(atPath: $0.path)
        }
        var document = document
        for media in ProjectMedia.references(in: document) {
            switch media {
            case .recording(let movie):
                guard let file = found.located[movie.id] else { continue }
                let held = MovieLibrary.shared.adopt(movie, at: file, savedAs: found.stamps[movie.id])
                if held.id != movie.id { document.replaceRecording(movie.id, with: held) }
            case .sound(let sound):
                if let file = found.located[sound.id] { SoundLibrary.shared.link(sound, to: file) }
            case .picture:
                break
            }
        }
        return (document, found.missing.map(\.name))
    }

    #if PHOTONZ_PLAYTEST
    /// Where Save As writes while a walk is driving (see `saveDocumentAs`).
    static var playtestSaveAsURL: URL?
    #endif

    /// Say which of a project's files could not be found, once, as a sheet on
    /// its window: a clip with nothing in it is otherwise a mystery. Waits for
    /// the window, which a project that has just been opened may not have yet.
    func tellAboutMissingMedia(attempt: Int = 0) {
        guard let message = ProjectMedia.missingMessage(names: missingMediaNames) else { return }
        guard let window = hostWindow, window.isVisible, window.alphaValue >= 1 else {
            guard attempt < 40 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.tellAboutMissingMedia(attempt: attempt + 1)
            }
            return
        }
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = ProjectMedia.missingAdvice(count: missingMediaNames.count)
        alert.alertStyle = .warning
        alert.beginSheetModal(for: window)
    }

    // MARK: - Export

    /// The flattened composite at 1× — used by the capture-history round-trip
    /// (phase 11.5) to write an edited capture back to the store.
    func compositeImage() -> CGImage? {
        guard let document else { return nil }
        return previewRenderer.render(document.keyedStill, store: store)
    }

    /// Writes the document out as a real SVG where the user picks (Next,
    /// `next-export-svg`).
    ///
    /// The shapes go out as shapes, so what leaves the app is the icon rather
    /// than a picture of it. Anything with no way of being said in vectors is
    /// embedded as a picture in the right place; the Export sheet has already
    /// said which layers those are, so this does not stop to tell you again.
    /// `frameID` narrows it to one frame exactly as the picture formats do.
    func exportSVG(frameID: UUID? = nil, animated: Bool = false,
                   background: SVGExport.Background = .keep, playback: SVGPlayback? = nil) {
        guard let document else { return }
        let playback = playback ?? document.svgPlayback
        let frame = frameID.flatMap { document.layer(id: $0)?.isFrame == true ? $0 : nil }
        let target = frame.flatMap { document.frameDocument(id: $0) } ?? document
        // One lap of the loop, written into the file, where the file is going
        // somewhere that plays it (`SVGHandoff`).
        let animation: SVGExport.Animation = animated && target.hasMotion
            ? .moving(cycleMS: target.motionCycleLengthMS) : .still
        guard let written = SVGExporter.data(target, store: store, renderer: previewRenderer,
                                             animation: animation, background: background,
                                             playback: playback)
        else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.svg]
        let base = frame.flatMap { document.layer(id: $0)?.name }
            ?? documentURL?.deletingPathExtension().lastPathComponent
            ?? "Photonz Export"
        panel.nameFieldStringValue = "\(base).svg"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try written.data.write(to: url)
        } catch {
            presentError("Couldn't export the SVG.", error)
        }
    }

    /// How big the SVG for this target would be and what of its motion the file
    /// could not carry, so the Export sheet can say both before you save.
    ///
    /// Only answered for a drawing made entirely of shapes. Anything carrying a
    /// photograph would have to be rendered to be measured, and rendering a
    /// twelve megapixel document to put a number on a label is not a trade
    /// worth making while somebody is still choosing.
    func svgPreflight(frameID: UUID? = nil, animated: Bool = false,
                      background: SVGExport.Background = .keep, playback: SVGPlayback? = nil)
        -> (bytes: Int, unmoved: [SVGExport.Fallback])? {
        guard let document else { return nil }
        let playback = playback ?? document.svgPlayback
        let frame = frameID.flatMap { document.layer(id: $0)?.isFrame == true ? $0 : nil }
        let target = frame.flatMap { document.frameDocument(id: $0) } ?? document
        guard SVGExporter.embeddedPictures(in: target, store: store).isEmpty else { return nil }
        let animation: SVGExport.Animation = animated && target.hasMotion
            ? .moving(cycleMS: target.motionCycleLengthMS) : .still
        guard let written = SVGExporter.data(target, store: store, renderer: previewRenderer,
                                             animation: animation, background: background,
                                             playback: playback)
        else { return nil }
        return (written.data.count, written.unmoved)
    }

    /// Remembers when this drawing's SVG plays and whether it follows the
    /// page's colour, so Copy SVG, Preview as Web Page and the next export
    /// say what the Export sheet last said (`SVGPlayback`). Nothing is
    /// recorded when nothing changed.
    func setSVGPlayback(_ playback: SVGPlayback) {
        guard let document, document.svgPlayback != playback else { return }
        perform(announcing: false, openingTheTimeline: false) { $0.svgPlayback = playback }
    }


    /// Renders the composite at `scale` and writes it where the user picks.
    ///
    /// `background` is what the Export sheet's Include the background checkbox
    /// says: leaving it out writes an icon with nothing behind it, so it can
    /// sit on a coloured page or a dark theme. Only PNG and WebP can hold that,
    /// and only a drawing made on a flat canvas has anything to leave out
    /// (`ExportSizer`).
    ///
    /// `frameID` narrows the picture to one frame (Next, `next-frames`): the
    /// frame's own box becomes the canvas, so what comes out is that screen and
    /// nothing else — not the canvas behind it, not the layer overlapping it
    /// from outside — and the file is named after the frame.
    ///
    /// The picture is made off the main actor. Three of the formats go out
    /// through ImageIO and take a few tens of milliseconds, but a lossless WebP
    /// of a 12 megapixel document is a second or more of solid arithmetic, and
    /// doing that on the main actor is a window that stops drawing. The sheet
    /// has already closed by then, so what a person sees is the app still alive
    /// and then the save panel, rather than a beach ball.
    func exportComposite(format: ImageCodec.Format, scale: CGFloat, quality: Double = 0.9,
                         frameID: UUID? = nil, background: SVGExport.Background = .keep,
                         using warm: ExportSizer? = nil) {
        guard let document else { return }
        let frame = frameID.flatMap { document.layer(id: $0)?.isFrame == true ? $0 : nil }
        let base = frame.flatMap { document.layer(id: $0)?.name }
            ?? documentURL?.deletingPathExtension().lastPathComponent
            ?? "Photonz Export"
        // The very sizer the Export sheet weighed with, when there is one, so
        // the file that lands is byte for byte the one the sheet said it would
        // be AND is already made. Without one, a fresh sizer does the work.
        let sizer = warm ?? ExportSizer(renderer: stillRenderer, store: store)
        Task { [weak self] in
            let data = await sizer.data(of: document, frameID: frame, scale: scale,
                                        format: format, quality: quality,
                                        background: background)
            guard let self else { return }
            guard let data else {
                self.presentExportRefusal(format: format, document: document,
                                          frameID: frame, scale: scale)
                return
            }
            let panel = NSSavePanel()
            panel.allowedContentTypes = [format.utType]
            panel.nameFieldStringValue =
                "\(base)\(scale == 2 ? "@2x" : "").\(format.fileExtension)"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            do {
                try data.write(to: url)
            } catch {
                self.presentError("Couldn't export the image.", error)
            }
        }
    }

    /// Writes a picture that moves as a GIF where the user picks: every
    /// moment of the loop the timeline plays, going round for ever or playing
    /// once, as the picture does (`PictureGIF`).
    ///
    /// Made off the main actor by the sizer the Export sheet weighed with, so
    /// the file that lands is the one the sheet put a number on and is usually
    /// already made by the time Export is pressed.
    func exportGIF(scale: CGFloat, frameID: UUID? = nil,
                   background: SVGExport.Background = .keep, using warm: ExportSizer? = nil) {
        guard let document else { return }
        let frame = frameID.flatMap { document.layer(id: $0)?.isFrame == true ? $0 : nil }
        let base = frame.flatMap { document.layer(id: $0)?.name }
            ?? documentURL?.deletingPathExtension().lastPathComponent
            ?? "Photonz Export"
        let sizer = warm ?? ExportSizer(renderer: stillRenderer, store: store)
        Task { [weak self] in
            let data = await sizer.gifData(of: document, frameID: frame, scale: scale,
                                           background: background)
            guard let self else { return }
            guard let data else {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "Couldn't export the GIF."
                alert.informativeText = "Nothing in this picture moves, so there is no loop to write."
                alert.addButton(withTitle: "OK")
                alert.runModal()
                return
            }
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.gif]
            panel.nameFieldStringValue = "\(base)\(scale == 2 ? "@2x" : "").gif"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            do {
                try data.write(to: url)
            } catch {
                self.presentError("Couldn't export the GIF.", error)
            }
        }
    }

    /// Says why nothing was written, rather than letting Export do nothing.
    ///
    /// There is one reason a person can act on: WebP cannot describe a side
    /// longer than 16383 pixels, which a big canvas at 2x reaches. Naming the
    /// limit and the format is what turns a dead button into a choice between
    /// 1x and another format.
    private func presentExportRefusal(format: ImageCodec.Format, document: PhotonzDocument,
                                      frameID: UUID?, scale: CGFloat) {
        let size = document.exportTarget(frameID: frameID).canvasSize
        let width = Int((size.width * scale).rounded())
        let height = Int((size.height * scale).rounded())
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Couldn't export the image."
        if format == .webp, !WebPEncoder.canEncode(width: width, height: height) {
            alert.informativeText =
                "WebP cannot hold a picture longer than \(WebPEncoder.limit) pixels on a side, "
                + "and this one is \(width) × \(height). Export it at 1× or as PNG."
        } else {
            alert.informativeText = "The picture could not be written as \(format.rawValue.uppercased())."
        }
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    /// ⇧⌘C: the flattened composite goes on the pasteboard as PNG + TIFF
    /// (PNG for modern consumers, TIFF for the long tail of AppKit apps).
    /// Next (`next-measure-panel`): when the document has a visible
    /// measurement, the spec list rides beside the picture as plain text
    /// (`CompositeCopy`), declared after the image types so image-aware apps
    /// take the picture and text-only fields take the list. One copy, one
    /// hand-off; the "Copied" notice says which of the two landed.
    ///
    /// Next (`next-copy-leaves-the-canvas-out`): a drawing made on a blank
    /// canvas copies with nothing behind it, the same picture Export writes by
    /// default, so the icon you paste and the icon you save agree. A
    /// screenshot or a photograph is never a blank canvas and copies whole.
    /// `background: .keep` is the copy WITH the canvas.
    ///
    /// Next (`next-export-svg`): a drawing also goes on as the SVG the Export
    /// sheet writes for a web page, under the system's SVG type and beside the
    /// picture (`CompositeCopy.carriesSVG`), so a paste into an app that reads
    /// shapes gets the shapes. It leaves the canvas out exactly when the
    /// picture does.
    func copyCompositeToClipboard(background: SVGExport.Background? = nil) {
        let background = background
            ?? (Experiments.shared.copyLeavesTheCanvasOutEnabled ? .drop : .keep)
        guard let document,
              let image = previewRenderer.render(document.keyedStill.copied(with: background, store: store),
                                                 store: store) else { return }
        let carriesSpecList = Experiments.shared.measurePanelEnabled
        let specList = carriesSpecList
            ? CompositeCopy.specListText(document: document, name: specListName) : nil
        let svg = clipboardSVG(of: document, background: background)
        // On the clipboard now; the PNG and TIFF are promised and made in the
        // background, and a paste that comes first waits for them
        // (`ClipboardHandOff`).
        let picture = ClipboardPicture(image)
        ClipboardHandOff.write(CompositeCopy.representations(specList: specList, svg: svg).map {
            switch $0 {
            case .png: .png(picture)
            case .tiff: .tiff(picture)
            case .svg(let svg): .string(Self.svgPasteboardType, svg)
            case .text(let text): .string(.string, text)
            }
        })
        // The picture is on the clipboard: a guide waiting for the handoff has
        // had it. Before the notice, which only exists with the measurements
        // panel on, so the guide moves on either way.
        TutorialController.shared.note(.pictureCopied, from: self)
        guard carriesSpecList else { return }
        let listed = specList == nil ? 0 : CompositeCopy.visibleMeasurementCount(in: document)
        showCopyConfirmation(.image(measurements: listed))
    }

    func presentError(_ message: String, _ error: Error) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = String(describing: error)
        alert.alertStyle = .warning
        alert.runModal()
    }

    // MARK: - Viewport

    func canvasViewSizeChanged(_ size: CGSize) {
        let hadNoSize = canvasViewSize == .zero
        canvasViewSize = size
        guard let current = viewport else { return }
        // The window was just sized to the image on open: adopt the planned
        // zoom (100%, or reduced) centered in the now-known canvas, then reveal
        // the (until-now hidden) window fully formed.
        if let scale = pendingOpenScale, let document, size.width > 0, size.height > 0 {
            pendingOpenScale = nil
            let zoom = scale / max(1, document.pixelScale)
            // The plan sized the window for the picture alone; a recording
            // opening straight into Edit has the timeline and transport under
            // the canvas too, so a planned zoom the canvas cannot hold fits.
            let opened = Viewport.opening(documentSize: document.canvasSize, in: size,
                                          plannedZoom: zoom, obscuredBottom: fitObscuredBottom)
            viewport = opened
            // 100% is a choice worth keeping through a resize; a zoom brought
            // down only so the picture fits the screen is a fit, and keeps
            // fitting until somebody moves the camera.
            appPlaced(viewport, fitted: scale < 1 || opened.zoom < zoom)
            takePendingFocus()
            revealHostWindowIfHidden()
            return
        }
        // The first real layout after opening re-fits; later resizes keep the
        // user's framing (center-preserving). A document with time keeps
        // fitting while nobody has moved the camera: its timeline arrives
        // under the canvas a moment after the first layout, and a picture
        // fitted to the taller view had its bottom, where captions sit,
        // under the tool bar and the transport. A picture the app FITTED keeps
        // fitting the same way until somebody moves the camera.
        let untouched = viewportTheAppPlaced == current
        let refit = hadNoSize || (untouched && (documentHasTime || viewportTheAppFitted))
        viewport = refit
            ? fittedViewport(documentSize: current.documentSize, in: size)
            : current.resized(viewSize: size)
        appPlaced(refit ? viewport : nil, fitted: true)
        takePendingFocus()
    }

    /// Goes and gets whatever was asked for while there was no viewport yet.
    /// Once only: after this the camera belongs to the person.
    private func takePendingFocus() {
        guard let box = pendingFocusBox else { return }
        pendingFocusBox = nil
        frameInView(box)
    }

    /// Gesture-driven camera updates from the canvas (already clamped by Viewport).
    func setViewport(_ vp: Viewport) {
        // A pinch or a double tap zooms through here, and a two-finger scroll
        // pans through here: only the first is somebody zooming.
        let zoomed = vp.zoom != viewport?.zoom
        viewport = vp
        if zoomed { canvasZoomControl.zoomed() }
    }

    /// Selection result from the canvas (document coords). `captureLayers`
    /// is the arrow-tool marquee behavior: it doubles as rubber-band layer
    /// selection — layers fully inside become the REAL selection (one layer
    /// promotes to the primary selection, several become the multi-selection
    /// so the panel highlights them and group ops can target them). The
    /// region tools (rect/ellipse/wand) pass false: their selection is a
    /// pixel region, independent of layers.
    /// `context` is the group the sweep started inside, read at the press
    /// because the press itself lets go of where you were: a band swept while
    /// you are working inside a button picks that button's own pieces.
    /// `recording` is off for the selection changes that are a CONSEQUENCE of
    /// an edit rather than an act of their own — grouping consumes the band
    /// that picked the members, ⌘J consumes the marquee it promoted — because
    /// that edit's own step already carries the outline that was there before
    /// it, so one ⌘Z puts both back and a step of its own would only make the
    /// person press it twice.
    /// `run` names a burst that undoes as one act (`History.recordSelectionChange`):
    /// a held arrow key walks the outline and one ⌘Z brings it all the way back.
    func setSelection(_ region: SelectionRegion?, captureLayers: Bool = true,
                      inside context: UUID? = nil,
                      recording: Bool = true, run: String? = nil) {
        let before = selectionSnapshot
        // A defer, because the body below leaves by several doors and the
        // marquee has to be recorded through all of them.
        defer {
            if recording, Experiments.shared.selectionUndoEnabled {
                flushSelectionToHistory()
                history?.recordSelectionChange(from: before, run: run)
            }
        }
        selection = region
        selectionTargetsPixels = region != nil && !captureLayers
        guard captureLayers else { return }
        let level = sweepContext(context)
        let captured = region.flatMap { document?.layerIDs(fullyInside: $0.bounds, inside: level) } ?? []
        if !BareCanvasPress.sweepDecidesSelection(caught: captured) {
            // The band caught nothing, so it has said WHERE and not WHAT: the
            // layer you had picked stays picked, and the band becomes a PIXEL
            // region on it, so ⌫ clears those pixels out of that layer and
            // fill, copy and a drag of the region all act on the same one.
            // A band that DID catch layers is still how you pick a handful of
            // them up, and ⌫ still removes the ones it caught.
            selectionTargetsPixels = region != nil
        } else if captured.count == 1 {
            selectedLayerID = captured[0] // didSet clears any multi-selection
        } else {
            selectedLayerID = nil
            multiSelectedLayerIDs = Set(captured)
            // A marquee has no anchor row: the next shift-click in a list
            // starts over from the row it lands on.
            rowSelection = ListSelection(selected: multiSelectedLayerIDs)
        }
        // A sweep leaves you standing at the level it swept, WHETHER OR NOT it
        // caught anything, so the next click, the next ⇧-sweep and Escape all
        // still mean what they meant a moment ago. Caught-only was wrong once
        // the band started saying which room it picks in: a sweep that came up
        // empty inside a group put you back at the top with the lit box still
        // fading, and the next band silently took whole layers instead of
        // pieces. `region == nil` is not a sweep at all (clearing the marquee,
        // pasting) and must leave where you are alone.
        if region != nil { groupContextID = level }
    }

    /// The level a sweep picks at: the group you were inside, or the top level
    /// when there is no such group (and always, while groups are switched off).
    func sweepContext(_ context: UUID?) -> UUID? {
        guard Experiments.shared.layerGroupsEnabled, let context,
              document?.layer(id: context)?.isOpenableGroup == true else { return nil }
        return context
    }

    /// Magic wand: flood-fill the composite from `point` (document coords)
    /// and combine the blob with the existing region per `mode`. The render +
    /// flood sweep run off-main (a Retina screenshot is a 12MP walk); the
    /// combine hops back to main and is dropped if the canvas changed size
    /// underneath (its coordinates would lie).
    func wandSelect(at point: CGPoint, mode: SelectionRegion.Mode) {
        guard let document else { return }
        let store = store
        let tolerance = wandTolerance
        let base = selection
        Task.detached(priority: .userInitiated) { [weak self] in
            let renderer = DocumentRenderer()
            let canvas = CGRect(origin: .zero, size: document.canvasSize)
            guard let composite = renderer.rasterize(region: canvas, of: document, store: store),
                  let path = FloodFill.path(in: composite, from: point, tolerance: tolerance),
                  let blob = SelectionRegion(path: path) else { return }
            await MainActor.run {
                guard let self, self.document?.canvasSize == document.canvasSize else { return }
                self.setSelection(SelectionRegion.combine(base, with: blob, mode: mode),
                                  captureLayers: false)
            }
        }
    }

    /// ⌘-click a layer row: load its opaque pixels as a selection (Photoshop's
    /// "load layer transparency"). The shape's silhouette becomes a pixel-region
    /// selection so fill/copy/delete/promote target it; the layer stays selected.
    /// No-op (leaving any existing selection) when the layer draws nothing opaque.
    func selectLayerPixels(id: UUID) {
        guard let document, document.layer(id: id) != nil else { return }
        selectedLayerID = id
        guard let path = previewRenderer.layerSelectionPath(for: id, in: document, store: store),
              let region = SelectionRegion(path: path) else { return }
        setSelection(region, captureLayers: false)
    }

    /// Whether a layer is part of the current selection — the primary single
    /// selection or the marquee multi-selection.
    func isLayerSelected(_ id: UUID) -> Bool {
        selectedLayerID == id || multiSelectedLayerIDs.contains(id)
    }

    // MARK: - Tools

    func setTool(_ tool: Tool) {
        guard activeTool != tool else {
            // The Arrow button clicked while the fresh arrow's caption field is
            // open: "done with this caption, next arrow". The field closes and
            // the Arrow tool stays, where a different tool button would close
            // it and switch.
            if ArrowCaptionEntry.repickClosesField(picked: tool, current: activeTool,
                                                   fieldOpen: editingCaptionLayerID != nil) {
                captionCloseRequest += 1
            }
            return
        }
        // The pivot is put down with Select in hand; another tool's press
        // means that tool's gesture, not this.
        if tool != .select, motionPivotPlacement != nil { endPlacingMotionPivot() }
        // Another tool is another operation: the transform values close.
        dropTransformBar()
        dropKeyValues()
        if tool == .crop {
            // A selected image layer makes this a per-layer crop; otherwise
            // the marquee selection seeds the rect (a common flow: marquee
            // the region, then C to crop to it).
            if let id = selectedLayerID, let layer = document?.layer(id: id),
               layer.supportsContentCrop {
                cropTargetLayerID = id
                cropRect = Crop.fitted(layer.frame, to: cropAspect)
            } else {
                cropTargetLayerID = nil
                cropRect = defaultCropRect()
            }
        } else {
            cropTargetLayerID = nil
            cropRect = nil
        }
        // A trim session belongs to the Trim tool and leaves with it, the same
        // bargain the crop rectangle strikes above. Opened after the tool is
        // in hand, below, so everything it touches sees the tool it belongs to.
        if tool != .trim, let session = trimSession {
            // Leaving the tool by ANY route ends the session, and the clip
            // goes back to the length it was: nothing was written, so there is
            // nothing to put back but the playhead, which was moved along by
            // however much the session laid out in front of the clip.
            trimSession = nil
            documentTimeMS = max(0, min(documentTimeMS - session.openedInMS, lastDocumentTimeMS))
            documentMomentChanged()
        }
        activeTool = tool
        remember(tool)
        // A tool picked in View mode (T for a title, R for a box) is an edit
        // starting, and the editor comes up for it (`ViewEditMode`).
        if ViewEditMode.pickingStartsAnEdit(tool) { switchToEditForAnEdit() }
        if tool == .trim { beginTrim() }
        // A guide step that says "pick the Measure tool" is waiting for exactly
        // this, whichever way the tool was picked: the button, the key, or the
        // menu. Nothing happens unless a guide is running and that is the step
        // it is on (`TutorialController`).
        TutorialController.shared.note(.toolPicked(tool), from: self)
        // Picking a tool, by any route, is the paste letting go of the one it
        // borrowed: whatever undo would have handed back is no longer owed
        // (`PasteToolReturn`). The paste and undo paths re-arm it themselves,
        // after they have called through here.
        pasteToolReturn = nil
        if tool == .measure { showMeasureModeHint() }
        // The Pen's chip opens on its first line every time the tool is picked
        // up, whatever the last path it drew had got to.
        penHint = tool == .pen ? PenSession.hint(for: PenSession()) : nil
        // The marquee REGION outlives every tool change (decided 2026-09-13,
        // "It stays up"): an outline you placed by hand is yours until you
        // clear it, with a click on bare canvas or ⎋, and picking up a
        // rectangle by mistake used to throw it away with no way back.
        // Photoshop has kept the ants up across every tool for thirty years.
        if tool.isRegionSelectionTool, selection != nil {
            // Picking up a region tool makes any live selection a PIXEL
            // region: an arrow-made marquee carried into M must move pixels
            // on drag, erase on ⌫, etc. — the tool in hand declares intent.
            selectionTargetsPixels = true
        }
        // The LAYER selection survives into the selection family + fill:
        // it's the target of region ops (fill/⌫/move bake into the selected
        // layer). Its handles are select-mode chrome and hide meanwhile —
        // the canvas gates them on the active tool.
        if !tool.preservesLayerSelection {
            selectedLayerID = nil
        }
    }

    // MARK: - Tool groups

    /// The member each tool family showed last (`ToolGroup`), so a group's
    /// button wears the tool you last used and its key picks that one up.
    /// Persisted per family; the selection family keeps the key it has had
    /// since the marquee slot was born, so nobody's remembered selector moves.
    /// Keyed by the settings key, because a mode that gives a family its own
    /// starting member (Design's Rectangle) remembers that family on its own.
    private var lastGroupTools: [String: Tool] = [:]

    static func groupMemoryKey(_ group: ToolGroup, mode: WindowMode? = nil) -> String {
        let key = group == .selection ? "tool.marquee.last" : "tool.\(group.rawValue).last"
        return mode.map { "\(key).\($0.id)" } ?? key
    }

    /// Every family's remembered tool, for a walk that asks to start from the
    /// tools a fresh machine would have: the window's own, and each mode's.
    static var toolMemoryKeys: [String] {
        ToolGroup.allCases.map { groupMemoryKey($0) }
            + WindowModes.all.flatMap { mode in
                ToolGroup.allCases.filter { mode.startingMember(of: $0) != nil }
                    .map { groupMemoryKey($0, mode: mode) }
            }
    }

    /// The mode whose own memory `group`'s slot reads right now, nil for the
    /// window's. Only while the mode's strip is the bar: a document with time
    /// keeps the video's bar in any mode, and its memory with it.
    private func memoryMode(for group: ToolGroup) -> WindowMode? {
        guard let mode = activeWindowMode, !hasVideoToolBar else { return nil }
        return mode.startingMember(of: group) == nil ? nil : mode
    }

    /// The tool `group`'s button stands for right now: the tool in hand when
    /// it is of this family (so a shape carried across a mode swap is still
    /// the face of the slot that lights for it), otherwise the one remembered.
    func lastTool(in group: ToolGroup) -> Tool {
        if group.tools.contains(activeTool) { return activeTool }
        let mode = memoryMode(for: group)
        let key = Self.groupMemoryKey(group, mode: mode)
        if let tool = lastGroupTools[key] { return tool }
        return group.member(from: UserDefaults.standard.string(forKey: key),
                            startingWith: mode?.startingMember(of: group))
    }

    /// Records `tool` as its family's last member. Called from every route
    /// that picks a tool up (button, key, overflow menu, script), so the
    /// memory can never lag the tool in hand.
    private func remember(_ tool: Tool) {
        guard let group = ToolGroup.containing(tool) else { return }
        let key = Self.groupMemoryKey(group, mode: memoryMode(for: group))
        lastGroupTools[key] = tool
        UserDefaults.standard.set(tool.rawValue, forKey: key)
    }

    // MARK: - Drag preview

    /// Drops a live drag preview whose sprite no longer matches the layer
    /// (content edits, undo/redo). The canvas falls back to the last composite
    /// until the re-render lands, so nothing flashes.
    func discardDragPreview() {
        dragPreviewGeneration += 1
        if dragPreview != nil { dragPreview = nil }
        if clearPreviewAfterNextFrame { clearPreviewAfterNextFrame = false }
        if cornerRadiiPreview != nil { cornerRadiiPreview = nil }
    }

    /// The corners a canvas drag is showing RIGHT NOW, before it has been
    /// committed.
    ///
    /// Pulling a corner dot re-renders the picture without recording anything,
    /// so without this the panel goes on saying 0 px while the shape on screen
    /// is plainly round (seen on the probe, 2026-09-09). Every edit that lands
    /// drops it, which is what `discardDragPreview` is for.
    var cornerRadiiPreview: (ids: [UUID], radii: CornerRadii)?
    /// A layer being tipped, swung or pushed by a 3D handle on the canvas,
    /// with the turn under the hand, so the 3D rows follow the drag
    /// (`EditorState+Space3D.swift`).
    var spaceTurnPreview: (id: UUID, turn: LayerTurn3D)?

    // MARK: - Layers panel

    /// Style override while an inspector slider drag is in flight — rendered
    /// as a preview, committed to history only on release (one undo step per
    /// gesture, same pattern as move/resize drags).
    ///
    /// A drag can be aimed at several layers at once: one pull on Corner Radius
    /// rounds every picked button, and one undo puts them all back.
    var stylePreview: (ids: [UUID], styles: [UUID: LayerStyle])?
    /// Thumbnail cache keyed by layer id; `hash` invalidates on any layer edit.
    var thumbnailCache: [UUID: (hash: Int, image: CGImage)] = [:]
    var thumbnailsInFlight: Set<Int> = []
    /// The starter set's subtrees and their shelf pictures. The five never
    /// change, so both are built once, on the first look at the Components
    /// shelf, and nothing about them is per document.
    var starterPreviewLayers: [StarterComponent: Layer] = [:]
    var starterThumbnails: [ShelfPictureKey: CGImage] = [:]
    /// Shelf pictures for the document's own components. Kept apart from the
    /// layers panel's thumbnails because a shelf tile asks for a much sharper
    /// picture than a 24 point row does, and the same component is often in
    /// both lists at once.
    var shelfThumbnails: [ShelfPictureKey: (hash: Int, image: CGImage)] = [:]
    var shelfThumbnailsInFlight: Set<ShelfPictureKey> = []
    /// The icon previews strip's pictures (`next-icon-previews`), keyed by the
    /// frame and the size it is drawn at. Its own cache because these are not
    /// shrunk pictures of a layer at all: each one is the frame composited at
    /// that many pixels (`EditorState+IconPreviews.swift`).
    var iconPreviews: [IconPreviewKey: (hash: Int, image: CGImage)] = [:]
    var iconPreviewsInFlight: Set<IconPreviewKey> = []

    // MARK: - Layer selection & move

    /// The selected layer's frame (preview-aware), for the canvas outline.
    /// Canvas coordinates: a group's outline goes around the box it actually
    /// occupies, and a piece picked inside a group draws where it looks.
    var selectedLayerFrame: CGRect? {
        guard let id = selectedLayerID else { return nil }
        return canvasFrame(of: id)
    }

    /// A layer with its frame in CANVAS coordinates, which is the space the
    /// canvas draws handles, knobs and outlines in. Identical to the layer
    /// itself for anything sitting loose on the canvas.
    func canvasLayer(id: UUID) -> Layer? {
        guard var layer = canvasGeometryDocument?.canvasLayer(id: id) else { return nil }
        if let frame = previewMoves[id] { layer.frame = frame }
        return layer
    }

    /// A layer's canvas-space frame, preview-aware — the box a person can
    /// SEE, which is the words for a text layer rather than the stored box
    /// with its slack on the far edges. Everything the canvas draws chrome
    /// against comes through here, so an outline hugs the letters and a handle
    /// sits on the corner it looks like it sits on. What the canvas hands back
    /// gains the slack again at `storedCanvasFrame`.
    func canvasFrame(of id: UUID) -> CGRect? {
        guard let layer = document?.layer(id: id) else { return nil }
        // A 3D model's is the box it is drawn in, not the one it is stored in
        // (`EditorState+SolidPlacement`).
        if let seen = seenSolidBox(of: id) { return seen }
        if let frame = previewMoves[id] { return layer.withoutSlack(frame) }
        return canvasGeometryDocument?.canvasLayer(id: id).map { layer.withoutSlack($0.frame) }
    }

    /// The other direction: a canvas-space box as the canvas SHOWS it, turned
    /// back into the box to store, in the space the layer is stored in. The
    /// one door every canvas commit goes through, so the words never lose the
    /// room they are drawn in.
    func storedCanvasFrame(_ frame: CGRect, of id: UUID) -> CGRect? {
        guard let document, let layer = document.layer(id: id) else { return nil }
        if let stored = storedSolidFrame(frame, of: id) { return stored }
        return document.parentSpaceFrame(layer.withSlack(frame), of: id)
    }

    /// A layer's frame in the space it is STORED in — its parent's, which is
    /// the canvas for a layer sitting loose on it. This is what the Position &
    /// Size fields show: typing Y = 0 on a piece inside a group puts it at the
    /// top of its group, which is what the number on that layer says and what
    /// every other design tool does (`docs/design/ui-building.md`).
    ///
    /// Preview-aware: while a move or resize drag is in flight the document
    /// still holds the pre-drag frame, so anything that reads a number off a
    /// layer has to read the preview or it would sit still until mouse-up.
    /// A layer's angle in DEGREES, preview-aware for exactly the same reason
    /// the frame is: a turn in flight has not reached the document yet.
    func previewedAngle(of id: UUID) -> CGFloat {
        if let radians = previewRotations[id] {
            return LayerAngle.degrees(fromRadians: radians)
        }
        guard let layer = document?.layer(id: id) else { return 0 }
        return LayerAngle.degrees(fromRadians: layer.transform.rotation)
    }

    func previewedFrame(of id: UUID) -> CGRect? {
        if let frame = previewMoves[id], let document {
            return document.parentSpaceFrame(frame, of: id)
        }
        // A group's stored frame is an anchor, not a box: the number to show
        // is the box it occupies, in the same parent space.
        guard let layer = document?.layer(id: id) else { return nil }
        return layer.shownBox
    }

    /// The layers the Position & Size fields speak for: the whole
    /// multi-selection when there is one, else the one selected layer. Frames
    /// are in the space each layer's numbers are shown in — its parent's —
    /// and preview-aware, so a drag in flight is what the fields read.
    ///
    /// A layer inside a selected group takes no place of its own: the group
    /// already carries it, and setting both would move it twice. Locked layers
    /// stay in the list but accept nothing, so the section can say honestly
    /// how many of the picked layers a number reaches.
    var geometrySelection: LayerGeometrySelection {
        guard let document else { return LayerGeometrySelection([]) }
        let selected = actionableLayerIDs
        guard !selected.isEmpty else { return LayerGeometrySelection([]) }
        // Draw order, so the fields read the same way twice running.
        let members = document.allLayers.compactMap { layer -> LayerGeometrySelection.Member? in
            guard selected.contains(layer.id), let frame = previewedFrame(of: layer.id) else {
                return nil
            }
            var parent = document.parentID(of: layer.id)
            while let up = parent {
                if selected.contains(up) { return nil }
                parent = document.parentID(of: up)
            }
            // The group it sits in comes along, because a group that arranges
            // itself owns where its contents sit and the fields must say so
            // rather than taking a number and putting it back.
            let holder = document.parentID(of: layer.id).flatMap { document.layer(id: $0) }
            // The fields speak the box a person can see. A label's W is how
            // wide its words are, and typing one back puts the room the
            // renderer draws them in underneath it again.
            return LayerGeometrySelection.Member(id: layer.id,
                                                 frame: seenSolidBoxInParent(of: layer.id)
                                                    ?? layer.withoutSlack(frame),
                                                 editing: LayerGeometryEditing(
                                                    layer: layer, in: holder,
                                                    textTakesAHeight: Experiments.shared
                                                        .placementEnabled),
                                                 slack: layer.boxSlack,
                                                 angle: previewedAngle(of: layer.id))
        }
        return LayerGeometrySelection(members, lengths: lengthUnit)
    }

    /// A typed geometry field landing (Return, Tab, or a click away): every
    /// selected layer that accepts the field goes to the typed number, in ONE
    /// undo step. A locked layer, a field a layer does not accept, and a value
    /// that changes nothing are all no-ops, so tabbing through the fields
    /// without editing never puts anything in the undo stack.
    func setLayerGeometry(field: LayerGeometryField, to value: CGFloat) {
        // The angle is not in the box, so it takes the other door. Same field,
        // same landing rules, same one undo step: only the thing being written
        // is different.
        guard field.isFrameNumber else {
            commitRotations(geometrySelection.turning(to: value))
            return
        }
        commitGeometry(geometrySelection.applying(value, to: field))
    }

    /// An arrow-key press in a field: every selected layer steps from its own
    /// number, in ONE undo step, so a row that is spread out moves together
    /// and stays spread out.
    func stepLayerGeometry(field: LayerGeometryField, direction: Int, coarse: Bool) {
        guard field.isFrameNumber else {
            commitRotations(geometrySelection.steppingRotation(direction: direction,
                                                               coarse: coarse))
            return
        }
        commitGeometry(geometrySelection.stepping(field, direction: direction, coarse: coarse))
    }

    /// One undo step for a whole selection's worth of typed angles.
    ///
    /// The angles arrive in degrees, the unit the panel speaks, and are stored
    /// in radians, the unit the maths wants; `LayerAngle` is the only place
    /// the two meet. Resolved in draw order like the frames beside them, so
    /// the one undo step lands the same way every time.
    private func commitRotations(_ turns: [UUID: CGFloat]) {
        guard !turns.isEmpty, let document else { return }
        previewRotations = [:]
        dragPreviewGeneration += 1 // cancels an in-flight preview session
        clearPreviewAfterNextFrame = dragPreview != nil
        let ordered: [(id: UUID, radians: CGFloat)] = document.allLayers
            .compactMap { layer in
                guard let degrees = turns[layer.id] else { return nil }
                return (layer.id, LayerAngle.radians(fromDegrees: degrees))
            }
        perform { document in
            for turn in ordered {
                document.updateLayer(id: turn.id) { $0.transform.rotation = turn.radians }
            }
        }
    }

    /// One undo step for a whole selection's worth of typed frames.
    private func commitGeometry(_ moves: [UUID: CGRect]) {
        guard !moves.isEmpty, let document else { return }
        let moves = storingSolids(moves)
        previewMoves = [:]
        dragPreviewGeneration += 1 // cancels an in-flight preview session
        clearPreviewAfterNextFrame = dragPreview != nil
        // Resolved here, in draw order, so the one undo step lands the same way
        // every time. A group's box is the box its contents make, and
        // `resized(to:)` re-fits it: typing X moves it, typing W scales what is
        // inside it.
        let ordered: [(id: UUID, frame: CGRect)] = document.allLayers
            .compactMap { layer in
                guard let frame = moves[layer.id] else { return nil }
                return (layer.id, frame)
            }
        // A height typed into a text box is ROOM its words then sit in, and the
        // only place to spend that room is the Down row, which is part of the
        // placement experiment (`next-placement`). Off, a text box goes on
        // taking its height from its words exactly as it always did.
        let byHand = Experiments.shared.placementEnabled
        perform { document in
            let canvas = document.canvasSize
            // Typing a number at a piece inside a card that has been turned is
            // the same change a drag makes, so the card holds the pivot it had
            // and nothing else in it moves (`holdingTurnedPivots`).
            document.holdingTurnedPivots(above: ordered.map(\.id)) { document in
                for move in ordered {
                    document.updateLayer(id: move.id) {
                        $0 = $0.geometrySet(to: move.frame, canvas: canvas, byHand: byHand,
                                            captionPillSize: $0.measuredCaptionPillSize)
                    }
                }
            }
        }
    }

    func selectLayer(_ id: UUID?) {
        // Selecting from anywhere but the canvas walk (a panel row, a fresh
        // layer, a deselect) puts you back at the top level: the only thing
        // that puts you inside a group is deliberately going into it.
        let context = id.flatMap { document?.parentID(of: $0) }
        if groupContextID != context { groupContextID = context }
        selectedLayerID = id
        // Explicit deselection dissolves the multi-selection even when the
        // primary was already nil (didSet only fires on change).
        if id == nil, !multiSelectedLayerIDs.isEmpty { multiSelectedLayerIDs = [] }
    }

    /// A click on a Layers or Measurements row, with the modifier keys read
    /// the Finder's way: plain selects the row, shift ranges from the anchor,
    /// command toggles. `order` is that list's rows top to bottom (the Layers
    /// list and the Measurements list are different orders of the same
    /// stack). One row becomes the primary selection, two or more the same
    /// multi-selection a canvas marquee produces, so delete, hide, lock and
    /// Copy Measurements need no new paths.
    func clickRow(_ id: UUID, _ click: RowClick, in order: [UUID]) {
        var next = rowSelection
        next.selected = multiSelectedLayerIDs
        if let selectedLayerID { next.selected.insert(selectedLayerID) }
        next.click(id, click, in: order)
        // A row click puts you wherever the row lives, so picking a top-level
        // layer from the list steps you out of any group you were inside.
        let context = document?.parentID(of: id)
        if groupContextID != context { groupContextID = context }
        switch next.selected.count {
        case 0:
            selectLayer(nil)
        case 1:
            selectedLayerID = next.selected.first
        default:
            selectedLayerID = nil // didSet clears the multi-selection first
            multiSelectedLayerIDs = next.selected
        }
        // After the stores: setting the primary re-seeds the anchor, and a
        // toggle that leaves one row selected still anchors on the toggled row.
        rowSelection = next
    }

    /// Selects the Canvas pseudo-layer (panel row click): boundary handles
    /// appear on canvas and the Canvas inspector section opens.
    /// Picks a tile in the Library, or clears the pick with nil. Routed
    /// through the layer selection so the canvas, the layers list and the
    /// inspector all agree on what is selected.
    func selectLibraryItem(_ id: String?) {
        if id != nil { shelfPickedAt = ProcessInfo.processInfo.systemUptime }
        selectLayer(nil)             // ...which clears any tile in its didSet
        selectedLibraryItemID = id   // ...so this is the only thing selected
    }

    /// When a Library tile was last picked, so the shelf's pane can hold
    /// still for a double click (`shelfHoldsStill`). Not observed: the panel
    /// reads it in the pass the pick redraws anyway.
    @ObservationIgnored private var shelfPickedAt: TimeInterval = -.infinity

    /// How long the shelf holds still after a tile is picked: a double click,
    /// and a little more for the hand.
    static var shelfHoldSeconds: TimeInterval { NSEvent.doubleClickInterval + 0.15 }

    /// Whether a tile was picked a double click ago or less. Picking a tile
    /// lets go of the picked layer, and the sections that leave the panel
    /// with it must not move the shelf the second click is about to land on.
    var shelfHoldsStill: Bool {
        ProcessInfo.processInfo.systemUptime - shelfPickedAt < Self.shelfHoldSeconds
    }

    /// Puts the picked Library picture into the open document as a new layer,
    /// the same way a file dragged in from the Finder lands. One method, so
    /// the tile's double click, the item section's button and a playtest all
    /// run the same code.
    ///
    /// It places the picture the document ALREADY holds rather than reading a
    /// file again (`EditorState+Media.swift`), so putting one tile down twice
    /// leaves two layers pointing at one bitmap.
    func placeLibraryPick() {
        // A recording or a sound goes on the timeline at the playhead instead.
        if let clip = selectedClipItem {
            Task { await placeClipAtPlayhead(clip) }
            return
        }
        guard let item = selectedMediaItem else { return }
        placeMediaItem(item)
    }

    /// Lets go of the Library tile without touching the layer selection: what
    /// a click on the canvas that landed on nothing means.
    func clearLibraryPick() {
        if selectedLibraryItemID != nil { selectedLibraryItemID = nil }
    }

    func selectCanvas() {
        guard document != nil else { return }
        selectedLayerID = nil     // didSet clears the flag…
        isCanvasSelected = true   // …then it's raised for the pseudo-selection
    }

    /// A drag is starting on `id`: kick off the underlay + sprite renders.
    /// Until they land, per-move previews fall back to full submits.
    func beginLayerDrag(id: UUID) {
        // A hand on a keyed picture stops the lap where it is: that moment is
        // what the change lands on.
        if isMotionPlaying, isKeyedPicture { pauseMotionPreview() }
        guard dragPreview?.layerID != id else { return }
        dragPreview = nil
        clearPreviewAfterNextFrame = false
        dragPreviewGeneration += 1
        let generation = dragPreviewGeneration
        guard let doc = document, let layer = doc.layer(id: id) else { return }
        // A layer with keys in a document with time is drawn somewhere its
        // stored frame is not, and a drag on it is folded into keys as it goes
        // (`EditorState+PropertyKeys`): a sprite floated from the stored frame
        // would show it in the wrong place, so it re-renders per move instead.
        if dragMakesKeys(id) { return }
        // Zoom callouts can't be sprited: their content samples the backdrop,
        // and the leader lines must track the frame live. Text can't either: it
        // re-wraps on resize, so a stretched start-bitmap would distort glyphs.
        // Both fall back to full re-renders per move, which keeps them right.
        // A lens is in the same position and for the same reason: its picture
        // is whatever is underneath it, so a sprite of where it started shows
        // the wrong picture the moment it moves.
        guard layer.zoomCallout == nil, !layer.readsBackdrop else { return }
        if case .text = layer.content { return }
        // Nor can a 3D model: its eye, its floor and its light all change what
        // it looks like as it moves, so a picture of where it started is not
        // it anywhere else.
        if layer.isModel { return }
        // Nor can a piece inside a card that has been TURNED: the sprite is a
        // flat picture floated at the frame's own upright origin, so on a slant
        // it would sit beside the piece and upright over it, which is exactly
        // the smear a person sees. It falls back to a full re-render per move,
        // the same as text does, and that keeps it right.
        if !doc.inheritedTurn(of: id).isIdentity { return }
        // Nor can a layer drawn in space (turned about X or Y, pushed in depth,
        // inside a card that is, or under a camera that has moved): the sprite
        // is the layer drawn alone, through a camera of its own, and floating
        // it flat over its frame showed it untilted for the whole of a move and
        // stood still under a turn. It re-renders per move instead.
        if doc.drawnMap(of: id) != nil { return }
        // Padded by the furthest the layer draws past its box: its shadow and
        // blur, the pieces inside a group, and the corners its own turn swings
        // out. Without the turn, a rotated shape had its corners cut off flat
        // for the whole of a move (`dragSpritePadding`).
        let padding = layer.dragSpritePadding
        let blend = layer.effectiveBlendMode
        let renderer = previewRenderer
        let store = store
        // What is drawn under the layer and what is drawn over it, as two
        // pictures with the sprite floated between them, so a layer that sits
        // under another stays under it for the whole move. A stack that cannot
        // be cut that way (something over it mixes with what is under it)
        // re-renders per move instead, like text (`DragStackSplit`).
        guard let split = displayFiltered(doc).dragStackSplit(at: id) else { return }
        Task.detached(priority: .userInitiated) {
            let underlay = renderer.render(split.below, store: store)
            let overlay = split.above.flatMap { renderer.render($0, store: store) }
            let sprite = renderer.renderSprite(for: id, in: doc, store: store, padding: padding)
            await MainActor.run { [weak self] in
                guard let self, self.dragPreviewGeneration == generation,
                      let underlay, let sprite, (split.above == nil) == (overlay == nil) else { return }
                self.dragPreview = DragPreview(layerID: id, underlay: underlay, sprite: sprite,
                                               overlay: overlay, padding: padding, blendMode: blend)
            }
        }
    }

    // MARK: - Zoom

    func zoomIn() { zoomTowardCenter(zoom * 1.25) }
    func zoomOut() { zoomTowardCenter(zoom / 1.25) }

    /// The canvas is another size than the viewport was laid out for (the
    /// recording it is was replaced on disk): fitted afresh, as an opened
    /// document is.
    func fitCanvasToWindow() {
        guard let document else { return }
        viewport = fittedViewport(documentSize: document.canvasSize, in: canvasViewSize)
        appPlaced(canvasViewSize == .zero ? nil : viewport, fitted: true)
    }

    func zoomToFit() {
        guard let viewport else { return }
        self.viewport = fittedViewport(documentSize: viewport.documentSize, in: viewport.viewSize)
        appPlaced(self.viewport, fitted: true)
        canvasZoomControl.zoomed()
    }

    /// Actual size = the image at its on-screen POINT size (Preview-style): a
    /// Retina (pixelScale 2) screenshot shows at half its pixel dimensions so it
    /// matches how it looked on screen (17.14).
    func zoomToActualSize() { zoomTowardCenter(1 / documentPixelScale) }

    /// Absolute zoom (the toolbar slider / stop menu); Viewport clamps.
    func setZoom(_ newZoom: CGFloat) { zoomTowardCenter(newZoom) }

    /// Zoom expressed in POINTS (logical), not image pixels — what the toolbar
    /// shows. For a Retina capture (pixelScale 2), displayZoom 100% = actual
    /// zoom 0.5, so "100%" matches the on-screen size the user expects.
    var displayZoom: CGFloat { zoom * documentPixelScale }
    func setDisplayZoom(_ display: CGFloat) { setZoom(display / documentPixelScale) }

    /// Moves the canvas camera the least it can so `box` (in canvas points) is
    /// on screen, and does nothing at all when it already is
    /// (`Viewport.revealing`). What a command calls when it puts something new
    /// somewhere the person is not looking. `companion` is whatever the new
    /// thing came from, brought along when the two fit on screen together.
    func bringIntoView(_ box: CGRect, alongside companion: CGRect? = nil) {
        guard let viewport else { return }
        let revealed = companion.map { viewport.revealing(box, alongside: $0) }
            ?? viewport.revealing(box)
        guard revealed != viewport else { return }
        self.viewport = revealed
    }

    /// Aims the camera at a frame that was just MADE from a picked size
    /// (`Viewport.framing`): the frame on screen, at a scale you could draw in.
    /// A frame already big enough to work in does not move the camera at all,
    /// so this is `bringIntoView` plus the one case that one refuses, which is
    /// magnifying something small.
    func frameInView(_ box: CGRect) {
        guard let viewport else { return }
        let framed = viewport.framing(box)
        guard framed != viewport else { return }
        self.viewport = framed
    }

    private func zoomTowardCenter(_ newZoom: CGFloat) {
        guard let viewport else { return }
        let center = CGPoint(x: viewport.viewSize.width / 2, y: viewport.viewSize.height / 2)
        self.viewport = viewport.zoomed(to: newZoom, anchorInView: center)
        // Every zoom command ends here (the keys, the View menu, the zoom
        // stops), so the control comes up for each, even one that was already
        // at that zoom: it is the answer to having asked.
        canvasZoomControl.zoomed()
    }

    // MARK: - One undoable edit, and undo/redo

    /// One undoable edit. `announcing` is off for edits whose whole effect is
    /// in front of the person making them — setting a knob on the copy they
    /// have selected — because the pill exists to report what moved OUT OF
    /// SIGHT, and one that fires on every keystroke in a field is noise.
    /// `reportingLinkBreaks` is off for the few commands whose whole point IS
    /// the break — Unlink takes a color off its style on purpose — because a
    /// notice there is the app repeating your own command back at you.
    /// Applies a change that came from OUTSIDE this document — the shared shelf
    /// moved under it — without recording an undo step
    /// (`History.applyOutsideHistory`). Here rather than beside the rest of the
    /// shared-shelf code because the stack is this file's to write to.
    @discardableResult
    func applyOutsideHistory(_ update: (inout PhotonzDocument) -> Void) -> Bool {
        guard history != nil else { return false }
        flushSelectionToHistory()
        // Two acts, for the reason spelled out in `perform` below: the closure
        // runs while the stack is only being read.
        guard let change = history?.preparingOutsideHistory(update) else { return false }
        history?.record(change)
        return true
    }

    /// Runs `body` as ONE undo step, however many edits it lands: what an
    /// agent's command comes back with (`AgentWork`, `History.squash`), so one
    /// Command Z takes back one thing an agent did, the way it takes back one
    /// click. Picking a clip first and then cutting it is one step, not two.
    func asOneUndoStep(_ body: () -> Void) {
        flushSelectionToHistory()
        let mark = history?.mark
        body()
        flushSelectionToHistory()
        if let mark { history?.squash(since: mark) }
    }

    /// The same for a gesture whose edits land one pointer event at a time
    /// (Position Pattern's drag): the mark at the press, then
    /// `endOneUndoStep(since:)` at the release folds them into one step.
    func beginOneUndoStep() -> History.Mark? {
        flushSelectionToHistory()
        return history?.mark
    }

    func endOneUndoStep(since mark: History.Mark?) {
        flushSelectionToHistory()
        if let mark { history?.squash(since: mark) }
    }

    /// The same, for a body that waits on work it starts (a file read in, a
    /// mix written out), so what lands while it waits is folded in too.
    func asOneUndoStepAwaiting(_ body: () async -> Void) async {
        flushSelectionToHistory()
        let mark = history?.mark
        await body()
        flushSelectionToHistory()
        if let mark { history?.squash(since: mark) }
    }

    func perform(announcing: Bool = true, reportingLinkBreaks: Bool = true,
                 openingTheTimeline: Bool = true,
                 _ mutate: (inout PhotonzDocument) -> Void) {
        // Anything recorded supersedes a colour drag's live frames, including
        // the release that ends one. Each of these is written only when there
        // is something to clear: `@Observable` tells every reader about a
        // write whether or not the value moved, and every edit comes through
        // here (`keying-a-value-redraws-only-what-the-key-changes`).
        if paintPreview != nil { paintPreview = nil }
        // A tool owed back by a paste is owed back for exactly one step. Any
        // other edit landing on top means undo will step over that edit first,
        // and a tool reappearing several presses later is its own surprise.
        // The paste path re-arms this itself, right after its own edit lands.
        if pasteToolReturn != nil { pasteToolReturn = nil }
        // A pill offering Undo is about the step it reported; once another
        // lands on top its button would take off the wrong one, so it goes.
        if canvasNoticeUndoes != nil, copyConfirmation?.action == .undo {
            canvasNoticeUndoes = nil
            copyConfirmationTimer?.cancel()
            copyConfirmation = nil
        }
        let before = document
        flushSelectionToHistory()
        // On a video, an edit made by a key, a menu or an agent draws the
        // picture in its own pass and the timeline's tracks and the panel
        // follow in the next (`catchUpOnTheNextPassOnAVideo`), as Undo does:
        // in one pass a trim or a move held the 6 minute reference edit's
        // window 30 to 35 ms while it played, in two its longest is about 18
        // (`a-long-edit-with-transitions-plays-scrubs-and-ed`, 2026-11-14).
        // Stopped, with a clip picked (its panel full of sections), a trim
        // held it 54 to 55 ms in one pass and 31 to 44 in two (2026-11-15),
        // so this no longer waits for play. A drag let go is not split: its
        // bar stops following the hand in this pass, and would spring back to
        // where it was for a frame.
        if !Self.isHandLettingGo(NSApp.currentEvent) { catchUpOnTheNextPassOnAVideo() }
        // The edit is worked out first and recorded second, and never in one
        // mutating call on `history`. A command's closure is allowed to read
        // `document`, which reads `history` — renaming a layer does, for the
        // words read off a picture — and a read inside a write of the same
        // property is a hard stop in Swift, not a warning. It killed the app
        // on every rename for a day (2026-09-17). Working the edit out only
        // reads the stack, so the closure may read it too; recording runs no
        // caller code at all.
        var report = EditReport()
        // Two things every edit carries, in its own step: a layer it made lands
        // on the track a track's menu asked for, and a track the app made for a
        // layer goes when the edit leaves it with nothing on it, so a deleted
        // or grouped shape never leaves a row behind (`EmptyTracks.swift`).
        let landing = landingTrack
        if !liveGuideLayers.isEmpty { liveGuideLayers = [:] }
        // An alignment guide this edit moved or stretched is measured again
        // in the same step, however it moved (`AlignmentRemeasure.swift`).
        let guidePicture = alignmentPicture
        // The music a transition's sound is cut from, read before the edit.
        let effectsMusic = documentHasTime ? musicForEffects?.layerID : nil
        if let prepared = history?.preparing({ document in
            let was = document
            mutate(&document)
            if let landing {
                document.landNewLayers(since: was, onTrack: landing.trackID, atMS: landing.atMS)
            }
            // A title's whoosh and ticks follow it wherever the edit took it,
            // and go with it, in the same step (`TitleSounds.swift`).
            document.keepTitleSoundsInStep(since: was)
            // ...and a transition's whoosh or hit follows its cut
            // (`TransitionSoundBars.swift`).
            document.keepTransitionSoundsInStep(music: effectsMusic, since: was)
            // A measurement's name says what it reads ("Gap 16", "Size 320 ×
            // 48"), so the edit that adds or changes one names it in the same
            // step (`MeasureNaming`).
            document.keepAlignmentGuidesMeasured(since: was, picture: guidePicture)
            document.keepMeasureNamesInStep(since: was)
            document.dropTracksEmptied(since: was)
            // A framing backdrop runs the whole edit however long it has
            // grown or shrunk, so a clip laid in later never sits on black
            // (`RecordingFraming.swift`).
            document.keepBackdropSpanningTheEdit()
        }) {
            report = history?.record(prepared) ?? EditReport()
        }
        rerender()
        // Anything this edit changed about a component that follows the shared
        // shelf goes to the shelf, and from there to every other open window
        // (`EditorState+SharedComponents`).
        publishSharedComponents(changedFrom: before)
        if announcing { announceComponentSync(report.componentSync) }
        // Last, so a break wins the one canvas slot: an edit that reached ten
        // copies is expected, and one that quietly severed something is not.
        if reportingLinkBreaks { announceLinkBreaks(report.linkBreaks) }
        // A guide waiting for the person to DO something waits here, because
        // this is where every command in the app lands. Only when the document
        // really changed: `History.perform` records nothing for an edit that
        // changed nothing, and a guide must not move on for one either.
        if document != before {
            // Any edit to a recording switches View to Edit: a shape drawn on
            // it gets a row there, a cut shows there, and a person who started
            // editing is no longer only watching (`ViewEditMode`). Captions the
            // app wrote by itself are not somebody editing, so they pass
            // `openingTheTimeline: false`.
            if openingTheTimeline { switchToEditForAnEdit() }
            TutorialController.shared.note(.editMade, from: self)
            if let before, let after = document {
                TutorialController.shared.noteDocumentChange(from: before, to: after, in: self)
            }
        }
    }

    /// Says how many copies followed the edit that just landed
    /// (`docs/design/ui-building.md`, step C5). Editing an original changes
    /// things that are elsewhere on the canvas, often scrolled off it, so
    /// without this you change one thing and have no idea what else moved.
    /// Placing a copy and moving one both report nothing, because neither is
    /// an edit that reached anywhere.
    private func announceComponentSync(_ report: ComponentSyncReport) {
        guard Experiments.shared.componentsEnabled else { return }
        // A copy left holding a version somebody deleted is put back on one
        // that still exists, and nothing else on screen says so: the copy
        // simply draws something else the next time you look at it.
        if report.strandedInstances > 0 {
            let property = report.componentIDs.count == 1
                ? report.componentIDs.first.flatMap { document?.componentVariantName(of: $0) }
                : nil
            raiseCanvasNotice(.componentVersionGone(
                count: report.strandedInstances,
                version: report.strandedOnVersion,
                property: property ?? ComponentNaming.defaultVariantPropertyName))
            return
        }
        guard !report.isEmpty else { return }
        let named = report.componentIDs.count == 1
            ? report.componentIDs.first.flatMap { document?.mainComponent(componentID: $0)?.name }
            : nil
        raiseCanvasNotice(.componentInstances(count: report.updatedInstances, component: named))
    }

    /// Says that something stopped following what it came from, the same way
    /// for all four kinds of break (`LinkBreakReport`).
    ///
    /// Every break is silent by nature: painting over a color that wore a style
    /// looks exactly like painting a color, and deleting an original leaves the
    /// copies drawing what they always drew. You find out later, when an edit
    /// to the original stops arriving. This is the moment it is still cheap to
    /// press Command Z.
    ///
    /// Each kind is dropped when the feature it belongs to is switched off, so
    /// the pill never names a thing this build does not have.
    private func announceLinkBreaks(_ report: LinkBreakReport) {
        guard !report.isEmpty else { return }
        let styles = Experiments.shared.colorStylesEnabled
        let components = Experiments.shared.componentsEnabled
        let kept = report.breaks.filter { $0.kind == .colorStyle ? styles : components }
        guard !kept.isEmpty else { return }
        raiseCanvasNotice(.linksBroken(LinkBreakReport(breaks: kept)))
    }

    /// Puts the marquee back to the outline that belongs with the picture the
    /// stack just stepped to. Before `rerender`, so the checks in there — a
    /// canvas that changed size drops a selection that no longer means
    /// anything — get to look at the restored outline rather than the one it
    /// replaced.
    private func restoreSelectionFromHistory() {
        followingPick = nil
        guard Experiments.shared.selectionUndoEnabled, let snapshot = history?.selection else { return }
        if selection != snapshot.region { selection = snapshot.region }
        if selectionTargetsPixels != snapshot.targetsPixels { selectionTargetsPixels = snapshot.targetsPixels }
        // On a video, a step that moves the pick from one clip to another
        // lands in this pass and the pick follows in the next, so the panel
        // refilling for the other clip is not paid for in the same frame as
        // the timeline and the picture (`UndoPickFollows`).
        let leaving = selectedLayerID
        if UndoPickFollows.aPassLater(
            from: leaving, to: snapshot.picked.primary, restoredMulti: snapshot.picked.multi,
            leavingStillStands: leaving.map { document?.layer(id: $0) != nil } ?? false,
            documentHasTime: documentHasTime) {
            selectionAwaitingHistory = nil
            history?.syncSelection(snapshot)
            let owed = FollowingPick(leaving: leaving, snapshot: snapshot)
            followingPick = owed
            Task { @MainActor [weak self] in
                await NextRunLoopPass.start()
                guard let self, self.followingPick == owed else { return }
                self.settleFollowingPick()
            }
            return
        }
        restorePick(snapshot)
    }

    /// A pick an Undo or Redo has put on the stack and not yet in hand
    /// (`UndoPickFollows`). Cleared by the pass that hands it over, by the
    /// next step, and by anything that picks something else first.
    private struct FollowingPick: Equatable {
        let id = UUID()
        let leaving: UUID?
        let snapshot: SelectionSnapshot
        static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    }
    @ObservationIgnored private var followingPick: FollowingPick?

    /// Hands over the pick an Undo or Redo still owes, now. A no-op when
    /// nothing is owed, and when something else has been picked meanwhile:
    /// a click wins over a pick the stack was bringing back.
    private func settleFollowingPick() {
        guard let owed = followingPick else { return }
        followingPick = nil
        guard selectedLayerID == owed.leaving, let document else { return }
        restorePick(owed.snapshot)
        // Where you are follows what you are holding, as `rerender` has it.
        if Experiments.shared.layerGroupsEnabled, let id = selectedLayerID,
           groupContextID != document.parentID(of: id) {
            groupContextID = document.parentID(of: id)
        }
    }

    /// The layers a step picked, back in hand.
    private func restorePick(_ snapshot: SelectionSnapshot) {
        // ...and the layers that were picked under it, so the step after an
        // undo is the work rather than a re-pick: undo a stack and the two
        // things the band caught are picked again, undo a delete and ⌫
        // removes the same things again.
        let sameClip = selectedLayerID == snapshot.picked.primary
        if !sameClip { selectedLayerID = snapshot.picked.primary }
        // ...and the PIECE of a cut clip that was in hand, for the same reason
        // and with the same consequence: ⌫ only drops a piece you explicitly
        // picked, so an undo that left your hand empty made the key answer
        // nothing on the way back (`LayerPick.piece`).
        // On a video the piece's ring and its rows in the panel follow a pass
        // later, as they do after a cut (`pickPieceAPassLater`); the history
        // below is told the whole pick now.
        if sameClip {
            pickPieceAPassLater(snapshot.picked.piece, tellingHistory: false)
        } else if selectedClipPieceIndex != snapshot.picked.piece {
            selectedClipPieceIndex = snapshot.picked.piece
        }
        if multiSelectedLayerIDs != snapshot.picked.multi {
            multiSelectedLayerIDs = snapshot.picked.multi
            // A band has no anchor row, the same as when it was first swept:
            // the next ⇧-click in the list starts over from the row it lands on.
            rowSelection = ListSelection(selected: snapshot.picked.multi)
        }
        // Every write above told History the marquee had moved, which is true
        // of a person moving it and wrong of a restore: those didSets have
        // just overwritten the step's own snapshot with the half-restored one.
        // Putting it back last is what makes a second ⌘Z land where it should.
        selectionAwaitingHistory = nil
        history?.syncSelection(snapshot)
    }

    func undo() {
        guard !isPreviewing else { return }
        if modeler?.undoHeld() == true { return }
        discardDragPreview() // undone edits may invalidate a held sprite
        if stylePreview != nil { stylePreview = nil }
        if paintPreview != nil { paintPreview = nil }
        dropStaleBreakNotice()
        let returning = pasteToolReturn
        let pastedWasThere = returning.map { document?.layer(id: $0.layer) != nil } ?? false
        let before = document
        flushSelectionToHistory()
        catchUpOnTheNextPassOnAVideo()
        let symmetric = modeler?.sculpting.clayIsSymmetric
        history?.undo()
        modeler?.sculpting.keepSymmetry(symmetric)
        restoreSelectionFromHistory()
        rerender()
        // Ask's rows read whether their change is in the document now.
        ask.follow(document)
        // Stepping over an edit to a shared original is still an edit to it
        // everywhere: taking it back here takes it back in every document.
        publishSharedComponents(changedFrom: before)
        // Taking a paste back hands your tool back with it: the paste borrowed
        // the pointer, and the copy it borrowed it for is gone again.
        if var returning, pastedWasThere, document?.layer(id: returning.layer) == nil,
           let tool = returning.toolAfterUndo(pastedLayerGone: true, holding: activeTool) {
            setTool(tool)
            returning.markReturned()
            pasteToolReturn = returning // setTool cleared it; redo still needs it
        }
        // Only when something actually came back. ⌘Z on an empty stack does
        // nothing, and a guide teaching undo must not claim it did.
        if document != before { TutorialController.shared.note(.undone, from: self) }
    }

    func redo() {
        guard !isPreviewing else { return }
        if modeler?.redoHeld() == true { return }
        discardDragPreview()
        if stylePreview != nil { stylePreview = nil }
        if paintPreview != nil { paintPreview = nil }
        dropStaleBreakNotice()
        let returning = pasteToolReturn
        let pastedWasGone = returning.map { document?.layer(id: $0.layer) == nil } ?? false
        let before = document
        flushSelectionToHistory()
        catchUpOnTheNextPassOnAVideo()
        let symmetric = modeler?.sculpting.clayIsSymmetric
        history?.redo()
        modeler?.sculpting.keepSymmetry(symmetric)
        restoreSelectionFromHistory()
        rerender()
        ask.follow(document)
        // Stepping over an edit to a shared original is still an edit to it
        // everywhere: taking it back here takes it back in every document.
        publishSharedComponents(changedFrom: before)
        // ...and putting the paste back takes the pointer up again, so undo
        // and redo of one paste read the same both ways round.
        if var returning, pastedWasGone, document?.layer(id: returning.layer) != nil,
           let tool = returning.toolAfterRedo(pastedLayerBack: true, holding: activeTool) {
            setTool(tool)
            returning.isReturned = false
            pasteToolReturn = returning
        }
    }

    /// A "stopped following" notice is about the edit that just happened, so
    /// stepping over that edit takes it off screen. Leaving it up would have
    /// the canvas saying a link is broken a second after undo put it back.
    private func dropStaleBreakNotice() {
        switch copyConfirmation?.subject {
        // A shape that has just been un-drawn cannot still be the plain colour
        // its tool remembers, so that notice goes with it.
        case .linksBroken, .toolColorStyle: break
        default: return
        }
        copyConfirmationTimer?.cancel()
        copyConfirmation = nil
    }

    /// Takes the pictures of layers that have gone out of the thumbnail
    /// caches, writing a cache only when something in it died.
    private func pruneDeadThumbnails(in document: PhotonzDocument) {
        if !thumbnailCache.isEmpty {
            let ids = Set(document.layers.map(\.id))
            if let pruned = thumbnailCache.withoutDead(keeping: ids.contains) { thumbnailCache = pruned }
        }
        guard !shelfThumbnails.isEmpty || !iconPreviews.isEmpty else { return }
        var living = Set<UUID>()
        document.forEachLayer { living.insert($0.id) }
        if let pruned = shelfThumbnails.withoutDead(keeping: { living.contains($0.id) }) { shelfThumbnails = pruned }
        if let pruned = iconPreviews.withoutDead(keeping: { living.contains($0.frameID) }) { iconPreviews = pruned }
    }

    // MARK: - Rendering

    func rerender() {
        guard let document = history?.current else {
            renderedImage = nil
            shownMomentMS = nil
            shownDrawnDocument = nil
            viewport = nil
            selection = nil
            cropRect = nil
            selectedLayerID = nil
            groupContextID = nil
            previewMoves = [:]
            componentDropRoom = nil
            dragPreview = nil
            editingTextLayerID = nil
            editingCaptionLayerID = nil
            stylePreview = nil
            paintPreview = nil
            thumbnailCache = [:]
            shelfThumbnails = [:]
            iconPreviews = [:]
            return
        }
        // What the passes after this one ask of the edit is worked out off
        // the main thread while this one draws, and kept with the document.
        if documentHasTime, isCatchingUpOnTheNextPass {
            Task.detached(priority: .userInitiated) { document.workOutWhatAnEditAsksNext() }
        }
        // A page open in the browser follows the drawing.
        if webPreview != nil { rewriteWebPreviewSoon() }
        // A change of length moves no second on the timeline in one frame
        // (`TimelineZoomGlide`).
        noteTimelineLength()
        // A title's sounds are made, not shipped: any score this document
        // plays that has no file yet gets one now (`TitleSoundFiles`).
        TitleSoundFiles.prepare(for: document, music: musicForEffects)
        // ...and so are a transition's, cut from the music (`TransitionSoundFiles`).
        TransitionSoundFiles.prepare(for: document)
        // Thumbnails for layers that no longer exist are dead weight. Each
        // cache is written only when a picture in it has died: they are
        // watched, and until 2026-11-14 the prune ran whenever the cache's
        // count differed from the layer count, which on a video is every edit,
        // so every edit rewrote all three and copied every layer to do it
        // (`CachePruningTests`).
        pruneDeadThumbnails(in: document)
        // Crop/resize/undo can change the canvas size; keep the camera in sync.
        if var vp = viewport, vp.documentSize != document.canvasSize {
            vp.documentSize = document.canvasSize
            viewport = vp.clamped()
            // A selection from the old canvas no longer means anything reliable.
            selection = nil
            // Same for a pending crop rect (undo/redo mid-crop): restart from
            // the full new canvas.
            if activeTool == .crop {
                cropRect = Crop.fitted(CGRect(origin: .zero, size: document.canvasSize), to: cropAspect)
            }
        }
        // Undo can remove the selected layer out from under us.
        if let id = selectedLayerID, document.layer(id: id) == nil {
            selectedLayerID = nil
        }
        // Undoing a ⌘G takes the group you were standing inside away with it.
        if let id = groupContextID, document.layer(id: id) == nil {
            groupContextID = nil
        }
        // Where you are follows what you are holding. Dragging a layer off a
        // screen takes it out of that screen, and if the context stayed behind,
        // Escape would jump back to the screen the layer just left.
        if Experiments.shared.layerGroupsEnabled, let id = selectedLayerID,
           groupContextID != document.parentID(of: id) {
            groupContextID = document.parentID(of: id)
        }
        // Same for the multi-selection (undoing a batch duplicate takes the
        // copies it selected away), so the Layers menu never stays enabled
        // over layers that no longer exist. One survivor becomes the primary.
        if !multiSelectedLayerIDs.isEmpty {
            let alive = multiSelectedLayerIDs.filter { document.layer(id: $0) != nil }
            if alive.count != multiSelectedLayerIDs.count {
                if alive.count == 1 { selectedLayerID = alive.first }
                else { multiSelectedLayerIDs = alive }
            }
        }
        // Same for a per-layer crop target: fall back to a document crop.
        if let id = cropTargetLayerID, document.layer(id: id) == nil {
            cropTargetLayerID = nil
            if activeTool == .crop {
                cropRect = Crop.fitted(CGRect(origin: .zero, size: document.canvasSize), to: cropAspect)
            }
        }
        // Same for the layer behind an inline text edit (the canvas cancels
        // its editor when the layer disappears).
        if let id = editingTextLayerID, document.layer(id: id) == nil {
            editingTextLayerID = nil
        }
        if let id = editingCaptionLayerID, document.layer(id: id) == nil {
            editingCaptionLayerID = nil
        }
        notePreviewOffer(document)
        // Playing, the clock's next step draws this document at its moment
        // anyway, a refresh from now. Drawing it here as well worked the whole
        // moment out twice, and the first time in the edit's own pass: 2.5 to
        // 4 ms of every trim, move, blade, undo and transition made while an
        // hour long edit played (2026-11-25).
        if clockDrawsTheNextMoment || isCanvasResting { return }
        submit(document)
    }

    /// What the CANVAS shows, which is not quite the document: the measure Show
    /// filter, the layer standing behind an open inline editor, and the pill
    /// behind an open caption field are all editing state rather than content.
    /// Export paths rasterize the document itself and never come through here.
    private func displayDocument(_ document: PhotonzDocument) -> PhotonzDocument {
        var document = displayFiltered(document)
        // Preview's looks are the same kind of thing: what is shown right now,
        // on a value nothing keeps, so leaving has nothing to put back
        // (`ComponentPreview.drawn`).
        if isPreviewing { document = previewSession.drawn(document) }
        // ...and where in its loop the preview is, which is the same kind of
        // fact: the motion is never stored, it is worked out at the moment the
        // canvas is drawn, exactly like the blur and the shadow above it. Stop
        // the preview and the picture is the picture you drew
        // (`LayerMotion.swift`).
        // A bar under a hand on the timing strip, first: the canvas has to play
        // the timing the HAND has, not the one still written down, or dragging
        // a bar while the preview runs would show you the lag you had before
        // you started moving it (`EditorState+MotionStrip`). The held lap comes
        // with it, so the loop does not change length mid-drag either.
        document = withDraggedMotionTiming(document)
        // ...and a title part's bar, so the part arrives where the hand has
        // its end (`EditorState+TitlePartBars`).
        document = withDraggedTitlePart(document)
        // ...and any other part's bar (`EditorState+TimelineChildRows`).
        document = withDraggedPartBar(document)
        // ...and a CLIP's bar under a hand, for exactly the same reason: a
        // trim has to show you the frame it is about to land on rather than
        // the one you started the drag from (`EditorState+ClipBar`). Writing
        // absolute values, so the shown document having already had it applied
        // costs nothing.
        document = withDraggedClipBar(document)
        // ...and a caption's WORD under a hand on the Words lane, so the line
        // lights its words at the times the hand is giving them.
        document = withDraggedCaptionWord(document)
        // ...and a stop on a speed curve, so the picture plays the ramp the
        // hand is giving it (`EditorState+SpeedCurve`).
        document = withDraggedSpeedStop(document)
        // ...and a zoom's bar or box under a hand (`EditorState+Zoom`).
        document = withDraggedZoom(document)
        // ...and the BAND over a cut under a hand, for the third time for the
        // same reason: dragging a dissolve longer has to show you the dissolve
        // it is about to be (`EditorState+ClipTransitions`).
        document = withDraggedClipTransition(document)
        // A colour being chosen for a From or a To, before the blend below
        // reads the pair: the loop keeps running while the picker is open, so
        // the swing you are watching is painted the colour under your hand
        // rather than the one still written down (`EditorState+Motion`).
        document = withPreviewedMotionValue(document)
        // ...and a path handle under a hand, before the moment below is
        // worked out, so a layer part way along the path rides the arc as it
        // bends (`EditorState+MotionPath`).
        document = withPreviewedMotionPath(document)
        if document.isKeyedPicture {
            // A keyed picture is drawn at its playhead, stopped or playing:
            // what is on the canvas is the moment the next change lands on.
            document = document.moved(toMotionTimeMS: isMotionPlaying ? motionPlayheadMS : documentTimeMS)
        } else if Experiments.shared.motionEnabled, isMotionPlaying, document.hasMotion {
            document = document.moved(toMotionTimeMS: motionPlayheadMS)
        }
        // A document that HAS time is drawn at the moment the playhead is on:
        // whatever is off screen then is taken off screen, and every clip shows
        // the frame that moment lands on (`DocumentTime.drawn(atTimeMS:)`).
        // This is the whole of "what is drawn at a moment is what the renderer
        // composites for that moment" — the renderer itself is untouched,
        // because what it gets is an ordinary document full of pictures.
        // A frame still being read is stood in for by the newest one the
        // window has, so a decode that runs late holds the picture rather than
        // blanking it (`MovieFramesInHand.swift`).
        if document.hasTime {
            // Which side a stand-in comes from: the side the playhead came
            // from, and for anything but the clock, simply the nearest frame
            // (`MovieFramesInHand.nearest`).
            var inHand = movieFramesStorage?.inHand
            inHand?.travel = playheadTravel
            inHand?.nearest = !isDocumentPlaying
            if startGoesWithout(inHand, in: document) { inHand?.nearOnly = MoviePlayPass.startStandInFrames }
            if let replaying = titlePartReplaying, isDocumentPlaying {
                document = document.drawn(atTimeMS: documentTimeMS, onlyMoving: replaying.piece,
                                          inTitle: replaying.title, framesInHand: inHand)
            } else {
                document = document.drawn(atTimeMS: documentTimeMS, framesInHand: inHand)
            }
            // A zoom picked while the transport is stopped shows the whole
            // picture, so its box can be seen and moved over what it frames.
            document = withZoomInHandUnzoomed(document)
        }
        // The inline editor overlay stands in for the layer being edited.
        if let id = editingTextLayerID {
            document.updateLayer(id: id) { $0.isVisible = false }
        }
        // The pivot under a hand. Written onto the picture the motion above
        // has already been worked out on, which is safe because a pivot is
        // never blended: it is read at the moment the layer is DRAWN
        // (`Layer.turnPivot`). So the canvas shows the layer turning about
        // where the crosshair is now, which is the whole of what dragging one
        // is for.
        if Experiments.shared.motionEnabled, let preview = motionPivotPreview,
           let layer = motionLayer {
            document.updateLayer(id: layer.id) { edited in
                guard var motions = edited.motions,
                      let index = motions.firstIndex(where: { $0.id == preview.motionID }) else { return }
                motions[index].pivot = preview.pivot
                edited.motions = motions
            }
        }
        // A lens slider under a finger: the canvas shows where the pull is
        // now, not where the document still says it is.
        if let preview = lensAmountPreview {
            document.updateLayer(id: preview.id) { layer in
                guard var lens = layer.lens else { return }
                lens.amount = preview.amount
                layer.content = .lens(lens)
            }
        }
        // ...and a spotlight's Dim, Blur or Feather.
        if let preview = spotlightPreview {
            document.updateLayer(id: preview.id) { layer in
                guard layer.lens != nil else { return }
                layer.content = .lens(preview.content)
            }
        }
        // A callout's Fill opacity under a finger, for the same reason.
        if let preview = calloutFillPreview {
            document.updateLayer(id: preview.id) { layer in
                guard var callout = layer.zoomCallout else { return }
                callout.fillOpacity = preview.opacity
                layer.content = .zoomCallout(callout)
            }
        }
        // A caption edit suppresses just the pill; the arrow stays visible.
        if let id = editingCaptionLayerID {
            document.updateLayer(id: id) { layer in
                if var a = layer.annotation {
                    a.caption = nil
                    layer.content = .annotation(a)
                }
            }
        }
        return document
    }

    /// Redraws the part of the document you can see at the resolution it is
    /// being shown at, so placed words stay as sharp as the ones being typed.
    ///
    /// Only worth doing when the canvas is showing the picture bigger than it
    /// is: at or below 1:1 the stretched composite already has a pixel for
    /// every pixel and a second copy of it would buy nothing. Skipped mid-drag
    /// too, where the canvas is floating a sprite over a held-back composite
    /// and a sharp copy of the settled document would contradict it.
    ///
    /// `showing` is the picture the canvas was just handed, which is not always
    /// the committed one: a preview submits a document nothing has been done to
    /// yet, and a sharp copy of the SETTLED document would be drawn straight
    /// over the top of it and quietly undo what the preview was showing.
    /// `displayed` is `preview` as the canvas draws it (`displayDocument`),
    /// when the caller already has it: working it out is a walk of the whole
    /// document, and a step of the playhead used to do it twice.
    ///
    /// `withTheNextFrame` is for a caller that has just asked for a new
    /// picture: the tile on screen was drawn for the moment that picture
    /// replaces, so it comes down in the same pass the picture goes up. Taken
    /// down here, a step of the playhead drew the canvas once for that and
    /// again for the picture, and the first of the two was spent showing the
    /// old moment less sharply (`first-long-jump-when-zoomed-in-walk`).
    /// A keyed picture was stopped at its playhead, so it has a sharp tile of
    /// that moment, and the tile sits over the composite. Left there it hides
    /// every frame of the play and the picture stands frozen under a selection
    /// that turns. It goes with the first moving frame, so nothing flashes.
    private func letGoOfCrispTileForPlay() {
        crispTileTask?.cancel()
        crispTileTask = nil
        stopPlayTiles()
        if crispTile != nil { crispTileOutOfDate = true }
    }

    /// Asks for a sharp tile of a playing frame, `display` as the canvas draws
    /// it. Laid over the composite when it lands, replacing the last frame's,
    /// so the canvas is as sharp playing as stopped. A 24 unit icon at 800% is
    /// 384 pixels square and costs about a millisecond; the whole of a window
    /// at 800% over a big canvas is a few (`PlayTilePerfTests`). A frame whose
    /// tile is still drawing is skipped rather than queued, so a slow one
    /// lowers how often the tile changes, never how often the composite does.
    private func drawPlayTile(_ display: PhotonzDocument) {
        crispTileTask?.cancel()
        crispTileTask = nil
        guard Experiments.shared.crispZoomEnabled, dragPreview == nil, !windowClosed,
              let viewport else {
            letGoOfCrispTileForPlay()
            return
        }
        let scale = viewport.zoom * (hostWindow?.backingScaleFactor ?? 2)
        // A scene lit by a real light is traced no bigger than the canvas's
        // quick look whatever the zoom (`DocumentRenderer.previewLongestSide`),
        // so a tile is no sharper than the picture under it, and each one was
        // a second trace of every playing frame on the same tracer.
        guard scale > 1.01, display.light?.real == nil, let region = visibleDocumentRect(viewport) else {
            letGoOfCrispTileForPlay()
            return
        }
        if playTileViewport != viewport {
            playTileRun += 1
            playTileViewport = viewport
        }
        let run = playTileRun
        let tiles: TileScheduler
        if let existing = playTileScheduler {
            tiles = existing
        } else {
            tiles = TileScheduler(store: store, renderer: tileRenderer) { [weak self] delivery in
                await MainActor.run { self?.showPlayTile(delivery) }
            }
            playTileScheduler = tiles
        }
        // Past 2x the canvas shows pixels squarely, as `refreshCrispTile` does.
        let nearest = viewport.zoom >= 2
        let colors = canvasColorSpace
        Task {
            await tiles.submit(display, region: region, scale: scale, magnifyNearest: nearest,
                               colorSpace: colors, stamp: run)
        }
    }

    private func showPlayTile(_ delivery: TileScheduler.Delivery) {
        guard !windowClosed, isMotionPlaying, dragPreview == nil,
              delivery.stamp == playTileRun, let tile = delivery.tile,
              let viewport = playTileViewport, self.viewport == viewport else { return }
        crispTileOutOfDate = false
        crispTileKeptUntilReplaced = false
        playTileShowing = true
        crispTile = tile
        crispTileViewport = viewport
        playTileCount += 1
        recentPlayTileMS.append(delivery.drawMS)
        if recentPlayTileMS.count > 400 { recentPlayTileMS.removeFirst(100) }
    }

    /// No playing frame's tile lands from here on.
    /// A frame of a playing video, put on the canvas without telling SwiftUI.
    ///
    /// Handed through SwiftUI, every frame built the canvas again and made a
    /// pass over the whole window, and a pass costs about as much again as the
    /// timeline has views, whatever started it: on the 6 minute reference edit
    /// those passes were most of what was left of the main thread while it
    /// played (`EditorState+PanelPlayhead`). The picture and the moment are
    /// still kept, quietly, so anything that builds the canvas later builds it
    /// with this frame, and the canvas is handed the document posed at the
    /// frame's moment, so a click lands on what is drawn.
    ///
    /// Only while playing or while a hand scrubs the playhead, and only when
    /// the canvas says the picture is all that changes
    /// (`CanvasNSView.showPlayingPicture`); anything else goes the usual way,
    /// and stopping or letting go does too, so the frame left on screen is
    /// built as every still picture is.
    private func showPlayingPicture(_ picture: CGImage, surface: IOSurfaceRef?, moment: Int?) -> Bool {
        guard isDocumentPlaying || playheadInHand, moment != nil, !crispTileOutOfDate, crispTile == nil,
              let playingPictures else { return false }
        let keptImage = _renderedImage
        let keptMoment = _shownMomentMS
        _renderedImage = picture
        _shownMomentMS = moment
        let posed = documentHasKeyClock ? canvasGeometryDocument : nil
        if playingPictures(picture, surface, posed) {
            pictureShownQuietly = true
            return true
        }
        _renderedImage = keptImage
        _shownMomentMS = keptMoment
        return false
    }

    /// Tells everything that watches the picture about the frames that went
    /// up quietly, once, when play stops or the hand on the playhead lets go.
    func catchUpOnQuietPictures() {
        guard pictureShownQuietly else { return }
        pictureShownQuietly = false
        renderedImage = _renderedImage
        shownMomentMS = _shownMomentMS
    }

    private func stopPlayTiles() {
        playTileRun += 1
        playTileViewport = nil
        if let tiles = playTileScheduler {
            Task { await tiles.dropPending() }
        }
    }

    private func refreshCrispTile(showing preview: PhotonzDocument? = nil,
                                  displayed: PhotonzDocument? = nil,
                                  withTheNextFrame: Bool = false) {
        guard !isCanvasResting else { return }
        crispTileTask?.cancel()
        crispTileTask = nil
        // A playing frame's tile is held like a landing stroke's: up until the
        // stopped picture's replaces it, and that one drawn straight away.
        let landing = crispTileForLandingStroke || (playTileShowing && crispTile != nil)
        crispTileForLandingStroke = false
        playTileShowing = false
        stopPlayTiles()
        crispTileKeptUntilReplaced = false
        // Anything on screen was drawn for a different moment than this one.
        if withTheNextFrame, crispTile != nil {
            crispTileOutOfDate = true
            crispTileKeptUntilReplaced = landing
        } else {
            crispTileOutOfDate = false
            // Written only when there is something to take down: `@Observable`
            // tells every reader about a write whether or not the value
            // changed, and this runs for every frame of a playing video, where
            // each pass SwiftUI makes costs as much again as the timeline has
            // views (`EditorState+PanelPlayhead`).
            if crispTile != nil { crispTile = nil }
            if crispTileViewport != nil { crispTileViewport = nil }
        }

        guard Experiments.shared.crispZoomEnabled,
              dragPreview == nil,
              let viewport,
              let settled = history?.current else {
            crispTileKeptUntilReplaced = false
            return
        }
        let document = preview ?? settled
        let scale = viewport.zoom * (hostWindow?.backingScaleFactor ?? 2)
        guard scale > 1.01, let region = visibleDocumentRect(viewport) else {
            crispTileKeptUntilReplaced = false
            return
        }

        let display = (preview == nil ? nil : displayed) ?? displayDocument(document)
        let renderer = tileRenderer
        let store = self.store
        // Past 2x somebody is inspecting pixels and wants to see them squarely,
        // which is the rule the canvas already follows for the whole composite.
        let nearest = viewport.zoom >= 2
        let colors = canvasColorSpace
        crispTileTask = Task { [weak self] in
            // Let the edit or the gesture settle first. The composite lands
            // immediately either way; this only decides how soon the sharp copy
            // follows it, and drawing one per keystroke would spend a whole
            // window's worth of pixels on a frame nobody looks at.
            // A landed brush stroke is one edit, not a run of keystrokes, and
            // its overlay is holding the picture until this arrives.
            if !landing { try? await Task.sleep(for: .milliseconds(90)) }
            guard !Task.isCancelled else { return }
            let tile = await Task.detached(priority: .userInitiated) {
                renderer.renderTile(display, store: store, region: region,
                                    scale: scale, magnifyNearest: nearest, colorSpace: colors)
            }.value
            guard !Task.isCancelled, let self else { return }
            // The camera or the document may have moved on while this drew.
            guard self.viewport == viewport, self.history?.current == settled else {
                if self.crispTileKeptUntilReplaced {
                    self.crispTileKeptUntilReplaced = false
                    self.crispTileOutOfDate = false
                    self.crispTile = nil
                    self.crispTileViewport = nil
                }
                return
            }
            self.crispTileKeptUntilReplaced = false
            self.crispTileOutOfDate = false
            self.crispTile = tile
            self.crispTileViewport = viewport
        }
    }

    /// The part of the document inside the window, in document points.
    private func visibleDocumentRect(_ viewport: Viewport) -> CGRect? {
        guard viewport.zoom > 0 else { return nil }
        let visible = CGRect(x: -viewport.origin.x / viewport.zoom,
                             y: -viewport.origin.y / viewport.zoom,
                             width: viewport.viewSize.width / viewport.zoom,
                             height: viewport.viewSize.height / viewport.zoom)
        let canvas = CGRect(origin: .zero, size: viewport.documentSize)
        let inside = visible.intersection(canvas)
        guard !inside.isNull, inside.width >= 1, inside.height >= 1 else { return nil }
        return inside
    }

    /// Hands a document (committed or move-preview) to the render scheduler.
    func submit(_ document: PhotonzDocument) {
        let submitted = document
        let displayed = displayDocument(document)
        #if PHOTONZ_PLAYTEST
        playtestLastDrawn = displayed
        #endif
        var document = displayed
        // A recording is composited at the size it is shown rather than at
        // its own (`CompositeScale`): a full-screen Retina recording fitted in
        // a window is shown at under half its pixels, and drawing all of them
        // every refresh of a scrub kept the picture behind the hand.
        // The renderer is told the scale too: it is what sets words out in
        // their own box again, and without it a title on a big recording drew
        // nothing at all.
        var contentScale: CGFloat = 1
        if document.hasTime {
            let scale = CompositeScale.forShown(zoom * (hostWindow?.backingScaleFactor ?? 2))
            if scale < 1 {
                let size = CGSize(width: (document.canvasSize.width * scale).rounded(),
                                  height: (document.canvasSize.height * scale).rounded())
                document = document.magnified(by: scale)
                document.canvasSize = size
                contentScale = scale
            }
        }
        // Not the settling kind while the motion preview is running: that one
        // waits for the picture to stop changing, and a playing one never does.
        // While it plays, each frame gets a sharp tile of its own instead
        // (`drawPlayTile`), drawn one at a time and newest first.
        defer {
            if !isMotionPlaying {
                refreshCrispTile(showing: submitted, displayed: displayed, withTheNextFrame: true)
            } else {
                drawPlayTile(displayed)
            }
        }
        if scheduler == nil {
            scheduler = RenderScheduler(store: store, onDelivery: { [weak self] frame in
                await MainActor.run {
                    // Drop the frame if the document was closed while rendering.
                    guard let self, self.history != nil, !self.windowClosed else { return }
                    let moment = frame.document.hasTime ? frame.stamp : nil
                    self.scrubAsks.shown(frame.tag >> 1)
                    self.shownDrawnDocument = frame.document
                    if !(frame.image.map { self.showPlayingPicture($0, surface: frame.surface, moment: moment) } ?? false) {
                        self.renderedImage = frame.image
                        if self.crispTileOutOfDate, !self.crispTileKeptUntilReplaced {
                            self.crispTileOutOfDate = false
                            self.crispTile = nil
                            self.crispTileViewport = nil
                        }
                        if self.shownMomentMS != moment { self.shownMomentMS = moment }
                    }
                    if let pending = self.typeInOnceShown, moment == pending.atMS {
                        self.typeInOnceShown = nil
                        self.askToTypeIn(pending.layerID)
                    }
                    #if PHOTONZ_PLAYTEST
                    if frame.tag & 1 == Self.drawnFromTheExactFrames { self.playtestShownExactMomentMS = moment }
                    if self.playtestRecordsDrawnFrames, let moment {
                        self.playtestPicturesPutUp.append((moment, frame.tag & 1 == Self.drawnFromTheExactFrames,
                                                           CACurrentMediaTime()))
                        self.playtestShownFrameIDs = self.playtestDrawnFrameIDs[moment]
                    }
                    if let tap = self.playtestPictureTap, let moment, let image = frame.image {
                        tap(image, moment, frame.document, self.playtestTapPresent.removeValue(forKey: frame.tag) ?? [])
                    }
                    #endif
                    if moment != nil {
                        self.recentCompositeTimes.append((frame.drawMS, frame.sinceAskedMS))
                        if self.recentCompositeTimes.count > 400 { self.recentCompositeTimes.removeFirst(100) }
                    }
                    self.canvasFrameCount += 1
                    if self.clearPreviewAfterNextFrame {
                        self.clearPreviewAfterNextFrame = false
                        self.dragPreview = nil
                    }
                }
            })
        }
        guard let scheduler else { return }
        if document.hasTime {
            drawWordsAhead(of: submitted, contentScale: contentScale, canvasSize: document.canvasSize, on: scheduler)
        }
        let moment = documentTimeMS
        // A recording's frames come and go many times a second, so its render
        // draws from the pictures as they were at this moment: a frame the
        // budget lets go while the render waits its turn would otherwise draw
        // as nothing (`scrubbing-is-smooth-never-goes-black-and-the-pic`).
        let pictures = document.hasTime ? store.snapshot() : nil
        let colors = canvasColorSpace
        var tag = 0
        #if PHOTONZ_PLAYTEST
        // Whether this picture is of the frames under the playhead or of
        // stand-ins for some of them: every frame the moment shows is in the
        // pictures the render draws from.
        if let pictures, submitted.movieFrames(atTimeMS: moment)
            .allSatisfy({ pictures.image(for: $0.ref) != nil }) {
            tag = Self.drawnFromTheExactFrames
        }
        if playtestRecordsDrawnFrames, let pictures {
            if playtestDrawnFrameIDs.count > 2000 { playtestDrawnFrameIDs = [:] }
            playtestDrawnFrameIDs[moment] = Set(Self.recordingFrameRefs(in: document)
                .filter { pictures.image(for: $0) != nil }.map(\.id))
        }
        #endif
        // Numbered, so the picture says which ask it answers
        // (`ScrubPictureAsks`); the bit below is the playtest's.
        let number = scrubAsks.asked()
        let askedTag = number << 1 | tag
        #if PHOTONZ_PLAYTEST
        if playtestPictureTap != nil, let pictures {
            if playtestTapPresent.count > 500 { playtestTapPresent = [:] }
            playtestTapPresent[askedTag] = Set(Self.imageRefs(in: document)
                .filter { pictures.image(for: $0) != nil }.map(\.id))
        }
        #endif
        // Handed in now, not from a task: a task started here waits for the
        // main actor's next turn before it runs, which is after the rest of
        // the hand's move and of whatever else the turn holds, and a dragged
        // playhead's picture started drawing 1 ms after the move in the
        // middle and 4 to 5 ms at the slow end, with a draw of 6 to 7 ms
        // then missing the refresh it could have made
        // (`scrubbing-a-long-edit-never-trails-the-pointer-b`, pass 8).
        // A hand moving the playhead is shown every recording frame the
        // plain way, the sharp one still in hand from where it rested
        // included; holding still asks again without, and gets it sharp
        // (`DocumentRenderer.renderInteractiveFrame`).
        let inPassing = playheadInHand && !playheadSettled && !isDocumentPlaying
        // Playing or under a hand, a scene lit by a real light is traced more
        // cheaply, so the picture keeps moving; stopped, the same moment is
        // drawn again at the canvas's look (`DocumentRenderer.realLightQuality`).
        // So is a day dragged along its strip (`SunSkyInspector`).
        let moving = isDocumentPlaying || inPassing || dayInHand
        scheduler.submit(document, store: pictures, stamp: moment, contentScale: contentScale,
                         colorSpace: colors, tag: askedTag, inPassing: inPassing, moving: moving)
    }

    struct WordsDrawnAheadKey: Equatable {
        let moments: [Int]
        let contentScale: CGFloat
        let canvasSize: CGSize
    }

    /// Each title's words set out and kept before a hand dragging the
    /// playhead reaches them, once for each set of titles and each size the
    /// video is shown at (`PhotonzDocument.momentsToDrawWordsAhead`). The
    /// first time a drag crossed the letter-by-letter title at 2:44 of the 6
    /// minute reference edit, its letters were set out inside that refresh's
    /// picture and the picture was three refreshes behind the hand
    /// (`scrubbing-a-long-edit-never-trails-the-pointer-b`, pass 5).
    private func drawWordsAhead(of document: PhotonzDocument, contentScale: CGFloat, canvasSize: CGSize,
                                on scheduler: RenderScheduler) {
        let moments = document.momentsToDrawWordsAhead()
        let key = WordsDrawnAheadKey(moments: moments, contentScale: contentScale, canvasSize: canvasSize)
        guard key != wordsDrawnAheadFor else { return }
        wordsDrawnAheadFor = key
        guard !moments.isEmpty else { return }
        // Posed the way `submit` poses a moment, off the main thread.
        let filtered = displayFiltered(document)
        scheduler.drawWordsAhead(contentScale: contentScale, colorSpace: canvasColorSpace) {
            // Off the main thread, so deep groups ask for room (`RoomyStack`).
            RoomyStack.run(for: filtered) {
                moments.map { ms in
                    var posed = filtered.drawn(atTimeMS: ms)
                    if contentScale < 1 {
                        posed = posed.magnified(by: contentScale)
                        posed.canvasSize = canvasSize
                    }
                    return posed
                }
            }
        }
    }

    /// The tag a picture carries when every frame its moment shows was in
    /// hand as it was drawn (`playtestShownExactMomentMS`).
    static let drawnFromTheExactFrames = 1

    #if PHOTONZ_PLAYTEST
    /// Every frame of a recording a drawn document shows: the pictures of
    /// the clips on screen at its moment (a drawn document keeps the rest,
    /// switched off), inside groups and merged clips too.
    static func recordingFrameRefs(in document: PhotonzDocument) -> [ImageRef] {
        var ids: [ImageRef] = []
        func add(_ layers: [Layer]) {
            for layer in layers where layer.isVisible {
                if layer.movie != nil, case .image(let ref) = layer.content { ids.append(ref) }
                add(layer.children)
            }
        }
        add(document.layers)
        add(document.layersInsideMergedClips)
        return ids
    }

    /// Every picture a drawn document shows, the second picture of a
    /// transition and the windows a push draws through included.
    static func imageRefs(in document: PhotonzDocument) -> [ImageRef] {
        var ids: [ImageRef] = []
        func add(_ layers: [Layer]) {
            for layer in layers where layer.isVisible {
                if case .image(let ref) = layer.content { ids.append(ref) }
                add(layer.children)
            }
        }
        add(document.layers)
        return ids
    }
    #endif

    /// The colours the canvas is drawn in: the window's own, so a frame goes
    /// up as it is rather than being matched to the screen on the main thread
    /// on its way, which cost a recording about 8ms on every step of the
    /// playhead (`first-long-jump-when-zoomed-in-walk`). sRGB before there is
    /// a window.
    var canvasColorSpace: CGColorSpace? { hostWindow?.colorSpace?.cgColorSpace }
}

