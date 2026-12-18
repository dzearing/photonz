import CoreGraphics
import Foundation
import PhotonzCore
@testable import PhotonzRender
import SceneKit
import Testing

@Suite("A modelled solid with nothing left in it")
struct EmptyModelTests {

    @Test("It is kept as a file that reads back and draws nothing")
    func readsBackEmpty() throws {
        #expect(PrimitiveModel.make(ModelerBody(), colorHex: "#D9D6D0") == nil)
        let made = try #require(PrimitiveModel.empty())
        #expect(made.materials.isEmpty)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).scn")
        defer { try? FileManager.default.removeItem(at: file) }
        try made.data.write(to: file)
        let scene = try SCNScene(url: file)
        #expect(scene.rootNode.childNodes.allSatisfy { $0.geometry == nil })
    }

    /// The first lines on a new model, and what a deleted face leaves: until
    /// 2026-12-18 they were kept and could be picked, and nothing drew them.
    @Test("A model of lines alone draws its lines")
    func linesAloneAreDrawn() throws {
        var body = ModelerBody()
        try body.run([.lines([Vec3(-2, 0, -1), Vec3(2, 0, -1), Vec3(2, 0, 1)], on: .ground)])
        for display in ModelerDisplay.allCases {
            let look = ModelerViewport.Look(display: display, showsEdges: true, colourHex: "#D9D6D0", lit: [],
                                            dress: ModelerViewport.Dress(), dark: true, scale: 2)
            let made = ModelerViewport.model(ModelerViewport.Shape(body), look: look)
            #expect(made.loose != nil, "\(display)")
            #expect(made.faces == nil)
        }
    }
}
