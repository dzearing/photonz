import CoreGraphics
import CoreText
import Foundation
import Metal
import MetalPerformanceShaders
import PhotonzCore
import simd

/// A scene lit by modelled light (`LitScene`), rendered on the graphics chip:
/// light travels from the scene's lights through dusty air to real solids and
/// on to the camera. A beam shows because the haze in it catches light, it
/// stops where a solid blocks it and leaves a shadow in the air, surfaces it
/// lands on brighten, bevels gleam, glossy floors reflect it, and dust motes
/// sparkle only where the beam is. The shader is `LightTransportShaders`.
///
/// One per caller, used from one thread at a time; the pipelines are compiled
/// once when it is made.
public final class LightTransport {

    /// How hard a frame is worked. The preview is the same picture, coarser:
    /// one sample per pixel, fewer steps through the air, one bounce.
    public struct Quality: Hashable, Sendable {
        public var samples: Int
        public var airSteps: Int
        /// How many times light is followed on from where the eye lands. A
        /// path that has only met mirror-like surfaces goes on to three
        /// whatever this says (`MIRROR_BOUNCES` in the shader).
        public var bounces: Int
        /// Samples are run in passes of this many, so a long render never
        /// holds the graphics chip in one go.
        public var samplesPerPass: Int
        /// Whether a material's relief really moves the surface
        /// (`MaterialDisplacement`): its joints sink, its outline is
        /// notched and a low sun throws their shadows. Only a finished frame
        /// does; a preview draws relief as a bump on the surface as it is.
        public var displaces: Bool
        /// Where in each pixel's sequence of samples the render starts, in
        /// steps of 4096. Every frame takes the same samples (a still part
        /// of a film holds still); a reference to measure a render against
        /// starts elsewhere, so its noise is its own.
        public var sampleStart: Int = 0
        /// Whether the bounced light is smoothed only as far as its samples
        /// disagree, so the shapes in it stay (a window's soft shadow), and
        /// let to run brighter than the picture holds before it is held in:
        /// a room's own light is a patch of sun a hundred times too bright.
        public var isPlace: Bool = false
        /// Whether it is being worked at twice the size with its samples
        /// shared out among the four, then brought down (`fine`).
        var isDoubled: Bool = false

        /// The same samples taken at twice the size, a quarter each, smoothed
        /// and developed there and averaged down as light. A pixel on an edge
        /// holds a share of two surfaces, so the smoothing finds it no
        /// neighbours like itself and its outline came out dashed; at twice
        /// the size nearly every pixel is one surface's alone, and a blown
        /// window's edge is averaged after the camera's curve, as film does.
        /// The rays are what take the time and there are as many of them.
        func fine(for size: CGSize) -> Quality? {
            guard isPlace, !isDoubled, samples >= 32, size.width * size.height <= 2_400_000 else { return nil }
            var q = self
            q.samples = max((samples / 4 + 3) / 4 * 4, 8)
            q.isDoubled = true
            return q
        }

        public init(samples: Int, airSteps: Int, bounces: Int, samplesPerPass: Int = 4, displaces: Bool = false) {
            self.samples = samples
            self.airSteps = airSteps
            self.bounces = bounces
            self.samplesPerPass = samplesPerPass
            self.displaces = displaces
        }

        public static let preview = Quality(samples: 4, airSteps: 40, bounces: 1, samplesPerPass: 4)
        /// A video frame: 48 samples, each marching the haze in 16 steps.
        /// The samples' jitter walks the golden ratio down the ray, so a
        /// pixel's 768 points in all lie evenly along it; at 96 steps a
        /// sample the march was 57 per cent of a lit glass reel's export
        /// (3.3 s a 720p frame of Lamplighter, 1.2 s at 16) and the frames
        /// read the same against a 192-sample still (mean difference 0.60
        /// against 0.61 out of 255, measured 2026-12-13).
        public static let export = Quality(samples: 48, airSteps: 16, bounces: 3, samplesPerPass: 4, displaces: true)
        /// A finished still picture (an exported or copied picture, what an
        /// agent looks at): four times a video frame's samples. A frame of
        /// a video is seen for a thirtieth of a second and thousands are
        /// traced; a still is looked at closely, once, and at 48 samples
        /// glass, gold and a shadow's edge were grainy enough to call it a
        /// render (natural-materials, 2026-12-09). About 0.3 s for a
        /// 960 by 640 picture of metal and 0.7 s of clear glass.
        public static let still = Quality(samples: 192, airSteps: 96, bounces: 3, samplesPerPass: 4, displaces: true)
        /// A finished picture of a daylit place, inside or out: light
        /// followed far enough round a white room, and enough of it.
        public static let place = placed(samples: 512)
        /// A place's samples shared over a picture `size` big: past 1.25
        /// megapixels each pixel gets fewer (never under 128), since smaller
        /// pixels show less of their noise. At 512 each, a furnished room at
        /// 1920 by 1080 took 125 to 148 seconds (2026-12-24).
        func shared(over size: CGSize) -> Quality {
            var q = self
            let share = min(1, 1_250_000 / max(Double(size.width * size.height), 1))
            q.samples = max(min(samples, 128), Int(Double(samples) * share) / 16 * 16)
            return q
        }
        public static func placed(samples: Int, bounces: Int = 7, displaces: Bool = true) -> Quality {
            var q = Quality(samples: samples, airSteps: 1, bounces: bounces, samplesPerPass: 4, displaces: displaces)
            q.isPlace = true
            return q
        }
        /// A document's look on the canvas (`DocumentRenderer+RealLight`):
        /// traced no bigger than 1280 pixels, so it can afford three times
        /// the preview's samples and its shadows' edges are not grain.
        public static let canvas = Quality(samples: 12, airSteps: 40, bounces: 1, samplesPerPass: 4)
        /// The canvas's frames while the playhead moves: one pass of four
        /// samples and a shorter walk through the air, a third of the
        /// canvas's look, so a playing edit keeps moving. Stopped, the moment
        /// is traced again at `canvas`.
        public static let moving = Quality(samples: 4, airSteps: 28, bounces: 1, samplesPerPass: 4)
    }

    public struct Frame {
        public var image: CGImage
        /// Graphics-chip time for the frame, in milliseconds.
        public var gpuMS: Double
        /// Wall time from asking to having the picture, in milliseconds.
        public var wallMS: Double
        /// Where asked for (`render(..., depths: true)`): how far along the
        /// camera's forward axis the first thing each pixel saw stands, in
        /// metres, row by row from the top; far beyond the room where it saw
        /// nothing. What depth of field is worked out from.
        public var depth: [Float]?
        /// Graphics-chip time by stage, in milliseconds: `world` (meshes
        /// placed), `trace` (every pass of samples), `smooth` (bounced light
        /// and frosted glass smoothed), `caustics` (photons thrown through
        /// glass) and `finish` (dust, lens, bloom and the picture). They add
        /// up to `gpuMS`.
        public var stagesMS: [String: Double] = [:]
        /// How the camera took a scene in real units: its exposure (EV at
        /// ISO 100) and what it took as white, in kelvins, metered or set.
        public var ev: Double?
        public var kelvin: Double?
    }

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let tracePipe: MTLComputePipelineState
    private let motesPipe: MTLComputePipelineState
    private let lensPipe: MTLComputePipelineState
    /// The same three passes built to meet meshes too, through the graphics
    /// chip's own ray tracing: made the first time a scene holds a mesh.
    private var meshPipes: (trace: MTLComputePipelineState, motes: MTLComputePipelineState,
                            lens: MTLComputePipelineState, caustics: MTLComputePipelineState,
                            sparks: MTLComputePipelineState, learn: MTLComputePipelineState, light: MTLComputePipelineState)?
    /// The trace's shaders and the sparks', one library.
    static let source = LightTransportShaders.source + SparksShaders.source
    private let placeSparksPipe: MTLComputePipelineState
    private let sparkPipes: SparkPipes
    /// Meshes are found by walking `LitMeshBVH` in the shader, not by the
    /// graphics chip's ray tracing.
    public let softMeshes: Bool
    private let brightPipe: MTLComputePipelineState
    private let composePipe: MTLComputePipelineState
    private let atrousPipe: MTLComputePipelineState
    private let mergePipe: MTLComputePipelineState
    private let demodulatePipe: MTLComputePipelineState
    private let bouncePrepPipe: MTLComputePipelineState
    private let learnPipe: MTLComputePipelineState
    private let learnLightPipe: MTLComputePipelineState
    private let settleLightPipe: MTLComputePipelineState
    private let frostBlurPipe: MTLComputePipelineState
    private let mergeFrostPipe: MTLComputePipelineState
    private let sharpPrepPipe: MTLComputePipelineState
    private let sharpAtrousPipe: MTLComputePipelineState
    private let sharpMergePipe: MTLComputePipelineState
    private let mendPipe: MTLComputePipelineState
    private let halvePipe: MTLComputePipelineState
    /// How many passes the light kept sharp is smoothed by where its samples
    /// disagree (`sharpAtrous`): taps 1, 2, 4, 8 and 16 pixels apart.
    static let sharpSmoothingPasses = 5
    /// The same, a picture worked at twice its size needing one more to
    /// reach as far (`Quality.fine`).
    static func sharpPasses(_ quality: Quality) -> Int { sharpSmoothingPasses + (quality.isDoubled ? 1 : 0) }
    /// How wide the blur of what is seen through frosted glass is, as the
    /// Gaussian's sigma in pixels of a 720 line picture (it scales with the
    /// picture): an edge behind a pane rises over about 2.6 times this.
    static let frostSigma720: Float = 13
    private let causticsPipe: MTLComputePipelineState
    private let resolvePipe: MTLComputePipelineState
    /// How many passes the bounced light is smoothed by: taps 1, 2, 4 and 8
    /// pixels apart, about 60 pixels across in all.
    static let smoothingPasses = 4
    private let blank: MTLTexture
    private var fieldCache: [String: TextField] = [:]
    /// A picture's texture, good only while that picture is still there: the
    /// key is where it sits in memory, and once it is let go the next picture
    /// made often sits in the same place. Kept by the key alone, a pane was
    /// drawn in front of another document's wall (2026-12-25).
    private struct KeptPicture {
        weak var source: CGImage?
        let texture: MTLTexture
    }
    private var pictureCache: [ObjectIdentifier: KeptPicture] = [:]

    /// `meshesInSoftware` walks meshes through a tree of boxes in the shader
    /// rather than the graphics chip's own ray tracing; nil does that only
    /// where the chip has none (a Mac in a virtual machine), or when
    /// `PHOTONZ_LIGHT_SOFT_MESH=1` asks for it.
    public init?(device: MTLDevice? = MTLCreateSystemDefaultDevice(), meshesInSoftware: Bool? = nil) {
        guard let device, let queue = device.makeCommandQueue() else { return nil }
        self.softMeshes = meshesInSoftware
            ?? (!device.supportsRaytracing || ProcessInfo.processInfo.environment["PHOTONZ_LIGHT_SOFT_MESH"] == "1")
        let options = MTLCompileOptions()
        options.mathMode = .fast
        guard let library = try? device.makeLibrary(source: Self.source, options: options) else {
            return nil
        }
        func pipe(_ name: String) -> MTLComputePipelineState? {
            guard let fn = library.makeFunction(name: name) else { return nil }
            return try? device.makeComputePipelineState(function: fn)
        }
        guard let t = pipe("trace"), let m = pipe("lightMotes"), let l = pipe("lensLights"),
              let b = pipe("bright"), let c = pipe("compose"), let a = pipe("atrous"),
              let mg = pipe("mergeBounced"), let dm = pipe("demodulate"), let cs = pipe("shootCaustics"),
              let rs = pipe("resolveCaustics"), let fb = pipe("frostBlur"),
              let mf = pipe("mergeFrost"), let sp = pipe("sharpPrep"), let sa = pipe("sharpAtrous"),
              let sm = pipe("sharpMerge"), let me = pipe("mendEdges"), let hv = pipe("halve"), let bp = pipe("bouncePrep"), let ls = pipe("learnSky"), let ll = pipe("learnLight"), let sl = pipe("settleLight"), let ps = pipe("placeSparks"),
              let drawn = Self.sparkPipes(device, library) else { return nil }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: 1, height: 1,
                                                            mipmapped: false)
        desc.usage = .shaderRead
        guard let blank = device.makeTexture(descriptor: desc) else { return nil }
        var zero: Float = 0
        blank.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &zero, bytesPerRow: 4)
        self.device = device
        self.queue = queue
        self.tracePipe = t
        self.motesPipe = m
        self.lensPipe = l
        self.brightPipe = b
        self.composePipe = c
        self.atrousPipe = a
        self.mergePipe = mg
        self.demodulatePipe = dm
        self.bouncePrepPipe = bp
        self.learnPipe = ls
        self.learnLightPipe = ll
        self.settleLightPipe = sl
        self.frostBlurPipe = fb
        self.mergeFrostPipe = mf
        self.sharpPrepPipe = sp
        self.sharpAtrousPipe = sa
        self.sharpMergePipe = sm
        self.mendPipe = me
        self.halvePipe = hv
        self.causticsPipe = cs
        self.placeSparksPipe = ps
        self.sparkPipes = drawn
        self.resolvePipe = rs
        self.blank = blank
    }

    // MARK: Packing for the shader

    struct GPUSolid {
        var r0, r1, r2, pos, half, color, mat, extra: SIMD4<Float>
        var uv: SIMD4<Float> = .zero
        /// Where in the atlas the picture marking where a card shines is.
        var shine: SIMD4<Float> = .zero
    }
    struct GPULight {
        var pos, dir, color, extra, u, v: SIMD4<Float>
    }
    struct GPUUniforms {
        var camPos, camF, camR, camU, air, airColor, background, lens: SIMD4<Float>
        var counts, quality, extra: SIMD4<UInt32>
        var airLo, airHi: SIMD4<Float>
        /// The light all round: its map's width and height, and 1 when on.
        var env: SIMD4<Float> = .zero
        /// The camera's glass (`LitOptics`): the opening's radius and the
        /// distance held sharp, in metres; blades; cat's eye. Radius nought
        /// is a pinhole.
        var aperture: SIMD4<Float> = .zero
        /// Distortion, the focus plane's tilt and its direction, in radians.
        var optics: SIMD4<Float> = .zero
        /// The set carried on past its built edges (`LitBackdrop`), for the
        /// eye alone.
        var set0: SIMD4<Float> = .zero
        var set1: SIMD4<Float> = SIMD4(0, 0, -1e9, -1e9)
        var set2: SIMD4<Float> = .zero
        /// What white is multiplied by, and the look (`LitPhoto`): 0 the
        /// fixed curve every scene had before cameras were metered.
        var photo: SIMD4<Float> = .zero
    }
    /// The wall and the floor of `scene`'s backdrop as the shader reads
    /// them, made of just what the built ones are: empty where the scene has
    /// no backdrop, the wall alone where its floor is not carried on.
    static func carriedOn(_ scene: LitScene, solids: [GPUSolid], meshSolids: [(LitSolid, LitMesh)],
                          slots: [[Float]]) -> [GPUSolid] {
        guard let drop = scene.backdrop else { return [] }
        // Solids go into the buffer in the scene's order, meshes and cards
        // with no picture left out: the set's own are found by where they
        // stand.
        func built(_ name: String) -> GPUSolid? {
            guard let solid = scene.solids.first(where: { $0.name == name }), case .box = solid.shape else { return nil }
            let at = v4(solid.position, 0), half = halfSize(of: solid)
            return solids.first { $0.pos == at && $0.half.x == Float(half.x) && $0.half.y == Float(half.y) }
        }
        guard let wall = built(drop.wall) else { return [] }
        guard let name = drop.floor else { return [wall] }
        if let floor = built(name) { return [wall, floor] }
        guard let index = meshSolids.firstIndex(where: { $0.0.name == name }),
              let surface = meshSolids[index].1.surfaces.first else { return [wall] }
        let solid = meshSolids[index].0, rows = solid.rotationRows
        // The mesh's own colour and finish; its mottling is a solid's alone.
        return [wall, GPUSolid(
            r0: v4(rows.0), r1: v4(rows.1), r2: v4(rows.2), pos: v4(solid.position), half: v4(halfSize(of: solid)),
            color: SIMD4(surface.color.x, surface.color.y, surface.color.z, surface.roughness),
            mat: SIMD4(surface.metalness, surface.clearcoat, 0, -1),
            extra: SIMD4(0, slots[index].first ?? 0, 1, 0))]
    }
    struct GPUMote { var pos, info: SIMD4<Float> }
    struct GPUCausticJob { var sphere: SIMD4<Float>; var info: SIMD4<UInt32> }
    /// Photons thrown at each glass solid from each light, per sample the
    /// frame is worked with, and the most for one.
    static let photonsPerSample = 65_536
    static let mostPhotonsPerJob = 1 << 22
    /// How many passes the light glass gathers is smoothed by: taps 1, 2 and
    /// 4 pixels apart, enough to take the grain out of a thin spread of
    /// photons while a focused patch keeps its edge.
    static let causticSmoothingPasses = 3
    struct GPUMoteOut { var screen, color: SIMD4<Float> }
    struct GPULensLight { var screen, color: SIMD4<Float> }

    // MARK: Real materials

    /// `float4`s an entry of a real material takes (`natureAt` in the shader).
    static let natureStride = 15 + MaterialPatternShader.stride

    /// A real material's layers as the shader reads them, with the frame of
    /// the solid wearing it (`rows`, `position`), so its detail is fixed to
    /// the solid and sized in metres. A mesh's pattern is laid in its model's
    /// own metres: `modelScale` is how big one of them is drawn and
    /// `modelMiddle` where the solid's middle is in the model.
    /// A photo pattern finds its tiles in the photo atlas by its file's path
    /// (`photos`); one not there is drawn without it.
    static func nature(_ layers: LitSurface, rows: (Vec3, Vec3, Vec3), at position: Vec3,
                       glow: SIMD4<Float> = .zero, glowLight: Int = -1,
                       half: Vec3 = .zero, modelScale: Double = 1, modelMiddle: Vec3 = .zero, carScale: Double = 1,
                       photos: [String: MaterialPatternShader.PhotoPlace] = [:]) -> [SIMD4<Float>] {
        let s = layers.bounded
        let n = s.conductor?.n ?? .zero, k = s.conductor?.k ?? .zero
        let sheen = linear(s.sheenRGB) * Float(s.sheen)
        let sss = linear(s.subsurfaceRGB)
        let kind: Float = switch s.detail {
        case .none: 0
        case .wood: 1
        case .brushed: 2
        case .weave: 3
        case .grain: 4
        case .twill: 5
        case .waves: 6
        }
        // Flake, a window's thickness and carbon's tows are said in the
        // model's metres where it has them (`LitMesh.inMetres`).
        let window = s.isWindow ? LitSurface.windowThickness * carScale : 0
        let weave = s.detail == .twill ? carScale : 1
        return [
            v4(n, s.conductor == nil ? 0 : 1),
            v4(k, s.anisotropy),
            SIMD4(Float(s.ior), Float(s.coatRoughness), Float(s.absorptionDistance), kind),
            SIMD4(sheen.x, sheen.y, sheen.z, Float(s.sheenRoughness)),
            SIMD4(sss.x, sss.y, sss.z, Float(s.subsurface)),
            SIMD4(Float(s.detailScale * weave), Float(s.detailStrength), Float(s.wear ?? 0), Float(glowLight + 1)),
            v4(rows.0, position.x), v4(rows.1, position.y), v4(rows.2, position.z),
            Self.fibreShape(s.fibre), Self.fibreLook(s.fibre, steps: 0, shellOnly: false),
            glow, v4(half),
        ] + MaterialPatternShader.entries(s.pattern, placement: s.placement, scale: modelScale, middle: modelMiddle,
                                          photo: s.pattern?.photo.flatMap { photos[$0] })
            + [SIMD4(Float(s.flake ?? 0), Float((s.flakeSize ?? 0) * carScale), Float(window), 0)]
            // Last: how much light a thin sheet lets through from its back
            // (a leaf), and in `w` the frame's time, which water reads
            // (`stampWater`).
            + [SIMD4(Float(s.translucency ?? 0), 0, 0, 0)]
    }

    /// The slots (counted from 1, as a solid names its material) of every
    /// water entry. Water's light on what is under it is worked out where it
    /// lands (`waterCaustic`), so no photons are thrown at it.
    static func waterSlots(_ natures: [SIMD4<Float>]) -> Set<Int> {
        var out: Set<Int> = []
        var at = 0
        while at + natureStride <= natures.count {
            if Int(natures[at + 2].w.rounded()) == 6 { out.insert(at / natureStride + 1) }
            at += natureStride
        }
        return out
    }

    /// Every water entry in `natures` told the frame's time, in its last
    /// word (`waterOut`, `waterCaustic` in the shader).
    static func stampWater(_ natures: inout [SIMD4<Float>], seconds: Double) {
        var at = 0
        while at + natureStride <= natures.count {
            if Int(natures[at + 2].w.rounded()) == 6 { natures[at + natureStride - 1].w = Float(seconds) }
            at += natureStride
        }
    }

    /// The light a surface gives off by itself (`LitSurface.emission`), in
    /// its own linear `color`, as a material entry carries it.
    static func emissionEntry(_ layers: LitSurface?, color: SIMD3<Float>) -> SIMD4<Float> {
        guard let lit = layers?.bounded.emission, lit > 0 else { return .zero }
        let c = color * Float(lit * LitGlow.radianceAtFull)
        return SIMD4(c.x, c.y, c.z, 0)
    }

    /// A glowing solid's light from within as a material entry carries it:
    /// linear colour times how much it gives off, and its rim.
    static func glowEntry(_ glow: LitGlow?) -> SIMD4<Float> {
        guard let g = glow?.bounded, g.shines else { return .zero }
        let c = linear(g.rgb) * Float(g.radiance)
        return SIMD4(c.x, c.y, c.z, Float(g.rim))
    }

    /// Set by a test to trace glowing panes with no light standing in for
    /// them, so their light is found only by bounces: what the light must
    /// agree with, proving neither way counts it twice.
    @TaskLocal static var standsGlowLights = true

    /// The lights glowing panes stand in the room (`LitScene.glowLights`).
    static func glowLights(of scene: LitScene) -> [LitLight] {
        standsGlowLights ? scene.glowLights : []
    }

    /// Where each glowing pane's light will be in the list the shader gets:
    /// after the scene's own lights, by the solid's name.
    static func glowLightSlots(_ scene: LitScene) -> [String: Int] {
        var slots: [String: Int] = [:]
        for (i, light) in glowLights(of: scene).enumerated() {
            if let name = light.glowOf, slots[name] == nil { slots[name] = scene.lights.count + i }
        }
        return slots
    }

    /// Fibres' length, spacing, root radius and lie, as a solid with fibres
    /// carries them (zero length: none).
    static func fibreShape(_ fibre: LitFibre?) -> SIMD4<Float> {
        guard let f = fibre?.bounded else { return .zero }
        return SIMD4(Float(f.length), Float(f.spacing), Float(f.radius), Float(f.lie))
    }
    /// Fibres' curl, clumping, and whether the solid is their shell alone
    /// (its body a mesh) with the steps taken across it; or, in a material's
    /// entry, their colour variation in place of the shell's flag.
    static func fibreLook(_ fibre: LitFibre?, steps: Int, shellOnly: Bool) -> SIMD4<Float> {
        guard let f = fibre?.bounded else { return .zero }
        return SIMD4(Float(f.curl), Float(f.clumping), steps == 0 ? Float(f.variation) : (shellOnly ? 1 : 0),
                     Float(steps))
    }
    /// Steps across a fibre shell: fewer while the playhead moves, the
    /// most for a finished frame (every bounce), whatever its haze's march.
    static func fibreSteps(_ quality: Quality) -> Int {
        quality.bounces >= 2 ? 40 : (quality.airSteps <= 28 ? 14 : 24)
    }

    /// The meshes' real materials: their entries, and for each solid and
    /// surface the slot it is found at, one past its entry (0: none).
    static func meshNatures(_ solids: [(LitSolid, LitMesh)], glowLights: [String: Int] = [:],
                            photos: [String: MaterialPatternShader.PhotoPlace] = [:])
        -> (entries: [SIMD4<Float>], slots: [[Float]]) {
        var entries: [SIMD4<Float>] = []
        var slots: [[Float]] = []
        for (solid, mesh) in solids {
            let rows = solid.rotationRows
            var drawnAt = 1.0
            if case let .mesh(_, size) = solid.shape { drawnAt = meshScale(extent: mesh.extent, size: size) }
            let middle = Vec3(Double(mesh.middle.x), Double(mesh.middle.y), Double(mesh.middle.z))
            let glow = glowEntry(solid.glow)
            let glowLight = glowLights[solid.name] ?? -1
            slots.append(mesh.surfaces.map { surface in
                // A screen or words on a face shine with their own picture,
                // never the solid's glow; any other surface takes it.
                let glows = glow != .zero && !surface.isDisplay
                guard let layers = surface.layers ?? (glows ? LitSurface() : nil) else { return 0 }
                let slot = Float(entries.count / natureStride + 1)
                entries += nature(layers, rows: rows, at: solid.position,
                                  glow: glows ? glow : emissionEntry(layers, color: surface.color),
                                  glowLight: glows ? glowLight : -1, half: (solid.standingSize ?? .zero) * 0.5,
                                  modelScale: drawnAt > 0 ? drawnAt : 1, modelMiddle: middle,
                                  carScale: mesh.inMetres && drawnAt > 0 ? drawnAt : 1, photos: photos)
                return slot
            })
        }
        return (entries, slots)
    }

    static func linear(_ c: Vec3) -> SIMD3<Float> {
        func f(_ v: Double) -> Float {
            Float(v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4))
        }
        return SIMD3(f(c.x), f(c.y), f(c.z))
    }
    /// `linear` undone, as `#RRGGBB`.
    static func hex(linear c: SIMD3<Float>) -> String {
        func byte(_ v: Float) -> Int {
            let x = Double(min(max(v.isFinite ? v : 0, 0), 1))
            return Int(((x <= 0.003_130_8 ? x * 12.92 : 1.055 * pow(x, 1 / 2.4) - 0.055) * 255).rounded())
        }
        return String(format: "#%02X%02X%02X", byte(c.x), byte(c.y), byte(c.z))
    }
    static func v4(_ v: Vec3, _ w: Double = 0) -> SIMD4<Float> {
        SIMD4(Float(v.x), Float(v.y), Float(v.z), Float(w))
    }

    /// The scene's extent, for where dust can float and how far rays go.
    static func bounds(of scene: LitScene) -> LitBounds {
        var lo = Vec3(.infinity, .infinity, .infinity), hi = Vec3(-.infinity, -.infinity, -.infinity)
        func take(_ p: Vec3) {
            lo = Vec3(min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z))
            hi = Vec3(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z))
        }
        for s in scene.solids {
            let h = halfSize(of: s)
            for sx in [-1.0, 1] { for sy in [-1.0, 1] { for sz in [-1.0, 1] { take(s.toWorld(Vec3(h.x * sx, h.y * sy, h.z * sz))) } } }
        }
        take(scene.camera.position)
        for l in scene.lights where l.kind != .sun { take(l.position) }
        if lo.x == .infinity { return LitBounds(min: Vec3(-5, -5, -5), max: Vec3(5, 5, 5)) }
        return LitBounds(min: lo, max: hi)
    }

    /// The room the dust floats in: inside the scene's extent and no further
    /// from the camera than its far wall.
    static func dustBounds(of scene: LitScene) -> LitBounds {
        let b = scene.air.room ?? bounds(of: scene)
        // Dust floats in the room the camera can see, not the far side of
        // an outdoor sky: kept within 12 m of the camera.
        let c = scene.camera.position
        let r = 12.0
        return LitBounds(min: Vec3(max(b.min.x, c.x - r), max(b.min.y, c.y - r), max(b.min.z, c.z - r)),
                         max: Vec3(min(b.max.x, c.x + r), min(b.max.y, c.y + r), min(b.max.z, c.z + r)))
    }

    static func halfSize(of solid: LitSolid) -> Vec3 {
        switch solid.shape {
        case let .box(size, _): return size * 0.5
        case let .extrudedText(text, font, height, depth, bevel):
            let w = TextField.width(of: text, fontName: font, height: height) + 2 * TextField.pad(height, bevel)
            return Vec3(w / 2, (height + 2 * TextField.pad(height, bevel)) / 2, depth / 2)
        case let .cutout(width, height):
            return Vec3(width / 2, height / 2, LitStage.cardThickness / 2)
        case let .mesh(_, size):
            return size * 0.5
        }
    }

    /// Whether this tracer can meet meshes at all: false only where it was
    /// told not to walk them in software and the chip has no ray tracing.
    private var meetsMeshes: Bool { softMeshes || device.supportsRaytracing }

    /// The trace, dust and flare passes that meet meshes, or nil when they
    /// could not be made this time: asked for again, they are tried again.
    private func meshPipelines() -> (trace: MTLComputePipelineState, motes: MTLComputePipelineState,
                                     lens: MTLComputePipelineState, caustics: MTLComputePipelineState,
                                     sparks: MTLComputePipelineState, learn: MTLComputePipelineState, light: MTLComputePipelineState)? {
        if let meshPipes { return meshPipes }
        let options = MTLCompileOptions()
        options.mathMode = .fast
        let defines = softMeshes ? "#define HAS_MESH 1\n#define SOFT_MESH 1\n" : "#define HAS_MESH 1\n"
        if failNextMeshShaders > 0 { failNextMeshShaders -= 1; return nil }
        guard let library = try? device.makeLibrary(source: defines + Self.source,
                                                    options: options) else { return nil }
        func pipe(_ name: String) -> MTLComputePipelineState? {
            guard let fn = library.makeFunction(name: name) else { return nil }
            return try? device.makeComputePipelineState(function: fn)
        }
        guard let t = pipe("trace"), let m = pipe("lightMotes"), let l = pipe("lensLights"),
              let c = pipe("shootCaustics"), let s = pipe("placeSparks"), let k = pipe("learnSky"), let i = pipe("learnLight") else { return nil }
        meshPipes = (t, m, l, c, s, k, i)
        return meshPipes
    }

    // MARK: Meshes

    /// Every mesh solid's triangles in the world, ready for the shader, and
    /// the acceleration structure the graphics chip finds them through.
    struct MeshWorld {
        /// The graphics chip's own structure; nil when meshes are walked in
        /// software, through `soft`.
        let accel: MTLAccelerationStructure?
        let triangles: MTLBuffer
        var soft: SoftWorld?
        let atlas: MTLTexture?
        let key: [MeshKey]
        /// The meshes it was made from, held so their pictures' identities
        /// in `key` stay theirs.
        let held: [LitMesh]
    }
    struct MeshKey: Hashable {
        let name: String
        let triangles: Int
        let extent: SIMD3<Float>
        let size: Vec3
        let position: Vec3
        let rotation: Vec3
        let pictures: [ObjectIdentifier?]
        /// The last corner: where a sheet laid on a face is.
        let last: SIMD3<Float>
        /// Its shape read through (`LitMesh.shapeKey`): a blend eased
        /// differently has the same count, size and ends.
        let shape: Int
        let glass: [Float]
        /// Each surface's real material: a change of one numbers the
        /// surfaces' entries again (`meshNatures`).
        let natures: [LitSurface?]
        /// Whether it glows: a glowing surface with no real material of
        /// its own takes an entry too.
        let glows: Bool
        /// Each surface's plain paint: its colour and roughness, its metal,
        /// coat and glow. A part's keyed colour can be all that changes from
        /// one frame to the next (a window lighting up in a still model), and
        /// left out of here it was drawn in the last frame's colours.
        let paint: [SIMD4<Float>]
        /// Where each surface's real material sits in this frame's table.
        let slots: [Float]
    }
    struct GPUMeshTri {
        var n0, n1, n2, uv01, uv2, rect, color, mat: SIMD4<Float>
    }
    private var lastMeshWorld: MeshWorld?

    /// Meshes with their relief moved into their shape
    /// (`MaterialDisplacement`), kept while their shape and materials are
    /// the same, so a video's frames cut each one once.
    private struct DisplacedKey: Hashable {
        let shape: Int
        let triangles: Int
        let extent: SIMD3<Float>
        let natures: [LitSurface?]
    }
    private var displaced: [DisplacedKey: LitMesh] = [:]
    /// The most meshes kept cut: each can be half a million triangles.
    static let mostDisplaced = 3

    private func displacedMesh(_ mesh: LitMesh) -> LitMesh {
        guard mesh.surfaces.contains(where: { MaterialDisplacement.relief(of: $0) != nil }) else { return mesh }
        let key = DisplacedKey(shape: mesh.shapeKey, triangles: mesh.triangleCount, extent: mesh.extent,
                               natures: mesh.surfaces.map(\.layers))
        if var hit = displaced[key] {
            // Its shape is the one kept; its paint is this frame's (a part
            // whose keyed colour is all that changed).
            hit.surfaces = mesh.surfaces
            hit.partOpacities = mesh.partOpacities
            return hit
        }
        let made = MaterialDisplacement.displaced(mesh)
        if displaced.count >= Self.mostDisplaced { displaced.removeAll() }
        displaced[key] = made
        return made
    }
    private var lastMeshAtlas: Atlas?

    /// How much a mesh `extent` big is scaled to fit `size`: evenly, as big
    /// as fits every side that has a size.
    static func meshScale(extent: SIMD3<Float>, size: Vec3) -> Double {
        var scale = Double.infinity
        for (e, s) in [(Double(extent.x), size.x), (Double(extent.y), size.y), (Double(extent.z), size.z)]
            where e > 1e-9 && s > 1e-9 {
            scale = min(scale, s / e)
        }
        return scale.isFinite ? scale : 0
    }

    /// A mesh as the graphics chip keeps it between frames: every triangle
    /// in the mesh's own frame, placed in the room each frame by
    /// `placeMeshes`. Made once per mesh.
    struct LocalMesh {
        let buffer: MTLBuffer
        let triangles: Int
        /// The mesh it was made from, for its software tree.
        var source: LitMesh?
    }
    struct LocalMeshKey: Hashable {
        let name: String
        let triangles: Int
        let extent: SIMD3<Float>
        let first: SIMD3<Float>
        let last: SIMD3<Float>
        /// Its shape read through (`LitMesh.shapeKey`).
        let shape: Int
    }
    struct GPULocalTri {
        var p0, p1, p2, n0, n1, n2, uv01, uv2: SIMD4<Float>
    }
    struct GPUPlace {
        var r0, r1, r2, pos: SIMD4<Float>
        var info: SIMD4<UInt32>
    }
    private var localMeshes: [LocalMeshKey: LocalMesh] = [:]
    /// The most meshes kept on the graphics chip.
    static let mostLocalMeshes = 6

    func localMesh(_ mesh: LitMesh, name: String) -> LocalMesh? {
        // The last corner too: a sheet laid on a face moves with what it
        // carries while the solid's own triangles stay where they were.
        let key = LocalMeshKey(name: name, triangles: mesh.triangleCount, extent: mesh.extent,
                               first: mesh.positions.first ?? .zero, last: mesh.positions.last ?? .zero,
                               shape: mesh.shapeKey)
        if let hit = localMeshes[key] { return hit }
        let n = mesh.triangleCount
        guard n > 0, let buffer = device.makeBuffer(length: n * MemoryLayout<GPULocalTri>.stride,
                                                    options: .storageModeShared) else { return nil }
        let out = buffer.contents().bindMemory(to: GPULocalTri.self, capacity: n)
        // A corner sunk by relief carries how far in how much longer than
        // one its facing is (`placeMeshes`, `natureAt`).
        let sinks = mesh.sinks.count == mesh.positions.count ? mesh.sinks : []
        func facing(_ n: SIMD3<Float>, _ i: Int) -> SIMD4<Float> {
            guard !sinks.isEmpty, sinks[i] > 0, simd_length_squared(n) > 1e-12 else { return SIMD4(n, 0) }
            return SIMD4(simd_normalize(n) * (1 + sinks[i]), 0)
        }
        mesh.positions.withUnsafeBufferPointer { p in
            mesh.normals.withUnsafeBufferPointer { nn in
                mesh.uvs.withUnsafeBufferPointer { uv in
                    mesh.surfaceOfTriangle.withUnsafeBufferPointer { sf in
                        for t in 0..<n {
                            let i = t * 3
                            out[t] = GPULocalTri(
                                p0: SIMD4(p[i], 0), p1: SIMD4(p[i + 1], 0), p2: SIMD4(p[i + 2], 0),
                                n0: facing(nn[i], i), n1: facing(nn[i + 1], i + 1), n2: facing(nn[i + 2], i + 2),
                                uv01: SIMD4(uv[i].x, uv[i].y, uv[i + 1].x, uv[i + 1].y),
                                uv2: SIMD4(uv[i + 2].x, uv[i + 2].y, Float(sf[t]), 0))
                        }
                    }
                }
            }
        }
        if localMeshes.count >= Self.mostLocalMeshes { localMeshes.removeAll() }
        let made = LocalMesh(buffer: buffer, triangles: n, source: softMeshes ? mesh : nil)
        localMeshes[key] = made
        return made
    }

    private lazy var placePipe: MTLComputePipelineState? = {
        guard let lib = try? device.makeLibrary(source: LightTransportShaders.placeSource, options: nil),
              let fn = lib.makeFunction(name: "placeMeshes") else { return nil }
        return try? device.makeComputePipelineState(function: fn)
    }()

    private func meshWorld(for solids: [(LitSolid, LitMesh)], natures: [[Float]], cb: MTLCommandBuffer) -> MeshWorld? {
        let key = solids.enumerated().map { i, pair -> MeshKey in
            let (solid, mesh) = pair
            var size = Vec3.zero
            if case let .mesh(_, s) = solid.shape { size = s }
            return MeshKey(name: solid.name, triangles: mesh.triangleCount, extent: mesh.extent, size: size,
                           position: solid.position, rotation: solid.rotation,
                           pictures: mesh.surfaces.map { $0.picture.map { ObjectIdentifier($0) } },
                           last: mesh.positions.last ?? .zero, shape: mesh.shapeKey,
                           glass: mesh.surfaces.map(\.transmission), natures: mesh.surfaces.map(\.layers),
                           glows: solid.glow?.shines ?? false,
                           paint: mesh.surfaces.flatMap {
                               [SIMD4($0.color, $0.roughness), SIMD4($0.metalness, $0.clearcoat, $0.emission, 0)]
                           },
                           slots: i < natures.count ? natures[i] : [])
        }
        if let last = lastMeshWorld, last.key == key { return last }
        guard let placePipe else { return nil }

        // The meshes' pictures share one atlas.
        var named: [String: CGImage] = [:]
        for (i, (_, mesh)) in solids.enumerated() {
            for (j, surface) in mesh.surfaces.enumerated() {
                if let picture = surface.picture { named["\(i)#\(j)"] = picture }
            }
        }
        let atlas = named.isEmpty ? nil : self.atlas(for: named.keys.sorted(), from: named, cache: &lastMeshAtlas)

        // Each solid: its mesh on the graphics chip, how it is placed, and
        // its surfaces (rectangle in the atlas, colour and roughness, metal
        // coat and glow, its real material's entry), four to a surface.
        var places: [(LocalMesh, GPUPlace)] = []
        var surfaces: [SIMD4<Float>] = []
        var total = 0
        for (i, (solid, mesh)) in solids.enumerated() {
            guard case let .mesh(meshName, size) = solid.shape else { continue }
            let scale = Float(Self.meshScale(extent: mesh.extent, size: size))
            guard scale > 0, let local = localMesh(mesh, name: meshName) else { continue }
            let (r0, r1, r2) = solid.rotationRows
            let base = UInt32(surfaces.count / 4)
            for (j, surface) in mesh.surfaces.enumerated() {
                surfaces.append(atlas?.rects["\(i)#\(j)"] ?? .zero)
                surfaces.append(SIMD4(surface.color.x, surface.color.y, surface.color.z, surface.roughness))
                // A display's glow goes over as a negative: the trace lets it
                // shine and does not light its picture as paint.
                let glow = max(surface.emission, 0)
                surfaces.append(SIMD4(surface.metalness, surface.clearcoat, surface.isDisplay ? -glow : glow,
                                      min(max(surface.transmission, 0), 1)))
                let slot = i < natures.count && j < natures[i].count ? natures[i][j] : 0
                // A sheet on a face is there only as much as its picture covers.
                surfaces.append(SIMD4(slot, surface.cutsOut ? 1 : 0, 0, 0))
            }
            places.append((local, GPUPlace(r0: Self.v4(r0), r1: Self.v4(r1), r2: Self.v4(r2),
                                           pos: Self.v4(solid.position, Double(scale)),
                                           info: SIMD4(UInt32(local.triangles), UInt32(total), base,
                                                       UInt32(mesh.surfaces.count)))))
            total += local.triangles
        }
        guard total > 0,
              let vbuf = device.makeBuffer(length: total * 36, options: .storageModePrivate),
              let tbuf = device.makeBuffer(length: total * MemoryLayout<GPUMeshTri>.stride, options: .storageModePrivate),
              let sbuf = surfaces.withUnsafeBytes({ raw in
                  raw.baseAddress.flatMap { device.makeBuffer(bytes: $0, length: raw.count, options: .storageModeShared) }
              }),
              let place = cb.makeComputeCommandEncoder()
        else { return nil }
        place.setComputePipelineState(placePipe)
        place.setBuffer(vbuf, offset: 0, index: 1)
        place.setBuffer(tbuf, offset: 0, index: 2)
        place.setBuffer(sbuf, offset: 0, index: 4)
        for (local, spot) in places {
            var spot = spot
            place.setBuffer(local.buffer, offset: 0, index: 0)
            place.setBytes(&spot, length: MemoryLayout<GPUPlace>.stride, index: 3)
            let per = MTLSize(width: placePipe.threadExecutionWidth, height: 1, depth: 1)
            place.dispatchThreadgroups(MTLSize(width: (local.triangles + per.width - 1) / per.width, height: 1, depth: 1),
                                       threadsPerThreadgroup: per)
        }
        place.endEncoding()

        if softMeshes {
            // Each mesh's tree, made once in its own frame, and where each
            // stands this frame.
            guard let soft = softWorld(places) else { return nil }
            let made = MeshWorld(accel: nil, triangles: tbuf, soft: soft,
                                 atlas: atlas?.texture, key: key, held: solids.map(\.1))
            lastMeshWorld = made
            return made
        }
        let geometry = MTLAccelerationStructureTriangleGeometryDescriptor()
        geometry.vertexBuffer = vbuf
        geometry.vertexStride = 12
        geometry.vertexFormat = .float3
        geometry.triangleCount = total
        geometry.opaque = true
        let desc = MTLPrimitiveAccelerationStructureDescriptor()
        desc.geometryDescriptors = [geometry]
        let sizes = device.accelerationStructureSizes(descriptor: desc)
        guard let accel = device.makeAccelerationStructure(size: sizes.accelerationStructureSize),
              let scratch = device.makeBuffer(length: max(sizes.buildScratchBufferSize, 16), options: .storageModePrivate),
              let enc = cb.makeAccelerationStructureCommandEncoder() else { return nil }
        enc.build(accelerationStructure: accel, descriptor: desc, scratchBuffer: scratch, scratchBufferOffset: 0)
        enc.endEncoding()
        let made = MeshWorld(accel: accel, triangles: tbuf, atlas: atlas?.texture, key: key, held: solids.map(\.1))
        lastMeshWorld = made
        return made
    }

    // MARK: Meshes without the chip's ray tracing

    /// One mesh's tree of boxes, in its own frame, made once.
    struct SoftTree {
        /// Two `float4`s a node (`LitMeshBVH.packed`).
        let nodes: [SIMD4<Float>]
        let order: [UInt32]
        /// Three corners a triangle, in the mesh's own frame, unscaled.
        let corners: [SIMD4<Float>]
        /// The triangles it was made from: a tree is theirs only while they
        /// are there (`KeptPicture`).
        weak var source: MTLBuffer?
    }
    /// A mesh's triangles the soft library was made from, while they are there.
    private struct KeptBuffer { weak var buffer: MTLBuffer? }
    /// The meshes' trees side by side in three buffers, and each one's place
    /// in the room this frame: the shader turns a ray into each mesh's own
    /// frame and walks its tree there.
    struct SoftWorld {
        let nodes: MTLBuffer
        let order: MTLBuffer
        let corners: MTLBuffer
        /// A header (count in `info.x`), then a `GPUPlace` a mesh: its turn,
        /// place and scale, and in `info` its first triangle, first node and
        /// triangle count.
        let instances: MTLBuffer
    }
    private var softTrees: [ObjectIdentifier: SoftTree] = [:]
    private var lastSoftLibrary: (made: [KeptBuffer], nodes: MTLBuffer, order: MTLBuffer, corners: MTLBuffer,
                                  nodeBases: [UInt32])?

    func softTree(_ local: LocalMesh, mesh: LitMesh) -> SoftTree? {
        let id = ObjectIdentifier(local.buffer)
        if let hit = softTrees[id], hit.source === local.buffer { return hit }
        guard let tree = LitMeshBVH(corners: mesh.positions) else { return nil }
        let made = SoftTree(nodes: tree.packed, order: tree.order,
                            corners: mesh.positions.map { SIMD4($0, 0) }, source: local.buffer)
        if softTrees.count >= Self.mostLocalMeshes { softTrees.removeAll() }
        softTrees[id] = made
        return made
    }

    private func softWorld(_ places: [(LocalMesh, GPUPlace)]) -> SoftWorld? {
        var trees: [SoftTree] = []
        for (local, _) in places {
            guard let mesh = local.source, let tree = softTree(local, mesh: mesh) else { return nil }
            trees.append(tree)
        }
        let library: (nodes: MTLBuffer, order: MTLBuffer, corners: MTLBuffer, nodeBases: [UInt32])
        if let last = lastSoftLibrary, last.made.count == places.count,
           zip(last.made, places).allSatisfy({ $0.buffer === $1.0.buffer }) {
            library = (last.nodes, last.order, last.corners, last.nodeBases)
        } else {
            var nodes: [SIMD4<Float>] = [], order: [UInt32] = [], corners: [SIMD4<Float>] = []
            var bases: [UInt32] = []
            for tree in trees {
                bases.append(UInt32(nodes.count / 2))
                nodes += tree.nodes
                order += tree.order
                corners += tree.corners
            }
            func buffer<T>(_ a: [T]) -> MTLBuffer? {
                a.withUnsafeBytes { r in
                    r.baseAddress.flatMap { device.makeBuffer(bytes: $0, length: max(r.count, 16), options: .storageModeShared) }
                }
            }
            guard let nb = buffer(nodes), let ob = buffer(order), let cb = buffer(corners) else { return nil }
            lastSoftLibrary = (places.map { KeptBuffer(buffer: $0.0.buffer) }, nb, ob, cb, bases)
            library = (nb, ob, cb, bases)
        }
        // Instances: where each mesh's triangles start (the same numbering as
        // the placed triangles the shader reads), and where its tree starts.
        var instances: [GPUPlace] = [GPUPlace(r0: .zero, r1: .zero, r2: .zero, pos: .zero,
                                              info: SIMD4(UInt32(places.count), 0, 0, 0))]
        for (k, (local, place)) in places.enumerated() {
            var p = place
            p.info = SIMD4(place.info.y, library.nodeBases[k], UInt32(local.triangles), 0)
            instances.append(p)
        }
        guard let ib = instances.withUnsafeBytes({ r in
            r.baseAddress.flatMap { device.makeBuffer(bytes: $0, length: r.count, options: .storageModeShared) }
        }) else { return nil }
        return SoftWorld(nodes: library.nodes, order: library.order, corners: library.corners, instances: ib)
    }

    // MARK: Text as a solid

    /// A run of words as a signed distance field on its own plane: negative
    /// inside the letters, in metres, so the shader can stand them up and
    /// round their edges over.
    final class TextField {
        let texture: MTLTexture
        let half: Vec3

        static func pad(_ height: Double, _ bevel: Double) -> Double { height * 0.12 + bevel * 2 }

        static func font(_ name: String, height: Double) -> CTFont {
            CTFontCreateWithName(name as CFString, CGFloat(height), nil)
        }

        /// The width of the line set so its cap-to-descender height is `height`.
        static func width(of text: String, fontName: String, height: Double) -> Double {
            let (line, scale) = Self.line(text, fontName: fontName, height: height)
            return Double(CTLineGetTypographicBounds(line, nil, nil, nil)) * scale
        }

        /// The line set at 100 points, and the metres per point that makes
        /// its ascent plus descent `height`.
        static func line(_ text: String, fontName: String, height: Double) -> (CTLine, Double) {
            let font = Self.font(fontName, height: 100)
            let attr = NSAttributedString(string: text, attributes: [
                kCTFontAttributeName as NSAttributedString.Key: font,
                kCTForegroundColorFromContextAttributeName as NSAttributedString.Key: true,
            ])
            let line = CTLineCreateWithAttributedString(attr)
            let tall = Double(CTFontGetAscent(font) + CTFontGetDescent(font))
            return (line, height / max(tall, 1))
        }

        init?(text: String, fontName: String, height: Double, depth: Double, bevel: Double, device: MTLDevice) {
            let pad = Self.pad(height, bevel)
            let (line, scale) = Self.line(text, fontName: fontName, height: height)
            let widthM = Double(CTLineGetTypographicBounds(line, nil, nil, nil)) * scale + 2 * pad
            let heightM = height + 2 * pad
            let pxPerM = 900 / max(heightM, 1e-3)
            let w = max(8, Int((widthM * pxPerM).rounded())), h = max(8, Int((heightM * pxPerM).rounded()))
            guard w * h < 8_000_000 else { return nil }
            var mask = [UInt8](repeating: 0, count: w * h)
            let drew: Bool = mask.withUnsafeMutableBytes { raw in
                guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                          bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
                ctx.setFillColor(gray: 1, alpha: 1)
                let s = pxPerM * scale
                ctx.translateBy(x: CGFloat(pad * pxPerM), y: CGFloat(pad * pxPerM))
                ctx.scaleBy(x: CGFloat(s), y: CGFloat(s))
                let descent = CTFontGetDescent(Self.font(fontName, height: 100))
                ctx.textPosition = CGPoint(x: 0, y: descent)
                CTLineDraw(line, ctx)
                return true
            }
            guard drew else { return nil }
            // A bitmap context's memory runs top row first, as the field does.
            let mPerPx = Float(1 / pxPerM)
            let flipped = Self.signedDistance(mask: mask, width: w, height: h).map { $0 * mPerPx }
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: w, height: h,
                                                                mipmapped: false)
            desc.usage = .shaderRead
            guard let tex = device.makeTexture(descriptor: desc) else { return nil }
            flipped.withUnsafeBytes {
                if let base = $0.baseAddress {
                    tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: base,
                                bytesPerRow: w * 4)
                }
            }
            texture = tex
            half = Vec3(Double(w) / pxPerM / 2, Double(h) / pxPerM / 2, depth / 2)
        }

        /// Signed Euclidean distance in pixels from each pixel to the edge of
        /// the shape (mask over half), negative inside.
        static func signedDistance(mask: [UInt8], width w: Int, height h: Int) -> [Float] {
            let inside = mask.map { $0 >= 128 }
            let toInside = edt(inside.map { $0 ? 0 : Float.greatestFiniteMagnitude }, w, h)
            let toOutside = edt(inside.map { $0 ? Float.greatestFiniteMagnitude : 0 }, w, h)
            var out = [Float](repeating: 0, count: w * h)
            for i in 0..<(w * h) {
                out[i] = inside[i] ? -(toOutside[i].squareRoot() - 0.5) : (toInside[i].squareRoot() - 0.5)
            }
            return out
        }

        /// Squared Euclidean distance transform (Felzenszwalb and Huttenlocher).
        static func edt(_ grid: [Float], _ w: Int, _ h: Int) -> [Float] {
            var g = grid
            let n = max(w, h)
            var f = [Float](repeating: 0, count: n), d = [Float](repeating: 0, count: n)
            var v = [Int](repeating: 0, count: n), z = [Float](repeating: 0, count: n + 1)
            func pass(_ len: Int) {
                var k = 0
                v[0] = 0; z[0] = -.greatestFiniteMagnitude; z[1] = .greatestFiniteMagnitude
                if len > 1 {
                    for q in 1..<len {
                        var s: Float
                        repeat {
                            let p = v[k]
                            s = ((f[q] + Float(q * q)) - (f[p] + Float(p * p))) / Float(2 * q - 2 * p)
                            if s <= z[k] { k -= 1 } else { break }
                        } while k >= 0
                        k += 1
                        v[k] = q; z[k] = s; z[k + 1] = .greatestFiniteMagnitude
                    }
                }
                k = 0
                for q in 0..<len {
                    while z[k + 1] < Float(q) { k += 1 }
                    let p = v[k]
                    d[q] = Float((q - p) * (q - p)) + f[p]
                }
            }
            for x in 0..<w {
                for y in 0..<h { f[y] = min(g[y * w + x], 1e20) }
                pass(h)
                for y in 0..<h { g[y * w + x] = d[y] }
            }
            for y in 0..<h {
                for x in 0..<w { f[x] = g[y * w + x] }
                pass(w)
                for x in 0..<w { g[y * w + x] = d[x] }
            }
            return g
        }
    }

    // MARK: An extruded block's fibres

    /// An extruded block's outline as a distance field on its own plane, in
    /// metres, with room round it for strands `reach` metres long: the shell
    /// its fur grows in (`fibreShell`).
    final class OutlineField {
        let texture: MTLTexture
        let half: Vec3

        init?(_ outline: LitMesh.FibreOutline, scale: Double, reach: Double, device: MTLDevice) {
            guard scale > 0, outline.size.width > 0, outline.size.height > 0 else { return nil }
            // In the mesh's units: the outline's box with room for the strands.
            let pad = reach / scale + outline.bevel + 1
            let widthU = Double(outline.size.width) + 2 * pad, heightU = Double(outline.size.height) + 2 * pad
            let pxPerU = min(1024 / max(widthU, heightU), 8)
            let w = max(8, Int((widthU * pxPerU).rounded())), h = max(8, Int((heightU * pxPerU).rounded()))
            var mask = [UInt8](repeating: 0, count: w * h)
            let drew: Bool = mask.withUnsafeMutableBytes { raw in
                guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                          bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
                // The outline's top (its y of 0) at the top row, as the field
                // runs.
                ctx.translateBy(x: 0, y: CGFloat(h))
                ctx.scaleBy(x: CGFloat(pxPerU), y: CGFloat(-pxPerU))
                ctx.translateBy(x: CGFloat(pad), y: CGFloat(pad))
                ctx.setFillColor(gray: 1, alpha: 1)
                ctx.addPath(outline.path)
                ctx.fillPath(using: .evenOdd)
                return true
            }
            guard drew else { return nil }
            let mPerPx = Float(scale / pxPerU)
            let field = TextField.signedDistance(mask: mask, width: w, height: h).map { $0 * mPerPx }
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: w, height: h,
                                                                mipmapped: false)
            desc.usage = .shaderRead
            guard let tex = device.makeTexture(descriptor: desc) else { return nil }
            field.withUnsafeBytes {
                if let base = $0.baseAddress {
                    tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: base, bytesPerRow: w * 4)
                }
            }
            texture = tex
            half = Vec3(Double(w) / pxPerU / 2 * scale, Double(h) / pxPerU / 2 * scale, outline.depth * scale / 2)
        }
    }
    private var outlineCache: [String: OutlineField] = [:]

    /// The shell a mesh solid's fur grows in, as a solid of words does
    /// (kind 1) but drawing only its strands: the block itself is the mesh.
    /// Nil where the mesh wears no fibres or has no outline.
    private func fibreShell(_ solid: LitSolid, _ mesh: LitMesh, slots: [Float], quality: Quality,
                            fieldIndex: Int) -> (GPUSolid, MTLTexture)? {
        guard let outline = mesh.fibreOutline, case let .mesh(_, size) = solid.shape,
              let i = mesh.surfaces.indices.first(where: { i in
                  mesh.surfaces[i].layers?.fibre != nil && i < slots.count && slots[i] > 0
                      && (mesh.surfaces[i].picture == nil
                          || !mesh.surfaces.contains { $0.layers?.fibre != nil && $0.picture == nil })
              }),
              let fibre = mesh.surfaces[i].layers?.fibre?.bounded else { return nil }
        let scale = Self.meshScale(extent: mesh.extent, size: size)
        let key = "\(outline.key)|\((scale * 1e7).rounded())|\((fibre.length * 1e6).rounded())"
        let field: OutlineField
        if let hit = outlineCache[key] {
            field = hit
        } else {
            guard let made = OutlineField(outline, scale: scale, reach: fibre.length, device: device) else { return nil }
            if outlineCache.count > 8 { outlineCache.removeAll() }
            outlineCache[key] = made
            field = made
        }
        let (r0, r1, r2) = solid.rotationRows
        let c = mesh.surfaces[i].color
        let bevel = min(max(outline.bevel * scale, 0), field.half.z * 0.95)
        return (GPUSolid(r0: Self.v4(r0), r1: Self.v4(r1), r2: Self.v4(r2), pos: Self.v4(solid.position, 1),
                         half: Self.v4(field.half, bevel), color: SIMD4(c.x, c.y, c.z, 1), mat: SIMD4(0, 0, 0, -1),
                         extra: SIMD4(Float(fieldIndex), slots[i], 0, 0), uv: Self.fibreShape(fibre),
                         shine: Self.fibreLook(fibre, steps: Self.fibreSteps(quality), shellOnly: true)),
                field.texture)
    }

    private func field(for solid: LitSolid) -> TextField? {
        guard case let .extrudedText(text, font, height, depth, bevel) = solid.shape else { return nil }
        let key = "\(text)|\(font)|\(height)|\(depth)|\(bevel)"
        if let hit = fieldCache[key] { return hit }
        guard let made = TextField(text: text, fontName: font, height: height, depth: depth, bevel: bevel,
                                   device: device) else { return nil }
        if fieldCache.count > 8 { fieldCache.removeAll() }
        fieldCache[key] = made
        return made
    }

    func pictureTexture(_ image: CGImage) -> MTLTexture? {
        let key = ObjectIdentifier(image)
        if let hit = pictureCache[key], hit.source === image { return hit.texture }
        let w = image.width, h = image.height
        guard w > 0, h > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let ok: Bool = bytes.withUnsafeMutableBytes { raw in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: w, height: h,
                                                            mipmapped: false)
        desc.usage = .shaderRead
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        bytes.withUnsafeBytes {
            if let base = $0.baseAddress {
                tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: base, bytesPerRow: w * 4)
            }
        }
        pictureCache = pictureCache.filter { $0.value.source != nil }
        if pictureCache.count > 8 { pictureCache.removeAll() }
        pictureCache[key] = KeptPicture(source: image, texture: tex)
        return tex
    }

    // MARK: The light all round

    /// The last environment's map on the graphics chip, kept while the
    /// scene's environment stays the same: one only, about 12 MB (the map
    /// and its tables), and nothing of it kept on the processor's side.
    private var lastEnvironment: (key: String, size: CGSize, chip: EnvironmentMap.OnChip)?
    private var lastEnvironmentFailure: String?

    /// The sky over a scene, kept while its moment stays the same.
    private func sky(_ day: Daylight) -> (chip: EnvironmentMap.OnChip, size: CGSize)? {
        let day = day.bounded, sun = day.sun
        let key = "daylight|\(sun.altitude)|\(sun.azimuth)|\(day.north)|\(day.weather.rawValue)|\(day.year)-\(day.month)-\(day.day)"
        if let last = lastEnvironment, last.key == key { return (last.chip, last.size) }
        let map = EnvironmentMap(daylight: day)
        guard var chip = map.onChip(device) else { return nil }
        chip.probability = map.probability
        let size = CGSize(width: map.width, height: map.height)
        lastEnvironment = (key, size, chip)
        return (chip, size)
    }

    /// Paths walked back from the view to learn where the sky gets in.
    static let skyPaths = 262_144
    /// How a place's own light is learnt (`learnLight`): as many patches and
    /// ways as the shader has (`GUIDE_PATCHES`, `GUIDE_WAYS`), and one path
    /// for every so many samples the picture takes, up to the most.
    static let guideParts = 16384 * 128
    static let guideEvery = 48, guidePathsMost = 4_194_304
    /// Tests only: false aims at the whole sky.
    var aimsAtTheSkyThatShows = true
    /// Tests only: false sends a place's bounces by plain chance.
    var aimsAtTheLight = true
    /// Tests only: false leaves its glowing surfaces to be met by chance.
    var aimsAtGlows = true

    /// The scene's environment as the tracer reads it, or nil where it has
    /// none (an off dome, a picture that will not open): then the scene is
    /// lit as it was before there were any.
    private func environment(_ env: LitEnvironment) -> (chip: EnvironmentMap.OnChip, size: CGSize)? {
        let env = env.bounded
        guard env.intensity > 0 else { return nil }
        var key = "\(env.kind.rawValue)|\(env.intensity)|\(env.turn)"
        if env.kind == .picture {
            guard let path = env.picturePath else { return nil }
            let stamp = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date)?
                .timeIntervalSince1970 ?? 0
            key += "|\(path)|\(stamp)"
        }
        if let last = lastEnvironment, last.key == key { return (last.chip, last.size) }
        // A picture that would not open is not read again every frame.
        if lastEnvironmentFailure == key { return nil }
        let made: EnvironmentMap?
        if env.kind == .picture {
            made = env.picturePath.flatMap { EnvironmentMap(picture: URL(fileURLWithPath: $0), env: env) }
        } else {
            made = EnvironmentMap(procedural: env)
        }
        guard let map = made, let chip = map.onChip(device) else {
            lastEnvironmentFailure = key
            return nil
        }
        lastEnvironmentFailure = nil
        let size = CGSize(width: map.width, height: map.height)
        lastEnvironment = (key, size, chip)
        return (chip, size)
    }

    // MARK: Render

    /// Why the last render came back empty, or nil when it drew.
    public private(set) var lastFailure: String?
    /// Called before each pass of samples is handed to the graphics chip: a
    /// finished frame's tracer waits there for the canvas's
    /// (`RealLightMemo.giveWayToTheCanvas`). Never changes what is drawn.
    public var beforeEachPass: (() -> Void)?
    /// Set by a command buffer that ended in error during this attempt.
    private var droppedBuffer: String?
    /// Tests only: false leaves the bounced light and the light all round
    /// as traced, grain and all, to measure what the smoothing takes away.
    var smoothsBouncedLight = true
    /// Whether the light kept sharp is smoothed where its samples disagree
    /// (`sharpPrep`, `sharpAtrous`). Off only to measure what it takes away.
    var smoothsSharpLight = true
    /// Tests only: false tells a place's pixels apart one by one as they are
    /// smoothed, not by what is round each, to measure what that is worth.
    var smoothsByWhatIsRound = true
    /// Tests only: this many command buffers are treated as dropped by the
    /// graphics chip, the way a loaded machine's GPU times one out.
    var dropNextCommandBuffers = 0
    /// The same for the shaders that meet meshes: this many of the next tries
    /// at making them fail, as they can when the machine is out of breath.
    var failNextMeshShaders = 0

    /// True when `cb` ended in error (or a test said to drop it), noting why.
    private func dropped(_ cb: MTLCommandBuffer) -> Bool {
        if dropNextCommandBuffers > 0 {
            dropNextCommandBuffers -= 1
            droppedBuffer = "the graphics chip dropped a command buffer (a test asked it to)"
            return true
        }
        guard cb.status == .error else { return false }
        droppedBuffer = "the graphics chip dropped a command buffer: "
            + (cb.error.map { "\($0)" } ?? "no error given")
        return true
    }

    /// Asked before each strip of a pass; true stops the frame there, with
    /// nothing made.
    public var givesUp: (@Sendable () -> Bool)?

    /// How long one strip of a pass may keep the graphics chip, about. A
    /// whole pass of a room at the size of a window is over a second in one
    /// piece, and until it ends nothing else on the Mac can draw: menus
    /// opened a second late now and then. Every cut costs a little, because
    /// the chip runs dry at the end of each strip: a furnished room took 7
    /// percent longer to trace in strips of 100 ms and 31 percent longer in
    /// strips of 24 (2026-12-25), so they are no shorter than they need be.
    var stripMS = 100.0
    /// The most strips a pass of the last frame went in.
    private(set) var mostStrips = 0

    /// How many rows a strip has: as many as fit its time, in whole thread
    /// groups.
    static func stripRows(of height: Int, groupHeight: Int, msPerRow: Double, stripMS: Double) -> Int {
        let fit = stripMS / max(msPerRow, 1e-6)
        guard fit < Double(height) else { return height }
        return min(max(Int(fit) / groupHeight, 1) * groupHeight, height)
    }

    /// Renders `scene` at `size` pixels. `pictures` are the images solids
    /// name for their front faces. Nil when the graphics chip cannot; then
    /// `lastFailure` says why. A command buffer the chip drops (it times one
    /// out when the machine is loaded) is tried once more before giving up.
    public func render(_ scene: LitScene, size: CGSize, quality: Quality = .preview,
                       pictures: [String: CGImage] = [:], meshes: [String: LitMesh] = [:],
                       depths: Bool = false) -> Frame? {
        var scene = scene
        if scene.photo != nil || scene.daylight != nil { scene = photographed(scene, size: size, pictures: pictures, meshes: meshes) }
        let fine = depths ? nil : quality.fine(for: size)
        let work = fine == nil ? size : CGSize(width: max(size.width.rounded(), 8) * 2, height: max(size.height.rounded(), 8) * 2)
        for attempt in 0..<2 {
            droppedBuffer = nil
            if var frame = renderOnce(scene, size: work, quality: fine ?? quality, pictures: pictures,
                                      meshes: meshes, depths: depths) {
                lastFailure = nil
                frame.ev = scene.photo?.ev
                frame.kelvin = scene.photo?.kelvin
                return frame
            }
            guard let why = droppedBuffer else {
                lastFailure = "nothing drawn (the graphics chip could not make what the scene needs)"
                return nil
            }
            lastFailure = attempt == 0 ? why : why + ", twice in a row"
        }
        return nil
    }

    /// A scene in real units made ready for the picture: its sun and moon
    /// among its lights, and all its light multiplied by what the camera's
    /// exposure is, so the trace works in the picture's own brightness
    /// whether it is noon or a moonlit night.
    private func photographed(_ scene: LitScene, size: CGSize, pictures: [String: CGImage],
                              meshes: [String: LitMesh]) -> LitScene {
        var lit = scene
        let photo = (scene.photo ?? .standard).bounded
        var skyward = 0.0
        if let day = scene.daylight?.bounded {
            let sky = SkyModel(day)
            lit.lights += [LitLight.disc(toward: day.toSun, light: sky.sunLight, radius: SunPosition.sunRadius),
                           LitLight.disc(toward: day.toMoon, light: sky.moonLight, radius: SunPosition.moonRadius)].compactMap { $0 }
            skyward = sky.skyOnGround.y
        }
        lit.photo = photo
        lit.lens.exposure = 0
        func exposed(_ by: Double) -> LitScene {
            var out = lit
            for i in out.lights.indices { out.lights[i].intensity *= by }
            out.skyScale = by
            return out
        }
        var scale = photo.ev.map { LitPhoto.scale(ev: $0) }
        var white = photo.kelvin
        if scale == nil || white == nil {
            // A small quick picture of the same view, read as a camera's
            // meter reads it.
            let lamps = lit.lights.filter { $0.kind != .sun }.map { $0.intensity }.max() ?? 0
            let guess = LitPhoto.scale(metered: max(skyward * 0.05, lamps * 0.02, 1e-6))
            let tall = 72.0, wide = min(max((tall * Double(size.width / max(size.height, 1))).rounded(), 24), 240)
            var quality = Quality.placed(samples: 48, bounces: 5, displaces: false)
            quality.samplesPerPass = 16
            droppedBuffer = nil
            let seen = Meter()
            if renderOnce(exposed(guess), size: CGSize(width: wide, height: tall), quality: quality, pictures: pictures,
                          meshes: meshes, depths: false, meter: seen) != nil, let read = seen.reading() {
                if scale == nil { scale = LitPhoto.scale(metered: read.luminance / guess) }
                if white == nil {
                    let judged = LitPhoto.judged(white: read.white)
                    lit.photoWhite = judged
                    white = LitPhoto.kelvin(of: judged)
                }
            }
        }
        lit.photo?.kelvin = white ?? 6500
        let settled = (scale ?? 1) * pow(2, photo.stops)
        lit.photo?.ev = LitPhoto.ev(scale: settled)
        return exposed(settled)
    }

    /// What a camera's meter saw: the light at each pixel, and the colour of
    /// the surface it came off.
    final class Meter {
        var light: [SIMD4<Float>] = []
        var surface: [SIMD4<Float>] = []

        /// How bright the view is, middling, and how warm the light on it.
        func reading() -> (luminance: Double, white: Vec3)? {
            guard !light.isEmpty, light.count == surface.count else { return nil }
            func lum(_ c: SIMD4<Float>) -> Double { Double(0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z) }
            let lums = light.map { max(lum($0), 1e-9) }
            let sorted = lums.sorted()
            let lo = sorted[sorted.count / 10], hi = sorted[sorted.count * 9 / 10]
            // The middle of what is there, blown windows and black corners
            // held to the tenth from either end.
            var sum = 0.0
            for l in lums { sum += log(min(max(l, lo), hi)) }
            let middle = exp(sum / Double(lums.count))
            // The light's colour: what came off each surface over the
            // surface's own colour, each pixel counting once.
            var tint = Vec3.zero
            for (c, a) in zip(light, surface) {
                let l = lum(c)
                guard l > lo, l < hi * 1.0001, a.x > 0.02, a.y > 0.02, a.z > 0.02 else { continue }
                let e = Vec3(Double(c.x / a.x), Double(c.y / a.y), Double(c.z / a.z))
                let el = 0.2126 * e.x + 0.7152 * e.y + 0.0722 * e.z
                if el > 0 { tint = tint + e * (1 / el) }
            }
            return (middle, tint == .zero ? Vec3(1, 1, 1) : tint)
        }
    }

    private func renderOnce(_ scene: LitScene, size: CGSize, quality: Quality,
                            pictures: [String: CGImage], meshes: [String: LitMesh],
                            depths: Bool, meter: Meter? = nil) -> Frame? {
        let started = CFAbsoluteTimeGetCurrent()
        let W = max(Int(size.width.rounded()), 8), H = max(Int(size.height.rounded()), 8)
        let bounds = Self.bounds(of: scene)
        let far = max(bounds.size.length * 2, 50)

        // Solids, with their fields and pictures.
        var fields: [MTLTexture] = []
        var pics: [MTLTexture] = []
        var pictureSlots: [String: Int] = [:]
        var solids: [GPUSolid] = []
        // Cutout cards' pictures share one atlas.
        let cutNames = scene.solids.flatMap { solid -> [String] in
            if case .cutout = solid.shape { return [solid.pictureName, solid.shinePictureName].compactMap { $0 } }
            return []
        }
        let atlas = self.atlas(for: cutNames, from: pictures, cache: &lastAtlas)
        // Mesh solids are not in the shader's list of solids: they are met
        // through the acceleration structure.
        let meshSolids: [(LitSolid, LitMesh)] = scene.solids.compactMap { solid in
            guard case let .mesh(name, _) = solid.shape, let mesh = meshes[name], mesh.triangleCount > 0 else {
                return nil
            }
            // A finished frame moves each material's relief into its shape.
            return (solid, quality.displaces ? displacedMesh(mesh) : mesh)
        }
        // A solid that cannot be met this time is not left out of the picture:
        // one was, for good and with nothing said, whenever its shaders failed
        // to be made once (a tree gone from its own shadow test on GitHub's
        // loaded runner, 2026-12-25). `render` tries again, then says so.
        let meetsThem = !meshSolids.isEmpty && meetsMeshes
        let meshPipes = meetsThem ? meshPipelines() : nil
        if meetsThem, meshPipes == nil {
            droppedBuffer = "the shaders that meet solids could not be made"
            return nil
        }
        // Real materials' entries: the meshes' surfaces first, numbered as
        // their world numbers them, then each solid's own.
        let glowSlots = Self.glowLightSlots(scene)
        // Photos laid on materials share one atlas of their sheets.
        let photoPaths = Array(Set(meshSolids.flatMap { $0.1.surfaces.compactMap { $0.layers?.pattern?.photo } }
            + scene.solids.compactMap { $0.material.surface?.pattern?.photo })).sorted()
        var photoSheets: [String: CGImage] = [:]
        var prepared: [String: PreparedPhoto] = [:]
        for path in photoPaths {
            guard let photo = PhotoMaterialLibrary.shared.prepared(path) else { continue }
            prepared[path] = photo
            photoSheets[path] = photo.sheet
        }
        let photoAtlas = photoSheets.isEmpty ? nil : self.atlas(for: photoSheets.keys.sorted(), from: photoSheets,
                                                           cache: &lastPhotoAtlas,
                                                           largest: Self.largestPhotoAtlas)
        var photos: [String: MaterialPatternShader.PhotoPlace] = [:]
        for (path, photo) in prepared {
            if let at = photoAtlas?.rects[path] { photos[path] = MaterialPatternShader.PhotoPlace(photo, at: at) }
        }
        let meshNatures = Self.meshNatures(meshSolids, glowLights: glowSlots, photos: photos)
        var natures = meshNatures.entries
        var world: MeshWorld?
        var stages: [String: Double] = [:]
        func timed(_ stage: String, _ cb: MTLCommandBuffer) {
            stages[stage, default: 0] += max(cb.gpuEndTime - cb.gpuStartTime, 0) * 1000
        }
        if meshPipes != nil, let cb = queue.makeCommandBuffer() {
            world = meshWorld(for: meshSolids, natures: meshNatures.slots, cb: cb)
            cb.commit()
            cb.waitUntilCompleted()
            if dropped(cb) { lastMeshWorld = nil; return nil }
            guard world != nil else {
                droppedBuffer = "the solids could not be stood in the room"
                return nil
            }
            timed("world", cb)
        }
        let trace = world == nil ? tracePipe : (meshPipes?.trace ?? tracePipe)
        let motesP = world == nil ? motesPipe : (meshPipes?.motes ?? motesPipe)
        let lensP = world == nil ? lensPipe : (meshPipes?.lens ?? lensPipe)
        let causticsP = world == nil ? causticsPipe : (meshPipes?.caustics ?? causticsPipe)
        func bindMeshes(_ enc: MTLComputeCommandEncoder) {
            guard let world else { return }
            if let accel = world.accel {
                enc.setAccelerationStructure(accel, bufferIndex: 10)
            } else if let soft = world.soft {
                enc.setBuffer(soft.nodes, offset: 0, index: 10)
                enc.setBuffer(soft.corners, offset: 0, index: 12)
                enc.setBuffer(soft.order, offset: 0, index: 13)
                enc.setBuffer(soft.instances, offset: 0, index: 14)
            }
            enc.setBuffer(world.triangles, offset: 0, index: 11)
        }
        for solid in scene.solids {
            let m = solid.material.bounded
            let (r0, r1, r2) = solid.rotationRows
            var kind = 0.0, half = Self.halfSize(of: solid), bevel = 0.0, fieldIndex = 0.0
            var uv = SIMD4<Float>.zero, shine = SIMD4<Float>.zero
            switch solid.shape {
            case let .box(_, b):
                bevel = min(max(b, 0), min(half.x, min(half.y, half.z)))
            case .cutout:
                // A card with no picture in the atlas is not there at all.
                guard let name = solid.pictureName, let rect = atlas?.rects[name] else { continue }
                kind = 2
                uv = rect
                if let name = solid.shinePictureName, let rect = atlas?.rects[name] { shine = rect }
            case .mesh:
                continue
            case let .extrudedText(_, _, _, _, b):
                guard let f = field(for: solid), fields.count < 4 else { continue }
                kind = 1
                half = f.half
                bevel = min(max(b, 0), half.z * 0.95)
                fieldIndex = Double(fields.count)
                fields.append(f.texture)
            }
            var pictureIndex = -1.0
            if kind != 2, let name = solid.pictureName, let image = pictures[name] {
                if let slot = pictureSlots[name] {
                    pictureIndex = Double(slot)
                } else if pics.count < 4, let tex = pictureTexture(image) {
                    pictureSlots[name] = pics.count
                    pictureIndex = Double(pics.count)
                    pics.append(tex)
                }
            }
            var base = Self.linear(m.rgb)
            if let s = m.surface, s.isWindow {
                let pane = s.windowPane(color: m.rgbLinear)
                base = SIMD3(Float(pane.x), Float(pane.y), Float(pane.z))
            }
            var natureSlot: Float = 0
            let glow = Self.glowEntry(solid.glow)
            if let layers = m.surface ?? (glow != .zero ? LitSurface() : nil) {
                natureSlot = Float(natures.count / Self.natureStride + 1)
                natures += Self.nature(layers, rows: (r0, r1, r2), at: solid.position,
                                       glow: glow != .zero ? glow : Self.emissionEntry(layers, color: base),
                                       glowLight: glow != .zero ? glowSlots[solid.name] ?? -1 : -1,
                                       half: (solid.standingSize ?? .zero) * 0.5, photos: photos)
                // Fibres stand off a box or words (a card is paper thin).
                if kind != 2, let fibre = layers.fibre {
                    uv = Self.fibreShape(fibre)
                    shine = Self.fibreLook(fibre, steps: Self.fibreSteps(quality), shellOnly: false)
                }
            }
            // R's rows: the shader's world-to-local sums row_i * d_i, which
            // is the transpose (the undoing turn), and local-to-world dots
            // each row with the vector.
            solids.append(GPUSolid(
                r0: Self.v4(r0), r1: Self.v4(r1), r2: Self.v4(r2),
                pos: Self.v4(solid.position, kind), half: Self.v4(half, bevel),
                color: SIMD4(base.x, base.y, base.z, Float(m.roughness)),
                mat: SIMD4(Float(m.metalness), Float(m.clearcoat), Float(m.transmission), Float(pictureIndex)),
                extra: SIMD4(Float(fieldIndex), natureSlot, 0, 0), uv: uv, shine: shine))
        }

        // Fur, plush and felt on an extruded block: a shell of strands over
        // the mesh, from the block's outline.
        if world != nil {
            for (index, (solid, mesh)) in meshSolids.enumerated() where fields.count < 4 {
                guard let (shell, texture) = fibreShell(solid, mesh, slots: meshNatures.slots[index],
                                                        quality: quality, fieldIndex: fields.count) else { continue }
                fields.append(texture)
                solids.append(shell)
            }
        }

        // The set carried on past its edges: its wall and its floor wait in
        // the buffer after the solids a ray can meet, which `counts` leaves
        // them out of.
        let carriedOn = Self.carriedOn(scene, solids: solids, meshSolids: meshSolids, slots: meshNatures.slots)

        // What glass there is for the photons to be thrown at: a sphere
        // round each glass solid and each mesh with a glass surface. Window
        // glass bends nothing, so none are thrown at it.
        let waterSlots = Self.waterSlots(natures)
        var glassSpheres: [SIMD4<Float>] = solids.compactMap { s in
            guard s.mat.z > 0, s.pos.w != 2, !waterSlots.contains(Int(s.extra.y.rounded())) else { return nil }
            return SIMD4(s.pos.x, s.pos.y, s.pos.z, simd_length(SIMD3(s.half.x, s.half.y, s.half.z)))
        }
        if world != nil {
            for (solid, mesh) in meshSolids where mesh.surfaces.contains(where: {
                $0.transmission > 0 && $0.layers?.isWindow != true && $0.layers?.detail != .waves
            }) {
                guard case let .mesh(_, size) = solid.shape else { continue }
                let scale = Self.meshScale(extent: mesh.extent, size: size)
                let reach = Double(simd_length(mesh.extent)) / 2 * scale
                guard reach > 0 else { continue }
                glassSpheres.append(Self.v4(solid.position, reach))
            }
        }

        var lights: [GPULight] = []
        for l in scene.lights {
            let rgb = Self.linear(l.rgb)
            let kind: Double
            switch l.kind {
            case .spot: kind = 0
            case .omni: kind = 1
            case .sun: kind = 2
            case .area: kind = 3
            }
            let (outer, inner) = l.coneHalfAngles
            var dir = l.direction
            if dir == .zero { dir = Vec3(0, -1, 0) }
            let radius = l.kind == .sun ? max(l.size, 0.05) / 2 * .pi / 180 : max(l.size, 0.001) / 2
            var a = dir.cross(Vec3(0, 1, 0)).normalized
            if a == .zero { a = Vec3(1, 0, 0) }
            let b = a.cross(dir).normalized
            let power = Float(max(l.intensity, 0))
            lights.append(GPULight(
                pos: Self.v4(l.position, kind), dir: Self.v4(dir, radius),
                color: SIMD4(rgb.x * power, rgb.y * power, rgb.z * power, Float(cos(outer * .pi / 180))),
                extra: SIMD4(Float(cos(inner * .pi / 180)), Float(max(l.size, 0.01) / 2), 0, 0),
                u: Self.v4(a), v: Self.v4(b)))
            // A strip of light: its own width and height, lit on one side.
            if l.kind == .area, let panel = l.panel {
                let across = panel.across.normalized
                lights[lights.count - 1].dir.w = Float(max(panel.halfWidth, panel.halfHeight))
                lights[lights.count - 1].extra.y = Float(max(panel.halfWidth, panel.halfHeight))
                lights[lights.count - 1].u = Self.v4(across, max(panel.halfWidth, 1e-4))
                lights[lights.count - 1].v = Self.v4(dir.cross(across).normalized, max(panel.halfHeight, 1e-4))
            }
        }
        // Each glowing pane's light, over its face, lit on both sides: in
        // the order `glowLightSlots` numbered them.
        for l in Self.glowLights(of: scene) {
            guard let panel = l.panel else { continue }
            let rgb = Self.linear(l.rgb)
            let power = Float(max(l.intensity, 0))
            let facing = l.direction == .zero ? Vec3(0, 0, 1) : l.direction
            let across = panel.across.normalized
            let up = facing.cross(across).normalized
            lights.append(GPULight(
                pos: Self.v4(l.position, 3), dir: Self.v4(facing, max(panel.halfWidth, panel.halfHeight)),
                color: SIMD4(rgb.x * power, rgb.y * power, rgb.z * power, -1),
                extra: SIMD4(1, Float(max(panel.halfWidth, panel.halfHeight)), 1, Float(max(panel.halfThickness, 0))),
                u: Self.v4(across, max(panel.halfWidth, 1e-4)), v: Self.v4(up, max(panel.halfHeight, 1e-4))))
        }

        let cam = scene.camera
        let (f, r, u) = cam.basis
        let tanHalf = tan(min(max(cam.fieldOfView, 1), 170) * .pi / 360)
        let focus = (cam.target - cam.position).length
        let air = scene.air
        let bg = Self.linear(scene.backgroundRGB)
        let bgI = Float(max(scene.backgroundIntensity, 0))
        let lens = scene.lens
        let exposure = pow(2.0, lens.exposure)
        // The air fills the room the scene's solids make, no further: a
        // window looks out on clear sky, not on more haze.
        let airBox = Self.dustBounds(of: scene)
        let motes = air.motes(in: airBox, atSeconds: scene.seconds)
        let envMap = scene.daylight.map { sky($0) } ?? scene.environment.flatMap { environment($0) }
        let (sparks, sparkLights) = scene.sparks.map(Self.packed) ?? ([], [])
        var uniforms = GPUUniforms(
            camPos: Self.v4(cam.position, tanHalf),
            camF: Self.v4(f, Double(W) / Double(H)),
            camR: Self.v4(r, cam.optics.map { $0.focusDistance } ?? focus),
            // A dust mote's blur: the lens's circle where there is one.
            camU: Self.v4(u, cam.optics.map { $0.radius * Double(H) / (2 * max($0.focusDistance, 0.01) * tanHalf) }
                             ?? Double(H) * 0.012),
            air: SIMD4(Float(max(air.density, 0)), Float(min(max(air.forwardScatter, -0.95), 0.95)),
                       Float(min(max(air.wisps, 0), 1)), Float(scene.seconds)),
            // The light all round takes the place of the even ambient.
            airColor: { let c = Self.linear(air.rgb)
                        return SIMD4(c.x, c.y, c.z, envMap == nil ? Float(max(scene.ambient, 0)) : 0) }(),
            background: SIMD4(bg.x * bgI, bg.y * bgI, bg.z * bgI, Float(far)),
            lens: SIMD4(Float(min(max(lens.bloom, 0), 1)), Float(min(max(lens.flare, 0), 1)), Float(exposure),
                        quality.isPlace ? (meter == nil ? 400 : 60_000) : quality.samples > 1 ? 12 : 6),
            counts: SIMD4(UInt32(solids.count), UInt32(lights.count), UInt32(W), UInt32(H)),
            // x: samples a pass, and where the samples start above them.
            quality: SIMD4(UInt32(min(max(quality.samplesPerPass, 1), 0xFFFF)) | UInt32(quality.sampleStart & 0xFFFF) << 16,
                           UInt32(max(quality.airSteps, 1)),
                           UInt32(max(quality.bounces, 0)), UInt32(scene.seconds * 60) & 0xFFFF),
            // z, w: the lens's falloff and grain, as float bits.
            extra: SIMD4(UInt32(motes.count), 0, Float(lens.bounded.vignette).bitPattern,
                         Float(lens.bounded.grain).bitPattern),
            airLo: Self.v4(airBox.min), airHi: Self.v4(airBox.max),
            env: {
                var env = envMap.map { SIMD4<Float>(Float($0.size.width), Float($0.size.height), scene.daylight == nil ? 1 : Float(scene.skyScale ?? 1), 0) } ?? .zero
                env.w = Float(sparkLights.count / 2)
                return env
            }(),
            aperture: cam.optics.map {
                SIMD4(Float(max($0.radius, 0)), Float(max($0.focusDistance, 0.01)), Float(max($0.blades, 0)),
                      Float(min(max($0.catsEye, 0), 1)))
            } ?? .zero,
            optics: {
                var o = cam.optics.map {
                    SIMD4(Float(min(max($0.distortion, -1), 1)), Float($0.tilt * .pi / 180),
                          Float($0.tiltDirection * .pi / 180), 0)
                } ?? .zero
                // w: every sample a pixel takes over all the passes, which
                // its places in the pixel are dealt out among (`placeInPixel`).
                o.w = Float(max(1, (quality.samples + max(quality.samplesPerPass, 1) - 1)
                                / max(quality.samplesPerPass, 1)) * max(quality.samplesPerPass, 1))
                return o
            }())
        if let photo = scene.photo {
            let gain = scene.photoWhite.map { Vec3(1 / $0.x, 1 / $0.y, 1 / $0.z) }
                ?? LitPhoto.balance(kelvin: photo.kelvin ?? 6500)
            uniforms.photo = Self.v4(gain, photo.look == .neutral ? 1 : 2)
        }
        if let drop = scene.backdrop, !carriedOn.isEmpty {
            let floored = carriedOn.count > 1
            uniforms.set0 = SIMD4(Float(drop.flat), Float(drop.bend), Float(drop.sweep), Float(drop.lip))
            uniforms.set1 = SIMD4(Float(drop.halfWidth), Float(drop.halfHeight),
                                  floored ? Float(drop.floorTop ?? -1e9) : -1e9,
                                  floored ? Float(drop.floorUnder ?? -1e9) : -1e9)
            uniforms.set2 = SIMD4(1, drop.isAllThatShows(to: cam, aspect: Double(W) / Double(H)) ? 0 : 1, 0, 0)
        }

        // Buffers (Metal will not bind an empty one).
        func buffer<T>(_ items: [T], minimumCount: Int = 1) -> MTLBuffer? {
            let stride = MemoryLayout<T>.stride
            let length = max(items.count, minimumCount) * stride
            if items.isEmpty { return device.makeBuffer(length: length, options: .storageModeShared) }
            return items.withUnsafeBytes { raw in
                raw.baseAddress.flatMap { device.makeBuffer(bytes: $0, length: length, options: .storageModeShared) }
            }
        }
        // Water rolls on with the scene's clock: each water entry carries the
        // frame's time, so a shadow ray (which has no clock of its own) works
        // its caustics at the same moment the eye sees the waves.
        Self.stampWater(&natures, seconds: scene.seconds)
        // The lamps on models that flare the lens, where it flares at all.
        let lamps = world != nil && lens.flare > 0 ? Self.lamps(meshSolids) : ([], [])
        var lampCount = UInt32(lamps.0.count)
        guard let sparkLightBuf = buffer(sparkLights, minimumCount: 2) else { return nil }
        guard let lampBuf = buffer(lamps.0), let lampPointBuf = buffer(lamps.1) else { return nil }
        guard let solidBuf = buffer(solids + carriedOn), let lightBuf = buffer(lights),
              let natureBuf = buffer(natures, minimumCount: Self.natureStride),
              let moteIn = buffer(motes.map { GPUMote(pos: Self.v4($0.position, $0.radius),
                                                       info: SIMD4(Float($0.sheen), 0, 0, 0)) }),
              let moteOut = device.makeBuffer(length: max(motes.count, 1) * MemoryLayout<GPUMoteOut>.stride,
                                              options: .storageModePrivate),
              let moteCount = device.makeBuffer(length: 4, options: .storageModeShared),
              let lensBuf = device.makeBuffer(length: max(lights.count + lamps.0.count, 1) * MemoryLayout<GPULensLight>.stride,
                                              options: .storageModePrivate)
        else { return nil }
        memset(moteCount.contents(), 0, 4)

        func texture(_ format: MTLPixelFormat, _ w: Int, _ h: Int, _ usage: MTLTextureUsage) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: false)
            d.usage = usage
            d.storageMode = .private
            return device.makeTexture(descriptor: d)
        }
        let bw = max(W / 4, 1), bh = max(H / 4, 1)
        guard let accum = texture(.rgba32Float, W, H, [.shaderRead, .shaderWrite]),
              let pass = texture(.rgba32Float, W, H, [.shaderRead, .shaderWrite]),
              // Averages over every pass are kept in full floats: a pass's
              // share of a half float one is smaller than its last place, was
              // rounded away, and left a plain wall mottled brown, pink and
              // green, more so the more samples it had (2026-12-21).
              let bounced = texture(.rgba32Float, W, H, [.shaderRead, .shaderWrite]),
              let bouncedPass = texture(.rgba16Float, W, H, [.shaderRead, .shaderWrite]),
              let albedo = texture(.rgba32Float, W, H, [.shaderRead, .shaderWrite]),
              let albedoPass = texture(.rgba16Float, W, H, [.shaderRead, .shaderWrite]),
              let normals = texture(.rgba16Float, W, H, [.shaderRead, .shaderWrite]),
              let normalsPass = texture(.rgba16Float, W, H, [.shaderRead, .shaderWrite]),
              let shone = texture(.rgba16Float, W, H, [.shaderRead, .shaderWrite]),
              let shonePass = texture(.rgba16Float, W, H, [.shaderRead, .shaderWrite]),
              let depth = texture(.r32Float, W, H, [.shaderRead, .shaderWrite]),
              let moments = texture(.rgba32Float, W, H, [.shaderRead, .shaderWrite]),
              let momentsPass = texture(.rgba32Float, W, H, [.shaderRead, .shaderWrite]),
              let sharpB = texture(.rgba32Float, W, H, [.shaderRead, .shaderWrite]),
              let guide = texture(.rgba16Float, W, H, [.shaderRead, .shaderWrite]),
              let guidePass = texture(.rgba16Float, W, H, [.shaderRead, .shaderWrite]),
              let frost = texture(.rgba32Float, W, H, [.shaderRead, .shaderWrite]),
              let frostPass = texture(.rgba32Float, W, H, [.shaderRead, .shaderWrite]),
              let frostOut = texture(.rgba32Float, W, H, [.shaderRead, .shaderWrite]),
              let frostIds = texture(.r32Float, W, H, [.shaderRead, .shaderWrite]),
              let brightTex = texture(.rgba16Float, bw, bh, [.shaderRead, .shaderWrite]),
              let bloomA = texture(.rgba16Float, bw, bh, [.shaderRead, .shaderWrite]),
              let bloomB = texture(.rgba16Float, bw, bh, [.shaderRead, .shaderWrite]),
              let outTex = { () -> MTLTexture? in
                  let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: W, height: H,
                                                                   mipmapped: false)
                  d.usage = [.shaderWrite, .shaderRead]
                  d.storageMode = .shared
                  return device.makeTexture(descriptor: d)
              }()
        else { return nil }

        let picArray = (0..<4).map { $0 < pics.count ? pics[$0] : blank }
        let fieldArray = (0..<4).map { $0 < fields.count ? fields[$0] : blank } + [atlas?.texture ?? blank]
        func groups(_ pipe: MTLComputePipelineState, _ w: Int, _ h: Int) -> (MTLSize, MTLSize) {
            let tw = pipe.threadExecutionWidth
            let th = max(pipe.maxTotalThreadsPerThreadgroup / tw, 1)
            let per = MTLSize(width: tw, height: min(th, 8), depth: 1)
            return (MTLSize(width: (w + per.width - 1) / per.width, height: (h + per.height - 1) / per.height, depth: 1), per)
        }

        // The sky's samples aimed at the parts of it that get in.
        var envTables = envMap?.chip.tables ?? natureBuf
        if quality.isPlace, aimsAtTheSkyThatShows, let envMap, !envMap.chip.probability.isEmpty {
            let count = EnvironmentMap.aimAcross * EnvironmentMap.aimAcross / 2
            let learn = world == nil ? learnPipe : (meshPipes?.learn ?? learnPipe)
            if let cells = device.makeBuffer(length: count * 4, options: .storageModeShared),
               let cb = queue.makeCommandBuffer(), let enc = cb.makeComputeCommandEncoder() {
                memset(cells.contents(), 0, count * 4)
                var across = UInt32(EnvironmentMap.aimAcross)
                enc.setComputePipelineState(learn)
                bindMeshes(enc)
                enc.setBuffer(cells, offset: 0, index: 0)
                enc.setBytes(&uniforms, length: MemoryLayout<GPUUniforms>.stride, index: 1)
                enc.setBuffer(solidBuf, offset: 0, index: 2)
                enc.setBuffer(natureBuf, offset: 0, index: 3)
                enc.setBytes(&across, length: 4, index: 4)
                enc.setTextures(fieldArray, range: 6..<11)
                enc.setTexture(envMap.chip.texture, index: 16)
                let wide = learn.threadExecutionWidth
                enc.dispatchThreadgroups(MTLSize(width: Self.skyPaths / wide, height: 1, depth: 1),
                                         threadsPerThreadgroup: MTLSize(width: wide, height: 1, depth: 1))
                enc.endEncoding()
                cb.commit()
                cb.waitUntilCompleted()
                if dropped(cb) { return nil }
                timed("learn", cb)
                let read = Array(UnsafeBufferPointer(start: cells.contents().bindMemory(to: UInt32.self, capacity: count), count: count))
                if let tables = EnvironmentMap.aimed(probability: envMap.chip.probability, width: Int(envMap.size.width),
                                                     height: Int(envMap.size.height), cells: read),
                   let made = buffer(tables) { envTables = made }
            }
        }
        // A place's glowing surfaces, aimed at like its lamps.
        let glowing = quality.isPlace && uniforms.env.z > 0 && world != nil && aimsAtGlows ? Self.glowTriangles(meshSolids) : (list: [], total: 0)
        guard let glowBuf = glowing.list.isEmpty ? natureBuf : buffer(glowing.list) else { return nil }
        var aim = SIMD4<UInt32>(0, UInt32(glowing.list.count / 4), glowing.total.bitPattern, 0)
        // Where each patch of the place gets its light from, so a bounce goes
        // looking there. Not for the camera's quick meter reading.
        var guideWays = natureBuf
        if quality.isPlace, aimsAtTheLight, meter == nil, uniforms.env.z > 0 {
            let learn = world == nil ? learnLightPipe : (meshPipes?.light ?? learnLightPipe)
            let bytes = Self.guideParts * 4, wide = learn.threadExecutionWidth
            let paths = min(max(W * H / Self.guideEvery * quality.samples, 65_536), Self.guidePathsMost)
            if let sums = device.makeBuffer(length: bytes, options: .storageModePrivate),
               let counts = device.makeBuffer(length: bytes, options: .storageModePrivate),
               let ways = device.makeBuffer(length: bytes, options: .storageModePrivate),
               let cb = queue.makeCommandBuffer(), let clear = cb.makeBlitCommandEncoder() {
                clear.fill(buffer: sums, range: 0..<bytes, value: 0)
                clear.fill(buffer: counts, range: 0..<bytes, value: 0)
                clear.endEncoding()
                if let enc = cb.makeComputeCommandEncoder() {
                    enc.setComputePipelineState(learn)
                    bindMeshes(enc)
                    enc.setBuffer(sums, offset: 0, index: 0)
                    enc.setBytes(&uniforms, length: MemoryLayout<GPUUniforms>.stride, index: 1)
                    enc.setBuffer(solidBuf, offset: 0, index: 2)
                    enc.setBuffer(natureBuf, offset: 0, index: 3)
                    enc.setBuffer(counts, offset: 0, index: 4)
                    enc.setBuffer(lightBuf, offset: 0, index: 5)
                    enc.setBytes(&aim, length: MemoryLayout<SIMD4<UInt32>>.stride, index: 6)
                    enc.setBuffer(glowBuf, offset: 0, index: 7)
                    enc.setTextures(fieldArray, range: 6..<11)
                    enc.setTexture(envMap?.chip.texture ?? blank, index: 16)
                    enc.dispatchThreadgroups(MTLSize(width: paths / wide, height: 1, depth: 1),
                                             threadsPerThreadgroup: MTLSize(width: wide, height: 1, depth: 1))
                    enc.setComputePipelineState(settleLightPipe)
                    enc.setBuffer(sums, offset: 0, index: 0)
                    enc.setBuffer(counts, offset: 0, index: 1)
                    enc.setBuffer(ways, offset: 0, index: 2)
                    let few = settleLightPipe.threadExecutionWidth
                    enc.dispatchThreadgroups(MTLSize(width: (Self.guideParts / 128 + few - 1) / few, height: 1, depth: 1),
                                             threadsPerThreadgroup: MTLSize(width: few, height: 1, depth: 1))
                    enc.endEncoding()
                }
                cb.commit()
                cb.waitUntilCompleted()
                if dropped(cb) { return nil }
                timed("learn", cb)
                guideWays = ways
                aim.x = 1
            }
        }
        let passes = max(1, (quality.samples + max(quality.samplesPerPass, 1) - 1) / max(quality.samplesPerPass, 1))
        // Each pass after the first traces into `pass` and is folded into
        // the running average in `accum`.
        // A pass is cut into strips of rows, a command buffer each, by how
        // long the rows before took; two are in flight at a time, so the chip
        // never waits and whatever else wants to draw gets in between.
        let (whole, per) = groups(trace, W, H)
        var msPerRow = Double(W * max(quality.samplesPerPass, 1)) / 4_000
        mostStrips = 0
        for p in 0..<passes {
            uniforms.extra.y = UInt32(p * max(quality.samplesPerPass, 1))
            var flying: [(MTLCommandBuffer, Int)] = [], from = 0, strips = 0
            func land(_ most: Int) -> Bool {
                while flying.count > most {
                    let (cb, rows) = flying.removeFirst()
                    cb.waitUntilCompleted()
                    if dropped(cb) { return false }
                    timed("trace", cb)
                    let took = max(cb.gpuEndTime - cb.gpuStartTime, 0) * 1000 / Double(max(rows, 1))
                    msPerRow = msPerRow * 0.5 + took * 0.5
                }
                return true
            }
            while from < H {
                // Nobody is waiting for it any more: the view moved on.
                if givesUp?() == true { _ = land(0); return nil }
                guard let cb = queue.makeCommandBuffer(), let enc = cb.makeComputeCommandEncoder() else { return nil }
                let rows = Self.stripRows(of: H - from, groupHeight: per.height, msPerRow: msPerRow, stripMS: stripMS)
                var first = UInt32(from)
                enc.setComputePipelineState(trace)
                enc.setTexture(p == 0 ? accum : pass, index: 0)
                enc.setTexture(world?.atlas ?? blank, index: 11)
                enc.setTexture(p == 0 ? bounced : bouncedPass, index: 12)
                enc.setTexture(p == 0 ? albedo : albedoPass, index: 13)
                enc.setTexture(p == 0 ? normals : normalsPass, index: 14)
                enc.setTexture(p == 0 ? shone : shonePass, index: 15)
                enc.setTexture(p == 0 ? frost : frostPass, index: 17)
                enc.setTexture(frostIds, index: 18)
                enc.setTexture(photoAtlas?.texture ?? blank, index: 19)
                enc.setTexture(p == 0 ? moments : momentsPass, index: 20)
                enc.setTexture(p == 0 ? guide : guidePass, index: 21)
                bindMeshes(enc)
                enc.setTexture(depth, index: 1)
                enc.setTextures(picArray, range: 2..<6)
                enc.setTextures(fieldArray, range: 6..<11)
                enc.setBytes(&uniforms, length: MemoryLayout<GPUUniforms>.stride, index: 0)
                enc.setBuffer(solidBuf, offset: 0, index: 1)
                enc.setBuffer(lightBuf, offset: 0, index: 2)
                enc.setBuffer(natureBuf, offset: 0, index: 3)
                enc.setTexture(envMap?.chip.texture ?? blank, index: 16)
                enc.setBuffer(envTables, offset: 0, index: 4)
                enc.setBuffer(sparkLightBuf, offset: 0, index: 5)
                enc.setBuffer(guideWays, offset: 0, index: 6)
                enc.setBytes(&aim, length: MemoryLayout<SIMD4<UInt32>>.stride, index: 7)
                enc.setBuffer(glowBuf, offset: 0, index: 8)
                enc.setBytes(&first, length: 4, index: 9)
                enc.dispatchThreadgroups(MTLSize(width: whole.width, height: (rows + per.height - 1) / per.height, depth: 1),
                                         threadsPerThreadgroup: per)
                enc.endEncoding()
                from += rows
                strips += 1
                if from >= H, p > 0 {
                    addInto(accum, from: pass, weight: 1.0 / Float(p + 1), cb: cb, width: W, height: H)
                    addInto(bounced, from: bouncedPass, weight: 1.0 / Float(p + 1), cb: cb, width: W, height: H)
                    addInto(albedo, from: albedoPass, weight: 1.0 / Float(p + 1), cb: cb, width: W, height: H)
                    addInto(shone, from: shonePass, weight: 1.0 / Float(p + 1), cb: cb, width: W, height: H)
                    addInto(normals, from: normalsPass, weight: 1.0 / Float(p + 1), cb: cb, width: W, height: H)
                    addInto(frost, from: frostPass, weight: 1.0 / Float(p + 1), cb: cb, width: W, height: H)
                    addInto(moments, from: momentsPass, weight: 1.0 / Float(p + 1), cb: cb, width: W, height: H)
                    addInto(guide, from: guidePass, weight: 1.0 / Float(p + 1), cb: cb, width: W, height: H)
                }
                beforeEachPass?()
                cb.commit()
                flying.append((cb, rows))
                if !land(1) { return nil }
            }
            if !land(0) { return nil }
            mostStrips = max(mostStrips, strips)
        }

        // What follows the trace goes in three command buffers, one a stage,
        // so each stage's time on the graphics chip can be read.
        var staged: [(String, MTLCommandBuffer)] = []
        guard var cb = queue.makeCommandBuffer() else { return nil }
        func nextStage(_ name: String) -> Bool {
            cb.commit()
            staged.append((name, cb))
            guard let next = queue.makeCommandBuffer() else { return false }
            cb = next
            return true
        }
        // The sparks drawn, each against how far its pixel's surface stands;
        // what is seen of them through frosted glass goes with the rest of
        // that view, and the rest waits for the smoothing to be done.
        var sparkLayers: (straight: MTLTexture, frosted: MTLTexture)?
        if !sparks.isEmpty {
            func layer() -> MTLTexture? { texture(.rgba16Float, W, H, [.shaderRead, .renderTarget]) }
            let floor = Self.sparkFloor(of: scene)
            var how = GPUSparkHow(count: SIMD4(UInt32(sparks.count), floor == nil ? 0 : 1, 0, 0),
                                  floor: floor?.floor ?? .zero, metal: floor?.metal ?? .zero)
            let count = sparks.count * (floor == nil ? 1 : 2)
            guard let straight = layer(), let frosted = layer(), let sparkBuf = buffer(sparks),
                  let placed = device.makeBuffer(length: count * Self.sparkOutStride, options: .storageModePrivate),
                  let place = cb.makeComputeCommandEncoder() else { return nil }
            let placeP = world == nil ? placeSparksPipe : (meshPipes?.sparks ?? placeSparksPipe)
            place.setComputePipelineState(placeP)
            bindMeshes(place)
            place.setBuffer(sparkBuf, offset: 0, index: 0)
            place.setBuffer(placed, offset: 0, index: 1)
            place.setBytes(&how, length: MemoryLayout<GPUSparkHow>.stride, index: 2)
            place.setBytes(&uniforms, length: MemoryLayout<GPUUniforms>.stride, index: 3)
            place.setBuffer(solidBuf, offset: 0, index: 4)
            place.setBuffer(natureBuf, offset: 0, index: 5)
            place.setTextures(fieldArray, range: 6..<11)
            let wide = placeP.threadExecutionWidth
            place.dispatchThreadgroups(MTLSize(width: (count + wide - 1) / wide, height: 1, depth: 1),
                                       threadsPerThreadgroup: MTLSize(width: wide, height: 1, depth: 1))
            place.endEncoding()
            let onto = MTLRenderPassDescriptor()
            for (i, target) in [straight, frosted].enumerated() {
                onto.colorAttachments[i].texture = target
                onto.colorAttachments[i].loadAction = .clear
                onto.colorAttachments[i].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
                onto.colorAttachments[i].storeAction = .store
            }
            guard let draw = cb.makeRenderCommandEncoder(descriptor: onto) else { return nil }
            draw.setRenderPipelineState(sparkPipes.draw)
            draw.setVertexBuffer(placed, offset: 0, index: 0)
            draw.setVertexBytes(&uniforms, length: MemoryLayout<GPUUniforms>.stride, index: 1)
            draw.setFragmentBuffer(placed, offset: 0, index: 0)
            draw.setFragmentBytes(&uniforms, length: MemoryLayout<GPUUniforms>.stride, index: 1)
            draw.setFragmentBytes(&how, length: MemoryLayout<GPUSparkHow>.stride, index: 2)
            for (i, texture) in [depth, guide, frost, normals].enumerated() { draw.setFragmentTexture(texture, index: i) }
            draw.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count)
            draw.endEncoding()
            if let mix = cb.makeComputeCommandEncoder() {
                mix.setComputePipelineState(sparkPipes.frost)
                mix.setTexture(frost, index: 0)
                mix.setTexture(frosted, index: 1)
                let (g, per) = groups(sparkPipes.frost, W, H)
                mix.dispatchThreadgroups(g, threadsPerThreadgroup: per)
                mix.endEncoding()
            }
            sparkLayers = (straight, frosted)
        }
        // The bounced light smoothed along surfaces (ping-ponging between
        // `bounced` and `bouncedPass`), then added back over its colours.
        let samples = Float(passes * max(quality.samplesPerPass, 1))
        if let smooth = cb.makeComputeCommandEncoder() {
            // First the light kept sharp, where its samples disagree: specks
            // brought down, then smoothed along surfaces (`sharpPrep`,
            // `sharpAtrous`), ping-ponging between `pass` and `sharpB`.
            if smoothsSharpLight {
                var how = SIMD2<Float>(samples, 0)
                smooth.setComputePipelineState(sharpPrepPipe)
                smooth.setTexture(accum, index: 0)
                smooth.setTexture(pass, index: 1)
                smooth.setTexture(moments, index: 2)
                smooth.setBytes(&how, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
                let (pg, pper) = groups(sharpPrepPipe, W, H)
                smooth.dispatchThreadgroups(pg, threadsPerThreadgroup: pper)
                var src = pass, dst = sharpB
                var apart = SIMD2<Float>(4, quality.isPlace && smoothsByWhatIsRound ? 1 : 0)
                for i in 0..<Self.sharpPasses(quality) {
                    var step = Int32(1 << i)
                    smooth.setComputePipelineState(sharpAtrousPipe)
                    smooth.setTexture(src, index: 0)
                    smooth.setTexture(dst, index: 1)
                    smooth.setTexture(normals, index: 2)
                    smooth.setTexture(albedo, index: 3)
                    smooth.setTexture(guide, index: 4)
                    smooth.setBytes(&step, length: 4, index: 0)
                    smooth.setBytes(&apart, length: MemoryLayout<SIMD2<Float>>.stride, index: 1)
                    let (ag, aper) = groups(sharpAtrousPipe, W, H)
                    smooth.dispatchThreadgroups(ag, threadsPerThreadgroup: aper)
                    swap(&src, &dst)
                }
                smooth.setComputePipelineState(sharpMergePipe)
                smooth.setTexture(accum, index: 0)
                smooth.setTexture(src, index: 1)
                let (sg, sper) = groups(sharpMergePipe, W, H)
                smooth.dispatchThreadgroups(sg, threadsPerThreadgroup: sper)
            }
            smooth.setComputePipelineState(demodulatePipe)
            smooth.setTexture(bounced, index: 0)
            smooth.setTexture(albedo, index: 1)
            let (dg, dper) = groups(demodulatePipe, W, H)
            smooth.dispatchThreadgroups(dg, threadsPerThreadgroup: dper)
            // Averages kept in full floats hold a place's bounced light.
            var src = bounced, dst = quality.isPlace ? sharpB : bouncedPass
            if quality.isPlace, smoothsBouncedLight {
                var count = samples
                smooth.setComputePipelineState(bouncePrepPipe)
                smooth.setTexture(bounced, index: 0)
                smooth.setTexture(albedo, index: 1)
                smooth.setTexture(moments, index: 2)
                smooth.setBytes(&count, length: 4, index: 0)
                smooth.dispatchThreadgroups(dg, threadsPerThreadgroup: dper)
                // Light that has bounced has few hard edges of its own, so it is
                // let mix further than what is kept sharp: a plain wall's
                // cloudiness against a long render's fell by a third to a half
                // (measured 2026-12-24). At 8 a dark wall at full size was still
                // faintly mottled, at 16 it is even.
                var apart = SIMD2<Float>(16, smoothsByWhatIsRound ? 1 : 0)
                for i in 0..<Self.sharpPasses(quality) {
                    var step = Int32(1 << i)
                    smooth.setComputePipelineState(sharpAtrousPipe)
                    smooth.setTexture(src, index: 0)
                    smooth.setTexture(dst, index: 1)
                    smooth.setTexture(normals, index: 2)
                    smooth.setTexture(albedo, index: 3)
                    smooth.setTexture(guide, index: 4)
                    smooth.setBytes(&step, length: 4, index: 0)
                    smooth.setBytes(&apart, length: MemoryLayout<SIMD2<Float>>.stride, index: 1)
                    let (ag, aper) = groups(sharpAtrousPipe, W, H)
                    smooth.dispatchThreadgroups(ag, threadsPerThreadgroup: aper)
                    swap(&src, &dst)
                }
            }
            for i in 0..<(smoothsBouncedLight && !quality.isPlace ? Self.smoothingPasses : 0) {
                var step = Int32(1 << i)
                smooth.setComputePipelineState(atrousPipe)
                smooth.setTexture(src, index: 0)
                smooth.setTexture(dst, index: 1)
                smooth.setTexture(normals, index: 2)
                smooth.setTexture(depth, index: 3)
                smooth.setBytes(&step, length: 4, index: 0)
                let (ag, aper) = groups(atrousPipe, W, H)
                smooth.dispatchThreadgroups(ag, threadsPerThreadgroup: aper)
                swap(&src, &dst)
            }
            smooth.setComputePipelineState(mergePipe)
            smooth.setTexture(accum, index: 0)
            smooth.setTexture(src, index: 1)
            smooth.setTexture(albedo, index: 2)
            let (mg, mper) = groups(mergePipe, W, H)
            smooth.dispatchThreadgroups(mg, threadsPerThreadgroup: mper)
            // What the eye saw through frosted glass, blurred across each
            // pane one way and then the other, and added.
            let sigma = Self.frostSigma720 * Float(H) / 720
            for (src, dst, dir) in [(frost, frostPass, SIMD2<Float>(1, 0)), (frostPass, frostOut, SIMD2<Float>(0, 1))] {
                var blur = SIMD4<Float>(dir.x, dir.y, sigma, 0)
                smooth.setComputePipelineState(frostBlurPipe)
                smooth.setTexture(src, index: 0)
                smooth.setTexture(dst, index: 1)
                smooth.setTexture(frostIds, index: 2)
                smooth.setBytes(&blur, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
                let (fg, fper) = groups(frostBlurPipe, W, H)
                smooth.dispatchThreadgroups(fg, threadsPerThreadgroup: fper)
            }
            smooth.setComputePipelineState(mergeFrostPipe)
            smooth.setTexture(accum, index: 0)
            smooth.setTexture(frostOut, index: 1)
            smooth.setTexture(frost, index: 2)
            let (fm, fmper) = groups(mergeFrostPipe, W, H)
            smooth.dispatchThreadgroups(fm, threadsPerThreadgroup: fmper)
            if quality.isPlace, smoothsBouncedLight {
                var count = samples
                smooth.setComputePipelineState(mendPipe)
                for (i, texture) in [accum, pass, normals, albedo, moments].enumerated() { smooth.setTexture(texture, index: i) }
                smooth.setBytes(&count, length: 4, index: 0)
                let (eg, eper) = groups(mendPipe, W, H)
                smooth.dispatchThreadgroups(eg, threadsPerThreadgroup: eper)
                smooth.setComputePipelineState(sharpMergePipe)
                smooth.setTexture(accum, index: 0)
                smooth.setTexture(pass, index: 1)
                let (sg, sper) = groups(sharpMergePipe, W, H)
                smooth.dispatchThreadgroups(sg, threadsPerThreadgroup: sper)
            }
            // The last look for specks, over all the light: where a surface
            // is too thin to smooth along (a chrome spoke mirroring the
            // studio), the smoothed light keeps the specks its few samples
            // made, and they are brought down to their neighbours here.
            if smoothsSharpLight {
                var how = SIMD2<Float>(samples, 1)
                smooth.setComputePipelineState(sharpPrepPipe)
                smooth.setTexture(accum, index: 0)
                smooth.setTexture(pass, index: 1)
                smooth.setTexture(moments, index: 2)
                smooth.setBytes(&how, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
                let (pg, pper) = groups(sharpPrepPipe, W, H)
                smooth.dispatchThreadgroups(pg, threadsPerThreadgroup: pper)
                smooth.setComputePipelineState(sharpMergePipe)
                smooth.setTexture(accum, index: 0)
                smooth.setTexture(pass, index: 1)
                let (sg, sper) = groups(sharpMergePipe, W, H)
                smooth.dispatchThreadgroups(sg, threadsPerThreadgroup: sper)
            }
            smooth.endEncoding()
        }
        if let meter {
            var read: [MTLBuffer] = []
            if let blit = cb.makeBlitCommandEncoder() {
                for texture in [accum, albedo] {
                    guard let into = device.makeBuffer(length: W * H * 16, options: .storageModeShared) else { continue }
                    blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                              sourceSize: MTLSize(width: W, height: H, depth: 1), to: into, destinationOffset: 0,
                              destinationBytesPerRow: W * 16, destinationBytesPerImage: W * H * 16)
                    read.append(into)
                }
                blit.endEncoding()
            }
            cb.commit()
            cb.waitUntilCompleted()
            guard !dropped(cb), read.count == 2, let image = Self.image(from: outTex, width: W, height: H) else { return nil }
            let floats = read.map { Array(UnsafeBufferPointer(start: $0.contents().bindMemory(to: SIMD4<Float>.self, capacity: W * H), count: W * H)) }
            (meter.light, meter.surface) = (floats[0], floats[1])
            return Frame(image: image, gpuMS: 0, wallMS: 0)
        }
        guard nextStage("smooth") else { return nil }
        // Light gathered by glass: photons thrown at each glass solid from
        // each light, summed where they land, smoothed along the surfaces
        // like the bounced light (reusing its textures), and added.
        var jobs: [GPUCausticJob] = []
        var photonTotal = 0
        let perJob = min(max(quality.samples, 1) * Self.photonsPerSample, Self.mostPhotonsPerJob)
        // A glowing pane's light throws no photons through glass: its glow
        // is soft, and it would mostly throw them through its own pane.
        for (li, light) in lights.enumerated() where light.extra.z == 0 {
            for sphere in glassSpheres {
                jobs.append(GPUCausticJob(sphere: sphere,
                                          info: SIMD4(UInt32(li), UInt32(perJob), UInt32(photonTotal), 0)))
                photonTotal += perJob
            }
        }
        if !jobs.isEmpty, let jobBuf = buffer(jobs),
           let gathered = device.makeBuffer(length: W * H * 3 * 4, options: .storageModePrivate),
           let blit = cb.makeBlitCommandEncoder() {
            blit.fill(buffer: gathered, range: 0..<gathered.length, value: 0)
            blit.endEncoding()
            if let shoot = cb.makeComputeCommandEncoder() {
                var jobCount = UInt32(jobs.count)
                shoot.setComputePipelineState(causticsP)
                bindMeshes(shoot)
                shoot.setBuffer(gathered, offset: 0, index: 0)
                shoot.setBytes(&uniforms, length: MemoryLayout<GPUUniforms>.stride, index: 1)
                shoot.setBuffer(solidBuf, offset: 0, index: 2)
                shoot.setBuffer(lightBuf, offset: 0, index: 3)
                shoot.setBuffer(jobBuf, offset: 0, index: 4)
                shoot.setBytes(&jobCount, length: 4, index: 5)
                shoot.setBuffer(natureBuf, offset: 0, index: 6)
                shoot.setTexture(depth, index: 1)
                shoot.setTexture(normals, index: 2)
                shoot.setTextures(fieldArray, range: 6..<11)
                let per = MTLSize(width: causticsP.threadExecutionWidth, height: 1, depth: 1)
                shoot.dispatchThreadgroups(MTLSize(width: (photonTotal + per.width - 1) / per.width, height: 1,
                                                   depth: 1), threadsPerThreadgroup: per)
                shoot.setComputePipelineState(resolvePipe)
                shoot.setBuffer(gathered, offset: 0, index: 0)
                shoot.setTexture(bounced, index: 0)
                let (rg, rper) = groups(resolvePipe, W, H)
                shoot.dispatchThreadgroups(rg, threadsPerThreadgroup: rper)
                var src = bounced, dst = bouncedPass
                for i in 0..<Self.causticSmoothingPasses {
                    var step = Int32(1 << i)
                    shoot.setComputePipelineState(atrousPipe)
                    shoot.setTexture(src, index: 0)
                    shoot.setTexture(dst, index: 1)
                    shoot.setTexture(normals, index: 2)
                    shoot.setTexture(depth, index: 3)
                    shoot.setBytes(&step, length: 4, index: 0)
                    let (ag, aper) = groups(atrousPipe, W, H)
                    shoot.dispatchThreadgroups(ag, threadsPerThreadgroup: aper)
                    swap(&src, &dst)
                }
                shoot.setComputePipelineState(mergePipe)
                shoot.setTexture(accum, index: 0)
                shoot.setTexture(src, index: 1)
                shoot.setTexture(albedo, index: 2)
                let (mg, mper) = groups(mergePipe, W, H)
                shoot.dispatchThreadgroups(mg, threadsPerThreadgroup: mper)
                shoot.endEncoding()
            }
        }
        guard nextStage("caustics") else { return nil }
        guard let enc = cb.makeComputeCommandEncoder() else { return nil }
        if !motes.isEmpty {
            enc.setComputePipelineState(motesP)
            bindMeshes(enc)
            enc.setBuffer(moteIn, offset: 0, index: 0)
            enc.setBuffer(moteOut, offset: 0, index: 1)
            enc.setBuffer(moteCount, offset: 0, index: 2)
            enc.setBytes(&uniforms, length: MemoryLayout<GPUUniforms>.stride, index: 3)
            enc.setBuffer(solidBuf, offset: 0, index: 4)
            enc.setBuffer(lightBuf, offset: 0, index: 5)
            enc.setTextures(fieldArray, range: 6..<11)
            let per = MTLSize(width: motesP.threadExecutionWidth, height: 1, depth: 1)
            enc.dispatchThreadgroups(MTLSize(width: (motes.count + per.width - 1) / per.width, height: 1, depth: 1),
                                     threadsPerThreadgroup: per)
        }
        if !lights.isEmpty || lampCount > 0 {
            enc.setComputePipelineState(lensP)
            bindMeshes(enc)
            enc.setBuffer(lensBuf, offset: 0, index: 0)
            enc.setBytes(&uniforms, length: MemoryLayout<GPUUniforms>.stride, index: 1)
            enc.setBuffer(solidBuf, offset: 0, index: 2)
            enc.setBuffer(lightBuf, offset: 0, index: 3)
            enc.setBuffer(lampBuf, offset: 0, index: 4)
            enc.setBuffer(lampPointBuf, offset: 0, index: 5)
            enc.setBytes(&lampCount, length: MemoryLayout<UInt32>.stride, index: 6)
            enc.setBuffer(natureBuf, offset: 0, index: 7)
            enc.setTextures(fieldArray, range: 6..<11)
            enc.dispatchThreadgroups(MTLSize(width: 1, height: 1, depth: 1),
                                     threadsPerThreadgroup: MTLSize(width: lights.count + Int(lampCount), height: 1, depth: 1))
        }
        if let sparkLayers {
            enc.setComputePipelineState(sparkPipes.add)
            for (i, texture) in [accum, depth, sparkLayers.straight, sparkLayers.frosted].enumerated() { enc.setTexture(texture, index: i) }
            let (g, per) = groups(sparkPipes.add, W, H)
            enc.dispatchThreadgroups(g, threadsPerThreadgroup: per)
        }
        enc.setComputePipelineState(brightPipe)
        enc.setTexture(accum, index: 0)
        enc.setTexture(brightTex, index: 1)
        enc.setBytes(&uniforms, length: MemoryLayout<GPUUniforms>.stride, index: 0)
        let (bg2, bper) = groups(brightPipe, bw, bh)
        enc.dispatchThreadgroups(bg2, threadsPerThreadgroup: bper)
        enc.endEncoding()
        let small = MPSImageGaussianBlur(device: device, sigma: Float(Double(bh) * 0.012 + 0.8))
        small.edgeMode = .clamp
        small.encode(commandBuffer: cb, sourceTexture: brightTex, destinationTexture: bloomA)
        let wide = MPSImageGaussianBlur(device: device, sigma: Float(Double(bh) * 0.06 + 2))
        wide.edgeMode = .clamp
        wide.encode(commandBuffer: cb, sourceTexture: brightTex, destinationTexture: bloomB)
        guard let enc2 = cb.makeComputeCommandEncoder() else { return nil }
        enc2.setComputePipelineState(composePipe)
        enc2.setTexture(accum, index: 0)
        enc2.setTexture(depth, index: 1)
        enc2.setTexture(bloomA, index: 2)
        enc2.setTexture(bloomB, index: 3)
        enc2.setTexture(outTex, index: 4)
        enc2.setTexture(shone, index: 5)
        enc2.setBytes(&uniforms, length: MemoryLayout<GPUUniforms>.stride, index: 0)
        enc2.setBuffer(moteOut, offset: 0, index: 1)
        enc2.setBuffer(moteCount, offset: 0, index: 2)
        enc2.setBuffer(lensBuf, offset: 0, index: 3)
        enc2.setBytes(&lampCount, length: MemoryLayout<UInt32>.stride, index: 4)
        let (cg, cper) = groups(composePipe, W, H)
        enc2.dispatchThreadgroups(cg, threadsPerThreadgroup: cper)
        var shown = outTex, shownW = W, shownH = H
        if quality.isDoubled {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: W / 2, height: H / 2,
                                                             mipmapped: false)
            d.usage = [.shaderWrite, .shaderRead]
            d.storageMode = .shared
            guard let half = device.makeTexture(descriptor: d) else { enc2.endEncoding(); return nil }
            (shown, shownW, shownH) = (half, W / 2, H / 2)
            enc2.setComputePipelineState(halvePipe)
            enc2.setTexture(outTex, index: 0)
            enc2.setTexture(half, index: 1)
            let (hg, hper) = groups(halvePipe, shownW, shownH)
            enc2.dispatchThreadgroups(hg, threadsPerThreadgroup: hper)
        }
        enc2.endEncoding()
        // The first hit's depth, read back only where somebody asked.
        var depthOut: MTLBuffer?
        if depths, let readBack = device.makeBuffer(length: W * H * 4, options: .storageModeShared),
           let blit = cb.makeBlitCommandEncoder() {
            blit.copy(from: depth, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                      sourceSize: MTLSize(width: W, height: H, depth: 1), to: readBack, destinationOffset: 0,
                      destinationBytesPerRow: W * 4, destinationBytesPerImage: W * H * 4)
            blit.endEncoding()
            depthOut = readBack
        }
        cb.commit()
        staged.append(("finish", cb))
        for (stage, buffer) in staged {
            buffer.waitUntilCompleted()
            if dropped(buffer) { return nil }
            timed(stage, buffer)
        }
        let gpuMS = stages.values.reduce(0, +)

        guard let image = Self.image(from: shown, width: shownW, height: shownH) else { return nil }
        let depthRead = depthOut.map { buffer in
            Array(UnsafeBufferPointer(start: buffer.contents().bindMemory(to: Float.self, capacity: W * H),
                                      count: W * H))
        }
        return Frame(image: image, gpuMS: gpuMS, wallMS: (CFAbsoluteTimeGetCurrent() - started) * 1000,
                     depth: depthRead, stagesMS: stages)
    }

    // MARK: The cutouts' atlas

    /// The pictures of every cutout card packed into one texture,
    /// premultiplied sRGB, and where each landed in it (x, y, width,
    /// height as shares of the atlas). The last one made is kept while the
    /// same pictures are asked for again.
    struct Atlas {
        let texture: MTLTexture
        let rects: [String: SIMD4<Float>]
        let key: [String: ObjectIdentifier]
        /// The pictures it was made from, held so none of their identities
        /// is handed to a new picture while the atlas is kept.
        let held: [CGImage]
    }
    private var lastAtlas: Atlas?
    /// The photos laid on materials (`PhotoMaterialLibrary`), packed.
    private var lastPhotoAtlas: Atlas?
    /// The widest an atlas is made.
    static let largestAtlas = 8192
    /// The same for photos laid as materials, whose sheets are read pixel by
    /// pixel (`PhotoQuilt`) and so are never shrunk to fit: the widest texture
    /// a Mac takes, room for seventy of them.
    static let largestPhotoAtlas = 16384

    private func atlas(for names: [String], from pictures: [String: CGImage], cache: inout Atlas?,
                       largest: Int = LightTransport.largestAtlas) -> Atlas? {
        var images: [(String, CGImage)] = []
        var seen = Set<String>()
        for name in names where !seen.contains(name) {
            seen.insert(name)
            if let image = pictures[name], image.width > 0, image.height > 0 { images.append((name, image)) }
        }
        guard !images.isEmpty else { return nil }
        let key = Dictionary(uniqueKeysWithValues: images.map { ($0.0, ObjectIdentifier($0.1)) })
        if let last = cache, last.key == key { return last }

        // Shelves, tallest first, in a square about the size of all of them;
        // shrunk until they fit the largest atlas.
        let area = images.reduce(0.0) { $0 + Double($1.1.width * $1.1.height) }
        let widest = Double(images.map(\.1.width).max() ?? 1)
        var side = min(Double(largest), max(widest, (area * 1.3).squareRoot()).rounded(.up))
        var scale = min(1, side / widest)
        let order = images.sorted { $0.1.height > $1.1.height }
        var placed: [String: CGRect] = [:]
        for _ in 0..<24 {
            placed = [:]
            var x = 0.0, y = 0.0, shelf = 0.0
            var fits = true
            for (name, image) in order {
                let w = max((Double(image.width) * scale).rounded(.up), 1)
                let h = max((Double(image.height) * scale).rounded(.up), 1)
                if x + w > side { x = 0; y += shelf + 2; shelf = 0 }
                if y + h > side { fits = false; break }
                placed[name] = CGRect(x: x, y: y, width: w, height: h)
                x += w + 2
                shelf = max(shelf, h)
            }
            if fits { break }
            if side < Double(largest) { side = min(Double(largest), side * 1.25) } else { scale *= 0.85 }
        }
        let width = Int(side), height = Int((placed.values.map(\.maxY).max() ?? 1).rounded(.up))
        guard width > 0, height > 0, placed.count == order.count,
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn: Bool = bytes.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .high
            for (name, image) in order {
                guard let r = placed[name] else { continue }
                // CG's origin is the bottom left; rows are written top first.
                ctx.draw(image, in: CGRect(x: r.minX, y: Double(height) - r.maxY, width: r.width, height: r.height))
            }
            return true
        }
        guard drawn else { return nil }
        // Kept as drawn, premultiplied sRGB: the shader takes the alpha out
        // and then the sRGB curve, so a half-covered edge keeps its colour.
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width,
                                                            height: height, mipmapped: false)
        desc.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: desc) else { return nil }
        bytes.withUnsafeBytes {
            if let base = $0.baseAddress {
                texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: base,
                                bytesPerRow: width * 4)
            }
        }
        var rects: [String: SIMD4<Float>] = [:]
        for (name, r) in placed {
            rects[name] = SIMD4(Float(r.minX / Double(width)), Float(r.minY / Double(height)),
                                Float(r.width / Double(width)), Float(r.height / Double(height)))
        }
        let made = Atlas(texture: texture, rects: rects, key: key, held: images.map(\.1))
        cache = made
        return made
    }

    // MARK: Averaging passes

    private lazy var averagePipe: MTLComputePipelineState? = {
        let src = """
        #include <metal_stdlib>
        using namespace metal;
        kernel void average(texture2d<float, access::read_write> acc [[texture(0)]],
                            texture2d<float, access::read> add [[texture(1)]],
                            constant float &w [[buffer(0)]], uint2 gid [[thread_position_in_grid]]) {
            if (gid.x >= acc.get_width() || gid.y >= acc.get_height()) return;
            acc.write(mix(acc.read(gid), add.read(gid), w), gid);
        }
        """
        guard let lib = try? device.makeLibrary(source: src, options: nil), let fn = lib.makeFunction(name: "average")
        else { return nil }
        return try? device.makeComputePipelineState(function: fn)
    }()

    private func addInto(_ acc: MTLTexture, from add: MTLTexture, weight: Float, cb: MTLCommandBuffer,
                         width: Int, height: Int) {
        guard let pipe = averagePipe, let enc = cb.makeComputeCommandEncoder() else { return }
        var w = weight
        enc.setComputePipelineState(pipe)
        enc.setTexture(acc, index: 0)
        enc.setTexture(add, index: 1)
        enc.setBytes(&w, length: 4, index: 0)
        let per = MTLSize(width: 16, height: 16, depth: 1)
        enc.dispatchThreadgroups(MTLSize(width: (width + 15) / 16, height: (height + 15) / 16, depth: 1),
                                 threadsPerThreadgroup: per)
        enc.endEncoding()
    }

    static func image(from tex: MTLTexture, width: Int, height: Int) -> CGImage? {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes {
            if let base = $0.baseAddress {
                tex.getBytes(base, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            }
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
