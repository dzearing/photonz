import CoreGraphics
import Foundation

/// How the colours of words filled with a ramp keep moving while the words are
/// up: on and on, once and then still, or speeding up and slowing down
/// (task `gradient-word-s-colours-keep-flowing-for-as-long`).
///
/// The user, 2026-11-28, on the Gradient Word title: "I keep seeing the colors
/// animate and then stop ... probably need to make this default to
/// continuously animate, with some knobs". So a ramp that flows wraps round:
/// it is laid down forward, backward and forward again, a mirror of itself, so
/// sliding it any distance never shows an end and a full turn lands exactly
/// where it started (`TextContent.rampSpan`). What moves it is an ordinary
/// motion on the gradient position (`motion(startingAtMS:)`), on the words'
/// own clock, so it runs as long as the words are up however long that is.
public struct TextColorFlow: Hashable, Codable, Sendable {

    /// What the colours do over time.
    public enum Behaviour: String, CaseIterable, Codable, Sendable {
        /// On and on, at one steady pace, until the words leave.
        case flow
        /// Once through as the words land, then still: the wash the Gradient
        /// Word title had before.
        case settle
        /// On and on, speeding up and slowing down on a slow beat.
        case pulse

        public var title: String {
            switch self {
            case .flow: "Flow"
            case .settle: "Settle"
            case .pulse: "Pulse"
            }
        }
    }

    /// Which way the colours travel through the words.
    public enum Direction: String, CaseIterable, Codable, Sendable {
        case leftToRight
        case rightToLeft
        case backAndForth

        public var title: String {
            switch self {
            case .leftToRight: "Left to Right"
            case .rightToLeft: "Right to Left"
            case .backAndForth: "Back and Forth"
            }
        }
    }

    public var behaviour: Behaviour
    public var direction: Direction
    /// How fast, 1 to 100: the panel's Speed slider, in percent.
    public var speed: Double

    public init(_ behaviour: Behaviour = .flow, direction: Direction = .leftToRight,
                speed: Double = TextColorFlow.defaultSpeed) {
        self.behaviour = behaviour
        self.direction = direction
        self.speed = Self.clampedSpeed(speed)
    }

    /// The Speed slider's ends.
    public static let speedRange: ClosedRange<Double> = 1...100
    /// Where Speed starts: a slow drift, about nine seconds for the colours
    /// to go once out through the ramp and home, the pace of the Apple
    /// Intelligence title's shimmer rather than a strobe.
    public static let defaultSpeed: Double = 40
    /// What a title or an agent gets without saying: flowing, left to right,
    /// at the default speed.
    public static let standard = TextColorFlow()

    /// The longest and shortest one turn of the colours takes, at Speed 0 and
    /// 100. Between them speed is felt evenly: each step of the slider
    /// shortens a turn by the same share.
    public static let slowestCycleMS = 30_000.0
    public static let fastestCycleMS = 1_500.0

    public static func clampedSpeed(_ speed: Double) -> Double {
        guard speed.isFinite else { return defaultSpeed }
        return min(max(speed, speedRange.lowerBound), speedRange.upperBound)
    }

    /// How long the colours take to go once out through the ramp and back to
    /// where they started, at this speed.
    public var cycleMS: Int {
        let share = Self.clampedSpeed(speed) / 100
        let ms = Self.slowestCycleMS * pow(Self.fastestCycleMS / Self.slowestCycleMS, share)
        return max(1, Int(ms.rounded()))
    }

    /// How long Settle's one wash takes: about a sixth of a turn, which at
    /// the default speed is the 1.6 seconds the wash always took.
    public var settleMS: Int { max(400, Int((Double(cycleMS) * 0.18).rounded())) }

    // MARK: The motion that moves it

    /// The motion on the gradient position that plays this flow, its first
    /// moment at `start` on the words' own clock.
    ///
    /// A position runs nought to 100 through one turn of the wrapped ramp, and
    /// 100 is the same picture as nought, so a motion that goes round for ever
    /// (`MotionRepeat.forever`) has no seam. Going up slides the ramp left,
    /// so the colours travel right to left; left to right counts down.
    public func motion(startingAtMS start: Int) -> LayerMotion {
        let start = max(0, start)
        let (from, to): (Double, Double) = direction == .rightToLeft ? (0, 100) : (100, 0)
        let base = LayerMotion.keyed(.gradientShift, atMS: start, value: .number(from))
        switch (behaviour, direction) {
        case (.settle, .backAndForth):
            // Out through the ramp and home again, once, easing at the turn.
            var made = base.rebuilt(from: [
                MotionStop(atMS: start, value: .number(0), curve: .easeInOutSine),
                MotionStop(atMS: start + settleMS / 2, value: .number(100), curve: .easeInOutSine),
                MotionStop(atMS: start + settleMS, value: .number(0)),
            ])
            made.repeats = .once
            return made
        case (.settle, _):
            var made = base.rebuilt(from: [MotionStop(atMS: start, value: .number(from), curve: .easeOut),
                                           MotionStop(atMS: start + settleMS, value: .number(to))])
            made.repeats = .once
            return made
        case (_, .backAndForth):
            // A whole turn out and a whole turn back, turning round softly; a
            // pulse leans harder into each end.
            let curve: EasingCurve = behaviour == .pulse ? .easeInOut : .easeInOutSine
            var made = base.rebuilt(from: [
                MotionStop(atMS: start, value: .number(0), curve: curve),
                MotionStop(atMS: start + cycleMS, value: .number(100), curve: curve),
                MotionStop(atMS: start + cycleMS * 2, value: .number(0)),
            ])
            made.repeats = .forever
            return made
        case (.flow, _):
            var made = base.rebuilt(from: [MotionStop(atMS: start, value: .number(from), curve: .linear),
                                           MotionStop(atMS: start + cycleMS, value: .number(to))])
            made.repeats = .forever
            return made
        case (.pulse, _):
            // Two halves of a turn: slow to fast, then fast to slow. Each is a
            // curve whose slope leaves at the pace the last one arrived at,
            // so the colours never stop and never jolt, only breathe.
            var made = base.rebuilt(from: [
                MotionStop(atMS: start, value: .number(from), curve: Self.pulseRising),
                MotionStop(atMS: start + cycleMS / 2, value: .number((from + to) / 2), curve: Self.pulseFalling),
                MotionStop(atMS: start + cycleMS, value: .number(to)),
            ])
            made.repeats = .forever
            return made
        }
    }

    /// How much slower than its average the pulse gets at its slowest, and
    /// faster at its fastest: a quarter of the pace up to seven quarters.
    public static let pulseSlowest = 0.25
    public static let pulseFastest = 1.75

    /// A half turn from the slowest pace to the fastest. With its handles a
    /// third of the way along in time, a cubic leaves at three times its first
    /// height and arrives at three times its last drop.
    static let pulseRising = EasingCurve.custom(x1: 1.0 / 3, y1: pulseSlowest / 3,
                                                x2: 2.0 / 3, y2: 1 - pulseFastest / 3)
    /// The other half, from the fastest pace back to the slowest.
    static let pulseFalling = EasingCurve.custom(x1: 1.0 / 3, y1: pulseFastest / 3,
                                                 x2: 2.0 / 3, y2: 1 - pulseSlowest / 3)
}

// MARK: - Laying a wrapped ramp down

extension TextContent {

    /// Whether these words' ramp can flow: a straight ramp running across
    /// the line (left to right or right to left), which is the way a flow
    /// slides it.
    public var rampCanFlow: Bool {
        guard let ramp = fillPaint, ramp.kind == .linear else { return false }
        let across = abs(sin(ramp.angle * .pi / 180))
        return across > 0.999
    }

    /// Whether the ramp is laid down wrapped round and slid as a flow.
    public var rampFlows: Bool { colorFlow != nil && rampCanFlow }

    /// The box a line's ramp is drawn across and the ramp drawn there.
    ///
    /// Words that do not flow get `fillBox(forLine:)` and their own ramp.
    /// Words that flow get their ramp laid three times, forward, backward and
    /// forward, `fillLength` times the line's width each, slid two widths
    /// for every whole turn of the gradient position: so position nought and
    /// position 100 draw the same picture, and no position shows an end.
    public func rampSpan(forLine line: CGRect, ramp: Paint) -> (box: CGRect, paint: Paint) {
        guard rampFlows, line.width > 0 else { return (fillBox(forLine: line), ramp) }
        let tile = line.width * CGFloat(max(0.25, fillLength ?? 1))
        let phase = CGFloat(Self.turn(fillShift ?? 0))
        let box = CGRect(x: line.minX - 2 * tile * phase, y: line.minY, width: 3 * tile, height: line.height)
        return (box, Self.mirroredThrice(ramp))
    }

    /// A position as a share of one turn, nought up to but not including one.
    static func turn(_ shift: Double) -> Double {
        guard shift.isFinite else { return 0 }
        let wrapped = shift - shift.rounded(.down)
        return wrapped
    }

    /// `ramp` forward, backward and forward again across one ramp's length.
    static func mirroredThrice(_ ramp: Paint) -> Paint {
        let stops = ramp.orderedStops
        var laid: [GradientStop] = []
        for tile in 0..<3 {
            let run = tile == 1 ? stops.reversed().map { GradientStop(hex: $0.hex, position: 1 - $0.position) } : stops
            for stop in run {
                laid.append(GradientStop(hex: stop.hex, position: (Double(tile) + stop.position) / 3))
            }
        }
        var paint = ramp
        paint.stops = laid
        return paint
    }
}

// MARK: - Turning it on

extension PhotonzDocument {

    /// Make the colours of `layerID`'s words flow as `flow` says, or hold
    /// still at their resting position with nil. Whatever was keyed on the
    /// gradient position is replaced: the flow is the whole of how it moves.
    /// False for anything that is not words with a ramp across the line, or
    /// where nothing would change.
    @discardableResult
    public mutating func setTextColorFlow(_ flow: TextColorFlow?, layerID: UUID) -> Bool {
        guard let layer = layer(id: layerID), case .text(var text) = layer.content, text.rampCanFlow
        else { return false }
        let start = motionClockStartMS(layerID: layerID)
        let keyed = (layer.motions ?? []).filter { $0.property == .gradientShift }
        var motions = (layer.motions ?? []).filter { $0.property != .gradientShift }
        if let flow {
            let made = flow.motion(startingAtMS: start)
            // The same flow again is no change, though a fresh motion has a
            // fresh id.
            if text.colorFlow == flow, keyed.count == 1, let was = keyed.first, was.isOn,
               was.repeats == made.repeats, was.keyframes == made.keyframes { return false }
            motions.append(made)
            text.colorFlow = flow
            // A wrapped ramp starts at its first colour on the first letter.
            text.fillShift = 0
        } else {
            text.colorFlow = nil
        }
        guard text != layer.text || motions != (layer.motions ?? []) else { return false }
        updateLayer(id: layerID) { edited in
            edited.content = .text(text)
            edited.motions = motions.isEmpty ? nil : motions
        }
        return true
    }

    /// Change one thing about how `layerID`'s colours flow and keep the rest:
    /// what a knob on the panel or an agent's partial ask does. Words that do
    /// not flow yet start from the standard flow.
    @discardableResult
    public mutating func editTextColorFlow(layerID: UUID, _ change: (inout TextColorFlow) -> Void) -> Bool {
        guard let text = layer(id: layerID)?.text, text.rampCanFlow else { return false }
        var flow = text.colorFlow ?? .standard
        change(&flow)
        flow.speed = TextColorFlow.clampedSpeed(flow.speed)
        return setTextColorFlow(flow, layerID: layerID)
    }
}

// MARK: - What an agent asks for

/// How an agent asks for words' colours to flow, on add_text and set_layer:
/// any of the three knobs, the rest kept (or the standard flow's where the
/// words did not flow yet), or `removes` to hold them still.
public struct AgentColorFlow: Hashable, Sendable {
    public var behaviour: TextColorFlow.Behaviour?
    public var direction: TextColorFlow.Direction?
    public var speed: Double?
    public var removes = false

    public init(behaviour: TextColorFlow.Behaviour? = nil, direction: TextColorFlow.Direction? = nil,
                speed: Double? = nil, removes: Bool = false) {
        self.behaviour = behaviour
        self.direction = direction
        self.speed = speed
        self.removes = removes
    }

    /// The flow this asks for on words flowing as `existing`, nil for still.
    public func resolved(existing: TextColorFlow?) -> TextColorFlow? {
        guard !removes else { return nil }
        var flow = existing ?? .standard
        if let behaviour { flow.behaviour = behaviour }
        if let direction { flow.direction = direction }
        if let speed { flow.speed = TextColorFlow.clampedSpeed(speed) }
        return flow
    }

    /// What a call is told when its words have no ramp across them to flow.
    public static let needsARamp = "colorFlow moves the colours of words filled with a gradient running across them; give gradient too."
}

extension PhotonzDocument {

    /// Give `layerID`'s words the flow an agent asked for. False where they
    /// have no ramp across them to flow, or nothing changed.
    @discardableResult
    public mutating func applyAgentColorFlow(_ ask: AgentColorFlow, layerID: UUID) -> Bool {
        guard let text = layer(id: layerID)?.text, text.rampCanFlow else { return false }
        return setTextColorFlow(ask.resolved(existing: text.colorFlow), layerID: layerID)
    }
}

extension Layer {

    /// Fresh words, not yet in a document, flowing as `flow` from the first
    /// moment of their own clock. False where they have no ramp across them.
    @discardableResult
    public mutating func flowColors(_ flow: TextColorFlow?) -> Bool {
        guard case .text(var text) = content, text.rampCanFlow else { return false }
        text.colorFlow = flow
        if flow != nil { text.fillShift = 0 }
        content = .text(text)
        var kept = (motions ?? []).filter { $0.property != .gradientShift }
        if let flow { kept.append(flow.motion(startingAtMS: 0)) }
        motions = kept.isEmpty ? nil : kept
        return true
    }
}
