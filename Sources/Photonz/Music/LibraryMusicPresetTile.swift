import PhotonzCore
import SwiftUI

// MARK: - A ready made preset on the Library's Music shelf (Next, video)

// Under the shelf's Presets header: one tile per preset Photonz ships. Its
// play button plays a short arrangement of it (a few seconds of each part,
// `MusicPresets.auditionSeconds`), a double click (or Use in Edit) puts it
// under the edit arranged to the edit's length, in place of the music there
// now, one undo step, and the one in use wears a check.

struct LibraryMusicPresetTile: View {
    @Environment(EditorState.self) private var editorState
    let preset: VideoCatalogMusicPreset
    @State private var isHovered = false
    @State private var auditionPath: String?

    private var id: String { VideoCatalog.musicPresetID(preset.id) }
    private var isSelected: Bool { editorState.selectedLibraryItemID == id }
    private var inUse: Bool { editorState.placedMusicPreset == preset.id }
    private var isPlaying: Bool { auditionPath != nil && MusicTakePreview.shared.playing == auditionPath }
    private var full: MusicPreset? { MusicPresets.library.presets.first { $0.id == preset.id } }

    var body: some View {
        LibraryShelfTile(name: preset.name, meta: VideoCatalog.musicPresetEntryDetail(bpm: preset.bpm),
                         isSelected: isSelected) {
            PresetFace(symbol: preset.bpm == nil ? "water.waves" : "waveform.path", hue: hue)
                .overlay(alignment: .bottomLeading) {
                    if isHovered || isPlaying || isSelected { listenButton.padding(4) }
                }
                .overlay(alignment: .topTrailing) {
                    if inUse {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, Color.accentColor)
                            .padding(4)
                            .accessibilityLabel("In Use")
                    }
                }
                .playtestHover("Music preset tile \(preset.id)") { isHovered = $0 }
        }
        .libraryTileClicks(pick: { editorState.selectLibraryItem(id) }, open: use)
        .contextMenu {
            Button(isPlaying ? "Stop" : "Listen") { listen() }
            Button("Use in Edit") { use() }
                .disabled(inUse)
        }
        .panelHelp("\(preset.name). Double click to put it under the edit, fitted to its length.")
        .playtestTarget("Music preset \(preset.name)", kind: .tile,
                        detail: [preset.name, inUse ? "in use" : nil].compactMap { $0 }.joined(separator: ", "))
    }

    /// One colour per preset, steady from launch to launch.
    private var hue: Double {
        let sum = preset.id.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return Double(sum % 100) / 100
    }

    private var listenButton: some View {
        Button(action: listen) {
            Image(systemName: isPlaying ? "stop.fill" : "play.fill")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Circle().fill(.black.opacity(0.55)))
        }
        .buttonStyle(.plain)
        .help(isPlaying ? "Stop" : "Listen")
        .playtestControl("Listen to music preset \(preset.id)", detail: isPlaying ? "Stop" : "Listen")
    }

    private func listen() {
        if isPlaying, let auditionPath {
            MusicTakePreview.shared.toggle(auditionPath, from: editorState)
            return
        }
        guard let full else { return }
        Task {
            guard let (file, _) = await MusicPresets.render(full, seconds: MusicPresets.auditionSeconds, cueAt: nil)
            else { return }
            auditionPath = file.path
            MusicTakePreview.shared.toggle(file.path, from: editorState)
        }
    }

    private func use() {
        editorState.selectLibraryItem(id)
        guard !inUse, let full else { return }
        MusicTakePreview.shared.stop()
        Task { await editorState.placeMusicPreset(full) }
    }
}

/// The face of a preset tile: its colour field with a symbol.
private struct PresetFace: View {
    @Environment(\.libraryTile) private var tileMetrics
    let symbol: String
    let hue: Double

    var body: some View {
        LinearGradient(colors: [Color(hue: hue, saturation: 0.55, brightness: 0.3),
                                Color(hue: hue + 0.06, saturation: 0.7, brightness: 0.6)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .frame(height: tileMetrics.pictureHeight)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: max(14, tileMetrics.pictureHeight * 0.36), weight: .medium))
                    .foregroundStyle(.white)
            }
    }
}
