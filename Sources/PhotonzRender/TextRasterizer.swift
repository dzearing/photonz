import CoreGraphics
import CoreText
import Foundation
import PhotonzCore

/// Rasterizes `TextContent` into a transparent-background CGImage via CoreText.
/// No AppKit: fonts come from CTFontDescriptor matching, colors from the
/// model's hex strings.
public enum TextRasterizer {

    /// Slack `naturalSize` adds beyond the measured text so rounding and
    /// antialiased glyph edges never clip at the frame boundary. Drawing stays
    /// flush to the frame's top-left (insetting the draw path would make
    /// CoreText drop lines in frames a hair shorter than the line height).
    public static let frameInset: CGFloat = 2

    /// The minimum width (document points) a text block floors at, so a short
    /// caption isn't a sliver and so the live editor and committed frame agree on
    /// a sensible minimum. Shared by the canvas inline editor and `naturalSize`.
    /// It is the model's floor (`TextMeasurement.minimumWidth`), not a second
    /// number: the width you type into the inspector stops in the same place
    /// the width you drag does.
    public static let minimumTextWidth: CGFloat = TextMeasurement.minimumWidth

    /// Renders `text` word-wrapped inside `size` (the layer's box, in document
    /// points), sitting where its `alignment` and `verticalAlignment` say — top
    /// left for text that has never been given a place, which is every document
    /// written before those existed. A `borderWidth > 0` strokes the glyph
    /// OUTLINES in `borderColorHex` (a text outline), not a box — the layer's
    /// box border is suppressed for text.
    ///
    /// `scale` is how many pixels the result gets per document point, so the
    /// canvas can bake a label at the resolution the zoom is about to show it
    /// at and the words stay sharp instead of being blown up afterwards. It
    /// scales the drawing, never the type: the point size, the line breaks and
    /// the box the words sit in are identical at every scale, so a label does
    /// not shift or re-wrap when a sharper copy of it arrives.
    ///
    /// The overload below also takes a `placing`, for words in something that
    /// plays: the letters are then filled outlines at exactly the part of a
    /// pixel they land on (`SteadyType.swift`).
    public static func rasterize(_ text: TextContent, size: CGSize,
                                 borderWidth: CGFloat = 0,
                                 borderColorHex: String = "#000000",
                                 scale: CGFloat = 1) -> CGImage? {
        rasterize(text, size: size,
                  outlines: borderWidth > 0
                      ? [TextOutline(width: borderWidth, colorHex: borderColorHex)] : [],
                  scale: scale)
    }

    /// The box the words are laid out in, in the points of a picture
    /// `pixelHeight` pixels tall drawn at `scale`: exactly `size`, the box the
    /// words were measured for, with its top on the picture's top.
    ///
    /// The picture's pixels are `size` times `scale` rounded, so they cover a
    /// few hundredths of a point more or less than `size`. Laying the words
    /// out in the pixels instead narrowed the box at every scale that rounds
    /// down, and a line that just fits wrapped there, its last word falling
    /// below the box: a subtitle measured on one line lost "anytime." at 67%
    /// on a 2x screen. The top stays pinned so 100% draws as it always did.
    static func layoutBox(_ size: CGSize, pixelHeight: Int, scale: CGFloat) -> CGRect {
        CGRect(x: 0, y: CGFloat(pixelHeight) / scale - size.height,
               width: size.width, height: size.height)
    }

    /// One outline round the letters: how thick, and what colour.
    public struct TextOutline: Hashable, Sendable {
        public var width: CGFloat
        public var colorHex: String
        public init(width: CGFloat, colorHex: String) {
            self.width = width
            self.colorHex = colorHex
        }
    }

    /// The same words, with as many outlines round the letters as the layer's
    /// Effects list holds borders.
    ///
    /// A label's edge is a Border like every other layer's since the Outline
    /// row left Appearance (`OutlineRetirement.swift`), and a border is
    /// countable, so a label can wear a fat pale halo AND a thin dark line the
    /// way a box can. They are drawn widest first so the narrow one lands on
    /// top of the fat one, which is the order the list itself paints in.
    public static func rasterize(_ text: TextContent, size: CGSize,
                                 outlines: [TextOutline],
                                 scale: CGFloat = 1, placing: PixelPlacing? = nil) -> CGImage? {
        guard scale > 0, scale.isFinite else { return nil }
        // Words set along a curve are drawn a letter at a time, each on the
        // curve and turned to it (`TextOnPath.swift`).
        if text.onPath != nil {
            return rasterizeOnPath(text, size: size, outlines: outlines, scale: scale, placing: placing)
        }
        // Words that stay on one line give way here, before anything is laid
        // out, so everything below — the box, the alignment, the halo — is
        // working on the string that actually fits.
        let text = truncating(text, toFit: size.width)
        let width = placing?.width ?? Int((size.width * scale).rounded())
        let height = placing?.height ?? Int((size.height * scale).rounded())
        guard width >= 1, height >= 1 else { return nil }

        guard let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        // Everything below lays out in document points; the context turns them
        // into however many pixels `scale` asked for.
        if let placing { context.translateBy(x: placing.origin.x, y: placing.origin.y) }
        context.scaleBy(x: scale, y: scale)

        let box = placing != nil ? CGRect(origin: .zero, size: size)
            : layoutBox(size, pixelHeight: height, scale: scale)
        let path = CGPath(rect: laidOutBox(text, in: box), transform: nil)
        func draw(_ attributed: NSAttributedString) {
            let framesetter = CTFramesetterCreateWithAttributedString(attributed)
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)
            if let placing {
                SteadyType.draw(frame, base: path.boundingBox.origin, scale: scale,
                                snaps: placing.snapsLetters, in: context)
            } else {
                CTFrameDraw(frame, context)
            }
        }

        // A caption at a moment whose word does more than change colour
        // (`CaptionWordStyle.swift`) is drawn in its own pass.
        if let paint = text.wordPaint {
            // A word that grows and glows needs room under the last line, or
            // its descenders and its halo are cut off at the foot of the box.
            let room = paint.drawnAlone ? min(box.height * 0.25, text.fontSize * 0.3) : 0
            let raised = CGRect(x: box.minX, y: box.minY + room, width: box.width,
                                height: box.height - room)
            let path = CGPath(rect: laidOutBox(text, in: raised), transform: nil)
            drawMoment(text, paint: paint, outlines: outlines, path: path, box: box,
                       steadyScale: placing != nil ? scale : nil, snaps: placing?.snapsLetters ?? false, in: context)
            return context.makeImage()
        }

        // Outer border: draw fat border-colored glyphs underneath, then the
        // normal fill on top, so the stroke shows only OUTSIDE the letters —
        // it grows outward with the fill intact. (A single centered stroke
        // would eat into the glyphs.) The underlay stroke is doubled because a
        // centered stroke extends half its width outward.
        if text.fontSize > 0 {
            for outline in outlines.filter({ $0.width > 0 }).sorted(by: { $0.width > $1.width }) {
                var underlay = text
                underlay.colorHex = outline.colorHex
                draw(attributedString(underlay, borderWidth: outline.width * 2,
                                      borderColorHex: outline.colorHex))
            }
        }
        // A caption's plate goes under everything, hugging the lines
        // (`CaptionLook.swift`).
        if let plateHex = text.plateHex {
            drawPlate(for: text, hex: plateHex, laidOutIn: path, bounds: box, in: context)
        }
        // A ramp through the letters (`TextRamp.swift`). A caption's lit word
        // is one colour by definition, so lit words stay flat.
        if let ramp = text.fillPaint, text.highlight == nil {
            let frame = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(attributedString(text)),
                                                 CFRange(location: 0, length: 0), path, nil)
            drawRamped(frame, text: text, ramp: ramp, base: path.boundingBox.origin, in: context)
            return context.makeImage()
        }
        // Hollow letters (`KineticType.swift`): a line round each letter's
        // merged silhouette, in its own colour.
        if text.hollowPoints > 0, text.highlight == nil {
            let frame = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(attributedString(text)),
                                                 CFRange(location: 0, length: 0), path, nil)
            drawHollow(frame, text: text, base: path.boundingBox.origin, in: context)
            return context.makeImage()
        }
        draw(lit(attributedString(text), text))

        return context.makeImage()
    }

    /// One rounded plate behind all the lines, as wide as the widest of them
    /// plus a little air, the way the mock's caption box hugs its words.
    static func drawPlate(for text: TextContent, hex: String, laidOutIn path: CGPath,
                                  bounds box: CGRect, in context: CGContext, through limit: Int? = nil,
                                  including extra: CGRect? = nil,
                                  attributed: NSAttributedString? = nil) {
        guard let plate = plateBounds(for: text, laidOutIn: path, bounds: box, through: limit,
                                      including: extra, attributed: attributed) else { return }
        let paint = text.platePaint ?? Paint(hex: hex)
        let radius = min(text.fontSize * 0.28, plate.height / 2)
        let shape = CGPath(roundedRect: plate, cornerWidth: radius, cornerHeight: radius, transform: nil)
        context.saveGState()
        // The gradient painter aims a ramp in top-left space, which is how
        // the colour picker and the mock's `linear-gradient(120deg, …)` say
        // it; this context's y runs up, so the plate is turned over about
        // its own middle first. The rounded plate is the same shape either
        // way up.
        context.translateBy(x: 0, y: plate.midY * 2)
        context.scaleBy(x: 1, y: -1)
        GradientPainter.fill(path: shape, with: paint, in: context)
        context.restoreGState()
    }

    /// Where a caption's plate is drawn in a box of `size`, in document points
    /// with the origin top left, or nil when the words wear no plate. Laid out
    /// exactly as `rasterize` lays out the plain words, so the canvas can hang
    /// the Lower-third tag on the plate's corner (`CaptionGuides.swift`).
    ///
    /// The whole line's plate: a look that holds words back until they are
    /// said grows its plate from the same top left corner.
    public static func plateRect(_ text: TextContent, size: CGSize) -> CGRect? {
        guard text.plateHex != nil, size.width > 0, size.height > 0 else { return nil }
        let shown = truncating(text, toFit: size.width)
        let box = CGRect(origin: .zero, size: size)
        let path = CGPath(rect: laidOutBox(shown, in: box), transform: nil)
        guard let plate = plateBounds(for: shown, laidOutIn: path, bounds: box) else { return nil }
        // The rasterizer's context runs y up; the canvas runs it down.
        return CGRect(x: plate.minX, y: size.height - plate.maxY, width: plate.width, height: plate.height)
    }

    /// The plate's rect in the rasterizer's own context, y up: every line's
    /// inked width, plus a little air, kept inside the box.
    private static func plateBounds(for text: TextContent, laidOutIn path: CGPath, bounds box: CGRect,
                                    through limit: Int? = nil, including extra: CGRect? = nil,
                                    attributed: NSAttributedString? = nil) -> CGRect? {
        guard text.fontSize > 0, !text.string.isEmpty else { return nil }
        let frame = CTFramesetterCreateFrame(
            CTFramesetterCreateWithAttributedString(attributed ?? attributedString(text)),
            CFRange(location: 0, length: 0), path, nil)
        guard let lines = CTFrameGetLines(frame) as? [CTLine], !lines.isEmpty else { return nil }
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        let base = path.boundingBox.origin
        var union = CGRect.null
        for (line, origin) in zip(lines, origins) {
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            let full = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
            let width = full - CGFloat(CTLineGetTrailingWhitespaceWidth(line))
            guard width > 0 else { continue }
            // A centred or right-aligned line is pushed along by the frame; the
            // pen offset is how far, for the width it actually inks.
            let flush: CGFloat = switch text.alignment ?? .left {
            case .left: 0
            case .center: 0.5
            case .right: 1
            }
            let pen = CGFloat(CTLineGetPenOffsetForFlush(line, flush, Double(path.boundingBox.width)))
            var x = base.x + (text.alignment == nil || text.alignment == .left ? origin.x : pen)
            var inked = width
            // Only as far as the words drawn so far, where the rest wait.
            if let limit {
                let span = CTLineGetStringRange(line)
                guard limit > span.location else { continue }
                let to = min(limit, span.location + span.length)
                let x0 = CTLineGetOffsetForStringIndex(line, span.location, nil)
                let x1 = CTLineGetOffsetForStringIndex(line, to, nil)
                x = base.x + origin.x + x0
                inked = max(0, x1 - x0)
                guard inked > 0 else { continue }
            }
            let rect = CGRect(x: x, y: base.y + origin.y - descent, width: inked, height: ascent + descent)
            union = union.union(rect)
        }
        if let extra, !union.isNull { union = union.union(extra) }
        guard !union.isNull else { return nil }
        let plate = union.insetBy(dx: -plateAir(text), dy: -text.fontSize * 0.2)
            .intersection(box)
        return plate.isEmpty ? nil : plate
    }

    /// How far a caption's plate reaches past its words on either side.
    static func plateAir(_ text: TextContent) -> CGFloat { text.fontSize * 0.45 }

    /// The box a plated caption's words lay out in: a line hung off one edge
    /// (a lower third on the left) moves in by the plate's air, so the plate
    /// starts on the box's edge instead of being cut off by it. Centred words
    /// keep the whole box, so a centred caption draws exactly as it always has.
    private static func plateRoom(_ text: TextContent, in box: CGRect) -> CGRect {
        guard text.plateHex != nil, text.fontSize > 0 else { return box }
        let air = min(plateAir(text), box.width / 4)
        switch text.alignment ?? .left {
        case .left: return CGRect(x: box.minX + air, y: box.minY, width: box.width - air, height: box.height)
        case .right: return CGRect(x: box.minX, y: box.minY, width: box.width - air, height: box.height)
        case .center: return box
        }
    }

    // MARK: - A caption's words at a moment

    /// A caption drawn at one moment: the words either side of the one being
    /// said shaded as the look says, and the word itself drawn on its own on
    /// top, mid-motion, with its pill, glow, shadow, outline and underline.
    ///
    /// Everything is laid out once, exactly as the plain words are, so the
    /// word grows about where it already sits and the words around it never
    /// move.
    private static func drawMoment(_ text: TextContent, paint: CaptionWordPaint, outlines: [TextOutline],
                                   path: CGPath, box: CGRect, steadyScale: CGFloat?, snaps: Bool, in context: CGContext) {
        let length = (text.string as NSString).length
        let start = min(max(0, paint.word.location), length)
        let end = min(max(start, paint.word.location + paint.word.length), length)
        let word = NSRange(location: start, length: end - start)
        let said = NSRange(location: 0, length: start)
        let coming = NSRange(location: end, length: length - end)
        let lit = paint.colorHex.flatMap(RGBA.init(hex:))

        // A word bigger than its line would run into the words either side,
        // so the line opens up round it by as much as it has grown, the way
        // the social caption tools push the words apart.
        let still = word.length > 0 ? wordPlace(text, range: word, laidOutIn: path) : nil
        let room = paint.drawnAlone ? max(0, (paint.scale - 1) * (still?.rect.width ?? 0)) : 0
        func spaced(_ attributed: NSAttributedString) -> NSAttributedString {
            guard room > 0.5 else { return attributed }
            let mutable = NSMutableAttributedString(attributedString: attributed)
            let kern = NSAttributedString.Key(kCTKernAttributeName as String)
            // On top of the letter spacing the words are set with, not
            // instead of it.
            let tracked = text.trackingPoints
            if start > 0 {
                mutable.addAttribute(kern, value: tracked + room / 2, range: NSRange(location: start - 1, length: 1))
            }
            if end > start, end < length {
                mutable.addAttribute(kern, value: tracked + room / 2, range: NSRange(location: end - 1, length: 1))
            }
            return mutable
        }
        func draw(_ attributed: NSAttributedString) {
            let frame = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(spaced(attributed)),
                                                 CFRange(location: 0, length: 0), path, nil)
            if let steadyScale {
                // The word being said is drawn grown, under its own glow.
                SteadyType.draw(frame, base: path.boundingBox.origin,
                                scale: steadyScale * max(0.1, abs(context.ctm.a) / steadyScale),
                                // A word mid-pop is at another size every frame.
                                snaps: snaps && !paint.drawnAlone, grouped: paint.drawnAlone, in: context)
            } else {
                CTFrameDraw(frame, context)
            }
        }
        let ink = RGBA(hex: text.colorHex) ?? RGBA(r: 1, g: 1, b: 1)
        /// The words, shaded: `wordAlpha` for the word being said, the rest as
        /// the look says. `recolour` lights the word and karaoke's sung words.
        func shaded(_ attributed: NSAttributedString, fill: RGBA, stroke: RGBA?, wordAlpha: CGFloat,
                    recolour: Bool) -> NSAttributedString {
            let mutable = NSMutableAttributedString(attributedString: attributed)
            let sung = recolour && paint.said == .lit ? (lit ?? fill) : fill
            paintRange(mutable, said, fill: sung, stroke: stroke, alpha: paint.said.opacity)
            paintRange(mutable, coming, fill: fill, stroke: stroke, alpha: paint.coming.opacity)
            paintRange(mutable, word, fill: recolour ? (lit ?? fill) : fill, stroke: stroke, alpha: wordAlpha)
            return mutable
        }
        let restAlpha: CGFloat = paint.drawnAlone ? 0 : 1

        if text.fontSize > 0 {
            for outline in outlines.filter({ $0.width > 0 }).sorted(by: { $0.width > $1.width }) {
                var underlay = text
                underlay.colorHex = outline.colorHex
                let edge = RGBA(hex: outline.colorHex) ?? RGBA(r: 0, g: 0, b: 0)
                draw(shaded(attributedString(underlay, borderWidth: outline.width * 2,
                                             borderColorHex: outline.colorHex),
                            fill: edge, stroke: edge, wordAlpha: restAlpha, recolour: false))
            }
        }
        let place = word.length > 0
            ? wordPlace(text, range: word, laidOutIn: path, attributed: spaced(attributedString(text)),
                        trailing: end < length ? room / 2 : 0)
            : nil
        if let plateHex = text.plateHex {
            // Words still to come that are not drawn yet take no plate either,
            // and a word grown past its line takes the plate with it.
            var grown: CGRect?
            if let place, paint.drawnAlone, paint.scale > 1 {
                let rect = place.rect
                grown = rect.insetBy(dx: -rect.width * (paint.scale - 1) / 2,
                                     dy: -rect.height * (paint.scale - 1) / 2)
            }
            drawPlate(for: text, hex: plateHex, laidOutIn: path, bounds: box, in: context,
                      through: paint.coming == .hidden ? end : nil, including: grown,
                      attributed: spaced(attributedString(text)))
        }
        draw(shaded(attributedString(text), fill: ink, stroke: nil, wordAlpha: restAlpha, recolour: true))

        guard paint.drawnAlone, let place else { return }
        let font = text.fontSize
        // The word alone: everything else in the string drawn clear, so it
        // lands exactly where the line put it.
        func alone(_ attributed: NSAttributedString, fill: RGBA, stroke: RGBA?) -> NSAttributedString {
            let mutable = NSMutableAttributedString(attributedString: attributed)
            paintRange(mutable, said, fill: fill, stroke: stroke, alpha: 0)
            paintRange(mutable, coming, fill: fill, stroke: stroke, alpha: 0)
            paintRange(mutable, word, fill: fill, stroke: stroke, alpha: 1)
            return mutable
        }
        context.saveGState()
        context.translateBy(x: place.rect.midX, y: place.rect.midY)
        context.scaleBy(x: paint.scale, y: paint.scale)
        context.translateBy(x: -place.rect.midX, y: -place.rect.midY)

        if let pill = paint.pillHex.flatMap(RGBA.init(hex:)) {
            let shape = place.rect.insetBy(dx: -font * 0.24, dy: -font * 0.06)
            let radius = min(shape.height / 2, font * 0.32)
            context.setFillColor(CGColor(srgbRed: pill.r, green: pill.g, blue: pill.b, alpha: pill.a))
            context.addPath(CGPath(roundedRect: shape, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.fillPath()
        }
        let fill = alone(attributedString(text), fill: lit ?? ink, stroke: nil)
        if let glow = paint.glowHex.flatMap(RGBA.init(hex:)) {
            let color = CGColor(srgbRed: glow.r, green: glow.g, blue: glow.b, alpha: glow.a)
            context.saveGState()
            // A wide soft bloom and a tight bright core, the way a glow reads.
            context.setShadow(offset: .zero, blur: font * 0.6, color: color)
            draw(fill)
            context.setShadow(offset: .zero, blur: font * 0.22, color: color)
            draw(fill)
            context.restoreGState()
        }
        if paint.shadow {
            context.saveGState()
            context.setShadow(offset: CGSize(width: 0, height: -font * 0.08), blur: font * 0.14,
                              color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.85))
            draw(fill)
            context.restoreGState()
        }
        // The whole text's own outline goes round this word too, under the
        // word's own.
        for outline in outlines.filter({ $0.width > 0 }).sorted(by: { $0.width > $1.width }) {
            var underlay = text
            underlay.colorHex = outline.colorHex
            let edge = RGBA(hex: outline.colorHex) ?? RGBA(r: 0, g: 0, b: 0)
            draw(alone(attributedString(underlay, borderWidth: outline.width * 2,
                                        borderColorHex: outline.colorHex), fill: edge, stroke: edge))
        }
        if let strokeHex = paint.strokeHex {
            var underlay = text
            underlay.colorHex = strokeHex
            let edge = RGBA(hex: strokeHex) ?? RGBA(r: 0, g: 0, b: 0)
            draw(alone(attributedString(underlay, borderWidth: max(1, font * 0.07) * 2,
                                        borderColorHex: strokeHex), fill: edge, stroke: edge))
        }
        draw(fill)
        if let sweep = paint.underline, sweep > 0 {
            let bar = lit ?? ink
            let height = max(2, font * 0.09)
            let line = CGRect(x: place.rect.minX, y: place.baseline - font * 0.12 - height,
                              width: place.rect.width * min(1, sweep), height: height)
            context.setFillColor(CGColor(srgbRed: bar.r, green: bar.g, blue: bar.b, alpha: bar.a))
            context.addPath(CGPath(roundedRect: line, cornerWidth: height / 2, cornerHeight: height / 2,
                                   transform: nil))
            context.fillPath()
        }
        context.restoreGState()
    }

    /// Where a stretch of the words is drawn, in the context's own bottom-up
    /// points, and the baseline under it.
    private static func wordPlace(_ text: TextContent, range: NSRange, laidOutIn path: CGPath,
                                  attributed: NSAttributedString? = nil,
                                  trailing: CGFloat = 0) -> (rect: CGRect, baseline: CGFloat)? {
        let frame = CTFramesetterCreateFrame(
            CTFramesetterCreateWithAttributedString(attributed ?? attributedString(text)),
            CFRange(location: 0, length: 0), path, nil)
        guard let lines = CTFrameGetLines(frame) as? [CTLine], !lines.isEmpty else { return nil }
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        let base = path.boundingBox.origin
        var union = CGRect.null
        var baseline: CGFloat = 0
        for (line, origin) in zip(lines, origins) {
            let span = CTLineGetStringRange(line)
            let from = max(range.location, span.location)
            let to = min(range.location + range.length, span.location + span.length)
            guard to > from else { continue }
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            _ = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
            let x0 = CTLineGetOffsetForStringIndex(line, from, nil)
            let x1 = CTLineGetOffsetForStringIndex(line, to, nil)
            let y = base.y + origin.y
            if union.isNull { baseline = y }
            union = union.union(CGRect(x: base.x + origin.x + min(x0, x1), y: y - descent,
                                       width: abs(x1 - x0), height: ascent + descent))
        }
        // The room opened after the word is not part of it.
        guard !union.isNull else { return nil }
        union.size.width = max(0, union.width - trailing)
        return (union, baseline)
    }

    /// Draw a stretch of the words in `fill` (and its outline in `stroke`) at
    /// `alpha` of their own opacity.
    private static func paintRange(_ string: NSMutableAttributedString, _ range: NSRange, fill: RGBA,
                                   stroke: RGBA?, alpha: CGFloat) {
        guard range.length > 0 else { return }
        string.addAttribute(NSAttributedString.Key(kCTForegroundColorAttributeName as String),
                            value: CGColor(srgbRed: fill.r, green: fill.g, blue: fill.b, alpha: fill.a * alpha),
                            range: range)
        if let stroke {
            string.addAttribute(NSAttributedString.Key(kCTStrokeColorAttributeName as String),
                                value: CGColor(srgbRed: stroke.r, green: stroke.g, blue: stroke.b,
                                               alpha: stroke.a * alpha),
                                range: range)
        }
    }

    /// The words with the lit stretch drawn in its own colour. A stretch that
    /// runs past the words (a line retyped shorter) is cut to them.
    static func lit(_ attributed: NSAttributedString, _ text: TextContent) -> NSAttributedString {
        guard let highlight = text.highlight, let rgba = RGBA(hex: highlight.colorHex) else { return attributed }
        let length = attributed.length
        let start = min(max(0, highlight.location), length)
        let end = min(max(start, highlight.location + highlight.length), length)
        guard end > start else { return attributed }
        let mutable = NSMutableAttributedString(attributedString: attributed)
        mutable.addAttribute(NSAttributedString.Key(kCTForegroundColorAttributeName as String),
                             value: CGColor(srgbRed: rgba.r, green: rgba.g, blue: rgba.b, alpha: rgba.a),
                             range: NSRange(location: start, length: end - start))
        return mutable
    }

    /// The words as ONE outline, in the layer's own top-left coordinates.
    ///
    /// What SVG export writes instead of a `<text>` element: a `<text>` renders
    /// in whatever face the machine opening the file happens to have, so an
    /// icon handed to somebody without the font comes out wrong, and an outline
    /// looks the same everywhere (`docs/design/svg-export.md`).
    ///
    /// Laid out through exactly the same framesetter the rasterizer draws
    /// with — the same truncation, the same box, the same alignment — so the
    /// letters land where the canvas puts them. CoreText lays out with y
    /// running up the box and the document counts y from the top, so every
    /// glyph is flipped about the box on the way out.
    public static func outlinePath(_ text: TextContent, size: CGSize) -> CGPath? {
        guard size.width > 0, size.height > 0, text.fontSize > 0 else { return nil }
        let text = truncating(text, toFit: size.width)
        let box = CGRect(origin: .zero, size: size)
        let frame = CTFramesetterCreateFrame(
            CTFramesetterCreateWithAttributedString(attributedString(text)),
            CFRange(location: 0, length: 0),
            CGPath(rect: laidOutBox(text, in: box), transform: nil), nil)
        guard let lines = CTFrameGetLines(frame) as? [CTLine], !lines.isEmpty else { return nil }
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)

        let outline = CGMutablePath()
        for (line, lineOrigin) in zip(lines, origins) {
            guard let runs = CTLineGetGlyphRuns(line) as? [CTRun] else { continue }
            for run in runs {
                let attributes = CTRunGetAttributes(run) as NSDictionary
                guard let font = attributes[kCTFontAttributeName as String] else { continue }
                let ctFont = font as! CTFont
                let count = CTRunGetGlyphCount(run)
                guard count > 0 else { continue }
                var glyphs = [CGGlyph](repeating: 0, count: count)
                var positions = [CGPoint](repeating: .zero, count: count)
                CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
                CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
                for index in 0..<count {
                    guard let glyph = CTFontCreatePathForGlyph(ctFont, glyphs[index], nil)
                    else { continue }
                    let x = lineOrigin.x + positions[index].x
                    let y = lineOrigin.y + positions[index].y
                    let place = CGAffineTransform(a: 1, b: 0, c: 0, d: -1,
                                                  tx: x, ty: size.height - y)
                    outline.addPath(glyph, transform: place)
                }
            }
        }
        return outline.isEmpty ? nil : outline
    }

    /// Where each word of `text` is drawn in a box of `size`: one rect per run
    /// of non-space characters, in document points with the origin top left,
    /// or nil for a word that was cut off. A word broken across two lines is
    /// the union of both pieces.
    ///
    /// Laid out exactly as `rasterize` lays it out — the same truncation, box
    /// and alignment — so a double click on a word of a caption lands on the
    /// word the picture shows there.
    public static func wordRects(_ text: TextContent, size: CGSize) -> [CGRect?] {
        let spans = CaptionActiveWord.tokenSpans(in: text.string)
        guard size.width > 0, size.height > 0, text.fontSize > 0, !spans.isEmpty else {
            return spans.map { _ in nil }
        }
        let shown = truncating(text, toFit: size.width)
        let path = CGPath(rect: laidOutBox(shown, in: CGRect(origin: .zero, size: size)), transform: nil)
        let frame = CTFramesetterCreateFrame(
            CTFramesetterCreateWithAttributedString(attributedString(shown)),
            CFRange(location: 0, length: 0), path, nil)
        guard let lines = CTFrameGetLines(frame) as? [CTLine], !lines.isEmpty else {
            return spans.map { _ in nil }
        }
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        let base = path.boundingBox.origin
        let visible = shown.string == text.string ? (text.string as NSString).length
            : max(0, (shown.string as NSString).length - 1)
        return spans.map { span in
            let start = span.location
            let end = min(span.location + span.length, visible)
            guard end > start else { return nil }
            var union = CGRect.null
            for (line, origin) in zip(lines, origins) {
                let range = CTLineGetStringRange(line)
                let from = max(start, range.location), to = min(end, range.location + range.length)
                guard to > from else { continue }
                var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
                _ = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
                let x0 = CTLineGetOffsetForStringIndex(line, from, nil)
                let x1 = CTLineGetOffsetForStringIndex(line, to, nil)
                let top = size.height - (base.y + origin.y + ascent)
                union = union.union(CGRect(x: base.x + origin.x + min(x0, x1), y: top,
                                           width: abs(x1 - x0), height: ascent + descent))
            }
            return union.isNull ? nil : union
        }
    }

    /// The part of `box` the lines are laid out in, so text that does not fill
    /// its box sits where `verticalAlignment` says.
    ///
    /// CoreText fills a frame from its TOP edge down, so "top" is the whole box
    /// — byte for byte what this drew before alignment existed — and the other
    /// two shrink the box to the height the lines actually need and slide it.
    /// Text that needs at least the box it has keeps the whole box: a rect even
    /// a hair short makes CoreText drop the last line, and losing a word is
    /// worse than a line of text hugging the top of a box too small for it.
    static func laidOutBox(_ text: TextContent, in box: CGRect) -> CGRect {
        let box = alignedWidth(text, in: plateRoom(text, in: box))
        // Lines set tighter than their face reach past their own boxes, and
        // the box keeps that much room above the first and below the last
        // (`lineOverhang`), so the lines are laid out inside it.
        let over = lineOverhang(text)
        // `TextBlockMetrics` owns how far down the lines sit, so the field you
        // type a label in can offset its draft by exactly the same amount.
        let inset = TextBlockMetrics.topInset(for: text, in: box.size)
        guard inset > 0 else {
            guard over > 0 else { return box }
            return CGRect(x: box.minX, y: box.minY + over, width: box.width,
                          height: max(1, box.height - over * 2))
        }
        let needed = TextBlockMetrics.laidOutHeight(text, width: box.width)
        return CGRect(x: box.minX, y: box.maxY - inset - needed + over, width: box.width,
                      height: max(1, needed - over * 2))
    }

    /// How far a line's letters can reach past the line, above and below,
    /// where the line spacing is tighter than the face's own: nothing for
    /// words in their face's spacing. CoreText shares the squeeze out above
    /// and below the baseline, as CSS does, so each side gets half, and a
    /// point more for the rounding.
    ///
    /// The tallest face in the words decides it: a word set apart bigger
    /// (`KineticType.swift`) reaches further past its line than the rest, and
    /// a box that kept room only for the base size made CoreText drop that
    /// word's whole line ("On your\nPC." with "PC." 1.3 times the size drew
    /// "On your" alone).
    public static func lineOverhang(_ text: TextContent, font: CTFont? = nil) -> CGFloat {
        guard let multiple = text.lineHeight, text.fontSize > 0 else { return 0 }
        let font = font ?? self.font(for: text)
        var natural = CTFontGetAscent(font) + CTFontGetDescent(font)
        for run in text.runsFittingTheWords where run.sizeScale != nil || run.fontName != nil {
            var face = text
            if let name = run.fontName { face.fontName = name }
            if let weight = run.weightValue { face.weightValue = weight }
            if let scale = run.sizeScale { face.fontSize = text.fontSize * CGFloat(scale) }
            let runFont = self.font(for: face)
            natural = max(natural, CTFontGetAscent(runFont) + CTFontGetDescent(runFont))
        }
        let squeeze = natural - multiple * text.fontSize
        return squeeze > 0 ? ceil(squeeze / 2) + 1 : 0
    }

    /// `text` cut down to what fits `width`, with an ellipsis where the rest
    /// was — the answer a bar title gives when it is longer than the bar has
    /// room for.
    ///
    /// Only words told to stay on one line are ever cut: everything else wraps,
    /// and cutting a paragraph short would lose words nobody asked to lose. A
    /// string that already fits comes straight back, unchanged, so a label with
    /// room to spare is byte for byte what it was before any of this existed.
    ///
    /// The cut lands on a cluster boundary rather than a byte one, so an emoji
    /// or an accented letter is never split down the middle, and any spaces
    /// left dangling before the ellipsis go with it.
    static func truncating(_ text: TextContent, toFit width: CGFloat) -> TextContent {
        guard text.staysOnOneLine == true, !text.string.isEmpty else { return text }
        // The words lay out in the width they were measured against, which is
        // the box less the inset it carries on each side.
        let room = max(1, width - frameInset * 2)
        guard naturalSize(text).width - frameInset * 2 > room + truncationSlack
        else { return text }
        var token = text
        token.string = ellipsis
        let tokenWidth = CTLineGetTypographicBounds(
            CTLineCreateWithAttributedString(attributedString(token)), nil, nil, nil)
        let typesetter = CTTypesetterCreateWithAttributedString(attributedString(text))
        let fits = CTTypesetterSuggestClusterBreak(typesetter, 0, max(1, room - tokenWidth))
        let string = text.string as NSString
        let head = string.substring(to: min(max(0, fits), string.length))
        var out = text
        out.string = head.trimmingCharacters(in: .whitespacesAndNewlines) + ellipsis
        return out
    }

    /// How much narrower than its words a box may be before they are cut.
    ///
    /// A hairsbreadth, and it is here because a box is MEASURED in document
    /// points and DRAWN through a zoom. A label whose box was measured for its
    /// own words is exactly as wide as they are, the canvas states that box in
    /// output pixels, and the rasterizer divides it back: `w * zoom / zoom` is
    /// not always `w` in binary floating point, so at some zooms the box
    /// arrives one ulp short of the words it was measured for. One ulp used to
    /// cost three characters and an ellipsis — a label read out of a screenshot
    /// came back "Show in menu b…" on the canvas at 151% and read whole at
    /// 150%.
    ///
    /// A hundredth of a point is far more than any round trip can lose and far
    /// less than anybody can see, so a box that really is too narrow is still
    /// cut exactly as it was.
    static let truncationSlack: CGFloat = 0.01

    /// What stands in for the words that did not fit. One character, not three
    /// dots, so it is one glyph wide and reads as a cut rather than a pause.
    private static let ellipsis = "…"

    /// The same box, as wide as the words were MEASURED to fit in.
    ///
    /// A text box carries `frameInset` on each side beyond the ink, which is
    /// what `naturalSize` adds and what every box a person sees has taken back
    /// off again. Words drawn from the left never touch it, so laying them out
    /// in the whole box was free. Centred words are not: half of that slack
    /// lands on their left and they sit two points right of the middle of the
    /// box they are centred in, which is the kind of wrongness nobody can name
    /// and everybody can see. So they line up in the width they were measured
    /// against — `naturalSize`'s own constraint — instead.
    private static func alignedWidth(_ text: TextContent, in box: CGRect) -> CGRect {
        guard text.usedAlignment != .left else { return box }
        return CGRect(x: box.minX, y: box.minY,
                      width: max(1, box.width - frameInset * 2), height: box.height)
    }

    /// The attributed string a piece of content lays out as: the ONE place the
    /// face, color and alignment get stamped on, so everything that measures
    /// text measures the string that actually gets drawn.
    static func measuringString(_ text: TextContent) -> NSAttributedString {
        attributedString(text)
    }

    /// The size a frame must be for `text` to lay out without wrapping beyond
    /// `maxWidth` or clipping (the result includes `frameInset` on all sides).
    /// An empty string still measures one line tall so the inline editor has a
    /// caret-height frame before any typing.
    public static func naturalSize(_ text: TextContent,
                                   maxWidth: CGFloat = .greatestFiniteMagnitude,
                                   minWidth: CGFloat = 0) -> CGSize {
        // Words that stay on one line have nothing to wrap at, so the room
        // they are measured against says nothing about how big they are. Same
        // answer `TextMeasurement` gives, which is the point: the model and
        // the drawing must not disagree about how tall a title is.
        let maxWidth = text.staysOnOneLine == true ? CGFloat.greatestFiniteMagnitude : maxWidth
        let font = font(for: text)
        // A line spacing set by hand is the line's height; otherwise the
        // face's own.
        let lineHeight = text.lineHeight.map { $0 * text.fontSize }
            ?? CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font)
        // Room for letters reaching past lines set tighter than their face.
        let over = lineOverhang(text, font: font) * 2
        // The floor applies to the whole frame width, but never exceeds maxWidth
        // (a deliberately-narrow wrap width wins over the default minimum).
        let floor = maxWidth.isFinite ? min(minWidth, maxWidth) : minWidth
        guard !text.string.isEmpty else {
            return CGSize(width: max(ceil(text.fontSize / 2) + frameInset * 2, floor),
                          height: ceil(lineHeight) + over + frameInset * 2)
        }
        let framesetter = CTFramesetterCreateWithAttributedString(attributedString(text, font: font))
        let constraint = maxWidth.isFinite ? max(maxWidth - frameInset * 2, 1) : .greatestFiniteMagnitude
        let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter, CFRange(location: 0, length: 0), nil,
            CGSize(width: constraint, height: .greatestFiniteMagnitude), nil)
        let wordsHeight = laidOutLinesHeight(text, framesetter: framesetter, suggested: suggested,
                                             width: maxWidth.isFinite ? constraint : ceil(suggested.width) + 1)
        return CGSize(width: max(ceil(suggested.width) + frameInset * 2, floor),
                      height: max(wordsHeight, ceil(lineHeight)) + over + frameInset * 2)
    }

    /// How tall the lines of `text` are, laid out `width` wide: CoreText's own
    /// suggestion, except where a word set apart in a bigger size or another
    /// face sits on lines set to a height by hand. There the suggestion comes
    /// up short (a 1.3 times "PC." under "On your" at 0.9 needed 239 points
    /// where it said 230: the bigger word's line sits further down than the
    /// line height says) and a frame that size drops the whole line. So those
    /// lines are laid out for real in a tall frame and measured from the top
    /// to the last line's foot. Everything else keeps the suggestion, to the
    /// point.
    static func laidOutLinesHeight(_ text: TextContent, framesetter: CTFramesetter,
                                   suggested: CGSize, width: CGFloat) -> CGFloat {
        let said = ceil(suggested.height)
        guard text.lineHeight != nil,
              text.runsFittingTheWords.contains(where: { $0.sizeScale != nil || $0.fontName != nil })
        else { return said }
        let tall: CGFloat = 100_000
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0),
                                             CGPath(rect: CGRect(x: 0, y: 0, width: max(width, 1), height: tall),
                                                    transform: nil), nil)
        guard let lines = CTFrameGetLines(frame) as? [CTLine], let last = lines.last else { return said }
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        guard let foot = origins.last else { return said }
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        _ = CTLineGetTypographicBounds(last, &ascent, &descent, &leading)
        // One point over, as a frame rounds differently from a measurement.
        return max(said, ceil(tall - foot.y + max(descent, 0)) + 1)
    }

    /// How far the ink of a single line sits from the middle of the box
    /// `naturalSize` measures for it, in document points. Positive is to the
    /// right; an empty or multi-line string is nothing to centre and reports 0.
    ///
    /// Anything that centres words by centring that box needs this. The box is
    /// the measured advance width rounded UP and widened by `frameInset` on
    /// each side, and left-aligned glyphs are drawn flush to its left edge, so
    /// every point of that slack lands on their right and the ink sits about
    /// two points left of the middle. That is the error nobody can name and
    /// everybody can see in a badge, so a pill slides its glyphs back by this
    /// and centres what a person actually looks at.
    public static func inkOffset(_ text: TextContent) -> CGFloat {
        guard !text.string.isEmpty else { return 0 }
        // More than one line: each line sits differently, so there is no single
        // ink to centre — but the LINES are laid out in the measured width
        // (`alignedWidth` takes the frame inset back off), so centred rows come
        // out one inset left of the middle of the box. Say so, and a pill that
        // centres this box puts the rows in its middle. Rows that are not
        // centred are drawn from the left edge and have nothing to correct.
        if text.string.contains(where: \.isNewline) {
            return text.usedAlignment == .center ? -frameInset : 0
        }
        let line = CTLineCreateWithAttributedString(measuringString(text))
        let ink = CTLineGetImageBounds(line, nil)
        guard ink.width > 0, ink.width.isFinite, ink.midX.isFinite else { return 0 }
        return ink.midX - naturalSize(text).width / 2
    }

    /// How far a single line's ink sits from the middle of the box
    /// `naturalSize` measures for it, across and down, in document points
    /// (positive is right and down): across, the ink of the words; down, the
    /// band from a capital's top to the line it stands on, so "Placeholder"
    /// and "Button" sit at one height and a descender never lifts a word.
    /// Read off the words as they are drawn, so it is right for whatever face
    /// and size they are set in. Empty, many-line and curved words report
    /// zero: there is no one ink to centre.
    ///
    /// Anything that centres words in a shape by centring their box needs
    /// this: a badge's "3" sat 1.5 left of and 2 above its circle's middle,
    /// a button's label 2.5 left and 1.5 up (the eval, 2026-11-02).
    public static func inkCentreOffset(_ text: TextContent) -> CGVector {
        guard !text.string.isEmpty, !text.string.contains(where: \.isNewline), text.onPath == nil else { return .zero }
        var plain = TextContent(string: text.string, fontName: text.fontName, fontSize: text.fontSize,
                                colorHex: "#000000", weight: text.weight)
        plain.lineHeight = text.lineHeight
        plain.tracking = text.tracking
        plain.alignment = text.alignment
        let scale: CGFloat = 4
        let box = naturalSize(plain)
        guard let words = rasterize(plain, size: box, scale: scale).flatMap({ inkRows($0, scale: scale) }) else { return .zero }
        var capital = plain
        capital.string = "H"
        let capitalBox = naturalSize(capital)
        guard let band = rasterize(capital, size: capitalBox, scale: scale).flatMap({ inkRows($0, scale: scale) }) else {
            return .zero
        }
        return CGVector(dx: words.midX - box.width / 2, dy: band.midY - capitalBox.height / 2)
    }

    /// The box round a drawing's ink, in points from its top left.
    private static func inkRows(_ image: CGImage, scale: CGFloat) -> CGRect? {
        let width = image.width, height = image.height
        var data = [UInt8](repeating: 0, count: width * height * 4)
        let drawn: Bool = data.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        var minX = Int.max, maxX = -1, minY = Int.max, maxY = -1
        for y in 0..<height {
            for x in 0..<width where data[(y * width + x) * 4 + 3] > 127 {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= 0 else { return nil }
        return CGRect(x: CGFloat(minX) / scale, y: CGFloat(minY) / scale,
                      width: CGFloat(maxX - minX + 1) / scale, height: CGFloat(maxY - minY + 1) / scale)
    }

    /// The document-size face `text` is set in, as a descriptor.
    ///
    /// The inline editor builds its draft font from this with a scale transform
    /// for the zoom, rather than asking for the zoomed point size: SF spaces
    /// letters by point size, so a draft set at (size x zoom) is a few percent
    /// off the box the renderer bakes at the document size. Going through the
    /// descriptor also carries the WEIGHT across — asking AppKit for the
    /// resolved system face by PostScript name (".SFNS-Regular") returns
    /// nothing at all, which used to drop a bold label back to regular for as
    /// long as you were typing it.
    public static func faceDescriptor(for text: TextContent) -> CTFontDescriptor {
        CTFontCopyFontDescriptor(font(for: text))
    }

    /// The CTFont for a piece of content. Descriptor matching with a weight
    /// trait alone doesn't reliably pick a heavier face, so this enumerates the
    /// family's upright faces and takes the one whose weight is closest to the
    /// model's `TextWeight`.
    ///
    /// Enumerating a family's faces (`CTFontDescriptorCreateMatchingFontDescriptors`)
    /// round-trips to the font daemon (`fontd`) over XPC — expensive, and under
    /// parallel load the synchronous reply can deadlock. The chosen face depends
    /// only on (family, weight), never on point size, so we memoize the resolved
    /// descriptor per `FontFaceKey` and apply the size fresh on every call. That
    /// collapses repeated/concurrent lookups to a single XPC hit per family+weight.
    public static func font(for text: TextContent) -> CTFont {
        // A weight past the four named ones (`KineticType.swift`) is its own
        // face: black, light, or a number between.
        let trait = text.weightValue.map(TextWeight.fontWeightTrait(css:)) ?? text.weight.fontWeightTrait
        // A width dial (`KineticType.swift`), to the quarter percent a key
        // turns it in.
        let stretch = text.stretch.map { (TextContent.clampedStretch($0) * 4).rounded() / 4 }
        let key = FontFaceKey(fontName: text.fontName, trait: trait, stretch: stretch)
        let descriptor: CTFontDescriptor?
        if let cached = faceCache.resolved(key) {
            descriptor = cached
        } else {
            descriptor = resolveDescriptor(fontName: text.fontName, trait: trait).map { face in
                stretch.map { widened(face, to: $0) } ?? face
            }
            faceCache.store(key, descriptor)
        }
        if let descriptor {
            return CTFontCreateWithFontDescriptor(descriptor, text.fontSize, nil)
        }
        // Unknown family: name lookup, with the symbolic bold flag as the only
        // weight lever left.
        let target = trait
        let font = CTFontCreateWithName(text.fontName as CFString, text.fontSize, nil)
        if target >= TextWeight.semibold.fontWeightTrait,
           let bold = CTFontCreateCopyWithSymbolicTraits(font, text.fontSize, nil, .traitBold, .traitBold) {
            return bold
        }
        return font
    }

    /// Resolve a font name to a face descriptor. The system display faces
    /// ("SF Pro"/"SF Mono") aren't matchable by family name — `CTFontCreateWithName`
    /// silently returns Helvetica for them — so build them from the UI font and
    /// stamp the requested weight. Everything else goes through family matching.
    private static func resolveDescriptor(fontName: String, trait: CGFloat) -> CTFontDescriptor? {
        if fontName == newYork { return newYorkFace(target: trait) }
        if let uiType = systemUIFontType(for: fontName) {
            guard let base = CTFontCreateUIFontForLanguage(uiType, 0, nil) else { return nil }
            let descriptor = CTFontCopyFontDescriptor(base)
            return CTFontDescriptorCreateCopyWithAttributes(
                descriptor,
                [kCTFontTraitsAttribute: [kCTFontWeightTrait: trait]] as CFDictionary)
        }
        return bestFaceDescriptor(fontName: fontName, target: trait)
    }

    /// The variable-font axis for how wide letters are drawn.
    private static let widthAxis = NSNumber(value: 0x7764_7468)   // 'wdth'

    /// `face` drawn `percent` as wide as its own, where it has a width dial;
    /// a face without one comes back as it is. Turning the dial keeps the
    /// weight the face was chosen at.
    private static func widened(_ face: CTFontDescriptor, to percent: Double) -> CTFontDescriptor {
        let font = CTFontCreateWithFontDescriptor(face, 12, nil)
        guard let axes = CTFontCopyVariationAxes(font) as? [[String: Any]],
              let axis = axes.first(where: {
                  ($0[kCTFontVariationAxisIdentifierKey as String] as? NSNumber) == widthAxis
              }) else { return face }
        let low = (axis[kCTFontVariationAxisMinimumValueKey as String] as? NSNumber)?.doubleValue ?? percent
        let high = (axis[kCTFontVariationAxisMaximumValueKey as String] as? NSNumber)?.doubleValue ?? percent
        return CTFontDescriptorCreateCopyWithVariation(face, widthAxis, CGFloat(min(max(percent, low), high)))
    }

    /// The CoreText UI-font type backing a system display name, or nil for a
    /// normal installed family.
    private static func systemUIFontType(for name: String) -> CTFontUIFontType? {
        switch name {
        case "SF Pro": return .system
        case "SF Mono": return .userFixedPitch
        default: return nil
        }
    }

    /// The system serif's family name, as the Font menu offers it.
    static let newYork = "New York"

    /// Where the system keeps New York. It is a hidden system family (its
    /// faces are named ".New York"), so no lookup by family name finds it and
    /// a name lookup quietly hands back Helvetica; its own file is the one
    /// door CoreText has to it.
    private static let newYorkFile = URL(fileURLWithPath: "/System/Library/Fonts/NewYork.ttf")

    /// The New York face closest to `target` in weight. The file also holds
    /// graded copies of each weight (a darker ink at the same width, which
    /// carry a GRAD axis); those are left out, so Medium is Medium.
    private static func newYorkFace(target: CGFloat) -> CTFontDescriptor? {
        guard let faces = CTFontManagerCreateFontDescriptorsFromURL(newYorkFile as CFURL) as? [CTFontDescriptor]
        else { return nil }
        let grade = NSNumber(value: 0x4752_4144)   // 'GRAD'
        var best: (descriptor: CTFontDescriptor, distance: CGFloat)?
        for face in faces {
            let axes = CTFontDescriptorCopyAttribute(face, kCTFontVariationAttribute) as? [NSNumber: NSNumber]
            guard axes?[grade] == nil else { continue }
            let traits = CTFontDescriptorCopyAttribute(face, kCTFontTraitsAttribute) as? [String: Any]
            let weight = (traits?[kCTFontWeightTrait as String] as? NSNumber).map { CGFloat($0.doubleValue) } ?? 0
            let distance = abs(weight - target)
            if distance < (best?.distance ?? .infinity) { best = (face, distance) }
        }
        return best?.descriptor
    }

    /// The upright face in `fontName`'s family whose weight is closest to
    /// `target`, or nil when the family isn't installed (caller falls back to a
    /// plain name lookup). This is the only path that touches `fontd`.
    private static func bestFaceDescriptor(fontName: String, target: CGFloat) -> CTFontDescriptor? {
        let family = CTFontDescriptorCreateWithAttributes(
            [kCTFontFamilyNameAttribute: fontName] as CFDictionary)
        let mandatory = Set([kCTFontFamilyNameAttribute as String]) as CFSet
        guard let faces = CTFontDescriptorCreateMatchingFontDescriptors(family, mandatory) as? [CTFontDescriptor] else {
            return nil
        }
        var best: (descriptor: CTFontDescriptor, distance: CGFloat)?
        for face in faces {
            guard let traits = CTFontDescriptorCopyAttribute(face, kCTFontTraitsAttribute) as? [String: Any] else { continue }
            let symbolic = (traits[kCTFontSymbolicTrait as String] as? NSNumber)?.uint32Value ?? 0
            guard symbolic & CTFontSymbolicTraits.traitItalic.rawValue == 0 else { continue }
            let weight = (traits[kCTFontWeightTrait as String] as? NSNumber).map { CGFloat($0.doubleValue) } ?? 0
            let distance = abs(weight - target)
            if distance < (best?.distance ?? .infinity) {
                best = (face, distance)
            }
        }
        return best?.descriptor
    }

    private struct FontFaceKey: Hashable {
        let fontName: String
        let trait: CGFloat
        var stretch: Double?
    }

    /// How many faces are remembered before the memory starts over: a weight
    /// or a width keyed over a reel asks for a new face on every frame, and
    /// each is cheap to find again.
    static let rememberedFaceLimit = 512

    /// How many faces are remembered now.
    static var rememberedFaceCount: Int { faceCache.count }

    /// A resolved (family, weight) → face descriptor cache. CTFontDescriptor is
    /// immutable and thread-safe, and every access here is serialized by `lock`,
    /// so the unchecked-Sendable box is safe under Swift 6 strict concurrency.
    /// A stored `nil` value records a known miss (family not installed) so the
    /// fallback path isn't re-derived either.
    private final class FontFaceCache: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [FontFaceKey: CTFontDescriptor?] = [:]

        /// `.some(value)` = resolved (value may be nil for a known miss);
        /// `nil` = not yet resolved.
        func resolved(_ key: FontFaceKey) -> CTFontDescriptor?? {
            lock.lock(); defer { lock.unlock() }
            return entries[key]
        }

        func store(_ key: FontFaceKey, _ value: CTFontDescriptor?) {
            lock.lock(); defer { lock.unlock() }
            if entries.count >= TextRasterizer.rememberedFaceLimit { entries.removeAll(keepingCapacity: true) }
            entries[key] = value
        }

        var count: Int {
            lock.lock(); defer { lock.unlock() }
            return entries.count
        }
    }

    private static let faceCache = FontFaceCache()

    static func attributedString(_ text: TextContent, font: CTFont? = nil,
                                         borderWidth: CGFloat = 0,
                                         borderColorHex: String = "#000000") -> NSAttributedString {
        let rgba = RGBA(hex: text.colorHex) ?? RGBA(r: 1, g: 1, b: 1)
        let color = CGColor(srgbRed: rgba.r, green: rgba.g, blue: rgba.b, alpha: rgba.a)
        var attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font ?? self.font(for: text),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]
        // Where the words sit across the box, and how tall each line is. Left
        // and the face's own spacing are CoreText's defaults, so text that has
        // set neither carries no paragraph style at all and lays out exactly
        // as it did before either existed.
        let alignment = text.alignment.flatMap { $0 == .left ? nil : $0 }
        let lineHeight = text.lineHeight.map { $0 * text.fontSize }
        if alignment != nil || lineHeight != nil,
           let paragraph = paragraphStyle(alignment, lineHeight: lineHeight) {
            attrs[NSAttributedString.Key(kCTParagraphStyleAttributeName as String)] = paragraph
        }
        // Letter spacing is added after every letter, the last included, the
        // way CSS `letter-spacing` is, so a title measures what its mock does.
        if text.trackingPoints != 0 {
            attrs[NSAttributedString.Key(kCTKernAttributeName as String)] = text.trackingPoints
        }
        let hollow = text.hollowPoints > 0 && text.fontSize > 0
        if borderWidth > 0, text.fontSize > 0 {
            let brgba = RGBA(hex: borderColorHex) ?? RGBA(r: 0, g: 0, b: 0)
            let strokeColor = CGColor(srgbRed: brgba.r, green: brgba.g, blue: brgba.b, alpha: brgba.a)
            // CoreText stroke width is a percentage of the font size; NEGATIVE
            // means fill AND stroke (a positive value would hollow the glyphs).
            // Expressing the point width as a percentage makes the outline scale
            // with the text. Round hollow letters (`KineticType.swift`) the
            // border is itself hollow, a fatter line under the letters' own.
            let percent = hollow ? (borderWidth + text.hollowPoints) / text.fontSize * 100
                : -(borderWidth / text.fontSize * 100)
            attrs[NSAttributedString.Key(kCTStrokeColorAttributeName as String)] = strokeColor
            attrs[NSAttributedString.Key(kCTStrokeWidthAttributeName as String)] = percent
        } else if hollow {
            // A positive stroke width draws the outline and nothing inside it.
            attrs[NSAttributedString.Key(kCTStrokeColorAttributeName as String)] = color
            attrs[NSAttributedString.Key(kCTStrokeWidthAttributeName as String)] = text.hollowPoints / text.fontSize * 100
        }
        let runs = text.runsFittingTheWords
        guard !runs.isEmpty else { return NSAttributedString(string: text.string, attributes: attrs) }
        // Words set apart (`KineticType.swift`): each run its own face, size
        // and colour over the rest. An outline's underlay keeps the outline's
        // colour, its width held to the run's own size.
        let attributed = NSMutableAttributedString(string: text.string, attributes: attrs)
        for run in runs {
            var face = text
            if let name = run.fontName { face.fontName = name }
            if let weight = run.weightValue { face.weightValue = weight }
            if let scale = run.sizeScale { face.fontSize = text.fontSize * CGFloat(scale) }
            let range = NSRange(location: run.location, length: run.length)
            var runAttrs: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): self.font(for: face),
            ]
            if borderWidth > 0, face.fontSize > 0 {
                runAttrs[NSAttributedString.Key(kCTStrokeWidthAttributeName as String)] = hollow
                    ? (borderWidth + text.hollowPoints) / face.fontSize * 100
                    : -(borderWidth / face.fontSize * 100)
            } else if let hex = run.colorHex, let rgba = RGBA(hex: hex) {
                let runColor = CGColor(srgbRed: rgba.r, green: rgba.g, blue: rgba.b, alpha: rgba.a)
                runAttrs[NSAttributedString.Key(kCTForegroundColorAttributeName as String)] = runColor
                if hollow { runAttrs[NSAttributedString.Key(kCTStrokeColorAttributeName as String)] = runColor }
            }
            if text.tracking != nil, face.fontSize != text.fontSize {
                runAttrs[NSAttributedString.Key(kCTKernAttributeName as String)] = (text.tracking ?? 0) * face.fontSize
            }
            attributed.addAttributes(runAttrs, range: range)
        }
        return attributed
    }

    /// A paragraph style that says which edge the lines line up on, where
    /// that is not the left, and how tall every line is, where that is set.
    /// A line height is both the least and the most a line may be, which is
    /// what CSS `line-height` means; CoreText shares a squeeze or a stretch
    /// out above and below the baseline the way CSS does.
    private static func paragraphStyle(_ alignment: TextAlign?, lineHeight: CGFloat?) -> CTParagraphStyle? {
        var align: CTTextAlignment = alignment == .center ? .center : .right
        var height = lineHeight ?? 0
        return withUnsafeBytes(of: &align) { alignRaw -> CTParagraphStyle? in
            withUnsafeBytes(of: &height) { heightRaw -> CTParagraphStyle? in
                guard let alignBase = alignRaw.baseAddress, let heightBase = heightRaw.baseAddress else {
                    return nil
                }
                var settings: [CTParagraphStyleSetting] = []
                if alignment != nil {
                    settings.append(CTParagraphStyleSetting(spec: .alignment,
                                                            valueSize: MemoryLayout<CTTextAlignment>.size,
                                                            value: alignBase))
                }
                if lineHeight != nil {
                    for spec in [CTParagraphStyleSpecifier.minimumLineHeight, .maximumLineHeight] {
                        settings.append(CTParagraphStyleSetting(spec: spec, valueSize: MemoryLayout<CGFloat>.size,
                                                                value: heightBase))
                    }
                }
                return CTParagraphStyleCreate(settings, settings.count)
            }
        }
    }
}

extension TextWeight {
    /// The `kCTFontWeightTrait` value for this weight (the NSFont.Weight scale).
    var fontWeightTrait: CGFloat {
        switch self {
        case .regular: 0
        case .medium: 0.23
        case .semibold: 0.3
        case .bold: 0.4
        }
    }

    /// The CSS weight scale against the NSFont.Weight one: ultra light to
    /// black, the values `NSFont.Weight` itself gives each name.
    private static let cssTraits: [(css: Double, trait: CGFloat)] = [
        (100, -0.8), (200, -0.6), (300, -0.4), (400, 0), (500, 0.23),
        (600, 0.3), (700, 0.4), (800, 0.56), (900, 0.62),
    ]

    /// The `kCTFontWeightTrait` for a CSS weight, straight between the
    /// named ones.
    static func fontWeightTrait(css value: Double) -> CGFloat {
        let value = TextContent.clampedWeight(value)
        for (low, high) in zip(cssTraits, cssTraits.dropFirst()) where value <= high.css {
            let t = CGFloat((value - low.css) / (high.css - low.css))
            return low.trait + (high.trait - low.trait) * t
        }
        return cssTraits.last?.trait ?? 0
    }
}

// MARK: - Words on a curve

extension TextRasterizer {

    /// The words of a text on a curve as one straight line of type, the
    /// way they would be set before the curve bends them: a break is a space.
    private static func pathLine(_ text: TextContent, borderWidth: CGFloat = 0,
                                 borderColorHex: String = "#000000") -> CTLine {
        var straight = text
        straight.string = TextOnPath.lineOfWords(text.string)
        straight.alignment = nil
        straight.lineHeight = nil
        return CTLineCreateWithAttributedString(
            attributedString(straight, borderWidth: borderWidth, borderColorHex: borderColorHex))
    }

    /// Each glyph of a line: the run it is in, its index there, and where it
    /// sits along the line and how far it advances.
    private static func glyphs(of line: CTLine) -> [(run: CTRun, index: Int, glyph: TextOnPathLayout.Glyph)] {
        var out: [(run: CTRun, index: Int, glyph: TextOnPathLayout.Glyph)] = []
        let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
        for run in runs {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            var positions = [CGPoint](repeating: .zero, count: count)
            var advances = [CGSize](repeating: .zero, count: count)
            CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
            CTRunGetAdvances(run, CFRange(location: 0, length: count), &advances)
            for index in 0..<count {
                out.append((run, index, TextOnPathLayout.Glyph(x: positions[index].x,
                                                               width: advances[index].width)))
            }
        }
        return out
    }

    /// Where every letter of a text on a curve goes, in the layer's own
    /// coordinates, nil for one off the end of the curve: one entry per glyph
    /// drawn. The same answer the picture is drawn from, which is what lets a
    /// walk read how well the letters follow the curve.
    public static func pathLetters(_ text: TextContent) -> [PathLetter?] {
        guard let onPath = text.onPath, text.fontSize > 0 else { return [] }
        let walk = PathWalk(onPath.guide)
        return TextOnPathLayout.letters(glyphs(of: pathLine(text)).map(\.glyph), on: walk,
                                        startDistance: onPath.startDistance(along: walk))
    }

    /// Words drawn along their curve, a letter at a time: each glyph's
    /// baseline on the curve and the glyph turned to the way it runs there.
    ///
    /// The picture is `TextOnPath.reach` bigger than the box on every side,
    /// because letters stand off the curve and the curve runs to the box's
    /// edges; the renderer is told the same reach (`Layer.contentOutset`) and
    /// centres the picture on the box. Outlines go under the letters widest
    /// first, as they do on words in a box. A ramp through the letters is
    /// drawn in its flat colour here.
    static func rasterizeOnPath(_ text: TextContent, size: CGSize, outlines: [TextOutline],
                                scale: CGFloat, placing: PixelPlacing? = nil) -> CGImage? {
        guard let onPath = text.onPath else { return nil }
        let pad = TextOnPath.reach(fontSize: text.fontSize)
        let width = placing?.width ?? Int(((size.width + 2 * pad) * scale).rounded())
        let height = placing?.height ?? Int(((size.height + 2 * pad) * scale).rounded())
        guard width >= 1, height >= 1,
              let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        guard text.fontSize > 0, !text.string.isEmpty else { return context.makeImage() }
        // Top-left coordinates in document points, measured from the box's
        // corner, the space the curve is stored in.
        if let placing {
            context.translateBy(x: placing.origin.x, y: placing.origin.y + (size.height + 2 * pad) * scale)
        } else {
            context.translateBy(x: 0, y: CGFloat(height))
        }
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: pad, y: pad)
        context.textMatrix = .identity

        let walk = PathWalk(onPath.guide)
        let start = onPath.startDistance(along: walk)
        func draw(_ line: CTLine) {
            let set = glyphs(of: line)
            let letters = TextOnPathLayout.letters(set.map(\.glyph), on: walk, startDistance: start)
            for (item, letter) in zip(set, letters) {
                guard let letter else { continue }
                context.saveGState()
                context.translateBy(x: letter.origin.x, y: letter.origin.y)
                context.rotate(by: letter.angle)
                // Back to type's own upward y, so the letter stands up off
                // the curve rather than hanging under it upside down.
                context.scaleBy(x: 1, y: -1)
                context.translateBy(x: -item.glyph.x, y: 0)
                if placing != nil {
                    SteadyType.draw(item.run, from: item.index, count: 1, at: .zero, scale: scale,
                                    snaps: false, in: context)
                } else {
                    context.textPosition = .zero
                    CTRunDraw(item.run, context, CFRange(location: item.index, length: 1))
                }
                context.restoreGState()
            }
        }
        for outline in outlines.filter({ $0.width > 0 }).sorted(by: { $0.width > $1.width }) {
            var underlay = text
            underlay.colorHex = outline.colorHex
            draw(pathLine(underlay, borderWidth: outline.width * 2, borderColorHex: outline.colorHex))
        }
        draw(pathLine(text))
        return context.makeImage()
    }
}
