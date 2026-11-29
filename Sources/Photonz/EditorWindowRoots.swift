import PhotonzCore
import SwiftUI

// The two window roots every release starts from: one per editor kind, each
// owning its window's state and publishing it as the focused scene value for
// the menu commands. They live here, outside any release folder, because both
// releases use them today. A release that needs its own copy forks it into its
// own folder (see Sources/Photonz/Releases/README.md).

/// Owns this window's image `EditorState`, seeds it once from the window
/// identity, and publishes it as the focused editor for the menu commands.
struct ImageEditorRootView: View {
    let windowID: EditorWindowID?
    @Environment(AppCoordinator.self) private var coordinator
    @State private var editorState: EditorState

    init(windowID: EditorWindowID?) {
        self.windowID = windowID
        let editor = EditorState()
        // A video is a file too: its window used to show at SwiftUI's default
        // size while the movie was read, then grow to the video's size in
        // front of you (884x442 to full over 0.4s, 2026-11-28).
        switch windowID {
        case .file, .video: editor.awaitsAFile = true
        default: break
        }
        _editorState = State(initialValue: editor)
    }

    /// How long a window opening a file stays out of sight at most. A movie
    /// is read off the disk before its document exists (`MovieLibrary`), which
    /// can take longer than a picture's turn, and showing the window before
    /// then shows an empty editor at the wrong size. Normally the editor's own
    /// hide-until-sized reveals it long before either runs out.
    static func veilPatience(_ windowID: EditorWindowID?) -> Double {
        if case .video = windowID { return 1.5 }
        return 0.5
    }

    /// Whether this window is the New window File ▸ New opens: a fresh window, in a
    /// release that has one.
    private var opensAsFrontDoor: Bool {
        guard case .fresh = windowID else { return false }
        return Experiments.shared.frontDoorEnabled
    }

    var body: some View {
        // Equal to itself: the editor takes nothing from here but what it
        // reads for itself, and it redraws on exactly that. Without this every
        // edit re-ran the whole editor, because this body (which re-runs on
        // every edit, for the Save menu below) handed it a fresh value
        // (`a-long-captioned-recording-walk`).
        EditorView()
            .equatable()
            .environment(editorState)
            .environment(\.opensAsFrontDoor, opensAsFrontDoor)
            .focusedSceneValue(\.editorState, editorState)
            // What Save means in this window, recomputed here — inside a view
            // body, which IS re-run when the editor changes — so the menu is
            // told rather than having to notice (`FocusedSaveTarget`).
            .focusedSceneValue(\.saveTarget,
                               FocusedSaveTarget(editor: editorState,
                                                 affordance: editorState.saveAffordance))
            .navigationTitle(editorState.windowTitle)
            // Standard document behavior: confirm before closing with unsaved
            // edits, and show the edited dot in the close button meanwhile.
            .background(WindowCloseGuard(editorState: editorState))
            .background(OpeningVeil(editorState: editorState, veils: editorState.awaitsAFile,
                                    patience: Self.veilPatience(windowID)))
            .onChange(of: editorState.hasUnsavedChanges) { _, dirty in
                editorState.showEditedDot(dirty)
            }
            .task {
                // The New window (`FrontDoorView`), said before the
                // window is seeded so anything it routes knows from the start.
                if editorState.frontDoorChoice == nil { editorState.frontDoorChoice = opensAsFrontDoor }
                // Starting from nothing while this window holds a picture opens
                // another window rather than replacing what is here.
                editorState.openBlankCanvasWindow = { [coordinator] size, asking, asIcon in
                    coordinator.newBlankCanvasWindow(size: size, asking: asking, asIcon: asIcon)
                }
                editorState.openBlankVideoWindow = { [coordinator] size, lengthMS in
                    coordinator.newBlankVideoWindow(size: size, lengthMS: lengthMS)
                }
                editorState.openUIDesignWindow = { [coordinator] in coordinator.newUIDesignWindow() }
                // A recording let go on a window holding a still picture opens
                // in a window of its own, the way a Photonz document dropped on
                // a canvas always has (`MediaDrop`). It goes through the same
                // door as File then Open, so a file that has gone or is still
                // landing says so rather than opening an empty window.
                editorState.openRecordingInItsOwnWindow = { [coordinator] url in
                    coordinator.openRecording(url)
                }
                editorState.showCaptureHistory = { [coordinator] in coordinator.showHistory() }
                editorState.onSavedIntoHistory = { [coordinator] url in coordinator.showSavedVideoToast(url) }
                // From here on this window takes the shared shelf's edits as
                // they happen (`EditorState+SharedComponents`).
                editorState.followSharedShelf()
                if let windowID {
                    // A window holding a recording says so, so asking to open
                    // the same recording again focuses it rather than
                    // re-checking a file somebody may have moved underneath it
                    // (`AppCoordinator.hasOpenRecordingWindow`).
                    if case .video(let url) = windowID {
                        coordinator.noteRecordingWindow(editorState, for: url)
                        editorState.onRecordingWouldNotOpen = { [coordinator] url in
                            coordinator.reportRecordingWouldNotOpen(url)
                            editorState.hostWindow?.close()
                        }
                    }
                    // A file lands a turn after its window is made, so making
                    // the window (laid out empty, out of sight) and building
                    // the document into it are two passes of the main thread
                    // rather than one: in one, the 20 minute reference edit
                    // held it 135 to 145ms before its window showed, and a
                    // 12 megapixel picture about 150ms; in two, neither
                    // passes 85ms (2026-11-16). The window stays hidden until
                    // it has been sized to what it holds (`OpeningVeil`).
                    if editorState.awaitsAFile { try? await Task.sleep(for: .milliseconds(1)) }
                    editorState.seed(from: windowID, capture: coordinator.capture)
                    editorState.awaitsAFile = false
                    // A window a guide opened for itself starts that guide as
                    // soon as its sample picture is in it, so picking the
                    // tutorial off the menu is one step, not two.
                    if case .tutorial(_, let guideID) = windowID,
                       let guide = TutorialCatalog.guide(id: guideID) {
                        TutorialController.shared.start(guide, in: editorState)
                    }
                }
            }
    }
}

/// Owns this window's `VideoEditorState` (phase 13.3), seeds it from the
/// recording URL, and publishes it as the focused video editor.
struct VideoEditorRootView: View {
    let url: URL
    @Environment(AppCoordinator.self) private var coordinator
    @State private var state = VideoEditorState()

    var body: some View {
        VideoEditorView()
            .environment(state)
            .focusedSceneValue(\.videoEditorState, state)
            // A recording reads its own length a moment AFTER its window opens,
            // so a menu that only caught up on focus events was born dimmed and
            // stayed that way. Publishing the affordance from here changes the
            // focused value when the clip lands, and the menu re-reads itself.
            .focusedSceneValue(\.saveTarget,
                               FocusedSaveTarget(editor: state,
                                                 affordance: state.saveAffordance))
            .navigationTitle(state.windowTitle)
            // Same document behavior as an image window: confirm before closing
            // with an uncommitted trim/crop, and show the edited dot meanwhile.
            .background(WindowCloseGuard(editorState: state))
            .onChange(of: state.hasUnsavedChanges) { _, dirty in
                state.hostWindow?.isDocumentEdited = dirty
            }
            .task {
                state.saves = coordinator.recordingSaves
                coordinator.noteRecordingWindow(state, for: url)
                state.seed(url: url, capture: coordinator.capture)
                // From here on a guide can find this window: one that brought
                // its own recording starts as soon as the clip is loaded, and
                // one picked off the Tutorials window later finds it standing.
                TutorialLauncher.register(state)
                #if PHOTONZ_PLAYTEST
                PlaytestHarness.register(state)
                #endif
                // Reusing a window that already holds the sample means the
                // clip is loaded before anybody is watching for it.
                if state.isReady { TutorialLauncher.startPendingGuide(in: state) }
            }
            // Loaded, sized and revealed: only now does a callout have controls
            // to point at, because nothing on the floating controller exists
            // until the clip is ready.
            .onChange(of: state.isReady) { _, ready in
                guard ready else { return }
                TutorialLauncher.startPendingGuide(in: state)
            }
    }
}

/// Keeps a window that is opening a file out of sight from the moment it is
/// made until the file has landed in it, been sized to it and drawn
/// (`EditorState.awaitsAFile`). The file lands a turn after the window is
/// made, and without this the empty editor would show for that turn at
/// SwiftUI's default size before the window jumped to the picture's. Once the
/// canvas is in the window the editor's own hide-until-sized takes over
/// (`EditorState.canvasDidMoveToWindow`), with the same safety net: a window
/// still hidden after a moment is shown whatever has happened.
struct OpeningVeil: NSViewRepresentable {
    let editorState: EditorState
    /// Whether the window opens a file, fixed as the window is made. Read off
    /// `awaitsAFile` at the moment the veil joined the window, it was a race:
    /// the window's own task clears that flag once it has asked for the file,
    /// and with another window open it sometimes ran first, so the window
    /// showed empty at SwiftUI's size and grew (3 of 12 opens, 2026-11-28).
    var veils: Bool
    /// The longest the window stays hidden whatever happens.
    var patience: Double = 0.5

    func makeNSView(context: Context) -> VeilView {
        let view = VeilView()
        view.editorState = editorState
        view.veils = veils
        view.patience = patience
        return view
    }

    func updateNSView(_ nsView: VeilView, context: Context) {}

    final class VeilView: NSView {
        weak var editorState: EditorState?
        var veils = false
        var patience: Double = 0.5
        private var veiled = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // Not over a window the editor has already shown with its file in.
            guard veils, !veiled, let window, editorState?.openRevealed != true else { return }
            veiled = true
            window.alphaValue = 0
            DispatchQueue.main.asyncAfter(deadline: .now() + patience) { [weak window] in
                guard let window, window.alphaValue < 1 else { return }
                window.alphaValue = 1
            }
        }
    }
}
