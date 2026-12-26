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

    static var sectionHelp: String {
        let menu = Experiments.shared.modelerEnabled ? "Layer > 3D Tools >" : "Layer >"
        return "A real 3D object, lit by the scene light: a model file, words and shapes "
        + "extruded with \(menu) New 3D Extrusion, or a picture or clip in a device from \(menu) Show in Device. "
        + "Show a picture or a clip on a model's surface."
    }

    var body: some View {
        if let layer = editorState.selectedLayerID.flatMap({ editorState.document?.layer(id: $0) }),
           let device = layer.drawnDevice {
            DeviceRows(layer: layer.id, device: device)
        } else if let layer = editorState.selectedLayerID.flatMap({ editorState.document?.layer(id: $0) }),
           layer.model == nil, let extrusion = layer.drawnExtrusion {
            ExtrusionRows(layer: layer.id, extrusion: extrusion)
        } else if let layer = editorState.selectedLayerID.flatMap({ editorState.document?.layer(id: $0) }),
                  let model = layer.model,
                  !model.materials.isEmpty || Experiments.shared.naturalMaterialsEnabled {
            let surface = surface(of: model), labels = editorState.surfaceLabels(of: model)
            VStack(alignment: .leading, spacing: 2) {
                if !model.materials.isEmpty {
                    VideoKit.DropdownRow(
                        label: "Surface", value: surface.map { labels[$0] ?? $0 } ?? Self.allSurfaces,
                        choices: (Experiments.shared.naturalMaterialsEnabled
                                  ? [.item(Self.allSurfaces, isOn: surface == nil) { chosenSurface = Self.allSurfaces },
                                     .divider] : [])
                            + model.materials.map { name in
                                .item(labels[name] ?? name, isOn: name == surface) { chosenSurface = name }
                            }
                            // A solid box's faces, which take words as well.
                            + (model.faceNames.isEmpty ? [] : [.divider])
                            + model.faceNames.map { name in
                                .item(name, isOn: name == surface) { chosenSurface = name }
                            })
                    .playtestField("Model Surface")
                    .panelHelp("A part of the model, by the name its file gives it.")
                }
                if let surface {
                    let shown = model.screen(for: surface)
                    let onFace = model.face(named: surface) != nil
                    let sources = onFace ? editorState.faceSources(for: layer.id)
                        : editorState.modelScreenSources(excluding: layer.id)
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
                if Experiments.shared.naturalMaterialsEnabled, surface.map({ model.face(named: $0) == nil }) ?? true {
                    ModelMaterialRow(layer: layer.id, model: model, surface: surface)
                    ModelerFinishRows(layer: layer.id, model: model, surface: surface,
                                      units: ModelerUnits(.millimetres))
                }
            }
            .padding(.horizontal, EditorChromeLayout.panelEdgeInset)
            .padding(.vertical, 6)
        }
    }

    static let allSurfaces = "All Surfaces"

    /// The surface the rows are about; nil is the whole model.
    private func surface(of model: ModelContent) -> String? {
        if chosenSurface == Self.allSurfaces || model.materials.isEmpty { return nil }
        if let chosenSurface, model.showSurfaces.contains(chosenSurface) { return chosenSurface }
        if let showing = model.screens?.first?.material { return showing }
        if let screen = model.materials.first(where: { $0.localizedCaseInsensitiveContains("screen") }) { return screen }
        return model.materials[0]
    }
}

/// A model's Finish: the real material a surface, or the whole model,
/// is made of, each with its swatch, or the file's own look (Next only).
struct ModelMaterialRow: View {
    @Environment(EditorState.self) private var editorState
    let layer: UUID
    let model: ModelContent
    /// Nil is the whole model.
    let surface: String?
    /// The whole model's row says Several when its surfaces wear different
    /// finishes of their own (the modelling view's Model section).
    var saysSeveral = false
    /// What Finish reads under a tile, a stone or a paint.
    static let fromPattern = "From Pattern"

    var body: some View {
        let whole = model.material(for: nil)
        let own = surface.flatMap { model.ownMaterial(for: $0) }
        let current = surface == nil ? whole : own
        // A surface with none of its own wears the whole model's.
        let unset = surface != nil && whole != nil ? "Same as Model" : "As Made"
        let several = saysSeveral && surface == nil
            && Set(model.materials.map { model.ownMaterial(for: $0) ?? whole }).count > 1
        // A tile or a stone is its own finish; one picked here takes its place.
        let hidden = !several && model.pattern(for: surface)?.hidesFinish == true
        FinishPickerRow(value: several ? "Several" : hidden ? Self.fromPattern
                            : current?.title ?? (surface != nil ? whole?.title : nil) ?? unset,
                        current: several || hidden ? nil : current ?? (surface != nil ? whole : nil),
                        unset: unset, isUnset: current == nil) { material in
            editorState.setModelMaterial(layer: layer, surface: surface, material: material)
        }
        .panelHelp("What the surface is made of, drawn in full under a real light. As Made keeps the file's own look.")
    }
}

/// Finish on the parts picked in the modelling view: every surface of theirs
/// at once, and nothing else of the model.
struct ModelPartMaterialRow: View {
    @Environment(EditorState.self) private var editorState
    let layer: UUID
    let model: ModelContent
    let surfaces: [String]

    var body: some View {
        let own = Set(surfaces.map { model.ownMaterial(for: $0) })
        let whole = model.material(for: nil)
        let unset = whole == nil ? "As Made" : "Same as Model"
        let current = own.count == 1 ? own.first.flatMap { $0 } : nil
        // A part with nothing of its own shows the whole model's, by name.
        let shows = current ?? (own == [nil] ? whole : nil)
        let across = model.pattern(across: surfaces)
        let hidden = own.count == 1 && !across.several && across.pattern?.hidesFinish == true
        FinishPickerRow(value: own.count > 1 ? "Several" : hidden ? ModelMaterialRow.fromPattern : shows?.title ?? unset,
                        current: hidden ? nil : shows,
                        unset: unset, isUnset: own == [nil]) { material in
            editorState.setModelMaterial(layer: layer, surfaces: surfaces, material: material)
        }
        .panelHelp("What this part is made of. The rest of the model keeps its own.")
    }
}

extension EditorState {

    /// Dresses every one of `surfaces` in `material`, or takes theirs off,
    /// as one undo step.
    func setModelMaterial(layer: UUID, surfaces: [String], material: NaturalMaterial?) {
        guard var model = document?.layer(id: layer)?.model else { return }
        let before = model
        for surface in surfaces { model.wear(material, on: surface, showing: true) }
        guard model != before else { return }
        perform { $0.updateLayer(id: layer) { $0.model = model } }
    }

    /// Dresses `surface` of the model `layer` (the whole model with nil) in
    /// `material`, or takes it off, as one undo step.
    func setModelMaterial(layer: UUID, surface: String?, material: NaturalMaterial?) {
        let call = AgentModelScreenCall(layer: layer.uuidString, surface: surface, show: nil, touchesScreen: false,
                                        material: .some(material))
        guard var probe = document, case .success = probe.agentSetModel(call), probe != document else { return }
        perform { doc in _ = doc.agentSetModel(call) }
    }
}

extension EditorState {

    /// What each surface of `model` reads as (`ModelSurfaceLabel`): a
    /// modelled solid's faces as the modelling view names them. Worked out
    /// once for each file the model is written to.
    func surfaceLabels(of model: ModelContent) -> [String: String] {
        guard let modeled = model.modeled, ModelSurfaceLabel.needsBody(model.materials) else {
            return ModelSurfaceLabel.labels(model.materials, in: nil)
        }
        let parts = modeled.partTree.parts.map(\.name)
        if let kept = modelerBodies.labels, kept.asset == model.asset, kept.parts == parts { return kept.labels }
        let labels = ModelSurfaceLabel.labels(model.materials, in: assembledModel(modeled).body, parts: parts)
        modelerBodies.labels = (model.asset, parts, labels)
        return labels
    }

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

/// A picture or clip in a device, in the Model section: which device, its
/// finish, and how the picture fits the screen (`DeviceFrame.swift`). Turning
/// it is the 3D handles' and the keys' job, as for any model.
private struct DeviceRows: View {
    @Environment(EditorState.self) private var editorState
    let layer: UUID
    let device: DeviceFrame

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            VideoKit.DropdownRow(
                label: "Device", value: device.kind.title,
                choices: DeviceKind.allCases.map { kind in
                    .item(kind.title, isOn: kind == device.kind) { change { $0.kind = kind } }
                })
            .playtestField("Model Device")
            .panelHelp("The device the picture is shown in.")
            VideoKit.DropdownRow(
                label: "Finish", value: device.finish.title,
                choices: DeviceFinish.allCases.map { finish in
                    .item(finish.title, isOn: finish == device.finish) { change { $0.finish = finish } }
                })
            .playtestField("Model Device Finish")
            .panelHelp("The colour of its body.")
            let automatic = "Automatic"
            VideoKit.DropdownRow(
                label: "Screen", value: device.fit?.title ?? automatic,
                choices: [.item(automatic, isOn: device.fit == nil) { change { $0.fit = nil } }, .divider]
                    + ScreenFit.allCases.map { fit in
                        .item(fit.title, isOn: fit == device.fit) { change { $0.fit = fit } }
                    })
            .playtestField("Model Device Screen")
            .panelHelp("Fill keeps the picture's middle and cuts its edges; Fit shows it whole with black bars.")
        }
        .padding(.horizontal, EditorChromeLayout.panelEdgeInset)
        .padding(.vertical, 6)
    }

    private func change(_ edit: (inout DeviceFrame) -> Void) {
        var changed = device
        edit(&changed)
        editorState.setDevice(changed, on: layer)
    }
}

/// An extruded layer's rows in the Model section: how deep, how much bevel,
/// and its finish (`LayerExtrusion.swift`).
private struct ExtrusionRows: View {
    @Environment(EditorState.self) private var editorState
    let layer: UUID
    let extrusion: Extrusion

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            length("Depth", extrusion.depth, floor: 1, ceiling: CGFloat(Extrusion.deepest), step: 5) { value in
                editorState.changeExtrusion(of: layer) { $0.depth = value }
            }
            .panelHelp("How far the block goes back.")
            length("Bevel", extrusion.bevel, floor: 0, ceiling: CGFloat(extrusion.depth / 2), step: 1) { value in
                editorState.changeExtrusion(of: layer) { $0.bevel = value }
            }
            .panelHelp("How far the edge reaches into the front and back.")
            VideoKit.DropdownRow(
                label: "Edge", value: extrusion.edge.title,
                choices: ExtrusionEdge.allCases.map { edge in
                    .item(edge.title, isOn: edge == extrusion.edge) {
                        editorState.changeExtrusion(of: layer) { $0.edge = edge }
                    }
                })
            .playtestField("Model Edge")
            .panelHelp("A chamfer catches one crisp line of light; round, a soft band.")
            // The four restrained looks first; the older three below a line;
            // then the real materials, family by family, each with its swatch.
            let older = ExtrusionFinish.allCases.filter { !ExtrusionFinish.looks.contains($0) }
            VideoKit.DropdownRow(
                label: "Finish", value: extrusion.material?.title ?? extrusion.finish.title,
                choices: ExtrusionFinish.looks.map { finishItem($0) } + [.divider] + older.map { finishItem($0) }
                    + materialChoices)
            .playtestField("Model Finish")
            .panelHelp("How the surface catches the light. A real material is drawn in full under a real light.")
            // Fur, plush and felt: how their strands grow.
            if let look = extrusion.fibreLook {
                fibre("Length", look.length, help: "How long the strands are.") { $0.length = $1 }
                fibre("Density", look.density, help: "How close together the strands grow.") { $0.density = $1 }
                fibre("Curl", look.curl, help: "How much each strand curls.") { $0.curl = $1 }
                fibre("Clumping", look.clumping, help: "How much the strands gather into tufts.") { $0.clumping = $1 }
                fibre("Variation", look.variation, help: "How much one strand's colour differs from the next.") {
                    $0.variation = $1
                }
            }
        }
        .padding(.horizontal, EditorChromeLayout.panelEdgeInset)
        .padding(.vertical, 6)
    }

    private func finishItem(_ finish: ExtrusionFinish) -> VideoKit.Choice {
        .item(finish.title, isOn: extrusion.material == nil && finish == extrusion.finish) {
            editorState.changeExtrusion(of: layer) {
                $0.material = nil
                $0.finish = finish
            }
        }
    }

    /// The real materials under a heading for each family (Next only).
    private var materialChoices: [VideoKit.Choice] {
        guard Experiments.shared.naturalMaterialsEnabled else { return [] }
        let swatches = MaterialSwatches.shared
        return NaturalMaterial.Family.allCases.flatMap { family -> [VideoKit.Choice] in
            [.divider, .heading(family.title)] + NaturalMaterial.allCases.filter { $0.family == family }.map { material in
                .item(material.title, isOn: extrusion.material == material,
                      image: swatches.image(for: material)) {
                    editorState.changeExtrusion(of: layer) { $0.wear(material) }
                }
            }
        }
    }

    /// One of a material's fibre controls, as a percentage.
    private func fibre(_ title: String, _ amount: Double, help: String,
                       set: @escaping (inout FibreLook, Double) -> Void) -> some View {
        let shown = (amount * 100).rounded()
        func apply(_ percent: Double) {
            editorState.changeExtrusion(of: layer) { e in
                guard var look = e.fibreLook else { return }
                set(&look, min(max(percent / 100, 0), 1))
                e.fibres = look
            }
        }
        return HStack(spacing: 4) {
            Color.clear.frame(width: 18, height: 18)
            PanelNumberField(
                showing: .number(SpaceRowText.text(shown)),
                label: title,
                suffix: "%",
                width: .flexible(least: 60),
                floor: 0,
                ceiling: 100,
                playtest: (title, "Model"),
                stepEach: { direction, coarse in apply(shown + Double(direction) * (coarse ? 25 : 5)) },
                spell: { SpaceRowText.text(Double($0)) },
                look: .well,
                land: { typed in
                    apply(Double(typed))
                    return nil
                })
                .frame(maxWidth: .infinity)
                .panelReadout(SpaceRowText.text(shown))
                .playtestField("Model \(title) Value")
        }
        .frame(minHeight: 24)
        .playtestField("Model \(title)")
        .panelHelp(help)
    }

    private func length(_ title: String, _ value: Double, floor: CGFloat, ceiling: CGFloat, step: Double,
                        set: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 4) {
            Color.clear.frame(width: 18, height: 18)
            PanelNumberField(
                showing: .number(SpaceRowText.text(value)),
                label: title,
                suffix: "px",
                width: .flexible(least: 60),
                floor: floor,
                ceiling: ceiling,
                playtest: (title, "Model"),
                stepEach: { direction, coarse in
                    set(value + Double(direction) * (coarse ? step * 5 : step))
                },
                spell: { SpaceRowText.text(Double($0)) },
                look: .well,
                land: { typed in
                    set(Double(typed))
                    return nil
                })
                .frame(maxWidth: .infinity)
                .panelReadout(SpaceRowText.text(value))
                .playtestField("Model \(title) Value")
        }
        .frame(minHeight: 24)
        .playtestField("Model \(title)")
    }
}
