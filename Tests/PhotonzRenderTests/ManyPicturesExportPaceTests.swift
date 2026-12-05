import CoreGraphics
import CoreVideo
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// An export draws every picture in the edit once a frame, for thousands of
/// frames, through one renderer. Each stored picture has to reach Core Image
/// once and stay there: wrapped afresh every frame, Core Image kept a new copy
/// of it on the GPU every time and never let the old ones go, and the search
/// it runs over its copies for every in-between picture grew with them. The
/// take 2 Photonz reel (262 rebuilt pieces, lit, on a moving camera) drew a
/// frame in half a second until about 12 seconds in, then each frame slower
/// than the last, past five seconds a frame within twelve frames, and never
/// finished (task an-edit-with-lit-props-exports-at-an-even-pace-f, measured
/// 2026-12-05: GPU surfaces climbing about 26 a frame to 16,000).
@Suite("An export of many pictures keeps its pace")
struct ManyPicturesExportPaceTests {

    private static func solid(_ index: Int) -> CGImage {
        let side = 24
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                bytesPerRow: side * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: CGFloat(index % 7) / 7, green: CGFloat(index % 5) / 5,
                                     blue: CGFloat(index % 3) / 3, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        return context.makeImage()!
    }

    /// A lit edit of `count` small pictures, each its own bitmap, laid out in
    /// a grid and nudged `step` points to the right: one frame of a move.
    private static func edit(_ refs: [ImageRef], step: Int) -> PhotonzDocument {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 480, height: 320))
        doc.light = SceneLight()
        for (index, ref) in refs.enumerated() {
            let x = CGFloat((index % 16) * 28 + step), y = CGFloat((index / 16) * 28 + 4)
            doc.addLayer(Layer(name: "Piece \(index)", content: .image(ref),
                               frame: CGRect(x: x, y: y, width: 24, height: 24)))
        }
        return doc
    }

    private static func movieBuffer(width: Int, height: Int) -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        return buffer!
    }

    @Test("Each picture of a lit 160 piece edit is handed to Core Image once, not once a frame")
    func eachPictureIsWrappedOnce() {
        let store = ImageStore()
        let refs = (0..<160).map { store.register(Self.solid($0)) }
        let renderer = DocumentRenderer()
        let buffer = Self.movieBuffer(width: 480, height: 320)

        #expect(renderer.render(Self.edit(refs, step: 0), store: store, scale: 1, into: buffer))
        let afterFirst = renderer.wrapsMade
        #expect(afterFirst >= refs.count, "the first frame wraps every picture it draws")
        for frame in 1..<24 {
            renderer.render(Self.edit(refs, step: frame), store: store, scale: 1, into: buffer)
        }
        #expect(renderer.wrapsMade == afterFirst,
                "23 more frames of the same pictures wrapped \(renderer.wrapsMade - afterFirst) of them again")
    }

    @Test("A picture the store lets go of is let go of by the renderer too")
    func aDroppedPictureIsNotHeld() {
        let store = ImageStore()
        let refs = (0..<64).map { store.register(Self.solid($0)) }
        let renderer = DocumentRenderer()
        let buffer = Self.movieBuffer(width: 480, height: 320)
        renderer.render(Self.edit(refs, step: 0), store: store, scale: 1, into: buffer)
        #expect(renderer.wrapCount == refs.count)

        // Half the pictures leave the store and the edit; a new one comes in,
        // which is the miss that tidies up.
        for ref in refs.prefix(32) { store.remove(ref) }
        let fresh = store.register(Self.solid(99))
        renderer.render(Self.edit(Array(refs.suffix(32)) + [fresh], step: 1), store: store,
                        scale: 1, into: buffer)
        #expect(renderer.wrapCount == 33)
    }
}
