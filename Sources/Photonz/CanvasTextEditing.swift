import AppKit
import PhotonzCore
import PhotonzRender
import SwiftUI

// Typing on the canvas: the inline text editor, the caption pill editor, and
// the two small views they are drawn with. Split out of CanvasView.swift;
// `CanvasNSView`'s stored properties still live there.

extension CanvasNSView {
    // MARK: Inline text editing

    /// Opens the inline editor at `origin` (document coords). For a re-edit,
    /// the editor takes over the layer's string and style; EditorState hides the
    /// layer underneath via `onTextEditBegin`.
    func beginTextSession(layerID: UUID?, at origin: CGPoint) {
        guard textSession == nil else { return }
        // Nothing typed is ever thrown away: a piece inside a copy takes its
        // words from the original, so the field opens only when there is a
        // wording knob for those words to land on, and otherwise says why.
        if let layerID, componentsEnabled,
           case .refused(let refusal) = document?.wordingEdit(of: layerID) {
            onWordingRefused(refusal)
            return
        }
        var style = textContent ?? TextContent(string: "")
        var string = ""
        if let layerID, let layer = document?.canvasLayer(id: layerID),
           case .text(let existing) = layer.content {
            string = existing.string
            style = existing
            style.string = ""
            // The editor replaces the selection chrome.
            selectedLayerFrame = nil
            onSelectLayer(nil)
        }
        textSession = TextEditSession(layerID: layerID, origin: origin,
                                      alignment: style.alignment,
                                      verticalAlignment: style.verticalAlignment,
                                      staysOnOneLine: style.staysOnOneLine)

        let editor = makeInlineEditor()
        editor.string = string
        addSubview(editor)
        textEditor = editor
        textEditorZoom = 0 // force the style pass below to apply
        styleTextEditor(with: style)
        window?.makeFirstResponder(editor)
        // Words that are already there are offered ready to be replaced, the
        // way double clicking a label does everywhere else. With the caret
        // parked after them instead, a new label came out welded to the old
        // one ("ButtonSave all the changes", reported 2026-09-04). A click
        // inside the field afterwards drops the highlight and takes the caret
        // where it landed, so re-wording one word is still one click away.
        let opening = TextEntry.openingSelection(for: string)
        editor.setSelectedRange(NSRange(location: opening.location, length: opening.length))
        onTextEditBegin(layerID)
        refreshOverlays()
    }

    /// The spot a caption field takes for its whole session: a hand-placed pill
    /// keeps the spot it was dropped at, anything else is picked against the
    /// picture with room for a sentence, so a long caption never has to slide
    /// back or flip sides halfway through typing it.
    private func captionPlacement(for layer: Layer, canvas: CGSize) -> CaptionPlacement {
        guard var probe = layer.annotation,
              let tail = layer.annotationEndpoint(.start),
              let head = layer.annotationEndpoint(.end) else { return CaptionPlacement() }
        if probe.captionPinned, probe.captionOffset != nil {
            return CaptionPlacement(attach: probe.captionOffset, growth: probe.captionGrowth)
        }
        probe.start = tail
        probe.end = head
        // The planner only places a pill that has text; a fresh arrow's field
        // is empty, so it plans against the room a caption will need.
        if !probe.hasCaption { probe.caption = "A" }
        return CaptionPlanner.plan(for: probe, canvas: canvas,
                                   reserving: probe.captionRoomProbeSize)
    }

    /// Opens the inline caption editor on an arrow (Next `next-arrow-captions`):
    /// a single-line field centered where the pill renders, tinted with the
    /// pill's tone so the draft is legible over any image. Return commits, Esc
    /// abandons, clicking elsewhere commits — an empty commit means no caption.
    /// `layer` is passed in whole because the freshly created arrow may not
    /// have reached this view's `document` snapshot yet.
    func beginCaptionSession(layer: Layer) {
        guard textSession == nil, let viewport,
              let a = layer.annotation, a.shape == .arrow else { return }
        let placement = captionPlacement(for: layer, canvas: viewport.documentSize)
        var draft = a
        draft.captionOffset = placement.attach
        draft.captionGrowth = placement.growth
        let anchor = draft.captionAnchor()
        let center = CGPoint(x: layer.frame.minX + anchor.x, y: layer.frame.minY + anchor.y)
        // The chip style's own face, so the words you type are the words that land.
        let style = Self.captionDraftStyle(for: a)
        textSession = TextEditSession(layerID: layer.id, origin: center, captionStyle: style,
                                      captionLayer: layer, captionPlacement: placement)

        let editor = makeInlineEditor()
        editor.isCaptionField = true
        // A fresh (or never captioned) arrow says how to skip. A re-edit of an
        // existing label starts with that label selected instead.
        if a.caption == nil { editor.placeholder = ArrowCaptionEntry.placeholder }
        // The draft sits INSIDE the bubble the caption will render in: a pill
        // view behind the field carries the fill, border, capsule and shadow
        // (a text view's own background is a plain rect and would clip the
        // shadow), and the field's inset is the pill's padding. Typing and
        // committing are then one shape, not two controls.
        editor.drawsBackground = false
        editor.layer?.borderWidth = 0
        editor.layer?.cornerRadius = 0
        // Selecting the label (a re-edit starts that way) tints the words
        // rather than dropping a system-colored slab into the bubble.
        editor.selectedTextAttributes = [.backgroundColor: NSColor(white: 1, alpha: 0.3),
                                         .foregroundColor: NSColor.white]
        editor.string = a.caption ?? ""
        let pill = CaptionPillView()
        addSubview(pill)
        captionPill = pill
        addSubview(editor)
        textEditor = editor
        textEditorZoom = 0 // force the style pass below to apply
        styleTextEditor(with: style)
        window?.makeFirstResponder(editor)
        let opening = TextEntry.openingSelection(for: editor.string)
        editor.setSelectedRange(NSRange(location: opening.location, length: opening.length))
        onCaptionEditBegin(layer.id)
        refreshOverlays()
    }

    /// The face, size and colour a caption's words are typed in, read off the
    /// arrow: the chip style's own face, so the words you type are the words
    /// that land.
    static func captionDraftStyle(for annotation: AnnotationContent) -> TextContent {
        let seeded = annotation.withSeededCaptionColors
        var style = TextContent(string: "", fontName: seeded.captionFontName,
                                fontSize: seeded.captionTypeSize, colorHex: seeded.captionTextHex)
        style.weight = seeded.captionFontWeight
        return style
    }

    /// An open caption keeps up with its arrow. The field used to copy the
    /// arrow's look once, when it opened, so a colour, chip style, font or
    /// size picked from the panel or the tool bar while typing showed on the
    /// line at once and on the bubble only after the field closed (the user,
    /// 2026-11-21). Every refresh now reads the arrow as the document holds it
    /// and hands the bubble and the words its look; the spot the bubble hangs
    /// from stays the one the session picked, exactly as the commit keeps it.
    /// Nothing here touches the field's words, caret or selection.
    private func followCaptionArrow() {
        guard let session = textSession, session.captionStyle != nil,
              let layerID = session.layerID,
              let live = document?.canvasLayer(id: layerID),
              let annotation = live.annotation, annotation.shape == .arrow else { return }
        let style = Self.captionDraftStyle(for: annotation)
        if style != session.captionStyle { textSession?.captionStyle = style }
        if live != session.captionLayer { textSession?.captionLayer = live }
    }

    /// The inline editor overlay both text and caption sessions share, before
    /// their session-specific styling.
    private func makeInlineEditor() -> InlineTextView {
        let editor = InlineTextView()
        editor.onCommit = { [weak self] in self?.commitTextSession() }
        editor.onCancel = { [weak self] in self?.cancelTextSession() }
        editor.isRichText = false
        editor.allowsUndo = true
        editor.drawsBackground = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isVerticallyResizable = false
        editor.isHorizontallyResizable = false
        editor.textContainerInset = .zero
        editor.textContainer?.lineFragmentPadding = 0
        // The container wraps at an explicit cap (layoutTextEditor) while the
        // editor frame hugs the typed text, so the box grows with content instead
        // of spanning to the canvas edge.
        editor.textContainer?.widthTracksTextView = false
        editor.wantsLayer = true
        editor.layer?.borderColor = NSColor.controlAccentColor.cgColor
        editor.layer?.borderWidth = 1
        editor.layer?.cornerRadius = 2
        editor.delegate = self
        return editor
    }

    /// The face any draft is set in — a caption's or a text block's: the
    /// content's DOCUMENT-size font with a scale transform for the zoom, never
    /// the zoomed point size. SF spaces letters differently at different point
    /// sizes, so a draft set at (size x zoom) is a few percent wider or
    /// narrower than what the rasterizer bakes at the document size and the
    /// canvas then scales. That gap is what made a long caption's far edge jump
    /// on Return, and what made a text block wrap at a different word than the
    /// label it committed to. Scaling the document-size face instead gives the
    /// draft exactly the committed letter spacing.
    ///
    /// Going through the descriptor is also the only way the WEIGHT survives:
    /// the resolved system face has no name AppKit will answer to
    /// (".SFNS-Regular" resolves to nothing), so the old name lookup fell back
    /// to the plain system font and typed a bold label in regular.
    ///
    /// AppKit reads the transform two ways. The system face multiplies it by
    /// the descriptor's size; a face found by family name (Georgia, Helvetica
    /// Neue) takes it as the WHOLE matrix and drops the size, so a zoom of 0.74
    /// set every Georgia draft at 0.74pt and the words typed were invisible.
    /// So the zoom alone is tried first, and a face that came out at the wrong
    /// size is built again with the size carried in the transform.
    private static func draftFont(_ content: TextContent, zoom: CGFloat) -> NSFont {
        let descriptor = (TextRasterizer.faceDescriptor(for: content) as NSFontDescriptor)
            .withSize(content.fontSize)
        let wanted = content.fontSize * zoom
        for scale in [zoom, wanted] {
            var transform = AffineTransform()
            transform.scale(scale)
            if let font = NSFont(descriptor: descriptor, textTransform: transform),
               abs(font.pointSize - wanted) < 0.5 {
                return font
            }
        }
        return NSFont(descriptor: descriptor, size: wanted)
            ?? NSFont.systemFont(ofSize: wanted)
    }

    /// Applies font/color to the editor, scaled to the current zoom so the
    /// draft is the same apparent size as the rasterized layer will be.
    /// `content.string` is ignored.
    private func styleTextEditor(with content: TextContent) {
        guard let editor = textEditor, let viewport else { return }
        var stored = content
        stored.string = ""
        // The font picker's style says nothing about where the words sit, so a
        // re-edit's placement rides on the session and gets stamped back on
        // here. Without it, restyling mid-edit dropped a centred label to the
        // left edge until Return put it back.
        if let session = textSession, session.captionStyle == nil {
            stored.alignment = session.alignment
            stored.verticalAlignment = session.verticalAlignment
            stored.staysOnOneLine = session.staysOnOneLine
        }
        textEditorContent = stored
        textEditorZoom = viewport.zoom

        let font = Self.draftFont(stored, zoom: viewport.zoom)
        let rgba = RGBA(hex: content.colorHex) ?? RGBA(r: 1, g: 1, b: 1)
        let color = NSColor(srgbRed: rgba.r, green: rgba.g, blue: rgba.b, alpha: rgba.a)
        editor.font = font
        editor.textColor = color
        editor.insertionPointColor = color
        // Typed with the letter and line spacing the words are set in, so a
        // tracked title does not spread out on Return (`TextContent.tracking`).
        var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        if stored.trackingPoints != 0 { attributes[.kern] = stored.trackingPoints * viewport.zoom }
        if let multiple = stored.lineHeight, textSession?.captionStyle == nil {
            let paragraph = NSMutableParagraphStyle()
            paragraph.minimumLineHeight = multiple * stored.fontSize * viewport.zoom
            paragraph.maximumLineHeight = multiple * stored.fontSize * viewport.zoom
            paragraph.alignment = switch stored.usedAlignment {
            case .left: .left
            case .center: .center
            case .right: .right
            }
            attributes[.paragraphStyle] = paragraph
        }
        editor.typingAttributes = attributes
        if let storage = editor.textStorage, storage.length > 0 {
            storage.addAttributes(attributes, range: NSRange(location: 0, length: storage.length))
        }
        // The draft sits where the committed words will: a centred label is
        // typed centred rather than jumping on Return.
        if textSession?.captionStyle == nil {
            switch stored.usedAlignment {
            case .left: editor.alignment = .left
            case .center: editor.alignment = .center
            case .right: editor.alignment = .right
            }
        }
        styleDraftShadow(for: stored, zoom: viewport.zoom)
        layoutTextEditor()
    }

    /// A title's words throw their shadows while they are typed, the soft one
    /// and the tight edge, so white words crossing a light card read before
    /// Return and nothing changes on it. Words that will wear none get no view.
    private func styleDraftShadow(for content: TextContent, zoom: CGFloat) {
        guard let editor = textEditor, let session = textSession, session.captionStyle == nil else {
            return
        }
        let shadows = textDraftShadows(session.layerID, content)
        guard !shadows.isEmpty else {
            textDraftShadow?.removeFromSuperview()
            textDraftShadow = nil
            return
        }
        let view = textDraftShadow ?? TextDraftShadowView()
        if textDraftShadow == nil {
            addSubview(view, positioned: .below, relativeTo: editor)
            textDraftShadow = view
        }
        view.editor = editor
        view.zoom = zoom
        view.shadows = shadows
    }

    /// Keeps the shadow view round the field: as big as the field plus as far
    /// as the softest shadow reaches, so nothing it throws is sliced off.
    private func layoutDraftShadow(around editor: NSTextView) {
        guard let view = textDraftShadow else { return }
        // A field swung round with a turned card has no upright box to draw
        // round; its words go without the draft shadow rather than a wrong one.
        view.isHidden = editor.frameRotation != 0
        view.frame = editor.frame.insetBy(dx: -view.reach, dy: -view.reach)
        view.needsDisplay = true
    }

    /// The wrap cap (document points) for a text block placed at `origin`.
    /// `TextBlockMetrics` owns the rule; the committed frame asks it the same
    /// question, so nothing wraps in one place and not the other.
    private func textWrapWidth(origin: CGPoint) -> CGFloat {
        guard let viewport else { return TextRasterizer.minimumTextWidth }
        return TextBlockMetrics.wrapWidth(origin: origin, in: viewport.documentSize)
    }

    /// Positions the editor over the session origin and sizes it.
    ///
    /// The field IS the box it commits to: its frame comes straight from
    /// `TextBlockMetrics` — the same measurement `commitTextEdit` sizes the
    /// layer with — scaled to the zoom, and the text container is that same
    /// box, so AppKit breaks the draft's lines exactly where CoreText will
    /// break the placed label's. Nothing here measures the typed text a second
    /// way, which is what used to make the box drift and the wrap move on
    /// Return.
    ///
    /// A caption session is a different shape and hands off to
    /// `layoutCaptionEditor`.
    private func layoutTextEditor() {
        guard let editor = textEditor, let viewport, let session = textSession else { return }
        if session.captionStyle != nil, let caption = session.captionLayer?.annotation {
            layoutCaptionEditor(editor, caption: caption, session: session, viewport: viewport)
            return
        }
        let zoom = viewport.zoom
        var draft = textEditorContent ?? TextContent(string: "")
        draft.string = editor.string
        // A box bigger than its words — a paragraph, or a label told to stretch
        // across what holds it — keeps the room it has, exactly as the commit
        // does, so re-wording one re-wraps in place.
        let room = roomyBox(session)
        var box = TextBlockMetrics.frameSize(for: draft,
                                             maxWidth: textWrapWidth(origin: session.origin),
                                             roomyWidth: room.width, roomyHeight: room.height,
                                             hugsShortWords: Experiments.shared.placementEnabled)
        // Words that stay on one line are TYPED on one line. The field keeps
        // the room the box has while they fit in it, and grows out to the right
        // once they do not, so what you are looking at while you type is the
        // one line that lands. Wrapping the draft into the bar's room and then
        // snapping it back to one line on Return is the jump this avoids.
        if draft.staysOnOneLine == true {
            box.width = max(box.width, TextRasterizer.naturalSize(draft).width)
        }
        // Words that sit low in a roomy box are typed low in it too.
        // So are words set tighter than their face, below the room the
        // renderer keeps for letters reaching past their lines.
        editor.textContainerInset = NSSize(width: 0,
                                           height: (TextBlockMetrics.topInset(for: draft, in: box)
                                                    + TextRasterizer.lineOverhang(draft)) * zoom)
        editor.textContainer?.containerSize = NSSize(width: box.width * zoom,
                                                     height: .greatestFiniteMagnitude)
        // Words on a card that has been TURNED are typed ON the words. The
        // session's origin is the corner the words would take if the card were
        // straight — that is the space every layer's numbers are stated in —
        // so opening the field there put it upright and a good way off the
        // label, and a person re-wording a button typed into a box that was
        // not over their button. `turnedOverlay` answers with the corner the
        // words are really drawn at and the swing that gets there; a text view
        // is a plain rectangle, so a corner and a swing is the whole of what it
        // can be told, which is why a leaning or mirrored layer only gets the
        // turn part of what it wears.
        let overlay = document?.turnedOverlay(for: session.layerID, upright: session.origin)
            ?? TurnedOverlay(origin: session.origin, radians: 0, beyondATurn: false)
        let topLeft = viewport.viewPoint(fromDocument: overlay.origin)
        editor.frame = CGRect(x: topLeft.x, y: topLeft.y,
                              width: box.width * zoom, height: box.height * zoom)
        // Degrees, and positive is clockwise on screen because the canvas view
        // is flipped. Set after the frame: the swing is about the corner the
        // frame was just put at.
        let degrees = overlay.radians * 180 / .pi
        if editor.frameRotation != degrees { editor.frameRotation = degrees }
        layoutDraftShadow(around: editor)
    }

    /// The room the box being re-edited has beyond its words; both nil for a
    /// new block and for a box that hugs what is in it.
    private func roomyBox(_ session: TextEditSession) -> (width: CGFloat?, height: CGFloat?) {
        guard Experiments.shared.placementEnabled,
              session.captionStyle == nil, let layerID = session.layerID,
              let layer = document?.canvasLayer(id: layerID),
              let words = layer.text else { return (nil, nil) }
        return TextBlockMetrics.roomyBox(for: words, frame: layer.frame)
    }

    /// A caption field IS the pill it commits to. Its frame comes straight from
    /// `CaptionMetrics` — the same measurement the rasterizer bakes the
    /// committed pill with — scaled to the zoom, so nothing here measures the
    /// typed text a second way and the bubble does not resize on Return. The
    /// draft lays out inside it at the pill's padding, in the document-size face
    /// (`captionDraftFont`), which is why the words fit the measurement.
    ///
    /// The bubble hangs off the spot the session froze when it opened: its near
    /// edge stays put on the arrow's tail and the words extend away from it, so
    /// what you watch while typing is where the caption lands.
    private func layoutCaptionEditor(_ editor: NSTextView, caption: AnnotationContent,
                                     session: TextEditSession, viewport: Viewport) {
        let zoom = viewport.zoom
        let inset = caption.captionPadding * zoom
        // The words are typed where the committed pill draws them, which is
        // further in than the padding: the pill centres their ink, not the box
        // measured for them. Without this the label slides a couple of points
        // on Return. An empty field is a hint, and it and the caret waiting in
        // front of it start AFTER any marker at the chip's front, where a long
        // caption's words do: at the bare padding they sat on the icon.
        let leading = CaptionMetrics.draftInset(for: editor.string, in: caption) * zoom
        editor.textContainerInset = NSSize(width: leading, height: inset)
        var pill = CaptionMetrics.pillSize(for: editor.string, in: caption)
        if editor.string.isEmpty, let placeholder = (editor as? InlineTextView)?.placeholder,
           let font = editor.font {
            // An empty field is as wide as its hint, so the hint reads in one
            // line; the bubble shrinks to the text on the first keystroke.
            let hint = (placeholder as NSString).size(withAttributes: [.font: font]).width / zoom
            pill = CaptionMetrics.hintPillSize(hintWidth: hint, in: caption)
        }
        // A caption never wraps: it breaks where YOU pressed Return and nowhere
        // else, so the container is given room for the longest line as it was
        // measured. One line keeps the whole bubble and sits at the pill's ink
        // inset; several lines are centred on each other the way the committed
        // pill centres them, in the width the rasterizer lays them out in.
        //
        // Asked of the DRAFT, trailing Return and all, because this is a
        // question about the text on screen. Everything else in this method
        // keeps asking the committed text, which is what stops a bare Return
        // resizing the bubble. Sharing one answer between the two questions is
        // what dropped the caret to the left edge on Return and then jumped
        // the first character of the new line into the middle.
        let lines = CaptionMetrics.draftIsMultiLine(editor.string)
        if lines {
            let text = CaptionMetrics.textSize(for: editor.string, in: caption)
            editor.alignment = .center
            editor.textContainer?.containerSize = NSSize(
                width: max(1, (text.width - 2 * TextRasterizer.frameInset) * zoom),
                height: .greatestFiniteMagnitude)
        } else {
            editor.alignment = .left
            editor.textContainer?.containerSize = NSSize(width: max(1, pill.width * zoom),
                                                         height: .greatestFiniteMagnitude)
        }
        var center = session.origin
        if var probe = session.captionLayer?.annotation,
           let tail = session.captionLayer?.annotationEndpoint(.start),
           let head = session.captionLayer?.annotationEndpoint(.end) {
            probe.start = tail
            probe.end = head
            probe.captionOffset = session.captionPlacement.attach
            probe.captionGrowth = session.captionPlacement.growth
            // A pill that grew taller than the spot had room for is pulled back
            // onto the picture as it grows, by exactly the rule the commit uses,
            // so the bubble you are watching is the label that lands.
            probe.captionOffset = CaptionPlanner.keepingOnCanvas(
                session.captionPlacement.attach ?? .zero, for: probe,
                canvas: viewport.documentSize, pillSize: pill)
            center = probe.captionPillCenter(forPillSize: pill)
        }
        let pillCenter = viewport.viewPoint(fromDocument: center)
        let width = pill.width * zoom
        let height = pill.height * zoom
        // Not rounded to whole points: the committed pill is drawn at document
        // resolution and scaled, so it lands on fractions too, and snapping the
        // bubble to the screen grid would put its edges up to half a point off
        // the label it is standing in for.
        let frame = CGRect(x: pillCenter.x - width / 2, y: pillCenter.y - height / 2,
                           width: width, height: height)
        // The FIELD is as tall as the draft is laid out, which is a line more
        // than the bubble whenever the last keystroke was a bare Return. The
        // bubble keeps following the committed text — that is what stops a
        // Return you are about to throw away from resizing it — but the caret
        // waiting on that empty line is a whole line tall, and AppKit cuts an
        // insertion point off at the field's bottom edge: the caret came out
        // about three fifths of a line (14.5 points against 23.8). The field
        // draws nothing of its own here, so the extra height is invisible.
        editor.frame = CGRect(origin: frame.origin,
                              size: CGSize(width: frame.width,
                                           height: max(frame.height,
                                                       draftHeight(in: editor, inset: inset))))
        // The bubble is the committed chip's own picture, words left out, drawn
        // with room round it for its shadow: the view is the chip grown by that
        // room, so the chip inside it lands exactly on `frame`. Its corner is
        // the one the DRAFT's pill wears (it depends on how many lines are in
        // it), which is why it is drawn at the draft's measured size.
        let slack = CaptionPillView.slack(for: caption) * zoom
        captionPill?.frame = frame.insetBy(dx: -slack, dy: -slack)
        captionPill?.show(caption, chipSize: pill, zoom: zoom,
                          backingScale: window?.backingScaleFactor ?? 2)
        // The bubble, in document points, for the blue outline to be drawn
        // round. Published from here because this is the one place that knows
        // it: the pill is measured from the draft and then slid to stay on the
        // picture, and the outline must follow both.
        let bubble = CGRect(x: center.x - pill.width / 2, y: center.y - pill.height / 2,
                            width: pill.width, height: pill.height)
        if captionDraftPillRect != bubble {
            captionDraftPillRect = bubble
            refreshSelectionChrome()
        }
    }

    /// How tall the draft is actually laid out in the field, in VIEW points:
    /// the lines AppKit made of it plus the pill's padding top and bottom.
    ///
    /// Asked of the layout, not measured a second way, so the one measurer
    /// rule holds: `CaptionMetrics` still sizes the bubble, and this only says
    /// how much room the text view needs to draw what it has already laid out.
    /// The empty line a trailing Return leaves is a real line fragment with no
    /// glyphs in it, which is why `usedRect` alone is not enough.
    private func draftHeight(in editor: NSTextView, inset: CGFloat) -> CGFloat {
        guard let layout = editor.layoutManager, let container = editor.textContainer else {
            return 0
        }
        layout.ensureLayout(for: container)
        let laidOut = max(layout.usedRect(for: container).maxY,
                          layout.extraLineFragmentRect.maxY)
        return laidOut + 2 * inset
    }

    /// Keeps the editor glued to the document while panning/zooming, and
    /// restyles it when the font picker changes the style mid-edit.
    func refreshTextEditorDisplay() {
        followCaptionArrow()
        guard let session = textSession, let viewport else { return }
        // Caption sessions wear the arrow's look (`followCaptionArrow`); text
        // sessions track the font picker's live style.
        let desired = session.captionStyle ?? textContent
        if let content = desired, content != textEditorContent || viewport.zoom != textEditorZoom {
            styleTextEditor(with: content)
        } else {
            layoutTextEditor()
        }
    }

    /// `keepTool` is the canvas press that closes the fresh arrow's field and
    /// starts the next arrow in the same gesture: the Arrow tool stays in hand.
    func commitTextSession(keepTool: Bool = false) {
        guard let session = textSession, let editor = textEditor else { return }
        let string = editor.string
        if session.captionStyle != nil, let layerID = session.layerID {
            teardownTextSession()
            onCaptionCommit(layerID, string, session.captionPlacement, keepTool)
            return
        }
        // Same wrap cap the live editor used, so layout doesn't shift on commit.
        let maxWidth = textWrapWidth(origin: session.origin)
        teardownTextSession()
        onTextCommit(session.layerID, session.origin, string, maxWidth)
    }

    func cancelTextSession() {
        guard let session = textSession else { return }
        teardownTextSession()
        if session.captionStyle != nil {
            onCaptionCancel()
        } else {
            onTextCancel()
        }
    }

    private func teardownTextSession() {
        textSession = nil
        // The outline goes back to reading the caption on disk, which is the
        // one that just landed, so nothing jumps at the moment the field
        // closes.
        if captionDraftPillRect != nil {
            captionDraftPillRect = nil
            refreshSelectionChrome()
        }
        textEditorContent = nil
        textEditorZoom = 0
        captionPill?.removeFromSuperview()
        captionPill = nil
        textDraftShadow?.removeFromSuperview()
        textDraftShadow = nil
        guard let editor = textEditor else { return }
        textEditor = nil
        if let responder = window?.firstResponder as? NSView, responder.isDescendant(of: editor) {
            window?.makeFirstResponder(self)
        }
        editor.removeFromSuperview()
    }
}

extension CanvasNSView: NSTextViewDelegate {
    func textDidChange(_ notification: Notification) {
        // A name field on the canvas grows with the name being typed.
        if notification.object as AnyObject? === canvasNameField {
            layoutCanvasNameField()
            return
        }
        layoutTextEditor()
    }

    /// The caption editor losing keyboard focus (most often a click into the
    /// inspector's Caption field) commits its draft, so there is only ever one
    /// caption draft open and whichever field you type in next starts from the
    /// committed text. Deferred a tick: this fires inside AppKit's responder
    /// hand-off, and tearing the editor down there would re-enter
    /// `makeFirstResponder`. Text-tool sessions are exempt on purpose: the font
    /// picker takes focus mid-edit and the block must stay open through it.
    func textDidEndEditing(_ notification: Notification) {
        // A canvas name field losing the keyboard any other way — a click into
        // the Layers list, another window — lands the name rather than dropping
        // it, which is what a rename field does everywhere else on the Mac.
        if notification.object as AnyObject? === canvasNameField {
            DispatchQueue.main.async { [weak self] in self?.commitCanvasRename() }
            return
        }
        guard textSession?.captionStyle != nil else { return }
        DispatchQueue.main.async { [weak self] in self?.commitTextSession() }
    }

    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        // A canvas name field answers Return and Escape itself.
        if textView === canvasNameField { return false }
        // Esc abandons the draft (a re-edited layer reappears unchanged).
        // NSTextView routes Esc to completion in some states, so catch both.
        if commandSelector == #selector(NSResponder.cancelOperation(_:))
            || commandSelector == #selector(NSTextView.complete(_:)) {
            cancelTextSession()
            return true
        }
        return false
    }
}

/// The shadows a title's words throw, drawn behind the field they are typed
/// in. The field draws the words; this draws only what they cast, from the
/// field's own laid-out glyphs, so the two line up letter for letter. It is a
/// view of its own because the soft shadow reaches well past the field, which
/// would slice it off at its edge.
final class TextDraftShadowView: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    weak var editor: NSTextView?
    var zoom: CGFloat = 1
    /// Nearest the eye first, the order a layer keeps them in.
    var shadows: [PhotonzCore.ShadowStyle] = [] { didSet { needsDisplay = true } }

    /// How far past the field the widest shadow reaches, in view points: three
    /// times its softness plus its drop, the reach the renderer allows.
    var reach: CGFloat {
        shadows.map { shadow in
            (shadow.radius * 3 + max(abs(shadow.offset.width), abs(shadow.offset.height))
             + max(shadow.spread, 0)) * zoom
        }.max() ?? 0
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let editor, let layout = editor.layoutManager, let container = editor.textContainer,
              let context = NSGraphicsContext.current?.cgContext else { return }
        let glyphs = layout.glyphRange(for: container)
        guard glyphs.length > 0 else { return }
        let origin = convert(editor.textContainerOrigin, from: editor)
        // Each shadow is cast in a layer of its own, the first outermost, the
        // way the renderer lays them behind the words.
        func cast(from index: Int) {
            guard index < shadows.count else {
                layout.drawGlyphs(forGlyphRange: glyphs, at: origin)
                return
            }
            NSGraphicsContext.saveGraphicsState()
            nsShadow(shadows[index]).set()
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            cast(from: index + 1)
            context.endTransparencyLayer()
            NSGraphicsContext.restoreGraphicsState()
        }
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        cast(from: 0)
        // The words themselves are the field's to draw; drawing them twice
        // would thicken their edges, so only what they throw stays here.
        context.setBlendMode(.destinationOut)
        layout.drawGlyphs(forGlyphRange: glyphs, at: origin)
        context.endTransparencyLayer()
    }

    /// A layer shadow as AppKit draws one: the renderer's blur is a gaussian
    /// sigma, AppKit's a blur radius about twice that, and a drop measured
    /// downward in the document is a negative height here, whichever way the
    /// view is flipped.
    private func nsShadow(_ shadow: PhotonzCore.ShadowStyle) -> NSShadow {
        let ns = NSShadow()
        ns.shadowBlurRadius = shadow.radius * 2 * zoom
        ns.shadowOffset = NSSize(width: shadow.offset.width * zoom, height: -shadow.offset.height * zoom)
        let rgba = RGBA(hex: shadow.colorHex) ?? RGBA(r: 0, g: 0, b: 0)
        ns.shadowColor = NSColor(srgbRed: rgba.r, green: rgba.g, blue: rgba.b,
                                 alpha: rgba.a * shadow.opacity)
        return ns
    }
}

/// The bubble behind an open arrow caption: the chip the caption will land
/// in, drawn by the very code that draws the committed one
/// (`AnnotationRasterizer.captionPlate`), everything but the words, which the
/// field on top types. Its fill, edge, corner, shadow and a chip style's whole
/// finish (gradient, rim, highlight, stripe, marker) are therefore the label
/// that lands, and a look picked while typing repaints it at once
/// (`followCaptionArrow`). Until 2026-11-21 it was a stand-in of one flat fill,
/// an edge and a shadow, and the finish appeared only when the field closed.
///
/// It is a view of its own rather than the text field's own background because
/// a text view fills a plain rectangle and clips its layer to it: the chip and
/// its shadow need to live outside the field's bounds. Clicks pass straight
/// through to the field on top of it.
final class CaptionPillView: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// What the plate on show was drawn from, so a refresh that changes
    /// nothing draws nothing.
    private struct Drawn: Equatable {
        var look: AnnotationContent
        var chip: CGSize
        var scale: CGFloat
    }
    private var drawn: Drawn?
    /// The picture on show and the chip size it was drawn at, in document
    /// points, for a walk to compare against a fresh one.
    private(set) var plate: CGImage?
    private(set) var chipSize: CGSize?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.contentsGravity = .resize
    }

    required init?(coder: NSCoder) { nil }

    /// How much room the plate keeps round the chip for its shadow, in
    /// DOCUMENT points: the view's frame is the chip grown by this all round.
    static func slack(for annotation: AnnotationContent) -> CGFloat {
        annotation.withSeededCaptionColors.captionShadowSlack
    }

    /// The look a plate is drawn from: the arrow's, with the words it is about
    /// to be given when it has none of its own colours yet, and without the
    /// words themselves, which the plate never draws.
    static func plateLook(_ annotation: AnnotationContent) -> AnnotationContent {
        var look = annotation.withSeededCaptionColors
        look.caption = nil
        return look
    }

    /// Shows the chip `annotation` lands in at `chipSize` document points,
    /// drawn for `zoom` on a screen of `backingScale`.
    func show(_ annotation: AnnotationContent, chipSize: CGSize, zoom: CGFloat, backingScale: CGFloat) {
        guard let layer else { return }
        let scale = max(zoom, 0.0001) * max(backingScale, 1)
        let wanted = Drawn(look: Self.plateLook(annotation), chip: chipSize, scale: scale)
        guard wanted != drawn else { return }
        drawn = wanted
        self.chipSize = chipSize
        plate = AnnotationRasterizer.captionPlate(wanted.look, chipSize: chipSize, scale: scale)?.image
        layer.contents = plate
        layer.contentsScale = max(backingScale, 1)
    }
}

/// The inline text editor. A plain `NSTextView` treats Return as a newline; this
/// subclass commits the edit on **⌘Return** (and keypad ⌘Enter) via `onCommit`,
/// leaving plain Return to insert a line break.
private final class InlineTextView: NSTextView {
    var onCommit: () -> Void = {}
    var onCancel: () -> Void = {}
    /// A caption field routes its keys through `ArrowCaptionEntry`: Return
    /// drops a line, ⌘Return commits, Esc abandons, and a letter always types
    /// even when it is a tool shortcut. A text block handles its own keys
    /// below, with the same Return and ⌘Return rule.
    var isCaptionField = false
    /// Drawn in the text color at reduced opacity while the field is empty
    /// (NSTextView has no placeholder of its own).
    var placeholder: String? {
        didSet { needsDisplay = true }
    }

    override func keyDown(with event: NSEvent) {
        if isCaptionField {
            // The caption field's keys are decided in PhotonzCore so the rule
            // (letters always type, even tool shortcuts) is tested there.
            let key: ArrowCaptionEntry.Key
            if event.keyCode == 36 || event.keyCode == 76 {
                key = .return(command: event.modifierFlags.contains(.command))
            } else if event.keyCode == 53 {
                key = .escape
            } else {
                key = .text(event.charactersIgnoringModifiers ?? "")
            }
            switch ArrowCaptionEntry.action(for: key) {
            case .commit: onCommit(); return
            case .cancel: onCancel(); return
            case .type: break
            }
        } else if (event.keyCode == 36 || event.keyCode == 76),
                  event.modifierFlags.contains(.command) {
            onCommit()
            return
        }
        super.keyDown(with: event)
    }

    /// ⌘Return is answered here, before AppKit offers it to the menu bar. No
    /// menu item carries it, so the menu would only have said no, and asking
    /// it means filling every menu (Services and Window included) to look:
    /// about 30 ms of the pass that finished a typed title on a video
    /// (`an-editing-session-walk`, 2026-10-16). Only while this field holds
    /// the keyboard, and only for ⌘ alone, so a chord with more keys held
    /// still reaches the menu first.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, window?.firstResponder === self,
           event.keyCode == 36 || event.keyCode == 76,
           event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command {
            if !isCaptionField || ArrowCaptionEntry.action(for: .return(command: true)) == .commit {
                onCommit()
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func didChangeText() {
        super.didChangeText()
        if placeholder != nil { needsDisplay = true }
    }

    /// A caption field lays its words out exactly at its inset. AppKit's own
    /// origin rounds the inset down to a whole view point, which put the draft
    /// and its caret up to a point left of where the committed chip draws them
    /// (1.4 document points at 67%, measured 2026-12-05), so the label slid on
    /// Return. The inset is already worked out to land on the committed words.
    override var textContainerOrigin: NSPoint {
        guard isCaptionField else { return super.textContainerOrigin }
        return NSPoint(x: textContainerInset.width, y: textContainerInset.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let placeholder, string.isEmpty, let font else { return }
        let color = (textColor ?? .white).withAlphaComponent(0.55)
        let origin = textContainerOrigin
        (placeholder as NSString).draw(
            at: NSPoint(x: origin.x + (textContainer?.lineFragmentPadding ?? 0), y: origin.y),
            withAttributes: [.font: font, .foregroundColor: color])
    }
}

// MARK: - What an open caption field is doing, for a walk to read

/// The numbers an open arrow caption field is laid out with, in DOCUMENT
/// points — the units a walk's clicks are written in.
///
/// Two bugs lived exactly here and neither shows in a picture: a caret that
/// sat at the bubble's left edge while the next letter landed in the middle,
/// and an outline that kept the shape it had when the field opened. A snapshot
/// cannot settle either, since the caret blinks and the outline is a dashed
/// line to be eyeballed against a bubble, so a walk reads them as numbers.
struct CaptionFieldGeometry {
    /// The arrow being captioned.
    let layerID: UUID
    /// What is in the field, newline and all.
    let draft: String
    /// Whether the draft is laid out centred (several lines) rather than
    /// running from the bubble's left inset (one line).
    let centred: Bool
    /// The bubble the draft is being typed inside.
    let bubble: CGRect
    /// Where AppKit will draw the insertion point: the rect the input system
    /// is told about, so it is the caret a person sees.
    let caret: CGRect?
    /// A whole line of the caption's face, to hold the caret's height against.
    /// A caret shorter than this is being cut off by something.
    let lineHeight: CGFloat
    /// Whether letters are selected (a re-edit opens with the label picked)
    /// rather than a bare caret waiting; `caret` is then the selection's box.
    var selecting = false
}

extension CanvasNSView {
    var playtestCaptionGeometry: CaptionFieldGeometry? {
        guard let editor = textEditor, let session = textSession,
              session.captionStyle != nil, let layerID = session.layerID,
              let viewport else { return nil }
        let zoom = max(viewport.zoom, 0.0001)
        func doc(_ rect: CGRect) -> CGRect {
            let origin = viewport.documentPoint(fromView: CGPoint(x: rect.minX, y: rect.minY))
            return CGRect(x: origin.x, y: origin.y,
                          width: rect.width / zoom, height: rect.height / zoom)
        }
        var caret: CGRect?
        let screenRect = editor.firstRect(forCharacterRange: editor.selectedRange(),
                                          actualRange: nil)
        if let window, screenRect.width.isFinite, screenRect.height.isFinite {
            caret = doc(convert(window.convertFromScreen(screenRect), from: nil))
        }
        var lineHeight: CGFloat = 0
        if let layout = editor.layoutManager, let font = editor.font {
            lineHeight = layout.defaultLineHeight(for: font) / zoom
        }
        // The BUBBLE is the pill on screen, which the field is allowed to be
        // taller than: a bare Return leaves an empty line for the caret to
        // wait on that the bubble does not grow for.
        return CaptionFieldGeometry(layerID: layerID, draft: editor.string,
                                    centred: editor.alignment == .center,
                                    bubble: captionDraftPillRect ?? doc(editor.frame),
                                    caret: caret, lineHeight: lineHeight,
                                    selecting: editor.selectedRange().length > 0)
    }

    /// Where the open bubble does not wear the look its arrow holds now, in
    /// words, or nil when it does. Each part is worked out the way the field
    /// itself is styled, from the arrow as the document holds it, and read
    /// back off what is on screen: the bubble's fill, edge and corner, the
    /// words' colour and face, and the bubble's size.
    var playtestCaptionLookMismatch: String? {
        guard let editor = textEditor, let session = textSession,
              session.captionStyle != nil, let layerID = session.layerID,
              let viewport, let pill = captionPill else { return "no arrow caption field is open" }
        guard let annotation = document?.canvasLayer(id: layerID)?.annotation else {
            return "the arrow being captioned is not in the document"
        }
        let zoom = viewport.zoom
        var wrong: [String] = []
        // The bubble: its picture against one drawn afresh from the arrow at
        // the bubble's own size, byte for byte.
        let chip = pill.chipSize ?? .zero
        let backing = window?.backingScaleFactor ?? 2
        let fresh = AnnotationRasterizer.captionPlate(CaptionPillView.plateLook(annotation), chipSize: chip,
                                                      scale: max(zoom, 0.0001) * max(backing, 1))?.image
        if let drawnPlate = pill.plate, let fresh {
            if !Self.samePixels(drawnPlate, fresh) {
                wrong.append("the bubble's picture is not the chip the arrow holds now "
                    + "(fill, edge or finish differ; the bubble is \(rounded(chip.width)) by \(rounded(chip.height)))")
            }
        } else {
            wrong.append("the bubble has no picture drawn")
        }
        func hex(_ color: CGColor?) -> String {
            guard let color, let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let c = color.converted(to: space, intent: .defaultIntent, options: nil),
                  let p = c.components, p.count >= 4 else { return "none" }
            return String(format: "#%02X%02X%02X@%.2f", Int((p[0] * 255).rounded()),
                          Int((p[1] * 255).rounded()), Int((p[2] * 255).rounded()), p[3])
        }
        let style = Self.captionDraftStyle(for: annotation)
        let rgba = RGBA(hex: style.colorHex) ?? RGBA(r: 1, g: 1, b: 1)
        let words = CGColor(srgbRed: rgba.r, green: rgba.g, blue: rgba.b, alpha: rgba.a)
        if hex(editor.textColor?.cgColor) != hex(words) {
            wrong.append("words \(hex(editor.textColor?.cgColor)) where the arrow says \(hex(words))")
        }
        let face = Self.draftFont(style, zoom: zoom)
        if let font = editor.font,
           font.fontName != face.fontName || abs(font.pointSize - face.pointSize) > 0.05 {
            wrong.append("face \(font.fontName) \(rounded(font.pointSize / zoom)) pt where the arrow says "
                + "\(face.fontName) \(rounded(face.pointSize / zoom)) pt")
        }
        if !CaptionMetrics.committedText(editor.string).isEmpty, let bubble = captionDraftPillRect {
            let size = CaptionMetrics.pillSize(for: editor.string, in: annotation)
            if abs(bubble.width - size.width) > 0.5 || abs(bubble.height - size.height) > 0.5 {
                wrong.append("bubble \(rounded(bubble.width)) by \(rounded(bubble.height)) where the "
                    + "arrow's look makes it \(rounded(size.width)) by \(rounded(size.height))")
            }
        }
        return wrong.isEmpty ? nil : wrong.joined(separator: "; ")
    }

    /// Whether two pictures are the same size and the same pixels.
    private static func samePixels(_ a: CGImage, _ b: CGImage) -> Bool {
        guard a.width == b.width, a.height == b.height,
              let da = a.dataProvider?.data, let db = b.dataProvider?.data,
              a.bytesPerRow == b.bytesPerRow else { return false }
        return (da as Data) == (db as Data)
    }

    /// The same, in the words a walk's log prints.
    var playtestCaptionFieldReport: String {
        guard let field = playtestCaptionGeometry else { return "no caption field" }
        let draft = field.draft.replacingOccurrences(of: "\n", with: "\\n")
        let caret = field.caret.map {
            // The interesting number: how far in from the bubble's left edge
            // the caret sits, against how wide the bubble is. A caret at 0
            // with the words about to land in the middle is the reported bug.
            "\(rounded($0.minX - field.bubble.minX)) in of \(rounded(field.bubble.width))"
                + ", tall \(rounded($0.height)) of a \(rounded(field.lineHeight)) line"
        } ?? "unknown"
        // The chip's front marker, which the caret and the hint must clear.
        let marker = document?.canvasLayer(id: field.layerID)?.annotation
            .flatMap { CaptionMetrics.markerBox(in: $0, pillSize: field.bubble.size) }
            .map { ", marker ends \(rounded($0.maxX)) in" } ?? ""
        return "draft \"\(draft)\" \(field.centred ? "centred" : "left"), "
            + "caret sits \(caret), bubble \(field.bubble.integral)\(marker)"
    }

    /// The box the blue selection outline is drawn round, in document points,
    /// or why there is no outline. A walk reads this beside `captionField` to
    /// prove the outline follows the bubble while a caption is being typed.
    var playtestOutlineReport: String {
        guard let box = playtestSelectionOutlineBox else { return playtestOutlineAbsence }
        return "\(box.integral)"
    }

    private func rounded(_ value: CGFloat) -> String {
        String(format: "%.1f", value)
    }
}

// MARK: - What an open typing field is doing, for a walk to read

/// The numbers the inline typing field is laid out with, in DOCUMENT points —
/// the units a walk's clicks are written in.
///
/// The one a picture cannot settle is `degrees`. The field is a thin blue
/// outline standing in for the words underneath it, so on a card turned a few
/// degrees a field sitting on the label and a field sitting beside it look much
/// the same, and an upright field over slanted words looks like a field.
struct TypingFieldGeometry {
    /// The layer being re-worded, or nil for a block being typed from nothing.
    let layerID: UUID?
    /// What is in the field.
    let draft: String
    /// The field's top left corner where a person sees it.
    let corner: CGPoint
    /// How far the field leans, in degrees clockwise on screen. Zero for
    /// everything that is not inside a card on a slant.
    let degrees: CGFloat
    /// The layer is also leaning or mirrored, which a rectangle cannot match:
    /// the field lands on the words and at the right angle, and that is all.
    let beyondATurn: Bool
    /// How big the field is, before it leans.
    let size: CGSize
}

extension CanvasNSView {
    var playtestTypingFieldGeometry: TypingFieldGeometry? {
        guard let editor = textEditor, let session = textSession,
              session.captionStyle == nil, let viewport else { return nil }
        let zoom = max(viewport.zoom, 0.0001)
        let corner = viewport.documentPoint(
            fromView: CGPoint(x: editor.frame.minX, y: editor.frame.minY))
        let overlay = document?.turnedOverlay(for: session.layerID, upright: session.origin)
        return TypingFieldGeometry(layerID: session.layerID, draft: editor.string,
                                   corner: corner, degrees: editor.frameRotation,
                                   beyondATurn: overlay?.beyondATurn ?? false,
                                   size: CGSize(width: editor.frame.width / zoom,
                                                height: editor.frame.height / zoom))
    }

    /// The same, in the words a walk's log prints.
    var playtestTypingFieldReport: String {
        guard let field = playtestTypingFieldGeometry else { return "no typing field" }
        return "draft \"\(field.draft)\" at (\(rounded(field.corner.x)), \(rounded(field.corner.y)))"
            + ", \(rounded(field.size.width)) by \(rounded(field.size.height))"
            + ", leaning \(rounded(field.degrees)) degrees"
            + (field.beyondATurn ? ", and the words also lean or are mirrored, which a field cannot"
               : "")
    }
}
