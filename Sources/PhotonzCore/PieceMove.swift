import CoreGraphics
import Foundation

// Pieces lifted from an app move like real things (task
// `pieces-lifted-from-an-app-move-like-real-things`).
//
// A launch film shows a feature by moving the app's own pieces the way real
// objects move: cards dealt from a deck, a drawer sliding out, a window
// swinging open on a hinge, tiles flipping down, keys pressed, a cell rising
// into a bar, a name flying into a text box, a menu springing out of the
// control that opened it. Every one of them here is a NAMED move a person or
// an agent gives a piece in one step, with a start and a length.
//
// There is no second motion model. A move is a record on the layer, the way a
// pointer's clicks are (`PointerRig.swift`), and what it does is written as
// ordinary keys on the 2.5D values the layer already has (position, scale,
// rotation, opacity, Rotation X and Y about a hinge, Depth;
// `Space3D.swift`), so it shows on the strip, a person can pick its keys and
// ease them, and the canvas, playback and the export draw it with nothing new.
//
// **The landing rule.** A piece that lands on a surface decelerates into it
// and never passes below it: every move that ends ON something comes in on a
// curve with no overshoot, and no key it writes puts any corner of the piece
// behind the depth it rests at. A piece that sorts a few points behind the
// surface it lands on blinks out for those frames, which is what the user
// caught in the reference reel. Overshoot (Ease out back) is only for moves
// UP off a surface: a lift, a bar rising, a menu growing. A hinge or a flip
// turns about the edge that keeps the rest of the piece in front: the free
// edge always swings TOWARD the viewer, never through the surface.

/// One of the named moves.
public enum PieceMoveKind: String, CaseIterable, Codable, Hashable, Sendable {
    /// Dealt from a stack to its place: it arcs in from the deck tipped back
    /// and turned a little, and lies down where it belongs.
    case deal
    /// Slides out from behind its panel, from one side, and settles flat.
    case drawer
    /// Swings open on one edge like a door.
    case hinge
    /// Tiles down about an edge, falling forward onto its place.
    case flip
    /// A key goes down and comes back up.
    case press
    /// A cell rises off its surface into a bar.
    case extrude
    /// Arcs up through depth and lands in a target spot.
    case flyTo = "fly-to"
    /// A menu grows out of the control that opened it.
    case springOpen = "spring-open"
    /// Lifts toward the viewer off its surface, the way a card clicked does,
    /// and (with a hold) settles back down.
    case lift

    /// What the inspector and the menus call it.
    public var title: String {
        switch self {
        case .deal: "Deal"
        case .drawer: "Drawer"
        case .hinge: "Hinge"
        case .flip: "Flip"
        case .press: "Press"
        case .extrude: "Extrude"
        case .flyTo: "Fly To"
        case .springOpen: "Spring Open"
        case .lift: "Lift"
        }
    }

    /// Whether the piece ends this move where it started it at rest, having
    /// come IN to it (deal, drawer, hinge, flip, spring open): its keys lead
    /// up to the layer as it sits.
    public var arrives: Bool {
        switch self {
        case .deal, .drawer, .hinge, .flip, .springOpen: true
        case .press, .extrude, .flyTo, .lift: false
        }
    }

    /// Whether the move turns about an edge, so an edge means something.
    public var usesEdge: Bool {
        switch self {
        case .drawer, .hinge, .flip, .springOpen: true
        default: false
        }
    }

    /// The edge it takes when none is given.
    public var standardEdge: PieceEdge {
        switch self {
        case .drawer: .right
        case .hinge: .left
        default: .top
        }
    }

    /// How long it lasts when no length is given, in beats of the music (or
    /// at 120 beats a minute where there is none).
    public var standardBeats: Double {
        switch self {
        case .press: 1
        case .lift, .extrude, .springOpen: 1
        case .hinge, .flip, .deal: 1.5
        case .drawer, .flyTo: 2
        }
    }
}

/// An edge of a piece's box.
public enum PieceEdge: String, CaseIterable, Codable, Hashable, Sendable {
    case left, right, top, bottom

    public var title: String { rawValue.capitalized }

    /// The edge as a place on the box, as a fraction of it: a hinge.
    public var hinge: CGPoint {
        switch self {
        case .left: CGPoint(x: 0, y: 0.5)
        case .right: CGPoint(x: 1, y: 0.5)
        case .top: CGPoint(x: 0.5, y: 0)
        case .bottom: CGPoint(x: 0.5, y: 1)
        }
    }

    /// The edge across from this one.
    public var opposite: PieceEdge {
        switch self {
        case .left: .right
        case .right: .left
        case .top: .bottom
        case .bottom: .top
        }
    }

    /// Whether a turn about this edge is a swing about the upright (Rotation
    /// Y) rather than a tip about the sideways axis (Rotation X).
    var swings: Bool { self == .left || self == .right }

    /// The angle that turns a piece hinged on this edge so its FREE edge
    /// comes toward the viewer, `degrees` of it. Rotation Y positive takes the
    /// right edge away, Rotation X positive takes the top edge away
    /// (`LayerTurn3D`), so the sign is whichever sends the far edge forward.
    func towardViewer(_ degrees: Double) -> Double {
        switch self {
        case .left: -degrees   // the right edge swings forward
        case .right: degrees   // the left edge swings forward
        case .top: degrees     // the bottom tips forward
        case .bottom: -degrees // the top tips forward
        }
    }
}

/// A named move given to a piece, kept on the layer it moves.
public struct PieceMove: Hashable, Codable, Sendable {
    public var kind: PieceMoveKind
    /// When it starts, on the video's clock.
    public var startMS: Int
    /// How long it takes.
    public var lengthMS: Int
    /// The edge it turns about or comes out of; the kind's own when nil.
    public var edge: PieceEdge?
    /// Deal: where the deck is, the point the piece's middle leaves from, in
    /// canvas points. Below the middle of the frame when nil.
    public var from: CGPoint?
    /// Fly to: where its top-left lands, in canvas points.
    public var to: CGPoint?
    /// Fly to: the depth it lands at. Where it rests when nil.
    public var toDepth: Double?
    /// How far it lifts or rises, in points: a lift's height, a bar's, a
    /// press's travel, a fly's arc. The kind's own when nil.
    public var height: Double?
    /// Lift: how long it stays up before it settles back down. Nil stays up.
    public var holdMS: Int?

    public init(kind: PieceMoveKind, startMS: Int, lengthMS: Int, edge: PieceEdge? = nil,
                from: CGPoint? = nil, to: CGPoint? = nil, toDepth: Double? = nil,
                height: Double? = nil, holdMS: Int? = nil) {
        self.kind = kind
        self.startMS = startMS
        self.lengthMS = lengthMS
        self.edge = edge
        self.from = from
        self.to = to
        self.toDepth = toDepth
        self.height = height
        self.holdMS = holdMS
    }

    /// The edge it uses.
    public var resolvedEdge: PieceEdge { edge ?? kind.standardEdge }

    /// When its last key lands: a held lift comes back down after its hold.
    public var endMS: Int {
        if kind == .lift, let holdMS { return startMS + lengthMS + holdMS + settleMS }
        return startMS + lengthMS
    }

    /// How long a held lift takes to settle back down: a little slower than
    /// it went up, the way the reference's cards land.
    var settleMS: Int { Int((Double(lengthMS) * 1.6).rounded()) }

    /// The height it uses.
    public var resolvedHeight: Double {
        if let height { return height }
        switch kind {
        case .lift: return 110
        case .extrude: return 120
        case .press: return 12
        case .flyTo: return 380
        case .deal: return 320
        case .drawer: return 220
        case .flip: return 120
        case .hinge, .springOpen: return 0
        }
    }
}

extension PieceMove {
    /// The glow a press lights, brought in switched off-looking (nothing
    /// showing) on a piece that has none: a clear blue halo.
    public static let pressGlow = GlowEffect(radius: 14, size: 8, opacity: 0)
}

/// How a piece sits when it is not moving: where its keys lead to or from.
public struct PieceRest: Hashable, Sendable {
    public var frame: CGRect
    public var depth: Double
    public var rotation: Double
    public var opacity: Double

    public init(frame: CGRect, depth: Double = 0, rotation: Double = 0, opacity: Double = 100) {
        self.frame = frame
        self.depth = depth
        self.rotation = rotation
        self.opacity = opacity
    }
}

/// The keys a move writes on one value.
public struct PieceMoveTrack: Hashable, Sendable {
    public struct Key: Hashable, Sendable {
        public var atMS: Int
        public var value: MotionValue
        /// The run leaving this key.
        public var curve: EasingCurve
    }

    public var property: MotionProperty
    public var keys: [Key]
    /// The edge it turns about in space, for Rotation X and Y.
    public var hinge: CGPoint?
}

extension PieceMove {

    /// The keys this move writes, worked out from how the piece sits.
    /// `canvas` is the frame's size, for a deck below it.
    public func tracks(rest: PieceRest, canvas: CGSize) -> [PieceMoveTrack] {
        let length = max(lengthMS, 1)
        func at(_ share: Double) -> Int { startMS + Int((Double(length) * share).rounded()) }
        func key(_ share: Double, _ value: MotionValue, _ curve: EasingCurve = .linear) -> PieceMoveTrack.Key {
            PieceMoveTrack.Key(atMS: at(share), value: value, curve: curve)
        }
        func number(_ value: Double) -> MotionValue { .number(value) }
        let box = rest.frame.standardized
        let origin = box.origin
        let edge = resolvedEdge
        let height = resolvedHeight
        // A landing: decelerates into its place and never passes it.
        let land = EasingCurve.easeOutQuint
        // Up off a surface: free to overshoot.
        let rise = EasingCurve.easeOutBack
        // Fades in over the first share of the move, so it never pops.
        func fadeIn(_ share: Double) -> PieceMoveTrack {
            PieceMoveTrack(property: .opacity, keys: [key(0, number(0)), key(share, number(rest.opacity))])
        }
        func turn(_ degrees: Double, curve: EasingCurve = land) -> PieceMoveTrack {
            PieceMoveTrack(property: edge.swings ? .rotationY : .rotationX,
                           keys: [key(0, number(edge.towardViewer(degrees)), curve), key(1, number(0))],
                           hinge: edge.hinge)
        }

        switch kind {
        case .deal:
            // The deck: the point the piece's middle leaves from.
            let deck = from ?? CGPoint(x: canvas.width / 2, y: canvas.height + box.height * 0.3)
            let start = CGPoint(x: deck.x - box.width / 2, y: deck.y - box.height / 2)
            // Through depth on a rising arc that comes down onto its place:
            // high off the deck, then lying down, never below where it rests.
            return [
                PieceMoveTrack(property: .position, keys: [key(0, .point(start), land), key(1, .point(origin))]),
                PieceMoveTrack(property: .depth, keys: [
                    key(0, number(rest.depth + height), .easeOut),
                    key(0.45, number(rest.depth + height * 0.54), land),
                    key(1, number(rest.depth)),
                ]),
                // Tipped back about its top edge, so the bottom is toward the
                // viewer and nothing of it goes behind its place.
                PieceMoveTrack(property: .rotationX, keys: [key(0, number(48), land), key(1, number(0))],
                               hinge: PieceEdge.top.hinge),
                PieceMoveTrack(property: .rotation, keys: [key(0, number(rest.rotation - 10), land),
                                                           key(1, number(rest.rotation))]),
                fadeIn(0.2),
            ]
        case .drawer:
            // Out from the side it is kept on, by most of its own size,
            // leading edge first, settling flat.
            let travel: CGPoint = switch edge {
            case .left: CGPoint(x: -box.width * 0.9, y: 0)
            case .right: CGPoint(x: box.width * 0.9, y: 0)
            case .top: CGPoint(x: 0, y: -box.height * 0.9)
            case .bottom: CGPoint(x: 0, y: box.height * 0.9)
            }
            let start = CGPoint(x: origin.x + travel.x, y: origin.y + travel.y)
            // Turned about its LEADING edge (the one facing where it goes) so
            // the trailing edge is the one toward the viewer.
            let leading = edge.opposite
            return [
                PieceMoveTrack(property: .position, keys: [key(0, .point(start), land), key(1, .point(origin))]),
                PieceMoveTrack(property: .depth, keys: [key(0, number(rest.depth + height), land),
                                                        key(1, number(rest.depth))]),
                PieceMoveTrack(property: leading.swings ? .rotationY : .rotationX,
                               keys: [key(0, number(leading.towardViewer(25)), land), key(1, number(0))],
                               hinge: leading.hinge),
                fadeIn(0.15),
            ]
        case .hinge:
            return [turn(85), fadeIn(0.1)]
        case .flip:
            return [
                turn(85),
                PieceMoveTrack(property: .depth, keys: [key(0, number(rest.depth + height), land),
                                                        key(1, number(rest.depth))]),
                fadeIn(0.33),
            ]
        case .press:
            // Down fast, back up a little slower. It never goes below the
            // surface it sits on: a key at rest on its dialog only squashes.
            let travel = min(height, max(rest.depth, 0))
            return [
                PieceMoveTrack(property: .depth, keys: [key(0, number(rest.depth), .easeIn),
                                                        key(0.2, number(rest.depth - travel), land),
                                                        key(1, number(rest.depth))]),
                PieceMoveTrack(property: .scale, keys: [key(0, number(100), .easeIn), key(0.2, number(94), land),
                                                        key(1, number(100))]),
                // It lights as it goes down, the way a key played on the beat
                // does in the reference: 12 points of travel alone does not
                // read at the size a dialog is filmed (`PieceMove.pressGlow`).
                PieceMoveTrack(property: .glowOpacity, keys: [key(0, number(0), .easeIn), key(0.2, number(90), .easeOut),
                                                              key(1, number(0))]),
            ]
        case .extrude:
            return [PieceMoveTrack(property: .depth, keys: [key(0, number(rest.depth), rise),
                                                            key(1, number(rest.depth + height))])]
        case .flyTo:
            let target = to ?? origin
            let landing = toDepth ?? rest.depth
            let peak = max(rest.depth, landing) + height
            return [
                PieceMoveTrack(property: .position, keys: [key(0, .point(origin), .easeInOut), key(1, .point(target))]),
                PieceMoveTrack(property: .depth, keys: [key(0, number(rest.depth), .easeOut),
                                                        key(0.5, number(peak), .easeInOut),
                                                        key(1, number(landing))]),
                PieceMoveTrack(property: .scale, keys: [key(0, number(100), .easeOut), key(0.5, number(125), .easeInOut),
                                                        key(1, number(100))]),
            ]
        case .springOpen:
            // Grows out of its edge: the edge stays put while the rest grows,
            // because position and scale run on the same curve.
            let small = 30.0
            let shrink = (1 - small / 100)
            let start: CGPoint = switch edge {
            case .left: CGPoint(x: origin.x - box.width * shrink / 2, y: origin.y)
            case .right: CGPoint(x: origin.x + box.width * shrink / 2, y: origin.y)
            case .top: CGPoint(x: origin.x, y: origin.y - box.height * shrink / 2)
            case .bottom: CGPoint(x: origin.x, y: origin.y + box.height * shrink / 2)
            }
            return [
                PieceMoveTrack(property: .scale, keys: [key(0, number(small), rise), key(1, number(100))]),
                PieceMoveTrack(property: .position, keys: [key(0, .point(start), rise), key(1, .point(origin))]),
                turn(28),
                fadeIn(0.15),
            ]
        case .lift:
            var depth = [key(0, number(rest.depth), rise), key(1, number(rest.depth + height))]
            var scale = [key(0, number(100), rise), key(1, number(107))]
            if let holdMS {
                let down = startMS + length + max(holdMS, 0)
                depth[1].curve = .linear
                scale[1].curve = .linear
                depth.append(PieceMoveTrack.Key(atMS: down, value: number(rest.depth + height), curve: land))
                depth.append(PieceMoveTrack.Key(atMS: down + settleMS, value: number(rest.depth), curve: .linear))
                scale.append(PieceMoveTrack.Key(atMS: down, value: number(107), curve: land))
                scale.append(PieceMoveTrack.Key(atMS: down + settleMS, value: number(100), curve: .linear))
            }
            return [PieceMoveTrack(property: .depth, keys: depth), PieceMoveTrack(property: .scale, keys: scale)]
        }
    }

    /// Where a pointer presses to start this move: the middle of the piece
    /// as it sits when the move begins.
    public func clickPoint(rest: PieceRest) -> CGPoint {
        CGPoint(x: rest.frame.midX, y: rest.frame.midY)
    }
}

// MARK: - The music's beats

extension MusicGrid {

    /// The beat or half beat nearest `ms`, on the video's clock: where a
    /// move or a click dropped at the playhead lands. Nil where no beat is
    /// heard.
    public func nearestHalfBeat(toMS ms: Int) -> Int? {
        guard !beats.isEmpty else { return nil }
        var places: [Int] = []
        places.reserveCapacity(beats.count * 2)
        for (index, beat) in beats.enumerated() {
            places.append(beat.ms)
            if index + 1 < beats.count { places.append((beat.ms + beats[index + 1].ms) / 2) }
        }
        return places.min { abs($0 - ms) < abs($1 - ms) }
    }

    /// The moment `count` beats after `ms`, counted along the beats as heard
    /// (a fraction is that share of the beat it falls in). Past the last beat
    /// it carries on at the music's tempo.
    public func ms(afterBeats count: Double, from ms: Int) -> Int {
        let beatMS = 60_000 / max(bpm, 1)
        guard let first = beats.first, beats.count > 1 else { return ms + Int((count * beatMS).rounded()) }
        // Where `ms` falls, as a beat count from the first beat.
        func place(of moment: Int) -> Double {
            if moment <= first.ms { return Double(moment - first.ms) / beatMS }
            for index in 0..<(beats.count - 1) where moment < beats[index + 1].ms {
                let gap = Double(beats[index + 1].ms - beats[index].ms)
                return Double(index) + Double(moment - beats[index].ms) / max(gap, 1)
            }
            return Double(beats.count - 1) + Double(moment - beats[beats.count - 1].ms) / beatMS
        }
        let target = place(of: ms) + count
        if target <= 0 { return first.ms + Int((target * beatMS).rounded()) }
        let whole = Int(target.rounded(.down))
        if whole >= beats.count - 1 {
            return beats[beats.count - 1].ms + Int(((target - Double(beats.count - 1)) * beatMS).rounded())
        }
        let gap = Double(beats[whole + 1].ms - beats[whole].ms)
        return beats[whole].ms + Int(((target - Double(whole)) * gap).rounded())
    }
}
