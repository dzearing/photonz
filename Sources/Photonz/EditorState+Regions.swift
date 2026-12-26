import AppKit
import CoreGraphics
import Observation
import PhotonzCore
import PhotonzRender
import SwiftUI
import UniformTypeIdentifiers

// Pixel regions: filling them, deleting them, moving their content, and the
// foreground/background fill pair the paint bucket uses.
//
// Split out of EditorState.swift; nothing here changed on the way over.
extension EditorState {
    // MARK: - Fill colors (paint bucket)

    static let foregroundFillKey = "fill.foreground"
    static let backgroundFillKey = "fill.background"

    /// Whether the two fill commands have anything to paint. The Edit menu
    /// reads it to dim its rows, and the canvas presses ⌥⌫ under the same rule
    /// (`FillColors.canFill`), so a row that says yes and a key that does
    /// nothing cannot happen.
    var canFillWithFillColors: Bool {
        FillColors.canFill(hasPickedLayer: selectedLayerID != nil,
                           targetsPixels: selectionTargetsPixels,
                           hasRegion: selection != nil)
    }

    // MARK: - The selection box as four typed numbers

    /// The selection box when the Position & Size fields are describing the
    /// MARQUEE rather than the picked layers, else nil.
    ///
    /// The rule is `Nudge.target`, the same one the arrow keys use, so the
    /// panel and the keyboard can never disagree about whose numbers are on
    /// screen: with a selection tool in hand the marquee has both, and with
    /// the arrow tool the picked layer takes them back. A live region with
    /// nothing movable picked keeps them either way, since the alternative is
    /// a panel describing nothing.
    var regionGeometry: RegionGeometry? {
        guard selectionTargetsPixels, let region = selection,
              Nudge.target(pixelRegion: true,
                           regionToolActive: activeTool.isRegionSelectionTool,
                           layerWouldMove: nudgeWouldMoveALayer) == .region
        else { return nil }
        return RegionGeometry(bounds: region.bounds)
    }

    /// Whether an arrow key has a layer to move. The canvas asks the same
    /// question of its own copy of the selection (`nudgeWouldMoveALayer` in
    /// CanvasView); this is it asked of the state the panel reads, so the two
    /// answer alike. A locked layer counts as nothing, since a nudge and a
    /// typed number both leave it where it is.
    var nudgeWouldMoveALayer: Bool {
        let picked = actionableLayerIDs
        if picked.count > 1 { return document?.multiLayerDrag(moving: picked) != nil }
        guard let id = picked.first, let layer = document?.canvasLayer(id: id) else { return false }
        return !layer.isLocked
    }

    /// A number typed into one of the four fields while the panel is reading
    /// the marquee: the outline moves or scales to it.
    ///
    /// An undo step, like every other act on the marquee: a number typed here
    /// and an arrow key on the canvas both move the outline, so ⌘Z takes back
    /// either. A run of them collapses into one step, so holding the arrow in
    /// a field is one press to undo rather than thirty.
    func setRegionGeometry(field: LayerGeometryField, to value: CGFloat) {
        guard let box = regionGeometry?.applying(value, to: field) else { return }
        commitRegionBox(box)
    }

    /// An arrow key inside one of those fields: the same 1 and 10 the canvas
    /// nudges the marquee by, applied to the number you are standing in.
    func stepRegionGeometry(field: LayerGeometryField, direction: Int, coarse: Bool) {
        guard let box = regionGeometry?.stepping(field, direction: direction, coarse: coarse) else {
            return
        }
        commitRegionBox(box)
    }

    /// The outline scaled and moved so its box is exactly `box`. A refusal
    /// leaves the selection as it was rather than dropping it, so a slipped
    /// keystroke can never lose the marquee.
    private func commitRegionBox(_ box: CGRect) {
        guard let resized = selection?.resized(to: box) else { return }
        setSelection(resized, captureLayers: false, run: "region-geometry")
    }

    /// X — swap foreground and background, like Photoshop.
    func swapFillColors() {
        (foregroundFillHex, backgroundFillHex) = (backgroundFillHex, foregroundFillHex)
    }

    /// Fills `id` with a color via the bucket semantics (`Fill.filled`): solid
    /// content for photos, interior fill for boxes, recolor for strokes/text/
    /// measures, backdrop for collages. One undo step; no-op when the content
    /// refuses (zoom callouts).
    func fillLayer(id: UUID, hex: String) {
        guard let layer = document?.layer(id: id) else { return }
        var solidRef: ImageRef?
        if layer.imageRef != nil {
            guard let solid = Self.solidImage(hex: hex) else { return }
            solidRef = store.register(solid)
        }
        guard var filled = Fill.filled(layer, colorHex: hex, solidRef: solidRef) else { return }
        // Filling a layer with no marquee up fills the WHOLE layer, and on a
        // layer with nothing on it the whole of it is the picture — the same
        // answer Photoshop gives. Without this the colour would land on a box
        // with no size and nothing would appear.
        if layer.hasNothingOnIt, let canvas = document?.canvasSize {
            filled.frame = CGRect(origin: .zero, size: canvas)
        }
        discardDragPreview()
        perform { $0.updateLayer(id: id) { $0 = filled } }
        recordRecentColor(hex: hex)
    }

    /// Bucket click on the canvas: fill the hit layer — or, when the click
    /// lands on the locked Background (which hit-testing skips), fill that.
    /// `useBackground` (⌥) fills with the background color instead.
    func fillLayer(at point: CGPoint, hit: UUID?, useBackground: Bool) {
        // While a pixel region exists the bucket fills THE REGION, not the
        // layer — and clicks outside it do nothing (Photoshop).
        if selectionTargetsPixels, let region = selection {
            guard region.contains(point) else { return }
            // Inside the marquee the bucket is asking for the same thing ⌥⌫
            // asks for, so it gets the same answer rather than going quiet
            // where the key explains itself. A click OUTSIDE the marquee is
            // still silent: that one is not a refusal, it is a miss.
            if let refusal = regionSliceRefusal(action: .fill) {
                raiseRegionSliceRefusal(refusal, layer: regionSubjectID)
                return
            }
            guard let target = regionTargetID(preferring: hit) else { return }
            fillRegion(hex: useBackground ? backgroundFillHex : foregroundFillHex, into: target)
            return
        }
        let target = hit ?? document?.layers.first(where: {
            $0.isLocked && $0.imageRef != nil && $0.frame.contains(point)
        })?.id
        guard let target else { return }
        let hex = useBackground ? backgroundFillHex : foregroundFillHex
        if floodFill(at: point, into: target, hex: hex) { return }
        fillLayer(id: target, hex: hex)
    }

    /// The bucket on a picture, Photoshop's way: flood the area of similar
    /// colour around the click in that layer's own pixels and fill only it
    /// (`BucketFill`, steered by Tolerance, Anti-alias and Contiguous). The
    /// layer keeps its box and its place, and the fill is one undo step.
    ///
    /// False when the layer is not a plain picture this can read pixel for
    /// pixel (a shape, text, a picture that has been cropped or turned, or a
    /// layer with nothing on it yet), which leaves the caller's whole-layer
    /// fill to answer as it always has. The flood runs off the main thread: a
    /// Retina screenshot is twelve million pixels to walk.
    private func floodFill(at point: CGPoint, into id: UUID, hex: String) -> Bool {
        guard let layer = document?.layer(id: id), let ref = layer.imageRef,
              layer.crop == nil, layer.transform.isIdentity, !layer.hasNothingOnIt,
              layer.frame.width > 0, layer.frame.height > 0,
              let bitmap = store.image(for: ref) else { return false }
        // A click outside the picture's own box has nothing of it to flood.
        guard layer.frame.contains(point) else { return true }
        let pixel = CGPoint(x: (point.x - layer.frame.minX) * CGFloat(bitmap.width) / layer.frame.width,
                            y: (point.y - layer.frame.minY) * CGFloat(bitmap.height) / layer.frame.height)
        let options = bucketOptions
        let frame = layer.frame
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let filled = BucketFill.filled(bitmap, at: pixel, hex: hex, options: options)
            else { return }
            await MainActor.run {
                // Dropped if the picture changed underneath the flood: its
                // pixels would land on a layer they were not read from.
                guard let self, let now = self.document?.layer(id: id),
                      now.imageRef == ref, now.frame == frame else { return }
                let newRef = self.store.register(filled)
                self.discardDragPreview()
                self.perform { $0.updateLayer(id: id) { $0.content = .image(newRef) } }
                self.recordRecentColor(hex: hex)
            }
        }
        return true
    }

    /// ⌥⌫ — fill the selected layer with the foreground (or background)
    /// color; with a pixel region active, fill the region instead.
    ///
    /// A marquee over something no piece can be filled in — a shape, a piece of
    /// text, a picture that has been cropped or turned — is REFUSED, out loud
    /// (`RegionSliceRefusal`), the same as ⌘X and ⌫ over the very same marquee.
    /// It used to fall off the end of the region branch and do nothing at all,
    /// so this was the one key in the family that still went quiet.
    func fillSelectedLayer(useBackground: Bool) {
        let hex = useBackground ? backgroundFillHex : foregroundFillHex
        if selectionTargetsPixels, selection != nil {
            if let refusal = regionSliceRefusal(action: .fill) {
                raiseRegionSliceRefusal(refusal, layer: regionSubjectID)
                return
            }
            if let target = regionTargetID() { fillRegion(hex: hex, into: target) }
            return
        }
        guard let id = selectedLayerID else { return }
        fillLayer(id: id, hex: hex)
    }

    /// The refusal the picked layer would raise for a region op, or nil when
    /// it can be sliced, the flag is off, or nothing is picked (a marquee with
    /// no pick still has the Background to land on, so there is nothing to
    /// refuse). One place, so the three keys and the bucket cannot drift into
    /// saying different things about the same layer.
    func regionSliceRefusal(action: RegionSliceRefusal.Action) -> RegionSliceRefusal? {
        guard Experiments.shared.cutSaysWhatItCannotDoEnabled,
              let subject = regionSubjectID, let layer = document?.layer(id: subject)
        else { return nil }
        return RegionSliceRefusal.refusal(for: layer, action: action)
    }

    /// The layer the refusal is ABOUT, which is the same one the op would have
    /// acted on (`RegionTarget.subject`): the one row picked, or the one of
    /// several picked rows the marquee is over.
    var regionSubjectID: UUID? {
        guard let document else { return nil }
        return RegionTarget.subject(picked: selectedLayerID, multi: multiSelectedLayerIDs,
                                    region: selection?.bounds ?? .null, in: document)
    }

    // MARK: - Region-targeted ops (17.5)

    /// The image layer a region op bakes into (`RegionTarget`): the layer you
    /// picked, so ⌫, fill, copy and a drag of the region's pixels all land on
    /// the same one. `hit` is the layer under the pointer, which only answers
    /// when nothing is picked, and the locked Background answers last.
    private func regionTargetID(preferring hit: UUID? = nil) -> UUID? {
        guard let document, let region = selection else { return nil }
        return RegionTarget.id(picked: selectedLayerID, multi: multiSelectedLayerIDs, hit: hit,
                               region: region.bounds, in: document)
    }

    /// Whether a region op could bake into THIS layer (`RegionTarget.canSlice`).
    func canSliceRegion(from id: UUID) -> Bool {
        guard let layer = document?.layer(id: id) else { return false }
        return RegionTarget.canSlice(layer)
    }

    /// Bakes a region op into an image layer's bitmap as ONE undo step. The
    /// region path maps from document space into bitmap pixels through the
    /// layer's frame (bitmaps stretch to their frame at render time).
    @discardableResult
    private func bakeRegion(into id: UUID, op: (CGImage, CGPath) -> CGImage?) -> Bool {
        guard let region = selection, let document,
              let layer = document.layer(id: id), let ref = layer.imageRef,
              layer.crop == nil, layer.transform.isIdentity,
              layer.frame.width > 0, layer.frame.height > 0,
              let bitmap = store.image(for: ref) else { return false }
        var docToBitmap = CGAffineTransform(scaleX: CGFloat(bitmap.width) / layer.frame.width,
                                            y: CGFloat(bitmap.height) / layer.frame.height)
            .translatedBy(x: -layer.frame.minX, y: -layer.frame.minY)
        let localPath = region.path.copy(using: &docToBitmap) ?? region.path
        guard let baked = op(bitmap, localPath) else { return false }
        let newRef = store.register(baked)
        discardDragPreview()
        perform { $0.updateLayer(id: id) { $0.content = .image(newRef) } }
        return true
    }

    /// Fills the selection region with `hex` into the target image layer's
    /// pixels. The selection stays up afterwards (Photoshop).
    ///
    /// The layer comes out the size of the pixels it now has
    /// (`RegionFill`): a box filled on a layer with nothing on it makes the
    /// layer exactly that box, and paint that lands outside the box grows it
    /// to take the new paint in. That is the same rule a region delete already
    /// follows in the other direction, and the colour and the new box land in
    /// ONE undo step, so a single ⌘Z puts both back.
    ///
    /// The locked Background is the exception, exactly as it is for a delete:
    /// it must stay the size of the picture, so it takes the plain bake.
    @discardableResult
    func fillRegion(hex: String, into id: UUID) -> Bool {
        if Experiments.shared.layerBoxIsItsPixelsEnabled,
           document?.layer(id: id)?.isLocked == false {
            return fillRegionSizingTheLayer(hex: hex, into: id)
        }
        let filled = bakeRegion(into: id) { RegionOps.filled($0, path: $1, hex: hex) }
        if filled { recordRecentColor(hex: hex) }
        return filled
    }

    /// The fill that leaves the layer the size of its pixels. Separate from
    /// `bakeRegion` because that one paints INTO the bitmap it was handed and
    /// can only ever keep the box it already had; this one may hand back a
    /// bigger sheet, a smaller one, or the layer's first one.
    private func fillRegionSizingTheLayer(hex: String, into id: UUID) -> Bool {
        guard let region = selection, let document,
              let layer = document.layer(id: id), layer.imageRef != nil,
              layer.crop == nil, layer.transform.isIdentity else { return false }
        // A layer with a box but no bitmap in the store is not a layer this can
        // reason about; one with nothing on it has no bitmap by design.
        let bitmap = layer.imageRef.flatMap { store.image(for: $0) }
        guard bitmap != nil || layer.hasNothingOnIt else { return false }
        guard let painted = RegionFill.fill(image: bitmap, frame: layer.frame,
                                            path: region.path, hex: hex,
                                            pixelsPerPoint: document.pixelScale,
                                            within: CGRect(origin: .zero,
                                                           size: document.canvasSize))
        else { return false }
        let newRef = store.register(painted.image)
        discardDragPreview()
        perform { $0.updateLayer(id: id) {
            $0.content = .image(newRef)
            $0.frame = painted.frame
        } }
        recordRecentColor(hex: hex)
        return true
    }

    /// ⌫ with a pixel region: SLICE the target image layer — erase the
    /// region, then tighten the layer's frame to the surviving pixels
    /// (Photoshop's bounds are derived from content, so deletes shrink
    /// layers there too). Deleting every pixel removes the layer. The locked
    /// Background instead fills with the background color and keeps its
    /// size (it must stay canvas-sized).
    func deleteRegion() {
        guard selectionTargetsPixels, let region = selection else { return }
        // A picked layer no piece can be taken out of takes the op nowhere
        // else (`RegionTarget`), so this used to be a key that did nothing and
        // said nothing. Say which it was instead (`RegionSliceRefusal`).
        if let refusal = regionSliceRefusal(action: .erase) {
            raiseRegionSliceRefusal(refusal, layer: regionSubjectID)
            return
        }
        guard let id = regionTargetID(),
              let document, let layer = document.layer(id: id) else { return }
        if layer.isLocked {
            fillRegion(hex: backgroundFillHex, into: id)
            return
        }
        guard let ref = layer.imageRef, layer.crop == nil, layer.transform.isIdentity,
              layer.frame.width > 0, layer.frame.height > 0,
              let bitmap = store.image(for: ref) else { return }
        var docToBitmap = CGAffineTransform(scaleX: CGFloat(bitmap.width) / layer.frame.width,
                                            y: CGFloat(bitmap.height) / layer.frame.height)
            .translatedBy(x: -layer.frame.minX, y: -layer.frame.minY)
        let localPath = region.path.copy(using: &docToBitmap) ?? region.path
        guard let erased = RegionOps.erased(bitmap, path: localPath) else { return }
        discardDragPreview()
        guard let trimmed = RegionOps.trimmed(erased) else {
            deleteLayer(id: id) // the delete consumed the whole layer
            return
        }
        let newRef = store.register(trimmed.image)
        let newFrame = trimmed.rect.applying(docToBitmap.inverted())
        perform { $0.updateLayer(id: id) {
            $0.content = .image(newRef)
            $0.frame = newFrame
        } }
    }

    // MARK: - New Layer via Cut (⇧⌘J)

    /// Whether ⇧⌘J has anything to do. A marquee over pixels is the whole
    /// test: which layer it lands on, and whether that layer can take it, is
    /// answered out loud when the key is pressed rather than by a dim row, so
    /// somebody holding a marquee over a rectangle gets a reason instead of
    /// silence.
    var canCutSelectionToLayer: Bool {
        Experiments.shared.newLayerViaCutEnabled && selectionTargetsPixels && selection != nil
    }

    /// ⇧⌘J, "New Layer via Cut": the piece inside the marquee lifts onto a
    /// layer of its own, and the space it came from fills in with what was
    /// around it.
    ///
    /// Photoshop's Layer Via Cut leaves a hole. Filling it is the reason this
    /// is worth having, and none of the filling is new: `SmartCut` walks the
    /// ring round whatever outline the marquee has and `PatchDecision` decides
    /// what goes in it, the same pair Separate into Layers uses.
    ///
    /// It takes from the layer the marquee's whole family takes from
    /// (`RegionTarget`) rather than from everything flattened together: a cut
    /// that healed the composite would be writing into layers nobody chose. A
    /// marquee over something no piece can come out of is REFUSED out loud,
    /// exactly as ⌘X, ⌫ and ⌥⌫ already are over the very same marquee.
    func newLayerViaCut() {
        guard Experiments.shared.newLayerViaCutEnabled,
              selectionTargetsPixels, let region = selection, let document else { return }
        if let refusal = regionSliceRefusal(action: .cutToLayer) {
            raiseRegionSliceRefusal(refusal, layer: regionSubjectID)
            return
        }
        guard let id = regionTargetID(), let layer = document.layer(id: id),
              let ref = layer.imageRef, layer.crop == nil, layer.transform.isIdentity,
              layer.frame.width > 0, layer.frame.height > 0,
              let bitmap = store.image(for: ref) else { AppBeep.play(); return }
        var docToBitmap = CGAffineTransform(scaleX: CGFloat(bitmap.width) / layer.frame.width,
                                            y: CGFloat(bitmap.height) / layer.frame.height)
            .translatedBy(x: -layer.frame.minX, y: -layer.frame.minY)
        let localPath = region.path.copy(using: &docToBitmap) ?? region.path
        // Nothing under the marquee: an invisible new layer is worse than an
        // honest refusal, and it is what ⌘C says with the same marquee.
        guard let cut = SmartCut.cut(bitmap, path: localPath) else { AppBeep.play(); return }
        // Named the way duplicating that layer names it, so the panel reads
        // "Background 2" over "Background" rather than filing an anonymous
        // piece.
        let name = LayerNaming.copyName(of: layer.name,
                                        taken: Set(document.allLayers.map(\.name)))
        let pieceRef = store.register(cut.piece)
        let patchedRef = store.register(cut.patched)
        discardDragPreview()
        var newID: UUID?
        perform {
            newID = $0.cutRegionToLayer(id: id, patched: patchedRef, piece: pieceRef,
                                        pieceFrame: cut.pieceRect.applying(docToBitmap.inverted()),
                                        name: name)?.id
        }
        // The marquee has done its job, like Photoshop's Layer via Cut, and
        // the piece is in your hand so it can be dragged straight away.
        selection = nil
        selectedLayerID = newID
        // Only when the app could not read what went behind the piece. A cut
        // whose surroundings agreed changed the canvas in front of the person
        // who asked for it, and a pill saying so is nagging.
        if cut.heal != .matched { raiseCanvasNotice(.cutToOwnLayer(cut.heal)) }
    }

    // MARK: Region content move (Photoshop Move-tool semantics)

    /// Select(V)-tool drag starting inside a pixel region: lift the region's
    /// pixels off the target layer and float them (⌥ floats a COPY, leaving
    /// the original). Returns the floating content's doc frame — the canvas
    /// drives the sprite with it — or nil when nothing bakeable is under the
    /// region. Preview pieces render off-main like a layer drag.
    func beginRegionMove(copy: Bool) -> CGRect? {
        guard selectionTargetsPixels, let region = selection, let document,
              let targetID = regionTargetID(), let layer = document.layer(id: targetID),
              let ref = layer.imageRef, layer.crop == nil, layer.transform.isIdentity,
              layer.frame.width > 0, layer.frame.height > 0,
              let bitmap = store.image(for: ref) else { return nil }
        var docToBitmap = CGAffineTransform(scaleX: CGFloat(bitmap.width) / layer.frame.width,
                                            y: CGFloat(bitmap.height) / layer.frame.height)
            .translatedBy(x: -layer.frame.minX, y: -layer.frame.minY)
        let localPath = region.path.copy(using: &docToBitmap) ?? region.path
        // The hole: transparent on normal layers; the locked Background gets
        // the background color (Photoshop's Move-from-Background behavior).
        let holed = layer.isLocked
            ? RegionOps.filled(bitmap, path: localPath, hex: backgroundFillHex)
            : RegionOps.erased(bitmap, path: localPath)
        guard let holed, let content = RegionOps.extracted(bitmap, path: localPath) else { return nil }
        let localBounds = localPath.boundingBoxOfPath.integral
            .intersection(CGRect(x: 0, y: 0, width: bitmap.width, height: bitmap.height))
        let contentFrame = localBounds.applying(docToBitmap.inverted())
        regionMove = (targetID, content, contentFrame, holed, copy)

        // Preview pieces (async, like beginLayerDrag): underlay = composite
        // with the hole showing (or unchanged for a copy), sprite = content.
        dragPreview = nil
        clearPreviewAfterNextFrame = false
        dragPreviewGeneration += 1
        let generation = dragPreviewGeneration
        var underlayDoc = displayFiltered(document)
        var tempRef: ImageRef?
        if !copy {
            let holedRef = store.register(holed)
            tempRef = holedRef
            underlayDoc.updateLayer(id: targetID) { $0.content = .image(holedRef) }
        }
        // The lifted pixels land back in their own layer, so whatever is drawn
        // over that layer is floated over them too (`DragStackSplit`). A stack
        // that cannot be cut that way keeps the lifted pixels on top.
        let split = displayFiltered(document).dragStackSplit(at: targetID)
        let above = split?.above
        for id in split?.over ?? [] { underlayDoc.updateLayer(id: id) { $0.isVisible = false } }
        let blend = layer.effectiveBlendMode
        let renderer = previewRenderer
        let store = store
        Task.detached(priority: .userInitiated) { [weak self] in
            let underlay = renderer.render(underlayDoc, store: store)
            let overlay = above.flatMap { renderer.render($0, store: store) }
            if let tempRef { store.remove(tempRef) }
            await MainActor.run {
                guard let self, self.dragPreviewGeneration == generation, let underlay,
                      (above == nil) == (overlay == nil) else { return }
                self.dragPreview = DragPreview(layerID: targetID, underlay: underlay,
                                               sprite: content, overlay: overlay, padding: 0, blendMode: blend)
            }
        }
        return contentFrame
    }

    /// Mouse-up: bake the floated content into the target layer at its new
    /// spot — ONE undo step — and move the selection outline with it. A zero
    /// delta (a mere click) bakes nothing.
    func commitRegionMove(delta: CGPoint) {
        guard let session = regionMove, delta != .zero,
              let document, let layer = document.layer(id: session.targetID),
              let ref = layer.imageRef, let bitmap = store.image(for: ref),
              layer.frame.width > 0, layer.frame.height > 0 else {
            cancelRegionMove()
            return
        }
        let base = session.copy ? bitmap : session.holed
        // The stamp rect in bitmap pixels: content frame + delta, mapped back.
        let docToBitmap = CGAffineTransform(scaleX: CGFloat(bitmap.width) / layer.frame.width,
                                            y: CGFloat(bitmap.height) / layer.frame.height)
            .translatedBy(x: -layer.frame.minX, y: -layer.frame.minY)
        let stampRect = session.contentFrame.offsetBy(dx: delta.x, dy: delta.y)
            .applying(docToBitmap)
        guard let stamped = RegionOps.stamped(base, overlay: session.content, at: stampRect) else {
            cancelRegionMove()
            return
        }
        regionMove = nil
        dragPreviewGeneration += 1 // cancels an in-flight preview session
        clearPreviewAfterNextFrame = dragPreview != nil
        let newRef = store.register(stamped)
        perform { $0.updateLayer(id: session.targetID) { $0.content = .image(newRef) } }
        // The selection follows its content (Photoshop), inside the same step
        // as the bake: one ⌘Z puts the pixels and the outline back together.
        if let moved = selection?.translated(by: CGVector(dx: delta.x, dy: delta.y)) {
            setSelection(moved, captureLayers: false, recording: false)
        }
    }

    /// Esc / zero-move: drop the float; the document never changed.
    func cancelRegionMove() {
        regionMove = nil
        dragPreviewGeneration += 1
        dragPreview = nil
    }

    /// Layer ▸ New Layer: an empty image layer on top, selected — with the
    /// selection region PRESERVED, so select → new layer → fill lands paint on
    /// the fresh layer (the Photoshop flow).
    ///
    /// It has NO BOX. Nothing has been painted on it, so it has no size to
    /// report, no handles, and no sheet of transparent pixels behind it: on a
    /// twelve megapixel picture that sheet was about 48 MB of nothing. The
    /// first paint gives it its box (`fillRegion`).
    func newEmptyLayer() {
        guard let document else { return }
        let size = document.canvasSize
        // One transparent pixel rather than a picture-sized sheet: a layer has
        // to reference a bitmap to be a picture at all, and this is the
        // smallest one that says "a picture with nothing on it yet".
        let pixels = Experiments.shared.layerBoxIsItsPixelsEnabled
            ? CGSize(width: 1, height: 1) : size
        let frame = Experiments.shared.layerBoxIsItsPixelsEnabled
            ? CGRect.zero : CGRect(origin: .zero, size: size)
        let w = Int(pixels.width.rounded()), h = Int(pixels.height.rounded())
        guard w > 0, h > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let transparent = context.makeImage() else { return }
        let ref = store.register(transparent)
        let layer = placedInTimeIfDrawnOnVideo(Layer(name: "Layer", content: .image(ref), frame: frame))
        perform { $0.addLayer(layer) }
        selectedLayerID = layer.id
    }

    /// New Prop (an agent's, and Layer's without the 3D view): a rounded solid in the middle of the canvas, lifted a
    /// little off the set and picked (`PropKind`). A solid with no shadow
    /// reads as a sticker, so a document with no light gets the standard one
    /// in the same step: pieces lying flat cast nothing, so nothing else on
    /// the canvas changes.
    func newProp(_ kind: PropKind) {
        guard let document else { return }
        let middle = CGPoint(x: document.canvasSize.width / 2, y: document.canvasSize.height / 2)
        let layer = placedInTimeIfDrawnOnVideo(kind.layer(centeredAt: middle))
        perform {
            if $0.light == nil { $0.light = SceneLight() }
            $0.addLayer(layer)
        }
        selectedLayerID = layer.id
    }

    /// ⌫ with the (locked) Background selected: reset it to the background
    /// color — "clear it / make the background default".
    func clearBackgroundLayer() {
        guard let id = selectedLayerID, let layer = document?.layer(id: id),
              layer.isLocked, layer.imageRef != nil else { return }
        fillLayer(id: id, hex: backgroundFillHex)
    }

    /// A tiny solid bitmap; layer frames stretch it (identical pixels resample
    /// to the same color).
    private static func solidImage(hex: String) -> CGImage? {
        guard let rgba = RGBA(hex: hex),
              let context = CGContext(data: nil, width: 8, height: 8,
                                      bitsPerComponent: 8, bytesPerRow: 32,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.setFillColor(CGColor(srgbRed: rgba.r, green: rgba.g, blue: rgba.b, alpha: rgba.a))
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        return context.makeImage()
    }
}
