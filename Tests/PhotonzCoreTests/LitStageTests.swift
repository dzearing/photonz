import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// A document's pieces stood up in a lit room (`LitStage`): the set becomes
/// the back wall, every other piece a card cut to its picture standing off
/// it, and the scene light becomes a real light placed where its Angle and
/// Altitude say (`real-light-a-scene-rendered-by-modelled-light-wi`).
@Suite("Lit stage")
struct LitStageTests {
    let canvas = CGSize(width: 1600, height: 900)

    func scene(_ kind: LitLight.Kind = .spot, light: SceneLight? = nil,
               pieces: [LitStagePiece] = []) -> LitScene {
        var lit = light ?? SceneLight(haze: 0.5)
        lit.real = kind
        return LitStage.scene(canvas: canvas, light: lit, setPicture: "set", pieces: pieces, seconds: 0)
    }

    // MARK: The set is the wall the camera sees whole

    @Test func theSetFillsTheFrameExactly() throws {
        let lit = scene()
        let wall = try #require(lit.solids.first { $0.pictureName == "set" })
        guard case let .box(size, _) = wall.shape else { Issue.record("wall is not a box"); return }
        // Its front face is at z = 0 and spans the frame corner to corner.
        let front = wall.position.z + size.z / 2
        #expect(abs(front) < 1e-9)
        let topLeft = try #require(lit.camera.project(Vec3(-size.x / 2, size.y / 2, 0), in: canvas))
        let bottomRight = try #require(lit.camera.project(Vec3(size.x / 2, -size.y / 2, 0), in: canvas))
        #expect(abs(topLeft.x) < 0.5 && abs(topLeft.y) < 0.5)
        #expect(abs(bottomRight.x - canvas.width) < 0.5 && abs(bottomRight.y - canvas.height) < 0.5)
    }

    // MARK: A piece stands off the wall exactly where it was laid out

    @Test func aPieceLandsOnScreenOnItsOwnFrameWhateverItsLift() throws {
        let frame = CGRect(x: 200, y: 120, width: 480, height: 300)
        for lift in [0.0, 80, 300] {
            let lit = scene(pieces: [LitStagePiece(name: "card", frame: frame, lift: lift)])
            let card = try #require(lit.solids.first { $0.pictureName == "card" })
            guard case let .cutout(w, h) = card.shape else { Issue.record("piece is not a cutout"); return }
            let p = card.position
            let tl = try #require(lit.camera.project(Vec3(p.x - w / 2, p.y + h / 2, p.z), in: canvas))
            let br = try #require(lit.camera.project(Vec3(p.x + w / 2, p.y - h / 2, p.z), in: canvas))
            #expect(abs(tl.x - frame.minX) < 0.5 && abs(tl.y - frame.minY) < 0.5)
            #expect(abs(br.x - frame.maxX) < 0.5 && abs(br.y - frame.maxY) < 0.5)
            // It stands in front of the wall, further for a bigger lift.
            #expect(p.z > 0)
        }
    }

    @Test func aBiggerLiftStandsFurtherFromTheWall() throws {
        let frame = CGRect(x: 200, y: 120, width: 480, height: 300)
        let near = try #require(scene(pieces: [LitStagePiece(name: "a", frame: frame, lift: 0)])
            .solids.first { $0.pictureName == "a" })
        let far = try #require(scene(pieces: [LitStagePiece(name: "a", frame: frame, lift: 200)])
            .solids.first { $0.pictureName == "a" })
        #expect(far.position.z > near.position.z + 0.1)
        // A piece pushed back past the wall still stands just in front of it.
        let back = try #require(scene(pieces: [LitStagePiece(name: "a", frame: frame, lift: -5000)])
            .solids.first { $0.pictureName == "a" })
        #expect(back.position.z > 0)
    }

    // MARK: The light stands where Angle and Altitude say

    @Test func theLightComesFromItsAngleAndAltitude() throws {
        // 120 degrees is the top left; 60 high is well in front of the set.
        let lit = scene(.spot, light: SceneLight(angle: 120, altitude: 60))
        let light = try #require(lit.lights.first)
        #expect(light.kind == .spot)
        #expect(light.position.x < 0 && light.position.y > 0 && light.position.z > 0)
        // A spot is aimed into the set.
        #expect(light.direction.z < 0)
        // From the right at the horizon's lowest it is to the right and low.
        let right = try #require(scene(.spot, light: SceneLight(angle: 0, altitude: 10)).lights.first)
        #expect(right.position.x > 0 && abs(right.position.y) < 1e-6)
        #expect(right.position.z < light.position.z)
    }

    @Test func everyKindIsTheLightItNames() throws {
        for kind in LitLight.Kind.allCases {
            let light = try #require(scene(kind).lights.first)
            #expect(light.kind == kind)
        }
    }

    @Test func softnessIsTheSizeOfTheLightAndStrengthItsBrightness() throws {
        let hard = try #require(scene(.spot, light: SceneLight(softness: 0, strength: 0.2)).lights.first)
        let soft = try #require(scene(.spot, light: SceneLight(softness: 1, strength: 0.9)).lights.first)
        #expect(soft.size > hard.size * 3)
        #expect(soft.intensity > hard.intensity * 2)
        #expect(soft.softEdge > hard.softEdge)
    }

    @Test func theLightIsTheColourOfItsRays() throws {
        let light = try #require(scene(.omni, light: SceneLight(shaftColorHex: "#FF8800")).lights.first)
        #expect(light.colorHex == "#FF8800")
    }

    // MARK: The air

    @Test func hazeThickensTheAirAndDustIsItsOwnSetting() {
        var clear = SceneLight(haze: 0)
        clear.dust = 0
        var dusty = SceneLight(haze: 1)
        dusty.dust = 0.8
        #expect(scene(light: clear).air.density == 0)
        #expect(scene(light: clear).air.dust == 0)
        #expect(scene(light: dusty).air.density == LitStage.hazeDensity)
        #expect(scene(light: dusty).air.dust == 0.8)
        // The air fills the room between the wall and the eye.
        let room = scene(light: dusty).air.room
        #expect(room != nil)
        #expect((room?.min.z ?? 1) <= 0)
    }

    // MARK: The model keeps it

    @Test func aRealLightIsWrittenAndReadBack() throws {
        var light = SceneLight(angle: 45, haze: 0.3)
        light.real = .omni
        light.dust = 0.25
        let data = try JSONEncoder().encode(light)
        let back = try JSONDecoder().decode(SceneLight.self, from: data)
        #expect(back.real == .omni)
        #expect(back.dust == 0.25)
    }

    @Test func aLightWrittenBeforeRealLightReadsAsThePaintedOne() throws {
        let data = try JSONEncoder().encode(SceneLight())
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("real"))
        #expect(!text.contains("dust"))
        let back = try JSONDecoder().decode(SceneLight.self, from: data)
        #expect(back.real == nil)
        #expect(back.dust == SceneLight.standardDust)
    }

    @Test func aRealLightKnowsTheTimeSoItsDustDrifts() {
        var light = SceneLight()
        #expect(light.shown(atMS: 1500, cycleMS: 0).clockMS == 0)
        light.real = .spot
        #expect(light.isDressed)
        #expect(light.shown(atMS: 1500, cycleMS: 0).clockMS == 1500)
    }

    @Test func theDocumentSetsItsLightsKind() {
        var document = PhotonzDocument(canvasSize: CGSize(width: 100, height: 100))
        document.setLightKind(.sun)
        #expect(document.light?.real == .sun)
        // Turning real light on dresses a bare room: haze for the beam to show in.
        #expect((document.light?.haze ?? 0) > 0)
        document.setLightKind(nil)
        #expect(document.light?.real == nil)
        #expect(document.light != nil)
        // The haze it brought goes back with it; a haze the person chose stays.
        #expect(document.light?.haze == 0)
        document.setLightKind(.spot)
        document.light?.haze = 0.8
        document.setLightKind(nil)
        #expect(document.light?.haze == 0.8)
    }

    @Test func aMoveUnderRealLightRedrawsTheWholeFrame() {
        var old = PhotonzDocument(canvasSize: CGSize(width: 800, height: 600))
        old.layers = [Layer(name: "Card", content: .annotation(AnnotationContent(
            shape: .rectangle, strokeWidth: 0, colorHex: "#FFFFFF", start: .zero,
            end: CGPoint(x: 100, y: 60), fillColorHex: "#FFFFFF")),
            frame: CGRect(x: 100, y: 100, width: 100, height: 60))]
        var new = old
        new.layers[0].frame.origin.x += 40
        old.setLightKind(.spot)
        new.setLightKind(.spot)
        // Its shadow, the gap it leaves in the beam and the light it bounces
        // all reach far past the card's own box.
        if case .full = RenderDiff.dirtyRegion(from: old, to: new) {} else {
            Issue.record("a move under real light redrew only the card's box")
        }
    }

    // MARK: For an agent

    @Test func setLightTakesAKindAndDustAndReadDocumentGivesThemBack() throws {
        var document = PhotonzDocument(canvasSize: CGSize(width: 100, height: 100))
        let request = AgentTools.lightRequest("set_light", ["kind": .string("bulb"), "dust": .number(0.4)],
                                              document: nil)
        guard case let .success(.setLight(_, call)) = request else {
            Issue.record("set_light with a kind was refused: \(request)")
            return
        }
        #expect(call.kind == .bulb)
        try document.agentSetLight(call).get()
        #expect(document.light?.real == .omni)
        #expect(document.light?.dust == 0.4)
        let read = try #require(AgentDocumentRead.light(of: document))
        #expect(read.kind == "bulb")
        #expect(read.dust == 0.4)
        // Back to the painted light: no kind or dust read back.
        try document.agentSetLight(AgentLightCall(kind: .global)).get()
        #expect(document.light?.real == nil)
        let painted = try #require(AgentDocumentRead.light(of: document))
        #expect(painted.kind == nil && painted.dust == nil)
        // A kind that is not one is refused in words.
        if case .success = AgentTools.lightRequest("set_light", ["kind": .string("laser")], document: nil) {
            Issue.record("set_light took a kind that is not one")
        }
    }
}
