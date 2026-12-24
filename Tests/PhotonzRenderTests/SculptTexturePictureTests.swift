import CoreGraphics
import PhotonzCore
import Testing
@testable import PhotonzRender

@Suite("A picture made a brush's texture")
struct SculptTexturePictureTests {

    /// `side` square, `ink` in its left half on `ground`, nil for clear.
    private func half(_ side: Int, ink: CGColor, ground: CGColor?) throws -> CGImage {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: side, height: side / 2, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        if let ground {
            context.setFillColor(ground)
            context.fill(CGRect(x: 0, y: 0, width: side, height: side / 2))
        }
        context.setFillColor(ink)
        context.fill(CGRect(x: 0, y: 0, width: side / 2, height: side / 2))
        return try #require(context.makeImage())
    }

    @Test("White presses, black and clear do not, and a big one is made small")
    func white() throws {
        for ground in [CGColor(gray: 0, alpha: 1), nil] {
            let made = try #require(SculptTexture(picture: half(1_000, ink: CGColor(gray: 1, alpha: 1), ground: ground), name: "a"))
            #expect(made.width == 256 && made.height == 128)
            #expect(made.values[made.width * 5 + 20] == 255 && made.values[made.width * 5 + 230] == 0)
        }
    }

    @Test("Black ink on nothing presses where the ink is")
    func ink() throws {
        let made = try #require(SculptTexture(picture: half(64, ink: CGColor(gray: 0, alpha: 1), ground: nil), name: "a"))
        #expect(made.values[5 * made.width + 4] == 255 && made.values[5 * made.width + 60] == 0)
    }

    @Test("One colour all over has nothing to press")
    func plain() throws {
        #expect(SculptTexture(picture: try half(64, ink: CGColor(gray: 1, alpha: 1), ground: CGColor(gray: 1, alpha: 1)), name: "a") == nil)
    }
}
