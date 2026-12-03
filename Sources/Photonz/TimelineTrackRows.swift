import AppKit
import PhotonzCore
import SwiftUI

// MARK: - One track

/// One track (`.track` in `docs/design/mocks/pages/video.html`): its name in
/// the gutter and every clip on it in the lane, with the lanes of anything
/// moving on those clips underneath.
///
/// The header is the mock's icon and name. Its switches (hide or mute, solo,
/// lock) come up while the pointer is over the track, and any that is ON stays
/// up, so a track that is not playing always says why. Picking a track does
/// not bring them up. Where each thing sits is `TrackHeaderLayout`: the
/// switches and the key keep to the right edge, 4 points apart, and the name
/// takes what is left and shortens before anything touches (user 2026-10-03).
/// Every one of them is also on the header's right-click menu, with rename,
/// group, add and delete, the way Premiere puts a track's verbs on its header.
struct TimelineTrackRow: View {
    @Environment(EditorState.self) private var editorState
    let row: TimelineTrackRowModel
    let inGroup: Bool
    let laneWidth: CGFloat
    let isBlade: Bool
    /// How tall the rows are zoomed to: the lane and its header grow together.
    var rows: TimelineRowZoom = .compact
    /// The copy of the track drawn lifted over the others while its header is
    /// carried (`TrackRowDragSession`). It says nothing about where the track
    /// is: the track itself, standing invisible in its slot, still does.
    var isLifted = false
    /// What of the pick lands on this track, handed down by the grid
    /// (`TrackPickShare`). Read here rather than the selection, so a pick
    /// builds the rows it reaches and leaves every other track alone.
    var pick: TrackPickShare = .none

    @State private var isHovered = false
    /// The clip under the pointer on a busy lane, drawn as its full bar so a
    /// hand that reaches it finds the real grips (`TimelinePaintedClips`).
    @State private var pointerClipID: UUID?
    /// The edit point under the pointer on a busy lane, drawn as its full view.
    @State private var pointerEditPointID: String?
    /// Where the gap under the pointer starts, on a busy lane: the one gap
    /// built as a view, for its press and right-click menu
    /// (`TimelinePaint.gapViews`).
    @State private var pointerGapMS: Int?
    /// Where across the lane the pointer last rested, kept where writing it
    /// wakes nothing: a pointer held still while the timeline scrolls or
    /// zooms under it is over something new with no move to say so, and this
    /// is what is read again then (`readPointer`).
    @State private var pointerSpot = PointerSpot()
    /// What this lane last worked out for its painting, kept while nothing it
    /// was worked out from has changed (`LanePaintingKept`).
    @State private var keptPainting = LanePaintingKept()
    /// Far from the part of the timeline on screen (`TimelineRowInSight`).
    @Environment(\.timelineRowSleep) private var sleep
    @State private var keptBody = KeptBuild()
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    private var track: DocumentTrack { row.track }

    // A pass late for an edit marked to catch up next pass
    // (`readingALatePass`), exactly as before for every other.
    var body: some View { keptAsleep(sleep, keptBody) { readingForATrackRow(track.id) { lateBody } } }

    @ViewBuilder private var lateBody: some View {
        #if PHOTONZ_PLAYTEST
        let _ = ViewBuildMeter.shared.built(.trackRow)
        #endif
        VStack(alignment: .leading, spacing: 3) {
            // Laid over a slot of the row's own size, so nothing that changes
            // in a header or a lane asks the stack of rows where every other
            // row goes: what is laid over a view has no say in its size.
            // (`TimelineSlot`).
            TimelineSlot(width: TimelineDock.lanesLeading + laneWidth, height: laneHeight) {
                HStack(spacing: TimelineDock.gap) {
                    header
                    // The lane follows the timeline's window and the header
                    // does not, so a scroll along time redraws the lane alone.
                    DrawnOnItsOwn { readingForATrackRow(track.id) { lane } }
                }
                .frame(height: laneHeight)
            }
            .playtestField("Track \(track.name)")
            // The cut opened into its two clips, A over B, right under the
            // lane they are cut on (`ExpandedCutRows`).
            if row.expandsCut, let open = editorState.expandedCutRows(onTrack: track.id) {
                ExpandedCutRows(rows: open.rows, laneWidth: laneWidth, indent: indent)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if row.isCaptions, !row.clips.isEmpty, editorState.isKeyTrackOpen(track.id) {
                HStack(spacing: TimelineDock.gap) {
                    CaptionWordsLane.header(indent: indent)
                    // Only the cues in the window: a word never leaves its
                    // cue, and reading all 170 cues' words on every step of
                    // the playhead to throw most of them away was a cost of
                    // every far jump (`first-long-jump-when-zoomed-in-walk`).
                    DrawnOnItsOwn {
                        CaptionWordsLane(cueIDs: Self.cuesInSight(row.clips, ruler: editorState.motionStripRuler),
                                         laneWidth: laneWidth)
                    }
                }
                .frame(height: CaptionWordsLane.height)
            }
            // A picked clip played faster or slower than recorded shows how
            // long it was at 100%, right under it (`ClipSourceLane`). Only the
            // picked clips are asked, so a track of plain clips reads nothing.
            ForEach(row.clips.filter { pick.picked.contains($0.layerID) }) { clip in
                ClipSourceLane(layerID: clip.layerID, laneWidth: laneWidth, indent: indent)
            }
            // A keyed value is a lane of keys, opened and closed by the arrow
            // on the header (`KeyLanesView`); anything else that moves keeps
            // its timing bar. Which values are keyed does not change while a
            // bar is dragged, so the row asks the document and is not woken by
            // every move of the hand. Only the clips with something under them
            // are walked: a Captions track's 170 cues have nothing, and an item
            // each for them was rebuilt on every far jump of the playhead.
            let keyedByClip = editorState.keyedMotionsAtRest(layerIDs: row.clips.map(\.layerID))
            ForEach(row.clips.filter {
                !$0.lanes.isEmpty || keyedByClip[$0.layerID] != nil
            }) { clip in
                let keyed = keyedByClip[clip.layerID] ?? []
                if !keyed.isEmpty, editorState.isKeyTrackOpen(track.id) {
                    KeyLanesView(layerID: clip.layerID, layerName: clip.layerName, laneWidth: laneWidth,
                                 indent: indent, isLocked: track.isLocked, isLifted: isLifted)
                }
                ForEach(clip.lanes.filter { !keyed.contains($0.motionID) }) { lane in
                    MotionStripLaneView(lane: lane, layerName: clip.layerName, laneWidth: laneWidth,
                                        labelWidth: TimelineDock.lanesLeading)
                }
            }
            // Every zoom on the track's clips, one bar each under the clip it
            // frames, on the one Zoom lane the track has (`ZoomLane`).
            if !row.zoomedClips.isEmpty {
                ZoomLane(clipIDs: row.zoomedClips, laneWidth: laneWidth, indent: indent,
                         isLocked: track.isLocked, isLifted: isLifted)
            }
            // A clip's speed curve, under it, with the track's arrow.
            ForEach(row.clips.filter { row.rampedClips.contains($0.layerID) }) { clip in
                SpeedCurveLane(layerID: clip.layerID, layerName: clip.layerName, laneWidth: laneWidth,
                               indent: indent, isLocked: track.isLocked, isLifted: isLifted)
            }
            // A music clip's stems, a lane each under it, with the track's arrow.
            ForEach(row.clips.filter { row.stemClips.contains($0.layerID) }) { clip in
                StemLanes(layerID: clip.layerID, laneWidth: laneWidth, indent: indent,
                          isLocked: track.isLocked, isOff: row.isOff)
            }
            ForEach(row.inner) { group in
                TimelineInnerRow(group: group, laneWidth: laneWidth, isBlade: isBlade,
                                 isLocked: track.isLocked, rows: rows,
                                 nesting: row.nesting[group.layerID]
                                     ?? TimelineRowNesting(depth: 1, opens: false, isOpen: false))
            }
        }
        .playtestHover("Track \(track.name)") { isHovered = $0 }
    }

    /// The clips whose bars reach into the timeline's window, and any without
    /// a bar.
    static func cuesInSight(_ clips: [MotionStripGroup], ruler: MotionStripRuler) -> [UUID] {
        let start = ruler.startMS
        let end = ruler.startMS + ruler.spanMS
        return clips.filter { clip in
            guard let bar = clip.bar else { return true }
            return Double(bar.outMS) >= start && Double(bar.inMS) <= end
        }.map(\.layerID)
    }

    /// The cues on a Captions track that nobody is working on: not picked
    /// (unless its drag began on the painted layer), not being retyped or
    /// trimmed, and nothing keyed or drifting on it that the full bar draws.
    private var paintedCues: [MotionStripGroup] {
        // A picked track lights up every cue on it, which the painted layer
        // cannot draw.
        guard row.isCaptions, row.cuesArePlain, !isHeld else { return [] }
        let carried = editorState.carriedCaptionCueID
        let picked = pick.primary
        let renaming = editorState.renamingClipID
        let trimming = editorState.trimmingLayerID
        return row.clips.filter { clip in
            guard clip.bar != nil, clip.lanes.isEmpty else { return false }
            if clip.layerID == carried { return true }
            return clip.layerID != picked && clip.layerID != renaming && clip.layerID != trimming
        }
    }

    /// Track Select Forward in hand (A): a press on a clip picks it and
    /// everything after it, and the edit points are no longer in the way.
    private var isTrackSelect: Bool { editorState.timelineTool == .trackSelectForward }
    private var isRangeTool: Bool { editorState.timelineTool == .range }

    private var laneHeight: CGFloat {
        rows.height(row.restingLaneHeight)
    }

    /// How tall the header's name and switches stand: the lane, or on a
    /// sound's tall lane the kit's sound lane at its top.
    private var headerBand: CGFloat {
        row.hasTallSoundLane ? min(laneHeight, rows.height(TimelineDock.soundLaneHeight)) : laneHeight
    }

    /// How a clip with its own sound shares this lane.
    private var halves: ClipHalves { ClipHalves(laneHeight: laneHeight) }

    /// How tall a clip's picture is drawn: its top half where it carries its
    /// own sound, else the whole lane. A silent clip on the same track is one
    /// rectangle the lane's full height.
    private func pictureHeight(of clip: MotionStripGroup, carrying: Set<UUID>? = nil) -> CGFloat {
        carriesItsSound(clip, carrying: carrying) ? halves.picture : laneHeight
    }

    /// Handed the set of clips carrying their sound, a lane asks this for
    /// every clip in sight without going down the track's sounds each time:
    /// near the whole-hour view that was five hundred clips times five
    /// hundred sounds on every frame of a zoom.
    private func carriesItsSound(_ clip: MotionStripGroup, carrying: Set<UUID>? = nil) -> Bool {
        if let carrying { return carrying.contains(clip.layerID) }
        return row.linked.contains { $0.layerID == clip.layerID }
    }

    /// This track is the thing in hand: picked on its header, nothing else
    /// picked. Its header and lane light up as one, with every clip on it.
    private var isHeld: Bool { pick.isHeld }

    private var isPicked: Bool { pick.isPicked }

    // MARK: The header

    /// Where everything in the header goes at the column's width right now.
    private var layout: TrackHeaderLayout {
        TrackHeaderLayout(width: TimelineDock.gutter, inGroup: inGroup,
                          hasTwist: hasKeyLanes || hasWordsLane || hasParts,
                          switches: shownSwitches, hasKey: keyLayerID != nil, wantsIcon: !showsAllSwitches)
    }

    private var header: some View {
        let layout = layout
        return HStack(spacing: 0) {
            if editorState.renamingTrackID == track.id {
                TrackNameField(track: track)
            } else {
                // The name gives the switches room rather than sitting under
                // them, so a click on the name is always a click on the name.
                // A button rather than a pair of tap gestures: the first click
                // picks the track at once, and the second of a double click
                // (AppKit's own click count) opens the name for typing.
                Button {
                    let event = NSApp.currentEvent
                    if (event?.clickCount ?? 1) >= 2 {
                        beginRenaming()
                    } else {
                        let flags = event?.modifierFlags ?? NSEvent.modifierFlags
                        editorState.pickTrack(track.id,
                                              extending: flags.contains(.shift) || flags.contains(.command))
                    }
                } label: {
                    // While the switches are up the icon gives the name its
                    // room: the switches already say what kind of track it
                    // is. It gives way too when the column is too narrow.
                    VideoKit.TrackHeader(title: track.name, symbol: layout.showsIcon ? symbol : nil,
                                         width: layout.nameWidth,
                                         uppercase: false,
                                         // Written by the app off the sound:
                                         // the mock's sparkle and lavender.
                                         isAutomatic: row.isCaptions && layout.showsIcon,
                                         isSelected: isPicked)
                        .padding(.leading, layout.nameX)
                        .frame(height: headerBand)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .playtestControl("Track \(track.name)",
                                 detail: Self.nameFits(track.name, in: layout.textWidth)
                                     ? "Timeline" : "Timeline, name shortened")
                if !layout.switchXs.isEmpty {
                    Color.clear.frame(width: TrackHeaderLayout.gap)
                    switches
                }
                if let keyLayerID {
                    Color.clear.frame(width: TrackHeaderLayout.gap)
                    TrackKeyDiamond(layerID: keyLayerID, trackName: track.name)
                }
            }
        }
        .frame(width: TimelineDock.gutter, height: headerBand, alignment: .leading)
        .overlay(alignment: .leading) { twist.padding(.leading, layout.twistX ?? indent) }
        // A sound's tall lane keeps its name and switches in a band at the
        // top, as video-audio.html's `.tl{align-self:flex-start}` does, and
        // the header is the lane's height under them.
        .frame(height: laneHeight, alignment: .top)
        .background { if isHeld { heldFill } }
        .contentShape(Rectangle())
        // Press and move: the whole track lifts and rides the pointer up and
        // down, and the others make room (`TrackRowDragSession`). Alongside
        // the name's button rather than under it: a button holds the press
        // until it is let go, and a plain gesture under one heard nothing of
        // the drag until the mouse came up, so the track jumped instead of
        // lifting. A press only becomes a carry once it moves four points, so
        // a click is still a click.
        .simultaneousGesture(carryGesture, including: Experiments.shared.draggedLayerLiftsEnabled && !isLifted
                             ? .all : .subviews)
        .contextMenu { TimelineTrackMenu(track: track) }
        .help(track.name)
        .accessibilityLabel("Track \(track.name)")
        .panelReadout(readout)
    }

    private var carryGesture: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(TimelineDock.tracksSpace))
            .onChanged { value in
                let session = editorState.trackRowDrag
                if !session.isCarrying {
                    guard !session.refused, editorState.renamingTrackID == nil else { return }
                    guard session.pickUp(track.id, pointerY: value.startLocation.y, editor: editorState)
                    else { return }
                }
                session.move(pointerY: value.location.y)
            }
            .onEnded { _ in editorState.trackRowDrag.letGo() }
    }

    private var indent: CGFloat { inGroup ? TrackHeaderLayout.groupIndent : 0 }

    /// What a picked track wears, on its header and along its lane.
    private var heldFill: some View {
        RoundedRectangle(cornerRadius: 5).fill(VideoKit.Palette.accent.opacity(0.14))
    }

    /// Whether a name is drawn whole in the room it has, in the header's own
    /// font: the walk's `expectApart` reads "name shortened" off the control.
    static func nameFits(_ name: String, in room: CGFloat) -> Bool {
        let font = NSFont.systemFont(ofSize: 10, weight: .semibold)
        return (name as NSString).size(withAttributes: [.font: font, .kern: 0.2]).width <= room + 0.5
    }

    /// The picked layer, where it is on this track: the one the header's key
    /// diamond keys.
    private var keyLayerID: UUID? {
        guard !track.isLocked, editorState.renamingTrackID != track.id else { return nil }
        // Handed down with the pick, so a pick on another track does not
        // build this row again (`TrackPickShare.key`).
        return pick.key
    }

    // MARK: The arrow that opens the lanes

    /// Whether anything on this track has a value keyed, which is what earns
    /// the header its arrow.
    private var hasKeyLanes: Bool {
        editorState.trackHasKeyLanes(row.clips.map(\.layerID))
            || editorState.trackHasSpeedCurves(row.clips.map(\.layerID))
            || editorState.trackHasStems(row.clips.map(\.layerID))
    }

    /// A track holding anything made of parts (a title page, a logo, a
    /// group, a component) opens into a row for each part of it.
    private var hasParts: Bool {
        !row.isCaptions && !editorState.clipsWithParts(row.clips.map(\.layerID)).isEmpty
    }

    /// A Captions track opens into its Words lane the same way, and starts
    /// open, the way the captions mock draws it.
    private var hasWordsLane: Bool { row.isCaptions && !row.clips.isEmpty }

    /// The arrow before the name, the way Premiere and After Effects open a
    /// track into its keyed values: pointing right while closed, down while
    /// open.
    @ViewBuilder private var twist: some View {
        if hasParts {
            // Anything made of parts opens into a row for each of them, the
            // way its group opens in the layers list; ⌥ opens every level.
            let clipIDs = row.clips.map(\.layerID)
            let open = editorState.trackPartsOpen(clipIDs)
            Button {
                let everyLevel = NSApp.currentEvent?.modifierFlags.contains(.option) ?? false
                withAnimation(.snappy(duration: 0.18)) {
                    editorState.toggleTrackParts(clipIDs, everyLevel: everyLevel)
                }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(VideoKit.Palette.faint)
                    .rotationEffect(.degrees(open ? 90 : 0))
                    .frame(width: TrackHeaderLayout.twistWidth, height: laneHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(open ? "Hide the parts" : "Show the parts")
            .accessibilityLabel(open ? "Hide the parts of \(track.name)" : "Show the parts of \(track.name)")
            .playtestControl("Parts \(track.name)", detail: "Timeline")
            .panelReadout("\(track.name) parts \(open ? "open" : "closed")")
        } else if hasKeyLanes || hasWordsLane {
            let open = editorState.isKeyTrackOpen(track.id)
            let what = hasWordsLane ? "words"
                : editorState.trackHasKeyLanes(row.clips.map(\.layerID)) ? "keyed values" : "speed curve"
            Button {
                withAnimation(.snappy(duration: 0.18)) { editorState.toggleKeyTrack(track.id) }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(VideoKit.Palette.faint)
                    .rotationEffect(.degrees(open ? 90 : 0))
                    .frame(width: TrackHeaderLayout.twistWidth, height: laneHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(open ? "Hide the \(what)" : "Show the \(what)")
            .accessibilityLabel(open ? "Hide the \(what) of \(track.name)"
                                     : "Show the \(what) of \(track.name)")
            .playtestControl(hasWordsLane ? "Words \(track.name)" : "Key Lanes \(track.name)",
                             detail: "Timeline")
            .panelReadout("\(track.name) \(what) \(open ? "open" : "closed")")
        }
    }

    private var readout: String {
        var said = "track \(track.name)"
        var flags: [String] = []
        if track.isHidden { flags.append("hidden") }
        if track.isMuted { flags.append("muted") }
        if track.isSolo { flags.append("solo") }
        if track.isLocked { flags.append("locked") }
        if !flags.isEmpty { said += ": " + flags.joined(separator: ", ") }
        let count = row.clips.count + row.linked.count
        return said + " (\(count) clip\(count == 1 ? "" : "s"))"
    }

    private func beginRenaming() { editorState.beginRenamingTrack(track.id) }

    private var showsAllSwitches: Bool { isHovered }
    private var isSound: Bool { track.kind == .audio }
    private var shownSwitches: Int {
        if showsAllSwitches { return 3 }
        return [isSound ? track.isMuted : track.isHidden, track.isSolo, track.isLocked].filter { $0 }.count
    }

    /// Hide (or mute), solo and lock: up while the pointer is over the track,
    /// and always up while on.
    private var switches: some View {
        let showAll = showsAllSwitches
        return HStack(spacing: TrackHeaderLayout.switchSpacing) {
            if showAll || (isSound ? track.isMuted : track.isHidden) {
                TrackSwitch(symbol: isSound ? (track.isMuted ? "speaker.slash.fill" : "speaker.wave.2")
                                            : (track.isHidden ? "eye.slash" : "eye"),
                            isOn: isSound ? track.isMuted : track.isHidden,
                            tint: VideoKit.Palette.crit,
                            label: isSound ? (track.isMuted ? "Unmute \(track.name)" : "Mute \(track.name)")
                                           : (track.isHidden ? "Show \(track.name)" : "Hide \(track.name)")) {
                    if isSound { editorState.toggleTrackMuted(track.id) } else { editorState.toggleTrackHidden(track.id) }
                }
                .playtestControl("Track \(track.name) \(isSound ? "Mute" : "Hide")", detail: "Timeline")
            }
            if showAll || track.isSolo {
                TrackSwitch(letter: "S", isOn: track.isSolo, tint: VideoKit.Palette.warn,
                            label: track.isSolo ? "Stop soloing \(track.name)" : "Solo \(track.name)") {
                    editorState.toggleTrackSolo(track.id)
                }
                .playtestControl("Track \(track.name) Solo", detail: "Timeline")
            }
            if showAll || track.isLocked {
                TrackSwitch(symbol: track.isLocked ? "lock.fill" : "lock.open", isOn: track.isLocked,
                            tint: VideoKit.Palette.accent,
                            label: track.isLocked ? "Unlock \(track.name)" : "Lock \(track.name)") {
                    editorState.toggleTrackLocked(track.id)
                }
                .playtestControl("Track \(track.name) Lock", detail: "Timeline")
            }
        }
    }

    /// The mock's track icons: the kind of the first clip on the track, or of
    /// the track itself while it is empty. A track with a recording on it is
    /// a video track, whatever comes first: a title page put in front of the
    /// recording does not make V1 a text track.
    private var symbol: String {
        if row.clips.contains(where: { $0.trackKind == .video }) { return Self.symbol(.video) }
        if let first = row.clips.first { return Self.symbol(first.trackKind) }
        if !row.linked.isEmpty { return Self.symbol(.audio) }
        switch track.kind {
        case .video: return "photo"
        case .audio: return "music.note"
        case .captions: return "captions.bubble"
        }
    }

    // MARK: The lane

    /// The lane's own space, which a press on a gap is read in.
    static func laneSpace(_ track: UUID) -> String { "timeline-lane-\(track.uuidString)" }

    /// The clips on this track that keep their views out of sight: picked,
    /// being trimmed, or in a hand.
    private var keptOutOfSight: Set<UUID> {
        var kept = editorState.clipBarInHandIDs
        if let trimmed = editorState.trimSession?.layerID { kept.insert(trimmed) }
        return kept.union(pick.picked)
    }

    private var lane: some View {
        #if PHOTONZ_PLAYTEST
        ViewBuildMeter.shared.built(.trackLane)
        #endif
        // While the timeline moves, a lane that is not a Captions track lays
        // everything in it out against a frame that holds still for frames
        // at a time, and `TimelineLaneSlide` slides and stretches it to the
        // window: this body is built again only when the frame moves
        // (`TimelineLaneFrame`). At rest, and while a hand is on anything
        // in a lane, the frame is the window itself, and as a scroll or a
        // zoom begins the window it was at rest in until its turn comes
        // (`EditorState.timelineRestFrame`).
        let frame = row.isCaptions ? nil
            : editorState.timelineLaneFrameStanding(onTrack: track.id) ?? editorState.timelineRestFrame
        let ruler = frame?.ruler ?? editorState.motionStripRuler
        // Only what is in sight, and half a window each side, is built: on
        // the hour-long reference edit a lane of every clip, gap and cut made
        // each frame of a zoom or scroll cost most of a second
        // (`TimelineSight`). A clip picked, trimmed or in a hand keeps its
        // view wherever it is, since its drag lives there.
        let sight = TimelineSight(ruler: ruler, margin: frame?.sightMargin ?? TimelineSight.margin)
        let kept = keptOutOfSight
        let clipsInSight = sight.clips(row.clips, keeping: kept)
        let linkedInSight = sight.clips(row.linked, keeping: kept)
        let alternates = alternateClips
        let carrying = keptPainting.carrying(row)
        // A busy lane paints its plain clips as one layer and builds a bar
        // only for the ones somebody is working on (`TimelinePaint`).
        // Painted across the drawn stretch and slid into place, so a scroll
        // inside one stretch moves the painting without painting it again
        // (`TimelinePaint.Canvas`): what it paints is every clip reaching the
        // stretch, not only the ones in sight.
        let stretch = frame?.drawnMS ?? editorState.timelineDrawnMS
        // While the timeline zooms, only the window: every frame of a zoom
        // paints the canvas again, and the stretch is two and a half windows
        // (`TimelinePaint.paintedMS`).
        // While a zoom holds the last painting, it is laid against the window
        // it was painted at and stretched to this one, not painted again
        // (`EditorState.timelineHeldPainting`).
        // A frame is the window a held painting was laid at, so it is the
        // painting's ruler, unstretched; the slide does the stretching.
        let paintRuler = frame?.ruler ?? editorState.timelinePaintRuler
        let paintStretch = frame == nil ? editorState.timelinePaintStretch : 1
        let paintedMS = frame?.paintedMS ?? TimelinePaint.paintedMS(window: paintRuler, stretch: stretch,
                                                                    isZooming: editorState.timelinePaintsTheWindow)
        let canvas = TimelinePaint.Canvas(drawnMS: paintedMS, ruler: paintRuler, laneWidth: laneWidth)
        let canvasX = canvas.offset(in: ruler, laneWidth: laneWidth, scale: displayScale)
        let document = editorState.document
        let laid = painting(document, clipsInSight: clipsInSight.count, ruler: paintRuler,
                            alternates: alternates, stretch: paintedMS, frame: frame)
        let painting = laid.painting
        // Past the stretch the painting covers, a painting lane builds only
        // what somebody is working on: the sight reaches half a window
        // further, all of it off screen (`TimelinePaint.builds`).
        func builds(_ clip: MotionStripGroup) -> Bool {
            guard let bar = clip.bar else { return true }
            return TimelinePaint.builds(fromMS: Double(bar.inMS), toMS: Double(bar.outMS), stretch: paintedMS,
                                        isKept: kept.contains(clip.layerID), lanePaints: painting.paints)
        }
        // Each bar nobody is working on is handed the stretch it is drawn
        // across cut to itself, or its whole span when it is no wider than
        // two windows, so a scroll does not build it again
        // (`TimelineDrawnStretch.cut`).
        let gaps = editorState.timelineGaps(onTrack: track)
        // Painted with the clips, on the same canvas, whenever there is one.
        let paintsGaps = painting.paints && !painting.bars.isEmpty
        func drawn(_ clip: MotionStripGroup) -> ClosedRange<Double>? {
            guard let bar = clip.bar, !kept.contains(clip.layerID) else { return nil }
            return TimelineDrawnStretch.cut(stretch, toClipFromMS: Double(bar.inMS), toMS: Double(bar.outMS),
                                            visibleMS: ruler.spanMS)
        }
        return ZStack(alignment: .topLeading) {
            // The same wash as the header's, so a picked track reads as one
            // thing from its name to the end of its lane.
            if isHeld { heldFill.allowsHitTesting(false) }
            // A lane that paints its clips draws its gridlines on the same
            // canvas, under them (`TimelinePaintedClips.gridlines`); a quiet
            // lane's are drawn against the window, under the slid lane.
            if painting.bars.isEmpty {
                TimelineWindowGridlines(laneWidth: laneWidth, height: laneHeight)
            }
            // An empty track says where a clip goes before anything is
            // carried (`TimelineEmptySlot`). A carried clip lights the whole
            // lane instead, as the mock swaps `.lane.empty` for `.lane.drop`.
            if row.showsEmptySlot, editorState.clipTrackDrop?.lights(track: track.id) == nil {
                TimelineEmptySlot()
            }
            // A click on the bare lane puts the playhead there; a drag draws a
            // box that picks the clips it touches, or with ⌥ a range on the
            // tracks it crosses (`EditorState+TrackRange`). A clip on top
            // takes its own presses first.
            // Under the slid lane and read against the window, which the ruler
            // is read from when the hand moves.
            Color.clear
                .contentShape(Rectangle())
                .gesture(TimelineLaneMarquee.gesture(editorState, ruler: editorState.motionStripRuler,
                                                     laneWidth: laneWidth, trackID: track.id))
                .contextMenu { TimelineTrackMenu(track: track, onTheLane: true) }
            timed(sight: sight, gaps: gaps, paintsGaps: paintsGaps, painting: painting, laid: laid, canvas: canvas,
                  canvasX: canvasX, paintedMS: paintedMS, paintStretch: paintStretch, stretch: stretch, ruler: ruler,
                  frame: frame, clipsInSight: clipsInSight, linkedInSight: linkedInSight, kept: kept,
                  alternates: alternates, carrying: carrying, document: document, builds: builds, drawn: drawn)
                .frame(width: laneWidth, height: laneHeight, alignment: .topLeading)
                // Said here and not in the slide, which runs on every frame: an
                // environment written each frame has every view under it
                // checked, and the rows' layout with them.
                .environment(\.timelineLaneFrame, frame)
                .modifier(TimelineLaneSlide(frame: frame, laneWidth: laneWidth))
            // The names that keep to the window's left edge, drawn against
            // the window over the slid painting they belong to.
            let following = painting.bars.filter(\.nameFollowsEdge)
            if !following.isEmpty {
                TimelineEdgeNames(bars: following, drawnMS: stretch, laneWidth: laneWidth, laneHeight: laneHeight)
            }
            // The Blade and Track Select over every clip, read against the
            // window: with either in hand no cut is built, so nothing of the
            // slid lane lies over them.
            if isBlade, !track.isLocked {
                ForEach(clipsInSight) { clip in
                    TimelineBlade(group: clip, laneWidth: laneWidth)
                        .frame(height: pictureHeight(of: clip, carrying: carrying))
                }
            }
            if isTrackSelect, !track.isLocked {
                ForEach(clipsInSight) { clip in
                    TimelineTrackSelect(group: clip, laneWidth: laneWidth)
                        .frame(height: pictureHeight(of: clip, carrying: carrying))
                }
            }
            if (isBlade || isTrackSelect) && !track.isLocked {
                ForEach(linkedInSight) { clip in
                    if isBlade {
                        TimelineBlade(group: clip, laneWidth: laneWidth, isLinkedSound: true)
                            .frame(height: halves.sound)
                            .padding(.top, halves.picture)
                    }
                    if isTrackSelect {
                        TimelineTrackSelect(group: clip, laneWidth: laneWidth, isLinkedSound: true)
                            .frame(height: halves.sound)
                            .padding(.top, halves.picture)
                    }
                }
            }
            // The Range tool: a drag anywhere on the lane, over clips too,
            // picks a stretch of time, as Final Cut's R does.
            if isRangeTool {
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(TimelineLaneMarquee.gesture(editorState, ruler: editorState.motionStripRuler,
                                                         laneWidth: laneWidth, trackID: track.id))
                    .contextMenu { TimelineTrackMenu(track: track, onTheLane: true) }
            }
            if track.isLocked { lockedHatch }
            dropMark
            if let hover = editorState.timelineFileHover, hover.landing.target == .onto(track.id) {
                TimelineFileGhost(hover: hover, laneWidth: laneWidth, height: laneHeight)
            }
            if let kind = editorState.transitionSpotsLitKind, track.kind == .video {
                TimelineTransitionSpots(kind: kind, trackID: track.id, laneWidth: laneWidth, height: laneHeight)
            }
            if let hover = editorState.timelineTransitionHover, hover.trackID == track.id {
                TimelineTransitionGhost(hover: hover, laneWidth: laneWidth, height: laneHeight)
            }
        }
        .frame(width: laneWidth, height: laneHeight, alignment: .topLeading)
        // On a busy lane the clip under the pointer is drawn as its full bar.
        // Read on the whole lane, so the bar that takes its place under the
        // pointer does not end the hover that put it there.
        .playtestContinuousHover("Lane \(track.name)") { phase in
            if case .active(let point) = phase {
                pointerSpot.x = point.x
            } else {
                pointerSpot.x = nil
            }
            readPointer()
        }
        // The pointer held still while the timeline scrolls or zooms under
        // it: what it is over now is read again, so a cut that slid under it
        // is the cut's own view by the time the click lands, as it would be
        // had the pointer moved there. Read by a view of its own, so the
        // window's every move does not build the lane again.
        .background { TimelineWindowMoves { readPointer() } }
        .onChange(of: laneWidth) { readPointer() }
        .coordinateSpace(name: Self.laneSpace(track.id))
        // A track of clips with their own sound dims its pictures alone:
        // hiding the picture leaves the sound playing.
        .opacity(row.isOff && row.linked.isEmpty ? 0.4 : 1)
        .clipShape(TimelineEdgeClip())
        .overlay(alignment: .top) { insertionLine(atTop: true) }
        .overlay(alignment: .bottom) { insertionLine(atTop: false) }
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named(TimelineDock.tracksSpace))
        } action: { frame in
            guard !isLifted else { return }
            editorState.trackDropRows[track.id] = TrackDropRow(trackID: track.id, minY: frame.minY,
                                                               maxY: frame.maxY)
        }
        // A row gone out of sight is still where a drag can land
        // (`TimelineRowInSight`); only a track that is gone is not.
        .onDisappear {
            if !isLifted, editorState.document?.timelineTracks.contains(where: { $0.id == track.id }) != true {
                editorState.trackDropRows[track.id] = nil
            }
        }
    }

    /// Everything in a lane that is placed in time, laid out against `ruler`:
    /// the lane's frame while the timeline moves, the window at rest
    /// (`TimelineLaneSlide` puts it in place).
    @ViewBuilder
    private func timed(sight: TimelineSight, gaps: [TimelineGap], paintsGaps: Bool,
                       painting: LanePaintingKept.Painting, laid: LanePaintingKept.Laid,
                       canvas: TimelinePaint.Canvas, canvasX: CGFloat, paintedMS: ClosedRange<Double>,
                       paintStretch: CGFloat, stretch: ClosedRange<Double>, ruler: MotionStripRuler,
                       frame: TimelineLaneFrame?, clipsInSight: [MotionStripGroup],
                       linkedInSight: [MotionStripGroup], kept: Set<UUID>, alternates: Set<MotionStripGroup.ID>,
                       carrying: Set<UUID>, document: PhotonzDocument?,
                       builds: @escaping (MotionStripGroup) -> Bool,
                       drawn: @escaping (MotionStripGroup) -> ClosedRange<Double>?) -> some View {
        // Gaps are cut to the stretch the frame builds, which holds every
        // window it stands for.
        let lowX = laneWidth * ruler.fraction(ofMS: sight.fromMS)
        let highX = laneWidth * ruler.fraction(ofMS: sight.toMS)
        ZStack(alignment: .topLeading) {
            // Each gap between two clips is the same empty space, with its own
            // right-click menu that leads with Ripple Delete, as Premiere's
            // does (`EditorState+TimelineGap`). The press is read in the
            // lane's space, so a click or a box starting here is the lane's.
            // A lane that paints its clips paints its gaps with them, and
            // builds only the gap under the pointer, without a look of its
            // own, for its press and menu (`TimelinePaint.gapViews`).
            ForEach(TimelinePaint.gapViews(sight.gaps(gaps), lanePaints: paintsGaps, pointerGapMS: pointerGapMS),
                    id: \.range.lowerBound) { gap in
                let x0 = min(max(lowX, laneWidth * ruler.fraction(ofMS: Double(gap.range.lowerBound))), highX)
                let x1 = min(max(lowX, laneWidth * ruler.fraction(ofMS: Double(gap.range.upperBound))), highX)
                if x1 - x0 >= 1 {
                    // Drawn as an empty slot the height of a clip, so a hole
                    // left by a lift or a trim is plain to see.
                    if !paintsGaps {
                        TimelineGapSlot()
                            .frame(width: x1 - x0, height: laneHeight)
                            .offset(x: x0)
                    }
                    Color.clear
                        .contentShape(Rectangle())
                        .frame(width: x1 - x0, height: laneHeight)
                        .offset(x: x0)
                        // Read in the lane's own space, which is the window's.
                        .gesture(TimelineLaneMarquee.gesture(editorState, ruler: editorState.motionStripRuler,
                                                             laneWidth: laneWidth, trackID: track.id,
                                                             in: .named(Self.laneSpace(track.id))))
                        .contextMenu { TimelineTrackMenu(track: track, gap: gap) }
                }
            }
            if !painting.bars.isEmpty {
                TimelinePaintedClips(bars: painting.bars,
                                     gaps: laid.gaps,
                                     gapInk: .init(stripe: TimelineGapSlot.stripeTone.color(colorScheme),
                                                   edge: TimelineGapSlot.edgeTone.color(colorScheme)),
                                     canvas: canvas, drawnMS: paintedMS,
                                     laneWidth: laneWidth, laneHeight: laneHeight,
                                     gridlines: laid.gridlines,
                                     gridInk: VideoKit.Palette.edgeLo.color(colorScheme))
                    .equatable()
                    .scaleEffect(x: paintStretch, y: 1, anchor: .topLeading)
                    .offset(x: canvasX)
                    .allowsHitTesting(!track.isLocked)
            }
            // A Captions track paints the cues nobody is working on as one
            // layer (`CaptionCuesLayer`) and draws only the rest as bars.
            let painted = paintedCues
            if !painted.isEmpty {
                CaptionCuesLayer(cues: painted.compactMap { group in
                    group.bar.map { CaptionCuesLayer.Cue(layerID: group.layerID, name: group.layerName, bar: $0) }
                }, ruler: ruler, laneWidth: laneWidth, height: laneHeight)
                .equatable()
                .allowsHitTesting(!track.isLocked)
            }
            let paintedIDs = Set(painted.map(\.id))
            ForEach(clipsInSight.filter { !paintedIDs.contains($0.id) && !painting.ids.contains($0.id) && builds($0) }) { clip in
                TimelineClipView(group: clip, laneWidth: laneWidth,
                                 height: pictureHeight(of: clip, carrying: carrying),
                                 half: carriesItsSound(clip, carrying: carrying)
                                     ? .picture(soundHeight: halves.sound) : .whole,
                                 alternate: alternates.contains(clip.id), isCaptionCue: row.isCaptions,
                                 soundNumber: row.soundNumber, drawnMS: drawn(clip))
                    .opacity(row.isOff && !row.linked.isEmpty ? 0.4 : 1)
                    .allowsHitTesting(!track.isLocked)
                    .modifier(TimingName(on: !row.isCaptions, name: "Timing \(clip.layerName)"))
            }
            // A closed clip made of parts marks where its parts' own timings
            // fall, faint along the foot of its bar, so there is plainly
            // something inside to open and retime (`TimelineChildMarks`).
            // Each is read here and made only for a clip with something to
            // draw: the lane runs once an edit, where a view per clip that read
            // the document was woken for every clip.
            if !row.isCaptions {
                let marked = clipsInSight.filter(builds).compactMap { clip in
                    let marks = editorState.timelineChildMarks(of: clip.layerID)
                    return marks.isEmpty ? nil : (clip: clip, marks: marks)
                }
                ForEach(marked, id: \.clip.id) { item in
                    TimelineChildMarks(marks: item.marks, ruler: ruler, laneWidth: laneWidth,
                                       height: pictureHeight(of: item.clip, carrying: carrying))
                        .equatable()
                }
            }
            // Each click of a recording, as a tick along the foot of its bar
            // (`ClickTicksView`).
            if editorState.canWorkWithClickEffects, !isBlade, !isTrackSelect, !row.isCaptions {
                // Made only for a clip with a click to mark: one for every
                // clip in sight was five hundred views near the whole-hour
                // view, each reading the window on every frame of a zoom.
                ForEach(clipsInSight.filter { builds($0) && editorState.hasClickMarks(ofClip: $0.layerID, in: document) }) { clip in
                    ClickTicksView(layerID: clip.layerID, laneWidth: laneWidth,
                                   height: pictureHeight(of: clip, carrying: carrying),
                                   isLocked: track.isLocked)
                }
            }
            // A clip's own sound: the bottom half of the clip, its bar a second
            // time as sound, so every drag on it is a drag on the clip and the
            // two never part until Detach Audio.
            // Only the sounds that are views of their own, or that the blade
            // or the track select tool reaches: an item for every painted
            // sound was five hundred empty items laid out near the
            // whole-hour view on every frame of a zoom.
            // The Blade and Track Select over them are laid over the slid
            // lane, against the window.
            let tools = (isBlade || isTrackSelect) && !track.isLocked
            ForEach(linkedInSight.filter { !painting.ids.contains($0.id) && (tools || builds($0)) }) { clip in
                TimelineClipView(group: clip, laneWidth: laneWidth, height: halves.sound, half: .sound,
                                 isLinkedSound: true, soundNumber: row.soundNumber,
                                 soundIsMuted: row.soundIsMuted, soundIsOff: row.soundIsOff,
                                 drawnMS: drawn(clip))
                    .allowsHitTesting(!track.isLocked)
                    .playtestField("Timing \(clip.layerName) sound")
                    .padding(.top, halves.picture)
            }
            // The music's bars, beats and parts over the track it plays on
            // (`TimelineMusicMarks`), under the cuts' grips.
            if track.kind == .audio, !row.isOff {
                TimelineMusicMarks(trackID: track.id, ruler: ruler, laneWidth: laneWidth, laneHeight: laneHeight,
                                   stretch: stretch)
            }
            if !isBlade, !isTrackSelect {
                let all = document?.editPoints(onTrack: track.id) ?? []
                let points = sight.editPoints(all)
                // On a lane that paints its clips, the cuts at rest are
                // painted too, every one on the drawn stretch.
                let cuts = painting.ids.isEmpty ? [] : paintedCuts(all, document: document, stretch: paintedMS)
                if !cuts.isEmpty {
                    TimelinePaintedCuts(marks: cuts.map(\.mark), canvas: canvas, laneWidth: laneWidth,
                                        height: laneHeight)
                        .equatable()
                        .scaleEffect(x: paintStretch, y: 1, anchor: .topLeading)
                        .offset(x: canvasX)
                }
                let painted = Set(cuts.map(\.key))
                // Past the stretch, only a cut somebody is working on.
                let built = painting.paints
                    ? points.filter { paintedMS.contains(Double($0.atMS)) || cutIsWorkedOn($0) } : points
                ForEach(built.filter { !painted.contains(TimelineCutKey($0)) }) { point in
                    TimelineSpareStrips(point: point, laneWidth: laneWidth, height: laneHeight)
                    TimelineEditPointView(point: point, laneWidth: laneWidth, height: laneHeight)
                        .allowsHitTesting(!track.isLocked)
                }
            }
        }
    }

    // MARK: Painted clips

    /// Whether this lane paints its plain clips (`TimelinePaint.lanePaints`).
    private func lanePaints(clipsInSight: Int) -> Bool {
        TimelinePaint.lanePaints(clipsInSight: clipsInSight, clipsOnTrack: row.clips.count,
                                 clipsInEdit: row.clipsInEdit)
    }

    /// The plain clips in sight on a busy lane, painted as one layer, and
    /// which they are (`TimelinePaint`). Nothing on a quiet lane, a Captions
    /// track (`CaptionCuesLayer` paints its own), a picked or switched off
    /// track, or a muted one.
    private func paintedBars(_ document: PhotonzDocument?, paints: Bool, kept: Set<UUID>, ruler: MotionStripRuler,
                             leftEdge: ClosedRange<Double>, zoom: TimelineZoom, alternates: Set<MotionStripGroup.ID>,
                             carryingSound: Set<UUID>, switches: TimelinePaintedFacts.Switches, groundsSounds: Bool,
                             stretch: ClosedRange<Double>, waits: inout Bool)
        -> LanePaintingKept.Painting {
        guard paints, let document else { return (false, [], []) }
        // Every clip on the drawn stretch, which is what the canvas covers:
        // cut by the sight instead, the list would change, and the painting
        // with it, four times as often as a scroll moves the stretch.
        func onTheStretch(_ group: MotionStripGroup) -> Bool {
            guard let bar = group.bar else { return false }
            return Double(bar.outMS) >= stretch.lowerBound && Double(bar.inMS) <= stretch.upperBound
        }
        let clips = row.clips.filter(onTheStretch)
        let linked = row.linked.filter(onTheStretch)
        let sounds = Dictionary(linked.map { ($0.layerID, $0) }, uniquingKeysWith: { first, _ in first })
        let tint = VideoKit.Palette.soundTrack(row.soundNumber)
        // `ClipPiecesBar.soundOnThePanelGround`'s fill, worked out here in the
        // view's own scheme: a Canvas does not always say which it is.
        let ground = VideoKit.Palette.panel2.color(colorScheme).mix(with: .white, by: 0.03)
        var ids = Set<UUID>()
        var pictures: [TimelinePaintedClips.Bar] = []
        var soundBars: [TimelinePaintedClips.Bar] = []
        // What each clip is, read off the document once and kept until it
        // changes (`TimelinePaintedFacts`): only where it is, and what the
        // view does to it, is worked out on each frame.
        let memo = editorState.timelinePaintedFacts
        for clip in clips {
            // Taken away, and its lane still to go in this same pass: a full
            // bar built for it here was 16 ms of undoing a clip added on a
            // track of its own.
            if document.layer(id: clip.layerID) == nil {
                ids.insert(clip.layerID)
                continue
            }
            guard let bar = clip.bar, let known = memo.clip(clip.layerID, in: document, switches, make: {
                paintedFacts(of: clip.layerID, in: document)
            }) else { continue }
            let piece = known.piece
            let own = Self.clipKind(clip.trackKind)
            let kind = alternates.contains(clip.id) && own == .video ? VideoKit.ClipKind.videoAlternate : own
            let carries = carryingSound.contains(clip.layerID)
            let height = carries ? halves.picture : laneHeight
            var facts = TimelinePaint.Clip()
            facts.isKept = kept.contains(clip.layerID)
            // A sound of its own, the Music track's, on the panel's ground.
            let ownSound = kind == .audio && clip.isSound && !carries && groundsSounds
            // A title's bar is its colour, edge and name, which the painting
            // draws as it draws a clip's.
            let title = kind == .text && !clip.isSound && !carries
            facts.isPlainKind = ownSound || title || (kind == .video || kind == .videoAlternate) && !clip.isSound
                && (!carries || sounds[clip.layerID] != nil)
            facts.pieceCount = known.pieceCount
            facts.isHeld = known.isHeld
            facts.pictureHidden = known.pictureHidden
            facts.hasBadge = ownSound ? known.hasSoundBadge : known.hasBadge
            facts.hasKeys = known.hasKeys
            facts.hasDrift = known.hasDrift
            if ownSound {
                guard TimelinePaint.paints(facts) else { continue }
                facts.levelHasPoints = !known.level.points.isEmpty
                let cleaning = editorState.soundCleaningProgress(of: clip.layerID) != nil
                if cleaning { waits = true }
                facts.soundHasBadge = known.levelHasBadge || cleaning
                var wave: Waveform?
                if let played = known.playedSound {
                    wave = SoundLibrary.shared.waveform(for: played)
                    facts.waveformMissing = wave == nil
                    if wave == nil { waits = true }
                    // Painted flat until the shape lands, and asked for
                    // here, since no bar of its own is built to ask.
                    if wave == nil { SoundLibrary.shared.loadWaveform(for: played) }
                }
                guard TimelinePaint.paints(facts) else { continue }
                ids.insert(clip.layerID)
                pictures.append(TimelinePaintedClips.Bar(
                    layerID: clip.layerID, name: clip.layerName, bar: bar, kind: kind, half: .whole, top: 0,
                    height: laneHeight, isSound: true, isLinkedSound: false, soundTint: tint, level: known.level,
                    piece: piece, waveform: wave, ground: ground,
                    nameFollowsEdge: TimelinePaint.nameFollowsTheEdge(fromMS: Double(bar.inMS),
                                                                      toMS: Double(bar.outMS), leftEdgeMS: leftEdge)))
                continue
            }
            var sound: TimelinePaintedClips.Bar?
            if carries, TimelinePaint.paints(facts), let group = sounds[clip.layerID], let soundTime = group.bar {
                facts.levelHasPoints = !known.level.points.isEmpty
                let cleaning = editorState.soundCleaningProgress(of: clip.layerID) != nil
                if cleaning { waits = true }
                facts.soundHasBadge = known.levelHasBadge || cleaning
                var wave: Waveform?
                if group.isSound, let played = known.playedSound {
                    wave = SoundLibrary.shared.waveform(for: played)
                    facts.waveformMissing = wave == nil
                    if wave == nil { waits = true }
                    // Painted flat until the shape lands, and asked for
                    // here, since no bar of its own is built to ask.
                    if wave == nil { SoundLibrary.shared.loadWaveform(for: played) }
                }
                sound = TimelinePaintedClips.Bar(
                    layerID: clip.layerID, name: group.layerName, bar: soundTime,
                    kind: Self.clipKind(group.trackKind), half: .sound, top: halves.picture,
                    height: halves.sound, isSound: group.isSound, isLinkedSound: true, soundTint: tint,
                    level: known.level, piece: piece, waveform: wave)
            }
            guard TimelinePaint.paints(facts) else { continue }
            ids.insert(clip.layerID)
            let movie = known.movie
            // How strongly its pictures show: how far in, never where.
            let shows = movie.map {
                ClipPiecesBar.picturesOpacity(movie: $0, barHeight: height, laneWidth: laneWidth,
                                              spanMS: ruler.spanMS, zoom: zoom)
            } ?? 0
            pictures.append(TimelinePaintedClips.Bar(
                layerID: clip.layerID, name: clip.layerName, bar: bar, kind: kind,
                half: carries ? .picture(soundHeight: halves.sound) : .whole, top: 0, height: height,
                isSound: false, isLinkedSound: false, soundTint: tint, level: AudioLevel(), piece: piece,
                waveform: nil,
                pictureFadeInMS: known.fadeInMS,
                pictureFadeOutMS: known.fadeOutMS,
                pictureFadeCurve: known.fadeCurve,
                movie: shows > 0 ? movie : nil, pictures: shows,
                nameFollowsEdge: TimelinePaint.nameFollowsTheEdge(fromMS: Double(bar.inMS), toMS: Double(bar.outMS),
                                                                  leftEdgeMS: leftEdge)))
            if let sound { soundBars.append(sound) }
        }
        return (true, ids, pictures + soundBars)
    }

    /// What the lane paints, worked out again only when something it is
    /// worked out from has changed (`LanePaintingKept`): on a scroll inside
    /// one drawn stretch, or a zoom holding its last painting, nothing has.
    private func painting(_ document: PhotonzDocument?, clipsInSight: Int, ruler: MotionStripRuler,
                          alternates: Set<MotionStripGroup.ID>, stretch: ClosedRange<Double>,
                          frame: TimelineLaneFrame?) -> LanePaintingKept.Laid {
        let paints = !row.isCaptions && !row.isOff && !isHeld && !row.soundIsMuted && !row.soundIsOff
            && lanePaints(clipsInSight: clipsInSight)
        // A clip only picked, or only under the pointer, stays in the
        // painting and has its full bar built on top of it, where the bar
        // covers it exactly: a pick or a hover then changes nothing painted,
        // and the lane's picture is not laid again. Laying the 6 minute
        // reference edit's main lane again was 3 to 4 ms of a pick's own
        // pass, and of every move of the pointer onto another clip
        // (2026-11-22). A clip in a hand, trimmed, renamed or being given a
        // transition leaves the painting, since its bar moves away from where
        // the painting has it.
        var kept = editorState.clipBarInHandIDs
        if let trimmed = editorState.trimSession?.layerID { kept.insert(trimmed) }
        for id in [editorState.renamingClipID, editorState.freezeAsk?.layerID,
                   editorState.clipTransitionDrag?.layerID] {
            if let id { kept.insert(id) }
        }
        var onTop = pick.picked
        if let pointerClipID { onTop.insert(pointerClipID) }
        onTop.subtract(kept)
        let switches = paintedFactsSwitches
        let groundsSounds = Experiments.shared.soundOnThePanelGroundEnabled
        // Read off the lane's frame while there is one, which says what the
        // held painting says, so the first frame of a hold is the same
        // painting as the frame before it (`TimelineLaneFrame.zooming`).
        let leftEdge = frame?.leftEdgeMS ?? editorState.timelinePaintLeftEdgeRangeMS
        let zoom = frame.map { TimelineZoom(scale: $0.zoomScale) } ?? editorState.timelinePaintScaleOnly
        let carrying = keptPainting.carrying(row)
        let key = LanePaintingKept.Key(row: row, paints: paints, kept: kept, stretch: stretch, spanMS: ruler.spanMS,
                                       leftEdge: leftEdge, zoom: zoom, laneWidth: laneWidth, laneHeight: laneHeight,
                                       scheme: colorScheme, switches: switches, groundsSounds: groundsSounds,
                                       display: editorState.timeDisplay)
        var laid = keptPainting.laid(key, document: document) {
            var waits = false
            let painting = paintedBars(document, paints: paints, kept: kept, ruler: ruler, leftEdge: leftEdge,
                                       zoom: zoom, alternates: alternates, carryingSound: carrying,
                                       switches: switches, groundsSounds: groundsSounds, stretch: stretch,
                                       waits: &waits)
            guard !painting.bars.isEmpty else { return (.init(painting: painting, gaps: [], gridlines: []), waits) }
            let gaps = TimelinePaint.paintedGaps(editorState.timelineGaps(onTrack: track), stretch: stretch)
            return (.init(painting: painting, gaps: gaps.map(\.range), gridlines: ruler.tickMS(across: stretch, display: key.display)),
                    waits)
        }
        // Painted, and built on top as well.
        if !onTop.isEmpty { laid.painting.ids.subtract(onTop) }
        return laid
    }

    /// The switches what `TimelinePaintedFacts` keeps was read under.
    private var paintedFactsSwitches: TimelinePaintedFacts.Switches {
        TimelinePaintedFacts.Switches(keys: editorState.documentHasKeyClock,
                                      cutRecording: Experiments.shared.cutRecordingEnabled,
                                      pictureFades: Experiments.shared.pictureFadesEnabled,
                                      transitions: Experiments.shared.transitionsAtACutEnabled)
    }

    /// What one clip is, as the painting reads it off the document: worked
    /// out once per document (`TimelinePaintedFacts`).
    private func paintedFacts(of id: UUID, in document: PhotonzDocument) -> TimelinePaintedFacts.Clip? {
        // Read where it stands, once: an edit that moves a whole track along
        // works this out again for every clip on it.
        let switches = paintedFactsSwitches
        let canFade = switches.pictureFades && document.hasTime && !document.isClipOnLockedTrack(id)
        let read = { (layer: Layer) in paintedFacts(of: layer, in: document, switches, canFade: canFade) }
        // A caption's cue is inside its Captions layer.
        return document.readingClip(id, read) ?? document.layer(id: id).map(read)
    }

    private func paintedFacts(of layer: Layer, in document: PhotonzDocument, _ switches: TimelinePaintedFacts.Switches,
                              canFade: Bool) -> TimelinePaintedFacts.Clip {
        let pieces = layer.clipPieces
        let piece = pieces?.piece(at: 0)
        var known = TimelinePaintedFacts.Clip()
        known.piece = piece
        known.pieceCount = pieces?.count ?? 0
        known.isHeld = piece?.isHeld ?? false
        known.pictureHidden = piece?.pictureHidden ?? false
        known.hasBadge = ClipPiecesBar.badge(piece, isSound: false) != nil
        known.hasSoundBadge = ClipPiecesBar.badge(piece, isSound: true) != nil
        known.hasKeys = switches.keys && document.hasClipKeyMarks(layer)
        known.hasDrift = switches.cutRecording && document.hasPictureOnlyHolds
            && !document.holdDrifts(forLayer: layer.id).isEmpty
        let level = layer.soundLevel ?? AudioLevel()
        known.level = level
        known.levelHasBadge = level.clipGainLabel != nil || level.activeNoiseReduction != nil
            || piece?.noiseReduction != nil
        if piece?.playsSound == true { known.playedSound = layer.playedSound(ofPiece: 0) }
        if canFade, layer.canFadePicture {
            known.fadeInMS = layer.pictureFadeMS(.in)
            known.fadeOutMS = layer.pictureFadeMS(.out)
        }
        known.fadeCurve = layer.pictureFade?.shownCurve ?? .linear
        known.movie = layer.movie
        return known
    }

    /// The cuts at rest, which a lane that paints its clips paints too: not
    /// picked or under a grip, neither clip in a hand, no hold on black or
    /// white, and not under the pointer.
    private func paintedCuts(_ all: [TimelineEditPoint], document: PhotonzDocument?,
                             stretch: ClosedRange<Double>) -> [LanePaintingKept.PaintedCut] {
        guard let document else { return [] }
        let dragged = editorState.clipBarDrag?.layerID
        let underGrip = editorState.editPointUnderGrip
        let session = editorState.clipTransitionDrag?.place
        let pointer = pointerEditPointID
        let picked = editorState.selectedEditPoint.map(TimelineCutKey.init)
        let switches = paintedFactsSwitches
        let state = LanePaintingKept.CutState(dragged: dragged, underGrip: underGrip, session: session,
                                              pointer: pointer, picked: picked)
        return keptPainting.cuts(state, all: all) {
            paintedCuts(all.filter { stretch.contains(Double($0.atMS)) }, document: document, dragged: dragged,
                        underGrip: underGrip, session: session, pointer: pointer, picked: picked,
                        switches: switches)
        }
    }

    private func paintedCuts(_ points: [TimelineEditPoint], document: PhotonzDocument, dragged: UUID?,
                             underGrip: TimelineCutPlace?, session: TimelineCutPlace?, pointer: String?,
                             picked: TimelineCutKey?, switches: TimelinePaintedFacts.Switches)
        -> [LanePaintingKept.PaintedCut] {
        let transitions = switches.transitions
        let memo = editorState.timelinePaintedFacts
        return points.compactMap { point in
            let key = TimelineCutKey(point)
            let place = TimelineCutPlace.edit(outgoing: point.outgoing, incoming: point.incoming)
            guard pointer == nil || point.id != pointer, place != underGrip, place != session,
                  dragged != point.outgoing, dragged != point.incoming,
                  key != picked else { return nil }
            // Not in a transition's drag (the guard above), so the band is the
            // one written down, kept with the document (`TimelinePaintedFacts`).
            let mark = memo.cut(key, in: document, switches) {
                guard transitions, let cut = document.documentCut(at: place)?.cut,
                      let drawn = cut.drawnTransition else {
                    return .seam(atMS: point.atMS)
                }
                guard drawn.holdMS == 0 else { return nil }
                return .band(fromMS: point.atMS - drawn.beforeMS, spanMS: drawn.spanMS,
                             isDip: !drawn.kind.needsOverlap,
                             leadingGrip: ClipTransitionEdgeDrag.canGrab(leadingEdge: true, of: drawn),
                             trailingGrip: ClipTransitionEdgeDrag.canGrab(leadingEdge: false, of: drawn))
            }
            return mark.map { (key, $0) }
        }
    }

    /// A cut picked, under a grip, in a transition's drag, or with a clip of
    /// it in a hand: kept as its view wherever it is.
    private func cutIsWorkedOn(_ point: TimelineEditPoint) -> Bool {
        let place = TimelineCutPlace.edit(outgoing: point.outgoing, incoming: point.incoming)
        let dragged = editorState.clipBarDrag?.layerID
        return place == editorState.editPointUnderGrip || place == editorState.clipTransitionDrag?.place
            || dragged == point.outgoing || dragged == point.incoming || editorState.isEditPointPicked(point)
    }

    /// What the pointer resting at `pointerSpot` is over on a busy lane: the
    /// clip and the cut drawn as their full views. Written only when either
    /// changes, so a pointer gliding along one clip rebuilds nothing.
    private func readPointer() {
        var under: UUID?
        var cut: String?
        var gap: Int?
        if let x = pointerSpot.x {
            under = clipUnderPointer(atX: x)
            cut = under == nil ? nil : editPointUnderPointer(atX: x)
            gap = under == nil ? gapUnderPointer(atX: x) : nil
        }
        if under != pointerClipID { pointerClipID = under }
        if cut != pointerEditPointID { pointerEditPointID = cut }
        if gap != pointerGapMS { pointerGapMS = gap }
    }

    /// Where the gap under a point across the lane starts, on a busy lane.
    private func gapUnderPointer(atX x: CGFloat) -> Int? {
        let ruler = editorState.motionStripRuler
        guard laneWidth > 0,
              lanePaints(clipsInSight: TimelineSight(ruler: ruler).clips(row.clips, keeping: []).count)
        else { return nil }
        return TimelinePaint.gap(atMS: ruler.ms(atFraction: Double(x / laneWidth)),
                                 in: editorState.timelineGaps(onTrack: track))?.range.lowerBound
    }

    /// The cut within reach of a point across the lane, on a busy lane.
    private func editPointUnderPointer(atX x: CGFloat) -> String? {
        let ruler = editorState.motionStripRuler
        let reach = TimelineEditPointView.width / 2 + 3
        guard let document = editorState.document else { return nil }
        return document.editPoints(onTrack: track.id).last { point in
            let at = laneWidth * ruler.fraction(ofMS: Double(point.atMS))
            if abs(at - x) <= reach { return true }
            // A transition's band, as far as it reaches either side.
            let place = TimelineCutPlace.edit(outgoing: point.outgoing, incoming: point.incoming)
            guard let cut = document.documentCut(at: place)?.cut, let band = cut.drawnTransition else { return false }
            let x0 = laneWidth * ruler.fraction(ofMS: Double(point.atMS - band.beforeMS))
            let width = max(6, laneWidth * ruler.fraction(spanningMS: Double(band.spanMS)))
            // Drawn never narrower than its glyph (`TimelinePaintedCuts`).
            let spread = max(0, 12 - width) / 2
            return x >= x0 - spread - 4 && x <= x0 + width + spread + 4
        }?.id
    }

    /// The clip whose stretch a point across the lane is in, on a busy lane.
    private func clipUnderPointer(atX x: CGFloat) -> UUID? {
        let ruler = editorState.motionStripRuler
        guard lanePaints(clipsInSight: TimelineSight(ruler: ruler).clips(row.clips, keeping: []).count)
        else { return nil }
        return row.clips.last { clip in
            guard let bar = clip.bar else { return false }
            let x0 = laneWidth * ruler.fraction(ofMS: Double(bar.inMS))
            let width = max(6, laneWidth * ruler.fraction(spanningMS: Double(bar.outMS - bar.inMS)))
            return x >= x0 && x <= x0 + width
        }?.layerID
    }

    /// Every other clip along the track, left to right, which wears the
    /// mock's second clip colour (`.clip.v2`) so two clips that meet read as
    /// two clips.
    private var alternateClips: Set<MotionStripGroup.ID> {
        // Worked out with the row, once per document
        // (`TimelineTrackRowModel.alternates`).
        return row.alternates
    }

    /// A locked track's lane is striped, the way a locked track reads in every
    /// editor, so it is plain before anything is tried that nothing will move.
    private var lockedHatch: some View {
        Canvas { context, size in
            var path = Path()
            var x: CGFloat = -size.height
            while x < size.width {
                path.move(to: CGPoint(x: x, y: size.height))
                path.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += 7
            }
            context.stroke(path, with: .color(VideoKit.Palette.ink.color(colorScheme).opacity(0.13)), lineWidth: 1)
        }
        .allowsHitTesting(false)
    }

    /// The lane lit as the place a carried clip would land, in red where it
    /// cannot. Several clips carried together light every lane one of them
    /// lands on, not only the one under the hand.
    @ViewBuilder private var dropMark: some View {
        if let lands = editorState.clipTrackDrop?.lights(track: track.id) {
            let tint = lands ? VideoKit.Palette.accent : VideoKit.Palette.crit.color(colorScheme)
            RoundedRectangle(cornerRadius: VideoKit.Metrics.clipCornerRadius)
                .fill(tint.opacity(0.12))
                .overlay(RoundedRectangle(cornerRadius: VideoKit.Metrics.clipCornerRadius)
                    .strokeBorder(tint, lineWidth: 1.5))
                .allowsHitTesting(false)
        }
    }

    /// The line a drop BETWEEN tracks draws, where the new track would go.
    @ViewBuilder private func insertionLine(atTop: Bool) -> some View {
        // Where this track is in the whole list is read only while something
        // is carried: handed to the row, a track added anywhere above it built
        // it again.
        let places = newTrackPlaces
        let order = places.isEmpty ? [] : (editorState.shownDocument?.timelineTracks.map(\.id) ?? [])
        let index = order.firstIndex(of: track.id)
        if let index, atTop ? places.contains(index) : (places.contains(order.count) && index == order.count - 1) {
            Capsule()
                .fill(VideoKit.Palette.accent)
                .frame(height: 2)
                .offset(y: atTop ? -TimelineDock.rowSpacing / 2 - 1 : TimelineDock.rowSpacing / 2 + 1)
                .allowsHitTesting(false)
                .panelReadout("new track here")
        }
    }

    /// Where new tracks would be made by a clip carried between two tracks,
    /// or several carried past either end. A file let go there draws the clip
    /// itself where its track will be instead (`TimelineNewTrackGhost`).
    private var newTrackPlaces: Set<Int> {
        editorState.clipTrackDrop?.newTrackPlaces ?? []
    }

    // MARK: The mock's words for kinds

    /// The mock's track icons: `ic-image` for the picture, `ic-layers` for
    /// what sits over it, `ic-audio`, `ic-text`, `ic-component`, and the
    /// title mock's `ic-sparkle` for a Gfx track.
    static func symbol(_ kind: TimelineTrackKind) -> String {
        switch kind {
        case .video: "photo"
        case .overlay: "square.3.layers.3d"
        case .graphic: "sparkles"
        case .audio: "music.note"
        case .text: "textformat"
        case .component: "square.on.square.dashed"
        // The mock's `ic-sliders` on its V4 colour grade track.
        case .grade: "slider.horizontal.3"
        }
    }

    static func clipKind(_ kind: TimelineTrackKind) -> VideoKit.ClipKind {
        switch kind {
        case .video: .video
        case .overlay: .overlay
        case .graphic: .graphic
        case .audio: .audio
        case .text: .text
        case .component: .component
        case .grade: .grade
        }
    }
}

// MARK: - A switch on a track's header

/// One of a header's switches: 14 points square, faint while off, its tint
/// while on.
/// The key diamond on a track's header, beside the picked layer's name: one
/// press keys where it is, its size, its angle and its opacity at the playhead,
/// the way After Effects keys a layer's Transform. Pressed on a key, those keys
/// go. Once it is keyed, a drag on the canvas somewhere else is the next key.
struct TrackKeyDiamond: View {
    static let width: CGFloat = TrackHeaderLayout.keySize
    @Environment(EditorState.self) private var editorState
    let layerID: UUID
    let trackName: String
    @State private var isHovering = false

    var body: some View {
        // Watches the answer, not the clock (`PanelKeyPlayhead.keyLayerDiamond`).
        let state = editorState.readingThePlayheadForThePanel(keys: true) { editorState.headerKeyDiamond(layerID) }
        Button {
            editorState.toggleHeaderKey(layerID)
        } label: {
            VideoKit.KeyDiamond(state: kitState(state), isHovering: isHovering)
                .frame(width: Self.width, height: Self.width)
        }
        .buttonStyle(.plain)
        .playtestHover("Key \(trackName)") { isHovering = $0 }
        .help(help(state))
        .accessibilityLabel("Key \(trackName)")
        .playtestControl("Key \(trackName)", detail: word(state))
        .panelReadout(word(state))
    }

    private func kitState(_ state: KeyDiamond) -> VideoKit.KeyState {
        switch state {
        case .dormant: .dormant
        case .betweenKeys: .armed
        case .onKey: .onKey
        }
    }

    private func help(_ state: KeyDiamond) -> String {
        switch state {
        case .dormant, .betweenKeys: "Add Key"
        case .onKey: "Remove Key"
        }
    }

    private func word(_ state: KeyDiamond) -> String {
        switch state {
        case .dormant: "not keyed"
        case .betweenKeys: "between keys"
        case .onKey: "on a key"
        }
    }
}

struct TrackSwitch: View {
    var symbol: String?
    var letter: String?
    let isOn: Bool
    let tint: AnyShapeStyle
    let label: String
    let action: () -> Void

    init(symbol: String, isOn: Bool, tint: some ShapeStyle, label: String, action: @escaping () -> Void) {
        self.symbol = symbol
        self.isOn = isOn
        self.tint = AnyShapeStyle(tint)
        self.label = label
        self.action = action
    }

    init(letter: String, isOn: Bool, tint: some ShapeStyle, label: String, action: @escaping () -> Void) {
        self.letter = letter
        self.isOn = isOn
        self.tint = AnyShapeStyle(tint)
        self.label = label
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Group {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 8.5, weight: .semibold))
                } else if let letter {
                    Text(letter).font(.system(size: 8.5, weight: .bold, design: .rounded))
                }
            }
            .foregroundStyle(isOn ? AnyShapeStyle(Color.white) : AnyShapeStyle(VideoKit.Palette.dim))
            .frame(width: TrackHeaderLayout.switchSize, height: TrackHeaderLayout.switchSize)
            .background {
                RoundedRectangle(cornerRadius: 3.5)
                    .fill(isOn ? tint : AnyShapeStyle(VideoKit.Palette.glassThin))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .help(label)
    }
}

// MARK: - The right-click menu on a track

/// Everything a track does, on its header and its bare lane.
struct TimelineTrackMenu: View {
    @Environment(EditorState.self) private var editorState
    let track: DocumentTrack
    /// The gap between two clips the right click landed in, whose Ripple
    /// Delete leads (`EditorState+TimelineGap`).
    var gap: TimelineGap?

    /// Opened on the lane rather than the header: space on the track, or a
    /// gap in it, whose short menu says what can go there and keeps the
    /// header's rows one level down (`TimelineMenuTable`).
    var onTheLane = false

    private func addTrack(_ past: Int) {
        let index = editorState.shownDocument?.timelineTracks.firstIndex { $0.id == track.id } ?? 0
        editorState.addTrack(track.kind, at: index + past)
    }

    var body: some View {
        // A range over this track with things picked under it: what it does
        // to them leads (`EditorState+RangeSection`).
        if editorState.rangeSection != nil,
           editorState.rangeKept?.trackIDs.map({ $0.contains(track.id) }) ?? true {
            MenuRowsView(rows: editorState.rangeSectionMenuRows())
            Divider()
        }
        // A range on this track, or pieces a box picked: what they act on
        // leads (`EditorState+TrackRange`).
        if editorState.trackRangeHeld?.trackIDs.contains(track.id) == true
            || editorState.timelinePicksHeld != nil {
            MenuRowsView(rows: editorState.trackThingMenuRows())
            Divider()
        }
        if onTheLane || gap != nil {
            let rows = editorState.timelineSpaceMenuRows(track: track, gap: gap)
            if rows.isEmpty {
                // Nothing to put here or take out: a lone Track ▸ would be a
                // door to one room, so the track's rows are the menu.
                headerRows
            } else {
                MenuRowsView(rows: rows)
                Divider()
                Menu(TimelineMenuTable.title(.track, playheadMS: 0) ?? "Track") { headerRows }
            }
        } else {
            headerMenu
        }
    }

    /// The header's own menu: the track, and on an empty picture track what
    /// can be put on it.
    @ViewBuilder private var headerMenu: some View {
        let isEmpty = editorState.isTrackEmpty(track.id)
        if track.kind == .captions {
            MenuRowsView(rows: editorState.captionTrackMenuRows())
            Divider()
        }
        // An empty picture track is somewhere to put something, from the
        // playhead: a new shape, a title, what is on the clipboard, or a layer
        // that is on the canvas and on no track.
        if isEmpty, track.kind == .video, !track.isLocked {
            Button("Add Rectangle") { editorState.addRectangle(onTrack: track.id) }
            Button("Add Text") { editorState.addText(onTrack: track.id) }
            if editorState.canAddColorGrade {
                Button("Add Color Grade") { editorState.addColorGrade(onTrack: track.id) }
            }
            // A title page or a name card from its presets, on this track
            // from the playhead (`EditorState+TitlePresets`).
            MenuRowsView(rows: editorState.titleInsertMenuRows(verb: "Add", onTrack: track.id))
            Button("Paste Here") { editorState.paste(onTrack: track.id) }
                .disabled(!editorState.canPasteLayerOrPicture)
            let loose = editorState.layersOffTheTimeline
            if !loose.isEmpty {
                Menu("Put Layer Here") {
                    ForEach(loose) { layer in
                        Button(layer.name) { editorState.putLayerOnTimeline(layer.id, onTrack: track.id) }
                    }
                }
            }
            Divider()
        }
        headerRows
    }

    /// The switches of the sound inside this track's clips, which has no
    /// header of its own to wear them.
    @ViewBuilder private var clipSoundRows: some View {
        if editorState.trackHasClipSound(track.id) {
            Button(editorState.clipSoundIsMuted(onTrack: track.id) ? "Unmute Sound" : "Mute Sound") {
                editorState.toggleClipSoundMuted(onTrack: track.id)
            }
            Button(editorState.clipSoundIsSolo(onTrack: track.id) ? "Stop Soloing" : "Solo Sound") {
                editorState.toggleClipSoundSolo(onTrack: track.id)
            }
            Button("Delete Sound", role: .destructive) { editorState.deleteClipSound(onTrack: track.id) }
            Divider()
        }
    }

    @ViewBuilder private var headerRows: some View {
        let acted = editorState.tracksActedOn(from: track.id)
        Button("Rename…") { editorState.beginRenamingTrack(track.id) }
        Divider()
        if track.kind == .audio {
            Button(track.isMuted ? "Unmute Track" : "Mute Track") { editorState.toggleTrackMuted(track.id) }
        } else {
            Button(track.isHidden ? "Show Track" : "Hide Track") { editorState.toggleTrackHidden(track.id) }
        }
        Button(track.isSolo ? "Stop Soloing" : "Solo Track") { editorState.toggleTrackSolo(track.id) }
        Button(track.isLocked ? "Unlock Track" : "Lock Track") { editorState.toggleTrackLocked(track.id) }
        Divider()
        clipSoundRows
        Button(acted.count > 1 ? "Group \(acted.count) Tracks" : "Group Track") {
            editorState.groupTracks(from: track.id)
        }
        if let group = track.groupID {
            Button("Ungroup") { editorState.ungroupTracks(group) }
        }
        Divider()
        // A track like this one, either side of it: where Premiere's Add
        // Track puts one. Another kind is the + at the foot of the gutter.
        Button("Add Track Above") { addTrack(0) }
        Button("Add Track Below") { addTrack(1) }
        Divider()
        MenuRowsView(rows: editorState.timelineViewMenuRows())
        Divider()
        // ⌫ is printed, not answered: the press reaches the picked tracks
        // through the timeline (`liftInHand`), and a context menu is not up
        // to hear it anyway.
        let held = editorState.tracksInHand
        let deleting = held.contains(track.id) ? held.count : 1
        Button(deleting > 1 ? "Delete \(deleting) Tracks" : "Delete Track", role: .destructive) {
            if held.contains(track.id) { editorState.deleteTracksInHand() } else { editorState.deleteTrack(track.id) }
        }
        .keyboardShortcut(KeyEquivalent(DeleteKeyCharacters.menuRow(answersThePress: false)), modifiers: [])
        if editorState.hasEmptyTracks {
            Button("Delete Empty Tracks", role: .destructive) { editorState.deleteEmptyTracks() }
        }
    }
}

// MARK: - A clip on a lane

/// One clip in a lane: the pieces bar every clip gesture lives on, or, for a
/// layer that has no times of its own, one bar the length of the document.
struct TimelineClipView: View {
    @Environment(EditorState.self) private var editorState
    @Environment(\.timelineLaneFrame) private var laneFrame
    let group: MotionStripGroup
    let laneWidth: CGFloat
    let height: CGFloat
    /// Which part of the clip's rectangle this bar is.
    var half: ClipHalf = .whole
    var alternate = false
    /// This bar is a cue on a Captions track.
    var isCaptionCue = false
    /// This bar is a clip's own sound, the bottom half of the clip.
    var isLinkedSound = false
    /// Which sound track the bar is on, for the colour its fades and level
    /// points wear.
    var soundNumber = 0
    /// The sound on this bar is muted, or out of the mix for any reason.
    var soundIsMuted = false
    var soundIsOff = false
    /// The stretch its bar is drawn across, cut to the clip by the lane
    /// (`ClipPiecesBar.drawnMS`), or nil to read the window's own.
    var drawnMS: ClosedRange<Double>?

    var body: some View {
        let own = isCaptionCue ? .caption : TimelineTrackRow.clipKind(group.trackKind)
        let kind = alternate && own == .video ? VideoKit.ClipKind.videoAlternate : own
        if let bar = group.bar {
            // The trim session is drawn once, on the picture; the linked
            // sound under it follows the trim as it is shown.
            if editorState.trimmingLayerID == group.layerID, !isLinkedSound {
                ClipTrimBar(bar: bar, layerName: group.layerName, laneWidth: laneWidth, height: height)
            } else {
                ClipPiecesBar(layerID: group.layerID, layerName: group.layerName,
                              bar: bar, laneWidth: laneWidth, isSound: group.isSound,
                              kind: kind, height: height, isLinkedSound: isLinkedSound,
                              soundTint: VideoKit.Palette.soundTrack(soundNumber),
                              half: half, soundIsMuted: soundIsMuted, soundIsOff: soundIsOff,
                              drawnMS: drawnMS)
            }
        } else {
            // A layer with no times of its own: one clip the length of the
            // document, or of the title it is a part of, since a title's
            // Background is on screen only while the title is. It has no ends
            // to drag; picking it is all a press does.
            // The window is read here and not above: a clip with a bar slides
            // itself along (`ClipPiecesBar`), and reading it for every clip
            // drew them all again on every frame of a scroll.
            let ruler = editorState.laneRuler(laneFrame)
            let drawn = group.drawnMS(documentLengthMS: editorState.documentLengthMS)
            let x0 = laneWidth * ruler.fraction(ofMS: Double(drawn.inMS))
            let x1 = laneWidth * ruler.fraction(ofMS: Double(drawn.outMS))
            VideoKit.ClipBar(title: group.layerName, kind: kind,
                             isSelected: editorState.isLayerSelected(group.layerID)
                                 || editorState.goesWithTracksInHand(group.layerID, asSound: isLinkedSound),
                             height: height)
                .frame(width: max(2, x1 - x0))
                .offset(x: x0)
                .onTapGesture(coordinateSpace: .named(TimelineDock.tracksSpace)) { point in
                    let flags = NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
                    if flags.contains(.shift) || flags.contains(.command) {
                        editorState.extendSelection(toLayer: group.layerID)
                    } else {
                        editorState.selectLayer(group.layerID)
                    }
                    // Picked and pointed at in one click
                    // (`EditorState+TimelinePointing`).
                    editorState.playheadToTimelineClick(laneX: point.x - TimelineDock.lanesLeading,
                                                        laneWidth: laneWidth)
                }
        }
    }
}

/// With the Blade in hand a clip is a place to cut: the playhead goes where
/// you clicked and the clip there is cut in two, the same cut B makes.
struct TimelineBlade: View {
    @Environment(EditorState.self) private var editorState
    let group: MotionStripGroup
    let laneWidth: CGFloat
    var isLinkedSound = false

    private var name: String { isLinkedSound ? "\(group.layerName) sound" : group.layerName }

    var body: some View {
        let ruler = editorState.motionStripRuler
        let drawn = group.drawnMS(documentLengthMS: editorState.documentLengthMS)
        let startMS = Double(drawn.inMS)
        let endMS = Double(drawn.outMS)
        let x0 = max(0, laneWidth * ruler.fraction(ofMS: startMS))
        let x1 = min(laneWidth, laneWidth * ruler.fraction(ofMS: endMS))
        Color.clear
            .frame(width: max(1, x1 - x0))
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { point in
                let fraction = min(max(0, (x0 + point.x) / laneWidth), 1)
                let ms = ruler.ms(atFraction: Double(fraction))
                editorState.selectLayer(group.layerID)
                // With snapping on the cut lands on a beat of the music, a
                // key or a marker near the click, as the playhead does; ⌘
                // cuts exactly where clicked (`MusicSnap.swift`).
                let free = NSEvent.modifierFlags.contains(.command)
                editorState.dragPlayhead(toMS: Int(ms.rounded()),
                                         snappingWithinMS: free ? 0 : editorState.keySnapReachMS(laneWidth: laneWidth))
                editorState.splitClipAtPlayhead()
            }
            .playtestHover("Blade \(name)") { inside in
                if inside { NSCursor.crosshair.push() } else { NSCursor.pop() }
            }
            .playtestControl("Blade \(name)", detail: "Timeline")
            .offset(x: x0)
    }
}

/// With Track Select Forward in hand (A) a clip is where a pick of it and
/// everything after it starts: the press picks the lot, on every track (⇧: this
/// track only), and a drag from the same press slides the lot, Premiere's way.
struct TimelineTrackSelect: View {
    @Environment(EditorState.self) private var editorState
    let group: MotionStripGroup
    let laneWidth: CGFloat
    var isLinkedSound = false
    @State private var isPressed = false

    private var name: String { isLinkedSound ? "\(group.layerName) sound" : group.layerName }

    var body: some View {
        let ruler = editorState.motionStripRuler
        let drawn = group.drawnMS(documentLengthMS: editorState.documentLengthMS)
        let startMS = Double(drawn.inMS)
        let endMS = Double(drawn.outMS)
        let x0 = max(0, laneWidth * ruler.fraction(ofMS: startMS))
        let x1 = min(laneWidth, laneWidth * ruler.fraction(ofMS: endMS))
        Color.clear
            .frame(width: max(1, x1 - x0))
            .contentShape(Rectangle())
            // Read in the tracks' own space: the bar moves under the hand
            // while it is dragged, and a travel read against the bar itself
            // would chase it.
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(TimelineDock.tracksSpace))
                .onChanged { value in
                    if !isPressed {
                        isPressed = true
                        let flags = NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
                        editorState.beginTrackSelectForwardDrag(layerID: group.layerID,
                                                                onItsTrackOnly: flags.contains(.shift))
                    }
                    editorState.updateClipBarDrag(
                        byMS: ClipPiecesBar.ms(value.translation.width, laneWidth: laneWidth,
                                               ruler: editorState.motionStripRuler))
                }
                .onEnded { _ in
                    isPressed = false
                    editorState.commitClipBarDrag()
                })
            .contextMenu { TimelineClipMenu(layerID: group.layerID, onTheSound: isLinkedSound) }
            .playtestControl("Track Select \(name)", detail: "Timeline")
            .offset(x: x0)
    }
}

/// `.lane .gl`: a hairline under every second on the ruler, so a clip's edge
/// can be read against the numbers above it.
struct TimelineGridlines: View {
    @Environment(EditorState.self) private var editorState
    let ruler: MotionStripRuler
    let laneWidth: CGFloat
    let height: CGFloat

    var body: some View {
        // One shape for every line rather than a view each: a far jump of the
        // playhead on a zoomed timeline moves every second to a new one, and a
        // view per second was thrown away and built again in every row
        // (`first-long-jump-when-zoomed-in-walk`).
        Hairlines(xs: ruler.ticks(display: editorState.timeDisplay).map { laneWidth * ruler.fraction(ofMS: $0.ms) })
            .fill(VideoKit.Palette.edgeLo)
            .frame(width: laneWidth, height: height, alignment: .topLeading)
            .allowsHitTesting(false)
    }

    /// A one point line down the whole height at each of `xs`.
    private struct Hairlines: Shape {
        let xs: [CGFloat]

        func path(in rect: CGRect) -> Path {
            var path = Path()
            for x in xs { path.addRect(CGRect(x: x, y: 0, width: 1, height: rect.height)) }
            return path
        }
    }
}

/// A press or a drag on a bare lane puts the playhead there.
enum TimelineLaneScrub {
    @MainActor
    static func gesture(_ editorState: EditorState, ruler: MotionStripRuler,
                        laneWidth: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if !editorState.isAuditioningScrub { editorState.beginPlayheadDrag() }
                let fraction = min(max(0, value.location.x / laneWidth), 1)
                editorState.dragPlayhead(toMS: Int(ruler.ms(atFraction: Double(fraction)).rounded()),
                                         snappingWithinMS: editorState.keySnapReachMS(laneWidth: laneWidth))
            }
            .onEnded { _ in editorState.endPlayheadDrag() }
    }
}

/// A press or a drag on empty track space (`EditorState+TrackRange`): a click
/// moves the playhead, a drag draws a box over the tracks, and a drag with ⌥
/// held or the Range tool in hand picks a stretch of time on the tracks it
/// crosses. The press is read along the lane for time and down the tracks'
/// own space for which tracks it crosses. `space` is the lane's, for a view
/// that covers only part of it (a gap).
enum TimelineLaneMarquee {
    @MainActor
    static func gesture(_ editorState: EditorState, ruler: @autoclosure @escaping @MainActor () -> MotionStripRuler,
                        laneWidth: CGFloat, trackID: UUID, in space: CoordinateSpace = .local) -> some Gesture {
        gesture(editorState, ruler: ruler(), laneWidth: laneWidth, in: space) {
            editorState.trackDropRows[trackID]?.minY ?? 0
        }
    }

    /// The same press read anywhere: `top` is where the view's own space
    /// starts down the tracks', and `leading` how far across it the lanes
    /// start (the tracks' own space starts at the track names).
    ///
    /// The ruler is read when the hand moves, not when the view is built: a
    /// body that read it to build the gesture would be drawn again on every
    /// frame of a scroll along time.
    @MainActor
    static func gesture(_ editorState: EditorState, ruler: @autoclosure @escaping @MainActor () -> MotionStripRuler,
                        laneWidth: CGFloat, in space: CoordinateSpace, leading: CGFloat = 0,
                        top: @escaping @MainActor () -> CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: space)
            .onChanged { value in
                changed(editorState, value, top: top(), leading: leading, ruler: ruler(), laneWidth: laneWidth)
            }
            .onEnded { value in
                ended(editorState, value, leading: leading, ruler: ruler(), laneWidth: laneWidth)
            }
    }

    /// The hand down or moving, for a view that reads its own presses and
    /// hands only some of them to the box (the Zoom lane's bare stretches).
    @MainActor
    static func changed(_ editorState: EditorState, _ value: DragGesture.Value, top: CGFloat, leading: CGFloat,
                        ruler: MotionStripRuler, laneWidth: CGFloat) {
        // A new press, or one left behind by a gesture the system
        // cancelled without an end. Told apart by where the gesture began,
        // never by the moment under it: the timeline may have scrolled at an
        // edge since (`TimelineEdgeScroll`).
        if editorState.lanePress?.startedAt != value.startLocation {
            let flags = NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
            editorState.beginLanePress(
                atMS: ms(value.startLocation.x - leading, laneWidth, ruler), y: top + value.startLocation.y,
                drawsRange: flags.contains(.option) || editorState.timelineTool == .range,
                mode: .from(flags), startedAt: value.startLocation)
        }
        let moved = hypot(value.translation.width, value.translation.height) >= EditorState.laneClickSlop
        let snap = editorState.lanePress?.drawsRange == true
            ? editorState.keySnapReachMS(laneWidth: laneWidth) : 0
        // Read through the editor's ruler, which is the one the edge scroll
        // has just moved, rather than the one this view was drawn with.
        let scrolled = editorState.motionStripRuler
        editorState.dragLanePress(toMS: ms(value.location.x - leading, laneWidth, scrolled), y: top + value.location.y,
                                  moved: moved, snapMS: snap)
        editorState.laneBoxHand(laneX: value.location.x - leading, contentY: top + value.location.y, snapMS: snap)
    }

    @MainActor
    static func ended(_ editorState: EditorState, _ value: DragGesture.Value, leading: CGFloat,
                      ruler: MotionStripRuler, laneWidth: CGFloat) {
        let moved = hypot(value.translation.width, value.translation.height) >= EditorState.laneClickSlop
        editorState.endLanePress(atMS: ms(value.location.x - leading, laneWidth, editorState.motionStripRuler),
                                 moved: moved)
    }

    /// The moment under a point along the lane, which may be past either end
    /// of it while a box is being drawn.
    static func ms(_ x: CGFloat, _ laneWidth: CGFloat, _ ruler: MotionStripRuler) -> Int {
        let fraction = min(max(0, x / max(1, laneWidth)), 1)
        return Int(ruler.ms(atFraction: Double(fraction)).rounded())
    }
}

// MARK: - A part inside a clip

/// Something inside a clip with time or motion of its own (a part of a placed
/// component, a layer inside a group): its own row under its clip's track,
/// named after it, the way the strip has always drawn it.
struct TimelineInnerRow: View {
    @Environment(EditorState.self) private var editorState
    let group: MotionStripGroup
    let laneWidth: CGFloat
    let isBlade: Bool
    let isLocked: Bool
    var rows: TimelineRowZoom = .compact
    /// How far in the row sits and whether it wears an arrow
    /// (`TimelineChildRows.swift`). One step in by default: a part of a clip.
    var nesting = TimelineRowNesting(depth: 1, opens: false, isOpen: false)

    /// How far in each level is drawn: the layers list's own step, so the two
    /// lists read as one.
    static let indentPerLevel = LayerRowDragSession.indentPerLevel

    var body: some View {
        let height = rows.height(group.isSound ? TimelineDock.soundLaneHeight : TimelineDock.laneHeight)
        let ruler = editorState.motionStripRuler
        // A part of a title: named as the Part menu names it, picked inside
        // its title, and drawn as its own in, hold and out
        // (`TimelineTitlePartBar`).
        let part = editorState.titlePartTiming(pieceID: group.layerID)
        // Any other part of something placed in time, with a bar of its own to
        // drag (`TimelinePartBar`).
        let stretch = part == nil && group.bar == nil ? editorState.partBarStretch(pieceID: group.layerID) : nil
        let name = part?.name ?? group.layerName
        // One step in from the track's own arrow per level, the layers list's step.
        let leading = CGFloat(nesting.depth) * Self.indentPerLevel
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: TimelineDock.gap) {
                HStack(spacing: 0) {
                    Color.clear.frame(width: leading)
                    twist(name: name, height: height)
                    Button { pick(isPart: part != nil) } label: {
                        VideoKit.TrackHeader(title: name, symbol: group.mark.symbol,
                                             width: TimelineDock.gutter - leading - TrackHeaderLayout.twistWidth,
                                             uppercase: false,
                                             isSelected: editorState.selectedLayerID == group.layerID)
                            .frame(height: height)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(name)
                    .accessibilityLabel("Track \(name)")
                    .playtestControl("Row \(name)", detail: "Timeline")
                    .panelReadout("row \(name): level \(nesting.depth)"
                                  + (nesting.opens ? (nesting.isOpen ? ", open" : ", closed") : ""))
                }
                .frame(width: TimelineDock.gutter, height: height, alignment: .leading)
                ZStack(alignment: .topLeading) {
                    TimelineGridlines(ruler: ruler, laneWidth: laneWidth, height: height)
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(TimelineLaneScrub.gesture(editorState, ruler: ruler, laneWidth: laneWidth))
                    if let part {
                        TimelineTitlePartBar(timing: part, kind: group.trackKind, laneWidth: laneWidth,
                                             height: height)
                            .allowsHitTesting(!isLocked)
                    } else if let stretch {
                        TimelinePartBar(stretch: stretch, name: name, kind: group.trackKind,
                                        laneWidth: laneWidth, height: height)
                            .allowsHitTesting(!isLocked)
                    } else {
                        TimelineClipView(group: group, laneWidth: laneWidth, height: height)
                            .allowsHitTesting(!isLocked)
                        if isBlade, !isLocked { TimelineBlade(group: group, laneWidth: laneWidth) }
                    }
                    if nesting.opens {
                        let marks = editorState.timelineChildMarks(of: group.layerID)
                        if !marks.isEmpty {
                            TimelineChildMarks(marks: marks, ruler: ruler, laneWidth: laneWidth, height: height)
                                .equatable()
                        }
                    }
                }
                .frame(width: laneWidth, height: height, alignment: .topLeading)
                .clipShape(TimelineEdgeClip())
            }
            .frame(height: height)
            .playtestField("Timing \(group.layerName)")
            ForEach(group.lanes) { lane in
                MotionStripLaneView(lane: lane, layerName: group.layerName, laneWidth: laneWidth,
                                    labelWidth: TimelineDock.lanesLeading)
            }
        }
    }

    /// The arrow before the name, the layers list's twist in the timeline's
    /// look: on a row with parts or moving values of its own, and an empty
    /// slot the same width on one without, so names at one level line up.
    @ViewBuilder private func twist(name: String, height: CGFloat) -> some View {
        if nesting.opens {
            Button {
                let everyLevel = NSApp.currentEvent?.modifierFlags.contains(.option) ?? false
                withAnimation(.snappy(duration: 0.18)) {
                    editorState.toggleTimelineRow(group.layerID, everyLevel: everyLevel)
                }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(VideoKit.Palette.faint)
                    .rotationEffect(.degrees(nesting.isOpen ? 90 : 0))
                    .frame(width: TrackHeaderLayout.twistWidth, height: height)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(nesting.isOpen ? "Hide what is inside" : "Show what is inside")
            .accessibilityLabel(nesting.isOpen ? "Hide what is inside \(name)" : "Show what is inside \(name)")
            .playtestControl("Twist \(name)", detail: "Timeline, \(nesting.isOpen ? "open" : "closed")")
        } else {
            Color.clear.frame(width: TrackHeaderLayout.twistWidth, height: height)
        }
    }

    /// A click on the row's name picks it inside what it is part of, the way
    /// double clicking it in the picture does.
    private func pick(isPart: Bool) {
        if isPart, let titleID = editorState.document?.titleLayerID(containing: group.layerID) {
            editorState.selectLayer(group.layerID, inGroup: titleID)
        } else if let parent = editorState.document?.parentID(of: group.layerID) {
            editorState.selectLayer(group.layerID, inGroup: parent)
        } else {
            editorState.selectLayer(group.layerID)
        }
    }
}

// MARK: - A group of tracks

/// A group's heading: a chevron that folds its tracks away and its name. Folded,
/// its lane shows every clip in the group as a thin bar, so you can still see
/// where things happen without the rows.
struct TimelineGroupRow: View {
    @Environment(EditorState.self) private var editorState
    let group: DocumentTrackGroup
    let isCollapsed: Bool
    let tracks: [TimelineTrackRowModel]
    let laneWidth: CGFloat

    static let openHeight: CGFloat = 18
    static let foldedHeight: CGFloat = 22

    @State private var draftName = ""
    @State private var pendingFold: Task<Void, Never>?
    @FocusState private var isNaming: Bool

    var body: some View {
        HStack(spacing: TimelineDock.gap) {
            header
            lane
        }
        .frame(height: isCollapsed ? Self.foldedHeight : Self.openHeight)
        .playtestField("Track group \(group.name)")
    }

    private var header: some View {
        Group {
            if editorState.renamingTrackID == group.id {
                TextField("", text: $draftName)
                    .textFieldStyle(.plain)
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 4)
                    .frame(width: TimelineDock.gutter - 4, height: 18)
                    .background(RoundedRectangle(cornerRadius: 4).fill(VideoKit.Palette.glassThin))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(VideoKit.Palette.accent))
                    .focused($isNaming)
                    .onSubmit { editorState.renameTrackGroup(group.id, to: draftName) }
                    .onExitCommand { editorState.renamingTrackID = nil }
                    .onChange(of: isNaming) { _, focused in
                        if !focused, editorState.renamingTrackID == group.id {
                            editorState.renameTrackGroup(group.id, to: draftName)
                        }
                    }
                    .onAppear {
                        draftName = group.name
                        // A beat later, once the field is in the window, as a
                        // track's name field does: asked for in the same pass
                        // that builds it, the canvas keeps the keyboard.
                        DispatchQueue.main.async { isNaming = true }
                    }
                    .playtestControl("Track group name", detail: "Timeline")
                    .panelReadout("naming \(group.name): \(isNaming ? "typing" : "not holding the keyboard")")
            } else {
                HStack(spacing: 0) {
                    // The chevron folds at once: two clicks on it are two folds.
                    Button { foldNow() } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8, weight: .bold))
                            .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                            .animation(.snappy(duration: 0.18), value: isCollapsed)
                            .frame(width: Self.chevronWidth, height: Self.openHeight, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isCollapsed ? "Open \(group.name)" : "Fold \(group.name)")
                    .help(isCollapsed ? "Show the tracks in \(group.name)" : "Fold \(group.name) away")
                    .playtestControl("Track group \(group.name)", detail: "Timeline")
                    .panelReadout("group \(group.name): \(tracks.count) track\(tracks.count == 1 ? "" : "s")"
                                  + (isCollapsed ? ", folded" : ""))
                    // The name folds too, but a double click on it renames, so
                    // a single click waits out the double click before it
                    // folds: folding on the first click of two would fold the
                    // group under the name being typed. A button reading
                    // AppKit's own click count, as a track's name does; a
                    // double tap gesture beside a button never fires.
                    Button { nameClicked() } label: {
                        Text(group.name)
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(group.name)
                    .help(isCollapsed ? "Show the tracks in \(group.name)" : "Fold \(group.name) away")
                    .playtestControl("Group name \(group.name)", detail: "Timeline")
                }
                .foregroundStyle(VideoKit.Palette.dim)
                .frame(width: TimelineDock.gutter, alignment: .leading)
                .contextMenu {
                    Button("Rename…") { beginRenaming() }
                    Button("Ungroup") { editorState.ungroupTracks(group.id) }
                }
            }
        }
        .frame(width: TimelineDock.gutter, alignment: .leading)
        .onDisappear { pendingFold?.cancel() }
    }

    /// The chevron's column: its glyph and the gap before the name.
    private static let chevronWidth: CGFloat = 12

    private func foldNow() {
        pendingFold?.cancel()
        pendingFold = nil
        editorState.toggleTrackGroupCollapsed(group.id)
    }

    private func nameClicked() {
        pendingFold?.cancel()
        pendingFold = nil
        if (NSApp.currentEvent?.clickCount ?? 1) >= 2 {
            beginRenaming()
            return
        }
        let id = group.id
        pendingFold = Task { @MainActor in
            try? await Task.sleep(for: .seconds(NSEvent.doubleClickInterval))
            guard !Task.isCancelled, editorState.renamingTrackID != id else { return }
            editorState.toggleTrackGroupCollapsed(id)
        }
    }

    private func beginRenaming() {
        pendingFold?.cancel()
        pendingFold = nil
        draftName = group.name
        editorState.renamingTrackID = group.id
    }

    @ViewBuilder private var lane: some View {
        let ruler = editorState.motionStripRuler
        ZStack(alignment: .leading) {
            if isCollapsed {
                RoundedRectangle(cornerRadius: 5).fill(VideoKit.Palette.glassThin)
                ForEach(tracks.flatMap { $0.clips + $0.linked }) { clip in
                    let start = Double(clip.bar?.inMS ?? 0)
                    let end = Double(clip.bar?.outMS ?? editorState.documentLengthMS)
                    let x0 = laneWidth * ruler.fraction(ofMS: start)
                    let x1 = laneWidth * ruler.fraction(ofMS: end)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(TimelineTrackRow.clipKind(clip.trackKind).fill)
                        .frame(width: max(2, x1 - x0), height: 8)
                        .offset(x: x0)
                }
            } else {
                Rectangle().fill(VideoKit.Palette.edgeLo).frame(height: 1)
            }
        }
        .frame(width: laneWidth, height: isCollapsed ? Self.foldedHeight : Self.openHeight,
               alignment: .leading)
        .clipShape(TimelineEdgeClip())
        .allowsHitTesting(false)
    }
}

// MARK: - Captions on their way

/// While Add Captions listens: a Captions row under the picture tracks, where
/// the captions will land, with how far along it is and an x to cancel.
///
/// The captions arrive as one undo step when the listening is done, so until
/// then there is no track in the document to hang this on; this row stands in
/// for it. Nothing else on the timeline waits for it.
struct TimelineCaptionsListeningRow: View {
    @Environment(EditorState.self) private var editorState
    let laneWidth: CGFloat

    var body: some View {
        let share = CGFloat(min(1, max(0, editorState.captionsBeingWritten?.share ?? 0)))
        HStack(spacing: TimelineDock.gap) {
            VideoKit.TrackHeader(title: DocumentTrack.Kind.captions.title, width: TimelineDock.gutter,
                                 uppercase: false, isAutomatic: true)
                .frame(width: TimelineDock.gutter, height: TimelineDock.laneHeight, alignment: .leading)
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(VideoKit.Palette.comp.opacity(0.08))
                RoundedRectangle(cornerRadius: 4)
                    .fill(VideoKit.Palette.comp.opacity(0.28))
                    .frame(width: max(6, laneWidth * share))
                    .animation(.linear(duration: 0.2), value: share)
                HStack(spacing: 6) {
                    Text("Listening \(Int((share * 100).rounded()))%")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(VideoKit.Palette.comp)
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                    Spacer(minLength: 0)
                    Button { editorState.stopWritingCaptions() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 8, weight: .bold))
                            .frame(width: 16, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(VideoKit.Palette.dim)
                    .accessibilityLabel("Cancel Captions")
                    .help("Cancel, keeping the words heard so far")
                    .playtestControl("Cancel Captions", detail: "Timeline")
                }
                .padding(.horizontal, 6)
            }
            .frame(width: laneWidth, height: TimelineDock.laneHeight)
            .overlay(RoundedRectangle(cornerRadius: 4)
                .strokeBorder(VideoKit.Palette.comp.opacity(0.35), lineWidth: 1))
        }
        .frame(height: TimelineDock.laneHeight)
        .playtestField("Captions listening")
        .panelReadout("captions listening \(Int((share * 100).rounded()))%")
        .transition(.opacity)
    }
}

// MARK: - Adding a track

/// The foot of the gutter: a + that adds a video, audio or captions track, and
/// a bare lane beside it whose right-click menu does the same.
struct TimelineAddTrackRow: View {
    @Environment(EditorState.self) private var editorState
    let laneWidth: CGFloat

    static let height: CGFloat = 20

    var body: some View {
        HStack(spacing: TimelineDock.gap) {
            Menu {
                items
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(VideoKit.Palette.dim)
                    .frame(width: 20, height: 18)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Add Track")
            .help("Add a track")
            .playtestControl("Add Track", detail: "Timeline")
            .frame(width: TimelineDock.gutter, alignment: .leading)
            // The strip under the last track is always empty, so a box can
            // start here when every track is full end to end, the way the
            // empty area under Final Cut's storyline works.
            Color.clear
                .frame(width: laneWidth, height: Self.height)
                .contentShape(Rectangle())
                .gesture(TimelineLaneMarquee.gesture(editorState, ruler: editorState.motionStripRuler,
                                                     laneWidth: laneWidth,
                                                     in: .named(TimelineDock.tracksSpace),
                                                     leading: TimelineDock.lanesLeading) { 0 })
                .contextMenu { items }
                .playtestField("Under the tracks")
        }
        .frame(height: Self.height)
    }

    @ViewBuilder private var items: some View {
        Button("Video Track") { editorState.addTrack(.video) }
        Button("Audio Track") { editorState.addTrack(.audio) }
        // Captions from the speech, the way Premiere's Transcribe makes its
        // captions track; an empty one where there is nothing to hear.
        Button("Captions") {
            if editorState.canWriteCaptions && !editorState.hasCaptions {
                editorState.writeCaptions()
            } else {
                editorState.addTrack(.captions)
            }
        }
    }
}

/// A clip's "Timing" name for a walk, left off a caption cue for the reason
/// `ClipPiecesBar.carriesWalkNames` gives.
private struct TimingName: ViewModifier {
    let on: Bool
    let name: String

    func body(content: Content) -> some View {
        if on { content.playtestField(name) } else { content }
    }
}

// MARK: - Only the row that changed

/// A row is rebuilt only when what it was HANDED changed. The grid re-reads
/// every track while a bar is under a hand, because the bar being dragged is
/// drawn from the document as the drag would leave it, and without this every
/// other row, header and lane and all, was rebuilt at every move of the
/// pointer (`bar-end-follows-the-pointer-walk`). What a row reads off the
/// editor for itself still rebuilds it the moment that changes.
extension TimelineTrackRow: Equatable {
    nonisolated static func == (a: TimelineTrackRow, b: TimelineTrackRow) -> Bool {
        a.row == b.row && a.inGroup == b.inGroup && a.laneWidth == b.laneWidth && a.isBlade == b.isBlade
            && a.rows == b.rows && a.isLifted == b.isLifted && a.pick == b.pick
    }
}

/// Where across a lane the pointer rests, held by reference so that writing
/// it, on every move of the pointer, wakes no view (`TimelineTrackRow`).
@MainActor private final class PointerSpot {
    var x: CGFloat?
}


/// **What a painting lane worked out for its painting, kept while nothing it
/// was worked out from has changed** (`the-timeline-of-an-hour-long-edit-scrolls-zooms`,
/// pass 13).
///
/// A lane reads the timeline's window, so its body runs on every frame of a
/// zoom or a scroll. What it paints does not change on most of those frames:
/// a scroll inside one drawn stretch slides the painting, and a zoom holding
/// its last painting stretches it (`EditorState.timelineHeldPainting`). Yet
/// every frame worked out every bar, cut, gap and gridline on the stretch
/// again, and the painting then compared them all with the last frame's, to
/// find them the same: about a tenth of a zoom frame near the whole-hour view
/// of the 60 minute reference edit (2026-11-19).
///
/// So the lane keeps them under everything they were read from (the row, the
/// stretch, the scale, what is kept as a view, the switches, the document by
/// identity) and hands back the very same arrays while that holds, which the
/// painting's own comparison then answers at once. A painting waiting on
/// something no key can see (a waveform still being read, a sound being
/// cleaned) is never kept: it is worked out again each frame, as before, and
/// so is told when that lands.
@MainActor final class LanePaintingKept {
    typealias Painting = (paints: Bool, ids: Set<UUID>, bars: [TimelinePaintedClips.Bar])
    typealias PaintedCut = (key: TimelineCutKey, mark: TimelinePaintedCuts.Mark)

    struct Laid {
        var painting: Painting
        var gaps: [Range<Int>]
        var gridlines: [Double]
    }

    /// Everything the painting is worked out from but the document.
    struct Key: Equatable {
        let row: TimelineTrackRowModel
        let paints: Bool
        let kept: Set<UUID>
        let stretch: ClosedRange<Double>
        let spanMS: Double
        let leftEdge: ClosedRange<Double>
        let zoom: TimelineZoom
        let laneWidth: CGFloat
        let laneHeight: CGFloat
        let scheme: ColorScheme
        let switches: TimelinePaintedFacts.Switches
        let groundsSounds: Bool
        /// Seconds or timecode: the gridlines fall on the ruler's numbers,
        /// which are whole frames in timecode.
        var display: VideoTimeDisplay = .seconds
    }

    /// What the painted cuts are worked out from beyond the painting's key.
    struct CutState: Equatable {
        let dragged: UUID?
        let underGrip: TimelineCutPlace?
        let session: TimelineCutPlace?
        let pointer: String?
        let picked: TimelineCutKey?
    }

    private var key: Key?
    private var document: PhotonzDocument?
    private var laid: Laid?
    private var cutState: CutState?
    private var cuts: [PaintedCut]?
    private var carryingRow: TimelineTrackRowModel?
    private var carrying: Set<UUID> = []

    /// The painting for `key` in `document`: the one kept when both are as
    /// they were, else made by `make`, and kept unless it waits on something.
    func laid(_ key: Key, document: PhotonzDocument?, make: () -> (Laid, waits: Bool)) -> Laid {
        if let laid, self.key == key, Self.same(self.document, document) { return laid }
        let (made, waits) = make()
        self.key = waits ? nil : key
        self.document = document
        laid = made
        cutState = nil
        cuts = nil
        return made
    }

    /// The painted cuts, asked after `laid` in the same pass: kept while the
    /// painting was and `state` is as it was.
    func cuts(_ state: CutState, all: [TimelineEditPoint], make: () -> [PaintedCut]) -> [PaintedCut] {
        if key != nil, let cuts, cutState == state { return cuts }
        let made = make()
        cutState = state
        cuts = made
        return made
    }

    /// The clips on the row that carry their own sound, kept with the row.
    func carrying(_ row: TimelineTrackRowModel) -> Set<UUID> {
        if carryingRow != row {
            carryingRow = row
            carrying = Set(row.linked.map(\.layerID))
        }
        return carrying
    }

    private static func same(_ a: PhotonzDocument?, _ b: PhotonzDocument?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (a?, b?): return a.sharesWorkedOutAnswers(with: b)
        default: return false
        }
    }
}

/// The field a track is named in: its own view, so the rows not being named
/// (every row but one) hold no focus for the window to ask after.
private struct TrackNameField: View {
    @Environment(EditorState.self) private var editorState
    let track: DocumentTrack
    @State private var draftName = ""
    @FocusState private var isNaming: Bool

    var body: some View {
        TextField("", text: $draftName)
            .textFieldStyle(.plain)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(VideoKit.Palette.ink)
            .padding(.horizontal, 4)
            .frame(width: TimelineDock.gutter - 4, height: 20)
            .background(RoundedRectangle(cornerRadius: 4).fill(VideoKit.Palette.glassThin))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(VideoKit.Palette.accent))
            .focused($isNaming)
            .onSubmit { editorState.renameTrack(track.id, to: draftName) }
            .onExitCommand { editorState.renamingTrackID = nil }
            .onChange(of: isNaming) { _, focused in
                if !focused, editorState.renamingTrackID == track.id {
                    editorState.renameTrack(track.id, to: draftName)
                }
            }
            .onAppear {
                draftName = track.name
                // A beat later, once the field is in the window: asked for in
                // the same pass that builds it, the canvas keeps the keyboard.
                DispatchQueue.main.async { isNaming = true }
            }
            .playtestControl("Track name", detail: "Timeline")
            .panelReadout("naming \(track.name): \(isNaming ? "typing" : "not holding the keyboard")")
    }
}
