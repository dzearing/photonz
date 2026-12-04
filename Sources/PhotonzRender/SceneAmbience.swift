import CoreGraphics
import CoreImage
import Foundation
import PhotonzCore

// The set dressed with light (`SceneLight.window`, `.shimmer`, `.bounce`,
// `.haze`; task `the-set-is-dressed-with-light-not-clip-art-shape`): what a
// product shot's space is filled with instead of floating props. The light the
// scene already has throws all of it, so it comes from the same side as the
// shadows, turns with the light's angle and keys with it.
//
// Two small Metal programs, compiled once the way the live backdrops are
// (`LiveBackdrops.swift`):
//
// * `ambient_mask` draws, for one depth of the scene, how much window light
//   falls on each pixel, how much shimmer, and how much the room outside the
//   window is dimmed. The panes are a gobo through the light: a piece standing
//   forward catches them shifted toward the light by its depth, the way the
//   real pattern moves where it lands on something raised, so they bend over
//   it. The same program draws the haze in the air once for the whole frame.
// * `ambient_apply` lights the finished frame with that mask: window light and
//   shimmer MULTIPLY what is there (light falling on a surface scales what it
//   reflects), so dark words on a lit card stay as far from the card as they
//   were; haze and bounce are laid on top softly and kept off the middle.
//
// Everything is worked in the frame's height (one), so a thumbnail and a 4K
// export show the same pattern, and it moves only with the clock: slow drifts
// of a few percent of the frame a second, never a flicker.

enum SceneAmbience {

    nonisolated(unsafe) private static var compiled: (mask: CIColorKernel, apply: CIColorKernel)?
    nonisolated(unsafe) private static var failed = false
    private static let lock = NSLock()

    static var kernels: (mask: CIColorKernel, apply: CIColorKernel)? {
        lock.lock()
        defer { lock.unlock() }
        if let compiled { return compiled }
        guard !failed else { return nil }
        guard let made = try? CIKernel.kernels(withMetalString: source),
              let mask = made.first(where: { $0.name == "ambient_mask" }) as? CIColorKernel,
              let apply = made.first(where: { $0.name == "ambient_apply" }) as? CIColorKernel
        else {
            failed = true
            return nil
        }
        compiled = (mask, apply)
        return compiled
    }

    /// Where the light falls away to, in Core Image's y-up space.
    static func away(_ light: SceneLight) -> CGVector {
        let radians = light.angle * .pi / 180
        return CGVector(dx: -cos(radians), dy: -sin(radians))
    }

    /// How far a pattern thrown by the light slides per unit of height a
    /// surface stands off the set (the shadows' own tilt, `SceneLight.cast`).
    static func tilt(_ light: SceneLight) -> Double {
        light.altitude >= 90 ? 0 : 1 / tan(light.altitude * .pi / 180)
    }

    /// The mask for one depth: red the window light, green the shimmer, blue
    /// the haze, alpha how much the room outside the window is dimmed.
    /// `frame` is the picture's extent at the size the mask is drawn,
    /// `shift` how far the pattern slides there (that size's pixels).
    static func mask(_ light: SceneLight, frame: CGRect, shift: CGVector,
                     window: Bool = true, haze: Bool = false) -> CIImage? {
        guard let kernels else { return nil }
        let a = away(light)
        let seconds = Double(light.clockMS) / 1000
        let stretch = min(2.2, 1 / max(0.45, sin(light.altitude * .pi / 180)))
        let args: [Any] = [
            CIVector(x: window ? light.window : 0, y: window ? light.shimmer : 0, z: haze ? light.haze : 0,
                     w: seconds),
            CIVector(x: a.dx, y: a.dy, z: stretch, w: light.softness),
            CIVector(x: frame.minX, y: frame.minY, z: frame.width, w: frame.height),
            CIVector(x: shift.dx, y: shift.dy),
        ]
        return kernels.mask.apply(extent: frame, arguments: args)
    }

    /// The warm white the window lets in, and the cool of the room it falls
    /// into, as multipliers; the haze's own colour.
    static let sun = CIVector(x: 1.0, y: 0.965, z: 0.9, w: 1)
    static let room = CIVector(x: 0.97, y: 0.98, z: 1.0, w: 1)

    /// `base` lit by `mask` (both the picture's size), with `glow` the blurred
    /// picture for bounced light (or `base` itself where there is none).
    static func apply(_ base: CIImage, mask: CIImage, glow: CIImage, light: SceneLight) -> CIImage? {
        guard let kernels else { return nil }
        let amounts = CIVector(x: light.window, y: light.shimmer, z: light.bounce, w: light.haze)
        return kernels.apply.apply(extent: base.extent, arguments: [base, mask, glow, amounts, sun, room])
    }

    static let source = #"""
    #include <CoreImage/CoreImage.h>
    using namespace metal;

    namespace amb {
        inline float hash(float2 p) {
            p = fract(p * float2(123.34, 456.21));
            p += dot(p, p + 45.32);
            return fract(p.x * p.y);
        }
        inline float noise(float2 p) {
            float2 i = floor(p);
            float2 f = fract(p);
            float2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
            return mix(mix(hash(i), hash(i + float2(1, 0)), u.x),
                       mix(hash(i + float2(0, 1)), hash(i + float2(1, 1)), u.x), u.y);
        }
        // A soft band: 1 inside [-w, w], easing to 0 over `soft`.
        inline float band(float x, float w, float soft) {
            return 1.0 - smoothstep(w - soft, w + soft, fabs(x));
        }
        // Light bounced off moving water, the way it lies on a pool floor:
        // a net of bright rims round soft cells (the distance to the nearest
        // two of a set of slowly wandering points, F2 - F1), two nets at two
        // sizes drifting against each other so the pattern reforms rather
        // than slides.
        inline float cells(float2 p, float t) {
            float2 i = floor(p);
            float2 f = fract(p);
            float f1 = 8.0, f2 = 8.0;
            for (int y = -1; y <= 1; y++) {
                for (int x = -1; x <= 1; x++) {
                    float2 g = float2(float(x), float(y));
                    float2 h = float2(hash(i + g), hash(i + g + 17.3));
                    float2 o = 0.5 + 0.38 * sin(t * (0.5 + 0.5 * h) + 6.2831 * h);
                    float d = length(g + o - f);
                    if (d < f1) { f2 = f1; f1 = d; } else if (d < f2) { f2 = d; }
                }
            }
            return f2 - f1;
        }
        inline float caustic(float2 p, float t) {
            float a = cells(p, t);
            float b = cells(p * 1.9 + float2(4.1, 1.3), t * 1.3);
            float ra = 1.0 - smoothstep(0.0, 0.16, a);
            float rb = 1.0 - smoothstep(0.0, 0.12, b);
            return clamp(ra * 0.75 + rb * 0.45 * (0.5 + 0.5 * ra), 0.0, 1.0);
        }
    }

    // a: window, shimmer, haze, seconds
    // b: away.xy (y up), stretch, softness
    // f: frame origin.xy, width, height
    // s: shift.xy (pixels)
    extern "C" float4 ambient_mask(float4 a, float4 b, float4 f, float2 s,
                                   coreimage::destination d) [[stitchable]] {
        float H = f.w;
        float2 uv = (d.coord() - f.xy + s) / H;          // y up, height one
        float2 mid = float2(0.5 * f.z / H, 0.5);
        float2 away = normalize(b.xy + float2(1e-5, 0.0));
        float2 across = float2(-away.y, away.x);
        float t = a.w;
        float4 out = float4(0.0);

        if (a.x > 0.0 || a.y > 0.0) {
            // The window's light lands past the middle, away from the light,
            // and creeps slowly across the set as the sun moves.
            float2 centre = mid + away * 0.10 + across * (0.012 * t);
            float2 q = uv - centre;
            float u = dot(q, away) / b.z;                // along the light, shortened
            float v = dot(q, across) + u * 0.32;         // skewed, as a slanting sun throws it
            float soft = 0.006 + b.w * 0.03;
            // The whole window: three panes across, two down, with mullions.
            float frameMask = amb::band(v, 0.62, soft * 3.0) * amb::band(u, 0.42, soft * 3.0);
            float colW = 0.41, rowH = 0.42;
            float cv = fract((v + 0.615) / colW) * colW;
            float ru = fract((u + 0.42) / rowH) * rowH;
            float mullion = smoothstep(0.0, soft + 0.008, cv) * smoothstep(0.0, soft + 0.008, colW - cv)
                          * smoothstep(0.0, soft + 0.006, ru) * smoothstep(0.0, soft + 0.006, rowH - ru);
            // Air between the window and the set softens the far end a little.
            float panes = frameMask * mullion * (0.82 + 0.18 * amb::noise(float2(u, v) * 3.0 + t * 0.05));
            out.r = a.x * panes;
            out.a = a.x * (1.0 - frameMask * 0.85);

            if (a.y > 0.0) {
                // Shimmer: falls where the window light does when there is
                // one, else in a broad pool on the far side of the set.
                float pool = a.x > 0.0 ? max(panes, 0.25 * frameMask)
                                       : (1.0 - smoothstep(0.15, 0.75, length((uv - (mid + away * 0.18)) * float2(0.8, 1.2))));
                float2 p = (uv + across * (0.008 * t)) * 6.0;
                float c = amb::caustic(p, t * 0.6 + 20.0);
                out.g = a.y * pool * c;
            }
        }
        if (a.z > 0.0) {
            // Haze: brightest at the side the light comes from, thinning
            // across the frame, and kept off the middle where the subject is.
            float2 fromEdge = uv - mid;
            float lightSide = clamp(0.5 - dot(fromEdge, away) * 0.9, 0.0, 1.0);
            float r = length(fromEdge * float2(H / f.z * 1.6, 1.0));
            float aside = smoothstep(0.18, 0.62, r);
            float haze = lightSide * lightSide * (0.15 + 0.85 * aside);
            // Out of focus motes drifting through it.
            float motes = 0.0;
            for (int i = 0; i < 9; i++) {
                float fi = float(i);
                float2 seed = float2(amb::hash(float2(fi, 1.7)), amb::hash(float2(fi, 7.3)));
                float2 at = float2(seed.x * f.z / H, seed.y)
                          + across * (0.034 * t * (0.6 + seed.y)) + float2(0.0, 0.018 * t * (0.5 + seed.x));
                at = float2(fract(at.x / (f.z / H)) * (f.z / H), fract(at.y));
                float size = 0.03 + 0.05 * amb::hash(float2(fi, 3.1));
                float dd = length(uv - at) / size;
                // A soft round glow, brightest in its middle: never a ring.
                float disc = 1.0 - smoothstep(0.0, 1.0, dd);
                disc *= disc;
                motes += disc * (0.35 + 0.65 * amb::hash(float2(fi, 9.9)));
            }
            // The haze itself breathes a little, as lit air does.
            float breathe = 0.72 + 0.28 * sin(t * 1.2 + uv.x * 2.5);
            out.b = a.z * clamp(haze * 0.9 * breathe + motes * 1.2 * aside, 0.0, 1.0);
        }
        return out;
    }

    // m: the mask (r window, g shimmer, b haze, a room dim)
    // g: the picture blurred wide, for bounced light
    // k: window, shimmer, bounce, haze amounts
    extern "C" float4 ambient_apply(coreimage::sample_t base, coreimage::sample_t m, coreimage::sample_t g,
                                    float4 k, float4 sun, float4 room) [[stitchable]] {
        if (base.a <= 0.0) { return base; }
        float3 c = base.rgb / base.a;
        // Light on a surface scales what it reflects.
        // The room outside the window a little dimmer and cooler, the panes
        // and the shimmer a warm light added to it.
        float3 lit = mix(float3(1.0), room.rgb * 0.80, clamp(m.a, 0.0, 1.0))
                   + sun.rgb * (0.34 * m.r + 0.50 * m.g);
        c = clamp(c * lit, 0.0, 1.0);
        // Bounced colour: light from what is near falling on each surface,
        // so it tints what is there by the neighbours' colour and lifts its
        // middle tones, never its blacks (dark words stay dark).
        float3 bounce = clamp(g.rgb / max(g.a, 1e-4), 0.0, 1.0);
        float bl = max(dot(bounce, float3(0.2126, 0.7152, 0.0722)), 1e-3);
        float3 tint = clamp(bounce / bl, 0.0, 2.0);
        c = c * mix(float3(1.0), tint, 0.45 * k.z);
        // A brighter neighbour lights a darker surface beside it. Dark ink
        // (words) is never lifted: the lift fades out below mid tones.
        float3 lift = max(bounce - c, float3(0.0)) * (0.9 * k.z);
        c = c + lift * smoothstep(0.06, 0.4, c);
        // Haze in the air in front: a warm light laid over, softly.
        float h = clamp(m.b, 0.0, 1.0) * 0.55;
        c = c + (sun.rgb - c) * h;
        return float4(clamp(c, 0.0, 1.0) * base.a, base.a);
    }
    """#
}

extension SceneLighting {

    /// The finished frame (`picture`, the canvas's extent) lit by the light's
    /// window, shimmer, bounce and haze. Each depth catches the window's panes
    /// shifted by how far it stands forward, cut to where that depth shows.
    func ambience(over finished: CIImage, extent: CGRect) -> CIImage {
        guard light.window > 0 || light.shimmer > 0 || light.bounce > 0 || light.haze > 0 else { return finished }
        // Bounce reads the finished frame twice (spread wide, and lit), so it
        // is drawn once and held: a heavy frame drawn twice cost a reel 50
        // percent more per frame (measured on the Photonz reel, 2026-12-04).
        let picture = light.bounce > 0 ? finished.insertingIntermediate(cache: false) : finished
        let scale = Self.workingScale
        let small = CGRect(x: extent.minX * scale, y: extent.minY * scale,
                           width: extent.width * scale, height: extent.height * scale)
        let a = SceneAmbience.away(light)
        let tilt = SceneAmbience.tilt(light)
        var masks: CIImage?
        if light.window > 0 || light.shimmer > 0 {
            if tiers.isEmpty {
                masks = SceneAmbience.mask(light, frame: small, shift: .zero)
            }
            for tier in tiers {
                // The pattern a surface `depth` forward catches is the one the
                // set would have caught further along the light.
                let reach = tier.depth * tilt * Double(scale)
                guard let onTier = SceneAmbience.mask(light, frame: small,
                                                      shift: CGVector(dx: a.dx * reach, dy: a.dy * reach))
                else { continue }
                let cut = onTier.applyingFilter("CIBlendWithAlphaMask", parameters: [
                    kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: small),
                    kCIInputMaskImageKey: tier.shows,
                ])
                masks = masks.map {
                    cut.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: $0])
                } ?? cut
            }
        }
        if light.haze > 0, let haze = SceneAmbience.mask(light, frame: small, shift: .zero, window: false, haze: true) {
            masks = masks.map {
                haze.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: $0])
            } ?? haze
        }
        let mask = (masks ?? CIImage(color: .clear))
            .cropped(to: small)
            .transformed(by: CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
            .cropped(to: extent)
        // Bounced light: the picture's own colours, spread wide.
        let glow: CIImage
        if light.bounce > 0 {
            let down: CGFloat = 0.125
            // It sways a little with the light, so a still set still breathes.
            let seconds = Double(light.clockMS) / 1000
            let sway = extent.height * 0.12
            glow = picture.clampedToExtent()
                .transformed(by: CGAffineTransform(translationX: sway * sin(seconds * 0.7),
                                                   y: sway * 0.6 * cos(seconds * 0.55)))
                .transformed(by: CGAffineTransform(scaleX: down, y: down))
                .applyingGaussianBlur(sigma: Double(extent.height * down) * 0.06)
                .transformed(by: CGAffineTransform(scaleX: 1 / down, y: 1 / down))
                .cropped(to: extent)
        } else {
            glow = picture
        }
        return SceneAmbience.apply(picture, mask: mask, glow: glow, light: light)?.cropped(to: extent) ?? picture
    }
}
