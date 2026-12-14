import PhotonzCore
import SwiftUI

// The cut in the panel (`video-transition-wt.html`, `#propsCut`): two
// sections, Edit point and Transition, made of short labels and values. A cut
// is not a layer, so this is the one place it speaks for itself, including
// what it can afford.

/// **Edit point**: which clip goes out, which comes in, and the spare media
/// either side, the frames an overlap would be paid for with.
struct EditPointInspector: View {
    @Environment(EditorState.self) private var editorState

    var body: some View {
        if let cut = editorState.cutInHand {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    CutField(key: "Out", value: cut.outgoingName)
                    CutField(key: "In", value: cut.incomingName)
                }
                HStack(spacing: 7) {
                    CutField(key: "Spare after", value: spare(cut.cut.spareAfterOutMS), keepsValueWhole: true)
                    CutField(key: "Spare before", value: spare(cut.cut.spareBeforeInMS), keepsValueWhole: true)
                }
            }
            .padding(.horizontal, EditorChromeLayout.panelEdgeInset)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// What the section's question mark says: the mock's line about what
    /// spare media is (`#pSpareNote`), longer than a panel row may be.
    static let sectionHelp = ClipTransitionCopy.spareHelp

    private func spare(_ ms: Int?) -> String {
        ms.map { ClipTransitionCopy.short($0, display: editorState.timeDisplay) } ?? "any"
    }

    /// What the section's header says on its right: where the cut is on the
    /// document's clock, the number the ruler and the transport show.
    static func headerNote(_ editorState: EditorState) -> String? {
        editorState.cutInHand.map { "at \(editorState.timeDisplay.moment($0.atMS))" }
    }
}

/// One `.field` of the mock: a small key on the left and its value on the
/// right, in a box.
///
/// A clip's name gives way in the middle when the box is short. A few seconds
/// of spare never does: at the dock's default width "Spare before" left its
/// value a point short and it read "..." (2026-09-27), so there the key
/// shrinks a little instead and both read whole.
private struct CutField: View {
    let key: String
    let value: String
    var keepsValueWhole = false

    var body: some View {
        // The mock's gap between key and value is 6 at the least
        // (`.field`, `gap:6px` with the value pushed right). Spacing on the
        // stack AND a spacer counted it three times, 16 points, and a clip
        // called Sample Talk gave way in the Out box (2026-10-06).
        HStack(spacing: 0) {
            Text(key)
                .font(.system(size: 10))
                .foregroundStyle(VideoKit.Palette.faint)
                .lineLimit(1)
                .minimumScaleFactor(keepsValueWhole ? 0.8 : 1)
                .layoutPriority(1)
            Spacer(minLength: 6)
            Text(value)
                .font(.system(size: 11.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(VideoKit.Palette.ink)
                .lineLimit(1)
                .truncationMode(.middle)
                .fixedSize(horizontal: keepsValueWhole, vertical: false)
                .layoutPriority(keepsValueWhole ? 2 : 0)
                .panelReadout(value)
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 7).fill(VideoKit.Palette.panel))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(VideoKit.Palette.line))
        .accessibilityElement(children: .combine)
        .playtestField(key)
    }
}

/// **Transition**: what is on the cut in hand. Nothing yet is one button that
/// opens the tiles; something is a Type, a Length and a Curve, and for the
/// kinds that overlap, what it is paid with.
struct TransitionInspector: View {
    @Environment(EditorState.self) private var editorState

    var body: some View {
        if let inHand = editorState.shownCutInHand {
            VStack(alignment: .leading, spacing: 7) {
                if let transition = inHand.cut.transition {
                    type(inHand, current: transition.kind)
                    // The rest a pass after the click that put the transition
                    // on: built in the same pass as the tile click's timeline,
                    // canvas and picker work, they held it 70-80 ms
                    // (`an-editing-session-walk`, 2026-10-16).
                    PanelRowsArrival(after: 1, remembering: "transition rows") {
                        VStack(alignment: .leading, spacing: 7) {
                            length(inHand)
                            CurveRow(current: transition.curve, help: "How it moves from one shot to the other.") {
                                editorState.setClipTransitionCurve($0)
                            }
                            if transition.kind.hasDirection {
                                direction(transition.direction)
                            }
                            if transition.kind.carriesAnElement {
                                carries(inHand, current: transition.match)
                            }
                            motionBlur(transition.motionBlur)
                            sound(transition.sound)
                            if transition.kind.needsOverlap, inHand.cut.drawnTransition != nil {
                                VideoKit.FieldRow(label: "Paid with") {
                                    VideoKit.ValueFace(value: ClipTransitionCopy.paidWith(inHand.cut, display: editorState.timeDisplay))
                                        .panelReadout(ClipTransitionCopy.paidWith(inHand.cut, display: editorState.timeDisplay))
                                }
                                .panelHelp(inHand.cut.holdsFrames ? ClipTransitionCopy.holdsEdgeFramesHelp
                                           : "The spare footage it plays either side of the cut")
                                .playtestField("Paid with")
                            }
                            if transition.kind.needsOverlap {
                                alignment(current: transition.alignment)
                            }
                            if editorState.canHoldClipTransition {
                                hold(transition)
                            }
                        }
                    }
                } else {
                    VideoKit.FieldRow(label: "At the cut") {
                        Button {
                            editorState.openTransitionPicker(at: inHand.place, fromPanel: true)
                        } label: {
                            Label("Add transition", systemImage: "rectangle.righthalf.inset.filled.arrow.right")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .controlSize(.small)
                        .playtestControl("Add transition", detail: "Transition")
                        .transitionPicker(at: inHand.place, fromPanel: true, editorState: editorState)
                    }
                    .playtestField("At the cut")
                }
                let shortening = editorState.cutShorteningInHand
                if let warning = warning(inHand, shortening: shortening) {
                    Text(warning.line)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .panelHelp(warning.help)
                        .panelReadout(warning.line)
                        .playtestField("Transition warning")
                }
                if let shortening {
                    shorten(shortening, incomingName: inHand.incomingName)
                }
            }
            .padding(.horizontal, EditorChromeLayout.panelEdgeInset)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The one hint this section ever shows, and only when something is off:
    /// a later trim made the clips too short for the transition, or both
    /// sides read the same frames so a dissolve would show nothing. A label,
    /// with the reason in its hover tip. Frames held where the footage ran
    /// out are not something off: the Paid with row says so, and the Or row
    /// offers real footage instead.
    private func warning(_ inHand: DocumentCut, shortening: ClipCutShortening?) -> (line: String, help: String)? {
        let cut = inHand.cut
        if cut.transition != nil, cut.drawnTransition == nil {
            return (line: "Plays as a hard cut", help: "The clips here are too short for it")
        }
        if let drawn = cut.drawnTransition, let asked = cut.transition, drawn.lengthMS < asked.lengthMS {
            let now = ClipTransitionCopy.seconds(drawn.lengthMS)
            return (line: "Shortened to \(now)", help: "A trim made the clips too short for it")
        }
        if cut.isContinuous, cut.transition?.kind.needsOverlap ?? false {
            return (line: "Shows nothing here", help: "Both sides are the same frames")
        }
        return nil
    }

    /// **Or · Shorten the cut by 0.4s** (`#rowForce`): at a cut whose
    /// transition holds edge frames, the way to play real footage through it
    /// instead. Offered, never taken, because it moves the incoming clip and
    /// everything after it.
    private func shorten(_ shortening: ClipCutShortening, incomingName: String) -> some View {
        let title = ClipTransitionCopy.shortenTheCut(shortening)
        return VideoKit.FieldRow(label: "Or") {
            Button {
                editorState.shortenCutInHand()
            } label: {
                Label(title, systemImage: "arrow.right.and.line.vertical.and.arrow.left")
                    .font(.system(size: 11, weight: .medium))
            }
            .controlSize(.small)
            // Whole or not at all: the row puts it under "Or" before it
            // would cut the length off the end of its words.
            .fixedSize()
            .playtestControl("Shorten the cut", detail: title)
            .panelHelp(ClipTransitionCopy.shorteningHelp(shortening, incomingName: incomingName))
        }
        .playtestField("Or")
    }

    private func type(_ inHand: DocumentCut, current: ClipTransitionKind) -> some View {
        // The flat ones, then the ones that turn in depth, then the modern
        // set, then a hard cut.
        let flat = ClipTransitionKind.allCases.filter { !$0.isInDepth && !$0.isModern && !$0.carriesAnElement }
        func pick(_ kinds: [ClipTransitionKind]) -> [VideoKit.Choice] {
            .picking(kinds, current: current, title: \.title, isEnabled: { inHand.cut.canAfford($0) }) { kind in
                editorState.setTransition(kind, at: inHand.place)
            }
        }
        return VideoKit.DropdownRow(
            label: "Type", value: current.title,
            choices: pick(flat) + [.divider] + pick(ClipTransitionKind.inDepth)
                + [.divider] + pick(ClipTransitionKind.modern)
                + [.divider] + pick(ClipTransitionKind.element)
                + [.divider, .item("Hard Cut") { editorState.setTransition(nil, at: inHand.place) }])
        .playtestField("Type")
    }

    /// **Direction**: the way the outgoing shot leaves, for the kinds that
    /// turn in depth.
    private func direction(_ current: TitleDirection) -> some View {
        let title: (TitleDirection) -> String = { $0.rawValue.capitalized }
        return VideoKit.DropdownRow(
            label: "Direction", value: title(current),
            choices: .picking(TitleDirection.allCases, current: current, title: title) {
                editorState.setClipTransitionDirection($0)
            })
        .panelReadout(title(current))
        .playtestField("Direction")
        .panelHelp("Which way the outgoing shot leaves.")
    }

    /// **Carries**, for a match cut: what flies into the next shot. Every
    /// layer the two shots share by name (Magic Move), or one of them. A
    /// region an agent set is shown as one and kept until another is picked.
    @ViewBuilder
    private func carries(_ inHand: DocumentCut, current: TransitionMatch?) -> some View {
        let names = editorState.document?.matchCutNames(at: inHand.place) ?? []
        if names.isEmpty, current == nil {
            // Two recordings share no layer names, so nothing is carried
            // until a region is given: say so rather than offer a choice
            // that changes nothing.
            VideoKit.FieldRow(label: "Carries") {
                VideoKit.ValueFace(value: "Nothing").panelReadout("Nothing")
            }
            .playtestField("Carries")
            .panelHelp("Layers named alike, or a region.")
        } else {
            carriesChoice(names: names, current: current)
        }
    }

    private func carriesChoice(names: [String], current: TransitionMatch?) -> some View {
        var options: [TransitionMatch?] = [nil] + names.map { TransitionMatch(fromLayer: $0) }
        if let current, !options.contains(current) { options.append(current) }
        let title: (TransitionMatch?) -> String = { TransitionMatch.carriesTitle($0) }
        return VideoKit.DropdownRow(
            label: "Carries", value: title(current),
            choices: .picking(options, current: current, title: title) {
                editorState.setClipTransitionMatch($0)
            })
        .panelReadout(title(current))
        .playtestField("Carries")
        .panelHelp("What flies into its place in the next shot.")
    }

    /// **Motion blur**: what moves is smeared the way a camera films it.
    private func motionBlur(_ isOn: Bool) -> some View {
        VideoKit.FieldRow(label: "Motion blur") {
            HStack {
                Spacer(minLength: 0)
                Toggle("", isOn: Binding(get: { isOn }, set: { editorState.setClipTransitionMotionBlur($0) }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .playtestControl("Motion blur", detail: isOn ? "on" : "off")
            }
        }
        .panelReadout(isOn ? "On" : "Off")
        .playtestField("Motion blur")
        .panelHelp("Smears what moves while the shutter is open.")
    }

    /// **Sound**: a whoosh, hit or riser that lands with the move, cut from
    /// the video's own music (`TransitionSoundBars.swift`). The quick kinds
    /// carry one unless turned off; with no music under the video there is
    /// nothing to cut one from and the choice waits until there is.
    private func sound(_ current: MusicEffectKind?) -> some View {
        let order: [MusicEffectKind?] = [nil, .whoosh, .hit, .riser, .tap]
        let title: (MusicEffectKind?) -> String = { $0?.title ?? "None" }
        return VideoKit.DropdownRow(
            label: "Sound", value: title(current),
            choices: .picking(order, current: current, title: title) {
                editorState.setClipTransitionSound($0)
            })
        .panelReadout(title(current))
        .playtestField("Sound")
        .panelHelp(editorState.musicForEffects == nil
                   ? "Cut from the video's music. Add music to hear it."
                   : "Cut from the video's music, landing with the move.")
    }

    /// **Length** (`#rowLen`): the mock's "1.0s" on the row, and on a dip
    /// each choice says how it splits, out and back in.
    private func length(_ inHand: DocumentCut) -> some View {
        let now = inHand.cut.drawnTransition?.lengthMS ?? 0
        let kind = inHand.cut.drawnTransition?.kind ?? .dissolve
        return VideoKit.DropdownRow(
            label: "Length", value: ClipTransitionCopy.length(now, display: editorState.timeDisplay),
            choices: .picking(editorState.clipTransitionLengthOffers, current: now,
                              title: { ClipTransitionCopy.lengthChoice($0, of: kind, display: editorState.timeDisplay) }) {
                editorState.setClipTransitionLength($0)
            })
        .playtestField("Length")
    }

    /// **The overlap sits** (`#rowAlign`): its name over a bar that fills the
    /// row, as the mock lays it out, because three places side by side need
    /// the whole width to read whole.
    private func alignment(current: ClipTransitionAlignment) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            PanelRowLabel(text: "The overlap sits")
            SegmentedControl("The overlap sits", selection: current,
                             options: ClipTransitionAlignment.allCases.map { .init($0, $0.title) },
                             fallsBackToSystem: false) {
                editorState.setClipTransitionAlignment($0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .panelReadout(current.title)
        .playtestField("The overlap sits")
    }

    /// **Hold on black** (`#rowHold`): how long a dip stays on its colour.
    /// The one row in this section that moves anything on the timeline.
    private func hold(_ transition: ClipTransition) -> some View {
        let label = ClipTransitionCopy.holdLabel(transition.kind)
        var stops = Set(ClipTransition.holdStopsMS)
        stops.insert(transition.holdMS)
        return VideoKit.DropdownRow(
            label: label, value: ClipTransitionCopy.length(transition.holdMS, display: editorState.timeDisplay),
            choices: .picking(stops.sorted(), current: transition.holdMS,
                              title: { ClipTransitionCopy.length($0, display: editorState.timeDisplay) }) {
                editorState.setClipTransitionHold($0)
            })
        .playtestField(label)
    }

    /// What the section's question mark says: the mock's own line about why
    /// some kinds cost spare and the dips do not (`#pickNote`), longer than a
    /// panel row may be.
    static let sectionHelp = ClipTransitionCopy.overlapHelp

    /// What the section's header says on its right: the kind on the cut, or
    /// None.
    static func headerNote(_ editorState: EditorState) -> String? {
        guard let inHand = editorState.cutInHand else { return nil }
        return inHand.cut.drawnTransition?.kind.title ?? "None"
    }
}

/// A cut picked fills Properties the way both transitions mocks draw it
/// (`video-transitions.html` and `video-transition-wt.html`, `#gProps`): one
/// group headed Properties, its chip and three dots on that header, and inside
/// it the two `.sec-h` sections, Edit point and Transition, each saying on its
/// right where the cut is or what is on it, with its question mark beside.
struct CutPropertiesInspector: View {
    @Environment(EditorState.self) private var editorState

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PropertiesSubsection(id: "editPoint", title: "Edit point",
                                 note: EditPointInspector.headerNote(editorState),
                                 help: EditPointInspector.sectionHelp, isFirst: true) {
                EditPointInspector()
            }
            PropertiesSubsection(id: "transition", title: "Transition",
                                 note: TransitionInspector.headerNote(editorState),
                                 help: TransitionInspector.sectionHelp, isFirst: false) {
                TransitionInspector()
            }
        }
        .padding(.bottom, 4)
    }
}

/// One `.section` inside a Properties group (a cut's, a modelled solid's pick): the mock's `.sec-h` (11pt in
/// the ink, the note in the faint ink on the far side) over its rows, with the
/// soft line between it and the one above.
struct PropertiesSubsection<Content: View>: View {
    let id: String
    let title: String
    let note: String?
    /// The question mark beside the title; none when its rows say it all.
    let help: String?
    let isFirst: Bool
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !isFirst {
                Rectangle()
                    .fill(VideoKit.Palette.line)
                    .frame(height: 1)
                    .padding(.horizontal, EditorChromeLayout.panelEdgeInset)
                    .padding(.vertical, 6)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let note {
                    Text(note)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(VideoKit.Palette.faint)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .panelReadout(note)
                        .playtestField("\(title) header")
                }
                if let help { SectionHelpMark(section: title, text: help) }
            }
            .padding(.horizontal, EditorChromeLayout.panelEdgeInset)
            .padding(.top, isFirst ? 6 : 0)
            content
        }
        // A guide points at the section by its id, wherever it is drawn: its
        // own group, or here inside the cut's Properties.
        .tutorialAnchor(.panelSection(id))
    }
}

/// The three dots on the Properties header while a cut is picked
/// (`video-transitions.html`, `#propMenu`): Copy the transition on the cut in
/// hand, Paste one copied from another cut onto it, and put its length back to
/// the usual one.
struct TransitionPanelMenu: View {
    @Environment(EditorState.self) private var editorState

    var body: some View {
        let place = editorState.cutInHand?.place
        let hasTransition = editorState.cutInHand?.cut.transition != nil
        let choices: [VideoKit.Choice] = [
            .item("Copy Transition", isEnabled: hasTransition, image: Self.copyImage) { [editorState] in
                if let place { editorState.copyTransition(at: place) }
            },
            .item("Paste Transition", isEnabled: place != nil && editorState.transitionOnClipboard != nil,
                  image: Self.pasteImage) { [editorState] in
                if let place { editorState.pasteTransitionOnClipboard(at: place) }
            },
            .item("Reset to Default Length", isEnabled: editorState.canResetClipTransitionLength,
                  image: Self.resetImage) { [editorState] in
                editorState.resetClipTransitionLength()
            },
        ]
        return VideoKit.HeaderMenu(label: "Transition Menu", symbol: "ellipsis",
                                   help: "Copy, paste or reset the transition", choices: choices)
            .fixedSize()
            .panelHelp("Copy, paste or reset the transition")
            .playtestControl("Transition Menu", detail: "the three dots on the Properties header with a cut picked")
    }

    private static let copyImage = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
    private static let pasteImage = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: nil)
    private static let resetImage = NSImage(systemSymbolName: "arrow.uturn.backward", accessibilityDescription: nil)
}
