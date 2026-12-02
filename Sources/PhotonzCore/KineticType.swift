import CoreGraphics
import Foundation

// Kinetic type that hits (task `kinetic-type-that-hits-letters-words-and-lines-a`).
//
// A commercial's headline is SET, not captioned: a black weight the four named
// weights never reached, one word in its own colour, weight or size, tracking
// and line height chosen, a gradient through the letters, and words that come
// in a piece at a time landing on the beat. The user on 2026-11-29, of two of
// the reel lab's ads: "the text feels like close captioning and not typography
// in a professional commercial", "small, bland, can't be read, doesn't convey
// a message".
//
// **Weights on the CSS scale.** `TextWeight` names four weights and a lot of
// the app (the panel, reading a screenshot's type) leans on there being four.
// A display face is set at 800 or 900, so a text may carry a number beside its
// named weight (`TextContent.weightValue`), and the named weight is kept the
// nearest one so everything that reads only names still reads sensibly.
//
// **Runs.** Words set apart are runs over the text's one string
// (`TextContent.runs`), each saying only what differs from the rest: a colour,
// a weight, a size as a multiple of the type, a face. The words stay one text
// a person edits, restyles and reveals; the renderer lays them out with each
// run's font, so a reveal's pieces carry their run's look with them.

/// What one stretch of a text's words looks like, beyond the rest of them.
public struct TextStyledRun: Hashable, Codable, Sendable {

    /// What the stretch changes. Nil is "as the rest of the words".
    public struct Style: Hashable, Codable, Sendable {
        public var colorHex: String?
        /// On the CSS scale, 100 to 900.
        public var weightValue: Double?
        /// How many times the text's own size.
        public var sizeScale: Double?
        public var fontName: String?

        public init(colorHex: String? = nil, weightValue: Double? = nil, sizeScale: Double? = nil,
                    fontName: String? = nil) {
            self.colorHex = colorHex
            self.weightValue = weightValue.map(TextContent.clampedWeight)
            self.sizeScale = sizeScale.map { min(max($0, TextStyledRun.sizeScaleRange.lowerBound),
                                                   TextStyledRun.sizeScaleRange.upperBound) }
            self.fontName = fontName
        }

        public var isEmpty: Bool { colorHex == nil && weightValue == nil && sizeScale == nil && fontName == nil }
    }

    /// How much bigger or smaller than the rest a stretch may be set.
    public static let sizeScaleRange: ClosedRange<Double> = 0.25...4

    /// In UTF-16 units, the way text layout counts them.
    public var location: Int
    public var length: Int
    public var style: Style

    public init(location: Int, length: Int, style: Style) {
        self.location = max(0, location)
        self.length = max(0, length)
        self.style = style
    }

    public var colorHex: String? { style.colorHex }
    public var weightValue: Double? { style.weightValue }
    public var sizeScale: Double? { style.sizeScale }
    public var fontName: String? { style.fontName }
}

extension TextWeight {
    /// Where this weight sits on the CSS `font-weight` scale.
    public var cssValue: Double {
        switch self {
        case .regular: 400
        case .medium: 500
        case .semibold: 600
        case .bold: 700
        }
    }

    /// The named weight nearest a CSS weight. Lighter than regular is
    /// regular, heavier than bold is bold.
    public static func nearest(toCSS value: Double) -> TextWeight {
        allCases.min { abs($0.cssValue - value) < abs($1.cssValue - value) } ?? .regular
    }
}

extension TextContent {

    /// The CSS weight words of each kind, as a designer says them.
    private static let weightWords: [String: Double] = [
        "thin": 100, "hairline": 100,
        "ultralight": 200, "extralight": 200,
        "light": 300,
        "regular": 400, "normal": 400, "book": 400,
        "medium": 500,
        "semibold": 600, "demibold": 600,
        "bold": 700,
        "heavy": 800, "extrabold": 800, "ultrabold": 800,
        "black": 900,
    ]

    /// Every weight word, lightest first, for a tool's description.
    public static let weightWordList: [String] = ["thin", "ultralight", "light", "regular", "medium",
                                                  "semibold", "bold", "heavy", "black"]

    /// The CSS weight a word names, or nil for a word that names none.
    public static func weightValue(named word: String) -> Double? {
        let key = word.lowercased().filter { $0.isLetter }
        return weightWords[key]
    }

    public static func clampedWeight(_ value: Double) -> Double {
        guard value.isFinite else { return 400 }
        return min(max(value, 100), 900)
    }

    /// How heavy the words are set, on the CSS scale.
    public var resolvedWeightValue: Double { weightValue ?? weight.cssValue }

    /// Set the words at a CSS weight: the named weight becomes the nearest,
    /// and the number is kept only where it says something the name does not.
    public mutating func setWeight(value: Double) {
        let value = Self.clampedWeight(value)
        weight = TextWeight.nearest(toCSS: value)
        weightValue = weight.cssValue == value ? nil : value
    }

    /// The words with `phrase` set apart in `style`, or nil when the phrase is
    /// not in them. The first place it is written exactly, else the first
    /// place it is written in any case. A run already over those words gives
    /// way to the new one.
    public func emphasising(_ phrase: String, style: TextStyledRun.Style) -> TextContent? {
        let words = string as NSString
        guard !phrase.isEmpty else { return nil }
        var found = words.range(of: phrase)
        if found.location == NSNotFound { found = words.range(of: phrase, options: .caseInsensitive) }
        guard found.location != NSNotFound else { return nil }
        var set = self
        var runs = (runs ?? []).filter {
            $0.location + $0.length <= found.location || $0.location >= found.location + found.length
        }
        runs.append(TextStyledRun(location: found.location, length: found.length, style: style))
        set.runs = runs.sorted { $0.location < $1.location }
        return set
    }

    /// These words drawn `fraction` of the way from the CSS weight `from` to
    /// their own, and every stretch set apart at a weight of its own the same
    /// share of the way to that: what a piece still arriving under a reveal
    /// with a start weight is drawn at (`TextReveal.fromWeight`). Only the
    /// weight moves.
    public func atRevealWeight(from: Double, fraction: Double) -> TextContent {
        let from = Self.clampedWeight(from)
        let share = min(max(fraction.isFinite ? fraction : 1, 0), 1)
        func between(_ own: Double) -> Double { from + (own - from) * share }
        var drawn = self
        drawn.weightValue = between(resolvedWeightValue)
        drawn.runs = runs?.map { run in
            var run = run
            if let own = run.style.weightValue { run.style.weightValue = between(own) }
            return run
        }
        return drawn
    }

    /// These words with each line the renderer laid out (`ends`, each
    /// line's end in UTF-16 units) held where it is: the space a line wrapped
    /// at becomes a line break (U+2028), so the words drawn at another weight,
    /// narrower or wider, break into the same lines. The same length, so
    /// every stretch set apart still lands on its words; a line that ends in a
    /// return, or mid-word, is left as it is.
    public func pinningLineBreaks(atEnds ends: [Int]) -> TextContent {
        let units = Array(string.utf16)
        var pinned = units
        for end in ends where end > 0 && end < units.count {
            let last = units[end - 1]
            guard let scalar = Unicode.Scalar(last), scalar == " " || scalar == "\t"
            else { continue }
            pinned[end - 1] = 0x2028
        }
        guard pinned != units else { return self }
        var drawn = self
        drawn.string = String(decoding: pinned, as: UTF16.self)
        return drawn
    }

    /// The words all one colour again: every run lets go of its own, and a
    /// run that set nothing else goes.
    public mutating func clearRunColours() {
        guard let had = runs else { return }
        let kept = had.compactMap { run -> TextStyledRun? in
            var run = run
            run.style.colorHex = nil
            return run.style.isEmpty ? nil : run
        }
        runs = kept.isEmpty ? nil : kept
    }

    /// How thick a hollow letter's outline may be, as a share of the type
    /// size: thinner than half a percent is a hairline nobody reads, thicker
    /// than 15 percent fills the letter back in.
    public static let hollowRange: ClosedRange<CGFloat> = 0.005...0.15

    /// The outline a hollow letter gets when nobody says how thick: what a
    /// display face reads as at a headline's size.
    public static let defaultHollow: CGFloat = 0.03

    /// A hollow letter's outline in points, nought for filled letters.
    public var hollowPoints: CGFloat { (hollow ?? 0) * fontSize }

    /// How wide letters may be drawn, in percent of the face's own: the CSS
    /// `font-stretch` range from ultra condensed to as wide as the system
    /// face goes.
    public static let stretchRange: ClosedRange<Double> = 50...150

    /// How wide the letters are drawn, in percent: 100 is the face's own.
    public var resolvedStretch: Double { stretch ?? 100 }

    /// Draw the letters `percent` as wide as the face's own, kept in range;
    /// the face's own width is no setting at all.
    public mutating func setStretch(_ percent: Double) {
        let value = Self.clampedStretch(percent)
        stretch = value == 100 ? nil : value
    }

    public static func clampedStretch(_ percent: Double) -> Double {
        guard percent.isFinite else { return 100 }
        return min(max(percent, stretchRange.lowerBound), stretchRange.upperBound)
    }

    /// The box these words need once something about how they are set
    /// changed from `was` (the words the box was made for) to how they are
    /// now: as much wider as the words measure wider, away from the edge they
    /// are aligned to, and as much taller about its middle. A keyed weight,
    /// width or line height runs through here so the words never wrap or get
    /// cut off on the way. Measured, on one line per written line, with the
    /// app's own measure (`TextMeasurement`).
    public func frame(_ box: CGRect, resetFrom was: TextContent) -> CGRect {
        func size(_ text: TextContent) -> CGSize {
            var text = text
            text.staysOnOneLine = nil
            text.reveal = nil
            return TextMeasurement.size(of: text, wrappingAt: .greatestFiniteMagnitude)
        }
        let before = size(was), after = size(self)
        guard before.width > 0, before.height > 0 else { return box }
        let width = max(1, box.width * after.width / before.width)
        let height = max(1, box.height * after.height / before.height)
        let x: CGFloat = switch usedAlignment {
        case .left: box.minX
        case .right: box.maxX - width
        case .center: box.midX - width / 2
        }
        return CGRect(x: x, y: box.midY - height / 2, width: width, height: height)
    }

    /// A letter spacing a person may set, in em.
    public static func clampedTracking(_ value: Double) -> CGFloat {
        guard value.isFinite else { return 0 }
        return min(max(CGFloat(value), trackingRange.lowerBound), trackingRange.upperBound)
    }

    /// The box these words need once their tracking goes from `was` to `now`
    /// em: every letter of the longest line moves that much further from the
    /// next, so the box widens by it, away from the edge the words are
    /// aligned to (about the middle for centred words). Never narrower than
    /// one point.
    public func frame(_ box: CGRect, trackedFrom was: CGFloat, to now: CGFloat) -> CGRect {
        let letters = string.components(separatedBy: .newlines).map(\.count).max() ?? 0
        let grow = (now - was) * fontSize * CGFloat(letters)
        let width = max(1, box.width + grow)
        let x: CGFloat = switch usedAlignment {
        case .left: box.minX
        case .right: box.maxX - width
        case .center: box.midX - width / 2
        }
        return CGRect(x: x, y: box.minY, width: width, height: box.height)
    }

    /// The runs cut back to the words as they are now: a run past the end is
    /// dropped and one reaching past it is shortened. What the renderer draws.
    public var runsFittingTheWords: [TextStyledRun] {
        let length = (string as NSString).length
        return (runs ?? []).compactMap { run in
            guard run.location < length, run.length > 0, !run.style.isEmpty else { return nil }
            var fitted = run
            fitted.length = min(run.length, length - run.location)
            return fitted
        }
    }
}

extension TextReveal {

    /// How far through its curve a piece has visibly arrived: nine tenths of
    /// the way. A quick settle (ease out expo) gets there a third of the way
    /// through its length and spends the rest easing the last few pixels,
    /// which nobody sees as the hit.
    public static let arrivalShare = 0.9

    /// From the first piece starting to the last one ARRIVING, for `count`
    /// pieces: what lands on a beat. A typewriter's last letter arrives the
    /// moment it starts.
    public func arrivalMS(count: Int) -> Int {
        let last = ranks(count: count).max() ?? 0
        guard style.hasLength else { return last * staggerMS }
        var t = 0.0
        while t < 1, curve.value(at: t) < Self.arrivalShare { t += 0.005 }
        return last * staggerMS + Int((min(t, 1) * Double(lengthMS)).rounded())
    }
}

// MARK: - What an agent says

/// A word or words an agent sets apart from the rest of the line.
public struct AgentEmphasis: Hashable, Sendable {
    public var text: String
    public var style: TextStyledRun.Style

    public init(text: String, style: TextStyledRun.Style) {
        self.text = text
        self.style = style
    }
}

/// How an agent asks for words to come in a piece at a time. Nil is "as the
/// text's reveal already has it, or the style's usual".
public struct AgentTextReveal: Hashable, Sendable {
    /// Take the reveal off: the words are simply there.
    public var removes: Bool
    public var style: TextRevealStyle?
    public var unit: TextRevealUnit?
    public var staggerMS: Int?
    public var lengthMS: Int?
    public var order: TextRevealOrder?
    public var seed: UInt32?
    public var amount: Double?
    public var direction: TitleDirection?
    public var curve: EasingCurve?
    /// When the first piece starts, on the video's clock.
    public var startMS: Int?
    /// When the last piece arrives, on the video's clock: the hit
    /// (`TextReveal.arrivalMS(count:)`).
    public var landMS: Int?
    /// The CSS weight each piece starts at (`TextReveal.fromWeight`).
    public var fromWeight: Double?
    /// Take the start weight off: every piece keeps its own all the way in.
    public var clearsFromWeight: Bool

    public init(removes: Bool = false, style: TextRevealStyle? = nil, unit: TextRevealUnit? = nil,
                staggerMS: Int? = nil, lengthMS: Int? = nil, order: TextRevealOrder? = nil, seed: UInt32? = nil,
                amount: Double? = nil, direction: TitleDirection? = nil, curve: EasingCurve? = nil,
                startMS: Int? = nil, landMS: Int? = nil, fromWeight: Double? = nil,
                clearsFromWeight: Bool = false) {
        self.removes = removes
        self.style = style
        self.unit = unit
        self.staggerMS = staggerMS
        self.lengthMS = lengthMS
        self.order = order
        self.seed = seed
        self.amount = amount
        self.direction = direction
        self.curve = curve
        self.startMS = startMS
        self.landMS = landMS
        self.fromWeight = fromWeight.map(TextContent.clampedWeight)
        self.clearsFromWeight = clearsFromWeight
    }

    /// How many pieces `string` comes in as for `unit`: lines are counted as
    /// the lines typed, the way the panel's total is.
    public static func pieceCount(of string: String, unit: TextRevealUnit) -> Int {
        TextReveal.spans(in: string, unit: unit)?.count
            ?? max(1, string.split(whereSeparator: \.isNewline).count)
    }

    /// The reveal this asks for on words reading `string`, on top of the one
    /// they have (`existing`), or nil when it takes the reveal off.
    /// `clockStartMS` is where the words' own clock starts, and
    /// `clockAtDocumentMS` reads a moment of the video on it.
    public func resolved(for string: String, existing: TextReveal?, clockStartMS: Int,
                         clockAtDocumentMS: (Int) -> Int) -> TextReveal? {
        guard !removes else { return nil }
        let base = existing ?? TextReveal(style: style ?? .riseAndFade, unit: unit ?? .word, startMS: clockStartMS)
        var reveal = base
        if let style, style != base.style {
            let fresh = TextReveal(style: style, unit: reveal.unit)
            if base.style == .typewriter || style == .typewriter { reveal.staggerMS = fresh.staggerMS }
            if base.curve == base.style.defaultCurve { reveal.curve = fresh.curve }
            if base.lengthMS == base.style.defaultLengthMS(unit: base.unit) { reveal.lengthMS = fresh.lengthMS }
            reveal.style = style
            reveal.amount = fresh.amount
            reveal.direction = fresh.direction
        }
        if let unit, unit != reveal.unit {
            reveal.unit = unit
            reveal.staggerMS = TextReveal(style: reveal.style, unit: unit).staggerMS
        }
        if let staggerMS { reveal.staggerMS = max(0, min(staggerMS, 2_000)) }
        if let lengthMS { reveal.lengthMS = max(1, min(lengthMS, 5_000)) }
        if let order { reveal.order = order }
        if let seed { reveal.seed = seed }
        if let amount, amount.isFinite { reveal.amount = amount }
        if let direction { reveal.direction = direction }
        if let curve { reveal.curve = curve }
        if let fromWeight { reveal.fromWeight = fromWeight }
        if clearsFromWeight { reveal.fromWeight = nil }
        if let startMS {
            reveal.startMS = clockAtDocumentMS(startMS)
        } else if let landMS {
            let count = Self.pieceCount(of: string, unit: reveal.unit)
            reveal.startMS = clockAtDocumentMS(landMS) - reveal.arrivalMS(count: count)
        }
        return reveal
    }
}

/// How an agent sets a text's words, beyond their size and colour: on
/// add_text and set_layer. Nil is "leave it".
public struct AgentTypeSetting: Hashable, Sendable {
    public var weight: TextWeight?
    /// On the CSS scale, where the named weights do not reach.
    public var weightValue: Double?
    public var tracking: CGFloat?
    public var lineHeight: CGFloat?
    /// A ramp through the letters, first colour to last.
    public var gradient: [String]?
    public var gradientAngle: Double?
    /// Letters as outlines this thick, a share of the type size; nought fills
    /// them again.
    public var hollow: CGFloat?
    /// How wide the letters are drawn, in percent of the face's own.
    public var stretch: Double?
    /// Words set apart; given, they replace the ones set apart before.
    public var emphasis: [AgentEmphasis] = []
    public var reveal: AgentTextReveal?
    /// How a ramp's colours keep moving (`TextColorFlow.swift`). Like the
    /// reveal, left to the caller, which knows the words' clock.
    public var colorFlow: AgentColorFlow?

    public init() {}

    public var isEmpty: Bool { self == AgentTypeSetting() }

    /// Whether the words take more or less room, so their box is measured again.
    public var changesTheMeasure: Bool {
        weight != nil || weightValue != nil || tracking != nil || lineHeight != nil || stretch != nil
            || !emphasis.isEmpty
    }

    /// Writes the setting onto `text`, or says which words of the emphasis
    /// are not in it. The reveal is left to the caller, which knows the clock.
    /// The gradient asked for as a paint: its colours spread evenly, first
    /// to last, run at `gradientAngle` (90, left to right, when left out).
    public var onlyGradient: Bool {
        var bare = AgentTypeSetting()
        bare.gradient = gradient
        bare.gradientAngle = gradientAngle
        return self == bare
    }

    public var gradientPaint: Paint? {
        guard let gradient, let first = gradient.first else { return nil }
        let last = max(1, gradient.count - 1)
        let stops = gradient.enumerated().map { GradientStop(hex: $1, position: Double($0) / Double(last)) }
        return Paint(hex: first, kind: .linear, stops: stops, angle: gradientAngle ?? 90)
    }

    public func apply(to text: inout TextContent) -> String? {
        if let weightValue {
            text.setWeight(value: weightValue)
        } else if let weight {
            text.weight = weight
            text.weightValue = nil
        }
        if let tracking { text.tracking = tracking == 0 ? nil : tracking }
        if let lineHeight { text.lineHeight = lineHeight }
        if let stretch { text.setStretch(stretch) }
        if let hollow {
            text.hollow = hollow > 0
                ? min(max(hollow, TextContent.hollowRange.lowerBound), TextContent.hollowRange.upperBound)
                : nil
        }
        if let ramp = gradientPaint {
            text.colorHex = ramp.hex
            text.fill = ramp
        }
        if !emphasis.isEmpty {
            var set = text
            set.runs = nil
            for item in emphasis {
                guard let next = set.emphasising(item.text, style: item.style) else {
                    return "the words \"\(item.text)\" are not in \"\(text.string)\"."
                }
                set = next
            }
            text = set
        }
        return nil
    }
}
