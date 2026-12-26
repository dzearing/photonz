import CoreGraphics
import Foundation

// MARK: - The line a tool is about to draw
//
// One look for every tool: white on a dark edging, one width on the screen
// however far the model is. No single colour reads over every face (the
// redline red it was until 2026-12-25 came to 1.2 to 1 against a picked face's
// blue), but whatever a surface is, it is far from white or far from black.
// White and dark also say it is none of the other lines: the axes are thin
// and coloured, the model's edges thin and dark, a pick is the accent.

extension ModelerMark {
    /// How wide the line is, and its edging on each side, in points.
    public static let previewWidth = 2.0
    public static let previewEdging = 1.25

    /// `runs` as the line a tool is about to draw. Every edging lies under
    /// every line, so where two meet neither cuts the other.
    public static func preview(_ runs: [[Vec3]], ink: Ink = .white, width: Double = previewWidth,
                               edging: Double = previewEdging) -> [ModelerMark] {
        let runs = runs.compactMap { run -> [Vec3]? in
            guard run.count > 1, let first = run.first, let last = run.last else { return nil }
            // Round to where it began, a circle's sine is a hair off nothing.
            guard run.count > 3, first != last, (last - first).length < 1e-9 else { return run }
            return run.dropLast() + [first]
        }
        return runs.map { .line($0, .black, opacity: 0.85, width: width + edging * 2, round: true) }
            + runs.map { .line($0, ink, opacity: 1, width: width, round: true) }
    }

    /// Lines beside the one being drawn, thinner: a protractor's ticks, a
    /// point's handles.
    static func fine(_ runs: [[Vec3]]) -> [ModelerMark] { preview(runs, width: 1, edging: 1) }

    /// The runs `marks` draw as lines, for what must stay clear of them.
    public static func runs(_ marks: [ModelerMark]) -> [[Vec3]] {
        marks.compactMap { if case .line(let run, .black, _, _, _) = $0 { run } else { nil } }
    }
}

extension ModelerSession {
    /// What the tool in hand is about to draw, take away or follow, as the
    /// view through `camera` draws it.
    public func previewMarks(camera: ModelerCamera) -> [ModelerMark] {
        var out: [ModelerMark] = []
        // The edge or drawn path the eraser would take, in red.
        if tool == .eraser {
            if let hoverEdge { out += ModelerMark.preview(seenRuns(ofEdge: hoverEdge), ink: .redline) }
            if let hoverPath { out += ModelerMark.preview([body.pathPoints(hoverPath)], ink: .redline) }
        }
        // The path Follow Path would run along; one it would refuse (it runs
        // along a shape it would blend) is grey, a red cross where it meets
        // that shape.
        if tool == .followPath {
            if let hoverPath { out += ModelerMark.preview([body.pathPoints(hoverPath)], ink: followRefused == nil ? .white : .grey) }
            if let at = followRefused?.at {
                let m = camera.distance * 0.014
                let a = (camera.right + camera.up) * m, b = (camera.right - camera.up) * m
                out += ModelerMark.preview([[at - a, at + a], [at - b, at + b]], ink: .redline)
            }
        }
        // The guide the tape or the protractor would lay, dashed as the laid
        // ones are.
        switch layingGuide?.normalized {
        case .line?:
            out += ModelerMark.preview(layingGuide?.dashes(about: camera.target, distance: camera.distance) ?? [])
        case .point(let p)?:
            let k = camera.distance * 0.012
            out += ModelerMark.preview([Vec3(k, 0, 0), Vec3(0, k, 0), Vec3(0, 0, k)].map { [p - $0, p + $0] })
        case nil: break
        }
        // Grey for what the tool will refuse.
        let ink: ModelerMark.Ink = typedIsRefused || (draft != nil && refusal != nil) ? .grey : .white
        // The protractor (and Rotate's): its dial of 15 degree ticks round
        // the centre, and the wedge from the base to where it has swung.
        if let (plane, centre, base, to) = draft?.dial {
            let radius = camera.distance * 0.09
            let start = base ?? ((to - centre).length > 1e-9 ? (to - centre).normalized : plane.u)
            out += ModelerMark.fine(ModelerProtractor.dial(centre: centre, plane: plane, base: start, radius: radius))
            if let base {
                var runs = [[centre, centre + base * radius]]
                if let degrees = draft?.protractorAngle {
                    runs.append(ModelerProtractor.wedge(centre: centre, plane: plane, base: base, degrees: degrees, radius: radius * 0.6))
                }
                out += ModelerMark.preview(runs, ink: ink)
            }
        }
        if let outline = draft?.outline {
            // What runs off the face is not cut: grey under the rest.
            let parts = typedIsRefused ? nil : outlinePartedByItsFace
            out += ModelerMark.preview(parts?.off ?? [], ink: .grey) + ModelerMark.preview(parts?.on ?? [outline], ink: ink)
        }
        // The pen's points as squares, each handle a thin line to a diamond.
        if case .pen(let d)? = draft {
            var handles: [[Vec3]] = []
            for a in d.pen.markedAnchors {
                for h in [a.handleIn, a.handleOut].compactMap(\.self) {
                    handles.append([d.world(a.point), d.world(CGPoint(x: a.point.x + h.x, y: a.point.y + h.y))])
                }
            }
            out += ModelerMark.fine(handles)
            out += handles.map { .tile($0[1], half: 2.5, diamond: true, fill: .white, rim: .init(.black, opacity: 0.85, width: 1.25)) }
            out += d.pen.markedAnchors.map {
                .tile(d.world($0.point), half: 3.5, diamond: false, fill: .white, rim: .init(.black, opacity: 0.85, width: 1.25))
            }
        }
        // The point of a sweep in hand or under the pointer.
        if let id = shownSweep, let k = hotSweepAnchor, let points = (preview ?? body).sweeps?[id]?.handles, points.indices.contains(k) {
            out.append(.tile(points[k], half: 4.5, diamond: false, fill: .white, rim: .init(.accent, width: 2)))
        }
        return out
    }

    /// The outline of a rectangle or a circle under way where it lies on the
    /// flat face it is drawn on, which is what lands, and where it runs off
    /// it. Nil when it is all on.
    var outlinePartedByItsFace: (on: [[Vec3]], off: [[Vec3]])? {
        let id: Int?
        switch draft {
        case .rectangle(let face, _, _, _)?, .circle(let face, _, _, _)?: id = face
        default: return nil
        }
        guard let outline = draft?.outline, let face = id.flatMap({ body.faces[$0] }), case .plane(let plane) = face.surface else { return nil }
        let loops = face.loops.map { body.polygon(of: $0, detail: .standard).map(plane.local) }
        guard let outer = loops.first else { return nil }
        var on: [[Vec3]] = [], off: [[Vec3]] = [], wasOn: Bool?
        for (a, b) in zip(outline, outline.dropFirst()) where (b - a).length > 1e-12 {
            let p = plane.local(a), q = plane.local(b), d = (q.0 - p.0, q.1 - p.1)
            // Where this stretch crosses the face's outline and its holes.
            var cuts = [0.0, 1.0]
            for loop in loops {
                for (i, c) in loop.enumerated() {
                    let e = loop[(i + 1) % loop.count], f = (e.0 - c.0, e.1 - c.1)
                    let turn = d.0 * f.1 - d.1 * f.0
                    guard abs(turn) > 1e-15 else { continue }
                    let t = ((c.0 - p.0) * f.1 - (c.1 - p.1) * f.0) / turn, u = ((c.0 - p.0) * d.1 - (c.1 - p.1) * d.0) / turn
                    if t > 1e-9, t < 1 - 1e-9, u >= -1e-9, u <= 1 + 1e-9 { cuts.append(t) }
                }
            }
            cuts.sort()
            for (s, t) in zip(cuts, cuts.dropFirst()) where t - s > 1e-9 {
                let middle = (p.0 + d.0 * (s + t) / 2, p.1 + d.1 * (s + t) / 2)
                let isOn = ModelerTriangulate.contains(outer, middle, strictly: false)
                    && !loops.dropFirst().contains { ModelerTriangulate.contains($0, middle, strictly: true) }
                let from = a + (b - a) * s, to = a + (b - a) * t
                if wasOn != isOn {
                    if isOn { on.append([from]) } else { off.append([from]) }
                    wasOn = isOn
                }
                if isOn { on[on.count - 1].append(to) } else { off[off.count - 1].append(to) }
            }
        }
        return off.isEmpty ? nil : (on, off)
    }

    /// Which point of the sweep shown is being dragged, else is under the
    /// pointer.
    public var hotSweepAnchor: Int? {
        if case .reshape(_, let k, _, _, _)? = draft { return k }
        return hoverJoint?.sweep == shownSweep ? hoverJoint?.anchor : nil
    }
}

/// Where a size stands beside what is being drawn: near the point in hand,
/// off the outline.
public enum ModelerTagPlace {
    /// How far a tag keeps from a line, in points: half the line's width and
    /// a little air.
    static let air = 5.0

    /// From `at` to the middle of a tag `size` big: `asked` when nothing is
    /// in the way there, else the nearest clear place round the point, on the
    /// side it was on (`was`) while that stays clear, so it does not hop as
    /// the shape grows. With no clear place, the one with least under it.
    public static func offset(_ size: CGSize, at: CGPoint, asked: CGSize, clearOf runs: [[CGPoint]], and taken: [CGRect] = [],
                              in view: CGRect, was: CGSize? = nil) -> CGSize {
        let half = CGSize(width: size.width / 2, height: size.height / 2)
        let reach = CGRect(x: at.x, y: at.y, width: 0, height: 0).insetBy(dx: -size.width - 90, dy: -size.height - 90)
        var segments: [(CGPoint, CGPoint)] = []
        for run in runs {
            for (a, b) in zip(run, run.dropFirst()) where inside(a, b, reach) != nil { segments.append((a, b)) }
        }
        /// How much lies under the tag there; nil off the view.
        func under(_ offset: CGSize) -> Double? {
            let rect = CGRect(x: at.x + offset.width - half.width, y: at.y + offset.height - half.height, width: size.width, height: size.height)
            guard view.contains(rect) else { return nil }
            let wide = rect.insetBy(dx: -air, dy: -air)
            var sum = 0.0
            for (a, b) in segments { if let (from, to) = inside(a, b, wide) { sum += hypot(b.x - a.x, b.y - a.y) * (to - from) + 1 } }
            for other in taken {
                let both = rect.intersection(other)
                if !both.isNull { sum += both.width + both.height + 1 }
            }
            return sum
        }
        var best: (offset: CGSize, under: Double)?
        for offset in [asked] + places(half, asked) {
            guard let sum = under(offset) else { continue }
            if sum == 0 {
                // Where it was, unless that is much further off.
                if let was, under(was) == 0, hypot(was.width, was.height) < hypot(offset.width, offset.height) + 30 { return was }
                return offset
            }
            if best.map({ sum < $0.under }) ?? true { best = (offset, sum) }
        }
        if let best { return best.offset }
        // Its point is at the view's very edge or past it: as near as fits.
        func held(_ v: Double, _ low: Double, _ high: Double) -> Double { high < low ? (low + high) / 2 : min(max(v, low), high) }
        return CGSize(width: held(at.x + asked.width, view.minX + half.width, view.maxX - half.width) - at.x,
                      height: held(at.y + asked.height, view.minY + half.height, view.maxY - half.height) - at.y)
    }

    /// Places round a point, the nearest first, `asked`'s side before the
    /// other. The tag's own near corner or side is what stands off it.
    private static func places(_ half: CGSize, _ asked: CGSize) -> [CGSize] {
        let down: Double = asked.height > 0 ? 1 : -1
        let ways: [(Double, Double)] = [(1, down), (0, down), (-1, down), (1, 0), (-1, 0), (1, -down), (-1, -down), (0, -down)]
        return [8.0, 16, 26, 38, 52].flatMap { gap in
            ways.map { x, y in CGSize(width: x * (half.width + gap), height: y * (half.height + gap)) }
        }
    }

    /// The stretch of a to b inside `rect`, as shares of the way.
    private static func inside(_ a: CGPoint, _ b: CGPoint, _ rect: CGRect) -> (Double, Double)? {
        var low = 0.0, high = 1.0
        for (from, step, least, most) in [(a.x, b.x - a.x, rect.minX, rect.maxX), (a.y, b.y - a.y, rect.minY, rect.maxY)] {
            if abs(step) < 1e-12 {
                guard from >= least, from <= most else { return nil }
                continue
            }
            let t = (least - from) / step, u = (most - from) / step
            low = max(low, min(t, u))
            high = min(high, max(t, u))
        }
        return low <= high ? (low, high) : nil
    }

    /// Where `camera` shows the point a tag belongs to. Only which side the
    /// tag stands on is read from it: the scene puts the tag at its point.
    public static func point(_ p: Vec3, camera: ModelerCamera, in size: CGSize) -> CGPoint? { camera.project(p, in: size) }

    /// `p`, or where the way to it from the middle of the view goes behind
    /// the eye: a size typed can carry its point there (2.5 m on a box a metre
    /// from the eye), and its label is still to be read.
    public static func inFront(_ p: Vec3, camera: ModelerCamera, in size: CGSize) -> Vec3 {
        guard point(p, camera: camera, in: size) == nil else { return p }
        var near = 0.0, far = 1.0
        for _ in 0..<24 {
            let k = (near + far) / 2
            if point(camera.target + (p - camera.target) * k, camera: camera, in: size) == nil { far = k } else { near = k }
        }
        // Short of the eye's own plane, where a point is nowhere at all.
        return camera.target + (p - camera.target) * near * 0.98
    }

    /// `runs` where `camera` shows them in a view `size` big, cut where they
    /// pass behind the eye.
    public static func seen(_ runs: [[Vec3]], camera: ModelerCamera, in size: CGSize) -> [[CGPoint]] {
        runs.flatMap { run -> [[CGPoint]] in
            var out: [[CGPoint]] = [[]]
            for p in run {
                if let at = camera.project(p, in: size) { out[out.count - 1].append(at) } else if out.last?.isEmpty == false { out.append([]) }
            }
            return out.filter { $0.count > 1 }
        }
    }
}
