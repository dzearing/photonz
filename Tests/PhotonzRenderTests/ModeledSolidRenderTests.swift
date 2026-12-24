import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// A solid drawn and push-pulled (`ModelerBody`) as a model layer: its file
/// names one surface per face, it stands in a lit room as a real solid, and
/// its exact body is saved and opened with the document.
@Suite("Modelled solids on a layer", .serialized, .filmFrameLight)
struct ModeledSolidRenderTests {

    /// A 4 by 3 block 2.5 high with a round hole pushed 1 into its top.
    static func block() throws -> ModelerBody {
        var body = ModelerBody()
        try body.run([
            .draw(.rectangle(center: Vec3(2, 0, 1.5), width: 4, height: 3), on: nil),
            .pushPull(.last, by: 2.5, newFace: false),
            .draw(.circle(center: Vec3(2, 2.5, 1.5), radius: 0.5), on: .last),
            .pushPull(.last, by: -1, newFace: false),
        ])
        return body
    }

    static func layer(_ body: ModelerBody, colour: String, frame: CGRect, store: ImageStore) throws -> Layer {
        let made = try #require(PrimitiveModel.make(body, colorHex: colour))
        let asset = ModelRef(fileExtension: made.fileExtension)
        store.register(model: made.data, as: asset)
        let bodyRef = ModelRef(fileExtension: ModeledSolid.fileExtension)
        store.register(model: body.stored(), as: bodyRef)
        let poster = store.register(ModelRenderTests.solid(Int(frame.width), Int(frame.height), red: 0.5, green: 0.5,
                                                           blue: 0.5))
        var content = ModelContent(asset: asset, materials: made.materials)
        content.modeled = ModeledSolid(body: bodyRef, colorHex: colour)
        return Layer.model(content, poster: poster, name: "Block", frame: frame)
    }

    @Test("Its file names one surface per face, round side and all")
    func itsFileNamesEveryFace() throws {
        let body = try Self.block()
        let made = try #require(PrimitiveModel.make(body, colorHex: "#2050C0"))
        #expect(Set(made.materials) == Set(body.faces.keys.map { "Face\($0)" }))
        let mesh = try #require(LitMesh.make(modelData: made.data, fileExtension: made.fileExtension))
        #expect(Set(mesh.surfaceNames.compactMap { $0 }) == Set(made.materials))
        #expect(abs(made.aspect - 4 / 2.5) < 0.01)
        // Its colour comes back at its own strength: #C23A2B is 0.54 red in
        // linear light.
        let red = try #require(PrimitiveModel.make(body, colorHex: "#C23A2B"))
        let redMesh = try #require(LitMesh.make(modelData: red.data, fileExtension: red.fileExtension))
        let c = try #require(redMesh.surfaces.first?.color)
        #expect(abs(c.x - 0.54) < 0.06)
        #expect(c.y < 0.08)
    }

    /// The six faces of a solid box made from numbers keep their names
    /// through its file too, so each can be dressed on its own.
    @Test("A box's six faces keep their names through its file")
    func aBoxKeepsItsFaceNames() throws {
        let made = try #require(PrimitiveModel.make(SolidPrimitive(kind: .box)))
        let mesh = try #require(LitMesh.make(modelData: made.data, fileExtension: made.fileExtension))
        #expect(Set(mesh.surfaceNames.compactMap { $0 }) == Set(made.materials))
    }

    @Test("It stands in a lit room as a solid of its colour")
    func itIsLit() throws {
        let store = ImageStore()
        let block = try Self.layer(Self.block(), colour: "#C23A2B", frame: CGRect(x: 440, y: 300, width: 400, height: 250),
                                   store: store)
        let document = SolidPrimitiveRenderTests.studio([block], set: "#C9C2B8", floor: "#C9C2B8")
        let renderer = DocumentRenderer(forStills: true)
        #expect(renderer.litMesh(for: block, in: document, store: store) != nil)
        let image = try #require(renderer.render(document, store: store))
        SolidPrimitiveRenderTests.write(image, "modelled-block")
        let (r, g, b) = SolidPrimitiveRenderTests.rgb(image, at: CGPoint(x: 640 / 1280.0, y: 470 / 720.0))
        #expect(r > g * 1.5 && r > b * 1.5)
        // Tipped toward the camera and swung, its round hole shows in its top.
        var turned = block
        turned.turn3D = LayerTurn3D(rotationX: -35, rotationY: 30)
        let turnedImage = try #require(renderer.render(SolidPrimitiveRenderTests.studio([turned], set: "#C9C2B8",
                                                                                        floor: "#C9C2B8"), store: store))
        SolidPrimitiveRenderTests.write(turnedImage, "modelled-block-turned")
    }

    @Test("Its exact body is saved and opened with the document")
    func itsBodyIsSaved() throws {
        let store = ImageStore()
        let body = try Self.block()
        let block = try Self.layer(body, colour: "#C23A2B", frame: CGRect(x: 10, y: 10, width: 400, height: 250),
                                   store: store)
        var document = PhotonzDocument(canvasSize: CGSize(width: 800, height: 600))
        document.addLayer(block)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("photonz-tests-\(UUID().uuidString)").appendingPathComponent("Block.photonz")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try PackageIO.write(document, store: store, to: url)
        let fresh = ImageStore()
        let loaded = try PackageIO.read(from: url, into: fresh)
        let ref = try #require(loaded.layers.last?.model?.modeled?.body)
        let back = try #require(fresh.modelData(for: ref).flatMap { ModelerBody(stored: $0) })
        #expect(back == body)
    }

    @Test("Every part's own body is saved and opened with the document, inside groups too")
    func itsPartsAreSaved() throws {
        let store = ImageStore()
        let body = try Self.block()
        var block = try Self.layer(body, colour: "#C23A2B", frame: CGRect(x: 10, y: 10, width: 400, height: 250), store: store)
        let door = ModelRef(fileExtension: ModeledSolid.fileExtension), roof = ModelRef(fileExtension: ModeledSolid.fileExtension)
        // One whose shape is already gone (a file saved before parts were
        // kept) never stops the rest being saved or opened.
        let gone = ModelRef(fileExtension: ModeledSolid.fileExtension)
        for ref in [door, roof] { store.register(model: body.stored(), as: ref) }
        block.model?.modeled?.partTree = ModelerPartTree([
            ModelerPart(group: "Body", children: [ModelerPart(name: "Door", body: door), ModelerPart(name: "Lost", body: gone)]),
            ModelerPart(name: "Roof", body: roof),
        ])
        var document = PhotonzDocument(canvasSize: CGSize(width: 800, height: 600))
        document.addLayer(block)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("photonz-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Parts.photonz")
        try PackageIO.write(document, store: store, to: url)
        let fresh = ImageStore()
        let tree = try #require(try PackageIO.read(from: url, into: fresh).layers.last?.model?.modeled?.partTree)
        for name in ["Door", "Roof"] {
            let ref = try #require(tree.node(named: name)?.body)
            let back = fresh.modelData(for: ref).flatMap { ModelerBody(stored: $0) }
            #expect((back == body) as Bool, "\(name) came back without its shape")
        }
    }
}
