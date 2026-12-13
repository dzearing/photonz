import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// Words, pictures and clips put ON a solid's face
/// (`words-and-pictures-put-on-a-3d-pane-stay-on-it-t`): a box has six faces
/// a layer can be shown on, the layer keeps where it sat over the solid, it
/// is drawn only on the face from then on, and set_model, read_document and
/// remaking the solid all know the faces.
@Suite("Solid faces")
struct SolidFaceTests {

    static let context = AgentDocumentRead.Context(id: "d1", title: "T", file: nil, playheadMS: 0,
                                                   canUndo: false, canRedo: false)

    /// A glass pane 300 by 250 standing at (100, 400), and a terminal's
    /// words laid over its upper left, 20 and 22 points in.
    static func paneAndWords() -> (PhotonzDocument, Layer, Layer) {
        let solid = SolidPrimitive(kind: .box, colorHex: "#D6E6EE", depth: 0.05, roundness: 0.3, height: 250.0 / 300)
        var pane = Layer.model(ModelContent(asset: ModelRef(fileExtension: "usdz"), materials: solid.surfaceNames,
                                            primitive: solid),
                               poster: ImageRef(pixelSize: CGSize(width: 10, height: 10)),
                               name: "Pane", frame: CGRect(x: 100, y: 400, width: 300, height: 250))
        pane.turn3D = LayerTurn3D(rotationX: 0, rotationY: 0, depth: 60)
        let words = Layer(name: "Terminal", content: .text(TextContent(string: "$ npm run dev")),
                          frame: CGRect(x: 120, y: 422, width: 150, height: 60))
        return (PhotonzDocument(canvasSize: CGSize(width: 1920, height: 1080), layers: [pane, words]), pane, words)
    }

    @Test("A box has six faces by name; other solids have none")
    func boxFaces() {
        let box = SolidPrimitive(kind: .box)
        #expect(box.faces == [.front, .back, .left, .right, .top, .bottom])
        #expect(box.faces.map(\.title) == ["Front", "Back", "Left", "Right", "Top", "Bottom"])
        #expect(SolidPrimitive(kind: .sphere).faces.isEmpty)
        #expect(SolidPrimitive(kind: .cloth).faces.isEmpty)
        #expect(SolidFace(title: "front") == .front && SolidFace(title: "Top") == .top)
        #expect(SolidFace(title: "Lid") == nil)
        let model = ModelContent(asset: ModelRef(fileExtension: "usdz"), materials: box.surfaceNames, primitive: box)
        #expect(model.faceNames == ["Front", "Back", "Left", "Right", "Top", "Bottom"])
        #expect(model.showSurfaces == model.materials + model.faceNames)
    }

    @Test("Each face's picture runs left to right and top to bottom as it is seen from outside")
    func facesSeenFromOutside() {
        let e = SIMD3<Double>(2, 1, 0.5)
        func near(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Bool {
            abs(a.x - b.x) < 1e-9 && abs(a.y - b.y) < 1e-9 && abs(a.z - b.z) < 1e-9
        }
        for face in SolidFace.allCases {
            let tl = face.point(s: 0, t: 0, extent: e), tr = face.point(s: 1, t: 0, extent: e)
            let bl = face.point(s: 0, t: 1, extent: e)
            // On the face's own plane, half the extent out along its normal.
            let mid = face.point(s: 0.5, t: 0.5, extent: e)
            #expect(near(mid, face.normal * (e / 2)), "\(face) centre")
            // Right cross down points out of the solid: the picture is not mirrored.
            let right = tr - tl, down = bl - tl
            let out = SIMD3(right.y * down.z - right.z * down.y, right.z * down.x - right.x * down.z,
                            right.x * down.y - right.y * down.x)
            // y up in the solid's space, so right x down points INTO it; out is its opposite.
            #expect((-out * face.normal).sum() > 0, "\(face) is seen from outside")
        }
        // The front's top left is the solid's top left as the camera sees it.
        #expect(near(SolidFace.front.point(s: 0, t: 0, extent: e), SIMD3(-1, 0.5, 0.25)))
        // The top's far edge is its top: seen from above with the front toward you.
        #expect(near(SolidFace.top.point(s: 0, t: 0, extent: e), SIMD3(-1, 0.5, -0.25)))
    }

    @Test("A face's size in points follows the solid's box and depth")
    func faceSizes() {
        let w = 300.0, h = 250.0, d = 15.0
        #expect(SolidFace.front.size(width: w, height: h, depth: d) == CGSize(width: 300, height: 250))
        #expect(SolidFace.back.size(width: w, height: h, depth: d) == CGSize(width: 300, height: 250))
        #expect(SolidFace.left.size(width: w, height: h, depth: d) == CGSize(width: 15, height: 250))
        #expect(SolidFace.top.size(width: w, height: h, depth: d) == CGSize(width: 300, height: 15))
    }

    @Test("set_model shows words on a box's front where they sat, and draws them only there")
    func wordsOnTheFront() throws {
        var (doc, pane, words) = Self.paneAndWords()
        _ = try doc.agentSetModel(AgentModelScreenCall(layer: pane.id.uuidString, surface: "Front",
                                                       show: words.id.uuidString)).get()
        let model = try #require(doc.layer(id: pane.id)?.model)
        #expect(model.screen(for: "Front") == words.id)
        let area = try #require(model.screens?.first?.area)
        #expect(abs(area.minX - 20.0 / 300) < 1e-9 && abs(area.minY - 22.0 / 250) < 1e-9)
        #expect(abs(area.width - 150.0 / 300) < 1e-9 && abs(area.height - 60.0 / 250) < 1e-9)
        #expect(doc.layer(id: words.id)?.isVisible == false, "the words are drawn on the face, not beside it")

        let read = AgentDocumentRead.make(doc, context: Self.context)
        let said = try #require(read.layers.first { $0.id == pane.id.uuidString }?.model)
        #expect(said.faces == ["Front", "Back", "Left", "Right", "Top", "Bottom"])
        #expect(said.screens == [AgentDocumentRead.ModelScreenRead(surface: "Front", shows: words.id.uuidString)])

        // Taken off, the words stand on their own again.
        _ = try doc.agentSetModel(AgentModelScreenCall(layer: pane.id.uuidString, surface: "Front", show: nil)).get()
        #expect(doc.layer(id: pane.id)?.model?.screens == nil)
        #expect(doc.layer(id: words.id)?.isVisible == true)
    }

    @Test("The back mirrors where the words sat; a side fits them in its middle")
    func otherFaces() throws {
        var (doc, pane, words) = Self.paneAndWords()
        _ = try doc.agentSetModel(AgentModelScreenCall(layer: pane.id.uuidString, surface: "Back",
                                                       show: words.id.uuidString)).get()
        var area = try #require(doc.layer(id: pane.id)?.model?.screens?.first?.area)
        #expect(abs(area.minX - (1 - 170.0 / 300)) < 1e-9, "seen from behind, the left is the solid's right")
        _ = try doc.agentSetModel(AgentModelScreenCall(layer: pane.id.uuidString, surface: "Top",
                                                       show: words.id.uuidString)).get()
        let model = try #require(doc.layer(id: pane.id)?.model)
        #expect(model.screen(for: "Back") == nil, "one layer shows on one face of a solid")
        area = try #require(model.screens?.first { $0.material == "Top" }?.area)
        // Kept its own shape (150 by 60) on a face 300 by 15: as wide as fits.
        let face = CGSize(width: 300, height: 15)
        #expect(abs(area.width * face.width / (area.height * face.height) - 2.5) < 1e-6)
        #expect(abs(area.midX - 0.5) < 1e-9 && abs(area.midY - 0.5) < 1e-9)
        #expect(area.width <= 1 && area.height <= 1)
    }

    @Test("set_model refuses a face a solid has not got, and a layer that cannot go on one")
    func refusals() throws {
        var (doc, pane, words) = Self.paneAndWords()
        guard case .failure(let wrong) = doc.agentSetModel(AgentModelScreenCall(
            layer: pane.id.uuidString, surface: "Lid", show: words.id.uuidString))
        else { Issue.record("a face it has not got was taken"); return }
        #expect(wrong.message.contains("Front") && wrong.message.contains("Box"), "names its surfaces and faces")
        guard case .failure = doc.agentSetModel(AgentModelScreenCall(layer: pane.id.uuidString, surface: "Front",
                                                                      show: pane.id.uuidString))
        else { Issue.record("a solid shown on itself was taken"); return }
        // A model's own surfaces still take only a picture or a clip.
        guard case .failure = doc.agentSetModel(AgentModelScreenCall(layer: pane.id.uuidString, surface: "Box",
                                                                      show: words.id.uuidString))
        else { Issue.record("words on a surface that is not a face were taken"); return }
    }

    @Test("A face's screen survives the solid being remade as another box, and goes with a sphere")
    func remakeKeepsFaces() throws {
        var (doc, pane, words) = Self.paneAndWords()
        _ = try doc.agentSetModel(AgentModelScreenCall(layer: pane.id.uuidString, surface: "Front",
                                                       show: words.id.uuidString)).get()
        var model = try #require(doc.layer(id: pane.id)?.model)
        let deeper = SolidPrimitive(kind: .box, depth: 0.2)
        model.keepScreens(for: deeper, materials: deeper.surfaceNames)
        #expect(model.screen(for: "Front") == words.id)
        let ball = SolidPrimitive(kind: .sphere)
        model.keepScreens(for: ball, materials: ball.surfaceNames)
        #expect(model.screens == nil)
    }

    @Test("A face's screen reads and writes with its place, and an older one without")
    func codable() throws {
        let id = UUID()
        let screen = ModelScreen(material: "Front", source: id, area: CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.25))
        let back = try JSONDecoder().decode(ModelScreen.self, from: JSONEncoder().encode(screen))
        #expect(back == screen)
        let old = try JSONDecoder().decode(ModelScreen.self, from: Data(#"{"material":"Screen","source":"\#(id.uuidString)"}"#.utf8))
        #expect(old.area == nil && old.source == id)
    }

    /// A screenshot added to a video fills the canvas; shown on a small
    /// pane's front it overhung the pane on every side, so the window it
    /// drew hung through the floor (Lamplighter pass 7, 2026-12-12).
    @Test("A picture bigger than the face is fitted onto it whole, never past its edges")
    func biggerThanTheFaceIsFitted() throws {
        var (doc, pane, _) = Self.paneAndWords()
        let shot = Layer(name: "Shot", content: .text(TextContent(string: "window")),
                         frame: CGRect(x: 0, y: 4, width: 1920, height: 1048))
        doc.layers.append(shot)
        _ = try doc.agentSetModel(AgentModelScreenCall(layer: pane.id.uuidString, surface: "Front",
                                                       show: shot.id.uuidString)).get()
        let area = try #require(doc.layer(id: pane.id)?.model?.screens?.first?.area)
        #expect(area.minX >= -1e-9 && area.minY >= -1e-9 && area.maxX <= 1 + 1e-9 && area.maxY <= 1 + 1e-9,
                "\(area) stays on the face")
        // Its own shape kept, in points on a 300 by 250 face, as big as fits.
        #expect(abs(area.width * 300 / (area.height * 250) - 1920.0 / 1048) < 1e-6)
        #expect(abs(area.width - 1) < 1e-9 || abs(area.height - 1) < 1e-9)
    }

    @Test("Words hanging a little past an edge slide onto the face at their own size")
    func overhangingWordsSlideOn() {
        let kept = SolidFace.keptOnFace(CGRect(x: 0.8, y: -0.1, width: 0.4, height: 0.2))
        #expect(abs(kept.width - 0.4) < 1e-9 && abs(kept.height - 0.2) < 1e-9)
        #expect(abs(kept.maxX - 1) < 1e-9 && abs(kept.minY) < 1e-9)
        // Already on the face: left exactly where it is.
        let inside = CGRect(x: 0.1, y: 0.2, width: 0.5, height: 0.25)
        #expect(SolidFace.keptOnFace(inside) == inside)
        // An older document's overhanging place is fitted as it is read.
        let big = SolidFace.keptOnFace(CGRect(x: -0.55, y: -0.76, width: 2.1, height: 2.1))
        #expect(abs(big.minX) < 1e-9 && abs(big.minY) < 1e-9 && abs(big.width - 1) < 1e-9 && abs(big.height - 1) < 1e-9)
    }
}
