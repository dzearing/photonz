import AppKit
import PhotonzCore
import SwiftUI

/// The picture itself, and nothing else around it.
///
/// This is a view of its own rather than a stretch of `EditorView.body`, and
/// the reason is measured. The canvas reads the selection — `selectedLayerID`,
/// `selectedLayerFrame`, `multiSelectedLayerIDs`, `isCanvasSelected`, the group
/// context — and while those reads sat inside `EditorView.body`, every one of
/// them made picking a layer re-run the WHOLE editor body: canvas, tool bar,
/// zoom bar, side capsules, dock. SwiftUI then re-measured every stack in the
/// window, so a click that changes an outline cost 53ms of main thread work on
/// a TWO ROW document, three frames at sixty hertz
/// (`layer-pick-latency-walk`, 2026-09-14).
///
/// Reading them in here instead means a pick re-runs this one body and hands
/// the new selection to the same NSView, which is all the canvas ever wanted.
/// Nothing else about the window is invalidated.
///
/// Keep it that way: anything added here must be something the PICTURE needs.
/// Chrome that sits over the canvas (the notice chip, the crop bar, the icon
/// previews, the measure legend) stays in `EditorView`, where it is an overlay
/// on this view.
struct EditorCanvasSurface: View {
    @Environment(EditorState.self) private var editorState

    // The handles are round the thing picked in the click's own frame, even
    // while a video plays (`EditorState.tellOfThePick`).
    var body: some View { readingThePickNow { surface } }

    private var surface: some View {
        CanvasView(image: editorState.renderedImage,
                   crispTile: editorState.crispTile,
                   crispTileViewport: editorState.crispTileViewport,
                   viewport: editorState.viewport,
                   // Keyed layers posed at the playhead, so a handle is
                   // round the picture (`canvasGeometryDocument`).
                   document: editorState.canvasGeometryDocument,
                   selection: editorState.selection,
                   selectionTargetsPixels: editorState.selectionTargetsPixels,
                   cropRect: editorState.cropRect,
                   cropAspect: editorState.cropAspect,
                   cropBounds: editorState.cropBounds,
                   backgroundFillHex: editorState.backgroundFillHex,
                   selectedLayerID: editorState.selectedLayerID,
                   selectedLayerFrame: editorState.selectedLayerFrame,
                   groupContext: editorState.groupContextID,
                   multiSelectedLayerIDs: editorState.multiSelectedLayerIDs,
                   frameRings: editorState.frameRings,
                   dragPreview: editorState.dragPreview,
                   tool: editorState.activeTool,
                   isWatching: editorState.isWatching,
                   isPreviewing: editorState.isPreviewing,
                   onPreview: { editorState.previewEvent($0) },
                   captionCloseRequest: editorState.captionCloseRequest,
                   typeInLayer: editorState.typeInLayer,
                   transformModeRequest: editorState.transformModeRequest,
                   transformResetSaid: editorState.transformResetSaid,
                   onTransformReset: { editorState.resetTransform($0, ids: [$1]) },
                   onPlaceSolid: { editorState.place($0, $1) },
                   annotationContent: editorState.activeAnnotationContent,
                   calloutShape: editorState.calloutToolShape,
                   calloutMagnification: editorState.calloutToolMagnification,
                   calloutFillOpacity: editorState.calloutToolFillOpacity,
                   lensMagnifies: editorState.lensToolMagnifies,
                   annotationStyle: editorState.activeAnnotationStyle,
                   textContent: editorState.activeTextContent,
                   measureContent: editorState.measureStyleForActiveMode,
                   measureToolMode: editorState.measureToolMode,
                   measureCandidateLevel: editorState.measureCandidateLevel,
                   measureSnapsToCenters: editorState.measureSnapsToCenters
                       && Experiments.shared.measureCenterSnapEnabled,
                   edgeMap: editorState.snappingEdgeMap,
                   lumaField: editorState.measureLumaField,
                   onViewSizeChange: { editorState.canvasViewSizeChanged($0) },
                   onViewportChange: { editorState.setViewport($0) },
                   onSelectionChange: {
                       editorState.setSelection($0, captureLayers: $1, inside: $2, run: $3)
                   },
                   onWandAt: { editorState.wandSelect(at: $0, mode: $1) },
                   onDeleteRegion: { editorState.deleteRegion() },
                   onRegionMoveBegin: { editorState.beginRegionMove(copy: $0) },
                   onRegionMoveCommit: { editorState.commitRegionMove(delta: $0) },
                   onRegionMoveCancel: { editorState.cancelRegionMove() },
                   onCropRectChange: { editorState.setCropRect($0) },
                   onCropCommit: { editorState.commitCrop() },
                   onSelectLayer: { editorState.selectLayer($0) },
                   onSelectLayerInGroup: { editorState.selectLayer($0, inGroup: $1) },
                   onReadTheWordsThenType: { editorState.readTheWordsThenType(id: $0) },
                   onStepIntoModel: { editorState.stepIntoModel(id: $0) },
                   onEditCaptionWord: { editorState.editCaptionWord(atCanvasPoint: $0) },
                   onExtendSelection: { editorState.extendSelection(toLayer: $0) },
                   onAddSweptLayers: { editorState.addSweptLayersToSelection(in: $0, inside: $1) },
                   onRenameLayer: { editorState.renameLayer(id: $0, to: $1) },
                   onRenameComponent: { editorState.renameComponent(componentID: $0, to: $1) },
                   onRenameComponentVersion: {
                       editorState.renameComponentVersion(componentID: $0, version: $1, to: $2)
                   },
                   onExitGroup: { editorState.exitGroupContext() },
                   onLeaveOriginalSpace: { editorState.leaveOriginalSpaceOnEscape() },
                   canvasMenu: { hit, context, point in
                       // The square on a moving layer's path answers first, and
                       // BEFORE the click is aimed: aiming picks whatever is
                       // under the pointer, which would take the moving layer
                       // (and its path) out of the picks (`EditorState+MotionPath`).
                       if let rows = editorState.motionPathMenuRows(at: point) { return rows }
                       // ...and so does a word of a caption: its menu is about
                       // that word (`EditorState+CaptionWords`).
                       if let rows = editorState.captionWordMenuRows(atCanvasPoint: point) { return rows }
                       editorState.aimCanvasMenu(at: hit, inside: context)
                       editorState.canvasMenuPoint = point
                       return editorState.canvasMenuRows
                   },
                   onClickedNothing: { editorState.clearLibraryPick() },
                   onPointerIconFrameChange: { editorState.pointerIconFrameID = $0 },
                   onDragBegin: { editorState.beginLayerDrag(id: $0) },
                   onFramePreview: { editorState.previewCanvasFrame(id: $0, frame: $1) },
                   onFrameCommit: { editorState.commitCanvasFrame(id: $0, frame: $1) },
                   onFlippedFramePreview: { editorState.previewCanvasFrame(id: $0, frame: $1, flipping: $2) },
                   onFlippedFrameCommit: { editorState.commitCanvasFrame(id: $0, frame: $1, flipping: $2) },
                   onDropCommit: { editorState.commitCanvasDrop(id: $0, frame: $1) },
                   onMoveSelectionPreview: { editorState.previewCanvasOrigins($0) },
                   onMoveSelectionCommit: { editorState.commitCanvasOrigins($0, joiningScreens: $1) },
                   onCopyDragPreview: { editorState.previewCopyDrag($0) },
                   onCopyDragCommit: { editorState.commitCopyDrag($0) },
                   onCopyDragCancel: { editorState.cancelCopyDrag() },
                   onTransformPreview: { editorState.previewLayerTransform(id: $0, transform: $1) },
                   onTransformCommit: { editorState.commitLayerTransform(id: $0, transform: $1) },
                   onAnnotationCommit: { editorState.addAnnotation(from: $0, to: $1) },
                   onAnnotationEndpointsCommit: { editorState.commitAnnotationEndpoints(id: $0, start: $1, end: $2) },
                   onArrowBendCommit: { editorState.commitArrowBend(id: $0, through: $1, straightWithin: $2) },
                   onZoomCalloutCommit: { editorState.addZoomCallout(from: $0, to: $1) },
                   onFrameCreate: { editorState.addFrame(from: $0, to: $1) },
                   onLensCreate: { editorState.addLensDrag(from: $0, to: $1) },
                   penPaint: editorState.armedPenPaint,
                   penStrokeWidth: editorState.armedPenStrokeWidth,
                   penKeepsOwnWidth: editorState.penKeepsOwnWidth,
                   penKeepsOwnInk: editorState.penKeepsOwnInk,
                   armedStrokeWidthIsChosen: editorState.armedStrokeWidthIsChosen,
                   brushSettings: editorState.armedBrush,
                   brushColorHex: editorState.armedBrushColorHex,
                   onBrushStroke: { editorState.addBrushStroke($0) },
                   onPathCommit: { editorState.addPath($0, following: $1) },
                   onPenHintChange: { editorState.penHint = $0 },
                   onPenCloseRefused: { editorState.penCloseRefused() },
                   onPathPreview: { editorState.previewPath($0, $1) },
                   onPathEditCommit: { editorState.commitPath($0, $1) },
                   onPathEditHintChange: { editorState.pathEditHint = $0 },
                   motionPivot: editorState.motionPivotHandle,
                   onMotionPivotBegin: { editorState.beginMotionPivotDrag() },
                   onMotionPivotMove: { editorState.previewMotionPivot(at: $0) },
                   onMotionPivotCommit: { editorState.commitMotionPivot() },
                   onMotionPivotCancel: { editorState.cancelMotionPivot() },
                   motionPath: editorState.motionPathOverlay,
                   onMotionPathBendPreview: { editorState.previewMotionPathBend(layerID: $0, segment: $1, to: $2) },
                   onMotionPathBendCommit: { editorState.commitMotionPathBend() },
                   onMotionPathBendCancel: { editorState.cancelMotionPathBend() },
                   onMotionPathStraighten: { editorState.straightenMotionPath(layerID: $0, segment: $1) },
                   onMotionPathKeyPick: { editorState.pickMotionPathKey(layerID: $0, $1, extending: $2) },
                   onMotionPathKeyMovePreview: { editorState.previewMotionPathKeyMove(layerID: $0, key: $1, to: $2) },
                   onMotionPlayToggle: { editorState.toggleMotionPreview() },
                   canPlayMotion: editorState.canPlayMotion,
                   onDocumentPlayToggle: { editorState.toggleDocumentPlayback() },
                   onDocumentStepFrames: { editorState.stepDocument(byFrames: $0) },
                   onCanvasPressed: {
                       if editorState.isWatching { editorState.notePlayerActivity() }
                       editorState.releaseTimelineKeyboard()
                   },
                   documentHasTime: editorState.documentHasTime,
                   // Read when the canvas needs it, never watched: a playing
                   // clock does not build the canvas again (`CanvasView`).
                   documentTimeMS: { [weak editorState] in editorState?.documentTimeMSUnwatched ?? 0 },
                   registerPlayingPictures: { [weak editorState] in editorState?.playingPictures = $0 },
                   onMeasureCommit: { editorState.addMeasure(from: $0, to: $1, mode: $2, headOffset: $3) },
                   onMeasureEndpointPreview: { editorState.previewMeasureEndpoints(id: $0, start: $1, end: $2, headOffset: $3, readout: $4) },
                   onMeasureEndpointCommit: { editorState.commitMeasureEndpoints(id: $0, start: $1, end: $2, headOffset: $3, readout: $4) },
                   onMeasureEndpointCancel: { editorState.cancelMeasureEndpointDrag() },
                   onCornerRadiiPreview: { editorState.previewCornerRadii(ids: [$0], $1) },
                   onCornerRadiiCommit: { editorState.commitCornerRadii(ids: [$0], $1) },
                   onSpaceTurnPreview: { editorState.previewSpaceTurn(id: $0, $1) },
                   onSpaceTurnCommit: { editorState.commitSpaceTurn(id: $0, $1) },
                   onReshapePreview: { editorState.previewLayerReshape(id: $0, $1) },
                   onReshapeCommit: { editorState.commitLayerReshape(id: $0, $1) },
                   onPerspectivePreview: { editorState.previewCameraPerspective($0) },
                   onPerspectiveCommit: { editorState.commitCameraPerspective(from: $0, to: $1) },
                   onPerspectivePopover: { editorState.placePerspectivePopover($0) },
                   perspectivePopoverAnchor: editorState.perspectivePopoverAnchor,
                   perspectivePreview: editorState.cameraPerspectivePreview,
                   onTransformGesture: { gesture in
                       if let gesture {
                           editorState.noteTransformGesture(gesture)
                       } else {
                           editorState.endTransformBarGesture()
                       }
                   },
                   onTransformBarEscape: { editorState.escapeTransformBar() || editorState.escapeKeyValues() },
                   isTransformValuesOpen: { editorState.showsTransformBar },
                   onCaptionPlacePreview: { editorState.previewCaptionPlacement(id: $0, center: $1) },
                   onCaptionPlaceCommit: { editorState.commitCaptionPlacement(id: $0, center: $1) },
                   onCaptionPlaceCancel: { editorState.cancelCaptionPlacement() },
                   onAlignmentCommit: { editorState.addAlignmentCheck(axis: $0, position: $1, span: $2) },
                   onElementSizeCommit: { editorState.addElementSize($0, neighbors: $1) },
                   onSizeBoxKept: { editorState.raiseCanvasNotice(.boxKeptAsDrawn) },
                   onGapCommit: { editorState.addGapMeasure($0) },
                   onCandidateLevelChange: { editorState.measureCandidateLevel = $0 },
                   onToolChange: { editorState.setTool($0) },
                   onTextEditBegin: { editorState.beginTextEdit(layerID: $0) },
                   textDraftShadows: { editorState.draftTextShadows(layerID: $0, content: $1) },
                   onWordingRefused: { editorState.refuseWordingEdit($0) },
                   onTextCommit: { editorState.commitTextEdit(layerID: $0, origin: $1, string: $2, maxWidth: $3) },
                   onTextCancel: { editorState.cancelTextEdit() },
                   onCaptionEditBegin: { editorState.beginCaptionEdit(layerID: $0) },
                   onCaptionCommit: {
                       editorState.commitCaptionEdit(layerID: $0, string: $1,
                                                     placement: $2, keepTool: $3)
                   },
                   onCaptionCancel: { editorState.cancelCaptionEdit() },
                   // ⌫ with keys picked on the layer's lanes takes the keys
                   // and leaves the layer (`EditorState+KeyLanes`).
                   onDeleteLayer: { id in
                       if editorState.keySelection?.layerID == id || editorState.soundLinePick?.layerID == id,
                          editorState.deletePickedKeys() { return }
                       // ...and with a zoom picked, the zoom (`EditorState+Zoom`).
                       if editorState.selectedZoom?.layerID == id {
                           editorState.removeZoomInHand()
                           return
                       }
                       editorState.deleteLayer(id: id)
                   },
                   onDeleteLayers: { ids in
                       if let zoom = editorState.selectedZoom, ids.contains(zoom.layerID) {
                           editorState.removeZoomInHand()
                           return
                       }
                       editorState.deleteLayers(ids: ids)
                   },
                   onDropImageURL: { editorState.addImageLayerOrOpen(at: $0, droppedAt: $1) },
                   onDropMediaURL: { editorState.dropMedia(at: $0, droppedAt: $1) },
                   mediaDropAnswer: { editorState.mediaDropAnswer(for: $0) },
                   onDropComponent: { componentID, version, point in
                       editorState.placeComponent(componentID: componentID, at: point,
                                                  version: version)
                   },
                   onDropDocumentImage: { imageID, point in
                       editorState.placeDocumentImage(id: imageID, at: point)
                   },
                   onComponentDragMoved: { componentID, version, point in
                       editorState.holdRoomForComponentDrag(componentID: componentID,
                                                            version: version, at: point)
                   },
                   onComponentDragEnded: { editorState.releaseRoomForComponentDrag() },
                   arrivingComponentDrawing: { componentID in
                       editorState.sharedComponent(entryID: componentID.uuidString)?
                           .drawings.first
                   },
                   originalSpaceDrop: { componentID, point in
                       editorState.originalSpaceDrop(
                           of: componentID, at: point,
                           arriving: editorState.sharedComponent(entryID: componentID.uuidString)?
                               .drawings.first)
                   },
                   originalSpaceName: { editorState.originalSpaceName },
                   onDropTextStyle: { styleID, layerIDs in
                       editorState.dropTextStyle(styleID: styleID, onLayers: layerIDs)
                   },
                   onDropImageURLIntoCollage: { url, collageID, slot in
                       editorState.dropImage(at: url, intoCollage: collageID, slot: slot)
                   },
                   onAbsorbLayerIntoCollage: { layerID, collageID, slot in
                       editorState.absorbLayer(id: layerID, intoCollage: collageID, slot: slot)
                   },
                   onSwapCollageSlots: { collageID, from, to in
                       editorState.swapCollageSlots(collageID: collageID, from, to)
                   },
                   isCanvasSelected: editorState.isCanvasSelected,
                   canvasGrid: editorState.drawnCanvasGrid,
                   iconKeylines: editorState.iconKeylinesShowing,
                   iconSnapsToUnits: editorState.iconSnapChoices.grid,
                   canvasGridOrigin: editorState.canvasGridOrigin,
                   canvasGuides: editorState.canvasGuides,
                   gridAdjust: editorState.gridAdjustment?.origin,
                   selectedGuideID: editorState.selectedGuideID,
                   onGridOriginChange: { editorState.moveGridOrigin(to: $0) },
                   onGridAdjustCommit: { editorState.commitGridAdjustment() },
                   onGridAdjustCancel: { editorState.cancelGridAdjustment() },
                   onGuidePin: { editorState.pinGuide($0) },
                   onGuideSelect: { editorState.selectGuide($0) },
                   onGuideMove: { editorState.moveSelectedGuide(to: $0) },
                   onGuideDelete: { editorState.deleteSelectedGuide() },
                   onCanvasResize: { size, anchor in
                       editorState.setCanvasSize(to: size, anchor: anchor)
                   },
                   onFillAt: { point, hit, useBackground in
                       editorState.fillLayer(at: point, hit: hit, useBackground: useBackground)
                   },
                   onComponentPlace: { editorState.placeWithComponentTool(at: $0) },
                   onFillSelected: { editorState.fillSelectedLayer(useBackground: $0) },
                   onClearBackground: { editorState.clearBackgroundLayer() },
                   onWindowChange: { editorState.canvasDidMoveToWindow($0) },
                   placingClick: editorState.clickPlacementClip != nil,
                   onPlaceClick: { editorState.placeClick(at: $0) },
                   placingMotionPivot: editorState.isPlacingMotionPivot,
                   zoomOwnsPicture: editorState.zoomOwnsPicture,
                   zoomBoxHit: { editorState.zoomBoxHit(at: $0) },
                   zoomBoxInDocument: { editorState.zoomBoxInDocument },
                   zoomFramesOnPress: { editorState.zoomFramesOnPress(at: $0) },
                   onZoomBoxDown: { editorState.zoomBoxDown(at: $0) },
                   onZoomBoxDrag: { editorState.zoomBoxDragged(to: $0) },
                   onZoomCornerLit: { if editorState.litZoomCorner != $0 { editorState.litZoomCorner = $0 } },
                   onZoomBoxRelease: { editorState.zoomBoxReleased(at: $0) },
                   onZoomBoxEscape: { editorState.zoomBoxEscape() })
            // A picked zoom's box over the whole picture (`ZoomBoxOverlay`).
            .overlay(alignment: .topLeading) { ZoomBoxOverlay() }
            // The transform values, rising out of the tool bar's Info button
            // (`TransformValuesPopover`).
            .overlay(alignment: .topLeading) { TransformValuesPopover() }
            // The camera's perspective, hung under the pill beside the chip in
            // 3D (`PerspectivePopover`).
            .overlay(alignment: .topLeading) { PerspectivePopover() }
            // The exact position and size numbers, hung off the selection
            // itself (`ExactPlacement`). Here rather than on the panel because
            // the anchor is worked out in the canvas view's own coordinates,
            // and this view IS the canvas view.
            .exactPlacementPopover(editorState)

    }
}
