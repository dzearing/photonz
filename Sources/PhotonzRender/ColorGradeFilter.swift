import CoreGraphics
import CoreImage
import Foundation
import PhotonzCore

// A colour grade, drawn (`ColorGradeEffect` in PhotonzCore says what it is).
//
// Three of Core Image's own filters, each only when a value it answers for is
// off its middle: exposure first, as a camera's would be, then the white
// balance, then contrast and saturation together. A grade with every value at
// its middle never reaches here (`LayerStyle.colorGrade` is nil), so a clip
// with its sliders put back is drawn exactly as it was.
//
// Cost on the composite path: per-pixel colour kernels Core Image folds into
// one pass with whatever reads the picture, so no extra buffer. Measured with
// the render tests' frame and on a 1920x1080 frame in the commit note.

public enum ColorGradeFilter {

    /// How far Temperature at its ends moves the white point, in mireds (a
    /// million over the kelvin), the scale a white point moves evenly on: 100
    /// mireds either side of daylight is about 3900K warm and 18600K cool, as
    /// orange and as blue as each other, Lumetri's two ends. Measured on a
    /// grey card before building: red over blue moves 55 levels either way.
    static let miredsAtTheEnds: CGFloat = 100
    /// How far Tint at its ends moves along the green to magenta axis.
    static let tintPerStep: CGFloat = 0.5
    /// Daylight, the white point the recording is taken to have.
    static let daylight: CGFloat = 6500

    /// `image` with `grade` applied to its colours. Transparent pixels stay
    /// transparent: every filter here works on colour, not coverage.
    public static func graded(_ image: CIImage, by grade: ColorGradeEffect, linearLight: Bool = true) -> CIImage {
        guard grade.paints else { return image }
        var image = image
        if grade.exposure != 0 {
            image = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: grade.exposure])
        }
        if grade.temperature != 0 || grade.tint != 0 {
            // Warmer is a LOWER target white: the picture is told the light it
            // was taken in is bluer than it is, and so is warmed to make up
            // for it. Magenta is the negative end of Core Image's tint axis.
            let mireds = 1_000_000 / daylight + CGFloat(grade.temperature) / 100 * miredsAtTheEnds
            let target = CIVector(x: 1_000_000 / mireds, y: -CGFloat(grade.tint) * tintPerStep)
            image = image.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: daylight, y: 0),
                "inputTargetNeutral": target
            ])
        }
        if grade.contrast != 0 || grade.saturation != 100 {
            // Contrast at its ends halves or half again the slope about the
            // middle grey: flat, never a grey card; punchy, never posterised.
            image = image.applyingFilter("CIColorControls", parameters: [
                kCIInputContrastKey: 1 + grade.contrast / 200,
                kCIInputSaturationKey: grade.saturation / 100,
                kCIInputBrightnessKey: 0
            ])
        }
        if !grade.hasNoTones || grade.accent > 0 || grade.vignette > 0 {
            image = looked(image, by: grade, linearLight: linearLight)
        }
        return image
    }

    // MARK: The look's values: tone wheels, one kept colour, vignette

    /// How far Lift at its ends moves black, in stored values.
    static let liftReach: Float = 0.35
    /// How far Gain at its ends moves white, as a share.
    static let gainReach: Float = 0.5
    /// How many stops of gamma Gamma at its ends is: at 100 the middle grey is
    /// lifted by the power of a half.
    static let gammaStops: Float = 1
    /// How much of the way to black a corner falls at Vignette 100.
    static let vignetteDepth: Float = 0.8
    /// How far round the colour wheel the accent keeps its colour in full,
    /// and where it has let go of it entirely, in degrees either side.
    static let accentKept: (full: Float, none: Float) = (28, 60)

    nonisolated(unsafe) private static var compiled: CIColorKernel?
    nonisolated(unsafe) private static var failed = false
    private static let lock = NSLock()

    static var kernel: CIColorKernel? {
        lock.lock()
        defer { lock.unlock() }
        if let compiled { return compiled }
        guard !failed else { return nil }
        guard let made = try? CIKernel.kernels(withMetalString: source),
              let kernel = made.first(where: { $0.name == "look_grade" }) as? CIColorKernel
        else {
            failed = true
            return nil
        }
        compiled = kernel
        return compiled
    }

    /// Lift, gamma and gain, the one kept colour and the vignette, in one
    /// per-pixel pass worked on stored values (the numbers a colourist's
    /// wheels move), however the picture is being composited. The vignette
    /// is measured from the middle of `image`'s own extent, which on a grade
    /// track is the frame.
    static func looked(_ image: CIImage, by grade: ColorGradeEffect, linearLight: Bool) -> CIImage {
        let extent = image.extent
        guard !extent.isInfinite, !extent.isEmpty, let kernel else { return image }
        let tones = CIVector(x: CGFloat(Float(grade.lift / 100) * liftReach),
                             y: CGFloat(pow(2, -Float(grade.gamma / 100) * gammaStops)),
                             z: CGFloat(1 + Float(grade.gain / 100) * gainReach),
                             w: CGFloat(Float(grade.vignette / 100) * vignetteDepth))
        let accent = CIVector(x: CGFloat(grade.accentHue / 360), y: CGFloat(grade.accent / 100),
                              z: CGFloat(accentKept.full / 360), w: CGFloat(accentKept.none / 360))
        let frame = CIVector(x: extent.midX, y: extent.midY,
                             z: max(1, extent.width / 2), w: max(1, extent.height / 2))
        return kernel.apply(extent: extent, arguments: [
            image, tones, accent, frame, linearLight ? 1.0 : 0.0,
        ]) ?? image
    }

    static let source = #"""
    #include <CoreImage/CoreImage.h>
    using namespace metal;

    namespace lk {
        inline float3 encode(float3 c) {
            float3 lo = c * 12.92;
            float3 hi = 1.055 * pow(max(c, 0.0), float3(1.0 / 2.4)) - 0.055;
            return select(hi, lo, c <= 0.0031308);
        }
        inline float3 decode(float3 c) {
            float3 lo = c / 12.92;
            float3 hi = pow(max((c + 0.055) / 1.055, 0.0), float3(2.4));
            return select(hi, lo, c <= 0.04045);
        }
        // Hue as a share of the wheel, nought red.
        inline float hue(float3 c) {
            float most = max(c.r, max(c.g, c.b));
            float least = min(c.r, min(c.g, c.b));
            float span = most - least;
            if (span <= 1e-5) return 0.0;
            float h;
            if (most == c.r) h = (c.g - c.b) / span;
            else if (most == c.g) h = 2.0 + (c.b - c.r) / span;
            else h = 4.0 + (c.r - c.g) / span;
            h /= 6.0;
            return h < 0.0 ? h + 1.0 : h;
        }
    }

    // tones: lift, gamma's power, gain, vignette depth
    // accent: kept hue, strength, full and none (shares of the wheel)
    // frame: middle x, y and half width, half height
    extern "C" float4 look_grade(coreimage::sample_t s, float4 tones, float4 accent, float4 frame,
                                 float linearLight, coreimage::destination d) [[stitchable]] {
        if (s.a <= 0.0) return s;
        float3 c = s.rgb / s.a;
        if (linearLight > 0.5) c = lk::encode(c);
        // Lift raises black and leaves white; gain moves white and leaves
        // black; the gamma bends the middle with both ends held.
        c = c * tones.z + tones.x * (1.0 - c);
        c = pow(clamp(c, 0.0, 1.0), float3(tones.y));
        if (accent.y > 0.0) {
            float h = lk::hue(c);
            float away = abs(h - accent.x);
            away = min(away, 1.0 - away);
            float keep = 1.0 - smoothstep(accent.z, accent.w, away);
            float luma = dot(c, float3(0.2126, 0.7152, 0.0722));
            c = luma + (c - luma) * (1.0 - accent.y * (1.0 - keep));
        }
        if (tones.w > 0.0) {
            float2 p = (d.coord() - frame.xy) / frame.zw;
            float r = length(p) * 0.70710678;
            c *= 1.0 - tones.w * smoothstep(0.3, 1.0, r);
        }
        if (linearLight > 0.5) c = lk::decode(c);
        return float4(c * s.a, s.a);
    }
    """#
}
