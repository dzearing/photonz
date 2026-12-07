import PhotonzCore
import SwiftUI

/// **Keycaps**: the rows on a recording's Properties that show the shortcuts
/// pressed while it was recorded as keys on the picture (`Keycaps.swift`,
/// `EditorState+Keycaps`). One switch, then its look and where it sits, like
/// the Clicks rows above it. A recording that kept no shortcuts has the switch
/// dimmed, and its tip says how to keep them.
struct KeycapRows: View {
    @Environment(EditorState.self) private var editorState
    let clipID: UUID

    var body: some View {
        let effect = editorState.keycaps(ofClip: clipID)
        let reason = editorState.keycapsUnavailableReason(onClip: clipID)
        let on = effect.isOn && reason == nil
        VStack(alignment: .leading, spacing: 4) {
            VideoKit.FieldRow(label: "Keycaps") {
                Toggle("Keycaps", isOn: Binding(get: { on },
                                                set: { editorState.setKeycapsOn($0, onClip: clipID) }))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
                    .disabled(reason != nil)
                    .playtestControl("Keycaps", detail: on ? "on" : "off")
            }
            .playtestField("Keycaps")
            .panelHelp(reason ?? "Show each shortcut pressed in the recording as keys")
            if on {
                VideoKit.FieldRow(label: "Look") {
                    SegmentedControl("Keycap Look", selection: effect.style,
                                     options: KeycapStyle.allCases.map { .init($0, $0.title) },
                                     size: .small, fallsBackToSystem: false) { style in
                        editorState.changeKeycaps(onClip: clipID) { $0.style = style }
                    }
                }
                .playtestField("Keycap Look")
                VideoKit.FieldRow(label: "Place") {
                    SegmentedControl("Keycap Place", selection: effect.place,
                                     options: KeycapPlace.allCases.map { .init($0, $0.title) },
                                     size: .small, fallsBackToSystem: false) { place in
                        editorState.changeKeycaps(onClip: clipID) { $0.place = place }
                    }
                }
                .playtestField("Keycap Place")
                .panelHelp("Auto keeps the keys out of the way of the clicks")
            }
            Rectangle()
                .fill(VideoKit.Palette.line)
                .frame(height: 1)
                .padding(.top, 4)
                .padding(.bottom, 4)
        }
    }
}
