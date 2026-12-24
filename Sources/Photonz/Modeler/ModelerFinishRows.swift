import PhotonzCore
import SwiftUI

// MARK: - What is tuned on the finish
//
// Right under Finish: only the settings a person picks that finish for
// (`NaturalMaterial.tunes`), as the modeller mock draws them
// (docs/design/mocks/pages/modeler.html, "Tuning a finish"). Car Paint has
// Colour, Flake, Flake Size and Gloss; Tinted Glass Colour and Tint; a bare
// metal none. On a face they are that face's own; with nothing picked, the
// whole model's. Each is one undo step.

struct ModelerFinishRows: View {
    @Environment(EditorState.self) private var editorState
    let layer: UUID
    let model: ModelContent
    /// Nil is the whole model.
    let surface: String?
    let units: ModelerUnits

    var body: some View {
        if let material = model.material(for: surface), model.pattern(for: surface)?.hidesFinish != true {
            let tuned = model.finish(for: surface) ?? MaterialTuning()
            ForEach(material.tunes, id: \.self) { tune in
                row(tune, material: material, tuned: tuned)
            }
        }
    }

    @ViewBuilder private func row(_ tune: MaterialTuning.Tune, material: NaturalMaterial, tuned: MaterialTuning) -> some View {
        switch tune {
        case .color:
            let base = model.modeled?.colorHex ?? model.primitive?.colorHex
            let hex = material.material(tintHex: base, finish: tuned).colorHex
            VideoKit.FieldRow(label: "Colour") {
                HStack {
                    Spacer(minLength: 0)
                    ColorWellButton(hex: hex, name: "Finish Colour", wellKey: "model-finish-\(surface ?? "whole")") { picked in
                        set(MaterialTuning(colorHex: picked))
                        editorState.recordRecentColor(hex: picked)
                    }
                }
            }
            .panelReadout(hex)
            .playtestField("Model Finish Colour")
        case .flake:
            share("Flake", tuned.flake ?? MaterialTuning.standardFlake) { set(MaterialTuning(flake: $0)) }
                .panelHelp("How much metal glitter is in the paint. 0 is a solid colour.")
        case .flakeSize:
            length("Flake Size", tuned.flakeSize ?? MaterialTuning.standardFlakeSize) { set(MaterialTuning(flakeSize: $0)) }
                .panelHelp("How big one flake is. Bigger flakes sparkle from further away.")
        case .weave:
            length("Weave", tuned.weave ?? MaterialTuning.standardWeave) { set(MaterialTuning(weave: $0)) }
                .panelHelp("How wide one band of the woven fibre is.")
        case .gloss:
            share("Gloss", tuned.gloss ?? material.standardGloss) { set(MaterialTuning(gloss: $0)) }
                .panelHelp("How polished the clear coat on top is: 0 is satin (a paper or frosted shade on a light), 100 a mirror.")
        case .tint:
            share("Tint", tuned.tint ?? MaterialTuning.standardTint) { set(MaterialTuning(tint: $0)) }
                .panelHelp("How dark the glass is. Under half, what is inside stays easy to see.")
        case .brightness:
            number("Brightness", tuned.brightness ?? MaterialTuning.standardBrightness, suffix: "×", step: 1,
                   ceiling: LitGlow.brightest) { set(MaterialTuning(brightness: $0)) }
                .panelHelp("How bright the light is. 10 and up reads as a lamp switched on.")
        case .beam:
            share("Beam", tuned.beam ?? 0) { set(MaterialTuning(beam: $0)) }
                .panelHelp("How much it shines ahead like a headlamp. The camera's lens flares as it looks into the beam.")
        case .wind:
            share("Wind", tuned.wind ?? MaterialTuning.standardWind) { set(MaterialTuning(wind: $0)) }
                .panelHelp("How hard the wind blows over the water. 0 is still as glass, 100 is rough with waves.")
        }
    }

    private func set(_ change: MaterialTuning) {
        editorState.setModelFinish(layer: layer, surface: surface, change: change)
    }

    private func share(_ label: String, _ value: Double, land: @escaping (Double) -> Void) -> some View {
        number(label, value * 100, suffix: "%", step: 5, ceiling: 100) { land($0 / 100) }
    }

    private func length(_ label: String, _ metres: Double, land: @escaping (Double) -> Void) -> some View {
        let (per, mark) = units.patternMeasure(fine: true)
        let inches = per > 0.01
        return number(label, metres / per, suffix: mark, step: inches ? 0.005 : 0.1, places: inches ? 3 : 2) {
            land($0 * per)
        }
    }

    private func number(_ label: String, _ value: Double, suffix: String, step: Double, places: Int = 1,
                        ceiling: Double? = nil, land: @escaping (Double) -> Void) -> some View {
        let scale = pow(10, Double(places))
        let shown = String(format: "%g", (value * scale).rounded() / scale)
        return VideoKit.FieldRow(label: label) {
            PanelNumberField(
                showing: .number(shown),
                label: label,
                leading: "",
                suffix: suffix,
                width: .flexible(least: 60),
                floor: 0,
                ceiling: ceiling.map { CGFloat($0) },
                wholeNumbers: false,
                playtest: (label, "Model Finish"),
                stepEach: { direction, coarse in
                    let next = value + Double(direction) * step * (coarse ? 10 : 1)
                    land(min(max(next, 0), ceiling ?? .infinity))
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
        .playtestField("Model Finish \(label)")
    }
}

extension EditorState {

    /// Tunes the finish `surface` of the model `layer` wears (the whole
    /// model's with nil) as one undo step: the same call an agent makes.
    func setModelFinish(layer: UUID, surface: String?, change: MaterialTuning) {
        var call = AgentModelScreenCall(layer: layer.uuidString, surface: surface, show: nil, touchesScreen: false)
        call.finish = change
        guard var probe = document, case .success = probe.agentSetModel(call), probe != document else { return }
        perform { doc in _ = doc.agentSetModel(call) }
    }
}
