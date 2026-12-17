import Foundation

/// A photo let go on the modelling view. On the model it becomes the
/// material the model wears, a photo pattern (`MaterialPattern.Kind.photo`)
/// read where the file is: on the face under the pointer when that face is
/// picked, else on the whole model, as the Pattern rows act on what is
/// picked. On empty space it is a blueprint to trace, as it always was.
public enum ModelerPhotoDrop {

    public enum Target: Hashable, Sendable {
        case blueprint
        case model
        case face(Int)
    }

    /// The material an undressed model takes under a photo: matte and
    /// plain, so the photo's own colour, relief and polish carry it.
    public static let base: NaturalMaterial = .rawWood

    /// Where a photo goes: `hitFace` is the face under the pointer, nil on
    /// empty space; `hasModel` says the solid is a layer that can wear one.
    public static func target(hitFace: Int?, pickedFaces: Set<Int>, hasModel: Bool) -> Target {
        guard let hitFace, hasModel else { return .blueprint }
        return pickedFaces.contains(hitFace) ? .face(hitFace) : .model
    }

    /// What a photo at `photo` (a full path) lays on `surface` of `content`
    /// (nil, the whole model): a material to wear first when it wears none,
    /// nil to keep its own, and the pattern change that makes it the photo.
    public static func dressing(_ content: ModelContent, photo: String,
                                surface: String?) -> (material: NaturalMaterial?, change: MaterialPattern.Change) {
        var change = MaterialPattern.Change()
        change.kind = .photo
        change.photo = photo
        return (content.material(for: surface) == nil ? base : nil, change)
    }

    /// Whether a file is a picture a photo material can be read from.
    public static func isPhoto(_ url: URL) -> Bool {
        pictureExtensions.contains(url.pathExtension.lowercased())
    }

    static let pictureExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "tif", "tiff", "webp", "bmp", "gif"]
}
