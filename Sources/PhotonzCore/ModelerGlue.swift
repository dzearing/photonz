import CoreGraphics
import Foundation

/// How far what is drawn over a model runs ahead of or behind the model while
/// the view moves (`what-is-selected-stays-glued-to-the-model-while`), read
/// off a film of the window.
///
/// A green model with blue picks, red measurements and white dots on it is
/// filmed through a gesture; then the same camera poses are filmed again one
/// at a time, at rest, where both are right. Each moving frame is matched
/// against those: the pose its model is in, and the pose its marks are in.
/// Glued, the two are one pose; drifting, they are not, and the points of the
/// model projected through both say by how much.
public enum ModelerGlueMark: String, CaseIterable, Hashable, Codable, Sendable {
    /// In the accent: picked and hovered edges, points and faces.
    case picks
    /// In the redline red: a size, a snap mark, what is being drawn.
    case measure
    /// Ringed in white: a cage's points, a solid's corners.
    case dots
    /// The view cube.
    case cube
}

/// One frame of the film, as the few numbers it is matched by.
public struct ModelerGlueFrame: Equatable, Sendable {
    /// The model's green, summed in cells.
    public var model: [Float]
    /// The view cube's corner of the view, in finer cells.
    public var cube: [Float]
    /// Each mark's colour the way the model's green is, where there is any.
    public var marks: [ModelerGlueMark: [Float]]

    /// Reads a BGRA picture of `width` by `height` pixels, one a point.
    /// `view` is the part of it holding the model, `cube` the view cube's.
    public init(bgra: UnsafeRawBufferPointer, bytesPerRow: Int, width: Int, height: Int, view: CGRect, cube: CGRect) {
        let all = CGRect(x: 0, y: 0, width: width, height: height)
        let view = view.intersection(all).integral, box = cube.intersection(all).integral
        let cell = 4
        let across = view.isNull ? 0 : Int(view.width) / cell, down = view.isNull ? 0 : Int(view.height) / cell
        var model = [Float](repeating: 0, count: across * down)
        // Blue, red and white, one after another.
        let cells = across * down
        var inks = [Float](repeating: 0, count: cells * 3)
        var sums = [0, 0, 0]
        let left = view.isNull ? 0 : Int(view.minX), top = view.isNull ? 0 : Int(view.minY)
        model.withUnsafeMutableBufferPointer { model in
            inks.withUnsafeMutableBufferPointer { inks in
                for y in 0..<(down * cell) {
                    let row = (top + y) * bytesPerRow
                    for x in 0..<(across * cell) {
                        let at = row + (left + x) * 4
                        let b = Int(bgra[at]), g = Int(bgra[at + 1]), r = Int(bgra[at + 2])
                        let green = g - max(r, b)
                        let place = (y / cell) * across + x / cell
                        if green > 24 { model[place] += Float(green) }
                        let blue = b - max(r, g), red = r - max(g, b), white = min(r, min(g, b))
                        let kind: Int, weight: Int
                        if blue > 20 { (kind, weight) = (0, blue) }
                        else if red > 40 { (kind, weight) = (1, red) }
                        else if white > 110 { (kind, weight) = (2, white - 110) }
                        else { continue }
                        // Shared between the four cells round it: a thin line
                        // whole in one cell steps as it crosses to the next.
                        let fx = max((Float(x) + 0.5) / Float(cell) - 0.5, 0), fy = max((Float(y) + 0.5) / Float(cell) - 0.5, 0)
                        let cx = min(Int(fx), across - 1), cy = min(Int(fy), down - 1)
                        let nx = min(cx + 1, across - 1), ny = min(cy + 1, down - 1)
                        let tx = fx - Float(cx), ty = fy - Float(cy), w = Float(weight), first = kind * cells
                        inks[first + cy * across + cx] += w * (1 - tx) * (1 - ty)
                        inks[first + cy * across + nx] += w * tx * (1 - ty)
                        inks[first + ny * across + cx] += w * (1 - tx) * ty
                        inks[first + ny * across + nx] += w * tx * ty
                        sums[kind] += weight
                    }
                }
            }
        }
        self.model = Self.softened(model, across: across, down: down)
        marks = [:]
        for (k, mark) in [ModelerGlueMark.picks, .measure, .dots].enumerated() where sums[k] > 2_000 {
            marks[mark] = Self.softened(Array(inks[(k * cells)..<((k + 1) * cells)]), across: across, down: down)
        }
        let fine = 3
        let cubeAcross = box.isNull ? 0 : Int(box.width) / fine, cubeDown = box.isNull ? 0 : Int(box.height) / fine
        var small = [Float](repeating: 0, count: cubeAcross * cubeDown)
        for y in 0..<(cubeDown * fine) {
            let row = (Int(box.minY) + y) * bytesPerRow
            for x in 0..<(cubeAcross * fine) {
                let at = row + (Int(box.minX) + x) * 4
                small[(y / fine) * cubeAcross + x / fine] += Float(Int(bgra[at]) + Int(bgra[at + 1]) + Int(bgra[at + 2]))
            }
        }
        self.cube = small
    }

    /// The cells blurred over about thirty points and every third kept: an
    /// edge moving through sharp cells steps from one to the next, and a frame
    /// between two poses would match neither.
    private static func softened(_ cells: [Float], across: Int, down: Int) -> [Float] {
        guard across > 6, down > 6 else { return cells }
        var from = cells, to = cells
        /// A run of five averaged along each line, twice each way.
        func pass(lines: Int, length: Int, line: Int, step: Int) {
            from.withUnsafeBufferPointer { a in
                to.withUnsafeMutableBufferPointer { b in
                    for l in 0..<lines {
                        let start = l * line
                        var sum: Float = 0
                        for i in 0..<min(2, length) { sum += a[start + i * step] }
                        for i in 0..<length {
                            if i + 2 < length { sum += a[start + (i + 2) * step] }
                            if i > 2 { sum -= a[start + (i - 3) * step] }
                            b[start + i * step] = sum / 5
                        }
                    }
                }
            }
            swap(&from, &to)
        }
        for _ in 0..<3 {
            pass(lines: down, length: across, line: across, step: 1)
            pass(lines: across, length: down, line: 1, step: across)
        }
        var out: [Float] = []
        out.reserveCapacity((across / 3 + 1) * (down / 3 + 1))
        for y in stride(from: 1, to: down, by: 3) {
            for x in stride(from: 1, to: across, by: 3) { out.append(from[y * across + x]) }
        }
        return out
    }
}

/// The poses of a gesture filmed at rest, in order along it, and what a moving
/// frame is matched against.
public struct ModelerGlueTrack: Sendable {
    /// Where a frame lies along the poses: between `index` and the next, `t`
    /// of the way.
    public struct Place: Equatable, Sendable {
        public var index: Int
        public var t: Double
        /// How unlike that pose the frame still is, against how unlike the
        /// poses are from one another: near 0 is the very pose.
        public var misfit: Double

        public init(index: Int, t: Double, misfit: Double) {
            self.index = index
            self.t = t
            self.misfit = misfit
        }

        /// A value each pose has, at this place.
        public func value(_ values: [CGPoint]) -> CGPoint? {
            guard values.indices.contains(index) else { return nil }
            guard values.indices.contains(index + 1) else { return values[index] }
            let a = values[index], b = values[index + 1]
            return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        }
    }

    public var poses: [ModelerGlueFrame]

    public init(poses: [ModelerGlueFrame]) { self.poses = poses }

    /// The pose the model of `frame` is in; nil where no model is seen, which
    /// is told by its green.
    public func model(_ frame: ModelerGlueFrame) -> Place? {
        guard frame.model.contains(where: { $0 > 0 }) else { return nil }
        return Self.place(frame.model, among: poses.map(\.model))
    }

    /// The pose `mark` is in; nil where the frame, or every pose, has none.
    public func mark(_ mark: ModelerGlueMark, _ frame: ModelerGlueFrame) -> Place? {
        if mark == .cube { return Self.place(frame.cube, among: poses.map(\.cube)) }
        guard let own = frame.marks[mark] else { return nil }
        // A pose the mark is out of sight in, behind the model or off the
        // view, has none of its colour.
        guard poses.contains(where: { $0.marks[mark] != nil }) else { return nil }
        let none = [Float](repeating: 0, count: own.count)
        return Self.place(own, among: poses.map { $0.marks[mark] ?? none })
    }

    /// The nearest point to `x` on the line through `poses` in order.
    static func place(_ x: [Float], among poses: [[Float]]) -> Place? {
        guard !x.isEmpty, poses.count > 1, poses.allSatisfy({ $0.count == x.count }) else { return nil }
        var best = Place(index: 0, t: 0, misfit: .infinity)
        for i in 0..<(poses.count - 1) {
            let (dot, run, off) = products(x, poses[i], poses[i + 1])
            let t = run > 0 ? min(max(dot / run, 0), 1) : 0
            let left = off - 2 * t * dot + t * t * run
            if left < best.misfit { best = Place(index: i, t: t, misfit: left) }
        }
        let (_, span, _) = products(x, poses[0], poses[poses.count - 1])
        let half = products(x, poses[0], poses[poses.count / 2]).run
        best.misfit = (max(best.misfit, 0) / max(span, half, 1e-9)).squareRoot()
        return best
    }

    /// (x - a)·(b - a), (b - a)·(b - a) and (x - a)·(x - a).
    private static func products(_ x: [Float], _ a: [Float], _ b: [Float]) -> (dot: Double, run: Double, off: Double) {
        var dot: Float = 0, run: Float = 0, off: Float = 0
        x.withUnsafeBufferPointer { x in
            a.withUnsafeBufferPointer { a in
                b.withUnsafeBufferPointer { b in
                    for i in 0..<x.count {
                        let d = x[i] - a[i], r = b[i] - a[i]
                        dot += d * r
                        run += r * r
                        off += d * d
                    }
                }
            }
        }
        return (Double(dot), Double(run), Double(off))
    }
}

/// The gap of one kind of mark over a gesture, in points.
public struct ModelerGlueReading: Equatable, Sendable {
    public var mark: ModelerGlueMark
    /// One a moving frame, in order.
    public var gaps: [Double]

    public init(mark: ModelerGlueMark, gaps: [Double]) {
        self.mark = mark
        self.gaps = gaps
    }

    public var worst: Double { gaps.max() ?? 0 }
    public var typical: Double { gaps.sorted()[safe: gaps.count / 2] ?? 0 }
    public func over(_ points: Double) -> Int { gaps.filter { $0 >= points }.count }

    /// Under `points` in every frame, with frames to say so.
    public func holds(within points: Double) -> Bool { !gaps.isEmpty && worst < points }

    public var summary: String {
        gaps.isEmpty ? "\(mark.rawValue) never seen, so not measured" : String(format: "%@ off the model by at most %.2f pt, typically %.2f, 1 pt or more in %d of %d frames",
               mark.rawValue, worst, typical, over(1), gaps.count)
    }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
