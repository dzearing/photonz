import CoreGraphics
import Foundation
import ImageIO
import Testing
import PhotonzCore
@testable import PhotonzRender

/// Trails and bursts in a lit room, as the renderer draws them
/// (`sparks-bursts-and-glowing-trails-belong-to-a-pie`).
@Suite("Sparks in the lit room", .serialized)
struct SparksRenderTests {
    static let canvas = CGSize(width: 1280, height: 720)

    /// A dark set with a glossy floor, and a small glowing bead that flies
    /// across it in half a second, in an arc, and lands at 1.5 s.
    static func document(_ effects: [SparksEffect], floor: Bool = true, extra: [Layer] = [],
                         depth: Double = 120) throws -> PhotonzDocument {
        var bead = RealLightDocumentTests.rect(CGRect(x: 160, y: 420, width: 26, height: 26), fill: "#FFD9A0", name: "Bead")
        bead.extrusion = Extrusion(depth: 26, bevel: 12, finish: .satin, edge: .round)
        bead.turn3D = LayerTurn3D(depth: depth)
        bead.style.effects = [.glow(GlowEffect(colorHex: "#FFB648", opacity: 1, brightness: 24))] + effects.map(LayerEffect.sparks)
        bead.time = LayerTime(inMS: 0, outMS: 6000)
        var d = PhotonzDocument(canvasSize: canvas)
        d.layers = [RealLightDocumentTests.rect(CGRect(origin: .zero, size: canvas), fill: "#2E2B28", name: "Set"), bead] + extra
        d.durationMS = 6000
        d.turnLight(on: true)
        d.light?.angle = 140
        d.light?.altitude = 40
        d.light?.dust = 0
        d.light?.haze = 0
        d.setLightKind(.spot)
        if floor { d.light?.floor = SceneFloor() }
        _ = try d.agentSetKeys(AgentSetKeys(layer: bead.id.uuidString, property: .position, keys: [
            AgentKey(atMS: 1000, value: .point(CGPoint(x: 160, y: 420)), curve: .linear),
            AgentKey(atMS: 1250, value: .point(CGPoint(x: 520, y: 250)), curve: .linear),
            AgentKey(atMS: 1500, value: .point(CGPoint(x: 900, y: 420)))])).get()
        return d
    }

    static func frame(_ document: PhotonzDocument, _ ms: Int) throws -> CGImage {
        let renderer = DocumentRenderer()
        renderer.finishesRealLight = true
        return try #require(renderer.render(document.drawn(atTimeMS: ms), store: ImageStore()))
    }

    static func save(_ image: CGImage, _ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["PHOTONZ_SPARKS_OUT"],
              let to = CGImageDestinationCreateWithURL(URL(fileURLWithPath: folder + "/" + name) as CFURL, "public.png" as CFString, 1, nil)
        else { return }
        CGImageDestinationAddImage(to, image, nil)
        CGImageDestinationFinalize(to)
    }

    /// A frame's light, undone from the screen's curve, 0 to 1.
    struct Light {
        let w: Int, h: Int, bytes: [UInt8]
        init(_ image: CGImage) {
            w = image.width; h = image.height
            var made = [UInt8](repeating: 0, count: w * h * 4)
            let context = CGContext(data: &made, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            bytes = made
        }
        func at(_ x: Int, _ y: Int) -> Double {
            guard x >= 0, y >= 0, x < w, y < h else { return 0 }
            let i = (y * w + x) * 4
            func f(_ b: UInt8) -> Double { pow(Double(b) / 255, 2.2) }
            return 0.2126 * f(bytes[i]) + 0.7152 * f(bytes[i + 1]) + 0.0722 * f(bytes[i + 2])
        }
        func mean(_ r: CGRect) -> Double {
            var sum = 0.0, n = 0.0
            for y in Int(r.minY)..<Int(r.maxY) { for x in Int(r.minX)..<Int(r.maxX) { sum += at(x, y); n += 1 } }
            return sum / max(n, 1)
        }
    }

    /// A card standing 300 to 420 across and 200 to 440 down, over the
    /// trail's way up, `depth` points out from the wall.
    static func card(depth: Double, fill: String = "#404448") -> Layer {
        var card = RealLightDocumentTests.rect(CGRect(x: 300, y: 200, width: 120, height: 240), fill: fill, name: "Card")
        card.turn3D = LayerTurn3D(depth: depth)
        return card
    }

    @Test func aTrailPassesBehindWhatIsNearerAndInFrontOfWhatIsNot() throws {
        // Where the trail crosses the card, part way up its first leg.
        let cross = CGRect(x: 356, y: 330, width: 8, height: 12)
        func gain(cardAt depth: Double) throws -> Double {
            let with = try Self.document([SparksEffect(kind: .trail)], floor: false, extra: [Self.card(depth: depth)], depth: 160)
            let without = try Self.document([], floor: false, extra: [Self.card(depth: depth)], depth: 160)
            let a = try Self.frame(with, 1240)
            Self.save(a, "card-\(Int(depth)).png")
            return Light(a).mean(cross) - Light(try Self.frame(without, 1240)).mean(cross)
        }
        let behindIt = try gain(cardAt: 20), inFrontOfIt = try gain(cardAt: 320)
        #expect(behindIt > 0.2, "in front of the card it adds \(behindIt)")
        #expect(inFrontOfIt < 0.05, "behind the card it adds \(inFrontOfIt)")
    }

    @Test func aTrailShowsThroughClearGlass() throws {
        var pane = Self.card(depth: 320, fill: "#F4F8FA")
        pane.extrusion = Extrusion(depth: 10, bevel: 2, finish: .glass, edge: .round)
        let with = try Self.document([SparksEffect(kind: .trail)], floor: false, extra: [pane], depth: 100)
        let image = try Self.frame(with, 1240)
        Self.save(image, "glass.png")
        let without = try Self.document([], floor: false, extra: [pane], depth: 100)
        let cross = CGRect(x: 330, y: 300, width: 60, height: 60)
        #expect(Light(image).mean(cross) > Light(try Self.frame(without, 1240)).mean(cross) + 0.02)
    }

    @Test func aBurstLightsWhatIsNearIt() throws {
        // A pale card just behind where it lands, off to one side.
        var wall = RealLightDocumentTests.rect(CGRect(x: 960, y: 300, width: 160, height: 120), fill: "#D8D4CC", name: "Pale")
        wall.turn3D = LayerTurn3D(depth: 60)
        let spot = CGRect(x: 1080, y: 320, width: 36, height: 40)
        let with = try Self.document([SparksEffect(kind: .burst, spread: 10)], extra: [wall])
        let without = try Self.document([], extra: [wall])
        let lit = try Self.frame(with, 1560)
        Self.save(lit, "near.png")
        let before = Light(try Self.frame(without, 1560)).mean(spot), after = Light(lit).mean(spot)
        #expect(after > before * 1.15, "\(before) to \(after)")
    }

    /// A flat card's burst comes off the card, alone or as one of two in a
    /// group that lies flat, and the group looks as it did without it.
    @Test func aFlatCardsBurstComesOffTheCardInAGroupOrNot() throws {
        let burst = LayerEffect.sparks(SparksEffect(kind: .burst, spread: 12, fires: .times, timesMS: [1000]))
        func document(grouped: Bool, _ effects: [LayerEffect]) throws -> PhotonzDocument {
            var d = try Self.document([], floor: false)
            var card = RealLightDocumentTests.rect(CGRect(x: 900, y: 200, width: 100, height: 100), fill: "#40506A", name: "Card")
            card.style.effects = effects
            if grouped {
                card.frame = CGRect(x: 60, y: 40, width: 100, height: 100)
                let under = RealLightDocumentTests.rect(CGRect(x: 0, y: 0, width: 100, height: 100), fill: "#7A5040", name: "Under")
                var pair = Layer(name: "Pair", content: .group(GroupContent(children: [under, card])),
                                 frame: CGRect(x: 840, y: 160, width: 0, height: 0))
                pair.time = LayerTime(inMS: 0, outMS: 6000)
                d.layers.append(pair)
            } else {
                card.time = LayerTime(inMS: 0, outMS: 6000)
                d.layers.append(card)
            }
            return d
        }
        for grouped in [false, true] {
            let bare = Light(try Self.frame(try document(grouped: grouped, []), 1100))
            let image = try Self.frame(try document(grouped: grouped, [burst]), 1100)
            Self.save(image, "flat-\(grouped).png")
            let lit = Light(image)
            let round = CGRect(x: 850, y: 150, width: 200, height: 200), off = CGRect(x: 540, y: 260, width: 200, height: 200)
            #expect(lit.mean(round) > bare.mean(round) + 0.004, "grouped \(grouped): \(bare.mean(round)) to \(lit.mean(round))")
            // Every new card throws its own sparks. Over 120 of them their light
            // on the middle came to 0.0006 to 0.0031, and a burst where it
            // stands to 0.057 or more (2026-12-25).
            #expect(abs(lit.mean(off) - bare.mean(off)) < 0.01, "grouped \(grouped): nothing in the middle of the canvas")
        }
        // Long after, the group is the picture it was: the card still over the
        // one under it.
        let was = Light(try Self.frame(try document(grouped: true, []), 4000)), now = Light(try Self.frame(try document(grouped: true, [burst]), 4000))
        for spot in [CGRect(x: 860, y: 180, width: 20, height: 10), CGRect(x: 910, y: 210, width: 20, height: 40), CGRect(x: 970, y: 270, width: 20, height: 20)] {
            #expect(abs(was.mean(spot) - now.mean(spot)) < 0.01, "\(spot): \(was.mean(spot)) to \(now.mean(spot))")
        }
    }

    @Test func theSameMomentIsTheSameFrameHoweverItIsReached() throws {
        let document = try Self.document([SparksEffect(kind: .trail), SparksEffect(kind: .burst)])
        let first = Light(try Self.frame(document, 1600)).bytes
        _ = try Self.frame(document, 1900)
        _ = try Self.frame(document, 1300)
        #expect(Light(try Self.frame(document, 1600)).bytes == first)
        let opened = try JSONDecoder().decode(PhotonzDocument.self, from: JSONEncoder().encode(document))
        #expect(Light(try Self.frame(opened, 1600)).bytes == first)
    }

    /// The way the ad's trails were made: ten balls, each on the same keys
    /// 30 ms after the one before, tapering.
    static func keyedBalls() throws -> PhotonzDocument {
        var document = try document([])
        for k in 1...10 {
            let side = 16.0 * (1 - Double(k) * 0.07)
            var ball = RealLightDocumentTests.rect(CGRect(x: 160, y: 420, width: side, height: side), fill: "#FFD9A0", name: "Ball \(k)")
            ball.extrusion = Extrusion(depth: side, bevel: side / 2 - 0.5, finish: .satin, edge: .round)
            ball.turn3D = LayerTurn3D(depth: 120)
            ball.style.effects = [.glow(GlowEffect(colorHex: "#FFB648", opacity: 1, brightness: 6))]
            ball.time = LayerTime(inMS: 0, outMS: 6000)
            document.layers.append(ball)
            let late = k * 30, off = (26 - side) / 2
            _ = try document.agentSetKeys(AgentSetKeys(layer: ball.id.uuidString, property: .position, keys: [
                AgentKey(atMS: 1000 + late, value: .point(CGPoint(x: 160 + off, y: 420 + off)), curve: .linear),
                AgentKey(atMS: 1250 + late, value: .point(CGPoint(x: 520 + off, y: 250 + off)), curve: .linear),
                AgentKey(atMS: 1500 + late, value: .point(CGPoint(x: 900 + off, y: 420 + off)))])).get()
        }
        return document
    }

    /// How far the light along the way the bead came dips between one bright
    /// place and the next: each place's light over the lower of the brightest
    /// before it and after it. One is never a dip.
    static func worstDip(_ document: PhotonzDocument, _ ms: Int, name: String) throws -> Double {
        let image = try frame(document, ms), bare = try frame(Self.document([]), ms)
        save(image, name)
        let light = Light(image), dark = Light(bare)
        // Back along its keys, from clear of the bead to where the balls end.
        let along = stride(from: 35, through: 225, by: 2).map { back -> Double in
            let box = document.drawn(atTimeMS: ms - back).layers[1].frame
            var best = 0.0
            for y in -3...3 { for x in -3...3 {
                let px = Int(box.midX) + x, py = Int(box.midY) + y
                best = max(best, light.at(px, py) - dark.at(px, py))
            } }
            return best
        }
        var worst = 1.0
        for i in along.indices.dropFirst().dropLast() {
            let before = along[..<i].max() ?? 0, after = along[(i + 1)...].max() ?? 0
            let beside = min(before, after)
            if beside > 0.02 { worst = min(worst, along[i] / beside) }
        }
        return worst
    }

    @Test func aTrailIsNotAStringOfBeads() throws {
        let trail = try Self.worstDip(Self.document([SparksEffect(kind: .trail, amount: 10)]), 1240, name: "trail.png")
        let balls = try Self.worstDip(Self.keyedBalls(), 1240, name: "balls.png")
        print("[sparks] the worst dip along the trail \(trail), along ten keyed balls \(balls)")
        #expect(trail >= 0.5)
        #expect(balls < 0.5, "the measure passes the keyed balls too")
    }

    @Test func sparksOffOnePartFollowThatPart() throws {
        let (assembly, lid) = try ModelPartNodesTests.assembly()
        let made = try #require(PrimitiveModel.make(assembly, colorHex: "#D9D6D0"))
        let store = ImageStore()
        let ref = ModelRef(fileExtension: made.fileExtension)
        store.register(model: made.data, as: ref)
        var modeled = ModeledSolid(body: ModelRef(fileExtension: ModeledSolid.fileExtension))
        modeled.parts = assembly.parts
        modeled.partNodes = true
        modeled.settingPartKeys(lid.id, .moveY, [(1000, 0, .linear), (1500, 3, nil)])
        var content = ModelContent(asset: ref, materials: made.materials)
        content.modeled = modeled
        var layer = Layer.model(content, poster: ImageRef(pixelSize: CGSize(width: 1, height: 1)), name: "House",
                                frame: CGRect(x: 500, y: 400, width: 120, height: 240))
        layer.time = LayerTime(inMS: 0, outMS: 6000)
        layer.style.effects = [.sparks(SparksEffect(kind: .trail, part: lid.id)), .sparks(SparksEffect(kind: .burst, part: lid.id))]
        #expect(layer.landingsMS(part: lid.id) == [1500])
        #expect(layer.landingsMS() == [1500])
        #expect(layer.landingsMS(part: assembly.parts[0].id) == [])
        var document = try Self.document([])
        document.layers.append(layer)
        let watch = RealLightStageWatch()
        let renderer = DocumentRenderer()
        let image = DocumentRenderer.$watchesStage.withValue(watch) { renderer.render(document.drawn(atTimeMS: 1400), store: store) }
        if let image { Self.save(image, "part.png") }
        let scene = try #require(watch.last?.scene)
        let trail = try #require(scene.sparks).streaks.filter(\.isTrail)
        let solid = try #require(scene.solids.first { if case let .mesh(_, size) = $0.shape { return size.y > 0.2 && $0.name != LitStage.floorName }; return false })
        guard case let .mesh(_, size) = solid.shape else { return }
        // Four model units tall: the lid's middle starts a quarter of the
        // model's height above its middle and has risen 2.4 units since.
        let rise = try #require(trail.first).from.y - solid.position.y
        #expect(abs(rise - size.y / 4 * (1 + 2.4)) < 0.01, "\(rise) of \(size.y)")
        #expect(abs(try #require(trail.last).to.y - solid.position.y - size.y / 4) < 0.01)
    }

    @Test func look() throws {
        guard ProcessInfo.processInfo.environment["PHOTONZ_SPARKS_OUT"] != nil else { return }
        let document = try Self.document([SparksEffect(kind: .trail), SparksEffect(kind: .burst)])
        for ms in [1200, 1400, 1520, 1600, 1800, 2100] { Self.save(try Self.frame(document, ms), "\(ms).png") }
    }
}
