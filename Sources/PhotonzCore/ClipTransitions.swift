import CoreGraphics
import Foundation

// A transition at a cut (`docs/design/video-transitions.md`).
//
// **A transition is not a filter on a clip. It is a relationship between the
// two pieces either side of a join**, so everything here is asked by naming the
// CUT, and what it costs is taken from both sides.
//
// Where it is written down is the one thing that reads like a compromise and is
// not: it is stored on the piece that ARRIVES at the cut. A cut in this model
// has no object of its own — it is the moment one piece stops and the next
// starts (`ClipPieces`, "a split adds a piece to a clip, never a second clip")
// — and a piece carried somewhere else in the order has to take how it arrives
// with it. Keyed by a join NUMBER instead, every reorder, split and delete
// would have to renumber a second list, and the day one of them forgot, a
// dissolve would appear at a cut nobody put it at. Read, drawn, selected and
// paid for, it is a property of the cut; the piece is only where it lives.
//
// The other rule worth stating once: **an overlap is paid for with spare media,
// never with position.** Putting a dissolve on a cut moves no piece, changes no
// length and shifts nothing after it. What it spends is frames the recording
// already has and the clip is not playing; and where the recording has none
// left, the side that ran out holds its edge frame for the rest, the way
// Premiere fills a transition with repeated frames. A transition is never
// refused for want of spare (the user, 2026-10-29: "wouldn't it just pause the
// frame on one? And then pause the frame on the other and rotate the view").

/// What happens at a cut.
///
/// The six the picker draws (`video-transition-wt.html`): two dips that need
/// nothing but the time each shot already has, and four that put both shots
/// on screen together and so spend spare media either side of the cut.
public enum ClipTransitionKind: String, CaseIterable, Hashable, Codable, Sendable {
    /// Both shots on screen together, one coming up as the other goes down.
    case dissolve
    /// The picture goes through black and comes back.
    case dipToBlack
    /// ...and through white.
    case dipToWhite
    /// The incoming shot slides in from the right and pushes the outgoing one
    /// off to the left.
    case push
    /// The incoming shot is uncovered from the left edge across.
    case wipe
    /// A dissolve that goes out of focus on the way through and comes back.
    case blurThrough
    /// The six that turn in depth (`DepthTransitions.swift`): the outgoing
    /// shot is the front of a card and the incoming one its back, and the card
    /// turns over.
    case flip
    /// The two shots are faces of a box that turns.
    case cube
    /// The outgoing shot swings away like a door on one edge and uncovers the
    /// incoming one, which comes forward.
    case swing
    /// The outgoing shot parts down the middle into two doors that open toward
    /// you, and the incoming one comes forward through them.
    case doorway
    /// The outgoing shot swings away on one edge and the incoming one swings
    /// in on the other, like a revolving door.
    case revolve
    /// Both shots sink back into depth, slide across turned like cards on a
    /// carousel, and the incoming one comes forward.
    case pushInDepth
    /// The modern set (`ModernTransitions.swift`): the moves a launch film
    /// makes at a join, each quick, on a curve with energy, and smeared where
    /// something moves. The camera whips across from one shot to the next.
    case whipPan
    /// The camera flies into the outgoing shot and out of the incoming one.
    case zoomThrough
    /// The outgoing shot spins away and the incoming one spins in.
    case spin
    /// A hard cut under a burst of light that adds to the picture.
    case flash
    /// Warm light washes across while the shots cross.
    case lightLeak
    /// A band of light crosses the picture and uncovers the incoming shot.
    case lightSweep
    /// The incoming shot opens out of the middle in a growing circle.
    case circleReveal
    /// The incoming shot slides over the outgoing one, which drifts back
    /// a third as far and darkens.
    case slide
    /// One element of the outgoing shot (a region, or a layer by name) flies
    /// and grows into its place in the incoming one while the rest of the
    /// frame dissolves softly round it (`MatchCutTransitions.swift`).
    case matchCut

    public var title: String {
        switch self {
        case .dissolve: "Cross dissolve"
        case .dipToBlack: "Dip to black"
        case .dipToWhite: "Dip to white"
        case .push: "Push"
        case .wipe: "Wipe"
        case .blurThrough: "Blur through"
        case .flip: "Flip"
        case .cube: "Cube"
        case .swing: "Swing"
        case .doorway: "Doorway"
        case .revolve: "Revolve"
        case .pushInDepth: "Push in depth"
        case .whipPan: "Whip pan"
        case .zoomThrough: "Zoom through"
        case .spin: "Spin"
        case .flash: "Flash"
        case .lightLeak: "Light leak"
        case .lightSweep: "Light sweep"
        case .circleReveal: "Circle reveal"
        case .slide: "Slide"
        case .matchCut: "Match cut"
        }
    }

    /// What a person sees it do, in a few words: the second line of its tile
    /// in the picker. Never the editor's own A and B, which mean nothing to
    /// somebody browsing (triage, 2026-11-27).
    public var seen: String {
        switch self {
        case .dissolve: "Fades into the next shot"
        case .dipToBlack: "Fades through black"
        case .dipToWhite: "Fades through white"
        case .push: "Slides the next shot in"
        case .wipe: "Uncovers the next shot"
        case .blurThrough: "Blurs into the next shot"
        case .flip: "Turns over like a card"
        case .cube: "Turns like a box"
        case .swing: "Swings away like a door"
        case .doorway: "Opens like two doors"
        case .revolve: "Turns like a revolving door"
        case .pushInDepth: "Slides past in depth"
        case .whipPan: "Whips across to the next shot"
        case .zoomThrough: "Zooms through to the next shot"
        case .spin: "Spins into the next shot"
        case .flash: "Cuts on a flash of light"
        case .lightLeak: "Warm light washes across"
        case .lightSweep: "Light sweeps the next shot in"
        case .circleReveal: "Opens in a growing circle"
        case .slide: "Slides over the last shot"
        case .matchCut: "Carries one thing into the next shot"
        }
    }

    /// The modern set, in the order the picker lists them after the ones in
    /// depth (`ModernTransitions.swift`).
    public static let modern: [ClipTransitionKind] = [.whipPan, .zoomThrough, .spin, .flash, .lightLeak,
                                                      .lightSweep, .circleReveal, .slide]

    /// Whether this is one of the modern set.
    public var isModern: Bool { Self.modern.contains(self) }

    /// Whether what it moves is smeared unless somebody turns that off: the
    /// modern kinds that carry a picture across the frame. A move that fast
    /// without a smear strobes, which is the cheap look the set replaces.
    public var defaultMotionBlur: Bool {
        switch self {
        case .whipPan, .zoomThrough, .spin, .slide, .matchCut: true
        default: false
        }
    }

    /// The sound it carries unless somebody changes it: a whoosh for the
    /// quick moves, a hit under a flash, a swell into a light leak, cut from
    /// the video's own music (`TransitionSoundBars.swift`). The older set is
    /// silent, so nothing written before sounds existed starts making one.
    public var defaultSound: MusicEffectKind? {
        switch self {
        case .whipPan, .zoomThrough, .spin, .lightSweep, .slide, .circleReveal: .whoosh
        case .flash: .hit
        case .lightLeak: .riser
        default: nil
        }
    }

    /// How the colour a dip goes through meets the picture: laid over it for
    /// the dips, added to it for a flash, so the picture burns out to white
    /// rather than being covered by a white card.
    public var dipBlend: BlendMode { self == .flash ? .add : .normal }

    /// The ones that turn the pictures in depth, in the order the picker and
    /// the Add Transition menu list them after the flat ones.
    public static let inDepth: [ClipTransitionKind] = [.flip, .cube, .swing, .doorway, .revolve, .pushInDepth]

    /// Whether this one turns the pictures in depth.
    public var isInDepth: Bool { Self.inDepth.contains(self) }

    /// Whether it goes one way or another (the Direction row): the ones in
    /// depth do. A doorway's doors part sideways for left and right and top
    /// and bottom for up and down.
    /// Of the modern set, the ones that travel do too, and a spin turns one
    /// way or the other.
    public var hasDirection: Bool {
        isInDepth || [.whipPan, .slide, .lightSweep, .spin].contains(self)
    }

    /// **The distinction the whole feature turns on.** The ones that need an
    /// overlap put both pieces on screen together, so they spend spare media.
    /// The dips do not: each piece plays the frames it already had and the
    /// picture fades through a colour between them.
    public var needsOverlap: Bool { dipColorHex == nil }

    /// The colour the picture goes through, or nil where it goes through no
    /// colour at all.
    public var dipColorHex: String? {
        switch self {
        case .dipToBlack: "#000000"
        case .dipToWhite, .flash: "#FFFFFF"
        case .dissolve, .push, .wipe, .blurThrough, .flip, .cube, .swing, .doorway, .revolve, .pushInDepth,
             .whipPan, .zoomThrough, .spin, .lightLeak, .lightSweep, .circleReveal, .slide, .matchCut: nil
        }
    }

    /// How long a new one is when nobody has said. A dip gets a second, half
    /// of it going out and half coming back in, which is Premiere's and Final
    /// Cut's length and the transition mock's (`video-transition-wt.html`,
    /// "1.0s"): at four tenths it spent a fifth of a second each way, six
    /// frames, and played as two hard cuts. The kinds that overlap keep four
    /// tenths, since every millisecond of theirs is spare media spent.
    ///
    /// The modern set takes the lengths launch films give a join, a quarter
    /// to six tenths of a second (`queue/audits/2026-12-06-modern-transitions.json`,
    /// the reference study).
    public var defaultLengthMS: Int {
        switch self {
        // Whole tenths, the way the panel says a length.
        case .whipPan: return 400
        case .zoomThrough: return 500
        case .spin: return 500
        case .flash: return 300
        case .lightLeak: return 600
        case .lightSweep, .circleReveal, .slide: return 500
        // Eighteen frames: the morphs of the reference board (Apple
        // Intelligence, Stripe Sessions) take 12 to 20.
        case .matchCut: return 600
        default: break
        }
        if isInDepth { return 800 }
        return needsOverlap ? ClipTransition.defaultLengthMS : 1000
    }

    /// The curve a new one runs on: straight for the flat ones, the way they
    /// always ran, and easing in and out for the ones that turn in depth, so
    /// a card leaves its rest and lands on it the way Keynote's do.
    ///
    /// The modern set runs on curves with energy: a whip, a zoom and a spin
    /// leave their rest slowly, tear through the middle and land soft; a
    /// reveal and a slide go out fast and settle.
    public var defaultCurve: EasingCurve {
        switch self {
        case .whipPan, .zoomThrough, .spin, .lightSweep: .custom(x1: 0.65, y1: 0, x2: 0.35, y2: 1)
        // Off its rest in a frame rather than at full speed on the first
        // one, which reads as a jump, then a long soft landing.
        case .circleReveal, .slide: .custom(x1: 0.35, y1: 0, x2: 0.1, y2: 1)
        case .lightLeak: .easeInOut
        // A spring with no bounce (critically damped, the way SwiftUI's
        // smooth spring settles): away fast, landing long and soft. Fitted to
        // 1 - (1 + 7t)e^(-7t) within 2 percent.
        case .matchCut: .custom(x1: 0.25, y1: 0.25, x2: 0.15, y2: 1)
        default: isInDepth ? .easeInOut : .linear
        }
    }

    /// The few words under its name in the picker, saying what it costs;
    /// nothing for one that costs nothing, never a "no overlap".
    public var note: String? {
        needsOverlap ? "needs overlap" : nil
    }
}

/// Where an overlap sits against its cut (`video-transition-wt.html`,
/// `#rowAlign`): Premiere's Alignment, End at Cut, Center at Cut and Start at
/// Cut, in the words the panel uses.
///
/// **It decides which side pays.** Before the cut, the incoming shot comes up
/// early, so it spends only the spare before its in point; after the cut, the
/// outgoing one runs on, so it spends only the spare after its out point. That
/// is what lets a clip dropped from its very first frame take a dissolve at
/// all: there is nothing before it to borrow, and after the cut asks for none.
public enum ClipTransitionAlignment: String, CaseIterable, Hashable, Codable, Sendable {
    case before
    case across
    case after

    public var title: String {
        switch self {
        case .before: "Before the cut"
        case .across: "Across it"
        case .after: "After it"
        }
    }
}

/// A transition, as it is written down: what it does, how long it takes,
/// where it sits against its cut and, for a dip, how long it holds on its
/// colour.
///
/// Nothing about WHICH cut, because that is the cut it is on.
public struct ClipTransition: Hashable, Codable, Sendable {

    /// How long one that overlaps is when nobody has said: four tenths of a
    /// second, which is long enough to read as a transition and short enough
    /// not to be the thing you remember about the edit. A dip has its own,
    /// longer one (`ClipTransitionKind.defaultLengthMS`).
    public static let defaultLengthMS = 400

    /// The shortest one worth having. Below about a tenth of a second a
    /// dissolve is a flicker and a dip is a blink.
    public static let shortestMS = 100

    public var kind: ClipTransitionKind
    /// How long it takes, in milliseconds: the overlap for the kinds that have
    /// one, the fade down plus the fade up for a dip. A hold is not in it.
    public var lengthMS: Int
    /// Where the overlap sits. Kept on a dip too, so a dissolve that became a
    /// dip and back again sits where it did, but a dip is always drawn across
    /// its cut: it borrows nothing, so there is no side to choose.
    public var alignment: ClipTransitionAlignment
    /// How long a dip stays on its colour between the fade down and the fade
    /// up. **The one thing about a transition that moves time**: the clip
    /// after the cut starts this much later (`PhotonzDocument.setTransition`).
    /// Always nought for a kind that overlaps, and at a join inside one clip,
    /// where there is no gap to hold in: a hold asked for there cuts the clip
    /// in two first (`PhotonzDocument.holdOnColour`).
    public var holdMS: Int
    /// How it gets from one side to the other: the one list of curves keys
    /// use (`EasingCurve`). It shapes the picture only: how far a dissolve has
    /// come up, how far a push has pushed, and each half of a dip on its own,
    /// so a dip is all colour on the cut whatever the curve. The sound keeps
    /// its constant-power cross-fade (`TransitionSound.swift`). Linear, the
    /// way every transition ran before curves existed, is what a missing one
    /// reads as.
    public var curve: EasingCurve
    /// Which way it goes, for a kind that goes one way or another
    /// (`ClipTransitionKind.hasDirection`): the way the outgoing shot leaves,
    /// so the incoming one arrives from the other side. Left, the way a push
    /// has always gone, is what a missing one reads as.
    public var direction: TitleDirection
    /// Whether what moves is smeared along the way it went while the shutter
    /// is open (`MotionSmear.swift`), the way a camera would film it. Off
    /// unless asked for, so every transition written before it plays as it did.
    public var motionBlur: Bool
    /// The sound that lands with it, cut from the video's own music
    /// (`TransitionSoundBars.swift`), or nil for none. The kind's own
    /// (`ClipTransitionKind.defaultSound`) until somebody changes it. Where
    /// the video has no music there is nothing to cut one from, and it is
    /// silent whatever this says: never a synthesised stand-in.
    public var sound: MusicEffectKind?
    /// What a match cut carries across (`TransitionMatch`): a region of each
    /// shot, or layers by name. Nil is Magic Move over every name the two
    /// shots share. Kept whatever the kind, so a match cut changed to a
    /// dissolve and back still carries what it did.
    public var match: TransitionMatch?

    public init(kind: ClipTransitionKind, lengthMS: Int? = nil,
                alignment: ClipTransitionAlignment = .across, holdMS: Int = 0,
                curve: EasingCurve? = nil, direction: TitleDirection = .left,
                motionBlur: Bool? = nil, match: TransitionMatch? = nil) {
        self.kind = kind
        self.lengthMS = max(Self.shortestMS, lengthMS ?? kind.defaultLengthMS)
        self.alignment = alignment
        self.holdMS = kind.needsOverlap ? 0 : max(0, holdMS)
        self.curve = curve ?? kind.defaultCurve
        self.direction = direction
        self.motionBlur = motionBlur ?? kind.defaultMotionBlur
        self.sound = kind.defaultSound
        self.match = match.flatMap { $0.isEmpty ? nil : $0 }
    }

    private enum CodingKeys: String, CodingKey {
        case kind, lengthMS, alignment, holdMS, curve, direction, motionBlur, sound, match
    }

    /// What a sound turned off is written as.
    static let soundOff = "off"

    /// Every transition written before placement and holds existed sat across
    /// its cut and held nothing, and every one written before curves ran
    /// straight, so that is what a missing one reads as.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(kind: try c.decode(ClipTransitionKind.self, forKey: .kind),
                  lengthMS: try c.decode(Int.self, forKey: .lengthMS),
                  alignment: try c.decodeIfPresent(ClipTransitionAlignment.self, forKey: .alignment) ?? .across,
                  holdMS: try c.decodeIfPresent(Int.self, forKey: .holdMS) ?? 0,
                  curve: try c.decodeIfPresent(EasingCurve.self, forKey: .curve) ?? .linear,
                  direction: try c.decodeIfPresent(TitleDirection.self, forKey: .direction) ?? .left,
                  // Missing is the kind's own default: off for every kind
                  // written before the modern set, so those read as they did.
                  motionBlur: try c.decodeIfPresent(Bool.self, forKey: .motionBlur),
                  match: try c.decodeIfPresent(TransitionMatch.self, forKey: .match))
        // Missing is the kind's own; "off" is none; a word nobody knows is
        // the kind's own too, rather than a document that will not open.
        if let word = try c.decodeIfPresent(String.self, forKey: .sound) {
            sound = word == Self.soundOff ? nil : (MusicEffectKind(rawValue: word) ?? kind.defaultSound)
        }
    }

    /// ...and one that still does writes exactly what it always wrote.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind)
        try c.encode(lengthMS, forKey: .lengthMS)
        if alignment != .across { try c.encode(alignment, forKey: .alignment) }
        if holdMS != 0 { try c.encode(holdMS, forKey: .holdMS) }
        if curve != .linear { try c.encode(curve, forKey: .curve) }
        if direction != .left { try c.encode(direction, forKey: .direction) }
        if motionBlur != kind.defaultMotionBlur { try c.encode(motionBlur, forKey: .motionBlur) }
        if sound != kind.defaultSound { try c.encode(sound?.rawValue ?? Self.soundOff, forKey: .sound) }
        try c.encodeIfPresent(match, forKey: .match)
    }

    /// Where it is drawn: where it was put for a kind that overlaps, across
    /// the cut for a dip.
    public var drawnAlignment: ClipTransitionAlignment { kind.needsOverlap ? alignment : .across }

    /// How much of it falls before the cut, and how much after. Across it, an
    /// odd number of milliseconds puts the spare one on the far side, so the
    /// two halves always add back up to the length somebody asked for.
    public var beforeMS: Int {
        switch drawnAlignment {
        case .before: lengthMS
        case .across: lengthMS / 2
        case .after: 0
        }
    }
    public var afterMS: Int { lengthMS - beforeMS }

    /// The whole stretch it is on screen for: the length, and the hold in the
    /// middle of it.
    public var spanMS: Int { lengthMS + holdMS }

    /// The same transition, a different length.
    public func withLength(_ ms: Int) -> ClipTransition {
        var longer = self
        longer.lengthMS = max(Self.shortestMS, ms)
        return longer
    }

    /// How far through a transition on a cut at `cutAtMS` a moment is, nought
    /// at its first frame and one at the frame after its last. `cutAtMS` is
    /// where the outgoing side stops; a hold puts the incoming side's start
    /// `holdMS` after it.
    public static func progress(atMS ms: Int, cutAtMS: Int, _ transition: ClipTransition) -> Double {
        let raw = Double(ms - (cutAtMS - transition.beforeMS)) / Double(max(1, transition.spanMS))
        return min(max(raw, 0), 1)
    }

    /// How much of a dip's colour is up at a moment: rising to all of it on
    /// the cut, all of it for the hold, and falling away again after.
    public static func dipAmount(atMS ms: Int, cutAtMS: Int, _ transition: ClipTransition) -> Double {
        let back = cutAtMS + transition.holdMS
        let amount: Double
        if ms < cutAtMS {
            amount = Double(ms - (cutAtMS - transition.beforeMS)) / Double(max(1, transition.beforeMS))
        } else if ms < back {
            amount = 1
        } else {
            amount = 1 - Double(ms - back) / Double(max(1, transition.afterMS))
        }
        return min(max(amount, 0), 1)
    }

    /// How far through the picture is at a moment: `progress` run through the
    /// transition's curve. What a dissolve's incoming shot, a push and a wipe
    /// are drawn at.
    public static func shownProgress(atMS ms: Int, cutAtMS: Int, _ transition: ClipTransition) -> Double {
        transition.curve.value(at: progress(atMS: ms, cutAtMS: cutAtMS, transition))
    }

    /// How much of a dip's colour is up at a moment, along its curve: the fade
    /// down runs the curve from the bottom to all colour on the cut, the hold
    /// is all colour, and the fade up runs the same curve from all colour back
    /// to none.
    ///
    /// A flash keeps its own shape whatever the curve: the light builds late
    /// and steep into the cut and falls away fast after it, the way a burst
    /// of exposure does, so most of its length is the picture and only the
    /// frames either side of the cut are burnt out.
    public static func shownDipAmount(atMS ms: Int, cutAtMS: Int, _ transition: ClipTransition) -> Double {
        let back = cutAtMS + transition.holdMS
        let flash = transition.kind == .flash
        let amount: Double
        if ms < cutAtMS {
            let t = Double(ms - (cutAtMS - transition.beforeMS)) / Double(max(1, transition.beforeMS))
            amount = flash ? pow(min(max(t, 0), 1), ClipTransition.flashRise) : transition.curve.value(at: t)
        } else if ms < back {
            amount = 1
        } else {
            let t = Double(ms - back) / Double(max(1, transition.afterMS))
            amount = flash ? pow(1 - min(max(t, 0), 1), ClipTransition.flashFall) : 1 - transition.curve.value(at: t)
        }
        return min(max(amount, 0), 1)
    }

    /// The shape of a flash's light: how steeply it builds into the cut and
    /// falls away after it (`shownDipAmount`).
    static let flashRise = 1.6
    static let flashFall = 2.0

    /// The lengths the Length dropdown offers, before a cut says how long it
    /// can afford.
    public static let lengthStopsMS = [200, 400, 600, 800, 1000, 1500, 2000, 3000]

    /// The holds the Hold on black dropdown offers (`#selHold`, "0.0s" to
    /// "3.0s" and on).
    public static let holdStopsMS = [0, 500, 1000, 2000, 3000, 5000]
}

/// One cut of a clip, and everything it can afford.
///
/// Handed out rather than stored: every number on it is read off the two pieces
/// at the moment it is asked for, so a piece that was just trimmed cannot leave
/// a stale bill on screen.
public struct ClipCut: Hashable, Sendable {

    /// The piece that ARRIVES here. A cut is the arrival of a piece, so this
    /// number names it, and it is never nought: nothing arrives at the start.
    public let index: Int
    /// Where the cut is, measured from the clip's own start.
    public let atMS: Int
    /// The piece going out and the piece coming in.
    public let outgoing: ClipPiece
    public let incoming: ClipPiece
    /// Frames the recording still has after the outgoing piece's last one, in
    /// timeline milliseconds. Nil where nothing stops it at all: a held frame
    /// can be held as long as you like.
    public let spareAfterOutMS: Int?
    /// Frames the recording has before the incoming piece's first one.
    public let spareBeforeInMS: Int?
    /// Whether both sides read one recording. Always so inside one clip;
    /// between two clips only when they are two stretches of the same file.
    public let readsOneRecording: Bool

    public init(index: Int, atMS: Int, outgoing: ClipPiece, incoming: ClipPiece,
                spareAfterOutMS: Int?, spareBeforeInMS: Int?, readsOneRecording: Bool = true) {
        self.readsOneRecording = readsOneRecording
        self.index = index
        self.atMS = atMS
        self.outgoing = outgoing
        self.incoming = incoming
        self.spareAfterOutMS = spareAfterOutMS
        self.spareBeforeInMS = spareBeforeInMS
    }

    /// What is on this cut, if anything. Nothing is a hard cut, which is what
    /// every cut is until somebody says otherwise.
    public var transition: ClipTransition? { incoming.transitionIn }

    /// Whether the two sides read the same frames of the recording — which is
    /// what a plain split leaves, and the one case where a dissolve would blend
    /// a picture with itself and NOTHING VISIBLE WOULD HAPPEN.
    ///
    /// Said out loud rather than quietly allowed, because a feature that looks
    /// broken on the first press is worse than one that is not there.
    public var isContinuous: Bool {
        readsOneRecording && outgoing.carriesOn(into: incoming)
    }

    /// The longest a transition of this kind may be here, placed where it
    /// can pay for the most.
    public func longestMS(of kind: ClipTransitionKind) -> Int {
        ClipTransitionAlignment.allCases.map { longestMS(of: kind, aligned: $0) }.max() ?? 0
    }

    /// The longest a transition of this kind may be here, placed `aligned`.
    ///
    /// **It may not reach past the middle of either piece it joins**, so two
    /// cuts on one piece can never fight over the same frames. Spare media
    /// does not limit it: what the recording cannot pay for, the edge frame
    /// holds (`heldFromOutgoingMS`). Before the cut the whole of it lies over
    /// the outgoing piece, after it over the incoming one, and across it half
    /// over each.
    public func longestMS(of kind: ClipTransitionKind, aligned: ClipTransitionAlignment) -> Int {
        let middles = min(outgoing.lengthMS, incoming.lengthMS)
        guard kind.needsOverlap else { return middles }
        switch aligned {
        case .across: return middles
        case .before: return outgoing.lengthMS / 2
        case .after: return incoming.lengthMS / 2
        }
    }

    /// The longest REAL FOOTAGE pays for here, placed `aligned`, with no frame
    /// held: the smaller of `longestMS(of:aligned:)` and the spare on the side
    /// it borrows from (before the cut the incoming piece reads early, after
    /// it the outgoing one runs on, and across it each does half).
    public func footageMS(of kind: ClipTransitionKind, aligned: ClipTransitionAlignment) -> Int {
        let middles = min(outgoing.lengthMS, incoming.lengthMS)
        guard kind.needsOverlap else { return middles }
        switch aligned {
        case .across:
            guard let spare = smallestSpareMS else { return middles }
            return min(middles, 2 * spare)
        case .before:
            return min(outgoing.lengthMS / 2, spareBeforeInMS ?? .max)
        case .after:
            return min(incoming.lengthMS / 2, spareAfterOutMS ?? .max)
        }
    }

    /// The longest this very transition may be here, where it sits.
    public func longestMS(for transition: ClipTransition) -> Int {
        longestMS(of: transition.kind, aligned: transition.alignment)
    }

    /// Where `kind`, `lengthMS` long, sits on this cut and how long it is
    /// there, preferring `alignment`: wherever real footage pays for all of
    /// it, tried at `alignment`, then across the cut, then on the side with
    /// the most spare; else at `alignment`, or across, with the edge frames
    /// held for what footage cannot pay. Nil only where the pieces are too
    /// short to hold it at all.
    public func placement(of kind: ClipTransitionKind, lengthMS asked: Int,
                          preferring alignment: ClipTransitionAlignment)
        -> (alignment: ClipTransitionAlignment, lengthMS: Int)? {
        var order: [ClipTransitionAlignment] = [alignment, .across]
        order += ClipTransitionAlignment.allCases
            .filter { !order.contains($0) }
            .sorted { footageMS(of: kind, aligned: $0) > footageMS(of: kind, aligned: $1) }
        let wanted = max(ClipTransition.shortestMS, asked)
        func length(_ aligned: ClipTransitionAlignment) -> Int { min(wanted, longestMS(of: kind, aligned: aligned)) }
        func fits(_ aligned: ClipTransitionAlignment) -> Bool { length(aligned) >= ClipTransition.shortestMS }
        guard let first = order.first(where: fits) else { return nil }
        // The length it gets where it would sit; footage elsewhere wins only
        // at that same length, so a held frame never costs it length.
        let full = length(first)
        let paid = order.first { length($0) >= full && footageMS(of: kind, aligned: $0) >= full }
        return (paid ?? first, full)
    }

    /// The smaller of the two sides' spare, or nil when neither side has
    /// anything stopping it.
    public var smallestSpareMS: Int? {
        switch (spareAfterOutMS, spareBeforeInMS) {
        case (nil, nil): return nil
        case let (after?, nil): return after
        case let (nil, before?): return before
        case let (after?, before?): return Swift.min(after, before)
        }
    }

    /// Whether this cut can take a transition of this kind at all.
    public func canAfford(_ kind: ClipTransitionKind) -> Bool {
        longestMS(of: kind) >= ClipTransition.shortestMS
    }

    /// What is actually drawn: what was asked for, never longer than this cut
    /// can pay for. The two are the same every time a length went through
    /// `setTransition`, and they part company only when a later trim ate the
    /// spare the transition was already spending — which the panel says out
    /// loud rather than leaving somebody to notice.
    public var drawnTransition: ClipTransition? {
        guard var asked = transition else { return nil }
        let longest = longestMS(for: asked)
        guard longest >= ClipTransition.shortestMS else { return nil }
        asked.lengthMS = Swift.min(asked.lengthMS, longest)
        return asked
    }

    /// How much spare the outgoing side is spending, running on past its out
    /// point. Nought for anything that needs no overlap.
    public var spentFromOutgoingMS: Int {
        guard let drawn = drawnTransition, drawn.kind.needsOverlap else { return 0 }
        return min(drawn.afterMS, spareAfterOutMS ?? .max)
    }

    /// How much spare the incoming side is spending, coming up before its in
    /// point.
    public var spentFromIncomingMS: Int {
        guard let drawn = drawnTransition, drawn.kind.needsOverlap else { return 0 }
        return min(drawn.beforeMS, spareBeforeInMS ?? .max)
    }

    /// How long the outgoing side holds its last frame, running on past the
    /// end of its recording: what of its share the spare could not pay for.
    public var heldFromOutgoingMS: Int {
        guard let drawn = drawnTransition, drawn.kind.needsOverlap else { return 0 }
        return drawn.afterMS - spentFromOutgoingMS
    }

    /// How long the incoming side holds its first frame, coming up before the
    /// start of its recording.
    public var heldFromIncomingMS: Int {
        guard let drawn = drawnTransition, drawn.kind.needsOverlap else { return 0 }
        return drawn.beforeMS - spentFromIncomingMS
    }

    /// Whether the transition here holds an edge frame anywhere.
    public var holdsFrames: Bool { heldFromOutgoingMS + heldFromIncomingMS > 0 }
}

/// What one clip looks like at one moment: the frame it is playing, the frame
/// dissolving into it, and the colour it is going through.
///
/// **One answer, two readers.** The canvas draws this and the exporter
/// photographs it, so what plays and what is written to a file cannot be two
/// different pictures.
public struct ClipMoment: Hashable, Sendable {
    /// Where in the recording the frame on screen comes from.
    public let sourceMS: Int
    /// The frame coming in over it, while a dissolve is running.
    public let incomingSourceMS: Int?
    /// How far up that incoming frame is, nought to one.
    public let incomingOpacity: Double
    /// The colour the picture is going through, while a dip is running.
    public let dipColorHex: String?
    /// How far through it, nought to one, one being all the way.
    public let dipOpacity: Double
    /// Which transition is running, and how far through it, nought at its
    /// first frame and one at the frame after its last. Nil and nought when
    /// none is.
    public let kind: ClipTransitionKind?
    public let progress: Double
    /// Which way it goes, for a kind that goes one way or another.
    public let direction: TitleDirection
    /// Whether what moves is smeared while the shutter is open.
    public let motionBlur: Bool
    /// For a match cut, what it carries and how far through it is on plain
    /// time (`MatchCutMoment`). Nil for every other kind.
    public let matching: MatchCutMoment?

    public init(sourceMS: Int, incomingSourceMS: Int? = nil, incomingOpacity: Double = 0,
                dipColorHex: String? = nil, dipOpacity: Double = 0,
                kind: ClipTransitionKind? = nil, progress: Double = 0, direction: TitleDirection = .left,
                motionBlur: Bool = false, matching: MatchCutMoment? = nil) {
        self.motionBlur = motionBlur
        self.matching = matching
        self.sourceMS = sourceMS
        self.incomingSourceMS = incomingSourceMS
        self.incomingOpacity = incomingOpacity
        self.dipColorHex = dipColorHex
        self.dipOpacity = dipOpacity
        self.kind = kind
        self.progress = progress
        self.direction = direction
    }

    /// Whether anything at all is happening here beyond one frame playing.
    public var isMidTransition: Bool { incomingSourceMS != nil || dipColorHex != nil }
}

// MARK: - What a clip's pieces say about their cuts

extension ClipPieces {

    /// Every cut in this clip, named by the piece that arrives at it. Empty for
    /// a clip nobody has cut, which has no cuts to put anything on.
    public var cutIndices: [Int] { count > 1 ? Array(1..<count) : [] }

    /// Whether anything at all is on any of them.
    public var hasAnyTransition: Bool { cutIndices.contains { transition(atCut: $0) != nil } }

    /// One cut, with what it can afford worked out.
    public func cut(at index: Int) -> ClipCut? {
        guard cutIndices.contains(index),
              let outgoing = piece(at: index - 1), let incoming = piece(at: index) else { return nil }
        return ClipCut(index: index, atMS: startMS(ofPiece: index),
                       outgoing: outgoing, incoming: incoming,
                       // The same two questions a trim asks, answered by the
                       // same arithmetic: how much recording is left past this
                       // edge. A transition spends exactly what a trim would.
                       spareAfterOutMS: trimEndRange(ofPiece: index - 1)?.out,
                       spareBeforeInMS: trimStartRange(ofPiece: index)?.out.map { abs($0) })
    }

    /// Every cut, in order.
    public var cuts: [ClipCut] { cutIndices.compactMap { cut(at: $0) } }

    /// What is on a cut.
    public func transition(atCut index: Int) -> ClipTransition? { cut(at: index)?.transition }

    /// Put a transition on a cut, or take one off with nil.
    ///
    /// **Refused rather than shortened** when the cut cannot pay for the length
    /// asked for: a dissolve that quietly came out half as long as the number
    /// somebody typed is the app deciding something and not saying so. The
    /// caller clamps with `ClipCut.longestMS(of:)` and then asks.
    @discardableResult
    public mutating func setTransition(_ transition: ClipTransition?, atCut index: Int) -> Bool {
        guard let cut = cut(at: index) else { return false }
        if let transition {
            guard transition.lengthMS >= ClipTransition.shortestMS,
                  transition.lengthMS <= cut.longestMS(for: transition),
                  // Inside one clip the pieces butt: there is no gap to hold
                  // on black in.
                  transition.holdMS == 0 else { return false }
        }
        guard transition != cut.transition else { return false }
        setTransitionIn(transition, ofPiece: index)
        return true
    }

    // MARK: What is on screen at a moment

    /// The cut whose transition is running at this moment, if one is.
    ///
    /// At most one can be: a transition may not reach past the middle of either
    /// piece it joins (`ClipCut.longestMS(of:)`), so two of them can touch and
    /// never overlap.
    public func transitionCut(atMS ms: Int) -> (cut: ClipCut, transition: ClipTransition)? {
        for cut in cuts {
            guard let drawn = cut.drawnTransition else { continue }
            if ms >= cut.atMS - drawn.beforeMS && ms < cut.atMS + drawn.holdMS + drawn.afterMS {
                return (cut, drawn)
            }
        }
        return nil
    }

    /// **What this clip looks like at a moment of its own clock.** The one
    /// answer the canvas draws and the exporter photographs.
    public func moment(atMS ms: Int) -> ClipMoment? {
        guard let index = pieceIndex(atMS: ms) else { return nil }
        let moment = min(max(0, ms), totalLengthMS)
        let plain = pieces[index].sourceMS(atOffsetMS: moment - startMS(ofPiece: index))
        guard let (cut, transition) = transitionCut(atMS: moment) else {
            return ClipMoment(sourceMS: plain)
        }
        // How far through the transition we are, nought at its first frame and
        // one at the frame after its last.
        let progress = ClipTransition.shownProgress(atMS: moment, cutAtMS: cut.atMS, transition)
        if transition.kind.needsOverlap {
            // Both pieces are playing, each from its own clock. Before the cut
            // the INCOMING one is reading early, out of the spare before its in
            // point; after it the OUTGOING one is running on, out of the spare
            // after its out point. Neither piece moved and neither got longer.
            let out = readingOn(piece: cut.index - 1, atMS: moment)
            let into = readingOn(piece: cut.index, atMS: moment)
            return ClipMoment(sourceMS: out, incomingSourceMS: into,
                              incomingOpacity: min(max(progress, 0), 1), kind: transition.kind,
                              progress: progress, direction: transition.direction,
                              motionBlur: transition.motionBlur,
                              matching: transition.matchingMoment(atMS: moment, cutAtMS: cut.atMS))
        }
        // A dip spends nothing: each piece plays the frames it already had, and
        // the picture goes through a colour and comes back. All the way through
        // at the cut itself.
        return ClipMoment(sourceMS: plain, dipColorHex: transition.kind.dipColorHex,
                          dipOpacity: ClipTransition.shownDipAmount(atMS: moment, cutAtMS: cut.atMS, transition),
                          kind: transition.kind, progress: progress)
    }

    /// Where in the recording a piece is reading at a moment of the clip, with
    /// that piece allowed to run on past its own edges into the spare either
    /// side of it. Never outside the recording itself.
    private func readingOn(piece index: Int, atMS ms: Int) -> Int {
        guard let piece = piece(at: index) else { return 0 }
        let raw = piece.sourceMS(atOffsetMS: ms - startMS(ofPiece: index), runningOn: true)
        guard let length = sourceLengthMS else { return max(0, raw) }
        return min(max(0, raw), length)
    }
}

// MARK: - What a layer says about the transitions on it

extension Layer {

    /// What this clip looks like at a moment of the DOCUMENT's clock, or nil at
    /// a moment it is not on screen for.
    public func clipMoment(atTimeMS ms: Int) -> ClipMoment? {
        guard let time, time.contains(ms: ms), let pieces = clipPieces else { return nil }
        return pieces.moment(atMS: ms - time.inMS)
    }

    /// The cuts of this layer's clip, empty for anything that is not one.
    public var clipCuts: [ClipCut] { clipPieces?.cuts ?? [] }

    /// This layer and whatever a transition on it puts on screen beside it, at
    /// a moment.
    ///
    /// One picture becomes two while a dissolve runs, and a picture plus a
    /// panel of colour while a dip does. Both of them are ORDINARY LAYERS, so
    /// the renderer draws a transition without having been told transitions
    /// exist — the same trick that let a clip be a picture layer in the first
    /// place (`MovieClip.swift`).
    ///
    /// `canvas` is given for a clip with nothing of the edit's drawn under
    /// it, so a move in depth may fill what it opens up (`transitionDrawn`).
    func withTransitionDrawn(atTimeMS ms: Int, framesInHand: MovieFramesInHand? = nil,
                             projection: Projection3D? = nil, canvas: CGSize? = nil) -> [Layer] {
        var drawn = self
        if isGroup {
            drawn.children = children.flatMap {
                $0.withTransitionDrawn(atTimeMS: ms, framesInHand: framesInHand, projection: projection)
            }
        }
        guard isVisible, let movie, let moment = clipMoment(atTimeMS: ms),
              moment.isMidTransition else { return [drawn] }
        if let incoming = moment.incomingSourceMS, let kind = moment.kind {
            // The same layer, wearing the other frame. It carries the clip's
            // own look — its corners, its effects, its blend mode — because it
            // IS the clip, on a different frame, and a dissolve where only one
            // side had the corner radius would be a dissolve into a
            // different-shaped picture.
            let over = drawn.transitionPartner(standingFor: id,
                                               showing: .image(movie.frameRef(atSourceMS: incoming,
                                                                              holding: framesInHand,
                                                                              within: playedSourceFrames)),
                                               of: movie)
            let pictures = Layer.transitionDrawn(kind, progress: moment.progress,
                                                 outgoing: drawn, incoming: over, direction: moment.direction,
                                                 canvas: canvas, matching: moment.matching)
            guard moment.motionBlur, let projection else { return pictures }
            return Layer.smearedTransition(pictures, atMS: ms, projection: projection, kind: kind) { other in
                guard let then = clipMoment(atTimeMS: other), then.kind == kind else { return nil }
                return Layer.transitionDrawn(kind, progress: then.progress, outgoing: drawn, incoming: over,
                                             direction: moment.direction, canvas: canvas, matching: then.matching)
            }
        }
        guard let hex = moment.dipColorHex else { return [drawn] }
        return [drawn.underDip(moment.dipOpacity),
                drawn.dipPanel(hex: hex, amount: moment.dipOpacity, blend: moment.kind?.dipBlend ?? .normal)]
    }

    /// This layer as the second picture of a transition: the same look and
    /// the same place, showing `content`, under the partner id of the layer
    /// on screen (`transitionPartnerID`). Locked and timeless, since it exists
    /// for one frame of one render and nobody can pick it.
    ///
    /// `movie` is the recording `content` is a frame of, when it is one. The
    /// renderer draws a frame of a recording its own way: its shadow cast from
    /// a box that is the same on every frame, and a frame read small while a
    /// hand scrubs enlarged in one pass (`DocumentRenderer`). Without it the
    /// incoming shot of every dissolve was drawn as an ordinary picture, its
    /// shadow blurred afresh each frame and its enlargement three passes, and
    /// a scrub over a transition missed the refresh (2026-11-26,
    /// `scrubbing-a-long-edit-never-trails-the-pointer-b`).
    func transitionPartner(standingFor onScreen: UUID, showing content: LayerContent,
                           of movie: MovieRef? = nil) -> Layer {
        var partner = Layer(id: Layer.transitionPartnerID(of: onScreen), name: name, content: content,
                            frame: frame, crop: crop, transform: transform, style: style,
                            isVisible: true, isLocked: true, placement: placement)
        partner.movie = movie
        // ...and its own tilt: a framed, tilted clip arriving through a
        // transition arrives tilted, rather than flat and then popping onto
        // its tilt the frame the transition ends (task
        // `3d-transitions-ease-in-and-out-of-the-picture-in`).
        partner.turn3D = turn3D
        return partner
    }

    /// A panel of colour over this layer and nothing else, `amount` of the
    /// way up: what a dip draws. A title over the picture is still over the
    /// picture while the picture dips.
    ///
    /// Its two corners are stated in the layer's OWN coordinates, which is
    /// where a shape's box lives (`AnnotationRasterizer`): a rectangle whose
    /// start and end are both nought is a rectangle of no size, and nothing at
    /// all is drawn. That is not a theory — it shipped that way for one walk,
    /// and the frame on the cut came out as the incoming shot rather than as
    /// black.
    ///
    /// It takes the layer's own turn and corners, so a framed, rounded shot
    /// goes through the colour in its own shape rather than under a square
    /// panel. Given `over`, it covers that box instead: the whole picture,
    /// where the two shots of a cut sit in different places and a panel in
    /// each one's shape would jump from one to the other on the cut
    /// (`withEditPointTransitionsDrawn`).
    ///
    /// `blend` is how it meets the picture: over it for a dip, added to it
    /// for a flash (`ClipTransitionKind.dipBlend`).
    func dipPanel(hex: String, amount: Double, over box: CGRect? = nil, blend: BlendMode = .normal) -> Layer {
        let area = box ?? frame
        var dip = Layer(id: Layer.transitionPartnerID(of: id),
                        // One name whichever shot it stands over, so the
                        // panel is one piece across the cut.
                        name: Layer.dipPanelName,
                        content: .annotation(AnnotationContent(
                            shape: .rectangle, strokeWidth: 0,
                            start: .zero,
                            end: CGPoint(x: area.width, y: area.height),
                            fillColorHex: hex)),
                        frame: area)
        if box == nil {
            dip.transform = transform
            dip.style.cornerRadii = style.cornerRadii
        }
        dip.style.opacity = amount
        dip.style.blendMode = blend
        return dip
    }

    /// How strongly the outgoing shot of a dissolve between two shots in one
    /// box is drawn under the incoming one at `p`: whole until four fifths of
    /// the way, then down to nothing by the end, eased.
    static func underDissolve(_ p: Double) -> Double {
        guard p > 0.8 else { return 1 }
        let x = min((p - 0.8) / 0.2, 1)
        return 1 - x * x
    }

    /// What a dip's panel is called, whichever shot it stands over.
    static let dipPanelName = "Dip"

    /// This shot under a dip `amount` of the way to its colour: going down
    /// on its own as the colour comes up, and gone when the colour is whole,
    /// so the two shots hand over at the cut with nothing taken away whole
    /// (task `every-transition-is-one-continuous-tween-nothing`). It goes
    /// down late, by the square, so the colour does the dipping.
    func underDip(_ amount: Double) -> Layer {
        var under = self
        let a = min(max(amount, 0), 1)
        under.style.opacity = style.opacity * (1 - a * a)
        return under
    }

    /// Whether this shot and `other` are drawn in the same place, the same
    /// size and the same way up: two pieces of one recording on a full frame,
    /// or two clips set the same. A dip between two that are not goes through
    /// the colour across the whole picture.
    func sitsLike(_ other: Layer) -> Bool {
        frame == other.frame && transform == other.transform
    }

    /// **The two pictures of a transition that needs an overlap, drawn**: the
    /// outgoing shot and the incoming one, `progress` of the way from the
    /// first to the second. One answer for a cut inside a clip and a cut
    /// between two clips, so the four behaviours look the same wherever the
    /// cut is.
    ///
    /// Everything comes back as ordinary layers, in the order they are drawn,
    /// to stand where the one on screen stood. A push and a wipe are drawn
    /// through windows, so neither shot ever spills past the frame it had.
    ///
    /// `canvas`, given, lets a move in depth fill the space it opens with the
    /// shots themselves (`depthTransitionDrawn`): give it only where nothing
    /// of the edit's own is drawn under them.
    static func transitionDrawn(_ kind: ClipTransitionKind, progress p: Double,
                                outgoing: Layer, incoming: Layer, direction: TitleDirection = .left,
                                canvas: CGSize? = nil, matching: MatchCutMoment? = nil) -> [Layer] {
        let p = min(max(p, 0), 1)
        // Two shots in the same box turned differently are one card turning
        // from the first's tilt to the second's, so nothing of the outgoing
        // one stands out past the incoming one (`oneCard`).
        var outgoing = outgoing, incoming = incoming
        if !kind.isInDepth { (outgoing, incoming) = oneCard(outgoing, incoming, progress: p) }
        switch kind {
        case .flip, .cube, .swing, .doorway, .revolve, .pushInDepth:
            return depthTransitionDrawn(kind, direction: direction, progress: p,
                                        outgoing: outgoing, incoming: incoming, canvas: canvas)
        case .dissolve, .dipToBlack, .dipToWhite:
            return crossFaded(outgoing, into: incoming, progress: p)
        case .blurThrough:
            // Softest on the cut, sharp at both ends.
            let peak = 1 - abs(2 * p - 1)
            var out = outgoing, into = incoming
            out.style.blurRadius = max(out.style.blurRadius, Self.blurThroughRadius(out.frame) * peak)
            into.style.blurRadius = max(into.style.blurRadius, Self.blurThroughRadius(into.frame) * peak)
            return crossFaded(out, into: into, progress: p)
        case .push:
            // The outgoing shot slides off to the left and the incoming one
            // follows it in from the right, each cut off where it leaves the
            // frame.
            return [outgoing.slice(from: p, to: 1, shiftedBy: -p * outgoing.frame.width),
                    incoming.slice(from: 0, to: p, shiftedBy: (1 - p) * incoming.frame.width)]
                .compactMap { $0 }
        case .wipe:
            return wiped(outgoing, into: incoming, progress: p)
        case .whipPan, .zoomThrough, .spin, .flash, .lightLeak, .lightSweep, .circleReveal, .slide:
            return modernTransitionDrawn(kind, direction: direction, progress: p,
                                         outgoing: outgoing, incoming: incoming)
        case .matchCut:
            return matchCutDrawn(outgoing, into: incoming, progress: p, moment: matching)
        }
    }

    /// **Two framed cards in one box are one card.** Two shots drawn in the
    /// same box, the same way up, but tilted differently (each framed clip
    /// on Floating 3D drifts on its own keys) come back wearing ONE tilt,
    /// `p` of the way from the outgoing one's to the incoming one's, so the
    /// card turns smoothly through the transition from where the first shot
    /// left it to where the second takes it up.
    ///
    /// Until 2026-12-03 each kept its own: a dissolve between them took its
    /// shortcut for two shots in one box and kept the outgoing card whole
    /// under the incoming one, and the outgoing card's edges stood out past
    /// the incoming card's for the whole transition, then vanished in one
    /// frame when it ended (the user, on the reel "Floating 3D at full size":
    /// "a huge glitch ... momentarily shows some part of the previous
    /// content which then jarringly disappears").
    ///
    /// Left alone when the boxes differ (two cards in different places are
    /// two cards), when neither is turned, or when they turn about different
    /// hinges or treat their backs differently.
    static func oneCard(_ outgoing: Layer, _ incoming: Layer, progress p: Double) -> (Layer, Layer) {
        guard outgoing.sitsLike(incoming), outgoing.spaceTurn != incoming.spaceTurn else {
            return (outgoing, incoming)
        }
        let from = outgoing.turn3D ?? LayerTurn3D(), to = incoming.turn3D ?? LayerTurn3D()
        guard from.hinge == to.hinge, from.drawsBackFace == to.drawsBackFace else { return (outgoing, incoming) }
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * p }
        var turn = to
        turn.rotationX = mix(from.rotationX, to.rotationX)
        turn.rotationY = mix(from.rotationY, to.rotationY)
        turn.depth = mix(from.depth, to.depth)
        turn.pivotDepth = mix(from.pivotDepth, to.pivotDepth)
        var out = outgoing, into = incoming
        out.turn3D = turn
        into.turn3D = turn
        return (out, into)
    }

    /// **A dissolve, drawn so that nothing is left behind**: the outgoing shot
    /// going down as the incoming one comes up, `p` of the way, as one picture.
    ///
    /// Until 2026-11-29 the outgoing shot stayed at full strength under the
    /// incoming one and was simply taken away on the frame the transition
    /// ended. Right for two shots that fill the same frame, since the incoming
    /// one covers it; wrong for anything else. Two framed shots in different
    /// places (a phone on the right going to a card on the left, on a soft
    /// backdrop) showed the outgoing one whole for the length of the
    /// transition, its edge a hard line through the half faded incoming one,
    /// and then a blink as it vanished (the user, 2026-11-29).
    ///
    /// So both are weighed: each is drawn at its share, the outgoing one at
    /// `1 - p` and the incoming one at `p`, ADDED together inside a card of
    /// their own (Core Animation's plus-lighter cross fade), and that card is
    /// laid over what is under them. Where both are solid the shares add up
    /// to the whole picture, so a dissolve between two full frame shots looks
    /// exactly as it always has and nothing under them shows through; where
    /// only one of them is, it fades on its own, shadow and all.
    ///
    /// A shot turned in space, or cut to the shape of the layer under it,
    /// cannot be put in a card without changing how it is drawn, so there
    /// both simply fade, each at its share: nothing is left behind, at the
    /// cost of the background showing faintly through on the cut.
    static func crossFaded(_ outgoing: Layer, into incoming: Layer, progress p: Double) -> [Layer] {
        var out = outgoing, into = incoming
        // Two shots in the same box, neither keyed: the incoming one covers
        // the outgoing one as it comes up, so laying it over at its share is
        // nearly exact, and costs the renderer no card. Every cut inside one
        // recording, and every cut between two full frame clips, is this.
        // Not when they are turned differently: the outgoing one would stand
        // out past the incoming one whole, and go in one frame at the end.
        //
        // The outgoing one is never left whole and taken away when the
        // dissolve ends, though (the user, 2026-12-13: "we don't hope that
        // something is covered up before removing it. We tween it out"): it
        // goes down on its own over the last fifth, by when the incoming one
        // is so nearly whole that what shows through is three percent at most.
        if outgoing.sitsLike(incoming), outgoing.spaceTurn == incoming.spaceTurn,
           outgoing.style.key == nil, incoming.style.key == nil {
            into.style.opacity = incoming.style.opacity * p
            out.style.opacity = outgoing.style.opacity * Self.underDissolve(p)
            return out.style.opacity > 0.0005 ? [out, into] : [into]
        }
        guard p > 0 else { return [outgoing] }
        guard p < 1 else { return [incoming] }
        out.style.opacity = outgoing.style.opacity * (1 - p)
        into.style.opacity = incoming.style.opacity * p
        let canShareACard = [outgoing, incoming].allSatisfy { $0.spaceTurn == nil && $0.style.matte == nil }
        guard canShareACard else { return [out, into] }
        let box = outgoing.frame.union(incoming.frame)
        out.frame = out.frame.offsetBy(dx: -box.minX, dy: -box.minY)
        into.frame = into.frame.offsetBy(dx: -box.minX, dy: -box.minY)
        out.style.blendMode = .normal
        into.style.blendMode = .add
        var card = Layer(id: Layer.transitionCardID(of: outgoing.id), name: outgoing.name,
                         content: .group(GroupContent(children: [out, into], isFrame: true,
                                                      clipsContents: false)),
                         frame: box, isVisible: true, isLocked: true)
        // The two together blend into what is under them the way the shots
        // did, where they agree on how.
        if outgoing.style.blendMode == incoming.style.blendMode {
            card.style.blendMode = outgoing.style.blendMode
        }
        return [card]
    }

    /// **A wipe, drawn so that nothing is left behind**: one line crosses
    /// both shots together, the incoming one shown behind it and the outgoing
    /// one ahead of it.
    ///
    /// It used to uncover the incoming shot across its OWN box and leave the
    /// outgoing one whole until the end, so two shots in different places
    /// had the outgoing one vanish in a single frame. The line now crosses
    /// everything either shot draws, shadows included, so the first frame is
    /// the outgoing shot whole and the last the incoming one whole.
    static func wiped(_ outgoing: Layer, into incoming: Layer, progress p: Double) -> [Layer] {
        let reach = outgoing.turnedReach.union(incoming.turnedReach)
        let line = reach.minX + CGFloat(p) * reach.width
        return [outgoing.windowed(CGRect(x: line, y: reach.minY, width: reach.maxX - line, height: reach.height)),
                incoming.windowed(CGRect(x: reach.minX, y: reach.minY, width: line - reach.minX,
                                         height: reach.height))]
            .compactMap { $0 }
    }

    /// This layer where it stands, inside a window that cuts off what is
    /// outside `window`. Nil for a window too thin to draw.
    func windowed(_ window: CGRect) -> Layer? {
        guard window.width >= 0.5, window.height >= 0.5 else { return nil }
        var inside = self
        inside.frame = frame.offsetBy(dx: -window.minX, dy: -window.minY)
        return Layer(id: Layer.transitionWindowID(of: id), name: name,
                     content: .group(GroupContent(children: [inside], isFrame: true)),
                     frame: window, isVisible: true, isLocked: true)
    }

    /// How soft blur through gets on the cut: a few percent of the picture,
    /// enough that the two shots melt rather than cross.
    static func blurThroughRadius(_ frame: CGRect) -> CGFloat {
        max(4, min(frame.width, frame.height) * 0.03)
    }

    /// The part of this layer between two fractions of its width, moved `dx`
    /// along: the whole layer, shifted, inside a window that cuts off the rest.
    /// Nil for a part too thin to draw.
    ///
    /// A window rather than a crop, because a crop is measured in the units of
    /// whatever the layer's picture was drawn at, which a transition has no
    /// business knowing; a window that clips what leaves it is the same
    /// picture however it was drawn, and the layer inside keeps its own box,
    /// corners and turn.
    func slice(from a: Double, to b: Double, shiftedBy dx: CGFloat) -> Layer? {
        let a = CGFloat(min(max(a, 0), 1)), b = CGFloat(min(max(b, 0), 1))
        guard (b - a) * frame.width >= 0.5 else { return nil }
        let window = CGRect(x: frame.minX + a * frame.width + dx, y: frame.minY,
                            width: (b - a) * frame.width, height: frame.height)
        var inside = self
        inside.frame = frame.offsetBy(dx: dx - window.minX, dy: -window.minY)
        return Layer(id: Layer.transitionWindowID(of: id), name: name,
                     content: .group(GroupContent(children: [inside], isFrame: true)),
                     frame: window, isVisible: true, isLocked: true)
    }

    /// The id the window round a slice of a transition is drawn under.
    static func transitionWindowID(of id: UUID) -> UUID {
        var bytes = withUnsafeBytes(of: id.uuid) { Array($0) }
        bytes[1] ^= 0x5A
        bytes[14] ^= 0x5A
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3],
                           bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11],
                           bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    /// The id the card a dissolve draws its two shots in is drawn under
    /// (`crossFaded`).
    static func transitionCardID(of id: UUID) -> UUID {
        var bytes = withUnsafeBytes(of: id.uuid) { Array($0) }
        bytes[2] ^= 0x3C
        bytes[13] ^= 0x3C
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3],
                           bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11],
                           bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    /// The id the second picture of a transition is drawn under.
    ///
    /// Derived from the clip's own id the way a frame's reference is derived
    /// from the recording's (`MovieRef.frameID`), so it is the same id in every
    /// render of the same moment and can never be the id of a layer somebody
    /// actually has.
    static func transitionPartnerID(of id: UUID) -> UUID {
        var bytes = withUnsafeBytes(of: id.uuid) { Array($0) }
        bytes[0] ^= 0x7E
        bytes[15] ^= 0x7E
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3],
                           bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11],
                           bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}

// MARK: - The few words the surface says

public enum ClipTransitionCopy {

    /// A length the way the panel's rows and the picker say it: seconds, to
    /// one place (`video-transition-wt.html`, "0.6s", "spare 2.0s / 1.5s").
    public static func seconds(_ ms: Int) -> String {
        String(format: "%.1fs", Double(ms) / 1000)
    }

    /// A length the way the Length row and the bubble say it: seconds, or
    /// whole frames in timecode once View > Timecode is on (`00:00:00:12`).
    public static func length(_ ms: Int, display: VideoTimeDisplay) -> String {
        display.length(ms)
    }

    /// What a cut has to spend, the few words along the top of the picker.
    /// A side with nothing stopping it says "any".
    public static func spareShort(_ cut: ClipCut) -> String {
        "spare \(cut.spareAfterOutMS.map(seconds) ?? "any") / \(cut.spareBeforeInMS.map(seconds) ?? "any")"
    }

    /// What the transition on a cut is spending, for the Paid with row: both
    /// sides across the cut, and only the side it borrows from otherwise, in
    /// the words of the Spare after and Spare before fields.
    /// Where the spare ran out, the frames held for the rest say so after it.
    ///
    /// In timecode each amount is a count of frames (`12f + 12f of spare`):
    /// four timecodes would not fit on one panel row.
    public static func paidWith(_ cut: ClipCut, display: VideoTimeDisplay = .seconds) -> String {
        let seconds: (Int) -> String = { short($0, display: display) }
        let spent = switch cut.drawnTransition?.drawnAlignment ?? .across {
        case .across: "\(seconds(cut.spentFromOutgoingMS)) + \(seconds(cut.spentFromIncomingMS)) of spare"
        case .before: "\(seconds(cut.spentFromIncomingMS)) of spare before"
        case .after: "\(seconds(cut.spentFromOutgoingMS)) of spare after"
        }
        let held = cut.heldFromOutgoingMS + cut.heldFromIncomingMS
        guard held > 0 else { return spent }
        guard cut.spentFromOutgoingMS + cut.spentFromIncomingMS > 0 else { return "\(seconds(held)) of held frames" }
        return "\(spent), \(seconds(held)) held"
    }

    /// A short amount beside others on one row: seconds, or whole frames
    /// (`12f`) in timecode.
    public static func short(_ ms: Int, display: VideoTimeDisplay) -> String {
        display.isTimecode ? "\(VideoTimecode.frames(inLengthMS: ms))f" : seconds(ms)
    }

    /// What is behind the Paid with row's question mark when it holds frames.
    public static let holdsEdgeFramesHelp = "There is not enough footage past this cut, so the last frame "
        + "before it and the first frame after it hold while the transition plays."

    /// The mock's line about what spare media is (`#pSpareNote`), behind the
    /// Edit point section's question mark: longer than a panel row may be.
    public static let spareHelp = "Spare media is the frames either side is not using yet. "
        + "That spare is what an overlap gets paid for with."

    /// The mock's closing line about overlap (`#pickNote`), behind the
    /// Transition section's question mark and in the tip of the picker's
    /// heading.
    public static let overlapHelp = "The ones that need an overlap put both clips on screen together, "
        + "so they spend spare media. The dips do not: each clip fades inside the time it already has."

    /// One length as the Length menu offers it. A dip's says how it splits,
    /// out of the outgoing clip and back into the incoming one, since its
    /// length is two fades and not one overlap.
    public static func lengthChoice(_ ms: Int, of kind: ClipTransitionKind,
                                    display: VideoTimeDisplay = .seconds) -> String {
        guard !kind.needsOverlap else { return length(ms, display: display) }
        let split = ClipTransition(kind: kind, lengthMS: ms)
        guard !display.isTimecode else {
            // Frames split into whole frames, the out half taking the odd one.
            let whole = VideoTimecode.frames(inLengthMS: ms)
            let out = VideoTimecode.frames(inLengthMS: split.beforeMS)
            return "\(length(ms, display: display)), \(out)f out and \(whole - out)f in"
        }
        return "\(seconds(ms)), \(half(split.beforeMS)) out and \(half(split.afterMS)) in"
    }

    /// Half a length in seconds: to one place like every other length, and to
    /// two where one would round it, so 1.5s splits into 0.75s and 0.75s and
    /// the two halves still add up to what the menu says.
    private static func half(_ ms: Int) -> String {
        ms % 100 == 0 ? seconds(ms) : String(format: "%.2fs", Double(ms) / 1000)
    }

    /// What the Hold row is called: the colour the dip goes through.
    public static func holdLabel(_ kind: ClipTransitionKind) -> String {
        kind == .dipToWhite ? "Hold on white" : "Hold on black"
    }

    /// A length, said the way somebody would say it.
    public static func length(_ ms: Int) -> String {
        let seconds = Double(ms) / 1000
        return seconds >= 1
            ? String(format: "%.2gs", seconds)
            : "\(ms) ms"
    }

    /// What a cut has to spend, in one line.
    public static func spare(_ cut: ClipCut) -> String {
        let after = cut.spareAfterOutMS.map(length) ?? "as much as you like"
        let before = cut.spareBeforeInMS.map(length) ?? "as much as you like"
        return "Spare \(after) after the outgoing piece, \(before) before the incoming one"
    }

    /// What the transition on a cut is costing, or why it costs nothing.
    public static func bill(_ cut: ClipCut) -> String {
        guard let drawn = cut.drawnTransition else {
            return "A hard cut. Nothing is drawn here and it takes no time."
        }
        if drawn.kind.needsOverlap {
            let spent = length(cut.spentFromOutgoingMS + cut.spentFromIncomingMS)
            return "Both pieces are on screen together for \(length(drawn.lengthMS)), "
                + "paid for with \(spent) of spare. Nothing on the timeline moved."
        }
        return "Each piece fades inside the time it already has, so no spare media is spent "
            + "and nothing on the timeline moved."
    }

    /// Said when the length being drawn is not the length somebody asked for,
    /// because a later trim ate the spare it was spending.
    public static func shortened(_ cut: ClipCut) -> String? {
        guard let asked = cut.transition else { return nil }
        guard let drawn = cut.drawnTransition else {
            return "There is no longer enough spare media here for a \(asked.kind.title.lowercased()), "
                + "so this cut is playing hard."
        }
        guard drawn.lengthMS < asked.lengthMS else { return nil }
        return "Playing at \(length(drawn.lengthMS)) rather than the \(length(asked.lengthMS)) "
            + "asked for: a trim since took the spare it was spending."
    }

    /// Said on a cut whose two sides read the same frames, where a dissolve
    /// would blend a picture with itself.
    public static let continuousCut =
        "Both sides of this cut read the same frames, so a cross dissolve here would blend the "
        + "picture with itself and show nothing. A dip goes through a colour and does show."

    /// Why a kind is not on offer at this cut: only ever that the pieces
    /// either side are too short to hold it.
    public static func cannotAfford(_ kind: ClipTransitionKind, at cut: ClipCut) -> String {
        "The clips here are too short for \(kind.title)"
    }
}
