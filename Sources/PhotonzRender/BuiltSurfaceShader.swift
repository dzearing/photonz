import Foundation
import PhotonzCore
import simd

// MARK: - Stone, tile, brick, plaster, concrete and carpet, on the chip
//
// `BuiltSurface` in PhotonzCore says how big, how deep and what colour each is;
// this grows it at a point, in real metres, for both the real-light renderer
// and the modelling view (`MaterialPatternShader.source` holds it, so it reads
// that file's noise). Nothing here is a stored picture. Stone and concrete are
// functions of a point in space, so a vein carries over an edge; the rest are
// functions of a point on a face.

enum BuiltSurfaceShader {

    /// What the shader calls a surface: its place in the list, from 1.
    static func code(_ surface: BuiltSurface) -> Int {
        (BuiltSurface.allCases.firstIndex(of: surface) ?? 0) + 1
    }

    /// A `#define` for each surface, so the code reads by name.
    static let names: String = BuiltSurface.allCases.map { "#define PZ_\($0) \(code($0))" }.joined(separator: "\n") + "\n"

    /// How a finish reads: polished or glazed 1, painted 2, weathered 3,
    /// leathered 4, anything else 0.
    static func code(_ finish: BuiltFinish?) -> Int {
        switch finish {
        case .polished, .glossy: 1
        case .painted: 2
        case .weathered: 3
        case .leathered: 4
        default: 0
        }
    }

    /// A built pattern's entries 6 to 11 beside the frame every pattern has:
    /// its real feature size, its layout, finish and what it is cut from in one
    /// whole number and its joint; how rough its body and its grout are, and the
    /// grout's colour; which surface it is and its other colours.
    static func entries(_ look: BuiltLook, pattern p: MaterialPattern, lies: SIMD4<Float>) -> [SIMD4<Float>] {
        let hexes = look.colours
        func packed(_ i: Int) -> Float { Float(MaterialPatternShader.packed(hexes[i])) }
        let flags = (look.shownLayout?.code ?? 0) + 8 * code(look.shownFinish) + 64 * (look.cutFrom.map(code) ?? 0)
        let body = p.roughness ?? look.shownFinish?.roughness ?? 0.95
        let relief: Double = look.shownFinish == .leathered ? 1 : 0
        return [
            SIMD4(Float(look.surface.size), Float(flags), Float(look.shownGrout ?? 0), Float(relief)),
            SIMD4(Float(body), 0.95, 0, Float(look.shownGroutHex.map(MaterialPatternShader.packed) ?? 0)),
            lies,
            SIMD4(Float(code(look.surface)), packed(1), packed(2), packed(3)),
            .zero, .zero,
        ]
    }

    static let source = names + #"""
// MARK: Built surfaces (`BuiltSurfaceShader`)

/// What a built surface is at a point: its colour, its polish, how high it
/// stands (0 to 1 of its relief) and how much of a metal under it still
/// shows.
struct PzMade { float3 color; float rough; float h; float bare; };

/// Turned off every axis a surface is laid along, so the lattice a noise is
/// made on never shows as steps along an edge.
constant float3x3 pzAskew = float3x3(float3(0.36, 0.48, -0.80), float3(-0.80, 0.60, 0.0), float3(0.48, 0.64, 0.60));
/// `pzNoiseI`, askew.
inline float pzV(float3 x) { return pzNoiseI(pzAskew * x); }

/// Three noises at once, each -0.5 to 0.5, for the work of one.
static __attribute__((noinline)) float3 pzNoise3(float3 x) {
    x = pzAskew * x;
    float3 i = floor(x); float3 f = fract(x); f = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
    int3 c = int3(i);
    float3 a = mix(mix(pzRand3(c, 61u), pzRand3(c + int3(1,0,0), 61u), f.x),
                   mix(pzRand3(c + int3(0,1,0), 61u), pzRand3(c + int3(1,1,0), 61u), f.x), f.y);
    float3 b = mix(mix(pzRand3(c + int3(0,0,1), 61u), pzRand3(c + int3(1,0,1), 61u), f.x),
                   mix(pzRand3(c + int3(0,1,1), 61u), pzRand3(c + int3(1,1,1), 61u), f.x), f.y);
    return mix(a, b, f.z) - 0.5;
}
/// Noise that drops out where a pixel has swallowed it, `size` its cell.
inline float pzN(float3 p, float freq, float px) {
    float seen = pzSeen(1.0 / freq, px);
    return seen > 0.0 ? (pzV(p * freq) - 0.5) * seen : 0.0;
}
/// Four octaves about 0, -0.5 to 0.5.
inline float pzCloud(float3 p, float freq, float px) {
    return pzN(p, freq, px) * 0.52 + pzN(p + 3.7, freq * 2.03, px) * 0.26 + pzN(p + 9.1, freq * 4.1, px) * 0.14
        + pzN(p + 17.3, freq * 8.3, px) * 0.08;
}

/// Fine hairs along `way`, -1 to 1: noise a hair wide and many long, at two
/// widths, `size` the coarser's in metres.
static __attribute__((noinline)) float pzHairs(float3 p, float3 way, float size, float px) {
    float seen = pzSeen(size * 0.5, px);
    if (seen <= 0.0) return 0.0;
    float3 side = normalize(cross(way, abs(way.y) < 0.8 ? float3(0, 1, 0) : float3(1, 0, 0))), up = cross(way, side);
    float3 q = float3(dot(p, way) * 0.09, dot(p, side), dot(p, up)) / size;
    return ((pzV(q) - 0.5) + (pzV(q * float3(1.7, 2.7, 2.7) + 9.0) - 0.5) * 0.8) * seen;
}
/// The crystal or chip a point is in: which, how far it is from the border
/// with its neighbour, and where it is from its own middle.
struct PzCell { int3 id; float edge; float3 at; };
static __attribute__((noinline)) PzCell pzCellAt(float3 q, uint salt) {
    int3 c = int3(floor(q));
    float d1 = 1e6, d2 = 1e6; float3 a1 = float3(0), a2 = float3(0); PzCell r; r.id = c;
    for (int k = -1; k <= 1; k++) for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
        int3 n = c + int3(i, j, k);
        float3 at = float3(n) + 0.08 + 0.84 * pzRand3(n, salt);
        float3 v = q - at; float d = dot(v, v);
        if (d < d1) { d2 = d1; a2 = a1; d1 = d; a1 = at; r.id = n; } else if (d < d2) { d2 = d; a2 = at; }
    }
    // The true distance to the flat border between the two nearest middles.
    r.edge = (d2 - d1) / max(2.0 * length(a2 - a1), 1e-4);
    r.at = q - a1;
    return r;
}
/// A crack network's hairlines in places: 1 on one.
static __attribute__((noinline)) float pzCracks(float3 P, float freq, float wide, float where_, float px) {
    float3 k = P + pzNoise3(P * freq * 1.7) * (0.32 / freq) + pzNoise3(P * freq * 7.0) * (0.05 / freq);
    PzCell c = pzCellAt(k * freq, 68u);
    float w = max(wide, px * 0.6), e = c.edge / freq;
    return (1.0 - smoothstep(w * 0.4, w * 1.3, e)) * wide / w * smoothstep(where_, where_ + 0.12, pzV(P * freq * 0.45 + 37.0));
}

/// The same on a face.
struct PzFlat { int2 id; float edge; float2 at; float d; };
static __attribute__((noinline)) PzFlat pzFlatAt(float2 q, float jitter, uint salt) {
    int2 c = int2(floor(q));
    float d1 = 1e6, d2 = 1e6; float2 a1 = float2(0), a2 = float2(0); PzFlat r; r.id = c;
    for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
        int2 n = c + int2(i, j);
        float2 at = float2(n) + 0.5 + jitter * (pzRand3(int3(n, 3), salt).xy - 0.5);
        float2 v = q - at; float d = dot(v, v);
        if (d < d1) { d2 = d1; a2 = a1; d1 = d; a1 = at; r.id = n; } else if (d < d2) { d2 = d; a2 = at; }
    }
    r.edge = (d2 - d1) / max(2.0 * length(a2 - a1), 1e-4);
    r.at = q - a1; r.d = sqrt(d1);
    return r;
}

/// A sheet of vein through space, seen as a line where a face cuts it: how
/// far it is on, `width` its half width in noise and `px` a pixel in cells.
static __attribute__((noinline)) float pzVein(float3 q, float width, float px) {
    float n = pzV(q) * 0.62 + pzV(q * 2.13 + 5.1) * 0.27 + pzV(q * 4.7 + 9.4) * 0.11;
    float w = max(width, px * 0.8);
    return (1.0 - smoothstep(w * 0.15, w, abs(n - 0.5))) * min(width / w, 1.0);
}

/// Beds drawn out until they are thin sheets, nearly side by side: how strong
/// a line is at `x` sheets across the flow, `along` telling where on the sheet
/// it is. Each sheet has its own width and strength, and dies out along itself.
static __attribute__((noinline)) float pzSheets(float x, float3 along, float share, float wide, float px, uint salt) {
    float c = floor(x), best = 0.0;
    for (int i = -1; i <= 1; i++) {
        float3 r = pzRand3(int3(int(c) + i, 3, 9), salt);
        if (r.y > share) continue;
        float live = pzV(along * 1.7 + float3(r.x * 40.0, r.z * 40.0, float(int(c) + i) * 1.9));
        float w = wide * (0.25 + 1.9 * r.z * r.z) * (0.3 + 1.4 * live);
        float p = max(w, px * 0.7);
        float d = abs(x - (c + float(i)) - 0.15 - 0.7 * r.x);
        float k = (1.0 - smoothstep(p * 0.25, p * 1.6, d)) * w / p;
        best = max(best, k * smoothstep(0.34, 0.60, live) * (0.35 + 0.65 * r.y / max(share, 1e-3)));
    }
    return best;
}

/// One pass of a hand tool: a patch `reach` cells long and `wide` across at
/// its own angle, its edge torn, some lying over others. What the topmost
/// at `q` cells is: how far inside its edge (none: less than 0), its place
/// along and across it, and its own numbers.
struct PzStroke { float in_; float2 at; float3 r; };
static __attribute__((noinline)) PzStroke pzStrokeAt(float2 q, float2 reach, float swing, float curve, float torn, uint salt) {
    int2 c = int2(floor(q)); PzStroke best; best.in_ = -1.0; best.at = float2(0); best.r = float3(0.5); float top = -1.0;
    for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
        int3 id = int3(c + int2(i, j), 11); float3 r = pzRand3(id, salt), r2 = pzRand3(id, salt + 1u);
        if (r2.x < top) continue;
        float2 v = q - (float2(id.xy) + r.xy);
        float a = (r.z - 0.5) * swing; float2 d = float2(cos(a), sin(a));
        float2 u = float2(dot(v, d), dot(v, float2(-d.y, d.x)));
        u.y += u.x * u.x * curve * (r2.z - 0.3);
        float2 n = u / (reach * (0.7 + 0.6 * r2.yz));
        float e = 1.0 - length(n) + torn;
        if (e > 0.0) { top = r2.x; best.in_ = e; best.at = u; best.r = r2; }
    }
    return best;
}

/// Slate split along its cleavage, at `p` metres of a face.
/// Drops of something thick thrown at a face: rounded, no two alike, most
/// small and a few big, run together where they landed close. `share` of the
/// cells hold one, `top` how flat they were knocked (0 domed, 1 level).
static __attribute__((noinline)) float pzDrops(float2 q, float share, float top, uint salt) {
    int2 c = int2(floor(q)); float h = 0.0;
    for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
        int3 id = int3(c + int2(i, j), 13); float3 r = pzRand3(id, salt), r2 = pzRand3(id, salt + 1u);
        if (r2.x > share) continue;
        float2 v = q - (float2(id.xy) + r.xy);
        float a = r.z * 6.2832; float2 u = float2(dot(v, float2(cos(a), sin(a))), dot(v, float2(-sin(a), cos(a))));
        float size = 0.17 + 0.50 * r2.y * r2.y * r2.y;
        u /= size * float2(1.0 + 0.9 * r2.z, 1.0 - 0.35 * r2.z);
        float d = 1.0 - dot(u, u);
        if (d <= 0.0) continue;
        float dome = mix(sqrt(d), smoothstep(0.0, 0.90, d), top) * (0.40 + 0.75 * size);
        h = max(h, dome) + min(h, dome) * 0.22;
    }
    return h;
}
inline PzMade pzSlate(float3 p, float px, float3 A, float3 B, float3 C, int finish, float rough) {
    PzMade m; m.bare = 0;
    float3 q = p + pzNoise3(p * 5.0) * 0.09 + pzNoise3(p * 19.0) * 0.030 + pzNoise3(p * 70.0) * 0.010 + pzNoise3(p * 260.0) * 0.0028 * pzSeen(0.004, px);
    float deep = (pzV(q * float3(2.6, 5.5, 1.0) + 3.0) * 0.55 + pzV(q * float3(8.0, 15.0, 1.0) + 9.0) * 0.45) * 13.0;
    float step_ = floor(deep), cliff = smoothstep(0.80, 0.98, deep - step_);
    float level_ = (step_ + cliff) / 13.0;
    // Fine lines along the cleavage, and the grain of the rock.
    float fine = pzN(q * float3(0.22, 1.0, 1.0), 200.0, px) + pzN(p, 800.0, px) * 0.9 + pzN(p, 1700.0, px) * 0.7;
    float r = pzRand3(int3(int(step_), 4, 4), 5u).x;
    m.color = mix(A, B, saturate(0.40 + (r - 0.5) * 0.14 + pzCloud(p, 5.0, px) * 0.8)) * (1.0 + fine * 0.30 + pzCloud(p, 40.0, px) * 0.20);
    m.color = mix(m.color, C, smoothstep(0.66, 0.90, pzV(q * 3.4 + 61.0) + pzCloud(q, 40.0, px) * 0.4) * 0.22);
    m.color *= 1.0 + (cliff > 0.02 && cliff < 0.98 ? 0.18 * r : 0.0) * pzSeen(0.002, px);
    m.h = finish == 1 ? 0.5 + fine * 0.05 : saturate(level_ * 0.86 + 0.05 + fine * 0.12);
    m.rough = clamp(rough + fine * 0.10, 0.05, 1.0);
    return m;
}

/// Stone and concrete at `P` metres. `finish` as `BuiltSurfaceShader.code`.
inline PzMade pzStone(int which, float3 P, float px, float3 A, float3 B, float3 C, float3 D, int finish, float rough) {
    PzMade m; m.color = A; m.rough = rough; m.h = 0.5; m.bare = 0;
    if (which == PZ_carrara || which == PZ_calacatta || which == PZ_blackMarble || which == PZ_soapstone) {
        // Marble was mud, pressed until it flowed: its veins are sheets, long
        // one way and bent by one flow all through the block.
        const float3 run = normalize(float3(0.74, 0.55, 0.39));
        float3 q = P - run * dot(P, run) * 0.68;
        float3 bend = pzNoise3(q * 2.3 + 1.7) * 0.30 + pzNoise3(q * 6.1 + 4.2) * 0.085 + pzNoise3(q * 17.0 + 8.8) * 0.022
            + pzNoise3(q * 61.0) * 0.0045 * pzSeen(0.016, px);
        float3 w = q + bend;
        // Where a vein is strong and where it dies away.
        float where1 = pzV(w * 2.1 + 31.0), where2 = pzV(w * 4.3 + 57.0);
        if (which == PZ_carrara || which == PZ_calacatta) {
            bool bold = which == PZ_calacatta;
            // Across the flow: straight for a while, then folded.
            const float3 over = normalize(float3(-0.60, 0.72, 0.35));
            float3 fold = pzNoise3(P * 1.3 + 3.0) * 0.34 + pzNoise3(P * 3.7 + 8.0) * 0.105 + pzNoise3(P * 11.0) * 0.024
                + pzNoise3(P * 37.0) * 0.0066 + pzNoise3(P * 150.0) * 0.0021 * pzSeen(0.007, px) + pzNoise3(P * 520.0) * 0.0008 * pzSeen(0.002, px);
            float3 f = P + fold;
            float x = dot(f, over);
            float3 al = f - over * x;
            // The body: beds of slightly warmer, cooler and clearer calcite.
            float bed = pzV(float3(x * 9.0, al.xy * 1.1)) * 0.5 + pzV(float3(x * 31.0, al.yz * 2.6)) * 0.3
                + pzV(float3(x * 110.0, al.xz * 7.0)) * 0.2;
            float mist = pzV(f * 3.1 + 2.0) * 0.6 + pzV(f * 8.3 + 6.0) * 0.4;
            // Sugar: the grain of the crystals.
            float sugar = pzN(P, 700.0, px) + pzN(P + 3.0, 1500.0, px) * 0.7;
            m.color = A * (1.0 + (bed - 0.5) * 0.20 + sugar * 0.10 + pzCloud(P, 120.0, px) * 0.05) * (1.0 + (pzV(f * 2.3 + 90.0) - 0.5) * float3(0.05, 0.0, -0.09));
            float strands = pzV(float3(x * 340.0, al.xy * 9.0)) * 0.5 + pzV(float3(x * 130.0, al.yz * 6.0)) * 0.5;
            m.color = mix(m.color, mix(B, A, 0.3), smoothstep(0.40, 0.80, mist * 0.35 + bed * 0.65 + sugar * 0.10 + (strands - 0.5) * 0.22) * (bold ? 0.42 : 0.72));
            // Veins: a few broad ones made of many threads, thinner ones
            // beside them, hairs between.
            float l1 = pzSheets(x * (bold ? 4.6 : 7.5), al * 2.2, bold ? 0.85 : 0.78, bold ? 0.120 : 0.075, px * (bold ? 4.6 : 7.5), 31u);
            float l2 = pzSheets(x * 17.0 + 5.0, al * 3.8 + 4.0, 0.72, 0.085, px * 17.0, 32u);
            float l3 = pzSheets(x * 52.0 + 9.0, al * 7.0 + 9.0, 0.70, 0.100, px * 52.0, 33u);
            // Later cracks across the beds, healed with darker mineral.
            float3 k = P + pzNoise3(P * 4.0 + 20.0) * 0.12 + pzNoise3(P * 17.0) * 0.022 + pzNoise3(P * 80.0) * 0.003;
            float hair = pzVein(k * 2.1 + 51.0, 0.0045, px * 2.1) * smoothstep(0.42, 0.60, where1);
            float broken = 0.15 + 1.7 * smoothstep(0.25, 0.75, strands) * (0.6 + 0.8 * pzV(f * 14.0 + 3.0));
            float gold = smoothstep(0.40, 0.66, pzV(f * 4.0 + 71.0));
            float3 dark = bold ? mix(B * 0.92, C * 0.86, gold * 0.75) : mix(C, C * 0.72, strands);
            m.color = mix(m.color, dark, saturate(l1 * broken * (bold ? 0.92 : 0.80)));
            m.color = mix(m.color, mix(dark, A, 0.25), saturate(l2 * broken * (bold ? 0.70 : 0.62)));
            m.color = mix(m.color, mix(dark, A, 0.4), saturate(l3 * broken * 0.5 + hair * 0.35));
            // Where it was squeezed it shattered finely, and healed grey: short
            // cracks across the beds, packed by the veins.
            float shatter = (pzCracks(P, 62.0, 0.00045, 0.50, px) + pzCracks(P + 3.0, 150.0, 0.00022, 0.50, px) * 0.7) * saturate(l1 * 1.3 + l2 * 0.6 + 0.05);
            m.color = mix(m.color, dark * 0.95, saturate(shatter * 0.55));
            m.color *= 1.0 + pzHairs(P, normalize(cross(over, float3(0.2, 0.4, 0.9))), 0.0011, px) * 0.10;
            m.rough = clamp(rough + (l1 + l2 * 0.5) * 0.05 + sugar * 0.02, 0.03, 1.0);
        } else if (which == PZ_blackMarble) {
            // Calcite filled cracks: crisp, forking, running mostly one way,
            // thick here and a hair there, and most of the stone none.
            float3 k = P + pzNoise3(P * 3.1 + 2.0) * 0.20 + pzNoise3(P * 11.0) * 0.040 + pzNoise3(P * 47.0) * 0.009 * pzSeen(0.02, px)
                + pzNoise3(P * 190.0) * 0.0016 * pzSeen(0.005, px);
            float3 kr = k - run * dot(k, run) * 0.62;
            PzCell c1 = pzCellAt(kr * 3.4 + 13.0, 65u), c2 = pzCellAt(kr * 8.0 + 29.0, 66u), c3 = pzCellAt(kr * 21.0 + 47.0, 67u);
            float t1 = pzV(k * 7.0 + 3.0), t2 = pzV(k * 19.0 + 3.0);
            float w1 = 0.0007 + 0.010 * pow(t1, 3.5) * (0.4 + t2), w2 = 0.0004 + 0.0022 * t1 * t2, w3 = 0.00035;
            float p1 = max(w1, px * 0.6), p2 = max(w2, px * 0.6), p3 = max(w3, px * 0.6);
            float e1 = c1.edge / 3.4, e2 = c2.edge / 8.0, e3 = c3.edge / 21.0;
            float s1 = smoothstep(0.40, 0.52, where1), s2 = smoothstep(0.46, 0.60, where2), s3 = smoothstep(0.58, 0.72, where2);
            float v1 = (1.0 - smoothstep(p1 * 0.6, p1 * 1.25, e1)) * w1 / p1 * s1;
            float v2 = (1.0 - smoothstep(p2 * 0.5, p2 * 1.3, e2)) * w2 / p2 * s2;
            float v3 = (1.0 - smoothstep(p3 * 0.5, p3 * 1.3, e3)) * w3 / p3 * s3;
            float cloud = pzCloud(P + 5.0, 6.0, px);
            m.color = A * (1.0 + cloud * 0.9);
            m.color = mix(m.color, C, (1.0 - smoothstep(0.0, 0.012, e1)) * s1 * 0.22);
            m.color = mix(m.color, B, saturate(v1 * (0.75 + 0.35 * t2) + v2 * 0.7 + v3 * 0.45));
        } else {
            float cloud = saturate(0.5 + pzCloud(w + 4.0, 5.0, px) * 2.2);
            m.color = mix(A, B, cloud * 0.8) * (1.0 + pzCloud(P, 160.0, px) * 0.22);
            float v1 = pzVein(w * 2.9 + 13.0, 0.014, px * 2.9) * smoothstep(0.45, 0.62, where1);
            float v2 = pzVein(w * 7.0 + 27.0, 0.014, px * 7.0) * smoothstep(0.55, 0.7, where2);
            float haze = pzVein(w * 2.9 + 13.0, 0.06, px * 2.9) * smoothstep(0.45, 0.62, where1);
            m.color = mix(m.color, C, saturate(v1 * 0.6 + v2 * 0.35 + haze * 0.12));
        }
    } else if (which == PZ_graniteBlack) {
        // Gabbro, sold as black granite: a felt of dark crystals, a few
        // that catch the light.
        const float s = 0.0034;
        float3 q = P / s; q += pzNoise3(q * 0.9) * 0.9 + pzNoise3(q * 3.1 + 4.0) * 0.34 + pzNoise3(q * 11.0) * 0.10;
        PzCell big = pzCellAt(q, 71u); float3 r = pzRand3(big.id, 72u);
        float seen1 = pzSeen(s, px), seen2 = pzSeen(s * 0.31, px);
        float drift = pzV(P * 9.0 + 3.0) * 0.6 + pzV(P * 27.0 + 8.0) * 0.4;
        float pick = r.x + (drift - 0.5) * 0.35;
        float3 col = pick < 0.55 ? A : (pick < 0.86 ? B : C);
        if (r.y > 0.965) col = D;
        col *= 1.0 + (r.z - 0.5) * 0.26 + dot(big.at, normalize(r - 0.5 + 1e-3)) * 0.12 + pzCloud(P + r * 9.0, 420.0, px) * 0.4;
        float3 q2 = P / (s * 0.31); q2 += pzNoise3(q2 * 1.3 + 7.0) * 0.8;
        PzCell small = pzCellAt(q2, 73u); float3 r2 = pzRand3(small.id, 74u);
        col = mix((A * 0.6 + B * 0.3 + C * 0.1) * (1.0 + (drift - 0.5) * 0.3), col, seen1);
        col = mix(col, mix(B, D, r2.y), (r2.x < 0.10 ? smoothstep(0.0, 0.08, small.edge) * 0.92 : 0.0) * seen2);
        m.color = col;
        m.rough = clamp(rough + (r.y - 0.5) * 0.03, 0.03, 1.0);
    } else if (which == PZ_graniteGrey || which == PZ_graniteGold || which == PZ_graniteRed) {
        // Granite cooled slowly: feldspar grew first, pale and cloudy; quartz
        // filled what was left, clear and grey; mica lies between in ragged
        // black books.
        float s = which == PZ_graniteGrey ? 0.0040 : (which == PZ_graniteGold ? 0.0080 : 0.0105);
        float3 q = P / s;
        float3 fine = pzNoise3(P * 1700.0) * pzSeen(0.0007, px);
        q += pzNoise3(q * 0.7) * 0.9 + pzNoise3(q * 2.3 + 4.0) * 0.36 + pzNoise3(q * 7.0 + 9.0) * 0.16 + pzNoise3(q * 19.0) * 0.07;
        PzCell big = pzCellAt(q, 71u); float3 r = pzRand3(big.id, 72u);
        float seen1 = pzSeen(s, px);
        float cluster = pzV(P * 0.22 / s + 3.0) * 0.65 + pzV(P * 0.55 / s + 8.0) * 0.35;
        float haze = 0.5 + pzCloud(P + r * 3.0, 0.75 / s, px) * 1.9;
        float3 way = normalize(r - 0.5 + 1e-3), side = normalize(cross(way, float3(0.3, 0.9, 0.2)));
        float lamella = pzHairs(P + pzNoise3(P * 300.0) * 0.0006, way, 0.0008, px) + pzHairs(P, way, 0.0024, px) * 0.6;
        // Feldspar: clouded, threaded with a paler one, dusted with grains.
        float3 col = mix(A, D, saturate((r.y - 0.35) * 0.55 + (haze - 0.5) * 0.9 + lamella * 0.35) * (which == PZ_graniteGrey ? 0.42 : 0.85));
        if (which != PZ_graniteGrey) col = mix(col, A * float3(0.76, 0.58, 0.46), smoothstep(0.45, 0.95, haze) * 0.65);
        col *= 1.0 + pzCloud(P + 11.0, 0.3 / s, px) * 0.24 + fine.x * 0.34 + pzCloud(P, 500.0, px) * 0.40 + (pzV(P * 13.0 / s) - 0.5) * 0.20;
        // Tiny clear grains caught inside it.
        col = mix(col, B * 0.9, smoothstep(0.58, 0.78, pzV(P * 2.1 / s + 50.0) * 0.45 + pzV(P * 6.5 / s) * 0.55 + (cluster - 0.5) * 0.45) * 0.62 * seen1);
        // A breath of green where a feldspar began to turn.
        col *= mix(float3(1.0), float3(0.955, 0.985, 0.90), smoothstep(0.55, 0.8, pzV(P * 0.45 / s + 27.0)));
        // A flat of cleavage here and there takes the light.
        col *= 1.0 + (r.z - 0.5) * 0.10 + dot(big.at, way) * 0.07;
        // Quartz: glassy grains packed together, seen into, a pale skin
        // round each and cracks through it.
        float q_ = r.x * 0.62 + cluster * 0.62 + (pzV(P * 9.0 / s) - 0.5) * 0.16 * seen1;
        float quartz = smoothstep(0.640, 0.680, q_ + (haze - 0.5) * 0.10 + fine.y * 0.06 + (pzV(P * 3.3 / s) - 0.5) * 0.12);
        if (quartz > 0.0) {
            float3 g3 = P / (s * 0.46); g3 += pzNoise3(g3 * 1.7) * 0.5 + pzNoise3(g3 * 6.0) * 0.14;
            PzCell g = pzCellAt(g3, 76u); float3 rg = pzRand3(g.id, 77u);
            float deep = 0.62 + 0.46 * rg.x + pzCloud(P + rg, 700.0, px) * 0.6 + (pzV(P * 5.0 / s + 9.0) - 0.5) * 0.55 + (pzV(P * 17.0 / s) - 0.5) * 0.50 + dot(g.at, rg - 0.5) * 0.5;
            float3 clear = mix(B, A * float3(0.62, 0.58, 0.50), which == PZ_graniteGrey ? 0.05 + 0.60 * rg.y * rg.z : 0.35 + 0.35 * rg.y) * deep;
            clear = mix(clear, mix(B, D, 0.75), (1.0 - smoothstep(0.0, 0.16, g.edge + fine.z * 0.16)) * 0.80 * pzSeen(s * 0.3, px));
            clear *= 1.0 - 0.35 * pzCracks(P, 1.6 / s, 0.00010, 0.42, px);
            col = mix(col, clear, quartz * (0.80 + 0.2 * rg.z));
        }
        // Cleavage cracks and healed ones through the feldspar.
        float crack = pzCracks(P, 0.55 / s, 0.00014, 0.50, px) * (1.0 - quartz);
        col = mix(col, r.z > 0.5 ? D * 1.05 : B * 0.7, crack * 0.35);
        // Mica: books of sheets on edge, ragged, bunched where the quartz is.
        float3 mq = P / (s * 1.45); mq += pzNoise3(mq * 1.3 + 7.0) * 0.55;
        PzCell mc = pzCellAt(mq, 73u); float3 r2 = pzRand3(mc.id, 74u), r3 = pzRand3(mc.id, 75u);
        float3 lie = normalize(r3 - 0.5 + 1e-3);
        float3 v = mc.at - lie * dot(mc.at, lie) * 0.62;
        float torn = (pzV(P * 1.6 / s) - 0.5) * 0.30 + (pzV(P * 4.4 / s) - 0.5) * 0.26 + (pzV(P * 11.0 / s) - 0.5) * 0.18;
        float here = r2.x + (0.5 - cluster) * 1.1;
        // Not one flake but a heap of them: broken up all through, frayed to
        // a dust at its rim, the pale rock showing in its gaps.
        float frayed = (pzV(P * 2.3 / s + 17.0) - 0.5) * 0.55 + (pzV(P * 6.0 / s + 3.0) - 0.5) * 0.50 + (pzV(P * 15.0 / s) - 0.5) * 0.42 + (pzV(P * 34.0 / s) - 0.5) * 0.30;
        float book = here < 0.58 ? smoothstep(-0.03, 0.10, (0.16 + 0.22 * r2.y * r2.y) - length(v) + torn * 0.55 + frayed * 0.62) : 0.0;
        // And a dust of small flakes round them.
        float3 sq = P / (s * 0.30); sq += pzNoise3(sq * 1.4) * 0.6;
        PzCell sc = pzCellAt(sq, 78u); float3 rs = pzRand3(sc.id, 79u);
        float near = here < 0.6 ? 1.0 - smoothstep(0.25, 0.75, length(v)) : 0.0;
        float dust = rs.x < 0.06 + 0.30 * near + 0.08 * quartz ? smoothstep(0.0, 0.05, (0.10 + 0.24 * rs.y) - length(sc.at * (0.7 + 0.8 * pzRand3(sc.id, 80u))) + torn * 0.5) : 0.0;
        float3 black = C * (0.12 + 1.5 * pow(pzV(P * 6.5 / s) * 0.6 + pzV(P * 21.0 / s) * 0.4, 2.2) + pzHairs(P, normalize(cross(lie, float3(0.2, 0.3, 0.9))), 0.0007, px) * 0.9);
        float seen2 = pzSeen(s * 0.3, px);
        col = mix(col, black, saturate(book * 0.95 * seen1 + dust * (0.55 + 0.4 * rs.z) * seen2));
        // From across a room it is one even grey of all of them.
        float3 mean_ = A * 0.62 + B * 0.22 + C * 0.10 + D * 0.06;
        m.color = mix(mean_ * (1.0 + (cluster - 0.5) * 0.25), col, seen1);
        m.rough = clamp(rough + (r.y - 0.5) * 0.02 + book * 0.06 * seen1 + crack * 0.1, 0.03, 1.0);
    } else if (which == PZ_quartz) {
        // Crushed quartz in resin: even, with a fine pepper of darker grains
        // and a few clear ones.
        PzCell c1 = pzCellAt(P / 0.0030 + pzNoise3(P * 500.0) * 0.7, 75u); float3 r = pzRand3(c1.id, 76u);
        PzCell c2 = pzCellAt(P / 0.0012 + pzNoise3(P * 1300.0) * 0.6, 77u); float3 r2 = pzRand3(c2.id, 78u);
        float s1 = pzSeen(0.0030, px), s2 = pzSeen(0.0012, px);
        float dust = pzN(P, 900.0, px) + pzN(P + 3.0, 1900.0, px);
        m.color = A * (1.0 + (r.x - 0.5) * 0.09 * s1 + (r2.x - 0.5) * 0.10 * s2 + dust * 0.06 + pzCloud(P, 6.0, px) * 0.04);
        // Clear grains show the darker resin behind them.
        m.color = mix(m.color, B, (r.y > 0.70 ? 0.75 * (0.5 + r.z) : 0.0) * s1 * smoothstep(0.03, 0.14, c1.edge));
        m.color = mix(m.color, C * (0.55 + 0.6 * r2.z), (r2.y > 0.955 ? 0.85 : 0.0) * s2 * smoothstep(0.02, 0.1, c2.edge));
        m.color = mix(m.color, C * 0.7, (r.z > 0.975 ? 0.7 : 0.0) * s1 * smoothstep(0.10, 0.2, c1.edge));
        m.rough = clamp(rough + (r.z > 0.96 ? -0.03 : 0.0) + dust * 0.02, 0.03, 1.0);
    } else if (which == PZ_travertine) {
        // Laid down by a hot spring, layer on layer, with holes where reeds
        // and bubbles were, drawn out along the layers.
        // The layers lie level: along a wall or a step's front, and seen from
        // above as the slow contours of one or two of them.
        P = float3(P.x, P.z + P.x * 0.05 + P.y * 0.03, P.y);
        float3 bend = pzNoise3(P * float3(2.0, 5.0, 2.0) + 2.0) * float3(0, 0.07, 0) + pzNoise3(P * float3(9.0, 22.0, 9.0)) * float3(0, 0.012, 0);
        float3 q = P + bend;
        float3 flat_ = float3(0.06, 1, 0.06);
        float band = pzV(q * flat_ * 34.0 + 3.0) * 0.5 + pzV(q * flat_ * 95.0 + 7.0) * 0.3
            + 0.2 * (0.5 + pzN(q * flat_, 330.0, px));
        float warm = pzV(q * float3(1.5, 9.0, 1.5) + 21.0);
        m.color = mix(A, B, smoothstep(0.3, 0.75, band) * 0.85) * (1.0 + (warm - 0.5) * 0.2 + pzCloud(P, 90.0, px) * 0.12);
        float holeWhere = smoothstep(0.50, 0.68, pzV(q * float3(3.0, 26.0, 3.0) + 41.0));
        float3 hq = q * float3(75.0, 230.0, 75.0) + pzNoise3(P * 160.0) * 1.1;
        float hole = pzV(hq) * 0.65 + pzV(hq * 2.3 + 5.0) * 0.35;
        float pit = smoothstep(0.60, 0.68, hole + (holeWhere - 1.0) * 0.22) * pzSeen(0.004, px);
        // Polished travertine has its holes filled; honed ones stay open.
        m.color = mix(m.color, finish == 1 ? C * 1.35 : C * 0.55, pit * (finish == 1 ? 0.5 : 0.9));
        m.h = finish == 1 ? 1.0 : 1.0 - pit;
        m.rough = mix(rough, max(rough, 0.8), finish == 1 ? 0.0 : pit);
    } else if (which == PZ_concrete || which == PZ_polishedConcrete || which == PZ_terrazzo) {
        float cloud = pzCloud(P, 1.9, px) + pzCloud(P + 40.0, 13.0, px) * 0.45;
        // Troweled in wide sweeps while it set.
        float3 t = P + pzNoise3(P * 1.7) * 0.25;
        float sweep = pzN(float3(t.x * 0.18 + t.z * 0.1, t.y + t.z * 0.6, t.z * 0.3), 46.0, px) * 0.5
            + pzN(float3(t.x * 0.12, t.y + t.z * 0.6, t.z * 0.12) + 4.0, 210.0, px) * 0.45;
        float sand = pzN(P, 900.0, px) + pzN(P + 3.0, 2100.0, px) * 0.8;
        // Drag marks: fine, bunched where the blade bore down.
        float3 dragWay = normalize(float3(1.0, 0.10 * (pzV(P * 2.2) - 0.5), 0.25 * (pzV(P * 1.4 + 9.0) - 0.5)));
        float drag = (pzHairs(P + pzNoise3(P * 30.0) * 0.008, dragWay, 0.0040, px) * 0.8 + pzHairs(P + pzNoise3(P * 40.0) * 0.004, dragWay, 0.0014, px)) * smoothstep(0.25, 0.7, pzV(P * float3(4.0, 14.0, 14.0) + 21.0));
        if (which == PZ_concrete) {
            // The trowel burnished it in short passes one way, each leaving a
            // paler or darker edge.
            float pass = (pzV(float3(t.x * 2.6, t.y * 11.0 + t.z * 11.0, t.z)) - 0.5) + (pzV(float3(t.x * 5.5 + 9.0, t.y * 31.0 + t.z * 31.0, t.z)) - 0.5) * 0.7;
            float line = smoothstep(0.80, 0.90, pzV(float3(t.x * 6.0 + 3.0, (t.y + t.z) * 210.0, 2.0))) * pzSeen(0.003, px);
            float grit = pzN(P, 260.0, px) + pzN(P.yzx + 7.0, 545.0, px);
            m.color = mix(A, cloud > 0 ? C : B, saturate(abs(cloud) * 1.05));
            m.color *= 1.0 + pass * 0.05 + sweep * 0.06 + sand * 0.13 + grit * 0.12 + drag * 0.075 + line * 0.03 + pzCloud(P, 60.0, px) * 0.17 + pzCloud(P * float3(0.5, 1.0, 1.0), 21.0, px) * 0.13;
            // Cement sets warmer here and cooler there, to a finger's width.
            m.color *= 1.0 + pzNoise3(P * float3(16.0, 30.0, 30.0) + 21.0) * float3(0.050, 0.014, 0.046) + pzNoise3(P * 95.0) * 0.022;
            float torn = (pzV(P * float3(9.0, 34.0, 34.0)) - 0.5) * 0.45;
            PzStroke tr = pzStrokeAt(float2(P.x + P.z * 0.3, P.y + P.z) * 5.2, float2(0.95, 0.42), 1.1, 0.5, torn, 45u);
            // What the blade scored inside its own pass, the way it went.
            float inside = tr.in_ < 0.0 ? 0.0 : smoothstep(0.0, 0.3, tr.in_);
            float score = (pzV(float3(tr.at.x * 2.2, tr.at.y * 95.0, tr.r.x * 60.0)) - 0.5) * pzSeen(0.002, px) + (pzV(float3(tr.at.x * 1.1, tr.at.y * 31.0, tr.r.y * 60.0)) - 0.5);
            score *= inside * smoothstep(0.35, 0.8, tr.r.z);
            // A ridge of slurry left by the blade's heel, broken along itself.
            PzStroke heel = pzStrokeAt(float2(P.x + P.z * 0.2 + 7.0, P.y + P.z) * 3.1, float2(1.05, 0.12), 0.7, 0.35, torn * 0.25, 145u);
            float ridge = heel.in_ < 0.0 ? 0.0 : (1.0 - smoothstep(0.0, 0.12, heel.in_)) * step(0.0, heel.at.y) * smoothstep(0.45, 0.7, pzV(P * 11.0 + 60.0));
            // Open grain in some places, closed and burnished in others.
            float open_ = 0.30 + 1.4 * smoothstep(0.35, 0.68, pzV(P * float3(3.1, 7.0, 7.0) + 81.0) * 0.6 + pzV(P * 19.0 + 2.0) * 0.4);
            m.color *= 1.0 + score * 0.11 + ridge * 0.06;
            float lip = tr.in_ < 0.0 ? 0.0 : (1.0 - smoothstep(0.0, 0.16, tr.in_)) * smoothstep(0.42, 0.75, pzV(P * 13.0 + 9.0)) * 0.30;
            float laid = tr.in_ < 0.0 ? 0.0 : (tr.r.y - 0.5) * smoothstep(0.0, 0.25, tr.in_);
            m.color *= 1.0 + laid * 0.075 + lip * 0.035;
            m.color *= 1.0 + (pzV(P * 5.0 + 61.0) - 0.5) * float3(-0.05, 0.0, 0.045);
            // Bubbles that rose to the form: a few, each its own size.
            PzCell c = pzCellAt(P * 46.0, 79u); float3 r = pzRand3(c.id, 80u);
            float hole = 0;
            if (r.x < 0.09) hole = 1.0 - smoothstep(0.7, 1.0, length(c.at) / (0.03 + 0.10 * r.y * r.y));
            PzCell f = pzCellAt(P * 150.0 + 7.0, 81u); float3 rf = pzRand3(f.id, 82u);
            if (rf.x < 0.07) hole = max(hole, (1.0 - smoothstep(0.6, 1.0, length(f.at) / (0.06 + 0.16 * rf.y))) * pzSeen(0.002, px));
            // Dents: a trowel's corner or a boot, a curved lip on one side.
            PzCell d = pzCellAt(P * 13.0 + pzNoise3(P * 40.0) * 0.16 + 3.0, 88u); float3 rd = pzRand3(d.id, 89u);
            float dr = length(d.at) / (0.02 + 0.16 * rd.y * rd.y), da = dot(normalize(d.at + 1e-5), normalize(rd - 0.5 + 1e-3));
            float dented = rd.x < 0.30 ? 1.0 : 0.0;
            float rim = dented * (1.0 - smoothstep(0.0, 0.26, abs(dr - 1.0 + (pzV(P * 150.0) - 0.5) * 0.25))) * smoothstep(0.1, 0.9, da);
            float chip = dented * (1.0 - smoothstep(0.55, 1.0, dr)) * 0.6;
            m.color *= 1.0 + rim * 0.16 - chip * 0.06;
            // Darker, damper patches where it cured slowly.
            float damp = smoothstep(0.50, 0.85, pzV(P * 3.7 + 11.0) + pzCloud(P, 30.0, px) * 0.4);
            m.color *= 1.0 - damp * 0.06;
            m.color *= 1.0 - hole * 0.55;
            m.h = saturate(0.55 + score * 0.45 + ridge * 0.8 + sand * 0.30 * open_ + sweep * 0.1 + pass * 0.22 + drag * 0.42 + (pzV(P * 46.0 + 3.0) - 0.5) * 0.45 + grit * 0.42 * open_ - chip * 0.55 + rim * 1.3 + lip * 0.9 + laid * 0.6 + pzCloud(P, 34.0, px) * 0.55 + (pzV(P * float3(26.0, 120.0, 120.0)) - 0.5) * 0.35) * (1.0 - hole);
            if (finish == 3) {
                float streak = pzV(float3(P.x * 14.0, P.y * 1.2, P.z * 14.0) + 5.0);
                m.color *= 1.0 - 0.28 * smoothstep(0.45, 0.8, streak);
                m.color = mix(m.color, C * 1.1, 0.35 * smoothstep(0.62, 0.8, pzV(P * 9.0 + 77.0)));
            }
            m.rough = clamp(rough - 0.12 * cloud, 0.3, 1.0);
        } else {
            bool terra = which == PZ_terrazzo;
            m.color = A * (1.0 + (terra ? 0.03 : 0.12) * cloud * 2.0 + sand * (terra ? 0.05 : 0.20) + (terra ? 0.0 : pzN(P, 330.0, px) * 0.20 + pzCloud(P, 90.0, px) * 0.22));
            if (!terra) {
                // The sand in the paste: every grain its own.
                PzCell g = pzCellAt(P / 0.0014, 87u); float3 rg = pzRand3(g.id, 88u);
                float3 gc = rg.x < 0.2 ? B * 0.8 : (rg.x < 0.36 ? D * 1.05 : (rg.x < 0.5 ? C : m.color));
                m.color = mix(m.color, gc, 0.55 * smoothstep(0.04, 0.16, g.edge) * pzSeen(0.0014, px));
                m.color *= 1.0 - 0.30 * smoothstep(0.60, 0.85, pzV(P * 13.0 + 8.0) + pzCloud(P, 80.0, px) * 0.3) * 0.5;
            }
            // Stones of three sizes, the biggest laid first; ground flat, so
            // each shows as the slice the grinder took through it.
            for (int k = 2; k >= 0; k--) {
                float s = terra ? (k == 0 ? 0.017 : (k == 1 ? 0.0085 : 0.0038)) : (k == 0 ? 0.021 : (k == 1 ? 0.0105 : 0.0048));
                float seen = pzSeen(s * 0.7, px);
                if (seen <= 0.0) continue;
                float3 q = P / s + float(k) * 13.0;
                q += pzNoise3(q * (terra ? 1.1 : 0.8)) * (terra ? 0.22 : 0.45) + pzNoise3(q * 3.3 + 4.0) * (terra ? 0.03 : 0.12) + (terra ? float3(0) : pzNoise3(q * 12.0) * 0.045);
                PzCell c = pzCellAt(q, 83u + uint(k)); float3 r = pzRand3(c.id, 91u + uint(k));
                float share = terra ? (k == 0 ? 0.62 : 0.55) : (k == 0 ? 0.66 : 0.52);
                if (r.x > share) continue;
                // Broken marble keeps its corners; river gravel lost them.
                float gap = 0.06 + r.y * (terra ? 0.12 : 0.14);
                float in_e = c.edge - gap;
                if (!terra) in_e = min(in_e, (0.44 + 0.14 * r.z) - length(c.at * (0.75 + 0.5 * pzRand3(c.id, 93u))));
                float soft = max(terra ? 0.02 : 0.045, px / s * 0.7);
                float in_ = smoothstep(0.0, soft, in_e) * seen;
                float3 r3 = pzRand3(c.id, 97u);
                float3 col = r3.x < 0.34 ? B : (r3.x < 0.62 ? C : (r3.x < 0.82 ? D : A * 1.12));
                if (!terra) {
                    // Gravel is a river's worth of rocks: slate blue, rose,
                    // green, tan, all greyed by the paste ground into them.
                    float3 hue = r3.x < 0.30 ? float3(0.86, 0.97, 1.16) : (r3.x < 0.52 ? float3(1.18, 0.93, 0.90) : (r3.x < 0.68 ? float3(0.90, 1.08, 0.98) : float3(1.10, 1.0, 0.86)));
                    col = mix(A, mix(B, D, r3.y * 0.75) * hue, 0.62 + 0.3 * r3.z);
                    // Each its own rock: grained, banded or fine and cracked.
                    float3 w3 = normalize(r - 0.5 + 1e-3);
                    float grained = pzN(P + r3, 620.0, px) + pzN(P + r3, 1500.0, px);
                    if (r.z < 0.4) col *= 1.0 + grained * 0.75 + (pzV(P * 330.0 + r3 * 7.0) > 0.68 ? 0.22 : 0.0);
                    else if (r.z < 0.7) col *= 1.0 + pzHairs(P + pzNoise3(P * 60.0) * 0.004, w3, 0.0016, px) * 0.65 + (pzV(float3(dot(c.at, w3) * 9.0, r3.xy * 20.0)) - 0.5) * 0.4;
                    else col *= (1.0 + grained * 0.35 + (pzV(P * 110.0) - 0.5) * 0.35) * (1.0 - 0.35 * pzCracks(P, 190.0, 0.00018, 0.42, px));
                }
                col *= terra ? 0.78 + 0.44 * r3.y : 0.84 + 0.26 * r3.z;
                col *= 1.0 + pzCloud(P + r3 * 5.0, terra ? 260.0 : 420.0, px) * (terra ? 0.35 : 0.55);
                // A line of shrinkage round it, dark on one side.
                m.color *= 1.0 - 0.12 * seen * (1.0 - smoothstep(0.0, terra ? 0.05 : 0.08, abs(in_e))) * r.z;
                m.color = mix(m.color, col, in_ * (terra ? 1.0 : 0.94));
            }
            PzCell f = pzCellAt(P * 120.0 + 7.0, 81u); float3 rf = pzRand3(f.id, 82u);
            float hole = rf.x < (terra ? 0.035 : 0.075) ? (1.0 - smoothstep(0.6, 1.0, length(f.at) / (0.05 + 0.12 * rf.y))) * pzSeen(0.0025, px) : 0.0;
            m.color *= 1.0 - hole * 0.6;
            // Ground by a machine: polished more in one pass than the next, and
            // faintly scratched in arcs.
            float worn = terra ? 0.0 : pzCloud(P, 8.0, px) * 0.5 + pzCloud(P, 60.0, px) * 0.4;
            m.rough = clamp(rough + (terra ? 0.0 : 0.04) + cloud * 0.06 + worn * 0.35 + hole * 0.5, 0.03, 1.0);
            m.h = 1.0 - hole;
        }
    } else if (which == PZ_patina) {
        // Air first browns the metal, then greens it where water sits.
        float a = pzCloud(P, 14.0, px) + pzCloud(P + 9.0, 60.0, px) * 0.7;
        float brown = smoothstep(-0.16, 0.12, a), green = smoothstep(0.02, 0.2, a + pzCloud(P + 23.0, 33.0, px) * 0.5);
        float powder = 0.8 + 0.4 * (0.5 + pzN(P, 900.0, px));
        m.color = mix(B, mix(A, D, 0.5 + pzN(P, 45.0, px)) * powder, green);
        m.rough = mix(0.55, 0.92, green);
        m.bare = 1.0 - saturate(brown * 0.82 + green);
        m.h = green;
    }
    if (finish == 4 && which != PZ_patina) {
        // Leathered: brushed until the soft grains sink.
        float b = pzN(P, 130.0, px) * 0.7 + pzN(P + 5.0, 340.0, px) * 0.4;
        m.h = saturate(0.5 + b);
    }
    return m;
}

/// The tile or brick a point of a face is on: which, where it is from the
/// piece's middle in metres, and how far inside its edge (less than none in
/// the joint).
struct PzPiece { int3 id; float2 at; float2 half2; float edge; bool header; };
inline PzPiece pzPiece(int which, int layout, float2 p, float L, float W, float joint) {
    PzPiece r; r.header = false;
    if (which == PZ_hexagon || which == PZ_penny) {
        float pitch = L + joint;
        float2 q = p / pitch, k = float2(1.0, 1.7320508), h = k * 0.5;
        float2 a = q - k * floor(q / k) - h, b = (q - h) - k * floor((q - h) / k) - h;
        float2 g = dot(a, a) < dot(b, b) ? a : b;
        r.at = g * pitch;
        r.id = int3(int2(round((q - g) * float2(2.0, 1.1547005) * 1.0)), 1);
        r.half2 = float2(L * 0.5);
        float2 ag = abs(g);
        r.edge = which == PZ_penny ? L * 0.5 - length(r.at)
            : (0.5 - max(dot(ag, float2(0.5, 0.8660254)), ag.x)) * pitch - joint * 0.5;
        return r;
    }
    if (layout == 3) {
        float n = max(round(L / W), 2.0), pitch = W + joint;
        PzBoard b = pzBoardAt(1, p / pitch, n);
        r.id = b.id; r.at = b.at * pitch; r.half2 = b.half2 * pitch - joint * 0.5;
        r.edge = min(b.side, b.end) * pitch - joint * 0.5;
        return r;
    }
    float row = floor(p.y / (W + joint));
    float y = p.y - (row + 0.5) * (W + joint);
    int odd = int(row) & 1;
    float long_ = L;
    if (layout == 2) {
        // Flemish: a long side, an end, a long side, the ends over the
        // middles of the long sides below.
        float head = (L - joint) * 0.5, period = L + head + 2.0 * joint;
        float x = p.x + (odd ? period * 0.5 : 0.0);
        float c = floor(x / period); x -= c * period;
        r.header = x > L + joint;
        long_ = r.header ? head : L;
        float from = r.header ? L + joint : 0.0;
        r.at = float2(x - from - (long_ + joint) * 0.5, y);
        r.id = int3(int(c) * 2 + (r.header ? 1 : 0), int(row), 2);
    } else {
        float x = p.x + (layout == 1 && odd ? (L + joint) * 0.5 : 0.0);
        float c = floor(x / (L + joint));
        r.at = float2(x - (c + 0.5) * (L + joint), y);
        r.id = int3(int(c), int(row), 2);
    }
    r.half2 = float2(long_, W) * 0.5;
    if (which != PZ_brick) {
        // Set by hand: each a hair off its line, so no two joints match.
        float3 set = pzRand3(r.id, 177u) - 0.5;
        r.at -= set.xy * min(joint * 0.42, 0.0014);
    }
    float2 in_ = r.half2 - abs(r.at);
    // Pressed or cut, no corner comes to a point.
    float turn = which == PZ_brick ? 0.0 : (which == PZ_large ? 0.0018 : 0.0008);
    r.edge = min(in_.x, in_.y);
    if (max(in_.x, in_.y) < turn) r.edge = turn - length(turn - in_);
    return r;
}

/// The drift no real surface is without: a shade warmer here, cooler there,
/// from a hand's breadth down to a grain, about 1.
inline float3 pzLife(float3 p, float px, float much) {
    float3 n = pzNoise3(p * 2.7 + 5.0) * 0.8 + pzNoise3(p * 15.0) * 0.55 * pzSeen(0.066, px) + pzNoise3(p * 83.0) * 0.45 * pzSeen(0.012, px)
        + pzNoise3(p * 610.0) * 0.55 * pzSeen(0.0016, px);
    float even_ = dot(n, float3(0.34));
    return 1.0 + (n * 0.38 + even_ * 0.62) * much;
}

/// A surface laid on a face, at `p` metres of it (`z` a number of the face's
/// own), a pixel `px` metres across.
inline PzMade pzLaidOn(int which, float3 p, float px, float3 A, float3 B, float3 C, float3 D, int layout, int finish,
                       int cut, float joint, float rough, float3 grout, float aspect, uint salt) {
    PzMade m; m.color = A; m.rough = rough; m.h = 0.5; m.bare = 0;
    if (which == PZ_smooth) {
        // A roller's nap, a fraction of a hair deep.
        m.h = saturate(0.5 + pzN(p, 420.0, px) * 0.9 + pzN(p + 3.0, 900.0, px) * 0.5);
    } else if (which == PZ_orangePeel) {
        // Drops of thinned plaster, sprayed and run together.
        float3 q = p + pzNoise3(p * 130.0) * 0.0035;
        float a = pzN(q, 185.0, px) + 0.5, b = pzN(q + 7.0, 330.0, px) + 0.5;
        m.h = saturate(smoothstep(0.30, 0.78, a) * 0.75 + smoothstep(0.45, 0.85, b) * 0.32) ;
        m.h = saturate(m.h * 0.92 + 0.04 + pzN(p, 620.0, px) * 0.10);
    } else if (which == PZ_knockdown) {
        // Splats knocked flat with a wide knife: level islands with a torn
        // edge over a rolled wall.
        float3 q = p + pzNoise3(p * 34.0) * 0.016 + pzNoise3(p * 115.0) * 0.0062 + pzNoise3(p * 330.0) * 0.0014;
        // Some throws were thick, some nearly missed.
        float thick = pzV(p * 5.5 + 71.0) * 0.55 + pzV(p * 15.0 + 7.0) * 0.45;
        // Thrown in bursts: thick here, all but missed there.
        float burst = 0.24 + 0.86 * smoothstep(0.32, 0.66, pzV(p * 17.0 + 13.0) * 0.50 + pzV(p * 61.0 + 3.0) * 0.50) * (0.5 + thick);
        float2 w = p.xy + (pzNoise3(p * 78.0 + 9.0).xy * 0.0105 + pzNoise3(p * 235.0).xy * 0.0036 + pzNoise3(p * 520.0 + 4.0).xy * 0.0011);
        float level = 0.35 + 0.65 * smoothstep(0.35, 0.65, pzV(p * 27.0 + 45.0));
        float body = pzDrops(w * 66.0, burst * 0.62, level, 46u) * 0.92;
        body = max(body, pzDrops(w * 140.0 + 5.0, burst * 0.85, level, 48u) * 0.62);
        body = max(body, pzDrops(w * 290.0 + 9.0, 0.12 + burst * 0.75, 0.7, 50u) * 0.36);
        // The roller's nap over all of it, and paint drawn thin or left thick.
        float nap = pzN(p, 240.0, px) + pzN(p + 5.0, 430.0, px) * 0.9;
        m.color *= 1.0 + (pzNoise3(p * 9.0 + 3.0) * 0.55 + pzNoise3(p * 34.0 + 8.0) * 0.8 + pzNoise3(p * 110.0 + 1.0) * 0.8) * float3(0.044, 0.026, 0.048) + body * float3(0.008, 0.002, -0.004);
        // A stain that came through, small and faint, now and then.
        m.color *= 1.0 - float3(0.018, 0.034, 0.058) * smoothstep(0.70, 0.82, pzV(p * 52.0 + 23.0) * 0.7 + pzV(p * 175.0) * 0.3);
        // Dust sits in the lee of the lumps in places.
        m.color *= 1.0 - float3(0.022, 0.024, 0.034) * smoothstep(0.55, 0.75, pzV(p * 19.0 + 91.0) * 0.6 + pzV(p * 83.0) * 0.4);
        float cap = 0.58 + 0.30 * pzV(q * 27.0 + 3.0);
        body = body < cap ? body : cap + (body - cap) * 0.28;
        m.h = saturate(0.10 + 0.08 * pzV(p * 21.0) + body * 0.90 + nap * 0.17 + (pzV(p * 130.0 + 12.0) - 0.5) * 0.09);
        m.rough = clamp(rough - body * 0.04, 0.05, 1.0);
    } else if (which == PZ_skipTrowel) {
        // Thin mud skipped over the wall in short arcs, each lap leaving a
        // ridge where the trowel lifted.
        float h = 0.08 + 0.05 * (pzN(p, 420.0, px) + 0.5);
        float torn = (pzV(p * 34.0) - 0.5) * 0.7 + (pzV(p * 95.0 + 3.0) - 0.5) * 0.5 + pzN(p, 280.0, px) * 0.25;
        for (int k = 0; k < 2; k++) {
            PzStroke t = pzStrokeAt(p.xy * (k == 0 ? 7.0 : 10.5) + float(k) * 17.3, float2(0.66, 0.30), 3.4, 1.3, torn * 0.55, salt + uint(k) * 7u);
            if (t.in_ < 0.0) continue;
            float sheet = smoothstep(0.0, 0.07, t.in_);
            // The lip where the trowel lifted, and the drag lines in it.
            float lip = smoothstep(0.0, 0.06, t.in_) * (1.0 - smoothstep(0.07, 0.24, t.in_)) * smoothstep(-0.1, 0.25, t.at.y);
            float drag = pzV(float3(t.at.x * 2.0, t.at.y * 42.0, t.r.y * 40.0));
            h = mix(h, 0.38 + 0.16 * float(k) + 0.18 * t.r.y * t.in_ + 0.07 * drag, sheet) + lip * 0.26;
        }
        m.h = saturate(h);
    } else if (which == PZ_sandSwirl) {
        // A brush turned in half circles through sanded paint, each row
        // lapping the one above.
        const float R = 0.19;
        const float rowH = R * 0.56; float2 best = float2(0), cid = float2(0);
        float row = floor(p.y / rowH);
        for (int j = -2; j <= 0; j++) {
            // The lowest row was brushed last and lies on top, so each shows
            // the top of its half circle, like a scale.
            float r = row + float(j);
            float shift = (int(r) & 1) != 0 ? R : 0.0;
            float c = floor((p.x + shift) / (2.0 * R));
            float3 rnd = pzRand3(int3(int(c), int(r), 5), salt);
            float2 v = p.xy - float2((c + 0.5) * 2.0 * R - shift, r * rowH) - (rnd.xy - 0.5) * 0.022;
            best = v; cid = float2(c, r);
            if (length(v) < R * (1.02 + 0.06 * rnd.z)) break;
        }
        float rad = length(best), ang = atan2(best.y, best.x);
        float wob = (pzV(float3(ang * 1.6, cid) + 3.0) - 0.5) * 0.014 + (pzV(float3(ang * 6.0, cid) + 9.0) - 0.5) * 0.004;
        float hairs = pzV(float3((rad + wob) * 300.0, ang * 1.4, cid.x + cid.y * 7.0)) * 0.6
            + pzV(float3((rad + wob) * 760.0, ang * 2.6, cid.x * 3.0 + cid.y)) * 0.4;
        float grain = pzN(p, 1300.0, px) + pzN(p + 3.0, 700.0, px);
        float lap = 1.0 - smoothstep(0.0, 0.006, abs(rad - R));
        m.h = saturate(mix(0.5, hairs, 0.85 * pzSeen(0.0026, px)) + grain * 0.35 + lap * 0.18);
    } else if (which == PZ_skimCoat) {
        // Two thin coats by hand: long soft waves and the odd line where the
        // edge of the trowel ran.
        float wave = pzCloud(p, 5.0, px) * 1.1 + pzCloud(p + 5.0, 19.0, px) * 0.5;
        float torn = (pzV(p * 9.0) - 0.5) * 0.5 + (pzV(p * 40.0) - 0.5) * 0.12;
        PzStroke t = pzStrokeAt(p.xy * 2.6, float2(0.95, 0.52), 1.3, 0.5, torn, salt);
        float line = t.in_ < 0.0 ? 0.0 : (1.0 - smoothstep(0.0, 0.022, t.in_)) * (0.3 + 0.7 * t.r.y) * smoothstep(0.45, 0.6, pzV(p * 5.0 + 40.0));
        float drag = (pzV(float3(t.at.x * 1.5, t.at.y * 60.0, t.r.z * 30.0)) - 0.5) * 0.7 + pzN(float3(t.at * float2(0.02, 0.385), t.r.z), 1100.0, px) * 0.5;
        if (t.in_ > 0.0) wave += (t.r.y - 0.5) * 0.16 * smoothstep(0.0, 0.3, t.in_);
        m.h = saturate(0.42 + wave * 0.8 + line * 0.28 + drag * 0.22);
        m.color = A * (1.0 + wave * 0.035 + drag * 0.02);
        m.rough = clamp(rough - wave * 0.12, 0.1, 1.0);
    } else if (which == PZ_venetian) {
        // Lime and marble dust in thin coats, each stroke of the blade a
        // shade of its own, burnished until it shines through.
        float tone = 0, shine = 0;
        for (int k = 0; k < 3; k++) {
            float f = k == 0 ? 5.5 : (k == 1 ? 9.0 : 15.0);
            float3 q = p * f + float(k) * 11.0; q += pzNoise3(q * 0.8) * 1.1;
            PzFlat c = pzFlatAt(q.xy * float2(0.8, 1.35), 1.0, salt + uint(k)); float3 r = pzRand3(int3(c.id, k), salt + 9u);
            float feather = smoothstep(0.0, 0.10 + 0.25 * r.z, c.edge);
            tone += (r.x - 0.5) * (k == 0 ? 0.5 : 0.36) * mix(0.5, 1.0, feather);
            // The edge of a stroke is a thin pale or dark line.
            tone += (1.0 - smoothstep(0.0, 0.035, c.edge)) * (r.y - 0.45) * 0.28;
            shine += (r.y - 0.5) * 0.5;
        }
        tone += pzCloud(p, 3.0, px) * 0.8 + pzCloud(p + 4.0, 45.0, px) * 0.35;
        m.color = A * (1.0 + tone * 0.26) * (1.0 + tone * float3(0.015, 0.0, -0.03));
        m.rough = clamp(rough + shine * 0.10 - tone * 0.05, 0.12, 1.0);
        m.h = saturate(0.5 + tone * 0.4 + pzCloud(p, 12.0, px) * 0.6);
    } else if (which == PZ_limewash) {
        // Brushed on in short crossing strokes that dry chalky and uneven.
        float tone = pzCloud(p, 2.2, px) * 1.5;
        for (int k = 0; k < 2; k++) {
            float torn = (pzV(p * 14.0 + float(k) * 7.0) - 0.5) * 0.9 + (pzV(p * 60.0) - 0.5) * 0.35;
            PzStroke t = pzStrokeAt(p.xy * (k == 0 ? 4.2 : 5.6) + float(k) * 9.7, float2(0.80, 0.44), 6.28, 0.6, torn, salt + uint(k) * 5u);
            if (t.in_ < 0.0) continue;
            float brush = (pzV(float3(t.at.x * 1.4, t.at.y * 26.0, t.r.y * 30.0)) - 0.5) * 0.8
                + (pzV(float3(t.at.x * 2.0, t.at.y * 70.0, t.r.y * 50.0)) - 0.5) * 0.6 * pzSeen(0.004, px);
            tone += smoothstep(0.0, 0.35, t.in_) * ((t.r.y - 0.5) * 1.1 + brush * 0.7);
        }
        m.color = A * (1.0 + tone * 0.105);
        m.color = mix(m.color, float3(0.80, 0.77, 0.72), saturate(tone * 0.13));
        m.h = saturate(0.5 + tone * 0.4 + pzN(p, 700.0, px) * 0.4);
    } else if (which == PZ_stucco) {
        // Sand and cement thrown at the wall: each lump landed its own way up,
        // flattened a little, with the sharp sand standing out of it.
        float3 q = p + pzNoise3(p * 70.0) * 0.0045 + pzNoise3(p * 210.0) * 0.0018 + pzNoise3(p * 640.0) * 0.0007;
        float3 way = normalize(float3(0.8, -0.6, 0.0)); float3 long_ = q - way * dot(q, way) * 0.35;
        float a = pzV(long_ * 165.0) * 0.70 + pzV(long_ * 370.0 + 5.0) * 0.30;
        float b = pzV(long_ * 330.0 + 41.0) * 0.70 + pzV(long_ * 700.0 + 9.0) * 0.30;
        float big = saturate((a - 0.40) / 0.44), small = saturate((b - 0.42) / 0.44);
        big = sqrt(big * (2.0 - big)); small = sqrt(small * (2.0 - small));
        float gritty = pzN(p, 620.0, px) * 0.55 + pzN(p, 1400.0, px) * 0.45;
        float lie = pzV(p * 14.0) * 0.6 + pzV(p * 41.0) * 0.4;
        m.h = saturate(0.08 + max(big * 0.92, small * 0.62) * (0.72 + 0.28 * lie) + (lie - 0.5) * 0.22 + gritty * 0.16);
        float3 tone = pzNoise3(q * 150.0 + 3.0) * pzSeen(0.006, px);
        m.color = A * (0.96 + tone.x * 0.10 + gritty * 0.10) * (1.0 + tone.y * float3(0.05, 0.01, -0.06));
        // Rust and damp have crept into it in places, dirt down in it all.
        float rust = pzV(p * 23.0 + 90.0) * 0.45 + pzV(p * 75.0) * 0.30 + pzV(q * 240.0) * 0.25;
        m.color = mix(m.color, A * float3(0.84, 0.68, 0.52), smoothstep(0.53, 0.72, rust) * 0.42);
        m.color = mix(m.color, A * float3(0.80, 0.90, 0.95), smoothstep(0.52, 0.72, pzV(p * 17.0 + 33.0) * 0.6 + pzV(p * 90.0 + 3.0) * 0.4) * 0.35);
        m.color *= 0.80 + 0.20 * smoothstep(0.0, 0.42, m.h);
    } else if (which == PZ_slate) {
        // Split by hand: thin sheets that end in little cliffs, and rust
        // where iron was.
        m = pzSlate(p, px, A, B, C, finish, rough);
    } else if (which == PZ_boardFormed) {
        // Poured against sawn boards: each leaves its grain, its own depth
        // and a thin fin where the cement crept between two.
        const float W = 0.12;
        float row = floor(p.y / W), y = p.y - (row + 0.5) * W;
        float3 r = pzRand3(int3(int(row), 7, 3), salt);
        float run = p.x / 2.4 + r.x, k = floor(run), x = (run - k - 0.5) * 2.4;
        float3 b = pzRand3(int3(int(row), int(k), 5), salt);
        // The board's grain, pressed in: a few arches and long lines.
        float2 g = float2(p.x * 0.05, y + (b.z - 0.5) * 0.09 + (pzV(float3(p.x * 1.3, row, 3.0)) - 0.5) * 0.05);
        float arch = length(float2(g.x * 1.2, g.y)) * 260.0 + (pzV(float3(p.x * 3.0, y * 30.0, row)) - 0.5) * 2.4;
        float ring = pow(fract(arch), 3.0) * pzSeen(0.004, px);
        float fibre = pzN(float3(p.x * 0.03, p.y, row * 3.0), 520.0, px);
        float edge = min(W * 0.5 - abs(y), 1.2 - abs(x));
        float fin = (1.0 - smoothstep(0.0, 0.0022, edge)) * (0.35 + 0.65 * pzV(float3(p.x * 40.0, row, 9.0)));
        PzFlat c = pzFlatAt(p.xy * 52.0, 1.0, salt + 3u); float3 rc = pzRand3(int3(c.id, 6), salt + 4u);
        float hole = rc.x < 0.10 ? 1.0 - smoothstep(0.7, 1.0, c.d / (0.05 + 0.16 * rc.y * rc.y)) : 0.0;
        float cloud = pzCloud(p, 3.0, px);
        float sand = pzN(p, 1100.0, px);
        m.color = mix(A, cloud > 0 ? C : B, saturate(abs(cloud) * 1.7)) * (1.0 + (b.x - 0.5) * 0.22 + fibre * 0.30 - ring * 0.13 + sand * 0.12);
        m.color *= (1.0 - hole * 0.6) * (1.0 + fin * 0.10);
        if (finish == 3) m.color *= 1.0 - 0.35 * smoothstep(0.42, 0.8, pzV(float3(p.x * 13.0, p.y * 0.9, 5.0)));
        m.h = saturate(0.30 + (b.y - 0.5) * 0.34 + fibre * 0.26 - ring * 0.18 + sand * 0.05 + fin * 0.42) * (1.0 - hole);
    } else if (which == PZ_square || which == PZ_subway || which == PZ_hexagon || which == PZ_penny || which == PZ_large) {
        float L = which == PZ_square ? 0.1 : (which == PZ_subway ? 0.15 : (which == PZ_hexagon ? 0.1 : (which == PZ_penny ? 0.022 : 0.6)));
        PzPiece t = pzPiece(which, layout, p.xy, L, L / max(aspect, 1.0), joint);
        float3 r = pzRand3(t.id, salt + 11u), r1 = pzRand3(t.id, salt + 12u);
        bool gloss = finish == 1;
        // No tiler sets two alike: each its shade, and tipped a hair, which
        // is what breaks a reflection up from tile to tile.
        float3 body = A; float polish = rough; float sunk = 0;
        if (cut > 0) {
            float3 at = float3(r1.x > 0.5 ? t.at : -t.at, 0.0) + r * 7.0 + r1.zxy * 5.0;
            if (cut == PZ_slate) {
                PzMade s = pzSlate(at, px, A, B, mix(A, C, 0.4), 0, rough);
                body = s.color * (0.88 + 0.24 * r.z);
                sunk = s.h * 2.2 - 1.0;
            } else {
                PzMade s = pzStone(cut, at, px, A, B, C, D, finish, rough);
                body = s.color; polish = s.rough;
            }
        } else {
            body = A * (1.0 + (r.x - 0.5) * (which == PZ_large ? 0.11 : 0.085)) * (1.0 + (r.y - 0.5) * float3(0.020, 0.0, -0.030));
            float pool = pzCloud(float3(t.at, r.z * 40.0), which == PZ_penny ? 120.0 : 34.0, px);
            body *= 1.0 + pool * (which == PZ_large ? 0.06 : 0.03);
            // Glaze thins over the edge and shows the clay a little.
            float rim = 1.0 - smoothstep(0.0, 0.0022, t.edge);
            body *= 1.0 - rim * (gloss ? 0.10 : 0.05);
            if (!gloss) body *= 1.0 + pzCloud(float3(t.at, r.y * 30.0), 300.0, px) * (which == PZ_large ? 0.12 : 0.05);
        }
        float3 own = float3(t.at, r.z * 40.0 + r1.x * 11.0);
        // A big tile's edge is worn soft in places; a glazed one's is a thin
        // roll of glass, nearly even, with a nick here and there.
        float soft = which == PZ_large ? 0.0026 * (0.15 + 2.4 * smoothstep(0.36, 0.72, pzV(own * 24.0 + 9.0) * 0.7 + pzV(own * 95.0) * 0.3))
            : 0.00050 * (0.7 + 0.7 * pzV(own * 9.0 + 9.0) + 2.2 * smoothstep(0.70, 0.80, pzV(own * 150.0 + 27.0) * 0.6 + pzV(own * 37.0 + 5.0) * 0.4));
        // Pressed and fired clay: edges a little wavy, and grout smeared unevenly over them.
        float wavy = (pzV(own * 19.0) - 0.5) * (which == PZ_large ? 0.0005 : 0.00004) + (pzV(own * 130.0) - 0.5) * (which == PZ_large ? 0.00006 : 0.00002);
        // Knocks an edge took on its way here: a few, each its own size.
        float knock = smoothstep(0.64, 0.86, pzV(own * 21.0 + 71.0) * 0.72 + pzV(own * 120.0) * 0.28);
        if (cut == 0 && !gloss && which == PZ_large) wavy -= knock * 0.0006 * (0.3 + 0.9 * pzV(own * 150.0 + 4.0));
        float smear = (pzV(p * 90.0) - 0.5) * (which == PZ_large ? 0.00045 : 0.00016);
        t.edge += wavy + smear * 0.7;
        float up = smoothstep(-0.0004, soft, t.edge);
        up = mix(up, sqrt(saturate(1.0 - (1.0 - up) * (1.0 - up))), 0.7);
        float seenJ = joint > 0.0 ? 1.0 : 0.0;
        float inside = smoothstep(-max(px, 0.0002) * 0.5, max(px, 0.0002) * 0.5, t.edge);
        float lean = dot(t.at, r1.xy - 0.5) * (gloss ? 7.0 : 3.0) / max(L / 0.1, 1.0);
        // Pinholes, dimples and the wipe marks of a cloth.
        float pin = smoothstep(0.83, 0.88, pzV(own * float3(820.0, 820.0, 1.0))) * pzSeen(0.0015, px) * smoothstep(0.45, 0.75, pzV(own * float3(30.0, 30.0, 1.0) + 50.0)) * (which == PZ_large ? 0.45 : 0.16);
        float worn = smoothstep(0.42, 0.72, pzV(own * 13.0 + 5.0) * 0.6 + pzV(own * 47.0 + 9.0) * 0.4);
        float skin = (pzN(own, 480.0, px) * 0.6 + pzN(own, 1150.0, px) * 0.8) * (0.22 + 1.3 * worn);
        // Hollows where the press let go, wide and barely there.
        float dish = (pzV(own * 90.0 + 15.0) - 0.5) * worn + (pzV(own * float3(140.0, 60.0, 1.0) + 33.0) - 0.5) * (1.0 - worn) * 0.5;
        // A few fine scratches, each its own length, bend and way; and a film
        // of grout the sponge missed.
        float nick = 0.0;
        if (cut == 0 && which != PZ_penny) {
            PzFlat sc = pzFlatAt(own.xy * 26.0, 0.8, 52u); float3 rs = pzRand3(int3(sc.id, int(r.x * 900.0)), 53u), rt = pzRand3(int3(sc.id, int(r.x * 900.0)), 54u);
            if (rs.x < 0.13) {
                float a = rs.y * 6.2832; float2 u = float2(dot(sc.at, float2(cos(a), sin(a))), dot(sc.at, float2(-sin(a), cos(a)))) / 26.0;
                float far = 0.0010 + 0.0050 * rt.x * rt.x;
                float off = abs(u.y + u.x * u.x * (rt.y - 0.5) * 16.0), w = 0.00005 + 0.00010 * rt.z;
                nick = (1.0 - smoothstep(w * 0.5, max(w * 1.6, px), off)) * min(w / max(px, 1e-6), 1.0) * (1.0 - smoothstep(far * 0.5, far, abs(u.x)));
            }
            float film = exp(-max(t.edge, 0.0) / 0.0014) * smoothstep(0.55, 0.72, pzV(p * 47.0 + 81.0) * 0.6 + pzV(p * 190.0) * 0.4);
            // Glass wipes clean; a matte face holds on to it.
            if (!gloss) body = mix(body, grout * 1.08, film * 0.45);
            body *= 1.0 - nick * 0.10;
        }
        // The glaze a breath warmer or cooler.
        if (cut == 0) body *= 1.0 + (pzNoise3(own * 23.0) + pzNoise3(own * 71.0 + 5.0) * 0.6) * float3(0.022, 0.008, 0.026);
        // A big tile is pressed stone dust: its skin shows sand, small
        // hollows and the odd scuff where it was carried.
        float hollow = 0.0;
        if (which == PZ_large && cut == 0) {
            skin += pzN(own, 170.0, px) * 0.7 + pzN(own + 3.0, 330.0, px) * 1.1 + pzN(own + 8.0, 61.0, px) * 0.4;
            float bunch = pzV(own * 11.0 + 23.0) * 0.6 + pzV(own * 31.0) * 0.4;
            // Sandy in places, nearly closed in others.
            float open_ = 0.35 + 1.5 * smoothstep(0.35, 0.72, bunch);
            skin *= open_;
            // Hollows of every size from a pinprick to a fingertip, each alone.
            float n1 = pzV(own * float3(47.0, 63.0, 1.0) + 61.0) * 0.55 + pzV(own * 170.0) * 0.30 + pzV(own * 420.0) * 0.15;
            float n2 = pzV(own * float3(190.0, 230.0, 1.0) + 31.0) * 0.7 + pzV(own * 470.0) * 0.3;
            // Dragged by the screed in some, round in others, deep or only a shade.
            float n3 = pzV(own * float3(30.0, 210.0, 1.0) + 87.0) * 0.7 + pzV(own * 300.0 + 2.0) * 0.3;
            float deep = smoothstep(0.30, 0.75, pzV(own * 21.0 + 95.0));
            hollow = max(max(smoothstep(0.735, 0.90, n1) * deep, smoothstep(0.76, 0.90, n2 + (bunch - 0.5) * 0.42) * (0.35 + 0.6 * deep)), smoothstep(0.77, 0.92, n3) * 0.35 * (1.0 - deep));
            body *= 1.0 + pzCloud(own, 5.0, px) * 0.06 + pzN(own, 330.0, px) * 0.07 + pzN(own.yzx, 170.0, px) * 0.05;
            // The stone dust left its own small pits everywhere, more of them where it is open.
            float grainy = smoothstep(0.54, 0.80, pzV(own * float3(150.0, 205.0, 1.0) + 19.0)) * pzSeen(0.004, px) * (0.25 + 0.75 * worn);
            float fine = smoothstep(0.52, 0.80, pzV(own.yxz * float3(330.0, 290.0, 1.0) + 41.0)) * pzSeen(0.0025, px) * (0.3 + 0.7 * worn);
            // A corner knocked off an edge here and there.
            PzFlat ch = pzFlatAt(own.xy * 15.0, 0.9, 49u); float3 rc = pzRand3(int3(ch.id, int(r.z * 900.0)), 50u);
            float bite = rc.x < 0.22 ? smoothstep(1.0, 0.55, ch.d / (0.06 + 0.30 * rc.y * rc.y) + (pzV(own * 130.0 + 3.0) - 0.5) * 0.9) * smoothstep(0.014, 0.004, t.edge + (pzV(own * 210.0) - 0.5) * 0.006) : 0.0;
            hollow = max(hollow, bite * (0.7 + 0.5 * pzV(own * 330.0)));
            hollow = max(hollow, max(grainy * 0.30, fine * 0.24));
            body *= 1.0 - hollow * 0.10 + pzCloud(own, 9.0, px) * 0.05;
        }
        // What a mop pushes to the edges and leaves.
        float grime = exp(-max(t.edge, 0.0) / (which == PZ_large ? 0.0055 : 0.0012)) * smoothstep(0.25, 0.8, pzV(p * 13.0 + 6.0) * 0.6 + pzV(p * 61.0) * 0.4);
        if (!gloss) body *= 1.0 - grime * float3(0.15, 0.17, 0.20);
        body *= 1.0 - pin * 0.22;
        body *= 1.0 + skin * (gloss ? 0.02 : 0.06);
        float wiped = pzHairs(own, normalize(float3(0.9, r.x - 0.5, 0.0)), 0.0012, px) * smoothstep(0.5, 0.75, pzV(p * 9.0));
        float wave = -pin * 0.045 - hollow * 0.62 + (which == PZ_large ? (pzV(own * 55.0) - 0.5) * 0.10 + pzN(own, 240.0, px) * 0.10 : 0.0) + skin * (gloss ? 0.008 : (which == PZ_large ? 0.085 : 0.024)) + (gloss || cut > 0 ? 0.0 : dish * 0.006 - nick * 0.05) + pzN(float3(t.at, r.z * 50.0), 26.0, px) * (gloss ? 0.16 : 0.05) + pzN(float3(t.at, r.x * 50.0), 75.0, px) * (gloss ? 0.035 : 0.02);
        float sand = pzN(p, 1300.0, px) + pzN(p + 5.0, 600.0, px) * 0.8;
        // A glazed tile's rounded edge stands well proud; a matte or cut one
        // is grouted nearly flush.
        float gh = (gloss ? 0.46 : 0.66) + sand * 0.03 + (pzV(p * 45.0) - 0.5) * 0.16 + (pzV(p * 300.0) - 0.5) * 0.02;
        float3 gc = grout * (1.0 + sand * (which == PZ_large ? 0.22 : 0.08) + pzCloud(p, 9.0, px) * 0.45 + pzCloud(p, 70.0, px) * 0.12) * (1.0 + pzNoise3(p * 21.0 + 2.0) * float3(0.05, 0.0, 0.07));
        // Shaded where it sits below the tiles' edges.
        gc *= 0.86 + 0.14 * smoothstep(0.0, joint * 0.5 + 1e-5, -t.edge);
        m.color = mix(mix(body, gc, 1.0 - inside), body, 1.0 - seenJ);
        m.rough = mix(0.95, clamp(polish + (r.z - 0.5) * 0.03 + wiped * 0.12 + pzCloud(own, 40.0, px) * 0.10, 0.03, 1.0), inside);
        m.h = mix(gh, saturate(0.86 + lean + wave + sunk * 0.2) * up + gh * (1.0 - up), max(up, 1.0 - seenJ));
    } else if (which == PZ_brick) {
        float L = 0.215, W = 0.065;
        PzPiece t = pzPiece(which, layout, p.xy + pzNoise3(p * 1.5).xy * 0.009 + pzNoise3(p * 5.0).xy * 0.003, L, W, joint);
        float3 r = pzRand3(t.id, salt + 11u), r1 = pzRand3(t.id, salt + 12u);
        // Every one shrank its own amount in the kiln and was set by eye.
        float3 set = pzRand3(t.id, salt + 13u) - 0.5; float slack = min(joint * 0.45, 0.005);
        if (finish != 2) {
            t.at = float2(t.at.x - t.at.y * set.z * 0.045, t.at.y + t.at.x * set.z * 0.045);
            t.half2 -= float2(set.x + 0.35, set.y + 0.35) * slack;
            t.at += (pzRand3(t.id, salt + 14u).xy - 0.5) * slack * 0.8;
            float2 in_ = t.half2 - abs(t.at); t.edge = min(in_.x, in_.y);
        }
        float2 at = t.at; float3 own = float3(at, r.z * 40.0 + r1.x * 17.0);
        bool painted = finish == 2, old = finish == 3;
        // Edges that were wet clay once: wavy, nicked, worn at the corners.
        float wavy = (pzV(own * float3(26.0, 26.0, 1.0)) - 0.5) * 0.005 + (pzV(own * float3(95.0, 95.0, 1.0)) - 0.5) * 0.0032
            + pzN(own, 330.0, px) * 0.0016;
        float2 cn = t.half2 - abs(at);
        float corner = max(0.0, 0.011 - length(max(float2(0.011) - cn, 0.0)));
        float e = min(t.edge, min(cn.x, cn.y) < 0.011 && max(cn.x, cn.y) < 0.011 ? corner * 0.8 : t.edge);
        e += wavy * (old ? 1.9 : 1.0) - (old ? 0.0016 : 0.0006);
        float chip = smoothstep(0.66, 0.78, pzV(own * float3(38.0, 38.0, 1.0) + 9.0)) * (1.0 - smoothstep(0.0, old ? 0.014 : 0.008, t.edge));
        e -= chip * 0.005;
        float inside = smoothstep(-0.0006 - px * 0.5, 0.0006 + px * 0.5, e);
        // Fired in a stack: some faces met the flame.
        float pick = r.x + (t.header ? 0.28 : 0.0);
        float3 col = pick < 0.52 ? A : (pick < 0.78 ? B : mix(A, C, 0.8));
        col = mix(col, B, r1.y * 0.35); col *= 0.78 + 0.40 * r.y;
        // The ones nearest the fire went blue grey.
        float blue = smoothstep(0.80, 0.94, r.x + (t.header ? 0.30 : 0.0) + r1.z * 0.12);
        col = mix(col, float3(dot(col, float3(0.3, 0.6, 0.1))) * float3(1.02, 1.0, 1.02) * 1.15, 0.08 + 0.16 * r1.x + 0.70 * blue);
        float burn = smoothstep(0.52, 0.80, pzV(own * float3(9.0, 16.0, 1.0) + 3.0) + (r1.z - 0.5) * 0.45);
        col = mix(col, C * 0.8, burn * 0.55);
        float crease = pzV(own * float3(16.0, 85.0, 1.0) + pzNoise3(own * 30.0) * 1.4);
        float coarse = pzCloud(own, 95.0, px);
        float sand = pzN(own, 900.0, px) + pzN(own + 3.0, 1900.0, px) * 0.7;
        col *= 1.0 + coarse * 0.55 + sand * 0.26 + (crease - 0.5) * 0.22;
        // Where gas and straw burnt out: ragged holes, bunched, long in the
        // way the clay was pressed.
        float bunch = pzV(own * float3(24.0, 30.0, 1.0) + 13.0);
        float holes = pzV(own * float3(210.0, 330.0, 1.0) + pzNoise3(own * 150.0) * 1.2) * 0.62 + pzV(own * float3(560.0, 700.0, 1.0)) * 0.38;
        float pit = smoothstep(0.66, 0.78, holes + (bunch - 0.64 + (r1.y - 0.5) * 0.22) * 0.60) * pzSeen(0.003, px);
        col *= 1.0 - pit * 0.55;
        // Salt and lime, pale, where rain has run.
        float lime = smoothstep(old ? 0.50 : 0.66, 0.86, pzV(p * float3(5.0, 3.0, 1.0) + 7.0) * 0.75 + 0.12 + pzCloud(own, 45.0, px) * 0.75);
        col = mix(col, D, lime * (old ? 0.34 : 0.18));
        // Tears where the clay folded: short, level and open.
        float fold = pzV(own * float3(13.0, 70.0, 1.0) + pzNoise3(own * float3(45.0, 45.0, 1.0)) * 1.6);
        float tore = smoothstep(0.62, 0.76, pzV(own * float3(15.0, 40.0, 1.0) + 77.0));
        float crack = (1.0 - smoothstep(0.0, 0.014 + 0.05 * tore * pzV(own * 130.0), abs(fold - 0.5))) * tore * smoothstep(0.35, 0.6, pzV(own * 190.0 + 7.0));
        col *= 1.0 - crack * 0.40;
        // Soot and rubbed corners.
        col *= 1.0 - 0.30 * smoothstep(0.55, 0.85, pzV(own * 42.0 + 19.0) + pzCloud(own, 240.0, px) * 0.6) * r1.y;
        float msand = pzN(p, 760.0, px) + pzN(p + 3.0, 1700.0, px) * 0.8;
        float mlump = (pzV(p * 120.0) - 0.5) * 0.8 + (pzV(p * 38.0) - 0.5) * 0.8;
        float3 mort = grout * (1.0 + msand * 0.34 + mlump * 0.16 + pzCloud(p, 5.0, px) * 0.24);
        mort *= 0.72 + 0.28 * smoothstep(0.0, 0.003, -e);
        if (old) mort *= 0.80 + 0.25 * pzV(p * float3(5.0, 3.0, 1.0));
        // Struck mortar, dished between the bricks.
        float mh = 0.22 + 0.10 * msand + 0.18 * mlump - (old ? 0.08 : 0.0);
        float bh = 0.80 + coarse * 0.26 + sand * 0.09 + (crease - 0.5) * 0.26 + (r1.x - 0.5) * 0.18 - pit * 0.42 - crack * 0.34 + pzCloud(own, 200.0, px) * 0.30
            + dot(at, r1.yz - 0.5) * 2.4;
        float round_ = smoothstep(-0.0008, 0.0042, e);
        if (painted) {
            float worn = smoothstep(0.72, 0.8, pzV(p * 34.0) * 0.7 + pzV(p * 130.0) * 0.3);
            float3 coat = A * (1.0 + pzCloud(p, 3.0, px) * 0.05 + (r.y - 0.5) * 0.02);
            coat *= 0.92 + 0.08 * inside;
            col = coat; mort = coat;
            m.rough = rough; (void)worn;
            mh += 0.10; bh = 0.80 + (bh - 0.80) * 0.6;
        } else {
            m.rough = 0.93;
        }
        m.color = mix(mort, col, inside);
        m.h = saturate(mix(mh, bh, round_));
    } else if (which == PZ_cutPile || which == PZ_loopPile || which == PZ_shag || which == PZ_flatWeave) {
        // The way the pile leans, crushed one way and the other by feet: a
        // lean toward the eye shows the dark between tufts, away the tips.
        float lay = pzV(p * 4.2) * 0.55 + pzV(p * 13.0 + 5.0) * 0.45 - 0.5;
        if (which == PZ_cutPile) {
            const float s = 0.0042;
            float2 lean = (pzNoise3(p * 11.0).xy) * 0.9;
            PzFlat c = pzFlatAt(p.xy / s + lean, 0.85, salt); float3 r = pzRand3(int3(c.id, 2), salt + 1u);
            float seen = pzSeen(s, px);
            // Each tuft two plies twisted, its cut end a brush of fibres.
            float ang = atan2(c.at.y, c.at.x) + r.x * 6.28 + c.d * 5.0;
            float ply = 0.5 + 0.5 * cos(ang * 2.0);
            float fib = pzN(float3(c.at * 3.0 + r.xy * 9.0, r.z * 9.0), 3.1, px / s) + pzV(float3(p.xy * 5200.0, 1.0)) * pzSeen(0.0002, px) * 0.5;
            float tip = saturate(1.0 - c.d * c.d * 2.1);
            m.h = saturate(tip * (0.68 + 0.32 * r.y) * (0.86 + 0.14 * ply) + fib * 0.16);
            float shade = 0.40 + 0.72 * m.h + (r.z - 0.5) * 0.24 + fib * 0.22;
            m.color = A * mix(0.86, shade, seen) * (1.0 + lay * 0.42);
            m.h = mix(0.6, m.h, seen);
        } else if (which == PZ_loopPile) {
            // Loops in rows, no two quite alike, their yarn a twist of many
            // fibres that stray over the next.
            const float s = 0.0064;
            float2 q = p.xy / float2(s * 1.15, s); q += pzNoise3(p * 38.0).xy * 0.5 + pzNoise3(p * 9.0).xy * 0.5;
            float2 g = q; g.x += (int(floor(q.y)) & 1) != 0 ? 0.5 : 0.0;
            float3 frizz = pzNoise3(float3(p.xy * 620.0, 2.0)) * 0.24 + pzNoise3(float3(p.xy * 1700.0, 5.0)) * 0.18;
            PzFlat c = pzFlatAt(g + frizz.xy * pzSeen(0.0016, px), 0.42, salt); float3 r = pzRand3(int3(c.id, 2), salt + 1u), r2 = pzRand3(int3(c.id, 5), salt + 2u);
            float seen = pzSeen(s, px);
            float turn = 1.1 + (r2.x - 0.5) * 1.5; float3 way = float3(cos(turn), sin(turn), 0.0);
            float hair = pzHairs(float3(p.xy, r.x * 0.1), way, 0.00075, px) + pzHairs(float3(p.xy, r.y * 0.1), way, 0.0002, px) * 0.6;
            float dome = saturate(1.0 - c.d * c.d * 1.7) * smoothstep(-0.10, 0.16, c.edge + frizz.z * 0.3);
            float ply = pzHairs(float3(p.xy, r.z * 0.1), normalize(float3(way.y, way.x, 0.0)), 0.0022, px);
            m.h = saturate(dome * (0.62 + 0.34 * r.y) + hair * 0.30 + ply * 0.12);
            // Heathered: fibres of a second colour spun through the first,
            // and a few of any.
            float mixed = pzV(float3(dot(p.xy, way.xy) * 90.0, dot(p.xy, float2(-way.y, way.x)) * 1500.0, r.x * 9.0));
            float mixed2 = pzV(float3(p.xy * 260.0, 8.0));
            float3 yarn = mix(A * (0.84 + 0.32 * r.x), mix(A, B, 0.75), smoothstep(0.52, 0.70, mixed) * 0.7);
            yarn = mix(yarn, yarn * (0.55 + 1.0 * pzRand3(int3(int2(floor(p.xy * 900.0)), 3), 9u)), smoothstep(0.35, 0.7, mixed2) * 0.55 * pzSeen(0.0011, px));
            yarn = r.z > 0.86 ? mix(yarn, B, 0.55) : yarn;
            // No two fibres took the dye the same.
            float3 dye = pzNoise3(float3(p.xy * 780.0, 4.0)) + pzNoise3(float3(p.xy * 1900.0, 6.0)) * 0.8;
            yarn *= 1.0 + dye * 0.62 * pzSeen(0.0010, px) + (r2 - 0.5) * 0.16;
            float3 mean_ = mix(A, B, 0.28);
            m.color = mix(mean_ * 0.74, yarn * (0.50 + 0.56 * m.h + hair * 0.70), seen) * (1.0 + lay * 0.20 + pzCloud(p, 60.0, px) * 0.20);
            // Stray fibres lying over the top.
            float stray = pzVein(float3(p.xy * 210.0, 4.0), 0.010, px * 210.0) * smoothstep(0.62, 0.72, pzV(float3(p.xy * 85.0, 6.0)));
            m.color = mix(m.color, A * 1.15, stray * 0.5 * seen);
            m.h = mix(0.6, m.h, seen);
        } else if (which == PZ_shag) {
            // Long strands fallen across each other; the one on top is seen.
            const float s = 0.0125;
            float2 q = p.xy / s; int2 c = int2(floor(q));
            float best = 0.0; float3 rb = float3(0.5); float tb = 0.5, ab = 0.0;
            float2 flow = pzNoise3(p * 5.0).xy * 2.4 + float2(0.35, -0.5);
            for (int j = -2; j <= 2; j++) for (int i = -2; i <= 2; i++) for (int k = 0; k < 4; k++) {
                int3 id = int3(c + int2(i, j), k); float3 r = pzRand3(id, salt), r2 = pzRand3(id, salt + 5u);
                float2 root = float2(c + int2(i, j)) + r.xy;
                float2 dir = flow + (r2.xy - 0.5) * 2.6; dir = normalize(dir + 1e-4) * (1.5 + 0.8 * r2.z);
                float2 w = q - root;
                float t = saturate(dot(w, dir) / dot(dir, dir));
                float2 bow = float2(-dir.y, dir.x) * (r.z - 0.5) * 0.55 * t * (1.0 - t) * 4.0 * 0.5;
                float d = length(w - dir * t - bow);
                float wide = 0.145 * (1.0 - 0.40 * t);
                if (d > wide) continue;
                float roundd = sqrt(1.0 - (d / wide) * (d / wide));
                float h = 0.22 + 0.50 * r2.z * (0.4 + t * (1.6 - t)) + 0.16 * roundd;
                if (h > best) { best = h; rb = r; tb = t; ab = dot(w - dir * t - bow, normalize(float2(-dir.y, dir.x))) / wide; }
            }
            float seen = pzSeen(0.0035, px);
            // Two plies wound the length of the strand.
            float ply = 0.5 + 0.5 * sin(ab * 2.2 + tb * 26.0 + rb.x * 6.0);
            float shade = 0.44 + 0.66 * best + (rb.z - 0.5) * 0.20 + (ply - 0.5) * 0.14;
            m.color = A * mix(0.78, shade, seen) * (1.0 + lay * 0.20);
            m.h = mix(0.6, saturate(best + (ply - 0.5) * 0.03), seen);
        } else {
            // Over one, under one: each yarn an arch over the one across it.
            const float s = 0.0052;
            float2 q = p.xy / s + pzNoise3(p * 60.0).xy * 0.14;
            float2 c = floor(q), v = q - c - 0.5;
            bool weft = ((int(c.x) + int(c.y)) & 1) == 0;
            float along = weft ? v.x : v.y, over = weft ? v.y : v.x;
            float seen = pzSeen(s, px);
            float arch = cos(along * 2.6) * sqrt(saturate(1.0 - over * over * 4.4));
            float line = weft ? c.y : c.x;
            float3 r = pzRand3(int3(int(line), weft ? 1 : 2, 3), salt);
            float ply = 0.5 + 0.5 * sin((over * 5.0 + (weft ? q.x : q.y) * 3.2 + r.x) * 3.1415927);
            float slub = pzV(float3((weft ? p.x : p.y) * 60.0, line, 4.0)) - 0.5;
            float3 yarn = (weft && r.y > 0.72) ? mix(A, B, 0.75) : A * (0.88 + 0.22 * r.z);
            m.h = saturate(arch * 0.9 + (ply - 0.5) * 0.08);
            m.color = mix(mix(A, B, 0.12) * 0.86, yarn * (0.34 + 0.72 * m.h) * (0.90 + 0.18 * ply + slub * 0.22), seen);
            m.color *= 1.0 + lay * 0.05;
            m.h = mix(0.6, m.h, seen);
        }
        m.rough = 0.97;
    }
    return m;
}

/// The built surface of a pattern's entries at `s` features of its frame, on
/// a face looking `ns` in it (its own two directions are the two it looks
/// away from least, up a standing face), `e8` how it lies there, a pixel `pixel` features across (0: whole, for the surface's true shape).
inline PzMade pzBuilt(float4 e0, float4 e1, float4 e2, float4 e6, float4 e7, float4 e8, float4 e9, float3 s, float3 ns, float pixel) {
    int which = int(e9.x + 0.5), flags = int(e6.y + 0.5);
    int layout = flags & 7, finish = (flags >> 3) & 7, cut = flags >> 6;
    float unit = e6.x, px = pixel * unit;
    float seed = e2.w;
    float3 P = s * unit;
    float3 B = pzLight(e9.y), C = pzLight(e9.z), D = pzLight(e9.w);
    if (int(e0.w + 0.5) == 6) {
        P += float3(seed * 1.31, seed * 0.77, seed * 1.93);
        PzMade m = pzStone(which, P, px, e0.rgb, B, C, D, finish, e7.x);
        if (pixel > 0.0) m.color *= pzLife(P, px, which <= PZ_blackMarble ? 0.045 : 0.07);
        return m;
    }
    float3 a = abs(ns);
    if (e8.w > 0.5 && e8.w < 1.5 && a.z < max(a.x, a.y)) {
        // A standing face: along it, and up it.
        float down = (P.y + e8.y * unit / e1.x);
        P = a.y >= a.x ? float3(P.x, P.z - e8.y * unit / e1.x, down) : float3(down, P.z, P.x);
    }
    // A face's own place in depth only tells it from the others.
    P.z = round(P.z * 4.0) * 3.7 + seed * 2.3;
    if (which < PZ_square || which > PZ_brick) P.xy += float2(seed * 0.71, seed * 1.13);
    PzMade m = pzLaidOn(which, P, px, e0.rgb, B, C, D, layout, finish, cut, e6.z, e7.x, pzLight(e7.w), e2.x, uint(int(seed)) * 16u + 5u);
    if (pixel > 0.0) {
        bool wall = which < PZ_carrara;
        bool glazed = which >= PZ_square && which <= PZ_penny && cut == 0;
        m.color *= pzLife(P, px, wall ? 0.035 : (glazed ? 0.030 : 0.06));
    }
    return m;
}
"""#
}
