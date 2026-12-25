import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// A solid told to stand on the floor (add_solid floor: true) stands on it
/// wherever its frame is laid, at any depth and turn, still or keyed to
/// turn, whatever else comes and goes on the set
/// (`a-solid-placed-on-a-glossy-floor-stands-on-it-ne`): an agent never has
/// to work out where the floor is.
@Suite("Lit stage: a solid told to stand on the floor stands on it")
struct LitStageFloorStandTests {
    static let canvas = CGSize(width: 1920, height: 1080)

    static func pane(onFloor: Bool) -> SolidPrimitive {
        var p = SolidPrimitive(kind: .box, depth: 0.05, height: 500.0 / 916.0)
        p.standsOnFloor = onFloor ? true : nil
        return p
    }

    static func piece(_ name: String, _ frame: CGRect, lift: Double, swing: Double = 0, onFloor: Bool = false,
                      moves: Bool = false) -> LitStagePiece {
        let primitive = pane(onFloor: onFloor)
        let e = primitive.mesh(detail: .coarse).extent
        return LitStagePiece(name: name, frame: frame, lift: lift,
                             solid: LitStageSolid(mesh: name, extent: Vec3(Double(e.x), Double(e.y), Double(e.z)),
                                                  swing: swing, primitive: primitive),
                             moves: moves)
    }

    static func scene(_ pieces: [LitStagePiece], floorPieces: [LitStagePiece]? = nil) -> LitScene {
        var light = SceneLight(haze: 0)
        light.real = .area
        light.floor = SceneFloor()
        return LitStage.scene(canvas: canvas, light: light, setPicture: "set", pieces: pieces, seconds: 0,
                              floorPieces: floorPieces)
    }

    /// The gap between a stood piece's lowest point and the floor's top, in metres.
    static func gap(_ name: String, in scene: LitScene) throws -> Double {
        let solid = try #require(scene.solids.first { $0.name == name })
        let floor = try #require(scene.solids.first { $0.name == LitStage.floorName })
        return LitStage.lowest(of: solid, primitive: pane(onFloor: false)) - LitStage.floorTop(floor)
    }

    @Test func aPaneLaidHighStandsOnTheFloorWhenToldTo() throws {
        let plinth = Self.piece("low", CGRect(x: 100, y: 800, width: 400, height: 220), lift: 0)
        // Well above the floor, further than resting would ever reach.
        let laid = CGRect(x: 900, y: 120, width: 458, height: 250)
        for swing in [-20.0, -6, 0, 15] {
            for lift in [0.0, 60, 200] {
                let told = Self.scene([plinth, Self.piece("hero", laid, lift: lift, swing: swing, onFloor: true)])
                #expect(abs(try Self.gap("hero", in: told)) < 0.003, "swing \(swing) lift \(lift)")
                let left = Self.scene([plinth, Self.piece("hero", laid, lift: lift, swing: swing)])
                #expect(try Self.gap("hero", in: left) > 0.05, "without it, it stays where it was laid")
            }
        }
    }

    @Test func aPaneKeyedToTurnStaysOnTheFloorAsItTurnsAndOthersLeave() throws {
        let laid = CGRect(x: 700, y: 300, width: 458, height: 250)
        let others = (0..<6).map { Self.piece("pane \($0)", CGRect(x: 80 + 300 * $0, y: 700, width: 260, height: 142),
                                              lift: 0) }
        let resting = [Self.piece("hero", laid, lift: 60, swing: -20, onFloor: true)] + others
        for (swing, withOthers) in [(-20.0, true), (-13, true), (-6, false)] {
            let hero = Self.piece("hero", laid, lift: 60, swing: swing, onFloor: true, moves: true)
            let scene = Self.scene([hero] + (withOthers ? others : []), floorPieces: resting)
            #expect(try Self.gap("hero", in: scene) > -0.003, "swing \(swing): nothing of it is under the floor")
            #expect(try Self.gap("hero", in: scene) < 0.003, "swing \(swing): it stands on the floor")
        }
    }

    @Test func standingOnTheFloorReadsAndWritesAndAnOlderSolidHasNone() throws {
        let told = Self.pane(onFloor: true)
        #expect(try JSONDecoder().decode(SolidPrimitive.self, from: JSONEncoder().encode(told)) == told)
        let old = try JSONDecoder().decode(SolidPrimitive.self, from: Data(##"{"kind":"box","colorHex":"#FFFFFF"}"##.utf8))
        #expect(old.standsOnFloor == nil)
    }

    @Test func addSolidTakesFloorAndRemakingKeepsIt() throws {
        let request = try AgentTools.solidRequest(["kind": .string("box"), "floor": .bool(true)], document: nil).get()
        guard case let .addSolid(_, call) = request else { Issue.record("not an add_solid: \(request)"); return }
        #expect(call.floor == true)
        let made = try #require(call.solid(over: nil))
        #expect(made.standsOnFloor == true)
        var again = AgentSolidCall()
        again.layer = "x"
        #expect(again.solid(over: made)?.standsOnFloor == true, "left out, it stays")
        again.floor = false
        #expect(again.solid(over: made)?.standsOnFloor == nil, "false lets it stand where it is laid")
    }

    /// Solid words laid in front of a set stood the floor at the foot a FLAT
    /// card in their frame would have, under their own: the floor sank and
    /// every other piece was left hanging over it.
    @Test func solidWordsStandTheFloorAtTheirOwnFoot() throws {
        var words = Layer(name: "Words", content: .text(TextContent(string: "It all clicks.")),
                          frame: CGRect(x: 800, y: 940, width: 300, height: 68))
        words.extrusion = Extrusion(depth: 12, bevel: 1, finish: .satin)
        words.turn3D = LayerTurn3D(depth: 500)
        var solid = try #require(words.extrudedStageSolid(named: "words"))
        // Through a longer lens than the stage's own, where a flat card and a
        // solid are laid out by different rules.
        var view = SceneCamera()
        view.lens = CameraLens()
        view.perspective = 2 * atan(12.0 / 50) * 180 / .pi
        // How the words stand is said here, not read: whether a renderer has
        // lent the model its letters (`WordShapeBook`) depends on which tests
        // ran before this one in the process.
        func scene(asCard: Bool) -> LitScene {
            let stood = LitStagePiece(name: "words", frame: words.frame, lift: 500, solid: solid)
            var light = SceneLight(haze: 0)
            light.real = .area
            light.floor = SceneFloor()
            return LitStage.scene(canvas: Self.canvas, light: light, setPicture: "set", pieces: [stood], seconds: 0,
                                  view: view,
                                  floorPieces: [LitStagePiece(name: "", frame: words.frame, lift: 500,
                                                              solid: asCard ? nil : solid)])
        }
        func gap(_ scene: LitScene) throws -> Double {
            let made = try #require(scene.solids.first { $0.name == "words" })
            return LitStage.foot(of: made, as: solid) - (try #require(StageFloors.floorTop(of: scene)))
        }
        // On their letters' own baseline, above their box's bottom.
        solid.laid = LaidSolid(foot: 0.24, baseline: 0.24)
        #expect(abs(try gap(scene(asCard: false))) < 0.003)
        // A block that fills its box. It stands in its flat card's own plane,
        // so a list that says it is a card sinks nothing either.
        solid.laid = LaidSolid()
        #expect(abs(try gap(scene(asCard: false))) < 0.003)
        #expect(abs(try gap(scene(asCard: true))) < 0.003)
    }
}
