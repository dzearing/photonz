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
    static let stride = 9

    /// Where a photo pattern's parts are in the texture the shader is
    /// handed, and what it fades to (`PreparedPhoto`).
    struct PhotoPlace {
        var colour: SIMD4<Float>
        var relief: SIMD4<Float>
        var mean: SIMD3<Float>
        var width: Int
        var aspect: Double
        /// The cells it is laid in, in its own pixels (`PhotoQuilt`), less
        /// than none across where its boards run on up the cells, or down
        /// where they run on along them.
        var cell: SIMD2<Int>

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
            cell = SIMD2(photo.columnsRunOn ? -photo.cell.x : photo.cell.x, photo.rowsRunOn ? -photo.cell.y : photo.cell.y)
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
    /// height over width and pixels across beside its size, the cells it is
    /// laid in beside its run and across, and where its colour and relief are
    /// in the texture (`photo`); with no photo found it is none.
    static func entries(_ pattern: MaterialPattern?, placement: MaterialPlacement?, scale: Double = 1,
                        middle: Vec3 = .zero, photo: PhotoPlace? = nil) -> [SIMD4<Float>] {
        guard let p = pattern?.bounded, scale > 0, scale.isFinite, p.kind != .photo || photo != nil else {
            return Array(repeating: .zero, count: stride)
        }
        let place = (placement ?? MaterialPlacement()).bounded
        let axes = place.shaderAxes(for: p.kind)
        // A round face is measured from its own axis.
        let middle = place.round.map { middle - $0.centre } ?? middle
        let c = LightTransport.linear(LitMaterial(colorHex: p.colorHex).rgb)
        // The model's point at the shader's q is q / scale + middle, so its
        // distance along an axis a, less the shift, is
        // (q.a - (shift - middle.a) * scale) / scale.
        let start = SIMD4(Float((place.shiftAlong - middle.dot(axes.along)) * scale),
                          Float((place.shiftAcross - middle.dot(axes.across)) * scale),
                          Float(-middle.dot(axes.facing) * scale), Float((place.round?.radius ?? 0) * scale))
        // How it lies on a face the run does not lie in (`pzFace`): its two
        // shifts, its turn, and whether it is laid face by face (1), rolled
        // round a round face (2) or solid all through (0).
        let lies = SIMD4(Float(place.shiftAlong * scale), Float(place.shiftAcross * scale),
                         Float(place.shaderTurn * .pi / 180),
                         p.kind.liesOnFaces ? (place.round == nil ? 1 : 2) : 0)
        if p.kind == .photo, let photo {
            return [
                SIMD4(photo.mean.x, photo.mean.y, photo.mean.z, code(p.kind)),
                SIMD4(Float(p.size * scale), Float(p.contrast), Float(photo.aspect), Float(photo.width)),
                SIMD4(1, Float(p.roughness ?? -1), Float(p.relief * scale), Float(p.seed)),
                LightTransport.v4(axes.along, Double(photo.cell.x)), LightTransport.v4(axes.across, Double(photo.cell.y)),
                start, photo.colour, photo.relief, lies,
            ]
        }
        return [
            SIMD4(c.x, c.y, c.z, code(p.kind)),
            SIMD4(Float(p.size * scale), Float(p.contrast), Float(p.sharpness), Float(p.warp)),
            SIMD4(Float(p.stretch), Float(p.roughness ?? -1), Float(p.relief * scale), Float(p.seed)),
            LightTransport.v4(axes.along), LightTransport.v4(axes.across), start,
        ] + woodEntries(p, scale: scale) + [lies]
    }

    /// A pattern's last two entries: its boards' grain spacing, and its
    /// species (`WoodLook`) as the shader's `pzWood` reads it: how it was cut,
    /// its figure, wear and nodes as one whole number (cut + 4 figure + 16
    /// wear + 64 nodes), its rays and knots; its pores, late wood and spread
    /// between boards, and its pale wood packed as one whole number (0 none).
    static func woodEntries(_ p: MaterialPattern, scale: Double = 1) -> [SIMD4<Float>] {
        let grain = Float((p.grain ?? 0) * scale)
        guard let look = p.wood else { return [SIMD4(grain, 0, 0, 0), .zero] }
        let n = look.species.numbers
        let cut: Int = switch look.cut { case .plain: 0; case .quarter: 1; case .rift: 2; case .end: 3 }
        let figure: Int = switch look.figure { case .none: 0; case .curly: 1; case .burl: 2 }
        let flags = cut + 4 * figure + 16 * min(max(n.worn, 0), 3) + (n.nodes ? 64 : 0)
        return [SIMD4(grain, Float(flags), Float(n.rays), Float(look.knotAmount)),
                SIMD4(Float(n.pores), Float(n.late), Float(n.spread), Float(packed(n.lightHex)))]
    }

    /// `#RRGGBB` as one whole number a float holds exactly, plus one so no
    /// colour is 0.
    static func packed(_ hex: String) -> Int {
        let digits = hex.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: "")
        return (Int(digits, radix: 16) ?? 0) + 1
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

/// A species' pale wood, packed as one whole number (`woodEntries`), in
/// linear light.
inline float3 pzLight(float packed) {
    int v = int(packed + 0.5) - 1;
    float3 c = float3(float((v >> 16) & 255), float((v >> 8) & 255), float(v & 255)) / 255.0;
    return select(pow((c + 0.055) / 1.055, float3(2.4)), c / 12.92, c <= 0.04045);
}

/// Value noise on the integer hash (`pzRand3`), so it never repeats: the
/// fractional `pzNoise` comes round again every pi, which on a floor of one
/// species shows as the same streak every few dozen rings.
inline float pzNoiseI(float3 x) {
    float3 i = floor(x); float3 f = fract(x); f = f * f * (3.0 - 2.0 * f);
    int3 b = int3(i);
    float n000 = pzRand3(b, 91u).x, n100 = pzRand3(b + int3(1,0,0), 91u).x;
    float n010 = pzRand3(b + int3(0,1,0), 91u).x, n110 = pzRand3(b + int3(1,1,0), 91u).x;
    float n001 = pzRand3(b + int3(0,0,1), 91u).x, n101 = pzRand3(b + int3(1,0,1), 91u).x;
    float n011 = pzRand3(b + int3(0,1,1), 91u).x, n111 = pzRand3(b + int3(1,1,1), 91u).x;
    return mix(mix(mix(n000, n100, f.x), mix(n010, n110, f.x), f.y),
               mix(mix(n001, n101, f.x), mix(n011, n111, f.x), f.y), f.z);
}
inline float pzFbmI(float3 p) {
    return pzNoiseI(p) * 0.5 + pzNoiseI(p * 2.03 + 17.0) * 0.3 + pzNoiseI(p * 4.07 + 31.0) * 0.2;
}

/// The log a board was cut from, in rings from the board's middle: a point
/// on its heart and the way its heart runs.
struct PzLog { float3 heart; float3 axis; };

/// Where the heart lies for the cut in `w6` (`MaterialPatternShader.woodEntries`)
/// of a board `hw` rings from middle to edge, from its random numbers: below
/// it for plain sawn (wide arches), beside it for quarter sawn (straight
/// lines, the face along the rays), between for rift; for end grain the heart
/// runs out of the face. `whole` is one log for a whole part, its heart well
/// off the part.
inline PzLog pzLogFor(float4 w6, float3 r0, float3 r1, float hw, bool whole) {
    int flags = int(w6.y + 0.5);
    int cut = flags & 3;
    bool nodes = ((flags >> 6) & 1) != 0;
    if (nodes) cut = 1;
    PzLog l;
    float side = r0.y > 0.5 ? 1.0 : -1.0;
    float farD = hw * (1.2 + r1.x * r1.x * 6.0);
    if (whole) farD = hw * (1.0 + r1.x * 1.5);
    // A log tapers and leans, so its heart drifts along the board: what
    // brings each ring up through the face in an arch.
    float3 lean = float3(0, (r1.y - 0.5) * 0.008, (r1.z - 0.5) * 0.016);
    // The face a board shows is its top, `hw` above its middle: the heart
    // is placed from there.
    if (cut == 0) {
        l.heart = float3(0, (r0.z - 0.5) * 1.2 * hw, hw - farD);
        l.axis = normalize(float3(1, lean.y, lean.z));
    } else if (cut == 1) {
        l.heart = float3(0, side * (hw * 1.3 + farD * 0.8), hw + (r0.z - 0.5) * 0.15 * hw);
        l.axis = normalize(float3(1, lean.z * 0.3, lean.y * 0.3));
    } else if (cut == 2) {
        float a = 0.6 + r1.y * 0.4;
        float d = hw * 1.4 + farD * 0.8;
        l.heart = float3(0, side * d * sin(a), hw - d * cos(a));
        l.axis = normalize(float3(1, lean.y, lean.z * 0.5));
    } else {
        l.heart = float3((r0.z - 0.5) * hw, -(hw * 1.4 + farD * 0.6), 0);
        l.axis = normalize(float3(lean.y, lean.z * 0.3, 1));
    }
    return l;
}

/// Wood grown from a species' numbers (`WoodSpecies.Numbers`, packed by
/// `MaterialPatternShader.woodEntries` into `w6` and `w7`) at `P`, in rings
/// (the board's own frame: along, across, out of the face), on a surface
/// facing `ns`: growth rings round the log's heart (`lg`) whose widths vary
/// year to year, the late wood hard or soft; rays as thin radial sheets, so
/// a quarter sawn face lies along them and shows flecks while a plain face
/// cuts them into short dashes; pores in the early wood; knots, branches out
/// of the heart that the rings bend round; a figure; wear. `hb` is how far
/// the board reaches from `xMid` along and from its middle across, `id` and
/// `salt` its random numbers, `pixelR` how many rings a pixel spans (0 whole)
/// and `tone` its own shade. Returns how dark it is (0 the pale wood, 1 the
/// dark) and how much lower it stands (0 to 1).
inline float2 pzWood(float3 P, float3 ns, PzLog lg, float3 hb, float xMid, int3 id, uint salt, float warp,
                     float4 w6, float4 w7, float pixelR, float tone) {
    int flags = int(w6.y + 0.5);
    int figure = (flags >> 2) & 3;
    int worn = (flags >> 4) & 3;
    bool nodes = ((flags >> 6) & 1) != 0;
    float rays = w6.z, knots = w6.w, pores = w7.x, late = w7.y, spread = w7.z;
    float3 go = float3(id) * float3(1.7, 2.3, 3.1) + pzRand3(id, salt + 9u) * 50.0 + 19.0;
    float px = max(pixelR, 1e-6);
    bool whole = pixelR <= 0.0;
    float on = 0.12 + tone * spread;
    float loss = 0.0;

    if (nodes) {
        // Bamboo: strips glued side by side, each straight with fine dark
        // fibres and a node, a dark band across, every 30 cm or so.
        float stripW = max(hb.y * 2.0 / 5.0, 1.0);
        float sid = floor((P.y + hb.y) / stripW);
        float3 rs = pzRand3(int3(id.x, id.y * 16 + int(sid), id.z), salt + 11u);
        float fibre = pzNoiseI(float3(P.x * 0.08, P.y * 2.2, P.z * 2.2) + go + sid * 7.0);
        float fibreFade = whole ? 1.0 : saturate((0.4 / px - 1.0) * 0.5);
        on = 0.2 + (rs.x - 0.5) * spread * 1.2 + mix(0.1, smoothstep(0.45, 0.75, fibre) * 0.45, fibreFade)
             + (pzNoiseI(float3(P.x * 0.01, P.y * 0.5, 0) + go) - 0.5) * 0.2;
        float Ln = 260.0, off = rs.y * Ln;
        float nd = abs((P.x + off) - Ln * round((P.x + off) / Ln));
        float node = exp(-pow(nd / 2.5, 2.0));
        float halo = exp(-pow(nd / 9.0, 2.0)) - node;
        on += node * 0.55 - halo * 0.08;
        float edge = abs(fract((P.y + hb.y) / stripW) - 0.5) * stripW;
        on += (1.0 - smoothstep(0.0, 0.25 + px, (stripW * 0.5 - edge))) * 0.12;
        return float2(saturate(on), node * 0.4 + fibre * 0.05);
    }

    // The log's own measure: how far along its heart, and the way out. A
    // log sweeps and bends, so its heart wanders slowly along its length:
    // what brings the rings up through a face in arches of every width.
    float3 d = P - lg.heart;
    float alongLog = dot(d, lg.axis);
    float3 sweep = float3(pzFbmI(float3(alongLog * 0.004, 3.0, 0) + go) - 0.5,
                          pzFbmI(float3(alongLog * 0.004, 7.0, 0) + go) - 0.5,
                          pzFbmI(float3(alongLog * 0.004, 11.0, 0) + go) - 0.5)
                   // Across a quarter or rift sawn face it would wave its
                   // straight lines; toward a plain sawn face it makes arches.
                   * ((flags & 3) == 0 ? float3(4.0, 4.0, 14.0) : float3(4.0, 1.5, 3.0));
    d -= sweep - lg.axis * dot(sweep, lg.axis);
    float ax = dot(d, lg.axis);
    float3 radial = d - lg.axis * ax;
    float rBoard = length(-lg.heart - lg.axis * dot(-lg.heart, lg.axis));
    float r = length(radial);
    float3 e1 = normalize(cross(lg.axis, abs(lg.axis.z) < 0.9 ? float3(0, 0, 1) : float3(0, 1, 0)));
    float3 e2 = cross(lg.axis, e1);
    float theta = atan2(dot(radial, e2), dot(radial, e1));
    // The rings waver as the tree swayed, slowly along it and a little round.
    float rr = r + (pzFbmI(float3(ax * 0.004, theta * 0.6, r * 0.01) + go) - 0.5) * (0.6 + warp * 1.4)
                 + (pzNoiseI(float3(ax * 0.02, theta * 2.0, r * 0.05) + go * 1.7) - 0.5) * 0.35;
    if (figure == 2) {
        // Burl: grain twisted every way round knots of buds.
        rr += (pzFbmI(P * 0.12 + go) - 0.5) * 16.0 + (pzFbmI(P * 0.5 + go * 1.3) - 0.5) * 4.0;
    }
    // Knots: branches out of the heart, wider further out, that the rings
    // bend round, each a dark eye with rings of its own.
    float knot = 0.0;
    float expected = knots * hb.x * 2.0 / 160.0;
    float3 outward = normalize(-lg.heart - lg.axis * dot(-lg.heart, lg.axis) + float3(1e-5));
    for (int i = 0; i < 3; i++) {
        float3 kr = pzRand3(id, salt + 20u + uint(i));
        if (kr.x >= saturate(expected - float(i))) continue;
        float xk = xMid + (kr.y - 0.5) * 2.0 * hb.x * 0.85;
        float tw = (kr.z - 0.5) * 0.5;
        float3 side = cross(lg.axis, outward);
        float3 B = normalize(outward * cos(tw) + side * sin(tw) + lg.axis * 0.25);
        float3 O = lg.heart + lg.axis * (dot(float3(xk, 0, 0) - lg.heart, lg.axis) - 0.25 * rBoard);
        float3 v = P - O;
        float t = dot(v, B);
        if (t <= 0.0) continue;
        float perp = length(v - B * t);
        float3 kq = pzRand3(id, salt + 30u + uint(i));
        float Rk = min(t * 0.1, 2.0 + kq.x * 4.0);
        float swirl = exp(-pow(perp / (Rk * 2.4), 2.0));
        rr += swirl * (2.5 + kq.y * 3.0);
        on += swirl * 0.12;
        float body = smoothstep(Rk, Rk * 0.8, perp);
        float kring = pow(fract(perp * 1.1 + kq.z), 3.0);
        float dead = kq.y > 0.6 ? smoothstep(0.35, 0.0, abs(perp - Rk)) : 0.0;
        knot = max(knot, max(body * (0.92 + 0.08 * kring), dead));
    }
    // Uneven years: each ring its own width.
    float ph = fract(rr + (pzNoiseI(float3(rr * 0.23, go.x, go.y)) - 0.5) * 0.9);
    // Rings closer than a pixel fade to their average, never sparkle; a
    // hard late wood line is softened to the pixel, never stepped.
    float3 wr = radial / max(r, 1e-5);
    float alongFace = length(wr - ns * dot(ns, wr));
    float ringsAPixel = whole ? 0.0 : alongFace * px;
    float soft = max(0.08, ringsAPixel * 0.8);
    float ring = mix(pow(ph, 2.5), smoothstep(0.6 - soft, 0.6 + soft, ph) * (1.0 - smoothstep(1.0 - soft * 0.5, 1.0, ph)),
                     late);
    float ringFade = whole ? 1.0 : saturate((1.0 / max(ringsAPixel, 1e-5) - 1.0) * 0.5);
    ring = mix(0.3 + 0.2 * late, ring, ringFade);
    // Fine streaks of fibre along the grain, within each ring.
    float fibreFade = whole ? 1.0 : saturate((0.3 / px - 1.0) * 0.5);
    on += (pzNoiseI(float3(ax * 0.04, theta * r * 2.5, rr * 2.5) + go * 0.3) - 0.5) * 0.14 * fibreFade;
    on += ring * 0.62;
    // A board's colour drifts slowly along it and across, as real boards do.
    on += (pzFbmI(float3(ax * 0.015, P.y * 0.04, P.z * 0.04) + go * 0.9) - 0.5) * 0.22;
    loss += ring * 0.12;
    // Sapwood: on some boards the outer rings are paler.
    float3 r2 = pzRand3(id, salt + 6u);
    if (r2.y < spread * 0.6) {
        float rSap = rBoard + (r2.z - 0.3) * hb.y * 2.0;
        on -= smoothstep(rSap - 1.5, rSap + 1.5, rr) * 0.35;
    }
    // Rays: thin sheets out from the heart, a ring or so apart round it, a
    // few rings to a dozen tall along it.
    if (rays > 0.0) {
        // Each ray its own lens, tilted a little off the radial, so a face
        // that lies almost along them (quarter sawn) cuts each in a fleck
        // of its own at its own place, and a face across them (plain sawn)
        // cuts them into short dashes.
        float tA = theta * r;
        float S = 0.8, L = 18.0;
        float it = floor(tA / S);
        float3 tdir = cross(lg.axis, wr);
        float tanFace = length(tdir - ns * dot(ns, tdir));
        float ray = 0.0;
        for (int j = -1; j <= 1; j++) {
            float k = it + float(j);
            float3 rc = pzRand3(int3(int(k), 0, id.z), salt + 40u);
            float tall = 3.0 + rays * 10.0 * (0.4 + rc.y);
            float ir = floor(r / L + rc.x);
            float rcen = (ir + 0.5 - rc.x) * L;
            float ia = floor(ax / tall + rc.z * 7.0);
            float3 rh = pzRand3(int3(int(k), int(ia), int(ir)), salt + 41u);
            if (rh.y >= 0.8) continue;
            float slope = (rh.z - 0.5) * 0.3;
            float u = fract(ax / tall + rc.z * 7.0) * 2.0 - 1.0;
            float v = (r - rcen) / (L * 0.5);
            float ragged = 0.6 + 0.8 * pzNoiseI(float3(ax * 0.6, r * 0.8, k) + go);
            float halfT = (0.04 + 0.1 * rh.x) * rays * ragged * sqrt(max(1.0 - u * u, 0.0)) * sqrt(max(1.0 - v * v, 0.0));
            float cT = (k + 0.2 + 0.6 * rc.y) * S;
            float dt = abs(tA + (r - rcen) * slope - cT);
            float aa = whole ? 0.005 : max(px * (abs(slope) + tanFace) * 0.7, 0.005);
            ray = max(ray, saturate((halfT - dt) / aa + 0.5) * saturate(halfT / aa * 2.0));
        }
        float rayFade = whole ? 1.0 : saturate((S / max(px * tanFace, 1e-5) - 1.0) * 0.5);
        ray = mix(0.05 * rays, ray, rayFade);
        // A fleck is pale and satin; a dash a little darker.
        float across = abs(dot(ns, wr));
        on += ray * rays * mix(-0.5, 0.25, across);
    }
    // Pores: oak's and ash's open in the early wood, maple's fine all
    // through; long dashes along the grain, dots on an end.
    if (pores > 0.0) {
        float early = mix(1.0, 1.0 - smoothstep(0.06, 0.32, ph), saturate(pores * 1.4));
        float n = pzNoiseI(float3(ax * 1.1, theta * r * 9.0, rr * 9.0) + go);
        float poreFade = whole ? 1.0 : saturate((0.11 / px - 1.0) * 0.5);
        float pore = mix(0.15, smoothstep(0.6, 0.78, n), poreFade) * early * pores;
        on += pore * 0.45;
        loss += pore * 0.35;
    }
    if (figure == 1) {
        // Curly: the fibres wave, so bands across the grain catch the light
        // and lose it as you move.
        float lambda = 3.0 + 3.0 * pzFbmI(float3(ax * 0.01, r * 0.02, 5.0) + go);
        float curl = sin(6.2831853 * ax / lambda + 4.0 * pzFbmI(float3(r * 0.06, theta * 3.0, ax * 0.01) + go));
        // Strong in patches, faint between.
        float patch = smoothstep(0.25, 0.55, pzFbmI(float3(ax * 0.012, r * 0.03, 9.0) + go));
        on += curl * 0.22 * patch;
        loss += (curl * 0.5 + 0.5) * 0.7 * patch;
    }
    if (figure == 2) {
        // A burl's eyes: tiny dark knots in clusters.
        float3 ec = floor(P * 0.35);
        float3 er = pzRand3(int3(ec), salt + 60u);
        float3 eAt = (ec + 0.2 + 0.6 * er) / 0.35;
        float eye = er.x < 0.35 ? smoothstep(0.9, 0.3, length(P - eAt)) : 0.0;
        knot = max(knot, eye * 0.9);
    }
    on = mix(on, 1.0, knot);
    loss = max(loss, knot * 0.3);
    if (worn >= 1) {
        // Checks: thin cracks along the grain, where the wood dried.
        float ck = abs(pzNoiseI(float3(ax * 0.006, P.y * 0.25, P.z * 0.25) + go * 0.7) - 0.5);
        float lineW = 0.012 + (whole ? 0.0 : px * 0.004);
        float crack = (1.0 - smoothstep(0.0, lineW, ck)) * smoothstep(0.45, 0.7, pzNoiseI(float3(ax * 0.004, 0, 0) + go));
        on = mix(on, 1.0, crack * 0.8);
        loss = max(loss, crack);
    }
    if (worn == 1) {
        // Nail holes, each with the iron's stain round it.
        for (int i = 0; i < 2; i++) {
            float3 nr = pzRand3(id, salt + 70u + uint(i));
            if (nr.x > 0.7) continue;
            float2 c = float2(xMid + (nr.y - 0.5) * 2.0 * hb.x * 0.9, (nr.z - 0.5) * hb.y * 1.4);
            float dn = length(P.xy - c);
            float hole = smoothstep(0.9, 0.6, dn);
            on = mix(on, 1.0, max(hole, exp(-pow(dn / 5.0, 2.0)) * 0.45));
            loss = max(loss, hole);
        }
    }
    if (worn == 2) {
        // Weathered: the soft early wood worn away, the late wood standing.
        loss = max(loss, (1.0 - ring) * 0.75);
    }
    return float2(saturate(on), saturate(loss));
}

/// How a pattern lies at one point: the point in features along the run,
/// across it and out of the surface (`s`), the way the surface looks in that
/// frame (`ns`), the frame's three directions, and which of a board's joints
/// may show (`keep`).
struct PzFace {
    float3 s, ns, along, across, upward;
    float4 keep;
};

/// The frame a pattern lies in at `q` facing `nq`, from its entries.
///
/// A solid pattern (stone, tiles, growth rings) has the one frame everywhere.
/// Boards lie on every face as cladding does. Where the run lies in the face
/// that is the solid frame too, so a board carries round the edge between a
/// top and its side; a standing face the run would meet end on takes its
/// boards level along itself instead, in rows at the same heights as its
/// neighbours', so a turn never shows a grid of board ends. Round a corner
/// the two change over at about 45 degrees, each row at a place of its own,
/// as boards butt. A round face (`e8.w` 2) is unrolled about its axis.
inline PzFace pzFace(float4 e1, float4 e3, float4 e4, float4 e5, float4 e8, float3 q, float3 nq) {
    PzFace f;
    float size = e1.x;
    f.along = e3.xyz; f.across = e4.xyz; f.upward = cross(f.along, f.across);
    f.s = (float3(dot(q, f.along), dot(q, f.across), dot(q, f.upward)) - e5.xyz) / size;
    f.ns = normalize(float3(dot(nq, f.along), dot(nq, f.across), dot(nq, f.upward)));
    f.keep = float4(1, 1, 1, 1e6);
    if (e8.w < 0.5) return f;
    float ct = cos(e8.z), st = sin(e8.z);
    // From the model's own origin, or a round face's axis.
    float3 Q = f.s * size + float3(e8.xy, 0);
    if (e8.w > 1.5) {
        float3 A = f.along, C = f.across, U = f.upward;
        float R = max(e5.w, 1e-6), whole = 6.2831853 * R;
        float phi = atan2(Q.y, Q.x);
        float3 T = C * cos(phi) - A * sin(phi), out = A * cos(phi) + C * sin(phi);
        if (phi < 0) phi += 6.2831853;
        float r = phi * R;
        // Boards standing round it are a whole number of boards.
        bool stands = abs(ct) < 0.02;
        float n = max(round(whole / size), 1.0);
        if (stands) r *= n * size / whole;
        if (abs(st) < 0.02) {
            // A hoop is cut once and butts on itself, each at a place of its
            // own round it, so no seam runs down the whole face.
            float hoop = floor((Q.z * ct - e8.y) / size);
            float at = fract(phi / 6.2831853 - hoop * 0.6180340 - 0.2 * pzRand3(int3(int(hoop), 7, 5), 23u).x);
            r = at * whole;
            f.keep.w = min(at, 1.0 - at) * whole / size;
        }
        f.along = T * ct + U * st;
        f.across = U * ct - T * st;
        f.upward = out;
        f.s = float3(r * ct + Q.z * st - e8.x, Q.z * ct - r * st - e8.y, size) / size;
        if (stands) f.s.y -= floor(f.s.y / n) * n;
        f.ns = float3(0, 0, 1);
        return f;
    }
    // The run as it lies before it is turned.
    float3 a0 = f.along * ct - f.across * st, c0 = f.along * st + f.across * ct;
    float na = dot(nq, a0), nc = dot(nq, c0), nu = dot(nq, f.upward);
    if (max(abs(na), abs(nc)) <= abs(nu)) return f;
    float A0 = Q.x * ct - Q.y * st, C0 = Q.x * st + Q.y * ct;
    float row = floor(Q.z / size - nu * 0.02);
    float butt = 1.0 + 0.6 * (pzRand3(int3(int(row), 3, 5), 23u).x - 0.5);
    if (abs(nc) >= abs(na) * butt) {
        f.along = a0; f.across = c0;
        f.s = float3(A0 - e8.x, C0 - e8.y, Q.z) / size;
        f.ns = normalize(float3(na, nc, nu));
    } else {
        f.along = c0; f.across = -a0;
        f.s = float3(C0 - e8.x, -A0 - e8.y, Q.z) / size;
        f.ns = normalize(float3(nc, -na, nu));
    }
    // A joint between boards one behind the other shows only where the face
    // truly lies along the run.
    f.keep.y = 1.0 - smoothstep(0.02, 0.1, abs(f.ns.x));
    return f;
}

/// A pattern at `s` (features along its run, across it, out of the surface),
/// on a surface facing `ns` in that frame: `.x` how far it is on, 0 to 1,
/// toward its colour; `.y` how high it stands, 0 (a joint, a groove) to 1.
/// `keep` is which of a board's joints show, and how far off the cut of a
/// hoop is in features (`PzFace.keep`).
/// `grain` is boards' growth lines a feature (0 none), `pixel` how many
/// features a pixel spans (0: draw them whole, for relief).
inline float2 patternAt(int kind, float3 s, float3 ns, float sharp, float warp, float stretch, float seed,
                        float grain, float pixel, float4 w6, float4 w7, float4 keep) {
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
        float3 crossing = saturate((1.0 - abs(ns)) * 2.0) * keep.xyz;
        float jw = mix(0.08, 0.012, sharp);
        float dy = min(s.y - sec.x, sec.x + 1.0 - s.y);
        float dz = min(s.z - sec.y, sec.y + 1.0 - s.z);
        float dx = stretch < 199.0 ? min(tl, 1.0 - tl) * (hi - lo) * stretch : 1.0;
        dx = min(dx, keep.w);
        float joint = max(max((1.0 - smoothstep(0.0, jw, dy)) * crossing.y, (1.0 - smoothstep(0.0, jw, dz)) * crossing.z),
                          (1.0 - smoothstep(0.0, jw, dx)) * crossing.x);
        float on;
        float raised = 0.0;
        if (grain > 0.0 && w7.w > 0.5) {
            // A species (`pzWood`): the board's own cut of its own log, in
            // rings, from the board's middle.
            float mid = (lo + hi) * 0.5;
            float3 P = float3((run - mid) * stretch, s.y - sec.x - 0.5, s.z - sec.y - 0.5) * grain;
            float3 hb = float3((hi - lo) * stretch * 0.5, 0.5, 0.5) * grain;
            PzLog lg = pzLogFor(w6, r0, r1, hb.y, false);
            float2 w = pzWood(P, ns, lg, hb, 0.0, board, salt, warp, w6, w7, pixel * grain, (r0.x - 0.5));
            on = w.x;
            raised = w.y;
        } else if (grain > 0.0) {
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
    if (kind == 4 && w7.w > 0.5) {
        // Rings of a species (`pzWood`): one log the whole part is cut from,
        // its knots and wear in lengths of 300 rings along it.
        uint salt = uint(int(seed)) * 16u + 7u;
        float3 lr0 = pzRand3(int3(int(seed), 0, 0), salt), lr1 = pzRand3(int3(int(seed), 0, 1), salt);
        PzLog lg = pzLogFor(w6, lr0, lr1, 40.0, true);
        float k = floor(s.x / 300.0);
        int3 seg = int3(int(k), 0, int(seed));
        float tone = (pzRand3(seg, salt + 3u).x - 0.5) * 0.3;
        float2 w = pzWood(s, ns, lg, float3(150.0, 40.0, 40.0), (k + 0.5) * 300.0, seg, salt, warp, w6, w7, pixel, tone);
        return float2(w.x, 1.0 - w.y);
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

/// A photo's sheet (`rect` of `t`, colour or relief) at `uv` of the photo.
inline float4 pzPhoto(texture2d<float> t, float4 rect, float2 uv) {
    constexpr sampler ps(filter::linear, address::clamp_to_edge);
    return t.sample(ps, rect.xy + saturate(uv) * rect.zw, level(0));
}

/// Where a photo is laid so it never repeats and never smears
/// (`PhotoQuilt`): the plane is cut into cells, each of a cell's four sides is
/// one of two drawn at random from its place, and the kind of cell those make
/// has a map of which whole piece of the photo covers each two by two pixels.
/// A point is one piece, one read of the photo; only within a pixel or two of
/// a cut are the pieces either side blended, which is what a camera does to
/// any edge. Round the middle of a face the photo lies whole. A piece may be of the photo turned half round (`way` -1, which its
/// slopes turn with). `uv` is the place in photos, `cell` and `texels` the cell's and
/// the photo's pixels, `rect` the colour's place in the sheet.
struct PzLay {
    float2 uv[4];
    float4 w;
    float4 way;
};

inline int pzSide(int upright, int i, int j, int seed) {
    // The four cells round the middle of a face always have the same sides.
    int over = upright ? i : j, along = upright ? j : i;
    if (abs(over) <= 1 && (along == 0 || along == -1)) return over == 0 ? 1 : 0;
    return pzRand3(int3(i, j, seed), upright ? 7u : 11u).x > 0.5 ? 1 : 0;
}

inline PzLay pzLay(texture2d<float> t, float4 rect, float2 uv, float seed, int face, float2 cell, float2 texels) {
    PzLay l;
    // Boards run on: their sides are the same all the way along.
    bool up = cell.x < 0.0, level = cell.y < 0.0;
    cell = abs(cell);
    l.w = float4(1, 0, 0, 0);
    l.way = float4(1);
    for (int k = 0; k < 4; k++) l.uv[k] = uv;
    // The pieces sit right of the colour and the relief, each two pixels of
    // border all round, from the sheet's top.
    int2 origin = int2(round(rect.xy * float2(t.get_width(), t.get_height()))) - 2 + int2(2 * (int(texels.x) + 4), 0);
    int2 m = int2(cell) / 2;
    int across = 4 * m.x, rows = (2 * 20 * 10 + across - 1) / across;
    // Round the middle of a face the photo lies whole. A box's sides show a
    // quarter of it to either side, so they are not each other's copies, and
    // a photo laid another way (its seed) is moved up to a quarter each way:
    // by whole steps of its grid, if it has one.
    float2 slide = float2(face == 0 ? 0.25 : face == 1 ? -0.25 : 0.0, 0.0);
    int s = int(seed);
    if (s != 0) slide = float2(pzRand3(int3(s, face, 5), 23u).x, pzRand3(int3(s, 3, 9), 29u).x) * 0.5 - 0.25;
    float2 P = uv * texels;
    if (any(slide != 0.0)) {
        float2 by;
        for (int k = 0; k < 2; k++) {
            int n = 18 + k;
            int3 v = int3(round(t.read(uint2(origin + int2(n % across, n / across)), 0).rgb * 255.0));
            by[k] = max(float(v.x * 256 + v.y - 32768) / 8.0, 1.0);
        }
        P += round(round(slide * texels / by) * by);
    }
    s += 31 * face;
    float2 at = floor(P / cell);
    float2 p = P - at * cell;
    int i = int(at.x), j = int(at.y);
    int r = up ? 0 : j, c = level ? 0 : i;
    int kind = pzSide(1, i, r, s) | pzSide(1, i + 1, r, s) << 1 | pzSide(0, c, j, s) << 2 | pzSide(0, c, j + 1, s) << 3;
    if ((i == 0 || i == -1) && (j == 0 || j == -1)) kind = 16 + (i + 1) + 2 * (j + 1);
    int2 map = origin + int2((kind / 6) * m.x, rows);
    int slot = kind % 6;
    float2 g = p * 0.5 - 0.5, g0 = floor(g), f = g - g0;
    float4 share = float4((1.0 - f.x) * (1.0 - f.y), f.x * (1.0 - f.y), (1.0 - f.x) * f.y, f.x * f.y);
    int pieces[4];
    for (int k = 0; k < 4; k++) {
        int2 g1 = clamp(int2(g0) + int2(k & 1, k >> 1), int2(0), m - 1);
        int byte = int(round(t.read(uint2(map + g1), 0)[slot / 2] * 255.0));
        pieces[k] = slot % 2 == 0 ? byte & 15 : byte >> 4;
    }
    l.w = share;
    for (int k = 1; k < 4; k++) {
        for (int n = 0; n < k; n++) {
            if (pieces[n] == pieces[k] && l.w[k] > 0.0) { l.w[n] += l.w[k]; l.w[k] = 0.0; }
        }
    }
    for (int k = 0; k < 4; k++) {
        if (l.w[k] <= 0.0) continue;
        int n = 2 * (kind * 10 + pieces[k]);
        int3 x = int3(round(t.read(uint2(origin + int2(n % across, n / across)), 0).rgb * 255.0));
        n += 1;
        int3 y = int3(round(t.read(uint2(origin + int2(n % across, n / across)), 0).rgb * 255.0));
        l.uv[k] = (p + float2(x.x * 256 + x.y, y.x * 256 + y.y) - 32768.0) / texels;
        if (x.z > 127) { l.uv[k] = 1.0 - l.uv[k]; l.way[k] = -1.0; }
    }
    return l;
}

/// The photo's relief half (`rect`) laid by `l`, its point moved `d` photos.
inline float4 pzLaid(texture2d<float> t, float4 rect, thread const PzLay &l, float2 d) {
    float4 a = float4(0);
    for (int k = 0; k < 4; k++) {
        if (l.w[k] > 0.0) a += l.w[k] * pzPhoto(t, rect, l.uv[k] + d * l.way[k]);
    }
    return a;
}

/// The same for the colour half, in linear light.
inline float3 pzLaidColour(texture2d<float> t, float4 rect, thread const PzLay &l) {
    float3 a = float3(0);
    for (int k = 0; k < 4; k++) {
        if (l.w[k] <= 0.0) continue;
        float3 srgb = saturate(pzPhoto(t, rect, l.uv[k]).rgb);
        a += l.w[k] * select(pow((srgb + 0.055) / 1.055, float3(2.4)), srgb / 12.92, srgb <= 0.04045);
    }
    return a;
}

/// Where a photo lies at a point: up to three copies of it, each its place in
/// tiles, its weight, which way the face looks and the way its right (`u`) and
/// its top (`v`) run in the model's frame.
struct PzPhotoFaces {
    float2 uv[3];
    float3 a;
    int face[3];
    float3 u[3];
    float3 v[3];
};

/// Box projection: a copy for each axis, weighed by how square the surface
/// faces it; the standing two lie level whatever the turn, the level one is
/// turned. Round a round face (`e8.w` 2) it is one copy unrolled about the
/// axis, its two ends blended where they meet.
inline PzPhotoFaces pzPhotoFaces(float4 e1, float4 e3, float4 e4, float4 e5, float4 e8, float3 q, float3 nq) {
    PzPhotoFaces p;
    float size = e1.x, aspect = max(e1.z, 1e-3);
    float3 along = e3.xyz, across = e4.xyz, upward = cross(along, across);
    float3 Q = float3(dot(q, along), dot(q, across), dot(q, upward)) - e5.xyz + float3(e8.xy, 0);
    float ct = cos(e8.z), st = sin(e8.z);
    if (e8.w > 1.5) {
        float R = max(e5.w, 1e-6), whole = 6.2831853 * R;
        float phi = atan2(Q.y, Q.x);
        float3 T = across * cos(phi) - along * sin(phi);
        if (phi < 0) phi += 6.2831853;
        float over = smoothstep(0.92, 1.0, phi / 6.2831853);
        p.a = float3(0, over, 1.0 - over);
        for (int k = 0; k < 3; k++) {
            float r = phi * R - (k == 1 ? whole : 0.0);
            p.uv[k] = float2(r * ct + Q.z * st - e8.x, -(Q.z * ct - r * st - e8.y) / aspect) / size;
            p.u[k] = T * ct + upward * st;
            p.v[k] = upward * ct - T * st;
            p.face[k] = 2;
        }
        return p;
    }
    float3 a0 = along * ct - across * st, c0 = along * st + across * ct;
    float A0 = Q.x * ct - Q.y * st, C0 = Q.x * st + Q.y * ct;
    p.a = pow(abs(float3(dot(nq, a0), dot(nq, c0), dot(nq, upward))), float3(8.0));
    p.a /= max(p.a.x + p.a.y + p.a.z, 1e-6);
    // Across the face each looks along, the picture's top up (or away along
    // the run on a level face).
    p.uv[0] = float2(C0 - e8.x, -Q.z / aspect) / size;
    p.uv[1] = float2(A0 - e8.x, -Q.z / aspect) / size;
    p.uv[2] = float2(Q.x - e8.x, -(Q.y - e8.y) / aspect) / size;
    p.u[0] = c0; p.u[1] = a0; p.u[2] = along;
    p.v[0] = upward; p.v[1] = upward; p.v[2] = across;
    p.face[0] = 0; p.face[1] = 1; p.face[2] = 2;
    return p;
}

/// A photo laid by box projection (`TileablePhoto.boxWeights`, `pzPhotoFaces`):
/// at `q` facing `nq`, each of the three axes' copies of the photo weighed by how square
/// the surface faces that axis, narrowly blended round a corner. Each axis
/// lays the photo in its own pieces (`pzLay`), so nothing repeats.
/// Colour, polish and relief all come from the photo's sheet
/// (`PreparedPhoto`). Returns the slope of its relief in the model's frame, per
/// tile.
inline float3 photoAt(float4 e0, float4 e1, float4 e2, float4 e3, float4 e4, float4 e5, float4 e6, float4 e7,
                      float4 e8, texture2d<float> photo, float3 q, float3 nq, float fade,
                      thread float3 &base, thread float &rough, float roughCap) {
    float aspect = max(e1.z, 1e-3), across = max(e1.w, 1.0);
    PzPhotoFaces p = pzPhotoFaces(e1, e3, e4, e5, e8, q, nq);
    float3 colour = float3(0); float polish = 0; float3 slope = float3(0);
    float2 texels = float2(across, round(across * aspect));
    float du = 1.0 / texels.x, dv = 1.0 / texels.y;
    for (int k = 0; k < 3; k++) {
        if (p.a[k] < 1e-3) continue;
        PzLay l = pzLay(photo, e6, p.uv[k], e2.w, p.face[k], float2(e3.w, e4.w), texels);
        colour += p.a[k] * pzLaidColour(photo, e6, l);
        float4 r = pzLaid(photo, e7, l, float2(0));
        polish += p.a[k] * saturate(r.g);
        if (e2.z > 0) {
            float gu = (pzLaid(photo, e7, l, float2(du, 0)).r - r.r) / du;
            float gv = -(pzLaid(photo, e7, l, float2(0, dv)).r - r.r) / (dv * aspect);
            slope += p.a[k] * (p.u[k] * gu + p.v[k] * gv);
        }
    }
    base = mix(base, mix(e0.rgb, colour, fade), e1.y);
    if (e2.y >= 0) rough = e2.y;
    rough = clamp(rough + (mix(0.5, polish, fade) - 0.5), 0.03, max(roughCap, rough));
    return slope;
}

/// How high the pattern of the nine entries stands at `q` facing `nq` (the
/// frame they were measured in), 0 (a joint, a groove) to 1: the height whose
/// slope `patternOn` tilts a surface by, read whole, for relief that moves
/// the surface itself (`MaterialDisplacement`). A photo's is its relief
/// tile's, box projected as its colour is.
inline float patternHeight(float4 e0, float4 e1, float4 e2, float4 e3, float4 e4, float4 e5, float4 e6, float4 e7,
                           float4 e8, texture2d<float> photo, float3 q, float3 nq) {
    int kind = int(e0.w + 0.5);
    if (kind <= 0 || e1.x <= 0) return 1.0;
    float size = e1.x;
    if (kind == 5) {
        float aspect = max(e1.z, 1e-3);
        PzPhotoFaces p = pzPhotoFaces(e1, e3, e4, e5, e8, q, nq);
        float h = 0;
        for (int k = 0; k < 3; k++) {
            if (p.a[k] < 1e-3) continue;
            PzLay l = pzLay(photo, e6, p.uv[k], e2.w, p.face[k], float2(e3.w, e4.w),
                            float2(max(e1.w, 1.0), round(max(e1.w, 1.0) * aspect)));
            h += p.a[k] * saturate(pzLaid(photo, e7, l, float2(0)).r);
        }
        return h;
    }
    PzFace f = pzFace(e1, e3, e4, e5, e8, q, nq);
    float grain = e6.x > 0 ? size / e6.x : 0.0;
    return patternAt(kind, f.s, f.ns, e1.z, e1.w, e2.x, e2.w, grain, 0.0, e6, e7, f.keep).y;
}

/// The nine entries of a pattern (`MaterialPatternShader.entries`) laid on a
/// surface at `q` (metres, the frame they were measured in) facing `nq` there:
/// its colour pulled toward the pattern's, its polish toward the pattern's,
/// and `nq` tilted down the slope of its relief. A pattern finer than the
/// pixel (`footprint`, metres) fades to its average so it never sparkles.
/// A photo pattern reads its tiles from `photo`. Returns the tilt to subtract
/// from the normal, in the same frame.
inline float3 patternOn(float4 e0, float4 e1, float4 e2, float4 e3, float4 e4, float4 e5, float4 e6, float4 e7,
                        float4 e8, texture2d<float> photo, float3 q, float3 nq,
                        float footprint, thread float3 &base, thread float &rough, float roughCap) {
    int kind = int(e0.w + 0.5);
    if (kind <= 0 || e1.x <= 0) return float3(0);
    float size = e1.x;
    if (kind == 5) {
        // Whole while a tile spans a dozen pixels, its average at four.
        float fadeP = saturate((size / max(footprint, 1e-7) - 4.0) / 8.0);
        float3 g = photoAt(e0, e1, e2, e3, e4, e5, e6, e7, e8, photo, q, nq, fadeP, base, rough, roughCap);
        if (e2.z <= 0 || fadeP <= 0) return float3(0);
        float3 tp = g * (e2.z / size) * fadeP;
        return tp - nq * dot(tp, nq);
    }
    float sharp = e1.z, warp = e1.w, stretch = e2.x, seed = e2.w;
    PzFace f = pzFace(e1, e3, e4, e5, e8, q, nq);
    float3 s = f.s, ns = f.ns;
    float grain = e6.x > 0 ? size / e6.x : 0.0;
    float pixel = max(footprint, 1e-7) / size;
    float2 h = patternAt(kind, s, ns, sharp, warp, stretch, seed, grain, pixel, e6, e7, f.keep);
    // A species' boards or rings are its own pale wood darkening to its own
    // dark (`MaterialPatternShader.woodEntries`).
    bool species = (kind == 3 || kind == 4) && e7.w > 0.5;
    if (species) base = pzLight(e7.w);
    // Whole from three pixels a feature up, its average at one.
    float fade = saturate((size / max(footprint, 1e-7) - 1.0) * 0.5);
    float on = mix(species ? 0.38 : 0.5, h.x, fade);
    base = mix(base, e0.rgb, on * e1.y);
    if (e2.y >= 0) rough = clamp(mix(rough, e2.y, on), 0.03, max(roughCap, rough));
    float relief = e2.z;
    if (relief <= 0 || fade <= 0) return float3(0);
    // Its height's slope, a small step each way in its own measure.
    float eps = 0.004;
    // A face square to one of the pattern's axes has no slope along it that
    // survives being laid along the surface, so that step is not taken.
    float3 g = float3(abs(ns.x) > 0.999 ? 0.0 : patternAt(kind, s + float3(eps, 0, 0), ns, sharp, warp, stretch, seed, grain, pixel, e6, e7, f.keep).y - h.y,
                      abs(ns.y) > 0.999 ? 0.0 : patternAt(kind, s + float3(0, eps, 0), ns, sharp, warp, stretch, seed, grain, pixel, e6, e7, f.keep).y - h.y,
                      abs(ns.z) > 0.999 ? 0.0 : patternAt(kind, s + float3(0, 0, eps), ns, sharp, warp, stretch, seed, grain, pixel, e6, e7, f.keep).y - h.y) / eps;
    // Per metre in the frame, times how deep it is; only what runs along
    // the surface tilts it.
    float3 t = (f.along * g.x + f.across * g.y + f.upward * g.z) * (relief / size) * fade;
    return t - nq * dot(t, nq);
}
"""#
}
