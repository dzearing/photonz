import CoreGraphics
import Foundation

/// Resize Image: the same picture at a different size, at every moment.
///
/// A resize is a rescale (`LayerRescaling.swift`) that is also allowed to
/// change the shape of the canvas. Everything that is a LENGTH (the size of
/// the type, a line's thickness, a corner, a shadow, a keyed value of any of
/// those) is multiplied by how much the side that grew least grew, so a line
/// of words that fitted its box still fits it. Everything that is a PLACE (a
/// box, a crop, a keyed move, where a pointer clicks, where captions sit) is
/// stretched along each side by that side's own growth, so a full-frame
/// backdrop is still full frame and a move still ends where it ended. A
/// picture's crop is neither: it is counted in the picture's own pixels, and a
/// keyed crop in percent of the picture, so both stay put while the box grows
/// round them. At an
/// even resize the two are the same number and the picture is exactly the old
/// one made bigger, which is what 1080p to 4K is.
///
/// Until 2026-12-05 a resize multiplied each layer's box and nothing else, so
/// every keyed move ran between its old places and type stayed the size it was
/// (task `a-finished-edit-goes-out-at-4k-changing-a-video`).
extension PhotonzDocument {

    /// The canvas made `newSize`, with everything on it following.
    public mutating func resize(to newSize: CGSize) {
        let scale = Geometry.resizeScale(from: canvasSize, to: newSize)
        canvasSize = newSize
        guard scale.x > 0, scale.y > 0, scale.x.isFinite, scale.y.isFinite,
              scale != CGPoint(x: 1, y: 1) else { return }
        let length = min(scale.x, scale.y)
        layers = layers.map { $0.resizedWithCanvas(by: scale) }
        captionLook = captionLook?.resized(by: length)
        if var moved = camera?.magnified(by: Double(length)) {
            moved.motions = moved.motions?.map { $0.rescaled(by: length) }
            camera = moved
        }
    }
}

extension Layer {

    /// This layer, and everything inside it, on a canvas that grew by `scale`
    /// along each side: places stretched side by side, lengths multiplied by
    /// the smaller growth.
    public func resizedWithCanvas(by scale: CGPoint) -> Layer {
        guard scale.x > 0, scale.y > 0, scale.x.isFinite, scale.y.isFinite else { return self }
        let length = min(scale.x, scale.y)
        // The pieces inside a group and the keys are stretched here, side by
        // side; the rescale below only ever multiplies by one number.
        let pieces = children
        var out = self
        out.motions = nil
        if case .group(var group) = out.content {
            group.children = []
            out.content = .group(group)
        }
        out = out.rescaled(by: length)
        let box = frame.stretched(by: scale)
        if out.isGroup {
            out.frame = box
        } else if out.frame != box {
            // A box that changed shape re-fits its drawing the way its own
            // handles do: an arrow's ends, an outline's points.
            out = out.resized(to: box)
        }
        // A picture's crop is in its own pixels, which a bigger canvas does
        // not change: the box grows round the same part of the picture.
        out.crop = supportsContentCrop ? crop : crop?.stretched(by: scale)
        out.heightChosenByHand = heightChosenByHand.map { $0 * scale.y }
        out.motions = motions?.map { $0.resizedWithCanvas(by: scale, length: length) }
        out.pointer = pointer?.resizedWithCanvas(by: scale, length: length)
        if case .group(var group) = out.content {
            group.children = pieces.map { $0.resizedWithCanvas(by: scale) }
            group.captionsHome = group.captionsHome?.stretched(by: scale)
            group.captionLook = group.captionLook?.resized(by: length)
            out.content = .group(group)
        }
        return out
    }
}

extension LayerMotion {

    /// This motion on a canvas that grew by `scale` along each side: a move's
    /// places stretch with their own side, every other length by `length`. A
    /// keyed crop edge is a percent of the picture, so it stays as it is.
    func resizedWithCanvas(by scale: CGPoint, length: CGFloat) -> LayerMotion {
        var out = rescaled(by: length)
        guard scale.x != scale.y, property == .position else { return out }
        func stretched(_ value: MotionValue) -> MotionValue {
            switch value {
            case .point(let point): return .point(point.stretched(by: scale))
            case .number(let number): return .number(number * Double(length))
            case .color: return value
            }
        }
        out.from = stretched(from)
        out.to = stretched(to)
        out.fromBend = fromBend?.stretched(by: scale)
        out.stops = stops?.map { stop in
            var key = stop
            key.value = stretched(stop.value)
            key.bend = stop.bend?.stretched(by: scale)
            return key
        }
        return out
    }
}

extension PointerRig {

    /// The pointer on a resized canvas: every spot it passes over or presses
    /// stretched with the canvas, its size by the smaller growth.
    func resizedWithCanvas(by scale: CGPoint, length: CGFloat) -> PointerRig {
        var out = self
        out.height = height * Double(length)
        out.enterFrom = enterFrom?.stretched(by: scale)
        out.clicks = clicks.map { click in
            var moved = click
            moved.point = click.point.stretched(by: scale)
            moved.via = click.via?.map { stop in
                var hop = stop
                hop.point = stop.point.stretched(by: scale)
                return hop
            }
            return moved
        }
        return out
    }
}

extension CaptionLook {

    /// A caption size somebody chose, restated. One nobody chose follows the
    /// frame's height already (`CaptionLayers.fontSize(in:)`).
    func resized(by length: CGFloat) -> CaptionLook {
        var out = self
        out.fontSize = fontSize.map { $0 * length }
        return out
    }
}

extension CGPoint {
    /// The same point on a canvas that grew by `scale` along each side.
    func stretched(by scale: CGPoint) -> CGPoint {
        CGPoint(x: x * scale.x, y: y * scale.y)
    }
}

extension CGRect {
    /// The same rect on a canvas that grew by `scale` along each side.
    func stretched(by scale: CGPoint) -> CGRect {
        CGRect(x: origin.x * scale.x, y: origin.y * scale.y,
               width: width * scale.x, height: height * scale.y)
    }
}
