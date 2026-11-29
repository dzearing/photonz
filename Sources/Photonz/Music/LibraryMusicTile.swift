import AppKit
import AVFoundation
import PhotonzCore
import SwiftUI

// MARK: - The Library's Music shelf (Next, video)

// The catalog's Music kind (`VideoCatalogCategory.music`): Make Music first,
// which opens the same sheet as Sequence > Make Music, then every take made
// for this edit. A take plays while the pointer rests on its play button,
// a double click (or Use in Edit) puts it under the edit in place of the take
// there now, one undo step, and the one in use wears a check.

/// One music preview for the whole shelf: starting one stops the other.
@MainActor
@Observable
final class MusicTakePreview {
    static let shared = MusicTakePreview()
    private(set) var playing: String?
    @ObservationIgnored private var player: AVAudioPlayer?
    /// The window whose shelf started the take playing, so closing that
    /// window stops it and closing another leaves it be.
    @ObservationIgnored private(set) weak var startedBy: EditorState?

    func toggle(_ path: String, from editor: EditorState) {
        player?.stop()
        if playing == path {
            playing = nil
            startedBy = nil
            return
        }
        player = try? AVAudioPlayer(contentsOf: URL(fileURLWithPath: path))
        player?.play()
        playing = player == nil ? nil : path
        startedBy = player == nil ? nil : editor
    }

    func stop() {
        player?.stop()
        player = nil
        playing = nil
        startedBy = nil
    }

    /// A window closed: the take stops if that window started it.
    func stop(startedBy editor: EditorState) {
        guard playing != nil, startedBy === editor else { return }
        stop()
    }

    /// Whether a take is sounding that `editor`'s shelf started.
    func isPlaying(startedBy editor: EditorState) -> Bool {
        playing != nil && startedBy === editor && player?.isPlaying == true
    }
}

/// The face every music tile draws: the take's colour field with a symbol.
private struct MusicTileFace: View {
    @Environment(\.libraryTile) private var tileMetrics
    let symbol: String
    let hue: Double

    var body: some View {
        LinearGradient(colors: [Color(hue: hue, saturation: 0.55, brightness: 0.32),
                                Color(hue: hue + 0.06, saturation: 0.7, brightness: 0.62)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .frame(height: tileMetrics.pictureHeight)
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: max(14, tileMetrics.pictureHeight * 0.36), weight: .medium))
                    .foregroundStyle(.white)
            }
    }
}

/// The shelf's first music tile: double click (or its menu) opens Make Music.
struct LibraryMakeMusicTile: View {
    @Environment(EditorState.self) private var editorState

    private var isSelected: Bool { editorState.selectedLibraryItemID == VideoCatalog.makeMusicID }

    var body: some View {
        LibraryShelfTile(name: "Make Music", meta: VideoCatalog.makeMusicDetail, isSelected: isSelected) {
            MusicTileFace(symbol: "music.note.list", hue: 0.62)
        }
        .libraryTileClicks(pick: { editorState.selectLibraryItem(VideoCatalog.makeMusicID) },
                           open: { editorState.openMakeMusic() })
        .contextMenu {
            Button("Make Music\u{2026}") { editorState.openMakeMusic() }
        }
        .panelHelp("Make Music. Double click to write music for this edit.")
        .playtestTarget("Make Music", kind: .tile, detail: "Music")
    }
}

/// A take made for this edit: its words, which take and how long. Click
/// picks it, the play button plays it, double click uses it.
struct LibraryMusicTakeTile: View {
    @Environment(EditorState.self) private var editorState
    let index: Int
    let take: VideoCatalogMusicTake
    @State private var isHovered = false

    private var id: String { VideoCatalog.musicTakeID(index) }
    private var isSelected: Bool { editorState.selectedLibraryItemID == id }
    private var inUse: Bool { editorState.placedMusicTake == index }
    private var path: String? {
        editorState.music.takes.indices.contains(index) ? editorState.music.takes[index].path : nil
    }
    private var isPlaying: Bool { path != nil && MusicTakePreview.shared.playing == path }
    private var name: String { take.words.isEmpty ? "Music" : take.words }

    var body: some View {
        LibraryShelfTile(name: name, meta: VideoCatalog.musicTakeEntryDetail(index: index, seconds: take.seconds),
                         isSelected: isSelected) {
            MusicTileFace(symbol: "waveform", hue: 0.62 + Double(index % 5) * 0.07)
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
                .playtestHover("Music tile take \(index + 1)") { isHovered = $0 }
        }
        .libraryTileClicks(pick: { editorState.selectLibraryItem(id) }, open: use)
        .contextMenu {
            Button(isPlaying ? "Stop" : "Listen") { listen() }
            Button("Use in Edit") { use() }
                .disabled(inUse)
        }
        .panelHelp("\(name), take \(index + 1). Double click to use it under the edit.")
        .playtestTarget("Music take \(index + 1)", kind: .tile,
                        detail: [name, inUse ? "in use" : nil].compactMap { $0 }.joined(separator: ", "))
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
        .playtestControl("Listen to music take \(index + 1)", detail: isPlaying ? "Stop" : "Listen")
    }

    private func listen() {
        guard let path else { return }
        MusicTakePreview.shared.toggle(path, from: editorState)
    }

    private func use() {
        editorState.selectLibraryItem(id)
        guard !inUse else { return }
        MusicTakePreview.shared.stop()
        Task { await editorState.placeMusicTake(index) }
    }
}
