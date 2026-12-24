import AppKit
import CoreGraphics
import Observation
import PhotonzCore
import PhotonzRender
import SwiftUI
import UniformTypeIdentifiers

// What the layers list shows: its rows, its groups, its thumbnails, and what
// the dock promises a file held over it.
//
// Split out of EditorState.swift; nothing here changed on the way over.
extension EditorState {
    /// Layers in panel order (visual index 0 = topmost).
    var panelLayers: [Layer] {
        (document?.layers ?? []).reversed()
    }

    func withoutRememberingOpenGroups(_ body: () -> Void) {
        isRestoringOpenGroups = true
        body()
        isRestoringOpenGroups = false
    }

    /// Where this window's open/shut record is filed: the file it is editing.
    /// Nil for a picture that has never been saved or opened from anywhere,
    /// which is simply not remembered — there is nothing to come back to.
    private var openGroupMemoryKey: String? {
        (documentURL ?? openedFileURL)?.standardizedFileURL.path
    }

    static let openGroupsKey = "layers.openGroups"

    private static func loadOpenGroupMemory() -> OpenGroupMemory {
        guard let data = UserDefaults.standard.data(forKey: openGroupsKey),
              let memory = try? JSONDecoder().decode(OpenGroupMemory.self, from: data)
        else { return OpenGroupMemory() }
        return memory
    }

    /// Files away which groups are open now, dropping any the document no
    /// longer has. Nothing is written when the record would be unchanged, so
    /// selecting your way around a picture is not a stream of writes.
    func rememberExpandedGroups() {
        // Only the release that HAS groups keeps a record of them, so nothing
        // about this reaches a release whose layers list is flat.
        guard Experiments.shared.layerGroupsEnabled else { return }
        guard let key = openGroupMemoryKey, let document else { return }
        var memory = Self.loadOpenGroupMemory()
        let before = memory
        memory.remember(expandedGroupIDs, for: key, stillInDocument: document.openableGroupIDs)
        guard memory != before, let data = try? JSONEncoder().encode(memory) else { return }
        UserDefaults.standard.set(data, forKey: Self.openGroupsKey)
    }

    /// Reopens the groups this file had open last time. Called once the file
    /// the window is editing is known, which for a picture opened from disk is
    /// after the document has been installed.
    func restoreExpandedGroups() {
        guard Experiments.shared.layerGroupsEnabled else { return }
        guard let key = openGroupMemoryKey, let document else { return }
        let remembered = Self.loadOpenGroupMemory()
            .openGroups(for: key, stillInDocument: document.openableGroupIDs)
        withoutRememberingOpenGroups { expandedGroupIDs.formUnion(remembered) }
        // Written straight back, so a group deleted while the file was closed
        // is gone from the record whether or not the list is ever touched.
        rememberExpandedGroups()
    }

    /// The rows the layers list draws, top down, with an open group's contents
    /// indented under it. With the groups flag off every group stays shut, so
    /// the list is the flat one it has always been.
    var panelRows: [LayerPanelRow] {
        // One list, so a click, a shift-click range, a reveal and a drop all
        // read the same rows the eye does. While a search is typed that is the
        // results, and nothing downstream has to know a search is happening.
        if isSearchingLayers { return layerRows.map(\.row) }
        return wholePanelRows
    }

    /// The rows the list would draw with NOTHING typed in the find field.
    ///
    /// The same list as `panelRows` whenever no search is showing. While one
    /// is, this is what the search is a view of, and it is what the list's
    /// slide is keyed to: narrowing a query changes the rows on screen but not
    /// the list they came from, so the results land instantly instead of a
    /// whole separated screenshot sliding once per letter (`LayerListSlide`).
    var wholePanelRows: [LayerPanelRow] {
        document?.panelRows(expanded: Experiments.shared.layerGroupsEnabled ? expandedGroupIDs : [])
            ?? []
    }

    /// Whether the layers list is showing search results rather than the
    /// document's own list. Only true while the find field is on AND something
    /// is typed in it, so a flag switched off mid-session cannot leave a
    /// window stuck showing a filtered list.
    var isSearchingLayers: Bool {
        Experiments.shared.findALayerEnabled && !modellingParts && !LayerSearch.normalized(layerSearchQuery).isEmpty
    }

    /// How many layers there are altogether to search, which is the second
    /// half of "3 of 142". Every row a twist could reveal, so it counts the
    /// same things a search looks at.
    var searchableLayerCount: Int { document?.fullyExpandedRowCount ?? 0 }

    /// The same rows, each carrying what it draws — name, visibility, lock,
    /// whether it is selected, its component marks — from a single walk of the
    /// tree.
    ///
    /// The layers list reads THIS rather than holding ids and asking for each
    /// layer again while it draws: a lookup by id searches the whole document,
    /// so a hundred rows meant a hundred walks of a hundred layers on every
    /// click. It also makes each row a small value the list can compare, which
    /// is what lets an untouched row skip its redraw entirely.
    var layerRows: [LayerRowDisplay] {
        var selected = multiSelectedLayerIDs
        if let selectedLayerID { selected.insert(selectedLayerID) }
        if isSearchingLayers {
            return document?.layerRows(matching: layerSearchQuery, selected: selected,
                                       saysItsWords: Experiments.shared.rowSaysItsWordsEnabled,
                                       saysLayout: Experiments.shared.autoLayoutEnabled,
                                       separations: separationLeftovers,
                                       readWords: readWordsForRows) ?? []
        }
        return document?.layerRows(
            expanded: Experiments.shared.layerGroupsEnabled ? expandedGroupIDs : [],
            selected: selected,
            // Cutting off what does not fit is auto layout's doing, so the mark
            // that says a container has cut something off ships with it.
            marksOutOfView: Experiments.shared.autoLayoutEnabled,
            saysItsWords: Experiments.shared.rowSaysItsWordsEnabled,
            // Row, column, hug, fill and fixed under the names: auto layout's
            // own words, so they ship with it.
            saysLayout: Experiments.shared.autoLayoutEnabled,
            // What a separation left in each picture, kept where the pill
            // cannot: the picture's own row (`next-what-a-separation-left-behind`).
            // Empty until something has actually been separated, so an ordinary
            // document never pays for the lookup.
            separations: separationLeftovers,
            // And what was READ out of each separated run, so a piece of a
            // screenshot says its own words rather than Text 57
            // (`EditorState+RunWords`).
            readWords: readWordsForRows) ?? []
    }

    /// What the layers list is CALLING this layer right now, which is what a
    /// rename field has to open filled with. Usually its stored name; a piece
    /// of text nobody has named by hand says its own words instead, while
    /// `next-a-row-says-its-words` is on (`Layer.displayName`).
    func rowName(of id: UUID) -> String? {
        guard let layer = document?.layer(id: id) else { return nil }
        return Experiments.shared.rowSaysItsWordsEnabled
            ? layer.displayName(readWords: readWordsForRows) : layer.name
    }

    /// How many rows the layers area keeps room for: every row a twist could
    /// reveal, whether or not the group holding it is open right now.
    ///
    /// The area used to size itself to the rows on screen, so opening a group
    /// made it taller and shoved the size, layout and appearance controls
    /// under it down the panel and off the bottom of the screen — the switch
    /// you were reaching for moved out from under the pointer. Keeping the
    /// room a shut group would need means a twist scrolls inside the list and
    /// nothing under it moves.
    ///
    /// With groups off nothing can be twisted open, so this is exactly the
    /// rows on screen and the list is the one it has always been.
    func layerListReservedRowCount(visibleRowCount: Int) -> Int {
        // A search reserves room for its RESULTS. Keeping room for every layer
        // a twist could reveal would leave three results at the top of a
        // hundred and forty rows of empty scroll, which is the long list this
        // was built to get rid of.
        if isSearchingLayers { return visibleRowCount }
        guard Experiments.shared.layerGroupsEnabled, let document else { return visibleRowCount }
        return max(visibleRowCount, document.fullyExpandedRowCount)
    }

    /// The timeline is on screen in a document with time, so the panel leaves
    /// the layers list out and the timeline is the list (`TimelineIsTheLayerList`).
    var timelineStandsInForTheLayersList: Bool {
        !TimelineIsTheLayerList.showsLayersList(isOn: Experiments.shared.timelineIsTheLayerListEnabled,
                                                documentHasTime: documentHasTime,
                                                isTimelineOpen: motionStripPhase == .open,
                                                modellingParts: modellingParts)
    }

    /// What the find field holds while a model with parts is modelled: it
    /// finds a part then, not a layer (`ModelPartRows`). Empty otherwise.
    var partSearchQuery: String {
        guard Experiments.shared.findALayerEnabled, modellingParts else { return "" }
        return layerSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A model with parts is open in the modelling view: the panel keeps its
    /// layers list to hold them, timeline or not.
    var modellingParts: Bool {
        guard let modeler, let layerID = modeler.layerID else { return false }
        return !modelParts(layerID).isEmpty
    }

    /// The twist-open control on a group row.
    func toggleGroupExpanded(id: UUID) {
        if expandedGroupIDs.contains(id) { expandedGroupIDs.remove(id) } else { expandedGroupIDs.insert(id) }
    }

    /// Opens every group above a layer and asks the list to bring its row into
    /// view. Called whenever the selection changes, which is what keeps the
    /// canvas and the list saying the same thing.
    func revealInLayersList(_ id: UUID) {
        revealInLayersList([id])
    }

    /// The same for a selection that arrived all at once — a band drawn round
    /// several layers, Select All, an undo putting a selection back. The list
    /// is asked for all of them together rather than once per layer, because
    /// "bring one of these into view" has an answer and "bring this one, then
    /// this one, then this one" does not.
    func revealInLayersList(_ ids: Set<UUID>) {
        guard let document, !ids.isEmpty else { return }
        // Where the timeline stands in for the list, the open groups are its
        // rows too, and a pick opening them would push the tracks under a
        // title out of sight. The timeline shows the part picked under a closed
        // row by itself (`TimelineChildRows.swift`).
        if timelineStandsInForTheLayersList { return }
        let ancestors = ids.reduce(into: Set<UUID>()) { $0.formUnion(document.ancestorIDs(of: $1)) }
        // Only a group that is not open yet is worth a write: the layers list
        // animates on this set, so an unchanged write is a re-layout for nothing.
        if ancestors.contains(where: { !expandedGroupIDs.contains($0) }) {
            expandedGroupIDs.formUnion(ancestors)
        }
        // ...and the scroll, which is the part that is flagged. Opening the
        // groups above a picked layer is what the list has always done in both
        // releases; following it down a long list is the new half.
        guard Experiments.shared.layersFollowPick else { return }
        layersListReveal = LayersListReveal(ids: ids, tick: (layersListReveal?.tick ?? 0) &+ 1)
    }

    /// Whether a drag carrying `ids` can land here — what decides between a
    /// drop line and the no-entry cursor.
    func canDropRows(ids: Set<UUID>, _ drop: LayerDrop) -> Bool {
        guard let document else { return false }
        if case .inside = drop, !Experiments.shared.layerGroupsEnabled { return false }
        return document.canDrop(ids: ids, drop)
    }

    /// Where a drag hovering over a row would land, which is what the drop
    /// line draws. Nil means nothing can land here.
    func dropProposal(carrying ids: Set<UUID>, over row: LayerPanelRow,
                      pointerY: CGFloat, rowHeight: CGFloat) -> LayerDrop? {
        document?.dropProposal(carrying: ids, over: row, pointerY: pointerY, rowHeight: rowHeight,
                               allowsInside: Experiments.shared.layerGroupsEnabled)
    }

    // MARK: - What the right hand panel promises a file held over it

    /// What the panel is about to do with the thing being held over it, which
    /// is what its border and the line in the layers list draw. Nil when
    /// nothing is in the air over the panel.
    ///
    /// It lives here rather than in the panel because three different targets
    /// answer for the same surface — a section, a layer row, and the panel
    /// itself — and they have to speak with one voice. The rules themselves are
    /// `PanelDropMarking`, in the core, so the one thing that has gone wrong
    /// twice — a mark nobody ever took away — is covered by tests.
    typealias PanelDropOffer = PhotonzCore.PanelDropOffer

    var panelDropOffer: PanelDropOffer? { panelDropMarking.offer }

    /// Says what the panel will do with what is in the air. Called on every
    /// frame of a drag, so an unchanged answer only pushes the mark's deadline
    /// out.
    func offerPanelDrop(_ offer: PanelDropOffer, from owner: AnyHashable) {
        panelDropMarking.say(offer, from: String(describing: owner), at: CACurrentMediaTime())
        startPanelDropWatch()
    }

    /// The thing in the air has left this target, or landed on it.
    func endPanelDrop(from owner: AnyHashable) {
        panelDropMarking.end(from: String(describing: owner))
    }

    /// The mark's own way out, and the held row's, for every drag that ends
    /// without saying so: cancelled with escape, let go over the picture or
    /// outside the window, or over a row that was rebuilt out from under it. It
    /// runs only while there is a mark to take away or a row to put down, and
    /// stops the moment there is neither.
    ///
    /// "Nothing in the air" is the mouse button being up: a drag holds it down
    /// for its whole life, from any app, so this can never fire under a real
    /// drag. A scripted walk carries a drag with no button down at all, which
    /// is why both also get a grace period rather than going the instant the
    /// button reads up.
    func startPanelDropWatch() {
        guard panelDropWatch == nil else { return }
        panelDropWatch = Task { @MainActor [weak self] in
            while let self, self.panelDropMarking.offer != nil || self.panelRowInHand.isHolding
                    || self.styleRowMarking.drop != nil {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { break }
                let inTheAir = NSEvent.pressedMouseButtons != 0
                let now = CACurrentMediaTime()
                self.panelDropMarking.settle(dragInTheAir: inTheAir, at: now)
                if self.panelRowInHand.settle(dragInTheAir: inTheAir, at: now) {
                    self.publishRowInHand()
                }
                if self.styleRowMarking.settle(dragInTheAir: inTheAir, at: now) {
                    self.publishStyleRowDrop()
                }
            }
            self?.panelDropWatch = nil
        }
    }

    // MARK: - The row the layers list is holding

    /// A row was picked up in the layers list. Starts the watch that puts it
    /// back down if the drag ends without ever saying so.
    func pickUpLayerRow(_ id: UUID) {
        panelRowInHand.pickUp(id, at: CACurrentMediaTime())
        publishRowInHand()
        startPanelDropWatch()
    }

    /// The row under the pointer says where the carried row would land, nil for
    /// a place it cannot. Ignored unless a row really is being carried, so a
    /// file or a colour can never put one in the list's hand.
    func sayLayerRowLanding(_ landing: LayerDrop?) {
        guard panelRowInHand.isHolding else { return }
        panelRowInHand.say(landing: landing, at: CACurrentMediaTime())
        publishRowInHand()
    }

    /// The row was let go somewhere that reported it.
    func letGoOfLayerRow() {
        panelRowInHand.letGo()
        publishRowInHand()
    }

    /// Copies out the two things the list actually draws, and ONLY when they
    /// have changed.
    ///
    /// The hand itself is not watched by the list because it also carries the
    /// put-it-down deadline, and that is pushed out on every frame of a drag:
    /// watching it would redraw the whole list sixty times a second to record
    /// what time it is. These two change when you cross a row edge and at no
    /// other moment, which is exactly as often as the list used to redraw when
    /// it kept this to itself.
    func publishRowInHand() {
        if layerRowInHand != panelRowInHand.rowID { layerRowInHand = panelRowInHand.rowID }
        if layerRowLanding != panelRowInHand.landing { layerRowLanding = panelRowInHand.landing }
    }

    /// The landing the panel is currently promising, which is what the drop
    /// line in the layers list draws.
    var panelDropLanding: LayerDrop? { panelDropMarking.landing }

    /// Where a picture arriving from outside would land if it were let go over
    /// this row now.
    func incomingDropProposal(over row: LayerPanelRow, pointerY: CGFloat,
                              rowHeight: CGFloat) -> LayerDrop? {
        document?.incomingDropProposal(over: row, pointerY: pointerY, rowHeight: rowHeight,
                                       allowsInside: Experiments.shared.layerGroupsEnabled)
    }

    /// Where a picture let go on the panel, but not on any one row, lands.
    /// Not gated on the groups flag: a frame under the middle of the canvas
    /// swallows an incoming picture whatever that flag says, and the promise
    /// has to match what actually happens.
    var incomingDropOnTop: LayerDrop? { document?.incomingDropOnTop() }

    /// A finished drag in the layers list: one undo step, and the layers keep
    /// their place on the canvas.
    func dropRows(ids: Set<UUID>, _ drop: LayerDrop) {
        guard canDropRows(ids: ids, drop) else { return }
        discardDragPreview()
        var landed = false
        perform { landed = $0.dropLayers(ids: ids, drop) }
        guard landed else { return }
        // Dropping into a group opens it, so you can see where what you were
        // carrying went.
        if case .inside(let groupID) = drop { expandedGroupIDs.insert(groupID) }
        // What you just dragged is what you are now holding, so the inspector
        // and the canvas talk about the layer you acted on rather than
        // whatever happened to be selected before the drag.
        selectLayers(ids)
    }

    /// A layer's style, preview-aware so inspector sliders don't snap back
    /// mid-drag.
    func previewedStyle(of id: UUID) -> LayerStyle? {
        if let style = stylePreview?.styles[id] { return style }
        // On a keyed look, what it is at the playhead: the knob follows it.
        return lookAtPlayhead(of: id)?.style
    }

    /// Live inspector-slider update over every layer the row speaks for:
    /// renders the new style without touching history. The first preview of a
    /// gesture drops any held drag sprite (it shows the old style).
    func previewLayerStyle(ids: [UUID], _ mutate: (inout LayerStyle) -> Void) {
        guard !ids.isEmpty, var doc = document else { return }
        // A drag that has moved to a different row or a different selection is
        // a new gesture: nothing of the old one carries over.
        if stylePreview?.ids != ids {
            discardDragPreview()
            stylePreview = (ids, [:])
        }
        var styles = stylePreview?.styles ?? [:]
        for id in ids {
            guard var style = styles[id] ?? lookAtPlayhead(of: id)?.style else { continue }
            mutate(&style)
            styles[id] = style
        }
        // A keyed value previews as the key it is about to be, or the canvas
        // would keep drawing the old key under the moving knob.
        let previewed = styles
        editingLooksHere(ids, in: &doc) { doc in
            for (id, style) in previewed { doc.updateLayer(id: id) { $0.style = style } }
        }
        stylePreview = (ids, styles)
        submit(doc)
    }

    func previewLayerStyle(id: UUID, _ mutate: (inout LayerStyle) -> Void) {
        previewLayerStyle(ids: [id], mutate)
    }

    /// Slider release: ONE undo step from the pre-gesture styles to the last
    /// previewed ones, however many layers the drag reached (a no-change
    /// release is a History no-op).
    func commitLayerStyle(ids: [UUID]) {
        guard let preview = stylePreview, preview.ids == ids else { return }
        stylePreview = nil
        performLooksHere(ids) { doc in
            for (id, style) in preview.styles {
                doc.updateLayer(id: id) { $0.style = style }
            }
        }
        rememberStyleDefault(of: ids)
    }

    func commitLayerStyle(id: UUID) { commitLayerStyle(ids: [id]) }

    /// Letting go of a style gesture WITHOUT keeping it: throws the previewed
    /// look away and puts the canvas back on the document. Nothing was ever
    /// recorded, so there is nothing to undo — which is the whole point of
    /// being able to rest the pointer on five ways of mixing and walk away.
    ///
    /// A no-op when no preview is in flight, which is nearly always.
    func cancelLayerStylePreview() {
        guard stylePreview != nil else { return }
        stylePreview = nil
        rerender()
    }

    /// One-shot style edit (steppers, toggles, the shadow switch): a single
    /// undo step over the whole selection, no preview.
    func setLayerStyle(ids: [UUID], _ mutate: @escaping (inout LayerStyle) -> Void) {
        guard !ids.isEmpty else { return }
        stylePreview = nil
        discardDragPreview()
        performLooksHere(ids) { doc in _ = doc.updateLayerStyles(layerIDs: ids, mutate) }
        rememberStyleDefault(of: ids)
    }

    func setLayerStyle(id: UUID, _ mutate: @escaping (inout LayerStyle) -> Void) {
        setLayerStyle(ids: [id], mutate)
    }

    /// The next rectangle you draw inherits the one you just styled — but only
    /// when you styled ONE. Over a selection the layers still differ in every
    /// field the drag did not touch, so there is no "the style you just made"
    /// to hand the tool, and picking one of them would hand it three fields
    /// nobody set.
    func rememberStyleDefault(of ids: [UUID]) {
        guard ids.count == 1, let only = ids.first else { return }
        captureStyleDefault(layerID: only)
    }

    /// Remember a styled layer's effects as its TOOL's default, so the next
    /// object of that kind inherits them — per shape for annotations, and for the
    /// measure tool as a whole.
    ///
    /// For a shape, edge and all: the whole of that rule lives in
    /// `AnnotationStyles.remember(_:forShape:)`, the mirror of
    /// `arrivingStyle(forShape:)` and tested beside it. An edge left on is
    /// lifted onto the tool so the next box wears one ring rather than two; an
    /// edge switched off stays a row that is off, holding its numbers; an edge
    /// taken off with the cross is gone for good.
    private func captureStyleDefault(layerID: UUID) {
        guard var layer = document?.layer(id: layerID) else { return }
        layer.style = layer.style.withoutSparks
        // A Size measurement's box is remembered for the next measurement,
        // never for the next rectangle somebody draws: its faintness is the
        // box's, and a box tool that started drawing at 10% would be a bug.
        if document?.isSizeMeasureBox(layerID) == true {
            updateMeasureStyles { $0.sizeBoxOpacity = CGFloat(layer.style.opacity) }
            return
        }
        if let shape = layer.annotation?.shape {
            annotationStyles.remember(layer.style, forShape: shape)
            saveAnnotationStyles()
        } else if layer.measure != nil {
            updateMeasureStyles { $0.layerStyle = layer.style }
        } else if let words = layer.text {
            // Words, and on a video a title: each remembers the effects it was
            // last styled with, beside the style it started from so a shadow
            // nobody touched still suits the next one's colour.
            let title = usesTitleLook
            var standard = LayerStyle()
            if title {
                standard.shadows = TitleLook.shadows(forColorHex: words.colorHex, fontSize: words.fontSize)
            } else {
                standard.shadow = TextBuilder.autoContrastShadow(forColorHex: words.colorHex)
            }
            rememberedLooks.rememberStyle(layer.style, for: title ? .title : .text, startedWith: standard)
            saveRememberedLooks()
        } else if layer.path != nil {
            rememberedLooks.rememberStyle(layer.style, for: .path)
            saveRememberedLooks()
        } else if DrawnKind(layer) == .picture, documentHasTime {
            rememberedLooks.rememberStyle(layer.style, for: .picture)
            saveRememberedLooks()
        }
    }

    func toggleLayerVisibility(id: UUID) {
        discardDragPreview()
        // Toggling a member of the multi-selection drives the WHOLE selection
        // to the clicked layer's new state, in one undo step.
        if multiSelectedLayerIDs.contains(id) {
            let show = !(document?.layer(id: id)?.isVisible ?? true)
            let ids = multiSelectedLayerIDs
            perform { doc in
                for layerID in ids {
                    doc.updateLayer(id: layerID) { $0.isVisible = show }
                }
            }
            return
        }
        perform { $0.updateLayer(id: id) { $0.isVisible.toggle() } }
    }

    func toggleLayerLock(id: UUID) {
        // Locking a member of the multi-selection locks/unlocks all of it (and
        // locked layers leave the selection — they're no longer editable).
        if multiSelectedLayerIDs.contains(id) {
            let lock = !(document?.layer(id: id)?.isLocked ?? false)
            let ids = multiSelectedLayerIDs
            perform { doc in
                for layerID in ids {
                    doc.updateLayer(id: layerID) { $0.isLocked = lock }
                }
            }
            if lock { multiSelectedLayerIDs = [] }
            return
        }
        perform { $0.updateLayer(id: id) { $0.isLocked.toggle() } }
        if document?.layer(id: id)?.isLocked == true, selectedLayerID == id {
            selectedLayerID = nil
        }
    }

    func renameLayer(id: UUID, to name: String) {
        perform { $0.renameLayer(id: id, to: name, readWords: readWordsForRows) }
    }

    func deleteLayer(id: UUID) {
        // Deleting a member of the multi-selection deletes the whole selection.
        if multiSelectedLayerIDs.contains(id) {
            deleteLayers(ids: Array(multiSelectedLayerIDs))
            return
        }
        // A locked layer, or a clip on a locked track, stays put whichever
        // door the delete came through.
        guard document?.canDeleteLayers(ids: [id]) == true else { return }
        discardDragPreview()
        if selectedLayerID == id { selectedLayerID = nil }
        // Taking a piece OUT of a turned card changes the box that card
        // swings about exactly as resizing one does, so the pieces left in it
        // stay where they are drawn (`holdingTurnedPivots`).
        perform { document in
            document.holdingTurnedPivots(above: id) { $0.removeLayer(id: id) }
        }
    }

    /// The panel row thumbnail: cached per layer, re-rendered asynchronously
    /// whenever the layer changes (the hash covers content, frame, and style).
    func thumbnail(for layer: Layer) -> CGImage? {
        // A layer with nothing on it has no picture to make. Asking anyway
        // gets nil back every time, and a nil is never cached, so the row
        // would order a fresh render on every redraw for a picture that
        // cannot exist: 95 renders for one new layer, measured on 2026-09-12.
        guard !layer.hasNothingOnIt else { return nil }
        // A place's picture is its light's too.
        let hash = layer.model?.modeled != nil && document?.hasDaylight == true
            ? [layer.hashValue, document?.light?.hashValue ?? 0].hashValue : layer.hashValue
        if let cached = thumbnailCache[layer.id], cached.hash == hash { return cached.image }
        if layer.model != nil, canvasRests, modeler != nil { return thumbnailCache[layer.id]?.image }
        guard let doc = document else { return thumbnailCache[layer.id]?.image }
        if !thumbnailsInFlight.contains(hash) {
            let renderer = previewRenderer
            let store = store
            let id = layer.id
            // Defer the in-flight bookkeeping off the view-body read path.
            Task { @MainActor [weak self] in
                guard let self, !self.thumbnailsInFlight.contains(hash) else { return }
                self.thumbnailsInFlight.insert(hash)
                // One count per render actually started, so a walk can say
                // whether opening a hundred layer document costs a hundred
                // renders or the handful the panel is showing. Probe only.
                #if PHOTONZ_PLAYTEST
                ViewBuildMeter.shared.built(.layerThumbnail)
                #endif
                let image = await Task.detached(priority: .utility) {
                    // A quarter as tall as wide at the least, so a level line
                    // keeps a stroke you can see in its slot
                    // (`DocumentRenderer.thumbnail`).
                    renderer.thumbnail(for: id, in: doc, store: store, maxDimension: 80,
                                       minimumAspect: 0.25)
                }.value
                self.thumbnailsInFlight.remove(hash)
                if let image { self.thumbnailCache[id] = (hash, image) }
            }
        }
        return thumbnailCache[layer.id]?.image
    }

    /// The picture for every row the layers list is about to draw, gathered in
    /// one walk of the tree. Rows inside a shut group are not asked for, so a
    /// closed group still costs nothing to keep closed.
    ///
    /// The list hands each row its own image rather than letting the row ask:
    /// a row that reads the thumbnail cache becomes an observer of it, and
    /// then every thumbnail that lands redraws every row.
    func thumbnails(for rows: [LayerRowDisplay]) -> [UUID: CGImage] {
        guard let document, !rows.isEmpty else { return [:] }
        let wanted = Set(rows.map(\.id))
        var out: [UUID: CGImage] = [:]
        out.reserveCapacity(wanted.count)
        for layer in document.allLayers where wanted.contains(layer.id) {
            if let image = thumbnail(for: layer) { out[layer.id] = image }
        }
        return out
    }

    #if PHOTONZ_PLAYTEST
    /// Forget every picture the panel has made. Adopting a document does this
    /// too, so a walk can use it to measure what a big document costs to open
    /// without having to save and reopen one.
    func forgetLayerThumbnails() {
        thumbnailCache = [:]
        thumbnailsInFlight = []
    }
    #endif

    /// The Library shelf's picture of a component, sharp enough to be blown up
    /// and cropped in a tile. Same render path as the panel row thumbnail,
    /// asked for at a bigger size and cached on its own.
    func shelfThumbnail(for layer: Layer, dimension: CGFloat) -> CGImage? {
        let key = ShelfPictureKey(id: layer.id, dimension: Int(dimension))
        let hash = layer.hashValue
        if let cached = shelfThumbnails[key], cached.hash == hash { return cached.image }
        guard let doc = document else { return shelfThumbnails[key]?.image }
        if !shelfThumbnailsInFlight.contains(key) {
            let renderer = previewRenderer
            let store = store
            let id = layer.id
            Task { @MainActor [weak self] in
                guard let self, !self.shelfThumbnailsInFlight.contains(key) else { return }
                self.shelfThumbnailsInFlight.insert(key)
                let image = await Task.detached(priority: .utility) {
                    renderer.thumbnail(for: id, in: doc, store: store, maxDimension: dimension)
                }.value
                self.shelfThumbnailsInFlight.remove(key)
                if let image { self.shelfThumbnails[key] = (hash, image) }
            }
        }
        return shelfThumbnails[key]?.image
    }
}
