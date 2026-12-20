import CoreGraphics
import Foundation
import Metal
import PhotonzCore
import SceneKit
import simd

/// How the modelling view's Textured mode shades what a model wears: the
/// trace's own numbers for a material (`LightTransport.nature`, `shade`),
/// lit by the room it stands in (`ModelerRoom`) in one step instead of
/// hundreds of rays, and finished with the trace's own film curve, so a
/// finish is picked by eye here and looks the same in the real-light
/// picture. SceneKit still cuts, sorts and draws the faces; its own lights
/// and shading are replaced.
enum TexturedShader {

    /// What one drawn surface is: its material in full, linear colour first.
    struct Worn {
        var material: LitMaterial
        /// What shines on it or off it as it is (a picture, the accent over
        /// a picked face) is added as SceneKit has it.
        var keepsPicture = false
        /// A pattern over it sets its polish in the shader.
        var hasPattern = false
    }

    private static let room = ["photonzRoomSharp", "photonzRoomSoft", "photonzFloorLight", "photonzShares"]
    private static let names = (0..<9).map { "photonzWears\($0)" }

    /// Shades `material` as `worn`, in `room`, over the floor `shade` is of.
    static func lay(_ worn: Worn, room: ModelerRoom, shade: FloorShade, floor: MTLTexture?, on material: SCNMaterial) {
        let m = worn.material.bounded, s = (m.surface ?? LitSurface()).bounded
        let layered = m.surface != nil
        let colour = LightTransport.linear(m.rgb)
        let pane = s.windowPane(color: Vec3(Double(colour.x), Double(colour.y), Double(colour.z)))
        let sheen = LightTransport.linear(s.sheenRGB) * Float(s.sheen)
        let sss = LightTransport.linear(s.subsurfaceRGB)
        let n = s.conductor?.n ?? .zero, k = s.conductor?.k ?? .zero
        let kind: Float = s.detail == .twill ? 5 : (s.detail == .brushed ? 2 : 0)
        let glow = LightTransport.emissionEntry(m.surface, color: colour)
        let sheer = m.transmission > 0.5
        let values: [SIMD4<Float>] = [
            SIMD4(Float(m.metalness), Float(m.clearcoat), Float(layered ? s.coatRoughness : 0.075), Float(s.ior)),
            LightTransport.v4(n, s.conductor == nil ? 0 : 1),
            LightTransport.v4(k, s.anisotropy),
            SIMD4(sheen.x, sheen.y, sheen.z, Float(s.sheenRoughness)),
            SIMD4(Float(s.flake ?? 0), Float(s.flakeSize ?? 0), Float(s.detailScale), kind),
            SIMD4(glow.x, glow.y, glow.z, worn.keepsPicture ? 1 : 0),
            s.isWindow ? SIMD4(Float(pane.x), Float(pane.y), Float(pane.z), 1)
                : SIMD4(colour.x, colour.y, colour.z, sheer ? 2 : 0),
            SIMD4(sss.x, sss.y, sss.z, Float(s.subsurface)),
            SIMD4(shade.middle.x, shade.ground, shade.middle.y, room.hasFloor && floor != nil ? 1 : 0),
        ]
        for (name, v) in zip(names, values) {
            material.setValue(NSValue(scnVector4: SCNVector4(v.x, v.y, v.z, v.w)), forKey: name)
        }
        material.setValue(NSValue(scnVector4: SCNVector4(shade.reach.x, worn.hasPattern ? -1 : Float(m.roughness), shade.reach.y, 0)), forKey: "photonzFoot")
        // The light itself, where it stands off a model as big as one is
        // usually shown.
        if let key = room.panel {
            let off = key.distance * max(shade.size, 1e-4) / 3.5
            for (name, v) in [("photonzKey0", SIMD4(key.toward, key.half)), ("photonzKey1", SIMD4(key.across, key.square ? 1 : 0)),
                              ("photonzKey2", SIMD4(key.light, off))] {
                material.setValue(NSValue(scnVector4: SCNVector4(v.x, v.y, v.z, v.w)), forKey: name)
            }
        }
        material.setValue(SCNMaterialProperty(contents: room.sharp), forKey: Self.room[0])
        material.setValue(SCNMaterialProperty(contents: room.soft), forKey: Self.room[1])
        material.setValue(SCNMaterialProperty(contents: floor ?? room.sharp), forKey: Self.room[2])
        material.setValue(SCNMaterialProperty(contents: room.share), forKey: Self.room[3])
        var modifiers = material.shaderModifiers ?? [:]
        modifiers[.fragment] = fragment
        material.shaderModifiers = modifiers
    }

    static let fragment = CarMaterialShader.source + helpers + "\n#pragma arguments\n"
        + names.map { "float4 \($0);" }.joined(separator: "\n")
        + "\nfloat4 photonzFoot;\nfloat4 photonzKey0;\nfloat4 photonzKey1;\nfloat4 photonzKey2;\n"
        + room.map { "texture2d<float> \($0);" }.joined(separator: "\n")
        + "\n#pragma body\n" + body

    private static let helpers = """

    inline float2 photonzWay(float3 d) {
        return float2(atan2(d.x, -d.z) * (0.5 / 3.14159265) + 0.5, acos(clamp(d.y, -1.0, 1.0)) / 3.14159265);
    }
    inline float3 photonzRow(texture2d<float> soft, float2 uv, float row) {
        constexpr sampler s(filter::linear, s_address::repeat, t_address::clamp_to_edge);
        float v = clamp(uv.y, 0.5 / 128.0, 1.0 - 0.5 / 128.0);
        return soft.sample(s, float2(uv.x, (row + v) / 9.0)).rgb;
    }
    /// The light itself toward `d` from `p`, `off` how far from the middle of
    /// the model, blurred by as much as `one` and `two` move the way looked.
    inline float3 photonzKey(float3 d, float3 p, float3 one, float3 two, float4 k0, float4 k1, float4 k2) {
        float3 to = k2.w > 0 ? p + d * k2.w : d;
        float f = dot(to, k0.xyz);
        if (f <= 0.02 * length(to)) return float3(0);
        float3 up = cross(k1.xyz, -k0.xyz);
        float2 at = float2(dot(to, k1.xyz), dot(to, up)) / f;
        float2 wide = 0.5 * (abs(float2(dot(one, k1.xyz), dot(one, up))) + abs(float2(dot(two, k1.xyz), dot(two, up)))) + 1e-4;
        if (k1.w < 0.5) {
            float w = 0.5 * (wide.x + wide.y), r = min(w, k0.w);
            float in = clamp((k0.w + w - length(at)) / (2 * w), 0.0, 1.0) * r / w;
            return k2.rgb * in;
        }
        float2 lo = max(at - wide, float2(-k0.w)), hi = min(at + wide, float2(k0.w));
        float2 in = max(hi - lo, float2(0)) / (2 * wide);
        return k2.rgb * in.x * in.y;
    }
    /// The room mirrored off a surface of polish `rough` toward `d`.
    inline float3 photonzRoom(texture2d<float> sharp, texture2d<float> soft, float3 d, float rough, float3 key) {
        constexpr sampler s(filter::linear, mip_filter::linear, s_address::repeat, t_address::clamp_to_edge);
        float2 uv = photonzWay(d);
        if (rough <= 0.1) {
            float3 a = sharp.sample(s, uv, level(0.0)).rgb + key;
            float k = clamp((rough - 0.05) / 0.05, 0.0, 1.0);
            return k <= 0 ? a : mix(a, photonzRow(soft, uv, 0.0), k);
        }
        const float at[8] = {0.1, 0.2, 0.3, 0.4, 0.5, 0.65, 0.8, 1.0};
        int i = 0;
        while (i < 6 && rough > at[i + 1]) i++;
        float k = clamp((rough - at[i]) / (at[i + 1] - at[i]), 0.0, 1.0);
        return mix(photonzRow(soft, uv, float(i)), photonzRow(soft, uv, float(i + 1)), k);
    }
    /// How much of the light a highlight of polish `rough` gathers comes
    /// back, square on and edge on (`ModelerRoom.share`).
    inline float2 photonzShareOf(texture2d<float> shares, float rough, float nv) {
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        return shares.sample(s, float2(nv, rough)).rg;
    }
    /// The share of the slopes light coming or going along `w` is not hidden
    /// from by the others (the trace's `G1_aniso`).
    inline float photonzShadow(float3 w, float3 n, float3 t, float3 b, float at, float ab) {
        float wn = max(dot(w, n), 0.0), wt = dot(w, t) * at, wb = dot(w, b) * ab;
        return 2 * wn / (wn + sqrt(wt * wt + wb * wb + wn * wn) + 1e-7);
    }
    inline float3 photonzMetal(float c, float3 n, float3 k) {
        float c2 = c * c, s2 = 1 - c2;
        float3 n2 = n * n, k2 = k * k, t0 = n2 - k2 - s2;
        float3 ab = sqrt(t0 * t0 + 4 * n2 * k2), t1 = ab + c2;
        float3 a = sqrt(max(0.5 * (ab + t0), 0.0)), t2 = 2 * a * c;
        float3 rs = (t1 - t2) / max(t1 + t2, 1e-7);
        float3 t3 = c2 * ab + s2 * s2, t4 = t2 * s2;
        return clamp(0.5 * (rs * (t3 - t4) / max(t3 + t4, 1e-7) + rs), 0.0, 1.0);
    }
    /// How much of the floor's light is left toward `d` from `p`: the model
    /// stands in its own shade (`FloorShade`).
    inline float photonzFloorSeen(texture2d<float> light, float3 p, float3 d, float spread, float4 floor, float3 reach) {
        if (floor.w < 0.5) return 1.0;
        float down = smoothstep(-spread, spread, -d.y);
        if (down <= 0) return 1.0;
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        float h = max(p.y - floor.y, 0.0);
        float2 at = p.xz + d.xz * h / max(-d.y, max(spread * 0.5, 0.02));
        float2 uv = (at - floor.xz) / reach.xz * 0.5 + 0.5;
        float out = max(abs(uv.x - 0.5), abs(uv.y - 0.5));
        // Light finds its way in under a model off the model itself, the
        // more the wider a surface looks.
        float least = 0.1 + 0.35 * spread;
        float seen = mix(least + (1 - least) * light.sample(s, uv).r, 1.0, smoothstep(0.42, 0.5, out));
        // Far off, what hides the floor is the model itself, not darkness.
        seen = max(seen, 0.65 * smoothstep(0.02, 0.15, length(at - p.xz) / max(reach.x, reach.z)));
        return mix(1.0, seen, down);
    }
    inline float3 photonzFilm(float3 x) {
        x = max(x, float3(0));
        return clamp((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14), 0.0, 1.0);
    }

    """

    private static let body = """
    {
        float3 photonzP = (scn_frame.inverseViewTransform * float4(_surface.position, 1.0)).xyz;
        float3 n = normalize((scn_frame.inverseViewTransform * float4(_surface.normal, 0.0)).xyz);
        float3 v = normalize((scn_frame.inverseViewTransform * float4(_surface.view, 0.0)).xyz);
        if (dot(n, v) < 0) n = -n;
        float nv = clamp(dot(n, v), 0.02, 1.0);
        float metal = photonzWears0.x, coat = photonzWears0.y, coatRough = photonzWears0.z, ior = photonzWears0.w;
        bool conductor = photonzWears1.w > 0.5;
        float aniso = photonzWears2.w;
        float rough = photonzFoot.y > 0 ? photonzFoot.y : clamp(float(_surface.roughness), 0.03, 1.0);
        float3 base = _surface.diffuse.rgb;
        float4 foot = photonzWears8;
        float3 standing = photonzP - float3(foot.x, foot.y, foot.z);
        float3 tilt = float3(0), run = float3(1, 0, 0);
        int kind = int(photonzWears4.w + 0.5);
        if (photonzWears4.x > 0 || kind == 5) {
            float px = max(length(dfdx(in.photonzModelPosition)), length(dfdy(in.photonzModelPosition)));
            float3 nq = normalize(in.photonzModelNormal);
            if (kind == 5) photonzTwill(in.photonzModelPosition, nq, photonzWears4.z, px, base, rough, aniso, tilt, run);
            else photonzFlake(in.photonzModelPosition, photonzWears4.x, photonzWears4.y, px, base, tilt);
            tilt = normalize((scn_node.modelTransform * float4(tilt, 0.0)).xyz + 1e-9) * length(tilt);
            run = normalize((scn_node.modelTransform * float4(run, 0.0)).xyz);
            tilt -= n * dot(tilt, n);
        } else if (kind == 2) {
            run = normalize((scn_node.modelTransform * float4(1, 0, 0, 0)).xyz);
        }
        float3 under = normalize(n + tilt);
        float3 r = reflect(-v, under);
        if (dot(r, n) < 0) r = normalize(r - 1.02 * n * dot(r, n));
        float3 f0 = conductor ? photonzMetal(1.0, photonzWears1.xyz, photonzWears2.xyz)
                              : mix(float3(pow((ior - 1) / (ior + 1), 2.0)), base, metal);
        // What it mirrors edge on: all of it, but for a black matte skin
        // (`F_Skin` in the trace).
        float edgeOn = conductor ? 1.0 : mix(saturate(50.0 * pow((ior - 1) / (ior + 1), 2.0)), 1.0, metal);
        float3 c = float3(0);
        bool sheer = photonzWears6.w > 0.5;
        float alpha = 1;
        if (sheer) {
            // Glass: what it mirrors, over what it lets through. Each of its
            // faces stops about half the light the whole of it does.
            float f = f0.x + (1 - f0.x) * pow(1 - nv, 5.0);
            float3 m = reflect(-v, n);
            c = photonzRoom(photonzRoomSharp, photonzRoomSoft, m, rough, photonzKey(m, standing, dfdx(m), dfdy(m), photonzKey0, photonzKey1, photonzKey2)) * f
                * photonzFloorSeen(photonzFloorLight, photonzP, m, 0.03, foot, photonzFoot.xyz);
            // Tinted glass lets its colour through once, as the trace does
            // since what it lands behind the glass is no longer brightened
            // (`demodulate`, 2026-12-20): it was its colour to the 0.6, and
            // the trace's tinted glass read milky with it.
            float3 pass = photonzWears6.w > 1.5 ? float3(0.94) : photonzWears6.rgb;
            float clear = dot(pass, float3(0.2126, 0.7152, 0.0722));
            alpha = 1 - (1 - f) * clear;
            // What the far side mirrors has come through the near one.
            if (dot(in.photonzFaceNormal, _surface.view) < 0) c = min(c * pass * pass, 0.3);
            // Blending darkens every colour alike: the tint's own colour is
            // put back on about what stands behind.
            c += (pass - clear) * photonzRow(photonzRoomSoft, photonzWay(-v), 4.0) * 1.1;
            // Light that went in and round inside before it came out.
            c += pass * f * (1 - f) * 0.2 * photonzRow(photonzRoomSoft, photonzWay(n), 8.0);
        } else {
            float2 share2 = photonzShareOf(photonzShares, rough, nv);
            float3 spec = float3(0);
            if (aniso > 0) {
                // Grooves spread a highlight across them: the trace's own
                // highlight, from a fan of its slopes, each seeing as much of
                // the room as falls to it.
                float a2 = rough * rough;
                float3 t = normalize(run - under * dot(run, under) + 1e-5), b = cross(under, t);
                float at = max(a2 * (1 - 0.9 * aniso), 0.002), ab = max(a2 * (1 + aniso), 0.002);
                constexpr sampler rs(filter::linear, mip_filter::linear, max_anisotropy(16),
                                     s_address::repeat, t_address::clamp_to_edge);
                const int half_ = 26;
                for (int i = -half_; i <= half_; i++) {
                    // Lean by lean from upright, finer where most slopes
                    // are, out to the few that catch a light far off.
                    float u0 = (float(i) - 0.5) / (float(half_) + 0.5), u1 = (float(i) + 0.5) / (float(half_) + 0.5);
                    float lean0 = sign(u0) * 1.45 * pow(abs(u0), 1.6), lean1 = sign(u1) * 1.45 * pow(abs(u1), 1.6);
                    float s0 = tan(lean0) / ab, s1 = tan(lean1) / ab;
                    float held = 0.5 * (s1 / sqrt(1 + s1 * s1) - s0 / sqrt(1 + s0 * s0));
                    float lean = 0.5 * (lean0 + lean1), sm = tan(lean) / ab;
                    float3 h = under * cos(lean) + b * sin(lean);
                    float vh = dot(v, h);
                    float3 l = 2 * vh * h - v;
                    float nl = dot(l, n);
                    if (nl <= 0 || vh <= 0) continue;
                    float G = photonzShadow(v, n, t, b, at, ab) * photonzShadow(l, n, t, b, at, ab);
                    float w = held * G * vh / (max(dot(under, h), 1e-3) * nv);
                    float3 F = conductor ? photonzMetal(vh, photonzWears1.xyz, photonzWears2.xyz)
                                         : f0 + (edgeOn - f0) * pow(1 - vh, 5.0);
                    // As long a streak of the room as lies between this lean
                    // and the next, as wide as the grooves let through, which
                    // is wider the further a slope leans.
                    float2 uv = photonzWay(l), wide = photonzWay(reflect(-v, normalize(h + t * (1.5 * at * sqrt(1 + sm * sm))))) - uv,
                           along = photonzWay(reflect(-v, under * cos(lean1) + b * sin(lean1)))
                               - photonzWay(reflect(-v, under * cos(lean0) + b * sin(lean0)));
                    along.x -= round(along.x);
                    wide.x -= round(wide.x);
                    float3 one = reflect(-v, under * cos(lean1) + b * sin(lean1)) - reflect(-v, under * cos(lean0) + b * sin(lean0)),
                           two = reflect(-v, normalize(h + t * (2 * at * sqrt(1 + sm * sm)))) - l;
                    float3 seen = photonzRoomSharp.sample(rs, uv, gradient2d(along, wide)).rgb
                        + photonzKey(l, standing, one, two * 2, photonzKey0, photonzKey1, photonzKey2);
                    spec += min(seen, float3(12)) * F * w
                        * photonzFloorSeen(photonzFloorLight, photonzP, l, rough, foot, photonzFoot.xyz);
                }
            } else {
                // A dull surface gathers its light from nearer its own
                // facing than a mirror does.
                float g = rough * rough;
                r = normalize(mix(under, r, (1 - g) * (sqrt(1 - g) + g)));
                spec = photonzRoom(photonzRoomSharp, photonzRoomSoft, r, rough, photonzKey(r, standing, dfdx(r), dfdy(r), photonzKey0, photonzKey1, photonzKey2))
                    * photonzFloorSeen(photonzFloorLight, photonzP, r, max(rough * rough, 0.03), foot, photonzFoot.xyz);
            }
            float3 back = conductor ? photonzMetal(nv, photonzWears1.xyz, photonzWears2.xyz) * (share2.x + share2.y)
                                    : f0 * share2.x + edgeOn * share2.y;
            c = aniso > 0 ? spec : spec * back;
            float2 way = photonzWay(n);
            float3 taken = photonzRow(photonzRoomSoft, way, 8.0) * photonzFloorSeen(photonzFloorLight, photonzP, n, 0.9, foot, photonzFoot.xyz);
            c += taken * base * (1 - metal) * (1 - back);
            float sheenMost = max(photonzWears3.r, max(photonzWears3.g, photonzWears3.b));
            if (sheenMost > 0) {
                c *= 1 - 0.4 * sheenMost;
                c += photonzWears3.rgb * taken * mix(0.22, 0.9, pow(1 - nv, 2.5));
            }
            if (coat > 0) {
                float3 m = reflect(-v, n);
                float2 share = photonzShareOf(photonzShares, coatRough, nv);
                float fc = 0.04 * share.x + share.y;
                float f = 0.04 + 0.96 * pow(1 - nv, 5.0);
                c = c * (1 - coat * f) + coat * fc * min(photonzRoom(photonzRoomSharp, photonzRoomSoft, m, coatRough, photonzKey(m, standing, dfdx(m), dfdy(m), photonzKey0, photonzKey1, photonzKey2)), float3(12))
                    * photonzFloorSeen(photonzFloorLight, photonzP, m, 0.03, foot, photonzFoot.xyz);
            }
            c += photonzWears5.rgb;
        }
        // Glass is laid over what is behind it once that has been through
        // the film: what it adds is what the two together would have read
        // as, less what shows through, behind it an everyday mid tone.
        c = sheer ? max(photonzFilm(c + 0.1 * (1 - alpha)) - photonzFilm(float3(0.1)) * (1 - alpha), 0.0) : photonzFilm(c);
        if (photonzWears5.w > 0.5) c = c + _surface.emission.rgb;
        c *= _surface.multiply.rgb;
        _output.color = float4(c, alpha);
    }
    """
}
