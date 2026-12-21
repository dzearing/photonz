import Foundation
import PhotonzCore
import PhotonzRender

extension ModelerController {

    /// A photo let go on the model in a viewport becomes its material
    /// (`ModelerPhotoDrop`): on a picked face that face's, else the whole
    /// model's, one undo step. False when it landed on empty space, which
    /// makes it a blueprint as before.
    func dropPhoto(_ url: URL, along ray: ModelerRay) -> Bool {
        guard ModelerPhotoDrop.isPhoto(url), let editor else { return false }
        let model = layerID.flatMap { editor.document?.layer(id: $0)?.model }
        let hit = session.picker.surface(along: ray)?.face
        let picked = Set(session.picks.compactMap { pick -> Int? in if case .face(let f) = pick { f } else { nil } })
        let surface: String?
        switch ModelerPhotoDrop.target(hitFace: hit, pickedFaces: picked, hasModel: model != nil) {
        case .blueprint: return false
        case .model: surface = nil
        case .face(let f): surface = surfaceName("Face", f)
        }
        guard let layerID, model != nil else { return false }
        // Laid once it is ready, so the window never waits for a big photo.
        Task {
            await PhotoMaterialLibrary.shared.readied(url.path)
            guard let model = editor.document?.layer(id: layerID)?.model else { return }
            let (material, change) = ModelerPhotoDrop.dressing(model, photo: url.path, surface: surface)
            editor.setModelPattern(layer: layerID, surface: surface, change: change, material: material.map { .some($0) })
        }
        return true
    }
}
