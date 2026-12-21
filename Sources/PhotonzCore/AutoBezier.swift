import CoreGraphics
import Foundation

// Keys a move passes THROUGH (`KeyEase.autoBezier`, Premiere's Auto Bezier).
//
// Every other ease shapes one stretch on its own: Ease In and Out slows to a
// stop at the key, Linear arrives at one speed and leaves at another. A drift
// keyed once a second with either stops dead or turns a corner at every key,
// and on 2026-12-05 the user saw exactly that on the reel's opening ("move
// left then down then left then down rather than smoothly animating on a
// path"). A key eased Auto Bezier instead passes through at the speed its
// neighbours imply: the slope from the key before it to the key after it, so
// the move keeps going and the path has no corner. The value either side of
// the key is a cubic (Hermite) whose ends have those speeds.
//
// What the speed at a key is, side by side with the key's ease:
//   * Auto Bezier, between two keys: the slope from the one before to the one
//     after, by time. Nought where the key is a peak or a trough (the value
//     turns back there), so it never overshoots the value it was given.
//   * Auto Bezier, the first or last key: nought, so a move starts from rest
//     and settles, the way a camera move should out of a hold.
//   * Eased toward the stretch (Ease In arriving, Ease Out leaving): nought.
//   * Held (arriving): nought, so the move settles into the value it holds.
//   * Anything else: the stretch's own straight slope, so a Linear key next
//     to an Auto Bezier one is still met at a Linear speed.
// Where the run on the other side of an Auto Bezier key has a curve of its own
// (`MotionStop.curve`: Linear, a bounce, a hold), the key is passed at the
// speed that run has there, so the two meet without a corner.

extension LayerMotion {

    /// The value part way (`local`, 0 to 1) along stretch `segment` of
    /// `keys`, where either end of that stretch is an Auto Bezier key and the
    /// values are numbers or points; nil everywhere else, which is read the
    /// ordinary way.
    func autoBezierValue(keys: [MotionStop], segment: Int, local: Double) -> MotionValue? {
        guard segment >= 0, segment + 1 < keys.count else { return nil }
        let left = keys[segment]
        let right = keys[segment + 1]
        guard left.ease == .autoBezier || right.ease == .autoBezier, left.curve == nil,
              left.ease != .hold else { return nil }
        let span = Double(right.atMS - left.atMS)
        guard span > 0 else { return nil }
        // A key nobody has eased moves the way the motion's curve does there.
        let fallback = KeyEase(following: curve)
        switch (left.value, right.value) {
        case let (.number(a), .number(b)):
            let numbers = keys.map { stop -> Double? in
                if case let .number(n) = stop.value { return n } else { return nil }
            }
            guard let speeds = Self.speeds(numbers, keys: keys, segment: segment, fallback: fallback) else { return nil }
            return .number(Self.hermite(a, b, speeds.leaving * span, speeds.arriving * span, local))
        case let (.point(a), .point(b)):
            let xs = keys.map { stop -> Double? in
                if case let .point(p) = stop.value { return Double(p.x) } else { return nil }
            }
            let ys = keys.map { stop -> Double? in
                if case let .point(p) = stop.value { return Double(p.y) } else { return nil }
            }
            guard let sx = Self.speeds(xs, keys: keys, segment: segment, fallback: fallback),
                  let sy = Self.speeds(ys, keys: keys, segment: segment, fallback: fallback) else { return nil }
            return .point(CGPoint(
                x: Self.hermite(Double(a.x), Double(b.x), sx.leaving * span, sx.arriving * span, local),
                y: Self.hermite(Double(a.y), Double(b.y), sy.leaving * span, sy.arriving * span, local)))
        case let (.color(a), .color(b)):
            guard let from = RGBA(hex: a), let to = RGBA(hex: b) else { return nil }
            let inks = keys.map { stop -> RGBA? in
                if case let .color(hex) = stop.value { return RGBA(hex: hex) } else { return nil }
            }
            func part(_ path: KeyPath<RGBA, Double>) -> Double? {
                Self.speeds(inks.map { $0?[keyPath: path] }, keys: keys, segment: segment, fallback: fallback).map {
                    Self.hermite(from[keyPath: path], to[keyPath: path], $0.leaving * span, $0.arriving * span, local)
                }
            }
            guard let r = part(\.r), let g = part(\.g), let b = part(\.b), let a = part(\.a) else { return nil }
            return .color(MotionValue.hex(RGBA(r: r, g: g, b: b, a: a)))
        default:
            return nil
        }
    }

    /// How fast (value per millisecond) the stretch `segment` leaves its left
    /// key and arrives at its right one; nil where a value is missing.
    private static func speeds(_ values: [Double?], keys: [MotionStop], segment: Int,
                               fallback: KeyEase) -> (leaving: Double, arriving: Double)? {
        func slope(_ stretch: Int) -> Double? {
            guard let a = values[stretch], let b = values[stretch + 1] else { return nil }
            let time = Double(keys[stretch + 1].atMS - keys[stretch].atMS)
            return time > 0 ? (b - a) / time : 0
        }
        guard let straight = slope(segment) else { return nil }
        func speed(at index: Int, leaving: Bool) -> Double? {
            switch keys[index].ease ?? fallback {
            case .autoBezier:
                guard index > 0, index + 1 < keys.count,
                      let before = values[index - 1], let here = values[index], let after = values[index + 1]
                else { return 0 }
                let beside = leaving ? index - 1 : index
                if let own = keys[beside].curve ?? (keys[beside].ease == .hold ? .steps(1) : nil) {
                    let met = (slope(beside) ?? 0) * (leaving ? own.speedAtEnd : own.speedAtStart)
                    // No faster than three times this run's own pace, past
                    // which a cubic sails over the key (Fritsch and Carlson).
                    let most = abs(straight) * 3
                    return met * straight > 0 ? min(max(met, -most), most) : 0
                }
                // A peak or a trough: the value turns back here, so it stops
                // rather than sail past what it was given.
                if (here - before) * (after - here) < 0 { return 0 }
                let time = Double(keys[index + 1].atMS - keys[index - 1].atMS)
                return time > 0 ? (after - before) / time : 0
            case .hold where !leaving:
                return 0
            case let ease where leaving ? ease.easesOut : ease.easesIn:
                return 0
            default:
                return straight
            }
        }
        guard let out = speed(at: segment, leaving: true), let into = speed(at: segment + 1, leaving: false) else {
            return nil
        }
        return (out, into)
    }

    /// The cubic from `a` to `b` leaving at slope `m0` and arriving at `m1`
    /// (both per whole stretch), `t` of the way along.
    static func hermite(_ a: Double, _ b: Double, _ m0: Double, _ m1: Double, _ t: Double) -> Double {
        let t2 = t * t
        let t3 = t2 * t
        return (2 * t3 - 3 * t2 + 1) * a + (t3 - 2 * t2 + t) * m0 + (-2 * t3 + 3 * t2) * b + (t3 - t2) * m1
    }
}

extension EasingCurve {
    /// How fast it sets off and how fast it lands, as a share of an even pace.
    var speedAtStart: Double { steady { value(at: $0) / $0 } }
    var speedAtEnd: Double { steady { (1 - value(at: 1 - $0)) / $0 } }

    private func steady(_ slope: (Double) -> Double) -> Double {
        if case .steps = self { return 0 }
        return slope(1e-4)
    }
}

extension LayerMotion {

    /// These keys, just set, with the runs leaving the `said` ones on the
    /// curves they were given, in order: what set_keys, key_part and key_shape
    /// land. A run nobody said anything about keeps the curve it had, also
    /// where the run before it now glides through the key they share.
    func sayingRuns(_ said: [(atMS: Int, curve: EasingCurve?)]) -> LayerMotion {
        let list = keyframes
        let kept = list.indices.map { stretchCurve($0, of: list) }
        let asked = said.compactMap { key -> (Int, EasingCurve)? in
            guard let curve = key.curve, let index = keyIndex(near: key.atMS) else { return nil }
            return (index, curve)
        }
        let indices = Set(asked.map(\.0))
        var made = self
        for (index, curve) in asked {
            made = made.curvingStretch(index, curve)
            guard curve == .autoBezier, index + 1 < kept.count, !indices.contains(index + 1),
                  let had = kept[index + 1], had != .autoBezier else { continue }
            made = made.curvingStretch(index + 1, had)
        }
        return made
    }
}
