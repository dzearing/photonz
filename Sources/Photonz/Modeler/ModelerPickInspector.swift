import PhotonzCore
import SwiftUI

// MARK: - The panel while modelling
//
// While the modelling view is up the pick is a face, an edge or nothing in
// the model, so the panel says that (`modeler.html`, "The panel while
// modelling"): a section named Face, Edge or Model with the pick's human name
// at the right of its header (Front, Ridge, 10 faces), its size as numbers you
// type, and under it the Finish section with what the face is made of and the
// picture it shows. The picture layer's own sections (Opacity, Blending, Key
// It, Masked by, Corner Radius, Effects, Motion) come back with Done.
//
// What is said is worked out in PhotonzCore (`ModelerPickFacts`, tested); a
// typed size becomes push-pull steps there and lands through
// `ModelerController.setSize` as one undo step, the steps an agent's
// model_solid takes.

struct ModelerPickInspector: View {
    @Environment(EditorState.self) private var editorState

    /// The sections under Layers while modelling: Properties, once there is
    /// a model to say something about.
    @MainActor static func sections(_ modeler: ModelerController) -> [InspectorSectionID] {
        [.modelerPick]
    }

    /// Nothing picked: the model's Units section shows under its size, and
    /// on an empty model alone, so the unit can be set before drawing.
    @MainActor static func hasUnits(_ modeler: ModelerController) -> Bool {
        if modeler.skinFacts != nil { return false }
        if case .model = modeler.pickFacts { return true }
        return false
    }

    @MainActor static func isEmpty(_ modeler: ModelerController) -> Bool {
        if modeler.skinFacts != nil { return false }
        if case .model(let m) = modeler.pickFacts { return m.faces == 0 && m.surfaces == 0 }
        return false
    }

    /// A face or the whole model has a Finish once there is a layer to dress;
    /// an edge has none.
    @MainActor static func hasFinish(_ modeler: ModelerController) -> Bool {
        if let skin = modeler.skinFacts { return skin.surface != nil && modeler.layerID != nil }
        switch modeler.pickFacts {
        case .edge, .vertex, .several: return false
        case .face, .model: return modeler.layerID != nil
        }
    }

    @MainActor static func title(_ modeler: ModelerController) -> String {
        if let skin = modeler.skinFacts { return skin.title }
        return switch modeler.pickFacts {
        case .face: "Face"
        case .edge: "Edge"
        case .vertex: "Point"
        case .several: "Picked"
        case .model: "Model"
        }
    }

    /// The muted name at the right of the header.
    @MainActor static func headerName(_ modeler: ModelerController) -> String? {
        if let skin = modeler.skinFacts { return skin.note }
        return switch modeler.pickFacts {
        case .face(let f): f.name
        case .edge(let e): e.name
        case .vertex: nil
        case .several(let s): ModelerPickFacts.countText(s)
        case .model(let m):
            m.faces == 0 && m.surfaces > 0 ? (m.surfaces == 1 ? "1 surface" : "\(m.surfaces) surfaces")
                : m.faces == 1 ? "1 face" : "\(m.faces) faces"
        }
    }

    var body: some View {
        if let modeler = editorState.modeler {
            VStack(alignment: .leading, spacing: 0) {
                if !Self.isEmpty(modeler) {
                    PropertiesSubsection(id: "modelerPick", title: Self.title(modeler), note: Self.headerName(modeler),
                                         help: nil, isFirst: true) {
                        rows(modeler)
                    }
                }
                if Self.hasFinish(modeler), !Self.isEmpty(modeler) {
                    PropertiesSubsection(id: "modelerFinish", title: "Finish", note: nil, help: nil, isFirst: false) {
                        ModelerFinishInspector()
                    }
                }
                if Self.hasUnits(modeler) {
                    PropertiesSubsection(id: "modelerUnits", title: "Units", note: nil, help: nil,
                                         isFirst: Self.isEmpty(modeler)) {
                        unitRows(modeler.view.units)
                    }
                }
            }
            .padding(.bottom, 4)
        }
    }

    private func rows(_ modeler: ModelerController) -> some View {
        let units = modeler.view.units
        return VStack(alignment: .leading, spacing: 2) {
            if let skin = modeler.skinFacts {
                skinRows(skin, modeler)
            } else {
            switch modeler.pickFacts {
            case .face(let f):
                size("Width", f.width, .width, typeable: f.isFlat, modeler)
                size("Height", f.height, .height, typeable: f.isFlat, modeler)
                readOnly("Area", ModelerPickFacts.areaText(f.area, units))
                if let slope = f.slope { readOnly("Slope", ModelerPickFacts.slopeText(slope)) }
            case .edge(let e):
                size("Length", e.length, .length, typeable: e.isStraight, modeler)
                readOnly("Ends", ModelerPickFacts.endsText(e, units))
                softRows(modeler)
            case .vertex(let v):
                readOnly("Position", ModelerPickFacts.pointText(v.position, units))
            case .several(let s):
                if s.faces > 0 { readOnly("Faces", "\(s.faces)") }
                if s.edges > 0 {
                    readOnly("Edges", "\(s.edges)")
                    readOnly("Length", units.words(s.length))
                    softRows(modeler)
                }
                if s.vertices > 0 { readOnly("Points", "\(s.vertices)") }
            case .model(let m):
                size("Width", m.width, .width, typeable: true, modeler)
                size("Depth", m.depth, .depth, typeable: true, modeler)
                size("Height", m.height, .height, typeable: true, modeler)
            }
            }
        }
        .padding(.horizontal, EditorChromeLayout.panelEdgeInset)
        .padding(.vertical, 6)
    }

    /// Picked curves and surfaces: how big, and how the surfaces meet along
    /// the edges they share, with what that measures as.
    @ViewBuilder
    private func skinRows(_ skin: ModelerSkinFacts, _ modeler: ModelerController) -> some View {
        let units = modeler.view.units
        if let p = skin.position { readOnly("Position", ModelerPickFacts.pointText(p, units)) }
        if let l = skin.length { readOnly("Length", units.words(l)) }
        if let a = skin.area { readOnly("Area", ModelerPickFacts.areaText(a, units)) }
        if let angle = skin.angle {
            VideoKit.DropdownRow(
                label: "Meets", value: skin.meeting?.word.capitalized ?? "Several",
                choices: ModelerSkin.Meeting.allCases.map { way in
                    .item(way.word.capitalized, isOn: skin.meeting == way) {
                        editorState.run(.modelerMeet, ["how": .string(way.word)])
                    }
                })
            .panelReadout(skin.meeting?.word.capitalized ?? "Several")
            .playtestField("Modeler Meets")
            readOnly("Crease", String(format: "%.1f\u{00B0}", angle))
            readOnly("Bend Change", "\(Int(((skin.bend ?? 0) * 100).rounded()))%")
        }
    }

    /// The picked edges' softening (Bevel, `ModelerController+Bevel`):
    /// Sharp, Round or Bevel, and once soft its size, a bevel's steps and
    /// the profile. Each change is one undo.
    @ViewBuilder
    private func softRows(_ modeler: ModelerController) -> some View {
        if !modeler.pickedSoftenable.isEmpty {
            let soft = modeler.pickedSoftening
            VideoKit.DropdownRow(
                label: "Soften", value: soft?.shape.title ?? "Sharp",
                choices: [
                    .item("Sharp", isOn: soft == nil) { modeler.softenPicked(nil) },
                    .item("Round", isOn: soft?.shape == .round) { modeler.softenPicked(shape: .round) },
                    .item("Bevel", isOn: soft?.shape == .bevel) { modeler.softenPicked(shape: .bevel) },
                ])
            .panelReadout(soft?.shape.title ?? "Sharp")
            .playtestField("Modeler Soften")
            if let soft {
                softNumber("Size", Double(soft.size) / modeler.view.units.unit.metres, suffix: modeler.view.units.fieldMark,
                           step: modeler.view.units.unit == .metres ? 0.01 : 1,
                           floor: 0.0001 / modeler.view.units.unit.metres, ceiling: nil, whole: false,
                           shown: modeler.view.units.number(soft.size),
                           read: { modeler.view.units.length($0).map { CGFloat($0 / modeler.view.units.unit.metres) } }) { v in
                    modeler.changePickedSoftening { $0.size = v * modeler.view.units.unit.metres }
                }
                if soft.shape == .bevel {
                    softNumber("Steps", Double(soft.segments ?? 1), suffix: nil, step: 1, floor: 1, ceiling: 64, whole: true,
                               shown: "\(soft.segments ?? 1)", read: nil) { v in
                        modeler.changePickedSoftening { $0.segments = Int(v.rounded()) }
                    }
                }
                softNumber("Profile", soft.profile * 100, suffix: "%", step: 5, floor: 0, ceiling: 100, whole: true,
                           shown: "\(Int((soft.profile * 100).rounded()))", read: nil) { v in
                    modeler.changePickedSoftening { $0.profile = v / 100 }
                }
            }
        }
    }

    private func softNumber(_ label: String, _ value: Double, suffix: String?, step: Double, floor: Double, ceiling: Double?, whole: Bool,
                            shown: String, read: ((String) -> CGFloat?)?, land: @escaping (Double) -> Void) -> some View {
        VideoKit.FieldRow(label: label) {
            PanelNumberField(
                showing: .number(shown),
                label: label,
                leading: "",
                suffix: suffix,
                width: .flexible(least: 60),
                floor: CGFloat(floor),
                ceiling: ceiling.map { CGFloat($0) },
                wholeNumbers: whole,
                playtest: (label, "Modeler"),
                stepEach: { direction, coarse in
                    var next = value + Double(direction) * step * (coarse ? 10 : 1)
                    next = max(floor, ceiling.map { min($0, next) } ?? next)
                    land(next)
                },
                spell: { whole ? "\(Int($0.rounded()))" : String(format: "%g", Double($0)) },
                look: .well,
                read: read,
                land: { typed in
                    let v = Double(typed)
                    if v.isFinite, abs(v - value) > 1e-9 { land(v) }
                    return nil
                })
            .frame(maxWidth: .infinity)
        }
        .panelReadout(shown + (suffix.map { " " + $0 } ?? ""))
        .playtestField("Modeler \(label)")
    }

    /// The model's unit and how finely it reads: SketchUp's Model Info >
    /// Units, kept with the document (`ModelerViewSettings.units`).
    private func unitRows(_ units: ModelerUnits) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            VideoKit.DropdownRow(
                label: "Units", value: units.unit.title,
                choices: ModelerUnit.allCases.map { unit in
                    .item(unit.title, isOn: unit == units.unit) {
                        editorState.run(.modelerUnits, ["unit": .string(unit.rawValue)])
                    }
                })
            .panelReadout(units.unit.title)
            .playtestField("Modeler Units")
            VideoKit.DropdownRow(
                label: "Precision", value: units.precisionTitle(units.precision),
                choices: units.unit.precisions.map { p in
                    .item(units.precisionTitle(p), isOn: p == units.precision) {
                        editorState.run(.modelerUnits, ["unit": .string(units.unit.rawValue),
                                                        "precision": .number(Double(p))])
                    }
                })
            .panelReadout(units.precisionTitle(units.precision))
            .playtestField("Modeler Precision")
        }
        .padding(.horizontal, EditorChromeLayout.panelEdgeInset)
        .padding(.vertical, 6)
    }

    private func readOnly(_ label: String, _ value: String) -> some View {
        // Read, not set: plain figures at the right, as the mock's `.md-ro`.
        VideoKit.FieldRow(label: label) {
            Text(value)
                .font(.system(size: 11.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 6)
        }
        .panelReadout(value)
        .playtestField("Modeler \(label)")
    }

    /// A size you type over, in the model's unit (`ModelerUnits`): a bare
    /// number is in it, 2' or 300mm convert. A round face's or a curved
    /// edge's reads only.
    @ViewBuilder
    private func size(_ label: String, _ metres: Double, _ dimension: ModelerPickFacts.Dimension, typeable: Bool,
                      _ modeler: ModelerController) -> some View {
        let units = modeler.view.units
        // The box holds the unit's number (inches, in feet and inches, so an
        // arrow steps an inch); what it shows is the unit's own spelling.
        let per = units.unit.metres
        let shown = units.number(metres)
        if typeable {
            VideoKit.FieldRow(label: label) {
                PanelNumberField(
                    showing: .number(shown),
                    label: label,
                    // The row says its name at the left, as the mock's
                    // stepper does: nothing repeats it inside the well.
                    leading: "",
                    suffix: units.fieldMark,
                    width: .flexible(least: 60),
                    floor: CGFloat(0.001 / per),
                    playtest: (label, "Modeler"),
                    stepEach: { direction, coarse in
                        let step = units.unit == .feetAndInches ? (coarse ? 0.3048 : 0.0254)
                            : units.unit == .metres ? (coarse ? 1 : 0.1) : per * (coarse ? 10 : 1)
                        land(metres + Double(direction) * step, was: metres, dimension, modeler)
                    },
                    spell: { units.number(Double($0) * per) },
                    look: .well,
                    read: { text in units.length(text).map { CGFloat($0 / per) } },
                    land: { typed in
                        land(Double(typed) * per, was: metres, dimension, modeler)
                        return nil
                    })
                .frame(maxWidth: .infinity)
            }
            .panelReadout(units.words(metres))
            .playtestField("Modeler \(label)")
        } else {
            readOnly(label, units.words(metres))
        }
    }

    private func land(_ metres: Double, was: Double, _ dimension: ModelerPickFacts.Dimension,
                      _ modeler: ModelerController) {
        guard metres.isFinite, abs(metres - was) > 0.0005 else { return }
        modeler.setSize(dimension, to: metres)
    }
}

/// Finish while modelling: what the picked face (or the whole model) is made
/// of, and on a face the picture or clip it shows.
struct ModelerFinishInspector: View {
    @Environment(EditorState.self) private var editorState

    var body: some View {
        if let modeler = editorState.modeler, let id = modeler.layerID,
           let layer = editorState.document?.layer(id: id), let model = layer.model {
            VStack(alignment: .leading, spacing: 2) {
                if let picked = modeler.skinFacts?.surface {
                    let surface = "Surface\(picked)"
                    ModelMaterialRow(layer: id, model: model, surface: surface)
                    ModelerPatternRows(layer: id, model: model, surface: surface, units: modeler.view.units)
                } else {
                switch modeler.pickFacts {
                case .face(let f):
                    let surface = "Face\(f.id)"
                    ModelMaterialRow(layer: id, model: model, surface: surface)
                    ModelerPatternRows(layer: id, model: model, surface: surface, units: modeler.view.units)
                    shows(layer: id, model: model, surface: surface)
                default:
                    ModelMaterialRow(layer: id, model: model, surface: nil, saysSeveral: true)
                    ModelerPatternRows(layer: id, model: model, surface: nil, units: modeler.view.units)
                }
                }
            }
            .padding(.horizontal, EditorChromeLayout.panelEdgeInset)
            .padding(.vertical, 6)
        }
    }

    private func shows(layer: UUID, model: ModelContent, surface: String) -> some View {
        let shown = model.screen(for: surface)
        let sources = editorState.modelScreenSources(excluding: layer)
        return VideoKit.DropdownRow(
            label: "Shows", value: sources.first { $0.id == shown }?.name ?? "Nothing",
            choices: [.item("Nothing", isOn: shown == nil) {
                editorState.setModelScreen(layer: layer, surface: surface, source: nil)
            }] + (sources.isEmpty ? [] : [.divider]) + sources.map { source in
                .item(source.name, isOn: source.id == shown) {
                    editorState.setModelScreen(layer: layer, surface: surface, source: source.id)
                }
            })
        .playtestField("Modeler Shows")
        .panelHelp("The picture or clip drawn on this face.")
    }
}
