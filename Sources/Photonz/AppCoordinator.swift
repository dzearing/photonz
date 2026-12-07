import AppKit
import Observation
import PhotonzCore
import PhotonzMedia
import SwiftUI

/// The resident menu-bar agent's root (CleanShot-style). Owns everything that
/// must outlive any single editor window: the capture pipeline + global
/// hotkeys, the persisted capture history, and the window-spawning intents.
/// It survives with **zero windows open** — only the menu's Quit terminates the
/// app; closing the last editor window does not.
///
/// Per-document editor state lives in `EditorState`, one instance per editor
/// window. This split (app-level coordinator vs per-window editor) is phase
/// 11.1, the prerequisite for the multi-window editor and the global overlays.
///
/// SwiftUI owns window lifecycle via `WindowGroup(for: EditorWindowID.self)`.
/// Because the agent's menu can run with no window open, the coordinator can't
/// reach `@Environment(\.openWindow)` itself — the menu-bar scene injects a
/// closure here (`openWindowAction`) that the coordinator calls to spawn or
/// focus a window for a given id.
@MainActor
@Observable
final class AppCoordinator {
    /// Capture + global hotkeys + the persisted history store. Was owned by the
    /// single app-wide `AppState`; now app-level so capture works without an
    /// editor window.
    let capture = CaptureCenter()

    /// SwiftUI's `openWindow(value:)`, captured from the menu-bar scene so the
    /// agent can open/focus editor windows even with none currently on screen.
    @ObservationIgnored var openWindowAction: ((EditorWindowID) -> Void)? {
        didSet { openRecordingsHeldForTheOpener() }
    }

    /// Recordings asked for before `openWindowAction` arrived. A recording
    /// double-clicked in Finder while the app is quit reaches `openRecording`
    /// a beat before the menu-bar scene's `.task` has handed the opener over
    /// (about 0.1s on 2026-11-21), and used to fall through to "reveal it in
    /// Finder", so the app started and the recording never showed. They wait
    /// here and open the moment the opener is set.
    @ObservationIgnored private var recordingsWaitingForTheOpener: [URL] = []

    private func openRecordingsHeldForTheOpener() {
        guard openWindowAction != nil else { return }
        if !filesWaitingForTheOpener.isEmpty {
            let held = filesWaitingForTheOpener
            filesWaitingForTheOpener = []
            openFromOutside(held)
        }
        guard !recordingsWaitingForTheOpener.isEmpty else { return }
        let held = recordingsWaitingForTheOpener
        recordingsWaitingForTheOpener = []
        for url in held { openRecording(url) }
    }

    /// The global slide-down history overlay (phase 11.4). Observed by the menu
    /// for its show/hide label.
    private(set) var isHistoryShown = false
    @ObservationIgnored private let historyOverlay = HistoryOverlayController()

    /// The just-captured file, highlighted in the history overlay so the latest
    /// capture/recording stands out when the overlay pops after a capture. Nil
    /// when the overlay was opened manually (⇧⌘H) or after it's dismissed.
    private(set) var highlightedCaptureURL: URL?

    /// Bottom-right post-capture toasts. A capture no longer pops the whole
    /// history overlay — it stacks a small "Copied to clipboard" toast instead.
    @ObservationIgnored private let toasts = ToastController()

    #if PHOTONZ_PLAYTEST
    /// What the bottom-right corner is saying right now, for `expectToast`.
    var playtestToastLines: [String] { toasts.playtestLines }
    /// Where the corner's toasts sit, for `expectToast`'s note.
    var playtestToastGeometry: String? { toasts.playtestGeometry }
    var playtestNotesSaid: [String] { toasts.playtestNotesSaid }
    /// The panel of the newest toast, so a `snapshot` of "Toast" photographs
    /// the thing that just got said.
    var newestToastPanel: NSWindow? { toasts.newestPanel }
    /// How many toast panels are on screen, counted off the windows.
    var playtestVisibleToastCount: Int { toasts.visiblePanelCount }
    #endif

    /// Says in the same corner that a recording is saving, and that it saved.
    /// Built lazily because it needs `self` (the screen the toast belongs on,
    /// and how to reopen the recording from it).
    @ObservationIgnored private var recordingSavesStorage: RecordingSaveAnnouncer?
    var recordingSaves: RecordingSaveAnnouncer {
        if let recordingSavesStorage { return recordingSavesStorage }
        let announcer = RecordingSaveAnnouncer(
            toasts: toasts, store: capture.store,
            screen: { [weak self] in self?.activeScreen() ?? NSScreen.screens[0] },
            open: { [weak self] url in self?.openRecording(url) })
        recordingSavesStorage = announcer
        return announcer
    }

    /// First-run permissions walkthrough. Created at launch so it can record
    /// whether Screen Recording was granted when the process started (a grant
    /// mid-session needs a relaunch to take effect).
    @ObservationIgnored private let welcome = WelcomeController()

    /// The Experiments window (release picker + feature flags). App-level so it
    /// opens with no editor window on screen.
    @ObservationIgnored private let experimentsWindow = ExperimentsWindowController()

    /// The Tutorials window: every track, its guides, and what you have
    /// finished. App-level for the same reason Experiments is.
    @ObservationIgnored private let tutorialsWindow = TutorialHubWindowController()

    /// The Settings window: today, the one place that lists the questions you
    /// have silenced and turns any of them back on. App-level for the same
    /// reason Experiments is, and more so: the moment somebody goes looking for
    /// a setting there may be no window open at all.
    @ObservationIgnored private let settingsWindow = SettingsWindowController()

    /// One entry in the global focus history (`focusMRU`).
    private enum FocusToken {
        /// A non-Photonz app that came forward. Held strongly — the notification's
        /// `NSRunningApplication` isn't retained anywhere we control, so a weak
        /// ref would zero out before we could use it. Apps report `isTerminated`.
        case app(NSRunningApplication)
        /// A Photonz editor window that became main, keyed by window number.
        case editorWindow(Int)
    }

    /// Most-recently-focused first: a merged history of non-Photonz app
    /// activations and Photonz editor-window focuses. When an editor window
    /// closes we consult the most-recent *remaining* entry to decide who gets
    /// focus, so closing behaves like an ordinary window — it returns to the last
    /// thing you were in, whether that's another Photonz window or another app.
    /// (AppKit already promotes the next Photonz window on its own, so we only
    /// step in when the front of the history is a different app.)
    @ObservationIgnored private var focusMRU: [FocusToken] = []

    /// Runs once at launch (from the `AppDelegate`). Becomes a menu-bar agent
    /// (`.accessory`: no Dock icon, stays alive windowless) and starts capture.
    /// Started by the login item, it opens nothing but the menu bar icon: the
    /// setup window waits for a launch a person made.
    func start(launchedAtLogin: Bool = false) {
        // Agent lifecycle: no Dock icon, the app keeps running with no windows.
        // The bundled app also sets LSUIElement, but this makes plain
        // `swift build` dev runs behave the same.
        NSApp.setActivationPolicy(.accessory)
        // The app menu's title comes from the bundle, which can't know which
        // release is running. Rename it (and keep renaming it: SwiftUI rebuilds
        // the menu bar as scenes come and go).
        applyAppMenuTitle()
        // View after the document menus, where Photoshop and Final Cut have it.
        MenuBarArranger.start()
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AppCoordinator.applyAppMenuTitle() }
        }
        // History presentation: capture signals; the overlay is ours to drive.
        capture.onToggleHistory = { [weak self] in self?.toggleHistory() }
        capture.onRequestHistory = { [weak self] in self?.showHistory() }
        capture.onEditLastCapture = { [weak self] in self?.editLastCapture() }
        capture.onClearToasts = { [weak self] in self?.toasts.clearAll() }
        // A screenshot is on the clipboard before its file is written, so a
        // paste straight after the capture gets it (`ClipboardHandOff`).
        capture.store.copiesNewScreenshots = true
        capture.onCaptureComplete = { [weak self] entry in
            // Auto-copy so the user can paste immediately (image data for
            // screenshots, the file for recordings).
            self?.capture.store.copyToPasteboard(entry)
            self?.showCaptureToast(entry)
        }
        // The other displays of a full screen capture: in history, and in the
        // corner saying so, with the clipboard left to the one under the pointer.
        capture.onCaptureKept = { [weak self] entry in
            self?.showCaptureToast(entry, message: "Saved to History")
        }
        capture.store.onCopyMissed = { [weak self] url in self?.sayCopyMissed(url) }
        historyOverlay.onDismiss = { [weak self] in
            self?.isHistoryShown = false
            self?.highlightedCaptureURL = nil
            // A label never outlives the button it names.
            HintTooltipController.shared.dismiss()
            // Esc and click-away take the overlay down without going through
            // hideHistory(), so the menu has to be told here too.
            MainMenuState.markHistory(isShown: false)
        }
        // Record every non-Photonz app that comes forward, most-recent-first.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                guard let self, let app,
                      app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
                self.recordFocus(.app(app))
            }
        }
        // Record every Photonz editor window that becomes main, most-recent-first.
        NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeMainNotification, object: nil, queue: .main) { [weak self] note in
            let win = note.object as? NSWindow
            MainActor.assumeIsolated {
                guard let self, let win, Self.isEditorWindow(win) else { return }
                self.recordFocus(.editorWindow(win.windowNumber))
            }
        }
        // On editor-window close: hand focus to the most-recently-used thing that
        // remains (another Photonz window or another app), so closing behaves
        // like an ordinary window. Then re-evaluate the Dock-icon policy once the
        // window has left the list. willClose fires before it leaves, so the
        // policy step is deferred a tick; the focus step must NOT be — a deferred
        // yield lands a frame after AppKit promotes a sibling, flashing it forward.
        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] note in
            let win = note.object as? NSWindow
            MainActor.assumeIsolated {
                guard let self else { return }
                if let win, Self.isEditorWindow(win) { self.editorWindowWillClose(win) }
                DispatchQueue.main.async { MainActor.assumeIsolated { self.syncActivationPolicy() } }
            }
        }
        capture.start()
        // First-run walkthrough: guide the user through the one-time macOS
        // permissions before their first capture fails scarily. No-op once
        // completed (window closed with Screen Recording granted), except for
        // the one launch where setup is done and nobody has been offered the
        // tour yet.
        welcome.startTour = { [weak self] in self?.startFirstRunTour() }
        if !launchedAtLogin { welcome.presentIfNeeded(capture: capture) }
        // After the setup window has had its moment to open (`presentIfNeeded`).
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3))
            self?.sayShortcutTroubleOnce()
        }
        // Background update discovery (badge on the menu-bar icon).
        startUpdateChecks()
    }

    /// Menu "Welcome & Permissions…" and the history overlay's permission hint:
    /// reopen the setup walkthrough on demand.
    func showWelcome() {
        welcome.present(capture: capture)
    }

    /// Menu "Experiments…": the release picker and per-release feature flags.
    func showExperiments() {
        experimentsWindow.present()
    }

    /// Menu "Settings…" (and ⌘,): the questions you have told the app to stop
    /// asking, and the way back from each of them. Next only for now
    /// (`next-settings-window`), so the rows that call this are behind the same
    /// flag and Current has no Settings anywhere.
    func showSettings() {
        settingsWindow.present(store: EditorState.silencedQuestions, shortcuts: capture.shortcutRows)
    }

    /// Settings opened at one section, in view at the top: Ask's way to its
    /// models lands on them, not on whatever heads the page.
    func showSettings(section: SettingsSection) {
        settingsWindow.present(store: EditorState.silencedQuestions, shortcuts: capture.shortcutRows, at: section)
    }

    /// "Take the Tour" on the first run offer. The tour brings a sample
    /// picture, so `TutorialLauncher` opens a window of its own for it: the
    /// guide never starts on an empty canvas with nothing to point at, and it
    /// never touches anything the person already had open.
    private func startFirstRunTour() {
        guard let tour = TutorialLauncher.tour else { return }
        TutorialLauncher.start(tour, coordinator: self, editor: nil)
    }

    #if PHOTONZ_PLAYTEST
    /// Exactly what launch does about the setup window, so a walk can walk a
    /// first run without relaunching the app. Probe only.
    func runWelcomeLaunchHook() {
        welcome.presentIfNeeded(capture: capture)
    }

    /// Exactly what the menu-bar menu's "Welcome & Permissions..." does.
    func runWelcomeMenuEntry() {
        showWelcome()
    }
    #endif

    /// Menu Help ▸ Tutorials ▸ All Tutorials…: the hub for every guide.
    func showTutorials() {
        tutorialsWindow.present(coordinator: self)
    }

    /// Names the app menu after the running release ("Photonz Next"), since the
    /// bundle's own name is fixed at build time. Cheap and idempotent, so it can
    /// run on every activation.
    static func applyAppMenuTitle() {
        guard let appMenuItem = NSApp.mainMenu?.items.first else { return }
        let name = AppInfo.name
        if appMenuItem.title != name { appMenuItem.title = name }
        if appMenuItem.submenu?.title != name { appMenuItem.submenu?.title = name }
    }

    private func applyAppMenuTitle() { Self.applyAppMenuTitle() }

    // MARK: - Post-capture feedback

    /// After a capture/recording lands, stack a bottom-right toast (thumbnail +
    /// "Copied to clipboard") instead of popping the whole history overlay. The
    /// toast auto-fades; hovering it pins it and reveals Edit / Dismiss. History
    /// is still a deliberate ⇧⌘H away. If a capture is highlighted in an open
    /// overlay, keep that behavior in sync.
    func showCaptureToast(_ entry: CaptureEntry, message: String = "Copied to clipboard!") {
        if historyOverlay.isShown { highlightedCaptureURL = entry.url }
        let isVideo = entry.kind == .video
        // A recording macOS is still closing is copied when it lands, and its
        // toast says so until then rather than claiming the copy early.
        let stillClosing = isVideo && Experiments.shared.recordingReadyAtStop
            && capture.store.isSaving(entry.url)
        toasts.present(
            entry: entry, store: capture.store,
            message: message, on: activeScreen(),
            whileSaving: stillClosing ? "Copying…" : nil,
            editAction: captureToastEditAction,
            onEdit: { [weak self] in
                guard let self else { return }
                if isVideo { self.openRecording(entry.url) } else { self.editCapture(entry.url) }
            },
            // Recordings get a Copy menu (video / GIF); screenshots are already an
            // image on the clipboard, so they don't.
            onCopyVideo: isVideo ? { [weak self] in self?.copyRecording(entry, as: .mp4) } : nil,
            onCopyGIF: isVideo ? { [weak self] in self?.copyRecording(entry, as: .gif) } : nil)
    }

    /// A copy that never reached the clipboard: the corner stops saying it did
    /// and offers it again.
    func sayCopyMissed(_ url: URL) {
        toasts.dismissToast(forCapture: url)
        toasts.presentNote(title: ClipboardProof.noticeTitle, detail: ClipboardProof.noticeDetail,
                           symbol: "exclamationmark.triangle", on: activeScreen(),
                           action: (ClipboardProof.noticeAction, { [weak self] in
                               self?.capture.store.copyAgain(url)
                           }))
    }

    static let shortcutProblemsToldKey = "capture.shortcutProblemsTold"

    /// Says what is wrong with the capture shortcuts, once for each thing that
    /// is: a key macOS keeps saves its picture to the Desktop and never touches
    /// the clipboard, which looks exactly like Photonz failing to copy. A Mac
    /// with the setup window up is hearing it there, so that launch says nothing.
    func sayShortcutTroubleOnce() {
        let key = Self.shortcutProblemsToldKey
        #if PHOTONZ_PLAYTEST
        guard capture.playtestShortcutRows != nil else { return }
        #endif
        guard !welcome.isOpen else { return }
        let rows = capture.shortcutRows()
        let told = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        let notice = CaptureShortcutReport.notice(for: rows, alreadyTold: told)
        // What is fixed is forgotten, so a problem that comes back is news.
        UserDefaults.standard.set(CaptureShortcutReport.problems(in: rows).sorted(), forKey: key)
        guard let notice else { return }
        toasts.presentNote(title: notice.title, detail: notice.detail, symbol: "keyboard",
                           on: activeScreen(), action: (notice.action, { WelcomeController.openKeyboardSettings() }))
    }

    /// An edited recording saved into history: the same corner card a
    /// capture gets, saying Saving while its video is written and Copied once
    /// it is on the clipboard, so record, edit, save and paste is the whole
    /// of it (`HistoryVideoSave`).
    func showSavedVideoToast(_ url: URL) {
        guard let entry = capture.store.entries.first(where: { $0.url == url }) else { return }
        capture.store.whenLanded(url) { [weak self] landed in
            guard let self, let landed, !capture.store.failedVideoWrites.contains(url) else { return }
            capture.store.copyToPasteboard(landed)
        }
        if historyOverlay.isShown { highlightedCaptureURL = url }
        toasts.present(
            entry: entry, store: capture.store,
            message: "Copied to clipboard!", on: activeScreen(),
            whileSaving: "Saving…",
            editAction: captureToastEditAction,
            onEdit: { [weak self] in self?.openRecording(url) },
            onCopyVideo: { [weak self] in self?.copyRecording(entry, as: .mp4) },
            onCopyGIF: { [weak self] in self?.copyRecording(entry, as: .gif) })
    }

    // MARK: - Recordings (phase 12.4 / 12.5)

    /// Open a recording in the in-app video editor (phase 13.3): open/focus a
    /// `.video` window for it and bring the app forward. Opening a recording for
    /// playback is NOT TCC-gated (only capturing one is). Asked before the
    /// window action is wired up (a recording that launched the app), it waits
    /// for it and opens then (`recordingsWaitingForTheOpener`).
    ///
    /// With `next-opening-a-recording` on, the FILE is looked at before any
    /// window opens (`RecordingDoor`). A recording that has gone, or that has
    /// nothing playable in it, says so by name in the corner and opens nothing;
    /// one that is still landing on disk says it is still being saved and then
    /// opens itself when it finishes. Without the check, all three of those
    /// opened a window that never became anything.
    func openRecording(_ url: URL) {
        // The frame it ended on is in hand (stopped a moment ago, its file
        // still closing or just landed): the window opens now on that frame
        // and takes the file as soon as it is there, with nothing to read
        // first (`EditorState+ClosingRecording`).
        if Experiments.shared.recordingReadyAtStop, openWindowAction != nil,
           let held = capture.store.heldRecordingURL(matching: url) {
            openWindow(.video(standardizing: held))
            return
        }
        // Stopped a moment ago and macOS is still closing the file: open it
        // the moment it lands rather than finding nothing there.
        if capture.store.isSaving(url) {
            // ...unless the frame it ended on is in hand: then the window
            // opens now on that frame and takes the file when it lands
            // (`EditorState+ClosingRecording`).
            if Experiments.shared.recordingReadyAtStop, openWindowAction != nil,
               capture.store.closingRecordingURL(matching: url) != nil {
                openWindow(.video(standardizing: url))
                return
            }
            capture.store.whenLanded(url) { [weak self] landed in
                if let landed { self?.openRecording(landed.url) }
            }
            return
        }
        guard openWindowAction != nil else {
            // Not wired up yet: the app is still starting. Hold it rather than
            // showing it in Finder, and open it when the opener lands.
            if !recordingsWaitingForTheOpener.contains(url) { recordingsWaitingForTheOpener.append(url) }
            return
        }
        // A window already holding this recording is the answer whatever the
        // file on disk says now: what is in that window is somebody's work, and
        // refusing to focus it because the file was moved underneath would lose
        // it. Re-opening the same id focuses it (`EditorWindowID`).
        guard Experiments.shared.openingARecording, !hasOpenRecordingWindow(url) else {
            openWindow(.video(standardizing: url))
            return
        }
        Task { await openRecordingOnceItIsThere(url) }
    }

    /// The checked way in. Loops only while the file is still growing, so a
    /// recording that plays opens after one look.
    private func openRecordingOnceItIsThere(_ url: URL) async {
        let name = url.lastPathComponent
        // A capture shortcut pressed while this waits has cleared the corner,
        // and these notes belong to before it.
        let ticket = toasts.ticket
        let giveUpAt = Date().addingTimeInterval(RecordingDoor.patienceSeconds)
        var saidItWasLanding = false
        while true {
            let facts = await RecordingFileReader.facts(for: url)
            switch RecordingDoor.state(of: facts) {
            case .ready:
                openWindow(.video(standardizing: url))
                return
            case .gone:
                // Nothing to come back to, so there is no moment to keep either.
                RecordingPlaceStore.shared.forget(url: url)
                sayAboutRecording(.gone, name: name, symbol: "questionmark.folder", ticket: ticket)
                return
            case .unplayable:
                sayAboutRecording(.unplayable, name: name, symbol: "exclamationmark.triangle",
                                  ticket: ticket)
                return
            case .stillWriting:
                if !saidItWasLanding {
                    saidItWasLanding = true
                    sayAboutRecording(.stillWriting, name: name, symbol: "arrow.down.circle",
                                      ticket: ticket)
                }
                guard Date() < giveUpAt else {
                    guard toasts.stillWanted(ticket) else { return }
                    let said = RecordingDoor.gaveUpMessage(
                        name: name, resultsOnly: Experiments.shared.noticesSayWhatHappenedEnabled)
                    toasts.presentNote(title: said.title, detail: said.detail,
                                       symbol: "exclamationmark.triangle", on: activeScreen())
                    return
                }
                try? await Task.sleep(for: .seconds(0.5))
            }
        }
    }

    /// A window opened for a recording that turned out not to be readable after
    /// all: the file went, or stopped being playable, between the door's check
    /// and the window's own load. Say what happened where every other refusal
    /// is said, and forget where you were in it.
    func reportRecordingWouldNotOpen(_ url: URL) {
        let name = url.lastPathComponent
        let gone = !FileManager.default.fileExists(atPath: url.path)
        if gone { RecordingPlaceStore.shared.forget(url: url) }
        sayAboutRecording(gone ? .gone : .unplayable, name: name,
                          symbol: gone ? "questionmark.folder" : "exclamationmark.triangle")
    }

    private func sayAboutRecording(_ state: RecordingOpenState, name: String, symbol: String,
                                   ticket: ToastHush.Ticket? = nil) {
        if let ticket, !toasts.stillWanted(ticket) { return }
        guard let said = RecordingDoor.message(for: state, name: name) else { return }
        toasts.presentNote(title: said.title, detail: said.detail,
                           symbol: symbol, on: activeScreen())
    }

    // MARK: - Which recordings already have a window

    private final class RecordingWindowMark {
        weak var state: AnyObject?
        init(_ state: AnyObject?) { self.state = state }
    }

    /// Every recording with a window standing for it right now, kept weakly:
    /// closing the window releases the editor state SwiftUI owns, and the mark
    /// goes empty with it.
    @ObservationIgnored private var recordingWindows: [URL: RecordingWindowMark] = [:]

    /// Called by an editor window root once it holds a recording.
    func noteRecordingWindow(_ state: AnyObject, for url: URL) {
        recordingWindows[url.standardizedFileURL] = RecordingWindowMark(state)
        recordingWindows = recordingWindows.filter { $0.value.state != nil }
    }

    func hasOpenRecordingWindow(_ url: URL) -> Bool {
        recordingWindows[url.standardizedFileURL]?.state != nil
    }

    /// Show a capture in the Finder. History is a live listing of a real folder,
    /// so "where is this file" is a question it should be able to answer.
    func revealInFinder(_ url: URL) {
        capture.store.whenLanded(url) { landed in
            NSWorkspace.shared.activateFileViewerSelecting([landed?.url ?? url])
        }
    }

    // MARK: - Copy recording to clipboard (video / GIF)

    /// History overlay: copy a recording to the clipboard as an MP4 file or an
    /// animated GIF. The stored file is the truth (phase 19) — a saved trim is
    /// already in it — so nothing is re-applied on the way out.
    func copyRecording(_ entry: CaptureEntry, as format: RecordingFormat) {
        capture.store.whenLanded(entry.url) { [weak self] landed in
            guard let landed else { return }
            self?.copyRecording(sourceURL: landed.url, as: format, trim: nil, crop: nil)
        }
    }

    /// Video editor: copies what the window is showing, including edits the user
    /// hasn't saved yet — so it reads from the edit source (the preserved
    /// original once one exists) and applies them.
    func copyRecording(_ state: VideoEditorState, as format: RecordingFormat) {
        guard let url = state.editSourceURL else { return }
        // Raised on the ASK rather than on the toast: a GIF re-encode takes a
        // second, and a guide's card should move on when the person did the
        // thing, not when the encoder finished.
        TutorialController.shared.note(.recordingCopied, from: state)
        let edits = state.exportEdits
        copyRecording(sourceURL: url, as: format, trim: edits.trim, crop: edits.crop,
                      cuts: edits.cuts)
    }

    /// MP4 with no edits copies the source file directly; everything else
    /// re-encodes into a clipboard scratch file first, then copies that. Ends
    /// with a toast — re-encodes take a moment and the app may have no window
    /// up, so the user needs to see when the clipboard is actually ready.
    private func copyRecording(sourceURL: URL, as format: RecordingFormat,
                               trim: VideoTrim?, crop: VideoCrop?,
                               cuts: VideoCutList? = nil) {
        if format == .mp4, trim == nil, crop == nil, cuts == nil {
            ClipboardWriter.writeFile(sourceURL)
            presentCopyToast(for: sourceURL, message: "Video copied to clipboard!")
            return
        }
        guard !isExportingRecording else { return }
        isExportingRecording = true
        // The encode takes a moment; a capture shortcut pressed meanwhile
        // clears the corner and the capture then takes the clipboard, so the
        // "copied" toast for this would be both noise and out of date.
        let ticket = toasts.ticket
        // A GIF re-encode takes ~a second; show a live progress toast in the
        // bottom-right stack so the wait isn't a mystery. (MP4 copies are quick
        // and stay silent until the "copied" toast.)
        let progress: ToastProgress? = format == .gif
            ? toasts.presentProgress(title: "Preparing GIF…", on: activeScreen()) : nil
        Task {
            do {
                let destination = Self.clipboardScratchURL(for: sourceURL, format: format)
                if format == .mp4 {
                    let seconds = await VideoExporter.duration(of: sourceURL)
                    let pieces = cuts ?? trim.map { VideoCutList(trim: $0) }
                        ?? VideoCutList(duration: seconds)
                    try await VideoExporter.exportMP4(from: sourceURL, to: destination,
                                                      cuts: pieces, crop: crop)
                    ClipboardWriter.writeFile(destination)
                    if toasts.stillWanted(ticket) {
                        presentCopyToast(for: sourceURL, message: "Video copied to clipboard!")
                    }
                } else {
                    // Preserve the recording's smoothness: match the source fps
                    // (capped at the format's ceiling) instead of the exporter's
                    // fixed 15fps default, which made pasted GIFs look choppy.
                    // Keep full (physical) resolution up to the exporter's cap so
                    // the GIF stays crisp on Retina — Chromium apps (Teams) render
                    // it larger, but a downscale to logical size looks blurry.
                    let sourceFPS = await VideoExporter.frameRate(of: sourceURL)
                    let targetFPS = AnimatedExportPlanner.clipboardFPS(sourceFPS: sourceFPS, format: format)
                    // Reserve the last sliver for the encode/finalize step so the
                    // bar doesn't sit at 100% while ImageIO writes the file.
                    try await VideoExporter.exportAnimated(
                        from: sourceURL, to: destination, format: format,
                        trim: trim, crop: crop, cuts: cuts, targetFPS: targetFPS,
                        onProgress: { done, total in
                            Task { @MainActor in
                                progress?.update(fraction: 0.95 * Double(done) / Double(max(1, total)))
                            }
                        })
                    progress?.update(fraction: 1)
                    // Inline GIF bytes ride along for targets that paste content
                    // instead of attaching files.
                    let data = format == .gif ? try? Data(contentsOf: destination) : nil
                    ClipboardWriter.writeFile(destination, data: data, dataType: format == .gif ? .gif : nil)
                    if let progress { toasts.dismissProgress(progress) }
                    if toasts.stillWanted(ticket) {
                        presentCopyToast(for: sourceURL, message: "GIF copied to clipboard!")
                    }
                }
            } catch {
                if let progress { toasts.dismissProgress(progress) }
                reportExportFailure(error)
            }
            isExportingRecording = false
        }
    }

    /// Where clipboard re-encodes land: a temp folder, file named after the
    /// recording so pastes carry a meaningful filename. Overwritten per copy.
    private static func clipboardScratchURL(for sourceURL: URL, format: RecordingFormat) -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PhotonzClipboard", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(
            sourceURL.deletingPathExtension().lastPathComponent + ".\(format.fileExtension)")
    }

    private func presentCopyToast(for sourceURL: URL, message: String) {
        let entry = capture.store.entries.first(where: { $0.url == sourceURL })
        toasts.present(entry: entry, store: capture.store,
                       message: message, on: activeScreen(),
                       editAction: captureToastEditAction) { [weak self] in
            self?.openRecording(sourceURL)
        }
    }

    /// How a capture toast offers editing. Next (`next-capture-toast-edit`)
    /// shows the Edit row and names ⇧⌘6; the key is left off on a Touch Bar
    /// Mac where macOS still owns ⇧⌘6 for its own screenshot, so the toast
    /// never promises a key that does nothing. Current keeps the hover pencil.
    private var captureToastEditAction: ToastEditAction {
        guard Experiments.shared.captureToastEditEnabled else { return .onHover }
        let shadowed = WelcomeState.currentShortcutConflicts().contains(.touchBar)
        return .always(shortcut: shadowed ? nil : SystemScreenshotShortcuts.Shortcut.touchBar.keyLabel)
    }

    /// Export the recording open in the video editor, honoring its in-memory
    /// trim/crop (phase 13.5). MP4 with no edits is a fast verbatim copy; with
    /// trim/crop it's a real re-encode. GIF/HEIC always re-encode (trim+crop
    /// threaded through). Runs off the main actor with basic error reporting.
    /// - weighed: the scratch file the Export sheet already wrote to say what
    ///   this would weigh (`ExportWeigh`). That file IS the export: it is moved
    ///   into place rather than written a second time, so the number the sheet
    ///   showed is the file that lands. Whoever passes one hands over
    ///   ownership, and it is removed here if the save box is cancelled.
    func saveRecording(_ state: VideoEditorState, as format: RecordingFormat,
                       quality: VideoExportQuality = .high, weighed: URL? = nil) {
        // Read from the edit source (the preserved original once one exists) so
        // the window's edits apply to full-length media rather than stacking on
        // an already-committed trim; name the file after the recording.
        guard let recordingURL = state.url, state.editSourceURL != nil else { return }
        AppFront.activate()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [format.savePanelType]
        // The recording's own name wearing the chosen format's extension, so
        // picking GIF on the sheet does not open the box on a .mp4 name.
        panel.nameFieldStringValue = RecordingExport.suggestedFileName(
            recording: recordingURL.lastPathComponent, format: format)
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else {
            if let weighed { try? FileManager.default.removeItem(at: weighed) }
            return
        }

        beginRecordingExport(state, as: format, quality: quality, to: url, weighed: weighed)
    }

    /// Start writing the recording to `url`, with a card on screen saying how
    /// far along it is and a Stop that leaves nothing behind.
    ///
    /// The part after the save box, so a scripted walk can watch the card
    /// without a panel it cannot drive.
    func beginRecordingExport(_ state: VideoEditorState, as format: RecordingFormat,
                              quality: VideoExportQuality, to url: URL,
                              weighed: URL? = nil) {
        guard state.recordingExport == nil else { return }
        // Already written, to answer what it would weigh: move it into place
        // and there is nothing to watch. The same shape as the verbatim copy
        // below — a write that is already done gets no card.
        if let weighed, AppCoordinator.putWeighedFileInPlace(weighed, at: url) { return }
        isExportingRecording = true
        // A card with a bar on it rather than a spinner the size of a
        // fingernail: writing a minute of screen is a minute of work, and a
        // person has to be able to watch it move and be able to stop it. A
        // verbatim copy never gets one, because it is over before it could be
        // read.
        let run = RecordingExport.copiesVerbatim(format: format, quality: quality,
                                                 source: state.exportSource)
            ? nil : VideoExportRun(fileName: url.lastPathComponent, title: format.writingTitle)
        state.recordingExport = run
        state.recordingExportTask = Task {
            do {
                try await writeRecording(state, as: format, quality: quality, to: url) { done in
                    Task { @MainActor in run?.fraction = done }
                }
            } catch is CancellationError {
                // Stopped on purpose, and the writer took the half-written file
                // with it. The card going away is the whole of the news.
            } catch {
                reportExportFailure(error)
            }
            state.recordingExport = nil
            state.recordingExportTask = nil
            isExportingRecording = false
        }
    }

    /// Write the recording open in `state` to `url`, honoring its trim, its
    /// cuts and its crop. No panel and no reporting: this is the part both the
    /// save box and a scripted walk need, so a walk can check the file that
    /// actually lands rather than trusting what the app says it wrote.
    ///
    /// An untouched recording going out as MP4 is copied verbatim — no
    /// re-encode, so it is instant and byte-identical. Everything else is a
    /// real re-encode.
    func writeRecording(_ state: VideoEditorState, as format: RecordingFormat,
                        quality: VideoExportQuality, to url: URL,
                        onProgress: (@Sendable (Double) -> Void)? = nil) async throws {
        guard let sourceURL = state.editSourceURL else { throw CocoaError(.fileNoSuchFile) }
        // Written beside `url` and swapped in whole: the save box offers the
        // recording's own name, and a verbatim copy over its own source
        // removed the recording and then had nothing to copy (`FileSwap`).
        try await FileSwap.write(to: url) { scratch in
            try await writeRecording(state, from: sourceURL, as: format, quality: quality,
                                     to: scratch, onProgress: onProgress)
        }
    }

    private func writeRecording(_ state: VideoEditorState, from sourceURL: URL,
                                as format: RecordingFormat, quality: VideoExportQuality,
                                to url: URL,
                                onProgress: (@Sendable (Double) -> Void)?) async throws {
        let cuts = state.exportCuts
        let crop = state.crop
        let source = state.exportSource

        if RecordingExport.copiesVerbatim(format: format, quality: quality, source: source) {
            try? FileManager.default.removeItem(at: url)
            try FileManager.default.copyItem(at: sourceURL, to: url)
            onProgress?(1)
            return
        }
        if format == .mp4 {
            try await VideoExporter.exportMP4(
                from: sourceURL, to: url, cuts: cuts, crop: crop,
                recipe: RecordingExport.recipe(format: format, quality: quality, source: source),
                onProgress: onProgress)
        } else {
            let total = Double(max(1, AnimatedExportPlanner.plan(
                cuts: cuts, crop: crop, sourceSize: source.sourceSize,
                targetFPS: quality.targetFPS,
                maxDimension: quality.maxDimension).frameCount))
            try await VideoExporter.exportAnimated(from: sourceURL, to: url, format: format,
                                                   crop: crop, cuts: cuts,
                                                   targetFPS: quality.targetFPS,
                                                   maxDimension: quality.maxDimension) { done, _ in
                onProgress?(Double(done) / total)
            }
        }
    }

    /// What an MP4 of this recording will weigh at this choice, found by
    /// writing a few stretches of it (`VideoExporter.weighMP4`). For the Export
    /// sheet, which quotes the budget until this answers.
    func weighRecording(_ state: VideoEditorState, quality: VideoExportQuality,
                        onProgress: (@Sendable (Double) -> Void)? = nil) async throws -> Int {
        guard let sourceURL = state.editSourceURL else { throw CocoaError(.fileNoSuchFile) }
        let source = state.exportSource
        return try await VideoExporter.weighMP4(
            from: sourceURL, cuts: state.exportCuts, crop: state.crop,
            recipe: RecordingExport.recipe(format: .mp4, quality: quality, source: source),
            onProgress: onProgress)
    }

    /// Move the file the Export sheet already wrote to where the save box said,
    /// and say whether that worked.
    ///
    /// The scratch copy the sheet weighed is the export: writing it again
    /// would spend the same seconds, and for a HEIC on a busy machine would
    /// arrive at a different size from the one the sheet showed
    /// (`AnimatedExportWeighTests`). If the move fails for any reason the
    /// scratch copy is dropped and the caller writes it properly, which is
    /// slower and always a correct picture.
    static func putWeighedFileInPlace(_ weighed: URL, at url: URL) -> Bool {
        defer { try? FileManager.default.removeItem(at: weighed) }
        guard (try? weighed.resourceValues(forKeys: [.fileSizeKey]).fileSize).map({ $0 > 0 })
                == true else { return false }
        do {
            // Swapped in, never removed first: `url` may be the recording the
            // file was made from, and a move that then failed left neither.
            if FileManager.default.fileExists(atPath: url.path) {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: weighed)
            } else {
                try FileManager.default.moveItem(at: weighed, to: url)
            }
            return true
        } catch {
            // A move across volumes, or a folder that will not take it. Copy
            // instead, and if even that fails let the export write it.
            return (try? FileManager.default.copyItem(at: weighed, to: url)) != nil
        }
    }

    /// True while a recording re-encode is in flight, so the editor can show a
    /// progress/cancel affordance and disable re-entrant exports.
    private(set) var isExportingRecording = false

    private func reportExportFailure(_ error: Error) {
        NSLog("Recording export failed: \(error)")
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Couldn't export the recording"
        alert.informativeText = String(describing: error)
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    // MARK: - History overlay

    /// ⇧⌘H / menu: show the global history overlay, or hide it if already up.
    func toggleHistory() {
        if historyOverlay.isShown { hideHistory() } else { showHistory() }
    }

    func showHistory() {
        guard !historyOverlay.isShown else { return }
        // A recording written over where it is does not tell its folder, so
        // its tile is checked as History comes up.
        capture.store.noticeChangedRecordings()
        // The history overlay is a non-activating floating panel that orders
        // itself front and becomes key on its own — DON'T activate the app, or
        // every editor window would be dragged forward with it. "Show history"
        // means show history, not the editor windows.
        historyOverlay.show(content: HistoryOverlay(coordinator: self), on: activeScreen(),
                            reserveForPermissionHint: capture.needsScreenRecordingPermission)
        isHistoryShown = true
        MainMenuState.markHistory(isShown: true)
    }

    /// The History pane's bottom edge, dragged (`HistoryOverlayController`).
    func beginResizingHistory() { historyOverlay.beginResize() }
    func resizeHistoryToPointer() { historyOverlay.resizeToPointer() }
    func endResizingHistory() { historyOverlay.endResize() }

    func hideHistory() {
        historyOverlay.hide(notify: false)
        isHistoryShown = false
        highlightedCaptureURL = nil
        HintTooltipController.shared.dismiss()
        MainMenuState.markHistory(isShown: false)
    }

    /// "Clear All" in the history overlay: confirm, then move every capture to
    /// the Trash (recoverable). The watched folder drives the UI refresh.
    func clearHistory() {
        let count = capture.store.entries.count
        guard count > 0 else { return }
        AppFront.activate()
        let alert = NSAlert()
        alert.messageText = "Clear capture history?"
        alert.informativeText =
            "This moves \(count) item\(count == 1 ? "" : "s") in \(capture.store.directory.lastPathComponent) to the Trash. You can recover them from there."
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        alert.alertStyle = .warning
        if alert.runModal() == .alertFirstButtonReturn {
            capture.store.clearAll()
        }
    }

    /// The display the overlay should drop onto: the one with the key window,
    /// else the one under the pointer, else the main display.
    private func activeScreen() -> NSScreen {
        if let screen = NSApp.keyWindow?.screen { return screen }
        let mouse = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) { return screen }
        return NSScreen.main ?? NSScreen.screens[0]
    }

    // MARK: - Window intents

    /// Opens (or focuses) an editor window for `id`. Editor windows are
    /// first-class app windows — becoming `.regular` gives the app a Dock icon,
    /// ⌘` window cycling, and click-the-Dock-icon-to-return, like any
    /// multi-document app. `syncActivationPolicy` drops back to the menu-bar-only
    /// `.accessory` when the last one closes.
    func openWindow(_ id: EditorWindowID) {
        #if PHOTONZ_PLAYTEST
        PlaytestOpenTrace.mark("openWindow")
        #endif
        NSApp.setActivationPolicy(.regular)
        #if PHOTONZ_PLAYTEST
        PlaytestOpenTrace.mark("policy")
        #endif
        AppFront.activate()
        #if PHOTONZ_PLAYTEST
        PlaytestOpenTrace.mark("activate")
        #endif
        openWindowAction?(id)
        #if PHOTONZ_PLAYTEST
        PlaytestOpenTrace.mark("asked SwiftUI")
        #endif
    }

    /// Editor windows are real titled app windows; the history/tooltip surfaces
    /// are panels. Be `.regular` while any editor window is open (Dock
    /// icon + ⌘` cycling) and return to the windowless agent's `.accessory` (no
    /// Dock icon) when none remain.
    func syncActivationPolicy() {
        let hasEditorWindow = NSApp.windows.contains { window in
            !(window is NSPanel) && window.styleMask.contains(.titled) && window.isVisible
        }
        let desired: NSApplication.ActivationPolicy = hasEditorWindow ? .regular : .accessory
        if NSApp.activationPolicy() != desired { NSApp.setActivationPolicy(desired) }
    }

    /// An editor window (titled, non-panel — image or video editor), as opposed
    /// to the app's panels (history overlay, tooltip, toast, welcome).
    private static func isEditorWindow(_ window: NSWindow) -> Bool {
        !(window is NSPanel) && window.styleMask.contains(.titled)
    }

    /// Push a freshly focused app/window to the front of the focus history,
    /// de-duping any earlier entry for the same thing and dropping dead apps.
    private func recordFocus(_ token: FocusToken) {
        focusMRU.removeAll { existing in
            switch (existing, token) {
            case let (.app(a), .app(b)): return a.processIdentifier == b.processIdentifier
            case let (.editorWindow(a), .editorWindow(b)): return a == b
            default: return false
            }
        }
        focusMRU.removeAll { if case .app(let a) = $0 { return a.isTerminated } else { return false } }
        focusMRU.insert(token, at: 0)
        if focusMRU.count > 32 { focusMRU.removeLast(focusMRU.count - 32) }
    }

    /// An editor window is closing: give focus to the most-recently-used thing
    /// that remains, so closing behaves like an ordinary window. If that's
    /// another app, activate it now (synchronously — a deferred activation lands
    /// a frame after AppKit reveals a sibling window, flashing it forward). If
    /// it's another Photonz window (or nothing), do nothing: AppKit already
    /// promotes the next window, which is exactly what we want.
    private func editorWindowWillClose(_ window: NSWindow) {
        let closing = window.windowNumber
        focusMRU.removeAll { if case .editorWindow(let n) = $0 { return n == closing } else { return false } }
        focusMRU.removeAll { if case .app(let a) = $0 { return a.isTerminated } else { return false } }
        if case .app(let app)? = focusMRU.first {
            AppFront.activate(app)
        }
    }

    /// File ▸ New (Next, the New window) or New Window: a fresh window with
    /// no document in it.
    func newDocumentWindow() {
        openWindow(.fresh(UUID()))
    }

    /// ⌘N "New from Clipboard": a new window seeded from the clipboard image.
    func newFromClipboardWindow() {
        openWindow(.clipboard(UUID()))
    }

    /// File ▸ New Blank Canvas, once a size has been chosen: a new window born
    /// holding that canvas. The window the question was asked from keeps its
    /// picture untouched.
    ///
    /// `asking` is a request for Ask to draw into it, from the New window's
    /// Describe field: held for the window until it is seeded.
    ///
    /// `asIcon` is the sheet's Icon and App Icon rows, held the same way.
    ///
    /// Answers the window's identity, which an agent waits on to find the
    /// editor it made (`AgentDocuments.editor(seededFrom:)`).
    @discardableResult
    func newBlankCanvasWindow(size: CGSize, asking: String? = nil, asIcon: Bool = false) -> EditorWindowID {
        let id = UUID()
        if let asking { AskHandoff.hold(asking, for: id) }
        if asIcon { IconCanvasHandoff.hold(id) }
        let window = EditorWindowID.blankCanvas(id, size)
        openWindow(window)
        return window
    }

    /// File ▸ New Video, once a size and length have been chosen. Answers the
    /// window's identity, as `newBlankCanvasWindow` does.
    @discardableResult
    func newBlankVideoWindow(size: CGSize, lengthMS: Int) -> EditorWindowID {
        let window = EditorWindowID.blankVideo(UUID(), size, lengthMS)
        openWindow(window)
        return window
    }

    /// File ▸ New UI Design from a window already holding something: the
    /// starter opens in a window of its own.
    func newUIDesignWindow() {
        openWindow(.uiDesign(UUID()))
    }

    /// File ▸ New Video asked with no window to hang the sheet on: a window
    /// opens empty and asks.
    func newBlankVideoWindowAskingForSize() {
        openWindow(.blankVideo(UUID(), nil, BlankVideo.lengthMS(seconds: BlankVideo.defaultLengthSeconds)))
    }

    /// File ▸ New Blank Canvas asked from somewhere with no canvas to hang a
    /// sheet over (a recording window): open a window and let it ask for the
    /// size itself.
    func newBlankCanvasWindowAskingForSize() {
        openWindow(.blankCanvas(UUID(), nil))
    }

    /// Edit a capture from history: dismiss the overlay, open/focus its window.
    /// Captures are files now, so this just opens the file (re-opening the same
    /// URL focuses the existing window).
    func editCapture(_ url: URL) {
        if isHistoryShown { hideHistory() }
        openWindow(.file(url))
    }

    /// The newest item in history, or nil when the folder is empty. "Newest" is
    /// whatever history lists first, so the menu, the hotkey and the overlay
    /// all agree on which capture is the last one.
    var lastCapture: CaptureEntry? { capture.store.entries.first }

    /// ⇧⌘6 / menu "Edit Last Capture": open the newest capture in its editor
    /// (a recording opens the video editor). The toast already offers this,
    /// but it fades; this is the path that still works after it has gone.
    func editLastCapture() {
        guard let entry = lastCapture else { return }
        if entry.kind == .video { openRecording(entry.url) } else { editCapture(entry.url) }
    }

    /// The edit round-trip back to history (phase 11.5). Called from the editor's
    /// "Save to Capture History" command with the flattened composite. If the
    /// window was opened from a capture still in the folder, offer Override-in-place
    /// vs Save-as-new; otherwise just add a new entry. The history overlay observes
    /// `CaptureStore`, so it refreshes automatically.
    /// Returns the capture file the composite landed in (nil on cancel), so the
    /// editor can adopt it as its source and refresh its layered sidecar.
    @discardableResult
    func saveEditedCapture(sourceURL: URL?, image: CGImage, scale: CGFloat = 1) -> URL? {
        AppFront.activate()
        if let sourceURL, capture.store.entries.contains(where: { $0.url == sourceURL }) {
            let alert = NSAlert()
            alert.messageText = "Save to Capture History"
            alert.informativeText =
                "Replace the original capture with your edits, or keep both by saving as a new entry?"
            alert.addButton(withTitle: "Override Original")
            alert.addButton(withTitle: "Save as New")
            alert.addButton(withTitle: "Cancel")
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                capture.store.replace(at: sourceURL, with: image, scale: scale)
                return sourceURL
            case .alertSecondButtonReturn:
                return capture.store.add(image, scale: scale)?.url
            default:
                return nil
            }
        } else {
            return capture.store.add(image, scale: scale)?.url
        }
    }

    /// Open an image / `.photonz` file in its own window.
    ///
    /// A MOVIE asked for through this door is a recording, and goes through the
    /// recording door instead (`next-opening-a-recording`). Without that, the
    /// file landed in `EditorState.openImageOrSidecar`, which read it as a
    /// photograph, got nothing, and left a window that never became anything.
    /// This is the one place Finder, the dock, a recent item and the Open panel
    /// all come through, so routing here covers every one of them.
    func openFileWindow(_ url: URL) {
        // A document already open in a window comes forward rather than
        // opening twice: saved and then picked from Recent, two windows of one
        // file would each save over the other (`next-recent-documents`).
        if Experiments.shared.recentDocumentsEnabled, let window = EditorState.windowHolding(url) {
            AppFront.activate()
            AppFront.present(window)
            RecentDocumentsStore.shared.note(url)
            return
        }
        if Experiments.shared.openingARecording, RecordingFiles.isRecording(url) {
            openRecording(url)
            return
        }
        openWindow(.file(url))
    }

    /// Files handed to the app from outside it: a double click in Finder, a
    /// drop on the Dock icon, `open` (`AppDelegate.application(_:open:)`).
    /// Each goes straight to the window it belongs in, with no window made
    /// for it first, and a video starts playing as it lands, the way
    /// QuickTime opens one (`OpenedToWatch`). A file already open brings its
    /// window forward; a picture or a project goes into an empty window in
    /// front if there is one and a window of its own otherwise; several at
    /// once get one window each. Asked before the app has its window opener
    /// (a file that launched it), they wait for it.
    func openFromOutside(_ urls: [URL]) {
        guard openWindowAction != nil else {
            for url in urls where !filesWaitingForTheOpener.contains(url) {
                filesWaitingForTheOpener.append(url)
            }
            return
        }
        for url in urls.map(\.standardizedFileURL) {
            if Experiments.shared.openingARecording, RecordingFiles.isRecording(url) {
                // One already open is somebody's work: it comes forward as it
                // is, and nothing starts it. Asked of the windows on screen:
                // the record of a window just closed outlives it a moment.
                if EditorState.windowHolding(url) == nil { OpenedToWatch.note(url) }
                openRecording(url)
                continue
            }
            if EditorState.windowHolding(url) == nil, url.pathExtension.lowercased() == "photonz" {
                // A project with time in it plays too, if it opens to watch.
                OpenedToWatch.note(url)
            }
            if urls.count == 1, EditorState.windowHolding(url) == nil,
               let empty = emptyEditorInFront() {
                AppFront.activate()
                empty.openImage(at: url)
                if empty.document != nil { RecentDocumentsStore.shared.note(url) }
                continue
            }
            openFileWindow(url)
        }
    }

    /// Files asked for from outside before the opener arrived.
    @ObservationIgnored private var filesWaitingForTheOpener: [URL] = []

    /// The editor in the frontmost window, when that window holds nothing yet
    /// (the New window's front door): a picture opened from Finder fills it
    /// rather than leaving it standing empty beside a second window.
    private func emptyEditorInFront() -> EditorState? {
        guard let front = NSApp.mainWindow ?? NSApp.keyWindow, front.isVisible else { return nil }
        return EditorState.liveEditors.first {
            $0.hostWindow === front && $0.document == nil && !$0.awaitsAFile && !$0.isWarmUp
        }
    }

    /// Menu "Open…": runs an open panel from the agent (works with no window
    /// open), then opens the chosen file in its own editor window. Recordings
    /// are offered alongside pictures once `next-opening-a-recording` is on, so
    /// a recording that is not in the capture folder still has a way in.
    /// Says whether a file was picked, so the front door knows to close.
    @discardableResult
    func presentOpenPanel() -> Bool {
        AppFront.activate()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Experiments.shared.openingARecording
            ? [.image, EditorState.photonzType] + RecordingContentTypes.all
            : [.image, EditorState.photonzType]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        openFileWindow(url)
        return true
    }

    // MARK: - Updater (phase 11.6; self-update 17.10)

    /// True while an update check is in flight, so the menu can disable the item
    /// and avoid overlapping checks.
    private(set) var isCheckingForUpdates = false

    /// A newer published version, found by the background check (or a manual
    /// one). Non-nil puts the dot on the menu-bar icon and the "Update &
    /// Restart" item in the menu.
    private(set) var availableUpdate: SemanticVersion?

    /// User-facing phase string while an install is running ("Downloading…" /
    /// "Verifying…" / "Installing…"); nil when idle. Drives the menu item label
    /// and re-entrancy.
    private(set) var updateStatus: String?

    /// Set right before the update flow terminates the app; the app delegate's
    /// `applicationWillTerminate` spawns the relauncher only when this is set,
    /// so a cancelled quit (unsaved changes) doesn't spawn a stray reopen.
    @ObservationIgnored var pendingRelaunchBundlePath: String?

    /// Hours between background update checks while the agent is resident.
    private static let updateCheckInterval: Duration = .seconds(6 * 3600)

    /// Background update discovery, started from `start()`. Skipped for dev
    /// builds — both the bare `swift build` kind (reports 0.0.0, every release
    /// would look new) and "Photonz Dev.app" bundles (self-updating would swap
    /// the dev bundle for the release app, defeating side-by-side installs).
    /// Purely reveals availability; installing stays a user action.
    func startUpdateChecks() {
        guard !AppInfo.isDevBuild else { return }
        guard UpdateChecker.currentVersion > SemanticVersion(major: 0, minor: 0, patch: 0) else { return }
        Task { [weak self] in
            // Small delay so launch isn't competing with the network check.
            try? await Task.sleep(for: .seconds(10))
            while let self, !Task.isCancelled {
                if case .updateAvailable(_, let latest) = await UpdateChecker.check() {
                    self.availableUpdate = latest
                }
                try? await Task.sleep(for: Self.updateCheckInterval)
            }
        }
    }

    /// Menu "Update to vX.Y.Z & Restart": download, verify, swap the bundle,
    /// and relaunch. On failure nothing was installed (the swap is the last
    /// step) and the alert offers the manual download page as a fallback.
    func installAvailableUpdate() {
        guard let version = availableUpdate, updateStatus == nil else { return }
        updateStatus = "Preparing…"
        Task {
            do {
                try await SelfUpdater.install(version: version, over: Bundle.main.bundleURL) { phase in
                    self.updateStatus = phase
                }
                updateStatus = nil
                availableUpdate = nil
                // Relaunch via the delegate hook: the helper only spawns if the
                // app really terminates (unsaved-changes review can cancel it —
                // then the new version simply starts on the next launch).
                pendingRelaunchBundlePath = Bundle.main.bundlePath
                NSApp.terminate(nil)
            } catch {
                updateStatus = nil
                presentUpdateInstallFailure(error)
            }
        }
    }

    private func presentUpdateInstallFailure(_ error: Error) {
        AppFront.activate()
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Couldn't install the update"
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Download Manually…")
        if alert.runModal() == .alertSecondButtonReturn {
            NSWorkspace.shared.open(UpdateChecker.downloadPageURL)
        }
    }

    /// Menu "Check for Updates…": compares the running build against the
    /// published `version.json` and reports the outcome in an alert. The
    /// comparison logic is the testable `SemanticVersion`; this just fetches and
    /// presents. An available update offers the in-place Update & Restart.
    func checkForUpdates() {
        guard !isCheckingForUpdates else { return }
        isCheckingForUpdates = true
        AppFront.activate()
        Task {
            let result = await UpdateChecker.check()
            isCheckingForUpdates = false
            presentUpdateResult(result)
        }
    }

    private func presentUpdateResult(_ result: UpdateChecker.Result) {
        let alert = NSAlert()
        switch result {
        case .upToDate(let current):
            alert.messageText = "You're up to date"
            alert.informativeText = "Photonz \(current) is the latest version."
            alert.addButton(withTitle: "OK")
            alert.runModal()
        case .updateAvailable(let current, let latest):
            availableUpdate = latest
            // Dev builds (0.0.0) can't swap themselves meaningfully — they'd
            // "update" a dist/ bundle mid-development. Offer the page instead.
            let canSelfUpdate = current > SemanticVersion(major: 0, minor: 0, patch: 0)
                && Bundle.main.bundleURL.pathExtension == "app"
            alert.messageText = "Update available"
            alert.informativeText =
                "Photonz \(latest) is available. You have \(current)."
            alert.addButton(withTitle: canSelfUpdate ? "Update & Restart" : "Download…")
            alert.addButton(withTitle: "Later")
            if alert.runModal() == .alertFirstButtonReturn {
                if canSelfUpdate {
                    installAvailableUpdate()
                } else {
                    NSWorkspace.shared.open(UpdateChecker.downloadPageURL)
                }
            }
        case .failed(let message):
            alert.alertStyle = .warning
            alert.messageText = "Couldn't check for updates"
            alert.informativeText = message
            alert.addButton(withTitle: "OK")
            alert.runModal()
        }
    }

    /// The licence on the one piece of code in this app somebody else wrote.
    ///
    /// It is here because the licence asks for it: a binary that carries
    /// libwebp has to carry its notice somewhere a person can read it. A panel
    /// rather than a file beside the app, so it travels wherever the app does.
    func showOpenSourceNotices() {
        AppFront.activate()
        let alert = NSAlert()
        alert.messageText = OpenSourceNotices.title
        alert.informativeText = OpenSourceNotices.intro
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 460, height: 260))
        text.isEditable = false
        text.drawsBackground = false
        text.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        text.string = OpenSourceNotices.text
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 460, height: 260))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.documentView = text
        alert.accessoryView = scroll
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    /// Shared About panel (menu-bar menu + the editor windows' app menu).
    func showAbout() {
        AppFront.activate()
        let credits = NSMutableAttributedString(
            string: "Fast photo & screenshot editing for the Mac.\n",
            attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                .foregroundColor: NSColor.secondaryLabelColor,
            ])
        if let url = URL(string: "https://dzearing.github.io/photonz/") {
            credits.append(NSAttributedString(
                string: "dzearing.github.io/photonz",
                attributes: [
                    .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                    .link: url,
                ]))
        }
        // Name it after the running release ("Photonz Next"), not the bundle.
        NSApp.orderFrontStandardAboutPanel(options: [
            .credits: credits,
            .applicationName: AppInfo.name,
        ])
    }
}
