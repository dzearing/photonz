import PhotonzCore
import SwiftUI

/// Make Music's Genre control: the dropdown face, opening a browser the way a
/// production music library's is laid out (the user, 2026-12-03: "piano
/// abstract, quiet low tones, soft wind and relaxing beach sounds"). Families
/// on the left, the picked family's entries on the right, so any of the
/// catalog is two clicks away, and a search field over both that finds an
/// entry by its name, its family or what it goes under.
///
/// Each entry's row says what it goes under and its tempo (or that it has no
/// beat), so a person tells a bed for a voice from a reel cue before they
/// make anything. Picking one fills the request with its words and tempo,
/// and sets Peak to None for one that does not build.
struct MusicGenrePicker: View {
    /// The entry the request's words are, nil for words of the person's own.
    let current: MusicGenre?
    let pick: (MusicGenre) -> Void

    @State private var isOpen = false
    private var preview: MusicGenrePreviewPlayer { MusicGenrePreviewPlayer.shared }
    @State private var family: String = MusicFamily.all.first?.id ?? ""
    @State private var query = ""
    @FocusState private var searching: Bool

    var body: some View {
        VideoKit.ListDropdown(value: current?.name ?? "Custom", isOpen: $isOpen, willOpen: {
            query = ""
            family = current?.family ?? family
        }) {
            browser
                .onDisappear { preview.stop() }
        }
        .playtestControl("Music genre", detail: current?.name ?? "Custom")
        .frame(width: 160, alignment: .leading)
    }

    private var shown: [MusicGenre] {
        query.trimmingCharacters(in: .whitespaces).isEmpty
            ? MusicFamily.all.first { $0.id == family }?.genres ?? []
            : MusicGenre.search(query)
    }

    private var browser: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Search", text: $query, prompt: Text("Search genres"))
                .textFieldStyle(.roundedBorder)
                .focused($searching)
                .playtestField("Genre search")
            HStack(alignment: .top, spacing: 8) {
                families
                Divider()
                entries
            }
            .frame(height: 300)
        }
        .padding(10)
        .frame(width: 460)
        .onAppear { searching = true }
    }

    private var families: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(MusicFamily.all) { f in
                let isOn = query.isEmpty && f.id == family
                Button {
                    query = ""
                    family = f.id
                } label: {
                    HStack {
                        Text(f.name).font(.callout)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                    .padding(.horizontal, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .background(RoundedRectangle(cornerRadius: 5)
                    .fill(isOn ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.clear)))
                .playtestControl(f.name, detail: "Genre family")
            }
            Spacer(minLength: 0)
        }
        .frame(width: 150)
    }

    private var entries: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(shown) { g in row(g) }
                if shown.isEmpty {
                    Text("No match").font(.callout).foregroundStyle(.secondary).padding(6)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func row(_ g: MusicGenre) -> some View {
        HStack(spacing: 2) {
            pickRow(g)
            previewButton(g)
        }
    }

    /// Plays a short take of the entry before choosing it: made the first
    /// time (a spinner while the model works), instant after. Pressing it
    /// again, or picking, stops it.
    private func previewButton(_ g: MusicGenre) -> some View {
        Button {
            preview.toggle(g)
        } label: {
            ZStack {
                if preview.making == g.id {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: preview.playing == g.id ? "stop.fill"
                          : preview.failed == g.id ? "exclamationmark.triangle" : "play.fill")
                        .font(.caption)
                        .foregroundStyle(preview.isBusy(g) ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
                }
            }
            .frame(width: 22, height: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(preview.failed == g.id ? "Could not make a preview" : preview.isBusy(g) ? "Stop" : "Preview")
        .accessibilityLabel("Preview \(g.name)")
        .playtestControl("Preview \(g.name)", detail: preview.playing == g.id ? "Playing"
                         : preview.making == g.id ? "Making" : "Preview")
    }

    private func pickRow(_ g: MusicGenre) -> some View {
        Button {
            preview.stop()
            pick(g)
            isOpen = false
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "checkmark")
                    .font(.caption2.weight(.semibold))
                    .opacity(current == g ? 1 : 0)
                    .frame(width: 11, alignment: .leading)
                VStack(alignment: .leading, spacing: 1) {
                    Text(g.name).font(.callout)
                    Text(g.usedUnder)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(Self.pace(g))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .padding(.vertical, 3)
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(g.usedUnder)
        .playtestControl(g.name, detail: "Music genre")
    }

    /// The row's tempo: beats a minute, or that a bed has no beat and a
    /// soundscape loops.
    static func pace(_ g: MusicGenre) -> String {
        switch g.kind {
        case .soundscape: "Loops"
        case .bed: "No beat"
        case .music: g.bpm.map { "\(Int($0)) BPM" } ?? "Free tempo"
        }
    }
}
