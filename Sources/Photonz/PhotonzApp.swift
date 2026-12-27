import AppKit
import PhotonzCore
import PhotonzRender
import SwiftUI

@main
struct PhotonzApp: App {
    /// The resident menu-bar agent. Owns capture, hotkeys, history, and the
    /// window registry; survives with zero editor windows open (phase 11.1).
    @State private var coordinator: AppCoordinator
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        // Before the first key press: Escape has to reach a drag in hand,
        // which on macOS 27 AppKit would otherwise drop (`HeldDragKeys`).
        HeldDragKeys.install()
        #if DEBUG
        // `swift build && .build/debug/Photonz --legibility-sheet`: draws every
        // shared control, measures its words and exits (`LegibilitySheet`).
        LegibilitySheet.runIfAsked()
        // `.build/debug/Photonz --hero-reel`: films the hero button's sheen
        // from its shipped drawing and exits (`HeroReel`).
        HeroReel.runIfAsked()
        #endif
        #if PHOTONZ_PLAYTEST
        // First of all: nothing a probe does may reach the person's clipboard.
        PlaytestPrivateClipboard.install()
        // And nothing it plays may reach the room: the walks play real
        // soundtracks all day (`PlaytestSilentProbe`).
        PlaytestSilentProbe.install()
        // An exception AppKit crashes the app over keeps its reason in a line
        // of its own, since macOS 27's crash report drops it
        // (`PlaytestExceptionRecorder`).
        PlaytestExceptionRecorder.install()
        // Before anything reads a feature flag, and before the menu bar exists:
        // a walk that says it runs with a feature switched off has to have it
        // off while the Help menu is being built, or the shelf it claims is
        // gone is still hanging there (`PlaytestFlagOverrides`).
        PlaytestFlagOverrides.applyEarly()
        // And before the capture shelf is built: a run that was killed halfway
        // leaves its lent fixtures in the person's own Screenshots folder, and
        // the next run of that walk refuses to start because the name is taken
        // (`PlaytestLentCaptures`).
        PlaytestLentCaptures.recoverFromAKilledRun()
        // And before the capture store exists: a walk that asked for a
        // made-up history reads it instead of the person's own folder
        // (`PlaytestGeneratedHistory`).
        PlaytestGeneratedHistory.applyEarly()
        #endif
        // The document model measures text — a box around words has to know how
        // tall the words are — and it is pure, so CoreText's answer is handed
        // in here, once, before any document exists.
        TextMeasurement.use { text, maxWidth in
            TextRasterizer.naturalSize(text, maxWidth: maxWidth)
        }
        // The renderer draws an SVG at whatever size it is shown, and macOS
        // draws one through AppKit, which the renderer never imports.
        SVGDrawing.install()
        let coordinator = AppCoordinator()
        _coordinator = State(initialValue: coordinator)
        // Hand the coordinator to the delegate so its launch hook can start the
        // agent (activation policy + capture) — the menu's content is built
        // lazily, so it can't be the launch hook.
        AppDelegate.coordinator = coordinator
    }

    var body: some Scene {
        // Editor windows: one per document, value-based so `openWindow(value:)`
        // with an id already on screen reuses that window (focus-existing for
        // free — phase 11.5) and opens a fresh one otherwise. A value-typed
        // WindowGroup also means no window is forced open at launch, which is
        // what lets Photonz run as a windowless agent.
        WindowGroup(for: EditorWindowID.self) { $windowID in
            EditorRootView(windowID: windowID)
                .environment(coordinator)
                // A low floor on purpose: the responsive chrome (toolbar
                // overflow, inspector auto-collapse) must kick in ABOVE this,
                // since people resize to arbitrary sizes, not just the minimum.
                .frame(minWidth: EditorChromeLayout.minWindowWidth,
                       minHeight: EditorChromeLayout.minWindowHeight)
        }
        .windowStyle(.hiddenTitleBar)
        // Don't pop an editor window at launch — Photonz starts as a pure
        // menu-bar agent; windows open on demand (capture/edit/New/Open).
        .defaultLaunchBehavior(.suppressed)
        .commands { EditorCommands(coordinator: coordinator) }

        // The always-present menu-bar item keeps the agent alive and is the
        // entry point with no window open. Its label (the icon, always
        // rendered) captures SwiftUI's openWindow action so the agent can spawn
        // editor windows from anywhere. The full menu is phase 11.2.
        MenuBarExtra {
            MenuBarMenu(coordinator: coordinator)
        } label: {
            MenuBarLabel(coordinator: coordinator)
        }
    }
}

/// Launch + lifecycle hooks an `App` struct can't express directly. The menu's
/// content is built lazily (on first open), so agent startup must run here.
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Set from `PhotonzApp.init` before launch finishes.
    @MainActor static var coordinator: AppCoordinator?

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            // Read while the open event that started the app is still the
            // current one: a launch by the login item opens no window at all.
            let launchedAtLogin = LoginItem.wasLaunchedAtLogin
            // Read the running release's switches before anything draws, so
            // the first frame is mixed the way that release mixes.
            _ = Experiments.shared
            AppDelegate.coordinator?.start(launchedAtLogin: launchedAtLogin)
            // A new install opens at login from now on (Settings > General).
            LoginItem.applyDefaultOnLaunch()
            if let coordinator = AppDelegate.coordinator { EditorWarmUp.run(coordinator: coordinator) }
            if let coordinator = AppDelegate.coordinator { AgentChannel.startIfEnabled(coordinator: coordinator) }
            // The skill an agent reads keeps up with this copy of the app.
            #if PHOTONZ_PLAYTEST
            if !AgentSkillDiag.requested { AgentSkillKeeper.refreshOnLaunch() }
            #else
            AgentSkillKeeper.refreshOnLaunch()
            #endif
            MemoryRelief.watchForPressure { EditorState.liveEditors }
            #if PHOTONZ_PLAYTEST
            // Non-shipping builds only; the probe alone acts on either of these.
            ProbeGrants.recordOnLaunch()
            CaptureDiag.runIfRequested()
            WindowShotDiag.runIfRequested()
            AudioCaptureDiag.runIfRequested()
            RecordingLatencyDiag.runIfRequested()
            RecordingStartLatencyDiag.runIfRequested()
            RecordingColourDiag.runIfRequested()
            ShortcutDiag.runIfRequested()
            UpdateCheckerDiag.runIfRequested()
            AgentSkillDiag.runIfRequested()
            WindowPeekDiag.runIfRequested()
            if let coordinator = AppDelegate.coordinator {
                PlaytestHarness.startIfRequested(coordinator: coordinator)
            }
            #endif
        }
    }

    /// Finder's double click, a file dropped on the Dock icon and `open` all
    /// arrive as one Apple event, "open documents". SwiftUI answers that event
    /// itself by making a new editor window and handing it the file with
    /// `.onOpenURL`, and it never asks this delegate's `application(_:open:)`
    /// (tried 2026-11-28: the window was still made). A video then went on to
    /// a window of its own, and the one SwiftUI made sat on screen empty for
    /// about half a second before it closed (the user, 2026-11-28: "i want it
    /// to jump IMMEDIATELY into the video without a flash of some other ui").
    ///
    /// So the event is taken here, before launch finishes, which is the moment
    /// AppKit documents for installing Apple event handlers: the one that
    /// launched the app is the first to come through it. Each file then goes
    /// straight to the window it belongs in (`AppCoordinator.openFromOutside`),
    /// and nothing is ever made for it first.
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(openDocuments(_:withReply:)),
            forEventClass: AEEventClass(kCoreEventClass), andEventID: AEEventID(kAEOpenDocuments))
    }

    @objc private func openDocuments(_ event: NSAppleEventDescriptor, withReply reply: NSAppleEventDescriptor) {
        let urls = Self.fileURLs(in: event)
        guard !urls.isEmpty else { return }
        MainActor.assumeIsolated {
            AppDelegate.coordinator?.openFromOutside(urls)
        }
    }

    /// The files an "open documents" event names: one, or a list of them.
    private static func fileURLs(in event: NSAppleEventDescriptor) -> [URL] {
        guard let direct = event.paramDescriptor(forKeyword: keyDirectObject) else { return [] }
        let one = { (item: NSAppleEventDescriptor) -> URL? in
            item.coerce(toDescriptorType: typeFileURL)?.fileURLValue
        }
        guard direct.numberOfItems > 0 else { return one(direct).map { [$0] } ?? [] }
        return (1...direct.numberOfItems).compactMap { direct.atIndex($0).flatMap(one) }
    }

    /// Anything AppKit still routes to the delegate (a Services request, say)
    /// goes the same way as the event above.
    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated {
            AppDelegate.coordinator?.openFromOutside(urls)
        }
    }

    /// Resident agent: closing the last editor window must NOT quit. Only the
    /// menu's Quit (NSApplication.terminate) ends the app.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Self-update hand-off: once the new bundle is swapped in and the app is
    /// really quitting, spawn a detached relauncher. Living here (not in the
    /// update flow) means a user-cancelled quit never spawns a stray reopen.
    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            AgentChannel.stop()
            // Ask's model servers go with Photonz, their memory with them.
            AskModelServer.shared.stop()
            AskPictureServer.shared.stop()
            AskModelDownload.pictures.stop()
            MusicServer.shared.stop()
            AskModelDownload.music.stop()
            ShapeReader.shared.stop()
            AskModelDownload.shapes.stop()
            guard let path = AppDelegate.coordinator?.pendingRelaunchBundlePath else { return }
            let relauncher = Process()
            relauncher.executableURL = URL(fileURLWithPath: "/bin/sh")
            relauncher.arguments = ["-c", "sleep 0.5; /usr/bin/open \"\(path)\""]
            try? relauncher.run()
        }
    }

    /// ⌘Q with unsaved editor windows gets the standard quit protection:
    /// review each window's save sheet, discard everything, or cancel.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            let dirty = CloseGuards.dirtyEditorWindows()
            guard !dirty.isEmpty else { return .terminateNow }
            // The agent may be quitting from the (non-activating) menu-bar menu;
            // the alert needs the app frontmost to be seen.
            AppFront.activate()
            let alert = NSAlert()
            alert.messageText = dirty.count == 1
                ? "You have a window with unsaved changes."
                : "You have \(dirty.count) windows with unsaved changes."
            alert.informativeText = "Review your changes before quitting, or discard them."
            alert.addButton(withTitle: "Review Changes…")
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Discard Changes and Quit")
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                CloseGuards.reviewAndClose(windows: dirty) { allResolved in
                    // A cancelled review keeps the app alive — a later,
                    // unrelated Quit must not fire a stale update-relaunch.
                    if !allResolved { AppDelegate.coordinator?.pendingRelaunchBundlePath = nil }
                    NSApp.reply(toApplicationShouldTerminate: allResolved)
                }
                return .terminateLater
            case .alertThirdButtonReturn:
                return .terminateNow
            default:
                AppDelegate.coordinator?.pendingRelaunchBundlePath = nil
                return .terminateCancel
            }
        }
    }
}

/// Root of an editor window. A `.video` id asks the running release how it
/// opens a recording: Next opens it in the ordinary editor, as a document with
/// time (`docs/design/video.md` §7), and Current still opens the small
/// recording window with its own `VideoEditorState`. Every other id opens the
/// image editor.
///
/// Which version of those roots you get is the running release's call, so both
/// go through `ReleaseExperience` rather than being named directly.
struct EditorRootView: View {
    let windowID: EditorWindowID?
    @Environment(AppCoordinator.self) private var coordinator

    var body: some View {
        if case .video(let url) = windowID {
            ReleaseExperience.videoEditor(url: url)
        } else {
            ReleaseExperience.imageEditor(windowID: windowID)
        }
    }
}

/// The menu-bar icon. Always rendered, so its `.task` is a reliable launch-time
/// hook to capture `openWindow` for the agent (the menu content is lazy). Gains
/// a dot badge when an update is available (17.10).
struct MenuBarLabel: View {
    let coordinator: AppCoordinator
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(nsImage: MenuBarIcon.image(updateAvailable: coordinator.availableUpdate != nil))
            .task { coordinator.openWindowAction = { openWindow(value: $0) } }
    }
}


/// The resident agent's status-item drop-down (phase 11.2). Every action works
/// with no editor window open — capture, history, window-spawning, and the
/// updater all route through the `AppCoordinator`. Every item here does
/// something: a menu item that only promises a feature is a dead end, so
/// nothing is listed until it works. Settings arrived on 2026-09-17 with a
/// window behind it (`SettingsDialog`), which is what that rule was waiting
/// for.
struct MenuBarMenu: View {
    @Bindable var coordinator: AppCoordinator

    var body: some View {
        // Making and opening first, the way every Mac app's menu starts, and
        // the same rows, names and keys as File (the user, 2026-10-22: "new
        // menu items should be at the top ... capture can be a secondary
        // section"). Off `next-front-door` the old Capture-first order stays.
        if Experiments.shared.frontDoorEnabled {
            documentRows
            Divider()
            captureRows
        } else {
            captureRows
            Divider()
            documentRows
        }

        Divider()

        // App
        if let update = coordinator.availableUpdate {
            // One click: download, verify, swap the bundle, relaunch (17.10).
            Button(coordinator.updateStatus ?? "Update to v\(update) & Restart") {
                coordinator.installAvailableUpdate()
            }
            .disabled(coordinator.updateStatus != nil)
        }
        Button(coordinator.isCheckingForUpdates ? "Checking for Updates…" : "Check for Updates…") {
            coordinator.checkForUpdates()
        }
        .disabled(coordinator.isCheckingForUpdates)
        Button("Welcome & Permissions…") { coordinator.showWelcome() }
        // The app is a menu-bar agent with no menu bar of its own most of the
        // time, so ⌘, and the app menu's Settings row are both out of reach:
        // this menu is the only way in from a windowless app.
        if Experiments.shared.settingsWindowEnabled {
            Button(SettingsWindowModel.menuItem) { coordinator.showSettings() }
        }
        Button("Experiments…") { coordinator.showExperiments() }
        Button("About \(AppInfo.name)") { coordinator.showAbout() }
        Button("Open Source Notices…") { coordinator.showOpenSourceNotices() }

        Divider()

        Button("Quit \(AppInfo.name)") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q", modifiers: .command)
    }

    /// New, New from Clipboard, Open and Open Recent: File's rows, with
    /// File's keys, so a command learned in one menu is found in the other.
    @ViewBuilder private var documentRows: some View {
        if Experiments.shared.frontDoorEnabled {
            Button("New\u{2026}") { coordinator.newDocumentWindow() }
                .keyboardShortcut("n", modifiers: .command)
        } else {
            Button("New Window") { coordinator.newDocumentWindow() }
        }
        Button("New from Clipboard") { coordinator.newFromClipboardWindow() }
            .keyboardShortcut(Experiments.shared.frontDoorEnabled
                              ? KeyboardShortcut("n", modifiers: [.command, .option]) : nil)
        Button("Open\u{2026}") { coordinator.presentOpenPanel() }
            .keyboardShortcut(Experiments.shared.frontDoorEnabled
                              ? KeyboardShortcut("o", modifiers: .command) : nil)
        if Experiments.shared.recentDocumentsEnabled {
            OpenRecentMenu(coordinator: coordinator)
        }
    }

    /// Capture, then the way back to what was captured.
    @ViewBuilder private var captureRows: some View {
        Button(CaptureMenuNames.captureRegion) { coordinator.capture.beginRectCapture() }
            .keyboardShortcut("4", modifiers: [.command, .shift])
        Button(CaptureMenuNames.captureFullScreen) { coordinator.capture.captureFullScreen() }
            .keyboardShortcut("3", modifiers: [.command, .shift])
        Button(CaptureMenuNames.recording(isRecording: coordinator.capture.isRecording)) {
            coordinator.capture.toggleRecording()
        }
        .keyboardShortcut("5", modifiers: [.command, .shift])
        // Edit Last Capture is the keyboard path from a capture to its editor
        // once the toast has faded (a recording opens the video editor); the
        // shortcut is also a global hotkey (CaptureCenter). Its own section
        // only in the old order: at the foot of a section that is all capture
        // it needs no line above it.
        if !Experiments.shared.frontDoorEnabled { Divider() }
        Button(CaptureMenuNames.editLastCapture) { coordinator.editLastCapture() }
            .keyboardShortcut("6", modifiers: [.command, .shift])
            .disabled(coordinator.lastCapture == nil)
        // Same item as the editor's Capture menu, same one name, same checkmark.
        Toggle(CaptureMenuNames.history, isOn: Binding(
            get: { coordinator.isHistoryShown },
            set: { $0 ? coordinator.showHistory() : coordinator.hideHistory() }))
        .keyboardShortcut("h", modifiers: [.command, .shift])
    }
}
