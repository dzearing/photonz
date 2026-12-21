import AppKit
import PhotonzCore
import PhotonzRender
import SwiftUI

// MARK: - A pattern on the finish, in the modelling panel
//
// Under Finish: Pattern, a menu of the plain kinds and one submenu each for
// wood, paint and plaster, stone, tile, brick, concrete and carpet. Under it
// a real surface says what it is without a menu being opened: how it is laid,
// how it was cut, what was done to it, its colour and its grout, a row each
// and only the rows it has. Then its Size in real units, its Turn and its
// Relief, as the modeller mock draws them (docs/design/mocks/pages/modeler.html,
// "A tiled face"; `architectural-surfaces-textured-painted-walls-ma`). On a
// face they are that face's own; with nothing picked, the whole model's.
// Contrast and the rest are set_model's, never more rows.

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
        // A surface wearing no finish takes a wood or a real surface, which
        // bring their own; the plain patterns are laid over a finish.
        let bare = !(surfaces?.contains(where: { model.material(for: $0) != nil }) ?? (model.material(for: surface) != nil))
        Group {
            let across = surfaces.map { model.pattern(across: $0) }
            let several = across?.several == true
            let pattern = across.map(\.pattern) ?? model.pattern(for: surface)
            let place = across?.placement ?? model.placement(for: surface)
            let title = several ? "Several" : Self.title(of: pattern)
            VStack(alignment: .leading, spacing: 2) {
                VideoKit.DropdownRow(
                    label: "Pattern", value: title,
                    choices: patternChoices(several ? nil : pattern, several: several, bare: bare))
                .panelReadout(title)
                .playtestField("Modeler Pattern")
                .panelHelp("Wood, paint, stone, tile, brick, concrete, carpet or a photo of a real surface laid over the finish, sized in real units.")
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
                if let pattern, !several {
                    if let wood = pattern.wood { woodRows(wood, pattern: pattern, start: place.start) }
                    if let built = pattern.built { builtRows(built) }
                    if pattern.wood == nil, pattern.kind == .stripes {
                        choiceRow("Layout", (pattern.layout ?? .plank).title, layoutChoices(pattern, start: place.start))
                    }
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

    /// What the Pattern row shows: a surface or a wood by its name, else the
    /// kind.
    static func title(of pattern: MaterialPattern?) -> String {
        guard let pattern else { return "None" }
        return pattern.built?.surface.title ?? pattern.wood?.species.title ?? pattern.kind.title
    }

    // MARK: What a real surface is

    @ViewBuilder private func woodRows(_ wood: WoodLook, pattern: MaterialPattern, start: PatternStart?) -> some View {
        choiceRow("Layout", (pattern.layout ?? .plank).title, layoutChoices(pattern, start: start))
        choiceRow("Cut", wood.cut.title, cutChoices(wood))
        choiceRow("Treatment", (wood.finish ?? .raw).title, WoodFinish.allCases.map { finish in
            .item(finish.title, isOn: (wood.finish ?? .raw) == finish) { pick { $0.finish = finish } }
        })
        if let finish = wood.finish, finish.takesTint {
            colour(finish == .painted ? "Paint" : "Stain", wood.tintHex ?? finish.standardTint) { hex in
                pick { $0.tintHex = hex }
            }
        }
    }

    @ViewBuilder private func builtRows(_ built: BuiltLook) -> some View {
        let surface = built.surface
        if let laid = built.shownLayout {
            choiceRow("Layout", laid.title, surface.layouts.map { layout in
                .item(layout.title, isOn: laid == layout) { pick { $0.bond = layout } }
            })
        }
        if surface.family == .tile {
            choiceRow("Cut From", built.cutFrom?.title ?? "Glazed Clay",
                      [.item("Glazed Clay", isOn: built.cutFrom == nil) { pick { $0.cutFrom = .some(nil) } }, .divider]
                          + (BuiltSurface.Family.stone.surfaces + [.terrazzo]).map { stone in
                              .item(stone.title, isOn: built.cutFrom == stone) { pick { $0.cutFrom = stone } }
                          })
        }
        if surface.finishes.count > 1, let shown = built.shownFinish {
            choiceRow(surface.family == .wall ? "Sheen" : "Treatment", shown.title, surface.finishes.map { finish in
                .item(finish.title, isOn: shown == finish) { pick { $0.builtFinish = finish } }
            })
        }
        if surface.takesTint, built.cutFrom == nil {
            colour("Colour", built.shownTintHex) { hex in pick { $0.tintHex = hex } }
        }
        if let hex = built.shownGroutHex, let width = built.shownGrout {
            joint(surface == .brick ? "Mortar" : "Grout", width, hex)
        }
    }

    /// A row that says what is chosen and changes it.
    private func choiceRow(_ label: String, _ value: String, _ choices: [VideoKit.Choice]) -> some View {
        VideoKit.DropdownRow(label: label, value: value, choices: choices)
            .panelReadout(value)
            .playtestField("Modeler Pattern \(label)")
    }

    private func colour(_ label: String, _ hex: String, land: @escaping (String) -> Void) -> some View {
        VideoKit.FieldRow(label: label) {
            HStack {
                Spacer(minLength: 0)
                well(hex, name: "Pattern \(label)", land: land)
            }
        }
        .panelReadout(hex)
        .playtestField("Modeler Pattern \(label)")
    }

    private func well(_ hex: String, name: String, land: @escaping (String) -> Void) -> some View {
        ColorWellButton(hex: hex, name: name, wellKey: "model-\(name)-\(surface ?? surfaces?.first ?? "whole")") { picked in
            land(picked)
            editorState.recordRecentColor(hex: picked)
        }
    }

    /// The gap between tiles or bricks: how wide, and its colour, in one row.
    private func joint(_ label: String, _ metres: Double, _ hex: String) -> some View {
        let (per, mark) = units.patternMeasure(fine: true)
        let shown = String(format: "%g", (metres / per * 100).rounded() / 100)
        return VideoKit.FieldRow(label: label) {
            HStack(spacing: 8) {
                field(label, metres / per, suffix: mark, step: 0.5, shown: shown) { typed in pick { $0.grout = typed * per } }
                well(hex, name: "Pattern \(label)") { picked in pick { $0.groutHex = picked } }
            }
        }
        .panelReadout("\(shown) \(mark), \(hex)")
        .playtestField("Modeler Pattern \(label)")
    }

    // MARK: The menus

    /// None, each kind made by code, a submenu for each family of real
    /// surface, a photo, and with one laid, Vary: another arrangement of the
    /// same look.
    private func patternChoices(_ pattern: MaterialPattern?, several: Bool, bare: Bool) -> [VideoKit.Choice] {
        let wood = pattern?.wood, built = pattern?.built
        var choices: [VideoKit.Choice] = [.item("None", isOn: pattern == nil && !several) { set(off: true) }, .divider]
        choices += MaterialPattern.Kind.made.map { kind in
            .item(kind.title, isOn: pattern?.kind == kind && wood == nil, isEnabled: !bare) { pick { $0.kind = kind } }
        }
        choices += [.divider, .holding("Wood", WoodSpecies.allCases.map { species in
            .item(species.title, isOn: wood?.species == species) { pick(on: bare || pattern?.hidesFinish == true ? .rawWood : nil) { $0.species = species } }
        })]
        for family in BuiltSurface.Family.allCases {
            let items: [VideoKit.Choice] = family.surfaces.map { surface in
                .item(surface.title, isOn: built?.surface == surface) { pick { $0.surface = surface } }
            }
            // A family of one is its own row: nothing to open.
            if items.count == 1 { choices += items } else { choices.append(.holding(family.title, items)) }
        }
        choices += [.divider, .item("Photo…", isOn: pattern?.kind == .photo, isEnabled: !bare) { choosePhoto() }]
        if let pattern { choices += [.divider, .item("Vary") { pick { $0.seed = pattern.varied.seed } }] }
        return choices
    }

    private func cutChoices(_ wood: WoodLook) -> [VideoKit.Choice] {
        WoodCut.allCases.map { cut in
            .item(cut.title, isOn: wood.cut == cut) { pick { $0.cut = cut } }
        } + [.divider, .heading("Figure")] + WoodFigure.allCases.map { figure in
            .item(figure.title, isOn: wood.figure == figure) { pick { $0.figure = figure } }
        } + [.item("Knots", isOn: wood.knotAmount > 0) {
            pick { $0.knots = wood.knotAmount > 0 ? 0 : max(wood.species.numbers.knots, 0.4) }
        }]
    }

    private func layoutChoices(_ pattern: MaterialPattern, start: PatternStart?) -> [VideoKit.Choice] {
        BoardLayout.allCases.map { layout in
            .item(layout.title, isOn: (pattern.layout ?? .plank) == layout) { pick { $0.layout = layout } }
        } + [.divider, .holding("Start At", [.item("Middle", isOn: start == nil) { pick { $0.start = .some(nil) } }, .divider]
            + PatternStart.allCases.map { side in
                .item(side.title, isOn: start == side) { pick { $0.start = side } }
            })]
    }

    /// Lays what `fill` says, on `material` where there is no finish yet.
    private func pick(on material: NaturalMaterial? = nil, _ fill: (inout MaterialPattern.Change) -> Void) {
        var change = MaterialPattern.Change()
        fill(&change)
        set(change, material: material)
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

    private func set(_ change: MaterialPattern.Change? = nil, off: Bool = false, turn: Double? = nil,
                     material: NaturalMaterial? = nil) {
        if let surfaces {
            editorState.setModelPattern(layer: layer, surfaces: surfaces, change: change, off: off, turn: turn, material: material)
        } else {
            editorState.setModelPattern(layer: layer, surface: surface, change: change, off: off, turn: turn,
                                        material: material.map { .some($0) })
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
        return VideoKit.FieldRow(label: label) { field(label, value, suffix: suffix, step: step, shown: shown, land: land) }
            .panelReadout(shown + " " + suffix)
            .playtestField("Modeler Pattern \(label)")
    }

    private func field(_ label: String, _ value: Double, suffix: String, step: Double, shown: String,
                       land: @escaping (Double) -> Void) -> some View {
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
}

extension EditorState {

    /// Lays, changes, turns or takes off the pattern on every one of a part's
    /// `surfaces`, as one undo step.
    func setModelPattern(layer: UUID, surfaces: [String], change: MaterialPattern.Change?, off: Bool = false,
                         turn: Double? = nil, material: NaturalMaterial? = nil) {
        guard var model = document?.layer(id: layer)?.model else { return }
        let before = model
        if let material { for surface in surfaces { model.wear(material, on: surface) } }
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
