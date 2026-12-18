import AppKit
import PhotonzCore

// What a drag says about itself while it is happening.
//
// A small pill rides under whatever is being dragged and carries the reading
// that drag is CHANGING: where it is going while you move it, how big it is
// becoming while you resize it, sweep a selection box, or pull a point on a
// path. It is there only while the button is down.
//
// It lives HERE, in the canvas view, rather than in `EditorState`, and that is
// the whole reason it can keep up. Every one of these boxes already exists on
// this side: a move and a resize keep theirs in `moveDrag`/`resizeDrag`, a
// sweep in `marquee`, and a path reshape writes `selectedLayerFrame` on every
// single frame (`CanvasPathEdit`). A readout that asked EditorState instead
// would be an observable read on every pointer move, which re-runs the editor
// body sixty times a second — exactly what `EditorCanvasSurface` exists to
// stop — and it would be WRONG for a path drag anyway, because a reshape never
// writes `previewMoves` and the document holds the pre-drag shape for the whole
// gesture.
//
// The rules about what it says and where it goes are `DragReadout`, in
// PhotonzCore, where they are tested.

extension CanvasNSView {

    /// How the pill is drawn. Deliberately the same plate the canvas already
    /// uses for the sentence a drag in the air says (`CanvasTextStyleDrop`), so
    /// the canvas has one voice for "this is about the thing in your hand"
    /// rather than two.
    enum DragReadoutPill {
        /// Room round the words inside the plate.
        static let inset = CGSize(width: 9, height: 4)
        /// How far clear of the box it sits, in screen points, so the gap looks
        /// the same at every zoom.
        static let gap: CGFloat = 12
    }

    /// The type on the pill. It lives on the view rather than in the enum
    /// above because a font is not `Sendable`, and the view is on the main
    /// actor already.
    static let dragReadoutFont = NSFont.systemFont(ofSize: 11, weight: .semibold)

    // MARK: What is being dragged

    /// The drag in flight and the box it is standing on, in CANVAS
    /// coordinates, or nil when nothing is being dragged.
    ///
    /// The order mirrors the order the canvas already resolves a drag in, so
    /// the pill can never describe a different gesture than the one the outline
    /// is following. A press that has not travelled past the click tolerance is
    /// not a drag and gets nothing: a click that happens to pick a layer should
    /// not flash a number at you.
    var dragReadoutSubject: (kind: DragReadout.Kind, box: CGRect, reading: DragReadout.Subject)? {
        guard Experiments.shared.dragReadoutEnabled else { return nil }
        // With the transform values open, a move, a resize and a 3D handle
        // are read there, with the value in hand outlined, and a pill would
        // say the same thing twice (`TransformValuesPopover`). Closed, the
        // pill reads the drag as it always has.
        let barCarries = isTransformValuesOpen()
        // A path point or lever first, for the same reason `mouseDragged`
        // reads it first: with points showing, the drag belongs to them.
        if let drag = pathAnchorDrag, drag.moved, let box = selectedLayerFrame {
            return reading(.reshape, canvasBox: box, of: drag.layerID)
        }
        // A 3D handle reads the one value it is changing, under the layer.
        if !barCarries, let drag = spaceHandleDrag, drag.moved, let box = selectedLayerFrame {
            return (.resize, box, .space(drag.handle, drag.turn))
        }
        // A corner knob reads the radius it is pulling, under the shape.
        if let drag = pathCornerDrag, drag.moved, let box = selectedLayerFrame {
            return (.reshape, box, .radius(drag.radius))
        }
        // So does a rectangle's corner dot.
        if let drag = cornerRadiusDrag, drag.moved, let box = selectedLayerFrame {
            return (.reshape, box, .radius(drag.radii[drag.corner]))
        }
        // The crop box, drawn or pulled by a handle, says the size it will
        // keep; carried, where it now sits. It is a box on the picture, so the
        // picture's own numbers are the reading.
        if let cropDrag, cropDrag.moved, let box = cropRect {
            if case .move = cropDrag.kind { return (.move, box, DragReadout.subject(.move, box: box)) }
            return (.sweep, box, DragReadout.subject(.sweep, box: box))
        }
        // A shape on an icon: the tag above it is reading this drag already, in
        // the icon's units, and two labels on one box is one too many.
        if iconPlaceTagShown != nil, resizeDrag != nil || moveDrag?.copying == false { return nil }
        // A turn by the knob on a layer with keys: the size pill carries on
        // through it with the key and the time, as the mock draws it, under
        // the box the turned layer takes up so it never lands on a corner
        // swung down into it. A layer with no keys says nothing while it
        // turns, as before.
        if !barCarries, let drag = transformDrag, case .rotate = drag.kind,
           drag.transform.rotation != drag.startTransform.rotation,
           document?.isAnimating(layerID: drag.layerID) == true, let frame = selectedLayerFrame {
            if let layer = document?.canvasLayer(id: drag.layerID), placesBySight(layer), let box = liveSolidBox(of: layer) {
                return reading(.resize, canvasBox: box, of: drag.layerID)
            }
            let c = drag.center
            let spin = CGAffineTransform(translationX: c.x, y: c.y)
                .rotated(by: drag.transform.rotation).translatedBy(x: -c.x, y: -c.y)
            return (.resize, frame.applying(spin), reading(.resize, canvasBox: frame, of: drag.layerID).reading)
        }
        if !barCarries, let resizeDrag, resizeDrag.frame != resizeDrag.startFrame {
            let box = landedBox(of: resizeDrag.layerID, at: resizeDrag.frame)
            return reading(.resize, canvasBox: box, of: resizeDrag.layerID)
        }
        // An alignment guide's box is its line plus its readout chip, so its
        // corner is a number nobody can use; the chip says what it reads.
        if let moveDrag, moveDrag.moved, !barCarries || moveDrag.copying,
           document?.canvasLayer(id: moveDrag.layerID)?.alignmentGuideLine == nil {
            let box = landedBox(of: moveDrag.layerID, at: CGRect(origin: moveDrag.snapped.origin, size: moveDrag.size))
            return reading(.move, canvasBox: box, of: moveDrag.layerID)
        }
        if let multiMove, multiMove.moved, !barCarries || multiMove.copying {
            // A whole selection has no one layer and no one parent, so the box
            // the selection makes on the canvas IS the reading.
            let box = liveBounds(multiMove, at: multiMove.snapped.origin)
            return reading(.move, canvasBox: box, of: nil)
        }
        // The two sweeps: the arrow tool's band round layers, and the region
        // tools' band round pixels. Both are answered by the box on screen.
        if let viewport, let marquee, let box = marquee.selectionRect(in: viewport.documentSize) {
            return reading(.sweep, canvasBox: box, of: nil)
        }
        // The same band drawn while a picked path shows its points: a press
        // on bare canvas starts THIS sweep instead of the one above
        // (`beginPathPointSweep`), and it looks the same and goes round the
        // same box, so it says its size the same way. It reads the band as it
        // is drawn, and stays quiet until the press has travelled far enough
        // to be a band at all, exactly as the layer band does.
        if let viewport, let sweep = pathPointSweep,
           sweep.drag.selectionRect(in: viewport.documentSize) != nil {
            return reading(.sweep, canvasBox: pathPointSweepRect(sweep), of: nil)
        }
        if let viewport, let session = regionDrag,
           let box = session.drag.selectionRect(in: viewport.documentSize) {
            return reading(.sweep, canvasBox: box, of: nil)
        }
        return nil
    }

    /// The numbers to print, for a box the canvas is holding.
    ///
    /// The canvas works in canvas space and shows a box with its slack already
    /// taken off; a layer's numbers are stored in its PARENT'S space with the
    /// slack in. The pill goes through the same door a commit does
    /// (`EditorState.storedCanvasFrame`), so the number under the pointer is
    /// the number the drag is about to land, and the Position and Size fields
    /// read the same thing the moment you let go. Without it a label inside a
    /// button would say where it sits on the canvas while the panel says where
    /// it sits in the button.
    private func reading(_ kind: DragReadout.Kind, canvasBox: CGRect, of id: UUID?)
        -> (kind: DragReadout.Kind, box: CGRect, reading: DragReadout.Subject) {
        guard let id, let document, let layer = document.layer(id: id),
              let parent = document.parentSpaceFrame(layer.withSlack(canvasBox), of: id)
        else { return (kind, canvasBox, DragReadout.subject(kind, box: canvasBox)) }
        return (kind, canvasBox, DragReadout.subject(kind, box: parent))
    }

    /// The one layer in the hand when its changes key themselves: moved,
    /// pulled by a handle, turned, or turned in space, on a document where
    /// it is animating. Nil for anything else, so a layer with no keys, a
    /// sweep, a crop, a path point, a corner or a whole selection reads as it
    /// always has, and so does a copy dragged off with Option, which is a
    /// layer that does not exist yet.
    private var keyedLayerInHand: UUID? {
        guard pathAnchorDrag == nil, pathCornerDrag == nil, cornerRadiusDrag == nil,
              cropDrag == nil, regionDrag == nil else { return nil }
        let id: UUID? = {
            if let drag = transformDrag, case .rotate = drag.kind { return drag.layerID }
            if let drag = spaceHandleDrag { return drag.layerID }
            if let resizeDrag { return resizeDrag.layerID }
            if let moveDrag, !moveDrag.copying { return moveDrag.layerID }
            return nil
        }()
        guard let id, document?.isAnimating(layerID: id) == true else { return nil }
        return id
    }

    /// The size pill's words for the keyed layer in the hand: its size and
    /// any turn, in its parent's numbers, the box it is standing on right
    /// now. The mock's pill says the size whether the hand moves, pulls or
    /// turns the layer, so a move here says the size too, not where it goes.
    private func keyedSizeTag(of id: UUID, in lengths: LengthUnit) -> String? {
        let rotation = document?.layer(id: id)?.transform.rotation ?? 0
        let held: (box: CGRect, rotation: CGFloat)? = {
            if let drag = transformDrag, let frame = selectedLayerFrame { return (frame, drag.transform.rotation) }
            if let resizeDrag { return (resizeDrag.frame, rotation) }
            if let moveDrag { return (CGRect(origin: moveDrag.snapped.origin, size: moveDrag.size), rotation) }
            return nil
        }()
        guard let held, case .size(let size) = reading(.resize, canvasBox: held.box, of: id).reading
        else { return nil }
        return DragReadout.sizeTag(size, rotation: Double(held.rotation) * 180 / .pi, in: lengths)
    }

    /// The words the pill is carrying RIGHT NOW, for a scripted walk to read
    /// back, or nil when no drag is being described. It is the string that was
    /// actually put on the layer, so a walk claims what a person can see.
    var liveDragReadout: String? { dragReadoutShown }

    // MARK: Drawing it

    func setUpDragReadoutChrome() {
        dragReadoutLayer.strokeColor = nil
        dragReadoutLayer.lineWidth = 0
        // Solid and dark rather than tinted: it sits over whatever is being
        // dragged, which may be a photograph, a white screen or a dark one, and
        // the numbers have to read over all three.
        dragReadoutLayer.fillColor = CGColor(gray: 0, alpha: 0.82)
        dragReadoutLayer.isHidden = true
        // Above the selection chrome and the snap guides: a number hidden
        // behind the outline it is describing is not a number.
        dragReadoutLayer.zPosition = 101
        dragReadoutTextLayer.alignmentMode = .center
        dragReadoutTextLayer.foregroundColor = NSColor.white.cgColor
        dragReadoutLayer.addSublayer(dragReadoutTextLayer)
        layer?.addSublayer(dragReadoutLayer)
    }

    /// Puts the pill under the drag, or takes it away. Called from
    /// `refreshOverlays`, so it lands on the same frame as everything else the
    /// drag moves and cannot lag a frame behind the box it is labelling.
    func refreshDragReadout() {
        guard let viewport, let subject = dragReadoutSubject else {
            hideDragReadout()
            return
        }
        // The crop box and a region are boxes of the picture's own pixels, and
        // the canvas size is said in points on every picture.
        let lengths = cropDrag == nil && regionDrag == nil ? document?.lengthUnit ?? .point : .point
        var words = DragReadout.text(subject.reading, in: Experiments.shared.iconFramesEnabled ? lengths : .point)
        // The reworked selection's tag carries on as the readout through a
        // drag: the same accent pill in the same place, so the one label under
        // the layer never changes voice (`CanvasSelectionGrips`). A drag on
        // one of its 3D grips reads tip and swing together, or the depth as
        // back or forward.
        let reworked = Experiments.shared.transformModesEnabled
        dragReadoutLayer.fillColor = reworked ? NSColor.controlAccentColor.cgColor : CGColor(gray: 0, alpha: 0.82)
        if reworked, let drag = spaceHandleDrag, let grip = drag.grip {
            words = SelectionTag.dragging(grip, turn: drag.turn)
        }
        // On a layer with keys every change lands at the playhead, so the
        // pill is the size pill led by the diamond and the time, whatever the
        // hand is doing (`picture-keys.html`, "Showing that a change will key").
        // A 3D handle keeps its own reading, the one its mode's tag says.
        if let id = keyedLayerInHand {
            let shown = Experiments.shared.iconFramesEnabled ? lengths : .point
            if spaceHandleDrag != nil {
                words = DragReadout.keyed(words, atMS: documentTimeMS)
            } else if let tag = keyedSizeTag(of: id, in: shown) {
                words = DragReadout.keyed(tag, atMS: documentTimeMS)
            }
        }
        let font = Self.dragReadoutFont
        let inset = DragReadoutPill.inset
        let text = CGSize(width: (words as NSString)
                            .size(withAttributes: [.font: font]).width.rounded(.up),
                          height: (font.ascender - font.descender).rounded(.up))
        let plate = DragReadout.plate(for: viewRect(forDocRect: subject.box, in: viewport),
                                      size: CGSize(width: text.width + inset.width * 2,
                                                   height: text.height + inset.height * 2),
                                      in: bounds, gap: DragReadoutPill.gap)
        dragReadoutLayer.frame = bounds
        let radius = reworked ? GripLook.tagRadius : plate.height / 2
        dragReadoutLayer.path = CGPath(roundedRect: plate, cornerWidth: radius, cornerHeight: radius,
                                       transform: nil)
        dragReadoutTextLayer.string = words
        dragReadoutTextLayer.font = font
        dragReadoutTextLayer.fontSize = font.pointSize
        dragReadoutTextLayer.contentsScale = window?.backingScaleFactor ?? 2
        dragReadoutTextLayer.frame = CGRect(x: plate.minX + inset.width,
                                            y: plate.minY + inset.height,
                                            width: text.width, height: text.height)
        dragReadoutLayer.isHidden = false
        dragReadoutShown = words
    }

    /// Takes it away. The moment the button is up there is no drag to describe,
    /// and a pill left behind would be a number about something that stopped
    /// happening.
    func hideDragReadout() {
        guard dragReadoutShown != nil || !dragReadoutLayer.isHidden else { return }
        dragReadoutLayer.isHidden = true
        dragReadoutLayer.path = nil
        dragReadoutShown = nil
    }
}
