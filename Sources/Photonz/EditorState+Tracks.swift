import AppKit
import Foundation
import PhotonzCore

/// Where a clip carried up or down the timeline would land, and whether it
/// may: a track of the wrong kind, a locked one, or one with something already
/// there at that time says no, and `refusal` says which.
struct ClipTrackDrop: Equatable {
    let target: TrackDrop
    let allowed: Bool
    let refusal: ClipPlacementRefusal?
    /// Where each of several picked clips carried together lands, the hand's
    /// first (`clipsCarryLandings`). Empty for a clip carried on its own.
    let landings: [ClipCarryLanding]

    /// `why` is only asked when the drop is refused.
    init(target: TrackDrop, allowed: Bool, landings: [ClipCarryLanding] = [],
         why: () -> ClipPlacementRefusal?) {
        self.target = target
        self.allowed = allowed
        self.landings = landings
        self.refusal = allowed ? nil : why()
    }

    /// How `track`'s lane is lit while this is in the air: true where a
    /// carried clip lands on it, false (red) where it turns one away, nil
    /// where it is not lit at all.
    ///
    /// Several clips light every lane one of them lands on. Refused, only
    /// the lanes that turned a clip away light, in red, since nothing changes
    /// track and those lanes are the reason why.
    func lights(track: UUID) -> Bool? {
        let refusing = landings.filter { !$0.fits }
        if landings.isEmpty || (!allowed && refusing.isEmpty) {
            return target == .onto(track) ? allowed : nil
        }
        if allowed { return landings.contains { $0.place == .track(track) } ? true : nil }
        return refusing.contains { $0.place == .track(track) } ? false : nil
    }

    /// The places a new track would be made, in the timeline's list of
    /// tracks: where the hand is between two, and over the top or under the
    /// bottom where a clip carried along goes past either end.
    var newTrackPlaces: Set<Int> {
        guard allowed else { return [] }
        guard !landings.isEmpty else {
            if case .newTrack(let at) = target { return [at] }
            return []
        }
        return Set(landings.compactMap { landing -> Int? in
            if case .newTrack(let at) = landing.place { return at }
            return nil
        })
    }
}

/// One track as the timeline dock draws it: the track, the clips on it, and
/// the rows of anything inside those clips that moves on its own.
struct TimelineTrackRowModel: Identifiable, Equatable {
    let track: DocumentTrack
    /// The top level clips on the track, one bar each.
    let clips: [MotionStripGroup]
    /// Parts inside those clips with time or motion of their own, drawn as
    /// rows of their own under the track the way the strip always drew them.
    let inner: [MotionStripGroup]
    /// Switched off, or left out by another track being soloed: its clips are
    /// drawn faint, because the picture or the mix is going on without them.
    let isOff: Bool
    /// The clips on this track that still carry their own sound, each drawn
    /// a second time as the bottom half of the clip (`ClipHalves`).
    var linked: [MotionStripGroup] = []
    /// Which sound track its sound is from the top, which picks the colour
    /// its fade diamonds and level points wear (`VideoKit.Palette.soundTrack`).
    var soundNumber = 0
    /// The sound inside its clips is muted.
    var soundIsMuted = false
    /// The sound inside its clips is out of the mix, muted or left out by
    /// another track being soloed, so its waveform is drawn faint.
    var soundIsOff = false
    /// On a Captions track: no hold anywhere pushed the picture alone, so no
    /// cue can carry a drift mark and an unpicked one can be drawn as the
    /// light `CaptionCueBar`.
    var cuesArePlain = false
    /// The clips on this track that have zooms, sharing the one Zoom lane
    /// under the track (`ZoomLane`).
    var zoomedClips: [UUID] = []
    /// How many clips the whole edit holds, on every track: a long edit
    /// paints its quiet tracks too (`TimelinePaint.longEdit`).
    var clipsInEdit = 0
    /// The clips on it with speed stops, whose speed curve opens under them
    /// with the track's arrow (`SpeedCurveLane`); empty while it is closed.
    var rampedClips: [UUID] = []
    /// The cut opened into its two clips is on this track: two rows of them
    /// under its lane (`ExpandedCutRows`).
    var expandsCut = false
    /// The music clips on it that come in stems, each opening into a lane
    /// per stem under it with the track's arrow (`StemLanes`), and how many
    /// lanes that is in all; empty while it is closed.
    var stemClips: [UUID] = []
    var stemLanes = 0
    /// How each row in `inner` sits: how far in, and whether it wears an
    /// arrow (`TimelineChildRows.swift`).
    var nesting: [UUID: TimelineRowNesting] = [:]
    /// Every other clip from the left, shaded a little apart from its
    /// neighbours (`TimelineTrackRow.alternateClips`): worked out with the
    /// rows, once per document, where every lane sorted its clips on every
    /// frame of a zoom (2026-11-17).
    var alternates: Set<MotionStripGroup.ID> = []

    /// The clips of `clips` that are second, fourth and so on from the left.
    static func alternates(of clips: [MotionStripGroup]) -> Set<MotionStripGroup.ID> {
        let inOrder = zip(clips, clips.dropFirst()).allSatisfy { ($0.bar?.inMS ?? 0) <= ($1.bar?.inMS ?? 0) }
        let order = inOrder ? clips : clips.sorted { ($0.bar?.inMS ?? 0) < ($1.bar?.inMS ?? 0) }
        var alternates = Set<MotionStripGroup.ID>(minimumCapacity: order.count / 2 + 1)
        for index in stride(from: 1, to: order.count, by: 2) { alternates.insert(order[index].id) }
        return alternates
    }

    var id: UUID { track.id }

    /// A Captions track: its cues side by side in one lane, and the words
    /// under them (`CaptionLook.swift`).
    var isCaptions: Bool { track.kind == .captions }

    /// A lane with sound on it is the kit's taller lane, because its level
    /// line needs somewhere to be dragged.
    var carriesSound: Bool { track.kind == .audio || clips.contains(where: \.isSound) }

    /// How tall a lane with a sound on it stands: video-audio.html's 84, 72
    /// in a narrow window (`EditorState.timelineSoundLaneHeight`).
    var soundLaneHeight: CGFloat = SoundLaneShape.height

    /// How tall the lane stands at the rows' resting zoom: a clip with its
    /// own sound needs room for both halves (`ClipHalves`, the user's own
    /// height, 2026-11-05), a sound on a track of its own the audio mock's
    /// tall lane, so a fade, a quiet stretch and the level line over them all
    /// have room. An Audio track waiting with nothing on it keeps the kit's
    /// 34: it is a place to drop a sound, and 84 points of nothing would take
    /// 50 from the picture on every recording with sound.
    /// A sound on a track of its own: the audio mock's tall lane.
    var hasTallSoundLane: Bool { linked.isEmpty && clips.contains(where: \.isSound) }

    var restingLaneHeight: CGFloat {
        if !linked.isEmpty { return ClipHalves.restingLaneHeight }
        if hasTallSoundLane { return soundLaneHeight }
        return carriesSound ? TimelineDock.soundLaneHeight : TimelineDock.laneHeight
    }

    /// Nothing is drawn on the lane, so it is drawn as the mock's empty slot
    /// (`.lane.empty`), the place a clip goes. Not on a locked track, which
    /// takes nothing and is striped as locked, and not on a Captions track,
    /// which is filled by captioning rather than by a drop.
    var showsEmptySlot: Bool {
        clips.isEmpty && linked.isEmpty && inner.isEmpty && !isCaptions && !track.isLocked
    }
}

/// One row of the dock's grid: a group's heading or a track.
enum TimelineRowModel: Identifiable, Equatable {
    case group(DocumentTrackGroup, isCollapsed: Bool, tracks: [TimelineTrackRowModel])
    case track(TimelineTrackRowModel, inGroup: Bool)

    var id: UUID {
        switch self {
        case .group(let group, _, _): group.id
        case .track(let row, _): row.id
        }
    }

    /// The track, for a row that is one.
    var trackRow: TimelineTrackRowModel? {
        if case .track(let row, _) = self { return row }
        return nil
    }
}

/// **Tracks on the timeline** (`DocumentTracks.swift`): the thin layer between
/// the dock and the document. Every change goes through `perform`, so each is
/// one step to undo.
extension EditorState {

    // MARK: What the dock draws

    /// Every track, top to bottom, with what is on it.
    var timelineTrackRows: [TimelineTrackRowModel] {
        guard let document = shownDocument else { return [] }
        // Worked out once per document: the height, the grid and the rows all
        // ask. Not while a bar on the strip is under a hand, since that draws
        // the drag over the document without changing it.
        let steady = motionTimingDrag == nil && motionStopDrag == nil
        // Read before the memo, so a view drawing these rows is told when an
        // arrow opens or closes a row's parts.
        let open = expandedGroupIDs
        _ = timelineSoundLaneHeight
        if steady, let memo = timelineTrackRowsMemo, memo.document == document,
           memo.picked == selectedLayerID, memo.open == open { return memo.rows }
        let rows = timelineTrackRows(of: document)
        if steady { timelineTrackRowsMemo = (document, selectedLayerID, open, rows) }
        return rows
    }

    private func timelineTrackRows(of document: PhotonzDocument) -> [TimelineTrackRowModel] {
        let groups = motionStripGroups
        let byLayer = Dictionary(groups.map { ($0.layerID, $0) }, uniquingKeysWith: { a, _ in a })
        let tracks = document.timelineTracks
        let soloPicture = tracks.contains { $0.kind != .audio && $0.isSolo }
        let soloSound = tracks.contains { $0.kind == .audio && $0.isSolo }
        let linkedByTrack = document.linkedSoundsByTrack
        let linkedClips = Set(linkedByTrack.values.joined())
        let open = expandedGroupIDs
        // A clip's own sound is drawn inside the clip, so its row is read
        // here for its switches and never drawn.
        let rows = tracks.filter { $0.attachedTo == nil }.map { track in
            var clips: [MotionStripGroup] = []
            var inner: [MotionStripGroup] = []
            var nesting: [UUID: TimelineRowNesting] = [:]
            // A captions track draws every cue on its one lane, side by side,
            // rather than the group as one bar with a row per cue under it.
            if track.kind == .captions {
                let cues = document.captionCueIDs(onTrack: track.id).compactMap { byLayer[$0] }
                let isOff = track.isHidden || (soloPicture && !track.isSolo)
                var row = TimelineTrackRowModel(track: track, clips: cues, inner: [], isOff: isOff)
                row.cuesArePlain = !document.hasPictureOnlyHolds
                row.alternates = TimelineTrackRowModel.alternates(of: cues)
                return row
            }
            for id in document.clipIDs(onTrack: track.id) {
                guard document.hasClip(id) else { continue }
                let isGroup = document.clip(id) { $0.isGroup }
                if var group = byLayer[id] ?? document.layer(id: id).flatMap({ Self.partsOnlyBar($0, in: document) }) {
                    // A clip with its own sound is drawn as two halves: this
                    // is the picture, and its waveform and level line are on
                    // the half under it.
                    if linkedClips.contains(id) { group.isSound = false }
                    clips.append(group)
                }
                // **The timeline is the layers list with a time axis**: a clip
                // made of parts (a title page, a name card, a logo, a group, a
                // component) opens by its arrow into a row per part, one step
                // in per level, each with its own bar. Closed, only a part
                // picked keeps its row, and the groups it is in, so picking
                // never pushes the tracks under it out of sight
                // (`any-timeline-row-that-holds-sub-layers-expands-a`).
                for child in isGroup ? document.timelineChildRows(of: id, open: open, picked: selectedLayerID) : [] {
                    guard let piece = document.layer(id: child.layerID) else { continue }
                    var group = byLayer[piece.id]
                        ?? Self.partsOnlyBar(piece, in: document)
                        ?? MotionStripGroup(layerID: piece.id, layerName: piece.displayName(readWords: [:]),
                                            lanes: [], span: document.partStretch(of: piece.id).map {
                                                LayerTime(inMS: $0.startMS, outMS: $0.endMS)
                                            } ?? document.readingClip(id, { $0.time }).flatMap { $0 },
                                            trackKind: piece.timelineTrackKind, mark: piece.mark)
                    // A part's moving values open under it with its arrow, and
                    // under the part picked.
                    let hasLanes = !group.lanes.isEmpty
                    let lanesOpen = open.contains(piece.id) || piece.id == selectedLayerID
                    if !lanesOpen { group.lanes = [] }
                    nesting[piece.id] = TimelineRowNesting(depth: child.depth, opens: child.opens || hasLanes,
                                                           isOpen: open.contains(piece.id))
                    inner.append(group)
                }
            }
            let soundRows = tracks.filter { $0.attachedTo == track.id }
            let ownSound = soundRows.flatMap { linkedByTrack[$0.id] ?? [] }
            let linked = (track.kind == .audio ? linkedByTrack[track.id] ?? [] : ownSound).compactMap { id -> MotionStripGroup? in
                guard var group = byLayer[id] else { return nil }
                group.isSound = true
                group.trackKind = .audio
                group.lanes = []
                return group
            }
            let isOff = track.kind == .audio
                ? track.isMuted || (soloSound && !track.isSolo)
                : track.isHidden || (soloPicture && !track.isSolo)
            var row = TimelineTrackRowModel(track: track, clips: clips, inner: inner, isOff: isOff,
                                            linked: linked)
            row.nesting = nesting
            row.alternates = TimelineTrackRowModel.alternates(of: clips)
            row.soundLaneHeight = timelineSoundLaneHeight
            row.soundNumber = tracks.soundTrackNumber(of: soundRows.first?.id ?? track.id) ?? 0
            row.soundIsMuted = soundRows.contains(where: \.isMuted)
            row.soundIsOff = row.soundIsMuted || (soloSound && !soundRows.contains(where: \.isSolo))
            if isKeyTrackOpen(track.id) {
                row.rampedClips = clips.map(\.layerID).filter {
                    document.clip($0) { $0.clipPieces?.pieces.contains { $0.speedRamp != nil } == true }
                }
                for id in clips.map(\.layerID) {
                    guard document.clip(id, is: { $0.soundStems?.isEmpty == false }) else { continue }
                    let count = document.layer(id: id)?.soundStems?.count ?? 0
                    if count > 0 {
                        row.stemClips.append(id)
                        row.stemLanes += count
                    }
                }
            }
            row.expandsCut = trackHasExpandedCut(track.id)
            if Experiments.shared.zoomRegionsEnabled {
                row.zoomedClips = clips.map(\.layerID).filter {
                    document.clip($0) { $0.zooms?.isEmpty == false }
                }
            }
            return row
        }
        // How many clips the whole edit holds, which decides whether a quiet
        // track paints its clips (`TimelinePaint.longEdit`).
        let inEdit = rows.reduce(0) { $0 + $1.clips.count }
        return rows.map { row in
            var row = row
            // Counted no further than what makes an edit long, or one clip
            // more or less makes every row a new one to build.
            row.clipsInEdit = min(inEdit, TimelinePaint.longEdit)
            return row
        }
    }

    /// A clip with no time and nothing moving of its own, made of parts that
    /// have (a group of shapes each placed in time): a bar across where its
    /// parts are, so the track says something is there while its rows are
    /// closed. It has no ends of its own to drag.
    private static func partsOnlyBar(_ layer: Layer, in document: PhotonzDocument) -> MotionStripGroup? {
        guard layer.isGroup, layer.time == nil else { return nil }
        let times = layer.selfAndDescendants.compactMap(\.time)
        guard let start = times.map(\.inMS).min(), let end = times.map(\.outMS).max() else { return nil }
        return MotionStripGroup(layerID: layer.id, layerName: layer.displayName(readWords: [:]), lanes: [],
                                span: LayerTime(inMS: start, outMS: end),
                                trackKind: layer.timelineTrackKind, mark: layer.mark)
    }

    /// The dock's rows: tracks, with a heading over each run of tracks in one
    /// group, and a folded group's tracks left out.
    var timelineRows: [TimelineRowModel] {
        let tracks = timelineTrackRows
        let groups = Dictionary((document?.trackGroups ?? []).map { ($0.id, $0) },
                                uniquingKeysWith: { a, _ in a })
        var rows: [TimelineRowModel] = []
        var index = 0
        while index < tracks.count {
            guard let groupID = tracks[index].track.groupID, let group = groups[groupID] else {
                rows.append(.track(tracks[index], inGroup: false))
                index += 1
                continue
            }
            var run: [TimelineTrackRowModel] = []
            while index < tracks.count, tracks[index].track.groupID == groupID {
                run.append(tracks[index])
                index += 1
            }
            let folded = collapsedTrackGroupIDs.contains(groupID)
            rows.append(.group(group, isCollapsed: folded, tracks: run))
            if !folded { rows += run.map { .track($0, inGroup: true) } }
        }
        return rows
    }

    /// While Add Captions listens, the row its stand-in stands over: the first
    /// one under the picture, where a Captions track lands
    /// (`PhotonzDocument.captionsPlace`). Nil to stand under every row.
    func captionsListeningRowID(in rows: [TimelineRowModel]) -> UUID? {
        let underPicture = rows.lastIndex { row in
            switch row {
            case .track(let track, _): track.track.kind == .video
            case .group(_, _, let tracks): tracks.contains { $0.track.kind == .video }
            }
        }.map { $0 + 1 } ?? 0
        return underPicture < rows.count ? rows[underPicture].id : nil
    }

    // MARK: Picking tracks

    /// A click on a track's header picks the TRACK, the way Premiere and Final
    /// Cut do: the header and its lane light up as one thing, the panel talks
    /// about the track, and ⌫ takes it away. ⇧ or ⌘ adds it to the tracks
    /// already picked, which is what Group Tracks gathers and what ⌫ takes.
    ///
    /// It lets go of whatever else was in hand first. It used to pick the
    /// track's first clip as well, so ⌫ deleted that clip and left the track
    /// standing, and on an empty track did nothing at all (the user,
    /// 2026-10-04: "i click a track expecting it to select the whole track,
    /// press backspace, doesn't delete it").
    func pickTrack(_ id: UUID, extending: Bool) {
        var picked = extending ? selectedTrackIDs : []
        if extending, picked.contains(id) { picked.remove(id) } else { picked.insert(id) }
        holdTracks(picked)
    }

    /// Make these tracks the one thing in hand: no clip, piece, cut, zoom or
    /// key is picked alongside them. Setting a layer clears the tracks
    /// (`selectedLayerID`), so the tracks are written after it.
    func holdTracks(_ ids: Set<UUID>) {
        selectLayer(nil)
        selectedLibraryItemID = nil
        selectedEditPoint = nil
        selectedZoom = nil
        keySelection = nil
        letGoOfTimelinePicks()
        rulerRangeInHand = nil
        selectedTrackIDs = ids
    }

    /// The tracks that are the thing in hand: picked on their headers with no
    /// clip or layer picked. What ⌫ takes, what the panel's Track section
    /// talks about, and what lights up on the timeline.
    var tracksInHand: Set<UUID> {
        guard !selectedTrackIDs.isEmpty, selectedLayerID == nil, multiSelectedLayerIDs.isEmpty,
              // A Library tile picked since is the thing in hand; the track
              // stays picked as where Add at Playhead puts it.
              selectedLibraryItemID == nil,
              // A range drawn since, on the ruler or across the tracks, is the
              // newer thing in hand and is what ⌫ lifts.
              rulerRangeHeld == nil, trackRangeHeld == nil, timelinePicksHeld == nil
        else { return [] }
        return selectedTrackIDs
    }

    /// What the timeline's rows need to hand each track its share of the
    /// pick (`TrackPickShare`), read once for every row.
    var timelinePickShares: TimelinePickShares { readingThePick(as: .timeline) { pickShares } }

    private var pickShares: TimelinePickShares {
        TimelinePickShares(primary: selectedLayerID, multi: multiSelectedLayerIDs,
                           pickedTracks: selectedTrackIDs, tracksInHand: tracksInHand,
                           keyLayer: Experiments.shared.drawnOnTheTimelineEnabled ? keyLayer?.id : nil)
    }

    /// The tracks in hand in the timeline's order, top first.
    var orderedTracksInHand: [UUID] {
        let held = tracksInHand
        guard !held.isEmpty else { return [] }
        return (document?.timelineTracks.map(\.id) ?? []).filter(held.contains)
    }

    /// What ⌫ would take with the tracks in hand, so their clips light up with
    /// them before the press.
    var goingWithTracksInHand: TrackDeletion {
        let held = tracksInHand
        guard !held.isEmpty, let document else { return TrackDeletion(clips: [], sounds: []) }
        return document.deletingTracks(held)
    }

    /// Whether a bar goes with the tracks in hand: a clip that goes whole, or
    /// the sound bar of a clip whose sound is on one of them.
    func goesWithTracksInHand(_ layerID: UUID, asSound: Bool) -> Bool {
        guard !selectedTrackIDs.isEmpty else { return false }
        let going = goingWithTracksInHand
        return going.clips.contains(layerID) || (asSound && going.sounds.contains(layerID))
    }

    /// ⌫ with tracks in hand: every one goes, and everything on it, in one
    /// step to undo.
    func deleteTracksInHand() {
        let ids = orderedTracksInHand
        guard !ids.isEmpty else { return }
        selectedTrackIDs = []
        pauseDocument()
        perform { $0.deleteTracks(ids) }
        documentTimeMS = min(documentTimeMS, lastDocumentTimeMS)
        documentMomentChanged()
    }

    /// The tracks a menu on `id` acts on: the picked ones when it is one of
    /// them, otherwise just it.
    func tracksActedOn(from id: UUID) -> [UUID] {
        guard selectedTrackIDs.contains(id) else { return [id] }
        let order = document?.timelineTracks.map(\.id) ?? []
        return order.filter { selectedTrackIDs.contains($0) }
    }

    // MARK: Changing them

    func addTrack(_ kind: DocumentTrack.Kind, at index: Int? = nil) {
        var made: UUID?
        // Nothing on screen is in the hand that picked the menu row, so its
        // click is no reason to build it all in one pass (`perform`).
        catchUpOnTheNextPassOnAVideo()
        perform { made = $0.addTrack(kind, at: index) }
        guard let made else { return }
        // Where the edit is drawn in pieces (`catchUpOnTheNextPassOnAVideo`),
        // the new row comes a pass after it and the pick a pass after that:
        // the panel letting go of what it showed, in the frame the row is
        // built, held a 50 track timeline 20 ms (2026-11-24).
        guard isCatchingUpOnTheNextPass else { return holdTracks([made]) }
        let held = (selectedLayerID, multiSelectedLayerIDs, selectedTrackIDs)
        Task { @MainActor [weak self] in
            for _ in 0..<3 { await NextRunLoopPass.start() }
            // A tall timeline's new row is bare room first, and built a couple
            // of frames later: the pick waits for that frame to be over too.
            if let self, self.timelineRowChores.arriving == made {
                for _ in 0..<20 where self.timelineRowChores.arriving == made {
                    try? await Task.sleep(for: .milliseconds(8))
                }
                try? await Task.sleep(for: .milliseconds(32))
            }
            // Nothing else picked, and the track not taken back, meanwhile.
            guard let self, held == (self.selectedLayerID, self.multiSelectedLayerIDs, self.selectedTrackIDs),
                  self.document?.track(id: made) != nil else { return }
            self.holdTracks([made])
        }
    }

    // MARK: The sound inside a track's clips

    /// The rows holding the switches of the sound inside a track's clips,
    /// which has no header of its own to wear them.
    private func clipSoundRows(onTrack id: UUID) -> [DocumentTrack] {
        (document?.soundRowIDs(ofTrack: id) ?? []).compactMap { document?.track(id: $0) }
    }

    func trackHasClipSound(_ id: UUID) -> Bool { !clipSoundRows(onTrack: id).isEmpty }

    func clipSoundIsMuted(onTrack id: UUID) -> Bool { clipSoundRows(onTrack: id).contains(where: \.isMuted) }

    func clipSoundIsSolo(onTrack id: UUID) -> Bool { clipSoundRows(onTrack: id).contains(where: \.isSolo) }

    /// Mute or unmute all of it in one step to undo, so rows that disagree
    /// end up agreeing.
    func toggleClipSoundMuted(onTrack id: UUID) {
        let muted = !clipSoundIsMuted(onTrack: id)
        let rows = clipSoundRows(onTrack: id).map(\.id)
        perform { document in rows.forEach { document.updateTrack($0) { $0.isMuted = muted } } }
        documentMomentChanged()
    }

    func toggleClipSoundSolo(onTrack id: UUID) {
        let solo = !clipSoundIsSolo(onTrack: id)
        let rows = clipSoundRows(onTrack: id).map(\.id)
        perform { document in rows.forEach { document.updateTrack($0) { $0.isSolo = solo } } }
        documentMomentChanged()
    }

    /// The clips keep their pictures and lose their sound, in one step to undo.
    func deleteClipSound(onTrack id: UUID) {
        let rows = clipSoundRows(onTrack: id).map(\.id)
        guard !rows.isEmpty else { return }
        pauseDocument()
        perform { $0.deleteTracks(rows) }
        documentMomentChanged()
    }

    func beginRenamingTrack(_ id: UUID) {
        selectedTrackIDs = [id]
        renamingTrackID = id
    }

    func renameTrack(_ id: UUID, to name: String) {
        renamingTrackID = nil
        guard document?.track(id: id)?.name != name.trimmingCharacters(in: .whitespacesAndNewlines)
        else { return }
        perform { $0.renameTrack(id, to: name) }
    }

    func toggleTrackHidden(_ id: UUID) { perform { $0.updateTrack(id) { $0.isHidden.toggle() } } }
    func toggleTrackMuted(_ id: UUID) {
        perform { $0.updateTrack(id) { $0.isMuted.toggle() } }
        documentMomentChanged()
    }
    func toggleTrackSolo(_ id: UUID) {
        perform { $0.updateTrack(id) { $0.isSolo.toggle() } }
        documentMomentChanged()
    }
    func toggleTrackLocked(_ id: UUID) { perform { $0.updateTrack(id) { $0.isLocked.toggle() } } }

    func deleteTrack(_ id: UUID) {
        selectedTrackIDs.remove(id)
        perform { $0.deleteTrack(id) }
        documentTimeMS = min(documentTimeMS, lastDocumentTimeMS)
        documentMomentChanged()
    }

    /// Let go of a track carried by its header: it lands, the stack follows,
    /// and it is the picked track, in one step to undo.
    func moveTrack(_ id: UUID, _ landing: TrackLanding) {
        guard var preview = document, preview.moveTrack(id, landing) else { return }
        perform { $0.moveTrack(id, landing) }
        holdTracks([id])
    }

    /// Gather the tracks a menu acts on into a group.
    func groupTracks(from id: UUID) {
        let ids = tracksActedOn(from: id)
        perform { _ = $0.groupTracks(ids) }
    }

    /// Group the picked tracks: the menu's command, and what a walk asks for.
    var canGroupPickedTracks: Bool { !selectedTrackIDs.isEmpty }
    func groupPickedTracks() {
        guard let first = document?.timelineTracks.map(\.id).first(where: selectedTrackIDs.contains)
        else { return }
        groupTracks(from: first)
    }

    func ungroupTracks(_ groupID: UUID) {
        collapsedTrackGroupIDs.remove(groupID)
        perform { $0.ungroupTracks(groupID) }
    }

    func renameTrackGroup(_ id: UUID, to name: String) {
        renamingTrackID = nil
        guard document?.trackGroups.first(where: { $0.id == id })?.name
                != name.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        perform { $0.renameTrackGroup(id, to: name) }
    }

    func toggleTrackGroupCollapsed(_ id: UUID) {
        if collapsedTrackGroupIDs.contains(id) {
            collapsedTrackGroupIDs.remove(id)
        } else {
            collapsedTrackGroupIDs.insert(id)
        }
    }

    // MARK: Carrying a clip between tracks

    /// The clip in hand has been carried to `pointerY` in the tracks' own
    /// space, having travelled `travelledY` up or down since it was grabbed.
    ///
    /// A clip only leaves its track once it has been carried clearly up or
    /// down, so a sideways slide started near the top of a lane never makes a
    /// track by accident.
    func updateClipTrackDrop(pointerY: CGFloat, travelledY: CGFloat) {
        // A box's pick with zooms or keys in it keeps its tracks: what is
        // carried is a stretch of the edit, not clips to rearrange.
        guard let session = clipBarDrag, case .body = session.grab, session.extras.isEmpty,
              abs(travelledY) >= 8 else {
            if clipTrackDrop != nil { clipTrackDrop = nil }
            return
        }
        let rows = TrackDropRow.joiningSoundRows(trackDropRows.values.sorted { $0.minY < $1.minY },
                                                 of: document?.timelineTracks ?? [])
        let drop = TrackDrop.resolve(y: pointerY, rows: rows).map { resolved -> TrackDrop in
            // A place between two rows ON SCREEN, said as a place in the whole
            // list of tracks, which also holds any a folded group hides.
            guard case .newTrack(let at) = resolved else { return resolved }
            // A row the document does not have yet (the one ⌥ copies are
            // shown lifted onto) is passed over for the next one it has.
            let order = document?.timelineTracks.map(\.id) ?? []
            if at < rows.count,
               let index = rows[at...].lazy.compactMap({ order.firstIndex(of: $0.trackID) }).first {
                return .newTrack(at: index)
            }
            if let last = rows.last, let index = order.firstIndex(of: last.trackID) {
                return .newTrack(at: index + 1)
            }
            return .newTrack(at: order.count)
        }
        setClipTrackDrop(drop)
    }

    /// Aim the clip in hand at a track, or at a new one, or back at its own.
    func setClipTrackDrop(_ drop: TrackDrop?) {
        guard let session = clipBarDrag, var document, let drop else {
            if clipTrackDrop != nil { clipTrackDrop = nil }
            return
        }
        if !session.along.isEmpty, !session.copies.isEmpty {
            let result = severalCopiesTrackDrop(drop, session: session, in: document)
            if clipTrackDrop != result { clipTrackDrop = result }
            return
        }
        // A copy carried out with ⌥ is not in the document yet, so it is asked
        // about in the document as shown. Its home is the track of the clip it
        // came out of, and aiming it there means let it land at home, going up
        // onto a new track over it where home is busy (`liftClipsOffOverlaps`)
        // rather than refusing.
        let home = session.copies.first.flatMap { document.trackID(ofClip: $0.original) }
        if !session.copies.isEmpty { document = withDraggedClipBar(document) }
        let id = session.layerID
        let result: ClipTrackDrop?
        if !session.along.isEmpty, session.copies.isEmpty {
            // Several picked clips: every one goes the same number of tracks,
            // and if any of them cannot land, none of them change track.
            let home = document.trackID(ofClip: id).map { TrackDrop.onto($0) }
            let along = Array(session.along.keys), byMS = session.landing.movedMS
            result = drop == home ? nil
                : ClipTrackDrop(target: drop,
                                allowed: document.canMoveClips(along, carrying: id, to: drop, byMS: byMS),
                                landings: document.clipsCarryLandings(along, carrying: id, to: drop, byMS: byMS)) {
                    document.clipsMoveRefusal(along, carrying: id, to: drop, byMS: byMS)
                }
            if clipTrackDrop != result { clipTrackDrop = result }
            return
        }
        switch drop {
        case .onto(let track):
            result = track == document.trackID(ofClip: id) || track == home ? nil
                : ClipTrackDrop(target: drop,
                                allowed: document.canPlace(id, onTrack: track,
                                                           atInMS: session.landing.clipStartMS)) {
                    document.placementRefusal(id, onTrack: track, atInMS: session.landing.clipStartMS)
                }
        case .newTrack:
            result = ClipTrackDrop(target: drop, allowed: !document.isClipOnLockedTrack(id)) {
                document.lockRefusal(ofClip: id)
            }
        }
        if clipTrackDrop != result { clipTrackDrop = result }
    }

    /// Several copies carried out with ⌥, aimed at `drop`: the same rule as
    /// several clips moved, every copy going the same number of tracks, asked
    /// of the document with the copies where the hand has them. Shown there
    /// over the clips they came out of and never lifted, so the tracks are the
    /// document's own and the originals, which stay, are what a copy can meet.
    /// Aimed back at their own track, or at the row they are shown lifted
    /// onto, the copies land at home as they always have.
    private func severalCopiesTrackDrop(_ drop: TrackDrop, session: ClipBarDragSession,
                                        in document: PhotonzDocument) -> ClipTrackDrop? {
        let placed = documentWithCopiesPlaced(session, in: document, withSound: false)
        let hand = session.layerID
        if case .onto(let track) = drop,
           placed.track(id: track) == nil || track == placed.trackID(ofClip: hand) {
            return nil
        }
        let along = Array(session.along.keys)
        return ClipTrackDrop(target: drop,
                             allowed: placed.canMoveClips(along, carrying: hand, to: drop),
                             landings: placed.clipsCarryLandings(along, carrying: hand, to: drop)) {
            placed.clipsMoveRefusal(along, carrying: hand, to: drop)
        }
    }

    /// `document` with every copy of an ⌥ drag over the clip it came out of,
    /// starting where the hand has it. Without its sound when asked only
    /// where it would land, so a copy's sound never adds a row to count.
    func documentWithCopiesPlaced(_ session: ClipBarDragSession, in document: PhotonzDocument,
                                  withSound: Bool) -> PhotonzDocument {
        var placed = document
        for copy in session.copies {
            var layer = copy.layer
            if !withSound { layer.soundDetached = true }
            placed.placeClipCopy(layer, over: copy.original, atInMS: session.copyStartMS(copy))
        }
        return placed
    }

    /// Let go of several picked clips carried onto a track with `id` in the
    /// hand: the slide and every change of track are one step to undo.
    func landClips(_ id: UUID, along: [UUID], movedMS: Int, on drop: ClipTrackDrop) {
        perform { $0.moveClips(along, carrying: id, to: drop.target, byMS: movedMS) }
        if let track = document?.trackID(ofClip: id) { selectedTrackIDs = [track] }
    }

    /// Let go of a clip that was carried onto a track: the slide and the change
    /// of track are one step to undo.
    func landClip(_ id: UUID, atInMS inMS: Int, moved: Bool, on drop: ClipTrackDrop) {
        perform { document in
            if moved { document.moveClip(id, toInMS: inMS) }
            switch drop.target {
            case .onto(let track): document.moveClip(id, toTrack: track)
            case .newTrack(let at): document.moveClipToNewTrack(id, at: at)
            }
        }
        if let track = document?.trackID(ofClip: id) { selectedTrackIDs = [track] }
    }

    /// Every lane lit with clips in the hand, said the way a walk names them:
    /// a track's name where a clip lands, with ` red` where one is refused,
    /// and `new track at top`, `new track at bottom` or `new track over V1`
    /// where one would be made.
    var clipTrackDropLanes: [String] {
        guard let drop = clipTrackDrop, let tracks = document?.timelineTracks else { return [] }
        var lanes = tracks.compactMap { track in
            drop.lights(track: track.id).map { $0 ? track.name : "\(track.name) red" }
        }
        for at in drop.newTrackPlaces.sorted() {
            lanes.append(at <= 0 ? "new track at top"
                : at >= tracks.count ? "new track at bottom"
                : "new track over \(tracks[at].name)")
        }
        return lanes
    }

    /// What the capsule adds while a clip is carried over the tracks: where
    /// it goes, or why it may not (`ClipPlacementRefusal.reading`).
    var clipTrackDropReading: String? {
        guard let drop = clipTrackDrop else { return nil }
        if let refusal = drop.refusal { return refusal.reading }
        switch drop.target {
        case .onto(let id):
            let name = document?.track(id: id)?.name ?? "track"
            return drop.allowed ? "to \(name)" : "no room on \(name)"
        case .newTrack:
            return drop.allowed ? "to a new track" : nil
        }
    }

    /// Whether a clip sits on a locked track, which is every gesture on it
    /// turned off.
    func isClipLocked(_ layerID: UUID) -> Bool {
        shownDocument?.isClipOnLockedTrack(layerID) ?? false
    }
}

/// The pick as the timeline's rows share it out (`TrackPickShare`).
struct TimelinePickShares {
    let primary: UUID?
    let multi: Set<UUID>
    let pickedTracks: Set<UUID>
    let tracksInHand: Set<UUID>
    /// The one picked layer the header's key diamond keys (`keyLayer`).
    let keyLayer: UUID?

    func share(of row: TimelineTrackRowModel) -> TrackPickShare {
        TrackPickShare(track: row.track.id, clips: row.clips.map(\.layerID), linked: row.linked.map(\.layerID),
                       primary: primary, multi: multi, pickedTracks: pickedTracks, tracksInHand: tracksInHand,
                       keyLayer: keyLayer)
    }
}
