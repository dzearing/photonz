import PhotonzCore
import SwiftUI

/// The hinge rows of one part or group picked whole
/// (`ModelerController+Hinge.swift`): while Set Hinge waits for its two
/// clicks, which one it wants; once it has a hinge, Swing in degrees about
/// it, one undo step. A part with none shows neither: Set Hinge is a button
/// under its values. Positive opens anticlockwise seen from the
/// hinge's second point, the agent's key_part rule.
struct ModelerHingeRows: View {
    let controller: ModelerController

    /// The part or group the section is about: the one picked whole.
    @MainActor static func row(_ modeler: ModelerController) -> ModelerPart? {
        guard modeler.pickedParts.count == 1, let id = modeler.pickedParts.first else { return nil }
        return modeler.partTree.node(id)
    }

    var body: some View {
        if let row = Self.row(controller) {
            VStack(alignment: .leading, spacing: 2) {
                if let setting = controller.hingeSetting, setting.row == row.id {
                    VideoKit.FieldRow(label: "Hinge") {
                        HStack(spacing: 6) {
                            Text(setting.first == nil ? "Click point 1" : "Click point 2")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .panelReadout(setting.first == nil ? "Click point 1" : "Click point 2")
                                .playtestField("Modeler Hinge")
                            Spacer(minLength: 4)
                            Button("Cancel") { controller.cancelHinge() }
                                .controlSize(.small)
                                .playtestControl("Cancel Hinge")
                        }
                    }
                } else if row.pivot != nil {
                    swingField(row)
                }
            }
        }
    }

    private func swingField(_ row: ModelerPart) -> some View {
        let value = row.swing ?? 0
        let shown = String(format: "%g", (value * 10).rounded() / 10)
        return VideoKit.FieldRow(label: "Swing") {
            PanelNumberField(
                showing: .number(shown),
                label: "Swing",
                leading: "",
                suffix: "°",
                width: .flexible(least: 60),
                floor: -360,
                ceiling: 360,
                wholeNumbers: false,
                playtest: ("Swing", "Modeler"),
                stepEach: { direction, coarse in
                    controller.swingPicked(to: max(-360, min(360, value + Double(direction) * (coarse ? 15 : 1))))
                },
                spell: { String(format: "%g", Double($0)) },
                look: .well,
                read: nil,
                land: { typed in
                    let v = Double(typed)
                    if v.isFinite, abs(v - value) > 1e-9 { controller.swingPicked(to: v) }
                    return nil
                })
            .frame(maxWidth: .infinity)
        }
        .panelReadout("\(shown)°")
        .playtestField("Modeler Swing")
    }
}
