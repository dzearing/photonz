import Foundation

// MARK: - Horns and spikes
//
// Tapered pieces grown out of a sculpt: one horn along a line drawn through
// space, or a row of spikes, teeth, claws or spines along a line on the
// surface. Each starts as a closed piece whose root is sunk under the skin,
// rings round a curved line with fewer points to a ring as it narrows, so its
// triangles stay even to the very tip. When the stroke ends the skin is drawn
// up round the root and the two are sewn into one surface (`SculptRoot`), so
// nothing looks stood on. With no root it stays a piece of its own with a
// crisp foot, as a stud has.

struct SculptSpike {
    /// The line it is grown along, from the surface out.
    var line: [SIMD3<Float>]
    var radius: Float
    /// 0 round to 1 a blade, thin across `side`.
    var flat: Float = 0
    var side: SIMD3<Float> = .zero
    /// Rings of growth round it, and how deep.
    var ridges = 0
    /// Lines running its length, deep at the root and gone near the tip.
    var flutes = 0
    /// How deep they are cut, 1 as a rule.
    var cut: Float = 1
    /// How uneven its rings are, 0 to 1, and its own chance.
    var vary: Float = 0.5
    var seed: UInt32 = 1
    /// How it narrows: 1 a straight cone, less keeps it full for longer.
    var taper: Float = 0.8
    /// How full it is, 0 to 1: it leaves the skin narrow, swells out over it
    /// and keeps its width well up its length, as a claw or a boss does.
    var swell: Float = 0
    /// How wide its rounded point is, and how much its foot spreads, each a
    /// share of the radius.
    var tip: Float = 0.045
    var flare: Float = 0.14
    /// Which way it leaves the skin, when not the line's own way: it bends
    /// into the line within a few widths. And how far its root runs on down
    /// under the skin.
    var leaves: SIMD3<Float>?
    var under: Float = 0
    /// The way in, straight under the skin.
    var into = SIMD3<Float>.zero
    /// How far up from its foot the skin will reach: it is smooth to there.
    var foot: Float = 0

    /// The line as a smooth curve, evenly walked.
    private func curve() -> [SIMD3<Float>] {
        guard line.count > 1 else { return line }
        var out = [line[0]]
        for i in 0..<(line.count - 1) {
            let a = line[max(i - 1, 0)], b = line[i], c = line[i + 1], d = line[min(i + 2, line.count - 1)]
            for k in 1...12 {
                let t = Float(k) / 12, t2 = t * t, t3 = t2 * t
                let p0 = b * 2, p1 = (c - a) * t, p2 = (a * 2 - b * 5 + c * 4 - d) * t2, p3 = (b * 3 - a - c * 3 + d) * t3
                out.append((p0 + p1 + p2 + p3) * 0.5)
            }
        }
        guard let leaves else { return out }
        let first = out[1] - out[0], off = leaves - first / max(sculptLength(first), 1e-9)
        var far: [Float] = [0]
        for i in 1..<out.count { far.append(far[i - 1] + sculptLength(out[i] - out[i - 1])) }
        let over = min(radius * 4.5, far[out.count - 1] * 0.85)
        for i in 1..<out.count where far[i] < over {
            let left = 1 - far[i] / over
            out[i] += off * (far[i] * left * left)
        }
        guard under > radius * 0.1 else { return out }
        // Its root turns in under the skin and does not come out beside it.
        let back: [SIMD3<Float>] = [Float(1), 0.75, 0.5, 0.25].map { t in
            let turned = -leaves * (1 - t) + into * t
            return out[0] + turned * (under * t)
        }
        return back + out
    }

    /// How thick it is `s` along its line, `length` long.
    private func wide(_ s: Float, of length: Float) -> Float {
        let t = max(0, min(1, s / length))
        var r = radius * (pow(1 - t, taper - 0.1 * swell) * (1 - tip) + tip)
        // A full one rolls under close to the skin as a ball does, over a dark
        // crease: narrowed over any length it would stand on a neck.
        let neck = max(0, 1 - max(0, s - under) / (radius * 0.45)), lip = 1 - (1 - neck * neck).squareRoot()
        r *= (1 - 0.38 * swell * lip) * (1 + 0.1 * swell * max(0, 1 - abs(t - 0.25) / 0.25))
        // Narrower where it turns in under the skin; from there the root
        // spreads a little, as gum round a tooth.
        if under > radius * 0.1, s < under { r *= 0.5 + 0.5 * sin(max(0, s) / under * .pi / 2) }
        let spread = max(0, 1 - max(0, s - under) / (radius * 1.2))
        return r * (1 + flare * (1 - swell) * spread * spread * (3 - 2 * spread))
    }

    /// How thick a flattened one is the thin way, a share of the other.
    private var thin: Float { 1 - 0.72 * flat }

    /// `u` turned square to `way`, one long.
    private static func square(_ u: SIMD3<Float>, to way: SIMD3<Float>) -> SIMD3<Float> {
        var out = u - way * sculptDot(u, way)
        if sculptLength(out) < 1e-4 { out = sculptCross(abs(way.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0), way) }
        return out / max(sculptLength(out), 1e-9)
    }

    /// Its line and thickness near the root, for the skin to follow.
    func core() -> [SculptCore] {
        let path = curve()
        var far: [Float] = [0]
        for i in 1..<max(path.count, 1) where path.count > 1 { far.append(far[i - 1] + sculptLength(path[i] - path[i - 1])) }
        guard let length = far.last, length > 0 else { return [] }
        // The way it is thin is carried along the line, as its rings are.
        var u = side
        return path.indices.filter { far[$0] < under + radius * 4 }.map { i in
            let d = path[min(i + 1, path.count - 1)] - path[max(min(i, path.count - 2), 0)], way = d / max(sculptLength(d), 1e-9)
            u = Self.square(u, to: way)
            return SculptCore(at: path[i], radius: wide(far[i], of: length), across: u, thin: thin)
        }
    }

    /// The piece, its triangles about `detail` long at the root.
    func mesh(detail: Float) -> SculptMesh? {
        let path = curve()
        var far: [Float] = [0]
        for i in 1..<max(path.count, 1) where path.count > 1 { far.append(far[i - 1] + sculptLength(path[i] - path[i - 1])) }
        guard let length = far.last, length > radius * 0.05, radius > 0 else { return nil }
        var edge = max(min(detail, radius / 3), radius * 2 * .pi / 72)
        if flutes > 0 { edge = max(min(edge, radius * 2 * .pi / Float(flutes) / 7), radius * 2 * .pi / 260) }
        if ridges > 0 { edge = max(min(edge, length / Float(ridges) / 13), radius * 2 * .pi / 260) }
        func width(_ s: Float) -> Float { wide(s, of: length) }
        /// The rings of growth: each starts proud and sinks to the next,
        /// wandering round the horn, some deeper than others, with fine
        /// lines running its length.
        func fluted(_ s: Float, _ a: Float, _ own: Float) -> Float {
            let s1 = s - foot * 0.55
            guard flutes > 0, s1 > 0 else { return 0 }
            let t = s / length
            // Each runs out at a length of its own.
            let turn = own / (2 * .pi) * Float(flutes)
            let which = turn.rounded(.down), f = turn - which - 0.5
            let own = SculptNoise.luck(UInt32(bitPattern: Int32(which) % Int32(flutes)), seed &+ 6)
            let end = 0.72 + 0.24 * own * vary, fade = max(0, 1 - t / end)
            // None runs over the thin edge of a flattened one, where it would be a nick.
            let blade = abs(sin(a)), edge = 1 - min(1, flat * 2) * blade * blade * blade * blade
            // Each begins at a height of its own and comes on slowly, so together they draw no collar.
            let begun = max(0, min(1, (s1 / radius - 0.55 * vary * (1 + SculptNoise.luck(UInt32(bitPattern: Int32(which) % Int32(flutes)), seed &+ 8))) / 0.8))
            // Finer ones between, some hardly there.
            let twice = turn * 2 + 0.5, small = twice.rounded(.down), g = twice - small - 0.5
            let faint = max(0, SculptNoise.luck(UInt32(bitPattern: Int32(small) % Int32(flutes * 2)), seed &+ 12)) * 0.45 * vary
            let line = max(0, 1 - abs(f) / 0.36), hair = max(0, 1 - abs(g) / 0.4)
            return 0.075 * cut * ((1 + 0.6 * own * vary) * line * line * (3 - 2 * line) + faint * hair * hair * (3 - 2 * hair)) * min(1, fade * 2.2) * begun * begun * (3 - 2 * begun) * edge
        }
        /// `a` is where round the horn it lies, `own` where it began.
        func bark(_ s: Float, _ a: Float, _ own: Float) -> Float {
            guard ridges > 0, s > 0 else { return 1 - fluted(s, a, own) }
            let t = s / length, about = SIMD3(cos(a), sin(a), 0)
            let sway = vary * (0.55 * SculptNoise.smooth(about * 1.3 + SIMD3(0, 0, t * Float(ridges) * 0.35), seed) + 0.12 * SculptNoise.smooth(about * 4 + SIMD3(0, 0, t * Float(ridges)), seed &+ 1))
            let at = t * Float(ridges) * (1 + 0.35 * t) + sway, whole = at.rounded(.down), f = at - whole
            let lip: Float = 0.3, groove = f < lip ? whole : whole + 1
            let deep = 0.1 * (1 + vary * SculptNoise.luck(UInt32(bitPattern: Int32(groove)), seed)) * (1 - t * t)
            let up = 1 - f / lip, down = (f - lip) / (1 - lip), fall = f < lip ? up * up * (3 - 2 * up) : down * down * (3 - 2 * down) * down
            let lines = 0.012 * vary * SculptNoise.smooth(about * 9 + SIMD3(0, 0, t * 2), seed &+ 2)
            // They come on slowly out of the root, first as wrinkles.
            let t1 = foot > 0 ? max(0, min(1, (s - foot * 0.8) / (radius * 4.5))) : 1, begun = t1 * (2 - t1)
            // Early ones are as shallow going up as coming down, so none stands out like a collar.
            let soft = 0.5 - 0.5 * cos(f * 2 * .pi)
            let drop = fall * begun + (1 - soft) * (1 - begun)
            return 1 + lines * begun - deep * drop * (0.25 + 0.75 * begun) * min(1, max(0, (s - foot * 0.8) / (radius * 2.5))) - fluted(s, a, own)
        }
        /// The lines wander round the horn, and its points go with them, so
        /// the edge of a line is one clean run of triangles and not steps.
        func wandered(_ s: Float, _ a: Float) -> Float {
            guard flutes > 0 else { return a }
            let most = min(2 * .pi / Float(flutes) * 1.4 * vary, 0.25)
            return a - most * SculptNoise.smooth(SIMD3(cos(a), sin(a), 0) * 1.2 + SIMD3(0, 0, max(0, s) / length * 2.4), seed &+ 4)
        }
        // How far along, and how wide, each ring is: a round root under the
        // surface, then the horn, then its point.
        let deep = radius * 0.7
        var rings: [(s: Float, r: Float)] = []
        let round = max(3, Int((radius * .pi / 2 / edge).rounded(.up)))
        for k in 1...round {
            let a = Float(k) / Float(round) * .pi / 2
            rings.append((-deep * cos(a), width(0) * sin(a)))
        }
        // The points of one ring stand over those of the ring before, half
        // as many once they have come twice as close, so a line along the
        // horn is one clean run of edges.
        let whole = Self.points(round: radius, edge)
        // A number that halves again and again.
        let most = whole < 24 ? max(8, (whole + 4) / 8 * 8) : (whole + 8) / 16 * 16
        var before = 0
        func count(_ r: Float, _ t: Float) -> Int {
            var n = most
            // Enough to a line for as long as there are lines.
            let least = t < 0.84 ? flutes * 6 : 0
            while n >= 12, n % 2 == 0, n / 2 >= least, 2 * .pi * r / Float(n) < edge * 0.55 { n /= 2 }
            // One halving to a ring: more at once tears its edge.
            return max(n, before / 2)
        }
        var s: Float = 0
        while rings.count < 6_000 {
            let r = width(s), step = 2 * Float.pi * r / Float(count(r, s / length)) * 0.9
            s += step
            guard s < length - width(length) * 0.6 else { break }
            rings.append((s, width(s)))
            before = count(width(s), s / length)
        }
        before = 0

        var out = SculptMesh()
        // A frame carried along the line, never spinning about it.
        var seen = 0
        func place(_ s: Float) -> (SIMD3<Float>, SIMD3<Float>) {
            if s <= 0 {
                let d = path[1] - path[0], way = d / max(sculptLength(d), 1e-9)
                return (path[0] + way * s, way)
            }
            while seen < far.count - 2, far[seen + 1] < s { seen += 1 }
            let run = far[seen + 1] - far[seen], d = path[seen + 1] - path[seen], t = run > 0 ? (s - far[seen]) / run : 0
            // Turning evenly from one bend of the line to the next: rings
            // turned a step at a time stand out as bands round the horn.
            func way(_ i: Int) -> SIMD3<Float> {
                let e = path[min(i + 1, path.count - 1)] - path[max(i - 1, 0)]
                return e / max(sculptLength(e), 1e-9)
            }
            let turn = way(seen) * (1 - t) + way(seen + 1) * t
            return (path[seen] + d * t, turn / max(sculptLength(turn), 1e-9))
        }
        let (root, first) = place(-deep)
        var u = Self.square(side, to: first)
        out.positions.append(root)
        var last: (start: Int, count: Int) = (0, 1)
        func join(_ a: (start: Int, count: Int), _ b: (start: Int, count: Int)) {
            // Round both rings at once, whichever is behind going on.
            var i = 0, j = 0
            func at(_ r: (start: Int, count: Int), _ k: Int) -> UInt32 { UInt32(r.start + k % r.count) }
            let na = a.count == 1 ? 0 : a.count, nb = b.count == 1 ? 0 : b.count
            while i < na || j < nb {
                let ta = na == 0 ? Float.infinity : (Float(i) + 0.5) / Float(na), tb = nb == 0 ? Float.infinity : (Float(j) + 0.5) / Float(nb)
                if j >= nb || (i < na && ta <= tb) {
                    out.triangles.append(SIMD3(at(a, i), at(a, i + 1), at(b, j)))
                    i += 1
                } else {
                    out.triangles.append(SIMD3(at(a, i), at(b, j + 1), at(b, j)))
                    j += 1
                }
            }
        }
        for ring in rings {
            let (c, way) = place(ring.s)
            u -= way * sculptDot(u, way)
            u /= max(sculptLength(u), 1e-9)
            let v = sculptCross(way, u), n = count(ring.r, ring.s <= 0 ? 1 : ring.s / length), start = out.positions.count
            for k in 0..<n {
                let own = 2 * Float.pi * Float(k) / Float(n), a = wandered(ring.s, own)
                let r = ring.r * bark(ring.s, a, own)
                out.positions.append(c + u * (cos(a) * r * thin) + v * (sin(a) * r))
            }
            join(last, (start, n))
            last = (start, n)
            if ring.s > 0 { before = n }
        }
        out.positions.append(place(length).0)
        join(last, (out.positions.count - 1, 1))
        return out
    }

    private static func points(round r: Float, _ edge: Float) -> Int { max(6, Int((2 * .pi * r / edge).rounded())) }
}

/// One place on a horn's line: how thick it is there, which way it is thin
/// and how thin that way, a share of its thickness.
struct SculptCore {
    var at: SIMD3<Float>
    var radius: Float
    var across: SIMD3<Float>
    var thin: Float
}

/// The skin round the root of a horn or a spike: it climbs in a hollow curve
/// until it runs along the horn, as flesh and bone do round a real one, with
/// a few uneven folds where it was drawn up. There is no step and no groove
/// between the two, so the horn comes out of the body and does not stand on
/// it. It follows the horn's own outline, so one that lies back is held as
/// well as one that stands up.
struct SculptRoot {
    /// Where the horn meets the skin, which way the skin faces there and
    /// which way the horn goes.
    var center: SIMD3<Float>
    var facing: SIMD3<Float>
    var along: SIMD3<Float>
    var radius: Float
    /// The line of the horn near the skin, and how thick it is there.
    var core: [SculptCore]
    /// 0 to 1.
    var height: Float
    var vary: Float
    var seed: Int
    var across: SculptSide
    var luck: UInt32
    /// The horn itself.
    var piece: SculptEditMesh.Piece

    /// How far `p` is from the horn's side; below 0 inside it.
    func gap(_ p: SIMD3<Float>) -> Float { nearest(p).off }

    /// The nearest place on the horn's line, how thick it is there toward
    /// `p`, and how far off its side `p` is.
    private func nearest(_ p: SIMD3<Float>) -> (at: SIMD3<Float>, radius: Float, way: SIMD3<Float>, off: Float) {
        var best = (at: core[0].at, radius: core[0].radius, way: along, off: Float.infinity)
        for i in 1..<core.count {
            let a = core[i - 1], b = core[i], d = b.at - a.at, l = sculptDot(d, d)
            let t = l > 0 ? max(0, min(1, sculptDot(p - a.at, d) / l)) : 0
            let c = a.at + d * t, e = p - c, far = sculptLength(e)
            var r = a.radius + (b.radius - a.radius) * t
            if a.thin < 1, far > 1e-9 {
                // A flattened one is an ellipse across.
                let x = sculptDot(e, a.across + (b.across - a.across) * t) / far / a.thin, rest = max(0, 1 - x * x * a.thin * a.thin)
                r /= (x * x + rest).squareRoot()
            }
            if far - r < best.off { best = (c, r, l > 0 ? d / l.squareRoot() : along, far - r) }
        }
        return best
    }

    /// The point of the skin nearest where the horn stands. `loose` are the
    /// points of horns that are no part of it yet.
    private func home(_ edit: SculptEditMesh, _ loose: [Bool]) -> Int? {
        if !edit.deadPoint[seed], sculptLength(edit.positions[seed] - center) < radius { return seed }
        return Self.nearest(edit, to: center, loose)
    }

    private static func nearest(_ edit: SculptEditMesh, to center: SIMD3<Float>, _ loose: [Bool]) -> Int? {
        var best: Int?, least = Float.infinity
        for p in edit.positions.indices where !edit.deadPoint[p] && !(p < loose.count && loose[p]) {
            let d = edit.positions[p] - center, l = sculptDot(d, d)
            if l < least { (least, best) = (l, p) }
        }
        return best
    }

    func raise(_ edit: inout SculptEditMesh, detail: Float, loose: [Bool]) {
        guard core.count > 1, let start = home(edit, loose) else { return }
        // How far out the skin is still drawn up, and how far up the horn.
        let reach = radius * (0.5 + 0.9 * height), high = radius * (0.15 + 0.9 * height)
        let fine = min(detail, radius / 9), steps = 9
        func patch(_ from: Int) -> [Int] {
            edit.within(from: from) { gap($0) < reach * 1.1 && sculptLength($0 - center) < radius * 4.5 }.filter { sculptDot(edit.normal(at: $0), facing) > -0.3 && !edit.isSkinned($0) }
        }
        var points = patch(start)
        guard !points.isEmpty else { return }
        // Fine enough first to hold a fold.
        edit.refine(edit.withRing(points), detail: fine)
        points = patch(edit.deadPoint[start] ? home(edit, loose) ?? start : start)
        // Each step carries the skin up along the horn, by how far it is from
        // the horn's side; it stays that far from it, so the horn narrowing
        // under it leaves no gap.
        for _ in 0..<steps {
            for p in points where !edit.deadPoint[p] {
                let q = edit.positions[p], near = nearest(q), d = sculptLength(q - near.at) - near.radius
                guard d < reach else { continue }
                let far = min(1, max(0, (radius * 4 - sculptLength(q - center)) / radius))
                let own = SculptNoise.smooth(across.point(q) / (radius * 0.8), luck &+ 11) * vary
                // A quarter of an ellipse: level far out, straight up at the horn.
                let t = 1 - max(0, d) / reach, w = 1 - max(0, 1 - t * t).squareRoot()
                let up = high * (1 + 0.45 * own) * w * far / Float(steps) * edit.give(p)
                var to = q + near.way * up
                let then = nearest(to), side = to - then.at, l = sculptLength(side)
                if l > 1e-9, d > -radius * 0.3 { to += side / l * ((d - (l - then.radius)) * w) }
                edit.move(p, to: to)
            }
            edit.refine(edit.withRing(points.filter { !edit.deadPoint[$0] }), detail: fine)
            guard let on = points.first(where: { !edit.deadPoint[$0] }) else { return }
            points = patch(on)
        }
    }

    /// Makes one surface of the horn and the skin round it: the skin under
    /// the horn and the horn under the skin are taken out, the two edges
    /// sewn together, and the seam eased until there is none. Nothing is
    /// changed when either edge is not one clean ring.
    func weld(_ edit: inout SculptEditMesh, detail: Float, loose: [Bool]) {
        guard core.count > 1, let foot = piece.points.first, !edit.deadPoint[foot] else { return }
        let fine = min(detail, radius / 9), near = radius * 4.5
        guard let from = home(edit, loose) else { return }
        let skin = edit.within(from: from) { sculptLength($0 - center) < near && gap($0) < radius * 1.2 }
        let horn = piece.points.filter { !edit.deadPoint[$0] && sculptLength(edit.positions[$0] - center) < near }
        guard !skin.isEmpty, !horn.isEmpty else { return }
        let skinDepth = Self.depths(edit, of: skin, in: horn), hornDepth = Self.depths(edit, of: horn, in: skin)
        // The skin under it that is nearest where it stands.
        let gone = fine * 0.35, middle = edit.positions[from]
        func away(_ i: Int) -> Float { sculptLength(edit.positions[skin[i]] - middle) }
        guard let under = skin.indices.filter({ skinDepth[$0] < gone }).min(by: { away($0) < away($1) }), away(under) < radius else { return }
        func eaten(_ points: [Int], _ depth: [Float]) -> Set<Int> { Set(points.indices.filter { depth[$0] < gone }.map { points[$0] }) }
        // Of the skin goes what the horn covers where it stands. Of the horn
        // goes all that is cut off from its tip: on a limb no thicker than
        // the root its foot comes out again below, and must go with the rest.
        guard let tip = piece.points.last, !edit.deadPoint[tip] else { return }
        let buried = eaten(horn, hornDepth)
        guard !buried.contains(tip) else { return }
        let above = Self.joined(edit, to: tip, but: buried)
        guard let a = Self.opening(edit, Self.joined(edit, to: skin[under], within: eaten(skin, skinDepth)), most: skin.count),
              let b = Self.opening(edit, Set(horn).subtracting(above), most: horn.count),
              !a.triangles.contains(where: { t in
                  let c = edit.triangles[t]
                  return edit.isHeld(Int(c.x)) || edit.isHeld(Int(c.y)) || edit.isHeld(Int(c.z))
              }) else { return }
        for t in a.triangles { edit.takeOut(t) }
        for t in b.triangles { edit.takeOut(t) }
        Self.sew(&edit, a.ring, b.ring.reversed())
        let seam = (a.ring + b.ring).map { edit.positions[$0] }, rim = loop(b.ring.map { edit.positions[$0] })
        // Ease it, less and less away from it.
        var open = loose
        for p in piece.points { open[p] = false }
        let band = radius * (0.12 + 0.55 * height)
        func off(_ q: SIMD3<Float>) -> Float {
            var least = Float.infinity
            for s in seam { least = min(least, sculptDot(q - s, q - s)) }
            return least.squareRoot()
        }
        func patch() -> [Int] {
            guard let one = Self.nearest(edit, to: seam[0], open) else { return [] }
            return edit.within(from: one) { off($0) < band }
        }
        // A blade's sharp edge is drawn in the most, so it is let out the most.
        let keep = 0.35 + 0.9 * (1 - core[0].thin)
        var points = patch()
        edit.refine(edit.withRing(points), detail: fine)
        points = patch()
        for _ in 0..<3 {
            let share = points.map { p in
                let t = max(0, 1 - off(edit.positions[p]) / band)
                return t * t * (3 - 2 * t)
            }
            for _ in 0..<6 {
                let to = points.indices.map { i -> SIMD3<Float> in
                    let q = edit.positions[points[i]]
                    return edit.neighbourMean(points[i]).map { q + ($0 - q) * (0.7 * share[i]) } ?? q
                }
                for i in points.indices {
                    // Easing draws a tube in: it is let out again, most at the seam.
                    let near = nearest(to[i]), side = to[i] - near.at, l = sculptLength(side), d = l - near.radius
                    let out = d < 0 && d > -near.radius * 0.5 && l > 1e-9 ? side / l * (-d * keep * share[i]) : .zero
                    edit.move(points[i], to: to[i] + out)
                }
            }
            edit.refine(edit.withRing(points), detail: fine)
            points = patch()
        }
        fold(&edit, points: patch(), fine: fine)
        cuticle(&edit, loop: rim, open: open, fine: fine)
    }

    /// A ring of the mesh as one even, smooth loop on the horn's side: the
    /// ring itself goes in and out by whole triangles.
    private func loop(_ ring: [SIMD3<Float>]) -> [SIMD3<Float>] {
        guard ring.count > 2 else { return [] }
        var far: [Float] = [0]
        for i in ring.indices { far.append(far[i] + sculptLength(ring[(i + 1) % ring.count] - ring[i])) }
        guard let whole = far.last, whole > 0 else { return [] }
        let count = 48
        var at = 0, out: [SIMD3<Float>] = (0..<count).map { k in
            let want = whole * Float(k) / Float(count)
            while at < ring.count - 1, far[at + 1] < want { at += 1 }
            let run = far[at + 1] - far[at]
            return ring[at] + (ring[(at + 1) % ring.count] - ring[at]) * (run > 0 ? (want - far[at]) / run : 0)
        }
        for _ in 0..<24 {
            out = out.indices.map { out[$0] * 0.5 + (out[($0 + 1) % count] + out[($0 + count - 1) % count]) * 0.25 }
        }
        // Easing a loop draws it in: back out to the horn's side.
        return out.map { p in
            // It wanders up and down the horn as it goes round.
            let at = across.point(p) / radius, up = SculptNoise.smooth(at * 0.9, luck &+ 22) + 0.4 * SculptNoise.smooth(at * 2.6, luck &+ 23)
            let q = p + nearest(p).way * (radius * 0.42 * vary * up), near = nearest(q), side = q - near.at, l = sculptLength(side)
            return l > 1e-9 ? near.at + side / l * near.radius : q
        }
    }

    /// Where the skin ends on the horn: it swells a little, then dips into a
    /// narrow crease the harder horn comes out of, as a nail does from its
    /// bed. It wanders, and closes here and there.
    private func cuticle(_ edit: inout SculptEditMesh, loop: [SIMD3<Float>], open: [Bool], fine: Float) {
        guard loop.count > 2 else { return }
        let deep = radius * 0.055 * core[0].thin, half = radius * 0.13, reach = radius * 0.5
        func off(_ q: SIMD3<Float>) -> Float {
            var least = Float.infinity
            for i in loop.indices {
                let a = loop[i], d = loop[(i + 1) % loop.count] - a, l = sculptDot(d, d)
                let t = l > 0 ? max(0, min(1, sculptDot(q - a, d) / l)) : 0, e = q - a - d * t
                least = min(least, sculptDot(e, e))
            }
            return least.squareRoot()
        }
        func patch(_ edit: SculptEditMesh, _ wide: Float) -> [Int] {
            guard let one = Self.nearest(edit, to: loop[0], open) else { return [] }
            return edit.within(from: one) { off($0) < wide }
        }
        edit.refine(edit.withRing(patch(edit, half * 1.8)), detail: min(fine, radius / 16))
        let to: [(Int, SIMD3<Float>)] = patch(edit, reach).map { p in
            let q = edit.positions[p], d = off(q), near = nearest(q), at = across.point(q) / radius
            let own = SculptNoise.smooth(at * 1.7, luck &+ 21), t = max(0, 1 - d / (half * (1 + 0.35 * own)))
            // Open most of the way round, and gone where the skin runs on.
            let cut = t * t * (3 - 2 * t) * max(0, min(1, 0.7 + 1.5 * vary * own))
            // The skin below it stands a little proud of it.
            let outside = max(0, min(1, near.off / (radius * 0.12))), s = max(0, 1 - abs(d - half * 1.6) / (half * 1.6))
            let lip = s * s * (3 - 2 * s) * 0.6 * outside
            return (p, q + edit.normal(at: p) * (deep * (lip - cut) * edit.give(p)))
        }
        for (p, q) in to { edit.move(p, to: q) }
        cuff(&edit, loop: loop, patch: patch, fine: fine)
        // Skin laid later runs up to this line and stops: a horn has none.
        edit.keepSkin(piece.points.filter { !edit.deadPoint[$0] && sculptDot(edit.positions[$0] - center, along) > radius * 0.2 && nearest(edit.positions[$0]).off < radius * 0.25 } + patch(edit, radius * 1.2).filter { p in
            let q = edit.positions[p]
            guard let near = loop.min(by: { sculptLength($0 - q) < sculptLength($1 - q) }) else { return false }
            let on = nearest(q)
            return on.off < radius * 0.2 && sculptDot(q - near, on.way) > 0
        }, firm: true)
        edit.keepSkin(piece.points.filter { !edit.deadPoint[$0] && sculptDot(edit.positions[$0] - center, along) > radius * 2.5 }, firm: true)
    }

    /// The skin below that crease heaped up in a thick, uneven roll that hugs
    /// the horn, as flesh does round a real one. Drawn up without it the skin
    /// ends as wide as the horn is, and the horn looks set in a hole.
    private func cuff(_ edit: inout SculptEditMesh, loop: [SIMD3<Float>], patch: (SculptEditMesh, Float) -> [Int], fine: Float) {
        let thin = core[0].thin, thick = radius * 0.23 * height * thin * thin * thin, wide = radius * 0.8, steps = 3
        guard thick > radius * 0.01 else { return }
        for _ in 0..<steps {
            edit.refine(edit.withRing(patch(edit, wide)), detail: min(fine, radius / 14))
            let to: [(Int, SIMD3<Float>)] = patch(edit, wide).compactMap { p in
                let q = edit.positions[p], near = nearest(q), side = q - near.at, l = sculptLength(side)
                guard l > 1e-9, let edge = loop.min(by: { sculptLength($0 - q) < sculptLength($1 - q) }) else { return nil }
                // How far below the horn's edge it lies.
                let below = -sculptDot(q - edge, near.way) / wide
                guard below > 0, below < 1 else { return nil }
                // Steep up beside the horn, and long down into the skin.
                let t = below < 0.38 ? below / 0.38 : 1 - (below - 0.38) / 0.62, w = t * t * (3 - 2 * t)
                let own = SculptNoise.smooth(across.point(q) / (radius * 0.55), luck &+ 31) * vary
                let out = side / l + near.way * 0.15
                return (p, q + out * (thick * (1 + 0.55 * own) * w / Float(steps) * edit.give(p)))
            }
            for (p, q) in to { edit.move(p, to: q) }
        }
    }

    /// Folds round it where it was drawn up, parted here and there.
    private func fold(_ edit: inout SculptEditMesh, points: [Int], fine: Float) {
        // Shallow round a blade, whose skin turns too sharply to hold a deep one.
        let thin = core[0].thin, deep = radius * 0.05 * vary * height * thin * thin * thin, reach = radius * (0.5 + 0.9 * height)
        let folds: [(Int, SIMD3<Float>)] = points.compactMap { p in
            let q = edit.positions[p], d = gap(q), t = d / reach
            guard t > 0, t < 1 else { return nil }
            let own = SculptNoise.smooth(across.point(q) / (radius * 0.8), luck &+ 11)
            let fold = sin((d / radius + 0.2 * own) * 2 * .pi / 0.36) * max(0, 0.25 + SculptNoise.smooth(across.point(q) / (radius * 0.9), luck &+ 12))
            return (p, q + edit.normal(at: p) * (deep * fold * min(1, t * 6) * (1 - t) * edit.give(p)))
        }
        for (p, to) in folds { edit.move(p, to: to) }
    }

    /// How far each of `points` is outside the surface round `others`; below
    /// 0 inside it.
    private static func depths(_ edit: SculptEditMesh, of points: [Int], in others: [Int]) -> [Float] {
        // In order along x, so only those as near that way as the nearest
        // found are looked at.
        let order = others.indices.sorted { (edit.positions[others[$0]].x, $0) < (edit.positions[others[$1]].x, $1) }
        let at = order.map { edit.positions[others[$0]] }, facing = order.map { edit.normal(at: others[$0]) }
        guard !at.isEmpty else { return points.map { _ in .infinity } }
        let asked = points.map { edit.positions[$0] }
        var out = [Float](repeating: 0, count: points.count)
        let runs = max(1, min(8, points.count / 500)), each = (points.count + runs - 1) / runs
        out.withUnsafeMutableBufferPointer { out in
            nonisolated(unsafe) let out = out
            DispatchQueue.concurrentPerform(iterations: runs) { r in
                for k in (r * each)..<min(asked.count, (r + 1) * each) {
                    let q = asked[k]
                    var least = Float.infinity, best = 0
                    func look(_ i: Int) -> Bool {
                        let d = q - at[i]
                        guard d.x * d.x <= least else { return false }
                        let l = sculptDot(d, d)
                        if l < least || (l == least && order[i] < order[best]) { (least, best) = (l, i) }
                        return true
                    }
                    var lo = 0, hi = at.count
                    while lo < hi {
                        let mid = (lo + hi) / 2
                        if at[mid].x < q.x { lo = mid + 1 } else { hi = mid }
                    }
                    var up = lo, down = lo - 1
                    while up < at.count || down >= 0 {
                        if up < at.count { up = look(up) ? up + 1 : at.count }
                        if down >= 0 { down = look(down) ? down - 1 : -1 }
                    }
                    let d = q - at[best], side = sculptDot(d, facing[best])
                    // Far off to one side, the way it faces says little: how far
                    // away it is does.
                    out[k] = side < 0 ? -least.squareRoot() : max(side, least.squareRoot() * 0.5)
                }
            }
        }
        return out
    }

    /// Every point joined to `from`: through points of `within` when that is
    /// given, and never through one of `but`.
    private static func joined(_ edit: SculptEditMesh, to from: Int, within: Set<Int>? = nil, but: Set<Int> = []) -> Set<Int> {
        var out: Set<Int> = [from], open = [from]
        while let p = open.popLast() {
            for q in edit.neighbours(p) where within?.contains(q) != false && !but.contains(q) && out.insert(q).inserted { open.append(q) }
        }
        return out
    }

    /// The triangles to take out so that all of `eaten` goes, and the one
    /// ring round them, in the order the triangles that stay read it. Nil
    /// when no one ring can be had.
    private static func opening(_ edit: SculptEditMesh, _ eaten: Set<Int>, most: Int) -> (triangles: [Int], ring: [Int])? {
        guard !eaten.isEmpty else { return nil }
        var gone = eaten
        for _ in 0..<60 {
            guard gone.count < most else { return nil }
            var out: Set<Int> = []
            for p in gone { for t in edit.around[p] { out.insert(Int(t)) } }
            // Every edge between one that goes and one that stays.
            var next: [Int: Int] = [:], pinched: [Int] = []
            for t in out.sorted() {
                let c = edit.triangles[t], k = [Int(c.x), Int(c.y), Int(c.z)]
                for i in 0..<3 {
                    let a = k[i], b = k[(i + 1) % 3]
                    guard edit.sharing(a, b).contains(where: { !out.contains($0) }) else { continue }
                    // The one that stays reads it from b to a.
                    if next[b] != nil { pinched.append(b) }
                    next[b] = a
                }
            }
            if !pinched.isEmpty {
                gone.formUnion(pinched)
                continue
            }
            var rings: [[Int]] = [], seen: Set<Int> = []
            for a in next.keys.sorted() where !seen.contains(a) {
                var ring: [Int] = [], at = a
                while seen.insert(at).inserted {
                    ring.append(at)
                    guard let n = next[at] else { return nil }
                    at = n
                }
                rings.append(ring)
            }
            guard let longest = rings.indices.max(by: { rings[$0].count < rings[$1].count }), rings[longest].count > 5 else { return nil }
            if rings.count == 1 { return (out.sorted(), rings[longest]) }
            // What is left standing inside it goes too.
            for i in rings.indices where i != longest { gone.formUnion(rings[i]) }
        }
        return nil
    }

    /// Joins two rings that run the same way with the strip whose edges are
    /// shortest over all.
    private static func sew(_ edit: inout SculptEditMesh, _ a: [Int], _ b: [Int]) {
        var least = Float.infinity, i0 = 0, j0 = 0
        for i in a.indices { for j in b.indices {
            let l = sculptLength(edit.positions[a[i]] - edit.positions[b[j]])
            if l < least { (least, i0, j0) = (l, i, j) }
        } }
        let n = a.count, m = b.count, wide = m + 1
        func at(_ i: Int) -> Int { a[(i0 + i) % n] }
        func on(_ j: Int) -> Int { b[(j0 + j) % m] }
        var cost = [Float](repeating: .infinity, count: (n + 1) * wide), fromA = [Bool](repeating: false, count: (n + 1) * wide)
        cost[0] = 0
        // Once round each: never the whole of one before any of the other.
        for i in 0...n { for j in 0...m where i + j > 0 && !(i == n && j == 0) && !(i == 0 && j == m) {
            let l = sculptLength(edit.positions[at(i)] - edit.positions[on(j)])
            let viaA = i > 0 ? cost[(i - 1) * wide + j] : .infinity, viaB = j > 0 ? cost[i * wide + j - 1] : .infinity
            fromA[i * wide + j] = viaA <= viaB
            cost[i * wide + j] = min(viaA, viaB) + l
        } }
        var i = n, j = m, strip: [(Int, Int, Int)] = []
        while i + j > 0 {
            if fromA[i * wide + j] {
                strip.append((at(i), at(i - 1), on(j)))
                i -= 1
            } else {
                strip.append((on(j - 1), on(j), at(i)))
                j -= 1
            }
        }
        for t in strip.reversed() { edit.sew(t.0, t.1, t.2) }
    }
}

extension SculptBrushRun {

    /// How far the skin climbs what is grown.
    var root: Float { Float(max(0, min(1, stroke.shape.root ?? SculptShape.root))) }

    /// What is laid of a row at `at`, `t` of the way along the stroke.
    mutating func spike(_ edit: inout SculptEditMesh, t: Float, ahead: SIMD3<Float>) {
        let shape = stroke.shape
        let big = Float(shape.scale(at: Double(t))), sway = Float(shape.vary ?? 0.25)
        let long = Float(shape.length ?? stroke.radius * 3)
        for (f, frame) in frames.enumerated() {
            // One on the middle line, not two in one place.
            if f > 0, frames[0..<f].contains(where: { sculptLength($0.center - frame.center) < radius * 0.8 }) { continue }
            let number = UInt32(truncatingIfNeeded: grown)
            func luck(_ k: UInt32) -> Float { SculptNoise.luck(number &* 8 &+ k, UInt32(truncatingIfNeeded: shape.seed ?? 1)) * sway }
            let n = surface(edit, frame.seed)
            let travel = sculptLength(ahead) > 0 ? frame.across.way(ahead / sculptLength(ahead)) : .zero
            var to = n + travel * 0.6
            if let l = shape.lean {
                let want = frame.across.way(SculptMesh.float(l))
                to = want / max(sculptLength(want), 1e-9)
            }
            to += (sculptCross(n, travel) * luck(1) + travel * luck(2)) * 0.35
            to /= max(sculptLength(to), 1e-9)
            var out = n + to * 0.7
            // Pointing back into the body, it leaves the skin sideways.
            if sculptLength(out) < 0.2 { out = n }
            out /= max(sculptLength(out), 1e-9)
            let size = big * (1 + luck(3) * 0.5), l = long * size
            let on = edit.positions[frame.seed]
            let line = [on, on + out * (l * 0.34), on + out * (l * 0.55) + to * (l * 0.14), on + out * (l * 0.6) + to * (l * 0.42)]
            var spike = SculptSpike(line: line, radius: radius * size)
            spike.swell = Float(shape.swell ?? 0)
            spike.flat = Float(shape.flat ?? 0)
            spike.side = sculptCross(n, travel)
            spike.ridges = shape.ridges ?? 0
            spike.flutes = shape.flutes ?? 0
            spike.vary = Float(shape.vary ?? 0.5)
            spike.seed = number &+ UInt32(f)
            spike.flare = 0.14
            spike.foot = root > 0 ? radius * size * (0.3 + 1.1 * root) : 0
            guard let m = spike.mesh(detail: target) else { continue }
            let piece = edit.append(m)
            // One with a root is made firm where its skin ends.
            if root == 0 { edit.keepSkin(piece.points, firm: true) }
            if root > 0 { roots.append(SculptRoot(center: on, facing: n, along: out, radius: radius * size, core: spike.core(), height: root, vary: spike.vary, seed: frame.seed, across: frame.across, luck: spike.seed, piece: piece)) }
        }
        grown += 1
    }

    /// The way the surface faces round `p`, over about the spike's own width.
    private func surface(_ edit: SculptEditMesh, _ p: Int) -> SIMD3<Float> {
        var n = SIMD3<Float>.zero
        for q in edit.within(radius, of: edit.positions[p], from: p) { n += edit.normal(at: q) }
        let l = sculptLength(n)
        return l > 0 ? n / l : edit.normal(at: p)
    }

    /// Which way the root of a horn going `way` leaves the skin facing `n`:
    /// never flatter than about 40 degrees, as a horn that lies back comes
    /// out of the skull first and then bends.
    static func out(_ way: SIMD3<Float>, _ n: SIMD3<Float>) -> SIMD3<Float> {
        let rise = sculptDot(way, n)
        guard rise < 0.65 else { return way }
        var flat = way - n * rise
        let l = sculptLength(flat)
        guard l > 1e-5 else { return n }
        flat /= l
        return flat * 0.76 + n * 0.65
    }

    /// How far the skin falls away round the rim of a horn that leaves it at
    /// `frame` along `up`, never more than its radius.
    private func hollow(_ edit: SculptEditMesh, _ frame: Frame, along up: SIMD3<Float>) -> Float {
        var low: Float = 0
        for q in edit.within(radius * 2, of: frame.center, from: frame.seed) {
            let d = edit.positions[q] - frame.center, h = sculptDot(d, up), out = sculptLength(d - up * h) / radius
            if out > 0.85, out < 1.2 { low = min(low, h) }
        }
        return min(-low, radius)
    }

    /// The horn along what has been drawn of it so far, in place of the one
    /// before.
    mutating func horn(_ edit: inout SculptEditMesh, _ path: [SIMD3<Float>]) {
        for piece in horns { edit.remove(piece) }
        horns = []
        roots = []
        guard path.count > 1 else { return }
        for (f, frame) in frames.enumerated() {
            if f > 0, frames[0..<f].contains(where: { sculptLength($0.center - frame.center) < radius * 0.8 }) { continue }
            // The root comes to the skin, the tip stays where it was drawn,
            // and the line between gives way.
            let n = surface(edit, frame.seed)
            // Where the skin falls away from under the root, the root is
            // run on down after it, or its round end would stand out like a
            // cap. The rest of the horn stays where it was drawn.
            let way = frame.across.way(path[1] - path[0]), way1 = way / max(sculptLength(way), 1e-9), up = root > 0 ? Self.out(way1, n) : way1
            let from = frame.center - frame.across.point(path[0]), under = hollow(edit, frame, along: up) + radius * 0.3 * min(1, root * 2)
            var far: [Float] = [0]
            for i in 1..<path.count { far.append(far[i - 1] + sculptLength(path[i] - path[i - 1])) }
            let whole = max(far[path.count - 1], 1e-9)
            let line = path.indices.map { frame.across.point(path[$0]) + from * (1 - far[$0] / whole) }
            var spike = SculptSpike(line: line, radius: radius)
            spike.leaves = up
            spike.under = under
            spike.into = -n
            spike.flat = Float(stroke.shape.flat ?? 0)
            spike.ridges = stroke.shape.ridges ?? 0
            spike.flutes = stroke.shape.flutes ?? 0
            spike.cut = Float(stroke.strength) * 2
            spike.swell = Float(stroke.shape.swell ?? 0)
            spike.vary = Float(stroke.shape.vary ?? 0.5)
            spike.seed = UInt32(truncatingIfNeeded: stroke.shape.seed ?? 1)
            let bend = frame.across.way(sculptCross(path[1] - path[0], path[path.count - 1] - path[0]))
            // A mirrored bend turns the other way round; which side is thin
            // is the same either way.
            spike.side = bend
            spike.tip = 0.022
            spike.foot = root > 0 ? under + radius * (0.3 + 1.1 * root) : 0
            spike.flare = 0.14
            guard let m = spike.mesh(detail: target) else { continue }
            let piece = edit.append(m)
            horns.append(piece)
            if root == 0 { edit.keepSkin(piece.points, firm: true) }
            if root > 0 { roots.append(SculptRoot(center: frame.center, facing: n, along: up, radius: radius, core: spike.core(), height: root, vary: spike.vary, seed: frame.seed, across: frame.across, luck: spike.seed, piece: piece)) }
        }
    }
}
