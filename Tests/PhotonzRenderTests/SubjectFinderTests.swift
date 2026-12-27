import CoreGraphics
import Foundation
@testable import PhotonzRender
import Testing

@Suite("Finding the subject in a picture")
struct SubjectFinderTests {

    private func picture(ground: CGColor?, _ draw: (CGContext) -> Void) throws -> CGImage {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let c = try #require(CGContext(data: nil, width: 200, height: 160, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        if let ground {
            c.setFillColor(ground)
            c.fill(CGRect(x: 0, y: 0, width: 200, height: 160))
        }
        draw(c)
        return try #require(c.makeImage())
    }

    private func check(_ mask: [Float], at: CGRect) {
        // Core Graphics counts rows from the bottom, the mask from the top.
        let on = mask.reduce(0, +), flipped = CGRect(x: at.minX, y: 160 - at.maxY, width: at.width, height: at.height)
        #expect(abs(on - Float(at.width * at.height)) < 60, "\(on)")
        #expect(mask[Int(flipped.midY) * 200 + Int(flipped.midX)] == 1 && mask[0] == 0)
    }

    @Test("A cut out picture is its solid part, and one on a plain colour everything else, holes of that colour kept")
    func outlines() throws {
        let box = CGRect(x: 60, y: 20, width: 80, height: 90), red = CGColor(srgbRed: 0.8, green: 0.2, blue: 0.1, alpha: 1), grey = CGColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1)
        for ground in [nil, grey] {
            let image = try picture(ground: ground) { c in
                c.setFillColor(red)
                c.fill(box)
                if let ground {
                    // A mark in the ground's colour, inside it.
                    c.setFillColor(ground)
                    c.fill(CGRect(x: 90, y: 50, width: 10, height: 10))
                }
            }
            let pixels = try #require(SubjectFinder.pixels(image)), mask = try #require(SubjectFinder.outline(of: image, pixels))
            check(mask, at: box)
        }
    }

    @Test("A picture is brought down to size, its top row first")
    func pixels() throws {
        let image = try picture(ground: CGColor(gray: 0, alpha: 1)) { c in
            c.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            c.fill(CGRect(x: 0, y: 80, width: 200, height: 80))
        }
        let p = try #require(SubjectFinder.pixels(image, most: 100))
        #expect(p.width == 100 && p.height == 80 && p.rgba[0] == 255 && p.rgba[79 * 100 * 4] == 0)
    }

    @Test("No face, no landmarks")
    func noFace() throws {
        let image = try picture(ground: CGColor(gray: 0.5, alpha: 1)) { $0.fillEllipse(in: CGRect(x: 50, y: 40, width: 80, height: 80)) }
        #expect(SubjectFinder.marks(in: image).isEmpty)
    }
}
