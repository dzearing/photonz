import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// Under a real light the room is seen through the document's own camera
/// (`depth-of-field-and-motion-blur-on-a-scene-lit-by`): a pan, push, zoom or
/// roll moves the lit set on screen exactly as it moves the unlit canvas, a
/// tip or swing goes round it, the camera's focus is read off the room's depth
/// in the document's own points, and a fast move's smear is worked out for the
/// whole traced frame rather than baked into each piece's picture.
@Suite("Lit stage: the document's camera")
struct LitStageCameraTests {
    let canvas = CGSize(width: 1600, height: 900)

    /// Where a point of the canvas (top-left points) on the set lands, seen
    /// through the stage's camera for `view`.
    func onStage(_ p: CGPoint, _ view: SceneCamera?) throws -> CGPoint {
        let camera = LitStage.camera(seenAs: view, canvas: canvas)
        let unit = LitStage.metresPerPoint(canvas)
        let world = Vec3((Double(p.x) - Double(canvas.width) / 2) * unit,
                         (Double(canvas.height) / 2 - Double(p.y)) * unit, 0)
        return try #require(camera.project(world, in: canvas))
    }

    @Test func noCameraIsTheStageCameraAsItWas() {
        #expect(LitStage.camera(seenAs: nil, canvas: canvas) == LitStage.camera())
        #expect(LitStage.camera(seenAs: SceneCamera(), canvas: canvas) == LitStage.camera())
        // The scene with no view is the scene it always was.
        let light = SceneLight(haze: 0.4)
        #expect(LitStage.scene(canvas: canvas, light: light, setPicture: "set", pieces: [], seconds: 0)
                == LitStage.scene(canvas: canvas, light: light, setPicture: "set", pieces: [], seconds: 0,
                                  view: nil))
    }

    @Test(arguments: [
        SceneCamera(x: 200, y: -120),
        SceneCamera(zoom: 160),
        SceneCamera(depth: 300),
        SceneCamera(roll: 25),
        SceneCamera(depth: 150, x: -90, y: 40, zoom: 120, roll: -10),
    ])
    func theSetMovesOnScreenExactlyAsTheUnlitCanvasDoes(view: SceneCamera) throws {
        let projection = Projection3D(camera: view, canvas: canvas)
        for p in [CGPoint(x: 100, y: 80), CGPoint(x: 800, y: 450), CGPoint(x: 1500, y: 860), CGPoint(x: 1210, y: 130)] {
            let lit = try onStage(p, view)
            let unlit = try #require(projection.project(Point3D(p)))
            #expect(hypot(lit.x - unlit.x, lit.y - unlit.y) < 0.5, "\(p) lands at \(lit) lit, \(unlit) unlit")
        }
    }

    @Test func aTipLooksDownFromAboveAndASwingGoesRoundToTheRight() throws {
        let tipped = LitStage.camera(seenAs: SceneCamera(tip: 20), canvas: canvas)
        #expect(tipped.position.y > tipped.target.y + 0.5, "a positive tip is above what it looks at")
        let swung = LitStage.camera(seenAs: SceneCamera(swing: 20), canvas: canvas)
        #expect(swung.position.x > swung.target.x + 0.5, "a positive swing is round to the right")
        // Round the point it looks at, at the same distance.
        let straight = LitStage.camera()
        #expect(abs((swung.position - swung.target).length - (straight.position - straight.target).length) < 1e-9)
        // The middle of the frame is still the middle.
        let middle = try onStage(CGPoint(x: 800, y: 450), SceneCamera(tip: 20, swing: 15))
        #expect(abs(middle.x - 800) < 0.5 && abs(middle.y - 450) < 0.5)
    }

    @Test func aPointOnScreenAtADepthIsThePointTheCameraSawThere() throws {
        let camera = LitStage.camera(seenAs: SceneCamera(depth: 120, x: 60, roll: 12, tip: 8), canvas: canvas)
        let world = Vec3(0.4, -0.3, 0.25)
        let pixel = try #require(camera.project(world, in: canvas))
        let back = camera.point(atPixel: pixel, forwardDepth: camera.depth(of: world), in: canvas)
        #expect((back - world).length < 1e-9)
    }

    @Test func theRoomsDepthReadsInTheDocumentsOwnPoints() throws {
        // The wall, and a piece of no depth of its own, are at depth 0 as they
        // are in the document; a piece lifted 80 points reads 80.
        #expect(LitStage.documentDepth(ofSceneZ: 0, canvas: canvas) == 0)
        let frame = CGRect(x: 200, y: 120, width: 480, height: 300)
        for lift in [0.0, 80, 300] {
            let lit = LitStage.scene(canvas: canvas, light: SceneLight(haze: 0.3), setPicture: "set",
                                     pieces: [LitStagePiece(name: "card", frame: frame, lift: lift)], seconds: 0)
            let card = try #require(lit.solids.first { $0.pictureName == "card" })
            #expect(abs(LitStage.documentDepth(ofSceneZ: card.position.z, canvas: canvas) - lift) < 1e-6)
        }
    }

    @Test func theSceneIsSeenThroughTheView() {
        let view = SceneCamera(x: 120, zoom: 140)
        let lit = LitStage.scene(canvas: canvas, light: SceneLight(haze: 0.3), setPicture: "set", pieces: [],
                                 seconds: 0, view: view)
        #expect(lit.camera == LitStage.camera(seenAs: view, canvas: canvas))
    }

    // MARK: A whip under a real light

    static func whipped(real: Bool) -> PhotonzDocument {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 1920, height: 1080))
        doc.layers = [Layer(name: "Set", content: .annotation(AnnotationContent(
            shape: .rectangle, strokeWidth: 0, colorHex: "#888888", start: .zero,
            end: CGPoint(x: 1920, y: 1080), fillColorHex: "#888888")),
            frame: CGRect(x: 0, y: 0, width: 1920, height: 1080))]
        doc.durationMS = 10_000
        if real {
            doc.turnLight(on: true)
            doc.setLightKind(.spot)
        }
        _ = doc.addCameraMove(.whipLeft, atMS: 5000)
        return doc
    }

    @Test("Under a real light a whip smears the whole frame once, never each piece's picture")
    func aWhipSmearsTheFrameNotThePieces() throws {
        let lit = Self.whipped(real: true).drawn(atTimeMS: 4960)
        let smear = try #require(lit.camera?.frameSmear, "the frame is smeared")
        #expect(smear.span > 50, "a whip at speed: \(smear.span)")
        #expect(smear.span < 1920 / 2, "never across the jump at its middle")
        #expect(lit.layers.allSatisfy { $0.motionSmear == nil }, "no piece carries the camera's smear")

        // Unlit, the camera's smear is each piece's, as it always was.
        let unlit = Self.whipped(real: false).drawn(atTimeMS: 4960)
        #expect(unlit.camera?.frameSmear == nil)
        let piece = try #require(unlit.layers.first?.motionSmear)
        #expect(abs(piece.span - smear.span) < 1, "the same move: \(piece.span) against \(smear.span)")

        // A shut shutter, or a moment the camera holds still, smears nothing.
        var shut = Self.whipped(real: true)
        shut.camera?.shutterAngle = 0
        #expect(shut.drawn(atTimeMS: 4960).camera?.frameSmear == nil)
        #expect(Self.whipped(real: true).drawn(atTimeMS: 2000).camera?.frameSmear == nil)
    }

    @Test func aFrameSmearIsMagnifiedWithTheDocumentAndNeverWritten() throws {
        let lit = Self.whipped(real: true).drawn(atTimeMS: 4960)
        let smear = try #require(lit.camera?.frameSmear)
        let twice = try #require(lit.magnified(by: 2).camera?.frameSmear)
        #expect(abs(twice.span - smear.span * 2) < 1e-6)
        let data = try JSONEncoder().encode(try #require(lit.camera))
        #expect(!String(decoding: data, as: UTF8.self).contains("frameSmear"))
        #expect(try JSONDecoder().decode(SceneCamera.self, from: data).frameSmear == nil)
    }
    /// How much bigger than its frame the camera shows a piece: what its
    /// picture is drawn at, so a push in on it under a real light is sharper,
    /// not the flat picture enlarged (`a-device-s-screen-stays-sharp-when-the-camera-pu`).
    @Test(arguments: [
        SceneCamera(depth: 760, y: 80), SceneCamera(depth: 400, x: -120, zoom: 150),
        SceneCamera(depth: 300, tip: 8, swing: -12), SceneCamera(depth: -400),
    ])
    func aPieceIsSeenAsBigAsTheMagnificationSays(view: SceneCamera) throws {
        let canvas = CGSize(width: 1920, height: 1080)
        let frame = CGRect(x: 860, y: 480, width: 200, height: 120)
        for lift in [0.0, 140, 400] {
            var light = SceneLight()
            light.real = .spot
            let lit = LitStage.scene(canvas: canvas, light: light, setPicture: nil,
                                     pieces: [LitStagePiece(name: "card", frame: frame, lift: lift)],
                                     seconds: 0, view: view)
            let card = try #require(lit.solids.first { $0.pictureName == "card" })
            guard case let .cutout(w, h) = card.shape else { Issue.record("piece is not a cutout"); return }
            let p = card.position
            let left = try #require(lit.camera.project(Vec3(p.x - w / 2, p.y, p.z), in: canvas))
            let right = try #require(lit.camera.project(Vec3(p.x + w / 2, p.y, p.z), in: canvas))
            let seen = hypot(right.x - left.x, right.y - left.y) / frame.width
            let said = LitStage.magnification(ofPieceLift: lift, view: view, canvas: canvas)
            #expect(abs(said - seen) / seen < 0.06, "lift \(lift): said \(said), seen \(seen)")
        }
        #expect(LitStage.magnification(ofPieceLift: 140, view: nil, canvas: canvas) == 1)
    }
}
