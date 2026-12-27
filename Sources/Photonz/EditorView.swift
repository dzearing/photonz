import AppKit
import PhotonzCore
import SwiftUI
import UniformTypeIdentifiers

/// What the window takes when a file is let go anywhere except on the picture
/// itself: the bar, the chrome around the edges, and the parts of the inspector
/// that have no drop of their own. `FileDrop` holds the reading; the inspector's
/// own sections and rows give the same answer, so the whole window agrees.
private struct WindowFileDrop: DropDelegate {
    let editorState: EditorState

    func validateDrop(info: DropInfo) -> Bool {
        FileDrop.carriesUsableFile(info, into: editorState)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: validateDrop(info: info) ? .copy : .forbidden)
    }

    func performDrop(info: DropInfo) -> Bool {
        FileDrop.accept(info, into: editorState)
    }
}

struct EditorView: View {
    @Environment(EditorState.self) private var editorState
    /// Capture/history live on the resident agent now; the in-editor history
    /// panel (phase-9 carousel) reads it until phase 11.4 replaces it with the
    /// global slide-down overlay.
    @Environment(AppCoordinator.self) private var coordinator
    /// Whether this window opened as New Window's front door (`FrontDoorView`).
    @Environment(\.opensAsFrontDoor) private var opensAsFrontDoor
    /// The toolbar's own two pickers answer to the same "only one picker is
    /// open" rule every other colour row does, and by name — so a walk can
    /// open the one the tool is holding without a pointer.
    private var toolStyleWellKey: String { "tool.color" }
    private var toolFillWellKey: String { "tool.fill" }
    /// The bespoke HSB color picker popover (13.2).
    @State private var isFgPickerShown = false
    @State private var isBgPickerShown = false
    /// Whether the compact Tolerance chip's popover is open. Only ever used on
    /// a canvas too narrow for the wand's options to lay out along the bar.
    @State private var isWandToleranceShown = false
    @State private var isCropAspectShown = false
    /// Slider drafts so a drag doesn't snap back to the committed value mid-drag.
    @State private var strokeWidthDraft: CGFloat?
    @State private var arrowheadScaleDraft: CGFloat?
    /// Docked inspector width, set by the 1px left resize handle; persisted.
    @StoredSetting("inspector.width") private var panelWidth = 264.0
    /// How narrow the column left of the panel turned out to go, read off the
    /// running window the one time it matters: when the column would not give
    /// way and pushed the panel past the window's edge, it is at its own
    /// minimum, so its width then IS that minimum. Zero until that happens.
    /// Raises the measured floor (`EditorChromeLayout.columnFloor`) when a
    /// longer time on the transport makes the row wider than it was measured.
    @State private var measuredColumnFloor: CGFloat = 0
    /// Anchors the active-tool accent circle so it slides between buttons.
    @Namespace private var toolbarNamespace
    /// False until the document has first appeared, so the inspector pane doesn't
    /// slide in on open (it should just be there, or not). Armed one runloop
    /// after the first document load; user toggles / auto-collapse animate after.
    @State private var inspectorAnimationEnabled = false
    /// How many leading tools the floating toolbar currently shows; the rest sit
    /// in the "…" overflow menu. Driven by the measured-fit loop below.
    @State private var toolbarVisibleCount = ToolbarSlot.allCases.count
    /// The toolbar's measured natural width and the width available to it — the
    /// two inputs to the overflow loop. Real measurements, so no width estimate
    /// can be wrong (an earlier hand-computed version under-counted and clipped;
    /// a `ViewThatFits` version recursed to death inside `GlassEffectContainer`).
    ///
    /// Kept in a box SwiftUI does not watch, because the bar changes width on
    /// every pick (Info comes and goes) and a watched width rebuilt the whole
    /// editor on each one (layer-pick-latency-walk). `toolbarFitPass` is what
    /// the editor watches instead: it moves only when the new width changes
    /// which tools fit.
    @State private var measuredBar = ToolbarWidthsBox()
    @State private var toolbarFitPass = 0
    /// How wide each slot on the folded bar was last drawn, by slot, so the
    /// fold can tell what fits before it draws it (`ToolBarFold.Metrics`).
    @State private var toolSlotWidths: [String: CGFloat] = [:]
    @State private var toolbarBudget: CGFloat = 0
    /// The canvas's own width, so the bar can decide what it can afford to show
    /// beyond its tools (the zoom slider is the first thing to give way).
    @State private var canvasContentWidth: CGFloat = 0

    /// The video timeline, wherever the window puts it: under the picture
    /// beside a full height panel, or across the whole window.
    private func timelineDock(windowSize: CGSize) -> some View {
        TimelineDock(windowHeight: windowSize.height)
            .equatable()
            .modifier(PlayerControlsTuck())
            .viewEditSlideLayer(.dock)
            .onChange(of: windowSize.width, initial: true) { _, width in
                editorState.timelineSoundLaneHeight = SoundLaneShape.height(windowWidth: width)
            }
    }

    var body: some View {
        #if PHOTONZ_PLAYTEST
        let _ = ViewBuildMeter.shared.built(.editorBody)
        #endif
        @Bindable var editorState = editorState
        GeometryReader { geo in
            let inspectorShown = editorState.isInspectorShown
            // The width the panel is DRAWN at: the person's own, or narrower
            // (never under its minimum) when the column beside it cannot give
            // way, so the panel is never pushed past the window's right edge.
            // When not even the minimum fits it folds away instead
            // (`updateInspectorAutoCollapse`). The stored width is untouched.
            let paneWidth = EditorChromeLayout.sidePaneWidth(
                windowWidth: geo.size.width, preferred: self.panelWidth, columnFloor: columnFloor)
                ?? min(EditorChromeLayout.sidePaneMaximumWidth,
                       max(EditorChromeLayout.sidePaneMinimumWidth, self.panelWidth))
            // Width the canvas (and thus the floating toolbar) actually gets.
            let canvasWidth = geo.size.width - (inspectorShown ? paneWidth + 1 : 0)
            // Canvas and side column side by side, and the timing strip ACROSS
            // THE BOTTOM of both (`next-motion-strip`). It spans the whole
            // window on purpose: a lag is a relationship between two bars, so
            // it needs every bar on one ruler, and a ruler squeezed into the
            // canvas column would be the same crowding the column already has.
            // On a document with time the panel runs the window's full height
            // and the timeline sits under the picture only (`PanelColumn`,
            // `next-panel-full-height`), so the panel keeps the room its
            // promise needs.
            let timelineBesidePanel = editorState.motionStripPhase != .none
                && PanelColumn.timelineUnderPictureOnly(
                    documentHasTime: editorState.motionStripMeasuresADocument,
                    switchOn: Experiments.shared.panelRunsFullHeightEnabled)
            VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                canvas
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .tutorialAnchor(.canvas)
                    // Canvas surround adapts to the system appearance (Preview-
                    // style): near-black in dark mode, light gray in light mode.
                    .background(Color(nsColor: .underPageBackgroundColor))
                    // Into Edit, drawn back where View had the picture and
                    // slid home by Core Animation (`ViewEditSlide`).
                    .viewEditSlideLayer(.picture)
                    // Whatever the canvas scaled back does not reach is the
                    // canvas's surround, not the window.
                    .background {
                        if editorState.viewEditSlide != nil {
                            Color(nsColor: .underPageBackgroundColor).padding(-4000)
                        }
                    }
                    // The toolbar is an OVERLAY, not a ZStack sibling: an overlay
                    // does not contribute to the canvas's minimum width, so a wide
                    // toolbar can never push the inspector off the window edge (the
                    // original bug). It stays bottom-centered and clips to the
                    // canvas rather than overhanging the panel.
                    .overlay(alignment: .bottom) {
                        // The bar and, on its own row above it, the settings
                        // for the tool in hand (`next-tool-settings`). Two
                        // surfaces, never one: tool settings used to live
                        // INSIDE the bar and grew it by 150 to 200pt the moment
                        // you picked up Measure, which is exactly what this
                        // stack exists to avoid.
                        // Not in View mode, which is a player: the bar goes
                        // with the rest of the editing (`ViewEditMode`). Coming
                        // back, it follows a pass behind (`EditModeArrival`).
                        // Kept behind View once built, out of sight below
                        // the canvas, so Edit only has to slide it up.
                        let toolBarHidden = editorState.isWatching
                        // The modelling view brings its own bar.
                        if editorState.editArrival.showsToolBar, !showsFrontDoor,
                           editorState.modeler == nil || editorState.pictureBarLeaving,
                           !toolBarHidden || editorState.isEditorKeptBehindView {
                        AsleepBehindView(asleep: editorState.editPiecesAsleep) {
                        VStack(spacing: EditorChromeLayout.toolBarStackGap) {
                            // The `if` is the "takes no room" rule: an empty
                            // capsule still counts as a stack child, and the
                            // 12pt gap above it would push the bar up off its
                            // own inset for a tool with nothing to set.
                            if !ToolSettingsCapsule.settings(
                                for: editorState.activeTool).isEmpty {
                                GlassEffectContainer {
                                    ToolSettingsCapsule()
                                }
                                .background(GeometryReader { proxy in
                                    Color.clear.preference(key: ToolSettingsSizeKey.self,
                                                           value: proxy.size)
                                })
                            }
                            GlassEffectContainer {
                                toolbar
                            }
                            .tutorialAnchor(.toolBar)
                            // The grid's settings when the bar has no grid icon
                            // to hang them off. Same popover, same controls,
                            // rising out of the same strip of the window: the
                            // arrow just points at the bar rather than at one
                            // button on it. Without this, View ▸ Grid
                            // Settings on a narrow window did nothing at all.
                            .popover(isPresented: gridSettingsBinding(at: .toolBar),
                                     arrowEdge: .top) {
                                CanvasGridSettingsPopover()
                            }
                            // Measure the BAR, inside the insets. Measuring
                            // outside them counted the 32pt of inset twice (the
                            // budget already subtracts it) and cost the bar a
                            // tool it had room for. The capsule is measured
                            // separately and deliberately OUTSIDE this
                            // container: feeding its width to the overflow loop
                            // would shed tools the bar has room for.
                            .background(GeometryReader { proxy in
                                Color.clear.preference(key: ToolbarContentWidthKey.self,
                                                       value: ToolbarWidths(bar: proxy.size.width))
                            })
                            // The bar keeps exactly the animation behaviour it
                            // had: the stack's spring is for the capsule coming
                            // and going, and letting it reach the bar would
                            // start sliding the accent circle, which is a
                            // change to the bar nobody asked for.
                            .animation(nil, value: editorState.activeTool)
                        }
                        }
                        .equatable()
                        .padding(.horizontal, EditorChromeLayout.toolBarInset)
                        // The one inset the bar floats at, shared with whatever
                        // stacks above it (EditorChromeLayout.aboveToolBar).
                        .padding(.bottom, EditorChromeLayout.toolBarInset)
                        .animation(.spring(duration: 0.22),
                                   value: editorState.activeTool)
                        .offset(y: toolBarHidden ? EditorChromeLayout.toolBarHiddenDrop : 0)
                        .opacity(toolBarHidden ? 0 : 1)
                        // Into Edit from View the bar is put up at once and
                        // risen by Core Animation with the rest of the slide
                        // (`ViewEditSlide`); every other way it animates here.
                        .viewEditSlideLayer(.toolBar)
                        .animation(editorState.viewEditSlide == nil ? .viewEditMode : nil, value: toolBarHidden)
                        // Stepping into the modelling view: this bar fades out
                        // over the modelling bar, whose glass is reshaping from
                        // it (`ModelerDoor`), then leaves.
                        .opacity(editorState.modeler != nil && editorState.pictureBarFaded ? 0 : 1)
                        .animation(.linear(duration: ModelerDoor.Swap.fadeOut), value: editorState.pictureBarFaded)
                        .allowsHitTesting(!toolBarHidden && editorState.modeler == nil)
                        .accessibilityHidden(editorState.editPiecesOutOfReach)
                        .environment(\.editPiecesOutOfReach, editorState.editPiecesOutOfReach)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    // The one thing Preview adds: where the tool bar was, on a
                    // strip the fit keeps clear (`PreviewPill`).
                    .overlay(alignment: .bottom) {
                        if editorState.isPreviewing {
                            PreviewPill()
                                .transition(.opacity.combined(with: .offset(y: 10)))
                        }
                    }
                    // Keep a transient over-wide toolbar off the panel; open
                    // while the slide into Edit draws the picture past the
                    // canvas's new frame, under the panel and the dock.
                    .modifier(ViewEditSlideCanvasClip(panelReach: inspectorShown ? paneWidth + 1 : 0))
                    .viewEditSlideLayer(.canvasClip)
                    // What the capsule takes, so every other bottom overlay
                    // (the Measure hint, the crop pill, the legend) clears one
                    // more row when it is up. Zero when it is not.
                    .onPreferenceChange(ToolSettingsSizeKey.self) { size in
                        editorState.toolSettingsSize = size
                    }
                    .onPreferenceChange(ToolbarContentWidthKey.self) { widths in
                        let foldBefore = groupedFold
                        measuredBar.widths = widths
                        if groupedFold != foldBefore { toolbarFitPass += 1 }
                        // The legend parks clear of the bar, so it needs the
                        // bar's real width, not a guess.
                        if editorState.toolBarWidth != widths.bar {
                            editorState.toolBarWidth = widths.bar
                        }
                        reconcileToolbarCount()
                    }
                if timelineBesidePanel {
                    timelineDock(windowSize: geo.size)
                }
                }
                // The column's width as laid out. Wider than the room the
                // panel left it means it would not shrink any further and has
                // pushed the panel past the window's edge: remember that width
                // as its floor, and the panel narrows or folds to make room.
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                    noteColumnWidth(width, windowWidth: geo.size.width,
                                    panelReach: inspectorShown ? paneWidth + 1 : 0)
                }
                // The docked inspector. The 1px resize handle is the panel's own
                // LEADING EDGE (grouped here, not a separate sibling), so the two
                // slide in together as one surface — the border used to pop in
                // instantly while the panel slid. It runs the full window height.
                //
                // Kept behind View once built, at no width at all, so it hangs
                // off the window's right edge where no click reaches it, and
                // Edit slides it in by giving its width back (`EditModeArrival`).
                //
                // In a stack that is always there, so a panel the switch into
                // Edit puts in slides in with the rest (`ViewEditSlide`).
                ZStack {
                if inspectorShown || editorState.isInspectorKeptBehindView {
                    HStack(spacing: 0) {
                        InspectorResizeHandle(width: $panelWidth, drawn: paneWidth)
                            // Only the 1px border runs edge-to-edge under the
                            // title bar; the panel's SCROLL content stays inset so
                            // its top row isn't clipped / unreachable.
                            .ignoresSafeArea(.container, edges: .vertical)
                        InspectorPanel()
                            // Nothing handed in, so nothing to draw it again for
                            // when this closure runs (`InspectorPanel: Equatable`).
                            .equatable()
                            // Coming to the panel while a video plays brings
                            // in what waited for play to stop (`PanelPlayHold`).
                            .playtestHover("panel") { editorState.notePointerInPanel($0) }
                            .modifier(PanelLengthUnit())
                            .frame(width: paneWidth)
                            .tutorialAnchor(.panel)
                    }
                    .frame(width: inspectorShown ? nil : 0, alignment: .leading)
                    .frame(maxHeight: .infinity)
                    .accessibilityHidden(editorState.editPiecesOutOfReach)
                    .environment(\.editPiecesOutOfReach, editorState.editPiecesOutOfReach)
                    .transition(.move(edge: .trailing))
                }
                }
                .modifier(ViewEditSlidePanelUnder())
                .viewEditSlideLayer(.panel)
            }
            // The bottom dock: the strip, or the one row it leaves behind when
            // it is put away, or nothing at all where nothing moves. Putting it
            // away has to leave a way back ON SCREEN — `UX-PATTERNS.md` D9, and
            // the same rule the panel toggle three lines below follows.
            //
            // A document with a length gets the video timeline the mock draws,
            // open or tucked down to its transport and one row, and it is ONE
            // view either way, so opening it grows the tracks out of the row
            // rather than swapping one dock for another. An icon keeps the
            // one-lap timing strip and the row it leaves behind.
            if timelineBesidePanel {
                // Drawn under the picture, above.
            } else if editorState.motionStripMeasuresADocument, editorState.motionStripPhase != .none {
                timelineDock(windowSize: geo.size)
            } else {
                switch editorState.motionStripPhase {
                case .open:
                    if editorState.isKeyedPicture { PictureKeyStrip() } else { MotionStripView() }
                case .row: MotionStripRailView()
                case .none: EmptyView()
                }
            }
            }
            .animation(.spring(duration: 0.28), value: editorState.motionStripPhase)
            // The one line a colour drop target is saying, drawn over the
            // whole window rather than by the swatch itself: a swatch is 18pt
            // wide in a column narrower than the sentence, and a sentence
            // drawn inside the panel would be clipped by it. The words sit
            // BESIDE whatever is being dropped on and never over it, which on
            // the right hand panel means out over the canvas where there is
            // always room. See `ColorDropNote.swift`.
            .overlay(alignment: .topLeading) {
                GeometryReader { window in
                    let frame = window.frame(in: .global)
                    ColorDropNoteOverlay(
                        bounds: frame,
                        panel: inspectorShown
                            ? CGRect(x: frame.maxX - paneWidth, y: frame.minY,
                                     width: paneWidth, height: frame.height)
                            : nil)
                }
                .allowsHitTesting(false)
            }
            .animation(.easeOut(duration: 0.12), value: editorState.colorDropNote)
            // A key's value, typed in a popover above the key a click picked
            // (`KeyValuesPopover`): over the whole window, so a key near the
            // top of the timeline can open it over the canvas's foot.
            .overlay(alignment: .topLeading) { KeyValuesPopover() }
            // The card a row of Ask's history shows, to the left of the panel
            // and never over it: over the whole window, because the row is in
            // the panel and the card is out over the canvas.
            .overlay(alignment: .topLeading) {
                if Experiments.shared.askEnabled, inspectorShown {
                    GeometryReader { window in
                        let frame = window.frame(in: .global)
                        AskHistoryCardOverlay(bounds: frame, panelLeft: frame.maxX - paneWidth - 1)
                    }
                }
            }
            // Ask's composer over the window (Next, `next-ask`), the mock's
            // `.askpal`: it dims the canvas and the dock, not the title bar.
            .overlay {
                if Experiments.shared.askEnabled { AskComposerOverlay() }
            }
            // Ask pressed with no model on this Mac: the setup dialog.
            .sheet(isPresented: Binding(
                get: { Experiments.shared.askEnabled && editorState.ask.isSetupShown },
                set: { if !$0 { editorState.ask.hideSetup() } }
            )) {
                AskSetupSheet().environment(editorState)
            }
            // The panel's toggle, in the window's own title bar rather than in
            // the panel or on the canvas, so the way back never moves and
            // never goes away with the thing it collapses. Only with a
            // document open: an empty window has no panel, and a title bar
            // control that does nothing is worse than no control.
            //
            // The title bar is outside this view's tree, so the state it reads
            // is handed over rather than inherited.
            //
            // An empty window has Ask there all the same (Next, `next-ask`):
            // a request typed with nothing open makes the picture it asks
            // for. Not the New window, which draws its own title bar.
            .background {
                if editorState.hasDocument || (TitlebarPanelToggle.offersAsk && !showsFrontDoor) {
                    TitlebarPanelToggleInstaller(editorState: editorState)
                }
            }
            // ...and, at the leading end of the same title bar, the chip that
            // says what this window is set up for (Next, `next-window-modes`).
            // Only with a picture open: an empty window has no panel to fold,
            // and a document with time has one setup, so a chip offering a
            // list of one would be a control that chooses nothing.
            .background {
                if editorState.showsWindowModeChip {
                    TitlebarModeChipInstaller(editorState: editorState)
                }
            }
            // Animate show/hide only AFTER the first appearance: on open the pane
            // should just be there (or not), instantly — animating it in slows
            // the window's entrance. Later user toggles / auto-collapse animate.
            .animation(inspectorAnimationEnabled ? .spring(duration: 0.3) : nil,
                       value: inspectorShown)
            // Auto-collapse the inspector below the width threshold, and restore
            // the user's preference when the window grows back. Runs on the
            // initial size too, so opening small starts collapsed.
            .onChange(of: geo.size.width, initial: true) { _, width in
                updateInspectorAutoCollapse(width: width)
                // The window may have come along after the floor was set (a
                // document opened into it), so it is held again here.
                holdWindowFloor(windowWidth: width)
            }
            // The column's floor moves with the document (a video's transport
            // sits beside the panel) and with what the window measured, and
            // the panel may have to fold, or may come back, at the same width.
            .onChange(of: columnFloor) { _, _ in
                updateInspectorAutoCollapse(width: geo.size.width)
            }
            .onChange(of: timelineSitsBesidePanel) { _, _ in measuredColumnFloor = 0 }
            .onChange(of: columnFloor, initial: true) { _, _ in
                holdWindowFloor(windowWidth: geo.size.width)
            }
            .onChange(of: inspectorShown) { _, _ in
                holdWindowFloor(windowWidth: geo.size.width)
            }
            // Arm the show/hide animation one runloop after the document first
            // loads (the same pass that inserts the pane at its opening state),
            // so that first insertion is instant but every change thereafter
            // springs.
            .onChange(of: editorState.hasDocument, initial: true) { _, hasDoc in
                guard hasDoc, !inspectorAnimationEnabled else { return }
                DispatchQueue.main.async { inspectorAnimationEnabled = true }
            }
            // Keep the toolbar's fit budget current as the window / panel changes.
            .onChange(of: canvasWidth, initial: true) { _, width in
                canvasContentWidth = width
                toolbarBudget = EditorChromeLayout.toolBarBudget(canvasWidth: width)
                reconcileToolbarCount()
                // Widening past the threshold takes the compact Tolerance chip
                // away, and its popover with it. Clear the flag too, or the
                // popover springs open by itself the next time the window comes
                // back down.
                if EditorChromeLayout.showsFullToolOptions(canvasWidth: width) {
                    isWandToleranceShown = false
                }
                if EditorChromeLayout.showsFullCropOptions(canvasWidth: width) {
                    isCropAspectShown = false
                }
            }
            // Same for putting the wand down while the chip's popover is open.
            .onChange(of: editorState.activeTool) { _, tool in
                if tool != .wand { isWandToleranceShown = false }
                if tool != .crop { isCropAspectShown = false }
            }
            // Edit mode arriving from View: each stage has drawn by the time
            // this runs, so the next one gets a pass of its own, and the one
            // after the key pass waits for the slide to land first
            // (`EditModeArrival`).
            .onChange(of: editorState.editArrival) { _, now in
                guard now.next != nil else { return }
                if now.nextWaitsForTheSlide {
                    editorState.advanceEditArrivalOnceTheSlideLands()
                } else {
                    DispatchQueue.main.async { editorState.advanceEditArrival(from: now) }
                }
            }
        }
        // Fill the window even in the empty state — the HStack otherwise hugs
        // the toolbar's width and the background paints as a visible column
        // against the window's own background.
        //
        // The window cannot be made narrower than the column needs on its own
        // (a video's transport row); between that and the room for the panel
        // too, the panel folds away (`EditorChromeLayout.editorWindowFloor`).
        .frame(minWidth: EditorChromeLayout.editorWindowFloor(columnFloor: columnFloor),
               maxWidth: .infinity, maxHeight: .infinity)
        // New Window's front door, over the whole window, title bar band and
        // all: a window with no document has no canvas, no tool bar and no
        // panel to show (`ui-entry-wt.html`, step 2).
        .overlay {
            if showsFrontDoor { FrontDoorView() }
        }
        // A video's name, size, length and saved or edited, centred in the
        // title bar's strip level with the traffic lights, as the video mocks
        // draw it. Nothing for a picture, whose title bar stays as it was.
        .overlay(alignment: .top) {
            VStack(spacing: 0) {
                TitlebarDocumentLine()
                Spacer(minLength: 0)
            }
            .ignoresSafeArea(.container, edges: .top)
            .allowsHitTesting(false)
            // It fades with the window's buttons while a video is watched
            // (`PlayerControlsFade`).
            .modifier(PlayerControlsTuck())
        }
        // Edit Original's space: the component's name and Done, in the same
        // strip. Its own overlay because Done takes a click and the line above
        // takes none.
        .overlay(alignment: .top) {
            VStack(spacing: 0) {
                OriginalSpaceTitleBar()
                Spacer(minLength: 0).allowsHitTesting(false)
            }
            .ignoresSafeArea(.container, edges: .top)
        }
        .fileImporter(isPresented: $editorState.isImporterPresented,
                      allowedContentTypes: Experiments.shared.openingARecording
                          ? [.image, EditorState.photonzType] + RecordingContentTypes.all
                          : [.image, EditorState.photonzType]) { result in
            if case .success(let url) = result {
                let scoped = url.startAccessingSecurityScopedResource()
                openPicked(url)
                if scoped { url.stopAccessingSecurityScopedResource() }
            }
        }
        // Drop an image (history overlay thumbnail, Finder file, …) anywhere in
        // the window that is not the picture itself: into an open document it
        // becomes a new layer; otherwise it opens as a document.
        .onDrop(of: FileDrop.types, delegate: WindowFileDrop(editorState: editorState))
        // Finder double-click / `open` with a document (image, .photonz, or a
        // recording).
        .onOpenURL { openPicked($0) }
        // Closing a window holding a recording writes down where the playhead
        // was, so opening it again comes back to it (`RecordingPlaces`).
        .onDisappear {
            editorState.noteRecordingPlace()
            // A window that has gone is not listening to anything.
            editorState.forgetCaptionsInFlight()
            // Nor asking: what waited for Ask in it never runs.
            editorState.ask.windowClosed()
        }
        .sheet(isPresented: $editorState.isResizeDialogPresented) {
            if let document = editorState.document {
                ResizeDialog(originalSize: document.canvasSize)
            }
        }
        .sheet(isPresented: $editorState.isCanvasSizeDialogPresented) {
            if let document = editorState.document {
                CanvasSizeDialog(originalSize: document.canvasSize)
            }
        }
        .sheet(isPresented: $editorState.isExportDialogPresented) {
            // One Export key, one Export sheet, and what it offers follows what
            // the document IS: a document with time leaves as a video, and a
            // picture leaves exactly as it always did
            // (`EditorState+VideoExport`).
            if editorState.exportsVideo {
                VideoExportDialog()
            } else {
                ExportDialog()
            }
        }
        .sheet(isPresented: $editorState.isBlankCanvasDialogPresented) {
            // Where the canvas lands is the editor's call (empty window fills
            // itself, a busy one opens a new window), so both routes into this
            // sheet behave the same.
            NewCanvasDialog(onCreate: { editorState.createBlankCanvas(size: $0, asIcon: $1) },
                            opensNewWindow: BlankCanvas.destination(
                                windowHasDocument: editorState.hasDocument) == .newWindow)
        }
        .sheet(isPresented: $editorState.isBlankVideoDialogPresented) {
            NewVideoDialog(onCreate: { editorState.createBlankVideo(size: $0, lengthMS: $1) },
                           opensNewWindow: BlankCanvas.destination(
                               windowHasDocument: editorState.hasDocument) == .newWindow)
        }
        .sheet(isPresented: $editorState.isNewFrameDialogPresented) {
            NewFrameDialog()
        }
        .sheet(isPresented: Binding(
            get: { editorState.titlePresetSaving != nil },
            set: { if !$0 { editorState.titlePresetSaving = nil } })) {
            SaveTitlePresetDialog()
        }
        .sheet(isPresented: Binding(
            get: { editorState.music.isAsking },
            set: { editorState.music.isAsking = $0 })) {
            MakeMusicSheet()
        }
    }

    @ViewBuilder
    private var canvas: some View {
        if editorState.hasDocument, let modeler = editorState.modeler {
            // Layer > New 3D Layer: the modelling view in the canvas's place,
            // with its own tool bar (`ModelingView`, `next-modeler`).
            ModelingView(controller: modeler).id(modeler.id)
        } else if editorState.hasDocument {
            EditorCanvasSurface()
                // The safe-area guides and the AUTO · EN badge, under the word
                // field so a word open for typing is never behind a guide.
                .overlay(alignment: .topLeading) { CaptionGuidesOverlay() }
                // A camera flight's path and stops while the frame is picked.
                .overlay(alignment: .topLeading) { CameraFlightOverlay() }
                // One word of a caption, open for typing over itself.
                .overlay(alignment: .topLeading) { CaptionWordCanvasOverlay() }
                .overlay(alignment: .bottom) {
                    // The foot of the canvas as one layout: a modal tool's
                    // capsule (Trim, Crop) sits clear of the tool bar, the
                    // notice stacks on top of it rather than under it, and
                    // both rise over the captions when they would cover them
                    // (`EditorChromeLayout.canvasFoot`). They used to be two
                    // overlays padded to the same line, so a notice raised
                    // with Trim in hand was never seen.
                    //
                    // The base is above the tool bar, not behind it: the
                    // notice used to sit 14pt off the bottom, inside the bar's
                    // own band, so the one line telling you what a click does
                    // was covered by the bar you had just used. And above the
                    // tool settings capsule when one is up, which for Measure
                    // (the tool that owns its hint) it always is.
                    CanvasFootStack(
                        base: EditorChromeLayout.aboveToolBar(
                            toolSettingsHeight: editorState.toolSettingsSize.height, bar: barSpacing),
                        hasCapsule: showsCropActionBar || editorState.activeTool == .trim
                    ) {
                        if showsCropActionBar {
                            cropActionBar
                        } else if editorState.activeTool == .trim {
                            trimActionBar
                        }
                    } notice: {
                        // Toasts stack from the foot of the canvas, newest nearest
                        // (`comp-feedback`): an export writing sits above the one
                        // notice pill, and stays until the file lands.
                        VStack(spacing: 8) {
                            if let run = editorState.videoExport {
                                VideoExportToast(run: run) { editorState.cancelVideoExport() }
                                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                            }
                            // One slot: the "Copied" notice and the Measure mode hint
                            // never stack. The notice wins while it is up.
                            if let notice = editorState.copyConfirmation {
                                canvasNoticeChip(title: notice.title, line: notice.line,
                                                 action: notice.action)
                            } else if editorState.showsMeasureHint {
                                measureHintChip
                            } else if editorState.showsPathEditHint {
                                // The same chip, for the other half of the job: with a
                                // path picked it says what its points do, because
                                // double clicking a point and Option dragging a lever
                                // are not things anybody guesses at.
                                //
                                // It is read BEFORE the Pen's, and that order is the
                                // whole fix: with the Pen in hand over a path picked up
                                // again, the one chip on screen at the exact moment
                                // somebody wants to round a corner was still talking
                                // about placing the next anchor. A path is only
                                // picked here when the Pen is NOT mid-draw — the first
                                // anchor of a new shape lets the last one go
                                // (`penMouseDown`) — so the Pen's own line is never
                                // covered up while it is the one that matters.
                                canvasNoticeChip(title: PathEditHint.title,
                                                 detail: editorState.pathEditHintText)
                            } else if editorState.showsPenHint {
                                // The Pen's chip stays up the whole time the tool is in
                                // hand, rather than fading like the Measure one: it is
                                // the only place Return and Escape are told apart, and
                                // the moment you need that is several clicks after you
                                // picked the tool up.
                                canvasNoticeChip(title: PenSession.hintTitle,
                                                 detail: editorState.penHintText)
                            }
                        }
                    }
                }
                .overlay(alignment: .topLeading) {
                    // The icon previews (Next, `next-icon-previews`): the frame
                    // you are drawing in, at the sizes it will really be used.
                    // Top left because that is where the icon mock puts it and
                    // because every other piece of canvas chrome is elsewhere —
                    // the tools at the bottom, the panel toggle in the title bar.
                    //
                    // A view of its own because what it draws depends on WHAT
                    // IS PICKED, and a read of the selection out here is a read
                    // by the whole editor: see `IconPreviewsOverlay`.
                    IconPreviewsOverlay()
                }
                .overlay(alignment: .topTrailing) {
                    // Why the picture has stopped moving while the clock has
                    // not (`HeldFrame.swift`). A frozen frame and a stalled
                    // player look exactly alike, and the difference is the
                    // whole of whether somebody trusts what they are watching.
                    //
                    // Top RIGHT rather than the clickthrough's bottom left: the
                    // bottom of this canvas already carries the tool bar, the
                    // tool settings capsule and the notice pill, and the top
                    // left is the icon previews.
                    //
                    // Its own view, because what it says depends on the
                    // playhead: read out here, every step of the playhead and
                    // every frame of playback rebuilt the whole editor
                    // (`first-long-jump-when-zoomed-in-walk`).
                    HeldFrameBadgeOverlay()
                }
                // Its own view, because where it parks is worked out from the
                // viewport: read out here, every frame of a slide into Edit
                // resized the canvas, moved the viewport and rebuilt the whole
                // editor, panel and timeline included (`MeasureLegendOverlay`).
                .overlay { MeasureLegendOverlay() }
                // The zoom control that comes up in the bottom right corner
                // while somebody is zooming and goes by itself (Next). Its own
                // view, because it reads the zoom: read out here, every frame
                // of a pinch would rebuild the editor.
                .overlay {
                    if Experiments.shared.canvasZoomControlEnabled {
                        CanvasZoomControlOverlay()
                    }
                }
                .animation(.easeInOut(duration: 0.2), value: editorState.showsMeasureHint)
                .animation(.easeInOut(duration: 0.2), value: editorState.showsPenHint)
                .animation(.easeInOut(duration: 0.2), value: editorState.showsPathEditHint)
                .animation(.easeInOut(duration: 0.2), value: editorState.measureModeHint)
                .animation(.easeInOut(duration: 0.2), value: editorState.copyConfirmation)
                .animation(.easeInOut(duration: 0.2), value: editorState.videoExport?.id)
                .animation(.easeInOut(duration: 0.2), value: editorState.activeTool)
        } else if !showsFrontDoor {
            emptyState
        }
    }

    /// Whether the window is New Window's front door with nothing in it yet
    /// (`FrontDoorView`). The window's own say wins once it has had one, so
    /// a walk can ask for the plain empty window.
    private var showsFrontDoor: Bool {
        (editorState.frontDoorChoice ?? opensAsFrontDoor) && !editorState.hasDocument
    }

    /// A file handed to this window from outside it: Finder, the dock, a recent
    /// item, the Open panel. A recording goes to the recording door rather than
    /// being read as a photograph, which got nothing and left the window as it
    /// was (`next-opening-a-recording`).
    private func openPicked(_ url: URL) {
        if Experiments.shared.openingARecording, RecordingFiles.isRecording(url) {
            coordinator.openRecording(url)
            // An empty window handed the recording (Finder, the Dock) has
            // nothing left to show once it is on its way to its own.
            editorState.fileWentToItsOwnWindow()
            return
        }
        // Into an empty window it fills it; over a document it goes in a
        // window of its own, since nothing in an SVG is worth losing this one.
        if Experiments.shared.openingAnSVG, SVGOpening.isSVGFile(url), editorState.document != nil {
            coordinator.openFileWindow(url)
            return
        }
        editorState.openImage(at: url)
        if editorState.document != nil { RecentDocumentsStore.shared.note(url) }
    }

    /// The Measure tool's hint: a small glass pill saying what a click does in
    /// the current mode. In Next it is a toast that names the mode you just
    /// landed on and fades on its own (`MeasureModeHint`); in Current it is the
    /// first-run line that lives until the document's first measurement lands.
    private var measureHintChip: some View {
        canvasNoticeChip(title: editorState.measureHintTitle, detail: editorState.measureHintText)
    }

    /// The canvas-bottom glass pill every transient notice uses (the Measure
    /// mode hint, the "Copied" confirmation): an optional lead in its own
    /// weight, then one line.
    ///
    /// Inert, as the vocabulary says it must be (`shared/UX-PATTERNS.md` §3):
    /// it turns up unprompted, so it never takes the keyboard and never
    /// swallows a click meant for the canvas underneath it. The one thing in it
    /// that takes the pointer is the BUTTON a refusal carries when it knows its
    /// own way out (`CanvasNoticeAction`) — the words beside it, the hairline,
    /// the padding and the glass all let a click straight through, so the only
    /// dead patch over the picture is the button itself.
    ///
    /// It used to be the whole capsule for as long as a pill with a button was
    /// up, which is six seconds of a bar across the middle bottom of the canvas
    /// after every separation, with nothing on screen to say why the click that
    /// was meant to pick a piece did nothing.
    private func canvasNoticeChip(title: String?, detail: String,
                                  action: CanvasNoticeAction? = nil) -> some View {
        canvasNoticeChip(title: title, line: NoticeLine(lead: detail), action: action)
    }

    private func canvasNoticeChip(title: String?, line: NoticeLine,
                                  action: CanvasNoticeAction? = nil) -> some View {
        // A pill whose own words are the way onward puts nothing on the end of
        // itself: the sentence IS the control (`CanvasNoticeAction`).
        let wearsAButton = action != nil && action?.presentation != .wordsInTheLine
        return HStack(spacing: 8) {
            // The sentence is read, never pressed. SwiftUI hands a click to
            // whatever claims the point, and a `Text` claims its own, so the
            // words say out loud that they do not want it.
            HStack(spacing: 8) {
                if let title {
                    Text(title).fontWeight(.semibold).allowsHitTesting(false)
                }
                // A result that is all verdict ("Closed") has no line at all.
                if !line.lead.isEmpty {
                    Text(line.lead).allowsHitTesting(false)
                }
                // The one run of words in a pill that can be pressed, and it
                // sits in the sentence at the sentence's own spacing: it is the
                // end of the line, not a control after it.
                if let pressable = line.pressable {
                    stillPicturesLink(pressable)
                }
                if wearsAButton {
                    // A hairline between the sentence and the answer, so the
                    // words do not read as running into the button.
                    Divider().frame(height: 16).allowsHitTesting(false)
                }
            }
            if let action, wearsAButton {
                Button {
                    editorState.performCanvasNoticeAction()
                } label: {
                    HStack(spacing: 5) {
                        Text(action.label)
                        // The key that does the same thing, so the pill is also
                        // where you learn it. It keeps working after the pill
                        // has gone, which the button cannot. Absent where the
                        // command has no key: a face showing one that does not
                        // exist teaches something false.
                        if let hint = action.shortcutHint {
                            Text(hint).foregroundStyle(.secondary)
                        }
                    }
                }
                // A real button, not a coloured word: the whole point of the
                // pill carrying the way out is that it can be PRESSED, and a
                // person has a few seconds to notice that. A capsule inside a
                // capsule, on the pill's own shape.
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                // The pill appears unprompted, so it must never pull the
                // keyboard off the canvas mid-gesture.
                .focusable(false)
                .accessibilityLabel(action.label)
                .playtestControl(action.label, detail: "Canvas notice")
                // Resting on the button stops its clock. Six seconds is enough
                // to read a refusal and not enough to read it, decide and reach
                // for the answer, and a control that leaves while you are
                // travelling to it is worse than no control at all. On the
                // button and not on the whole pill, because the rest of the
                // pill no longer takes the pointer at all: hovering is the same
                // hit test as clicking, so a pill that noticed the pointer over
                // its words would be a pill that swallowed clicks there.
                .playtestHover(action.label) { editorState.holdCanvasNotice($0) }
            }
        }
            .font(.callout)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            // The glass BEHIND the line rather than on it, and deaf to the
            // pointer: glass on the line itself takes every click on the pill
            // (macOS 27), so a click on its words never reached the picture
            // under them (a-notice-lets-a-click-through-walk). Only the
            // buttons in it take the pointer.
            .background {
                Color.clear
                    .glassEffect(.regular, in: .capsule)
                    .allowsHitTesting(false)
            }
            .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    /// The words at the end of a notice's line that are also the way to what
    /// they count (`CanvasNoticeAction.findStillPictures`).
    ///
    /// It reads as part of the sentence and not as a control bolted onto a
    /// report, which is why it is not a capsule button: a report that counts
    /// three strays and then offers a button called Select Them is two things
    /// to read where there is one thing to do. So it is the count itself, in
    /// the accent colour under a line, which is what a pressable run of words
    /// looks like everywhere else on the Mac.
    ///
    /// The only part of the pill besides a button that takes the pointer. The
    /// rest of the line stays click-through, so the dead patch over the picture
    /// is these three words rather than the whole capsule.
    private func stillPicturesLink(_ words: String) -> some View {
        Button {
            editorState.performCanvasNoticeAction()
        } label: {
            Text(words)
                .underline()
                .foregroundStyle(Color.accentColor)
        }
        .buttonStyle(.plain)
        // The pill appears unprompted, so it must never pull the keyboard off
        // the canvas mid-gesture.
        .focusable(false)
        .pointerStyle(.link)
        .accessibilityLabel(words)
        .accessibilityHint("Picks the labels that could not be read")
        .playtestControl(words, detail: "Canvas notice")
        // Resting on the words stops the pill's clock, the same as resting on a
        // button does: six seconds is enough to read a sentence and not enough
        // to read it, decide the strays matter, and travel to them.
        .playtestHover(words) { editorState.holdCanvasNotice($0) }
    }

    /// What the card an empty window shows can do for you.
    ///
    /// An enum rather than four loose closures so a tutorial step can point at
    /// a row by the action it performs. These are the only places in a window
    /// where getting a picture IN is a control rather than a key, which is why
    /// the first guide in Basics is built on them.
    enum EmptyEditorStart: String {
        case open, capture, paste, blank, video, ui

        var anchor: TutorialAnchor { .startHere(rawValue) }
    }

    private var emptyState: some View {
        VStack(spacing: 28) {
            VStack(spacing: 12) {
                Image(systemName: "photo.badge.plus")
                    .font(.system(size: 56, weight: .light))
                    .foregroundStyle(.secondary)
                Text("Drop an image here")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            GlassEffectContainer {
                VStack(alignment: .leading, spacing: 2) {
                    onboardingRow(.open, "folder", "Open a file", "⌘O") {
                        editorState.isImporterPresented = true
                    }
                    onboardingRow(.capture, "rectangle.dashed", "Capture a rectangle", "⇧⌘4") {
                        coordinator.capture.beginRectCapture()
                    }
                    onboardingRow(.paste, "doc.on.clipboard", "Paste an image", "⌘V") {
                        editorState.paste()
                    }
                    // Last on purpose: capture-and-redline is the daily use, so
                    // starting from nothing joins the card without moving the
                    // rows already under the pointer.
                    if Experiments.shared.blankCanvasEnabled {
                        onboardingRow(.blank, "rectangle.badge.plus", FrontDoorKind.image.cardTitle, "") {
                            editorState.isBlankCanvasDialogPresented = true
                        }
                    }
                    if Experiments.shared.blankVideoEnabled {
                        onboardingRow(.video, "film", FrontDoorKind.video.cardTitle, "") {
                            editorState.isBlankVideoDialogPresented = true
                        }
                    }
                    // The mock's Design UI tile (`ui-entry-wt.html`), as a row
                    // of this card: no size to ask, so it opens straight away.
                    // Off by default at Next since 2026-10-22, so the card
                    // offers the New window's two choices and nothing more.
                    if Experiments.shared.designUIStartEnabled {
                        onboardingRow(.ui, "rectangle.3.group", UIStarter.rowTitle, "") {
                            editorState.startUIDesign()
                        }
                    }
                }
                .padding(8)
                .glassEffect(.regular, in: .rect(cornerRadius: 16))
            }
        }
    }

    /// One actionable hint in the onboarding card: icon, label, shortcut.
    ///
    /// The row carries a tutorial anchor named after WHAT IT DOES, not after
    /// the words on it, so the guide that teaches the ways in keeps pointing
    /// at the right row after any rewording (`EmptyEditorStart`).
    private func onboardingRow(_ start: EmptyEditorStart, _ symbol: String,
                               _ title: String, _ shortcut: String,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .frame(width: 22)
                Text(title)
                    .font(.callout)
                Spacer(minLength: 24)
                // An action with no key of its own leaves the column empty
                // rather than inventing a shortcut to fill it.
                if !shortcut.isEmpty {
                    Text(shortcut)
                        .font(.callout.monospaced())
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(width: 260)
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.borderless)
        .tutorialAnchor(start.anchor)
        // So a walk can click the row on its face, the way a person does,
        // rather than reaching past the card for the action behind it.
        .playtestControl(title, detail: "Start")
    }

    /// Three glass bars: tools, fill colors, zoom — grouped in one
    /// GlassEffectContainer so the capsules morph together. In Next they are
    /// sections of ONE glass bar instead (`oneGlassBar`). Shows
    /// `toolbarVisibleCount` leading tools inline (the full bar when that's all
    /// of them, so there is zero regression at large sizes); the rest collapse
    /// into the "…" overflow menu. The count is driven by `reconcileToolbarCount`
    /// from real measured widths, so nothing clips at the window edge. On a
    /// canvas too cramped even for that, the zoom slider steps aside as well —
    /// see `EditorChromeLayout.showsZoomSlider`.
    private var toolbar: some View {
        HStack(spacing: 10) {
            // Adjusting the grid takes the bar over: the whole adjustment is
            // in one place, and there is no tool to reach for while the canvas
            // belongs to the zero point and the guides.
            if editorState.isAdjustingGrid {
                gridAdjustBar
            } else if isOneGlassBar {
                oneGlassBar
                    .background { fillColorShortcuts }
            } else {
                toolsSection
                sideCapsules
                    .background { fillColorShortcuts }
            }
        }
    }

    /// X swaps the foreground and background fills, whatever tool is in hand.
    ///
    /// It sits on an invisible stand-in rather than on the swap button, the
    /// same idiom the tool letters use (`ToolGroupShortcuts`), because the
    /// button only exists for the bucket now that the colour capsule appears
    /// only for the tools that paint. X went with it, while ⌥⌫ and a canvas
    /// grown outward carried on painting from the pair: the key a person
    /// presses without looking stopped answering, under exactly the tools where
    /// there was nothing on screen to say so.
    private var fillColorShortcuts: some View {
        Button("") { editorState.swapFillColors() }
            .keyboardShortcut("x", modifiers: [])
            .opacity(0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// The bar that replaces the tools while the grid is being adjusted: the
    /// cell, the guides, and the two ways out.
    ///
    /// It says nothing else. It used to carry where the zero point had got to
    /// and a line explaining what a click does, and both were words parked in
    /// front of the picture they were describing: the canvas already draws the
    /// zero point, in the accent, at full strength, and the line under the
    /// pointer lights up as you move it, which is the explanation happening
    /// rather than being read. What the mode is FOR is on the gear that opens
    /// it, before you are in it.
    @ViewBuilder private var gridAdjustBar: some View {
        @Bindable var state = editorState
        let hasGuides = editorState.gridAdjustment?.hasGuides ?? false
        HStack(spacing: 12) {
            CanvasGridSizeButton(settings: editorState.drawnCanvasGrid ?? editorState.canvasGrid,
                                 isPresented: $state.isGridCellSizesPresented)
            Divider().frame(height: 24)
            // Dimmed with nothing pinned rather than hidden, so the bar
            // does not change width the moment you pin your first guide.
            Button(CanvasGridCopy.clearGuides) { editorState.clearGuides() }
                .disabled(!hasGuides)
                .help(CanvasGridCopy.clearGuidesHelp)
                .playtestControl(CanvasGridCopy.clearGuides, detail: "Adjust Grid bar")
            Divider().frame(height: 24)
            Button("Cancel") { editorState.cancelGridAdjustment() }
                .help("Put the grid and its guides back as they were (\u{238B})")
                .playtestControl("Cancel", detail: "Adjust Grid bar")
            Button("Done") { editorState.commitGridAdjustment() }
                .keyboardShortcut(.return, modifiers: [])
                .buttonStyle(.activeProminent)
                .help("Keep the zero point, the cell and the guides (\u{23CE})")
                .playtestControl("Done", detail: "Adjust Grid bar")
        }
        .padding(.horizontal, 18)
        // The height of the bar it stands in for, so nothing stacked above
        // moves when the grid is being adjusted.
        .frame(height: barSpacing.height)
        .glassEffect(.regular, in: .capsule)
        .contentShape(.capsule)
        .toolBarGroupProbe("Adjust Grid")
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    /// Move the visible tool count to the largest set that fits `toolbarBudget`.
    /// Called whenever the measured content width or the available budget
    /// changes. The policy (and the reason it steps by many tools at once) lives
    /// in `EditorChromeLayout.fittedToolCount`, where it is unit-tested.
    private func reconcileToolbarCount() {
        let toolbarWidths = measuredBar.widths
        guard toolbarBudget > 0, toolbarWidths.bar > 0 else { return }
        let fitted = EditorChromeLayout.fittedToolCount(
            current: toolbarVisibleCount,
            maximum: toolbarSlots.count,
            contentWidth: toolbarWidths.bar,
            budget: toolbarBudget,
            spacing: barSpacing)
        if fitted != toolbarVisibleCount { toolbarVisibleCount = fitted }
    }

    /// The one flag the grid's settings run off, handed to whichever surface is
    /// carrying them at this width and to no other.
    ///
    /// `EditorChromeLayout.gridSettingsAnchor` picks the surface; everything
    /// else reads false and never presents. Reading false rather than being
    /// absent matters on the way down: a window shrinking past the threshold
    /// with the settings open takes the chip away, and the popover has to close
    /// with it rather than be torn out from under itself.
    private func gridSettingsBinding(
        at anchor: EditorChromeLayout.GridSettingsAnchor) -> Binding<Bool> {
        Binding(
            get: {
                editorState.isGridSettingsPresented
                    && Experiments.shared.canvasGridEnabled
                    && editorState.hasDocument
                    && EditorChromeLayout.gridSettingsAnchor(
                        canvasWidth: canvasContentWidth, oneGlass: isOneGlassBar) == anchor
            },
            set: { editorState.isGridSettingsPresented = $0 })
    }

    /// The grid's own capsule: a glass bar beside the zoom carrying the whole
    /// of working the grid, and carrying NOTHING while the grid is off but the
    /// icon that opens it. With the grid drawn that is the icon, a button
    /// reading the cell it works to, a divider, and the gear that takes the
    /// canvas over to place where it starts and pin guides onto it.
    ///
    /// It got here by losing things. It used to read the grid's unit and the
    /// cell together ("4 \u{2192} 32 px"), park a slider on the bar beside them, and
    /// spell out Adjust Grid in words, which is a row of numbers and sentences
    /// permanently in front of the picture, saying more while you work than
    /// anybody needs. The cell is now one number behind one button.
    ///
    /// Then it lost the last thing it was keeping room for. The cell and the
    /// gear sat on the bar whatever the grid was doing, so a grid that was
    /// switched OFF still took the same 165pt of the scarcest strip in the app
    /// as a grid you were building to, for two buttons that act on lines that
    /// are not there. `EditorChromeLayout.gridChipParts` is that rule, tested.
    ///
    /// And the icon stopped being a switch. It is a door: pressing it opens the
    /// grid's settings, where drawing the grid is the first row and everything
    /// else about the grid is under it — one place for the whole feature
    /// instead of a switch here and its numbers somewhere else. \u{2318}' still shows
    /// and hides the grid without opening anything, and the settings say so.
    ///
    /// The capsule is on a canvas roomy enough to hold it, the same width the
    /// zoom slider needs; on anything narrower the View menu is the whole
    /// feature.
    @ViewBuilder private var gridChip: some View {
        @Bindable var state = editorState
        let parts = gridChipParts
        if !parts.isEmpty {
            let showing = editorState.canvasGrid.isVisible
            HStack(spacing: 8) {
                Button { editorState.showGridSettings() } label: {
                    Image(systemName: "grid")
                        .font(.system(size: 14, weight: .medium))
                }
                // Lit while the grid is drawn. It is not a switch any more, but
                // it is still the one thing on the bar saying whether there are
                // lines on the picture, and going dark is how it says so.
                .buttonStyle(.tool(isActive: showing))
                .help(CanvasGridCopy.settingsHelp)
                .playtestControl(CanvasGridCopy.settingsControl,
                                 detail: "Tool bar, grid \(showing ? "on" : "off")")
                // Only ever ONE of these in the tree: on a canvas too narrow
                // for this capsule the same popover hangs off the whole bar
                // instead (`gridSettingsPopoverAnchor`). Two of them on the one
                // flag is two popovers fighting over who opens.
                .popover(isPresented: gridSettingsBinding(at: .gridChip), arrowEdge: .top) {
                    CanvasGridSettingsPopover()
                }
                if parts.contains(.cell) {
                    CanvasGridSizeButton(settings: editorState.canvasGrid,
                                         isPresented: $state.isGridCellSizesPresented)
                }
                if parts.contains(.adjust) {
                    Divider().frame(height: 20)
                    Button { editorState.beginGridAdjustment() } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 14, weight: .medium))
                    }
                    .buttonStyle(.tool())
                    .help(CanvasGridCopy.adjustHelp)
                    .playtestControl(CanvasGridCopy.adjust, detail: "Tool bar")
                }
            }
            .fixedSize()
            .toolBarGroup("Grid", padding: 12, isSection: isOneGlassBar)
        }
    }

    /// What the grid's capsule carries on this canvas, and nothing at all
    /// with the grid feature off or no document open.
    private var gridChipParts: [EditorChromeLayout.GridChipPart] {
        guard Experiments.shared.canvasGridEnabled, editorState.hasDocument else { return [] }
        return EditorChromeLayout.gridChipParts(canvasWidth: canvasContentWidth,
                                                isGridVisible: editorState.canvasGrid.isVisible,
                                                oneGlass: isOneGlassBar)
    }

    /// Whether the bar is ONE glass bar with hairlines between its sections,
    /// as the mocks draw it (`next-one-glass-tool-bar`), rather than a row of
    /// separate capsules.
    private var isOneGlassBar: Bool { Experiments.shared.oneGlassToolBarEnabled }

    /// How the bar spaces its tools and hairlines: the one bar as tight as
    /// `video.html` draws it, the separate capsules as they always were.
    private var barSpacing: EditorChromeLayout.ToolBarSpacing { Experiments.shared.toolBar }

    /// The hairline between two tool families, with the room the bar gives it.
    private var familyHairline: some View {
        Divider()
            .frame(height: barSpacing.hairlineHeight)
            // In a background: wrapped in the probe itself, the Divider no
            // longer sees the HStack and lies flat, stretching the bar.
            .background { Color.clear.toolBarMarkProbe(tool: nil) }
            .padding(.horizontal, barSpacing.hairlineMargin)
    }

    /// The tools and the colours as sections of one glass bar, a hairline
    /// between: `video.html`'s floating tool bar, on a
    /// picture and a video alike. Which sections are on it is
    /// `EditorChromeLayout.toolBarSections`, tested.
    ///
    /// The colour section coming and going resizes this one capsule, so the
    /// resize rides the same spring as the tools, on a TOOL change only: the
    /// 10.7 note on `toolsBar` is why nothing here animates on a selection.
    private var oneGlassBar: some View {
        // Info is left out of this list and drawn by `ToolBarInfoSection`,
        // which asks for itself whether anything is picked: asked here, every
        // pick rebuilt the whole editor (layer-pick-latency-walk).
        let sections = EditorChromeLayout.toolBarSections(
            showsColor: editorState.activeTool.colorControl != .hidden,
            showsInfo: false)
        return HStack(spacing: barSpacing.sectionGap) {
            ForEach(Array(sections.enumerated()), id: \.element) { index, section in
                if EditorChromeLayout.toolBarHasHairline(before: index) {
                    Divider().frame(height: barSpacing.hairlineHeight)
                        .background { Color.clear.toolBarMarkProbe(tool: nil) }
                }
                toolBarSection(section)
            }
            ToolBarInfoSection(hairlineHeight: barSpacing.hairlineHeight, isSection: true)
        }
        .padding(.horizontal, barSpacing.endPadding)
        .frame(height: barSpacing.height)
        .glassEffect(.regular, in: .capsule)
        .contentShape(.capsule)
        .toolBarGlassProbe()
        .animation(.spring(duration: 0.3), value: editorState.activeTool)
    }

    @ViewBuilder private func toolBarSection(_ section: EditorChromeLayout.ToolBarSection) -> some View {
        switch section {
        case .tools: toolsSection
        case .color: colorBar
        case .info: ToolBarInfoSection(hairlineHeight: nil, isSection: true)
        }
    }

    /// The tools as the bar has room for them: the families bar folded to
    /// its room (`ToolBarFold`), or, one button per tool, the whole row or
    /// the leading tools and a More.
    @ViewBuilder private var toolsSection: some View {
        if let fold = groupedFold {
            foldedToolsBar(fold)
        } else if toolbarVisibleCount >= toolbarSlots.count {
            toolsBar
        } else {
            compactToolsBar(visibleCount: toolbarVisibleCount)
        }
    }

    /// The color + zoom capsules, always present at the trailing end.
    ///
    /// The mock's "7 measurements" pill used to sit here too. It was a whole
    /// glass capsule of running text, permanently parked in the scarcest strip
    /// in the app, to report a number the Measurements panel already shows
    /// beside the list it is counting. Horizontal space in this bar is the
    /// thing D15 exists to protect, so the count went back to the panel and the
    /// bar kept its width.
    private var sideCapsules: some View {
        HStack(spacing: 10) {
            colorBar
            // Grid beside zoom: both are chrome for how the canvas is being
            // looked at, and both are the first things the bar sheds when the
            // picture gets narrow.
            gridChip
            zoomBar
            ToolBarInfoSection(hairlineHeight: nil, isSection: isOneGlassBar)
        }
    }

    private var toolsBar: some View {
        HStack(spacing: barSpacing.toolGap) {
            flatToolRow
        }
        .background { magnifyShortcut }
        .buttonStyle(.borderless)
        // The bar absorbs clicks on the whole capsule it draws, not just
        // on the controls: the glass has a 10pt rim above and below the
        // 28pt control row, and without this a click that lands on the
        // rim falls through to the picture behind the bar — with Measure
        // active, aiming slightly high at a tool started a measurement on
        // the image instead of picking the tool. (`toolBarGroup` gives the
        // capsule that shape, or the one bar it is a section of.)
        .toolBarGroup("Tools", padding: 18, isSection: isOneGlassBar)
        .toolBarSlotsProbe(shown: toolbarSlots.map(name), more: [],
                           lit: activeSlot.map(name))
        // One spring drives every toolbar transition: the accent circle
        // sliding between tools, conditional segments, and the capsule resize.
        .animation(.spring(duration: 0.3), value: editorState.activeTool)
        // NO toolbar animation on selectedLayerID (10.7). Selecting an
        // annotation/callout shows the style swatch, which resizes this glass
        // capsule; animating that reflow re-renders the glass every frame for
        // the spring's duration — ~350ms of pegged CPU per selection that
        // crosses an annotation boundary, on top of the inspector's own cost.
        // Making the swatch appear instantly on selection drops it to ~25ms.
        // (The accent circle still slides on TOOL change via `value: activeTool`
        // above, and the swatch still animates in when you pick the arrow tool.)
    }

    /// One button per tool in the order the bar has always had. What Current
    /// ships, and what Next shows with its tool-groups flag off.
    @ViewBuilder private var flatToolRow: some View {
            toolButton(.select, "cursorarrow", "Select")
            regionSelectButtons
            if editorState.activeTool == .wand, !Experiments.shared.toolOptionsEnabled {
                wandOptions
                    .transition(.scale(scale: 0.8, anchor: .leading).combined(with: .opacity))
            }
            toolButton(.arrow, "arrow.up.right", "Arrow")
            toolButton(.line, "line.diagonal", "Line")
            toolButton(.rectangle, "rectangle", "Rectangle")
            toolButton(.ellipse, "circle", "Ellipse")
            toolButton(.highlight, "highlighter", "Highlight")
            toolButton(.text, "character.cursor.ibeam", "Text")
            familyHairline
            cropToolButton
            if editorState.activeTool == .crop, !Experiments.shared.toolOptionsEnabled {
                cropOptions
                    .transition(.scale(scale: 0.8, anchor: .leading).combined(with: .opacity))
            }
            resizeButton
            // One slot for both, the same swap the grouped bar makes: a callout
            // is the Lens set to Magnify (`LensKind`).
            if Experiments.shared.lensEnabled {
                toolButton(.lens, LensCopy.symbol, LensCopy.toolTitle)
            } else {
                toolButton(.zoomCallout, "plus.magnifyingglass", "Zoom Callout")
            }
            // I, not M: M is the Photoshop marquee (rect/ellipse select), and
            // Photoshop itself files the Ruler under I.
            measureToolButton
            toolButton(.fill, help: "Fill") {
                PaintBucketIcon().frame(width: 22, height: 21)
            }
    }

    /// The compact tool row used when the full set won't fit: the leading tools
    /// that fit, then a chevron overflow menu holding the rest, then the
    /// contextual options for the active tool (which stay reachable). The active
    /// tool is always kept out of the overflow so its options make sense.
    private func compactToolsBar(visibleCount: Int) -> some View {
        let all = toolbarSlots
        let active = activeSlot
        let visible = all.enumerated().filter { index, slot in
            index < visibleCount || slot == active
        }.map(\.element)
        let overflow = all.filter { !visible.contains($0) }
        return HStack(spacing: barSpacing.toolGap) {
            ForEach(visible, id: \.self) { slotButton($0) }
            if !overflow.isEmpty {
                overflowMenu(overflow)
            }
            contextualToolOptions
        }
        .background { overflowShortcuts(overflow) }
        .background { magnifyShortcut }
        .buttonStyle(.borderless)
        .toolBarGroup("Tools", padding: 18, isSection: isOneGlassBar)
        .toolBarSlotsProbe(shown: visible.map(name), more: overflow.map(name),
                           lit: active?.title)
        .animation(.spring(duration: 0.3), value: editorState.activeTool)
    }

    /// The families bar, folded to the room it has (`ToolBarFold`): every
    /// tool that fits, in its families with a hairline between, and More only
    /// while something did not fit. A document with time puts the video's own
    /// tools first, as `video.html` draws them, so they are the last to fold.
    /// A tool in hand swaps into the row when there is room for it at all;
    /// with none, More lights.
    ///
    /// The row measures itself and every slot on it, and the fold reads those
    /// back, so the bar re-folds live as the window, the panel or the mode
    /// changes the canvas under it. Slots come and go on the same spring as
    /// everything else on the bar, so the ones that stay slide rather than
    /// jump.
    private func foldedToolsBar(_ fold: ToolBarFold) -> some View {
        let lit = fold.lit(activeTool: editorState.activeTool, bladeInHand: isVideoBar && editorState.isTimelineBlade)
        let litUnderMore = lit.map(fold.folded.contains) ?? false
        let families = fold.shown.map(foldSlots)
        let more = foldSlots(fold.folded)
        let items = families.enumerated().flatMap { index, family in
            (index > 0 ? [FoldedRowItem.hairline(before: family[0])] : []) + family.map(FoldedRowItem.slot)
        }
        return HStack(spacing: barSpacing.toolGap) {
            HStack(spacing: barSpacing.toolGap) {
                ForEach(items, id: \.self) { item in
                    switch item {
                    case .hairline: familyHairline.transition(.opacity)
                    case .slot(let slot):
                        slotButton(slot)
                            .measuredToolSlot(slot.rawValue)
                            .transition(.scale(scale: 0.6).combined(with: .opacity))
                    }
                }
                if !more.isEmpty {
                    overflowMenu(more, lit: litUnderMore)
                        .measuredToolSlot(Self.moreSlotKey)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .background(GeometryReader { proxy in
                Color.clear.preference(key: ToolbarContentWidthKey.self,
                                       value: ToolbarWidths(toolRow: proxy.size.width))
            })
            .onPreferenceChange(ToolSlotWidthsKey.self) { measured in
                let changed = measured.filter { toolSlotWidths[$0.key] != $0.value }
                if !changed.isEmpty { toolSlotWidths.merge(changed) { $1 } }
            }
            contextualToolOptions
        }
        .background { overflowShortcuts(more, announce: true) }
        .background { magnifyShortcut }
        .buttonStyle(.borderless)
        .toolBarGroup("Tools", padding: 18, isSection: isOneGlassBar)
        .toolBarSlotsProbe(shown: families.flatMap { $0 }.map(name), more: more.map(name),
                           lit: litUnderMore ? "More" : lit.map { name(ToolbarSlot($0)) })
        .animation(.spring(duration: 0.3), value: editorState.activeTool)
        .animation(.spring(duration: 0.3), value: editorState.isTimelineBlade)
        .animation(.spring(duration: 0.3), value: fold)
    }

    /// One thing on the folded row: a slot, or the hairline in front of the
    /// family a slot starts. Named for that slot, so a hairline keeps its
    /// identity while the families around it come and go.
    private enum FoldedRowItem: Hashable {
        case slot(ToolbarSlot)
        case hairline(before: ToolbarSlot)
    }

    /// The name the More button's measured width is kept under.
    private static let moreSlotKey = "more"

    /// The fold this window's bar uses: the families bar, folded to its room.
    /// Nil for the one-button-per-tool bar Current ships.
    private var groupedFold: ToolBarFold? {
        guard Experiments.shared.toolGroupsEnabled else { return nil }
        let layout = Experiments.shared.toolBarLayout(inTime: editorState.documentHasTime)
        let lit: ToolBarLayout.Entry? = isVideoBar && editorState.isTimelineBlade
            ? .blade : layout.entry(for: editorState.activeTool)
        // A mode with tools of its own (Design) puts them in front and folds
        // the rest under More. A document with time keeps the video's bar: it
        // is always in the video setup, which has no strip of its own.
        if !isVideoBar, let mode = editorState.activeWindowMode,
           let strip = mode.toolStrip {
            return ToolBarFold(layout, strip: strip,
                               priority: mode.toolStripPriority,
                               room: toolRowRoom,
                               metrics: toolRowMetrics(layout), keeping: lit)
        }
        return ToolBarFold(layout, leading: isVideoBar ? ToolBarFold.videoLeading : [],
                           room: toolRowRoom, metrics: toolRowMetrics(layout), keeping: lit)
    }

    /// Whether this is a document with time on the families bar: the video's
    /// own tools lead it and the Blade is on it.
    private var isVideoBar: Bool { editorState.hasVideoToolBar }

    /// What the bar calls a slot here: its video name on a video's bar (the T
    /// tool is Title), its usual one everywhere else.
    private func name(_ slot: ToolbarSlot) -> String {
        slot.tool.flatMap { ToolName.renamed($0, inTime: isVideoBar) } ?? slot.title
    }

    /// The room the tool row has: the bar's budget inside the canvas, less
    /// everything on the bar that is not the tool row (its ends, the colour
    /// pair, the grid). Unbounded until the bar has been measured once, so the
    /// first pass draws every tool and the fold works from real widths.
    private var toolRowRoom: CGFloat {
        // Read so a width that changes what fits rebuilds the bar; the width
        // itself is read from the box (`measuredBar`).
        _ = toolbarFitPass
        let toolbarWidths = measuredBar.widths
        guard toolbarBudget > 0, toolbarWidths.bar > 0, toolbarWidths.toolRow > 0 else {
            return .greatestFiniteMagnitude
        }
        return toolbarBudget - (toolbarWidths.bar - toolbarWidths.toolRow)
    }

    /// How wide each slot on the row was last drawn, a plain control for one
    /// not drawn yet. Crop carries Resize beside it while the Crop flyout is
    /// not there to hold it.
    private func toolRowMetrics(_ layout: ToolBarLayout) -> ToolBarFold.Metrics {
        let control = EditorChromeLayout.toolBarControlSize
        var widths: [ToolBarLayout.Entry: CGFloat] = [:]
        for entry in layout.entries + [.blade] {
            let slot = ToolbarSlot(entry)
            var width = toolSlotWidths[slot.rawValue] ?? control
            if slot == .crop, !Experiments.shared.toolOptionsEnabled {
                width += barSpacing.toolGap + (toolSlotWidths[ToolbarSlot.resize.rawValue] ?? control)
            }
            widths[entry] = width
        }
        return ToolBarFold.Metrics(slot: control, gap: barSpacing.toolGap,
                                   hairline: 1 + 2 * barSpacing.hairlineMargin,
                                   more: toolSlotWidths[Self.moreSlotKey] ?? control,
                                   widths: widths)
    }

    /// The slots for some entries of the fold. Resize stays beside Crop, in
    /// front or under More, while the Crop flyout is not there to hold it.
    private func foldSlots(_ entries: [ToolBarLayout.Entry]) -> [ToolbarSlot] {
        var slots = entries.map(ToolbarSlot.init)
        if !Experiments.shared.toolOptionsEnabled, let crop = slots.firstIndex(of: .crop) {
            slots.insert(.resize, at: crop + 1)
        }
        return slots
    }

    /// Whether the bar may print `key` beside a tool. On a video the letters
    /// the timeline takes while it has the keyboard only reach their tool once
    /// the picture is clicked, so they are not promised until then.
    private func barTeachesKey(_ key: Character?) -> Bool {
        guard let key, isVideoBar, editorState.timelineHasKeyboard else { return true }
        return TimelineKeys.leavesToTheCanvas(key)
    }

    private func barTeachesKey(of tool: Tool) -> Bool { barTeachesKey(tool.barKey) }

    /// The Blade on a video's bar: the timeline's own Blade, lit whichever bar
    /// armed it. B arms it from the canvas; while the timeline has the
    /// keyboard the timeline's B gets there first and does the same.
    private var bladeButton: some View {
        Button {
            armBladeFromBar()
        } label: {
            Image(systemName: "scissors").font(.system(size: 15, weight: .medium))
        }
        .buttonStyle(.tool(isActive: editorState.isTimelineBlade, in: toolbarNamespace))
        .toolTip("Blade", key: "B", fallback: "Blade (B)")
        .accessibilityLabel("Blade")
        .playtestControl("Blade", detail: "the tool bar")
        .keyboardShortcut("b", modifiers: [])
    }

    /// The 3D Layer entry (`ModelerDoor`): the modelling tools on a new
    /// model, or the picked modelled solid. Never lit: while modelling, the
    /// modelling view's own bar stands in this one's place.
    private var modelEntryButton: some View {
        Button {
            editorState.enterModelling()
        } label: {
            Image(systemName: ModelerDoor.symbol).font(.system(size: 15, weight: .medium))
        }
        .buttonStyle(.tool(isActive: false, in: toolbarNamespace))
        .toolTip(ModelerDoor.title, detail: ModelerDoor.detail, fallback: ModelerDoor.title)
        .accessibilityLabel(ModelerDoor.title)
        .playtestControl(ModelerDoor.title, detail: "the tool bar")
    }

    /// The trailing "…" menu that lists the tools that didn't fit. Picking one
    /// activates it (and, since the active tool is never overflowed, it then
    /// pops back into the visible row).
    private func overflowMenu(_ slots: [ToolbarSlot], lit: Bool = false) -> some View {
        Menu {
            ForEach(slots, id: \.self) { slot in
                Button {
                    activateSlot(slot)
                } label: {
                    Label(name(slot), systemImage: slot.menuSymbol)
                }
                // The row prints the same letter the button's tooltip does, so
                // the collapsed bar still TEACHES the keyboard instead of
                // hiding it. Nothing here fires: a SwiftUI Menu cannot carry a
                // shortcut for a closed menu, which is what the stand-ins below
                // are for.
                .keyboardShortcut(barTeachesKey(slot.shortcutKey)
                    ? slot.keyEquivalent.map { KeyboardShortcut($0, modifiers: []) } : nil)
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .semibold))
        }
        .menuStyle(.button)
        // Lit while the tool in hand is one of the rows: a video's bar keeps
        // its five slots still, so this is where a folded tool shows it is up.
        .buttonStyle(.tool(isActive: lit, in: lit ? toolbarNamespace : nil))
        .menuIndicator(.hidden)
        .fixedSize()
        .toolTip("More tools")
        .toolBarMarkProbe(tool: "More")
        .toolBarMoreProbe(slots.map(name)) { title in
            if let slot = slots.first(where: { name($0) == title }) { activateSlot(slot) }
        }
        // Where a guide's ring lands when the tool a step names has been
        // pushed off the bar by a narrow window. Only on the bar while
        // something really is in here, which is exactly when a step needs it
        // (`TutorialAnchorStandIns`).
        .tutorialAnchor(.moreTools)
    }

    /// Contextual options for the active tool (wand tolerance, crop aspects). In
    /// the compact bar they sit at the trailing edge; the full bar keeps them
    /// inline. (The color/style swatch lives in the adaptive color capsule now.)
    @ViewBuilder private var contextualToolOptions: some View {
        if !Experiments.shared.toolOptionsEnabled {
            if editorState.activeTool == .wand {
                wandOptions
            }
            if editorState.activeTool == .crop {
                cropOptions
            }
        }
    }

    /// Resize Image at the foot of the Crop flyout. Not a mode and not a tool:
    /// it is the other way to change the picture's bounds, so it rides with
    /// Crop rather than spending a slot of its own. The chord is printed for
    /// teaching; the Image menu is what fires it.
    ///
    /// Described rather than built here, so the button puts the row together:
    /// that is what lets a walk read the row and press it by its words instead
    /// of the harness having to take the app's word for it.
    private var resizeCommand: ToolCommand {
        ToolCommand(title: "Resize Image…",
                    symbol: "arrow.down.right.and.arrow.up.left.rectangle",
                    shortcut: KeyboardShortcut("i", modifiers: [.command, .option]),
                    isEnabled: editorState.hasDocument) {
            editorState.isResizeDialogPresented = true
        }
    }

    /// The image-resize button (not a `Tool`, so it isn't part of `setTool`).
    private var resizeButton: some View {
        Button {
            editorState.isResizeDialogPresented = true
        } label: {
            Image(systemName: "arrow.down.right.and.arrow.up.left.rectangle")
                .font(.system(size: 15, weight: .medium))
        }
        .buttonStyle(.tool())
        .disabled(!editorState.hasDocument)
        .toolTip("Resize Image", key: "⌥⌘I")
    }

    /// Auto-collapse the inspector below the width threshold, and restore the
    /// user's preference when the window grows back above it. The flag lives on
    /// `EditorState` because the button that overrides it is in the window's
    /// title bar, outside this view's tree.
    private func updateInspectorAutoCollapse(width: CGFloat) {
        if EditorChromeLayout.sidePaneWidth(windowWidth: width, preferred: panelWidth,
                                            columnFloor: columnFloor) == nil {
            // Too narrow: hide, remembering that WE hid it (not the user).
            if editorState.isLayersPanelVisible {
                editorState.isLayersPanelVisible = false
                editorState.isInspectorAutoHidden = true
            }
        } else if editorState.isInspectorAutoHidden {
            // Roomy again: restore what the user had before we auto-hid it.
            editorState.isLayersPanelVisible = true
            editorState.isInspectorAutoHidden = false
        }
    }

    /// Whether a video's timeline and transport sit under the picture,
    /// beside a full height panel, rather than across the whole window.
    private var timelineSitsBesidePanel: Bool {
        editorState.motionStripPhase != .none
            && PanelColumn.timelineUnderPictureOnly(
                documentHasTime: editorState.motionStripMeasuresADocument,
                switchOn: Experiments.shared.panelRunsFullHeightEnabled)
    }

    /// How narrow the column left of the panel can go: the measured floor for
    /// what it holds, or what this window measured, whichever is wider.
    private var columnFloor: CGFloat {
        max(EditorChromeLayout.columnFloor(documentHasTime: timelineSitsBesidePanel),
            measuredColumnFloor, editorState.modelerBarRoom)
    }

    /// Hold the window at the column's floor, or, when the person has asked
    /// for the panel on a window too narrow for it beside the column (the
    /// title bar's toggle keeps a panel the person asks for), widen the window
    /// enough for both rather than cut either. Once it fits, the floor drops
    /// back to the column's, so narrowing the window folds the panel again.
    private func holdWindowFloor(windowWidth: CGFloat) {
        var floor = EditorChromeLayout.editorWindowFloor(columnFloor: columnFloor)
        if editorState.isInspectorShown, columnFloor > 0,
           EditorChromeLayout.sidePaneWidth(windowWidth: windowWidth, preferred: panelWidth,
                                            columnFloor: columnFloor) == nil {
            floor = max(floor, EditorChromeLayout.editorWindowFloor(
                columnFloor: columnFloor + EditorChromeLayout.sidePaneHandleWidth
                    + EditorChromeLayout.sidePaneMinimumWidth))
        }
        editorState.holdWindowWidth(atLeast: floor)
    }

    /// Raise the column's floor when it held its ground against the window
    /// (`measuredColumnFloor`). Only while the panel is really in place: in
    /// the middle of the slide between View and Edit the column is being
    /// drawn at a width nobody chose.
    private func noteColumnWidth(_ width: CGFloat, windowWidth: CGFloat, panelReach: CGFloat) {
        guard panelReach > 0, editorState.viewEditSlide == nil,
              width + panelReach > windowWidth + 0.5,
              width > columnFloor + 0.5, width < windowWidth else { return }
        measuredColumnFloor = width.rounded(.up)
    }

    // MARK: Toolbar overflow model

    /// The fixed tool-row slots, in bar order. Drives overflow: the leading
    /// slots that fit stay inline; the rest collapse into the chevron menu.
    private enum ToolbarSlot: String, CaseIterable {
        case select, marquee, arrow, line, rectangle, ellipse, highlight, text
        case crop, resize, zoomCallout, measure, fill
        /// The lens tool (Next, `next-lens`): a box that changes what is
        /// underneath it.
        case lens
        /// The frame tool (Next, `next-frames`): the screen you build on.
        case frame
        /// The vector Pen (Next, `next-pen`): click corners and drag curves
        /// into one outline.
        case pen
        /// Component insert (Next, `next-components`): a click places a copy.
        case component
        /// The Hand (Next, `next-hand-tool`): a drag moves the view.
        case hand
        /// The Brush (Next, `next-brush`): drag to paint onto a Paint layer.
        case brush
        /// Line, Rectangle and Ellipse as one family. Only in the grouped bar.
        case shapes
        /// The timeline's Blade, on a video's bar (`ToolBarFold.video`).
        case blade
        /// The way into 3D modelling (`ModelerDoor`), on a picture's bar.
        case model

        /// The slot for one entry of `ToolBarLayout`.
        init(_ entry: ToolBarLayout.Entry) {
            switch entry {
            case .group(.selection): self = .marquee
            case .group(.shapes): self = .shapes
            // Crop's slot holds Trim as well, and the bar draws it once
            // (`docs/design/video-surface.md` §10.2): no slot moves, and the
            // family lives inside the button rather than beside it.
            case .group(.bounds): self = .crop
            case .blade: self = .blade
            case .model: self = .model
            case .tool(let tool): self = ToolbarSlot.allCases.first { $0.tool == tool } ?? .select
            }
        }

        /// The family this slot stands for, nil for a lone tool.
        var group: ToolGroup? {
            switch self {
            case .marquee: .selection
            case .shapes: .shapes
            default: nil
            }
        }

        /// Menu title when the slot is overflowed.
        var title: String {
            switch self {
            case .select: "Select"
            case .marquee: "Selection"
            case .shapes: "Shapes"
            case .arrow: "Arrow"
            case .line: "Line"
            case .rectangle: "Rectangle"
            case .ellipse: "Ellipse"
            case .highlight: "Highlight"
            case .text: "Text"
            case .crop: "Crop"
            case .resize: "Resize Image"
            case .zoomCallout: "Zoom Callout"
            case .lens: "Lens"
            case .measure: "Measure"
            case .fill: "Fill"
            case .frame: "Frame"
            case .pen: "Pen"
            case .component: Tool.component.barTitle
            case .hand: Tool.hand.barTitle
            case .brush: Tool.brush.barTitle
            case .blade: "Blade"
            case .model: ModelerDoor.title
            }
        }

        /// SF Symbol for the overflow-menu row.
        var menuSymbol: String {
            switch self {
            case .select: "cursorarrow"
            case .marquee: "rectangle.dashed"
            case .shapes: "square.on.circle"
            case .arrow: "arrow.up.right"
            case .line: "line.diagonal"
            case .rectangle: "rectangle"
            case .ellipse: "circle"
            case .highlight: "highlighter"
            case .text: "character.cursor.ibeam"
            case .crop: "crop"
            case .resize: "arrow.down.right.and.arrow.up.left.rectangle"
            case .zoomCallout: "plus.magnifyingglass"
            case .lens: LensCopy.symbol
            case .measure: "ruler"
            case .fill: "drop"
            case .frame: "macwindow"
            case .pen: "pencil.tip"
            case .component: Tool.component.barSymbol
            case .hand: Tool.hand.barSymbol
            case .brush: Tool.brush.barSymbol
            case .blade: "scissors"
            case .model: ModelerDoor.symbol
            }
        }

        /// The letter this slot answers to, for the overflow menu row. The
        /// marquee slot borrows M from the group it stands for; Resize is a
        /// ⌥⌘I menu command and keeps its hint in the menu bar where chords
        /// belong, so it prints nothing here.
        @MainActor var shortcutKey: Character? {
            switch self {
            case .marquee: "m"
            // Each shape keeps its own letter, so the family prints none.
            case .shapes, .resize: nil
            case .blade: "b"
            default: tool?.barKey
            }
        }

        @MainActor var keyEquivalent: KeyEquivalent? { shortcutKey.map { KeyEquivalent($0) } }

        /// The `Tool` this slot activates, if any (resize opens a dialog; the
        /// marquee slot resolves to the remembered variant, so both are nil).
        var tool: Tool? {
            switch self {
            case .select: .select
            case .arrow: .arrow
            case .line: .line
            case .rectangle: .rectangle
            case .ellipse: .ellipse
            case .highlight: .highlight
            case .text: .text
            case .crop: .crop
            case .zoomCallout: .zoomCallout
            case .lens: .lens
            case .measure: .measure
            case .fill: .fill
            case .frame: .frame
            case .pen: .pen
            case .component: .component
            case .hand: .hand
            case .brush: .brush
            case .marquee, .shapes, .resize, .blade, .model: nil
            }
        }
    }

    /// The slots the bar shows, in order. Families (`ToolBarLayout`) with the
    /// tool-groups flag on; otherwise one button per tool in the old order,
    /// which is what Current ships. Resize stays a button beside Crop only
    /// while the Crop flyout (tool-options flag) is not there to hold it.
    private var toolbarSlots: [ToolbarSlot] {
        let frames = Experiments.shared.framesEnabled
        let lens = Experiments.shared.lensEnabled
        let pen = Experiments.shared.penEnabled
        let component = Experiments.shared.componentsEnabled
        let hand = Experiments.shared.handToolEnabled
        let brush = Experiments.shared.brushEnabled && !editorState.documentHasTime
        guard Experiments.shared.toolGroupsEnabled else {
            return ToolbarSlot.allCases.filter {
                $0 != .shapes && $0 != .blade && $0 != .model && ($0 != .frame || frames) && ($0 != .lens || lens)
                    && ($0 != .zoomCallout || !lens) && ($0 != .pen || pen)
                    && ($0 != .component || component) && ($0 != .hand || hand)
                    && ($0 != .brush || brush)
            }
        }
        var slots = Experiments.shared.toolBarLayout(inTime: editorState.documentHasTime)
            .entries.map(ToolbarSlot.init)
        if !Experiments.shared.toolOptionsEnabled, let crop = slots.firstIndex(of: .crop) {
            slots.insert(.resize, at: crop + 1)
        }
        return slots
    }

    /// The slot matching the active tool (all region selectors fold to
    /// `.marquee`), so the compact bar keeps the active tool out of the overflow.
    private var activeSlot: ToolbarSlot? {
        let tool = editorState.activeTool
        let slots = toolbarSlots
        if let group = ToolGroup.containing(tool), let slot = slots.first(where: { $0.group == group }) {
            return slot
        }
        return slots.first { $0.tool == tool }
    }

    /// Inline button for a slot in the compact bar — same widgets the full bar
    /// uses, so the two stay visually identical for the tools that show.
    private func slotButton(_ slot: ToolbarSlot) -> some View {
        slotButtonBody(slot).toolBarMarkProbe(tool: name(slot))
    }

    @ViewBuilder private func slotButtonBody(_ slot: ToolbarSlot) -> some View {
        switch slot {
        case .select: toolButton(.select, "cursorarrow", "Select")
        case .marquee:
            if Experiments.shared.toolGroupsEnabled {
                groupButton(.selection,
                            hint: "⇧ adds to the selection, ⌥ subtracts, ⇧⌥ intersects.")
            } else {
                selectionGroupButton
            }
        case .shapes: groupButton(.shapes)
        case .blade: bladeButton
        case .model: modelEntryButton
        case .arrow: toolButton(.arrow, "arrow.up.right", "Arrow")
        case .line: toolButton(.line, "line.diagonal", "Line")
        case .rectangle: toolButton(.rectangle, "rectangle", "Rectangle")
        case .ellipse: toolButton(.ellipse, "circle", "Ellipse")
        case .highlight: toolButton(.highlight, "highlighter", "Highlight")
        case .text: toolButton(.text, "character.cursor.ibeam", ToolName.textTip(inTime: isVideoBar))
        case .crop: cropToolButton
        case .resize: resizeButton
        case .zoomCallout: toolButton(.zoomCallout, "plus.magnifyingglass", "Zoom Callout")
        case .lens: toolButton(.lens, LensCopy.symbol, LensCopy.toolTitle)
        case .frame: toolButton(.frame, "macwindow", "Frame")
        case .pen: toolButton(.pen, "pencil.tip", "Pen")
        case .component: componentToolButton
        case .hand: toolButton(.hand, Tool.hand.barSymbol, Tool.hand.barTitle)
        case .brush: toolButton(.brush, Tool.brush.barSymbol, Tool.brush.barTitle)
        case .measure: measureToolButton
        case .fill:
            toolButton(.fill, help: "Fill") {
                PaintBucketIcon().frame(width: 22, height: 21)
            }
        }
    }

    /// Keeps every tool's letter alive at every window width.
    ///
    /// A tool that slid into the chevron stops being rendered, and its
    /// `.keyboardShortcut` goes with it, so at narrow widths the letter would
    /// have nothing left to fire on. A `Menu` cannot carry the shortcut for
    /// its own rows either (the same limitation the selection group works
    /// around below), so the overflowed slots get invisible stand-ins. Only
    /// the OVERFLOWED ones, so a letter is never registered twice.
    private func overflowShortcuts(_ slots: [ToolbarSlot], announce: Bool = false) -> some View {
        ZStack {
            ForEach(slots, id: \.self) { slot in
                // A family slot stands for several tools, so it carries the
                // whole family's vocabulary and NOT its own letter as well:
                // the marquee slot's M is the selection family's M, and
                // registering it twice left one of the two answering, which
                // is how a second press of M could go nowhere.
                if let group = slot.group {
                    ToolGroupShortcuts(group: group,
                                       pick: { pickWithKey($0, in: group); if announce { sayUnderMore() } },
                                       cycle: { cycleGroup(group); if announce { sayUnderMore() } })
                } else if let key = slot.keyEquivalent {
                    Button("") {
                        activateSlot(slot)
                        if announce { sayUnderMore() }
                    }
                    .keyboardShortcut(key, modifiers: [])
                }
            }
        }
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// A key picked up a tool that is folded under More: the pill under the
    /// canvas names it and says where it lives, since nothing on the bar does.
    private func sayUnderMore() {
        // A tool in hand swaps into the row whenever there is room for it, so
        // the pill only speaks for one that really is still under More.
        guard groupedFold?.isFolded(editorState.activeTool) ?? true else { return }
        editorState.raiseCanvasNotice(.toolUnderMore(tool: editorState.activeTool.barTitle(onVideoBar: isVideoBar)))
    }

    /// Z, once the Zoom Callout has become the Lens set to Magnify.
    ///
    /// Z has meant "magnify a bit of this picture" since the callout existed,
    /// and the slot it belonged to is gone, so without this the letter would
    /// quietly do nothing. It hands you the Lens already set to Magnify, while
    /// K hands you the Lens set to whatever you left it on: the same idiom a
    /// tool family already uses, where the family has a letter and a member can
    /// have its own (`ToolGroup`). Nothing at all in a release where the two
    /// tools are still two, because there Z is the callout button's own.
    @ViewBuilder private var magnifyShortcut: some View {
        if Experiments.shared.lensEnabled {
            Button("") {
                editorState.lensToolKind = .magnify
                editorState.setTool(.lens)
            }
            .keyboardShortcut(KeyEquivalent("z"), modifiers: [])
            .opacity(0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// Activate a slot picked from the overflow menu.
    private func activateSlot(_ slot: ToolbarSlot) {
        switch slot {
        case .resize: editorState.isResizeDialogPresented = true
        case .blade: armBladeFromBar()
        case .model: editorState.enterModelling()
        default:
            if let group = slot.group {
                pickFromBar(editorState.lastTool(in: group))
            } else if let tool = slot.tool {
                pickFromBar(tool)
            }
        }
    }

    /// A tool picked from the bar, by a click or its key. On a video's bar
    /// that also puts the Blade down: one tool in hand at a time, the way
    /// Premiere's tool strip works, so the bar never has two slots lit.
    private func pickFromBar(_ tool: Tool) {
        editorState.setTool(tool)
        if isVideoBar, editorState.isTimelineBlade { editorState.isTimelineBlade = false }
    }

    /// The Blade, from the bar: the same Blade the timeline's own bar holds.
    /// The canvas goes back to Select, because a click on the picture has
    /// nothing to cut, and a tucked-away timeline comes up to be cut on.
    private func armBladeFromBar() {
        editorState.setTool(.select)
        editorState.perform(timelineCommand: .bladeTool)
    }

    /// Whether the bar lights `tool`'s button. On a video's bar the Blade in
    /// hand outranks the canvas tool (`ToolBarFold.lit`).
    private func barLights(_ tool: Tool) -> Bool {
        editorState.activeTool == tool && !(isVideoBar && editorState.isTimelineBlade)
    }

    /// Whether the bar lights the family's slot.
    private func barLights(_ group: ToolGroup) -> Bool {
        ToolGroup.containing(editorState.activeTool) == group
            && !(isVideoBar && editorState.isTimelineBlade)
    }

    /// One family of tools as one slot: the button wears the member used
    /// last, and the family's keys live behind it.
    private func groupButton(_ group: ToolGroup, hint: String? = nil) -> some View {
        ToolGroupButton(
            group: group,
            remembered: editorState.lastTool(in: group),
            isActive: barLights(group),
            namespace: toolbarNamespace,
            hint: hint,
            activate: { pickFromBar($0) },
            pickRemembered: { pickFromBar(editorState.lastTool(in: group)) },
            pick: { pickWithKey($0, in: group) },
            cycle: { cycleGroup(group) })
        // A family slot answers to the member it is wearing right now, which is
        // the only tool a guide could honestly point a person at: the others
        // are behind a press and hold (`TutorialAnchorRegistry`).
        .tutorialAnchor(.tool(editorState.lastTool(in: group)))
        // And the SLOT itself, under the family's own name, which is there
        // whichever member it happens to be wearing. A guide about a shape a
        // person has not reached for yet has nothing else to point at.
        .tutorialAnchor(.toolGroup(group))
    }

    /// A plain family letter: whichever member that letter hands over now.
    /// Read live, never from a rendered snapshot, because the answer depends
    /// on the tool in hand — M with a marquee already up swaps it for the
    /// other one.
    private func pickWithKey(_ key: Character, in group: ToolGroup) {
        guard let tool = group.tool(forKey: key, active: editorState.activeTool,
                                    remembered: editorState.lastTool(in: group)) else { return }
        pickFromBar(tool)
    }

    /// Shift plus a family letter: the member after the one the family's
    /// button stands for. Read live, never from a rendered snapshot.
    private func cycleGroup(_ group: ToolGroup) {
        pickFromBar(group.next(after: editorState.lastTool(in: group)))
    }

    /// The colour capsule, and only for a tool that puts colour on the picture.
    ///
    /// A drawing tool (line/arrow/highlight/text) shows ONE swatch — that
    /// tool's own colour, opening its style popover — because a stroke has a
    /// single colour. A box shows a fill over a border, the two tones it has.
    /// The bucket shows the Photoshop-style foreground/background pair it
    /// paints from.
    ///
    /// Everything else shows NOTHING, and takes no room doing it (the `if` is
    /// the same "takes no room" rule the grid chip is built on). The capsule
    /// used to fall through to the foreground/background pair for every other
    /// tool, so Select — which puts no colour anywhere — parked two swatches
    /// and a swap button in the scarcest strip in the app, setting a colour
    /// nothing was about to use. The colours themselves are remembered, not
    /// reset: they are the bucket's, they live in defaults, and picking up the
    /// bucket (G) brings them straight back.
    ///
    /// Which tools paint is `Tool.colorControl`, in PhotonzCore where it is
    /// tested and where a tool added later has to answer it.
    @ViewBuilder private var colorBar: some View {
        let control = editorState.activeTool.colorControl
        if control != .hidden {
            Group {
                switch control {
                case .fillAndBorder: shapeFillBorderPair
                case .toolColor: styleButton
                case .foregroundBackground: fillColorPair
                case .hidden: EmptyView()
                }
            }
            .buttonStyle(.borderless)
            .toolBarGroup("Color", padding: 12, isSection: isOneGlassBar)
        }
    }

    /// Fill (top-left) OVER border (bottom-right), Photoshop-style — the fill is
    /// primary because you reach for a box to fill an area. The fill swatch picks
    /// the interior color (or clears it for an outline); the border swatch opens
    /// the style popover (border color + width + corner radius).
    private var shapeFillBorderPair: some View {
        HStack(spacing: 6) {
            ZStack {
                shapeBorderSwatch
                    .frame(width: 29, height: 29, alignment: .bottomTrailing)
                shapeFillSwatch
                    .frame(width: 29, height: 29, alignment: .topLeading)
            }
        }
    }

    private var shapeFillSwatch: some View {
        Button { editorState.openColorWell = toolFillWellKey } label: {
            shapeSwatchLabel(paint: editorState.activeToolFillPaint)
        }
        .help(editorState.toolColorStyle(slot: .fill).map { "Fill color — using \($0.name)" }
              ?? "Fill color — the shape's interior. Uncheck Fill for an outline.")
        .playtestControl("Color", detail: Self.toolbarFillSwatchName, payload: {
            guard let paint = editorState.activeToolFillPaint else { return NSItemProvider() }
            return ColorDrag.itemProvider(paint: paint, source: toolFillWellKey,
                                          style: editorState.toolSavedColor(slot: .fill))
        })
        // A box with no inside carries nothing, and takes a colour by GAINING
        // an inside: dropping on the slash is the shortest way to say fill it.
        .colorSwatchDrag(key: toolFillWellKey, part: "\(shapeSwatchSubject)'s inside",
                         paint: { editorState.activeToolFillPaint },
                         style: { editorState.toolSavedColor(slot: .fill) },
                         welcomes: { editorState.toolStyleWelcome(slot: .fill, styleID: $0.id) },
                         acceptsGradient: ColorSlot.fill.acceptsGradient,
                         onDrop: { landing in
            if let brings = landing.brings {
                editorState.useToolColorStyle(slot: .fill, styleID: brings.id)
            } else {
                editorState.setAnnotationFillPaint(landing.paint)
            }
        })
        .popover(isPresented: editorState.colorWellBinding(toolFillWellKey), arrowEdge: .top) {
            let off = editorState.activeToolFillPaint == nil
            VStack(alignment: .leading, spacing: 14) {
                toolColorStyleRow(slot: .fill)
                // A checkbox enables the fill; the picker stays visible but
                // disabled (dimmed) when it's off, so it's clear what it controls.
                Toggle("Fill", isOn: Binding(
                    get: { !off },
                    set: { on in
                        // Switched on from nothing, the interior starts where
                        // the shape's own colour is — gradient and all, so a
                        // box armed with a ramp fills with the same ramp.
                        editorState.setAnnotationFillPaint(
                            on ? (editorState.activeToolFillPaint ?? activeToolPaint) : nil)
                    }))
                    .font(.callout)
                ColorPickerContent(editorState: editorState,
                                   paint: editorState.activeToolFillPaint ?? activeToolPaint,
                                   name: "Fill",
                                   slot: .fill,
                                   supportsOpacity: true,
                                   // The tool can be armed with a gradient, so
                                   // the type row is here for the same reason
                                   // it is on a selected shape's Fill row.
                                   supportsGradient: ColorSlot.fill.acceptsGradient,
                                   embedded: true) { editorState.setAnnotationFillPaint($0) }
                    .disabled(off)
                    .opacity(off ? 0.4 : 1)
            }
            .padding(16)
        }
    }

    private var shapeBorderSwatch: some View {
        Button { editorState.toggleColorWell(toolStyleWellKey) } label: {
            // Show the "none" slash when the box has no border.
            shapeSwatchLabel(paint: editedStrokeWidth > 0 ? activeToolPaint : nil)
        }
        .help(editorState.toolColorStyle(slot: .stroke).map { "Border color — using \($0.name)" }
              ?? "Border color, width, and corner radius")
        .playtestControl("Color", detail: Self.toolbarBorderSwatchName, payload: {
            guard editedStrokeWidth > 0 else { return NSItemProvider() }
            return ColorDrag.itemProvider(paint: activeToolPaint, source: toolStyleWellKey,
                                          style: editorState.toolSavedColor(slot: .stroke))
        })
        .colorSwatchDrag(key: toolStyleWellKey, part: "\(shapeSwatchSubject)'s border",
                         paint: { editedStrokeWidth > 0 ? activeToolPaint : nil },
                         style: { editorState.toolSavedColor(slot: .stroke) },
                         // A border that is OFF takes a colour by coming back
                         // on, which is already the whole story of that drop;
                         // it takes the colour and not the name, because
                         // turning it on and naming it are two steps and the
                         // ring can only promise one thing.
                         welcomes: { editedStrokeWidth > 0
                             ? editorState.toolStyleWelcome(slot: .stroke, styleID: $0.id)
                             : .neverWearsNames },
                         acceptsGradient: ColorSlot.stroke.acceptsGradient,
                         onDrop: { landing in
            // A border that is off comes back ON with the colour, in one step:
            // see `paintBorderTurningItOn`.
            if editedStrokeWidth == 0 {
                editorState.paintBorderTurningItOn(landing.paint)
            } else if let brings = landing.brings {
                editorState.useToolColorStyle(slot: .stroke, styleID: brings.id)
            } else {
                editorState.setAnnotationPaint(landing.paint)
            }
        })
        .popover(isPresented: editorState.colorWellBinding(toolStyleWellKey), arrowEdge: .top) {
            stylePopover
        }
    }

    /// What the swatch above is HOLDING, when it is holding a saved colour
    /// rather than just a colour: the palette mark and the name, and the way
    /// back out.
    ///
    /// The swatch alone cannot say this. Two shapes can be the same blue with
    /// only one of them following Accent, and the difference is the whole point
    /// of saving a colour, so the popover the swatch opens is where the name
    /// goes. The same mark and the same word Unlink the inspector's colour rows
    /// use, so the two places read as one idea.
    ///
    /// Picking a colour in the picker below lets go of the name, which is what
    /// picking a plain colour has always meant — and the row SAYS so the moment
    /// it happens, in the place the name was, because that is the one spot the
    /// eye is already on. It cannot be the canvas pill the other broken links
    /// use: the picker that caused it is open over the canvas and covers it.
    ///
    /// The way back is beside the sentence, because undo cannot do this one.
    /// What a tool holds is a preference rather than part of the picture, so a
    /// pull of the picker you did not mean was never in the history to step
    /// back over.
    /// What the TEXT TOOL is holding, when the next block it types comes from a
    /// saved style rather than from the menus under it.
    ///
    /// The same row the saved colours grew, for the same reason: the menus
    /// alone cannot say it. Two headings can be the same 32pt Georgia with only
    /// one of them following Heading, and the difference is the whole point of
    /// saving a style, so the popover the tool opens is where the name goes.
    ///
    /// Only while the popover is speaking for the TOOL. With a piece of text
    /// picked it speaks for that text, and the Style row in the dock is already
    /// saying what that text wears.
    @ViewBuilder private var toolTextStyleRow: some View {
        if editorState.activeTool == .text, selectedTextContent == nil,
           let style = editorState.armedTextStyle {
            HStack(spacing: 6) {
                Image(systemName: "textformat")
                    .foregroundStyle(.secondary)
                Text("Using \(style.name)")
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                Button("Unlink") { editorState.releaseArmedTextStyle() }
                    .buttonStyle(.link)
                    .font(.callout)
            }
            .help("New text follows the saved style \(style.name). "
                  + "Setting the font, size, weight or colour below lets go of it.")
        }
    }

    @ViewBuilder private func toolColorStyleRow(slot: ColorSlot) -> some View {
        if let style = editorState.toolColorStyle(slot: slot) {
            HStack(spacing: 6) {
                Image(systemName: "swatchpalette")
                    .foregroundStyle(.secondary)
                Text("Using \(style.name)")
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                Button("Unlink") { editorState.releaseToolColorStyle(slot: slot) }
                    .buttonStyle(.link)
                    .font(.callout)
            }
            .help("New shapes follow the saved color \(style.name). "
                  + "Picking a color below lets go of it.")
        } else if let letGo = editorState.letGoNotice(slot: slot) {
            HStack(spacing: 6) {
                Image(systemName: "swatchpalette")
                    .foregroundStyle(.secondary)
                Text(letGo.line)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                if editorState.canRearmToolColorStyle(letGo) {
                    Button("Put It Back") { editorState.rearmToolColorStyle(letGo) }
                        .buttonStyle(.link)
                        .font(.callout)
                }
            }
            .help("New shapes are this colour on their own now. "
                  + "Put It Back to follow \(letGo.name) again.")
            .transition(.opacity)
        }
    }

    /// A rounded-rect swatch; a nil paint shows the white-with-red-slash
    /// "none". It draws the PAINT rather than the one flat colour it stands
    /// for, because this little square is the only thing that says the tool in
    /// your hand is armed with a gradient before you draw with it.
    private func shapeSwatchLabel(paint: Paint?) -> some View {
        PaintFill(paint: paint ?? Paint(hex: "#FFFFFF"))
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .frame(width: 18, height: 18)
            .overlay {
                if paint == nil {
                    Path { p in
                        p.move(to: CGPoint(x: 2, y: 16))
                        p.addLine(to: CGPoint(x: 16, y: 2))
                    }
                    .stroke(Color.red, lineWidth: 1.5)
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.background, lineWidth: 1.5))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.primary.opacity(0.25), lineWidth: 1))
    }

    /// The Photoshop-style fill pair: foreground swatch top-left OVERLAPPING
    /// the background swatch bottom-right, swap arrows beside them (X). Each
    /// swatch opens the app's HSB/eyedropper picker.
    private var fillColorPair: some View {
        HStack(spacing: 6) {
            // Corner-aligned frames (not .offset, which is visual-only and
            // would leave the layout box as just the top swatch, hanging the
            // pair low-right of the capsule's center).
            ZStack {
                fillSwatch(hex: editorState.backgroundFillHex, isForeground: false)
                    .frame(width: 29, height: 29, alignment: .bottomTrailing)
                fillSwatch(hex: editorState.foregroundFillHex, isForeground: true)
                    .frame(width: 29, height: 29, alignment: .topLeading)
            }
            Button {
                editorState.swapFillColors()
            } label: {
                Image(systemName: "arrow.trianglehead.2.clockwise.rotate.90")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 16, height: 16)
            }
            // No shortcut here: X lives on `fillColorShortcuts`, which is in the
            // bar whatever tool is in hand. On this button it went away with
            // the capsule.
            .toolTip("Swap Fill Colors", key: "X")
        }
    }

    private func fillSwatch(hex: String, isForeground: Bool) -> some View {
        Button {
            if isForeground { isFgPickerShown = true } else { isBgPickerShown = true }
        } label: {
            RoundedRectangle(cornerRadius: 4)
                .fill(Color(hex: hex))
                .frame(width: 18, height: 18)
                .overlay(RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(.background, lineWidth: 1.5))
                .overlay(RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(.primary.opacity(0.25), lineWidth: 1))
        }
        .help(isForeground
              ? "Foreground fill: bucket and ⌥⌫ fill with this"
              : "Background fill: new canvas space and ⌫-cleared backgrounds use this")
        .playtestControl("Color", detail: isForeground ? "Foreground fill" : "Background fill",
                         payload: { ColorDrag.itemProvider(paint: Paint(hex: hex),
                                                           source: isForeground ? "fill.foreground"
                                                                                : "fill.background") })
        // The pair the bucket fills with is two more swatches on the same bar,
        // so it is carried the same way. Neither can hold a ramp, and the
        // swatch says so before a gradient lands on it flat.
        .colorSwatchDrag(key: isForeground ? "fill.foreground" : "fill.background",
                         part: isForeground ? "the foreground fill" : "the background fill",
                         paint: { Paint(hex: hex) },
                         onDrop: { landing in
            if isForeground { editorState.foregroundFillHex = landing.paint.hex }
            else { editorState.backgroundFillHex = landing.paint.hex }
            editorState.recordRecentColor(hex: landing.paint.hex)
        })
        .popover(isPresented: isForeground ? $isFgPickerShown : $isBgPickerShown,
                 arrowEdge: .top) {
            ColorPickerContent(editorState: editorState,
                                hex: hex,
                                name: isForeground ? "Foreground fill" : "Background fill",
                                slot: .fill,
                                onClose: { if isForeground { isFgPickerShown = false } else { isBgPickerShown = false } }) { newHex in
                if isForeground { editorState.foregroundFillHex = newHex }
                else { editorState.backgroundFillHex = newHex }
                editorState.recordRecentColor(hex: newHex)
            }
        }
    }

    static let zoomStops: [Double] = [0.25, 0.5, 1, 2, 4, 8]

    /// What the zoom readout says on a hover: both of the things a click on it
    /// can mean, since the second one has nothing else to announce it.
    static let zoomMenuHelp = "Choose a zoom level. Double click for actual size"

    /// Zoom: a log-scale slider plus a % readout that opens a stop menu.
    private var zoomBar: some View {
        HStack(spacing: 8) {
            // Zoom is shown in POINT terms (displayZoom), so 100% matches the
            // on-screen size even for Retina (pixelScale 2) screenshots.
            // On a cramped canvas the slider steps aside so the tools keep the
            // room: the percentage menu below still has every stop, Fit and
            // Actual Size, and ⌘0 / ⌘1 / pinch are untouched.
            if EditorChromeLayout.showsZoomSlider(canvasWidth: canvasContentWidth) {
                Slider(value: Binding(
                    get: { Double(log2(editorState.displayZoom)) },
                    set: { editorState.setDisplayZoom(CGFloat(pow(2, $0))) }),
                    in: -5...5)
                    .controlSize(.small)
                    .frame(width: barSpacing.zoomSliderWidth)
                    .help("Zoom")
                    .zoomSliderProbe()
            }
            Menu {
                ForEach(Self.zoomStops, id: \.self) { stop in
                    Button(stop.formatted(.percent.precision(.fractionLength(0)))) {
                        editorState.setDisplayZoom(CGFloat(stop))
                    }
                }
                Divider()
                Button("Fit") { editorState.zoomToFit() }
                    .keyboardShortcut("0", modifiers: .command)
                Button("Actual Size") { editorState.zoomToActualSize() }
                    .keyboardShortcut("1", modifiers: .command)
            } label: {
                Text(Double(editorState.displayZoom).formatted(.percent.precision(.fractionLength(0))))
                    .font(.callout.monospacedDigit())
                    .frame(width: 46)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            // The one menu outside the dock that a panel readout lists, so it
            // says its words the same way the dock's do.
            .panelHelp(Self.zoomMenuHelp)
            // Double clicking the number goes back to a hundred percent, which
            // is what a person reaches for when the picture has wandered off
            // its real size. It has to be a lid over the menu rather than a
            // gesture on it: a menu opens on the press and owns every event
            // after that, so the second click would land inside the menu.
            // `ZoomReadoutClickLid` explains the wait that buys.
            .overlay {
                ZoomReadoutClickLid(isLive: editorState.hasDocument) {
                    editorState.zoomToActualSize()
                }
            }
            .playtestControl("Zoom level", detail: "Tool bar")
        }
        .toolBarGroup("Zoom", padding: 14, isSection: isOneGlassBar)
        .disabled(!editorState.hasDocument)
    }

    /// Wand tolerance: how far a color may drift (0–255 Euclidean RGBA) and
    /// still join the flood. Applies to the next wand click.
    ///
    /// Laid out along the bar when the picture is wide enough to hold it, and
    /// otherwise collapsed to a chip that shows the live value and opens the
    /// same control in a popover — see `EditorChromeLayout.showsFullToolOptions`
    /// for why (176pt of bar that the overflow loop cannot shed, which pushed
    /// both ends of the capsule outside a 435pt picture).
    @ViewBuilder private var wandOptions: some View {
        if EditorChromeLayout.showsFullToolOptions(canvasWidth: canvasContentWidth) {
            wandToleranceControl
                .help("Wand tolerance: how similar a color must be to join the selection")
        } else {
            compactWandOptions
        }
    }

    /// The label, slider and readout, at their natural size. Used inline on a
    /// roomy canvas and inside the chip's popover on a cramped one, so the
    /// control itself never changes — only where it is drawn.
    private var wandToleranceControl: some View {
        HStack(spacing: 6) {
            Text("Tolerance")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize()
            Slider(value: Binding(get: { editorState.wandTolerance },
                                  set: { editorState.wandTolerance = $0.rounded() }),
                   in: 0...128)
                .controlSize(.small)
                .frame(width: 80)
            Text("\(Int(editorState.wandTolerance))")
                .font(.system(.caption, design: .monospaced))
                .frame(width: 22, alignment: .trailing)
        }
    }

    /// The cramped-canvas form: "Tol" plus the live number, opening the full
    /// slider in a popover.
    ///
    /// It wears a chevron because without one the pair reads as a readout
    /// rather than something to click — and a chevron is the affordance this
    /// bar already uses for a value you press to change it (the zoom
    /// percentage, the selection group's tool list). The number sits in a
    /// fixed-width frame so dragging the slider from 8 to 128 cannot change the
    /// chip's width and reflow the bar underneath the popover you are dragging
    /// in.
    private var compactWandOptions: some View {
        Button {
            isWandToleranceShown = true
        } label: {
            HStack(spacing: 4) {
                Text("Tol")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("\(Int(editorState.wandTolerance))")
                    // Weight and color match the crop chip's ratio beside it:
                    // both are live values you press, not dimmed captions. The
                    // clear background is load-bearing — a bare Text in a
                    // borderless button's label is drawn as an NSButton title,
                    // which ignores foregroundStyle and comes out gray; giving
                    // it a background puts it back on SwiftUI's own drawing
                    // path, where the color sticks. Monospaced digits carry the
                    // same advance width at every weight, so medium costs no
                    // width and the 22pt frame still holds three digits.
                    .font(.system(.caption, design: .monospaced).weight(.medium))
                    .foregroundStyle(Color.primary)
                    .frame(width: 22, alignment: .trailing)
                    .background(Color.clear)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .fixedSize()
            .frame(height: 28)
            .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .fixedSize()
        .help("Wand tolerance: how similar a color must be to join the selection")
        .popover(isPresented: $isWandToleranceShown, arrowEdge: .top) {
            wandToleranceControl
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
        }
    }

    /// The Measure tool's button, which owns its own modes (D15). Distance,
    /// Size, Gap and (when its flag is on) Alignment used to sit beside it as
    /// four labelled chips plus a Snap menu and a Show menu, six controls that
    /// grew the bar the moment you picked the tool up. Now the button wears the
    /// live mode's glyph, press-and-hold lists the modes, I cycles them, and
    /// Snap and Show have moved to the Measure Tool section of the inspector,
    /// where settings belong.
    /// Component insert, in the component violet the mock draws it in
    /// (`ui-entry-wt.html`, `tComp`). In hand it goes white on the accent
    /// circle like every other tool, because violet on the accent is a colour
    /// on a colour.
    private var componentToolButton: some View {
        let inHand = barLights(.component)
        return toolButton(.component, help: Tool.component.barTitle) {
            Group {
                if inHand {
                    ComponentGlyphShape().fill(.foreground)
                } else {
                    ComponentGlyphShape().fill(ComponentGlyph.color)
                }
            }
            .frame(width: 15, height: 15)
        }
    }

    private var measureToolButton: some View {
        @Bindable var state = editorState
        let modes = Experiments.shared.measureModesEnabled
            ? MeasureToolMode.available(alignmentEnabled: Experiments.shared.measureAlignEnabled)
            : [.distance]
        return ToolModeButton(
            toolTitle: "Measure",
            key: Tool.measure.keyEquivalent,
            showsKey: barTeachesKey(of: .measure),
            isActive: barLights(.measure),
            modes: modes.map {
                ToolMode(mode: $0, title: $0.title, symbol: $0.symbol, help: $0.help,
                         toolTipDetail: $0.toolTipDetail)
            },
            selection: $state.measureToolMode,
            namespace: toolbarNamespace,
            activate: { pickFromBar(.measure) },
            pressedKey: {
                // Read the tool live: I picks Measure up, and once it is in hand
                // the same key walks the modes.
                guard editorState.activeTool == .measure,
                      Experiments.shared.measureModesEnabled else {
                    pickFromBar(.measure)
                    return
                }
                editorState.measureToolMode = editorState.measureToolMode
                    .cycled(alignmentEnabled: Experiments.shared.measureAlignEnabled)
            })
            // Measure's button is a mode button, so the shared tool button
            // funnel never reaches it: name it here (`TutorialAnchorRegistry`).
            .tutorialAnchor(.tool(.measure))
    }

    /// The Crop tool's button, which owns its aspect locks (D15). Free, 1:1,
    /// 4:3 and 16:9 used to sit beside it as four chips (plus a checkmark and a
    /// cross), 207pt of bar that appeared the moment you picked the tool up.
    /// The lock is a mode by D15's test — it changes what a drag does — so the
    /// button wears its glyph and press-and-hold lists the four.
    ///
    /// Unlike Measure, C does NOT cycle: switching lock refits the rect, so a
    /// second press of the tool's key would silently reshape a crop you just
    /// dragged. Picking a lock stays a deliberate choice.
    ///
    /// With the flag off this is the plain crop button and the chips are back
    /// in the bar, which is what Current ships.
    @ViewBuilder private var cropToolButton: some View {
        if Experiments.shared.toolOptionsEnabled {
            if boundsSlotMember == .trim {
                trimSlotButton
            } else {
                cropSlotButton
            }
        } else {
            toolButton(.crop, "crop", "Crop")
        }
    }

    /// The member Crop's slot is wearing: the one you used last, out of the
    /// ones this document can use. In a screenshot that is always Crop
    /// (`ToolGroup.bounds`).
    private var boundsSlotMember: Tool {
        let offered = editorState.boundsToolsOffered
        let remembered = editorState.lastTool(in: .bounds)
        return offered.contains(remembered) ? remembered : .crop
    }

    /// Crop and Trim, as the rows at the head of the slot's list. Empty in a
    /// document with no duration, which is what keeps that document's bar
    /// exactly as it was.
    private var boundsSiblings: [ToolCommand] {
        guard editorState.offersTrim else { return [] }
        return ToolGroup.bounds.tools(offered: editorState.boundsToolsOffered).map { tool in
            ToolCommand(title: tool.barTitle, symbol: tool.barSymbol,
                        isOn: editorState.activeTool == tool) {
                editorState.setTool(tool)
            }
        }
    }

    /// C, live: it hands you the member you used last, and swaps when one of
    /// the pair is already in hand.
    private func pickBoundsTool() {
        guard let tool = ToolGroup.bounds.tool(forKey: "c", active: editorState.activeTool,
                                               remembered: editorState.lastTool(in: .bounds),
                                               offered: editorState.boundsToolsOffered)
        else { return }
        editorState.setTool(tool)
    }

    private var cropSlotButton: some View {
        ToolModeButton(
            toolTitle: "Crop",
            key: Tool.crop.keyEquivalent,
            isActive: editorState.activeTool == .crop,
            modes: CropAspect.allCases.map {
                ToolMode(mode: $0, title: $0.label, symbol: $0.symbol, help: $0.help)
            },
            selection: Binding(get: { editorState.cropAspect },
                               set: { editorState.setCropAspect($0) }),
            namespace: toolbarNamespace,
            activate: { editorState.setTool(.crop) },
            keyCycles: false,
            command: Experiments.shared.toolGroupsEnabled ? resizeCommand : nil,
            siblings: boundsSiblings,
            pressedKey: { pickBoundsTool() })
        .tutorialAnchor(.tool(.crop))
    }

    /// The same slot, wearing Trim. One mode, because a trim has no settings
    /// beyond its two handles: what would be the mode list is the family list,
    /// with Resize Image still at its foot.
    private var trimSlotButton: some View {
        ToolModeButton(
            toolTitle: "Trim",
            key: Tool.trim.keyEquivalent,
            isActive: editorState.activeTool == .trim,
            modes: [ToolMode(mode: TrimSlotMode.trim, title: "Trim", symbol: Tool.trim.barSymbol,
                             help: "Keep part of a recording (C)")],
            selection: .constant(TrimSlotMode.trim),
            namespace: toolbarNamespace,
            activate: { editorState.setTool(.trim) },
            keyCycles: false,
            command: Experiments.shared.toolGroupsEnabled ? resizeCommand : nil,
            siblings: boundsSiblings,
            pressedKey: { pickBoundsTool() })
        .tutorialAnchor(.tool(.trim))
    }

    /// Crop's two actions while a crop is live. A mode belongs in the tool
    /// button and a setting in the inspector (D15), but Apply and Cancel are
    /// neither: they are the actions that END a modal state, so they sit on the
    /// canvas the state has taken over, floating just clear of the tool bar,
    /// and they leave with the crop. Words, not glyphs — a checkmark at the far
    /// end of an 1100pt bar was never the thing a first-timer reached for.
    private var cropActionBar: some View {
        HStack(spacing: 10) {
            Button("Cancel") { editorState.cancelCrop() }
                .help("Cancel the crop (⎋)")
            Button("Crop") { editorState.commitCrop() }
                .keyboardShortcut(.return, modifiers: [])
                .buttonStyle(.activeProminent)
                .help("Apply the crop (⏎)")
        }
        .controlSize(.large)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .capsule)
        // Placed by `CanvasFootStack`: clear of the floating tool bar, of the
        // tool settings capsule when one is up, and of the captions.
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    /// Crop's Cancel · Crop capsule is up.
    private var showsCropActionBar: Bool {
        Experiments.shared.toolOptionsEnabled && editorState.activeTool == .crop
            && editorState.cropRect != nil
    }

    /// What ends a trim: the same glass capsule Crop uses, in the same place,
    /// with the same two keys behind it (`docs/design/video-surface.md` §10.2).
    ///
    /// Three numbers, then Reset, then Cancel and the verb. Reset earns its
    /// place here and not in Crop's because a trim is cumulative — the clip
    /// may already have been trimmed, and Reset means give me the whole
    /// recording back — so it is a quiet button in the settings half rather
    /// than a third action beside the other two. There is no Done: the primary
    /// button says what pressing it does.
    @ViewBuilder private var trimActionBar: some View {
        HStack(spacing: 10) {
            if editorState.trimNeedsAClip {
                // Next says nothing here: an empty state is empty or one short
                // label, never an errand (`next-notices-say-what-happened`).
                if !Experiments.shared.noticesSayWhatHappenedEnabled {
                    Text("Pick a clip to trim")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(editorState.trimReadout)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .playtestField("Trim readout")
                Button("Reset") { editorState.resetTrimSelection() }
                    .disabled(!editorState.canResetTrim)
                    .help("Put the whole recording back")
                Divider().frame(height: 18)
                Button("Cancel") { editorState.cancelTrim() }
                    .help("Cancel the trim (⎋)")
                Button("Trim") { editorState.commitTrim() }
                    .keyboardShortcut(.return, modifiers: [])
                    .buttonStyle(.activeProminent)
                    .help("Keep what is between the handles (⏎)")
            }
        }
        .controlSize(.large)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .capsule)
        // Placed by `CanvasFootStack`, with the crop capsule's rules.
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    /// Aspect locks plus apply/cancel, shown while the crop tool is active.
    ///
    /// Laid out along the bar when the picture is wide enough to hold them, and
    /// otherwise collapsed so the four locks become one chip — see
    /// `EditorChromeLayout.showsFullCropOptions` for why (231pt of bar that the
    /// overflow loop cannot shed, which left 51pt of capsule hanging off each
    /// end of a 435pt picture, with clicks near either edge landing on controls
    /// that were only half drawn).
    ///
    /// Apply and cancel stay in the bar at both widths. They are the two things
    /// you reach for to finish a crop, and the compacted bar has room for them.
    @ViewBuilder private var cropOptions: some View {
        if EditorChromeLayout.showsFullCropOptions(canvasWidth: canvasContentWidth) {
            HStack(spacing: 6) {
                cropAspectLocks
                cropCommitButtons
            }
        } else {
            compactCropOptions
        }
    }

    /// The four locks as chips, at their natural size. Used inline on a roomy
    /// canvas and inside the chip's popover on a cramped one, so the control
    /// itself never changes — only where it is drawn.
    private var cropAspectLocks: some View {
        ForEach(CropAspect.allCases, id: \.self) { aspect in
            let isActive = editorState.cropAspect == aspect
            Button {
                editorState.setCropAspect(aspect)
                // A lock is a one-shot choice, unlike the wand's slider, so the
                // popover gets out of the way the moment you make it.
                isCropAspectShown = false
            } label: {
                Text(aspect.label)
                    .font(.caption.weight(.medium))
                    .fixedSize()
                    .foregroundStyle(isActive ? Color.white : Color.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background {
                        if isActive {
                            Capsule().fill(Color.accentColor)
                        }
                    }
            }
            .help("Lock aspect to \(aspect.label)")
        }
    }

    /// Apply and cancel, the pair that ends the crop.
    private var cropCommitButtons: some View {
        Group {
            Button {
                editorState.commitCrop()
            } label: {
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 24, height: 24)
            }
            .keyboardShortcut(.return, modifiers: [])
            .help("Apply Crop (⏎)")
            Button {
                editorState.cancelCrop()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 24, height: 24)
            }
            .help("Cancel Crop (⎋)")
        }
    }

    /// The cramped-canvas form: the live lock plus a chevron, opening the same
    /// four locks in a popover, then apply and cancel as before.
    ///
    /// The chevron is the affordance this bar already uses for a value you
    /// press to change it (the zoom percentage, the wand's Tolerance chip). A
    /// menu would have been the closer match to the zoom capsule, but a
    /// borderless menu sizes itself to its own title and ignores a fixed-width
    /// label, so the bar shifted 8pt every time the lock changed; the chip pins
    /// the label in a fixed frame, so switching from Free to 16:9 cannot reflow
    /// the bar. No glyph beside the label, for the same reason the four chips
    /// had to go: it costs 18pt, and 18pt is the difference between the bar
    /// fitting inside the picture and not.
    private var compactCropOptions: some View {
        HStack(spacing: 6) {
            Button {
                isCropAspectShown = true
            } label: {
                HStack(spacing: 4) {
                    Text(editorState.cropAspect.label)
                        .font(.caption.weight(.medium))
                        // Primary, not the borderless button's tint: this is a
                        // live value you can press, the same as the zoom
                        // percentage beside it, not a dimmed caption. The clear
                        // background is load-bearing: a bare Text in a
                        // borderless button's label is drawn as an NSButton
                        // title, which ignores foregroundStyle and comes out
                        // gray; giving it a background puts it back on
                        // SwiftUI's own drawing path, where the color sticks.
                        .foregroundStyle(Color.primary)
                        .frame(width: 30, alignment: .leading)
                        .background(Color.clear)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .fixedSize()
                .frame(height: 28)
                .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .fixedSize()
            .help("Crop aspect: \(editorState.cropAspect.label). Click to lock the crop to a ratio.")
            .popover(isPresented: $isCropAspectShown, arrowEdge: .top) {
                HStack(spacing: 6) { cropAspectLocks }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
            }
            cropCommitButtons
        }
    }

    /// The annotation the popover is editing when one is selected (select
    /// tool); otherwise the popover sets defaults for the active tool.
    private var selectedAnnotation: AnnotationContent? {
        editorState.selectedAnnotationLayer?.annotation
    }

    /// The selected text layer's content when the popover should edit it
    /// (13.1), else nil. Routes the font/color controls to that layer.
    private var selectedTextContent: TextContent? {
        if case .text(let content)? = editorState.selectedTextLayer?.content { return content }
        return nil
    }

    /// Whether the popover shows the text controls: the text tool is active, or
    /// a placed text element is selected.
    private var showsTextControls: Bool {
        editorState.activeTool == .text || selectedTextContent != nil
    }

    /// The color the popover currently represents: the selected annotation's,
    /// the selected/edited text's, or what the active tool draws.
    ///
    /// A zoom callout is never one of them. This popover belongs to the TOOL
    /// in your hand, and the only tools that open it drop the layer selection
    /// when they are picked up, so a callout could not be showing here even
    /// when the code said it could. Its ring is the layer's own border and
    /// lives in the Color and Effects sections with every other layer's.
    private var activeToolColorHex: String {
        if let selected = selectedAnnotation {
            return selected.colorHex
        }
        if let text = selectedTextContent {
            return text.colorHex
        }
        if editorState.activeTool == .text {
            return editorState.textStyles.colorHex
        }
        return editorState.annotationStyles.colorHex(for: editorState.activeTool) ?? "#FF3B30" // non-annotation fallback
    }

    /// The same colour, gradient and all: what the tool in your hand is armed
    /// with, or what the selected object is painted with. A text block's ink is
    /// laid down glyph by glyph by a different path, so it comes back flat here
    /// and never sees the type row.
    private var activeToolPaint: Paint {
        if selectedTextContent != nil || editorState.activeTool == .text {
            return Paint(hex: activeToolColorHex)
        }
        if let selected = selectedAnnotation { return selected.paint }
        if let ink = editorState.penInkFromIcon { return ink }
        return editorState.annotationStyles.paint(for: editorState.activeTool)
            ?? Paint(hex: activeToolColorHex)
    }

    /// Whether the swatch the toolbar opens can be armed with a gradient: a
    /// ramp has to be something the slot can hold, or four tiles that quietly
    /// do nothing are worse than no tiles.
    ///
    /// Words' ink here is the text tool's, one flat colour for the next block
    /// typed; a ramp through picked words is the Color row's.
    private var toolColorAcceptsGradient: Bool { toolColorSlot != .text && toolColorSlot.acceptsGradient }

    /// Which of a layer's colours the toolbar's single swatch stands for.
    private var toolColorSlot: ColorSlot { showsTextControls ? .text : .stroke }

    /// Stroke width applies to stroke shapes only — highlight is a fill.
    private var showsStrokeWidthRow: Bool {
        if let selected = selectedAnnotation {
            return selected.shape != .highlight
        }
        return editorState.activeTool.usesStrokeWidth
    }

    /// Rectangle/ellipse can have NO border (width 0, fill only); a line/arrow
    /// can't (it would vanish), so the toggle is box-only.
    private var showsBorderToggle: Bool {
        let shape = selectedAnnotation?.shape ?? editorState.activeTool.annotationShape
        return shape == .rectangle || shape == .ellipse
    }

    /// The number the Width row shows: a picked shape's own weight, or the
    /// weight the tool in hand would really draw at where it is being held.
    ///
    /// On a 24 pixel icon frame a line nobody has given a weight lands at 2 so
    /// it survives the icon (`IconStrokeWeight`), and this row used to go on
    /// saying 4 — a box you can type into saying one number and delivering
    /// another. It reads `startedStrokeWidth` now, which asks the same question
    /// the drawing asks.
    private var editedStrokeWidth: CGFloat {
        selectedAnnotation?.strokeWidth ?? editorState.startedStrokeWidth
    }

    /// The arrowhead-size row applies to arrows only.
    private var showsArrowheadRow: Bool {
        if let selected = selectedAnnotation { return selected.shape == .arrow }
        return editorState.activeTool == .arrow
    }

    private var editedArrowheadScale: CGFloat {
        selectedAnnotation?.arrowheadScale ?? editorState.annotationStyles.arrowheadScale(for: editorState.activeTool)
    }

    /// How the picked arrow is drawn, or how the next one will be.
    private var editedArrowStyle: ArrowStyle {
        guard Experiments.shared.arrowStylesEnabled else { return .clean }
        return selectedAnnotation?.arrowStyle
            ?? editorState.annotationStyles.arrowStyle(forShape: .arrow)
    }

    /// What the picked arrow ends in, or what the next one will.
    private var editedArrowheadStyle: ArrowheadStyle {
        selectedAnnotation?.arrowheadStyle
            ?? editorState.annotationStyles.arrowheadStyle(forShape: .arrow)
    }

    /// Swatch showing the active tool's color; opens the style popover.
    ///
    /// When the tool is holding a SAVED colour the palette mark appears BESIDE
    /// the swatch, because two identical greens where only one follows Accent
    /// look exactly alike and the shape is drawn long before you would think to
    /// open the popover. Beside rather than on top: a mark laid over a 16pt
    /// circle covers the one thing the circle is there to show, and at that size
    /// it read as a smudge rather than as a mark. The name itself is one click
    /// away, inside.
    private var styleButton: some View {
        let heldStyle = editorState.toolColorStyle(slot: toolColorSlot)
        // The text tool holds a whole TEXT style rather than a colour, and the
        // swatch has the same nothing to say about it: 32pt Georgia typed by
        // hand and 32pt Georgia following Heading look alike until one of them
        // is edited. Only ever one of the two, because a tool that draws no
        // shape can hold no saved colour.
        let heldText = editorState.activeTool == .text ? editorState.armedTextStyle : nil
        let heldName = heldStyle?.name ?? heldText?.name
        return Button {
            editorState.toggleColorWell(toolStyleWellKey)
        } label: {
            HStack(spacing: 3) {
                PaintFill(paint: activeToolPaint)
                    .clipShape(Circle())
                    .frame(width: 16, height: 16)
                    .overlay(Circle().strokeBorder(.primary.opacity(0.25), lineWidth: 1))
                if heldName != nil {
                    Image(systemName: heldStyle != nil ? "swatchpalette" : "textformat")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: heldName == nil ? 28 : 42, height: 28)
        }
        .toolTip(heldName.map { "Using \($0)" } ?? styleButtonTip, key: "S")
        .keyboardShortcut("s", modifiers: [])
        // The bar's swatch answers to the same word every swatch in the panel
        // does, told apart by where it lives rather than by a row it does not
        // have, so a walk can carry a colour off the bar as well as onto it.
        .playtestControl("Color", detail: Self.toolbarSwatchName, payload: {
            ColorDrag.itemProvider(paint: activeToolPaint, source: toolStyleWellKey,
                                   style: editorState.toolSavedColor(slot: toolColorSlot))
        })
        // The colour the next shape comes out in is the one on screen most, so
        // it is a handle like every swatch in the panel: pull it onto a shape's
        // row to paint with it, or drop a saved colour here to draw in it next.
        .colorSwatchDrag(key: toolStyleWellKey, part: toolSwatchSubject,
                         paint: { activeToolPaint },
                         style: { heldStyle.map { editorState.savedColor($0) } },
                         welcomes: {
                             editorState.toolStyleWelcome(slot: toolColorSlot, styleID: $0.id)
                         },
                         acceptsGradient: toolColorAcceptsGradient,
                         // The one swatch in the app that is a circle.
                         ringCornerRadius: 17,
                         onDrop: { landing in
            // A saved colour let go of here arms the tool with the NAME, so
            // the next shape comes out wearing it and still follows it the day
            // the colour behind the name is edited.
            if let brings = landing.brings {
                editorState.useToolColorStyle(slot: toolColorSlot, styleID: brings.id)
            } else {
                applyPaint(landing.paint)
            }
        })
        .popover(isPresented: editorState.colorWellBinding(toolStyleWellKey), arrowEdge: .top) {
            stylePopover
        }
    }

    /// What the one swatch says it is for, when it is not holding a name.
    ///
    /// Each tool names the thing it is about to draw, because that is what the
    /// swatch decides. The Pen draws a PATH rather than an annotation: its
    /// popover holds the colour that path comes out in, inside and edge alike,
    /// and the weight its line comes out at.
    ///
    /// It said "Path Color" while colour was genuinely all that was behind it.
    /// A tip that names only the colour is a tip that says the Width is not
    /// there, and behind a swatch there is nothing else to go on, so the tip
    /// widened the moment the row did.
    private var styleButtonTip: String {
        switch editorState.activeTool {
        case .text: "Text Style"
        case .pen: "Path Style"
        case .brush: "Brush Style"
        default: "Annotation Style"
        }
    }

    /// What the bar's swatches answer to in a walk. They are all called Color,
    /// the way the panel's are; what tells them apart is that they live on the
    /// bar rather than on a row.
    static let toolbarSwatchName = "Toolbar"
    static let toolbarFillSwatchName = "Toolbar fill"
    static let toolbarBorderSwatchName = "Toolbar border"

    /// What the bar's swatches stand for, in words, because they have no row
    /// to be named after. It is the sentence a colour held over one of them
    /// says, so it has to be the truth: the bar only ever wears these swatches
    /// while a DRAWING tool is in hand, and what they decide is what the next
    /// thing drawn comes out as. (Picking a shape means the select tool, and
    /// the select tool puts the bucket's pair here instead.)
    private var toolSwatchSubject: String {
        editorState.activeTool == .text ? "the text you type next" : shapeSwatchSubject
    }

    private var shapeSwatchSubject: String { "the next shape" }

    private var stylePopover: some View {
        let borderOff = showsBorderToggle && editedStrokeWidth <= 0
        return VStack(alignment: .leading, spacing: 14) {
            // For boxes, a "Border" CHECKBOX enables/disables the border. The
            // color + width below stay VISIBLE but disabled (dimmed) when it's
            // off, so it's obvious what the checkbox controls.
            if showsBorderToggle {
                Toggle("Border", isOn: Binding(
                    get: { editedStrokeWidth > 0 },
                    set: { on in
                        editorState.setAnnotationStrokeWidth(on ? AnnotationContent.defaultStrokeWidth : 0)
                    }))
                    .font(.callout)
            }
            VStack(alignment: .leading, spacing: 14) {
                toolTextStyleRow
                toolColorStyleRow(slot: toolColorSlot)
                // One consistent color control everywhere: the same picker
                // this row opens is the one every other color row opens.
                ColorPickerContent(editorState: editorState,
                                   paint: activeToolPaint,
                                   name: showsTextControls ? "Text" : "Color",
                                   slot: toolColorSlot,
                                   supportsOpacity: true,
                                   supportsGradient: toolColorAcceptsGradient,
                                   embedded: true) { applyPaint($0) }
                if showsTextControls {
                    fontPicker
                } else if showsStrokeWidthRow {
                    strokeWidthSlider
                }
                if showsArrowheadRow {
                    // How the arrow is drawn comes first: a hand-made one draws
                    // its own head, so it is not asked what it ends in.
                    if Experiments.shared.arrowStylesEnabled { arrowStyleRow }
                    if Experiments.shared.chipStylesEnabled, Experiments.shared.arrowCaptionsEnabled {
                        chipStyleRows
                    }
                    if !editedArrowStyle.drawsOwnInk { arrowheadStyleRow }
                    // An arrow that ends in nothing has no head to size.
                    if editedArrowStyle.drawsOwnInk || editedArrowheadStyle != .plain {
                        arrowheadSizeSlider
                    }
                }
            }
            .disabled(borderOff)
            .opacity(borderOff ? 0.4 : 1)
        }
        .padding(16)
        .buttonStyle(.plain)
        // The system popover chrome is already glass on macOS 26. Drawing our
        // own glass rect inside a cleared presentation background left a light
        // halo (the popover bezel) around the inner rect — let the system
        // material carry the surface instead.
    }

    // A callout's Magnification and Shape used to sit here, under a popover a
    // picked callout can never open. They are the Zoom Callout section in the
    // dock now (`CalloutInspector`), beside the Color and Effects rows that
    // paint its ring.

    /// Font family / size / weight menus. Drives the new-text defaults for the
    /// text tool, or the selected text element's face/size/weight (13.1) — the
    /// pickers reflect that element so the panel edits what's on screen.
    private var fontPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Font", selection: Binding(
                get: { selectedTextContent?.fontName ?? editorState.textStyles.fontName },
                set: { editorState.setTextFont($0) })) {
                ForEach(fontMenuFamilies, id: \.self) { name in
                    Text(name).tag(name)
                }
            }
            HStack(spacing: 10) {
                Picker("Size", selection: Binding(
                    get: { selectedTextContent?.fontSize ?? editorState.textStyles.fontSize },
                    set: { editorState.setTextFontSize($0) })) {
                    ForEach(fontMenuSizes, id: \.self) { size in
                        // Padded out to three digits like the dock's Size menu,
                        // so a size carried in by an opened document cannot
                        // stretch the box and shove Weight along the row.
                        Text(TextStyles.sizeTitle(size)).tag(size)
                    }
                }
                Picker("Weight", selection: Binding(
                    get: { selectedTextContent?.weight ?? editorState.textStyles.weight },
                    set: { editorState.setTextWeight($0) })) {
                    ForEach(TextWeight.allCases, id: \.self) { weight in
                        Text(weight.rawValue.capitalized).tag(weight)
                    }
                }
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .frame(width: 220)
    }

    /// Font families for the picker, including the selected element's family if
    /// it isn't one of the curated defaults (so its current value stays valid).
    private var fontMenuFamilies: [String] {
        TextStyles.fontOptions(picked: selectedTextContent.map { [$0.fontName] } ?? [],
                               offering: Experiments.shared.fontFamilies)
    }

    /// Sizes for the picker, including the selected element's size if it isn't a
    /// preset (so a custom size from a re-measure still selects correctly).
    private var fontMenuSizes: [CGFloat] {
        guard let size = selectedTextContent?.fontSize, !TextStyles.fontSizes.contains(size) else {
            return TextStyles.fontSizes
        }
        return (TextStyles.fontSizes + [size]).sorted()
    }

    /// Where a pick from the toolbar's one colour row lands: the
    /// active/selected text, or the active annotation. Every path records the
    /// shared recents list (13.2). A shape takes the whole paint, so a gradient
    /// arms the tool; a text block's ink takes the flat colour it can draw,
    /// which is why it was not offered the type row in the first place.
    private func applyPaint(_ paint: Paint) {
        if showsTextControls {
            editorState.setTextColor(paint.hex)
        } else {
            editorState.setAnnotationPaint(paint)
        }
    }

    /// Stroke width slider with a live numeric readout. Drag previews without
    /// recording undo; release commits one step.
    private var strokeWidthSlider: some View {
        let value = strokeWidthDraft ?? editedStrokeWidth
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Label("Width", systemImage: "lineweight").labelStyle(.titleOnly)
                Spacer()
                // A fraction where there are icons: an outline set to the set's
                // 1.75 arms the tool at it, and this row must not call that 2.
                let fractions = Experiments.shared.iconFramesEnabled
                let lengths = editorState.lengthUnit
                SliderReadout(
                    typing: fractions ? lengths.lineWidth : .points, label: "Width", value: value,
                    isMixed: false,
                    range: lengths.strokeWidthRange,
                    // The tool's own Width, not a layer's, so there is one
                    // thing for it to speak for however the selection moves.
                    identity: "tool-stroke-width",
                    // A typed width is ONE undo step, the same as letting go
                    // of the knob is.
                    land: { editorState.setAnnotationStrokeWidth(
                        fractions ? lengths.typedLength($0) : $0.rounded()) })
            }
            .font(.callout)
            Slider(value: Binding(
                get: { strokeWidthDraft ?? editedStrokeWidth },
                set: { v in
                    strokeWidthDraft = v
                    editorState.previewAnnotationRestyle(strokeWidth: editorState.lengthUnit.pulled(v))
                }
            ), in: editorState.lengthUnit.strokeWidthRange, onEditingChanged: { editing in
                if !editing {
                    editorState.setAnnotationStrokeWidth(
                        (strokeWidthDraft ?? editedStrokeWidth).rounded())
                    strokeWidthDraft = nil
                }
            })
        }
        .frame(width: 220)
    }

    /// How the arrow is drawn, as five picture tiles (`ArrowStyleTiles`).
    private var arrowStyleRow: some View {
        // As wide as the colour picker above it rather than the 220 of a
        // slider row: three tiles across need it, or "Hand-drawn" is cut short.
        ArrowStyleTiles(selection: editedArrowStyle, labelFont: .callout,
                        ink: selectedAnnotation?.colorHex
                            ?? editorState.annotationStyles.content(for: .arrow)?.colorHex) {
            editorState.setAnnotationArrowStyle($0)
        }
            .frame(width: DesignedColorPicker.width)
    }

    /// The label chip the picked arrow wears, or the next one will, and its
    /// marker (`ChipStyleTiles`).
    private var chipStyleRows: some View {
        let style = selectedAnnotation?.shownChipStyle
            ?? editorState.annotationStyles.chipStyle(forShape: .arrow) ?? .standard
        let marker = selectedAnnotation?.chipMarker
            ?? editorState.annotationStyles.chipMarker(forShape: .arrow)
        let ink = selectedAnnotation?.colorHex
            ?? editorState.annotationStyles.content(for: .arrow)?.colorHex ?? "#FF3B30"
        return VStack(alignment: .leading, spacing: 10) {
            ChipStyleTiles(selection: style, ink: ink, labelFont: .callout) {
                editorState.setAnnotationChipStyle($0)
            }
            ChipMarkerPicker(selection: marker, labelFont: .callout) {
                editorState.setAnnotationChipMarker($0)
            }
            MarkSizeRow(selection: selectedAnnotation.map(\.markSize) ?? editorState.annotationToolMarkSize,
                        labelFont: .callout, field: "Arrow Tool Size") {
                editorState.setAnnotationMarkSize($0)
            }
        }
        .frame(width: DesignedColorPicker.width)
    }

    /// The five endings an arrow can wear, as pictures. Sits above the size
    /// slider because you choose WHAT the arrow ends in before choosing how big
    /// that is, and because a plain ending takes the size row away entirely.
    private var arrowheadStyleRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label("Ending", systemImage: "arrowshape.right").labelStyle(.titleOnly)
                Spacer()
                Text(editedArrowheadStyle.title).foregroundStyle(.secondary)
            }
            .font(.callout)
            ArrowheadStylePicker(selection: editedArrowheadStyle, isMixed: false) {
                editorState.setAnnotationArrowheadStyle($0)
            }
        }
        .frame(width: 220)
    }

    /// Arrowhead size slider (multiplier) with a small/large triangle on each end.
    private var arrowheadSizeSlider: some View {
        let value = arrowheadScaleDraft ?? editedArrowheadScale
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Label("Arrowhead", systemImage: "arrowshape.right.fill").labelStyle(.titleOnly)
                Spacer()
                // Typed, like the Width above it. Adding a box to Width alone
                // left this the one number in a popover of boxes that could
                // still only be nudged, which is the very thing the boxes were
                // added to stop.
                SliderReadout(
                    typing: .times, label: "Arrowhead", value: value,
                    isMixed: false,
                    range: AnnotationStyles.arrowheadScaleRange,
                    identity: "tool-arrowhead-scale",
                    land: { editorState.setAnnotationArrowheadScale($0) })
            }
            .font(.callout)
            HStack(spacing: 8) {
                Image(systemName: "arrowtriangle.right.fill").font(.system(size: 8)).foregroundStyle(.secondary)
                Slider(value: Binding(
                    get: { arrowheadScaleDraft ?? editedArrowheadScale },
                    set: { v in
                        arrowheadScaleDraft = v
                        editorState.previewAnnotationRestyle(arrowheadScale: v)
                    }
                ), in: AnnotationStyles.arrowheadScaleRange, onEditingChanged: { editing in
                    if !editing {
                        editorState.setAnnotationArrowheadScale(arrowheadScaleDraft ?? editedArrowheadScale)
                        arrowheadScaleDraft = nil
                    }
                })
                Image(systemName: "arrowtriangle.right.fill").font(.system(size: 15)).foregroundStyle(.secondary)
            }
        }
        .frame(width: 220)
    }

    /// The how-to line under a tool's name in its tip, for the tools whose
    /// standing pill it replaces (Next, `next-notices-say-what-happened`).
    private func toolTipDetail(for tool: Tool) -> String? {
        guard Experiments.shared.noticesSayWhatHappenedEnabled else { return nil }
        switch tool {
        case .pen: return PenSession.toolTipDetail
        default: return nil
        }
    }

    private func toolButton(_ tool: Tool, _ symbol: String, _ help: String) -> some View {
        toolButton(tool, help: help) {
            Image(systemName: symbol).font(.system(size: 15, weight: .medium))
        }
    }

    /// The key is never passed in: it comes from `Tool.barKey`, so the
    /// letter this button fires on and the letter its tooltip prints are the
    /// same fact read twice. Hand-written literals here are how the redline
    /// surface ended up teaching P for the Arrow while the Pen owns P
    /// everywhere else.
    private func toolButton(_ tool: Tool, help: String,
                            modifiers: EventModifiers = [],
                            @ViewBuilder icon: () -> some View) -> some View {
        let isActive = barLights(tool)
        let shiftHint = modifiers.contains(.shift) ? "⇧" : ""
        let keyLabel = barTeachesKey(of: tool) ? tool.barKeyHint.map { "\(shiftHint)\($0)" } : nil
        let keyHint = keyLabel.map { " (\($0))" } ?? ""
        let key = tool.keyEquivalent
        return Button {
            pickFromBar(tool)
        } label: {
            icon()
        }
        // The shared icon-button language: hover fill, pressed shrink, and the
        // accent circle while this is the tool in hand.
        .buttonStyle(.tool(isActive: isActive, in: toolbarNamespace))
        // Tools are sticky (17.12), so no double-click-to-lock is needed.
        .toolTip(help, key: keyLabel, detail: toolTipDetail(for: tool),
                 fallback: "\(help)\(keyHint)")
        .accessibilityLabel(help)
        // Every tool button is named for a tutorial here, once, off the tool
        // itself. Renaming the button's words cannot reach the name a guide
        // points at (`TutorialAnchorRegistry`).
        .tutorialAnchor(.tool(tool))
        .keyboardShortcut(key.map { KeyboardShortcut($0, modifiers: modifiers) })
    }

    /// The three region-selection tools share ONE toolbar slot (Photoshop-style):
    /// rectangle select, ellipse select, and the magic wand. The button shows
    /// (and a click activates) the last-used one, the chevron menu switches it,
    /// M picks the remembered one, ⇧M cycles, W jumps to the wand. Keeps the bar
    /// uncrowded and puts the wand where it belongs — with the other selectors.
    private var regionSelectButtons: some View {
        selectionGroupButton
    }

    /// The tools in the shared selection slot, in cycle order.
    private static let selectionGroupTools: [Tool] = [.rectSelect, .ellipseSelect, .wand]

    private func selectionToolSymbol(_ tool: Tool) -> String {
        switch tool {
        case .ellipseSelect: "circle.dashed"
        case .wand: "wand.and.rays"
        default: "rectangle.dashed"
        }
    }

    private var selectionGroupButton: some View {
        let remembered = lastSelectionTool
        let isActive = editorState.activeTool.isRegionSelectionTool
        return Menu {
            Picker("Selection", selection: Binding(get: { lastSelectionTool },
                                                   set: { activateSelectionTool($0) })) {
                Label("Rectangle Select", systemImage: "rectangle.dashed").tag(Tool.rectSelect)
                Label("Ellipse Select", systemImage: "circle.dashed").tag(Tool.ellipseSelect)
                Label("Magic Wand", systemImage: "wand.and.rays").tag(Tool.wand)
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: selectionToolSymbol(remembered))
                .font(.system(size: 15, weight: .medium))
        } primaryAction: {
            activateSelectionTool(remembered)
        }
        .menuIndicator(.visible)
        .menuStyle(.button)
        .buttonStyle(.tool(isActive: isActive, in: toolbarNamespace))
        .fixedSize()
        .toolTip(remembered.barTitle, key: remembered == .wand ? "W" : "M",
                 fallback: "Selection: Rectangle / Ellipse / Magic Wand (M, ⇧M cycles, W wand). ⇧ add, ⌥ subtract, ⇧⌥ intersect.")
        // The shortcuts live on invisible stand-ins (Menu can't carry them):
        // M = the remembered selector, ⇧M = cycle, W = jump to the wand.
        .background {
            Group {
                Button("") { activateSelectionTool(lastSelectionTool) }
                    .keyboardShortcut("m", modifiers: [])
                Button("") { activateSelectionTool(cycledSelectionTool) }
                    .keyboardShortcut("m", modifiers: .shift)
                Button("") { activateSelectionTool(.wand) }
                    .keyboardShortcut("w", modifiers: [])
            }
            .opacity(0)
            .allowsHitTesting(false)
        }
    }

    /// The next tool when cycling the selection slot with ⇧M.
    private var cycledSelectionTool: Tool {
        let tools = Self.selectionGroupTools
        let idx = tools.firstIndex(of: lastSelectionTool) ?? 0
        return tools[(idx + 1) % tools.count]
    }

    /// The selection tool the grouped slot remembers (persisted by
    /// `EditorState`, which records every tool pick).
    private var lastSelectionTool: Tool {
        editorState.lastTool(in: .selection)
    }

    private func activateSelectionTool(_ tool: Tool) {
        editorState.setTool(tool)
    }

    /// Inert buttons for tools that land in later tasks/phases.
    private func placeholderButton(_ symbol: String, _ help: String) -> some View {
        Button {} label: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
        }
        .buttonStyle(.tool())
        .disabled(true)
        .toolTip(help)
    }
}

/// The floating toolbar's measured natural width, read by the overflow loop in
/// `EditorView` to decide how many tools fit before the "…" menu takes over,
/// and the width of the folded tool row inside it. One key for both, so the
/// two arrive together from the same layout pass: read apart, a bar measured
/// after a fold beside a row measured before it made the room look wrong for
/// a pass and the fold flip.
private struct ToolbarContentWidthKey: PreferenceKey {
    static let defaultValue = ToolbarWidths()
    static func reduce(value: inout ToolbarWidths, nextValue: () -> ToolbarWidths) {
        let next = nextValue()
        value.bar = max(value.bar, next.bar)
        value.toolRow = max(value.toolRow, next.toolRow)
    }
}

/// The whole bar's width and its tool row's, zero for one not drawn.
private struct ToolbarWidths: Equatable {
    var bar: CGFloat = 0
    var toolRow: CGFloat = 0
}

/// The bar's last measured widths, in a box SwiftUI does not watch
/// (`EditorView.measuredBar`).
private final class ToolbarWidthsBox {
    var widths = ToolbarWidths()
}

/// Every slot on the folded tool row, by name, as wide as it was drawn.
private struct ToolSlotWidthsKey: PreferenceKey {
    static let defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue()) { $1 }
    }
}

private extension View {
    /// Reports how wide this slot is drawn, under `name`.
    func measuredToolSlot(_ name: String) -> some View {
        background(GeometryReader { proxy in
            Color.clear.preference(key: ToolSlotWidthsKey.self, value: [name: proxy.size.width])
        })
    }
}

/// The tool settings capsule's measured size, read by every bottom overlay that
/// has to stack clear of it. `.zero` when there is no capsule, so nothing moves
/// for a tool with nothing to set.
private struct ToolSettingsSizeKey: PreferenceKey {
    static let defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        value = CGSize(width: max(value.width, next.width),
                       height: max(value.height, next.height))
    }
}

extension Color {
    /// Color from the document model's hex strings, via the tested RGBA parser.
    init(hex: String) {
        let rgba = RGBA(hex: hex) ?? RGBA(r: 1, g: 0, b: 0)
        self.init(.sRGB, red: rgba.r, green: rgba.g, blue: rgba.b, opacity: rgba.a)
    }
}

/// A Photoshop-style paint-bucket glyph (SF Symbols has no bucket): a tilted
/// bucket — elliptical rim, tapered body, small back handle loop — pouring
/// left, with a filled drop at the lip. Designed in a 20-unit box (numbers
/// visually tuned against a rendered preview); draws in the inherited
/// foreground style to match the SF tool icons.
struct PaintBucketIcon: View {
    var body: some View {
        GeometryReader { proxy in
            let s = min(proxy.size.width, proxy.size.height) / 20
            let dx = (proxy.size.width - 20 * s) / 2   // center the design box
            let tilt = -CGFloat.pi / 4.4
            let rotate = CGAffineTransform(translationX: dx + 11.6 * s, y: 9.6 * s)
                .rotated(by: tilt)

            let rim = Path(ellipseIn: CGRect(x: -4.4 * s, y: -5.4 * s,
                                             width: 8.8 * s, height: 3.0 * s))
                .applying(rotate)

            let bucket: Path = {
                var p = Path()
                p.move(to: CGPoint(x: -4.4 * s, y: -3.9 * s))
                p.addLine(to: CGPoint(x: -3.1 * s, y: 4.2 * s))
                p.addQuadCurve(to: CGPoint(x: 3.1 * s, y: 4.2 * s),
                               control: CGPoint(x: 0, y: 5.8 * s))
                p.addLine(to: CGPoint(x: 4.4 * s, y: -3.9 * s))
                return p
            }().applying(rotate)

            let handle: Path = {
                var p = Path()
                p.addArc(center: CGPoint(x: 3.4 * s, y: -5.6 * s), radius: 2.4 * s,
                         startAngle: .radians(.pi * 1.05), endAngle: .radians(.pi * 1.95),
                         clockwise: false)
                return p
            }().applying(rotate)

            // Filled drop just off the pouring lip (which lands at ≈(5.1, 9.3)).
            let dTip = CGPoint(x: dx + 3.9 * s, y: 11.0 * s)
            let dropR = 1.7 * s
            let dCenter = CGPoint(x: dTip.x, y: dTip.y + dropR * 1.4)
            let drop: Path = {
                var p = Path()
                p.move(to: dTip)
                p.addQuadCurve(to: CGPoint(x: dCenter.x - dropR, y: dCenter.y),
                               control: CGPoint(x: dCenter.x - dropR, y: dTip.y + dropR * 0.35))
                p.addArc(center: dCenter, radius: dropR,
                         startAngle: .degrees(180), endAngle: .degrees(0), clockwise: true)
                p.addQuadCurve(to: dTip,
                               control: CGPoint(x: dCenter.x + dropR, y: dTip.y + dropR * 0.35))
                p.closeSubpath()
                return p
            }()

            ZStack {
                bucket.stroke(style: StrokeStyle(lineWidth: 1.15 * s, lineCap: .round, lineJoin: .round))
                rim.stroke(style: StrokeStyle(lineWidth: 1.15 * s, lineCap: .round, lineJoin: .round))
                handle.stroke(style: StrokeStyle(lineWidth: 1.0 * s, lineCap: .round))
                drop.fill()
            }
        }
    }
}

extension Tool {
    /// The letter this tool answers to on this release's bar. It moves with the
    /// Hand: where the Hand is on the bar H is the Hand's and Highlight's is U,
    /// and the release Photonz, which has no Hand, keeps H on Highlight. The
    /// letters themselves are a product decision and live in PhotonzCore
    /// (`Tool.shortcutKey(handOnBar:)`), where a test holds them still; every
    /// surface that prints or fires a tool's letter reads it from here.
    @MainActor var barKey: Character? {
        shortcutKey(handOnBar: Experiments.shared.handToolEnabled)
    }

    /// `barKey` as a tooltip or a menu row prints it.
    @MainActor var barKeyHint: String? {
        shortcutHint(handOnBar: Experiments.shared.handToolEnabled)
    }

    /// `barKey` in SwiftUI's currency.
    @MainActor var keyEquivalent: KeyEquivalent? { barKey.map { KeyEquivalent($0) } }
}

/// The editor has no inputs: everything it draws it reads from the window's
/// state and the environment, and SwiftUI redraws it when those change. So two
/// of them are always the same editor (`ImageEditorRootView`).
extension EditorView: Equatable {
    nonisolated static func == (lhs: EditorView, rhs: EditorView) -> Bool { true }
}

/// How one group along the bottom of the canvas (the tools, the colours, the
/// grid, the zoom) draws itself: its own glass capsule, or, when the bar is
/// the one glass bar the mocks draw, a bare section of it that leaves the
/// glass, the ends and the click shape to the bar. Either way it is the one
/// row height and registers under its name for a walk to read back.
private struct ToolBarGroupChrome: ViewModifier {
    let name: String
    let padding: CGFloat
    let isSection: Bool

    func body(content: Content) -> some View {
        let height = Experiments.shared.toolBar.height
        if isSection {
            content
                .frame(height: height)
                .toolBarGroupProbe(name)
        } else {
            content
                .padding(.horizontal, padding)
                .frame(height: height)
                .glassEffect(.regular, in: .capsule)
                .contentShape(.capsule)
                .toolBarGroupProbe(name)
        }
    }
}

/// Info, at the bar's right end while something is picked: opens the
/// picked layer's transform values in a popover rising out of it, never
/// over the picture (the user, 2026-10-12: "Maybe it just becomes an 'i'
/// icon that gets added to the existing toolbar, and you can click to
/// expand a popup with the transform values"; `TransformValuesPopover`).
/// Lit while the popover is open. It comes and goes with the pick without
/// a spring, for the 10.7 reason on `toolsBar`.
///
/// A view of its own on purpose, like `MeasureLegendSlot`: whether anything
/// is picked changes on every click, and read in the editor's own body it
/// rebuilt the whole editor (panel, timeline and all) on each pick. Here a
/// pick costs this button (and the bar's new width, `measuredBar`). With
/// `hairlineHeight` it brings the hairline that parts it from the section
/// before it.
private struct ToolBarInfoSection: View {
    @Environment(EditorState.self) private var editorState
    let hairlineHeight: CGFloat?
    let isSection: Bool

    var body: some View {
        if editorState.canShowTransformValues {
            if let hairlineHeight {
                Divider().frame(height: hairlineHeight)
                    .background { Color.clear.toolBarMarkProbe(tool: nil) }
            }
            button
        }
    }

    private var button: some View {
        let open = editorState.showsTransformBar
        return Button { editorState.toggleTransformValues() } label: {
            Image(systemName: "info.circle")
                .font(.system(size: 15, weight: .medium))
        }
        .buttonStyle(.tool(isActive: open))
        .help(TransformValuesPopover.infoHelp)
        .playtestControl(TransformValuesPopover.infoControl,
                         detail: "Tool bar, transform values \(open ? "open" : "closed")")
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            if editorState.transformInfoAnchor != frame { editorState.transformInfoAnchor = frame }
        }
        .onDisappear { editorState.transformInfoAnchor = nil }
        .toolBarGroup("Info", padding: 12, isSection: isSection)
    }
}

private extension View {
    func toolBarGroup(_ name: String, padding: CGFloat, isSection: Bool) -> some View {
        modifier(ToolBarGroupChrome(name: name, padding: padding, isSection: isSection))
    }
}

/// The Measure tool's glass legend (§5, `next-measure-roles`), in whichever
/// canvas slot it wins: while the tool is active, the measurement kinds present
/// in the document, each swatched in its canvas ink (Alignment as a dashed
/// line). Chrome only; it can never appear in an export.
///
/// A view of its own on purpose. Where the legend parks is worked out against
/// the viewport (`measureLegendAnchor`), and the viewport moves on every frame
/// the canvas changes size. Read in the editor's own body, that read tied the
/// whole editor to the viewport: every frame of a slide between View and Edit
/// ran the editor's layout again and made a new panel and timeline, about a
/// hundred times in a 0.8s switch, where it now runs about twenty
/// (2026-09-30). In here it costs the legend alone.
private struct MeasureLegendOverlay: View {
    @Environment(EditorState.self) private var editorState

    var body: some View {
        let entries = editorState.measureLegendEntries
        let anchor = editorState.measureLegendAnchor
        ZStack {
            if !entries.isEmpty { legend(entries) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Self.alignment(for: anchor))
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.2), value: entries)
        .animation(.easeInOut(duration: 0.25), value: anchor)
    }

    private func legend(_ entries: [EditorState.MeasureLegendEntry]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(entries) { entry in
                HStack(spacing: 8) {
                    swatch(color: Color(hex: entry.colorHex), dashed: entry.isDashed)
                    Text(entry.label)
                        .font(.caption)
                        .foregroundStyle(.primary)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .rect(cornerRadius: 10))
        // The slot's inset on every side, except the top, which the placement
        // sets: in the top-right corner the legend hangs one stack gap under
        // the inspector toggle instead of sitting on it.
        .padding(.top, editorState.measureLegendTopInset)
        .padding([.leading, .trailing, .bottom], EditorState.measureLegendInset)
        .transition(.opacity)
    }

    /// A short line of the entry's ink: solid for a role, dashed for Alignment.
    private func swatch(color: Color, dashed: Bool) -> some View {
        HStack(spacing: 2) {
            if dashed {
                ForEach(0..<3, id: \.self) { _ in
                    Capsule().fill(color).frame(width: 4, height: 3)
                }
            } else {
                Capsule().fill(color).frame(width: 16, height: 3)
            }
        }
        .frame(width: 16, alignment: .leading)
    }

    /// The slot the legend picked, as a SwiftUI alignment.
    private static func alignment(for anchor: PanelAnchor) -> Alignment {
        switch anchor {
        case .topLeading: .topLeading
        case .topTrailing: .topTrailing
        case .bottomLeading: .bottomLeading
        case .bottomTrailing: .bottomTrailing
        case .leading: .leading
        case .trailing: .trailing
        }
    }
}

/// Why the picture has stopped moving while the clock has not
/// (`HeldFrame.swift`), on the canvas's top right corner. It watches the answer
/// (`PanelPlayhead.heldFrame`), not the clock: read off the playhead it was
/// built again on every tick of a playing video, a pass over the whole window
/// each (`docs/design/video.md` 8f, rule 2).
private struct HeldFrameBadgeOverlay: View {
    @Environment(EditorState.self) private var editorState

    var body: some View {
        if let held = editorState.readingThePlayheadForThePanel({ editorState.heldFrameNow }) { badge(held) }
    }

    /// The one line the canvas says while a frame is being held: which frame it
    /// is, and how long it is up for.
    ///
    /// It names the FRAME rather than the moment, because the question somebody
    /// looking at a still picture asks is "what am I looking at", and the answer
    /// is the same wherever the playhead has got to inside the hold.
    @ViewBuilder private func badge(_ held: HeldFrame) -> some View {
        HStack(spacing: 6) {
            // `video-freeze-wt.html`'s `.frzBadge` wears a pause sign, the
            // one the still on the timeline wears too.
            Image(systemName: "pause.fill")
                .font(.system(size: 10, weight: .semibold))
            Text(held.badge)
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .glassEffect(.regular, in: .capsule)
        .padding(12)
        // Read, never pressed: the picture underneath it still takes the
        // pointer, so an arrow can be drawn through the corner it sits in.
        .allowsHitTesting(false)
        .playtestField("Held frame badge")
        .panelReadout(held.badge)
        .transition(.opacity)
    }
}
