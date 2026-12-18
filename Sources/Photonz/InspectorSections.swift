// The panel's section vocabulary: the list of sections and what each one is called, the collapsible section shell and its resize handles, and the drops a section accepts.

import AppKit
import PhotonzCore
import SwiftUI

/// The dock's scrolling area as a coordinate space, so a section can say where
/// it sits relative to what is on screen rather than to the window.
let inspectorDockSpace = "inspector.dock"
/// The whole panel as a coordinate space, its top where the pick's scroller
/// starts, so a walk can read a list in the pane at the bottom against the
/// same origin as everything above it (`PanelListsPane`).
let inspectorPanelSpace = "inspector.panel"

/// The sections of the inspector, in their default order. `rawValue` persists.
enum InspectorSectionID: String, CaseIterable {
    case layers
    case measureTool
    case wandTool
    // The paint bucket's Tolerance, Anti-alias and Contiguous, while it is in
    // hand: settings by D15's test, like the wand's tolerance beside it.
    case fillTool
    case cropTool
    // The Zoom Callout tool's own setting (`next-callout-shape`): whether the
    // next callout comes out a box or a circle. It sits with the other
    // tool-in-hand sections, and the picked-callout section below carries the
    // same choice for one that is already on the canvas.
    case calloutTool
    // The Lens tool's own settings (Next, `next-lens`): what the next lens you
    // draw does to the picture underneath it, and how hard. Beside the other
    // tool-in-hand sections, with the picked-lens section below carrying the
    // same two for one already on the canvas.
    case lensTool
    // The brush in hand (Next, `next-brush`): its name, group and settings,
    // driven by the tile picked in the Library or the chooser
    // (`brush-library.html`, Properties).
    case brushTool
    case measurements
    // Above Position & Size, because the two answer the same question at
    // different scales: where do these sit, and where does this one sit.
    case arrange
    // WHAT you have picked, before anything about where it sits: an original
    // component's name and its versions, and a copy's Version row and knobs.
    // Above Position & Size on purpose (2026-09-06). It used to sit under
    // Layout, which is the tallest section in the dock, and that put the
    // Version row — the biggest single fact about a copy — below the bottom of
    // the panel on a laptop window: you had to scroll to find out which
    // version you were looking at. Identity first, then where it is, then what
    // it looks like.
    case component
    // The sections named after the thing you have picked: Rectangle, Text,
    // Measurement, Zoom Callout, Collage, Canvas. They sit here, straight
    // under what the document holds and above everything general, because the
    // panel should answer "what did I just click" before it explains position,
    // colour and effects — the same rule Component follows just above.
    //
    // They used to trail Colour and Effects, which on a laptop window put them
    // below the bottom of the panel: on a marked-up screenshot even the header
    // was off screen, so there was no hint the settings existed at all (chosen
    // by the user on 2026-09-06, "Put what you picked first"). The cost is
    // that Colour, Effects and the X Y W H boxes each shift down by the height
    // of one section.
    case annotation
    // A picked zoom callout's own two settings, beside the shapes' own: how
    // much it magnifies and whether it is a box or a circle. Its ring is the
    // layer's border, so the ring's color stays in Color and its thickness
    // stays in Effects, like every other layer's.
    case callout
    // A picked lens's own two settings (Next, `next-lens`): what it does to
    // the picture underneath it and how hard. Its ring, its rounding and its
    // fade are the layer's own, so they stay in Appearance and Effects.
    case lens
    // A picked title's few knobs (Theme, Font Pair, Energy, Intensity,
    // Background) and then the part of it in hand, with its in, hold and out
    // (`TitleRestyle.swift`). Before Text, because they restyle the whole
    // title at once, before anybody needs to touch its words one by one.
    // A picked chart's data (`AnimatedChart.swift`): its rows, unit and
    // decimals. Above Title: the numbers are what a person came to change.
    case chart
    case title
    case titlePart
    case text
    // How the picked text's words come in, a line, a word or a letter at a
    // time (`TextReveal.swift`). Straight under Text, because it is about the
    // same words: what they say and look like, then how they arrive.
    case reveal
    case measure
    case collage
    case canvas
    // The camera every frame is seen through, a setting of the frame: with
    // the canvas picked, under the canvas's own settings (decision card
    // `...-where-does-the-camera-live`, option A).
    case camera
    // The one light the scene is lit by, a setting of the frame like the
    // camera, straight under it (`SceneLight`).
    case light
    case geometry
    case frame
    // The column layout a selected screen is designed to (Next, `next-frames`).
    // Directly under Frame, because Frame says how big the screen is and this
    // says what it is laid out on. Its own section rather than three more rows
    // inside Frame, so the app's two grid-ish things each have their own place
    // with their own words: Columns on a screen, Grid on the canvas.
    case columns
    // Where the pieces sit when something is resized (Next, `next-placement`).
    // Under Frame, because Frame says how big the box is and this says what
    // happens to what is in it when that box changes.
    case placement
    // Every color the picked layers wear, and one place to set them all at
    // once. Under the per-kind sections, because those say what the thing IS
    // and this says what it looks like, and it sits in the SAME place whether
    // one layer is picked or twenty: adding to the selection widens what a row
    // answers for and never moves the row.
    //
    // With the Appearance/Effects split on (`next-shape-parts`) these two rise
    // to sit directly under Layers, in this order, which the user asked for on
    // 2026-09-07: they are the two sections touched on every single layer, so
    // they are the two that must never need scrolling to. That is a one-time
    // move of a saved order rather than a change here, so the release without
    // the split keeps the arrangement it has always had.
    case color
    // Fade, corners, blur and border: the look of the thing, right beside the
    // colors it is painted, because they are the same question. This is the
    // section people reach for most and it used to sit under Shadow and every
    // per-kind section, which in a normal window put Corner Radius below the
    // bottom of the panel (reported 2026-09-03).
    case effects
    // What this layer has been told to CHANGE over time (Next, `next-motion`).
    // Directly under Effects, because it is the same list read the same way:
    // a header with a plus, rows with a switch and a name and a summary,
    // settings that unfold. The only difference is what a row means — an
    // Effects row is something the layer paints, a Motion row is something
    // about it that changes.
    // Where the camera is pointed on the picked CLIP, and where it goes next
    // (Next, `next-punch-in-and-hold`). ABOVE Motion, which shows the very same
    // move broken into its two properties: this is the whole move in two
    // buttons, and that is its parts, so the short way round comes first
    // (`ClipReframe.swift`).
    // Every value of the picked layer that can change over time, each with a
    // key diamond (Next, `every-value-in-the-panel-has-a-key-diamond`).
    // Present in a document with time, for one picked layer, and ABOVE
    // Reframe and Motion: those are two ways of making a move, and this is
    // the list of what is moving and where its keys are, which is what the
    // mock's clip detail pane leads with ("Animating").
    // ...and it is that whole pane now, headed Properties with the picked
    // thing's kind beside it: the clip line, then only what is animating
    // (`PropertiesPane.swift`, 2026-09-25). The raw id stays for saved orders.
    case keys
    // How the picked layers are turned and placed in space: Rotation X and Y,
    // Depth and Pivot depth (Next, `next-turn-in-depth`, `video-depth.html`).
    // Under Properties, as the mock stacks it under Position & Size: where it
    // is, then how it is turned in space, then how it looks.
    case space3D
    // What a 3D model layer shows on its surfaces (`ModelInspector`), under
    // the 3D section that turns it.
    case model
    // While the modelling view is up (`modeler.html`, "The panel while
    // modelling"): Properties, its chip Face, Edge or Model, holding the
    // pick's own section and its Finish. The only section then, under Layers.
    case modelerPick
    case reframe
    case motion
    // What happens at the CUT you have picked (Next,
    // `next-transitions-at-a-cut`). It sits with the other things that are
    // about what is in your hand rather than about the whole layer, and it is
    // the only section in the panel whose subject is not a layer at all: a cut
    // is the moment one piece stops and the next starts
    // (`docs/design/video-transitions.md`).
    //
    // Edit point comes first, as the mock draws them (`video-transition-wt`):
    // which clips meet here and what spare each side has, then what is on it.
    case editPoint
    case transition
    // The zoom picked on a recording's Zoom lane (Next, `next-zoom-regions`).
    // Beside the cut's sections, because it is the same kind of subject: a
    // thing in your hand on the timeline rather than the whole layer.
    case zoom
    // A track picked on its header: its switches and what is on it. The same
    // kind of subject as a cut or a zoom, a thing in your hand on the timeline
    // rather than a layer, and it answers for the panel alone the same way.
    case track
    // What the picked PIECE does with time: how fast it plays
    // (`next-speed-a-stretch`), and holding one of its frames
    // (`next-hold-on-a-frame`). Right under Transition because they are the two
    // sections about what is in your hand on the timeline rather than about the
    // whole layer: one is the join between two pieces, this is a piece.
    //
    // Named Time rather than Speed because the freeze clickthrough is right
    // that they are one thing: "everything about how a clip behaves in time
    // lives in one place: freeze, speed, and hold". Two sections here would be
    // two places to look for one question.
    case speed
    // How loud the picked layer plays and what shapes it (Next,
    // `next-sound-on-the-timeline`). Directly above Motion because they are the
    // same shape of thing said about two different properties: something about
    // this layer that changes as the document runs. Present only when what is
    // picked makes a sound at all, which is a clip or a piece of sound and
    // nothing else in any document anybody has.
    case sound
    // How long the picked sound fades in and out, and the curve both follow
    // (`pages/video-audio.html`, the Fades section). Directly under Sound,
    // where the mock puts it, and present exactly when Sound is.
    case fades
    // Boost or cut before the Volume fader, and Normalize. Under Fades, in the
    // audio mock's per-selection slot (`#chExtra`), so the Channel strip above
    // keeps the one Volume row the mock draws; present exactly when Channel is.
    case gain
    // What is put ON the picked sound: noise reduction now, EQ and a
    // compressor on its menu (`pages/video-audio.html`, `#gEffects`). Under
    // Gain, the last of the sound's own sections, as the mock stacks its
    // Effects group under the channel strip; present exactly when Channel is.
    // Titled Audio Effects rather than the mock's Effects, Premiere's own
    // name for it, because a picked clip already brings the layer's Effects.
    case soundEffects
    // Having the app write the words off the sound (Next,
    // `next-captions-from-the-sound`). Directly under Sound, because it is the
    // one thing you do WITH a recording's sound that is not about how loud it
    // is, and because the sound is what it is written from. Present wherever
    // this document has time and something in it makes a sound, rather than
    // only when a caption is picked: it is the surface you go to in order to
    // HAVE captions, so it cannot depend on already having one.
    case captions
    // Shadow stays at the bottom. It is part of the same look family as Color
    // and Effects, but it is a switch you set once rather than a slider you
    // pull, and it is the tallest section in the panel: putting it above the
    // picked thing's own settings would push THOSE off the bottom instead.
    case shadow
    // The transitions to browse and drag onto a cut (Next,
    // `video-transitions.html`, `#gEffects`): Premiere's Effects panel with
    // Video Transitions open. Under the property sections and above the
    // shelf, as the mock stacks Properties, Effects and Library: like the
    // shelf it is somewhere you fetch from, not what you have picked, so it is
    // present for any document with a recording on its timeline, cut or not.
    // Headed Transitions rather than the mock's Effects, because a picked clip
    // already brings the layer's own Effects section.
    case transitions
    // Ask's plan (Next, `next-ask`), where the mock puts its Agent group:
    // under the property sections, over the Library.
    case agent
    // The shelf sits under the property sections, where the mock puts it: it is
    // where you go to fetch something, not what the thing you have selected is.
    case library
    case libraryItem

    var title: String {
        switch self {
        case .layers: "Layers"
        case .measureTool: "Measure Tool"
        case .wandTool: "Magic Wand"
        case .fillTool: "Fill Tool"
        case .cropTool: "Crop Tool"
        case .calloutTool: "Zoom Callout Tool"
        case .lensTool: "Lens Tool"
        case .brushTool: "Brush"
        case .measurements: "Measurements"
        case .arrange: "Arrange"
        case .geometry: "Position & Size"
        case .frame: "Frame"
        case .columns: FrameColumnsCopy.section
        case .placement: "Layout"
        case .component: "Component"
        case .color: "Color"
        case .annotation: "Annotation"
        case .callout: "Zoom Callout"
        case .lens: LensCopy.sectionTitle
        case .chart: "Chart"
        case .title: "Title"
        case .titlePart: "Part"
        case .text: "Text"
        case .reveal: "Reveal"
        case .measure: "Measure"
        case .collage: "Collage"
        case .canvas: "Canvas"
        case .effects: "Effects"
        case .keys: "Properties"
        case .space3D: "3D"
        case .model: "Model"
        case .modelerPick: "Properties"
        case .camera: "Camera"
        case .light: "Light"
        case .motion: "Motion"
        case .reframe: "Reframe"
        case .editPoint: "Edit point"
        case .transition: "Transition"
        case .zoom: "Zoom"
        case .track: "Track"
        case .speed: "Time"
        // The audio mock's channel strip (`pages/video-audio.html`,
        // `#propBody`); the raw id stays `sound` for saved orders.
        case .sound: "Channel"
        case .fades: "Fades"
        case .gain: "Gain"
        case .soundEffects: "Audio Effects"
        case .captions: "Captions"
        case .shadow: "Shadow"
        case .transitions: "Transitions"
        case .agent: "Agent"
        case .library: "Library"
        // Replaced at draw time by the scope's own noun; this is the fallback.
        case .libraryItem: "Library Item"
        }
    }
}

/// The panel itself answering for a file let go anywhere it has no other drop
/// target: the empty space under the last section, and the gaps between the
/// sections.
///
/// There is no `validateDrop`, on purpose. Answering false there takes the
/// delegate out of the drag altogether, and then the panel could never say it
/// was about to REFUSE something — the refusal would live in the pointer and
/// nowhere else, which is the thing this surface was fixed for.
struct PanelFileDrop: DropDelegate {
    let editorState: EditorState

    /// Who is speaking, for the one-voice rule in `offerPanelDrop`.
    private var owner: AnyHashable { "inspector-panel" }

    func dropEntered(info: DropInfo) { offerFile(info) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: offerFile(info))
    }

    func dropExited(info: DropInfo) { editorState.endPanelDrop(from: owner) }

    func performDrop(info: DropInfo) -> Bool {
        let landing = editorState.incomingDropOnTop
        editorState.endPanelDrop(from: owner)
        return FileDrop.accept(info, into: editorState, landingAt: landing)
    }

    @discardableResult
    private func offerFile(_ info: DropInfo) -> DropOperation {
        guard FileDrop.isAboutAFile(info) else { return .forbidden }
        guard FileDrop.carriesUsableFile(info, into: editorState) else {
            editorState.offerPanelDrop(.refuses, from: owner)
            return .forbidden
        }
        editorState.offerPanelDrop(.accepts(editorState.incomingDropOnTop), from: owner)
        return .copy
    }
}

/// What the panel draws while something is in the air over it, so the only
/// sign of what is about to happen is not the shape of the pointer.
///
/// Two answers, told apart at a glance rather than by reading: a solid accent
/// edge with a faint wash means the panel will take this, and a dashed red
/// edge means it will not. The precise slot the picture will take is drawn by
/// the layers list itself, in the same drop line a dragged row already gets.
struct PanelDropAffordance: View {
    let offer: EditorState.PanelDropOffer?

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 10) }

    @ViewBuilder
    var body: some View {
        switch offer {
        case .accepts:
            shape
                .fill(Color.accentColor.opacity(0.07))
                .overlay { shape.strokeBorder(Color.accentColor, lineWidth: 2) }
                .padding(3)
        case .refuses:
            shape
                .strokeBorder(Color.red.opacity(0.55),
                              style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                .padding(3)
        case nil:
            EmptyView()
        }
    }
}

/// The one line the panel says while a saved text style is held over a row.
///
/// The ring on the row already says yes or no at the pointer. This says WHY,
/// which is the half a ring cannot carry: this is not text, it is locked, it is
/// already wearing that name. It is the same sentence the picture says while a
/// style is over the words, worked out in the same place, so the two surfaces
/// can never drift into promising different things.
///
/// It sits at one END of the list rather than under the pointer, which is the
/// one way it differs from the canvas: a sentence does not fit in a row this
/// narrow. Which end is whichever one the aimed row is NOT near, so it is a
/// glance away from the row it is about and never drawn over it.
struct StyleRowDropNote: View {
    let drop: StyleRowDrop?

    @ViewBuilder
    var body: some View {
        if let drop {
            Text(drop.note)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity)
                // Accent for a style that lands, a plain dark plate for one
                // that does not: the colour repeats what the ring on the row
                // says, so a glance is enough and reading is only needed for
                // the why.
                .background {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(drop.lands ? Color.accentColor : Color.black.opacity(0.78))
                }
                .shadow(color: .black.opacity(0.25), radius: 4, y: 1)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .transition(.opacity)
        }
    }
}

/// Takes a picture let go on a dock section the way the rest of the window
/// does.
///
/// A section answers for files because nothing behind it can: SwiftUI gives the
/// drag to the innermost target under the pointer and stops there, so a section
/// that answered for nothing made the top half of the panel refuse a picture
/// the bottom half was happily taking.
///
/// FILES ONLY, and that is the whole point of it. Reordering sections used to
/// come through here as well, riding on a system drag that carried the
/// section's name as text — which every drop target in the panel then read as
/// a payload it could not use, and answered with the red dashes that mean a
/// file would be refused. A reorder is now the panel's own gesture
/// (`reorderGesture`) and never reaches the drop machinery at all.
struct SectionFileDrop: DropDelegate {
    let item: InspectorSectionID
    let editorState: EditorState

    func dropEntered(info: DropInfo) { offerFile(info) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: offerFile(info))
    }

    func dropExited(info: DropInfo) {
        editorState.endPanelDrop(from: item)
        editorState.isLibraryTakingFiles = false
    }

    func performDrop(info: DropInfo) -> Bool {
        let landing = editorState.incomingDropOnTop
        editorState.endPanelDrop(from: item)
        if keepsOnShelf(info) {
            editorState.isLibraryTakingFiles = false
            return FileDrop.keepOnShelf(info, into: editorState)
        }
        return FileDrop.accept(info, into: editorState, landingAt: landing)
    }

    /// The Library is a bin: a recording, a sound or a picture let go on it
    /// goes on the shelf and nowhere else, where anywhere else in the panel it
    /// lands on the timeline or the picture (`video.html`, "Fill the Library";
    /// `video-title-wt.html`, a logo beside the footage).
    private func keepsOnShelf(_ info: DropInfo) -> Bool {
        item == .library && editorState.canImportMedia
            && (FileDrop.carriesMedia(info) || FileDrop.carriesPictureFile(info))
    }

    /// Tells the panel what it is about to do with the file in the air, and
    /// answers the pointer the same thing. A section is not a place in the
    /// stack, so a picture let go here lands on top — which is what the line
    /// at the top of the layers list is drawing while this is showing.
    @discardableResult
    private func offerFile(_ info: DropInfo) -> DropOperation {
        guard FileDrop.isAboutAFile(info) else { return .forbidden }
        // The shelf rings itself, so the whole panel does not light up as if
        // the file were landing in the picture.
        if keepsOnShelf(info) {
            editorState.endPanelDrop(from: item)
            editorState.isLibraryTakingFiles = true
            return .copy
        }
        guard FileDrop.carriesUsableFile(info, into: editorState) else {
            editorState.offerPanelDrop(.refuses, from: item)
            return .forbidden
        }
        editorState.offerPanelDrop(.accepts(editorState.incomingDropOnTop), from: item)
        return .copy
    }
}

// MARK: - Saying there is more past the cut

/// The "there is more this way" cue every shortened body in the dock wears: the
/// content fades out at whichever edge it has more content past.
///
/// A body the dock has shortened is cut off mid-control, and macOS hides its
/// scrollers until you scroll, so the first build of the dock's budget clipped
/// a sentence in half and gave no hint why: it read as a rendering fault rather
/// than as something that scrolls. The edge fading out is the ordinary way of
/// saying there is more, and it is only ever drawn where there really is.
///
/// Every scroller the dock squeezes wears it — the sections it wraps itself,
/// and the two that take the ceiling into their own scroller (the layers list
/// and the Library shelf). One idiom, so a cut means the same thing wherever
/// the panel cuts.
private struct ScrollEdgeFade: ViewModifier {
    /// Whether this body has been shortened at all. A body drawn at its own
    /// full height fades nothing: there is nothing past either edge, and the
    /// scroll geometry that would say so has not landed on the first frame.
    ///
    /// A FLAG rather than two branches around the modifier. Choosing between
    /// a masked scroller and a bare one changes the view's identity, so
    /// SwiftUI tears the scroller down and builds a new one every time a list
    /// crosses the threshold — which loses where it was scrolled to, and on
    /// 2026-09-22 lost the rows themselves: with the fade put on the layers
    /// list, `separate-whole-screenshot-walk` undid two runs, the list went
    /// from shortened to whole, and the panel then held no rows at all for a
    /// walk to read.
    var isShortened = true

    /// Which way a shortened body has more to show. Starts as "more below",
    /// which is what being shortened means, so the cue is right on the first
    /// frame rather than one scroll later.
    @State private var overflow = EdgeOverflow(above: false, below: true)

    /// Which edges of a shortened body have more content past them.
    private struct EdgeOverflow: Equatable {
        let above: Bool
        let below: Bool
    }

    /// Solid over the body, fading out at whichever edge has more past it.
    private var fade: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.black.opacity(0), .black],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: isShortened && overflow.above ? DockMetrics.bodyEdgeFade : 0)
            Rectangle()
            LinearGradient(colors: [.black, .black.opacity(0)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: isShortened && overflow.below ? DockMetrics.bodyEdgeFade : 0)
        }
    }

    func body(content: Content) -> some View {
        content
            // Which way there is more to see, so the edge that says so is only
            // drawn where it is true.
            .onScrollGeometryChange(for: EdgeOverflow.self) { geometry in
                EdgeOverflow(
                    above: geometry.contentOffset.y > 1,
                    below: geometry.contentOffset.y + geometry.containerSize.height
                        < geometry.contentSize.height - 1)
            } action: { _, edges in
                overflow = edges
            }
            .mask { fade }
            .animation(.easeOut(duration: 0.12), value: overflow)
    }
}

/// The panel's own top edge, under the title bar: a scroller there stops at
/// its frame, and fades its top while anything is scrolled up past it.
///
/// The title bar's right end holds Ask, View | Edit and the panel toggle, and
/// the panel runs up beside them. A SwiftUI scroller draws its content on into
/// the safe area above it, so a panel scrolled even a little slid its rows
/// straight under those buttons with nothing between them: a section header
/// read through Ask, a field you could see and not click (reported on a video
/// 2026-10-20, and true of a picture's Layers pane too). The clip is what
/// stops it: it is the scroller's own frame, which starts under the title bar.
///
/// It is a CLIP and a band over the top, never a mask over the scroller. The
/// first build (2026-11-09) masked the whole scroller, and a masked subtree on
/// macOS drops every focus a field asks for in code: Make Component's new Name
/// field, a copy's name, every field that takes the keyboard when it appears
/// all left it on the picture, so the name being typed went to the tools
/// instead (thirteen walks, `name-field-handback` first). A click still
/// focused them, which is why nothing else noticed. Even a mask of one plain
/// rectangle does it; `.clipped()` does not. So the fade is drawn OVER the
/// rows, in the panel's own material, rather than cut out of them.
private struct PanelTopEdge: ViewModifier {
    /// Whether anything is scrolled up past the top. Nothing is on the first
    /// frame, so the edge starts sharp, as a panel at rest should look.
    @State private var scrolled = false

    /// The panel's own material (`InspectorPanel` is `.regularMaterial`),
    /// solid at the top edge and gone 14pt down, so rows scrolled up past the
    /// edge thin out into the panel the way a masked fade would. Nothing at
    /// rest: its height is zero until something is scrolled up.
    private var fade: some View {
        Rectangle()
            .fill(.regularMaterial)
            .mask {
                LinearGradient(colors: [.black, .black.opacity(0)],
                               startPoint: .top, endPoint: .bottom)
            }
            .frame(height: scrolled ? DockMetrics.bodyEdgeFade : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > 1
            } action: { _, now in
                scrolled = now
            }
            .clipped()
            .overlay(alignment: .top) { fade }
            .animation(.easeOut(duration: 0.12), value: scrolled)
            // Where the edge is, for `expectTitleBarClear`. Nothing in the
            // shipping app.
            .panelTopEdgeProbe()
    }
}

extension View {
    /// Stops this panel scroller at its own top, under the title bar, and
    /// fades that edge while it is scrolled. See `PanelTopEdge`.
    func panelTopEdge() -> some View {
        modifier(PanelTopEdge())
    }

    /// Fades this scroller's top or bottom edge whenever it is showing less
    /// than it holds. See `ScrollEdgeFade`.
    ///
    /// - Parameter isShortened: false fades nothing. A scroller drawn at its
    ///   own content's height has nothing past either edge, and for one frame,
    ///   before the first scroll geometry lands, it would otherwise fade a
    ///   bottom edge on a complete list. It is a flag INSIDE the modifier and
    ///   not a branch around it, so a list crossing the threshold keeps the
    ///   same scroller: see `ScrollEdgeFade.isShortened`.
    func scrollEdgeFade(isShortened: Bool = true) -> some View {
        modifier(ScrollEdgeFade(isShortened: isShortened))
    }
}

/// A titled section with a chevron (tap to collapse) and a drag affordance on
/// its header (drag to reorder). Elegant/modern: clean header, smooth collapse.
struct CollapsibleSection<Content: View>: View {
    let title: String
    /// Folded, for a section with no `fold` of its own to read.
    var isCollapsed = false
    /// The dock's sections read their fold here, each from its own cell, so a
    /// click on one header redraws that section and not the whole panel
    /// (`PanelSectionFoldStore`).
    var fold: PanelFoldCell?
    let onToggle: () -> Void
    /// The header being dragged up or down the dock: where the pointer is in
    /// the dock's visible area, and how far it has carried this section.
    let onReorder: (CGFloat, CGFloat) -> Void
    /// The header let go.
    let onReorderEnd: () -> Void
    /// Optional header furniture between the title and the drag grip — the
    /// Measurements section puts its count badge and panel menu here.
    var accessory: AnyView?
    /// The mock's `.cnt`: what the group holds, in a pill right after the
    /// title (`Clip`, `Media`, `2`). Drawn only with the mock's headings on
    /// (`next-dock-headers`); without them a section says it in `accessory`.
    var chip: DockHeaderChip.Content?
    /// The height this body is allowed, past which it scrolls inside itself so
    /// the sections under it stay where they are. Nil is the normal case: the
    /// body is drawn whole, because the dock has room for all of it. See
    /// `DockHeightBudget`.
    var bodyCeiling: CGFloat?
    /// Whether the dock may ever shorten this body (a list section,
    /// `DockMetrics.scrollingSections`). Such a body always sits in its
    /// scroller, so a ceiling arriving or going is a height and never a
    /// rebuild: see `SectionBodyHost`.
    var mayBeShortened = false
    /// Told how tall the body would like to be, whether or not it got it. This
    /// is what the dock budgets from, and it is measured INSIDE the scroller,
    /// so it is the content's own height rather than the height it was given —
    /// the two being different is the whole point.
    var onBodyHeight: ((CGFloat) -> Void)?
    /// ...and how tall the header is, since a header whose words wrap is
    /// taller than the row it is pinned to.
    var onHeaderHeight: ((CGFloat) -> Void)?
    /// Where the body is DRAWN, in the dock's visible area: the window a
    /// shortened body shows through, and the body itself when it is whole.
    /// This is the room anything inside the section has, which is not the same
    /// as the room the dock has. See `LayersPanel.applyEffectReveal`.
    var onBodyFrame: ((CGRect) -> Void)?
    @ViewBuilder var content: () -> Content
    /// Whether this header's press has travelled far enough to have picked the
    /// section up. See `headerGesture`.
    @State private var isCarrying = false
    /// The pointer on the header, which lights the mock's heading up in ink.
    @State private var isHovering = false
    /// What the header says it is to VoiceOver, collapsed or expanded. It
    /// changes with the body leaving or rejoining what VoiceOver hears, after
    /// the motion rather than in the click's own frame; nil until the first
    /// fold, and then the fold.
    @State private var spokenFolded: Bool?

    /// Read here only to say it: the header is not redrawn by a fold. Only
    /// the chevron and the window the body is seen through are, each reading
    /// the fold for itself. A header redrawn by every click also rebuilt the
    /// menu at its far end (Transitions' plus, Properties' menu), every item's
    /// words and symbol, and that was a quarter of the fold: 11 to 13ms
    /// against 9 without it (`section-fold-motion-walk`, 2026-10-04).
    private var isFoldedUnwatched: Bool { fold?.isFoldedUnwatched ?? isCollapsed }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                    onHeaderHeight?($0)
                }
            SectionFoldWindow(fold: fold, isCollapsed: isCollapsed, bodyCeiling: bodyCeiling,
                              mayBeShortened: mayBeShortened,
                              onBodyHeight: onBodyHeight, onBodyFrame: onBodyFrame,
                              onSettled: { folded in
                                  if spokenFolded != folded { spokenFolded = folded }
                              },
                              content: content)
        }
    }

    private var header: some View {
        Group {
            if Experiments.shared.dockHeadersEnabled { mockHeaderRow } else { classicHeaderRow }
        }
        // Where a walk reads the heading's own leading edge back as a number,
        // so "the section's content lines up with its heading" is a
        // measurement rather than a picture.
        .panelStartProbe(.heading, owner: title)
        // Leading and trailing separately, and both on the panel's own margin:
        // the heading begins exactly where the rows under it do. It used to be
        // padded in by 12 against their 14, so every section's title started
        // two points left of its own content (measured 2026-09-08).
        .padding(.leading, EditorChromeLayout.panelStartInset)
        .panelEdgePadding()
        .padding(.vertical, 8)
        // A floor, not a fixed height: a header whose words grow still grows.
        .frame(minHeight: DockMetrics.headerRowHeight)
        .contentShape(Rectangle())
        .gesture(headerGesture)
        // Reached by Tab when keyboard navigation is on, as a button is, and
        // opened or shut with Space or Return. Focus for ACTIVATING only: a
        // click on the header never takes the keyboard, so Space after it
        // still plays the recording rather than folding the section again.
        .focusable(interactions: .activate)
        .onKeyPress(keys: [.space, .return]) { _ in
            onToggle()
            return .handled
        }
        .accessibilityAddTraits(.isButton)
        .accessibilityValue((spokenFolded ?? isFoldedUnwatched) ? "collapsed" : "expanded")
        .playtestHover { isHovering = $0 }
        .panelHelp("Drag to reorder • click to collapse")
        // Named for a scripted walk, so one can collapse a section, or pick it
        // up, by the words on it.
        .playtestControl("\(title) section", detail: "a dock section header")
    }

    /// The heading every mock draws (`.dgrp-h`): chevron, a small capital
    /// title in the faint ink, the chip right beside it, and the group's own
    /// buttons at the far edge. No grip: the whole header is the handle, and
    /// the help on it says so.
    private var mockHeaderRow: some View {
        HStack(spacing: 8) {
            SectionFoldChevron(fold: fold, isCollapsed: isCollapsed,
                               size: 9, weight: .bold, style: VideoKit.Palette.faint)
            Text(DockGroupHeader.title(title))
                .font(.system(size: DockGroupHeader.titleSize, weight: .semibold))
                .tracking(DockGroupHeader.titleTracking)
                .foregroundStyle(isHovering ? VideoKit.Palette.ink : VideoKit.Palette.faint)
                .lineLimit(1)
                .truncationMode(.tail)
                .accessibilityLabel(title)
            if let chip { DockHeaderChip(content: chip) }
            Spacer(minLength: 8)
            if let accessory { accessory }
        }
    }

    private var classicHeaderRow: some View {
        HStack(spacing: 6) {
            SectionFoldChevron(fold: fold, isCollapsed: isCollapsed,
                               size: PanelSectionLook.Section.chevronSize,
                               weight: PanelSectionLook.Section.chevronWeight, style: .secondary)
            Text(title)
                .font(PanelSectionLook.Section.titleFont)
            Spacer(minLength: 8)
            if let accessory { accessory }
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .panelEdgeIcon("section grip", of: title)
        }
    }

    /// Click to collapse, drag to reorder — ONE gesture, which is the only way
    /// the two can be told apart without arbitration: a press that never
    /// travels is a click, and a press that travels 4pt has picked the section
    /// up and stays a carry until it is let go.
    ///
    /// Reordering is a plain drag of the panel's own, NOT a system drag. A
    /// system drag hands the pointer a picture of the title and nothing else,
    /// lets the section be pulled sideways out of the column, and — because
    /// what it is carrying looks like a payload to every drop target it crosses
    /// — makes the panel flash the marks that answer for a dropped file,
    /// including the red dashes that mean a file would be refused.
    private var headerGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(inspectorDockSpace))
            .onChanged { value in
                guard isCarrying || abs(value.translation.height) > 4 else { return }
                isCarrying = true
                onReorder(value.location.y, value.translation.height)
            }
            .onEnded { _ in
                guard isCarrying else {
                    onToggle()
                    return
                }
                isCarrying = false
                onReorderEnd()
            }
    }
}

/// The chevron on a section's header, turned by the fold. A view of its own so
/// a fold redraws the chevron and not the header round it.
struct SectionFoldChevron<Style: ShapeStyle>: View {
    let fold: PanelFoldCell?
    let isCollapsed: Bool
    let size: CGFloat
    let weight: Font.Weight
    let style: Style

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: size, weight: weight))
            .foregroundStyle(style)
            .rotationEffect(.degrees((fold?.isFolded ?? isCollapsed) ? 0 : 90))
    }
}

/// The window a section's body is seen through, opened and shut by the fold,
/// and everything that follows a fold behind it. The one part of a section,
/// with its chevron, that a fold redraws (`CollapsibleSection.body`).
private struct SectionFoldWindow<Content: View>: View {
    let fold: PanelFoldCell?
    let isCollapsed: Bool
    let bodyCeiling: CGFloat?
    let mayBeShortened: Bool
    let onBodyHeight: ((CGFloat) -> Void)?
    let onBodyFrame: ((CGRect) -> Void)?
    /// Told when the body has left or rejoined what VoiceOver hears, so the
    /// header can say the fold at the same moment.
    let onSettled: (Bool) -> Void
    @ViewBuilder let content: () -> Content

    /// Whether the body has been built at all. Once it has, folding keeps it
    /// and only closes the window it is seen through: building a body is most
    /// of what opening one cost (Transitions 50ms, Appearance 65ms against 15
    /// and 9 kept, `section-fold-motion-walk` 2026-10-04). A section folded
    /// since launch is not built until it is first opened.
    @State private var isBuilt = false

    private var isFolded: Bool { fold?.isFolded ?? isCollapsed }
    /// Whether a folded body is out of the Tab order, so Tab cannot land in a
    /// field nobody can see (it did, with the body kept built: measured with
    /// a bare SwiftUI window on 2026-10-04), and whether it is gone from
    /// VoiceOver and from a walk reading names. Both follow the fold behind
    /// it on purpose, so the click's own frame carries the picture and
    /// nothing else: switching off every control in a body and taking it out
    /// of the accessibility tree cost as much as the rest of the fold
    /// together (Transitions 19 against 9ms, Audio 17 opening), so they wait
    /// for the motion to settle, a beat apart, both ways. A walk reading
    /// names follows the fold at once (`reach`). A pointer cannot reach a
    /// body whose window is shut whatever these say (`allowsHitTesting`).
    ///
    /// Out of the Tab order by `focusable(false, interactions: [])` rather
    /// than `disabled`: the same for Tab, but it dims nothing and touches only
    /// what can take focus, where switching every control off and on again
    /// was a 20ms frame of its own as Transitions opened.
    @State private var isOutOfTabOrder = false
    @State private var isUnheard = false
    /// A folded body's controls are gone from what a walk can find by name,
    /// as from what a person can see (`FoldedSectionReach`).
    @State private var reach = FoldedSectionReach()
    /// The steps above still waiting from the last fold. A new fold cancels
    /// them, so five clicks in a second settle once, on where they ended.
    @State private var reachSteps: Task<Void, Never>?

    var body: some View {
        // Opened, the body is uncovered top down as the section grows, and
        // shut, it is covered again from the bottom up as it shrinks, so
        // everything under it slides on the same curve rather than jumping
        // to where it ends up. It used to fade in place and slide down from
        // over its own header, and the click's animation never reached the
        // dock at all, so in practice it was a jump (filmed 2026-10-02).
        // The curve is the click's own: see `InspectorPanel.foldMotion`.
        //
        // The body is a view of its own whose inputs a fold does not
        // touch, so folding redraws the window the body is seen through,
        // and SwiftUI leaves the body's rows alone.
        let folded = isFolded
        VStack(alignment: .leading, spacing: 0) {
            if !folded || isBuilt {
                SectionBodyHost(bodyCeiling: bodyCeiling, mayBeShortened: mayBeShortened,
                                onBodyHeight: onBodyHeight, content: content)
                    .onGeometryChange(for: CGRect.self) {
                        $0.frame(in: .named(inspectorDockSpace))
                    } action: { frame in
                        // A folded body is still laid out, at its whole height
                        // under a closed window, and where it sits then is no
                        // room anything inside it has.
                        if !isFolded { onBodyFrame?(frame) }
                    }
                    .modifier(SectionRevealModifier(fraction: folded ? 0 : 1))
                    // Folded, nothing in it can be reached: not by the pointer,
                    // not by Tab, not by VoiceOver or a walk reading names.
                    .allowsHitTesting(!folded)
                    .focusable(!isOutOfTabOrder, interactions: [])
                    .accessibilityHidden(isUnheard)
                    .environment(\.foldedSectionReach, reach)
                    .onAppear { isBuilt = true }
                    // The first time a body folded since launch is opened it is
                    // built then, and grows in the same way.
                    .transition(.asymmetric(
                        insertion: .modifier(active: SectionRevealModifier(fraction: 0),
                                             identity: SectionRevealModifier(fraction: 1)),
                        removal: .identity))
            }
        }
        .onChange(of: isFolded) { _, folded in
            reach.isFolded = folded
            reachSteps?.cancel()
            reachSteps = Task { @MainActor in
                try? await Task.sleep(for: .seconds(Self.reachDelay))
                guard !Task.isCancelled else { return }
                if isUnheard != folded { isUnheard = folded }
                onSettled(folded)
                try? await Task.sleep(for: .seconds(Self.beatApart))
                guard !Task.isCancelled else { return }
                if isOutOfTabOrder != folded { isOutOfTabOrder = folded }
            }
        }
    }

    /// Past the fold's 0.25s spring, and past the other windows' following
    /// it too (`PanelSectionFoldStore.followDelay`), so each has a frame of
    /// its own rather than sharing one.
    private static var reachDelay: Double { 0.45 }
    /// Between a body leaving or rejoining what VoiceOver hears and the Tab
    /// order.
    private static var beatApart: Double { 0.1 }
}

/// A section's body, inside its own scroller when the dock may shorten it.
///
/// A form the dock never shortens is drawn whole and unwrapped: a scroller
/// round it would gain nothing.
///
/// A list the dock may shorten (`mayBeShortened`) is ALWAYS in its scroller,
/// shortened or not, and only the scroller's height follows the ceiling. Put in
/// the scroller only once a ceiling came, the body changed identity at that
/// moment, and SwiftUI tore down every control in it and built them all again
/// inside the scroller in the same pass. A title's Effects, two shadows' worth
/// of sliders, measured itself whole as it arrived, was given a ceiling, and
/// was built twice: a 190 ms pass and then a 150 ms one, right after Command
/// Return finished a typed title on a video (`an-editing-session-walk`,
/// 2026-10-16). The layers list has always kept its scroller for the same
/// reason, and so does the fade (`ScrollEdgeFade.isShortened`).
///
/// Unshortened, the scroller is as tall as what it holds (asked for its own
/// height, it answers with its content's), so nothing waits a pass for a
/// measurement and nothing scrolls.
private struct SectionBodyHost<Content: View>: View {
    let bodyCeiling: CGFloat?
    let mayBeShortened: Bool
    let onBodyHeight: ((CGFloat) -> Void)?
    @ViewBuilder let content: () -> Content

    var body: some View {
        let measured = content()
            .padding(.bottom, DockMetrics.bodyBottomPadding)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                onBodyHeight?($0)
            }
        if mayBeShortened || bodyCeiling != nil {
            ScrollView(.vertical) { measured }
                .frame(height: bodyCeiling)
                .fixedSize(horizontal: false, vertical: bodyCeiling == nil)
                .scrollBounceBehavior(.basedOnSize)
                .scrollDisabled(bodyCeiling == nil)
                .scrollEdgeFade(isShortened: bodyCeiling != nil)
        } else {
            measured
        }
    }
}

/// How a section's body opens and shuts: laid out at its full height all the
/// time, and given a height that runs between nothing and the whole body, so
/// the section's height is what animates and the rows below it slide on the
/// same curve. Nothing inside the body is squeezed or re-flowed while it moves.
private struct SectionRevealLayout: Layout {
    /// How much of the body's height the section takes, 0 to 1.
    var fraction: CGFloat

    var animatableData: CGFloat {
        get { fraction }
        set { fraction = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let whole = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
        return CGSize(width: whole.width, height: whole.height * min(max(fraction, 0), 1))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let body = subviews.first else { return }
        let whole = body.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
        body.place(at: bounds.origin, anchor: .topLeading,
                   proposal: ProposedViewSize(width: bounds.width, height: whole.height))
    }
}

/// A section body open (1), shut (0) or anywhere between while it moves. The
/// body stays built while it is shut: see `SectionFoldWindow.isBuilt`.
///
/// It is seen through a window the height the section has been given, so a
/// body opening is uncovered top down and one shutting is covered from the
/// bottom up exactly as fast as the header under it climbs. The window is
/// wider than the body on either side and a little above it, so a focus ring
/// or a knob's shadow at the edge of a control is never shaved off once the
/// body is open. A plain rectangle, padded out and back: every section wears
/// it on every frame of a fold.
private struct SectionRevealModifier: ViewModifier {
    let fraction: CGFloat

    private static let margin = EdgeInsets(top: 4, leading: 40, bottom: 0, trailing: 40)
    private static let back = EdgeInsets(top: -4, leading: -40, bottom: 0, trailing: -40)

    func body(content: Content) -> some View {
        SectionRevealLayout(fraction: fraction) { content }
            .padding(Self.margin)
            .clipped()
            .padding(Self.back)
    }
}

/// The mock's `.cnt` pill beside a dock group's title: 10pt mono in the dim
/// ink on the thin glass, with the low edge round it.
struct DockHeaderChip: View {
    struct Content: Equatable {
        let text: String
        /// What a walk reads it by (`Properties Kind`, `Library Scope`).
        let field: String
    }

    let content: Content

    var body: some View {
        Text(content.text)
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(VideoKit.Palette.dim)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, DockGroupHeader.chipHorizontalPadding)
            .padding(.vertical, DockGroupHeader.chipVerticalPadding)
            .background(Capsule().fill(VideoKit.Palette.glassThin))
            .overlay(Capsule().strokeBorder(VideoKit.Palette.edgeLo))
            .panelReadout(content.text)
            .playtestField(content.field)
    }
}

/// The 1px resize handle on the panel's left edge. Drag to set the panel width;
/// the value persists via the caller's `@AppStorage` binding.
struct InspectorResizeHandle: View {
    @Binding var width: Double
    /// The width the panel is drawn at right now, which a small window can
    /// make narrower than the stored one (`EditorChromeLayout.sidePaneWidth`).
    /// A drag starts from what the person sees.
    var drawn: CGFloat? = nil
    @State private var dragStartWidth: Double?

    /// The narrowest a drag takes the panel: the width every section was
    /// measured to fit (`EditorChromeLayout.sidePaneMinimumWidth`).
    static let minWidth = Double(EditorChromeLayout.sidePaneMinimumWidth)
    static let maxWidth = Double(EditorChromeLayout.sidePaneMaximumWidth)

    var body: some View {
        Divider()
            .frame(width: 1)
            .overlay {
                // A wide, invisible strip makes the 1px line easy to grab — a
                // hairline is nearly impossible to hit, so give it a 14pt target
                // (extends 7pt each side of the divider).
                Color.clear
                    .frame(width: 14)
                    .contentShape(Rectangle())
                    .playtestHover { inside in
                        if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                    }
                    .gesture(
                        DragGesture(coordinateSpace: .global)
                            .onChanged { value in
                                let start = drawn.map(Double.init) ?? width
                                let base = dragStartWidth ?? start
                                if dragStartWidth == nil { dragStartWidth = start }
                                // Dragging left (negative dx) widens the right panel.
                                width = min(Self.maxWidth, max(Self.minWidth, base - value.translation.width))
                            }
                            .onEnded { _ in dragStartWidth = nil }
                    )
            }
            // The 14pt grab strip spills past the 1pt divider; let it receive
            // hits in that overhang instead of being clipped to 1pt.
            .frame(width: 1)
            .zIndex(1)
    }
}

/// The grab bar under a bounded list area (the layers rows, the Library
/// tiles): drag it to set how tall that area may get before it scrolls on its
/// own, so the sections below it stay in view. One idiom, so every resizable
/// area in the dock feels the same.
///
/// It is drawn only while there is something to resize. The area is as tall as
/// its content or the ceiling this bar sets, whichever is smaller, so under a
/// list shorter than the floor every ceiling draws the same picture — and a bar
/// that turns the pointer into a resize cursor and then moves nothing is worse
/// than no bar at all. `PanelAreaResize` in PhotonzCore owns that rule and the
/// arithmetic under it.
struct PanelAreaResizeHandle: View {
    /// The persisted ceiling, owned by the caller's `@AppStorage`.
    @Binding var maxHeight: Double
    /// What a walk calls this area: "Layers", "Library".
    let area: String
    /// How tall the area would be with nothing capping it. Dragging is bounded
    /// by this, so every point of the drag moves the area under the pointer.
    let contentHeight: CGFloat
    let minHeight: CGFloat
    let maxAllowedHeight: CGFloat
    let help: String

    @State private var dragStartHeight: Double?
    /// Whether the pointer is on the bar, so the resize cursor is pushed and
    /// popped exactly once each.
    @State private var isHovering = false

    /// How tall the area is right now: its content, capped.
    private var height: CGFloat {
        PanelAreaResize.height(contentHeight: contentHeight, ceiling: CGFloat(maxHeight))
    }

    /// Whether there is a bar at all. Under content shorter than the floor
    /// there is nothing a ceiling could change, so nothing is drawn and the
    /// pointer stays as it was.
    private var isShown: Bool {
        PanelAreaResize.isResizable(contentHeight: contentHeight,
                                    minHeight: minHeight,
                                    maxAllowedHeight: maxAllowedHeight)
    }

    var body: some View {
        Group {
            if isShown {
                Capsule()
                    .fill(.tertiary)
                    .frame(width: 32, height: 4)
                    .frame(maxWidth: .infinity)
                    .frame(height: 12)
                    .contentShape(Rectangle())
                    .playtestHover { inside in
                        guard inside != isHovering else { return }
                        isHovering = inside
                        if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
                    }
                    // The bar can now go away under the pointer, when the last
                    // rows that made it worth having are deleted. Without this
                    // the resize cursor it pushed would stay on screen with
                    // nothing under it to resize.
                    .onDisappear {
                        if isHovering { isHovering = false; NSCursor.pop() }
                    }
                    .gesture(
                        // GLOBAL space: the handle moves as the area resizes, so a
                        // local-space translation would be measured against the moving
                        // handle and jiggle.
                        DragGesture(coordinateSpace: .global)
                            .onChanged { carry($0.translation.height) }
                            .onEnded { _ in end() }
                    )
                    .panelHelp(help)
            } else {
                // The bar's room, kept, so a list does not shift the sections
                // under it by twelve points as it crosses the threshold.
                Color.clear.frame(height: 12)
            }
        }
        .panelAreaHandleProbe(
            PanelAreaHandleReading(area: area, isShown: isShown, height: height,
                                   contentHeight: contentHeight, minHeight: minHeight,
                                   maxAllowedHeight: maxAllowedHeight),
            carry: carry, end: end)
    }

    /// The pointer has travelled `translation` points down from where it took
    /// hold. Bases off the area's ACTUAL height rather than the stored ceiling
    /// — which can sit above short content — so the bar tracks the cursor one
    /// for one instead of needing a big pull to catch up.
    private func carry(_ translation: CGFloat) {
        let base = dragStartHeight ?? Double(height)
        if dragStartHeight == nil { dragStartHeight = Double(height) }
        maxHeight = Double(PanelAreaResize.storedCeiling(base: CGFloat(base),
                                                        translation: translation,
                                                        contentHeight: contentHeight,
                                                        minHeight: minHeight,
                                                        maxAllowedHeight: maxAllowedHeight))
    }

    private func end() { dragStartHeight = nil }
}
