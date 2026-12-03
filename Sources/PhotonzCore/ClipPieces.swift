import Foundation

// A clip cut into pieces (`docs/design/video-surface.md` §2, UX-PATTERNS D18).
//
// Cutting is most of editing a recording: split a take where the fumble is,
// throw the bad piece away, slide what is left along, hold on a frame, speed a
// dull stretch up. This file is those rules and nothing else — no timeline, no
// gesture, no player. The timeline will DRIVE this; it does not own it.
//
// **A split adds a piece to a clip, never a second clip.** That is D18 §3 and
// it is the sentence the whole file is built on: a clip is one layer, one row
// and one name however many times it is cut, which is what stops a timeline
// growing a row per cut.
//
// **The pieces of a clip are laid back to back, and a gap between them cannot
// be written down.** Throwing a piece away closes the join by construction and
// making a piece longer pushes the rest along, so there is never a hole to drag
// shut. The recording window's `VideoCutList` already strikes exactly this
// bargain in seconds; this is the same bargain in the document's own
// milliseconds, with the three things a cut list has no way to say — an order
// you choose, a frame held, and a speed.
//
// **Nothing here is ever pixels.** A piece is a window on the one file, so a
// cut copies no frames and a delete throws none away.

/// One piece of a clip: a stretch of the recording, played at a speed.
///
/// Three numbers, and which of them is stored decides what stays exact:
///
/// - `lengthMS` — how long the piece runs for ON THE TIMELINE. Stored, because
///   it is the number a person drags, and a drag must land where it was
///   dropped.
/// - `sourceInMS` — where in the file the piece starts reading.
/// - `speedPercent` — 100 is the speed it was recorded at. Nought is a held
///   frame, which is the one piece that reads no stretch of the file at all.
///
/// What it reads from the file (`sourceOutMS`) follows from those, so a trim
/// pulled in and back out returns the identical piece: both edges move by a
/// delta, and the same delta always maps to the same number of frames.
public struct ClipPiece: Hashable, Codable, Sendable {

    /// The shortest piece there is — the same floor a layer's whole stretch
    /// has, because a piece of no width is one nobody can take hold of again.
    public static let shortestMS = LayerTime.shortestMS

    /// The speed a recording plays at when nobody has retimed it.
    public static let asRecordedPercent = 100

    /// As slow and as fast as a piece may be asked to play.
    ///
    /// Ten times slower, and thirty times faster. They are not symmetric on
    /// purpose: slowing past a tenth shows the same frame for a third of a
    /// second and stops being a take, while speeding up has a real job at the
    /// far end — **a two minute wait becoming four seconds** is thirty times,
    /// and that is the thing this feature was asked for. What the sound does
    /// at either end is `ClipSpeedSound`, and it is not the limit: past double
    /// speed the sound stops rather than the picture.
    public static let slowestPercent = 10
    public static let fastestPercent = 3000

    /// Where in the file this piece starts reading.
    public private(set) var sourceInMS: Int
    /// How long it runs for on the timeline.
    public private(set) var lengthMS: Int
    /// How fast it plays: 100 as recorded, 0 while a frame is held.
    public private(set) var speedPercent: Int

    /// What this HOLD pushed, for a piece that holds a frame
    /// (`HoldPush.swift`). Nil on a piece that plays, and nil on a hold made
    /// before anybody could choose, which pushed the picture alone.
    ///
    /// It is written on the piece rather than worked out from the document
    /// because it cannot be worked out: a document where the voice runs on
    /// under a hold and one where the voice was never there in the first place
    /// look identical afterwards, and the panel has to be able to say which.
    private var push: HoldPush?

    /// How this piece ARRIVES, which is what is on the cut before it
    /// (`ClipTransitions.swift`).
    ///
    /// It lives here rather than in a list keyed by join number so that a piece
    /// carried somewhere else in the order takes its arrival with it and
    /// nothing has to be renumbered. Inert on the first piece, which arrives
    /// at no cut; `ClipPieces` keeps that true.
    public internal(set) var transitionIn: ClipTransition?

    /// Whether this piece's picture is off: nothing of it is drawn, and its
    /// sound plays on (Hide Picture for Section, `RangeSection.swift`). The
    /// way Premiere disables a cut segment, on the piece rather than the
    /// clip, so a split never makes a second clip to carry it.
    public private(set) var pictureHidden: Bool

    /// How hard the noise is taken out of this piece's sound alone, nil
    /// where it is not (Clean Noise in Section, `NoiseCleaning.swift`). A
    /// sound cleaned whole is cleaned everywhere, whatever this says.
    public private(set) var noiseReduction: NoiseReduction?

    /// The speed stops across this piece, nil where it plays at one speed
    /// (`SpeedRamp.swift`). While it has them they decide every frame and its
    /// length, and `speedPercent` is the one speed Reset Ramp goes back to.
    public private(set) var speedRamp: SpeedRamp?

    /// How much of the freeze on the frame this piece starts from was trimmed
    /// off its front: played before the piece begins, and so taken off that
    /// stop's hold in `speedRamp`. Nought everywhere else.
    ///
    /// It is written down because it cannot be worked out: a freeze left
    /// holding half a second looks the same whether it was set to half a
    /// second or set to one and half of it trimmed away, and pulling the start
    /// back out has to give that half second back before it walks back into
    /// the ramp.
    public private(set) var startHoldSpentMS: Int

    public init(sourceInMS: Int, lengthMS: Int, speedPercent: Int = ClipPiece.asRecordedPercent,
                transitionIn: ClipTransition? = nil, push: HoldPush? = nil,
                pictureHidden: Bool = false, noiseReduction: NoiseReduction? = nil,
                speedRamp: SpeedRamp? = nil, startHoldSpentMS: Int = 0) {
        self.sourceInMS = max(0, sourceInMS)
        self.lengthMS = max(Self.shortestMS, lengthMS)
        self.speedPercent = speedPercent == 0
            ? 0
            : min(max(Self.slowestPercent, speedPercent), Self.fastestPercent)
        self.transitionIn = transitionIn
        // Only a hold pushes anything, so only a hold carries the answer.
        self.push = self.speedPercent == 0 ? push : nil
        self.pictureHidden = pictureHidden
        self.noiseReduction = noiseReduction
        // A held frame reads no stretch of the recording, so it has no speed
        // to change across it.
        self.speedRamp = self.speedPercent == 0 ? nil : speedRamp
        // Only a freeze on the very frame the piece starts from can have been
        // trimmed into.
        let start = self.sourceInMS
        let startsOnFreeze = self.speedRamp?.stops.contains { $0.sourceMS == start && $0.isFreeze } ?? false
        self.startHoldSpentMS = startsOnFreeze ? max(0, startHoldSpentMS) : 0
    }

    /// The same piece with its picture off, or back on.
    public func hidingPicture(_ hidden: Bool) -> ClipPiece {
        var piece = self
        piece.pictureHidden = hidden
        return piece
    }

    /// The same piece with its sound cleaned this hard, or not at all.
    public func cleaning(_ reduction: NoiseReduction?) -> ClipPiece {
        var piece = self
        piece.noiseReduction = reduction
        return piece
    }

    /// Whether either mark is on it.
    var isMarked: Bool { pictureHidden || noiseReduction != nil }

    /// `piece` wearing this piece's marks: what every edit that makes a new
    /// piece out of this one hands on.
    private func marking(_ piece: ClipPiece) -> ClipPiece {
        piece.hidingPicture(pictureHidden).cleaning(noiseReduction)
    }

    /// A frame held: a piece whose start and end in the recording are the same
    /// moment, on screen for as long as it is given.
    public static func held(atSourceMS ms: Int, forMS length: Int,
                            push: HoldPush? = nil) -> ClipPiece {
        ClipPiece(sourceInMS: ms, lengthMS: length, speedPercent: 0, push: push)
    }

    /// What this hold pushed when it was made, or nil for a piece that plays
    /// (`HoldPush.swift`). A hold that never said pushed the picture alone,
    /// because that is all a hold could do before the choice existed.
    public var holdPush: HoldPush? { isHeld ? (push ?? .thisTrack) : nil }

    /// The same hold, pushing the other thing. What that does to the rest of
    /// the document is `PhotonzDocument.setHoldPush`; this is only the writing.
    public func pushing(_ push: HoldPush) -> ClipPiece {
        guard isHeld else { return self }
        return marking(ClipPiece(sourceInMS: sourceInMS, lengthMS: lengthMS, speedPercent: speedPercent,
                                 transitionIn: transitionIn, push: push))
    }

    // MARK: - Reading

    /// Whether this piece is a frame held rather than a stretch played.
    public var isHeld: Bool { speedPercent == 0 }

    /// Whether it plays its recording at the speed it was recorded, all the
    /// way across: no speed of its own and no stops.
    public var playsAsRecorded: Bool { speedPercent == Self.asRecordedPercent && speedRamp == nil }

    /// How much of the recording this piece plays: nothing at all while a
    /// frame is held, which is exactly what makes a hold a hold.
    public var sourceLengthMS: Int {
        if isHeld { return 0 }
        if let speedRamp { return max(0, Self.rampedSourceMS(speedRamp, from: sourceInMS, after: lengthMS) - sourceInMS) }
        return Self.scaled(lengthMS, byPercent: speedPercent)
    }

    /// Where in the file the piece stops reading. The same moment it started
    /// at, for a held frame.
    public var sourceOutMS: Int { sourceInMS + sourceLengthMS }

    /// Whether there is sound under this piece.
    ///
    /// Two ways to be silent, and `speedSound` says which: a held frame reads
    /// no stretch of the recording, and a piece retimed past the band where a
    /// voice is still a voice plays with no sound rather than with a squeal
    /// (`ClipSpeedSound`). This is the ONE gate the player, the exporter and
    /// the waveform all read, so all three agree without being told twice.
    public var playsSound: Bool { speedSound.plays }

    /// What the sound of this piece is doing, and why.
    public var speedSound: ClipSpeedSound {
        if isHeld { return .silentHeld }
        if speedRamp != nil { return .silentRamp }
        return ClipSpeed.sound(atPercent: speedPercent)
    }

    /// How fast the sound runs, which is how fast the picture runs.
    ///
    /// **The sound goes with the picture.** A piece at 200 plays its sound at
    /// 200, so it rises in pitch, and at 50 it falls. Nothing here corrects
    /// it: a control that holds the pitch while the speed changes is a thing
    /// the panel offers later, and it belongs with the rest of a clip's sound.
    /// Past the band either way there is nothing to run at all, which is
    /// `playsSound` rather than a rate (`ClipSpeedSound`).
    public var soundRatePercent: Int { speedPercent }

    /// Which frame of the file plays this far into the piece. The held frame,
    /// wherever you ask, while a frame is held.
    ///
    /// `runningOn` lets the piece read PAST its own edges, which is what a
    /// transition that needs an overlap spends: the outgoing piece plays on
    /// into the frames after its out point, and the incoming one starts early
    /// on the frames before its in point (`ClipTransitions.swift`). Nothing
    /// about the piece changes — it is still exactly as long as it was.
    public func sourceMS(atOffsetMS offset: Int, runningOn: Bool = false) -> Int {
        guard !isHeld else { return sourceInMS }
        let inside = runningOn ? offset : min(max(0, offset), lengthMS)
        if let speedRamp { return max(0, Self.rampedSourceMS(speedRamp, from: sourceInMS, after: inside)) }
        return sourceInMS + Self.scaled(inside, byPercent: speedPercent)
    }

    /// How far into the piece a moment of the recording plays: the way back
    /// from `sourceMS(atOffsetMS:)`. Not clamped, so a moment before the piece
    /// answers a negative offset and one after it an offset past its end. Nil
    /// for a held frame, where every moment is the one frame.
    public func offsetMS(ofSourceMS source: Int) -> Int? {
        guard !isHeld else { return nil }
        if let speedRamp {
            return Int(speedRamp.timelineMS(fromSourceMS: Double(sourceInMS), toSourceMS: Double(source)).rounded())
        }
        return Int((Double(source - sourceInMS) / (Double(speedPercent) / 100)).rounded())
    }

    /// The frame `timeline` after `from`, rounded once, here.
    static func rampedSourceMS(_ ramp: SpeedRamp, from: Int, after timeline: Int) -> Int {
        Int(ramp.sourceMS(fromSourceMS: Double(from), afterTimelineMS: Double(timeline)).rounded())
    }

    /// The most timeline the recording between two moments can pay for, never
    /// one more than there really is: what a trim is stopped by.
    func spareTimelineMS(fromSourceMS from: Int, toSourceMS to: Int) -> Int {
        guard to > from else { return 0 }
        guard let speedRamp else { return Self.timelineMS(forSourceMS: to - from, atPercent: speedPercent) }
        let exact = speedRamp.timelineMS(fromSourceMS: Double(from), toSourceMS: Double(to))
        // Down to the whole millisecond, but not past one the sum only missed
        // by its own rounding: from a stop, 6000 is 6000 and not 5999.
        return max(0, Int((exact + 1e-6).rounded(.down)))
    }

    /// The same frames under other stops, or none: as long as those stops
    /// take to play them. What the recording reads never moves.
    func reramped(_ ramp: SpeedRamp?) -> ClipPiece {
        guard !isHeld else { return self }
        let source = (sourceInMS, sourceOutMS)
        let length: Int
        if let ramp {
            length = Int(ramp.timelineMS(fromSourceMS: Double(source.0), toSourceMS: Double(source.1)).rounded())
        } else {
            length = Self.unscaled(source.1 - source.0, byPercent: speedPercent)
        }
        return marking(ClipPiece(sourceInMS: source.0, lengthMS: length, speedPercent: speedPercent,
                                 transitionIn: transitionIn, speedRamp: ramp, startHoldSpentMS: startHoldSpentMS))
    }

    // MARK: - Editing

    /// This piece cut in two where the cut landed, measured from its own
    /// start. Both halves read the same recording, at the same speed, and
    /// together they are exactly what the one was. Nil when either half would
    /// be too short to see or to grab.
    public func split(atOffsetMS offset: Int) -> (ClipPiece, ClipPiece)? {
        guard offset >= Self.shortestMS, lengthMS - offset >= Self.shortestMS else { return nil }
        // The head still arrives the way this piece did; the new join between
        // them is a hard cut until somebody puts something on it.
        let tail = carriedOn(fromOffsetMS: offset)
        return (marking(ClipPiece(sourceInMS: sourceInMS, lengthMS: offset, speedPercent: speedPercent,
                                  transitionIn: transitionIn, push: push, speedRamp: speedRamp,
                                  startHoldSpentMS: startHoldSpentMS)),
                marking(ClipPiece(sourceInMS: tail.sourceMS,
                                  lengthMS: lengthMS - offset, speedPercent: speedPercent, push: push,
                                  speedRamp: tail.ramp, startHoldSpentMS: tail.spentMS)))
    }

    /// The stops a piece carrying straight on from `offset` into this one
    /// plays by (`carriedOn(fromOffsetMS:)`).
    func speedRampCarriedOn(fromOffsetMS offset: Int) -> SpeedRamp? {
        carriedOn(fromOffsetMS: offset).ramp
    }

    /// Where a piece carrying straight on from `offset` into this one starts
    /// reading, the stops it plays by, and how much of a freeze on that frame
    /// it begins part way through. A negative offset is a moment before this
    /// piece starts, which is where a start edge pulled back out lands.
    ///
    /// The same stops, except that a freeze the offset lands part way through
    /// holds only what is left of it. A hold is spent on the frame a piece
    /// starts from, so a piece given the whole of it would freeze over again
    /// and run out of timeline before the recording's last frame. Every other
    /// freeze holds the whole of its hold, the one this piece starts on
    /// included, given back whatever was trimmed off it.
    func carriedOn(fromOffsetMS offset: Int) -> (sourceMS: Int, ramp: SpeedRamp?, spentMS: Int) {
        guard let speedRamp, !isHeld else {
            return (sourceMS(atOffsetMS: offset, runningOn: true), speedRamp, 0)
        }
        // The stops as they were before any of this piece's first freeze was
        // trimmed away, and how far into them the offset is.
        var whole = speedRamp
        if startHoldSpentMS > 0, let index = speedRamp.index(ofStopAtSourceMS: sourceInMS) {
            let stop = speedRamp.stops[index]
            whole = speedRamp.replacing(stop: index, with: stop.holding(stop.holdMS + startHoldSpentMS)) ?? speedRamp
        }
        let into = startHoldSpentMS + offset
        let frame = max(0, Self.rampedSourceMS(whole, from: sourceInMS, after: into))
        guard let index = whole.index(ofStopAtSourceMS: frame), whole.stops[index].holdMS > 0
        else { return (frame, whole, 0) }
        let stop = whole.stops[index]
        let reached = whole.timelineMS(fromSourceMS: Double(sourceInMS), toSourceMS: Double(frame))
        let spent = min(max(0, Int((Double(into) - reached).rounded())), stop.holdMS)
        return (frame, whole.replacing(stop: index, with: stop.holding(stop.holdMS - spent)) ?? whole, spent)
    }

    /// Whether `next` plays on exactly where this piece stops: the same
    /// stretch of recording at the same speed, under the stops this one would
    /// hand a piece cut off its end. Two halves of one split always do.
    func carriesOn(into next: ClipPiece) -> Bool {
        !isHeld && !next.isHeld && speedPercent == next.speedPercent
            && sourceOutMS == next.sourceInMS
            && next.speedRamp == speedRampCarriedOn(fromOffsetMS: lengthMS)
    }

    /// The same piece with its start edge moved later into the recording by
    /// `delta` (earlier, for a negative one).
    ///
    /// Trimming never destroys anything: the frames either side are still in
    /// the file, they are merely not being played, and moving the edge back
    /// gives back the identical piece.
    ///
    /// Moved into a freeze, the piece holds only what is left of it; moved
    /// back out, it gives the hold back before it reads any earlier frame.
    public func trimmedStart(byMS delta: Int) -> ClipPiece {
        if speedRamp != nil, !isHeld {
            let start = carriedOn(fromOffsetMS: delta)
            return marking(ClipPiece(sourceInMS: start.sourceMS, lengthMS: lengthMS - delta,
                                     speedPercent: speedPercent, transitionIn: transitionIn, push: push,
                                     speedRamp: start.ramp, startHoldSpentMS: start.spentMS))
        }
        let start = sourceInMS + (isHeld ? 0 : Self.scaled(delta, byPercent: speedPercent))
        return marking(ClipPiece(sourceInMS: start, lengthMS: lengthMS - delta,
                                 speedPercent: speedPercent, transitionIn: transitionIn, push: push,
                                 speedRamp: speedRamp))
    }

    /// The most timeline a start edge can be pulled back out by before the
    /// recording runs out behind it: every frame before the piece, and
    /// whatever of the freeze it starts on was trimmed away.
    func spareTimelineBeforeStartMS() -> Int {
        spareTimelineMS(fromSourceMS: 0, toSourceMS: sourceInMS) + startHoldSpentMS
    }

    /// The same piece with its end edge moved later by `delta` (earlier, for a
    /// negative one).
    public func trimmedEnd(byMS delta: Int) -> ClipPiece {
        marking(ClipPiece(sourceInMS: sourceInMS, lengthMS: lengthMS + delta, speedPercent: speedPercent,
                          transitionIn: transitionIn, push: push, speedRamp: speedRamp,
                          startHoldSpentMS: startHoldSpentMS))
    }

    /// This piece and the one after it as ONE, where they are two halves of
    /// one continuous stretch played at one speed. Nil where they are not, and
    /// nil where the second one arrives on a transition, which is a cut
    /// somebody put something on.
    func joined(with next: ClipPiece) -> ClipPiece? {
        guard carriesOn(into: next), next.transitionIn == nil,
              pictureHidden == next.pictureHidden, noiseReduction == next.noiseReduction else { return nil }
        return marking(ClipPiece(sourceInMS: sourceInMS, lengthMS: lengthMS + next.lengthMS,
                                 speedPercent: speedPercent, transitionIn: transitionIn, speedRamp: speedRamp,
                                 startHoldSpentMS: startHoldSpentMS))
    }

    /// The same stretch of recording, played at another speed.
    ///
    /// **What a speed does to a piece:** it keeps the frames and changes how
    /// long they take. At 200 the piece is half as long and plays the same
    /// four seconds of file; at 50 it is twice as long. The recording it reads
    /// does not move.
    ///
    /// Honest limit: a length is whole milliseconds, so a piece taken to
    /// double speed and back can come back a millisecond different when its
    /// length was odd — half of an odd number of milliseconds is not one. Where
    /// the piece starts reading never moves.
    ///
    /// One speed for the whole piece replaces any stops across it.
    public func atSpeed(percent: Int) -> ClipPiece {
        guard !isHeld, percent > 0 else { return self }
        let speed = min(max(Self.slowestPercent, percent), Self.fastestPercent)
        return marking(ClipPiece(sourceInMS: sourceInMS,
                                 lengthMS: Self.unscaled(sourceLengthMS, byPercent: speed),
                                 speedPercent: speed, transitionIn: transitionIn))
    }

    // MARK: - Two clocks, one conversion

    /// Timeline milliseconds to milliseconds of recording, rounded away from
    /// zero so that scaling a delta and scaling its negative are exact
    /// opposites. That symmetry is the whole reason a trim is reversible.
    static func scaled(_ value: Int, byPercent percent: Int) -> Int {
        let product = value * percent
        return product >= 0 ? (product + 50) / 100 : -((-product + 50) / 100)
    }

    /// Milliseconds of recording to timeline milliseconds.
    static func unscaled(_ value: Int, byPercent percent: Int) -> Int {
        guard percent > 0 else { return value }
        let product = value * 100
        return product >= 0 ? (product + percent / 2) / percent : -((-product + percent / 2) / percent)
    }

    /// The most timeline milliseconds `sourceMS` of recording can pay for at
    /// this speed — never one more than there really is, whatever the
    /// rounding, because this is what a trim is stopped by.
    static func timelineMS(forSourceMS sourceMS: Int, atPercent percent: Int) -> Int {
        guard percent > 0, sourceMS > 0 else { return 0 }
        var timeline = (sourceMS * 100) / percent
        while scaled(timeline + 1, byPercent: percent) <= sourceMS { timeline += 1 }
        while timeline > 0, scaled(timeline, byPercent: percent) > sourceMS { timeline -= 1 }
        return timeline
    }

    // MARK: - Written down

    private enum CodingKeys: String, CodingKey {
        case sourceInMS, lengthMS, speedPercent, transitionIn, push, pictureHidden, noiseReduction, speedRamp
        case startHoldSpentMS
    }

    /// A piece playing at the speed it was recorded writes two numbers. The
    /// third is only written when somebody has retimed it or held it.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(sourceInMS, forKey: .sourceInMS)
        try c.encode(lengthMS, forKey: .lengthMS)
        if speedPercent != Self.asRecordedPercent { try c.encode(speedPercent, forKey: .speedPercent) }
        // ...and the fourth only where a cut has something on it, so every
        // document written before transitions existed reads back byte for byte.
        if let transitionIn { try c.encode(transitionIn, forKey: .transitionIn) }
        // ...and the fifth only where somebody said what the hold should push,
        // so a document written before the choice existed reads back and writes
        // out identical.
        if let push { try c.encode(push, forKey: .push) }
        // ...and the marks a range leaves on a stretch only where they are on.
        if pictureHidden { try c.encode(true, forKey: .pictureHidden) }
        if let noiseReduction { try c.encode(noiseReduction, forKey: .noiseReduction) }
        // ...and speed stops only on a piece that has them.
        if let speedRamp { try c.encode(speedRamp, forKey: .speedRamp) }
        // ...and what a trim took off a freeze only where it took any.
        if startHoldSpentMS > 0 { try c.encode(startHoldSpentMS, forKey: .startHoldSpentMS) }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(sourceInMS: try c.decode(Int.self, forKey: .sourceInMS),
                  lengthMS: try c.decode(Int.self, forKey: .lengthMS),
                  speedPercent: try c.decodeIfPresent(Int.self, forKey: .speedPercent)
                      ?? Self.asRecordedPercent,
                  transitionIn: try c.decodeIfPresent(ClipTransition.self, forKey: .transitionIn),
                  push: try c.decodeIfPresent(HoldPush.self, forKey: .push),
                  pictureHidden: try c.decodeIfPresent(Bool.self, forKey: .pictureHidden) ?? false,
                  noiseReduction: try c.decodeIfPresent(NoiseReduction.self, forKey: .noiseReduction),
                  speedRamp: try c.decodeIfPresent(SpeedRamp.self, forKey: .speedRamp),
                  startHoldSpentMS: try c.decodeIfPresent(Int.self, forKey: .startHoldSpentMS) ?? 0)
    }
}

/// One piece as a player or an exporter needs it: where it lands, how long it
/// runs, and what to read for it. The whole list, in play order, is everything
/// there is to know about what a clip does.
public struct ClipPlayback: Hashable, Sendable {
    /// Where the piece starts, measured from the clip's own start.
    public let startMS: Int
    /// How long it runs for there.
    public let lengthMS: Int
    /// Where in the file to read from.
    public let sourceInMS: Int
    /// How much file to read: nothing at all for a frame held.
    public let sourceLengthMS: Int
    /// How fast to play it: 100 as recorded, 0 for a frame held.
    public let speedPercent: Int
    /// How hard the noise is taken out of this piece alone (`ClipPiece`).
    public let noiseReduction: NoiseReduction?
    /// The speed stops across it, nil at one speed (`SpeedRamp.swift`).
    public let speedRamp: SpeedRamp?

    public init(startMS: Int, lengthMS: Int, sourceInMS: Int,
                sourceLengthMS: Int, speedPercent: Int, noiseReduction: NoiseReduction? = nil,
                speedRamp: SpeedRamp? = nil) {
        self.startMS = startMS
        self.lengthMS = lengthMS
        self.sourceInMS = sourceInMS
        self.sourceLengthMS = sourceLengthMS
        self.speedPercent = speedPercent
        self.noiseReduction = noiseReduction
        self.speedRamp = speedPercent == 0 ? nil : speedRamp
    }

    public var isHeld: Bool { speedPercent == 0 }

    /// The same one gate `ClipPiece` answers with, so what the exporter writes
    /// and what the player schedules can never disagree (`ClipSpeedSound`).
    public var speedSound: ClipSpeedSound {
        if isHeld { return .silentHeld }
        if speedRamp != nil { return .silentRamp }
        return ClipSpeed.sound(atPercent: speedPercent)
    }

    /// How far into this piece a moment of the recording plays, the same
    /// answer `ClipPiece.offsetMS(ofSourceMS:)` gives.
    public func offsetMS(ofSourceMS source: Int) -> Int? {
        guard !isHeld else { return nil }
        if let speedRamp {
            return Int(speedRamp.timelineMS(fromSourceMS: Double(sourceInMS), toSourceMS: Double(source)).rounded())
        }
        return (source - sourceInMS) * 100 / speedPercent
    }
    public var playsSound: Bool { speedSound.plays }
}

/// A clip's pieces, in play order, laid back to back.
///
/// The list is never empty, because a clip with nothing in it is not a clip.
/// A piece's place on the timeline is never stored, only its length — which is
/// what makes the one gap rule true by construction rather than by
/// housekeeping:
///
/// **Take a piece out and everything after it slides up; make a piece longer
/// and everything after it moves along.** The join closes itself, and the same
/// rule holds wherever a piece is removed, trimmed, retimed or reordered. A
/// hole inside a clip cannot be written down at all.
///
/// Where the clip itself sits in the document is the layer's business
/// (`LayerTime`), not this list's, so everything here is measured from the
/// clip's own start.
public struct ClipPieces: Hashable, Codable, Sendable {

    /// The pieces, in the order they play. Never empty.
    public private(set) var pieces: [ClipPiece]

    /// How long the whole recording is, where the clip has one. Nil for a
    /// layer with no source behind it, and then nothing stops a trim but the
    /// shortest a piece may be.
    public private(set) var sourceLengthMS: Int?

    /// How long a frame is held for when nobody has said: two seconds, which
    /// is long enough to read and short enough to drag out rather than in.
    public static let defaultHoldMS = 2000

    /// The lengths a hold is offered in one click.
    ///
    /// A short list rather than a number to type, for the same reason the
    /// speeds are one (`ClipSpeed.stops`): how long to hold a frame is a
    /// judgment you make by watching it, and the judgment is "longer" long
    /// before it is "three point four seconds". Anything not on the list is a
    /// drag on the hold's own end in the timeline, which has no floor but the
    /// shortest piece and no ceiling at all.
    ///
    /// Nothing here is a limit: `setHoldLength` takes any length, and a frame
    /// is held for as long as it needs.
    public static let holdStopsMS = [1000, 2000, 3000, 5000, 10_000]

    /// What a hold length is called where it is offered.
    public static func holdTitle(_ ms: Int) -> String { ClipSpeed.seconds(ms) }

    public init(pieces: [ClipPiece], sourceLengthMS: Int? = nil) {
        self.pieces = pieces.isEmpty
            ? [ClipPiece(sourceInMS: 0, lengthMS: ClipPiece.shortestMS)]
            : pieces
        self.sourceLengthMS = sourceLengthMS.map { max(0, $0) }
        settleFirstArrival()
    }

    /// The one-piece clip a layer's stretch describes: uncut, at the speed it
    /// was recorded. This is what every clip in every document is until
    /// somebody cuts it.
    public init(single time: LayerTime) {
        self.init(pieces: [ClipPiece(sourceInMS: time.sourceInMS, lengthMS: time.lengthMS)],
                  sourceLengthMS: time.sourceLengthMS)
    }

    /// A recording already cut in the recording window, said in the document's
    /// own milliseconds (`VideoCuts.swift`). Same pieces, same order, same
    /// lengths — the two models meet here and neither owns the other's
    /// arithmetic.
    public init(cutList: VideoCutList) {
        self.init(pieces: cutList.pieces.map { piece in
            let start = VideoCutList.ms(piece.start)
            return ClipPiece(sourceInMS: start, lengthMS: VideoCutList.ms(piece.end) - start)
        }, sourceLengthMS: VideoCutList.ms(cutList.sourceDuration))
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(pieces: try c.decode([ClipPiece].self, forKey: .pieces),
                  sourceLengthMS: try c.decodeIfPresent(Int.self, forKey: .sourceLengthMS))
    }

    private enum CodingKeys: String, CodingKey {
        case pieces, sourceLengthMS
    }

    // MARK: - Reading

    /// How many pieces the clip is in.
    public var count: Int { pieces.count }

    /// A piece by its place in play order, nil for an index that is not there.
    public func piece(at index: Int) -> ClipPiece? {
        pieces.indices.contains(index) ? pieces[index] : nil
    }

    /// How long the clip runs for: its pieces, back to back.
    public var totalLengthMS: Int { pieces.reduce(0) { $0 + $1.lengthMS } }

    /// Whether this is a clip nobody has touched: one piece, at the speed it
    /// was recorded. Such a clip says nothing a layer's stretch does not
    /// already say, which is why it is never written down separately.
    public var isOnePlainPiece: Bool {
        pieces.count == 1 && pieces[0].speedPercent == ClipPiece.asRecordedPercent && !pieces[0].isMarked
            && pieces[0].speedRamp == nil
    }

    /// Where a piece starts, measured from the clip's own start.
    public func startMS(ofPiece index: Int) -> Int {
        guard pieces.indices.contains(index) else { return 0 }
        return pieces[..<index].reduce(0) { $0 + $1.lengthMS }
    }

    /// Where the clip holds a frame, from its own start, in order. On a sound
    /// these are the quiet a hold pushed in.
    public var heldSpansMS: [Range<Int>] {
        var start = 0
        var spans: [Range<Int>] = []
        for piece in pieces {
            if piece.isHeld { spans.append(start..<(start + piece.lengthMS)) }
            start += piece.lengthMS
        }
        return spans
    }

    /// Where a piece begins and ends, or nil for an index that is not there.
    public func rangeMS(ofPiece index: Int) -> (start: Int, end: Int)? {
        guard pieces.indices.contains(index) else { return nil }
        let start = startMS(ofPiece: index)
        return (start, start + pieces[index].lengthMS)
    }

    /// The piece a moment falls in. A moment exactly on a cut belongs to the
    /// piece that STARTS there — the playhead has arrived at the new piece —
    /// and the very end belongs to the last piece rather than to nothing, so
    /// there is never a moment with no piece under it.
    public func pieceIndex(atMS ms: Int) -> Int? {
        guard !pieces.isEmpty else { return nil }
        let moment = min(max(0, ms), totalLengthMS)
        var elapsed = 0
        for (index, piece) in pieces.enumerated() {
            let next = elapsed + piece.lengthMS
            if moment < next { return index }
            elapsed = next
        }
        return pieces.count - 1
    }

    /// Which frame of the recording plays at a moment of the clip.
    public func sourceMS(atMS ms: Int) -> Int? {
        guard let index = pieceIndex(atMS: ms) else { return nil }
        let moment = min(max(0, ms), totalLengthMS)
        return pieces[index].sourceMS(atOffsetMS: moment - startMS(ofPiece: index))
    }

    /// What plays, and what an export would write: one entry per piece, in
    /// play order, each knowing where it lands and what to read for it.
    public var playback: [ClipPlayback] {
        var written: [ClipPlayback] = []
        var cursor = 0
        for piece in pieces {
            written.append(ClipPlayback(startMS: cursor, lengthMS: piece.lengthMS,
                                        sourceInMS: piece.sourceInMS,
                                        sourceLengthMS: piece.sourceLengthMS,
                                        speedPercent: piece.speedPercent,
                                        noiseReduction: piece.noiseReduction,
                                        speedRamp: piece.speedRamp))
            cursor += piece.lengthMS
        }
        return written
    }

    // MARK: - Editing

    /// Cut the clip at a moment, turning the piece it lands in into two that
    /// meet there. Nothing is lost and nothing is copied: the two pieces
    /// together still read exactly what the one did. Refused, and unchanged,
    /// on top of an existing cut or too close to one.
    @discardableResult
    public mutating func split(atMS ms: Int) -> Bool {
        guard let index = pieceIndex(atMS: ms) else { return false }
        let moment = min(max(0, ms), totalLengthMS)
        guard let (head, tail) = pieces[index].split(atOffsetMS: moment - startMS(ofPiece: index))
        else { return false }
        pieces.replaceSubrange(index...index, with: [head, tail])
        settleFirstArrival()
        return true
    }

    /// Whether a piece can be thrown away. The last one cannot: a clip has to
    /// still be a clip afterwards.
    public func canRemove(at index: Int) -> Bool {
        pieces.count > 1 && pieces.indices.contains(index)
    }

    /// Throw a piece away. Everything after it slides up, so the join closes
    /// with nothing between the two halves.
    @discardableResult
    public mutating func remove(at index: Int) -> Bool {
        guard canRemove(at: index) else { return false }
        pieces.remove(at: index)
        settleFirstArrival()
        return true
    }

    /// Play a piece again: a copy of it straight after itself, everything
    /// after it pushed along by its length. What music does to stretch a
    /// section by a bar, and what an editor does to hold a moment twice.
    /// Refused for a held frame, which already holds as long as you like.
    @discardableResult
    public mutating func repeatPiece(at index: Int) -> Bool {
        guard let piece = piece(at: index), !piece.isHeld else { return false }
        // The copy arrives with nothing on its cut: a transition belongs to
        // the cut it was put on.
        var copy = piece
        copy.transitionIn = nil
        pieces.insert(copy, at: index + 1)
        settleFirstArrival()
        return true
    }

    /// Join a through edit: the two pieces either side of a cut that still
    /// read straight on from each other become the one they were
    /// (`ThroughEdit.swift`). The earlier piece's marks win, and whatever was
    /// on the cut goes with it. Refused, and unchanged, on any other cut.
    @discardableResult
    public mutating func joinThroughEdit(atCut index: Int) -> Bool {
        guard let cut = cut(at: index), cut.isContinuous else { return false }
        let out = cut.outgoing
        let joined = ClipPiece(sourceInMS: out.sourceInMS, lengthMS: out.lengthMS + cut.incoming.lengthMS,
                               speedPercent: out.speedPercent, transitionIn: out.transitionIn,
                               pictureHidden: out.pictureHidden, noiseReduction: out.noiseReduction,
                               speedRamp: out.speedRamp, startHoldSpentMS: out.startHoldSpentMS)
        pieces.replaceSubrange((index - 1)...index, with: [joined])
        settleFirstArrival()
        return true
    }

    /// Put a piece somewhere else in the order. What plays and what an export
    /// would write follow it, and there is nothing else to change, because a
    /// piece's place is never stored.
    ///
    /// `to` is where the piece lands in the list once it has been taken out of
    /// it, which is what every list in the app already means by moving a row.
    @discardableResult
    public mutating func move(from: Int, to: Int) -> Bool {
        guard pieces.indices.contains(from), pieces.indices.contains(to), from != to
        else { return false }
        pieces.insert(pieces.remove(at: from), at: to)
        settleFirstArrival()
        return true
    }

    /// How far a piece's start edge may be moved: how far it can be pulled in
    /// before the piece is too short to grab, and how far it can be pulled
    /// back out before the recording runs out behind it.
    ///
    /// `out` is nil when nothing stops it going that way at all — a held frame
    /// can be held as long as you like, and a layer with no recording behind
    /// it has no end to run out of.
    ///
    /// **A gesture clamps with this and then asks.** The edits themselves
    /// refuse rather than guess, so a drag that would go too far is stopped
    /// here, where the drag knows where the pointer is, rather than silently
    /// landing somewhere nobody chose.
    public func trimStartRange(ofPiece index: Int) -> (out: Int?, in: Int)? {
        guard let piece = piece(at: index) else { return nil }
        let out: Int? = piece.isHeld
            ? nil
            : -piece.spareTimelineBeforeStartMS()
        return (out, piece.lengthMS - ClipPiece.shortestMS)
    }

    /// How far a piece's end edge may be moved, the same way round: `in` pulls
    /// it back in, `out` pulls it out into the recording still there after it,
    /// and nil is nothing stopping it.
    public func trimEndRange(ofPiece index: Int) -> (in: Int, out: Int?)? {
        guard let piece = piece(at: index) else { return nil }
        var out: Int?
        if !piece.isHeld, let sourceLengthMS {
            out = piece.spareTimelineMS(fromSourceMS: piece.sourceOutMS, toSourceMS: sourceLengthMS)
        }
        return (-(piece.lengthMS - ClipPiece.shortestMS), out)
    }

    /// Move a piece's start edge later into the recording by `delta`, or
    /// earlier by a negative one. The piece gets shorter or longer and
    /// everything after it follows, by the one gap rule.
    ///
    /// Refused when there is not that much recording to pull back out into, or
    /// when it would leave a piece too short to grab. A gesture clamps before
    /// it asks; this says no rather than guessing what was meant.
    @discardableResult
    public mutating func trimStart(ofPiece index: Int, byMS delta: Int) -> Bool {
        guard let piece = piece(at: index), delta != 0 else { return false }
        guard delta <= piece.lengthMS - ClipPiece.shortestMS else { return false }
        if delta < 0, !piece.isHeld {
            guard -delta <= piece.spareTimelineBeforeStartMS() else { return false }
        }
        pieces[index] = piece.trimmedStart(byMS: delta)
        return true
    }

    /// Move a piece's end edge later by `delta`, or earlier by a negative one.
    @discardableResult
    public mutating func trimEnd(ofPiece index: Int, byMS delta: Int) -> Bool {
        guard let piece = piece(at: index), delta != 0 else { return false }
        guard -delta <= piece.lengthMS - ClipPiece.shortestMS else { return false }
        if delta > 0, !piece.isHeld, let sourceLengthMS {
            let spare = piece.spareTimelineMS(fromSourceMS: piece.sourceOutMS, toSourceMS: sourceLengthMS)
            guard delta <= spare else { return false }
        }
        pieces[index] = piece.trimmedEnd(byMS: delta)
        return true
    }

    /// Hold on the frame that plays at this moment, for as long as asked.
    ///
    /// The clip is cut there if it is not already, and the held frame takes
    /// its place in the order like any other piece: it can be moved, thrown
    /// away, made longer, cut in two. Everything after it moves along, by the
    /// one gap rule.
    @discardableResult
    public mutating func holdFrame(atMS ms: Int, forMS length: Int = ClipPieces.defaultHoldMS,
                                   push: HoldPush? = nil) -> Bool {
        guard let index = pieceIndex(atMS: ms) else { return false }
        let moment = min(max(0, ms), totalLengthMS)
        let offset = moment - startMS(ofPiece: index)
        let piece = pieces[index]
        let held = ClipPiece.held(atSourceMS: piece.sourceMS(atOffsetMS: offset), forMS: length,
                                  push: push)
        if let (head, tail) = piece.split(atOffsetMS: offset) {
            pieces.replaceSubrange(index...index, with: [head, held, tail])
            settleFirstArrival()
        } else {
            // Too near an edge to cut: the hold goes at the edge it is nearest,
            // which is the cut the person was aiming at anyway.
            pieces.insert(held, at: offset * 2 < piece.lengthMS ? index : index + 1)
            settleFirstArrival()
        }
        return true
    }

    /// Hold a frame for a chosen length rather than the one it was given.
    ///
    /// The same call the bar's own end handle makes, because it is the same
    /// edit: a hold is a piece, and its length is its end edge. Everything
    /// after it moves along, by the one gap rule.
    ///
    /// Refused for a piece that PLAYS — that is a speed, not a hold — and for
    /// the length it already has, so the panel never records an undo step that
    /// changed nothing. There is no ceiling: a frame is held for as long as it
    /// needs.
    @discardableResult
    public mutating func setHoldLength(ofPiece index: Int, toMS length: Int) -> Bool {
        guard let piece = piece(at: index), piece.isHeld else { return false }
        let wanted = max(ClipPiece.shortestMS, length)
        guard wanted != piece.lengthMS else { return false }
        return trimEnd(ofPiece: index, byMS: wanted - piece.lengthMS)
    }

    /// Say what this hold pushes (`HoldPush.swift`). Refused for a piece that
    /// plays, and for the answer it already has.
    ///
    /// **This writes the answer and nothing else.** Moving the rest of the
    /// document is the document's job, because one clip's pieces cannot see
    /// the voice on the layer below them.
    @discardableResult
    public mutating func setHoldPush(ofPiece index: Int, to push: HoldPush) -> Bool {
        guard let piece = piece(at: index), piece.holdPush != nil,
              piece.holdPush != push else { return false }
        pieces[index] = piece.pushing(push)
        return true
    }

    /// Put `length` of held time into this clip at a moment of its own clock,
    /// or lengthen the held time already there.
    ///
    /// This is what a hold somewhere ELSE does to a clip it runs across when
    /// the hold pushes everything: on a picture the frame stops with the one
    /// being held, and on a sound it is silence, because a held piece reads no
    /// stretch of its file at all (`ClipPiece.playsSound`). What comes after it
    /// resumes exactly where it left off, which is what keeps the voice with
    /// the shot it belongs to.
    @discardableResult
    mutating func insertHeldTime(atMS ms: Int, forMS length: Int) -> Bool {
        guard length > 0 else { return false }
        if let index = heldTimeIndex(atMS: ms) {
            return trimEnd(ofPiece: index, byMS: length)
        }
        // It is marked as time everything waited for, because that is what it
        // is. Left unmarked it would read as a hold of its own that pushed the
        // picture alone, and the timeline would draw a drift mark on every bar
        // for a hold that drifted nothing (seen on the first run of
        // `hold-pushes-the-sound-walk`).
        return holdFrame(atMS: ms, forMS: length, push: .everything)
    }

    /// Take held time back out: the exact undo of `insertHeldTime`, down to
    /// the two halves either side closing back into the one piece they were.
    ///
    /// Refused where there is no held piece starting at that moment, which is
    /// the honest answer when somebody has edited the clip since: it is not
    /// this call's business to guess which piece was meant.
    @discardableResult
    mutating func removeHeldTime(atMS ms: Int, forMS length: Int) -> Bool {
        guard length > 0, let index = heldTimeIndex(atMS: ms),
              let piece = piece(at: index) else { return false }
        if piece.lengthMS - length >= ClipPiece.shortestMS {
            return trimEnd(ofPiece: index, byMS: -length)
        }
        guard pieces.count > 1 else { return false }
        pieces.remove(at: index)
        // The join the silence was wedged into closes back up. Two pieces that
        // read one continuous stretch of the file at one speed ARE one piece,
        // and leaving them as two would put a seam on the bar where nobody cut.
        if index > 0, index < pieces.count,
           let joined = pieces[index - 1].joined(with: pieces[index]) {
            pieces.replaceSubrange((index - 1)...index, with: [joined])
        }
        settleFirstArrival()
        return true
    }

    /// Close the join in front of piece `index` where the pieces either side
    /// of it read one continuous stretch of the file at one speed, as they do
    /// once a freeze wedged between them has been thrown away. Two such pieces
    /// ARE one piece, and leaving them as two would put a seam on the bar where
    /// nobody cut.
    @discardableResult
    mutating func closeJoin(before index: Int) -> Bool {
        guard index > 0, index < pieces.count,
              let joined = pieces[index - 1].joined(with: pieces[index]) else { return false }
        pieces.replaceSubrange((index - 1)...index, with: [joined])
        settleFirstArrival()
        return true
    }

    /// The held piece STARTING at this moment that a hold elsewhere put there.
    /// A hold that merely covers the moment, and one somebody took themselves
    /// on this very frame, are both somebody else's edit and are left alone.
    func heldTimeIndex(atMS ms: Int) -> Int? {
        guard let index = pieceIndex(atMS: ms), startMS(ofPiece: index) == ms,
              piece(at: index)?.holdPush == .everything else { return nil }
        return index
    }

    /// Give a piece a speed. It keeps the frames it reads and changes how long
    /// they take, so everything after it moves along.
    ///
    /// Refused for a held frame, which reads no stretch of the recording and
    /// so has no speed to give, and for a speed of nought, because a frame
    /// held is made by holding a frame. A speed outside what the player can do
    /// is brought back inside it rather than refused.
    @discardableResult
    public mutating func setSpeed(ofPiece index: Int, percent: Int) -> Bool {
        guard let piece = piece(at: index), !piece.isHeld, percent > 0 else { return false }
        let retimed = piece.atSpeed(percent: percent)
        guard retimed != piece else { return false }
        pieces[index] = retimed
        return true
    }

    /// The piece at `index` turned into its own first frame, held for as long
    /// as it played, arriving at its cut the way it did (`RangeSection.swift`).
    /// Refused for a piece that is already a hold.
    @discardableResult
    public mutating func freeze(ofPiece index: Int) -> Bool {
        guard let piece = piece(at: index), !piece.isHeld else { return false }
        pieces[index] = ClipPiece(sourceInMS: piece.sourceInMS, lengthMS: piece.lengthMS, speedPercent: 0,
                                  transitionIn: piece.transitionIn, pictureHidden: piece.pictureHidden)
        return true
    }

    /// A piece's picture taken off, or put back. False where it already was.
    @discardableResult
    public mutating func setPictureHidden(ofPiece index: Int, _ hidden: Bool) -> Bool {
        guard let piece = piece(at: index), piece.pictureHidden != hidden else { return false }
        pieces[index] = piece.hidingPicture(hidden)
        return true
    }

    /// A piece's sound cleaned this hard, or not at all. False where it
    /// already was.
    @discardableResult
    public mutating func setNoiseReduction(ofPiece index: Int, _ reduction: NoiseReduction?) -> Bool {
        guard let piece = piece(at: index), piece.noiseReduction != reduction else { return false }
        pieces[index] = piece.cleaning(reduction)
        return true
    }

    /// Whether any piece's picture is off.
    public var hidesAnyPicture: Bool { pieces.contains { $0.pictureHidden } }

    /// What is on the cut a piece arrives at, written down
    /// (`ClipTransitions.swift`). Everything that decides WHETHER it may be
    /// written is `setTransition(_:atCut:)`; this is only the writing.
    mutating func setTransitionIn(_ transition: ClipTransition?, ofPiece index: Int) {
        guard pieces.indices.contains(index) else { return }
        pieces[index].transitionIn = transition
        settleFirstArrival()
    }

    /// **The first piece arrives at no cut**, so whatever it is carrying is
    /// taken off it. Run after every edit that can change which piece is first:
    /// a piece carried to the front would otherwise keep a dissolve nobody can
    /// see, and it would reappear the moment it was carried back.
    private mutating func settleFirstArrival() {
        if pieces.first?.transitionIn != nil { pieces[0].transitionIn = nil }
    }
}

// MARK: - What a layer says about its pieces

extension Layer {

    /// The pieces this layer is cut into, in play order, or nil for a layer
    /// that does not occupy time at all.
    ///
    /// A clip nobody has cut answers one piece, which is exactly what its
    /// stretch already said, so every layer with time has pieces and only a
    /// cut one carries them.
    public var clipPieces: ClipPieces? {
        guard let time else { return nil }
        return cuts ?? ClipPieces(single: time)
    }

    /// The stretch of its recording this clip plays, in file milliseconds:
    /// from the first moment any piece reads to the last. Nil for a layer
    /// that does not occupy time.
    public var playedSourceSpanMS: ClosedRange<Int>? {
        guard let pieces = clipPieces else { return nil }
        var low = Int.max, high = Int.min
        for piece in pieces.playback {
            low = min(low, piece.sourceInMS)
            high = max(high, piece.sourceInMS + max(0, piece.sourceLengthMS))
        }
        return low <= high ? low...high : nil
    }

    /// ...the same, in its recording's grid frames (`MovieRef.frameIndex`):
    /// where a stand-in for a frame not yet read is looked for first
    /// (`MovieFramesInHand.frameIndexToShow`).
    public var playedSourceFrames: ClosedRange<Int>? {
        guard let movie, let span = playedSourceSpanMS else { return nil }
        return movie.frameIndex(atSourceMS: span.lowerBound)...movie.frameIndex(atSourceMS: span.upperBound)
    }

    /// Put new pieces on the layer, keeping its stretch in step.
    ///
    /// The pieces are the truth about what plays; `time` is where the row sits
    /// and how long it runs for, and it is written here so the two can never
    /// disagree. **The clip stays where it is and shortens or lengthens from
    /// its end**, because a cut inside a clip is not a reason for the clip to
    /// move away from what a person lined it up with.
    ///
    /// A clip back down to one plain piece stops carrying pieces at all: it is
    /// an ordinary stretch again, and it is written down as one.
    public mutating func setClipPieces(_ pieces: ClipPieces) {
        guard let time else { return }
        let start = time.inMS
        let first = pieces.piece(at: 0)
        self.time = LayerTime(inMS: start, outMS: start + pieces.totalLengthMS,
                              sourceInMS: first?.sourceInMS ?? time.sourceInMS,
                              sourceLengthMS: pieces.sourceLengthMS)
        cuts = pieces.isOnePlainPiece ? nil : pieces
    }
}

// MARK: - Cutting a clip in the document

extension PhotonzDocument {

    /// Cut a clip at a moment of the DOCUMENT's own clock — where the playhead
    /// is. Refused for a moment outside the clip, and for a layer that does
    /// not occupy time.
    @discardableResult
    public mutating func splitClip(_ id: UUID, atMS ms: Int) -> Bool {
        editClip(id) { pieces, time in
            guard ms > time.inMS, ms < time.outMS else { return false }
            return pieces.split(atMS: ms - time.inMS)
        }
    }

    /// Throw a piece of a clip away. The gap closes. Refused on a locked
    /// track, whichever way the piece was picked.
    @discardableResult
    public mutating func removeClipPiece(_ id: UUID, at index: Int) -> Bool {
        guard !isClipOnLockedTrack(id) else { return false }
        return editClip(id) { pieces, _ in pieces.remove(at: index) }
    }

    /// Play a piece of a clip again, straight after itself (`repeatPiece`).
    /// The clip grows by the piece's length and whatever comes after it on
    /// its own track moves along with it, the way a held frame of this track
    /// does, so nothing ends up under it. Refused on a locked track.
    @discardableResult
    public mutating func repeatClipPiece(_ id: UUID, at index: Int) -> Bool {
        guard !isClipOnLockedTrack(id), let was = layer(id: id)?.time?.outMS,
              let length = layer(id: id)?.clipPieces?.piece(at: index)?.lengthMS,
              editClip(id, { pieces, _ in pieces.repeatPiece(at: index) }) else { return false }
        pushHeldTime(id, .thisTrack, atMS: was, byMS: length)
        refreshDuration()
        return true
    }

    /// Put a piece of a clip somewhere else in the order.
    @discardableResult
    public mutating func moveClipPiece(_ id: UUID, from: Int, to: Int) -> Bool {
        editClip(id) { pieces, _ in pieces.move(from: from, to: to) }
    }

    /// Move a piece's start edge later into the recording, or earlier by a
    /// negative amount.
    @discardableResult
    public mutating func trimClipStart(_ id: UUID, ofPiece index: Int, byMS delta: Int) -> Bool {
        editClip(id) { pieces, _ in pieces.trimStart(ofPiece: index, byMS: delta) }
    }

    /// Move a piece's end edge later, or earlier by a negative amount.
    @discardableResult
    public mutating func trimClipEnd(_ id: UUID, ofPiece index: Int, byMS delta: Int) -> Bool {
        editClip(id) { pieces, _ in pieces.trimEnd(ofPiece: index, byMS: delta) }
    }

    /// Hold on the frame under the playhead, for as long as asked, pushing
    /// what the person said a hold should push (`HoldPush.swift`): the clips
    /// after it on its own track, or every unlocked track.
    ///
    /// The rest of the document moves here rather than inside `ClipPieces`,
    /// which can only see the one clip.
    @discardableResult
    public mutating func holdFrame(_ id: UUID, atMS ms: Int,
                                   forMS length: Int = ClipPieces.defaultHoldMS,
                                   push: HoldPush = .whenNobodySays) -> Bool {
        let did = editClip(id) { pieces, time in
            guard ms >= time.inMS, ms < time.outMS else { return false }
            return pieces.holdFrame(atMS: ms - time.inMS, forMS: length, push: push)
        }
        guard did, let start = heldPieceStartMS(id, nearMS: ms),
              let clipIn = layer(id: id)?.time?.inMS, let pieces = layer(id: id)?.clipPieces,
              let index = pieces.pieceIndex(atMS: start - clipIn),
              let held = pieces.piece(at: index) else { return did }
        pushHeldTime(id, push, atMS: start, byMS: held.lengthMS)
        return true
    }

    /// Hold one of a clip's frames for a chosen length.
    ///
    /// A hold that pushes everything takes everything with it as it grows and
    /// shrinks, or the silence it put under itself would stop matching the
    /// frame it is holding.
    @discardableResult
    public mutating func setHoldLength(_ id: UUID, ofPiece index: Int, toMS length: Int) -> Bool {
        let before = layer(id: id)?.clipPieces?.piece(at: index)
        let start = holdStartMS(id, ofPiece: index)
        let did = editClip(id) { pieces, _ in pieces.setHoldLength(ofPiece: index, toMS: length) }
        guard did, let push = before?.holdPush, let start,
              let after = layer(id: id)?.clipPieces?.piece(at: index),
              let was = before?.lengthMS else { return did }
        pushHeldTime(id, push, atMS: start, byMS: after.lengthMS - was)
        return true
    }

    /// Give a piece of a clip a speed, and keep the edit joined up.
    ///
    /// A clip played faster takes less time and one played slower takes
    /// more, so **the clips after it on its own track move along** by however
    /// much it grew or shrank, the way Final Cut's primary storyline and
    /// Premiere's Speed with Ripple Edit do. Without this a clip at 200
    /// percent left a stretch of black where it used to be, and the cut after
    /// it stopped meeting, which took its transition off the screen; one at 50
    /// percent ran over the clip after it. A gap somebody left after the clip
    /// travels with what follows it, at the length they left it.
    ///
    /// Every other track runs on, as a hold of this track does
    /// (`HoldPush.swift`): the music under an edit is not broken up by a clip
    /// being retimed above it. The captions heard off the clip move with it.
    @discardableResult
    public mutating func setClipSpeed(_ id: UUID, ofPiece index: Int, percent: Int) -> Bool {
        let was = layer(id: id)?.time?.outMS
        guard editClip(id, { pieces, _ in pieces.setSpeed(ofPiece: index, percent: percent) }) else {
            return false
        }
        if let was, let now = layer(id: id)?.time?.outMS { rippleOwnTrack(id, fromOutMS: was, toOutMS: now) }
        return true
    }

    /// The clips after `id` on its own track, and the captions heard off it,
    /// moved by however much its end moved. A locked layer stays put.
    mutating func rippleOwnTrack(_ id: UUID, fromOutMS was: Int, toOutMS now: Int) {
        let mine = clipLayerIDs(id)
        let track = heldWithClip(id).subtracting(mine)
        guard now != was, !track.isEmpty else { return }
        // Time comes out from the new end to the old one, and goes in at the
        // old end: either way the moment is the earlier of the two, so a clip
        // that met the old end lands on the new one.
        rippleTime(atMS: min(was, now), byMS: now - was, except: mine, only: track, sparingLocked: true)
    }

    /// Put a transition on one of a clip's cuts, or take one off with nil
    /// (`ClipTransitions.swift`).
    ///
    /// **Nothing moves.** An overlap is paid for with spare media, so the clip
    /// is where it was, as long as it was, with everything after it untouched.
    @discardableResult
    public mutating func setClipTransition(_ id: UUID, atCut index: Int,
                                           to transition: ClipTransition?) -> Bool {
        editClip(id) { pieces, _ in pieces.setTransition(transition, atCut: index) }
    }

    /// One edit to one clip's pieces: read them, change them, write them back
    /// with the layer's stretch kept in step. Nothing is written when the edit
    /// refuses, so a refused cut is not an undo step that does nothing.
    mutating func editClip(_ id: UUID,
                                   _ edit: (inout ClipPieces, LayerTime) -> Bool) -> Bool {
        guard let layer = layer(id: id), let time = layer.time,
              var pieces = layer.clipPieces else { return false }
        guard edit(&pieces, time) else { return false }
        updateLayer(id: id) { $0.setClipPieces(pieces) }
        // A layer that comes on and goes off again is re-cut to the length it
        // now has, or the words would fade out on the old end and stay gone
        // (`TitleTime.refitFade`). Nothing at all for a clip, which carries no
        // fade of this shape.
        refitFade(id, was: time)
        // A document that was told how long it runs for is told again, because
        // the thing it was measuring just changed length. Without this, a clip
        // cut down to six seconds still had a ten second ruler, a transport
        // counting to ten and four seconds of nothing at the end
        // (`refreshDuration`, the same rule `applyTrim` follows).
        refreshDuration()
        return true
    }
}
