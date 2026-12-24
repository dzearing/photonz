import Foundation

// MARK: - Texturing: scales, bark, cloth and the rest
//
// The brush that covers an area with a surface instead of leaving one mark
// (`SculptTextureKind`). Most are made of seats: places on the surface, each
// with a way it faces and a way it points, grown outward from the first in
// rows the way a reptile's scales sit, so they follow the form and never
// repeat a picture. Grain is noise.
//
// The surface is kept as it was under the stroke (`rest`), and how high each
// point stands is worked out from the seats near it, so dabs that overlap do
// not pile up and a stroke can go back over itself. A dab lays the surface
// flat again under it, makes its triangles fine enough, seats what is newly
// covered and raises it.

extension SculptBrush {
    /// Covers an area with skin.
    public var isSkin: Bool {
        switch self {
        case .texturing, .scales, .pebbles, .wrinkles, .grain: true
        default: false
        }
    }

    /// Grows pieces of its own out of the surface.
    public var grows: Bool { self == .horn || self == .spikes }
}

struct SculptHide {
    /// One scale, pebble or fold.
    struct Seat {
        var at: SIMD3<Float>
        /// Which way it faces, points, and lies across.
        var up: SIMD3<Float>, along: SIMD3<Float>, across: SIMD3<Float>
        var size: Float
        /// -1 to 1, its own.
        var luck: Float
        /// How far the skin covers where it sits: at the rim of the area
        /// they lie lower.
        var cover: Float = 1
        /// Which of its neighbours have not been looked for yet.
        var wanted: UInt8 = 0b1111_1111
        /// How its top leans, along and across.
        var tilt = SIMD2<Float>.zero
        /// How many times longer than wide it is.
        var long: Float = 1
    }

    let kind: SculptTextureKind
    private let weave: SculptTextureKind.Weave
    let depth: Float
    let vary: Float
    let seed: UInt32
    /// How many times wider than usual a scale is: a belly's plates.
    let wide: Float
    private(set) var seats: [Seat] = []
    private var waiting: [Int] = []
    private var rest: [SIMD3<Float>] = []
    private var way: [SIMD3<Float>] = []
    private var cover: [Float] = []
    /// How hard it was pressed there: the sum of what each dab that reached
    /// it pressed, and of how near they were.
    private var pressed: [SIMD2<Float>] = []
    private(set) var laid: [Int] = []
    /// Of a row, what lay under the brush itself.
    private var inside = Set<Int>()
    /// The way the hand has been going lately, on each mirrored side, with
    /// where it was last and how the newest course there runs.
    private var headings: [(way: SIMD3<Float>, at: SIMD3<Float>, course: SIMD3<Float>?)] = []
    /// How long the triangles under it are: nothing it makes is narrower.
    private var step: Float = 0
    /// The edges of what it goes round, thinned for how big and which way
    /// the skin lies near them, and whole for where it stops.
    private var rims: Set<Int> = []
    private var rimAt: [SIMD3<Float>] = []
    private var rimSize: Float = 0
    private var rimBins: SculptBins?, rimWhole: SculptBins?, rimClimbed: SculptBins?
    /// The edges of everything it goes round, soft skin too, which no seat
    /// may crowd: half a pebble looks broken off.
    private var rimAny: SculptBins?
    /// Points found with no room for another seat: seats are only ever added,
    /// so they are not asked again at every dab.
    private var full: [Bool] = []
    /// Points a dab laid flat, while it is at work.
    private var lowered: [Bool] = []
    /// How fine the triangles were asked to be where each point lies: small
    /// scales need finer ones than large.
    private var fine: [Float] = []
    /// A stroke laid in one go is raised once, at its end: nobody sees it
    /// between dabs, and flat ground is quicker to work on.
    var waits = false
    /// Pebbles under a brush no wider than one or so: a single row of plates,
    /// each as wide as the brush, the way they line a lip or a snout. Half
    /// its width; 0 for skin that covers an area.
    private let row: Float
    /// One touch of the brush: a round plate as wide as it.
    private let isDisc: Bool
    /// Lies over skin laid before instead of round it.
    private let isOver: Bool
    /// Pebbles: 0 round beads to 1 flat plates with a fine crack between.
    private let flat: Float
    /// A row's plates drawn to a point this way, like the studs on a brow.
    private let lean: SIMD3<Float>?
    /// How far they are drawn to it, 0 plates to 1 a point.
    private let point: Float
    /// Lines worn across each plate of a row.
    private let flutes: Float
    /// How far a stud's back runs out into the skin it grows from.
    private let root: Float

    init(_ stroke: SculptStroke) {
        kind = stroke.texturing ?? .scales
        vary = Float(stroke.shape.vary ?? 0.5)
        seed = UInt32(truncatingIfNeeded: stroke.shape.seed ?? 1)
        let sign: Float = stroke.invert ? -1 : 1
        wide = stroke.isRow ? 1 : max(0.2, Float(stroke.shape.wide ?? 1))
        isDisc = stroke.path.count == 1
        row = stroke.isRow ? Float(stroke.radius) : 0
        isOver = stroke.shape.over ?? false
        flat = Float(max(0, min(1, stroke.shape.flat ?? 0)))
        lean = stroke.shape.lean.map { SIMD3<Float>(Float($0.x), Float($0.y), Float($0.z)) }.flatMap { sculptLength($0) > 0 ? $0 / sculptLength($0) : nil }
        point = Float(max(0, min(1, stroke.shape.point ?? (lean == nil ? 0 : 1))))
        flutes = Float(stroke.shape.flutes ?? 0)
        root = Float(max(0, min(1, stroke.shape.root ?? SculptShape.root)))
        weave = kind.weave(wide: wide)
        depth = sign * weave.depth * Float(stroke.strength)
    }

    /// How many triangles stand along one of a row, or across it.
    static let rowFineness = 22.0

    /// How far past the brush one of a row reaches, in the brush's own radii:
    /// a stud's point and its skirt, and an outline that wanders out.
    private var over: Float {
        guard row > 0 else { return 1 }
        return (point > 0 ? max(1 + 0.32 * point, 1 + Self.skirt * root) : 1) + 0.12 * vary
    }

    /// How far a grown stud's foot runs out past it, in its own sizes.
    private static let skirt: Float = 0.4

    /// Skin laid before, which this goes round.
    private func isTaken(_ edit: SculptEditMesh, _ p: Int) -> Bool { !isOver && edit.isSkinned(p) }

    private func isLaid(_ p: Int) -> Bool { p < cover.count && cover[p] > 0 }

    /// The skin put down round each of `spots`, `size` big there.
    mutating func dab(_ edit: inout SculptEditMesh, _ spots: [(center: SIMD3<Float>, seed: Int, along: SIMD3<Float>)], radius: Float,
                      falloff: SculptFalloff, size: Float, pressure: Float = 1, target: Float,
                      between: ((inout SculptEditMesh) -> Void)? = nil) {
        let radius = radius * over
        let margin = radius + size * (kind == .scales || kind == .pebbles ? 1.6 : weave.margin)
        step = target
        if weave.isRegular { head(spots.map { ($0.center, $0.along) }, afresh: radius * 3) }
        for (i, spot) in spots.enumerated() {
            if i > 0 { between?(&edit) }
            let near = edit.within(margin, of: spot.center, from: spot.seed)
            let fresh = near.filter { !isLaid($0) && !isTaken(edit, $0) && sculptLength(edit.positions[$0] - spot.center) < radius }
            // Flat again, so triangles are remade and faced on the surface
            // itself and never on the skin.
            var down: [Int] = []
            for p in near where !waits && isLaid(p) {
                edit.place(p, at: rest[p])
                lowered[p] = true
                down.append(p)
            }
            defer { for p in down { lowered[p] = false } }
            let before = edit.positions.count
            if !fresh.isEmpty { edit.refine(edit.withRing(fresh), detail: target, curved: true) }
            let count = edit.positions.count
            makeRoom(count)
            guard let hub = edit.deadPoint[spot.seed] ? edit.nearest(to: spot.center) : spot.seed else { continue }
            let now = edit.within(margin, of: spot.center, from: hub)
            // A point made on an edge of what is covered already is covered
            // as its ends are, or it would be left behind as a pit.
            for p in before..<count where !edit.deadPoint[p] && !isTaken(edit, p) {
                var sum: Float = 0, n: Float = 0, press = SIMD2<Float>.zero
                for q in edit.neighbours(p) where q < before {
                    sum += cover[q]
                    press += pressed[q]
                    n += 1
                }
                guard sum > 0 else { continue }
                cover[p] = sum / n
                pressed[p] = press / n
                rest[p] = edit.positions[p]
                way[p] = edit.reading { Self.facing($0, p) }
                fine[p] = target
                laid.append(p)
            }
            var newly: [Int] = []
            for p in now where !isTaken(edit, p) {
                let out = sculptLength(edit.positions[p] - spot.center) / radius
                let w = row > 0 ? (out < 1 ? 1 : 0) : falloff.weight(max(0, out - 0.55) / 0.45)
                let was = cover[p]
                guard w > 0 || was > 0 else { continue }
                // One that came into reach only when the others were lowered
                // still stands raised: where it rests is known already.
                if waits || was == 0 || p >= before || lowered[p] { rest[p] = edit.positions[p] }
                if was == 0 { newly.append(p) }
                cover[p] = max(was, w)
                if w > 0 {
                    if row > 0, out * over < 1 { inside.insert(p) }
                    fine[p] = min(fine[p], target)
                    let near = max(0.02, 1 - out * out)
                    pressed[p] += SIMD2(pressure * near, near)
                }
            }
            laid += newly
            let ways = edit.reading { r in sculptMap(newly.count, least: 256) { Self.facing(r, newly[$0]) } }
            for (i, p) in newly.enumerated() { way[p] = ways[i] }
            for i in seats.indices where seats[i].cover < 1 {
                let out = sculptLength(seats[i].at - spot.center) / radius
                if out < 1 { seats[i].cover = max(seats[i].cover, min(1, 0.3 + falloff.weight(max(0, out - 0.55) / 0.45))) }
            }
            // One of a row keeps its place and its size, and only sinks to
            // what it stands against.
            if crowds { findRims(edit, now, size: size) } else if row > 0, !isOver { findRims(edit, now, size: max(target * 3, row * 0.2) / Self.sinks) }
            if kind.isSeated { seat(now.filter { cover[$0] > 0.02 }, spot: spot, side: i, size: size) }
            // What was lowered at the rim may rest a little out of reach:
            // left out, it would stay down as a slot along the brush's rim.
            if waits { continue }
            for p in now { lowered[p] = false }
            raise(&edit, now.filter { cover[$0] > 0 } + down.filter { lowered[$0] && !edit.deadPoint[$0] }.sorted())
        }
    }

    /// Room for what is kept of each of `count` points. Asked for as the brush
    /// is put down: on a million points it is most of a frame.
    mutating func makeRoom(_ count: Int) {
        guard rest.count < count else { return }
        rest += [SIMD3<Float>](repeating: .zero, count: count - rest.count)
        way += [SIMD3<Float>](repeating: .zero, count: count - way.count)
        cover += [Float](repeating: 0, count: count - cover.count)
        pressed += [SIMD2<Float>](repeating: .zero, count: count - pressed.count)
        full += [Bool](repeating: false, count: count - full.count)
        lowered += [Bool](repeating: false, count: count - lowered.count)
        fine += [Float](repeating: .infinity, count: count - fine.count)
    }

    /// Raises everything laid flat so far.
    mutating func raiseAll(_ edit: inout SculptEditMesh) {
        guard waits else { return }
        laid = laid.filter { !edit.deadPoint[$0] }.sorted()
        raise(&edit, laid)
        // What is laid next goes round this. Grain lies over anything.
        guard kind != .grain, !isOver else { return }
        func stands(_ p: Int) -> Float { sculptLength(edit.positions[p] - rest[p]) }
        let most = row > 0 ? laid.map(stands).max() ?? 0 : 0
        guard point > 0, row > 0, root > 0 else {
            guard row > 0 else { return edit.keepSkin(laid.filter { cover[$0] > 0.35 }, firm: false) }
            // A row takes its plates and the cracks between them. Ground the
            // brush crossed with no plate on it is bare still.
            func rises(_ p: Int) -> Bool { sculptDot(edit.positions[p] - rest[p], way[p]) > most * 0.04 }
            let up = laid.filter(rises), near = max(step * 2, row * 0.12)
            let plates = SculptBins(up.map { rest[$0] }, cell: near)
            let cracks = laid.filter { p in
                inside.contains(p) && !rises(p) && plates.any(near: rest[p]) { sculptLength(rest[up[$0]] - rest[p]) < near }
            }
            return edit.keepSkin(up + cracks, firm: true)
        }
        // It climbs the foot of a stud, as skin does round a claw.
        let foot = most * 0.32 * root
        edit.keepSkin(laid.filter { stands($0) > foot }, firm: true, climbed: true)
    }

    /// The way a point faces, evened with its neighbours', so skin over a
    /// crease does not fan apart.
    private static func facing(_ r: SculptReader, _ p: Int) -> SIMD3<Float> {
        var n = r.normal(at: p) * 2
        r.eachNeighbour(p) { q in n += r.normal(at: q) }
        let l = sculptLength(n)
        return l > 0 ? n / l : SIMD3(0, 1, 0)
    }

    // MARK: Beside what is there

    /// Whether these gather where they meet a horn or skin laid before:
    /// smaller toward its edge and drawn out along it.
    private var crowds: Bool { (kind == .pebbles || kind == .scales) && row == 0 && !isOver }

    /// Notes the edge of what this goes round, near the brush.
    private mutating func findRims(_ edit: SculptEditMesh, _ points: [Int], size: Float) {
        guard !edit.skinned.isEmpty else { return }
        if rimBins == nil {
            (rimBins, rimWhole) = (SculptBins([], cell: size * Self.crowding), SculptBins([], cell: size * Self.sinks))
            rimClimbed = SculptBins([], cell: size)
            rimAny = SculptBins([], cell: size * Self.room * 1.6)
            rimSize = size
        }
        for p in points where isTaken(edit, p) && !rims.contains(p) && edit.neighbours(p).contains(where: { !isTaken(edit, $0) }) {
            rims.insert(p)
            let at = edit.positions[p], i = rimAt.count
            rimAt.append(at)
            if !edit.isClimbed(p) { rimAny?.add(i, at: at) }
            guard edit.isFirm(p) else { continue }
            if edit.isClimbed(p) { rimClimbed?.add(i, at: at) } else { rimWhole?.add(i, at: at) }
            if rimBins?.any(near: at, { sculptLength(rimAt[$0] - at) < size * 0.2 }) == false { rimBins?.add(i, at: at) }
        }
    }

    /// How many of its own lengths off an edge it starts to gather.
    private static let crowding: Float = 3.5
    /// And how near it sinks into the groove along it.
    private static let sinks: Float = 0.3

    /// How far in from an edge one sits at least, in its own sizes: its
    /// neighbours grow over a place too narrow for one.
    private static let room: Float = 0.36

    /// Whether one `size` big has the room to sit at `q`.
    private func fits(_ q: SIMD3<Float>, _ size: Float) -> Bool {
        let least = size * Self.room
        return row > 0 || !(rimAny?.any(near: q) { sculptLength(rimAt[$0] - q) < least } ?? false)
    }

    /// How far up it stands at `p`, 0 in the groove along an edge. Up the
    /// foot of a stud it thins out and is never quite gone.
    private func rising(_ p: SIMD3<Float>, _ size: Float) -> Float {
        guard let rimWhole else { return 1 }
        let sinks = size * Self.sinks
        var best = sinks, second = Float.infinity, one = -1, two = -1
        rimWhole.each(near: p) { i in
            let d = sculptLength(rimAt[i] - p)
            if d < best { (second, two, best, one) = (best, one, d, i) } else if d < second { (second, two) = (d, i) }
        }
        // To the line through the nearest two: from point to point the
        // groove along it would be scalloped.
        if two >= 0, one >= 0 {
            let a = rimAt[one], e = rimAt[two] - a, l2 = sculptDot(e, e)
            if l2 > 0 { best = min(best, sculptLength(p - a - e * max(0, min(1, sculptDot(p - a, e) / l2)))) }
        }
        let t = best / sinks
        var up = size
        rimClimbed?.each(near: p) { i in up = min(up, sculptLength(rimAt[i] - p)) }
        return t * (2 - t) * (0.25 + 0.75 * up / size)
    }

    /// How near the edge of what it goes round `q` is, 1 at it to 0 where it
    /// takes no notice, and which way the edge lies.
    private func crowd(_ q: SIMD3<Float>, _ size: Float) -> (share: Float, to: SIMD3<Float>)? {
        guard row == 0, let rimBins else { return nil }
        var best = size * Self.crowding, at: SIMD3<Float>?
        rimBins.each(near: q) { i in
            let d = sculptLength(rimAt[i] - q)
            if d < best { (best, at) = (d, rimAt[i]) }
        }
        guard let at else { return nil }
        let t = 1 - best / (size * Self.crowding)
        return (t * t * (3 - 2 * t), at - q)
    }

    // MARK: Seating

    /// Follows the hand on each side; one put down `afresh` far from where it
    /// was begins its courses anew.
    private mutating func head(_ spots: [(at: SIMD3<Float>, along: SIMD3<Float>)], afresh: Float) {
        if headings.count != spots.count { headings = spots.map { (.zero, $0.at, nil) } }
        for (i, spot) in spots.enumerated() {
            if sculptLength(headings[i].at - spot.at) > afresh { headings[i] = (.zero, spot.at, nil) }
            headings[i].way = headings[i].way * 0.6 + spot.along * 0.4
            headings[i].at = spot.at
        }
    }

    private mutating func seat(_ points: [Int], spot: (center: SIMD3<Float>, seed: Int, along: SIMD3<Float>), side: Int, size: Float) {
        guard !points.isEmpty else { return }
        if row > 0 { return line(points, spot: spot, size: size) }
        let heading = weave.isRegular ? headings[side].way : .zero, began = seats.count
        defer { if weave.isRegular, seats.count > began { headings[side].course = seats[seats.count - 1].along } }
        let ground = SculptBins(points.map { rest[$0] }, cell: size * 0.5)
        var taken = SculptBins([], cell: size * max(weave.apart.x, weave.apart.y) * 1.2)
        for (i, s) in seats.enumerated() where sculptLength(s.at - spot.center) < size * 12 + sculptLength(rest[points[0]] - spot.center) + size * 4 {
            taken.add(i, at: s.at)
        }
        func isClear(_ q: SIMD3<Float>, _ s: Float, least: Float) -> Bool {
            !taken.any(near: q) { i in
                let o = seats[i], d = q - o.at, mean = (o.size + s) / 2
                let x = sculptDot(d, o.along) / (weave.apart.x * mean * o.long), y = sculptDot(d, o.across) / (weave.apart.y * mean), z = sculptDot(d, o.up) / mean
                return x * x + y * y + z * z < least * least
            }
        }
        /// How big one is at `q`.
        func local(_ q: SIMD3<Float>) -> Float { size * (1 - 0.42 * (crowd(q, size)?.share ?? 0)) }
        /// The point of the surface nearest `q`, `reach` away at most.
        func land(_ q: SIMD3<Float>, _ reach: Float) -> Int? {
            var best = reach * reach, which: Int?
            ground.each(near: q) { k in
                let d = rest[points[k]] - q, l = sculptDot(d, d)
                if l < best { (best, which) = (l, points[k]) }
            }
            return which
        }
        func add(_ p: Int, _ along: SIMD3<Float>, at q: SIMD3<Float>) {
            // On the surface, not on the nearest of its points.
            let up = way[p], on = q - up * sculptDot(q - rest[p], up)
            guard fits(on, local(q)) else { return }
            var u = along - up * sculptDot(along, up)
            if sculptLength(u) < 1e-4 { u = sculptCross(abs(up.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0), up) }
            u /= max(sculptLength(u), 1e-9)
            let luck = SculptNoise.luck(UInt32(truncatingIfNeeded: seats.count), seed), other = SculptNoise.luck(UInt32(truncatingIfNeeded: seats.count), seed &+ 77)
            let turn = other * vary * weave.turn
            let side = sculptCross(up, u), way = u * cos(turn) + side * sin(turn)
            // Pebbles come in patches, some small and some large.
            let patch = kind == .pebbles ? SculptNoise.smooth(q / (size * 7), seed &+ 13) * vary * 0.45 : 0
            let near = crowd(q, size), own = local(q) * (1 + luck * vary * weave.luck + patch)
            seats.append(Seat(at: on, up: up, along: way, across: sculptCross(up, way), size: own, luck: luck))
            seats[seats.count - 1].cover = min(1, 0.3 + cover[p])
            seats[seats.count - 1].tilt = tilt(seats.count - 1)
            if kind == .pebbles, wide == 1, let near {
                // Drawn out along the edge, as skin pushed up against it is.
                let run = sculptCross(up, near.to), l = sculptLength(run)
                if l > 1e-9 {
                    seats[seats.count - 1].along = run / l
                    seats[seats.count - 1].across = sculptCross(up, run / l)
                    seats[seats.count - 1].long = 1 + 0.9 * near.share
                }
            }
            taken.add(seats.count - 1, at: on)
            let looks = wide <= 1.5 ? min(6, weave.steps.count) : weave.steps.count
            seats[seats.count - 1].wanted = UInt8((1 << looks) - 1)
            waiting.append(seats.count - 1)
        }
        /// Courses go on as the one beside them does, coming round slowly to
        /// the way the hand goes; never back on themselves nor across.
        func onward(_ along: SIMD3<Float>) -> SIMD3<Float> {
            guard weave.isRegular else { return spot.along * 0.3 + along * 0.7 }
            let with = sculptDot(heading, along), l = sculptLength(heading)
            guard l > 0, abs(with) > 0.6 * l else { return along }
            return along * 0.45 + heading * (0.55 * (with < 0 ? -1 : 1) / l)
        }
        /// Where one in a course goes: between where each of those already
        /// there says, so that what does not fit on a round form is shared
        /// out and no course breaks.
        func settled(_ q: SIMD3<Float>, _ s: Float) -> SIMD3<Float> {
            guard weave.isRegular else { return q }
            var sum = SIMD3<Float>.zero, n: Float = 0
            taken.each(near: q) { i in
                let o = seats[i], d = q - o.at, x = sculptDot(d, o.along) / (weave.pace.x * o.size), y = sculptDot(d, o.across) / (weave.pace.y * o.size)
                for step in weave.steps {
                    let dx = x - step.x, dy = y - step.y
                    guard dx * dx + dy * dy < 0.16 else { continue }
                    sum += q - o.along * (dx * weave.pace.x * o.size) - o.across * (dy * weave.pace.y * o.size)
                    n += 1
                }
            }
            return n > 0 ? sum / n : q
        }
        func grow() {
            // Outward row by row: the oldest first.
            var next = 0, later: [Int] = []
            while next < waiting.count {
                let i = waiting[next]
                next += 1
                for k in weave.steps.indices where seats[i].wanted & (1 << k) != 0 {
                    let s = seats[i]
                    let step = weave.steps[k]
                    let sway = weave.jitter == 0 ? 0 : vary * weave.jitter * SculptNoise.luck(UInt32(truncatingIfNeeded: i * 6 + k), seed &+ 5)
                    // The first ones were only ever moved sideways.
                    let slide = weave.jitter > 0.25 ? vary * weave.jitter * 0.7 * SculptNoise.luck(UInt32(truncatingIfNeeded: i * 6 + k), seed &+ 7) : 0
                    let next = (s.size + local(s.at)) / 2
                    let q = settled(s.at + s.along * ((step.x + slide) * weave.pace.x * next * s.long) + s.across * ((step.y + sway) * weave.pace.y * next), next)
                    guard let p = land(q, size * 0.45) else { continue }
                    seats[i].wanted &= ~(1 << k)
                    if isClear(q, local(q), least: 0.78) { add(p, onward(s.along), at: q) }
                }
                if seats[i].wanted != 0 { later.append(i) }
            }
            // One that has been waiting long is at the edge for good.
            waiting = later.filter { sculptLength(seats[$0].at - spot.center) < size * 40 }
        }
        grow()
        for p in points where cover[p] > 0.3 && !full[p] {
            full[p] = true
            guard isClear(rest[p], local(rest[p]), least: 1.12) else { continue }
            let course = seats.count > began ? seats.last?.along : weave.isRegular ? headings[side].course : nil
            add(p, weave.isRegular ? course.map(onward) ?? spot.along : spot.along, at: rest[p])
            grow()
        }
    }

    /// The next plate of a row, once the brush has gone its length.
    private mutating func line(_ points: [Int], spot: (center: SIMD3<Float>, seed: Int, along: SIMD3<Float>), size: Float) {
        let luck = SculptNoise.luck(UInt32(truncatingIfNeeded: seats.count), seed)
        let own = isDisc ? row * 2 : size * (1 + luck * vary * 0.4)
        if seats.contains(where: { sculptLength($0.at - spot.center) < ($0.size + own) / 2 }) { return }
        guard let p = points.min(by: { sculptLength(rest[$0] - spot.center) < sculptLength(rest[$1] - spot.center) }) else { return }
        let up = way[p]
        var u = spot.along - up * sculptDot(spot.along, up)
        if sculptLength(u) < 1e-4 { u = sculptCross(abs(up.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0), up) }
        u /= max(sculptLength(u), 1e-9)
        seats.append(Seat(at: rest[p], up: up, along: u, across: sculptCross(up, u), size: own, luck: SculptNoise.luck(UInt32(truncatingIfNeeded: seats.count), seed &+ 31)))
        seats[seats.count - 1].tilt = tilt(seats.count - 1)
    }

    private func tilt(_ i: Int) -> SIMD2<Float> {
        SIMD2(SculptNoise.luck(UInt32(truncatingIfNeeded: i), seed &+ 41), SculptNoise.luck(UInt32(truncatingIfNeeded: i), seed &+ 43)) * vary
    }

    /// Outlines that wander: where on the plan a point counts as lying.
    func warped(_ p: SIMD3<Float>, _ size: Float) -> SIMD3<Float> {
        guard vary > 0 else { return p }
        let q = p / (size * 0.6), a = size * (isDisc ? 0.08 : 0.17) * vary
        return p + SIMD3(SculptNoise.smooth(q, seed &+ 51), SculptNoise.smooth(q, seed &+ 53), SculptNoise.smooth(q, seed &+ 57)) * a
    }

    // MARK: How high

    private func raise(_ edit: inout SculptEditMesh, _ points: [Int]) {
        guard let first = points.first else { return }
        if !kind.isSeated {
            let to = sculptMap(points.count) { i in
                let p = points[i]
                return rest[p] + way[p] * (grain(rest[p]) * cover[p] * press(p) * edit.give(p))
            }
            for (i, p) in points.enumerated() { edit.place(p, at: to[i]) }
            return
        }
        var lo = rest[first], hi = lo, widest: Float = 0
        for p in points {
            lo = pointwiseMin(lo, rest[p])
            hi = pointwiseMax(hi, rest[p])
        }
        for s in seats { widest = max(widest, s.size) }
        let reach = max(widest * weave.reach, row * 1.5)
        var bins = SculptBins([], cell: reach)
        for (i, s) in seats.enumerated() where !any(s.at .< (lo - reach)) && !any(s.at .> (hi + reach)) { bins.add(i, at: s.at) }
        // The sums are the slow part, and each point's is its own.
        let near = bins
        let to = edit.reading { r in
            sculptMap(points.count, least: 128) { i -> SIMD3<Float>? in
                let p = points[i]
                // Beside skin laid before, a clean groove and not half a pebble.
                if !isOver, !edit.skinned.isEmpty, r.anyNeighbour(p, { isTaken(edit, $0) && !edit.isClimbed($0) }) { return nil }
                // It sinks to that groove, and is not cut off at it.
                let sunk = rimSize > 0 ? rising(rest[p], rimSize) : 1
                let way = row > 0 && point == 0 ? lifted(rest[p], way[p], near) : way[p]
                return rest[p] + way * (height(at: rest[p], near) * cover[p] * press(p) * sunk * edit.give(p))
            }
        }
        for (i, p) in points.enumerated() { if let to = to[i] { edit.place(p, at: to) } }
    }

    /// Which way a plate rises at `p` (a stud swells along the skin): whole, the way it faces, passing
    /// over to its neighbour's between them. Point by point along the skin
    /// they would cross over a dent and tear it.
    private func lifted(_ p: SIMD3<Float>, _ own: SIMD3<Float>, _ bins: SculptBins) -> SIMD3<Float> {
        var sum = own * 0.05
        bins.each(near: p) { i in
            let s = seats[i], d = sculptLength(p - s.at) / max(s.size, row * 2), w = max(0, 1 - d * d)
            sum += s.up * (w * w)
        }
        let l = sculptLength(sum)
        return l > 1e-6 ? sum / l : own
    }

    /// How hard it was pressed at a point, evened over the dabs there.
    private func press(_ p: Int) -> Float { pressed[p].y > 0 ? pressed[p].x / pressed[p].y : 1 }

    var grainSize: Float { seats.first?.size ?? sizeForGrain }
    var sizeForGrain: Float = 0.01

    private func grain(_ p: SIMD3<Float>) -> Float {
        let q = p / grainSize
        // Even bumps with no variety, big ones and small as it comes, and
        // with more of it rough places and quiet ones.
        let even = max(0, 1 - vary * 2), wild = max(0, vary * 2 - 1)
        let n = SculptNoise.smooth(q, seed) * 0.6 * (1 - even) + SculptNoise.smooth(q * 2.1, seed &+ 3) * (0.3 + 0.55 * even) + SculptNoise.smooth(q * 4.3, seed &+ 9) * 0.12
        let patch = wild > 0 ? 1 + wild * 0.9 * SculptNoise.smooth(q / 5, seed &+ 15) : 1
        return n * depth * grainSize * max(0.05, patch)
    }

    private func height(at p: SIMD3<Float>, _ bins: SculptBins) -> Float {
        switch kind {
        case .scales:
            var best: Float = 0, under: Float = 0
            bins.each(near: p) { i in
                let s = seats[i], d = p - s.at
                let x = sculptDot(d, s.along) / s.size, y = sculptDot(d, s.across) / (s.size * wide)
                guard x > -1, x < 1, abs(y) < 0.9, abs(sculptDot(d, s.up)) < s.size else { return }
                // A shield: round at its root, drawn to a blunt point at its
                // free end, which stands highest and overlaps the next.
                let a = abs(y) / 0.6, b = x > 0 ? x / 0.76 : -x / 0.7
                let out = a * a * (x > 0 ? 1 : a) + (x > 0 ? b * b.squareRoot() : b * b * b)
                // What lies between scales: where three corners meet there is
                // skin a little lower, not a pit.
                let tilt = max(0, min(1, (x + 0.7) / 1.46)), big = s.size * s.cover
                under = max(under, big * max(0, 1 - out / 2.4) * (0.1 + 0.62 * tilt))
                guard out < 1 else { return }
                let rim = min(1, (1 - out) / 0.2), edge = rim * (2 - rim)
                let ridge = max(0, 1 - y * y / 0.05), keel = wide > 1.5 ? 0 : ridge * ridge * 0.2
                let dome = 0.16 * (1 - a * a)
                best = max(best, s.size * s.cover * (1 + 0.2 * vary * s.luck) * edge * (0.12 + 0.72 * tilt + (keel + dome) * min(1, tilt * 2)))
            }
            // Where three corners meet there is skin, not a pit.
            return max(best, under) * depth
        case .pebbles where row > 0 && point > 0:
            return stud(at: p, bins)
        case .pebbles where row > 0:
            return plate(at: p, bins)
        case .pebbles:
            // None at all where skin laid before took every place.
            guard let first = seats.first else { return 0 }
            let p = warped(p, first.size)
            var one = Float.infinity, two = Float.infinity, who = -1
            bins.each(near: p) { i in
                let s = seats[i]
                var v = p - s.at
                if wide != 1 { v -= s.across * (sculptDot(v, s.across) * (1 - 1 / wide)) }
                if s.long != 1 { v -= s.along * (sculptDot(v, s.along) * (1 - 1 / s.long)) }
                let d = sculptLength(v) / s.size
                if d < one { (two, one, who) = (one, d, i) } else if d < two { two = d }
            }
            guard who >= 0 else { return 0 }
            // Out of reach of the nearest, where none had room to sit, there
            // is only the gully between them.
            guard one < 1.6 else { return 0 }
            let s = seats[who], gap = 1 - max(0, min(1, (min(two, 1.6) - one) / (0.55 - 0.43 * flat))), v = (p - s.at) / s.size
            let wall = 1 - gap * gap * gap, dome = 0.38 * (1 - 0.75 * flat)
            let leans = 1 + 0.55 * (sculptDot(v, s.along) * s.tilt.x + sculptDot(v, s.across) * s.tilt.y)
            return s.size * s.cover * wall * (1 - dome + dome * max(0, 1 - one * one * 2) + (0.22 + 0.2 * flat) * vary * s.luck) * leans * depth * (1 - 0.35 * flat)
        case .wrinkles:
            var best: Float = 0
            bins.each(near: p) { i in
                let s = seats[i], d = p - s.at
                let x = sculptDot(d, s.along) / (s.size * 2.3)
                // A fold wanders a little along its length.
                let sway = 0.16 * vary * sin(x * 4 + s.luck * 9)
                let y = sculptDot(d, s.across) / s.size + sway
                let out = x * x + y * y / 0.27
                guard out < 1, abs(sculptDot(d, s.up)) < s.size * 1.5 else { return }
                best = max(best, s.size * (1 - out).squareRoot() * (0.8 + 0.3 * vary * s.luck))
            }
            return best * depth
        default:
            return made(at: p, bins)
        }
    }

    /// A row of plates, side by side: a low pillow each, with round corners
    /// and edges that wander.
    private func plate(at p: SIMD3<Float>, _ bins: SculptBins) -> Float {
        let on = p, p = warped(p, min(seats.first?.size ?? row, row * 2))
        // Between which two plates of the row it lies, and how far in from
        // the row's side.
        var one = Float.infinity, who = -1
        bins.each(near: p) { i in
            let s = seats[i], d = p - s.at
            guard abs(sculptDot(d, s.up)) < s.size + row else { return }
            let far = sculptLength(d - s.across * sculptDot(d, s.across) * 0.8) / s.size
            if far < one { (one, who) = (far, i) }
        }
        guard who >= 0 else { return 0 }
        let s = seats[who], d = p - s.at, x = sculptDot(d, s.along), y = sculptDot(d, s.across), least = min(s.size, row * 2)
        var end = s.size * 0.62 - abs(x)
        bins.each(near: p) { i in
            guard i != who, sculptLength(seats[i].at - s.at) < (seats[i].size + s.size) * 1.2 else { return }
            // To the line half way to its neighbour.
            let apart = seats[i].at - s.at, l = sculptLength(apart)
            guard l > 0 else { return }
            end = min(end, l * s.size / (s.size + seats[i].size) - sculptDot(d, apart) / l)
        }
        // One stands a little out of the row, another in.
        let edge = row * (0.97 - (isDisc ? 0 : 0.14 * vary * (0.5 + 0.5 * s.tilt.x)))
        // A round plate is a low dome, a plate of a row flatter on top.
        let soft = isDisc ? row * 0.97 : least * (0.2 + 0.34 * vary) * (1 - 0.65 * flat)
        if isDisc { end = edge - sculptLength(d) }
        // Two walls that meet between two triangles saw up and down along
        // the gap, so it has a floor, and a wall takes a few to stand up.
        let floor = isDisc ? 0 : min(step * 0.6, least * 0.06), side = edge - abs(y) - floor
        end -= floor
        guard end > 0, side > 0 else { return 0 }
        let a = 1 - max(0, min(1, end / soft)), b = 1 - max(0, min(1, side / soft)), corner = (a * a + b * b).squareRoot()
        guard corner < 1 else { return 0 }
        // Its foot runs out into the skin: a pillow, not a tile set on it.
        let steep = (1 - corner * corner).squareRoot(), rise = 1 - corner, eased = rise * rise * (3 - 2 * rise)
        let wall = eased + (steep - eased) * (isDisc ? 1 : 0.6 + 0.4 * flat), in2 = (x * x) / (s.size * s.size) + y * y / (row * row * 4)
        let up = isDisc ? 1 : min(1, min(end, side) / min(step * 3, soft * 0.6)), foot = up * (2 - up)
        let leans = 1 + (isDisc ? 0.25 : 0.5) * (x / s.size * s.tilt.x + y / row * 0.5 * s.tilt.y)
        return least * wall * foot * (isDisc ? 0.7 : 1) * (0.78 + 0.22 * max(0, 1 - in2 * 4) * (1 - flat) + 0.3 * vary * s.luck) * leans * depth * (1 - 0.35 * flat) * worn(on - s.at, s, who)
    }

    /// Lines worn across a plate, some deep and some hardly there, fading
    /// in and out along their length.
    private func worn(_ d: SIMD3<Float>, _ s: Seat, _ who: Int) -> Float {
        guard flutes > 0 else { return 1 }
        let x = sculptDot(d, s.along) / s.size * flutes, y = sculptDot(d, s.across) / row
        let n = SculptNoise.smooth(SIMD3(x * 1.3 + 0.25 * sin(y * 2 + s.luck * 6), y * 0.7, Float(who) * 3.7), seed &+ 61)
        let line = max(0, 1 - abs(n) * 2.6)
        return 1 - 0.3 * line * line * (3 - 2 * line) * max(0, min(1, 0.6 + SculptNoise.smooth(SIMD3(x * 0.4, y, Float(who)), seed &+ 67)))
    }

    /// A row of studs: each a dome drawn out to a point, which stands
    /// highest and hangs over what lies beyond it.
    private func stud(at p: SIMD3<Float>, _ bins: SculptBins) -> Float {
        let on = p, p = warped(p, min(seats.first?.size ?? row, row * 2) * 1.2)
        var best: Float = 0, foot: Float = 0
        let tip = 1 + 0.32 * point, out = 1 + Self.skirt * root
        bins.each(near: p) { i in
            let s = seats[i], d = p - s.at
            // On a sharp edge it thins out down the far side, where it would
            // else end as a cut lip.
            let drop = max(0, min(1, (-sculptDot(d, s.up) / row - 0.3) / 0.5)), holds = 1 - drop * drop * (3 - 2 * drop)
            guard sculptDot(d, s.up) < s.size + row, holds > 0 else { return }
            var t = (lean ?? s.along) - s.up * sculptDot(lean ?? s.along, s.up)
            let l = sculptLength(t)
            t = l > 1e-3 ? t / l : s.along
            // Along a row they also follow the row, as scales overlap.
            if !isDisc { t += s.along * (sculptDot(t, s.along) < 0 ? -0.8 : 0.8) }
            t += sculptCross(s.up, t) * (0.35 * s.tilt.y)
            t /= max(sculptLength(t), 1e-9)
            let b = sculptCross(s.up, t), c = abs(sculptDot(t, s.along)), e = (max(0, 1 - c * c)).squareRoot()
            let half = s.size * 0.5
            let long = (isDisc ? row : c * half + e * row) * 0.97, broad = (isDisc ? row * 0.88 : e * half + c * row) * 0.92
            let x = sculptDot(d, t) / long, y = abs(sculptDot(d, b)) / broad, tall = min(long, broad) * 2.3 * (1 + 0.3 * vary * s.luck)
            if root > 0 {
                // The skin swells up to it all round, so those of a row
                // stand on one ridge.
                let k = max(0, min(1, (out - (x * x + y * y).squareRoot()) / (out - 0.3)))
                foot = max(foot, tall * holds * 0.3 * root * k * k * (3 - 2 * k))
            }
            guard x > -1, x < tip, y < 1 else { return }
            // Round behind, drawn in to the point ahead.
            let w = x < 0 ? (1 - x * x).squareRoot() : max(0, 1 - pow(x / tip, 2.1)) * point + max(0, 1 - x * x).squareRoot() * (1 - point)
            guard w > 0, y < w else { return }
            // Grown out of the skin behind, standing free of it only ahead.
            let side = y / w, off = min(1, (x < 0 ? x * x + y * y : side * side).squareRoot())
            let steep = (1 - off * off).squareRoot(), up = 1 - off, eased = up * up * (3 - 2 * up)
            let held = root * max(0, min(1, (0.95 - x) / 0.75)), top = steep + (eased - steep) * held
            let ridge = max(0, 1 - side * 1.6), rise = 0.74 + 0.14 * x, nose = x > 0.8 ? 1 - pow((x - 0.8) / 0.65, 2) * 0.75 : 1
            best = max(best, tall * holds * top * (rise + 0.1 * ridge * ridge * max(0, x + 0.3)) * nose * worn(on - s.at, s, i))
        }
        return (best * best + foot * foot).squareRoot() * depth
    }

    /// Once the brush is lifted: walls the skin stretched get triangles of
    /// their own, with nothing moved. The tops lie as they did and are left.
    func finish(_ edit: inout SculptEditMesh, target: Float) {
        // The coarsest first, each area to its own fineness, in steps.
        var steps: [Int: [Int]] = [:]
        for p in laid where !edit.deadPoint[p] {
            let own = max(fine[p], target), long = own * 1.3, most = long * long
            let isLong = edit.around.range(p).contains { k in
                let tri = edit.triangles[Int(edit.around.list[k])]
                let a = edit.positions[Int(tri.x)], b = edit.positions[Int(tri.y)], c = edit.positions[Int(tri.z)]
                return max(sculptDot(b - a, b - a), sculptDot(c - b, c - b), sculptDot(a - c, a - c)) > most
            }
            if isLong, own.isFinite { steps[Int(log2(own / target) * 3), default: []].append(p) }
        }
        for step in steps.keys.sorted(by: >) {
            let steep = (steps[step] ?? []).filter { !edit.deadPoint[$0] }
            edit.refine(edit.withRing(steep.sorted()), detail: target * pow(2, Float(step) / 3), ease: false)
        }
    }
}

// MARK: Finding what is near

/// Things kept by the cell of space they lie in.
struct SculptBins {
    private let cell: Float
    /// The cells there are, found by a number made of where they lie, and
    /// each cell's things in the order they came, one naming the next.
    private var cells: [(key: SIMD3<Int32>, first: Int32, last: Int32)]
    private var things: [(thing: Int32, next: Int32)] = []
    private var used = 0

    init(_ points: [SIMD3<Float>], cell: Float) {
        self.cell = max(cell, 1e-7)
        cells = Self.empty(max(16, points.count / 2))
        things.reserveCapacity(points.count)
        for (i, p) in points.enumerated() { add(i, at: p) }
    }

    private static func empty(_ least: Int) -> [(key: SIMD3<Int32>, first: Int32, last: Int32)] {
        var n = 16
        while n < least { n *= 2 }
        return Array(repeating: (.zero, -1, -1), count: n)
    }

    @inline(__always)
    private func key(_ p: SIMD3<Float>) -> SIMD3<Int32> { SIMD3<Int32>(p / cell, rounding: .down) }

    /// Where the cell is, or the empty place it would go.
    @inline(__always)
    private func place(_ k: SIMD3<Int32>) -> Int {
        let h = UInt32(bitPattern: k.x) &* 73_856_093 ^ UInt32(bitPattern: k.y) &* 19_349_663 ^ UInt32(bitPattern: k.z) &* 83_492_791
        var i = Int((h ^ (h >> 15)) &* 0x9e37_79b1 >> 4) & (cells.count - 1)
        while cells[i].first >= 0, cells[i].key != k { i = (i + 1) & (cells.count - 1) }
        return i
    }

    mutating func add(_ i: Int, at p: SIMD3<Float>) {
        if used * 2 >= cells.count {
            let was = cells
            cells = Self.empty(was.count * 2)
            for one in was where one.first >= 0 { cells[place(one.key)] = one }
        }
        let k = key(p), at = place(k), n = Int32(things.count)
        things.append((Int32(i), -1))
        if cells[at].first < 0 {
            cells[at] = (k, n, n)
            used += 1
        } else {
            things[Int(cells[at].last)].next = n
            cells[at].last = n
        }
    }

    /// Everything in the cell `p` lies in and those round it.
    @inline(__always)
    func each(near p: SIMD3<Float>, _ body: (Int) -> Void) { _ = any(near: p) { body($0); return false } }

    @inline(__always)
    func any(near p: SIMD3<Float>, _ test: (Int) -> Bool) -> Bool {
        let k = key(p)
        for x in -1...1 { for y in -1...1 { for z in -1...1 {
            var i = cells[place(k &+ SIMD3(Int32(x), Int32(y), Int32(z)))].first
            while i >= 0 {
                let one = things[Int(i)]
                if test(Int(one.thing)) { return true }
                i = one.next
            }
        } } }
        return false
    }
}

/// Numbers that look like chance and are the same every run.
enum SculptNoise {
    @inline(__always)
    static func mix(_ a: UInt32) -> UInt32 {
        var h = a
        h = (h ^ (h >> 16)) &* 0x45d9f3b
        h = (h ^ (h >> 16)) &* 0x45d9f3b
        return h ^ (h >> 16)
    }

    /// -1 to 1.
    @inline(__always)
    static func luck(_ i: UInt32, _ seed: UInt32) -> Float { Float(mix(i &* 0x9e37_79b1 &+ mix(seed))) / Float(UInt32.max) * 2 - 1 }

    /// Which way (x, y) lies, 0 to 1 round, near enough for a pattern and far
    /// quicker than an arc tangent.
    @inline(__always)
    static func fan(_ x: Float, _ y: Float) -> Float {
        let a = abs(x), b = abs(y), t = min(a, b) / max(a, b, 1e-9)
        var turn = t * (0.7854 + 0.273 * (1 - t))
        if b > a { turn = .pi / 2 - turn }
        if x < 0 { turn = .pi - turn }
        return (y < 0 ? 2 * .pi - turn : turn) / (2 * .pi)
    }

    /// Smooth noise in space, about -1 to 1, one bump a unit.
    static func smooth(_ p: SIMD3<Float>, _ seed: UInt32) -> Float {
        let f = p.rounded(.down), c = SIMD3<Int32>(f), t = p - f
        let u = t * t * (3 - 2 * t)
        func at(_ x: Int32, _ y: Int32, _ z: Int32) -> Float {
            let h = UInt32(bitPattern: c.x &+ x) &* 73_856_093 ^ UInt32(bitPattern: c.y &+ y) &* 19_349_663 ^ UInt32(bitPattern: c.z &+ z) &* 83_492_791
            return luck(h, seed)
        }
        func line(_ y: Int32, _ z: Int32) -> Float { at(0, y, z) + (at(1, y, z) - at(0, y, z)) * u.x }
        let near = line(0, 0) + (line(1, 0) - line(0, 0)) * u.y, far = line(0, 1) + (line(1, 1) - line(0, 1)) * u.y
        return near + (far - near) * u.z
    }
}
