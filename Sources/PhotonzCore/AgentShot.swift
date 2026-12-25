import CoreGraphics
import Foundation

// add_shot: one beat of a demo or sizzle reel in one call (task
// `a-sizzle-reel-made-in-photonz-itself-not-as-an-h`).
//
// An agent asked for a reel of an app reached for a hand-written 3D web page,
// because getting the look launch films have out of Photonz took about fifteen
// calls a beat (a still placed and cropped by hand, turned in space, keyed so
// it settles, a light, words set as a headline beside it, and a pointer aimed
// at where a button lands on a TURNED window, which meant doing the
// projection by hand). On 2026-12-07 a fresh agent given the native recipe
// built flat crops in 101 calls and a blind judge scored it 4 out of 10 to
// the web page's 6. This is the beat as one call: the part of the screenshot
// that matters, standing on a lit set, turned toward the frame's middle and
// settling as the beat plays, the words beside it, and the pointer pressing
// where the agent pointed in the screenshot's own pixels.
//
// Everything it makes is an ordinary layer with ordinary keys: a person picks
// the picture, the words or the pointer afterwards and changes them like any
// other. Nothing here knows any product: it is layout and motion fed by the
// screenshot, the box and the words the agent gives.

/// Where a shot's screen stands in the frame. Its words take the other side;
/// in the middle they stand above it. A close shot stands big across the
/// frame and runs off its bottom edge, tipped back under words at the top
/// left: the beat that breaks the side-to-side rhythm (every blind judge of
/// the reel-cost eval named one layout repeated beat after beat).
public enum ShotSide: String, CaseIterable, Hashable, Sendable {
    case left, right, center, close
}

/// One press the pointer makes on a shot: a point in the screenshot's own
/// pixels, and when (nil spreads the presses through the beat).
public struct AgentShotClick: Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var atMS: Int?

    public init(x: Double, y: Double, atMS: Int? = nil) {
        self.x = x
        self.y = y
        self.atMS = atMS
    }
}

/// An add_shot call.
public struct AgentShot: Hashable, Sendable {
    public var source: AgentClipSource
    public var atMS: Int
    public var lengthMS: Int
    /// The part of the screenshot the beat is about, in its own pixels. The
    /// whole picture when nil.
    public var focus: CGRect?
    /// Nil takes turns: right, then left, then right.
    public var side: ShotSide?
    public var headline: String?
    public var line: String?
    public var clicks: [AgentShotClick]
    /// Whether the set is lit (the screen stands forward and casts on what is
    /// behind it). True when left out.
    public var lit: Bool
    public var textColorHex: String?
    /// The focus and clicks are fractions of the screenshot's width and
    /// height (0 to 1) rather than its pixels, so an agent that saw a scaled
    /// copy never has to learn its real size.
    public var fractions: Bool

    public init(source: AgentClipSource, atMS: Int, lengthMS: Int, focus: CGRect? = nil, side: ShotSide? = nil,
                headline: String? = nil, line: String? = nil, clicks: [AgentShotClick] = [], lit: Bool = true,
                textColorHex: String? = nil, fractions: Bool = false) {
        self.fractions = fractions
        self.source = source
        self.atMS = atMS
        self.lengthMS = lengthMS
        self.focus = focus
        self.side = side
        self.headline = headline
        self.line = line
        self.clicks = clicks
        self.lit = lit
        self.textColorHex = textColorHex
    }
}

extension PhotonzDocument {
    /// The track a shot starting at `ms` lands on: the one whose still
    /// picture ends there, so two beats' screens meet at a cut a transition
    /// can go on. Nil when no still ends there (the first beat, or a gap).
    public func agentShotTrack(atMS ms: Int) -> UUID? {
        for track in timelineTracks where track.kind == .video {
            for id in clipIDs(onTrack: track.id) {
                guard let clip = layer(id: id), clip.movie == nil, let time = clip.time,
                      abs(time.outMS - ms) <= 2, ms > time.inMS, case .image = clip.content else { continue }
                return track.id
            }
        }
        return nil
    }
}

extension AgentShot {
    /// Whether words in `hex` are light (white when it does not read).
    public static func lightInk(_ hex: String?) -> Bool {
        guard let hex else { return true }
        let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard digits.count >= 6, let value = UInt32(digits.prefix(6), radix: 16) else { return true }
        let r = Double((value >> 16) & 0xFF), g = Double((value >> 8) & 0xFF), b = Double(value & 0xFF)
        return (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255 > 0.5
    }
}

/// One more call the shot makes through the tools' own door (words, the
/// light, the pointer), in the shape an agent would send it.
public struct AgentShotFollowUp: Hashable, Sendable {
    public var tool: String
    public var arguments: AgentJSON
    /// For the line under a headline: the gap to leave under the headline as
    /// the app actually set it, since a headline's height is only a guess
    /// until its face is measured (a wrapped headline once ran into its line).
    public var gapBelowHeadline: Double?
    /// For words: a firmer shadow than the Text tool's own, set on them with
    /// set_layer once they land, so they read over a bright moving backdrop.
    public var shadow: AgentJSON?

    public init(tool: String, arguments: AgentJSON, gapBelowHeadline: Double? = nil, shadow: AgentJSON? = nil) {
        self.tool = tool
        self.arguments = arguments
        self.gapBelowHeadline = gapBelowHeadline
        self.shadow = shadow
    }

    /// The shadow under light words on a reel's beat: the Text tool's soft
    /// one left lines at 3.9 to 4.4:1 over bright backdrops against
    /// watch_video's 4.5 (the reel-cost eval, 2026-12-08), and agents set
    /// about this one by hand on every line.
    public static let firmShadow: AgentJSON = .object([
        "color": .string("#000000"), "opacity": .number(0.75), "radius": .number(18), "y": .number(2),
    ])
}

/// What add_shot answers, and what is left for the app to land after it.
public struct AgentShotFramed: Encodable, Hashable, Sendable {
    public let picture: String
    public let name: String
    public let side: String
    /// The box the screen settles in, before it is turned, in canvas points.
    public let box: CGRect
    public let fromSeconds: Double
    public let toSeconds: Double
    /// Where each press lands on the canvas, and when.
    public let clicks: [Click]
    /// How many times bigger the screen may be seen before its screenshot
    /// goes soft (ShotLayout.sharpZoom), so a camera move knows how far in
    /// it may go.
    public let sharpZoom: Double
    /// Said when a focus too wide to read was narrowed (ShotLayout.readableFocus).
    public var narrowed: String? = nil
    public struct Click: Encodable, Hashable, Sendable {
        public let seconds: Double
        public let x: Double
        public let y: Double
    }
}

/// The plan of one shot: the numbers it is laid out by. Pure, so a test can
/// read every one.
public struct ShotLayout: Hashable, Sendable {
    public var side: ShotSide
    public var box: CGRect
    /// The crop of the screenshot, in its pixels.
    public var crop: CGRect
    public var textOrigin: CGPoint
    public var textWidth: CGFloat
    public var textAlignment: String
    public var headlineSize: CGFloat
    public var lineSize: CGFloat
    public var lineTop: CGFloat
    /// How far forward the screen stands, settled.
    public var depth: Double
    public var cornerRadius: CGFloat

    /// The turn it arrives with, the turn it settles to, and the one it has
    /// drifted to by the end, about the upright (swing) and across (tip).
    public var swing: (from: Double, settle: Double, end: Double) {
        switch side {
        case .right: (-30, -14, -4)
        case .left: (30, 14, 4)
        case .center: (0, 0, 0)
        // A glide across: it arrives turned one way and has opened past
        // square the other way by the end.
        case .close: (-14, -6, 6)
        }
    }
    public var tip: (from: Double, settle: Double, end: Double) {
        switch side {
        case .right, .left: (8, 6, 2)
        case .center: (26, 14, 5)
        case .close: (32, 20, 11)
        }
    }

    /// A focus this much wider than tall reads only across the middle: at a
    /// side it stood a third of the frame wide (a status strip, 2026-12-07).
    public static let wideAspect: CGFloat = 2.1

    /// The side a shot takes when the agent leaves it out: right, left and
    /// close in turn, and the middle for a wide strip. A tall focus takes the
    /// right in its close turn, since running off the bottom would cut most
    /// of it away (a sidebar, 2026-12-07).
    /// With the `canvas`, a focus too small to stand big without being
    /// stretched past `softestStretch` takes the right in its close turn too.
    public static func usualSide(number: Int, crop: CGRect, canvas: CGSize? = nil) -> ShotSide {
        guard crop.height > 0 else { return .right }
        let aspect = crop.width / crop.height
        if aspect >= wideAspect { return .center }
        let turn = [ShotSide.right, .left, .close][((number - 1) % 3 + 3) % 3]
        guard turn == .close else { return turn }
        if aspect < 1.2 { return .right }
        if let canvas, canvas.width > 0,
           Double(crop.width) * softestStretch / endScale(canvas: canvas, depth: standDepth) < Double(canvas.width) * 0.6 {
            return .right
        }
        return turn
    }

    /// How far forward a lit screen stands, settled.
    public static let standDepth: Double = 120
    /// The most a screenshot's pixel is stretched where the frame shows it:
    /// a quarter over its own size still reads crisp, while a close beat of
    /// a small dialog drawn at three times its pixels read "soft and
    /// upscaled" to the sizzle skill's judges (2026-12-08).
    public static let softestStretch: Double = 1.25

    /// How much bigger than its box a screen standing at `depth` is seen at
    /// the end of its beat, pushed in by `pushBy`.
    static func endScale(canvas: CGSize, depth: Double) -> Double {
        let eye = Projection3D(camera: nil, canvas: canvas).eyeDistance
        guard eye.isFinite, eye > depth + pushBy else { return 1 }
        return eye / (eye - depth - pushBy)
    }

    /// How many times bigger the screen may still be seen (by a camera
    /// diving in) before its screenshot's pixels are stretched past
    /// `softestStretch`'s own measure, at the end of its beat: 2 for a
    /// retina panel shown at half its pixels, under 1 for one already big.
    public func sharpZoom(canvas: CGSize) -> Double {
        guard box.width > 0 else { return 1 }
        return Double(crop.width / box.width) / Self.endScale(canvas: canvas, depth: depth)
    }
    /// How far behind its settled depth it arrives from, and how far past it
    /// the slow push has carried it by the end. The push and the turn
    /// opening toward the viewer keep the screen moving through the whole
    /// beat: at 36 points and five degrees a blind judge read the hold after
    /// it settled as a slideshow (the reel-cost eval, 2026-12-07).
    public static let arriveFrom: Double = -90
    public static let pushBy: Double = 100
    /// When the arrival has settled, from the shot's start.
    public static func settleMS(lengthMS: Int) -> Int { min(1000, max(300, lengthMS * 3 / 10)) }

    public static func == (a: ShotLayout, b: ShotLayout) -> Bool {
        a.side == b.side && a.box == b.box && a.crop == b.crop && a.textOrigin == b.textOrigin
            && a.textWidth == b.textWidth && a.textAlignment == b.textAlignment && a.headlineSize == b.headlineSize
            && a.lineSize == b.lineSize && a.lineTop == b.lineTop && a.depth == b.depth && a.cornerRadius == b.cornerRadius
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(side)
        hasher.combine(box.origin.x); hasher.combine(box.origin.y); hasher.combine(box.width); hasher.combine(box.height)
    }

    /// Lays a shot out on a canvas: the screen fitted beside its words, the
    /// words' size and place, from the canvas alone so any frame size works.
    public static func plan(canvas: CGSize, pictureSize: CGSize, focus: CGRect?, side: ShotSide,
                            headline: String?, line: String?, lit: Bool) -> ShotLayout {
        let w = canvas.width, h = canvas.height
        let whole = CGRect(origin: .zero, size: pictureSize)
        var crop = (focus ?? whole).standardized.intersection(whole)
        if crop.isNull || crop.width < 1 || crop.height < 1 { crop = whole }
        let hasWords = !(headline ?? "").isEmpty || !(line ?? "").isEmpty
        // The room the screen may fill, and where its middle sits.
        let room: CGSize
        let middle: CGPoint
        switch side {
        case .right:
            room = CGSize(width: w * (hasWords ? 0.56 : 0.78), height: h * 0.70)
            middle = CGPoint(x: hasWords ? w * 0.655 : w * 0.5, y: h * 0.5)
        case .left:
            room = CGSize(width: w * (hasWords ? 0.56 : 0.78), height: h * 0.70)
            middle = CGPoint(x: hasWords ? w * 0.345 : w * 0.5, y: h * 0.5)
        case .center:
            room = CGSize(width: w * 0.78, height: h * (hasWords ? 0.58 : 0.72))
            middle = CGPoint(x: w * 0.5, y: hasWords ? h * 0.61 : h * 0.5)
        case .close:
            room = CGSize(width: w * 0.86, height: h * (hasWords ? 0.86 : 0.92))
            middle = CGPoint(x: w * 0.5, y: h * 0.5)
        }
        let fit = min(room.width / crop.width, room.height / crop.height)
        let size = CGSize(width: (crop.width * fit).rounded(), height: (crop.height * fit).rounded())
        var box = CGRect(x: (middle.x - size.width / 2).rounded(), y: (middle.y - size.height / 2).rounded(),
                         width: size.width, height: size.height)
        // Turned and standing forward, its near edge is seen bigger than its
        // box: shrink it about its middle until every pose it takes stays
        // inside the frame, with a margin.
        let depth: Double = lit ? standDepth : 0
        let sample = ShotLayout(side: side, box: box, crop: crop, textOrigin: .zero, textWidth: 0, textAlignment: "",
                                headlineSize: 0, lineSize: 0, lineTop: 0, depth: depth, cornerRadius: 0)
        let inside = CGRect(origin: .zero, size: canvas).insetBy(dx: min(w, h) * 0.04, dy: min(w, h) * 0.04)
        let headlineSize = (h * 0.085).rounded()
        let lineSize = (h * 0.032).rounded()
        if side == .close {
            return closePlan(canvas: canvas, crop: crop, box: box, sample: sample, inside: inside,
                             headline: headline, line: line, headlineSize: headlineSize, lineSize: lineSize)
        }
        for _ in 0..<4 {
            let seen = sample.poses.compactMap { Self.seenBounds(of: box, turn: $0, canvas: canvas) }
                .reduce(CGRect.null) { $0.union($1) }
            guard !seen.isNull, !inside.contains(seen) else { break }
            let mid = CGPoint(x: box.midX, y: box.midY)
            let reach = max((mid.x - seen.minX) / max(1, mid.x - inside.minX), (seen.maxX - mid.x) / max(1, inside.maxX - mid.x),
                            (mid.y - seen.minY) / max(1, mid.y - inside.minY), (seen.maxY - mid.y) / max(1, inside.maxY - mid.y))
            guard reach > 1 else { break }
            let k = 1 / reach
            box = CGRect(x: (mid.x - box.width * k / 2).rounded(), y: (mid.y - box.height * k / 2).rounded(),
                         width: (box.width * k).rounded(), height: (box.height * k).rounded())
        }

        let textWidth: CGFloat, textX: CGFloat, alignment: String
        switch side {
        case .right: textWidth = w * 0.29; textX = w * 0.06; alignment = "left"
        case .left: textWidth = w * 0.28; textX = w * 0.66; alignment = "left"
        case .center, .close: textWidth = w * 0.80; textX = w * 0.10; alignment = "center"
        }
        let headlineHeight = Self.height(of: headline, size: headlineSize, width: textWidth, leading: 1.0)
        let gap = (headline ?? "").isEmpty || (line ?? "").isEmpty ? 0 : (headlineSize * 0.35).rounded()
        let lineHeight = Self.height(of: line, size: lineSize, width: textWidth, leading: 1.25)
        let total = headlineHeight + gap + lineHeight
        let top: CGFloat = side == .center
            ? max(h * 0.06, (box.minY - h * 0.04 - total).rounded())
            : (h * 0.5 - total / 2).rounded()
        return ShotLayout(side: side, box: box, crop: crop, textOrigin: CGPoint(x: textX.rounded(), y: top),
                          textWidth: textWidth.rounded(), textAlignment: alignment, headlineSize: headlineSize,
                          lineSize: lineSize, lineTop: top + headlineHeight + gap, depth: depth,
                          cornerRadius: max(8, (min(box.width, box.height) * 0.022).rounded()))
    }

    /// A close shot: the words at the top left, the screen big across the
    /// middle below them, its top kept under the words and its sides inside
    /// the frame in every pose, its bottom free to run off the frame.
    private static func closePlan(canvas: CGSize, crop: CGRect, box start: CGRect, sample: ShotLayout, inside: CGRect,
                                  headline: String?, line: String?, headlineSize: CGFloat, lineSize: CGFloat) -> ShotLayout {
        let w = canvas.width, h = canvas.height
        let textX = (w * 0.06).rounded(), textWidth = (w * 0.62).rounded()
        let top = (h * 0.07).rounded()
        let headlineHeight = Self.height(of: headline, size: headlineSize, width: textWidth, leading: 1.0)
        let gap = (headline ?? "").isEmpty || (line ?? "").isEmpty ? 0 : (headlineSize * 0.35).rounded()
        let lineHeight = Self.height(of: line, size: lineSize, width: textWidth, leading: 1.25)
        let wordsBottom = headlineHeight + lineHeight > 0 ? top + headlineHeight + gap + lineHeight : inside.minY
        let floor = wordsBottom + (h * 0.035).rounded()
        var box = start
        // Never bigger than its pixels allow, seen at its end.
        let widest = Double(crop.width) * softestStretch / endScale(canvas: canvas, depth: sample.depth)
        if Double(box.width) > widest, box.width > 0 {
            let k = CGFloat(widest) / box.width
            box = CGRect(x: (box.midX - box.width * k / 2).rounded(), y: box.minY,
                         width: (box.width * k).rounded(.down), height: (box.height * k).rounded(.down))
        }
        box.origin.y = floor
        for _ in 0..<8 {
            let seen = sample.poses.compactMap { Self.seenBounds(of: box, turn: $0, canvas: canvas) }
                .reduce(CGRect.null) { $0.union($1) }
            guard !seen.isNull else { break }
            var settled = true
            let mid = box.midX
            let reach = max((mid - seen.minX) / max(1, mid - inside.minX), (seen.maxX - mid) / max(1, inside.maxX - mid))
            if reach > 1.001 {
                let k = 1 / reach
                box = CGRect(x: (mid - box.width * k / 2).rounded(), y: box.minY,
                             width: (box.width * k).rounded(), height: (box.height * k).rounded())
                settled = false
            }
            if seen.minY < floor {
                box.origin.y = (box.minY + floor - seen.minY + 1).rounded()
                settled = false
            }
            // Settled, its bottom stays in the frame: what was framed at the
            // focus's bottom was cut off for the whole beat (round 16 of the
            // reel-cost eval, 2026-12-08). The push at the end still runs it
            // past the edge.
            if let rest = Self.seenBounds(of: box, turn: sample.poses[1], canvas: canvas), rest.maxY > h,
               rest.maxY - box.minY > 1 {
                let k = max(0.5, (h - 1 - box.minY) / (rest.maxY - box.minY))
                box = CGRect(x: (box.midX - box.width * k / 2).rounded(), y: box.minY,
                             width: (box.width * k).rounded(.down), height: (box.height * k).rounded(.down))
                settled = false
            }
            if settled { break }
        }
        return ShotLayout(side: .close, box: box, crop: crop, textOrigin: CGPoint(x: textX, y: top),
                          textWidth: textWidth, textAlignment: "left", headlineSize: headlineSize, lineSize: lineSize,
                          lineTop: top + headlineHeight + gap, depth: sample.depth,
                          cornerRadius: max(8, (min(box.width, box.height) * 0.022).rounded()))
    }

    /// Frame points a screenshot's own point is shown at, settled, below
    /// which its small type reads as noise. A whole web page given as the
    /// focus stood at about 0.8 and every blind judge of the reel-cost eval
    /// called its screens "tiny and unreadable" (2026-12-08, round 15).
    /// A screenshot is taken as a retina capture (two pixels a point), so a
    /// plain one is never narrowed more than it was.
    public static let readableScale: Double = 1.0
    /// What a narrowed focus is shown at: a little over the floor.
    public static let narrowedScale: Double = 1.15
    /// A focus is never narrowed past half its width and height.
    public static let narrowestShare: CGFloat = 0.5

    /// Frame points per screenshot point the screen is shown at, settled.
    public var shownScale: Double {
        guard crop.width > 0 else { return 1 }
        return Double(box.width) / Double(crop.width / 2)
    }

    /// The shape a strip is grown to beside its words.
    public static let sideStripAspect: CGFloat = 1.6

    /// A strip asked to stand beside its words (left or right) is grown
    /// taller about its middle, inside the screenshot, to `sideStripAspect`:
    /// a focus of 0.585 by 0.33 of a wide capture reads moderate as
    /// fractions but is 3.5 times wider than tall, and stood a thin strip in
    /// a void that every judge of round 17 called "tiny" (2026-12-08). Nil
    /// for any other focus or side.
    public static func grownStrip(pictureSize: CGSize, focus: CGRect?, side: ShotSide) -> CGRect? {
        guard side == .left || side == .right, let focus = focus?.standardized, focus.height > 0,
              focus.width / focus.height > wideAspect else { return nil }
        let height = min(pictureSize.height, (focus.width / sideStripAspect).rounded(.down))
        guard height > focus.height + 1 else { return nil }
        let y = min(max(0, focus.midY - height / 2), pictureSize.height - height)
        return CGRect(x: focus.minX, y: y, width: focus.width, height: height)
    }

    /// The focus to frame instead when the one asked for would stand too
    /// small to read: the same shape, narrowed about the presses (or the
    /// upper middle, where a page's subject usually is) until its type
    /// reads, never past half, and always keeping every press inside. Nil
    /// when the focus reads as it is.
    public static func readableFocus(canvas: CGSize, pictureSize: CGSize, focus: CGRect?, side: ShotSide,
                                     headline: String?, line: String?, lit: Bool, clicks: [CGPoint]) -> CGRect? {
        let asked = plan(canvas: canvas, pictureSize: pictureSize, focus: focus, side: side,
                         headline: headline, line: line, lit: lit)
        let scale = asked.shownScale
        guard scale < readableScale, scale > 0 else { return nil }
        let crop = asked.crop
        let inside = clicks.filter { crop.insetBy(dx: -1, dy: -1).contains($0) }
        var share = max(narrowestShare, CGFloat(scale / narrowedScale))
        // Every press stays in view, with a little room round it.
        if let first = inside.first {
            let span = inside.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
            share = max(share, (span.width + crop.width * 0.08) / crop.width, (span.height + crop.height * 0.08) / crop.height)
        }
        guard share < 0.97 else { return nil }
        let size = CGSize(width: (crop.width * share).rounded(.down), height: (crop.height * share).rounded(.down))
        // Rows read from their left: it keeps the focus's left edge, and its
        // top, as far as the presses allow (narrowed about a press in its
        // middle, a list of commits lost the start of every message, round
        // 18). With no press, the upper middle down the page.
        var x = crop.minX, y = crop.minY + crop.height * 0.4 - size.height / 2
        if let first = inside.first {
            let span = inside.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
            let margin = CGSize(width: crop.width * 0.04, height: crop.height * 0.04)
            x = max(crop.minX, span.maxX + margin.width - size.width)
            y = max(crop.minY, span.maxY + margin.height - size.height)
        }
        x = min(max(crop.minX, x), crop.maxX - size.width)
        y = min(max(crop.minY, y), crop.maxY - size.height)
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    /// The three turns the screen passes through: arriving, settled, and
    /// pushed in at the end.
    var poses: [LayerTurn3D] {
        [LayerTurn3D(rotationX: tip.from, rotationY: swing.from, depth: depth + Self.arriveFrom),
         LayerTurn3D(rotationX: tip.settle, rotationY: swing.settle, depth: depth),
         LayerTurn3D(rotationX: tip.end, rotationY: swing.end, depth: depth + Self.pushBy)]
    }

    /// Where a box turned about its middle lands, seen by the standard camera.
    static func seenBounds(of box: CGRect, turn: LayerTurn3D, canvas: CGSize) -> CGRect? {
        let projection = Projection3D(camera: nil, canvas: canvas)
        let affine = turn.affine(pivot: CGPoint(x: box.midX, y: box.midY))
        let corners = [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY),
                       CGPoint(x: box.minX, y: box.maxY), CGPoint(x: box.maxX, y: box.maxY)]
            .compactMap { projection.project(affine.apply(Point3D(x: Double($0.x), y: Double($0.y), z: 0))) }
        guard corners.count == 4 else { return nil }
        return corners.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
    }

    /// About how tall words set at `size` stand when wrapped at `width`: a
    /// guess from their length, since the face is only measured in the app.
    static func height(of words: String?, size: CGFloat, width: CGFloat, leading: CGFloat) -> CGFloat {
        guard let words, !words.isEmpty else { return 0 }
        var lines = 0
        for part in words.split(separator: "\n", omittingEmptySubsequences: false) {
            let across = CGFloat(max(1, part.count)) * size * 0.56
            lines += max(1, Int((across / max(1, width)).rounded(.up)))
        }
        return (CGFloat(min(lines, 6)) * size * leading).rounded()
    }

    /// When each press lands: the ones given, else spread through the beat
    /// once the screen has settled, at least half a second apart.
    public static func clickTimes(_ clicks: [AgentShotClick], atMS start: Int, lengthMS: Int) -> [Int] {
        guard !clicks.isEmpty else { return [] }
        let first = start + min(lengthMS / 2, settleMS(lengthMS: lengthMS) + 300)
        let last = start + max(lengthMS - 700, lengthMS / 2)
        let step = clicks.count > 1 ? max(500, (last - first) / (clicks.count - 1)) : 0
        return clicks.enumerated().map { index, click in click.atMS ?? first + index * step }
    }
}

extension PhotonzDocument {

    /// How many shots this video already has: the side of the next one
    /// takes turns from there.
    public var shotCount: Int {
        allLayers.filter { $0.name.hasPrefix("Shot ") && $0.supportsContentCrop }.count
    }

    /// Frames a picture already on a video as a shot (`AgentShot`): its crop,
    /// box, corners, its turn and depth keyed so it arrives and settles, and
    /// answers the calls left for the words, the light and the pointer.
    /// Nothing changes where it is refused.
    public mutating func agentFrameShot(_ call: AgentShot, picture id: UUID)
        -> Result<(framed: AgentShotFramed, followUps: [AgentShotFollowUp]), AgentToolError> {
        func fail(_ words: String) -> Result<(framed: AgentShotFramed, followUps: [AgentShotFollowUp]), AgentToolError> {
            .failure(AgentToolError("add_shot: \(words)"))
        }
        guard hasTime else { return fail("a shot plays in time, so it goes on a video (new_video).") }
        guard call.lengthMS >= 500 else { return fail("a shot lasts at least 0.5 s.") }
        guard let layer = layer(id: id), case .image(let ref) = layer.content else {
            return fail("the screenshot did not land as a picture.")
        }
        let pixels = ref.pixelSize
        var call = call
        if call.fractions {
            if let box = call.focus {
                call.focus = CGRect(x: box.minX * pixels.width, y: box.minY * pixels.height,
                                    width: box.width * pixels.width, height: box.height * pixels.height)
            }
            call.clicks = call.clicks.map { AgentShotClick(x: $0.x * pixels.width, y: $0.y * pixels.height, atMS: $0.atMS) }
            call.fractions = false
        }
        if let focus = call.focus {
            let whole = CGRect(origin: .zero, size: pixels)
            guard focus.width >= 8, focus.height >= 8, focus.standardized.intersects(whole) else {
                return fail("focus is a box inside the screenshot, in its pixels (it is \(Int(pixels.width)) by \(Int(pixels.height))).")
            }
        }
        for click in call.clicks where click.x < 0 || click.y < 0 || click.x > pixels.width || click.y > pixels.height {
            return fail("a click at \(Int(click.x)), \(Int(click.y)) is outside the screenshot (\(Int(pixels.width)) by \(Int(pixels.height))).")
        }
        let number = shotCount + (layer.name.hasPrefix("Shot ") ? 0 : 1)
        let side = call.side ?? ShotLayout.usualSide(number: number, crop: call.focus ?? CGRect(origin: .zero, size: pixels),
                                                     canvas: canvasSize)
        // A strip beside its words is grown taller, and a focus too wide to
        // read is narrowed about its presses.
        let asked = call.focus
        if let grown = ShotLayout.grownStrip(pictureSize: pixels, focus: call.focus, side: side) {
            call.focus = grown
        }
        if let readable = ShotLayout.readableFocus(canvas: canvasSize, pictureSize: pixels, focus: call.focus, side: side,
                                                   headline: call.headline, line: call.line, lit: call.lit,
                                                   clicks: call.clicks.map { CGPoint(x: $0.x, y: $0.y) }) {
            call.focus = readable
        }
        let plan = ShotLayout.plan(canvas: canvasSize, pictureSize: pixels, focus: call.focus, side: side,
                                   headline: call.headline, line: call.line, lit: call.lit)
        var narrowed: String?
        if call.focus != asked, let focus = call.focus {
            let share = Int((focus.width / (asked?.width ?? pixels.width) * 100).rounded())
            narrowed = share < 100
                ? "The focus was narrowed to \(share)% of its width about its clicks, so the screen's type reads; give a smaller focus to choose the part yourself."
                : "The focus, a strip, was grown taller to stand beside its words; side center shows a strip as it is."
        }
        let start = call.atMS, end = call.atMS + call.lengthMS
        let settle = start + ShotLayout.settleMS(lengthMS: call.lengthMS)
        let words = [call.headline, call.line].compactMap { $0 }.first { !$0.isEmpty }
        let name = "Shot \(number)" + (words.map { ": " + $0.replacingOccurrences(of: "\n", with: " ") } ?? "")

        var changed = self
        changed.updateLayer(id: id) { edited in
            edited.name = name
            edited.crop = plan.crop
            edited.frame = plan.box
            edited.style.cornerRadius = plan.cornerRadius
            if !call.lit {
                edited.style.shadows = [ShadowStyle(radius: 48, offset: CGSize(width: 0, height: 28),
                                                    colorHex: "#000000", opacity: 0.45)]
            }
            edited.turn3D = LayerTurn3D(rotationX: plan.tip.from, rotationY: plan.swing.from,
                                        depth: plan.depth + ShotLayout.arriveFrom)
        }
        let id8 = id.uuidString
        let keyed: [(MotionProperty, [AgentKey])] = [
            (.rotationY, [AgentKey(atMS: start, value: .number(plan.swing.from), curve: .easeOutExpo),
                          AgentKey(atMS: settle, value: .number(plan.swing.settle), curve: .easeInOut),
                          AgentKey(atMS: end, value: .number(plan.swing.end))]),
            (.rotationX, [AgentKey(atMS: start, value: .number(plan.tip.from), curve: .easeOutExpo),
                          AgentKey(atMS: settle, value: .number(plan.tip.settle), curve: .easeInOut),
                          AgentKey(atMS: end, value: .number(plan.tip.end))]),
            (.depth, [AgentKey(atMS: start, value: .number(plan.depth + ShotLayout.arriveFrom), curve: .easeOutExpo),
                      AgentKey(atMS: settle, value: .number(plan.depth), curve: .easeInOut),
                      AgentKey(atMS: end, value: .number(plan.depth + ShotLayout.pushBy))]),
        ]
        for (property, keys) in keyed {
            if case .failure(let refused) = changed.agentSetKeys(AgentSetKeys(layer: id8, property: property, keys: keys)) {
                return fail(refused.message.replacingOccurrences(of: "set_keys: ", with: ""))
            }
        }

        // Where each press lands: the spot in the screenshot, on the box,
        // turned and pushed as the keys have it then, seen by the camera, and
        // handed to a pointer that stands just in front of the screen.
        let times = ShotLayout.clickTimes(call.clicks, atMS: start, lengthMS: call.lengthMS)
        let projection = changed.projection
        let pointerDepth = plan.depth + ShotLayout.pushBy + 6
        var landed: [AgentShotFramed.Click] = []
        for (click, ms) in zip(call.clicks, times) {
            // The layer as the keys have it at that moment, read the way the
            // renderer reads it, so the press follows the curve it is drawn on.
            guard let posed = changed.drawn(atTimeMS: ms).layers.first(where: { $0.id == id }) else { continue }
            let box = posed.frame.standardized
            let onBox = CGPoint(x: box.minX + (click.x - plan.crop.minX) / plan.crop.width * box.width,
                                y: box.minY + (click.y - plan.crop.minY) / plan.crop.height * box.height)
            let point = Point3D(x: Double(onBox.x), y: Double(onBox.y), z: 0)
            guard let seen = projection.project(posed.spaceAffine()?.apply(point) ?? point) else { continue }
            // The pointer's own depth is seen bigger too: give it the spot
            // that lands there once the camera has seen it.
            let pointerScale = projection.eyeDistance.isFinite
                ? projection.eyeDistance / (projection.eyeDistance - pointerDepth) : 1
            let c = projection.centre
            landed.append(AgentShotFramed.Click(seconds: Double(ms) / 1000,
                                                x: Double(c.x) + (Double(seen.x) - Double(c.x)) / pointerScale,
                                                y: Double(c.y) + (Double(seen.y) - Double(c.y)) / pointerScale))
        }

        var followUps: [AgentShotFollowUp] = []
        let ink = call.textColorHex ?? "#FFFFFF"
        // Light words get a firm dark shadow; dark ones keep their own look.
        let firm = AgentShot.lightInk(ink) ? AgentShotFollowUp.firmShadow : nil
        if let headline = call.headline, !headline.isEmpty {
            followUps.append(AgentShotFollowUp(tool: "add_text", arguments: .object([
                "text": .string(headline), "x": .number(Double(plan.textOrigin.x)), "y": .number(Double(plan.textOrigin.y)),
                "width": .number(Double(plan.textWidth)), "alignment": .string(plan.textAlignment),
                "fontSize": .number(Double(plan.headlineSize)), "weight": .string("heavy"),
                "tracking": .number(-0.02), "lineHeight": .number(0.95), "color": .string(ink), "shadow": .bool(true),
                "seconds": .number(Double(start) / 1000), "lengthSeconds": .number(Double(call.lengthMS) / 1000),
                "reveal": .object(["style": .string("maskReveal"), "unit": .string("word")]),
                "name": .string("Shot \(number) headline"),
            ]), shadow: firm))
        }
        if let line = call.line, !line.isEmpty {
            let hasHeadline = !(call.headline ?? "").isEmpty
            followUps.append(AgentShotFollowUp(tool: "add_text", arguments: .object([
                "text": .string(line), "x": .number(Double(plan.textOrigin.x)), "y": .number(Double(plan.lineTop)),
                "width": .number(Double(plan.textWidth)), "alignment": .string(plan.textAlignment),
                "fontSize": .number(Double(plan.lineSize)), "weight": .string("regular"),
                "color": .string(ink), "shadow": .bool(true),
                "seconds": .number(Double(start) / 1000), "lengthSeconds": .number(Double(call.lengthMS) / 1000),
                "reveal": .object(["style": .string("riseAndFade"), "unit": .string("line")]),
                "name": .string("Shot \(number) line"),
            ]), gapBelowHeadline: hasHeadline ? Double((plan.headlineSize * 0.35).rounded()) : nil, shadow: firm))
        }
        if call.lit, light == nil {
            followUps.append(AgentShotFollowUp(tool: "set_light", arguments: .object([
                "on": .bool(true), "angle": .number(128), "altitude": .number(50), "softness": .number(0.5),
                "strength": .number(0.85), "shadowColor": .string("#05060F"), "haze": .number(0.2),
                "bounce": .number(0.3),
            ])))
        }
        if !landed.isEmpty {
            let pointer: [String: AgentJSON] = [
                "clicks": .array(landed.map { .object(["seconds": .number($0.seconds), "x": .number($0.x), "y": .number($0.y)]) }),
            ]
            // Each beat's pointer is its own: it flies in, presses and is
            // gone a moment after its last release. One pointer shared by
            // every beat sat on its last press until the next beat's, over
            // the very words the beat showed off (every judge of round 16 of
            // the reel-cost eval, 2026-12-08: "keep the cursor off the status
            // text").
            followUps.append(AgentShotFollowUp(tool: "add_pointer", arguments: .object(pointer)))
        }
        self = changed
        return .success((AgentShotFramed(picture: id8, name: name, side: side.rawValue, box: plan.box,
                                         fromSeconds: Double(start) / 1000, toSeconds: Double(end) / 1000,
                                         clicks: landed,
                                         sharpZoom: (plan.sharpZoom(canvas: canvasSize) * 100).rounded() / 100,
                                         narrowed: narrowed), followUps))
    }
}

extension AgentTools {

    static let shotTools: [AgentTool] = [
        AgentTool(
            name: "add_shot",
            description: "One beat of a demo or sizzle reel from a screenshot, in one call: the part of it that matters (focus) stands on a lit set, turned toward the frame's middle, and settles as the beat plays; the headline and line are set big beside it; the pointer presses each click, given in the screenshot's own pixels. Shots take turns right, left and close. Ordinary layers and keys. One undo step.",
            inputSchema: schema([
                "document": ["type": "string", "description": "The video's id from list_documents, such as d2. Left out: the one you last made or opened, else the one in front."],
                "path": ["type": "string", "description": "The screenshot: an absolute path to a PNG, JPEG or HEIC."],
                "historyIndex": ["type": "integer", "minimum": 0, "description": "Or the screenshot by its place in list_history."],
                "seconds": ["type": "number", "minimum": 0, "description": "When the beat starts, on the video's clock."],
                "lengthSeconds": ["type": "number", "minimum": .number(0.5), "description": "How long the beat lasts."],
                "focus": ["type": "object", "description": "The part of the screenshot the beat is about, in its own pixels (a panel, a dialog, a sidebar). The whole screenshot when left out; a full-screen capture reads far better cropped to one feature.",
                          "properties": ["x": ["type": "number"], "y": ["type": "number"],
                                         "width": ["type": "number"], "height": ["type": "number"]],
                          "required": ["x", "y", "width", "height"], "additionalProperties": false],
                "side": ["type": "string", "enum": .array(ShotSide.allCases.map { .string($0.rawValue) }),
                         "description": "Where the screen stands; the words take the other side (above it for center; at the top left for close, where the screen stands big and runs off the bottom). Left out, shots take turns right, left and close, and a wide focus stands in the center."],
                "headline": ["type": "string", "description": "Four words or so, set big and heavy. Leave out for a beat with no words."],
                "line": ["type": "string", "description": "One short line under the headline."],
                "clicks": ["type": "array", "description": "Presses the pointer makes, each a spot in the screenshot's own pixels, with seconds on the video's clock or left out to spread them through the beat.",
                           "items": ["type": "object", "properties": ["x": ["type": "number"], "y": ["type": "number"],
                                                                      "seconds": ["type": "number", "minimum": 0]],
                                     "required": ["x", "y"], "additionalProperties": false]],
                "lit": ["type": "boolean", "description": "false: no scene light, a soft drop shadow instead. The first lit shot switches the light on."],
                "textColor": ["type": "string", "description": "#RRGGBB for the words. White when left out, for a dark backdrop."],
                "units": ["type": "string", "enum": ["pixels", "fraction"],
                          "description": "fraction: focus and clicks are fractions of the screenshot's width and height, 0 to 1, so its real size does not matter. pixels when left out."],
            ], required: ["seconds", "lengthSeconds"])),
    ]

    static let shotToolNames: Set<String> = Set(shotTools.map(\.name))

    static func shotRequest(_ name: String, _ args: [String: AgentJSON],
                            document: String?) -> Result<AgentRequest, AgentToolError> {
        func fail(_ words: String) -> Result<AgentRequest, AgentToolError> { .failure(AgentToolError("\(name): \(words)")) }
        let source: AgentClipSource
        switch (args["path"]?.stringValue, args["historyIndex"]?.intValue) {
        case (let path?, nil): source = .path(path)
        case (nil, let index?): source = .history(index: index)
        case (nil, nil): return fail("give the screenshot's path or its historyIndex.")
        default: return fail("give a path or a historyIndex, not both.")
        }
        guard let seconds = args["seconds"]?.doubleValue, seconds >= 0 else { return fail("say when it starts, in seconds.") }
        guard let length = args["lengthSeconds"]?.doubleValue, length >= 0.5 else {
            return fail("lengthSeconds is how long the beat lasts, 0.5 or more.")
        }
        var focus: CGRect?
        if let box = args["focus"] {
            guard let x = box["x"]?.doubleValue, let y = box["y"]?.doubleValue,
                  let w = box["width"]?.doubleValue, let h = box["height"]?.doubleValue, w > 0, h > 0 else {
                return fail("focus is x, y, width and height in the screenshot's pixels.")
            }
            focus = CGRect(x: x, y: y, width: w, height: h)
        }
        var side: ShotSide?
        if let word = args["side"]?.stringValue {
            guard let named = ShotSide(rawValue: word) else { return fail("side is left, right, center or close.") }
            side = named
        }
        let fractions: Bool
        switch args["units"]?.stringValue {
        case nil, "pixels": fractions = false
        case "fraction": fractions = true
        default: return fail("units is pixels or fraction.")
        }
        if fractions, let box = focus, box.minX < 0 || box.minY < 0 || box.maxX > 1.0001 || box.maxY > 1.0001 {
            return fail("with units fraction, focus is x, y, width and height from 0 to 1.")
        }
        var clicks: [AgentShotClick] = []
        for item in args["clicks"]?.arrayValue ?? [] {
            guard let x = item["x"]?.doubleValue, let y = item["y"]?.doubleValue else {
                return fail("each click is an x and y in the screenshot's pixels.")
            }
            let at = item["seconds"]?.doubleValue
            if let at, at < seconds || at > seconds + length {
                return fail("a click at \(at) s is outside the beat (\(seconds) to \(seconds + length) s).")
            }
            clicks.append(AgentShotClick(x: x, y: y, atMS: at.map { Int(($0 * 1000).rounded()) }))
        }
        return .success(.addShot(document: document, call: AgentShot(
            source: source, atMS: Int((seconds * 1000).rounded()), lengthMS: Int((length * 1000).rounded()),
            focus: focus, side: side, headline: args["headline"]?.stringValue, line: args["line"]?.stringValue,
            clicks: clicks, lit: args["lit"]?.boolValue ?? true, textColorHex: args["textColor"]?.stringValue,
            fractions: fractions)))
    }
}
