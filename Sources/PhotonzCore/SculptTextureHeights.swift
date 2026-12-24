import Foundation

// MARK: - How high each texture stands
//
// The shapes of the textures that were never brushes of their own
// (`SculptTextureKind`): what one feather, brick or stitch is, told from the
// seats round a point. Lengths are in sizes of the thing, heights in sizes
// too, 0 the skin as it was.

extension SculptHide {

    /// 0 to 1 as `t` goes from `a` to `b`, eased at both ends.
    @inline(__always)
    private static func ease(_ a: Float, _ b: Float, _ t: Float) -> Float {
        let u = max(0, min(1, (t - a) / (b - a)))
        return u * u * (3 - 2 * u)
    }

    @inline(__always)
    private static func round(_ t: Float) -> Float { t >= 1 || t <= -1 ? 0 : (1 - t * t).squareRoot() }

    /// Where `p` lies in seat `s`: along, across, and up off it, in sizes.
    @inline(__always)
    private func place(_ p: SIMD3<Float>, _ s: Seat) -> SIMD3<Float> {
        let d = p - s.at
        return SIMD3(sculptDot(d, s.along), sculptDot(d, s.across), sculptDot(d, s.up)) / s.size
    }

    func made(at p: SIMD3<Float>, _ bins: SculptBins) -> Float {
        guard let first = seats.first else { return 0 }
        switch kind {
        case .feathers: return feathers(p, bins) * depth
        case .fur: return fur(p, bins) * depth
        case .bark: return bark(p, first.size, bins) * depth
        case .mud: return mud(p, first.size, bins) * depth
        case .rock: return rock(p, first.size, bins) * depth
        case .pores: return pores(p, first.size, bins) * depth
        case .hammered: return hammered(p, bins) * depth
        case .brick: return brick(p, first.size, bins) * depth
        case .cloth: return cloth(p, bins) * depth
        case .knit: return knit(p, bins) * depth
        case .coral: return coral(p, bins) * depth
        case .scales, .pebbles, .wrinkles, .grain: return 0
        }
    }

    // MARK: What grows

    /// A vane each: a round tip, a shaft down its middle, barbs slanting off
    /// it, each row lying over the roots of the next.
    private func feathers(_ p: SIMD3<Float>, _ bins: SculptBins) -> Float {
        var best: Float = 0
        bins.each(near: p) { i in
            let s = seats[i], q = place(p, s), x = q.x, y = q.y + 0.05 * s.luck * vary * x * x
            guard x > -0.9, x < 0.72, abs(y) < 0.34, abs(q.z) < 0.8 else { return }
            // Its outline: a blade widest two thirds along.
            let half = x > 0.15 ? 0.32 * Self.round((x - 0.15) / 0.57) : 0.32 * (1 - 0.35 * (0.15 - x))
            guard abs(y) < half else { return }
            let rim = Self.ease(0, 0.045, half - abs(y)), tilt = max(0, min(1, (x + 0.9) / 1.6))
            let shaft = max(0, 1 - abs(y) / (0.036 * (1.3 - tilt))), side = abs(y) / 0.32
            // A split here and there, where barbs have come apart.
            let line = (x - abs(y) * 1.1) * 11, barb = abs(line - line.rounded()) * 2
            let vane = 0.10 * (1 - side * side) - 0.1 * (1 - barb) * min(1, side * 5)
            best = max(best, s.size * s.cover * (rim * (0.16 + 0.62 * tilt + vane) + 0.13 * shaft * (2 - shaft) * rim))
        }
        return best
    }

    /// Locks drawn to a point, each of a few strands, lying over each other.
    private func fur(_ p: SIMD3<Float>, _ bins: SculptBins) -> Float {
        var best: Float = 0
        bins.each(near: p) { i in
            let s = seats[i], q = place(p, s), x = q.x
            guard x > -0.6, x < 0.8, abs(q.z) < 0.8 else { return }
            let t = (x + 0.6) / 1.4
            // It bends as it goes, one way or the other.
            let y = q.y - (0.3 * s.luck * t * t + 0.05 * sin(t * 6 + s.luck * 9)) * (0.4 + 0.6 * vary)
            let half = 0.2 * (1 - t * t * t) * (0.55 + 0.45 * min(1, t * 4))
            guard abs(y) < half else { return }
            let v = y / half
            let n = v * 1.3 + s.luck * 3, strand = abs(n - n.rounded()) * 2
            best = max(best, s.size * s.cover * Self.round(v) * (0.2 + 0.72 * t - 0.2 * strand * strand) * (1 + 0.25 * s.luck * vary))
        }
        return best
    }

    /// Skin seen close: shallow lines crossing, and a pin prick where they
    /// meet, some deep and some hardly there.
    private func pores(_ p: SIMD3<Float>, _ size: Float, _ bins: SculptBins) -> Float {
        let q = p / size
        let at = p + SIMD3(SculptNoise.smooth(q * 1.3, seed &+ 51), SculptNoise.smooth(q * 1.3, seed &+ 53), SculptNoise.smooth(q * 1.3, seed &+ 57)) * (size * 0.3)
        guard let who = nearest(at, 1, bins) else { return 0 }
        let s = seats[who], v = place(p, s)
        let line = max(0, 1 - edge(at, who, 1, bins) / (s.size * 0.1))
        // A pore sits off its cell's middle, longer one way than the other.
        let x = v.x - 0.15 * s.luck, y = v.y - 0.15 * s.tiltOwn, deep = 0.55 + 0.45 * s.luck
        let pit = max(0, 1 - (x * x * 1.4 + y * y) / 0.045)
        return s.size * s.cover * max(0, 1 + 0.3 * SculptNoise.smooth(q * 0.8, seed &+ 83) - 0.2 * line - 0.95 * deep * pit.squareRoot())
    }

    /// Cups that crowd each other, each with a raised rim, a sunken middle
    /// and thin walls running in to it.
    private func coral(_ p: SIMD3<Float>, _ bins: SculptBins) -> Float {
        guard let who = nearest(p, 1, bins) else { return 0 }
        let s = seats[who], v = place(p, s), e = edge(p, who, 1, bins) / s.size
        let far = (v.x * v.x + v.y * v.y).squareRoot()
        // 0 in its middle to 1 where the next begins: rounder the further in.
        let out = far / max(far + max(e, 0), 1e-6)
        let n = Float(12 + Int((s.luck * 2).rounded())), turn = SculptNoise.fan(v.x, v.y) * n, fin = 1 - abs(turn - turn.rounded()) * 2
        let rim = Self.ease(0.3, 0.68, out) * (1 - 0.62 * Self.ease(0.74, 1, out)), ribs = (fin - 0.5) * 0.3 * Self.ease(0.12, 0.45, out)
        // A small knob stands in the pit.
        return s.size * s.cover * max(0, 0.12 + 0.8 * rim * (1 + 0.15 * vary * s.luck) + ribs + 0.14 * max(0, 1 - far / 0.07))
    }

    // MARK: What the ground makes

    /// The seat nearest `p`, cells drawn out `long` times along; nil where
    /// none is near.
    @inline(__always)
    private func nearest(_ p: SIMD3<Float>, _ long: Float, _ bins: SculptBins) -> Int? {
        var one: Float = 2.4, who: Int?
        bins.each(near: p) { i in
            var q = place(p, seats[i])
            q.x /= long
            let d = sculptDot(q, q)
            if d < one { (one, who) = (d, i) }
        }
        return who
    }

    /// How far in from the edge of cell `who` the point lies, the width of
    /// the crack between two the same all along it.
    @inline(__always)
    private func edge(_ p: SIMD3<Float>, _ who: Int, _ long: Float, _ bins: SculptBins) -> Float {
        let s = seats[who]
        func flat(_ v: SIMD3<Float>) -> SIMD3<Float> { long == 1 ? v : v - s.along * (sculptDot(v, s.along) * (1 - 1 / long)) }
        let v = flat(p - s.at)
        var least = Float.infinity
        bins.each(near: p) { i in
            guard i != who else { return }
            let to = flat(seats[i].at - s.at), l = sculptLength(to)
            guard l > 0 else { return }
            // The line between them stands nearer the smaller.
            least = min(least, l * s.size / (s.size + seats[i].size) - sculptDot(v, to) / l)
        }
        return least
    }

    /// Long plates with deep furrows between, flaking along their length.
    private func bark(_ p: SIMD3<Float>, _ size: Float, _ bins: SculptBins) -> Float {
        let q = p / size, bend = SIMD3(SculptNoise.smooth(q * 0.7, seed &+ 51), SculptNoise.smooth(q * 0.7, seed &+ 53), SculptNoise.smooth(q * 0.7, seed &+ 57))
        let fray = SIMD3(SculptNoise.smooth(q * 3.6, seed &+ 71), SculptNoise.smooth(q * 3.6, seed &+ 73), SculptNoise.smooth(q * 3.6, seed &+ 77))
        let at = p + (bend * 0.24 + fray * 0.1) * size, long: Float = 3.7
        guard let who = nearest(at, long, bins) else { return 0 }
        let s = seats[who], e = edge(at, who, long, bins) / s.size, d = p - s.at
        let x = sculptDot(d, s.along) / size, y = sculptDot(d, s.across) / size
        // Steep walls down to the furrow, and a top made of layers: each
        // flake ends in a step.
        let wall = Self.ease(0.01, 0.17, e)
        let flakes = (SculptNoise.smooth(SIMD3(x * 0.9, y * 4.5, s.luck * 9), seed &+ 61) + 1) * 1.6, step = flakes.rounded(.down)
        let layer = (step + Self.ease(0, 0.35, flakes - step)) / 3
        let fine = SculptNoise.smooth(SIMD3(x * 1.8, y * 11, s.luck * 9), seed &+ 63)
        return s.size * s.cover * wall * (0.52 + 0.16 * vary * s.luck + 0.42 * layer + 0.1 * fine)
    }

    /// Plates that shrank apart and curled a little at their rims, some
    /// begun to crack again.
    private func mud(_ p: SIMD3<Float>, _ size: Float, _ bins: SculptBins) -> Float {
        let q = p / size
        let at = p + SIMD3(SculptNoise.smooth(q * 3, seed &+ 51), SculptNoise.smooth(q * 3, seed &+ 53), SculptNoise.smooth(q * 3, seed &+ 57)) * (size * 0.06)
        guard let who = nearest(at, 1, bins) else { return 0 }
        let s = seats[who], e = edge(at, who, 1, bins) / s.size, v = place(at, s)
        let wall = Self.ease(0.02, 0.075, e), curl = max(0, 1 - e / 0.28)
        // A second crack in from one side, that has not got across yet.
        let hair = max(0, 1 - abs(v.y + 0.12 * s.tiltOwn) / 0.03) * Self.ease(-0.05, 0.1, v.x - 0.3 * s.luck)
        return s.size * s.cover * wall * (0.8 + 0.2 * curl * curl + 0.14 * vary * s.luck - 0.55 * hair + 0.07 * SculptNoise.smooth(q * 6, seed &+ 83))
    }

    /// Broken faces, each with a lean of its own, meeting in hard edges.
    private func rock(_ p: SIMD3<Float>, _ size: Float, _ bins: SculptBins) -> Float {
        let q = p / size
        var best: Float = 0
        bins.each(near: p) { i in
            let s = seats[i], v = place(p, s)
            guard v.x * v.x + v.y * v.y < 1.7 else { return }
            // A flat top that falls off along five lines round it.
            var down: Float = 0
            for k in 0..<5 {
                let l = SculptNoise.luck(UInt32(truncatingIfNeeded: i &* 5 &+ k), seed &+ 21), a = (Float(k) + 0.5 * l) * (2 * .pi / 5)
                down = max(down, (v.x * cos(a) + v.y * sin(a) - 0.14 - 0.12 * l) * (1.1 + 0.5 * l))
            }
            let top = 0.8 + (0.12 + 0.3 * vary) * s.luck + 0.3 * (v.x * SculptNoise.luck(UInt32(truncatingIfNeeded: i), seed &+ 41) + v.y * SculptNoise.luck(UInt32(truncatingIfNeeded: i), seed &+ 43))
            best = max(best, s.size * s.cover * (top - down))
        }
        let rough = SculptNoise.smooth(q * 4, seed &+ 83) * 0.05 + SculptNoise.smooth(q * 9, seed &+ 87) * 0.03
        return max(0, best + size * rough * min(1, best / (size * 0.2)))
    }

    // MARK: What hands make

    /// Shallow round dents, a crisp ridge left standing where two meet.
    private func hammered(_ p: SIMD3<Float>, _ bins: SculptBins) -> Float {
        var least: Float = 0.62, big: Float = 0, cover: Float = 0
        bins.each(near: p) { i in
            let s = seats[i], q = place(p, s), d = q.x * q.x + q.y * q.y
            guard d < 1.3 else { return }
            let deep = d * (1 + 0.5 * vary * s.tiltOwn) + 0.14 * vary * s.luck
            if deep < least { (least, big, cover) = (deep, s.size, s.cover) }
        }
        return big * cover * max(0, least)
    }

    /// Bricks with worn edges, some a little proud, in a bed of mortar. Each
    /// reaches as far as the joint half way to the next, so where courses do
    /// not quite meet the bricks there are cut to fit, as a mason cuts them.
    private func brick(_ p: SIMD3<Float>, _ size: Float, _ bins: SculptBins) -> Float {
        let q = p / size
        var one = Float.infinity, two = Float.infinity, who = -1, at = SIMD3<Float>.zero
        bins.each(near: p) { i in
            let v = place(p, seats[i])
            guard abs(v.z) < 0.6 else { return }
            // How far past its own side of the joint, round at the corners.
            let a = abs(v.x) - 0.5, b = abs(v.y) - 0.21, c = SIMD2(max(a + 0.06, 0), max(b + 0.06, 0))
            let out = (c.x * c.x + c.y * c.y).squareRoot() + min(max(a, b) + 0.06, 0) - 0.06
            if out < one { (two, one, who, at) = (one, out, i, v) } else if out < two { two = out }
        }
        guard who >= 0 else { return 0 }
        let s = seats[who], wear = SculptNoise.smooth(q * 5, seed &+ 51) * 0.014 * (0.4 + vary * 1.2)
        let wall = Self.ease(0.026, 0.07, min((two - one) / 2, 0.09 - one) + wear)
        guard wall > 0 else { return 0 }
        let pit = min(0, SculptNoise.smooth(q * 11 + SIMD3(repeating: s.luck * 9), seed &+ 83) + 0.35)
        let lean = at.x * SculptNoise.luck(UInt32(truncatingIfNeeded: who), seed &+ 41) * 0.2
        return s.size * s.cover * wall * (0.82 + 0.1 * SculptNoise.smooth(q * 6, seed &+ 85) + vary * (0.34 * s.luck + 0.25 * pit + lean))
    }

    /// Threads over and under each other, each a little twisted.
    private func cloth(_ p: SIMD3<Float>, _ bins: SculptBins) -> Float {
        var best: Float = 0
        /// One thread where it comes over: `x` along it.
        func over(_ x: Float, _ y: Float) -> Float {
            guard abs(x) < 0.5, abs(y) < 0.225 else { return 0 }
            let twist = (x * 0.75 + y) * 9, ply = abs(twist - twist.rounded()) * 2
            return (0.25 + 0.75 * cos(x * .pi)) * Self.round(y / 0.225) * (1 - 0.1 * ply)
        }
        bins.each(near: p) { i in
            let s = seats[i], v = place(p, s)
            guard abs(v.x) < 1, abs(v.y) < 1, abs(v.z) < 0.6 else { return }
            var h = over(v.x, v.y) * (1 + 0.3 * vary * s.luck)
            h = max(h, over(v.y, v.x - 0.5), over(v.y, v.x + 0.5))
            h = max(h, over(v.y - 0.5, v.x), over(v.y + 0.5, v.x))
            best = max(best, s.size * s.cover * h)
        }
        return best
    }

    /// Stitches: two fat strands leaning together, each over the root of the
    /// next, in columns.
    private func knit(_ p: SIMD3<Float>, _ bins: SculptBins) -> Float {
        var best: Float = 0
        bins.each(near: p) { i in
            let s = seats[i], v = place(p, s)
            guard abs(v.x) < 0.8, abs(v.y) < 0.62, abs(v.z) < 0.7 else { return }
            // One leg, the other its mirror: from the middle out as it goes.
            let y = abs(v.y) - 0.24, c: Float = 0.88, n: Float = 0.475
            let a = v.x * c + y * n, b = y * c - v.x * n
            let along = a / 0.56, across = b / 0.205
            let out = along * along + across * across
            guard out < 1 else { return }
            let ply = (a * 1.1 + b * 2.4) * 4.2, strand = abs(ply - ply.rounded()) * 2
            best = max(best, s.size * s.cover * (1 - out).squareRoot() * (0.72 + 0.3 * along) * (1 - 0.12 * strand) * (1 + 0.2 * vary * s.luck))
        }
        return best
    }
}

extension SculptHide.Seat {
    /// A second number of its own, -1 to 1.
    var tiltOwn: Float { max(-1, min(1, tilt.x)) }
}
