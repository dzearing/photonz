import CoreGraphics
import Foundation
import ImageIO
import PhotonzCore
import Testing
@testable import PhotonzRender

/// 3D words that look designed (`3d-words-and-end-cards-that-look-designed-not-li`):
/// a word extrudes from its font's own letter shapes, so its block follows
/// every curve and corner of the type, and its look is sized by its letters.
///
/// Take 1 of the Photonz reel ended on "Photonz", 260 points, black weight,
/// extruded 90 deep with a round bevel of 10 in gloss. Its block was traced
/// out of a picture of the word, which strays from the letters and leaves
/// spikes where corners meet curves. These measure that against the font.
@Suite("3D words follow their letters", .serialized)
struct EndCardTypeTests {

    /// Take 1's word: Photonz, 260 points, black weight, in a box it fits.
    static func takeOneWords() -> TextContent {
        var text = TextContent(string: "Photonz", fontSize: 260)
        text.weight = .bold
        text.weightValue = 900
        text.tracking = -0.04
        text.colorHex = "#8FB8FF"
        return text
    }

    static let box = CGSize(width: 1100, height: 330)

    // MARK: Measuring an outline against the font's

    /// Every point of `path`'s loops, its curves walked in short straight
    /// pieces, as closed polygons.
    static func polygons(_ path: CGPath, step: CGFloat = 0.25) -> [[CGPoint]] {
        var loops: [[CGPoint]] = []
        var current: [CGPoint] = []
        var last = CGPoint.zero
        func add(_ p: CGPoint) { current.append(p); last = p }
        path.applyWithBlock { element in
            let e = element.pointee
            switch e.type {
            case .moveToPoint:
                if current.count > 2 { loops.append(current) }
                current = []
                add(e.points[0])
            case .addLineToPoint:
                add(e.points[0])
            case .addQuadCurveToPoint:
                let p0 = last, c = e.points[0], p1 = e.points[1]
                let n = max(4, Int(hypot(p1.x - p0.x, p1.y - p0.y) / step))
                for k in 1...n {
                    let t = CGFloat(k) / CGFloat(n), u = 1 - t
                    add(CGPoint(x: u * u * p0.x + 2 * u * t * c.x + t * t * p1.x,
                                y: u * u * p0.y + 2 * u * t * c.y + t * t * p1.y))
                }
            case .addCurveToPoint:
                let p0 = last, c1 = e.points[0], c2 = e.points[1], p1 = e.points[2]
                let n = max(4, Int(hypot(p1.x - p0.x, p1.y - p0.y) / step))
                for k in 1...n {
                    let t = CGFloat(k) / CGFloat(n), u = 1 - t
                    let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
                    add(CGPoint(x: a * p0.x + b * c1.x + c * c2.x + d * p1.x,
                                y: a * p0.y + b * c1.y + c * c2.y + d * p1.y))
                }
            case .closeSubpath:
                if current.count > 2 { loops.append(current) }
                current = []
            @unknown default:
                break
            }
        }
        if current.count > 2 { loops.append(current) }
        return loops
    }

    static func distance(_ p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let length2 = dx * dx + dy * dy
        guard length2 > 1e-12 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = min(1, max(0, ((p.x - a.x) * dx + (p.y - a.y) * dy) / length2))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    /// How far `outline` strays from `font`: every point of the outline,
    /// walked every half point, measured to the nearest edge of the font's
    /// own outline. The worst, the 99th percentile, and how many separate
    /// runs stray past a pixel (spikes and bumps a person sees).
    static func stray(_ outline: CGPath, from font: CGPath) -> (worst: CGFloat, p99: CGFloat, spikes: Int) {
        let target = polygons(font)
        var segments: [(CGPoint, CGPoint)] = []
        for loop in target { for i in 0..<loop.count { segments.append((loop[i], loop[(i + 1) % loop.count])) } }
        var distances: [CGFloat] = []
        var spikes = 0
        for loop in polygons(outline, step: 0.5) {
            var inSpike = false
            var firstInSpike = false
            for (i, p) in loop.enumerated() {
                var best = CGFloat.greatestFiniteMagnitude
                for (a, b) in segments {
                    // Cheap reject: the segment's box is farther than the best.
                    if min(a.x, b.x) - p.x > best || p.x - max(a.x, b.x) > best
                        || min(a.y, b.y) - p.y > best || p.y - max(a.y, b.y) > best { continue }
                    best = min(best, distance(p, toSegment: a, b))
                }
                distances.append(best)
                let out = best > 1
                if out && !inSpike { spikes += 1; if i == 0 { firstInSpike = true } }
                inSpike = out
            }
            // A run crossing the loop's start is one run, not two.
            if firstInSpike && inSpike && spikes > 1 { spikes -= 1 }
        }
        distances.sort()
        let p99 = distances.isEmpty ? 0 : distances[min(distances.count - 1, Int(Double(distances.count) * 0.99))]
        return (distances.last ?? 0, p99, spikes)
    }

    /// The word drawn flat on clear, as the renderer draws it to dress and
    /// trace a solid.
    static func flatPicture(_ text: TextContent, store: ImageStore) throws -> CGImage {
        let layer = Layer(name: "Words", content: .text(text), frame: CGRect(origin: .zero, size: box))
        let alone = PhotonzDocument(canvasSize: box, layers: [layer])
        let scale = SolidShape.traceScale(for: box)
        return try #require(DocumentRenderer(forStills: true).render(alone, store: store, scale: scale))
    }

    // MARK: Tests

    @Test("Take 1's word, traced from its picture as it was, strays from its letters: the before")
    func tracedStrays() throws {
        let text = Self.takeOneWords()
        let font = try #require(TextRasterizer.outlinePath(text, size: Self.box))
        let picture = try Self.flatPicture(text, store: ImageStore())
        let traced = try #require(SolidShape.trace(picture, size: Self.box,
                                                   extrusion: Extrusion(depth: 90, bevel: 10, finish: .gloss, edge: .round),
                                                   stamp: 0))
        let measure = Self.stray(traced.outline, from: font)
        print("traced outline against the font: worst \(measure.worst) px, p99 \(measure.p99) px, spikes \(measure.spikes)")
        // The before this task fixes: a traced outline is off by more than
        // the bar somewhere along it.
        #expect(measure.worst > 0.5, "worst \(measure.worst)")
    }

    @Test("Words extrude from their font's own outline: under half a pixel off anywhere, no spikes")
    func wordsFollowTheirFont() throws {
        let text = Self.takeOneWords()
        let font = try #require(TextRasterizer.outlinePath(text, size: Self.box))
        let picture = try Self.flatPicture(text, store: ImageStore())
        let layer = Layer(name: "Words", content: .text(text), frame: CGRect(origin: .zero, size: Self.box))
        let shape = try #require(SolidShape.make(for: layer, picture: picture, size: Self.box,
                                                 extrusion: Extrusion.standard(for: layer), stamp: 0))
        #expect(shape.fromLetters)
        let measure = Self.stray(shape.outline, from: font)
        print("vector outline against the font: worst \(measure.worst) px, p99 \(measure.p99) px, spikes \(measure.spikes)")
        #expect(measure.worst < 0.5, "worst \(measure.worst)")
        #expect(measure.spikes == 0)
    }

    @Test("Small words follow their letters too")
    func smallWordsStayClean() throws {
        var text = Self.takeOneWords()
        text.fontSize = 28
        let size = CGSize(width: 140, height: 40)
        let font = try #require(TextRasterizer.outlinePath(text, size: size))
        let layer = Layer(name: "Words", content: .text(text), frame: CGRect(origin: .zero, size: size))
        let alone = PhotonzDocument(canvasSize: size, layers: [layer])
        let picture = try #require(DocumentRenderer(forStills: true).render(alone, store: ImageStore(),
                                                                            scale: SolidShape.traceScale(for: size)))
        let shape = try #require(SolidShape.make(for: layer, picture: picture, size: size,
                                                 extrusion: Extrusion.standard(for: layer), stamp: 0))
        #expect(shape.fromLetters)
        let measure = Self.stray(shape.outline, from: font)
        #expect(measure.worst < 0.25, "worst \(measure.worst)")
    }

    @Test("Words on a plate keep the traced outline: the plate is part of what extrudes")
    func plateStaysTraced() throws {
        var text = Self.takeOneWords()
        text.plateHex = "#FFFFFF"
        let layer = Layer(name: "Words", content: .text(text), frame: CGRect(origin: .zero, size: Self.box))
        let picture = try Self.flatPicture(text, store: ImageStore())
        let shape = try #require(SolidShape.make(for: layer, picture: picture, size: Self.box,
                                                 extrusion: Extrusion.standard(for: layer), stamp: 0))
        #expect(!shape.fromLetters)
    }

    @Test("The standard look is a slab with a thin chamfer, sized by the letters, not the box")
    func standardLookIsRestrained() {
        let layer = Layer(name: "Words", content: .text(Self.takeOneWords()), frame: CGRect(origin: .zero, size: Self.box))
        let look = Extrusion.standard(for: layer)
        let letters = layer.extrusionLetterHeight
        #expect(look.finish == .satin && look.edge == .chamfer)
        // The study's range: a chamfer of 1.5 to 5 percent of the letters'
        // height, a block at most a quarter of it deep.
        #expect(look.bevel / letters >= 0.015 && look.bevel / letters <= 0.05, "\(look.bevel / letters)")
        #expect(look.depth / letters <= 0.25, "\(look.depth / letters)")
        // Take 1's was neither.
        #expect(10 / letters > 0.05 || 90 / letters > 0.25)
    }

    // MARK: How the looks are drawn

    /// An end card: a dark backdrop and a word in the middle, turned a little
    /// the way take 1's held (tip 8, swing -14), lit as take 1's was.
    static func card(_ text: TextContent, extrusion: Extrusion?, store: ImageStore,
                     canvas: CGSize = CGSize(width: 1920, height: 1080), lightAngle: Double = 120) -> (PhotonzDocument, Layer) {
        let dark = ModelRenderTests.solid(Int(canvas.width), Int(canvas.height), red: 0.043, green: 0.047, blue: 0.063)
        let backdrop = Layer(name: "Back", content: .image(store.register(dark)), frame: CGRect(origin: .zero, size: canvas))
        var words = Layer(name: "Words", content: .text(text),
                          frame: CGRect(x: (canvas.width - box.width) / 2, y: (canvas.height - box.height) / 2,
                                        width: box.width, height: box.height))
        words.extrusion = extrusion
        words.turn3D = LayerTurn3D(rotationX: 8, rotationY: -14)
        var doc = PhotonzDocument(canvasSize: canvas, layers: [backdrop, words])
        doc.light = SceneLight(angle: lightAngle, altitude: 55)
        return (doc, words)
    }

    /// The share of a word's pixels lit well past its own middle brightness
    /// (a highlight), and how many it has at all; the word is found as the
    /// solid's own coverage, drawn alone.
    static func highlights(_ doc: PhotonzDocument, words: Layer, store: ImageStore) throws -> (share: Double, count: Int, saturation: Double, clipped: Double) {
        let full = SceneLightRenderTests.Pixels(try #require(DocumentRenderer().render(doc, store: store)))
        var alone = doc
        alone.layers = alone.layers.filter { $0.id == words.id }
        let mask = SceneLightRenderTests.Pixels(try #require(DocumentRenderer().render(alone, store: store)))
        var lights: [Double] = []
        var saturation = 0.0
        for y in 0..<full.height { for x in 0..<full.width where mask.alpha(x, y) > 250 {
            let i = (y * full.width + x) * 4
            let r = Double(full.data[i]), g = Double(full.data[i + 1]), b = Double(full.data[i + 2])
            lights.append((0.2126 * r + 0.7152 * g + 0.0722 * b) / 255)
            let high = max(r, g, b), low = min(r, g, b)
            saturation += high > 0 ? (high - low) / high : 0
        } }
        guard !lights.isEmpty else { return (0, 0, 0, 0) }
        let middle = lights.sorted()[lights.count / 2]
        let lit = lights.filter { $0 > middle + 0.2 }.count
        let clipped = lights.filter { $0 > 0.97 }.count
        return (Double(lit) / Double(lights.count), lit, saturation / Double(lights.count),
                Double(clipped) / Double(lights.count))
    }

    static func save(_ doc: PhotonzDocument, store: ImageStore, as name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["PHOTONZ_ENDCARD_OUT"] else { return }
        let image = try #require(DocumentRenderer().render(doc, store: store))
        let url = URL(fileURLWithPath: folder).appendingPathComponent(name + ".png")
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
    }

    @Test("Each look keeps its face calm and puts its light on its edge: a line, not a sheen")
    func looksLightTheirEdges() throws {
        let store = ImageStore()
        var text = Self.takeOneWords()
        for finish in ExtrusionFinish.looks {
            text.colorHex = finish == .glass ? "#A9C8FF" : "#D9DCE3"
            let layer = Layer(name: "Words", content: .text(text), frame: CGRect(origin: .zero, size: Self.box))
            let look = Extrusion.look(finish, letterHeight: layer.extrusionLetterHeight)
            let (doc, words) = Self.card(text, extrusion: look, store: store)
            try Self.save(doc, store: store, as: "look-\(finish.rawValue)")
            let lit = try Self.highlights(doc, words: words, store: store)
            print("\(finish.rawValue): highlight share \(lit.share), clipped \(lit.clipped), saturation \(lit.saturation)")
            // The 96 reference end cards' highlight share runs to 0.33 at
            // their 90th percentile; a calm face stays well under it.
            #expect(lit.share < 0.2, "\(finish) \(lit.share)")
            // A calm face is never burnt to white.
            #expect(lit.clipped < 0.05, "\(finish) clipped \(lit.clipped)")
        }
        // Take 1 as it was set (a round bevel 10, 90 deep, gloss, a blue to
        // violet gradient), drawn on today's renderer, for the audit.
        var gradient = Self.takeOneWords()
        gradient.fill = Paint(hex: "#8FB8FF", kind: .linear,
                              stops: [GradientStop(hex: "#8FB8FF", position: 0), GradientStop(hex: "#9A7CFF", position: 1)],
                              angle: 90)
        let (old, oldWords) = Self.card(gradient, extrusion: Extrusion(depth: 90, bevel: 10, finish: .gloss, edge: .round),
                                        store: store)
        try Self.save(old, store: store, as: "take-1-setup")
        let oldLit = try Self.highlights(old, words: oldWords, store: store)
        print("take 1 setup: highlight share \(oldLit.share), clipped \(oldLit.clipped), saturation \(oldLit.saturation)")
    }

    @Test("Moving the scene light sweeps the light along the edges: the lit edge pixels move")
    func lightSweeps() throws {
        let store = ImageStore()
        var text = Self.takeOneWords()
        text.colorHex = "#D9DCE3"
        let layer = Layer(name: "Words", content: .text(text), frame: CGRect(origin: .zero, size: Self.box))
        let look = Extrusion.standard(for: layer)
        func lit(_ angle: Double) throws -> Set<Int> {
            let (doc, _) = Self.card(text, extrusion: look, store: store, lightAngle: angle)
            let px = SceneLightRenderTests.Pixels(try #require(DocumentRenderer().render(doc, store: store)))
            var bright = Set<Int>()
            for y in 0..<px.height { for x in 0..<px.width {
                let i = (y * px.width + x) * 4
                let l = (0.2126 * Double(px.data[i]) + 0.7152 * Double(px.data[i + 1]) + 0.0722 * Double(px.data[i + 2])) / 255
                if l > 0.8 { bright.insert(y * px.width + x) }
            } }
            return bright
        }
        let from = try lit(200), to = try lit(60)
        let moved = from.symmetricDifference(to).count
        print("light sweep: \(from.count) bright pixels at 200, \(to.count) at 60, \(moved) changed")
        #expect(moved > max(from.count, to.count) / 4, "\(moved) of \(from.count), \(to.count)")
    }

    /// Frames for the audit's reel, only when asked: each look turning a few
    /// degrees while the light sweeps across it, at the size the study's end
    /// cards set their wordmarks (about a quarter of the frame across).
    @Test("Reel frames for the audit, when PHOTONZ_ENDCARD_REEL names a folder")
    func reelFrames() throws {
        guard let folder = ProcessInfo.processInfo.environment["PHOTONZ_ENDCARD_REEL"] else { return }
        let store = ImageStore()
        let frames = 60
        var takeOne = Self.takeOneWords()
        takeOne.fill = Paint(hex: "#8FB8FF", kind: .linear,
                             stops: [GradientStop(hex: "#8FB8FF", position: 0), GradientStop(hex: "#9A7CFF", position: 1)],
                             angle: 90)
        var shots: [(String, TextContent, Extrusion?)] = [
            ("0-take-1-setup", takeOne, Extrusion(depth: 90, bevel: 10, finish: .gloss, edge: .round)),
        ]
        for (index, finish) in ExtrusionFinish.looks.enumerated() {
            var text = Self.takeOneWords()
            text.fontSize = 150
            text.tracking = -0.02
            text.alignment = .center
            text.verticalAlignment = .middle
            text.colorHex = finish == .glass ? "#A9C8FF" : "#D9DCE3"
            let layer = Layer(name: "Words", content: .text(text), frame: CGRect(origin: .zero, size: Self.box))
            shots.append(("\(index + 1)-\(finish.rawValue)", text, Extrusion.look(finish, letterHeight: layer.extrusionLetterHeight)))
        }
        var flat = Self.takeOneWords()
        flat.fontSize = 150
        flat.tracking = -0.02
        flat.alignment = .center
        flat.verticalAlignment = .middle
        flat.colorHex = "#F2F2F5"
        shots.append(("5-flat", flat, nil))
        for (name, text, extrusion) in shots {
            let shotFolder = URL(fileURLWithPath: folder).appendingPathComponent(name)
            try FileManager.default.createDirectory(at: shotFolder, withIntermediateDirectories: true)
            for frame in 0..<frames {
                let t = Double(frame) / Double(frames - 1)
                let eased = t * t * (3 - 2 * t)
                var (doc, words) = Self.card(text, extrusion: extrusion, store: store, lightAngle: 50 + 90 * eased)
                doc.updateLayer(id: words.id) { $0.turn3D = LayerTurn3D(rotationX: 6 - 2 * eased, rotationY: -18 + 10 * eased) }
                let image = try #require(DocumentRenderer().render(doc, store: store))
                let url = shotFolder.appendingPathComponent(String(format: "%03d.png", frame))
                let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
                CGImageDestinationAddImage(destination, image, nil)
                _ = CGImageDestinationFinalize(destination)
            }
        }
    }
}
