import CoreGraphics
import Foundation
import PhotonzCore
@testable import PhotonzRender
import Testing

/// Rebuild as Pieces on a capture whose page is a map or a photo: a price pill
/// comes off WITH its price, and the plate under it is the map again rather
/// than a blank white pill (the Airbnb map, 2026-12-03, where only the price
/// words came out and pull_apart split every price from its pill).
///
/// Task: a-rebuilt-screen-stays-whole-and-readable-when-i.
@Suite("Rebuild on a busy page lifts the pills, not only their words")
struct RebuildOnABusyPageTests {

    static let width = 400, height = 300
    static let pill = CGRect(x: 100, y: 100, width: 100, height: 40)

    /// The page under the pill at a pixel: a ramp, never the same colour twice.
    static func page(_ x: Int, _ y: Int) -> (Double, Double, Double) {
        let u = Double(x) / Double(width), v = Double(y) / Double(height)
        return (0.35 + 0.4 * u, 0.55 + 0.3 * v, 0.8 - 0.3 * u)
    }

    static let capture: CGImage? = {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        func set(_ x: Int, _ y: Int, _ c: (Double, Double, Double)) {
            let i = (y * width + x) * 4
            bytes[i] = UInt8((c.0 * 255).rounded())
            bytes[i + 1] = UInt8((c.1 * 255).rounded())
            bytes[i + 2] = UInt8((c.2 * 255).rounded())
            bytes[i + 3] = 255
        }
        for y in 0..<height { for x in 0..<width { set(x, y, page(x, y)) } }
        // The pill: white, fully round ends, antialiased onto the page.
        let r = pill.height / 2
        for y in Int(pill.minY) - 2..<Int(pill.maxY) + 2 {
            for x in Int(pill.minX) - 2..<Int(pill.maxX) + 2 {
                let px = Double(x) + 0.5, py = Double(y) + 0.5
                let hx = Double(pill.width / 2 - r), hy = Double(pill.height / 2 - r)
                let dx = max(abs(px - Double(pill.midX)) - hx, 0), dy = max(abs(py - Double(pill.midY)) - hy, 0)
                let d = sqrt(dx * dx + dy * dy) - Double(r)
                let cover = min(max(0.5 - d, 0), 1)
                guard cover > 0 else { continue }
                let p = page(x, y)
                set(x, y, (p.0 * (1 - cover) + cover, p.1 * (1 - cover) + cover, p.2 * (1 - cover) + cover))
            }
        }
        // A price on it: a row of dark strokes, the way a word reads to the
        // text sweep.
        for k in 0..<7 {
            for y in 112..<128 { for x in (122 + k * 8)..<(125 + k * 8) { set(x, y, (0.1, 0.1, 0.1)) } }
        }
        guard let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        return context.makeImage()
    }()

    static func separate(busyGround: Bool) -> LayerSeparator.Result? {
        guard let capture else { return nil }
        return LayerSeparator.separate(capture, luma: EdgeMapAnalyzer.analyzeFully(capture).luma,
                                       gap: Double(AlignmentScan.visibleGap), minElement: 10,
                                       busyGround: busyGround)
    }

    static func near(_ a: CGRect, _ b: CGRect, _ slack: CGFloat = 3) -> Bool {
        abs(a.minX - b.minX) <= slack && abs(a.minY - b.minY) <= slack
            && abs(a.maxX - b.maxX) <= slack && abs(a.maxY - b.maxY) <= slack
    }

    @Test func thePillComesOutAndItsPriceRidesOnIt() throws {
        let result = try #require(Self.separate(busyGround: true))
        let box = try #require(result.boxes.first { Self.near($0.rect, Self.pill) })
        #expect(!result.runs.isEmpty)
        for run in result.runs { #expect(box.rect.contains(run.rect)) }
    }

    @Test func thePlateUnderThePillIsThePageAgain() throws {
        let result = try #require(Self.separate(busyGround: true))
        let plate = try #require(LayerSeparator.read(result.background))
        for (x, y) in [(150, 120), (104, 120), (196, 120), (150, 101), (150, 138)] {
            let i = (y * Self.width + x) * 4
            let want = Self.page(x, y)
            // Within a few levels of the map that was there: no white pill, no
            // grey halo of one.
            #expect(abs(Int(plate[i]) - Int((want.0 * 255).rounded())) <= 8)
            #expect(abs(Int(plate[i + 1]) - Int((want.1 * 255).rounded())) <= 8)
            #expect(abs(Int(plate[i + 2]) - Int((want.2 * 255).rounded())) <= 8)
        }
    }

    @Test func plainSeparateStillLeavesWhatItCannotFillAlone() throws {
        let result = try #require(Self.separate(busyGround: false))
        #expect(!result.boxes.contains { Self.near($0.rect, Self.pill) })
    }
}
