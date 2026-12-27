// Putting the machine right before a walk starts, and putting it back after.
//
// The probe keeps its settings between runs on purpose: that is what a person's
// app does, and a walk that assumed a fresh state would be lying about what the
// app is like. The cost showed up on 2026-09-04, when two walks turned out to
// pass only the first time they were ever run on a machine. One changed the
// remembered text size from 24 to 48 and then, next run, went looking for a 24
// that was no longer there. The other needed a picture copied into the
// Screenshots folder first and said so only in a note a person had to read.
//
// So a walk SAYS what it needs, in its `setup` block, and this performs it:
// forgetting the settings it names, and lending it the pictures it names for
// the length of the run. Everything lent is taken away again when the run ends,
// pass or fail, so a walk never leaves anything behind in someone's folder.
#if PHOTONZ_PLAYTEST
import AppKit
import PhotonzCore

/// The `UserDefaults` keys behind each area of memory a walk can forget.
///
/// The keys are read from the types that own them rather than spelled again
/// here, so a renamed setting cannot leave a walk quietly forgetting nothing.
@MainActor
extension PlaytestMemory {
    var defaultsKeys: [String] {
        switch self {
        case .text:
            // ...and the caption styles somebody kept, which are text styles too.
            [EditorState.textStylesKey, EditorState.captionStylesKey]
        case .color:
            [EditorState.recentColorsKey, EditorState.foregroundFillKey, EditorState.backgroundFillKey,
             DesignedColorPicker.scopeKey]
        case .shapes:
            // ...and the fade and effects each kind of drawn thing remembers
            // (`RememberedLooks`): left behind, the first arrow of a walk
            // arrives faded the way the last walk's arrows were.
            [EditorState.annotationStylesKey, EditorState.calloutStylesKey,
             EditorState.rememberedLooksKey]
        case .measure:
            [EditorState.measureModeKey, EditorState.measureStylesKey]
        case .tools:
            // The lens's two memories are listed BY HAND because they are not
            // "which member of the family the button is wearing", which is all
            // `toolMemoryKeys` covers. They are what the lens will next DRAW:
            // the kind, and the numbers each adjustment was last set to.
            //
            // Left out, they turned every walk that draws a lens into a walk
            // whose answer depended on what ran before it. The probe's stored
            // kind was `magnify` on 2026-09-17, left behind by some earlier
            // run, so the blur guide's own walk drew a MAGNIFIER over the
            // address while its card said everything under the box goes soft.
            // Nothing in the app was wrong and nothing in the walk said so.
            EditorState.toolMemoryKeys
                + [EditorState.wandToleranceKey,
                   // The bucket's three, for the same reason as the wand's:
                   // a walk left with Contiguous off would flood every white
                   // pixel of the next walk's picture.
                   EditorState.bucketToleranceKey, EditorState.bucketAntiAliasKey,
                   EditorState.bucketContiguousKey,
                   EditorState.lensToolKey, EditorState.lensToolKindKey,
                   // The timeline bar's Easing, the curve new keys are given:
                   // left behind, a walk's keys would ease however the last
                   // walk to touch it left them.
                   EditorState.newKeyEaseKey]
        case .groups:
            [EditorState.openGroupsKey]
        case .panel:
            [EditorState.inspectorVisibleKey, EditorState.libraryVisibleKey,
             EditorState.inspectorWidthKey, LibraryPanel.scopeKey,
             // ...and a video's own pivot, the kind its catalog was showing
             // and its Built for video filter (`EditorState+VideoCatalog`).
             EditorState.videoLibraryScopeKey, EditorState.catalogCategoryKey,
             EditorState.catalogBuiltForVideoKey,
             // ...and the brush group chip the Brushes shelf was on.
             LibraryPanel.brushGroupKey,
             InspectorPanel.sectionOrderKey, InspectorPanel.sectionOrderVersionKey,
             InspectorPanel.collapsedKey,
             // The folds INSIDE sections, which last across launches the same
             // way the sections' own collapse does: the Measurement section's
             // Details. (The parts list no longer folds: a switched on part
             // shows its settings straight away.)
             MeasureInspector.detailsOpenKey,
             // ...and an arrow's or a measurement's Advanced fold.
             MarkupAdvancedFoldKey.open,
             LayersListView.heightKey, LibraryPanel.heightKey]
            // ...and where the divider under the Layers pane was left, for
            // every kind of document.
            + InspectorPanel.listsPaneHeightKeys
            + [
             // ...and which of the optional sections have been pinned on or
             // turned off by hand, which decides what the dock draws at all
             // (`next-panel-sections`).
             PanelSectionVisibilityStore.defaultsKey(for: Experiments.shared.release),
             // ...and how each MODE is arranged, which is a named bundle of
             // exactly those choices (`next-window-modes`), along with the one
             // mode older builds held for the whole app. Forgetting the
             // choices without forgetting the arrangements would leave the
             // chip calling a mode edited whose arrangement had been thrown
             // away.
             WindowModeStore.defaultsKey(for: Experiments.shared.release),
             WindowModeStore.legacyDefaultsKey(for: Experiments.shared.release)]
        case .grid:
            [EditorState.canvasGridKey]
        case .frames:
            [EditorState.lastFrameSizeKey, IconKeylinesStore.defaultsKey,
             IconSnapStore.defaultsKey]
        case .tutorials:
            [TutorialController.progressKey]
        case .motion:
            // The playhead each recording was left on, too: a walk that opens
            // the sample recording must start it at the top, not wherever the
            // walk before it stopped watching (`RecordingPlaces`).
            // And which transition ⌘T puts on a cut: a walk that picked Push
            // as the default would otherwise hand every later walk a push.
            // And how loud the transport is listening, which is the person's
            // and lasts across recordings.
            // And how far each recording's timeline was opened out and how
            // tall its rows were (`TimelineViewMemory`), for the same reason
            // as the playhead.
            [EditorState.motionStripOpenKey, RecordingPlaceStore.defaultsKey,
             DefaultTransitionStore.defaultsKey, SavedCurveStore.defaultsKey, EditorState.playerVolumeLevelKey,
             EditorState.timelineViewMemoryKey,
             // And how tall the timeline's top edge was dragged, and how
             // wide the column of track names.
             EditorState.timelineHeightKey, TrackColumnWidth.defaultsKey,
             // And whether time reads in seconds or timecode (View >
             // Timecode), which lasts across launches like the rest.
             VideoTimeDisplaySetting.defaultsKey]
        case .shelf:
            // Not a setting at all: the shared shelf is a file, emptied in
            // `perform` beside the settings it names.
            []
        case .questions:
            SilenceableQuestion.all.map(\.storageKey)
        case .recent:
            [RecentDocumentsStore.defaultsKey]
        case .titlePresets:
            [TitlePresetStore.key]
        case .history:
            [HistoryOverlay.filterKey, HistoryOverlayController.heightKey]
        case .ask:
            [AskLocalModel.builtInChoiceKey, AskLocalModel.choiceKey, AskRuntime.settingKey]
        case .modelling:
            [ModelerController.navigationKey, ModelerPickInspector.detailsKey, ModelerPickInspector.finishKey, SculptClays.key]
        }
    }
}

/// Carries out a walk's `setup` block and undoes the borrowing afterwards.
@MainActor
struct PlaytestSetupRunner {
    /// Files this run put into the capture folder, to take away again.
    private(set) var lentCaptures: [URL] = []
    /// The walk's own empty folder, made fresh for this run and thrown away
    /// at the end. A walk names a file in it as "scratch/<name>".
    private(set) var scratchDirectory: URL?
    /// Every remembered setting as it stood before step one, so the machine can
    /// be put back exactly as the walk found it. Taken for ALL of them, not
    /// only the ones a walk declared, because the walk that poisons the next
    /// one is by definition the walk that did not know it was changing
    /// anything.
    private var settingsBefore: [String: Data] = [:]
    /// What this walk declared, kept so the log can say what it changed on top
    /// of that.
    private var declared: [PlaytestMemory] = []
    /// Whether a reading was ever taken. A script that does not even parse
    /// fails before setup runs, and putting settings "back" from a reading
    /// that was never taken would wipe every one of them.
    private var tookReading = false
    /// The shared component shelf as it stood before step one. It is a file
    /// rather than a setting, so it is taken and put back by hand — same
    /// reason: a walk that shares a component must not leave it on the shelf
    /// of every walk that follows (`SharedComponentStore`).
    private var sharedShelfBefore: SharedComponentShelf?

    /// Which keys belong to which area of memory, read from the memories
    /// themselves so a renamed setting cannot slip out of the net.
    private static var allKeys: [PlaytestMemory: [String]] {
        Dictionary(uniqueKeysWithValues: PlaytestMemory.allCases.map { ($0, $0.defaultsKeys) })
    }

    /// Performs the setup, returning what to say about it in the log.
    ///
    /// Throws when something it was asked for cannot be done — a missing
    /// picture, or a name already taken in the capture folder — because a walk
    /// that starts anyway is a walk whose failure means nothing.
    mutating func perform(_ setup: PlaytestSetup, besides scriptURL: URL) throws -> String {
        settingsBefore = Self.readSettings()
        sharedShelfBefore = SharedComponentStore.shared.shelf
        tookReading = true
        declared = setup.forget
        var said: [String] = []
        if !setup.forget.isEmpty {
            let keys = setup.forget.flatMap(\.defaultsKeys)
            for key in keys { UserDefaults.standard.removeObject(forKey: key) }
            UserDefaults.standard.synchronize()
            // Anything the app holds in memory rather than reading fresh has to
            // be told, or it goes on drawing what was just thrown away.
            if setup.forget.contains(.grid) { CanvasGridStore.shared.reload() }
            if setup.forget.contains(.frames) {
                IconKeylinesStore.shared.reload()
                IconSnapStore.shared.reload()
            }
            if setup.forget.contains(.panel) {
                PanelSectionVisibilityStore.shared.reload()
                WindowModeStore.shared.reload()
            }
            if setup.forget.contains(.motion) {
                RecordingPlaceStore.shared.reload()
                DefaultTransitionStore.shared.reload()
                SavedCurveStore.shared.reload()
                TrackColumnWidth.shared.reload()
                VideoTimeDisplaySetting.shared.reload()
            }
            if setup.forget.contains(.tutorials) { TutorialController.shared.forgetAllProgress() }
            if setup.forget.contains(.titlePresets) { TitlePresetStore.shared.reload() }
            // The shared shelf is a file rather than a setting, so it is
            // emptied here by hand. The shelf it had is already on record
            // above, so `restoreSharedShelf` still hands the machine back
            // exactly what it found.
            if setup.forget.contains(.shelf) {
                SharedComponentStore.shared.replace(with: SharedComponentShelf())
            }
            said.append("forgot \(setup.forget.map(\.rawValue).joined(separator: ", "))"
                        + " (\(keys.count) settings)")
        }
        // The modelling view's first-time card: only a walk about it sees it,
        // so every other walk's pictures are the view a person who knows it
        // has. Put back with the rest after the walk.
        // The same for the clay: each walk starts in the one everybody does.
        SculptClays.shared.reset()
        if setup.firstModelling {
            UserDefaults.standard.removeObject(forKey: ModelerController.navigationKey)
            said.append("the modelling view opens as it does the first time")
        } else {
            let seen = ModelerNavigationHint(used: Set(ModelerMove.allCases), dismissed: true)
            if let data = try? JSONEncoder().encode(seen) {
                UserDefaults.standard.set(data, forKey: ModelerController.navigationKey)
            }
        }
        // Every walk says afresh, so one walk's Edit never leaks into the
        // next walk's View.
        EditorState.walkOpensRecordingsInEdit = setup.timelineOpen == true
        EditorState.walkOpensTimelinesWithRoom = setup.timelineRoom
        if setup.timelineRoom { said.append("a recording opens zoomed out with room after its end") }
        if setup.screenWideWindow { said.append(PlaytestSetupRunner.leaveAScreenWideWindow()) }
        // Every walk says afresh too: Ask on a Mac with no model downloaded.
        AskModelServer.walkFolder = setup.askModelMissing ? PlaytestSetupRunner.emptyAskModels() : nil
        if setup.askModelMissing { said.append("Ask has no model downloaded") }
        AskModelServer.walkShares = AskWalkServer.walkShares(modelMissing: setup.askModelMissing,
                                                             modelsOnly: setup.askModelsOnly)
        if let only = setup.askModelsOnly {
            AskModelServer.walkFolder = PlaytestSetupRunner.askModels(only)
            said.append("Ask has only \(only.isEmpty ? "no model" : only.joined(separator: ", ")) downloaded")
        }
        // A download in a walk with a folder of its own clones the Mac's copy.
        AskModelServer.walkSource = AskModelServer.walkFolder == nil ? nil : PlaytestSetupRunner.macAskModels
        AskLocalModel.walkMac = setup.askMac
        AskLocalModel.walkSeconds = setup.askSeconds
        AskSearch.walkPort = setup.askSearch
        AskLocalModel.walkReplies = setup.askReplies.compactMap { try? AgentJSON.parse(Data($0.utf8)) }
        if !setup.askReplies.isEmpty { said.append("Ask's model answers from the walk, \(setup.askReplies.count) replies") }
        if let port = setup.askSearch { said.append("Ask searches a stand-in on port \(port)") }
        if let mac = setup.askMac { said.append("Ask plans for a \(mac) GB Mac") }
        if let seconds = setup.askSeconds { said.append("a request to Ask has \(seconds) s") }
        if setup.offline { said.append(PlaytestSetupRunner.goOffline()) }
        // Every walk says afresh: the music model as the Mac has it, or its
        // weights alone in a folder of the walk's own.
        if setup.musicToolsMissing || MusicServer.walkFolder != nil { MusicServer.shared.stop() }
        MusicServer.walkFolder = setup.musicToolsMissing ? PlaytestSetupRunner.musicWeightsOnly() : nil
        if setup.musicToolsMissing { said.append("the music model's weights are on the Mac and its tools are not") }
        // Every walk says afresh: Settings > Agents installs into the real
        // home unless the walk gives it an empty one of its own.
        AgentInstaller.walkHome = setup.agentHome ? PlaytestSetupRunner.emptyAgentHome() : nil
        if setup.agentHome { said.append("Settings > Agents installs into a home folder of the walk's own") }
        if setup.timelineOpen == true {
            said.append("a recording opens in Edit mode")
        }
        if setup.history != nil, let made = PlaytestGeneratedHistory.note {
            said.append(made)
        }
        if !setup.captures.isEmpty {
            let placed = try lend(setup.captures, besides: scriptURL)
            said.append("lent the capture folder \(placed.joined(separator: ", "))")
        }
        if !setup.scratch.isEmpty {
            let placed = try makeScratch(setup.scratch, besides: scriptURL)
            said.append("gave the walk its own copy of \(placed.joined(separator: ", "))")
        }
        // The features this walk named were switched before the app finished
        // launching, because the menu bar is built once and a feature switched
        // off after that still has its rows in it. All that is left here is to
        // say so in the log, and to fail the walk when they could not be set:
        // a walk running with the app exactly as it came, claiming otherwise,
        // is the thing this replaces.
        // Said whatever this walk asked for, because it is about the machine
        // rather than about the walk: a run before this one was killed with a
        // feature still switched, and the launch put it back.
        if let recovered = PlaytestFlagOverrides.recoveryNote { said.append(recovered) }
        if let recovered = PlaytestLentCaptures.recoveryNote { said.append(recovered) }
        if !setup.flags.isEmpty {
            if let problem = PlaytestFlagOverrides.problem {
                throw PlaytestSetupError(description: problem)
            }
            guard let report = PlaytestFlagOverrides.report else {
                throw PlaytestSetupError(
                    description: "setup names features to switch, and none were switched; the walk was "
                        + "started some way that does not read its script before the app is built")
            }
            said.append(report)
        }
        return said.isEmpty ? "nothing asked for" : said.joined(separator: "; ")
    }

    /// An empty folder for Ask's models, made fresh for the walk.
    /// Cuts the probe off from everything but this Mac's loopback for the
    /// rest of its life (`PlaytestOffline`), then proves it: a fetch from the
    /// web must fail. What it says goes in the walk's log.
    /// Saves a screen-wide frame as the one the next editor window comes back
    /// at, as if the last window had been left that way, so the walk's open
    /// step resizes a window that opened at another size. That is the start
    /// that crashed the probe about one time in three on 2026-11-19, before
    /// the harness laid the window out after resizing it
    /// (`PlaytestHarness.resize(_:to:)`).
    ///
    /// macOS keeps the frame under a key SwiftUI names after the window's
    /// root view, so every saved editor frame is overwritten rather than one
    /// key spelled out here.
    static func leaveAScreenWideWindow() -> String {
        guard let screen = NSScreen.main else { return "no screen to leave a screen-wide window on" }
        let visible = screen.visibleFrame
        let whole = screen.frame
        let numbers = [visible.minX, visible.minY, visible.width, visible.height - 38,
                       whole.minX, whole.minY, whole.width, whole.height]
        let saved = numbers.map { String(Int($0.rounded())) }.joined(separator: " ") + " "
        let defaults = UserDefaults.standard
        var keys = defaults.dictionaryRepresentation().keys.filter {
            $0.hasPrefix("NSWindow Frame ") && $0.contains("Photonz.EditorWindowID")
        }
        // On a Mac that has never kept one, the key the editor window group
        // uses for its first window, as SwiftUI names it today.
        if keys.isEmpty { keys = [Self.firstEditorWindowFrameKey] }
        for key in keys { defaults.set(saved, forKey: key) }
        return "the editor window comes back screen-wide (\(saved.trimmingCharacters(in: .whitespaces)))"
    }

    static let firstEditorWindowFrameKey = "NSWindow Frame SwiftUI.WindowGroup<SwiftUI.PresentedWindowContent"
        + "<Photonz.EditorWindowID, SwiftUI.ModifiedContent<SwiftUI.ModifiedContent<Photonz.EditorRootView, "
        + "SwiftUI._EnvironmentKeyWritingModifier<Swift.Optional<Photonz.AppCoordinator>>>, "
        + "SwiftUI._FlexFrameLayout>>>-1-AppWindow-1"

    static func goOffline() -> String {
        typealias SandboxInit = @convention(c) (UnsafePointer<CChar>, UInt64,
                                                UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> Int32
        // sandbox_init is in libSystem but not in Swift's Darwin module.
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "sandbox_init") else {
            return "could NOT go offline: no sandbox_init"
        }
        var trouble: UnsafeMutablePointer<CChar>?
        let status = unsafeBitCast(symbol, to: SandboxInit.self)(PlaytestOffline.profile, 0, &trouble)
        guard status == 0 else {
            return "could NOT go offline: " + (trouble.map { String(cString: $0) } ?? "sandbox_init \(status)")
        }
        // The proof, waited for here: the walk has not started yet.
        final class Reached: @unchecked Sendable {
            // Written once on the session's queue before `done` is signalled, read after.
            var value = false
        }
        let reached = Reached()
        let done = DispatchSemaphore(value: 0)
        if let web = URL(string: "https://huggingface.co") {
            var request = URLRequest(url: web)
            request.timeoutInterval = 5
            URLSession(configuration: .ephemeral).dataTask(with: request) { _, response, _ in
                reached.value = response != nil
                done.signal()
            }.resume()
            _ = done.wait(timeout: .now() + 6)
        }
        return reached.value ? "could NOT go offline: huggingface.co still answered"
            : "offline: nothing beyond this Mac answers (huggingface.co refused)"
    }

    /// An empty home for Settings > Agents to install into, made afresh.
    static func emptyAgentHome() -> String {
        let folder = FileManager.default.temporaryDirectory.appending(path: "photonz-walk-agent-home")
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.path
    }

    static func emptyAskModels() -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "photonz-walk-ask-models")
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// A folder holding only `ids`' files, cloned from the Mac's own models
    /// folder (APFS clones: instant, no space, and a walk that deletes one
    /// takes nothing from the Mac). A model the Mac does not have stays missing.
    /// The Mac's own models folder, whatever a walk has pointed Ask at.
    static var macAskModels: URL {
        let walk = AskModelServer.walkFolder
        AskModelServer.walkFolder = nil
        defer { AskModelServer.walkFolder = walk }
        return AskModelServer.folder
    }

    /// A folder holding clones of the Mac's music model weights (every size
    /// it has) and no tools, so Download builds the tools afresh.
    static func musicWeightsOnly() -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "photonz-walk-music-model")
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let mac = AskModelServer.folder
        for choice in MusicModelPlan.choices {
            for file in choice.files {
                let to = folder.appending(path: file.name)
                try? FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? FileManager.default.copyItem(at: mac.appending(path: file.name), to: to)
            }
        }
        return folder
    }

    static func askModels(_ ids: [String]) -> URL {
        let folder = emptyAskModels()
        AskModelServer.walkFolder = nil
        let mac = AskModelServer.folder
        for choice in ids.compactMap(AskBuiltInModels.choice(id:)) {
            for file in choice.files {
                let to = folder.appending(path: file.name)
                try? FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? FileManager.default.copyItem(at: mac.appending(path: file.name), to: to)
            }
        }
        return folder
    }

    /// Copies each picture into the capture folder the Media shelf reads, and
    /// remembers it so `returnCaptures` can take it away again.
    private mutating func lend(_ files: [String], besides scriptURL: URL) throws -> [String] {
        let folder = CaptureStore.defaultDirectory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var placed: [String] = []
        for file in files {
            // One name is not a file at all: it means the guides' own sample
            // recording, written fresh. A walk about history needs a RECORDING
            // in the capture folder, and the repo keeps no video fixture (the
            // sample is drawn in code so nothing binary is committed). It is
            // lent and taken away like every other capture, so it never
            // outlives the walk in somebody's Screenshots folder.
            let source = file == PlaytestSetup.sampleRecordingToken
                ? (TutorialSampleRecording.fresh() ?? URL(fileURLWithPath: "/nowhere"))
                : (file.hasPrefix("/")
                    ? URL(fileURLWithPath: file)
                    : scriptURL.deletingLastPathComponent().appendingPathComponent(file).standardizedFileURL)
            guard FileManager.default.fileExists(atPath: source.path) else {
                throw PlaytestSetupError(
                    description: "setup asks for the capture \"\(file)\", and there is no such file at \(source.path)")
            }
            let destination = folder.appendingPathComponent(source.lastPathComponent)
            // Never write over what is already there: the capture folder is a
            // person's own Screenshots folder, and the tidying up at the end
            // would then delete a picture this walk never put there.
            guard !FileManager.default.fileExists(atPath: destination.path) else {
                throw PlaytestSetupError(
                    description: "setup would lend \"\(source.lastPathComponent)\" to \(folder.path), "
                        + "but a file of that name is already there; move it aside or rename the fixture")
            }
            try FileManager.default.copyItem(at: source, to: destination)
            // Stamped NOW, in the order the walk listed them. A lent capture
            // stands in for something you just took, and history is ordered by
            // when a capture was made: without this the walk's answer depends
            // on what happens to be in the person's own folder, and a copy can
            // inherit the date of the file it replaced at that path, so the
            // thing a walk just lent can read as older than a screenshot from
            // last week. Found on 2026-09-21: a lent recording came last in a
            // folder whose newest picture was a day old.
            let stamp = Date().addingTimeInterval(Double(placed.count) * 0.001)
            try? FileManager.default.setAttributes(
                [.creationDate: stamp, .modificationDate: stamp], ofItemAtPath: destination.path)
            lentCaptures.append(destination)
            // Written down as it happens, so a kill between this lend and the
            // next leaves a record the next launch can act on
            // (`PlaytestLentCaptures`).
            PlaytestLentCaptures.remember(destination)
            placed.append(source.lastPathComponent)
        }
        return placed
    }

    /// Lends one more file part way through a walk, one the app had to make
    /// first: the same rules as the setup's own lending, and taken back with it.
    mutating func lendMade(_ source: URL) throws -> URL {
        let folder = CaptureStore.defaultDirectory
        let destination = folder.appendingPathComponent(source.lastPathComponent)
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw PlaytestSetupError(
                description: "a walk would lend \"\(source.lastPathComponent)\" to \(folder.path), "
                    + "but a file of that name is already there")
        }
        try FileManager.default.copyItem(at: source, to: destination)
        let now = Date()
        try? FileManager.default.setAttributes([.creationDate: now, .modificationDate: now],
                                               ofItemAtPath: destination.path)
        lentCaptures.append(destination)
        PlaytestLentCaptures.remember(destination)
        return destination
    }

    /// Makes the walk an empty folder of its own and copies its files into it.
    ///
    /// Fresh every run, so a walk that writes beside the picture it opened —
    /// keeping layers next to it, say — starts from the same nothing every
    /// time instead of finding what it wrote last time.
    private mutating func makeScratch(_ files: [String], besides scriptURL: URL) throws -> [String] {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("photonz-playtest-scratch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        scratchDirectory = folder
        var placed: [String] = []
        for file in files {
            let source = try Self.scratchSource(file, besides: scriptURL)
            guard FileManager.default.fileExists(atPath: source.path) else {
                throw PlaytestSetupError(
                    description: "setup asks for the scratch file \"\(file)\", and there is no such file at \(source.path)")
            }
            // A sample can be asked for under a name of the walk's own.
            let name = PlaytestSampleFile.copy(file)?.fileName ?? source.lastPathComponent
            try FileManager.default.copyItem(at: source, to: folder.appendingPathComponent(name))
            placed.append(name)
        }
        return placed
    }

    /// Where a scratch file comes from.
    ///
    /// Two of them are not files on disk at all until somebody asks: the
    /// tutorial's own sample recording and sample music are written on demand,
    /// and a walk about dropping media needs one of each without depending on
    /// some earlier walk having made it. `sample:recording` and `sample:music`
    /// name those, and everything else is a path as it always was.
    private static func scratchSource(_ file: String, besides scriptURL: URL) throws -> URL {
        switch PlaytestSampleFile.copy(file)?.sample {
        case .recording:
            guard let url = TutorialSampleRecording.fresh() else {
                throw PlaytestSetupError(description: "the sample recording could not be written")
            }
            return url
        case .music:
            guard let url = TutorialSampleSound.fresh() else {
                throw PlaytestSetupError(description: "the sample music could not be written")
            }
            return url
        case nil:
            return file.hasPrefix("/")
                ? URL(fileURLWithPath: file)
                : scriptURL.deletingLastPathComponent().appendingPathComponent(file)
                    .standardizedFileURL
        }
    }

    /// Throws the walk's own folder away, with everything it wrote in it.
    mutating func clearScratch() -> String? {
        guard let folder = scratchDirectory else { return nil }
        try? FileManager.default.removeItem(at: folder)
        scratchDirectory = nil
        return "threw away the walk's own folder"
    }

    /// Puts every remembered setting back to what it was before step one, and
    /// says what had to be put back.
    ///
    /// This is what stops the ORDER of the walks changing their answers. A walk
    /// runs against a machine that remembers things, the way a person's does,
    /// and hands the next walk the machine it started with. Called however the
    /// run ends, so a walk that failed halfway still leaves nothing behind.
    mutating func restoreSettings() -> String {
        guard tookReading else { return "the walk never started, so nothing was touched" }
        let ledger = PlaytestMemoryLedger(before: settingsBefore,
                                          after: Self.readSettings(),
                                          keys: Self.allKeys)
        for (key, value) in ledger.restore {
            if let value, let restored = Self.decode(value) {
                UserDefaults.standard.set(restored, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        if !ledger.restore.isEmpty {
            UserDefaults.standard.synchronize()
            VideoTimeDisplaySetting.shared.reload()
        }
        let quiet = ledger.undeclared(given: declared)
        guard !quiet.isEmpty else { return ledger.report }
        // Not a failure: the machine is already back. It is the line whoever
        // writes the next walk wants, because a setting this walk changed
        // without saying so is one it may be reading later without saying so.
        return ledger.report + "; changed without saying so: "
            + quiet.map(\.rawValue).joined(separator: ", ")
    }

    /// Puts every feature the walk switched back where it found it. Separate
    /// from `restoreSettings` because the flags are not one of the areas of
    /// memory a walk can forget: they were moved before the walk was even
    /// parsed, so they are put back by the code that moved them.
    func restoreFlags() -> String? { PlaytestFlagOverrides.restore() }

    /// Puts the shared component shelf back to what it was before step one.
    /// Says so only when the walk actually changed it.
    mutating func restoreSharedShelf() -> String? {
        guard let before = sharedShelfBefore else { return nil }
        sharedShelfBefore = nil
        guard SharedComponentStore.shared.shelf != before else { return nil }
        SharedComponentStore.shared.replace(with: before)
        return "put the shared component shelf back as it found it"
    }

    /// Every remembered setting, encoded so two readings can be compared and
    /// one of them handed back. A property list of one element takes whatever
    /// `UserDefaults` holds — a flag, a word, a number, a blob — without this
    /// having to know which.
    private static func readSettings() -> [String: Data] {
        var reading: [String: Data] = [:]
        for key in PlaytestMemory.allCases.flatMap(\.defaultsKeys) {
            guard let value = UserDefaults.standard.object(forKey: key),
                  let data = try? PropertyListSerialization.data(
                    fromPropertyList: [value], format: .binary, options: 0) else { continue }
            reading[key] = data
        }
        return reading
    }

    private static func decode(_ data: Data) -> Any? {
        (try? PropertyListSerialization.propertyList(from: data, format: nil) as? [Any])??.first
    }

    /// Takes back everything this run lent the capture folder. Called however
    /// the run ends, so a failure halfway through still tidies up.
    mutating func returnCaptures() -> String? {
        guard !lentCaptures.isEmpty else { return nil }
        let names = lentCaptures.map(\.lastPathComponent)
        for url in lentCaptures {
            try? FileManager.default.removeItem(at: url)
            PlaytestLentCaptures.removeCompanions(of: url)
        }
        lentCaptures = []
        PlaytestLentCaptures.forget()
        return "took back \(names.joined(separator: ", "))"
    }
}

struct PlaytestSetupError: Error, CustomStringConvertible {
    let description: String
}
#endif
