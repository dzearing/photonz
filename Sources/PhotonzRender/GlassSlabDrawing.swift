import CoreGraphics
import CoreImage
import Foundation
import PhotonzCore

/// A turned pane's sides drawn (`GlassSlab`): the strips between its face
/// and its back, each a flat of clear glass lit by how squarely it faces the
/// scene light, with a glint where it faces between the light and the eye
/// and a fine bright line along its far edge, where light caught inside the
/// glass comes out. Laid UNDER the layer's own turned picture, which covers
/// whatever of them its face hides.
///
/// Drawn with Core Graphics in one bitmap the size of the pane on screen:
/// the sides are a few dozen flat polygons, which a warp per side would
/// stitch with hairline seams. They are filled twice, once as a single shape
/// in the middle tone so no seam can let the set through, then each in its
/// own tone over that.
enum GlassSlabDrawing {

    /// The glass's own colour: clear, a touch cool, the way a thick edge of
    /// window glass reads.
    static let glass: (r: CGFloat, g: CGFloat, b: CGFloat) = (0.93, 0.95, 0.98)

    /// The largest bitmap the sides are drawn into, in pixels: a pane bigger
    /// than this on screen is past any frame the app exports.
    static let largestArea: CGFloat = 8192 * 8192

    /// How lit a side of this tone is, 0 to 1: never dark, since light
    /// passes through glass, brighter facing the light, brightest at a glint.
    static func tone(diffuse: Double, glint: Double) -> CGFloat {
        CGFloat(min(1, 0.84 + 0.16 * diffuse + 0.5 * glint))
    }

    /// The sides of `shape` as a picture on the canvas (Core Image's y-up
    /// space, `canvasHeight` tall), or nil when there is nothing to draw.
    static func sides(_ shape: GlassSlab.Shape, canvasHeight: CGFloat) -> CIImage? {
        let area = shape.bounds.insetBy(dx: -2, dy: -2).integral
        guard !area.isNull, !area.isInfinite, area.width >= 1, area.height >= 1,
              area.width * area.height <= largestArea,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(area.width), height: Int(area.height),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // Top-left canvas points into the bitmap, whose origin is its bottom left.
        func local(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - area.minX, y: area.maxY - p.y) }
        func colour(_ tone: CGFloat, alpha: CGFloat = 1) -> CGColor {
            CGColor(colorSpace: space, components: [glass.r * tone, glass.g * tone, glass.b * tone, alpha])
                ?? CGColor(gray: tone, alpha: alpha)
        }
        context.setShouldAntialias(true)
        context.setLineJoin(.round)

        // One shape, every side and a band along the face's edge, in the
        // middle tone: what shows through the joins.
        let whole = CGMutablePath()
        for side in shape.sides { whole.addLines(between: side.quad.map(local)); whole.closeSubpath() }
        let middle = shape.sides.map { tone(diffuse: $0.diffuse, glint: $0.glint) }.reduce(0, +) / CGFloat(shape.sides.count)
        context.setFillColor(colour(middle))
        context.addPath(whole)
        context.fillPath()
        let rim = CGMutablePath()
        rim.addLines(between: shape.front.map(local))
        rim.closeSubpath()
        context.setStrokeColor(colour(middle))
        context.setLineWidth(2)
        context.addPath(rim)
        context.strokePath()

        // Each side in its own light, then its far edge.
        for side in shape.sides {
            let path = CGMutablePath()
            path.addLines(between: side.quad.map(local))
            path.closeSubpath()
            context.setFillColor(colour(tone(diffuse: side.diffuse, glint: side.glint)))
            context.addPath(path)
            context.fillPath()
        }
        // A fine bright line along the far edge, where light caught inside
        // the glass comes out, and a soft darker band in the middle of the
        // strip, so the edge reads as a rounded piece of glass rather than a
        // painted band.
        for side in shape.sides {
            let q = side.quad.map(local)
            let inner = [q[0], q[1],
                         CGPoint(x: (q[1].x + q[2].x) / 2, y: (q[1].y + q[2].y) / 2),
                         CGPoint(x: (q[0].x + q[3].x) / 2, y: (q[0].y + q[3].y) / 2)]
            let band = CGMutablePath()
            band.addLines(between: inner)
            band.closeSubpath()
            context.setFillColor(colour(tone(diffuse: side.diffuse, glint: side.glint) * 0.9))
            context.addPath(band)
            context.fillPath()
        }
        context.setLineWidth(1.4)
        for side in shape.sides {
            context.setStrokeColor(colour(1.06, alpha: CGFloat(0.6 + 0.4 * side.diffuse)))
            context.move(to: local(side.quad[2]))
            context.addLine(to: local(side.quad[3]))
            context.strokePath()
        }
        guard let bitmap = context.makeImage() else { return nil }
        return CIImage(cgImage: bitmap)
            .transformed(by: CGAffineTransform(translationX: area.minX, y: canvasHeight - area.maxY))
    }
}
