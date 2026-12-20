import PhotonzCore
import SwiftUI

// MARK: - Trail and Burst in the Effects list
//
// The rows under a Trail's or a Burst's name (`SparksEffect`), as the mock
// draws them (docs/design/mocks/pages/effects.html#sparks): where it comes
// from on a model with parts, when a burst fires, then amount, life, spread,
// gravity and brightness. Its colour is the list's own Color row.

struct SparksEffectRows: View {
    @Environment(EditorState.self) private var editorState
    let row: LayerEffectRow

    var body: some View {
        let sparks = editorState.layerStyleSelection.sparks(at: row.index, kind: row.sparks ?? .trail)
        let index = row.index
        if row.sparks == .burst { SparksFiresRow(row: row) }
        SparksPartRow(row: row)
        ForEach(SparksRows.allCases, id: \.label) { value in
            LayerStyleSlider(layerIDs: sparks.layerIDs, label: value.label,
                             reading: sparks.reading { $0.sparksEffect(at: index).map(value.read) ?? 0 },
                             range: value.range, typing: value.typing) { style, v in
                style.updateSparksEffect(at: index) { value.write(&$0, v) }
            }
            .playtestField("\(row.sparks?.title ?? "Sparks") \(value.label)")
        }
    }
}

/// The sliders a trail and a burst share, read by the list and a saved
/// effect's panel alike.
enum SparksRows: CaseIterable {
    case amount, life, spread, gravity, brightness

    var label: String {
        switch self {
        case .amount: "Amount"
        case .life: "Life"
        case .spread: "Spread"
        case .gravity: "Gravity"
        case .brightness: "Brightness"
        }
    }

    /// Percents run 0 to 1, as every percent slider's does.
    var range: ClosedRange<Double> {
        switch self {
        case .amount: SparksEffect.amountRange
        case .life: SparksEffect.lifeRange
        case .spread: 0...1
        case .gravity: -1...1
        case .brightness: SparksEffect.brightnessRange
        }
    }

    var typing: SliderNumber {
        switch self {
        case .amount, .brightness: SliderNumber()
        case .life: SliderNumber(suffix: "s", decimals: 1)
        case .spread, .gravity: .percent
        }
    }

    func read(_ sparks: SparksEffect) -> Double {
        switch self {
        case .amount: sparks.amount
        case .life: sparks.life
        case .spread: sparks.spread / 100
        case .gravity: sparks.gravity / 100
        case .brightness: sparks.brightness
        }
    }

    func write(_ sparks: inout SparksEffect, _ value: Double) {
        switch self {
        case .amount: sparks.amount = SparksEffect.held(value.rounded(), SparksEffect.amountRange)
        case .life: sparks.life = SparksEffect.held(value, SparksEffect.lifeRange)
        case .spread: sparks.spread = SparksEffect.held(value * 100, SparksEffect.spreadRange)
        case .gravity: sparks.gravity = SparksEffect.held(value * 100, SparksEffect.gravityRange)
        case .brightness: sparks.brightness = SparksEffect.held(value, SparksEffect.brightnessRange)
        }
    }
}

/// A named dropdown row, as the Material's Finish is.
private struct SparksChoiceRow: View {
    let name: String
    let shown: String
    let isMixed: Bool
    let help: String
    let choices: [VideoKit.Choice]

    var body: some View {
        HStack(alignment: .center, spacing: ColorPartLayout.spacing) {
            Text(name)
                .panelRowName()
                .frame(width: ColorPartLayout.nameWidth, alignment: .leading)
            VideoKit.Dropdown(label: name, value: shown, valueStyle: isMixed ? MixedLook.style : nil,
                              help: help, choices: choices)
                .frame(maxWidth: .infinity)
                .panelHelp(help)
                .playtestControl(name, detail: isMixed ? "mixed" : shown)
        }
    }
}

/// When a burst fires.
private struct SparksFiresRow: View {
    @Environment(EditorState.self) private var editorState
    let row: LayerEffectRow

    var body: some View {
        let sparks = editorState.layerStyleSelection.sparks(at: row.index, kind: .burst)
        let reading = sparks.reading { $0.sparksEffect(at: row.index)?.fires ?? .landing }
        let shown = reading.isMixed ? LayerStyleSelection.mixedText : (reading.value ?? .landing).title
        let here = editorState.burstFiresHere(row)
        let timed = editorState.document?.hasTime == true
        var choices: [VideoKit.Choice] = .picking(
            SparksMoment.allCases, current: reading.isMixed ? nil : reading.value, title: \.title,
            isEnabled: { self.canFire($0, timed: timed) }, pick: { editorState.setBurstFires(row, to: $0) })
        choices.append(.divider)
        choices.append(.item(here ? "Remove Burst at Playhead" : "Add Burst at Playhead", isEnabled: timed) {
            editorState.toggleBurstTime(row)
        })
        return SparksChoiceRow(name: "Fires", shown: shown, isMixed: reading.isMixed,
                               help: "When it lands, on the music, or at times you set", choices: choices)
    }

    private func canFire(_ moment: SparksMoment, timed: Bool) -> Bool {
        switch moment {
        case .landing: true
        case .times: timed
        case .beat, .bar: timed && editorState.musicGrid != nil
        }
    }
}

/// The part of a model it comes from: only on one model that has parts.
private struct SparksPartRow: View {
    @Environment(EditorState.self) private var editorState
    let row: LayerEffectRow

    var body: some View {
        if row.switchIDs.count == 1, let layer = row.switchIDs.first.flatMap({ editorState.document?.layer(id: $0) }),
           let tree = layer.model?.modeled?.partTree, !tree.isEmpty {
            let picked = layer.style.sparksEffect(at: row.index)?.part.flatMap(tree.node)
            SparksChoiceRow(
                name: "From", shown: picked?.name ?? "Whole Model", isMixed: false,
                help: "The part it comes from",
                choices: [.item("Whole Model", isOn: picked == nil) { editorState.setSparksPart(row, to: nil) }, .divider]
                    + tree.all.map { part in
                        .item(part.name, isOn: part.id == picked?.id) { editorState.setSparksPart(row, to: part.id) }
                    })
        }
    }
}

extension EditorState {
    private func changeSparks(_ row: LayerEffectRow, _ change: @escaping (inout SparksEffect, UUID, PhotonzDocument) -> Void) {
        guard !row.switchIDs.isEmpty else { return }
        stylePreview = nil
        discardDragPreview()
        perform { document in
            let before = document
            for id in row.switchIDs {
                document.updateLayer(id: id) { layer in
                    layer.style.updateSparksEffect(at: row.index) { change(&$0, id, before) }
                }
            }
        }
        documentMomentChanged()
    }

    /// When a burst fires. On the music it keeps the beats as they are now;
    /// at set times it starts with those it has, or
    /// the playhead's.
    func setBurstFires(_ row: LayerEffectRow, to fires: SparksMoment) {
        let grid = musicGrid, now = documentTimeMS
        changeSparks(row) { sparks, id, document in
            sparks.fire(fires, beats: grid.map { document.sparkBeatsMS($0, bars: fires == .bar, layer: id) } ?? [],
                        at: document.keyClockMS(id, atMS: now))
        }
    }

    /// Whether a set-time burst already fires at the playhead.
    func burstFiresHere(_ row: LayerEffectRow) -> Bool {
        guard let document, let id = row.switchIDs.first,
              let sparks = document.layer(id: id)?.style.sparksEffect(at: row.index), sparks.fires == .times else { return false }
        return sparks.fires(nearMS: document.keyClockMS(id, atMS: documentTimeMS))
    }

    func toggleBurstTime(_ row: LayerEffectRow) {
        let now = documentTimeMS
        changeSparks(row) { sparks, id, document in
            if sparks.fires != .times {
                sparks.fires = .times
                sparks.timesMS = []
            }
            sparks.toggleTime(document.keyClockMS(id, atMS: now))
        }
    }

    func setSparksPart(_ row: LayerEffectRow, to part: UUID?) {
        changeSparks(row) { sparks, _, _ in sparks.part = part }
    }

    /// Layer > Burst at Playhead.
    var canBurstAtPlayhead: Bool {
        document?.hasTime == true && document?.light?.real != nil && layerStyleSelection.layerIDs.count == 1
    }

    func toggleBurstAtPlayhead() {
        guard canBurstAtPlayhead, let id = layerStyleSelection.layerIDs.first else { return }
        let now = documentTimeMS
        stylePreview = nil
        discardDragPreview()
        perform { $0.toggleBurst(layer: id, atMS: now) }
        documentMomentChanged()
    }
}
