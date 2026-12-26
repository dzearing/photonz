import CoreGraphics
import CoreImage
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
        #expect(share(doc, layer.id, camera, bounds, store) >= 0.98)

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

    /// Seen as the modelling view shows it, on a new white picture with the
    /// default finish and light: how bright each side in sight is drawn.
    @Test("Every side in sight can be told from the page and from its neighbours", arguments: [
        ModelerCamera(target: Vec3(0, 0.5, 0), yaw: 0.6, pitch: 0.45, distance: 10),
        ModelerCamera(target: Vec3(0, 0.5, 0), yaw: 0.152, pitch: 0.61, distance: 10),
        ModelerCamera(target: Vec3(0, 0.5, 0), yaw: 2.496, pitch: 0.37, distance: 10),
        ModelerCamera(target: Vec3(0, 0.5, 0), yaw: -0.8, pitch: 0.45, distance: 10),
        ModelerCamera(target: Vec3(0, 0.5, 0), yaw: 1.5, pitch: 0.45, distance: 10),
        ModelerCamera(target: Vec3(0, 0.5, 0), yaw: 3.7, pitch: 0.45, distance: 10),
        ModelerCamera(target: Vec3(0, 0.5, 0), yaw: 0.6, pitch: 0.45, distance: 10, parallel: true),
    ])
    func sidesRead(_ camera: ModelerCamera) throws {
        let store = ImageStore(), size = CGSize(width: 600, height: 400)
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: .zero, width: 4, height: 3), on: nil), .pushPull(.last, by: 2.5, newFace: false)])
        let bounds = try #require(body.bounds())
        var doc = PhotonzDocument(canvasSize: size)
        doc.light = SceneLight()
        let layer = try ModeledSolidRenderTests.layer(body, colour: ModeledSolid.defaultColor,
                                                      frame: CGRect(x: 180, y: 120, width: 240, height: 150), store: store)
        doc.addLayer(layer)
        ModelRenderer.shared.readOutline(of: try #require(layer.model), store: store)
        doc.standAsSeen(layer.id, from: camera, bounds: bounds)
        let page = CIImage(color: .white).cropped(to: CGRect(origin: .zero, size: size))
        let drawn = CIImage(cgImage: try #require(DocumentRenderer().render(doc, store: store, only: layer.id)))
        let picture = try #require(CIContext().createCGImage(drawn.composited(over: page), from: page.extent))
        // The middle of each side in sight, where the lens puts it.
        let mid = (bounds.0 + bounds.1) * 0.5, half = (bounds.1 - bounds.0) * 0.5
        let eye = camera.parallel ? mid - camera.forward * 100 : camera.eye
        let axes = [("right", Vec3(1, 0, 0)), ("left", Vec3(-1, 0, 0)), ("top", Vec3(0, 1, 0)), ("bottom", Vec3(0, -1, 0)),
                    ("front", Vec3(0, 0, 1)), ("back", Vec3(0, 0, -1))]
        let view = CGSize(width: 1015, height: 868)
        let seen = try #require(SolidPlacement.bounds([bounds.0.x, bounds.1.x].flatMap { x in
            [bounds.0.y, bounds.1.y].flatMap { y in [bounds.0.z, bounds.1.z].compactMap { camera.project(Vec3(x, y, $0), in: view) } }
        }))
        let box = try #require(doc.drawnSolidBox(of: layer.id))
        var sides: [(name: String, light: Double)] = [], places: [CGPoint] = []
        for (name, n) in axes {
            let p = mid + Vec3(n.x * half.x, n.y * half.y, n.z * half.z)
            guard (eye - p).normalized.dot(n) > 0.02, let at = camera.project(p, in: view) else { continue }
            let x = box.minX + (at.x - seen.minX) / seen.width * box.width, y = box.minY + (at.y - seen.minY) / seen.height * box.height
            places.append(CGPoint(x: x / size.width, y: y / size.height))
            let (r, g, b) = SolidPrimitiveRenderTests.rgb(picture, at: CGPoint(x: x / size.width, y: y / size.height))
            sides.append((name, 255 * (0.2126 * r + 0.7152 * g + 0.0722 * b)))
        }
        // At its strongest the light still leaves the page white alone.
        doc.light?.strength = 1
        let strong = CIImage(cgImage: try #require(DocumentRenderer().render(doc, store: store, only: layer.id)))
        let glare = try #require(CIContext().createCGImage(strong.composited(over: page), from: page.extent))
        for at in places {
            let (r, g, b) = SolidPrimitiveRenderTests.rgb(glare, at: at)
            #expect(255 * (0.2126 * r + 0.7152 * g + 0.0722 * b) <= 245)
        }
        print("SIDES yaw \(camera.yaw) pitch \(camera.pitch):", sides.map { "\($0.name) \(Int($0.light))" }.joined(separator: ", "))
        #expect(sides.count >= 2)
        for side in sides {
            #expect(side.light <= 255 - 20, "\(side.name) is lost in a white page: \(side.light)")
            #expect(side.light >= 60, "\(side.name) is a black hole: \(side.light)")
            for other in sides where other.name != side.name {
                #expect(abs(side.light - other.light) >= 10, "\(side.name) \(side.light) runs into \(other.name) \(other.light)")
            }
        }
    }
}
