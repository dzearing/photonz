import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// An export frame marches the haze along each ray in fewer steps than it
/// once did (task `a-30-second-reel-lit-by-real-light-with-glass-in`: the
/// march was 57 per cent of a lit glass reel's export), and its picture
/// still reads as a still's does. The samples' jitter walks the golden
/// ratio, so 48 samples of a few steps each lay their points evenly down
/// the ray: what matters is the points a pixel gets in all, not per sample.
@Suite("Real light, an export's haze", .serialized)
struct LightTransportExportHazeTests {

    static let size = CGSize(width: 320, height: 180)

    /// Mean difference in luma (0 to 255) between two pictures.
    static func meanDifference(_ a: CGImage, _ b: CGImage) -> Double {
        let pa = ColorGradeRenderTests.pixels(a), pb = ColorGradeRenderTests.pixels(b)
        var sum = 0.0
        for i in stride(from: 0, to: min(pa.count, pb.count), by: 4) {
            let la = 0.2126 * Double(pa[i]) + 0.7152 * Double(pa[i + 1]) + 0.0722 * Double(pa[i + 2])
            let lb = 0.2126 * Double(pb[i]) + 0.7152 * Double(pb[i + 1]) + 0.0722 * Double(pb[i + 2])
            sum += abs(la - lb)
        }
        return sum / Double(max(pa.count / 4, 1))
    }

    /// A spotlight's beam through thick dusty air, the hardest haze there
    /// is to march: an export frame reads within a grain of a still traced
    /// with four times its samples and every step, where a march of two
    /// steps a sample does not.
    @Test func aDenseBeamExportsAsAStillDraws() throws {
        let lt = try #require(LightTransport())
        let scene = LitStudio.spotScene(density: 0.5)
        let still = try #require(lt.render(scene, size: Self.size, quality: .still)).image
        let export = try #require(lt.render(scene, size: Self.size, quality: .export)).image
        let coarse = LightTransport.Quality(samples: LightTransport.Quality.export.samples, airSteps: 2,
                                            bounces: LightTransport.Quality.export.bounces)
        let rough = try #require(lt.render(scene, size: Self.size, quality: coarse)).image
        let (e, r) = (Self.meanDifference(export, still), Self.meanDifference(rough, still))
        if ProcessInfo.processInfo.environment["PHOTONZ_LIGHT_DUMP"] != nil {
            LightTransportDumpTests.write(still, "haze-still.png")
            LightTransportDumpTests.write(export, "haze-export.png")
            LightTransportDumpTests.write(rough, "haze-two-steps.png")
        }
        print(String(format: "[haze] export against a still: %.2f; two steps a sample: %.2f", e, r))
        #expect(e < 0.6)
        #expect(r > 1.0)
    }

    /// Fur and felt are crossed in a finished frame's full steps whatever
    /// the haze's march is.
    @Test func anExportCrossesFibresInFullSteps() {
        #expect(LightTransport.fibreSteps(.export) == 40)
    }
}
