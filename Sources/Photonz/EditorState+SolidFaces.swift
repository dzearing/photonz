import Foundation
import PhotonzCore

/// Words, a picture or a clip put ON a solid's face (`SolidFace.swift`):
/// Layer > Put on Face with the solid and the words picked, the solid's
/// right-click Put on Face, and the Model section's Surface and Shows rows
/// all land here, as set_model does for an agent.
extension EditorState {

    /// The picked solid that has faces and the one other picked layer that
    /// can go on one: what Layer > Put on Face acts on.
    var faceTargets: (solid: Layer, shown: Layer)? {
        guard let document, multiSelectedLayerIDs.count == 2 else { return nil }
        let picked = multiSelectedLayerIDs.compactMap { document.layer(id: $0) }
        guard let solid = picked.first(where: { !($0.model?.faceNames.isEmpty ?? true) }),
              let shown = picked.first(where: { $0.id != solid.id && $0.canGoOnAFace }) else { return nil }
        return (solid, shown)
    }

    var canPutPickedOnFace: Bool { faceTargets != nil }

    /// Layer > Put on Face: the picked words on `face` of the picked solid,
    /// where they lay over it, as one undo step. The solid stays picked.
    func putPickedOnFace(_ face: SolidFace) {
        guard let (solid, shown) = faceTargets else { return }
        setModelScreen(layer: solid.id, surface: face.title, source: shown.id)
        multiSelectedLayerIDs = []
        selectedLayerID = solid.id
    }

    /// Layer > Put on Face > No Face: the picked words off every face of
    /// the picked solid, shown as their own layer again, as one undo step.
    func takePickedOffFaces() {
        guard let (solid, shown) = faceTargets, let model = solid.model else { return }
        for screen in model.screens ?? [] where screen.source == shown.id && model.face(named: screen.material) != nil {
            setModelScreen(layer: solid.id, surface: screen.material, source: nil)
        }
        multiSelectedLayerIDs = []
        selectedLayerID = solid.id
    }

    /// Every layer that can go on a face of the solid `id`, in the Layers
    /// list's order: words, pictures, clips and drawings.
    func faceSources(for id: UUID) -> [(id: UUID, name: String)] {
        (document?.flattenedLayers ?? []).compactMap { layer in
            guard layer.id != id, layer.canGoOnAFace else { return nil }
            return (layer.id, layer.name)
        }
    }

    /// The solid's right-click Put on Face: each face, and on it nothing or
    /// any layer that can go there, the one there now ticked. Empty for a
    /// layer with no faces.
    func putOnFaceRows(for id: UUID) -> [MenuRow] {
        guard let model = document?.layer(id: id)?.model, let faces = model.primitive?.faces, !faces.isEmpty
        else { return [] }
        let sources = faceSources(for: id)
        guard !sources.isEmpty || model.screens != nil else { return [] }
        return [.submenu("Put on Face", faces.map { face in
            let shown = model.screen(for: face.title)
            return .submenu(face.title, [.toggle("Nothing", isOn: shown == nil) {
                self.setModelScreen(layer: id, surface: face.title, source: nil)
            }] + (sources.isEmpty ? [] : [.separator]) + sources.map { source in
                .toggle(source.name, isOn: shown == source.id) {
                    self.setModelScreen(layer: id, surface: face.title, source: source.id)
                }
            })
        })]
    }
}
