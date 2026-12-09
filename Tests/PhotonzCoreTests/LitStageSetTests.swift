import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// A lit set dressed like a product film's (`a-lit-set-in-a-document-gets-a-key-and-a-rim-lig`):
/// a rim light beside the key, a floor the pieces stand on that can be
/// glossy enough to mirror them, and a spot whose cone can be narrowed.
@Suite("Lit stage: rim, floor and cone")
struct LitStageSetTests {
    let canvas = CGSize(width: 1600, height: 900)

    func scene(_ light: SceneLight, pieces: [LitStagePiece] = []) -> LitScene {
        LitStage.scene(canvas: canvas, light: light, setPicture: "set", pieces: pieces, seconds: 0)
    }

    func realSpot() -> SceneLight {
        var light = SceneLight(haze: 0.3)
        light.real = .spot
        return light
    }

    // MARK: Cone

    @Test func aSpotsConeIsTheLightsOwnAndHeldToItsRange() throws {
        var light = realSpot()
        #expect(light.cone == SceneLight.standardCone)
        #expect(try #require(scene(light).lights.first).coneAngle == SceneLight.standardCone)
        light.cone = 10
        #expect(try #require(scene(light).lights.first).coneAngle == 10)
        light.cone = 0.5
        #expect(light.bounded.cone == SceneLight.narrowestCone)
        light.cone = 400
        #expect(light.bounded.cone == SceneLight.widestCone)
        light.cone = .nan
        #expect(light.bounded.cone == SceneLight.standardCone)
    }

    // MARK: Rim

    @Test func aRimLightIsASecondLightFromItsOwnSide() throws {
        var light = realSpot()
        #expect(scene(light).lights.count == 1)
        light.rim = SceneRimLight(angle: 30, altitude: 20, strength: 0.7, colorHex: "#BFD4FF")
        let lit = scene(light)
        #expect(lit.lights.count == 2)
        let key = lit.lights[0], rim = lit.lights[1]
        // From where its own angles say, not the key's.
        let toward = rim.position.normalized
        let expected = LitStage.direction(angle: 30, altitude: 20)
        #expect((toward - expected).length < 1e-6)
        #expect((key.position.normalized - expected).length > 0.3)
        #expect(rim.colorHex == "#BFD4FF")
        // Brighter for more strength.
        var dimmer = light
        dimmer.rim?.strength = 0.2
        #expect(try #require(scene(dimmer).lights.last).intensity < rim.intensity)
        // A narrowed key leaves the rim's cone alone.
        var narrow = light
        narrow.cone = 8
        #expect(scene(narrow).lights[1].coneAngle == rim.coneAngle)
    }

    /// A rim left to itself is exactly as big as it always was, the key's
    /// Softness setting it; given its own Softness it is a studio soft box
    /// at the top of its range, far bigger than the key can be
    /// (`a-real-light-can-be-soft-like-a-studio-soft-box`).
    @Test func aRimHasASoftnessOfItsOwnUpToASoftBox() throws {
        var light = realSpot()
        light.softness = 0.15
        light.rim = SceneRimLight(angle: 24, altitude: 72, strength: 0.25, colorHex: "#BFD4FF")
        let following = try #require(scene(light).lights.last)
        // As it was before it had a Softness of its own.
        #expect(abs(following.size - (0.03 + 0.45 * 0.15)) < 1e-9)
        #expect(abs(following.softEdge - (0.3 + 0.4 * 0.15)) < 1e-9)
        // What its own Softness reads while it follows the key is the light
        // it is: set to that, nothing changes.
        let reads = try #require(light.rim).softness(withKey: light.softness)
        var same = light
        same.rim?.softness = reads
        let pinned = try #require(scene(same).lights.last)
        #expect(abs(pinned.size - following.size) < 1e-9 && abs(pinned.softEdge - following.softEdge) < 1e-9)
        // At its softest, a soft box: over eight times the bare spot the reel
        // used, and well over twice the key at its own softest.
        light.rim?.softness = 1
        let soft = try #require(scene(light).lights.last)
        var softestKey = realSpot()
        softestKey.softness = 1
        let key = try #require(scene(softestKey).lights.first)
        print(String(format: "[lit stage] rim size: following the key at 0.15 %.3f m, softest %.3f m; key at its softest %.3f m",
                     following.size, soft.size, key.size))
        #expect(soft.size > following.size * 8)
        #expect(soft.size > key.size * 2)
        // Its own softness leaves the key alone, and the key's leaves it.
        #expect(abs(scene(light).lights[0].size - (0.03 + 0.45 * 0.15)) < 1e-9)
        var keyMoved = light
        keyMoved.softness = 0.9
        #expect(try #require(scene(keyMoved).lights.last).size == soft.size)
        // Held to its range.
        light.rim?.softness = 3
        #expect(light.bounded.rim?.softness == 1)
        light.rim?.softness = .nan
        #expect(light.bounded.rim?.softness == nil)
    }

    @Test func turningTheRimOnMirrorsTheKeyAcrossThePicture() throws {
        var doc = PhotonzDocument(canvasSize: canvas)
        doc.turnLight(on: true)
        doc.setLightKind(.spot)
        doc.light?.angle = 150
        doc.setRimLight(on: true)
        let rim = try #require(doc.light?.rim)
        // The key from the top left, the rim from the top right.
        #expect(abs(rim.angle - 30) < 1e-9)
        #expect(rim.altitude == SceneRimLight.standard.altitude)
        doc.setRimLight(on: false)
        #expect(doc.light?.rim == nil)
    }

    // MARK: Floor

    @Test func theFloorIsWhereTheLowestPieceStands() throws {
        var light = realSpot()
        let low = CGRect(x: 300, y: 500, width: 300, height: 260)
        let high = CGRect(x: 900, y: 120, width: 300, height: 200)
        let pieces = [LitStagePiece(name: "high", frame: high, lift: 0),
                      LitStagePiece(name: "low", frame: low, lift: 40)]
        #expect(scene(light, pieces: pieces).solids.contains { $0.name == LitStage.floorName } == false)
        light.floor = SceneFloor(gloss: 1, colorHex: "#0C0C0E")
        let lit = scene(light, pieces: pieces)
        let floor = try #require(lit.solids.first { $0.name == LitStage.floorName })
        guard case let .box(size, _) = floor.shape else { Issue.record("the floor is not a box"); return }
        let top = floor.position.y + size.y / 2
        let card = try #require(lit.solids.first { $0.pictureName == "low" })
        guard case let .cutout(_, h) = card.shape else { Issue.record("not a cutout"); return }
        // The lowest card's bottom edge rests on it.
        #expect(abs((card.position.y - h / 2) - top) < 1e-6)
        // It reaches from the wall out past where the pieces stand, under
        // the whole width of the set.
        #expect(floor.position.z - size.z / 2 <= 0)
        #expect(floor.position.z + size.z / 2 > card.position.z)
        // Glossy: smooth and coated; matte: rough.
        #expect(floor.material.roughness < 0.1)
        #expect(floor.material.colorHex == "#0C0C0E")
        light.floor?.gloss = 0
        let matte = try #require(scene(light, pieces: pieces).solids.first { $0.name == LitStage.floorName })
        #expect(matte.material.roughness > 0.8)
    }

    @Test func aCardWhosePictureReachesFurtherStandsOnItsOwnFoot() throws {
        var light = realSpot()
        light.floor = SceneFloor()
        // The renderer hands a card a picture as big as the canvas; its own
        // bottom edge is what it stands on.
        let whole = CGRect(origin: .zero, size: canvas)
        let lit = scene(light, pieces: [LitStagePiece(name: "card", frame: whole, lift: 0, foot: 600)])
        let exact = scene(light, pieces: [LitStagePiece(name: "card", frame: CGRect(x: 400, y: 300, width: 400, height: 300), lift: 0)])
        func top(_ s: LitScene) throws -> Double {
            let floor = try #require(s.solids.first { $0.name == LitStage.floorName })
            guard case let .box(size, _) = floor.shape else { return .nan }
            return floor.position.y + size.y / 2
        }
        #expect(abs(try top(lit) - top(exact)) < 1e-9)
    }

    /// In a video the floor stays where it is when a lower piece comes on
    /// later: it stands at the foot of the lowest piece the set holds at
    /// any moment, not only the ones drawn now.
    @Test func theFloorHoldsStillWhenALowerPieceIsStillToCome() throws {
        var light = realSpot()
        light.floor = SceneFloor()
        let now = LitStagePiece(name: "word", frame: CGRect(x: 400, y: 200, width: 600, height: 200), lift: 0)
        let later = LitStagePiece(name: "line", frame: CGRect(x: 400, y: 600, width: 600, height: 80), lift: 0)
        func top(_ s: LitScene) throws -> Double {
            let floor = try #require(s.solids.first { $0.name == LitStage.floorName })
            guard case let .box(size, _) = floor.shape else { return .nan }
            return floor.position.y + size.y / 2
        }
        let before = LitStage.scene(canvas: canvas, light: light, setPicture: "set", pieces: [now], seconds: 0,
                                    floorPieces: [now, later])
        let after = LitStage.scene(canvas: canvas, light: light, setPicture: "set", pieces: [now, later], seconds: 0,
                                   floorPieces: [now, later])
        let alone = LitStage.scene(canvas: canvas, light: light, setPicture: "set", pieces: [later], seconds: 0)
        #expect(abs(try top(before) - top(after)) < 1e-9)
        #expect(abs(try top(before) - top(alone)) < 1e-9)
    }

    @Test func theFloorStandsUnderASolidsLowestCorner() throws {
        var light = realSpot()
        light.floor = SceneFloor()
        let frame = CGRect(x: 600, y: 400, width: 400, height: 300)
        let solid = LitStagePiece(name: "block", frame: frame, lift: 0,
                                  solid: LitStageSolid(mesh: "m", extent: Vec3(2, 1.5, 0.5), tip: 10, swing: 20))
        let lit = scene(light, pieces: [solid])
        let floor = try #require(lit.solids.first { $0.name == LitStage.floorName })
        let block = try #require(lit.solids.first { $0.name == "block" })
        guard case let .box(size, _) = floor.shape, case let .mesh(_, extent) = block.shape else {
            Issue.record("shapes"); return
        }
        var lowest = Double.infinity
        for sx in [-1.0, 1] { for sy in [-1.0, 1] { for sz in [-1.0, 1] {
            lowest = min(lowest, block.toWorld(Vec3(extent.x / 2 * sx, extent.y / 2 * sy, extent.z / 2 * sz)).y)
        } } }
        #expect(abs(floor.position.y + size.y / 2 - lowest) < 1e-6)
    }

    @Test func aFloorWithNothingOnItStandsLowInTheFrame() throws {
        var light = realSpot()
        light.floor = SceneFloor()
        let floor = try #require(scene(light).solids.first { $0.name == LitStage.floorName })
        guard case let .box(size, _) = floor.shape else { return }
        let top = floor.position.y + size.y / 2
        #expect(top < 0 && top > -LitStage.wallHeight / 2)
    }

    // MARK: Files

    @Test func aLightWithoutTheNewValuesIsTheSameFileItAlwaysWas() throws {
        let plain = realSpot()
        let json = String(decoding: try JSONEncoder().encode(plain), as: UTF8.self)
        #expect(!json.contains("rim") && !json.contains("floor") && !json.contains("cone"))
        var dressed = plain
        dressed.cone = 12
        dressed.rim = SceneRimLight(angle: 40, altitude: 30, strength: 0.4, colorHex: "#AABBCC")
        dressed.floor = SceneFloor(gloss: 0.6, colorHex: "#202020")
        let back = try JSONDecoder().decode(SceneLight.self, from: try JSONEncoder().encode(dressed))
        #expect(back == dressed)
        // A rim with no Softness of its own writes none; one with it keeps it.
        let rimJSON = String(decoding: try JSONEncoder().encode(dressed.rim), as: UTF8.self)
        #expect(!rimJSON.contains("softness"))
        dressed.rim?.softness = 0.8
        #expect(try JSONDecoder().decode(SceneLight.self, from: try JSONEncoder().encode(dressed)).rim?.softness == 0.8)
        // A rim from before reads as following the key.
        let oldRim = try JSONDecoder().decode(SceneRimLight.self, from: Data(##"{"angle":30,"altitude":20,"strength":0.5,"colorHex":"#FFFFFF"}"##.utf8))
        #expect(oldRim.softness == nil)
        // A file from before reads as no rim, no floor, the standard cone.
        let old = try JSONDecoder().decode(SceneLight.self, from: Data(##"{"angle":120,"altitude":60,"softness":0.5,"strength":0.5,"shadowColorHex":"#000000","real":"spot"}"##.utf8))
        #expect(old.rim == nil && old.floor == nil && old.cone == SceneLight.standardCone)
    }

    @Test func rimAndFloorValuesAreHeldToTheirRanges() {
        var light = realSpot()
        light.rim = SceneRimLight(angle: -30, altitude: 200, strength: 4, colorHex: "#FFFFFF")
        light.floor = SceneFloor(gloss: -2, colorHex: "#000000")
        let held = light.bounded
        #expect(held.rim?.angle == 330)
        #expect(held.rim?.altitude == 90)
        #expect(held.rim?.strength == 1)
        #expect(held.floor?.gloss == 0)
    }
}
