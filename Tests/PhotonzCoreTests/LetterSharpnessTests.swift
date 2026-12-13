import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// The letters' edge width watch_video judges words meant to be read by
/// (`words-meant-to-be-read-are-always-in-focus-lens`).
@Suite("Letter sharpness")
struct LetterSharpnessTests {

    /// Strokes six pixels wide, six apart, light on dark, 120 by 40: a line
    /// of letters as far as an edge is concerned.
    static func strokes(width: Int = 120, height: Int = 40) -> [UInt8] {
        (0..<(width * height)).map { i in
            let x = i % width, y = i / width
            return (y >= 8 && y < 32 && (x / 6) % 2 == 1) ? 230 : 20
        }
    }

    /// The same blurred by a box `radius` pixels each way, twice (near a gaussian).
    static func blurred(_ grey: [UInt8], width: Int = 120, height: Int = 40, radius: Int) -> [UInt8] {
        func pass(_ v: [Double], horizontal: Bool) -> [Double] {
            (0..<v.count).map { i in
                let x = i % width, y = i / width
                var sum = 0.0, n = 0.0
                for k in -radius...radius {
                    let xx = horizontal ? min(max(x + k, 0), width - 1) : x
                    let yy = horizontal ? y : min(max(y + k, 0), height - 1)
                    sum += v[yy * width + xx]; n += 1
                }
                return sum / n
            }
        }
        var v = grey.map(Double.init)
        for _ in 0..<2 { v = pass(pass(v, horizontal: true), horizontal: false) }
        return v.map { UInt8(min(max($0.rounded(), 0), 255)) }
    }

    static let box = CGRect(x: 2, y: 2, width: 116, height: 36)

    @Test("Crisp strokes measure about a pixel; blurred ones measure several")
    func crispAndSoft() throws {
        let crisp = try #require(LetterSharpness.edgeWidth(grey: Self.strokes(), width: 120, height: 40, box: Self.box))
        #expect(crisp <= 1.0)
        let soft = try #require(LetterSharpness.edgeWidth(grey: Self.blurred(Self.strokes(), radius: 2), width: 120,
                                                          height: 40, box: Self.box))
        #expect(soft > 3)
    }

    @Test("A flat area has no edges to read")
    func nothingToRead() {
        let flat = [UInt8](repeating: 40, count: 120 * 40)
        #expect(LetterSharpness.edgeWidth(grey: flat, width: 120, height: 40, box: Self.box) == nil)
    }

    @Test("Words drawn softer than flat by more than the margin are named; words as sharp as flat are not")
    func softWordsAgainstFlat() {
        let flat = Self.strokes(), soft = Self.blurred(flat, radius: 2)
        let line = [(text: "dzearing.github.io/ghoztty", box: CGRect(x: 6, y: 8, width: 108, height: 24))]
        let named = VideoWatch.softWords(lines: line, frame: soft, flat: flat, width: 120, height: 40, atMS: 29_000)
        #expect(named.count == 1)
        #expect(named.first.map { $0.edge > $0.allowed } == true)
        #expect(VideoWatch.softWords(lines: line, frame: flat, flat: flat, width: 120, height: 40, atMS: 0).isEmpty)
    }

    @Test("Words blurred past having any edge at all are named, not passed over")
    func blurredPastReading() {
        // Dim strokes on a dark window, blurred until no edge rises far
        // enough to measure (the Lamplighter window with focus thrown off it).
        let flat = Self.strokes().map { $0 > 100 ? UInt8(90) : UInt8(20) }, gone = Self.blurred(flat, radius: 14)
        #expect(LetterSharpness.edgeWidth(grey: gone, width: 120, height: 40, box: Self.box) == nil)
        let line = [(text: "pnpm dev", box: CGRect(x: 6, y: 8, width: 108, height: 24))]
        let named = VideoWatch.softWords(lines: line, frame: gone, flat: flat, width: 120, height: 40, atMS: 0)
        #expect(named.count == 1)
    }

    @Test("Drawn flat for reading: no lens, bloom or smear, and words not to be read are taken out")
    func drawnFlat() throws {
        var doc = WordsInFocusTests.wallAndWords()
        doc.camera?.bloom = 3
        doc.camera?.halation = 4
        doc.layers[0].meantToBeRead = false
        #expect(doc.cameraSoftens)
        let flat = doc.drawnFlatForReading()
        #expect(!flat.cameraSoftens)
        #expect(flat.camera?.aperture == nil)
        #expect(flat.layers[0].isVisible == false && flat.layers[1].isVisible)
    }
}
