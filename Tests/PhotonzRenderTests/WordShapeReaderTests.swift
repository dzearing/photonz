import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// The letters' outline and baseline as the model asks for them, and words
/// turned into a path (`WordsToPath.swift`).
@Suite("Words read as shapes")
struct WordShapeReaderTests {

    static func words(_ string: String, size: CGFloat = 80, _ change: (inout TextContent) -> Void = { _ in }) -> Layer {
        var text = TextContent(string: string, fontSize: size, colorHex: "#2A1C44", weight: .semibold)
        change(&text)
        return Layer(name: "Text", content: .text(text),
                     frame: CGRect(origin: CGPoint(x: 30, y: 40), size: TextBlockMetrics.frameSize(for: text, maxWidth: 900)))
    }

    @Test func theyStandOnTheirBaselineAndOnWhatHangsWellBelowIt() throws {
        WordShapeReader.lend()
        func read(_ s: String) throws -> WordShape {
            let layer = Self.words(s), text = try #require(layer.text)
            return try #require(WordShapeBook.shared.shape(of: text, size: layer.frame.size))
        }
        // Flat letters end on the baseline, round ones dip a hair past it.
        let flat = try read("Itk"), round = try read("clicks."), hanging = try read("plays"), comma = try read("so,")
        #expect(abs(try read("Ik").outline.boundingBoxOfPath.maxY - flat.baseline) < 0.05)
        #expect(flat.foot == flat.baseline && round.foot == round.baseline)
        #expect(flat.baseline == round.baseline && round.baseline == hanging.baseline)
        #expect(hanging.foot - hanging.baseline > 10 && comma.foot - comma.baseline > 4)
        // Two lines stand on the lower one.
        #expect(try read("It\nall").baseline > flat.baseline + 60)
    }

    static func pixels(_ layer: Layer, _ store: ImageStore = ImageStore()) throws -> [UInt8] {
        var document = PhotonzDocument(canvasSize: CGSize(width: 480, height: 260))
        document.addLayer(layer)
        let image = try #require(DocumentRenderer().render(document, store: store))
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(data: &data, width: image.width, height: image.height, bitsPerComponent: 8,
                                             bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return data
    }

    @Test(arguments: ["plain", "two lines", "hollow", "turned", "tipped", "shadow and border", "spaced"])
    func turnedIntoAPathTheyLookTheSameInTheSamePlace(_ kind: String) throws {
        WordShapeReader.lend()
        var layer = Self.words(kind == "two lines" ? "It all\nclicks" : "8 clicks,") {
            if kind == "hollow" { $0.hollow = 0.03 }
            if kind == "spaced" { $0.tracking = 0.1 }
            if kind == "two lines" { $0.alignment = .center }
        }
        if kind == "spaced", let text = layer.text { layer.frame.size = TextBlockMetrics.frameSize(for: text, maxWidth: 900) }
        if kind == "turned" { layer.transform.rotation = 0.3 }
        if kind == "tipped" { layer.turn3D = LayerTurn3D(rotationX: 20, rotationY: -30) }
        if kind == "shadow and border" {
            layer.style.shadows = [ShadowStyle(radius: 6, offset: CGSize(width: 4, height: 6), colorHex: "#000000", opacity: 0.5)]
            layer.style.effects.append(.border(BorderEffect(width: 3)))
        }
        #expect(layer.canTurnIntoPath)
        let turned = try #require(layer.wordsTurnedIntoPath())
        #expect(turned.path != nil && turned.id == layer.id && turned.style == layer.style)
        let a = try Self.pixels(layer), b = try Self.pixels(turned)
        // The system draws live letters a hair fat (its font smoothing) and
        // snaps each to a fraction of a pixel, which a path is not given, so
        // the last pixel of an edge may differ and nothing more: hardly a
        // pixel is something the words had not within a pixel of it.
        let w = 480, h = 260
        var moved = 0, inked = 0, ink = (0.0, 0.0), across = (0.0, 0.0), down = (0.0, 0.0)
        for y in 1..<(h - 1) { for x in 1..<(w - 1) {
            let at = (y * w + x) * 4 + 3
            let near = (-1...1).flatMap { dy in (-1...1).map { dx in Int(a[at + (dy * w + dx) * 4]) } }
            let is2 = Int(b[at])
            if is2 > (near.max() ?? 0) + 24 || is2 < (near.min() ?? 0) - 24 { moved += 1 }
            let (p, q) = (Double(a[at]), Double(b[at]))
            ink.0 += p; ink.1 += q
            if p > 128 { inked += 1 }
            across.0 += p * Double(x); across.1 += q * Double(x)
            down.0 += p * Double(y); down.1 += q * Double(y)
        } }
        let shift = CGSize(width: across.1 / ink.1 - across.0 / ink.0, height: down.1 / ink.1 - down.0 / ink.0)
        #expect(Double(moved) < Double(inked) * 0.01, "\(kind): \(moved) of \(inked)")
        #expect(abs(ink.1 / ink.0 - 1) < 0.1, "\(kind): \(ink)")
        #expect(abs(shift.width) < 0.5 && abs(shift.height) < 0.5, "\(kind): \(shift)")
    }

    @Test func turningIsOneStepKeepsTheBlockAndNamesItByItsWords() throws {
        WordShapeReader.lend()
        var document = PhotonzDocument(canvasSize: CGSize(width: 480, height: 260))
        var layer = Self.words("clicks.")
        layer.extrusion = .look(.satin, letterHeight: 58)
        document.addLayer(layer)
        var history = History(document: document)
        history.perform { $0.turnLayersIntoPath(ids: [layer.id]) }
        let turned = try #require(history.current.layer(id: layer.id))
        #expect(turned.path?.hasSeveralRings == true && turned.name == "clicks." && turned.extrusion == layer.extrusion)
        history.undo()
        #expect(history.current == document)
    }

    @Test func wordsAPathCannotLookLikeAreNotOffered() {
        WordShapeReader.lend()
        #expect(!Self.words("  ").canTurnIntoPath)
        #expect(!Self.words("two") { $0.plateHex = "#000000" }.canTurnIntoPath)
        #expect(!Self.words("two") { $0.runs = [TextStyledRun(location: 0, length: 1, style: .init(colorHex: "#FF0000"))] }
            .canTurnIntoPath)
        #expect(Self.words("two") { $0.runs = [TextStyledRun(location: 0, length: 1, style: .init(weightValue: 900))] }
            .canTurnIntoPath)
    }
}
