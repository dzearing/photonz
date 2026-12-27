import CoreGraphics
import CoreImage
import CoreVideo
import CoreImage.CIFilterBuiltins
import Foundation
import IOSurface
import Metal
import PhotonzCore
import VideoToolbox

/// Composites a PhotonzDocument into a CGImage using Core Image
/// (GPU-accelerated via Metal where available).
///
/// Coordinate convention: the document model is top-left origin (UI-style);
/// Core Image is bottom-left. This renderer flips layer frames accordingly.
public final class DocumentRenderer: @unchecked Sendable {
    /// Where this renderer's context comes from: a space it was built for, a
    /// setting it follows frame by frame, or a context of its own.
    private enum Source {
        case pinned(CompositingSpace)
        case following(CompositingSetting)
        case own(CIContext, CompositingSpace)
    }
    private let source: Source

    /// Whether a photo shrunk where it plays is averaged onto the frame's
    /// pixels (`areaShrunk`). Off, it is softened and shrunk the old way, as on
    /// a device that cannot run the average: for the reel that shows the
    /// difference and the test that keeps that way gliding. Set it before the
    /// renderer is used.
    var shrinksByAveraging = true

    /// Whether this renderer draws finished still pictures (an export, a
    /// copy, the picture an agent looks at) rather than the live canvas
    /// (`stillWebContext`).
    public let forStills: Bool

    /// Whether a scene a real light is traced through (`SceneLight.real`)
    /// is drawn at its finished quality, every sample, rather than the
    /// canvas's quick look. On for still pictures; a video export turns it
    /// on too.
    public lazy var finishesRealLight: Bool = forStills
    /// A still only looked at on the way (an agent checking its work): a
    /// place is traced with enough samples to judge it by, in a few seconds.
    public var looksInPassing = false
    /// The clay sculpts are drawn in instead of what they wear: an agent
    /// looking at the form it is working on. Never set for a picture anybody
    /// keeps.
    public var clay: SculptClay.Look?

    /// Whether an opaque picture's shadow is cast from a stand-in for it
    /// (`opaqueCastStandIn`). Off only for a test that draws the same
    /// picture both ways.
    var castsOpaqueShadowsFromAStandIn = true

    /// Whether a big raster is kept on a GPU surface (`FrameOnASurface.keep`).
    /// Off only for a test that draws the same document both ways.
    var keepsBigRastersOnASurface = true

    /// Whether a video's whole picture is drawn onto a GPU surface and shown
    /// from there (`renderInteractiveFrame`). Off only for a test that draws
    /// the same document both ways.
    var drawsMovingPicturesOnASurface = true

    /// Where this renderer mixes see-through paint right now.
    public var compositing: CompositingSpace {
        switch source {
        case .pinned(let space): return space
        case .following(let setting): return setting.space
        case .own(_, let space): return space
        }
    }

    var context: CIContext {
        switch source {
        case .own(let context, _): return context
        default: return Self.context(for: compositing, forStills: forStills)
        }
    }

    /// Per-layer content rendered once and reused across composites: CPU
    /// rasterizations (text, annotations) keyed by content value + raster
    /// size, and CIImage wraps of stored bitmaps keyed by bitmap identity
    /// (so re-registering pixels under the same ref invalidates naturally).
    /// Bounded LRU; protected by `cacheLock` because renders come from the
    /// scheduler while sprites/thumbnails render elsewhere.
    private struct RasterKey: Hashable {
        let content: LayerContent
        let pixelWidth: Int
        let pixelHeight: Int
        /// Distinguishes rasterizations of the same content+size that differ by
        /// style not carried in `content` (e.g. a text glyph outline from the
        /// layer's border). Empty for content whose pixels depend only on itself.
        let variant: String
    }
    /// A frame's surface gradient, drawn once and reused. Keyed by the paint
    /// and the size it was drawn at, neither of which changes while a screen
    /// is merely being worked in, so re-rendering a screen with a gradient
    /// behind it costs what re-rendering a flat one costs.
    private struct SurfaceKey: Hashable {
        let paint: Paint
        let pixelWidth: Int
        let pixelHeight: Int
    }
    private var surfaceCache: [SurfaceKey: CIImage] = [:]
    private var surfaceOrder: [SurfaceKey] = []
    /// An oval ring's mask, drawn once and reused. White ink, so the colour is
    /// laid in afterwards and one bitmap serves every colour that ring is ever
    /// painted (`ellipseRingMask`).
    private struct RingKey: Hashable {
        let pixelWidth: Int
        let pixelHeight: Int
        let width: CGFloat
    }

    /// One drawn rounded-rectangle silhouette: its size in whole pixels, where
    /// inside those pixels its edges actually fall, and its corners.
    private struct MaskKey: Hashable {
        let pixelWidth: Int
        let pixelHeight: Int
        let originX: CGFloat
        let originY: CGFloat
        let radii: CornerRadii
        /// The outline a silhouette follows when it is a ring round a PATH,
        /// and how far out of it (negative for in). Nil on the rounded
        /// rectangle every other layer's ring hugs, so the two kinds share one
        /// cache and one budget without being able to collide.
        var outline: PathContent?
        var reach: CGFloat
        var scale: CGFloat

        init(pixelWidth: Int, pixelHeight: Int, originX: CGFloat, originY: CGFloat,
             radii: CornerRadii, outline: PathContent? = nil, reach: CGFloat = 0,
             scale: CGFloat = 1) {
            self.pixelWidth = pixelWidth
            self.pixelHeight = pixelHeight
            self.originX = originX
            self.originY = originY
            self.radii = radii
            self.outline = outline
            self.reach = reach
            self.scale = scale
        }
    }
    private var ringCache: [RingKey: CIImage] = [:]
    private var ringOrder: [RingKey] = []
    private var maskCache: [MaskKey: CIImage] = [:]
    private var maskOrder: [MaskKey] = []
    /// The outline a Border that follows the shape goes round, per drawing
    /// (`Layer.followedOutline`). Merging a group's parts into one outline is
    /// Core Graphics area arithmetic, which is too dear to redo on every frame
    /// of a Width drag and never changes during one, since the border's own
    /// numbers are not part of what is drawn underneath it.
    private struct FollowKey: Hashable {
        let content: LayerContent
        let size: CGSize
        let scale: CGFloat
    }
    private var followCache: [FollowKey: PathContent?] = [:]
    /// How many outlines have been merged rather than read back: what a test
    /// watches to know a Width drag is not redoing the arithmetic each frame.
    private(set) var followedOutlinesMerged = 0
    private var maskPixels = 0
    /// How big a ring is still worth keeping. Past this it is cheaper to draw
    /// again than to hold 32 of them: a ring is mostly empty pixels, and one
    /// oval the size of a screen is not the thing anybody drags about.
    private static let ringCacheCap = 2_000_000
    /// The most a ring's silhouette is worth DRAWING rather than generating,
    /// and how many pixels of them are worth keeping. Past the first, a
    /// corner is a rounding error's worth of a very large picture and the
    /// generator's own curve is close enough; past the second, the oldest
    /// silhouettes go. Eight megapixels is 32MB of masks.
    private static let maskBakeCap = 2_000_000
    private static let maskCachePixelCap = 8_000_000
    /// How big a surface gradient is ever drawn, on its longer side. A
    /// gradient is smooth, so drawing it small and stretching it is the same
    /// picture; drawing a sweep at the size of a 12-megapixel screen is a
    /// second and a half of asking every pixel what angle it sits at.
    private static let surfaceRasterCap: CGFloat = 1024
    /// The most pixels one layer's raster may be baked with when the canvas is
    /// zoomed in. Crisping costs area — a layer drawn at 8x is 64 times the
    /// bitmap — and a layer bigger than the screen can never be seen whole
    /// anyway, so past this the scale is walked back and whatever is left of
    /// the magnification happens the old way. 16 megapixels is comfortably
    /// more than a 6K display shows at once.
    private static let crispRasterCap: CGFloat = 16_000_000
    /// Per-cache cap for the content caches; the wraps of stored pictures
    /// have their own (`wrapCapacity`).
    private static let cacheCapacity = 32
    /// The most stored pictures kept wrapped for Core Image at once: a
    /// backstop, not the bound. What really bounds the wraps is the store,
    /// since a wrap goes as soon as the store lets its picture go
    /// (`letGoOfWrapsTheStoreDropped`), and holding one costs nothing the
    /// picture was not costing already.
    ///
    /// It has to be more than any edit draws in one frame. Each picture
    /// wrapped again is a new copy on the GPU that Core Image keeps and never
    /// reuses, and every in-between picture it makes searches all of them:
    /// at the old 32, the take 2 Photonz reel (262 rebuilt pieces) wrapped
    /// about 230 pictures a frame, its GPU surfaces climbed 26 a frame to
    /// 16,000, and at 12 seconds a frame went from half a second to five and
    /// kept growing, so the export never finished. Held, the same 40 seconds
    /// drew at an even pace in four minutes (measured 2026-12-05, task
    /// an-edit-with-lit-props-exports-at-an-even-pace-f).
    static let wrapCapacity = 4096
    /// How many pixels a kept raster has before it is kept on a GPU surface
    /// rather than as a bitmap Core Image copies in on every render.
    static let keptOnASurfaceFrom = 512 * 512
    private var rasterCache: [RasterKey: CIImage] = [:]
    private var rasterOrder: [RasterKey] = []
    /// Words drawn for one frame of a move, until a second frame asks for
    /// the same ones (`raster(for:size:variant:passing:rasterize:)`).
    private var passingCache: [RasterKey: (image: CIImage, bytes: Int)] = [:]
    private var passingOrder: [RasterKey] = []
    private var passingBytes = 0
    /// A frame's worth of big titles at 4K, and no more.
    private static let passingByteCap = 48 << 20
    /// Texts' pieces for their reveals (`TextRevealRasterizer.swift`).
    private var piecesCache: [RasterKey: TextRevealPieces] = [:]
    private var piecesOrder: [RasterKey] = []
    /// The same pieces laid out at the weights a reveal moves them through
    /// (`TextRevealWeights`): two dozen per text, kept by size so a reveal's
    /// steps stay while it plays and a long video's titles do not pile up.
    private var weightStepCache: [RasterKey: TextRevealPieces] = [:]
    private var weightStepOrder: [RasterKey] = []
    private var weightStepBytes = 0
    /// A big headline's two dozen weights at 4K, and no more.
    private static let weightStepByteCap = 96 << 20
    /// How far past their box those pieces draw while one reveal brings them
    /// in (`TextRevealCompositor.reach(of:reveal:eyeDistance:)`): it follows
    /// every piece through its whole move, too much to do every frame, and
    /// it changes only with the words, the reveal and the camera.
    private struct ReachKey: Hashable {
        let pieces: RasterKey
        let reveal: TextReveal
        let eyeDistance: Double
    }
    private var reachCache: [ReachKey: CGFloat] = [:]
    private var reachOrder: [ReachKey] = []
    // Each entry holds its CGImage, so an identity can't be reused while the
    // entry lives. The CIImage alone does not: one read off the surface a
    // recording's frame was decoded onto holds the surface and not the
    // picture, and a new frame's picture landing at a freed one's address
    // drew the old frame (caught 2026-11-16 by comparing exports).
    //
    // Each entry also says which store holds its picture, under which ref,
    // so an entry whose picture the store has let go (or replaced) is let go
    // here too (`letGoOfWrapsTheStoreDropped`).
    private struct Wrap {
        let source: CGImage
        let image: CIImage
        let ref: ImageRef?
        weak var store: ImageStore?
    }
    private var wrapCache: [ObjectIdentifier: Wrap] = [:]
    private var wrapOrder: [ObjectIdentifier] = []
    /// A plain white bitmap per picture size, wrapped as a picture is: what
    /// an opaque picture's shadow is cast from (`opaqueCastStandIn`).
    private var standIns: [Int: CIImage] = [:]
    private let cacheLock = NSLock()
    /// Test hooks: how often content was served from / added to the cache.
    private(set) var contentCacheHits = 0
    private(set) var contentCacheMisses = 0
    /// Test hook: how many times a stored picture was wrapped for Core Image.
    private(set) var wrapsMade = 0
    /// Test hook: how many wraps are held right now.
    var wrapCount: Int {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return wrapCache.count
    }
    var contentCacheCount: Int {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return rasterCache.count + passingCache.count + wrapCache.count
    }

    /// A single process-wide CIContext shared by every renderer instance.
    /// CIContext is thread-safe and expensive to create; Apple's guidance is to
    /// make one and reuse it. Creating one per instance meant a session that
    /// spins up many renderers — or runs the render suite in parallel — built
    /// dozens of Metal contexts at once, exhausting GPU resources on
    /// constrained machines (e.g. CI VMs), observed as a full stall. The
    /// per-renderer raster/wrap caches below stay per-instance.
    ///
    /// One per compositing space, since a context's working space is fixed
    /// when it is made. Mixing in light is Core Image's default. Mixing the way
    /// the web does is a working space of plain (extended) sRGB: nothing is
    /// turned into light on the way in, so a fraction applies to the stored
    /// numbers, and extended so a Display P3 screenshot's colours outside sRGB
    /// survive the trip exactly as they do in light.
    private static let lightContext = makeContext(for: .linearLight)
    private static let webContext = makeContext(for: .sRGB)

    /// Mixing the web's way for a finished still picture, with Core Image's
    /// in-between pictures kept in full floats rather than its default half
    /// floats.
    ///
    /// A big document splits into several passes, and each pass keeps what it
    /// drew so far in an in-between picture. Half floats hold 1.0 exactly but
    /// lose a fraction of a step every time a value goes through one, and in
    /// plain sRGB numbers nothing softens that on the way out: where a white
    /// page went through more passes than its neighbours it came out 254
    /// instead of 255, in rectangles that moved whenever anything else on the
    /// page moved (the eval's component sheet, 2026-11-03: every judge named
    /// "faint ghost marks" beside the Off and On headers, with no layer there).
    /// Full floats cost about four times as much per frame (a 12 megapixel,
    /// ten layer document: 18ms against 5ms, measured 2026-11-21), which a
    /// picture made once can afford and the live canvas, at a step a person
    /// cannot see, cannot. Mixing in light rounds the same loss away on the
    /// way back to sRGB, and is left as it was.
    private static let stillWebContext = makeContext(for: .sRGB, forStills: true)

    /// A new context made the way the shared one for `space` is. A shared
    /// context keeps the graphics memory of what it has drawn for as long as
    /// the process lives, up to a bound Core Image picks for itself (about 8
    /// GB on a 64 GB Mac), and nothing short of letting the context go gives
    /// it back: `clearCaches()` does not. A test that draws hundreds of big
    /// frames at sizes that never repeat draws on one of these instead
    /// (`init(privateContext:compositing:)`), so what it piled up goes when
    /// it does.
    static func makeContext(for space: CompositingSpace, forStills: Bool = false) -> CIContext {
        switch space {
        case .linearLight:
            return CIContext(options: [.cacheIntermediates: true])
        case .sRGB:
            var options: [CIContextOption: Any] = [
                .cacheIntermediates: true,
                .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedSRGB) as Any
            ]
            if forStills { options[.workingFormat] = CIFormat.RGBAf.rawValue as NSNumber }
            return CIContext(options: options)
        }
    }

    static func context(for space: CompositingSpace, forStills: Bool = false) -> CIContext {
        switch space {
        case .linearLight: return lightContext
        case .sRGB: return forStills ? stillWebContext : webContext
        }
    }

    /// A renderer that mixes the way the app is set to (`CompositingSetting`).
    public convenience init() {
        self.init(following: .shared)
    }

    /// A renderer that follows `setting`, reading it at every frame.
    ///
    /// `forStills` is for a finished still picture (an export, a copy, the
    /// picture an agent looks at): one that is drawn once and kept, rather
    /// than a frame of the live canvas (`stillWebContext`).
    public init(following setting: CompositingSetting, forStills: Bool = false) {
        WordShapeReader.lend()
        self.source = .following(setting)
        self.forStills = forStills
    }

    /// A renderer for finished still pictures that mixes the way the app is
    /// set to (`init(following:forStills:)`).
    public convenience init(forStills: Bool) {
        self.init(following: .shared, forStills: forStills)
    }

    /// A renderer that always mixes in `space`, whatever the app is set to.
    public init(compositing space: CompositingSpace, forStills: Bool = false) {
        WordShapeReader.lend()
        self.source = .pinned(space)
        self.forStills = forStills
    }

    /// A renderer on a context of its own, for a timing test that has to read
    /// its subject's cost and not the queue in front of it. Inside the full
    /// suite every other render suite is drawing through the shared contexts at
    /// the same moment, and a 48 point icon strip that costs 6ms read 360ms
    /// waiting behind them while its yardstick, on its own context, read 8ms.
    ///
    /// `space` is how it mixes: give it a context made for that space
    /// (`makeContext(for:)`).
    init(privateContext context: CIContext, compositing space: CompositingSpace = .standard) {
        WordShapeReader.lend()
        self.source = .own(context, space)
        self.forStills = false
    }

    /// The cached CIImage wrap of a stored bitmap (keyed by object identity).
    ///
    /// `surface` is the GPU surface `cg` was decoded onto, where it has one
    /// (`ImageStore.register(_:as:surface:)`): read directly, it costs no
    /// upload of the picture's bytes at all. It is read in the picture's own
    /// colour space, so the two draw the same.
    ///
    /// `ref` and `store` say where the picture came from, so the wrap is let
    /// go once the store no longer holds it there.
    private func wrapped(_ cg: CGImage, surface: CVPixelBuffer? = nil,
                         ref: ImageRef? = nil, store: ImageStore? = nil) -> CIImage {
        let key = ObjectIdentifier(cg)
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if let hit = wrapCache[key], hit.source === cg {
            contentCacheHits += 1
            return hit.image
        }
        contentCacheMisses += 1
        wrapsMade += 1
        // The edge held and cut back to the same size. Wherever a turn, a
        // reshape or a part-pixel position resamples past a bitmap's edge, the
        // sample then reads the bitmap's own colour and the crop alone says how
        // much of the pixel it covers. Left bare, a picture with straight alpha
        // (anything read from a PNG: every marquee copy, every pasted picture)
        // mixes with the nothing outside it before its alpha is applied, and
        // the edge comes out darker than either side: a white layer on white
        // drew a thin grey outline (reported by the user, 2026-11-03). On whole
        // pixels nothing is resampled, so what is drawn does not change.
        let plain: CIImage
        if let surface {
            var options: [CIImageOption: Any] = [:]
            if let space = cg.colorSpace { options[.colorSpace] = space }
            plain = CIImage(cvPixelBuffer: surface, options: options)
        } else {
            plain = CIImage(cgImage: cg)
        }
        let image = plain.clampedToExtent().cropped(to: plain.extent)
        letGoOfWrapsTheStoreDropped()
        if wrapCache[key] != nil { wrapOrder.removeAll { $0 == key } }
        wrapCache[key] = Wrap(source: cg, image: image, ref: ref, store: store)
        wrapOrder.append(key)
        if wrapOrder.count > Self.wrapCapacity {
            wrapCache[wrapOrder.removeFirst()] = nil
        }
        return image
    }

    /// Drops every wrap whose picture its store no longer holds under its
    /// ref. A recording's frames come and go from the store as the playhead
    /// moves, and without this the last 32 wrapped stayed alive whatever the
    /// store let go: at a zoom on the hour-long reference edit, 32 frames at
    /// the recording's full Retina size, a gigabyte the store had already
    /// given up, with their copies on the GPU beside them (2026-11-16). Runs
    /// on every miss, which is every new frame while a video plays. Caller
    /// holds `cacheLock`.
    private func letGoOfWrapsTheStoreDropped() {
        let gone = wrapOrder.filter { key in
            guard let wrap = wrapCache[key], let ref = wrap.ref else { return false }
            guard let store = wrap.store else { return true }
            return store.image(for: ref) !== wrap.source
        }
        guard !gone.isEmpty else { return }
        let dropped = Set(gone)
        for key in gone { wrapCache[key] = nil }
        wrapOrder.removeAll { dropped.contains($0) }
    }

    /// Whether the wrap cache is holding `image` alive (tests).
    func wrapCacheHolds(_ image: CGImage) -> Bool {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return wrapCache[ObjectIdentifier(image)]?.source === image
    }

    /// The cached rasterization of value-typed content at `size`, produced by
    /// `rasterize` on a miss (returning nil caches nothing).
    /// How much of a zoomed-in canvas's `scale` a layer whose box is `box`
    /// document points can afford to bake into its own raster.
    ///
    /// Everything drawn from shapes and type — words, strokes, a measurement's
    /// number, an arrow's caption — is sharp when it is drawn with the pixels
    /// it is about to be shown with, and soft when a document-sized picture of
    /// it is blown up instead. That is worth paying for, but not at any price:
    /// a shape whose box is the whole canvas would ask for a bitmap tens of
    /// times the size of the document. Such a layer is walked back to 1, which
    /// is exactly what it does today, and only layers where crisping buys
    /// something real (2x or better) take the scaled path.
    private func crispScale(_ scale: CGFloat, box: CGSize) -> CGFloat {
        Self.bakeScale(scale, box: box)
    }

    /// The scale a layer drawn from its own content (paint, shapes, words) is
    /// baked at when it is shown `scale` pixels per point: `crispScale`, for
    /// anyone who wants the same bitmap the renderer draws. The brush reads
    /// the paint under a press at this scale, so the raster the last render
    /// kept is the one it reads (`PaintRasterCache`).
    public static func bakeScale(_ scale: CGFloat, box: CGSize) -> CGFloat {
        guard scale > 1, scale.isFinite else { return 1 }
        // A dead straight line has a box with no width or no height and still
        // draws a stroke, so a side of nothing counts as a side of one point.
        let area = max(box.width, 1) * max(box.height, 1)
        let affordable = (Self.crispRasterCap / area).squareRoot()
        guard affordable >= 2 else { return 1 }
        return min(scale, affordable)
    }

    /// A text's pieces for its reveal, laid out and drawn once per text,
    /// size, look and unit.
    private func piecesKey(for text: TextContent, size: CGSize, variant: String, unit: TextRevealUnit) -> RasterKey {
        RasterKey(content: .text(text), pixelWidth: Int(size.width.rounded()),
                  pixelHeight: Int(size.height.rounded()), variant: variant + "|pieces:\(unit.rawValue)")
    }

    private func revealPieces(for text: TextContent, size: CGSize, box: CGSize,
                              outlines: [TextRasterizer.TextOutline], bake: CGFloat, variant: String,
                              unit: TextRevealUnit, placing: PixelPlacing?) -> TextRevealPieces? {
        let key = piecesKey(for: text, size: size, variant: variant, unit: unit)
        cacheLock.lock()
        if let hit = piecesCache[key] {
            contentCacheHits += 1
            cacheLock.unlock()
            return hit
        }
        contentCacheMisses += 1
        cacheLock.unlock()
        guard let pieces = TextRasterizer.revealPieces(text, size: box, outlines: outlines, scale: bake, unit: unit,
                                                        placing: placing)
        else { return nil }
        cacheLock.lock()
        if piecesCache[key] == nil {
            piecesCache[key] = pieces
            piecesOrder.append(key)
            if piecesOrder.count > Self.cacheCapacity {
                piecesCache[piecesOrder.removeFirst()] = nil
            }
        }
        cacheLock.unlock()
        return pieces
    }

    /// `text`'s pieces at each weight its reveal moves them through, laid
    /// out when first asked and kept within `weightStepByteCap`.
    private func revealWeights(home: TextRevealPieces, for text: TextContent, from: Double, size: CGSize,
                               box: CGSize, outlines: [TextRasterizer.TextOutline], bake: CGFloat,
                               variant: String, unit: TextRevealUnit, placing: PixelPlacing?) -> TextRevealWeights {
        TextRevealWeights(home: home) { [self] step in
            let drawn = TextRevealWeights.text(text, from: from, step: step, home: home)
            let key = piecesKey(for: drawn, size: size, variant: variant + "|weigh", unit: unit)
            cacheLock.lock()
            if let hit = weightStepCache[key] {
                if let at = weightStepOrder.firstIndex(of: key) {
                    weightStepOrder.remove(at: at)
                    weightStepOrder.append(key)
                }
                cacheLock.unlock()
                return hit
            }
            cacheLock.unlock()
            guard let pieces = TextRasterizer.revealPieces(drawn, size: box, outlines: outlines, scale: bake,
                                                            unit: unit, placing: placing)
            else { return nil }
            cacheLock.lock()
            if weightStepCache[key] == nil {
                weightStepCache[key] = pieces
                weightStepOrder.append(key)
                weightStepBytes += pieces.bytes
                while weightStepBytes > Self.weightStepByteCap, weightStepOrder.count > 1 {
                    let gone = weightStepOrder.removeFirst()
                    weightStepBytes -= weightStepCache.removeValue(forKey: gone)?.bytes ?? 0
                }
            }
            cacheLock.unlock()
            return pieces
        }
    }

    /// `TextRevealCompositor.reach(of:reveal:eyeDistance:)` for pieces from
    /// `revealPieces(for:…)` with the same words, size, variant and unit,
    /// worked out once per reveal.
    private func revealReach(_ pieces: TextRevealPieces, for text: TextContent, size: CGSize, variant: String,
                             reveal: TextReveal, eyeDistance: Double) -> CGFloat {
        // When it starts moves no piece: a reveal retimed reaches as far.
        var timeless = reveal
        timeless.startMS = 0
        let key = ReachKey(pieces: piecesKey(for: text, size: size, variant: variant, unit: reveal.unit),
                           reveal: timeless, eyeDistance: eyeDistance)
        cacheLock.lock()
        if let hit = reachCache[key] {
            cacheLock.unlock()
            return hit
        }
        cacheLock.unlock()
        let reach = TextRevealCompositor.reach(of: pieces, reveal: reveal, eyeDistance: eyeDistance)
        cacheLock.lock()
        if reachCache[key] == nil {
            reachCache[key] = reach
            reachOrder.append(key)
            if reachOrder.count > Self.cacheCapacity {
                reachCache[reachOrder.removeFirst()] = nil
            }
        }
        cacheLock.unlock()
        return reach
    }

    /// `passing` is a raster that may be wanted for this one frame and never
    /// again (words mid-move): it is kept apart, a few megabytes of them,
    /// until a second frame asks for it, so a title growing for a second does
    /// not push every picture that holds still out of the cache.
    private func raster(for content: LayerContent, size: CGSize, variant: String = "", passing: Bool = false,
                        rasterize: () -> CGImage?) -> CIImage? {
        let key = RasterKey(content: content,
                            pixelWidth: Int(size.width.rounded()),
                            pixelHeight: Int(size.height.rounded()),
                            variant: variant)
        cacheLock.lock()
        if let hit = rasterCache[key] {
            contentCacheHits += 1
            cacheLock.unlock()
            return hit
        }
        if passing, let hit = passingCache[key] {
            contentCacheHits += 1
            forgetPassing(key)
            keepRaster(hit.image, for: key)
            cacheLock.unlock()
            return hit.image
        }
        contentCacheMisses += 1
        cacheLock.unlock()
        // Rasterize outside the lock — it's the expensive part.
        guard let cg = rasterize() else { return nil }
        // A big one is copied onto a GPU surface once, where Core Image
        // reads it from then on. Left a bitmap, it is copied into GPU memory
        // again by every render that draws it: a full-frame moving
        // background's mask was 30 MB a frame (`FrameOnASurface.keep`).
        let big = keepsBigRastersOnASurface && cg.width * cg.height >= Self.keptOnASurfaceFrom
        let image = (big ? FrameOnASurface.keep(cg) : nil)
            ?? CIImage(cgImage: cg)
        cacheLock.lock()
        if passing {
            keepPassing(image, for: key, bytes: cg.bytesPerRow * cg.height)
        } else {
            keepRaster(image, for: key)
        }
        cacheLock.unlock()
        return image
    }

    /// Caller holds `cacheLock`.
    private func keepRaster(_ image: CIImage, for key: RasterKey) {
        guard rasterCache[key] == nil else { return }
        rasterCache[key] = image
        rasterOrder.append(key)
        if rasterOrder.count > Self.cacheCapacity {
            rasterCache[rasterOrder.removeFirst()] = nil
        }
    }

    /// Caller holds `cacheLock`.
    private func keepPassing(_ image: CIImage, for key: RasterKey, bytes: Int) {
        guard passingCache[key] == nil else { return }
        passingCache[key] = (image, bytes)
        passingOrder.append(key)
        passingBytes += bytes
        while passingOrder.count > Self.cacheCapacity
                || (passingBytes > Self.passingByteCap && passingOrder.count > 1) {
            forgetPassing(passingOrder[0])
        }
    }

    /// Caller holds `cacheLock`.
    private func forgetPassing(_ key: RasterKey) {
        guard let gone = passingCache.removeValue(forKey: key) else { return }
        passingBytes -= gone.bytes
        passingOrder.removeAll { $0 == key }
    }

    /// A drawing as big as its layer's frame shows the WHOLE of it, in output
    /// pixels: the frame itself, or, where a crop or a zoom shows only part of
    /// the drawing, what the whole would be at that size. Drawn at a step at or
    /// past that (`VectorArt.drawingSize`) and kept, so holding still costs
    /// nothing and growing redraws it a handful of times.
    /// A model layer's picture: its box grown by the room it turns in, drawn
    /// from the document's camera, lit by the scene light, with each screen
    /// showing the picture its source layer shows now. `frame` is the layer's
    /// box in the units of this render.
    private func modelImage(_ model: ModelContent, layer: Layer, frame: CGRect, in document: PhotonzDocument,
                            store: ImageStore, projection: Projection3D?,
                            space: SpacePlacement?) -> (image: CIImage, detail: CGFloat, room: CGFloat)? {
        guard let data = store.modelData(for: model.asset) else { return nil }
        ModelRenderer.shared.readOutline(of: model, store: store)
        var view = ModelView(projection: projection ?? document.projection, layer: layer, box: frame)
        // Just the room the model needs the way it is turned and as deep as
        // it is, so none of it is ever cut off (`SolidPlacement.swift`).
        let solid = PosedSolid(layer, box: frame)
        let room = solid?.room(past: frame, view) ?? layer.modelRoom
        if let solid { view = view.clear(of: solid.nearest) }
        let region = frame.insetBy(dx: -room, dy: -room)
        var screens: [String: CGImage] = [:]
        for screen in model.screens ?? [] where model.face(named: screen.material) == nil {
            guard let source = document.layer(id: screen.source),
                  case .image(let ref) = source.content, source.model == nil,
                  let picture = store.image(for: ref) else { continue }
            screens[screen.material] = picture
        }
        let seen = Self.seenPart(of: region, space: space, canvas: document.canvasSize, shown: Self.shownPart,
                                 flat: Self.flatCarry(of: layer, frame: frame))
        var shot = ModelRenderer.Shot(region: seen.part, box: frame, pixelSize: seen.pixels,
                                      pose: layer.modelPose, view: view, light: document.light ?? .standard,
                                      screens: screens)
        shot.border = seen.border
        shot.roll = layer.flatTurnDegrees
        shot.nearest = solid?.nearest
        shot.worn = model.worn
        shot.clay = clay
        // A model's keyed parts, where they stand now (`ModelerPartKeys.swift`).
        shot.partPoses = model.modeled?.shownPoses ?? [:]
        // ...and what they wear now, their colour and material
        // (`ModelerPartLooks.swift`).
        shot.partLooks = model.modeled?.shownLooks ?? [:]
        if let modeled = model.modeled { shot.baseColorHex = modeled.colorHex }
        // ...and its keyed faces as far out as their keys have them now
        // (`ModelerShapeKeys.swift`).
        if let modeled = model.modeled { shot.shapeMeshes = ModelShapeMemo.shared.meshes(for: modeled, asset: model.asset.id, store: store) }
        // Words, a picture or a clip put on a face, drawn as they are now.
        shot.sheets = Self.faceSheets(of: layer, in: document) { shown in
            self.facePicture(shown, in: document, store: store)
        }
        return ModelRenderer.shared.draw(model.asset, data: data, shot: shot)
            .map { (Self.placedInRegion($0, seen: seen, region: region), seen.detail, room) }
    }

    /// How far the 3D models inside the group `layer` are drawn, in the space
    /// `origin` is in: what the buffer the group is drawn into has to hold so
    /// none of them is cut at its edge. Nil for a group with no model in it.
    private func modelReach(in layer: Layer, origin: CGPoint, projection: Projection3D,
                            store: ImageStore) -> CGRect? {
        guard let group = layer.group else { return nil }
        let inner = CGPoint(x: origin.x + layer.frame.origin.x, y: origin.y + layer.frame.origin.y)
        var reach: CGRect?
        for child in group.children where child.isVisible {
            var box: CGRect?
            if let model = child.model {
                ModelRenderer.shared.readOutline(of: model, store: store)
                let frame = child.frame.offsetBy(dx: inner.x, dy: inner.y)
                let view = ModelView(projection: projection, layer: child, box: frame)
                let room = PosedSolid(child, box: frame)?.room(past: frame, view) ?? child.modelRoom
                box = frame.insetBy(dx: -room, dy: -room)
            } else if child.isGroup {
                box = modelReach(in: child, origin: inner, projection: projection, store: store)
            }
            guard var found = box else { continue }
            if !child.transform.isIdentity {
                let pivot = CGPoint(x: child.turnPivot.x + inner.x, y: child.turnPivot.y + inner.y)
                found = found.applying(child.transform.affineTransform(around: pivot))
            }
            if let move = child.spaceAffine(offset: inner),
               let quad = Space3D.quad(of: found, through: move, projection) {
                found = Space3D.bounds(of: quad)
            }
            reach = reach.map { $0.union(found) } ?? found
        }
        return reach
    }

    /// One layer drawn alone, as it is now, for a solid's face: its picture
    /// and the box on the canvas that picture covers (top-left origin).
    func facePicture(_ shown: Layer, in document: PhotonzDocument, store: ImageStore) -> (CGImage, CGRect)? {
        let whole = CGRect(origin: .zero, size: document.canvasSize)
        let image = compositeLayers([shown], origin: .zero, onto: CIImage(color: .clear).cropped(to: whole),
                                    underlay: nil, in: document, store: store, clip: whole,
                                    onDesignedSurface: false, contentScale: 1, magnifyNearest: false,
                                    projection: nil, playing: nil)
        let box = image.extent.intersection(whole).integral.intersection(whole)
        guard !box.isNull, box.width >= 1, box.height >= 1,
              let drawn = context.createCGImage(image, from: box) else { return nil }
        return (drawn, CGRect(x: box.minX, y: whole.height - box.maxY, width: box.width, height: box.height))
    }

    /// The sheets the solid `layer` carries on its faces: each layer shown
    /// on one drawn by `draw` as it is now (seen, its own shadow and turn
    /// left off) and laid where it sits on the face, its drawn picture's
    /// overhang past its box kept in proportion.
    static func faceSheets(of layer: Layer, in document: PhotonzDocument,
                           draw: (Layer) -> (CGImage, CGRect)?) -> [FaceSheet] {
        guard let model = layer.model, let screens = model.screens else { return [] }
        var sheets: [FaceSheet] = []
        for screen in screens {
            guard let face = model.face(named: screen.material), let source = document.layer(id: screen.source),
                  source.frame.width > 0, source.frame.height > 0 else { continue }
            var shown = source
            shown.isVisible = true
            shown.style.shadows = []
            shown.turn3D = nil
            guard let (whole, wholeBox) = draw(shown),
                  let (picture, drawn) = Self.cropped(whole, covering: wholeBox,
                                                      to: source.frame.insetBy(dx: -source.contentOutset,
                                                                               dy: -source.contentOutset))
            else { continue }
            // Kept on the face, an older document's overhanging place too.
            let area = SolidFace.keptOnFace(screen.area ?? CGRect(x: 0, y: 0, width: 1, height: 1))
            let kx = area.width / source.frame.width, ky = area.height / source.frame.height
            let rect = CGRect(x: area.minX + (drawn.minX - source.frame.minX) * kx,
                              y: area.minY + (drawn.minY - source.frame.minY) * ky,
                              width: drawn.width * kx, height: drawn.height * ky)
            sheets.append(FaceSheet(picture: picture, face: face, rect: rect))
        }
        return sheets
    }

    /// The part of `picture` (covering `box` on the canvas) inside `wanted`,
    /// and the box that part covers: a layer drawn alone comes back as big as
    /// the canvas, and a sheet that size would cover the room, not the face.
    static func cropped(_ picture: CGImage, covering box: CGRect, to wanted: CGRect) -> (CGImage, CGRect)? {
        let keep = box.intersection(wanted)
        guard !keep.isNull, keep.width > 0, keep.height > 0, box.width > 0, box.height > 0 else { return nil }
        let kx = CGFloat(picture.width) / box.width, ky = CGFloat(picture.height) / box.height
        let pixels = CGRect(x: (keep.minX - box.minX) * kx, y: (keep.minY - box.minY) * ky,
                            width: keep.width * kx, height: keep.height * ky).integral
            .intersection(CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
        guard pixels.width >= 1, pixels.height >= 1, let part = picture.cropping(to: pixels) else { return nil }
        let shown = CGRect(x: box.minX + pixels.minX / kx, y: box.minY + pixels.minY / ky,
                           width: pixels.width / kx, height: pixels.height / ky)
        return (part, shown)
    }

    /// A picture or clip shown inside a device: its box grown by the room it
    /// turns in, drawn from the document's camera, lit by the scene light,
    /// `picture` on the screen. `frame` is the layer's box in the units of
    /// this render.
    private func deviceImage(_ device: DeviceFrame, picture: CGImage?, layer: Layer, frame: CGRect,
                             in document: PhotonzDocument, projection: Projection3D?,
                             space: SpacePlacement?) -> (image: CIImage, detail: CGFloat, room: CGFloat)? {
        var view = ModelView(projection: projection ?? document.projection, depth: layer.turn3D?.depth ?? 0)
        // The room it always had, and more where its box turned and seen
        // from here needs it: it is never cut off.
        let extent = device.kind.shape.extent
        let solid = PosedSolid(.box(Vec3(Double(extent.x), Double(extent.y), Double(extent.z))), box: frame,
                               pose: layer.modelPose)
        let room = max(layer.modelRoom, solid?.room(past: frame, view) ?? 0)
        if let solid { view = view.clear(of: solid.nearest) }
        let region = frame.insetBy(dx: -room, dy: -room)
        let seen = Self.seenPart(of: region, space: space, canvas: document.canvasSize, shown: Self.shownPart,
                                 flat: Self.flatCarry(of: layer, frame: frame))
        var shot = ModelRenderer.Shot(region: seen.part, box: frame, pixelSize: seen.pixels,
                                      pose: layer.modelPose, view: view, light: document.light ?? .standard,
                                      screens: [:])
        shot.border = seen.border
        let drawn = Self.drawsDeviceScreenMasks
            ? ModelRenderer.shared.drawDeviceScreenMask(layer: layer.id, frame: device, shot: shot)
            : ModelRenderer.shared.drawDevice(layer: layer.id, frame: device, shot: shot, picture: picture)
        return drawn.map { (Self.placedInRegion($0, seen: seen, region: region), seen.detail, room) }
    }

    /// Set while the real light draws a device's screen mask: every device
    /// is drawn as where its screen shows (white) over its body (black), in
    /// exactly the place and pose its picture is drawn
    /// (`ModelRenderer.drawDeviceScreenMask`, `LitStagePiece.shines`).
    @TaskLocal static var drawsDeviceScreenMasks = false

    /// The part of a model's plane picture the camera will show, and the
    /// pixels to draw it with: drawn at the size the camera sees it rather
    /// than at its flat size and then enlarged, so a laptop the camera pushes
    /// in on gets sharper, the way a real close-up does, instead of soft with
    /// a beat pattern across its screen (task
    /// `a-device-s-screen-stays-sharp-when-the-camera-pu`, measured by
    /// `DeviceScreenCloseUpTests`: the screen's stripes at 2x went from 0.32
    /// to 0.9 contrast). Only the part that lands on the frame is drawn, so a
    /// close-up with most of the laptop out of shot costs about what the wide
    /// one did. Flat, or with no camera on it, it is the whole region at its
    /// own size, exactly as before.
    struct SeenPart: Equatable {
        /// The part of the region drawn, same space as the region.
        var part: CGRect
        /// The picture's size in pixels.
        var pixels: CGSize
        /// How many of the picture's pixels there are to a unit of the
        /// region: what the warp into space keeps (`placedInSpace`).
        var detail: CGFloat { part.width > 0 ? max(1, pixels.width / part.width) : 1 }
        /// Clear pixels drawn round it: one where it is only part of the
        /// region, so it is clamped out to the region's size rather than laid
        /// on a clear one (`placedInRegion`).
        var border: Int
    }

    /// The most a model's plane picture is enlarged to be drawn as seen.
    static let seenScaleCap: CGFloat = 4

    /// Where a render shows only part of its canvas (a zoomed-in window's
    /// sharp tile, `renderTile`), that part, in the render's own units
    /// (top-left origin): a solid is drawn for no more of itself than lands
    /// there. Nil is the whole canvas.
    @TaskLocal static var shownPart: CGRect?

    /// `shown` is the part of the canvas the render keeps, nil for all of
    /// it. A picture that fits the model renderer (`ModelRenderer.largestSide`)
    /// is the part of the region landing on the canvas, exactly as before.
    /// One that does not is drawn for only what lands round the shown part,
    /// and smaller than seen where even that is too big: soft rather than
    /// gone (task `a-modelled-solid-never-vanishes-when-zooming-it`: a
    /// 643 x 800 solid zoomed to 130 percent on a Retina screen asked for
    /// 3752 x 4160, and the renderer drew nothing).
    ///
    /// `flat` carries a point of the region by the layer's own flat turn and
    /// reshape, which come before the camera: what lands on the canvas is the
    /// part as turned, and worked out without it a rolled solid lost a corner.
    static func seenPart(of region: CGRect, space: SpacePlacement?, canvas: CGSize,
                         shown: CGRect? = nil, flat: ((CGPoint) -> CGPoint?)? = nil) -> SeenPart {
        let whole = SeenPart(part: region, pixels: CGSize(width: region.width.rounded(),
                                                          height: region.height.rounded()), border: 0)
        guard region.width >= 1, region.height >= 1, canvas.width >= 1, canvas.height >= 1 else { return whole }
        // Flat, and the renderer draws it all: drawn whole, as it always was
        // (a shadow cast from past the canvas edge included).
        if space == nil, Self.fits(.whole, whole: whole) { return whole }
        let canvasFrame = CGRect(origin: .zero, size: canvas)
        let first = Self.landing(region, space: space, flat: flat, on: canvasFrame)
        if Self.fits(first, whole: whole) { return Self.seen(first, whole: whole) }
        // Too big: only round what the render keeps, with as much room past
        // it as the renderer has (a shadow cast in from just outside).
        guard let shown = shown?.standardized.intersection(canvasFrame), !shown.isNull,
              shown.width >= 1, shown.height >= 1 else { return Self.seen(first, whole: whole) }
        let largest = CGFloat(ModelRenderer.largestSide)
        // The room every side can have with the whole still inside the
        // renderer's pixels in all: (w + 2m)(h + 2m) at most the cap.
        let w = shown.width, h = shown.height
        let inAll = max(0, (-(w + h) + ((w + h) * (w + h) - 4 * (w * h - crispRasterCap)).squareRoot()) / 4)
        let near = shown.insetBy(dx: -max(0, min(inAll, (largest - w) / 2) - 2),
                                 dy: -max(0, min(inAll, (largest - h) / 2) - 2)).intersection(canvasFrame)
        return Self.seen(Self.landing(region, space: space, flat: flat, on: near), whole: whole)
    }

    /// What of a region lands on `frame`: all of it at its own size, a part
    /// of it at a number of pixels to its unit, or none.
    private enum Landing {
        case whole
        case part(CGRect, scale: CGFloat)
        case none
    }

    /// Where a layer's own flat turn and reshape put a point of its picture on
    /// the canvas, `frame` being its box there; nil where it has neither.
    static func flatCarry(of layer: Layer, frame: CGRect) -> ((CGPoint) -> CGPoint?)? {
        guard layer.frame.width > 0, !layer.transform.isIdentity || layer.shownReshape != nil else { return nil }
        let unit = frame.width / layer.frame.width
        let pivot = CGPoint(x: frame.minX + (layer.turnPivot.x - layer.frame.minX) * unit,
                            y: frame.minY + (layer.turnPivot.y - layer.frame.minY) * unit)
        let turn = layer.transform.affineTransform(around: pivot)
        let shape = layer.shownReshape.flatMap { Homography(box: frame, to: $0.corners(of: frame)) }
        return { p in (shape.map { $0.apply(p) } ?? p)?.applying(turn) }
    }

    private static func landing(_ region: CGRect, space: SpacePlacement?, flat: ((CGPoint) -> CGPoint?)?,
                                on frame: CGRect) -> Landing {
        guard space != nil || flat != nil else {
            // Flat: the region lands on the canvas as it is.
            if frame.contains(region) { return .whole }
            let part = region.intersection(frame)
            guard !part.isNull, part.width > 0, part.height > 0 else { return .none }
            return .part(part, scale: 1)
        }
        // A grid over the region, carried to the frame: how far apart its
        // neighbours land is how much the camera enlarges the picture there,
        // and which of them land on the frame is the part worth drawing.
        let steps = 24
        var points = [[CGPoint?]](repeating: [CGPoint?](repeating: nil, count: steps + 1), count: steps + 1)
        for j in 0...steps {
            for i in 0...steps {
                let p = CGPoint(x: region.minX + region.width * CGFloat(i) / CGFloat(steps),
                                y: region.minY + region.height * CGFloat(j) / CGFloat(steps))
                guard let turned = flat.map({ $0(p) }) ?? p else { continue }
                points[j][i] = space.map { $0.projection.project($0.turn.apply(Point3D(turned))) } ?? turned
            }
        }
        let cellW = region.width / CGFloat(steps), cellH = region.height / CGFloat(steps)
        var scale: CGFloat = 1
        var lo = (i: steps, j: steps), hi = (i: -1, j: -1)
        for j in 0..<steps {
            for i in 0..<steps {
                guard let a = points[j][i], let b = points[j][i + 1], let c = points[j + 1][i],
                      let d = points[j + 1][i + 1] else { continue }
                let cell = CGRect(x: min(a.x, b.x, c.x, d.x), y: min(a.y, b.y, c.y, d.y),
                                  width: max(a.x, b.x, c.x, d.x) - min(a.x, b.x, c.x, d.x),
                                  height: max(a.y, b.y, c.y, d.y) - min(a.y, b.y, c.y, d.y))
                guard cell.intersects(frame) else { continue }
                lo = (min(lo.i, i), min(lo.j, j))
                hi = (max(hi.i, i), max(hi.j, j))
                let across = max(hypot(b.x - a.x, b.y - a.y), hypot(d.x - c.x, d.y - c.y)) / cellW
                let down = max(hypot(c.x - a.x, c.y - a.y), hypot(d.x - b.x, d.y - b.y)) / cellH
                if across.isFinite, down.isFinite { scale = max(scale, across, down) }
            }
        }
        guard hi.i >= lo.i, hi.j >= lo.j else { return .none }
        let part = CGRect(x: region.minX + CGFloat(lo.i) * cellW, y: region.minY + CGFloat(lo.j) * cellH,
                          width: CGFloat(hi.i - lo.i + 1) * cellW, height: CGFloat(hi.j - lo.j + 1) * cellH)
            .intersection(region)
        if part == region, scale < 1.01 { return .whole }
        return .part(part, scale: scale)
    }

    /// The scale `part` is drawn at: what the camera enlarges it by, up to
    /// `seenScaleCap`, never under its own size by choice.
    private static func wantedScale(_ scale: CGFloat) -> CGFloat { max(min(scale, seenScaleCap), 1) }

    /// Whether `landing` is drawn at the detail it wants within what the
    /// renderer draws, on a side and in all.
    private static func fits(_ landing: Landing, whole: SeenPart) -> Bool {
        let largest = CGFloat(ModelRenderer.largestSide)
        switch landing {
        case .whole: return whole.pixels.width <= largest && whole.pixels.height <= largest
        case .none: return true
        case .part(let part, let scale):
            let s = wantedScale(scale)
            return (part.width * s).rounded() <= largest && (part.height * s).rounded() <= largest
                && part.width * part.height * s * s <= crispRasterCap
        }
    }

    /// The picture `landing` asks for, never past what the renderer draws,
    /// on a side or in all: past that it is drawn smaller and enlarged.
    private static func seen(_ landing: Landing, whole: SeenPart) -> SeenPart {
        let part: CGRect, wanted: CGFloat
        switch landing {
        case .none:
            // Nothing of it lands on the frame: the least there is to draw.
            return SeenPart(part: CGRect(x: whole.part.minX, y: whole.part.minY, width: 1, height: 1),
                            pixels: CGSize(width: 1, height: 1), border: 1)
        case .whole:
            if fits(landing, whole: whole) { return whole }
            part = whole.part
            wanted = 1
        case .part(let p, let scale):
            part = p
            wanted = scale
        }
        let largest = CGFloat(ModelRenderer.largestSide)
        let scale = min(wantedScale(wanted), largest / part.width, largest / part.height,
                        (crispRasterCap / (part.width * part.height)).squareRoot())
        if part == whole.part, abs(scale - 1) < 0.01 { return whole }
        return SeenPart(part: part, pixels: CGSize(width: min(largest, max(1, (part.width * scale).rounded())),
                                                   height: min(largest, max(1, (part.height * scale).rounded()))),
                        border: 1)
    }

    /// A picture of `seen.part` brought back to the region's own size and
    /// place (Core Image's y-up, the region's bottom left at the origin), clear
    /// round it. Only moves and a clamp, never a composite: Core Image
    /// shrinks a picture ahead of anything drawn between it and the warp
    /// that enlarges it again, and the detail would go there.
    static func placedInRegion(_ image: CIImage, seen: SeenPart, region: CGRect) -> CIImage {
        guard seen.border > 0 else { return image }
        let part = seen.part
        let b = CGFloat(seen.border)
        let sx = part.width / seen.pixels.width, sy = part.height / seen.pixels.height
        let toRegion = CGAffineTransform(a: sx, b: 0, c: 0, d: sy,
                                         tx: part.minX - region.minX - b * sx, ty: region.maxY - part.maxY - b * sy)
        let whole = CGRect(x: 0, y: 0, width: region.width.rounded(), height: region.height.rounded())
        // Clamped and cut at the picture's own scale, then shrunk last, so
        // the shrink sits next to the warp's enlargement and the two cancel;
        // never by Core Image's high quality shrink, which averages the
        // picture down to the region's size first and loses exactly the
        // detail it was drawn for.
        return image.clampedToExtent().cropped(to: whole.applying(toRegion.inverted()))
            .transformed(by: toRegion, highQualityDownsample: false)
    }

    /// The renderer a solid's layer is drawn flat with, to trace its outline:
    /// its own, so drawing it never waits on the frame that asked for it.
    private static let flatRenderer = DocumentRenderer(forStills: true)

    /// A layer extruded into a solid: drawn flat once (at about 1600 pixels
    /// across) and traced into a block whenever its content, size or
    /// extrusion changes, then drawn every frame through the one camera and
    /// light. `frame` is the layer's box in the units of this render and
    /// `boxInPoints` the same box in document points. The picture covers the
    /// box grown by `room` on every side.
    private func solidImage(_ extrusion: Extrusion, layer: Layer, frame: CGRect, boxInPoints: CGSize,
                            contentScale: CGFloat, in document: PhotonzDocument, store: ImageStore,
                            projection: Projection3D?) -> (image: CIImage, room: CGFloat)? {
        guard boxInPoints.width > 0, boxInPoints.height > 0 else { return nil }
        let (flat, stamp) = Self.flatSolid(extrusion, layer: layer, boxInPoints: boxInPoints,
                                           contentScale: contentScale)

        let pose = layer.modelPose
        let unitsPerPoint = frame.width / boxInPoints.width
        let view = Extrusion.view(ModelView(projection: projection ?? document.projection, depth: layer.turn3D?.depth ?? 0),
                                  clearOf: frame, depth: extrusion.depth * Double(unitsPerPoint), pose: pose)
        let room = Extrusion.room(box: frame, depth: extrusion.depth * Double(unitsPerPoint), pose: pose, view: view)
        let region = frame.insetBy(dx: -room, dy: -room)
        // Its whole region, or where that is past what the renderer draws,
        // the part of it seen, flat as its picture is laid (`seenPart`).
        let seen = Self.seenPart(of: region, space: nil, canvas: document.canvasSize, shown: Self.shownPart,
                                 flat: Self.flatCarry(of: layer, frame: frame))
        var shot = ModelRenderer.Shot(region: seen.part, box: frame, pixelSize: seen.pixels,
                                      pose: pose, view: view, light: document.light ?? .standard, screens: [:])
        shot.border = seen.border
        let drawn = ModelRenderer.shared.drawSolid(layer: layer.id, stamp: stamp, shot: shot) {
            Self.buildSolid(flat, extrusion: extrusion, boxInPoints: boxInPoints, stamp: stamp, store: store)
        }
        return drawn.map { (Self.placedInRegion($0, seen: seen, region: region), room) }
    }

    /// The layer as an extruded solid is built from: its content in its own
    /// box, nothing turned, faded, shadowed or timed (only its corner
    /// rounding, which is part of its outline, comes along), and a stamp of
    /// everything the solid depends on.
    static func flatSolid(_ extrusion: Extrusion, layer: Layer, boxInPoints: CGSize,
                          contentScale: CGFloat) -> (Layer, Int) {
        var flat = Layer(name: layer.name, content: layer.content,
                         frame: CGRect(origin: .zero, size: boxInPoints))
        flat.crop = layer.crop.map { contentScale == 1 ? $0 : $0.magnified(by: 1 / contentScale) }
        flat.style.cornerRadius = contentScale == 1 ? layer.style.cornerRadius
            : layer.style.magnified(by: 1 / contentScale).cornerRadius
        var hasher = Hasher()
        hasher.combine(flat.content)
        hasher.combine(flat.crop.map { [$0.minX, $0.minY, $0.width, $0.height].map { ($0 * 100).rounded() } })
        hasher.combine(flat.style.cornerRadius)
        hasher.combine((boxInPoints.width * 100).rounded())
        hasher.combine((boxInPoints.height * 100).rounded())
        hasher.combine(extrusion)
        return (flat, hasher.finalize())
    }

    /// The solid `flat` extrudes into: drawn flat once and traced.
    static func buildSolid(_ flat: Layer, extrusion: Extrusion, boxInPoints: CGSize, stamp: Int,
                           store: ImageStore) -> SolidShape? {
        let scale = SolidShape.traceScale(for: boxInPoints)
        let alone = PhotonzDocument(canvasSize: boxInPoints, layers: [flat])
        guard let picture = flatRenderer.render(alone, store: store, scale: scale) else { return nil }
        return SolidShape.make(for: flat, picture: picture, size: boxInPoints, extrusion: extrusion, stamp: stamp)
    }

    private func vectorImage(_ art: VectorArt, ref: ImageRef, layer: Layer,
                             contentScale: CGFloat) -> CIImage? {
        var whole = layer.frame.size
        if let crop = layer.crop, crop.width > 0, crop.height > 0 {
            whole.width *= ref.pixelSize.width * contentScale / crop.width
            whole.height *= ref.pixelSize.height * contentScale / crop.height
        }
        if let window = layer.zoomWindow, window.width > 0, window.height > 0 {
            whole.width /= window.width
            whole.height /= window.height
        }
        guard let size = VectorArt.drawingSize(for: whole) else { return nil }
        return raster(for: .image(ref), size: CGSize(width: size.width, height: size.height),
                      variant: "vector") {
            art.drawn(width: size.width, height: size.height)
        }
    }

    /// A frame's surface gradient, sized to its own box, drawn at most
    /// `surfaceRasterCap` across and stretched back up. Nil for a flat paint,
    /// which has a cheaper way to be a color.
    private func surface(_ paint: Paint, size: CGSize) -> CIImage? {
        guard paint.isGradient, size.width >= 1, size.height >= 1 else { return nil }
        let shrink = min(1, Self.surfaceRasterCap / max(size.width, size.height))
        let rasterSize = CGSize(width: max((size.width * shrink).rounded(), 1),
                                height: max((size.height * shrink).rounded(), 1))
        let key = SurfaceKey(paint: paint,
                             pixelWidth: Int(rasterSize.width), pixelHeight: Int(rasterSize.height))
        cacheLock.lock()
        if let hit = surfaceCache[key] {
            cacheLock.unlock()
            return stretched(hit, to: size)
        }
        cacheLock.unlock()
        // Draw outside the lock — it's the expensive part.
        guard let cg = GradientPainter.image(paint, size: rasterSize) else { return nil }
        let image = CIImage(cgImage: cg)
        cacheLock.lock()
        if surfaceCache[key] == nil {
            surfaceCache[key] = image
            surfaceOrder.append(key)
            if surfaceOrder.count > Self.cacheCapacity {
                surfaceCache[surfaceOrder.removeFirst()] = nil
            }
        }
        cacheLock.unlock()
        return stretched(image, to: size)
    }

    /// Whether a photo drawn at `sx` by `sy` of its pixels, where it plays, is
    /// shrunk by averaging (`areaShrunk`): smaller than its own size one way,
    /// and no bigger the other.
    static func shrinksByArea(_ sx: CGFloat, _ sy: CGFloat) -> Bool {
        sx > 0 && sy > 0 && max(sx, sy) <= 1 + 1e-9 && min(sx, sy) < 1 - 1e-6
    }

    /// A photo shrunk where it plays: each pixel of the frame is the average
    /// of exactly the part of the picture it covers, drawn straight onto the
    /// pixels the frame is made of. `image` is the picture in its own pixels,
    /// a point `x` of it lands on `x * scale + offset`, and nothing outside
    /// `clip` (in the picture's pixels) is drawn, its edge falling on a part
    /// of a pixel as cleanly as anything inside it.
    ///
    /// Why this and nothing simpler. The plain resampler reads each pixel of
    /// the frame off the four nearest of the picture's, so a picture drawn at
    /// about half its pixels (a Retina screenshot on a 1080p video) put an
    /// edge only where those fell. On a still nobody can tell; on a slow push
    /// in an edge sat still for a frame and then jumped most of a pixel (the
    /// user, 2026-12-01: "totally jittery as if it wasn't antialiasing the
    /// motion"). Softening by half a frame pixel before the plain shrink
    /// glided, and kept only 0.69 of the still's edge strength on small type
    /// (the user, 2026-12-02: "smoother, but also more blurry, REALLY
    /// blurry"). An average over each pixel's own footprint is the one shrink
    /// that moves an edge exactly as far as the picture moves at any part of
    /// a pixel, and it is the sharpest that does: 0.92 of the still's edge
    /// strength at that size. It has to land on the frame's own pixels: Core
    /// Image draws a kernel's picture on whole pixels and resamples any part
    /// of a pixel it is moved after, which cost a fifth of the sharpness
    /// back (`ZoomGlideTests`). Core Image's Lanczos and bicubic scalers were
    /// measured too: small type flickered 7% to 11% a frame on them.
    ///
    /// Nil where the device cannot run the kernel; the caller then softens
    /// and shrinks the old way (`softenedToShrink`).
    static func areaShrunk(_ image: CIImage, sx: CGFloat, sy: CGFloat, offset: CGPoint, clip: CGRect) -> CIImage? {
        guard let kernel = areaShrinkKernel, sx > 0, sy > 0, !clip.isNull, !clip.isInfinite,
              clip.width > 0, clip.height > 0 else { return nil }
        // Out to whole pixels, past a millionth of one only: a box that
        // starts on a whole pixel keeps its corner there.
        let minX = (clip.minX * sx + offset.x + 1e-6).rounded(.down)
        let minY = (clip.minY * sy + offset.y + 1e-6).rounded(.down)
        let maxX = (clip.maxX * sx + offset.x - 1e-6).rounded(.up)
        let maxY = (clip.maxY * sy + offset.y - 1e-6).rounded(.up)
        let extent = CGRect(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY))
        let source = image.clampedToExtent()
        return kernel.apply(extent: extent, roiCallback: { _, rect in
            let read = CGRect(x: (rect.minX - offset.x) / sx, y: (rect.minY - offset.y) / sy,
                              width: rect.width / sx, height: rect.height / sy).intersection(clip)
            return read.isNull ? CGRect(x: clip.minX, y: clip.minY, width: 1, height: 1)
                : read.insetBy(dx: -1, dy: -1).integral
        }, arguments: [source, CIVector(x: sx, y: sy, z: offset.x, w: offset.y),
                       CIVector(x: clip.minX, y: clip.minY, z: clip.maxX, w: clip.maxY)])
    }

    /// The kernel behind `areaShrunk`, built once from its Metal source; nil
    /// where Core Image cannot build it (a device without dynamic libraries).
    static let areaShrinkKernel: CIKernel? = {
        guard MTLCreateSystemDefaultDevice()?.supportsDynamicLibraries == true else { return nil }
        let source = """
        #include <CoreImage/CoreImage.h>
        using namespace metal;
        // map: scale x, scale y, offset x, offset y (a picture point p lands
        // on p * scale + offset). clip: min x, min y, max x, max y of the
        // picture that is drawn, in its own pixels.
        [[stitchable]] float4 photonzAreaShrink(coreimage::sampler src, float4 map, float4 clip,
                                                coreimage::destination dest) {
            float2 at = dest.coord();
            float2 scale = map.xy, offset = map.zw;
            float2 lo = (at - 0.5 - offset) / scale, hi = (at + 0.5 - offset) / scale;
            float area = (hi.x - lo.x) * (hi.y - lo.y);
            float2 from = max(lo, clip.xy), to = min(hi, clip.zw);
            if (to.x <= from.x || to.y <= from.y || area <= 0) { return float4(0); }
            int x0 = int(floor(from.x)), x1 = int(ceil(to.x));
            int y0 = int(floor(from.y)), y1 = int(ceil(to.y));
            float4 sum = float4(0);
            for (int y = y0; y < y1; y++) {
                float wy = min(float(y + 1), to.y) - max(float(y), from.y);
                float4 row = float4(0);
                for (int x = x0; x < x1; x++) {
                    float wx = min(float(x + 1), to.x) - max(float(x), from.x);
                    row += wx * src.sample(src.transform(float2(float(x) + 0.5, float(y) + 0.5)));
                }
                sum += wy * row;
            }
            return sum / area;
        }
        """
        return (try? CIKernel.kernels(withMetalString: source))?.first
    }()

    /// The part of a pixel `point` sits past a whole one, each way: nought
    /// where it is within a ten thousandth of one, the way the placement
    /// below snaps.
    static func partOfAPixel(_ point: CGPoint) -> CGPoint {
        func part(_ v: CGFloat) -> CGFloat {
            let f = v - v.rounded(.down)
            return f < 1e-4 || f > 1 - 1e-4 ? 0 : f
        }
        return CGPoint(x: part(point.x), y: part(point.y))
    }

    /// How soft a photo shrunk by `sx` by `sy` is made before it is shrunk
    /// the plain way, in pixels of the frame it lands in, where `areaShrunk`
    /// cannot run: none at its own size or bigger, half a pixel at seven
    /// eighths of its size or smaller, and in between in step.
    static func shrinkSoftness(_ sx: CGFloat, _ sy: CGFloat) -> CGFloat {
        let shrink = min(sx, sy)
        guard shrink > 0, shrink < 1 else { return 0 }
        return 0.5 * min(1, 8 * (1 - shrink))
    }

    /// `image` softened by `shrinkSoftness` and shrunk by `sx` by `sy` with
    /// the plain resampler: what a device that cannot run `areaShrunk` gets.
    /// It glides, a little soft. Clamp the image first where its edge has to
    /// stay hard.
    static func softenedToShrink(_ image: CIImage, sx: CGFloat, sy: CGFloat) -> CIImage {
        let soft = shrinkSoftness(sx, sy)
        let scaled = CGAffineTransform(scaleX: sx, y: sy)
        guard soft > 0 else { return image.transformed(by: scaled) }
        return image.applyingGaussianBlur(sigma: Double(soft / min(sx, sy))).transformed(by: scaled)
    }

    private func stretched(_ image: CIImage, to size: CGSize) -> CIImage {
        let extent = image.extent
        guard extent.width > 0, extent.height > 0 else { return image }
        return image.transformed(by: CGAffineTransform(scaleX: size.width / extent.width,
                                                       y: size.height / extent.height))
    }

    public func render(_ document: PhotonzDocument, store: ImageStore) -> CGImage? {
        RoomyStack.run(for: document) {
            renderWithRoom(document, store: store)
        }
    }

    /// `render`, once it has room for the document's groups (`RoomyStack`).
    private func renderWithRoom(_ document: PhotonzDocument, store: ImageStore) -> CGImage? {
        guard let output = compositeImage(document, store: store) else { return nil }
        return context.createCGImage(output, from: output.extent)
    }

    /// The same picture written in `colorSpace` rather than sRGB, so a
    /// picture shot in Display P3 keeps the colours sRGB cannot hold: the mix
    /// itself is in extended sRGB, which holds them, and only the writing out
    /// would clip them. Anything but an RGB space writes sRGB.
    public func render(_ document: PhotonzDocument, store: ImageStore, colorSpace: CGColorSpace) -> CGImage? {
        RoomyStack.run(for: document) {
            renderWithRoom(document, store: store, colorSpace: colorSpace)
        }
    }

    /// `render`, once it has room for the document's groups (`RoomyStack`).
    private func renderWithRoom(_ document: PhotonzDocument, store: ImageStore, colorSpace: CGColorSpace) -> CGImage? {
        guard let output = compositeImage(document, store: store) else { return nil }
        guard colorSpace.model == .rgb else { return context.createCGImage(output, from: output.extent) }
        return context.createCGImage(output, from: output.extent, format: .RGBA8, colorSpace: colorSpace)
    }

    // MARK: - Incremental rendering

    /// Interactive frames accumulate in a persistent bitmap so a re-render
    /// after an edit only pays for the dirty region (RenderDiff) plus one
    /// buffer→CGImage copy — a full-canvas GPU pass + readback costs more
    /// than the entire 16ms budget at 12MP. Guarded by `interactiveLock`;
    /// only `renderInteractive` touches this state.
    private var lastDocument: PhotonzDocument?
    private var lastFrame: CGImage?
    /// Which bitmap each picture layer of `lastDocument` was drawn with, nil
    /// for one that had none in the store yet. A clip's frame lands in the
    /// store under the reference the document ALREADY points at, so the
    /// document does not change when it arrives and `RenderDiff` alone would
    /// hand back the empty frame drawn before it (`MovieFramesInHand.swift`).
    private var lastPictures: [UUID: ObjectIdentifier?] = [:]
    /// The magnification `lastFrame` was composited at.
    private var lastContentScale: CGFloat = 1
    /// Whether `lastFrame` was drawn for a moving hand.
    private var lastInPassing = false
    /// Whether the last frame was drawn with the playhead moving.
    private var lastMoving = false
    /// Where `lastFrame` was mixed. A frame mixed the other way cannot be
    /// patched, or a canvas open when the switch flips shows both at once.
    private var lastCompositing: CompositingSpace?
    /// The colours `lastFrame` is written in. A frame in other colours cannot
    /// be patched or handed back.
    private var lastColorSpace: CGColorSpace?
    private var frameBuffer: UnsafeMutableRawPointer?
    private var frameBufferCapacity = 0
    /// Whether `frameBuffer` holds `lastFrame`, so a patch can be drawn over
    /// it. Not after a picture drawn onto a surface.
    private var bufferHoldsLastFrame = false
    /// The surface `lastFrame` was drawn on, when it was.
    private var lastSurface: IOSurfaceRef?
    /// The surfaces a video's pictures are drawn on, a few reused in turn.
    private var surfacePool: CVPixelBufferPool?
    private var surfacePoolSize = (width: 0, height: 0)
    private var frameSize = (width: 0, height: 0)
    private let interactiveLock = NSLock()
    private static let srgb = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    /// Past this share of the canvas, patching loses to a plain full render.
    private static let fullRenderAreaShare = 0.6

    deinit {
        frameBuffer?.deallocate()
    }

    /// The bytes the interactive frame buffer holds.
    var frameBufferBytes: Int {
        interactiveLock.lock()
        defer { interactiveLock.unlock() }
        return frameBuffer == nil ? 0 : frameBufferCapacity
    }

    /// Gives back the frame buffer, the last frame and every cache. For a
    /// window that has closed, or memory running short: the next render
    /// simply builds what it needs again.
    public func letGo() {
        interactiveLock.lock()
        frameBuffer?.deallocate()
        frameBuffer = nil
        frameBufferCapacity = 0
        frameSize = (0, 0)
        lastDocument = nil
        lastFrame = nil
        lastSurface = nil
        bufferHoldsLastFrame = false
        surfacePool = nil
        surfacePoolSize = (0, 0)
        lastColorSpace = nil
        lastCompositing = nil
        interactiveLock.unlock()
        cacheLock.lock()
        surfaceCache.removeAll()
        surfaceOrder.removeAll()
        ringCache.removeAll()
        ringOrder.removeAll()
        maskCache.removeAll()
        maskOrder.removeAll()
        maskPixels = 0
        followCache.removeAll()
        rasterCache.removeAll()
        rasterOrder.removeAll()
        passingCache.removeAll()
        passingOrder.removeAll()
        passingBytes = 0
        piecesCache.removeAll()
        piecesOrder.removeAll()
        weightStepCache.removeAll()
        weightStepOrder.removeAll()
        weightStepBytes = 0
        reachCache.removeAll()
        reachOrder.removeAll()
        wrapCache.removeAll()
        wrapOrder.removeAll()
        cacheLock.unlock()
    }

    /// Lets go of what Core Image keeps between renders in the contexts every
    /// renderer shares. For memory running short.
    public static func clearSharedCaches() {
        lightContext.clearCaches()
        webContext.clearCaches()
        stillWebContext.clearCaches()
        PaintRasterCache.shared.letGo()
        RealLightMemo.shared.letGo()
    }

    /// Latest-wins re-render for the editing session. Same output as
    /// `render(_:store:)`; unchanged documents return the previous frame
    /// object, small edits patch only their dirty region.
    ///
    /// `contentScale` is how much `document` was magnified by before it got
    /// here (`PhotonzDocument.magnified(by:)`): below one for a recording the
    /// canvas composites at the size it is shown (`CompositeScale`). Every
    /// rasterizer that lays something out in a box (words, shapes, paths,
    /// measurements) needs it to find the box in document points again. Left
    /// at one on a shrunk document, a 223pt title was set inside a box a
    /// quarter of its size and drew nothing at all.
    ///
    /// `colorSpace` is the space the frame is written in, sRGB when nil. Pass
    /// the window's own (`NSWindow.colorSpace`): a frame in any other space is
    /// matched to the screen on the main thread as it goes up, about 8ms for a
    /// recording-sized frame on every step of the playhead, while one already
    /// in the window's colours goes up as it is. Core Image does the matching
    /// here instead, on the GPU, as part of the draw.
    public func renderInteractive(_ document: PhotonzDocument, store: ImageStore,
                                  contentScale: CGFloat = 1,
                                  colorSpace: CGColorSpace? = nil,
                                  inPassing: Bool = false, moving: Bool = false) -> CGImage? {
        renderInteractiveFrame(document, store: store, contentScale: contentScale,
                               colorSpace: colorSpace, inPassing: inPassing, moving: moving)?.image
    }

    /// One picture for the canvas, and the GPU surface it is on when it was
    /// drawn onto one.
    ///
    /// Unchecked: a surface is not Sendable. It is written once, inside
    /// `renderInteractiveFrame`, before anything else can see it, and only
    /// shown after.
    public struct InteractiveFrame: @unchecked Sendable {
        public let image: CGImage
        public let surface: IOSurfaceRef?
    }

    /// `renderInteractive`, with the surface the picture is on.
    ///
    /// A video's whole picture is drawn onto a GPU surface (one of a few
    /// reused in turn) and its picture made of the surface, so it is never
    /// read back off the GPU nor copied: the canvas shows the surface itself
    /// while a video plays or a hand moves the playhead. Read back into the
    /// bitmap and copied out of it, that was about two milliseconds of every
    /// picture of the 6 minute reference edit a scrubbing hand waited for
    /// (`a-long-edit-with-transitions-plays-scrubs-and-ed`, pass 17). A small
    /// change straight after (a title nudged on a paused video) draws the
    /// whole picture into the bitmap once, and is patched from then on, as a
    /// still picture always is.
    ///
    /// `inPassing` is a hand moving the playhead: every frame of a recording
    /// is then enlarged to its box the plain way, as a frame read in passing
    /// is (`MovieSweep.isReadInPassing`), the sharp one still in hand from
    /// where it rested included. That one, enlarged with the better
    /// resampler, took 7 to 9 ms a picture, so the first three to five
    /// pictures of every hunt on the 6 minute reference edit missed their
    /// refresh (`scrubbing-a-long-edit-never-trails-the-pointer-b`, pass 8).
    /// The same moment asked for again without it, once the hand holds
    /// still, is drawn again rather than handed back.
    ///
    /// `moving` is the playhead moving, playing or under a hand: a scene lit
    /// by a real light is traced more cheaply then (`realLightQuality`), and
    /// the same moment asked for again stopped is drawn again at the canvas's
    /// look rather than handed back.
    public func renderInteractiveFrame(_ document: PhotonzDocument, store: ImageStore,
                                       contentScale: CGFloat = 1,
                                       colorSpace: CGColorSpace? = nil,
                                       inPassing: Bool = false,
                                       moving: Bool = false) -> InteractiveFrame? {
        RoomyStack.run(for: document) {
            renderInteractiveFrameWithRoom(document, store: store, contentScale: contentScale,
                                           colorSpace: colorSpace, inPassing: inPassing, moving: moving)
        }
    }

    /// `renderInteractiveFrame`, once it has room for the document's groups (`RoomyStack`).
    private func renderInteractiveFrameWithRoom(_ document: PhotonzDocument, store: ImageStore,
                                                contentScale: CGFloat, colorSpace: CGColorSpace?,
                                                inPassing: Bool, moving: Bool) -> InteractiveFrame? {
        let width = Int(document.canvasSize.width.rounded())
        let height = Int(document.canvasSize.height.rounded())
        guard width >= 1, height >= 1 else { return nil }
        let contentScale = contentScale > 0 && contentScale.isFinite ? contentScale : 1

        interactiveLock.lock()
        defer { interactiveLock.unlock() }
        // A canvas frame lit by a real light holds the graphics chip's
        // finished frames back for the whole of it, not only its trace: its
        // lens, smear and drawing onto the surface waited behind a finished
        // frame's passes too, about a second (`RealLightMemo.canvasTracing`).
        let litCanvas = document.light?.isTraced == true && !finishesRealLight
        if litCanvas { RealLightMemo.shared.canvasTracing(true) }
        defer { if litCanvas { RealLightMemo.shared.canvasTracing(false) } }

        let pictures = Self.pictures(in: document, store: store)
        let space = compositing
        // Four bytes a pixel holds red, green and blue, and nothing else.
        let colors = colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? Self.srgb
        defer {
            lastPictures = pictures; lastContentScale = contentScale; lastCompositing = space
            lastColorSpace = colors; lastInPassing = inPassing; lastMoving = moving
        }
        // A picture that arrived, went, or was read again at another size
        // since the last frame changes pixels the document says nothing
        // about, so the whole canvas is drawn again. So does a new scale.
        if let lastDocument, let lastFrame,
           frameSize == (width, height), pictures == lastPictures,
           contentScale == lastContentScale, space == lastCompositing, colors == lastColorSpace,
           inPassing == lastInPassing, moving == lastMoving || document.light?.isTraced != true {
            switch RenderDiff.dirtyRegion(from: lastDocument, to: document) {
            case .none:
                return InteractiveFrame(image: lastFrame, surface: lastSurface)
            case .rect(let dirty)
                where Double(dirty.width * dirty.height)
                    < Self.fullRenderAreaShare * Double(width * height):
                // After a picture on a surface the bitmap is out of date: the
                // whole picture goes into it once, to patch from.
                return renderLocked(document, store: store, region: bufferHoldsLastFrame ? dirty : nil,
                                    width: width, height: height, contentScale: contentScale,
                                    colorSpace: colors, inPassing: inPassing, moving: moving)
                    .map { InteractiveFrame(image: $0, surface: nil) }
            default:
                break
            }
        }
        if drawsMovingPicturesOnASurface, document.hasTime,
           let frame = renderOnASurface(document, store: store, width: width, height: height,
                                        contentScale: contentScale, colorSpace: colors, inPassing: inPassing,
                                        moving: moving) {
            return frame
        }
        return renderLocked(document, store: store, region: nil,
                            width: width, height: height, contentScale: contentScale,
                            colorSpace: colors, inPassing: inPassing, moving: moving)
            .map { InteractiveFrame(image: $0, surface: nil) }
    }

    /// Sets out and keeps the words `document` shows, and draws nothing:
    /// what the editor does for each title of a video once it is open, at
    /// the moments a reveal is part way in and at rest
    /// (`PhotonzDocument.momentsToDrawWordsAhead`), so the first picture a
    /// hand dragging the playhead asks for there finds them kept. Words are
    /// set out while a picture's recipe is built, before anything is drawn:
    /// the first time a drag crossed the letter-by-letter title at 2:44 of
    /// the 6 minute reference edit, that was 9 ms inside one refresh's
    /// picture, which was three refreshes behind the hand
    /// (`scrubbing-a-long-edit-never-trails-the-pointer-b`, pass 5).
    ///
    /// The picture is then drawn once, onto a surface of its own that is
    /// never shown, in the colours the canvas shows it in. Setting the words
    /// out was only half of it: the first picture of that title still spent
    /// 4.6 ms, and once 57 ms, while Core Image planned a recipe it had never
    /// seen, and read up to eight refreshes behind (pass 6). Frames of a
    /// recording not read yet are stood in for at the size a frame read in
    /// passing has (`standInsForFramesNotRead`), so the recipe planned is the
    /// one a dragging hand's picture has; the store is left as it was.
    ///
    /// Safe beside a picture being drawn: everything it keeps is kept under
    /// the same lock the drawing uses, and its surface is not one of the
    /// pictures' own.
    public func drawWordsAhead(_ document: PhotonzDocument, store: ImageStore, contentScale: CGFloat = 1,
                               colorSpace: CGColorSpace? = nil) {
        RoomyStack.run(for: document) {
            drawWordsAheadWithRoom(document, store: store, contentScale: contentScale, colorSpace: colorSpace)
        }
    }

    /// `drawWordsAhead`, once it has room for the document's groups (`RoomyStack`).
    private func drawWordsAheadWithRoom(_ document: PhotonzDocument, store: ImageStore, contentScale: CGFloat,
                                        colorSpace: CGColorSpace?) {
        let contentScale = contentScale > 0 && contentScale.isFinite ? contentScale : 1
        let (standing, _) = Self.standInsForFramesNotRead(in: document, store: store)
        guard let output = compositeImage(document, store: standing, contentScale: contentScale) else { return }
        let width = Int(document.canvasSize.width.rounded())
        let height = Int(document.canvasSize.height.rounded())
        guard width >= 1, height >= 1 else { return }
        let colors = colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? Self.srgb
        let attributes: [String: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]
        var made: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA,
                                  attributes as CFDictionary, &made) == kCVReturnSuccess,
              let buffer = made else { return }
        CVBufferSetAttachment(buffer, kCVImageBufferCGColorSpaceKey, colors, .shouldPropagate)
        let destination = CIRenderDestination(pixelBuffer: buffer)
        destination.colorSpace = colors
        let canvas = CGRect(x: 0, y: 0, width: width, height: height)
        guard let task = try? context.startTask(toRender: output.cropped(to: canvas), from: canvas,
                                                to: destination, at: .zero),
              (try? task.waitUntilCompleted()) != nil else { return }
        cacheLock.lock()
        momentsDrawnAhead += 1
        cacheLock.unlock()
    }

    /// Test hook: how many moments `drawWordsAhead` has drawn.
    private(set) var momentsDrawnAhead = 0

    /// `store`, as a copy, with a plain picture standing for every frame of a
    /// recording `document` shows that it does not hold, each the size a
    /// frame read in passing is (`MovieSweep.roughSize`), and the frames
    /// stood in for. `store` itself is left as it was.
    static func standInsForFramesNotRead(in document: PhotonzDocument,
                                         store: ImageStore) -> (ImageStore, [ImageRef]) {
        var missing: [(ImageRef, CGSize)] = []
        var seen = Set<UUID>()
        for layer in document.allLayers where layer.isVisible {
            guard let movie = layer.movie, case .image(let ref) = layer.content,
                  seen.insert(ref.id).inserted, store.image(for: ref) == nil else { continue }
            missing.append((ref, MovieSweep.roughSize(for: movie.pixelSize)))
        }
        guard !missing.isEmpty else { return (store, []) }
        let copy = store.snapshot()
        var pictures: [String: CGImage] = [:]
        for (ref, size) in missing {
            let width = max(1, Int(size.width.rounded())), height = max(1, Int(size.height.rounded()))
            let key = "\(width)x\(height)"
            if pictures[key] == nil {
                let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                        bytesPerRow: 0, space: srgb,
                                        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                            | CGBitmapInfo.byteOrder32Little.rawValue)
                context?.setFillColor(gray: 0.5, alpha: 1)
                context?.fill(CGRect(x: 0, y: 0, width: width, height: height))
                pictures[key] = context?.makeImage()
            }
            if let picture = pictures[key] { copy.register(picture, as: ref) }
        }
        return (copy, missing.map(\.0))
    }

    /// The whole composite drawn onto the next free surface, with a picture
    /// made of it. Nil when no surface could be had, and the bitmap is used.
    /// Must hold `interactiveLock`.
    private func renderOnASurface(_ document: PhotonzDocument, store: ImageStore,
                                  width: Int, height: Int, contentScale: CGFloat,
                                  colorSpace: CGColorSpace, inPassing: Bool = false,
                                  moving: Bool = false) -> InteractiveFrame? {
        guard let buffer = nextSurface(width: width, height: height) else { return nil }
        guard let output = compositeImage(document, store: store, contentScale: contentScale,
                                          inPassing: inPassing, moving: moving) else { return nil }
        // The picture made of the surface, and the canvas showing it, both
        // read the colours it is in from here.
        CVBufferSetAttachment(buffer, kCVImageBufferCGColorSpaceKey, colorSpace, .shouldPropagate)
        let destination = CIRenderDestination(pixelBuffer: buffer)
        destination.colorSpace = colorSpace
        let canvas = CGRect(x: 0, y: 0, width: width, height: height)
        guard let task = try? context.startTask(toRender: output.cropped(to: canvas), from: canvas,
                                                to: destination, at: .zero),
              (try? task.waitUntilCompleted()) != nil
        else { return nil }
        var made: CGImage?
        VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &made)
        guard let picture = made else { return nil }
        let surface = CVPixelBufferGetIOSurface(buffer)?.takeUnretainedValue()
        if let surface, let colours = colorSpace.copyPropertyList() {
            IOSurfaceSetValue(surface, kIOSurfaceColorSpace, colours)
        }
        frameSize = (width, height)
        lastDocument = document
        lastFrame = picture
        lastSurface = surface
        bufferHoldsLastFrame = false
        return InteractiveFrame(image: picture, surface: surface)
    }

    /// A surface `width` by `height` to draw on: one not still held by a
    /// picture or shown on screen, from a few kept for the purpose.
    private func nextSurface(width: Int, height: Int) -> CVPixelBuffer? {
        if surfacePool == nil || surfacePoolSize != (width, height) {
            let buffers: [String: Any] = [
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
                kCVPixelBufferMetalCompatibilityKey as String: true,
            ]
            let pool: [String: Any] = [kCVPixelBufferPoolMinimumBufferCountKey as String: 3]
            var made: CVPixelBufferPool?
            guard CVPixelBufferPoolCreate(nil, pool as CFDictionary, buffers as CFDictionary, &made)
                    == kCVReturnSuccess, let made else { return nil }
            surfacePool = made
            surfacePoolSize = (width, height)
        }
        guard let surfacePool else { return nil }
        // The pool hands out only a surface nothing uses: it counts a
        // surface's users the way the screen does while one is up
        // (`IOSurfaceIsInUse` is true of every surface it has handed out),
        // so the one on screen is never drawn on again under it.
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, surfacePool, &buffer) == kCVReturnSuccess else { return nil }
        return buffer
    }
    /// Which bitmap every visible picture layer would be drawn with right now.
    private static func pictures(in document: PhotonzDocument,
                                 store: ImageStore) -> [UUID: ObjectIdentifier?] {
        var found: [UUID: ObjectIdentifier?] = [:]
        for layer in document.allLayers where layer.isVisible {
            guard case .image(let ref) = layer.content else { continue }
            found[ref.id] = store.image(for: ref).map { ObjectIdentifier($0) }
        }
        return found
    }

    /// Renders `region` (or everything) of the composite into the persistent
    /// buffer and snapshots it as a CGImage. Must hold `interactiveLock`.
    private func renderLocked(_ document: PhotonzDocument, store: ImageStore,
                              region: CGRect?, width: Int, height: Int,
                              contentScale: CGFloat, colorSpace: CGColorSpace,
                              inPassing: Bool = false, moving: Bool = false) -> CGImage? {
        guard let output = compositeImage(document, store: store, contentScale: contentScale,
                                          inPassing: inPassing, moving: moving) else { return nil }
        let rowBytes = width * 4
        if frameBufferCapacity < rowBytes * height {
            frameBuffer?.deallocate()
            frameBuffer = UnsafeMutableRawPointer.allocate(byteCount: rowBytes * height,
                                                           alignment: 16)
            frameBufferCapacity = rowBytes * height
        }
        guard let buffer = frameBuffer else { return nil }
        frameSize = (width, height)

        let canvas = CGRect(x: 0, y: 0, width: width, height: height)
        let dirty = (region?.intersection(canvas) ?? canvas).integral.intersection(canvas)
        guard !dirty.isNull, dirty.width >= 1, dirty.height >= 1 else {
            lastDocument = document
            return lastFrame
        }
        // CI is bottom-left; rows land top-down starting at the patch's
        // top-left corner in the (top-left-origin) buffer.
        let ciBounds = CGRect(x: dirty.minX, y: CGFloat(height) - dirty.maxY,
                              width: dirty.width, height: dirty.height)
        let offset = Int(dirty.minY) * rowBytes + Int(dirty.minX) * 4
        context.render(output, toBitmap: buffer + offset, rowBytes: rowBytes,
                       bounds: ciBounds, format: .RGBA8, colorSpace: colorSpace)

        // Snapshot with an explicit copy: the buffer mutates on the next
        // frame while delivered CGImages may stay alive (preview holds).
        let data = Data(bytes: buffer, count: rowBytes * height)
        guard let provider = CGDataProvider(data: data as CFData),
              let frame = CGImage(width: width, height: height,
                                  bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: rowBytes, space: colorSpace,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil,
                                  shouldInterpolate: false, intent: .defaultIntent) else {
            lastDocument = nil
            lastFrame = nil
            lastSurface = nil
            bufferHoldsLastFrame = false
            return nil
        }
        lastDocument = document
        lastFrame = frame
        lastSurface = nil
        bufferHoldsLastFrame = true
        return frame
    }

    /// The composite at an integer-or-not scale factor (2 = retina export).
    ///
    /// Exporting at 2x asks for a bigger picture, and a bigger picture is only
    /// worth having if it is a SHARPER one. So the whole document is drawn at
    /// the export's resolution — the same crisp path a zoomed-in canvas takes
    /// (`renderTile`) — rather than finished at document size and enlarged
    /// afterwards: the words in a label, a measurement's number, an arrow's
    /// caption and every border are laid out in export pixels and come out
    /// with hard edges. A photo has no more detail to give, so it is blown up,
    /// exactly the way the canvas blows it up.
    public func render(_ document: PhotonzDocument, store: ImageStore, scale: CGFloat) -> CGImage? {
        RoomyStack.run(for: document) {
            renderWithRoom(document, store: store, scale: scale)
        }
    }

    /// `render`, once it has room for the document's groups (`RoomyStack`).
    private func renderWithRoom(_ document: PhotonzDocument, store: ImageStore, scale: CGFloat) -> CGImage? {
        guard scale > 0, scale.isFinite else { return nil }
        guard scale != 1 else { return render(document, store: store) }
        // Whole output pixels: a canvas that does not land on one at this
        // scale still exports a whole number of them, and the flip the layers
        // are composited against has to agree with the frame that comes out.
        let extent = CGRect(x: 0, y: 0,
                            width: (document.canvasSize.width * scale).rounded(),
                            height: (document.canvasSize.height * scale).rounded())
        guard extent.width >= 1, extent.height >= 1 else { return nil }
        var magnified = document.magnified(by: scale)
        magnified.canvasSize = extent.size
        guard let output = compositeImage(magnified, store: store, contentScale: scale) else { return nil }
        return context.createCGImage(output.cropped(to: extent), from: extent)
    }

    /// One region of the composite at `scale`: the pixels `region` covers
    /// (output pixels, from the top left) of the picture
    /// `render(_:store:scale:)` makes, and only those drawn. Reading a line
    /// of type at twice the export's size needs a few hundred pixels round
    /// its letters, not the whole frame at that size. Nil for a region off
    /// the picture or of no size.
    public func render(_ document: PhotonzDocument, store: ImageStore, scale: CGFloat,
                       region: CGRect) -> CGImage? {
        RoomyStack.run(for: document) {
            renderWithRoom(document, store: store, scale: scale, region: region)
        }
    }

    /// `render`, once it has room for the document's groups (`RoomyStack`).
    private func renderWithRoom(_ document: PhotonzDocument, store: ImageStore, scale: CGFloat, region: CGRect) -> CGImage? {
        guard scale > 0, scale.isFinite else { return nil }
        let extent = CGRect(x: 0, y: 0,
                            width: (document.canvasSize.width * scale).rounded(),
                            height: (document.canvasSize.height * scale).rounded())
        let wanted = region.integral.intersection(extent)
        guard !wanted.isNull, wanted.width >= 1, wanted.height >= 1 else { return nil }
        let output: CIImage?
        if scale == 1 {
            output = compositeImage(document, store: store)
        } else {
            var magnified = document.magnified(by: scale)
            magnified.canvasSize = extent.size
            output = compositeImage(magnified, store: store, contentScale: scale)
        }
        guard let output else { return nil }
        // Core Image counts up from the bottom.
        let flipped = CGRect(x: wanted.minX, y: extent.height - wanted.maxY, width: wanted.width, height: wanted.height)
        return context.createCGImage(output.cropped(to: flipped), from: flipped)
    }

    /// The composite at `scale` drawn straight into `buffer`, over black and
    /// in sRGB: one frame of a video file, written where the encoder reads it.
    ///
    /// The same picture `render(_:store:scale:)` makes, laid on black the way
    /// a movie, which has no transparency, shows it: written with no alpha, so
    /// a see-through pixel keeps the colour it has over black and says it is
    /// solid, exactly what drawing the CGImage over a black fill made. Going through a CGImage
    /// read the whole frame back off the GPU and then drew it again on the CPU
    /// into the encoder's buffer, and on a Retina recording those two copies
    /// were a third of every exported frame (measured 2026-11-16); written
    /// here, it never leaves the GPU. A buffer a pixel off the picture's size
    /// (a movie's sides are rounded to even) gets the picture fitted to it.
    /// False where there is nothing to draw or the buffer will not take it.
    @discardableResult
    public func render(_ document: PhotonzDocument, store: ImageStore, scale: CGFloat,
                       into buffer: CVPixelBuffer) -> Bool {
        RoomyStack.run(for: document) {
            renderWithRoom(document, store: store, scale: scale, into: buffer)
        }
    }

    /// `render`, once it has room for the document's groups (`RoomyStack`).
    private func renderWithRoom(_ document: PhotonzDocument, store: ImageStore, scale: CGFloat,
                                into buffer: CVPixelBuffer) -> Bool {
        guard scale > 0, scale.isFinite else { return false }
        let extent = CGRect(x: 0, y: 0,
                            width: (document.canvasSize.width * scale).rounded(),
                            height: (document.canvasSize.height * scale).rounded())
        guard extent.width >= 1, extent.height >= 1 else { return false }
        let composite: CIImage?
        if scale == 1 {
            composite = compositeImage(document, store: store)
        } else {
            var magnified = document.magnified(by: scale)
            magnified.canvasSize = extent.size
            composite = compositeImage(magnified, store: store, contentScale: scale)?.cropped(to: extent)
        }
        let target = CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(buffer),
                            height: CVPixelBufferGetHeight(buffer))
        guard target.width >= 1, target.height >= 1 else { return false }
        var picture = composite ?? CIImage(color: .clear).cropped(to: extent)
        if target.size != extent.size {
            picture = picture.transformed(by: CGAffineTransform(
                scaleX: target.width / extent.width, y: target.height / extent.height))
        }
        let destination = CIRenderDestination(pixelBuffer: buffer)
        destination.colorSpace = Self.srgb
        destination.alphaMode = .none
        // A frame Core Image will not draw says so, rather than leaving the
        // buffer holding whatever it held and calling that the frame.
        guard let task = try? context.startTask(toRender: picture.cropped(to: target), to: destination),
              (try? task.waitUntilCompleted()) != nil
        else { return false }
        return true
    }

    /// A patch of the composite drawn at `scale` output pixels per document
    /// point, for a canvas that is zoomed in.
    ///
    /// The canvas normally shows one document-sized picture stretched over
    /// however many screen pixels the zoom asks for, which is why a label you
    /// placed goes soft past 100% while the one you are still typing stays
    /// sharp. A tile is the same picture with the pixels to spare: the words,
    /// the measure chips' boxes, the borders and the shadows are all drawn at
    /// the size they are about to be seen at, while the photo underneath is
    /// blown up exactly the way the canvas blows it up today.
    ///
    /// `region` is in document points and is clamped to the canvas; the tile
    /// comes back saying which region it actually covers, since it settles on
    /// whole pixels. `magnifyNearest` mirrors the canvas rule that past 2x the
    /// user is inspecting pixels and wants to see them squarely.
    /// `colorSpace` is the space it is written in, sRGB when nil: the window's
    /// own, as for `renderInteractive`, so it goes up without being matched to
    /// the screen on the main thread.
    public func renderTile(_ document: PhotonzDocument, store: ImageStore,
                           region: CGRect, scale: CGFloat,
                           magnifyNearest: Bool = false,
                           colorSpace: CGColorSpace? = nil) -> CrispTile? {
        RoomyStack.run(for: document) {
            renderTileWithRoom(document, store: store, region: region, scale: scale,
                               magnifyNearest: magnifyNearest, colorSpace: colorSpace)
        }
    }

    /// `renderTile`, once it has room for the document's groups (`RoomyStack`).
    private func renderTileWithRoom(_ document: PhotonzDocument, store: ImageStore, region: CGRect,
                                    scale: CGFloat, magnifyNearest: Bool, colorSpace: CGColorSpace?) -> CrispTile? {
        guard scale > 0, scale.isFinite else { return nil }
        let canvas = CGRect(origin: .zero, size: document.canvasSize)
        let wanted = region.standardized.intersection(canvas)
        guard !wanted.isNull, wanted.width >= 1, wanted.height >= 1 else { return nil }

        let magnified = document.magnified(by: scale)
        let magnifiedCanvas = CGRect(origin: .zero, size: magnified.canvasSize)
        let patch = wanted.magnified(by: scale).integral.intersection(magnifiedCanvas)
        guard !patch.isNull, patch.width >= 1, patch.height >= 1 else { return nil }

        // A solid too big to draw at these pixels is drawn round the patch
        // kept, not dropped (`seenPart`).
        guard let output = Self.$shownPart.withValue(patch, operation: {
            compositeImage(magnified, store: store, contentScale: scale, magnifyNearest: magnifyNearest)
        }) else { return nil }
        // Model space is top-left, Core Image's is bottom-left.
        let ciPatch = CGRect(x: patch.minX, y: magnified.canvasSize.height - patch.maxY,
                             width: patch.width, height: patch.height)
        let colors = colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? Self.srgb
        guard let image = context.createCGImage(output, from: ciPatch, format: .RGBA8,
                                                colorSpace: colors) else { return nil }
        return CrispTile(image: image, region: patch.magnified(by: 1 / scale), scale: scale)
    }

    /// The picture a shape is drawn into where its box is not a whole number
    /// of pixels, which is every frame of one that is growing: big enough for
    /// the box and no bigger, the box in its middle. Rounded to whole pixels
    /// and stretched back instead, its edges stepped by up to half a pixel.
    /// Nil where the box is whole already, and the drawing is as it was.
    private func wholePixels(holding points: CGSize, reaching pad: CGFloat, bake: CGFloat)
        -> (placing: PixelPlacing, name: String, room: (CGFloat) -> CGSize)? {
        let box = CGSize(width: (points.width + 2 * pad) * bake, height: (points.height + 2 * pad) * bake)
        guard box.width >= 0.01, box.height >= 0.01,
              abs(box.width - box.width.rounded()) > 1e-4 || abs(box.height - box.height.rounded()) > 1e-4
        else { return nil }
        let placing = PixelPlacing(box: box, corner: nil)
        return (placing, "|held:\(bake):\(box.width)x\(box.height)", { shown in
            CGSize(width: (CGFloat(placing.width) - box.width) / 2 * shown,
                   height: (CGFloat(placing.height) - box.height) / 2 * shown)
        })
    }

    /// How a raster drawn in document points is blown up into an output whose
    /// unit is bigger: squarely when the canvas would show it squarely (past
    /// 2x, where somebody is inspecting pixels), smoothly otherwise.
    private func magnified(_ image: CIImage, nearest: Bool, scale: CGFloat) -> CIImage {
        guard nearest, scale > 1 else { return image }
        return image.samplingNearest()
    }

    private func compositeImage(_ document: PhotonzDocument, store: ImageStore,
                                contentScale: CGFloat = 1,
                                magnifyNearest: Bool = false,
                                inPassing: Bool = false,
                                moving: Bool = false) -> CIImage? {
        let canvas = document.canvasSize
        guard canvas.width >= 1, canvas.height >= 1 else { return nil }
        let extent = CGRect(origin: .zero, size: canvas)

        // Captions over everything, wherever their row is listed
        // (`CaptionsDrawOnTop.swift`).
        // A document with anything turned in space, or a camera that has
        // moved, is seen through the camera; every other document never
        // reaches any of it and draws exactly as it did (`Space3D.swift`).
        // The scene light, where there is one and anything stands in depth
        // to throw a shadow from it (`SceneLighting`).
        // A light that dresses the set (window light, shimmer, bounce, haze)
        // or throws shafts lights a flat picture too (`SceneAmbience`,
        // `LightShafts`).
        // A real light is a different picture altogether: the pieces stood
        // up in a room and traced from the light (`DocumentRenderer+RealLight`).
        if let light = document.light, light.real != nil,
           var traced = realLightImage(document, light: light, store: store, contentScale: contentScale,
                                       magnifyNearest: magnifyNearest, inPassing: inPassing, moving: moving) {
            if let camera = document.camera, camera.bloom > 0 || camera.halation > 0 {
                traced = LensGlow.glow(over: traced.cropped(to: extent), extent: extent,
                                       bloom: camera.bloom, halation: camera.halation)
            }
            // A fast camera move smears the whole traced frame along the way
            // it went while the shutter was open (`PhotonzDocument.frameSmear`),
            // its edge held so the frame's own border is not smeared in.
            if let smear = document.camera?.frameSmear {
                let reach = ceil(smear.span) + 2
                traced = MotionSmearFilter.smeared(
                    traced.cropped(to: extent).clampedToExtent().cropped(to: extent.insetBy(dx: -reach, dy: -reach)),
                    by: smear, canvasHeight: extent.height)
            }
            return traced.cropped(to: extent)
        }
        let lighting = document.light.flatMap { light in
            !light.isTraced && (document.isSeenInSpace || light.isDressed)
                ? SceneLighting(light: light, unit: contentScale) : nil
        }
        var output = Self.$drawsPlacesMoving.withValue(moving) { compositeLayers(document.drawingOrder, origin: .zero,
                                     onto: CIImage(color: .clear).cropped(to: extent),
                                     underlay: nil, in: document, store: store, clip: extent,
                                     onDesignedSurface: false,
                                     contentScale: contentScale, magnifyNearest: magnifyNearest,
                                     projection: document.isSeenInSpace ? document.projection : nil,
                                     playing: document.isDrawnOverTime ? playing(document, inPassing: inPassing) : nil,
                                     lighting: lighting) }

        // Every piece down, the light throws their shadows over the picture,
        // each cut to the pieces it lands on.
        if let lighting, let thrown = lighting.shadows(tint: { sceneShadowTint($0, colorHex: $1, opacity: $2) }) {
            output = thrown.composited(over: output)
        }
        if let lighting, lighting.light.hasAmbience {
            output = lighting.ambience(over: output.cropped(to: extent), extent: extent)
        }
        // Shafts stream through the air in front of it all, cut by the
        // pieces (`LightShafts`).
        if let lighting, lighting.light.shafts > 0 {
            output = lighting.shafts(over: output.cropped(to: extent), extent: extent)
        }
        // Last, the lens: a glow round what is brightest in the finished
        // frame, shafts included (`LensGlow`). A camera without one never
        // reaches it and the frame is drawn exactly as before.
        if let camera = document.camera, camera.bloom > 0 || camera.halation > 0 {
            output = LensGlow.glow(over: output.cropped(to: extent), extent: extent,
                                   bloom: camera.bloom, halation: camera.halation)
        }
        // The canvas defines the document's bounds: layers hanging outside it
        // (e.g. after a canvas-size change) must not grow the rendered frame.
        return output.cropped(to: extent)
    }

    /// What a layer is part of, where the document is drawn at more than one
    /// moment.
    struct Playing {
        /// Something a key moves across the canvas, or something inside it.
        var slides = false
        /// Something a key shows at other sizes, or something inside it, or
        /// anything at all under a camera that moves.
        var grows = false
        /// A hand is moving the playhead: every frame of a recording is a
        /// scrub preview, enlarged the plain way (`renderInteractiveFrame`).
        var inPassing = false

        init(camera: SceneCamera?) {
            grows = camera.map { !($0.motions ?? []).isEmpty || $0.flight != nil || $0.depth != 0 } ?? false
        }

        /// What this is for `layer`, or for what is inside it.
        func into(_ layer: Layer) -> Playing {
            var inside = self
            for motion in layer.motions ?? [] where motion.isOn {
                switch motion.property {
                case .position: inside.slides = true
                case .scale, .textSize, .depth: inside.grows = true
                default: break
                }
            }
            return inside
        }
    }

    func playing(_ document: PhotonzDocument, inPassing: Bool) -> Playing {
        var playing = Playing(camera: document.camera)
        playing.inPassing = inPassing
        return playing
    }

    /// Draws a stack of layers (bottom-up) onto `base`.
    ///
    /// `origin` is where their coordinate space starts on the canvas: `.zero`
    /// for the document's own stack, the group's canvas origin for a group's
    /// children, since a child's frame is stored against its parent.
    /// `underlay` is what sits beneath `base` on the canvas while `base` is a
    /// group's private buffer, so a zoom callout inside a group still magnifies
    /// the real canvas instead of the transparency around its group.
    /// `onDesignedSurface` says whether a component or a screen with a painted
    /// background sits above these layers, which is what tells a label on a
    /// button apart from a caption over a screenshot (`Layer.drawnShadow`).
    ///
    /// `playing` is set where the document has time in it or moves, so a layer
    /// is put down on exactly the part of a pixel it belongs on rather than
    /// the nearest half of one: a still picture never shows the difference and
    /// a moving one jitters by it.
    ///
    /// `projection` is the camera these layers are seen through, nil where
    /// nothing in the document is seen in space. `inherited` is the move in
    /// space a group keeping its contents in space hands down, and `order`
    /// the order such a group draws them in: furthest first.
    func compositeLayers(_ layers: [Layer], origin: CGPoint, onto base: CIImage,
                                 underlay: CIImage?, in document: PhotonzDocument,
                                 store: ImageStore, clip: CGRect,
                                 onDesignedSurface: Bool,
                                 contentScale: CGFloat, magnifyNearest: Bool,
                                 projection: Projection3D? = nil, inherited: Affine3D? = nil,
                                 order: [Int]? = nil, playing: Playing?,
                                 lighting: SceneLighting? = nil) -> CIImage {
        var output = base
        for index in order ?? Array(layers.indices) {
            let layer = layers[index]
            guard layer.isVisible else { continue }
            // A layer being spent as the mask of the one above it is not in the
            // picture: it IS the shape of the picture, so it draws nothing of
            // its own (`LayerCompositing.swift`).
            if index + 1 < layers.count {
                let above = layers[index + 1]
                if above.isVisible, above.style.matte != nil { continue }
            }
            let frame = layer.frame.offsetBy(dx: origin.x, dy: origin.y)
            // A component's own styling is its own; what it HOLDS is inside it.
            let holdsInside = onDesignedSurface || layer.startsDesignedSurface

            // A group with no styling of its own is a container, not an object:
            // its children draw straight onto whatever is already there, so
            // grouping changes no pixels and a highlight inside a group still
            // multiplies with the canvas below it. Only a group that carries
            // styling composites into its own buffer first (`groupImage`).
            // A FRAME is never a pass-through: it has a surface to paint and an
            // edge to cut at, so it always draws as one object. Neither is a
            // group told to cut off what leaves it: there is no edge to cut at
            // until its children draw into a buffer of its own.
            // Nor is a group that has been TURNED: a turn is a thing done to
            // the whole card, so its contents have to be one picture before
            // the turn can take them, and passing them through one by one
            // would turn each piece about its own middle instead.
            //
            // A group told to keep its contents in space passes them through
            // as well, turned along with it and drawn furthest first, which is
            // what makes a cube out of faces (`Layer.drawsStraightThrough`).
            if let group = layer.group, layer.drawsStraightThrough {
                let move = projection.flatMap { _ in
                    PhotonzDocument.joined(layer.spaceAffine(offset: origin), inherited)
                }
                let depthOrder = layer.keepsItsContentsInSpace && projection != nil
                    ? PhotonzDocument.depthOrder(of: group.children, offset: frame.origin,
                                                 inherited: move ?? .identity)
                    : nil
                output = compositeLayers(group.children, origin: frame.origin, onto: output,
                                         underlay: underlay, in: document, store: store, clip: clip,
                                         onDesignedSurface: holdsInside,
                                         contentScale: contentScale, magnifyNearest: magnifyNearest,
                                         projection: projection, inherited: move, order: depthOrder,
                                         playing: playing?.into(layer), lighting: lighting)
                continue
            }

            // A spotlight draws everything OUTSIDE its box rather than the
            // inside of it, so it skips the box-sized path every other layer
            // takes and lays a canvas-wide veil over the picture instead
            // (`SpotlightFilter`). Its box is only the hole.
            if let lens = layer.lens, lens.adjustment.actsOutside {
                let below = underlay.map { output.composited(over: $0) } ?? output
                if let veil = spotlightVeil(layer, lens: lens, frame: frame, backdrop: below,
                                            region: clip, canvasHeight: document.canvasSize.height) {
                    output = composite(veil, over: output, mode: layer.effectiveBlendMode, extent: clip)
                }
                continue
            }

            // What a layer that reads what is BELOW it gets to see: everything
            // under it on the canvas, which inside a group means its group's
            // contents so far over the canvas beneath the group. A zoom callout
            // magnifies a region of this; a lens draws the part of it under its
            // own box. Either way it is `output`, the composite so far, so a
            // layer can never read itself or anything above it, at any nesting
            // depth.
            var backdrop = output
            if layer.readsBackdrop, let underlay {
                backdrop = output.composited(over: underlay)
            }
            let space = placement(of: layer, origin: origin, in: document,
                                  projection: projection, inherited: inherited)
            guard let layerImage = ciImage(for: layer, origin: origin, in: document, store: store,
                                           backdrop: backdrop,
                                           onDesignedSurface: onDesignedSurface,
                                           contentScale: contentScale,
                                           magnifyNearest: magnifyNearest,
                                           space: space,
                                           projection: projection, playing: playing) else { continue }
            // Zoom callouts carry canvas-space chrome (source outline, leader
            // lines and the tinted band between them) that lives outside the
            // layer frame; composite it beneath the magnified box.
            if case .zoomCallout(let callout) = layer.content {
                // Drawn in document points and magnified afterwards, so the
                // leader lines and the source outline keep exactly the weight
                // they have at 100% instead of thinning out as you zoom in.
                let shrink = 1 / contentScale
                // The box as it is DRAWN, not as it is stored: a turned
                // magnifier's leader lines have to reach the corners a person
                // can see. `transformedCorners` is in the layer's own space, so
                // it moves onto the canvas the way `frame` does.
                let drawnCorners = layer.transformedCorners.map {
                    CGPoint(x: ($0.x + origin.x) * shrink, y: ($0.y + origin.y) * shrink)
                }
                if let overlay = ZoomCalloutOverlayRasterizer.rasterize(
                    source: callout.sourceRect.standardized
                        .intersection(CGRect(origin: .zero, size: document.canvasSize))
                        .magnified(by: shrink),
                    calloutCorners: drawnCorners,
                    style: layer.style.magnified(by: shrink),
                    magnification: callout.magnification,
                    shape: callout.shape,
                    fillOpacity: callout.fillOpacity) {
                    let height = CGFloat(overlay.image.height) * contentScale
                    var positioned = CIImage(cgImage: overlay.image)
                    if contentScale != 1 {
                        positioned = positioned
                            .transformed(by: CGAffineTransform(scaleX: contentScale, y: contentScale))
                    }
                    positioned = positioned.transformed(
                        by: CGAffineTransform(translationX: overlay.origin.x * contentScale,
                                              y: document.canvasSize.height - overlay.origin.y * contentScale - height))
                    output = positioned.composited(over: output).cropped(to: clip)
                }
            }
            // ...and what shape it is allowed to be, borrowed from the layer
            // directly under it. Last, after its own styling, because the mask
            // cuts the finished layer: a shadow on a matted layer is cut off
            // at the same edge everything else is.
            var drawn = layerImage
            // A part that moved while the shutter was open is its finished
            // picture, shadow and all, smeared along the way it went
            // (`MotionSmearFilter`). Before the mask, which holds still.
            if let smear = layer.motionSmear {
                drawn = MotionSmearFilter.smeared(drawn, by: smear, canvasHeight: document.canvasSize.height)
            }
            if let matte = layer.style.matte, index > 0 {
                let below = layers[index - 1]
                if below.isVisible,
                   let mask = ciImage(for: below, origin: origin, in: document, store: store,
                                      backdrop: backdrop,
                                      onDesignedSurface: onDesignedSurface,
                                      contentScale: contentScale,
                                      magnifyNearest: magnifyNearest,
                                      space: placement(of: below, origin: origin, in: document,
                                                       projection: projection,
                                                       inherited: inherited),
                                      projection: projection, playing: playing) {
                    drawn = ChromaKeyFilter.matted(drawn, by: mask, kind: matte, extent: clip,
                                                   space: compositing)
                }
            }
            // Lit, it is a piece the light sees: one that throws its shadow on
            // what ends up behind it, and one the pieces in front throw on.
            if let lighting {
                lighting.add(drawn.cropped(to: clip),
                             atDepth: space.map { Space3D.depth(of: $0.box, through: $0.turn) } ?? 0)
            }
            output = composite(drawn, over: output, mode: layer.effectiveBlendMode, extent: clip)
        }
        return output
    }

    /// A group drawn as one thing: its children composite into a private buffer
    /// first, then the group's own blur, rounded corners, border, shadow and
    /// opacity apply once, to that single picture. A card with a shadow looks
    /// like a card rather than three overlapping shadows.
    ///
    /// The buffer is sized by the group's `renderBounds` — its box grown by how
    /// far everything inside it reaches — so a child's shadow or blur is never
    /// clipped by the edge of the group. The group's own box (`localBounds`) is
    /// what rounded corners and the border follow.
    ///
    /// Blending is isolated here: a child that multiplies sees the group's
    /// contents below it, not the canvas. That is the price of being one
    /// object, and it is why a group with no styling passes through instead.
    private func groupImage(_ layer: Layer, group: GroupContent, origin: CGPoint,
                            in document: PhotonzDocument, store: ImageStore,
                            backdrop: CIImage, onDesignedSurface: Bool,
                            contentScale: CGFloat, magnifyNearest: Bool,
                            space: SpacePlacement? = nil,
                            projection: Projection3D? = nil, playing: Playing?) -> CIImage? {
        let height = document.canvasSize.height
        let box = flipped(layer.localBounds.offsetBy(dx: origin.x, dy: origin.y), canvasHeight: height)
        // A clipping container's buffer IS its box: everything drawn into it
        // that reaches past the edge is simply not in the picture, which is the
        // whole of what clipping means here. `rounded` then cuts the buffer
        // with the corner, so a rounded card cuts round rather than square.
        var reach = layer.clipsToBounds ? layer.localBounds
            : layer.renderBounds(contentScale: contentScale)
        // A 3D model in it reaches as far as its near end is drawn, which
        // only the camera can say.
        if !layer.clipsToBounds,
           let solids = modelReach(in: layer, origin: origin, projection: (projection ?? document.projection).unmoved,
                                   store: store) {
            reach = reach.union(solids.offsetBy(dx: -origin.x, dy: -origin.y))
        }
        let buffer = flipped(reach.offsetBy(dx: origin.x, dy: origin.y), canvasHeight: height)
        guard buffer.width >= 1, buffer.height >= 1 else { return nil }

        // Children are stored against the group's origin, so their space starts
        // where the group sits.
        let childOrigin = CGPoint(x: origin.x + layer.frame.origin.x,
                                  y: origin.y + layer.frame.origin.y)
        // A frame's surface: the screen its contents sit on, painted first so
        // everything inside lands on top of it.
        let surface: CIImage
        if group.isFrame, let background = group.background {
            let area = box.intersection(buffer)
            // A ramp is aimed at the SCREEN, so it is drawn across the frame's
            // whole box and then cropped to whatever of it is in the picture:
            // a screen half off the canvas is not a differently aimed screen.
            if let gradient = self.surface(background, size: box.size) {
                surface = gradient
                    .transformed(by: CGAffineTransform(translationX: box.minX, y: box.minY))
                    .cropped(to: area)
            } else {
                surface = CIImage(color: ciColor(hex: background.hex)).cropped(to: area)
            }
        } else {
            surface = CIImage(color: .clear).cropped(to: buffer)
        }
        // What the card holds is seen through the camera put back where it
        // started: the camera's own move is the card's to take, once, below
        // (`Projection3D.unmoved`). A layer inside that is turned in space
        // still turns in perspective, flattened onto the card, the way CSS
        // and Motion flatten a group.
        //
        // A card that is carried into space takes depth of field across its
        // own plane, once, for everything on it, so what it holds takes none.
        var inside = projection?.unmoved
        if space != nil { inside?.takesFocus = false }
        var image = compositeLayers(group.children, origin: childOrigin,
                                    onto: surface,
                                    underlay: backdrop, in: document, store: store, clip: buffer,
                                    onDesignedSurface: onDesignedSurface || layer.startsDesignedSurface,
                                    contentScale: contentScale, magnifyNearest: magnifyNearest,
                                    projection: inside, playing: playing?.into(layer))
            .cropped(to: buffer)

        image = rounded(image, box: box, radii: layer.style.cornerRadii)
        image = borderEffects(image, box: box, radii: layer.style.cornerRadii,
                              outline: followedOutline(of: layer, contentScale: contentScale,
                                                       store: store),
                              scale: contentScale, borders: layer.ringedBorders)
        image = materialShaded(image, layer: layer, in: document, turn: space?.turn.m)
        // Blurring a group blurs the card it makes — surface, corner and ring
        // as one — and its halo escapes the group's box the way its shadow
        // does. A group is always a drawn thing, never a photograph.
        image = blurred(image, radius: layer.style.blurRadius, fadesEdges: true)
        // A group has no pixels of its own, so its grade takes the whole card
        // it makes, before the grain laid over it.
        if let grade = layer.style.colorGrade {
            image = ColorGradeFilter.graded(image, by: grade, linearLight: compositing == .linearLight)
        }
        if let bloom = layer.style.bloom {
            image = BloomFilter.bloomed(image, by: bloom)
        }
        if let grain = layer.style.grain {
            image = GrainFilter.grained(image, amount: grain.amount, atMS: layer.drawnAtMS,
                                        linearLight: compositing == .linearLight,
                                        cell: GrainFilter.cell(forFrame: document.canvasSize))
        }
        // The turn, taken by the whole card at once and in the same place a
        // single layer takes its own: after the blur, so the softness is part
        // of what turns, and before the shadow, so the shadow is cast by the
        // turned card rather than turning with it.
        //
        // It swings about the middle of the group's own box, which is the
        // point everything else pivots about too (`Layer.turnPivot`); a group's
        // stored frame is an anchor with no size and turning about that would
        // throw the card clean off the canvas. `LayerTransform` angles are
        // stated in top-left model space and this picture is y-up, so the
        // angular parts are mirrored exactly as they are for a single layer.
        if !layer.transform.isIdentity {
            var mirrored = layer.transform
            mirrored.rotation = -mirrored.rotation
            mirrored.skewX = -mirrored.skewX
            mirrored.skewY = -mirrored.skewY
            // ...or about whatever the turn on it says it hangs from. `box` is
            // this picture's y-up copy of `localBounds`, so the offset from
            // the middle is the model's offset with its y sign flipped.
            let offset = pivotOffset(of: layer)
            image = image.transformed(by: mirrored.affineTransform(
                around: CGPoint(x: box.midX + offset.x, y: box.midY - offset.y)))
        }
        // ...and then carried into space as one card, where it is turned in
        // space or the camera has moved: after its 2D turn, before its shadow,
        // so the shadow falls from the card the camera sees.
        if let space {
            guard let placed = placedInSpace(image, space, canvas: document.canvasSize,
                                             fadesEdges: true) else { return nil }
            image = slabbed(placed, layer: layer, space: space, canvasHeight: height, in: document)
        }
        let silhouette = image
        image = shadowed(image, glows: layer.style.paintedGlows,
                         shadows: Self.castShadows(of: layer, onDesignedSurface: onDesignedSurface, space: space))
        return glazed(faded(image, opacity: layer.style.opacity), silhouette: silhouette,
                      backdrop: backdrop, radius: layer.style.backgroundBlurRadius,
                      zoom: layer.style.backgroundBlurZoom)
    }

    /// A region of the composite as pixels ("promote selection to layer").
    /// The region is clamped to the canvas; nil if nothing overlaps. The
    /// rendered CGImage and the model share a top-left origin, so the crop
    /// rect applies directly.
    public func rasterize(region: CGRect, of document: PhotonzDocument, store: ImageStore) -> CGImage? {
        let canvasRect = CGRect(origin: .zero, size: document.canvasSize)
        let clamped = region.standardized.intersection(canvasRect)
        guard !clamped.isNull, clamped.width >= 1, clamped.height >= 1,
              let full = render(document, store: store) else { return nil }
        return full.cropping(to: clamped)
    }

    // MARK: - Drag-preview pieces

    /// The composite with one layer hidden — the backdrop a drag preview
    /// floats over.
    public func render(_ document: PhotonzDocument, store: ImageStore, hiding id: UUID) -> CGImage? {
        RoomyStack.run(for: document) {
            renderWithRoom(document, store: store, hiding: id)
        }
    }

    /// `render`, once it has room for the document's groups (`RoomyStack`).
    private func renderWithRoom(_ document: PhotonzDocument, store: ImageStore, hiding id: UUID) -> CGImage? {
        var doc = document
        doc.updateLayer(id: id) { $0.isVisible = false }
        return render(doc, store: store)
    }

    /// One layer rendered alone but IN PLACE: a canvas-sized picture holding
    /// that layer where the canvas shows it, and nothing else — clear
    /// everywhere the layer is not. The mirror of `hiding:`.
    ///
    /// This is what "copy the layer you picked" crops: cropping the composite
    /// hands back every layer flattened together, which is not what a person
    /// who just picked a layer meant (`CopyRoute`).
    public func render(_ document: PhotonzDocument, store: ImageStore, only id: UUID,
                       scale: CGFloat = 1) -> CGImage? {
        RoomyStack.run(for: document) {
            renderWithRoom(document, store: store, only: id, scale: scale)
        }
    }

    /// `render`, once it has room for the document's groups (`RoomyStack`).
    private func renderWithRoom(_ document: PhotonzDocument, store: ImageStore, only id: UUID, scale: CGFloat) -> CGImage? {
        // Canvas coordinates, so a layer inside a group or a screen keeps the
        // spot it looks like it is in.
        guard var layer = document.detachedLayer(id: id) else { return nil }
        layer.isVisible = true
        // Drawn alone, the layer has lost the component or the screen that was
        // above it, so the rule it draws under comes from the document it came
        // out of — the same reasoning as a drag sprite.
        if document.isOnDesignedSurface(id) {
            layer.style.shadows = layer.drawnShadows(onDesignedSurface: true)
        }
        // The capture's pixel scale comes along: a measurement reads its
        // number through it, and a 2x capture copied without it read twice
        // the number the canvas shows.
        var alone = PhotonzDocument(canvasSize: document.canvasSize, layers: [layer],
                                    pixelScale: document.pixelScale)
        // ...and so does the camera, so a layer turned in space is drawn where
        // the canvas draws it (an SVG's picture of it is cut out by that box).
        alone.camera = document.camera
        alone.light = Self.skyOver(layer, in: document)
        return scale == 1 ? render(alone, store: store)
                          : render(alone, store: store, scale: scale)
    }

    /// One layer rendered alone, with `padding` document points of clear canvas
    /// on every side so shadows/blur survive. The result is positioned by the
    /// canvas view as a Core Animation sublayer during drags.
    public func renderSprite(for id: UUID, in document: PhotonzDocument, store: ImageStore,
                             padding: CGFloat) -> CGImage? {
        RoomyStack.run(for: document) {
            renderSpriteWithRoom(for: id, in: document, store: store, padding: padding)
        }
    }

    /// `renderSprite`, once it has room for the document's groups (`RoomyStack`).
    private func renderSpriteWithRoom(for id: UUID, in document: PhotonzDocument, store: ImageStore,
                                      padding: CGFloat) -> CGImage? {
        guard var layer = document.layer(id: id) else { return nil }
        layer.isVisible = true
        // Drawn alone, the layer has lost the component or the screen that was
        // above it, so the rule it draws under comes from the document it came
        // out of: a label inside a button must not sprout a halo in a drag
        // preview or a layers-list thumbnail that the canvas does not show.
        if document.isOnDesignedSurface(id) {
            layer.style.shadows = layer.drawnShadows(onDesignedSurface: true)
        }
        // The box the layer occupies: its frame, or for a group the box its
        // contents make (a group's own frame is an anchor with no size). Slide
        // it so that box starts `padding` in from the top left.
        // A dead straight line has no width or no height of its own, and the
        // padding holds its stroke, so it is the padded box that has to exist.
        let box = layer.localBounds
        guard box.width + padding * 2 >= 1, box.height + padding * 2 >= 1 else { return nil }
        layer.frame = layer.frame.offsetBy(dx: padding - box.minX, dy: padding - box.minY)
        // The capture's pixel scale comes along too: a measurement reads its
        // number through it, so without it a layers-list thumbnail on a 2x
        // capture printed 33 px beside the canvas's 16 px.
        var doc = PhotonzDocument(canvasSize: CGSize(width: box.width + padding * 2,
                                                     height: box.height + padding * 2),
                                  layers: [layer], pixelScale: document.pixelScale)
        doc.light = Self.skyOver(layer, in: document)
        return render(doc, store: store)
    }

    /// The light a layer drawn alone keeps: a place is a photograph, so its
    /// sun and sky and its camera's exposure come along.
    private static func skyOver(_ layer: Layer, in document: PhotonzDocument) -> SceneLight? {
        document.hasDaylight && layer.model?.modeled != nil ? document.light : nil
    }

    /// One icon frame drawn at the size it will really be used
    /// (`next-icon-previews`): `side` by `side` output pixels, the frame's
    /// contents and nothing else.
    ///
    /// This is deliberately NOT `thumbnail(for:maxDimension:)`. That one draws
    /// the layer at full size and resamples it down, which is the right answer
    /// for a row in the layers list and the wrong one here: a smooth shrink
    /// averages a hairline into a plausible grey and hides the exact thing the
    /// previews strip exists to show. A preview is the same path Export takes
    /// for one frame at a scale, so a line too thin to survive 16 pixels is
    /// missing from the 16 pixel preview exactly as it would be missing from
    /// the exported file.
    ///
    /// Nil for anything that is not a frame, and for a size nobody could draw.
    ///
    /// `onDarkGround` is the strip's Dark ground: the frame is drawn without
    /// its own surface, and a glyph drawn in one dark grey comes back in the
    /// light ink there, the way the Mac draws a template on dark
    /// (`IconPreviewInk`).
    public func iconPreview(for id: UUID, in document: PhotonzDocument, store: ImageStore,
                            side: CGFloat, onDarkGround: Bool = false) -> CGImage? {
        RoomyStack.run(for: document) {
            iconPreviewWithRoom(for: id, in: document, store: store, side: side, onDarkGround: onDarkGround)
        }
    }

    /// `iconPreview`, once it has room for the document's groups (`RoomyStack`).
    private func iconPreviewWithRoom(for id: UUID, in document: PhotonzDocument, store: ImageStore,
                                     side: CGFloat, onDarkGround: Bool) -> CGImage? {
        guard side >= 1, side.isFinite,
              let scoped = document.iconPreviewDocument(id: id, onDarkGround: onDarkGround)
        else { return nil }
        let widest = max(scoped.canvasSize.width, scoped.canvasSize.height)
        guard widest >= 1 else { return nil }
        let scale = side / widest
        let picture = scale == 1 ? render(scoped, store: store)
                                 : render(scoped, store: store, scale: scale)
        guard onDarkGround, let picture else { return picture }
        return IconPreviewInk.onDarkGround(picture)
    }

    /// One layer rendered alone and downscaled for the layers panel. Renders
    /// the sprite at full size (so text/annotations rasterize at their true
    /// layout) and resamples with CoreGraphics. Never upscales.
    ///
    /// `minimumAspect` (short side over long side) centres a picture flatter
    /// than that on a clear band. A line drawn level has a box a few points
    /// tall and hundreds wide, which shrinks to one row of pixels; a slot that
    /// fits it then shows half a point of it, an empty grey tile beside a row
    /// called Line. With the band the stroke keeps the thickness a sloped line
    /// gets, and its tile looks the same as theirs.
    public func thumbnail(for id: UUID, in document: PhotonzDocument, store: ImageStore,
                          maxDimension: CGFloat, minimumAspect: CGFloat? = nil) -> CGImage? {
        RoomyStack.run(for: document) {
            thumbnailWithRoom(for: id, in: document, store: store, maxDimension: maxDimension,
                              minimumAspect: minimumAspect)
        }
    }

    /// `thumbnail`, once it has room for the document's groups (`RoomyStack`).
    private func thumbnailWithRoom(for id: UUID, in document: PhotonzDocument, store: ImageStore,
                                   maxDimension: CGFloat, minimumAspect: CGFloat?) -> CGImage? {
        // Room for a line that sits ON or PAST the layer's edge, and no more:
        // a tile drawn exactly the size of the box showed an outline-only shape
        // as an empty square the moment its line moved outside
        // (`BorderPosition.swift`). A shadow's reach is deliberately still left
        // out, since a tile of mostly shadow is a smaller picture of the layer.
        // A lens has no picture of its own: rendered alone there is nothing
        // below it to read, so its tile would be empty glass. Its row shows the
        // part of the REAL composite it covers instead, which is both the
        // honest answer and the useful one — you see the blur you made.
        if let layer = document.detachedLayer(id: id), case .lens(let lens) = layer.content {
            // A spotlight's picture is everything BUT its box, so its tile is
            // the whole picture, dim and all.
            let region = lens.adjustment.actsOutside
                ? CGRect(origin: .zero, size: document.canvasSize)
                : layer.frame.standardized
            return resampled(rasterize(region: region, of: document, store: store),
                             maxDimension: maxDimension, minimumAspect: minimumAspect)
        }
        if let solid = modelThumbnail(for: id, in: document, store: store, maxDimension: maxDimension) {
            return resampled(solid, maxDimension: maxDimension, minimumAspect: minimumAspect)
        }
        let outset = document.layer(id: id)?.outlineOutset ?? 0
        guard let sprite = renderSprite(for: id, in: document, store: store,
                                        padding: outset) else { return nil }
        return resampled(sprite, maxDimension: maxDimension, minimumAspect: minimumAspect)
    }

    /// A 3D model's tile, as the canvas draws it. What of it stands nearer than
    /// its box is drawn past the box, and a picture the size of the box would
    /// bring the eye right up to it: a creature's tile lost its head. Nil for
    /// any other layer, and for one that hangs off the canvas.
    private func modelThumbnail(for id: UUID, in document: PhotonzDocument, store: ImageStore, maxDimension: CGFloat) -> CGImage? {
        guard let layer = document.layer(id: id), let model = layer.model,
              let frame = document.canvasFrame(of: id), maxDimension > 0 else { return nil }
        ModelRenderer.shared.readOutline(of: model, store: store)
        if !layer.transform.isIdentity {
            // Turned flat as well, it reaches only as far as it is drawn.
            let canvas = CGRect(origin: .zero, size: document.canvasSize)
            guard let box = document.drawnSolidBox(of: id)?.insetBy(dx: -4, dy: -4), canvas.contains(box),
                  box.width >= 1, box.height >= 1 else { return nil }
            let scale = min(1, maxDimension / max(box.width, box.height))
            return render(document, store: store, only: id, scale: scale)?.cropping(to:
                CGRect(x: box.minX * scale, y: box.minY * scale, width: box.width * scale, height: box.height * scale).integral)
        }
        let view = ModelView(projection: document.projection, layer: layer, box: frame)
        let room = PosedSolid(layer, box: frame)?.room(past: frame, view) ?? layer.modelRoom
        let reach = frame.insetBy(dx: -room, dy: -room), canvas = CGRect(origin: .zero, size: document.canvasSize)
        guard canvas.contains(frame), reach.width >= 1, reach.height >= 1 else { return nil }
        let seen = reach.intersection(canvas), scale = min(1, maxDimension / max(seen.width, seen.height))
        return render(document, store: store, only: id, scale: scale)?.cropping(to:
            CGRect(x: seen.minX * scale, y: seen.minY * scale, width: seen.width * scale, height: seen.height * scale).integral)
    }

    /// `image` fitted inside `maxDimension` on its longer side, and centred on
    /// a clear band when it is flatter than `minimumAspect`. Never upscales.
    private func resampled(_ image: CGImage?, maxDimension: CGFloat,
                           minimumAspect: CGFloat? = nil) -> CGImage? {
        guard let image else { return nil }
        let scale = min(1, maxDimension / CGFloat(max(image.width, image.height)))
        let width = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let height = max(1, Int((CGFloat(image.height) * scale).rounded()))
        // The band, in whole pixels, with the picture on a whole pixel inside
        // it so a one-pixel stroke stays one solid row rather than two faint ones.
        let floor = minimumAspect.map { min(1, max(0, $0)) } ?? 0
        let canvasWidth = max(width, Int((CGFloat(height) * floor).rounded()))
        let canvasHeight = max(height, Int((CGFloat(width) * floor).rounded()))
        guard scale < 1 || canvasWidth != width || canvasHeight != height else { return image }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: canvasWidth, height: canvasHeight,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: (canvasWidth - width) / 2, y: (canvasHeight - height) / 2,
                                       width: width, height: height))
        return context.makeImage()
    }

    /// `backdrop` is the composite of all visible layers below this one —
    /// zoom callouts magnify a region of it, which is what keeps them live:
    /// they reference the canvas, never a baked copy.
    private func ciImage(for layer: Layer, origin: CGPoint, in document: PhotonzDocument,
                         store: ImageStore, backdrop: CIImage,
                         onDesignedSurface: Bool,
                         contentScale: CGFloat, magnifyNearest: Bool,
                         space: SpacePlacement? = nil,
                         projection: Projection3D? = nil,
                         castStandIn: Bool = false, playing: Playing?) -> CIImage? {
        if let group = layer.group {
            return groupImage(layer, group: group, origin: origin, in: document,
                              store: store, backdrop: backdrop,
                              onDesignedSurface: onDesignedSurface,
                              contentScale: contentScale, magnifyNearest: magnifyNearest,
                              space: space, projection: projection, playing: playing)
        }
        // The layer's frame in canvas coordinates: identical to its own frame
        // at the top level, shifted by its parents' origins inside a group.
        var frame = layer.frame.offsetBy(dx: origin.x, dy: origin.y)
        let plays = playing != nil
        // Words square on to the camera are only bigger or smaller for being
        // seen through it, so they are drawn at the size they are seen rather
        // than drawn once and warped: sharp as it pushes in on them, and
        // steady (`facedByTheCamera`).
        var seenAs: CGFloat = 1
        var facesCamera = false
        if plays, !magnifyNearest, let space, let seen = facedByTheCamera(layer, frame: frame, space: space,
                                                         contentScale: contentScale) {
            seenAs = seen.width / frame.width
            frame = seen
            facesCamera = true
        }
        // The layer's box in DOCUMENT points. It is the frame itself for an
        // ordinary render; on a magnified one the frame is already stated in
        // output pixels, so the rasterizers that draw from a box get theirs
        // back and are told how much to magnify it by.
        let boxInPoints = contentScale == 1
            ? layer.frame.size
            : CGSize(width: layer.frame.width / contentScale, height: layer.frame.height / contentScale)
        var image: CIImage
        // Where a caption on Glass frosts the picture behind its chip, in the
        // same pixels as `image` and carried through the same placement, and
        // the frost itself with its softness in those pixels.
        var frostMask: CIImage?
        var frost: (look: ChipLook.Frost, radius: CGFloat)?
        // Whether the stored bitmap this layer draws is about to be blown up
        // by a magnified render, which is the one case worth paying a better
        // resampler for (see the scale-into-frame step below).
        var enlargesPhoto = false
        // How far this layer's own CONTENT is drawn past its frame, in the same
        // unit the frame is stated in. Only a shape with a centred or an
        // outside stroke has any: its rasterizer hands back a bitmap bigger
        // than the box, and every step below has to be told, or the picture is
        // squashed back into the frame and the outside line lands inside again
        // (`BorderPosition.swift`).
        var contentOutset = layer.contentOutset * contentScale
        // How much finer than its own box a model or device was drawn, to be
        // kept through the warp into space (`seenPart`, `placedInSpace`).
        var seenDetail: CGFloat = 1
        // The clear room round words drawn at the part of a pixel they land
        // on, and how far the middle of their picture is from the middle of
        // their box (`PixelPlacing`), both in the picture's own pixels.
        var steadyRoom = CGSize.zero
        var inkShift = CGPoint.zero
        // Words, a shape or a logo extruded into a solid are drawn as a block
        // by the model renderer, from the one camera and the one light, with
        // just the room their turned block needs (`LayerExtrusion.swift`).
        let solid = layer.drawnExtrusion.flatMap {
            solidImage($0, layer: layer, frame: frame, boxInPoints: boxInPoints, contentScale: contentScale,
                       in: document, store: store, projection: projection)
        }
        switch layer.content {
        case _ where solid != nil:
            guard let solid else { return nil }
            image = solid.image
            contentOutset = solid.room
        // Sound is a layer that occupies time and draws not one pixel
        // (`SoundClip.swift`). Nothing to composite, so it never reaches the
        // canvas — which is the whole reason it is its own content case
        // rather than a picture with no picture in it.
        case .sound:
            return nil
        case .image(let ref):
            // A 3D model is drawn afresh every frame from the one camera and
            // the one light, with room round its box to turn in; its poster
            // under `ref` is only the fallback (`ModelRenderer`).
            // Under a sun and sky it is a photograph taken standing in it
            // (`DocumentRenderer+Place`), the size of its box.
            if let place = placeImage(layer, frame: frame, in: document, store: store, contentScale: contentScale) {
                image = place
                // Its picture is its box and no more: no room to turn in.
                contentOutset = 0
                break
            }
            if let model = layer.model,
               let drawn = modelImage(model, layer: layer, frame: frame, in: document, store: store,
                                      projection: projection, space: space) {
                image = drawn.image
                seenDetail = drawn.detail
                contentOutset = drawn.room
                break
            }
            // A picture or clip shown inside a device: the device drawn the
            // same way, this layer's picture on its screen
            // (`DeviceFrame.swift`).
            if let device = layer.drawnDevice,
               let drawn = deviceImage(device, picture: store.image(for: ref), layer: layer, frame: frame,
                                       in: document, projection: projection, space: space) {
                image = drawn.image
                seenDetail = drawn.detail
                contentOutset = drawn.room
                break
            }
            // A drawing (an SVG) is drawn afresh at the pixels its frame is
            // about to be seen at, so a logo blown up on a 4K frame keeps its
            // edges; the picture of it at its own size is only the fallback
            // (`VectorArt.swift`).
            if let art = store.vector(for: ref),
               let drawn = vectorImage(art, ref: ref, layer: layer, contentScale: contentScale) {
                image = drawn
                break
            }
            guard let cg = store.image(for: ref) else { return nil }
            // What an opaque picture's shadow is cast from: the same box, all
            // of it covered (`opaqueCastStandIn`).
            let picture = castStandIn
                ? standIn(width: cg.width, height: cg.height)
                : wrapped(cg, surface: store.surface(for: ref, standingFor: cg), ref: ref, store: store)
            image = magnified(picture, nearest: magnifyNearest, scale: contentScale)
            // A bitmap asked to cover more than it has pixels for gets the
            // better resampler, whatever put it in that position: a canvas
            // zoomed past 1:1, an export at 2x, or a clip PUNCHED IN ON, where
            // the layer's own box has grown past the frame the recording holds
            // (`ClipReframe.swift`). It used to be the first two only, so a
            // punch-in read soft for no reason anybody could see. The `sx > 1`
            // test below is what actually spends the money, so a picture drawn
            // at or under its own size still costs exactly what it did.
            // A frame read in passing is the exception: a scrub preview, kept
            // small while the hand moves and replaced by a sharp frame once it
            // holds still, so it is enlarged the plain way, in one pass rather
            // than the better resampler's three (`MovieSweep.isReadInPassing`).
            // Its stand-in goes the same way, so its shadow still falls from
            // exactly the box the frame covers.
            // So is every frame of a recording while a hand moves the
            // playhead (`renderInteractiveFrame`'s `inPassing`).
            let preview = layer.movie.map {
                playing?.inPassing == true || MovieSweep.isReadInPassing(frameWidth: cg.width, of: $0)
            } ?? false
            enlargesPhoto = !magnifyNearest && !preview
        case .text(let text):
            // Baked at the resolution it will be SHOWN at, so the scale-to-frame
            // step below is 1:1 and the words stay sharp however far in you are
            // zoomed. A border outlines the GLYPHS (inside the rasterizer); the
            // box border below is suppressed for text.
            // A label's edge is a Border in its Effects list like every other
            // layer's, since the Outline row left Appearance
            // (`OutlineRetirement.swift`). On a label a border follows the
            // LETTERS unless its row says it follows the box, in which case it
            // is drawn round the frame below with everything else's ring
            // (`BorderFollows.swift`).
            //
            // Words a motion has grown are laid out at the size they were set
            // and magnified by what it grew them (`TextContent.drawnScale`),
            // so nothing in their setting changes from frame to frame.
            let sized = text.drawnScale.map { $0.isFinite && $0 > 0.0001 ? $0 : 1 } ?? 1
            let grown = sized * seenAs
            // To a millionth of a point, so the arithmetic of multiplying and
            // dividing back changes nothing: the system spaces type 59.9999999
            // points tall as it does 59, a twentieth of a percent tighter, and
            // the word stepped in and out by it.
            func back(_ length: CGFloat) -> CGFloat {
                sized == 1 ? length : (length / sized * 1e6).rounded() / 1e6
            }
            let setting = CGSize(width: back(boxInPoints.width), height: back(boxInPoints.height))
            let outlines = layer.letterBorders.map {
                TextRasterizer.TextOutline(width: $0.width / (contentScale * sized), colorHex: $0.colorHex)
            }
            var variant = outlines.map { "outline:\($0.width):\($0.colorHex)" }.joined(separator: ",")
            if contentScale != 1 { variant += "|crisp" }
            let bake = crispScale(contentScale, box: boxInPoints) * grown
            if grown != 1 { variant += "|grown:\(bake)" }
            // How its words come in is not part of what they look like once
            // they are in, so a text mid-reveal and the same text at rest
            // share one picture, and so does a reveal retimed.
            var still = text
            still.reveal = nil
            still.revealElapsedMS = nil
            still.revealShutterMS = nil
            if sized != 1 { still.fontSize = back(text.fontSize) }
            still.drawnScale = nil
            // Words in something that plays are drawn as outlines, at exactly
            // the part of a pixel they land on (`SteadyType.swift`). Turned,
            // warped or cut, they land on no pixel in particular.
            let shown = contentScale * grown / bake
            let box = CGSize(width: (setting.width + 2 * layer.contentOutset / sized) * bake,
                             height: (setting.height + 2 * layer.contentOutset / sized) * bake)
            var placing: PixelPlacing?
            if plays || grown != 1, layer.crop == nil,
               !magnifyNearest, box.width >= 0.01, box.height >= 0.01 {
                // Words sliding at the size they were set are one picture slid,
                // drawn once: redrawn at every part of a pixel they passed,
                // eight of them cost 10ms a frame at 4K for nothing anybody
                // could see.
                let moves = playing?.into(layer)
                let slides = grown == 1 && (moves?.slides ?? false)
                let lands = !slides && (space == nil || facesCamera) && layer.transform.isIdentity && layer.shownReshape == nil
                    && !layer.style.cornerRadii.isRound && abs(shown - 1) < 1e-9
                let held = PixelPlacing(box: box, corner: lands
                    ? CGPoint(x: frame.minX - contentOutset,
                              y: document.canvasSize.height - frame.maxY - contentOutset) : nil,
                    // Never at another size: its letters may rest on whole
                    // pixels, as sharp as the system draws them.
                    snapsLetters: grown == 1 && !facesCamera && !(moves?.grows ?? true))
                variant += "|steady:\(bake):\(held.width)x\(held.height):\(held.origin.x),\(held.origin.y)"
                if held.snapsLetters { variant += "|snaps" }
                inkShift = held.shift(box: box)
                steadyRoom = CGSize(width: (CGFloat(held.width) - box.width) / 2 * shown,
                                    height: (CGFloat(held.height) - box.height) / 2 * shown)
                placing = held
            }
            // Words still arriving a piece at a time are drawn from each
            // piece's own picture, kept until the words change
            // (`TextRevealRasterizer.swift`). Once the last piece is home it is
            // the ordinary picture again, pixel for pixel.
            // Words on a curve come in whole: a reveal lays its pieces out in
            // a box, and these words are not in one.
            if let reveal = text.reveal, let elapsed = text.revealElapsedMS, text.wordPaint == nil,
               text.onPath == nil,
               let pieces = revealPieces(for: still, size: layer.frame.size, box: setting,
                                         outlines: outlines, bake: bake, variant: variant, unit: reveal.unit,
                                         placing: placing),
               // Under a motion blur a piece landing still smears until the
               // shutter that opened before it landed closes.
               !reveal.hasSettled(atElapsedMS: elapsed - (text.revealShutterMS.map { Int($0 / 2) + 1 } ?? 0),
                                  count: pieces.pieces.count) {
                let eye = document.projection.eyeDistance * Double(bake / sized)
                // A word rising in from under the bottom line, a letter
                // tracked in from past the end of it or one turned toward its
                // lens draws past the box the words are laid out in, and is
                // drawn there rather than cut at it: the picture comes back
                // that much bigger on every side, and the frame is grown to
                // match, as a shape's outside stroke is.
                let reach = layer.crop == nil && contentOutset == 0
                    ? revealReach(pieces, for: still, size: layer.frame.size, variant: variant, reveal: reveal,
                                  eyeDistance: eye) : 0
                // Pieces whose weight moves on the way in are drawn from the
                // words laid out at the weights between.
                let weights = reveal.startWeight.map {
                    revealWeights(home: pieces, for: still, from: $0, size: layer.frame.size, box: setting,
                                  outlines: outlines, bake: bake, variant: variant, unit: reveal.unit,
                                  placing: placing)
                }
                image = magnified(TextRevealCompositor.image(pieces, reveal: reveal, elapsedMS: elapsed,
                                                             shutterMS: text.revealShutterMS,
                                                             eyeDistance: eye, reach: reach, weights: weights),
                                  nearest: magnifyNearest, scale: shown)
                contentOutset = reach * shown
                break
            }
            guard let raster = raster(for: .text(still), size: layer.frame.size, variant: variant,
                                      passing: placing != nil, rasterize: {
                TextRasterizer.rasterize(still, size: setting, outlines: outlines, scale: bake, placing: placing)
            }) else { return nil }
            image = magnified(raster, nearest: magnifyNearest, scale: shown)
        case .annotation(let annotation):
            // Baked at the resolution it will be SHOWN at, like the text above:
            // a stroke, an arrowhead and a caption pill all come from shapes and
            // type, so all three can be as sharp as the words beside them.
            let bake = crispScale(contentScale, box: boxInPoints)
            // A caption on Glass: the plate's own shape, for the frost below.
            // Not in space, where the card is warped after it is placed.
            if space == nil, annotation.drawsFrostedChip, let look = annotation.chipLook?.frost,
               let mask = raster(for: layer.content, size: layer.frame.size,
                                 variant: contentScale == 1 ? "frost" : "crisp-frost", rasterize: {
                   AnnotationRasterizer.frostMask(annotation, size: boxInPoints, scale: bake)
               }) {
                frostMask = magnified(mask, nearest: magnifyNearest, scale: contentScale / bake)
                frost = (look, look.blur * ChipLook.unit(fontSize: annotation.captionFontSize) * contentScale)
            }
            // A fill drifting on its own clock: the shape's rasters stay
            // cached and only the mesh is worked out for this moment
            // (`MovingBackdrops.swift`).
            if let fill = annotation.fill, fill.moves, let ms = layer.drawnAtMS,
               let drifting = driftingFill(annotation, fill: fill, atMS: ms, size: layer.frame.size,
                                           box: boxInPoints, bake: bake, contentScale: contentScale) {
                image = magnified(drifting, nearest: magnifyNearest, scale: contentScale / bake)
                break
            }
            let held = plays && frostMask == nil && layer.crop == nil && !magnifyNearest
                ? wholePixels(holding: boxInPoints, reaching: annotation.strokeOutset, bake: bake) : nil
            if let held { steadyRoom = held.room(contentScale / bake) }
            guard let raster = raster(for: layer.content, size: layer.frame.size,
                                      variant: (contentScale == 1 ? "" : "crisp") + (held?.name ?? ""),
                                      passing: held != nil, rasterize: {
                AnnotationRasterizer.rasterize(annotation, size: boxInPoints, scale: bake, placing: held?.placing)
            }) else { return nil }
            image = magnified(raster, nearest: magnifyNearest, scale: contentScale / bake)
        case .path(let path):
            // Baked at the resolution it will be SHOWN at, like the shapes
            // above: a path is curves and a stroke, so it can be as sharp as
            // the words beside it however far in you are zoomed.
            let bake = crispScale(contentScale, box: boxInPoints)
            let held = plays && layer.crop == nil && !magnifyNearest && path.brush == nil
                ? wholePixels(holding: boxInPoints, reaching: path.strokeOutset, bake: bake) : nil
            if let held { steadyRoom = held.room(contentScale / bake) }
            guard let raster = raster(for: layer.content, size: layer.frame.size,
                                      variant: (contentScale == 1 ? "" : "crisp") + (held?.name ?? ""),
                                      passing: held != nil, rasterize: {
                PathRasterizer.rasterize(path, size: boxInPoints, scale: bake, placing: held?.placing)
            }) else { return nil }
            image = magnified(raster, nearest: magnifyNearest, scale: contentScale / bake)
        case .paint(let paint):
            // Baked at the resolution it will be shown at, like a path, so the
            // soft edge of a stroke is soft at every zoom rather than blocky.
            // A layer with strokes added since it was last drawn paints only
            // those onto the raster it kept (`PaintRasterCache`,
            // `docs/design/brushes.md`, decision 5).
            let bake = crispScale(contentScale, box: boxInPoints)
            guard let raster = raster(for: layer.content, size: layer.frame.size,
                                      variant: contentScale == 1 ? "" : "crisp", rasterize: {
                PaintRasterizer.rasterize(paint, size: boxInPoints, scale: bake)
            }) else { return nil }
            image = magnified(raster, nearest: magnifyNearest, scale: contentScale / bake)
        case .measure(let measure):
            // The label text depends on the document's pixelScale (points
            // readout), which isn't part of the cache key's content.
            var variant = "scale:\(document.pixelScale)"
            if contentScale != 1 { variant += "|crisp" }
            let bake = crispScale(contentScale, box: boxInPoints)
            // A readout on Glass: the plate's own shape, for the frost below,
            // the same way an arrow label's Glass chip frosts the picture.
            if space == nil, measure.drawsFrostedChip, let look = measure.chipLook?.frost,
               let mask = raster(for: layer.content, size: layer.frame.size, variant: variant + "|frost",
                                 rasterize: {
                   MeasureRasterizer.frostMask(measure, size: boxInPoints,
                                               pixelScale: document.pixelScale, scale: bake)
               }) {
                frostMask = magnified(mask, nearest: magnifyNearest, scale: contentScale / bake)
                frost = (look, look.blur * ChipLook.unit(fontSize: measure.labelPointSize) * contentScale)
            }
            guard let raster = raster(for: layer.content, size: layer.frame.size, variant: variant, rasterize: {
                MeasureRasterizer.rasterize(measure, size: boxInPoints,
                                            pixelScale: document.pixelScale, scale: bake)
            }) else { return nil }
            image = magnified(raster, nearest: magnifyNearest, scale: contentScale / bake)
        case .collage(let collage):
            let bake = crispScale(contentScale, box: boxInPoints)
            guard let raster = raster(for: layer.content, size: layer.frame.size,
                                      variant: contentScale == 1 ? "" : "crisp", rasterize: {
                CollageRasterizer.rasterize(collage, size: boxInPoints, store: store, scale: bake)
            }) else { return nil }
            image = magnified(raster, nearest: magnifyNearest, scale: contentScale / bake)
        case .lens(let lens):
            // The lens's box in Core Image's bottom-left space. Both it and
            // every length on `lens` are already stated in output pixels: the
            // document was magnified before it got here, and `LensContent`
            // magnifies its blur strength and block size with it.
            let box = CGRect(x: frame.minX,
                             y: document.canvasSize.height - frame.maxY,
                             width: frame.width, height: frame.height)
            // A turn is a thing done to the BOX. The picture underneath does
            // not tip over because the box did, so the canvas is read over the
            // area the TURNED box covers, adjusted there, and the turn is then
            // taken back out — the shared transform below puts it back exactly
            // where it was read from, this time with the box turned round it.
            let turn = canvasTurn(of: layer, box: box)
            let read = turn.map { box.applying($0) } ?? box
            guard let lensed = LensFilter.image(of: lens, over: backdrop, box: read) else { return nil }
            // Back to the origin every other content kind hands back from, so
            // the shared styling and placement below apply unchanged.
            image = upright(lensed, box: box, turn: turn)
        case .zoomCallout(let callout):
            let canvasRect = CGRect(origin: .zero, size: document.canvasSize)
            let source = callout.sourceRect.standardized.intersection(canvasRect)
            guard !source.isNull, source.width >= 1, source.height >= 1 else { return nil }
            let flipped = CGRect(x: source.origin.x,
                                 y: document.canvasSize.height - source.maxY,
                                 width: source.width, height: source.height)
            // The WHOLE source, past the canvas edge included, is what the box
            // is blown up from, so the picture has one scale on both axes. A
            // source reaching off the picture (a box let go with Shift and
            // pulled taller than there is room for) shows that overhang
            // empty; blowing up only the on-canvas part would stretch it.
            let whole = callout.sourceRect.standardized
            let wholeFlipped = CGRect(x: whole.minX, y: document.canvasSize.height - whole.maxY,
                                      width: whole.width, height: whole.height)
            let box = CGRect(x: frame.minX,
                             y: document.canvasSize.height - frame.maxY,
                             width: frame.width, height: frame.height)
            // Magnify reads from somewhere else on the canvas, but the rule is
            // the lens's: the box turns and the magnified picture inside it
            // stays the right way up, so a person can still read what it
            // enlarged. Blown up onto the box in canvas space first, so the
            // turn can be taken out of it the same way (below); untouched when
            // there is no turn, which keeps an upright callout the pixels it
            // has always been.
            if let turn = canvasTurn(of: layer, box: box), box.width >= 1, box.height >= 1 {
                let onto = CGAffineTransform(translationX: -wholeFlipped.minX, y: -wholeFlipped.minY)
                    .concatenating(CGAffineTransform(scaleX: box.width / wholeFlipped.width,
                                                     y: box.height / wholeFlipped.height))
                    .concatenating(CGAffineTransform(translationX: box.minX, y: box.minY))
                // Only the sliver of canvas the turned box actually shows: at
                // a turn its corners reach past the source region, and cutting
                // to the source first would leave them empty.
                let needed = box.applying(turn).applying(onto.inverted())
                image = upright(backdrop.cropped(to: needed).transformed(by: onto),
                                box: box, turn: turn)
            } else {
                var read = backdrop.cropped(to: flipped)
                // Only when the source hangs off the picture: an empty sheet the
                // whole source's size under it, so the extent the box is scaled
                // from is the whole source. A source on the picture is the
                // pixels it has always been.
                if flipped != wholeFlipped {
                    read = read.composited(over: CIImage(color: .clear).cropped(to: wholeFlipped))
                }
                image = read.transformed(by: CGAffineTransform(translationX: -wholeFlipped.origin.x,
                                                               y: -wholeFlipped.origin.y))
            }
        // Handled above, before the switch: a group has no pixels of its own,
        // it draws what it holds.
        case .group:
            return nil
        }

        // A colour keyed out of the layer's own pixels, and it happens HERE,
        // before the crop, the scale and every effect below. A key is a thing
        // done to what the layer is made of rather than a thing laid over it,
        // so a shadow follows the keyed silhouette and a blur softens the edge
        // the key left, exactly as they would if the transparency had come out
        // of the file that way (`ChromaKeyFilter.swift`).
        if let key = layer.style.key, key.isOn {
            image = ChromaKeyFilter.keyed(image, with: key)
        }

        // ...and graded, for the same reason: a grade changes what the layer
        // is made of, so a shadow is thrown by the graded picture and a ring
        // drawn round it below keeps the colour it was set to
        // (`ColorGradeFilter.swift`). Nothing at all when every value is at
        // its middle.
        if let grade = layer.style.colorGrade {
            image = ColorGradeFilter.graded(image, by: grade, linearLight: compositing == .linearLight)
        }
        // ...and the glow a lens puts round its brightest parts, from the
        // graded picture, so a look's bloom glows in the look's colours
        // (`BloomFilter.swift`). The grain laid over everything later stays
        // crisp on top of it.
        if let bloom = layer.style.bloom {
            image = BloomFilter.bloomed(image, by: bloom)
        }

        // The part of the picture that is shown, in its own pixels, where a
        // document that plays shows only part of it.
        var seen: CGRect?

        // Layer-local crop. On a picture the crop is in the picture's own
        // pixels (`Layer.cropContent`), stated `contentScale` times bigger by a
        // magnified document, and the bitmap in hand need not be the picture's
        // own size: a recording's frames are read at the size the window shows
        // them, well under the recording's for a small window. So the crop is
        // brought back to the bitmap's own pixels first. Read against the
        // frame instead, a cropped picture drawn at 2x, or a cropped clip read
        // small, cut the wrong part of the bitmap or none of it.
        if var crop = layer.crop {
            if case .image(let ref) = layer.content, ref.pixelSize.width > 0, ref.pixelSize.height > 0,
               image.extent.width > 0, image.extent.height > 0 {
                let across = image.extent.width / (ref.pixelSize.width * contentScale)
                let down = image.extent.height / (ref.pixelSize.height * contentScale)
                if across != 1 || down != 1 {
                    crop = CGRect(x: crop.minX * across, y: crop.minY * down,
                                  width: crop.width * across, height: crop.height * down)
                }
            } else if contentScale != 1, image.extent.width > 0, layer.frame.width > 0 {
                crop = crop.magnified(by: image.extent.width / layer.frame.width)
            }
            let flipped = CGRect(x: crop.origin.x,
                                 y: image.extent.height - crop.maxY,
                                 width: crop.width, height: crop.height)
            if plays, case .image = layer.content, crop.width >= 1, crop.height >= 1,
               image.extent.contains(flipped.insetBy(dx: 0.01, dy: 0.01)) {
                // Where it plays, cut below at exactly the part of a pixel
                // the cut falls on.
                seen = flipped
            } else {
                image = image.cropped(to: flipped)
                image = image.transformed(by: CGAffineTransform(translationX: -flipped.origin.x,
                                                                y: -flipped.origin.y))
            }
        }

        // A zoom on a clip: only the part of the picture it is on is drawn,
        // and the step below fills the frame with it (`ClipZoom.swift`). In
        // fractions of whatever the picture is by now, so it means the same
        // at any size the frame was read at. Clamped first so the cut edge
        // takes the picture's own pixels rather than fading out, which the
        // enlarging resampler below would show as a soft rim.
        if let window = layer.zoomWindow, image.extent.width > 0, image.extent.height > 0 {
            let whole = seen ?? image.extent
            let part = CGRect(x: whole.minX + window.minX * whole.width,
                              y: whole.minY + (1 - window.maxY) * whole.height,
                              width: window.width * whole.width,
                              height: window.height * whole.height)
            if part.width >= 1, part.height >= 1, plays {
                seen = part
            } else if part.width >= 1, part.height >= 1 {
                image = image.clampedToExtent().cropped(to: part)
                    .transformed(by: CGAffineTransform(translationX: -part.minX, y: -part.minY))
            }
        }

        // Scale content into the layer's frame — grown, where the content is
        // drawn past it, by exactly the room the rasterizer took, so the shape
        // inside the padding still lands on the frame at its true size.
        let outset = CGSize(width: contentOutset + steadyRoom.width, height: contentOutset + steadyRoom.height)
        let target = outset == .zero ? frame : frame.insetBy(dx: -outset.width, dy: -outset.height)
        // A photo shrunk where it plays is averaged straight onto the frame's
        // own pixels (`areaShrunk`): the part of a pixel the placement below
        // will put its corner on is taken here, and the box moved by it, so
        // the placement is by whole pixels and nothing resamples it again.
        // Only where nothing turns, warps or reshapes it after.
        var shrinkShift = CGPoint.zero
        let landsOnThePixels = plays && outset == .zero && space == nil
            && layer.transform.isIdentity && layer.shownReshape == nil
        func shiftOntoThePixels(corner: CGPoint) -> CGPoint {
            guard landsOnThePixels else { return .zero }
            return Self.partOfAPixel(CGPoint(x: frame.midX - (corner.x + target.width / 2),
                                             y: document.canvasSize.height - frame.midY
                                                - (corner.y + target.height / 2)))
        }
        // Only part of the picture, at exactly the part of a pixel it starts
        // and ends on. Cut out first, the cut fell on whole pixels, and what a
        // zoom closing on a recording showed stepped by up to a pixel and a
        // half at 2x (measured 2026-11-24).
        if let seen {
            let sx = target.width / seen.width, sy = target.height / seen.height
            let whole = image.extent
            let onto = CGAffineTransform(a: sx, b: 0, c: 0, d: sy, tx: -seen.minX * sx, ty: -seen.minY * sy)
            // A little of what is round it, for the resampling to hold on to:
            // more where it is shrunk, which is softened first (below).
            let margin = max(8, (3 * Self.shrinkSoftness(sx, sy) / max(min(sx, sy), 0.01)).rounded(.up))
            let round = seen.insetBy(dx: -margin, dy: -margin).integral.intersection(whole)
            image = image.cropped(to: round == .null ? whole : round).clampedToExtent()
            let shift = shiftOntoThePixels(corner: .zero)
            if enlargesPhoto, shrinksByAveraging, Self.shrinksByArea(sx, sy),
               let shrunk = Self.areaShrunk(image, sx: sx, sy: sy,
                                            offset: CGPoint(x: onto.tx + shift.x, y: onto.ty + shift.y),
                                            clip: seen) {
                // Cut to the part shown by the average itself, at the part of
                // a pixel it starts on.
                image = shrunk
                shrinkShift = shift
            } else {
                if enlargesPhoto, sx > 1, sy > 0 {
                    image = image.applyingFilter("CILanczosScaleTransform", parameters: [
                        kCIInputScaleKey: sx,
                        kCIInputAspectRatioKey: sy / sx
                    ]).transformed(by: CGAffineTransform(translationX: onto.tx, y: onto.ty))
                } else if enlargesPhoto, sx > 0, sy > 0, Self.shrinkSoftness(sx, sy) > 0 {
                    image = Self.softenedToShrink(image, sx: sx, sy: sy)
                        .transformed(by: CGAffineTransform(translationX: onto.tx, y: onto.ty))
                } else {
                    image = image.transformed(by: onto)
                }
                image = image.cropped(to: CGRect(origin: .zero, size: target.size))
            }
        }
        let contentSize = seen.map { _ in target.size } ?? image.extent.size
        // Where the picture's corner is once it is scaled.
        let contentCorner = CGPoint(
            x: contentSize.width > 0 ? image.extent.minX * target.width / contentSize.width : 0,
            y: contentSize.height > 0 ? image.extent.minY * target.height / contentSize.height : 0)
        if contentSize.width > 0, contentSize.height > 0 {
            let sx = target.width / contentSize.width
            let sy = target.height / contentSize.height
            // A photo has no more detail to give, so wherever it is being
            // ENLARGED it is enlarged with the best resampling there is rather
            // than the plain one an affine transform uses. That is what an export at 2x
            // has always done to the whole picture, and it is why the capture
            // under a redline stays as clean as it was before the words on top
            // of it got sharp.
            if seen != nil {
                // Scaled above, with the part of it that is shown.
            } else if steadyRoom != .zero, abs(sx - 1) < 1e-6, abs(sy - 1) < 1e-6 {
                // Drawn at exactly the pixels it lands on: nothing to scale.
            } else if enlargesPhoto, plays, shrinksByAveraging, Self.shrinksByArea(sx, sy),
                      case let shift = shiftOntoThePixels(corner: contentCorner),
                      let shrunk = Self.areaShrunk(image, sx: sx, sy: sy, offset: shift, clip: image.extent) {
                // Shrunk where it plays: each pixel the average of what it
                // covers, on the frame's own pixels (`areaShrunk`), so it
                // glides and stays as crisp as a still.
                image = shrunk
                shrinkShift = shift
            } else if enlargesPhoto, plays, sx > 0, sy > 0, Self.shrinkSoftness(sx, sy) > 0 {
                // Where the average cannot run: softened first, by just
                // enough, so it glides (`softenedToShrink`). Clamped so the
                // softening does not fade its edge, and cut back after.
                let whole = image.extent
                image = Self.softenedToShrink(image.clampedToExtent(), sx: sx, sy: sy)
                    .cropped(to: whole.applying(CGAffineTransform(scaleX: sx, y: sy)))
            } else if enlargesPhoto, sx > 1, sy > 0 {
                // Clamped first: the resampling kernel reaches past the edge of
                // the bitmap, and without an edge to hold on to it fades the
                // outermost pixels towards transparent, which shows up as a
                // soft rim around a capture. Cropped back afterwards so the
                // picture is exactly the size the frame asked for.
                let target = image.extent.applying(CGAffineTransform(scaleX: sx, y: sy))
                image = image.clampedToExtent()
                    .applyingFilter("CILanczosScaleTransform", parameters: [
                        kCIInputScaleKey: sx,
                        kCIInputAspectRatioKey: sy / sx
                    ])
                    .cropped(to: target)
            } else {
                image = image.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
            }
        }

        // What a MASK cuts out of this layer's box. Circle-shaped callouts max
        // it out (capsule on non-square boxes); everything else takes the
        // style's radius. The extent here is already frame-sized, so the radius
        // is in box space.
        let maskRadii: CornerRadii
        if case .zoomCallout(let callout) = layer.content {
            // A callout's circle is one number by construction, so it stays one.
            maskRadii = CornerRadii(callout.effectiveCornerRadius(
                boxSize: image.extent.size, styleRadius: layer.style.cornerRadius))
        } else if layer.isModel {
            // An object, not a box: nothing is ever cut off it.
            maskRadii = .none
        } else {
            maskRadii = layer.style.cornerRadii
        }
        // ...and what a RING round the box follows, which is not the same
        // question. A rectangle rounds by curving the outline it draws rather
        // than by being masked, so the style's radius is nought on one and a
        // border added to a rounded box came out a hard square frame with the
        // corners showing through (reported by the user, 2026-09-07). Its own
        // curve answers instead, and nothing is cut.
        //
        // The shape's numbers are stated in DOCUMENT POINTS — the rasterizer
        // draws from them into a box in points and the picture is magnified
        // after — so like `contentOutset` above they are restated in output
        // pixels here. The style's radius already is, having been magnified
        // with the frame it sits on.
        let shapeRadii = (layer.annotation?.boxCornerRadii(in: boxInPoints) ?? .none)
            .scaled(by: contentScale)
        let ringRadii = shapeRadii.isRound ? shapeRadii : maskRadii
        // ...and WHAT it follows, which on an ellipse is not a rectangle at
        // all: a border added to an oval used to come out as a square frame
        // round it (reported on the probe, 2026-09-08).
        let ringShape = layer.ringShape

        // Style: corner radius, then border — both follow the layer's box, and
        // both happen before the geometric transform so they rotate with it.
        // Text is exempt from the border: its border outlines the glyphs (done
        // in the rasterizer), not the box.
        // The layer's OWN box inside the picture: the whole extent normally,
        // and the middle of it where an outside stroke padded the bitmap. The
        // corner and the ring follow the box a person sees, never the padding.
        //
        // Where it plays, worked out rather than read back off the picture:
        // Core Image rounds the extent of a scaled picture out to whole
        // pixels, so the middle of one growing smoothly stepped by a quarter
        // of a pixel and the layer was put down that far off.
        let exact = (plays || steadyRoom != .zero) && contentSize.width > 0 && contentSize.height > 0
            && !image.extent.isInfinite && !image.extent.isNull
        let drawn = exact ? CGRect(origin: CGPoint(x: contentCorner.x + shrinkShift.x,
                                                   y: contentCorner.y + shrinkShift.y),
                                   size: target.size) : image.extent
        let box = outset == .zero ? drawn
            : drawn.insetBy(dx: outset.width, dy: outset.height).offsetBy(dx: -inkShift.x, dy: -inkShift.y)
        image = rounded(image, box: box, radii: maskRadii, keepingOutside: outset != .zero)
        // Every ring round this layer's BOX, in the order the Effects list
        // holds them. On a label that is only the borders whose row says they
        // follow its frame: the ones following the letters were baked into the
        // words above, and drawing those again as a box would put a frame round
        // a label nobody asked for (`BorderFollows.swift`).
        image = borderEffects(image, box: box, radii: ringRadii, shape: ringShape,
                              outline: followedOutline(of: layer, contentScale: contentScale,
                                                       store: store),
                              scale: contentScale, borders: layer.ringedBorders)
        image = materialShaded(image, layer: layer, in: document, turn: space?.turn.m)

        // Style: blur, after the paint rather than before it, so the softness
        // takes the whole layer — what it draws, its rounded corner and its
        // ring together — instead of leaving a razor-sharp border round a
        // fuzzy shape. A photograph keeps its own edge; everything drawn fades
        // into the clear space around it (`blurred`).
        let isPhoto: Bool = { if case .image = layer.content { return true } else { return false } }()
        image = blurred(image, radius: layer.style.blurRadius, fadesEdges: !isPhoto)
        // Grain over what it paints, after the blur so the grain stays crisp.
        if let grain = layer.style.grain {
            image = GrainFilter.grained(image, amount: grain.amount, atMS: layer.drawnAtMS,
                                        linearLight: compositing == .linearLight,
                                        cell: GrainFilter.cell(forFrame: document.canvasSize))
        }

        // Skew & distort: the finished picture warped onto its four reshaped
        // corners, in its own plane, BEFORE its flat turn and its turn in
        // space, so both act on the reshaped picture (`LayerReshape.swift`).
        // Its middle stays the box's middle, which the turn and the placement
        // below are measured from.
        if let reshape = layer.shownReshape {
            image = reshaped(image, box: box, reshape: reshape)
            frostMask = frostMask.map { reshaped($0, box: box, reshape: reshape) }
        }

        // Geometric transform around the layer's center. LayerTransform angles are
        // defined in top-left model space; CI is y-up, so mirror the angular
        // components (conjugation by a vertical flip negates rotation and skew;
        // flips are unaffected).
        // How far the picture slides because the turn was taken about a point
        // that is not the middle of the box. Worked out here and spent below,
        // with the placement: a translation applied now would be undone by it,
        // because placement is measured from wherever the extent has ended up.
        var swing = CGPoint.zero
        if !layer.transform.isIdentity {
            var mirrored = layer.transform
            mirrored.rotation = -mirrored.rotation
            mirrored.skewX = -mirrored.skewX
            mirrored.skewY = -mirrored.skewY
            let center = exact ? CGPoint(x: box.midX, y: box.midY)
                : CGPoint(x: image.extent.midX, y: image.extent.midY)
            let turn = mirrored.affineTransform(around: center)
            image = image.transformed(by: turn)
            frostMask = frostMask?.transformed(by: turn)
            swing = swingOffPivot(layer, transform: mirrored)
        }

        // Position on canvas: the layer's center lands on the frame's center,
        // flipping from top-left model coords to CI bottom-left. Center-based so
        // rotated/skewed extents stay anchored where the frame is. Must happen
        // before the shadow, whose expanded extent would skew the centering.
        let frameCenterY = document.canvasSize.height - frame.midY
        //
        // Words drawn for the pixels they land on (`SteadyType.swift`) are put
        // on them by their box, whose middle is not their picture's.
        let middle = exact || steadyRoom != .zero
            ? CGPoint(x: box.midX, y: box.midY) : CGPoint(x: image.extent.midX, y: image.extent.midY)
        var lands = CGPoint(x: frame.midX - middle.x + swing.x, y: frameCenterY - middle.y + swing.y)
        if exact {
            // On the pixel it belongs on, not a millionth of one off it.
            if abs(lands.x - lands.x.rounded()) < 1e-4 { lands.x.round() }
            if abs(lands.y - lands.y.rounded()) < 1e-4 { lands.y.round() }
        }
        let placing = CGAffineTransform(translationX: lands.x, y: lands.y)
        image = image.transformed(by: placing)
        frostMask = frostMask?.transformed(by: placing)

        // Into space: the finished, placed picture warped onto the corners the
        // camera sees, after its 2D turn and before its shadow, so a shadow
        // falls from the turned card rather than turning with it, the same
        // bargain the 2D turn strikes (`Space3D.swift`).
        if let space, !facesCamera {
            guard let placed = placedInSpace(image, space, canvas: document.canvasSize,
                                             fadesEdges: !isPhoto, detail: seenDetail) else { return nil }
            image = slabbed(placed, layer: layer, space: space, canvasHeight: document.canvasSize.height,
                            in: document)
        }

        // The stand-in stops here: all it is for is the shape a shadow falls
        // from.
        if castStandIn { return image }

        // Style: shadow, then opacity last so it fades content, border and
        // shadow together. Text on a designed surface leaves its contrast halo
        // undrawn: a label on a control is not a caption over a screenshot.
        let silhouette = image
        let shadows = Self.castShadows(of: layer, onDesignedSurface: onDesignedSurface, space: space)
        let glows = layer.style.paintedGlows
        // A picture with nothing see-through in it casts the shadow of its
        // box, whatever it shows, so the shadow is cast from a stand-in that
        // is the same on every frame. Cast from the frame itself, a clip's
        // shadow was blurred afresh for every frame of a recording: about 4
        // of the 10 million pixels, and 5 of the 7.5ms on the GPU, that each
        // frame of the 6 minute reference edit drew. Core Image keeps the
        // stand-in's blur from one frame to the next, and the shadow is the
        // same within a level of 255 on a few edge pixels, because every step
        // on the way here treats coverage the same whatever colour it covers.
        let castFrom: CIImage? = (shadows + glows.filter(\.paints).map(\.asShadow))
            .contains(where: { $0.paints && $0.kind == .drop })
            ? opaqueCastStandIn(for: layer, store: store).flatMap { _ in
                ciImage(for: layer, origin: origin, in: document, store: store, backdrop: backdrop,
                        onDesignedSurface: onDesignedSurface, contentScale: contentScale,
                        magnifyNearest: magnifyNearest, space: space, projection: projection,
                        castStandIn: true, playing: playing)
            }
            : nil
        // A closed shape whose fill does not cover its inside (an outline, a
        // fill at nought) casts its inner glow and inner shadow across the
        // whole inside, read off the same layer drawn with its inside solid
        // (`InsideStandIn.swift`). Everything else reads off what it paints.
        let castsInside = shadows.contains { $0.paints && $0.kind == .inner }
            || glows.contains { $0.paints && $0.kind == .inner }
        let insideFrom: CIImage? = castsInside
            ? layer.insideStandIn.flatMap { solid in
                ciImage(for: solid, origin: origin, in: document, store: store, backdrop: backdrop,
                        onDesignedSurface: onDesignedSurface, contentScale: contentScale,
                        magnifyNearest: magnifyNearest, space: space, projection: projection,
                        castStandIn: true, playing: playing)
            }
            : nil
        image = shadowed(image, glows: glows, shadows: shadows, castFrom: castFrom,
                         insideFrom: insideFrom)
        let finished = glazed(faded(image, opacity: layer.style.opacity), silhouette: silhouette,
                              backdrop: backdrop, radius: layer.style.backgroundBlurRadius,
                              zoom: layer.style.backgroundBlurZoom)
        if let frostMask, let frost {
            return frosted(finished, mask: frostMask, backdrop: backdrop, frost: frost.look, radius: frost.radius)
        }
        return finished
    }

    /// A Glass chip's frost (`ChipLook.Frost`): the picture behind the chip,
    /// softened, a little richer, and veiled (dimmed under light words,
    /// lifted towards white under dark ones) so the see-through tint drawn
    /// over it keeps its words readable over any picture. Laid under the
    /// finished layer wherever `mask` (the plate) is.
    ///
    /// The veil acts on the working numbers, light or sRGB, which is what
    /// `InkPlate.glassFor` judges the tint against in both.
    private func frosted(_ drawn: CIImage, mask: CIImage, backdrop: CIImage,
                         frost: ChipLook.Frost, radius: CGFloat) -> CIImage {
        let pane = mask.extent
        guard !pane.isInfinite, !pane.isEmpty, radius > 0 else { return drawn }
        let reach = (radius * 3).rounded(.up)
        let sampled = backdrop.cropped(to: pane.insetBy(dx: -reach, dy: -reach))
        guard !sampled.extent.isEmpty else { return drawn }
        let scale = CGFloat(frost.lifts ? 1 - frost.amount : frost.amount)
        let bias = CGFloat(frost.lifts ? frost.amount : 0)
        let veiled = sampled.clampedToExtent()
            .applyingGaussianBlur(sigma: radius)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: Self.frostSaturation])
            .applyingFilter("CIColorClamp")
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: scale, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: scale, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: scale, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputBiasVector": CIVector(x: bias, y: bias, z: bias, w: 0),
            ])
            .cropped(to: pane)
        let glass = veiled.applyingFilter("CISourceInCompositing",
                                          parameters: [kCIInputBackgroundImageKey: mask])
        return drawn.composited(over: glass)
    }

    /// How much richer a Glass chip's frost is than the picture it frosts:
    /// a blur alone averages colours towards grey.
    static let frostSaturation: CGFloat = 1.5

    /// A shape whose fill drifts, at one moment: the mesh for that moment cut
    /// to the inside of the shape, and the shape's own line over it. Both cut
    /// and line come from rasters cached like any shape's (the fill painted
    /// plain white with the line left out, and the line with no fill), so a
    /// frame costs the mesh and two composites. Nil to fall back to the
    /// still picture.
    private func driftingFill(_ annotation: AnnotationContent, fill: Paint, atMS ms: Int,
                              size: CGSize, box: CGSize, bake: CGFloat,
                              contentScale: CGFloat) -> CIImage? {
        let variant = contentScale == 1 ? "" : "crisp"
        var inside = annotation
        inside.fill = Paint(hex: "#FFFFFF")
        inside.paint = Paint(hex: "#00000000")
        inside.headPaint = Paint(hex: "#00000000")
        guard let mask = raster(for: .annotation(inside), size: size, variant: variant + "|meshmask", rasterize: {
            AnnotationRasterizer.rasterize(inside, size: box, scale: bake)
        }) else { return nil }
        // The ramp is laid across the shape's own box, inside whatever room
        // the bitmap keeps for a line drawn past its edge, as a still
        // gradient is.
        let pad = annotation.strokeOutset * bake
        let area = mask.extent.insetBy(dx: pad, dy: pad)
        guard area.width >= 1, area.height >= 1,
              let mesh = fill.kind == .live
                ? LiveBackdropPainter.image(fill, size: area.size, atMS: ms)
                : MeshPainter.image(fill, size: area.size, atMS: ms) else { return nil }
        let painted = mesh.transformed(by: CGAffineTransform(translationX: area.minX, y: area.minY))
            .applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: mask])
            .cropped(to: mask.extent)
        guard annotation.strokeWidth > 0 else { return painted }
        var line = annotation
        line.fill = nil
        guard let edge = raster(for: .annotation(line), size: size, variant: variant, rasterize: {
            AnnotationRasterizer.rasterize(line, size: box, scale: bake)
        }) else { return painted }
        return edge.composited(over: painted)
    }

    // MARK: - Style pieces
    //
    // Shared by a leaf layer and a group: a leaf styles its own content in its
    // frame, a group styles the composite of everything inside it, in the box
    // its contents make. Same order either way — corners, border, blur,
    // shadow, opacity.

    /// Blur softens what the layer draws, and — like a shadow — the softness
    /// spreads PAST the layer's box instead of being sliced off at it.
    ///
    /// `fadesEdges` is the difference between a drawn thing and a photograph.
    /// A shape, a label, a group is an object: the clear space around it is
    /// part of its picture, so the blur fades the edges into it and the halo
    /// reaches out. Held to its own box instead, a solid rectangle came back
    /// byte for byte identical (there was nothing to fade into) and a circle's
    /// halo was cut off square at the drag box.
    ///
    /// A photo is the other case: its pixels ARE the picture and they stop
    /// dead at the frame, so it is blurred with its own edge held, the way
    /// every photo editor does it. Fading those edges would leave a pale rim
    /// round a capture somebody only wanted softened.
    private func blurred(_ image: CIImage, radius: CGFloat, fadesEdges: Bool) -> CIImage {
        guard radius > 0 else { return image }
        guard fadesEdges, !image.extent.isInfinite, !image.extent.isEmpty else {
            return image.clampedToExtent()
                .applyingGaussianBlur(sigma: radius)
                .cropped(to: image.extent)
        }
        // Three sigma covers a gaussian's visible tail: the same room
        // `LayerStyle.previewPadding` already reserves for a blur everywhere
        // else, so a drag sprite and a dirty rect are big enough for the halo
        // this leaves.
        let reach = (radius * 3).rounded(.up)
        return image.applyingGaussianBlur(sigma: radius)
            .cropped(to: image.extent.insetBy(dx: -reach, dy: -reach))
    }

    /// A picture placed on the canvas (y-up), softened by the camera's depth
    /// of field across the plane it is carried into space on. A plane square
    /// on to the camera is one depth, and one softness, exactly as before; a
    /// turned one is sharp along the line at the focus and softer with every
    /// point of depth away from it (`DepthOfFieldBlur`).
    private func focused(_ image: CIImage, field: FocusField, box: CGRect, canvasHeight: CGFloat,
                         fadesEdges: Bool) -> CIImage {
        let extent = image.extent
        guard !extent.isInfinite, !extent.isEmpty else { return image }
        let drawn = CGRect(x: extent.minX, y: canvasHeight - extent.maxY, width: extent.width, height: extent.height)
        guard field.varies(over: drawn) else {
            let radius = field.radius(at: CGPoint(x: box.midX, y: box.midY))
            guard radius > FocusField.leastVisibleRadius else { return image }
            return blurred(image, radius: CGFloat(radius), fadesEdges: fadesEdges)
        }
        return DepthOfFieldBlur.blurred(image, field: field, canvasHeight: canvasHeight, fadesEdges: fadesEdges)
    }

    /// How much richer the colour behind glass comes through: the mock's 180%.
    static let glassSaturation: CGFloat = 1.8

    /// How soft glass has to be before its colour is fully boosted, in
    /// points: below it the boost eases in with the blur.
    static let glassSaturationRamp: CGFloat = 4

    /// Frosted glass (`BlurKind.background`): the picture BEHIND the layer,
    /// softened, laid under the finished layer wherever it paints.
    ///
    /// `drawn` is the layer as it ends up, shadows and fade included;
    /// `silhouette` is its paint before either, which is where the glass goes.
    /// The glass is not faded with the layer: Opacity fades the paint, so a
    /// white pane at 74% over glass is the mock's `--glass` over its
    /// `backdrop-filter`, and a pane at nought is clear frosted glass. Any
    /// paint at all counts as the pane, however faint (a fill at 8% frosts as
    /// much as a solid one), the way a CSS box frosts its whole box.
    ///
    /// The backdrop is read wider than the pane and held at its own edge
    /// before blurring, as a lens does it (`LensFilter`), so the glass has no
    /// dark rim where the canvas stops.
    private func glazed(_ drawn: CIImage, silhouette: CIImage, backdrop: CIImage,
                        radius: CGFloat, zoom: Double = 100) -> CIImage {
        guard radius > 0 else { return drawn }
        let pane = silhouette.extent
        guard !pane.isInfinite, !pane.isEmpty else { return drawn }
        let reach = (radius * 3).rounded(.up)
        // What is behind, drawn larger about the pane's middle where the glass
        // zooms it: the footage behind a title slowly settling
        // (`BlurEffect.zoom`). Held at its own edge first, so a zoomed
        // picture never pulls the clear space past the canvas in.
        var behind = backdrop
        if zoom != 100, zoom > 0, !backdrop.extent.isInfinite {
            let factor = CGFloat(zoom / 100)
            behind = backdrop.clampedToExtent()
                .transformed(by: CGAffineTransform(translationX: -pane.midX, y: -pane.midY)
                    .concatenating(CGAffineTransform(scaleX: factor, y: factor))
                    .concatenating(CGAffineTransform(translationX: pane.midX, y: pane.midY)))
                .cropped(to: backdrop.extent)
        }
        let sampled = behind.cropped(to: pane.insetBy(dx: -reach, dy: -reach))
        guard !sampled.extent.isEmpty else { return drawn }
        // ...and richer, the way the design system's glass is everywhere it
        // appears (`--lg-blur-sm`: `saturate(180%) blur(12px)`): a blur alone
        // averages colours towards grey, and the boost gives them back. The
        // boost comes in with the first few points of softness, so glass
        // keyed down to nothing ends on the footage as it is rather than a
        // richer copy of it that snaps back the frame the blur reaches nought.
        let boost = 1 + (Self.glassSaturation - 1) * min(1, radius / Self.glassSaturationRamp)
        let softened = sampled.clampedToExtent()
            .applyingGaussianBlur(sigma: radius)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: boost])
            .cropped(to: pane.intersection(backdrop.extent))
        let mask = silhouette
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 16),
            ])
            .applyingFilter("CIColorClamp")
        let glass = softened.applyingFilter("CISourceInCompositing",
                                            parameters: [kCIInputBackgroundImageKey: mask])
        return drawn.composited(over: glass)
    }

    /// Clips to a rounded rect, which is also what makes a group with rounded
    /// corners clip what it holds.
    ///
    /// `keepingOutside` is for a shape whose own stroke is drawn PAST its box:
    /// rounding the box would cut that stroke off, so the mask is white
    /// everywhere outside the box as well and only the inside is rounded. It
    /// costs two filters, so it is asked for only where an outside stroke made
    /// the picture bigger than the box in the first place; everywhere else the
    /// rounded corner is what clips, which is what makes a rounded group clip
    /// what it holds.
    private func rounded(_ image: CIImage, box: CGRect, radii: CornerRadii,
                         keepingOutside: Bool = false) -> CIImage {
        guard radii.isRound else { return image }
        let mask = roundedRectImage(rect: box, radii: radii, color: .white)
        guard keepingOutside, !image.extent.isInfinite,
              !image.extent.insetBy(dx: 0.5, dy: 0.5).contains(box.insetBy(dx: -0.5, dy: -0.5))
        else {
            return mask.applyingFilter("CIMultiplyCompositing",
                                       parameters: [kCIInputBackgroundImageKey: image])
                .cropped(to: mask.extent)
        }
        let beyond = CIImage(color: .white).cropped(to: image.extent)
            .applyingFilter("CISourceOutCompositing", parameters: [
                kCIInputBackgroundImageKey: CIImage(color: .white).cropped(to: box)
            ])
        let full = mask.composited(over: beyond)
        return full.applyingFilter("CIMultiplyCompositing",
                                   parameters: [kCIInputBackgroundImageKey: image])
            .cropped(to: image.extent)
    }

    /// Every ring round the layer, in the order its Effects list holds them.
    ///
    /// There used to be TWO passes here: the layer's own Outline, from a width
    /// and colour stored on the style, and then the borders somebody added over
    /// the top of it. That was the second way to draw a line round a shape the
    /// user reported on 2026-09-07, so the layer's own ring became an entry in
    /// the list like any other and this is the one pass that draws them
    /// (`OutlineRetirement.swift`). Each carries its own width, colour and side
    /// of the edge (`LayerEffects.swift`, `BorderEffect`).
    ///
    /// Painted from the FOOT of the list upwards, so the entry nearest the top
    /// ends up nearest the eye — the same rule the shadows follow, and the
    /// whole meaning of the grip on the row.
    private func borderEffects(_ image: CIImage, box: CGRect, radii: CornerRadii,
                               shape: RingShape = .box, outline: PathContent? = nil,
                               scale: CGFloat = 1, borders: [BorderEffect]) -> CIImage {
        guard !borders.isEmpty else { return image }
        // Each ring goes round what its own row says it follows: the shape
        // (the outline, or the oval) or the box (`BorderFollows.swift`). A
        // layer that is only a box has neither, and every ring is its box.
        // An OPEN outline is a line rather than a shape: two sides and nothing
        // between them, so Inside, Center and Outside all name the one band
        // running down the middle of it, which is the answer the layer's own
        // edge has always given (`BorderEffect.ringOutset(aroundOpenLine:)`).
        // Before this, Inside asked to reach nowhere at all, an open path has
        // no fill for that to mean anything on, and the ring fell through to
        // the box below: a plain rectangle round a chevron, with no ink on the
        // chevron itself.
        let openLine = outline.map { !$0.isClosed } ?? false
        var result = image
        for border in borders.reversed() {
            let followsShape = border.follows == .shape
            result = ringed(result, box: box, radii: radii,
                            shape: followsShape ? shape : .box,
                            outline: followsShape ? outline : nil,
                            scale: scale, width: border.width,
                            outset: border.ringOutset(aroundOpenLine: followsShape && openLine),
                            paint: border.paint)
        }
        return result
    }

    /// One ring hugging the (possibly rounded) outline of `box`, `outset` past
    /// its edge and `width` thick inwards from there.
    ///
    /// The ring is one rounded rect with a smaller one cut out of it, and the
    /// position is nothing more than how far out the pair is pushed: inside
    /// keeps the outer edge on the box, centred puts it half a width past, and
    /// outside puts the ring's INNER edge on the box. An outside ring therefore
    /// makes the picture bigger, which is why the result is cropped to what the
    /// two of them cover rather than back to the layer's own box.
    ///
    /// `outset` is SIGNED, because a border can also stand off the edge going
    /// the other way: an inside ring offset ten points is drawn ten points
    /// further in, which is an outset of minus ten (`BorderPosition`). Pushing
    /// the pair in shrinks the corner radius by the same amount, exactly as
    /// pushing it out grows it, so an offset ring stays parallel to a rounded
    /// shape either way.
    private func ringed(_ image: CIImage, box: CGRect, radii: CornerRadii, shape: RingShape,
                        outline: PathContent? = nil, scale: CGFloat = 1,
                        width: CGFloat, outset: CGFloat, paint: Paint) -> CIImage {
        let outerRect = outset == 0 ? box : box.insetBy(dx: -outset, dy: -outset)
        // A ring offset so far in that there is no box left to hug is nothing
        // to draw rather than a null rect handed to a filter.
        guard !outerRect.isNull, outerRect.width > 0, outerRect.height > 0 else { return image }
        // An OUTLINE has a silhouette of its own, and a ring round it follows
        // that outline rather than the box it happens to fit in. Without this a
        // border added to anything curved came out as a hard rectangular frame
        // round it, which is what a rounded box turns into the moment it
        // becomes a path (`ShapeToPath.swift`).
        // An outline too big to bake falls through to the box below rather than
        // being skipped: a ring that quietly vanished on a big shape would be
        // worse than one drawn round its box.
        if let outline, outline.anchors.count >= 2 {
            // What a part of a group or an arrow's head draws can reach a
            // little past the box it is measured from, and the ring goes round
            // all of it rather than stopping at the box.
            let ink = outline.bounds
            let drawn = CGRect(x: box.minX + ink.minX * scale, y: box.maxY - ink.maxY * scale,
                               width: ink.width * scale, height: ink.height * scale)
            let reach = max(0, outset)
            let ringRect = drawn.isNull || drawn.isEmpty
                ? outerRect : outerRect.union(drawn.insetBy(dx: -reach, dy: -reach))
            if let ringed = ringedOutline(image, outline: outline, box: box, scale: scale,
                                          width: width, outset: outset, paint: paint,
                                          in: ringRect) {
                return ringed
            }
        }
        // An oval has no corners to round, so it is drawn as an oval rather
        // than as a rounded rect that would have to be a capsule to come close
        // and a square everywhere else (`RingShape.swift`).
        //
        // And it is drawn as the SAME OVAL a path would be: the oval turned
        // into its four Bezier arcs and swept by the same silhouette baker the
        // outline route above uses, so "eight points outside this shape" means
        // the offset curve here too rather than an oval inset inside another
        // one (`ovalRing`). Two ovals inset from each other are
        // only parallel on a circle; on a 2:1 oval they part company round the
        // diagonals, which showed both ways at once — the border drifting
        // nearer the curve on the flanks, and a trace of the background
        // surviving between the border and the fill (reported 2026-09-09,
        // still there after the seam fix).
        if shape == .ellipse {
            if scale > 0,
               let band = ovalRing(box: box, outset: outset, width: width,
                                   scale: scale, paint: paint, in: outerRect) {
                return laid(band.ink, outerMask: band.outer, innerMask: band.inner,
                            opacity: paintOpacity(paint), over: image, outerRect: outerRect)
            }
            // Too big to bake a silhouette for. The stroke below is a rougher
            // answer, but it is an OVAL: falling through to the box would put
            // a square frame round a round shape, which is the worse of the
            // two by a mile (reported on the probe, 2026-09-08).
            guard let oval = ellipseRing(in: outerRect, width: width, paint: paint)
            else { return image }
            // The oval's two silhouettes, so the ring can be LAID on the
            // picture rather than merely dropped over it (`laid`). A ring
            // asked for wider than there is room for fills the oval solid and
            // has no hole, exactly as `drawEllipseRing` draws it.
            let outerOval = filledEllipse(in: outerRect)
            let holeRect = outerRect.insetBy(dx: width, dy: width)
            let innerOval = holeRect.width > 0 && holeRect.height > 0
                ? filledEllipse(in: holeRect) : nil
            guard let outerOval else {
                return oval.composited(over: image).cropped(to: image.extent.union(outerRect))
            }
            return laid(oval, outerMask: outerOval, innerMask: innerOval,
                        opacity: paintOpacity(paint), over: image, outerRect: outerRect)
        }
        // A square box keeps square corners however far the ring is pushed out.
        // Growing a rounded rect by d grows its radius by d, which is the right
        // answer for a corner that IS round and the wrong one for a corner that
        // is not: it turned an 11pt ring round a sharp button into a lozenge
        // (found on the probe, 2026-09-07).
        let outerRadii = radii.grown(by: outset)
        // A flat ring is generated in its own colour, which is one filter and
        // no bitmap. A gradient one is generated white and the ramp poured
        // through it, because a box's edge can be a gradient — it was the
        // shape's own stroke before the Outline row left Appearance, and a
        // gradient edge somebody drew must not flatten (`OutlineRetirement`).
        //
        // Both shapes are generated in plain WHITE whatever the ring is
        // painted, because their alpha is doing two jobs: it is the ring's own
        // edge, and it is the coverage `laid` needs to work out how the ring
        // and the picture underneath share a pixel. A see-through paint baked
        // into the generator would make the second job read low.
        let outer = roundedRectMask(rect: outerRect, radii: outerRadii)
        let innerRect = outerRect.insetBy(dx: width, dy: width)
        var inner: CIImage?
        var band = outer
        // The rectangle the ring cannot reach: what is left of the inner shape
        // once its own corners are taken off it. Everything inside this is
        // picture and nothing else, which is what lets `laid` do its
        // arithmetic on four thin strips instead of the whole layer.
        var middle = CGRect.null
        if !innerRect.isNull, !innerRect.isEmpty {
            let innerRadii = outerRadii.grown(by: -width)
            let hole = roundedRectMask(rect: innerRect, radii: innerRadii)
            inner = hole
            band = outer.applyingFilter("CISourceOutCompositing",
                                        parameters: [kCIInputBackgroundImageKey: hole])
            let curve = innerRadii.fitted(in: innerRect.size).largest
            middle = innerRect.insetBy(dx: curve, dy: curve)
        }
        // A flat ring is poured its one colour, a gradient one its ramp; both
        // go through the same band, so the two kinds cannot drift apart.
        band = paint.isGradient ? poured(paint, through: band, in: outerRect)
                                : tinted(band, ciColor(hex: paint.hex))
        return laid(band, outerMask: outer, innerMask: inner,
                    opacity: paintOpacity(paint), over: image, outerRect: outerRect,
                    hole: middle)
    }

    /// The silhouette a ring hugs, DRAWN rather than generated.
    ///
    /// This looks like a needless second way to make a rounded rectangle, and
    /// it is the other half of the fix `laid` describes. Sharing a pixel out
    /// by area only works if both sides measure the same edge, and Core
    /// Image's rounded rectangle generator and the shape rasterizer do not
    /// quite agree: on the same 20 point corner they differ by up to nine
    /// parts in 255, which is small enough to look like nothing and big enough
    /// to leave the hairline the user reported. Filling the same path through
    /// Core Graphics, the way the shape itself is filled, matches it to the
    /// last bit.
    ///
    /// The bitmap is baked on WHOLE pixels and placed on whole pixels, so a
    /// ring whose box lands between two of them keeps its softness where it
    /// belongs rather than being smeared by a resample. Sizes are remembered,
    /// so a shape being dragged or a document being redrawn pays once.
    ///
    /// A ring too big to bake sensibly falls back to the generator: the corner
    /// is then a rounding error's worth of a very large picture, which nobody
    /// can see.
    private func roundedRectMask(rect: CGRect, radii: CornerRadii) -> CIImage {
        let bounds = rect.integral
        let pixelWidth = Int(bounds.width), pixelHeight = Int(bounds.height)
        guard rect.width > 0, rect.height > 0,
              pixelWidth > 0, pixelHeight > 0,
              pixelWidth * pixelHeight <= Self.maskBakeCap else {
            return roundedRectImage(rect: rect, radii: radii, color: .white)
        }
        let local = CGRect(x: rect.minX - bounds.minX, y: rect.minY - bounds.minY,
                           width: rect.width, height: rect.height)
        let key = MaskKey(pixelWidth: pixelWidth, pixelHeight: pixelHeight,
                          originX: local.minX, originY: local.minY,
                          radii: radii.fitted(in: rect.size))
        guard let baked = bakedMask(key, pixels: pixelWidth * pixelHeight, draw: {
            drawRoundedRect(pixelWidth: pixelWidth, pixelHeight: pixelHeight,
                            in: local, radii: key.radii)
        }) else {
            return roundedRectImage(rect: rect, radii: radii, color: .white)
        }
        return baked.transformed(by: CGAffineTransform(translationX: bounds.minX,
                                                       y: bounds.minY))
            .cropped(to: bounds)
    }

    /// One silhouette, drawn once and kept.
    ///
    /// The budget is in PIXELS rather than in entries: a hundred button-sized
    /// silhouettes cost less than one the size of a photograph, and it is the
    /// megabytes that matter.
    private func bakedMask(_ key: MaskKey, pixels: Int,
                           draw: () -> CIImage?) -> CIImage? {
        cacheLock.lock()
        let hit = maskCache[key]
        cacheLock.unlock()
        if let hit { return hit }
        guard let drawn = draw() else { return nil }
        cacheLock.lock()
        if maskCache[key] == nil {
            maskCache[key] = drawn
            maskOrder.append(key)
            maskPixels += pixels
            while maskPixels > Self.maskCachePixelCap, let oldest = maskOrder.first {
                maskOrder.removeFirst()
                if let gone = maskCache.removeValue(forKey: oldest) {
                    maskPixels -= Int(gone.extent.width * gone.extent.height)
                }
            }
        }
        cacheLock.unlock()
        return drawn
    }

    private func drawRoundedRect(pixelWidth: Int, pixelHeight: Int,
                                 in local: CGRect, radii: CornerRadii) -> CIImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: pixelWidth, height: pixelHeight,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        // `radii` is stated in the DOCUMENT's top-left space and drawn into
        // Core Image's bottom-left one, so the pairs swap over — the same turn
        // `roundedRectImage` makes.
        context.addPath(radii.flippedVertically.path(in: local))
        context.fillPath()
        guard let bitmap = context.makeImage() else { return nil }
        return CIImage(cgImage: bitmap)
    }

    /// A path's silhouette, pushed `reaching` OUT from its outline (or pulled
    /// that far in when the number is negative), as a white mask on Core
    /// Image's Y-up canvas.
    ///
    /// `reaching` is in OUTPUT PIXELS, the unit the ring's box and the bitmap
    /// are both in, because that is the unit a border arrives in: a magnified
    /// render restates every length in the style before anything is drawn
    /// (`DocumentMagnification`). The outline itself is the other way round —
    /// still in the layer's own points — which is what `scale` is for, and
    /// scaling the reach by it as well is the mistake this says out loud: at
    /// 2x it pushed the silhouette twice as far as asked, past the edge of the
    /// bitmap it was drawn into, and a border round a circle came back as an
    /// octagon with the corners cut off.
    ///
    /// This is what lets a ring follow a curve. Growing a shape by `d` is its
    /// outline swept by a disc of radius `d`, and a stroke twice that wide IS
    /// that sweep, so the offset curve comes out exact rather than guessed:
    /// a rounded corner of radius r pushed out by d becomes one of r + d, a
    /// circle of radius r becomes one of r + d, and every curve in between
    /// follows. Shrinking is the same sweep taken back OFF the shape.
    ///
    /// The joins are MITRED on purpose. A square corner pushed outwards stays
    /// square, which is the rule a rectangular ring has always followed; round
    /// joins would quietly curve every sharp corner in an icon the moment a
    /// border was added to it.
    ///
    /// An OPEN path has no inside, so its silhouette is the sweep alone: a
    /// ring round a line is a band running along it, and pulled inwards there
    /// is nothing left at all.
    ///
    /// Drawn through Core Graphics rather than generated, for the reason
    /// `roundedRectMask` gives: `laid` shares a pixel out by area, and that
    /// only works when both sides measure the same edge.
    /// One ring swept round `outline`, baked over `rect`; nil when the
    /// outline is too big to bake, so the caller falls back to the box.
    private func ringedOutline(_ image: CIImage, outline: PathContent, box: CGRect,
                               scale: CGFloat, width: CGFloat, outset: CGFloat, paint: Paint,
                               in rect: CGRect) -> CIImage? {
        guard let outer = pathSilhouette(outline, reaching: outset, box: box,
                                         scale: scale, in: rect) else { return nil }
        let inner = pathSilhouette(outline, reaching: outset - width, box: box,
                                   scale: scale, in: rect)
        var band = outer
        if let inner {
            band = outer.applyingFilter("CISourceOutCompositing",
                                        parameters: [kCIInputBackgroundImageKey: inner])
        }
        band = paint.isGradient ? poured(paint, through: band, in: rect)
                                : tinted(band, ciColor(hex: paint.hex))
        return laid(band, outerMask: outer, innerMask: inner,
                    opacity: paintOpacity(paint), over: image, outerRect: rect)
    }

    /// The outline a Border that follows the shape goes round on `layer`, in
    /// its own top-left points (`Layer.followedOutline`), or nil where its box
    /// is the answer. Only asked when a ring is there to draw.
    ///
    /// A path is its own outline and costs nothing. A picture's edge is kept
    /// by `PictureEdges` against the pixels themselves. Everything else is
    /// kept here against what it draws, so moving a group or dragging its
    /// border's Width merges its parts once rather than on every frame.
    private func followedOutline(of layer: Layer, contentScale: CGFloat,
                                 store: ImageStore) -> PathContent? {
        guard layer.ringedBorders.contains(where: { $0.follows == .shape }) else { return nil }
        let edge: (ImageRef) -> CGPath? = { PictureEdges.edge(for: $0, store: store) }
        switch layer.content {
        case .path(let path):
            return path
        case .text, .zoomCallout, .lens, .measure, .collage, .sound, .paint:
            return nil
        case .image:
            return layer.followedOutline(contentScale: contentScale, pictureEdge: edge)
        case .annotation(let annotation) where annotation.shape != .arrow && annotation.shape != .line:
            return nil
        case .annotation, .group:
            let key = FollowKey(content: layer.content, size: layer.localBounds.size,
                                scale: contentScale)
            cacheLock.lock()
            let hit = followCache[key]
            cacheLock.unlock()
            if let hit { return hit }
            let outline = layer.followedOutline(contentScale: contentScale, pictureEdge: edge)
            cacheLock.lock()
            if followCache.count >= 64 { followCache.removeAll() }
            followCache[key] = .some(outline)
            followedOutlinesMerged += 1
            cacheLock.unlock()
            return outline
        }
    }

    private func pathSilhouette(_ content: PathContent, reaching: CGFloat, box: CGRect,
                                scale: CGFloat, in rect: CGRect) -> CIImage? {
        let bounds = rect.integral
        let pixelWidth = Int(bounds.width), pixelHeight = Int(bounds.height)
        guard pixelWidth > 0, pixelHeight > 0,
              pixelWidth * pixelHeight <= Self.maskBakeCap else { return nil }
        // An OPEN path pulled inwards has nothing left: no inside to keep and
        // no sweep to add.
        guard content.isClosed || abs(reaching) > 0 else { return nil }
        // Kept, like every other silhouette: a ring is redrawn on every frame
        // of a drag, and a shape being MOVED is the same outline in the same
        // box each time. Reshaping one is a fresh outline each frame and so a
        // fresh bake, which is the same bargain the shape's own raster makes.
        let key = MaskKey(pixelWidth: pixelWidth, pixelHeight: pixelHeight,
                          originX: box.minX - bounds.minX, originY: box.maxY - bounds.minY,
                          radii: .none, outline: content, reach: reaching, scale: scale)
        guard let baked = bakedMask(key, pixels: pixelWidth * pixelHeight, draw: {
            drawPathSilhouette(content, reaching: reaching, scale: scale,
                               pixelWidth: pixelWidth, pixelHeight: pixelHeight,
                               originX: key.originX, originY: key.originY)
        }) else { return nil }
        return baked.transformed(by: CGAffineTransform(translationX: bounds.minX,
                                                       y: bounds.minY))
            .cropped(to: bounds)
    }

    private func drawPathSilhouette(_ content: PathContent, reaching: CGFloat, scale: CGFloat,
                                    pixelWidth: Int, pixelHeight: Int,
                                    originX: CGFloat, originY: CGFloat) -> CIImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: pixelWidth, height: pixelHeight,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        // The outline is stated in the layer's own TOP-LEFT points and this
        // bitmap is a piece of a Y-UP canvas in output pixels, so it is scaled
        // and turned over on the way in — the same turn `drawRoundedRect`
        // makes with `flippedVertically`.
        var turn = CGAffineTransform(translationX: originX, y: originY)
            .scaledBy(x: scale, y: -scale)
        guard let shape = PathRasterizer.cgPath(content).copy(using: &turn) else { return nil }
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        if content.isClosed {
            context.addPath(shape)
            context.fillPath(using: content.fillRule == .evenOdd ? .evenOdd : .winding)
        }
        let sweep = abs(reaching)
        if sweep > 0 {
            let swept = shape.copy(strokingWithWidth: sweep * 2, lineCap: .round,
                                   lineJoin: .miter, miterLimit: 10)
            if reaching < 0 { context.setBlendMode(.clear) }
            context.addPath(swept)
            context.fillPath(using: .winding)
            context.setBlendMode(.normal)
        }
        guard let bitmap = context.makeImage() else { return nil }
        return CIImage(cgImage: bitmap)
    }

    /// `mask`'s shape, in one flat colour.
    private func tinted(_ mask: CIImage, _ color: CIColor) -> CIImage {
        CIImage(color: color).cropped(to: mask.extent)
            .applyingFilter("CISourceInCompositing",
                            parameters: [kCIInputBackgroundImageKey: mask])
    }

    /// How solid a ring's paint is, 0 for invisible and 1 for opaque.
    ///
    /// A flat colour says so itself. A ramp is taken at its CLEAREST stop,
    /// which for the ordinary ring — every stop opaque — is 1, and for a ramp
    /// that fades out keeps what is under the ring rather than rubbing it away
    /// where the paint cannot cover it.
    private func paintOpacity(_ paint: Paint) -> CGFloat {
        if !paint.isGradient { return CGFloat(RGBA(hex: paint.hex)?.a ?? 1) }
        let alphas = paint.stops.map { RGBA(hex: $0.hex)?.a ?? 1 }
        return CGFloat(alphas.min() ?? 1)
    }

    /// One filled oval covering `rect`, as a white mask.
    ///
    /// Drawn by the ring baker with a width nothing can fit inside, which is
    /// the branch that fills the oval solid, so the fill and the ring that
    /// rides it come off the same curve and the same cache.
    private func filledEllipse(in rect: CGRect) -> CIImage? {
        guard let mask = ellipseRingMask(size: rect.size,
                                         width: max(rect.width, rect.height)) else { return nil }
        return mask.transformed(by: CGAffineTransform(translationX: rect.midX - mask.extent.midX,
                                                      y: rect.midY - mask.extent.midY))
    }

    /// A ring laid ON the picture underneath, rather than simply dropped OVER
    /// it.
    ///
    /// Dropping it over was the bug the user reported on 2026-09-09, twice
    /// over: a hairline of the FILL along the outside of an inner border, and
    /// a hairline of the BACKGROUND along the inside of an outside border.
    /// Both come from the same arithmetic. Where the ring's own soft edge
    /// lands on a soft edge in the picture, ordinary compositing multiplies
    /// the two coverages instead of letting them meet: half a pixel of ring
    /// over half a pixel of fill leaves a quarter of a pixel of fill showing
    /// past the ring, and half a pixel of ring beside half a pixel of fill
    /// leaves a quarter of a pixel of neither, which is a hole the background
    /// shines through.
    ///
    /// So the pixel is shared out by AREA instead. A ring sits in a band
    /// between two silhouettes, and the picture underneath is taken to fill
    /// that pixel from the INSIDE out — true of every shape a ring goes round,
    /// since the ring hugs the shape's own edge. That gives the picture's
    /// share of the pixel directly:
    ///
    ///     under = min(max(0, a - inner), outer - inner)   // it lies in the band
    ///     left  = 1 - opacity * under / a                 // and the paint covers it
    ///
    /// which is the whole fix. An inner border makes `under` the shape's whole
    /// coverage, so nothing of the fill is left to leak outside it; an outside
    /// border makes it nought, so the fill keeps every scrap of its edge and
    /// the ring's own share of the pixel sits beside it rather than over it.
    /// The two are then ADDED, because they share the pixel and do not overlap.
    ///
    /// `opacity` is what stops this rubbing out what a SEE-THROUGH ring is
    /// meant to show: a ring painted at half strength keeps half the picture
    /// under its band, exactly as it did before.
    ///
    /// ## Only the band pays for it
    ///
    /// All of that is about ten filters, and a ring lands on a thin strip of a
    /// picture that can be twelve megapixels. Everywhere outside the band the
    /// arithmetic is an IDENTITY: there is no ring there, so `under` is nought,
    /// the picture keeps the whole pixel and the answer is the picture. So the
    /// filters are run only where the band can be — four strips round `hole`,
    /// the rectangle known to be wholly inside the ring — and everywhere else
    /// the picture is passed straight through untouched (`ringStrips`).
    ///
    /// The strips land on whole pixels and are added back together, so the
    /// join cannot show; `hole` empty means the caller does not know one, and
    /// the whole rectangle is done exactly as it was. `ringStrips` and the
    /// note on the last line of this method are the two things that make it
    /// exact, and each of them was a seam that came back at 2.75x zoom.
    ///
    /// Asking Core Image for a picture in pieces does cost one unit of
    /// eight-bit rounding, since a chain asked for whole runs as a single
    /// kernel and one asked for in pieces goes through a buffer. Measured
    /// across flat, see-through and gradient rings, inside, centred and
    /// outside, at four zooms, the worst any pixel moves is 2 parts in 255
    /// (`BorderBandRenderTests`) — against a seam that showed as a whole
    /// hairline of the wrong colour, and the same rounding every layer
    /// composite in the app already carries.
    private func laid(_ band: CIImage, outerMask: CIImage, innerMask: CIImage?,
                      opacity: CGFloat, over image: CIImage, outerRect: CGRect,
                      hole: CGRect = .null) -> CIImage {
        let extent = image.extent.union(outerRect)
        // Nothing to share out a pixel of: an unbounded picture has no edge to
        // meet, so it takes the plain composite it always took.
        guard !extent.isInfinite, !extent.isNull, !extent.isEmpty else {
            return band.composited(over: image).cropped(to: extent)
        }
        // Every one of these is an OPAQUE grey reaching everywhere, never a
        // grey cropped to the picture. A cropped one is see-through past its
        // edge, and the blend filters below then have two half-there operands
        // to reconcile instead of two numbers to subtract, which is exactly
        // the row where the ring meets the world and exactly where being
        // wrong shows. Outside the picture the numbers are simply nought,
        // which is the truth anyway.
        let a = coverage(of: image)
        let outer = coverage(of: outerMask)
        let inner = innerMask.map { coverage(of: $0) } ?? CIImage(color: .black)
        let past = clampedDifference(a, minus: inner)
        let room = clampedDifference(outer, minus: inner)
        var under = past.applyingFilter("CIDarkenBlendMode",
                                        parameters: [kCIInputBackgroundImageKey: room])
        if opacity < 1 { under = dimmed(under, by: opacity) }
        // What FRACTION of the picture the ring takes, rather than how much:
        // the picture is then simply held back by that much, which scales its
        // colour and its coverage together and never has to take it apart.
        // A pixel the picture does not reach divides nought by nought, which
        // this filter answers with one, and nought held back by any amount is
        // still nought.
        let taken = a.applyingFilter("CIDivideBlendMode",
                                     parameters: [kCIInputBackgroundImageKey: under])
        let left = clampedDifference(CIImage(color: .white), minus: taken)
        let picture = image.applyingFilter("CISourceInCompositing",
                                           parameters: [kCIInputBackgroundImageKey: stencil(left)])
            .cropped(to: extent)
        let shared = band.applyingFilter("CIAdditionCompositing",
                                         parameters: [kCIInputBackgroundImageKey: picture])
        let strips = laysRingsOverTheWholePicture ? []
                                                  : Self.ringStrips(outer: outerRect, hole: hole)
        guard !strips.isEmpty else { return shared.cropped(to: extent) }
        // Each strip is asked for on its own, which is the whole point: Core
        // Image works out what it has to compute from what it is asked for, so
        // the middle of the picture is never put through the arithmetic above.
        //
        // They are ADDED back together, not laid over each other. The strips
        // tile the band, and a layer that lands between two pixels of the
        // canvas is sampled rather than copied, so the pixel the join runs
        // through arrives as a share of one strip and the rest of the other:
        // added, those shares come to the whole pixel, which is the picture
        // the band was cut out of. Laid over each other instead they come to
        // less than one and the layer goes see-through along the join, which
        // is how the seam came back along the middle of a box at 2.75x zoom.
        var confined = shared.cropped(to: strips[0])
        var covered = CIImage(color: .white).cropped(to: strips[0])
        for strip in strips.dropFirst() {
            confined = shared.cropped(to: strip)
                .applyingFilter("CIAdditionCompositing",
                                parameters: [kCIInputBackgroundImageKey: confined])
            covered = CIImage(color: .white).cropped(to: strip)
                .applyingFilter("CIAdditionCompositing",
                                parameters: [kCIInputBackgroundImageKey: covered])
        }
        // The strips REPLACE the picture rather than sitting over it: inside
        // the band the answer already holds the picture's own share of every
        // pixel, and dropping it over the picture again would count that share
        // twice. `covered` is cut from the same four rectangles, so the two
        // cannot disagree about where the join is.
        //
        // And the result is DRAWN OUT into a picture of its own rather than
        // left as a recipe for whatever comes next to fold into itself. The
        // strips only line up on the grid they were cut on: left as a recipe,
        // the turn or the placement that follows samples each strip
        // separately and the join comes out half there, which is the seam
        // again. Drawn once, what follows samples one picture. It is also by
        // some way the faster of the two — 35ms to 26ms on the twelve-
        // megapixel benchmark — because everything downstream reads a picture
        // instead of running the band again.
        //
        // Cut to the layer by a filter rather than only by a crop, before it is
        // drawn out. A drawn-out picture is drawn over whatever area the next
        // step asks of it, and a crop in front of it does not hold there: when
        // the picture underneath was held at its own edge to be enlarged (a
        // magnifier, any photo blown up), its edge pixels came back stretched
        // to the end of the canvas. A square magnifier with a ring smeared its
        // edges across the whole screenshot that way, and dragging it left the
        // smear behind in patches (reported by the user, 2026-10-12;
        // `LensDragSmearTests`). The white box is cut on whole pixels: a layer
        // ending part way through a pixel already has that pixel's share right.
        return confined.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: image,
            kCIInputMaskImageKey: covered
        ]).applyingFilter("CISourceInCompositing", parameters: [
            kCIInputBackgroundImageKey: CIImage(color: .white).cropped(to: extent.integral)
        ]).cropped(to: extent).insertingIntermediate()
    }

    /// `hole` shrunk to the whole pixels that lie inside it, or nil when there
    /// are none. Both halves of the split measure the hole this way, so they
    /// agree about where the join is to the pixel.
    private static func wholePixels(_ hole: CGRect) -> CGRect? {
        guard !hole.isNull, !hole.isEmpty else { return nil }
        let left = hole.minX.rounded(.up), right = hole.maxX.rounded(.down)
        let bottom = hole.minY.rounded(.up), top = hole.maxY.rounded(.down)
        guard right > left, top > bottom else { return nil }
        return CGRect(x: left, y: bottom, width: right - left, height: top - bottom)
    }

    /// Test hook: lays every ring over the WHOLE picture, the way it was done
    /// before the band was confined. The two must draw the same pixels, which
    /// is what `BorderBandRenderTests` checks, one border at a time.
    var laysRingsOverTheWholePicture = false

    /// How far the strips reach PAST the ring's own rectangle, in pixels.
    ///
    /// The outermost join is a hard edge, and a layer that lands between two
    /// pixels of the canvas is sampled rather than copied, which smears a hard
    /// edge across a pixel. Pushed clear of the ring, that smear lands off the
    /// picture where nothing is left to smear; sitting on the ring's own
    /// outline it put the seam back along the top of a box at 2.75x zoom, half
    /// ring and half fill.
    static let ringStripSlack: CGFloat = 2

    /// Everything in `outer` that is not in `hole`, as up to four rectangles
    /// on whole pixels: the top, the bottom and the two sides of the ring's
    /// band.
    ///
    /// `hole` is a rectangle known to be wholly INSIDE the ring, so the strips
    /// are guaranteed to hold every pixel the ring can touch. It is shrunk to
    /// whole pixels before it is cut out, so a strip never lands between two
    /// of them and nothing is resampled.
    ///
    /// The four TILE the band: they cover every pixel of it and no pixel
    /// twice, which is what lets them be added back together (`laid`).
    ///
    /// Empty means "do the whole rectangle": no hole, a hole too small to be
    /// worth the extra passes, or a ring so thick there is no middle left.
    static func ringStrips(outer: CGRect, hole: CGRect) -> [CGRect] {
        let box = outer.integral.insetBy(dx: -ringStripSlack, dy: -ringStripSlack)
        guard !box.isNull, !box.isEmpty, let inner = wholePixels(hole) else { return [] }
        let middle = inner.intersection(box)
        guard !middle.isNull, middle.width > 0, middle.height > 0 else { return [] }
        // A hole smaller than this saves less than the extra passes the join
        // costs, so the whole rectangle is cheaper. A ring round a button is
        // in this bracket; a ring round a card or a screen is not.
        guard middle.width * middle.height >= box.width * box.height / 4,
              middle.width * middle.height >= 64 * 64 else { return [] }
        var strips: [CGRect] = []
        if middle.maxY < box.maxY {
            strips.append(CGRect(x: box.minX, y: middle.maxY,
                                 width: box.width, height: box.maxY - middle.maxY))
        }
        if middle.minY > box.minY {
            strips.append(CGRect(x: box.minX, y: box.minY,
                                 width: box.width, height: middle.minY - box.minY))
        }
        if middle.minX > box.minX {
            strips.append(CGRect(x: box.minX, y: middle.minY,
                                 width: middle.minX - box.minX, height: middle.height))
        }
        if middle.maxX < box.maxX {
            strips.append(CGRect(x: middle.maxX, y: middle.minY,
                                 width: box.maxX - middle.maxX, height: middle.height))
        }
        return strips
    }

    /// An image's alpha as a plain opaque grey, so the blend filters below can
    /// do arithmetic on coverage rather than on pictures.
    private func coverage(of image: CIImage) -> CIImage {
        image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1)
        ])
    }

    /// `left` less `right`, never below nought — both stated as opaque greys.
    private func clampedDifference(_ left: CIImage, minus right: CIImage) -> CIImage {
        right.applyingFilter("CISubtractBlendMode",
                             parameters: [kCIInputBackgroundImageKey: left])
    }

    /// An opaque grey read back as a SHAPE: white, covering as much of each
    /// pixel as the grey was bright. What `CISourceInCompositing` needs, since
    /// it cuts by alpha and nothing else.
    private func stencil(_ gray: CIImage) -> CIImage {
        gray.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputAVector": CIVector(x: 1, y: 0, z: 0, w: 0),
            "inputBiasVector": CIVector(x: 1, y: 1, z: 1, w: 0)
        ])
    }

    /// An opaque grey scaled by `factor`, alpha left alone.
    private func dimmed(_ gray: CIImage, by factor: CGFloat) -> CIImage {
        gray.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: factor, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: factor, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: factor, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)
        ])
    }

    /// `paint`'s ramp, laid into the shape `mask` draws and nowhere else.
    ///
    /// The ramp is baked in the ring's own box so it runs across the ring the
    /// way it runs across a shape, and drawn top-left down like everything else
    /// that is drawn rather than composited, so an angle means the same thing
    /// here as it does on a fill.
    private func poured(_ paint: Paint, through mask: CIImage, in rect: CGRect) -> CIImage {
        guard let ramp = gradientImage(paint, in: rect) else { return mask }
        return ramp.applyingFilter("CISourceInCompositing",
                                   parameters: [kCIInputBackgroundImageKey: mask])
    }

    /// A bitmap of `paint`'s ramp filling `rect`, in the document's own points.
    private func gradientImage(_ paint: Paint, in rect: CGRect) -> CIImage? {
        let width = Int(rect.width.rounded()), height = Int(rect.height.rounded())
        guard width >= 1, height >= 1,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        // Top-left down, the way every other painted gradient in the app is
        // drawn (`AnnotationRasterizer`), so 135° runs the same way on an edge
        // as it does on the inside it surrounds.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        let box = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
        GradientPainter.fill(path: CGPath(rect: box, transform: nil), with: paint, in: context)
        guard let cg = context.makeImage() else { return nil }
        return CIImage(cgImage: cg)
            .transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))
    }

    /// The band a border makes round an OVAL, and the two silhouettes it sits
    /// between, as `laid` needs them.
    ///
    /// The oval is turned into the same four Bezier arcs `PathContent.ellipse`
    /// gives it and handed to the silhouette baker every PATH already uses, so a
    /// border round an oval and a border round that same oval turned into a
    /// path are one piece of code and cannot drift apart. Each silhouette is
    /// the shape swept outwards, or eaten inwards, by a distance — the offset
    /// curve, every point of which is exactly that far from the oval all the
    /// way round. An oval inset inside another oval is only that on a circle.
    ///
    /// The band is the outer silhouette with the inner one cut out of it, so
    /// the ink covers exactly the ground `laid` believes it covers. That is
    /// what closes the last of the seam: a stroke ridden round a middle oval
    /// covers slightly less than the masks say, and the difference is
    /// background showing through between the border and the fill.
    ///
    /// Nil when the oval is too big to bake a silhouette for, which is the
    /// caller's cue to fall back rather than to give up.
    private func ovalRing(box: CGRect, outset: CGFloat, width: CGFloat, scale: CGFloat,
                          paint: Paint, in rect: CGRect)
        -> (ink: CIImage, outer: CIImage, inner: CIImage?)? {
        // The outline is wanted in the layer's own points, with the box's
        // top-left at the origin: that is the frame `pathSilhouette` places
        // and scales from.
        let outline = PathContent.ellipse(in: CGRect(origin: .zero,
                                                     size: CGSize(width: box.width / scale,
                                                                  height: box.height / scale)))
        guard let outer = pathSilhouette(outline, reaching: outset, box: box,
                                         scale: scale, in: rect) else { return nil }
        let inner = pathSilhouette(outline, reaching: outset - width, box: box,
                                   scale: scale, in: rect)
        var band = outer
        if let inner {
            band = outer.applyingFilter("CISourceOutCompositing",
                                        parameters: [kCIInputBackgroundImageKey: inner])
        }
        band = paint.isGradient ? poured(paint, through: band, in: rect)
                                : tinted(band, ciColor(hex: paint.hex))
        return (band, outer, inner)
    }

    /// One oval ring filling `rect`, `width` thick inwards from its edge.
    ///
    /// The FALLBACK, for an oval so big that baking its silhouette is out of
    /// the question; `ovalRing` is what an oval's border is normally made of.
    /// Drawn as a STROKE down the middle of the ring rather than as one oval
    /// with a smaller one cut out of it, which is the nearer of the two rough
    /// answers: the stroke's edges at least curve away from the oval the way
    /// the offset curve does, where a second oval inset inside the first drifts
    /// by up to a twentieth of a width round the diagonals of a stretched one.
    /// It is still rough, and the trace of background it leaves against the
    /// fill is the whole reason `ovalRing` exists — at the sizes this branch
    /// answers for, a pixel of a 12-megapixel oval is far too small to see it.
    ///
    /// The shape is baked as a white mask and the colour laid into it, so an
    /// added border is the same colour here as it is round a box — the mask
    /// then caches across every colour and every layer that shares its size.
    private func ellipseRing(in rect: CGRect, width: CGFloat, paint: Paint) -> CIImage? {
        guard let mask = ellipseRingMask(size: rect.size, width: width) else { return nil }
        let placed = mask.transformed(
            by: CGAffineTransform(translationX: rect.midX - mask.extent.midX,
                                  y: rect.midY - mask.extent.midY))
        if paint.isGradient { return poured(paint, through: placed, in: placed.extent) }
        return CIImage(color: ciColor(hex: paint.hex)).cropped(to: placed.extent)
            .applyingFilter("CISourceInCompositing",
                            parameters: [kCIInputBackgroundImageKey: placed])
    }

    /// The oval ring as white ink on nothing, filling `size` from the origin.
    ///
    /// Cached: a ring is redrawn on every frame of a drag, and a bitmap the
    /// size of the layer's box is the one part of the composite that is not on
    /// the GPU. Moving a shape reuses its ring outright; only resizing one
    /// draws a new bitmap, at the cost of the shape's own raster, which is
    /// redrawn on the same frames for the same reason. Only a ring small
    /// enough to be worth keeping is kept, so one enormous oval cannot fill the
    /// cache with itself.
    ///
    /// A ring on a zoomed-in canvas is asked for at the zoom's own resolution,
    /// which is what keeps it hard-edged at 800%. Past `crispRasterCap` it is
    /// drawn smaller and blown up instead, exactly as a layer's content is
    /// (`crispScale`): a 12-megapixel oval at 8x would otherwise ask for a
    /// bitmap of three quarters of a gigabyte.
    private func ellipseRingMask(size: CGSize, width: CGFloat) -> CIImage? {
        guard size.width.isFinite, size.height.isFinite, width > 0,
              size.width >= 1, size.height >= 1 else { return nil }
        // `crispScale` walks a zoom back for the same reason, but it answers
        // for a layer being magnified; this is the picture as asked for, so
        // the ceiling is applied to it directly.
        let area = size.width * size.height
        let bake = area > Self.crispRasterCap ? (Self.crispRasterCap / area).squareRoot() : 1
        let pixelWidth = Int((size.width * bake).rounded())
        let pixelHeight = Int((size.height * bake).rounded())
        guard pixelWidth >= 1, pixelHeight >= 1 else { return nil }
        // Everything below is stated in the bitmap's own pixels, so the stroke
        // is drawn as thin as the picture it is drawn into.
        let inkWidth = width * bake
        let key = RingKey(pixelWidth: pixelWidth, pixelHeight: pixelHeight, width: inkWidth)

        let baked: CIImage
        cacheLock.lock()
        let hit = ringCache[key]
        cacheLock.unlock()
        if let hit {
            baked = hit
        } else {
            guard let drawn = drawEllipseRing(pixelWidth: pixelWidth, pixelHeight: pixelHeight,
                                              width: inkWidth) else { return nil }
            baked = drawn
            if pixelWidth * pixelHeight <= Self.ringCacheCap {
                cacheLock.lock()
                if ringCache[key] == nil {
                    ringCache[key] = drawn
                    ringOrder.append(key)
                    if ringOrder.count > Self.cacheCapacity {
                        ringCache[ringOrder.removeFirst()] = nil
                    }
                }
                cacheLock.unlock()
            }
        }
        guard bake < 1 else { return baked }
        return baked.transformed(by: CGAffineTransform(scaleX: size.width / CGFloat(pixelWidth),
                                                       y: size.height / CGFloat(pixelHeight)))
    }

    private func drawEllipseRing(pixelWidth: Int, pixelHeight: Int, width: CGFloat) -> CIImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: pixelWidth, height: pixelHeight,
                                      bitsPerComponent: 8, bytesPerRow: pixelWidth * 4,
                                      space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: CGFloat(pixelWidth), height: CGFloat(pixelHeight))
        let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        // The line the stroke rides is half a width in from the ring's outer
        // edge, so the ink lands exactly between `bounds` and `bounds` inset by
        // the width. Pulled thicker than there is room for, there is no middle
        // left to ride and the oval is simply filled solid.
        //
        // Which of the two it is, is decided by the HOLE — `bounds` pulled in
        // by the whole width — and NOT by the line the stroke would ride.
        // Those two part company for every ring at least half as thick as the
        // oval is narrow, and in that gap Core Graphics does not draw what the
        // arithmetic says: stroking an oval with a line wider than the oval
        // has room for makes an inner edge that folds through itself, and what
        // comes back is an empty bitmap rather than a solid one. That is what
        // rubbed the fill out of a red circle on the canvas while the same
        // document exported as a solid disc (reported 2026-09-14): the fill's
        // own silhouette is baked here, by asking for a ring nothing can fit
        // inside (`filledEllipse`), and a box whose size rounded UP to a whole
        // pixel left a sliver of middle for the stroke to ride — so the
        // silhouette came back blank, and the border's ring took every pixel
        // the fill should have kept (`laid`).
        let hole = bounds.insetBy(dx: width, dy: width)
        if hole.width > 0, hole.height > 0 {
            let path = bounds.insetBy(dx: width / 2, dy: width / 2)
            context.setStrokeColor(white)
            context.setLineWidth(width)
            context.addEllipse(in: path)
            context.strokePath()
        } else {
            context.setFillColor(white)
            context.addEllipse(in: bounds)
            context.fillPath()
        }
        guard let cg = context.makeImage() else { return nil }
        return CIImage(cgImage: cg)
    }

    /// A white bitmap the size of a picture, wrapped the way `wrapped` wraps
    /// the picture itself. A bitmap and not a colour: Core Image works a
    /// crop and a clamp of a plain colour out as a hard edge, while a bitmap
    /// cut on a part pixel (a clip mid-zoom) keeps that edge pixel part
    /// covered, so a colour cast a shadow up to 21 levels apart from the
    /// frame's on the corners of a zoomed clip.
    private func standIn(width: Int, height: Int) -> CIImage {
        let key = width &* 100_003 &+ height
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if let hit = standIns[key] { return hit }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            return CIImage(color: .white).cropped(to: bounds)
        }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(bounds)
        guard let white = context.makeImage() else { return CIImage(color: .white).cropped(to: bounds) }
        let plain = CIImage(cgImage: white)
        let image = plain.clampedToExtent().cropped(to: plain.extent)
        // A canvas and an export at most, and a size or two in between.
        if standIns.count >= 3 { standIns.removeAll() }
        standIns[key] = image
        return image
    }

    /// Whether a layer's shadow can be cast from a stand-in for its picture:
    /// a bitmap (not a drawing, not a grained one) with nothing see-through
    /// in it. Every frame of a recording is: the frames a clip shows are
    /// decoded 4:2:0, which has no alpha (`MovieDecodeFormat`), and a bitmap
    /// stored without alpha says so itself. Nil when it cannot.
    private func opaqueCastStandIn(for layer: Layer, store: ImageStore) -> CGImage? {
        guard castsOpaqueShadowsFromAStandIn,
              case .image(let ref) = layer.content, layer.style.grain == nil,
              store.vector(for: ref) == nil, let cg = store.image(for: ref) else { return nil }
        let opaque: Bool
        switch cg.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: opaque = true
        default: opaque = layer.movie != nil
        }
        return opaque ? cg : nil
    }

    /// Every shadow the layer throws, in the order the Appearance list holds
    /// them: index 0 is the top of the list and therefore the one nearest the
    /// eye, so it is composited over the ones below it.
    ///
    /// A layer used to have one shadow. It has a list now, because a card wants
    /// a tight contact shadow AND a wide soft lift, and a field wants one cast
    /// into it (`docs/design/shape-parts.md`, "How the list grows"). A list of
    /// one drop shadow paints exactly what one shadow always painted.
    private func shadowed(_ image: CIImage, glows: [GlowEffect] = [],
                          shadows: [ShadowStyle], castFrom: CIImage? = nil,
                          insideFrom: CIImage? = nil) -> CIImage {
        // A glow IS a shadow with nowhere to fall, so it is drawn down this
        // same path rather than through a second halo engine that would have
        // to be kept in step with the first (`GlowEffect.asShadow`).
        let lit = glows.filter(\.paints).map(\.asShadow)
        let painted = shadows.filter(\.paints)
        guard !painted.isEmpty || !lit.isEmpty else { return image }
        var result = image
        // Inside first, so what is cast INTO the layer is part of the layer by
        // the time anything is thrown behind it. Reversed, so the entry nearest
        // the top of the list ends up on top of the others.
        //
        // Every one of these reads its silhouette off `result`, whose alpha is
        // the layer's own throughout: an inner cast is clipped back to the
        // silhouette, so it changes what the layer is COLOURED and never what
        // it covers. The one exception is `insideFrom`, a closed shape's whole
        // inside where its own fill leaves it uncovered: an outline's inner
        // glow lights the inside of the outline, as it would with a fill.
        for glow in lit.filter({ $0.kind == .inner }).reversed() {
            result = innerShadowed(result, shadow: glow, inside: insideFrom)
        }
        for shadow in painted.filter({ $0.kind == .inner }).reversed() {
            result = innerShadowed(result, shadow: shadow, inside: insideFrom)
        }
        // Then behind, nearest the eye first: each one goes UNDER what is
        // already there, so the last entry in the list ends up furthest back.
        // Every one of these casts from `image`, the layer as it was drawn, so
        // one halo is never a blurred copy of the halo before it.
        //
        // The glows go down before the shadows, which puts a halo in FRONT of
        // the shadow the same shape throws: a shadow is the thing furthest
        // back, and a glow buried under one is a glow you cannot see.
        // `castFrom` is the layer's shape when it has nothing see-through in
        // it: the same coverage as `image`, from a picture that does not
        // change frame to frame.
        let caster = castFrom ?? image
        for glow in lit where glow.kind == .drop {
            result = result.composited(over: cast(caster, shadow: glow))
        }
        for shadow in painted where shadow.kind == .drop {
            result = result.composited(over: cast(caster, shadow: shadow))
        }
        return result
    }

    /// A coverage picture painted in a scene shadow's colour at its opacity,
    /// exactly as `cast` paints a layer's shadow before it blurs it.
    private func sceneShadowTint(_ coverage: CIImage, colorHex: String, opacity: Double) -> CIImage {
        let color = ciColor(hex: colorHex, alpha: opacity)
        let tint = compositing == .sRGB ? 1 : color.alpha
        return coverage.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0, y: 0, z: 0, w: color.red * tint),
            "inputGVector": CIVector(x: 0, y: 0, z: 0, w: color.green * tint),
            "inputBVector": CIVector(x: 0, y: 0, z: 0, w: color.blue * tint),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: color.alpha)
        ])
    }

    /// The layer's silhouette tinted, spread, blurred and offset (model y-down
    /// → CI y-up). For a group the silhouette is the whole group, which is what
    /// makes a card cast one shadow instead of three.
    private func cast(_ image: CIImage, shadow: ShadowStyle) -> CIImage {
        let color = ciColor(hex: shadow.colorHex, alpha: shadow.opacity)
        // CIColorMatrix works on colour BEFORE it is multiplied by alpha, so
        // the colour goes in as it is written and the alpha does the fading.
        // Mixing the way the web does, that is exactly the shadow's colour.
        // Mixing in light keeps the numbers Current has always drawn with,
        // which fade the colour by the opacity a second time and then read it
        // as light: a navy shadow there comes out a washed grey-blue, and
        // changing it would change every coloured shadow Current has drawn.
        let tint = compositing == .sRGB ? 1 : color.alpha
        var silhouette = image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0, y: 0, z: 0, w: color.red * tint),
            "inputGVector": CIVector(x: 0, y: 0, z: 0, w: color.green * tint),
            "inputBVector": CIVector(x: 0, y: 0, z: 0, w: color.blue * tint),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: color.alpha)
        ])
        // Spread: grow/shrink the silhouette SHAPE before blurring. Dilate
        // (max) for positive spread, erode (min) for negative — distinct
        // from blur (softness) and offset (distance).
        if shadow.spread > 0 {
            silhouette = silhouette.applyingFilter("CIMorphologyMaximum",
                                                   parameters: ["inputRadius": shadow.spread])
        } else if shadow.spread < 0 {
            silhouette = silhouette.applyingFilter("CIMorphologyMinimum",
                                                   parameters: ["inputRadius": -shadow.spread])
        }
        return silhouette
            .applyingGaussianBlur(sigma: shadow.radius)
            .transformed(by: CGAffineTransform(translationX: shadow.offset.width,
                                               y: -shadow.offset.height))
    }

    /// The same shadow cast INTO the layer instead of behind it: what makes a
    /// field look pressed in rather than raised.
    ///
    /// Everything OUTSIDE the silhouette is what does the casting, so the band
    /// of darkness lands under whichever edge the shadow is thrown from. It is
    /// then clipped back to the silhouette, which is the whole difference from
    /// a drop shadow: an inner shadow never puts a pixel outside its layer.
    ///
    /// `inside`, when given, is what counts as the layer's inside in place of
    /// what it paints: a closed shape drawn with its inside solid.
    private func innerShadowed(_ image: CIImage, shadow: ShadowStyle, inside: CIImage? = nil) -> CIImage {
        let box = inside.map { image.extent.union($0.extent) } ?? image.extent
        guard !box.isInfinite, !box.isEmpty else { return image }
        let color = ciColor(hex: shadow.colorHex, alpha: shadow.opacity)
        // The layer's own alpha, as a mask: what is in, and how much.
        let mask = (inside ?? image).applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)
        ])
        // How far outside the layer the cast can start and still reach in.
        let reach = shadow.radius * 3 + max(abs(shadow.offset.width), abs(shadow.offset.height))
            + max(shadow.spread, 0) + 1
        let field = box.insetBy(dx: -reach, dy: -reach)
        // Everything the layer is not, in the shadow's colour.
        var outside = CIImage(color: color).cropped(to: field)
            .applyingFilter("CISourceOutCompositing", parameters: [kCIInputBackgroundImageKey: mask])
        // Spread pulls the darkness further in (or lets it back out), the same
        // number meaning the same thing as it does on a drop shadow.
        if shadow.spread > 0 {
            outside = outside.applyingFilter("CIMorphologyMaximum",
                                             parameters: ["inputRadius": shadow.spread])
        } else if shadow.spread < 0 {
            outside = outside.applyingFilter("CIMorphologyMinimum",
                                             parameters: ["inputRadius": -shadow.spread])
        }
        let inner = outside
            .applyingGaussianBlur(sigma: shadow.radius)
            .transformed(by: CGAffineTransform(translationX: shadow.offset.width,
                                               y: -shadow.offset.height))
            // Back inside the layer, softly, so a rounded corner or an
            // antialiased stroke keeps its own edge.
            .applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: mask])
        return inner.composited(over: image).cropped(to: box)
    }

    /// Fades the whole picture. For a group that is one fade for the group, not
    /// one per child, so overlapping pieces don't show through each other.
    private func faded(_ image: CIImage, opacity: Double) -> CIImage {
        guard opacity < 1 else { return image }
        let alpha = CGFloat(max(0, min(1, opacity)))
        return image.applyingFilter("CIColorMatrix", parameters: [
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: alpha)
        ])
    }

    // MARK: - Helpers

    /// How far the point a layer turns about sits from the middle of the box
    /// it would otherwise turn about, in the document's own top-left space.
    ///
    /// Nought for everything that is not hanging from a mount, which is every
    /// layer in every picture drawn before pivots existed.
    /// How one layer is carried into space: the move it makes, the camera
    /// it is seen through, the box its front is judged by, and how soft depth
    /// of field makes it.
    struct SpacePlacement {
        var turn: Affine3D
        var projection: Projection3D
        /// The layer's box on the canvas, top-left space.
        var box: CGRect
        var drawsBackFace: Bool
        /// The camera's depth of field across the layer's plane, in output
        /// pixels: nil where it blurs nothing. A turned layer is soft by the
        /// depth of each part of it, not by its middle's alone
        /// (`DepthOfField.swift`).
        var focus: FocusField?

        /// The most blur depth of field puts anywhere on the layer's box.
        var focusBlur: CGFloat { CGFloat(focus?.radii(over: box).upperBound ?? 0) }
    }

    /// The shadows a layer casts, from where it sits in depth: one pulled
    /// toward the viewer is further from the canvas, so its drop shadows fall
    /// further off and softer; one pushed back casts tighter ones
    /// (`DepthShadow`). Flat, they are exactly the layer's own.
    static func castShadows(of layer: Layer, onDesignedSurface: Bool, space: SpacePlacement?) -> [ShadowStyle] {
        let shadows = layer.drawnShadows(onDesignedSurface: onDesignedSurface)
        guard let space, !shadows.isEmpty else { return shadows }
        return DepthShadow.lifted(shadows, depth: Space3D.depth(of: space.box, through: space.turn))
    }

    /// Where `layer` is carried into space, or nil where it is drawn flat:
    /// nothing in the document is seen in space, or this layer is neither
    /// turned nor under a camera that has moved.
    private func placement(of layer: Layer, origin: CGPoint, in document: PhotonzDocument,
                           projection: Projection3D?, inherited: Affine3D?) -> SpacePlacement? {
        guard let projection else { return nil }
        let move = PhotonzDocument.joined(layer.spaceAffine(offset: origin), inherited)
        guard move != nil || !projection.leavesTheCanvasAlone else { return nil }
        let turn = move ?? .identity
        let box = (layer.isGroup ? layer.localBounds : layer.frame).offsetBy(dx: origin.x, dy: origin.y)
        // Inside a card that is carried into space itself, the card's plane
        // takes the blur for everything on it (`Projection3D.takesFocus`).
        // A real lens's depth of field is the thin lens's near its focus
        // (`SceneCamera.depthOfField`), on a piece it follows if it follows one.
        let focus = projection.takesFocus
            ? document.camera?.depthOfField(canvas: document.canvasSize,
                                            followDepth: document.camera?.lens?.follow.flatMap { document.focusDepth(of: $0) })
                .map { $0.field(through: turn) }
            : nil
        return SpacePlacement(turn: turn, projection: projection, box: box,
                              drawsBackFace: layer.turn3D?.drawsBackFace ?? true,
                              focus: focus)
    }

    /// Where words square on to the camera land, in place of warping their
    /// picture there: the plain magnification of `frame` the camera's view of
    /// it comes to. Nil for anything the camera sees at an angle, and for
    /// words wearing anything that is stated in the canvas's own units and
    /// would not grow with them (a softness, a ring, a crop).
    private func facedByTheCamera(_ layer: Layer, frame: CGRect, space: SpacePlacement,
                                  contentScale: CGFloat) -> CGRect? {
        // A solid is drawn through the camera already (`solidImage`).
        guard layer.text != nil, layer.text?.onPath == nil, !layer.isSolid, space.focusBlur <= 0.25,
              frame.width > 0, frame.height > 0,
              layer.transform.isIdentity, layer.shownReshape == nil, layer.crop == nil,
              layer.style.blurRadius == 0, layer.style.grain == nil, !layer.style.cornerRadii.isRound,
              layer.ringedBorders.isEmpty,
              let quad = Space3D.quad(of: frame, through: space.turn, space.projection),
              Space3D.facesViewer(quad) else { return nil }
        let seen = CGRect(x: quad[0].x, y: quad[0].y, width: quad[1].x - quad[0].x, height: quad[3].y - quad[0].y)
        let factor = seen.width / frame.width
        // The same size both ways, upright, all four corners where that puts
        // them, and not a picture too big to keep.
        guard factor > 0, abs(seen.height - frame.height * factor) < 1e-3,
              hypot(quad[2].x - seen.maxX, quad[2].y - seen.maxY) < 1e-3,
              abs(quad[1].y - seen.minY) < 1e-3, abs(quad[3].x - seen.minX) < 1e-3,
              seen.width * seen.height <= Self.crispRasterCap else { return nil }
        return seen
    }

    /// Whether a card whose corners the camera puts at `corners` comes
    /// anywhere near a picture of `canvas`: within twice the picture's longer
    /// side of it on every side. Nothing further off is brought into view by
    /// the turn of a group about a point on the picture or by a shadow.
    ///
    /// Its smear is not asked: a card this far off is one nearly up against
    /// the camera, and the moments of its shutter fold its quad back over the
    /// picture at a few hundredths of its width, which is the very warp Core
    /// Image refused the frame for (the reel's opening at 2.433 s).
    static func landsNearThePicture(_ corners: [CGPoint], canvas: CGSize) -> Bool {
        guard canvas.width > 0, canvas.height > 0, !corners.isEmpty,
              corners.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return true }
        let margin = 2 * max(canvas.width, canvas.height)
        let near = CGRect(origin: .zero, size: canvas).insetBy(dx: -margin, dy: -margin)
        let xs = corners.map(\.x), ys = corners.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max()
        else { return true }
        // Overlap by hand: a card seen exactly edge on is a line, and an empty
        // rectangle never "intersects" anything.
        return minX <= near.maxX && maxX >= near.minX && minY <= near.maxY && maxY >= near.minY
    }

    /// A layer's finished picture, placed on the canvas (Core Image's y-up
    /// space), carried into space: blurred by its distance from the focus,
    /// then warped so each corner of the picture lands where the camera sees
    /// it. Nil where the layer is not drawn: it has turned its back and does
    /// not show it, or it has come up to the camera.
    ///
    /// A flat card seen in perspective is exactly a plane-to-plane map, so
    /// four corners decide every pixel of it and one perspective warp is the
    /// whole of the drawing: no slicing, no approximation.
    ///
    /// `detail` is how much finer than its box the picture holds detail (a
    /// model or device drawn at the size the camera sees it, `seenPart`). Core
    /// Image draws a warp's input into a picture of its own first, at the
    /// input's own scale, so a picture handed over at its box's size loses
    /// whatever finer detail it had before the warp enlarges it: it is
    /// handed over that much bigger, its corners landing where they did.
    private func placedInSpace(_ image: CIImage, _ space: SpacePlacement, canvas: CGSize,
                               fadesEdges: Bool, detail: CGFloat = 1) -> CIImage? {
        let canvasHeight = canvas.height
        guard let front = Space3D.quad(of: space.box, through: space.turn, space.projection) else { return nil }
        if !space.drawsBackFace, !Space3D.facesViewer(front) { return nil }
        var picture = image
        if let field = space.focus {
            picture = focused(picture, field: field, box: space.box, canvasHeight: canvasHeight,
                              fadesEdges: fadesEdges)
        }
        // A clear pixel round the edge, so the warp's sampling fades the edge
        // instead of cutting it with a saw.
        let extent = picture.extent.integral.insetBy(dx: -2, dy: -2)
        guard !extent.isInfinite, !extent.isNull, extent.width >= 1, extent.height >= 1 else { return nil }
        // Magnified BEFORE it is padded: Core Image takes an enlargement
        // sitting directly under a warp into the warp's own sampling and
        // draws what is below it at its own scale, which is the loss this
        // is here to stop. Padded at the finer scale, the warp's input is
        // drawn at it.
        if detail > 1 {
            picture = picture.transformed(by: CGAffineTransform(scaleX: detail, y: detail))
        }
        let scaled = extent.applying(CGAffineTransform(scaleX: max(detail, 1), y: max(detail, 1)))
        picture = picture.composited(over: CIImage(color: .clear).cropped(to: scaled))
        // The extent's corners in the document's top-left space, carried, and
        // brought back to y-up.
        func landed(_ x: CGFloat, _ y: CGFloat) -> CIVector? {
            let topLeft = CGPoint(x: x, y: canvasHeight - y)
            guard let p = space.projection.project(space.turn.apply(Point3D(topLeft))) else { return nil }
            return CIVector(x: p.x, y: canvasHeight - p.y)
        }
        guard let topLeft = landed(extent.minX, extent.maxY),
              let topRight = landed(extent.maxX, extent.maxY),
              let bottomRight = landed(extent.maxX, extent.minY),
              let bottomLeft = landed(extent.minX, extent.minY) else { return nil }
        // A card nearly edge on to the camera lands its corners hundreds of
        // thousands of pixels away, and Core Image, asked to warp it, can
        // refuse the WHOLE frame ("memory requirement too big") rather than
        // the card: the export then wrote the frame before again, a stutter
        // in the middle of a move (the Photonz reel's opening at 2.43 s,
        // task a-4k-export-never-shows-the-same-frame-twice-in). All four
        // corners in front of the camera make the card exactly the quad they
        // draw, so one that lands wholly clear of the picture shows nothing
        // and is left out. The margin is generous, so a turn of the group
        // holding it or its shadow never brings back a card dropped here.
        if !Self.landsNearThePicture([topLeft, topRight, bottomRight, bottomLeft].map(\.cgPointValue),
                                     canvas: canvas) {
            return nil
        }
        let warp = CIFilter.perspectiveTransform()
        warp.inputImage = picture
        warp.topLeft = topLeft.cgPointValue
        warp.topRight = topRight.cgPointValue
        warp.bottomRight = bottomRight.cgPointValue
        warp.bottomLeft = bottomLeft.cgPointValue
        return warp.outputImage
    }

    /// A layer's picture warped so the corners of `box` (its own box inside
    /// the picture, Core Image's y-up space) land on the reshaped corners, and
    /// padded with clear so the extent's middle is still the box's middle.
    /// One perspective warp: four corners decide every pixel of a plane map.
    /// The picture as it was where the shape has folded flat.
    private func reshaped(_ image: CIImage, box: CGRect, reshape: LayerReshape) -> CIImage {
        guard !image.extent.isInfinite, !image.extent.isNull, box.width > 0, box.height > 0 else { return image }
        // The reshape is y-down; Core Image is y-up, so it is worked out on the
        // box flipped about its own middle and carried back.
        func flip(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: box.minY + box.maxY - p.y) }
        guard let map = reshape.map(of: box) else { return image }
        func landed(_ p: CGPoint) -> CGPoint? { map.apply(flip(p)).map(flip) }
        let extent = image.extent.integral.insetBy(dx: -2, dy: -2)
        let padded = image.composited(over: CIImage(color: .clear).cropped(to: extent))
        guard let topLeft = landed(CGPoint(x: extent.minX, y: extent.maxY)),
              let topRight = landed(CGPoint(x: extent.maxX, y: extent.maxY)),
              let bottomRight = landed(CGPoint(x: extent.maxX, y: extent.minY)),
              let bottomLeft = landed(CGPoint(x: extent.minX, y: extent.minY)) else { return image }
        let warp = CIFilter.perspectiveTransform()
        warp.inputImage = padded
        warp.topLeft = topLeft
        warp.topRight = topRight
        warp.bottomRight = bottomRight
        warp.bottomLeft = bottomLeft
        guard let out = warp.outputImage, !out.extent.isInfinite, !out.extent.isNull else { return image }
        let rx = max(box.midX - out.extent.minX, out.extent.maxX - box.midX)
        let ry = max(box.midY - out.extent.minY, out.extent.maxY - box.midY)
        guard rx.isFinite, ry.isFinite, rx < 1e6, ry < 1e6 else { return image }
        let even = CGRect(x: box.midX - rx, y: box.midY - ry, width: rx * 2, height: ry * 2)
        return out.composited(over: CIImage(color: .clear).cropped(to: even))
    }

    private func pivotOffset(of layer: Layer) -> CGPoint {
        let pivot = layer.turnPivot
        let box = layer.isGroup ? layer.localBounds : layer.frame
        return CGPoint(x: pivot.x - box.midX, y: pivot.y - box.midY)
    }

    /// How far a picture SLIDES because its turn was taken about a mount
    /// rather than about its own middle.
    ///
    /// Turning about a point `d` away from the centre is the same turn taken
    /// about the centre, followed by moving everything by `d - M(d)`, where
    /// `M` is the turn's own linear part. Written this way because the
    /// composite already turns about the centre and then places the result by
    /// its extent, so the only place left to say "and it hangs from here" is a
    /// translation folded into that placement.
    ///
    /// `transform` is the y-mirrored one the picture is actually drawn with,
    /// so the offset is mirrored to match before it is turned.
    private func swingOffPivot(_ layer: Layer, transform: LayerTransform) -> CGPoint {
        let offset = pivotOffset(of: layer)
        guard offset != .zero else { return .zero }
        let inPicture = CGPoint(x: offset.x, y: -offset.y)
        let turned = inPicture.applying(transform.affineTransform(around: .zero))
        return CGPoint(x: inPicture.x - turned.x, y: inPicture.y - turned.y)
    }

    /// The turn a layer takes, written in CANVAS space: it maps the layer's
    /// stored box to where the composite finally puts it. Nil when the layer
    /// is not turned, and nil when the turn squashes the box to a line (a pair
    /// of skews can), because there is then nothing to take back out of it.
    ///
    /// It is the same turn the leaf path applies around the picture's middle
    /// and then slides by `swingOffPivot`, only written once, about the mount
    /// itself. Layers that read the canvas need it in this form: what they
    /// draw is sampled in canvas space, so the turn has to be undone there.
    private func canvasTurn(of layer: Layer, box: CGRect) -> CGAffineTransform? {
        guard !layer.transform.isIdentity else { return nil }
        var mirrored = layer.transform
        mirrored.rotation = -mirrored.rotation
        mirrored.skewX = -mirrored.skewX
        mirrored.skewY = -mirrored.skewY
        // `box` is the y-up copy of the layer's frame, so the mount's offset
        // from the middle is the model's offset with its y sign flipped.
        let offset = pivotOffset(of: layer)
        let turn = mirrored.affineTransform(
            around: CGPoint(x: box.midX + offset.x, y: box.midY - offset.y))
        guard abs(turn.a * turn.d - turn.b * turn.c) > 1e-9 else { return nil }
        return turn
    }

    /// A spotlight's veil over `region`: the picture below, dimmed and
    /// softened everywhere but the layer's own area (`SpotlightFilter`).
    /// `frame` is the layer's box on the canvas, top-left, in output pixels.
    ///
    /// The area takes the layer's corner radius (Appearance) on a rectangle
    /// and fills its box on an ellipse, and turns with the layer, so a turned
    /// spotlight lights a turned area.
    private func spotlightVeil(_ layer: Layer, lens: LensContent, frame: CGRect, backdrop: CIImage,
                               region: CGRect, canvasHeight: CGFloat) -> CIImage? {
        let box = flipped(frame.standardized, canvasHeight: canvasHeight)
        guard box.width >= 1, box.height >= 1 else { return nil }
        let turn = canvasTurn(of: layer, box: box)
        let radii = layer.style.cornerRadii
        return SpotlightFilter.veil(of: lens, over: backdrop, canvas: region,
                                    opacity: layer.style.opacity,
                                    linearLight: compositing == .linearLight) { outset in
            let grown = box.insetBy(dx: -outset, dy: -outset)
            var shape: CIImage?
            switch lens.spotlightShape {
            case .ellipse:
                shape = SpotlightFilter.ellipse(in: grown)
            case .rectangle:
                if radii.isRound || outset > 0 {
                    // Grown outward, a corner keeps its curve and gains the
                    // outset on it, which is the shape a soft edge round a box
                    // falls off along.
                    let rounded = outset > 0
                        ? CornerRadii(topLeft: radii.topLeft + outset, topRight: radii.topRight + outset,
                                      bottomRight: radii.bottomRight + outset,
                                      bottomLeft: radii.bottomLeft + outset)
                        : radii
                    shape = self.roundedRectImage(rect: grown, radii: rounded, color: .white)
                } else {
                    shape = CIImage(color: .white).cropped(to: grown)
                }
            }
            if let turn { shape = shape?.transformed(by: turn) }
            return shape
        }
    }

    /// A canvas-space picture brought into the frame-sized space every other
    /// content kind hands back, with the layer's turn taken back out of it.
    ///
    /// Undoing the turn here is what makes the turn below a turn of the BOX
    /// alone: the two cancel over the picture and leave only the styling —
    /// corner, ring, shadow — turning with the frame.
    private func upright(_ image: CIImage, box: CGRect, turn: CGAffineTransform?) -> CIImage {
        let toBox = CGAffineTransform(translationX: -box.minX, y: -box.minY)
        guard let turn else { return image.transformed(by: toBox) }
        // Cut back to the box: untwisting grows the extent to the turned box's
        // bounds, and every step after this one measures from the extent.
        return image.transformed(by: turn.inverted().concatenating(toBox))
            .cropped(to: CGRect(origin: .zero, size: box.size))
    }

    /// A rect in the document's top-left space, in Core Image's bottom-left one.
    private func flipped(_ rect: CGRect, canvasHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: canvasHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// One layer laid over what is already there, the way the layer says
    /// (`BlendMode`). Every mode but Normal goes through a Core Image blend
    /// filter, which grows the frame to the union of the two inputs, so each
    /// one is cut back to `extent` before it is handed on: without that a
    /// layer hanging off the canvas would widen every composite above it.
    private func composite(_ image: CIImage, over backdrop: CIImage, mode: BlendMode, extent: CGRect) -> CIImage {
        switch mode {
        case .normal:
            return image.composited(over: backdrop)
        case .multiply:
            return image.applyingFilter("CIMultiplyBlendMode",
                                        parameters: [kCIInputBackgroundImageKey: backdrop])
                .cropped(to: extent)
        case .screen:
            return image.applyingFilter("CIScreenBlendMode",
                                        parameters: [kCIInputBackgroundImageKey: backdrop])
                .cropped(to: extent)
        case .darken:
            return image.applyingFilter("CIDarkenBlendMode",
                                        parameters: [kCIInputBackgroundImageKey: backdrop])
                .cropped(to: extent)
        case .lighten:
            return image.applyingFilter("CILightenBlendMode",
                                        parameters: [kCIInputBackgroundImageKey: backdrop])
                .cropped(to: extent)

        case .add:
            return image.applyingFilter("CIAdditionCompositing",
                                        parameters: [kCIInputBackgroundImageKey: backdrop])
                .cropped(to: extent)
        }
    }

    private func roundedRectImage(rect: CGRect, radius: CGFloat, color: CIColor) -> CIImage {
        let filter = CIFilter.roundedRectangleGenerator()
        filter.extent = rect
        filter.radius = Float(radius)
        filter.color = color
        return (filter.outputImage ?? CIImage.empty()).cropped(to: rect)
    }

    /// The same slab, with a corner of its own on each of its four corners.
    ///
    /// Four corners that AGREE go straight through the generator above, which
    /// is one filter and no bitmap: the common case costs exactly what it
    /// always cost, and a 12 megapixel composite does not start baking masks
    /// because per-corner rounding exists. Only a shape whose corners actually
    /// differ pays for a drawn one.
    ///
    /// `radii` is stated in the DOCUMENT's top-left space; the extent it is
    /// drawn into is Core Image's bottom-left, so the pairs swap over.
    private func roundedRectImage(rect: CGRect, radii: CornerRadii, color: CIColor) -> CIImage {
        let fitted = radii.fitted(in: rect.size)
        if let uniform = fitted.uniform {
            return roundedRectImage(rect: rect, radius: uniform, color: color)
        }
        let width = Int(rect.width.rounded()), height = Int(rect.height.rounded())
        guard width > 0, height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return roundedRectImage(rect: rect, radius: fitted.largest, color: color) }
        let local = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
        context.setFillColor(CGColor(red: color.red, green: color.green,
                                     blue: color.blue, alpha: color.alpha))
        context.addPath(fitted.flippedVertically.path(in: local))
        context.fillPath()
        guard let bitmap = context.makeImage() else {
            return roundedRectImage(rect: rect, radius: fitted.largest, color: color)
        }
        return CIImage(cgImage: bitmap)
            .transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))
            .cropped(to: rect)
    }

    private func ciColor(hex: String, alpha: Double = 1) -> CIColor {
        let c = RGBA(hex: hex) ?? RGBA(r: 0, g: 0, b: 0)
        return CIColor(red: c.r, green: c.g, blue: c.b, alpha: c.a * alpha)
    }
}


extension DocumentRenderer {

    /// A layer wearing a Material, lit as a solid by the document's light
    /// (`MaterialShading`), or the picture untouched when it wears none.
    ///
    /// Taken after the corner and the rings, so a ring round a shape is part
    /// of the solid (that is how a ring prop is a tube bent round), and
    /// before the blur, the turn and the shadow, so the solid turns and casts
    /// as one. The document reaching here is already magnified to the pixels
    /// it draws at, so its frame and the material's curve are in pixels. A
    /// document with no light lights its solids from the light's starting
    /// place, the top left, and casts nothing.
    func materialShaded(_ image: CIImage, layer: Layer, in document: PhotonzDocument,
                        turn: Matrix3? = nil) -> CIImage {
        guard let material = layer.style.material else { return image }
        return MaterialShading.shaded(image, material: material, light: document.light ?? .standard,
                                      boxPoints: layer.frame.size, pixelsPerPoint: 1,
                                      rotation: layer.transform.rotation,
                                      flipHorizontal: layer.transform.flipHorizontal,
                                      flipVertical: layer.transform.flipVertical,
                                      turn: turn)
    }

    /// A layer wearing a Material with a thickness, once turned in space:
    /// its turned picture laid over the sides the turn brings toward the
    /// camera (`GlassSlab`, `GlassSlabDrawing`), each lit by the document's
    /// light. Taken straight after the turn and before the shadow, so the
    /// pane casts as one thick thing. Square on, or with no thickness, the
    /// picture is untouched.
    func slabbed(_ image: CIImage, layer: Layer, space: SpacePlacement, canvasHeight: CGFloat,
                 in document: PhotonzDocument) -> CIImage {
        guard let material = layer.style.material else { return image }
        let box = space.box
        let thickness = material.thickness(forBox: box.size)
        guard thickness > 0.01 else { return image }
        let pivot = CGPoint(x: box.midX + pivotOffset(of: layer).x, y: box.midY + pivotOffset(of: layer).y)
        let flat = layer.transform.isIdentity ? .identity : layer.transform.affineTransform(around: pivot)
        let radii = layer.style.cornerRadii
        let radius = (radii.topLeft + radii.topRight + radii.bottomRight + radii.bottomLeft) / 4
        guard let shape = GlassSlab.shape(box: box, radius: radius, thickness: thickness, flat: flat,
                                          turn: space.turn, projection: space.projection,
                                          light: document.light ?? .standard),
              let sides = GlassSlabDrawing.sides(shape, canvasHeight: canvasHeight) else { return image }
        return image.composited(over: sides)
    }
}
