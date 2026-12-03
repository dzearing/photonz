import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// The scene light drawn (`photonz-renders-a-lit-scene-one-light-real-shado`):
/// each piece casts its shadow onto the pieces behind it, shaped by them and
/// grown and softened by how far it is from them.
@Suite("Scene light rendering")
struct SceneLightRenderTests {

    static func solid(_ width: Int, _ height: Int, gray: CGFloat) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(gray: gray, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    struct Pixels {
        var width: Int
        var height: Int
        var data: [UInt8]
        init(_ image: CGImage) {
            width = image.width
            height = image.height
            data = [UInt8](repeating: 0, count: width * height * 4)
            let context = CGContext(data: &data, width: width, height: height, bitsPerComponent: 8,
                                    bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        /// Red at (x, y), y down.
        func red(_ x: Int, _ y: Int) -> Int { Int(data[(y * width + x) * 4]) }
        func alpha(_ x: Int, _ y: Int) -> Int { Int(data[(y * width + x) * 4 + 3]) }
    }

    /// A white card filling `backWidth` of a 600 x 400 canvas at depth 0, and
    /// a grey piece over it at `depth`.
    static func scene(depth: Double, light: SceneLight? = SceneLight(), backWidth: CGFloat = 600,
                      piece: CGRect = CGRect(x: 200, y: 120, width: 120, height: 80),
                      store: ImageStore) -> (PhotonzDocument, Layer) {
        let back = Layer(name: "Back", content: .image(store.register(solid(Int(backWidth), 400, gray: 1))),
                         frame: CGRect(x: 0, y: 0, width: backWidth, height: 400))
        var front = Layer(name: "Piece", content: .image(store.register(solid(Int(piece.width), Int(piece.height),
                                                                               gray: 0.5))),
                          frame: piece)
        front.turn3D = LayerTurn3D(depth: depth)
        var doc = PhotonzDocument(canvasSize: CGSize(width: 600, height: 400), layers: [back, front])
        doc.light = light
        return (doc, front)
    }

    /// The shadow below the piece down one column: how many rows it darkens
    /// the white back by more than four levels, how dark it gets at worst,
    /// and how many rows it takes to fade from 90 to 10 percent of that.
    struct Profile {
        var reach: Int
        var peak: Int
        var fade: Int
    }

    static func profile(depth: Double, light: SceneLight = SceneLight()) throws -> Profile {
        let store = ImageStore()
        let (doc, piece) = scene(depth: depth, light: light, store: store)
        let out = try #require(DocumentRenderer().render(doc, store: store))
        let px = Pixels(out)
        let quad = try #require(Space3D.quad(of: piece.frame, through: piece.turn3D!.affine(pivot: piece.turnPivot),
                                             Projection3D(camera: doc.camera, canvas: doc.canvasSize)))
        // Down the column a third of the way in from the right of the piece
        // as drawn, which the down and right shadow falls across.
        let x = Int((quad[1].x - (quad[1].x - quad[0].x) / 3).rounded())
        let bottom = Int(quad[2].y.rounded(.up)) + 1
        var darkness: [Int] = []
        for y in bottom..<px.height { darkness.append(255 - px.red(x, y)) }
        let peak = darkness.max() ?? 0
        let reach = darkness.lastIndex(where: { $0 > 4 }).map { $0 + 1 } ?? 0
        guard peak > 0 else { return Profile(reach: 0, peak: 0, fade: 0) }
        let top = darkness.firstIndex(where: { Double($0) <= Double(peak) * 0.9 && $0 < peak }) ?? 0
        let peakAt = darkness.firstIndex(of: peak) ?? 0
        let high = darkness[peakAt...].firstIndex(where: { Double($0) <= Double(peak) * 0.9 }) ?? top
        let low = darkness[peakAt...].firstIndex(where: { Double($0) <= Double(peak) * 0.1 }) ?? darkness.count
        return Profile(reach: reach, peak: peak, fade: low - high)
    }

    @Test("Moved forward, the piece's shadow on the card behind it falls further, softer and lighter")
    func forwardGrowsAndSoftens() throws {
        let near = try Self.profile(depth: 30)
        let far = try Self.profile(depth: 160)
        print("[scene light] shadow below a piece 30 pt in front: \(near); 160 pt in front: \(far)")
        #expect(near.peak > 8, "a piece just in front darkens the card under it: \(near)")
        #expect(far.reach >= near.reach + 30, "near \(near) far \(far)")
        #expect(far.fade >= near.fade * 2, "near \(near) far \(far)")
        #expect(far.peak < near.peak, "near \(near) far \(far)")
    }

    @Test("Lying on the card, or with no light, the piece throws nothing")
    func touchingOrUnlitCastsNothing() throws {
        let touching = try Self.profile(depth: 0)
        #expect(touching.peak == 0, "\(touching)")
        let store = ImageStore()
        let (unlit, _) = Self.scene(depth: 120, light: nil, store: store)
        let (lit, _) = Self.scene(depth: 120, light: SceneLight(strength: 0), store: store)
        let a = Pixels(try #require(DocumentRenderer().render(unlit, store: store)))
        let b = Pixels(try #require(DocumentRenderer().render(lit, store: store)))
        #expect(a.data == b.data, "a light that casts nothing draws exactly what no light draws")
    }

    @Test("The shadow lands on the card behind and nowhere the card is not")
    func landsOnlyOnWhatIsBehind() throws {
        let store = ImageStore()
        // The card stops at x 300; the piece straddles it.
        let (doc, _) = Self.scene(depth: 80, backWidth: 300,
                                  piece: CGRect(x: 220, y: 120, width: 120, height: 80), store: store)
        let px = Pixels(try #require(DocumentRenderer().render(doc, store: store)))
        // Below the piece, on the card: shaded.
        #expect(px.red(290, 230) < 245, "on the card the shadow shows: \(px.red(290, 230))")
        // Below the piece, past the card's edge: nothing at all to land on.
        #expect(px.alpha(330, 230) == 0, "past the card there is nothing: alpha \(px.alpha(330, 230))")
    }

    @Test("A piece nearer the camera is never shaded by one behind it")
    func nearerIsNotShaded() throws {
        let store = ImageStore()
        let back = Layer(name: "Back", content: .image(store.register(Self.solid(600, 400, gray: 1))),
                         frame: CGRect(x: 0, y: 0, width: 600, height: 400))
        // Nearer, listed lower, and sitting just down and right of the piece
        // where its shadow falls.
        var nearer = Layer(name: "Nearer", content: .image(store.register(Self.solid(160, 120, gray: 1))),
                           frame: CGRect(x: 300, y: 230, width: 160, height: 120))
        nearer.turn3D = LayerTurn3D(depth: 200)
        var piece = Layer(name: "Piece", content: .image(store.register(Self.solid(120, 80, gray: 0.5))),
                          frame: CGRect(x: 160, y: 120, width: 120, height: 80))
        piece.turn3D = LayerTurn3D(depth: 60)
        var doc = PhotonzDocument(canvasSize: CGSize(width: 600, height: 400), layers: [back, nearer, piece])
        var unlit = doc
        doc.light = SceneLight(strength: 1)
        unlit.light = nil
        let lit = Pixels(try #require(DocumentRenderer().render(doc, store: store)))
        let plain = Pixels(try #require(DocumentRenderer().render(unlit, store: store)))
        // Somewhere well inside the nearer card as drawn.
        let quad = try #require(Space3D.quad(of: nearer.frame,
                                             through: nearer.turn3D!.affine(pivot: nearer.turnPivot),
                                             Projection3D(camera: doc.camera, canvas: doc.canvasSize)))
        let inside = (x: Int((quad[0].x + 10).rounded()), y: Int((quad[0].y + 10).rounded()))
        #expect(lit.red(inside.x, inside.y) == plain.red(inside.x, inside.y),
                "the nearer card is unshaded: \(lit.red(inside.x, inside.y)) vs \(plain.red(inside.x, inside.y))")
    }
}
