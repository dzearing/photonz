import CoreGraphics
import Foundation

/// Something drawn over the model at a size on the screen: a picked edge, the
/// dot on a corner, the wash on a picked face, Select's box.
///
/// The modelling view's 3D scene draws these itself, with the camera of the
/// very frame it draws the model with (`ModelerMarkMesh`), so nothing drawn
/// over the model can run ahead of it. They were a SwiftUI canvas over the
/// view until 2026-12-24, and slid apart from the model as it turned.
public enum ModelerMark: Equatable, Sendable {
    public enum Ink: Hashable, Sendable, CaseIterable { case accent, white, black, pink, redline, band, grey }

    /// What a dot is ringed with.
    public struct Rim: Equatable, Sendable {
        public var ink: Ink
        public var opacity: Double
        public var width: Double

        public init(_ ink: Ink, opacity: Double = 1, width: Double) {
            (self.ink, self.opacity, self.width) = (ink, opacity, width)
        }
    }

    /// A line `width` points wide; `round` at its two ends. A run whose last
    /// point is its first is closed.
    case line([Vec3], Ink, opacity: Double, width: Double, round: Bool)
    /// A dot `radius` points wide, its rim centred on its edge.
    case dot(Vec3, radius: Double, fill: Ink?, opacity: Double, rim: Rim?)
    /// A square `half` points from its middle to its sides, or one standing
    /// on its corner: a path's point, a point's handle.
    case tile(Vec3, half: Double, diamond: Bool, fill: Ink, rim: Rim)
    /// The inside of a closed outline.
    case area([Vec3], Ink, opacity: Double)
    /// Select's box, in points of the view from its top left.
    case box(from: CGPoint, to: CGPoint, crossing: Bool)

    /// Whether it hides what it is drawn over. Select's box is a wash first.
    public var isSolid: Bool {
        switch self {
        case .line(_, _, let opacity, _, _), .area(_, _, let opacity): opacity >= 0.5
        case .dot(_, _, let fill, let opacity, let rim): (fill == nil ? rim?.opacity ?? 0 : opacity) >= 0.5
        case .tile: true
        case .box: false
        }
    }

    /// This mark as faint as `share` of itself: behind a face.
    func faint(_ share: Double) -> ModelerMark {
        switch self {
        case .line(let run, let ink, let opacity, let width, _):
            .line(run, ink, opacity: opacity * share, width: width, round: false)
        case .dot(let at, let radius, let fill, let opacity, let rim):
            .dot(at, radius: radius, fill: fill, opacity: opacity * share,
                 rim: rim.map { Rim($0.ink, opacity: $0.opacity * share, width: $0.width) })
        case .area(let outline, let ink, let opacity): .area(outline, ink, opacity: opacity * share)
        case .tile, .box: self
        }
    }
}

/// What the marks need of the viewport they are drawn in.
public struct ModelerMarkView {
    /// Whether a face stands in front of a point.
    public var hidden: (Vec3) -> Bool
    /// A run cut into what is in front of the faces and what is behind.
    public var pieces: ([Vec3]) -> [([Vec3], Bool)]
    /// The corners the camera sees, in point mode.
    public var corners: [Vec3]
    public var box: (from: CGPoint, to: CGPoint)?

    public init(corners: [Vec3] = [], box: (from: CGPoint, to: CGPoint)? = nil, hidden: @escaping (Vec3) -> Bool,
                pieces: (([Vec3]) -> [([Vec3], Bool)])? = nil) {
        self.corners = corners
        self.box = box
        self.hidden = hidden
        self.pieces = pieces ?? { ModelerMark.pieces($0, hidden: hidden) }
    }
}

extension ModelerMark {
    /// A run cut into pieces about a twelfth of it long, and at each of its
    /// points, joined into stretches that are all in front of the faces or
    /// all behind them. Each piece asks what stands before it, and a curve is
    /// dozens of short segments, so they are not cut twelve ways each.
    public static func pieces(_ run: [Vec3], hidden: (Vec3) -> Bool) -> [([Vec3], Bool)] {
        var points: [Vec3] = []
        let whole = zip(run, run.dropFirst()).reduce(0) { $0 + ($1.1 - $1.0).length }
        for (a, b) in zip(run, run.dropFirst()) {
            let count = max(Int(((b - a).length / max(whole, 1e-12) * 12).rounded(.up)), 1)
            for i in 0..<count { points.append(a + (b - a) * (Double(i) / Double(count))) }
        }
        if let last = run.last { points.append(last) }
        var out: [([Vec3], Bool)] = []
        for (a, b) in zip(points, points.dropFirst()) {
            let behind = hidden((a + b) * 0.5)
            if let last = out.last, last.1 == behind {
                out[out.count - 1].0.append(b)
            } else {
                out.append(([a, b], behind))
            }
        }
        return out
    }

    /// The dots on a cage's points in point mode, small and dark ringed in
    /// white. The picked ones are left out: they are marks of their own, which
    /// follow a drag.
    public static func dots(_ points: [ModelerCagePoint], picked: ModelerCagePick?) -> [ModelerMark] {
        points.compactMap { point in
            if let picked, picked.cage == point.cage, picked.points.contains(point.point) { return nil }
            return corner(point.at).faint(point.hidden ? 0.3 : 1)
        }
    }

    private static func corner(_ at: Vec3, radius: Double = 3) -> ModelerMark {
        .dot(at, radius: radius, fill: .black, opacity: 0.8, rim: Rim(.white, opacity: 0.9, width: 1))
    }
}

extension ModelerSession {
    /// What Select has picked, drawn the way `modeler.html` draws a picked
    /// edge: in the accent, 3 points wide, a white dot ringed in the accent at
    /// each end. A picked point is the same dot, larger. In a pick mode what a
    /// click would pick is drawn fainter on the pointer's way, and in point
    /// mode every corner the camera sees is a small dot. Behind a face a mark
    /// is faint, so a hidden corner never reads as a point on the face in
    /// front of it.
    public func marks(in view: ModelerMarkView) -> [ModelerMark] {
        var out: [ModelerMark] = []
        let hidden = view.hidden
        func add(_ mark: ModelerMark, at: Vec3) { out.append(hidden(at) ? mark.faint(0.3) : mark) }
        func picked(_ at: Vec3, _ radius: Double) {
            add(.dot(at, radius: radius, fill: .white, opacity: 1, rim: .init(.accent, width: 1.6)), at: at)
        }
        func edges(_ runs: [[Vec3]]) {
            for run in runs {
                for (piece, behind) in view.pieces(run) {
                    let line = ModelerMark.line(piece, .accent, opacity: 1, width: 3, round: true)
                    out.append(behind ? line.faint(0.3) : line)
                }
            }
        }
        func ends(_ runs: [[Vec3]]) {
            for run in runs {
                if let a = run.first { picked(a, 3.5) }
                if let b = run.last { picked(b, 3.5) }
            }
        }
        func hover(edges: [[Vec3]], points: [Vec3]) {
            out += edges.map { .line($0, .accent, opacity: 0.55, width: 3, round: true) }
            out += points.map { .dot($0, radius: 5, fill: nil, opacity: 1, rim: .init(.accent, opacity: 0.8, width: 1.5)) }
        }

        // Select's box, under everything it picks so the picks read on top.
        if let box = view.box {
            out.append(.box(from: box.from, to: box.to, crossing: ModelerBoxPick(from: box.from, to: box.to) == .crossing))
        }
        out += view.corners.map { .dot($0, radius: 3, fill: .black, opacity: 0.8, rim: .init(.white, opacity: 0.9, width: 1)) }
        if let marks = hoverMarks() {
            out += marks.outlines.map { .line($0, .accent, opacity: 0.55, width: 1.5, round: false) }
            hover(edges: marks.edges, points: marks.points)
        }
        // While Move, Rotate or Scale is under way the picks ride along. On a
        // softened body the lines a round is drawn with, never the sharp
        // corner it replaced.
        // What Make Sharp needs picked too, in the colour of what a tool is
        // about to do; faint where it is round the back.
        for run in askedOutlines {
            // By places on it: its middle is inside the model.
            let places = stride(from: 0, to: run.count - 1, by: max(1, run.count / 8)).map { run[$0] }
            let behind = places.count(where: hidden) * 2 > places.count
            for mark in [ModelerMark.area(run, .redline, opacity: 0.4), .line(run, .redline, opacity: 1, width: 3, round: false)] {
                out.append(behind ? mark.faint(0.45) : mark)
            }
        }
        let marks = pickMarks()
        edges(marks.edges)
        ends(marks.edges)
        for v in marks.points { picked(v, 4.5) }
        // Over the picks and never faint: a piece seen edge on, or round the
        // back, has only this to say where it is.
        out += askedDots.map { .dot($0, radius: 5, fill: .redline, opacity: 1, rim: .init(.white, width: 1.5)) }

        // A smooth object's cage. Its creases: pink, wider the sharper.
        let shown = preview ?? body
        let creases = shown.cageCreases()
        for crease in creases.edges {
            let line = ModelerMark.line(crease.run, .pink, opacity: 1, width: 1.5 + 2 * crease.weight, round: true)
            add(line, at: (crease.run[0] + crease.run[1]) * 0.5)
        }
        for crease in creases.points {
            out.append(.dot(crease.at, radius: 4, fill: nil, opacity: 1, rim: .init(.pink, width: 1.5 + 1.5 * crease.weight)))
        }
        // The part a press would take.
        if tool == .select, let hit = hoverCage, cagePick?.contains(hit.part) != true || cagePick?.cage != hit.cage,
           let marks = ModelerCagePick.applying([hit.part], cage: hit.cage, to: nil, .replace)?.marks(in: body) {
            for run in marks.outlines {
                out.append(.area(run, .accent, opacity: 0.12))
                out.append(.line(run, .accent, opacity: 0.55, width: 1.5, round: false))
            }
            hover(edges: marks.edges, points: marks.points)
        }
        if let marks = cagePick?.marks(in: shown) {
            // A picked face is washed in the accent and outlined; its corners
            // are not dotted, so a face reads as a face.
            for run in marks.outlines {
                let behind = hidden(run.reduce(Vec3.zero, +) * (1 / Double(max(run.count, 1))))
                for mark in [ModelerMark.area(run, .accent, opacity: 0.28), .line(run, .accent, opacity: 1, width: 2.5, round: false)] {
                    out.append(behind ? mark.faint(0.35) : mark)
                }
            }
            for run in marks.edges {
                add(.line(run, .accent, opacity: 1, width: 3, round: true), at: (run[0] + run[1]) * 0.5)
            }
            ends(marks.edges)
            for v in marks.points { picked(v, 4.5) }
        }
        // Picked curves and surfaces, and what a press would take of them.
        let skin = skinMarks
        hover(edges: skin.hover, points: [])
        edges(skin.picked)
        for v in skin.points { picked(v, 3.5) }
        if let v = skin.hot {
            out.append(.dot(v, radius: 5.5, fill: skin.hotPicked ? .accent : .white, opacity: 1,
                            rim: .init(skin.hotPicked ? .white : .accent, width: 2)))
        }
        // A loop cut's new ring.
        out += ModelerMark.preview(cageLoopCutPreview)
        // Divide's points, over the picks (the edge being divided is usually
        // the picked one): the ones it left, and the ones it would leave.
        for p in body.liveDivisions {
            add(.dot(p, radius: 3.5, fill: .black, opacity: 0.8, rim: .init(.white, opacity: 0.9, width: 1)), at: p)
        }
        out += divisionPreview.map { .dot($0, radius: 5, fill: .redline, opacity: 1, rim: .init(.white, width: 1.5)) }
        return out
    }
}
