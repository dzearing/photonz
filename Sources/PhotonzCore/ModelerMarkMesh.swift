import CoreGraphics
import Foundation

/// Marks as one mesh a viewport draws in one go, in the order they were given.
///
/// Every corner carries the place it marks and how far from it it lies on the
/// screen, in pixels, and the graphics chip works the second out from the
/// first with the camera it draws the model with (`ModelerMarkLayer`). So a
/// move of the camera changes nothing here.
public struct ModelerMarkMesh: Equatable, Sendable {
    /// What a corner belongs to, as numbers the shader reads.
    public enum Code {
        public static let line = 0, disc = 1, area = 2, tile = 3
        public static let start = 4, end = 8, afterStart = 16, beforeEnd = 32, round = 64
        /// A tile standing on its corner.
        public static let diamond = 64
        /// Its place is in pixels of the view, not in the model.
        public static let onView = 128
    }

    public var places: [SIMD3<Float>] = []
    /// A line's point before; a disc's hole, in its first number.
    public var before: [SIMD3<Float>] = []
    public var after: [SIMD4<Float>] = []
    public var colours: [SIMD4<Float>] = []
    /// A line's side (first number), or a disc's corner.
    public var corners: [SIMD2<Float>] = []
    /// Half a line's width or a tile's side, or a disc's radius, in pixels, and the code.
    public var facts: [SIMD2<Float>] = []
    public var indices: [UInt32] = []

    /// `scale` is pixels a point; `colour` an ink at an opacity.
    public init(_ marks: [ModelerMark], scale: Double, colour: (ModelerMark.Ink, Double) -> SIMD4<Float>) {
        for mark in marks {
            switch mark {
            case .line(let run, let ink, let opacity, let width, let round):
                line(run.map(Self.float), colour(ink, opacity), half: width * scale / 2, round: round)
            case .dot(let at, let radius, let fill, let opacity, let rim):
                if let fill { disc(Self.float(at), colour(fill, opacity), radius: radius * scale, hole: -8) }
                if let rim {
                    disc(Self.float(at), colour(rim.ink, rim.opacity), radius: (radius + rim.width / 2) * scale,
                         hole: (radius - rim.width / 2) * scale)
                }
            case .tile(let at, let half, let diamond, let fill, let rim):
                let code = Code.tile | (diamond ? Code.diamond : 0)
                disc(Self.float(at), colour(rim.ink, rim.opacity), radius: (half + rim.width) * scale, hole: -8, code: code)
                disc(Self.float(at), colour(fill, 1), radius: half * scale, hole: -8, code: code)
            case .area(let outline, let ink, let opacity):
                area(outline, colour(ink, opacity))
            case .box(let from, let to, let crossing):
                box(from, to, crossing: crossing, scale: scale, colour)
            }
        }
    }

    public var isEmpty: Bool { indices.isEmpty }

    static func float(_ v: Vec3) -> SIMD3<Float> { SIMD3(Float(v.x), Float(v.y), Float(v.z)) }

    private mutating func add(_ place: SIMD3<Float>, before: SIMD3<Float> = .zero, after: SIMD3<Float> = .zero,
                              _ colour: SIMD4<Float>, corner: SIMD2<Float> = .zero, size: Double = 0, code: Int) {
        places.append(place)
        self.before.append(before)
        self.after.append(SIMD4(after, 0))
        colours.append(colour)
        corners.append(corner)
        facts.append(SIMD2(Float(size), Float(code)))
    }

    private mutating func line(_ given: [SIMD3<Float>], _ colour: SIMD4<Float>, half: Double, round: Bool, onView: Bool = false) {
        // Two points in one place have no direction between them.
        var run: [SIMD3<Float>] = []
        for p in given where run.last != p { run.append(p) }
        guard run.count > 1 else { return }
        let closed = run.count > 3 && run.first == run.last
        if closed { run.removeLast() }
        let n = run.count, first = UInt32(places.count)
        for i in 0..<n {
            var code = Code.line | (onView ? Code.onView : 0)
            if !closed {
                if i == 0 { code |= Code.start }
                if i == n - 1 { code |= Code.end }
                if i == 1 { code |= Code.afterStart }
                if i == n - 2 { code |= Code.beforeEnd }
                if round { code |= Code.round }
            }
            let a = closed ? run[(i + n - 1) % n] : run[max(i - 1, 0)], b = closed ? run[(i + 1) % n] : run[min(i + 1, n - 1)]
            for side: Float in [1, -1] { add(run[i], before: a, after: b, colour, corner: SIMD2(side, 0), size: half, code: code) }
        }
        for i in 0..<(closed ? n : n - 1) {
            let a = first + UInt32(i * 2), b = first + UInt32(((i + 1) % n) * 2)
            indices += [a, a + 1, b, b, a + 1, b + 1]
        }
    }

    private mutating func disc(_ at: SIMD3<Float>, _ colour: SIMD4<Float>, radius: Double, hole: Double,
                               code: Int = Code.disc) {
        let first = UInt32(places.count)
        for corner in [SIMD2<Float>(-1, -1), SIMD2(1, -1), SIMD2(1, 1), SIMD2(-1, 1)] {
            add(at, before: SIMD3(Float(hole), 0, 0), colour, corner: corner, size: radius, code: code)
        }
        indices += [first, first + 1, first + 2, first, first + 2, first + 3]
    }

    private mutating func area(_ given: [Vec3], _ colour: SIMD4<Float>) {
        var outline = given
        if outline.count > 1, outline.first == outline.last { outline.removeLast() }
        guard outline.count > 2 else { return }
        let first = UInt32(places.count)
        for p in outline { add(Self.float(p), colour, code: Code.area) }
        // Cut flat along the way it faces (Newell), so a hollow one is not
        // filled across its hollow.
        var n = Vec3.zero
        for (i, a) in outline.enumerated() {
            let b = outline[(i + 1) % outline.count]
            n = n + a.cross(b)
        }
        let up = abs(n.x) < abs(n.y) ? Vec3(1, 0, 0) : Vec3(0, 1, 0)
        let u = n.cross(up).normalized, v = n.normalized.cross(u)
        for (a, b, c) in ModelerTriangulate.triangulate(outer: outline.map { ($0.dot(u), $0.dot(v)) }) {
            indices += [first + UInt32(a), first + UInt32(b), first + UInt32(c)]
        }
    }

    /// The canvas's rubber band: a blue line on a white one, washed faintly
    /// blue, unbroken left to right where it takes what is wholly inside,
    /// dashed right to left where it takes what it touches, as SketchUp draws
    /// it.
    private mutating func box(_ from: CGPoint, _ to: CGPoint, crossing: Bool, scale: Double,
                              _ colour: (ModelerMark.Ink, Double) -> SIMD4<Float>) {
        let low = SIMD2(Double(min(from.x, to.x)) + 0.5, Double(min(from.y, to.y)) + 0.5) * scale
        let high = SIMD2(Double(max(from.x, to.x)) - 0.5, Double(max(from.y, to.y)) - 0.5) * scale
        guard high.x > low.x, high.y > low.y else { return }
        func at(_ x: Double, _ y: Double) -> SIMD3<Float> { SIMD3(Float(x), Float(y), 0) }
        let round = [at(low.x, low.y), at(high.x, low.y), at(high.x, high.y), at(low.x, high.y)]
        let first = UInt32(places.count)
        for p in round { add(p, colour(.band, 0.14), code: Code.area | Code.onView) }
        indices += [first, first + 1, first + 2, first, first + 2, first + 3]
        line(round + [round[0]], colour(.white, 1), half: scale / 2, round: false, onView: true)
        guard crossing else {
            return line(round + [round[0]], colour(.band, 0.9), half: scale / 2, round: false, onView: true)
        }
        let dash = Float(4 * scale)
        for (a, b) in zip(round, round[1...] + [round[0]]) {
            let run = b - a, length = (run * run).sum().squareRoot()
            for start in stride(from: 0, to: length, by: dash * 2) {
                line([a + run * (start / length), a + run * (min(start + dash, length) / length)], colour(.band, 0.9),
                     half: scale / 2, round: false, onView: true)
            }
        }
    }
}
