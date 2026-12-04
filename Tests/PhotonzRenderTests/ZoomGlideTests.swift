import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Metal
import PhotonzCore
import Testing
@testable import PhotonzRender

/// A slow push in on a screenshot glides: every frame a little bigger than the
/// last, its edges where the keyed curve says they are, and fine type steady
/// rather than pulsing (task `a-slow-zoom-on-a-screenshot-glides-no-jitter-ste`).
///
/// The scene is the one the user made on 2026-12-01: a Retina screenshot as a
/// picture on a 1080p video, fitted to its height, Scale keyed 100% to 120%
/// over eight seconds. The screenshot is drawn here rather than read off disk:
/// light grey, a black block whose left and top edges are tracked, and rows of
/// small type at the size a Mac's menus and sidebars use, at 2x.
///
/// What it found, before the fix: the picture was drawn at about half its
/// pixels with the plain resampler, which reads each pixel of the frame off
/// the two nearest of the picture's. An edge then lands only where those fall,
/// so on a slow zoom it sat still for a frame and jumped most of a pixel the
/// next, and the type's sharpness pulsed from frame to frame.
@Suite("A slow zoom on a screenshot glides")
struct ZoomGlideTests {

    static let canvas = CGSize(width: 1920, height: 1080)
    static let shotSize = CGSize(width: 3024, height: 1964)
    /// The black block, in the screenshot's own pixels (top-left origin).
    static let block = CGRect(x: 600, y: 300, width: 700, height: 500)
    /// The small type, in the screenshot's own pixels.
    static let typeArea = CGRect(x: 1700, y: 1050, width: 1100, height: 700)

    /// The screenshot.
    static func screenshot() -> CGImage? {
        let width = Int(shotSize.width), height = Int(shotSize.height)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.setFillColor(CGColor(gray: 0.94, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // Flipped to top-left, so the rects above read the way the model does.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(block)
        // Rows of 22 pixel type (11pt at 2x), dark on the grey.
        let font = CTFontCreateWithName("Helvetica" as CFString, 22, nil)
        let line = "The quick brown fox jumps over the lazy dog 0123456789 Settings Window Help"
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0.1, alpha: 1)
        ]
        var y = typeArea.minY + 24
        while y < typeArea.maxY {
            let text = CTLineCreateWithAttributedString(NSAttributedString(string: line, attributes: attributes))
            context.saveGState()
            context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            context.textPosition = CGPoint(x: typeArea.minX, y: y)
            CTLineDraw(text, context)
            context.restoreGState()
            y += 30
        }
        return context.makeImage()
    }

    /// The picture's frame on the canvas at 100%: fitted to the height and
    /// centred, which leaves its sides on a part of a pixel.
    static var fitted: CGRect {
        let width = shotSize.width * canvas.height / shotSize.height
        return CGRect(x: (canvas.width - width) / 2, y: 0, width: width, height: canvas.height)
    }

    /// How the zoom is made.
    enum Way: CustomStringConvertible, Sendable {
        /// Scale keyed 100% to 120% over eight seconds, on this curve.
        case keyedScale(EasingCurve)
        /// The picture's box stays put and the part of it shown narrows to
        /// 1/1.2 of it about the middle, the way a zoom on a clip is drawn
        /// (`Layer.zoomWindow`, `ClipZoom.swift`).
        case window
        /// A zoom on a clip already in to 200%, going on to 240%: the picture
        /// is ENLARGED past its own pixels here, on the other resampler.
        case deepWindow

        var description: String {
            switch self {
            case .keyedScale(let curve): "keyed Scale \(curve)"
            case .window: "zoom window"
            case .deepWindow: "zoom window 200% to 240%"
            }
        }
    }

    static func document(ref: ImageRef, way: Way) -> PhotonzDocument {
        var layer = Layer(name: "Screenshot", content: .image(ref), frame: fitted)
        layer.style.shadows = []
        if case .keyedScale(let curve) = way {
            layer.motions = [LayerMotion(property: .scale, from: .number(100), to: .number(120),
                                         timing: MotionTiming(startMS: 0, durationMS: 8000),
                                         curve: curve, repeats: .once)]
        }
        var doc = PhotonzDocument(canvasSize: canvas, layers: [layer])
        doc.durationMS = 8000
        return doc
    }

    /// The document at a moment, as the export and the editor draw it.
    static func shown(_ doc: PhotonzDocument, way: Way, atMS ms: Int) -> PhotonzDocument {
        var shown = doc.drawn(atTimeMS: ms)
        switch way {
        case .window:
            let side = 1 / (1 + 0.2 * Double(ms) / 8000)
            shown.layers[0].zoomWindow = CGRect(x: (1 - side) / 2, y: (1 - side) / 2, width: side, height: side)
        case .deepWindow:
            let side = 1 / (2 + 0.4 * Double(ms) / 8000)
            shown.layers[0].zoomWindow = CGRect(x: 0.35 - side / 2, y: 0.35 - side / 2, width: side, height: side)
        case .keyedScale:
            break
        }
        return shown
    }

    /// Where a point of the screenshot (its own pixels) lands on the canvas
    /// in `shown`, by the model: the frame the layer has at that moment and
    /// the part of the picture it shows.
    static func landing(_ point: CGPoint, in shown: PhotonzDocument) -> CGPoint {
        let layer = shown.layers[0]
        let window = layer.zoomWindow ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        let fx = (point.x / shotSize.width - window.minX) / window.width
        let fy = (point.y / shotSize.height - window.minY) / window.height
        return CGPoint(x: layer.frame.minX + fx * layer.frame.width, y: layer.frame.minY + fy * layer.frame.height)
    }

    /// A frame's luminance, read on demand, top-left origin.
    struct Luma {
        let width: Int, height: Int, bytes: [UInt8]
        init?(_ image: CGImage) {
            let width = image.width, height = image.height
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return nil }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            self.width = width; self.height = height; self.bytes = bytes
        }
        func at(_ x: Int, _ y: Int) -> Double {
            let i = (min(max(0, y), height - 1) * width + min(max(0, x), width - 1)) * 4
            return 0.299 * Double(bytes[i]) + 0.587 * Double(bytes[i + 1]) + 0.114 * Double(bytes[i + 2])
        }
        /// Where a light-to-dark step is along a row, near `guess`, to a part
        /// of a pixel: the window's left side plus how much light it holds,
        /// which any resampler that keeps the picture's brightness answers
        /// exactly, whatever its kernel's shape.
        func stepAlongRow(_ y: Int, near guess: Double) -> Double {
            let start = Int(guess) - 8
            let light = at(start - 3, y)
            var lit = 0.0
            for x in start..<(start + 16) { lit += min(max(at(x, y) / light, -0.2), 1.2) }
            return Double(start) + lit
        }
        func stepDownColumn(_ x: Int, near guess: Double) -> Double {
            let start = Int(guess) - 8
            let light = at(x, start - 3)
            var lit = 0.0
            for y in start..<(start + 16) { lit += min(max(at(x, y) / light, -0.2), 1.2) }
            return Double(start) + lit
        }
        /// How much fine detail a stretch holds: the mean difference between
        /// neighbouring pixels, across and down.
        func detail(in area: CGRect) -> Double {
            var sum = 0.0, count = 0
            for y in Int(area.minY)..<Int(area.maxY) {
                for x in Int(area.minX)..<Int(area.maxX) {
                    sum += abs(at(x + 1, y) - at(x, y)) + abs(at(x, y + 1) - at(x, y))
                    count += 1
                }
            }
            return sum / Double(max(1, count))
        }
    }

    /// The patch `width` by `height` at `corner` of a frame drawn at `k`
    /// times the document, made on the processor as the exact average of the
    /// part of the screenshot each pixel covers in `shown`.
    static func exactAverage(of source: Luma, in shown: PhotonzDocument, k: CGFloat,
                             corner: (x: Int, y: Int), width: Int, height: Int) -> [Double] {
        // A frame pixel's edge x lands on the screenshot's pixel x * a + b.
        let layer = shown.layers[0]
        let window = layer.zoomWindow ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        let ax = window.width * shotSize.width / (layer.frame.width * k)
        let bx = (window.minX - layer.frame.minX / layer.frame.width * window.width) * shotSize.width
        let ay = window.height * shotSize.height / (layer.frame.height * k)
        let by = (window.minY - layer.frame.minY / layer.frame.height * window.height) * shotSize.height
        /// Each frame pixel from `first`, `count` of them, as (screenshot
        /// pixel, weight) lists.
        func taps(_ first: Int, _ count: Int, _ a: Double, _ b: Double) -> [[(Int, Double)]] {
            (first..<(first + count)).map { i in
                let lo = Double(i) * a + b, hi = Double(i + 1) * a + b
                var list: [(Int, Double)] = []
                var j = Int(lo.rounded(.down))
                while Double(j) < hi {
                    list.append((j, (min(Double(j + 1), hi) - max(Double(j), lo)) / (hi - lo)))
                    j += 1
                }
                return list
            }
        }
        let across = taps(corner.x, width, ax, bx), down = taps(corner.y, height, ay, by)
        var rows: [Int: [Double]] = [:]
        func row(_ y: Int) -> [Double] {
            if let done = rows[y] { return done }
            let made = across.map { list in list.reduce(0.0) { $0 + $1.1 * source.at($1.0, y) } }
            rows[y] = made
            return made
        }
        var out: [Double] = []
        out.reserveCapacity(width * height)
        for list in down {
            var line = [Double](repeating: 0, count: width)
            for (y, w) in list {
                let r = row(y)
                for x in 0..<width { line[x] += w * r[x] }
            }
            out.append(contentsOf: line)
        }
        return out
    }

    struct Report: CustomStringConvertible {
        /// The furthest an edge sat from where the model puts it, in pixels.
        var worstEdgeError = 0.0
        /// The furthest one frame's step was from the step before it, as a
        /// ratio (below one means it shrank).
        var worstNeighbourRatio = 1.0
        /// The furthest one frame's step was from the step the model takes.
        var worstStepAgainstModel = 1.0
        /// How far past a quarter of the curve's step the furthest step was,
        /// in pixels: nought or less when every step was within a quarter.
        var worstStepMiss = -Double.infinity
        /// Steps that went backwards or stood still.
        var stalls = 0
        /// How much the type's sharpness pulses from frame to frame, in
        /// percent of its sharpness: each frame's against the mean of its two
        /// neighbours' (a slow zoom changes it slowly and evenly).
        var shimmer = 0.0
        /// How unevenly the type's pixels change, frame to frame: the mean
        /// of each pixel's second difference over time, in levels of 255.
        var jerk = 0.0
        /// The same jerk on a reference drawn here, on the processor: each
        /// pixel the exact average of the part of the screenshot it covers,
        /// where the model puts it. Sharp type moving correctly still changes
        /// its pixels unevenly from frame to frame, and this is how much: the
        /// floor for a zoom that glides at that sharpness.
        var referenceJerk = 0.0
        /// How long a frame took to draw, the median.
        var medianMS = 0.0
        /// The most graphics memory the whole test process held while this
        /// drew, in megabytes.
        var graphicsMB = 0
        /// How sharp the type is while it plays, against the same frame drawn
        /// as a still picture (nothing softened): its mean edge strength over
        /// the still's, so one is as crisp as a still.
        var sharpness = 0.0
        var description: String {
            String(format: "edge error worst %.3f px, step vs last %.2f, step vs model %.2f, stalls %d, "
                   + "shimmer %.2f%%, jerk %.3f (exact average %.3f), sharpness %.3f, %.1f ms a frame, process held %d MB", worstEdgeError,
                   worstNeighbourRatio, worstStepAgainstModel, stalls, shimmer, jerk, referenceJerk, sharpness,
                   medianMS, graphicsMB)
        }
        static func furthest(_ a: Double, _ b: Double) -> Double { max(a, 1 / a) >= max(b, 1 / b) ? a : b }
        static func spread(_ ratio: Double) -> Double { max(ratio, 1 / ratio) }
    }

    /// How many frames one context draws before a new one takes over.
    ///
    /// Each frame here is a different size of the screenshot, and a context
    /// keeps the graphics memory of every size it has drawn until it is let
    /// go (`DocumentRenderer.makeContext(for:)`): about 84 MB a frame on the
    /// softened way, so the suite took the shared context to 6 GB on this
    /// Mac and 10 GB the softened way. GitHub's check machine has a stand-in
    /// graphics chip that holds 4778 MB, and from the day this suite landed
    /// (2026-12-02) its slice ran that chip out of memory ("Insufficient
    /// Memory ... kIOGPUCommandBufferCallbackErrorOutOfMemory", 327 times in
    /// run 47333383214): the frames it failed came back blank or half drawn
    /// and read as shimmer and jumps, and every suite drawing after it in the
    /// same process failed the same way (the lit scene's shadows, the 4K SVG,
    /// the glass title). Eight frames to a context holds the suite to well
    /// under a gigabyte and gives it all back when it ends. The pictures are
    /// the same: a context's options decide them, not its age.
    static let framesPerContext = 8

    /// A renderer that mixes the way these tests always have (plain sRGB),
    /// on a context of its own.
    static func freshRenderer(averaging: Bool) -> DocumentRenderer {
        let renderer = DocumentRenderer(privateContext: DocumentRenderer.makeContext(for: .sRGB), compositing: .sRGB)
        renderer.shrinksByAveraging = averaging
        return renderer
    }

    /// Draws `frames` frames at `fps` from `startMS` and reads them.
    /// `averaging` off draws the softened way (`softenedToShrink`), as a
    /// device that cannot run the average does.
    static func measure(_ way: Way, fps: Double = 30, frames: Int = 32, startMS: Int = 3000,
                        renderScale k: CGFloat = 1, averaging: Bool = true) throws -> Report {
        func landing(_ point: CGPoint, in shown: PhotonzDocument) -> CGPoint {
            let at = Self.landing(point, in: shown)
            return CGPoint(x: at.x * k, y: at.y * k)
        }
        let shot = try #require(screenshot())
        let store = ImageStore()
        let ref = store.register(shot)
        let doc = document(ref: ref, way: way)
        var report = Report()
        var edges: [Double] = []
        var modelled: [Double] = []
        var details: [Double] = []
        var times: [Double] = []
        var patches: [[Double]] = []
        var jerks: [Double] = []
        var sharpPairs: [(Double, Double)] = []
        let source = try #require(Luma(shot))
        var references: [[Double]] = []
        var referenceJerks: [Double] = []
        let device = MTLCreateSystemDefaultDevice()
        var renderer = freshRenderer(averaging: averaging)
        for index in 0..<frames {
            if index > 0, index % framesPerContext == 0 { renderer = freshRenderer(averaging: averaging) }
            let ms = startMS + Int((Double(index) * 1000 / fps).rounded(.up))
            let shown = shown(doc, way: way, atMS: ms)
            let began = DispatchTime.now().uptimeNanoseconds
            let image = try #require(k == 1 ? renderer.render(shown, store: store)
                                            : renderer.render(shown, store: store, scale: k))
            times.append(Double(DispatchTime.now().uptimeNanoseconds - began) / 1e6)
            report.graphicsMB = max(report.graphicsMB, (device?.currentAllocatedSize ?? 0) >> 20)
            let luma = try #require(Luma(image))
            if let folder = ProcessInfo.processInfo.environment["ZOOMGLIDE_FRAMES"], index < 6 {
                let url = URL(fileURLWithPath: folder).appendingPathComponent("\(way)-\(Int(fps))-x\(k)-\(index).png")
                if let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) {
                    CGImageDestinationAddImage(dest, image, nil)
                    CGImageDestinationFinalize(dest)
                }
            }
            let corner = landing(block.origin, in: shown)
            // Down the block's left side and along its top, averaged.
            let below = landing(CGPoint(x: block.minX, y: block.minY + 60), in: shown)
            let along = landing(CGPoint(x: block.minX + 60, y: block.minY), in: shown)
            var lefts: [Double] = [], tops: [Double] = []
            for step in stride(from: 0, to: 120, by: 3) {
                lefts.append(luma.stepAlongRow(Int(below.y) + step, near: corner.x))
                tops.append(luma.stepDownColumn(Int(along.x) + step, near: corner.y))
            }
            let left = lefts.reduce(0, +) / Double(lefts.count)
            let top = tops.reduce(0, +) / Double(tops.count)
            report.worstEdgeError = max(report.worstEdgeError, abs(left - corner.x), abs(top - corner.y))
            edges.append(left)
            modelled.append(corner.x)
            // The type, at one fixed place on the canvas: each pixel's change
            // from the last frame against its change into it. A zoom that
            // glides changes a pixel by about as much each frame; one that
            // sits still and jumps changes it by nothing and then by a lot.
            let fixed = landing(CGPoint(x: typeArea.minX + 40, y: typeArea.minY + 40), in: doc.drawn(atTimeMS: startMS))
            var patch: [Double] = []
            for y in Int(fixed.y)..<(Int(fixed.y) + 200) {
                for x in Int(fixed.x)..<(Int(fixed.x) + 300) { patch.append(luma.at(x, y)) }
            }
            patches.append(patch)
            if patches.count >= 3 {
                let (a, b, c) = (patches[patches.count - 3], patches[patches.count - 2], patch)
                var sum = 0.0
                for i in patch.indices { sum += abs(c[i] - 2 * b[i] + a[i]) }
                jerks.append(sum / Double(patch.count))
                patches.removeFirst()
            }
            references.append(exactAverage(of: source, in: shown, k: k, corner: (Int(fixed.x), Int(fixed.y)),
                                           width: 300, height: 200))
            if references.count >= 3 {
                let (a, b, c) = (references[0], references[1], references[2])
                var sum = 0.0
                for i in c.indices { sum += abs(c[i] - 2 * b[i] + a[i]) }
                referenceJerks.append(sum / Double(c.count))
                references.removeFirst()
            }
            // The type, over the same part of it every frame.
            let a = landing(CGPoint(x: typeArea.minX + 20, y: typeArea.minY + 20), in: shown)
            let b = landing(CGPoint(x: typeArea.minX + 620, y: typeArea.minY + 420), in: shown)
            let typeBox = CGRect(x: a.x.rounded(), y: a.y.rounded(),
                                 width: (b.x - a.x).rounded(), height: (b.y - a.y).rounded())
            details.append(luma.detail(in: typeBox))
            if index % 4 == 0 {
                var still = shown
                still.durationMS = nil
                for i in still.layers.indices { still.layers[i].motions = [] }
                let stillImage = try #require(k == 1 ? renderer.render(still, store: store)
                                                     : renderer.render(still, store: store, scale: k))
                let stillLuma = try #require(Luma(stillImage))
                sharpPairs.append((luma.detail(in: typeBox), stillLuma.detail(in: typeBox)))
            }
        }
        report.sharpness = sharpPairs.map(\.0).reduce(0, +) / max(1e-9, sharpPairs.map(\.1).reduce(0, +))
        // The edge moves left as the picture grows, so a step is last minus next.
        let steps = zip(edges, edges.dropFirst()).map { $0 - $1 }
        let modelSteps = zip(modelled, modelled.dropFirst()).map { $0 - $1 }
        for (step, model) in zip(steps, modelSteps) {
            if step <= 0 { report.stalls += 1; continue }
            report.worstStepAgainstModel = Report.furthest(report.worstStepAgainstModel, step / model)
            report.worstStepMiss = max(report.worstStepMiss, abs(step - model) - 0.25 * model)
        }
        for (a, b) in zip(steps, steps.dropFirst()) where a > 0 && b > 0 {
            report.worstNeighbourRatio = Report.furthest(report.worstNeighbourRatio, b / a)
        }
        if ProcessInfo.processInfo.environment["ZOOMGLIDE_DUMP"] != nil {
            print("ZGDETAIL \(way) \(fps): " + details.map { String(format: "%.3f", $0) }.joined(separator: " "))
        }
        let mean = details.reduce(0, +) / Double(max(1, details.count))
        var pulses: [Double] = []
        for i in 1..<(details.count - 1) {
            pulses.append(abs(details[i] - (details[i - 1] + details[i + 1]) / 2))
        }
        report.shimmer = 100 * pulses.reduce(0, +) / Double(max(1, pulses.count)) / max(mean, 1e-9)
        report.medianMS = times.sorted()[times.count / 2]
        report.jerk = jerks.reduce(0, +) / Double(max(1, jerks.count))
        report.referenceJerk = referenceJerks.reduce(0, +) / Double(max(1, referenceJerks.count))
        return report
    }

    struct Case: CustomStringConvertible, Sendable {
        var way: Way
        /// How much bigger than the document the frame is drawn: one for an
        /// export at the document's size, more for a canvas on a Retina
        /// screen, where the picture is shrunk less.
        var renderScale: CGFloat = 1
        var description: String { renderScale == 1 ? "\(way)" : "\(way) drawn at \(renderScale)x" }
    }

    static let cases: [Case] = [
        Case(way: .keyedScale(.linear)), Case(way: .keyedScale(.easeInOut)), Case(way: .window),
        Case(way: .keyedScale(.linear), renderScale: 1.5), Case(way: .deepWindow),
    ]

    @Test(arguments: cases) func everyFrameIsALittleBiggerThanTheLast(_ c: Case) throws {
        for fps in [30.0, 60.0] {
            let report = try Self.measure(c.way, fps: fps, renderScale: c.renderScale)
            print("ZOOMGLIDE \(c) at \(Int(fps)) fps: \(report)")
            #expect(report.stalls == 0, "\(c) at \(fps) fps")
            #expect(report.worstEdgeError < 0.1, "\(c) at \(fps) fps")
            // Every step within a quarter of the one the curve takes, or
            // within 0.06 of a pixel of it where a quarter is less than that:
            // a step at 60 fps can be a fifth of a pixel, and an 8 bit frame
            // reads an edge to about three hundredths of one either side.
            #expect(report.worstStepMiss < 0.06, "\(c) at \(fps) fps")
            if case .keyedScale(.linear) = c.way, fps == 30 {
                #expect(Report.spread(report.worstNeighbourRatio) < 1.25, "\(c)")
            }
        }
    }

    /// Small type changes evenly from frame to frame while it grows, rather
    /// than sitting still and then jumping, and stays as crisp as a still.
    @Test(arguments: cases.filter { if case .deepWindow = $0.way { false } else { true } })
    func fineTypeStaysSteady(_ c: Case) throws {
        let report = try Self.measure(c.way, fps: 30, renderScale: c.renderScale)
        print("ZOOMGLIDE type \(c): shimmer \(String(format: "%.2f", report.shimmer))%, jerk "
              + String(format: "%.2f against %.2f, sharpness %.3f, process held %d MB", report.jerk,
                       report.referenceJerk, report.sharpness, report.graphicsMB))
        // Its sharpness does not pulse either: Core Image's own Lanczos
        // and bicubic scalers measured 7% to 11% here.
        #expect(report.shimmer < 0.6)
        // Its pixels change no more unevenly than the exact average's of the
        // same zoom. Sharp type moving right still changes them unevenly, so
        // a fixed number could not tell sharp from jumpy: the plain
        // resampler, which stepped, measured 1.29 times the exact average
        // linear and 1.25 eased, and this shrink 1.00 (2026-12-02).
        #expect(report.jerk < 1.05 * report.referenceJerk)
        // And it is as crisp as the same frame drawn still, at least nine
        // tenths of its edge strength: softening by half a pixel to glide kept
        // 0.69 of it, which the user called "REALLY blurry" (2026-12-02).
        // A device that cannot run the average draws the old softened way
        // (`softenedToShrink`), which glides and is softer: every Mac with
        // Apple silicon runs it.
        if DocumentRenderer.areaShrinkKernel != nil {
            #expect(report.sharpness >= 0.9)
        } else {
            print("ZOOMGLIDE this device cannot run the averaging shrink; sharpness not judged")
        }
    }

    /// Where the average cannot run, the old way still glides: softened by
    /// half a frame pixel before the plain shrink.
    @Test func theSoftenedWayStillGlides() throws {
        let report = try Self.measure(.keyedScale(.linear), fps: 30, averaging: false)
        print("ZOOMGLIDE softened keyed Scale linear: \(report)")
        #expect(report.stalls == 0)
        #expect(report.worstEdgeError < 0.1)
        #expect(Report.spread(report.worstNeighbourRatio) < 1.25)
    }
}

/// Writes every frame of the zoom, for the reel the audit shows. Runs only
/// when `ZOOMGLIDE_REEL` names a folder; `ZOOMGLIDE_REEL_SOURCE` may name a
/// real Retina screenshot to zoom on instead of the drawn one, and
/// `ZOOMGLIDE_REEL_BEFORE` draws it the softened way the average replaced.
@Suite("A slow zoom on a screenshot glides: the reel")
struct ZoomGlideReel {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["ZOOMGLIDE_REEL"] != nil))
    func writeFrames() throws {
        let env = ProcessInfo.processInfo.environment
        let folder = URL(fileURLWithPath: try #require(env["ZOOMGLIDE_REEL"]))
        let fps = Double(env["ZOOMGLIDE_REEL_FPS"] ?? "30") ?? 30
        let shot: CGImage
        if let path = env["ZOOMGLIDE_REEL_SOURCE"],
           let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
           let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            shot = image
        } else {
            shot = try #require(ZoomGlideTests.screenshot())
        }
        let store = ImageStore()
        let ref = store.register(shot)
        let canvas = ZoomGlideTests.canvas
        let width = CGFloat(shot.width) * canvas.height / CGFloat(shot.height)
        var layer = Layer(name: "Screenshot", content: .image(ref),
                          frame: CGRect(x: (canvas.width - width) / 2, y: 0, width: width, height: canvas.height))
        layer.style.shadows = []
        layer.motions = [LayerMotion(property: .scale, from: .number(100), to: .number(120),
                                     timing: MotionTiming(startMS: 0, durationMS: 8000),
                                     curve: .linear, repeats: .once)]
        var doc = PhotonzDocument(canvasSize: canvas, layers: [layer])
        doc.durationMS = 8000
        let renderer = DocumentRenderer(compositing: .sRGB)
        // The way it was drawn before the average, for the before half.
        renderer.shrinksByAveraging = env["ZOOMGLIDE_REEL_BEFORE"] == nil
        let count = Int(8 * fps)
        for index in 0..<count {
            let ms = Int((Double(index) * 1000 / fps).rounded(.up))
            let image = try #require(renderer.render(doc.drawn(atTimeMS: ms), store: store))
            let url = folder.appendingPathComponent(String(format: "f%04d.png", index))
            let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
            CGImageDestinationAddImage(dest, image, nil)
            #expect(CGImageDestinationFinalize(dest))
        }
    }
}

extension ZoomGlideReel {
    /// Writes the scene as a project a walk can open: the drawn Retina
    /// screenshot on a 1080p video, Scale keyed 100% to 120% over 8 s. Runs
    /// only when `ZOOMGLIDE_PROJECT` names the package to write
    /// (`Scripts/playtest/fixtures/slow-zoom-on-a-screenshot.photonz`).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["ZOOMGLIDE_PROJECT"] != nil))
    func writeProject() throws {
        let path = try #require(ProcessInfo.processInfo.environment["ZOOMGLIDE_PROJECT"])
        let store = ImageStore()
        let ref = store.register(try #require(ZoomGlideTests.screenshot()))
        var doc = ZoomGlideTests.document(ref: ref, way: .keyedScale(.linear))
        doc.layers[0].name = "Screenshot"
        try PackageIO.write(doc, store: store, to: URL(fileURLWithPath: path))
    }
}
