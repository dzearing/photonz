import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// Words and shapes extruded into a solid
/// (`3d-models-as-layers-a-real-object-in-the-scene-l`, pass 2): the layer
/// keeps its own content, editable, and carries how deep, how bevelled and
/// what finish; the model renderer draws it.
@Suite("Extruded layers")
struct LayerExtrusionTests {

    private func words(frame: CGRect = CGRect(x: 100, y: 200, width: 800, height: 160)) -> Layer {
        Layer(name: "Headline", content: .text(TextContent(string: "Launch")), frame: frame)
    }

    @Test("An extruded layer reads back as it was, and a flat one writes no extrusion")
    func roundTrip() throws {
        var layer = words()
        layer.extrusion = Extrusion(depth: 60, bevel: 6, finish: .metal)
        let back = try JSONDecoder().decode(Layer.self, from: JSONEncoder().encode(layer))
        #expect(back == layer)
        #expect(back.isSolid)
        let json = try #require(String(data: JSONEncoder().encode(words()), encoding: .utf8))
        #expect(!json.contains("extrusion"))
        #expect(!words().isSolid)
    }

    @Test("Depth is at least a point, and a bevel never eats more than half the depth")
    func clamps() {
        #expect(Extrusion(depth: 0, bevel: 0, finish: .matte).depth == 1)
        #expect(Extrusion(depth: -40, bevel: 0, finish: .matte).depth == 1)
        #expect(Extrusion(depth: 20, bevel: 30, finish: .matte).bevel == 10)
        #expect(Extrusion(depth: 20, bevel: -3, finish: .matte).bevel == 0)
        #expect(Extrusion(depth: 1e9, bevel: 0, finish: .matte).depth == Extrusion.deepest)
    }

    @Test("A new extrusion is a satin slab with a thin chamfer, sized by the shape's shorter side")
    func standardSize() {
        let shape = Extrusion.standard(for: CGSize(width: 800, height: 160))
        #expect(shape.depth == 25.5)
        #expect(shape.bevel == 4.75)
        #expect(shape.finish == .satin && shape.edge == .chamfer)
        let tiny = Extrusion.standard(for: CGSize(width: 10, height: 4))
        #expect(tiny.depth >= 1 && tiny.bevel >= 0.25)
    }

    @Test("Words are sized by their letters, not their box: a cap height of about 0.72 of the size")
    func wordsSizedByLetters() {
        var text = TextContent(string: "Launch", fontSize: 200)
        text.weight = .bold
        let layer = Layer(name: "Headline", content: .text(text), frame: CGRect(x: 0, y: 0, width: 1400, height: 600))
        #expect(abs(layer.extrusionLetterHeight - 144) < 1e-9)
        let look = Extrusion.standard(for: layer)
        #expect(look == Extrusion.look(.satin, letterHeight: 144))
        #expect(look.depth == 23 && look.bevel == 4.25)
    }

    @Test("Each look is a slab with a thin edge: depth at most a quarter, chamfer 1.5 to 5 percent of the letters")
    func looksAreRestrained() {
        for finish in ExtrusionFinish.allCases {
            let look = Extrusion.look(finish, letterHeight: 200)
            #expect(look.depth / 200 <= 0.25, "\(finish) depth \(look.depth)")
            #expect(look.bevel / 200 >= 0.015 && look.bevel / 200 <= 0.05, "\(finish) bevel \(look.bevel)")
            #expect(look.edge == .chamfer && look.finish == finish)
        }
        #expect(ExtrusionFinish.looks == [.satin, .brushed, .glass, .graphite])
        #expect(!ExtrusionFinish.looks.contains(.gloss))
    }

    @Test("A solid saved before edges were a choice reads back round, as it was drawn; a new one writes its edge")
    func oldSolidsStayRound() throws {
        let old = #"{"depth": 60, "bevel": 6, "finish": "gloss"}"#
        let read = try JSONDecoder().decode(Extrusion.self, from: Data(old.utf8))
        #expect(read == Extrusion(depth: 60, bevel: 6, finish: .gloss, edge: .round))
        let fresh = Extrusion(depth: 20, bevel: 1, finish: .glass)
        #expect(fresh.edge == .chamfer)
        #expect(try JSONDecoder().decode(Extrusion.self, from: JSONEncoder().encode(fresh)) == fresh)
    }

    @Test("Words, shapes, paths and still pictures extrude; clips, models, groups and sound do not")
    func whatExtrudes() {
        #expect(words().canExtrude)
        let shape = Layer(name: "Star", content: .annotation(AnnotationContent(shape: .ellipse)),
                          frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        #expect(shape.canExtrude)
        let picture = Layer(name: "Logo", content: .image(ImageRef(pixelSize: CGSize(width: 10, height: 10))),
                            frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        #expect(picture.canExtrude)
        var clip = picture
        clip.movie = MovieRef(pixelSize: CGSize(width: 10, height: 10), durationMS: 1000)
        #expect(!clip.canExtrude)
        let model = Layer.model(ModelContent(asset: ModelRef(fileExtension: "usdz")),
                                poster: ImageRef(pixelSize: CGSize(width: 10, height: 10)), name: "M",
                                frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        #expect(!model.canExtrude)
        // An extrusion left on something that cannot carry one is not a solid.
        var stray = clip
        stray.extrusion = Extrusion(depth: 10, bevel: 0, finish: .matte)
        #expect(!stray.isSolid)
    }

    @Test("A solid turns inside its own picture: its card only moves in depth, like a model")
    func turnsInsideItsPicture() {
        var layer = words()
        layer.turn3D = LayerTurn3D(rotationX: 10, rotationY: -25, depth: 120)
        let flatCard = layer.spaceAffine()
        layer.extrusion = Extrusion(depth: 50, bevel: 4, finish: .gloss)
        let solidCard = layer.spaceAffine()
        var depthOnly = words()
        depthOnly.turn3D = LayerTurn3D(depth: 120)
        #expect(solidCard == depthOnly.spaceAffine())
        #expect(flatCard != solidCard)
        #expect(layer.modelPose == ModelPose(rotationX: 10, rotationY: -25))
        #expect(layer.contentOutset == layer.modelRoom)
    }

    @Test("Extruding from the document turns a square-on layer a little, so it reads as a solid, and lights the scene")
    func extrudingFromTheDocument() throws {
        var document = PhotonzDocument(canvasSize: CGSize(width: 1920, height: 1080), layers: [words()])
        let id = document.layers[0].id
        #expect(document.light == nil)
        let ok1 = document.extrude(id, Extrusion.standard(for: CGSize(width: 800, height: 160))); #expect(ok1)
        let layer = try #require(document.layer(id: id))
        #expect(layer.isSolid)
        #expect(layer.turn3D?.rotationX == Extrusion.standardTip)
        #expect(layer.turn3D?.rotationY == Extrusion.standardSwing)
        #expect(document.light != nil)

        // A layer already turned keeps its own turn.
        var turned = PhotonzDocument(canvasSize: CGSize(width: 1920, height: 1080), layers: [words()])
        turned.updateLayer(id: turned.layers[0].id) { $0.turn3D = LayerTurn3D(rotationY: 40) }
        let ok2 = turned.extrude(turned.layers[0].id, Extrusion(depth: 20, bevel: 2, finish: .matte)); #expect(ok2)
        #expect(turned.layers[0].turn3D?.rotationY == 40)
        #expect(turned.layers[0].turn3D?.rotationX == 0)

        // Nil makes it flat again and leaves the turn where it was.
        let ok3 = document.extrude(id, nil); #expect(ok3)
        #expect(document.layer(id: id)?.extrusion == nil)
        #expect(document.layer(id: id)?.turn3D?.rotationY == Extrusion.standardSwing)
    }

    @Test("A clip cannot be extruded from the document")
    func refusesAClip() {
        var clip = Layer(name: "Clip", content: .image(ImageRef(pixelSize: CGSize(width: 10, height: 10))),
                         frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        clip.movie = MovieRef(pixelSize: CGSize(width: 10, height: 10), durationMS: 1000)
        var document = PhotonzDocument(canvasSize: CGSize(width: 100, height: 100), layers: [clip])
        let ok4 = document.extrude(clip.id, Extrusion(depth: 4, bevel: 0, finish: .matte)); #expect(!ok4)
        #expect(document.layers[0].extrusion == nil)
    }

    @Test("A duplicate of a solid is a solid")
    func duplicateKeepsIt() {
        var layer = words()
        layer.extrusion = Extrusion(depth: 30, bevel: 3, finish: .metal)
        #expect(layer.duplicated().extrusion == layer.extrusion)
    }

    // MARK: Room to turn in

    @Test("A square-on solid seen straight on needs no room past its box")
    func noRoomSquareOn() {
        let box = CGRect(x: 100, y: 200, width: 800, height: 160)
        let view = ModelView(projection: Projection3D(camera: nil, canvas: CGSize(width: 1920, height: 1080)), depth: 0)
        let room = Extrusion.room(box: box, depth: 0, pose: ModelPose(), view: view)
        #expect(room <= Extrusion.roomMargin + 1e-6)
    }

    @Test("A turned headline gets room for every corner of its block, and less than half its width")
    func roomForEveryCorner() {
        let box = CGRect(x: 560, y: 460, width: 800, height: 160)
        let view = ModelView(projection: Projection3D(camera: nil, canvas: CGSize(width: 1920, height: 1080)), depth: 0)
        let pose = ModelPose(rotationX: 15, rotationY: -35)
        let depth = 60.0
        let room = Extrusion.room(box: box, depth: depth, pose: pose, view: view)
        let region = box.insetBy(dx: -room, dy: -room)
        for corner in Extrusion.corners(box: box, depth: depth, pose: pose) {
            let seen = try? #require(view.projectOntoPlane(corner))
            #expect(seen.map { region.insetBy(dx: -0.5, dy: -0.5).contains($0) } == true)
        }
        #expect(room < box.width / 2)
    }

    @Test("A turn of nothing leaves the block's corners where the box is")
    func cornersAtRest() {
        let box = CGRect(x: 0, y: 0, width: 100, height: 40)
        let corners = Extrusion.corners(box: box, depth: 10, pose: ModelPose())
        #expect(corners.count == 8)
        #expect(Set(corners.map { $0.z }) == [-5, 5])
        #expect(corners.allSatisfy { box.insetBy(dx: -1e-9, dy: -1e-9).contains(CGPoint(x: $0.x, y: $0.y)) })
    }

    @Test("Swinging the right side away moves it back, as a turned card does")
    func swingSense() {
        let box = CGRect(x: -50, y: -20, width: 100, height: 40)
        let corners = Extrusion.corners(box: box, depth: 0, pose: ModelPose(rotationY: 30))
        let right = corners.filter { $0.x > 0 }
        #expect(right.allSatisfy { $0.z < 0 })
        let tipped = Extrusion.corners(box: box, depth: 0, pose: ModelPose(rotationX: 30))
        #expect(tipped.filter { $0.y < 0 }.allSatisfy { $0.z < 0 })
    }
}
