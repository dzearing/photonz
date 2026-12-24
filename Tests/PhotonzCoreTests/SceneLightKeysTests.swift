import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// The scene light keyed over time, the way the camera is
/// (`photonz-renders-a-lit-scene-one-light-real-shado`, pass 3): its four
/// numbers carry keys, a frame is drawn with the light where its keys have it,
/// and its keys sit on the timeline's Camera row with the camera's, so a light
/// that swings round while the camera pushes in reads as one row of diamonds.
@Suite("The scene light keyed over time")
struct SceneLightKeysTests {

    /// Ten seconds, one title, the standard light on.
    static func video() -> PhotonzDocument {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 1920, height: 1080))
        doc.layers = [Layer(name: "Title", content: .text(TextContent(string: "Hi", fontSize: 48)),
                            frame: CGRect(x: 100, y: 100, width: 400, height: 80))]
        doc.durationMS = 10_000
        doc.turnLight(on: true)
        return doc
    }

    /// The light swinging from the top left (120) to the top right (60)
    /// between 1 s and 3 s.
    static func swing() -> PhotonzDocument {
        var doc = video()
        doc.toggleLightKey(.lightAngle, atDocumentTimeMS: 1000)
        doc.setLightValue(.lightAngle, 60, atDocumentTimeMS: 3000)
        return doc
    }

    @Test("The light's four numbers are its own values, never a layer's or the camera's")
    func theFourValues() {
        #expect(MotionProperty.lightProperties == [.lightAngle, .lightAltitude, .lightSoftness, .lightStrength,
                                                  .lightWindow, .lightShimmer, .lightBounce, .lightHaze,
                                                  .lightShafts, .lightShaftLength,
                                                  .lightHour, .lightExposure, .lightSurround])
        for property in MotionProperty.lightProperties {
            #expect(property.isLight)
            #expect(!property.isCamera)
            // The day's are the sky's, the camera's and the set's: named for them.
            #expect(property.title.hasPrefix("Light ") || MotionProperty.dayProperties.contains(property))
            #expect(PropertyPicker.group(.motion(property)) == "Light")
        }
        #expect(!MotionProperty.cameraDepth.isLight)
        // A layer never carries one, so a layer's plus menu never offers one.
        let layer = Layer(name: "Title", content: .text(TextContent(string: "Hi", fontSize: 48)),
                          frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        for property in MotionProperty.lightProperties {
            #expect(property.current(of: layer) == nil)
        }
    }

    @Test("Keyed, the light is drawn where its keys have it at each moment")
    func drawnAtItsKeys() throws {
        let doc = Self.swing()
        #expect(doc.lightKeyCount(.lightAngle) == 2)
        #expect(try #require(doc.drawn(atTimeMS: 1000).light).angle == 120)
        #expect(try #require(doc.drawn(atTimeMS: 3000).light).angle == 60)
        let halfway = try #require(doc.drawn(atTimeMS: 2000).light).angle
        var camera = Self.video()
        camera.toggleCameraKey(.cameraX, atDocumentTimeMS: 1000)
        camera.setCameraValue(.cameraX, 60, atDocumentTimeMS: 3000)
        let cameraHalfway = try #require(camera.cameraValue(.cameraX, atDocumentTimeMS: 2000))
        // Between its keys it travels exactly as the camera's keys do.
        #expect(halfway < 119 && halfway > 61, "between its keys it travels: \(halfway)")
        #expect(abs((120 - halfway) / 60 - cameraHalfway / 60) < 1e-9,
                "the light eases between keys as the camera does: light \(halfway), camera \(cameraHalfway)")
        #expect(try #require(doc.lightValue(.lightAngle, atDocumentTimeMS: 2000)) == halfway)
        // The values nobody keyed stay as they were.
        #expect(try #require(doc.drawn(atTimeMS: 2000).light).altitude == SceneLight.standard.altitude)
        // The document itself is untouched: its light holds its own value.
        #expect(doc.light?.angle == 120)
    }

    @Test("A keyed value holds its range: a strength keyed past 1 is drawn at 1")
    func keysHoldTheirRange() throws {
        var doc = Self.video()
        doc.toggleLightKey(.lightStrength, atDocumentTimeMS: 0)
        doc.setLightValue(.lightStrength, 3, atDocumentTimeMS: 2000)
        #expect(try #require(doc.lightValue(.lightStrength, atDocumentTimeMS: 2000)) == 1)
        #expect(try #require(doc.drawn(atTimeMS: 2000).light).strength == 1)
        doc.setLightValue(.lightAltitude, 2, atDocumentTimeMS: 0)
        #expect(doc.light?.altitude == SceneLight.lowestAltitude, "unkeyed, set as the light's own")
    }

    @Test("The diamond: dormant, then on a key, between keys, and the last key gone keeps its value")
    func theDiamond() {
        var doc = Self.video()
        #expect(doc.lightKeyDiamond(.lightSoftness, atDocumentTimeMS: 500) == .dormant)
        doc.setLightValue(.lightSoftness, 0.2, atDocumentTimeMS: 500)
        doc.toggleLightKey(.lightSoftness, atDocumentTimeMS: 500)
        #expect(doc.lightKeyDiamond(.lightSoftness, atDocumentTimeMS: 500) == .onKey)
        #expect(doc.lightKeyDiamond(.lightSoftness, atDocumentTimeMS: 4000) == .betweenKeys)
        doc.toggleLightKey(.lightSoftness, atDocumentTimeMS: 500)
        #expect(doc.lightKeyCount(.lightSoftness) == 0)
        #expect(doc.light?.softness == 0.2, "the last key going leaves what it held")
    }

    @Test("No light, nothing to key: a diamond on a light that is off does nothing")
    func noLightNoKeys() {
        var doc = Self.video()
        doc.turnLight(on: false)
        doc.toggleLightKey(.lightAngle, atDocumentTimeMS: 0)
        #expect(doc.light == nil)
        #expect(doc.lightValue(.lightAngle, atDocumentTimeMS: 0) == nil)
        #expect(!doc.hasCameraKeys)
    }

    @Test("The light's keys sit on the Camera row with the camera's, one diamond per moment")
    func onTheCameraRow() {
        var doc = Self.swing()
        #expect(doc.hasCameraKeys, "a keyed light earns the row on its own")
        #expect(doc.cameraKeyMoments.map(\.ms) == [1000, 3000])
        #expect(doc.cameraKeyMoments[1].reading == "Light angle 60°")
        doc.toggleCameraKey(.cameraDepth, atDocumentTimeMS: 3000)
        let moments = doc.cameraKeyMoments
        #expect(moments.map(\.ms) == [1000, 3000])
        #expect(moments[1].properties == [.cameraDepth, .lightAngle], "camera first, then the light")
        doc.toggleLightKey(.lightStrength, atDocumentTimeMS: 5000)
        #expect(doc.cameraKeyMoments.last?.reading == "Light strength 50%")
    }

    @Test("Dragging, easing and deleting a diamond carries the light's keys too")
    func theRowEditsTheLight() throws {
        var doc = Self.swing()
        doc.toggleCameraKey(.cameraDepth, atDocumentTimeMS: 3000)
        let landed = doc.moveCameraKeys(atMS: 3000, toMS: 4000)
        #expect(landed == 4000)
        #expect(doc.light?.motions?.first?.keyframes.map(\.atMS) == [1000, 4000])
        #expect(doc.camera?.motions?.first?.keyframes.map(\.atMS) == [4000])
        let eased = doc.easeCameraKeys(atMS: 4000, .hold)
        #expect(eased)
        #expect(doc.cameraKeysEase(atMS: 4000) == .hold)
        #expect(doc.cameraHasStretch(atDocumentTimeMS: 2000))
        doc.curveCameraStretch(atDocumentTimeMS: 2000, .linear)
        #expect(doc.cameraStretchCurve(atDocumentTimeMS: 2000) == .linear)
        let first = doc.removeCameraKeys(atMS: 1000)
        #expect(first)
        #expect(doc.lightKeyCount(.lightAngle) == 1)
        let last = doc.removeCameraKeys(atMS: 4000)
        #expect(last)
        #expect(doc.lightKeyCount(.lightAngle) == 0)
        #expect(doc.light?.angle == 60, "the last key going leaves what it held")
        #expect(!doc.hasCameraKeys)
    }

    @Test("A keyed light writes its keys and reads them back; an old light reads as unkeyed")
    func codable() throws {
        let doc = Self.swing()
        let data = try JSONEncoder().encode(doc.light)
        let back = try JSONDecoder().decode(SceneLight.self, from: data)
        #expect(back == doc.light)
        #expect(back.motions?.count == 1)
        let old = try JSONDecoder().decode(SceneLight.self, from: Data(#"{"angle": 45}"#.utf8))
        #expect(old.motions == nil)
        // Unkeyed writes no motions key at all.
        let plain = String(decoding: try JSONEncoder().encode(SceneLight.standard), as: UTF8.self)
        #expect(!plain.contains("motions"))
    }

    @Test("Turning the light off takes its keys with it")
    func offTakesTheKeys() {
        var doc = Self.swing()
        doc.turnLight(on: false)
        doc.turnLight(on: true)
        #expect(doc.light == .standard)
    }

    // MARK: For an agent

    static func request(_ tool: String, _ json: String) throws -> Result<AgentRequest, AgentToolError> {
        AgentTools.request(tool: tool, arguments: try AgentJSON.parse(Data(json.utf8)))
    }

    @Test("set_light with seconds keys the values at that moment, and read_document gives the keys back")
    func agentKeys() throws {
        guard case .setLight(_, let call) = try Self.request("set_light", #"""
            {"seconds": 2, "angle": 45, "ease": "easeInAndOut"}
            """#).get() else { Issue.record("not set_light"); return }
        #expect(call.atMS == 2000 && call.angle == 45 && call.ease == .easeInAndOut)
        var doc = Self.video()
        _ = try doc.agentSetLight(AgentLightCall(atMS: 0, angle: 120)).get()
        _ = try doc.agentSetLight(AgentLightCall(atMS: 2000, angle: 45, ease: .easeInAndOut)).get()
        #expect(doc.lightKeyCount(.lightAngle) == 2)
        #expect(try #require(doc.drawn(atTimeMS: 2000).light).angle == 45)
        let context = AgentDocumentRead.Context(id: "d1", title: "T", file: nil, playheadMS: 1000,
                                                canUndo: false, canRedo: false)
        let read = try #require(AgentDocumentRead.make(doc, context: context).light)
        let keyed = try #require(read.keyed)
        #expect(keyed.map(\.value) == ["angle"])
        #expect(keyed.first?.keys.map(\.seconds) == [0, 2])
        #expect(keyed.first?.keys.map(\.value) == [120, 45])
        // A keyed value is not set without a moment: it says so.
        let unkeyed = doc.agentSetLight(AgentLightCall(angle: 90))
        guard case .failure(let error) = unkeyed else {
            Issue.record("keyed angle set with no seconds"); return
        }
        #expect(error.message.contains("seconds"))
    }

    @Test("set_light refuses a moment on a picture with no clock")
    func agentNoClock() {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 800, height: 600))
        let keyed = doc.agentSetLight(AgentLightCall(atMS: 1000, angle: 45))
        guard case .failure(let error) = keyed else {
            Issue.record("keyed a light with no clock"); return
        }
        #expect(error.message.contains("clock"))
    }
}
