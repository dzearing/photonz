import CoreGraphics
import CoreImage
import Foundation
import PhotonzCore

/// A layer's Material drawn (`MaterialEffect`): what the layer paints, lit as
/// a rounded solid by the scene light.
///
/// The solid's surface is worked out from the layer's own coverage, so it
/// works on whatever drew it (a circle, a pill, a ring, a word): the coverage
/// is blurred by half the curve, and how far that blur has risen from the
/// edge is read as how far up a quarter circle the surface has climbed. That
/// gives a rim that drops away at the outline and a top that levels off
/// `curve` in, a sphere out of a disc and a block out of a box with a small
/// curve. The surface's slope, read across a few pixels, is the direction it
/// faces, and the scene light lights it: brighter facing the light, darker
/// away, with a highlight where it faces halfway between the light and the
/// eye (glossy) and a lit rim along the edge facing the light (frosted).
///
/// The flat top keeps exactly the colour the layer was painted, so a colour
/// picked in the panel is the colour of the solid where it faces the camera.
/// The blur is worked a step down in size for a wide curve: the surface is
/// smooth by construction, so nothing in it changes across a few pixels.
///
/// Coverage is never touched: the outline of the layer is the outline of the
/// solid, so its shadows, rings and hit area all stay where they were.
enum MaterialShading {

    /// How the light catches each finish: the share of light that reaches a
    /// surface facing away (ambient), the highlight's tightness and strength,
    /// the lit rim's strength, and how far the colour is milked towards white.
    struct Look {
        var ambient: Float
        var shinePower: Float
        var shine: Float
        var rim: Float
        var milk: Float
        /// How strong the soft diagonal sheen across the face is: only a pane
        /// has one, a broad band a third of the way in from the light's corner
        /// with a thin brighter streak behind it, the way light lies across a
        /// sheet of glass.
        var sheen: Float = 0

        static func of(_ finish: MaterialFinish) -> Look {
            switch finish {
            case .matte: return Look(ambient: 0.28, shinePower: 1, shine: 0, rim: 0, milk: 0)
            case .glossy: return Look(ambient: 0.28, shinePower: 48, shine: 1.0, rim: 0.12, milk: 0)
            case .frosted: return Look(ambient: 0.55, shinePower: 6, shine: 0.3, rim: 0.75, milk: 0.16)
            case .glass: return Look(ambient: 0.6, shinePower: 10, shine: 0.4, rim: 1.0, milk: 0, sheen: 0.09)
            }
        }
    }

    /// The widest blur, in working pixels, run at full size before the blur
    /// steps down.
    static let widestBlurAtFullSize: CGFloat = 6

    // Core Image kernels are immutable once made and Apple documents them as
    // safe to apply from any thread; the type is simply not marked Sendable,
    // so the one made is guarded by hand.
    nonisolated(unsafe) private static var compiled: CIKernel?
    nonisolated(unsafe) private static var failed = false
    private static let lock = NSLock()

    static var kernel: CIKernel? {
        lock.lock()
        defer { lock.unlock() }
        if let compiled { return compiled }
        guard !failed else { return nil }
        guard let made = try? CIKernel.kernels(withMetalString: source),
              let shade = made.first(where: { $0.name == "materialShade" }) else {
            failed = true
            return nil
        }
        compiled = shade
        return shade
    }

    /// `image` lit as a solid. `pixelsPerPoint` turns the material's curve
    /// (points) into pixels; `boxPoints` is the layer's own box in points,
    /// which caps the curve at half its shorter side. `rotation` is the
    /// layer's own turn (radians, clockwise on screen) and the flips its own
    /// mirrors, so the light stays where the scene has it as the layer turns
    /// under it. `turn` is the layer's turn in space, which its picture is
    /// carried through afterwards: the light is worked out on the face as it
    /// will stand, so the lit edge and the sheen follow a keyed tip or swing.
    static func shaded(_ image: CIImage, material: MaterialEffect, light: SceneLight,
                       boxPoints: CGSize, pixelsPerPoint: CGFloat, rotation: CGFloat = 0,
                       flipHorizontal: Bool = false, flipVertical: Bool = false,
                       turn: Matrix3? = nil) -> CIImage {
        let extent = image.extent
        guard material.paints, !extent.isInfinite, !extent.isNull, !extent.isEmpty,
              pixelsPerPoint > 0, pixelsPerPoint.isFinite, let kernel else { return image }
        let curve = CGFloat(material.curve(forBox: boxPoints)) * pixelsPerPoint
        guard curve >= 1 else { return image }

        // The surface: the coverage blurred by half the curve, a step down
        // in size where the blur is wide.
        let sigma = curve / 2
        let down = max(1, min(sigma / widestBlurAtFullSize, 16))
        var soft = image
        if down > 1 {
            soft = soft.samplingLinear().transformed(by: CGAffineTransform(scaleX: 1 / down, y: 1 / down))
        }
        soft = soft.applyingGaussianBlur(sigma: Double(sigma / down))
        if down > 1 {
            soft = soft.samplingLinear().transformed(by: CGAffineTransform(scaleX: down, y: down))
        }
        let step = max(1, (sigma / 3).rounded())

        let degrees = Double(rotation) * 180 / .pi
        var direction = MaterialEffect.lightDirection(light, layerRotationDegrees: degrees, turn: turn)
        var resting = MaterialEffect.lightDirection(light, layerRotationDegrees: degrees)
        var eye = MaterialEffect.viewDirection(layerRotationDegrees: degrees, turn: turn)
        if flipHorizontal { direction.x = -direction.x; resting.x = -resting.x; eye.x = -eye.x }
        if flipVertical { direction.y = -direction.y; resting.y = -resting.y; eye.y = -eye.y }
        let look = Look.of(material.finish)
        // The sheen runs across the face from the corner nearest the light,
        // measured on the layer's own box (`boxPoints`) about the middle of
        // the picture.
        let across = hypot(resting.x, resting.y)
        let sheenAxis = across > 1e-6 ? CGPoint(x: resting.x / across, y: resting.y / across) : CGPoint(x: -0.7071, y: 0.7071)
        let halfReach = (abs(sheenAxis.x) * boxPoints.width + abs(sheenAxis.y) * boxPoints.height) / 2 * pixelsPerPoint
        let sheenCentre = GlassSlab.sheenCentre(light: direction, eye: eye, squareOn: resting)
        let arguments: [Any] = [
            image, soft,
            CIVector(x: direction.x, y: direction.y, z: direction.z),
            CIVector(x: step, y: curve, z: CGFloat(look.shinePower), w: CGFloat(look.shine)),
            CIVector(x: CGFloat(look.ambient), y: CGFloat(look.rim), z: CGFloat(look.milk), w: CGFloat(look.sheen)),
            CIVector(x: extent.midX, y: extent.midY, z: max(halfReach, 1), w: CGFloat(sheenCentre)),
            CIVector(x: sheenAxis.x, y: sheenAxis.y),
        ]
        let shaded = kernel.apply(extent: extent, roiCallback: { index, rect in
            index == 1 ? rect.insetBy(dx: -step - 1, dy: -step - 1) : rect
        }, arguments: arguments)
        return shaded ?? image
    }

    static let source = #"""
    #include <CoreImage/CoreImage.h>

    namespace material {
        // How steeply the surface climbs for a rise in blurred coverage, at
        // coverage `s`: half covered is the outline, where the surface stands
        // straight up (held to a steep finite slope), and it levels off where
        // the blur is full. The surface is a quarter circle in between.
        inline float climb(float s) {
            float t = clamp((s - 0.5) * 2.0, 0.0, 1.0);
            float u = 1.0 - t;
            return 2.0 * min(u / sqrt(max(1.0 - u * u, 0.0001)), 6.0);
        }
    }

    extern "C" float4 materialShade(coreimage::sampler src, coreimage::sampler soft, float3 L, float4 p,
                                    float4 look, float4 sheenAt, float2 sheenAxis,
                                    coreimage::destination dest) [[stitchable]] {
        float2 dc = dest.coord();
        float4 c = src.sample(src.transform(dc));
        if (c.a <= 0.0) { return c; }
        float stepPx = p.x;
        float height = p.y;
        // The slope of the blurred coverage, which is smooth everywhere, times
        // how steeply the surface climbs for it here: read this way rather
        // than as differences of the surface itself, the reading never
        // straddles the outline, so no seam is drawn a step in from it.
        float s0 = soft.sample(soft.transform(dc)).a;
        float sl = soft.sample(soft.transform(dc + float2(-stepPx, 0.0))).a;
        float sr = soft.sample(soft.transform(dc + float2(stepPx, 0.0))).a;
        float sd = soft.sample(soft.transform(dc + float2(0.0, -stepPx))).a;
        float su = soft.sample(soft.transform(dc + float2(0.0, stepPx))).a;
        float k = height * material::climb(s0) / (2.0 * stepPx);
        float gx = (sr - sl) * k;
        float gy = (su - sd) * k;
        float3 n = normalize(float3(-gx, -gy, 1.0));

        // Lit, against how a flat top facing the camera is lit, so the top
        // keeps the colour it was painted.
        float ambient = look.x;
        float flatLit = ambient + (1.0 - ambient) * max(L.z, 0.05);
        float lit = (ambient + (1.0 - ambient) * max(dot(n, L), 0.0)) / flatLit;
        float3 rgb = c.rgb * lit;

        // The highlight, only where the surface turns towards it: a flat top
        // takes none, so the top keeps its colour.
        float3 H = normalize(L + float3(0.0, 0.0, 1.0));
        float power = max(p.z, 1.0);
        float flatShine = pow(max(H.z, 0.0), power);
        float shine = max(pow(max(dot(n, H), 0.0), power) - flatShine, 0.0) / max(1.0 - flatShine, 0.001) * p.w;

        // The rim: the edge, brightest where it faces the light.
        float edge = 1.0 - n.z;
        float2 toLight = L.xy / max(length(L.xy), 0.0001);
        float2 facing2 = n.xy / max(length(n.xy), 0.0001);
        float facing = max(dot(facing2, toLight), 0.0);
        float rim = pow(edge, 1.2) * (0.25 + 0.75 * facing) * look.y;

        rgb = mix(rgb, float3(c.a), look.z);
        rgb += (shine + rim) * c.a;

        // The sheen: a broad soft band across the face, a third of the way in
        // from the light's corner, and a thin streak behind it, both laid on
        // like light on glass (towards white, never darker).
        if (look.w > 0.0) {
            float u = 0.5 - 0.5 * dot(dc - sheenAt.xy, sheenAxis) / sheenAt.z;
            float du = u - sheenAt.w;
            float band = exp(-du * du / (2.0 * 0.16 * 0.16));
            float dv = u - (sheenAt.w + 0.2);
            float streak = 0.7 * exp(-dv * dv / (2.0 * 0.02 * 0.02));
            float sheen = clamp((band + streak) * look.w, 0.0, 1.0);
            rgb += (float3(c.a) - rgb) * sheen;
        }
        rgb = min(max(rgb, float3(0.0)), float3(c.a));
        return float4(rgb, c.a);
    }
    """#
}
