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

    /// A piece that shines with its own light in places (a device's screen)
    /// hands the picture that marks where to its card; one that does not
    /// hands none.
    @Test func aPieceThatShinesCarriesWhereToItsCard() throws {
        let frame = CGRect(x: 200, y: 120, width: 480, height: 300)
        let lit = scene(pieces: [LitStagePiece(name: "laptop", frame: frame, lift: 0, shines: "laptop.screen"),
                                 LitStagePiece(name: "card", frame: frame, lift: 0)])
        let laptop = try #require(lit.solids.first { $0.pictureName == "laptop" })
        let card = try #require(lit.solids.first { $0.pictureName == "card" })
        #expect(laptop.shinePictureName == "laptop.screen")
        #expect(card.shinePictureName == nil)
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

/// A 3D model or an extruded layer stood up in the lit room as its own mesh
/// (`LitStageSolid`), not as a card of its picture: the light falls on its
/// real shape, it turns as the layer is turned, and turning it never pushes
/// it into the wall.
@Suite("Lit stage solids")
struct LitStageSolidTests {
    let canvas = CGSize(width: 1600, height: 900)
    let frame = CGRect(x: 600, y: 300, width: 400, height: 300)

    func solid(_ piece: LitStagePiece) throws -> LitSolid {
        var light = SceneLight(haze: 0.5)
        light.real = .spot
        let lit = LitStage.scene(canvas: canvas, light: light, setPicture: "set", pieces: [piece], seconds: 0)
        return try #require(lit.solids.first { $0.name == piece.name })
    }

    @Test func aSolidPieceIsAMeshNotACard() throws {
        let piece = LitStagePiece(name: "model", frame: frame, lift: 0,
                                  solid: LitStageSolid(mesh: "laptop", extent: Vec3(2, 1.2, 0.3)))
        let s = try solid(piece)
        guard case let .mesh(name, size) = s.shape else { Issue.record("not a mesh: \(s.shape)"); return }
        #expect(name == "laptop")
        // Its proportions kept.
        #expect(abs(size.x / size.y - 2 / 1.2) < 1e-9)
        #expect(abs(size.z / size.x - 0.3 / 2) < 1e-9)
        let (lo, hi) = try outline(s, size)
        // Its whole outline on screen fits the frame, middle on middle, as
        // big as fits: it touches the frame's sides.
        #expect(lo.x >= frame.minX - 0.5 && hi.x <= frame.maxX + 0.5 && lo.y >= frame.minY - 0.5 && hi.y <= frame.maxY + 0.5)
        #expect(abs((lo.x + hi.x) / 2 - frame.midX) < 0.5 && abs((lo.y + hi.y) / 2 - frame.midY) < 0.5)
        #expect(abs((hi.x - lo.x) - frame.width) < 1 || abs((hi.y - lo.y) - frame.height) < 1)
        #expect(s.pictureName == nil)
    }

    /// Where a solid's box lands on screen: the box round its corners.
    func outline(_ s: LitSolid, _ size: Vec3) throws -> (CGPoint, CGPoint) {
        let cam = LitStage.camera()
        var lo = CGPoint(x: CGFloat.infinity, y: .infinity), hi = CGPoint(x: -CGFloat.infinity, y: -.infinity)
        for sx in [-1.0, 1] { for sy in [-1.0, 1] { for sz in [-1.0, 1] {
            let p = try #require(cam.project(s.toWorld(Vec3(size.x / 2 * sx, size.y / 2 * sy, size.z / 2 * sz)),
                                             in: canvas))
            lo = CGPoint(x: min(lo.x, p.x), y: min(lo.y, p.y))
            hi = CGPoint(x: max(hi.x, p.x), y: max(hi.y, p.y))
        } } }
        return (lo, hi)
    }

    @Test func aTurnedSolidStillFitsItsFrameOnScreen() throws {
        for (tip, swing) in [(10.0, -28.0), (45, 45), (0, 70)] {
            let piece = LitStagePiece(name: "m", frame: frame, lift: 0,
                                      solid: LitStageSolid(mesh: "m", extent: Vec3(1.4, 1, 0.9), tip: tip, swing: swing))
            let s = try solid(piece)
            guard case let .mesh(_, size) = s.shape else { Issue.record("not a mesh"); return }
            let (lo, hi) = try outline(s, size)
            #expect(lo.x >= frame.minX - 0.5 && hi.x <= frame.maxX + 0.5, "tip \(tip) swing \(swing): \(lo) \(hi)")
            #expect(lo.y >= frame.minY - 0.5 && hi.y <= frame.maxY + 0.5, "tip \(tip) swing \(swing): \(lo) \(hi)")
            #expect(abs((lo.x + hi.x) / 2 - frame.midX) < 0.5 && abs((lo.y + hi.y) / 2 - frame.midY) < 0.5)
        }
    }

    @Test func itTurnsAsTheLayerIsTurned() throws {
        let piece = LitStagePiece(name: "m", frame: frame, lift: 0,
                                  solid: LitStageSolid(mesh: "m", extent: Vec3(1, 1, 1), tip: 20, swing: 35))
        let s = try solid(piece)
        // Tip first (positive tips the top away: a negative turn about x, y
        // up), then swing (positive swings the right side away).
        #expect(abs(s.rotation.x + 20) < 1e-9)
        #expect(abs(s.rotation.y - 35) < 1e-9)
        #expect(s.rotation.z == 0)
        // Its top really is tipped away from the eye, its right swung away.
        #expect(s.toWorld(Vec3(0, 1, 0)).z < s.position.z)
        #expect(s.toWorld(Vec3(1, 0, 0)).z < s.position.z)
    }

    @Test func turningItNeverPushesItIntoTheWall() throws {
        for (tip, swing) in [(0.0, 0.0), (0, 60), (45, 45), (80, -70)] {
            let piece = LitStagePiece(name: "m", frame: frame, lift: 0,
                                      solid: LitStageSolid(mesh: "m", extent: Vec3(1, 1, 2), tip: tip, swing: swing))
            let s = try solid(piece)
            guard case let .mesh(_, size) = s.shape else { Issue.record("not a mesh"); return }
            for sx in [-1.0, 1] { for sy in [-1.0, 1] { for sz in [-1.0, 1] {
                let corner = s.toWorld(Vec3(size.x / 2 * sx, size.y / 2 * sy, size.z / 2 * sz))
                #expect(corner.z >= LitStage.nearestLift - 1e-9, "tip \(tip) swing \(swing)")
            } } }
        }
    }

    @Test func aDeeperLiftStandsItFurtherOut() throws {
        let near = try solid(LitStagePiece(name: "m", frame: frame, lift: 0,
                                           solid: LitStageSolid(mesh: "m", extent: Vec3(1, 1, 1))))
        let far = try solid(LitStagePiece(name: "m", frame: frame, lift: 200,
                                          solid: LitStageSolid(mesh: "m", extent: Vec3(1, 1, 1))))
        #expect(far.position.z > near.position.z + 0.1)
    }
}
