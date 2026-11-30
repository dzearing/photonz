import CoreGraphics
import Foundation

// Title text comes in by line, word or letter (task
// `title-text-comes-in-by-line-word-or-letter`,
// `docs/design/video-titles-polish.md`).
//
// Polished titles bring their words in a piece at a time: each line rising
// from behind its own baseline, each word fading up a few frames after the one
// before, letters closing up from wide tracking, or typed one at a time.
//
// **One reveal per text, stored once.** What the words split into, how far
// apart each piece starts, in what order and how each one arrives are four
// answers on the text itself. They are never turned into a layer per word: the
// words stay one piece of text you edit and restyle like any other, and the
// pieces only exist at the moment drawn. The document hands the renderer how
// far into its reveal a text is (`TextContent.revealElapsedMS`, set on the
// frame drawn at a moment the way a caption's lit word is), and the renderer
// draws each piece where this file says it is.
//
// **On the layer's own clock.** A reveal starts at a moment of the clock its
// keys are read on (`startMS`), so it moves with the bar the way a key does,
// and a piece of a title reads it on the title's clock.

/// What a text's words are split into for its reveal.
public enum TextRevealUnit: String, CaseIterable, Hashable, Codable, Sendable {
    case whole, line, word, letter

    public var title: String {
        switch self {
        case .whole: "Whole"
        case .line: "Line"
        case .word: "Word"
        case .letter: "Letter"
        }
    }

    /// How far apart the pieces start when nobody says: the offsets polished
    /// intros use (20 to 40 ms a letter, 40 to 100 a word or a line).
    public var defaultStaggerMS: Int {
        switch self {
        case .whole: 0
        case .line: 100
        case .word: 70
        case .letter: 30
        }
    }
}

/// Which piece goes first.
public enum TextRevealOrder: String, CaseIterable, Hashable, Codable, Sendable {
    /// In reading order.
    case forward
    case reverse
    /// The middle piece first, then outwards both ways together.
    case centerOut
    /// A shuffle, the same one every time for the same seed.
    case random

    public var title: String {
        switch self {
        case .forward: "Forward"
        case .reverse: "Reverse"
        case .centerOut: "Center Out"
        case .random: "Random"
        }
    }
}

/// How each piece arrives.
public enum TextRevealStyle: String, CaseIterable, Hashable, Codable, Sendable {
    /// Fades in while it travels up into place.
    case riseAndFade
    /// Slides up from behind its own baseline, cut off by its own box: the
    /// standard premium headline entrance.
    case maskReveal
    /// Fades in while it sharpens from a blur.
    case blurIn
    /// Starts spread wide about its line's middle and closes up as it fades in.
    case trackIn
    /// Appears whole at its moment, one after another.
    case typewriter
    /// Stays still while an edge travels across and uncovers it.
    case wipe
    /// Swings in on a hinge at one of its edges, from `amount` degrees away.
    /// The four styles that turn in depth (`TitleBuildKind.inDepth`) measure
    /// their angles in degrees rather than in percent of the type.
    case swingIn
    /// Flips up about its own middle from facing away, `amount` degrees.
    case flipUp
    /// Comes forward from `amount` percent of the type back, turning to face
    /// you.
    case flyInFromDepth
    /// Arrives tipped back `amount` degrees and a little turned, and settles.
    case tiltSettle
    /// Grows from `amount` percent smaller, past its size and back: a pop on
    /// a hit (`KineticType.swift`).
    case popIn
    /// Comes down onto the line from `amount` percent bigger, fast, landing
    /// at full speed: the word that slams in on the downbeat.
    case slamIn
    /// Turns into place flat on the screen from `amount` degrees round as it
    /// grows, clockwise unless it comes from the left or from below.
    case spinIn
    /// Comes in thin where it stands and thickens to its own weight: a
    /// variable font's weight animated a piece at a time
    /// (`TextReveal.fromWeight`).
    case weightIn

    public var title: String {
        switch self {
        case .riseAndFade: "Rise and Fade"
        case .maskReveal: "Mask Reveal"
        case .blurIn: "Blur In"
        case .trackIn: "Track In"
        case .typewriter: "Typewriter"
        case .wipe: "Wipe"
        case .swingIn: "Swing In"
        case .flipUp: "Flip Up"
        case .flyInFromDepth: "Fly In From Depth"
        case .tiltSettle: "Tilt Settle"
        case .popIn: "Pop In"
        case .slamIn: "Slam In"
        case .spinIn: "Spin In"
        case .weightIn: "Weight In"
        }
    }

    /// How far, how soft or how wide, in percent of the type size, when
    /// nobody says; for the ones that turn, how far in degrees.
    public var defaultAmount: Double {
        switch self {
        case .riseAndFade: 35
        case .blurIn: 12
        case .trackIn: 40
        case .maskReveal, .typewriter, .wipe, .weightIn: 0
        case .swingIn: 90
        case .flipUp: 90
        case .flyInFromDepth: 900
        case .tiltSettle: 60
        case .popIn: 70
        case .slamIn: 150
        case .spinIn: 120
        }
    }

    /// How long each piece takes to arrive when nobody says, for `unit`. A
    /// slam is quick, the way a thing thrown down is.
    public func defaultLengthMS(unit: TextRevealUnit) -> Int {
        switch self {
        case .slamIn: unit == .letter ? 260 : 320
        case .popIn: unit == .letter ? 420 : 520
        case .weightIn: unit == .letter ? 500 : 700
        default: unit == .letter ? 400 : 600
        }
    }

    /// The curve each piece arrives on when nobody says: the quick settle
    /// polished intros use, and for the ones that turn in depth an even ease
    /// in and out, half way turned at half time, so the turn still shows half
    /// way through (`TitleBuildKind.defaultCurve`).
    public var defaultCurve: EasingCurve {
        switch self {
        case .swingIn, .flipUp, .flyInFromDepth, .tiltSettle: .easeInOutSine
        case .popIn, .spinIn: .easeOutBack
        case .slamIn: .easeIn
        // Shown thin, then filled out: on an ease out a third of the
        // thickening was over before the letters were all on screen
        // (measured on the Weight In sample, x1.64 against x2 on this).
        case .weightIn: .easeInOut
        default: .easeOutExpo
        }
    }

    /// Whether each piece turns in depth on its way in.
    public var isInDepth: Bool {
        switch self {
        case .swingIn, .flipUp, .flyInFromDepth, .tiltSettle: true
        default: false
        }
    }

    /// Whether the pieces travel or blur, rather than only appearing.
    public var hasAmount: Bool { defaultAmount > 0 }

    /// Whether each piece takes time to arrive. A typewriter's letters do not.
    public var hasLength: Bool { self != .typewriter }
}

/// A stretch of the words, in UTF-16 units the way text layout counts them.
public struct TextRevealSpan: Hashable, Codable, Sendable {
    public var location: Int
    public var length: Int
    public init(location: Int, length: Int) {
        self.location = location
        self.length = length
    }
}

/// Where a piece sits along its line, counted left to right as drawn: what
/// Track In spreads the pieces about.
public struct TextRevealPlace: Hashable, Sendable {
    public var index: Int
    public var count: Int
    public init(index: Int, count: Int) {
        self.index = index
        self.count = count
    }
}

/// One piece at one moment: everything the renderer needs to draw it.
public struct TextRevealPose: Hashable, Sendable {
    public var opacity: Double = 1
    /// How far from home it is, in multiples of the type size, y downwards.
    public var offsetEm: CGPoint = .zero
    /// How soft, in multiples of the type size.
    public var blurEm: Double = 0
    /// How far it has slid out of its own box, against `direction`, as a
    /// fraction of the box: 1 is wholly hidden behind its edge, 0 home.
    public var slide: Double = 0
    /// How much of it an edge travelling in `direction` has uncovered.
    public var shown: Double = 1
    public var direction: TitleDirection = .up
    /// Its turn in depth: tipped about its sideways axis and swung about its
    /// upright one, in degrees, the way a layer turns (`LayerTurn3D`), and
    /// how far toward you, in multiples of the type size.
    public var turnX: Double = 0
    public var turnY: Double = 0
    public var depthEm: Double = 0
    /// What it turns about, as a fraction of its own box, y downwards.
    public var hinge = CGPoint(x: 0.5, y: 0.5)
    /// Whether it shows nothing once it faces away.
    public var hidesBack = false
    /// How many times its own size it is drawn, about the middle of its own
    /// line box: a pop, a slam.
    public var scale: Double = 1
    /// How far it is turned flat on the screen, in degrees clockwise, about
    /// the middle of its own line box: a spin.
    public var rotation: Double = 0
    /// How far from its reveal's start weight to its own weight it is drawn:
    /// 0 at the start weight, 1 at its own (`TextReveal.fromWeight`).
    public var weight: Double = 1

    public init(direction: TitleDirection = .up) {
        self.direction = direction
    }

    public var isTurned: Bool { turnX != 0 || turnY != 0 || depthEm != 0 }

    /// Whether it is grown, shrunk or turned flat on the screen.
    public var isTransformed: Bool { scale != 1 || rotation != 0 }

    public var isAtRest: Bool {
        opacity >= 1 && offsetEm == .zero && blurEm <= 0 && slide <= 0 && shown >= 1 && !isTurned
            && !isTransformed && weight >= 1
    }

    /// The turn as a layer's, for a piece whose type is `em` long: what the
    /// renderer warps it by.
    public func turn3D(em: Double) -> LayerTurn3D {
        LayerTurn3D(rotationX: turnX, rotationY: turnY, depth: depthEm * em,
                    showsBackFace: hidesBack ? false : nil, hinge: hinge)
    }
}

/// How a text's words come in.
public struct TextReveal: Hashable, Codable, Sendable {
    public var style: TextRevealStyle
    public var unit: TextRevealUnit
    /// How long after one piece starts the next one does.
    public var staggerMS: Int
    /// How long each piece takes to arrive.
    public var lengthMS: Int
    public var order: TextRevealOrder
    /// The shuffle `random` uses.
    public var seed: UInt32
    /// When the first piece starts, on the clock the layer's keys are read on.
    public var startMS: Int
    /// How far, how soft or how wide, in percent of the type size
    /// (`TextRevealStyle.defaultAmount`).
    public var amount: Double
    /// Which way a piece travels into place, or the way a wipe's edge moves.
    public var direction: TitleDirection
    /// The curve each piece arrives on.
    public var curve: EasingCurve
    /// The CSS weight, 100 to 900, each piece starts at and moves from to its
    /// own as it arrives, whatever else it does on the way: a word that slams
    /// in and gets heavier. Nil keeps every piece at its own weight, except
    /// under Weight In, which starts thin (`startWeight`).
    public var fromWeight: Double?

    public init(style: TextRevealStyle, unit: TextRevealUnit, staggerMS: Int? = nil,
                lengthMS: Int? = nil, order: TextRevealOrder = .forward, seed: UInt32 = 1,
                startMS: Int = 0, amount: Double? = nil, direction: TitleDirection? = nil,
                curve: EasingCurve? = nil, fromWeight: Double? = nil) {
        self.style = style
        self.unit = unit
        self.staggerMS = max(0, staggerMS ?? (style == .typewriter ? 50 : unit.defaultStaggerMS))
        self.lengthMS = max(1, lengthMS ?? style.defaultLengthMS(unit: unit))
        self.order = order
        self.seed = seed
        self.startMS = startMS
        self.amount = amount ?? style.defaultAmount
        self.direction = direction ?? (style == .wipe ? .right : .up)
        self.curve = curve ?? style.defaultCurve
        self.fromWeight = fromWeight.map(TextContent.clampedWeight)
    }

    /// The weight Weight In starts thin at when nobody says.
    public static let weightInStart: Double = 100

    /// The CSS weight the pieces start at, or nil where they keep their own
    /// all the way in. A typewriter's letters appear whole, at their own.
    public var startWeight: Double? {
        guard style.hasLength else { return nil }
        return fromWeight ?? (style == .weightIn ? Self.weightInStart : nil)
    }

    // MARK: Pieces

    /// The pieces of `string` for `unit`, in reading order: each letter as a
    /// reader counts one (an emoji with its modifiers is one), each run of
    /// non-space characters, or the whole. Nil for lines, which only the
    /// layout knows.
    public static func spans(in string: String, unit: TextRevealUnit) -> [TextRevealSpan]? {
        switch unit {
        case .line:
            return nil
        case .whole:
            let length = (string as NSString).length
            return length > 0 ? [TextRevealSpan(location: 0, length: length)] : []
        case .word:
            return CaptionActiveWord.tokenSpans(in: string).map {
                TextRevealSpan(location: $0.location, length: $0.length)
            }
        case .letter:
            var spans: [TextRevealSpan] = []
            var offset = 0
            for character in string {
                let width = character.utf16.count
                if !character.isWhitespace { spans.append(TextRevealSpan(location: offset, length: width)) }
                offset += width
            }
            return spans
        }
    }

    // MARK: Order and timing

    /// Which beat each of `count` pieces goes on, in reading order: pieces
    /// on the same beat go together.
    public func ranks(count: Int) -> [Int] {
        guard count > 0 else { return [] }
        switch order {
        case .forward:
            return Array(0..<count)
        case .reverse:
            return (0..<count).map { count - 1 - $0 }
        case .centerOut:
            let middle = Double(count - 1) / 2
            return (0..<count).map { Int((abs(Double($0) - middle)).rounded(.down)) }
        case .random:
            var order = Array(0..<count)
            var generator = SeededShuffle(seed: seed)
            for index in stride(from: count - 1, to: 0, by: -1) {
                let other = Int(generator.next() % UInt64(index + 1))
                order.swapAt(index, other)
            }
            var ranks = [Int](repeating: 0, count: count)
            for (beat, piece) in order.enumerated() { ranks[piece] = beat }
            return ranks
        }
    }

    /// How long the whole reveal takes for `count` pieces, from its start.
    public func lengthMS(count: Int) -> Int {
        let last = ranks(count: count).max() ?? 0
        return last * staggerMS + (style.hasLength ? lengthMS : 1)
    }

    /// Whether every one of `count` pieces is home `elapsed` ms in.
    public func hasSettled(atElapsedMS elapsed: Int, count: Int) -> Bool {
        elapsed >= lengthMS(count: count)
    }

    // MARK: One piece at one moment

    /// The piece that goes on beat `rank`, `elapsed` ms into the reveal.
    public func pose(rank: Int, atElapsedMS elapsed: Int,
                     place: TextRevealPlace = TextRevealPlace(index: 0, count: 1)) -> TextRevealPose {
        pose(rank: rank, atElapsed: Double(elapsed), place: place)
    }

    /// The same, at a moment between two whole milliseconds: where a piece is
    /// while a shutter is open across it (`MotionSmear.swift`).
    public func pose(rank: Int, atElapsed elapsed: Double,
                     place: TextRevealPlace = TextRevealPlace(index: 0, count: 1)) -> TextRevealPose {
        let begins = Double(rank * staggerMS)
        var pose = TextRevealPose(direction: direction)
        if style == .typewriter {
            pose.opacity = elapsed >= begins ? 1 : 0
            return pose
        }
        let t = min(max((elapsed - begins) / Double(max(1, lengthMS)), 0), 1)
        let p = curve.value(at: t)
        let left = 1 - p
        let size = amount / 100
        // Toward its own weight on the same curve, never past it on an
        // overshoot.
        if startWeight != nil { pose.weight = min(max(p, 0), 1) }
        switch style {
        case .riseAndFade:
            pose.opacity = min(max(p, 0), 1)
            let travel = left * size
            pose.offsetEm = CGPoint(x: -direction.vector.x * travel, y: -direction.vector.y * travel)
        case .maskReveal:
            // Wholly behind its edge until its beat, so nothing shows early.
            pose.slide = t <= 0 ? 1 : max(0, left)
        case .blurIn:
            pose.opacity = min(max(p, 0), 1)
            pose.blurEm = max(0, left * size)
        case .trackIn:
            pose.opacity = min(max(p, 0), 1)
            let middle = Double(place.count - 1) / 2
            pose.offsetEm = CGPoint(x: (Double(place.index) - middle) * left * size, y: 0)
        case .wipe:
            pose.shown = t <= 0 ? 0 : min(max(p, 0), 1)
        case .typewriter:
            break
        case .swingIn:
            // Hinged on the edge it swings from: rising up, it hangs from its
            // bottom edge with its top swung away.
            pose.opacity = min(max(t / 0.3, 0), 1)
            switch direction {
            case .up: pose.hinge = CGPoint(x: 0.5, y: 1); pose.turnX = amount * left
            case .down: pose.hinge = CGPoint(x: 0.5, y: 0); pose.turnX = -amount * left
            case .left: pose.hinge = CGPoint(x: 1, y: 0.5); pose.turnY = -amount * left
            case .right: pose.hinge = CGPoint(x: 0, y: 0.5); pose.turnY = amount * left
            }
        case .flipUp:
            pose.opacity = t <= 0 ? 0 : 1
            pose.hidesBack = true
            switch direction {
            case .up: pose.turnX = -amount * left
            case .down: pose.turnX = amount * left
            case .left: pose.turnY = amount * left
            case .right: pose.turnY = -amount * left
            }
        case .flyInFromDepth:
            // Most of the way forward by half time, still turning to face
            // you: the distance closes faster than the turn.
            pose.opacity = min(max(t / 0.4, 0), 1)
            pose.depthEm = -size * left * left
            switch direction {
            case .up: pose.turnX = 90 * left
            case .down: pose.turnX = -90 * left
            case .left: pose.turnY = -90 * left
            case .right: pose.turnY = 90 * left
            }
        case .tiltSettle:
            pose.opacity = min(max(t / 0.5, 0), 1)
            pose.turnX = amount * left
            pose.turnY = -0.5 * amount * left
            pose.depthEm = -0.02 * amount * left * left
        case .popIn:
            // Up from small, through its size on the overshoot and back. In
            // a quarter of its length it is all there, so a hit is seen on
            // its first frames rather than a speck.
            pose.opacity = min(max(t / 0.2, 0), 1)
            pose.scale = max(0.01, 1 - size * left)
        case .slamIn:
            // Down from big; on an ease in nearly all of the fall is at the
            // end, so it lands rather than drifts.
            pose.opacity = min(max(t / 0.3, 0), 1)
            pose.scale = max(0.01, 1 + size * max(left, 0))
        case .spinIn:
            pose.opacity = min(max(t / 0.25, 0), 1)
            let sign: Double = direction == .left || direction == .down ? -1 : 1
            pose.rotation = sign * amount * left
            pose.scale = max(0.01, 1 - 0.5 * min(max(left, 0), 1))
        case .weightIn:
            // Seen thin in its first moments, so the thickening is what is
            // watched.
            pose.opacity = min(max(t / 0.15, 0), 1)
        }
        return pose
    }
}

/// A small, fixed shuffle (SplitMix64), so a random order is the same on the
/// canvas, in playback and in an export, on every machine.
private struct SeededShuffle {
    var state: UInt64
    init(seed: UInt32) { state = UInt64(seed) &* 0x9E37_79B9_7F4A_7C15 &+ 0x2545_F491_4F6C_DD1D }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

// MARK: - On the layer

extension Layer {

    /// This text as drawn at `ms` of its own motion clock: how far into its
    /// reveal it is, for the renderer. Everything else comes back as it was.
    func withTextRevealShown(atMotionMS ms: Int) -> Layer {
        guard case .text(var text) = content, let reveal = text.reveal else { return self }
        text.revealElapsedMS = ms - reveal.startMS
        var shown = self
        shown.content = .text(text)
        return shown
    }
}

extension PhotonzDocument {

    /// Where the clock `layerID`'s keys are read on starts: its own stretch's,
    /// or the nearest stretch holding it, or the document's.
    public func motionClockStartMS(layerID: UUID) -> Int {
        var here: UUID? = layerID
        while let id = here, let layer = layer(id: id) {
            if let time = layer.time { return time.sourceInMS }
            here = parentID(of: id)
        }
        return 0
    }

    /// Give a text its reveal, or take it off with nil. A reveal given here
    /// starts where the text's own clock does, so its words begin arriving the
    /// moment it comes on. False for anything that is not text.
    @discardableResult
    public mutating func setTextReveal(_ reveal: TextReveal?, layerID: UUID) -> Bool {
        guard let layer = layer(id: layerID), case .text(var text) = layer.content else { return false }
        var reveal = reveal
        if reveal != nil, text.reveal == nil { reveal?.startMS = motionClockStartMS(layerID: layerID) }
        text.reveal = reveal
        updateLayer(id: layerID) { $0.content = .text(text) }
        return true
    }
}
