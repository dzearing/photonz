// One row of the layers list: its thumbnail, name, badges and the toggles on its right.

import AppKit
import PhotonzCore
import SwiftUI

struct LayersRow: View, Equatable {
    let display: LayerRowDisplay
    /// The picture beside the name. Compared by identity: the cache hands back
    /// the very same image until the layer itself changes.
    let thumbnail: CGImage?
    /// Whether the list draws a twist column at all — it appears only once the
    /// document HOLDS a group, so a screenshot with a few annotations on it
    /// reads exactly as it always has.
    let showsTwist: Bool
    /// Whether this row can be picked up and carried to a new place in the
    /// list. False while the list is showing search results: a result is shown
    /// flat and away from its neighbours, so the row above it is not the row it
    /// would land in front of, and a drop there would put the layer somewhere
    /// nobody pointed (`next-find-a-layer`).
    let canReorder: Bool
    let componentsEnabled: Bool
    /// The two component menu items, already decided by the list.
    let offersMakeComponent: Bool
    let offersDetachInstance: Bool
    /// Where a drag hovering over THIS row would land, nil when none is.
    let drop: LayerDrop?
    /// What a saved text style held over THIS row would do, nil when none is.
    /// The row is the other obvious place to aim one, so the row has to answer
    /// before the pointer is let go.
    let styleDrop: StyleRowDrop?
    /// The draft name while this row is being renamed, nil the rest of the
    /// time. It is here so the row being typed into redraws on every keystroke
    /// and no other row does.
    let draftName: String?
    let rowHeight: CGFloat

    // Not compared. These are the ways back out to the app and they point at
    // the same state for as long as the list is on screen, so a row still
    // holding last draw's copy behaves exactly like one holding this draw's.
    let editorState: EditorState
    @Binding var renameText: String
    @FocusState.Binding var renameFieldFocused: Bool
    let beginRename: (UUID, String) -> Void
    let commitRename: (UUID) -> Void
    let cancelRename: () -> Void

    nonisolated static func == (a: LayersRow, b: LayersRow) -> Bool {
        a.display == b.display
            && a.thumbnail === b.thumbnail
            && a.showsTwist == b.showsTwist
            && a.canReorder == b.canReorder
            && a.componentsEnabled == b.componentsEnabled
            && a.offersMakeComponent == b.offersMakeComponent
            && a.offersDetachInstance == b.offersDetachInstance
            && a.drop == b.drop
            && a.styleDrop == b.styleDrop
            && a.draftName == b.draftName
            && a.rowHeight == b.rowHeight
    }

    /// The row, pickable or not. A search result is not pickable: it is drawn
    /// flat and away from its neighbours, so the row above it is not the row it
    /// would land in front of, and a drop there would put the layer somewhere
    /// nobody pointed.
    @ViewBuilder private func carrying(_ content: some View) -> some View {
        if canReorder { content.onDrag(pickUp) } else { content }
    }

    private var id: UUID { display.id }
    private var panelRow: LayerPanelRow { display.row }

    /// What a scripted walk sees this row as. The out-of-view mark is part of
    /// it, because a walk that cannot read the mark cannot prove it appeared.
    private var rowDetail: String {
        var parts = [panelRow.isGroup
                     ? (panelRow.isExpanded ? "group, open" : "group, shut")
                     : "layer"]
        if let outOfView = display.outOfView {
            parts.append(outOfView.container.map { "out of view, cut off by \($0)" }
                         ?? "hiding \(outOfView.hiddenInside) out of view")
        }
        // The same words the row prints under its name, so a walk can check
        // whether a row is the original and which look it is showing instead
        // of squinting at a picture.
        if componentsEnabled, let note = display.componentNote {
            parts.append(note.text.lowercased())
        }
        // What the picture still has in it, in the row's own words, so a walk
        // can prove the count is still there long after the pill has gone
        // rather than squinting at a picture (`SeparationLeftover`).
        if let left = display.separationNote {
            parts.append(left.text.lowercased())
        }
        // How many pieces a cut clip is in, in the row's own words, so a walk
        // can prove the count landed on the row without reading a picture of
        // a caption six points high (`ClipPiecesNote`).
        if let pieces = display.piecesNote {
            parts.append(pieces.text)
        }
        // Which half of a mask this row is, in the row's own words, so a walk
        // can prove a layer that has vanished off the canvas says where it went
        // (`LayerMaskNote`).
        if let mask = display.maskNote {
            parts.append(mask.text)
        }
        // Row, column, hug, fill: the words under the name, so a walk can read
        // the layout off the list the way a person does.
        if let layout = display.layoutNote {
            parts.append(layout.text)
        }
        return parts.joined(separator: ", ")
    }
    private var indent: CGFloat { CGFloat(display.row.depth) * LayerRowDragSession.indentPerLevel }

    /// One closure for picking this row up, so a scripted walk and a pointer
    /// start the very same drag.
    private var pickUp: @MainActor () -> NSItemProvider {
        {
            editorState.pickUpLayerRow(id)
            return NSItemProvider(object: id.uuidString as NSString)
        }
    }

    var body: some View {
        // Probe-only, and the whole point of it: a walk counts these to prove
        // the list built the rows on screen and not the ninety behind them.
        #if PHOTONZ_PLAYTEST
        let _ = ViewBuildMeter.shared.built(.layersRow)
        #endif
        carrying(content)
            // One drop destination for everything a row can be handed, because
            // SwiftUI gives the drag to the innermost target and stops there: a
            // second `onDrop` on the same row would simply hide the first. It
            // stays on while a search is showing: a colour or a saved style is
            // aimed at THIS row by name and lands on it wherever the row is
            // drawn, and with no row pickable there is no reorder in the air to
            // mis-aim.
            .onDrop(of: LayerRowDropDelegate.acceptedTypes, delegate: LayerRowDropDelegate(
                row: panelRow, rowHeight: rowHeight, editorState: editorState))
            .playtestTarget(display.name, kind: .row,
                            detail: rowDetail,
                            payload: pickUp)
    }

    private var content: some View {
        HStack(spacing: 8) {
            if showsTwist { twistControl }
            thumbnailView
            nameBlock
            // The mark that says the box this layer lives in has cut it off,
            // so a layer dragged too far is never lost with nothing anywhere
            // saying where it went.
            if let outOfView = display.outOfView {
                OutOfViewMark(outOfView: outOfView, name: display.name,
                              place: place, press: { pressOutOfViewMark(outOfView) })
            }
            Spacer(minLength: 4)
            // This layer keys itself: the one thing that says so before the
            // hand moves, on the row the eye goes to for "which layer".
            if editorState.isKeyedPicture, editorState.document?.isAnimating(layerID: id) == true {
                Image(systemName: "diamond.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(VideoKit.Palette.accent)
                    .accessibilityLabel("Has keys")
                    .panelHelp("Changes to this layer key themselves at the playhead")
                    .playtestField("Keyed \(display.name)")
                    .panelReadout("has keys")
            }
            // A shut group says how much it is hiding, so the row is not a
            // dead end you have to open to understand.
            if panelRow.isGroup, !panelRow.isExpanded, showsTwist {
                Text("\(panelRow.childCount)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
                    .panelHelp(panelRow.childCount == 1 ? "1 layer inside" : "\(panelRow.childCount) layers inside")
            }
            Button {
                editorState.toggleLayerLock(id: id)
            } label: {
                Image(systemName: display.isLocked ? "lock.fill" : "lock.open")
                    .font(.system(size: 11))
                    .frame(width: EditorChromeLayout.panelEdgeIconWidth)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.panelIcon(isOn: display.isLocked))
            .panelHelp(display.isLocked ? "Unlock Layer" : "Lock Layer")
            .playtestControl("Lock", detail: place(display.isLocked ? "locked" : "unlocked"))
            // The slot is what keeps the padlock still: shut and open are two
            // drawings of different widths, and without it locking a layer
            // slid the icon 2pt sideways.
            .panelEdgeIcon("lock", of: display.name)
            Button {
                editorState.toggleLayerVisibility(id: id)
            } label: {
                Image(systemName: display.isVisible ? "eye" : "eye.slash")
                    .font(.system(size: 11))
                    .frame(width: EditorChromeLayout.panelEdgeIconWidth)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.panelIcon(isOn: display.isVisible))
            .panelHelp(display.isVisible ? "Hide Layer" : "Show Layer")
            .playtestControl("Visibility", detail: place(display.isVisible ? "shown" : "hidden"))
            .panelEdgeIcon("eye", of: display.name)
        }
        .buttonStyle(.borderless)
        .padding(.leading, 6)
        .panelEdgeRowPadding()
        .padding(.vertical, 4)
        .padding(.leading, indent)
        .background {
            if display.isSelected {
                RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.25))
            }
        }
        .background(GeometryReader { proxy in
            Color.clear.preference(key: LayerRowHeightKey.self, value: proxy.size.height)
        })
        .overlay(alignment: .top) { dropLine(.above(id)) }
        .overlay(alignment: .bottom) { dropLine(.below(id)) }
        .overlay {
            // Dropping INSIDE outlines the group itself, so the promise is
            // "this one swallows what you are carrying", never a line that
            // could be read as "next to it".
            if drop == .inside(id) {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
            }
        }
        // A saved style held over this row. The two answers are drawn so they
        // are told apart at a glance rather than read: the accent ring the list
        // already uses for "this one takes it", and the red dashes the panel
        // already uses for "this cannot use what you are holding". The WHY is
        // one line at the foot of the panel, since a sentence will not fit in a
        // row this narrow.
        .overlay {
            if let styleDrop {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(styleDrop.lands ? Color.accentColor : Color.red.opacity(0.55),
                                  style: StrokeStyle(lineWidth: 2,
                                                     dash: styleDrop.lands ? [] : [5, 4]))
                    .background {
                        if styleDrop.lands {
                            RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.12))
                        }
                    }
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        // One tap gesture reads the modifiers itself: shift ranges from the
        // anchor row, command toggles the row, plain selects it. The
        // thumbnail's own command gesture (Select Pixels) sits above this.
        .onTapGesture {
            editorState.clickRow(id, RowClick(modifiers: NSEvent.modifierFlags),
                                 in: editorState.panelRows.map(\.id))
        }
        .contextMenu {
            LayerCommandMenu(display: display,
                             offersMakeComponent: offersMakeComponent,
                             offersDetachInstance: offersDetachInstance,
                             beginRename: beginRename,
                             editorState: editorState)
        }
    }

    /// What the row SAYS it is: the name, with the component mark beside it,
    /// and under it whether this is the original or a copy, and which version
    /// it is showing (`ComponentRowNote`).
    ///
    /// That line sits UNDER the name because side by side the two do not both
    /// fit. At the dock's own width a "Save button" with a "Disabled" chip
    /// after it left the name about 30pt, and the row read as a single
    /// ellipsis: two rows called nothing (2026-09-07). Stacked, the name has
    /// the whole width and so does the note, and the row is no taller for it,
    /// since both lines together are shorter than the thumbnail beside them
    /// and the thumbnail is what sets the row's height.
    private var nameBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if draftName != nil {
                    TextField("Layer name", text: $renameText)
                        .textFieldStyle(.plain)
                        .font(.callout)
                        .focused($renameFieldFocused)
                        .onSubmit { commitRename(id) }
                        // The field does not just close on Return, it hands the
                        // keyboard to the picture. Closing alone leaves the
                        // keyboard on the window, where a tool letter does nothing
                        // at all — a quieter version of the same trap.
                        .nameFieldKeys(commit: { commitRename(id) }, revert: cancelRename)
                        .onChange(of: renameFieldFocused) { _, focused in
                            if !focused { commitRename(id) }
                        }
                } else {
                    Text(display.name)
                        .font(.callout)
                        .lineLimit(1)
                        .foregroundStyle(display.isVisible ? .primary : .tertiary)
                        .onTapGesture(count: 2) { beginRename(id, display.name) }
                }
                // The mark that says this group is a component. It sits with the
                // name rather than out at the edge, because it is part of what the
                // row IS, not one more thing you can do to it. Filled is the
                // original, outlined is a copy that follows it.
                if componentsEnabled, display.isMainComponent || display.isComponentInstance {
                    ComponentMark(isInstance: display.isComponentInstance)
                }
            }
            // Every copy of a component carries the component's NAME, so
            // without this line an original with two copies beside it is three
            // rows all called Save Button and the only difference between them
            // is a nine point mark (2026-09-13). One word says which one you
            // are about to edit, and the version a drawing is showing rides on
            // the end of it rather than taking a line of its own.
            // A component that is also a stack says both on the one line, so
            // the row is no taller for it: "Original" and then "row".
            let component = componentsEnabled ? display.componentNote : nil
            if component != nil || display.layoutNote != nil {
                HStack(spacing: 4) {
                    if let note = component {
                        Text(note.text)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .panelHelp(note.help(rowName: display.name))
                    }
                    if let layout = display.layoutNote { layoutNote(layout) }
                }
            }
            // What Separate into Layers left in THIS picture, kept where the
            // notice pill cannot keep it (`SeparationLeftover`). The count
            // first and the offer second, so the narrow row truncates the tail
            // and never the number.
            if let left = display.separationNote { separationNote(left) }
            // How many pieces this clip has been cut into. The list is the
            // same layers read a different way as the timeline, and a cut
            // adds a piece rather than a row (D18 item 3), so without this
            // line a recording chopped into six reads here exactly like one
            // nobody has touched.
            if let pieces = display.piecesNote {
                Text(pieces.text)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .panelHelp(pieces.help)
            }
            // Which half of a mask this row is. A layer spent as the mask of
            // the one above it draws none of its own pixels, so without this
            // line the row of a layer that has just vanished off the canvas
            // looks exactly as it did, thumbnail and all (`LayerMaskNote`).
            if let mask = display.maskNote { maskNote(mask) }
        }
    }

    /// How auto layout treats this row (`StackRowNote`): row, column or grid
    /// on a group that arranges itself, hug, fill or fixed on a piece of a
    /// stack. The mock's quiet mono word (`ui-autolayout.html` `.lmeta`), so
    /// the layout reads down the list without picking each thing. The mock
    /// turns it accent on a picked row; here it stays the secondary label
    /// colour, because nine points of accent over the row's own accent wash
    /// is the kind of pairing that stops being legible.
    private func layoutNote(_ note: StackRowNote) -> some View {
        Text(note.text)
            .font(.system(size: 9.5, design: .monospaced))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .panelHelp(note.help)
    }

    /// The line that says this row is half of a mask, with an arrow saying
    /// which half.
    ///
    /// The arrow points at the OTHER row, which is always the next one: up from
    /// the layer being spent as the shape, down from the layer being cut to it.
    /// It is there because the two lines start with nearly the same word, and a
    /// glance down a list of rows should not have to read them to tell which
    /// way round the pair is.
    @ViewBuilder
    private func maskNote(_ mask: LayerMaskNote) -> some View {
        HStack(spacing: 3) {
            Image(systemName: mask.role == .theMask ? "arrow.up" : "arrow.down")
                .font(.system(size: 8, weight: .semibold))
            Text(mask.text)
                .font(.caption2)
                .lineLimit(1)
        }
        .foregroundStyle(.secondary)
        .panelHelp(mask.help)
    }

    /// The second line on a picture that has been taken apart: how many pieces
    /// are still in it.
    ///
    /// A READOUT and not a control, which is a width decision rather than a
    /// taste. The slot is about 95 points once the thumbnail, the padlock and
    /// the eye have taken theirs, and "365 left" with a Separate again beside it
    /// needs half as much again — the button came out reading "Separate agai…".
    /// So the press lives under the list, where there is a whole row's width for
    /// it (`LayersListView.separationOffer`), and this line does the one job the
    /// list foot cannot: it stays with THIS picture, whatever is separated next.
    /// The row's own right click menu still carries the command.
    @ViewBuilder
    private func separationNote(_ left: SeparationLeftover) -> some View {
        Text(left.text)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .panelHelp(left.help)
    }

    /// The twist-open control, in a fixed slot so every row's thumbnail lines
    /// up whether or not the row is a group.
    @ViewBuilder
    private var twistControl: some View {
        if panelRow.isGroup {
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(panelRow.isExpanded ? 90 : 0))
                .frame(width: 12, height: 12)
                .contentShape(Rectangle())
                // High priority so the twist wins over the row's own tap: a
                // click on the chevron opens the group, it does not also
                // reselect the row under the pointer.
                .highPriorityGesture(TapGesture().onEnded {
                    withAnimation(.spring(duration: 0.2)) {
                        editorState.toggleGroupExpanded(id: id)
                    }
                })
                .panelHelp(panelRow.isExpanded ? "Hide what is inside" : "Show what is inside")
                // The only way a walk has of opening a group: every row inside
                // a shut one is unbuilt, so nothing below it can be named until
                // this has been pressed.
                .playtestControl("Twist", detail: place(panelRow.isExpanded ? "open" : "shut"))
        } else {
            Color.clear.frame(width: 12, height: 12)
        }
    }

    /// Where a control on this row lives, in the words a walk names it by: the
    /// list, this row, and what the control is saying right now.
    ///
    /// The NAME of an eye stays "Visibility" whichever way it is pointing, so a
    /// walk can press the same thing twice; the part that changes under it goes
    /// here, the way a picker segment says "already on Fixed". It is also what
    /// a press step's `in` matches, so `in: "Label"` reaches this row's eye and
    /// no other row's.
    private func place(_ state: String) -> String {
        "Layers, \(display.name), \(state)"
    }

    /// The mark keeps its own promise. A layer the box around it swallowed
    /// comes back; a shut group that is speaking for something it is hiding
    /// opens, so the row wearing the real mark is on screen to be pressed in
    /// turn. Two presses at the very worst, from a mark somebody noticed
    /// without going looking.
    private func pressOutOfViewMark(_ outOfView: RowOutOfView) {
        if outOfView.container != nil {
            // The layer's own move first, always: moving one layer is a smaller
            // change than resizing the box around it, and only where the layer
            // has no position of its own does the container grow instead.
            if outOfView.canReturn {
                editorState.bringLayerIntoView(id: id)
            } else {
                editorState.makeRoomForLayer(id: id)
            }
        } else {
            withAnimation(.spring(duration: 0.2)) { editorState.toggleGroupExpanded(id: id) }
        }
    }

    private var thumbnailView: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4)
                .fill(.quaternary)
            if display.isCaptions {
                // The words on it come and go with the playhead, so a picture
                // of one moment says less than the mark the timeline uses.
                Image(systemName: "captions.bubble")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
            } else if let thumbnail {
                Image(decorative: thumbnail, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                    .padding(1)
            } else if display.isSound {
                // A piece of sound draws nothing, so there is no picture of it
                // to show. A blank grey square in the slot reads as a layer
                // that failed to render; a waveform reads as what it is.
                Image(systemName: "waveform")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 40, height: 30)
        .contentShape(Rectangle())
        // ⌘-click on the THUMBNAIL loads the layer's opaque pixels as a
        // selection (Photoshop's load-transparency lives on the thumbnail
        // too); on the rest of the row command-click toggles the row instead.
        .highPriorityGesture(
            TapGesture().modifiers(.command).onEnded { editorState.selectLayerPixels(id: id) }
        )
        // A double click on a modelled solid's THUMBNAIL steps into it, as
        // Photoshop opens a smart object from its thumbnail; the name still
        // renames (`ModelerDoor`).
        .simultaneousGesture(TapGesture(count: 2).onEnded { editorState.stepIntoModel(id: id) })
        .playtestControl("\(display.name) thumbnail", detail: "Layers")
        .panelHelp("Command-click to select the layer's pixels")
    }

    /// The line that says a drop will land beside a row rather than inside it.
    /// It starts at that row's indent, which is how it names the list the
    /// layers are about to join: a line at the far left means back out on the
    /// canvas.
    @ViewBuilder
    private func dropLine(_ wanted: LayerDrop) -> some View {
        if drop == wanted {
            Capsule()
                .fill(Color.accentColor)
                .frame(height: 2)
                .padding(.leading, indent + 6)
                .padding(.trailing, 6)
        }
    }

}
