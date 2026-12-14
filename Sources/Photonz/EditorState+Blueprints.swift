import AppKit
import ImageIO
import PhotonzCore
import PhotonzRender
import UniformTypeIdentifiers

// MARK: - Blueprints in the modelling view
//
// The document's reference drawings (`ModelerBlueprint`): added from a file
// dropped on a viewport, View ▸ Blueprints ▸ Add Blueprint…, or an agent's
// set_blueprint; sized, moved, faded, locked and taken away, each one step
// to undo. The pixels go in the image store; the document keeps the ref.

extension EditorState {

    /// Why a blueprint could not be added.
    struct BlueprintFailure: Error {
        var words: String
    }

    /// The longest side a blueprint is kept at: a 4K drawing as it is, a
    /// bigger scan brought down to it, so four of them stay light on memory.
    static let blueprintLongestSide = 4096

    /// The picture in `url`, brought down to `blueprintLongestSide` at most.
    static func blueprintPicture(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: blueprintLongestSide,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// True for a file a blueprint can be made from.
    static func isBlueprintPicture(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .image)
    }

    /// Adds the picture in `url` as a blueprint, placed by `place` (the
    /// viewport it was dropped on decides where it stands), one undo step.
    @discardableResult
    func addBlueprint(from url: URL, place: (ImageRef, String) -> ModelerBlueprint) throws -> ModelerBlueprint {
        guard document != nil else { throw BlueprintFailure(words: "no document is open.") }
        guard let picture = Self.blueprintPicture(at: url) else {
            throw BlueprintFailure(words: "\(url.lastPathComponent) is not a picture.")
        }
        let ref = store.register(picture)
        let blueprint = place(ref, url.lastPathComponent)
        perform { $0.addBlueprint(blueprint) }
        return blueprint
    }

    /// Changes the blueprint `id`, one undo step; false when there is none
    /// or nothing changed.
    @discardableResult
    func changeBlueprint(_ id: UUID, _ change: (inout ModelerBlueprint) -> Void) -> Bool {
        guard var blueprint = document?.blueprint(id: id) else { return false }
        let before = blueprint
        change(&blueprint)
        guard blueprint != before else { return false }
        let settled = blueprint
        perform { $0.updateBlueprint(id: id) { $0 = settled } }
        return true
    }

    /// Takes the blueprint `id` away, one undo step.
    @discardableResult
    func removeBlueprint(_ id: UUID) -> Bool {
        guard document?.blueprint(id: id) != nil else { return false }
        perform { $0.removeBlueprint(id: id) }
        return true
    }
}
