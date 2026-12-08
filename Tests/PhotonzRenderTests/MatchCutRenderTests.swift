import CoreGraphics
import Foundation
import ImageIO
import PhotonzCore
import PhotonzRender
import Testing

/// The measured bar of task `match-cuts-and-morphs-one-shot-s-element-becomes`,
/// read off the real renderer at 30 frames a second (the export's rate), for a
/// match cut at its usual length, curve and motion blur between two pictures
/// that are nowhere black:
///
/// - **Solid at the midpoint.** The element drawn on its own over black and
///   over white comes out the same inside its box: nothing behind it shows
///   through, while the frame round it is half way through its dissolve.
/// - **A smooth path.** The element, found in each frame by where its ink is,
///   only ever goes on toward where it lands, and no frame's step jumps
///   against the steps beside it.
/// - **No hitch.** No frame of the whole picture jumps or stalls against the
///   frames beside it (`DepthTransitionEaseRenderTests.hitches`).
@Suite("The match cut, as drawn")
struct MatchCutRenderTests {

    static let canvas = DepthTransitionEaseRenderTests.canvas
    static let match = TransitionMatch(from: CGRect(x: 0.1, y: 0.6, width: 0.2, height: 0.2),
                                       to: CGRect(x: 0.4, y: 0.1, width: 0.5, height: 0.6))

    static func ground(_ hex: String) -> Layer {
        Layer(name: "Ground", content: .annotation(AnnotationContent(
            shape: .rectangle, strokeWidth: 0, colorHex: hex, start: .zero,
            end: CGPoint(x: canvas.width, y: canvas.height), fillColorHex: hex)),
              frame: CGRect(origin: .zero, size: canvas))
    }

    static func render(_ layers: [Layer], store: ImageStore) throws -> [UInt8] {
        TextRevealRenderTests.bytes(try #require(DocumentRenderer().render(
            PhotonzDocument(canvasSize: canvas, layers: layers), store: store)))
    }

    /// The moments of every frame of `transition` on a cut at one second.
    static func moments(_ transition: ClipTransition) -> [Int] {
        let start = 1000 - transition.beforeMS
        let count = Int((Double(transition.spanMS) / 1000 * 30).rounded())
        return (0...count).map { start + Int((Double($0) * 1000 / 30).rounded()) }
    }

    static func element(_ pictures: [Layer], of shot: Layer) -> Layer? {
        pictures.first { $0.name == "\(shot.name) element" }
    }

    /// The box the bright pixels of `bytes` make, or nil for none.
    static func inkBox(_ bytes: [UInt8]) -> CGRect? {
        let w = Int(canvas.width), h = Int(canvas.height)
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 4
                if Int(bytes[i]) + Int(bytes[i + 1]) + Int(bytes[i + 2]) > 60 {
                    minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                }
            }
        }
        guard maxX >= minX else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    @Test("At the midpoint the element is fully opaque: over black and over white it is the same picture")
    func solidAtTheMidpoint() throws {
        let store = ImageStore()
        let a = try DepthTransitionEaseRenderTests.shot(0, store), b = try DepthTransitionEaseRenderTests.shot(1, store)
        let transition = ClipTransition(kind: .matchCut, motionBlur: false, match: Self.match)
        let mid = 1000 - transition.beforeMS + transition.lengthMS / 2
        let pictures = Layer.transitionFrame(transition, atMS: mid, cutAtMS: 1000, outgoing: a, incoming: b,
                                             canvas: Self.canvas)
        let card = try #require(Self.element(pictures, of: a))
        let overBlack = try Self.render([Self.ground("#000000"), card], store: store)
        let overWhite = try Self.render([Self.ground("#FFFFFF"), card], store: store)
        let inside = card.frame.insetBy(dx: 3, dy: 3)
        let w = Int(Self.canvas.width)
        var worst = 0
        for y in Int(inside.minY)..<Int(inside.maxY) {
            for x in Int(inside.minX)..<Int(inside.maxX) {
                let i = (y * w + x) * 4
                for c in 0..<3 { worst = max(worst, abs(Int(overBlack[i + c]) - Int(overWhite[i + c]))) }
            }
        }
        #expect(worst <= 3, "the most any channel inside the element moved with what is behind it: \(worst) of 255")
        print("match cut midpoint: element moved \(worst) of 255 with what is behind it")
        // ...while the frame round it is half way through its dissolve.
        let coming = try #require(pictures.first { $0.id == b.id })
        #expect(abs(coming.style.opacity - 0.5) < 0.03)
    }

    @Test("Frame by frame the element only goes on toward where it lands, with no step jumping against its neighbours")
    func smoothPath() throws {
        let store = ImageStore()
        let a = try DepthTransitionEaseRenderTests.shot(0, store), b = try DepthTransitionEaseRenderTests.shot(1, store)
        let transition = ClipTransition(kind: .matchCut, match: Self.match)
        var centres: [CGPoint] = []
        for ms in Self.moments(transition) {
            let pictures = Layer.transitionFrame(transition, atMS: ms, cutAtMS: 1000, outgoing: a, incoming: b,
                                                 canvas: Self.canvas)
            guard let card = Self.element(pictures, of: a),
                  let box = Self.inkBox(try Self.render([Self.ground("#000000"), card], store: store)) else { continue }
            centres.append(CGPoint(x: box.midX, y: box.midY))
        }
        #expect(centres.count >= Self.moments(transition).count - 3, "the element is on screen through the move: \(centres.count) frames")
        let land = CGPoint(x: Self.canvas.width * 0.65, y: Self.canvas.height * 0.4)
        let distances = centres.map { hypot($0.x - land.x, $0.y - land.y) }
        // Only ever closer (a pixel of rounding allowed).
        #expect(zip(distances, distances.dropFirst()).allSatisfy { $1 <= $0 + 1.5 }, "\(distances)")
        let steps = zip(centres, centres.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
        let total = steps.reduce(0, +)
        #expect(steps.max() ?? 0 <= total / 4, "no frame carries a quarter of the path: \(steps)")
        print("match cut path: \(steps.count) steps, biggest \(((steps.max() ?? 0) / max(total, 1) * 1000).rounded() / 10) percent of \(total.rounded()) px")
        for n in 1..<max(1, steps.count - 1) where steps[n] > total / 40 {
            let beside = (steps[n - 1] + steps[n + 1]) / 2
            #expect(steps[n] <= beside * 2 + 2, "frame \(n) jumps: \(steps)")
        }
    }

    @Test("No frame of the whole picture is a hitch, at the usual length and a tenth either side")
    func noHitch() throws {
        let store = ImageStore()
        let a = try DepthTransitionEaseRenderTests.shot(0, store), b = try DepthTransitionEaseRenderTests.shot(1, store)
        for length in [500, 600, 700] {
            let transition = ClipTransition(kind: .matchCut, lengthMS: length, match: Self.match)
            let frames = try ModernTransitionRenderTests.frames(transition, a, b, store: store)
            let steps = zip(frames, frames.dropFirst()).map { DepthTransitionEaseRenderTests.step($0, $1) }
            #expect(DepthTransitionEaseRenderTests.hitches(steps) == 0,
                    "\(length) ms: \(steps.map { ($0 * 1000).rounded() / 1000 })")
        }
    }
}

/// The reels in the task's audit, written only when asked
/// (`PHOTONZ_MATCH_CUT_REEL=<folder>`): every frame of a match cut and of a
/// cross dissolve between two real screenshots of the app, and a Magic Move
/// between two title pages, at 30 frames a second and at a quarter speed,
/// as PNGs for ffmpeg to join.
@Suite("The match cut's reels")
struct MatchCutReelFrames {

    static let folder = ProcessInfo.processInfo.environment["PHOTONZ_MATCH_CUT_REEL"]
    static let canvas = CGSize(width: 1728, height: 990)

    static func image(_ path: String) throws -> CGImage {
        let source = try #require(CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil))
        return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    static func picture(_ path: String, store: ImageStore) throws -> Layer {
        let image = try image(path)
        return Layer(name: (path as NSString).lastPathComponent, content: .image(store.register(image)),
                     frame: CGRect(origin: .zero, size: canvas))
    }

    static func words(_ name: String, _ string: String, size: CGFloat, weight: TextWeight, hex: String,
                      _ frame: CGRect) -> Layer {
        Layer(name: name, content: .text(TextContent(string: string, fontSize: size, colorHex: hex, weight: weight,
                                                     alignment: .center)), frame: frame)
    }

    static func write(_ transition: ClipTransition, _ a: Layer, _ b: Layer, to folder: String,
                      rate: Double, store: ImageStore) throws {
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let cut = 2000
        let start = cut - transition.beforeMS - 700, end = cut + transition.afterMS + 900
        let count = Int((Double(end - start) / 1000 * rate).rounded())
        let ground = MatchCutRenderTests.ground("#000000")
        for n in 0...count {
            // The frames' own moments, on the clock a reel's player keeps.
            let ms = start + Int((Double(n) * 1000 / rate).rounded())
            let from = cut - transition.beforeMS, to = cut + transition.afterMS
            let shown: [Layer] = ms < from ? [a] : ms >= to ? [b]
                : Layer.transitionFrame(transition, atMS: ms, cutAtMS: cut, outgoing: a, incoming: b, canvas: canvas)
            var document = PhotonzDocument(canvasSize: canvas, layers: [ground] + shown)
            document.layers[0].frame = CGRect(origin: .zero, size: canvas)
            let image = try #require(DocumentRenderer().render(document, store: store))
            let url = URL(fileURLWithPath: folder).appendingPathComponent(String(format: "f%04d.png", n))
            let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
            CGImageDestinationAddImage(destination, image, nil)
            #expect(CGImageDestinationFinalize(destination))
        }
    }

    @Test("Frames for the reels", .enabled(if: folder != nil))
    func frames() throws {
        let root = try #require(Self.folder)
        let store = ImageStore()
        let audits = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("queue/audits").path
        let a = try Self.picture(audits + "/2026-12-06-modern-transitions-2-modern-tiles-sc.png", store: store)
        // The next shot: the Transitions panel's tiles, lifted out of the
        // app and shown large on a dark ground beside a line of words.
        let tiles = try #require(Self.image(audits + "/2026-12-06-modern-transitions-2-modern-tiles-sc.png")
            .cropping(to: CGRect(x: 1472, y: 290, width: 252, height: 340)))
        let w = Self.canvas.width, h = Self.canvas.height
        let hero = CGRect(x: w * 0.5, y: h * 0.12, width: h * 0.76 * 252 / 340, height: h * 0.76)
        let ground = Layer(name: "Ground", content: .annotation(AnnotationContent(
            shape: .rectangle, strokeWidth: 0, colorHex: "#10131F", start: .zero,
            end: CGPoint(x: w, y: h), fillColorHex: "#10131F")), frame: CGRect(origin: .zero, size: Self.canvas))
        var panel = Layer(name: "Tiles", content: .image(store.register(tiles)), frame: hero)
        panel.style.cornerRadius = 18
        let b = Layer(name: "Hero", content: .group(GroupContent(children: [
            ground, panel,
            Self.words("Line", "Twenty one ways in.", size: 72, weight: .bold, hex: "#FFFFFF",
                       CGRect(x: w * 0.06, y: h * 0.42, width: w * 0.42, height: 110)),
        ], isFrame: true)), frame: CGRect(origin: .zero, size: Self.canvas))
        // The tiles in the app's panel, growing into the tiles in the hero.
        let match = TransitionMatch(from: CGRect(x: 1472 / w, y: 290 / h, width: 252 / w, height: 340 / h),
                                    to: CGRect(x: hero.minX / w, y: hero.minY / h, width: hero.width / w,
                                               height: hero.height / h))
        let cut = ClipTransition(kind: .matchCut, match: match)
        let dissolve = ClipTransition(kind: .dissolve, lengthMS: cut.lengthMS)
        for (name, rate) in [("", 30.0), ("-quarter", 120.0)] {
            try Self.write(cut, a, b, to: root + "/after" + name, rate: rate, store: store)
            try Self.write(dissolve, a, b, to: root + "/before" + name, rate: rate, store: store)
        }
        // Two title pages: the name moves and grows, the line under it goes
        // and a new one comes.
        let back = Layer(name: "Background", content: .annotation(AnnotationContent(
            shape: .rectangle, strokeWidth: 0, colorHex: "#0B0D1A", start: .zero,
            end: CGPoint(x: w, y: h), fillColorHex: "#0B0D1A")), frame: CGRect(origin: .zero, size: Self.canvas))
        let one = Layer(name: "Page one", content: .group(GroupContent(children: [
            back,
            Self.words("Name", "Photonz", size: 64, weight: .bold, hex: "#FFFFFF",
                       CGRect(x: 120, y: 120, width: 360, height: 90)),
            Self.words("Line", "Capture. Mark up. Cut.", size: 40, weight: .medium, hex: "#9AA3C7",
                       CGRect(x: 120, y: 820, width: 700, height: 60)),
        ], isFrame: true)), frame: CGRect(origin: .zero, size: Self.canvas))
        let two = Layer(name: "Page two", content: .group(GroupContent(children: [
            back.duplicated(),
            Self.words("Name", "Photonz", size: 192, weight: .bold, hex: "#FFFFFF",
                       CGRect(x: w / 2 - 540, y: h / 2 - 160, width: 1080, height: 270)),
            Self.words("Tag", "Now with match cuts", size: 48, weight: .semibold, hex: "#7FB2FF",
                       CGRect(x: w / 2 - 400, y: h / 2 + 140, width: 800, height: 70)),
        ], isFrame: true)), frame: CGRect(origin: .zero, size: Self.canvas))
        var twoNamed = two
        twoNamed.children[0].name = "Background"
        for (name, rate) in [("", 30.0), ("-quarter", 120.0)] {
            try Self.write(ClipTransition(kind: .matchCut), one, twoNamed, to: root + "/magic" + name, rate: rate,
                           store: store)
        }
        // Two of the app's own title pages, inserted the way Sequence > Insert
        // Title Page does, with a match cut on the join: drawn the way the
        // document draws any moment, their own designs and all.
        let take = MovieRef(pixelSize: CGSize(width: 1920, height: 1080), durationMS: 8000)
        var pick: (BuiltInTitle, BuiltInTitle)?
        for first in BuiltInTitle.allCases where first.kind == .titlePage {
            for second in BuiltInTitle.allCases where second.kind == .titlePage && second != first {
                var doc = PhotonzDocument.recording(take, name: "take")
                let clip = doc.layers[0].id
                guard let a = doc.insertTitle(.builtIn(first), beforeClip: clip),
                      let b = doc.insertTitle(.builtIn(second), beforeClip: clip),
                      let one = doc.layer(id: a.layerID), let two = doc.layer(id: b.layerID) else { continue }
                let names = doc.matchCutNames(at: .edit(outgoing: a.layerID, incoming: b.layerID))
                let moves = names.contains { name in
                    one.children.first { $0.name == name }?.frame != two.children.first { $0.name == name }?.frame
                }
                if names.contains("Title"), moves, pick == nil { pick = (first, second) }
            }
        }
        let (first, second) = try #require(pick)
        print("match cut pages: \(first.rawValue) to \(second.rawValue)")
        var doc = PhotonzDocument.recording(take, name: "take")
        let clip = doc.layers[0].id
        let firstPage = doc.insertTitle(.builtIn(first), beforeClip: clip)
        let secondPage = doc.insertTitle(.builtIn(second), beforeClip: clip)
        let pageA = try #require(firstPage), pageB = try #require(secondPage)
        let place = TimelineCutPlace.edit(outgoing: pageA.layerID, incoming: pageB.layerID)
        let set = doc.setTransition(ClipTransition(kind: .matchCut), at: place)
        #expect(set)
        let at = try #require(doc.documentCut(at: place)).atMS
        for (name, rate) in [("", 30.0), ("-quarter", 120.0)] {
            let folder = root + "/pages" + name
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let count = Int((2.6 * rate).rounded())
            for n in 0...count {
                let ms = at - 1300 + Int((Double(n) * 1000 / rate).rounded())
                let image = try #require(DocumentRenderer().render(doc.drawn(atTimeMS: ms), store: store))
                let url = URL(fileURLWithPath: folder).appendingPathComponent(String(format: "f%04d.png", n))
                let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
                CGImageDestinationAddImage(destination, image, nil)
                #expect(CGImageDestinationFinalize(destination))
            }
        }
    }
}
