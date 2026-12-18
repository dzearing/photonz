import AppKit
import PhotonzCore
import PhotonzRender
import SwiftUI

// Drawing the canvas: the composite, the selection, the handles, the crop
// chrome, the marquee, the drag sprite and the snap guides. Everything here
// reads state and writes Core Animation layers. Split out of CanvasView.swift;
// `CanvasNSView`'s stored properties still live there.

extension CanvasNSView {
    // MARK: Display

    /// Everything the canvas is showing, in one call, from the SwiftUI view
    /// that owns it — and that is the ONLY caller. None of these carry a
    /// default on purpose: a defaulted argument here is a piece of the canvas
    /// that a second caller can silently switch off by not mentioning it,
    /// which is exactly how a pinch used to take the grid out. Anything that
    /// changes only part of the canvas gets its own method, like
    /// `applyViewport`.
    func apply(image: CGImage?, viewport: Viewport?, document: PhotonzDocument?,
               selection: SelectionRegion?, selectionTargetsPixels: Bool,
               cropRect: CGRect?, cropAspect: CropAspect,
               cropBounds: CGRect?, backgroundFillHex: String,
               selectedLayerID: UUID?, selectedLayerFrame: CGRect?,
               groupContext: UUID?,
               multiSelectedLayerIDs: Set<UUID>,
               frameRings: [UUID: CGRect],
               dragPreview: DragPreview?, tool: Tool, captionCloseRequest: Int,
               typeInLayer: EditorState.TypeInLayerRequest?,
               annotationContent: AnnotationContent?,
               calloutShape: ZoomCalloutShape,
               calloutMagnification: CGFloat,
               calloutFillOpacity: CGFloat,
               lensMagnifies: Bool,
               annotationStyle: LayerStyle?,
               textContent: TextContent?, measureContent: MeasureContent?,
               measureToolMode: MeasureToolMode,
               measureCandidateLevel: Int,
               measureSnapsToCenters: Bool,
               edgeMap: EdgeMap, lumaField: LumaField,
               isCanvasSelected: Bool,
               canvasGrid: CanvasGridSettings?,
               iconKeylines: Bool,
               iconSnapsToUnits: Bool,
               canvasGridOrigin: CGPoint,
               canvasGuides: [CanvasGuide],
               selectedGuideID: UUID?,
               gridAdjust: CGPoint?,
               motionPivot: MotionPivotHandle?, motionPath: MotionPathOnCanvas?) {
        // Not drawn from here: `refreshOverlays` at the end of this pass draws
        // the crosshair, along with every other piece of chrome.
        self.motionPivot = motionPivot
        self.motionPath = motionPath
        self.canvasGrid = canvasGrid
        self.iconKeylines = iconKeylines
        self.iconSnapsToUnits = iconSnapsToUnits
        self.canvasGridOrigin = canvasGridOrigin
        self.canvasGuides = canvasGuides
        self.selectedGuideID = selectedGuideID
        let wasAdjustingGrid = self.gridAdjust != nil
        if self.gridAdjust != gridAdjust {
            self.gridAdjust = gridAdjust
            // Leaving the mode drops whatever the markers had caught, so a
            // stale yellow line never outlives the adjustment.
            if gridAdjust == nil {
                gridOriginDragging = false
                guideDragging = false
                guideHighlight = nil
                snapHold = .none
                snapGuide = nil
                applyGrabCursor(nil, force: true)
            } else if !wasAdjustingGrid {
                // The mode is usually entered from a menu or a button in the
                // panel, which leaves the keyboard there. The arrow keys are
                // half the feature, so the canvas takes it back rather than
                // waiting for a click to earn it.
                window?.makeFirstResponder(self)
                applyGrabCursor(.crosshair, force: true)
            }
        }
        self.multiSelectedLayerIDs = multiSelectedLayerIDs
        self.frameRings = frameRings
        if self.isCanvasSelected != isCanvasSelected {
            self.isCanvasSelected = isCanvasSelected
            if !isCanvasSelected { canvasResizeDrag = nil }
        }
        self.annotationContent = annotationContent
        self.calloutShape = calloutShape
        self.calloutMagnification = calloutMagnification
        self.calloutFillOpacity = calloutFillOpacity
        self.lensMagnifies = lensMagnifies
        self.annotationStyle = annotationStyle
        self.textContent = textContent
        self.measureContent = measureContent
        if measureToolMode != self.measureToolMode {
            // Switching Measure modes abandons whichever draft was in flight.
            self.measureToolMode = measureToolMode
            cancelMeasurePlacement()
            // Picking a mode in the tool options leaves the focus on a button, so
            // the canvas takes it back: otherwise `[` and `]` would go nowhere
            // until you had clicked the image at least once.
            if measureToolMode.picksAmongCandidates { window?.makeFirstResponder(self) }
        }
        if measureCandidateLevel != self.measureCandidateLevel {
            self.measureCandidateLevel = measureCandidateLevel
            refreshMeasureCreation(modifierFlags: NSEvent.modifierFlags)
        }
        self.measureSnapsToCenters = measureSnapsToCenters
        self.edgeMap = edgeMap
        self.lumaField = lumaField
        self.cropAspect = cropAspect
        self.cropBounds = cropBounds
        self.backgroundFillHex = backgroundFillHex
        if tool != self.tool {
            self.tool = tool
            // A tool switch mid-drag abandons the draft annotation/endpoint edit
            // and any in-progress caliper placement. A line started by a click
            // has its draft up with no button down, so the draft goes too.
            if annotationDrag?.waitingForSecondClick == true {
                snapGuide = nil
                clearAnnotationPreview()
            }
            annotationDrag = nil
            // ...and the path the Pen was laying down. Nothing was in the
            // document, so there is nothing to undo; the chrome just goes.
            if penSession.isDrawing {
                penSession.discard()
                refreshPenHint()
            }
            refreshPenChrome()
            measurePlacement = nil
            measurePlacementHold = nil
            measureFirstFootPress = false
            measurePressDownView = nil
            if measureHandleDrag?.moved == true {
                measureHandleDrag = nil
                onMeasureEndpointCancel() // a previewed handle drag settles back
            } else {
                measureHandleDrag = nil
            }
            if captionDrag != nil {
                captionDrag = nil
                onCaptionPlaceCancel()
            }
            alignmentDrag = nil
            alignmentPreviewLayer.isHidden = true
            regionDrag = nil
            regionOutlineDrag = nil
            handPan = nil
            if regionContentDrag != nil {
                regionContentDrag = nil
                onRegionMoveCancel()
            }
            snapGuide = nil
            // The mark that said where the last tool's point would land goes
            // with the tool: nothing is being aimed any more.
            hideDrawLanding()
            applyGrabCursor(nil, force: true)
            endpointDrag = nil
            cropDrag = nil
            cropSpaceHeld = false
            transformDrag = nil
            transformHold = nil
            hideMeasureHoverReadout()
            clearAnnotationPreview()
            // …but a typed text draft is worth keeping: commit it. Deferred a
            // tick because this runs inside a SwiftUI update. (A fresh arrow's
            // caption field no longer sees a tool switch on landing: the Arrow
            // tool stays in hand until the field closes.)
            if textSession != nil {
                DispatchQueue.main.async { [weak self] in self?.commitTextSession() }
            }
            pressClosedCaptionField = false
            window?.invalidateCursorRects(for: self)
        }
        // A caret asked for from outside a click on the canvas: today that is
        // a double click on a separated label, whose words only exist once the
        // reading has landed, a moment after the gesture. Deferred a tick like
        // everything else that changes the canvas from inside a SwiftUI update.
        if let typeInLayer, typeInLayer.token != typeInLayerToken {
            typeInLayerToken = typeInLayer.token
            let wanted = typeInLayer.layerID
            DispatchQueue.main.async { [weak self] in
                // Nothing opens over a gesture already in hand. The reading is
                // a few tens of milliseconds, which is long enough for a
                // double click to have become a drag, and a field appearing
                // under a moving pointer would eat it.
                guard let self, self.textSession == nil, self.moveDrag == nil,
                      self.resizeDrag == nil, self.marquee == nil,
                      let layer = self.document?.canvasLayer(id: wanted),
                      case .text = layer.content else { return }
                self.beginTextSession(layerID: wanted, at: layer.frame.origin)
            }
        }
        if captionCloseRequest != self.captionCloseRequest {
            self.captionCloseRequest = captionCloseRequest
            // The tool bar re-picked the tool in hand while the caption field
            // was open: commit the draft and keep the tool. Deferred a tick,
            // like the tool-switch commit above, because this runs inside a
            // SwiftUI update.
            if textSession?.captionStyle != nil {
                DispatchQueue.main.async { [weak self] in self?.commitTextSession(keepTool: true) }
            }
        }
        // Undo while editing can delete the layer behind the editor.
        if let session = textSession, let layerID = session.layerID,
           let document, document.canvasLayer(id: layerID) == nil {
            DispatchQueue.main.async { [weak self] in self?.cancelTextSession() }
        }
        // The post-commit composite (a different image) now includes the new
        // annotation layer; the held preview shape can come down.
        if annotationCommitImage != nil, image !== annotationCommitImage {
            clearAnnotationPreview()
        }
        self.image = image
        self.viewport = viewport
        // A brush stroke's overlay comes down once the picture holding the
        // stroke is up, and follows the camera until then.
        settleBrushLandings()
        if let viewport {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            brushStroke?.overlay.place(in: viewport)
            for overlay in brushLandings { overlay.place(in: viewport) }
            CATransaction.commit()
        }
        self.document = document
        self.selectedLayerID = selectedLayerID
        self.dragPreview = dragPreview
        // The post-commit composite has landed once the preview is cleared; the
        // sprite hold is no longer needed (and must not linger over a selection).
        if dragPreview == nil {
            holdSpriteUntilRender = false
            regionMoveHoldFrame = nil
        }
        // The held delta is only needed while the sprite is still floating.
        if let hold = transformHold, dragPreview?.layerID != hold.layerID {
            transformHold = nil
        }
        // While the user is mid-drag the local state is the truth; don't let an
        // unrelated SwiftUI update echo stale committed values over it.
        if marquee == nil, regionDrag == nil, regionOutlineDrag == nil, regionContentDrag == nil {
            self.selection = selection
            self.selectionTargetsPixels = selectionTargetsPixels
        }
        if cropDrag == nil {
            self.cropRect = cropRect
        }
        // A path reshape counts as mid-drag for exactly the same reason, and
        // was missing from this list. `pathEditMouseDragged` rebuilds the box
        // from the shape under the pointer on every frame, but a reshape never
        // records anything in `previewMoves`, so the frame SwiftUI hands back
        // is the shape as it was BEFORE the press — and echoing it here put the
        // pre-drag box back a frame later, for the whole gesture. Caught by
        // `drag-readout-walk`, where the reading under a point dragged out past
        // the old edge sat on the old 300 × 200 instead of the 420 × 320 the
        // shape had become.
        if moveDrag == nil, resizeDrag == nil, pathAnchorDrag == nil {
            self.selectedLayerFrame = selectedLayerFrame
        }
        self.groupContext = groupContext
        // The document or the selection just changed under a resting pointer (a
        // drag landed, an undo moved a pill): the grab cue has to agree with
        // what is under the pointer NOW, not at the next mouse move.
        refreshGrabCursor()
        // The paint the next brush press reads, drawn ahead of it.
        warmBrushPaint()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        guard let image, let viewport else {
            endCalloutFlight()
            contentLayer.isHidden = true
            crispLayer.isHidden = true
            previewSpriteLayer.isHidden = true
            previewOverlayLayer.isHidden = true
            selectionBaseLayer.isHidden = true
            selectionAntsLayer.isHidden = true
            layerOutlineLayer.isHidden = true
            snapGuideLayer.isHidden = true
            snapDotLayer.isHidden = true
            hideDrawLanding()
            hideMeasureHoverReadout()
            handlesLayer.isHidden = true
            cornerRadiusHandlesLayer.isHidden = true
            rotateKnobLayer.isHidden = true
            annotationPreviewLayer.isHidden = true
            cropDimLayer.isHidden = true
            cropGridLayer.isHidden = true
            cropBorderLayer.isHidden = true
            cropHandlesLayer.isHidden = true
            if textSession != nil {
                DispatchQueue.main.async { [weak self] in self?.cancelTextSession() }
            }
            return
        }
        contentLayer.isHidden = false
        // refreshPreviewSprite (below) swaps in the underlay + floated sprite
        // while a drag preview is active; the full render replaces both after.
        // A callout flight holds the pre-commit composite so the baked-in
        // callout doesn't show at its destination before the sprite lands.
        contentLayer.contents = calloutHoldImage ?? image
        // A video has no transparency: the movie it writes is black wherever
        // nothing is drawn (`DocumentMovieWriter`), so its frame reads black
        // here too, and an empty new video shows its frame rather than
        // nothing at all (`BlankVideo`).
        contentLayer.backgroundColor = document?.hasTime == true ? CGColor(gray: 0, alpha: 1) : nil
        contentLayer.frame = viewport.documentFrameInView
        contentLayer.shadowPath = CGPath(rect: contentLayer.bounds, transform: nil)
        // Past 2× the user is inspecting pixels — show them squarely instead of smearing.
        contentLayer.magnificationFilter = viewport.zoom >= 2 ? .nearest : .linear

        refreshOverlaysInsideTransaction()
    }

    /// A frame of a playing video, put straight up rather than handed through
    /// SwiftUI, which would build the canvas again and with it make a pass
    /// over the whole window for every frame (`EditorState.showPlayingPicture`).
    ///
    /// Only the picture changes: anything else the canvas draws is drawn as
    /// it was. So it says no, and the frame goes the usual way, whenever
    /// something else on the canvas could want to change with the picture:
    /// nothing up yet, a drag or a held picture in flight, something picked
    /// (whose handles follow a keyed layer), a stroke landing.
    ///
    /// `surface`, when the picture was drawn on one, is what goes up: the
    /// screen shows it as it is, where the picture made of it would be copied
    /// on its way (`DocumentRenderer.renderInteractiveFrame`). `image` still
    /// holds the picture, which keeps the surface from being drawn on again
    /// while it is up.
    func showPlayingPicture(_ picture: CGImage, surface: IOSurfaceRef?, posed: PhotonzDocument?) -> Bool {
        guard image != nil, viewport != nil, !contentLayer.isHidden,
              calloutHoldImage == nil, annotationCommitImage == nil, dragPreview == nil,
              selectedLayerID == nil, multiSelectedLayerIDs.isEmpty,
              brushStroke == nil, brushLandings.isEmpty else { return false }
        image = picture
        // What a click is aimed against: keyed layers where this frame has
        // them (`EditorState.canvasGeometryDocument`).
        if let posed { document = posed }
        CATransaction.inThisTurnsCommit { contentLayer.contents = surface ?? picture }
        return true
    }

    /// Takes delivery of a redrawn patch of what you can see.
    func applyCrispTile(_ tile: CrispTile?, viewport tileViewport: Viewport?) {
        guard crispTile?.image !== tile?.image || crispTileViewport != tileViewport else { return }
        crispTile = tile
        crispTileViewport = tileViewport
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        refreshCrispDisplay()
        // In the same pass the sharp copy goes up, so the two never both show
        // or both miss the stroke.
        settleBrushLandings()
        CATransaction.commit()
    }

    /// Lays the redrawn patch over the composite, or takes it away.
    ///
    /// It only goes up while it is still a picture of THIS moment: the camera
    /// where it was drawn, the composite it was drawn from. A drag floats a
    /// sprite over a held-back composite and a callout flight holds the frame
    /// from before the callout landed, so both of those hide it rather than
    /// let a sharp copy of the settled document contradict what is on screen.
    private func refreshCrispDisplay() {
        guard let viewport, let tile = crispTile, crispTileViewport == viewport,
              !contentLayer.isHidden, dragPreview == nil, calloutHoldImage == nil else {
            if !crispLayer.isHidden {
                crispLayer.isHidden = true
                crispLayer.contents = nil
            }
            return
        }
        crispLayer.contents = tile.image
        crispLayer.frame = viewRect(forDocRect: tile.region, in: viewport)
        crispLayer.contentsScale = window?.backingScaleFactor ?? 2
        // At 1:1 with the screen this never resamples; the filter only matters
        // if a fractional zoom leaves it a hair off.
        crispLayer.magnificationFilter = viewport.zoom >= 2 ? .nearest : .linear
        crispLayer.isHidden = false
    }

    func refreshOverlays() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        refreshOverlaysInsideTransaction()
        CATransaction.commit()
    }

    func refreshOverlaysInsideTransaction() {
        refreshCanvasGrid()
        refreshCrispDisplay()
        refreshMarqueeDisplay()
        refreshLayerSelectionDisplay()
        refreshCropDisplay()
        refreshPreviewSprite()
        refreshTextEditorDisplay()
        refreshCollageChrome()
        refreshDropLanding()
        refreshMeasureCreation(modifierFlags: NSEvent.modifierFlags)
        refreshPenChrome()
        // Kept right through a zoom or a pan as well as a mouse move: the ring
        // marks a spot on the document, so the lines under it move when the
        // picture does.
        refreshDrawLanding()
        refreshPathEditChrome()
        refreshMotionPivotChrome()
        refreshMotionPathChrome()
        // After the selection chrome, which takes the outline and the handles
        // away for the whole of a resize, and before the reading: the box a
        // stack is being dragged to is the only thing left saying what the
        // gesture is doing (`CanvasResizeBox`).
        refreshResizeBox()
        // Last, because it is placed against boxes the refreshes above have
        // just settled, and because it draws over all of them.
        refreshDragReadout()
        // ...and the lit handle, which lights whichever handle the refreshes
        // above have just put under the resting pointer (`CanvasHandleHover`).
        renderHandleHover()
    }

    /// Editor-only collage chrome: dashed wells with a plus glyph over every
    /// empty slot (drop discovery), and the accent highlight on whichever slot
    /// an eligible drag currently hovers. Wells skip transformed collages —
    /// axis-aligned chrome on a rotated layer would lie about the target.
    private func refreshCollageChrome() {
        guard let viewport, let document else {
            collageWellsLayer.isHidden = true
            slotHighlightLayer.isHidden = true
            return
        }
        let wells = CGMutablePath()
        for layer in document.layers
        where layer.isVisible && layer.collage != nil && layer.transform.isIdentity {
            guard let content = layer.collage else { continue }
            let cells = Collage.slotFrames(for: content, in: layer.frame.size)
            for (slot, cell) in zip(content.slots, cells) where slot.imageRef == nil {
                let docRect = cell.offsetBy(dx: layer.frame.minX, dy: layer.frame.minY)
                let rect = viewRect(forDocRect: docRect, in: viewport).insetBy(dx: 2, dy: 2)
                guard rect.width > 8, rect.height > 8 else { continue }
                let radius = min(6, rect.width / 2, rect.height / 2)
                wells.addRoundedRect(in: rect, cornerWidth: radius, cornerHeight: radius)
                let arm = min(10, rect.width / 4, rect.height / 4)
                let center = CGPoint(x: rect.midX, y: rect.midY)
                wells.move(to: CGPoint(x: center.x - arm, y: center.y))
                wells.addLine(to: CGPoint(x: center.x + arm, y: center.y))
                wells.move(to: CGPoint(x: center.x, y: center.y - arm))
                wells.addLine(to: CGPoint(x: center.x, y: center.y + arm))
            }
        }
        collageWellsLayer.path = wells
        collageWellsLayer.isHidden = wells.isEmpty

        if let hoverSlot, let layer = document.canvasLayer(id: hoverSlot.collageID),
           let content = layer.collage {
            let cells = Collage.slotFrames(for: content, in: layer.frame.size)
            if cells.indices.contains(hoverSlot.index) {
                let docRect = cells[hoverSlot.index].offsetBy(dx: layer.frame.minX, dy: layer.frame.minY)
                slotHighlightLayer.path = CGPath(rect: viewRect(forDocRect: docRect, in: viewport),
                                                 transform: nil)
                slotHighlightLayer.isHidden = false
                return
            }
        }
        slotHighlightLayer.isHidden = true
    }

    /// Where the drag in the air would land: a filled outline the exact size of
    /// what it is carrying, plus a dashed box around the frame it would join.
    /// Both are gone the moment the drag leaves or lands.
    private func refreshDropLanding() {
        guard let viewport else {
            dropLandingLayer.isHidden = true
            dropHostFrameLayer.isHidden = true
            return
        }
        // A saved style let go of on picked text sets every one of them, and
        // the line under the pointer says so, so the outline has to agree:
        // one box drawn while the words promise several would be the picture
        // and the sentence disagreeing about the same drop.
        if !textStyleDropBoxes.isEmpty {
            let path = CGMutablePath()
            for box in textStyleDropBoxes {
                let rect = viewRect(forDocRect: box, in: viewport)
                let radius = min(6, rect.width / 2, rect.height / 2)
                path.addPath(CGPath(roundedRect: rect, cornerWidth: radius,
                                    cornerHeight: radius, transform: nil))
            }
            dropLandingLayer.path = path
            dropLandingLayer.isHidden = false
            dropHostFrameLayer.isHidden = true
            return
        }
        guard let landing = dropLanding else {
            dropLandingLayer.isHidden = true
            // A move drag draws no landing box — the layer itself is already
            // under the pointer, so a second outline of the same size would
            // just double the edge — but it draws the same dashed screen.
            outlineHostFrame(adoptionHost, in: viewport)
            return
        }
        let rect = viewRect(forDocRect: landing.rect, in: viewport)
        let radius = min(6, rect.width / 2, rect.height / 2)
        dropLandingLayer.path = CGPath(roundedRect: rect, cornerWidth: radius,
                                            cornerHeight: radius, transform: nil)
        dropLandingLayer.isHidden = false

        outlineHostFrame(landing.host, in: viewport)
    }

    /// The dashed box around the screen a drop would join. Drawn just OUTSIDE
    /// the frame: something the same size as the screen it is joining would
    /// otherwise hide the very cue that says so.
    private func outlineHostFrame(_ host: UUID?, in viewport: Viewport) {
        guard let host, let bounds = dropHostBox ?? document?.canvasBounds(of: host) else {
            dropHostFrameLayer.isHidden = true
            return
        }
        let box = viewRect(forDocRect: bounds, in: viewport).insetBy(dx: -3, dy: -3)
        dropHostFrameLayer.path = CGPath(rect: box, transform: nil)
        dropHostFrameLayer.isHidden = false
    }

    /// The topmost visible, unlocked collage layer whose slot contains the
    /// document-space point (gutters and backdrop margins don't count).
    func collageSlotTarget(at p: CGPoint,
                                   excluding excluded: UUID? = nil) -> (collageID: UUID, index: Int)? {
        guard let document else { return nil }
        for layer in document.layers.reversed()
        where layer.collage != nil && layer.id != excluded && layer.isVisible && !layer.isLocked {
            if let slot = Collage.slotIndex(at: p, in: layer) { return (layer.id, slot) }
        }
        return nil
    }

    /// Crop chrome: dimmed surround (even-odd: document frame minus the crop
    /// rect), rule-of-thirds grid, white border, eight handles.
    private func refreshCropDisplay() {
        guard tool == .crop, let viewport, let rect = cropRect else {
            cropDimLayer.isHidden = true
            cropGridLayer.isHidden = true
            cropBorderLayer.isHidden = true
            cropHandlesLayer.isHidden = true
            return
        }
        let rectInView = viewRect(forDocRect: rect, in: viewport)

        // For a per-layer crop the dim covers just the layer's frame — only
        // that layer's pixels outside the rect go away.
        let dim = CGMutablePath()
        if let cropBounds {
            dim.addRect(viewRect(forDocRect: cropBounds, in: viewport))
        } else {
            dim.addRect(viewport.documentFrameInView)
        }
        dim.addRect(rectInView)
        cropDimLayer.path = dim

        let grid = CGMutablePath()
        for line in Crop.thirdsLines(in: rect) {
            grid.move(to: viewport.viewPoint(fromDocument: line.from))
            grid.addLine(to: viewport.viewPoint(fromDocument: line.to))
        }
        cropGridLayer.path = grid

        cropBorderLayer.path = CGPath(rect: rectInView, transform: nil)

        let handles = CGMutablePath()
        // A crop box dragged down to a thumbnail gets the same treatment as a
        // tiny layer: handles step outside it so there is still a middle to
        // pick the box up by. `Handles.layout` is what the press reads too.
        let cropHandleLayout = Handles.layout(in: rect, zoom: viewport.zoom)
        var marks: [HandleMark] = []
        for handle in cropHandleLayout.handles {
            let p = viewport.viewPoint(fromDocument: cropHandleLayout.point(for: handle))
            handles.addRect(CGRect(x: p.x - 4.5, y: p.y - 4.5, width: 9, height: 9))
            marks.append(HandleMark(center: p, shape: .square(9), role: .resize(handle)))
        }
        cropHandlesLayer.path = handles
        markHandles(marks, on: cropHandlesLayer)

        cropDimLayer.isHidden = false
        cropGridLayer.isHidden = false
        cropBorderLayer.isHidden = false
        cropHandlesLayer.isHidden = false
    }

    /// The frame the drag preview should float at, or nil when the preview
    /// isn't applicable (no preview, or it belongs to another layer).
    private var previewedFrame: CGRect? {
        guard let dragPreview else { return nil }
        // Only float the sprite once a drag is genuinely under way. On mere
        // mouse-DOWN (or before the move threshold) the frame hasn't changed, so
        // showing the sprite would needlessly swap the live composite for the
        // gamma-composited bitmap — which shifts semi-transparent effects like
        // shadows. Keep the real composite until the layer actually moves/resizes.
        if let resizeDrag, resizeDrag.layerID == dragPreview.layerID,
           resizeDrag.frame != resizeDrag.startFrame {
            return resizeDrag.frame
        }
        if let moveDrag, moveDrag.layerID == dragPreview.layerID, moveDrag.moved {
            return CGRect(origin: moveDrag.snapped.origin, size: moveDrag.size)
        }
        // Region content move: the sprite is the lifted region, positioned by
        // its own content frame (not the layer's).
        if let session = regionContentDrag {
            let delta = roundedDelta(from: session.start, to: session.current)
            guard delta != .zero else { return nil }
            return session.frame.offsetBy(dx: delta.x, dy: delta.y)
        }
        if let hold = regionMoveHoldFrame, moveDrag == nil, resizeDrag == nil {
            return hold
        }
        // Drag ended but the post-commit render hasn't landed yet: hold the
        // sprite at the committed frame so nothing flashes. Only after a real
        // commit — never for a static selection (see `holdSpriteUntilRender`).
        if moveDrag == nil, resizeDrag == nil, holdSpriteUntilRender,
           selectedLayerID == dragPreview.layerID {
            return selectedLayerFrame
        }
        return nil
    }

    private func refreshPreviewSprite() {
        // Endpoint drags re-shape the layer per move — a stretched sprite
        // can't represent that, so the vector preview draws over the underlay
        // alone (during the drag and through the post-commit hold).
        if let dragPreview, let holdID = endpointDrag?.layerID ?? endpointHoldLayerID,
           holdID == dragPreview.layerID {
            contentLayer.contents = dragPreview.underlay
            previewSpriteLayer.isHidden = true
            // The vector preview draws over the underlay alone, so what sits
            // over the layer has to stay in the picture under it.
            showPreviewOverlay(dragPreview.overlay)
            return
        }
        guard let viewport, let dragPreview, let frame = previewedFrame else {
            previewSpriteLayer.isHidden = true
            showPreviewOverlay(nil)
            if let image, !contentLayer.isHidden { contentLayer.contents = image }
            return
        }
        contentLayer.contents = dragPreview.underlay
        previewSpriteLayer.contents = dragPreview.sprite
        let padded = frame.insetBy(dx: -dragPreview.padding, dy: -dragPreview.padding)
        let spriteRect = viewRect(forDocRect: padded, in: viewport)
        // Bounds + position instead of frame: a rotate/skew drag floats the
        // sprite with a delta transform (set below), and CALayer.frame is
        // undefined under a non-identity transform.
        previewSpriteLayer.bounds = CGRect(origin: .zero, size: spriteRect.size)
        previewSpriteLayer.position = CGPoint(x: spriteRect.midX, y: spriteRect.midY)
        previewSpriteLayer.setAffineTransform(spriteDeltaTransform(for: dragPreview.layerID))
        previewSpriteLayer.compositingFilter = dragPreview.blendMode.compositingFilterName
        previewSpriteLayer.isHidden = false
        showPreviewOverlay(dragPreview.overlay)
    }

    /// Lays what is drawn over the dragged layer over its sprite, exactly where
    /// the composite sits, or takes it away (`DragStackSplit`).
    private func showPreviewOverlay(_ overlay: CGImage?) {
        guard let overlay else {
            if !previewOverlayLayer.isHidden {
                previewOverlayLayer.isHidden = true
                previewOverlayLayer.contents = nil
            }
            return
        }
        previewOverlayLayer.contents = overlay
        previewOverlayLayer.frame = contentLayer.frame
        previewOverlayLayer.magnificationFilter = contentLayer.magnificationFilter
        previewOverlayLayer.isHidden = false
    }

    /// What a rotate/skew drag adds on top of the sprite bitmap (which was
    /// rendered with the start transform baked in): current ∘ start⁻¹, the
    /// linear parts only — CALayer applies it about the sprite's center,
    /// which coincides with the layer's transform center.
    private func spriteDeltaTransform(for layerID: UUID) -> CGAffineTransform {
        let session: (start: LayerTransform, current: LayerTransform)?
        if let transformDrag, transformDrag.layerID == layerID {
            session = (transformDrag.startTransform, transformDrag.transform)
        } else if let transformHold, transformHold.layerID == layerID {
            session = (transformHold.start, transformHold.transform)
        } else {
            session = nil
        }
        guard let session, session.start != session.current else { return .identity }
        return session.start.affineTransform(around: .zero).inverted()
            .concatenating(session.current.affineTransform(around: .zero))
    }

    private func refreshMarqueeDisplay() {
        // The ants show, in priority order: the live region-tool combination
        // (base region ⊕ in-flight shape as ONE path), the live arrow
        // marquee, else the committed region.
        var antsDocPath: CGPath?
        var marqueeRect: CGRect? // the arrow marquee's live rubber-band rect
        var pointSweepRect: CGRect? // the band being swept over a path's points
        if let session = regionOutlineDrag {
            // Outline-only move: the ants slide with the pointer.
            let delta = roundedDelta(from: session.start, to: session.current)
            antsDocPath = session.base.translated(by: CGVector(dx: delta.x, dy: delta.y))?.path
        } else if let session = regionContentDrag {
            // Content move: the outline travels with the floated pixels.
            let delta = roundedDelta(from: session.start, to: session.current)
            antsDocPath = selection?.translated(by: CGVector(dx: delta.x, dy: delta.y))?.path
        } else if let viewport, let session = regionDrag {
            let shape = session.drag.selectionRect(in: viewport.documentSize)
                .flatMap { session.isEllipse ? SelectionRegion.ellipse(in: $0) : SelectionRegion.rect($0) }
            if let shape {
                antsDocPath = SelectionRegion.combine(selection, with: shape, mode: session.mode)?.path
            } else {
                antsDocPath = selection?.path
            }
        } else if let viewport, let marquee {
            let rect = marquee.selectionRect(in: viewport.documentSize)
            antsDocPath = rect.map { CGPath(rect: $0, transform: nil) }
            marqueeRect = rect
        } else if let sweep = pathPointSweep {
            // A box swept over a path's POINTS. It is the same band drawn the
            // same way, because it is the same gesture aimed one level in: the
            // difference is what it catches, which the band already says by
            // how it looks.
            pointSweepRect = pathPointSweepRect(sweep)
            antsDocPath = pointSweepRect.map { CGPath(rect: $0, transform: nil) }
        } else {
            antsDocPath = selection?.path
        }
        if let viewport, let docPath = antsDocPath {
            // Document space → view space is a pure scale + translate (the view
            // is flipped, so no y-inversion).
            let docOrigin = viewport.viewPoint(fromDocument: .zero)
            var docToView = CGAffineTransform(translationX: docOrigin.x, y: docOrigin.y)
                .scaledBy(x: viewport.zoom, y: viewport.zoom)
            let path = docPath.copy(using: &docToView) ?? docPath
            selectionBaseLayer.path = path
            selectionAntsLayer.path = path
            selectionBaseLayer.isHidden = false
            selectionAntsLayer.isHidden = false
        } else {
            selectionBaseLayer.isHidden = true
            selectionAntsLayer.isHidden = true
        }
        // What the band on screen is: the one thing about it that nothing else
        // says. A region tool always picks pixels whatever it has crossed, a
        // live arrow band asks what it has caught so far, and a band that has
        // already landed keeps the answer it landed on.
        let caught: [UUID]
        if let document, marquee != nil, let rect = marqueeRect, regionDrag == nil {
            caught = document.layerIDs(fullyInside: rect, inside: marqueeContext)
        } else if let sweep = pathPointSweep {
            // A box swept while a path shows its points is about the LAYERS
            // the moment it has gone right round one of them, and it has to
            // look it before it is let go, not after
            // (`pathPointSweepLayerCatch`).
            caught = pathPointSweepLayerCatch(sweep)
        } else {
            caught = []
        }
        let intent: MarqueeIntent
        if regionDrag != nil || regionOutlineDrag != nil || regionContentDrag != nil {
            intent = .picksPixels
        } else if marquee != nil {
            intent = .sweeping(caught: caught)
        } else if pointSweepRect != nil {
            // The band over points says what it has caught exactly as the band
            // over layers does: it goes solid and washes blue the moment it is
            // holding something, so letting go is never a surprise. Once it is
            // holding LAYERS it is the layer band's own question again.
            intent = caught.isEmpty
                ? .sweeping(caughtPoints: pathAnchorSelection.count)
                : .sweeping(caught: caught)
        } else {
            intent = .resting(targetsPixels: selectionTargetsPixels)
        }
        applyMarqueeBandStyle(Experiments.shared.marqueeIntentEnabled ? intent : .picksPixels,
                              whileDrawing: marquee != nil || pointSweepRect != nil)
        refreshMultiSelectOutlines(caught: caught,
                                   sweeping: (marquee != nil && marqueeRect != nil)
                                       || pointSweepRect != nil)
    }

    /// The two looks a rubber band wears, and the whole of how you can tell
    /// them apart.
    ///
    /// A box that has caught nothing is on its way to becoming a piece of the
    /// picture, so it wears marching ants: crawling black dashes on a white
    /// line, thirty years of meaning "these pixels". A box that has gone right
    /// round something is about to pick those layers up, so it stops dead,
    /// closes its dashes into one unbroken blue line, and washes the space
    /// inside it blue over what it is about to take. That is three differences
    /// at once — motion, dash and fill — because one alone is a thing you have
    /// to look for, and this has to be a thing you notice.
    ///
    /// The wash belongs to the gesture and comes off the moment you let go, so
    /// nothing is left lying over your picture; the line the box landed on
    /// carries the difference from then on.
    ///
    /// The blue is the same blue every picked layer already wears, so the band
    /// joins the family of what is picked rather than introducing a fourth
    /// color; the wash is what keeps it from reading as the solid hairline
    /// around the group you are standing in, which is a wall and not a catch.
    func applyMarqueeBandStyle(_ intent: MarqueeIntent, whileDrawing: Bool = false) {
        selectionAntsLayer.lineDashPattern = intent.isDashed ? [4, 4] : nil
        selectionAntsLayer.strokeColor = intent == .picksLayers
            ? NSColor.systemBlue.withAlphaComponent(0.9).cgColor
            : CGColor(gray: 0, alpha: 1)
        // The white line under the boundary is what makes black dashes legible
        // on a dark screenshot as well as a light one. An unbroken line covers
        // it exactly, so the layer band pays nothing for keeping it.
        selectionBaseLayer.strokeColor = CGColor(gray: 1, alpha: 1)
        // The base layer carries the wash as well, so the fill is under the
        // boundary and the two are one path that can never come apart.
        selectionBaseLayer.fillColor = intent.isFilled(whileDrawing: whileDrawing)
            ? NSColor.systemBlue.withAlphaComponent(0.14).cgColor : nil
        setAntsCrawling(intent.marches)
    }

    /// Starts or stops the crawl, and only when it is actually changing: adding
    /// the animation afresh on every refresh would restart its phase on every
    /// mouse move, which is a band standing still while you drag it.
    private func setAntsCrawling(_ crawling: Bool) {
        guard crawling else {
            selectionAntsLayer.removeAnimation(forKey: "marchingAnts")
            selectionAntsLayer.lineDashPhase = 0
            return
        }
        guard selectionAntsLayer.animation(forKey: "marchingAnts") == nil else { return }
        let crawl = CABasicAnimation(keyPath: "lineDashPhase")
        crawl.fromValue = 0
        crawl.toValue = 8
        crawl.duration = 0.4
        crawl.repeatCount = .infinity
        selectionAntsLayer.add(crawl, forKey: "marchingAnts")
    }

    /// An outline around every layer in the multi-selection, so what is picked
    /// is obvious on the picture and not just in the Layers list.
    ///
    /// Mid-sweep the set is derived live from the marquee rect; the rest of the
    /// time it is the echoed selection state, whatever put it there — a
    /// committed sweep, a ⇧-click on the canvas, a row click in the list. It
    /// does NOT hang off the rubber band: a ⇧-click selection has no band, and
    /// before this it drew nothing at all.
    private func refreshMultiSelectOutlines(caught: [UUID], sweeping: Bool) {
        applyPickedRingStyle()
        // The region tools select pixels rather than layers, so their in-flight
        // shape never outlines anything.
        guard let viewport, let document, regionDrag == nil else {
            multiSelectOutlineLayer.isHidden = true
            return
        }
        // Mid-sweep the band says what is picked, but only once it has caught
        // something: a press that has not moved, and a band still out over
        // empty canvas, both leave what was already picked outlined rather
        // than blinking it out while the button is down.
        let captured: Set<UUID>
        if sweeping {
            // With ⇧ the band adds, so mid-sweep it outlines the layers it has
            // taken in AND the ones already picked: what you let go on is what
            // you saw.
            captured = marqueePress.selection(afterSweeping: caught,
                                              startingFrom: pickedLayerIDs)
        } else {
            captured = multiSelectedLayerIDs
        }
        let outlines = CGMutablePath()
        let hugsBox = Experiments.shared.boxPickedRingEnabled
        // A drag in flight moves the picture per mouse move, but the document
        // still holds the pre-drag positions, so the outlines carry the same
        // offset or they would come away from the layers they belong to. Only
        // what the drag actually carries moves: a locked member holds still.
        let travelling = multiMove?.moved == true
            ? Set(multiMove?.plan.members.map(\.id) ?? []) : []
        let delta = multiMove?.delta ?? .zero
        // Canvas coordinates, so a member that lives inside a group is outlined
        // where it draws rather than where it is stored.
        for id in captured.sorted(by: { $0.uuidString < $1.uuidString }) {
            guard let layer = document.canvasLayer(id: id) else { continue }
            let shift = travelling.contains(id) ? delta : .zero
            // A clip pushed in past the frame is ringed on the frame, as it is
            // picked on its own (`refreshLayerSelectionDisplay`).
            if let ring = frameRings[id] {
                outlines.addRect(viewRect(forDocRect: ring, in: viewport).insetBy(dx: 0.5, dy: 0.5))
                continue
            }
            if placesBySight(layer), let still = self.document?.drawnSolidBox(of: id) {
                let box = shift == .zero ? still : settledSolidBox(of: id, at: still.offsetBy(dx: shift.x, dy: shift.y))
                outlines.addPath(SelectionOutlineShape.path(
                    box: box, cornerRadii: layer.pickedRingRadii(box: box, huggingBox: hugsBox, zoom: viewport.zoom),
                    transform: viewport.documentToView))
                continue
            }
            let box = inkBox(of: layer)
            let radii = layer.pickedRingRadii(box: box, huggingBox: hugsBox, zoom: viewport.zoom)
            // Seen in space, each member is outlined where the camera puts it.
            if document.isSeenInSpace, let map = document.drawnMap(of: id) {
                outlines.addPath(SelectionOutlineShape.path(
                    box: box, cornerRadii: radii, through: map,
                    transform: CGAffineTransform(translationX: shift.x, y: shift.y)
                        .concatenating(viewport.documentToView)))
                continue
            }
            outlines.addPath(SelectionOutlineShape.path(
                box: box,
                cornerRadii: radii,
                transform: inkTransform(of: layer)
                    .concatenating(CGAffineTransform(translationX: shift.x, y: shift.y))
                    .concatenating(viewport.documentToView)))
        }
        multiSelectOutlineLayer.path = outlines
        multiSelectOutlineLayer.isHidden = outlines.isEmpty
    }

    /// The box a selection outline hugs: the ink the layer actually puts down.
    ///
    /// A line or an arrow rasterizes into a frame padded on all four sides for
    /// its round cap, its arrowhead's wings and a caption pill's shadow, and
    /// the caption's share of that padding is a deliberately generous guess at
    /// the pill's width — 423 points reserved for a pill that measures 261. A
    /// blue box round THAT made a small captioned arrow look like it owned half
    /// the screen (reported 2026-09-05). The pill goes in at the width it
    /// really measures, which only this side of the app can ask for.
    private func inkBox(of layer: Layer) -> CGRect {
        // A caption being TYPED: the bubble on screen is not the caption on
        // disk, which does not change until the field closes. The field
        // publishes the bubble it is drawing every keystroke, so the outline
        // follows it as it grows and shrinks instead of keeping the shape it
        // had when the field opened (reported 2026-09-12). This is the ONE
        // place a live draft reaches the chrome; every other caller of the
        // measured pill is asking about a caption that has landed.
        if let bubble = captionDraftPillRect, textSession?.layerID == layer.id {
            return layer.drawnBounds(liveCaptionPill: bubble)
        }
        guard let a = layer.annotation, a.hasCaption else { return layer.drawnBounds() }
        return layer.drawnBounds(
            captionPillSize: CaptionMetrics.pillSize(for: a.caption ?? "", in: a))
    }

    /// Redraws the selection chrome alone, for the caption field to call as
    /// the bubble it is drawing changes shape. `refreshOverlays` would do it
    /// too, but it lays the text editor out on the way past, and the caller is
    /// the text editor's own layout.
    func refreshSelectionChrome() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        refreshLayerSelectionDisplay()
        CATransaction.commit()
    }

    /// The box the blue selection outline is actually drawn round, in
    /// document points, or nil when no outline is on screen. Read straight off
    /// the drawn path rather than re-derived, so a walk asserting on it is
    /// asserting on the line a person sees.
    /// Why no outline is on screen, for a walk to print when there is none.
    var playtestOutlineAbsence: String {
        if selectedLayerID == nil { return "nothing selected" }
        if selectedLayerFrame == nil { return "the selection has no frame yet" }
        if zoomOwnsPicture { return "a zoom is picked" }
        if resizeDrag != nil || endpointDrag != nil || measureHandleDrag != nil
            || captionDrag != nil { return "mid-resize" }
        if endpointHoldLayerID != nil { return "holding the ends just dragged" }
        if !multiSelectedLayerIDs.isEmpty { return "a multi-selection" }
        if multiMove != nil { return "mid multi-move" }
        if isCanvasSelected { return "the canvas is selected" }
        if let id = selectedLayerID, document?.canvasLayer(id: id) == nil {
            return "the picked layer is not on the canvas"
        }
        if documentHasTime, let id = selectedLayerID,
           document?.canvasLayer(id: id)?.isOnScreen(atTimeMS: documentTimeMS) == false {
            return "the picked layer is not on screen at this moment"
        }
        // The outline is Select-mode chrome, so a fresh arrow's first caption
        // — typed with the Arrow tool still in hand — has none at all.
        if tool != .select { return "the \(tool.rawValue) tool is in hand" }
        return "hidden"
    }

    /// Whether any handle or the turn knob is drawn on the picked layer, for a
    /// walk claiming a ring with none (`PlaytestOutlineClaim.frame`).
    var playtestFrameHandlesShown: Bool {
        !handlesLayer.isHidden || !rotateKnobLayer.isHidden
    }

    var playtestSelectionOutlineBox: CGRect? {
        guard !layerOutlineLayer.isHidden, let path = layerOutlineLayer.path,
              let viewport else { return nil }
        let box = path.boundingBoxOfPath
        guard box.width.isFinite, box.height.isFinite else { return nil }
        let zoom = max(viewport.zoom, 0.0001)
        let origin = viewport.documentPoint(fromView: CGPoint(x: box.minX, y: box.minY))
        return CGRect(x: origin.x, y: origin.y,
                      width: box.width / zoom, height: box.height / zoom)
    }

    /// The turn a rotated or skewed layer's outline takes, the same way
    /// `Layer.transformedCorners` turns its frame: about the centre of the
    /// STORED box, which is the point the renderer turns the layer about.
    ///
    /// Plus whatever the containers above it have been turned by, so the
    /// outline on a label inside a card on a slant sits on the label rather
    /// than beside it.
    private func inkTransform(of layer: Layer) -> CGAffineTransform {
        let own = layer.transform.isIdentity
            ? CGAffineTransform.identity
            : layer.transform.affineTransform(around: layer.turnPivot)
        return own.concatenating(inheritedTurn(of: layer.id))
    }

    func refreshLayerSelectionDisplay() {
        applyPickedRingStyle()
        // Only the canvas-boundary drag below ever paints the space it is about
        // to add, so every other path through this method leaves it off.
        canvasGrowthLayer.isHidden = true
        // Only a picked shape with room for them ever wears the four corner
        // dots, so every other path through this method leaves them off
        // (`next-corner-handles`).
        cornerRadiusHandlesLayer.isHidden = true
        // Likewise the 3D handles: only the knob branch below draws them.
        hideSpaceHandles()
        // And the reworked selection's grips (`next-transform-modes`): only
        // the frame branch below draws them.
        hideSelectionGrips()
        refreshGroupContextOutline()
        refreshColumnChrome()
        refreshIconKeylineChrome()
        refreshFrameChrome()
        refreshComponentChrome()
        // Placing the grid's zero point: nothing on the canvas is selected, so
        // the usual chrome has nothing to draw, but the two markers still catch
        // edges and the yellow line has to say which one — otherwise the pull
        // happens invisibly and reads as the markers drifting.
        if gridAdjust != nil {
            layerOutlineLayer.isHidden = true
            handlesLayer.isHidden = true
            rotateKnobLayer.isHidden = true
            if let viewport {
                refreshSnapGuides(in: viewport)
            } else {
                snapGuideLayer.isHidden = true
            }
            return
        }
        // A zoom is picked: its box, when up, is the one frame on the
        // picture, so the clip it frames shows no outline, handles or knob of
        // its own (`ZoomBoxOverlay`). Two boxes left nothing saying which one
        // a press would move, and with the box down a press on the picture
        // is the zoom's, to put the box back up.
        if zoomOwnsPicture {
            layerOutlineLayer.isHidden = true
            handlesLayer.isHidden = true
            rotateKnobLayer.isHidden = true
            snapGuideLayer.isHidden = true
            return
        }
        // The Canvas pseudo-selection: outline + eight handles on the document
        // boundary (or the in-flight proposed boundary). No rotate knob — the
        // canvas doesn't rotate.
        if isCanvasSelected, let viewport {
            rotateKnobLayer.isHidden = true
            snapGuideLayer.isHidden = true
            let docRect = canvasResizeDrag?.rect ?? CGRect(origin: .zero, size: viewport.documentSize)
            // Space the drag is ADDING, painted in the colour it is about to be
            // painted in. Growing the canvas fills the new space with the
            // background fill, and with Select in hand there are no swatches on
            // the bar to say what that is — so the picture says it, while there
            // is still time to let go somewhere else. Only what is being added:
            // a side being trimmed contributes nothing (`FillColors.newSpace`).
            let added = FillColors.newSpace(canvas: CGRect(origin: .zero, size: viewport.documentSize),
                                            proposed: docRect)
            if added.isEmpty {
                canvasGrowthLayer.isHidden = true
            } else {
                let growth = CGMutablePath()
                for strip in added { growth.addRect(viewRect(forDocRect: strip, in: viewport)) }
                canvasGrowthLayer.path = growth
                canvasGrowthLayer.fillColor = NSColor(Color(hex: backgroundFillHex)).cgColor
                canvasGrowthLayer.isHidden = false
            }
            let rect = viewRect(forDocRect: docRect, in: viewport).insetBy(dx: 0.5, dy: 0.5)
            layerOutlineLayer.path = CGPath(rect: rect, transform: nil)
            layerOutlineLayer.isHidden = false
            let handles = CGMutablePath()
            var marks: [HandleMark] = []
            let canvasHandleLayout = Handles.layout(in: docRect, zoom: viewport.zoom)
            for handle in canvasHandleLayout.handles {
                let p = viewport.viewPoint(fromDocument: canvasHandleLayout.point(for: handle))
                handles.addRect(CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8))
                marks.append(HandleMark(center: p, shape: .square(8), role: .resize(handle)))
            }
            handlesLayer.path = handles
            markHandles(marks, on: handlesLayer)
            handlesLayer.isHidden = false
            return
        }
        // A selected layer carries into the region/fill tools (it's the
        // target of region ops), but its outline/handles are SELECT-mode
        // chrome — grabbing them does nothing elsewhere, so hide them. The
        // yellow guide is not selection chrome: an arrow being drawn catches
        // the picture's edges and has to say which one, exactly as a caliper
        // does, so it survives the tool check.
        guard tool == .select else {
            layerOutlineLayer.isHidden = true
            handlesLayer.isHidden = true
            rotateKnobLayer.isHidden = true
            if annotationDrag != nil, let viewport {
                refreshSnapGuides(in: viewport)
            } else {
                snapGuideLayer.isHidden = true
            }
            return
        }
        // A multi-selection has no primary layer, so no outline, handles or
        // knob of its own — each member carries its own outline. Its drag still
        // lines up with the picture and with the layers that stayed behind, so
        // the guide is drawn here rather than being lost with the rest.
        if multiMove != nil, let viewport {
            layerOutlineLayer.isHidden = true
            handlesLayer.isHidden = true
            rotateKnobLayer.isHidden = true
            refreshSnapGuides(in: viewport)
            return
        }
        let frame: CGRect?
        if let resizeDrag {
            frame = resizeDrag.frame
        } else if let moveDrag {
            frame = CGRect(origin: moveDrag.snapped.origin, size: moveDrag.size)
        } else {
            frame = selectedLayerFrame
        }
        guard let viewport, var frame else {
            layerOutlineLayer.isHidden = true
            snapGuideLayer.isHidden = true
            handlesLayer.isHidden = true
            rotateKnobLayer.isHidden = true
            return
        }
        guard let selectedLayer = selectedLayerID.flatMap({ id in document?.canvasLayer(id: id) }) else {
            layerOutlineLayer.isHidden = true
            snapGuideLayer.isHidden = true
            handlesLayer.isHidden = true
            rotateKnobLayer.isHidden = true
            return
        }
        // **A layer with an in and an out draws no chrome at a moment it is not
        // on screen.** Scrub off the hold an arrow was drawn on and the arrow
        // goes, and its box and handles used to stay behind on the empty
        // picture, which reads as the arrow being there and broken
        // (`2026-09-21-hold-on-a-frame` audit). The way back to it is its own
        // bar in the timeline and its row in the layers list, both of which are
        // still there and still picked.
        if documentHasTime, !selectedLayer.isOnScreen(atTimeMS: documentTimeMS) {
            layerOutlineLayer.isHidden = true
            snapGuideLayer.isHidden = true
            handlesLayer.isHidden = true
            rotateKnobLayer.isHidden = true
            return
        }
        // **A clip pushed in past the frame wears a ring on the frame.** Its
        // own box is the magnified picture, more than twice the frame at 220%,
        // so an outline round it hung out on empty canvas with a handle on it
        // (2026-10-11). The walkthrough rings the frame, where the shot is, and
        // offers no handles: dragging the picture frames the shot and the push
        // is the Scale row (`PhotonzDocument.frameRing`). The ring holds still
        // while the picture slides under it, because the frame does.
        if let ring = frameRings[selectedLayer.id], resizeDrag == nil, transformDrag == nil {
            layerOutlineLayer.path = CGPath(
                rect: viewRect(forDocRect: ring, in: viewport).insetBy(dx: 0.5, dy: 0.5),
                transform: nil)
            layerOutlineLayer.isHidden = false
            handlesLayer.isHidden = true
            rotateKnobLayer.isHidden = true
            refreshSnapGuides(in: viewport)
            return
        }
        // A 3D model wears the box it is drawn in, upright, with whatever is in
        // the hand on it (`CanvasSolidPlacement`).
        let solidBox = placesBySight(selectedLayer) ? liveSolidBox(of: selectedLayer) : nil
        if let solidBox { frame = solidBox }
        let dragInFlight = moveDrag != nil || resizeDrag != nil || transformDrag != nil
            || endpointDrag != nil || endpointHoldLayerID != nil || measureHandleDrag != nil
            || captionDrag != nil || pathAnchorDrag != nil || pathCornerDrag != nil
        // The blue selection outline hides during a RESIZE (frame handles,
        // annotation endpoints, a caliper handle, or a caption pill drag that
        // re-shapes the frame) so the edges being aligned stay unobstructed;
        // it still tracks moves and rotates.
        // A point being dragged re-shapes the outline and moves the box round
        // it, so the blue box steps out of the way for the same reason a resize
        // does: it would be chasing the shape rather than describing it.
        let resizing = resizeDrag != nil || endpointDrag != nil || measureHandleDrag != nil
            || captionDrag != nil || pathAnchorDrag != nil

        // While a corner dot is being pulled, the chrome reads the corners
        // under the HAND rather than the ones on disk: the preview only
        // re-renders the picture, and the blue outline hugs a rounded shape's
        // curve, so without this the outline would lag a frame behind the
        // curve it is drawn round (`next-corner-handles`).
        let liveRadii = cornerRadiusDrag.flatMap {
            $0.layerID == selectedLayerID ? $0.radii : nil
        }
        let chromeLayer = liveRadii.map { selectedLayer.rounded($0) } ?? selectedLayer

        // The outline (and frame-handle placement) follows the layer's
        // transform — the in-flight one during a rotate/skew drag.
        let activeTransform = solidBox != nil ? .identity : transformDrag?.transform ?? selectedLayer.transform
        // The chrome turns about the centre of the box the RENDERER turns the
        // layer about, which is the stored one: a text box's slack sits on its
        // far edges, so its centre is half of that past the middle of the
        // words the outline is drawn round.
        // A Size measurement's box is the area it measures, inside the box
        // its calipers spread over (`MeasureSizeGroup`), so the stored box is
        // asked for rather than worked out from the slack.
        let stored = selectedLayer.withSlack(frame)
        // A keyed turn with its pivot moved goes about the pivot, so the chrome
        // does too, or the handles sit beside the shape they hold
        // (`Layer.turnPivot`).
        let center = selectedLayer.motionPivot?.point(in: stored)
            ?? CGPoint(x: stored.midX, y: stored.midY)
        // Where the box the chrome is drawn round sits when nothing is in
        // flight, so a move in flight is the difference from it.
        let seen = selectedLayer.withoutSlack(selectedLayer.frame)
        // ...and then whatever the containers above it have been turned by, so
        // a piece picked inside a card on a slant is outlined where it is.
        let docToHandle = solidBox != nil ? .identity : (activeTransform.isIdentity
            ? CGAffineTransform.identity
            : activeTransform.affineTransform(around: center))
            .concatenating(inheritedTurn(of: selectedLayer.id))
        // ...or, for a layer seen in space (turned about X or Y, pushed in
        // depth, or under a camera that has moved), the one plane map the
        // renderer draws it with, so the outline and the handles sit on the
        // card the camera sees (`PhotonzDocument.drawnMap`). Carried along
        // with a move in flight, which the document has not had yet.
        let spaceMap: Homography? = {
            guard solidBox == nil, var shown = document else { return nil }
            // A 3D handle in the hand: the chrome follows the turn under the
            // hand, which the document has not had yet.
            if let drag = spaceHandleDrag, drag.layerID == selectedLayer.id {
                shown.updateLayer(id: drag.layerID) { $0.turn3D = drag.turn }
            }
            // ...and so does a flat turn or a skew on the knob, or the outline
            // of a tilted card would stand still while the card turns.
            if let drag = transformDrag, drag.layerID == selectedLayer.id {
                shown.updateLayer(id: drag.layerID) { $0.transform = drag.transform }
            }
            // ...and so does the camera's perspective in the hand, which moves
            // the card the camera sees (`CanvasSelectionGrips`).
            if let live = livePerspective {
                shown.setCameraValue(.cameraPerspective, live, atDocumentTimeMS: documentTimeMS)
            }
            guard shown.isSeenInSpace else { return nil }
            let delta = CGPoint(x: frame.minX - seen.minX, y: frame.minY - seen.minY)
            if delta != .zero {
                shown.updateLayer(id: selectedLayer.id) {
                    $0.frame = $0.frame.offsetBy(dx: delta.x, dy: delta.y)
                }
            }
            return shown.drawnMap(of: selectedLayer.id)
        }()
        func chromePoint(_ docPoint: CGPoint) -> CGPoint {
            if let spaceMap, let landed = spaceMap.apply(docPoint) {
                return viewport.viewPoint(fromDocument: landed)
            }
            return viewport.viewPoint(fromDocument: docPoint.applying(docToHandle))
        }

        // Universal blue selection box around what the layer DRAWS, for every
        // object type.
        if resizing {
            layerOutlineLayer.isHidden = true
        } else {
            var box = solidBox ?? inkBox(of: selectedLayer)
            // The frame above may be an in-flight move; carry the ink with it.
            if solidBox == nil, frame.origin != seen.origin {
                box = box.offsetBy(dx: frame.minX - seen.minX, dy: frame.minY - seen.minY)
            }
            // In Next the ring hugs the box with the mocks' 2 point softening,
            // so it never reads as a rounded shape's own border
            // (`next-picked-ring-hugs-the-box`). Otherwise it rounds with a
            // rounded shape, since four straight lines cut every corner off
            // (seen on the probe, 2026-09-08). The handles below stay on the
            // square frame corners, which is where a drag grabs.
            let radii = chromeLayer.pickedRingRadii(
                box: box, huggingBox: Experiments.shared.boxPickedRingEnabled,
                zoom: viewport.zoom)
            if let spaceMap {
                layerOutlineLayer.path = SelectionOutlineShape.path(
                    box: box, cornerRadii: radii,
                    through: spaceMap, transform: viewport.documentToView)
            } else {
                layerOutlineLayer.path = SelectionOutlineShape.path(
                    box: box,
                    cornerRadii: radii,
                    transform: docToHandle.concatenating(viewport.documentToView))
            }
            layerOutlineLayer.isHidden = false
        }

        if selectedLayer.hasEndpointHandles {
            // Lines/arrows/measures edit by their endpoints (round handles), not
            // the eight frame handles; no rotate knob.
            rotateKnobLayer.isHidden = true
            if !dragInFlight, offersOwnHandles(selectedLayer) {
                let handles = CGMutablePath()
                // Calipers expose their three handles (two feet + head); lines/
                // arrows their two ends.
                let points: [CGPoint] = selectedLayer.measure != nil
                    ? drawnMeasureHandles(selectedLayer)
                    : AnnotationEndpoint.allCases.compactMap { selectedLayer.editEndpoint($0) }
                // ...and then whatever the cards above it have been turned
                // by, so an arrow or a caliper inside a card on a slant wears
                // its ends on the arrow rather than beside it.
                let turn = inheritedTurn(of: selectedLayer.id)
                var marks: [HandleMark] = []
                for dp in points {
                    let p = viewport.viewPoint(fromDocument: dp.applying(turn))
                    handles.addEllipse(in: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10))
                    marks.append(HandleMark(center: p, shape: .circle(10), role: .grab))
                }
                // A picked arrow also wears a smaller handle halfway along its
                // line, which bends it (Next, `next-arrow-bend`).
                if let bend = offeredBendHandle(selectedLayer) {
                    let p = viewport.viewPoint(fromDocument: bend.applying(turn))
                    handles.addEllipse(in: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8))
                    marks.append(HandleMark(center: p, shape: .circle(8), role: .grab))
                }
                handlesLayer.path = handles
                markHandles(marks, on: handlesLayer)
                handlesLayer.isHidden = false
            } else {
                handlesLayer.isHidden = true
            }
        } else {
            // Eight square frame handles, hidden mid-drag and for text (which
            // resizes width-only via its own affordance).
            //
            // A path showing its POINTS wears none of them. Eight blue squares
            // round the box and a dot on every point are the same colour in the
            // same places — on the probe, a triangle's three points landed
            // exactly under three frame handles and disappeared into them
            // (2026-09-13) — and one of the two has to go. It is the same
            // bargain a line or an arrow already makes: the thing you edit a
            // shape BY is what its selection offers. The box itself still
            // draws, and the Position and Size fields still resize it
            // (`CanvasPathEdit`).
            let reworked = Experiments.shared.transformModesEnabled
            if !reworked, !dragInFlight, offersOwnHandles(selectedLayer), selectedLayer.allowsFrameResize,
               editablePath == nil {
                let handles = CGMutablePath()
                // Handles fit the thing they are round: on a selection too
                // small to hold them, the four edge midpoints drop away and the
                // corners step outside the outline, so the object itself is
                // still there to be grabbed and dragged. The press reads the
                // same layout, so every square drawn is a target and nothing
                // else is.
                let handleLayout = Handles.layout(in: frame, zoom: viewport.zoom)
                var marks: [HandleMark] = []
                for handle in handleLayout.handles {
                    let p = chromePoint(handleLayout.point(for: handle))
                    handles.addRect(CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8))
                    marks.append(HandleMark(center: p, shape: .square(8), role: .resize(handle)))
                }
                handlesLayer.path = handles
                markHandles(marks, on: handlesLayer)
                handlesLayer.isHidden = false
            } else {
                handlesLayer.isHidden = true
            }

            // Four dots just inside the corners of a shape that HAS corners,
            // each one rounding all four, or with ⌥ the corner it sits in. A
            // dot sits at the centre of the curve it controls, so it keeps up with the hand
            // holding it; on a square corner it rests a fixed distance in,
            // clear of the resize square sitting on the corner itself. A shape
            // too cramped to keep its edge handles wears none of them
            // (`CornerRadiusHandles`).
            if Experiments.shared.cornerHandlesEnabled, !dragInFlight,
               offersOwnHandles(selectedLayer), selectedLayer.offersCornerRadiusHandles,
               CornerRadiusHandles.offered(in: frame, zoom: viewport.zoom) {
                let dots = CGMutablePath()
                var marks: [HandleMark] = []
                let radii = liveRadii ?? selectedLayer.roundedCornerRadii
                for corner in CornerRadii.Corner.allCases {
                    // While one is in hand with ⌥, only that corner is moving,
                    // so only its dot is drawn, as on a path's corner knobs.
                    if let drag = cornerRadiusDrag, drag.oneCorner, corner != drag.corner {
                        continue
                    }
                    let p = chromePoint(CornerRadiusHandles.point(for: corner, in: frame,
                                                                  radii: radii,
                                                                  zoom: viewport.zoom))
                    dots.addEllipse(in: CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7))
                    marks.append(HandleMark(center: p, shape: .circle(7), role: .grab))
                }
                cornerRadiusHandlesLayer.path = dots
                markHandles(marks, on: cornerRadiusHandlesLayer)
                cornerRadiusHandlesLayer.isHidden = false
            }

            // Rotate knob with its stem, off the (transformed) top edge.
            if !reworked, !dragInFlight, offersRotation(selectedLayer),
               let knob = selectedLayer.rotateKnobPoint(zoom: viewport.zoom) {
                // The knob is floated off the layer's own turned top edge, and
                // then rides whatever the cards above it have been turned by,
                // so on a piece inside a card on a slant it stays out from the
                // edge it is attached to.
                var knobInView = viewport
                    .viewPoint(fromDocument: knob.applying(inheritedTurn(of: selectedLayer.id)))
                let topMid = chromePoint(CGPoint(x: frame.midX, y: frame.minY))
                // The 3D handles grow from the knob (`CanvasSpaceHandles`). A
                // layer seen in space wears its knob off the top edge the
                // camera sees, so the knob moves there too.
                let pivotOffset = CGPoint(x: selectedLayer.spacePivot.x - selectedLayer.frame.minX,
                                          y: selectedLayer.spacePivot.y - selectedLayer.frame.minY)
                if let placed = drawSpaceHandles(
                    for: selectedLayer, topMid: topMid,
                    middle: chromePoint(CGPoint(x: frame.midX, y: frame.midY)),
                    pivot: chromePoint(CGPoint(x: frame.minX + pivotOffset.x, y: frame.minY + pivotOffset.y)),
                    flatKnob: spaceMap == nil ? knobInView : nil) {
                    knobInView = placed
                }
                let path = CGMutablePath()
                path.move(to: topMid)
                path.addLine(to: knobInView)
                path.addEllipse(in: CGRect(x: knobInView.x - 5, y: knobInView.y - 5,
                                           width: 10, height: 10))
                rotateKnobLayer.path = path
                markHandles([HandleMark(center: knobInView, shape: .circle(10), role: .rotate)],
                            on: rotateKnobLayer)
                rotateKnobLayer.isHidden = false
            } else {
                rotateKnobLayer.isHidden = true
            }

            // The reworked selection (`next-transform-modes`): one set of
            // grips drawn flat at the frame's corners as seen, the knob, the
            // chip and the tag (`CanvasSelectionGrips`). Drawn through a drag
            // too, so the grip in the hand stays lit under it.
            if reworked, offersOwnHandles(selectedLayer) {
                drawSelectionGrips(for: selectedLayer, box: frame, toView: chromePoint,
                                   resizes: selectedLayer.allowsFrameResize && editablePath == nil,
                                   rotates: offersRotation(selectedLayer))
            } else {
                reshapeGhostLayer.path = nil
            }
        }

        refreshSnapGuides(in: viewport)
    }

    /// The guides on screen RIGHT NOW, whichever kind of drag put them there.
    /// A scripted walk samples this between the moves of one drag to count how
    /// often a snap is taken and given back, which is the only way to measure
    /// flicker from outside.
    var liveSnapGuides: (x: CGFloat?, y: CGFloat?) {
        let move = moveDrag?.snapped ?? multiMove.flatMap { $0.moved ? $0.snapped : nil }
        let resize = resizeDrag?.snapped
        return (move?.guideX ?? resize?.guideX ?? snapGuide?.x,
                move?.guideY ?? resize?.guideY ?? snapGuide?.y)
    }

    /// The lines that say what a drag just lined itself up with. Guides span
    /// the whole document so the alignment target is obvious. Driven by
    /// layer-move snapping OR a measure corner snapping to a detected UI edge —
    /// both magnetize to a document x/y and want the same full-span line.
    private func refreshSnapGuides(in viewport: Viewport) {
        let guides = CGMutablePath()
        let docFrame = viewport.documentFrameInView
        // A multi-selection snaps by the box it makes, and draws the same guide
        // a one-layer drag does. A RESIZE draws it too: it is lining up with
        // the same things a move lines up with.
        let move = moveDrag?.snapped ?? multiMove.flatMap { $0.moved ? $0.snapped : nil }
        let resize = resizeDrag?.snapped
        let guideX = move?.guideX ?? resize?.guideX ?? snapGuide?.x
        let guideY = move?.guideY ?? resize?.guideY ?? snapGuide?.y
        let spanX = move?.guideXSpan ?? resize?.guideXSpan
        let spanY = move?.guideYSpan ?? resize?.guideYSpan
        // A line to the picture's own edge or middle spans the whole picture,
        // because that is what it lines up with. A line to another LAYER
        // reaches only across the boxes it joins, with a little overhang, so a
        // canvas full of boxes does not fill with full-height rules every time
        // something is dragged.
        // A piece inside a card that has been TURNED lines up with the other
        // pieces in that card, and the numbers it lines up ON are written in
        // the card's upright space. So the line is built there and then swung
        // with the card: it lies ALONG the card's own edge, which is the only
        // place it would mean anything (`PhotonzDocument.snapPeers`).
        let guided = moveDrag?.layerID ?? multiMove?.pick.id ?? resizeDrag?.layerID
        let turn = guided.map { inheritedTurn(of: $0) } ?? .identity
        func line(_ a: CGPoint, _ b: CGPoint) {
            guides.move(to: viewport.viewPoint(fromDocument: a.applying(turn)))
            guides.addLine(to: viewport.viewPoint(fromDocument: b.applying(turn)))
        }
        if let x = guideX {
            if turn.isIdentity {
                let vx = viewport.viewPoint(fromDocument: CGPoint(x: x, y: 0)).x
                let ends = viewSpan(spanX, vertical: true, in: viewport)
                    ?? (docFrame.minY, docFrame.maxY)
                guides.move(to: CGPoint(x: vx, y: ends.0))
                guides.addLine(to: CGPoint(x: vx, y: ends.1))
            } else if let span = spanX {
                line(CGPoint(x: x, y: span.start - 6), CGPoint(x: x, y: span.end + 6))
            }
        }
        if let y = guideY {
            if turn.isIdentity {
                let vy = viewport.viewPoint(fromDocument: CGPoint(x: 0, y: y)).y
                let ends = viewSpan(spanY, vertical: false, in: viewport)
                    ?? (docFrame.minX, docFrame.maxX)
                guides.move(to: CGPoint(x: ends.0, y: vy))
                guides.addLine(to: CGPoint(x: ends.1, y: vy))
            } else if let span = spanY {
                line(CGPoint(x: span.start - 6, y: y), CGPoint(x: span.end + 6, y: y))
            }
        }
        snapGuideLayer.path = guides
        snapGuideLayer.isHidden = guides.isEmpty
        refreshGridSnapLines(in: viewport)
    }

    /// The grid line a drag came to rest on, lit up while it holds it.
    ///
    /// It answers a different question from the yellow guides above. A guide
    /// says "you lined up with THAT thing" and is news; the grid is pulling all
    /// the time, so a yellow cross on screen through every drag would say
    /// nothing and would drain the yellow of its meaning. Instead the line the
    /// edge landed on is drawn again in the grid's own accent at full strength,
    /// running right across the view the way the grid does, so the answer to
    /// "what did it catch" is one of the lines you are already looking at.
    ///
    /// The moment a real edge wins on an axis, `gridX`/`gridY` go quiet for
    /// that axis and the yellow guide takes over, which is exactly the handover
    /// a person expects: the grid holds you until something better does.
    func refreshGridSnapLines(in viewport: Viewport) {
        let (x, y) = liveGridSnapLines
        guard canvasGridEnabled, x != nil || y != nil,
              bounds.width > 0.5, bounds.height > 0.5 else {
            gridSnapLayer.path = nil
            gridSnapLayer.isHidden = true
            return
        }
        let path = CGMutablePath()
        // Whole view points, for the same reason the grid itself rounds: a one
        // point line off the pixel grid is a two point smear, and this one has
        // to sit exactly on the line underneath it.
        if let x {
            let vx = viewport.viewPoint(fromDocument: CGPoint(x: x, y: 0)).x.rounded()
            path.move(to: CGPoint(x: vx, y: bounds.minY))
            path.addLine(to: CGPoint(x: vx, y: bounds.maxY))
        }
        if let y {
            let vy = viewport.viewPoint(fromDocument: CGPoint(x: 0, y: y)).y.rounded()
            path.move(to: CGPoint(x: bounds.minX, y: vy))
            path.addLine(to: CGPoint(x: bounds.maxX, y: vy))
        }
        gridSnapLayer.path = path
        gridSnapLayer.isHidden = path.isEmpty
    }

    /// The grid lines lit up RIGHT NOW, for a scripted walk to read: the same
    /// pair `refreshGridSnapLines` draws, in document points.
    var liveGridSnapLines: (x: CGFloat?, y: CGFloat?) {
        let move = moveDrag?.snapped ?? multiMove.flatMap { $0.moved ? $0.snapped : nil }
        let resize = resizeDrag?.snapped
        // A shape being drawn lights the same lines as one being moved: the
        // end under the pointer is standing on them.
        let drawing = annotationDrag != nil || endpointDrag != nil
        let draw = drawing ? annotationGridSnap : (CGFloat?.none, CGFloat?.none)
        // The Pen puts its point down with a press of its own rather than a
        // drag, so it carries its own answer: the lines the anchor under the
        // hand is standing on, lit for as long as the button is down.
        let pen: (x: CGFloat?, y: CGFloat?) =
            tool == .pen ? penSession.pressGridLines : (nil, nil)
        // A point of a path being dragged is standing on its lines the same way.
        let point: (x: CGFloat?, y: CGFloat?) =
            pathAnchorDrag.flatMap { $0.moved ? $0.gridLines : nil } ?? (nil, nil)
        return (move?.gridX ?? resize?.gridX ?? draw.0 ?? point.x ?? pen.x,
                move?.gridY ?? resize?.gridY ?? draw.1 ?? point.y ?? pen.y)
    }

    /// A guide's reach, from canvas points into view points, with a few points
    /// of overhang at each end so the line visibly passes THROUGH the boxes it
    /// joins rather than stopping exactly at their corners.
    private func viewSpan(_ span: Snapping.Span?, vertical: Bool,
                          in viewport: Viewport) -> (CGFloat, CGFloat)? {
        guard let span else { return nil }
        let a = vertical
            ? viewport.viewPoint(fromDocument: CGPoint(x: 0, y: span.start)).y
            : viewport.viewPoint(fromDocument: CGPoint(x: span.start, y: 0)).x
        let b = vertical
            ? viewport.viewPoint(fromDocument: CGPoint(x: 0, y: span.end)).y
            : viewport.viewPoint(fromDocument: CGPoint(x: span.end, y: 0)).x
        return (min(a, b) - 6, max(a, b) + 6)
    }
}

/// How a layer's mixing is spelled to Core Animation, which is what draws the
/// sprite under your hand while you drag. It has to agree with the renderer's
/// Core Image filter (`DocumentRenderer.composite`) or a layer would change
/// appearance the moment you picked it up and change back when you let go.
///
/// Exhaustive on purpose: a sixth mode added to `BlendMode` stops this file
/// compiling rather than quietly dragging as Normal.
extension PhotonzCore.BlendMode {
    var compositingFilterName: String? {
        switch self {
        case .normal: nil
        case .multiply: "multiplyBlendMode"
        case .screen: "screenBlendMode"
        case .darken: "darkenBlendMode"
        case .lighten: "lightenBlendMode"
        case .add: "additionCompositing"
        }
    }
}
