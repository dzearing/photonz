import CoreGraphics
import Foundation

// make_reel: a whole reel of an app laid out from its screenshots in one
// call (task `a-sizzle-reel-made-in-photonz-itself-not-as-an-h`).
//
// With add_shot an agent still spent about seventy calls on a 30 second
// reel: a new video, a backdrop, the music, a shot per feature, trims and
// moves to fix the timing, the transitions, an end card and its restyle,
// each turn re-reading a long recipe (the reel-cost eval of 2026-12-07,
// 5.2M input tokens). This is the storyboard as one call: the agent says what
// each beat shows and says, and the call lays the beats end to end on the
// music's beats, under one moving backdrop, with the handovers it asked for
// and an end card, through the same tools an agent would call one by one.
// Everything it makes is an ordinary layer, clip or key the agent (or a
// person) then refines. It is a layout engine fed by the brief: nothing in it
// knows a product or a kind of product.

/// One beat of a make_reel call: add_shot's own fields, its length when the
/// agent wants one, and the handover INTO it.
public struct AgentReelShot: Hashable, Sendable {
    public var source: AgentClipSource
    public var focus: CGRect?
    public var side: ShotSide?
    public var headline: String?
    public var line: String?
    public var clicks: [AgentShotClick]
    public var lengthMS: Int?
    public var handover: ClipTransitionKind?

    public init(source: AgentClipSource, focus: CGRect? = nil, side: ShotSide? = nil, headline: String? = nil,
                line: String? = nil, clicks: [AgentShotClick] = [], lengthMS: Int? = nil,
                handover: ClipTransitionKind? = nil) {
        self.source = source
        self.focus = focus
        self.side = side
        self.headline = headline
        self.line = line
        self.clicks = clicks
        self.lengthMS = lengthMS
        self.handover = handover
    }
}

/// The card a reel ends on: a title page in one of the app's styles.
public struct AgentReelEnd: Hashable, Sendable {
    public var text: String
    public var subtitle: String?
    public var style: String?

    public init(text: String, subtitle: String? = nil, style: String? = nil) {
        self.text = text
        self.subtitle = subtitle
        self.style = style
    }
}

/// A make_reel call.
public struct AgentMakeReel: Hashable, Sendable {
    /// The whole reel. Left out: about four seconds a beat and the end card.
    public var lengthMS: Int?
    /// A new video's frame. 1920 by 1080 when left out.
    public var size: CGSize?
    /// The moving backdrop under everything; nil for none.
    public var backdrop: LiveLook?
    /// A music preset's id or name; nil for none.
    public var music: String?
    public var shots: [AgentReelShot]
    public var end: AgentReelEnd?
    public var lit: Bool
    public var textColorHex: String?
    /// Every focus and click is a fraction of its screenshot (add_shot's units).
    public var fractions: Bool = false

    /// The shortest a beat may be and still be read.
    public static let shortestBeatMS = 1500
    /// A beat's length when neither it nor the reel says.
    public static let usualBeatMS = 4000

    public init(lengthMS: Int? = nil, size: CGSize? = nil, backdrop: LiveLook? = .aurora, music: String? = nil,
                shots: [AgentReelShot], end: AgentReelEnd? = nil, lit: Bool = true, textColorHex: String? = nil) {
        self.lengthMS = lengthMS
        self.size = size
        self.backdrop = backdrop
        self.music = music
        self.shots = shots
        self.end = end
        self.lit = lit
        self.textColorHex = textColorHex
    }

    /// When each beat plays and when the end card starts.
    public struct Plan: Hashable, Sendable {
        public struct Beat: Hashable, Sendable {
            public var atMS: Int
            public var lengthMS: Int
        }
        public var totalMS: Int
        public var beats: [Beat]
        /// Where the end card starts (the reel's end when it has none).
        public var endAtMS: Int

        /// The cuts moved onto the music's nearest beat (seconds on the
        /// video's clock), each only where every beat stays long enough to
        /// read, and the end card's start with them when there is one.
        public func snapped(toBeats grid: [Double]) -> Plan {
            guard !grid.isEmpty, !beats.isEmpty else { return self }
            let marks = grid.map { Int(($0 * 1000).rounded()) }.sorted()
            // The boundaries a cut may move: every beat's start after the
            // first, and the end card's start when it is before the end.
            var cuts = beats.dropFirst().map(\.atMS)
            let hasEnd = endAtMS < totalMS
            if hasEnd { cuts.append(endAtMS) }
            var moved: [Int] = []
            for (index, cut) in cuts.enumerated() {
                let before = index == 0 ? 0 : moved[index - 1]
                let after = index + 1 < cuts.count ? cuts[index + 1] : (hasEnd ? totalMS : endAtMS)
                let room = (before + AgentMakeReel.shortestBeatMS)...(after - AgentMakeReel.shortestBeatMS)
                let near = marks.filter { room.contains($0) && abs($0 - cut) <= 600 }
                    .min { abs($0 - cut) < abs($1 - cut) }
                moved.append(near ?? cut)
            }
            var plan = self
            for index in plan.beats.indices {
                let start = index == 0 ? 0 : moved[index - 1]
                let finish = index + 1 < plan.beats.count ? moved[index] : (hasEnd ? moved[moved.count - 1] : endAtMS)
                plan.beats[index] = Beat(atMS: start, lengthMS: finish - start)
            }
            if hasEnd, let last = moved.last { plan.endAtMS = last }
            return plan
        }
    }

    /// The end card's share of a reel: long enough to read, short enough to
    /// land (at 4.5 s of a 30 s reel every blind judge called it a fade-out).
    /// It also stays long enough to read its own words (a six word subtitle
    /// over a 3 s card was flagged as 0.1 s short of readable).
    static func endLengthMS(total: Int, end: AgentReelEnd?) -> Int {
        let words = [end?.text, end?.subtitle].compactMap { $0 }.joined(separator: " ")
            .split(whereSeparator: \.isWhitespace).count
        let reading = 1300 + 280 * words
        return min(4000, max(2000, max(reading, Int((Double(total) * 0.1).rounded()))))
    }

    /// The beats end to end from the start, a beat's own length kept, the rest
    /// sharing what is left evenly, and the end card after them.
    public func plan() -> Plan {
        let given = shots.compactMap(\.lengthMS).reduce(0, +)
        let free = shots.filter { $0.lengthMS == nil }.count
        let total: Int
        if let lengthMS {
            total = lengthMS
        } else {
            let beats = given + free * Self.usualBeatMS
            total = beats + (end == nil ? 0 : Self.endLengthMS(total: beats + 3000, end: end))
        }
        let endMS = end == nil ? 0 : Self.endLengthMS(total: total, end: end)
        let region = total - endMS
        let share = free > 0 ? max(0, region - given) / free : 0
        var extra = free > 0 ? max(0, region - given) - share * free : 0
        var beats: [Plan.Beat] = []
        var at = 0
        for shot in shots {
            var length = shot.lengthMS ?? share
            if shot.lengthMS == nil, extra > 0 { length += 1; extra -= 1 }
            beats.append(Plan.Beat(atMS: at, lengthMS: length))
            at += length
        }
        return Plan(totalMS: total, beats: beats, endAtMS: at)
    }

    /// Beat `index` as the add_shot call an agent would have sent.
    public func shotArguments(_ index: Int, plan: Plan, document: String?) -> AgentJSON {
        let shot = shots[index], beat = plan.beats[index]
        var args: [String: AgentJSON] = [
            "seconds": .number(Double(beat.atMS) / 1000),
            "lengthSeconds": .number(Double(beat.lengthMS) / 1000),
        ]
        switch shot.source {
        case .path(let path): args["path"] = .string(path)
        case .history(let at): args["historyIndex"] = .number(Double(at))
        }
        if let document { args["document"] = .string(document) }
        if let focus = shot.focus {
            args["focus"] = .object(["x": .number(focus.minX), "y": .number(focus.minY),
                                     "width": .number(focus.width), "height": .number(focus.height)])
        }
        if let side = shot.side { args["side"] = .string(side.rawValue) }
        if let headline = shot.headline { args["headline"] = .string(headline) }
        if let line = shot.line { args["line"] = .string(line) }
        if !shot.clicks.isEmpty {
            args["clicks"] = .array(shot.clicks.map { .object(["x": .number($0.x), "y": .number($0.y)]) })
        }
        if !lit { args["lit"] = .bool(false) }
        if let textColorHex { args["textColor"] = .string(textColorHex) }
        if fractions { args["units"] = .string("fraction") }
        return .object(args)
    }

    /// The transitions asked for: each on the cut into its beat.
    public func handovers(plan: Plan) -> [(atMS: Int, kind: ClipTransitionKind)] {
        shots.indices.dropFirst().compactMap { index in
            shots[index].handover.map { (plan.beats[index].atMS, $0) }
        }
    }
}

extension AgentTools {

    static let makeReelTools: [AgentTool] = [
        AgentTool(
            name: "make_reel",
            description: "A whole sizzle or demo reel of an app from its screenshots in one call: a video, a moving backdrop, a music preset, one add_shot per beat cut on the music's beats, the handovers asked for, and an end card. Ordinary clips, layers and keys, so any part can be refined afterwards. One undo step. Answers each beat's times and ids.",
            inputSchema: schema([
                "document": ["type": "string", "description": "A video's id to lay the reel on, from its start. Left out, a new video is made for it."],
                "seconds": ["type": "number", "minimum": 4, "maximum": 300, "description": "The whole reel. Left out: about 4 s a beat plus the end card."],
                "width": ["type": "integer", "minimum": 16, "maximum": 8000, "description": "A new video's width. 1920 when left out."],
                "height": ["type": "integer", "minimum": 16, "maximum": 8000, "description": "A new video's height. 1080 when left out."],
                "backdrop": ["type": "string", "description": .string("The moving backdrop under every beat: " + LiveLook.allCases.map(\.title).joined(separator: ", ") + ", or none. Aurora when left out.")],
                "music": ["type": "string", "description": "A music preset's id or name from list_music_presets, or none. It builds to its biggest moment where the end card starts."],
                "shots": ["type": "array", "minItems": 1, "maxItems": 16,
                          "description": "The beats in order, one feature each: add_shot's fields, without times.",
                          "items": ["type": "object", "properties": [
                              "path": ["type": "string", "description": "The screenshot: an absolute path to a PNG, JPEG or HEIC."],
                              "historyIndex": ["type": "integer", "minimum": 0, "description": "Or the screenshot by its place in list_history."],
                              "focus": ["type": "object", "description": "The part of the screenshot this beat is about, in its own pixels: one panel, dialog or sidebar reads; a whole desktop does not.",
                                        "properties": ["x": ["type": "number"], "y": ["type": "number"],
                                                       "width": ["type": "number"], "height": ["type": "number"]],
                                        "required": ["x", "y", "width", "height"], "additionalProperties": false],
                              "side": ["type": "string", "enum": .array(ShotSide.allCases.map { .string($0.rawValue) }),
                                       "description": "Where the screen stands; takes turns right and left when left out. center for a wide one, words above."],
                              "headline": ["type": "string", "description": "Four words or so."],
                              "line": ["type": "string", "description": "One short line under it."],
                              "clicks": ["type": "array", "description": "Spots in the screenshot's own pixels the pointer presses, spread through the beat.",
                                         "items": ["type": "object", "properties": ["x": ["type": "number"], "y": ["type": "number"]],
                                                   "required": ["x", "y"], "additionalProperties": false]],
                              "lengthSeconds": ["type": "number", "minimum": .number(1.5), "description": "This beat's length; the beats without one share the rest evenly."],
                              "handover": ["type": "string", "enum": .array(ClipTransitionKind.allCases.map { .string($0.rawValue) }),
                                           "description": "The transition on the cut INTO this beat, where the story turns (whipPan, zoomThrough, lightSweep...). A plain cut when left out."],
                          ], "additionalProperties": false]],
                "end": ["type": "object", "description": "The end card: a title page over the backdrop. None when left out.",
                        "properties": ["text": ["type": "string", "description": "The product's name, or the action to take."],
                                       "subtitle": ["type": "string", "description": "One line under it."],
                                       "style": ["type": "string", "description": "A style's name from list_titles. The first when left out."]],
                        "required": ["text"], "additionalProperties": false],
                "lit": ["type": "boolean", "description": "false: no scene light, a soft drop shadow under each screen."],
                "textColor": ["type": "string", "description": "#RRGGBB for every beat's words. White when left out, for a dark backdrop."],
                "units": ["type": "string", "enum": ["pixels", "fraction"],
                          "description": "fraction: every focus and click is a fraction of its screenshot's width and height, 0 to 1. pixels when left out."],
            ], required: ["shots"])),
    ]

    static let makeReelToolNames: Set<String> = Set(makeReelTools.map(\.name))

    static func makeReelRequest(_ name: String, _ args: [String: AgentJSON],
                                document: String?) -> Result<AgentRequest, AgentToolError> {
        func fail(_ words: String) -> Result<AgentRequest, AgentToolError> { .failure(AgentToolError("\(name): \(words)")) }
        guard let items = args["shots"]?.arrayValue, !items.isEmpty else {
            return fail("give shots: one beat per feature, each with a screenshot's path.")
        }
        var shots: [AgentReelShot] = []
        for (index, item) in items.enumerated() {
            let number = index + 1
            let source: AgentClipSource
            switch (item["path"]?.stringValue, item["historyIndex"]?.intValue) {
            case (let path?, nil): source = .path(path)
            case (nil, let at?): source = .history(index: at)
            case (nil, nil): return fail("shot \(number) needs a screenshot: its path or historyIndex.")
            default: return fail("shot \(number): a path or a historyIndex, not both.")
            }
            var shot = AgentReelShot(source: source, headline: item["headline"]?.stringValue, line: item["line"]?.stringValue)
            if let box = item["focus"] {
                guard let x = box["x"]?.doubleValue, let y = box["y"]?.doubleValue,
                      let w = box["width"]?.doubleValue, let h = box["height"]?.doubleValue, w > 0, h > 0 else {
                    return fail("shot \(number): focus is x, y, width and height in the screenshot's pixels.")
                }
                shot.focus = CGRect(x: x, y: y, width: w, height: h)
            }
            if let word = item["side"]?.stringValue {
                guard let side = ShotSide(rawValue: word) else { return fail("shot \(number): side is left, right or center.") }
                shot.side = side
            }
            for click in item["clicks"]?.arrayValue ?? [] {
                guard let x = click["x"]?.doubleValue, let y = click["y"]?.doubleValue else {
                    return fail("shot \(number): each click is an x and y in the screenshot's pixels.")
                }
                if click["seconds"] != nil {
                    return fail("shot \(number): make_reel spreads the clicks through the beat; to time one, add_shot or add_pointer afterwards.")
                }
                shot.clicks.append(AgentShotClick(x: x, y: y))
            }
            if let length = item["lengthSeconds"]?.doubleValue {
                guard length * 1000 >= Double(AgentMakeReel.shortestBeatMS) else {
                    return fail("shot \(number): a beat lasts at least 1.5 s.")
                }
                shot.lengthMS = Int((length * 1000).rounded())
            }
            if let word = item["handover"]?.stringValue {
                guard let kind = ClipTransitionKind(rawValue: word) else {
                    return fail("shot \(number): there is no transition called \(word). They are "
                                + ClipTransitionKind.allCases.map(\.rawValue).joined(separator: ", ") + ".")
                }
                shot.handover = kind
            }
            shots.append(shot)
        }
        var call = AgentMakeReel(shots: shots)
        if let seconds = args["seconds"]?.doubleValue {
            guard (4...300).contains(seconds) else { return fail("seconds is 4 to 300.") }
            call.lengthMS = Int((seconds * 1000).rounded())
        }
        if let w = args["width"]?.intValue, let h = args["height"]?.intValue { call.size = CGSize(width: w, height: h) }
        else if args["width"] != nil || args["height"] != nil { return fail("give width and height together.") }
        if let word = args["backdrop"]?.stringValue {
            if word.lowercased() == "none" { call.backdrop = nil } else {
                guard let look = LiveLook.named(word) else {
                    return fail("there is no backdrop called \(word). They are "
                                + LiveLook.allCases.map(\.title).joined(separator: ", ") + ", or none.")
                }
                call.backdrop = look
            }
        }
        if let word = args["music"]?.stringValue, word.lowercased() != "none", !word.isEmpty { call.music = word }
        if let end = args["end"] {
            guard let text = end["text"]?.stringValue, !text.isEmpty else {
                return fail("the end card needs its text: the product's name or the action to take.")
            }
            call.end = AgentReelEnd(text: text, subtitle: end["subtitle"]?.stringValue, style: end["style"]?.stringValue)
        }
        switch args["units"]?.stringValue {
        case nil, "pixels": break
        case "fraction": call.fractions = true
        default: return fail("units is pixels or fraction.")
        }
        call.lit = args["lit"]?.boolValue ?? true
        call.textColorHex = args["textColor"]?.stringValue
        let plan = call.plan()
        if let short = plan.beats.firstIndex(where: { $0.lengthMS < AgentMakeReel.shortestBeatMS }) {
            return fail("at \(Double(plan.totalMS) / 1000) s, beat \(short + 1) would be under 1.5 s. Give the reel more seconds or fewer shots.")
        }
        return .success(.makeReel(document: document, call: call))
    }
}
