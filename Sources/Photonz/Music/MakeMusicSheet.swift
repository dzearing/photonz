import AppKit
import AVFoundation
import PhotonzCore
import SwiftUI

/// Sequence > Make Music…: a few words, a length that opens on the edit's
/// (or its In to Out range), an optional tempo, then Make. While the model
/// works the sheet shows how far it is and the time left, with Cancel; when
/// it is done the takes are listed best first, the one under the edit marked,
/// and any other can be heard and used instead (`EditorState+Music`).
struct MakeMusicSheet: View {
    @Environment(EditorState.self) private var editorState
    @FocusState private var promptFocused: Bool
    @State private var player: AVAudioPlayer?
    @State private var playing: Int?

    private var music: EditorMusic { editorState.music }

    /// The catalog entry whose words the request still holds, nil (Custom)
    /// for words of the person's own, or none yet.
    private var genre: MusicGenre? { MusicGenre.holding(words: music.prompt) }

    /// Picking an entry fills the request with its words and its tempo (and
    /// Peak None for one that does not build); any words still do.
    private func pickGenre(_ genre: MusicGenre) {
        music.prompt = genre.words
        music.bpm = genre.bpm
        // A bed, a soundscape and quiet music never build: no drop is
        // steered into them.
        if !genre.builds { music.peakChoice = "none" }
    }

    var body: some View {
        @Bindable var music = editorState.music
        VStack(alignment: .leading, spacing: 14) {
            Text("Make Music")
                .font(.headline)
            if !MusicServer.isInstalled {
                notInstalled
            } else {
                Form {
                    TextField("Music", text: $music.prompt, prompt: Text("Epic trailer that builds to a drop"))
                        .focused($promptFocused)
                        .disabled(music.making)
                        .playtestField("Music prompt")
                    LabeledContent("Genre") {
                        // Families, then the entry, or search by words
                        // (`MusicGenrePicker`): 48 entries are no flat menu.
                        MusicGenrePicker(current: genre, pick: pickGenre)
                            .disabled(music.making)
                    }
                    LabeledContent("Length") {
                        HStack(spacing: 4) {
                            TextField("Length", value: $music.seconds, format: .number.precision(.fractionLength(0...1)))
                                .labelsHidden()
                                .frame(width: 60)
                                .multilineTextAlignment(.trailing)
                                .disabled(music.making)
                                .playtestField("Music length")
                            Text("s").foregroundStyle(.secondary)
                        }
                    }
                    LabeledContent("Tempo") {
                        HStack(spacing: 4) {
                            TextField("Tempo", value: $music.bpm, format: .number.precision(.fractionLength(0)),
                                      prompt: Text("Auto"))
                                .labelsHidden()
                                .frame(width: 60)
                                .multilineTextAlignment(.trailing)
                                .disabled(music.making)
                                .playtestField("Music tempo")
                            Text("BPM").foregroundStyle(.secondary)
                        }
                    }
                    LabeledContent("Peak") {
                        let markers = editorState.musicPeakMarkers(seconds: music.seconds)
                        Menu(peakWords(markers)) {
                            Button(autoPeakWords) { music.peakChoice = "auto" }
                            Button("None") { music.peakChoice = "none" }
                            ForEach(markers) { marker in
                                Button(Self.markerWords(marker)) { music.peakChoice = "ms:\(marker.atMS)" }
                            }
                        }
                        .fixedSize()
                        .disabled(music.making)
                        .playtestControl("Music peak", detail: peakWords(markers))
                    }
                    // Only with music under the edit to keep: a piano over a
                    // beach, a drone under wind, each on its own sound track.
                    if hasMusicUnder {
                        LabeledContent("Place") {
                            Menu(music.asLayer ? "Add as Layer" : "Replace Music") {
                                Button("Replace Music") { music.asLayer = false }
                                Button("Add as Layer") { music.asLayer = true }
                            }
                            .fixedSize()
                            .disabled(music.making)
                            .playtestControl("Music place", detail: music.asLayer ? "Add as Layer" : "Replace Music")
                        }
                    }
                }
                .formStyle(.columns)
                if music.making {
                    progress
                } else if !music.takes.isEmpty {
                    takes
                }
                if let trouble = music.trouble {
                    Text(trouble).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            buttons
        }
        .padding(20)
        .frame(width: 380)
        .onAppear { promptFocused = true }
        .onDisappear { player?.stop() }
    }

    /// Music placed by Make Music (or a preset) is still under the edit.
    private var hasMusicUnder: Bool {
        editorState.placedMusicTake != nil || editorState.placedMusicPreset != nil
    }

    /// The Peak row's first choice: what the edit says, by name.
    private var autoPeakWords: String {
        let start = editorState.musicStartMS
        let end = start + Int((music.seconds * 1000).rounded())
        guard let document = editorState.document,
              let seconds = editorState.musicAutoPeakSeconds(seconds: music.seconds) else { return "Auto" }
        let at = WindowTitleLine.clock(Int((seconds * 1000).rounded()))
        return document.musicDropMarkerMS(startMS: start, endMS: end) != nil ? "Drop at \(at)" : "End card at \(at)"
    }

    /// What the Peak menu wears: the choice made.
    private func peakWords(_ markers: [TimelineMarker]) -> String {
        switch music.peakChoice {
        case "none": return "None"
        case let picked where picked.hasPrefix("ms:"):
            return markers.first { "ms:\($0.atMS)" == picked }.map(Self.markerWords) ?? autoPeakWords
        default: return autoPeakWords
        }
    }

    static func markerWords(_ marker: TimelineMarker) -> String {
        let at = WindowTitleLine.clock(marker.atMS)
        return marker.name.isEmpty ? "Marker at \(at)" : "\(marker.name) at \(at)"
    }

    private var notInstalled: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Music is made by a model on this Mac, a one-time download.")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Button("Open Settings") {
                music.isAsking = false
                AppDelegate.coordinator?.showSettings(section: .music)
            }
            .playtestControl("Music Open Settings", detail: "Open Settings")
        }
    }

    private var progress: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: music.fraction(now: context.date))
                HStack {
                    if let progress = music.progress {
                        Text("Take \(progress.take) of \(progress.of)")
                    }
                    Spacer()
                    if let left = music.secondsLeft(now: context.date) {
                        Text(MusicProgress.leftWords(seconds: left))
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
            .playtestControl("Music progress", detail: music.progress.map { "take \($0.take) of \($0.of)" } ?? "")
        }
    }

    private var takes: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Takes").font(.subheadline.weight(.medium))
            ForEach(Array(music.takes.enumerated()), id: \.offset) { index, take in
                takeRow(index, take)
            }
        }
    }

    private func takeRow(_ index: Int, _ take: MusicTake) -> some View {
        let inUse = editorState.placedMusicTake == index
        return HStack(spacing: 8) {
            Button {
                listen(index, take)
            } label: {
                Image(systemName: playing == index ? "stop.fill" : "play.fill")
                    .frame(width: 14)
            }
            .buttonStyle(.borderless)
            .help(playing == index ? "Stop" : "Listen")
            .playtestControl("Listen to take \(index + 1)", detail: playing == index ? "Stop" : "Listen")
            Text("Take \(index + 1)")
            if let bpm = take.bpm {
                Text("\(Int(bpm.rounded())) BPM").foregroundStyle(.secondary)
            }
            Spacer()
            if inUse {
                Label("In Use", systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.tint)
            } else {
                Button("Use") {
                    player?.stop()
                    playing = nil
                    Task { await editorState.placeMusicTake(index, asLayer: music.asLayer && hasMusicUnder) }
                }
                .playtestControl("Use take \(index + 1)", detail: "Use")
            }
        }
        .monospacedDigit()
    }

    private func listen(_ index: Int, _ take: MusicTake) {
        player?.stop()
        if playing == index {
            playing = nil
            return
        }
        player = try? AVAudioPlayer(contentsOf: URL(fileURLWithPath: take.path))
        player?.play()
        playing = player == nil ? nil : index
    }

    private var buttons: some View {
        HStack {
            Spacer()
            if music.making {
                Button("Cancel", role: .cancel) { editorState.cancelMakingMusic() }
                    .keyboardShortcut(.cancelAction)
                    .playtestControl("Cancel", detail: "Make Music")
            } else {
                Button("Done") {
                    player?.stop()
                    music.isAsking = false
                }
                .keyboardShortcut(.cancelAction)
                .playtestControl("Done", detail: "Make Music")
                if MusicServer.isInstalled {
                    Button(music.takes.isEmpty ? "Make" : "Make More") { editorState.makeMusicFromTheSheet() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(music.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                  || music.seconds < MusicRequest.shortestSeconds)
                        .playtestControl("Make", detail: "Make Music")
                }
            }
        }
    }
}
