import Foundation

// MARK: - Horns and spikes
//
// Tapered pieces grown out of a sculpt: one horn along a line drawn through
// space, or a row of spikes, teeth, claws or spines along a line on the
// surface. Each is a closed piece of its own in the same sculpt, its root
// sunk under the skin, so its foot is a crisp seam as a tooth's is and its
// tip is as sharp as it is drawn; Remesh joins it to the body when one skin
// is wanted. A piece is rings round a curved line, fewer points to a ring as
// it narrows, so its triangles stay even to the very tip.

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
    /// How uneven its rings are, 0 to 1, and its own chance.
    var vary: Float = 0.5
    var seed: UInt32 = 1
    /// How it narrows: 1 a straight cone, less keeps it full for longer.
    var taper: Float = 0.8

    /// The line as a smooth curve, evenly walked.
    private func curve() -> [SIMD3<Float>] {
        guard line.count > 2 else { return line }
        var out = [line[0]]
        for i in 0..<(line.count - 1) {
            let a = line[max(i - 1, 0)], b = line[i], c = line[i + 1], d = line[min(i + 2, line.count - 1)]
            for k in 1...12 {
                let t = Float(k) / 12, t2 = t * t, t3 = t2 * t
                let p0 = b * 2, p1 = (c - a) * t, p2 = (a * 2 - b * 5 + c * 4 - d) * t2, p3 = (b * 3 - a - c * 3 + d) * t3
                out.append((p0 + p1 + p2 + p3) * 0.5)
            }
        }
        return out
    }

    /// The piece, its triangles about `detail` long at the root.
    func mesh(detail: Float) -> SculptMesh? {
        let path = curve()
        var far: [Float] = [0]
        for i in 1..<max(path.count, 1) where path.count > 1 { far.append(far[i - 1] + sculptLength(path[i] - path[i - 1])) }
        guard let length = far.last, length > radius * 0.05, radius > 0 else { return nil }
        var edge = max(min(detail, radius / 3), radius * 2 * .pi / 72)
        if flutes > 0 { edge = max(min(edge, radius * 2 * .pi / Float(flutes) / 7), radius * 2 * .pi / 260) }
        if ridges > 0 { edge = max(min(edge, length / Float(ridges) / 8), radius * 2 * .pi / 200) }
        let tip: Float = 0.045
        func width(_ s: Float) -> Float {
            let t = max(0, min(1, s / length))
            var r = radius * (pow(1 - t, taper) * (1 - tip) + tip)
            // The root spreads a little, as gum round a tooth.
            r *= 1 + 0.14 * max(0, 1 - s / (radius * 0.7)) * max(0, 1 - s / (radius * 0.7))
            return r
        }
        /// The rings of growth: each starts proud and sinks to the next,
        /// wandering round the horn, some deeper than others, with fine
        /// lines running its length.
        func fluted(_ s: Float, _ a: Float) -> Float {
            guard flutes > 0, s > 0 else { return 0 }
            let t = s / length, about = SIMD3(cos(a), sin(a), 0)
            // They wander, part and run out at lengths of their own.
            let turn = a / (2 * .pi) * Float(flutes) + vary * 0.8 * SculptNoise.smooth(about * 2.2 + SIMD3(0, 0, t * 2.4), seed &+ 4)
            let which = turn.rounded(.down), f = turn - which - 0.5
            let own = SculptNoise.luck(UInt32(bitPattern: Int32(which) % Int32(flutes)), seed &+ 6)
            let end = 0.72 + 0.25 * own * vary, fade = max(0, 1 - t / end)
            let cut = max(0, 1 - abs(f) / 0.3)
            return 0.075 * (1 + 0.6 * own * vary) * cut * cut * (3 - 2 * cut) * min(1, fade * 2.2) * min(1, s / (radius * 0.35))
        }
        func bark(_ s: Float, _ a: Float) -> Float {
            guard ridges > 0, s > 0 else { return 1 - fluted(s, a) }
            let t = s / length, about = SIMD3(cos(a), sin(a), 0)
            let sway = vary * (0.55 * SculptNoise.smooth(about * 1.3 + SIMD3(0, 0, t * Float(ridges) * 0.35), seed) + 0.12 * SculptNoise.smooth(about * 4 + SIMD3(0, 0, t * Float(ridges)), seed &+ 1))
            let at = t * Float(ridges) * (1 + 0.35 * t) + sway, whole = at.rounded(.down), f = at - whole
            let groove = f < 0.2 ? whole : whole + 1
            let deep = 0.1 * (1 + vary * SculptNoise.luck(UInt32(bitPattern: Int32(groove)), seed)) * (1 - t * t)
            let up = 1 - f / 0.2, down = (f - 0.2) / 0.8, fall = f < 0.2 ? up * up * (3 - 2 * up) : down * down * down
            let lines = 0.012 * vary * SculptNoise.smooth(about * 9 + SIMD3(0, 0, t * 2), seed &+ 2)
            return 1 - deep * fall + lines - fluted(s, a)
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
        var s: Float = 0
        while rings.count < 6_000 {
            let r = width(s), step = 2 * Float.pi * r / Float(Self.points(round: r, edge)) * 0.87
            s += step
            guard s < length - width(length) * 0.6 else { break }
            rings.append((s, width(s)))
        }

        var out = SculptMesh()
        // A frame carried along the line, never spinning about it.
        var seen = 0
        func place(_ s: Float) -> (SIMD3<Float>, SIMD3<Float>) {
            if s <= 0 {
                let d = path[1] - path[0], way = d / max(sculptLength(d), 1e-9)
                return (path[0] + way * s, way)
            }
            while seen < far.count - 2, far[seen + 1] < s { seen += 1 }
            let run = far[seen + 1] - far[seen], d = path[seen + 1] - path[seen]
            return (path[seen] + d * (run > 0 ? (s - far[seen]) / run : 0), d / max(sculptLength(d), 1e-9))
        }
        let (root, first) = place(-deep)
        var u = side - first * sculptDot(side, first)
        if sculptLength(u) < 1e-4 { u = sculptCross(abs(first.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0), first) }
        u /= max(sculptLength(u), 1e-9)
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
            let v = sculptCross(way, u), n = Self.points(round: ring.r, edge), start = out.positions.count
            let thin = 1 - 0.72 * flat
            for k in 0..<n {
                let a = 2 * Float.pi * Float(k) / Float(n)
                let r = ring.r * bark(ring.s, a)
                out.positions.append(c + u * (cos(a) * r * thin) + v * (sin(a) * r))
            }
            join(last, (start, n))
            last = (start, n)
        }
        out.positions.append(place(length).0)
        join(last, (out.positions.count - 1, 1))
        return out
    }

    private static func points(round r: Float, _ edge: Float) -> Int { max(6, Int((2 * .pi * r / edge).rounded())) }
}

extension SculptBrushRun {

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
            let travel = sculptLength(ahead) > 0 ? ahead / sculptLength(ahead) * frame.sign : .zero
            var to = n + travel * 0.6
            if let l = shape.lean {
                let want = SIMD3(Float(l.x), Float(l.y), Float(l.z)) * frame.sign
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
            spike.flat = Float(shape.flat ?? 0)
            spike.side = sculptCross(n, travel)
            spike.ridges = shape.ridges ?? 0
            spike.flutes = shape.flutes ?? 0
            spike.vary = Float(shape.vary ?? 0.5)
            spike.seed = number &+ UInt32(f)
            if let m = spike.mesh(detail: target) { edit.append(m) }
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

    /// The horn along what has been drawn of it so far, in place of the one
    /// before.
    mutating func horn(_ edit: inout SculptEditMesh, _ path: [SIMD3<Float>]) {
        for piece in horns { edit.remove(piece) }
        horns = []
        guard path.count > 1 else { return }
        for (f, frame) in frames.enumerated() {
            if f > 0, frames[0..<f].contains(where: { sculptLength($0.center - frame.center) < radius * 0.8 }) { continue }
            // The root comes to the skin, the tip stays where it was drawn,
            // and the line between gives way.
            // One that leaves the skin at a slant is sunk until its root is
            // under it, or the round of it would stand out like a ball.
            let n = surface(edit, frame.seed), way = (path[1] - path[0]) * frame.sign
            let slant = 1 - max(0, sculptDot(n, way / max(sculptLength(way), 1e-9)))
            let from = frame.center - n * (radius * 0.75 * slant) - path[0] * frame.sign
            var far: [Float] = [0]
            for i in 1..<path.count { far.append(far[i - 1] + sculptLength(path[i] - path[i - 1])) }
            let whole = max(far[path.count - 1], 1e-9)
            var spike = SculptSpike(line: path.indices.map { path[$0] * frame.sign + from * (1 - far[$0] / whole) }, radius: radius)
            spike.flat = Float(stroke.shape.flat ?? 0)
            spike.ridges = stroke.shape.ridges ?? 0
            spike.flutes = stroke.shape.flutes ?? 0
            spike.vary = Float(stroke.shape.vary ?? 0.5)
            spike.seed = UInt32(truncatingIfNeeded: stroke.shape.seed ?? 1)
            let bend = sculptCross(path[1] - path[0], path[path.count - 1] - path[0]) * frame.sign
            // A mirrored bend turns the other way round; which side is thin
            // is the same either way.
            spike.side = bend
            if let m = spike.mesh(detail: target) { horns.append(edit.append(m)) }
        }
    }
}
