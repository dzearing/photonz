import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// A solid glows from within under a real light (`a-solid-can-glow-from-
/// within-in-a-colour-frosted`): frosted panes in a dark hall, as the
/// Lamplighter reel stands them, each wearing a Glow. The pane reads as a
/// lit object against the dark behind it, the glossy floor under it takes
/// its colour, and the glow only ever adds light. `PHOTONZ_SOLID_DUMP=<folder>`
/// writes the pictures.
@Suite("A solid glows from within, rendered", .serialized, .filmFrameLight)
struct SolidGlowRenderTests {

    static let canvas = SolidPrimitiveRenderTests.canvas
    /// Two panes standing on the floor, side by side.
    static let frames = [CGRect(x: 230, y: 360, width: 300, height: 250),
                         CGRect(x: 750, y: 360, width: 300, height: 250)]
    static let colours = ["#FF7A1A", "#2A7BFF"]

    /// A dark hall with a glossy black floor and a dim warm lantern, two
    /// frosted panes on the floor; `glows` puts a Glow on each in its colour.
    static func hall(glows: Bool, strength: Double = 1, size: CGFloat = GlowEffect.startingSize,
                     material: NaturalMaterial = .frostedGlass, store: ImageStore) throws -> PhotonzDocument {
        var panes: [Layer] = []
        for (i, frame) in frames.enumerated() {
            let solid = SolidPrimitive(kind: .box, colorHex: "#E8EEF2", depth: 0.08, roundness: 0.1,
                                       height: Double(frame.height / frame.width))
            var pane = try SolidPrimitiveRenderTests.layer(solid, frame: frame, material: material, store: store,
                                                           name: "Pane \(i + 1)")
            if glows {
                pane.style.effects = [.glow(GlowEffect(colorHex: colours[i], size: size, opacity: strength, kind: .inner))]
            }
            panes.append(pane)
        }
        var document = SolidPrimitiveRenderTests.studio(panes, set: "#0C0C0F", floor: "#0E0E10", environment: nil)
        document.setLightKind(.omni)
        document.light?.strength = 0.25
        document.light?.angle = 120
        document.light?.altitude = 35
        document.setFloor { $0.gloss = 0.85 }
        return document
    }

    /// Luminance of a patch (relative, linear) at canvas point `p`.
    static func luminance(_ image: CGImage, at p: CGPoint) -> Double {
        let (r, g, b) = SolidPrimitiveRenderTests.rgb(image, at: CGPoint(x: p.x / canvas.width, y: p.y / canvas.height))
        func lin(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    /// The hue, in degrees, of a patch at canvas point `p`, and how coloured it is.
    static func hue(_ image: CGImage, at p: CGPoint) -> (degrees: Double, chroma: Double) {
        let (r, g, b) = SolidPrimitiveRenderTests.rgb(image, at: CGPoint(x: p.x / canvas.width, y: p.y / canvas.height))
        return hue(r, g, b)
    }

    static func hue(_ r: Double, _ g: Double, _ b: Double) -> (degrees: Double, chroma: Double) {
        let hi = max(r, g, b), lo = min(r, g, b), c = hi - lo
        guard c > 1e-6 else { return (0, 0) }
        var h: Double
        if hi == r { h = (g - b) / c } else if hi == g { h = (b - r) / c + 2 } else { h = (r - g) / c + 4 }
        h *= 60
        if h < 0 { h += 360 }
        return (h, c)
    }

    static func hueOf(_ hex: String) -> Double {
        let v = LitGlow(colorHex: hex).rgb
        return hue(v.x, v.y, v.z).degrees
    }

    static func apart(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b).truncatingRemainder(dividingBy: 360)
        return min(d, 360 - d)
    }

    /// Luminances (relative, linear) of every pixel inside canvas box `box`.
    static func luminances(_ image: CGImage, in box: CGRect) -> [Double] {
        let w = image.width, h = image.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        bytes.withUnsafeMutableBytes { raw in
            CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?
                .draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        func lin(_ v: UInt8) -> Double {
            let c = Double(v) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let kx = Double(w) / canvas.width, ky = Double(h) / canvas.height
        var out: [Double] = []
        for y in max(Int(box.minY * ky), 0)..<min(Int(box.maxY * ky), h) {
            for x in max(Int(box.minX * kx), 0)..<min(Int(box.maxX * kx), w) {
                let i = (y * w + x) * 4
                out.append(0.2126 * lin(bytes[i]) + 0.7152 * lin(bytes[i + 1]) + 0.0722 * lin(bytes[i + 2]))
            }
        }
        return out.sorted()
    }

    /// The mean linear red, green and blue inside canvas box `box`.
    static func meanRGB(_ image: CGImage, in box: CGRect) -> (Double, Double, Double) {
        let w = image.width, h = image.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        bytes.withUnsafeMutableBytes { raw in
            CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?
                .draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        func lin(_ v: UInt8) -> Double {
            let c = Double(v) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let kx = Double(w) / canvas.width, ky = Double(h) / canvas.height
        var sum = (0.0, 0.0, 0.0), n = 0.0
        for y in max(Int(box.minY * ky), 0)..<min(Int(box.maxY * ky), h) {
            for x in max(Int(box.minX * kx), 0)..<min(Int(box.maxX * kx), w) {
                let i = (y * w + x) * 4
                sum.0 += lin(bytes[i]); sum.1 += lin(bytes[i + 1]); sum.2 += lin(bytes[i + 2])
                n += 1
            }
        }
        return n > 0 ? (sum.0 / n, sum.1 / n, sum.2 / n) : (0, 0, 0)
    }

    /// What the glow added inside `box`: how much light (relative
    /// luminance) and its hue, from the picture with it and without.
    static func added(_ with: CGImage, _ without: CGImage, in box: CGRect) -> (light: Double, hue: Double) {
        let a = meanRGB(with, in: box), b = meanRGB(without, in: box)
        let d = (max(a.0 - b.0, 0), max(a.1 - b.1, 0), max(a.2 - b.2, 0))
        return (0.2126 * d.0 + 0.7152 * d.1 + 0.0722 * d.2, hue(d.0, d.1, d.2).degrees)
    }

    @Test func wordsOnAGlowingPaneStayLegible() throws {
        let store = ImageStore()
        let renderer = DocumentRenderer(forStills: true)
        let plain = try Self.hall(glows: true, store: store)
        var worded = plain
        var boxes: [CGRect] = []
        for (i, frame) in Self.frames.enumerated() {
            let box = CGRect(x: frame.minX + 30, y: frame.minY + 40, width: frame.width - 60, height: 110)
            boxes.append(box)
            let words = Layer(name: "Words \(i + 1)",
                              content: .text(TextContent(string: "ready", fontName: "SF Pro", fontSize: 84,
                                                         colorHex: "#FFFFFF", weight: .bold)),
                              frame: box)
            worded.layers.append(words)
            let pane = try #require(worded.layers.first { $0.name == "Pane \(i + 1)" })
            _ = try worded.agentSetModel(AgentModelScreenCall(layer: pane.id.uuidString, surface: "Front",
                                                              show: words.id.uuidString)).get()
        }
        let without = try #require(renderer.render(plain, store: store))
        let with = try #require(renderer.render(worded, store: store))
        SolidPrimitiveRenderTests.write(with, "glow-words")
        for (i, box) in boxes.enumerated() {
            let face = Self.luminances(without, in: box)
            let ink = Self.luminances(with, in: box)
            let faceMid = face[face.count / 2]
            // The brightest few percent of the words' box is the ink.
            let inkTop = ink[Int(Double(ink.count) * 0.97)]
            let contrast = (inkTop + 0.05) / (faceMid + 0.05)
            print(String(format: "[glow] words on pane %d: ink %.3f over face %.3f, %.1f to 1", i + 1, inkTop, faceMid,
                         contrast))
            #expect(contrast >= 4.5, "white words on pane \(i + 1)'s glow read at least 4.5 to 1")
        }
    }

    /// Frosting spreads the glow evenly over the face and gathers it at the
    /// rim: where a pane's words begin, a little in from the edge, the
    /// face is nearly as bright as its middle, and only a thin band at the
    /// very edge is much brighter. Measured on the glow's own light (with minus
    /// without), so the lantern's fall-off across the face does not count.
    @Test func aGlowIsEvenOverTheFaceAndBrighterAtTheRim() throws {
        let store = ImageStore()
        let renderer = DocumentRenderer(forStills: true)
        RealLightMemo.shared.letGo()
        let without = try #require(renderer.render(try Self.hall(glows: false, size: 0, store: store), store: store))
        RealLightMemo.shared.letGo()
        let with = try #require(renderer.render(try Self.hall(glows: true, size: 0, store: store), store: store))
        for (i, frame) in Self.frames.enumerated() {
            let middle = Self.added(with, without, in: CGRect(x: frame.midX - 40, y: frame.midY - 20, width: 80, height: 40)).light
            let words = Self.added(with, without, in: CGRect(x: frame.minX + 60, y: frame.minY + 26, width: 120, height: 30)).light
            let rim = Self.added(with, without, in: CGRect(x: frame.minX + 60, y: frame.minY + 1, width: 120, height: 4)).light
            print(String(format: "[glow] pane %d: middle %.4f, where words begin %.4f (%.2fx), rim %.4f (%.2fx)", i + 1,
                         middle, words, words / middle, rim, rim / middle))
            if ProcessInfo.processInfo.environment["PHOTONZ_GLOW_EXPLORE"] != nil {
                for dy in [2.0, 6, 10, 16, 24, 32, 44, 60, 80, 100, 125] {
                    let row = Self.added(with, without, in: CGRect(x: frame.midX - 40, y: frame.minY + dy, width: 80, height: 2)).light
                    let col = Self.added(with, without, in: CGRect(x: frame.minX + dy, y: frame.midY - 20, width: 2, height: 40)).light
                    print(String(format: "[glow] pane %d at %3.0f in: from top %.2fx, from left %.2fx", i + 1, dy, row / middle, col / middle))
                }
            }
            // Measured 1.21x and 1.22x where the words begin: a gentle rise
            // toward the top edge, past the rim band (it is 1.0x the same
            // distance in from the left). The band 0.16 wide gave 1.45x.
            #expect(words / middle < 1.3, "pane \(i + 1): the face is even where its words begin")
            #expect(rim / middle > 1.8, "pane \(i + 1): the rim is brighter than the face")
        }
    }

    /// The same hall with a matte floor: light reaching it is scattered,
    /// not mirrored, so what it shows is light the glow threw on it.
    static func matteHall(store: ImageStore, glows: Bool = true, haze: Double = 0,
                          size: CGFloat = 20) throws -> PhotonzDocument {
        var document = try hall(glows: glows, size: size, store: store)
        document.setFloor { $0.colorHex = "#4A4A4A"; $0.gloss = 0 }
        // The Lamplighter's lantern, high over the hall.
        document.light?.strength = 0.9
        document.light?.angle = 90
        document.light?.altitude = 80
        document.light?.haze = haze
        return document
    }

    @Test(.disabled(if: ProcessInfo.processInfo.environment["PHOTONZ_GLOW_EXPLORE"] == nil))
    func explore() throws {
        let store = ImageStore()
        let renderer = DocumentRenderer(forStills: true)
        let off = try #require(renderer.render(try Self.matteHall(store: store, glows: false), store: store))
        for size in [CGFloat(0), 6, 20, 40] {
            let on = try #require(renderer.render(try Self.matteHall(store: store, size: size), store: store))
            SolidPrimitiveRenderTests.write(on, "explore-\(Int(size))")
            for (i, frame) in Self.frames.enumerated() {
                let patch = CGRect(x: frame.minX + 40, y: frame.maxY + 8, width: frame.width - 80, height: 40)
                let a = Self.luminances(on, in: patch), c = Self.luminances(off, in: patch)
                let hue = Self.hue(on, at: CGPoint(x: patch.midX, y: patch.midY))
                print(String(format: "[glow] size %.0f pane %d floor %.4f vs unlit %.4f (x%.2f) hue %.0f chroma %.3f",
                             size, i + 1, a.reduce(0, +) / Double(a.count), c.reduce(0, +) / Double(c.count),
                             a.reduce(0, +) / max(c.reduce(0, +), 1e-9), hue.degrees, hue.chroma))
            }
        }
    }

    @Test func aGlowLightsTheFloorInItsColour() throws {
        let store = ImageStore()
        let renderer = DocumentRenderer(forStills: true)
        let lit = try #require(renderer.render(try Self.matteHall(store: store), store: store))
        let unlit = try #require(renderer.render(try Self.matteHall(store: store, glows: false), store: store))
        SolidPrimitiveRenderTests.write(lit, "glow-matte-floor")
        for (i, frame) in Self.frames.enumerated() {
            // Within half a pane's height in front of its foot.
            let patch = CGRect(x: frame.minX + 40, y: frame.maxY + 8, width: frame.width - 80, height: 40)
            let add = Self.added(lit, unlit, in: patch)
            print(String(format: "[glow] matte floor before pane %d: the glow added %.4f in hue %.0f", i + 1,
                         add.light, add.hue))
            #expect(add.light > 0.01, "the glow adds light to the floor before pane \(i + 1)")
            #expect(Self.apart(add.hue, Self.hueOf(Self.colours[i])) <= 30, "in pane \(i + 1)'s colour")
        }
    }

    /// The hall with each pane swung to face outward, so its face lights
    /// the air beside it.
    static func swungHall(store: ImageStore, glows: Bool, haze: Double) throws -> PhotonzDocument {
        var document = try matteHall(store: store, glows: glows, haze: haze)
        for (i, name) in ["Pane 1", "Pane 2"].enumerated() {
            guard let at = document.layers.firstIndex(where: { $0.name == name }) else { continue }
            document.layers[at].turn3D = LayerTurn3D(rotationY: i == 0 ? 50 : -50)
        }
        return document
    }

    @Test func theGlowLightsTheHazeInFrontOfIt() throws {
        let store = ImageStore()
        let renderer = DocumentRenderer(forStills: true)
        let lit = try #require(renderer.render(try Self.swungHall(store: store, glows: true, haze: 0.6), store: store))
        let dark = try #require(renderer.render(try Self.swungHall(store: store, glows: false, haze: 0.6), store: store))
        SolidPrimitiveRenderTests.write(lit, "glow-haze")
        SolidPrimitiveRenderTests.write(dark, "glow-haze-off")
        for (i, frame) in Self.frames.enumerated() {
            // The air beside the pane, on the side its face is turned to,
            // where nothing solid stands between the eye and the wall.
            let air = i == 0 ? CGRect(x: frame.minX - 110, y: frame.minY + 20, width: 80, height: 120)
                : CGRect(x: frame.maxX + 30, y: frame.minY + 20, width: 80, height: 120)
            let add = Self.added(lit, dark, in: air)
            print(String(format: "[glow] haze beside pane %d: the glow added %.4f in hue %.0f", i + 1, add.light, add.hue))
            #expect(add.light > 0.005, "the haze beside pane \(i + 1) lights up")
            #expect(Self.apart(add.hue, Self.hueOf(Self.colours[i])) <= 30, "in pane \(i + 1)'s colour")
        }
    }

    @Test func aGlowingPaneLightsItsNeighbourInItsColour() throws {
        let store = ImageStore()
        let renderer = DocumentRenderer(forStills: true)
        var document = try Self.matteHall(store: store)
        // Only the first pane glows; the second stands close beside it,
        // swung to face it.
        if let i = document.layers.firstIndex(where: { $0.name == "Pane 2" }) {
            document.layers[i].style.effects = []
            document.layers[i].frame.origin.x = Self.frames[0].maxX + 40
            document.layers[i].turn3D = LayerTurn3D(rotationY: -55)
        }
        let lit = try #require(renderer.render(document, store: store))
        if let i = document.layers.firstIndex(where: { $0.name == "Pane 1" }) { document.layers[i].style.effects = [] }
        SolidPrimitiveRenderTests.write(try #require(renderer.render(document, store: store)), "glow-neighbour-off")
        let dark = try #require(renderer.render(document, store: store))
        SolidPrimitiveRenderTests.write(lit, "glow-neighbour")
        // On the neighbour's face where the glow lands on it. Glossy frosted
        // glass (a smooth face, a blurred view through) takes the glow on its
        // face, not on the wall beside its edge, where a rough frosted face
        // used to scatter it (the user's glossy, blurred glass, 2026-12-12).
        let near = CGRect(x: Self.frames[0].maxX + 115, y: Self.frames[0].minY + 60, width: 50, height: 120)
        let add = Self.added(lit, dark, in: near)
        print(String(format: "[glow] neighbour pane: the glow added %.4f in hue %.0f", add.light, add.hue))
        #expect(add.light > 0.005, "the neighbour is lit by the glow")
        #expect(Self.apart(add.hue, Self.hueOf(Self.colours[0])) <= 30, "in the glow's colour")
    }

    @Test func aGlowingFrostedPaneReadsAsALitObjectAndColoursTheFloor() throws {
        let store = ImageStore()
        let renderer = DocumentRenderer(forStills: true)
        let dark = try #require(renderer.render(try Self.hall(glows: false, store: store), store: store))
        let lit = try #require(renderer.render(try Self.hall(glows: true, store: store), store: store))
        SolidPrimitiveRenderTests.write(dark, "glow-hall-off")
        SolidPrimitiveRenderTests.write(lit, "glow-hall-on")
        for (i, frame) in Self.frames.enumerated() {
            // The face, a little up from its middle (clear of the floor's
            // reflection), against the dark wall just above the pane.
            let face = CGPoint(x: frame.midX, y: frame.midY - frame.height * 0.15)
            let behind = CGPoint(x: frame.midX, y: frame.minY - 50)
            let faceLit = Self.luminance(lit, at: face), behindLit = Self.luminance(lit, at: behind)
            let faceDark = Self.luminance(dark, at: face), behindDark = Self.luminance(dark, at: behind)
            // The floor within half a pane's height in front of its foot.
            let floor = CGPoint(x: frame.midX, y: frame.maxY + frame.height * 0.25)
            let floorHue = Self.hue(lit, at: floor)
            let faceHue = Self.hue(lit, at: face)
            let want = Self.hueOf(Self.colours[i])
            print(String(format: "[glow] pane %d: face %.4f behind %.4f (x%.1f) | unlit face %.4f behind %.4f (x%.1f)"
                         + " | face hue %.0f, floor hue %.0f chroma %.3f, wanted %.0f | floor %.4f, unlit %.4f",
                         i + 1, faceLit, behindLit, faceLit / max(behindLit, 1e-6), faceDark, behindDark,
                         faceDark / max(behindDark, 1e-6), faceHue.degrees, floorHue.degrees, floorHue.chroma, want,
                         Self.luminance(lit, at: floor), Self.luminance(dark, at: floor)))
            #expect(faceLit >= 3 * behindLit, "pane \(i + 1)'s face reads at least 3 times the dark behind it")
            #expect(Self.apart(faceHue.degrees, want) <= 30, "pane \(i + 1)'s face is its glow's colour")
            #expect(floorHue.chroma > 0.02 && Self.apart(floorHue.degrees, want) <= 30,
                    "the floor in front of pane \(i + 1) takes its colour")
            // The glow adds light: the floor there is brighter than unlit.
            #expect(Self.luminance(lit, at: floor) > Self.luminance(dark, at: floor))
        }
    }
}

/// The glowing pane's light counted once, apart from the other glow tests:
/// it lets go of the real-light memo every render shares and traces the same
/// hall they do, so beside them under a full run its bounces-only picture
/// read 4x to 6x off while it passed alone (2026-12-12). A `.serialized`
/// suite runs in its own test process.
@Suite("A glowing pane's light is counted once", .serialized, .filmFrameLight)
struct SolidGlowCountedOnceTests {
    @Test func aPanesLightIsCountedOnceWhetherSampledOrMetByABounce() throws {
        let store = ImageStore()
        let renderer = DocumentRenderer(forStills: true)
        // Size 0: a panel exactly as bright as its face, so the light the
        // sampled panel throws and the light a bounce finds are one light.
        let document = try SolidGlowRenderTests.matteHall(store: store, size: 0)
        let watch = RealLightStageWatch()
        let sampled = try #require(DocumentRenderer.$watchesStage.withValue(watch) { renderer.render(document, store: store) })
        #expect(watch.last?.scene.glowLights.count == 2, "each glowing pane stands its light")
        // Nothing kept from the first: the same document traced again.
        RealLightMemo.shared.letGo()
        let bounced = try #require(LightTransport.$standsGlowLights.withValue(false) {
            DocumentRenderer(forStills: true).render(document, store: store)
        })
        let unlit = try #require(renderer.render(try SolidGlowRenderTests.matteHall(store: store, glows: false), store: store))
        SolidPrimitiveRenderTests.write(sampled, "glow-matte-sampled")
        SolidPrimitiveRenderTests.write(bounced, "glow-matte-bounced")
        for (i, frame) in SolidGlowRenderTests.frames.enumerated() {
            // The floor in front of the pane: a broad patch, so the bounce-
            // only picture's grain averages out.
            let patch = CGRect(x: frame.minX + 40, y: frame.maxY + 8, width: frame.width - 80, height: 40)
            let a = SolidGlowRenderTests.added(sampled, unlit, in: patch), b = SolidGlowRenderTests.added(bounced, unlit, in: patch)
            print(String(format: "[glow] matte floor before pane %d: added %.4f sampled, %.4f by bounces alone (%.2fx)",
                         i + 1, a.light, b.light, a.light / max(b.light, 1e-6)))
            #expect(b.light > 0.002, "bounces alone find the glow")
            #expect(abs(a.light / max(b.light, 1e-6) - 1) <= 0.25, "the floor before pane \(i + 1) is lit once, not twice")
        }
    }
}
