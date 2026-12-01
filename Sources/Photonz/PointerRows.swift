import PhotonzCore
import SwiftUI

/// **Pointer**: the rows for a picked product-shot pointer (`PointerRig.swift`,
/// `EditorState+Pointer`): its look, its size, whether its clicks send a ring
/// out, and how many clicks it makes. Label and value rows, like the Clicks
/// rows on a recording.
struct PointerRows: View {
    @Environment(EditorState.self) private var editorState
    let layerID: UUID

    var body: some View {
        if let rig = editorState.document?.layer(id: layerID)?.pointer {
            let frameHeight = Double(editorState.document?.canvasSize.height ?? 1080)
            let size = PointerSize.nearest(height: rig.height, frameHeight: frameHeight)
            VStack(alignment: .leading, spacing: 4) {
                VideoKit.DropdownRow(
                    label: "Pointer", value: rig.look.title,
                    choices: .picking(PointerLook.allCases, current: rig.look, title: \.title) { look in
                        editorState.changePointer(layerID) { $0.look = look }
                    })
                .playtestField("Pointer Look")
                .panelHelp("How the pointer looks")
                VideoKit.FieldRow(label: "Size") {
                    SegmentedControl("Pointer Size", selection: size,
                                     options: PointerSize.allCases.map { .init($0, $0.title) },
                                     size: .small, fallsBackToSystem: false) { picked in
                        editorState.changePointer(layerID) { $0.height = picked.share * frameHeight }
                    }
                }
                .playtestField("Pointer Size")
                VideoKit.FieldRow(label: "Ring") {
                    Toggle("Ring", isOn: Binding(get: { rig.drawsRipple },
                                                 set: { on in editorState.changePointer(layerID) { $0.ripple = on } }))
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .labelsHidden()
                        .playtestControl("Pointer Ring", detail: rig.drawsRipple ? "on" : "off")
                }
                .playtestField("Pointer Ring")
                .panelHelp("A ring spreads from each click")
                VideoKit.FieldRow(label: "Clicks") {
                    Text("\(rig.clicks.count)")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .playtestField("Pointer Clicks")
                .panelHelp("Right-click the picture and choose Add Pointer Click Here to add one at the playhead")
                Rectangle()
                    .fill(VideoKit.Palette.line)
                    .frame(height: 1)
                    .padding(.top, 4)
            }
        }
    }
}
