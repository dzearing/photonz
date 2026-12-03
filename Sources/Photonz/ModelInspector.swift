import PhotonzCore
import SwiftUI

/// **Model**: what a 3D model layer shows on its surfaces (`ModelLayer.swift`).
/// Pick a surface (a laptop's Screen) and the picture or clip it shows. The
/// model is turned with the 3D handles and keys like any layer, so turning is
/// not here.
struct ModelInspector: View {
    @Environment(EditorState.self) private var editorState
    /// The surface the Shows row is about. Nil picks the first surface that
    /// shows something, else one named like a screen, else the first.
    @State private var chosenSurface: String?

    static let sectionHelp = "A real 3D object, lit by the scene light. Show a picture or a clip on one of its surfaces."

    var body: some View {
        if let layer = editorState.selectedLayerID.flatMap({ editorState.document?.layer(id: $0) }), let model = layer.model, !model.materials.isEmpty {
            let surface = surface(of: model)
            VStack(alignment: .leading, spacing: 2) {
                VideoKit.DropdownRow(
                    label: "Surface", value: surface,
                    choices: model.materials.map { name in
                        .item(name, isOn: name == surface) { chosenSurface = name }
                    })
                .playtestField("Model Surface")
                .panelHelp("A part of the model, by the name its file gives it.")
                let shown = model.screen(for: surface)
                let sources = editorState.modelScreenSources(excluding: layer.id)
                VideoKit.DropdownRow(
                    label: "Shows", value: sources.first { $0.id == shown }?.name ?? "Nothing",
                    choices: [.item("Nothing", isOn: shown == nil) {
                        editorState.setModelScreen(layer: layer.id, surface: surface, source: nil)
                    }] + (sources.isEmpty ? [] : [.divider]) + sources.map { source in
                        .item(source.name, isOn: source.id == shown) {
                            editorState.setModelScreen(layer: layer.id, surface: surface, source: source.id)
                        }
                    })
                .playtestField("Model Shows")
                .panelHelp("The picture or clip drawn on this surface, glowing like a screen.")
            }
            .padding(.horizontal, EditorChromeLayout.panelEdgeInset)
            .padding(.vertical, 6)
        }
    }

    private func surface(of model: ModelContent) -> String {
        if let chosenSurface, model.materials.contains(chosenSurface) { return chosenSurface }
        if let showing = model.screens?.first?.material { return showing }
        if let screen = model.materials.first(where: { $0.localizedCaseInsensitiveContains("screen") }) { return screen }
        return model.materials[0]
    }
}

extension EditorState {

    /// The layers a model's surface can show: pictures and clips, not models.
    func modelScreenSources(excluding id: UUID) -> [(id: UUID, name: String)] {
        (document?.flattenedLayers ?? []).compactMap { layer in
            guard layer.id != id, layer.model == nil, case .image = layer.content else { return nil }
            return (layer.id, layer.name)
        }
    }

    /// Shows `source` on `surface` of the model `layer`, or takes it off, as
    /// one undo step.
    func setModelScreen(layer: UUID, surface: String, source: UUID?) {
        let call = AgentModelScreenCall(layer: layer.uuidString, surface: surface, show: source?.uuidString)
        guard var probe = document, case .success = probe.agentSetModel(call), probe != document else { return }
        perform { doc in _ = doc.agentSetModel(call) }
    }
}
