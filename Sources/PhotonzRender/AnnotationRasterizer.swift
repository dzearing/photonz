import CoreGraphics
import Foundation
import PhotonzCore

/// Rasterizes `AnnotationContent` into a transparent-background CGImage.
/// Drawing happens in the layer's local top-left coordinate space (the same
/// space `AnnotationContent.start`/`end` are stored in).
public enum AnnotationRasterizer {

    /// Draws `annotation` inside `size` (the layer's box, in document points).
    ///
    /// `scale` is how many pixels the result gets per document point, so a
    /// zoomed-in canvas can bake a stroke, an arrowhead and a caption pill at
    /// the resolution they are about to be seen at instead of blowing a
    /// document-sized picture of them up afterwards. It scales the DRAWING,
    /// never the geometry: the stroke width, the arrowhead and the pill are
    /// stated in the same points at every scale, so a shape does not move or
    /// change weight when a sharper copy of it arrives.
    public static func rasterize(_ annotation: AnnotationContent, size: CGSize,
                                 scale: CGFloat = 1, placing: PixelPlacing? = nil) -> CGImage? {
        guard scale > 0, scale.isFinite else { return nil }
        // An outline that sits on or past the shape's edge needs somewhere to
        // be drawn, and the shape's own box is exactly the wrong size for it.
        // So the bitmap grows by that reach on EVERY side and the drawing
        // starts that far in: a symmetric pad, which is what lets the composite
        // go on centring the picture on the frame
        // (`DocumentRenderer.ciImage`, and `BorderPosition.swift`).
        let pad = annotation.strokeOutset
        let width = placing?.width ?? Int(((size.width + 2 * pad) * scale).rounded())
        let height = placing?.height ?? Int(((size.height + 2 * pad) * scale).rounded())
        guard width >= 1, height >= 1 else { return nil }

        // A gradient is baked at 16 bits a channel. At 8 a slow dark ramp
        // reaches the composite already in steps (sRGB 16 to 48 down a 1080
        // row frame is 33 steps, each 33 rows tall), and nothing after it,
        // not a look's grade and not a 10-bit HEVC export, can put back what
        // was lost here (`GradientDepthTests`). A flat colour has no steps to
        // lose and stays 8 bits, so only a gradient costs the doubled memory.
        let deep = annotation.paint.isGradient || annotation.fill?.isGradient == true
        guard let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: deep ? 16 : 8, bytesPerRow: width * (deep ? 8 : 4),
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                                        | (deep ? CGBitmapInfo.byteOrder16Little.rawValue : 0)) else {
            return nil
        }

        // Flip so the drawing code below works in top-left coordinates, and
        // scale so it can go on stating everything in document points.
        if let placing {
            context.translateBy(x: placing.origin.x, y: placing.origin.y + (size.height + 2 * pad) * scale)
        } else {
            context.translateBy(x: 0, y: CGFloat(height))
        }
        context.scaleBy(x: scale, y: -scale)
        // ...and everything below goes on stating itself in the shape's own
        // box, unaware that the paper under it got bigger.
        if pad != 0 { context.translateBy(x: pad, y: pad) }

        // The ink's flat stand-in: what a caption pill is toned from, and what
        // a paint that is not a gradient draws with.
        let rgba = RGBA(hex: annotation.colorHex) ?? RGBA(r: 1, g: 0, b: 0)
        let color = CGColor(srgbRed: rgba.r, green: rgba.g, blue: rgba.b, alpha: rgba.a)
        let ink = annotation.paint
        context.setStrokeColor(color)
        context.setFillColor(color)
        context.setLineWidth(annotation.strokeWidth)
        // What the two ends of an open line look like, which the shape itself
        // now answers (`PathLineStyle.swift`). Round is what every line and
        // every arrow drew before there was a choice, and it is what a closed
        // shape, which has no ends at all, goes on being drawn with.
        let cap: CGLineCap = annotation.showsLineEnds ? annotation.lineEnd.lineCap : .round
        context.setLineCap(cap)
        // Rectangles join with miters so a thick stroke doesn't fake a corner
        // radius the inspector doesn't show — `cornerRadius` alone rounds them
        // (it curves the path itself). Open strokes keep soft round joins.
        let join: CGLineJoin = annotation.shape == .rectangle ? .miter : .round
        context.setLineJoin(join)

        /// Every outline in here goes through one call, so a gradient reaches
        /// a line, an arrow's shaft and a box's border by the same route.
        // How much of the line is drawn (`StrokeTrim.swift`): an underline
        // drawing itself on. Only the line: a fill is never trimmed.
        let trim = annotation.trim.flatMap { $0.isWhole ? nil : $0 }
        func strokeInk(_ path: CGPath, cap: CGLineCap = cap) {
            let drawn = trim?.applied(to: path) ?? path
            guard !drawn.isEmpty else { return }
            GradientPainter.stroke(path: drawn, with: ink, width: annotation.strokeWidth,
                                   lineJoin: join, lineCap: cap, in: context)
        }
        // An arrow's head arrives when its shaft has reached it.
        let headIsDrawn = trim.map { $0.end >= 0.999 && !$0.isEmpty } ?? true
        /// And so does every solid piece of ink: an arrowhead, a highlight.
        func fillInk(_ path: CGPath) {
            GradientPainter.fill(path: path, with: ink, in: context)
        }
        // The head is its own part with its own colour, so it goes down its own
        // pair of calls. A line has no head and never reaches these.
        let headPaint = annotation.headPaint
        func strokeHead(_ path: CGPath) {
            GradientPainter.stroke(path: path, with: headPaint, width: annotation.strokeWidth,
                                   lineJoin: join, lineCap: .round, in: context)
        }
        func fillHead(_ path: CGPath) {
            GradientPainter.fill(path: path, with: headPaint, in: context)
        }

        let box = CGRect(x: min(annotation.start.x, annotation.end.x),
                         y: min(annotation.start.y, annotation.end.y),
                         width: abs(annotation.end.x - annotation.start.x),
                         height: abs(annotation.end.y - annotation.start.y))

        switch annotation.shape {
        case .line:
            let path = CGMutablePath()
            path.move(to: annotation.start)
            path.addLine(to: annotation.end)
            strokeInk(path)

        case .arrow where annotation.arrowStyle.drawsOwnInk:
            // A hand-made arrow is two shapes, shaft and head, each the union
            // of the strokes and swells it is drawn in, so see-through ink is
            // one even wash rather than darker wherever two pieces cross
            // (`HandMadeArrow.swift`).
            let outlines = HandMadeArrow.outlines(for: annotation)
            let glow = HandMadeArrow.glowRadii(for: annotation)
            if glow.isEmpty {
                if !outlines.shaft.isEmpty { fillInk(outlines.shaft) }
                if !outlines.head.isEmpty { fillHead(outlines.head) }
            } else {
                // Neon: each part glows in its own colour, a tight halo inside
                // a wide one, cast from the ink itself, then a bright core
                // along the lot. A shadow's blur is stated in pixels, not
                // points, so it is scaled to the bitmap like everything else.
                let device = context.userSpaceToDeviceSpaceTransform
                let pixelsPerPoint = hypot(device.a, device.b)
                func glowing(_ path: CGPath, _ hex: String, _ paint: (CGPath) -> Void) {
                    guard !path.isEmpty else { return }
                    let rgba = RGBA(hex: hex) ?? RGBA(r: 1, g: 0, b: 0)
                    let halo = CGColor(srgbRed: rgba.r, green: rgba.g, blue: rgba.b, alpha: rgba.a)
                    context.saveGState()
                    // A Gaussian's spread (sigma) is half of Core Graphics' blur.
                    context.setShadow(offset: .zero, blur: glow[glow.count - 1] * 2 * pixelsPerPoint, color: halo)
                    context.beginTransparencyLayer(auxiliaryInfo: nil)
                    context.setShadow(offset: .zero, blur: glow[0] * 2 * pixelsPerPoint, color: halo)
                    context.beginTransparencyLayer(auxiliaryInfo: nil)
                    paint(path)
                    context.endTransparencyLayer()
                    context.endTransparencyLayer()
                    context.restoreGState()
                }
                glowing(outlines.shaft, annotation.colorHex, fillInk)
                glowing(outlines.head, annotation.headPaint.hex, fillHead)
                if !outlines.core.isEmpty {
                    // White over the ink, leaving `neonCoreInk` of its colour:
                    // the hot centre of a lit tube, in light and dark alike.
                    let white = CGColor(srgbRed: 1, green: 1, blue: 1,
                                        alpha: (1 - HandMadeArrow.neonCoreInk) * rgba.a)
                    context.saveGState()
                    context.setFillColor(white)
                    context.addPath(outlines.core)
                    context.fillPath(using: .winding)
                    context.restoreGState()
                }
            }
            if annotation.hasCaption {
                drawCaption(annotation, in: context)
            }

        case .arrow:
            let style = annotation.arrowheadStyle
            // Where the shaft stops depends on what it runs into: inside a
            // solid head, at the tip of an open one, on the near edge of a
            // hollow dot so the dot stays hollow.
            // A bent arrow's shaft follows its curve (`ArrowBend.swift`); a
            // straight one is the line it always was.
            strokeInk(annotation.shaftPath)
            if !headIsDrawn {
                // Nothing more of it yet.
            } else if let circle = Geometry.arrowheadCircle(at: annotation.end,
                                                     strokeWidth: annotation.strokeWidth,
                                                     scale: annotation.arrowheadScale, style: style) {
                let dot = CGPath(ellipseIn: CGRect(x: circle.center.x - circle.radius,
                                                   y: circle.center.y - circle.radius,
                                                   width: 2 * circle.radius,
                                                   height: 2 * circle.radius), transform: nil)
                if style == .dot { fillHead(dot) } else { strokeHead(dot) }
            } else {
                // Aimed along the curve where it ends, so a bent arrow's head
                // turns to follow it.
                let head = Geometry.arrowhead(start: annotation.headAim, end: annotation.end,
                                              strokeWidth: annotation.strokeWidth,
                                              scale: annotation.arrowheadScale, style: style)
                if head.count == 3 {
                    let tip = CGMutablePath()
                    if style == .open {
                        // Two fine strokes through the tip, not a filled body:
                        // wing, tip, wing, left open at the back.
                        tip.move(to: head[1])
                        tip.addLine(to: head[0])
                        tip.addLine(to: head[2])
                        strokeHead(tip)
                    } else {
                        tip.addLines(between: head)
                        tip.closeSubpath()
                        fillHead(tip)
                    }
                }
            }
            if annotation.hasCaption {
                drawCaption(annotation, in: context)
            }

        case .rectangle:
            // The line the stroke rides: inset by half its width for an inside
            // outline (so the outline's outer edge lands on start..end, which
            // is what every shape drawn before there was a choice does), on the
            // box itself for a centred one, and half a width OUTSIDE it for an
            // outside one.
            let stroke = box.insetBy(dx: annotation.strokeWidth / 2 - pad,
                                     dy: annotation.strokeWidth / 2 - pad)
            let inside = fillBox(annotation, box: box, pad: pad)
            let path: CGPath
            let fillPath: CGPath
            if annotation.cornerRadii.isRound, !stroke.isEmpty {
                // Round the stroke itself (clamped to a capsule at most), so the
                // border follows the corners rather than being clipped off, and
                // corner by corner, so a card with a rounded top keeps its
                // square foot and the border round it does too.
                let radii = annotation.cornerRadii.fitted(in: stroke.size)
                path = radii.path(in: stroke)
                fillPath = roundedFill(inside, sameShapeAs: stroke, radii: radii)
            } else {
                path = CGPath(rect: stroke, transform: nil)
                fillPath = CGPath(rect: inside, transform: nil)
            }
            if let fill = annotation.fill {
                GradientPainter.fill(path: fillPath, with: fill, in: context)
            }
            if annotation.strokeWidth > 0 { strokeInk(path) }   // 0 = no border (fill only)

        case .ellipse:
            let stroke = box.insetBy(dx: annotation.strokeWidth / 2 - pad,
                                     dy: annotation.strokeWidth / 2 - pad)
            let path = CGPath(ellipseIn: stroke, transform: nil)
            if let fill = annotation.fill {
                GradientPainter.fill(path: CGPath(ellipseIn: fillBox(annotation, box: box, pad: pad),
                                                  transform: nil),
                                     with: fill, in: context)
            }
            if annotation.strokeWidth > 0 { strokeInk(path) }   // 0 = no border

        case .highlight:
            // A filled box; the renderer composites it with multiply blend.
            fillInk(CGPath(rect: box, transform: nil))
        }

        return context.makeImage()
    }

    /// How far the inside of the shape is painted.
    ///
    /// For an INSIDE outline this is the stroke's own path, exactly as it has
    /// always been: the fill stops half a width short and the stroke covers the
    /// rest, so a translucent line never shows a seam. For a centred or an
    /// outside one the fill is the whole box, because the line no longer eats
    /// into it and a shape that kept the old inset would show a hairline of
    /// canvas between its fill and its line.
    private static func fillBox(_ annotation: AnnotationContent, box: CGRect,
                                pad: CGFloat) -> CGRect {
        let inset = max(0, annotation.strokeWidth / 2 - pad)
        return box.insetBy(dx: inset, dy: inset)
    }

    /// The fill's rounded path, curved so it sits concentric with the stroke
    /// rather than parallel to it: a corner half a width in from another corner
    /// is half a width tighter.
    private static func roundedFill(_ rect: CGRect, sameShapeAs stroke: CGRect,
                                    radii: CornerRadii) -> CGPath {
        guard !rect.isEmpty else { return CGPath(rect: rect, transform: nil) }
        let difference = (rect.width - stroke.width) / 2
        // Only a corner that IS round grows with the gap between the two boxes:
        // a square corner stays square however far out the fill reaches.
        return radii.grown(by: difference).path(in: rect)
    }

    /// One of the label pill's own colours as something Core Graphics can
    /// paint: fully see-through where the part has been switched off, so a pill
    /// with no fill really shows what is behind it rather than a black square.
    static func pillColor(_ paint: Paint?) -> CGColor {
        guard let paint, let rgba = RGBA(hex: paint.hex) else {
            return CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0)
        }
        return CGColor(srgbRed: rgba.r, green: rgba.g, blue: rgba.b, alpha: rgba.a)
    }

    /// JUST the caption pill, on its own transparent bitmap, for chrome that
    /// has to show a live label the composite cannot: the vector preview held
    /// over an endpoint drag draws the arrow but has no way to draw type, so
    /// the pill it shows is this bitmap, moved. Baked once at the start of a
    /// drag — the words and their size do not change while an endpoint moves,
    /// only where the pill lands.
    ///
    /// Returns the image and the bitmap's size in DOCUMENT POINTS. The pill is
    /// centred in it with `captionShadowPadding` of room all round, so the drop
    /// shadow is inside the picture rather than clipped at its edge.
    public static func captionPill(_ annotation: AnnotationContent,
                                   scale: CGFloat = 1) -> (image: CGImage, size: CGSize)? {
        guard annotation.hasCaption, scale > 0, scale.isFinite else { return nil }
        let text = CaptionMetrics.committedText(annotation.caption ?? "")
        guard !text.isEmpty else { return nil }
        let chip = CaptionMetrics.pillSize(for: text, in: annotation)
        let slack = annotation.captionShadowSlack
        let size = CGSize(width: chip.width + 2 * slack, height: chip.height + 2 * slack)
        let width = Int((size.width * scale).rounded())
        let height = Int((size.height * scale).rounded())
        guard width >= 1, height >= 1,
              let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        // Moved about on its own, with no picture under it to frost: Glass
        // stands in as one opaque colour until the drag lands.
        drawChip(text, of: annotation, at: CGPoint(x: size.width / 2, y: size.height / 2),
                 chipSize: chip, standInFrost: true, in: context)
        return context.makeImage().map { ($0, size) }
    }

    /// The bubble behind an open caption field: the chip the caption will
    /// land in, drawn by the code that draws the committed one, everything but
    /// the words, at `chipSize` (the draft's measured pill). The field's own
    /// text view types the words over it. Before this the bubble was a
    /// stand-in of one flat fill, an edge and a shadow, so a chip's finish (its
    /// gradient, rim, highlight, stripe) showed only once the field closed.
    ///
    /// Same frame as `captionPill`: the chip centred with
    /// `captionShadowSlack` of room all round, size in DOCUMENT POINTS. Glass
    /// stands in as one opaque colour, as it does in `captionPill`. Needs no
    /// words, so a fresh arrow's empty field has its bubble too.
    public static func captionPlate(_ annotation: AnnotationContent, chipSize chip: CGSize,
                                    scale: CGFloat = 1) -> (image: CGImage, size: CGSize)? {
        guard scale > 0, scale.isFinite, chip.width > 0, chip.height > 0 else { return nil }
        let slack = annotation.captionShadowSlack
        let size = CGSize(width: chip.width + 2 * slack, height: chip.height + 2 * slack)
        let width = Int((size.width * scale).rounded())
        let height = Int((size.height * scale).rounded())
        guard width >= 1, height >= 1, width <= 16_384, height <= 16_384,
              let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        drawChip(CaptionMetrics.committedText(annotation.caption ?? ""), of: annotation,
                 at: CGPoint(x: size.width / 2, y: size.height / 2),
                 chipSize: chip, standInFrost: true, drawsWords: false, in: context)
        return context.makeImage().map { ($0, size) }
    }

    /// The caption pill at the arrow's tail: the measure chip's legibility
    /// treatment (dark tone of the arrow's ink, white text, bordered capsule)
    /// plus a soft drop shadow so the label reads over any screenshot. Baked
    /// into the layer raster like the measure chip, so exports carry it and
    /// layer effects reach it. Every number here comes off `AnnotationContent`,
    /// because the on-canvas caption field draws the same bubble from the same
    /// values: what you type in is what lands.
    private static func drawCaption(_ annotation: AnnotationContent,
                                    in context: CGContext) {
        let text = CaptionMetrics.committedText(annotation.caption ?? "")
        guard !text.isEmpty else { return }
        let chipSize = CaptionMetrics.pillSize(for: text, in: annotation)
        // Hung from the attachment at the arrow's tail, measured pill and all:
        // a longer caption reaches further away from the arrow instead of
        // sliding the whole bubble off it.
        let center = annotation.captionPillCenter(forPillSize: chipSize)
        drawChip(text, of: annotation, at: center, chipSize: chipSize, in: context)
    }

    /// Where a Glass chip frosts the picture behind it: its plate in opaque
    /// white on clear, in exactly the bitmap `rasterize` draws the arrow in
    /// (same size, padding and scale), so the renderer can carry the two
    /// through the same placement. Nil when the caption is not on Glass.
    public static func frostMask(_ annotation: AnnotationContent, size: CGSize,
                                 scale: CGFloat = 1) -> CGImage? {
        guard annotation.drawsFrostedChip, let look = annotation.chipLook,
              scale > 0, scale.isFinite else { return nil }
        let pad = annotation.strokeOutset
        let width = Int(((size.width + 2 * pad) * scale).rounded())
        let height = Int(((size.height + 2 * pad) * scale).rounded())
        guard width >= 1, height >= 1,
              let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        if pad != 0 { context.translateBy(x: pad, y: pad) }
        let text = CaptionMetrics.committedText(annotation.caption ?? "")
        guard !text.isEmpty else { return nil }
        let chipSize = CaptionMetrics.pillSize(for: text, in: annotation)
        let center = annotation.captionPillCenter(forPillSize: chipSize)
        let plate = ChipRasterizer.plate(look, at: center, chipSize: chipSize,
                                         cornerRadius: annotation.captionCornerRadius(pillHeight: chipSize.height))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.addPath(plate.path)
        context.fillPath()
        return context.makeImage()
    }

    /// One caption chip: in its chip style when it has one
    /// (`ChipRasterizer`), otherwise the pill every caption wore before
    /// there were styles, in its three stored colours.
    static func drawChip(_ text: String, of annotation: AnnotationContent, at center: CGPoint,
                         chipSize: CGSize, standInFrost: Bool = false, drawsWords: Bool = true,
                         in context: CGContext) {
        let radius = annotation.captionCornerRadius(pillHeight: chipSize.height)
        if let look = annotation.chipLook {
            ChipRasterizer.draw(text, look: look, at: center, chipSize: chipSize,
                                fontSize: annotation.captionFontSize,
                                padding: annotation.captionPadding,
                                fontName: annotation.captionFontName,
                                typeSize: annotation.captionTypeSize,
                                weight: annotation.captionFontWeight,
                                cornerRadius: radius,
                                edgeWidth: annotation.chipStyle == .today
                                    ? annotation.drawnCaptionBorderWidth : nil,
                                standInFrost: standInFrost, drawsWords: drawsWords,
                                in: context)
            return
        }
        PillRasterizer.draw(text, at: center, chipSize: chipSize,
                            fontSize: annotation.captionFontSize,
                            borderWidth: annotation.drawnCaptionBorderWidth,
                            fill: pillColor(annotation.captionFill),
                            border: pillColor(annotation.captionBorder),
                            textColorHex: annotation.captionTextHex,
                            shadow: PillRasterizer.Shadow(),
                            cornerRadius: radius, drawsWords: drawsWords,
                            in: context)
    }
}

extension AnnotationRasterizer {
    /// A chip on its own, centred in a transparent picture of `size` points:
    /// what a style tile shows. Drawn by the same code as a caption's chip.
    public static func chipSample(_ text: String, style: ChipStyle, ink: String,
                                  marker: ChipMarker = .accent, fontSize: CGFloat,
                                  size: CGSize, scale: CGFloat) -> CGImage? {
        var content = AnnotationContent(shape: .arrow, colorHex: ink, captionFontSize: fontSize)
        content.caption = text
        content.applyChipStyle(style)
        content.chipMarker = marker
        let chip = CaptionMetrics.pillSize(for: text, in: content)
        let width = Int((size.width * scale).rounded())
        let height = Int((size.height * scale).rounded())
        guard width >= 1, height >= 1, scale > 0,
              let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        drawChip(text, of: content, at: CGPoint(x: size.width / 2, y: size.height / 2),
                 chipSize: chip, standInFrost: true, in: context)
        return context.makeImage()
    }
}
