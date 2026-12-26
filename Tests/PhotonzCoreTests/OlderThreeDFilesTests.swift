import CryptoKit
import Foundation
@testable import PhotonzCore
import Testing

/// Files made before New 3D Layer took New Prop's, New 3D Shape's and Model a
/// Solid's place (2026-12-26) open and draw as they did. The fixture was
/// written by the code as it stood the commit before: a picture holding every
/// prop, every 3D shape and a modelled solid, the solid's body, and what the
/// triangles of each came to.
@Suite("3D layers from older files")
struct OlderThreeDFilesTests {

    struct Fixture: Decodable {
        var digests: [String: String]
        var body: Data
        var document: PhotonzDocument
    }

    static func fixture() throws -> Fixture {
        try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }

    static let url = EveryCommandIsInTheMenuBarTests.root.appendingPathComponent("Tests/Fixtures/before-new-3d-layer.json")

    /// To a hundredth of a millimetre: the last bit of a sine is the Mac's own.
    static func digest(_ m: PrimitiveMesh) -> String {
        var h = SHA256()
        for p in m.positions { for v in [p.x, p.y, p.z] { withUnsafeBytes(of: Int32((v * 100_000).rounded())) { h.update(bufferPointer: $0) } } }
        for s in m.surfaces {
            h.update(data: Data(s.name.utf8))
            for i in s.indices { withUnsafeBytes(of: i) { h.update(bufferPointer: $0) } }
        }
        return h.finalize().prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    @Test("Every layer keeps its name, what it is made from and what it wears")
    func document() throws {
        let doc = try Self.fixture().document
        #expect(doc.layers.map(\.name) == PropKind.allCases.map(\.title) + SolidKind.menuKinds.map(\.layerName) + ["Modelled Solid"])
        #expect(doc.layers.compactMap { $0.model?.primitive?.kind } == SolidKind.menuKinds)
        #expect(ModelerDoor.stepsIn(model: doc.layers.last?.model))
        for (layer, kind) in zip(doc.layers, PropKind.allCases) {
            let new = kind.layer(centeredAt: CGPoint(x: 300, y: 300))
            #expect(new.content == layer.content && new.frame == layer.frame && new.style == layer.style, "\(kind)")
        }
        // Saved again, not a word of it is different.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let raw = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: Self.url)) as? [String: Any])
        let was = try JSONSerialization.data(withJSONObject: try #require(raw["document"]), options: [.sortedKeys, .withoutEscapingSlashes])
        let now = try JSONSerialization.jsonObject(with: encoder.encode(doc))
        #expect(try JSONSerialization.data(withJSONObject: now, options: [.sortedKeys, .withoutEscapingSlashes]) == was)
    }

    @Test("Every shape has the triangles it had")
    func drawnAlike() throws {
        let kept = try Self.fixture()
        for kind in SolidKind.allCases {
            #expect(Self.digest(SolidPrimitive(kind: kind).mesh(detail: .coarse)) == kept.digests["solid.\(kind.rawValue)"], "\(kind)")
        }
        let body = try #require(ModelerBody(stored: kept.body))
        #expect(body.faces.count == 9 && body.sweeps?.count == 2)
        #expect(Self.digest(body.mesh(detail: .standard)) == kept.digests["modelled"])
    }
}
