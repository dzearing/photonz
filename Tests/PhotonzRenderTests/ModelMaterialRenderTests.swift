import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// A model file wearing a real material (`ModelWorn`): under a real light
/// its surfaces carry the material's layers in full; without one, the
/// model's own picture takes the material's colour, polish and metal, and
/// gives the file's own look back when it is taken off
/// (`natural-materials-glass-metal-plastic-wood-velve`).
@Suite("Model materials, rendered", .serialized, .filmFrameLight)
struct ModelMaterialRenderTests {

    static func worn(_ layer: Layer, _ material: NaturalMaterial?, on surface: String? = nil) -> Layer {
        var copy = layer
        copy.model?.wear(material, on: surface)
        return copy
    }

    @Test func aWornModelCarriesTheMaterialsLayersUnderARealLight() throws {
        let store = ImageStore()
        let document = try RealLightSolidDocumentTests.ball(store: store)
        let renderer = DocumentRenderer(forStills: true)
        let plain = try #require(document.layers.first { $0.isModel })
        let before = try #require(renderer.litMesh(for: plain, in: document, store: store))
        #expect(before.surfaces.allSatisfy { $0.layers == nil && $0.metalness < 0.5 })

        let gold = Self.worn(plain, .gold)
        let after = try #require(renderer.litMesh(for: gold, in: document, store: store))
        let body = try #require(after.surfaces.first)
        #expect(body.layers != nil, "gold's layers (its measured n and k)")
        #expect(body.metalness > 0.9)
        #expect(body.color.x > body.color.z * 1.5, "gold keeps its own colour over the file's white")

        // One surface by name over the whole model's.
        let ceramicBody = Self.worn(gold, .ceramic, on: "Body")
        let dressed = try #require(renderer.litMesh(for: ceramicBody, in: document, store: store))
        #expect(dressed.surfaces.first?.metalness ?? 1 < 0.1, "the Body's own material wins")
    }

    @Test func aGoldModelIsGoldInTheRealLightPicture() throws {
        let store = ImageStore()
        var document = try RealLightSolidDocumentTests.ball(store: store)
        func shot(_ d: PhotonzDocument) throws -> NaturalMaterialRenderTests.Shot {
            NaturalMaterialRenderTests.Shot(try #require(DocumentRenderer(forStills: true).render(d, store: store)))
        }
        let plainShot = try shot(document)
        let index = try #require(document.layers.firstIndex { $0.isModel })
        document.layers[index] = Self.worn(document.layers[index], .gold)
        let goldShot = try shot(document)
        let box = RealLightSolidDocumentTests.box
        func warmth(_ shot: NaturalMaterialRenderTests.Shot) -> Double {
            // Red over blue across the ball's middle third.
            var red = 0.0, blue = 0.0
            for y in stride(from: Int(box.minY + box.height / 3), to: Int(box.maxY - box.height / 3), by: 2) {
                for x in stride(from: Int(box.minX + box.width / 3), to: Int(box.maxX - box.width / 3), by: 2) {
                    let c = shot.at(x, y)
                    red += Double(c.x)
                    blue += Double(c.z)
                }
            }
            return red / max(blue, 1e-6)
        }
        let plain = warmth(plainShot), golden = warmth(goldShot)
        #expect(golden > plain * 1.4, "gold \(golden) against the white file \(plain)")
    }

    @Test func theUnlitPictureWearsItAndGivesItBack() throws {
        let data = try ModelRenderTests.fixture()
        let store = ImageStore()
        var (doc, layer) = ModelRenderTests.document(data: data, store: store)
        func bodyColour() throws -> (r: Int, g: Int, b: Int) {
            let px = try ModelRenderTests.draw(doc, store)
            // A strip of the Body above its Screen.
            var r = 0, g = 0, b = 0, n = 0
            for x in 250..<350 {
                for y in 120..<124 where px.alpha(x, y) > 200 {
                    let i = (y * px.width + x) * 4
                    r += Int(px.data[i]); g += Int(px.data[i + 1]); b += Int(px.data[i + 2]); n += 1
                }
            }
            try #require(n > 0)
            return (r / n, g / n, b / n)
        }
        let plain = try bodyColour()
        #expect(abs(plain.r - plain.b) < 12, "the file's grey body \(plain)")
        doc.layers[0] = Self.worn(layer, .copper)
        let copper = try bodyColour()
        #expect(copper.r > copper.b + 25, "copper is warm \(copper)")
        layer = doc.layers[0]
        doc.layers[0] = Self.worn(layer, nil)
        let back = try bodyColour()
        #expect(abs(back.r - plain.r) <= 3 && abs(back.g - plain.g) <= 3 && abs(back.b - plain.b) <= 3,
                "taken off, the file's own look \(back) against \(plain)")
    }
}
