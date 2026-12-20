import CoreGraphics
import Foundation
import PhotonzCore
@testable import PhotonzRender
import Testing

/// A bright highlight on glossy paint has a clean edge
/// (`the-edges-of-bright-highlights-on-glossy-paint-a`). Measured on the
/// blended boat hull it was reported on (`Fixtures/glossy-hull.photonz`),
/// under the sports car reel's light: the paint's smudges, 14 mm patches of
/// duller polish, came out a dozen pixels across there and tore the edge up
/// to 6.5 pixels off a smooth curve, at 12 samples a pixel and at 4,096 alike.
@Suite("Highlight edges", .serialized)
struct HighlightEdgeTests {
    static func hull(finished: Bool) throws -> CGImage {
        let store = ImageStore()
        let url = try #require(Bundle.module.url(forResource: "glossy-hull", withExtension: "photonz",
                                                 subdirectory: "Fixtures"))
        let kept = try PackageIO.read(from: url, into: store)
        let renderer = DocumentRenderer()
        renderer.finishesRealLight = finished
        return try #require(renderer.render(kept.magnified(by: 1280 / kept.canvasSize.width), store: store))
    }

    /// How far the upper and the lower edge of the white highlight stray, at
    /// most, from the cubic that fits each best, in pixels: the edge is where
    /// green crosses half way from the paint's to the highlight's.
    static func strays(_ image: CGImage) throws -> (upper: Double, lower: Double) {
        let w = image.width, h = image.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                             space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        func green(_ x: Int, _ y: Int) -> Double { Double(px[(y * w + x) * 4 + 1]) }
        let half = 130.0
        func stray(_ step: Int) throws -> Double {
            var ts: [Double] = [], ys: [Double] = []
            for x in 826...1012 {
                var y = Int((505 + Double(x - 830) * 17 / 180).rounded())
                try #require(green(x, y) > half, "the highlight is not where it was at \(x), \(y)")
                while green(x, y + step) >= half, y > 440, y < 600 { y += step }
                let a = green(x, y), b = green(x, y + step)
                ts.append(Double(x - 919) / 100)
                ys.append(Double(y) + Double(step) * (a - half) / max(a - b, 1))
            }
            let c = cubic(ts, ys)
            return zip(ts, ys).map { t, y in abs(y - (c[0] + t * (c[1] + t * (c[2] + t * c[3])))) }.max() ?? 0
        }
        return (try stray(-1), try stray(1))
    }

    /// The least squares cubic through `ys` at `ts`, lowest power first.
    static func cubic(_ ts: [Double], _ ys: [Double]) -> [Double] {
        var m = (0..<4).map { i in
            (0..<4).map { j in ts.reduce(0) { $0 + pow($1, Double(i + j)) } }
                + [zip(ts, ys).reduce(0) { $0 + $1.1 * pow($1.0, Double(i)) }]
        }
        for i in 0..<4 {
            let p = (i..<4).max { abs(m[$0][i]) < abs(m[$1][i]) } ?? i
            m.swapAt(i, p)
            for r in 0..<4 where r != i {
                let f = m[r][i] / m[i][i]
                for k in 0..<5 { m[r][k] -= f * m[i][k] }
            }
        }
        return (0..<4).map { m[$0][4] / m[$0][$0] }
    }

    @Test(arguments: [false, true])
    func aBrightHighlightOnGlossyPaintHasACleanEdge(finished: Bool) throws {
        let image = try Self.hull(finished: finished)
        LightTransportDumpTests.write(image, "highlight-edges/hull-\(finished ? "export" : "canvas").png")
        let stray = try Self.strays(image)
        print("[edges] hull highlight, \(finished ? "export" : "canvas"): upper \(stray.upper), lower \(stray.lower) px")
        #expect(stray.upper < 1.5 && stray.lower < 1.5, "upper \(stray.upper), lower \(stray.lower) px")
    }
}
