import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// Solids made from numbers rest on what is under them in a lit room: a ball
/// laid out just over a plinth sits on its top, centred in depth on it, and a
/// solid near the floor stands on it; one held well clear stays where it was
/// put. The floor stands at a solid's real foot, not its flat box's.
@Suite("Lit stage: solids rest on what is under them")
struct LitStageRestingTests {
    let canvas = CGSize(width: 1280, height: 720)

    func piece(_ name: String, _ solid: SolidPrimitive, _ frame: CGRect, lift: Double = 0) -> LitStagePiece {
        let e = solid.mesh(detail: .coarse).extent
        return LitStagePiece(name: name, frame: frame, lift: lift,
                             solid: LitStageSolid(mesh: name, extent: Vec3(Double(e.x), Double(e.y), Double(e.z)),
                                                  primitive: solid))
    }

    func scene(_ pieces: [LitStagePiece], floor: Bool = true, view: SceneCamera? = nil,
               canvas: CGSize? = nil) -> LitScene {
        var light = SceneLight(haze: 0)
        light.real = .area
        if floor { light.floor = SceneFloor() }
        return LitStage.scene(canvas: canvas ?? self.canvas, light: light, setPicture: "set", pieces: pieces,
                              seconds: 0, view: view)
    }

    /// The world points of a stood solid's coarse mesh.
    func points(_ solid: LitSolid, _ primitive: SolidPrimitive) -> [Vec3] {
        let mesh = primitive.mesh(detail: .coarse)
        guard case let .mesh(_, size) = solid.shape else { return [] }
        let k = size.x / Double(mesh.extent.x)
        return mesh.positions.map { solid.toWorld(Vec3(Double($0.x), Double($0.y), Double($0.z)) * k) }
    }

    let plinth = SolidPrimitive(kind: .pedestal)
    let ball = SolidPrimitive(kind: .sphere)

    @Test func aBallLaidJustOverAPlinthSitsOnItsTopCentredOnIt() throws {
        // Laid out on the canvas a little above the plinth's top edge.
        let lit = scene([piece("plinth", plinth, CGRect(x: 440, y: 430, width: 400, height: 220)),
                         piece("ball", ball, CGRect(x: 580, y: 300, width: 120, height: 120))])
        let p = try #require(lit.solids.first { $0.name == "plinth" })
        let b = try #require(lit.solids.first { $0.name == "ball" })
        let plinthTop = points(p, plinth).map(\.y).max() ?? 0
        let ballBottom = points(b, ball).map(\.y).min() ?? 0
        // Touching: within a millimetre or two.
        #expect(abs(ballBottom - plinthTop) < 0.004)
        // In the middle of the plinth's depth.
        #expect(abs(b.position.z - p.position.z) < 0.01)
    }

    /// A flat piece (a ring lying down) reaches by its width, not only its
    /// slim height: laid a little over a plinth, as a ball would be, it
    /// lands on it.
    @Test func aRingLaidJustOverAPlinthLandsOnIt() throws {
        let ring = SolidPrimitive(kind: .torus)
        let lit = scene([piece("plinth", plinth, CGRect(x: 440, y: 430, width: 400, height: 220)),
                         piece("ring", ring, CGRect(x: 560, y: 360, width: 160, height: 50))])
        let p = try #require(lit.solids.first { $0.name == "plinth" })
        let r = try #require(lit.solids.first { $0.name == "ring" })
        let gap = (points(r, ring).map(\.y).min() ?? 0) - (points(p, plinth).map(\.y).max() ?? 0)
        #expect(abs(gap) < 0.004)
    }

    /// A ring laid on velvet draped over a drum lands on the cloth's top.
    @Test func aRingLaidOnDrapedClothLandsOnIt() throws {
        let ring = SolidPrimitive(kind: .torus)
        var cloth = SolidPrimitive(kind: .cloth, drapeOver: .cylinder)
        cloth.seed = 3
        // Boxes as the app lays them: each its solid's own shape
        // (`SolidPrimitive.box`), the ring laid on the cloth's box's top.
        let clothBox = SolidPrimitive.box(CGRect(x: 413, y: 373, width: 453, height: 240), aspect: cloth.aspect)
        let ringBox = SolidPrimitive.box(CGRect(x: 587, y: clothBox.minY - 40, width: 107, height: 37),
                                         aspect: ring.aspect)
        let lit = scene([piece("cloth", cloth, clothBox), piece("ring", ring, ringBox)])
        let c = try #require(lit.solids.first { $0.name == "cloth" })
        let r = try #require(lit.solids.first { $0.name == "ring" })
        let clothTop = points(c, cloth).map(\.y).max() ?? 0
        let ringLow = points(r, ring).map(\.y).min() ?? 0
        #expect(ringLow - clothTop < 0.01)
        #expect(ringLow - clothTop > -0.03)
    }

    /// The same through a long lens tipped down, as a product shot is
    /// framed: a cup laid on linen draped over a block lands on it.
    @Test func aCupOnDrapedLinenLandsOnItThroughALongLens() throws {
        let cup = SolidPrimitive(kind: .turned, profile: [.init(0, 0), .init(0.3, 0), .init(0.34, 0.04),
                                                          .init(0.4, 0.9), .init(0.4, 1), .init(0.36, 1),
                                                          .init(0.3, 0.12), .init(0, 0.1)])
        let cloth = SolidPrimitive(kind: .cloth, drapeOver: .box)
        let wide = CGSize(width: 1920, height: 1080)
        let clothBox = SolidPrimitive.box(CGRect(x: 320, y: 700, width: 600, height: 200), aspect: cloth.aspect)
        let cupBox = SolidPrimitive.box(CGRect(x: 520, y: clothBox.minY - 180, width: 200, height: 180),
                                        aspect: cup.aspect)
        let view = SceneCamera(perspective: CameraLens.angleOfView(focalLength: 60), tip: 8, lens: CameraLens())
        let lit = scene([piece("cloth", cloth, clothBox), piece("cup", cup, cupBox)], view: view, canvas: wide)
        let c = try #require(lit.solids.first { $0.name == "cloth" })
        let u = try #require(lit.solids.first { $0.name == "cup" })
        let clothTop = points(c, cloth).map(\.y).max() ?? 0
        let cupLow = points(u, cup).map(\.y).min() ?? 0
        #expect(abs(cupLow - clothTop) < 0.02)
    }

    /// A ball lower down the set puts the floor under the linen's foot, so
    /// the linen settles down onto it: the cup laid on the linen goes down
    /// with it and still sits on it, never left in the air.
    @Test func aCupGoesDownWithTheLinenItWasLaidOn() throws {
        let cup = SolidPrimitive(kind: .turned, profile: [.init(0, 0), .init(0.3, 0), .init(0.34, 0.04),
                                                          .init(0.4, 0.9), .init(0.4, 1), .init(0.36, 1),
                                                          .init(0.3, 0.12), .init(0, 0.1)])
        let cloth = SolidPrimitive(kind: .cloth, drapeOver: .box)
        let wide = CGSize(width: 1920, height: 1080)
        let clothBox = SolidPrimitive.box(CGRect(x: 320, y: 700, width: 600, height: 200), aspect: cloth.aspect)
        let cupBox = SolidPrimitive.box(CGRect(x: 520, y: clothBox.minY - 180, width: 200, height: 180),
                                        aspect: cup.aspect)
        let view = SceneCamera(perspective: CameraLens.angleOfView(focalLength: 60), tip: 8, lens: CameraLens())
        let lit = scene([piece("cloth", cloth, clothBox), piece("cup", cup, cupBox),
                         piece("ball", ball, CGRect(x: 1420, y: 780, width: 110, height: 110))],
                        view: view, canvas: wide)
        let c = try #require(lit.solids.first { $0.name == "cloth" })
        let u = try #require(lit.solids.first { $0.name == "cup" })
        let clothTop = points(c, cloth).map(\.y).max() ?? 0
        let cupLow = points(u, cup).map(\.y).min() ?? 0
        #expect(abs(cupLow - clothTop) < 0.02)
    }

    @Test func aBallHeldWellClearStaysWhereItWasPut() throws {
        let lit = scene([piece("plinth", plinth, CGRect(x: 440, y: 430, width: 400, height: 220)),
                         piece("ball", ball, CGRect(x: 580, y: 60, width: 120, height: 120))])
        let p = try #require(lit.solids.first { $0.name == "plinth" })
        let b = try #require(lit.solids.first { $0.name == "ball" })
        let gap = (points(b, ball).map(\.y).min() ?? 0) - (points(p, plinth).map(\.y).max() ?? 0)
        #expect(gap > 0.3)
    }

    @Test func theFloorIsAtASolidsRealFootAndANearbySolidLandsOnIt() throws {
        let lit = scene([piece("plinth", plinth, CGRect(x: 300, y: 430, width: 400, height: 220)),
                         // A ball off to one side, its foot a little higher.
                         piece("ball", ball, CGRect(x: 820, y: 500, width: 120, height: 120))])
        let floor = try #require(lit.solids.first { $0.name == LitStage.floorName })
        let top = floor.position.y + 0.025
        let p = try #require(lit.solids.first { $0.name == "plinth" })
        let b = try #require(lit.solids.first { $0.name == "ball" })
        #expect(abs((points(p, plinth).map(\.y).min() ?? 0) - top) < 0.004)
        #expect(abs((points(b, ball).map(\.y).min() ?? 0) - top) < 0.004)
    }

    @Test func aTurnedBallStandsOnTheFloorNotOnItsTurnedBox() throws {
        var turned = piece("ball", ball, CGRect(x: 580, y: 400, width: 200, height: 200))
        turned.solid?.tip = 30
        turned.solid?.swing = 40
        let lit = scene([turned])
        let floor = try #require(lit.solids.first { $0.name == LitStage.floorName })
        let b = try #require(lit.solids.first { $0.name == "ball" })
        #expect(abs((points(b, ball).map(\.y).min() ?? 0) - (floor.position.y + 0.025)) < 0.004)
    }

    @Test func aModelOrAPictureRestsOnAPlinthButNeverDropsToTheFloor() throws {
        let model = LitStagePiece(name: "m", frame: CGRect(x: 580, y: 300, width: 120, height: 120), lift: 0,
                                  solid: LitStageSolid(mesh: "m", extent: Vec3(1, 1, 1)))
        let card = LitStagePiece(name: "card", frame: CGRect(x: 560, y: 260, width: 160, height: 160), lift: 0)
        let plinthPiece = piece("plinth", plinth, CGRect(x: 440, y: 430, width: 400, height: 220))
        // On a plinth: the model's box and the card's bottom edge touch its top.
        for (name, other) in [("m", model), ("card", card)] {
            let lit = scene([plinthPiece, other])
            let p = try #require(lit.solids.first { $0.name == "plinth" })
            let top = points(p, plinth).map(\.y).max() ?? 0
            let stood = try #require(lit.solids.first { $0.name == name })
            let foot: Double
            switch stood.shape {
            case let .mesh(_, size): foot = stood.position.y - size.y / 2
            case let .cutout(_, h): foot = stood.position.y - h / 2
            default: foot = .nan
            }
            #expect(abs(foot - top) < 0.004, "\(name) rests on the plinth")
            #expect(abs(stood.position.z - p.position.z) < 0.01, "\(name) stands over its middle")
        }
        // With nothing made from numbers under it, it stands where it did,
        // floor or none: a set made before is unchanged.
        let alone = scene([model], floor: false)
        let floored = scene([model, LitStagePiece(name: "low", frame: CGRect(x: 100, y: 600, width: 100, height: 100),
                                                  lift: 0)])
        let a = try #require(alone.solids.first { $0.name == "m" })
        let b = try #require(floored.solids.first { $0.name == "m" })
        #expect(abs(a.position.y - b.position.y) < 1e-9)
    }

    /// Words lying on the wall (a document depth of -66) stay on the wall
    /// above a glass pane standing well in front of it: only what stands
    /// over a solid's own depth is held by it. Until 2026-12-10 a card was
    /// pulled forward onto any solid whose top lay just under its foot, so
    /// the Lamplighter reel's wordmark and its line both dropped off the wall
    /// onto the panes in front and sat on top of each other.
    @Test func wordsOnTheWallStayThereAboveASolidStandingInFront() throws {
        let pane = SolidPrimitive(kind: .box, depth: 0.05, height: 0.83)
        let panePiece = piece("pane", pane, CGRect(x: 440, y: 400, width: 400, height: 330), lift: 60)
        // As the renderer hands a flat layer over: its picture covers the
        // whole canvas, and its own top and bottom edges say what it draws.
        let words = LitStagePiece(name: "words", frame: CGRect(origin: .zero, size: canvas), lift: -66,
                                  foot: 390, top: 250)
        let side = piece("side", plinth, CGRect(x: 40, y: 560, width: 160, height: 120), lift: 60)
        let alone = try #require(scene([side, words]).solids.first { $0.name == "words" })
        let withPane = try #require(scene([side, panePiece, words]).solids.first { $0.name == "words" })
        #expect(abs(withPane.position.y - alone.position.y) < 1e-9, "the words stay where they were laid")
        #expect(abs(withPane.position.z - alone.position.z) < 1e-9, "the words stay on the wall")
    }

    /// A card reaches for what holds it by what it draws, not by its
    /// picture, which covers the whole canvas: a caption laid well over a
    /// plinth (its foot a whole caption's height above the top) stays put.
    @Test func aCardReachesByWhatItDrawsNotItsPicture() throws {
        let plinthPiece = piece("plinth", plinth, CGRect(x: 440, y: 430, width: 400, height: 220))
        let caption = LitStagePiece(name: "caption", frame: CGRect(origin: .zero, size: canvas), lift: 0,
                                    foot: 330, top: 290)
        let free = try #require(scene([caption], floor: false).solids.first { $0.name == "caption" })
        let held = try #require(scene([plinthPiece, caption]).solids.first { $0.name == "caption" })
        #expect(abs(held.position.y - free.position.y) < 1e-9, "a caption well over the plinth stays where it was put")
        // Laid just over it, it still lands on it: brought over its middle.
        let near = LitStagePiece(name: "near", frame: CGRect(origin: .zero, size: canvas), lift: 0, foot: 426, top: 386)
        let p = try #require(scene([plinthPiece, near]).solids.first { $0.name == "plinth" })
        let landed = try #require(scene([plinthPiece, near]).solids.first { $0.name == "near" })
        #expect(abs(landed.position.z - p.position.z) < 0.01, "a caption laid just over the plinth lands on it")
    }

    @Test func aSweptFloorCurvesUpIntoTheWall() throws {
        var light = SceneLight(haze: 0)
        light.real = .area
        light.floor = SceneFloor(sweep: 0.3)
        let lit = LitStage.scene(canvas: canvas, light: light, setPicture: "set",
                                 pieces: [piece("plinth", plinth, CGRect(x: 440, y: 430, width: 400, height: 220))],
                                 seconds: 0)
        let floor = try #require(lit.solids.first { $0.name == LitStage.floorName })
        guard case let .mesh(name, size) = floor.shape else { Issue.record("a swept floor is a mesh"); return }
        #expect(name == LitStage.sweepMeshName)
        // As tall as its curve, and its back a hair off the wall, never in
        // the wall's own plane, where the two fought and part drew black.
        #expect(abs(size.y - (0.3 * LitStage.wallHeight + LitStage.sweepThickness)) < 1e-6)
        #expect(abs(floor.position.z - size.z / 2 + LitStage.sweepThickness - LitStage.sweepClearance) < 1e-6)
        let made = try #require(LitStage.sweepMesh(for: floor))
        #expect(abs(Double(made.extent.x) - size.x) < 1e-3)
        #expect(abs(Double(made.extent.z) - size.z) < 1e-3)
        #expect(abs(Double(made.extent.y) - size.y) < 1e-3)
        // The plinth still stands on the floor's top.
        let p = try #require(lit.solids.first { $0.name == "plinth" })
        let foot = points(p, plinth).map(\.y).min() ?? 0
        #expect(abs(floor.position.y - size.y / 2 + LitStage.sweepThickness - foot) < 0.004)
    }
}
