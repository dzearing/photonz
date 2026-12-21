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
        case .stone: 6
        case .built: 7
        }
    }

    /// How many `float4`s a pattern takes (`entries`).
    static let stride = 12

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
        // Straight boards on a beam or a frame are one length of the wood.
        guard let p = pattern?.bounded.cut(as: placement?.timber), scale > 0, scale.isFinite, p.kind != .photo || photo != nil else {
            return Array(repeating: .zero, count: stride)
        }
        let place = (placement ?? MaterialPlacement()).bounded
        let axes = place.shaderAxes(for: p.kind)
        // A round face is measured from its own axis, a timber from its middle.
        let timber = p.kind == .rings ? place.timber : nil
        let round = p.kind.liesOnFaces ? place.round : nil
        let middle = round.map { middle - $0.centre } ?? timber.map { middle - $0.centre } ?? middle
        let dark = p.built?.colours[0] ?? p.wood?.colours(dark: p.colorHex).dark ?? p.colorHex
        let c = LightTransport.linear(LitMaterial(colorHex: dark).rgb)
        // The model's point at the shader's q is q / scale + middle, so its
        // distance along an axis a, less the shift, is
        // (q.a - (shift - middle.a) * scale) / scale.
        let start = SIMD4(Float((place.shiftAlong - middle.dot(axes.along)) * scale),
                          Float((place.shiftAcross - middle.dot(axes.across)) * scale),
                          Float(-middle.dot(axes.facing) * scale), Float((round?.radius ?? 0) * scale))
        // How it lies on a face the run does not lie in (`pzFace`): its two
        // shifts, its turn, and whether it is laid face by face (1), rolled
        // round a round face (2) or solid all through (0).
        // A frame in one piece says how far it reaches and how wide its members
        // are (3).
        var lies = SIMD4(Float(place.shiftAlong * scale), Float(place.shiftAcross * scale),
                         Float(place.shaderTurn * .pi / 180), p.kind.liesOnFaces ? (round == nil ? 1 : 2) : 0)
        if p.wood != nil, let timber, let frame = timber.frame {
            lies = SIMD4(Float(timber.half.x * scale), Float(timber.half.y * scale), Float(frame.ends * scale), 3)
        }
        if p.kind == .photo, let photo {
            return [
                SIMD4(photo.mean.x, photo.mean.y, photo.mean.z, code(p.kind)),
                SIMD4(Float(p.size * scale), Float(p.contrast), Float(photo.aspect), Float(photo.width)),
                SIMD4(1, Float(p.roughness ?? -1), Float(p.relief * scale), Float(p.seed)),
                LightTransport.v4(axes.along, Double(photo.cell.x)), LightTransport.v4(axes.across, Double(photo.cell.y)),
                start, photo.colour, photo.relief, lies,
                .zero, .zero, .zero,
            ]
        }
        let rest = p.built.map { BuiltSurfaceShader.entries($0, pattern: p, lies: lies) }
            ?? (woodEntries(p, scale: scale) + [lies] + grownEntries(p, timber: timber, scale: scale))
        // Leathered stone is brushed a third of a millimetre deep.
        let deep = p.built?.shownFinish == .leathered ? max(p.relief, 0.000_35 * p.size / (p.built?.surface.size ?? p.size)) : p.relief
        return [
            SIMD4(c.x, c.y, c.z, code(p.kind)),
            SIMD4(Float(p.size * scale), Float(p.contrast), Float(p.sharpness), Float(p.warp)),
            SIMD4(Float(p.stretch), Float(p.roughness ?? -1), Float(deep * (p.wood?.finish?.reliefShare ?? 1) * scale), Float(p.seed)),
            LightTransport.v4(axes.along), LightTransport.v4(axes.across), start,
        ] + rest
    }

    /// How a species' grain grows (`pzWood`), and how its boards are laid or
    /// what timber it is: the layout (`BoardLayout.code`; a frame's members)
    /// and millimetres between rings, its line and swell; its fibre, taper,
    /// wander and streaks; which species, a board's joint in board widths (a
    /// frame's side width in metres), which timber, and how far a timber
    /// reaches across in rings, less than none for a plank sawn clear of the
    /// heart.
    static func grownEntries(_ p: MaterialPattern, timber: MaterialPlacement.Timber?, scale: Double) -> [SIMD4<Float>] {
        let layout = Float(p.layout?.code ?? 0)
        guard let look = p.wood else { return [SIMD4(layout, 0, 0, 0), .zero, .zero] }
        let n = look.species.numbers
        let ring = p.kind == .rings ? p.size : (p.grain ?? n.grain)
        let which = Float((WoodSpecies.allCases.firstIndex(of: look.species) ?? 0) + 1)
        var joint = min(0.000_5 / p.size, 0.08), reach = 0.0, first = layout
        if let timber {
            reach = (timber.boxesHeart ? 1 : -1) * max(timber.half.y, timber.half.z) / ring
            if let frame = timber.frame {
                reach = -max(frame.ends, frame.sides) / 2 / ring
                joint = frame.sides * scale
                first = Float(frame.members)
            }
        }
        return [SIMD4(first, Float(ring * 1000), Float(n.line), Float(n.swell)),
                SIMD4(Float(n.fibre), Float(n.taper), Float(n.wander), Float(n.streaks)),
                SIMD4(which, Float(joint), Float(timber?.number ?? 0), Float(reach))]
    }

    /// A pattern's last two entries: its boards' grain spacing, and its
    /// species (`WoodLook`) as the shader's `pzWood` reads it: how it was cut,
    /// its figure, wear and nodes as one whole number (cut + 4 figure + 16
    /// wear + 64 nodes + 128 where a coat hides it), its rays and knots; its pores, late wood and spread
    /// between boards, and its pale wood packed as one whole number (0 none).
    static func woodEntries(_ p: MaterialPattern, scale: Double = 1) -> [SIMD4<Float>] {
        let grain = Float((p.grain ?? 0) * scale)
        guard let look = p.wood else { return [SIMD4(grain, 0, 0, 0), .zero] }
        let n = look.species.numbers
        let cut: Int = switch look.cut { case .plain: 0; case .quarter: 1; case .rift: 2; case .end: 3 }
        let figure: Int = switch look.figure { case .none: 0; case .curly: 1; case .burl: 2 }
        let covered = look.finish == .painted || look.finish == .whitewashed
        let flags = cut + 4 * figure + 16 * min(max(look.worn, 0), 3) + (n.nodes ? 64 : 0) + (covered ? 128 : 0)
        return [SIMD4(grain, Float(flags), Float(n.rays), Float(look.knotAmount)),
                SIMD4(Float(n.pores), Float(n.late), Float(n.spread), Float(packed(look.colours(dark: p.colorHex).light)))]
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
    /// material's shader arguments (`argumentLines`), and returns each as the
    /// surface code passes it on (`argument`).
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
        return entries.enumerated().map { Self.argument($0.offset, $0.element) }
    }

    /// Entry `i` as the surface code passes it on: its numbers as the
    /// argument carries them, and every whole numbered choice (which kind,
    /// how it lies, how boards are laid, how a wood was cut and worn, whether
    /// it is a wood at all) written into the code itself. The compiler then
    /// drops every other pattern, and a surface runs only its own: twenty
    /// patterned panels filling a 2030 by 1736 view went from 43 ms to draw
    /// to 4 (2026-12-21). A species' own numbers stay arguments, so every
    /// species laid and cut one way shares one compiled surface.
    static func argument(_ i: Int, _ e: SIMD4<Float>) -> String {
        let name = argumentName(i)
        func whole(_ v: Float) -> String { String(format: "%.1f", v.rounded()) }
        switch i {
        case 0, 8: return "float4(\(name).xyz, \(whole(e.w)))"
        case 2 where e.z <= 0: return "float4(\(name).xy, 0.0, \(name).w)"
        case 6 where e.w <= 0 && e.z <= 0: return "float4(\(e.x > 0 ? name + ".x" : "0.0"), \(whole(e.y)), 0.0, 0.0)"
        case 6: return "float4(\(name).x, \(whole(e.y)), \(name).zw)"
        case 7 where e.w <= 0.5: return "float4(\(name).xyz, 0.0)"
        case 9: return "float4(\(whole(e.x)), \(name).yzw)"
        default: return name
        }
    }

    static func argumentName(_ i: Int) -> String { "photonzPattern\(i)" }

    nonisolated(unsafe) private static var blankMade: MTLTexture?
    private static func blankTexture(_ device: MTLDevice) -> MTLTexture? {
        if let made = blankMade, made.device === device { return made }
        blankMade = blank(device)
        return blankMade
    }

    /// The name a SceneKit surface reads a photo's sheet by.
    static let photoArgument = "photonzPhoto"

    /// The arguments a SceneKit surface modifier declares for a pattern.
    static func argumentLines(_ entries: [String]) -> String {
        entries.indices.map { "float4 \(argumentName($0));" }.joined(separator: "\n") + "\ntexture2d<float> \(photoArgument);"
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
            float photonzStands = 0.0, photonzBare = 1.0;
            float3 photonzMetal = photonzBase;
            float3 photonzTilt = patternOn(\(names.joined(separator: ", ")), \(photoArgument), in.photonzModelPosition,
                                           photonzN, photonzPx, photonzBase, photonzRough, 1.0, true, photonzStands, photonzBare);
            // The slope of the relief from the pixels beside this one.
            float2 photonzRise = float2(dfdx(photonzStands), dfdy(photonzStands));
            if (dot(photonzRise, photonzRise) > 0.0) {
                float3 photonzDx = dfdx(in.photonzModelPosition), photonzDy = dfdy(in.photonzModelPosition);
                float3 photonzR1 = cross(photonzDy, photonzN), photonzR2 = cross(photonzN, photonzDx);
                float photonzDet = dot(photonzDx, photonzR1);
                photonzTilt = (photonzR1 * photonzRise.x + photonzR2 * photonzRise.y) * sign(photonzDet) / max(abs(photonzDet), 1e-20);
            }
            _surface.diffuse.rgb = mix(photonzBase, photonzMetal, photonzBare < 1.0 ? photonzBare : 0.0);
            if (photonzBare < 1.0) { _surface.metalness *= photonzBare; }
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
inline float pzBoardEndAsCut(int2 row, int k, float from, uint salt) {
    return float(k) + from + (pzRand3(int3(row, k), salt + 2u).x - 0.5) * 0.26;
}
/// The three ends of row `n` about the place `e`.
inline float3 pzBoardEndsNear(int2 n, float e, float from, uint salt) {
    int k = int(floor(e - from + 0.5));
    return float3(pzBoardEndAsCut(n, k - 1, from, salt), pzBoardEndAsCut(n, k, from, salt), pzBoardEndAsCut(n, k + 1, from, salt));
}
/// How far `at` is from the nearest of the six ends beside it.
inline float pzEndGap(float at, float3 a, float3 b) {
    float3 off = min(abs(at - a), abs(at - b));
    return min(min(off.x, off.y), min(off.z, 1.0));
}
/// The better place (`x`, and `y` its gap) for the end that fell at `e`: the
/// one so far, or a tenth either side of the end `by`.
inline float2 pzBetterEnd(float2 best, float e, float by, float3 a, float3 b) {
    for (int way = 0; way < 2; way++) {
        float at = by + (way == 0 ? 0.1 : -0.1);
        if (abs(at - e) > 0.1001) continue;
        float gap = pzEndGap(at, a, b);
        bool clear = gap >= 0.0999, had = best.y >= 0.0999;
        if ((clear && (!had || abs(at - e) < abs(best.x - e))) || (!clear && !had && gap > best.y)) best = float2(at, gap);
    }
    return best;
}
/// `from` is where the row and the rows either side of it start (own, next,
/// before), worked out once for all the ends a point asks about.
///
/// Called and not copied in (as `pzNoiseI` and `pzFibre` are): written out at
/// each of the fifty places a wood asks, they made a surface too big for the
/// graphics chip to run many of at once, and twenty wood floors took 28 ms a
/// frame against 7 (2026-12-21).
static __attribute__((noinline)) float pzBoardEnd(int2 row, int k, float3 from, uint salt) {
    float e = pzBoardEndAsCut(row, k, from.x, salt);
    if ((row.x & 1) == 0) return e;
    float3 a = pzBoardEndsNear(row + int2(1, 0), e, from.y, salt), b = pzBoardEndsNear(row - int2(1, 0), e, from.z, salt);
    // Most ends are clear where they are, and nothing is nearer.
    if (pzEndGap(e, a, b) >= 0.0999) return e;
    // Clear and nearest wins; else the clearest.
    float2 best = float2(e, pzEndGap(e, a, b));
    best = pzBetterEnd(best, e, a.x, a, b); best = pzBetterEnd(best, e, a.y, a, b); best = pzBetterEnd(best, e, a.z, a, b);
    best = pzBetterEnd(best, e, b.x, a, b); best = pzBetterEnd(best, e, b.y, a, b); best = pzBetterEnd(best, e, b.z, a, b);
    return best.x;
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
static __attribute__((noinline)) float pzNoiseI(float3 x) {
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

/// Noise drawn out along `x` as fibres are: each fibre's cells begin at a
/// place of their own, so no two end side by side the way a grid's would.
static __attribute__((noinline)) float pzFibre(float3 p) {
    float2 q = floor(p.yz), f = fract(p.yz); f = f * f * (3.0 - 2.0 * f);
    float v[4];
    for (int k = 0; k < 4; k++) {
        int2 c = int2(q) + int2(k & 1, k >> 1);
        float u = p.x + pzRand3(int3(c, 7), 92u).x * 61.0;
        float i = floor(u), g = u - i; g = g * g * (3.0 - 2.0 * g);
        v[k] = mix(pzRand3(int3(int(i), c), 93u).x, pzRand3(int3(int(i) + 1, c), 93u).x, g);
    }
    return mix(mix(v[0], v[1], f.x), mix(v[2], v[3], f.x), f.y);
}

/// The log a board was cut from, in rings from the board's middle: a point
/// on its heart and the way its heart runs.
struct PzLog { float3 heart; float3 axis; };

/// Where the heart lies for the cut in `w6` (`MaterialPatternShader.woodEntries`)
/// of a board `hw` rings from middle to edge, from its random numbers: below
/// it for plain sawn (wide arches), beside it for quarter sawn (straight
/// lines, the face along the rays), between for rift; for end grain the heart
/// runs out of the face. `taper` is how fast the log narrows, which is what
/// brings one ring after another up through a plain sawn face.
inline PzLog pzLogFor(float4 w6, float taper, float3 r0, float3 r1, float hw) {
    int flags = int(w6.y + 0.5);
    int cut = flags & 3;
    bool nodes = ((flags >> 6) & 1) != 0;
    if (nodes) cut = 1;
    PzLog l;
    float side = r0.y > 0.5 ? 1.0 : -1.0;
    float farD = hw * (1.0 + r1.x * r1.x * 5.0);
    // Mostly one way along the board, now and then nearly level.
    float up = (r1.z > 0.5 ? 1.0 : -1.0) * taper * (0.35 + 1.3 * abs(r1.z - 0.5) * 2.0);
    float over = (r1.y - 0.5) * taper * 0.5;
    // The face a board shows is its top, `hw` above its middle: the heart
    // is placed from there.
    if (cut == 0) {
        l.heart = float3(0, (r0.z - 0.5) * 1.3 * hw, hw - farD);
        l.axis = normalize(float3(1, over, up));
    } else if (cut == 1) {
        l.heart = float3(0, side * (hw * 1.3 + farD * 0.8), hw + (r0.z - 0.5) * 0.15 * hw);
        l.axis = normalize(float3(1, up * 0.2, over * 0.3));
    } else if (cut == 2) {
        float a = 0.6 + r1.y * 0.4;
        float d = hw * 1.4 + farD * 0.8;
        l.heart = float3(0, side * d * sin(a), hw - d * cos(a));
        l.axis = normalize(float3(1, over * 0.5, up * 0.25));
    } else {
        l.heart = float3((r0.z - 0.5) * hw, -(hw * 1.4 + farD * 0.6), 0);
        l.axis = normalize(float3(over, up * 0.2, 1));
    }
    return l;
}

/// How much of a detail `size` across survives a pixel `px` across.
inline float pzSeen(float size, float px) { return saturate((size / max(px, 1e-6) - 0.6) * 0.9); }

/// The two noises where a detail is seen by `seen` of its strength: the
/// middle, and no work, where a pixel has swallowed it. Most of a wood is
/// finer than a pixel in any view that shows a whole room.
inline float pzFibreAt(float3 p, float seen) { return seen > 0.0 ? pzFibre(p) : 0.5; }
inline float pzNoiseAt(float3 p, float seen) { return seen > 0.0 ? pzNoiseI(p) : 0.5; }
/// And fading there as it goes.
inline float pzNoiseTo(float3 p, float seen) { return seen > 0.0 ? 0.5 + (pzNoiseI(p) - 0.5) * seen : 0.5; }

/// Wood grown from a species' numbers (`WoodSpecies.Numbers`, packed by
/// `MaterialPatternShader.woodEntries` into `w6`, `w7`, `w9` and `w10`) at
/// `P`, in rings (the board's own frame: along, across, out of the face), on
/// a surface facing `ns`: growth rings round the log's heart (`lg`), each
/// year its own width and strength, their edges feathered along the fibres as
/// a saw leaves them; the late wood a line, a swell or a hard band; rays as
/// thin radial sheets, so a quarter sawn face lies along them and shows
/// flecks while a plain face cuts them into short dashes; pores in the early
/// wood; fine fibre and slow streaks of tone along the grain; knots, branches
/// out of the heart that the rings bend round; a figure; wear. `hb` is how
/// far the board reaches from its middle, `id` and `salt` its random numbers,
/// `pixelR` how many rings a pixel spans (0 whole) and `tone` its own shade,
/// -1 to 1. Returns how dark it is (0 the pale wood, 1 the dark), how much
/// lower it stands (0 to 1), how much lighter or darker (`z`) and how much
/// warmer (`w`) it is than its two colours.
inline float4 pzWood(float3 P, float3 ns, PzLog lg, float3 hb, int3 id, uint salt, float warp,
                     float4 w6, float4 w7, float4 w9, float4 w10, float pixelR, float tone) {
    int flags = int(w6.y + 0.5);
    int figure = (flags >> 2) & 3;
    int worn = (flags >> 4) & 3;
    bool nodes = ((flags >> 6) & 1) != 0;
    float rays = w6.z, knots = w6.w, pores = w7.x, late = w7.y, spread = w7.z;
    float mm = max(w9.y, 0.1), line = w9.z, swell = w9.w;
    float fibre = w10.x, wander = w10.z, streaky = w10.w;
    float3 rg = pzRand3(id, salt + 9u);
    float3 go = rg * 400.0 + 19.0;
    float pxm = pixelR * mm;
    float on = 0.0, shade = tone * spread, loss = 0.0;
    float warm = (rg.x - 0.5) * spread * 1.4;

    if (nodes) {
        // Bamboo: strips glued side by side, each its own shade, straight
        // dark fibres, and a node, an uneven band across, every 25 cm or so.
        float3 B = P * mm;
        float wide = max(hb.y * 2.0 * mm / max(round(hb.y * 2.0 * mm / 20.0), 1.0), 4.0);
        float at = B.y + hb.y * mm;
        float sid = floor(at / wide);
        float3 rs = pzRand3(int3(id.x, id.y * 64 + int(sid), id.z), salt + 11u);
        float3 rt = pzRand3(int3(id.x, id.y * 64 + int(sid), id.z), salt + 12u);
        float f1 = pzNoiseI(float3(B.x / 160.0, B.y / 0.5, B.z / 0.5) + go + sid * 7.0) - 0.5;
        float f2 = pzNoiseI(float3(B.x / 300.0, B.y / 1.4, B.z / 1.4) + go * 0.7 + sid * 3.0) - 0.5;
        float f3 = pzNoiseI(float3(B.x / 500.0, B.y / 6.0, B.z / 6.0) + go * 0.3 + sid * 5.0) - 0.5;
        on = 0.35 + f1 * 0.5 * pzSeen(0.5, pxm) + f2 * 0.5 * pzSeen(1.4, pxm) + f3 * 0.3;
        shade += (rs.x - 0.5) * 0.24;
        warm += (rs.y - 0.5) * 0.5;
        float Ln = 210.0 + 90.0 * rt.x, off = rs.z * Ln;
        float u = B.x + off + (pzNoiseI(float3(B.y / 3.0, sid, 5.0) + go) - 0.5) * 3.0;
        float nd = u - Ln * round(u / Ln);
        float node = exp(-pow(nd / 1.3, 2.0)) * 0.8 + exp(-pow((nd - 4.0) / 3.0, 2.0)) * 0.35;
        node *= 0.35 + 0.65 * rt.y;
        on += node * 0.9 - exp(-pow((nd + 5.0) / 4.0, 2.0)) * 0.1;
        float edge = min(at - sid * wide, (sid + 1.0) * wide - at);
        on += (1.0 - smoothstep(0.0, 0.25 + pxm * 0.5, edge)) * 0.3 * pzSeen(0.6, pxm * 0.5);
        return float4(saturate(on), saturate(node * 0.3 + f1 * 0.1 + 0.05), shade, warm);
    }

    // The log's own measure: how far along its heart, and the way out. A
    // log sweeps and bends, so its heart wanders slowly along its length.
    float3 d = P - lg.heart;
    float alongLog = dot(d, lg.axis) * mm;
    int cut = flags & 3;
    float2 bend = float2(pzNoiseI(float3(alongLog / 420.0, 3.0, 0) + go) - 0.5,
                         pzNoiseI(float3(alongLog / 420.0, 7.0, 0) + go) - 0.5)
                + 0.35 * float2(pzNoiseI(float3(alongLog / 130.0, 3.0, 9.0) + go) - 0.5,
                                pzNoiseI(float3(alongLog / 130.0, 7.0, 9.0) + go) - 0.5);
    // Angles round the heart are from the way out to the board's middle, so
    // where they come round to the start is never on the board.
    float3 e1 = normalize(-lg.heart - lg.axis * dot(-lg.heart, lg.axis) + float3(1e-5, 2e-5, 3e-5));
    float3 e2 = cross(lg.axis, e1);
    // Out of the face it leans less than it does in it: an arch is the taper
    // of the log coming through, and a heart that swung would break the arches
    // into islands.
    // And no board is sawn dead along it: its lines run off a degree or so.
    if (cut != 3) d += e2 * (alongLog / mm) * (rg.z - 0.5) * 0.05;
    d += (e1 * bend.x * (cut == 0 ? 1.6 : 1.2) + e2 * bend.y * (cut == 0 ? 5.0 : 2.0)) * wander;
    // The whole wood weaves, fibre and ring together, so every streak below
    // follows the figure instead of ruling lines across it.
    {
        float2 q = float2(dot(d, e1), dot(d, e2)) * mm;
        float s70 = pzSeen(70.0, pxm), s24 = pzSeen(24.0, pxm);
        float2 weave = (float2(pzNoiseTo(float3(alongLog / 330.0, q / 70.0) + go * 1.9, s70),
                               pzNoiseTo(float3(alongLog / 330.0, q / 70.0) + go * 2.7, s70)) - 0.5) * float2(1.5 + 1.5 * wander, 16.0)
                     + (float2(pzNoiseTo(float3(alongLog / 95.0, q / 24.0) + go * 3.1, s24),
                               pzNoiseTo(float3(alongLog / 95.0, q / 24.0) + go * 3.7, s24)) - 0.5) * float2(0.5, 4.5);
        d += (e1 * weave.x + e2 * weave.y) / mm * (0.15 + 0.85 * wander);
    }
    float ax = dot(d, lg.axis);
    float3 radial = d - lg.axis * ax;
    float r = length(radial);
    float3 wr = radial / max(r, 1e-5);
    // Millimetres along the grain and in the two directions across it.
    float3 F = float3(ax, dot(radial, e1), dot(radial, e2)) * mm;
    float theta = atan2(F.z, F.y);
    float rBoard = length(-lg.heart - lg.axis * dot(-lg.heart, lg.axis));
    // Rings closer than a pixel fade to their average, never sparkle; a
    // hard line is softened to the pixel, never stepped.
    float alongFace = length(wr - ns * dot(ns, wr));
    float px = alongFace * pixelR;
    float ringSeen = pixelR <= 0.0 ? 1.0 : saturate((1.0 / max(px, 1e-5) - 1.0) * 0.5);
    float wavers = saturate(ringSeen * 8.0);
    // The rings waver as the tree swayed (metres long), buckle (centimetres)
    // and feather along the fibres: a cell ends here, the next one there.
    // Where a face cuts the rings at a slant those small steps are drawn out
    // along the board, which is what makes an arch ragged and not ruled.
    float rr = r + (pzNoiseTo(float3(F.x / 1400.0, F.yz / 60.0) + go, wavers) - 0.5) * (0.5 + warp * 0.6) * (0.4 + wander)
                 + (pzNoiseTo(float3(F.x / 420.0, F.yz / 17.0) + go * 1.7, wavers) - 0.5) * (0.12 + 0.2 * wander)
                 + ((pzNoiseTo(float3(F.x / 190.0, F.yz / 5.0) + go * 0.6, wavers) - 0.5) * 0.05
                    + (pzFibreAt(float3(F.x / 34.0, F.yz / 1.1) + go * 1.1, pzSeen(1.1, pxm)) - 0.5) * 0.05 * pzSeen(1.1, pxm)
                    + (pzFibreAt(float3(F.x / 12.0, F.yz / 0.5) + go * 0.9, pzSeen(0.5, pxm)) - 0.5) * 0.06 * pzSeen(0.5, pxm))
                   * (1.0 - 0.6 * late);
    if (figure == 2) {
        // Burl: grain twisted every way round knots of buds.
        float3 q = P * mm;
        float3 w = float3(pzFbmI(q / 45.0 + go), pzFbmI(q / 45.0 + go * 1.3), pzFbmI(q / 45.0 + go * 1.7)) - 0.5;
        rr = (pzFbmI(q / 42.0 + w * 3.4 + go) - 0.5) * 30.0 + (pzNoiseI(q / 6.0 + w * 9.0 + go * 1.3) - 0.5) * 1.6;
        // Its fibres run every way, so no streak runs along it.
        F = q + w * 90.0;
        F.x *= 12.0;
    }
    // Knots: branches out of the heart, wider further out, that the rings
    // bend round, each a dark eye with rings of its own: no more than one in
    // each half metre of log.
    float knot = 0.0, ember = 0.0;
    // A quarter or rift sawn board is cut clear of them, and an end is sawn
    // between them: one there would lie along the face as a spike.
    if (knots > 0.0 && cut == 0) {
        float each = 420.0 / mm;
        float3 outward = normalize(-lg.heart - lg.axis * dot(-lg.heart, lg.axis) + float3(1e-5));
        float3 side = cross(lg.axis, outward);
        float cell = floor(P.x / each);
        for (int i = -1; i <= 1; i++) {
            int3 kid = int3(id.x * 31 + int(cell) + i, id.y, id.z);
            float3 kr = pzRand3(kid, salt + 20u), kq = pzRand3(kid, salt + 30u);
            if (kr.x >= knots * 0.8) continue;
            float xk = (cell + float(i) + 0.15 + 0.7 * kr.y) * each;
            float tw = (kr.z - 0.5) * 2.0 * asin(min(hb.y / max(rBoard, hb.y * 1.05), 0.95));
            float3 B = normalize(outward * cos(tw) + side * sin(tw) + lg.axis * (0.15 + 0.3 * kq.z));
            float3 O = lg.heart + lg.axis * (dot(float3(xk, 0, 0) - lg.heart, lg.axis) - 0.3 * rBoard);
            float3 v = P - O;
            float t = dot(v, B);
            if (t <= 0.0) continue;
            float3 off = v - B * t;
            float perp = length(off);
            float Rk = min(t * 0.09, (3.0 + kq.x * kq.x * 13.0) / mm);
            // Never quite round.
            float ang = atan2(dot(off, lg.axis), dot(off, cross(B, lg.axis)));
            perp *= 1.0 + (pzNoiseI(float3(cos(ang), sin(ang), kq.y * 40.0) * 1.7 + go) - 0.5) * 0.45;
            // Longer along the grain than across it is the pull of the knot.
            float2 pull = float2(dot(off, lg.axis) * 0.55, dot(off, cross(B, lg.axis)));
            float near = length(pull) / max(Rk, 1e-3);
            float swirl = exp(-pow(near / 2.0, 2.0));
            rr += swirl * (1.5 + kq.y * 2.0 + Rk * 0.5);
            ember = max(ember, exp(-pow(near / 1.7, 2.0)));
            float body = smoothstep(Rk + 0.12 + pixelR, Rk - 0.12 - pixelR, perp);
            float kring = pzNoiseI(float3(perp * 3.2, kq.z * 90.0, ang * 0.5) + go);
            float bark = exp(-pow((perp - Rk) / (0.35 + pixelR * 0.6), 2.0)) * (kq.y > 0.45 ? 1.0 : 0.35);
            float split = smoothstep(0.06 + pixelR * 0.3, 0.0, abs(dot(off, cross(B, normalize(lg.axis + side * (kq.x - 0.5))))))
                        * smoothstep(Rk, Rk * 0.3, perp) * step(0.5, kq.x);
            knot = max(knot, mix(0.8, 1.0, smoothstep(3.0, 9.0, Rk * mm)) * max(body * (0.5 + 0.4 * kring + 0.2 * (1.0 - perp / max(Rk, 1e-3))), max(bark, split)));
        }
    }
    // Small flaws, one here and there: pin knots and gum flecks, dark, that
    // the lines bend round, and a pale scar.
    float flaw = 0.0, scar = 0.0, flawSeen = pzSeen(5.0, pxm);
    if (flawSeen > 0.0) {
        float3 cell = float3(F.x / 60.0, F.yz / 34.0), at = floor(cell);
        for (int i = 0; i < 2; i++) {
            float3 fr = pzRand3(int3(at) + int3(id.x * 13, id.y * 7, i * 5), salt + 90u), fq = pzRand3(int3(at) + int3(id.x * 13, id.y * 7, i * 5), salt + 91u);
            if (fq.x > 0.16 + 0.8 * knots) continue;
            float3 v = (cell - at - (0.15 + 0.7 * fr)) * float3(60.0, 34.0, 34.0);
            bool pale = fq.z > 0.6;
            float size = pale ? 0.22 : 0.35 + 1.3 * fq.y * fq.y * fq.y, longer = pale ? 10.0 + 60.0 * fq.y : 1.0 + 5.0 * fq.z;
            float far = length(float3(v.x / longer, v.yz)) / size + (pzNoiseI(float3(v * 1.6) + fr * 50.0) - 0.5) * 0.8;
            float mark = smoothstep(1.0 + pxm * 0.4 / size, 0.6, far) * flawSeen;
            if (pale) { scar = max(scar, mark); continue; }
            flaw = max(flaw, mark);
            rr += exp(-dot(float3(v.x * 0.4, v.yz), float3(v.x * 0.4, v.yz)) / (size * size * 9.0 + 2.0)) * 0.55 * size * flawSeen;
        }
    }
    // Uneven years: each ring its own width, and its own strength, runs of
    // good years and bad ones.
    float even = ringSeen + streaky;
    float yr = rr + (pzNoiseAt(float3(rr * 0.31, go.x, go.y), even) - 0.5) * 1.5
                  + (pzNoiseAt(float3(rr * 0.11, go.y, go.z), even) - 0.5) * 7.0;
    float year = floor(yr), ph = yr - year;
    float3 ry = pzRand3(int3(int(year), id.y, id.z ^ id.x), salt + 13u);
    float spell = pzNoiseAt(float3(yr * 0.17, go.z, go.x), ringSeen);
    float strong = saturate(0.4 + 0.75 * ry.x * (0.4 + 1.2 * spell));
    // Some years hardly show, so the lines that do never come evenly.
    float3 rv = pzRand3(int3(int(year), id.y, id.z ^ id.x), salt + 14u);
    float shows = smoothstep(0.12, 0.45, rv.x);
    strong *= mix(1.0, 0.12 + 1.05 * shows, saturate(wander * 0.8));
    float w = 0.05 + 0.07 * ry.y;
    // The line at a year's end: it darkens up to it and stops short.
    float stop = 1.0 - smoothstep(1.0 - max(0.09, px * 0.7), 1.0, ph);
    float thin = exp((ph - 1.0) / max(w, px * 0.6)) * stop;
    float band = smoothstep(0.62 - 0.18 * ry.z - max(0.12, px), 0.9, ph) * stop;
    float soft = pow(ph, 3.0) * stop;
    float ring = thin * line + band * late + soft * swell * 0.4;
    ring = mix((line * 0.09 + late * 0.24 + swell * 0.10), ring * mix(1.0, strong, 0.3 + 0.2 * line), ringSeen);
    // No two years grew the same wood: each its own depth and its own hue.
    {
        float3 rn = pzRand3(int3(int(year) + 1, id.y, id.z ^ id.x), salt + 13u);
        float into = smoothstep(1.0 - max(mix(0.5, 0.07, shows), px * 0.7), 1.0, ph);
        float own = (mix(ry.z, rn.z, into) - 0.5) * ringSeen;
        on += own * (0.08 + 0.42 * swell);
        warm += (mix(ry.y, rn.y, into) - 0.5) * ringSeen * (0.45 + 1.8 * streaky);
        // And its fibres run redder and yellower, at one brightness.
        warm += (pzFibreAt(float3(F.x / 70.0, F.yz / 1.3) + go * 7.3, pzSeen(1.3, pxm)) - 0.5) * (0.35 + streaky) * pzSeen(1.3, pxm)
              + (pzNoiseTo(float3(F.x / 210.0, F.yz / 5.0) + go * 7.9, pzSeen(5.0, pxm)) - 0.5) * (0.2 + 1.3 * streaky);
    }
    // A line comes and goes along its length.
    float broken = pzFibreAt(float3(F.x / 45.0, F.yz / 2.6) + go * 2.1, ringSeen);
    // A year's dark is made of fibres, so its edge is a row of crisp ticks
    // and never an airbrushed fade.
    float tick = smoothstep(0.38, 0.6, pzFibreAt(float3(F.x / 8.0, F.yz / 0.7) + go * 2.6, pores * pzSeen(0.8, pxm)));
    float ticks = mix(1.0, 0.62 + 0.7 * tick, pzSeen(0.8, pxm));
    float comb = smoothstep(0.35, 0.62, pzFibreAt(float3(F.x / 38.0, F.yz / 1.9) + go * 1.3, pores * pzSeen(2.0, pxm)));
    ticks *= mix(1.0, 0.85 + 0.28 * comb, pzSeen(2.0, pxm));
    // Open pored woods most: a fine pored one keeps its line whole.
    ticks = mix(1.0, ticks, saturate(pores * 1.5) * (1.0 - 0.6 * saturate(line * thin * 2.0)));
    on += ring * mix(1.0, 0.45 + 1.1 * broken, 0.28 * ringSeen) * ticks;
    loss += (band * late * 0.25 + soft * 0.05) * ringSeen;
    on += flaw * 0.75 - scar * 0.6;
    warm += flaw * 0.4;
    // Nowhere is wood evenly grained: its pores and fibres crowd in one place
    // and thin out in the next.
    float dense = 0.65 + 0.7 * smoothstep(0.2, 0.8, pzNoiseTo(float3(F.x / 150.0, F.yz / 8.0) + go * 8.3, pzSeen(8.0, pxm)));
    // Fibre, fine and coarse, long along the grain: the streaks that make
    // wood look like wood at any distance.
    float f1 = pzFibreAt(float3(F.x / 60.0, F.yz / 0.45) + go * 0.3, pzSeen(worn == 2 ? 0.6 : 0.45, pxm)) - 0.5;
    float f1b = pzFibreAt(float3(F.x / 30.0, F.yz / 1.15) + go * 1.4, pzSeen(1.7, pxm)) - 0.5;
    float speck = pzNoiseAt(float3(F.x / 3.0, F.yz / 1.2) + go * 1.8, pzSeen(1.7, pxm)) - 0.5;
    float f2 = pzFibreAt(float3(F.x / 120.0, F.yz / 2.1) + go * 0.8, pzSeen(2.6, pxm)) - 0.5;
    float f3 = pzNoiseTo(float3(F.x / 420.0, F.yz / 7.0) + go * 0.5, pzSeen(7.0, pxm)) - 0.5;
    float f4 = pzNoiseTo(float3(F.x / 800.0, F.yz / 28.0) + go * 0.4, pzSeen(28.0, pxm)) - 0.5;
    on += fibre * (f1 * 0.4 * pzSeen(0.45, pxm) + (f1b * 0.08 + speck * 0.06) * pzSeen(1.7, pxm) 
                   + f2 * (0.14 + 0.75 * (1.0 - pzSeen(0.95, pxm))) * pzSeen(2.6, pxm) + f3 * (0.12 + 0.35 * (1.0 - pzSeen(1.3, pxm))));
    // And single fibres, crisp hair lines a few centimetres long with short
    // ends among them, in every wood and at every distance a pixel can still
    // hold one: most of what a scan of a board measures as contrast.
    float d1 = 0.7 - smoothstep(0.0, 0.22, abs(pzFibreAt(float3(F.x / 85.0, F.yz / 1.5) + go * 2.3, pzSeen(0.95, pxm)) - 0.5));
    float d2 = pzNoiseAt(float3(F.x / 0.8, F.yz / 0.36) + go * 2.9, pzSeen(0.55, pxm)) + pzFibreAt(float3(F.x / 2.4, F.yz / 0.5) + go * 3.3, pzSeen(0.55, pxm)) - 1.0;
    float d3 = 0.72 - smoothstep(0.0, 0.2, abs(pzFibreAt(float3(F.x / 90.0, F.yz / 3.4) + go * 3.9, pzSeen(2.2, pxm)) - 0.5));
    // And pale fibres among them, catching the light.
    on -= fibre * 0.22 * dense * smoothstep(0.62, 0.74, pzFibreAt(float3(F.x / 55.0, F.yz / 0.75) + go * 6.1, pzSeen(0.75, pxm))) * pzSeen(0.75, pxm);
    // The year's line is a row of pores as much as a colour: dark dots and
    // dashes strung along it, crowded here and gone there.
    if (pores * pzSeen(0.55, pxm) * ringSeen > 0.0) {
        float near = exp(-abs(ph - 0.97) / max(0.05, px * 0.5)) + exp(-ph / max(0.05, px * 0.5));
        float dots = smoothstep(0.58, 0.68, pzFibre(float3(F.x / 2.8, F.yz / 0.5) + go * 5.3));
        float crowd = smoothstep(0.3, 0.7, pzNoiseI(float3(F.x / 55.0, yr * 0.9, theta * 9.0) + go * 2.2));
        on += near * dots * crowd * (0.15 + 0.6 * line) * saturate(pores * 2.0) * strong * pzSeen(0.55, pxm) * ringSeen;
    }
    // Its cells, open to the eye: tiny dashes, sharp ended, everywhere.
    float cells = dense * smoothstep(0.56, 0.7, pzFibreAt(float3(F.x / 2.6, F.yz / 0.42) + go * 4.1, pzSeen(0.7, pxm))) - 0.3;
    on += cells * (0.05 + 0.3 * pores * (1.0 - 0.8 * pores)) * pzSeen(0.7, pxm);
    on += fibre * (d1 * 0.07 * pzSeen(0.95, pxm) + d2 * 0.42 * (0.4 + 0.6 * dense) * pzSeen(0.55, pxm)) + fibre * d3 * (0.03 + 0.05 * pores + 0.2 * (1.0 - pzSeen(0.95, pxm))) * pzSeen(2.2, pxm);
    shade -= fibre * d2 * 0.05 * pzSeen(0.55, pxm);
    loss += fibre * (f1 + 0.5) * 0.12 * pzSeen(0.45, pxm);
    // Its colour drifts along it, and a few years carry a dark mineral
    // streak (walnut, teak).
    shade += (f4 * 0.14 + f3 * 0.03) * (0.5 + spread);
    warm += (f4 * 0.9 + f3 * 0.6) * (0.12 + streaky);
    // Its colour is never one hue: redder and yellower patches a hand wide,
    // and the late wood cooler than the wood it grew in.
    warm += (pzNoiseTo(float3(F.x / 170.0, F.yz / 15.0) + go * 3.3, pzSeen(15.0, pxm)) - 0.5) * (0.2 + 1.8 * streaky) - ring * (0.1 + 0.4 * streaky) * ringSeen;
    if (streaky > 0.0) {
        float m = pzNoiseI(float3(F.x / 900.0, yr * 0.42, theta * 1.5) + go * 0.2);
        on += streaky * smoothstep(0.55, 0.95, m) * (0.3 + 0.6 * f2 * pzSeen(2.6, pxm));
    }
    // Sapwood: on some boards the outer rings are paler.
    float3 r2 = pzRand3(id, salt + 6u);
    if (r2.y < spread * 0.45) {
        float rSap = rBoard + (r2.z - 0.3) * hb.y * 2.0;
        float sap = smoothstep(rSap - 2.0, rSap + 2.0, rr);
        shade += sap * 0.1 * (0.5 + spread);
        on *= 1.0 - 0.45 * sap;
        warm -= sap * 0.5;
    }
    // Rays: thin sheets out from the heart, a ring or so apart round it, a
    // few rings to a dozen tall along it.
    if (rays > 0.0) {
        // Each ray its own lens, tilted a little off the radial, so a face
        // that lies almost along them (quarter sawn) cuts each in a fleck
        // of its own at its own place, and a face across them (plain sawn)
        // cuts them into short dashes.
        float tA = theta * r;
        // The fibres weave, so a face runs in and out of ray after ray.
        tA += (pzNoiseI(float3(F.x / 60.0, F.yz / 45.0) + go * 1.5) - 0.5) * 3.0;
        float S = 1.1, L = 16.0;
        float it = floor(tA / S);
        float3 tdir = cross(lg.axis, wr);
        float tanFace = length(tdir - ns * dot(ns, tdir));
        float ray = 0.0, rayFade = pixelR <= 0.0 ? 1.0 : saturate((S / max(pixelR * tanFace, 1e-5) - 1.0) * 0.5);
        for (int j = -1; j <= 1 && rayFade > 0.0; j++) {
            float k = it + float(j);
            float3 rc = pzRand3(int3(int(k), 0, id.z), salt + 40u);
            float tall = 3.0 + rays * 9.0 * (0.3 + rc.y);
            float ir = floor(r / L + rc.x);
            float rcen = (ir + 0.5 - rc.x) * L;
            float ia = floor(ax / tall + rc.z * 7.0);
            float3 rh = pzRand3(int3(int(k), int(ia), int(ir)), salt + 41u);
            if (rh.y >= 0.8) continue;
            float slope = (rh.z - 0.5) * 0.14;
            float u = fract(ax / tall + rc.z * 7.0) * 2.0 - 1.0;
            float v = (r - rcen) / (L * 0.5);
            float ragged = 0.35 + 1.3 * pzNoiseI(float3(ax * 0.9, r * 1.1, k) + go);
            float halfT = (0.05 + 0.24 * rh.x * rh.x) * rays * ragged * sqrt(max(1.0 - u * u, 0.0)) * sqrt(max(1.0 - v * v, 0.0));
            float cT = (k + 0.2 + 0.6 * rc.y) * S;
            float dt = abs(tA + (r - rcen) * slope - cT);
            float aa = pixelR <= 0.0 ? 0.005 : max(pixelR * (abs(slope) + tanFace) * 0.7, 0.005);
            ray = max(ray, saturate((halfT - dt) / aa + 0.5) * saturate(halfT / aa * 2.0) * (0.55 + 0.45 * rh.x));
        }
        ray = mix(0.05 * rays, ray, rayFade);
        // A fleck is pale and satin; a dash a little darker.
        float across = abs(dot(ns, wr));
        on = mix(on, mix(0.02, 0.6, across), ray * rays * mix(0.8, 0.35, across));
        shade += ray * rays * mix(0.15, -0.02, across);
    }
    // Pores: oak's and ash's open in the early wood, maple's fine all
    // through; long dashes along the grain, dots on an end.
    if (pores > 0.0) {
        float early = mix(0.55, 1.15 * (1.0 - smoothstep(0.06, 0.34, ph)), saturate(pores * 1.4)) * mix(1.0, 0.5 + strong, 0.6);
        float n1 = pzFibreAt(float3(F.x / 3.4, F.yz / 0.34) + go, pzSeen(0.4, pxm));
        float n2 = pzFibreAt(float3(F.x / 10.0, F.yz / 0.66) + go * 1.9, pzSeen(1.0, pxm));
        // Seen from further off they run together into broken streaks.
        float pore = mix(0.2, smoothstep(0.6, 0.8, n1), pzSeen(0.4, pxm)) * 0.6
                   + mix(0.25, smoothstep(0.5, 0.64, n2), pzSeen(1.0, pxm)) * mix(0.3, 0.55, saturate(pores * 1.6 - 0.6));
        pore *= mix(mix(0.4, 0.25, pores), early, max(ringSeen, 0.0)) * mix(sqrt(pores) * 0.8, pores, saturate(pores * 1.4));
        pore *= mix(dense, 1.0, saturate(pores * 0.7));
        on += pore * 0.5;
        loss += pore * 0.6;
    }
    if (figure == 1) {
        // Curly: the fibres wave, so bands across the grain catch the light
        // and lose it as you move.
        float lambda = 9.0 + 9.0 * rg.y;
        float curl = sin(6.2831853 * F.x / lambda + 9.0 * pzNoiseI(float3(F.x / 70.0, F.yz / 60.0) + go) + 2.5 * pzNoiseI(float3(F.x / 25.0, F.yz / 14.0) + go * 1.2));
        // Strong in patches, faint between.
        float patch = smoothstep(0.25, 0.6, pzNoiseI(float3(F.x / 200.0, F.yz / 40.0) + go * 1.4));
        shade += curl * 0.075 * patch;
        loss += (curl * 0.5 + 0.5) * 0.4 * patch;
    }
    if (figure == 2) {
        // A burl's eyes: tiny dark knots crowded in clusters, no two alike.
        float3 q = P * mm / 7.0;
        float thick = smoothstep(0.45, 0.72, pzFbmI(q / 6.0 + go));
        shade += (pzFbmI(q / 5.0 + go * 1.6) - 0.5) * 0.35;
        warm += (pzFbmI(q / 7.0 + go * 0.7) - 0.5) * 1.6;
        float2 c0 = floor(q.xy);
        for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
            float2 c = c0 + float2(i, j);
            float3 er = pzRand3(int3(int2(c), int(floor(q.z)) + id.x * 7), salt + 60u);
            if (er.x > thick * 0.75) continue;
            float3 es = pzRand3(int3(int2(c), int(floor(q.z)) + id.x * 7), salt + 61u);
            float far = length(q.xy - (c + er.yz)) / (0.12 + 0.3 * es.x * es.x);
            knot = max(knot, max(smoothstep(1.0, 0.4, far) * (0.5 + 0.45 * es.y), exp(-pow((far - 1.5) / 0.4, 2.0)) * 0.25));
        }
    }
    // The end of a board drinks its finish: darker, its fibres seen end on.
    float endOn = smoothstep(0.6, 0.95, abs(dot(ns, lg.axis)));
    if (endOn > 0.0) {
        on += endOn * 0.12;
        shade -= endOn * 0.1;
        // Checks run out from the heart where the end dried first.
        float spoke = theta / 6.2831853 * 11.0 + (pzNoiseI(float3(r * 0.05, go.x, 3.0)) - 0.5) * 0.3
                    + (pzNoiseI(float3(r * 0.5, go.x, 9.0)) - 0.5) * 0.03;
        float3 cr = pzRand3(int3(int(floor(spoke)) , id.y, id.z), salt + 80u);
        float gap = abs(fract(spoke) - 0.5) / 11.0 * 6.2831853 * r * mm;
        float open = (0.2 + 0.9 * cr.y) * smoothstep(0.0, 6.0, r) * smoothstep(cr.z * hb.y * 1.6, 0.0, r - 6.0);
        float check = cr.x < 0.35 && hb.y * mm > 55.0 ? 1.0 - smoothstep(open, open + 0.3 + pxm, gap) : 0.0;
        on = mix(on, 1.0, check * endOn * 0.9);
        shade -= check * endOn * 0.3;
        loss = max(loss, check * endOn);
    }
    // Round a knot the wood is darker and warmer.
    on += ember * 0.22;
    warm += ember * 0.8;
    on = mix(on, 1.0, saturate(knot));
    shade -= saturate(knot) * 0.22;
    loss = max(loss, saturate(knot) * 0.3);
    if (worn >= 1) {
        // Checks: thin cracks along the grain, where the wood dried.
        float ck = abs(pzNoiseI(float3(F.x / 1100.0, F.yz / 13.0) + go * 0.7) - 0.5);
        float lineW = 0.010 + pxm * 0.006;
        float crack = (1.0 - smoothstep(0.0, lineW, ck)) * smoothstep(0.6, 0.8, pzNoiseI(float3(F.x / 330.0, F.yz / 60.0) + go));
        // Along the grain, so an end shows its own checks instead.
        crack *= 1.0 - endOn;
        on = mix(on, 1.0, crack * 0.85);
        shade -= crack * 0.3;
        loss = max(loss, crack);
        // And grime: broad stains no two boards share.
        shade -= smoothstep(0.45, 0.8, pzFbmI(float3(P.x * mm / 240.0, P.yz * mm / 50.0) + go * 1.2)) * 0.22;
    }
    if (worn == 1) {
        // Scuffs and scratches, every way, and dirt rubbed into its edges.
        float3 q = P * mm;
        for (int i = 0; i < 3; i++) {
            float2 cell = floor(q.xy / 90.0 + float(i) * 0.37);
            float3 a = pzRand3(int3(int2(cell), id.x * 7 + id.y * 13 + id.z + i * 31), salt + 95u), b = pzRand3(int3(int2(cell), id.x * 7 + id.y * 13 + id.z + i * 31), salt + 96u);
            if (a.x > 0.55) continue;
            float2 v = q.xy - (cell - float(i) * 0.37 + 0.2 + 0.6 * a.yz) * 90.0;
            float turn = b.x * 6.2831853;
            float2 u = float2(v.x * cos(turn) + v.y * sin(turn), v.y * cos(turn) - v.x * sin(turn));
            u.y += u.x * u.x * (b.y - 0.5) * 0.02;
            float far = 8.0 + 30.0 * b.y;
            float scratch = smoothstep(0.35 + pxm * 0.6, 0.0, abs(u.y)) * smoothstep(far, far * 0.6, abs(u.x));
            shade += scratch * (b.z > 0.6 ? 0.16 : -0.28) * saturate(0.7 / max(pxm, 0.35));
        }
        float2 rim = (hb.xy - abs(P.xy)) * mm;
        float dirt = exp(-max(min(rim.x, rim.y), 0.0) / (1.2 + 5.0 * pzNoiseI(float3(q.x / 22.0, q.y / 22.0, 3.0) + go)));
        shade -= dirt * 0.3 * pzNoiseI(float3(q.xy / 9.0, 5.0) + go);
        // Nail holes, each with the iron's stain drawn out along the grain.
        float each = 400.0 / mm, cell = floor(P.x / each);
        for (int i = 0; i < 2; i++) {
            float3 nr = pzRand3(int3(id.x * 17 + int(cell), id.y, id.z), salt + 70u + uint(i));
            if (nr.x > 0.16) continue;
            float2 v = (P.xy - float2((cell + 0.1 + 0.8 * nr.y) * each, (nr.z - 0.5) * hb.y * 1.5)) * mm;
            float dn = length(v);
            float hole = smoothstep(2.1, 1.5, dn);
            on = mix(on, 1.0, max(hole, exp(-length(float2(v.x * 0.25, v.y)) / 3.5) * 0.5));
            shade -= hole * 0.35;
            loss = max(loss, hole);
        }
    }
    if (worn == 2) {
        // Weathered: the soft early wood worn away, the late wood standing.
        loss = max(loss, (1.0 - saturate(band + thin)) * 0.75 * ringSeen);
        shade += (f2 * 0.2 + f1 * 0.16) * pzSeen(0.6, pxm);
    }
    // Wood goes a little paler than its own pale as well as darker, or every
    // bright part of a board would be one flat colour.
    on = on < 0.0 ? -0.4 * (1.0 - exp(on * 2.2)) : min(on, 1.0);
    return float4(on, saturate(loss), shade, warm);
}

/// The board a point of a floor is on (`pzBoardAt`): which one, where the
/// point is from its middle along and across it, how far it reaches each
/// way, the way it runs in the floor's plane, and how far off its nearest
/// long side and end are, all in board widths.
struct PzBoard {
    int3 id;
    float2 at;
    float2 half2;
    float2 dir;
    float side, end;
};

/// The boards of a floor laid in one of the patterns floors are laid in
/// (`BoardLayout`) at `p`, in board widths along the run and across it,
/// `L` widths long: 1 herringbone, 2 chevron, 3 basketweave, 4 Versailles
/// panels. Straight boards (0) are laid by `patternAt` itself.
inline PzBoard pzBoardAt(int layout, float2 p, float L) {
    PzBoard b;
    float n = max(round(L), 2.0);
    const float h = 0.70710678;
    if (layout == 1) {
        // Herringbone: each board butts the side of the next, at 45 degrees
        // to the run.
        float2 q = float2(p.x + p.y, p.y - p.x) * h;
        float2 c = floor(q);
        float k = c.x - c.y;
        k -= 2.0 * n * floor(k / (2.0 * n));
        if (k < n) {
            float x0 = c.x - k;
            b.at = float2(q.x - x0 - n * 0.5, q.y - c.y - 0.5);
            b.dir = float2(h, h);
            b.id = int3(int(x0), int(c.y), 0);
        } else {
            float y0 = c.y - (2.0 * n - k - 1.0);
            b.at = float2(q.y - y0 - n * 0.5, -(q.x - c.x - 0.5));
            b.dir = float2(-h, h);
            b.id = int3(int(c.x), int(y0), 1);
        }
        b.half2 = float2(n * 0.5, 0.5);
        b.side = 0.5 - abs(b.at.y);
        b.end = n * 0.5 - abs(b.at.x);
        return b;
    }
    if (layout == 2) {
        // Chevron: ends cut at 45 degrees meet in one straight line.
        float W = L * h;
        float col = floor(p.y / W);
        float up = p.y - col * W;
        bool odd = (int(col) & 1) != 0;
        float slant = odd ? W - up : up;
        float c = (p.x - slant) * h;
        float i = floor(c);
        b.dir = odd ? float2(h, -h) : float2(h, h);
        b.at = float2((up - W * 0.5) / h * (odd ? -1.0 : 1.0), c - i - 0.5);
        if (!odd) b.at.y = -b.at.y;
        // Along the board from its middle, as the saw cut runs across it.
        b.at.x += b.at.y * (odd ? 1.0 : 1.0);
        b.half2 = float2(L * 0.5 + 0.5, 0.5);
        b.side = min(c - i, i + 1.0 - c);
        b.end = min(up, W - up);
        b.id = int3(int(i), int(col), 0);
        return b;
    }
    if (layout == 3) {
        // Basketweave: squares of boards, each square turned from the next.
        float2 c = floor(p / n);
        float2 q = p - c * n;
        bool turned = ((int(c.x) + int(c.y)) & 1) != 0;
        float a = turned ? q.y : q.x, o = turned ? n - q.x : q.y;
        float i = min(floor(o), n - 1.0);
        b.at = float2(a - n * 0.5, o - i - 0.5);
        b.dir = turned ? float2(0, 1) : float2(1, 0);
        b.half2 = float2(n * 0.5, 0.5);
        b.side = 0.5 - abs(b.at.y);
        b.end = n * 0.5 - abs(b.at.x);
        b.id = int3(int(c.x), int(c.y), int(i));
        return b;
    }
    // Versailles: square panels in a frame, a lattice at 45 degrees woven
    // over and under itself, and a square of wood in each of its openings.
    float D = 9.0, S = D + 2.0, g = D * 0.35355339;
    float2 c = floor(p / S);
    float2 q = p - (c + 0.5) * S;
    int pid = int(c.x) * 512 + int(c.y) * 7;
    float in2 = D * 0.5 - max(abs(q.x), abs(q.y));
    if (in2 < 0.0) {
        // The frame: four boards, each butting the next.
        float o = S * 0.5;
        bool level = abs(q.y) > D * 0.5 && !(abs(q.x) > D * 0.5 && q.x * q.y > 0.0);
        float along = level ? q.x : q.y, over = level ? q.y : q.x;
        float sgn = over > 0.0 ? 1.0 : -1.0;
        float mid = level ? -sgn * 0.5 : sgn * 0.5;
        b.at = float2(along - mid, abs(over) - o + 0.5);
        b.dir = level ? float2(1, 0) : float2(0, 1);
        b.half2 = float2((S - 1.0) * 0.5, 0.5);
        b.side = 0.5 - abs(b.at.y);
        b.end = (S - 1.0) * 0.5 - abs(b.at.x);
        b.id = int3(pid, level ? 1 : 2, sgn > 0.0 ? 1 : 2);
        return b;
    }
    float2 a = float2(q.x + q.y, q.y - q.x) * h;
    float2 near = round(a / g), off = a - near * g;
    bool on0 = abs(off.x) < 0.5, on1 = abs(off.y) < 0.5;
    int2 ij = int2(near);
    bool overOne = ((ij.x + ij.y) & 1) == 0;
    if (on0 && (!on1 || overOne)) {
        // A strip that runs along a.y, on top where i + j is even.
        float par = (ij.x & 1) == 0 ? 1.0 : 0.0;
        float k = floor((a.y / g - par) * 0.5);
        float mid = (2.0 * k + par + 1.0) * g;
        b.at = float2(a.y - mid, -off.x);
        b.dir = float2(-h, h);
        b.half2 = float2(g - 0.5, 0.5);
        b.id = int3(pid, 16 + ij.x, 32 + int(k));
    } else if (on1) {
        float par = (ij.y & 1) == 0 ? 0.0 : 1.0;
        float k = floor((a.x / g - par) * 0.5);
        float mid = (2.0 * k + par + 1.0) * g;
        b.at = float2(a.x - mid, off.y);
        b.dir = float2(h, h);
        b.half2 = float2(g - 0.5, 0.5);
        b.id = int3(pid, 64 + ij.y, 96 + int(k));
    } else {
        float2 sq = floor(a / g);
        float2 m = a - (sq + 0.5) * g;
        bool turned = ((int(sq.x) + int(sq.y)) & 1) != 0;
        b.at = turned ? float2(m.y, -m.x) : m;
        b.dir = turned ? float2(-h, h) : float2(h, h);
        b.half2 = float2((g - 1.0) * 0.5);
        b.id = int3(pid, 128 + int(sq.x), 160 + int(sq.y));
    }
    b.side = b.half2.y - abs(b.at.y);
    b.end = min(b.half2.x - abs(b.at.x), in2);
    return b;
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
/// as boards butt. A round face (`e8.w` 2) is unrolled about its axis; a frame
/// (3) is its `members`, the far and near ends and the far and near sides,
/// `sideWidth` how wide its sides are.
inline PzFace pzFace(float4 e1, float4 e3, float4 e4, float4 e5, float4 e8, float3 q, float3 nq,
                     int members = 0, float sideWidth = 0) {
    PzFace f;
    float size = e1.x;
    f.along = e3.xyz; f.across = e4.xyz; f.upward = cross(f.along, f.across);
    f.s = (float3(dot(q, f.along), dot(q, f.across), dot(q, f.upward)) - e5.xyz) / size;
    f.ns = normalize(float3(dot(nq, f.along), dot(nq, f.across), dot(nq, f.upward)));
    f.keep = float4(1, 1, 1, 1e6);
    if (e8.w < 0.5) return f;
    if (e8.w > 2.5) {
        // A frame in one piece: a point is on the member whose outer edge is
        // nearest, counted in that member's own width, which is where the
        // mitres run; the grain runs along that member.
        float3 Q = f.s * size;
        float ends = max(e8.z, 1e-6), sides = max(sideWidth, 1e-6);
        float d[4] = {(e8.x - Q.x) / ends, (e8.x + Q.x) / ends, (e8.y - Q.y) / sides, (e8.y + Q.y) / sides};
        int m = 0; float a = 1e6, b = 1e6;
        for (int i = 0; i < 4; i++) {
            if (((members >> i) & 1) == 0) continue;
            if (d[i] < a) { b = a; a = d[i]; m = i; } else { b = min(b, d[i]); }
        }
        float sgn = (m & 1) == 0 ? 1.0 : -1.0;
        if (m < 2) {
            float3 A = f.along, C = f.across;
            f.s = float3(Q.y, sgn * (e8.x - ends * 0.5) - Q.x, Q.z) / size;
            f.ns = float3(f.ns.y, -f.ns.x, f.ns.z);
            f.along = C; f.across = -A;
        } else {
            f.s = float3(Q.x, Q.y - sgn * (e8.y - sides * 0.5), Q.z) / size;
        }
        f.keep = float4(float(m + 1), (b - a) * min(ends, sides) * 0.7 / size, 1, 1e6);
        return f;
    }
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
/// features a pixel spans (0: draw them whole, for relief). `.z` is how much
/// lighter or darker a wood is there than its two colours and `.w` how much
/// warmer.
inline float4 patternAt(int kind, float3 s, float3 ns, float sharp, float warp, float stretch, float seed,
                        float grain, float pixel, float4 w6, float4 w7, float4 w9, float4 w10, float4 w11,
                        float4 keep) {
    float3 o = float3(seed * 7.31 + 3.1, seed * 3.17 + 5.3, seed * 5.53 + 1.7);
    float3 p = float3(s.x / max(stretch, 1.0), s.y, s.z);
    if (kind == 1) {
        // Noise: clouds of colour, pushed about by a coarser noise.
        float3 w = float3(pzFbm(p * 0.5 + o), pzFbm(p * 0.5 + o + 7.0), pzFbm(p * 0.5 + o + 13.0)) - 0.5;
        float n = pzFbm(p + o + w * warp * 2.5);
        float soft = mix(0.35, 0.02, sharp);
        return float4(smoothstep(0.5 - soft, 0.5 + soft, n), n, 0, 0);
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
        return float4(saturate(shade * (1.0 - joint) + joint), 1.0 - joint, 0, 0);
    }
    if (kind == 3) {
        // Stripes: a stack of boards, each a feature square in section, laid
        // along the run, so every face of a part shows them: bands on the
        // faces along the run, the boards' ends on the faces across it. Which
        // board a point is in is read just inside the surface, so a face
        // lying on a board's side is that board's, never a speckle of two.
        float3 inside = s - ns * 0.02;
        float2 sec = floor(inside.yz);
        uint salt = uint(int(seed)) * 16u;
        int layout = int(w9.x + 0.5);
        int3 board;
        // Where the point is in its board, from its middle, how far the board
        // reaches, and how the board's own run lies in the floor.
        float2 at, half2, dir = float2(1, 0);
        // How far its nearest joints are: a long side, an end, and the board
        // behind it, each only where the surface crosses it.
        float dy, dx, dz = min(s.z - sec.y, sec.y + 1.0 - s.z);
        float3 crossing = saturate((1.0 - abs(ns)) * 2.0) * keep.xyz;
        float local = 0.0;
        if (layout == 0) {
            int2 row = int2(sec);
            // Each board its own length, about `stretch` features, and no end
            // within a tenth of a length of an end in the row beside it
            // (`pzBoardEnd`).
            float run = s.x / max(stretch, 1.0);
            float3 from = float3(pzRand3(int3(row, 0), salt + 1u).x, pzRand3(int3(row + int2(1, 0), 0), salt + 1u).x,
                                 pzRand3(int3(row - int2(1, 0), 0), salt + 1u).x);
            float k = floor(run - from.x);
            float lo = pzBoardEnd(row, int(k), from, salt);
            float hi;
            if (run < lo) {
                hi = lo; k -= 1.0;
                lo = pzBoardEnd(row, int(k), from, salt);
            } else {
                hi = pzBoardEnd(row, int(k) + 1, from, salt);
                if (run >= hi) {
                    k += 1.0; lo = hi;
                    hi = pzBoardEnd(row, int(k) + 1, from, salt);
                }
            }
            board = int3(row, int(k));
            at = float2((run - (lo + hi) * 0.5) * stretch, s.y - sec.x - 0.5);
            half2 = float2((hi - lo) * stretch * 0.5, 0.5);
            dy = min(s.y - sec.x, sec.x + 1.0 - s.y);
            dx = stretch < 199.0 ? half2.x - abs(at.x) : 1.0;
            local = k;
        } else {
            PzBoard b = pzBoardAt(layout, s.xy, stretch);
            // The floor below, and the next one down, are laid afresh.
            board = b.id + int3(0, 0, int(sec.y) * 4096);
            at = b.at; half2 = b.half2; dir = b.dir;
            dy = b.side; dx = b.end;
            crossing = float3(1, 1, 1) * saturate(abs(ns.z) * 2.0);
            crossing.z = saturate((1.0 - abs(ns.z)) * 2.0) * keep.z;
            local = float(b.id.x * 3 + b.id.z);
        }
        dx = min(dx, keep.w);
        float3 r0 = pzRand3(board, salt + 3u), r1 = pzRand3(board, salt + 4u);
        float shade = r0.x;
        // A joint is as wide as its sharpness says; between boards of a
        // species it is a hairline, `w11.y` of a board, and it is a gap, not
        // a colour of wood. A joint finer than the pixel darkens it by as
        // much of it as it covers.
        bool species = grain > 0.0 && w7.w > 0.5;
        float jw = species ? w11.y : mix(0.08, 0.012, sharp);
        // A joint is never one width: it opens and closes, more so in old
        // boards.
        if (species) {
            bool old = ((int(w6.y + 0.5) >> 4) & 3) == 1;
            jw *= mix(1.0, 0.5 + 2.2 * pzNoiseI(float3(s.xy * 1.3, float(salt))), old ? 1.4 : 0.5);
        }
        float js = species ? max(jw, pixel * 0.75) : jw;
        float3 gap = 1.0 - smoothstep(species ? js * 0.35 : 0.0, js, float3(dx, dy, dz));
        float joint = max(max(gap.y * crossing.y, gap.z * crossing.z), gap.x * crossing.x) * (jw / js);
        float on;
        float raised = 0.0;
        if (species) {
            // A species (`pzWood`): the board's own cut of its own log, in
            // rings, from the board's middle. Some boards are laid the other
            // way round, and no two species are cut from the same log.
            float3 hb = float3(half2, 0.5) * grain;
            float way = r1.y > 0.5 ? 1.0 : -1.0;
            float3 P = float3(at * way, s.z - sec.y - 0.5) * grain;
            float3 nb = float3(float2(ns.x * dir.x + ns.y * dir.y, ns.y * dir.x - ns.x * dir.y) * way, ns.z);
            // How deep in its board a face lies depends on how thick the part
            // is; a quarter or rift sawn board shows its rays by the angle
            // its face lies at, so its wide faces are its top.
            int sawn = int(w6.y + 0.5) & 3;
            if ((sawn == 1 || sawn == 2) && abs(ns.z) > 0.7) P.z = hb.y;
            uint own = salt + uint(int(w11.x)) * 977u;
            float3 q0 = pzRand3(board, own + 3u), q1 = pzRand3(board, own + 4u);
            PzLog lg = pzLogFor(w6, w10.y, q0, q1, hb.y);
            float4 w = pzWood(P, nb, lg, hb, board, own, warp, w6, w7, w9, w10, pixel * grain,
                              (r0.x - 0.5) * 1.1 + (r0.z - 0.5) * 0.9);
            // The bevel: its edge rounds down to the joint.
            float bevel = 1.0 - smoothstep(0.0, max(jw * 4.0, 1e-4), min(min(dx + (1.0 - crossing.x), dy + (1.0 - crossing.y)), dz + (1.0 - crossing.z)));
            return float4(w.x, (1.0 - joint) * (1.0 - bevel * bevel * 0.8) * (1.0 - w.y * 0.3), w.z - joint * 0.75, w.w);
        } else if (grain > 0.0) {
            // Each board its own cut of one long log: the heart it grew round
            // lies below it and off to one side, near for some boards (tight
            // curving figure) and far for others (long straight lines),
            // drifting a little along the board so the rings arch; a board
            // may be turned over; each its own tone and strength of figure.
            float2 across = float2(at.y, s.z - sec.y - 0.5);
            if (r0.y > 0.5) across.x = -across.x;
            float2 heart = float2((r0.z - 0.5) * 1.6, -(0.6 + r1.x * r1.x * 4.0));
            heart += float2(r1.y - 0.5, r1.z - 0.5) * 0.05 * at.x;
            float3 go = float3(board) * float3(1.7, 2.3, 3.1) + float3(r0) * 50.0 + 19.0;
            float wob = (pzFbm(float3(at.x * 0.06, across * 1.5) + go) - 0.5) * (0.2 + warp) * 0.3;
            float2 fromHeart = across - heart;
            float r = (length(fromHeart) + wob) * grain;
            r += (pzNoise(float3(at.x * 0.5, across * 5.0) + go + 5.0) - 0.5) * warp * 1.2;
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
            float pores = mix(0.0, pzNoise(float3(at.x * 0.8, across * grain * 1.7) + go) - 0.5, poreFade);
            // And finer still, the dark flecks of open pores, a millimetre
            // or two long.
            float fleckFade = pixel > 0 ? saturate((1.0 / max(grain * 2.5 * pixel, 1e-5) - 1.0) * 0.5) : 1.0;
            float flecks = smoothstep(0.58, 0.78, pzNoise(float3(at.x * 9.0, across * grain * 2.5) + go * 1.3)) * fleckFade;
            float figure = 0.55 + 0.9 * pzRand3(board, salt + 5u).x;
            float g = saturate(ring * figure + pores * 0.35 + flecks * 0.45);
            on = saturate(mix(0.1 + 0.8 * shade, g, 0.5));
            raised = ring * 0.12;
        } else {
            // Within a board, streaking along the run, as much as it wanders.
            float streak = pzFbm(float3(at.x * 0.15, at.y * 7.0, s.z * 7.0) + float3(float(board.x) * 3.1, local * 5.7, seed + sec.y * 1.3));
            on = mix(shade, streak, 0.6 * warp);
        }
        return float4(saturate(on * (1.0 - joint) + joint), (1.0 - joint) * (1.0 - raised), 0, 0);
    }
    if (kind == 4 && w7.w > 0.5) {
        // Rings of a species (`pzWood`): one log the whole part is cut from,
        // the same log from end to end. `w11` says how far the part reaches
        // from its middle each way across, in rings (0 not known), so a beam
        // is cut from round its log's own heart.
        uint salt = uint(int(seed)) * 16u + 7u + uint(int(w11.x)) * 977u;
        int member = keep.w > 1e5 ? int(keep.x + 0.5) : 0;
        bool framed = keep.x > 1.5 || keep.y != 1.0;
        int3 id = int3(int(seed), framed ? member : 0, int(w11.z));
        float3 lr0 = pzRand3(id, salt), lr1 = pzRand3(id, salt + 1u);
        float reach = w11.w != 0.0 ? abs(w11.w) : 40.0;
        PzLog lg = pzLogFor(w6, w10.y * 0.6, lr0, lr1, reach);
        if (w11.w > 0.0 && (int(w6.y + 0.5) & 3) == 0) {
            // A timber is sawn round its log's heart or a little off it.
            lg.heart = float3(0, (lr0.z - 0.5) * 1.1 * reach, (lr1.x - 0.5) * 1.1 * reach);
        } else if (w11.w < 0.0 && (int(w6.y + 0.5) & 3) == 0) {
            lg.heart.z -= 0.6 * reach;
        } else if ((int(w6.y + 0.5) & 3) == 1 || (int(w6.y + 0.5) & 3) == 2) {
            // Its rays lie by its faces, which stand either side of its middle.
            lg.heart.z -= reach;
        }
        float4 w = pzWood(s, ns, lg, float3(150.0, reach, reach), id, salt, warp, w6, w7, w9, w10, pixel,
                          (pzRand3(id, salt + 3u).x - 0.5) * 1.2);
        // The hairline where two members of a frame meet.
        float thin = max(0.35, pixel * w9.y * 0.75);
        float mitre = framed ? (1.0 - smoothstep(thin * 0.35, thin, keep.y * w9.y)) * 0.35 / thin : 0.0;
        return float4(w.x, (1.0 - w.y) * (1.0 - mitre), w.z - mitre * 0.55, w.w);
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
        return float4(on, 1.0 - ring * 0.6, 0, 0);
    }
    return float4(0.0, 0.5, 0, 0);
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

"""# + BuiltSurfaceShader.source + #"""
/// How high the pattern of the twelve entries stands at `q` facing `nq` (the
/// frame they were measured in), 0 (a joint, a groove) to 1: the height whose
/// slope `patternOn` tilts a surface by, read whole, for relief that moves
/// the surface itself (`MaterialDisplacement`). A photo's is its relief
/// tile's, box projected as its colour is.
inline float patternHeight(float4 e0, float4 e1, float4 e2, float4 e3, float4 e4, float4 e5, float4 e6, float4 e7,
                           float4 e8, float4 e9, float4 e10, float4 e11, texture2d<float> photo, float3 q,
                           float3 nq) {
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
    if (kind >= 6) {
        PzFace f = pzFace(e1, e3, e4, e5, e8, q, nq);
        return pzBuilt(e0, e1, e2, e6, e7, e8, e9, f.s, f.ns, 0.0).h;
    }
    PzFace f = pzFace(e1, e3, e4, e5, e8, q, nq, int(e9.x + 0.5), e11.y);
    float grain = e6.x > 0 ? size / e6.x : 0.0;
    return patternAt(kind, f.s, f.ns, e1.z, e1.w, e2.x, e2.w, grain, 0.0, e6, e7, e9, e10, e11, f.keep).y;
}

/// The twelve entries of a pattern (`MaterialPatternShader.entries`) laid on a
/// surface at `q` (metres, the frame they were measured in) facing `nq` there:
/// its colour pulled toward the pattern's, its polish toward the pattern's,
/// and `nq` tilted down the slope of its relief. A pattern finer than the
/// pixel (`footprint`, metres) fades to its average so it never sparkles.
/// A photo pattern reads its tiles from `photo`. Returns the tilt to subtract
/// from the normal, in the same frame.
///
/// `live` is for a view that redraws at every move: the slope is then left to
/// the caller, who has the pixel beside this one and need not run the whole
/// pattern three more times for it. `stands` is how high the pattern stands
/// here in metres, already faded, and the tilt returned is 0.
inline float3 patternOn(float4 e0, float4 e1, float4 e2, float4 e3, float4 e4, float4 e5, float4 e6, float4 e7,
                        float4 e8, float4 e9, float4 e10, float4 e11, texture2d<float> photo, float3 q, float3 nq,
                        float footprint, thread float3 &base, thread float &rough, float roughCap,
                        bool live, thread float &stands, thread float &bare) {
    stands = 0; bare = 1.0;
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
    if (kind >= 6) {
        // A built surface (`pzBuilt`) is a body of its own: its colour, its
        // polish, and how high it stands.
        PzFace f = pzFace(e1, e3, e4, e5, e8, q, nq);
        float pixel = max(footprint, 1e-7) / size;
        PzMade m = pzBuilt(e0, e1, e2, e6, e7, e8, e9, f.s, f.ns, pixel);
        bare = int(e9.x + 0.5) == PZ_patina ? m.bare : 1.0;
        base = clamp(mix(e0.rgb, m.color, e1.y), 0.0, 0.92);
        // Bare metal keeps its own colour and polish between the patina.
        rough = clamp(m.rough, 0.03, 1.0);
        float relief = e2.z;
        if (relief <= 0) return float3(0);
        if (live) { stands = m.h * relief; return float3(0); }
        float eps = max(pixel * 0.6, 0.00012 / e6.x);
        float3 g = float3(abs(f.ns.x) > 0.999 ? 0.0 : pzBuilt(e0, e1, e2, e6, e7, e8, e9, f.s + float3(eps, 0, 0), f.ns, pixel).h - m.h,
                          abs(f.ns.y) > 0.999 ? 0.0 : pzBuilt(e0, e1, e2, e6, e7, e8, e9, f.s + float3(0, eps, 0), f.ns, pixel).h - m.h,
                          abs(f.ns.z) > 0.999 || kind == 7 ? 0.0 : pzBuilt(e0, e1, e2, e6, e7, e8, e9, f.s + float3(0, 0, eps), f.ns, pixel).h - m.h) / eps;
        float3 t = (f.along * g.x + f.across * g.y + f.upward * g.z) * (relief / size);
        return t - nq * dot(t, nq);
    }
    float sharp = e1.z, warp = e1.w, stretch = e2.x, seed = e2.w;
    PzFace f = pzFace(e1, e3, e4, e5, e8, q, nq, int(e9.x + 0.5), e11.y);
    float3 s = f.s, ns = f.ns;
    float grain = e6.x > 0 ? size / e6.x : 0.0;
    float pixel = max(footprint, 1e-7) / size;
    float4 h = patternAt(kind, s, ns, sharp, warp, stretch, seed, grain, pixel, e6, e7, e9, e10, e11, f.keep);
    // A species' boards or rings are its own pale wood darkening to its own
    // dark (`MaterialPatternShader.woodEntries`).
    bool species = (kind == 3 || kind == 4) && e7.w > 0.5;
    if (species) base = pzLight(e7.w);
    // Whole from three pixels a feature up, its average at one.
    // A species fades each of its own details as it gets there (`pzWood`).
    float fade = species ? 1.0 : saturate((size / max(footprint, 1e-7) - 1.0) * 0.5);
    float on = mix(0.5, h.x, fade);
    base = mix(base, e0.rgb, on * e1.y);
    // Lighter and darker, warmer and cooler, as wood drifts.
    if (species && (int(e6.y + 0.5) & 128) != 0) h.zw *= 0.25;
    if (species) base *= max(1.0 + h.z * fade, 0.0) * (1.0 + h.w * fade * float3(0.05, 0.0, -0.09));
    if (species) base = clamp(base, 0.0, 0.92);
    if (e2.y >= 0) rough = clamp(mix(rough, e2.y, on), 0.03, max(roughCap, rough));
    float relief = e2.z;
    // A species' relief is its pores and joints, a millimetre or two across.
    float perMm = species ? 1.0 / max((kind == 3 ? grain : 1.0) * e9.y, 1e-4) : 0.0;
    if (species) fade = pzSeen(2.5, pixel / perMm);
    if (relief <= 0 || fade <= 0) return float3(0);
    if (live) { stands = h.y * relief * fade; return float3(0); }
    // Its height's slope, a small step each way in its own measure.
    float eps = species ? 0.25 * perMm : 0.004;
    // A face square to one of the pattern's axes has no slope along it that
    // survives being laid along the surface, so that step is not taken.
    float3 g = float3(abs(ns.x) > 0.999 ? 0.0 : patternAt(kind, s + float3(eps, 0, 0), ns, sharp, warp, stretch, seed, grain, pixel, e6, e7, e9, e10, e11, f.keep).y - h.y,
                      abs(ns.y) > 0.999 ? 0.0 : patternAt(kind, s + float3(0, eps, 0), ns, sharp, warp, stretch, seed, grain, pixel, e6, e7, e9, e10, e11, f.keep).y - h.y,
                      abs(ns.z) > 0.999 ? 0.0 : patternAt(kind, s + float3(0, 0, eps), ns, sharp, warp, stretch, seed, grain, pixel, e6, e7, e9, e10, e11, f.keep).y - h.y) / eps;
    // Per metre in the frame, times how deep it is; only what runs along
    // the surface tilts it.
    float3 t = (f.along * g.x + f.across * g.y + f.upward * g.z) * (relief / size) * fade;
    return t - nq * dot(t, nq);
}
inline float3 patternOn(float4 e0, float4 e1, float4 e2, float4 e3, float4 e4, float4 e5, float4 e6, float4 e7,
                        float4 e8, float4 e9, float4 e10, float4 e11, texture2d<float> photo, float3 q, float3 nq,
                        float footprint, thread float3 &base, thread float &rough, float roughCap, thread float &bare) {
    float stands;
    return patternOn(e0, e1, e2, e3, e4, e5, e6, e7, e8, e9, e10, e11, photo, q, nq, footprint, base, rough, roughCap,
                     false, stands, bare);
}
"""#
}
