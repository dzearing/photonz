import CoreGraphics
import Foundation
import ImageIO
import PhotonzCore
import PhotonzRender
import Testing

/// The measured bar of task `transitions-that-feel-expensive-a-modern-set-wit`,
/// read off the real renderer frame by frame at 30 frames a second (the
/// export's rate), for every one of the modern set at its usual length, curve
/// and motion blur, between two pictures that are nowhere black, on black:
///
/// - **Energy.** The mean step from one frame to the next through the move
///   (the mean absolute difference of two frames in a row, nought to one),
///   against a cross dissolve of the same length between the same two
///   pictures. A dissolve takes the straight road from one picture to the
///   other, so its steps add up to exactly the difference between them; a
///   move that carries, turns, grows or lights the picture takes a longer
///   road in the same time, and that is what reads as energy. The bar is
///   `energyBar` times the dissolve.
/// - **No jump.** No single step is more than `jumpBar` of a hard cut's
///   step between the same two pictures, and no frame is a hitch against the
///   frames beside it (the rule `DepthTransitionEaseRenderTests` uses, so an
///   eased move fast in its middle is not a hitch).
/// - **No void.** No frame of the move is more than a quarter pure black.
///
/// Measured before this task on today's set (`printNumbers`): a push is 1.0
/// times a dissolve, a wipe 1.0, blur through 1.08; the numbers for every
/// kind are in `queue/audits/2026-12-06-modern-transitions.json`.
@Suite("The modern transitions, as drawn")
struct ModernTransitionRenderTests {

    static let canvas = DepthTransitionEaseRenderTests.canvas
    static let fps = 30.0
    /// How many times a dissolve's mean step a modern one must reach.
    static let energyBar = 1.25
    /// How much of a hard cut's step one frame may take.
    static let jumpBar = 0.8

    static func frames(_ transition: ClipTransition, _ a: Layer, _ b: Layer, store: ImageStore,
                       rate: Double = fps, size: CGSize = canvas) throws -> [[UInt8]] {
        try images(transition, a, b, store: store, rate: rate, size: size)
            .map { TextRevealRenderTests.bytes($0) }
    }

    /// Every frame of `transition` on a cut at one second, from the frame
    /// before it starts to the frame after it ends, `rate` a second.
    static func images(_ transition: ClipTransition, _ a: Layer, _ b: Layer, store: ImageStore,
                       rate: Double = fps, size: CGSize = canvas) throws -> [CGImage] {
        let cut = 1000
        let start = cut - transition.beforeMS, end = cut + transition.spanMS - transition.beforeMS
        let count = Int((Double(end - start) / 1000 * rate).rounded())
        let ground = Layer(name: "Ground", content: .annotation(AnnotationContent(
            shape: .rectangle, strokeWidth: 0, colorHex: "#000000", start: .zero,
            end: CGPoint(x: size.width, y: size.height), fillColorHex: "#000000")),
                           frame: CGRect(origin: .zero, size: size))
        return try (-1...(count + 1)).map { frame in
            let ms = start + Int((Double(frame) * 1000 / rate).rounded())
            let shown: [Layer]
            if ms < start { shown = [a] } else if ms >= end { shown = [b] } else {
                shown = Layer.transitionFrame(transition, atMS: ms, cutAtMS: cut, outgoing: a, incoming: b,
                                              canvas: size)
            }
            let document = PhotonzDocument(canvasSize: size, layers: [ground] + shown)
            return try #require(DocumentRenderer().render(document, store: store))
        }
    }

    struct Numbers {
        var meanStep: Double
        var biggestStep: Double
        var worstBlack: Double
        var hitches: Int
        var steps: [Double]
    }

    static func numbers(_ transition: ClipTransition, store: ImageStore) throws -> Numbers {
        let a = try DepthTransitionEaseRenderTests.shot(0, store), b = try DepthTransitionEaseRenderTests.shot(1, store)
        let pictures = try frames(transition, a, b, store: store)
        let steps = zip(pictures, pictures.dropFirst()).map { DepthTransitionEaseRenderTests.step($0, $1) }
        let blacks = pictures.map(DepthTransitionEaseRenderTests.black)
        return Numbers(meanStep: steps.reduce(0, +) / Double(max(1, steps.count)), biggestStep: steps.max() ?? 0,
                       worstBlack: blacks.max() ?? 0, hitches: DepthTransitionEaseRenderTests.hitches(steps),
                       steps: steps)
    }

    /// A cross dissolve as long as `kind`'s usual length, between the same
    /// two pictures: the yardstick for energy.
    static func dissolve(asLongAs kind: ClipTransitionKind, store: ImageStore) throws -> Numbers {
        try numbers(ClipTransition(kind: .dissolve, lengthMS: kind.defaultLengthMS), store: store)
    }

    static func hardCutStep(store: ImageStore) throws -> Double {
        let a = try DepthTransitionEaseRenderTests.shot(0, store), b = try DepthTransitionEaseRenderTests.shot(1, store)
        func drawn(_ layer: Layer) throws -> [UInt8] {
            TextRevealRenderTests.bytes(try #require(DocumentRenderer().render(
                PhotonzDocument(canvasSize: canvas, layers: [layer]), store: store)))
        }
        return DepthTransitionEaseRenderTests.step(try drawn(a), try drawn(b))
    }

    // MARK: - The bar

    @Test("Each moves with energy: its mean step is at least a quarter more than a dissolve as long",
          arguments: ClipTransitionKind.modern)
    func energy(kind: ClipTransitionKind) throws {
        let store = ImageStore()
        let n = try Self.numbers(ClipTransition(kind: kind), store: store)
        let yardstick = try Self.dissolve(asLongAs: kind, store: store)
        #expect(n.meanStep >= yardstick.meanStep * Self.energyBar,
                "\(kind.title): \(n.meanStep) against a dissolve's \(yardstick.meanStep)")
    }

    @Test("No single frame jumps: no step over eight tenths of a hard cut's, and no hitch",
          arguments: ClipTransitionKind.modern)
    func noJump(kind: ClipTransitionKind) throws {
        let store = ImageStore()
        let n = try Self.numbers(ClipTransition(kind: kind), store: store)
        let cut = try Self.hardCutStep(store: store)
        #expect(n.biggestStep <= cut * Self.jumpBar, "\(kind.title): \(n.biggestStep) against a cut's \(cut), steps \(n.steps.map { ($0 * 1000).rounded() / 1000 })")
        #expect(n.hitches == 0, "\(kind.title): steps \(n.steps.map { ($0 * 1000).rounded() / 1000 })")
    }

    @Test("A tenth of a second shorter or longer, still no hitch",
          arguments: ClipTransitionKind.modern)
    func noHitchAtOtherLengths(kind: ClipTransitionKind) throws {
        let store = ImageStore()
        // Inside the quarter to six tenths of a second launch films use.
        for length in [max(250, kind.defaultLengthMS - 100), min(600, kind.defaultLengthMS + 100)]
            where length != kind.defaultLengthMS {
            let n = try Self.numbers(ClipTransition(kind: kind, lengthMS: length), store: store)
            #expect(n.hitches == 0, "\(kind.title) at \(length) ms: steps \(n.steps.map { ($0 * 1000).rounded() / 1000 })")
        }
    }

    @Test("No frame is mostly black", arguments: ClipTransitionKind.modern)
    func noVoid(kind: ClipTransitionKind) throws {
        let n = try Self.numbers(ClipTransition(kind: kind), store: ImageStore())
        #expect(n.worstBlack <= 0.25, "\(kind.title): \(n.worstBlack) of a frame is black")
    }

    @Test("What moves is really smeared: a whip pan's middle frame is softer with its blur on than off")
    func smearShows() throws {
        let store = ImageStore()
        let a = try DepthTransitionEaseRenderTests.shot(0, store), b = try DepthTransitionEaseRenderTests.shot(1, store)
        func middle(_ blur: Bool) throws -> [UInt8] {
            let t = ClipTransition(kind: .whipPan, motionBlur: blur)
            let all = try Self.frames(t, a, b, store: store)
            return all[all.count / 2]
        }
        // Sharpness: the mean step between neighbouring pixels along the move.
        func edges(_ pixels: [UInt8]) -> Double {
            let w = Int(Self.canvas.width)
            var sum = 0
            for index in stride(from: 4, to: pixels.count, by: 4) where (index / 4) % w != 0 {
                sum += abs(Int(pixels[index]) - Int(pixels[index - 4]))
            }
            return Double(sum) / Double(pixels.count / 4)
        }
        let sharp = edges(try middle(false)), smeared = edges(try middle(true))
        #expect(smeared < sharp * 0.8, "smeared \(smeared) against sharp \(sharp)")
    }

    // MARK: - For the audit and the reel

    /// The numbers the audit carries, today's set and the modern one.
    @Test("The numbers, for the audit")
    func printNumbers() throws {
        let store = ImageStore()
        let cut = try Self.hardCutStep(store: store)
        var rows = [String(format: "hard cut step %.3f", cut)]
        for kind in ClipTransitionKind.allCases where !kind.isInDepth {
            let n = try Self.numbers(ClipTransition(kind: kind), store: store)
            let d = try Self.dissolve(asLongAs: kind, store: store)
            rows.append(String(format: "%@ %dms: mean step %.4f (%.2fx a dissolve as long, %.4f), biggest %.3f (%.2f of a cut), black %.2f, hitches %d",
                               kind.rawValue, kind.defaultLengthMS, n.meanStep, n.meanStep / max(d.meanStep, 1e-9),
                               d.meanStep, n.biggestStep, n.biggestStep / cut, n.worstBlack, n.hitches))
        }
        print("[modern-numbers]\n  " + rows.joined(separator: "\n  "))
    }

    /// Every frame of every flat and modern kind between two real pictures,
    /// at 30 and at 120 a second (the 120 played at 30 is quarter speed), as
    /// PNGs in `PHOTONZ_MODERN_FRAMES`, for the reel. The two pictures are
    /// `PHOTONZ_MODERN_A` and `PHOTONZ_MODERN_B` where given.
    @Test("The frames, for the reel", .enabled(if: ProcessInfo.processInfo.environment["PHOTONZ_MODERN_FRAMES"] != nil))
    func writeFrames() throws {
        let env = ProcessInfo.processInfo.environment
        let folder = URL(fileURLWithPath: env["PHOTONZ_MODERN_FRAMES"] ?? "/tmp")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let size = CGSize(width: 1280, height: 720)
        let store = ImageStore()
        func picture(_ key: String, _ seed: Int) throws -> Layer {
            if let path = env[key], let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
               let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                return Layer(name: "Shot \(seed)", content: .image(store.register(image)),
                             frame: CGRect(origin: .zero, size: size))
            }
            var shot = try DepthTransitionEaseRenderTests.shot(seed, store)
            shot.frame = CGRect(origin: .zero, size: size)
            return shot
        }
        let a = try picture("PHOTONZ_MODERN_A", 0), b = try picture("PHOTONZ_MODERN_B", 1)
        let kinds = (env["PHOTONZ_MODERN_KINDS"]?.split(separator: ",").compactMap { ClipTransitionKind(rawValue: String($0)) })
            ?? ClipTransitionKind.modern
        for kind in kinds {
            for rate in [30.0, 120.0] {
                let shots = try Self.images(ClipTransition(kind: kind), a, b, store: store, rate: rate, size: size)
                for (index, image) in shots.enumerated() {
                    let url = folder.appendingPathComponent(String(format: "%@-%d-%03d.png", kind.rawValue, Int(rate), index))
                    let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
                    CGImageDestinationAddImage(destination, image, nil)
                    #expect(CGImageDestinationFinalize(destination))
                }
            }
        }
    }
}
