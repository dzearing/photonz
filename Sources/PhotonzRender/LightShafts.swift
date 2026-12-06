import CoreGraphics
import CoreImage
import Foundation
import PhotonzCore

// Light shafts from the scene light (`SceneLight.shafts`; task
// `light-shafts-and-lens-effects-drawn-per-pixel-go`): god rays streaming
// from where the light stands across the frame, cut by the pieces in front of
// it, so every piece leaves a darker gap in the rays behind it and the gaps
// follow the pieces as they move.
//
// The standard screen-space technique (a radial blur of an occlusion mask
// toward the light's place on screen), in two small Metal programs compiled
// once the way the set's ambience is (`SceneAmbience.swift`):
//
// * `shaft_march` gathers, for each point, how much of the line back toward
//   the light is blocked by a piece: what a piece blocks upstream is missing
//   downstream. Run twice at a quarter of the frame's size, a long sparse
//   pass and a short one filling between its steps, so 24 + 24 samples
//   behave like 576 and the gaps have no banding.
// * `shaft_apply` draws the rays at full size and lays them over the finished
//   frame as light (a screen), in the shafts' colour: bright near the source
//   and falling off, broken into beams by a slow noise of the ANGLE round the
//   source (so beams stay beams however the march runs), and dimmed by how
//   much of the way to the light is blocked, sharpened so a piece's gap is a
//   real shadow in the air and not a smudge. Over the pieces themselves the
//   light is kept low so the words on them keep their contrast.
//
// What blocks: every piece the frame is built from except those that fill
// the whole frame, which are the set the rays stream across (a backdrop that
// blocked would leave no rays anywhere).

enum LightShafts {

    struct Kernels {
        var march: CIKernel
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
              let march = made.first(where: { $0.name == "shaft_march" }),
              let apply = made.first(where: { $0.name == "shaft_apply" }) as? CIColorKernel
        else {
            failed = true
            return nil
        }
        compiled = Kernels(march: march, apply: apply)
        return compiled
    }

    /// How sharply what blocks the way to the light dims the rays: the
    /// share of the way still open, to this power.
    static let sharpness: CGFloat = 3
    /// The size the blocking is worked at, against the frame.
    static let workingScale: CGFloat = 0.25
    /// Samples in each of the two marching passes.
    static let samples = 24
    /// How bright the rays are at a strength of one.
    static let gain: CGFloat = 0.8
    /// How many beams cross the frame, about.
    static let beamsAcross: Double = 7
    /// How much a piece's own face is still lit by the rays: low, so words on
    /// a card keep the contrast they have.
    static let onPieces: Double = 0.3
    /// A piece is the set, not something in the light's way, when its box
    /// covers this much of the frame.
    static let setShare: CGFloat = 0.96

    /// Where the rays come from, in Core Image's y-up space of `extent`.
    static func source(_ light: SceneLight, extent: CGRect) -> CGPoint {
        let at = light.shaftSource(in: extent.size)
        return CGPoint(x: extent.minX + at.x, y: extent.maxY - at.y)
    }

    /// The box a march over `rect` reads: the rect and every corner of it
    /// carried `span` of the way toward `light`.
    static func reach(of rect: CGRect, toward light: CGPoint, span: CGFloat) -> CGRect {
        var box = rect
        for corner in [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                       CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY)] {
            let moved = CGPoint(x: corner.x + (light.x - corner.x) * span, y: corner.y + (light.y - corner.y) * span)
            box = box.union(CGRect(origin: moved, size: .zero))
        }
        return box.insetBy(dx: -2, dy: -2)
    }

    /// One marching pass over `image`: each point the mean of `samples`
    /// points on the line toward `light`, spread over `span` of the way,
    /// nearer ones weighed more by `decay`.
    static func march(_ image: CIImage, toward light: CGPoint, span: CGFloat, decay: Double,
                      extent: CGRect, kernels: Kernels) -> CIImage? {
        kernels.march.apply(extent: extent, roiCallback: { _, rect in
            reach(of: rect, toward: light, span: span)
        }, arguments: [image, CIVector(x: light.x, y: light.y),
                       CIVector(x: span / CGFloat(samples), y: CGFloat(decay))])
    }

    static let source = #"""
    #include <CoreImage/CoreImage.h>
    using namespace metal;

    namespace shf {
        inline float hash(float2 p) {
            p = fract(p * float2(123.34, 456.21));
            p += dot(p, p + 45.32);
            return fract(p.x * p.y);
        }
        inline float noise(float2 p) {
            float2 i = floor(p);
            float2 f = fract(p);
            float2 u = f * f * (3.0 - 2.0 * f);
            return mix(mix(hash(i), hash(i + float2(1, 0)), u.x),
                       mix(hash(i + float2(0, 1)), hash(i + float2(1, 1)), u.x), u.y);
        }
    }

    // k: the step toward the source as a share of the way there, decay
    extern "C" float4 shaft_march(coreimage::sampler src, float2 light, float2 k,
                                  coreimage::destination d) [[stitchable]] {
        float2 p = d.coord();
        float2 step = (light - p) * k.x;
        float4 sum = float4(0.0);
        float w = 1.0;
        float total = 0.0;
        for (int i = 0; i < 24; i++) {
            sum += src.sample(src.transform(p + step * float(i))) * w;
            total += w;
            w *= k.y;
        }
        return sum / total;
    }

    // blocked: the mean share of the way to the light a piece blocks (alpha)
    // occ: the pieces' coverage here (alpha)
    // s: the source (x, y), beams round a whole turn / 2pi, seconds
    // k: frame height, haze, aim (x, y): the way from the source to the frame's middle
    // col: the shafts' colour; m: amount, how much a piece's face is lit, sharpness
    extern "C" float4 shaft_apply(coreimage::sample_t base, coreimage::sample_t blocked, coreimage::sample_t occ,
                                  float4 s, float4 k, float4 col, float4 m,
                                  coreimage::destination d) [[stitchable]] {
        float2 v = d.coord() - s.xy;
        float r = length(v) / k.x;
        // The angle round the source, measured from the way to the frame's
        // middle and read on a circle, so it has no seam anywhere.
        float2 aim = normalize(k.zw + float2(1e-5, 0.0));
        float2 dir = v / max(length(v), 1e-4);
        float2 ring = float2(dot(dir, aim), aim.x * dir.y - aim.y * dir.x) * s.z;
        float t = s.w;
        float beams = 0.62 * shf::noise(ring + float2(t * 0.045, 3.1))
                    + 0.38 * shf::noise(ring * 2.3 + float2(7.7, t * 0.06));
        // Distinct beams with darker air between them, never black air.
        beams = smoothstep(0.32, 0.88, beams);
        beams = 0.1 + 0.9 * beams * sqrt(beams);
        // Haze evens the beams out into lit air.
        beams = mix(beams, 0.6, 0.5 * k.y);
        // Brightest at the source, falling off across the frame.
        float falloff = 1.0 / (1.0 + 1.1 * r * r);
        float open = pow(clamp(1.0 - blocked.a, 0.0, 1.0), m.z);
        float on = 1.0 - (1.0 - m.y) * clamp(occ.a, 0.0, 1.0);
        float3 l = clamp(col.rgb * beams * falloff * open * m.x * on, 0.0, 1.0);
        float most = max(l.r, max(l.g, l.b));
        // A screen, in premultiplied terms: light added where there is room.
        float3 c = base.rgb + l * (base.a - base.rgb) + l * (1.0 - base.a);
        float a = base.a + most * (1.0 - base.a);
        return float4(c, a);
    }
    """#
}

extension SceneLighting {

    /// Everything the light's way is blocked by, at working size: every
    /// piece but those that fill the frame (`LightShafts.setShare`).
    func shaftBlockers(frame small: CGRect) -> CIImage? {
        var blockers: CIImage?
        let whole = small.width * small.height
        for piece in pieces {
            let box = piece.coverage.extent.intersection(small)
            guard !box.isNull, box.width >= 0.5, box.height >= 0.5 else { continue }
            if box.width * box.height >= whole * LightShafts.setShare { continue }
            blockers = blockers.map { piece.softened.composited(over: $0) } ?? piece.softened
        }
        return blockers
    }

    /// The finished frame with the light's shafts streaming over it.
    func shafts(over finished: CIImage, extent: CGRect) -> CIImage {
        guard light.shafts > 0, light.shaftLength > 0, let kernels = LightShafts.kernels else { return finished }
        let working = Self.workingScale
        let half = CGRect(x: extent.minX * working, y: extent.minY * working,
                          width: extent.width * working, height: extent.height * working)
        let blockers = shaftBlockers(frame: half)
        let full = LightShafts.source(light, extent: extent)

        // How much of the way to the light is blocked, at a quarter of the
        // frame. Nothing in the way, nothing to march.
        var blocked = CIImage(color: .clear).cropped(to: extent)
        if let blockers {
            let scale = LightShafts.workingScale
            let small = CGRect(x: extent.minX * scale, y: extent.minY * scale,
                               width: extent.width * scale, height: extent.height * scale)
            let occlusion = blockers
                .transformed(by: CGAffineTransform(scaleX: scale / working, y: scale / working))
            let at = CGPoint(x: full.x * scale, y: full.y * scale)
            let span = CGFloat(light.shaftLength)
            let samples = CGFloat(LightShafts.samples)
            let first = LightShafts.reach(of: small, toward: at, span: span / samples)
            if let long = LightShafts.march(occlusion, toward: at, span: span, decay: 0.965,
                                            extent: first, kernels: kernels),
               let filled = LightShafts.march(long, toward: at, span: span / samples, decay: 1,
                                              extent: small, kernels: kernels) {
                // Back up to the frame, smoothly: it has no edges to keep.
                blocked = filled.cropped(to: small)
                    .clampedToExtent()
                    .transformed(by: CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
                    .cropped(to: extent)
            }
        }
        // About `beamsAcross` beams over the frame, however far off the
        // source stands: the frame's width as an angle seen from it.
        let away = hypot(extent.midX - full.x, extent.midY - full.y)
        let across = 2 * atan2(Double(hypot(extent.width, extent.height)) / 2, Double(max(away, 1)))
        let ring = LightShafts.beamsAcross / max(across, 0.2)
        let seconds = Double(light.clockMS) / 1000
        let faces = (blockers ?? CIImage(color: .clear).cropped(to: half))
            .transformed(by: CGAffineTransform(scaleX: 1 / working, y: 1 / working))
        let colour = RGBA(hex: light.shaftColorHex) ?? RGBA(r: 1, g: 0.95, b: 0.84)
        return kernels.apply.apply(extent: finished.extent.intersection(extent), arguments: [
            finished, blocked, faces,
            CIVector(x: full.x, y: full.y, z: CGFloat(ring), w: CGFloat(seconds)),
            CIVector(x: extent.height, y: CGFloat(light.haze), z: extent.midX - full.x, w: extent.midY - full.y),
            CIVector(x: colour.r, y: colour.g, z: colour.b, w: 1),
            CIVector(x: CGFloat(light.shafts) * LightShafts.gain, y: CGFloat(LightShafts.onPieces),
                     z: LightShafts.sharpness, w: 0),
        ]) ?? finished
    }
}
