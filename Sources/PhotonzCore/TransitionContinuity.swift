import CoreGraphics
import Foundation

// Every transition is one continuous tween (task
// `every-transition-is-one-continuous-tween-nothing`).
//
// The user stepped a reel frame by frame on 2026-12-13 and found the old
// picture vanishing in one frame, the new one's opacity going back and forth,
// brightness flickering, a crop switching on and motion blur cut off instead
// of easing out: "i want to make 100% certain that widths tween, visibility
// tweens, clipping tweens. we don't hope that something is covered up before
// removing it. We tween it out. smooth and graceful, no frame is 'weird'".
//
// This is that rule as numbers. Each piece a transition draws (a shot, a
// title it carries, what fills the space behind) is sampled on its own, frame
// by frame, with everything else hidden (`TransitionContinuitySampler` in
// PhotonzRender), so a piece is judged as if nothing covered it. Here, pure,
// is what counts as a weird frame:
//
// - **A pop**: one frame's step in a property far bigger than the steps
//   either side of it. An eased move is fast in its middle and slow at its
//   ends, and that is not a pop; a step that stands alone is.
// - **A reversal**: opacity that goes back the way it came inside one
//   transition, or brightness or sharpness that changes direction more than
//   once (once is a swell or a smear easing in and out; twice is a flicker).
// - **A clip switching**: an edge of what is seen jumping in one frame, which
//   is a pop of the extent.
// - **A blur snapping off**: sharpness jumping in one frame, a pop of it.

/// One piece of a transition at one frame, measured with everything else
/// hidden. Fractions of the frame throughout.
public struct ContinuitySample: Hashable, Sendable {
    /// How strongly it is drawn: nought to one, read off the document.
    public var opacity: Double
    /// How much of the frame it covers, weighted by how solid it is.
    public var coverage: Double
    /// Where its weight sits.
    public var centre: CGPoint
    /// The box round everything of it that is seen: where a clip shows.
    public var extent: CGRect
    /// The mean light of what is seen of it, nought to one.
    public var brightness: Double
    /// How crisp it is: the mean change in light from one pixel to the next
    /// over what is seen of it. A blur or a smear takes it down. Below nought
    /// where too little of it is solid enough to read (a piece just coming
    /// up), which is never compared.
    public var sharpness: Double
    /// How far it travelled while the shutter was open, as a fraction of the
    /// frame's width: nought unless it is drawn smeared. A move no longer
    /// than its own smear leaves no gap for the eye to see.
    public var smear: Double

    public init(opacity: Double, coverage: Double, centre: CGPoint, extent: CGRect,
                brightness: Double, sharpness: Double, smear: Double = 0) {
        self.smear = smear
        self.opacity = opacity
        self.coverage = coverage
        self.centre = centre
        self.extent = extent
        self.brightness = brightness
        self.sharpness = sharpness
    }

    /// Not drawn at all.
    public static let absent = ContinuitySample(opacity: 0, coverage: 0, centre: .zero, extent: .null,
                                                brightness: 0, sharpness: 0)

    /// Whether anything of it is seen.
    public var isPresent: Bool { coverage > 0 && !extent.isNull }
}

/// One piece through a stretch of frames.
public struct ContinuityPiece: Hashable, Sendable {
    public var name: String
    public var frameMS: [Int]
    public var samples: [ContinuitySample]

    public init(name: String, frameMS: [Int], samples: [ContinuitySample]) {
        self.name = name
        self.frameMS = frameMS
        self.samples = samples
    }
}

/// A frame that is weird.
public struct ContinuityFault: Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable { case pop, reversal }
    public enum Property: String, Hashable, Sendable {
        case opacity, coverage, position, extent, brightness, sharpness
    }

    public var piece: String
    public var kind: Kind
    public var property: Property
    /// Which sample, and its moment.
    public var frame: Int
    public var ms: Int
    public var before: Double
    public var after: Double

    /// In words, for a test's failure, a log or the reel checker.
    public var summary: String {
        let at = String(format: "%.3f s", Double(ms) / 1000)
        let values = String(format: "%.3f to %.3f", before, after)
        switch kind {
        case .pop: return "\(piece): \(property.rawValue) jumps \(values) in one frame at \(at)"
        case .reversal: return "\(piece): \(property.rawValue) turns back (\(values)) at \(at)"
        }
    }
}

public enum TransitionContinuity {

    /// The smallest step in each property that can be a pop, as a fraction of
    /// the frame (or of nought to one): below it nobody sees a jump.
    static let popFloor: [ContinuityFault.Property: Double] = [
        .opacity: 0.08, .coverage: 0.004, .position: 0.02, .extent: 0.02, .brightness: 0.04,
    ]
    static var coverageFloor: Double { popFloor[.coverage] ?? 0.004 }
    /// Whether a sample's crispness can be read: measured at all, on a piece
    /// at least a third up.
    static func readsSharpness(_ s: ContinuitySample) -> Bool { s.sharpness >= 0 && s.opacity >= 0.3 }
    /// Whether a sample's light and crispness mean anything: a piece on at
    /// least a hundredth of the frame, at least a quarter up. Less is a faint
    /// sliver at an edge or the tail of a smear, whose mean light is mostly
    /// its own edge, or a wash so faint its colour is a few levels of 255.
    static func readsLight(_ s: ContinuitySample) -> Bool { s.coverage >= 0.01 && s.opacity >= 0.25 }
    /// How much bigger than the steps beside it a step must be to stand alone.
    static let popRatio = 2.5
    /// A piece covering less than this much of the frame on both sides of a
    /// step is too small for its step to be seen.
    static let seenCoverage = 0.002
    /// How far a value must come back before it counts as turning back.
    static let turnTolerance: [ContinuityFault.Property: Double] = [
        .opacity: 0.03, .brightness: 0.02,
    ]
    /// How many times each may turn inside one transition.
    static let turnsAllowed: [ContinuityFault.Property: Int] = [.opacity: 0, .brightness: 1, .sharpness: 1]

    /// Every weird frame of `piece`, in the order they come.
    public static func faults(in piece: ContinuityPiece) -> [ContinuityFault] {
        let s = piece.samples
        guard s.count >= 2 else { return [] }
        var faults: [ContinuityFault] = []
        let sharpest = s.map(\.sharpness).max() ?? 0

        func ms(_ i: Int) -> Int { i < piece.frameMS.count ? piece.frameMS[i] : i }
        func seen(_ i: Int) -> Bool { max(s[i].coverage, s[i - 1].coverage) >= seenCoverage }

        // Pops, property by property. A step across a frame where the piece is
        // absent counts only for what absence means (no coverage, no opacity).
        func pops(_ property: ContinuityFault.Property, floor: Double, bothPresent: Bool,
                  readable: (ContinuitySample) -> Bool = { _ in true },
                  _ value: (ContinuitySample) -> Double) {
            func step(_ i: Int) -> Double? {
                guard i >= 1, i < s.count else { return nil }
                // Where a piece is, its edges, light and crispness are only
                // read where it is seen on both frames: a piece at a hundredth
                // of its strength is a few faint pixels.
                if bothPresent, !(s[i].isPresent && s[i - 1].isPresent)
                    || min(s[i].coverage, s[i - 1].coverage) < seenCoverage { return nil }
                guard readable(s[i]), readable(s[i - 1]) else { return nil }
                return value(s[i]) - value(s[i - 1])
            }
            func coverageStep(_ i: Int) -> Double {
                guard i >= 1, i < s.count else { return 0 }
                return abs(s[i].coverage - s[i - 1].coverage)
            }
            for i in 1..<s.count where seen(i) {
                guard let d = step(i), abs(d) > floor else { continue }
                // Opacity only jumps visibly as far as the piece is seen: a
                // sliver a clip has nearly closed on leaves at full strength
                // and nobody sees it go.
                // And what is seen of it, opacity times size, has to jump with
                // it: a piece a clip or an edge-on turn has narrowed to
                // nothing leaves at full strength, and nothing jumps.
                if property == .opacity {
                    let seenStep = coverageStep(i)
                    if abs(d) * max(s[i].coverage, s[i - 1].coverage) <= coverageFloor
                        || seenStep <= popRatio * max(coverageStep(i - 1), coverageStep(i + 1)) { continue }
                }
                // An edge of what is seen only counts as a clip switching when
                // what is seen changes with it: a word rising through its own
                // line's mask widens the box at once and adds almost nothing.
                // ...and a soft edge (a shadow coming up) crossing the line
                // the box is drawn at moves an edge without anything jumping:
                // a clip switching takes a bite out of what is seen at once,
                // so what is seen jumps with it.
                if property == .extent {
                    let bite = coverageStep(i)
                    if bite <= coverageFloor || bite <= 2 * max(coverageStep(i - 1), coverageStep(i + 1)) { continue }
                }
                // A change of light while much more (or less) of a piece comes
                // into the frame is a different part of it being seen, not a
                // flicker: light is judged while what is seen holds steady.
                // Crispness too: a picture turning edge on, or more of it
                // coming in, is a different picture of it, not a blur let go.
                if property == .sharpness {
                    let a = s[i - 1].coverage, b = s[i].coverage
                    if max(a, b) > 1.25 * min(a, b) { continue }
                }
                if property == .brightness || property == .position {
                    let a = s[i - 1].coverage, b = s[i].coverage
                    if max(a, b) > 1.5 * min(a, b) { continue }
                }
                // A move its own smear spans is drawn continuous: the streak
                // of one frame reaches the next.
                if property == .position, abs(d) <= max(s[i].smear, s[i - 1].smear) { continue }
                let beside = max(abs(step(i - 1) ?? 0), abs(step(i + 1) ?? 0))
                guard abs(d) > popRatio * beside else { continue }
                faults.append(ContinuityFault(piece: piece.name, kind: .pop, property: property, frame: i,
                                              ms: ms(i), before: value(s[i - 1]), after: value(s[i])))
            }
        }
        pops(.opacity, floor: popFloor[.opacity] ?? 0.08, bothPresent: false, \.opacity)
        pops(.coverage, floor: popFloor[.coverage] ?? 0.004, bothPresent: false, \.coverage)
        let place = popFloor[.position] ?? 0.02, edge = popFloor[.extent] ?? 0.02
        pops(.position, floor: place, bothPresent: true) { Double($0.centre.x) }
        pops(.position, floor: place, bothPresent: true) { Double($0.centre.y) }
        pops(.extent, floor: edge, bothPresent: true) { Double($0.extent.minX) }
        pops(.extent, floor: edge, bothPresent: true) { Double($0.extent.minY) }
        pops(.extent, floor: edge, bothPresent: true) { Double($0.extent.maxX) }
        pops(.extent, floor: edge, bothPresent: true) { Double($0.extent.maxY) }
        pops(.brightness, floor: popFloor[.brightness] ?? 0.04, bothPresent: true, readable: Self.readsLight,
             \.brightness)
        pops(.sharpness, floor: 0.25 * sharpest, bothPresent: true,
             readable: { Self.readsSharpness($0) && Self.readsLight($0) }, \.sharpness)

        // Turns: a value that changes direction, counted with a tolerance so
        // the last bit of noise in a measure never reads as a flicker.
        func turns(_ property: ContinuityFault.Property, tolerance: Double, allowed: Int,
                   readable: (ContinuitySample) -> Bool = { _ in true },
                   _ value: (ContinuitySample) -> Double) {
            var extreme: Double?
            var direction = 0
            var count = 0
            var last: Double?
            for i in s.indices where s[i].isPresent && s[i].coverage >= seenCoverage && readable(s[i]) {
                let v = value(s[i])
                defer { last = v }
                guard let e = extreme else { extreme = v; continue }
                if direction == 0 {
                    if abs(v - e) > tolerance { direction = v > e ? 1 : -1; extreme = v }
                    continue
                }
                if (direction > 0 && v > e) || (direction < 0 && v < e) { extreme = v; continue }
                guard abs(v - e) > tolerance else { continue }
                count += 1
                if count > allowed {
                    faults.append(ContinuityFault(piece: piece.name, kind: .reversal, property: property,
                                                  frame: i, ms: ms(i), before: last ?? e, after: v))
                }
                direction = -direction
                extreme = v
            }
        }
        // A piece that comes and goes inside the stretch (a swell of light,
        // a shade) rises and falls once by design; anything there at either
        // end may only go one way.
        let swells = !(s.first?.isPresent ?? false) && !(s.last?.isPresent ?? false)
        turns(.opacity, tolerance: turnTolerance[.opacity] ?? 0.03,
              allowed: (turnsAllowed[.opacity] ?? 0) + (swells ? 1 : 0), \.opacity)
        turns(.brightness, tolerance: turnTolerance[.brightness] ?? 0.02,
              allowed: turnsAllowed[.brightness] ?? 1, readable: Self.readsLight, \.brightness)
        turns(.sharpness, tolerance: 0.15 * sharpest, allowed: turnsAllowed[.sharpness] ?? 1,
              readable: { Self.readsSharpness($0) && Self.readsLight($0) }, \.sharpness)

        return faults.sorted { ($0.frame, $0.property.rawValue) < ($1.frame, $1.property.rawValue) }
    }

    /// Every weird frame of every piece.
    public static func faults(in pieces: [ContinuityPiece]) -> [ContinuityFault] {
        pieces.flatMap { faults(in: $0) }
    }
}

/// One transition of a document, where it runs: what the continuity check
/// samples.
public struct TransitionStretch: Hashable, Sendable {
    public var kind: ClipTransitionKind
    public var startMS: Int
    public var endMS: Int
    public var cutAtMS: Int
    /// The two shots' names, for words.
    public var outgoing: String
    public var incoming: String
    /// Whether either side is a recording, whose frames have to be read
    /// before it can be drawn.
    public var readsRecordings: Bool

    public init(kind: ClipTransitionKind, startMS: Int, endMS: Int, cutAtMS: Int, outgoing: String,
                incoming: String, readsRecordings: Bool = false) {
        self.readsRecordings = readsRecordings
        self.kind = kind
        self.startMS = startMS
        self.endMS = endMS
        self.cutAtMS = cutAtMS
        self.outgoing = outgoing
        self.incoming = incoming
    }

    /// In words.
    public var summary: String {
        String(format: "%@ from %@ to %@, %.2f to %.2f s", kind.title, outgoing, incoming,
               Double(startMS) / 1000, Double(endMS) / 1000)
    }
}

extension PhotonzDocument {

    /// Every transition the document draws, between two clips or at a cut
    /// inside one, in the order they run.
    public var transitionStretches: [TransitionStretch] {
        var found: [TransitionStretch] = []
        for point in editPointTransitions() {
            guard let drawn = point.drawn, !point.spanMS.isEmpty else { continue }
            let out = layer(id: point.outgoing), into = layer(id: point.incoming)
            found.append(TransitionStretch(kind: drawn.kind, startMS: point.spanMS.lowerBound,
                                           endMS: point.spanMS.upperBound, cutAtMS: point.cut.atMS,
                                           outgoing: out?.name ?? "outgoing", incoming: into?.name ?? "incoming",
                                           readsRecordings: [out, into].contains {
                                               $0?.movie != nil || $0?.merged != nil
                                           }))
        }
        for clip in layers {
            guard let time = clip.time else { continue }
            for cut in clip.clipCuts {
                guard let transition = cut.incoming.transitionIn else { continue }
                let at = time.inMS + cut.atMS
                found.append(TransitionStretch(kind: transition.kind, startMS: at - transition.beforeMS,
                                               endMS: at + transition.holdMS + transition.afterMS, cutAtMS: at,
                                               outgoing: clip.name, incoming: clip.name, readsRecordings: true))
            }
        }
        return found.sorted { $0.startMS < $1.startMS }
    }
}

extension EasingCurve {

    /// The moment, nought to one, at which this curve reaches `value`: the
    /// clock read back off an eased progress. Found by halving, so a curve
    /// that overshoots answers with the first moment it gets there.
    public func time(reaching value: Double) -> Double {
        let target = min(max(value, 0), 1)
        if target <= 0 { return 0 }
        if target >= 1 { return 1 }
        var lo = 0.0, hi = 1.0
        for _ in 0..<40 {
            let mid = (lo + hi) / 2
            if self.value(at: mid) < target { lo = mid } else { hi = mid }
        }
        return (lo + hi) / 2
    }
}
