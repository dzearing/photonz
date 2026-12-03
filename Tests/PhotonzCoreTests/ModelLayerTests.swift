import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// A 3D model as a layer (`3d-models-as-layers-a-real-object-in-the-scene-l`):
/// the document holds which file and how it is set up, never a mesh; the
/// layer is placed, turned and lit by the same camera and light as every
/// other layer.
@Suite("Model layers")
struct ModelLayerTests {

    private func modelLayer(frame: CGRect = CGRect(x: 100, y: 100, width: 400, height: 300)) -> Layer {
        let asset = ModelRef(fileExtension: "usdz")
        return Layer.model(ModelContent(asset: asset, materials: ["Body", "Screen"]),
                           poster: ImageRef(pixelSize: CGSize(width: 400, height: 300)),
                           name: "Laptop", frame: frame)
    }

    @Test("A model layer reads back byte for byte, and a layer that is not one writes no model at all")
    func roundTrip() throws {
        var layer = modelLayer()
        layer.model?.screens = [ModelScreen(material: "Screen", source: UUID())]
        let data = try JSONEncoder().encode(layer)
        let back = try JSONDecoder().decode(Layer.self, from: data)
        #expect(back == layer)
        #expect(back.isModel)

        let plain = Layer(name: "Picture", content: .image(ImageRef(pixelSize: CGSize(width: 10, height: 10))),
                          frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        let json = try #require(String(data: JSONEncoder().encode(plain), encoding: .utf8))
        #expect(!json.contains("\"model\""))
        #expect(!plain.isModel)
    }

    @Test("A duplicate of a model is still the same model, with its screens")
    func duplicateKeepsTheModel() {
        var layer = modelLayer()
        layer.model?.screens = [ModelScreen(material: "Screen", source: UUID())]
        let copy = layer.duplicated()
        #expect(copy.model == layer.model)
        #expect(copy.isModel)
    }

    @Test("The file kinds a person brings: USD and OBJ open, glTF and FBX are named as needing a conversion")
    func fileKinds() {
        for kind in ["usdz", "USDZ", "usd", "usda", "usdc", "obj", "ply", "stl", "abc"] {
            #expect(ModelFileKind.opens(kind), "\(kind)")
        }
        for kind in ["glb", "gltf", "fbx"] {
            #expect(!ModelFileKind.opens(kind))
            #expect(ModelFileKind.needsConversion(kind))
        }
        #expect(!ModelFileKind.opens("png"))
        #expect(!ModelFileKind.needsConversion("png"))
        #expect(ModelFileKind.opens(url: URL(fileURLWithPath: "/tmp/Chair.USDZ")))
    }

    @Test("Screens only name surfaces the model has, one picture per surface")
    func screensNameRealSurfaces() {
        var content = ModelContent(asset: ModelRef(fileExtension: "obj"), materials: ["Body", "Screen"])
        let first = UUID(), second = UUID()
        content.setScreen(material: "Screen", source: first)
        #expect(content.screen(for: "Screen") == first)
        content.setScreen(material: "Screen", source: second)
        #expect(content.screens?.count == 1)
        #expect(content.screen(for: "Screen") == second)
        content.setScreen(material: "Nope", source: first)
        #expect(content.screens?.count == 1, "a surface the model does not have is refused")
        content.setScreen(material: "Screen", source: nil)
        #expect(content.screens == nil, "taking the last one off writes nothing")
    }

    @Test("A model is turned inside its own picture: its card moves in depth but never warps")
    func turnIsTheModelsNotTheCards() throws {
        var layer = modelLayer()
        layer.turn3D = LayerTurn3D(rotationX: 20, rotationY: 35, depth: 120)
        #expect(layer.isTurnedInSpace)
        let move = try #require(layer.spaceAffine())
        // Depth only: every corner of the box moves straight toward the viewer.
        #expect(move.m == .identity)
        #expect(abs(move.t.z - 120) < 1e-9)
        #expect(abs(move.t.x) < 1e-9 && abs(move.t.y) < 1e-9)
        let pose = layer.modelPose
        #expect(pose.rotationX == 20)
        #expect(pose.rotationY == 35)

        // A model only swung, at no depth, sits flat on the canvas.
        var swung = modelLayer()
        swung.turn3D = LayerTurn3D(rotationY: 40)
        let flatMove = try #require(swung.spaceAffine())
        #expect(flatMove == .identity)
    }

    @Test("The model is seen from the one camera: a point on the box's plane lands where the camera puts it")
    func viewMatchesTheCamera() throws {
        let canvas = CGSize(width: 1920, height: 1080)
        let camera = SceneCamera(perspective: 45, depth: 80, x: 60, y: -30)
        let projection = Projection3D(camera: camera, canvas: canvas)
        let depth = 150.0
        let view = ModelView(projection: projection, depth: depth)
        // A point standing 90 pt in front of the model's plane, off to one side.
        let q = Point3D(x: 1400, y: 300, z: 90)
        let truth = try #require(projection.project(Point3D(x: q.x, y: q.y, z: q.z + depth)))
        // The model's picture: q seen from the model view's eye, onto the plane
        // the box lies in, then that card carried to its depth by the camera.
        let onPlane = try #require(view.projectOntoPlane(q))
        let card = try #require(projection.project(Point3D(x: Double(onPlane.x), y: Double(onPlane.y), z: depth)))
        #expect(abs(card.x - truth.x) < 1e-6)
        #expect(abs(card.y - truth.y) < 1e-6)
        // A point ON the plane is its own picture.
        let flat = try #require(view.projectOntoPlane(Point3D(x: 500, y: 600, z: 0)))
        #expect(abs(flat.x - 500) < 1e-9 && abs(flat.y - 600) < 1e-9)
    }

    @Test("The frustum for a region is the region at the near plane, seen from the eye, y up")
    func frustumCoversTheRegion() throws {
        let projection = Projection3D(camera: .default, canvas: CGSize(width: 1000, height: 800))
        let view = ModelView(projection: projection, depth: 0)
        let region = CGRect(x: 100, y: 200, width: 300, height: 100)
        let f = try #require(view.frustum(region: region, near: 10))
        let distance = try #require(view.eyeDistance)
        #expect(abs(f.left - (100 - 500) * 10 / distance) < 1e-9)
        #expect(abs(f.right - (400 - 500) * 10 / distance) < 1e-9)
        // y down in the document, up in the frustum.
        #expect(abs(f.top - (400 - 200) * 10 / distance) < 1e-9)
        #expect(abs(f.bottom - (400 - 300) * 10 / distance) < 1e-9)
        #expect(f.top > f.bottom)
    }

    @Test("With no perspective the model is drawn straight on, with no frustum")
    func noPerspectiveIsOrthographic() {
        let projection = Projection3D(camera: SceneCamera(perspective: 0), canvas: CGSize(width: 1000, height: 800))
        let view = ModelView(projection: projection, depth: 50)
        #expect(view.eyeDistance == nil)
        #expect(view.frustum(region: CGRect(x: 0, y: 0, width: 10, height: 10), near: 1) == nil)
        #expect(view.projectOntoPlane(Point3D(x: 30, y: 40, z: 200)) == CGPoint(x: 30, y: 40))
    }

    @Test("The light a model is lit by points where the scene light stands: 120 degrees is up and to the left, toward the viewer")
    func lightDirection() {
        let toward = SceneLight(angle: 120, altitude: 60).towardLight
        #expect(toward.x < 0, "left")
        #expect(toward.y < 0, "up, in a y-down document")
        #expect(toward.z > 0, "in front of the picture")
        let length = (toward.x * toward.x + toward.y * toward.y + toward.z * toward.z).squareRoot()
        #expect(abs(length - 1) < 1e-9)
        let overhead = SceneLight(angle: 0, altitude: 90).towardLight
        #expect(abs(overhead.z - 1) < 1e-9)
    }

    @Test("The model's own room round its box: half its longer side each way, so a turned model is not cut off")
    func roomRoundTheBox() {
        let layer = modelLayer(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        #expect(layer.modelRoom == 200)
    }
}

@Suite("Model screens play")
struct ModelScreenPlaysTests {

    @Test("A clip shown on a model's screen plays there even with its own layer hidden")
    func hiddenClipStillPlaysOnTheScreen() throws {
        let movie = MovieRef(pixelSize: CGSize(width: 1280, height: 800), durationMS: 8000)
        var clip = PhotonzDocument.recording(movie, name: "Recording").layers[0]
        clip.isVisible = false
        var model = Layer.model(ModelContent(asset: ModelRef(fileExtension: "usdz"), materials: ["Screen"]),
                                poster: ImageRef(pixelSize: CGSize(width: 10, height: 10)),
                                name: "Laptop", frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        model.time = clip.time
        model.model?.setScreen(material: "Screen", source: clip.id)
        var doc = PhotonzDocument(canvasSize: movie.pixelSize, layers: [clip, model])
        doc.durationMS = 8000
        let early = try #require(doc.drawn(atTimeMS: 500).layer(id: clip.id))
        let late = try #require(doc.drawn(atTimeMS: 6000).layer(id: clip.id))
        #expect(!late.isVisible, "still hidden: it is drawn only on the screen")
        #expect(early.content != late.content, "the screen shows the frame the moment lands on")
        #expect(doc.movieFrames(atTimeMS: 6000).contains { $0.layerID == clip.id && $0.sourceMS > 5000 },
                "and its frame is fetched")
        #expect(doc.movieFramesSeen(atTimeMS: 6000).contains { $0.layerID == clip.id }, "while playing too")

        // A hidden clip nothing shows stays as it was: not worth a frame.
        doc.layers[1].model?.screens = nil
        let unshown = try #require(doc.drawn(atTimeMS: 6000).layer(id: clip.id))
        #expect(unshown.content == clip.content)
    }
}
