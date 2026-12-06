import CoreGraphics
import Foundation
import PhotonzCore
import Testing

/// Resize Image keeps a cropped picture showing the same part of itself
/// (task `resizing-a-video-to-4k-keeps-cropped-pictures-cr`).
///
/// A picture's crop is counted in the picture's OWN pixels, and a keyed crop
/// is a percent of the picture as drawn. Neither is a length on the canvas, so
/// a resize must leave both alone and only grow the box. Until 2026-12-06 a
/// resize doubled them too: a picture keyed 30% in from each side came out
/// cut 60% from each side, which is nothing at all, and a stored crop doubled
/// cut a region twice as big off the same pixels.
@Suite("Resizing keeps cropped pictures cropped the same")
struct ResizeKeepsCropsTests {

    static let hd = CGSize(width: 1920, height: 1080)
    static let uhd = CGSize(width: 3840, height: 2160)
    static let pixels = CGSize(width: 1600, height: 900)

    static func picture(frame: CGRect = CGRect(x: 100, y: 100, width: 800, height: 450),
                        crop: CGRect? = nil) -> Layer {
        var layer = Layer(name: "Picture", content: .image(ImageRef(pixelSize: pixels)), frame: frame)
        layer.crop = crop
        layer.time = LayerTime(inMS: 0, outMS: 10_000)
        return layer
    }

    static func doc(_ layers: [Layer]) -> PhotonzDocument {
        var doc = PhotonzDocument(canvasSize: hd)
        doc.layers = layers
        doc.durationMS = 10_000
        return doc
    }

    /// A picture with all four edges keyed in by `percent`.
    static func keyed(_ percent: Double) -> (PhotonzDocument, UUID) {
        var doc = doc([picture()])
        let id = doc.layers[0].id
        for edge in [MotionProperty.cropLeft, .cropTop, .cropRight, .cropBottom] {
            doc.setKeyedValue(.number(percent), layerID: id, .motion(edge), atDocumentTimeMS: 0)
        }
        return (doc, id)
    }

    static func posed(_ doc: PhotonzDocument, _ id: UUID, at ms: Int = 1_000) -> Layer? {
        doc.moved(toMotionTimeMS: ms).layer(id: id)
    }

    static func close(_ a: CGRect, _ b: CGRect, within slack: CGFloat = 0.01) -> Bool {
        abs(a.minX - b.minX) <= slack && abs(a.minY - b.minY) <= slack
            && abs(a.width - b.width) <= slack && abs(a.height - b.height) <= slack
    }

    static func doubled(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX * 2, y: r.minY * 2, width: r.width * 2, height: r.height * 2)
    }

    @Test("A picture keyed 30% in from each side shows the same part of itself at 4K, twice the size")
    func keyedCropUp() throws {
        let (doc, id) = Self.keyed(30)
        let before = try #require(Self.posed(doc, id))
        var big = doc
        big.resize(to: Self.uhd)
        let after = try #require(Self.posed(big, id))
        // The keys still say 30%.
        let left = try #require(big.layer(id: id)?.motions?.first { $0.property == .cropLeft })
        #expect(big.keyedValue(layerID: id, .motion(.cropLeft), atDocumentTimeMS: 1_000) == .number(30))
        #expect(left.to == .number(30) || left.stops?.allSatisfy { $0.value == .number(30) } == true)
        // What shows is the same pixels of the picture, in a box twice the size.
        #expect(Self.close(after.frame, Self.doubled(before.frame)))
        #expect(Self.close(after.crop ?? .null, before.crop ?? .zero))
        // 30% off each side of 1600x900 leaves the middle 40%.
        #expect(Self.close(after.crop ?? .null, CGRect(x: 480, y: 270, width: 640, height: 360)))
    }

    @Test("A picture with a stored crop keeps the same pixels and doubles its box")
    func storedCropUp() throws {
        let crop = CGRect(x: 400, y: 200, width: 800, height: 450)
        var doc = Self.doc([Self.picture(frame: CGRect(x: 200, y: 150, width: 400, height: 225), crop: crop)])
        let id = doc.layers[0].id
        doc.resize(to: Self.uhd)
        let after = try #require(doc.layer(id: id))
        #expect(after.crop == crop)
        #expect(after.frame == CGRect(x: 400, y: 300, width: 800, height: 450))
    }

    @Test("Down again, keyed and stored crops are where they started")
    func thereAndBack() throws {
        var (doc, id) = Self.keyed(30)
        let stored = Self.picture(frame: CGRect(x: 1000, y: 500, width: 400, height: 225),
                                  crop: CGRect(x: 400, y: 200, width: 800, height: 450))
        doc.layers.append(stored)
        let original = doc
        doc.resize(to: Self.uhd)
        doc.resize(to: Self.hd)
        #expect(doc.layer(id: stored.id)?.crop == stored.crop)
        #expect(doc.layer(id: stored.id)?.frame == stored.frame)
        #expect(doc.layer(id: id)?.motions == original.layer(id: id)?.motions)
        let posedThen = try #require(Self.posed(original, id))
        let posedNow = try #require(Self.posed(doc, id))
        #expect(Self.close(posedNow.frame, posedThen.frame))
        #expect(Self.close(posedNow.crop ?? .null, posedThen.crop ?? .zero))
    }

    @Test("A resize that changes the shape keeps keyed and stored crops as they were")
    func unevenResize() throws {
        var (doc, id) = Self.keyed(25)
        let stored = Self.picture(crop: CGRect(x: 100, y: 100, width: 1000, height: 500))
        doc.layers.append(stored)
        doc.resize(to: CGSize(width: 3840, height: 1080))
        #expect(doc.layer(id: stored.id)?.crop == stored.crop)
        #expect(doc.keyedValue(layerID: id, .motion(.cropTop), atDocumentTimeMS: 1_000) == .number(25))
        #expect(doc.keyedValue(layerID: id, .motion(.cropLeft), atDocumentTimeMS: 1_000) == .number(25))
        let posed = try #require(Self.posed(doc, id))
        // The box stretched 2x across only; the cut is still 25% each side.
        #expect(Self.close(posed.frame, CGRect(x: 600, y: 212.5, width: 800, height: 225)))
        #expect(Self.close(posed.crop ?? .null, CGRect(x: 400, y: 225, width: 800, height: 450)))
    }

    @Test("A picture inside a group keeps its crop through a resize too")
    func insideAGroup() throws {
        let crop = CGRect(x: 400, y: 200, width: 800, height: 450)
        let inner = Self.picture(frame: CGRect(x: 10, y: 10, width: 400, height: 225), crop: crop)
        var group = Layer(name: "Group", content: .group(GroupContent(children: [inner])),
                          frame: CGRect(x: 100, y: 100, width: 500, height: 300))
        group.time = LayerTime(inMS: 0, outMS: 10_000)
        var doc = Self.doc([group])
        doc.resize(to: Self.uhd)
        let after = try #require(doc.layers.first?.children.first)
        #expect(after.crop == crop)
        #expect(after.frame == CGRect(x: 20, y: 20, width: 800, height: 450))
    }

    @Test("Restating a picture in another unit keeps its crop in its own pixels")
    func rescaleKeepsPixelCrop() {
        let crop = CGRect(x: 400, y: 200, width: 800, height: 450)
        var layer = Self.picture(crop: crop)
        layer.motions = [LayerMotion(property: .cropLeft, from: .number(0), to: .number(30),
                                     timing: MotionTiming(startMS: 0, durationMS: 1_000),
                                     curve: .linear, repeats: .once)]
        let half = layer.rescaled(by: 0.5)
        #expect(half.crop == crop)
        #expect(half.motions?.first?.to == .number(30))
        #expect(half.frame == CGRect(x: 50, y: 50, width: 400, height: 225))
    }
}
