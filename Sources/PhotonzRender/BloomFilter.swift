import CoreGraphics
import CoreImage
import Foundation
import PhotonzCore

// The Bloom effect, drawn (`BloomEffect` in PhotonzCore says what it is).
//
// The glow and the halation are the camera's own (`LensGlow`): one routine
// for both, so a look's bloom and a lit scene's bloom are the same light.
// The fringe is a lens's chromatic aberration: red drawn a hair bigger and
// blue a hair smaller about the middle of the picture, so nothing moves in
// the middle and a bright edge near a corner splits into red outside and
// blue inside, as a real lens does.
//
// Cost on the composite path: only a layer wearing a Bloom takes it. The
// glow is LensGlow's three blurs and two small kernels; the fringe is two
// resampled copies added back, folded by Core Image into one pass.

public enum BloomFilter {

    /// How much bigger red is drawn than the picture at Fringe 100, as a
    /// share: about eight pixels at the edge of a 1080p frame.
    static let fringeReach: CGFloat = 0.008

    /// `image` with `bloom` over it, measured on the image's own extent.
    public static func bloomed(_ image: CIImage, by bloom: BloomEffect) -> CIImage {
        let extent = image.extent
        guard bloom.paints, !extent.isInfinite, !extent.isEmpty else { return image }
        var out = image
        if bloom.amount > 0 || bloom.halation > 0 {
            out = LensGlow.glow(over: out, extent: extent, bloom: bloom.amount, halation: bloom.halation)
        }
        if bloom.fringe > 0 {
            out = fringed(out, extent: extent, share: CGFloat(bloom.fringe / 100) * fringeReach)
        }
        return out.cropped(to: extent)
    }

    nonisolated(unsafe) private static var compiled: CIColorKernel?
    nonisolated(unsafe) private static var failed = false
    private static let lock = NSLock()

    static var mixKernel: CIColorKernel? {
        lock.lock()
        defer { lock.unlock() }
        if let compiled { return compiled }
        guard !failed else { return nil }
        guard let made = try? CIKernel.kernels(withMetalString: source),
              let kernel = made.first(where: { $0.name == "fringe_mix" }) as? CIColorKernel
        else {
            failed = true
            return nil
        }
        compiled = kernel
        return compiled
    }

    static let source = #"""
    #include <CoreImage/CoreImage.h>
    using namespace metal;

    extern "C" float4 fringe_mix(coreimage::sample_t red, coreimage::sample_t base,
                                 coreimage::sample_t blue) [[stitchable]] {
        return float4(red.r, base.g, blue.b, base.a);
    }
    """#

    static func fringed(_ image: CIImage, extent: CGRect, share: CGFloat) -> CIImage {
        guard share > 0 else { return image }
        let held = image.clampedToExtent().samplingLinear()
        func scaled(_ by: CGFloat) -> CIImage {
            held.transformed(by: CGAffineTransform(translationX: extent.midX, y: extent.midY)
                .scaledBy(x: by, y: by)
                .translatedBy(x: -extent.midX, y: -extent.midY))
        }
        guard let mix = mixKernel else { return image }
        // Red from the bigger copy, blue from the smaller, green and coverage
        // from the picture itself, all as stored (premultiplied) values.
        return mix.apply(extent: extent, arguments: [scaled(1 + share), image, scaled(1 - share)])?
            .cropped(to: extent) ?? image
    }
}
