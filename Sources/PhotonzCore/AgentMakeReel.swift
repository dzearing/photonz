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
    /// The card's colours (restyle_title's theme). Left out, its words take
    /// the beats' ink over a backdrop.
    public var theme: String?
    /// The card's own background (restyle_title's background kind), shown.
    /// Agents restyled the card by hand in one to four calls on every run of
    /// the reel-cost eval's round 15 (2026-12-08).
    public var background: String?

    public init(text: String, subtitle: String? = nil, style: String? = nil, theme: String? = nil, background: String? = nil) {
        self.text = text
        self.subtitle = subtitle
        self.style = style
        self.theme = theme
        self.background = background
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
    /// Each beat long enough ends with the camera diving in on its detail
    /// once its words are read (`dive(beat:target:side:canvas:)`).
    public var dive: Bool = true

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

        /// The end card moved onto the music's own peak (its hit), when that
        /// is near and leaves the last beat and the card long enough: the
        /// music is built to hit at the card, and a card a beat away from the
        /// hit read as a hit that missed (watch_video, 2026-12-08).
        public func endingOn(peakMS: Int) -> Plan {
            guard endAtMS < totalMS, let last = beats.last, abs(peakMS - endAtMS) <= 700,
                  peakMS - last.atMS >= AgentMakeReel.shortestBeatMS, totalMS - peakMS >= 1500 else { return self }
            var plan = self
            plan.beats[plan.beats.count - 1].lengthMS = peakMS - last.atMS
            plan.endAtMS = peakMS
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
        // Every beat timed and the beats short of the reel: they stretch
        // together so the end card keeps its share, rather than the card
        // taking what is left. Every agent of round 15 timed its beats to
        // about 25 s of a 30 s reel and left a 4.5 to 5.6 s card, which
        // blind judges called long (2026-12-08).
        var stretched: [Int?] = shots.map(\.lengthMS)
        if free == 0, lengthMS != nil, end != nil, given > 0, given < region {
            var left = region
            for index in stretched.indices {
                let own = stretched[index] ?? 0
                let length = index == stretched.count - 1 ? left : Int((Double(own) * Double(region) / Double(given)).rounded())
                stretched[index] = length
                left -= length
            }
        }
        var beats: [Plan.Beat] = []
        var at = 0
        for (index, shot) in shots.enumerated() {
            var length = stretched[index] ?? share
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

/// A beat's second moment: once its words have been read they fade, and the
/// camera dives in on the beat's detail (its first click, or the screen's
/// upper middle) until the cut, where it is back for the next beat. Without
/// it every blind judge of the reel-cost eval (2026-12-07, three briefs,
/// three sessions) scored the camera 4 of 10: "each beat is a static tilted
/// card", "push in close on one readable detail".
public struct ReelDive: Hashable, Sendable {
    public var fromMS: Int
    public var toMS: Int
    /// The camera's push, slide across and slide down at the end of the dive.
    public var depth: Double
    public var x: Double
    public var y: Double
}

extension AgentMakeReel {

    /// The music's level line that makes the end card land: the music sinks
    /// 4 dB over the two seconds before the card and comes back on it, so the
    /// second after the reveal stands over the two before. What a round 16
    /// agent did by hand after a laid hit only made the mix louder, and what
    /// watch_video then passed (2026-12-08). Nil when the card is too early.
    public static func liftDip(cardMS: Int, document: String, clip: String) -> AgentJSON? {
        guard cardMS >= 3000 else { return nil }
        let card = Double(cardMS) / 1000
        let points: [(Double, Double)] = [(0, 0), (card - 2.6, 0), (card - 1.8, -4), (card - 0.06, -4), (card, 0)]
        return .object([
            "document": .string(document), "layer": .string(clip),
            "level": .array(points.map { .object(["seconds": .number(($0.0 * 1000).rounded() / 1000), "dB": .number($0.1)]) }),
        ])
    }

    /// Whether watch_video's problems say the sound does not lift at the reveal.
    public static func saysNoLift(_ problems: [String]) -> Bool {
        problems.contains { $0.hasPrefix("The sound does not lift at the reveal") }
    }

    /// Whether beat `index` may end in a dive: only when dives are on and the
    /// cut out of it is plain. The camera springing back inside a designed
    /// handover read as a blink (watch_video, 2026-12-07: 9 to 12 times the
    /// median frame change against about 5 without the dive).
    public func divesInto(_ index: Int) -> Bool {
        guard dive, shots.indices.contains(index) else { return false }
        return index + 1 >= shots.count || shots[index + 1].handover == nil
    }

    /// The shortest beat that reads its words and then dives.
    public static let diveShortestBeatMS = 3200

    /// How long a beat's words need on screen before its dive fades them:
    /// the longer of its headline and line by watch_video's own reading rule,
    /// plus the moment their reveal takes to bring them in.
    public static func readMS(headline: String?, line: String?) -> Int {
        let needs = [headline, line].compactMap { $0 }
            .map { VideoWatch.secondsToRead(words: VideoWatch.wordCount($0)) }.max() ?? 0
        return needs > 0 ? Int((needs * 1000).rounded()) + 400 : 0
    }

    /// How far forward a beat's screen stands at the end of its beat, where
    /// the dive is deepest.
    public static let screenDepth: Double = ShotLayout.standDepth + ShotLayout.pushBy
    /// The most a dive grows the screen: twice its size brings one row of a
    /// page of small text in to be read.
    public static let deepestDive: Double = 2.0

    /// The dive at the end of one beat toward `target` on the canvas, or nil
    /// for a beat too short to read and dive. With the screen's `sharpZoom`
    /// (add_shot answers it), it goes as deep as the screenshot stays sharp,
    /// up to `deepestDive`: on a page of small text the usual push of about
    /// a quarter left every row still too small to read (the private brief
    /// of the reel-cost eval, 2026-12-07).
    /// `readMS` is how long the beat's words need on screen first
    /// (`readMS(headline:line:)`): the words fade as the dive starts.
    public static func dive(beat: Plan.Beat, target: CGPoint, side: ShotSide, canvas: CGSize,
                            sharpZoom: Double? = nil, readMS: Int = 0) -> ReelDive? {
        guard beat.lengthMS >= diveShortestBeatMS, canvas.width > 0, canvas.height > 0 else { return nil }
        let from = beat.atMS + max(2000, beat.lengthMS * 55 / 100, readMS + 250)
        let to = beat.atMS + beat.lengthMS
        guard to - from >= 1000 else { return nil }
        // The camera the reel is seen through: 45 degrees as standard.
        let eye = Projection3D(camera: nil, canvas: canvas).eyeDistance
        let reach = eye.isFinite ? eye : Double(canvas.height) * 1.2
        // Aimed at from inside the frame, so it never heads off the edge.
        let aim = CGPoint(x: min(max(target.x, canvas.width * 0.15), canvas.width * 0.85),
                          y: min(max(target.y, canvas.height * 0.2), canvas.height * 0.8))
        var depth = ((side == .close ? 0.12 : 0.22) * reach).rounded()
        var centring = 0.75
        if let sharpZoom, sharpZoom.isFinite, reach > screenDepth {
            let zoom = min(deepestDive, max(1.08, sharpZoom * ShotLayout.softestStretch))
            depth = ((reach - screenDepth) * (1 - 1 / zoom)).rounded()
            // The deeper it goes, the nearer the middle the detail must be
            // to stay in the frame.
            centring = min(0.95, max(0.6, 0.75 + (zoom - 1.28) * 0.3))
        }
        var x = Double(aim.x - canvas.width / 2) * centring, y = Double(aim.y - canvas.height / 2) * centring
        // Slid no further than the push leaves the canvas (and the backdrop
        // on it) filling the frame: a dive toward a far corner once showed
        // a hard black strip down the frame's side.
        for _ in 0..<40 where !covers(canvas: canvas, depth: depth, x: x, y: y) {
            x *= 0.9
            y *= 0.9
        }
        if !covers(canvas: canvas, depth: depth, x: x, y: y) { x = 0; y = 0 }
        return ReelDive(fromMS: from, toMS: to, depth: depth, x: x.rounded(.towardZero), y: y.rounded(.towardZero))
    }

    /// Whether the canvas, seen by a camera pushed `depth` in and slid by
    /// `x` and `y`, still fills the whole frame.
    static func covers(canvas: CGSize, depth: Double, x: Double, y: Double) -> Bool {
        var camera = SceneCamera.default
        camera.depth = depth
        camera.x = x
        camera.y = y
        let seen = Projection3D(camera: camera, canvas: canvas)
        let corners = [CGPoint.zero, CGPoint(x: canvas.width, y: 0), CGPoint(x: 0, y: canvas.height),
                       CGPoint(x: canvas.width, y: canvas.height)]
            .compactMap { seen.project(Point3D(x: Double($0.x), y: Double($0.y), z: 0)) }
        guard corners.count == 4 else { return false }
        let covered = corners.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        return covered.insetBy(dx: 2, dy: 2).contains(CGRect(origin: .zero, size: canvas))
    }

    /// The dive as set_camera calls: still until it starts, easing in to the
    /// detail, held there to the cut and back at the cut.
    public static func cameraCalls(for dive: ReelDive, document: String?) -> [AgentJSON] {
        func key(_ ms: Int, _ depth: Double, _ x: Double, _ y: Double, ease: String?) -> AgentJSON {
            var args: [String: AgentJSON] = ["seconds": .number(Double(ms) / 1000), "depth": .number(depth),
                                             "x": .number(x), "y": .number(y)]
            if let ease { args["ease"] = .string(ease) }
            if let document { args["document"] = .string(document) }
            return .object(args)
        }
        return [key(dive.fromMS, 0, 0, 0, ease: KeyEase.easeInAndOut.rawValue),
                key(dive.toMS - 40, dive.depth, dive.x, dive.y, ease: KeyEase.hold.rawValue),
                key(dive.toMS, 0, 0, 0, ease: nil)]
    }

    /// A beat's words fading as its dive starts, as a set_keys call.
    public static func wordsFade(for dive: ReelDive, layer: String, document: String?) -> AgentJSON {
        var args: [String: AgentJSON] = [
            "layer": .string(layer), "property": .string("opacity"),
            "keys": .array([.object(["seconds": .number(Double(dive.fromMS - 250) / 1000), "value": .number(100)]),
                            .object(["seconds": .number(Double(dive.fromMS + 150) / 1000), "value": .number(0)])]),
        ]
        if let document { args["document"] = .string(document) }
        return .object(args)
    }
}

extension AgentTools {

    static let makeReelTools: [AgentTool] = [
        AgentTool(
            name: "make_reel",
            description: "A whole sizzle or demo reel of an app from its screenshots in one call: a video, a moving backdrop, a music preset, one add_shot per beat cut on the music's beats, the handovers asked for, and an end card. Ordinary clips, layers and keys, so any part can be refined afterwards. One undo step. Answers each beat's times and ids, and what watch_video finds in it (problems).",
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
                                       "description": "Where the screen stands: right, left, center (words above) or close (big, running off the bottom, words at the top left). Left out, beats take turns right, left and close, and a wide focus stands in the center."],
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
                                       "style": ["type": "string", "description": .string("A title page style: " + BuiltInTitle.presets(of: .titlePage).map(\.name).joined(separator: ", ") + ", or one of the person's own from list_titles. The first when left out.")],
                                       "theme": ["type": "string", "description": .string("Its colours: original (the style's own), " + AgentTitleRestyle.themeNames.joined(separator: ", ") + ". Left out over a backdrop, its words take the beats' ink.")],
                                       "background": ["type": "string", "enum": .array(TitleBackgroundKind.offered(glass: true).map { .string($0.rawValue) }),
                                                      "description": "Its own background, shown. Left out over a backdrop, the words stand on the backdrop."]],
                        "required": ["text"], "additionalProperties": false],
                "lit": ["type": "boolean", "description": "false: no scene light, a soft drop shadow under each screen."],
                "textColor": ["type": "string", "description": "#RRGGBB for every beat's words. White when left out, for a dark backdrop."],
                "units": ["type": "string", "enum": ["pixels", "fraction"],
                          "description": "fraction: every focus and click is a fraction of its screenshot's width and height, 0 to 1. pixels when left out."],
                "dive": ["type": "boolean", "description": "false: each beat holds on its screen to the cut. Left out, a beat of 3.2 s or more fades its words once read and the camera dives in on its first click (or its screen) until the cut; a beat whose cut out is a handover holds."],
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
                guard let side = ShotSide(rawValue: word) else { return fail("shot \(number): side is left, right, center or close.") }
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
            let theme = end["theme"]?.stringValue
            if let theme, theme != "original", !AgentTitleRestyle.themeNames.contains(where: { $0.caseInsensitiveCompare(theme) == .orderedSame }) {
                return fail("the end card's theme is original or one of " + AgentTitleRestyle.themeNames.joined(separator: ", ") + ".")
            }
            let background = end["background"]?.stringValue
            if let background, !TitleBackgroundKind.offered(glass: true).map(\.rawValue).contains(background) {
                return fail("the end card's background is one of " + TitleBackgroundKind.offered(glass: true).map(\.rawValue).joined(separator: ", ") + ".")
            }
            call.end = AgentReelEnd(text: text, subtitle: end["subtitle"]?.stringValue, style: end["style"]?.stringValue,
                                    theme: theme, background: background)
        }
        switch args["units"]?.stringValue {
        case nil, "pixels": break
        case "fraction": call.fractions = true
        default: return fail("units is pixels or fraction.")
        }
        call.lit = args["lit"]?.boolValue ?? true
        call.dive = args["dive"]?.boolValue ?? true
        call.textColorHex = args["textColor"]?.stringValue
        let plan = call.plan()
        if let short = plan.beats.firstIndex(where: { $0.lengthMS < AgentMakeReel.shortestBeatMS }) {
            return fail("at \(Double(plan.totalMS) / 1000) s, beat \(short + 1) would be under 1.5 s. Give the reel more seconds or fewer shots.")
        }
        return .success(.makeReel(document: document, call: call))
    }
}
