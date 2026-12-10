import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

@Suite("Focus on this, focus pulls, follow focus and the dolly zoom")
struct FocusOnThisTests {

    /// Five cards stood at depths half a metre apart (180 points on a 1080
    /// canvas), on a ten second video, under an 85 mm.
    static func five() -> PhotonzDocument {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 1920, height: 1080))
        doc.layers = (0..<5).map { i in
            var card = Layer(name: "Card \(i)", content: .annotation(AnnotationContent(shape: .rectangle, strokeWidth: 4,
                                                                                       colorHex: "#3366FF")),
                             frame: CGRect(x: 200 + i * 320, y: 440, width: 200, height: 200))
            card.turn3D = LayerTurn3D(depth: Double(i) * 180)
            return card
        }
        doc.durationMS = 10_000
        doc.camera = SceneCamera.default.applying(.number(85), for: .cameraFocalLength)
        return doc
    }

    @Test("Focus on this holds the piece sharp and opens until half a metre off blurs 10 px at 1080")
    func focusOnThis() throws {
        var doc = Self.five()
        let id = doc.layers[2].id
        let opened = doc.focusLens(on: id, atMS: 0)
        let n = try #require(opened)
        let camera = try #require(doc.camera)
        let canvas = doc.canvasSize
        let expected = camera.distance(ofDepth: 360, canvas: canvas)
        #expect(abs((camera.lens?.focusDistance ?? 0) - expected) < 1e-9)
        #expect(camera.aperture == n)
        // Half a metre behind blurs by the bar (or the lens is wide open).
        let behind = CameraLens.blurDiameter(focalLength: camera.focalLength, aperture: n, focus: expected,
                                             subject: expected + 0.5, frameHeight: 1080)
        #expect(abs(behind - PhotonzDocument.emphasisBlur) < 0.01 || n == CameraLens.apertures.lowerBound)
        // A lens already open wider stays as it is.
        doc.setCameraValue(.cameraAperture, 1.2, atDocumentTimeMS: 0)
        doc.focusLens(on: doc.layers[1].id, atMS: 0)
        #expect(doc.camera?.aperture == 1.2)
    }

    @Test("A flat layer under a still camera is focused at the canvas")
    func flatLayer() throws {
        var doc = Self.five()
        doc.layers[0].turn3D = nil
        doc.camera = nil
        let d = try #require(doc.cameraDistance(of: doc.layers[0].id, atMS: 0))
        #expect(abs(d - SceneCamera.default.canvasDistance(canvas: doc.canvasSize)) < 1e-9)
    }

    @Test("A focus pull is two keys on the focus distance, one per piece")
    func focusPull() throws {
        var doc = Self.five()
        let a = doc.layers[0].id, b = doc.layers[4].id
        let pulled = doc.pullFocus(from: a, to: b, atMS: 1000, durationMS: 2000)
        #expect(pulled != nil)
        let keys = try #require(doc.camera?.motions?.first { $0.property == .cameraFocusDistance }?.keyframes)
        #expect(keys.map(\.atMS) == [1000, 3000])
        let start = try #require(doc.cameraValue(.cameraFocusDistance, atDocumentTimeMS: 1000))
        let end = try #require(doc.cameraValue(.cameraFocusDistance, atDocumentTimeMS: 3000))
        #expect(abs(start - (doc.cameraDistance(of: a, atMS: 1000) ?? 0)) < 1e-6)
        #expect(abs(end - (doc.cameraDistance(of: b, atMS: 3000) ?? 0)) < 1e-6)
        #expect(end < start, "the near card is nearer")
    }

    @Test("Following a piece puts its id on the lens; letting go leaves the focus")
    func follow() {
        var doc = Self.five()
        let id = doc.layers[3].id
        doc.followFocus(id, atMS: 0)
        #expect(doc.camera?.lens?.follow == id)
        #expect(doc.camera?.aperture != nil)
        doc.followFocus(nil, atMS: 0)
        #expect(doc.camera?.lens?.follow == nil)
    }

    @Test("A dolly zoom keys the lens against the push so the subject stays one size")
    func dollyZoom() throws {
        var doc = Self.five()
        doc.focusLens(on: doc.layers[2].id, atMS: 0)
        let added = doc.addCameraMove(.dollyZoom, atMS: 1000, durationMS: 3000)
        let span = try #require(added)
        #expect(span == 1000...4000)
        let canvas = doc.canvasSize
        // The subject's size on screen: the eye over its distance, in points.
        func size(atMS ms: Int) -> Double {
            let camera = doc.drawn(atTimeMS: ms).camera ?? .default
            let eye = Double(canvas.height) / 2 / tan(camera.perspective * .pi / 360)
            return eye / (eye - camera.depth - 360)
        }
        let before = size(atMS: 1000), middle = size(atMS: 2500), after = size(atMS: 4000)
        #expect(abs(middle - before) / before < 1e-3)
        #expect(abs(after - before) / before < 1e-3)
        let f0 = doc.drawn(atTimeMS: 1000).camera?.focalLength ?? 0
        let f1 = doc.drawn(atTimeMS: 4000).camera?.focalLength ?? 0
        #expect(abs(f1 / f0 - 2.5) < 0.01 || abs(f0 / f1 - 2.5) < 0.01)
        // The focus went with the subject.
        let focusAfter = try #require(doc.cameraValue(.cameraFocusDistance, atDocumentTimeMS: 4000))
        let subjectAfter = try #require(doc.cameraDistance(of: doc.layers[2].id, atMS: 4000))
        #expect(abs(focusAfter - subjectAfter) < 1e-3)
    }

    @Test("set_camera: lens values, focusOn through the lens, a pull in one call, and the read back")
    func agent() throws {
        var doc = Self.five()
        let id = doc.layers[2].id, from = doc.layers[0].id
        guard case .success(.setCamera(_, let call))? = try? AgentClipReachTests.request("set_camera",
            #"{"focalLength": 50, "blades": 7, "catsEye": 0.3, "focusOn": "\#(id.uuidString)"}"#) else {
            Issue.record("set_camera did not read")
            return
        }
        _ = try doc.agentSetCamera(call).get()
        #expect(abs((doc.camera?.focalLength ?? 0) - 50) < 1e-6)
        #expect(doc.camera?.lens?.blades == 7)
        #expect(doc.camera?.aperture != nil)
        let read = AgentDocumentRead.cameraAnswer(of: doc, atMS: 0)
        #expect(read.focalLength == 50)
        #expect(read.blades == 7)
        #expect(read.aperture == doc.camera?.aperture)
        // A pull in one call.
        guard case .success(.setCamera(_, let pull))? = try? AgentClipReachTests.request("set_camera",
            #"{"seconds": 1, "duration": 2, "focusOn": "\#(id.uuidString)", "pullFrom": "\#(from.uuidString)"}"#) else {
            Issue.record("the pull did not read")
            return
        }
        _ = try doc.agentSetCamera(pull).get()
        #expect(doc.cameraKeyCount(.cameraFocusDistance) == 2)
        // A pull without its layer to land on is refused in words.
        #expect(try AgentClipReachTests.refusal("set_camera", #"{"blades": 40}"#) != nil)
    }
}
