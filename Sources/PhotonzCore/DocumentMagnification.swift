import CoreGraphics
import Foundation

/// Magnification: the same document, measured in a bigger unit.
///
/// The canvas shows the composite by stretching one picture of the document
/// over however many screen pixels the zoom asks for, so at 200% every baked
/// pixel covers four and the words in a label go soft. Drawing the composite
/// with more pixels to begin with is what keeps them sharp, and that starts
/// with a document whose geometry is stated in those pixels.
///
/// Nothing here changes what the document IS: no layer is added, removed or
/// restyled, and the picture is the same picture. Only the numbers grow, so a
/// renderer handed a magnified document lays everything out at the resolution
/// it is about to be shown at.
///
/// Content payloads (the words in a label, the points of an arrow, the ends of
/// a measure) are deliberately left alone: those are drawn by rasterizers that
/// take their own box, and the renderer hands them the box they always had
/// along with how much to magnify it by.
extension PhotonzDocument {
    /// This document with every geometric number multiplied by `scale`.
    /// `scale <= 0` or `scale == 1` returns it untouched.
    public func magnified(by scale: CGFloat) -> PhotonzDocument {
        guard scale > 0, scale != 1, scale.isFinite else { return self }
        var doc = self
        doc.canvasSize = CGSize(width: canvasSize.width * scale,
                                height: canvasSize.height * scale)
        doc.layers = layers.map { $0.magnified(by: scale) }
        // The camera's move is stated in points like everything else; its
        // angle of view has no size.
        doc.camera = camera?.magnified(by: Double(scale))
        doc.shownSparks = shownSparks?.map { $0.magnified(by: scale) }
        return doc
    }
}

extension Layer {
    /// This layer with its frame, crop, styling and any canvas-space content
    /// geometry multiplied by `scale`, all the way down through a group.
    public func magnified(by scale: CGFloat) -> Layer {
        guard scale > 0, scale != 1, scale.isFinite else { return self }
        var layer = self
        layer.frame = frame.magnified(by: scale)
        layer.crop = crop?.magnified(by: scale)
        layer.style = style.magnified(by: scale)
        layer.motionSmear = motionSmear?.magnified(by: scale)
        layer.turn3D = turn3D?.magnified(by: Double(scale))
        // Its position keys are places on the canvas too: left in document
        // points, where they hold it at rest (`restingFrame`, which a lit
        // room's floor is stood at) was read in the wrong size, and a pane
        // rising out of the floor at a 480p export put the floor under its
        // starting place.
        if let motions, motions.contains(where: { $0.property == .position }) {
            layer.motions = motions.map { motion in
                guard motion.property == .position else { return motion }
                var motion = motion
                func grown(_ value: MotionValue) -> MotionValue {
                    if case let .point(point) = value { return .point(CGPoint(x: point.x * scale, y: point.y * scale)) }
                    return value
                }
                motion.from = grown(motion.from)
                motion.to = grown(motion.to)
                motion.stops = motion.stops?.map { stop in
                    var stop = stop
                    stop.value = grown(stop.value)
                    return stop
                }
                return motion
            }
        }
        // A zoom callout points at a region of the CANVAS, so its aim has to
        // move with the canvas or it magnifies the wrong thing.
        if case .zoomCallout(var callout) = content {
            callout.sourceRect = callout.sourceRect.magnified(by: scale)
            layer.content = .zoomCallout(callout)
        }
        // A lens states its blur strength and its block size in document
        // points, so both have to be restated in output pixels or a 12pt block
        // comes out half the size it should be on a render at 2x.
        if case .lens(let lens) = content {
            layer.content = .lens(lens.magnified(by: scale))
        }
        if case .group(var group) = content {
            group.children = group.children.map { $0.magnified(by: scale) }
            // A group that arranges itself measures its own box out of these
            // numbers, so they have to grow with the contents they hold. Left
            // behind, the box would be stated in document points while its
            // contents were stated in output pixels, and every edge that reads
            // off the box — its rounded corner, its border, the edge it cuts
            // at — would land inside the picture.
            group.layout = group.layout?.magnified(by: scale)
            layer.content = .group(group)
        }
        return layer
    }
}

extension GroupLayout {
    /// This layout with every length multiplied by `scale`: the size it holds,
    /// the limits it keeps, the gaps between its contents and the room at its
    /// edges. A count (how many cells a row holds) and a switch have no size,
    /// so they stay put.
    public func magnified(by scale: CGFloat) -> GroupLayout {
        guard scale > 0, scale != 1, scale.isFinite else { return self }
        var out = self
        out.gap = gap * scale
        out.rowGap = rowGap * scale
        out.padding = padding.magnified(by: scale)
        out.width = width.map { $0 * scale }
        out.height = height.map { $0 * scale }
        out.minWidth = minWidth.map { $0 * scale }
        out.maxWidth = maxWidth.map { $0 * scale }
        out.minHeight = minHeight.map { $0 * scale }
        out.maxHeight = maxHeight.map { $0 * scale }
        return out
    }
}

extension GroupPadding {
    /// The same room measured in a unit `scale` times smaller.
    public func magnified(by scale: CGFloat) -> GroupPadding {
        guard scale > 0, scale != 1, scale.isFinite else { return self }
        return GroupPadding(top: top * scale, right: right * scale,
                            bottom: bottom * scale, left: left * scale)
    }
}

extension LayerStyle {
    /// This style with every length (border, corner, blur, shadow) multiplied
    /// by `scale`. Opacity and blend mode have no size, so they stay put.
    public func magnified(by scale: CGFloat) -> LayerStyle {
        guard scale > 0, scale != 1, scale.isFinite else { return self }
        var style = self
        style.cornerRadii = cornerRadii.scaled(by: scale)
        style.borderWidth = borderWidth * scale
        // Every entry in the list, through the list itself rather than through
        // `blurRadius` and `shadows`. Those two reach a blur and a shadow and
        // nothing else, so a border somebody ADDED was never restated at all
        // and drew half as thick on a 2x render; and reading a switched-off
        // blur gives nought, so writing that back wiped the radius it was
        // holding.
        style.effects = effects.map { $0.magnified(by: scale) }
        return style
    }
}

extension LayerEffect {
    /// This entry with every length multiplied by `scale`. A colour, a switch
    /// and a kind have no size, so they stay exactly as they are.
    ///
    /// A new effect scales here and nowhere else, the same way it paints in one
    /// place and shows one row (`LayerEffects.swift`).
    public func magnified(by scale: CGFloat) -> LayerEffect {
        guard scale > 0, scale != 1, scale.isFinite else { return self }
        switch self {
        case .blur(var blur):
            blur.radius *= scale
            return .blur(blur)
        case .shadow(var shadow):
            shadow.radius *= scale
            shadow.spread *= scale
            shadow.offset = CGSize(width: shadow.offset.width * scale,
                                   height: shadow.offset.height * scale)
            return .shadow(shadow)
        case .border(var border):
            border.width *= scale
            // How far the ring stands off the edge is a distance like any
            // other: at 2x it has to be twice as far, or an offset ring lands
            // on the shape at one magnification and off it at another.
            border.offset *= scale
            return .border(border)
        case .glow(var glow):
            glow.radius *= scale
            glow.size *= scale
            return .glow(glow)
        // Grain is a texture of the picture's own pixels, not a length.
        case .grain:
            return self
        // A shutter is a share of a frame, not a length.
        case .motionBlur:
            return self
        // ...and a grade is a change of colour, at any size.
        case .colorGrade:
            return self
        // ...and a bloom spreads by a share of the picture's own height.
        case .bloom:
            return self
        // Sparks are sized in the lit room, not in points.
        case .sparks:
            return self
        // A material's curve and thickness are lengths; its finish is not.
        case .material(var material):
            material.roundness = material.roundness.map { $0 * Double(scale) }
            material.thickness = material.thickness.map { $0 * Double(scale) }
            return .material(material)
        }
    }
}

extension CGRect {
    /// The same rect measured in a unit `scale` times smaller.
    public func magnified(by scale: CGFloat) -> CGRect {
        CGRect(x: origin.x * scale, y: origin.y * scale,
               width: width * scale, height: height * scale)
    }
}
