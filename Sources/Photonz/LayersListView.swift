// The layers list inside the panel: the rows it builds, the reordering and file drops onto them, and the mark that says a layer is scrolled out of view.

import PhotonzCore
import SwiftUI
import UniformTypeIdentifiers

/// Measured height of a layers-panel row, so a drop can tell the top of a row
/// from its middle, and so the list can work out how tall it wants to be
/// without measuring rows it never built. Every row is the same shape, so one
/// value serves them all.
struct LayerRowHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 38
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Measured height of the Canvas row at the foot of the list. It is separate
/// from `LayerRowHeightKey` because the Canvas row is the ONE row that is
/// always built, so it is the one measurement the list can always rely on.
struct LayerCanvasRowHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 38
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Where a dragged row would land, and what the drop line under the pointer is
/// promising. Three zones per row: the top strip puts the layers in front of
/// this one, the bottom strip behind it, and the middle of a group row puts
/// them inside it. An OPEN group has no bottom strip, because the slot under
/// its row already belongs to its own topmost child.
///
/// A drop is one document mutation, so a drag is one undo step, and every
/// layer keeps its place on the canvas.
struct LayerRowDropDelegate: DropDelegate {
    /// Everything a layer row answers for: a saved text style off the Library
    /// shelf, a saved colour off the same shelf or out of any colour well, a
    /// picture arriving from outside, and a row being carried up or down the
    /// list. Named as kinds, so the day a row takes a fifth thing it is named
    /// here and nowhere else (`DragCargo`).
    static let takes: [DragCargo.Kind] = [.textStyle, .color, .documentImage, .file, .layerRow]

    /// The types those kinds travel as, which is what the row registers for.
    /// Registration is not gated on the styles switches: a row registers for
    /// everything it could ever answer, and `DragCargo` decides what is
    /// actually in the air.
    static let acceptedTypes: [UTType] = DragCargo.types(takes)

    let row: LayerPanelRow
    let rowHeight: CGFloat
    let editorState: EditorState

    /// The row the list is holding, if any. It lives on the editor rather than
    /// in the list so that a drag which ends without reporting itself — escape,
    /// let go over the picture, let go outside the window — is still put down,
    /// by the same watch that settles the panel's own mark. See
    /// `LayerRowInHand`.
    private var dragging: UUID? { editorState.layerRowInHand }

    /// What the drag is carrying: the whole selection when the row you picked
    /// up is part of it (the way Delete and Duplicate already work), else just
    /// that row.
    private var carried: Set<UUID> {
        guard let dragging else { return [] }
        return PhotonzDocument.rowsCarried(byDragging: dragging,
                                           selection: editorState.actionableLayerIDs)
    }

    private func proposal(_ info: DropInfo) -> LayerDrop? {
        editorState.dropProposal(carrying: carried, over: row,
                                 pointerY: info.location.y, rowHeight: rowHeight)
    }

    /// What this drag is carrying, read the one way the whole app reads it.
    ///
    /// The row does not decide the order any more — `DragCargo` does — and it
    /// does not decide what a style or a file looks like either. All it says is
    /// WHICH kinds it takes, and it drops `.textStyle` from that list while the
    /// styles switches are off, so a shelf nobody can drag from is never met by
    /// a row that would have taken one.
    private func cargo(_ info: DropInfo) -> DragCargo? {
        var takes = Self.takes
        if !Experiments.shared.textStyleDragEnabled { takes.removeAll { $0 == .textStyle } }
        if !Experiments.shared.colorDragEnabled { takes.removeAll { $0 == .color } }
        return DragCargo.inFlight(info, among: takes, rowInHand: dragging)
    }

    /// Says what this row would do with the style over it, and answers the
    /// pointer the same thing. A row that cannot take it shows the no-entry
    /// sign and STILL says why, because a list that quietly refuses is exactly
    /// what this was built to stop.
    private func offerStyle(_ style: TextStyleDrop.SavedStyle) -> DropOperation {
        let drop = editorState.textStyleRowDrop(style, onRow: row.id)
        editorState.sayStyleRowDrop(drop)
        return drop.lands ? .copy : .forbidden
    }

    /// The same, for a colour: which part of this layer it would paint, said
    /// out loud before the pointer is let go, because a row carries only the
    /// layer's name and a colour that landed silently on one of several parts
    /// would be a guess somebody else made (`EditorState+ColorRowDrop`).
    private func offerColor(_ payload: ColorDrag.Payload) -> DropOperation {
        let drop = editorState.colorRowDrop(payload, onRow: row.id)
        editorState.sayStyleRowDrop(drop)
        return drop.lands ? .copy : .forbidden
    }

    func dropEntered(info: DropInfo) {
        switch cargo(info) {
        case .textStyle(let style):
            _ = offerStyle(style)
        case .color(let payload):
            _ = offerColor(payload)
        case .layerRow:
            editorState.sayLayerRowLanding(proposal(info))
        case .documentImage:
            offerDocumentImage(info)
        default:
            offerFile(info)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        switch cargo(info) {
        case .textStyle(let style):
            return DropProposal(operation: offerStyle(style))
        case .color(let payload):
            return DropProposal(operation: offerColor(payload))
        case .layerRow:
            let proposed = proposal(info)
            // Said on every frame even when it has not changed, because each
            // answer is also what pushes the put-it-down deadline out: a
            // pointer resting still over one row must not be read as a drag
            // that ended.
            editorState.sayLayerRowLanding(proposed)
            return DropProposal(operation: proposed == nil ? .forbidden : .move)
        case .documentImage:
            return DropProposal(operation: offerDocumentImage(info))
        default:
            // Nothing of the list's own is in the air, so this is a file coming
            // in from outside. A row answers for one because nothing behind it
            // can, and it answers the way the rest of the window does: a
            // picture is taken, and anything else shows the no-entry sign.
            return DropProposal(operation: offerFile(info))
        }
    }

    func dropExited(info: DropInfo) {
        // Said either way: a tile that left this row for the next one has
        // already spoken for the new row, and this goodbye is ignored, which is
        // what stops the ring blinking off at every row edge.
        editorState.endStyleRowDrop(from: row.id)
        switch cargo(info) {
        case .layerRow:
            // The row is still in the hand — the drag is only off THIS row — so
            // this takes the line away and nothing more.
            if editorState.layerRowLanding?.targetID == row.id {
                editorState.sayLayerRowLanding(nil)
            }
        default:
            editorState.endPanelDrop(from: row.id)
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        switch cargo(info) {
        case .textStyle(let style):
            return editorState.dropTextStyle(style, onRow: row.id)
        case .color(let payload):
            return editorState.dropColor(payload, onRow: row.id)
        case .layerRow:
            defer { editorState.letGoOfLayerRow() }
            guard let drop = proposal(info) else { return false }
            editorState.dropRows(ids: carried, drop)
            return true
        case .documentImage(let imageID):
            let landing = fileLanding(info)
            editorState.endPanelDrop(from: row.id)
            editorState.placeDocumentImage(id: imageID, landingAt: landing)
            return true
        default:
            let landing = fileLanding(info)
            editorState.endPanelDrop(from: row.id)
            return FileDrop.accept(info, into: editorState, landingAt: landing)
        }
    }

    /// Where the picture in the air lands if it is let go on this row now: the
    /// slot the pointer is pointing at, read the same three ways a row drag is,
    /// falling back to the top of the stack for a row that cannot take it.
    private func fileLanding(_ info: DropInfo) -> LayerDrop? {
        // A sound or a recording lands on top wherever it is let go, because
        // where it goes is a place in TIME (`FileDrop.carriesMedia`). Promising
        // the slot under the pointer would be a line the drop then ignores.
        guard !FileDrop.carriesMedia(info) else { return editorState.incomingDropOnTop }
        return editorState.incomingDropProposal(over: row, pointerY: info.location.y,
                                                rowHeight: rowHeight)
            ?? editorState.incomingDropOnTop
    }

    /// A picture off the Library's Media shelf held over this row. It lands
    /// at a place in the STACK the same way a file from the Finder does, and
    /// draws the same line saying where — the one difference is that it is
    /// already one of this document's pictures, so what lands is another layer
    /// pointing at it rather than a second copy of it.
    @discardableResult
    private func offerDocumentImage(_ info: DropInfo) -> DropOperation {
        editorState.offerPanelDrop(.accepts(fileLanding(info)), from: row.id)
        return .copy
    }

    /// Tells the panel what it is about to do with the file in the air, and
    /// answers the pointer the same thing.
    ///
    /// A row takes plain text as well as files, because that is how a row being
    /// reordered travels — so this is also where anything else the app carries
    /// around lands: words dragged out of a field, a payload nothing claims.
    /// None of them is a file, the panel says nothing about them, and the
    /// pointer shows the no-entry sign. A colour used to end up here too, and
    /// does not any more: it is `.color` in `takes` above, with its own
    /// branch.
    @discardableResult
    private func offerFile(_ info: DropInfo) -> DropOperation {
        guard FileDrop.isAboutAFile(info) else { return .forbidden }
        guard FileDrop.carriesUsableFile(info, into: editorState) else {
            editorState.offerPanelDrop(.refuses, from: row.id)
            return .forbidden
        }
        editorState.offerPanelDrop(.accepts(fileLanding(info)), from: row.id)
        return .copy
    }
}

// MARK: - Layers section

/// How far the layers list is scrolled, in points from the top of the first
/// row. A box rather than view state: it is written on every frame of a scroll
/// and nothing is drawn from it, so nothing should redraw because of it.
@MainActor final class LayerListScroll {
    var offset: CGFloat = 0
    /// How tall the scrolling area is RIGHT NOW, which is not the same as the
    /// height the pass that noticed a pick was drawn at: picking something can
    /// bring a section into the dock, and the dock shares its height out again
    /// underneath the list. Kept here rather than in `@State` for the same
    /// reason the offset is — it is written on every layout pass and nothing
    /// draws from it.
    var viewport: CGFloat = 0
    /// While a pick's own scroll is in flight, the moment it lands.
    ///
    /// A follow knows where it is going before it sets off, so the list asks
    /// for the pictures at the DESTINATION once, up front, and stops
    /// re-deciding on the way. Without this it re-read its thumbnail window
    /// every row the animation crossed, and each of those rebuilt the whole
    /// stack and every row in it: at eighteen rows, picking a row eight rows
    /// down cost four list bodies and sixteen row bodies, against ONE of each
    /// for the very same pick when the row was already on screen
    /// (`layer-pick-at-scale-walk`, 2026-09-15). The pictures were arriving a
    /// row at a time behind a scroll that had already finished, too.
    ///
    /// A scroll the READER drives is untouched: a gesture has no destination
    /// to ask about, so it keeps deciding row by row.
    var followingUntil: CFTimeInterval = 0
    /// How tall everything in the list is, which is how far a drag held at
    /// the bottom edge may scroll it.
    var contentHeight: CGFloat = 0
    /// One row's measured height, for a walk carrying a row the way a hand
    /// would.
    var rowHeight: CGFloat = 38
    /// The AppKit view the list scrolls in, which is what a carried row held
    /// at an edge scrolls directly (`EnclosingScrollViewReader`).
    weak var scrollView: NSScrollView?
}


/// The layer list: thumbnails, visibility, lock, rename (double-click),
/// drag-reorder, and selection. Lives inside the docked inspector's Layers
/// section.
struct LayersListView: View {
    @Environment(EditorState.self) private var editorState
    @State private var renamingLayerID: UUID?
    @State private var renameText = ""
    @State private var rowHeight: CGFloat = 38
    /// The row at the top of the visible area. Only the rows around it get a
    /// picture made for them, so opening a document with a hundred layers
    /// costs the same handful of renders as opening one with ten.
    @State private var firstVisibleRow = 0
    /// How far the list is scrolled, and where it has been asked to go. Held in
    /// a box rather than in `@State` on purpose: the offset changes on every
    /// frame of a scroll, and a view that redrew itself to remember a number
    /// nothing draws is the jank this list's other comments are about.
    @State private var scroll = LayerListScroll()
    /// What the list is told to scroll to, when a pick asks it to follow.
    @State private var scrollPosition = ScrollPosition()
    /// Bumped when the list loses rows under a scrolled offset, which gives
    /// the scroll view and its lazy stack a fresh start (see the `onChange`
    /// on the row count).
    @State private var scrollEpoch = 0
    /// The reveal the list is still settling into, held only for the beat after
    /// a pick while the dock finishes sharing out its height. Nil the rest of
    /// the time, so a grab bar dragged ten seconds later never drags an old
    /// pick back into view with it.
    @State private var settlingReveal: EditorState.LayersListReveal?
    /// How many reveals the list has been asked for, so the beat above knows
    /// whether it is still the newest one: click three rows quickly and only
    /// the third is still settling.
    @State private var revealPass = 0
    /// This press has already asked to carry a row and been told no (a
    /// locked row, the Canvas row, a row being renamed), so the rest of its
    /// moves do not keep asking.
    @State private var carryRefused = false
    @FocusState private var renameFieldFocused: Bool
    /// The keyboard in the find field, so Escape can hand it back to the
    /// picture rather than leaving a caret blinking over an empty search.
    @FocusState private var findFieldFocused: Bool

    /// The layer area's max height (user-resizable, persisted). Beyond this the
    /// list scrolls INTERNALLY so a tall stack doesn't shove the Effects/Shadow
    /// sections off the bottom of the inspector — you keep the other palettes in
    /// view and scroll layers on their own.
    ///
    /// The area is sized to every row a twist could reveal rather than to the
    /// rows on screen, so opening a group scrolls inside this height instead
    /// of changing it. Before that, twisting a four layer group open in a two
    /// layer document made the area 80 points taller and carried the Layout
    /// controls off the bottom of the panel.
    ///
    /// Five rows at rest. It was eight, which in a document with any real number
    /// of layers spent a third of the panel on a list you were not looking at
    /// and pushed the look of the thing off the bottom. Drag the grabber under
    /// the list to give it back as much room as you want; that sticks.
    @StoredSetting(LayersListView.heightKey) private var maxHeight = 200.0
    /// Measured height of the Canvas row, the one row that is always built.
    @State private var canvasRowHeight: CGFloat = 38
    /// What the count line and the grab bar under the list come to.
    @State private var listExtrasHeight: CGFloat = 0
    /// What the find field over the list comes to, nothing when it is not
    /// shown. It does not scroll either, so the dock pays for it with the
    /// lines under the list: left out, a list filling the pane of lists ran
    /// the field's height past the pane's foot, hiding its last rows and the
    /// count line (find-what-stayed-a-picture-walk, 2026-10-16).
    @State private var findFieldHeight: CGFloat = 0
    /// Everything about the list that does not scroll with its rows.
    private var listChromeHeight: CGFloat { listExtrasHeight + findFieldHeight }

    /// A second ceiling, from the dock rather than from the grab bar: what the
    /// panel can spare once every form section has been paid for. The stored
    /// ceiling is what this list ASKED for; this is what the panel HAS, and the
    /// list is drawn at the smaller of the two. See `DockHeightBudget`.
    var dockCeiling: CGFloat?
    /// Drawn in the pane of lists under the pick (Next, `next-lists-pane`),
    /// whose grip sets the room: the list takes as much of it as its rows need
    /// and has no grab bar of its own.
    var inListsPane = false
    /// Told what this list would be at full length, and what the count line and
    /// the grab bar under it cost, so the dock can budget for both separately:
    /// the list scrolls and they do not.
    var onMetrics: ((_ listNatural: CGFloat, _ extras: CGFloat) -> Void)?

    /// How tall the layers area may get, remembered across launches.
    /// How long the list takes to bring a picked row in. Named because the
    /// window of "a pick's scroll is in flight" is measured from it, and a
    /// deadline that disagreed with the animation would either let the list
    /// re-decide mid-flight or stop it re-deciding after it had landed.
    static let followDuration: TimeInterval = 0.24
    /// A beat past the end of the animation, so its last frame cannot re-open
    /// the question it was closed for.
    static let followSlack: TimeInterval = 0.05

    static let heightKey = "inspector.layersHeight"
    static let minHeight: CGFloat = 120
    static let maxAllowedHeight: CGFloat = 600

    /// A LazyVStack of rows (NOT a `List`: a List has no natural height and its
    /// fixed-height hack clipped the top rows), inside a bounded ScrollView so it
    /// scrolls independently, plus a drag handle to resize it. Reordering uses the
    /// same drag/drop the inspector sections use.
    ///
    /// Lazy, so a hundred-layer document builds the five rows the panel shows
    /// and makes the rest as you scroll to them. That is why the area's height
    /// is WORKED OUT (`LayerListMetrics`) rather than measured: a lazy stack
    /// reports no height for a row it never built, and feeding that back into
    /// this frame is a loop that shrinks itself — a smaller frame builds fewer
    /// rows, which reports a smaller height, which shrinks the frame again.
    var body: some View {
        #if PHOTONZ_PLAYTEST
        let _ = ViewBuildMeter.shared.built(.layersList)
        #endif
        let displays = editorState.layerRows
        // The area is sized to every row a twist COULD reveal, not to the rows
        // showing right now, so opening a group scrolls inside the list rather
        // than growing it and pushing the controls under it off the panel.
        // In the Layers pane on top the list asks for the rows it shows: the
        // pane hugs it, and room kept for rows a closed group could reveal
        // read as a blank band under Canvas (the user, 2026-10-18). Opening
        // a group grows the pane, up to where the divider was left.
        let reserved = LayerListMetrics.naturalHeight(
            rowCount: inListsPane ? displays.count
                : editorState.layerListReservedRowCount(visibleRowCount: displays.count),
            rowHeight: rowHeight,
            canvasRowHeight: canvasRowHeight) + modelPartRowsHeight(displays)
        // The height the list is actually given, which is also the height of
        // the window of rows worth drawing pictures for. Two ceilings, and the
        // lower one wins: what the reader dragged the grab bar to, and what the
        // dock has room for after the form sections are paid.
        // In the pane of lists the pane's grip already sets the room, so the
        // grab bar's ceiling is not one of them there and the list fills the
        // pane before it scrolls (`PanelListsPane.listCeiling`).
        let ceiling = PanelListsPane.listCeiling(grabBar: maxHeight, dock: dockCeiling,
                                                 inPane: inListsPane)
        let viewport = PanelAreaResize.height(contentHeight: reserved, ceiling: ceiling)
        // What the grab bar may reach. Never past what the dock can spare, so
        // the bar is never a control that cannot act: every point of it still
        // moves the list, and when the dock has nothing at all to give, the bar
        // is not drawn rather than sitting there refusing to move. The room is
        // still there to be had — collapsing a section you are not using is
        // what frees it.
        let grabRange = min(reserved, dockCeiling ?? .greatestFiniteMagnitude)
        // ...and what the list would be if the dock were NOT pressing on it:
        // its rows, capped by the ceiling the reader set with that bar. This is
        // what the dock budgets from, so it reserves room for the list the
        // reader asked for rather than for rows the grab bar already ruled out.
        let unpressed = PanelListsPane.listAsks(content: reserved, grabBar: maxHeight,
                                                inPane: inListsPane)
        return VStack(spacing: 0) {
            VStack(spacing: 0) { findField }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { field in
                    findFieldHeight = field
                    onMetrics?(unpressed, listExtrasHeight + field)
                }
            ScrollView(.vertical) {
                rows(displays, viewport: viewport)
            }
            .id(scrollEpoch)
            .frame(height: viewport)
            .scrollBounceBehavior(.basedOnSize)
            .scrollPosition($scrollPosition)
            // How far down the list is, in points. Nothing is drawn from it,
            // so it is put in the box rather than in state: a scroll is sixty
            // of these a second and not one of them changes the picture.
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { _, offset in
                scroll.offset = offset
                recordLayerListScroll(offset)
            }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentSize.height
            } action: { _, height in
                scroll.contentHeight = height
            }
            // Which row is at the top, watched as a ROW rather than as an
            // offset: the action then fires once per row you scroll past
            // instead of once per frame, which is what keeps this cheap.
            .onScrollGeometryChange(for: Int.self) { geometry in
                LayerListMetrics.firstVisibleRow(
                    scrollOffset: geometry.contentOffset.y + geometry.contentInsets.top,
                    rowHeight: rowHeight)
            } action: { _, row in
                // Not while a pick's own scroll is in flight: `follow` has
                // already asked for the pictures where it is going, and every
                // row the animation crosses would otherwise rebuild the list
                // and each row in it to ask the same question again. See
                // `followingUntil`.
                guard CACurrentMediaTime() >= scroll.followingUntil else { return }
                firstVisibleRow = row
            }
            // A list showing fewer rows than the document has fades its cut
            // edge, the way every other shortened body in the dock does. It
            // used to end on a clean cut, and a clean cut reads as the whole
            // document: after Separate into Layers on 2026-09-18 the document
            // held 24 layers, the list showed five rows, and nothing on screen
            // said so (`queue/audits/2026-09-18-separate-2-layers-list.png`).
            // This is the other half of the fold rule — what the dock OWES a
            // section it has cut short (`UX-PATTERNS.md` §3).
            //
            // Before the overlay under it on purpose: the one line the list
            // says while a style is over a row is chrome, not content, so it
            // must not fade with the rows.
            .scrollEdgeFade(isShortened: viewport < reserved - PanelAreaResize.tolerance)
            // The one line the list says while a saved style is over a row:
            // what letting go there would do, and why it would do nothing when
            // it would do nothing. Over the list rather than at the foot of the
            // whole panel, so it is a glance from the row it is about.
            .overlay(alignment: styleNoteEdge(displays, viewport: viewport)) {
                StyleRowDropNote(drop: editorState.layerRowStyleDrop)
                    .allowsHitTesting(false)
            }
            .animation(.easeOut(duration: 0.12), value: editorState.layerRowStyleDrop)

            // What the list costs BESIDES the rows. These do not scroll with
            // the list — a grab bar that scrolled away would be a grab bar you
            // could not reach — so the dock has to budget for them separately.
            VStack(spacing: 0) {
                searchCount(showing: displays.count)
                separationOffer
                multiSelectionCount
                // Not in the pane: its grip is the one control for how much
                // room the lists get, and a second bar under the rows would
                // only cap them short of room the pane already holds.
                if !inListsPane { resizeHandle(reserved: grabRange) }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { extras in
                listExtrasHeight = extras
                onMetrics?(unpressed, extras + findFieldHeight)
            }
        }
        .layersListProbe(rows: displays.map(\.name), rowHeight: rowHeight, viewport: viewport)
        .onAppear {
            onMetrics?(unpressed, listChromeHeight)
            handOverScrolling()
        }
        .onChange(of: unpressed) { _, latest in onMetrics?(latest, listChromeHeight) }
        // The Rename command asks for a row's field. Only rows this list shows
        // answer, so the Measurements list next door does not open a second
        // field on the same layer.
        // Something was picked — on the canvas, with an arrow key, by an undo
        // putting a selection back. Bring its row into view, and do nothing at
        // all when it is already there.
        .onChange(of: editorState.layersListReveal) { _, request in
            guard let request else { return }
            revealPass &+= 1
            let pass = revealPass
            settlingReveal = request
            // Next turn, and at whatever height the list has by then. The pass
            // that carries the pick is the same pass the dock re-budgets in,
            // so the height this pass was drawn at is the height the list is
            // about to stop having.
            DispatchQueue.main.async {
                follow(request, displays: displays, viewport: scroll.viewport)
            }
            // Let go of it once the dock has stopped moving. A beat, not a
            // frame: the dock builds a section that has just appeared a pass
            // after the click and shares its height out again in the pass after
            // that (`PanelSectionArrival`).
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                guard revealPass == pass else { return }
                settlingReveal = nil
            }
        }
        // ...and again at the new height, for as long as the pick is still
        // settling. A reveal is worked out from how tall the list IS, and a
        // pick can change that in the very same pass: what you picked brings
        // its own section into the dock, the dock shares its height out again,
        // and the list is left shorter than the reveal reckoned with. Aimed at
        // a list 23pt taller than the one it got, the row it brought in landed
        // just past the bottom edge — visibly wrong, and the kind of near miss
        // nobody can explain from a capture. `follow` does nothing when the row
        // is already whole on screen, so in the ordinary case this costs a
        // comparison.
        .onChange(of: viewport, initial: true) { old, height in
            scroll.viewport = height
            // The list got shorter, which is the pane of lists giving room
            // back to a pick that has grown, often well after the pick
            // itself (reading a picture's words brings its Text section in
            // and renames the rows seconds later). What is picked is brought
            // back on screen; `follow` leaves the list alone when a picked
            // row is already whole on it (2026-10-18, `PanelListsPane.drawnHeight`).
            let picked = editorState.multiSelectedLayerIDs
                .union(editorState.selectedLayerID.map { [$0] } ?? [])
            if settlingReveal == nil, height < old, Experiments.shared.layersFollowPick,
               !picked.isEmpty {
                let request = EditorState.LayersListReveal(
                    ids: picked, tick: editorState.layersListReveal?.tick ?? 0)
                DispatchQueue.main.async {
                    follow(request, displays: displays, viewport: scroll.viewport)
                }
                return
            }
            guard let request = settlingReveal else { return }
            // Next turn, not this one: a scroll already in flight swallows a
            // second one asked for beside it, and the list is left at the
            // height that asked first.
            DispatchQueue.main.async {
                follow(request, displays: displays, viewport: scroll.viewport)
            }
        }
        // A search that narrows the list has to show its FIRST result. The
        // list keeps whatever offset it had, and after a separation that
        // offset is thousands of points down: measured on a dense capture,
        // typing turned 173 rows into 33 and left the list parked at 1120pt,
        // so the five rows on screen were the LAST five results and the top of
        // the search was somewhere above the window. Every change to the query
        // goes back to the top, and clearing it does too, since the rows under
        // that old offset are not the rows that were there.
        .onChange(of: editorState.layerSearchQuery) { _, _ in
            guard Experiments.shared.findALayerEnabled else { return }
            scroll.offset = 0
            firstVisibleRow = 0
            scrollPosition.scrollTo(y: 0)
        }
        // A list that loses rows while scrolled down (an undo of Separate
        // into Layers, a delete) has to come back inside its content. Left
        // alone, the scroll view clamps its offset but the lazy stack keeps
        // the rows it built for the old one, and the pane drew no rows at all
        // over a one-layer document (separate-shadow-walk, 2026-11-10); a
        // scrollTo alone did not bring them back, so the scroll view starts
        // over. Only on the shrink that strands the offset, so a delete in a
        // long list keeps its place.
        .onChange(of: editorState.layerRows.count) { old, new in
            // A point of slack: the offset reads a fraction over zero at
            // rest, and starting the list over takes the keyboard from a
            // row being named (name-field-handback, after Make Component).
            guard new < old, scroll.offset > 1 else { return }
            let content = LayerListMetrics.naturalHeight(rowCount: new, rowHeight: rowHeight,
                                                         canvasRowHeight: canvasRowHeight)
            let furthest = max(0, content - scroll.viewport)
            guard scroll.offset > furthest + 1 else { return }
            scroll.offset = furthest
            firstVisibleRow = LayerListMetrics.firstVisibleRow(scrollOffset: furthest,
                                                              rowHeight: rowHeight)
            scrollPosition = ScrollPosition(y: furthest)
            scrollEpoch += 1
        }
        .onChange(of: editorState.layerAwaitingRename) { _, id in
            guard let id, editorState.panelRows.contains(where: { $0.id == id }),
                  let name = editorState.rowName(of: id) else { return }
            editorState.layerAwaitingRename = nil
            beginRename(id: id, name: name)
        }
    }

    /// The model being modelled shows its parts as rows under its own
    /// (`ModelPartRows`); the area counts them, so its grab bar can open it
    /// far enough to show a house's walls, floors and windows.
    private func modelPartRowsHeight(_ displays: [LayerRowDisplay]) -> CGFloat {
        guard let modeler = editorState.modeler, let id = modeler.layerID,
              !modeler.partTree.isEmpty, displays.contains(where: { $0.id == id }) else { return 0 }
        return modeler.partRowsHeight
    }

    /// Brings a span of the list (a model's part row) into view, the
    /// shortest move that shows it whole; nothing when it already shows.
    private func revealSpan(_ span: ClosedRange<CGFloat>, viewport: CGFloat) {
        let offset = scroll.offset
        guard span.lowerBound < offset || span.upperBound > offset + viewport else { return }
        let target = max(0, span.lowerBound < offset ? span.lowerBound - 8 : span.upperBound - viewport + 8)
        scroll.offset = target
        withAnimation(.easeInOut(duration: Self.followDuration)) {
            scrollPosition.scrollTo(y: target)
        }
    }

    /// Brings a picked row into view, or leaves the list exactly where it is.
    ///
    /// The arithmetic is `LayerListMetrics.revealOffset` and the rules are
    /// there: a row you can already see wins, the nearest one is the one
    /// brought in, and the move is the shortest that shows the whole row. It
    /// is worked out from the row's PLACE rather than from its frame, because
    /// the row this is usually about is one the lazy stack has never built —
    /// which is exactly what "off the bottom of a long list" means — and an
    /// unbuilt row has no frame to measure.
    private func follow(_ request: EditorState.LayersListReveal,
                        displays: [LayerRowDisplay], viewport: CGFloat) {
        let indices = request.ids.compactMap { id in displays.firstIndex { $0.id == id } }
        let content = LayerListMetrics.naturalHeight(rowCount: displays.count,
                                                     rowHeight: rowHeight,
                                                     canvasRowHeight: canvasRowHeight)
        let target = LayerListMetrics.revealOffset(rowIndices: indices,
                                                   rowHeight: rowHeight,
                                                   viewportHeight: viewport,
                                                   currentOffset: scroll.offset,
                                                   contentHeight: content)
        recordLayerReveal(rows: indices, from: scroll.offset, to: target, viewport: viewport)
        guard let target else { return }
        // Taken as read straight away: the geometry only reports back once the
        // animation has run, and a second pick arriving mid-flight has to
        // reckon from where the list is going, not from where it was.
        scroll.offset = target
        // The pictures for where the list is GOING, asked for once before it
        // sets off, and no re-deciding while it travels. A row it passes over
        // on the way is on screen for a fraction of the flight, and a picture
        // ordered for one could not land inside it anyway.
        scroll.followingUntil = CACurrentMediaTime() + Self.followDuration + Self.followSlack
        firstVisibleRow = LayerListMetrics.firstVisibleRow(scrollOffset: target,
                                                          rowHeight: rowHeight)
        withAnimation(.easeInOut(duration: Self.followDuration)) {
            scrollPosition.scrollTo(y: target)
        }
    }

    /// Which end of the list the one line about a style sits at: the end the
    /// aimed row is NOT near, so the sentence is close enough to read in the
    /// same glance and never draws over the very row it is about.
    private func styleNoteEdge(_ displays: [LayerRowDisplay], viewport: CGFloat) -> Alignment {
        guard let id = editorState.layerRowStyleDrop?.rowID,
              let index = displays.firstIndex(where: { $0.id == id }) else { return .bottom }
        let fromTop = CGFloat(index - firstVisibleRow) * (rowHeight + LayerListMetrics.spacing)
        return fromTop > viewport / 2 ? .top : .bottom
    }

    /// The inspector shows no per-layer sections for a multi-selection, so
    /// this one line is what says the panel and the canvas agree: "3 layers
    /// selected". Absent for zero or one.
    ///
    /// It also says how many of them are pieces inside a copy of a component,
    /// because those are the ones the list has no row for and so the ONE case
    /// where this number and the highlighted rows can honestly disagree:
    /// Select What Uses This on a colour worn inside a component picks the
    /// original's layers and every copy's pieces, and the list read "4 layers
    /// selected" over two highlights with nothing to explain it. The words and
    /// the rules are `LayersSelectionSummary`; a selection that stays out of
    /// copies reads exactly as it always did.
    private var multiSelectionCount: some View {
        let summary = editorState.document?
            .layersSelectionSummary(picked: editorState.multiSelectedLayerIDs)
        return Group {
            if let words = summary?.text {
                Text(words)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                    // Wraps rather than trims: the longer sentence is the one
                    // worth reading, and "4 layers selected, 2 insi…" would
                    // cut off exactly the half that is new.
                    .fixedSize(horizontal: false, vertical: true)
                    .panelReadout(words)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.leading, EditorChromeLayout.panelEdgeInset)
                    .panelEdgePadding()
                    .padding(.top, 4)
                    .playtestField("Selection")
            }
        }
    }

    /// The list, built from ONE read of the document: `editorState.layerRows`
    /// walks the tree once and hands back what each row draws, and the
    /// thumbnails come in one pass beside it. Each row is then an `.equatable()`
    /// view over plain values, so a click that moves the selection redraws the
    /// two rows whose highlight changed and leaves the rest alone. Before this,
    /// every row re-ran its body on every click and looked its own layer up by
    /// searching the whole tree, which cost the list the square of its length
    /// (measured 2026-09-04: about 0.14ms of main thread per row per click).
    ///
    /// Lazy: `LazyVStack` builds a row the first time it comes into view and
    /// keeps it after that, so opening a hundred-layer document costs the five
    /// rows the panel is showing, not a hundred context menus, drop delegates
    /// and gesture recognisers nobody is looking at.
    private func rows(_ displays: [LayerRowDisplay], viewport: CGFloat) -> some View {
        // The twist column appears only once there is something to twist open,
        // so a document with no groups is the list it always was.
        let showsTwist = Experiments.shared.layersListShowsGroups && displays.contains { $0.row.isGroup }
        let componentsEnabled = Experiments.shared.componentsEnabled
        // Both component menu items also need the row to be the selected one,
        // so folding that in here keeps every OTHER row's value unchanged when
        // these flip.
        let canMakeComponent = componentsEnabled && editorState.canMakeComponent
        let canDetachInstance = componentsEnabled && editorState.canDetachInstance
        // Pictures for the rows you can see and a few off each edge, NOT for
        // the ninety behind them: every one is a real render, so asking for
        // all of them is most of the cost of opening a big document and none
        // of the benefit. Rows outside the window draw their placeholder until
        // they come near, and the cache keeps every picture once it lands, so
        // scrolling back over ground you have covered asks for nothing.
        let window = LayerListMetrics.thumbnailWindow(rowCount: displays.count,
                                                      rowHeight: rowHeight,
                                                      firstVisibleRow: firstVisibleRow,
                                                      viewportHeight: viewport)
        let thumbnails = editorState.thumbnails(for: Array(displays[window]))
        // One drop line for two kinds of drag: a row being reordered inside
        // the list, and a picture arriving from outside it. They never happen
        // at once, and drawing them the same way is the point — the promise a
        // file gets is the promise the list already made to its own rows.
        // The row being carried and where it would land are the editor's, not
        // this view's: a drag that ends without reporting itself must still be
        // put down, and only something outside the list can notice that.
        let target = editorState.layerRowLanding ?? editorState.panelDropLanding
        // A saved style is aimed at ONE row, so only that row wears a mark. It
        // never happens at the same time as a reorder or a file: a style is the
        // app's own pasteboard type and nothing else in the air can look like
        // one.
        let styleDrop = editorState.layerRowStyleDrop
        // A row dragged in Next lifts and rides the pointer, and the list opens
        // the gap it will land in (`LayerRowDragSession`); the drag image and
        // the drop line are Current's. Either way nothing is carried while a
        // search is showing, for the reason `LayersRow.canReorder` gives.
        let lifts = Experiments.shared.draggedLayerLiftsEnabled
        let session = editorState.layerRowDrag
        func row(_ display: LayerRowDisplay, thumbnail: CGImage?) -> LayersRow {
                LayersRow(display: display,
                          thumbnail: thumbnail,
                          showsTwist: showsTwist,
                          canReorder: !editorState.isSearchingLayers && !lifts,
                          componentsEnabled: componentsEnabled,
                          offersMakeComponent: canMakeComponent && display.isSelected,
                          offersDetachInstance: canDetachInstance && display.isSelected,
                          drop: target?.targetID == display.id ? target : nil,
                          styleDrop: styleDrop?.rowID == display.id ? styleDrop : nil,
                          draftName: renamingLayerID == display.id ? renameText : nil,
                          rowHeight: rowHeight,
                          editorState: editorState,
                          renameText: $renameText,
                          renameFieldFocused: $renameFieldFocused,
                          beginRename: beginRename(id:name:),
                          commitRename: commitRename(id:),
                          cancelRename: cancelRename)
        }
        return LazyVStack(spacing: LayerListMetrics.spacing) {
            ForEach(displays) { display in
                row(display, thumbnail: thumbnails[display.id])
                    .equatable()
                    .modifier(LayerRowDragPlacement(id: display.id, session: session))
                    // A plain gesture rather than a simultaneous one, so the
                    // row's own controls (the twist, the eye, the padlock)
                    // take their clicks first and a press only becomes a
                    // carry once it moves. Measured in the list's points, so
                    // where it started names the row.
                    .gesture(carryGesture(displays), including: lifts ? .all : .subviews)
                // The model being modelled shows its parts under its row
                // (`ModelPartRows`): one list, not a second outliner.
                if let modeler = editorState.modeler, modeler.layerID == display.id,
                   !modeler.partTree.isEmpty {
                    ModelPartRows(controller: modeler, depth: display.row.depth,
                                  reveal: { span in revealSpan(span, viewport: viewport) })
                }
            }
            // The Canvas pseudo-layer: pinned at the very bottom (beneath the
            // Background it frames). Not a real layer — no eye/lock/delete/
            // reorder; selecting it puts resize handles on the canvas boundary.
            //
            // Not while a search is showing: everything in the list then is
            // something that answered what you typed, and a Canvas row sitting
            // under three results reads as a fourth one.
            if !editorState.isSearchingLayers {
                canvasRow.modifier(LayerRowDragPlacement(id: nil, session: session))
            }
        }
        // The gap a carried row will land in, under the rows, and the row
        // itself over them. Both are drawn by the stack rather than by a row,
        // so a row the lazy stack has not built (or has let go of, scrolled far
        // away) never takes the drag with it.
        .background(alignment: .top) { LayerDragGap(session: session) }
        .background { EnclosingScrollViewReader { [scroll] in scroll.scrollView = $0 } }
        .overlay(alignment: .top) {
            if let grabbed = session.grabbedID,
               let display = displays.first(where: { $0.id == grabbed }) {
                LiftedLayerRow(session: session,
                               depth: display.row.depth,
                               row: row(display, thumbnail: thumbnails[grabbed]
                                    ?? editorState.thumbnails(for: [display])[grabbed]).equatable())
            }
        }
        .coordinateSpace(.named(Self.stackSpace))
        // A click on a row answers even when the window was not the focused
        // one: the twist opens, the eye hides, the row is picked. Current gets
        // that from the drag image's own view, which takes the window's first
        // click; the lifting drag has no such view, and without this the first
        // click on a row of a window in the back only brought it forward.
        .allowsWindowActivationEvents(lifts ? true : nil)
        .padding(.horizontal, EditorChromeLayout.panelListGutter)
        .padding(.bottom, LayerListMetrics.bottomPadding)
        .onPreferenceChange(LayerRowHeightKey.self) {
            rowHeight = max(1, $0)
            scroll.rowHeight = rowHeight
        }
        .onPreferenceChange(LayerCanvasRowHeightKey.self) { canvasRowHeight = max(1, $0) }
        // Rows slide/fade on add, delete, duplicate, reorder, and on a group
        // opening or closing. Keyed on the SHAPE of the list only: a selection
        // change is not a layout change and never was animated here, and
        // neither is a search — what you typed changes how much of the list
        // you are shown, not the list, so results land the instant you type
        // rather than a hundred and seventy rows sliding per letter
        // (`LayerListSlide`).
        .animation(.spring(duration: 0.25),
                   value: LayerListSlide.key(shown: displays.map(\.row),
                                             whole: editorState.wholePanelRows,
                                             isSearching: editorState.isSearchingLayers))
    }

    /// The stack's own points, top of the first row at zero, which is what a
    /// carried row is measured in.
    static let stackSpace = "layers.stack"

    /// Press a row and move: it lifts and rides the pointer (Next). Measured
    /// in the list's own points, so the row it names is the row the press
    /// started on, and the pointer's place is right however far the list
    /// scrolls under it.
    private func carryGesture(_ displays: [LayerRowDisplay]) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.stackSpace))
            .onChanged { value in
                let session = editorState.layerRowDrag
                if !session.isCarrying {
                    guard !carryRefused else { return }
                    carryRefused = true
                    guard !editorState.isSearchingLayers, renamingLayerID == nil else { return }
                    let pitch = rowHeight + LayerListMetrics.spacing
                    let index = Int((value.startLocation.y / pitch).rounded(.down))
                    guard displays.indices.contains(index) else { return }
                    guard session.pickUp(displays[index].id,
                                         pointerY: value.startLocation.y,
                                         viewportY: value.startLocation.y - scroll.offset,
                                         rowHeight: rowHeight,
                                         spacing: LayerListMetrics.spacing,
                                         editor: editorState) else { return }
                }
                session.move(pointerY: value.location.y, viewportY: value.location.y - scroll.offset)
            }
            .onEnded { _ in
                carryRefused = false
                editorState.layerRowDrag.letGo()
            }
    }

    /// Lets a carried row scroll the list when it is held near an edge.
    private func handOverScrolling() {
        let scroll = scroll
        editorState.layerRowDrag.scroller = .init(
            offset: { scroll.offset },
            viewport: { scroll.viewport },
            contentHeight: { scroll.contentHeight },
            rowHeight: { scroll.rowHeight },
            scrollTo: { y in
                scroll.offset = y
                scroll.scrollView?.scrollContent(toTop: y)
            })
    }

    /// How long a list has to be before it is worth offering to search it.
    ///
    /// The list shows about five rows at rest and its grab bar reaches maybe
    /// fifteen, so a dozen is where scrolling starts to cost something. Under
    /// it there is no field at all: an ordinary picture with ten layers has
    /// exactly the list it has always had, and a search box over a list you
    /// can see the whole of is a control that earns nothing.
    static let findFieldAppearsOver = 12

    /// Type a few letters and the list shows only the layers whose row says
    /// them, wherever they are, including inside groups that are shut
    /// (`next-find-a-layer`). Separating a whole screenshot can put well over a
    /// hundred pieces in here, and this is how you reach one of them.
    ///
    /// It reads the names the list is ALREADY showing, so what can be searched
    /// for is exactly what can be seen: a piece of text nobody renamed is
    /// found by the words it holds.
    @ViewBuilder private var findField: some View {
        // While a model with parts is modelled it finds a part instead, and
        // shows once the parts would scroll (`ModelPartRows`).
        let parts = editorState.modellingParts ? editorState.modeler?.partTree.all.count ?? 0 : 0
        if Experiments.shared.findALayerEnabled,
           editorState.searchableLayerCount > Self.findFieldAppearsOver
            || parts > Self.findFieldAppearsOver
            || !editorState.layerSearchQuery.isEmpty {
            @Bindable var editor = editorState
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                // While a model with parts is modelled it finds a part, and
                // says so in its prompt.
                TextField("Find a layer", text: $editor.layerSearchQuery,
                          prompt: Text(editorState.modellingParts ? "Find a part" : "Find a layer"))
                    .textFieldStyle(.plain)
                    .font(.caption)
                    .focused($findFieldFocused)
                    // Escape empties the box and hands the keyboard back to the
                    // picture, the way every search field on the Mac does, so
                    // the next tool letter picks a tool rather than typing into
                    // a search nobody is reading.
                    .nameFieldKeys(canCommit: false,
                                   commit: {},
                                   revert: {
                                       editor.layerSearchQuery = ""
                                       findFieldFocused = false
                                   })
                    .playtestField(editorState.modellingParts ? "Find a part" : "Find a layer")
                if !editorState.layerSearchQuery.isEmpty {
                    Button { editor.layerSearchQuery = "" } label: {
                        // quiet on purpose: the Mac's own search field draws its clear button
                        // this light, and it is part of the field rather than a button beside it
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .panelHelp("Clear the search")
                    .playtestControl("Clear the search")
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary))
            .padding(.horizontal, EditorChromeLayout.panelListGutter)
            .padding(.bottom, 6)
        }
    }

    /// "3 of 142", under the list while a search is showing. Without it a
    /// search that finds three rows and a document that HAS three rows look
    /// exactly the same, and the second one is the one that means you typed
    /// the wrong thing.
    @ViewBuilder private func searchCount(showing: Int) -> some View {
        if let modeler = editorState.modeler, !editorState.partSearchQuery.isEmpty {
            // Parts found, of every part and group the model holds.
            let tree = modeler.partTree
            let query = editorState.partSearchQuery
            let found = tree.all.filter { $0.name.range(of: query, options: .caseInsensitive) != nil }.count
            let words = "\(found) of \(tree.all.count)"
            Text(words)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, EditorChromeLayout.panelEdgeInset)
                .panelEdgePadding()
                .padding(.top, 4)
                .panelReadout(words)
                .playtestField("Search count")
        } else if editorState.isSearchingLayers {
            let all = editorState.searchableLayerCount
            // While the words in a freshly separated screenshot are still being
            // read, "0 of 142" is a wrong answer given a second early: the
            // piece holding that word is in the list, and its row is about to
            // say so. Say what is actually happening instead
            // (`EditorState+RunWords`). Nothing found is a count like any
            // other, never a sentence (`ChromeCopyBudgetTests`).
            let words = showing == 0 && editorState.readingWordsOffPictures
                ? "Still reading the words"
                : "\(showing) of \(all)"
            Text(words)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, EditorChromeLayout.panelEdgeInset)
                .panelEdgePadding()
                .padding(.top, 4)
                .panelReadout(words)
                .playtestField("Search count")
        }
    }

    /// "580 left in the picture · Separate again", under the list, for as long
    /// as the picture last separated still has a batch in it
    /// (`next-what-a-separation-left-behind`).
    ///
    /// The picture's own row carries this too, and on a small capture that is
    /// the whole answer. On a dense one it is not: separating a page leaves the
    /// list a hundred rows long, scrolled to the pieces, and the picture's row
    /// thirty screens down. So the count also sits here, where it cannot scroll
    /// away, and the press that takes the next batch sits with it.
    ///
    /// It goes quiet the moment there is nothing more to take, rather than
    /// sitting under the list forever reading zero.
    @ViewBuilder private var separationOffer: some View {
        if let offer = editorState.separationStillOffering {
            HStack(spacing: 6) {
                Text(SeparationLeftover.stillInThePicture(offer.left.count))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .layoutPriority(1)
                    .panelReadout(SeparationLeftover.stillInThePicture(offer.left.count))
                Button(SeparationLeftover.againLabel) {
                    editorState.separateIntoLayers(id: offer.id)
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(Color.accentColor)
                .lineLimit(1)
                .playtestControl(SeparationLeftover.againLabel,
                                 detail: "Layers, \(offer.name), \(offer.left.count) left")
            }
            .panelHelp(offer.left.help)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, EditorChromeLayout.panelEdgeInset)
            .panelEdgePadding()
            .padding(.top, 4)
        }
    }

    /// A grabber under the list: drag it to resize the layer area. It is there
    /// only while the list is taller than the area's floor, since below that
    /// the list is already showing everything it has and no drag could change
    /// the picture.
    ///
    /// `reserved` is the room the area keeps, which counts the rows a shut
    /// group is hiding: the same number the area is drawn at, so the bar and
    /// the frame under it can never disagree about how far a drag may go.
    private func resizeHandle(reserved: CGFloat) -> some View {
        PanelAreaResizeHandle(maxHeight: $maxHeight,
                              area: "Layers",
                              contentHeight: reserved,
                              minHeight: Self.minHeight,
                              maxAllowedHeight: Self.maxAllowedHeight,
                              help: "Drag to resize the layers area")
    }

    private var canvasRow: some View {
        HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                    .foregroundStyle(.tertiary)
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
            .frame(width: 40, height: 30)
            Text("Canvas")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            if let size = editorState.document?.canvasSize {
                Text(verbatim: "\(Int(size.width)) × \(Int(size.height))")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }
        }
        .padding(.leading, 6)
        .panelEdgeRowPadding()
        .padding(.vertical, 4)
        .background {
            if editorState.isCanvasSelected {
                RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.25))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { editorState.selectCanvas() }
        .panelHelp("Select to resize the canvas by its edges")
        // Measured on its own because it is not shaped like a layer row and
        // the list's height arithmetic counts it separately. In a short list
        // it is on screen, so the measurement is live exactly when hugging
        // depends on it; in a long one the list is capped anyway and the
        // default carries.
        .background(GeometryReader { proxy in
            Color.clear.preference(key: LayerCanvasRowHeightKey.self, value: proxy.size.height)
        })
    }

    private func beginRename(id: UUID, name: String) {
        renameText = name
        renamingLayerID = id
        renameFieldFocused = true
    }

    private func commitRename(id: UUID) {
        guard renamingLayerID == id else { return }
        renamingLayerID = nil
        editorState.renameLayer(id: id, to: renameText)
    }

    /// Escape: the row keeps the name it had and nothing reaches history, the
    /// same thing Escape does to a frame's name on the canvas.
    private func cancelRename() {
        renamingLayerID = nil
    }
}

/// One row of the layers list, as a view that can tell when nothing about it
/// changed.
///
/// Everything the row draws arrives as a plain value and NOTHING in `body`
/// reads the editor state. The actions do, but they run on a click, long after
/// the row was drawn, so they never make the row an observer. That is what lets
/// `.equatable()` mean something: a click that moves the selection changes the
/// value of the two rows whose highlight changed, and every other row in the
/// list is skipped whole.
///
/// Keep it that way. Reaching for `editorState.something` inside `body` here
/// quietly puts every row back on the list of things a click has to redraw.
/// The mark on a row whose layer the container around it has cut off, and on a
/// shut group that is hiding one.
///
/// A container set to cut off what does not fit makes anything past its edge
/// disappear completely: the canvas stops drawing it, clicks go through where
/// it used to be, and until now the layers list showed a row that looked like
/// every other row. Somebody who dragged a label a little too far had lost it,
/// with undo as the only way back.
///
/// Scissors because that is the same word the switch uses ("Clip contents"),
/// and warm because a state to notice should not shout like an error.
///
/// It is also the way back. The mark used to name the box and then leave you
/// with three moves to choose between — drag the layer, turn off Clip contents,
/// or type a new number into the inspector — which is a lot of work to undo one
/// drag that went too far. Now the mark does whatever its own sentence tells
/// you to do: on a layer that has been cut off, one press slides it back over
/// the edge it left by; on a shut group speaking for what it is hiding, one
/// press opens the group so the marked rows are on screen.
///
/// At rest it stays a bare glyph, because most of the time it is telling you
/// something rather than asking to be pressed. The capsule under it arrives on
/// hover, which is the moment, and the only moment, somebody needs telling
/// that this one can be pressed.
struct OutOfViewMark: View {
    let outOfView: RowOutOfView
    /// This row's layer, for the sentence about what it is hiding.
    let name: String
    /// Where a walk finds this control: the list, the row, and what it says.
    let place: (String) -> String
    /// What one press does, which is whatever the tip has just promised.
    let press: () -> Void

    @State private var hovering = false

    var body: some View {
        Group {
            if isPressable {
                Button(action: press) { glyph }
                    .buttonStyle(.plain)
                    .playtestHover { hovering = $0 }
                    .playtestControl("Out of view", detail: place(state))
            } else {
                // Nothing one press could put right, so nothing that looks
                // pressable. The tip still says what happened and what would
                // fix it; a button that did the wrong thing quietly would be
                // worse than no button at all.
                glyph.playtestTarget("Out of view", kind: .row, detail: place(state))
            }
        }
        .panelHelp(outOfViewHelp)
    }

    /// Whether pressing this would do anything: a layer that can come back, a
    /// container that can be made big enough for it, or a shut group with rows
    /// to show.
    private var isPressable: Bool {
        outOfView.container == nil ? outOfView.hiddenInside > 0
                                   : outOfView.canReturn || outOfView.growsContainer != nil
    }

    private var glyph: some View {
        Image(systemName: "scissors")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.orange)
            .padding(.horizontal, 3)
            .padding(.vertical, 1)
            .background {
                if hovering { Capsule().fill(Color.orange.opacity(0.18)) }
            }
            .contentShape(Capsule())
    }

    /// The word a walk matches on, so a step can say which of the two things
    /// this mark can mean it is pressing.
    private var state: String {
        outOfView.container.map { "cut off by \($0)" } ?? "hiding \(outOfView.hiddenInside)"
    }

    private var outOfViewHelp: String {
        var lines: [String] = []
        if let container = outOfView.container {
            if outOfView.canReturn {
                lines.append(
                    "Out of view: this sits outside \(container), which is set to cut off what "
                    + "does not fit. Click to bring it back in, or turn off Clip contents on "
                    + "\(container) to show everything.")
            } else if let change = outOfView.growsContainer {
                // A layer whose container decides where it sits cannot be moved
                // back, so the press changes the container instead. It says
                // which number and what it becomes BEFORE it is pressed,
                // because that number is one somebody typed on purpose.
                lines.append(
                    "Out of view: \(container) is not big enough for everything in it and is set "
                    + "to cut off what does not fit. Click to make \(container) \(change) so "
                    + "everything fits, or turn off Clip contents on it.")
            } else {
                lines.append(
                    "Out of view: \(container) is not big enough for everything in it and is set "
                    + "to cut off what does not fit. Make \(container) bigger in the Layout "
                    + "section, or turn off Clip contents on it.")
            }
        }
        if outOfView.hiddenInside > 0 {
            lines.append(outOfView.hiddenInside == 1
                         ? "1 layer inside \(name) is out of view. Click to open \(name) and find it."
                         : "\(outOfView.hiddenInside) layers inside \(name) are out of view. "
                           + "Click to open \(name) and find them.")
        }
        return lines.joined(separator: " ")
    }
}
