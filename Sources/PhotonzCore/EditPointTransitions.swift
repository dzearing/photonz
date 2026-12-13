import CoreGraphics
import Foundation

// A transition on the cut between two clips (`docs/design/video-transitions.md`).
//
// A cut inside one clip already carried transitions (`ClipTransitions.swift`).
// This is the cut an editor actually makes: one clip ends on a track and the
// next starts on the same millisecond (`comp-video.html` §02, the edit point).
// Everything that decides what a cut can afford is the same arithmetic, asked
// of the last piece of the outgoing clip and the first piece of the incoming
// one, so the two kinds of cut read, draw and refuse alike.
//
// **Only while the two clips meet.** The transition is written on the arriving
// clip, and it is drawn only while that clip's start is the end of another on
// the same picture track. Part them and nothing is drawn; butt them again and
// it is back, the way a join's transition travels with its piece.

/// Where a cut is: a join between two pieces of one clip, or the edit point
/// between two clips on one track.
public enum TimelineCutPlace: Hashable, Sendable {
    /// Inside one clip, named by the piece that arrives at it.
    case join(clip: UUID, index: Int)
    /// Between two clips, named by the clip that ends and the one that starts.
    case edit(outgoing: UUID, incoming: UUID)

    /// The layer the cut belongs to for picking: the clip itself for a join,
    /// the arriving clip for an edit point.
    public var arrivingClip: UUID {
        switch self {
        case .join(let clip, _): clip
        case .edit(_, let incoming): incoming
        }
    }
}

/// One cut anywhere on the timeline, with what it can afford worked out and
/// the names the panel shows for its two sides: each side's clip, as its bar
/// on the timeline names it.
public struct DocumentCut: Hashable, Sendable {
    public let place: TimelineCutPlace
    /// Where the cut is on the DOCUMENT's clock, the number the ruler shows.
    public let atMS: Int
    /// The arithmetic: spare either side, what is on it, what it can take.
    public let cut: ClipCut
    public let outgoingName: String
    public let incomingName: String
}

extension PhotonzDocument {

    // MARK: - Reading a cut

    /// The cut at a place, or nil where there is none: a join index a clip
    /// does not have, or two clips that do not meet on one picture track.
    public func documentCut(at place: TimelineCutPlace) -> DocumentCut? {
        switch place {
        case let .join(clip, index):
            guard let layer = layer(id: clip), let start = layer.time?.inMS,
                  let cut = layer.clipPieces?.cut(at: index) else { return nil }
            // Both sides are named by the clip, the name both bars carry on
            // the timeline; the panel's Out and In say which side is which.
            return DocumentCut(place: place, atMS: start + cut.atMS, cut: cut,
                               outgoingName: layer.name, incomingName: layer.name)
        case let .edit(outgoing, incoming):
            guard let cut = editPointCut(outgoing: outgoing, incoming: incoming),
                  let out = layer(id: outgoing), let into = layer(id: incoming) else { return nil }
            return DocumentCut(place: place, atMS: cut.atMS, cut: cut,
                               outgoingName: out.name, incomingName: into.name)
        }
    }

    /// The edit point between two clips as a cut: the last piece of the one
    /// going out against the first piece of the one coming in, each with the
    /// recording it still has past its edge. Its `atMS` is on the document's
    /// clock, since the two sides have no clock in common.
    public func editPointCut(outgoing: UUID, incoming: UUID) -> ClipCut? {
        guard let trackID = trackID(ofClip: incoming),
              track(id: trackID)?.kind == .video,
              editPoints(onTrack: trackID).contains(where: {
                  $0.outgoing == outgoing && $0.incoming == incoming
              }),
              let out = layer(id: outgoing), let into = layer(id: incoming) else { return nil }
        return Self.editPointCut(outgoing: out, incoming: into)
    }

    /// The cut between two clips that meet at an edit point.
    private static func editPointCut(outgoing out: Layer, incoming into: Layer) -> ClipCut? {
        guard let outPieces = out.clipPieces, let inPieces = into.clipPieces,
              let last = outPieces.pieces.last, var first = inPieces.piece(at: 0),
              let at = out.time?.outMS, let start = into.time?.inMS else { return nil }
        // The hold is the gap, read off the timeline rather than trusted from
        // what was written: a held clip dragged back against the other still
        // meets it, and holds nothing.
        first.transitionIn = into.arrivalTransition.map {
            var read = ClipTransition(kind: $0.kind, lengthMS: $0.lengthMS, alignment: $0.alignment,
                                      holdMS: start - at, curve: $0.curve, direction: $0.direction,
                                      motionBlur: $0.motionBlur, match: $0.match)
            read.sound = $0.sound
            return read
        }
        let sameFile = out.movie != nil && out.movie?.id == into.movie?.id
        return ClipCut(index: 0, atMS: at, outgoing: last, incoming: first,
                       spareAfterOutMS: outPieces.trimEndRange(ofPiece: outPieces.count - 1)?.out,
                       // A clip with nothing recorded in it (a title, words, a
                       // shape) is drawn, so it has frames before its start
                       // for as long as anyone wants, as it has after its end.
                       spareBeforeInMS: into.holdsMedia
                           ? inPieces.trimStartRange(ofPiece: 0)?.out.map { abs($0) } : nil,
                       readsOneRecording: sameFile)
    }

    // MARK: - Writing one

    /// Put a transition on a cut, or take one off with nil.
    ///
    /// **Refused rather than shortened**, exactly as a join's is: a length the
    /// cut cannot pay for is the caller's to clamp, with
    /// `ClipCut.longestMS(of:)`, before asking. Nothing moves either way.
    @discardableResult
    public mutating func setTransition(_ transition: ClipTransition?, at place: TimelineCutPlace) -> Bool {
        switch place {
        case let .join(clip, index):
            return setClipTransition(clip, atCut: index, to: transition)
        case let .edit(outgoing, incoming):
            guard let cut = editPointCut(outgoing: outgoing, incoming: incoming) else { return false }
            if let transition {
                guard transition.lengthMS >= ClipTransition.shortestMS,
                      transition.lengthMS <= cut.longestMS(for: transition) else { return false }
            }
            guard transition != cut.transition else { return false }
            // **A hold is an insert.** The black is real time, so everything
            // from the cut on moves along by the difference, on every track,
            // the way a freeze does (`rippleTime`); and a hold taken away, by
            // a shorter hold, a dissolve or a hard cut, takes its time back.
            let was = cut.transition?.holdMS ?? 0
            let now = transition?.holdMS ?? 0
            if now != was { rippleTime(atMS: cut.atMS, byMS: now - was, exceptLayer: nil) }
            updateLayer(id: incoming) { $0.arrivalTransition = transition }
            return true
        }
    }

    // MARK: - Holding on a dip's colour

    /// Whether the dip on a cut can hold on its colour. Between two clips
    /// always; at a join inside one clip too, when the clip is one a cut can
    /// be made between: on a picture track, and not inside a group.
    public func canHoldOnColour(at place: TimelineCutPlace) -> Bool {
        guard let transition = documentCut(at: place)?.cut.transition,
              !transition.kind.needsOverlap else { return false }
        guard case let .join(clip, _) = place else { return true }
        guard layers.contains(where: { $0.id == clip }), layer(id: clip)?.holdsMedia == true,
              let trackID = trackID(ofClip: clip) else { return false }
        return track(id: trackID)?.kind == .video
    }

    /// Hold the dip on a cut on its colour for `holdMS`, answering where the
    /// cut is afterwards, or nil where nothing changed.
    ///
    /// **Inside one clip the pieces butt, so there is no gap to hold in.** A
    /// hold asked for there cuts the clip in two at the join, the way
    /// Premiere's blade leaves two clips, and the hold is the gap that opens
    /// between them (`setTransition(_:at:)` for an edit point). All of it is
    /// one edit, so one undo puts the one clip back.
    @discardableResult
    public mutating func holdOnColour(_ holdMS: Int, at place: TimelineCutPlace) -> TimelineCutPlace? {
        guard canHoldOnColour(at: place),
              let existing = documentCut(at: place)?.cut.transition else { return nil }
        let hold = max(0, holdMS)
        guard hold != existing.holdMS else { return nil }
        var held = ClipTransition(kind: existing.kind, lengthMS: existing.lengthMS,
                                  alignment: existing.alignment, holdMS: hold, curve: existing.curve,
                                  direction: existing.direction, motionBlur: existing.motionBlur,
                                  match: existing.match)
        held.sound = existing.sound
        guard case let .join(clip, index) = place else {
            return setTransition(held, at: place) ? place : nil
        }
        var trial = self
        guard let tail = trial.breakClip(clip, atCut: index) else { return nil }
        let edit = TimelineCutPlace.edit(outgoing: clip, incoming: tail)
        guard trial.setTransition(held, at: edit) else { return nil }
        self = trial
        return edit
    }

    /// Cut a clip into two clips at one of its joins: the pieces before it
    /// stay on this clip, the rest go to a new clip of the same name that
    /// starts where the join was, on the same track, arriving with whatever
    /// was on the join. Answers the new clip.
    mutating func breakClip(_ id: UUID, atCut index: Int) -> UUID? {
        guard let layer = layer(id: id), let time = layer.time,
              let pieces = layer.clipPieces, pieces.cutIndices.contains(index) else { return nil }
        let atMS = time.inMS + pieces.startMS(ofPiece: index)
        let arriving = pieces.pieces[index].transitionIn
        let head = ClipPieces(pieces: Array(pieces.pieces[..<index]), sourceLengthMS: pieces.sourceLengthMS)
        var rest = Array(pieces.pieces[index...])
        rest[0].transitionIn = nil
        let tail = ClipPieces(pieces: rest, sourceLengthMS: pieces.sourceLengthMS)
        // The copy has to land on the clip's own track, which it only does
        // once the tracks are written down.
        materializeTracks()
        guard let copy = duplicateLayer(id: id) else { return nil }
        updateLayer(id: id) { $0.setClipPieces(head) }
        updateLayer(id: copy.id) { clip in
            clip.name = layer.name
            clip.time = clip.time?.moved(toInMS: atMS)
            clip.setClipPieces(tail)
            clip.arrivalTransition = arriving
        }
        return copy.id
    }

    // MARK: - What is on screen

    /// Whether any clip carries a transition on the cut it arrives at, which
    /// is nearly never: the one question every frame asks before any of the
    /// work below.
    var hasEditPointTransitions: Bool { treeFacts.arrivals }

    /// A transition between two clips running at a moment: which clip is on
    /// screen, which one is borrowed beside it, and where in its recording the
    /// borrowed one is reading.
    struct EditPointMoment {
        let onScreen: UUID
        let borrowed: UUID
        let onScreenIsOutgoing: Bool
        let transition: ClipTransition
        let progress: Double
        let dipAmount: Double
        /// Where the borrowed clip reads, running past its own edge into the
        /// spare. Nil for a dip, which borrows nothing, and for a clip with no
        /// recording, which has no frame to read.
        let borrowedSourceMS: Int?
        /// Inside a dip's hold, where neither clip is playing and all there is
        /// on screen is its colour.
        var isHolding = false
        /// For a match cut, what it carries and how far through it is on
        /// plain time.
        var matching: MatchCutMoment?
    }

    /// Every edit point carrying a transition, in layer order: the clip
    /// arriving with it, the one it meets, and the cut between them. Found
    /// once per document and kept until its layers or tracks change
    /// (`DocumentDerived.swift`), since every frame drawn and every moment a
    /// playing clock looks ahead to asks.
    func editPointTransitions() -> [DocumentDerived.EditPointTransition] {
        guard hasEditPointTransitions else { return [] }
        return derived.answer(\.editPointTransitions) {
            let arriving = layers.indices.filter { layers[$0].arrivalTransition != nil }
            var tracks: Set<UUID> = []
            for index in arriving { if let track = trackID(ofClip: layers[index].id) { tracks.insert(track) } }
            // Each clip to the edit point it arrives at, only ever one; a
            // track only shows a picture's cuts.
            var arrivals: [UUID: UUID] = [:]
            for track in trackLayout().tracks where track.kind == .video && tracks.contains(track.id) {
                for point in editPoints(onTrack: track.id) where arrivals[point.incoming] == nil {
                    arrivals[point.incoming] = point.outgoing
                }
            }
            let places = topLevelIndex
            return arriving.compactMap { index in
                let incoming = layers[index].id
                guard let outgoing = arrivals[incoming], let out = places[outgoing],
                      let cut = Self.editPointCut(outgoing: layers[out], incoming: layers[index])
                else { return nil }
                return DocumentDerived.EditPointTransition(incoming: incoming, outgoing: outgoing, cut: cut)
            }
        }
    }

    /// Every transition between two clips running at `ms`. At most one per
    /// clip: a transition may not reach past the middle of either side.
    func editPointMoments(atMS ms: Int) -> [EditPointMoment] {
        var moments: [EditPointMoment] = []
        for found in editPointTransitions() {
            let cut = found.cut
            guard found.spanMS.contains(ms), let drawn = found.drawn,
                  let incoming = layer(id: found.incoming),
                  let outgoing = layer(id: found.outgoing) else { continue }
            let outgoingOnScreen = ms < cut.atMS + drawn.holdMS
            var source: Int?
            if drawn.kind.needsOverlap {
                source = outgoingOnScreen
                    ? readingOn(incoming, atMS: ms)
                    : readingOn(outgoing, atMS: ms)
            }
            moments.append(EditPointMoment(
                onScreen: outgoingOnScreen ? outgoing.id : incoming.id,
                borrowed: outgoingOnScreen ? incoming.id : outgoing.id,
                onScreenIsOutgoing: outgoingOnScreen, transition: drawn,
                progress: ClipTransition.shownProgress(atMS: ms, cutAtMS: cut.atMS, drawn),
                dipAmount: ClipTransition.shownDipAmount(atMS: ms, cutAtMS: cut.atMS, drawn),
                borrowedSourceMS: source,
                isHolding: ms >= cut.atMS && ms < cut.atMS + drawn.holdMS,
                matching: drawn.matchingMoment(atMS: ms, cutAtMS: cut.atMS)))
        }
        return moments
    }

    /// Where a clip's recording is at a moment it is NOT on screen for, just
    /// either side of its own stretch: its first piece reading early, or its
    /// last running on. Never outside the recording.
    private func readingOn(_ clip: Layer, atMS ms: Int) -> Int? {
        guard clip.movie != nil || clip.merged != nil, let time = clip.time,
              let pieces = clip.clipPieces else { return nil }
        let index = ms < time.inMS ? 0 : pieces.count - 1
        guard let piece = pieces.piece(at: index) else { return nil }
        let raw = piece.sourceMS(atOffsetMS: ms - time.inMS - pieces.startMS(ofPiece: index),
                                 runningOn: true)
        guard let length = pieces.sourceLengthMS else { return max(0, raw) }
        return min(max(0, raw), length)
    }

    /// The frames the borrowed clips need fetched at a moment.
    func editPointFrameRequests(atMS ms: Int) -> [MovieFrameRequest] {
        editPointMoments(atMS: ms).flatMap { moment -> [MovieFrameRequest] in
            guard let source = moment.borrowedSourceMS,
                  let borrowed = layer(id: moment.borrowed) else { return [] }
            // A merged clip borrowed reads early or late into what it holds.
            if let merged = borrowed.merged {
                return merged.document(canvasSize: canvasSize, pixelScale: pixelScale)
                    .movieFrames(atTimeMS: source)
            }
            guard let movie = borrowed.movie else { return [] }
            let frame = movie.frameSourceMS(atSourceMS: source)
            return [MovieFrameRequest(layerID: Layer.transitionPartnerID(of: moment.onScreen),
                                      movie: movie, sourceMS: frame,
                                      ref: movie.frameRef(atSourceMS: frame))]
        }
    }

    /// Where a dip between two clips puts its colour: in the shot's own shape
    /// (nil) when the two sit alike, and over the whole picture when they do
    /// not. A panel in each one's shape jumped from the outgoing shot's box to
    /// the incoming one's on the cut, a blink as hard as a cut (2026-11-29,
    /// `a-transition-carries-every-layer-out-smoothly-no`).
    private func dipBox(_ shown: PhotonzDocument, _ moment: EditPointMoment) -> CGRect? {
        guard let here = shown.layers.first(where: { $0.id == moment.onScreen }),
              let there = shown.layers.first(where: { $0.id == moment.borrowed }),
              !here.sitsLike(there) else { return nil }
        return CGRect(origin: .zero, size: canvasSize)
    }

    /// `shown` with every transition between two clips running at `ms` drawn
    /// into it: the clip on screen replaced where it stands by the pictures
    /// the transition is made of. `shown` is this document already drawn at
    /// `ms`, so both clips carry their look at that moment.
    func withEditPointTransitionsDrawn(_ shown: PhotonzDocument, atMS ms: Int,
                                       framesInHand: MovieFramesInHand?) -> PhotonzDocument {
        let moments = editPointMoments(atMS: ms)
        guard !moments.isEmpty else { return shown }
        var shown = shown
        for moment in moments {
            guard let index = shown.layers.firstIndex(where: { $0.id == moment.onScreen }) else { continue }
            // In the hold neither clip is on screen: the colour stands where
            // the outgoing one did, as big as it was, unless it was switched
            // off by hand or its track was.
            if moment.isHolding, let hex = moment.transition.kind.dipColorHex {
                guard layer(id: moment.onScreen)?.isVisible == true,
                      !layersOffScreenByTrack().contains(moment.onScreen) else { continue }
                shown.layers[index] = shown.layers[index].underDip(1)
                shown.layers.insert(shown.layers[index].dipPanel(hex: hex, amount: 1,
                                                                 over: dipBox(shown, moment),
                                                                 blend: moment.transition.kind.dipBlend),
                                    at: index + 1)
                continue
            }
            guard shown.layers[index].isVisible else { continue }
            let onScreen = shown.layers[index]
            if let hex = moment.transition.kind.dipColorHex {
                shown.layers[index] = onScreen.underDip(moment.dipAmount)
                shown.layers.insert(onScreen.dipPanel(hex: hex, amount: moment.dipAmount,
                                                      over: dipBox(shown, moment),
                                                      blend: moment.transition.kind.dipBlend), at: index + 1)
                continue
            }
            // Switched off by hand, the borrowed clip is not borrowed.
            guard layer(id: moment.borrowed)?.isVisible == true,
                  let other = shown.layers.first(where: { $0.id == moment.borrowed }) else { continue }
            var content = other.content
            var recording: MovieRef?
            if let source = moment.borrowedSourceMS, let movie = other.movie {
                content = .image(movie.frameRef(atSourceMS: source, holding: framesInHand,
                                                within: other.playedSourceFrames))
                recording = movie
            } else if let source = moment.borrowedSourceMS, other.merged != nil {
                content = other.mergedContent(atInnerMS: source, canvasSize: canvasSize,
                                              pixelScale: pixelScale, framesInHand: framesInHand)
            }
            let borrowed = other.transitionPartner(standingFor: moment.onScreen, showing: content, of: recording)
            let pair = moment.onScreenIsOutgoing ? (onScreen, borrowed) : (borrowed, onScreen)
            let transition = moment.transition
            // The space a move in depth opens up is filled with the two shots,
            // blurred and dimmed, unless the edit draws a picture of its own
            // under them (`depthTransitionDrawn`).
            // The borrowed clip is switched on to be drawn from, wherever it
            // sits, so it is not a picture of the edit's own.
            let opens = shown.layers[..<index].contains { $0.id != moment.borrowed && $0.drawsAPicture }
                ? nil : canvasSize
            func pictures(at progress: Double, _ matching: MatchCutMoment?) -> [Layer] {
                Layer.transitionDrawn(transition.kind, progress: progress, outgoing: pair.0, incoming: pair.1,
                                      direction: transition.direction, canvas: opens, matching: matching)
            }
            var drawn = pictures(at: moment.progress, moment.matching)
            if transition.motionBlur {
                drawn = Layer.smearedTransition(drawn, atMS: ms, projection: projection,
                                                kind: transition.kind) { other in
                    editPointMoments(atMS: other).first { $0.onScreen == moment.onScreen || $0.borrowed == moment.borrowed }
                        .map { pictures(at: $0.progress, $0.matching) }
                }
            }
            shown.layers.replaceSubrange(index...index, with: drawn)
        }
        return shown
    }
}
