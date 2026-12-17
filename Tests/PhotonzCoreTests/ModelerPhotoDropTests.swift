import Foundation
@testable import PhotonzCore
import Testing

/// A photo let go on the modelling view: on the model it becomes the model's
/// material (on a picked face, that face's), on empty space a blueprint to
/// trace, as before (`materials-go-on-any-part-of-a-model-and-lie-on-i`).
@Suite("Photo dropped in the modelling view")
struct ModelerPhotoDropTests {

    @Test func whereItGoesFollowsWhatIsUnderThePointerAndWhatIsPicked() {
        #expect(ModelerPhotoDrop.target(hitFace: nil, pickedFaces: [], hasModel: true) == .blueprint)
        #expect(ModelerPhotoDrop.target(hitFace: 4, pickedFaces: [], hasModel: true) == .model)
        #expect(ModelerPhotoDrop.target(hitFace: 4, pickedFaces: [7], hasModel: true) == .model)
        #expect(ModelerPhotoDrop.target(hitFace: 4, pickedFaces: [4, 7], hasModel: true) == .face(4))
        // A solid not saved to a layer yet has no material to wear.
        #expect(ModelerPhotoDrop.target(hitFace: 4, pickedFaces: [4], hasModel: false) == .blueprint)
    }

    @Test func anUndressedModelTakesAMatteBaseAndThePhoto() {
        let content = ModelContent(asset: ModelRef(fileExtension: "usdz"), materials: ["Body"])
        let (material, change) = ModelerPhotoDrop.dressing(content, photo: "/Users/me/oak.jpg", surface: nil)
        #expect(material == ModelerPhotoDrop.base)
        #expect(change.kind == .photo)
        #expect(change.photo == "/Users/me/oak.jpg")
        let pattern = change.applied(to: nil, on: material ?? .rawWood)
        #expect(pattern.kind == .photo && pattern.photo == "/Users/me/oak.jpg")
    }

    @Test func aDressedModelKeepsItsMaterialAndSize() {
        var content = ModelContent(asset: ModelRef(fileExtension: "usdz"), materials: ["Body", "Face3"])
        content.wear(.ceramic, on: nil)
        let (material, change) = ModelerPhotoDrop.dressing(content, photo: "/p/marble.jpg", surface: nil)
        #expect(material == nil, "the material it wears stays")
        #expect(change.photo == "/p/marble.jpg")
        // A face wearing the whole model's material still needs nothing new.
        let (onFace, _) = ModelerPhotoDrop.dressing(content, photo: "/p/marble.jpg", surface: "Face3")
        #expect(onFace == nil)
    }

    @Test func aPhotosOwnDetailReplacesTheMaterialsMadeDetail() {
        // The base's wood figure runs one way whatever the photo shows.
        let wood = NaturalMaterial.rawWood.material(tintHex: nil)
        #expect((wood.surface?.detailStrength ?? 0) > 0)
        let photo = MaterialPattern(kind: .photo, photo: "/p/stone.jpg")
        #expect(wood.laid(photo, placement: nil).surface?.detailStrength == 0)
    }

    @Test func onlyPictureFilesAreTaken() {
        #expect(ModelerPhotoDrop.isPhoto(URL(fileURLWithPath: "/a/b.JPG")))
        #expect(ModelerPhotoDrop.isPhoto(URL(fileURLWithPath: "/a/b.heic")))
        #expect(!ModelerPhotoDrop.isPhoto(URL(fileURLWithPath: "/a/b.usdz")))
    }
}
