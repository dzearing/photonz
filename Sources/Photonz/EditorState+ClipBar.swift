import AppKit
import Foundation
import PhotonzCore

// Cutting, arranging and retiming on the timeline (`ClipBarDrag.swift`,
// `docs/design/video-surface.md` §10.4).
//
// The bar in the timeline is where a recording is cut about, and this is the
// thin layer between the hand and the arithmetic. Everything that decides a
// number lives in `PhotonzCore`; everything here is about which clip, which
// piece, and making a whole drag one step to undo.
//
// The three things a person does, and where each one is:
//
//  - **Cut.** The playhead is the cut line. B splits the clip under it, ⌫
//    throws the piece you are on away and the join closes. No blade to pick up
//    and no mode to get out of: you were already looking at the frame.
//  - **Trim.** Every edge on the bar can be dragged and every one of them
//    follows the hand (`ClipBarDrag`). Nothing is thrown away, so an edge
//    pulled in can always be pulled back out.
//  - **Arrange.** A piece can be picked up and dropped somewhere else in the
//    order, with the place it would land drawn while you hold it.
extension EditorState {

    // MARK: Which clip, and which piece of it

    /// The clip the timeline's edits act on: the one picked when it occupies
    /// time, else the topmost thing with time under the playhead.
    ///
    /// The same rule Trim uses, for the same reason: in a just-opened
    /// recording there is one clip and the playhead is on it, so cutting needs
    /// no click first.
    var clipInHandID: UUID? {
        document?.clipToTrim(pickedLayerID: selectedLayerID, atTimeMS: documentTimeMS)
    }

    /// Its pieces, as the document has them.
    var clipInHandPieces: ClipPieces? {
        guard let id = clipInHandID else { return nil }
        return document?.layer(id: id)?.clipPieces
    }

    /// Which piece the edits act on: the one picked, else the one the playhead
    /// is standing on. A person watching a frame and pressing ⌫ means that
    /// frame's piece, and asking them to click it first would be asking them
    /// to say twice what they have already said once.
    var clipPieceInHand: Int? {
        guard let id = clipInHandID, let pieces = clipInHandPieces,
              let time = document?.layer(id: id)?.time else { return nil }
        if let picked = selectedClipPieceIndex, picked < pieces.count { return picked }
        return pieces.pieceIndex(atMS: documentTimeMS - time.inMS)
    }

    /// The piece itself, for a surface that wants to read it rather than edit
    /// it: the Time section reads its length, its speed and its silence
    /// straight off it (`SpeedInspector`).
    var clipPieceInHandPiece: ClipPiece? {
        guard let index = clipPieceInHand else { return nil }
        return clipInHandPieces?.piece(at: index)
    }

    /// Pick a piece. Picking one picks its clip too, so the panel and the
    /// timeline are talking about the same thing.
    ///
    /// `aPassLater` is for an edit that picks the piece it made (a cut, a
    /// hold): on a video the piece's ring and its rows in the panel follow a
    /// pass after the edit, while every command sees the pick at once
    /// (`pickPieceAPassLater`).
    func selectClipPiece(layerID: UUID, index: Int?, aPassLater: Bool = false) {
        if selectedLayerID != layerID { selectLayer(layerID) }
        // ...and lets go of a cut picked on the same clip, as picking a cut
        // lets go of the piece. Kept, the panel went on showing the cut's
        // Edit point and Transition with the ring round the piece.
        if selectedClipCutIndex != nil { selectedClipCutIndex = nil }
        // Written only when it moves: `@Observable` tells every reader about a
        // write whether or not the value changed.
        if aPassLater {
            pickPieceAPassLater(index)
        } else if selectedClipPieceIndex != index {
            selectedClipPieceIndex = index
        }
    }

    /// Put the Trim tool down before cutting, because the two cannot both be
    /// true of the same bar.
    ///
    /// A trim session lays the clip out at its FULL length so the spare at
    /// each end can be seen, and cutting a bar that is being shown at a length
    /// it does not have would put the cut in the wrong place.
    ///
    /// A session nobody has touched is simply dropped. One whose handles HAVE
    /// been moved is committed instead: that trim is a thing the person did,
    /// and it lands as its own history step before the cut lands as another.
    func endTrimBeforeCutting() {
        guard let session = trimSession else { return }
        session.isChanged ? commitTrim() : cancelTrim()
    }

    /// How near a drop has to land to catch on an edge already on the
    /// timeline. A share of the document rather than a fixed number of
    /// milliseconds, so it is about the same few points of travel whether the
    /// recording is eight seconds or eight minutes.
    ///
    /// Nought with snapping switched off: the hand puts it anywhere.
    var clipSnapMS: Int { isTimelineSnapping ? max(16, documentLengthMS / 150) : 0 }

    /// S, or the magnet: snapping off, or back on. A drag in the hand picks
    /// the change up at once, from where the hand already is.
    func toggleTimelineSnapping() {
        isTimelineSnapping.toggle()
        guard var session = clipBarDrag else { return }
        session.drag = session.drag.snapping(withinMS: clipSnapMS)
        session.landing = session.drag.landing(byMS: session.handMS)
        clipBarDrag = session
        rerender()
    }

    // MARK: Cutting

    /// Whether the playhead is somewhere a cut would mean anything: inside a
    /// clip, and not already on one of its joins.
    var canSplitClipAtPlayhead: Bool {
        guard Experiments.shared.cutRecordingEnabled, documentHasTime,
              let id = clipInHandID, let time = document?.layer(id: id)?.time,
              let pieces = clipInHandPieces else { return false }
        guard documentTimeMS > time.inMS, documentTimeMS < time.outMS,
              // A clip on a locked track is not cut (`DocumentTracks.swift`).
              !isClipLocked(id) else { return false }
        var trial = pieces
        return trial.split(atMS: documentTimeMS - time.inMS)
    }

    /// B, and Video ▸ Split at Playhead. One clip becomes two pieces of the
    /// same clip, both reading the same recording.
    func splitClipAtPlayhead() {
        endTrimBeforeCutting()
        guard canSplitClipAtPlayhead, let id = clipInHandID else { return }
        // A cut made while it plays leaves it playing, the way Final Cut's
        // Blade and Premiere's Add Edit do (Next): stopping cost the person a
        // pause they did not ask for, and every blade a 20 ms pass of the main
        // thread waiting on the window server as play stopped (6 minute
        // reference edit, 2026-11-22).
        if !Experiments.shared.bladeKeepsPlayingEnabled { pauseDocument() }
        // From a right click on the picture or the scrubber too, in View
        // mode: the cut is on the tracks, so the window becomes the editor.
        switchToEditForAnEdit()
        perform { $0.splitClip(id, atMS: documentTimeMS) }
        // **The piece you are left holding is the one BEFORE the cut**, and
        // the model does not decide that — the surface does.
        //
        // It is chosen for the job people actually come here for: getting rid
        // of a fumble in the middle of a take. Cut where it starts, cut where
        // it ends, and the second cut leaves you holding exactly the bad bit,
        // so ⌫ throws it away with no click in between. Picking the half after
        // the cut instead would cost a click on every single one of those.
        // Cutting the dead air off an end does not need this at all: the bar's
        // own ends are draggable, and dragging one throws nothing away.
        if let time = document?.layer(id: id)?.time,
           let landed = document?.layer(id: id)?.clipPieces?
               .pieceIndex(atMS: documentTimeMS - time.inMS - 1) {
            selectClipPiece(layerID: id, index: landed, aPassLater: true)
        }
        // Playing, the clock's next step does this anyway, and doing it here
        // as well drew the same moment twice in the cut's own frame.
        if !clockDrawsTheNextMoment { documentMomentChanged() }
    }

    /// Whether ⌫ means "throw this piece away" rather than "delete this
    /// layer".
    ///
    /// It takes an explicitly PICKED piece, never the one the playhead happens
    /// to be standing on. ⌫ already means delete the layer, and a key that
    /// silently means something else because of where the playhead is would be
    /// the most expensive surprise in the app. Cutting hands you the piece
    /// after the cut, so the common job — two cuts and throw the middle away —
    /// still costs no clicks.
    var canDeleteClipPieceInHand: Bool {
        guard Experiments.shared.cutRecordingEnabled, documentHasTime,
              let id = clipInHandID, selectedLayerID == id,
              let index = selectedClipPieceIndex,
              let pieces = clipInHandPieces,
              // A clip on a locked track keeps every piece (`DocumentTracks.swift`).
              !isClipLocked(id) else { return false }
        return pieces.canRemove(at: index)
    }

    /// ⌫ on a piece of a clip: this piece goes and the join closes, and the
    /// same stretch comes out of everything else, so the captions, titles and
    /// sounds after it slide back with the picture and the ones for what was
    /// thrown away go with it (`StretchRemoval.swift`). One undo step.
    func deleteClipPieceInHand() {
        endTrimBeforeCutting()
        guard canDeleteClipPieceInHand, let id = clipInHandID,
              let index = selectedClipPieceIndex else { return }
        pauseDocument()
        let landing = document?.layer(id: id)?.clipPieces?.startMS(ofPiece: index) ?? 0
        let start = document?.layer(id: id)?.time?.inMS ?? 0
        perform { $0.rippleDeleteClipPiece(id, at: index) }
        // The playhead lands on the join the delete just closed, which is the
        // frame that now plays where the thrown-away piece used to start.
        selectClipPiece(layerID: id, index: nil)
        documentTimeMS = min(max(0, start + landing), lastDocumentTimeMS)
        documentMomentChanged()
    }

    /// Clip ▸ Repeat Piece: the picked piece of the clip in hand, else the
    /// one under the playhead. Nil for a held frame, which holds as long as
    /// you like already, and on a locked track.
    var pieceToRepeat: (layerID: UUID, piece: Int)? {
        guard documentHasTime, let id = clipInHandID, !isClipLocked(id),
              let layer = document?.layer(id: id), let time = layer.time, let pieces = layer.clipPieces,
              let index = selectedClipPieceIndex ?? pieces.pieceIndex(atMS: documentTimeMS - time.inMS),
              pieces.piece(at: index)?.isHeld == false else { return nil }
        return (id, index)
    }

    func repeatPieceInHand() {
        guard let found = pieceToRepeat else { return }
        repeatPiece(layerID: found.layerID, piece: found.piece)
    }

    /// A piece played again straight after itself, every stem with it, the
    /// rest of its track moved along (`repeatClipPiece`). One undo step; the
    /// copy is left in hand, so pressing again plays it a third time.
    func repeatPiece(layerID: UUID, piece index: Int) {
        endTrimBeforeCutting()
        pauseDocument()
        perform { _ = $0.repeatClipPiece(layerID, at: index) }
        selectClipPiece(layerID: layerID, index: index + 1)
        documentMomentChanged()
    }

    var canHoldFrameAtPlayhead: Bool {
        guard Experiments.shared.cutRecordingEnabled, documentHasTime,
              let id = clipInHandID, let time = document?.layer(id: id)?.time else { return false }
        return time.contains(ms: documentTimeMS)
    }

    /// Hold on the frame under the playhead. It drops onto the timeline as an
    /// ordinary piece, which is the whole point: a freeze is not a special
    /// object, it is a piece whose in and out are the same frame.
    func holdFrameAtPlayhead(forMS length: Int = ClipPieces.defaultHoldMS) {
        endTrimBeforeCutting()
        guard canHoldFrameAtPlayhead, let id = clipInHandID else { return }
        pauseDocument()
        perform { $0.holdFrame(id, atMS: documentTimeMS, forMS: length, push: holdPushChoice) }
        if let time = document?.layer(id: id)?.time,
           let held = document?.layer(id: id)?.clipPieces?.pieceIndex(atMS: documentTimeMS - time.inMS) {
            selectClipPiece(layerID: id, index: held, aPassLater: true)
        }
        documentMomentChanged()
    }

    /// What the hold in hand pushes, or nil where the piece in hand is one
    /// that plays (`HoldPush.swift`).
    var holdPushInHand: HoldPush? { clipPieceInHandPiece?.holdPush }

    /// What the Time section's pair of choices is showing: the hold in hand
    /// where there is one, else what the next hold will do. One control, two
    /// jobs, and never ambiguous — a hold is either in your hand or it is not.
    var shownHoldPush: HoldPush { holdPushInHand ?? holdPushChoice }

    func canSetHoldPush(_ push: HoldPush) -> Bool {
        guard Experiments.shared.cutRecordingEnabled, documentHasTime else { return false }
        return shownHoldPush != push
    }

    /// Say what a hold pushes.
    ///
    /// With a hold in your hand it changes THAT hold, there and then, and the
    /// rest of the document moves under it. With no hold in your hand it is
    /// what the next freeze will do, remembered for the window, so the person
    /// who wants the voice to run on says so once rather than once per freeze.
    func setHoldPush(_ push: HoldPush) {
        endTrimBeforeCutting()
        guard canSetHoldPush(push) else { return }
        holdPushChoice = push
        guard holdPushInHand != nil, let id = clipInHandID,
              let index = clipPieceInHand else { return }
        pauseDocument()
        perform { $0.setHoldPush(id, ofPiece: index, to: push) }
        selectClipPiece(layerID: id, index: index)
        documentTimeMS = min(documentTimeMS, lastDocumentTimeMS)
        documentMomentChanged()
    }

    /// Where this layer runs under a hold that pushed the picture alone, for
    /// the marks the timeline draws on its bar (`HoldPush.swift`).
    func holdDrifts(forLayer id: UUID) -> [HoldDrift] {
        guard Experiments.shared.cutRecordingEnabled else { return [] }
        return shownDocument?.holdDrifts(forLayer: id) ?? []
    }

    /// The same, for a clip's own bar (`shownDocument(forClip:)`).
    func holdDrifts(onBarOf id: UUID) -> [HoldDrift] {
        guard Experiments.shared.cutRecordingEnabled else { return [] }
        return shownDocument(forClip: id)?.holdDrifts(forLayer: id) ?? []
    }

    /// The document one clip's bar is drawn from.
    ///
    /// The document as the hand has it while that clip is in a bar drag, or a
    /// trim or a caption word drag is running; the document itself for every
    /// other bar while somebody else's is dragged. Nothing a bar drag does
    /// reaches a clip it does not have in hand (the ruler is held, see
    /// `withDraggedClipBar`), and reading the shown document would tie every
    /// bar on the timeline to every move of the one that is being dragged.
    func shownDocument(forClip id: UUID) -> PhotonzDocument? {
        if trimSession == nil, captionWordDrag == nil, speedStopDrag?.layerID != id,
           !clipBarInHandIDs.contains(id) { return document }
        return shownDocument
    }

    /// What is being held at the moment the canvas is drawing, or nil while the
    /// picture is playing. The canvas says so on the picture
    /// (`EditorView.heldFrameBadge`), because a picture that has stopped moving
    /// while the clock carries on looks exactly like one that has stalled.
    var heldFrameNow: HeldFrame? {
        guard Experiments.shared.cutRecordingEnabled, documentHasTime else { return nil }
        return document?.heldFrame(atTimeMS: documentTimeMS)
    }

    /// How long the held piece in hand is on screen for, or nil where the piece
    /// in hand is one that plays.
    var holdLengthInHand: Int? {
        guard let piece = clipPieceInHandPiece, piece.isHeld else { return nil }
        return piece.lengthMS
    }

    func canSetHoldLength(_ ms: Int) -> Bool {
        guard Experiments.shared.cutRecordingEnabled, documentHasTime,
              let current = holdLengthInHand else { return false }
        return current != ms
    }

    /// Hold the frame in hand for a chosen length. Everything after it moves
    /// along, exactly as it does when the hold's own end is dragged on the
    /// timeline — this is the same edit, reached by clicking rather than by
    /// dragging.
    func setHoldLengthInHand(_ ms: Int) {
        endTrimBeforeCutting()
        guard canSetHoldLength(ms), let id = clipInHandID,
              let index = clipPieceInHand else { return }
        pauseDocument()
        perform { $0.setHoldLength(id, ofPiece: index, toMS: ms) }
        selectClipPiece(layerID: id, index: index)
        documentTimeMS = min(documentTimeMS, lastDocumentTimeMS)
        documentMomentChanged()
    }

    // MARK: Retiming

    /// The speeds on offer, which live in the model beside everything else a
    /// speed means, so the menu and the panel offer the same list
    /// (`ClipSpeed.stops`).
    static var clipSpeeds: [Int] { ClipSpeed.stops }

    /// What the piece in hand is playing at, or nil where there is no piece to
    /// ask about. A held frame answers nil: it reads no stretch of the
    /// recording, so it has no speed. The Time section reads the piece itself
    /// through `clipPieceInHandPiece`, so it can say "a held frame" rather
    /// than showing nothing at all.
    var clipSpeedInHand: Int? {
        guard let pieces = clipInHandPieces, let index = clipPieceInHand,
              let piece = pieces.piece(at: index), !piece.isHeld else { return nil }
        return piece.speedPercent
    }

    /// Whether there is anything to retime at all, which is what decides
    /// whether the Time section is in the panel.
    ///
    /// Any clip with time under it, cut or not: an uncut recording is one
    /// piece and one piece can be sped up. That is looser than Transition next
    /// to it, which needs a join, and it is right: retiming is the first thing
    /// somebody does to a recording, long before they cut one.
    var canRetimeAClip: Bool {
        Experiments.shared.cutRecordingEnabled && documentHasTime
            && clipPieceInHandPiece != nil
    }

    func canSetClipSpeed(_ percent: Int) -> Bool {
        guard Experiments.shared.cutRecordingEnabled, documentHasTime,
              let current = clipSpeedInHand else { return false }
        // One speed for the whole piece replaces its stops, the same one too.
        return current != percent || clipPieceInHandPiece?.speedRamp != nil
    }

    /// Speed a stretch up or slow it down. The piece keeps the frames it reads
    /// and changes how long they take, so everything after it moves along.
    ///
    /// **Its sound goes with it**, at the same rate, because the sound is part
    /// of the piece rather than a separate thing to keep in step
    /// (`ClipPiece.soundRatePercent`) — and past double speed or below half it
    /// stops rather than squealing, which the panel says in words before and
    /// after you pick it (`ClipSpeedSound`).
    func setClipSpeedInHand(_ percent: Int) {
        endTrimBeforeCutting()
        guard canSetClipSpeed(percent), let id = clipInHandID,
              let index = clipPieceInHand else { return }
        pauseDocument()
        perform { $0.setClipSpeed(id, ofPiece: index, percent: percent) }
        selectClipPiece(layerID: id, index: index)
        documentTimeMS = min(documentTimeMS, lastDocumentTimeMS)
        documentMomentChanged()
    }

    // MARK: A bar under the hand

    /// Take hold of an edge, a piece or the bar itself. `copying` is ⌥ held
    /// as the hand took hold of a piece or the bar: what moves is a copy, and
    /// the clip stays where it was (`ClipDragCopy.swift`).
    ///
    /// `ripple` is ⌘ held as an edge was taken hold of: Premiere's ripple
    /// trim, where everything after the edit follows the edge
    /// (`RippleEdgeDrag.swift`). Ignored for a grab that cannot ripple.
    func beginClipBarDrag(layerID: UUID, grab: ClipBarGrab, copying: Bool = false,
                          ripple: Bool = false) {
        guard clipBarDragCalledOff == nil else { return }
        endTrimBeforeCutting()
        guard let document, let layer = document.layer(id: layerID),
              let time = layer.time, let pieces = layer.clipPieces,
              // Nothing on a locked track moves (`DocumentTracks.swift`).
              !document.isClipOnLockedTrack(layerID) else { return }
        pauseDocument()
        clipTrackDrop = nil
        if copying, beginCopyingClipBarDrag(layerID: layerID, grab: grab, in: document) { return }
        // A bar taken hold of while it is one of several picked clips carries
        // the others along, Premiere's way, so the pick survives the press.
        let along = grab == .body ? clipsCarriedAlong(with: layerID, in: document) : [:]
        // Taking hold of a bar picks its clip, and taking hold of a piece
        // picks that piece, so the panel is talking about what is in the hand.
        if case .carry(let piece) = grab {
            selectClipPiece(layerID: layerID, index: piece)
        } else if selectedLayerID != layerID, along.isEmpty {
            selectLayer(layerID)
        }
        let drag = ClipBarDrag(grab: grab, pieces: pieces, clipStartMS: time.inMS,
                               // The music's beats and bars too, Final
                               // Cut's way (`MusicSnap.swift`).
                               others: document.clipBarEdges(excluding: Set(along.keys).union([layerID]),
                                                             playheadMS: documentTimeMS, music: musicGrid),
                               snapWithinMS: clipSnapMS,
                               startIsFree: layer.startIsFree,
                               alongStartsMS: Array(along.values))
        clipBarDrag = ClipBarDragSession(layerID: layerID, grab: grab, drag: drag,
                                         landing: drag.landing(byMS: 0),
                                         heldTimelineMS: max(1, document.documentDurationMS),
                                         ripple: ripple && drag.ripples,
                                         along: along,
                                         // A box's zooms and keys come too
                                         // (`EditorState+TrackRange`).
                                         extras: grab == .body
                                            ? boxExtrasCarried(moving: Set(along.keys).union([layerID]))
                                            : TimelineBoxExtras())
        if let session = clipBarDrag, !session.extras.isEmpty {
            clipBarDrag?.extrasRoom = document.boxExtrasRoom(session.extras)
        }
        watchForClipBarEscape()
    }

    /// ⌥ held as a bar or a piece was taken hold of: a copy comes out of it
    /// and follows the hand, Premiere's way and the canvas's, and the clip it
    /// came out of never moves. A piece of a cut clip comes out as a clip of
    /// its own; a bar that is one of several picked brings a copy of each.
    ///
    /// The copies are made now, so each has one id from the grab to the let
    /// go: the timeline draws it as a bar of its own while it travels, and the
    /// same layer is what lands. False where there is nothing to copy, and the
    /// press is then the plain drag it would have been without ⌥.
    private func beginCopyingClipBarDrag(layerID: UUID, grab: ClipBarGrab,
                                         in document: PhotonzDocument) -> Bool {
        let piece: Int?
        switch grab {
        case .body: piece = nil
        case .carry(let index): piece = index
        case .clipStart, .seam: return false
        }
        guard let copy = document.clipDragCopy(of: layerID, piece: piece),
              let time = copy.time, let pieces = copy.clipPieces else { return false }
        var copies = [ClipBarCopySource(original: layerID, layer: copy)]
        var along: [UUID: Int] = [:]
        if piece == nil {
            for (id, start) in clipsCarriedAlong(with: layerID, in: document) {
                guard let other = document.clipDragCopy(of: id) else { continue }
                copies.append(ClipBarCopySource(original: id, layer: other))
                along[other.id] = start
            }
        }
        // The originals stay where they are, so unlike a slide the copy can
        // catch on them: let go of it just after the clip it came out of and
        // it lands touching it.
        let drag = ClipBarDrag(grab: .body, pieces: pieces, clipStartMS: time.inMS,
                               others: document.clipBarEdges(excluding: Set<UUID>(), playheadMS: documentTimeMS,
                                                             music: musicGrid),
                               snapWithinMS: clipSnapMS, startIsFree: copy.startIsFree,
                               alongStartsMS: Array(along.values))
        clipBarDrag = ClipBarDragSession(layerID: copy.id, grab: .body, drag: drag,
                                         landing: drag.landing(byMS: 0),
                                         heldTimelineMS: max(1, document.documentDurationMS),
                                         along: along, copies: copies,
                                         // A box's zooms and keys are copied
                                         // too (`EditorState+TrackRange`).
                                         copyExtras: piece == nil
                                            ? boxExtrasCarried(moving: Set(copies.map(\.original)))
                                            : TimelineBoxExtras())
        watchForClipBarEscape()
        refreshClipBarCopyCursor(optionHeld: true)
        return true
    }

    /// The other picked clips a bar carries along, each with where it
    /// started: every picked clip on the timeline with times of its own and
    /// not on a locked track, when the bar in the hand is one of them.
    private func clipsCarriedAlong(with layerID: UUID, in document: PhotonzDocument) -> [UUID: Int] {
        guard multiSelectedLayerIDs.contains(layerID) else { return [:] }
        let onTimeline = Set(document.timelineClipLayers.map(\.id))
        var along: [UUID: Int] = [:]
        for id in multiSelectedLayerIDs where id != layerID && onTimeline.contains(id) {
            guard let start = document.layer(id: id)?.time?.inMS,
                  !document.isClipOnLockedTrack(id) else { continue }
            along[id] = start
        }
        return along
    }

    /// A press on a clip with Track Select Forward in hand: the clip and
    /// everything after it picked, and the lot taken hold of, so the same
    /// press can carry on into a drag (`TimelineTrackSelect`).
    func beginTrackSelectForwardDrag(layerID: UUID, onItsTrackOnly: Bool) {
        clearKeySelection()
        selectClipsForward(from: layerID, onItsTrackOnly: onItsTrackOnly)
        beginClipBarDrag(layerID: layerID, grab: .body)
    }

    /// Premiere's Track Select Forward: pick the clip and every clip that
    /// starts at or after it, on every track, or on its own track with ⇧.
    func selectClipsForward(from layerID: UUID, onItsTrackOnly: Bool) {
        guard let picked = document?.clipsForward(from: layerID, onItsTrackOnly: onItsTrackOnly),
              !picked.isEmpty else { return }
        selectLayers(Set(picked))
    }

    /// The hand moved. Nothing is written down: the strip and the canvas both
    /// read the landing, so the picture follows at once and the whole drag is
    /// still one step to undo.
    /// `free` is ⌘ held: nothing catches while it is down, and letting it go
    /// part way brings the magnets back from where the hand already is.
    func updateClipBarDrag(byMS delta: Int, free: Bool = false) {
        guard var session = clipBarDrag else { return }
        // A ripple was asked for with ⌘, so ⌘ is not also a release from the
        // magnets: Premiere's ripple snaps as any trim does.
        let free = free && !session.ripple
        session.handMS = delta
        session.landing = (free ? session.drag.snapping(withinMS: 0) : session.drag).landing(byMS: delta)
        // A box's zooms and keys go as far as the one with least room, and
        // the clips stop with them, so nothing in the pick is left behind.
        if !session.extras.isEmpty, !session.extrasRoom.contains(session.landing.movedMS) {
            let held = min(max(session.landing.movedMS, session.extrasRoom.lowerBound), session.extrasRoom.upperBound)
            session.landing = session.drag.snapping(withinMS: 0).landing(byMS: held)
        }
        // Copies of a box's zooms and keys land only where every one of them
        // fits, and the copied clips stop there with them: the nearest spot,
        // or where they started when there is none.
        if !session.copyExtras.isEmpty, let document {
            let wanted = session.landing.movedMS
            let fit = document.boxExtrasCopyShift(session.copyExtras, nearest: wanted) ?? 0
            if fit != wanted {
                session.landing = session.drag.snapping(withinMS: 0).landing(byMS: fit)
            }
            if session.landing.movedMS != fit { session.landing = session.drag.landing(byMS: 0) }
        }
        clipBarDrag = session
        rerender()
    }

    /// Where the hand is during a drag on a bar, for the timeline's edges
    /// (`TimelineEdgeScroll`): across the lanes, and down the tracks' own
    /// space for a clip that can be carried to another track. `handMS` and
    /// `travelledY` are what the hand itself has moved; held near an edge the
    /// timeline scrolls, and the clip goes on by as far as it has scrolled.
    func clipBarDragHand(laneX: CGFloat, contentY: CGFloat?, handMS: Int, travelledY: CGFloat,
                         free: Bool = false) {
        guard clipBarDrag != nil else { return }
        timelineEdgeScroll.follow(.init(laneX: laneX, contentY: contentY), editor: self) { [weak self] scroll in
            guard let self, self.clipBarDrag != nil else { return false }
            self.updateClipBarDrag(byMS: handMS + Int(scroll.pannedMS.rounded()), free: free)
            if let y = scroll.hand?.contentY {
                self.updateClipTrackDrop(pointerY: y, travelledY: travelledY + scroll.scrolledY)
            }
            return true
        }
    }

    /// How far the timeline has scrolled under the drag in hand, in whole
    /// milliseconds: what a drag read as a travel adds to its own.
    var timelineEdgePannedMS: Int { Int(timelineEdgeScroll.pannedMS.rounded()) }

    /// Let go: one step for undo covering the whole drag.
    func commitClipBarDrag() {
        timelineEdgeScroll.end()
        stopWatchingForClipBarEscape()
        dragCarriesBoxPick = false
        guard let session = clipBarDrag else { return }
        clipBarDrag = nil
        carriedCaptionCueID = nil
        let landing = session.landing
        let id = session.layerID
        if !session.copies.isEmpty {
            landClipBarCopies(session)
            refreshClipBarCopyCursor(optionHeld: ClipPiecesBar.optionHeld)
            documentTimeMS = min(documentTimeMS, lastDocumentTimeMS)
            documentMomentChanged()
            return
        }
        switch session.grab {
        case .clipStart where session.drag.startIsFree:
            // Nothing behind it to trim into, so this edge is simply the moment
            // the layer arrives: it lands where the hand left it and the far
            // end does not move (`TitleTime.moveLayerStart`).
            guard landing.movedMS != 0 else { break }
            perform { $0.moveLayerStart(id, toMS: landing.clipStartMS) }
        case .clipStart where session.ripple, .seam where session.ripple:
            // ⌘: the clip trims and everything after the edit follows it, on
            // every unlocked track, as one step (`RippleEdgeDrag.swift`).
            guard landing.movedMS != 0 else { break }
            perform { $0.rippleTrimClipEdge(id, session.grab, byMS: landing.movedMS) }
        case .clipStart:
            // Pulled out over the clip before it on its track, it covers what
            // it now lies over (`overwriteUnder`), so the two meet at a cut.
            guard landing.movedMS != 0 else { break }
            perform {
                $0.trimClipStart(id, ofPiece: 0, byMS: landing.movedMS)
                $0.overwriteUnder(id)
            }
        case .seam(let after) where session.drag.pieces.piece(at: after)?.isHeld == true:
            // A freeze's end is its length: the clips after it on its track
            // (or on every track, for a freeze of every track) come with it,
            // so it never runs over the next clip (`HoldPush.swift`).
            guard landing.movedMS != 0, let was = session.drag.pieces.piece(at: after)?.lengthMS else { break }
            perform { $0.setHoldLength(id, ofPiece: after, toMS: was + landing.movedMS) }
        case .seam(let after):
            guard landing.movedMS != 0 else { break }
            perform {
                $0.trimClipEnd(id, ofPiece: after, byMS: landing.movedMS)
                $0.overwriteUnder(id)
            }
        case .body where !session.extras.isEmpty:
            // A box's pick: its clips and the zooms and keys beside them, all
            // by the same time on the tracks they are on, as one step.
            clipTrackDrop = nil
            guard landing.movedMS != 0 else { break }
            let extras = session.extras
            var landed = extras
            perform { doc in
                if session.along.isEmpty {
                    doc.moveClip(id, toInMS: landing.clipStartMS)
                } else {
                    doc.moveClips([id] + Array(session.along.keys), byMS: landing.movedMS)
                }
                landed = doc.shiftBoxExtras(extras, byMS: landing.movedMS)
            }
            noteBoxExtrasLanded(landed)
        case .body where !session.along.isEmpty:
            // Several picked clips: all of them by the same amount, and the
            // same number of tracks up or down where they were carried there,
            // one step.
            if let drop = clipTrackDrop {
                clipTrackDrop = nil
                let along = Array(session.along.keys)
                if drop.allowed, document?.canMoveClips(along, carrying: id, to: drop.target,
                                                        byMS: landing.movedMS) == true {
                    landClips(id, along: along, movedMS: landing.movedMS, on: drop)
                    break
                }
            }
            guard landing.movedMS != 0 else { break }
            perform { doc in
                let moved = [id] + Array(session.along.keys)
                doc.moveClips(moved, byMS: landing.movedMS)
                for clip in moved { doc.overwriteUnder(clip, sparing: Set(moved)) }
            }
        case .body:
            // Carried onto another track, or onto a new one between two: the
            // slide and the change of track land as one step.
            if let drop = clipTrackDrop {
                clipTrackDrop = nil
                if drop.allowed {
                    landClip(id, atInMS: landing.clipStartMS, moved: landing.movedMS != 0, on: drop)
                    break
                }
            }
            guard landing.movedMS != 0 else { break }
            // Slid over another clip on its own track, it covers what it now
            // lies over, Premiere's overwrite: two clips on one track never
            // sit on top of each other with no cut between them.
            perform {
                $0.moveClip(id, toInMS: landing.clipStartMS)
                $0.overwriteUnder(id)
            }
        case .carry(let piece):
            guard let to = landing.dropIndex else { break }
            perform { $0.moveClipPiece(id, from: piece, to: to) }
            selectClipPiece(layerID: id, index: to)
        }
        documentTimeMS = min(documentTimeMS, lastDocumentTimeMS)
        documentMomentChanged()
    }

    /// Escape, or a drag that went nowhere. Costs nothing, because nothing was
    /// written.
    func cancelClipBarDrag() {
        timelineEdgeScroll.end()
        stopWatchingForClipBarEscape()
        dragCarriesBoxPick = false
        clipTrackDrop = nil
        guard clipBarDrag != nil else { return }
        clipBarDrag = nil
        carriedCaptionCueID = nil
        refreshClipBarCopyCursor(optionHeld: ClipPiecesBar.optionHeld)
        documentMomentChanged()
    }

    /// Let go of copies carried out with ⌥: each lands where the hand left it,
    /// the one in the hand onto the track it was carried to, all as one step
    /// to undo, and the copies are what is picked afterwards.
    ///
    /// A copy let go where it was lifted from would sit exactly over the clip
    /// it came out of, which nobody means, so that drag leaves nothing.
    private func landClipBarCopies(_ session: ClipBarDragSession) {
        let drop = clipTrackDrop
        clipTrackDrop = nil
        let landing = session.landing
        let toTrack = drop.flatMap { $0.allowed ? $0.target : nil }
        guard landing.movedMS != 0 || toTrack != nil else { return }
        var landed: [UUID] = []
        var copiedExtras: TimelineBoxExtras?
        var pointerTracks: [UUID: PointerTrack] = [:]
        for clip in session.copyExtras.zooms.keys {
            pointerTracks[clip] = recordedPointerTrack(ofClip: clip)
        }
        perform { document in
            for copy in session.copies
            where document.placeClipCopy(copy.layer, over: copy.original, atInMS: session.copyStartMS(copy)) {
                landed.append(copy.layer.id)
            }
            // A box's zooms and keys beside the clips, copied by as much.
            if !session.copyExtras.isEmpty {
                copiedExtras = document.copyBoxExtras(session.copyExtras, byMS: landing.movedMS,
                                                      pointerTracks: pointerTracks)
            }
            switch toTrack {
            case let target? where !session.along.isEmpty:
                // Several copies change track by the rule several clips moved
                // do (`ClipsAcrossTracks.swift`); refused, they land at home.
                document.moveClips(Array(session.along.keys), carrying: session.layerID, to: target)
            case .onto(let track): document.moveClip(session.layerID, toTrack: track)
            case .newTrack(let at): document.moveClipToNewTrack(session.layerID, at: at)
            case nil: break
            }
            // A copy never covers what was already cut: one let go over
            // something on its own track goes up onto a new track over it.
            document.liftClipsOffOverlaps(landed)
        }
        if landed.count > 1 {
            selectLayers(Set(landed))
        } else if let copy = landed.first {
            selectLayer(copy)
        }
        // The copies are the pick now, the zooms' and keys' with the clips'.
        if let copiedExtras, !copiedExtras.isEmpty, !landed.isEmpty {
            boxExtras = copiedExtras
            boxExtrasOwner = boxPickOwnerNow
        }
        if let track = document?.trackID(ofClip: session.layerID),
           track != document?.trackID(ofClip: session.copies[0].original) {
            selectedTrackIDs = [track]
        }
    }

    // MARK: The copy badge

    /// The pointer came onto a clip's bar, or left it. `key` names the piece,
    /// since the pointer crosses from one piece to the next and the two halves
    /// of that can arrive in either order.
    ///
    /// Nothing on the timeline says a drag can leave a copy behind, so the
    /// badged pointer is the whole invitation, as it is on the canvas: hold ⌥
    /// over a clip and the cursor answers before anything is pressed.
    func clipBarHover(_ key: String, layerID: UUID, inside: Bool) {
        if inside { clipBarHovered[key] = layerID } else { clipBarHovered[key] = nil }
        var optionHeld = ClipPiecesBar.optionHeld
        #if PHOTONZ_PLAYTEST
        // A walk's pointer holds its keys somewhere a hover can read them.
        optionHeld = optionHeld || PlaytestPointer.restingModifiers.contains(.option)
        #endif
        refreshClipBarCopyCursor(optionHeld: optionHeld)
    }

    /// The pointer came onto an edge grip, or left it. ⌘ down while it is on
    /// one gives the grip the ripple look (`ClipPiecesBar.gripRipples`), and
    /// the same watch the copy badge uses tells it when ⌘ comes and goes.
    func clipBarGripHover(_ key: String, inside: Bool) {
        if inside { clipBarGripHovered.insert(key) } else { clipBarGripHovered.remove(key) }
        var commandHeld = ClipPiecesBar.commandHeld
        #if PHOTONZ_PLAYTEST
        commandHeld = commandHeld || PlaytestPointer.restingModifiers.contains(.command)
        #endif
        noteClipBarCommand(commandHeld)
        watchForClipBarCopyKeys()
    }

    /// Whether an edge grip wears the ripple look right now: the same answer
    /// `ClipPiecesBar.gripRipples` draws from, for a walk to read.
    var clipRippleLookShown: Bool {
        if let session = clipBarDrag { return session.ripple }
        return clipBarCommandHeld && !clipBarGripHovered.isEmpty
    }

    /// Whether ⌘ is down, written only when it changes so a grip is not
    /// redrawn at every key the watch sees.
    private func noteClipBarCommand(_ held: Bool) {
        if clipBarCommandHeld != held { clipBarCommandHeld = held }
    }

    /// The watch on ⌥ and on the pointer, armed while the pointer is over a
    /// clip's bar or a copy is in the hand, and taken down otherwise.
    private func watchForClipBarCopyKeys() {
        let wanted = !clipBarHovered.isEmpty || !clipBarGripHovered.isEmpty
            || clipBarDrag?.copies.isEmpty == false
        if wanted, clipBarCopyCursorWatch == nil {
            clipBarCopyCursorWatch = NSEvent.addLocalMonitorForEvents(
                matching: [.flagsChanged, .mouseMoved, .leftMouseDragged, .cursorUpdate]) { [weak self] event in
                if event.type == .flagsChanged {
                    self?.noteClipBarCommand(event.modifierFlags.contains(.command))
                    self?.refreshClipBarCopyCursor(optionHeld: event.modifierFlags.contains(.option))
                } else {
                    self?.reassertClipBarCopyCursor()
                }
                return event
            }
        } else if !wanted, let watch = clipBarCopyCursorWatch {
            NSEvent.removeMonitor(watch)
            clipBarCopyCursorWatch = nil
        }
    }

    /// Put the badge back on top. The views under the pointer hand it their
    /// own cursor on every move and every cursor update, in the same turn the
    /// badge went up, so it is set again once they have had their say.
    ///
    /// And again a frame or two later. The hover that raised the badge also
    /// redraws the timeline, and the display pass after that redraw has
    /// AppKit re-read the cursor under the pointer from SwiftUI's tracking
    /// areas, which answer with the arrow. That pass lands 30 to 50ms on,
    /// either side of the next main-queue turn, and no event monitor sees it,
    /// so with only the one re-set the arrow won about one time in five and
    /// stayed until the pointer next moved (option-drag-copies-a-clip-walk,
    /// 2026-10-10).
    private func reassertClipBarCopyCursor() {
        guard clipBarCopyCursorShown else { return }
        for delay in [0, 0.1, 0.3] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                if self?.clipBarCopyCursorShown == true { NSCursor.dragCopy.set() }
            }
        }
    }

    /// Badge the pointer while ⌥ is down over a clip that can be copied, and
    /// for the whole of a copy being carried; hand it back otherwise. Pushed
    /// and popped once each, so the timeline's other cursors are untouched.
    func refreshClipBarCopyCursor(optionHeld: Bool) {
        watchForClipBarCopyKeys()
        let overACopyableClip = clipBarHovered.values.contains { !isClipLocked($0) }
        let want = clipBarDrag.map { !$0.copies.isEmpty }
            ?? (optionHeld && overACopyableClip && timelineTool == .select)
        guard want != clipBarCopyCursorShown else { return }
        clipBarCopyCursorShown = want
        if want {
            NSCursor.dragCopy.push()
            // Made current there and then, as the canvas makes its own badge
            // current, rather than waiting on the next cursor update.
            NSCursor.dragCopy.set()
            reassertClipBarCopyCursor()
        } else {
            NSCursor.pop()
        }
    }

    /// Escape, for as long as there is a bar in hand. A key WATCH rather than a
    /// binding, for the reason the timing strip's one is: SwiftUI hands a
    /// gesture no key events at all, so a bar taken hold of could otherwise
    /// only be let go of by finishing the drag and undoing it. It watches
    /// through `HeldDragKeys`, because from macOS 27 AppKit drops a key
    /// pressed during a SwiftUI drag before any event monitor sees it.
    private func watchForClipBarEscape() {
        guard clipBarEscapeWatch == nil else { return }
        clipBarEscapeWatch = HeldDragKeys.watch { [weak self] event in
            guard event.keyCode == 53, let self, clipBarDrag != nil else { return false }
            cancelClipBarDrag()
            holdClipBarOffUntilRelease()
            return true
        }
    }

    /// The gesture Escape called off is still under the hand and goes on
    /// asking to take hold; it gets nothing until the button comes up. The
    /// button coming up is not a key, so an event monitor sees it.
    private func holdClipBarOffUntilRelease() {
        guard clipBarDragCalledOff == nil else { return }
        clipBarDragCalledOff = NSEvent.addLocalMonitorForEvents(matching: .leftMouseUp) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, let watch = self.clipBarDragCalledOff else { return }
                NSEvent.removeMonitor(watch)
                self.clipBarDragCalledOff = nil
            }
            return event
        }
    }

    private func stopWatchingForClipBarEscape() {
        guard let watch = clipBarEscapeWatch else { return }
        HeldDragKeys.stop(watch)
        clipBarEscapeWatch = nil
    }

    /// `document` with the bar under the hand written into it.
    ///
    /// Read by the strip AND by the canvas, which is the whole of "one model,
    /// two views": the bar you are dragging and the frame you are looking at
    /// are the same edit, so a trim shows you the frame it is about to land on
    /// rather than the one you started from.
    func withDraggedClipBar(_ document: PhotonzDocument) -> PhotonzDocument {
        guard let session = clipBarDrag else { return document }
        var document = document
        let landing = session.landing
        // Copies carried out with ⌥ are in the document as shown, over the
        // clips they came out of, so the timeline draws each as a bar of its
        // own and the canvas plays it where the hand has it.
        //
        // Shown without their sound: a copy's sound that needed a track of its
        // own would grow the timeline by a row under the hand, and the dock
        // grows upwards, so every row above it would slide away from the
        // pointer in the middle of a drag. The sound lands with the copy.
        for copy in session.copies {
            var shown = copy.layer
            shown.soundDetached = true
            document.placeClipCopy(shown, over: copy.original, atInMS: copy.layer.time?.inMS ?? 0)
        }
        // A ripple on the end edge shows everything after it following the
        // hand. One on the start edge keeps the clip where it was put, and the
        // bar's far end only closes up when it is let go, so what is after it
        // closes up then too rather than sliding under a bar still drawn long.
        if session.ripple, case .seam = session.grab, landing.movedMS != 0,
           document.rippleTrimClipEdge(session.layerID, session.grab, byMS: landing.movedMS) {
        } else if case .seam(let after) = session.grab, landing.movedMS != 0,
                  let was = session.drag.pieces.piece(at: after), was.isHeld,
                  document.setHoldLength(session.layerID, ofPiece: after, toMS: was.lengthMS + landing.movedMS) {
            // A freeze's end carries its track along under the hand, as it
            // will when it is let go.
        } else {
            document.updateLayer(id: session.layerID) { layer in
                layer.setClipPieces(landing.pieces)
                layer.time = layer.time?.moved(toInMS: landing.clipStartMS)
            }
        }
        // Everything carried along goes by what the bar in the hand went by.
        for (id, start) in session.along {
            document.updateLayer(id: id) { layer in
                layer.time = layer.time?.moved(toInMS: start + landing.movedMS)
            }
        }
        // ...and so do the zooms and keys a box picked beside them.
        if !session.extras.isEmpty { document.shiftBoxExtras(session.extras, byMS: landing.movedMS) }
        // ...or are copied with them.
        if !session.copyExtras.isEmpty { document.copyBoxExtras(session.copyExtras, byMS: landing.movedMS) }
        // A copy over something on its own track is shown on the new track it
        // will land on (`liftClipsOffOverlaps`), rather than hidden under what
        // it covers. That track goes in ABOVE the one the hand is on, so
        // nothing under the pointer moves.
        if !session.copies.isEmpty, landing.movedMS != 0 {
            document.liftClipsOffOverlaps(session.copies.map(\.layer.id))
        }
        // **The ruler is HELD for the length of the drag.** A document that
        // grew to fit the clip being dragged would rescale the ruler under the
        // hand doing the dragging, and the bar would chase the pointer instead
        // of following it — the same bargain `motionStripCycleMS` strikes, and
        // the bug that was really there: sliding a clip two seconds later
        // stretched an eight second timeline to ten while the hand was still
        // down. A clip taken past the end simply runs off the right hand edge
        // until it is let go of, and then the ruler says the new length.
        if document.durationMS != nil { document.durationMS = session.heldTimelineMS }
        return document
    }

    // MARK: What the capsule says

    /// The numbers the drag is making, said in one line over the bar.
    var clipBarReadout: String? {
        guard let session = clipBarDrag else { return nil }
        let landing = session.landing
        switch session.grab {
        case .clipStart where session.ripple:
            return ClipBarCopy.rippling(lengthMS: landing.pieces.piece(at: 0)?.lengthMS ?? 0,
                                        changeMS: -landing.movedMS)
        case .seam(let after) where session.ripple:
            return ClipBarCopy.rippling(lengthMS: landing.pieces.piece(at: after)?.lengthMS ?? 0,
                                        changeMS: landing.movedMS)
        case .clipStart:
            return ClipBarCopy.trimming(pieceNumber: 1, of: landing.pieces.count,
                                        lengthMS: landing.pieces.piece(at: 0)?.lengthMS ?? 0,
                                        changeMS: -landing.movedMS)
        case .seam(let after):
            return ClipBarCopy.trimming(pieceNumber: after + 1, of: landing.pieces.count,
                                        lengthMS: landing.pieces.piece(at: after)?.lengthMS ?? 0,
                                        changeMS: landing.movedMS)
        case .body:
            let moving = session.copies.isEmpty
                ? ClipBarCopy.moving(startMS: landing.clipStartMS, changeMS: landing.movedMS)
                : ClipBarCopy.copying(startMS: landing.clipStartMS, changeMS: landing.movedMS)
            guard let track = clipTrackDropReading else { return moving }
            return "\(moving), \(track)"
        case .carry(let piece):
            guard let to = landing.dropIndex else { return nil }
            return ClipBarCopy.carrying(pieceNumber: piece + 1, toPlace: to + 1,
                                        of: landing.pieces.count)
        }
    }

    /// What it caught on, for the line the strip draws and the words under it.
    var clipBarSnap: MotionStripEdge? { clipBarDrag?.landing.snappedTo }
}

/// A clip's bar in a hand: which clip, which edge, and where it has got to.
///
/// Kept out of the document for the reason the timing drag is: the whole drag
/// has to be one step to undo rather than forty.
struct ClipBarDragSession {
    let layerID: UUID
    let grab: ClipBarGrab
    /// The arithmetic, holding the pieces the clip had when it was grabbed.
    var drag: ClipBarDrag
    var landing: ClipBarDrag.Landing
    /// How far the hand has gone, before any snap: what a landing is worked
    /// out again from when S switches snapping part way through.
    var handMS = 0
    /// How long the document was when the bar was grabbed, held for the length
    /// of the drag so the ruler cannot rescale under the hand.
    let heldTimelineMS: Int
    /// ⌘ held as an edge was taken hold of: a ripple trim, and everything
    /// after the edit follows the edge (`RippleEdgeDrag.swift`).
    var ripple = false
    /// The other picked clips carried along with a `.body` drag, each with
    /// where it started. Empty for a bar dragged on its own.
    var along: [UUID: Int] = [:]
    /// The copies an ⌥ drag carries, each with the clip it came out of. Empty
    /// for every other drag. The one in the hand is `layerID`, and any others
    /// are in `along`.
    var copies: [ClipBarCopySource] = []
    /// The zooms and keys of a box's pick carried with a `.body` drag, on
    /// clips that are not themselves moving. Empty for every other drag.
    var extras = TimelineBoxExtras()
    /// How far those can go, either way, before one meets its clip's end.
    var extrasRoom: ClosedRange<Int> = Int.min...Int.max
    /// The zooms and keys of a box's pick an ⌥ drag copies beside its clips,
    /// on clips that are not themselves copied. Empty for every other drag.
    var copyExtras = TimelineBoxExtras()

    /// Where a copy starts with the hand where it is: the one in the hand
    /// where the landing says, the rest by as much as it went.
    func copyStartMS(_ copy: ClipBarCopySource) -> Int {
        copy.layer.id == layerID ? landing.clipStartMS : (along[copy.layer.id] ?? 0) + landing.movedMS
    }
}

/// A copy an ⌥ drag carries out of a clip (`ClipDragCopy.swift`).
struct ClipBarCopySource {
    /// The clip it came out of, which stays where it is.
    let original: UUID
    /// The copy as it was lifted, starting where what it copies starts.
    let layer: Layer
}
