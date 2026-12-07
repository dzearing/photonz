import CoreGraphics
import CoreImage
import Foundation
import PhotonzCore

// Bloom and halation from the camera (`SceneCamera.bloom`, `.halation`; task
// `light-shafts-and-lens-effects-drawn-per-pixel-go`): what a lens and film
// do to the brightest parts of the frame. Bloom spreads a soft glow round
// them, the way white words and lit edges glow on a dark set in a launch
// film; halation is film's warm red fringe round a bright edge, light that
// went through the emulsion and came back.
//
// Drawn over the finished frame, after the light's shafts (so bright shafts
// bloom too), in two small Metal programs compiled once the way the shafts'
// are (`LightShafts.swift`):
//
// * `glow_bright` keeps only what is brightest, with a soft knee so nothing
//   switches on at a hard level: a mix of how bright a point is to the eye
//   and its brightest channel, so a saturated accent glows as well as white.
//   The knee reads the brightest point next to each one, not the point
//   itself, so the half-covered pixels along a bright piece's edge count in
//   full: a piece creeping a fraction of a pixel a frame glows the same on
//   every frame instead of breathing as its edges cross the pixels.
// * Core Image's own Gaussian blur spreads that at three sizes, a tight
//   core, a middle and a wide one, each a share of the frame's height so the
//   glow is the same at every size the frame is drawn (preview or export).
// * `glow_apply` lays the bloom on as light (a screen), and the halation as
//   the tight-to-middle spread tinted a film red: on a bright part a screen
//   has no room left, so it shows as a fringe round it.
//
// What glows is picked at the frame's own size, never from a half-size
// copy: a copy of the whole frame puts the knee on a two pixel grid, and a
// piece drifting half a pixel a frame then glows more on every other frame
// (measured: 5.8 percent against the glide bar's 0.5). The tight spread is
// worked at full size too; only the middle and wide ones, tens of pixels
// across, are spread from a filtered half-size copy of what glows, which
// keeps a piece's light the same amount wherever it falls on the pixels.

enum LensGlow {

    struct Kernels {
        var bright: CIKernel
        var apply: CIColorKernel
    }

    nonisolated(unsafe) private static var compiled: Kernels?
    nonisolated(unsafe) private static var failed = false
    private static let lock = NSLock()

    static var kernels: Kernels? {
        lock.lock()
        defer { lock.unlock() }
        if let compiled { return compiled }
        guard !failed else { return nil }
        guard let made = try? CIKernel.kernels(withMetalString: source),
              let bright = made.first(where: { $0.name == "glow_bright" }),
              let apply = made.first(where: { $0.name == "glow_apply" }) as? CIColorKernel
        else {
            failed = true
            return nil
        }
        compiled = Kernels(bright: bright, apply: apply)
        return compiled
    }

    /// Where the knee starts and ends, in linear light: below the first
    /// nothing glows, above the second all of it does.
    static let knee: (from: CGFloat, to: CGFloat) = (0.42, 0.92)
    /// The three spreads, as shares of the frame's height (a Gaussian's
    /// sigma).
    static let spreads: (tight: CGFloat, middle: CGFloat, wide: CGFloat) = (0.005, 0.016, 0.05)
    /// How much of each spread the bloom is made of.
    static let mix: (tight: CGFloat, middle: CGFloat, wide: CGFloat) = (0.45, 0.35, 0.45)
    /// How bright the bloom is at a hundred percent.
    static let bloomGain: CGFloat = 1.0
    /// How bright the halation is at a hundred percent, and its film red.
    static let halationGain: CGFloat = 0.2
    static let halationTint = CIVector(x: 1.0, y: 0.28, z: 0.08, w: 1)

    /// The finished frame with the lens's glow over it: `bloom` and
    /// `halation` as the camera's percents.
    static func glow(over finished: CIImage, extent: CGRect, bloom: Double, halation: Double) -> CIImage {
        let bloomShare = min(max(bloom, 0), SceneCamera.mostGlow) / SceneCamera.mostGlow
        let halationShare = min(max(halation, 0), SceneCamera.mostGlow) / SceneCamera.mostGlow
        guard bloomShare > 0 || halationShare > 0, extent.height >= 2, let kernels else { return finished }
        // Drawn once and read from there: what glows reads nine points round
        // each one, and without this every one of the nine re-draws the
        // whole picture beneath (a look's grade track is lensing every track
        // under it, transitions and titles and all). A look over the
        // reference edit dropped 7 to 16 frames a minute while it played,
        // and none with this.
        let frame = finished.cropped(to: extent).insertingIntermediate(cache: false)
        guard let bright = kernels.bright.apply(extent: extent, roiCallback: { _, rect in
            rect.insetBy(dx: -1, dy: -1)
        }, arguments: [
            frame.clampedToExtent(), CIVector(x: knee.from, y: knee.to),
        ]) else { return finished }

        // Spread clamped at the frame's edge, so a bright part touching it
        // does not fade into the dark beyond.
        let held = bright.clampedToExtent()
        let tight = held.applyingGaussianBlur(sigma: Double(max(0.5, spreads.tight * extent.height)))
            .cropped(to: extent)
        // The middle and wide spreads are worked from a half-size copy of
        // what glows, filtered down (so a piece's light keeps its amount as
        // it crosses the pixels; the knee was already read at full size) and
        // laid back over the frame smoothly. Their spreads are tens of
        // pixels, so the half-size grid is lost in them; at the reference
        // edit's 3456 by 2234 the whole glow fell from 14 ms to about 1 ms a
        // frame (task `a-finish-pass-for-the-whole-edit-one-look-with-g`),
        // where full size had a look drop frames while it played.
        let half = bright.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: 0.5])
            .clampedToExtent()
        let back = CGAffineTransform(scaleX: 2, y: 2)
        func spread(_ share: CGFloat) -> CIImage {
            half.applyingGaussianBlur(sigma: Double(max(0.5, share * extent.height / 2)))
                .transformed(by: back).cropped(to: extent)
        }
        let middle = spread(spreads.middle)
        let wide = spread(spreads.wide)
        return kernels.apply.apply(extent: frame.extent, arguments: [
            frame, tight, middle, wide,
            CIVector(x: mix.tight, y: mix.middle, z: mix.wide, w: 0),
            CIVector(x: CGFloat(bloomShare) * bloomGain, y: CGFloat(halationShare) * halationGain, z: 0, w: 0),
            halationTint,
        ]) ?? finished
    }

    static let source = #"""
    #include <CoreImage/CoreImage.h>
    using namespace metal;

    namespace glw {
        inline float level(float4 s) {
            float luma = dot(s.rgb, float3(0.2126, 0.7152, 0.0722));
            float most = max(s.r, max(s.g, s.b));
            return 0.6 * luma + 0.4 * most;
        }
    }

    // knee: (from, to) in linear light
    extern "C" float4 glow_bright(coreimage::sampler src, float2 knee,
                                  coreimage::destination d) [[stitchable]] {
        float2 p = d.coord();
        float4 s = src.sample(src.transform(p));
        // The brightest level next to this point, so an edge pixel a piece
        // half covers is weighed like the piece.
        float near = 0.0;
        for (int y = -1; y <= 1; y++) {
            for (int x = -1; x <= 1; x++) {
                near = max(near, glw::level(src.sample(src.transform(p + float2(x, y)))));
            }
        }
        float w = smoothstep(knee.x, knee.y, near);
        return s * w;
    }

    // mix: how much of the tight, middle and wide spreads the bloom is
    // amount: bloom, halation; tint: the halation's film red
    extern "C" float4 glow_apply(coreimage::sample_t base, coreimage::sample_t tight, coreimage::sample_t middle, coreimage::sample_t wide,
                                 float4 mix, float4 amount, float4 tint) [[stitchable]] {
        float3 bloom = (tight.rgb * mix.x + middle.rgb * mix.y + wide.rgb * mix.z) * amount.x;
        // Halation: the light that spread past a bright edge, in film red.
        // On the bright part itself a screen has no room left, so it shows
        // as a fringe round it.
        float3 spill = tight.rgb * 0.3 + middle.rgb * 0.7;
        float lit = dot(spill, float3(0.2126, 0.7152, 0.0722));
        float3 halation = tint.rgb * lit * amount.y;
        float3 l = clamp(bloom + halation, 0.0, 1.0);
        float most = max(l.r, max(l.g, l.b));
        // A screen, in premultiplied terms: light added where there is room.
        float3 c = base.rgb + l * (base.a - base.rgb) + l * (1.0 - base.a);
        float a = base.a + most * (1.0 - base.a);
        return float4(c, a);
    }
    """#
}
