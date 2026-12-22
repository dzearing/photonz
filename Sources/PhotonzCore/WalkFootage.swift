import CoreGraphics
import Foundation

/// A `filmStart` step: roll a camera on the editor's window, as the screen
/// shows it, until the `filmStop` that names it, and write what it saw to
/// `<name>.mp4`. Everything the walk does in between is in the take.
///
/// The user, 2026-12-16: "make sure it includes not just screenshots but
/// footage of usage". `filmWindow` films one key or press for at most seven
/// seconds; this films a stretch of a walk, drags and orbits included.
public struct PlaytestFootage: Hashable, Sendable {
    /// The take's file name, `<name>.mp4`, and the name `filmStop` ends.
    public var name: String
    /// Frames a second written to the file: 30 or 60.
    public var fps: Int
    /// Pixels a point; nil films at the display's own (2 on a Retina screen).
    public var scale: Double?
    /// The part of the window kept, in window points down from its top left;
    /// nil keeps it all.
    public var region: CGRect?
    /// Keeps the title bar. Off crops the take to below it.
    public var chrome: Bool
    /// Draws the walk's pointer into the take where the walk's pointer is,
    /// with a ring where it presses. The walk's events never move the real
    /// cursor, so without this a drag in the take has no hand on it.
    public var pointer: Bool

    public init(name: String, fps: Int = 60, scale: Double? = nil, region: CGRect? = nil,
                chrome: Bool = true, pointer: Bool = true) {
        self.name = name
        self.fps = fps
        self.scale = scale
        self.region = region
        self.chrome = chrome
        self.pointer = pointer
    }
}

/// How a walk's pointer travels while a camera rolls: the way a hand does,
/// easing out of rest and into the landing along a slight bow, never in a
/// jump a viewer would see.
public enum HandGlide {
    /// Moves a second: one per frame of a 60 fps take.
    public static let fps: Double = 60
    /// The most the pointer may travel between two frames at `fps`, in
    /// points: 40 pixels on a Retina take (`FootageCheck.longestPointerJumpPixels`).
    public static let longestStep: CGFloat = 20

    /// Smootherstep: still at both ends, quickest in the middle, where it
    /// runs at 1.875 times the average speed.
    public static func ease(_ t: Double) -> Double {
        let t = min(max(t, 0), 1)
        return t * t * t * (t * (t * 6 - 15) + 10)
    }

    /// How long a hand takes to carry the pointer `distance` points when the
    /// walk does not say: a quick flick for a short hop, about a second for
    /// the width of a screen.
    public static func travelSeconds(distance: CGFloat) -> Double {
        guard distance > 0.5 else { return 0 }
        return min(1.0, 0.25 + Double(distance) / 2000)
    }

    /// The pointer's places along a smooth curve through `points`, from just
    /// after the first to exactly the last, over at least `seconds`.
    public static func along(_ points: [CGPoint], seconds: Double, fps: Double = HandGlide.fps) -> [CGPoint] {
        guard points.count > 1, let last = points.last else { return points }
        // Catmull and Rom's curve, walked finely, then spaced by length.
        var fine = [points[0]]
        for i in 0..<(points.count - 1) {
            let a = points[max(i - 1, 0)], b = points[i], c = points[i + 1], d = points[min(i + 2, points.count - 1)]
            for k in 1...24 {
                let t = CGFloat(k) / 24, t2 = t * t, t3 = t2 * t
                func mix(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) -> CGFloat {
                    let bend = (2 * a - 5 * b + 4 * c - d) * t2
                    let twist = (3 * b - a - 3 * c + d) * t3
                    return (2 * b + (c - a) * t + bend + twist) / 2
                }
                fine.append(CGPoint(x: mix(a.x, b.x, c.x, d.x), y: mix(a.y, b.y, c.y, d.y)))
            }
        }
        var ends: [CGFloat] = [0]
        for i in 1..<fine.count { ends.append(ends[i - 1] + hypot(fine[i].x - fine[i - 1].x, fine[i].y - fine[i - 1].y)) }
        let whole = ends[ends.count - 1]
        let count = max(1, Int((max(seconds, 0) * fps).rounded(.up)), Int((1.875 * Double(whole) / Double(longestStep)).rounded(.up)))
        var i = 1
        var out = (1...count).map { index -> CGPoint in
            let at = whole * CGFloat(ease(Double(index) / Double(count)))
            while i < fine.count - 1, ends[i] < at { i += 1 }
            let run = ends[i] - ends[i - 1], t = run > 0 ? (at - ends[i - 1]) / run : 1
            return CGPoint(x: fine[i - 1].x + (fine[i].x - fine[i - 1].x) * t, y: fine[i - 1].y + (fine[i].y - fine[i - 1].y) * t)
        }
        out[count - 1] = last
        return out
    }

    /// The pointer's places from just after `from` to exactly `to`, one per
    /// frame at `fps`, over at least `seconds`. A glide too fast for
    /// `longestStep` is given more frames rather than allowed to jump.
    public static func points(from: CGPoint, to: CGPoint, seconds: Double, fps: Double = HandGlide.fps)
        -> [CGPoint] {
        let dx = to.x - from.x, dy = to.y - from.y
        let distance = hypot(dx, dy)
        let byTime = Int((max(seconds, 0) * fps).rounded(.up))
        // The middle of the glide runs at 1.875 times the average, and the
        // bow adds a little more: 15 per cent of room for it.
        let bySpeed = Int((1.875 * 1.15 * Double(distance) / Double(longestStep)).rounded(.up))
        let count = max(1, byTime, bySpeed)
        // A hand's path bows a little off the straight line and comes back
        // to land, by at most 18 points.
        let bow = min(distance * 0.05, 18)
        let across = distance > 0 ? CGPoint(x: -dy / distance, y: dx / distance) : .zero
        return (1...count).map { index in
            let e = ease(Double(index) / Double(count))
            let off = bow * CGFloat(sin(Double.pi * e))
            if index == count { return to }
            return CGPoint(x: from.x + dx * CGFloat(e) + across.x * off,
                           y: from.y + dy * CGFloat(e) + across.y * off)
        }
    }

    /// The longest single move from `from` through `points`.
    public static func longestJump(from: CGPoint, through points: [CGPoint]) -> CGFloat {
        zip([from] + points, points).map { hypot($1.x - $0.x, $1.y - $0.y) }.max() ?? 0
    }
}

/// One frame of a take, read small: when it was written and how much its
/// lightness varies across the whole frame and each half.
public struct FootageFrame: Hashable, Sendable {
    /// Seconds from the take's start.
    public var time: Double
    /// The spread of lightness (0...255) over the frame; a frame of one flat
    /// colour reads near 0.
    public var spread: Double
    public var topSpread: Double
    public var bottomSpread: Double
    /// How far the drawn pointer moved since the frame before, in the take's
    /// pixels; 0 with no pointer drawn.
    public var pointerJump: Double

    public init(time: Double, spread: Double, topSpread: Double, bottomSpread: Double, pointerJump: Double = 0) {
        self.time = time
        self.spread = spread
        self.topSpread = topSpread
        self.bottomSpread = bottomSpread
        self.pointerJump = pointerJump
    }
}

/// What a take's frames say about whether it is fit to cut from: no stretch
/// with no frame (a viewer sees it hitch), no blank frame and no frame drawn
/// on one half only.
public struct FootageReport: Hashable, Sendable {
    public struct Stall: Hashable, Sendable {
        /// The frame that came late.
        public var frame: Int
        public var ms: Double
    }

    public var frames: Int
    public var seconds: Double
    public var longestGapMS: Double
    public var stalls: [Stall]
    public var blank: [Int]
    public var halfDrawn: [Int]
    /// The furthest the drawn pointer moved between two frames, in pixels.
    public var longestPointerJump: Double
    /// Frames the pointer arrived at by more than
    /// `FootageCheck.longestPointerJumpPixels`: a viewer sees it teleport.
    public var pointerJumps: [Int]

    public var passes: Bool {
        frames > 0 && stalls.isEmpty && blank.isEmpty && halfDrawn.isEmpty && pointerJumps.isEmpty
    }

    public var summary: String {
        var parts = [String(format: "%d frames over %.1fs, longest gap %.0fms", frames, seconds, longestGapMS)]
        if !stalls.isEmpty {
            parts.append("\(stalls.count) stretch(es) over \(Int(FootageCheck.gapCeiling * 1000))ms with no frame, "
                         + "first before frame \(stalls[0].frame) (\(Int(stalls[0].ms))ms)")
        }
        parts.append(blank.isEmpty ? "no blank frame" : "BLANK frames \(blank.prefix(6).map(String.init).joined(separator: ", "))")
        parts.append(halfDrawn.isEmpty ? "no half drawn frame"
                     : "HALF DRAWN frames \(halfDrawn.prefix(6).map(String.init).joined(separator: ", "))")
        parts.append(pointerJumps.isEmpty
                     ? String(format: "pointer moved at most %.0fpx a frame", longestPointerJump)
                     : String(format: "POINTER JUMPED up to %.0fpx at frames ", longestPointerJump)
                        + pointerJumps.prefix(6).map(String.init).joined(separator: ", "))
        return parts.joined(separator: "; ")
    }
}

public enum FootageCheck {
    /// The longest a take may go without a frame.
    public static let gapCeiling: Double = 0.1
    /// A spread of lightness under this is one flat colour.
    public static let flat: Double = 2
    /// The furthest the drawn pointer may move between two frames.
    public static let longestPointerJumpPixels: Double = 40

    public static func read(_ frames: [FootageFrame]) -> FootageReport {
        var stalls: [FootageReport.Stall] = []
        var longest = 0.0
        for index in frames.indices.dropFirst() {
            let gap = frames[index].time - frames[index - 1].time
            longest = max(longest, gap)
            if gap > gapCeiling { stalls.append(.init(frame: index, ms: gap * 1000)) }
        }
        let blank = frames.indices.filter { frames[$0].spread < flat }
        // A half drawn frame is flat on one half where the frames either side
        // are not: a window meant to be flat there is flat in all three.
        let halfDrawn = frames.indices.filter { index in
            guard index > 0, index < frames.count - 1, frames[index].spread >= flat else { return false }
            let before = frames[index - 1], after = frames[index + 1]
            let top = frames[index].topSpread < flat && before.topSpread >= flat && after.topSpread >= flat
            let bottom = frames[index].bottomSpread < flat && before.bottomSpread >= flat && after.bottomSpread >= flat
            return top || bottom
        }
        let seconds = (frames.last?.time ?? 0) - (frames.first?.time ?? 0)
        let jumps = frames.indices.filter { frames[$0].pointerJump > longestPointerJumpPixels }
        return FootageReport(frames: frames.count, seconds: seconds, longestGapMS: longest * 1000,
                             stalls: stalls, blank: blank, halfDrawn: halfDrawn,
                             longestPointerJump: frames.map(\.pointerJump).max() ?? 0, pointerJumps: jumps)
    }
}
