import AppKit
import PhotonzCore
import PhotonzRender
import SwiftUI

// MARK: - A pattern on the finish, in the modelling panel
//
// Under Finish: Pattern (None, Noise, Cells, Stripes, Rings, Photo…, and Vary
// once one is laid: the same look arranged afresh) and, a
// photo's file in a Photo row when it is one; only when one is picked, its Size in real units, its Turn and its Relief, as the
// modeller mock draws them (docs/design/mocks/pages/modeler.html, the face
// panel; `materials-go-on-any-part-of-a-model-and-lie-on-i`). On a face they
// are that face's own; with nothing picked, the whole model's. Colour,
// contrast and the rest are set_model's, never more rows; a painted or stained
// wood alone shows its colour.

struct ModelerPatternRows: View {
    @Environment(EditorState.self) private var editorState
    let layer: UUID
    let model: ModelContent
    /// Nil is the whole model.
    let surface: String?
    /// A part's surfaces, dressed at once; nil for one surface or the whole.
    var surfaces: [String]?
    let units: ModelerUnits

    var body: some View {
        // Only a surface wearing a material has something to lay one on.
        if surfaces?.contains(where: { model.material(for: $0) != nil }) ?? (model.material(for: surface) != nil) {
            let across = surfaces.map { model.pattern(across: $0) }
            let several = across?.several == true
            let pattern = across.map(\.pattern) ?? model.pattern(for: surface)
            let place = across?.placement ?? model.placement(for: surface)
            let title = several ? "Several" : Self.title(of: pattern)
            VStack(alignment: .leading, spacing: 2) {
                VideoKit.DropdownRow(
                    label: "Pattern", value: title,
                    choices: patternChoices(several ? nil : pattern, start: place.start, several: several))
                .panelReadout(title)
                .playtestField("Modeler Pattern")
                .panelHelp("Boards, tiles, stone, wood grain or a photo of a real surface laid over the finish, sized in real units.")
                if let pattern, !several, pattern.kind == .photo {
                    let name = pattern.photo.map { ($0 as NSString).lastPathComponent } ?? "None"
                    VideoKit.DropdownRow(
                        label: "Photo", value: name,
                        choices: [.item("Choose Another…") { choosePhoto() },
                                  .item("Show in Finder", isEnabled: pattern.photo != nil) {
                                      if let path = pattern.photo {
                                          NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                                      }
                                  }])
                        .panelReadout(name)
                        .playtestField("Modeler Pattern Photo")
                }
                if let pattern, !several, let wood = pattern.wood, let finish = wood.finish, finish.takesTint {
                    let hex = wood.tintHex ?? finish.standardTint
                    VideoKit.FieldRow(label: finish == .painted ? "Paint" : "Stain") {
                        HStack {
                            Spacer(minLength: 0)
                            ColorWellButton(hex: hex, name: "Wood Colour", wellKey: "model-wood-\(surface ?? "whole")") { picked in
                                pick { $0.tintHex = picked }
                                editorState.recordRecentColor(hex: picked)
                            }
                        }
                    }
                    .panelReadout(hex)
                    .playtestField("Modeler Wood Colour")
                }
                if let pattern, !several {
                    length("Size", pattern.size, fine: false) { metres in
                        var change = MaterialPattern.Change()
                        change.size = metres
                        set(change)
                    }
                    number("Turn", place.turn, suffix: "°", step: 15) { set(turn: $0) }
                    length("Relief", pattern.relief, fine: true) { metres in
                        var change = MaterialPattern.Change()
                        change.relief = metres
                        set(change)
                    }
                }
            }
        }
    }

    /// What the Pattern row shows: a wood by its name, else the kind.
    static func title(of pattern: MaterialPattern?) -> String {
        guard let pattern else { return "None" }
        return pattern.wood?.species.title ?? pattern.kind.title
    }

    /// None, each kind made by code, each wood, a photo, and with one laid,
    /// Vary. A wood laid adds how it was cut, what was done to it, how its
    /// boards are laid and which side they start from, each one step in, so
    /// all of it sits in the one menu the mock draws rather than in rows of
    /// their own (the mock: "never more rows").
    private func patternChoices(_ pattern: MaterialPattern?, start: PatternStart?, several: Bool) -> [VideoKit.Choice] {
        let wood = pattern?.wood
        var choices: [VideoKit.Choice] = [.item("None", isOn: pattern == nil && !several) { set(off: true) }, .divider]
        choices += MaterialPattern.Kind.made.map { kind in
            .item(kind.title, isOn: pattern?.kind == kind && wood == nil) { pick { $0.kind = kind } }
        }
        choices += [.divider, .heading("Wood")]
        choices += WoodSpecies.allCases.map { species in
            .item(species.title, isOn: wood?.species == species) { pick { $0.species = species } }
        }
        if let wood { choices += [.divider, cutMenu(wood), finishMenu(wood)] }
        if let pattern, wood != nil || pattern.kind == .stripes {
            if wood == nil { choices.append(.divider) }
            choices += [layoutMenu(pattern), startMenu(start)]
        }
        choices += [.divider, .item("Photo…", isOn: pattern?.kind == .photo) { choosePhoto() }]
        if let pattern {
            // Another arrangement of the same look: boards cut and laid
            // afresh, a photo moved and its pieces with it.
            choices += [.divider, .item("Vary") { pick { $0.seed = pattern.varied.seed } }]
        }
        return choices
    }

    private func cutMenu(_ wood: WoodLook) -> VideoKit.Choice {
        .holding("Cut", WoodCut.allCases.map { cut in
            .item(cut.title, isOn: wood.cut == cut) { pick { $0.cut = cut } }
        } + [.divider, .heading("Figure")] + WoodFigure.allCases.map { figure in
            .item(figure.title, isOn: wood.figure == figure) { pick { $0.figure = figure } }
        } + [.item("Knots", isOn: wood.knotAmount > 0) {
            pick { $0.knots = wood.knotAmount > 0 ? 0 : max(wood.species.numbers.knots, 0.4) }
        }])
    }

    private func finishMenu(_ wood: WoodLook) -> VideoKit.Choice {
        .holding("Treatment", WoodFinish.allCases.map { finish in
            .item(finish.title, isOn: wood.finish == finish) { pick { $0.finish = finish } }
        })
    }

    private func layoutMenu(_ pattern: MaterialPattern) -> VideoKit.Choice {
        .holding("Layout", BoardLayout.allCases.map { layout in
            .item(layout.title, isOn: pattern.layout == layout) { pick { $0.layout = layout } }
        })
    }

    private func startMenu(_ start: PatternStart?) -> VideoKit.Choice {
        .holding("Start At", [.item("Middle", isOn: start == nil) { pick { $0.start = .some(nil) } }, .divider]
            + PatternStart.allCases.map { side in
                .item(side.title, isOn: start == side) { pick { $0.start = side } }
            })
    }

    /// Lays what `fill` says.
    private func pick(_ fill: (inout MaterialPattern.Change) -> Void) {
        var change = MaterialPattern.Change()
        fill(&change)
        set(change)
    }

    private func choosePhoto() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Choose a photo of a surface"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var change = MaterialPattern.Change()
        change.kind = .photo
        change.photo = url.path
        Task {
            await PhotoMaterialLibrary.shared.readied(url.path)
            set(change)
        }
    }

    private func set(_ change: MaterialPattern.Change? = nil, off: Bool = false, turn: Double? = nil) {
        if let surfaces {
            editorState.setModelPattern(layer: layer, surfaces: surfaces, change: change, off: off, turn: turn)
        } else {
            editorState.setModelPattern(layer: layer, surface: surface, change: change, off: off, turn: turn)
        }
    }

    private func length(_ label: String, _ metres: Double, fine: Bool, land: @escaping (Double) -> Void) -> some View {
        let (per, mark) = units.patternMeasure(fine: fine)
        let value = metres / per
        let shown = String(format: "%g", (value * 100).rounded() / 100)
        return number(label, value, suffix: mark, step: fine ? 0.1 : 1, shown: shown) { land($0 * per) }
    }

    private func number(_ label: String, _ value: Double, suffix: String, step: Double, shown: String? = nil,
                        land: @escaping (Double) -> Void) -> some View {
        let shown = shown ?? String(format: "%g", (value * 10).rounded() / 10)
        return VideoKit.FieldRow(label: label) {
            PanelNumberField(
                showing: .number(shown),
                label: label,
                leading: "",
                suffix: suffix,
                width: .flexible(least: 60),
                floor: suffix == "°" ? -360 : 0,
                ceiling: suffix == "°" ? 720 : nil,
                wholeNumbers: false,
                playtest: (label, "Modeler Pattern"),
                stepEach: { direction, coarse in
                    land(max(suffix == "°" ? -360 : 0, value + Double(direction) * step * (coarse ? 10 : 1)))
                },
                spell: { String(format: "%g", Double($0)) },
                look: .well,
                read: nil,
                land: { typed in
                    let v = Double(typed)
                    if v.isFinite, abs(v - value) > 1e-9 { land(v) }
                    return nil
                })
            .frame(maxWidth: .infinity)
        }
        .panelReadout(shown + " " + suffix)
        .playtestField("Modeler Pattern \(label)")
    }
}

extension EditorState {

    /// Lays, changes, turns or takes off the pattern on every one of a part's
    /// `surfaces`, as one undo step.
    func setModelPattern(layer: UUID, surfaces: [String], change: MaterialPattern.Change?, off: Bool = false,
                         turn: Double? = nil) {
        guard var model = document?.layer(id: layer)?.model else { return }
        let before = model
        model.layPattern(change, off: off, turn: turn, on: surfaces)
        guard model != before else { return }
        perform { $0.updateLayer(id: layer) { $0.model = model } }
    }

    /// Lays, changes or takes off the pattern on `surface` of the model
    /// `layer` (the whole model with nil), or turns it, as one undo step. On
    /// a modelled solid's face the pattern is turned about that face. With
    /// `material`, the surface wears it first, in the same step. Whether
    /// anything changed.
    @discardableResult
    func setModelPattern(layer: UUID, surface: String?, change: MaterialPattern.Change?, off: Bool = false,
                         turn: Double? = nil, material: NaturalMaterial?? = nil) -> Bool {
        var call = AgentModelScreenCall(layer: layer.uuidString, surface: surface, show: nil, touchesScreen: false,
                                        material: material)
        call.pattern = change
        call.takesPatternOff = off
        call.turn = turn
        if let surface, let found = document?.layer(id: layer) {
            call.facing = patternFacing(of: surface, on: found)
        }
        guard var probe = document, case .success = probe.agentSetModel(call), probe != document else { return false }
        perform { doc in _ = doc.agentSetModel(call) }
        return true
    }
}
