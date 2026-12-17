import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// An inner glow or inner shadow on a shape that has only an outline still
/// lands across the shape's INSIDE, the way it does on the same shape filled.
///
/// The user, 2026-12-16: "if i apply an inner glow to an object without a fill,
/// it doesn't appear. (for example a rectangle)". The inner cast used to be
/// clipped to what the layer painted, which for an outline is a 2 point line,
/// so the glow came out a hairline nobody could see. A closed shape's inner
/// effects now read off its whole outline, as Photoshop does for a shape whose
/// fill is at nought; what has no inside (an open path, a line, an arrow,
/// words, a picture) keeps reading off what it paints.
@Suite("Inner effects on a shape with no fill")
struct UnfilledInnerGlowRenderTests {

    private let canvas = CGSize(width: 240, height: 200)
    private let box = CGRect(x: 60, y: 50, width: 120, height: 100)

    private struct Pixels {
        let width: Int, height: Int
        let data: [UInt8]
        func at(_ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int, a: Int) {
            let i = (y * width + x) * 4
            return (Int(data[i]), Int(data[i + 1]), Int(data[i + 2]), Int(data[i + 3]))
        }
    }

    private func pixels(_ image: CGImage) -> Pixels {
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = CGContext(data: &data, width: image.width, height: image.height,
                                bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Pixels(width: image.width, height: image.height, data: data)
    }

    private func render(_ layers: [Layer], store: ImageStore = ImageStore()) -> Pixels {
        var doc = PhotonzDocument(canvasSize: canvas)
        for layer in layers { doc.addLayer(layer) }
        return pixels(DocumentRenderer().render(doc, store: store)!)
    }

    /// The glow a person gets: Effects, Glow, Kind turned to Inner.
    private static let innerGlow = LayerEffect.glow(GlowEffect(kind: .inner))
    /// And the inner shadow, at the numbers it is born with.
    private static let innerShadow = LayerEffect.shadow(ShadowStyle(kind: .inner))

    private func styled(_ effects: [LayerEffect]) -> LayerStyle {
        var style = LayerStyle()
        style.effects = effects
        return style
    }

    /// A box, oval or round-cornered box with a 2 point outline and whatever
    /// fill is asked for (nil: none).
    private func shape(_ kind: AnnotationShape, corner: CGFloat = 0, fill: String? = nil,
                       effects: [LayerEffect]) -> Layer {
        Layer(name: "Shape",
              content: .annotation(AnnotationContent(shape: kind, strokeWidth: 2,
                                                     colorHex: "#FF3B30",
                                                     start: .zero,
                                                     end: CGPoint(x: box.width, y: box.height),
                                                     cornerRadii: CornerRadii(corner),
                                                     fillColorHex: fill)),
              frame: box, style: styled(effects))
    }

    /// A Pen path round the box's four corners, closed or left open at the
    /// top (a U), with no fill.
    private func penPath(closed: Bool, fill: Paint? = nil, effects: [LayerEffect]) -> Layer {
        let corners = closed
            ? [CGPoint(x: 0, y: 0), CGPoint(x: box.width, y: 0),
               CGPoint(x: box.width, y: box.height), CGPoint(x: 0, y: box.height)]
            : [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: box.height),
               CGPoint(x: box.width, y: box.height), CGPoint(x: box.width, y: 0)]
        return Layer(name: "Path",
                     content: .path(PathContent(anchors: corners.map { PathAnchor(point: $0) },
                                                isClosed: closed, strokeWidth: 2,
                                                strokePosition: .inside, fill: fill)),
                     frame: box, style: styled(effects))
    }

    /// How much of the inside, away from the outline, the effect lights: the
    /// share of pixels in a band 4 to 10 points in from the edge, along the
    /// middle of each side, that are clearly painted. The glow a person gets
    /// (size 6, softness 10) has faded by 12.
    private func edgeBandCoverage(_ p: Pixels) -> Double {
        var lit = 0, total = 0
        for d in 4...10 {
            let points = [(Int(box.minX) + d, Int(box.midY)), (Int(box.maxX) - 1 - d, Int(box.midY)),
                          (Int(box.midX), Int(box.minY) + d), (Int(box.midX), Int(box.maxY) - 1 - d)]
            for (x, y) in points {
                total += 1
                if p.at(x, y).a > 60 { lit += 1 }
            }
        }
        return Double(lit) / Double(total)
    }

    private func middleAlpha(_ p: Pixels) -> Int { p.at(Int(box.midX), Int(box.midY)).a }

    /// Outside the outline, three points out on every side: still clear.
    private func clearOutside(_ p: Pixels) -> Bool {
        [p.at(Int(box.minX) - 3, Int(box.midY)), p.at(Int(box.maxX) + 3, Int(box.midY)),
         p.at(Int(box.midX), Int(box.minY) - 3), p.at(Int(box.midX), Int(box.maxY) + 3)]
            .allSatisfy { $0.a < 12 }
    }

    private func maxDifference(_ a: Pixels, _ b: Pixels) -> Int {
        zip(a.data, b.data).map { abs(Int($0) - Int($1)) }.max() ?? 0
    }

    @Test("An inner glow on an outline-only box glows inward across its inside",
          arguments: [AnnotationShape.rectangle, .ellipse])
    func unfilledShapeGlowsInside(_ kind: AnnotationShape) {
        let p = render([shape(kind, effects: [Self.innerGlow])])
        #expect(edgeBandCoverage(p) > 0.9, "the band inside the edge is lit")
        // The glow is the glow's colour, a clear blue, not the outline's red.
        let inside = p.at(Int(box.minX) + 5, Int(box.midY))
        #expect(inside.b > inside.r && inside.a > 100)
        // The middle is left clear, so what is behind shows through.
        #expect(middleAlpha(p) < 12)
        #expect(clearOutside(p))
    }

    @Test("A round-cornered box with no fill glows inside too")
    func roundedBoxGlowsInside() {
        let p = render([shape(.rectangle, corner: 24, effects: [Self.innerGlow])])
        #expect(edgeBandCoverage(p) > 0.9)
        #expect(middleAlpha(p) < 12)
        // The very corner of the box is OUTSIDE the rounded outline: the glow
        // follows the curve rather than filling the square corner.
        #expect(p.at(Int(box.minX) + 2, Int(box.minY) + 2).a < 12)
        #expect(clearOutside(p))
    }

    @Test("A closed Pen path with no fill glows inside")
    func closedPenPathGlowsInside() {
        let p = render([penPath(closed: true, fill: nil, effects: [Self.innerGlow])])
        #expect(edgeBandCoverage(p) > 0.9)
        #expect(middleAlpha(p) < 12)
        #expect(clearOutside(p))
    }

    @Test("An inner shadow on an outline-only box falls inside it")
    func unfilledBoxTakesAnInnerShadow() {
        let p = render([shape(.rectangle, effects: [Self.innerShadow])])
        // The shadow is thrown down by 4 points, so it gathers under the TOP
        // edge, inside the box.
        let underTop = p.at(Int(box.midX), Int(box.minY) + 5)
        #expect(underTop.a > 40, "the shadow lands inside, under the top edge")
        #expect(middleAlpha(p) < 12)
        #expect(clearOutside(p))
    }

    @Test("A fill at nought opacity and no fill at all glow the same")
    func clearFillMatchesNoFill() {
        let none = render([shape(.rectangle, effects: [Self.innerGlow])])
        let clear = render([shape(.rectangle, fill: "#FFFFFF00", effects: [Self.innerGlow])])
        #expect(maxDifference(none, clear) <= 2)
        let clearPath = render([penPath(closed: true, fill: Paint(hex: "#FFFFFF00"),
                                        effects: [Self.innerGlow])])
        let nonePath = render([penPath(closed: true, fill: nil, effects: [Self.innerGlow])])
        #expect(maxDifference(nonePath, clearPath) <= 2)
    }

    @Test("A filled box's inner glow covers only the box, exactly as before")
    func filledBoxIsUnchanged() {
        let p = render([shape(.rectangle, fill: "#FF0000", effects: [Self.innerGlow])])
        // Lit at the edge, red in the middle, nothing outside.
        let edge = p.at(Int(box.minX) + 4, Int(box.midY))
        #expect(edge.b > 120)
        let middle = p.at(Int(box.midX), Int(box.midY))
        #expect(middle.r > 200 && middle.b < 60 && middle.a > 250)
        #expect(clearOutside(p))
    }

    @Test("An open Pen path has no inside, so nothing lands between its arms")
    func openPathKeepsReadingItsStroke() {
        let p = render([penPath(closed: false, fill: nil, effects: [Self.innerGlow])])
        #expect(edgeBandCoverage(p) < 0.1)
        #expect(middleAlpha(p) < 12)
    }

    @Test("A line and an arrow have no inside and gain nothing beside them",
          arguments: [AnnotationShape.line, .arrow])
    func linesAreUnchanged(_ kind: AnnotationShape) {
        let layer = Layer(name: "Line",
                          content: .annotation(AnnotationContent(shape: kind, strokeWidth: 2,
                                                                 colorHex: "#FF3B30",
                                                                 start: CGPoint(x: 0, y: 0),
                                                                 end: CGPoint(x: box.width,
                                                                              y: box.height))),
                          frame: box, style: styled([Self.innerGlow]))
        let p = render([layer])
        // Well off the diagonal: the box's other two corners.
        #expect(p.at(Int(box.maxX) - 10, Int(box.minY) + 10).a < 12)
        #expect(p.at(Int(box.minX) + 10, Int(box.maxY) - 10).a < 12)
    }

    @Test("A picture with a clear hole keeps its inner glow off the hole")
    func pictureIsUnchanged() {
        // A 120 by 100 frame of green with a clear middle.
        let w = Int(box.width), h = Int(box.height)
        var data = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w where x < 8 || x >= w - 8 || y < 8 || y >= h - 8 {
                let i = (y * w + x) * 4
                data[i + 1] = 255
                data[i + 3] = 255
            }
        }
        let context = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8,
                                bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let store = ImageStore()
        let ref = store.register(context.makeImage()!)
        let p = render([Layer(name: "Picture", content: .image(ref), frame: box,
                              style: styled([Self.innerGlow]))], store: store)
        // Inside the hole, past the green frame, nothing is lit.
        #expect(p.at(Int(box.minX) + 14, Int(box.midY)).a < 12)
        #expect(middleAlpha(p) < 12)
    }
}
