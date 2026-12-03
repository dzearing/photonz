import CoreGraphics
import Foundation
import PhotonzCore
@testable import PhotonzRender
import Testing

/// A page of words read off a Retina capture saved at 72 dots per inch reads
/// as the 2x capture it is, and a real 1x page is left alone.
///
/// `Fixtures/dashboard-cards-72dpi-2x.png` is a strip of the design dashboard
/// as Chrome captured it: a Retina screen, saved at 72 dots per inch, so it
/// opens at 1x. Read at 1x, its small letter-spaced card titles (LOOP,
/// HEARTBEAT, QUEUE) and a third of its other labels fall under the bar and
/// stay pictures.
///
/// Task: take-an-app-s-screen-apart-into-clean-pieces-tha.
@Suite("Reading a page finds the scale it was captured at")
struct ReadingFindsTheCaptureScaleTests {

    private static func load(_ name: String) -> CGImage? {
        guard let url = Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: "png"),
              let data = try? Data(contentsOf: url) else { return nil }
        return ImageCodec.decode(data)
    }

    private static func runs(of name: String) -> [TextReader.PageRun] {
        guard let image = load(name),
              let result = LayerSeparator.separate(image, luma: EdgeMapAnalyzer.analyzeFully(image).luma,
                                                   gap: Double(AlignmentScan.visibleGap), minElement: 10)
        else { return [] }
        return result.runs.compactMap {
            guard case .picture(let cut) = $0.body else { return nil }
            return TextReader.PageRun(image: cut, layerScale: 1)
        }
    }

    private static let dashboard = runs(of: "dashboard-cards-72dpi-2x")

    private func read(_ runs: [TextReader.PageRun], checking: Bool) -> [TextReading.Reading] {
        TextReader.readPage(runs, captureScale: 1, spreadingOverTheCores: true,
                            checkingForRetina: checking).compactMap(\.outcome.reading)
    }

    @Test func theDashboardReadsAsTheRetinaCaptureItIs() throws {
        let runs = Self.dashboard
        try #require(runs.count >= 20)
        let asSaid = read(runs, checking: false)
        let found = read(runs, checking: true)
        #expect(found.count >= asSaid.count + 5, "\(asSaid.count) -> \(found.count) of \(runs.count)")
        #expect(Double(found.count) >= 0.85 * Double(runs.count), "\(found.count) of \(runs.count)")
        #expect(found.contains { $0.string == "LOOP" })
        #expect(found.contains { $0.string == "QUEUE" }, "\(found.map(\.string))")
    }

    @Test func theWordsComeBackTheSizeTheyAreInThePicture() throws {
        // Read as a 2x capture, a 13 point label's type is 13 points and the
        // layer, in the picture's own pixels, is 26: the size the ink covers.
        let found = read(Self.dashboard, checking: true)
        let healthy = try #require(found.first { $0.string == "Healthy" })
        #expect(healthy.fontSize > 22 && healthy.fontSize < 34, "\(healthy.fontSize)")
    }

    @Test func aRealOneXPageIsLeftAsItSays() throws {
        let runs = Self.runs(of: "gap-body-lines-1x") + Self.runs(of: "gap-heading-lines-1x")
            + Self.runs(of: "gap-buttons-1x")
        try #require(runs.count >= 4)
        let asSaid = read(runs, checking: false)
        let found = read(runs, checking: true)
        #expect(found.map(\.string) == asSaid.map(\.string))
        #expect(found.map(\.fontSize) == asSaid.map(\.fontSize))
    }
}
