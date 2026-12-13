import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// The craft floors of `queue/reel-lessons.md` that only the document can
/// show, because only it knows where each face, floor and pane is
/// (`the-reel-lessons-the-user-taught-on-2026-12-12-a`): words laid over a
/// pane instead of on its face (floor 1), a piece standing below the floor
/// line (floor 2) and a glass pane that looks no different from what is
/// behind it (floor 5). watch_video reports them.
@Suite("Stage floors read off the document")
struct StageFloorsTests {

    static let canvas = CGSize(width: 1920, height: 1080)
    static let paneShape = SolidPrimitive(kind: .box, colorHex: "#D6E6EE", depth: 0.05, roundness: 0.3,
                                          height: 250.0 / 300)

    static func pane(_ name: String = "Pane", frame: CGRect = CGRect(x: 810, y: 630, width: 300, height: 250),
                     depth: Double = 60) -> Layer {
        var pane = Layer.model(ModelContent(asset: ModelRef(fileExtension: "usdz"), materials: paneShape.surfaceNames,
                                            primitive: paneShape),
                               poster: ImageRef(pixelSize: CGSize(width: 10, height: 10)), name: name, frame: frame)
        pane.turn3D = LayerTurn3D(rotationX: 0, rotationY: 0, depth: depth)
        pane.time = LayerTime(inMS: 0, outMS: 5000)
        return pane
    }

    static func words(over pane: Layer) -> Layer {
        var words = Layer(name: "Terminal", content: .text(TextContent(string: "$ npm run dev")),
                          frame: pane.frame.insetBy(dx: 40, dy: 60))
        words.time = LayerTime(inMS: 0, outMS: 5000)
        return words
    }

    static func lit(_ layers: [Layer], floor: Bool = true) -> PhotonzDocument {
        var document = PhotonzDocument(canvasSize: canvas, layers: layers)
        document.durationMS = 5000
        var light = SceneLight(haze: 0)
        light.real = .area
        if floor { light.floor = SceneFloor() }
        document.light = light
        return document
    }

    // MARK: Floor 1, words on an object stay on it

    @Test("Words laid over a pane under a real light are named, with the pane and how to put them on it")
    func wordsLaidOverAPaneAreNamed() throws {
        let pane = Self.pane()
        let words = Self.words(over: pane)
        let found = StageFloors.wordsOffTheirFace(in: Self.lit([pane, words]))
        #expect(found.count == 1)
        let one = try #require(found.first)
        #expect(one.words == words.id && one.solid == pane.id)
        #expect(one.wordsName == "Terminal" && one.solidName == "Pane")
        #expect(one.atMS == 0)
    }

    @Test("Words put on the pane's face, beside it, under it, or never on screen with it are not named")
    func wordsThatAreFineAreNotNamed() throws {
        let pane = Self.pane()
        let words = Self.words(over: pane)
        // On its face.
        var onFace = Self.lit([pane, words])
        _ = try onFace.agentSetModel(AgentModelScreenCall(layer: pane.id.uuidString, surface: "Front",
                                                          show: words.id.uuidString)).get()
        #expect(StageFloors.wordsOffTheirFace(in: onFace).isEmpty)
        // Beside it.
        var beside = words
        beside.frame.origin.x = 200
        #expect(StageFloors.wordsOffTheirFace(in: Self.lit([pane, beside])).isEmpty)
        // Under it in the stack (behind the pane, not on it).
        #expect(StageFloors.wordsOffTheirFace(in: Self.lit([words, pane])).isEmpty)
        // On screen at another time.
        var later = words
        later.time = LayerTime(inMS: 5000, outMS: 8000)
        var shortPane = pane
        shortPane.time = LayerTime(inMS: 0, outMS: 4000)
        #expect(StageFloors.wordsOffTheirFace(in: Self.lit([shortPane, later])).isEmpty)
    }

    @Test("Without a real light, words over a pane at the same depth and turn stay with it; a different depth slides")
    func unlitWordsSlideOnlyAtAnotherDepth() {
        let pane = Self.pane()
        var words = Self.words(over: pane)
        var flat = PhotonzDocument(canvasSize: Self.canvas, layers: [pane, words])
        flat.durationMS = 5000
        words.turn3D = pane.turn3D
        flat.layers[1] = words
        #expect(StageFloors.wordsOffTheirFace(in: flat).isEmpty)
        words.turn3D = LayerTurn3D(rotationX: 0, rotationY: 0, depth: 0)
        flat.layers[1] = words
        #expect(StageFloors.wordsOffTheirFace(in: flat).count == 1)
    }

    // MARK: Floor 2, things on a floor stand on it

    @Test("A pane standing still with its foot sunk under the floor line is named with when and how deep")
    func aPaneSunkInTheFloorIsNamed() throws {
        // Two panes: the left one, stood lower, sets where the floor goes;
        // the right one stands on it. Then the right one's keys take it a
        // third of its height lower at 3.5 s and hold it there to the end
        // (shorter than it stood up, so the floor stays where it stood).
        let left = Self.pane("Left", frame: CGRect(x: 300, y: 630, width: 300, height: 250))
        var right = Self.pane("Right", frame: CGRect(x: 1200, y: 630, width: 300, height: 250))
        right.time = LayerTime(inMS: 0, outMS: 5000)
        var document = Self.lit([left, right])
        _ = try document.agentSetKeys(AgentSetKeys(layer: right.id.uuidString, property: .position, keys: [
            AgentKey(atMS: 0, value: .point(CGPoint(x: 1200, y: 630))),
            AgentKey(atMS: 3000, value: .point(CGPoint(x: 1200, y: 630))),
            AgentKey(atMS: 3500, value: .point(CGPoint(x: 1200, y: 713))),
            AgentKey(atMS: 4500, value: .point(CGPoint(x: 1200, y: 713)))])).get()
        let found = StageFloors.belowTheFloor(in: document, timesMS: Array(stride(from: 0, to: 5000, by: 100)))
        #expect(found.count == 1)
        let sunk = try #require(found.first)
        #expect(sunk.layer == document.layers[1].id && sunk.name == "Right")
        // Sunk and still from where its keys stop (3.5 s), not while it moves down.
        #expect(sunk.fromMS >= 3500 && sunk.fromMS <= 3600, "from \(sunk.fromMS)")
        #expect(sunk.toMS >= 4900)
        // About a third of its height under the floor.
        #expect(sunk.shareBelow > 0.2 && sunk.shareBelow < 0.45, "share \(sunk.shareBelow)")
    }

    @Test("A pane rising out of the floor, waiting under it, or standing on it is not named; nor is anything without a floor")
    func panesOnOrRisingThroughTheFloorAreNotNamed() throws {
        let still = Self.pane("Still", frame: CGRect(x: 300, y: 630, width: 300, height: 250))
        var rising = Self.pane("Rising")
        var document = Self.lit([still, rising])
        _ = try document.agentSetKeys(AgentSetKeys(layer: rising.id.uuidString, property: .position, keys: [
            AgentKey(atMS: 0, value: .point(CGPoint(x: 810, y: 884))),
            AgentKey(atMS: 1800, value: .point(CGPoint(x: 810, y: 630)))])).get()
        let times = Array(stride(from: 0, to: 5000, by: 100))
        #expect(StageFloors.belowTheFloor(in: document, timesMS: times).isEmpty)
        // Waiting wholly under the floor before it rises is hidden, not cut off.
        rising = document.layers[1]
        _ = try document.agentSetKeys(AgentSetKeys(layer: rising.id.uuidString, property: .position, keys: [
            AgentKey(atMS: 0, value: .point(CGPoint(x: 810, y: 884))),
            AgentKey(atMS: 1000, value: .point(CGPoint(x: 810, y: 884))),
            AgentKey(atMS: 2800, value: .point(CGPoint(x: 810, y: 630)))])).get()
        #expect(StageFloors.belowTheFloor(in: document, timesMS: times).isEmpty)
        // Held half in the floor from 0 to 1 s, it is named.
        _ = try document.agentSetKeys(AgentSetKeys(layer: rising.id.uuidString, property: .position, keys: [
            AgentKey(atMS: 0, value: .point(CGPoint(x: 810, y: 760))),
            AgentKey(atMS: 1000, value: .point(CGPoint(x: 810, y: 760))),
            AgentKey(atMS: 2800, value: .point(CGPoint(x: 810, y: 630)))])).get()
        let held = StageFloors.belowTheFloor(in: document, timesMS: times)
        #expect(held.count == 1 && held.first?.name == "Rising")
        #expect((held.first?.toMS ?? 0) <= 1100)
        // No floor, nothing to sink into.
        var bare = document
        bare.light?.floor = nil
        #expect(StageFloors.belowTheFloor(in: bare, timesMS: times).isEmpty)
    }

    // MARK: Floor 5, glass reads as an object

    /// A frame of `w` by `h` grey levels: a soft vertical ramp, with a sharp
    /// bright bar down the middle, as a room behind glass might be.
    static func room(_ w: Int, _ h: Int) -> [UInt8] {
        var v = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h { for x in 0..<w { v[y * w + x] = UInt8(40 + (x * 60) / w + ((x / 6) % 2 == 0 ? 30 : 0)) } }
        return v
    }

    @Test("A pane that changes nothing behind it does not read; one brighter, darker or blurring it does")
    func glassReadsWhenItChangesWhatIsBehindIt() throws {
        let w = 120, h = 80
        let behind = Self.room(w, h)
        let box = CGRect(x: 30, y: 20, width: 60, height: 40)
        func inside(_ change: (Int, Int, UInt8) -> UInt8) -> [UInt8] {
            var v = behind
            for y in 20..<60 { for x in 30..<90 { v[y * w + x] = change(x, y, behind[y * w + x]) } }
            return v
        }
        // Clear: the same room, a level or two off.
        let clear = try #require(StageFloors.glassRead(with: inside { _, _, v in v &+ 1 }, without: behind,
                                                       width: w, height: h, box: box))
        #expect(clear.readsAsNothing, "\(clear)")
        // Lit from within: twice as bright.
        let glowing = try #require(StageFloors.glassRead(with: inside { _, _, v in UInt8(min(255, Int(v) * 2)) },
                                                         without: behind, width: w, height: h, box: box))
        #expect(glowing.reads && glowing.brightness > 1.5, "\(glowing)")
        // Frosted: the stripes behind smoothed to their mean.
        let frosted = try #require(StageFloors.glassRead(with: inside { x, _, _ in UInt8(55 + (x * 60) / w) },
                                                         without: behind, width: w, height: h, box: box))
        #expect(frosted.reads && frosted.through < 0.5, "\(frosted)")
        // With nothing behind to see through, a pane neither brighter nor
        // darker is not judged.
        let flat = [UInt8](repeating: 90, count: w * h)
        let smooth = try #require(StageFloors.glassRead(with: flat.map { $0 &- 4 }, without: flat, width: w, height: h,
                                                        box: box))
        #expect(!smooth.judged && !smooth.readsAsNothing, "\(smooth)")
    }

    @Test("A pane waiting behind another in the same place stands with it; one beside it does not")
    func panesInOnePlace() {
        let a = CGRect(x: 100, y: 40, width: 150, height: 130)
        #expect(StageFloors.sameStand(a, a.offsetBy(dx: 4, dy: 0)))
        #expect(!StageFloors.sameStand(a, a.offsetBy(dx: 160, dy: 0)))
        #expect(!StageFloors.sameStand(a, a.offsetBy(dx: 100, dy: 0)))
    }

    @Test("A pane mostly out of the frame, too small to see, or in the dark is not read at all")
    func glassThatCannotBeSeenIsNotRead() {
        let w = 120, h = 80
        let behind = Self.room(w, h)
        // Mostly off the right edge.
        #expect(StageFloors.glassRead(with: behind, without: behind, width: w, height: h,
                                      box: CGRect(x: 100, y: 20, width: 60, height: 40)) == nil)
        // Entirely off.
        #expect(StageFloors.glassRead(with: behind, without: behind, width: w, height: h,
                                      box: CGRect(x: 200, y: 20, width: 60, height: 40)) == nil)
        // A speck.
        #expect(StageFloors.glassRead(with: behind, without: behind, width: w, height: h,
                                      box: CGRect(x: 10, y: 10, width: 3, height: 3)) == nil)
        // In the dark.
        let dark = [UInt8](repeating: 2, count: w * h)
        #expect(StageFloors.glassRead(with: dark, without: dark, width: w, height: h,
                                      box: CGRect(x: 30, y: 20, width: 60, height: 40)) == nil)
    }
}

extension StageFloorsTests {
    @Test("watch_video names each broken floor, where, by how much, and the one call that fixes it")
    func watchSaysTheFloors() throws {
        var m = AgentWatchTests.measured(faults: false)
        let pane = UUID(), words = UUID(), glass = UUID()
        m.wordsOffFaces = [StageFloors.WordsOffAFace(words: words, wordsName: "Terminal", solid: pane,
                                                     solidName: "Pane 1", atMS: 500)]
        m.belowTheFloor = [StageFloors.BelowTheFloor(layer: pane, name: "Pane 1", fromMS: 1200, toMS: 2400,
                                                     shareBelow: 0.33)]
        m.glass = [(glass, "Pane 2", 1500, StageFloors.GlassRead(brightness: 0.81, detail: 1.21, change: 22, through: 0.93,
                                                                 behind: 12)),
                   (pane, "Pane 3", 1500, StageFloors.GlassRead(brightness: 0.54, detail: 0.8, change: 48, through: 0.24,
                                                                behind: 12))]
        let report = VideoWatchReport.make(m).report
        let floors = try #require(report.stageFloors)
        #expect(floors.map(\.floor) == [1, 2, 5], "only the glass that reads as nothing: \(floors)")
        let said = report.problems.joined(separator: "\n")
        #expect(said.contains("\"Terminal\" lies over Pane 1 but is not on its face"), "\(said)")
        #expect(said.contains("surface Front show \(words.uuidString)"))
        #expect(said.contains("33% of its height under the floor line from 1.20 s to 2.40 s"))
        #expect(said.contains("floor true"))
        #expect(said.contains("Pane 2 is glass that reads as nothing") && said.contains("93% of what is behind it shows through"))
        #expect(!said.contains("Pane 3"))
        #expect(VideoWatchReport.make(AgentWatchTests.measured(faults: false)).report.stageFloors == nil)
    }
}
