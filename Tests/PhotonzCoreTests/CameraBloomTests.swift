import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// Bloom and halation on the camera (task `light-shafts-and-lens-effects-
/// drawn-per-pixel-go`): what the lens and film do to the brightest parts of
/// the frame. Bloom spreads a soft glow round them; halation is film's warm
/// red fringe round a bright edge. Both are the camera's own values, as
/// percents like its zoom, keyed like the rest of it.
@Suite("Camera bloom and halation")
struct CameraBloomTests {

    static func video() -> PhotonzDocument {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 1920, height: 1080))
        doc.layers = [Layer(name: "Title", content: .text(TextContent(string: "Hi", fontSize: 48)),
                            frame: CGRect(x: 100, y: 100, width: 400, height: 80))]
        doc.durationMS = 4000
        return doc
    }

    @Test("A camera with no bloom is the camera it always was, on disk and drawn")
    func offByDefault() throws {
        let camera = SceneCamera.default
        #expect(camera.bloom == 0)
        #expect(camera.halation == 0)
        #expect(!camera.glows)
        let json = String(decoding: try JSONEncoder().encode(camera), as: UTF8.self)
        #expect(!json.contains("bloom"))
        #expect(!json.contains("halation"))
        // A file written before bloom existed reads with none.
        let old = try JSONDecoder().decode(SceneCamera.self, from: Data(#"{"perspective":45}"#.utf8))
        #expect(old.bloom == 0)
        #expect(old.halation == 0)
    }

    @Test("Bloom and halation are percents held from nought to a hundred and saved with the camera")
    func heldAndSaved() throws {
        let camera = SceneCamera.default
            .applying(.number(140), for: .cameraBloom)
            .applying(.number(-5), for: .cameraHalation)
        #expect(camera.bloom == 100)
        #expect(camera.halation == 0)
        var lit = SceneCamera.default
        lit.bloom = 60
        lit.halation = 35
        #expect(lit.glows)
        let back = try JSONDecoder().decode(SceneCamera.self, from: JSONEncoder().encode(lit))
        #expect(back.bloom == 60)
        #expect(back.halation == 35)
        // Neither moves the picture: a camera that only glows still sees the
        // canvas as it is, so a flat picture stays flat.
        #expect(lit.leavesTheCanvasAlone)
    }

    @Test("They are the camera's last two values, keyed like the rest, as percents")
    func keyedValues() throws {
        #expect(Array(MotionProperty.cameraProperties.suffix(2)) == [.cameraBloom, .cameraHalation])
        for property in [MotionProperty.cameraBloom, .cameraHalation] {
            #expect(property.isCamera)
            #expect(PropertyPicker.group(.motion(property)) == "Camera")
        }
        #expect(MotionProperty.cameraBloom.title(effect: 0, of: 1) == "Bloom")
        #expect(MotionProperty.cameraHalation.title(effect: 0, of: 1) == "Halation")
        var doc = Self.video()
        doc.camera = SceneCamera(motions: [.keyed(.cameraBloom, atMS: 0, value: .number(0))])
        doc.setCameraValue(.cameraBloom, 80, atDocumentTimeMS: 2000)
        let half = try #require(doc.cameraValue(.cameraBloom, atDocumentTimeMS: 1000))
        #expect(half > 5 && half < 75)
        let shown = try #require(doc.camera?.shown(atMS: 2000, cycleMS: 4000))
        #expect(abs(shown.bloom - 80) < 0.001)
        // Keyed from nought, the camera still has a glow to draw.
        #expect(doc.camera?.glows == true)
    }

    @Test("set_camera takes bloom and halation, set or keyed, and read_document gives them back")
    func agent() throws {
        var doc = Self.video()
        #expect((try? doc.agentSetCamera(AgentCameraCall(values: [.cameraBloom: 60, .cameraHalation: 30])).get()) != nil)
        #expect(doc.camera?.bloom == 60)
        #expect(doc.camera?.halation == 30)
        let read = try #require(AgentDocumentRead.camera(of: doc, atMS: 0))
        #expect(read.bloom == 60)
        #expect(read.halation == 30)
        #expect((try? doc.agentSetCamera(AgentCameraCall(atMS: 1000, values: [.cameraBloom: 90])).get()) != nil)
        #expect(doc.cameraKeyCount(.cameraBloom) == 1)
        let request = AgentTools.clipReachRequest("set_camera", ["bloom": .number(45), "halation": .number(20)],
                                                  document: nil)
        guard case .success(.setCamera(_, let call)) = request else {
            Issue.record("set_camera with bloom was refused: \(request)")
            return
        }
        #expect(call.values[.cameraBloom] == 45)
        #expect(call.values[.cameraHalation] == 20)
        // Without either, read_document says nothing about them.
        var plain = Self.video()
        plain.camera = SceneCamera(zoom: 110)
        let bare = try #require(AgentDocumentRead.camera(of: plain, atMS: 0))
        #expect(bare.bloom == nil)
        #expect(bare.halation == nil)
    }

    @Test("Glow spreads past what changed, so a glowing frame is drawn whole")
    func redrawsWhole() {
        var old = PhotonzDocument(canvasSize: CGSize(width: 800, height: 600))
        old.layers = [Layer(name: "Card", content: .annotation(AnnotationContent(
            shape: .rectangle, strokeWidth: 0, colorHex: "#FFFFFF", start: .zero,
            end: CGPoint(x: 100, y: 60), fillColorHex: "#FFFFFF")),
            frame: CGRect(x: 100, y: 100, width: 100, height: 60))]
        var new = old
        new.layers[0].frame.origin.x += 40
        // Plain: only the card's own boxes.
        if case .full = RenderDiff.dirtyRegion(from: old, to: new) { Issue.record("a plain move redrew everything") }
        var glowing = (old, new)
        glowing.0.camera = SceneCamera(bloom: 50)
        glowing.1.camera = SceneCamera(bloom: 50)
        if case .full = RenderDiff.dirtyRegion(from: glowing.0, to: glowing.1) {} else {
            Issue.record("a move under bloom redrew only the card's box")
        }
        // The same is true of a light whose shafts every piece cuts.
        var shafted = (old, new)
        shafted.0.light = SceneLight(shafts: 0.6)
        shafted.1.light = SceneLight(shafts: 0.6)
        if case .full = RenderDiff.dirtyRegion(from: shafted.0, to: shafted.1) {} else {
            Issue.record("a move under light shafts redrew only the card's box")
        }
    }
}
