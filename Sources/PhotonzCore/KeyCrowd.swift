import CoreGraphics
import Foundation

// Which of a lane's keys are drawn, and which one a press takes, however many
// there are (task `editing-stays-instant-when-a-layer-or-the-camera`).
//
// A motion worked out frame by frame lays a key every thirtieth of a second: a
// 30 s film held 16,000, and the timeline built a view with its menu, tip and
// drag for every one of them on every edit, seconds a time. A lane now draws
// only the keys on screen, one for each point of its width, and once there are
// more than a hand can tell apart it paints them in one picture and asks here
// which key a press landed on. Few keys are views of their own, as ever.

/// A lane's keys as they are laid out across it.
public struct KeyCrowd: Sendable {
    /// Up to this many on screen, each key is a view of its own; past it the
    /// lane is one picture.
    public static let liveLimit = 24
    /// Half a diamond: how far off the edge a key still shows.
    public static let halfKey: CGFloat = 7
    /// Keys nearer than this draw as one.
    public static let apart: CGFloat = 1

    /// The keys to draw, by their place in the list given, left to right.
    public let drawn: [Int]
    /// Of those, the ones whose neighbour is nearer than half a diamond.
    private let packed: Set<Int>
    private let points: [CGPoint]
    /// The keys left to right, with where each is across: the places in
    /// `points`, unless they came in order already.
    private let order: [Int]?

    /// `points` is where each key sits on the lane, and `across` the part of
    /// it on screen. `always` are drawn wherever they are (a key in the
    /// hand), and a `picked` key is the one drawn for those it sits on.
    public init(points: [CGPoint], across: ClosedRange<CGFloat>, always: Set<Int> = [], picked: Set<Int> = []) {
        self.points = points
        let sorted = zip(points, points.dropFirst()).allSatisfy { $0.x <= $1.x }
        order = sorted ? nil : points.indices.sorted { points[$0].x < points[$1].x }
        let left = across.lowerBound - Self.halfKey, right = across.upperBound + Self.halfKey

        var drawn: [Int] = []
        // Counted from the first key there is, not the first on screen, so the
        // same ones are drawn however the lane is scrolled.
        var start: CGPoint?
        var best: (index: Int, rank: Int)?
        func close() {
            guard let best else { return }
            let x = points[best.index].x
            if best.rank == 2 || (x >= left && x <= right) { drawn.append(best.index) }
        }
        for place in points.indices {
            let index = order?[place] ?? place
            let rank = always.contains(index) ? 2 : picked.contains(index) ? 1 : 0
            let at = points[index]
            if let start, at.x - start.x < Self.apart, abs(at.y - start.y) < Self.apart {
                if rank > (best?.rank ?? 0) { best = (index, rank) }
                continue
            }
            close()
            start = at
            best = (index, rank)
        }
        close()
        self.drawn = drawn
        packed = zip(drawn, drawn.dropFirst()).reduce(into: []) { packed, pair in
            let a = points[pair.0], b = points[pair.1]
            if b.x - a.x < Self.halfKey, abs(b.y - a.y) < Self.halfKey { packed.formUnion([pair.0, pair.1]) }
        }
    }

    /// Whether a drawn key overlaps the next, so an edge round it would cover
    /// its neighbour.
    public func isPacked(_ index: Int) -> Bool { packed.contains(index) }

    /// Whether there are more on screen than are worth a view each.
    public var isCrowded: Bool { drawn.count > Self.liveLimit }

    /// The key nearest a press, within a diamond's reach of it. Every key is
    /// asked, one hidden under a neighbour too.
    public func nearest(to press: CGPoint, within reach: CGFloat = AnimatedLine.dotReach) -> Int? {
        // The first key a press this far along could reach.
        var low = 0, high = points.count
        while low < high {
            let middle = (low + high) / 2
            if points[order?[middle] ?? middle].x < press.x - reach { low = middle + 1 } else { high = middle }
        }
        var best: (index: Int, distance: CGFloat)?
        while low < points.count {
            let index = order?[low] ?? low
            guard points[index].x <= press.x + reach else { break }
            let distance = hypot(points[index].x - press.x, points[index].y - press.y)
            if distance <= reach, distance < (best?.distance ?? .infinity) { best = (index, distance) }
            low += 1
        }
        return best?.index
    }

    /// The stretches across the lane the drawn keys cover, `halfWidth` either
    /// side of each: what takes a press, leaving the gaps to what is beneath.
    public func runs(halfWidth: CGFloat) -> [ClosedRange<CGFloat>] {
        var runs: [ClosedRange<CGFloat>] = []
        for index in drawn {
            let x = points[index].x
            if let last = runs.last, x - halfWidth <= last.upperBound {
                runs[runs.count - 1] = last.lowerBound...max(last.upperBound, x + halfWidth)
            } else {
                runs.append((x - halfWidth)...(x + halfWidth))
            }
        }
        return runs
    }
}
