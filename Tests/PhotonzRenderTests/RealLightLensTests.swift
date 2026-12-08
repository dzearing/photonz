import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// The camera's lens on a scene lit by real light
/// (`depth-of-field-and-motion-blur-on-a-scene-lit-by`): the room is seen
/// through the document's camera, so a pan moves it; the focus softens each
/// part of the traced frame by how far it stands from the focus depth; and a
/// whip smears the whole frame along the way it went, by the shutter.
///
/// Until 2026-12-07 a real light dropped all three: focus at amount 20 left a
/// checker card's detail 38.4 either way, and a 60 point pan changed nothing.
@Suite("Real light: the camera's focus, move and shutter", .serialized)
struct RealLightLensTests {
    static let canvas = CGSize(width: 480, height: 270)
    /// Off the middle top to bottom, so a frame read upside down shows.
    static let card = CGRect(x: 290, y: 30, width: 140, height: 110)
    /// How far in front of the wall the card stands, in points.
    static let lift = 150.0

    /// Stripes `cell` points wide, across (light and dark columns) or down.
    static func stripes(width: Int, height: Int, cell: Int, across: Bool) -> CGImage {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width where ((across ? x : y) / cell) % 2 == 0 {
                let i = (y * width + x) * 4
                bytes[i] = 20; bytes[i + 1] = 20; bytes[i + 2] = 20
            }
        }
        let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return context.makeImage()!
    }

    /// A checker wall and a checker card standing `lift` points off it, under
    /// a real spot light in clear air.
    static func scene(wall: CGImage = DepthOfFieldRenderTests.checkerboard(width: 480, height: 270, cell: 3),
                      card: Bool = true) -> (PhotonzDocument, ImageStore) {
        let store = ImageStore()
        var document = PhotonzDocument(canvasSize: canvas)
        document.layers = [Layer(name: "Wall", content: .image(store.register(wall)),
                                 frame: CGRect(origin: .zero, size: canvas))]
        if card {
            var piece = Layer(name: "Card",
                              content: .image(store.register(DepthOfFieldRenderTests.checkerboard(
                                  width: Int(Self.card.width), height: Int(Self.card.height), cell: 3))),
                              frame: Self.card)
            piece.turn3D = LayerTurn3D(depth: lift)
            document.layers.append(piece)
        }
        document.turnLight(on: true)
        document.light?.angle = 150
        document.light?.altitude = 40
        document.light?.softness = 0.3
        document.light?.dust = 0
        document.setLightKind(.spot)
        document.light?.haze = 0
        return (document, store)
    }

    static func pixels(_ document: PhotonzDocument, _ store: ImageStore) throws -> Space3DRenderTests.Pixels {
        Space3DRenderTests.Pixels(try #require(DocumentRenderer(forStills: true).render(document, store: store)))
    }

    static func detail(_ p: Space3DRenderTests.Pixels, _ at: CGPoint) -> Double {
        DepthOfFieldRenderTests.detail(p, at: at, radius: 3)
    }

    /// The mean step between neighbours across (x) or down (y) over a box.
    static func step(_ p: Space3DRenderTests.Pixels, _ box: CGRect, across: Bool) -> Double {
        var sum = 0.0, n = 0
        for y in Int(box.minY)..<Int(box.maxY) {
            for x in Int(box.minX)..<Int(box.maxX) {
                let other = across ? p.at(x + 1, y) : p.at(x, y + 1)
                sum += Double(abs(p.at(x, y).g - other.g))
                n += 1
            }
        }
        return sum / Double(max(n, 1))
    }

    // MARK: Depth of field

    @Test("Focused on the card, the card keeps its detail and the wall goes soft; focused on the wall, the other way round")
    func focusSoftensByDistance() throws {
        let (plain, store) = Self.scene()
        let wallAt = CGPoint(x: 120, y: 160), cardAt = CGPoint(x: Self.card.midX, y: Self.card.midY)
        let sharp = try Self.pixels(plain, store)
        let wallSharp = Self.detail(sharp, wallAt), cardSharp = Self.detail(sharp, cardAt)
        #expect(wallSharp > 10 && cardSharp > 10, "both carry detail with no focus: \(wallSharp), \(cardSharp)")

        var onCard = plain
        onCard.camera = SceneCamera(focus: CameraFocus(depth: Self.lift, amount: 20))
        let a = try Self.pixels(onCard, store)
        #expect(Self.detail(a, cardAt) >= cardSharp * 0.9, "the card in focus keeps its detail: \(Self.detail(a, cardAt)) of \(cardSharp)")
        #expect(Self.detail(a, wallAt) < wallSharp / 2, "the wall 150 points behind goes soft: \(Self.detail(a, wallAt)) of \(wallSharp)")

        var onWall = plain
        onWall.camera = SceneCamera(focus: CameraFocus(depth: 0, amount: 20))
        let b = try Self.pixels(onWall, store)
        #expect(Self.detail(b, wallAt) >= wallSharp * 0.9, "the wall in focus keeps its detail: \(Self.detail(b, wallAt)) of \(wallSharp)")
        #expect(Self.detail(b, cardAt) < cardSharp / 2, "the card 150 points in front goes soft: \(Self.detail(b, cardAt)) of \(cardSharp)")
        print(String(format: "[lens] focus on card: card %.1f/%.1f wall %.1f/%.1f; on wall: wall %.1f card %.1f",
                     Self.detail(a, cardAt), cardSharp, Self.detail(a, wallAt), wallSharp,
                     Self.detail(b, wallAt), Self.detail(b, cardAt)))
    }

    @Test("A focus pull across the lit scene moves the sharp plane from the wall to the card")
    func focusPull() throws {
        let (plain, store) = Self.scene()
        let wallAt = CGPoint(x: 120, y: 160), cardAt = CGPoint(x: Self.card.midX, y: Self.card.midY)
        var ratios: [(wall: Double, card: Double)] = []
        for depth in [0.0, 75, 150] {
            var pulled = plain
            // Gentle, so halfway is between the two rather than soft at both.
            pulled.camera = SceneCamera(focus: CameraFocus(depth: depth, amount: 1.5))
            let p = try Self.pixels(pulled, store)
            ratios.append((Self.detail(p, wallAt), Self.detail(p, cardAt)))
        }
        #expect(ratios[0].wall > ratios[1].wall && ratios[1].wall > ratios[2].wall, "the wall softens as focus comes forward: \(ratios)")
        #expect(ratios[0].card < ratios[1].card && ratios[1].card < ratios[2].card, "the card sharpens: \(ratios)")
        print("[lens] focus pull 0, 75, 150 (wall, card): \(ratios)")
    }

    // MARK: The camera's move

    @Test("A pan moves the lit room on screen as it moves an unlit canvas")
    func panMovesTheRoom() throws {
        let (plain, store) = Self.scene(card: false)
        let still = try Self.pixels(plain, store)
        var panned = plain
        panned.camera = SceneCamera(x: 60)
        let moved = try Self.pixels(panned, store)
        // Moving the camera right moves the picture left: what was at x + 60
        // is now at x.
        var same = 0.0, shifted = 0.0, n = 0.0
        for y in stride(from: 40, to: 230, by: 2) {
            for x in stride(from: 40, to: 380, by: 2) {
                same += Double(abs(moved.at(x, y).g - still.at(x, y).g))
                shifted += Double(abs(moved.at(x, y).g - still.at(x + 60, y).g))
                n += 1
            }
        }
        #expect(same / n > 10, "the frame changed: \(same / n)")
        #expect(shifted / n < same / n / 3, "and it is the same room moved 60 points left: \(shifted / n) against \(same / n)")
    }

    // MARK: Motion blur

    @Test("A whip smears the lit frame along the move by the camera's shutter, and nothing at shutter 0")
    func whipSmears() throws {
        // Columns over the top half, rows over the bottom: a sideways smear
        // takes the columns out and leaves the rows.
        let w = 480, h = 270
        let columns = Self.stripes(width: w, height: h / 2, cell: 4, across: true)
        let rows = Self.stripes(width: w, height: h - h / 2, cell: 4, across: false)
        let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(columns, in: CGRect(x: 0, y: h - h / 2, width: w, height: h / 2))
        context.draw(rows, in: CGRect(x: 0, y: 0, width: w, height: h - h / 2))
        var (document, store) = Self.scene(wall: context.makeImage()!, card: false)
        document.durationMS = 10_000
        #expect(document.addCameraMove(.whipLeft, atMS: 5000) != nil)
        let moment = 4960
        let top = CGRect(x: 60, y: 30, width: 360, height: 80), bottom = CGRect(x: 60, y: 160, width: 360, height: 80)

        let smeared = try Self.pixels(document.drawn(atTimeMS: moment), store)
        var shut = document
        shut.camera?.shutterAngle = 0
        let crisp = try Self.pixels(shut.drawn(atTimeMS: moment), store)

        let columnsCrisp = Self.step(crisp, top, across: true), columnsSmeared = Self.step(smeared, top, across: true)
        let rowsCrisp = Self.step(crisp, bottom, across: false), rowsSmeared = Self.step(smeared, bottom, across: false)
        #expect(columnsCrisp > 5, "the columns are there at shutter 0: \(columnsCrisp)")
        #expect(columnsSmeared < columnsCrisp / 3, "a sideways whip smears the columns away: \(columnsSmeared) of \(columnsCrisp)")
        #expect(rowsSmeared > rowsCrisp * 0.7, "and leaves the rows, along the move: \(rowsSmeared) of \(rowsCrisp)")
        print(String(format: "[lens] whip at %d ms: columns %.1f -> %.1f, rows %.1f -> %.1f",
                     moment, columnsCrisp, columnsSmeared, rowsCrisp, rowsSmeared))
    }
}
