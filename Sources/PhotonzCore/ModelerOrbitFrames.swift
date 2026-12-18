import Foundation

/// What a camera move in the modelling view delivered to the screen: the
/// frames SceneKit drew while a hand orbited, panned or zoomed, against the
/// display's refresh, and how long each move of the hand waited for the
/// frame that showed it (`orbiting-a-model-is-a-true-120-fps-on-a-promotio`).
///
/// Times are milliseconds on one clock. `rendersAtMS` are the moments frames
/// were drawn, `eventsAtMS` the moments the hand's moves were handled.
public struct ModelerOrbitFrames: Equatable, Sendable {
    public var frames: Int
    public var refreshMS: Double
    /// Frames drawn a second over the span from the first to the last.
    public var fps: Double
    public var p50MS: Double
    public var p95MS: Double
    public var p99MS: Double
    public var worstMS: Double
    /// Refreshes that showed the frame before again: a gap of n refreshes
    /// drops n - 1.
    public var dropped: Int
    /// From a move of the hand to the first frame drawn after it.
    public var inputP50MS: Double
    public var inputP95MS: Double
    public var inputP99MS: Double

    /// A drawn frame reaches the glass at the next refresh, so a move is on
    /// screen one refresh after the frame that shows it was drawn.
    public var inputToGlassP99MS: Double { inputP99MS + refreshMS }

    public init(rendersAtMS: [Double], eventsAtMS: [Double], refreshMS: Double) {
        let renders = rendersAtMS.sorted()
        let interval = max(0.001, refreshMS)
        self.refreshMS = interval
        frames = renders.count
        let gaps = zip(renders.dropFirst(), renders).map { $0 - $1 }.sorted()
        func at(_ sorted: [Double], _ q: Double) -> Double {
            sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int((Double(sorted.count) * q).rounded(.down)))]
        }
        p50MS = at(gaps, 0.5)
        p95MS = at(gaps, 0.95)
        p99MS = at(gaps, 0.99)
        worstMS = gaps.last ?? 0
        let span = (renders.last ?? 0) - (renders.first ?? 0)
        fps = span > 0 ? Double(gaps.count) / span * 1000 : 0
        dropped = gaps.reduce(0) { $0 + max(0, Int(($1 / interval).rounded()) - 1) }
        var waits: [Double] = []
        var next = 0
        for event in eventsAtMS.sorted() {
            while next < renders.count, renders[next] < event { next += 1 }
            guard next < renders.count else { break }
            waits.append(renders[next] - event)
        }
        waits.sort()
        inputP50MS = at(waits, 0.5)
        inputP95MS = at(waits, 0.95)
        inputP99MS = at(waits, 0.99)
    }

    /// At least `fps` frames a second with the 99th percentile frame no
    /// longer than `p99MS`. Nothing drawn never meets anything.
    public func meets(fps minimum: Double, p99MS ceiling: Double) -> Bool {
        frames > 1 && fps >= minimum && p99MS <= ceiling
    }

    /// One line for a walk's log.
    public var summary: String {
        String(format: "%d frames at %.1f fps (refresh %.2f ms): frame p50 %.2f, p95 %.2f, p99 %.2f, worst %.2f ms; "
            + "%d dropped; input to frame p50 %.2f, p95 %.2f, p99 %.2f ms, to the glass p99 %.2f ms",
            frames, fps, refreshMS, p50MS, p95MS, p99MS, worstMS, dropped, inputP50MS, inputP95MS, inputP99MS,
            inputToGlassP99MS)
    }
}
