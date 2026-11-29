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

    /// Words that start a request, a click each; any words do.
    static let moods = ["Epic build with a drop", "Calm and premium", "Tense reveal", "Playful", "Emotional",
                        "Corporate uplifting"]

    var body: some View {
        @Bindable var music = editorState.music
        VStack(alignment: .leading, spacing: 14) {
            Text("Make Music")
                .font(.headline)
            if !MusicServer.isInstalled {
                notInstalled
            } else {
                Form {
                    TextField("Music", text: $music.prompt, prompt: Text("Calm piano that builds to a drop"))
                        .focused($promptFocused)
                        .disabled(music.making)
                        .playtestField("Music prompt")
                    LabeledContent("Moods") {
                        Menu("Choose") {
                            ForEach(Self.moods, id: \.self) { mood in
                                Button(mood) { music.prompt = mood }
                            }
                        }
                        .fixedSize()
                        .disabled(music.making)
                        .playtestControl("Music moods", detail: "Choose")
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
                    Task { await editorState.placeMusicTake(index) }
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
