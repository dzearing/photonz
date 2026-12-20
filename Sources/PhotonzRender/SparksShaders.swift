/// Sparks drawn over the traced frame (`SparksEffect.swift`,
/// `LightTransport+Sparks.swift`), compiled with the trace's own source so
/// they meet the scene's solids the way light does (`passes`).
///
/// `placeSparks` finds where each streak is on screen, how wide it is there,
/// and what it is seen through where glass stands in front of it; and, over a
/// glossy floor, where its reflection is. They are then drawn as soft quads
/// added together, tested against how far each pixel's surface stands, into
/// two pictures: what is seen straight or through clear glass, and what is
/// seen through frosted glass, which is blurred with the rest of that view.
enum SparksShaders {
    static let source = #"""

struct SparkIn { float4 a, b, color, light; };   // from + radius · to + radius · rgb, trail (1) · light at each end
struct SparkOut { float4 a, b, ca, cb, seen; };  // x, y, sigma px, depth · same · rgb + trail · rgb · rgb seen through glass, mirrored (1)
struct SparkHow { uint4 count; float4 floor; float4 metal; };  // streaks, mirrored too · height, coat, roughness · F0 of its metal, half width

/// A place in the room on screen: pixels, and how far ahead of the eye.
inline float3 sparkSeen(float3 p, constant Uniforms &u) {
    float3 rel = p - u.camPos.xyz;
    float depth = dot(rel, u.camF.xyz);
    if (depth < 0.05) return float3(0);
    float aspect = u.camF.w, th = u.camPos.w;
    float2 n = float2(dot(rel, u.camR.xyz) / (depth * th * aspect), dot(rel, u.camU.xyz) / (depth * th));
    // Bent by the lens as the trace's own rays are (`lensRay`).
    if (u.optics.x != 0) {
        float2 to = n;
        for (int i = 0; i < 3; i++) {
            float2 q = n * float2(aspect, 1);
            n = to / max(1 - u.optics.x * 0.3 * dot(q, q) / (aspect * aspect + 1), 0.2);
        }
    }
    return float3((n.x + 1) * 0.5 * float(u.counts.z), (1 - n.y) * 0.5 * float(u.counts.w), depth);
}

/// How wide a soft dot `r` metres across is at `depth`, in pixels, and what is
/// left of its light once it is spread that wide (`flat`: along one way only).
inline float2 sparkSpread(float r, float depth, bool flat, constant Uniforms &u) {
    float H = float(u.counts.w);
    float core = r * 0.6 / (depth * u.camPos.w) * (H * 0.5);
    float blur = u.aperture.x > 0 ? 0.5 * u.camU.w * abs(depth - u.camR.w) / max(depth, 0.05) : 0.0;
    float sigma = sqrt(core * core + blur * blur + 0.2);
    float left = core / sigma;
    return float2(min(sigma, H * 0.06), flat ? left : left * left);
}

kernel void placeSparks(constant SparkIn *sparks [[buffer(0)]],
                        device SparkOut *out [[buffer(1)]],
                        constant SparkHow &how [[buffer(2)]],
                        constant Uniforms &u [[buffer(3)]],
                        constant Solid *solids [[buffer(4)]],
                        constant float4 *natures [[buffer(5)]],
                        Fields fields [[texture(6)]]
                        MESH_KERNEL,
                        uint id [[thread_position_in_grid]]) {
    uint n = how.count.x;
    if (id >= n * (how.count.y + 1)) return;
    bool mirrored = id >= n;
    constant SparkIn &s = sparks[mirrored ? id - n : id];
    SparkOut r;
    r.a = float4(0); r.b = float4(0); r.ca = float4(0); r.cb = float4(0); r.seen = float4(0);
    out[id] = r;
    bool trail = s.color.w > 0.5;
    float3 a = s.a.xyz, b = s.b.xyz;
    float ra = s.a.w, rb = s.b.w;
    float3 weight = float3(1);
    float3 cam = u.camPos.xyz;
    float3 middle = (a + b) * 0.5;
    if (mirrored) {
        float y = how.floor.x;
        if (cam.y <= y + 0.02 || middle.y < y) return;
        float above = max(middle.y - y, 0.0);
        a.y = 2 * y - a.y; b.y = 2 * y - b.y;
        float3 d = normalize((a + b) * 0.5 - cam);
        // Where on the floor it is met, and how much the floor mirrors there.
        float t = (y - cam.y) / min(d.y, -1e-4);
        float3 q = cam + d * t;
        float f = pow(1 - min(abs(d.y), 1.0), 5.0);
        weight = how.floor.y * (0.04 + 0.96 * f) + (1 - how.floor.y) * (how.metal.rgb + (1 - how.metal.rgb) * f);
        // Spread as rough as the floor is, more the further it is above it.
        float alpha = how.floor.z * how.floor.z;
        ra = sqrt(ra * ra + pow(alpha * above * 1.2, 2.0)); rb = sqrt(rb * rb + pow(alpha * above * 1.2, 2.0));
        float keepA = s.a.w / max(ra, 1e-6);
        weight *= trail ? keepA : keepA * keepA;
        float3 up = middle - (q + float3(0, 2e-3, 0));
        float dist = length(up);
        weight *= passes(q + float3(0, 2e-3, 0), up / max(dist, 1e-5), dist, solids, u.counts.x, fields, true, natures MESH_ARGS);
        if (max(weight.r, max(weight.g, weight.b)) < 1e-4) return;
    }
    float3 pa = sparkSeen(a, u), pb = sparkSeen(b, u);
    if (pa.z <= 0 || pb.z <= 0) return;
    float2 wa = sparkSpread(ra, pa.z, trail, u), wb = sparkSpread(rb, pb.z, trail, u);
    float haze = exp(-u.air.x * length(middle - cam));
    // What it is seen through, where glass is nearer than it is.
    float3 to = middle - cam;
    float far = length(to);
    float3 seen = mirrored ? float3(0)
        : passes(cam, to / max(far, 1e-5), max(far - 2 * EPS, 0.0), solids, u.counts.x, fields, true, natures MESH_ARGS);
    r.a = float4(pa.xy, wa.x, pa.z);
    r.b = float4(pb.xy, wb.x, pb.z);
    r.ca = float4(s.color.rgb * weight * (s.light.x * wa.y * haze), trail ? 1 : 0);
    r.cb = float4(s.color.rgb * weight * (s.light.y * wb.y * haze), 0);
    r.seen = float4(seen, mirrored ? 1 : 0);
    out[id] = r;
}

struct SparkVertex {
    float4 position [[position]];
    uint id [[flat]];
};

vertex SparkVertex sparkVertex(uint v [[vertex_id]], uint id [[instance_id]],
                               constant SparkOut *sparks [[buffer(0)]],
                               constant Uniforms &u [[buffer(1)]]) {
    constant SparkOut &s = sparks[id];
    SparkVertex o;
    o.id = id;
    if (s.a.z <= 0) { o.position = float4(-2, -2, 0, 1); return o; }
    float reach = max(s.a.z, s.b.z) * 3.2 + 1;
    float2 ab = s.b.xy - s.a.xy;
    float len = length(ab);
    float2 along = len > 1e-3 ? ab / len : float2(1, 0), across = float2(-along.y, along.x);
    const float2 corner[4] = { float2(0, -1), float2(1, -1), float2(0, 1), float2(1, 1) };
    float2 c = corner[v];
    float2 p = s.a.xy + along * (c.x * len + (c.x * 2 - 1) * reach) + across * (c.y * reach);
    o.position = float4(p.x / float(u.counts.z) * 2 - 1, 1 - p.y / float(u.counts.w) * 2, 0, 1);
    return o;
}

struct SparkPixel { float4 straight [[color(0)]]; float4 frosted [[color(1)]]; };

/// A soft step, whose halves meet with no seam.
inline float sparkStep(float x) { return 0.5 + 0.5 * tanh(clamp(x, -8.0, 8.0) * 1.2); }

fragment SparkPixel sparkFragment(SparkVertex in [[stage_in]],
                                  constant SparkOut *sparks [[buffer(0)]],
                                  constant Uniforms &u [[buffer(1)]],
                                  constant SparkHow &how [[buffer(2)]],
                                  texture2d<float, access::read> depthTex [[texture(0)]],
                                  texture2d<float, access::read> guide [[texture(1)]],
                                  texture2d<float, access::read> frost [[texture(2)]],
                                  texture2d<float, access::read> normals [[texture(3)]]) {
    constant SparkOut &s = sparks[in.id];
    float2 px = in.position.xy;
    uint2 at = min(uint2(px), uint2(u.counts.z - 1, u.counts.w - 1));
    float2 ab = s.b.xy - s.a.xy, d = px - s.a.xy;
    float len = length(ab);
    float2 along = len > 1e-3 ? ab / len : float2(1, 0);
    float t = dot(d, along), f = len > 1e-3 ? clamp(t / len, 0.0, 1.0) : 0.0;
    float sigma = mix(s.a.z, s.b.z, f);
    float off = dot(d, float2(-along.y, along.x));
    float g = exp(-off * off / (2 * sigma * sigma));
    float k = 1 / (1.41421356 * sigma);
    if (s.ca.w > 0.5) {
        // A length of a trail: each runs on into the next with no seam.
        g *= sparkStep(t * k) - sparkStep((t - len) * k);
    } else if (len > 0.01) {
        // A spark smeared by the shutter: as bright as it is at rest only
        // where it hardly moves.
        g *= (sparkStep(t * k) - sparkStep((t - len) * k)) / (2 * sparkStep(0.5 * len * k) - 1) * rsqrt(1 + len / (2.5 * sigma));
    } else {
        g *= exp(-t * t / (2 * sigma * sigma));
    }
    SparkPixel out; out.straight = float4(0); out.frosted = float4(0);
    if (g < 1e-4) return out;
    float3 c = mix(s.ca.rgb, s.cb.rgb, f);
    // White hot at its heart.
    float hot = max(c.r, max(c.g, c.b));
    c = c * g + float3(hot * 0.35 * g * g * g * g);
    float depth = 1 / mix(1 / s.a.w, 1 / s.b.w, f);
    float there = depthTex.read(at).r;
    if (s.seen.w > 0.5) {
        // Its reflection, only on the floor itself.
        float2 ndc = float2(px.x / float(u.counts.z) * 2 - 1, 1 - px.y / float(u.counts.w) * 2);
        float3 ray = u.camF.xyz + u.camR.xyz * (ndc.x * u.camPos.w * u.camF.w) + u.camU.xyz * (ndc.y * u.camPos.w);
        float y = u.camPos.y + ray.y * there;
        float3 n = normals.read(at).xyz;
        float flat = smoothstep(0.85, 0.97, n.y / max(length(n), 1e-4));
        out.straight.rgb = c * flat * smoothstep(0.03, 0.012, abs(y - how.floor.x));
        return out;
    }
    float lum = dot(c, float3(0.2126, 0.7152, 0.0722));
    if (depth <= there + 0.004) {
        out.straight = float4(c, lum);
        out.frosted.a = lum * depth;
        return out;
    }
    // Behind what the pixel shows: hidden, but where that is glass.
    float frosted = frost.read(at).a, clear = max(guide.read(at).a - frosted, 0.0);
    out.straight.rgb = c * s.seen.rgb * clear;
    out.frosted.rgb = c * s.seen.rgb * frosted;
    return out;
}

/// What was seen through frosted glass, put with the rest of that view
/// before it is blurred.
kernel void frostSparks(texture2d<float, access::read_write> frost [[texture(0)]],
                        texture2d<float, access::read> sparks [[texture(1)]],
                        uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= frost.get_width() || gid.y >= frost.get_height()) return;
    float3 add = sparks.read(gid).rgb;
    if (max(add.r, max(add.g, add.b)) <= 0) return;
    float4 f = frost.read(gid);
    frost.write(float4(f.rgb + add, f.a), gid);
}

/// The rest added to the smoothed frame, ahead of the bloom; and how far off
/// what shines there is, for a depth of field laid on afterwards.
kernel void addSparks(texture2d<float, access::read_write> hdr [[texture(0)]],
                      texture2d<float, access::read_write> depth [[texture(1)]],
                      texture2d<float, access::read> straight [[texture(2)]],
                      texture2d<float, access::read> frosted [[texture(3)]],
                      uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= hdr.get_width() || gid.y >= hdr.get_height()) return;
    float4 add = straight.read(gid);
    if (max(add.r, max(add.g, add.b)) <= 0) return;
    float4 c = hdr.read(gid);
    hdr.write(float4(c.rgb + add.rgb, c.a), gid);
    if (add.a > 0.05 && add.a > dot(c.rgb, float3(0.2126, 0.7152, 0.0722)))
        depth.write(float4(min(depth.read(gid).r, frosted.read(gid).a / add.a)), gid);
}
"""#
}
