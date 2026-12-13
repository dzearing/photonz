import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// Panes keyed to glide together in a lit room move smoothly
/// (`panes-rising-in-a-3d-scene-move-smoothly-none-ju`). On the Lamplighter
/// reel's gather (2026-12-10) a pane rising past another at the same depth
/// was pushed up onto its top or let down onto it, and a pane standing still
/// was pushed up onto the UNDERSIDE of one rising over it, each switching on
/// and off as they crossed: the panes jumped back and lifted again from one
/// frame to the next. Resting (`LitRest`) is for a set as it is laid out; a
/// piece its keys move stands where they put it, and only a top holds.
@Suite("Lit stage: pieces keyed to move go where their keys put them")
struct LitStageMovingPiecesTests {
    static let canvas = CGSize(width: 1920, height: 1080)
    static let pane = SolidPrimitive(kind: .box, depth: 0.05, height: 250.0 / 300.0)

    static func stagePiece(_ layer: Layer, lift: Double = 60) -> LitStagePiece {
        let e = pane.mesh(detail: .coarse).extent
        return LitStagePiece(name: layer.name, frame: layer.frame, lift: lift,
                             solid: LitStageSolid(mesh: layer.name, extent: Vec3(Double(e.x), Double(e.y), Double(e.z)),
                                                  primitive: pane),
                             moves: layer.keysCarryItAbout)
    }

    static func scene(_ pieces: [LitStagePiece]) -> LitScene {
        var light = SceneLight(haze: 0)
        light.real = .area
        light.floor = SceneFloor()
        return LitStage.scene(canvas: canvas, light: light, setPicture: "set", pieces: pieces, seconds: 0)
    }

    static func box(_ name: String, _ frame: CGRect) -> Layer {
        var layer = Layer(name: name, content: .annotation(AnnotationContent(shape: .rectangle, colorHex: "#FFFFFF")),
                          frame: frame)
        layer.time = LayerTime(inMS: 0, outMS: 30_000)
        return layer
    }

    /// The lowest point of a stood pane's coarse mesh, in the room.
    static func foot(_ solid: LitSolid) -> Double {
        let mesh = pane.mesh(detail: .coarse)
        guard case let .mesh(_, size) = solid.shape else { return 0 }
        let k = size.x / Double(mesh.extent.x)
        return mesh.positions.map { solid.toWorld(Vec3(Double($0.x), Double($0.y), Double($0.z)) * k).y }.min() ?? 0
    }

    @Test func aPaneIsNeverStoodOnTheUndersideOfOneOverIt() throws {
        // A pane on the floor, and another at the same depth over it whose
        // bottom is only a third of a pane above the first one's foot.
        let low = Self.box("low", CGRect(x: 500, y: 630, width: 300, height: 250))
        let high = Self.box("high", CGRect(x: 640, y: 555, width: 300, height: 250))
        let alone = try #require(Self.scene([Self.stagePiece(low)]).solids.first { $0.name == "low" })
        let both = try #require(Self.scene([Self.stagePiece(low), Self.stagePiece(high)]).solids.first { $0.name == "low" })
        // It stands where it stood alone, on the floor, not lifted to the
        // other's underside.
        #expect(abs(Self.foot(both) - Self.foot(alone)) < 0.002, "lifted by \(Self.foot(both) - Self.foot(alone)) m")
    }

    @Test func aLayerKnowsWhenItsKeysCarryItAbout() throws {
        var document = PhotonzDocument(canvasSize: Self.canvas, layers: [
            Self.box("moves", CGRect(x: 0, y: 630, width: 300, height: 250)),
            Self.box("fades", CGRect(x: 400, y: 630, width: 300, height: 250)),
            Self.box("held", CGRect(x: 800, y: 630, width: 300, height: 250)),
            Self.box("still", CGRect(x: 1200, y: 630, width: 300, height: 250)),
        ])
        document.durationMS = 30_000
        let ids = document.layers.map(\.id)
        _ = try document.agentSetKeys(AgentSetKeys(layer: ids[0].uuidString, property: .position, keys: [
            AgentKey(atMS: 0, value: .point(CGPoint(x: 0, y: 630))), AgentKey(atMS: 2000, value: .point(CGPoint(x: 0, y: 380)))])).get()
        _ = try document.agentSetKeys(AgentSetKeys(layer: ids[1].uuidString, property: .opacity, keys: [
            AgentKey(atMS: 0, value: .number(0)), AgentKey(atMS: 2000, value: .number(100))])).get()
        _ = try document.agentSetKeys(AgentSetKeys(layer: ids[2].uuidString, property: .position, keys: [
            AgentKey(atMS: 0, value: .point(CGPoint(x: 800, y: 630))), AgentKey(atMS: 2000, value: .point(CGPoint(x: 800, y: 630)))])).get()
        // As the renderer sees them: the moment drawn, keys and all.
        for ms in [0, 1000, 5000] {
            let shown = document.drawn(atTimeMS: ms)
            #expect(shown.layers.map(\.keysCarryItAbout) == [true, false, false, false], "at \(ms) ms")
        }
    }

    /// The Lamplighter gather, three panes of it: each keyed from its place
    /// in the row to its place in the window, starting 0.25 s apart, eased,
    /// the middle one rising past both others at the same depth.
    @Test func threePanesStartingAQuarterSecondApartEachMoveOneWay() throws {
        let starts = CGPoint(x: 22, y: 630)
        let from = [starts, CGPoint(x: 340, y: 630), CGPoint(x: 658, y: 630)]
        let to = [CGPoint(x: 502, y: 630), CGPoint(x: 502, y: 380), CGPoint(x: 810, y: 630)]
        var document = PhotonzDocument(canvasSize: Self.canvas, layers: (0..<3).map {
            Self.box("Pane \($0 + 1)", CGRect(origin: from[$0], size: CGSize(width: 300, height: 250)))
        })
        document.durationMS = 30_000
        let ids = document.layers.map(\.id)
        for i in 0..<3 {
            let start = 16_350 + i * 250
            _ = try document.agentSetKeys(AgentSetKeys(layer: ids[i].uuidString, property: .position, keys: [
                AgentKey(atMS: 0, value: .point(from[i])), AgentKey(atMS: start, value: .point(from[i])),
                AgentKey(atMS: 19_850, value: .point(to[i]), curve: AgentKeyCurve.curve(named: "Ease in out sine"))])).get()
        }
        var last: [Vec3?] = [nil, nil, nil]
        // Which way each goes, in the room: right, right and up, right.
        let way: [(x: Double, y: Double)] = [(1, 0), (1, 1), (1, 0)]
        for frame in Int(16.0 * 30)...Int(20.2 * 30) {
            let ms = Int((Double(frame) / 30 * 1000).rounded())
            let shown = document.drawn(atTimeMS: ms)
            let lit = Self.scene(shown.layers.map { Self.stagePiece($0) })
            for i in 0..<3 {
                let solid = try #require(lit.solids.first { $0.name == "Pane \(i + 1)" })
                let p = solid.position
                if let before = last[i] {
                    let dx = p.x - before.x, dy = p.y - before.y
                    #expect(dx * way[i].x >= -1e-6, "Pane \(i + 1) went back across at \(ms) ms by \(dx) m")
                    if way[i].y == 0 {
                        #expect(abs(dy) < 1e-4, "Pane \(i + 1), keyed only across, moved up or down at \(ms) ms by \(dy) m")
                    } else {
                        #expect(dy >= -1e-6, "Pane \(i + 1) dropped back at \(ms) ms by \(dy) m")
                    }
                }
                last[i] = p
            }
        }
    }

    /// The glass pane test (task a-solid-can-glow-from-within-in-a-colour-frosted,
    /// 2026-12-12): one pane keyed to rise straight up out of the floor. The
    /// floor stood at its foot at every moment, so it rose with the pane and
    /// the glass never came out of the ground. A piece its keys move stands
    /// the floor where its move holds it longest, here where it lands.
    @Test func aPaneRisingOutOfTheFloorLeavesTheFloorWhereItLands() throws {
        var document = PhotonzDocument(canvasSize: Self.canvas, layers: [
            Self.box("Pane", CGRect(x: 810, y: 630, width: 300, height: 250)),
        ])
        document.durationMS = 5000
        document.layers[0].time = LayerTime(inMS: 0, outMS: 5000)
        let id = document.layers[0].id
        _ = try document.agentSetKeys(AgentSetKeys(layer: id.uuidString, property: .position, keys: [
            AgentKey(atMS: 0, value: .point(CGPoint(x: 810, y: 884))),
            AgentKey(atMS: 1800, value: .point(CGPoint(x: 810, y: 630)))])).get()
        func floorTop(atMS ms: Int) throws -> Double {
            let shown = document.drawn(atTimeMS: ms)
            let pieces = shown.layers.map { Self.stagePiece($0) }
            let floorPieces = shown.layers.map { layer -> LitStagePiece in
                var piece = Self.stagePiece(layer)
                piece.frame = layer.restingFrame
                return piece
            }
            var light = SceneLight(haze: 0)
            light.real = .area
            light.floor = SceneFloor()
            let lit = LitStage.scene(canvas: Self.canvas, light: light, setPicture: "set", pieces: pieces, seconds: 0,
                                     floorPieces: floorPieces)
            let floor = try #require(lit.solids.first { $0.name == LitStage.floorName })
            return LitStage.floorTop(floor)
        }
        let landed = try floorTop(atMS: 4000)
        for ms in [0, 400, 900, 1500] {
            #expect(abs(try floorTop(atMS: ms) - landed) < 1e-4, "the floor moved at \(ms) ms")
        }
        // And the pane itself is where its keys put it: below the floor at the start.
        let start = document.drawn(atTimeMS: 0)
        let pane = try #require(Self.scene(start.layers.map { Self.stagePiece($0) }).solids.first { $0.name == "Pane" })
        #expect(Self.foot(pane) < landed - 0.01, "the pane did not start in the floor")
    }

    @Test func aLayerRestsWhereItsKeysHoldItLongest() throws {
        var rising = Self.box("rising", CGRect(x: 0, y: 630, width: 300, height: 250))
        rising.time = LayerTime(inMS: 0, outMS: 5000)
        rising.motions = [LayerMotion(property: .position, from: .point(CGPoint(x: 0, y: 884)),
                                      to: .point(CGPoint(x: 0, y: 630)),
                                      timing: MotionTiming(startMS: 0, durationMS: 1800), curve: .easeOut, repeats: .once)]
        #expect(rising.restingFrame == CGRect(x: 0, y: 630, width: 300, height: 250))
        // Shown part way up, it still rests where it lands.
        rising.frame.origin.y = 760
        #expect(rising.restingFrame.minY == 630)
        // One that stands for four seconds and leaves through the floor in the
        // last one rests where it stood.
        var leaving = Self.box("leaving", CGRect(x: 0, y: 630, width: 300, height: 250))
        leaving.time = LayerTime(inMS: 0, outMS: 5000)
        leaving.motions = [LayerMotion(property: .position, from: .point(CGPoint(x: 0, y: 630)),
                                       to: .point(CGPoint(x: 0, y: 900)),
                                       timing: MotionTiming(startMS: 4000, durationMS: 1000), curve: .easeIn, repeats: .once)]
        leaving.frame.origin.y = 800
        #expect(leaving.restingFrame.minY == 630)
        // Drawn at another size (a preview, a 480p export), it rests at the
        // same place in that size: its keys are scaled with its frame.
        let small = rising.magnified(by: 0.875)
        #expect(abs(small.restingFrame.minY - 630 * 0.875) < 1e-6, "rests at \(small.restingFrame.minY)")
        #expect(abs(small.restingFrame.width - 300 * 0.875) < 1e-6)
        // Nothing keyed: its own frame.
        let still = Self.box("still", CGRect(x: 5, y: 6, width: 7, height: 8))
        #expect(still.restingFrame == still.frame)
    }
}
