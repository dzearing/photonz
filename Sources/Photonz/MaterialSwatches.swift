import AppKit
import PhotonzCore
import PhotonzRender

/// The small pictures of each real material the Finish list shows beside
/// its name (`MaterialSwatch`), drawn once by the real-light renderer off the
/// main thread the first time a list asks, and kept: sixteen pictures of
/// 44 pixels, about 120 KB.
@MainActor @Observable
final class MaterialSwatches {
    static let shared = MaterialSwatches()

    private(set) var images: [NaturalMaterial: NSImage] = [:]
    @ObservationIgnored private var asked = false

    /// The swatch for `material`, or nil until they are drawn (a moment
    /// after the first ask; the list redraws with them).
    func image(for material: NaturalMaterial) -> NSImage? {
        if !asked {
            asked = true
            Task.detached(priority: .utility) {
                let drawn = MaterialSwatch.render(pixels: 44)
                await MainActor.run { MaterialSwatches.shared.take(drawn) }
            }
        }
        return images[material]
    }

    private func take(_ drawn: [NaturalMaterial: CGImage]) {
        images = drawn.mapValues { NSImage(cgImage: $0, size: NSSize(width: 22, height: 22)) }
    }
}
