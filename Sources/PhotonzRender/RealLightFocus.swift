import CoreGraphics
import CoreImage
import Accelerate
import Foundation
import PhotonzCore

/// Depth of field on a frame traced by real light
/// (`depth-of-field-and-motion-blur-on-a-scene-lit-by`).
///
/// The tracer hands back how far away the first thing each pixel saw stands
/// (`LightTransport.Frame.depth`); that is read as a depth in the document's
/// own points (`LitStage.documentDepth`), and the camera's focus says how soft
/// each depth is, by exactly the rule an unlit document is softened by
/// (`CameraFocus.blurRadius`, a gaussian's sigma). The frame is then laid down
/// again in slices of about the same softness, furthest first, each slice cut
/// to its own pixels and blurred by its own amount, so a sharp piece stands
/// crisp over a soft wall and a soft piece in front spreads its edge over
/// whatever is behind it, the way a lens draws them.
///
/// Perf (real light only; the composite path is untouched): one readback of
/// the depth, one pass over it on the processor, and one blur for every
/// softness the frame holds (a document of flat pieces holds one per depth
/// that is not in focus), plus one for the whole frame under them.
enum RealLightFocus {

    /// The softest a slice is drawn, as a gaussian sigma in the frame's
    /// pixels: past it a blur only costs time.
    static let softest: Double = 96

    /// Softer than this, in the frame's pixels, a slice is blurred; anything
    /// sharper is drawn as traced.
    static let leastVisible: Double = 0.75

    /// The slice a signed softness falls in: 0 for sharp, and otherwise steps
    /// half an octave apart, negative behind the focus and positive in front,
    /// so slices sort far to near.
    static func slice(ofSoftness s: Double) -> Int {
        let soft = min(abs(s), softest)
        guard soft >= leastVisible, soft.isFinite else { return 0 }
        let step = max(Int((2 * log2(soft)).rounded()), 0) + 1
        return s < 0 ? -step : step
    }

    /// How soft a slice is drawn, as a gaussian sigma in the frame's pixels.
    static func sigma(ofSlice slice: Int) -> Double {
        guard slice != 0 else { return 0 }
        return min(pow(2, Double(abs(slice) - 1) / 2), softest)
    }

    /// Each pixel's slice, row by row from the top, as a whole number held
    /// in a float: the frame's depth read through the camera it was traced
    /// with, as a softness in the frame's pixels. Worked out a whole row at a
    /// time with the vector library, never pixel by pixel.
    static func slices(depth: [Float], width: Int, height: Int, camera: LitCamera, canvas: CGSize,
                       focus: CameraFocus, pixelsPerPoint: Double) -> [Float] {
        let count = width * height
        guard width > 0, height > 0, depth.count == count, focus.amount > 0 else {
            return [Float](repeating: 0, count: max(count, 0))
        }
        // Where a pixel's point stands off the wall is linear in its depth:
        // z = eye.z + depth * (f.z + u.z * ny * tan + r.z * nx * tan * aspect).
        let (f, r, u) = camera.basis
        let tanHalf = tan(min(max(camera.fieldOfView, 1), 170) * .pi / 360)
        let aspect = Double(width) / Double(height)
        let spread = r.z * tanHalf * aspect
        let across = (0..<width).map { x -> Float in
            let nx = (Double(x) + 0.5) / Double(width) * 2 - 1
            return Float(spread * nx)
        }
        var reach = [Float](repeating: 0, count: count)
        reach.withUnsafeMutableBufferPointer { out in
            guard let base = out.baseAddress else { return }
            for y in 0..<height {
                let ny = 1 - (Double(y) + 0.5) / Double(height) * 2
                var down = Float(f.z + u.z * ny * tanHalf)
                vDSP_vsadd(across, 1, &down, base + y * width, 1, vDSP_Length(width))
            }
        }
        let n = vDSP_Length(count)
        // z, then how far in front of a piece's standing place, in points.
        var z = [Float](repeating: 0, count: count)
        var eyeZ = Float(camera.position.z - LitStage.standardLift * LitStage.wallHeight)
        vDSP_vmsa(depth, 1, reach, 1, &eyeZ, &z, 1, n)
        var floor: Float = 0
        vDSP_vthr(z, 1, &floor, &z, 1, n)
        // The signed softness: (points - focus) * amount / 100, in pixels.
        let scale = focus.amount / 100 * pixelsPerPoint
        var perMetre = Float(scale / LitStage.metresPerPoint(canvas))
        var offset = Float(-focus.depth * scale)
        var soft = [Float](repeating: 0, count: count)
        vDSP_vsmsa(z, 1, &perMetre, &offset, &soft, 1, n)
        // Its slice: half octaves of the softness, signed, 0 where sharp.
        var size = [Float](repeating: 0, count: count)
        vDSP_vabs(soft, 1, &size, 1, n)
        var low: Float = 1e-6, high = Float(softest)
        vDSP_vclip(size, 1, &low, &high, &size, 1, n)
        var step = [Float](repeating: 0, count: count)
        var length = Int32(count)
        vvlog2f(&step, size, &length)
        var two: Float = 2
        vDSP_vsmul(step, 1, &two, &step, 1, n)
        vvnintf(&step, step, &length)
        vDSP_vthr(step, 1, &floor, &step, 1, n)
        var one: Float = 1
        vDSP_vsadd(step, 1, &one, &step, 1, n)
        // Nought where it is sharper than shows, and the sign of the softness.
        var least = Float(leastVisible), half: Float = 0.5
        var shows = [Float](repeating: 0, count: count)
        vDSP_vlim(size, 1, &least, &half, &shows, 1, n)
        vDSP_vsadd(shows, 1, &half, &shows, 1, n)
        var sign = [Float](repeating: 0, count: count)
        var zero: Float = 0
        vDSP_vlim(soft, 1, &zero, &one, &sign, 1, n)
        vDSP_vmul(step, 1, shows, 1, &step, 1, n)
        vDSP_vmul(step, 1, sign, 1, &step, 1, n)
        return step
    }

    /// `image`, a traced frame (Core Image's own space, its extent the
    /// frame's pixels from the origin), softened slice by slice.
    static func focused(_ image: CIImage, slices: [Float], width: Int, height: Int) -> CIImage {
        let extent = CGRect(x: 0, y: 0, width: width, height: height)
        guard slices.count == width * height, width > 0, height > 0 else { return image }
        // Which slices the frame holds.
        var held = [Bool](repeating: false, count: 64)
        slices.withUnsafeBufferPointer { all in
            for value in all { held[Int(value) + 32] = true }
        }
        let order = held.indices.filter { held[$0] }.map { $0 - 32 }
        guard let furthest = order.first, order.contains(where: { $0 != 0 }) else { return image }

        // Under everything, the whole frame as soft as its furthest slice, so
        // what a nearer piece hides behind it is never a hole.
        let base = sigma(ofSlice: furthest)
        var output = base > 0
            ? image.clampedToExtent().applyingGaussianBlur(sigma: base).cropped(to: extent)
            : image.cropped(to: extent)
        guard order.count > 1 else { return output }
        // The slices as a picture of their own, one number a pixel, from
        // which each slice's mask is cut on the graphics chip.
        let index = slices.withUnsafeBufferPointer { Data(buffer: $0) }
        let map = CIImage(bitmapData: index, bytesPerRow: width * 4,
                          size: CGSize(width: width, height: height), format: .Rf, colorSpace: nil)
        let clear = CIImage(color: .clear).cropped(to: extent)
        for slice in order {
            // 1 where the number is this slice, 0 a whole step either side.
            func edge(_ sign: CGFloat) -> CIImage {
                let k = CGFloat(slice)
                let row = CIVector(x: sign, y: 0, z: 0, w: 0)
                return map.applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": row, "inputGVector": row, "inputBVector": row,
                    "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                    "inputBiasVector": CIVector(x: 1 - sign * k, y: 1 - sign * k, z: 1 - sign * k, w: 1),
                ]).applyingFilter("CIColorClamp")
            }
            let mask = edge(1).applyingFilter("CIMultiplyCompositing",
                                              parameters: [kCIInputBackgroundImageKey: edge(-1)])
            var layer = image.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: clear,
                kCIInputMaskImageKey: mask,
            ]).cropped(to: extent)
            let soft = sigma(ofSlice: slice)
            if soft > 0 { layer = layer.applyingGaussianBlur(sigma: soft).cropped(to: extent) }
            output = layer.composited(over: output)
        }
        return output.cropped(to: extent)
    }
}
