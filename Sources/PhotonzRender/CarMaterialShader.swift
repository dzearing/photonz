import Foundation
import PhotonzCore

/// Car paint's flake and carbon fibre's twill, as Metal: one source the
/// real-light trace (`natureAt`) and the modelling view's Textured mode
/// (`ModelerViewport`) both compile, so a finish looks the same in both.
/// Worked out where the light lands from the point on the model, never a
/// stored picture. Everything is prefixed `photonz`: SceneKit drops it into
/// a shader of its own.
enum CarMaterialShader {

    static let source = """
    inline float photonzHash(float3 p) {
        p = fract(p * 0.1031);
        p += dot(p, p.zyx + 31.32);
        return fract((p.x + p.y) * p.z);
    }

    /// The flake `q` falls in, of flakes `size` across lying every way: how
    /// it leans (-1 to 1 each way) and a number of its own (0 to 1).
    inline float4 photonzFlakeAt(float3 q, float size) {
        float3 c = q / size;
        float3 b = floor(c - 0.5);
        float best = 1e9;
        float3 id = b;
        for (int k = 0; k < 8; k++) {
            float3 cell = b + float3(k & 1, (k >> 1) & 1, (k >> 2) & 1);
            float3 at = cell + 0.15 + 0.7 * float3(photonzHash(cell + 1.7), photonzHash(cell + 5.3), photonzHash(cell + 9.1));
            float3 d = at - c;
            float dd = dot(d, d);
            if (dd < best) { best = dd; id = cell; }
        }
        return float4(float3(photonzHash(id + 13.1), photonzHash(id + 17.9), photonzHash(id + 23.3)) * 2 - 1,
                      photonzHash(id + 29.7));
    }

    /// Metal flake `size` metres across, `amount` of it, at `q` on the model:
    /// leans the layer under the lacquer (`tilt`) and varies its shine. Where
    /// a flake is smaller than a pixel (`footprint`), what shows is the
    /// average of a patch of them, fainter the more it averages, so paint
    /// far off is smooth and never sparkles frame to frame.
    inline void photonzFlake(float3 q, float amount, float size, float footprint, thread float3 &base, thread float3 &tilt) {
        float lod = max(log2(max(footprint * 1.6 / max(size, 1e-7), 1e-6)), 0.0);
        float lo = floor(lod), f = lod - lo;
        float4 a = photonzFlakeAt(q, size * exp2(lo));
        float4 b = photonzFlakeAt(q, size * exp2(lo + 1));
        float4 k = mix(a, b, f);
        float shows = exp2(-0.9 * lod) * (0.35 + 0.65 * amount);
        tilt = k.xyz * 0.3 * shows;
        base *= 1 + (k.w - 0.5) * 1.1 * shows;
    }

    /// A 2 by 2 twill of flat tows `size` metres wide at `q`, on the face the
    /// model most turns to (`nq`): each tow's run (`run`, along its fibres),
    /// its rise over the ones it crosses (`tilt`), and its shade. Faded to an
    /// even dark sheen where a tow is smaller than a pixel.
    inline void photonzTwill(float3 q, float3 nq, float size, float footprint, thread float3 &base, thread float &rough,
                             thread float &aniso, thread float3 &tilt, thread float3 &run) {
        float3 an = abs(nq);
        float3 ua, va;
        if (an.x > an.y && an.x > an.z) { ua = float3(0, 0, 1); va = float3(0, 1, 0); }
        else if (an.y > an.z) { ua = float3(1, 0, 0); va = float3(0, 0, 1); }
        else { ua = float3(1, 0, 0); va = float3(0, 1, 0); }
        float2 uv = float2(dot(q, ua), dot(q, va)) / size;
        float2 cell = floor(uv), f = uv - cell;
        float k = cell.x + cell.y;
        k -= 4 * floor(k / 4);
        bool warp = k < 1.5;
        // How far along the two it passes over, and across its own width.
        float along = warp ? (k + f.y) * 0.5 : (k - 2 + f.x) * 0.5;
        float across = (warp ? f.x : f.y) * 2 - 1;
        float fade = clamp((size / max(footprint, 1e-7) - 1.5) * 0.4, 0.0, 1.0);
        float3 r = warp ? va : ua, s = warp ? ua : va;
        run = r;
        float lie = along * 2 - 1;
        tilt = (r * lie * 0.16 + s * across * 0.1) * fade;
        // Dark where it dives under the next, fine threads along it.
        float dive = 1 - 0.75 * smoothstep(0.78, 1.0, abs(lie));
        float side = 1 - 0.7 * smoothstep(0.8, 1.0, abs(across));
        float thread1 = photonzHash(float3(floor((warp ? uv.x : uv.y) * 14), warp ? 3.0 : 7.0, 1.0));
        float fineFade = clamp((size / max(footprint, 1e-7) / 14 - 1) * 0.7, 0.0, 1.0);
        float shade = dive * side * mix(1.0, 0.75 + 0.5 * thread1, fineFade) * (warp ? 1.12 : 0.88);
        base *= mix(0.82, shade, fade);
        aniso *= fade;
        rough = mix(0.5, rough, fade);
    }
    """
}
