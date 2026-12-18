import AppKit
import PhotonzCore

// The reworked selection on the canvas (Next, `next-transform-modes`; the
// user's approved prototype `docs/design/mocks/pages/selection-transform.html`
// building on `lang-selection.html` section 03b).
//
// One set of grips in every mode: white square corners, a white pill just
// outside each edge, and a white knob with a clockwise arrow hanging on a
// dotted stem off the top edge. A chip beside the knob picks Size or 3D. In
// 3D the same edge pills tip and swing the layer and a grip below the card
// pushes it back or pulls it forward; corners still resize and the knob still
// turns. A tag under the frame says the size, or in 3D the tip, swing and
// depth, and while the pointer rests on a grip, what that grip does.
//
// Everything is drawn flat at the card's corners as the camera sees them, so
// it is one size on screen however the card is turned. Where each grip sits,
// which one a press takes and what a drag does are `SelectionGrips`,
// `SelectionTag` and `SelectionDrag` in PhotonzCore, tested there. This file
// draws, and hands each press to the drag that already does the work: the
// frame resize, the flat turn, and the 3D turn (`CanvasSpaceHandles`).

extension CanvasNSView {

    enum GripLook {
        static let iconInk = CGColor(srgbRed: 0.227, green: 0.227, blue: 0.235, alpha: 1)
        static let tagInset = CGSize(width: 7, height: 4)
        static let tagRadius: CGFloat = 6
        static let chipRadius: CGFloat = 7
        static let chipButtonRadius: CGFloat = 5
    }

    /// The mock's `.mtag`: three points above and below its figures, eight
    /// either side.
    enum IconPlaceTag {
        static let inset = CGSize(width: 8, height: 3)
    }

    var transformModesOffered: Bool { Experiments.shared.transformModesEnabled && tool == .select }

    /// The modes the chip offers on `layer`: Skew & distort only on a layer
    /// that can be reshaped, 3D only while turning in depth is on at all.
    func offeredTransformModes(for layer: Layer?) -> [TransformMode] {
        TransformMode.offered.filter { mode in
            switch mode {
            case .size: true
            case .reshape: layer?.canBeReshaped ?? false
            case .space: Experiments.shared.turnInDepthEnabled
            }
        }
    }

    /// The modes the chip offers on the picked layer.
    var offeredTransformModes: [TransformMode] {
        offeredTransformModes(for: selectedLayerID.flatMap { document?.canvasLayer(id: $0) })
    }

    func setUpSelectionGripChrome() {
        selectionGripsLayer.zPosition = 100
        selectionGripsLayer.isHidden = true
        layer?.addSublayer(selectionGripsLayer)
        // In Size and 3D a faint dotted line still shows the reshaped picture
        // inside the flat box its grips sit on.
        reshapeGhostLayer.fillColor = nil
        reshapeGhostLayer.lineWidth = 1
        reshapeGhostLayer.lineDashPattern = [3, 3]
        reshapeGhostLayer.opacity = 0.5
        selectionGripsLayer.addSublayer(reshapeGhostLayer)
        // The dashed lines to the vanishing point, under every grip.
        vanishingLinesLayer.fillColor = nil
        vanishingLinesLayer.lineWidth = 1
        vanishingLinesLayer.lineDashPattern = [3, 4]
        vanishingLinesLayer.opacity = 0.55
        selectionGripsLayer.addSublayer(vanishingLinesLayer)
        for shape in [gripStemsLayer, gripsShapeLayer, gripGlyphsLayer, litGripLayer, litGripGlyphLayer,
                      chipPlateLayer, chipPickedLayer, chipIconsLayer, chipPickedIconLayer,
                      chipHeldIconLayer, chipDividerLayer, chipDotsLayer, chipPickedDotLayer,
                      perspectivePlateLayer, perspectiveIconLayer, gripTagLayer, iconPlaceTagLayer] {
            shape.lineWidth = SelectionGrips.lineWidth
            shape.lineCap = .round
            shape.lineJoin = .round
            selectionGripsLayer.addSublayer(shape)
        }
        gripStemsLayer.fillColor = nil
        gripStemsLayer.lineDashPattern = [2, 3]
        gripStemsLayer.lineCap = .butt
        gripsShapeLayer.fillColor = CGColor(gray: 1, alpha: 1)
        gripGlyphsLayer.fillColor = nil
        litGripGlyphLayer.fillColor = nil
        litGripGlyphLayer.strokeColor = CGColor(gray: 1, alpha: 1)
        chipPlateLayer.fillColor = CGColor(gray: 1, alpha: 1)
        chipPlateLayer.strokeColor = CGColor(gray: 0, alpha: 0.2)
        chipPlateLayer.lineWidth = 0.5
        chipPlateLayer.shadowColor = CGColor(gray: 0, alpha: 1)
        chipPlateLayer.shadowOpacity = 0.18
        chipPlateLayer.shadowRadius = 3
        chipPlateLayer.shadowOffset = CGSize(width: 0, height: 2)
        chipPickedLayer.strokeColor = nil
        chipIconsLayer.fillColor = nil
        chipIconsLayer.strokeColor = GripLook.iconInk
        chipIconsLayer.lineWidth = 1.3
        chipPickedIconLayer.fillColor = nil
        chipPickedIconLayer.strokeColor = CGColor(gray: 1, alpha: 1)
        chipPickedIconLayer.lineWidth = 1.3
        chipHeldIconLayer.fillColor = nil
        chipHeldIconLayer.lineWidth = 1.3
        chipDividerLayer.strokeColor = CGColor(gray: 0, alpha: 0.18)
        chipDividerLayer.lineWidth = 1
        // A changed mode's dot: 5 points across with a 1.5 point ring, the
        // prototype's `.chg::after`. The ring is the stroke, half of it over
        // the fill, so the fill shows 5 points and the ring 1.5 outside it.
        chipDotsLayer.strokeColor = CGColor(gray: 1, alpha: 1)
        chipDotsLayer.lineWidth = 1.5
        chipPickedDotLayer.fillColor = CGColor(gray: 1, alpha: 1)
        chipPickedDotLayer.lineWidth = 1.5
        // The perspective pill: the chip's white plate, a camera's cone in the
        // accent and its value in the chip's ink.
        perspectivePlateLayer.fillColor = CGColor(gray: 1, alpha: 1)
        perspectivePlateLayer.strokeColor = CGColor(gray: 0, alpha: 0.2)
        perspectivePlateLayer.lineWidth = 0.5
        perspectivePlateLayer.shadowColor = CGColor(gray: 0, alpha: 1)
        perspectivePlateLayer.shadowOpacity = 0.18
        perspectivePlateLayer.shadowRadius = 3
        perspectivePlateLayer.shadowOffset = CGSize(width: 0, height: 2)
        perspectiveIconLayer.lineWidth = 1.4
        perspectiveTextLayer.alignmentMode = .left
        perspectiveTextLayer.foregroundColor = GripLook.iconInk
        perspectivePlateLayer.addSublayer(perspectiveTextLayer)
        gripTagLayer.strokeColor = nil
        gripTagTextLayer.alignmentMode = .center
        gripTagTextLayer.foregroundColor = CGColor(gray: 1, alpha: 1)
        gripTagLayer.addSublayer(gripTagTextLayer)
        iconPlaceTagLayer.strokeColor = nil
        iconPlaceTagTextLayer.alignmentMode = .center
        iconPlaceTagTextLayer.foregroundColor = CGColor(gray: 1, alpha: 1)
        iconPlaceTagLayer.addSublayer(iconPlaceTagTextLayer)
        // Nothing here eases: a tag that cross-fades its words reads a beat
        // behind the pointer.
        let still: [String: any CAAction] = ["contents": NSNull(), "string": NSNull(), "bounds": NSNull(),
                                             "position": NSNull(), "frame": NSNull(), "path": NSNull(),
                                             "hidden": NSNull()]
        gripTagTextLayer.actions = still
        iconPlaceTagTextLayer.actions = still
        iconPlaceTagLayer.actions = still
        perspectiveTextLayer.actions = still
        for shape in [gripStemsLayer, gripsShapeLayer, gripGlyphsLayer, litGripLayer, litGripGlyphLayer,
                      chipPlateLayer, chipPickedLayer, chipIconsLayer, chipPickedIconLayer, gripTagLayer,
                      chipHeldIconLayer, chipDividerLayer, chipDotsLayer, chipPickedDotLayer, reshapeGhostLayer, vanishingLinesLayer, perspectivePlateLayer, perspectiveIconLayer] {
            shape.actions = still
        }
    }

    func hideSelectionGrips() {
        guard !selectionGripsLayer.isHidden || drawnSelectionGrips != nil else { return }
        selectionGripsLayer.isHidden = true
        drawnSelectionGrips = nil
        markHandles([], on: selectionGripsLayer)
        gripTagShown = nil
        iconPlaceTagShown = nil
        // With nothing picked there is no pill for the popover to hang from.
        if perspectivePopoverAnchor != nil { askPerspectivePopover(nil) }
    }

    /// Opens, moves or closes the perspective popover, after the view update
    /// that asked: the editor's state is never written in the middle of one.
    func askPerspectivePopover(_ anchor: CGRect?) {
        let ask = onPerspectivePopover
        DispatchQueue.main.async { ask(anchor) }
    }

    // MARK: Drawing

    /// Draws the grips round the layer's `box` (canvas points, before any
    /// turn), carried onto the view by `toView`. In Skew & distort they sit on
    /// the reshaped picture's own corners; in Size and 3D on the flat box round
    /// it, with a faint dotted line of the reshape inside.
    func drawSelectionGrips(for layer: Layer, box: CGRect, toView: (CGPoint) -> CGPoint,
                            resizes: Bool, rotates: Bool) {
        // A newly picked layer starts in Size, as the prototype does.
        if transformModeLayerID != layer.id {
            transformModeLayerID = layer.id
            transformMode = .size
            reshapeKeystone = false
        }
        let modes = offeredTransformModes(for: layer)
        if !modes.contains(transformMode) { transformMode = .size }
        let plain = LayerReshape().corners(of: box).map(toView)
        drawnGripPlane = (layer.id, box, plain)
        let live = reshapeDrag.flatMap { $0.layerID == layer.id ? $0.reshape : nil } ?? layer.shownReshape
        var quad = plain
        var ghost: [CGPoint]?
        if let live, !live.isNone {
            let reshaped = live.corners(of: box).map(toView)
            if transformMode == .reshape {
                quad = reshaped
            } else {
                quad = LayerReshape().corners(of: live.outerBox(of: box)).map(toView)
                ghost = reshaped
            }
            // The blue line round the picked layer follows what the grips sit
            // on, not the box the picture was reshaped from.
            if !layerOutlineLayer.isHidden { layerOutlineLayer.path = Self.polygon(quad) }
        }
        let grips = SelectionGrips(quad: quad, mode: transformMode, rotates: rotates, resizes: resizes,
                                   modes: modes, actions: offeredPlacements(for: layer))
        drawnSelectionGrips = (layer.id, grips)
        let accent = NSColor.controlAccentColor.cgColor
        reshapeGhostLayer.strokeColor = accent
        reshapeGhostLayer.path = ghost.map(Self.polygon)
        gripsShapeLayer.strokeColor = accent
        gripStemsLayer.strokeColor = accent
        gripGlyphsLayer.strokeColor = accent
        litGripLayer.fillColor = accent
        litGripLayer.strokeColor = accent
        chipPickedLayer.fillColor = accent
        chipDotsLayer.fillColor = accent
        chipPickedDotLayer.strokeColor = accent
        gripTagLayer.fillColor = accent

        let stems = CGMutablePath()
        for stem in [grips.stem, grips.depthStem].compactMap({ $0 }) {
            stems.move(to: stem.from)
            stems.addLine(to: stem.to)
        }
        gripStemsLayer.path = stems

        let shapes = CGMutablePath(), glyphs = CGMutablePath()
        var marks: [HandleMark] = []
        for corner in grips.corners {
            shapes.addPath(Self.gripPath(.corner(corner.handle), in: grips))
            marks.append(HandleMark(center: corner.center, shape: .square(SelectionGrips.cornerSide),
                                    role: grips.mode == .reshape ? .grab : .resize(corner.handle)))
        }
        for edge in grips.edges {
            shapes.addPath(Self.gripPath(.edge(edge.handle), in: grips))
            marks.append(HandleMark(center: edge.center, shape: .square(SelectionGrips.pillLength),
                                    role: grips.mode == .size ? .resize(edge.handle) : .grab))
        }
        if let knob = grips.knob {
            shapes.addPath(Self.gripPath(.knob, in: grips))
            glyphs.addPath(Self.knobArrow(at: knob))
            marks.append(HandleMark(center: knob, shape: .circle(SelectionGrips.knobRadius * 2), role: .rotate))
        }
        if let depth = grips.depth {
            shapes.addPath(Self.gripPath(.depth, in: grips))
            glyphs.addPath(Self.depthArrows(at: depth, up: grips.up))
            marks.append(HandleMark(center: depth, shape: .square(SelectionGrips.depthSize.height), role: .grab))
        }
        gripsShapeLayer.path = shapes
        gripGlyphsLayer.path = glyphs
        markHandles(marks, on: selectionGripsLayer)

        // The chip: a white plate, the picked mode in the accent.
        if let plate = grips.chipPlate {
            chipPlateLayer.path = CGPath(roundedRect: plate, cornerWidth: GripLook.chipRadius,
                                         cornerHeight: GripLook.chipRadius, transform: nil)
            chipPlateLayer.shadowPath = chipPlateLayer.path
            let icons = CGMutablePath(), picked = CGMutablePath()
            var pickedFrame: CGRect?
            for button in grips.chip {
                let icon = Self.chipIcon(button.mode, in: button.frame)
                if button.mode == grips.mode {
                    picked.addPath(icon)
                    pickedFrame = button.frame
                } else {
                    icons.addPath(icon)
                }
            }
            chipIconsLayer.path = icons
            chipPickedIconLayer.path = picked
            chipPickedLayer.path = pickedFrame.map {
                CGPath(roundedRect: $0, cornerWidth: GripLook.chipButtonRadius,
                       cornerHeight: GripLook.chipButtonRadius, transform: nil)
            }
            // A dot on each mode that has something to reset.
            let changed = grips.chip.map(\.mode).filter {
                document?.hasTransformChange(TransformReset($0), layerID: layer.id) ?? false
            }
            let dots = CGMutablePath(), pickedDot = CGMutablePath()
            for button in grips.chip where changed.contains(button.mode) {
                let dot = Self.chipDot(in: button.frame)
                if button.mode == grips.mode { pickedDot.addPath(dot) } else { dots.addPath(dot) }
            }
            // A 3D model's placing buttons, past a hairline. Sit on Floor
            // reads in the accent while a lit floor is holding it.
            let held = CGMutablePath(), rule = CGMutablePath()
            for button in grips.actions {
                let icon = Self.placementIcon(button.action, in: button.frame)
                if button.action == .sitOnFloor, document?.sitsOnLitFloor(layer.id) == true {
                    held.addPath(icon)
                } else {
                    icons.addPath(icon)
                }
            }
            if let line = grips.chipDivider {
                rule.move(to: line.from)
                rule.addLine(to: line.to)
            }
            chipIconsLayer.path = icons
            chipHeldIconLayer.path = held
            chipHeldIconLayer.strokeColor = accent
            chipDividerLayer.path = rule
            chipDotsLayer.path = dots
            chipPickedDotLayer.path = pickedDot
            chipDots = changed
            for shape in [chipPlateLayer, chipPickedLayer, chipIconsLayer, chipPickedIconLayer, chipHeldIconLayer,
                          chipDividerLayer, chipDotsLayer, chipPickedDotLayer] { shape.isHidden = false }
        } else {
            for shape in [chipPlateLayer, chipPickedLayer, chipIconsLayer, chipPickedIconLayer, chipHeldIconLayer,
                          chipDividerLayer, chipDotsLayer, chipPickedDotLayer] {
                shape.isHidden = true
                shape.path = nil
            }
            chipDots = []
        }
        drawPerspectivePill(grips)
        drawVanishingLines(grips)
        selectionGripsLayer.isHidden = false
        styleLitGrip()
        // Before the tag under the frame, which stands down at rest when this
        // one is saying the size.
        refreshIconPlaceTag(for: layer, box: box)
        refreshGripTag(for: layer)
    }

    /// The camera's perspective at the playhead, following a scrub or a
    /// slider in flight.
    var shownPerspective: Double {
        if let live = livePerspective { return live }
        return document?.cameraValue(.cameraPerspective, atDocumentTimeMS: documentTimeMS)
            ?? SceneCamera.defaultPerspective
    }

    /// The perspective in the hand, by a scrub here or the slider in a popover.
    var livePerspective: Double? {
        if let scrub = perspectiveScrub, scrub.moved { return scrub.value }
        return perspectivePreviewFromPopover
    }

    /// What the editor says about the perspective: the slider's value in
    /// flight, and whether (and where) the popover is open.
    func applyPerspective(preview: Double?, popover: CGRect?) {
        let moved = preview != perspectivePreviewFromPopover
        perspectivePreviewFromPopover = preview
        perspectivePopoverAnchor = popover
        if moved { refreshOverlays() }
    }

    /// The pill beside the chip in 3D: a cone and the camera's value.
    private func drawPerspectivePill(_ grips: SelectionGrips) {
        guard let pill = grips.perspective else {
            perspectivePlateLayer.isHidden = true
            perspectiveIconLayer.isHidden = true
            perspectivePlateLayer.path = nil
            perspectiveIconLayer.path = nil
            if perspectivePopoverAnchor != nil { askPerspectivePopover(nil) }
            return
        }
        let accent = NSColor.controlAccentColor.cgColor
        let radius = pill.height / 2
        perspectivePlateLayer.path = CGPath(roundedRect: pill, cornerWidth: radius, cornerHeight: radius, transform: nil)
        perspectivePlateLayer.shadowPath = perspectivePlateLayer.path
        // The prototype's cone, at 15 points: the eye, and the view opening
        // out from it.
        let icon = CGMutablePath()
        let o = CGPoint(x: pill.minX + 7, y: pill.midY - 7.5)
        let s: CGFloat = 15 / 16
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: o.x + x * s, y: o.y + y * s) }
        icon.addEllipse(in: CGRect(x: p(2.6, 8).x - 1.6 * s, y: p(2.6, 8).y - 1.6 * s, width: 3.2 * s, height: 3.2 * s))
        icon.move(to: p(4, 8)); icon.addLine(to: p(14, 2.5)); icon.addLine(to: p(14, 13.5)); icon.closeSubpath()
        perspectiveIconLayer.path = icon
        perspectiveIconLayer.strokeColor = accent
        perspectiveIconLayer.fillColor = nil
        let font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        let words = PerspectiveControl.label(shownPerspective)
        let height = (font.ascender - font.descender).rounded(.up)
        perspectiveTextLayer.string = words
        perspectiveTextLayer.font = font
        perspectiveTextLayer.fontSize = font.pointSize
        perspectiveTextLayer.contentsScale = window?.backingScaleFactor ?? 2
        perspectiveTextLayer.frame = CGRect(x: pill.minX + 7 + 15 + 5, y: pill.midY - height / 2,
                                            width: pill.maxX - (pill.minX + 27) - 4, height: height)
        perspectivePlateLayer.isHidden = false
        perspectiveIconLayer.isHidden = false
        // The popover follows its pill: changing the perspective moves the
        // card the camera sees, and the chip row with it.
        if let anchor = perspectivePopoverAnchor, anchor != pill { askPerspectivePopover(pill) }
    }

    /// While the perspective is scrubbed: a dashed line from each corner of
    /// the card toward where its receding edges meet.
    private func drawVanishingLines(_ grips: SelectionGrips) {
        guard let scrub = perspectiveScrub, scrub.moved, scrub.value > 0, let viewport, let document else {
            vanishingLinesLayer.path = nil
            return
        }
        let middle = viewport.viewPoint(fromDocument: CGPoint(x: document.canvasSize.width / 2,
                                                             y: document.canvasSize.height / 2))
        let vp = Space3D.vanishingPoint(ofQuad: grips.quad, fallback: middle)
        // No further than the window's own size past the card, so a nearly
        // square-on card does not draw toward a point a mile off.
        let reach = max(bounds.width, bounds.height) * 1.5
        let lines = CGMutablePath()
        for corner in grips.quad {
            let dx = vp.x - corner.x, dy = vp.y - corner.y, length = hypot(dx, dy)
            guard length > 1 else { continue }
            let k = min(1, reach / length)
            lines.move(to: corner)
            lines.addLine(to: CGPoint(x: corner.x + dx * k, y: corner.y + dy * k))
        }
        vanishingLinesLayer.strokeColor = NSColor.controlAccentColor.cgColor
        vanishingLinesLayer.path = lines
    }

    /// Lights the grip under the resting pointer, or the one in the hand: the
    /// accent fill, the same size (the user, 2026-11-01: hover never grows a
    /// grip), with the knob's arrow and the depth arrows turned white.
    func styleLitGrip() {
        guard let shown = drawnSelectionGrips else { return }
        let grip = heldGrip ?? hoveredGrip
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        switch grip {
        case nil, .chip?, .action?, .perspective?:
            litGripLayer.path = nil
            litGripGlyphLayer.path = nil
        case let grip?:
            litGripLayer.path = Self.gripPath(grip, in: shown.grips)
            switch grip {
            case .knob: litGripGlyphLayer.path = shown.grips.knob.map(Self.knobArrow(at:))
            case .depth: litGripGlyphLayer.path = shown.grips.depth.map { Self.depthArrows(at: $0, up: shown.grips.up) }
            default: litGripGlyphLayer.path = nil
            }
        }
        CATransaction.commit()
    }

    /// The tag under the frame: what the pointer rests on does, or the size
    /// (in 3D the tip, swing and depth). A drag hides it: the pill under the
    /// drag says the value in hand, in the same place and the same colour.
    func refreshGripTag(for layer: Layer) {
        guard let shown = drawnSelectionGrips, shown.layerID == layer.id, dragReadoutSubject == nil,
              resizeDrag == nil, transformDrag == nil, spaceHandleDrag == nil, moveDrag == nil else {
            hideGripTag()
            return
        }
        let words: String = {
            // A skew or a distort in the hand: the tag says what it is doing,
            // in the same place, the way the prototype's does.
            if let drag = reshapeDrag, drag.layerID == layer.id { return drag.words }
            if let scrub = perspectiveScrub, scrub.moved { return SelectionTag.perspective(scrub.value) }
            if let grip = hoveredGrip { return SelectionTag.does(grip, mode: shown.grips.mode, solid: placesBySight(layer)) }
            if let said = gripTagSaid, said.until > Date() { return said.words }
            // The tag above is already saying the size, in the icon's units.
            if iconPlaceTagShown != nil { return "" }
            let size = selectedLayerFrame.flatMap { frame in
                document?.parentSpaceFrame(layer.withSlack(frame), of: layer.id)?.size
            } ?? layer.frame.size
            return SelectionTag.resting(mode: shown.grips.mode, size: size,
                                        rotation: Double(layer.transform.rotation) * 180 / .pi,
                                        turn: document.map { $0.shownSpaceTurn(layerID: layer.id,
                                                                               atDocumentTimeMS: documentTimeMS) },
                                        name: layer.name)
        }()
        guard !words.isEmpty else {
            hideGripTag()
            return
        }
        let font = Self.dragReadoutFont
        let inset = GripLook.tagInset
        let text = CGSize(width: (words as NSString).size(withAttributes: [.font: font]).width.rounded(.up),
                          height: (font.ascender - font.descender).rounded(.up))
        let plate = shown.grips.tagFrame(size: CGSize(width: text.width + inset.width * 2,
                                                      height: text.height + inset.height * 2), in: bounds)
        gripTagLayer.path = CGPath(roundedRect: plate, cornerWidth: GripLook.tagRadius,
                                   cornerHeight: GripLook.tagRadius, transform: nil)
        gripTagTextLayer.string = words
        gripTagTextLayer.font = font
        gripTagTextLayer.fontSize = font.pointSize
        gripTagTextLayer.contentsScale = window?.backingScaleFactor ?? 2
        gripTagTextLayer.frame = CGRect(x: plate.minX + inset.width, y: plate.minY + inset.height,
                                        width: text.width, height: text.height)
        gripTagLayer.isHidden = false
        gripTagShown = words
    }

    /// The tag above a shape picked in an icon: where it sits and how big it
    /// is, in units, as the icon mock's `#igTag` says it. It rides with the
    /// grips, so it follows a drag on the same frame and reads the box in the
    /// hand. In Size only: Skew and 3D have their own reading under the frame.
    /// With nowhere clear of the shape it says nothing, and the panel does.
    func refreshIconPlaceTag(for layer: Layer, box: CGRect) {
        guard let shown = drawnSelectionGrips, shown.layerID == layer.id, shown.grips.mode == .size,
              let place = document?.iconPlaceWords(of: layer.id, box: box) else {
            hideIconPlaceTag()
            return
        }
        let words = SelectionTag.iconPlace(place, rotation: Double(layer.transform.rotation) * 180 / .pi)
        let font = Self.iconSnapReadoutFont
        let inset = IconPlaceTag.inset
        let text = CGSize(width: (words as NSString).size(withAttributes: [.font: font]).width.rounded(.up),
                          height: (font.ascender - font.descender).rounded(.up))
        guard let plate = shown.grips.placeTagFrame(size: CGSize(width: text.width + inset.width * 2,
                                                                 height: text.height + inset.height * 2),
                                                    in: bounds) else {
            hideIconPlaceTag()
            return
        }
        iconPlaceTagLayer.fillColor = NSColor.controlAccentColor.cgColor
        iconPlaceTagLayer.path = CGPath(roundedRect: plate, cornerWidth: GripLook.tagRadius,
                                        cornerHeight: GripLook.tagRadius, transform: nil)
        iconPlaceTagTextLayer.string = words
        iconPlaceTagTextLayer.font = font
        iconPlaceTagTextLayer.fontSize = font.pointSize
        iconPlaceTagTextLayer.contentsScale = window?.backingScaleFactor ?? 2
        iconPlaceTagTextLayer.frame = CGRect(x: plate.minX + inset.width, y: plate.minY + inset.height,
                                             width: text.width, height: text.height)
        iconPlaceTagLayer.isHidden = false
        iconPlaceTagShown = (words, plate)
    }

    func hideIconPlaceTag() {
        iconPlaceTagLayer.isHidden = true
        iconPlaceTagLayer.path = nil
        iconPlaceTagShown = nil
    }

    func hideGripTag() {
        gripTagLayer.isHidden = true
        gripTagLayer.path = nil
        gripTagShown = nil
    }

    // MARK: The shapes

    static func gripPath(_ grip: SelectionGrip, in grips: SelectionGrips) -> CGPath {
        switch grip {
        case .corner(let handle):
            guard let c = grips.corners.first(where: { $0.handle == handle })?.center else { return CGMutablePath() }
            let half = SelectionGrips.cornerSide / 2
            return CGPath(roundedRect: CGRect(x: c.x - half, y: c.y - half, width: half * 2, height: half * 2),
                          cornerWidth: SelectionGrips.cornerRadius, cornerHeight: SelectionGrips.cornerRadius,
                          transform: nil)
        case .edge(let handle):
            guard let e = grips.edges.first(where: { $0.handle == handle }) else { return CGMutablePath() }
            return pill(at: e.center, length: SelectionGrips.pillLength, thickness: SelectionGrips.pillThickness,
                        angle: e.angle)
        case .knob:
            guard let k = grips.knob else { return CGMutablePath() }
            let r = SelectionGrips.knobRadius
            return CGPath(ellipseIn: CGRect(x: k.x - r, y: k.y - r, width: r * 2, height: r * 2), transform: nil)
        case .depth:
            guard let d = grips.depth else { return CGMutablePath() }
            // Upright along the card's own up, its long side across the depth.
            return pill(at: d, length: SelectionGrips.depthSize.height, thickness: SelectionGrips.depthSize.width,
                        angle: atan2(grips.up.y, grips.up.x))
        case .chip(let mode):
            guard let b = grips.chip.first(where: { $0.mode == mode })?.frame else { return CGMutablePath() }
            return CGPath(roundedRect: b, cornerWidth: GripLook.chipButtonRadius,
                          cornerHeight: GripLook.chipButtonRadius, transform: nil)
        case .action(let action):
            guard let b = grips.actions.first(where: { $0.action == action })?.frame else { return CGMutablePath() }
            return CGPath(roundedRect: b, cornerWidth: GripLook.chipButtonRadius,
                          cornerHeight: GripLook.chipButtonRadius, transform: nil)
        case .perspective:
            guard let pill = grips.perspective else { return CGMutablePath() }
            return CGPath(roundedRect: pill, cornerWidth: pill.height / 2, cornerHeight: pill.height / 2, transform: nil)
        }
    }

    /// A rounded bar `length` along `angle` and `thickness` across.
    static func pill(at c: CGPoint, length: CGFloat, thickness: CGFloat, angle: CGFloat) -> CGPath {
        let rect = CGRect(x: -length / 2, y: -thickness / 2, width: length, height: thickness)
        var t = CGAffineTransform(translationX: c.x, y: c.y).rotated(by: angle)
        return CGPath(roundedRect: rect, cornerWidth: thickness / 2, cornerHeight: thickness / 2, transform: &t)
    }

    /// The knob's clockwise arrow (SF Symbols' arrow.clockwise, at the
    /// prototype's size): most of a circle and its head at the top.
    static func knobArrow(at k: CGPoint) -> CGPath {
        let path = CGMutablePath()
        let start = atan2(-1.2, 4.2), end = atan2(-4.3, 1.6)
        path.addArc(center: k, radius: 4.6, startAngle: start, endAngle: end, clockwise: false)
        path.move(to: CGPoint(x: k.x + 0.6, y: k.y - 6.6))
        path.addLine(to: CGPoint(x: k.x + 3.4, y: k.y - 4.4))
        path.addLine(to: CGPoint(x: k.x + 0.4, y: k.y - 2.2))
        return path
    }

    /// The depth grip's two chevrons, one each way along the card's up.
    static func depthArrows(at d: CGPoint, up: CGPoint) -> CGPath {
        let path = CGMutablePath()
        let across = CGPoint(x: -up.y, y: up.x)
        func p(_ a: CGFloat, _ u: CGFloat) -> CGPoint {
            CGPoint(x: d.x + across.x * a + up.x * u, y: d.y + across.y * a + up.y * u)
        }
        path.move(to: p(-4, 3)); path.addLine(to: p(0, 7)); path.addLine(to: p(4, 3))
        path.move(to: p(-4, -3)); path.addLine(to: p(0, -7)); path.addLine(to: p(4, -3))
        return path
    }

    /// A changed mode's dot: in the button's top right corner, 1 point in,
    /// as the prototype's `.chg::after` sits (`right:1px; top:1px`, 5 across).
    /// The circle runs through the middle of the ring's stroke.
    static func chipDot(in frame: CGRect) -> CGPath {
        let centre = CGPoint(x: frame.maxX - 1 - 2.5, y: frame.minY + 1 + 2.5)
        let r: CGFloat = 2.5 + 0.75
        return CGPath(ellipseIn: CGRect(x: centre.x - r, y: centre.y - r, width: r * 2, height: r * 2),
                      transform: nil)
    }

    /// The chip's icons, the prototype's 16 point drawings at 14 points.
    static func chipIcon(_ mode: TransformMode, in frame: CGRect) -> CGPath {
        let path = CGMutablePath()
        let s: CGFloat = 14 / 16
        let o = CGPoint(x: frame.midX - 7, y: frame.midY - 7)
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: o.x + x * s, y: o.y + y * s) }
        switch mode {
        case .size:
            path.addRoundedRect(in: CGRect(origin: p(3, 3), size: CGSize(width: 10 * s, height: 10 * s)),
                                cornerWidth: s, cornerHeight: s)
            path.move(to: p(1.5, 3.5)); path.addLine(to: p(1.5, 1.5)); path.addLine(to: p(3.5, 1.5))
            path.move(to: p(14.5, 12.5)); path.addLine(to: p(14.5, 14.5)); path.addLine(to: p(12.5, 14.5))
        case .space:
            path.move(to: p(8, 1.8)); path.addLine(to: p(13.6, 5)); path.addLine(to: p(13.6, 11.2))
            path.addLine(to: p(8, 14.4)); path.addLine(to: p(2.4, 11.2)); path.addLine(to: p(2.4, 5))
            path.closeSubpath()
            path.move(to: p(2.4, 5)); path.addLine(to: p(8, 8.2)); path.addLine(to: p(13.6, 5))
            path.move(to: p(8, 8.2)); path.addLine(to: p(8, 14.4))
        case .reshape:
            path.move(to: p(2.5, 4)); path.addLine(to: p(13, 2.5)); path.addLine(to: p(14, 13.5))
            path.addLine(to: p(3.5, 12)); path.closeSubpath()
        }
        return path
    }

    // MARK: What a press takes

    /// The grip a press at `viewPoint` takes, or nil.
    func selectionGripHit(atView viewPoint: CGPoint) -> SelectionGrip? {
        guard transformModesOffered, let shown = drawnSelectionGrips, shown.layerID == selectedLayerID,
              !selectionGripsLayer.isHidden,
              let layer = document?.canvasLayer(id: shown.layerID), !layer.isLocked else { return nil }
        // A rounding dot inside a corner keeps its own press, so the corner's
        // generous reach never takes it away.
        if Experiments.shared.cornerHandlesEnabled, let viewport, let frame = selectedLayerFrame,
           layer.offersCornerRadiusHandles, !cornerRadiusHandlesLayer.isHidden,
           CornerRadiusHandles.hit(at: handleSpacePoint(viewport.documentPoint(fromView: viewPoint), layer: layer),
                                   frame: frame, radii: layer.roundedCornerRadii, zoom: viewport.zoom) != nil {
            return nil
        }
        return shown.grips.hit(viewPoint)
    }

    /// What the pointer reads over a grip, for the cue: nil off every grip.
    func selectionGripCue(atView viewPoint: CGPoint, layer: Layer) -> (cue: CanvasPointerCue, transform: LayerTransform)? {
        guard let grip = selectionGripHit(atView: viewPoint), let shown = drawnSelectionGrips else { return nil }
        switch grip {
        case .corner where shown.grips.mode == .reshape: return (.grab, .identity)
        case .corner(let handle): return (.resize(handle), apparentTransform(of: layer))
        case .edge(let handle):
            return shown.grips.mode == .space ? (.grab, .identity) : (.resize(handle), apparentTransform(of: layer))
        case .knob: return (.rotate, apparentTransform(of: layer))
        case .depth: return (.grab, .identity)
        case .chip, .action: return nil
        // Sideways scrubs it; a click opens its popover.
        case .perspective: return (.resize(.right), .identity)
        }
    }

    /// Notes the grip under the resting pointer, and lights it.
    func noteGripHover(at viewPoint: CGPoint?) {
        let dragging = resizeDrag != nil || transformDrag != nil || spaceHandleDrag != nil || moveDrag != nil
            || reshapeDrag != nil
        let grip = dragging ? nil : viewPoint.flatMap { selectionGripHit(atView: $0) }
        guard grip != hoveredGrip else { return }
        hoveredGrip = grip
        styleLitGrip()
        if let id = drawnSelectionGrips?.layerID, let layer = document?.canvasLayer(id: id) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            refreshGripTag(for: layer)
            CATransaction.commit()
        }
    }

    /// The mark a walk sees lit: the grip under the pointer, as a handle mark.
    var litGripMark: HandleMark? {
        guard let grip = heldGrip ?? hoveredGrip, let shown = drawnSelectionGrips else { return nil }
        let marks = handleMarks[ObjectIdentifier(selectionGripsLayer)]?.marks ?? []
        let centre: CGPoint? = {
            switch grip {
            case .corner(let h): shown.grips.corners.first { $0.handle == h }?.center
            case .edge(let h): shown.grips.edges.first { $0.handle == h }?.center
            case .knob: shown.grips.knob
            case .depth: shown.grips.depth
            case .chip, .action, .perspective: nil
            }
        }()
        guard let centre else { return nil }
        return marks.first { $0.center == centre }
    }

    /// A press on one of the grips: takes hold (or switches the mode) and
    /// returns true.
    func selectionGripMouseDown(atView viewPoint: CGPoint, event: NSEvent) -> Bool {
        guard let grip = selectionGripHit(atView: viewPoint), let viewport,
              let id = selectedLayerID, let layer = document?.canvasLayer(id: id),
              let shown = drawnSelectionGrips else { return false }
        let q = viewport.documentPoint(fromView: viewPoint)
        switch grip {
        case .chip(let mode):
            setTransformMode(mode)
            return true
        case .action(let action):
            onPlaceSolid(action, id)
            refreshOverlays()
            return true
        case .perspective:
            beginPerspectiveScrub(at: viewPoint, fromEdge: false)
            return true
        case .edge where shown.grips.mode == .space && event.modifierFlags.contains(.option):
            // Option on an edge pill: the camera's perspective, not the tip.
            beginPerspectiveScrub(at: viewPoint, fromEdge: true)
            return true
        case .knob:
            // A double press turns it back upright, one undo step.
            if event.clickCount >= 2 {
                if layer.transform.rotation != 0 {
                    var upright = layer.transform
                    upright.rotation = 0
                    onTransformCommit(id, upright)
                }
                refreshOverlays()
                return true
            }
            let center = layer.turnPivot
            transformDrag = TransformDragSession(
                layerID: id, kind: .rotate(grabAngle: TransformDrag.pointerAngle(q, around: center)),
                startTransform: layer.transform, center: center,
                frameSize: layer.frame.size, transform: layer.transform)
            heldGrip = .knob
            applyGrabCursor(CanvasCursor.cursor(for: .rotate, transform: apparentTransform(of: layer)))
            onDragBegin(id)
            announceTransform(.rotate)
            refreshOverlays()
            return true
        case .edge(let handle) where shown.grips.mode == .space:
            beginGripTurn(.swing, grip: .edge(handle), layer: layer, at: viewPoint)
            return true
        case .depth:
            beginGripTurn(.depth, grip: .depth, layer: layer, at: viewPoint)
            return true
        case .corner where shown.grips.mode == .reshape, .edge where shown.grips.mode == .reshape:
            return beginReshape(grip, layer: layer, at: viewPoint)
        case .corner(let handle), .edge(let handle):
            guard let frame = selectedLayerFrame else { return false }
            let untransformed = layer.transform.isIdentity
            resizeDrag = ResizeDrag(
                layerID: id, handle: handle, startFrame: frame, frame: frame,
                peers: Experiments.shared.alignLayersEnabled && untransformed
                    ? (document?.snapPeers(excluding: id) ?? []) : [],
                columns: untransformed && !isOnASlant(id) ? columnBands(excluding: [id]) : [],
                snapped: Snapping.FrameResult(frame: frame))
            // The edge itself, as seen, under the pill: the drag carries the
            // few points between them so the edge never jumps to the pointer.
            // A corner pressed off its middle does the same.
            let q4 = shown.grips.quad
            let ends: (Int, Int) = switch handle {
            case .topLeft: (0, 0)
            case .top: (0, 1)
            case .topRight: (1, 1)
            case .right: (1, 2)
            case .bottomRight: (2, 2)
            case .bottom: (2, 3)
            case .bottomLeft: (3, 3)
            case .left: (3, 0)
            }
            let taken = CGPoint(x: (q4[ends.0].x + q4[ends.1].x) / 2, y: (q4[ends.0].y + q4[ends.1].y) / 2)
            let onFrame = viewport.documentPoint(fromView: taken)
            resizeDrag?.grabOffset = CGPoint(x: onFrame.x - q.x, y: onFrame.y - q.y)
            heldGrip = grip
            applyGrabCursor(CanvasCursor.cursor(for: .resize(handle), transform: apparentTransform(of: layer)))
            announceTransform(.resize(handle))
            onDragBegin(id)
            refreshOverlays()
            return true
        }
    }

    private func beginGripTurn(_ handle: SpaceHandle, grip: SelectionGrip, layer: Layer, at viewPoint: CGPoint) {
        let start = document?.shownSpaceTurn(layerID: layer.id, atDocumentTimeMS: documentTimeMS)
            ?? layer.turn3D ?? LayerTurn3D()
        spaceHandleDrag = SpaceHandleDrag(layerID: layer.id, handle: handle, start: start, press: viewPoint,
                                          turn: start, moved: false, grip: grip)
        heldGrip = grip
        applyGrabCursor(.closedHand)
        announceTransform(.tilt(handle))
        refreshOverlays()
    }

    /// Switches the chip's mode. Swapping back and forth keeps every value the
    /// layer has: a mode is a set of grips, not a state of the layer.
    func setTransformMode(_ mode: TransformMode) {
        guard mode != transformMode, offeredTransformModes.contains(mode) else { return }
        transformMode = mode
        reshapeKeystone = false
        transformModeLayerID = selectedLayerID
        hoveredGrip = nil
        refreshOverlays()
        refreshGrabCursor()
    }
}

// MARK: - Reset each mode on its own

extension CanvasNSView {

    /// The menu a right click on the chip opens: a reset for each mode the
    /// chip offers, then Reset All, a row with nothing to put back greyed.
    /// The prototype's `openReset`.
    func chipResetMenuRows(for layerID: UUID) -> [MenuRow] {
        guard let document, let layer = document.layer(id: layerID) else { return [] }
        let open = !layer.isLocked
        func row(_ reset: TransformReset) -> MenuRow {
            .command(reset.title, enabled: open && document.hasTransformChange(reset, layerID: layerID)) { [weak self] in
                self?.onTransformResetRow(reset, layerID)
            }
        }
        return offeredTransformModes(for: layer).map { row(TransformReset($0)) } + [.separator, row(.all)]
    }

    /// The menu for a right click at `viewPoint` when it lands on the chip,
    /// else nil.
    func chipResetMenu(atView viewPoint: CGPoint) -> NSMenu? {
        guard transformModesOffered, let id = selectedLayerID,
              let grip = selectionGripHit(atView: viewPoint) else { return nil }
        switch grip {
        case .chip, .action: break
        default: return nil
        }
        let rows = chipResetMenuRows(for: id)
        return rows.isEmpty ? nil : NSMenu.rows(rows)
    }

    /// A reset just happened: its words sit on the tag for a moment, the
    /// prototype's hint.
    func applyTransformResetSaid(_ said: EditorState.TransformResetSaid?) {
        guard let said, said.token != transformResetSaidToken else { return }
        transformResetSaidToken = said.token
        gripTagSaid = (said.words, Date().addingTimeInterval(1.2))
        refreshOverlays()
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1250))
            guard let self, self.transformResetSaidToken == said.token else { return }
            self.gripTagSaid = nil
            self.refreshOverlays()
        }
    }
}

// MARK: - Skew & distort in the hand

extension CanvasNSView {

    static func polygon(_ points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: points)
        path.closeSubpath()
        return path
    }

    /// Edit ▸ Transform ▸ Skew, Distort or Keystone: the picked layer's grips
    /// go to that mode, once per ask.
    func applyTransformModeRequest(_ request: EditorState.TransformModeRequest?) {
        guard let request, request.token != transformModeRequestToken else { return }
        transformModeRequestToken = request.token
        guard request.layerID == selectedLayerID,
              offeredTransformModes.contains(request.mode) else { return }
        if transformMode != request.mode {
            transformModeLayerID = request.layerID
            setTransformMode(request.mode)
        }
        reshapeKeystone = request.keystone
        refreshOverlays()
    }

    /// A press on a corner or an edge pill in Skew & distort.
    func beginReshape(_ grip: SelectionGrip, layer: Layer, at viewPoint: CGPoint) -> Bool {
        guard let plane = drawnGripPlane, plane.layerID == layer.id,
              let toView = Homography(box: plane.box, to: plane.quad), let toPlane = toView.inverted,
              let press = toPlane.apply(viewPoint) else { return false }
        let start = layer.reshape ?? LayerReshape()
        reshapeDrag = ReshapeDragSession(layerID: layer.id, grip: grip, start: start, reshape: start,
                                         press: press, toPlane: toPlane, size: plane.box.size,
                                         moved: false, words: SelectionTag.does(grip, mode: .reshape))
        heldGrip = grip
        applyGrabCursor(.closedHand)
        refreshOverlays()
        return true
    }

    /// The hand moving with a corner or an edge held in Skew & distort.
    func reshapeMouseDragged(atView viewPoint: CGPoint, event: NSEvent) -> Bool {
        guard var drag = reshapeDrag else { return false }
        guard let here = drag.toPlane.apply(viewPoint) else { return true }
        let delta = CGPoint(x: here.x - drag.press.x, y: here.y - drag.press.y)
        if !drag.moved, let viewport, hypot(delta.x, delta.y) * viewport.zoom > 2 { drag.moved = true }
        guard drag.moved else { return true }
        let keystone = reshapeKeystone || event.modifierFlags.contains(.shift)
        switch drag.grip {
        case .edge(let handle):
            drag.reshape = ReshapeDrag.skewed(drag.start, edge: handle, by: delta, size: drag.size)
            drag.words = SelectionTag.reshaping(drag.grip, skew: ReshapeDrag.skewDegrees(edge: handle, by: delta,
                                                                                        size: drag.size),
                                                keystone: false)
        case .corner(let handle):
            guard let corner = ReshapeDrag.cornerIndex(of: handle) else { return true }
            drag.reshape = ReshapeDrag.distorted(drag.start, corner: corner, by: delta, size: drag.size,
                                                 keystone: keystone)
            drag.words = SelectionTag.reshaping(drag.grip, skew: 0, keystone: keystone)
        default:
            return true
        }
        reshapeDrag = drag
        onReshapePreview(drag.layerID, drag.reshape)
        refreshOverlays()
        return true
    }

    /// Letting go: one undo step, or none for a press that never moved.
    func reshapeMouseUp(event: NSEvent) -> Bool {
        guard let drag = reshapeDrag else { return false }
        reshapeDrag = nil
        heldGrip = nil
        if drag.moved, drag.reshape != drag.start {
            onReshapeCommit(drag.layerID, drag.reshape)
        }
        refreshGrabCursor(at: convert(event.locationInWindow, from: nil))
        refreshOverlays()
        return true
    }

    /// Escape with a reshape in the hand: the picture goes back to where the
    /// drag started, and nothing is added to the history.
    func cancelReshapeDrag() -> Bool {
        guard let drag = reshapeDrag else { return false }
        reshapeDrag = nil
        heldGrip = nil
        if drag.moved { onReshapeCommit(drag.layerID, drag.start) }
        refreshGrabCursor()
        refreshOverlays()
        return true
    }
}

// MARK: - The camera's perspective in the hand

extension CanvasNSView {

    /// A press on the perspective pill, or Option on an edge pill in 3D.
    func beginPerspectiveScrub(at viewPoint: CGPoint, fromEdge: Bool) {
        let start = shownPerspective
        perspectiveScrub = PerspectiveScrub(start: start, press: viewPoint, value: start, moved: false,
                                            fromEdge: fromEdge)
        heldGrip = fromEdge ? selectionGripHit(atView: viewPoint) : .perspective
        if fromEdge { applyGrabCursor(.closedHand) }
        refreshOverlays()
    }

    /// The hand moving with the perspective held: sideways scrubs it, every
    /// 3D layer following, with dashed lines to the vanishing point.
    func perspectiveMouseDragged(atView viewPoint: CGPoint) -> Bool {
        guard var scrub = perspectiveScrub else { return false }
        let delta = CGPoint(x: viewPoint.x - scrub.press.x, y: viewPoint.y - scrub.press.y)
        if !scrub.moved, PerspectiveControl.isScrub(delta) || (scrub.fromEdge && hypot(delta.x, delta.y) > 2) {
            scrub.moved = true
            // The popover makes way for the hand.
            if perspectivePopoverAnchor != nil { onPerspectivePopover(nil) }
        }
        guard scrub.moved else { return true }
        let value = PerspectiveControl.scrubbed(
            from: scrub.start, by: delta.x,
            pointsPerDegree: scrub.fromEdge ? PerspectiveControl.edgeRate : PerspectiveControl.pillRate)
        perspectiveScrub = scrub
        if value != scrub.value {
            scrub.value = value
            perspectiveScrub = scrub
            onPerspectivePreview(value)
        }
        refreshOverlays()
        return true
    }

    /// Letting go: one undo step for a scrub; a click that never moved on the
    /// pill opens its popover, or closes it.
    func perspectiveMouseUp(event: NSEvent) -> Bool {
        guard let scrub = perspectiveScrub else { return false }
        perspectiveScrub = nil
        heldGrip = nil
        if scrub.moved {
            if scrub.value != scrub.start { onPerspectiveCommit(scrub.start, scrub.value) }
        } else if !scrub.fromEdge {
            let pill = drawnSelectionGrips?.grips.perspective
            onPerspectivePopover(perspectivePopoverAnchor == nil ? pill : nil)
        }
        refreshGrabCursor(at: convert(event.locationInWindow, from: nil))
        refreshOverlays()
        return true
    }

    /// Escape with the perspective in the hand: it goes back to where the
    /// scrub started, and nothing is added to the history.
    func cancelPerspectiveScrub() -> Bool {
        guard let scrub = perspectiveScrub else { return false }
        perspectiveScrub = nil
        heldGrip = nil
        if scrub.moved { onPerspectiveCommit(scrub.start, scrub.start) }
        refreshGrabCursor()
        refreshOverlays()
        return true
    }
}
