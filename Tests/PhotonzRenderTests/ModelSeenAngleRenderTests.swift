import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// A model left at the angle it was seen from is drawn as it was seen, whole,
/// on the canvas and on its tile in Layers.
@Suite("Done leaves a model as it was seen, drawn", .serialized)
struct ModelSeenAngleRenderTests {

    @Test("What is drawn is the outline the modelling view had, and none of it is cut off", arguments: [
        (0.6, 0.45), (-2.4, 0.3), (1.3, -0.5),
    ])
    func drawn(_ yaw: Double, _ pitch: Double) throws {
        let store = ImageStore(), data = try SolidPlacementTests.blockData()
        var (doc, layer) = SolidPlacementTests.block(nil, scale: 1.4, centre: CGPoint(x: 250, y: 130), store: store, data: data)
        layer.model?.modeled = ModeledSolid(body: ModelRef(fileExtension: ModeledSolid.fileExtension), colorHex: ModeledSolid.defaultColor)
        let model = try #require(layer.model)
        doc.updateLayer(id: layer.id) { $0.model = model }
        ModelRenderer.shared.readOutline(of: model, store: store)
        let bounds = (Vec3(-1, -0.5, -1.8), Vec3(1, 0.5, 1.8))
        let camera = ModelerCamera(target: .zero, yaw: yaw, pitch: pitch, distance: 9)
        #expect(share(doc, layer.id, camera, bounds, store) < 0.9, "square on, it is another shape")
        doc.standAsSeen(layer.id, from: camera, bounds: bounds)
        #expect(share(doc, layer.id, camera, bounds, store) >= 0.95)

        let alpha = SolidPlacementTests.alpha(try #require(DocumentRenderer().render(doc, store: store, only: layer.id)))
        let ink = try #require(SolidPlacementTests.ink(alpha, width: 480, height: 360))
        let box = try #require(doc.drawnSolidBox(of: layer.id))
        #expect(SolidPlacementTests.gap(ink, box) <= 3, "\(ink) \(box)")

        // Its tile holds all of it, clear at every edge.
        let tile = try #require(DocumentRenderer().thumbnail(for: layer.id, in: doc, store: store, maxDimension: 96))
        let seen = SolidPlacementTests.alpha(tile)
        let held = try #require(SolidPlacementTests.ink(seen, width: tile.width, height: tile.height))
        #expect(abs(held.width / held.height - box.width / box.height) < 0.12, "\(held) \(box)")
        #expect(max(held.width / CGFloat(tile.width), held.height / CGFloat(tile.height)) > 0.8)
    }

    /// The drawn picture's ink against the camera's outline of the block,
    /// each scaled to one size about its middle: shared over covered.
    private func share(_ doc: PhotonzDocument, _ id: UUID, _ camera: ModelerCamera, _ b: (Vec3, Vec3), _ store: ImageStore) -> Double {
        guard let image = DocumentRenderer().render(doc, store: store, only: id) else { return 0 }
        let w = image.width, h = image.height, alpha = SolidPlacementTests.alpha(image)
        var ink = Set<Int>()
        for i in alpha.indices where alpha[i] > 127 { ink.insert(i) }
        let corners = [b.0.x, b.1.x].flatMap { x in [b.0.y, b.1.y].flatMap { y in [b.0.z, b.1.z].map { Vec3(x, y, $0) } } }
        let hull = SolidPlacement.hull(corners.compactMap { camera.project($0, in: CGSize(width: 480, height: 360)) })
        func holds(_ x: CGFloat, _ y: CGFloat) -> Bool { SolidPlacement.contains(CGPoint(x: x, y: y), in: hull, slop: 0) }
        var want: [CGPoint] = []
        for y in 0..<360 { for x in 0..<480 where holds(CGFloat(x) + 0.5, CGFloat(y) + 0.5) { want.append(CGPoint(x: x, y: y)) } }
        guard !ink.isEmpty, !want.isEmpty else { return 0 }
        func middle(_ p: [CGPoint]) -> CGPoint {
            CGPoint(x: p.reduce(0) { $0 + $1.x } / CGFloat(p.count), y: p.reduce(0) { $0 + $1.y } / CGFloat(p.count))
        }
        let drawn = ink.map { CGPoint(x: $0 % w, y: $0 / w) }
        let m = middle(drawn), n = middle(want), k = (CGFloat(want.count) / CGFloat(drawn.count)).squareRoot()
        var both = 0, either = 0
        for y in -h..<h { for x in -w..<w {
            let a = CGPoint(x: (CGFloat(x) / k + m.x).rounded(), y: (CGFloat(y) / k + m.y).rounded())
            let i = a.x >= 0 && a.x < CGFloat(w) && a.y >= 0 && a.y < CGFloat(h) && ink.contains(Int(a.y) * w + Int(a.x))
            let j = holds(CGFloat(x) + n.x + 0.5, CGFloat(y) + n.y + 0.5)
            if i && j { both += 1 }
            if i || j { either += 1 }
        } }
        return Double(both) / Double(max(either, 1))
    }
}
