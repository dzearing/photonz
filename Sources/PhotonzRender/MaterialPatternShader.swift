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
        /// The step of the grid it is laid out on, if any (`PreparedPhoto.grid`).
        var grid: SIMD2<Float> = .zero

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
            grid = photo.grid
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
                LightTransport.v4(axes.along, Double(photo.grid.x)), LightTransport.v4(axes.across, Double(photo.grid.y)),
                start, photo.colour, photo.relief,
            ]
        }
        return [
            SIMD4(c.x, c.y, c.z, code(p.kind)),
            SIMD4(Float(p.size * scale), Float(p.contrast), Float(p.sharpness), Float(p.warp)),
            SIMD4(Float(p.stretch), Float(p.roughness ?? -1), Float(p.relief * scale), Float(p.seed)),
            LightTransport.v4(axes.along), LightTransport.v4(axes.across), start,
            SIMD4(Float((p.grain ?? 0) * scale), 0, 0, 0), .zero,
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
/// Three random numbers, 0 to 1, for a whole-numbered place `id` (a board, a
/// patch) and `salt`, with no pattern among neighbours (a PCG hash on
/// integers: the fractional hash above repeats near every pi).
inline float3 pzRand3(int3 id, uint salt) {
    uint3 v = as_type<uint3>(id) * 1664525u + 1013904223u + salt * uint3(0x9E3779B9u, 0x85EBCA6Bu, 0xC2B2AE35u);
    v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
    v ^= v >> 16u;
    v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
    return float3(v) * (1.0 / 4294967296.0);
}
/// Three octaves, 0 to 1 about a middle of a half.
inline float pzFbm(float3 p) {
    return pzNoise(p) * 0.5 + pzNoise(p * 2.03 + 17.0) * 0.3 + pzNoise(p * 4.07 + 31.0) * 0.2;
}

/// Where board `k` of a row of boards (`row`: its place across the run and
/// out of the surface) starts, in lengths along the run: every length, from
/// a place of the row's own, moved up to 0.13 of a length either way. Every
/// other row keeps those ends; the rows between move an end that falls
/// within a tenth of a length of an end in a row beside it to the nearest
/// clear place no more than a tenth away, as a floor fitter staggers joints.
/// So boards run 0.54 to 1.46 lengths, most near one.
inline float pzBoardEndAsCut(int2 row, int k, uint salt) {
    return float(k) + pzRand3(int3(row, 0), salt + 1u).x + (pzRand3(int3(row, k), salt + 2u).x - 0.5) * 0.26;
}
inline float pzBoardEnd(int2 row, int k, uint salt) {
    float e = pzBoardEndAsCut(row, k, salt);
    if ((row.x & 1) == 0) return e;
    float near[6];
    for (int b = 0; b < 2; b++) {
        int2 n = row + int2(b == 0 ? 1 : -1, 0);
        int kn = int(floor(e - pzRand3(int3(n, 0), salt + 1u).x + 0.5));
        for (int j = 0; j < 3; j++) near[b * 3 + j] = pzBoardEndAsCut(n, kn + j - 1, salt);
    }
    float best = e, bestGap = -1.0;
    for (int c = -1; c < 12; c++) {
        float cand = c < 0 ? e : near[c / 2] + ((c & 1) == 0 ? 0.1 : -0.1);
        if (abs(cand - e) > 0.1001) continue;
        float gap = 1.0;
        for (int i = 0; i < 6; i++) gap = min(gap, abs(cand - near[i]));
        // Clear and nearest wins; else the clearest.
        bool clear = gap >= 0.0999;
        bool bestClear = bestGap >= 0.0999;
        if ((clear && (!bestClear || abs(cand - e) < abs(best - e))) || (!clear && !bestClear && gap > bestGap)) {
            best = cand; bestGap = gap;
        }
    }
    return best;
}

/// A pattern at `s` (features along its run, across it, out of the surface),
/// on a surface facing `ns` in that frame: `.x` how far it is on, 0 to 1,
/// toward its colour; `.y` how high it stands, 0 (a joint, a groove) to 1.
/// `grain` is boards' growth lines a feature (0 none), `pixel` how many
/// features a pixel spans (0: draw them whole, for relief).
inline float2 patternAt(int kind, float3 s, float3 ns, float sharp, float warp, float stretch, float seed,
                        float grain, float pixel) {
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
        // Stripes: a stack of boards, each a feature square in section, laid
        // along the run, so every face of a part shows them: bands on the
        // faces along the run, the boards' ends on the faces across it. Which
        // board a point is in is read just inside the surface, so a face
        // lying on a board's side is that board's, never a speckle of two.
        float3 inside = s - ns * 0.02;
        float2 sec = floor(inside.yz);
        int2 row = int2(sec);
        uint salt = uint(int(seed)) * 16u;
        // Each board its own length, about `stretch` features, and no end
        // within a tenth of a length of an end in the row beside it
        // (`pzBoardEnd`).
        float run = s.x / max(stretch, 1.0);
        float k = floor(run - pzRand3(int3(row, 0), salt + 1u).x);
        float lo = pzBoardEnd(row, int(k), salt);
        float hi;
        if (run < lo) {
            hi = lo; k -= 1.0;
            lo = pzBoardEnd(row, int(k), salt);
        } else {
            hi = pzBoardEnd(row, int(k) + 1, salt);
            if (run >= hi) {
                k += 1.0; lo = hi;
                hi = pzBoardEnd(row, int(k) + 1, salt);
            }
        }
        float tl = (run - lo) / max(hi - lo, 1e-4);
        int3 board = int3(row, int(k));
        float3 r0 = pzRand3(board, salt + 3u), r1 = pzRand3(board, salt + 4u);
        float shade = r0.x;
        // Joints where the surface crosses a board's side or end.
        float3 crossing = saturate((1.0 - abs(ns)) * 2.0);
        float jw = mix(0.08, 0.012, sharp);
        float dy = min(s.y - sec.x, sec.x + 1.0 - s.y);
        float dz = min(s.z - sec.y, sec.y + 1.0 - s.z);
        float dx = stretch < 199.0 ? min(tl, 1.0 - tl) * (hi - lo) * stretch : 1.0;
        float joint = max(max((1.0 - smoothstep(0.0, jw, dy)) * crossing.y, (1.0 - smoothstep(0.0, jw, dz)) * crossing.z),
                          (1.0 - smoothstep(0.0, jw, dx)) * crossing.x);
        float on;
        float raised = 0.0;
        if (grain > 0.0) {
            // Each board its own cut of one long log: the heart it grew round
            // lies below it and off to one side, near for some boards (tight
            // curving figure) and far for others (long straight lines),
            // drifting a little along the board so the rings arch; a board
            // may be turned over; each its own tone and strength of figure.
            float2 local = float2(s.y - sec.x - 0.5, s.z - sec.y - 0.5);
            if (r0.y > 0.5) local.x = -local.x;
            float2 heart = float2((r0.z - 0.5) * 1.6, -(0.6 + r1.x * r1.x * 4.0));
            heart += float2(r1.y - 0.5, r1.z - 0.5) * 0.05 * s.x;
            float3 go = float3(board) * float3(1.7, 2.3, 3.1) + float3(r0) * 50.0 + 19.0;
            float wob = (pzFbm(float3(s.x * 0.06, local * 1.5) + go) - 0.5) * (0.2 + warp) * 0.3;
            float2 fromHeart = local - heart;
            float r = (length(fromHeart) + wob) * grain;
            r += (pzNoise(float3(s.x * 0.5, local * 5.0) + go + 5.0) - 0.5) * warp * 1.2;
            // How many rings a pixel crosses on this face: the rings' way out
            // from the heart, as much of it as runs along the surface. Lines
            // closer than a pixel fade to their average, never sparkle.
            float2 way = fromHeart / max(length(fromHeart), 1e-5);
            float3 w3 = float3(0, way);
            float along = length(w3 - ns * dot(ns, w3));
            float ringsAPixel = grain * max(along, 0.03) * pixel;
            float fadeHere = pixel > 0 ? saturate((1.0 / max(ringsAPixel, 1e-5) - 1.0) * 0.5) : 1.0;
            float ph = fract(r);
            float ring = mix(0.22, pow(ph, 3.5), fadeHere);
            // Fine pores drawn out along the run.
            float poreFade = pixel > 0 ? saturate((1.0 / max(grain * 1.7 * pixel, 1e-5) - 1.0) * 0.5) : 1.0;
            float pores = mix(0.0, pzNoise(float3(s.x * 0.8, local * grain * 1.7) + go) - 0.5, poreFade);
            // And finer still, the dark flecks of open pores, a millimetre
            // or two long.
            float fleckFade = pixel > 0 ? saturate((1.0 / max(grain * 2.5 * pixel, 1e-5) - 1.0) * 0.5) : 1.0;
            float flecks = smoothstep(0.58, 0.78, pzNoise(float3(s.x * 9.0, local * grain * 2.5) + go * 1.3)) * fleckFade;
            float figure = 0.55 + 0.9 * pzRand3(board, salt + 5u).x;
            float g = saturate(ring * figure + pores * 0.35 + flecks * 0.45);
            on = saturate(mix(0.1 + 0.8 * shade, g, 0.5));
            raised = ring * 0.12;
        } else {
            // Within a board, streaking along the run, as much as it wanders.
            float streak = pzFbm(float3(s.x * 0.15, s.y * 7.0, s.z * 7.0) + float3(sec.x * 3.1, k * 5.7, seed + sec.y * 1.3));
            on = mix(shade, streak, 0.6 * warp);
        }
        return float2(saturate(on * (1.0 - joint) + joint), (1.0 - joint) * (1.0 - raised));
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

/// Where a photo is laid so it never repeats: the plane is cut into
/// overlapping patches on a triangle grid, about `pzPatches` across a tile,
/// each its own randomly placed copy of the tile (moved anywhere in it, and
/// mirrored across its width or not, never turned, so a grain keeps its
/// way), and every point is the blend of the three patches round it (Heitz
/// and Neyret 2018). The blend keeps the photo's spread: taken from its
/// average and divided by the weights' length, so the seams between patches
/// are neither paler nor flatter than the photo.
constant float pzPatchesATile = 2.2;

struct PzLay {
    float2 uv[3];
    float2 side[3];
    float3 w;
    float norm;
};

inline PzLay pzLay(float2 uv, float seed, float2 grid, float2 texels) {
    PzLay l;
    float2 g = uv * pzPatchesATile;
    float2 skew = float2(g.x, -0.57735027 * g.x + 1.15470054 * g.y);
    float2 base = floor(skew);
    float3 t = float3(fract(skew), 0.0);
    t.z = 1.0 - t.x - t.y;
    float2 v[3];
    float3 w;
    if (t.z > 0.0) {
        w = float3(t.z, t.y, t.x);
        v[0] = base; v[1] = base + float2(0, 1); v[2] = base + float2(1, 0);
    } else {
        w = float3(-t.z, 1.0 - t.y, 1.0 - t.x);
        v[0] = base + float2(1, 1); v[1] = base + float2(1, 0); v[2] = base + float2(0, 1);
    }
    // Sharpened, so most of each patch is the photo whole and only a band
    // between them is blended.
    w = w * w * w;
    w /= max(w.x + w.y + w.z, 1e-6);
    l.w = w;
    l.norm = max(sqrt(dot(w, w)), 1e-4);
    // A photo of a grid blends patches whose joints lie in line, alike
    // enough that keeping the spread as for unlike ones would overshoot it.
    if (grid.x > 0.0 || grid.y > 0.0) l.norm = mix(l.norm, 1.0, 0.5);
    for (int k = 0; k < 3; k++) {
        float3 rr = pzRand3(int3(int2(v[k]), int(seed)), 7u);
        float2 shift = rr.xy * 8.0;
        // A photo of a grid moves by whole steps of it, never mirrored, so
        // its joints stay in line.
        if (grid.x > 0.0) shift.x = round(shift.x / grid.x) * grid.x;
        if (grid.y > 0.0) shift.y = round(shift.y / grid.y) * grid.y;
        // By whole pixels of the photo, so a patch's pixels land where the
        // photo's own do and are never smeared between two.
        shift = round(shift * texels) / max(texels, float2(1.0));
        float side = (rr.z > 0.5 && grid.x <= 0.0 && grid.y <= 0.0) ? -1.0 : 1.0;
        l.side[k] = float2(side, 1.0);
        l.uv[k] = uv * l.side[k] + shift;
    }
    return l;
}

/// The photo's tile (`rect`) laid by `l` at its point moved `d` tiles, its
/// spread kept about `mean`.
inline float4 pzLaid(texture2d<float> t, float4 rect, thread const PzLay &l, float2 d, float4 mean) {
    float4 a = float4(0);
    for (int k = 0; k < 3; k++) {
        if (l.w[k] < 1e-4) continue;
        a += l.w[k] * (pzTile(t, rect, l.uv[k] + d * l.side[k]) - mean);
    }
    return mean + a / l.norm;
}

/// The same for the colour half, blended in linear light about the photo's
/// own average (`mean`).
inline float3 pzLaidColour(texture2d<float> t, float4 rect, thread const PzLay &l, float3 mean) {
    float3 a = float3(0);
    for (int k = 0; k < 3; k++) {
        if (l.w[k] < 1e-4) continue;
        float3 srgb = saturate(pzTile(t, rect, l.uv[k]).rgb);
        float3 lin = select(pow((srgb + 0.055) / 1.055, float3(2.4)), srgb / 12.92, srgb <= 0.04045);
        a += l.w[k] * (lin - mean);
    }
    return max(mean + a / l.norm, float3(0));
}

/// A photo laid by box projection (`TileablePhoto.boxWeights`): at `s` (tiles
/// along, across and out of the face it was set on) facing `ns` in that
/// frame, each of the three axes' copies of the tile weighed by how square
/// the surface faces that axis, narrowly blended round a corner. Each axis
/// lays the photo in its own random patches (`pzLay`), so nothing repeats.
/// Colour, polish and relief all come from the photo's sheet
/// (`PreparedPhoto`). Returns the slope of its relief in that frame, per tile.
inline float3 photoAt(float4 e0, float4 e1, float4 e2, float4 e3, float4 e4, float4 e6, float4 e7,
                      texture2d<float> photo, float3 s,
                      float3 ns, float fade, thread float3 &base, thread float &rough, float roughCap) {
    float aspect = max(e1.z, 1e-3), across = max(e1.w, 1.0);
    float3 a = pow(abs(ns), float3(8.0));
    a /= max(a.x + a.y + a.z, 1e-6);
    // Each axis's tile coordinates: across the face it looks along, the
    // picture's top up (or away along the run on a level face).
    float2 uv[3] = { float2(s.y, -s.z / aspect), float2(s.x, -s.z / aspect), float2(s.x, -s.y / aspect) };
    float3 colour = float3(0); float polish = 0; float3 slope = float3(0);
    float du = 1.0 / across, dv = 1.0 / (across * aspect);
    const float4 middle = float4(0.5);
    for (int k = 0; k < 3; k++) {
        if (a[k] < 1e-3) continue;
        PzLay l = pzLay(uv[k], e2.w + float(k) * 31.0, float2(e3.w, e4.w), float2(across, across * aspect));
        colour += a[k] * pzLaidColour(photo, e6, l, e0.rgb);
        float4 r = pzLaid(photo, e7, l, float2(0), middle);
        polish += a[k] * saturate(r.g);
        if (e2.z > 0) {
            float gu = (pzLaid(photo, e7, l, float2(du, 0), middle).r - r.r) / du;
            float gv = -(pzLaid(photo, e7, l, float2(0, dv), middle).r - r.r) / (dv * aspect);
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
            PzLay l = pzLay(uv[k], e2.w + float(k) * 31.0, float2(e3.w, e4.w), float2(max(e1.w, 1.0), max(e1.w, 1.0) * aspect));
            h += a[k] * saturate(pzLaid(photo, e7, l, float2(0), float4(0.5)).r);
        }
        return h;
    }
    float3 ns = normalize(float3(dot(nq, along), dot(nq, across), dot(nq, upward)));
    float grain = e6.x > 0 ? size / e6.x : 0.0;
    return patternAt(kind, s, ns, e1.z, e1.w, e2.x, e2.w, grain, 0.0).y;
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
        float3 g = photoAt(e0, e1, e2, e3, e4, e6, e7, photo, s, ns, fadeP, base, rough, roughCap);
        if (e2.z <= 0 || fadeP <= 0) return float3(0);
        float3 tp = (along * g.x + across * g.y + upward * g.z) * (e2.z / size) * fadeP;
        return tp - nq * dot(tp, nq);
    }
    float sharp = e1.z, warp = e1.w, stretch = e2.x, seed = e2.w;
    float3 ns = normalize(float3(dot(nq, along), dot(nq, across), dot(nq, upward)));
    float grain = e6.x > 0 ? size / e6.x : 0.0;
    float pixel = max(footprint, 1e-7) / size;
    float2 h = patternAt(kind, s, ns, sharp, warp, stretch, seed, grain, pixel);
    // Whole from three pixels a feature up, its average at one.
    float fade = saturate((size / max(footprint, 1e-7) - 1.0) * 0.5);
    float on = mix(0.5, h.x, fade);
    base = mix(base, e0.rgb, on * e1.y);
    if (e2.y >= 0) rough = clamp(mix(rough, e2.y, on), 0.03, max(roughCap, rough));
    float relief = e2.z;
    if (relief <= 0 || fade <= 0) return float3(0);
    // Its height's slope, a small step each way in its own measure.
    float eps = 0.004;
    // A face square to one of the pattern's axes has no slope along it that
    // survives being laid along the surface, so that step is not taken.
    float3 g = float3(abs(ns.x) > 0.999 ? 0.0 : patternAt(kind, s + float3(eps, 0, 0), ns, sharp, warp, stretch, seed, grain, pixel).y - h.y,
                      abs(ns.y) > 0.999 ? 0.0 : patternAt(kind, s + float3(0, eps, 0), ns, sharp, warp, stretch, seed, grain, pixel).y - h.y,
                      abs(ns.z) > 0.999 ? 0.0 : patternAt(kind, s + float3(0, 0, eps), ns, sharp, warp, stretch, seed, grain, pixel).y - h.y) / eps;
    // Per metre in the frame, times how deep it is; only what runs along
    // the surface tilts it.
    float3 t = (along * g.x + across * g.y + upward * g.z) * (relief / size) * fade;
    return t - nq * dot(t, nq);
}
"""#
}
