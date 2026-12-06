import CoreImage
import Foundation
import PhotonzCore

/// Depth of field across one turned plane: sharp along the line where the
/// plane crosses the focus depth, and softer with every point of depth away
/// from it, the way a real lens renders a window swung away from the camera
/// (task depth-of-field-softens-a-turned-window-toward-it).
///
/// The plane's depth is a straight function of where on the canvas a point was
/// drawn (`FocusField`), so how far each point is from the focus is the
/// absolute value of a linear ramp: two clamped linear gradients, one each side
/// of the focus line, taken together with a maximum. That is the mask a masked
/// variable blur reads, white where the blur is greatest; no kernel of our own,
/// and the same few passes whatever the turn.
///
/// Perf (composite path): one CIMaskedVariableBlur per turned layer that is
/// soft by different amounts across it, in place of the one gaussian it had;
/// a layer square on to the camera, or one that depth of field leaves sharp,
/// takes exactly the path it took before.
enum DepthOfFieldBlur {

    /// What CIMaskedVariableBlur's radius has to be for its blur to match a
    /// gaussian of a given sigma, the softness every other blur here is stated
    /// in: measured on a hard edge (`DepthOfFieldRenderTests`), so a turned
    /// card's softness at a depth is the softness a card square on to the
    /// camera has at that depth.
    ///
    /// Measured 2026-12-06 on a 10%-90% edge: at sigma 4, 8, 16 and 32 the
    /// gaussian is 12, 25, 50 and 102 pixels wide and the masked blur at 0.86
    /// of the sigma 13, 26, 52 and 103.
    static let radiusPerSigma: CGFloat = 0.85

    /// The softest the masked blur goes, as a gaussian sigma: past a radius
    /// of about 40 it stops growing (a 10%-90% edge 157 pixels wide at 48, 56
    /// and 80 alike). Anything further from the focus is as soft as this, so
    /// the ramp toward it keeps its slope instead of being squeezed.
    static let softestSigma: Double = 45

    /// `image` placed on the canvas in Core Image's y-up space, blurred by the
    /// focus field at every point. `fadesEdges` as `DocumentRenderer.blurred`:
    /// a drawn thing fades into the clear round it, a photograph keeps its own
    /// edge.
    static func blurred(_ image: CIImage, field: FocusField, canvasHeight: CGFloat,
                        fadesEdges: Bool) -> CIImage {
        let extent = image.extent
        guard !extent.isInfinite, !extent.isEmpty, field.focus.amount > 0 else { return image }
        func drawn(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX, y: canvasHeight - rect.maxY, width: rect.width, height: rect.height)
        }
        // How soft the picture gets at most, and room round it for that halo.
        let most = field.radii(over: drawn(extent)).upperBound
        guard most > FocusField.leastVisibleRadius else { return image }
        let reach = CGFloat(min(most, softestSigma) * 3).rounded(.up)
        let room = fadesEdges ? extent.insetBy(dx: -reach, dy: -reach) : extent
        // Over the halo the plane runs on, so a little softer at its far edge.
        let softest = min(max(field.radii(over: drawn(room)).upperBound, most), softestSigma)

        // How far from the focus each point is, signed, in y-up space:
        // a * x + b * y + c.
        let perPoint = field.focus.amount / 100
        let a = field.depthPerX
        let b = -field.depthPerY
        let c = field.depthAtOrigin + field.depthPerY * Double(canvasHeight) - field.focus.depth
        let slope = a * a + b * b
        guard slope > 1e-18, slope.isFinite else { return image }
        // The point on the focus line nearest the middle, and the step across
        // the plane over which the softness climbs from nothing to the most.
        let middle = CGPoint(x: room.midX, y: room.midY)
        let off = (a * Double(middle.x) + b * Double(middle.y) + c) / slope
        let onLine = CGPoint(x: Double(middle.x) - off * a, y: Double(middle.y) - off * b)
        let across = softest / perPoint / slope
        let toSoftest = CGVector(dx: a * across, dy: b * across)
        func ramp(_ sign: CGFloat) -> CIImage {
            let gradient = CIFilter(name: "CILinearGradient", parameters: [
                "inputPoint0": CIVector(x: onLine.x, y: onLine.y),
                "inputPoint1": CIVector(x: onLine.x + sign * toSoftest.dx, y: onLine.y + sign * toSoftest.dy),
                "inputColor0": CIColor(red: 0, green: 0, blue: 0),
                "inputColor1": CIColor(red: 1, green: 1, blue: 1),
            ])
            return gradient?.outputImage ?? CIImage(color: .black)
        }
        // Each ramp is black all the way across the other side of the line,
        // so the greater of the two is the distance either side.
        let mask = ramp(1).applyingFilter("CIMaximumCompositing",
                                          parameters: [kCIInputBackgroundImageKey: ramp(-1)])
            .cropped(to: room)

        let source = fadesEdges
            ? image.composited(over: CIImage(color: .clear).cropped(to: room))
            : image.clampedToExtent()
        let soft = source.applyingFilter("CIMaskedVariableBlur", parameters: [
            "inputMask": mask,
            kCIInputRadiusKey: CGFloat(softest) * radiusPerSigma,
        ])
        return soft.cropped(to: room)
    }
}
