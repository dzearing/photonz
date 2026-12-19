import CoreGraphics
import Foundation
import PhotonzCore

/// The untouched page a new picture starts as: one opaque white image over
/// the whole canvas, with nothing done to it. Behind a swept floor it is no
/// backdrop anybody chose, so the sweep runs up over it as the studio's own
/// paper does (`DocumentRenderer.realLightImage`); left as the set it stood behind
/// a dark floor as a white wall with a hard line where the two met.
enum BlankPage {
    static func isOne(_ layer: Layer, canvas: CGSize, store: ImageStore) -> Bool {
        guard case let .image(ref) = layer.content, layer.style.isPlain, layer.transform.isIdentity,
              layer.frame.insetBy(dx: -0.5, dy: -0.5).contains(CGRect(origin: .zero, size: canvas)),
              let image = store.image(for: ref) else { return false }
        return Memo.shared.isWhite(image)
    }

    /// Whether every pixel is opaque white.
    static func isWhite(_ image: CGImage) -> Bool {
        let w = image.width, h = image.height
        guard w > 0, h > 0,
              let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
        // Over black, so a clear pixel is not a white one.
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = context.data else { return false }
        let bytes = UnsafeRawBufferPointer(start: data, count: w * h)
        return bytes.allSatisfy { $0 == 255 }
    }

    /// Asked once of each picture: reading a page's every pixel takes
    /// milliseconds, and a playing video asks for every frame.
    private final class Memo: @unchecked Sendable {
        static let shared = Memo()
        private let lock = NSLock()
        private let known = NSMapTable<CGImage, NSNumber>.weakToStrongObjects()

        func isWhite(_ image: CGImage) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if let hit = known.object(forKey: image) { return hit.boolValue }
            let white = BlankPage.isWhite(image)
            known.setObject(NSNumber(value: white), forKey: image)
            return white
        }
    }
}
