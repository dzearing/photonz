import Foundation
import Metal
import PhotonzCore
import SceneKit

// MARK: - A pattern made by code, on the graphics chip
//
// The one Metal copy of every pattern a material can carry (`MaterialPattern`
// in PhotonzCore): the real-light renderer compiles it into its trace
// (`LightTransportShaders`, `natureAt`) and the modelling view's Textured mode
// into its surface (`ModelerViewport`), so a board, tile or ring lies in the
// same place in both. Nothing here is a stored picture: each pattern is noise,
// cells, bands or rings worked out where the light lands.
//
// A pattern is solid. It is a function of a point in the pattern's own
// measure (`MaterialPlacement.patternPoint`): x features along its run, y
// across it, z out of the surface it was set on. A surface shows the slice of
// it that it passes through, so a corner, a cylinder or a curved blend carries
// it round with no seam.

enum MaterialPatternShader {

    /// What a pattern's kind is called on the chip: 0 is none.
    static func code(_ kind: MaterialPattern.Kind?) -> Float {
        switch kind {
        case nil: 0
        case .noise: 1
        case .cells: 2
        case .stripes: 3
        case .rings: 4
        case .photo: 5
        }
    }

    /// How many `float4`s a pattern takes (`entries`).
    static let stride = 8

    /// Where a photo pattern's tiles are in the texture the shader is
    /// handed, and what it fades to (`PreparedPhoto`).
    struct PhotoPlace {
        var colour: SIMD4<Float>
        var relief: SIMD4<Float>
        var mean: SIMD3<Float>
        var width: Int
        var aspect: Double

        /// A prepared photo bound as its own texture.
        init(_ photo: PreparedPhoto) {
            self.init(photo, at: SIMD4(0, 0, 1, 1))
        }

        /// A prepared photo packed into an atlas at `at`.
        init(_ photo: PreparedPhoto, at: SIMD4<Float>) {
            colour = PreparedPhoto.within(photo.colourRect, at: at)
            relief = PreparedPhoto.within(photo.reliefRect, at: at)
            mean = photo.mean
            width = photo.width
            aspect = photo.aspect
        }
    }

    /// The pattern's frame and numbers as the entries a shader reads
    /// (`patternOn` in `source`): colour and kind; size, contrast, sharpness
    /// and warp; stretch, polish (-1 the material's own), relief and seed;
    /// its run; its across; and where it starts along each. `scale` is how
    /// many world metres one metre of the model is drawn at, and `middle`
    /// where the frame the shader measures from sits in the model, so a
    /// pattern set in the model's metres lies the same however big the model
    /// is drawn. All zero for none.
    ///
    /// A photo pattern carries its average colour in place of a colour, its
    /// tile's height over width and pixels across beside its size, and where
    /// its colour and relief tiles are in the texture (`photo`); with no
    /// photo found it is none.
    static func entries(_ pattern: MaterialPattern?, placement: MaterialPlacement?, scale: Double = 1,
                        middle: Vec3 = .zero, photo: PhotoPlace? = nil) -> [SIMD4<Float>] {
        guard let p = pattern?.bounded, scale > 0, scale.isFinite, p.kind != .photo || photo != nil else {
            return Array(repeating: .zero, count: stride)
        }
        let place = (placement ?? MaterialPlacement()).bounded
        let axes = place.axes(facing: nil)
        let c = LightTransport.linear(LitMaterial(colorHex: p.colorHex).rgb)
        // The model's point at the shader's q is q / scale + middle, so its
        // distance along an axis a, less the shift, is
        // (q.a - (shift - middle.a) * scale) / scale.
        let start = SIMD4(Float((place.shiftAlong - middle.dot(axes.along)) * scale),
                          Float((place.shiftAcross - middle.dot(axes.across)) * scale),
                          Float(-middle.dot(axes.facing) * scale), 0)
        if p.kind == .photo, let photo {
            return [
                SIMD4(photo.mean.x, photo.mean.y, photo.mean.z, code(p.kind)),
                SIMD4(Float(p.size * scale), Float(p.contrast), Float(photo.aspect), Float(photo.width)),
                SIMD4(1, Float(p.roughness ?? -1), Float(p.relief * scale), Float(p.seed)),
                LightTransport.v4(axes.along), LightTransport.v4(axes.across), start,
                photo.colour, photo.relief,
            ]
        }
        return [
            SIMD4(c.x, c.y, c.z, code(p.kind)),
            SIMD4(Float(p.size * scale), Float(p.contrast), Float(p.sharpness), Float(p.warp)),
            SIMD4(Float(p.stretch), Float(p.roughness ?? -1), Float(p.relief * scale), Float(p.seed)),
            LightTransport.v4(axes.along), LightTransport.v4(axes.across), start,
            .zero, .zero,
        ]
    }

    /// A 1 by 1 texture for a shader that reads a photo where none is laid.
    static func blank(_ device: MTLDevice) -> MTLTexture? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1,
                                                            mipmapped: false)
        desc.usage = .shaderRead
        return device.makeTexture(descriptor: desc)
    }

    /// The device SceneKit's photo textures are made on: the Mac's own
    /// graphics chip, the one every view and offscreen renderer here draws
    /// with.
    nonisolated(unsafe) static let device = MTLCreateSystemDefaultDevice()

    /// Sets the pattern's entries and its photo texture as a SceneKit
    /// material's shader arguments (`argumentNames`), and returns the names.
    @discardableResult
    static func bind(_ laid: MaterialPattern, placement: MaterialPlacement, on material: SCNMaterial) -> [String] {
        var photo: PhotoPlace?
        var texture: MTLTexture?
        if laid.kind == .photo, let path = laid.bounded.photo, let device,
           let prepared = PhotoMaterialLibrary.shared.prepared(path) {
            photo = PhotoPlace(prepared)
            texture = PhotoMaterialLibrary.shared.texture(path, device: device)
        }
        let entries = entries(laid, placement: placement, photo: texture == nil ? nil : photo)
        for (i, e) in entries.enumerated() {
            material.setValue(NSValue(scnVector4: SCNVector4(e.x, e.y, e.z, e.w)), forKey: "photonzPattern\(i)")
        }
        if let tex = texture ?? device.flatMap(blankTexture) {
            material.setValue(SCNMaterialProperty(contents: tex), forKey: photoArgument)
        }
        return (0..<entries.count).map { "photonzPattern\($0)" }
    }

    nonisolated(unsafe) private static var blankMade: MTLTexture?
    private static func blankTexture(_ device: MTLDevice) -> MTLTexture? {
        if let made = blankMade, made.device === device { return made }
        blankMade = blank(device)
        return blankMade
    }

    /// The name a SceneKit surface reads a photo's sheet by.
    static let photoArgument = "photonzPhoto"

    /// The arguments a SceneKit surface modifier declares for a pattern.
    static func argumentLines(_ names: [String]) -> String {
        names.map { "float4 \($0);" }.joined(separator: "\n") + "\ntexture2d<float> \(photoArgument);"
    }

    /// Lays `pattern` on a SceneKit material the canvas draws a model with
    /// (nil takes off one laid before): the pattern's code in its surface,
    /// measured from the model's own frame, as the modelling view's Textured
    /// mode lays it. A material with modifiers of its own is left alone.
    static func lay(_ pattern: (MaterialPattern, MaterialPlacement)?, on material: SCNMaterial) {
        let ours = material.value(forKey: layKey) as? Bool == true
        guard let (laid, place) = pattern else {
            if ours {
                material.shaderModifiers = nil
                material.setValue(false, forKey: layKey)
            }
            return
        }
        guard ours || material.shaderModifiers == nil else { return }
        let names = bind(laid, placement: place, on: material)
        material.shaderModifiers = [
            .geometry: """
            #pragma varyings
            float3 photonzModelPosition;
            float3 photonzModelNormal;
            #pragma body
            out.photonzModelPosition = _geometry.position.xyz;
            out.photonzModelNormal = _geometry.normal;
            """,
            .surface: source + "\n#pragma arguments\n" + argumentLines(names)
                + "\n#pragma body\n" + surfaceBody(names),
        ]
        material.setValue(true, forKey: layKey)
    }

    static let layKey = "photonzPatternLaid"

    /// The lines of a surface modifier that lay the pattern named by the
    /// arguments `names` over `_surface`, reading the model-frame position
    /// and normal the geometry modifier carried.
    static func surfaceBody(_ names: [String]) -> String {
        """
        {
            float3 photonzBase = _surface.diffuse.rgb;
            float photonzRough = _surface.roughness;
            float3 photonzN = normalize(in.photonzModelNormal);
            float photonzPx = max(length(dfdx(in.photonzModelPosition)), length(dfdy(in.photonzModelPosition)));
            float3 photonzTilt = patternOn(\(names.joined(separator: ", ")), \(photoArgument), in.photonzModelPosition,
                                           photonzN, photonzPx, photonzBase, photonzRough, 1.0);
            _surface.diffuse.rgb = photonzBase;
            _surface.roughness = photonzRough;
            if (dot(photonzTilt, photonzTilt) > 0.0) {
                // Turned into the view, its length kept: a model drawn
                // scaled up (the canvas fits it to its layer) must not
                // steepen its relief by the same factor.
                float3 photonzNView = (scn_node.modelViewTransform * float4(photonzN, 0.0)).xyz;
                float photonzScale = max(length(photonzNView), 1e-6);
                float3 photonzTiltView = (scn_node.modelViewTransform * float4(photonzTilt, 0.0)).xyz / photonzScale;
                float photonzSide = dot(_surface.normal, photonzNView) < 0.0 ? -1.0 : 1.0;
                _surface.normal = normalize(_surface.normal - photonzTiltView * photonzSide);
            }
        }
        """
    }

    /// The Metal source: `patternAt` (how far a pattern is on, and how high
    /// it stands, at a point in its own measure) and `patternOn` (a surface's
    /// colour, polish and facing with a pattern laid on it), with the noise
    /// they are made from under their own names so the file they go into may
    /// have its own.
    static let source = #"""
// MARK: Patterns made by code (`MaterialPatternShader`)

inline float pzHash(float3 p) {
    p = fract(p * 0.3183099 + 0.1); p *= 17.0;
    return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}
inline float pzNoise(float3 x) {
    float3 i = floor(x); float3 f = fract(x); f = f * f * (3.0 - 2.0 * f);
    return mix(mix(mix(pzHash(i + float3(0,0,0)), pzHash(i + float3(1,0,0)), f.x),
                   mix(pzHash(i + float3(0,1,0)), pzHash(i + float3(1,1,0)), f.x), f.y),
               mix(mix(pzHash(i + float3(0,0,1)), pzHash(i + float3(1,0,1)), f.x),
                   mix(pzHash(i + float3(0,1,1)), pzHash(i + float3(1,1,1)), f.x), f.y), f.z);
}
/// Three octaves, 0 to 1 about a middle of a half.
inline float pzFbm(float3 p) {
    return pzNoise(p) * 0.5 + pzNoise(p * 2.03 + 17.0) * 0.3 + pzNoise(p * 4.07 + 31.0) * 0.2;
}

/// A pattern at `s` (features along its run, across it, out of the surface):
/// `.x` how far it is on, 0 to 1, toward its colour; `.y` how high it stands,
/// 0 (a joint, a groove) to 1.
inline float2 patternAt(int kind, float3 s, float sharp, float warp, float stretch, float seed) {
    float3 o = float3(seed * 7.31 + 3.1, seed * 3.17 + 5.3, seed * 5.53 + 1.7);
    float3 p = float3(s.x / max(stretch, 1.0), s.y, s.z);
    if (kind == 1) {
        // Noise: clouds of colour, pushed about by a coarser noise.
        float3 w = float3(pzFbm(p * 0.5 + o), pzFbm(p * 0.5 + o + 7.0), pzFbm(p * 0.5 + o + 13.0)) - 0.5;
        float n = pzFbm(p + o + w * warp * 2.5);
        float soft = mix(0.35, 0.02, sharp);
        return float2(smoothstep(0.5 - soft, 0.5 + soft, n), n);
    }
    if (kind == 2) {
        // Cells: pieces each their own shade, a joint between them. The
        // nearest two centres say which piece a point is in and how far the
        // border is.
        float3 q = p + o + (float3(pzFbm(p * 0.7 + o), pzFbm(p * 0.7 + o + 9.0), pzFbm(p * 0.7 + o + 21.0)) - 0.5) * warp;
        float3 c = floor(q);
        float d1 = 8.0, d2 = 8.0; float3 id = c;
        for (int k = -1; k <= 1; k++) for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
            float3 cell = c + float3(i, j, k);
            float3 at = cell + 0.15 + 0.7 * float3(pzHash(cell), pzHash(cell + 19.1), pzHash(cell + 37.7));
            float d = length(q - at);
            if (d < d1) { d2 = d1; d1 = d; id = cell; } else if (d < d2) { d2 = d; }
        }
        float edge = (d2 - d1) * 0.5;
        float joint = 1.0 - smoothstep(0.0, mix(0.12, 0.02, sharp), edge);
        float shade = pzHash(id + 51.3);
        return float2(saturate(shade * (1.0 - joint) + joint), 1.0 - joint);
    }
    if (kind == 3) {
        // Stripes: bands across the run, broken into lengths `stretch`
        // features long, staggered band to band, each its own shade.
        float band = floor(s.y);
        float t = s.y - band;
        float along = s.x / max(stretch, 1.0) + pzHash(float3(band, seed, 2.9));
        float piece = floor(along);
        float tl = along - piece;
        float shade = pzHash(float3(band + 0.5, piece + 0.5, seed + 4.1));
        float edge = min(min(t, 1.0 - t), stretch < 199.0 ? min(tl, 1.0 - tl) * stretch : 1.0);
        float joint = 1.0 - smoothstep(0.0, mix(0.08, 0.012, sharp), edge);
        // Within a piece, streaking along the run, as much as it wanders.
        float streak = pzFbm(float3(s.x * 0.15, s.y * 7.0, s.z * 7.0) + float3(band * 3.1, piece * 5.7, seed));
        float on = mix(shade, streak, 0.6 * warp);
        return float2(saturate(on * (1.0 - joint) + joint), 1.0 - joint);
    }
    if (kind == 4) {
        // Rings about the run, round a heart well off the piece, wavering:
        // long lines along a board, rings on its end. Each ring darkens
        // toward its end (the late wood) and starts light again.
        float3 wp = p + o;
        float wob = (pzFbm(wp * 0.12) - 0.5) * warp * 8.0 + (pzFbm(wp * 0.7 + 3.0) - 0.5) * warp * 1.2;
        float2 heart = float2(31.0 + 40.0 * pzHash(o), 17.0 + 40.0 * pzHash(o + 1.3));
        float r = length(s.yz + heart) + wob;
        float ph = fract(r);
        float ring = pow(ph, mix(1.2, 7.0, sharp));
        // Fine pores drawn out along the run.
        float pores = pzNoise(float3(s.x * 0.08, s.y * 9.0, s.z * 9.0) + o) - 0.5;
        float on = saturate(ring + pores * 0.25 * warp);
        return float2(on, 1.0 - ring * 0.6);
    }
    return float2(0.0, 0.5);
}

/// One repeat of a photo's tile (`rect`, inside its border in `t`) at `uv`
/// tiles.
inline float4 pzTile(texture2d<float> t, float4 rect, float2 uv) {
    constexpr sampler ps(filter::linear, address::clamp_to_edge);
    return t.sample(ps, rect.xy + fract(uv) * rect.zw, level(0));
}

/// A photo laid by box projection (`TileablePhoto.boxWeights`): at `s` (tiles
/// along, across and out of the face it was set on) facing `ns` in that
/// frame, each of the three axes' copies of the tile weighed by how square
/// the surface faces that axis, narrowly blended round a corner. Colour,
/// polish and relief all come from the photo's sheet (`PreparedPhoto`).
/// Returns the slope of its relief in that frame, per tile.
inline float3 photoAt(float4 e0, float4 e1, float4 e2, float4 e6, float4 e7, texture2d<float> photo, float3 s,
                      float3 ns, float fade, thread float3 &base, thread float &rough, float roughCap) {
    float aspect = max(e1.z, 1e-3), across = max(e1.w, 1.0);
    float3 a = pow(abs(ns), float3(8.0));
    a /= max(a.x + a.y + a.z, 1e-6);
    // Each axis's tile coordinates: across the face it looks along, the
    // picture's top up (or away along the run on a level face).
    float2 uv[3] = { float2(s.y, -s.z / aspect), float2(s.x, -s.z / aspect), float2(s.x, -s.y / aspect) };
    float3 colour = float3(0); float polish = 0; float3 slope = float3(0);
    float du = 1.0 / across, dv = 1.0 / (across * aspect);
    for (int k = 0; k < 3; k++) {
        if (a[k] < 1e-3) continue;
        float3 srgb = saturate(pzTile(photo, e6, uv[k]).rgb);
        colour += a[k] * select(pow((srgb + 0.055) / 1.055, float3(2.4)), srgb / 12.92, srgb <= 0.04045);
        float4 r = pzTile(photo, e7, uv[k]);
        polish += a[k] * r.g;
        if (e2.z > 0) {
            float gu = (pzTile(photo, e7, uv[k] + float2(du, 0)).r - r.r) / du;
            float gv = -(pzTile(photo, e7, uv[k] + float2(0, dv)).r - r.r) / (dv * aspect);
            slope += a[k] * (k == 0 ? float3(0, gu, gv) : (k == 1 ? float3(gu, 0, gv) : float3(gu, gv, 0)));
        }
    }
    base = mix(base, mix(e0.rgb, colour, fade), e1.y);
    if (e2.y >= 0) rough = e2.y;
    rough = clamp(rough + (mix(0.5, polish, fade) - 0.5), 0.03, max(roughCap, rough));
    return slope;
}

/// How high the pattern of the eight entries stands at `q` facing `nq` (the
/// frame they were measured in), 0 (a joint, a groove) to 1: the height whose
/// slope `patternOn` tilts a surface by, read whole, for relief that moves
/// the surface itself (`MaterialDisplacement`). A photo's is its relief
/// tile's, box projected as its colour is.
inline float patternHeight(float4 e0, float4 e1, float4 e2, float4 e3, float4 e4, float4 e5, float4 e6, float4 e7,
                           texture2d<float> photo, float3 q, float3 nq) {
    int kind = int(e0.w + 0.5);
    if (kind <= 0 || e1.x <= 0) return 1.0;
    float size = e1.x;
    float3 along = e3.xyz, across = e4.xyz, upward = cross(along, across);
    float3 s = (float3(dot(q, along), dot(q, across), dot(q, upward)) - e5.xyz) / size;
    if (kind == 5) {
        float aspect = max(e1.z, 1e-3);
        float3 ns = float3(dot(nq, along), dot(nq, across), dot(nq, upward));
        float3 a = pow(abs(ns), float3(8.0));
        a /= max(a.x + a.y + a.z, 1e-6);
        float2 uv[3] = { float2(s.y, -s.z / aspect), float2(s.x, -s.z / aspect), float2(s.x, -s.y / aspect) };
        float h = 0;
        for (int k = 0; k < 3; k++) {
            if (a[k] < 1e-3) continue;
            h += a[k] * pzTile(photo, e7, uv[k]).r;
        }
        return h;
    }
    return patternAt(kind, s, e1.z, e1.w, e2.x, e2.w).y;
}

/// The eight entries of a pattern (`MaterialPatternShader.entries`) laid on a
/// surface at `q` (metres, the frame they were measured in) facing `nq` there:
/// its colour pulled toward the pattern's, its polish toward the pattern's,
/// and `nq` tilted down the slope of its relief. A pattern finer than the
/// pixel (`footprint`, metres) fades to its average so it never sparkles.
/// A photo pattern reads its tiles from `photo`. Returns the tilt to subtract
/// from the normal, in the same frame.
inline float3 patternOn(float4 e0, float4 e1, float4 e2, float4 e3, float4 e4, float4 e5, float4 e6, float4 e7,
                        texture2d<float> photo, float3 q, float3 nq,
                        float footprint, thread float3 &base, thread float &rough, float roughCap) {
    int kind = int(e0.w + 0.5);
    if (kind <= 0 || e1.x <= 0) return float3(0);
    float size = e1.x;
    float3 along = e3.xyz, across = e4.xyz, upward = cross(along, across);
    float3 s = (float3(dot(q, along), dot(q, across), dot(q, upward)) - e5.xyz) / size;
    if (kind == 5) {
        // Whole while a tile spans a dozen pixels, its average at four.
        float fadeP = saturate((size / max(footprint, 1e-7) - 4.0) / 8.0);
        float3 ns = float3(dot(nq, along), dot(nq, across), dot(nq, upward));
        float3 g = photoAt(e0, e1, e2, e6, e7, photo, s, ns, fadeP, base, rough, roughCap);
        if (e2.z <= 0 || fadeP <= 0) return float3(0);
        float3 tp = (along * g.x + across * g.y + upward * g.z) * (e2.z / size) * fadeP;
        return tp - nq * dot(tp, nq);
    }
    float sharp = e1.z, warp = e1.w, stretch = e2.x, seed = e2.w;
    float2 h = patternAt(kind, s, sharp, warp, stretch, seed);
    // Whole from three pixels a feature up, its average at one.
    float fade = saturate((size / max(footprint, 1e-7) - 1.0) * 0.5);
    float on = mix(0.5, h.x, fade);
    base = mix(base, e0.rgb, on * e1.y);
    if (e2.y >= 0) rough = clamp(mix(rough, e2.y, on), 0.03, max(roughCap, rough));
    float relief = e2.z;
    if (relief <= 0 || fade <= 0) return float3(0);
    // Its height's slope, a small step each way in its own measure.
    float eps = 0.004;
    float3 g = float3(patternAt(kind, s + float3(eps, 0, 0), sharp, warp, stretch, seed).y - h.y,
                      patternAt(kind, s + float3(0, eps, 0), sharp, warp, stretch, seed).y - h.y,
                      patternAt(kind, s + float3(0, 0, eps), sharp, warp, stretch, seed).y - h.y) / eps;
    // Per metre in the frame, times how deep it is; only what runs along
    // the surface tilts it.
    float3 t = (along * g.x + across * g.y + upward * g.z) * (relief / size) * fade;
    return t - nq * dot(t, nq);
}
"""#
}
