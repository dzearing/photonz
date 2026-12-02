import PhotonzCore
import SwiftUI

/// **Frame**: the row on a recording's Properties that frames it as a card
/// on a designed backdrop (`RecordingFraming.swift`, `EditorState+Framing`).
///
/// One dropdown: None, then the five looks, then the same look on every
/// recording in the edit. Screen Studio's background picker, as a label and
/// value row.
struct FramingRows: View {
    @Environment(EditorState.self) private var editorState
    let clipID: UUID

    var body: some View {
        let current = editorState.document?.layer(id: clipID)?.framing
        let everyCount = editorState.frameableRecordingCount
        VStack(alignment: .leading, spacing: 4) {
            VideoKit.DropdownRow(label: "Frame", value: current?.title ?? "None", choices: choices(current, everyCount))
                .playtestField("Frame")
                .panelHelp("Show the recording as a card on a backdrop, with no black bars")
            Rectangle()
                .fill(VideoKit.Palette.line)
                .frame(height: 1)
                .padding(.top, 4)
                .padding(.bottom, 4)
        }
    }

    private func choices(_ current: FramingLook?, _ everyCount: Int) -> [VideoKit.Choice] {
        var rows: [VideoKit.Choice] = [
            .item("None", isOn: current == nil) { editorState.setFraming(nil, onClip: clipID) },
            .divider,
        ]
        rows += FramingLook.allCases.map { look in
            .item(look.title, isOn: current == look) { editorState.setFraming(look, onClip: clipID) }
        }
        if everyCount > 1 {
            rows.append(.divider)
            rows.append(.item("Same Look on All Recordings", isEnabled: true,
                              help: "Frame all \(everyCount) recordings this way") {
                editorState.setFramingOnEveryRecording(current)
            })
        }
        return rows
    }
}
