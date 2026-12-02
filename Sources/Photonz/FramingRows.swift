import AppKit
import PhotonzCore
import SwiftUI
import UniformTypeIdentifiers

/// **Frame**: the row on a recording's Properties that frames it as a card
/// on a designed backdrop (`RecordingFraming.swift`, `EditorState+Framing`).
///
/// One dropdown: None, then the five looks, then the same look on every
/// recording in the edit. Screen Studio's background picker, as a label and
/// value row. Once framed, two more: how much room is left round the card
/// (Inset), and whether a zoom grows the card to fill the frame (Zooms).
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
            if let current, let clip = editorState.document?.layer(id: clipID) {
                let percent = Self.percent(clip.framingChoices?.inset ?? Double(current.inset))
                let lookOwn = Self.percent(Double(current.inset))
                VideoKit.DropdownRow(
                    label: "Inset", value: "\(percent)%",
                    choices: .picking(Array(Set(Self.insetStops + [percent, lookOwn])).sorted(), current: percent,
                                      title: { "\($0)%" }) { picked in
                        // The look's own percent is the look's own again,
                        // so a later look brings its own inset.
                        editorState.setFramingInset(picked == lookOwn ? nil : Double(picked) / 100, onClip: clipID)
                    })
                    .playtestField("Inset")
                    .panelHelp("Room round the card on each side")
                let fills = clip.framingChoices?.zoomFillsFrame == true
                VideoKit.DropdownRow(
                    label: "Zooms", value: fills ? "Fill Frame" : "Inside Card",
                    choices: [
                        .item("Inside Card", isOn: !fills) { editorState.setFramingZoomFillsFrame(false, onClip: clipID) },
                        .item("Fill Frame", isOn: fills) { editorState.setFramingZoomFillsFrame(true, onClip: clipID) },
                    ])
                    .playtestField("Zooms")
                    .panelHelp("Zoom inside the card, or grow it to fill the frame")
                let rim = clip.wearsFramingRim
                VideoKit.DropdownRow(
                    label: "Edge", value: rim ? "Window Rim" : "None",
                    choices: [
                        .item("None", isOn: !rim) { editorState.setFramingEdge(false, onClip: clipID) },
                        .item("Window Rim", isOn: rim) { editorState.setFramingEdge(true, onClip: clipID) },
                    ])
                    .playtestField("Edge")
                    .panelHelp("The thin rim round a Mac window")
                let picture = editorState.document?.backdropLayer?.backdrop?.picture != nil
                VideoKit.DropdownRow(
                    label: "Backdrop", value: picture ? "Picture" : current.title,
                    choices: [
                        .item(current.title, isOn: !picture) { editorState.setBackdropPicture(at: nil) },
                        .item("Choose Picture…", isOn: picture) { chooseBackdropPicture() },
                    ])
                    .playtestField("Backdrop")
                    .panelHelp("The look's own backdrop, or a picture of yours")
            }
            Rectangle()
                .fill(VideoKit.Palette.line)
                .frame(height: 1)
                .padding(.top, 4)
                .padding(.bottom, 4)
        }
    }

    /// A picture file for the backdrop, picked in the standard Open panel.
    private func chooseBackdropPicture() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if !editorState.setBackdropPicture(at: url) { NSSound.beep() }
    }

    /// The insets the row offers, as whole percents of the frame.
    static let insetStops = [0, 4, 6, 8, 10, 12, 15, 20, 25]

    static func percent(_ share: Double) -> Int { Int((share * 100).rounded()) }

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
