import CoreGraphics
import Foundation

// MARK: - A pointer for product shots
//
// The launch films the user pointed at on 2026-12-01 (Microsoft Designer's,
// `queue/audits/2026-12-01-product-shots-study.md`) show "arrows clicking large
// buttons": a pointer about a tenth of the frame tall, a glass arrow with a
// lit gradient body, that flies in turning in space, settles, leans into the
// button as it presses and sends a ring out from the spot. A real screen
// recording's cursor is a few points tall and does none of that.
//
// This is that pointer as an ordinary layer: a filled path with a gradient,
// an edge light and two shadows, moved by ordinary keys a person can see on
// the timeline, pick and change. What makes it a pointer is the record on the
// layer (`Layer.pointer`): its look, its size and the clicks it makes, each a
// moment and the spot its tip presses. Every key the pointer owns is worked
// out again from that record whenever it changes, so adding a click is one
// gesture rather than a dozen keys.
//
// The ring at each click is drawn the way a recording's click effect is
// (`ClickEffect.swift`): on the drawn document only, so the document holds no
// layer per click and the timeline keeps one row for the pointer.

/// How a pointer looks.
public enum PointerLook: String, Codable, CaseIterable, Hashable, Sendable {
    /// Glass: a lit blue to violet body with a bright edge, the look of the
    /// product films.
    case glass
    /// The Mac's own: white with a dark edge.
    case white
    /// Black with a white edge.
    case black

    public var title: String {
        switch self {
        case .glass: "Glass"
        case .white: "White"
        case .black: "Black"
        }
    }

    /// The body: a ramp from the lit top to the shaded bottom.
    var fill: Paint {
        switch self {
        case .glass:
            Paint(hex: "#8C7CFF", kind: .linear,
                  stops: [GradientStop(hex: "#A9BEFFF5", position: 0),
                          GradientStop(hex: "#6F74FFF2", position: 0.5),
                          GradientStop(hex: "#8A38F0F5", position: 1)],
                  angle: 160)
        case .white:
            Paint(hex: "#FFFFFF", kind: .linear,
                  stops: [GradientStop(hex: "#FFFFFF", position: 0),
                          GradientStop(hex: "#E6E8EE", position: 1)],
                  angle: 160)
        case .black:
            Paint(hex: "#141416", kind: .linear,
                  stops: [GradientStop(hex: "#3A3A40", position: 0),
                          GradientStop(hex: "#0B0B0C", position: 1)],
                  angle: 160)
        }
    }

    /// The edge: a fine line round the body, as a share of the height.
    var edgeHex: String {
        switch self {
        case .glass: "#FFFFFF"
        case .white: "#1C1C1E"
        case .black: "#FFFFFF"
        }
    }

    var edgeShare: CGFloat {
        switch self {
        case .glass: 0.018
        case .white, .black: 0.045
        }
    }

    /// The light caught inside the edge: what makes glass read as glass.
    var innerLightOpacity: Double? {
        switch self {
        case .glass: 0.35
        case .white, .black: nil
        }
    }

    /// The tint of its shadow: glass throws a coloured one.
    var shadowHex: String {
        switch self {
        case .glass: "#3B1C8F"
        case .white, .black: "#000000"
        }
    }

    /// The ring a click sends out.
    var ringHex: String {
        switch self {
        case .glass: "#9A7BFF"
        case .white: "#FFFFFF"
        case .black: "#1C1C1E"
        }
    }
}

/// One place the pointer passes over on its way to a click: it gets there at
/// `atMS` and hovers `holdMS` before it moves on (task
/// `a-click-is-a-performance-the-pointer-dances-and`).
public struct PointerRigStop: Codable, Hashable, Sendable {
    public var point: CGPoint
    public var atMS: Int
    public var holdMS: Int

    public init(point: CGPoint, atMS: Int, holdMS: Int) {
        self.point = point
        self.atMS = atMS
        self.holdMS = max(0, holdMS)
    }
}

/// One click: when the button goes down, on the document's clock, and the
/// spot the tip presses, in canvas points.
public struct PointerRigClick: Codable, Hashable, Sendable {
    public var atMS: Int
    public var point: CGPoint
    /// A choreographed way in: the places it hovers over first, in time
    /// order. Nil is the plain glide from the last spot. A click with a way in
    /// also overshoots the spot a little and settles back onto it.
    public var via: [PointerRigStop]?
    /// When it sets off toward this click, where that was chosen. Nil is as
    /// late as its travel allows.
    public var departMS: Int?

    public init(atMS: Int, point: CGPoint, via: [PointerRigStop]? = nil, departMS: Int? = nil) {
        self.atMS = atMS
        self.point = point
        self.via = via.map { $0.sorted { $0.atMS < $1.atMS } }
        self.departMS = departMS
    }

    /// Whether this click comes in by a choreographed way.
    public var isChoreographed: Bool { !(via ?? []).isEmpty }
}

/// What makes a layer a pointer: its look, its size and its clicks.
public struct PointerRig: Codable, Hashable, Sendable {
    public var look: PointerLook
    /// Tip to base, in canvas points.
    public var height: Double
    /// In time order.
    public var clicks: [PointerRigClick]
    /// Where it flies in from, in canvas points (its tip). Nil is below and to
    /// the right of the first click, a few of its own heights away.
    public var enterFrom: CGPoint?
    /// Whether each click sends a ring out. Nil is yes.
    public var ripple: Bool?

    public init(look: PointerLook = .glass, height: Double, clicks: [PointerRigClick],
                enterFrom: CGPoint? = nil, ripple: Bool? = nil) {
        self.look = look
        self.height = height
        self.clicks = clicks.sorted { $0.atMS < $1.atMS }
        self.enterFrom = enterFrom
        self.ripple = ripple
    }

    public var drawsRipple: Bool { ripple ?? true }

    // MARK: Numbers

    /// A new pointer's height, as a share of the frame's height: the films'
    /// pointer is about 110 px tall in a 1080 frame.
    public static let heightShare: Double = 0.10
    public static let smallestHeight: Double = 12
    /// How close two clicks may be: a press and a release and a move between.
    public static let closestClicksMS = 450
    /// How long before the press it has arrived and settled.
    public static let settleMS = 140
    /// The press going down, and coming back up with a little overshoot.
    public static let pressDownMS = 90
    public static let releaseMS = 280
    /// How small it is at the bottom of the press.
    public static let pressScale: Double = 0.82
    /// How far it leans into the press, top edge away, about its tip. 22
    /// with no turn in the picture's plane read as no lean at all on the glass
    /// pane reel (the user, 2026-12-04): the Designer pointer visibly swings
    /// round about its tip as it presses, about twenty degrees.
    public static let pressLean: Double = 30
    /// And how far it swings round about its tip in the picture's plane as it
    /// presses, clockwise: the lean a person sees.
    public static let pressTurn: Double = 18
    /// How far it banks toward the way it is going while it travels, in the
    /// picture's plane, at its quickest: the dance.
    public static let travelTurn: Double = 16
    /// How far past the spot a choreographed way in overshoots, as a share of
    /// the pointer's height, and how long before arriving it is there.
    public static let overshootShare: Double = 0.3
    public static let overshootMS = 110
    /// How it is turned as it sets off: swung and tipped, about its tip.
    public static let enterSwing: Double = 38
    public static let enterTip: Double = -18
    public static let moveSwing: Double = 22
    public static let moveTip: Double = -10
    /// Its shadow's distance at rest and pressed, as shares of its height.
    public static let shadowRestShare: Double = 0.17
    public static let shadowPressedShare: Double = 0.04
    /// The fade at each end, and how long it stays after its last release.
    public static let fadeMS = 180
    public static let holdAfterMS = 650
    /// The ring.
    public static let ringMS = 520

    /// How long a move of `distance` points takes: quick for a hop, never a
    /// crawl across the frame.
    public static func travelMS(distance: Double, height: Double) -> Int {
        let hops = distance / max(height, 1)
        return Int(min(820, max(360, 300 + hops * 70)).rounded())
    }

    // MARK: The shape

    /// The arrow's outline at `height`, tip first, in its own box from the
    /// top-left: the Mac pointer's head, a broad dart with a notch at the
    /// back, its axis leaning a little right of straight down.
    public static func outline(height: Double) -> [CGPoint] {
        let lean = 24.0 * .pi / 180
        let half = 23.0 * .pi / 180
        // Along the axis (down and to the right) and across it.
        let along = CGPoint(x: sin(lean), y: cos(lean))
        let across = CGPoint(x: cos(lean), y: -sin(lean))
        func at(_ a: Double, _ b: Double) -> CGPoint {
            CGPoint(x: along.x * a + across.x * b, y: along.y * a + across.y * b)
        }
        let side = 1.0
        let raw = [at(0, 0),
                   at(side * cos(half), -side * sin(half)),
                   at(0.70, 0),
                   at(side * cos(half), side * sin(half))]
        let minX = raw.map(\.x).min() ?? 0
        let minY = raw.map(\.y).min() ?? 0
        let maxY = raw.map(\.y).max() ?? 1
        let grown = height / max(maxY - minY, 0.001)
        return raw.map { CGPoint(x: ($0.x - minX) * grown, y: ($0.y - minY) * grown) }
    }

    /// Where the tip is in the arrow's own box.
    public static func tipInBox(height: Double) -> CGPoint {
        outline(height: height).first ?? .zero
    }

    /// The size of the arrow's box.
    public static func boxSize(height: Double) -> CGSize {
        let points = outline(height: height)
        return CGSize(width: points.map(\.x).max() ?? 0, height: points.map(\.y).max() ?? 0)
    }

    /// The tip as a fraction of the box, which is what it turns about.
    public static func tipUnit(height: Double) -> CGPoint {
        let tip = tipInBox(height: height)
        let box = boxSize(height: height)
        return CGPoint(x: box.width > 0 ? tip.x / box.width : 0, y: box.height > 0 ? tip.y / box.height : 0)
    }

    /// The pointer's layer, unplaced in time, with its tip at `tip`.
    func layer(id: UUID = UUID(), tip: CGPoint, name: String = "Pointer") -> Layer {
        let h = height
        let points = Self.outline(height: h)
        let rounding: [CGFloat] = [0.03, 0.07, 0.10, 0.07].map { CGFloat(h) * $0 }
        let anchors = zip(points, rounding).map { PathAnchor(point: $0, cornerRadius: $1) }
        let content = PathContent(anchors: anchors, isClosed: true, paint: Paint(hex: look.edgeHex),
                                  strokeWidth: 0, fill: look.fill)
        let inBox = Self.tipInBox(height: h)
        var layer = PathBuilder.layer(content, at: CGPoint(x: tip.x - inBox.x, y: tip.y - inBox.y), name: name)
        layer = Layer(id: id, name: name, content: layer.content, frame: layer.frame)
        layer.style.effects = effects
        layer.pointer = self
        return layer
    }

    /// The edge, the light caught inside it, a soft shadow thrown down and to
    /// the right (the light is above and to the left), a tight contact
    /// shadow, and a film shutter's motion blur for the moves.
    var effects: [LayerEffect] {
        let h = CGFloat(height)
        var effects: [LayerEffect] = []
        let rest = Self.shadowOffset(distance: Double(h) * Self.shadowRestShare)
        effects.append(.shadow(ShadowStyle(radius: h * 0.09, offset: rest, colorHex: look.shadowHex,
                                           opacity: look == .glass ? 0.34 : 0.30)))
        effects.append(.shadow(ShadowStyle(radius: h * 0.02, offset: CGSize(width: h * 0.01, height: h * 0.02),
                                           colorHex: look.shadowHex, opacity: 0.22)))
        effects.append(.border(BorderEffect(width: max(1, h * look.edgeShare), colorHex: look.edgeHex,
                                            position: .inside)))
        if let light = look.innerLightOpacity {
            effects.append(.glow(GlowEffect(colorHex: "#FFFFFF", radius: h * 0.05, size: h * 0.02,
                                            opacity: light * 100, kind: .inner)))
        }
        effects.append(.motionBlur(MotionBlurEffect(shutterAngle: 180)))
        return effects
    }

    /// The direction the light throws its shadow: down and a little right.
    static let shadowDirection = CGVector(dx: 0.5, dy: 0.866)

    static func shadowOffset(distance: Double) -> CGSize {
        CGSize(width: shadowDirection.dx * distance, height: shadowDirection.dy * distance)
    }

    // MARK: When it is on screen

    /// The default place it comes from: down and right of the first click.
    func entry(for first: PointerRigClick) -> CGPoint {
        if let enterFrom { return enterFrom }
        return CGPoint(x: first.point.x + height * 2.6, y: first.point.y + height * 3.4)
    }

    /// When it sets off toward click `index`, and when it gets there: its
    /// arrival is `settleMS` before the press, and it sets off no sooner than
    /// the previous release has finished (or the start of the document).
    func leg(_ index: Int) -> (from: CGPoint, startMS: Int, arriveMS: Int) {
        let click = clicks[index]
        let from = index == 0 ? entry(for: click) : clicks[index - 1].point
        let arrive = click.atMS - Self.settleMS
        let earliest = Self.earliestDeparture(after: index == 0 ? nil : clicks[index - 1])
        if let depart = click.departMS { return (from, min(arrive - 120, max(earliest, depart)), arrive) }
        let first = click.via?.first?.point ?? click.point
        let distance = Double(hypot(first.x - from.x, first.y - from.y))
        let wanted = Self.travelMS(distance: distance, height: height)
        let start = max(earliest, min(arrive, click.via?.first?.atMS ?? arrive) - wanted)
        return (from, start, arrive)
    }

    /// The soonest it can set off after `previous` (nil: the start).
    public static func earliestDeparture(after previous: PointerRigClick?) -> Int {
        previous.map { $0.atMS + releaseMS + 40 } ?? 0
    }

    /// The spots its tip passes through on the way to click `index`, with
    /// when it is at each: where it set off, every hover (arriving and
    /// leaving), the overshoot, and the spot. `ease` is how each run arrives.
    func path(_ index: Int) -> [(ms: Int, point: CGPoint, hovering: Bool)] {
        let click = clicks[index]
        let leg = leg(index)
        var out: [(ms: Int, point: CGPoint, hovering: Bool)] = [(leg.startMS, leg.from, true)]
        for stop in click.via ?? [] where stop.atMS > (out.last?.ms ?? 0) + 60 && stop.atMS < leg.arriveMS - 160 {
            out.append((stop.atMS, stop.point, false))
            let leave = min(stop.atMS + stop.holdMS, leg.arriveMS - 200)
            if leave > stop.atMS + 30 { out.append((leave, stop.point, true)) }
        }
        if click.isChoreographed, let last = out.last {
            let dx = click.point.x - last.point.x, dy = click.point.y - last.point.y
            let length = max(hypot(dx, dy), 1)
            let reach = height * Self.overshootShare
            let past = CGPoint(x: click.point.x + dx / length * reach, y: click.point.y + dy / length * reach)
            let at = leg.arriveMS - Self.overshootMS
            if at > last.ms + 80 { out.append((at, past, false)) }
        }
        out.append((leg.arriveMS, click.point, true))
        return out
    }

    /// The stretch of the document it is on screen for.
    public var span: LayerTime? {
        guard let first = clicks.first, let last = clicks.last else { return nil }
        _ = first
        let start = max(0, leg(0).startMS - 60)
        let end = last.atMS + Self.releaseMS + Self.holdAfterMS
        return LayerTime(inMS: start, outMS: end)
    }

    /// Why these clicks cannot be made, or nil.
    public var problem: String? {
        if clicks.isEmpty { return "a pointer needs at least one click." }
        for (a, b) in zip(clicks, clicks.dropFirst()) where b.atMS - a.atMS < Self.closestClicksMS {
            return "two clicks are \(b.atMS - a.atMS) ms apart; clicks need to be at least "
                + "\(Self.closestClicksMS) ms apart for the pointer to press, lift and move."
        }
        if clicks[0].atMS < Self.settleMS + 120 {
            return "the first click is too early for the pointer to arrive: start it at "
                + "\(Double(Self.settleMS + 120) / 1000) s or later."
        }
        return nil
    }

    // MARK: Its keys

    /// Every key the pointer owns, by what it keys, on the document's clock,
    /// for a layer whose tip sits at `tip` when drawn as authored.
    func keys(authoredTip: CGPoint) -> [(MotionProperty, [AgentKey])] {
        guard let span else { return [] }
        let inBox = Self.tipInBox(height: height)
        let box = Self.boxSize(height: height)
        // Pressed, it shrinks about the middle of its box; this much moves the
        // box so the tip stays on the spot.
        let pull = CGPoint(x: (1 - Self.pressScale) * (box.width / 2 - inBox.x),
                           y: (1 - Self.pressScale) * (box.height / 2 - inBox.y))
        func corner(_ tip: CGPoint, pressed: Bool = false) -> MotionValue {
            .point(CGPoint(x: tip.x - inBox.x - (pressed ? pull.x : 0),
                           y: tip.y - inBox.y - (pressed ? pull.y : 0)))
        }
        let travel = EasingCurve.custom(x1: 0.22, y1: 0.9, x2: 0.28, y2: 1)
        let settle = EasingCurve.easeOutBack
        let down = EasingCurve.easeIn

        var position: [AgentKey] = []
        var turn: [AgentKey] = []
        var swing: [AgentKey] = []
        var tip: [AgentKey] = []
        var scale: [AgentKey] = []
        var shadow: [AgentKey] = []
        let rest = height * Self.shadowRestShare
        let pressed = height * Self.shadowPressedShare
        for index in clicks.indices {
            let click = clicks[index]
            let leg = leg(index)
            let first = index == 0
            // The way in: every spot it passes, each run eased the way a hand
            // moves (quick off the mark, slowing in), and as it goes it banks
            // toward where it is going, levelling out as it arrives.
            let way = path(index)
            for (n, spot) in way.enumerated() {
                let last = n == way.count - 1
                let curve: EasingCurve = spot.hovering ? travel : (last ? settle : .easeInOutSine)
                position.append(AgentKey(atMS: spot.ms, value: corner(spot.point), curve: last ? nil : curve))
                turn.append(AgentKey(atMS: spot.ms, value: .number(0), curve: .easeInOutSine))
                guard !last else { continue }
                let next = way[n + 1]
                let dx = Double(next.point.x - spot.point.x), dy = Double(next.point.y - spot.point.y)
                let length = hypot(dx, dy)
                guard length > height * 0.2, next.ms - spot.ms > 120 else { continue }
                let bank = Self.travelTurn * max(-1, min(1, dx / length)) * min(1, length / (height * 2))
                turn.append(AgentKey(atMS: (spot.ms + next.ms) / 2, value: .number(bank), curve: .easeInOutSine))
            }
            position.append(AgentKey(atMS: click.atMS - Self.pressDownMS, value: corner(click.point), curve: down))
            turn.append(AgentKey(atMS: click.atMS - Self.pressDownMS, value: .number(0), curve: down))
            turn.append(AgentKey(atMS: click.atMS, value: .number(Self.pressTurn), curve: settle))
            turn.append(AgentKey(atMS: click.atMS + Self.releaseMS, value: .number(0)))
            position.append(AgentKey(atMS: click.atMS, value: corner(click.point, pressed: true), curve: settle))
            position.append(AgentKey(atMS: click.atMS + Self.releaseMS, value: corner(click.point)))

            swing.append(AgentKey(atMS: leg.startMS, value: .number(first ? Self.enterSwing : Self.moveSwing),
                                  curve: settle))
            swing.append(AgentKey(atMS: leg.arriveMS, value: .number(0)))

            tip.append(AgentKey(atMS: leg.startMS, value: .number(first ? Self.enterTip : Self.moveTip),
                                curve: settle))
            tip.append(AgentKey(atMS: leg.arriveMS, value: .number(0)))
            tip.append(AgentKey(atMS: click.atMS - Self.pressDownMS, value: .number(0), curve: down))
            tip.append(AgentKey(atMS: click.atMS, value: .number(Self.pressLean), curve: settle))
            tip.append(AgentKey(atMS: click.atMS + Self.releaseMS, value: .number(0)))

            scale.append(AgentKey(atMS: click.atMS - Self.pressDownMS, value: .number(100), curve: down))
            scale.append(AgentKey(atMS: click.atMS, value: .number(Self.pressScale * 100), curve: settle))
            scale.append(AgentKey(atMS: click.atMS + Self.releaseMS, value: .number(100)))

            shadow.append(AgentKey(atMS: click.atMS - Self.pressDownMS, value: .number(rest), curve: down))
            shadow.append(AgentKey(atMS: click.atMS, value: .number(pressed), curve: settle))
            shadow.append(AgentKey(atMS: click.atMS + Self.releaseMS, value: .number(rest)))
        }
        let opacity = [AgentKey(atMS: span.inMS, value: .number(0), curve: .easeOut),
                       AgentKey(atMS: span.inMS + Self.fadeMS, value: .number(100)),
                       AgentKey(atMS: span.outMS - Self.fadeMS, value: .number(100), curve: .easeIn),
                       AgentKey(atMS: span.outMS, value: .number(0))]
        _ = authoredTip
        return [(.position, Self.inOrder(position)), (.rotation, Self.inOrder(turn)), (.rotationY, swing),
                (.rotationX, tip), (.scale, scale), (.shadowDistance, shadow), (.opacity, opacity)]
    }

    /// Keys in time order, one per moment: a later key at the same moment
    /// stands in for the earlier one.
    static func inOrder(_ keys: [AgentKey]) -> [AgentKey] {
        var byMoment: [Int: AgentKey] = [:]
        for key in keys { byMoment[key.atMS] = key }
        return byMoment.keys.sorted().compactMap { byMoment[$0] }
    }

    /// The properties a pointer's record writes the keys of.
    public static let ownedProperties: [MotionProperty] = [.position, .rotation, .rotationY, .rotationX, .scale,
                                                          .shadowDistance, .opacity]

    // MARK: The ring

    /// The ring of a click `elapsed` ms after it, or nil outside its time.
    func ring(for click: PointerRigClick, elapsedMS elapsed: Int, id: UUID) -> Layer? {
        guard drawsRipple, elapsed >= 0, elapsed < Self.ringMS else { return nil }
        let t = Double(elapsed) / Double(Self.ringMS)
        let spread = 1 - pow(1 - t, 3)
        let width = CGFloat(height * (0.35 + 1.05 * spread))
        let edge = CGFloat(max(1.5, height * 0.05 * (1 - 0.5 * t)))
        var ring = Layer(id: id, name: "Pointer click",
                         content: .annotation(AnnotationContent(
                            shape: .ellipse, strokeWidth: edge, colorHex: look.ringHex,
                            start: .zero, end: CGPoint(x: width, y: width))),
                         frame: CGRect(x: click.point.x - width / 2, y: click.point.y - width / 2,
                                       width: width, height: width),
                         isLocked: true)
        ring.style.opacity = 0.9 * pow(1 - t, 1.3)
        return ring
    }
}

// MARK: - On a layer

extension Layer {
    /// Whether this layer is a pointer made for product shots.
    public var isPointer: Bool { pointer != nil }

    /// This drawn layer, and the ring of any click playing at `ms` under it.
    func withPointerRingsDrawn(atDocumentTimeMS ms: Int) -> [Layer] {
        guard isVisible, let rig = pointer, rig.drawsRipple, let time, time.contains(ms: ms) else { return [self] }
        var rings: [Layer] = []
        for (index, click) in rig.clicks.enumerated() {
            let id = Self.pointerRingID(of: self.id, index: index)
            guard var ring = rig.ring(for: click, elapsedMS: ms - click.atMS, id: id) else { continue }
            // A pointer stood forward in depth is seen bigger and further out
            // from the middle; its ring stands on the same plane, so it opens
            // where the tip is seen (its lean and turn are the pointer's own).
            if let depth = turn3D?.depth, depth != 0 { ring.turn3D = LayerTurn3D(depth: depth) }
            rings.append(ring)
        }
        return rings + [self]
    }

    /// A ring's id, the same at every moment so a drawn frame is steady.
    static func pointerRingID(of id: UUID, index: Int) -> UUID {
        var bytes = id.uuid
        bytes.15 = bytes.15 &+ UInt8(truncatingIfNeeded: index &+ 1)
        bytes.14 = bytes.14 ^ 0x5A
        return UUID(uuid: bytes)
    }
}

// MARK: - In a document

extension PhotonzDocument {

    /// Whether anything in the document is a pointer, so drawing a moment
    /// knows whether to look for rings.
    var hasPointers: Bool { treeFacts.pointers }

    /// Every pointer in the document, top to bottom of the layers list.
    public var pointerLayers: [Layer] {
        var found: [Layer] = []
        forEachLayer { if $0.isPointer { found.append($0) } }
        return found
    }

    /// A new pointer on a video that makes `clicks`, on a row of its own, and
    /// its id. Refused on a picture and for clicks it cannot make.
    public mutating func addPointer(clicks: [PointerRigClick], look: PointerLook = .glass,
                                    height: Double? = nil, enterFrom: CGPoint? = nil,
                                    name: String = "Pointer") -> Result<UUID, AgentToolError> {
        guard hasTime else {
            return .failure(AgentToolError("a pointer moves in time, so it goes on a video, not a picture."))
        }
        let tall = max(PointerRig.smallestHeight, height ?? Double(canvasSize.height) * PointerRig.heightShare)
        let rig = PointerRig(look: look, height: tall, clicks: clicks, enterFrom: enterFrom)
        if let problem = rig.problem { return .failure(AgentToolError(problem)) }
        guard let first = rig.clicks.first, let span = rig.span else {
            return .failure(AgentToolError("a pointer needs at least one click."))
        }
        let id = UUID()
        var layer = rig.layer(id: id, tip: first.point, name: name)
        layer.time = span
        addLayerDrawn(layer, atTimeMS: span.inMS)
        if let end = durationMS, span.outMS > end { durationMS = span.outMS }
        switch rigPointer(id) {
        case .success: return .success(id)
        case .failure(let error): return .failure(error)
        }
    }

    /// The clicks a recording kept (`PointerTrack.swift`, and any added by
    /// hand), as a pointer's clicks: each at the moment it plays on the
    /// timeline and the spot it lands on the canvas then, inside the clip's
    /// crop and zoom. Hidden clicks, clicks cut out of the clip, clicks off
    /// the picture shown and clicks too soon after the one before are left
    /// out. `recorded` is the record beside the file.
    public func pointerClicks(fromClip id: UUID, recorded: [PointerClick]?) -> [PointerRigClick] {
        guard let clip = layer(id: id), let movie = clip.movie else { return [] }
        var clicks: [PointerRigClick] = []
        for mark in clip.clickMarks(recorded: recorded) where !mark.isHidden && mark.click.button == .left {
            guard let at = clip.timelineMS(ofClickAtSourceMS: mark.click.downMS),
                  at >= PointerRig.settleMS + 120,
                  let drawn = drawn(atTimeMS: at).layer(id: id),
                  let spot = drawn.canvasPoint(ofClickAt: mark.click.point, movie: movie) else { continue }
            if let last = clicks.last, at - last.atMS < PointerRig.closestClicksMS { continue }
            clicks.append(PointerRigClick(atMS: at, point: spot))
        }
        return clicks
    }

    /// A pointer that makes a recording's own clicks, over it.
    public mutating func addPointer(followingClip id: UUID, recorded: [PointerClick]?,
                                    look: PointerLook = .glass) -> Result<UUID, AgentToolError> {
        let clicks = pointerClicks(fromClip: id, recorded: recorded)
        guard !clicks.isEmpty else {
            return .failure(AgentToolError("that clip has no clicks a pointer can make: record one with "
                                           + "Photonz, or add clicks to it by hand."))
        }
        return addPointer(clicks: clicks, look: look)
    }

    /// Adds a click to a pointer, or moves the click it already makes within
    /// `closestClicksMS` of that moment, and works its keys out again.
    public mutating func addPointerClick(_ click: PointerRigClick, to id: UUID) -> Result<Void, AgentToolError> {
        setPointer(id) { rig in
            if let near = rig.clicks.firstIndex(where: { abs($0.atMS - click.atMS) < PointerRig.closestClicksMS }) {
                rig.clicks[near] = click
            } else {
                rig.clicks.append(click)
            }
            rig.clicks.sort { $0.atMS < $1.atMS }
        }
    }

    /// Changes a pointer's record and works its look, its time and its keys
    /// out again. Nothing changes where the result cannot be made.
    public mutating func setPointer(_ id: UUID, _ change: (inout PointerRig) -> Void) -> Result<Void, AgentToolError> {
        guard let layer = layer(id: id), var rig = layer.pointer else {
            return .failure(AgentToolError("that layer is not a pointer."))
        }
        change(&rig)
        rig.height = max(PointerRig.smallestHeight, rig.height)
        rig.clicks.sort { $0.atMS < $1.atMS }
        if let problem = rig.problem { return .failure(AgentToolError(problem)) }
        guard let first = rig.clicks.first, let span = rig.span else {
            return .failure(AgentToolError("a pointer needs at least one click."))
        }
        let before = self
        let fresh = rig.layer(id: id, tip: first.point, name: layer.name)
        updateLayer(id: id) { edited in
            edited.content = fresh.content
            edited.frame = fresh.frame
            edited.style.effects = fresh.style.effects
            edited.pointer = rig
            edited.time = span
        }
        if let end = durationMS, span.outMS > end { durationMS = span.outMS }
        switch rigPointer(id) {
        case .success: return .success(())
        case .failure(let error):
            self = before
            return .failure(error)
        }
    }

    /// Writes every key a pointer owns from its record, replacing the ones
    /// it had: the keys a person sees on its row.
    mutating func rigPointer(_ id: UUID) -> Result<Void, AgentToolError> {
        guard let layer = layer(id: id), let rig = layer.pointer, let first = rig.clicks.first else {
            return .failure(AgentToolError("that layer is not a pointer."))
        }
        let pivot = AgentKeyPivot.unit(PointerRig.tipUnit(height: rig.height))
        for (property, keys) in rig.keys(authoredTip: first.point) {
            let turns = property == .rotationX || property == .rotationY || property == .rotation
            let call = AgentSetKeys(layer: id.uuidString, property: property, keys: keys, replace: true,
                                    pivot: turns ? pivot : nil)
            if case .failure(let error) = agentSetKeys(call) { return .failure(error) }
        }
        return .success(())
    }
}
