import Foundation

// One key puts the usual transition on the cut at the playhead.
//
// Premiere's ⌘D and Final Cut's ⌘T: stand on a cut, press the key, and the
// default transition is on it, without a click on the cut or a pick from the
// tiles. ⌘D is Photoshop's Deselect here and the app follows Photoshop for the
// keys a picture uses, so the key is Final Cut's ⌘T, which nothing else in the
// app wanted (`TimelineKeys`).
//
// Everything here is the decision: which cut, what goes on it, and when the
// answer is no. The app turns the answer into one step to undo.

extension ClipTransitionKind {

    /// What the key puts on a cut until somebody picks another: Premiere's and
    /// Final Cut's own default.
    public static let usualDefault: ClipTransitionKind = .dissolve

    /// The default read back off disk. Anything that is not a kind, including
    /// nothing at all, is the usual one: a setting that went missing is not a
    /// reason for the key to stop working.
    public init(storedDefault raw: String?) {
        self = raw.flatMap(ClipTransitionKind.init(rawValue:)) ?? .usualDefault
    }
}

extension ClipCut {

    /// The transition putting `kind` on this cut would write: the length that
    /// is there now, else the usual length for `kind`, never longer than the
    /// pieces either side can hold. Nil only where they are too short.
    ///
    /// It sits where the one there now sits, else across the cut, else on
    /// whichever side has the spare, the first of those where real footage
    /// pays for all of it: a clip dropped from its first frame has nothing
    /// before its in point, and Premiere puts a dissolve there after the cut
    /// rather than refusing it. Where no placement is paid for in full, it
    /// sits where it would have and the edge frames hold for the rest
    /// (`ClipCut.placement`). A dip keeps the hold the cut has; anything else
    /// holds nothing. The curve stays, as the length does: changing what
    /// happens at a cut is not changing how it moves.
    public func fitted(_ kind: ClipTransitionKind) -> ClipTransition? {
        // A length nobody changed follows the kind too, so a dissolve at its
        // usual four tenths turned into a whip pan takes the whip's own.
        let asked = transition.map { $0.lengthMS == $0.kind.defaultLengthMS ? kind.defaultLengthMS : $0.lengthMS }
            ?? kind.defaultLengthMS
        let hold = kind.needsOverlap ? 0 : (transition?.holdMS ?? 0)
        guard let placed = placement(of: kind, lengthMS: asked,
                                     preferring: transition?.alignment ?? .across) else { return nil }
        // A curve somebody chose stays; one nobody changed follows the kind,
        // so a flat dissolve turned into a cube eases in and out.
        let curve = transition.map { $0.curve == $0.kind.defaultCurve ? kind.defaultCurve : $0.curve }
            ?? kind.defaultCurve
        var fitted = ClipTransition(kind: kind, lengthMS: placed.lengthMS, alignment: placed.alignment,
                                    holdMS: hold, curve: curve, direction: transition?.direction ?? .left,
                                    // ...and so does a motion blur nobody switched.
                                    motionBlur: transition.flatMap {
                                        $0.motionBlur == $0.kind.defaultMotionBlur ? nil : $0.motionBlur
                                    },
                                    // What a match cut carries is kept through
                                    // a change of kind, so changing back finds it.
                                    match: transition?.match)
        // ...and a sound: a whip pan nobody touched turned into a flash hits.
        if let transition, transition.sound != transition.kind.defaultSound { fitted.sound = transition.sound }
        return fitted
    }
}

/// Why the key put nothing on.
public enum DefaultTransitionRefusal: Hashable, Sendable {
    /// No cut is picked, and none is close enough to the playhead to mean it.
    case noCutNearby
    /// The pieces either side of the cut are too short to hold this kind.
    /// Never for want of spare footage: the edge frames hold for that.
    case tooShort(ClipTransitionKind)
    /// The end of a clip that meets nothing, and a kind that only means
    /// something between two pictures (`TransitionTargets.swift`).
    case needsTwoClips(ClipTransitionKind)

    /// The line the canvas says it with.
    public var detail: String {
        switch self {
        case .noCutNearby: "There is no cut at the playhead"
        case .tooShort(let kind): "The clips here are too short for \(kind.title)"
        case .needsTwoClips(let kind): "\(kind.title) needs a clip on both sides"
        }
    }
}

/// What the key will do.
public enum DefaultTransitionPlan: Hashable, Sendable {
    case put(ClipTransition, at: TimelineCutPlace)
    case refused(DefaultTransitionRefusal)
}

extension PhotonzDocument {

    /// Every cut a transition can go on, in time order: each join inside a
    /// clip that plays a recording, and each edit point between two clips on
    /// a picture track. A clip of sound alone has cuts too, but nothing is
    /// drawn across them, so they are not offered.
    public func transitionCuts() -> [DocumentCut] {
        var places: [TimelineCutPlace] = []
        for layer in timelineClipLayers where layer.movie != nil {
            for cut in layer.clipCuts { places.append(.join(clip: layer.id, index: cut.index)) }
        }
        for track in timelineTracks where track.kind == .video {
            for point in editPoints(onTrack: track.id) {
                places.append(.edit(outgoing: point.outgoing, incoming: point.incoming))
            }
        }
        return places.compactMap { documentCut(at: $0) }.sorted { $0.atMS < $1.atMS }
    }

    /// What the key does: put `kind` on the cut that is `picked`, else on the
    /// cut nearest `ms` no further than `reachMS` away. A cut on a locked
    /// track is never touched, picked or not.
    ///
    /// The distance is on it for the reason the panel has one
    /// (`EditorState.clipCutReachMS`): the nearest cut in a recording with one
    /// join may be four seconds from where anybody is looking.
    public func defaultTransitionPlan(_ kind: ClipTransitionKind, picked: TimelineCutPlace?,
                                      atMS ms: Int, reachMS: Int) -> DefaultTransitionPlan {
        let locked = layerIDsOnLockedTracks()
        func isFree(_ place: TimelineCutPlace) -> Bool {
            switch place {
            case let .join(clip, _): !locked.contains(clip)
            case let .edit(outgoing, incoming): !locked.contains(outgoing) && !locked.contains(incoming)
            }
        }
        let target: DocumentCut?
        if let picked, let cut = documentCut(at: picked) {
            target = isFree(picked) ? cut : nil
        } else {
            target = transitionCuts(among: nil)
                .filter { abs($0.atMS - ms) <= reachMS }
                .min { abs($0.atMS - ms) < abs($1.atMS - ms) }
        }
        return Self.plan(kind, on: target)
    }

    /// A transition tile let go over the timeline: `kind` on the cut nearest
    /// `ms` on `track`, no further than `reachMS` away, the way Premiere takes
    /// a transition dragged out of its Effects panel onto an edit point. With
    /// no track, which is the pointer between two, any picture track's cut in
    /// reach will do. A cut on a locked track is never touched.
    public func transitionDropPlan(_ kind: ClipTransitionKind, atMS ms: Int, onTrack track: UUID?,
                                   reachMS: Int) -> DefaultTransitionPlan {
        let target = transitionCuts(among: nil)
            .filter { cut in
                abs(cut.atMS - ms) <= reachMS
                    && (track.map { trackID(ofClip: cut.place.arrivingClip) == $0 } ?? true)
            }
            .min { abs($0.atMS - ms) < abs($1.atMS - ms) }
        return Self.plan(kind, on: target)
    }

    private static func plan(_ kind: ClipTransitionKind, on target: DocumentCut?) -> DefaultTransitionPlan {
        guard let target else { return .refused(.noCutNearby) }
        guard let transition = target.cut.fitted(kind) else { return .refused(.tooShort(kind)) }
        return .put(transition, at: target.place)
    }
}

// MARK: - Every cut at once

/// What one transition put on every cut did: the cuts it went on, in time
/// order, and how many it could not go on because the clips there are too
/// short to hold it. The mock's Apply to every cut, and Premiere's Apply Default
/// Transitions to Selection.
public struct EveryCutOutcome: Hashable, Sendable {
    public var put: [TimelineCutPlace]
    public var skipped: Int

    public init(put: [TimelineCutPlace], skipped: Int) {
        self.put = put
        self.skipped = skipped
    }

    /// The line the canvas says it with: how many took it, and how many were
    /// left as they were.
    public var countLine: String {
        guard !put.isEmpty else {
            switch skipped {
            case 0: return "There are no cuts"
            case 1: return "1 cut is too short"
            default: return "\(skipped) cuts are too short"
            }
        }
        let on = put.count == 1 ? "On 1 cut" : "On \(put.count) cuts"
        return skipped == 0 ? on : "\(on), \(skipped) skipped"
    }
}

extension PhotonzDocument {

    /// The cuts a transition can go on, leaving out any on a locked track.
    /// With `clips`, only the joins inside those clips and the edit points
    /// where BOTH sides are among them: Premiere's selection, never the edit
    /// to a clip nobody picked.
    public func transitionCuts(among clips: Set<UUID>? = nil) -> [DocumentCut] {
        let locked = layerIDsOnLockedTracks()
        return transitionCuts().filter { cut in
            switch cut.place {
            case let .join(clip, _):
                !locked.contains(clip) && (clips?.contains(clip) ?? true)
            case let .edit(outgoing, incoming):
                !locked.contains(outgoing) && !locked.contains(incoming)
                    && (clips.map { $0.contains(outgoing) && $0.contains(incoming) } ?? true)
            }
        }
    }

    /// Put `kind` on every cut, or every cut among `clips`, each fitted to
    /// what that cut can pay for (`ClipCut.fitted`). A cut that cannot pay is
    /// left exactly as it was and counted as skipped.
    ///
    /// Each cut is read again just before it is written, because a dip that
    /// holds on black puts real time in and moves everything after it.
    @discardableResult
    public mutating func putTransitionOnEveryCut(_ kind: ClipTransitionKind,
                                                 among clips: Set<UUID>? = nil) -> EveryCutOutcome {
        putTransition(kind, onEvery: transitionCuts(among: clips).map(\.place))
    }

    /// `kind` on each of `places`, in the order given, each fitted to what
    /// its cut can pay for.
    mutating func putTransition(_ kind: ClipTransitionKind,
                                onEvery places: [TimelineCutPlace]) -> EveryCutOutcome {
        var outcome = EveryCutOutcome(put: [], skipped: 0)
        for place in places {
            let cut = documentCut(at: place)?.cut
            guard let transition = cut?.fitted(kind) else {
                outcome.skipped += 1
                continue
            }
            // Already wearing exactly this: it is on, whatever writing it
            // again would say, and it has spare to pay for it.
            guard cut?.transition != transition else {
                outcome.put.append(place)
                continue
            }
            guard setTransition(transition, at: place) else {
                outcome.skipped += 1
                continue
            }
            outcome.put.append(place)
        }
        return outcome
    }
}
