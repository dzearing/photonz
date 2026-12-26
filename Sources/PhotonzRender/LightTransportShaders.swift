import PhotonzCore

// The graphics-chip side of the real-light renderer (`LightTransport`),
// compiled from source when the renderer is first made, so the package needs
// no Metal compiler at build time.
//
// One frame is four passes:
//   1. `trace`: per pixel, a small path tracer. The camera ray and the first
//      bounce each march the air between surfaces, gathering light scattered
//      toward the eye by the haze from every light that can see that point
//      (a shadow ray per light per step, so a solid in a beam leaves a dark
//      gap in the haze behind it). Surfaces are lit from samples on each
//      light (soft shadows from a light's size) with a physically based
//      surface (GGX specular, a clear coat, metal; for a real material its
//      layers too: measured metal, grooves, sheen, light under the surface
//      and its own detail, `shade` and `natureAt`), and one or two bounces
//      carry reflections and bounced light.
//   2. `lightMotes`: every mote of dust is lit by what can see it, and the
//      lit ones are listed with their place on screen.
//   3. `lensLights`: where each light is on screen and how much of it the
//      camera can see, for the flare.
//   4. `bright` then `compose`: the brightest parts blurred for bloom, then
//      motes, bloom and flare added, exposed, tone mapped and written out.
enum LightTransportShaders {
    static let source = #"""
#include <metal_stdlib>
using namespace metal;
#ifndef HAS_MESH
#define HAS_MESH 0
#endif
#ifndef SOFT_MESH
#define SOFT_MESH 0
#endif
#if HAS_MESH && !SOFT_MESH
#include <metal_raytracing>
using namespace raytracing;
#endif

struct Solid { float4 r0, r1, r2, pos, half_, color, mat, extra, uv, shine; };
// pos.w kind (0 box, 1 extruded field, 2 cutout card) · half_.w bevel ·
// color.w roughness
// mat: metalness, clearcoat, transmission, picture index (-1 none)
// extra.x field index · uv: a cutout's rectangle in the picture atlas ·
// shine: the rectangle of the picture marking where the card shines (a
// device's screen), zero size for none
// The fields: four words' distance fields, then the atlas of cutout pictures
// (premultiplied sRGB) in the fifth.
typedef array<texture2d<float>, 5> Fields;
struct Light { float4 pos, dir, color, extra, u, v; };
// pos.w kind (0 spot, 1 omni, 2 sun, 3 area) · dir.w radius (metres) or the
// sun's angular radius (radians) · color.w cos outer · extra.x cos inner,
// extra.y area half side · a glowing pane's light (`LitSolid.glowLight`):
// extra.z 1, extra.w the pane's half thickness, u.w and v.w its half width
// and height. It is lit on both sides, taken from the face toward what it
// lights, and never seen or flaring itself: the pane is what the eye sees.
struct Uniforms {
    float4 camPos;     // w tan(half fov)
    float4 camF;       // w aspect
    float4 camR;       // w focus distance
    float4 camU;       // w bokeh scale (pixels)
    float4 air;        // density, forward scatter, wisps, seconds
    float4 airColor;   // rgb, w ambient
    float4 background; // rgb, w far
    float4 lens;       // bloom, flare, exposure multiplier, firefly clamp
    uint4 counts;      // solids, lights, width, height
    uint4 quality;     // samples, steps, bounces, seed
    uint4 extra;       // motes, step sample offset, 0, 0
    float4 airLo;      // the box the air fills
    float4 airHi;
    float4 env;        // the light all round: map width, height, its strength (0: none); sparks' lights
    float4 aperture;   // radius m (0: a pinhole), focus distance m, blades, cat's eye
    float4 optics;     // distortion, focus plane tilt, its direction (radians), samples a pixel in all
    // The set carried on past its built edges (`LitBackdrop`), for the eye
    // alone: how far the wall runs flat to each side, the radius it bends
    // by after that, the floor's curve and how high its colour goes ·
    // half the built wall's width and height, the floor's top and underside
    // (-1e9: no floor).
    float4 set0;
    float4 set1;
    float4 set2;       // x on (1), y the camera looks past the built wall (1)
    float4 photo;      // white balance rgb, the look (0 the fixed curve, 1 neutral, 2 filmic)
};
// One triangle of the scene's meshes (`LitMesh`), in the world. Corner
// normals with the face's own in their w's; texture places; the picture's
// rectangle in the mesh atlas (zero size: none); base colour and roughness;
// metal, clear coat, glow (negative: a display, which shines and is not lit
// as paint).
struct MeshTri { float4 n0, n1, n2, uv01, uv2, rect, color, mat; };
#if HAS_MESH && SOFT_MESH
// A graphics chip with no ray tracing of its own (a Mac in a virtual
// machine) walks each mesh's tree of boxes, built once on the processor in
// the mesh's own frame (`LitMeshBVH`): two float4s a node, low corner with
// the first child or leaf start in w, high corner with the leaf's triangle
// count (0: inner) in w, as raw bits. `insts[0].info.x` counts the meshes;
// each after it is placed by its rows and pos (w scale), and its info holds
// its first triangle, first node and triangle count.
struct SoftInst { float4 r0, r1, r2, pos; uint4 info; };
#define MESH_PARAMS , device const float4 *nodes, constant MeshTri *tris, device const float4 *corners, device const uint *order, device const SoftInst *insts
#define MESH_ARGS , nodes, tris, corners, order, insts
#define MESH_KERNEL , device const float4 *nodes [[buffer(10)]], constant MeshTri *tris [[buffer(11)]], device const float4 *corners [[buffer(12)]], device const uint *order [[buffer(13)]], device const SoftInst *insts [[buffer(14)]]
#elif HAS_MESH
#define MESH_PARAMS , primitive_acceleration_structure accel, constant MeshTri *tris
#define MESH_ARGS , accel, tris
#define MESH_KERNEL , primitive_acceleration_structure accel [[buffer(10)]], constant MeshTri *tris [[buffer(11)]]
#else
#define MESH_PARAMS
#define MESH_ARGS
#define MESH_KERNEL
#endif
struct MoteIn { float4 pos; float4 info; };      // xyz + radius · sheen
struct MoteOut { float4 screen; float4 color; };  // x, y, radius px, depth · rgb
struct LensLight { float4 screen; float4 color; }; // x, y, visible, size px · rgb, a lamp's beam (1)

constant float PI = 3.14159265358979;
/// `float4`s a real material's entry takes (`LightTransport.natureStride`).
constant int NATURE_STRIDE = 27;
constant float EPS = 1e-3;
constant float LAMP_LOBE = \#(LightTransport.lampLobe);
constant float IOR = 1.5;

// MARK: Random

inline uint pcg(uint v) {
    uint state = v * 747796405u + 2891336453u;
    uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
    return (word >> 22u) ^ word;
}
struct Rng { uint s; };
inline float rnd(thread Rng &r) { r.s = pcg(r.s); return float(r.s) * (1.0 / 4294967296.0); }
inline float2 rnd2(thread Rng &r) { return float2(rnd(r), rnd(r)); }
inline float ign(float2 p) { return fract(52.9829189 * fract(dot(p, float2(0.06711056, 0.00583715)))); }

// MARK: Noise for the haze's wisps

inline float hash3(float3 p) {
    p = fract(p * 0.3183099 + 0.1); p *= 17.0;
    return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}
inline float vnoise(float3 x) {
    float3 i = floor(x); float3 f = fract(x); f = f * f * (3.0 - 2.0 * f);
    return mix(mix(mix(hash3(i + float3(0,0,0)), hash3(i + float3(1,0,0)), f.x),
                   mix(hash3(i + float3(0,1,0)), hash3(i + float3(1,1,0)), f.x), f.y),
               mix(mix(hash3(i + float3(0,0,1)), hash3(i + float3(1,0,1)), f.x),
                   mix(hash3(i + float3(0,1,1)), hash3(i + float3(1,1,1)), f.x), f.y), f.z);
}
inline float airDensity(float3 p, constant Uniforms &u) {
    float d = u.air.x;
    if (u.air.z <= 0) return d;
    // Haze drifts in slow billows with finer curls through them: three
    // octaves, pushed apart so a beam has thick and thin parts.
    float3 q = p * 1.1 + float3(0.07, 0.025, 0.04) * u.air.w;
    float n = vnoise(q) * 0.55 + vnoise(q * 2.3 + 11.0) * 0.3 + vnoise(q * 5.1 + 23.0) * 0.15;
    return d * max(0.0, 1.0 + u.air.z * (n - 0.5) * 3.0);
}

// MARK: Frames

inline float3 toLocal(constant Solid &s, float3 w) {
    float3 d = w - s.pos.xyz;
    return s.r0.xyz * d.x + s.r1.xyz * d.y + s.r2.xyz * d.z;
}
inline float3 dirToLocal(constant Solid &s, float3 d) { return s.r0.xyz * d.x + s.r1.xyz * d.y + s.r2.xyz * d.z; }
inline float3 dirToWorld(constant Solid &s, float3 l) { return float3(dot(s.r0.xyz, l), dot(s.r1.xyz, l), dot(s.r2.xyz, l)); }

inline bool slab(float3 o, float3 d, float3 h, thread float &t0, thread float &t1) {
    float3 sd = select(d, float3(1e-9), abs(d) < 1e-9);
    float3 inv = 1.0 / sd;
    float3 ta = (-h - o) * inv, tb = (h - o) * inv;
    float3 tmin = min(ta, tb), tmax = max(ta, tb);
    t0 = max(max(tmin.x, tmin.y), tmin.z);
    t1 = min(min(tmax.x, tmax.y), tmax.z);
    return t1 >= max(t0, 0.0);
}

// MARK: Distance to a solid

inline float sdRoundBox(float3 p, float3 b, float r) {
    float3 q = abs(p) - b + r;
    return length(max(q, 0.0)) + min(max(q.x, max(q.y, q.z)), 0.0) - r;
}
inline float field2D(texture2d<float> f, float3 p, float3 h) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float2 uv = float2(p.x / (2 * h.x) + 0.5, 0.5 - p.y / (2 * h.y));
    float d = f.sample(s, uv, level(0)).r;
    float2 out = max(abs(p.xy) - h.xy, 0.0);
    return d + length(out);
}
inline float solidDistance(constant Solid &s, float3 p, Fields fields) {
    int kind = int(s.pos.w);
    float r = s.half_.w;
    if (kind != 1) return sdRoundBox(p, s.half_.xyz, r);
    int fi = clamp(int(s.extra.x), 0, 3);
    float d2 = field2D(fields[fi], p, s.half_.xyz);
    float2 w = float2(d2 + r, abs(p.z) - s.half_.z + r);
    return min(max(w.x, w.y), 0.0) + length(max(w, 0.0)) - r;
}
inline float3 solidNormalLocal(constant Solid &s, float3 p, Fields fields) {
    int kind = int(s.pos.w);
    if (kind != 1 && s.half_.w <= 0) {
        float3 q = abs(p) / max(s.half_.xyz, float3(1e-6));
        if (q.x >= q.y && q.x >= q.z) return float3(sign(p.x), 0, 0);
        if (q.y >= q.z) return float3(0, sign(p.y), 0);
        return float3(0, 0, sign(p.z));
    }
    float e = kind == 0 ? max(1e-4, s.half_.w * 0.02) : 1.5e-3;
    float3 n = float3(solidDistance(s, p + float3(e,0,0), fields) - solidDistance(s, p - float3(e,0,0), fields),
                      solidDistance(s, p + float3(0,e,0), fields) - solidDistance(s, p - float3(0,e,0), fields),
                      solidDistance(s, p + float3(0,0,e), fields) - solidDistance(s, p - float3(0,0,e), fields));
    return normalize(n);
}

// MARK: Cutout cards

/// How much of a cutout card is there at a point of its own frame: its
/// picture's alpha. Light and the eye pass where it is clear.
inline float cutAlpha(constant Solid &s, float3 pL, Fields fields) {
    constexpr sampler ts(filter::linear, address::clamp_to_edge);
    float2 uv = clamp(float2(pL.x / (2 * s.half_.x) + 0.5, 0.5 - pL.y / (2 * s.half_.y)), 0.0, 1.0);
    return fields[4].sample(ts, s.uv.xy + uv * s.uv.zw, level(0)).a;
}

// MARK: Rays against the scene

/// What a ray met first: a solid by index, a mesh triangle (id -2, `prim`,
/// `bary`), or nothing (id -1).
struct Hit { float t; int id; uint prim; float2 bary; };

/// Where a ray in a solid's own frame first meets its surface, between t0
/// and t1 of its bounds, or -1. Starts inside a solid walk out of it.
inline float marchSolid(constant Solid &s, float3 o, float3 d, float t0, float t1,
                        Fields fields, int iters) {
    float t = max(t0, 0.0);
    float side = solidDistance(s, o + d * t, fields) < 0 ? -1.0 : 1.0;
    for (int i = 0; i < iters; i++) {
        float dist = solidDistance(s, o + d * t, fields) * side;
        if (dist < 2e-4) return t;
        t += dist * 0.95;
        if (t > t1 + 1e-3) return -1;
    }
    return -1;
}

#if HAS_MESH && SOFT_MESH
/// The nearest mesh triangle from `o` along `d` between EPS and `tMax`
/// (or any one, with `any`), by walking each mesh's tree in its own frame:
/// its distance, or -1. The ray is turned into the mesh's frame but not
/// made unit length there, so distances along it stay the room's.
inline float softMeshHit(float3 o, float3 dW, float tMax, bool any, thread uint &prim, thread float2 &bary,
                         device const float4 *nodes, device const float4 *corners,
                         device const uint *order, device const SoftInst *insts) {
    float best = -1, limit = tMax;
    uint meshes = insts[0].info.x;
    for (uint m = 1; m <= meshes; m++) {
        SoftInst in = insts[m];
        float s = max(in.pos.w, 1e-9);
        float3 rel = o - in.pos.xyz;
        float3 oL = (in.r0.xyz * rel.x + in.r1.xyz * rel.y + in.r2.xyz * rel.z) / s;
        float3 d = (in.r0.xyz * dW.x + in.r1.xyz * dW.y + in.r2.xyz * dW.z) / s;
        float3 inv = 1.0 / d;
        uint triBase = in.info.x, nodeBase = in.info.y;
        uint stack[48];
        int sp = 0;
        stack[sp++] = 0;
        while (sp > 0) {
            uint i = nodeBase + stack[--sp];
            float4 lo = nodes[i * 2], hi = nodes[i * 2 + 1];
            float3 t0 = (lo.xyz - oL) * inv, t1 = (hi.xyz - oL) * inv;
            float3 tn = min(t0, t1), tf = max(t0, t1);
            float near = max(max(tn.x, tn.y), tn.z), far = min(min(tf.x, tf.y), tf.z);
            if (!(far >= max(near, 0.0)) || near >= limit) continue;
            uint first = as_type<uint>(lo.w), count = as_type<uint>(hi.w);
            if (count > 0) {
                for (uint k = 0; k < count; k++) {
                    uint t = order[triBase + first + k];
                    uint c0 = (triBase + t) * 3;
                    float3 a = corners[c0].xyz, b = corners[c0 + 1].xyz, c = corners[c0 + 2].xyz;
                    float3 e1 = b - a, e2 = c - a, p = cross(d, e2);
                    float det = dot(e1, p);
                    if (abs(det) < 1e-14) continue;
                    float id = 1.0 / det;
                    float3 sv = oL - a;
                    float uu = dot(sv, p) * id;
                    if (uu < 0 || uu > 1) continue;
                    float3 q = cross(sv, e1);
                    float vv = dot(d, q) * id;
                    if (vv < 0 || uu + vv > 1) continue;
                    float tt = dot(e2, q) * id;
                    if (tt > EPS && tt < limit) {
                        limit = tt; best = tt; prim = triBase + t; bary = float2(uu, vv);
                        if (any) return best;
                    }
                }
            } else if (sp < 47) {
                stack[sp++] = first;
                stack[sp++] = first + 1;
            }
        }
    }
    return best;
}
#endif

// MARK: Fibres
//
// Fur, plush and felt (`LitFibre`): a shell `L` deep over a solid's surface
// holding strands rooted in it. A strand is found where it stands, not
// stored: the point is taken back down its strand to its root (undoing how
// far it lies over, curls and is drawn into its tuft at that height), and
// the root is near one of a grid of jittered roots or it is not. The eye
// and the light cross the shell in steps and meet a strand as often as the
// strands there cover the way (`fibreMarch`, `fibreShadow`).
// Solid fields for a solid with fibres (kinds 0 and 1): uv = length,
// spacing, root radius, lie · shine = curl, clumping, shell only (the
// solid's own surface is a mesh drawn through the acceleration structure),
// steps across the shell.

struct Fibre { float L; float spacing; float radius; float lie; float curl; float clump; float steps; bool shellOnly; };

inline bool furry(constant Solid &s) { return int(s.pos.w) != 2 && s.uv.x > 0; }
inline Fibre fibreOf(constant Solid &s) {
    Fibre f;
    f.L = s.uv.x; f.spacing = max(s.uv.y, 1e-5); f.radius = max(s.uv.z, 1e-6); f.lie = s.uv.w;
    f.curl = s.shine.x; f.clump = s.shine.y; f.shellOnly = s.shine.z > 0.5; f.steps = max(s.shine.w, 4.0);
    return f;
}
inline uint cellHash(int3 c, uint salt) {
    return pcg(as_type<uint>(c.x) * 73856093u ^ pcg(as_type<uint>(c.y) * 19349663u ^ pcg(as_type<uint>(c.z) * 83492791u + salt)));
}
inline float u01(uint h) { return float(h) * (1.0 / 4294967296.0); }
inline float3 cellPoint(int3 cell, uint h, float size) {
    return (float3(cell) + float3(u01(h), u01(pcg(h ^ 0x9e3779b9u)), u01(pcg(h + 0x7f4a7c15u)))) * size;
}
inline float3 sideOf(float3 n) {
    return abs(n.y) < 0.99 ? normalize(cross(n, float3(0,1,0))) : normalize(cross(n, float3(1,0,0)));
}

/// The strands at one point: how much of the way they cover (`cover`), the
/// strand's direction (`t`), a number of its own (`id`, for its colour) and
/// how far up it the point is (`h`, 0 at the root, 1 at the longest tip).
struct FibreAt { float cover; float3 t; float id; float h; float rad; };

/// The strands at `p`, in the solid's own frame, `d` metres off its surface
/// whose outward normal there is `n`; `footprint` is how wide a pixel is
/// there, so strands finer than it are drawn as the haze they average to.
inline FibreAt fibreAt(float3 p, float d, float3 n, Fibre f, float footprint) {
    FibreAt r; r.cover = 0; r.t = n; r.id = 0; r.rad = f.radius;
    float h = clamp(d / f.L, 0.0, 1.0);
    r.h = h;
    // Combed down the solid's own -y, along its surface.
    float3 down = float3(0, -1, 0);
    float3 c = down - n * dot(down, n);
    float cl = length(c);
    c = cl > 0.08 ? c / cl : sideOf(n);
    float3 b = cross(n, c);
    float3 q = p - n * d;
    float S = f.spacing;
    // The tuft the point is in: strands' tips gather to its middle.
    float SC = max(S * 4.0, f.L * 0.35);
    float3 cc = q; float cid = 0; float best = 1e20;
    {
        int3 base = int3(floor(q / SC - 0.5));
        for (int k = 0; k < 8; k++) {
            int3 cell = base + int3(k & 1, (k >> 1) & 1, (k >> 2) & 1);
            uint hh = cellHash(cell, 11u);
            float3 fp = cellPoint(cell, hh, SC);
            float3 dv = fp - q;
            float dn = dot(dv, n);
            dv -= n * dn;
            float dd = dot(dv, dv) + dn * dn * 0.25;
            if (dd < best) { best = dd; cc = q + dv; cid = u01(pcg(hh + 5u)); }
        }
    }
    // How a strand stands at height h: lying over (each tuft a little its
    // own way, some lifted off the rest), curling round, drawn into its tuft.
    float lift = fract(cid * 13.7);
    float swing = (fract(cid * 31.3) - 0.5) * (0.9 + 1.6 * f.curl);
    c = normalize(c * cos(swing) + b * sin(swing));
    b = cross(n, c);
    float lieTo = f.lie * f.L * 1.1 * mix(0.1, 1.3, lift);
    float curlR = f.curl * min(f.L * 0.3, SC * 0.6);
    float turns = 1.0 + 2.5 * f.curl;
    float ang = cid * 6.2831853 + h * turns * 6.2831853;
    float3 swirl = c * cos(ang) + b * sin(ang);
    float3 off = c * (lieTo * h * h) + swirl * (curlR * h);
    float k = f.clump * 0.85 * pow(h, 0.8);
    float3 x = q - off;
    float3 root = (x - cc * k) / max(1.0 - k, 0.05);
    // Its direction: the change in where it stands per unit of height.
    float dk = f.clump * 0.85 * 0.8 * pow(max(h, 0.02), -0.2);
    float3 dOff = c * (lieTo * 2.0 * h) + swirl * curlR + (-c * sin(ang) + b * cos(ang)) * (curlR * h * turns * 6.2831853);
    r.t = normalize(n * f.L + dOff + (cc - root) * dk);
    // The root nearest where this strand would grow from.
    float best2 = 1e20; uint fid = 0;
    {
        int3 base = int3(floor(root / S - 0.5));
        for (int k2 = 0; k2 < 8; k2++) {
            int3 cell = base + int3(k2 & 1, (k2 >> 1) & 1, (k2 >> 2) & 1);
            uint hh = cellHash(cell, 29u);
            float3 fp = cellPoint(cell, hh, S);
            float3 dv = fp - root;
            float dn = dot(dv, n);
            if (abs(dn) > S) continue;
            dv -= n * dn;
            float dd = dot(dv, dv);
            if (dd < best2) { best2 = dd; fid = hh; }
        }
    }
    if (best2 > 1e19) return r;
    // Most strands are a dense undercoat about half to two thirds the
    // length; one in six is a guard hair reaching the full length, standing
    // out past the rest, which is what breaks a furry outline.
    float ul = u01(pcg(fid + 7u));
    bool guard = ul > 0.84;
    float own = guard ? mix(0.85, 1.0, (ul - 0.84) / 0.16) : mix(0.4, 0.68, ul / 0.84);
    if (h > own) return r;
    float rad = f.radius * (guard ? 1.0 - 0.6 * h / own : 1.0 - 0.75 * h / own);
    float dist = sqrt(best2) * max(1.0 - k, 0.05);
    float soft = max(footprint * 0.5, rad * 0.3);
    r.cover = smoothstep(rad + soft, max(rad - soft, 0.0), dist);
    r.id = u01(pcg(fid + 3u));
    r.rad = rad;
    return r;
}

/// Which way a solid's surface faces at `p` near it: its distance's slope,
/// four samples `e` apart.
inline float3 shellNormal(constant Solid &s, float3 p, Fields fields, float e) {
    const float2 k = float2(1, -1);
    float3 g = k.xyy * solidDistance(s, p + k.xyy * e, fields) + k.yyx * solidDistance(s, p + k.yyx * e, fields)
             + k.yxy * solidDistance(s, p + k.yxy * e, fields) + k.xxx * solidDistance(s, p + k.xxx * e, fields);
    float l = length(g);
    return l > 1e-12 ? g / l : float3(0, 0, 1);
}
inline float shellEps(Fibre f) { return max(f.L * 0.05, 2e-5); }

/// Where a ray in a solid's own frame first meets one of its strands
/// between `t0` and `t1` (`fibre` set), or its own surface (`fibre`
/// clear), or -1. A strand stops the ray as often as the strands it
/// crosses cover its way (`xi` picks how far it gets), so a pixel's samples
/// see strands as often as they are there and the gaps between them.
inline float fibreMarch(constant Solid &s, float3 o, float3 d, float t0, float t1, Fields fields,
                        float xi, float jit, thread bool &fibre) {
    Fibre f = fibreOf(s);
    fibre = false;
    float t = max(t0, 0.0);
    float tau = -log(max(xi, 1e-7));
    float acc = 0;
    float dt = max(f.L / f.steps, f.radius * 0.5);
    int budget = int(f.steps * 3.0);
    bool entered = false;
    for (int i = 0; i < 256 && budget > 0; i++) {
        float3 p = o + d * t;
        float dist = solidDistance(s, p, fields);
        if (dist > f.L) {
            // Outside the shell: straight on toward it.
            t += max((dist - f.L) * 0.95, dt * 0.25);
            entered = false;
            if (t > t1) return -1;
            continue;
        }
        if (dist < 0) {
            if (f.shellOnly) return -1;
            return marchSolid(s, o, d, max(t - dt * 1.5, 0.0), t1, fields, 32);
        }
        if (!entered) {
            entered = true;
            // A ray grazing the shell crosses far more of it than one going
            // straight in: its steps lengthen to match, so it reaches the
            // strands standing out past the edge instead of giving up.
            float3 n0 = shellNormal(s, p, fields, shellEps(f));
            float across = f.L / max(abs(dot(d, n0)), 0.05);
            dt = max(max(f.L / f.steps, f.radius * 0.5), across / (f.steps * 2.5));
            t += dt * jit;
            if (t > t1) return -1;
            continue;
        }
        budget--;
        float3 n = shellNormal(s, p, fields, shellEps(f));
        FibreAt fa = fibreAt(p, dist, n, f, 0.0);
        float sigma = fa.cover / max(fa.rad, 1e-6);
        if (acc + sigma * dt >= tau) {
            fibre = true;
            return t + (tau - acc) / max(sigma, 1e-6);
        }
        acc += sigma * dt;
        t += dt;
        if (t > t1) return -1;
    }
    if (f.shellOnly) return -1;
    return marchSolid(s, o, d, t, t1, fields, 48);
}

/// How deep in strands a ray in a solid's own frame goes between `t0` and
/// `t1` (`passes` turns it into the light that gets through).
inline float fibreShadow(constant Solid &s, float3 o, float3 d, float t0, float t1, Fields fields, float jit) {
    Fibre f = fibreOf(s);
    float dt = max(f.L / max(f.steps * 0.25, 3.0), f.radius * 1.5);
    float t = max(t0, 0.0);
    float od = 0;
    bool entered = false;
    int budget = int(f.steps * 0.6);
    for (int i = 0; i < 160 && budget > 0; i++) {
        float3 p = o + d * t;
        float dist = solidDistance(s, p, fields);
        if (dist > f.L) {
            t += max((dist - f.L) * 0.95, dt * 0.25);
            entered = false;
            if (t > t1) break;
            continue;
        }
        if (!entered) {
            entered = true;
            float3 n0 = shellNormal(s, p, fields, shellEps(f));
            float across = f.L / max(abs(dot(d, n0)), 0.05);
            dt = max(max(f.L / max(f.steps * 0.25, 3.0), f.radius * 1.5), across / (f.steps * 0.5));
            t += dt * jit;
            if (t > t1) break;
            continue;
        }
        budget--;
        if (dist >= 0) {
            float3 n = shellNormal(s, p, fields, shellEps(f));
            FibreAt fa = fibreAt(p, dist, n, f, 0.0);
            od += fa.cover / max(fa.rad, 1e-6) * dt;
            if (od > 12) return od;
        }
        t += dt;
        if (t > t1) break;
    }
    return od;
}

/// A number from a ray, for the choices made along it where no sequence of
/// samples reaches (`intersectScene`, `passes`).
inline float rayNumber(float3 o, float3 d, uint salt) {
    return u01(pcg(as_type<uint>(o.x) ^ pcg(as_type<uint>(o.y) * 3u ^ pcg(as_type<uint>(o.z) ^ pcg(as_type<uint>(d.x)
               ^ pcg(as_type<uint>(d.y) * 7u ^ pcg(as_type<uint>(d.z) + salt)))))));
}

inline Hit intersectScene(float3 o, float3 d, float tMax, constant Solid *solids, uint count,
                          Fields fields MESH_PARAMS) {
    Hit h; h.t = tMax; h.id = -1; h.prim = 0; h.bary = float2(0);
#if HAS_MESH && SOFT_MESH
    {
        uint prim = 0; float2 bary = float2(0);
        float t = softMeshHit(o, d, tMax, false, prim, bary, nodes, corners, order, insts);
        if (t > 0) { h.t = t; h.id = -2; h.prim = prim; h.bary = bary; }
    }
#elif HAS_MESH
    {
        intersector<triangle_data> isect;
        isect.assume_geometry_type(geometry_type::triangle);
        isect.force_opacity(forced_opacity::opaque);
        ray r(o, d, EPS, tMax);
        auto res = isect.intersect(r, accel);
        if (res.type == intersection_type::triangle) {
            h.t = res.distance; h.id = -2; h.prim = res.primitive_id; h.bary = res.triangle_barycentric_coord;
        }
    }
#endif
    for (uint i = 0; i < count; i++) {
        constant Solid &s = solids[i];
        float3 oL = toLocal(s, o), dL = dirToLocal(s, d);
        float t0, t1;
        if (furry(s)) {
            // A solid with fibres: its strands, or its own surface under them.
            if (!slab(oL, dL, s.half_.xyz + s.uv.x + 1e-4, t0, t1)) continue;
            if (t0 >= h.t) continue;
            bool fib;
            float t = fibreMarch(s, oL, dL, t0, min(t1, h.t), fields, rayNumber(o, d, i), rayNumber(d, o, i + 77u), fib);
            if (t > EPS && t < h.t) { h.t = t; h.id = int(i); h.prim = fib ? 1u : 0u; h.bary = float2(0); }
            continue;
        }
        if (!slab(oL, dL, s.half_.xyz + 1e-4, t0, t1)) continue;
        if (t0 >= h.t) continue;
        float t;
        if (int(s.pos.w) == 2) {
            // A card is there only where its picture is.
            t = -1;
            if (t0 > EPS && cutAlpha(s, oL + dL * t0, fields) >= 0.5) t = t0;
            else if (t1 > EPS && t1 < h.t && cutAlpha(s, oL + dL * t1, fields) >= 0.5) t = t1;
            if (t <= EPS) continue;
        } else if (int(s.pos.w) == 0 && s.half_.w <= 0) {
            t = t0 > EPS ? t0 : t1;
            if (t <= EPS) continue;
        } else {
            t = marchSolid(s, oL, dL, t0, t1, fields, 96);
            if (t <= EPS) continue;
        }
        if (t < h.t) { h.t = t; h.id = int(i); }
    }
    return h;
}

// MARK: Flat clear glass

/// Glass rougher than this bends what goes through it by a sampled tilt
/// (`glassStep`, frosted) and is never a pane a straight line goes through.
constant float PANE_ROUGH = 0.1;
/// How many times one look may meet glass.
constant uint GLASS_MEETINGS = 12;
// How far a path from the eye goes on while every bounce so far was
// mirror-like, in a draft as in a finished frame: a glossy floor mirrors the
// glossy wall, which mirrors the studio's soft boxes, and a draft stopped at
// the wall showed that floor less than half as bright as the export
// (2026-12-18). A path that has gone soft stops at the quality's own count.
constant uint MIRROR_BOUNCES = 3;
// A draft pays for that with the work that shows least. A light that would
// add less than this to a pixel (linear, as exposed) is looked for only as
// often as it is worth, and counted up to match; and only this share of a
// pixel's paths, spread evenly over its samples, go on past the second
// mirror, counted up to match too. Neither makes a picture darker or
// brighter, and a finished frame does neither.
constant float FAINT_LIGHT = 0.02;
constant float LAST_MIRROR_SHARE = 0.5;
// What to count a light at once it is found, 0 not to look for it.
inline float worthLooking(float3 c, float exposure, float pick) {
    float p = max(c.r, max(c.g, c.b)) * exposure / FAINT_LIGHT;
    return p >= 1 ? 1.0 : (pick < p ? 1.0 / p : 0.0);
}
/// Frosted glass the eye looks through (`frostEye`): glossy on its face, a
/// mirror as smooth as clear glass's, and what is behind it seen dimmed to
/// this share and blurred evenly across the pane afterwards (`frostBlur`),
/// a backdrop blur, rather than traced through a rough face, which came out
/// grainy (the user, 2026-12-12: "glossy but blurred or semi transparent
/// glass, so that the background more diffused", "not textured").
constant float FROST_PASS = 0.62;
/// How nearly opposite the faces a ray goes in and out of glass by must be
/// for the glass to be a pane: about 4 degrees.
constant float PANE_PARALLEL = -0.9975;

/// A smooth surface's share of light it lets through from air into glass
/// and out again, `cosi` the cosine where it goes in: with the faces
/// parallel the way out reflects as much as the way in.
inline float fresnelGlassIn(float cosi, float ior);

#if HAS_MESH
/// The nearest triangle along `d` from `o` no further than `tMax` (and no
/// nearer than `EPS`), or below zero.
inline float meshNearest(float3 o, float3 d, float tMax, thread uint &prim, thread float2 &bary MESH_PARAMS) {
#if SOFT_MESH
    return softMeshHit(o, d, tMax, false, prim, bary, nodes, corners, order, insts);
#else
    intersector<triangle_data> isect;
    isect.assume_geometry_type(geometry_type::triangle);
    isect.force_opacity(forced_opacity::opaque);
    ray r(o, d, EPS, tMax);
    auto res = isect.intersect(r, accel);
    if (res.type != intersection_type::triangle) return -1;
    prim = res.primitive_id;
    bary = res.triangle_barycentric_coord;
    return res.distance;
#endif
}
#endif

// MARK: Water

/// The slope of wind-blown water at `xz` (metres, the world's ground
/// plane) at `t` seconds (`LitDetail.waves`): how far its height climbs per
/// metre each way. A spread of waves, the longest `longest` metres, each a
/// little over half the length of the one before, mostly downwind and
/// fanning out either side, each moving at the speed water carries a wave
/// of its length (gravity for long ones, surface tension for ripples), so
/// the pattern rolls on and never repeats. Waves shorter than about two
/// `footprint`s fade out rather than sparkle. Still water (`wind` 0) has
/// none: a mirror.
inline float2 waterSlope(float2 xz, float t, float wind, float longest, float footprint) {
    if (wind <= 0) return float2(0);
    // How steep the water is all told: about what a sea's slopes measure
    // in a light air (about 0.07) up to a strong breeze (about 0.25).
    float steep = 0.26 * sqrt(wind);
    float2 slope = float2(0);
    float L = longest;
    float total = 0;
    for (int i = 0; i < 10; i++) {
        float fi = float(i);
        // Each wave's own heading (mostly downwind, +x) and starting phase.
        float h1 = fract(sin(fi * 12.9898 + 78.233) * 43758.5453);
        float h2 = fract(sin(fi * 39.3468 + 11.135) * 24634.6345);
        float ang = (h1 - 0.5) * (1.2 + 0.15 * fi);
        float2 dir = float2(cos(ang), sin(ang));
        float k = 2 * M_PI_F / L;
        // Deep water: gravity and, for ripples, surface tension.
        float w = sqrt(9.81 * k + 7.3e-5 * k * k * k);
        // Each shorter wave a little less steep, so the longest few are
        // the lenses that draw a pool's net of light and the short ones
        // only ruffle it.
        float weight = pow(0.7, fi);
        float seen = saturate(L / max(footprint * 4.0, 1e-6) - 0.5);
        float ph = k * dot(dir, xz) - w * t + h2 * 2 * M_PI_F;
        // A sharpened wave, crests narrower than troughs, as wind-blown
        // water is: the slope of sin x + 0.15 sin 2x.
        float c = cos(ph) + 0.3 * cos(2 * ph);
        slope += dir * (c * weight * seen);
        total += weight * weight;
        L *= 0.62;
    }
    return slope * steep / sqrt(max(total * 0.5, 1e-6));
}

/// `n` tilted by wind-blown water where it faces up or down (the top of a
/// pool seen from above or from under it), and left alone on a pool's sides.
inline float3 waterTilt(float3 n, float3 p, float t, float wind, float longest, float footprint) {
    float up = abs(n.y);
    if (up < 0.5 || wind <= 0) return n;
    float2 g = waterSlope(p.xz, t, wind, longest, footprint) * smoothstep(0.5, 0.9, up);
    return normalize(n - sign(n.y) * float3(g.x, 0, g.y));
}

/// Whether material entry `idx` is water (`LitDetail.waves`).
inline bool isWater(constant float4 *natures, int idx) {
    return natures && idx >= 0 && int(natures[idx * NATURE_STRIDE + 2].w + 0.5) == 6;
}

/// How much brighter (or darker) light is where it lands `depth` metres
/// under the water's top at `s`, having come in going `down`: waves are
/// lenses, and where neighbouring bits of the surface send their light to
/// the same spot it gathers into the bright net on a pool's floor. Worked
/// out from how a small square of the surface is stretched or squeezed on
/// its way down (the light per area is the square's area over the patch it
/// lands on), so it is the same every frame and costs no photons. Waves too
/// short to focus at that depth (the sun's own width blurs them) are left
/// out. 1 for still water.
inline float waterCaustic(float3 s, float3 down, float depth, constant float4 *e) {
    float wind = e[5].y, longest = e[5].x, t = e[NATURE_STRIDE - 1].w, ior = max(e[2].x, 1.01);
    if (wind <= 0 || depth <= 1e-3 || down.y >= -0.05) return 1.0;
    float blur = max(depth * 0.012, 0.0015);
    float eps = max(blur * 0.5, 0.001);
    float dv = depth * -down.y;
    // Where a bit of the surface at `x` sends its light, on the level
    // `dv` below it.
    float3 T0 = refract(down, float3(0, 1, 0), 1.0 / ior);
    float2 straight = T0.xz * (dv / max(-T0.y, 0.2));
    // The light landing here left the surface where the waves sent it
    // here, not where the straight line meets it: found by one step back
    // along how far they push light aside, so the bright lines lie where
    // the light gathers and the floor is lit as much in all as without
    // waves.
    float2 g0 = waterSlope(s.xz, t, wind, longest, blur);
    float3 T1 = refract(down, normalize(float3(-g0.x, 1, -g0.y)), 1.0 / ior);
    if (dot(T1, T1) < 1e-6) T1 = T0;
    float2 from = s.xz - (T1.xz * (dv / max(-T1.y, 0.2)) - straight);
    float2 land[3];
    float2 at[3] = { from, from + float2(eps, 0), from + float2(0, eps) };
    for (int i = 0; i < 3; i++) {
        float2 g = waterSlope(at[i], t, wind, longest, blur);
        float3 n = normalize(float3(-g.x, 1, -g.y));
        float3 T = refract(down, n, 1.0 / ior);
        if (dot(T, T) < 1e-6) T = down;
        land[i] = at[i] + T.xz * (dv / max(-T.y, 0.2));
    }
    float2 dx = (land[1] - land[0]) / eps, dz = (land[2] - land[0]) / eps;
    float det = dx.x * dz.y - dx.y * dz.x;
    return clamp(1.0 / max(abs(det), 0.15), 0.0, 6.0);
}

/// The power of a window's tint light takes crossing `t` metres of it, `ref`
/// the thickness its tint is said for (`LitSurface.windowDepth`).
inline float windowDepth(float t, float ref) { t = max(t, 0.0); return 1.25 * t / (t + 0.25 * ref); }
/// How much one face of a window reflects at `c`, the cosine light meets it
/// at from either side: straight through glass, it leaves as it came.
inline float windowMirrors(float c, float ior) {
    c = clamp(c, 0.0, 1.0);
    float ct = sqrt(max(1 - (1 - c * c) / (ior * ior), 0.0));
    float rs = (c - ior * ct) / (c + ior * ct), rp = (ct - ior * c) / (ct + ior * c);
    return 0.5 * (rs * rs + rp * rp);
}

/// How much light gets from `o` along `d` for `tMax`: nothing behind an
/// opaque solid, tinted through a clear one. Glass bends light, so a
/// straight line through it is not in general the way light came: for light
/// landing on a surface (`glassStops`), curved glass (a ball, glass words,
/// a pane's rounded rim) stops it and the photons thrown through it
/// (`shootCaustics`) bring it. A PANE is the exception: clear glass the line
/// goes into and out of by parallel faces turns no light, it only shifts it
/// by a fraction of its thickness, so the line through it is the way light
/// came and it passes, less what the two faces mirror and tinted by the
/// glass (`natures` says each glass's index and how far it takes to colour
/// light). Left to the photons, the floor seen through a row of panes was
/// lit only through the gaps between them, by the few samples a pixel had
/// on that sliver of the light: a white speckle over every pane (the
/// Lamplighter reel, 2026-12-10). The haze, the dust and the flare still see
/// a light straight through glass. A lamp's own beam (`lampFlare`) asks with
/// GLASS_BENDS: a lens in front of a lamp, a lighthouse's or a headlamp's,
/// turns its light but sends it on, so clear glass of any shape lets it by,
/// less what its faces mirror and what its colour takes; frosted glass
/// scatters the beam, and stops it.
constant int GLASS_BENDS = 2;
inline float3 passes(float3 o, float3 d, float tMax, constant Solid *solids, uint count,
                     Fields fields, int glassStops, constant float4 *natures MESH_PARAMS) {
    float3 vis = float3(1);
#if HAS_MESH
    if (tMax > EPS && !glassStops) {
#if SOFT_MESH
        uint prim = 0; float2 bary = float2(0);
        if (softMeshHit(o, d, tMax, true, prim, bary, nodes, corners, order, insts) > 0) return float3(0);
#else
        intersector<triangle_data> isect;
        isect.assume_geometry_type(geometry_type::triangle);
        isect.force_opacity(forced_opacity::opaque);
        isect.accept_any_intersection(true);
        ray r(o, d, EPS, tMax);
        if (isect.intersect(r, accel).type == intersection_type::triangle) return float3(0);
#endif
    } else if (tMax > EPS) {
        // Each surface in turn: a sheet on a face lets it by, a pane's two
        // faces let it through, anything else stops it.
        float from = 0;             // where along the line the next look starts
        bool inside = false;
        float3 inN = float3(0), tint = float3(1);
        float inAt = 0, absorb = 0;
        bool done = false;
        // Window glass: straight through, in by one face and out by any
        // other, and out of it where the line starts inside (a seat under a
        // canopy).
        float winAt = -1, winRef = 0;
        float3 winTint = float3(1);
        bool inWater = false;
        float waterAt = 0, waterAbsorb = 0;
        float3 waterTint = float3(1);
        for (int k = 0; k < 12; k++) {
            uint prim = 0; float2 bary = float2(0);
            float t = meshNearest(o + d * from, d, tMax - from, prim, bary MESH_ARGS);
            if (t <= 0) { done = true; break; }
            float at = from + t;
            constant MeshTri &tri = tris[prim];
            // Look on from just short of it, so a face a hair behind (a
            // sheet's face, a thin pane's far side) is still met.
            from = at - (EPS - 1e-4);
            if (tri.uv2.w > 0.5) continue;
            if (tri.mat.w <= 0 || tri.mat.z < 0 || tri.color.w >= PANE_ROUGH) return float3(0);
            float w0 = 1 - bary.x - bary.y;
            float3 face = normalize(float3(tri.n0.w, tri.n1.w, tri.n2.w));
            float3 n = normalize(tri.n0.xyz * w0 + tri.n1.xyz * bary.x + tri.n2.xyz * bary.y);
            float3 nOut = dot(n, face) >= 0 ? n : face;
            int ni = natures ? int(tri.uv2.z + 0.5) - 1 : -1;
            float ior = ni >= 0 ? natures[ni * NATURE_STRIDE + 2].x : IOR;
            float absorbDist = ni >= 0 ? natures[ni * NATURE_STRIDE + 2].z : 0.0;
            float c = dot(nOut, d);
            float win = ni >= 0 ? natures[ni * NATURE_STRIDE + 25].z : 0.0;
            if (isWater(natures, ni)) {
                // Water lets light through to what is under it, less what
                // its top mirrors and its colour takes over the depth, and
                // gathered or spread by its waves (`waterCaustic`).
                vis *= tri.mat.w * (1 - windowMirrors(abs(c), ior));
                if (c < 0) { inWater = true; waterAt = at; waterTint = tri.color.rgb; waterAbsorb = absorbDist; }
                else {
                    float span = at - (inWater ? waterAt : 0.0);
                    float3 tintBy = inWater ? waterTint : tri.color.rgb;
                    float by = inWater ? waterAbsorb : absorbDist;
                    vis *= by > 0 ? pow(max(tintBy, float3(1e-4)), float3(span / by)) : tintBy;
                    if (nOut.y > 0.5) vis *= waterCaustic(o + d * at, -d, span, natures + ni * NATURE_STRIDE);
                    inWater = false;
                }
                if (max(vis.r, max(vis.g, vis.b)) < 1e-3) return float3(0);
                if (from >= tMax - EPS) { done = true; break; }
                continue;
            }
            if (win > 0) {
                vis *= tri.mat.w * (1 - windowMirrors(abs(c), ior));
                if (c < 0) { winAt = at; winRef = win; winTint = tri.color.rgb; }
                else { vis *= pow(max(tri.color.rgb, float3(1e-4)), float3(windowDepth(at - max(winAt, 0.0), win))); winAt = -1; }
                if (max(vis.r, max(vis.g, vis.b)) < 1e-3) return float3(0);
                if (from >= tMax - EPS) { done = true; break; }
                continue;
            }
            if (c < 0) {
                if (inside && glassStops != GLASS_BENDS) return float3(0);
                inside = true; inN = nOut; inAt = at;
                vis *= tri.mat.w * fresnelGlassIn(-c, ior);
                if (absorbDist > 0) { tint = tri.color.rgb; absorb = absorbDist; }
                else { vis *= tri.color.rgb; absorb = 0; }
            } else {
                if (glassStops != GLASS_BENDS && (!inside || dot(inN, nOut) > PANE_PARALLEL)) return float3(0);
                inside = false;
                vis *= tri.mat.w;
                if (absorb > 0) vis *= pow(max(tint, float3(1e-4)), float3((at - inAt) / absorb));
            }
            if (max(vis.r, max(vis.g, vis.b)) < 1e-3) return float3(0);
            if (from >= tMax - EPS) { done = true; break; }
        }
        if (!done || (inside && glassStops != GLASS_BENDS)) return float3(0);
        if (winAt >= 0) vis *= pow(max(winTint, float3(1e-4)), float3(windowDepth(tMax - winAt, winRef)));
    }
#endif
    for (uint i = 0; i < count; i++) {
        constant Solid &s = solids[i];
        float3 oL = toLocal(s, o), dL = dirToLocal(s, d);
        float t0, t1;
        if (furry(s)) {
            // A furry thing's own body stops light; its strands thin it.
            float f0, f1;
            if (!slab(oL, dL, s.half_.xyz + s.uv.x, f0, f1)) continue;
            if (f0 > tMax || f1 < EPS) continue;
            if (s.shine.z < 0.5 && slab(oL, dL, s.half_.xyz, t0, t1) && !(t0 > tMax || t1 < EPS)) {
                if (marchSolid(s, oL, dL, t0, min(t1, tMax), fields, 40) >= 0) return float3(0);
            }
            // A strand is translucent: much of the light it meets goes on
            // through it, taking its colour (why fur lit from behind glows
            // and its shadow is soft and warm).
            float od = fibreShadow(s, oL, dL, max(f0, 0.0), min(f1, tMax), fields, rayNumber(o, d, i + 131u));
            vis *= exp(-od * (1 - 0.6 * sqrt(clamp(s.color.rgb, 0.0, 1.0))));
            if (max(vis.r, max(vis.g, vis.b)) < 1e-3) return float3(0);
            continue;
        }
        if (!slab(oL, dL, s.half_.xyz, t0, t1)) continue;
        if (t0 > tMax || t1 < EPS) continue;
        if (int(s.pos.w) == 2) {
            // A card stops light as much as its picture covers.
            float a = cutAlpha(s, oL + dL * max(t0, EPS), fields);
            vis *= 1.0 - a;
            if (max(vis.r, max(vis.g, vis.b)) < 1e-3) return float3(0);
            continue;
        }
        // Words, and boxes rounded over enough to miss a ray their corners
        // would stop (a ball is a box rounded all the way), are marched; a
        // thin card's small round-over is not worth it, except for a ray
        // leaving that round-over itself: it starts inside the box's
        // corners, and taken as stopped there every small rounded edge sat
        // in its own shadow, a dark line round a lit cube.
        if (int(s.pos.w) == 1 || (s.half_.w > 0 && t0 < EPS)
            || (s.half_.w > 0.02 && s.half_.w > 0.25 * min(s.half_.x, min(s.half_.y, s.half_.z)))) {
            float t = marchSolid(s, oL, dL, t0, min(t1, tMax), fields, 40);
            if (t < 0) continue;
        }
        float tr = s.mat.z;
        if (tr <= 0) return float3(0);
        int wn = natures ? int(s.extra.y + 0.5) - 1 : -1;
        if (glassStops && isWater(natures, wn)) {
            // Water: through, less what its faces mirror and its colour
            // takes over the depth, gathered or spread by its waves where
            // the line leaves by its top (`waterCaustic`).
            constant float4 *we = natures + wn * NATURE_STRIDE;
            float ior = we[2].x, absorbDist = we[2].z;
            float a = max(t0, 0.0), b = min(t1, tMax);
            if (t0 > EPS) {
                float3 nIn = normalize(dirToWorld(s, solidNormalLocal(s, oL + dL * t0, fields)));
                vis *= tr * (1 - windowMirrors(abs(dot(nIn, d)), ior));
            }
            if (t1 < tMax) {
                float3 nEx = normalize(dirToWorld(s, solidNormalLocal(s, oL + dL * t1, fields)));
                vis *= tr * (1 - windowMirrors(abs(dot(nEx, d)), ior));
                if (nEx.y > 0.5) vis *= waterCaustic(o + d * t1, -d, t1 - a, we);
            }
            vis *= absorbDist > 0 ? pow(max(s.color.rgb, float3(1e-4)), float3((b - a) / absorbDist)) : s.color.rgb;
            if (max(vis.r, max(vis.g, vis.b)) < 1e-3) return float3(0);
            continue;
        }
        if (glassStops && glassStops != GLASS_BENDS) {
            int wi = natures ? int(s.extra.y + 0.5) - 1 : -1;
            float win = wi >= 0 ? natures[wi * NATURE_STRIDE + 25].z : 0.0;
            if (win > 0) {
                float ior = natures[wi * NATURE_STRIDE + 2].x;
                float3 nIn = solidNormalLocal(s, oL + dL * max(t0, 0.0), fields), nEx = solidNormalLocal(s, oL + dL * t1, fields);
                if (t0 > EPS) vis *= tr * (1 - windowMirrors(abs(dot(nIn, dL)), ior));
                if (t1 < tMax) vis *= tr * (1 - windowMirrors(abs(dot(nEx, dL)), ior));
                vis *= pow(max(s.color.rgb, float3(1e-4)), float3(windowDepth(min(t1, tMax) - max(t0, 0.0), win)));
                if (max(vis.r, max(vis.g, vis.b)) < 1e-3) return float3(0);
                continue;
            }
            // A pane: a plain box of clear glass the line goes all the way
            // through, in and out by opposite faces.
            if (int(s.pos.w) != 0 || s.color.w >= PANE_ROUGH || t0 <= EPS || t1 >= tMax
                || (s.half_.w > 0.02 && s.half_.w > 0.25 * min(s.half_.x, min(s.half_.y, s.half_.z))))
                return float3(0);
            float3 sd = select(dL, float3(1e-9), abs(dL) < 1e-9);
            float3 ta = (-s.half_.xyz - oL) / sd, tb = (s.half_.xyz - oL) / sd;
            float3 tn = min(ta, tb), tf = max(ta, tb);
            int inAxis = tn.x >= tn.y && tn.x >= tn.z ? 0 : (tn.y >= tn.z ? 1 : 2);
            int outAxis = tf.x <= tf.y && tf.x <= tf.z ? 0 : (tf.y <= tf.z ? 1 : 2);
            if (inAxis != outAxis) return float3(0);
            int ni = natures ? int(s.extra.y + 0.5) - 1 : -1;
            float ior = ni >= 0 ? natures[ni * NATURE_STRIDE + 2].x : IOR;
            float absorbDist = ni >= 0 ? natures[ni * NATURE_STRIDE + 2].z : 0.0;
            float cosi = abs(dL[inAxis]) / max(length(dL), 1e-6);
            vis *= tr * tr * fresnelGlassIn(cosi, ior);
            vis *= absorbDist > 0 ? pow(max(s.color.rgb, float3(1e-4)), float3((t1 - t0) / absorbDist)) : s.color.rgb;
            if (max(vis.r, max(vis.g, vis.b)) < 1e-3) return float3(0);
            continue;
        }
        vis *= s.color.rgb * tr;
        if (max(vis.r, max(vis.g, vis.b)) < 1e-3) return float3(0);
    }
    return vis;
}

// MARK: Lights

struct LightSample { float3 wi; float dist; float3 li; };

inline float coneFactor(constant Light &l, float3 p) {
    if (int(l.pos.w) != 0) return 1.0;
    float c = dot(normalize(p - l.pos.xyz), l.dir.xyz);
    return smoothstep(l.color.w, l.extra.x, c);
}

inline float3 orthoA(float3 n) {
    return abs(n.y) < 0.99 ? normalize(cross(n, float3(0,1,0))) : normalize(cross(n, float3(1,0,0)));
}

inline LightSample sampleLight(constant Light &l, float3 p, float2 r, float far) {
    LightSample s;
    int kind = int(l.pos.w);
    if (kind == 2) {
        float3 w = -l.dir.xyz;
        float3 a = orthoA(w), b = cross(w, a);
        float ang = l.dir.w * sqrt(r.x), phi = 2 * PI * r.y;
        s.wi = normalize(w + (a * cos(phi) + b * sin(phi)) * tan(ang));
        s.dist = far; s.li = l.color.rgb;
        return s;
    }
    float3 c = l.pos.xyz;
    float3 lp;
    if (kind == 3) {
        float hu = l.u.w > 0 ? l.u.w : l.extra.y, hv = l.v.w > 0 ? l.v.w : l.extra.y;
        lp = c + l.u.xyz * ((r.x - 0.5) * 2 * hu) + l.v.xyz * ((r.y - 0.5) * 2 * hv);
        // A glowing pane: from its face on this side, just off the glass,
        // so the pane itself never shades its own light.
        if (l.extra.z > 0) lp += l.dir.xyz * ((dot(p - c, l.dir.xyz) >= 0 ? 1.0 : -1.0) * (l.extra.w + 2e-3));
    } else {
        float3 n = normalize(p - c);
        float3 a = orthoA(n), b = cross(n, a);
        float rad = l.dir.w * sqrt(r.x), phi = 2 * PI * r.y;
        lp = c + (a * cos(phi) + b * sin(phi)) * rad;
    }
    float3 to = lp - p;
    float d2 = max(dot(to, to), 1e-6);
    s.dist = sqrt(d2); s.wi = to / s.dist;
    float rr = max(l.dir.w, 0.01);
    float fall = 1.0 / max(d2, rr * rr);
    if (kind == 3) fall *= l.extra.z > 0 ? abs(dot(l.dir.xyz, s.wi)) : max(dot(l.dir.xyz, -s.wi), 0.0);
    s.li = l.color.rgb * fall * coneFactor(l, p);
    return s;
}

// MARK: Surfaces

inline float D_GGX(float nh, float a) { float a2 = a * a; float d = nh * nh * (a2 - 1) + 1; return a2 / (PI * d * d + 1e-7); }
inline float G_Smith(float nv, float nl, float a) {
    float k = a * 0.5 + 1e-4;
    return (nv / (nv * (1 - k) + k)) * (nl / (nl * (1 - k) + k));
}
inline float3 F_Schlick(float3 f0, float vh) { return f0 + (1 - f0) * pow(1 - vh, 5.0); }
/// The same for a surface whose skin mirrors less square on than any clear
/// solid does (two percent: below it, black rubber and cloth, whose broken
/// skin swallows it, `NaturalMaterial.mattedIndex`): it mirrors as much less
/// at the edge. From two percent up it is `F_Schlick`.
inline float3 F_Skin(float3 f0, float vh) {
    return f0 + (max(saturate(50.0 * f0), f0) - f0) * pow(1 - vh, 5.0);
}
constant float COAT_ROUGH = 0.075;
/// How much a display's glass mirrors, as a clear coat over black: about
/// what anti-glare-treated glass does, a gleam rather than a mirror.
/// A display is put to the trace as black metal under that coat: black
/// metal scatters nothing and mirrors only at a graze, so all it shows of a
/// light is the coat's one sharp gleam and the edge-on sheen glass has
/// (`DISPLAY_COAT`).
constant float DISPLAY_COAT = 0.5;

/// `glow`: the light it gives off itself, added whatever lights it;
/// `display`: that glow is a picture (a screen) and is seen at its own
/// colours (`ownColours`).
struct Surface {
    float3 base; float rough; float metal; float coat; float trans; float3 glow; bool display;
    // A solid glowing from within (`LitGlow`): the light standing in for
    // it (-1: none).
    int glowLight;
    // The layers of a real material (`natureAt`); `plainLayers` for a
    // surface that has none, which draws exactly as before them.
    bool conductor; float3 cn; float3 ck;   // a metal's measured n and k
    float aniso; float3 tangent;            // grooves along `tangent`
    float ior; float coatRough;             // a dielectric's index, the varnish's polish
    float absorbDist;                       // glass: how far until it has taken its colour once
    float window;                           // window glass: the thickness its tint is said for, 0 for glass that bends
    float3 tilt;                            // how far the layer under the clear coat leans off the surface (flake, tows)
    float3 sheen; float sheenRough;         // cloth's edge glow
    float3 sss; float subsurface;           // light under the surface, its colour
    float through;                          // a thin sheet's light let through from its back (a leaf)
};

inline void plainLayers(thread Surface &m) {
    m.conductor = false; m.cn = float3(0); m.ck = float3(0);
    m.aniso = 0; m.tangent = float3(1, 0, 0);
    m.ior = IOR; m.coatRough = COAT_ROUGH; m.absorbDist = 0; m.window = 0;
    m.tilt = float3(0);
    m.sheen = float3(0); m.sheenRough = 0.3;
    m.sss = float3(1); m.subsurface = 0;
    m.through = 0;
    m.glowLight = -1;
}

/// What a display's glow is put in as where the eye meets it straight, so
/// that once the frame is finished (exposure, then the film curve `aces`) it
/// reads at the picture's own colours, as a screen filmed does. The curve
/// undone: x for which aces(x) = y.
inline float3 ownColours(float3 y, float exposure) {
    const float a = 2.51, b = 0.03, c = 2.43, d = 0.59, e = 0.14;
    float3 t = clamp(y, 0.0, 0.995);
    float3 A = a - t * c, B = b - t * d, C = -t * e;
    float3 x = (-B + sqrt(max(B * B - 4 * A * C, 0.0))) / (2 * A);
    return x / max(exposure, 1e-4);
}

// MARK: The layers of a real material

/// A metal's reflectance at `c` (cosine from its normal) from its measured n
/// and k: the exact Fresnel equations for a conductor out of air
/// (`LitConductor.reflectance` works the same sums).
inline float3 fresnelConductor(float c, float3 n, float3 k) {
    c = clamp(c, 0.0, 1.0);
    float c2 = c * c, s2 = 1 - c2;
    float3 n2 = n * n, k2 = k * k;
    float3 t0 = n2 - k2 - s2;
    float3 a2b2 = sqrt(t0 * t0 + 4 * n2 * k2);
    float3 t1 = a2b2 + c2;
    float3 a = sqrt(max(0.5 * (a2b2 + t0), 0.0));
    float3 t2 = 2 * a * c;
    float3 rs = (t1 - t2) / max(t1 + t2, 1e-7);
    float3 t3 = c2 * a2b2 + s2 * s2;
    float3 t4 = t2 * s2;
    float3 rp = rs * (t3 - t4) / max(t3 + t4, 1e-7);
    return clamp(0.5 * (rp + rs), 0.0, 1.0);
}
inline float dielectricF0(float ior) { float r = (ior - 1) / (ior + 1); return r * r; }

/// The way the layer under the clear coat faces: the surface's own way, but
/// for a flake of metal or a tow of fibre lying at its own angle in it.
inline float3 underCoat(float3 n, Surface m) { return all(m.tilt == 0) ? n : normalize(n + m.tilt); }

/// The grooves' frame: along them (`t`), across them (`b`), and how rough
/// the surface is each way. Grooves tilt the surface across their run, so
/// it is rougher across than along, and a highlight is drawn out across
/// them as brushed aluminium's is.
inline void grooves(float3 n, Surface m, thread float3 &t, thread float3 &b, thread float &at, thread float &ab) {
    t = m.tangent - n * dot(m.tangent, n);
    float tl = length(t);
    t = tl > 1e-4 ? t / tl : orthoA(n);
    b = cross(n, t);
    float a = m.rough * m.rough;
    at = max(a * (1 - 0.9 * m.aniso), 0.002);
    ab = max(a * (1 + m.aniso), 0.002);
}
inline float D_aniso(float3 h, float3 n, float3 t, float3 b, float at, float ab) {
    float ht = dot(h, t) / at, hb = dot(h, b) / ab, hn = dot(h, n);
    float d = ht * ht + hb * hb + hn * hn;
    return 1.0 / (PI * at * ab * d * d + 1e-7);
}
inline float G1_aniso(float3 w, float3 n, float3 t, float3 b, float at, float ab) {
    float wn = max(dot(w, n), 0.0), wt = dot(w, t) * at, wb = dot(w, b) * ab;
    return 2 * wn / (wn + sqrt(wt * wt + wb * wb + wn * wn) + 1e-7);
}

/// What a surface sends toward `v` of light arriving from `l`, times the
/// cosine at which it arrives: the base (`brdf`) for a plain surface, and
/// for a real material its layers too. Light under the surface (`subsurface`)
/// wraps a little past the line where the surface turns from the light, and
/// comes back out deepened toward `sss` there, as it does from plastic, wax,
/// clay and paper; a metal's reflectance comes from its measured n and k; a
/// brushed metal's highlight is drawn out across its grooves; cloth's fibres
/// add a sheen at the edges (Estevez and Kulla's "Charlie" sheen).
inline float3 shade(float3 n, float3 v, float3 l, Surface m) {
    float nl = dot(n, l), nv = dot(n, v);
    // A thin sheet lit from its back (a leaf with the sun behind it): what
    // gets through comes out scattered every way, in its own colour, the
    // colour deepened by its second pass through the pigment.
    if (m.through > 0 && nl < 0) {
        if (nv <= 0) return float3(0);
        return m.through * (1 - m.metal) * m.base * sqrt(max(m.base, float3(0))) * 2.2 * (-nl) / PI;
    }
    float w = m.subsurface * 0.5;
    if (nv <= 0 || nl <= -w || (w <= 0 && nl <= 0)) return float3(0);
    float nlc = max(nl, 0.0);
    float3 h = normalize(v + l);
    float nh = max(dot(n, h), 0.0), vh = max(dot(v, h), 0.0);
    float a = m.rough * m.rough;
    float3 nb = underCoat(n, m);
    float nhb = max(dot(nb, h), 0.0);
    float3 F = m.conductor ? fresnelConductor(vh, m.cn, m.ck)
                           : mix(F_Skin(float3(dielectricF0(m.ior)), vh), F_Schlick(m.base, vh), m.metal);
    float3 spec = float3(0);
    if (nl > 0) {
        if (m.aniso > 0) {
            float3 t, b; float at, ab;
            grooves(nb, m, t, b, at, ab);
            spec = D_aniso(h, nb, t, b, at, ab) * G1_aniso(v, n, t, b, at, ab) * G1_aniso(l, n, t, b, at, ab) * F
                / (4 * nl * nv + 1e-6);
        } else {
            spec = D_GGX(nhb, a) * G_Smith(nv, nl, a) * F / (4 * nl * nv + 1e-6);
        }
    }
    float3 diff = (1 - F) * (1 - m.metal) * m.base / PI;
    float3 f;
    if (w > 0) {
        float wrapped = max(nl + w, 0.0) / ((1 + w) * (1 + w));
        float3 tint = mix(m.sss, float3(1), smoothstep(0.0, 0.6, nlc));
        f = spec * nlc + diff * mix(float3(nlc), wrapped * tint, m.subsurface);
    } else {
        f = (spec + diff) * nlc;
    }
    float sheenMax = max(m.sheen.r, max(m.sheen.g, m.sheen.b));
    // Fibres standing up off cloth trap light the body would have sent
    // back: it is deeper under them (Estevez and Kulla's energy share).
    if (sheenMax > 0) f *= 1 - 0.4 * sheenMax;
    if (nl > 0 && sheenMax > 0) {
        float inv = 1.0 / m.sheenRough;
        float sin2 = max(1 - nh * nh, 0.0);
        float D = (2 + inv) * pow(sin2, inv * 0.5) / (2 * PI);
        float V = 1.0 / (4 * (nl + nv - nl * nv) + 1e-4);
        f += m.sheen * D * V * nlc;
    }
    if (m.coat > 0) {
        float ac = m.coatRough * m.coatRough;
        float Fc = 0.04 + 0.96 * pow(1 - vh, 5.0);
        float coat = nl > 0 ? D_GGX(nh, ac) * G_Smith(nv, nl, ac) * Fc / (4 * nl * nv + 1e-6) * nlc : 0.0;
        f = f * (1 - m.coat * Fc) + m.coat * coat;
    }
    return f;
}


// MARK: A strand under the light

inline float gaussian(float b, float x) { return exp(-x * x / (2 * b * b)) / (2.5066283 * b); }

/// What a strand going along `T` sends toward `v` of light arriving from
/// `l`, times the cosine it arrives at: Marschner's three lobes (light off
/// its skin, a white highlight tilted toward the root; light through it,
/// which a strand lit from behind sends on toward the eye and is why fur
/// glows at a back-lit edge; and light through it and back from its far
/// side, a second highlight in its own colour), with a share scattered
/// inside it every way (Kajiya and Kay's diffuse), as fur's core does.
inline float3 fibreShade(float3 T, float3 v, float3 l, float3 colour) {
    float si = clamp(dot(l, T), -1.0, 1.0), so = clamp(dot(v, T), -1.0, 1.0);
    float ti = asin(si), to = asin(so);
    float th = 0.5 * (ti + to), td = 0.5 * (to - ti);
    float cd = max(cos(td), 0.4);
    float ci = sqrt(max(1 - si * si, 0.0));
    float3 lp = l - T * si, vp = v - T * so;
    float cphi = dot(lp, vp) * rsqrt(max(dot(lp, lp) * dot(vp, vp), 1e-10));
    cphi = clamp(cphi, -1.0, 1.0);
    float phi = acos(cphi);
    const float tilt = -0.07;            // a strand's scales, about 4 degrees
    const float bR = 0.2;                // how far each lobe spreads along the strand
    float MR = gaussian(bR, th - tilt), MTT = gaussian(bR * 0.9, th + tilt * 0.5);
    float MTRT = gaussian(bR * 2, th + tilt * 1.5);
    float halfCos = sqrt(0.5 + 0.5 * cphi);
    const float gTT = 0.55;              // fur passes light on through a wide cone
    float NTT = gaussian(gTT, PI - phi);
    float NR = 0.25 * halfCos, NTRT = 0.25 * halfCos;
    const float F = 0.05;
    // Light through a strand takes its colour once each way through.
    float3 through = sqrt(max(colour, float3(0)));
    float3 ATT = (1 - F) * (1 - F) * through * through;
    float3 ATRT = (1 - F) * (1 - F) * F * colour * through * 2.0;
    float3 spec = (MR * NR * F + MTT * NTT * ATT + MTRT * NTRT * ATRT) / (cd * cd);
    // Spread over every way out it sums to about the strand's colour: no
    // more light leaves a strand than reaches it.
    float3 diff = colour * (0.3 + 0.7 * ci) * 0.11;
    return spec * ci + diff;
}

/// One strand's colour: a little darker or paler, warmer or cooler than
/// the next (`variation`), and paler toward its tip, as real fur is.
inline float3 fibreColour(float3 c, float id, float h, float variation) {
    float e = mix(1.0, mix(1.25, 0.8, id), variation);
    float3 col = pow(max(c, float3(1e-4)), float3(e * (1 - 0.25 * variation * h)));
    return col * (1 + (fract(id * 7.31) - 0.5) * 0.4 * variation);
}

inline float3 toWorldFrame(float3 n, float3 v) { float3 a = orthoA(n), b = cross(n, a); return a * v.x + b * v.y + n * v.z; }
inline float3 sampleGGXHalf(float3 n, float a, float2 r) {
    float phi = 2 * PI * r.x;
    float ct = sqrt((1 - r.y) / (1 + (a * a - 1) * r.y));
    float st = sqrt(max(0.0, 1 - ct * ct));
    return toWorldFrame(n, float3(st * cos(phi), st * sin(phi), ct));
}
inline float pdfGGX(float3 n, float3 v, float3 l, float a) {
    float3 h = normalize(v + l);
    float nh = max(dot(n, h), 0.0), vh = max(dot(v, h), 1e-4);
    return D_GGX(nh, a) * nh / (4 * vh);
}
/// A half vector from the grooved distribution, by stretching the round
/// one's slopes: as often as D(h) times its cosine.
inline float3 sampleGGXHalfAniso(float3 n, float3 t, float3 b, float at, float ab, float2 r) {
    float phi = 2 * PI * r.x;
    float s = sqrt(r.y / max(1 - r.y, 1e-6));
    float3 hl = normalize(float3(-at * s * cos(phi), -ab * s * sin(phi), 1));
    return t * hl.x + b * hl.y + n * hl.z;
}
/// How likely the glossy lobe is to send the next ray along `l`.
inline float pdfSpec(float3 n, float3 v, float3 l, Surface m) {
    n = underCoat(n, m);
    if (m.aniso <= 0) return pdfGGX(n, v, l, m.rough * m.rough);
    float3 t, b; float at, ab;
    grooves(n, m, t, b, at, ab);
    float3 h = normalize(v + l);
    float nh = max(dot(n, h), 0.0), vh = max(dot(v, h), 1e-4);
    return D_aniso(h, n, t, b, at, ab) * nh / (4 * vh);
}

// MARK: Glass

/// How much a smooth surface between air and glass reflects, `eta` the
/// ratio of the index the light is in to the one it would enter.
inline float fresnelGlass(float cosi, float eta) {
    float sin2t = eta * eta * (1 - cosi * cosi);
    if (sin2t >= 1) return 1;
    float cost = sqrt(1 - sin2t);
    float rs = (eta * cosi - cost) / (eta * cosi + cost);
    float rp = (cosi - eta * cost) / (cosi + eta * cost);
    return 0.5 * (rs * rs + rp * rp);
}

inline float fresnelGlassIn(float cosi, float ior) {
    float F = fresnelGlass(clamp(cosi, 0.0, 1.0), 1.0 / max(ior, 1.0));
    return (1 - F) * (1 - F);
}

struct GlassStep { float3 o; float3 d; bool refracted; bool entering; float w; };

/// How often the eye's first meeting with glass takes the reflection, `F`
/// the share it reflects. Left at `F`, a pane's 4 to 8 percent gave the
/// reflection two to four of a pixel's 48 samples, and whatever bright thing
/// the pane mirrors (a big light's gleam on a glossy floor) landed on a
/// different few in each pixel: a white speckle over the glass (the
/// Lamplighter reel's panes, 2026-12-10). Taken more often and weighed by
/// how much more, the pane's mirror image is as bright and four times as
/// smooth, and the view through it gives up a quarter of its samples.
inline float mirrorShare(float F) { return F >= 1 ? 1.0 : F + 0.4 * (0.5 - F); }

/// A ray meeting glass at `p`, whose outward normal is `nOut`: reflected or
/// bent through, as often as the surface's reflectance says (all of it
/// reflected where it cannot leave). Frosted glass (`rough`) bends through a
/// tilted bit of its surface. `pick`, when not negative, is the number the
/// choice is made by, so the eye's samples can share it out evenly.
inline GlassStep glassStep(float3 p, float3 d, float3 nOut, float rough, thread Rng &rng, float pick,
                           float ior = IOR, bool favourMirror = false, bool straight = false) {
    GlassStep g;
    g.w = 1;
    g.entering = dot(nOut, d) < 0;
    float3 side = g.entering ? nOut : -nOut;
    float3 nn = side;
    if (rough > 0.06) {
        float3 h = sampleGGXHalf(side, rough * rough, rnd2(rng));
        if (dot(h, -d) > 0.05) nn = h;
    }
    float eta = g.entering ? 1.0 / ior : ior;
    float cosi = clamp(-dot(d, nn), 0.0, 1.0);
    float3 rd = straight ? d : refract(d, nn, eta);
    float F = straight ? windowMirrors(cosi, ior) : (dot(rd, rd) < 1e-8 ? 1.0 : fresnelGlass(cosi, eta));
    float q = favourMirror ? mirrorShare(F) : F;
    if ((pick >= 0 ? pick : rnd(rng)) < q) {
        g.d = reflect(d, nn);
        if (dot(g.d, side) <= 0) g.d = reflect(d, side);
        g.refracted = false;
        g.o = p + side * 2e-3;
        g.w = F / max(q, 1e-6);
    } else {
        g.d = normalize(rd);
        if (dot(g.d, side) >= 0) g.d = d;
        g.refracted = true;
        g.o = p - side * 2e-3;
        g.w = (1 - F) / max(1 - q, 1e-6);
    }
    return g;
}

/// How far inside the carried-on set `p` is (never more than `sweep`) and
/// the way in: `LitBackdrop.inside`, written once more for the chip.
inline float setInside(float3 p, float flat, float bend, bool floored, float level, float flip, float sweep,
                       thread float3 &n, thread bool &nearFloor) {
    float qx = max(abs(p.x) - flat, 0.0), qz = max(bend - p.z, 0.0);
    float q = length(float2(qx, qz));
    float toWall = bend - q;
    float3 wn = q > 0 ? float3(p.x < 0 ? qx : -qx, 0, qz) / q : float3(0, 0, 1);
    float toFloor = floored ? (p.y - level) * flip : INFINITY;
    float a = max(sweep - toWall, 0.0), b = floored ? max(sweep - toFloor, 0.0) : 0.0;
    float l = length(float2(a, b));
    float3 up = float3(0, flip, 0);
    if (l <= 1e-7) { nearFloor = toFloor <= toWall; n = nearFloor ? up : wn; return sweep; }
    nearFloor = b > a;
    n = normalize(wn * (a / l) + up * (b / l));
    return sweep - l;
}

/// Where a ray that met nothing meets the set carried on past its built
/// edges: how far, which way it faces and whether it is the floor, or -1
/// (`LitBackdrop.meet`). The room is convex, so closing in on it from
/// outside never steps past it.
inline float setAhead(float3 o, float3 d, constant Uniforms &u, thread float3 &n, thread bool &isFloor) {
    if (u.set2.x < 0.5 || o.z < 0) return -1;
    float bend = u.set0.y, sweep = 0, level = 0, flip = 1;
    bool floored = false;
    if (u.set1.z > -1e8) {
        if (o.y >= u.set1.z) { floored = true; level = u.set1.z; sweep = u.set0.z; }
        else if (o.y < u.set1.w) { floored = true; level = u.set1.w; flip = -1; }
    }
    float flat = max(u.set0.x, abs(o.x) + 1);
    float t = INFINITY;
    if (d.z < 0) t = min(t, -o.z / d.z);
    if (d.x != 0) t = min(t, ((d.x > 0 ? flat + bend : -flat - bend) - o.x) / d.x);
    if (floored && d.y * flip < 0) t = min(t, (level - o.y) / d.y);
    if (!(t > 0) || t > 1e6) return -1;
    bool nearFloor = false;
    float depth = setInside(o + d * t, flat, bend, floored, level, flip, sweep, n, nearFloor);
    for (int k = 0; k < 12 && depth < -2e-5; k++) {
        float slope = dot(n, d);
        if (slope >= -1e-6) break;
        t -= depth / slope;
        depth = setInside(o + d * t, flat, bend, floored, level, flip, sweep, n, nearFloor);
    }
    isFloor = floored && (flip < 0 ? nearFloor : o.y + d.y * t <= level + max(u.set0.w, 1e-3));
    return t > EPS ? t : -1;
}

/// The set's picture past its edge: the edge itself carried straight on,
/// melting along its own length the further out it goes, so a photo's edge
/// runs on as a soft wash rather than as hard streaks. `over` is how far
/// past the edge the point is, in shares of the picture.
inline float3 carriedPicture(texture2d<float> pic, float2 uv, float2 half_, float jit) {
    constexpr sampler ts(filter::linear, address::clamp_to_edge);
    float2 at = clamp(uv, 0.0, 1.0);
    float2 over = abs(uv - at) * 2 * half_;          // metres past each edge
    // Along the top edge the wash runs sideways, along a side up and down.
    float2 wash = 0.45 * float2(over.y, over.x) / (2 * half_);
    if (max(wash.x, wash.y) < 1e-4) return pic.sample(ts, at, level(0)).rgb;
    wash = min(wash, float2(0.5));
    float3 sum = float3(0);
    float total = 0;
    const int taps = 16;
    for (int i = 0; i < taps; i++) {
        float x = ((float(i) + jit) / float(taps)) * 2 - 1;
        float w = exp(-3 * x * x);
        // Past the picture's other edge it is read back in, so the wash
        // never piles up on one corner.
        float2 q = at + wash * x * 1.8;
        q = 1 - abs(1 - abs(q));
        sum += pic.sample(ts, q, level(0)).rgb * w;
        total += w;
    }
    return sum / total;
}

/// `carriedOn` is a point past the built wall (`setAhead`), `jit` its
/// sample's own share of a step for the picture's wash.
inline Surface surfaceAt(constant Solid &s, float3 pL, float3 nL, array<texture2d<float>, 4> pics,
                         Fields fields, bool carriedOn = false, float jit = 0.5) {
    Surface m;
    m.base = s.color.rgb; m.rough = s.color.w; m.metal = s.mat.x; m.coat = s.mat.y; m.trans = s.mat.z;
    m.glow = float3(0);
    m.display = false;
    plainLayers(m);
    if (int(s.pos.w) == 2) {
        constexpr sampler ts(filter::linear, address::clamp_to_edge);
        float2 uv = clamp(float2(pL.x / (2 * s.half_.x) + 0.5, 0.5 - pL.y / (2 * s.half_.y)), 0.0, 1.0);
        float4 c = fields[4].sample(ts, s.uv.xy + uv * s.uv.zw, level(0));
        float3 srgb = c.a > 1e-3 ? clamp(c.rgb / c.a, 0.0, 1.0) : float3(0);
        float3 lin = select(pow((srgb + 0.055) / 1.055, float3(2.4)), srgb / 12.92, srgb <= 0.04045);
        m.base = lin * s.color.rgb;
        if (s.shine.z > 0) {
            // Where the card is a screen it shines with its own colours, as
            // it was drawn, and a light only gleams on its glass.
            float g = clamp(fields[4].sample(ts, s.shine.xy + uv * s.shine.zw, level(0)).r, 0.0, 1.0);
            m.glow = lin * g;
            m.display = g > 0;
            m.base *= 1 - g;
            // Its glass: one smooth coat over black (`DISPLAY_COAT`).
            m.metal = mix(m.metal, 1.0, g);
            m.coat = mix(m.coat, DISPLAY_COAT, g);
        }
        return m;
    }
    if (m.trans <= 0 && s.extra.y < 0.5 && s.extra.z < 0.5) {
        // No real surface is one even polish: it drifts across a metre or so
        // and mottles finely, fixed to the solid so it moves with it. Its
        // colour is the one asked for, all over but for a grain of a
        // hundredth: shaded in broad blotches as well (15 per cent either
        // way, until 2026-12-21), a plain painted wall looked dirty.
        float3 q = pL * 1.4 + s.pos.xyz * 0.37;
        float fine = vnoise(pL * 22.0 + 3.0) * 0.6 + vnoise(pL * 71.0 + 5.0) * 0.4;
        m.base *= mix(1.0 + (fine - 0.5) * 0.02, 1.0, m.metal * 0.6);
        m.rough = clamp(m.rough + (vnoise(q * 2.2 + 13.0) - 0.5) * 0.18 * (0.4 + m.rough), 0.02, 1.0);
    }
    int pi = int(s.mat.w);
    if (carriedOn && pi >= 0) {
        float2 h = max(s.half_.xy, float2(1e-4));
        m.base = carriedPicture(pics[clamp(pi, 0, 3)], float2(pL.x / (2 * h.x) + 0.5, 0.5 - pL.y / (2 * h.y)), h, jit);
    } else if (pi >= 0 && nL.z > 0.7 && int(s.pos.w) == 0) {
        float bev = s.half_.w;
        float2 inner = max(s.half_.xy - bev, float2(1e-4));
        float2 uv = float2(pL.x / (2 * inner.x) + 0.5, 0.5 - pL.y / (2 * inner.y));
        if (all(uv >= 0.0) && all(uv <= 1.0)) {
            constexpr sampler ts(filter::linear, address::clamp_to_edge);
            m.base = pics[clamp(pi, 0, 3)].sample(ts, uv, level(0)).rgb;
        }
    }
    return m;
}

// MARK: Car paint's flake and carbon's twill
//
// Written once (`MaterialPatternShader` is the same kind of source) and used
// by the modelling view's Textured mode too (`CarMaterialShader`).
\#(CarMaterialShader.source)

// MARK: A real material's detail

/// What a material's fine detail does at one point: shades its colour
/// (`shade`, 1 leaves it), changes its polish (`rough`, added) and how high
/// the surface stands there (`h`, 0 to 1), from which it is tilted.
struct Detail { float shade; float rough; float h; };

/// The detail at `q`, a point in the solid's own frame in metres, `nq` its
/// facing there, `scale` the size of one ring, streak, thread or speck.
/// Worked out where the light lands from noise and a few lines of geometry:
/// no stored picture, so it is the same at any size and never repeats.
inline Detail detailAt(int kind, float3 q, float3 nq, float scale) {
    Detail d; d.shade = 1; d.rough = 0; d.h = 0.5;
    float inv = 1.0 / scale;
    if (kind == 1) {
        // Wood: growth rings round a log's heart below and behind the
        // solid, its axis along the solid's x and a little off true, so a
        // flat face cuts the rings into long arches and a round one into
        // rings, as a board and a turned bowl show them. Rings wander, the
        // late wood of each is dark and dense, fibres streak along the grain.
        float3 c = float3(q.x, q.y + 0.23 + 0.035 * q.x, q.z + 0.16 - 0.05 * q.x);
        float r = length(c.yz);
        r += (vnoise(q * (inv / 28.0)) - 0.5) * scale * 4.5;
        // A tree grows faster some years than others: rings of uneven width.
        r += (vnoise(float3(r * inv * 0.23, 1.3, 2.9)) - 0.5) * scale * 2.4;
        r += (vnoise(float3(q.x * inv / 60.0, q.y * inv / 6.0, q.z * inv / 6.0) + 17.0) - 0.5) * scale * 0.8;
        float ring = fract(r * inv);
        float late = smoothstep(0.5, 0.88, ring) * (1 - smoothstep(0.93, 1.0, ring));
        // A dry summer lays down a dark ring, a wet one a faint one: each
        // ring its own depth.
        late *= 0.2 + 1.15 * hash3(float3(floor(r * inv), 3.7, 8.1));
        float fibre = vnoise(float3(q.x * inv / 9.0, q.y * inv * 7.0, q.z * inv * 7.0) + 5.0);
        float pore = vnoise(float3(q.x * inv / 2.5, q.y * inv * 18.0, q.z * inv * 18.0) + 9.0);
        // Streaks of colour along the grain, a board's sap and heart, some
        // centimetres long: no two boards (or two sides of one) the same.
        float streak = vnoise(float3(q.x * 9.0, q.y * 85.0, q.z * 85.0) + 61.0) * 0.65
                     + vnoise(float3(q.x * 3.0, q.y * 22.0, q.z * 22.0) + 67.0) * 0.35;
        d.shade = mix(1.14, 0.58, late) * (0.9 + 0.2 * fibre) * (1 - 0.12 * smoothstep(0.65, 0.9, pore))
                * (0.8 + 0.4 * streak);
        d.rough = -0.12 * late + 0.08 * (fibre - 0.5);
        d.h = 0.55 * late + 0.3 * fibre - 0.25 * smoothstep(0.6, 0.9, pore);
    } else if (kind == 2) {
        // Brushed: fine grooves along the solid's x, each its own depth,
        // long and thin.
        float s1 = vnoise(float3(q.x * inv / 70.0, q.y * inv, q.z * inv));
        float s2 = vnoise(float3(q.x * inv / 220.0, q.y * inv * 2.7, q.z * inv * 2.7) + 3.0);
        float s3 = vnoise(float3(q.x * inv / 30.0, q.y * inv * 0.12, q.z * inv * 0.12) + 7.0);
        float g = s1 * 0.55 + s2 * 0.45;
        d.shade = 0.93 + 0.12 * g + 0.04 * (s3 - 0.5);
        d.rough = (g - 0.5) * 0.22 + (s3 - 0.5) * 0.1;
        d.h = g;
    } else if (kind == 3) {
        // A plain weave: threads one way and the other, each passing over
        // one and under the next, laid on the face the solid most turns to.
        float3 an = abs(nq);
        float2 uv = an.x > an.y && an.x > an.z ? q.yz : (an.y > an.z ? q.xz : q.xy);
        float2 cuv = uv * inv;
        float2 cell = floor(cuv), f = fract(cuv);
        float across = sqrt(max(0.0, 1 - (2 * f.x - 1) * (2 * f.x - 1)));
        float along = sqrt(max(0.0, 1 - (2 * f.y - 1) * (2 * f.y - 1)));
        bool warpOver = (int(cell.x) + int(cell.y)) % 2 == 0;
        float over = warpOver ? across * (0.55 + 0.45 * sin(PI * f.y)) : along * (0.55 + 0.45 * sin(PI * f.x));
        float h = max(over, 0.4 * max(across, along));
        float fuzz = vnoise(float3(cuv * 7.0, q.z * inv * 7.0) + 2.0);
        float slub = vnoise(float3(cuv.x * 0.21, cuv.y * 0.21, 1.0) + 31.0);
        d.shade = mix(0.5, 1.0, h) * (0.92 + 0.12 * fuzz) * (0.94 + 0.12 * slub);
        d.rough = 0.05 * (fuzz - 0.5);
        d.h = h * 0.85 + fuzz * 0.15;
    } else if (kind == 4) {
        // Grain: fibres, pile or a blasted finish, no direction.
        float g = vnoise(q * inv) * 0.6 + vnoise(q * (inv * 2.7) + 11.0) * 0.4;
        float blot = vnoise(q * (inv / 40.0) + 23.0);
        d.shade = (0.94 + 0.12 * g) * (0.96 + 0.08 * blot);
        d.rough = (g - 0.5) * 0.2 + (blot - 0.5) * 0.08;
        d.h = g;
    }
    return d;
}

/// What wear does at one point: dulls the polish (`rough`, added) and
/// greys it where dust sits (`dust`, 0 to 1).
struct Wear { float rough; float dust; };

/// How much of a mark `size` metres across is drawn where a pixel is
/// `footprint` metres wide: none under 30 pixels, whole from 110.
inline float spansEnough(float size, float footprint) {
    return smoothstep(30.0, 110.0, size / max(footprint, 1e-7));
}
/// What `wearAt`'s smudges come to on average, over the whole surface.
constant float SMUDGE_DULLS = \#(LitSurface.smudgeDulls);
constant float SMUDGE_MEAN = \#(LitSurface.smudgeShare);
/// A worn surface at `q` (metres, the solid's own frame, `nq` its facing
/// there): smudges in its polish a centimetre or so across, fine scratches
/// a few millimetres long that catch the light, and the odd speck of dust
/// on what faces up (`up`, the world's up along the surface's normal). Each
/// is faded to what a pixel `footprint` metres across can show, so it never
/// sparkles. Noise and a few lines, no stored picture.
inline Wear wearAt(float3 q, float3 nq, float footprint, float wear, float up) {
    Wear w; w.rough = 0; w.dust = 0;
    // Smudges: finger-sized blotches where the polish is dulled, and a
    // broad unevenness under them. Each is drawn only where it spans enough
    // pixels to read as a smudge (`spansEnough`). Smaller, it is its average:
    // a polish a little duller all over. Drawn a dozen pixels across, smudges
    // tore the edge of every bright highlight into blotches, whatever the
    // samples (a 2 m hull, 2026-12-20).
    float smudged = SMUDGE_MEAN;
    float seen = spansEnough(0.014, footprint);
    if (seen > 0) {
        float fine = spansEnough(0.0053, footprint);
        float smudge = vnoise(q * 70.0) * mix(1.0, 0.65, fine) + (fine > 0 ? vnoise(q * 190.0 + 4.0) * 0.35 * fine : 0.0);
        smudged = mix(SMUDGE_MEAN, smoothstep(0.45, 0.8, smudge), seen);
    }
    float broadSeen = spansEnough(0.055, footprint);
    float broad = broadSeen > 0 ? (vnoise(q * 18.0 + 9.0) - 0.5) * broadSeen : 0.0;
    w.rough += wear * (SMUDGE_DULLS * smudged + 0.08 * broad);
    // Scratches: cells 4 mm across on the face the solid turns to most, a
    // line through some of them each in its own direction, a part of its
    // length, 60 microns wide: a pixel shows the share of it it covers, and
    // none of a scratch only three or four pixels long, which is grain.
    float3 an = abs(nq);
    float2 uv = an.x > an.y && an.x > an.z ? q.yz : (an.y > an.z ? q.xz : q.xy);
    const float cellSize = 0.004, width = 0.00006;
    float px = max(footprint, width);
    float scratched = saturate((cellSize / px - 4) / 8);
    float2 cell = floor(uv / cellSize);
    float cover = 0;
    for (int j = -1; j <= 1 && scratched > 0; j++) {
        for (int i = -1; i <= 1; i++) {
            float2 c = cell + float2(i, j);
            float h1 = hash3(float3(c, 1.7)), h2 = hash3(float3(c, 5.3)), h3 = hash3(float3(c, 9.1));
            if (hash3(float3(c, 13.9)) > 0.08 + 0.22 * wear) continue;
            // Mostly one way, as wiping leaves them, some any way.
            float ang = h1 < 0.6 ? 0.35 + h1 * 0.5 : h1 * PI * 1.7;
            float2 dir = float2(cos(ang), sin(ang));
            float2 d = uv - (c + float2(h2, h3)) * cellSize;
            float len = cellSize * (0.5 + 1.5 * h2);
            float along = abs(dot(d, dir)) / len;
            if (along > 0.5) continue;
            float across = abs(dot(d, float2(-dir.y, dir.x)));
            float line = 1 - smoothstep(px * 0.5, px, across);
            cover = max(cover, line * (width / px) * (0.35 + 0.65 * h3) * (1 - smoothstep(0.3, 0.5, along)));
        }
    }
    w.rough += wear * 0.7 * cover * scratched;
    // Dust: a speck a fifth of a millimetre across in a few 2 mm cells, on
    // what faces up; none where a speck is a small part of a pixel, where it
    // is static.
    float dusty = 1 - smoothstep(0.0003, 0.0008, px);
    if (up > 0.2 && dusty > 0) {
        float3 dc = floor(q / 0.002);
        float hd = hash3(dc + 3.3);
        if (hd < 0.06 * wear) {
            float3 at = (dc + float3(hash3(dc + 1.1), hash3(dc + 2.2), hash3(dc + 4.4))) * 0.002;
            float r = 0.00006 + 0.00012 * hd / max(0.06 * wear, 1e-4);
            float dist = length(q - at);
            float share = min(1.0, (r * r) / (px * px));
            w.dust = (1 - smoothstep(max(r, px * 0.5), max(r, px * 0.5) * 1.6, dist)) * share * dusty * smoothstep(0.2, 0.7, up);
        }
    }
    return w;
}

/// What a surface does at the size of a fingertip rather than a thread,
/// in metres whatever the thread's size: a pile crushed one way and the
/// other, creases pressed into it, a weave's slubbed yarns and uneven dye.
/// These are what a woven or piled surface still shows from across a room,
/// where its threads are far below a pixel and fade out (`natureAt`).
struct Patch { float shade; float sheen; float rough; };

inline Patch patchAt(int kind, float3 q, float footprint, float sheenAmount) {
    Patch pa; pa.shade = 1; pa.sheen = 1; pa.rough = 0;
    if (kind == 4 && sheenAmount > 0) {
        // Pile laid one way catches the light, laid the other swallows it:
        // patches a centimetre or two across, and pressed creases.
        float fade = saturate((0.006 / max(footprint, 1e-7) - 1) * 0.5);
        float a = vnoise(q * 55.0 + 41.0) * 0.6 + vnoise(q * 150.0 + 43.0) * 0.4;
        float crush = smoothstep(0.3, 0.72, a);
        float crease = 1 - smoothstep(0.0, 0.05, abs(vnoise(q * 32.0 + 47.0) - 0.5));
        float w = fade * saturate(sheenAmount * 1.4);
        pa.sheen = mix(1.0, mix(0.3, 1.8, crush) + 0.9 * crease, w);
        pa.shade = mix(1.0, mix(0.88, 1.07, crush) * (1 - 0.12 * crease), w);
        pa.rough = w * 0.08 * (0.5 - crush);
    } else if (kind == 3) {
        // Yarns are spun thick and thin (slubs run along a thread a
        // centimetre or so), threads differ a little in dye, and a cloth
        // fades unevenly where it is worn and washed.
        float fade = saturate((0.003 / max(footprint, 1e-7) - 1) * 0.5);
        float slubX = vnoise(float3(q.x * 70.0, q.y * 900.0, q.z * 900.0) + 71.0);
        float slubY = vnoise(float3(q.x * 900.0, q.y * 70.0, q.z * 900.0) + 73.0);
        float slub = max(smoothstep(0.62, 0.85, slubX), smoothstep(0.62, 0.85, slubY));
        float dye = vnoise(q * 420.0 + 79.0);
        float washed = vnoise(q * 18.0 + 83.0) * 0.6 + vnoise(q * 55.0 + 89.0) * 0.4;
        pa.shade = mix(1.0, (1 + 0.22 * slub) * (0.93 + 0.14 * dye) * (0.84 + 0.32 * washed), fade);
        pa.sheen = mix(1.0, 1 + 0.6 * slub, fade);
        pa.rough = fade * 0.05 * (washed - 0.5);
    }
    return pa;
}

/// How far each kind of detail tilts the surface: a weave's threads are
/// round, wood's rings and a metal's grain hardly stand up at all.
inline float detailRelief(int kind) {
    return kind == 1 ? 0.12 : (kind == 2 ? 0.06 : (kind == 3 ? 0.55 : 0.1));
}

/// A surface's outward way, tilted by its waves where it is water (the
/// way glass bends and mirrors light is worked from it, `glassStep`).
inline float3 waterOut(float3 nOut, constant float4 *natures, int idx, float3 p, float seconds, float footprint) {
    constant float4 *e = natures + idx * NATURE_STRIDE;
    if (int(e[2].w + 0.5) != 6) return nOut;
    return waterTilt(nOut, p, e[NATURE_STRIDE - 1].w, e[5].y, e[5].x, footprint);
}

\#(MaterialPatternShader.source)

/// Dresses `m` in the real material entry `idx` of `natures`
/// (`NATURE_STRIDE` `float4`s an entry, `LightTransport.nature`): its layers, and its detail at `p` (a
/// point in the world) shading its colour, varying its polish and tilting
/// `n`, all faded out where a ring or a thread is smaller than the pixel
/// (`footprint`, metres a pixel covers there) so it never sparkles.
inline void natureAt(thread Surface &m, constant float4 *natures, int idx, float3 p, thread float3 &n,
                     float footprint, texture2d<float> photos, float3 lift = float3(0), float seconds = 0) {
    constant float4 *e = natures + idx * NATURE_STRIDE;
    m.conductor = e[0].w > 0.5; m.cn = e[0].xyz; m.ck = e[1].xyz;
    m.aniso = e[1].w;
    m.ior = e[2].x; m.coatRough = e[2].y; m.absorbDist = e[2].z;
    int kind = int(e[2].w + 0.5);
    m.sheen = e[3].xyz; m.sheenRough = max(e[3].w, 0.07);
    m.sss = e[4].xyz; m.subsurface = e[4].w;
    m.through = e[NATURE_STRIDE - 1].x;
    // Its glow from within, over whatever it already gives off, brighter
    // in a band round the edges of each face (`e[12]`: the solid's half
    // size in its own frame), as light carried inside a frosted pane
    // gathers at its rim.
    if (max(e[11].r, max(e[11].g, e[11].b)) > 0) {
        float3 g = e[11].rgb;
        float3 hb = e[12].xyz;
        if (e[11].w > 0 && min(hb.x, min(hb.y, hb.z)) > 0) {
            float3 dw = p - float3(e[6].w, e[7].w, e[8].w);
            float3 q = abs(e[6].xyz * dw.x + e[7].xyz * dw.y + e[8].xyz * dw.z);
            float3 dd = max(hb - q, float3(0));
            // The face it is on is the side nearest; the rim is how near
            // the nearest edge of that face is.
            float lo = min(dd.x, min(dd.y, dd.z)), hi = max(dd.x, max(dd.y, dd.z));
            float edge = dd.x + dd.y + dd.z - lo - hi;
            float hlo = min(hb.x, min(hb.y, hb.z)), hhi = max(hb.x, max(hb.y, hb.z));
            // A narrow band, so words set a little in from the edge sit on
            // the even face: at 0.16 wide the band lifted the face 1.45x
            // where a pane's words begin and white words fell to 3.3 to 1.
            float width = 0.05 * (hb.x + hb.y + hb.z - hlo - hhi);
            g *= 1 + 2.5 * e[11].w * exp(-edge / max(width, 1e-4));
        }
        m.glow += g;
        m.glowLight = int(e[5].w + 0.5) - 1;
    }
    if (e[9].x > 0) {
        // The skin or backing under fur: deep in its strands' shade, matte.
        m.base *= 0.55;
        m.rough = 1;
        m.sheen = float3(0);
        m.coat = 0;
    }
    float3 r0 = e[6].xyz, r1 = e[7].xyz, r2 = e[8].xyz;
    m.tangent = float3(r0.x, r1.x, r2.x);
    // A metal's colour is its reflectance square on; it guides the
    // smoothing of its bounced light.
    if (m.conductor) m.base = fresnelConductor(1.0, m.cn, m.ck);
    // A mirror stays a mirror (its reflection is traced sharp below a
    // polish of 0.2, clear glass's view through it below 0.1, and smoothed
    // above, a jump no smudge or grain may cross): wear and detail blur it
    // within that.
    float edge = m.trans > 0 ? 0.1 : 0.2;
    float sharpest = m.rough < edge ? edge - 0.01 : 1.0;
    float wear = e[5].z;
    if (wear > 0) {
        float3 dw = p - float3(e[6].w, e[7].w, e[8].w);
        Wear w = wearAt(r0 * dw.x + r1 * dw.y + r2 * dw.z, r0 * n.x + r1 * n.y + r2 * n.z, footprint, wear, n.y);
        m.rough = clamp(m.rough + w.rough, 0.03, max(sharpest, m.rough));
        m.coatRough = clamp(m.coatRough + w.rough, 0.03, 1.0);
        // A bare metal's colour is its n and k, which a speck cannot grey.
        if (w.dust > 0 && !m.conductor) {
            m.rough = mix(m.rough, 1.0, w.dust);
            m.coatRough = mix(m.coatRough, 1.0, w.dust);
            m.base = mix(m.base, float3(0.5), w.dust);
        }
    }
    // A pattern made by code over its colour, polish and relief
    // (`MaterialPattern`), measured in the solid's own frame, where the
    // surface was before relief sank it (`lift`).
    if (e[13].w > 0.5) {
        float3 dp = p + lift - float3(e[6].w, e[7].w, e[8].w);
        float3 qp = r0 * dp.x + r1 * dp.y + r2 * dp.z;
        float3 nqp = r0 * n.x + r1 * n.y + r2 * n.z;
        // A species is traced finer than the pixel: its samples land all over
        // it, so they average the grain themselves and nothing sparkles.
        float grainSeen = e[20].w > 0.5 && e[13].w < 4.5 ? footprint * 0.4 : footprint;
        float bare; float3 metal = m.base; float shine = m.rough;
        float3 t = patternOn(e[13], e[14], e[15], e[16], e[17], e[18], e[19], e[20], e[21], e[22], e[23], e[24], photos, qp, nqp, grainSeen,
                             m.base, m.rough, sharpest, bare);
        if (bare < 1.0) {
            // Patina over a metal: the bare metal's own colour and polish
            // where it still shows, chalk where it does not.
            m.base = mix(m.base, metal, bare);
            m.rough = mix(m.rough, shine, bare);
            m.metal *= bare; m.conductor = false; m.aniso = 0;
        }
        if (dot(t, t) > 0) n = normalize(n - float3(dot(r0, t), dot(r1, t), dot(r2, t)));
    }
    float scale = e[5].x, strength = e[5].y;
    m.window = e[25].z;
    if (e[25].x > 0 || kind == 5) {
        float3 dp = p + lift - float3(e[6].w, e[7].w, e[8].w);
        float3 qp = r0 * dp.x + r1 * dp.y + r2 * dp.z;
        float3 nqp = r0 * n.x + r1 * n.y + r2 * n.z;
        float3 tilt = float3(0), run = float3(1, 0, 0);
        if (kind == 5) {
            photonzTwill(qp, nqp, scale, footprint, m.base, m.rough, m.aniso, tilt, run);
            m.tangent = float3(dot(r0, run), dot(r1, run), dot(r2, run));
        } else {
            photonzFlake(qp, e[25].x, e[25].y, footprint, m.base, tilt);
        }
        float3 tw = float3(dot(r0, tilt), dot(r1, tilt), dot(r2, tilt));
        m.tilt = tw - n * dot(tw, n);
    }
    if (kind == 6) {
        // Water: its top ruffled by the wind and rolling on with time.
        n = waterTilt(n, p, e[NATURE_STRIDE - 1].w, strength, scale, footprint);
        return;
    }
    if (kind == 0 || kind == 5 || strength <= 0) return;
    float3 dw = p - float3(e[6].w, e[7].w, e[8].w);
    float3 q = r0 * dw.x + r1 * dw.y + r2 * dw.z;
    {
        Patch pa = patchAt(kind, q, footprint, max(m.sheen.r, max(m.sheen.g, m.sheen.b)));
        m.base *= mix(1.0, pa.shade, strength > 0 ? 1.0 : 0.0);
        m.sheen *= pa.sheen;
        m.rough = clamp(m.rough + pa.rough, 0.03, max(sharpest, m.rough));
    }
    // Whole from three pixels a ring or thread up, gone at one.
    float fade = saturate((scale / max(footprint, 1e-7) - 1) * 0.5);
    if (fade <= 0) return;
    float3 nq = r0 * n.x + r1 * n.y + r2 * n.z;
    Detail d = detailAt(kind, q, nq, scale);
    float k = strength * fade;
    m.base *= mix(1.0, d.shade, k);
    m.rough = clamp(m.rough + d.rough * k, 0.03, max(sharpest, m.rough));
    // The surface tilted down the slope of its height, found a quarter of a
    // ring or thread away each way in the solid's own frame.
    float eps = scale * 0.25;
    float3 g = float3(detailAt(kind, q + float3(eps, 0, 0), nq, scale).h - d.h,
                      detailAt(kind, q + float3(0, eps, 0), nq, scale).h - d.h,
                      detailAt(kind, q + float3(0, 0, eps), nq, scale).h - d.h) / 0.25;
    float3 gw = float3(dot(r0, g), dot(r1, g), dot(r2, g));
    gw -= n * dot(gw, n);
    n = normalize(n - gw * detailRelief(kind) * k);
}

// MARK: The air

inline float phaseHG1(float c, float g) {
    float g2 = g * g;
    return (1 - g2) / (4 * PI * pow(max(1 + g2 - 2 * g * c, 1e-4), 1.5));
}
/// Dust and smoke scatter mostly forward with a weaker lobe back toward
/// the light, so a beam seen from the side or behind still glows.
inline float phaseHG(float c, float g) {
    return mix(phaseHG1(c, g), phaseHG1(c, -0.3), 0.22);
}

/// The light the haze sends toward the eye along a ray segment, and how much
/// of what is behind it still gets through.
inline float3 marchAir(float3 o, float3 d, float tEnd, uint steps, float jitter, thread Rng &rng,
                       thread float3 &trans, constant Uniforms &u, constant Solid *solids,
                       constant Light *lights, Fields fields MESH_PARAMS) {
    float3 sum = float3(0);
    if (u.air.x <= 0 || steps == 0) return sum;
    float3 c = (u.airLo.xyz + u.airHi.xyz) * 0.5, hb = (u.airHi.xyz - u.airLo.xyz) * 0.5;
    float a0, a1;
    if (!slab(o - c, d, hb, a0, a1)) return sum;
    float tStart = max(a0, 0.0);
    tEnd = min(tEnd, a1);
    if (tEnd <= tStart) return sum;
    o = o + d * tStart;
    tEnd -= tStart;
    float dt = tEnd / float(steps);
    float g = u.air.y;
    float T = 1.0;
    for (uint i = 0; i < steps; i++) {
        float t = (float(i) + jitter) * dt;
        float3 p = o + d * t;
        float sigma = airDensity(p, u);
        if (sigma > 0) {
            float3 ls = float3(0);
            for (uint li = 0; li < u.counts.y; li++) {
                constant Light &l = lights[li];
                LightSample s = sampleLight(l, p, rnd2(rng), u.background.w);
                if (max(s.li.r, max(s.li.g, s.li.b)) <= 1e-5) continue;
                float3 vis = passes(p, s.wi, s.dist - EPS, solids, u.counts.x, fields, false, (constant float4 *)nullptr MESH_ARGS);
                if (max(vis.r, max(vis.g, vis.b)) <= 0) continue;
                float toLight = int(l.pos.w) == 2 ? 0.0 : s.dist;
                ls += s.li * vis * phaseHG(dot(s.wi, -d) * -1.0, g) * exp(-u.air.x * toLight);
            }
            sum += T * sigma * ls * dt;
            T *= exp(-sigma * dt);
        }
    }
    trans = float3(T);
    return sum * u.airColor.rgb;
}

/// How likely a sample on a light (`sampleLight`) is to come from direction
/// `wi`, per unit of solid angle, from a point `dist` off; the sun's is not
/// weighed (its disc is only ever met by mirrors).
inline float lightPdf(constant Light &l, float3 wi, float dist) {
    int kind = int(l.pos.w);
    if (kind == 3) {
        float hu = l.u.w > 0 ? l.u.w : l.extra.y, hv = l.v.w > 0 ? l.v.w : l.extra.y;
        float area = 4 * hu * hv;
        float c = l.extra.z > 0 ? abs(dot(l.dir.xyz, wi)) : dot(l.dir.xyz, -wi);
        return dist * dist / (max(c, 1e-4) * max(area, 1e-6));
    }
    float r = max(l.dir.w, 0.005);
    return dist * dist / (PI * r * r);
}
/// A light met by a bounce is weighed against the samples taken on it from
/// the same surface (the power heuristic), so a glossy reflection of a big
/// light is found by whichever way finds it better and never counted twice.
inline float misWeight(float a, float b) { float a2 = a * a; return a2 / max(a2 + b * b, 1e-20); }

/// Lights you can look straight at: a bulb's glowing ball, a spot's lens when
/// you stand in its beam, a window light's face, the sun's disc. `pdfB` is
/// how likely the bounce that sent the ray was to go this way (below zero:
/// the eye, a mirror or glass, which no sample on a light can stand in for).
inline float3 seenLights(float3 o, float3 d, float tEnd, constant Uniforms &u, constant Light *lights,
                         float pdfB, bool sharp) {
    float3 sum = float3(0);
    for (uint li = 0; li < u.counts.y; li++) {
        constant Light &l = lights[li];
        int kind = int(l.pos.w);
        if (kind == 2) {
            if (!sharp) continue;
            if (tEnd < u.background.w * 0.99) continue;
            float c = dot(d, -l.dir.xyz);
            float edge = cos(max(l.dir.w, 0.002));
            if (c > edge) sum += l.color.rgb * 60.0;
            continue;
        }
        // A glowing pane is seen as the pane, never as its light.
        if (kind == 3 && l.extra.z > 0) continue;
        if (kind == 3) {
            float denom = dot(d, l.dir.xyz);
            if (denom >= 0) continue;
            float t = dot(l.pos.xyz - o, l.dir.xyz) / denom;
            if (t <= 0 || t > tEnd) continue;
            float3 q = o + d * t - l.pos.xyz;
            float hu = l.u.w > 0 ? l.u.w : l.extra.y, hv = l.v.w > 0 ? l.v.w : l.extra.y;
            if (abs(dot(q, l.u.xyz)) > hu || abs(dot(q, l.v.xyz)) > hv) continue;
            float w = pdfB < 0 ? 1.0 : misWeight(pdfB, lightPdf(l, d, t));
            sum += min(l.color.rgb / (4 * hu * hv), float3(40)) * w;
            continue;
        }
        float r = max(l.dir.w, 0.005);
        float3 oc = o - l.pos.xyz;
        float b = dot(oc, d), c = dot(oc, oc) - r * r;
        float disc = b * b - c;
        if (disc < 0) continue;
        float t = -b - sqrt(disc);
        if (t <= 0 || t > tEnd) continue;
        float face = kind == 0 ? smoothstep(l.color.w, l.extra.x, dot(-d, l.dir.xyz)) : 1.0;
        float w = pdfB < 0 ? 1.0 : misWeight(pdfB, lightPdf(l, d, length(oc)));
        // Under a sun and sky a bulb is as bright as its lumens make it; a
        // set's is a small share of that, so its light never whites out.
        bool real = u.photo.w > 0.5;
        sum += min(l.color.rgb / (PI * r * r) * (real ? 1.0 : 0.05), float3(real ? 200 : 80)) * face * w;
    }
    return sum;
}

// MARK: The light all round

// The scene's environment (`EnvironmentMap`): a map of the whole sphere,
// across round the vertical and down from straight up, and the tables that
// aim samples at where its light is. `tables` holds each texel's
// probability, then the rows' running totals, then each row's own.
inline float2 envUV(float3 d) {
    float u = atan2(d.x, -d.z) * (0.5 / PI) + 0.5;
    float v = acos(clamp(d.y, -1.0, 1.0)) / PI;
    // A direction gone bad reads the top of the map, never past its end.
    return all(isfinite(float2(u, v))) ? float2(clamp(u - floor(u), 0.0, 1.0), clamp(v, 0.0, 1.0)) : float2(0);
}
inline float3 envDir(float u, float v) {
    float th = v * PI, ph = (u - 0.5) * 2 * PI;
    return float3(sin(th) * sin(ph), cos(th), -sin(th) * cos(ph));
}
/// The dome's light toward `d`, filtered between its four nearest texels.
inline float3 envLook(texture2d<float> map, float3 d, constant Uniforms &u) {
    uint W = uint(u.env.x), H = uint(u.env.y);
    float2 uv = envUV(d) * float2(W, H) - 0.5;
    float2 f = fract(uv);
    int x0 = int(floor(uv.x)), y0 = int(floor(uv.y));
    uint xa = uint((x0 % int(W) + int(W)) % int(W)), xb = (xa + 1) % W;
    uint ya = uint(clamp(y0, 0, int(H) - 1)), yb = uint(clamp(y0 + 1, 0, int(H) - 1));
    float3 a = mix(map.read(uint2(xa, ya)).rgb, map.read(uint2(xb, ya)).rgb, f.x);
    float3 b = mix(map.read(uint2(xa, yb)).rgb, map.read(uint2(xb, yb)).rgb, f.x);
    return mix(a, b, f.y) * u.env.z;
}
/// How likely `sampleEnv` is to pick direction `d`, per unit of solid angle.
inline float envPdf(float3 d, device const float *tables, constant Uniforms &u) {
    uint W = uint(u.env.x), H = uint(u.env.y);
    float2 uv = envUV(d);
    uint i = min(uint(uv.x * float(W)), W - 1), j = min(uint(uv.y * float(H)), H - 1);
    float st = max(sin(uv.y * PI), 1e-4);
    return tables[j * W + i] * float(W * H) / (2 * PI * PI * st);
}
/// The first place in a running total at or past `x`.
inline uint firstPast(device const float *cdf, uint n, float x) {
    uint lo = 0, hi = n - 1;
    while (lo < hi) {
        uint mid = (lo + hi) >> 1;
        if (cdf[mid] > x) hi = mid; else lo = mid + 1;
    }
    return lo;
}
struct EnvSample { float3 wi; float pdf; };
/// A direction toward the dome, picked as often as its light is bright.
inline EnvSample sampleEnv(float2 r, device const float *tables, constant Uniforms &u) {
    uint W = uint(u.env.x), H = uint(u.env.y);
    device const float *rows = tables + W * H;
    device const float *cols = rows + H;
    uint j = firstPast(rows, H, r.y);
    float lo = j > 0 ? rows[j - 1] : 0.0, hi = rows[j];
    float fv = hi > lo ? clamp((r.y - lo) / (hi - lo), 0.0, 1.0) : 0.5;
    device const float *row = cols + j * W;
    uint i = firstPast(row, W, r.x);
    float clo = i > 0 ? row[i - 1] : 0.0, chi = row[i];
    float fu = chi > clo ? clamp((r.x - clo) / (chi - clo), 0.0, 1.0) : 0.5;
    float uu = (float(i) + fu) / float(W), vv = (float(j) + fv) / float(H);
    EnvSample s;
    s.wi = envDir(uu, vv);
    float st = max(sin(vv * PI), 1e-4);
    s.pdf = tables[j * W + i] * float(W * H) / (2 * PI * PI * st);
    return s;
}

// MARK: Glowing surfaces

// A place's glowing surfaces (a frosted bulb, a neon tube, a lit panel) are
// aimed at like its lamps: their triangles with their light, each picked as
// often as it gives. Four `float4`s a triangle: its corners, the first's w
// the running total up to 1, then its light.
/// How likely `sampleGlow` is to send a sample along `d` to a glowing point
/// `dist` away that faces `n` and gives `light` (as the triangles carry it).
inline float glowPdf(float3 light, float total, float3 n, float3 d, float dist) {
    return dot(light, float3(0.2126, 0.7152, 0.0722)) / max(total, 1e-12) * dist * dist / max(abs(dot(n, d)), 1e-3);
}
/// A point on one of them seen from `p`: the way there, how far, its light
/// over how likely it was, and that likelihood.
inline LightSample sampleGlow(device const float4 *tris, uint count, float total, float3 p, float3 r, thread float &pdf) {
    uint lo = 0, hi = count - 1;
    while (lo < hi) {
        uint mid = (lo + hi) >> 1;
        if (tris[mid * 4].w > r.z) hi = mid; else lo = mid + 1;
    }
    float3 a = tris[lo * 4].xyz, b = tris[lo * 4 + 1].xyz, c = tris[lo * 4 + 2].xyz, light = tris[lo * 4 + 3].rgb;
    float s = sqrt(r.x);
    float3 q = a * (1 - s) + b * (s * (1 - r.y)) + c * (s * r.y), way = q - p;
    LightSample ls;
    ls.dist = max(length(way), 1e-4);
    ls.wi = way / ls.dist;
    pdf = glowPdf(light, total, normalize(cross(b - a, c - a)), ls.wi, ls.dist);
    ls.li = light / max(pdf, 1e-9);
    return ls;
}

// MARK: Where light comes from

// What a place has learnt of its own light (`learnLight`): for each patch of
// its surfaces, how much comes from each way, so a bounce goes where the
// light is (a small window, the sunlit ground outside it, a lit patch of
// floor) and a dark room's walls come out clean. It changes where samples
// go and never what they add up to: every way keeps a share of plain
// chance, and each sample is weighed by how likely it was.
//
// A patch is a cube of the world and a facing, found by hashing (two that
// land in one place only share what they learnt). Its ways are the
// half-dome over it cut into `GUIDE_WAYS` parts that a matte surface is lit
// by equally (Lambert), `GUIDE_DOWN` from straight out to the horizon by
// `GUIDE_ROUND` round it.
constant uint GUIDE_PATCHES = 16384, GUIDE_DOWN = 8, GUIDE_ROUND = 16, GUIDE_WAYS = 128;
/// The share of a matte bounce that goes by what was learnt.
constant float GUIDE_SHARE = 0.8;

/// The patch at `p` facing `n`, and that facing evened out (`face`), which
/// its ways are measured from. Patches grow with how far off they are.
inline uint guidePatch(float3 p, float3 n, float3 eye, float3 jitter, thread float3 &face) {
    float size = 0.3 * exp2(floor(log2(max(length(p - eye) / 6.0, 1.0))));
    int3 f = int3(round(n * 2));
    if (all(f == 0)) f = int3(0, 1, 0);
    face = normalize(float3(f));
    // Chance only along the surface: off it there is nothing to have learnt.
    float3 along = jitter - 0.5;
    int3 q = int3(floor(p / size + along - face * dot(along, face)));
    uint h = pcg(uint(q.x) * 73856093u ^ uint(q.y) * 19349663u ^ uint(q.z) * 83492791u);
    h = pcg(h ^ uint((f.x + 2) * 25 + (f.y + 2) * 5 + f.z + 2) * 2654435761u ^ as_type<uint>(size));
    return h % GUIDE_PATCHES;
}
/// The way `l` lies in over a patch facing `face`: which of its parts, or
/// `GUIDE_WAYS` for one behind it.
inline uint guideWay(float3 face, float3 l) {
    float c = dot(l, face);
    if (c <= 0) return GUIDE_WAYS;
    float3 a = orthoA(face), b = cross(face, a);
    float phi = atan2(dot(l, b), dot(l, a)) * (0.5 / PI);
    uint i = min(uint((phi - floor(phi)) * float(GUIDE_ROUND)), GUIDE_ROUND - 1);
    uint j = min(uint((1 - c * c) * float(GUIDE_DOWN)), GUIDE_DOWN - 1);
    return j * GUIDE_ROUND + i;
}
/// How likely a matte bounce is to go toward `l`: off a surface facing `n`,
/// whose patch (`ways`, running totals of its parts) faces `face`. Without
/// one (`ways` empty) as Lambert has it.
inline float mattePdf(float3 n, float3 l, bool guided, device const float *ways, float3 face) {
    float plain = max(dot(n, l), 0.0) / PI;
    if (!guided) return plain;
    uint k = guideWay(face, l);
    float w = k >= GUIDE_WAYS ? 0.0 : ways[k] - (k > 0 ? ways[k - 1] : 0.0);
    return plain * (1 - GUIDE_SHARE) + GUIDE_SHARE * w * float(GUIDE_WAYS) * max(dot(face, l), 0.0) / PI;
}
/// The way off `face` for a point of the unit square, as Lambert has it.
inline float3 matteWay(float3 face, float2 r) {
    float rr = sqrt(r.x), phi = 2 * PI * r.y;
    return toWorldFrame(face, float3(rr * cos(phi), rr * sin(phi), sqrt(max(0.0, 1 - r.x))));
}
/// A matte bounce's way for `r`, picked as `mattePdf` has it.
inline float3 matteBounce(float3 n, float2 r, bool guided, device const float *ways, float3 face) {
    if (!guided) return matteWay(n, r);
    if (r.x >= GUIDE_SHARE) return matteWay(n, float2((r.x - GUIDE_SHARE) / (1 - GUIDE_SHARE), r.y));
    float x = r.x / GUIDE_SHARE;
    uint lo = 0, hi = GUIDE_WAYS - 1;
    while (lo < hi) {
        uint mid = (lo + hi) >> 1;
        if (ways[mid] > x) hi = mid; else lo = mid + 1;
    }
    float from = lo > 0 ? ways[lo - 1] : 0.0, to = ways[lo];
    float in = to > from ? clamp((x - from) / (to - from), 0.0, 0.99999) : 0.5;
    return matteWay(face, float2((float(lo / GUIDE_ROUND) + in) / float(GUIDE_DOWN),
                                 (float(lo % GUIDE_ROUND) + r.y) / float(GUIDE_ROUND)));
}

// MARK: The lens

/// A point on the camera's opening, the unit circle or a polygon of `blades`
/// sides inscribed in it, for sample `n` of a pixel: a low discrepancy
/// sequence turned by the pixel's own offset, so a few samples already
/// cover the opening evenly and the grain left is fine and even.
inline float2 openingPoint(uint n, float2 shift, float blades) {
    float a = fract(0.5 + float(n) * 0.7548776662 + shift.x);
    float b = fract(0.5 + float(n) * 0.5698402910 + shift.y);
    if (blades < 2.5) {
        float r = sqrt(b), t = 2 * PI * a;
        return float2(cos(t), sin(t)) * r;
    }
    // One of the polygon's triangles from its middle, picked by a, and a
    // point evenly over it.
    float k = floor(a * blades), along = fract(a * blades);
    float t0 = 2 * PI * k / blades + PI * 0.5, t1 = 2 * PI * (k + 1) / blades + PI * 0.5;
    float2 edge = mix(float2(cos(t0), sin(t0)), float2(cos(t1), sin(t1)), along);
    return edge * sqrt(b);
}

/// Where in its pixel a pixel's `n`th sample of `total` looks, 0 to 1 each
/// way. Together the samples take the first `total` Halton points (bases 2
/// and 3, which cover a square evenly however many there are), so an
/// edge's share of the pixel is measured, not a few samples' luck; and each
/// pixel deals them out in an order of its own (`seed`), so where a sample
/// falls in the pixel says nothing about where it falls in the lens's
/// opening or on a light's face, which take the same `n` (taken in the same
/// order, a hexagonal lens drew a speckled near-circle).
inline float2 placeInPixel(uint n, uint total, uint seed) {
    uint k = 1, bits = 0;
    while (k < total) { k <<= 1; bits++; }
    uint mask = k - 1, i = n & mask;
    if (n < total && k > 1) {
        // A shuffle of 0 ..< k, walked until it lands under `total`: an odd
        // multiple, an offset and a fold of the high bits onto the low,
        // each of which only reorders k numbers.
        uint a = (pcg(seed) | 1u) & mask, c = pcg(seed + 1u) & mask, half_ = max(bits / 2, 1u);
        do {
            i = (i * a + c) & mask;
            i ^= i >> half_;
            i = (i * (a | 1u) + (c ^ 0x5bd1u)) & mask;
        } while (i >= total);
    }
    float x = float(reverse_bits(i)) * 2.3283064365386963e-10;
    float y = 0, f = 1.0 / 3.0;
    for (uint j = i; j > 0; j /= 3) { y += float(j % 3) * f; f /= 3; }
    return float2(x, y);
}

/// The eye's ray through a pixel's place `ndc` (-1 to 1 each way, y up),
/// seen through the camera's glass: bent by the lens's distortion, and with
/// an opening started from a point across it, aimed through where the
/// pinhole ray meets the plane held sharp, so what is off that plane spreads
/// over the thin lens's circle in the opening's shape.
inline void lensRay(constant Uniforms &u, float2 ndc, uint n, uint2 gid, thread float3 &o, thread float3 &d) {
    float aspect = u.camF.w, th = u.camPos.w;
    float k = u.optics.x;
    if (k != 0) {
        // Corners at a radius of one: barrel draws the edges in.
        float2 q = ndc * float2(aspect, 1);
        float r2 = dot(q, q) / (aspect * aspect + 1);
        ndc *= 1 - k * 0.3 * r2;
    }
    o = u.camPos.xyz;
    d = normalize(u.camF.xyz + u.camR.xyz * (ndc.x * th * aspect) + u.camU.xyz * (ndc.y * th));
    float radius = u.aperture.x;
    if (radius <= 0) return;
    float2 shift = float2(ign(float2(gid)), ign(float2(gid) + float2(17, 59)));
    float2 l = openingPoint(n, shift, u.aperture.z);
    // A fast lens wide open is clipped by its own barrel toward the frame's
    // edge: the opening seen from there is two circles' overlap, a cat's
    // eye, squeezed along the line to the frame's middle. Drawn as the
    // opening squeezed evenly to that overlap's size, so every sample still
    // lands somewhere new.
    float cat = u.aperture.w;
    if (cat > 0) {
        float2 q = ndc * float2(aspect, 1) / sqrt(aspect * aspect + 1);
        float reach = min(length(q) * cat * 1.6, 1.6);
        if (reach > 1e-4) {
            float2 out = normalize(q), side = float2(-out.y, out.x);
            float along = dot(l, out) * (1 - reach / 2), across = dot(l, side) * sqrt(1 - reach * reach / 4);
            l = out * along + side * across;
        }
    }
    // The plane held sharp: square on, or tipped about the frame's middle.
    float3 normal = u.camF.xyz;
    if (u.optics.y != 0) {
        float3 axis = u.camR.xyz * cos(u.optics.z) + u.camU.xyz * sin(u.optics.z);
        float3 across = cross(axis, u.camF.xyz);
        normal = normalize(u.camF.xyz * cos(u.optics.y) + across * sin(u.optics.y));
    }
    float meet = u.aperture.y * dot(u.camF.xyz, normal) / max(dot(d, normal), 1e-4);
    float3 sharp = o + d * meet;
    o += (u.camR.xyz * l.x + u.camU.xyz * l.y) * radius;
    d = normalize(sharp - o);
}

/// One of the lights standing in for the sparks (`sparkLights`: place and
/// radius, then colour), picked by how much it could give a place, so a
/// burst costs one more look through the scene however many are alive. `n`
/// nought is a strand, lit from every side. Nothing where none matters.
inline LightSample sampleSparks(constant float4 *lights, uint count, float3 p, float3 n, float pick, float3 r) {
    LightSample s; s.wi = float3(0, 1, 0); s.dist = 0; s.li = float3(0);
    float w[24], sum = 0;
    count = min(count, 24u);
    for (uint i = 0; i < count; i++) {
        float3 to = lights[i * 2].xyz - p;
        float rr = lights[i * 2].w, d2 = max(dot(to, to), rr * rr), d = sqrt(d2);
        float nl = dot(n, n) < 0.5 ? 1.0 : clamp(dot(n, to) / d + rr / d, 0.0, 1.0);
        w[i] = dot(lights[i * 2 + 1].rgb, float3(0.2126, 0.7152, 0.0722)) / d2 * nl;
        sum += w[i];
    }
    if (sum < 4e-4) return s;
    float left = pick * sum;
    uint k = 0;
    while (k + 1 < count && left >= w[k]) { left -= w[k]; k++; }
    if (w[k] <= 0) return s;
    float z = 1 - 2 * r.x, q = sqrt(max(0.0, 1 - z * z)), phi = 2 * PI * r.y, rr = lights[k * 2].w;
    float3 to = lights[k * 2].xyz + float3(q * cos(phi), q * sin(phi), z) * (rr * r.z) - p;
    float d2 = dot(to, to);
    s.dist = sqrt(max(d2, 1e-8)); s.wi = to / s.dist;
    s.li = lights[k * 2 + 1].rgb / max(d2, rr * rr) * (sum / w[k]);
    return s;
}

// MARK: 1. Trace

kernel void trace(texture2d<float, access::write> outColor [[texture(0)]],
                  texture2d<float, access::write> outDepth [[texture(1)]],
                  array<texture2d<float>, 4> pics [[texture(2)]],
                  Fields fields [[texture(6)]],
                  constant Uniforms &u [[buffer(0)]],
                  constant Solid *solids [[buffer(1)]],
                  constant Light *lights [[buffer(2)]],
                  constant float4 *natures [[buffer(3)]],
                  texture2d<float> meshAtlas [[texture(11)]],
                  texture2d<float, access::write> outBounced [[texture(12)]],
                  texture2d<float, access::write> outAlbedo [[texture(13)]],
                  texture2d<float, access::write> outNormal [[texture(14)]],
                  texture2d<float, access::write> outShone [[texture(15)]],
                  texture2d<float> envMap [[texture(16)]],
                  texture2d<float, access::write> outFrost [[texture(17)]],
                  texture2d<float, access::write> outFrostId [[texture(18)]],
                  texture2d<float> photoAtlas [[texture(19)]],
                  texture2d<float, access::write> outMoments [[texture(20)]],
                  texture2d<float, access::write> outGuide [[texture(21)]],
                  device const float *envTables [[buffer(4)]],
                  constant float4 *sparkLights [[buffer(5)]],
                  device const float *guideWays [[buffer(6)]],
                  constant uint4 &aim [[buffer(7)]],
                  device const float4 *glowTris [[buffer(8)]],
                  constant uint &firstRow [[buffer(9)]]
                  MESH_KERNEL,
                  uint2 cell [[thread_position_in_grid]]) {
    // A pass comes in strips of rows (`stripRows`).
    uint2 gid = cell + uint2(0, firstRow);
    uint W = u.counts.z, H = u.counts.w;
    if (gid.x >= W || gid.y >= H) return;
    float far = u.background.w;
    const uint isGuided = aim.x, glows = aim.y;
    const float glowTotal = as_type<float>(aim.z);
    float3 total = float3(0);
    // How bright the light kept sharp was, sample by sample, and its square:
    // how far a pixel's samples disagree, which says how much of what it
    // shows is noise (`sharpPrep`).
    float lumSum = 0, lumSq = 0;
    // And of all the light, kept sharp and smoothed together: what the
    // last look for specks (`despeckle`) is judged by.
    float allSum = 0, allSq = 0;
    // The first surface the eye meets, glass included, its facing averaged
    // over the samples, and the share of them that met glass first: what
    // guides that smoothing, since what is seen through glass jumps about
    // from one pixel to the next and could not.
    float3 firstNormal = float3(0);
    float firstGlass = 0;
    // The light that came by a diffuse or rough first bounce, kept apart so
    // it can be smoothed (`atrous`) without blurring a single edge or
    // picture once it is divided by the colour of the surface it landed on
    // (`demodulate`); and that colour and the surface's facing, which guide
    // the smoothing. Summed as it is and divided once by the pixel's
    // average colour, never sample by sample: a pixel half on a black rail
    // and half on a white wall had its rail samples' light divided by the
    // rail's near-black, came out twice as bright as either, and lined
    // every edge with a seam that glittered from frame to frame (the
    // lighthouse's gallery rail, 2026-12-20).
    float3 bounced = float3(0), albedoSum = float3(0);
    // What displays the eye meets straight give off, plain: put in at the
    // picture's own colours once the pixel's samples are all in
    // (`compose`), since undoing the film curve sample by sample would
    // turn a pixel half black, half white nearly white.
    float3 shone = float3(0);
    float firstDepth = far;
    // Every sample's first surface, its facing and depth, averaged: what
    // guides the smoothing. An edge pixel's is between its surfaces', so it
    // is smoothed only with pixels that share its mix and keeps its own
    // share of each (one sample's guide put every edge in stair steps).
    float3 normalSum = float3(0);
    float depthSum = 0;
    // What the eye saw through frosted glass, kept apart to be blurred
    // across its pane (`frostBlur`): the light, how many samples went
    // through, and which pane (its material entry); and how many samples
    // landed on something, which the surface colours are averaged over.
    float3 frostSum = float3(0);
    uint frostN = 0, albN = 0;
    float frostId = -1;
    uint spp = max(u.quality.x & 0xFFFFu, 1u);
    // Which of each pixel's samples this pass takes: the pass's own, after
    // where the render was asked to start (`Quality.sampleStart`).
    uint seq0 = u.extra.y + (u.quality.x >> 16) * 4096u;
    float clampMax = u.lens.w;
    bool draft = u.quality.z < MIRROR_BOUNCES;
    uint mirrorReach = max(u.quality.z, MIRROR_BOUNCES);
    // How wide a pixel is a metre away: a material's detail finer than a
    // pixel where it lands fades into its average.
    float pixelAngle = 2 * u.camPos.w / float(H);
    for (uint sIdx = 0; sIdx < spp; sIdx++) {
        // The same samples every frame, never a fresh set: a still part of
        // a film is then the same picture frame after frame, where a fresh
        // set each frame made every speck and edge a pixel's samples had
        // not settled come and go (the lighthouse's gallery rail at night,
        // 2026-12-20). The film's grain is still fresh each frame
        // (`compose`).
        Rng rng; rng.s = pcg(gid.x + gid.y * 9973u + (sIdx + seq0) * 7919u * 131u);
        float jit = fract(ign(float2(gid)) + float(sIdx + seq0) * 0.61803398875);
        // Where in the pixel: spread evenly over it however many samples
        // there are (`placeInPixel`), from a start of the pixel's own,
        // rather than at random, where an edge's share of a pixel was a few
        // samples' luck and a thin rail crawled.
        float2 sub = float2(0.5);
        if (!(spp == 1 && seq0 == 0)) {
            uint hp = pcg(gid.x * 7919u + gid.y * 104729u + 977u);
            float2 rot = float2(float(hp & 0xFFFFu), float(hp >> 16)) * (1.0 / 65536.0);
            sub = fract(rot + placeInPixel(sIdx + u.extra.y, uint(u.optics.w), hp));
        }
        float2 ndc = float2((float(gid.x) + sub.x) / float(W) * 2 - 1, 1 - (float(gid.y) + sub.y) / float(H) * 2);
        float3 d, o;
        lensRay(u, ndc, sIdx + seq0, gid, o, d);
        float3 L = float3(0), T = float3(1), Lb = float3(0);
        float3 alb = float3(1);
        bool sharp = true, soft = false;
        // The ray has just come off a screen's glass where the eye met it:
        // the lights it finds are the glass's gleam, smoothed as below.
        bool offScreen = false;
        // Glass turns a ray without using up a bounce, a few times over;
        // inside it there is no haze.
        uint glassLeft = GLASS_MEETINGS;
        // Clear parts of sheets on faces a ray may go through: bounded, so a
        // ray meeting the same sheet again at the edge of float precision
        // can never go round for ever.
        uint sheetsLeft = 8;
        bool inGlass = false, first = true, firstSurface = true;
        float lastPdf = -1;
        // Coloured glass the ray is inside: its colour, taken once over
        // `glassDist` metres (0: tinted where it went in).
        float3 glassColor = float3(1);
        float glassDist = 0;
        // Window glass it is inside (`LitSurface.isWindow`), 0 for none.
        float glassWindow = 0;
        // A pane the ray went into by a face, and the bounce's odds from
        // before it: out by the opposite face, it went straight through and
        // a light it then meets was also sampled through that pane
        // (`passes`), so the two are weighed against each other as if the
        // pane were not there, rather than both counted in full.
        bool inPane = false;
        float3 paneIn = float3(0), paneAt = float3(0), paneDir = float3(0);
        float paneOdds = -1;
        // Meetings with glass since the ray last left a surface.
        uint meetings = 0;
        // What the glass's choices on the eye's way to its first surface
        // were weighed by (`mirrorShare`): that surface's colour, which the
        // smoothed light is divided by and multiplied back by as the
        // pixel's average, is averaged as often as the glass truly sends
        // the eye each way, or a pane that mirrors a bright wall came out
        // brighter than it is.
        float3 landW = float3(1);
        bool landed = false;
        // The eye's way has turned back off glass: what the pane mirrors is
        // weighed down to its few percent, so the air along it is marched
        // as coarsely as a glossy bounce's, which the extra reflections
        // `mirrorShare` takes would otherwise pay for in full.
        bool mirrored = false;
        // The eye has gone in through frosted glass: all it gathers from
        // here goes to the blurred view through (`frostSum`), the light
        // gathered before it (`L0`, `Lb0`) stays where it is.
        bool frostEye = false;
        float3 L0 = float3(0), Lb0 = float3(0);
        // The set carries on past its built edges (`setAhead`) for the eye's
        // own way, straight through any pane (0), and for what its floor
        // mirrors past the wall's end (1). Any other way (2) sees the room
        // as it is built, which is what lights it: so a frame that never
        // looks past the wall is the same frame with or without this.
        int setWay = u.set2.x > 0.5 ? 0 : 2;
        const float3 eyeWay = d;
        for (uint bounce = 0; bounce <= mirrorReach; ) {
            // The most one sample adds after a bounce. A bounce sent where
            // the light is finds bright things often and counts each for
            // little, so there it is what it adds that is held, not how
            // bright what it found is.
            float cap = isGuided != 0 ? clampMax / max(max(T.r, max(T.g, T.b)), 1e-3) : clampMax;
            Hit h = intersectScene(o, d, far, solids, u.counts.x, fields MESH_ARGS);
            float3 setN = float3(0);
            bool setOn = false;
            // Nothing in the way, or only what the set hides: the back of the
            // floor's slab and the wall's own thickness, behind its face.
            if (setWay < 2 && (h.id == -1 || o.z + d.z * h.t < -2e-3) && (setWay == 1 || dot(d, eyeWay) > 0.99999)) {
                bool setFloor = false;
                float t = setAhead(o, d, u, setN, setFloor);
                if (t > 0) {
                    // Its wall and floor wait past the solids a ray can meet.
                    h.t = t; h.id = int(u.counts.x) + (setFloor ? 1 : 0); h.prim = 0;
                    setOn = true;
                }
            }
            float tEnd = h.t;
            if (first) {
                float z = h.id != -1 ? dot(o + d * h.t - u.camPos.xyz, u.camF.xyz) : far;
                if (sIdx == 0) firstDepth = z;
                depthSum += z;
            }
            first = false;
            uint steps = bounce == 0 && !mirrored ? u.quality.y : max(u.quality.y / 4u, 6u);
            float3 airT = float3(1);
            float marchEnd = min(tEnd, far * 0.25);
            // The glowing air is gathered by the eye's own ray and by
            // mirror-like bounces (a glossy floor shows the beam); a diffuse
            // bounce's share of it is faint and only ever grain.
            float3 haze = !inGlass && (bounce == 0 || sharp)
                ? marchAir(o, d, marchEnd, steps, bounce == 0 ? jit : rnd(rng), rng, airT, u, solids, lights, fields MESH_ARGS)
                : float3(0);
            float3 add = haze + (!inGlass ? seenLights(o, d, tEnd, u, lights, lastPdf, sharp) : float3(0));
            if (bounce > 0 || soft) {
                float m = max(add.r, max(add.g, add.b));
                if (m > cap) { add *= cap / m; haze *= cap / m; }
                // Haze seen in a reflection is soft by nature and grainy by
                // sampling: it goes with the smoothed light, while the
                // reflected lights themselves stay sharp.
                Lb += T * haze;
                add -= haze;
            }
            // A light mirrored in a screen's glass goes with the smoothed
            // light, as the light sampled on it does below.
            if (soft || offScreen) Lb += T * add; else L += T * add;
            offScreen = false;
            T *= airT;
            if (inGlass && glassWindow > 0)
                T *= pow(max(glassColor, float3(1e-4)), float3(windowDepth(h.id == -1 ? glassWindow : h.t, glassWindow)));
            // Out of doors the air between hides what is far off a little at
            // a time: some of the light from far ground is the horizon's own,
            // so land and sky meet in haze and not at a drawn line.
            float3 look = d;
            if (h.id != -1 && u.photo.w > 0.5 && u.env.z > 0 && !inGlass && h.t > 40
                && rnd(rng) > exp((40 - h.t) / 600)) {
                h.id = -1;
                look = normalize(float3(d.x, 0.004, d.z));
            }
            if (h.id == -1) {
                // Nothing in the way: the light all round, weighed against
                // the surface behind having sampled it already, or the
                // plain background.
                float3 sky = u.background.rgb;
                if (u.env.z > 0) {
                    sky = envLook(envMap, look, u);
                    if (lastPdf > 0) sky *= misWeight(lastPdf, envPdf(look, envTables, u));
                    if (soft) { float mx = max(sky.r, max(sky.g, sky.b)); if (mx > cap) sky *= cap / mx; }
                }
                if (soft) Lb += T * sky; else L += T * sky;
                break;
            }
            if (inGlass && glassDist > 0 && glassWindow <= 0) T *= pow(max(glassColor, float3(1e-4)), float3(h.t / glassDist));
            float3 p = o + d * h.t;
            float3 v = -d;
            if (h.id >= 0 && h.prim == 1u) {
                // A strand of fur, plush or felt.
                constant Solid &s = solids[h.id];
                Fibre f = fibreOf(s);
                float3 pL = toLocal(s, p);
                float dist = max(solidDistance(s, pL, fields), 0.0);
                float3 nL = shellNormal(s, pL, fields, shellEps(f));
                FibreAt fa = fibreAt(pL, dist, nL, f, 0.0);
                float3 Tw = normalize(dirToWorld(s, fa.t));
                float3 nW = normalize(dirToWorld(s, nL));
                int ni = int(s.extra.y + 0.5) - 1;
                float variation = ni >= 0 ? natures[ni * NATURE_STRIDE + 10].z : 0.0;
                float3 col = fibreColour(s.color.rgb, fa.id, fa.h, variation);
                if (bounce == 0 && !landed) {
                    alb = max(col, float3(0.03));
                    normalSum += nW;
                    landed = true;
                }
                float off = 2 * fa.rad + 1e-4;
                bool bouncesF = bounce < (soft ? u.quality.z : mirrorReach);
                const float pdfF = 1.0 / (4 * PI);
                float3 direct = float3(0);
                for (uint li = 0; li < u.counts.y; li++) {
                    constant Light &l = lights[li];
                    float2 lr = bounce == 0
                        ? fract(float2(float(pcg(gid.x * 7919u + gid.y * 104729u + li * 31u)),
                                       float(pcg(gid.y * 7919u + gid.x * 104729u + li * 31u + 17u))) * (1.0 / 4294967296.0)
                                + float(sIdx + seq0 + li * 7u) * float2(0.7548776662, 0.5698402910))
                        : rnd2(rng);
                    LightSample ls = sampleLight(l, p, lr, far);
                    if (max(ls.li.r, max(ls.li.g, ls.li.b)) <= 1e-6) continue;
                    float3 vis = passes(p + ls.wi * off, ls.wi, ls.dist - off - 2e-3, solids, u.counts.x, fields, true, natures MESH_ARGS);
                    if (max(vis.r, max(vis.g, vis.b)) <= 0) continue;
                    float toLight = int(l.pos.w) == 2 ? 0.0 : ls.dist;
                    float wl = bouncesF && int(l.pos.w) != 2 ? misWeight(lightPdf(l, ls.wi, ls.dist), pdfF) : 1.0;
                    direct += ls.li * vis * fibreShade(Tw, v, ls.wi, col) * exp(-u.air.x * toLight) * wl;
                }
                // The light all round, from one sample aimed where it is.
                if (u.env.z > 0) {
                    EnvSample es = sampleEnv(rnd2(rng), envTables, u);
                    float3 vis = passes(p + es.wi * off, es.wi, far, solids, u.counts.x, fields, true, natures MESH_ARGS);
                    if (max(vis.r, max(vis.g, vis.b)) > 0 && es.pdf > 0) {
                        float wl = bouncesF ? misWeight(es.pdf, pdfF) : 1.0;
                        direct += envLook(envMap, es.wi, u) * vis * fibreShade(Tw, v, es.wi, col) * (wl / es.pdf);
                    }
                }
                if (u.env.w > 0 && bounce <= 1) {
                    float3 sr = float3(rnd2(rng), rnd(rng));
                    LightSample ls = sampleSparks(sparkLights, uint(u.env.w), p, float3(0), rnd(rng), sr);
                    if (ls.dist > off) {
                        float3 vis = passes(p + ls.wi * off, ls.wi, ls.dist - off - 2e-3, solids, u.counts.x, fields, true, natures MESH_ARGS);
                        direct += ls.li * vis * fibreShade(Tw, v, ls.wi, col) * exp(-u.air.x * ls.dist);
                    }
                }
                if (glows > 0) {
                    float toGlow = 0;
                    LightSample ls = sampleGlow(glowTris, glows, glowTotal, p, float3(rnd2(rng), rnd(rng)), toGlow);
                    if (ls.dist > off + 6e-3) {
                        float3 vis = passes(p + ls.wi * off, ls.wi, ls.dist - off - 4e-3, solids, u.counts.x, fields, true, natures MESH_ARGS);
                        direct += ls.li * u.env.z * vis * fibreShade(Tw, v, ls.wi, col) * misWeight(toGlow, bouncesF ? pdfF : 0.0);
                    }
                }
                // The room's even light, less of it deep among the strands.
                direct += u.airColor.w * col * mix(0.35, 1.0, fa.h);
                if (bounce > 0) { float mx = max(direct.r, max(direct.g, direct.b)); if (mx > cap) direct *= cap / mx; }
                if (soft) Lb += T * direct; else L += T * direct;
                if (!bouncesF) break;
                // On every way at once: a strand scatters light all round.
                float2 r2 = rnd2(rng);
                float z = 1 - 2 * r2.x, rr = sqrt(max(0.0, 1 - z * z)), phi = 2 * PI * r2.y;
                float3 l = float3(rr * cos(phi), rr * sin(phi), z);
                T *= fibreShade(Tw, v, l, col) / pdfF;
                lastPdf = pdfF;
                sharp = false;
                soft = true;
                o = p + l * off;
                d = l;
                inGlass = false;
                if (max(T.r, max(T.g, T.b)) < 1e-3) break;
                bounce++;
                continue;
            }
            float3 n, nOut, trueFace = -d;
            // How far off the surface the rays that leave it start, and the
            // nearest they may meet anything: a share of the triangle left
            // (`placeMeshes`), so light reaches into the crack between two
            // scales and is stopped there, and never more than EPS. A trace
            // counts nothing nearer than EPS, so a ray starts `back` further
            // behind to be told of what is nearer.
            float gap = EPS;
            Surface m;
            int hitNature = -1;
            if (h.id >= 0) {
                constant Solid &s = solids[h.id];
                float3 pL = toLocal(s, p);
                float3 nL = setOn ? dirToLocal(s, setN) : solidNormalLocal(s, pL, fields);
                n = normalize(dirToWorld(s, nL));
                nOut = n;
                if (dot(n, v) < 0) n = -n;
                m = surfaceAt(s, pL, nL, pics, fields, setOn, setOn ? rnd(rng) : 0.5);
                int ni = int(s.extra.y + 0.5) - 1;
                hitNature = ni >= 0 ? ni : 100000 + h.id;
                if (ni >= 0) natureAt(m, natures, ni, p, n, length(p - u.camPos.xyz) * pixelAngle, photoAtlas, float3(0), u.air.w);
                if (ni >= 0) nOut = waterOut(nOut, natures, ni, p, u.air.w, length(p - u.camPos.xyz) * pixelAngle);
            } else {
#if HAS_MESH
                constant MeshTri &tri = tris[h.prim];
                float w0 = 1 - h.bary.x - h.bary.y;
                float3 face = float3(tri.n0.w, tri.n1.w, tri.n2.w);
                // Glass, water and a sheet on a face keep the one gap their
                // own steps are measured by.
                if (tri.mat.w <= 0 && tri.uv2.w <= 0.5) gap = clamp(length(face), 2e-5, EPS);
                face = normalize(face);
                n = normalize(tri.n0.xyz * w0 + tri.n1.xyz * h.bary.x + tri.n2.xyz * h.bary.y);
                // Out of the solid: the corners' normal, or the face's own
                // (wound outward) where they disagree.
                nOut = dot(n, face) >= 0 ? n : face;
                // How far relief sank the surface here: its pattern is read
                // back where the surface was (`MaterialDisplacement`).
                float sunk = max(length(tri.n0.xyz) - 1.0, 0.0) * w0 + max(length(tri.n1.xyz) - 1.0, 0.0) * h.bary.x
                    + max(length(tri.n2.xyz) - 1.0, 0.0) * h.bary.y;
                float3 lift = nOut * sunk;
                if (dot(face, v) < 0) face = -face;
                if (dot(n, face) < 0) n = -n;
                // A shading normal facing away from the eye is bent back.
                if (dot(n, v) < 0.02) n = normalize(n + v * (0.02 - dot(n, v)));
                m.base = tri.color.rgb; m.rough = tri.color.w; m.metal = tri.mat.x; m.coat = tri.mat.y; m.trans = tri.mat.w;
                m.glow = float3(0);
                m.display = false;
                plainLayers(m);
                bool clearHere = false;
                if (tri.rect.z > 0) {
                    float2 uv = tri.uv01.xy * w0 + tri.uv01.zw * h.bary.x + tri.uv2.xy * h.bary.y;
                    // A sheet on a face is not repeated: its edge is its edge.
                    uv = tri.uv2.w > 0.5 ? clamp(uv, 0.0, 1.0) : fract(uv);
                    constexpr sampler ms(filter::linear, address::clamp_to_edge);
                    float4 c = meshAtlas.sample(ms, tri.rect.xy + uv * tri.rect.zw, level(0));
                    // A sheet on a face (words on a pane) is there as much as
                    // its picture covers: the rest of the time the ray goes on
                    // to the face under it, so a half-covered edge is half.
                    if (tri.uv2.w > 0.5 && sheetsLeft > 0 && rnd(rng) >= c.a) clearHere = true;
                    float3 srgb = c.a > 1e-3 ? clamp(c.rgb / c.a, 0.0, 1.0) : float3(0);
                    float3 lin = select(pow((srgb + 0.055) / 1.055, float3(2.4)), srgb / 12.92, srgb <= 0.04045);
                    m.base *= lin;
                }
                m.glow = m.base * abs(tri.mat.z);
                // A display shines with its picture and is not lit as paint:
                // a light only gleams on its glass (its coat).
                if (tri.mat.z < 0) { m.base = float3(0); m.metal = 1; m.display = true; }
                if (clearHere) {
                    // Through a sheet's clear part, on along the same ray:
                    // no bounce taken, nothing gathered here. The sheet
                    // stands a fraction of a millimetre off its face, nearer
                    // than the nearest a ray may meet anything (EPS), so the
                    // ray goes on from that far back along itself: it meets
                    // the face just under the sheet, and another pane's words
                    // a hair behind, rather than stepping clean past them (a
                    // dark box behind every terminal's words, 2026-12-10).
                    sheetsLeft--;
                    o = p - d * (EPS - 1e-6);
                    continue;
                }
                // Offsets off the surface go along its true face.
                p += face * gap;
                trueFace = face;
                int ni = int(tri.uv2.z + 0.5) - 1;
                hitNature = ni >= 0 ? ni : 200000;
                if (ni >= 0) natureAt(m, natures, ni, p, n, length(p - u.camPos.xyz) * pixelAngle, photoAtlas, lift, u.air.w);
                if (ni >= 0) nOut = waterOut(nOut, natures, ni, p, u.air.w, length(p - u.camPos.xyz) * pixelAngle);
#else
                break;
#endif
            }
            // What it gives off itself: a screen, or a solid glowing from
            // within. Glass gives it off where the ray comes in from
            // outside, so a pane is not counted again by its back face.
            if (max(m.glow.r, max(m.glow.g, m.glow.b)) > 0 && (m.trans <= 0 || dot(d, nOut) < 0)) {
                float3 g = m.glow;
                // In a place its light is real light, taken at the camera's
                // exposure with the sun's and the lamps'; a display's
                // picture keeps its own colours.
                if (u.photo.w > 0.5 && u.env.z > 0 && !m.display) g *= u.env.z;
                if (glows > 0 && lastPdf > 0 && !m.display)
                    g *= misWeight(lastPdf, glowPdf(m.glow, glowTotal, trueFace, d, h.t));
                // A pane's glow is also found by sampling its light: met by
                // a bounce, the two are weighed against each other.
                if (m.glowLight >= 0 && lastPdf > 0 && uint(m.glowLight) < u.counts.y)
                    g *= misWeight(lastPdf, lightPdf(lights[m.glowLight], d, h.t));
                if (m.display && bounce == 0 && !soft && !frostEye) shone += T * g;
                else if (soft) Lb += T * g;
                else L += T * g;
            }
            if (firstSurface) {
                firstSurface = false;
                firstNormal += n;
                if (m.trans > 0) firstGlass += 1;
            }
            if (m.trans > 0 && glassLeft > 0 && rnd(rng) < m.trans) {
                // Glass: reflected, or bent in or out (tinted going in).
                glassLeft--;
                // The eye's first two meetings with glass (a pane's front
                // and its back, each a mirror as strong as the other) share
                // reflecting and bending on evenly between a pixel's
                // samples, each on its own sequence, so a pane is not
                // speckled with its few reflected samples; and on the eye's
                // way the reflection is taken more often than the glass
                // reflects, and weighed down to match (`mirrorShare`).
                float pick = glassLeft == 11 && bounce == 0
                    ? fract(float(pcg(gid.x * 7919u + gid.y * 104729u + 31u)) * (1.0 / 4294967296.0)
                            + float(sIdx + seq0) * 0.61803398875)
                    : glassLeft == 10 && bounce == 0
                    ? fract(float(pcg(gid.x * 104729u + gid.y * 7919u + 37u)) * (1.0 / 4294967296.0)
                            + float(sIdx + seq0) * 0.41421356237)
                    // A window's later faces too: its inner reflections were
                    // grain where a pixel's samples chose them by chance.
                    : m.window > 0 && glassLeft >= 7 && bounce == 0
                    ? fract(float(pcg(gid.x * 104729u + gid.y * 7919u + glassLeft * 41u)) * (1.0 / 4294967296.0)
                            + float(sIdx + seq0) * (glassLeft == 9 ? 0.7320508 : (glassLeft == 8 ? 0.2360680 : 0.6457513)))
                    : -1.0;
                // So on any mirror-like way from the eye (the glass seen in
                // a glossy floor), its front and back.
                // Frosted glass on the eye's own way (not in a mirror) is
                // met as smooth glass: a glossy face, and a straight view
                // through that is blurred afterwards (`FROST_PASS`).
                bool frostSharp = m.rough >= PANE_ROUGH && (frostEye || (bounce == 0 && !landed && !mirrored));
                GlassStep g = glassStep(p, d, nOut, frostSharp ? 0.0 : m.rough, rng, pick, m.ior,
                                        sharp && meetings < (m.window > 0 ? 4u : 2u), m.window > 0);
                meetings++;
                if (bounce == 0 && !g.refracted) mirrored = true;
                T *= g.w;
                if (!landed) landW *= g.w;
                if (frostSharp && !frostEye && g.refracted && g.entering) {
                    frostEye = true;
                    L0 = L; Lb0 = Lb;
                    T *= FROST_PASS;
                    // The pane is what this sample landed on, for the
                    // smoothing's guide; its colour is not averaged in.
                    normalSum += n;
                    landed = true;
                    frostId = float(hitNature);
                }
                // Through frosted glass a light is a soft glow, found by a
                // few samples at random: it goes with the smoothed light,
                // held to the same ceiling as a bounce's, or it sparkled.
                if (m.rough > 0.1 && !frostSharp) soft = true;
                if (g.refracted) {
                    if (g.entering) {
                        // Coloured glass deepens with the distance through
                        // it; plain glass is tinted where light goes in.
                        glassWindow = m.window;
                        if (m.absorbDist > 0) { glassColor = m.base; glassDist = m.absorbDist; }
                        else { T *= m.base; glassDist = 0; }
                    }
                    inGlass = g.entering;
                }
                // Only glass a shadow ray goes straight through (`passes`):
                // a pane mesh or a plain box, never words.
                bool clear = m.rough < PANE_ROUGH
                    && (h.id < 0 || (int(solids[h.id].pos.w) == 0
                        && !(solids[h.id].half_.w > 0.02 && solids[h.id].half_.w
                             > 0.25 * min(solids[h.id].half_.x, min(solids[h.id].half_.y, solids[h.id].half_.z)))));
                float odds = -1;
                if (m.window > 0) {
                    // Straight through a window, a light it then meets was
                    // sampled along the same line (`passes`).
                    if (g.refracted) odds = lastPdf;
                } else if (g.refracted && g.entering && clear) {
                    inPane = true; paneIn = nOut; paneOdds = lastPdf; paneAt = p; paneDir = d;
                } else {
                    // Only if the light sampled from the last surface found
                    // its way through too: the straight line (`passes`),
                    // which leaves glass thick for its width (extruded
                    // words) by a side, where the bent way left by the back.
                    if (g.refracted && !g.entering && clear && inPane && paneOdds > 0
                        && dot(paneIn, nOut) <= PANE_PARALLEL) {
                        float span = length(g.o - paneAt) * 8 + 4 * EPS;
                        float3 seen = passes(paneAt - paneDir * (2 * EPS), paneDir, span, solids, u.counts.x,
                                             fields, true, natures MESH_ARGS);
                        if (max(seen.r, max(seen.g, seen.b)) > 0) odds = paneOdds;
                    }
                    inPane = false;
                }
                o = g.o;
                d = g.d;
                lastPdf = odds;
                continue;
            }
            if (bounce == 0 && !landed) {
                alb = max(m.base, float3(0.03));
                normalSum += n;
                landed = true;
            }
            // How the next bounce picks its way: diffuse, glossy or the coat
            // (never diffuse off a surface with no colour to scatter: a
            // screen's glass).
            float a = m.rough * m.rough;
            float wDiff = (1 - m.metal) * 0.7 * (1 - m.coat * 0.3) * min(max(m.base.r, max(m.base.g, m.base.b)) / 0.18, 1.0);
            float wSpec = mix(0.3, 1.0, m.metal) * (1.0 - 0.5 * m.rough * (1 - m.metal));
            // A display's metal is black: it mirrors only at a graze, and all
            // a light leaves on it is its glass's gleam, so the bounce goes
            // mostly to the coat. Sent to the black metal four times in five,
            // a big soft light mirrored in a screen was a speckled patch.
            if (m.display) wSpec *= 0.15;
            float wCoat = m.coat * 0.5;
            float ac = m.coatRough * m.coatRough;
            float wSum = wDiff + wSpec + wCoat;
            wDiff /= wSum; wSpec /= wSum; wCoat /= wSum;
            bool bounces = bounce < (soft ? u.quality.z : mirrorReach);
            // What this patch learnt of where its light comes from. The
            // patch is picked with a little chance, so no line shows where
            // one ends.
            float3 face = n;
            device const float *ways = guideWays;
            bool guided = false;
            if (isGuided != 0 && bounces && wDiff > 0) {
                ways += guidePatch(p, n, u.camPos.xyz, float3(rnd2(rng), rnd(rng)), face) * GUIDE_WAYS;
                guided = ways[GUIDE_WAYS - 1] > 0.5;
            }
            // Light from each light, from a sample on it, through the scene.
            const float back = EPS - gap;
            float3 direct = float3(0);
            // In a place with many lamps, one of them each time, picked by
            // how much of its light could reach here and counted for all,
            // so a house of twenty lamps traces as fast as a room of one.
            // The sun is always looked for.
            int chosen = -1;
            float share = 1;
            if (u.photo.w > 0.5 && u.counts.y > (bounce == 0 ? 6u : 2u)) {
                float total = 0, pick = rnd(rng), kept = 0;
                for (uint li = 0; li < u.counts.y; li++) {
                    constant Light &l = lights[li];
                    if (int(l.pos.w) == 2) continue;
                    LightSample ls = sampleLight(l, p, float2(0.5), far);
                    float nl = dot(n, ls.wi);
                    if (nl < -0.3 && m.through <= 0) continue;
                    float w = max(ls.li.r, max(ls.li.g, ls.li.b)) * max(abs(nl), 0.05);
                    if (w <= 0) continue;
                    total += w;
                    // One pass: each takes the place of the last by its share.
                    float take = w / total;
                    if (pick < take) { chosen = int(li); kept = w; pick /= take; }
                    else pick = (pick - take) / max(1 - take, 1e-6);
                }
                if (chosen < 0) chosen = int(u.counts.y);
                share = total / max(kept, 1e-12);
            }
            for (uint li = 0; li < u.counts.y; li++) {
                constant Light &l = lights[li];
                float all = 1;
                if (chosen >= 0 && int(l.pos.w) != 2) {
                    if (int(li) != chosen) continue;
                    all = share;
                }
                // Where the eye first lands, the samples on a light are spread
                // evenly over it from one sample to the next (a shifted
                // low-discrepancy sequence), so a soft shadow's edge is a
                // smooth ramp rather than speckle.
                // Each pixel's sequence starts from a hashed offset: a
                // gradient pattern there drew a cross-hatch in a glossy
                // reflection of a big light.
                float2 lr = bounce == 0
                    ? fract(float2(float(pcg(gid.x * 7919u + gid.y * 104729u + li * 31u)),
                                   float(pcg(gid.y * 7919u + gid.x * 104729u + li * 31u + 17u))) * (1.0 / 4294967296.0)
                            + float(sIdx + seq0 + li * 7u) * float2(0.7548776662, 0.5698402910))
                    : rnd2(rng);
                LightSample ls = sampleLight(l, p, lr, far);
                if (max(ls.li.r, max(ls.li.g, ls.li.b)) <= 1e-6) continue;
                float nl = dot(n, ls.wi);
                // Light under the surface reaches a little past where it
                // turns from the light; through a thin sheet, from behind it.
                bool fromBehind = m.through > 0 && nl < 0;
                if (nl <= 0 && !fromBehind && (m.subsurface <= 0 || nl <= -0.5 * m.subsurface)) continue;
                float3 lit = ls.li * shade(n, v, ls.wi, m);
                float keep = draft ? worthLooking(T * lit, u.lens.z, rnd(rng)) : 1.0;
                if (keep <= 0) continue;
                // Light through a sheet is looked for from its far side, so
                // the sheet itself does not stand in its way.
                float3 vis = passes(fromBehind ? p - n * 4e-3 : p + n * (2 * gap) - ls.wi * back, ls.wi, ls.dist - 4e-3, solids, u.counts.x, fields, true, natures MESH_ARGS);
                if (max(vis.r, max(vis.g, vis.b)) <= 0) continue;
                float toLight = int(l.pos.w) == 2 ? 0.0 : ls.dist;
                // Weighed against the next bounce finding the same light.
                float wl = 1.0;
                if (bounces && int(l.pos.w) != 2 && nl > 0) {
                    float pb = wDiff * mattePdf(n, ls.wi, guided, ways, face) + wSpec * pdfSpec(n, v, ls.wi, m)
                        + wCoat * pdfGGX(n, v, ls.wi, ac);
                    wl = misWeight(lightPdf(l, ls.wi, ls.dist), pb);
                }
                direct += lit * vis * exp(-u.air.x * toLight) * wl * keep * all;
            }
            // And from one point of the place's glowing surfaces.
            if (glows > 0) {
                float toGlow = 0;
                LightSample ls = sampleGlow(glowTris, glows, glowTotal, p, float3(rnd2(rng), rnd(rng)), toGlow);
                float nl = dot(n, ls.wi);
                if (nl > 0 && ls.dist > 6e-3) {
                    float3 lit = ls.li * u.env.z * shade(n, v, ls.wi, m);
                    float3 vis = passes(p + n * (2 * gap) - ls.wi * back, ls.wi, ls.dist - 4e-3, solids, u.counts.x, fields, true, natures MESH_ARGS);
                    float pb = bounces ? wDiff * mattePdf(n, ls.wi, guided, ways, face) + wSpec * pdfSpec(n, v, ls.wi, m)
                        + wCoat * pdfGGX(n, v, ls.wi, ac) : 0.0;
                    direct += lit * vis * misWeight(toGlow, pb);
                }
            }
            direct += u.airColor.w * m.base * (1 - m.metal);
            if (bounce > 0) { float mx = max(direct.r, max(direct.g, direct.b)); if (mx > cap) direct *= cap / mx; }
            // The light all round, from one sample aimed where it is bright
            // (a soft box, the sun, a window), weighed against the next
            // bounce finding it. It lands everywhere at once, so where the
            // eye first lands it goes with the smoothed light: its shadows
            // where things meet are soft by nature and grainy by sampling.
            float3 envDirect = float3(0);
            if (u.env.z > 0) {
                float2 er = bounce == 0
                    ? fract(float2(float(pcg(gid.x * 7919u + gid.y * 104729u + 977u)),
                                   float(pcg(gid.y * 7919u + gid.x * 104729u + 991u))) * (1.0 / 4294967296.0)
                            + float(sIdx + seq0) * float2(0.7548776662, 0.5698402910))
                    : rnd2(rng);
                EnvSample es = sampleEnv(er, envTables, u);
                float nl = dot(n, es.wi);
                bool skyBehind = m.through > 0 && nl < 0;
                if (es.pdf > 0 && (nl > 0 || skyBehind || (m.subsurface > 0 && nl > -0.5 * m.subsurface))) {
                    float3 lit = envLook(envMap, es.wi, u) * shade(n, v, es.wi, m) / es.pdf;
                    float keep = draft ? worthLooking(T * lit, u.lens.z, rnd(rng)) : 1.0;
                    float3 vis = keep <= 0 ? float3(0) : passes(skyBehind ? p - n * 4e-3 : p + n * (2 * gap) - es.wi * back, es.wi, far, solids, u.counts.x, fields, true, natures MESH_ARGS);
                    if (max(vis.r, max(vis.g, vis.b)) > 0) {
                        float wl = 1.0;
                        if (bounces && nl > 0) {
                            float pb = wDiff * mattePdf(n, es.wi, guided, ways, face) + wSpec * pdfSpec(n, v, es.wi, m)
                                + wCoat * pdfGGX(n, v, es.wi, ac);
                            wl = misWeight(es.pdf, pb);
                        }
                        envDirect = lit * vis * (wl * keep);
                        if (bounce > 0) {
                            float mx = max(envDirect.r, max(envDirect.g, envDirect.b));
                            if (mx > cap) envDirect *= cap / mx;
                        }
                    }
                }
            }
            if (bounce == 0 || soft) Lb += T * envDirect; else L += T * envDirect;
            // And the sparks near it: soft light, smoothed with the rest.
            // Their reflections are drawn (`placeSparks`), so a varnish takes
            // none from them here and the rest only a broad gleam.
            if (u.env.w > 0 && bounce <= 1) {
                float sp = bounce == 0
                    ? fract(float(pcg(gid.x * 7919u + gid.y * 104729u + 211u)) * (1.0 / 4294967296.0)
                            + float(sIdx + seq0) * 0.61803398875)
                    : rnd(rng);
                float3 sr = float3(rnd2(rng), rnd(rng));
                LightSample ls = sampleSparks(sparkLights, uint(u.env.w), p, n, sp, sr);
                float nl = dot(n, ls.wi);
                if (ls.dist > 4e-3 && nl > 0) {
                    Surface broad = m;
                    broad.rough = max(broad.rough, 0.85);
                    broad.coat = 0;
                    float3 lit = ls.li * shade(n, v, ls.wi, broad);
                    float3 vis = passes(p + n * (2 * gap) - ls.wi * back, ls.wi, ls.dist - 4e-3, solids, u.counts.x, fields, true, natures MESH_ARGS);
                    lit *= vis * exp(-u.air.x * ls.dist);
                    float mx = max(lit.r, max(lit.g, lit.b));
                    if (mx > cap) lit *= cap / mx;
                    Lb += T * lit;
                }
            }
            // A screen's glass gleams with the lights, and that gleam is
            // smoothed along the glass: a big soft light's
            // reflection on so smooth a coat is found by few of a pixel's
            // samples near its edge, and drew a wide ring of speckle. The
            // screen's own picture is kept apart (`shone`) and stays sharp.
            bool gleam = m.display && bounce == 0;
            if (soft || gleam) Lb += T * direct; else L += T * direct;
            if (!bounces) break;
            // The next direction: a diffuse bounce, a glossy one, or the coat.
            // Where the eye first lands, the choice is shared evenly between a
            // pixel's samples (as the glass's is), so a lobe's share of them
            // is the same in every pixel and a broad gleam reads smooth.
            // Past glass, on a run of its own: on the glass's own, every
            // sample a pixel's glass reflected took the same way off the
            // floor it then met, so a soft box mirrored there was salt.
            float pick = bounce == 0
                ? fract(float(pcg(gid.x * 7919u + gid.y * 104729u + 53u)) * (1.0 / 4294967296.0)
                        + float(sIdx + seq0) * (glassLeft < GLASS_MEETINGS ? 0.31662479036 : 0.61803398875))
                : rnd(rng);
            float3 l;
            // And so is the direction within the lobe: on smooth glass the
            // edge of a big light's reflection was speckled where a pixel's
            // few samples hit or missed the light by chance.
            float2 r2 = bounce == 0
                ? fract(float2(float(pcg(gid.x * 104729u + gid.y * 7919u + 71u)),
                               float(pcg(gid.y * 104729u + gid.x * 7919u + 89u))) * (1.0 / 4294967296.0)
                        + float(sIdx + seq0) * float2(0.7548776662, 0.5698402910))
                : rnd2(rng);
            if (pick < wDiff) {
                l = matteBounce(n, r2, guided, ways, face);
            } else if (pick < wDiff + wSpec && m.aniso > 0) {
                float3 t, b; float at, ab;
                float3 nb = underCoat(n, m);
                grooves(nb, m, t, b, at, ab);
                l = reflect(-v, sampleGGXHalfAniso(nb, t, b, at, ab, r2));
            } else {
                float aa = pick < wDiff + wSpec ? a : ac;
                float3 hv = sampleGGXHalf(pick < wDiff + wSpec ? underCoat(n, m) : n, aa, r2);
                l = reflect(-v, hv);
            }
            float nl = dot(n, l);
            if (nl <= 0) break;
            float pdf = wDiff * mattePdf(n, l, guided, ways, face) + wSpec * pdfSpec(n, v, l, m) + wCoat * pdfGGX(n, v, l, ac);
            if (pdf <= 1e-6) break;
            T *= shade(n, v, l, m) / pdf;
            lastPdf = pdf;
            // Brushed metal is as sharp as its grooves are along their run:
            // smoothed with the soft light, its streaks ran into blotches.
            sharp = pick >= wDiff && (pick < wDiff + wSpec ? m.rough * sqrt(1 - 0.9 * m.aniso) < 0.2 : true);
            // Once a path has gone through any diffuse or rough bounce, all
            // it gathers after is soft light and goes with the smoothed
            // share: a mirror bounce, then a diffuse one into a bright pool,
            // was a rare and far too bright speck on a dark glossy floor.
            soft = soft || !sharp;
            offScreen = gleam;
            // What the floor mirrors of the set past the wall's end is the
            // set carried on. A camera that sees no further than the built
            // wall (`set2.y` 0, every straight-on one) keeps the mirror it
            // had: only a mirror that lands past the end, which none of its
            // does, looks further.
            if (setWay < 2) {
                bool onFloor = setWay == 0 && sharp && u.set1.z > -1e8 && n.y > 0.95 && abs(p.y - u.set1.z) < 4e-3;
                setWay = 2;
                float3 dm = reflect(d, n);
                if (onFloor && u.set2.y > 0.5) setWay = 1;
                else if (onFloor && dm.z < -1e-6) {
                    float3 far_ = p - dm * (p.z / dm.z);
                    if (abs(far_.x) > u.set1.x || far_.y > u.set1.y + max(2 * u.set1.z, 0.0)) setWay = 1;
                } else if (onFloor) setWay = 1;
            }
            o = p + n * (2 * gap) - l * back;
            d = l;
            // Under a canopy modelled as one solid window, a bounce is still
            // in the glass; out of any other it starts in the air.
            inGlass = inGlass && glassWindow > 0;
            meetings = 0;
            // A path carrying next to nothing stops; where bounces are sent
            // to the light it may still be on its way to something hundreds
            // of times brighter, so there one in so many goes on for all.
            float carries = max(T.r, max(T.g, T.b));
            if (carries < 1e-3) {
                if (isGuided == 0 || rnd(rng) * 1e-3 >= carries) break;
                T *= 1e-3 / carries;
            }
            if (draft && !soft && bounce >= 2) {
                float turn = fract(float(pcg(gid.x * 104729u + gid.y * 7919u + 139u)) * (1.0 / 4294967296.0)
                                   + float(sIdx + seq0) * 0.7320508);
                if (turn >= LAST_MIRROR_SHARE) break;
                T /= LAST_MIRROR_SHARE;
            }
            bounce++;
        }
        if (frostEye) {
            frostSum += (L - L0) + (Lb - Lb0);
            L = L0; Lb = Lb0;
            frostN++;
        } else {
            albedoSum += alb * landW;
            albN++;
        }
        total += L;
        float lum = dot(L, float3(0.2126, 0.7152, 0.0722));
        lumSum += lum;
        lumSq += lum * lum;
        float all = lum + dot(Lb, float3(0.2126, 0.7152, 0.0722));
        allSum += all;
        allSq += all * all;
        bounced += Lb;
    }
    outColor.write(float4(total / float(spp), 1), gid);
    outMoments.write(float4(lumSum / float(spp), lumSq / float(spp), allSum / float(spp), allSq / float(spp)), gid);
    outGuide.write(float4(firstNormal / float(spp), firstGlass / float(spp)), gid);
    outFrost.write(float4(frostSum / float(spp), float(frostN) / float(spp)), gid);
    // Which pane: written by the first pass everywhere, and by a later one
    // only where it saw through frosted glass.
    if (u.extra.y == 0 || frostN > 0) outFrostId.write(float4(frostN > 0 ? frostId : -1.0), gid);
    outShone.write(float4(shone / float(spp), 1), gid);
    outDepth.write(float4(firstDepth), gid);
    outBounced.write(float4(bounced / float(spp), 1), gid);
    outAlbedo.write(float4(albN > 0 ? albedoSum / float(albN) : float3(1), 1), gid);
    outNormal.write(float4(normalSum / float(spp), depthSum / float(spp)), gid);
}

// MARK: 1b. Where the sky gets in

/// Which parts of the sky light what the camera sees: a room is lit through
/// its windows by a sliver of the sky, and samples aimed all over it mostly
/// met walls. Paths are walked back from the view, and each that gets out
/// adds the light it found to its part of the sky (`skyCells` across by half
/// as many down); the samples are then aimed by that
/// (`EnvironmentMap.aimed`), which changes where they go and never what
/// they add up to.
kernel void learnSky(device atomic_uint *cells [[buffer(0)]],
                     constant Uniforms &u [[buffer(1)]],
                     constant Solid *solids [[buffer(2)]],
                     constant float4 *natures [[buffer(3)]],
                     constant uint &across [[buffer(4)]],
                     Fields fields [[texture(6)]],
                     texture2d<float> envMap [[texture(16)]]
                     MESH_KERNEL,
                     uint tid [[thread_position_in_grid]]) {
    Rng rng; rng.s = pcg(tid * 2654435761u + 77u);
    float far = u.background.w;
    float2 ndc = rnd2(rng) * 2 - 1;
    float3 o = u.camPos.xyz;
    float3 d = normalize(u.camF.xyz + u.camR.xyz * (ndc.x * u.camPos.w * u.camF.w) + u.camU.xyz * (ndc.y * u.camPos.w));
    float worth = 1;
    for (uint step = 0; step < 6; step++) {
        Hit h = intersectScene(o, d, far, solids, u.counts.x, fields MESH_ARGS);
        if (h.id == -1) {
            if (step == 0) return;
            float3 c = envLook(envMap, d, u);
            float2 uv = envUV(d);
            uint i = min(uint(uv.x * float(across)), across - 1), j = min(uint(uv.y * float(across / 2)), across / 2 - 1);
            float l = min(dot(c, float3(0.2126, 0.7152, 0.0722)) * worth, 60.0);
            atomic_fetch_add_explicit(&cells[j * across + i], uint(l * 256.0), memory_order_relaxed);
            return;
        }
        float3 p = o + d * h.t, n;
        bool glass = false;
        if (h.id >= 0) {
            constant Solid &s = solids[h.id];
            n = normalize(dirToWorld(s, solidNormalLocal(s, toLocal(s, p), fields)));
            glass = s.mat.z > 0.5;
        } else {
#if HAS_MESH
            constant MeshTri &tri = tris[h.prim];
            n = normalize(float3(tri.n0.w, tri.n1.w, tri.n2.w));
            glass = tri.mat.w > 0.5;
#else
            return;
#endif
        }
        if (glass) { o = p + d * (2 * EPS); continue; }
        if (dot(n, d) > 0) n = -n;
        float2 r2 = rnd2(rng);
        float rr = sqrt(r2.x), phi = 2 * PI * r2.y;
        o = p + n * (2 * EPS);
        d = toWorldFrame(n, float3(rr * cos(phi), rr * sin(phi), sqrt(max(0.0, 1 - r2.x))));
        if (step > 0) worth *= 0.6;
    }
}

/// Walks paths back from the view, each keeping which patch it met and which
/// way it left, then hands every one of them the light that way turned out
/// to bring: the sun and lamps where it next landed, what glows, the sky,
/// and what came on to there in turn. `sums` holds the light and `counts`
/// the paths, a part of a patch each (`guideWay`).
kernel void learnLight(device atomic_uint *sums [[buffer(0)]],
                       constant Uniforms &u [[buffer(1)]],
                       constant Solid *solids [[buffer(2)]],
                       constant float4 *natures [[buffer(3)]],
                       device atomic_uint *counts [[buffer(4)]],
                       constant Light *lights [[buffer(5)]],
                       constant uint4 &aim [[buffer(6)]],
                       device const float4 *glowTris [[buffer(7)]],
                       Fields fields [[texture(6)]],
                       texture2d<float> envMap [[texture(16)]]
                       MESH_KERNEL,
                       uint tid [[thread_position_in_grid]]) {
    const float3 eyeSees = float3(0.2126, 0.7152, 0.0722);
    const uint REACH = 5;
    uint cell[REACH];
    float lit[REACH], back[REACH], own[REACH];
    Rng rng; rng.s = pcg(tid * 2654435761u + 1313u);
    float far = u.background.w;
    float2 ndc = rnd2(rng) * 2 - 1;
    float3 o = u.camPos.xyz;
    float3 d = normalize(u.camF.xyz + u.camR.xyz * (ndc.x * u.camPos.w * u.camF.w) + u.camU.xyz * (ndc.y * u.camPos.w));
    uint met = 0;
    float came = 0;
    for (uint step = 0; step < 12 && met < REACH; step++) {
        Hit h = intersectScene(o, d, far, solids, u.counts.x, fields MESH_ARGS);
        if (h.id == -1) {
            if (met > 0) came = dot(envLook(envMap, d, u), eyeSees);
            break;
        }
        float3 p = o + d * h.t, n, colour;
        float glow = 0;
        bool glass = false;
        if (h.id >= 0) {
            constant Solid &s = solids[h.id];
            n = normalize(dirToWorld(s, solidNormalLocal(s, toLocal(s, p), fields)));
            glass = s.mat.z > 0.5;
            colour = s.color.rgb;
        } else {
#if HAS_MESH
            constant MeshTri &tri = tris[h.prim];
            n = normalize(float3(tri.n0.w, tri.n1.w, tri.n2.w));
            glass = tri.mat.w > 0.5;
            colour = tri.color.rgb;
            int ni = int(tri.uv2.z + 0.5) - 1;
            glow = dot(colour, eyeSees) * max(tri.mat.z, 0.0) + (ni >= 0 ? dot(natures[ni * NATURE_STRIDE + 11].rgb, eyeSees) : 0.0);
#else
            break;
#endif
        }
        if (glass) { o = p + d * (2 * EPS); continue; }
        if (dot(n, d) > 0) n = -n;
        // The sun and moon, and one lamp for all of them.
        float direct = 0;
        uint lamps = 0;
        for (uint li = 0; li < u.counts.y; li++) if (int(lights[li].pos.w) != 2) lamps++;
        uint one = min(uint(rnd(rng) * float(lamps)), max(lamps, 1u) - 1), at = 0;
        for (uint li = 0; li < u.counts.y; li++) {
            constant Light &l = lights[li];
            float all = 1;
            if (int(l.pos.w) != 2) {
                if (at++ != one) continue;
                all = float(lamps);
            }
            LightSample ls = sampleLight(l, p, rnd2(rng), far);
            float nl = dot(n, ls.wi), e = dot(ls.li, eyeSees) * nl * all;
            if (nl <= 0 || e <= 1e-5) continue;
            direct += e * dot(passes(p + n * (2 * EPS), ls.wi, ls.dist - 4e-3, solids, u.counts.x, fields, true, natures MESH_ARGS), eyeSees);
        }
        float share = clamp(dot(colour, eyeSees), 0.05, 0.9);
        if (aim.y > 0) {
            float toGlow = 0;
            LightSample ls = sampleGlow(glowTris, aim.y, as_type<float>(aim.z), p, float3(rnd2(rng), rnd(rng)), toGlow);
            float e = dot(ls.li, eyeSees) * u.env.z * dot(n, ls.wi);
            if (e > 1e-5 && ls.dist > 6e-3)
                direct += e * dot(passes(p + n * (2 * EPS), ls.wi, ls.dist - 6e-3, solids, u.counts.x, fields, true, natures MESH_ARGS), eyeSees);
        }
        lit[met] = direct * share / PI;
        own[met] = glow * u.env.z;
        back[met] = share;
        float3 face;
        uint patchAt = guidePatch(p, n, u.camPos.xyz, float3(0.5), face);
        o = p + n * (2 * EPS);
        d = matteWay(face, rnd2(rng));
        if (dot(d, n) <= 0) break;
        cell[met] = patchAt * GUIDE_WAYS + guideWay(face, d);
        met++;
    }
    for (int k = int(met) - 1; k >= 0; k--) {
        atomic_fetch_add_explicit(&sums[cell[k]], uint(min(came, 60.0) * 256.0), memory_order_relaxed);
        atomic_fetch_add_explicit(&counts[cell[k]], 1u, memory_order_relaxed);
        // What the next one gives off itself was counted in `lit` already.
        came = lit[k] + (came - (k + 1 < int(met) ? own[k + 1] : 0.0)) * back[k] + own[k];
    }
}

/// What was learnt made ready to pick by: each patch's parts as running
/// totals up to 1. A part few paths tried leans on the patch's own average
/// and on the parts beside it. A patch hardly met is left to plain chance.
kernel void settleLight(device const uint *sums [[buffer(0)]],
                        device const uint *counts [[buffer(1)]],
                        device float *ways [[buffer(2)]],
                        uint at [[thread_position_in_grid]]) {
    if (at >= GUIDE_PATCHES) return;
    uint from = at * GUIDE_WAYS;
    float light = 0, paths = 0;
    for (uint k = 0; k < GUIDE_WAYS; k++) { light += float(sums[from + k]) / 256.0; paths += float(counts[from + k]); }
    if (paths < 128 || light <= 0) {
        for (uint k = 0; k < GUIDE_WAYS; k++) ways[from + k] = 0;
        return;
    }
    float mean = light / paths, total = 0;
    float seen[GUIDE_WAYS];
    for (uint k = 0; k < GUIDE_WAYS; k++) seen[k] = (float(sums[from + k]) / 256.0 + mean) / (float(counts[from + k]) + 1);
    for (uint j = 0; j < GUIDE_DOWN; j++) for (uint i = 0; i < GUIDE_ROUND; i++) {
        float side = seen[j * GUIDE_ROUND + (i + 1) % GUIDE_ROUND] + seen[j * GUIDE_ROUND + (i + GUIDE_ROUND - 1) % GUIDE_ROUND]
            + seen[min(j + 1, GUIDE_DOWN - 1) * GUIDE_ROUND + i] + seen[(j > 0 ? j - 1 : 0) * GUIDE_ROUND + i];
        total += seen[j * GUIDE_ROUND + i] * 0.8 + side * 0.05;
        ways[from + j * GUIDE_ROUND + i] = total;
    }
    for (uint k = 0; k < GUIDE_WAYS; k++) ways[from + k] /= total;
    ways[from + GUIDE_WAYS - 1] = 1;
}

// MARK: 2. Dust

kernel void lightMotes(constant MoteIn *motes [[buffer(0)]],
                       device MoteOut *lit [[buffer(1)]],
                       device atomic_uint *litCount [[buffer(2)]],
                       constant Uniforms &u [[buffer(3)]],
                       constant Solid *solids [[buffer(4)]],
                       constant Light *lights [[buffer(5)]],
                       Fields fields [[texture(6)]]
                       MESH_KERNEL,
                       uint id [[thread_position_in_grid]]) {
    if (id >= u.extra.x) return;
    float3 p = motes[id].pos.xyz;
    float depth = dot(p - u.camPos.xyz, u.camF.xyz);
    if (depth < 0.05) return;
    float3 rel = p - u.camPos.xyz;
    float aspect = u.camF.w, th = u.camPos.w;
    float nx = dot(rel, u.camR.xyz) / (depth * th * aspect);
    float ny = dot(rel, u.camU.xyz) / (depth * th);
    if (abs(nx) > 1.1 || abs(ny) > 1.1) return;
    float3 view = normalize(rel);
    float3 c = float3(0);
    Rng rng; rng.s = pcg(id * 31u + 7u);
    for (uint li = 0; li < u.counts.y; li++) {
        constant Light &l = lights[li];
        LightSample s = sampleLight(l, p, float2(0.5, 0.5), u.background.w);
        if (max(s.li.r, max(s.li.g, s.li.b)) <= 1e-5) continue;
        float3 vis = passes(p, s.wi, s.dist - EPS, solids, u.counts.x, fields, false, (constant float4 *)nullptr MESH_ARGS);
        // A speck shows mostly when the light behind it scatters toward the
        // eye: dust is brightest looking into the beam, faint across it.
        c += s.li * vis * (0.1 + 3.2 * phaseHG(dot(s.wi, view), max(u.air.y, 0.6)));
    }
    c *= motes[id].info.x;
    if (max(c.r, max(c.g, c.b)) < 0.02) return;
    float H = float(u.counts.w), W = float(u.counts.z);
    float core = motes[id].pos.w / (depth * th) * (H * 0.5);
    float coc = u.camU.w * abs(depth - u.camR.w) / max(depth, 0.05);
    // Never a hard one-pixel dot: a speck is at least a soft blur.
    float radius = min(sqrt(core * core + coc * coc + 1.4), H * 0.018);
    // A mote's light spreads over its blur: the same total, thinner.
    float spread = (max(core, 0.6) * max(core, 0.6)) / (radius * radius);
    uint slot = atomic_fetch_add_explicit(litCount, 1u, memory_order_relaxed);
    if (slot >= u.extra.x) return;
    MoteOut m;
    m.screen = float4((nx + 1) * 0.5 * W, (1 - ny) * 0.5 * H, radius, depth);
    m.color = float4(c * spread * 1.1, 0);
    lit[slot] = m;
}

// MARK: 3. Lights the camera sees, for the flare

/// A lamp on a model with a beam (`LightTransport.lamps`): its points' first
/// and count, and its colour with how strong its flare is; and one point,
/// where it is with its share, and which way it shines.
struct Lamp { uint4 span; float4 color; };
struct LampPoint { float4 at; float4 facing; };

/// What the lens has of one lamp: where its seen light is on screen, and how
/// much of the beam comes down the lens.
inline LensLight lampFlare(constant Lamp &lamp, constant LampPoint *points, constant Uniforms &u,
                           constant Solid *solids, Fields fields, constant float4 *natures MESH_PARAMS) {
    LensLight r; r.screen = float4(0); r.color = float4(0);
    float3 cam = u.camPos.xyz;
    float got = 0; float3 at = float3(0);
    for (uint i = 0; i < lamp.span.y; i++) {
        constant LampPoint &p = points[lamp.span.x + i];
        float3 rel = p.at.xyz - cam;
        float dist = length(rel);
        if (dist < 0.02) continue;
        float3 d = rel / dist;
        float beam = pow(max(-dot(d, p.facing.xyz), 0.0), LAMP_LOBE) * p.at.w;
        if (beam < 1e-4) continue;
        float3 vis = passes(cam, d, dist - 2 * EPS, solids, u.counts.x, fields, GLASS_BENDS, natures MESH_ARGS);
        beam *= (vis.r + vis.g + vis.b) / 3.0;
        got += beam;
        at += p.at.xyz * beam;
    }
    if (got < 1e-4) return r;
    float3 rel = at / got - cam;
    float depth = dot(rel, u.camF.xyz);
    if (depth <= 0.02) return r;
    float th = u.camPos.w, aspect = u.camF.w;
    float nx = dot(rel, u.camR.xyz) / (depth * th * aspect), ny = dot(rel, u.camU.xyz) / (depth * th);
    // A lamp leaving the frame takes its flare out with it, not at a cut.
    float onFrame = smoothstep(1.25, 1.0, abs(nx)) * smoothstep(1.25, 1.0, abs(ny));
    r.screen = float4((nx + 1) * 0.5 * float(u.counts.z), (1 - ny) * 0.5 * float(u.counts.w), min(got, 1.0) * onFrame, lamp.color.w);
    r.color = float4(lamp.color.rgb / max(max(lamp.color.r, max(lamp.color.g, lamp.color.b)), 1e-3), 1);
    return r;
}

kernel void lensLights(device LensLight *out [[buffer(0)]],
                       constant Uniforms &u [[buffer(1)]],
                       constant Solid *solids [[buffer(2)]],
                       constant Light *lights [[buffer(3)]],
                       constant Lamp *lamps [[buffer(4)]],
                       constant LampPoint *lampPoints [[buffer(5)]],
                       constant uint &lampCount [[buffer(6)]],
                       constant float4 *natures [[buffer(7)]],
                       Fields fields [[texture(6)]]
                       MESH_KERNEL,
                       uint id [[thread_position_in_grid]]) {
    if (id >= u.counts.y + lampCount) return;
    if (id >= u.counts.y) {
        out[id] = lampFlare(lamps[id - u.counts.y], lampPoints, u, solids, fields, natures MESH_ARGS);
        return;
    }
    constant Light &l = lights[id];
    LensLight r; r.screen = float4(0); r.color = float4(0);
    // A glowing pane makes no flare of its own.
    if (l.extra.z > 0) { out[id] = r; return; }
    int kind = int(l.pos.w);
    float3 cam = u.camPos.xyz;
    float3 lp = kind == 2 ? cam - l.dir.xyz * 1000.0 : l.pos.xyz;
    float3 rel = lp - cam;
    float depth = dot(rel, u.camF.xyz);
    if (depth <= 0.05) { out[id] = r; return; }
    float th = u.camPos.w, aspect = u.camF.w;
    float nx = dot(rel, u.camR.xyz) / (depth * th * aspect);
    float ny = dot(rel, u.camU.xyz) / (depth * th);
    float W = float(u.counts.z), H = float(u.counts.w);
    float facing = 1.0;
    if (kind == 0) facing = smoothstep(l.color.w, l.extra.x, dot(normalize(cam - l.pos.xyz), l.dir.xyz));
    if (kind == 3) facing = max(dot(normalize(cam - l.pos.xyz), l.dir.xyz), 0.0);
    float seen = 0;
    Rng rng; rng.s = 977u + id;
    for (int i = 0; i < 12; i++) {
        float3 target;
        float dist;
        if (kind == 2) { float3 w = -l.dir.xyz; target = w; dist = u.background.w; }
        else {
            float2 q = rnd2(rng);
            float3 n = normalize(cam - l.pos.xyz); float3 a = orthoA(n), b = cross(n, a);
            float rad = max(l.dir.w, 0.005) * sqrt(q.x), phi = 2 * PI * q.y;
            float3 pt = l.pos.xyz + (a * cos(phi) + b * sin(phi)) * rad;
            target = normalize(pt - cam); dist = length(pt - cam);
        }
        float3 vis = passes(cam, target, dist - EPS, solids, u.counts.x, fields, false, (constant float4 *)nullptr MESH_ARGS);
        seen += (vis.r + vis.g + vis.b) / 3.0;
    }
    seen /= 12.0;
    float onFrame = (abs(nx) < 1.15 && abs(ny) < 1.15) ? 1.0 : 0.0;
    float strength = kind == 2 ? 1.0 : clamp(length(l.color.rgb) / 60.0, 0.0, 1.5);
    r.screen = float4((nx + 1) * 0.5 * W, (1 - ny) * 0.5 * H, seen * facing * onFrame, strength);
    r.color = float4(normalize(l.color.rgb + 1e-4), 0);
    out[id] = r;
}

// MARK: Light gathered by glass

/// One light thrown at one glass solid: the sphere round the solid, and
/// the light's index, how many photons, and the first photon's number.
struct CausticJob { float4 sphere; uint4 info; };

/// Photons from a light, aimed at a glass solid, bent and reflected through
/// it, and left where they land on the first surface that is not glass:
/// the bright patches glass throws (caustics). Each one's light is added
/// to the pixel that surface shows, if the eye sees it there, as the light
/// per area of that surface the pixel covers. Summed in fixed point.
kernel void shootCaustics(device atomic_uint *gathered [[buffer(0)]],
                          constant Uniforms &u [[buffer(1)]],
                          constant Solid *solids [[buffer(2)]],
                          constant Light *lights [[buffer(3)]],
                          constant CausticJob *jobs [[buffer(4)]],
                          constant uint &jobCount [[buffer(5)]],
                          constant float4 *natures [[buffer(6)]],
                          texture2d<float, access::read> depthTex [[texture(1)]],
                          texture2d<float, access::read> normalTex [[texture(2)]],
                          Fields fields [[texture(6)]]
                          MESH_KERNEL,
                          uint id [[thread_position_in_grid]]) {
    uint j = 0;
    for (; j < jobCount; j++) {
        if (id >= jobs[j].info.z && id < jobs[j].info.z + jobs[j].info.y) break;
    }
    if (j >= jobCount) return;
    constant CausticJob &job = jobs[j];
    constant Light &l = lights[job.info.x];
    // The same photons every frame, so a still patch does not shimmer.
    Rng rng; rng.s = pcg(id * 2654435761u + 0x9E3779B9u);
    float3 c = job.sphere.xyz;
    float R = max(job.sphere.w, 1e-3);
    float N = float(max(job.info.y, 1u));
    float far = u.background.w;
    int kind = int(l.pos.w);
    float3 o, d, flux;
    if (kind == 2) {
        // The sun: parallel light over a disc as wide as the solid.
        float3 w = l.dir.xyz;
        float3 a = orthoA(w), b = cross(w, a);
        float2 q = rnd2(rng), q2 = rnd2(rng);
        float ang = l.dir.w * sqrt(q2.x), ph2 = 2 * PI * q2.y;
        d = normalize(w + (a * cos(ph2) + b * sin(ph2)) * tan(ang));
        float rr = R * sqrt(q.x), phi = 2 * PI * q.y;
        o = c + (a * cos(phi) + b * sin(phi)) * rr - d * (R + far * 0.25);
        flux = l.color.rgb * (PI * R * R) / N;
    } else {
        float2 q = rnd2(rng);
        if (kind == 3) {
            o = l.pos.xyz + l.u.xyz * ((q.x - 0.5) * 2 * l.extra.y) + l.v.xyz * ((q.y - 0.5) * 2 * l.extra.y);
        } else {
            float3 toC = normalize(c - l.pos.xyz);
            float3 a = orthoA(toC), b = cross(toC, a);
            float rad = l.dir.w * sqrt(q.x), phi = 2 * PI * q.y;
            o = l.pos.xyz + (a * cos(phi) + b * sin(phi)) * rad;
        }
        // A direction inside the cone the solid's sphere fills, seen from
        // the light; the light's strength that way over how likely it was.
        float3 toC = c - o;
        float dist = length(toC);
        float3 axis = toC / max(dist, 1e-6);
        float cosMax = dist > R ? sqrt(max(0.0, 1 - R * R / (dist * dist))) : -1.0;
        float2 r2 = rnd2(rng);
        float ct = 1 - r2.x * (1 - cosMax);
        float st = sqrt(max(0.0, 1 - ct * ct)), phi = 2 * PI * r2.y;
        d = toWorldFrame(axis, float3(st * cos(phi), st * sin(phi), ct));
        float3 I = l.color.rgb;
        if (kind == 0) I *= smoothstep(l.color.w, l.extra.x, dot(d, l.dir.xyz));
        if (kind == 3) I *= max(dot(l.dir.xyz, d), 0.0);
        flux = I * (2 * PI * (1 - cosMax)) / N;
    }
    if (max(flux.r, max(flux.g, flux.b)) <= 0) return;
    int through = 0;
    bool inside = false;
    bool inPane = false, paned = false;
    float3 paneIn = float3(0);
    float3 from0 = o, dir0 = d;
    for (int e = 0; e < 12; e++) {
        Hit h = intersectScene(o, d, far, solids, u.counts.x, fields MESH_ARGS);
        if (h.id == -1) return;
        if (!inside && kind != 2) flux *= exp(-u.air.x * h.t);
        float3 p = o + d * h.t;
        float3 nOut, base;
        float trans, metal, rough;
        // Glass a shadow ray goes straight through when the way in and out
        // are parallel (`passes`): a pane mesh, or a plain box of glass,
        // never words or a heavily rounded block.
        bool paneable = true;
        int nature = -1;
        if (h.id >= 0) {
            constant Solid &s = solids[h.id];
            float3 pL = toLocal(s, p);
            nOut = normalize(dirToWorld(s, solidNormalLocal(s, pL, fields)));
            base = s.color.rgb; rough = s.color.w; metal = s.mat.x;
            trans = int(s.pos.w) == 2 ? 0.0 : s.mat.z;
            nature = int(s.extra.y + 0.5) - 1;
            paneable = int(s.pos.w) == 0
                && !(s.half_.w > 0.02 && s.half_.w > 0.25 * min(s.half_.x, min(s.half_.y, s.half_.z)));
        } else {
#if HAS_MESH
            constant MeshTri &tri = tris[h.prim];
            float w0 = 1 - h.bary.x - h.bary.y;
            float3 face = normalize(float3(tri.n0.w, tri.n1.w, tri.n2.w));
            float3 n = normalize(tri.n0.xyz * w0 + tri.n1.xyz * h.bary.x + tri.n2.xyz * h.bary.y);
            nOut = dot(n, face) >= 0 ? n : face;
            base = tri.color.rgb; rough = tri.color.w; metal = tri.mat.x; trans = tri.mat.w;
            nature = int(tri.uv2.z + 0.5) - 1;
#else
            return;
#endif
        }
        // Wind-blown water bends the light by its waves, which gathers it
        // into the moving net of bright lines on a pool's floor.
        if (trans > 0 && nature >= 0) nOut = waterOut(nOut, natures, nature, p, u.air.w, 0.0);
        // Window glass never bends light (`LitSurface.isWindow`): it goes
        // straight on, and is the trace's own to draw.
        if (trans > 0 && nature >= 0 && natures[nature * NATURE_STRIDE + 25].z > 0) {
            flux *= trans;
            paned = true;
            o = p + d * EPS;
            continue;
        }
        if (trans > 0 && rnd(rng) < trans) {
            GlassStep g = glassStep(p, d, nOut, rough, rng, -1.0);
            if (g.refracted) {
                if (g.entering) flux *= base;
                inside = g.entering;
            }
            // In by one face of a pane and out by the opposite one, it went
            // straight on, as light the trace samples through panes does
            // (`passes`); anything else bent it.
            bool clear = paneable && rough < PANE_ROUGH;
            if (g.refracted && g.entering && clear && !inPane) {
                inPane = true; paneIn = nOut;
            } else if (g.refracted && !g.entering && clear && inPane && dot(paneIn, nOut) <= PANE_PARALLEL) {
                inPane = false;
                paned = true;
            } else {
                inPane = false;
                through++;
            }
            o = g.o; d = g.d;
            continue;
        }
        // Light that came straight is the trace's to draw, and so is light
        // straight through panes when the trace's own straight line from
        // here to the light gets through them (`passes`, checked below).
        if (through == 0 && !inPane && !paned) return;
        float3 nf = dot(nOut, d) < 0 ? nOut : -nOut;
        float3 rel = p - u.camPos.xyz;
        if (dot(nf, rel) >= 0) return;
        float depth = dot(rel, u.camF.xyz);
        if (depth < 0.05) return;
        float th = u.camPos.w, aspect = u.camF.w;
        float W = float(u.counts.z), H = float(u.counts.w);
        float px = (dot(rel, u.camR.xyz) / (depth * th * aspect) + 1) * 0.5 * W;
        float py = (1 - dot(rel, u.camU.xyz) / (depth * th)) * 0.5 * H;
        if (px < 0 || py < 0 || px >= W || py >= H) return;
        if (through == 0 && !inPane) {
            float3 toL = kind == 2 ? -dir0 : from0 - p;
            float dist = kind == 2 ? far : length(toL);
            toL = kind == 2 ? toL : toL / max(dist, 1e-6);
            float3 by = passes(p + nf * (2 * EPS), toL, dist - 2 * EPS, solids, u.counts.x, fields, true,
                               natures MESH_ARGS);
            if (max(by.r, max(by.g, by.b)) > 0) return;
        }
        uint2 pix = uint2(px, py);
        float seen = depthTex.read(pix).r;
        if (abs(seen - depth) > 0.01 * depth + 0.004) return;
        // And the surface the pixel shows faces the way this one does. A
        // depth alone let light landing on the floor under a glass slab,
        // just behind its face, onto the face's lowest pixels as sparkles
        // (the user on the glass pane test, 2026-12-12: "what are the weird
        // artifacts at the bottom of the pane").
        float4 shown = normalTex.read(pix);
        if (dot(shown.xyz, shown.xyz) > 0.01 && abs(dot(normalize(shown.xyz), nf)) < 0.5) return;
        float dist = length(rel);
        // The patch of surface the pixel covers, tilted away from the eye.
        float side = 2 * depth * th / H;
        float cosv = max(abs(dot(nf, rel / dist)), 0.1);
        float area = side * side * (depth / dist) / cosv;
        float3 E = flux / area * (1 - metal) / PI * exp(-u.air.x * dist);
        float m = max(E.r, max(E.g, E.b));
        if (m > 200) E *= 200 / m;
        uint idx = (pix.y * uint(W) + pix.x) * 3;
        float dither = rnd(rng);
        atomic_fetch_add_explicit(&gathered[idx], uint(E.r * 4096.0 + dither), memory_order_relaxed);
        atomic_fetch_add_explicit(&gathered[idx + 1], uint(E.g * 4096.0 + dither), memory_order_relaxed);
        atomic_fetch_add_explicit(&gathered[idx + 2], uint(E.b * 4096.0 + dither), memory_order_relaxed);
        return;
    }
}

/// The gathered photons as light per pixel, before smoothing.
kernel void resolveCaustics(device const uint *gathered [[buffer(0)]],
                            texture2d<float, access::write> out [[texture(0)]],
                            uint2 gid [[thread_position_in_grid]]) {
    uint W = out.get_width(), H = out.get_height();
    if (gid.x >= W || gid.y >= H) return;
    uint idx = (gid.y * W + gid.x) * 3;
    out.write(float4(float(gathered[idx]), float(gathered[idx + 1]), float(gathered[idx + 2]), 0) / 4096.0, gid);
}

// MARK: Smoothing the bounced light

/// One pass of an edge-aware a-trous filter over the bounced light: a 5 by
/// 5 B3 spline, its taps `step` pixels apart, each weighed down where the
/// surface under it faces another way or stands at another depth, so light
/// is spread along a surface and never across an edge. The guide is every
/// sample's first surface averaged (facing in rgb, depth in alpha): an edge
/// pixel's lies between its surfaces', so it is smoothed only with pixels
/// of much the same mix and its outline stays as soft as it was traced.
kernel void atrous(texture2d<float, access::read> src [[texture(0)]],
                   texture2d<float, access::write> dst [[texture(1)]],
                   texture2d<float, access::read> normals [[texture(2)]],
                   texture2d<float, access::read> depths [[texture(3)]],
                   constant int &step [[buffer(0)]],
                   uint2 gid [[thread_position_in_grid]]) {
    uint W = src.get_width(), H = src.get_height();
    if (gid.x >= W || gid.y >= H) return;
    float4 g0 = normals.read(gid);
    float3 c0 = src.read(gid).rgb;
    if (dot(g0.xyz, g0.xyz) < 0.01) { dst.write(float4(c0, 1), gid); return; }
    float3 n0 = normalize(g0.xyz);
    float z0 = g0.w;
    const float k[3] = { 0.375, 0.25, 0.0625 };
    float3 sum = float3(0);
    float wsum = 0;
    float zTol = 0.006 * z0 * float(step) + 1e-4;
    for (int dy = -2; dy <= 2; dy++) {
        for (int dx = -2; dx <= 2; dx++) {
            int2 q = int2(gid) + int2(dx, dy) * step;
            if (q.x < 0 || q.y < 0 || q.x >= int(W) || q.y >= int(H)) continue;
            uint2 uq = uint2(q);
            float4 g = normals.read(uq);
            float wn = dot(g.xyz, g.xyz) < 0.01 ? 0.0 : pow(max(dot(normalize(g.xyz), n0), 0.0), 64.0);
            float wz = exp(-abs(g.w - z0) / zTol);
            float w = k[abs(dx)] * k[abs(dy)] * wn * wz;
            sum += src.read(uq).rgb * w;
            wsum += w;
        }
    }
    dst.write(float4(wsum > 1e-6 ? sum / wsum : c0, 1), gid);
}

/// The bounced light, every pass's average of it as it came, divided by
/// its pixel's average surface colour: the light the surfaces there are
/// lit by, which is smoothed and then given its colours back
/// (`mergeBounced`), so where nothing is smoothed the pixel comes back
/// exactly as traced.
kernel void demodulate(texture2d<float, access::read_write> bounced [[texture(0)]],
                       texture2d<float, access::read> albedo [[texture(1)]],
                       uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= bounced.get_width() || gid.y >= bounced.get_height()) return;
    float3 a = max(albedo.read(gid).rgb, float3(1e-3));
    bounced.write(float4(bounced.read(gid).rgb / a, 1), gid);
}

/// A place's bounced light made ready to be smoothed only as far as its
/// samples disagree (`sharpAtrous`): how far each pixel's average may be off
/// goes in alpha, in the light's own terms, its surface's colour divided
/// out of it as it was out of the light.
kernel void bouncePrep(texture2d<float, access::read_write> bounced [[texture(0)]],
                       texture2d<float, access::read> albedo [[texture(1)]],
                       texture2d<float, access::read> moments [[texture(2)]],
                       constant float &samples [[buffer(0)]],
                       uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= bounced.get_width() || gid.y >= bounced.get_height()) return;
    float4 m = moments.read(gid);
    float a = max(dot(albedo.read(gid).rgb, float3(0.2126, 0.7152, 0.0722)), 1e-3);
    float var = max(m.w - m.z * m.z, 0.0) / max(samples, 1.0) / (a * a);
    bounced.write(float4(bounced.read(gid).rgb, var), gid);
}

/// The smoothed bounced light, given back its surfaces' colours, added to
/// the rest.
kernel void mergeBounced(texture2d<float, access::read_write> hdr [[texture(0)]],
                         texture2d<float, access::read> bounced [[texture(1)]],
                         texture2d<float, access::read> albedo [[texture(2)]],
                         uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= hdr.get_width() || gid.y >= hdr.get_height()) return;
    float4 c = hdr.read(gid);
    hdr.write(float4(c.rgb + bounced.read(gid).rgb * albedo.read(gid).rgb, c.a), gid);
}

// MARK: Smoothing the light kept sharp

/// The light kept sharp (what the eye's first surface is lit by, and what
/// its mirror-like bounces and the glass it looks through show) is traced
/// with a few samples a pixel and is grainy where they disagree: a glossy
/// floor's reflection of a studio's small bright boxes found by one sample
/// in twelve, a big light's gleam on a glossy wall, the view bent through
/// thick glass. Each pixel's samples say how far they disagree (`moments`:
/// the mean of their brightness and of its square), so the smoothing knows
/// what is noise and leaves what is not.
///
/// First, a pixel brighter than every one of its eight neighbours, by no
/// more than its own samples' spread, is brought down to the brightest of
/// them: a speck its few lucky samples made, not a
/// highlight (a highlight has neighbours, and a glint every sample found
/// does not spread). Then the variance of the pixel's mean is put in alpha
/// for `sharpAtrous`. Run again over all the light once the smoothed light
/// is added (judged by all of it's spread), it takes the specks the
/// smoothed light keeps where a surface is too thin to smooth along: a
/// studio mirrored in a chrome spoke.
kernel void sharpPrep(texture2d<float, access::read> src [[texture(0)]],
                      texture2d<float, access::write> dst [[texture(1)]],
                      texture2d<float, access::read> moments [[texture(2)]],
                      constant float2 &how [[buffer(0)]],
                      uint2 gid [[thread_position_in_grid]]) {
    uint W = src.get_width(), H = src.get_height();
    if (gid.x >= W || gid.y >= H) return;
    float3 c = src.read(gid).rgb;
    // how.x: the samples a pixel had; how.y: 1 to judge by all the light's
    // spread (the last look, `despeckle`), 0 by the light kept sharp.
    float samples = how.x;
    float4 mm = moments.read(gid);
    float2 m = how.y > 0.5 ? mm.zw : mm.xy;
    float var = max(m.y - m.x * m.x, 0.0) / max(samples, 1.0);
    // Every neighbour, whatever surface it is on: a speck on a chrome
    // spoke, a small pane or a glass edge has none on its own surface.
    const float3 Y = float3(0.2126, 0.7152, 0.0722);
    float l0 = dot(c, Y);
    float most = -1;
    for (int dy = -1; dy <= 1; dy++) {
        for (int dx = -1; dx <= 1; dx++) {
            if (dx == 0 && dy == 0) continue;
            int2 q = int2(gid) + int2(dx, dy);
            if (q.x < 0 || q.y < 0 || q.x >= int(W) || q.y >= int(H)) continue;
            most = max(most, dot(src.read(uint2(q)).rgb, Y));
        }
    }
    if (most >= 0 && l0 > most && l0 - most <= 3.0 * sqrt(var)) {
        // What was taken off is taken off its variance too: the speck was
        // the disagreement.
        float keep = max(most, 1e-6) / l0;
        c *= keep;
        var *= keep * keep;
    }
    dst.write(float4(c, var), gid);
}

/// One pass of an edge-aware a-trous filter over the light kept sharp: a 5
/// by 5 B3 spline, taps `step` pixels apart, each weighed down where the
/// surface under it faces another way, stands at another depth or has
/// another colour (so words, a picture's detail and a texture's grain keep
/// their edges), and where its brightness differs from the pixel's by more
/// than the pixels' samples disagree, `apart.x` times over (so an edge the samples agree on, a
/// reflection's outline or a shadow's, stays as sharp as it was traced).
/// In a place (`apart.y` 1) it is the 3 by 3 round each that are compared:
/// a single pixel's own luck told it apart from its neighbours, and what was
/// left of a lamplit wall was cloudy (against a long render, its error over
/// patches of 8 pixels fell from 4.3 levels to 1.8, 2026-12-24).
/// Alpha carries the variance, which every pass narrows.
kernel void sharpAtrous(texture2d<float, access::read> src [[texture(0)]],
                        texture2d<float, access::write> dst [[texture(1)]],
                        texture2d<float, access::read> normals [[texture(2)]],
                        texture2d<float, access::read> albedo [[texture(3)]],
                        texture2d<float, access::read> guide [[texture(4)]],
                        constant int &step [[buffer(0)]],
                        constant float2 &apart [[buffer(1)]],
                        uint2 gid [[thread_position_in_grid]]) {
    uint W = src.get_width(), H = src.get_height();
    if (gid.x >= W || gid.y >= H) return;
    float4 c0 = src.read(gid);
    float4 f0 = guide.read(gid);
    float4 g0 = float4(f0.xyz, normals.read(gid).w);
    if (dot(g0.xyz, g0.xyz) < 0.01) { dst.write(c0, gid); return; }
    float3 n0 = normalize(g0.xyz);
    float z0 = g0.w;
    float3 a0 = albedo.read(gid).rgb;
    const float3 Y = float3(0.2126, 0.7152, 0.0722);
    float l0 = dot(c0.rgb, Y);
    // The pixel's spread, blurred over its 3 by 3, which steadies it.
    float v = 0, vw = 0;
    for (int dy = -1; dy <= 1; dy++) {
        for (int dx = -1; dx <= 1; dx++) {
            int2 q = int2(gid) + int2(dx, dy);
            if (q.x < 0 || q.y < 0 || q.x >= int(W) || q.y >= int(H)) continue;
            float k = (dx == 0 ? 0.5 : 0.25) * (dy == 0 ? 0.5 : 0.25);
            v += src.read(uint2(q)).a * k;
            vw += k;
        }
    }
    float sigma = apart.x * sqrt(max(v / max(vw, 1e-6), 0.0)) + 1e-5;
    if (sigma <= 1e-5 + 1e-7) { dst.write(c0, gid); return; }
    const float k[3] = { 0.375, 0.25, 0.0625 };
    float3 sum = float3(0);
    float wsum = 0, varSum = 0;
    bool around = apart.y > 0.5;
    float zTol = 0.006 * z0 * float(step) + 1e-4;
    for (int dy = -2; dy <= 2; dy++) {
        for (int dx = -2; dx <= 2; dx++) {
            int2 q = int2(gid) + int2(dx, dy) * step;
            if (q.x < 0 || q.y < 0 || q.x >= int(W) || q.y >= int(H)) continue;
            uint2 uq = uint2(q);
            float4 fq = guide.read(uq);
            float4 g = float4(fq.xyz, normals.read(uq).w);
            if (dot(g.xyz, g.xyz) < 0.01) continue;
            float4 cq = src.read(uq);
            float wn = pow(max(dot(normalize(g.xyz), n0), 0.0), 64.0);
            float wz = exp(-abs(g.w - z0) / zTol);
            // Colours compared as a share of their brightness, as the eye
            // compares them: grit on a dark floor is a small difference
            // in linear light and a plain one to see.
            float3 aq = albedo.read(uq).rgb;
            float3 da = abs(aq - a0) / (aq + a0 + 0.02);
            // Through glass the colour behind jumps about and guides
            // nothing: the glass's own facing and depth do.
            float wa = mix(exp(-max(da.r, max(da.g, da.b)) / 0.03), 1.0, min(f0.w, fq.w));
            float off = abs(dot(cq.rgb, Y) - l0);
            if (around && (dx != 0 || dy != 0)) {
                float d = 0, n = 0;
                for (int j = -1; j <= 1; j++) {
                    for (int i = -1; i <= 1; i++) {
                        int2 a = int2(gid) + int2(i, j), b = q + int2(i, j);
                        if (min(min(a.x, a.y), min(b.x, b.y)) < 0 || max(a.x, b.x) >= int(W) || max(a.y, b.y) >= int(H)) continue;
                        d += dot(src.read(uint2(b)).rgb - src.read(uint2(a)).rgb, Y);
                        n += 1;
                    }
                }
                off = abs(d) / max(n, 1.0);
            }
            float wl = exp(-off / sigma);
            float w = k[abs(dx)] * k[abs(dy)] * wn * wz * wa * wl;
            sum += cq.rgb * w;
            varSum += cq.a * w * w;
            wsum += w;
        }
    }
    if (wsum <= 1e-6) { dst.write(c0, gid); return; }
    dst.write(float4(sum / wsum, varSum / (wsum * wsum)), gid);
}

/// The smoothed sharp light put back where it was traced, its alpha as the
/// trace left it.
kernel void sharpMerge(texture2d<float, access::read_write> hdr [[texture(0)]],
                       texture2d<float, access::read> smoothed [[texture(1)]],
                       uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= hdr.get_width() || gid.y >= hdr.get_height()) return;
    hdr.write(float4(smoothed.read(gid).rgb, hdr.read(gid).a), gid);
}

/// A place's edges made clean. A pixel that holds a share of two surfaces
/// is like neither of its neighbours, so the smoothing finds it nothing to
/// smooth with and it keeps its samples' luck: every wall's edge a dashed
/// line. But its samples say how much of it each surface fills (their
/// facings, depths and colours averaged, `guides`), so where a pair of
/// pixels either side of it mix, by one share, into just what it holds, and
/// it is noisy, it takes their smoothed light in that share.
kernel void mendEdges(texture2d<float, access::read> src [[texture(0)]],
                      texture2d<float, access::write> dst [[texture(1)]],
                      texture2d<float, access::read> normals [[texture(2)]],
                      texture2d<float, access::read> albedo [[texture(3)]],
                      texture2d<float, access::read> moments [[texture(4)]],
                      constant float &samples [[buffer(0)]],
                      uint2 gid [[thread_position_in_grid]]) {
    int W = int(src.get_width()), H = int(src.get_height());
    if (int(gid.x) >= W || int(gid.y) >= H) return;
    float4 c = src.read(gid);
    float4 g0 = normals.read(gid);
    float3 a0 = albedo.read(gid).rgb;
    const float3 Y = float3(0.2126, 0.7152, 0.0722);
    const int2 ways[4] = { int2(1, 0), int2(0, 1), int2(1, 1), int2(1, -1) };
    float4 m = moments.read(gid);
    float luck = sqrt(max(m.w - m.z * m.z, 0.0) / max(samples, 1.0));
    float best = 0.02, share = -1;
    uint2 one = gid, two = gid;
    for (int reach = 1; reach <= 2; reach++) {
        for (int w = 0; w < 4; w++) {
            int2 p = int2(gid) + ways[w] * reach, q = int2(gid) - ways[w] * reach;
            if (min(p.x, q.x) < 0 || min(p.y, q.y) < 0 || max(p.x, q.x) >= W || max(p.y, q.y) >= H) continue;
            float4 gp = normals.read(uint2(p)), gq = normals.read(uint2(q));
            float3 ap = albedo.read(uint2(p)).rgb, aq = albedo.read(uint2(q)).rgb;
            // How the two differ, each kind of difference counted alike.
            float apart = abs(gp.w - gq.w), near = max(min(gp.w, gq.w), 1e-3);
            float deep = apart > 0.03 * near ? 1.0 / apart : 0.0;
            float3 dn = gp.xyz - gq.xyz, da = (ap - aq) * 2.0;
            float span = dot(dn, dn) + dot(da, da) + (deep > 0 ? 1.0 : 0.0);
            if (span < 0.05) continue;
            float3 en = g0.xyz - gq.xyz, ea = (a0 - aq) * 2.0;
            float ez = (g0.w - gq.w) * deep, dz = (gp.w - gq.w) * deep;
            float t = (dot(en, dn) + dot(ea, da) + ez * dz) / span;
            if (t < 0.003 || t > 0.997) continue;
            float3 rn = en - dn * t, ra = ea - da * t;
            float rz = ez - dz * t;
            float off = (dot(rn, rn) + dot(ra, ra) + rz * rz) / span;
            // How far out that could put its light, against how far out its
            // samples may have.
            float gap = abs(dot(src.read(uint2(p)).rgb - src.read(uint2(q)).rgb, Y));
            if (sqrt(off) * gap > luck) continue;
            if (off < best) { best = off; share = t; one = uint2(p); two = uint2(q); }
        }
        if (share >= 0) break;
    }
    if (share < 0) { dst.write(c, gid); return; }
    float3 mixed = src.read(one).rgb * share + src.read(two).rgb * (1 - share);
    float spread = luck / max(m.z, 1e-6);
    float by = smoothstep(0.004, 0.02, spread);
    // Never past what the two sides hold: a gleam along an edge is its own.
    float lit = dot(c.rgb, Y), most = max(dot(src.read(one).rgb, Y), dot(src.read(two).rgb, Y));
    by *= 1 - smoothstep(1.5, 3.0, lit / max(most, 1e-6));
    dst.write(float4(mix(c.rgb, mixed, by), c.a), gid);
}

// MARK: The view through frosted glass

/// One way (`blur.xy`, a pixel step) of a Gaussian of `blur.z` pixels over
/// what the eye saw through frosted glass, taken only from pixels through
/// the same pane (`ids`), so one pane never blurs into the next. Its
/// weights are not divided out: the coverage in alpha is blurred with the
/// light, and `mergeFrost` divides one by the other.
kernel void frostBlur(texture2d<float, access::read> src [[texture(0)]],
                      texture2d<float, access::write> dst [[texture(1)]],
                      texture2d<float, access::read> ids [[texture(2)]],
                      constant float4 &blur [[buffer(0)]],
                      uint2 gid [[thread_position_in_grid]]) {
    int W = int(src.get_width()), H = int(src.get_height());
    if (int(gid.x) >= W || int(gid.y) >= H) return;
    float id0 = ids.read(gid).r;
    if (id0 < 0) { dst.write(float4(0), gid); return; }
    float sigma = max(blur.z, 0.5);
    int R = int(ceil(3 * sigma));
    int2 dir = int2(blur.xy);
    float4 sum = float4(0);
    for (int k = -R; k <= R; k++) {
        int2 q = int2(gid) + dir * k;
        if (q.x < 0 || q.y < 0 || q.x >= W || q.y >= H) continue;
        if (abs(ids.read(uint2(q)).r - id0) > 0.5) continue;
        sum += src.read(uint2(q)) * exp(-float(k * k) / (2 * sigma * sigma));
    }
    dst.write(sum, gid);
}

/// The blurred view through frosted glass, as much of it as this pixel's
/// samples went through the glass, added to the rest.
kernel void mergeFrost(texture2d<float, access::read_write> hdr [[texture(0)]],
                       texture2d<float, access::read> blurred [[texture(1)]],
                       texture2d<float, access::read> own [[texture(2)]],
                       uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= hdr.get_width() || gid.y >= hdr.get_height()) return;
    float a = own.read(gid).a;
    float4 b = blurred.read(gid);
    if (a <= 0 || b.a <= 1e-6) return;
    float4 c = hdr.read(gid);
    hdr.write(float4(c.rgb + b.rgb / b.a * a, c.a), gid);
}

// MARK: 4. Bloom source and the finished picture

kernel void bright(texture2d<float, access::read> hdr [[texture(0)]],
                   texture2d<float, access::write> out [[texture(1)]],
                   constant Uniforms &u [[buffer(0)]],
                   uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= out.get_width() || gid.y >= out.get_height()) return;
    float3 c = float3(0);
    uint W = hdr.get_width(), H = hdr.get_height();
    for (uint y = 0; y < 4; y++) for (uint x = 0; x < 4; x++) {
        uint2 q = min(gid * 4 + uint2(x, y), uint2(W - 1, H - 1));
        float3 v = hdr.read(q).rgb * u.lens.z;
        float m = max(v.r, max(v.g, v.b));
        c += v * (max(m - 0.9, 0.0) / max(m, 1e-4));
    }
    out.write(float4(c / 16.0, 1), gid);
}

inline float3 aces(float3 x) {
    const float a = 2.51, b = 0.03, c = 2.43, d = 0.59, e = 0.14;
    return clamp((x * (a * x + b)) / (x * (c * x + d) + e), 0.0, 1.0);
}
/// Colours as they are, the brightest held in and paled as they pass white
/// (Khronos PBR Neutral).
inline float3 neutralLook(float3 c) {
    float low = min(c.r, min(c.g, c.b));
    c -= low < 0.08 ? low - 6.25 * low * low : 0.04;
    float peak = max(c.r, max(c.g, c.b));
    const float start = 0.76;
    if (peak < start) return max(c, 0.0);
    float d = 1 - start, now = 1 - d * d / (peak + d - start);
    c *= now / peak;
    return clamp(mix(float3(now), c, 1 / (0.15 * (peak - now) + 1)), 0.0, 1.0);
}
/// Film's curve: ten stops under middle grey to six and a half over it, the
/// colours let run into each other as they brighten, so a window burns out
/// pale and never into a flat patch of colour (AgX, Sobotka; the fit is
/// Wrensch's). Gives linear light back.
inline float3 filmicLook(float3 c) {
    const float3x3 into = float3x3(float3(0.842479062253094, 0.0423282422610123, 0.0423756549057051),
                                   float3(0.0784335999999992, 0.878468636469772, 0.0784336),
                                   float3(0.0792237451477643, 0.0791661274605434, 0.879142973793104));
    const float3x3 back = float3x3(float3(1.19687900512017, -0.0528968517574562, -0.0529716355144438),
                                   float3(-0.0980208811401368, 1.15190312990417, -0.0980434501171241),
                                   float3(-0.0990297440797205, -0.0989611768448433, 1.15107367264116));
    float3 x = clamp((log2(max(into * c, 1e-10)) + 12.47393) / 16.5, 0.0, 1.0);
    float3 x2 = x * x, x4 = x2 * x2;
    x = 15.5 * x4 * x2 - 40.14 * x4 * x + 31.96 * x4 - 6.868 * x2 * x + 0.4298 * x2 + 0.1191 * x - 0.00232;
    // A print's contrast and colour over the flat negative.
    float l = dot(x, float3(0.2126, 0.7152, 0.0722));
    x = pow(max(x, 0.0), float3(1.18)) * 1.03;
    x = l + (x - l) * 1.18;
    return pow(clamp(back * x, 0.0, 1.0), float3(2.2));
}
inline float3 toSRGB(float3 c) {
    return select(1.055 * pow(c, float3(1.0 / 2.4)) - 0.055, c * 12.92, c <= 0.0031308);
}

kernel void compose(texture2d<float, access::read> hdr [[texture(0)]],
                    texture2d<float, access::read> depthTex [[texture(1)]],
                    texture2d<float> bloomA [[texture(2)]],
                    texture2d<float> bloomB [[texture(3)]],
                    texture2d<float, access::write> out [[texture(4)]],
                    texture2d<float, access::read> shone [[texture(5)]],
                    constant Uniforms &u [[buffer(0)]],
                    constant MoteOut *motes [[buffer(1)]],
                    constant uint *moteCount [[buffer(2)]],
                    constant LensLight *lens [[buffer(3)]],
                    constant uint &lampCount [[buffer(4)]],
                    uint2 gid [[thread_position_in_grid]]) {
    uint W = u.counts.z, H = u.counts.w;
    if (gid.x >= W || gid.y >= H) return;
    float3 c = hdr.read(gid).rgb;
    float depth = depthTex.read(gid).r;
    float2 px = float2(gid) + 0.5;
    uint mc = min(moteCount[0], u.extra.x);
    for (uint i = 0; i < mc; i++) {
        float4 s = motes[i].screen;
        float2 dv = px - s.xy;
        float rr = s.z + 1.0;
        if (abs(dv.x) > rr || abs(dv.y) > rr) continue;
        if (s.w > depth + 0.01) continue;
        float dist = length(dv);
        // A speck is a soft blur; only a big out-of-focus one near the lens
        // opens into a disc, and that disc has a soft edge, not a rim.
        float w = s.z < 3.0 ? exp(-dist * dist / (2 * max(s.z * s.z * 0.3, 0.3)))
                            : smoothstep(s.z + 1.5, s.z - 1.5, dist) * 0.85;
        c += motes[i].color.rgb * w;
    }
    c *= u.lens.z;
    // The displays the eye meets, at their pictures' own colours, once per
    // pixel; after the bloom was gathered, so a white window does not
    // smear its undone curve across the dark beside it.
    float3 sh = shone.read(gid).rgb;
    if (max(sh.r, max(sh.g, sh.b)) > 0) c += ownColours(sh * u.lens.z, 1.0);
    constexpr sampler bs(filter::linear, address::clamp_to_edge);
    float2 uv = px / float2(W, H);
    float3 bloom = bloomA.sample(bs, uv).rgb * 0.55 + bloomB.sample(bs, uv).rgb * 0.75;
    c += bloom * u.lens.x * 1.6;
    if (u.lens.y > 0) {
        float2 centre = float2(W, H) * 0.5;
        for (uint i = 0; i < u.counts.y + lampCount; i++) {
            float4 s = lens[i].screen;
            if (s.z <= 0.001) continue;
            float k = s.z * s.w * u.lens.y;
            float3 tint = lens[i].color.rgb;
            // A headlamp's beam straight down the lens is a small light seen
            // at full strength: a broad glare and a soft streak, where a
            // bulb in the set is a point with a hairline.
            bool beam = lens[i].color.w > 0.5;
            float ghosts = beam ? 5.5 : 1.0;
            float2 lp = s.xy;
            float2 v = centre - lp;
            const float at[5] = { 0.42, 0.78, 1.22, 1.55, 2.05 };
            const float sz[5] = { 0.018, 0.045, 0.028, 0.075, 0.04 };
            const float3 hue[5] = { float3(1.0, 0.75, 0.45), float3(0.45, 0.75, 1.0), float3(0.75, 1.0, 0.6),
                                    float3(0.9, 0.55, 1.0), float3(1.0, 0.9, 0.7) };
            for (int g = 0; g < 5; g++) {
                float2 gp = lp + v * at[g];
                float r = sz[g] * float(H);
                float dist = length(px - gp);
                float ring = smoothstep(r, r * 0.82, dist) * (0.35 + 0.65 * smoothstep(r * 0.3, r, dist));
                c += tint * hue[g] * ring * 0.045 * ghosts * k;
            }
            float dl = length(px - lp);
            c += tint * exp(-dl / (0.012 * float(H))) * 0.9 * k;
            c += tint * exp(-dl / (0.08 * float(H))) * 0.12 * k;
            if (beam) c += tint * exp(-dl / (0.16 * float(H))) * 0.22 * k;
            float thin = beam ? max(0.0042 * float(H), 1.6) : 1.6;
            float streak = exp(-abs(px.y - lp.y) / thin) * exp(-abs(px.x - lp.x) / (0.28 * float(W)));
            c += float3(0.65, 0.8, 1.0) * streak * (beam ? 0.75 : 0.22) * k;
        }
    }
    // A lens's corners fall off (cos^4 of the angle off its axis, eased in
    // by how much the scene asks for).
    float vig = as_type<float>(u.extra.z);
    if (vig > 0) {
        float2 off = (uv - 0.5) * float2(u.camF.w, 1) * 2 * u.camPos.w;
        float c2 = 1 / (1 + dot(off, off));
        c *= mix(1.0, c2 * c2, vig);
    }
    float3 sc = toSRGB(u.photo.w < 0.5 ? aces(c)
                       : u.photo.w < 1.5 ? neutralLook(c * u.photo.rgb) : filmicLook(c * u.photo.rgb));
    // A fine grain, strongest in the mid tones as film's is, fresh each frame.
    float grain = as_type<float>(u.extra.w);
    if (grain > 0) {
        float l = dot(sc, float3(0.2126, 0.7152, 0.0722));
        Rng g; g.s = pcg(gid.x * 7919u + gid.y * 104729u + u.quality.w * 2654435761u);
        float n = rnd(g) + rnd(g) - 1;
        sc = saturate(sc + n * grain * 0.06 * (0.35 + 2.6 * l * (1 - l)));
    }
    out.write(float4(sc, 1), gid);
}

/// A picture worked at twice its size brought down to it: each four pixels'
/// light averaged, as light and not as the numbers it is written in.
kernel void halve(texture2d<float, access::read> src [[texture(0)]],
                  texture2d<float, access::write> dst [[texture(1)]],
                  uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    float3 sum = float3(0);
    for (uint i = 0; i < 4; i++) {
        float3 c = src.read(gid * 2 + uint2(i & 1, i >> 1)).rgb;
        sum += select(pow((c + 0.055) / 1.055, 2.4), c / 12.92, c <= 0.04045);
    }
    dst.write(float4(toSRGB(sum * 0.25), 1), gid);
}
"""#

    /// Places each mesh in the room on the graphics chip, every frame it
    /// moves: its triangles turned, scaled and moved by where its solid
    /// stands, written out as the corners the acceleration structure is
    /// built from and the triangles the trace reads (`MeshTri`).
    static let placeSource = #"""
#include <metal_stdlib>
using namespace metal;
struct LocalTri { float4 p0, p1, p2, n0, n1, n2, uv01, uv2; };   // uv2.z surface index
struct MeshTri { float4 n0, n1, n2, uv01, uv2, rect, color, mat; };
struct Place { float4 r0, r1, r2, pos; uint4 info; };              // pos.w scale · info: count, first, surface base, surfaces

kernel void placeMeshes(constant LocalTri *local [[buffer(0)]],
                        device packed_float3 *corners [[buffer(1)]],
                        device MeshTri *tris [[buffer(2)]],
                        constant Place &place [[buffer(3)]],
                        constant float4 *surfaces [[buffer(4)]],
                        uint id [[thread_position_in_grid]]) {
    if (id >= place.info.x) return;
    constant LocalTri &t = local[id];
    float s = place.pos.w;
    // The rows turn a solid's own axes into the world's.
    auto turn = [&](float3 v) { return float3(dot(place.r0.xyz, v), dot(place.r1.xyz, v), dot(place.r2.xyz, v)); };
    float3 a = turn(t.p0.xyz * s) + place.pos.xyz;
    float3 b = turn(t.p1.xyz * s) + place.pos.xyz;
    float3 c = turn(t.p2.xyz * s) + place.pos.xyz;
    uint out = place.info.y + id;
    corners[out * 3] = packed_float3(a);
    corners[out * 3 + 1] = packed_float3(b);
    corners[out * 3 + 2] = packed_float3(c);
    float3 f = cross(b - a, c - a);
    float fl = length(f);
    f = fl > 0 ? f / fl : float3(0, 0, 1);
    // As long as the gap a ray leaving it starts at (`gap` in the trace).
    f *= clamp(0.1 * max(length(b - a), max(length(c - b), length(a - c))), 2e-5, 1e-3);
    uint si = min(uint(t.uv2.z), max(place.info.w, 1u) - 1u) + place.info.z;
    MeshTri m;
    // A corner's facing longer than one by how far relief sank it, in the
    // mesh's units: scaled to the world's with the corner.
    auto facing = [&](float3 n) {
        float l = length(n);
        return l > 1.0 ? turn(n / l) * (1.0 + (l - 1.0) * s) : turn(n);
    };
    m.n0 = float4(facing(t.n0.xyz), f.x);
    m.n1 = float4(facing(t.n1.xyz), f.y);
    m.n2 = float4(facing(t.n2.xyz), f.z);
    m.uv01 = t.uv01;
    // z: the surface's real material, one past its entry (0: none).
    m.uv2 = float4(t.uv2.xy, surfaces[si * 4 + 3].x, surfaces[si * 4 + 3].y);   // w: a sheet on a face
    m.rect = surfaces[si * 4];
    m.color = surfaces[si * 4 + 1];
    m.mat = surfaces[si * 4 + 2];
    tris[out] = m;
}
"""#
}
