import CoreGraphics
import Foundation
import PhotonzCore
import Testing

/// A locked Mac takes the NAME off every control, which is how a walk finds
/// one. It does not stop the app being drawn, driven or photographed: a walk
/// run under a lock on 2026-09-17 dragged shapes out, measured them and wrote
/// six real pictures of the window.
///
/// So the question "may this walk run with the screen locked" has an answer,
/// and it is per step: a walk built out of clicks, drags, keys, snapshots and
/// the app's own control registry runs perfectly, while one that needs a real
/// menu on screen, a live menu bar, or the Tutorials window's accessibility
/// names cannot.
///
/// This is the part of that which can be decided without an app, off the walk
/// alone, so a walk knows before it launches whether its answer would be worth
/// anything.
@Suite("Which walks can run with the screen locked")
struct PlaytestLockSafetyTests {

    @Test("A walk of clicks, drags and snapshots runs under a lock")
    func plainWalkRuns() {
        let steps: [PlaytestStep] = [
            .blank(canvas: CGSize(width: 800, height: 600), window: nil, card: nil, pixelScale: 1),
            .click(PlaytestPoint(CGPoint(x: 100, y: 100), space: .window), count: 1, modifiers: []),
            .drag(from: PlaytestPoint(CGPoint(x: 10, y: 10)), to: PlaytestPoint(CGPoint(x: 90, y: 90)),
                  steps: 8, modifiers: [], halfway: nil, hold: nil, readout: nil,
                  wobble: 0, cancel: false, showsBox: nil),
            .snapshot(name: "a-drawn", window: nil),
        ]
        #expect(PlaytestLockSafety.nameLookups(in: steps).isEmpty)
        #expect(PlaytestLockSafety.canRunLocked(steps))
        #expect(PlaytestLockSafety.refusal(for: steps) == nil)
    }

    /// `focus` used to be the biggest stop in the whole set, at 100 walks, and
    /// stopped being one on 2026-09-21: it asks the panel's own register what a
    /// box is called before it asks accessibility, and the register is an
    /// `NSView` the panel puts behind its own controls that a lock cannot
    /// empty. All 71 walks it was the only stop in were forced under a lock
    /// that day and every one of them ran.
    @Test("A walk that types into a field by name runs, because the panel names its own boxes")
    func focusCan() {
        let steps: [PlaytestStep] = [
            .snapshot(name: "a-start", window: nil),
            .focus(field: "Corner radius"),
            .type("12"),
        ]
        #expect(PlaytestLockSafety.nameLookups(in: steps).isEmpty)
        #expect(PlaytestLockSafety.canRunLocked(steps))
        #expect(PlaytestLockSafety.refusal(for: steps) == nil)
    }

    /// Opening a panel menu and picking a row off it was the biggest stop left
    /// in the set, at 80 walks, and stopped being one on 2026-09-22. Nothing
    /// about it needs the menu to be ON SCREEN: the rows are read out of the
    /// button's own `NSMenu` and the row is chosen with
    /// `performActionForItem(at:)`, both inside the app's own process, and
    /// since 2026-09-21 the menu's name comes from the panel's register rather
    /// than from accessibility. All 80 walks that use one were forced twice on
    /// a Mac locked since the 17th and 77 were green both times, the three
    /// exceptions being two tutorial cards and one walk since corrected.
    @Test("A walk that opens a panel menu and picks a row off it runs under a lock")
    func panelMenuCan() {
        let steps: [PlaytestStep] = [
            .snapshot(name: "a-start", window: nil),
            .panelMenu(menu: "Add Effect", in: nil, shot: nil, choose: "Shadow", clicking: nil),
            .snapshot(name: "b-shadow", window: nil),
        ]
        #expect(PlaytestLockSafety.nameLookups(in: steps).isEmpty)
        #expect(PlaytestLockSafety.canRunLocked(steps))
        #expect(PlaytestLockSafety.refusal(for: steps) == nil)
    }

    /// The one thing about a panel menu that really does need it on screen is
    /// its PICTURE, which is the same objection that stops `menuShot`: a menu
    /// draws outside this process, so the only picture of one there is comes
    /// from the screen recorder photographing its window.
    @Test("A panel menu asked for its picture still cannot: that needs the menu really on screen")
    func panelMenuPictureCannot() {
        let steps: [PlaytestStep] = [
            .snapshot(name: "a-start", window: nil),
            .panelMenu(menu: "Add Effect", in: nil, shot: "b-menu", choose: nil, clicking: nil),
        ]
        let blocked = PlaytestLockSafety.nameLookups(in: steps)
        #expect(blocked.count == 1)
        #expect(blocked.first?.step == 2)
        #expect(blocked.first?.name == "panelMenu")
        #expect(!PlaytestLockSafety.canRunLocked(steps))
    }

    /// A menu opened by clicking some other control is a different act from
    /// pressing the button in code, and nobody has watched one under a lock.
    @Test("A panel menu opened by clicking another control is unproven, so it is refused")
    func panelMenuByClickCannot() {
        let step = PlaytestStep.panelMenu(menu: "100%", in: nil, shot: nil, choose: "400%",
                                          clicking: "Zoom level")
        #expect(PlaytestLockSafety.lockTrouble(with: step) != nil)
    }

    /// A dropdown opened by a pointer click on its own face puts the menu on
    /// screen, the same as clicking another control to open it.
    @Test("A panel menu opened by clicking its face is refused under a lock")
    func panelMenuByFaceClickCannot() {
        let step = PlaytestStep.panelMenu(menu: "Style", in: nil, shot: nil, choose: nil,
                                          clicking: nil, at: [.centre])
        #expect(PlaytestLockSafety.lockTrouble(with: step) != nil)
    }

    @Test("The refusal names the first step that needs a name and what is still there to photograph")
    func refusalSaysWhatIsLost() {
        let steps: [PlaytestStep] = [
            .snapshot(name: "a-start", window: nil),
            .snapshot(name: "b-styled", window: nil),
            .menus(stage: "after", menu: nil),
            .snapshot(name: "c-shadow", window: nil),
        ]
        let said = PlaytestLockSafety.refusal(for: steps)
        #expect(said?.contains("step 3 (menus)") == true)
        // What a runner decides with: forcing it still gets the first two.
        #expect(said?.contains("2 of its 3 pictures") == true)
    }

    /// A guide is the app's own state, and so is the check each of its steps
    /// is held to. Where a guide has got to is `TutorialController.run`, read
    /// inside the app's own process; whether the step's control is really on
    /// screen is the app's own anchor registry, which answered correctly on
    /// the locked Mac of 2026-09-15 with the window occluded ("mark-it-up/
    /// pick-arrow ... occlusion HIDDEN; found after 0.5s on screen").
    ///
    /// What a lock used to take was the card's PICTURE, which is a separate
    /// problem with its own answer: a guide driven by a walk keeps its card up
    /// however buried the window is (`TutorialCardPresence`), and a walk will
    /// not photograph a window whose card is missing.
    @Test("A guide's own state survives a lock, and the Tutorials window's names do not")
    func guidesRunUnderALockAndTheTutorialsWindowDoesNot() {
        #expect(PlaytestLockSafety.lockTrouble(with: .startGuide("redline", window: nil)) == nil)
        #expect(PlaytestLockSafety.lockTrouble(with: .expectTutorialStep("put-it-back")) == nil)
        #expect(PlaytestLockSafety.lockTrouble(with: .waitFor(.tutorialStep("put-it-back"), timeout: 5)) == nil)
        #expect(PlaytestLockSafety.lockTrouble(with: .waitFor(.tutorialFinished("redline"), timeout: 5)) == nil)
        // ...but the list of tracks is read out of the Tutorials window
        // through accessibility, and a lock empties that.
        let tracks = PlaytestStep.expectTutorialTracks(with: ["Basics"], without: [])
        #expect(PlaytestLockSafety.lockTrouble(with: tracks) != nil)
        // ...while every other thing a walk waits for is read off the app itself.
        #expect(PlaytestLockSafety.lockTrouble(with: .waitFor(.sectionInView("Effects"), timeout: 5)) == nil)
        #expect(PlaytestLockSafety.lockTrouble(with: .waitFor(.dialog("Export", up: true), timeout: 5)) == nil)
    }

    @Test("Pressing and reading a control by name is fine: those names are the app's own")
    func registryNamesSurvive() {
        #expect(PlaytestLockSafety.lockTrouble(with: .press(control: "Add Layer", in: nil, count: 1, modifiers: [], across: nil)) == nil)
        #expect(PlaytestLockSafety.lockTrouble(with: .selectRow(row: "Background", modifiers: [])) == nil)
    }

    @Test("Every step kind has a verdict, so a new one cannot slip through unjudged")
    func everyStepKindIsJudged() {
        let judged = PlaytestLockSafety.stepsThatSurviveALock
            .union(PlaytestLockSafety.stepsALockStops)
        #expect(judged == Set(PlaytestStep.names))
        // and nothing is claimed both ways
        #expect(PlaytestLockSafety.stepsThatSurviveALock
            .isDisjoint(with: PlaytestLockSafety.stepsALockStops))
    }

    @Test("A picture taken under a lock carries the label that says so")
    func labelSaysWhatItCostsToPhotographUnderALock() {
        let label = PlaytestLockSafety.pictureLabel
        #expect(label.contains("locked"))
        // the one known cost, so nobody reads a dimmed colour as a bug
        #expect(label.lowercased().contains("colour") || label.lowercased().contains("color"))
        // and the cost that stopped being one, said out loud so a reader who
        // remembers the old label knows a missing card is now impossible
        #expect(label.contains("tutorial"))
        #expect(label.contains("2026-09-22"))
    }

    /// The walk folder, found from this file rather than from the working
    /// directory, which `swift test` does not promise anything about.
    private static var walkDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()          // Tests/PhotonzCoreTests
            .deletingLastPathComponent()          // Tests
            .deletingLastPathComponent()          // repo root
            .appendingPathComponent("Scripts/playtest")
    }

    /// A tutorial walk is a walk like any other now. Thirty-nine of them were
    /// refused under a lock until 2026-09-22 on the grounds that a card is not
    /// drawn while the login window is over the app. Half of that was never
    /// true — a guide's step machine and its anchor check are the app's own
    /// state — and the half that was is fixed rather than worked around: a
    /// guide a walk is driving keeps its card up however buried the window is
    /// (`TutorialCardPresence`), and a walk will not photograph a window whose
    /// card is missing.
    ///
    /// So the only tutorial walks still refused are the ones that read the
    /// Tutorials window through accessibility, or open a real menu, which are
    /// objections about something else entirely.
    @Test("A walk that drives a guide runs with the screen locked")
    func walksThatDriveGuidesRunUnderALock() throws {
        let files = try FileManager.default
            .contentsOfDirectory(at: Self.walkDirectory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        var drivesAGuide = 0
        for file in files {
            let script = try PlaytestScript.decode(try Data(contentsOf: file))
            guard script.steps.contains(where: { if case .startGuide = $0 { true } else { false } })
            else { continue }
            drivesAGuide += 1
            // The objections that are about something else entirely: a real
            // menu on screen, a live menu bar, the Tutorials window's own
            // accessibility names.
            // `setLensAmount` is the odd one: it is refused for want of a
            // witness rather than for anything about tutorials, and until
            // today no walk carrying one ever got past its `startGuide` to be
            // watched. The next run on a locked Mac can watch it.
            let aboutSomethingElse: Set<String> = ["menus", "menuShot", "rightClick",
                                                   "expectTutorialTracks", "panelMenu",
                                                   "setLensAmount"]
            let names: [String] = PlaytestLockSafety.nameLookups(in: script.steps).map(\.name)
            let stops: [String] = names.filter { !aboutSomethingElse.contains($0) }
            let refused = stops.joined(separator: ", ")
            let said: Comment = "\(file.lastPathComponent) drives a guide and is refused under a lock for \(refused)"
            #expect(stops.isEmpty, said)
        }
        // The walks themselves, so this cannot quietly pass on an empty folder.
        #expect(drivesAGuide >= 39)
    }

    /// Writing a file is not looking at the screen. `writePicture` renders the
    /// document offscreen and encodes it, exactly as `writeSVG` does, and it
    /// was refused only because nobody had watched it. Watched on 2026-09-17
    /// under a three-day lock: `png-export-size-walk` wrote both PNGs and
    /// weighed them, 21396 bytes with nothing behind the drawing and 22069
    /// with the canvas in. That un-refuses `png-export-background-walk` too,
    /// which is a walk about the very same box.
    /// Putting the playhead by a press on the ruler goes through the ruler's
    /// own press, never a name. Watched on 2026-11-30 under a lock:
    /// `music-peaks-at-the-drop-marker-walk`, forced, ran all 30 of its steps
    /// green, its clickRuler steps included.
    @Test("A press on the ruler needs no name, so a lock cannot stop it")
    func clickingTheRulerRunsUnderALock() {
        #expect(PlaytestLockSafety.stepsThatSurviveALock.contains("clickRuler"))
        #expect(!PlaytestLockSafety.stepsALockStops.contains("clickRuler"))
    }

    @Test("Writing a picture to disk needs no name, so a lock cannot stop it")
    func writingAPictureRunsUnderALock() {
        #expect(PlaytestLockSafety.stepsThatSurviveALock.contains("writePicture"))
        #expect(!PlaytestLockSafety.stepsALockStops.contains("writePicture"))
    }

    /// Writing a RECORDING to disk is the same kind of thing: it hands the
    /// exporter the open recording and then opens the file that landed to read
    /// its length and its pixel size. No name is asked for at any point.
    /// Watched on 2026-09-19 under a lock: `recording-export-sheet-walk` ran
    /// all 55 of its steps, three of them `writeRecording`, and each read back
    /// the right thing — 8.0s at 1280 × 800 byte for byte the recording, then
    /// 4.0s at 640 × 400 re-encoded, then a 40 frame GIF at 480 × 300.
    @Test("Writing a recording to disk needs no name, so a lock cannot stop it")
    func writingARecordingRunsUnderALock() {
        #expect(PlaytestLockSafety.stepsThatSurviveALock.contains("writeRecording"))
        #expect(!PlaytestLockSafety.stepsALockStops.contains("writeRecording"))
    }

    /// `expectRecording` asks the open recording what it is made of — how many
    /// pieces, which one is picked, how long the trim window is, whether the
    /// handles are open. Every one of those is read off the app's own state,
    /// and none of them is a name, so a lock has nothing to take away. It was
    /// refused only because nobody had watched it. Watched on 2026-09-17 under
    /// a lock: `undo-while-trimming-walk` ran all 35 of its steps, three of
    /// them `expectRecording`, and the readings were right each time ("3
    /// pieces, piece 2 picked, window 8.00s, trim open"). That un-refuses the
    /// five video walks whose only blocked step was this one.
    @Test("Asking what the recording is made of needs no name, so a lock cannot stop it")
    func readingTheRecordingRunsUnderALock() {
        #expect(PlaytestLockSafety.stepsThatSurviveALock.contains("expectRecording"))
        #expect(!PlaytestLockSafety.stepsALockStops.contains("expectRecording"))
        let steps: [PlaytestStep] = [
            .action(.openSampleRecording),
            .action(.videoBeginTrim),
            .expectRecording(pieces: 3, picked: 2, keeps: nil, seconds: nil,
                             starts: nil, caught: nil, playhead: nil),
            .snapshot(name: "a-trimming", window: nil),
        ]
        #expect(PlaytestLockSafety.nameLookups(in: steps).isEmpty)
        #expect(PlaytestLockSafety.canRunLocked(steps))
    }

    /// `expectToast` asks the app's own toast controller what the bottom-right
    /// corner is saying. That is a list of strings the app is holding, not a
    /// name looked up through accessibility, so a lock has nothing to take
    /// away. Watched on 2026-09-19 under a lock: `saving-a-recording-says-so-walk`,
    /// forced, ran the step and read back "Tutorial Sample.mp4 saved" — the
    /// real line, from the real save.
    @Test("Reading what the corner says needs no name, so a lock cannot stop it")
    func readingTheCornerRunsUnderALock() {
        #expect(PlaytestLockSafety.stepsThatSurviveALock.contains("expectToast"))
        #expect(!PlaytestLockSafety.stepsALockStops.contains("expectToast"))
        let steps: [PlaytestStep] = [
            .action(.openSampleRecording),
            .action(.videoSave),
            .expectToast(says: "saved", absent: nil),
        ]
        #expect(PlaytestLockSafety.nameLookups(in: steps).isEmpty)
        #expect(PlaytestLockSafety.canRunLocked(steps))
    }

    /// A `menus` step is still refused, and the reason it gave was wrong. It
    /// used to say it "opens a real menu", which it does not: it reads
    /// `NSApp.mainMenu` inside the app's own process and never pops anything
    /// up. That sent a runner on 2026-09-19 to read the harness source to find
    /// out what the real objection was, on a task whose whole job was reading
    /// one menu.
    ///
    /// The real objection is the frozen menu bar. A walk never brings the probe
    /// to the front, so the only thing that ever gives it a live menu is one of
    /// its own windows taking key. A locked Mac gives nothing key: forced on
    /// 2026-09-19, `save-is-live-after-a-trim-walk` opened the Capture History
    /// overlay as usual and the menu reading still came back "nothing in the
    /// probe has focus", which is the step admitting its own answer is worth
    /// nothing. So what is dimmed reads dimmed whatever the document says.
    @Test("A menus step is refused for the frozen menu bar, not for opening a menu")
    func menusIsRefusedForTheRightReason() {
        let why = PlaytestLockSafety.lockTrouble(with: .menus(stage: "file", menu: "File"))
        #expect(why != nil)
        #expect(why?.contains("opens a real menu") == false)
        // it names what actually goes wrong: nothing can take key, so every
        // window command reads dimmed
        #expect(why?.contains("key") == true)
        #expect(why?.contains("dimmed") == true)
        // ...while the three that really do put a menu on screen keep that reason
        for step in [PlaytestStep.menuShot(menu: "File", name: "a-file", ticked: [], unticked: []),
                     .rightClick(on: "Background", at: nil, shot: nil, choose: nil,
                                 ticked: [], unticked: [])] {
            #expect(PlaytestLockSafety.lockTrouble(with: step)?.contains("opens a real menu") == true)
        }
    }

    /// Twenty-four step kinds were refused for one reason only: nobody had
    /// watched them run with the screen locked, and the default is to refuse
    /// rather than to trust. On 2026-09-20, on a Mac locked since the 17th,
    /// twenty-two walks were forced and every one of them finished `ok`, each
    /// step reading back a real number off the real window. That un-refuses 43
    /// walks the sweep had been counting as unknown, which is 43 walks a
    /// locked sweep now actually runs.
    ///
    /// What was watched, and what it read back:
    ///
    /// - `dropComponent`, `dragComponent` — `corner-names-walk`: "at (245,
    ///   265) document: would place a copy, box (180, 220) (130, 90), joining
    ///   Frame". Both go through the app's own pasteboard and the canvas's own
    ///   drop, never a name.
    /// - `dragFile` — `panel-mark-walk`: "Package.swift held over (1148, 129)
    ///   window: refused: the pointer shows the no-entry sign".
    /// - `expectBox` — `frame-second-screen-walk`: "\"Frame\" at (80, 38),
    ///   size 1440.0x1024.0, on the canvas (1600.0 by 1100.0)". It measures the
    ///   document, not a control.
    /// - `expectHint` — `pen-hands-back-walk`: the path chip's own sentence.
    /// - `expectBuilds` — `color-row-leaves-alone-walk`: "\"colorRow\" built 0
    ///   times, at most 0 allowed". A counter the app keeps.
    /// - `expectRegion` — `drag-readout-walk`: "the marquee reads 180,470
    ///   203x131".
    /// - `toolFlyout` — `tool-flyout-picks-tool-walk`: "Measure lists Distance
    ///   (ticked), Size, Gap, Alignment". The flyout is the app's own panel,
    ///   not an NSMenu, so the objection that stops `panelMenu` does not arise.
    /// - `expectClickReaches` — `a-notice-lets-a-click-through-walk`: "a click
    ///   at (420, 774) view reaches the picture".
    /// - `expectFeet` — `caliper-foot-keeps-its-grip-walk`: "feet (600, 500) to
    ///   (800, 500), reading 100 px".
    /// - `expectCaption` — `caption-caret-outline-walk`: "caret a full 23.8
    ///   point line tall, no outline".
    /// - `expectReadout` — `drag-readout-walk`: "no reading on the canvas,
    ///   which is right with nothing in hand".
    /// - `exportQuality` — `export-quality-walk`: "jpeg is remembered at 30%".
    /// - `expectLanding` — `landing-mark-walk`: "a press would land on (128,
    ///   96), 0.0pt from the (128, 96) claimed".
    /// - `expectListStill` — `layer-pick-at-scale-walk`: "the list followed the
    ///   pick: rows [7] at 0pt, list 200pt: scrolled to 118pt".
    /// - `panelEdge` — `panel-edge-narrow-walk`: eight icon centres, all on one
    ///   line.
    /// - `panelStart` — `panel-start-margin-walk`: ten headings and rows, every
    ///   one on the panel's 14.0pt margin. That walk still fails later on a
    ///   `panelMenu`, which is the lock and not the step.
    /// - `dragHandle` — `panel-grip-walk`: "Layers offers no grab bar, as
    ///   expected: 80pt tall, content 80pt, floor 120pt, ceiling 600pt".
    /// - `dragOver` — `panel-mark-walk`: "\"Fill\" carrying com.photonz.paint".
    /// - `dragRow` — `row-put-down-walk`: "\"Rectangle 2\" let go below
    ///   \"Rectangle\": the list would take it, drop landed".
    /// - `dragSection` — `panel-section-drag`: "\"Layers\" carried down past
    ///   \"Measure Tool\"".
    /// - `expectChrome` — `path-chrome-follows-walk`: "the points stayed on the
    ///   shape: worst 0.0pt over the last drag".
    /// - `expectSVG` — `svg-export-redline-walk`: "every layer would go out as
    ///   shapes; the file carries \"mix-blend-mode:multiply\"".
    /// - `expectOneUnit` — `one-unit-word-walk`: "every length in the panel
    ///   says px, across 5 readouts".
    ///
    /// Every one of them reads the app's own state inside the app's own
    /// process, or drives the app through its own pasteboard and its own views.
    /// None asks accessibility for a name, and none puts an NSMenu on screen,
    /// which are the only two things a lock takes away.
    @Test("The twenty-four kinds watched under a lock on 2026-09-20 are no longer refused")
    func theKindsWatchedOn20SeptemberSurviveALock() {
        let watched = ["dropComponent", "dragComponent", "dragFile", "expectBox", "expectHint",
                       "expectBuilds", "expectRegion", "toolFlyout", "expectClickReaches",
                       "expectFeet", "expectCaption", "expectReadout", "exportQuality",
                       "expectLanding", "expectListStill", "panelEdge", "panelStart",
                       "dragHandle", "dragOver", "dragRow", "dragSection", "expectChrome",
                       "expectSVG", "expectOneUnit"]
        for name in watched {
            #expect(PlaytestLockSafety.stepsThatSurviveALock.contains(name),
                    "\(name) was watched running under a lock on 2026-09-20")
            #expect(!PlaytestLockSafety.stepsALockStops.contains(name))
        }
    }

    /// Three kinds are still unproven, and they stay refused. Not because anyone
    /// thinks they break, but because every walk that carries one reaches a
    /// `panelMenu` or a `startGuide` FIRST, so a forced run stops before the
    /// step in question and there is nothing to watch. They need a Mac somebody
    /// is logged in to, or a walk that reaches them earlier. There were six
    /// until 2026-09-21, when `focus` stopped being a stop and two walks ran
    /// far enough to watch `expectOneNumberPerName` and `dragTiming` work, and
    /// four until 2026-10-01, when `arrow-bend-walk` reached `expectCue` first.
    @Test("The kinds a locked Mac cannot even reach are still refused, not assumed")
    func theKindsNobodyCouldReachAreStillRefused() {
        for name in ["expectSectionFits", "pickUpTile", "setLensAmount"] {
            #expect(PlaytestLockSafety.stepsALockStops.contains(name),
                    "\(name) has never been watched under a lock")
            #expect(PlaytestLockSafety.lockStops[name]?.contains("never been watched") == true)
        }
    }
}
