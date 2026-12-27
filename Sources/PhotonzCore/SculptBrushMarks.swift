import Foundation

// MARK: - The marks of the brushes with a shape of their own
//
// Draw, inflate and the rest press with a round pad that fades to its edge.
// These press with a tool: a flat slab, a square strip, a blade, a row of
// teeth. Each is worked out in the brush's own frame, how far a point is
// along the stroke, across it and above it, so the mark turns with the
// stroke and its edges stay hard however it goes.

extension SculptBrush {
    /// Brushes that press with a shape, not a round pad.
    var isBlade: Bool {
        switch self {
        case .clayLayers, .clayStrips, .groove, .chisel, .rake, .polish, .trim: true
        default: false
        }
    }
}

extension SculptBrushRun.Frame {
    /// The brush set down on a surface facing `n`, the stroke going `travel`.
    /// A plane is kept from dab to dab and turns only slowly, or a brush that
    /// planes would follow every bump it is meant to take off; the way the
    /// stroke goes turns slowly too, so a rake's lines do not shake with the
    /// hand.
    mutating func take(plane n: SIMD3<Float>, _ brush: SculptBrush, along travel: SIMD3<Float>) {
        let holds: Float = brush == .polish || brush == .trim ? 0.6 : 0
        facing = facing * holds + n * (1 - holds)
        let l = sculptLength(facing)
        facing = l > 0 ? facing / l : n
        var way = heading * 0.7 + travel * 0.3
        if sculptDot(way, way) < 1e-6 { way = travel }
        way -= facing * sculptDot(way, facing)
        if sculptLength(way) < 1e-4 {
            // A click has no way to go: across the surface, level.
            way = sculptCross(abs(facing.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0), facing)
        }
        heading = way / max(sculptLength(way), 1e-9)
    }
}

extension SculptBrushRun {

    /// Where the point `pos` goes for one dab of a brush with a shape, doing
    /// `share` of a pass at `strength`. `height` is how far it stands above
    /// the average plane under the brush.
    func blade(at pos: SIMD3<Float>, _ frame: Frame, height: Float, share: Float, strength: Float) -> SIMD3<Float> {
        let n = frame.facing, sign: Float = stroke.invert ? -1 : 1
        let from = pos - frame.center
        let x = sculptDot(from, frame.heading) / radius
        let y = sculptDot(from, sculptCross(n, frame.heading)) / radius
        // How far out in the brush's own shape, 1 at its edge.
        let round = (x * x + y * y).squareRoot(), square = max(abs(x), abs(y)) / 0.78
        func fade(_ t: Float) -> Float { stroke.falloff.weight(t) }
        // Clay pressed on with a hard pad keeps the pad's edge, a triangle or
        // two wide: a softer one and crossing strokes melt into each other.
        func pad(_ t: Float, _ edge: Float) -> Float { stroke.falloff == .flat ? 1 - Self.step(edge, 1, t) : fade(t) }
        switch stroke.brush {
        case .clayLayers:
            // A slab laid on: everything under it up by the same, and what
            // lies under its plane filled. A round pad drawn along passes
            // over its middle for longer than over its sides: they are
            // pressed that much harder, or the top is a dome.
            let even = share < 1 ? 1 / max((1 - y * y).squareRoot(), 0.5) : 1
            let w = pad(round, 0.82) * (stroke.falloff == .flat ? even : 1)
            let fill = max(0, -height * sign) * min(1, w * share * 1.5)
            // Less goes on what already stands up under it, so scrubbing
            // over one place builds a mass and not a tower.
            let lays = max(0, 1 - max(0, height * sign) / (0.4 * radius))
            return n * (sign * (0.42 * radius * w * share * lays + fill) * strength)
        case .clayStrips:
            let w = pad(square, 0.86)
            let fill = max(0, -height * sign) * min(1, w * share * 3)
            return n * (sign * (0.4 * radius * w * share + fill) * strength)
        case .groove:
            let far = abs(y)
            let floor = 1 - Self.step(0.22, 0.4, far)
            let lip = Self.step(0.36, 0.5, far) * (1 - Self.step(0.5, 0.85, far))
            return n * (-sign * radius * (0.5 * floor - 0.1 * lip) * fade(abs(x)) * share * strength)
        case .rake:
            // Five teeth across, each cutting a line as wide as the gap.
            let tooth = max(0, cos(y * 2 * .pi / 0.36))
            return n * (-sign * 0.22 * radius * tooth * fade(round) * share * strength)
        case .chisel:
            // One chip: a flat floor that dips as it goes and stops at a wall.
            let floor = -0.4 * radius * strength * (0.1 + 0.9 * (x + 1) / 2)
            let level = sculptDot(from, n)
            let over = level * sign - floor
            return over > 0 && square < 1 ? n * (-sign * over * fade(square)) : .zero
        case .polish:
            return n * (-height * min(1, fade(round) * strength * share * 6))
        case .trim:
            let over = height * sign + 0.03 * radius
            return over > 0 ? n * (-sign * over * min(1, fade(round) * strength * share * 5)) : .zero
        default:
            return .zero
        }
    }

    /// 0 below `a`, 1 above `b`, easing between.
    private static func step(_ a: Float, _ b: Float, _ t: Float) -> Float {
        let u = max(0, min(1, (t - a) / (b - a)))
        return u * u * (3 - 2 * u)
    }

    // MARK: What a grab takes hold of

    /// Every point inside any of the brushes, whether or not the surface
    /// joins it to where the brush was put down: the back of an ear comes
    /// with its front.
    func everythingInside(_ edit: SculptEditMesh) -> [(Int, Int, Float)] {
        var out: [(Int, Int, Float)] = []
        let through = through
        for p in edit.positions.indices where !edit.deadPoint[p] {
            if let through {
                let at = edit.positions[p], w = stroke.falloff.weight(through.distance(at) / radius)
                if w > 0 { out.append((p, sculptLength(at - through.from) <= sculptLength(at - through.to) ? 0 : 1, w)) }
                continue
            }
            var best = radius, which = -1
            for (f, frame) in frames.enumerated() {
                let d = sculptLength(edit.positions[p] - frame.center)
                if d < best { (best, which) = (d, f) }
            }
            guard which >= 0 else { continue }
            let w = share(at: edit.positions[p])
            if w > 0 { out.append((p, which, w)) }
        }
        return out
    }

    /// How much of a grab a point takes that lies at `p` when it is picked up.
    /// Between two brushes side by side it takes some of each, more than
    /// either's own: the nearer one's alone would fold where they meet, and
    /// two dents pressed beside a middle would have a torn ridge between them.
    func share(at p: SIMD3<Float>) -> Float {
        if let through { return stroke.falloff.weight(through.distance(p) / radius) }
        var left: Float = 1
        for frame in frames { left *= 1 - stroke.falloff.weight(sculptLength(p - frame.center) / radius) }
        return 1 - left
    }

    /// The points within the radius of where each brush was put down, going
    /// by the surface: a shut mouth's other lip is far away. Also those whose
    /// way there is longer than it looks, a fold between.
    func alongTheSurface(_ edit: SculptEditMesh) -> (points: [(Int, Int, Float)], long: Set<Int>) {
        var far: [Int: (Float, Int)] = [:]
        var todo = SculptNearest()
        for (f, frame) in frames.enumerated() {
            let d = sculptLength(edit.positions[frame.seed] - frame.center)
            if let was = far[frame.seed], was.0 <= d { continue }
            far[frame.seed] = (d, f)
            todo.push(d, frame.seed)
        }
        while let (d, p) = todo.pop() {
            guard let (now, f) = far[p], d <= now else { continue }
            for q in edit.neighbours(p) {
                // Going from point to point zigzags, up to a seventh
                // further than the surface is.
                let next = d + sculptLength(edit.positions[q] - edit.positions[p]) * 0.86
                guard next < radius, next < far[q]?.0 ?? .infinity else { continue }
                far[q] = (next, f)
                todo.push(next, q)
            }
        }
        var out: [(Int, Int, Float)] = [], long: Set<Int> = []
        for (p, v) in far.sorted(by: { $0.key < $1.key }) {
            let straight = sculptLength(edit.positions[p] - frames[v.1].center)
            let w = stroke.falloff.weight(max(v.0, straight) / radius)
            guard w > 0 else { continue }
            if v.0 > straight * 1.05 { long.insert(p) }
            out.append((p, v.1, w))
        }
        return (out, long)
    }
}

/// A heap: the nearest first.
struct SculptNearest {
    private var all: [(Float, Int)] = []

    mutating func push(_ d: Float, _ p: Int) {
        all.append((d, p))
        var i = all.count - 1
        while i > 0, all[i].0 < all[(i - 1) / 2].0 {
            all.swapAt(i, (i - 1) / 2)
            i = (i - 1) / 2
        }
    }

    mutating func pop() -> (Float, Int)? {
        guard let first = all.first else { return nil }
        let last = all.removeLast()
        guard !all.isEmpty else { return first }
        all[0] = last
        var i = 0
        while true {
            var low = i
            for c in [2 * i + 1, 2 * i + 2] where c < all.count && all[c].0 < all[low].0 { low = c }
            if low == i { break }
            all.swapAt(i, low)
            i = low
        }
        return first
    }
}
