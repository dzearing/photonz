// The commands that act on a layer, in the order a menu shows them.
//
// ONE list, shown in two places: the row in the layers list, and the layer
// itself on the picture. They were never allowed to disagree — the same command
// under two names, or with two shortcuts printed against it, is one feature
// learned twice — so the list is written here as plain rows (`MenuRow`) and the
// two surfaces only draw it.
//
// What it acts on is decided before it opens, not in here: a row menu reads
// `EditorState.rowMenuTargets`, and the canvas reads `CanvasMenuAim`, which is
// the same rule plus "a right click picks what you point at". By the time these
// rows are built, "this layer" means the same thing either way.
//
// A command a layer cannot take is ABSENT, not dimmed: the menu should never
// carry a dead row whose reason has to be hunted for. The exceptions are the
// two rows whose reason is IN the menu — Paste Look with nothing copied, and
// Delete on a locked layer with the Locked toggle directly above it.

import AppKit
import PhotonzCore
import SwiftUI

enum LayerCommandList {

    /// Every row the menu about `display` should carry.
    ///
    /// `beginRename` is nil where there is nowhere to type: the name is edited
    /// in place in the layers list, so the list passes its own field and the
    /// canvas passes nothing rather than offering a row that does nothing.
    @MainActor
    static func rows(for display: LayerRowDisplay,
                     offersMakeComponent: Bool,
                     offersDetachInstance: Bool,
                     beginRename: ((UUID, String) -> Void)?,
                     aimedAt point: CGPoint? = nil,
                     editorState: EditorState) -> [MenuRow] {
        let id = display.id
        var rows: [MenuRow] = []

        // A recording or a sound in a document with time is a clip, and the
        // first thing anybody does to a clip is cut it: the same Split at
        // Playhead its bar on the timeline offers, on the same key.
        if editorState.documentHasTime, let layer = editorState.document?.layer(id: id),
           layer.time != nil, layer.movie != nil || layer.sound != nil {
            rows.append(.command("Split at Playhead", EditorState.TimelineMenuKeys.split,
                                 enabled: editorState.canSplitClip(id)) {
                editorState.selectLayer(id)
                editorState.run(.splitAtPlayhead)
            })
            // ...and the two things you do to a PICTURE at a moment: hold it,
            // and push in on it. On the canvas the push aims at the spot you
            // right clicked.
            if layer.movie != nil, let time = layer.time {
                let piece = layer.clipPieces?.pieceIndex(atMS: editorState.documentTimeMS - time.inMS) ?? 0
                rows.append(editorState.freezeFrameMenuRow(layerID: id, piece: piece,
                                                           enabled: time.contains(ms: editorState.documentTimeMS)))
                rows.append(contentsOf: editorState.punchInMenuRows(layerID: id, around: point))
                // A label on a line pinned to the spot right clicked, which
                // keeps pointing at it through zooms and camera moves
                // (`FootagePin.swift`).
                if let point, editorState.canAddCallout(toClip: id) {
                    rows.append(.command(Callout.title) { editorState.addCallout(toClip: id, at: point) })
                }
                // The recording's own clicks, made by a product-shot pointer.
                if editorState.canAddPointerFromClicks(id) {
                    rows.append(.command("Add Pointer from Clicks") { editorState.addPointerFromClicks(id) })
                }
            }
            rows.append(.separator)
        }
        // Words, clip art or a component placed in time: how it comes on and
        // goes off, the same two rows its bar on the timeline offers.
        let animate = editorState.titleAnimationMenuRows(layerID: id)
        if !animate.isEmpty {
            rows.append(contentsOf: animate)
            rows.append(.separator)
        }
        // On the canvas of a video and on no track: back onto the timeline,
        // from the playhead, on a row of its own (`EmptyTracks.swift`).
        if editorState.canPutOnTimeline(id) {
            rows.append(.command("Put on Timeline") { editorState.putLayerOnTimeline(id) })
            rows.append(.separator)
        }
        // On the canvas of a video: a product-shot pointer's click at the
        // spot right-clicked, which is usually over the screenshot it presses
        // (`EditorState+Pointer`). Not in the layers list, which has no spot.
        let pointerRows = editorState.pointerClickMenuRows(at: point)
        if !pointerRows.isEmpty {
            rows.append(contentsOf: pointerRows)
            rows.append(.separator)
        }

        // An arrow: how it is drawn, and a new hand for a hand-made one. On
        // the whole selection when the arrow you right clicked is part of it,
        // like every other row here (`ArrowStyle.swift`).
        // Its label's chip style sits beside it, in the same group.
        var arrowRows = editorState.arrowStyleMenuRows(id: id)
        // A measurement's readout wears the same chip, so it offers the same
        // submenu.
        let chipRows = editorState.chipStyleMenuRows(id: id) + editorState.measureChipStyleMenuRows(id: id)
        if !chipRows.isEmpty {
            if arrowRows.isEmpty { arrowRows = chipRows + [.separator] }
            else { arrowRows.insert(contentsOf: chipRows, at: arrowRows.count - 1) }
        }
        rows.append(contentsOf: arrowRows)
        // A bent arrow straightens from here too (`ArrowBend.swift`).
        rows.append(contentsOf: editorState.arrowBendMenuRows(id: id))

        // ⌘D is Photoshop's Deselect and the app's, so it never duplicated
        // anything. ⌘J (New Layer via Copy) duplicates the picked layer when
        // no marquee is up, which is the key the timeline's Duplicate prints.
        let duplicateKey: MenuShortcut = Experiments.shared.menuKeysDoWhatTheySayEnabled
            ? .command("j") : .command("d")
        rows.append(.command("Duplicate", duplicateKey) { editorState.duplicateLayer(id: id) })
        // Its reflected copy, right under the plain one: the second half of
        // a symmetrical drawing, placed by arithmetic (`MirrorAcrossCenter`).
        if editorState.canMirrorRowAcrossCenter(id: id) {
            rows.append(.command(MirrorAcrossCenter.title, .commandShift("m")) {
                editorState.mirrorRowAcrossCenter(id: id)
            })
        }
        // And the middle of its frame, as the icon mock's Layers panel menu
        // pairs them (`CenterOnArtboard.swift`).
        if editorState.canCenterRowOnArtboard(id: id) {
            rows.append(.command(CenterOnArtboard.title) { editorState.centerRowOnArtboard(id: id) })
        }
        // Photoshop's Copy SVG, on the layer menu where it keeps it: the code
        // of the frame this is or lives in, else the whole drawing. Absent on
        // a picture, which has no code to give.
        if editorState.canCopySVG(around: id) {
            rows.append(.command("Copy SVG") { editorState.copySVG(around: id) })
            // The same code, tried in a page: a button that plays it on
            // hover, real sizes, light and dark (`EditorState+WebPreview`).
            rows.append(.command("Preview as Web Page") { editorState.previewWebPage(around: id) })
        }
        // Where Photoshop keeps them, under the names it uses for the same
        // pair, so the two moves that make one shape match another are one
        // right click away (`EditorState+Look.swift`).
        if Experiments.shared.copyALookEnabled {
            rows.append(.command("Copy Look") { editorState.copyLookOfRow(id: id) })
            rows.append(.command("Paste Look",
                                 enabled: editorState.canPasteLookOntoRow(id: id)) {
                editorState.pasteLookOntoRow(id: id)
            })
        }
        // Actions live where you click: the way into animating, on the layer.
        rows.append(contentsOf: editorState.addKeyMenuRows(layerID: id))
        rows.append(.command("Select Pixels") { editorState.selectLayerPixels(id: id) })
        rows.append(.command("Merge Down", .command("e"),
                             enabled: editorState.canMergeDown(id: id)) { editorState.mergeDown(id: id) })
        // Before "Turn Into Picture", because it is the gentler of the two: one
        // keeps the shape editable and takes away only its being a rectangle,
        // the other makes it pixels. A row that cannot take it does not show it
        // (`ShapeToPath.swift`). Not gated on THIS layer having an outline:
        // with three picked the command acts on all of them, so a picture right
        // clicked alongside two lines still offers it and leaves the picture
        // alone.
        // The row says what it will do to THIS selection: Turn Into Path while
        // something still has to be turned, Join Paths over two outlines
        // already drawn with the Pen, Close Path over one of them on its own
        // (`EditorState+LayerOps.turnIntoPathMenuItem`).
        if editorState.canTurnLayerIntoPath(id: id) {
            // ...printing ⇧⌘J when it is Close Path… and the key would run
            // this very row on this very selection.
            let closeKey: MenuShortcut? = editorState.shiftCommandJClosesRow(id: id)
                ? .commandShift("j") : nil
            rows.append(.command(editorState.turnIntoPathMenuItem(id: id), closeKey) {
                editorState.turnLayerIntoPath(id: id)
            })
        }
        // The four ways two shapes become one, on the menu where every other
        // command about a layer already lives (`PathCombining.swift`). Absent
        // rather than dimmed when there are not two shapes to combine.
        if editorState.canCombineLayers(id: id) {
            rows.append(.submenu(PathCombine.menuItem,
                                 PathCombine.Operation.allCases.map { operation in
                                     .command(operation.title) {
                                         editorState.combineLayers(id: id, operation)
                                     }
                                 }))
        }
        // A text and a path picked together: the words go onto the curve.
        // Absent rather than dimmed, like every row here.
        if editorState.canPutTextOnPath(id: id) {
            rows.append(.command(EditorState.putTextOnPathTitle) { editorState.putTextOnPath(id: id) })
        }
        // Join under the name the icon mock gives it, and a line turned into
        // the filled shape it draws (`OutlineStroke.swift`), beside Combine
        // Shapes. Absent rather than dimmed, like every row here.
        if editorState.canUnionRow(id: id) {
            rows.append(.command(PathCombine.unionTitle, .commandOption("u")) {
                editorState.unionRow(id: id)
            })
        }
        if editorState.canOutlineRowStroke(id: id) {
            rows.append(.command(OutlineStroke.title, .commandShift("o")) {
                editorState.outlineRowStroke(id: id)
            })
        }
        // Not gated on THIS layer being a shape, for the same reason Turn Into
        // Path is not: with three picked the command acts on all of them, so a
        // picture right clicked alongside two rectangles still offers it and
        // leaves the picture alone.
        if editorState.canRasterizeLayer(id: id) {
            rows.append(.command(RasterizePrompt.menuItem) { editorState.rasterizeLayer(id: id) })
        }
        // On a PICTURE, including the locked Background, which is what a person
        // actually right clicks when they want a screenshot taken apart (Next,
        // `next-separate-into-layers`).
        if editorState.canSeparateIntoLayers(id: id) {
            rows.append(.command("Separate into Layers") { editorState.separateIntoLayers(id: id) })
            rows.append(.command("Rebuild as Pieces") { editorState.rebuildAsPieces(id: id) })
            // Directly under it, because it is the next thing you want on the
            // layers Separate just made: the run is on its own layer, and now
            // the words in it become words you can retype.
            // On the whole selection when the row you right clicked is part of
            // it, like every other row of this menu (`rowMenuTargets`): picking
            // five labels and asking for the words must not hand back one.
            rows.append(.command("Turn into Text") { editorState.turnIntoTextForRow(id: id) })
        }
        rows.append(.separator)
        // Group and Ungroup, on Photoshop's keys, directly above the arrange
        // commands so the structure commands sit together, which is the order
        // the Layer menu already uses. They act on the whole selection when the
        // layer you right clicked is part of it, so picking three and right
        // clicking one of them makes one group of the three; on something
        // outside the selection there is nothing to group, and a row that
        // cannot act is absent rather than dimmed.
        if editorState.canGroupRow(id: id) {
            rows.append(.command("Group", .command("g")) { editorState.groupRow(id: id) })
        }
        if editorState.canUngroupRow(id: id) {
            rows.append(.command("Ungroup", .commandShift("g")) { editorState.ungroupRow(id: id) })
        }
        // Right under them, as in the Layer menu: a stack is a group that
        // arranges itself, so it is reached for at the same moment
        // (`ui-autolayout.html` puts it first in the Layers menu too).
        if editorState.canStackRow(id: id) {
            rows.append(.command(LayersPanelHeader.MenuRow.stackTitle, .commandControl("g")) {
                editorState.stackRow(id: id)
            })
        }
        rows.append(.command("Bring to Front", .commandShift("]")) { editorState.bringLayerToFront(id: id) })
        rows.append(.command("Bring Forward", .command("]")) { editorState.bringLayerForward(id: id) })
        rows.append(.command("Send Backward", .command("[")) { editorState.sendLayerBackward(id: id) })
        rows.append(.command("Send to Back", .commandShift("[")) { editorState.sendLayerToBack(id: id) })
        // Flip, beside the other commands that change where a thing faces,
        // flat as Figma's right-click has them. No keys: Photoshop gives its
        // Edit ▸ Transform pair none (UX-PATTERNS §7). On the whole selection
        // when the layer is part of it, about the middle of all of it.
        if editorState.canFlipRow(id: id) {
            rows.append(.separator)
            rows.append(.command(FlipAxis.horizontal.title) { editorState.flipRow(id: id, .horizontal) })
            rows.append(.command(FlipAxis.vertical.title) { editorState.flipRow(id: id, .vertical) })
        }
        // Turning it in space (`video-depth.html`, "Right-click a layer: the
        // same three" as the Layer menu), on the whole selection when the
        // layer is part of it.
        let turnable = editorState.spaceRowTargets(id)
        if !turnable.isEmpty {
            rows.append(.separator)
            if Experiments.shared.transformModesEnabled {
                // The selection chip's Reset 3D: tip, swing and depth.
                rows.append(.command("Reset 3D",
                                     enabled: editorState.canResetTransform(.space, ids: turnable)) {
                    editorState.resetTransform(.space, ids: turnable)
                })
            } else {
                rows.append(.command("Reset 3D Rotation",
                                     enabled: editorState.document?.hasSpaceRotation(layerIDs: turnable) ?? false) {
                    editorState.resetSpaceRotation(ids: turnable)
                })
            }
            rows.append(.command("Bring Nearer", .commandOption("]")) {
                editorState.pushDepth(nearer: true, ids: turnable)
            })
            rows.append(.command("Send Further", .commandOption("[")) {
                editorState.pushDepth(nearer: false, ids: turnable)
            })
            // The lens points the eye at this one (`FocusOnThis.swift`): it
            // stays sharp and the rest falls soft, racks to it, or follows it.
            if editorState.canFocusOnLayers {
                rows.append(.command("Focus on This") { editorState.focusOn(layer: id) })
                if editorState.documentHasTime {
                    rows.append(.command("Pull Focus to This") { editorState.pullFocus(to: id) })
                    rows.append(.toggle("Follow with Focus", isOn: editorState.focusFollows(id)) {
                        editorState.toggleFollowFocus(id)
                    })
                }
            }
            // Words, a shape or a logo pushed back into a solid, or flat again
            // (`LayerExtrusion.swift`), the Layer menu's pair.
            if Experiments.shared.droppingMedia, let layer = editorState.document?.layer(id: id), layer.canExtrude {
                if layer.extrusion != nil {
                    rows.append(.command("Remove 3D Extrusion") { editorState.setExtrusion(nil, on: id) })
                } else {
                    rows.append(.command("New 3D Extrusion") {
                        editorState.setExtrusion(Extrusion.standard(for: layer), on: id)
                    })
                }
            }
            // A picture or clip shown inside a device, or out of it again
            // (`DeviceFrame.swift`), the Layer menu's Show in Device.
            if Experiments.shared.droppingMedia, let layer = editorState.document?.layer(id: id), layer.canWearDevice {
                if layer.device != nil {
                    rows.append(.command("Remove from Device") { editorState.setDevice(nil, on: id) })
                } else {
                    rows.append(.submenu("Show in Device", DeviceKind.allCases.map { deviceKind in
                        .command(deviceKind.title) { editorState.setDevice(DeviceFrame(kind: deviceKind), on: id) }
                    }))
                }
            }
            // A 3D model placed in one press, the two buttons on its
            // selection chip (`EditorState+SolidPlacement`).
            rows += editorState.placeSolidRows(for: id)
            // Words, a picture or a clip put on one of a solid box's faces,
            // part of it from then on (`SolidFace.swift`).
            rows += editorState.putOnFaceRows(for: id)
            // A set of pieces (a rebuilt capture, any group) comes apart in
            // depth, or goes back together if it is apart.
            if let document = editorState.document, document.canPullApart(groupID: id) {
                if document.isPulledApart(groupID: id, atDocumentTimeMS: editorState.documentTimeMS) {
                    rows.append(.command("Put Back Together") { editorState.putBackTogether(groupID: id) })
                } else {
                    rows.append(.command("Pull Apart") { editorState.pullApart(groupID: id) })
                }
            }
            // One piece of a set (a card, a panel) comes forward whole.
            if let document = editorState.document, Experiments.shared.turnInDepthEnabled,
               let piece = document.pullOutPiece(for: id),
               !document.isPulledApart(groupID: document.parentID(of: piece) ?? piece,
                                        atDocumentTimeMS: editorState.documentTimeMS) {
                rows.append(.command("Pull Out") { editorState.pullOut(pieceID: id) })
            }
            // A spotlight's area of the recording floats forward off it, or
            // several picked spotlights' areas as an exploded view.
            if editorState.liftOutTargets.contains(id), editorState.canLiftOut {
                rows.append(.command("Lift Out") { editorState.liftOut() })
            }
            // The piece clicked as a performance: the pointer dances in and
            // presses it, it pops, the pieces like it step back.
            if let document = editorState.document, Experiments.shared.turnInDepthEnabled,
               Experiments.shared.productPointerEnabled, document.canClickIt(id) {
                rows.append(.command("Click It") { editorState.clickIt(pieceID: id) })
            }
            // The set re-composed for one shot about this piece: only the
            // compositions that apply to it.
            if let document = editorState.document, Experiments.shared.turnInDepthEnabled {
                let offered = ShotComposition.allCases.filter { document.canComposeShot($0, for: id) }
                if !offered.isEmpty {
                    rows.append(.submenu(ComposeShot.title, offered.map { composition in
                        .command(composition.title) { editorState.composeShot(composition, for: id) }
                    }))
                }
            }
            if editorState.canSimplifyPieces {
                rows.append(.command("Simplify") { editorState.simplifyPieces() })
            }
        }
        // Only where it IS out of view, which is the only place it would do
        // anything. Same move as the mark on the row, named, for anybody who
        // goes to the menu before they go to a small orange glyph.
        if display.outOfView?.canReturn == true {
            rows.append(.separator)
            rows.append(.command("Bring into View") { editorState.bringLayerIntoView(id: id) })
        } else if let container = display.outOfView?.container,
                  display.outOfView?.growsContainer != nil {
            // It names the container because that is the thing that changes.
            rows.append(.separator)
            rows.append(.command("Make \(container) Fit") { editorState.makeRoomForLayer(id: id) })
        }
        rows.append(.separator)
        // The user's own suggestion for where these went: right click the layer
        // and ask for the numbers (`ExactPlacement`). It acts on the whole
        // selection when what you right clicked is part of it, like everything
        // else in this menu.
        if Experiments.shared.geometryFieldsEnabled {
            rows.append(.command(ExactPlacement.menuItem) {
                if !display.isSelected {
                    editorState.clickRow(id, .plain, in: editorState.panelRows.map(\.id))
                }
                editorState.openExactPlacement()
            })
        }
        rows.append(.separator)
        if let beginRename {
            rows.append(.command("Rename") { beginRename(id, display.name) })
        }
        if offersMakeComponent {
            rows.append(.command("Make Component", .commandOption("k")) { editorState.makeComponent() })
        }
        if offersDetachInstance {
            // A copy's two verbs, the way Figma's right-click offers them: go
            // and change every copy, or let this one go its own way (the
            // user's note on 2026-09-20: "you can right click and make unique").
            if editorState.canEditPickedOriginal {
                rows.append(.command(OriginalSpaceCopy.menuEdit) { editorState.editPickedOriginal() })
            }
            rows.append(.command("Make Unique", .commandOption("b")) { editorState.detachInstance() })
        }
        // Only on an original, and only when it would work: a row that means
        // nothing on the layer you right clicked is a row people hunt the
        // reason for.
        if display.isMainComponent, editorState.canAddComponentVersion {
            rows.append(.command(editorState.selectedComponentVariantWording.addCommand) {
                editorState.addComponentVersion()
            })
        }
        // Only on a piece of an original that has other looks, and it names
        // them, so the row answers "what would this touch" before it is
        // pressed. Same rule as the Layer menu.
        if let title = editorState.applyToOtherComponentVersionsTitle {
            rows.append(.command(title, enabled: editorState.canApplyToOtherComponentVersions) {
                editorState.applyToOtherComponentVersions()
            })
        }
        // Settings, not actions: the row says what it IS and wears a checkmark,
        // so the menu reads the same whichever state the layer is in and the
        // Delete below it never shifts under the pointer (MenuToggleNames).
        rows.append(.toggle(MenuToggleNames.layerVisible, isOn: display.isVisible) {
            editorState.toggleLayerVisibility(id: id)
        })
        rows.append(.toggle(MenuToggleNames.layerLocked, isOn: display.isLocked) {
            editorState.toggleLayerLock(id: id)
        })
        rows.append(.separator)
        // Dimmed on a locked layer, with the Locked toggle right above it: the
        // way out of the greyed row is the line you just read.
        rows.append(.command("Delete", .commandDelete,
                             enabled: !display.isLocked, destructive: true) {
            editorState.deleteLayer(id: id)
        })
        return rows
    }
}

/// The layers list's own row menu, drawn by SwiftUI from the list above.
struct LayerCommandMenu: View {
    let display: LayerRowDisplay
    /// The two component rows, already decided by the list: both need the layer
    /// to be part of the selection, because they act on the selection.
    let offersMakeComponent: Bool
    let offersDetachInstance: Bool
    let beginRename: ((UUID, String) -> Void)?
    let editorState: EditorState

    var body: some View {
        MenuRowsView(rows: LayerCommandList.rows(for: display,
                                                 offersMakeComponent: offersMakeComponent,
                                                 offersDetachInstance: offersDetachInstance,
                                                 beginRename: beginRename,
                                                 editorState: editorState))
    }
}
