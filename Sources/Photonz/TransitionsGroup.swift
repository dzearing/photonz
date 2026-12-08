import PhotonzCore
import SwiftUI

/// **Transitions**: every transition as a tile, to browse, search and drag
/// onto a cut (`video-transitions.html`, `#gEffects`). Premiere's Effects
/// panel with Video Transitions open, in the panel rather than only in the
/// picker that opens at a cut, so there is somewhere to find a transition
/// before any cut is in hand.
///
/// A tile dragged onto a cut on the timeline puts that transition there
/// (`TransitionDrag.swift`). A click puts it on the cut in hand, when there is
/// one, and either way picks the tile for the header's plus menu. A right
/// click has the same two verbs as the plus menu, for that tile.
struct TransitionsGroup: View {
    @Environment(EditorState.self) private var editorState
    @State private var query = ""
    /// The one tile playing, the one under the pointer. The rest are still.
    @State private var hovered: ClipTransitionKind?

    /// The mock's line under the grid, longer than the panel's budget, so it
    /// sits behind the header's question mark in the mock's words. Its first
    /// half is said in the panel too, as the hint, while no cut is picked.
    static let sectionHelp = "Drag a tile onto a cut, or pick one to apply it to the selected cut. "
        + "Every transition rides the same keyframe and easing engine as the rest of the timeline."

    /// The mock's `.mt` line under each name: what the transition does, in a
    /// few words.
    static func blurb(_ kind: ClipTransitionKind) -> String {
        switch kind {
        case .dissolve: "opacity fade"
        case .dipToBlack: "fade through black"
        case .dipToWhite: "fade through white"
        case .push: "A pushed out"
        case .wipe: "B wiped over"
        case .blurThrough: "blur and blend"
        case .flip: "turns over in 3D"
        case .cube: "a box turning"
        case .swing: "A swung away"
        case .doorway: "A opens as doors"
        case .revolve: "a revolving door"
        case .pushInDepth: "slides back in 3D"
        // The modern set: the mock's Slide keeps its own words.
        case .whipPan: "whip with blur"
        case .zoomThrough: "zooms through"
        case .spin: "spins with blur"
        case .flash: "cut on a flash"
        case .lightLeak: "warm light across"
        case .lightSweep: "a band of light"
        case .circleReveal: "opens in a circle"
        case .slide: "B slides over"
        case .matchCut: "one thing carried over"
        }
    }

    private var shown: [ClipTransitionKind] {
        let words = query.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else { return ClipTransitionKind.allCases }
        return ClipTransitionKind.allCases.filter {
            $0.title.localizedCaseInsensitiveContains(words)
                || Self.blurb($0).localizedCaseInsensitiveContains(words)
        }
    }

    /// The section's one hint line, while no cut is picked: what the tiles
    /// are for, said where they are (the mock's own line, in fewer words).
    static let hint = "Drag a tile onto a cut on the timeline"

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !editorState.isACutPicked {
                Text(Self.hint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .playtestField("Transitions hint")
            }
            searchField
            VideoKit.TileGrid(columns: 2, spacing: 8) {
                ForEach(shown, id: \.self) { kind in tile(kind) }
            }
            .animation(.easeOut(duration: 0.15), value: shown)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    /// The mock's `.libtools .srch`, the same box the Library shelf has.
    private var searchField: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            TextField("Search transitions", text: $query)
                .textFieldStyle(.plain)
                .font(.caption)
                .onSubmit { if let first = shown.first { pick(first) } }
                .nameFieldKeys(canCommit: !shown.isEmpty,
                               commit: { if let first = shown.first { pick(first) } },
                               revert: { query = "" })
                .accessibilityLabel("Search transitions")
                .playtestControl("Search transitions", detail: "Transitions")
            if !query.isEmpty {
                Button { query = "" } label: {
                    // quiet on purpose: the Mac's own search field draws its clear button
                    // this light, and it is part of the field rather than a button beside it
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .panelHelp("Clear the search")
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary))
    }

    private func tile(_ kind: ClipTransitionKind) -> some View {
        let isDefault = editorState.defaultTransitionKind == kind
        return VideoKit.Tile(name: kind.title, detail: Self.blurb(kind),
                             isSelected: editorState.transitionsGroupKind == kind,
                             emphasis: .cut, thumbnailHeight: 30) {
            TransitionTileFace(style: TransitionPicker.style(kind), plays: hovered == kind)
        }
        .overlay(alignment: .topTrailing) {
            if isDefault { TransitionPicker.defaultKeycap(kind, in: "Transitions") }
        }
        .onTapGesture { pick(kind) }
        .onDrag {
            editorState.transitionsGroupPick = kind
            editorState.transitionTileLifted = kind
            return TransitionDrag.itemProvider(kind)
        } preview: {
            TransitionTileFace(style: TransitionPicker.style(kind), plays: false)
                .frame(width: 64, height: 30)
                .clipShape(RoundedRectangle(cornerRadius: 5))
        }
        .contextMenu {
            Button("Apply to Every Cut") { editorState.putTransitionOnEveryCut(kind) }
            Button("Set as Default Transition") { editorState.setDefaultTransition(kind) }
                .disabled(isDefault)
        }
        .playtestHover("\(kind.title) tile in Transitions") { inside in
            if inside { hovered = kind } else if hovered == kind { hovered = nil }
        }
        // One name for a walk: a tile it can press and pick up.
        .playtestTarget(kind.title, kind: .tile, detail: "Transitions",
                        payload: { TransitionDrag.itemProvider(kind) })
        .panelHelp(isDefault ? "\(kind.title), \u{2318}T" : kind.title)
        .accessibilityAddTraits(.isButton)
    }

    /// A click: on the cut in hand when there is one, and the plus menu's
    /// subject either way.
    private func pick(_ kind: ClipTransitionKind) {
        editorState.pickTransitionTile(kind)
    }
}

/// The group header's plus (`#efxMenu`): the picked tile on every cut, or as
/// the one ⌘T puts on.
struct TransitionsGroupMenu: View {
    @Environment(EditorState.self) private var editorState

    var body: some View {
        let state = editorState
        let kind = state.transitionsGroupKind
        let help = "\(kind.title) on every cut, or as the default"
        return VideoKit.HeaderMenu(label: "Add transition", symbol: "plus", help: help, choices: [
            .item("Apply to Every Cut") { state.putTransitionOnEveryCut(kind) },
            .item("Set as Default Transition", isEnabled: state.defaultTransitionKind != kind) {
                state.setDefaultTransition(kind)
            },
        ])
        .fixedSize()
        .panelHelp(help)
        .playtestControl("Transitions menu", detail: "the plus on the Transitions header")
    }
}

extension EditorState {

    /// Whether the panel carries the Transitions group: a document with time
    /// that has a recording on its timeline, which is where cuts come from.
    var showsTransitionsGroup: Bool {
        guard Experiments.shared.transitionsAtACutEnabled, documentHasTime, let document else { return false }
        return document.hasTimelineClip { $0.movie != nil }
    }

    /// Whether a cut itself is picked, rather than a clip with the playhead
    /// near one of its joins: only then does a click on a tile mean it.
    var isACutPicked: Bool { selectedEditPoint != nil || selectedClipCutIndex != nil }

    /// The tile the group shows picked and its plus menu acts on: what is on
    /// the picked cut, else the one clicked last, else the default.
    var transitionsGroupKind: ClipTransitionKind {
        if isACutPicked, let kind = cutInHand?.cut.transition?.kind { return kind }
        return transitionsGroupPick ?? defaultTransitionKind
    }

    /// A tile clicked in the Transitions group: picked, and put on the picked
    /// cut when there is one (the mock's "pick one to apply it to the selected
    /// cut"). A cut that cannot pay for it says so on the canvas and offers
    /// the kind it can take. With no cut picked, every place the tile could
    /// go lights up on the timeline, so the click answers where to take it.
    func pickTransitionTile(_ kind: ClipTransitionKind) {
        transitionsGroupPick = kind
        guard isACutPicked, canWorkWithClipTransitions, let inHand = cutInHand else {
            flashTransitionSpots(kind)
            return
        }
        putTransition(kind, on: [.cut(inHand.place)])
    }
}
