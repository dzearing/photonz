import Foundation

// MARK: - Masks
//
// A mask covers part of a sculpt so that brushes leave it alone: painted on
// with a brush of its own, kept a number a point beside the points
// (`SculptMesh.mask`), and heeded where points are moved
// (`SculptEditMesh.move`), so every brush there is or will be heeds it. Half
// covered, a point goes half as far.
//
// A masked area can also be lifted off as a shell with a thickness, armour or
// a sleeve: cut along the line where the mask is half, not along triangles,
// so its rim is smooth however coarse they are, then remeshed.

/// What can be done to a whole mask at once.
public enum SculptMaskChange: String, CaseIterable, Codable, Hashable, Sendable {
    /// What was covered is not, and the rest is.
    case invert
    /// Its edge made softer.
    case blur
    /// Taken away.
    case clear

    public var title: String { "\(rawValue.capitalized) Mask" }
}

extension SculptMesh {
    /// Whether the surface at `at`, a place on it, is wholly masked.
    public func isCovered(at: Vec3) -> Bool {
        guard let mask, let near = positions.indices.min(by: { sculptSpan(positions[$0], at) < sculptSpan(positions[$1], at) }) else { return false }
        return mask[near] >= 250
    }

    private func sculptSpan(_ p: SIMD3<Float>, _ q: Vec3) -> Float {
        let d = p - SIMD3(Float(q.x), Float(q.y), Float(q.z))
        return sculptDot(d, d)
    }
}

extension SculptBrushRun {

    /// One dab of the mask brush. Triangles are split only along its rim, so
    /// its edge is clean where the surface is coarse.
    mutating func cover(_ edit: inout SculptEditMesh, _ strength: Float) {
        edit.minds = false
        defer { edit.minds = true }
        refineRim(&edit)
        var owned = regions(edit)
        _ = printed(edit, &owned)
        for (p, _, w) in owned {
            let was = edit.mask.isEmpty ? 0 : edit.mask[p], to = UInt8(max(0, min(255, (w * strength * 255).rounded())))
            edit.setMask(p, stroke.invert ? min(was, 255 - to) : max(was, to))
        }
    }

    /// Splits what is still coarse under the ring before a picture is
    /// pressed, or one press would be as rough as the clay was. It moves
    /// nothing.
    mutating func refineFirst(_ edit: inout SculptEditMesh) {
        let long = target * target * 1.8
        let coarse = regions(edit).map(\.0).filter { p in
            edit.neighbours(p).contains { q in
                let d = edit.positions[q] - edit.positions[p]
                return sculptDot(d, d) > long
            }
        }
        guard !coarse.isEmpty else { return }
        edit.refine(edit.withRing(coarse), detail: target, ease: false, curved: true)
        reseed(edit, near: coarse)
    }

    /// Makes coarse clay fine ahead of a line drawn on it, on the curve it has,
    /// and eases the folds between its old triangles out before the line is
    /// cut. They cannot be seen on wide triangles, but split into fine ones
    /// they stay where they were, and every clay darkens a fold: a newcomer's
    /// shut eye, creased over a lid just laid on, had ragged teeth all along
    /// it. Clay already as fine as the line is left as it is.
    mutating func softenFirst(_ edit: inout SculptEditMesh) {
        let long = target * target * 4, reach = radius * 1.6, full = radius * 1.2
        var near: [Int] = [], coarse: [Int] = [], wide: Float = 0
        for frame in frames {
            for p in edit.within(reach, of: frame.center, from: frame.seed) where !edit.isHidden(p) {
                near.append(p)
                let most = edit.neighbours(p).reduce(Float(0)) { max($0, sculptDot(edit.positions[$1] - edit.positions[p], edit.positions[$1] - edit.positions[p])) }
                if most > long { (coarse, wide) = (coarse + [p], max(wide, most)) }
            }
        }
        if !coarse.isEmpty {
            let count = edit.positions.count
            let patch = edit.refine(edit.withRing(coarse), detail: target, ease: false, curved: true)
            for p in patch where p >= count { (unsoftened[p], near) = (1, near + [p]) }
            for p in coarse where !edit.deadPoint[p] && unsoftened[p] == nil { unsoftened[p] = 1 }
            coarseWidth = max(coarseWidth, wide.squareRoot())
            reseed(edit, near: coarse)
        }
        guard !unsoftened.isEmpty else { return }
        // More the nearer the line is, all of it before the ring gets there.
        var todo: [(Int, Float)] = []
        for p in near where !edit.deadPoint[p] {
            guard let left = unsoftened[p], left > 0 else { continue }
            let d = frames.reduce(Float.infinity) { min($0, sculptLength(edit.positions[p] - $1.center)) }
            let share = min(left, max(0, min(1, (reach - d) / (reach - full))))
            guard share > 0 else { continue }
            unsoftened[p] = left - share
            todo.append((p, share * 0.5))
        }
        // As many goes as reach a third of the way across an old triangle.
        let across = coarseWidth / target / 3
        edit.ease(todo, times: Int(min(24, max(2, across * across * 4))))
    }

    /// Splits the triangles along the edge of what a dab marks, so the edge
    /// is clean, and moves nothing.
    mutating func refineRim(_ edit: inout SculptEditMesh) {
        // Only where it is still coarse: a rim remade at every dab frays.
        let long = target * target * 1.8
        let isTextured = stroke.shape.texture != nil
        let rim = regions(edit).filter { isTextured || $0.2 < 0.98 }.map(\.0).filter { p in
            edit.neighbours(p).contains { q in
                let d = edit.positions[q] - edit.positions[p]
                return sculptDot(d, d) > long
            }
        }
        if !rim.isEmpty {
            edit.refine(edit.withRing(rim), detail: target, ease: false)
            reseed(edit, near: rim)
        }
    }
}

extension SculptMesh {

    /// Whether any of it is masked.
    public var isMasked: Bool { mask?.contains { $0 > 0 } ?? false }

    /// The mesh with its mask changed as a whole.
    public func masked(_ change: SculptMaskChange) -> SculptMesh {
        var out = self
        switch change {
        case .clear: out.mask = nil
        case .invert: out.mask = mask.map { $0.map { 255 - $0 } } ?? [UInt8](repeating: 255, count: positions.count)
        case .blur:
            guard let mask else { return self }
            var now = mask.map(Float.init)
            for _ in 0..<4 { now = averaged(now) }
            out.mask = now.map { UInt8(max(0, min(255, $0.rounded()))) }
        }
        if !out.isMasked { out.mask = nil }
        return out
    }

    /// Each point's value halfway to the middle of its neighbours'.
    private func averaged(_ v: [Float]) -> [Float] {
        var sum = [Float](repeating: 0, count: v.count), n = sum
        for t in triangles {
            let (a, b, c) = (Int(t.x), Int(t.y), Int(t.z))
            sum[a] += v[b] + v[c]
            sum[b] += v[c] + v[a]
            sum[c] += v[a] + v[b]
            n[a] += 2
            n[b] += 2
            n[c] += 2
        }
        return v.indices.map { n[$0] > 0 ? (v[$0] + sum[$0] / n[$0]) / 2 : v[$0] }
    }

    // MARK: Extract

    /// The masked area as a closed shell standing `thickness` off the
    /// surface, meshed at `detail` or as fine as the thickness needs.
    public func extracted(thickness: Double, detail: Double) throws -> SculptMesh {
        guard thickness > 0, thickness.isFinite else { throw SculptError("a thickness is above 0") }
        guard let mask, mask.contains(where: { $0 >= 128 }) else { throw SculptError("nothing is masked; paint a mask over what to extract first") }

        // The way each point faces, evened out a little, so a wrinkle does
        // not fan its shell apart.
        var facing = normals
        for _ in 0..<3 {
            var next = facing
            for t in triangles {
                let (a, b, c) = (Int(t.x), Int(t.y), Int(t.z)), n = facing[a] + facing[b] + facing[c]
                next[a] += n
                next[b] += n
                next[c] += n
            }
            facing = next.map { n in
                let l = sculptLength(n)
                return l > 0 ? n / l : SIMD3(0, 1, 0)
            }
        }

        // The area, cut where the mask is half.
        var points: [SIMD3<Float>] = [], ways: [SIMD3<Float>] = [], area: [SIMD3<UInt32>] = []
        var kept = [Int32](repeating: -1, count: positions.count), cuts: [UInt64: UInt32] = [:]
        func corner(_ p: Int) -> UInt32 {
            if kept[p] < 0 {
                kept[p] = Int32(points.count)
                points.append(positions[p])
                ways.append(facing[p])
            }
            return UInt32(kept[p])
        }
        func cut(_ a: Int, _ b: Int) -> UInt32 {
            let key = UInt64(min(a, b)) << 32 | UInt64(max(a, b))
            if let was = cuts[key] { return was }
            let ma = Float(mask[a]), mb = Float(mask[b])
            let t = max(0.02, min(0.98, (127.5 - ma) / (mb - ma)))
            cuts[key] = UInt32(points.count)
            points.append(positions[a] + (positions[b] - positions[a]) * t)
            ways.append(facing[a] + (facing[b] - facing[a]) * t)
            return UInt32(points.count - 1)
        }
        for t in triangles {
            let c = [Int(t.x), Int(t.y), Int(t.z)]
            var ring: [UInt32] = []
            for k in 0..<3 {
                let a = c[k], b = c[(k + 1) % 3]
                if mask[a] >= 128 { ring.append(corner(a)) }
                if (mask[a] >= 128) != (mask[b] >= 128) { ring.append(cut(a, b)) }
            }
            for k in 1..<max(1, ring.count - 1) { area.append(SIMD3(ring[0], ring[k], ring[k + 1])) }
        }

        // Its rim, walked with the area on the left, and evened: the half
        // line still steps a little from triangle to triangle.
        var edges = Set<UInt64>()
        for t in area { for (a, b) in [(t.x, t.y), (t.y, t.z), (t.z, t.x)] { edges.insert(UInt64(a) << 32 | UInt64(b)) } }
        let rim = edges.filter { !edges.contains($0 << 32 | $0 >> 32) }.sorted()
        var beside: [UInt32: [UInt32]] = [:]
        for e in rim {
            let a = UInt32(e >> 32), b = UInt32(e & 0xffff_ffff)
            beside[a, default: []].append(b)
            beside[b, default: []].append(a)
        }
        for k in 0..<16 {
            let by: Float = k % 2 == 0 ? 0.5 : -0.52
            let moved = beside.compactMap { p, ns -> (Int, SIMD3<Float>)? in
                guard ns.count == 2 else { return nil }
                let mid = (points[Int(ns[0])] + points[Int(ns[1])]) * 0.5
                return (Int(p), points[Int(p)] + (mid - points[Int(p)]) * by)
            }
            for (p, to) in moved { points[p] = to }
        }

        // Outside, inside (sunk a little, so no gap shows round its rim) and
        // the wall between them.
        let out = Float(thickness), sunk = out * 0.15, n = UInt32(points.count)
        let all = zip(points, ways).map { $0 + $1 * out } + zip(points, ways).map { $0 - $1 * sunk }
        var indices: [UInt32] = []
        indices.reserveCapacity(area.count * 6 + rim.count * 6)
        for t in area { indices += [t.x, t.y, t.z, t.x + n, t.z + n, t.y + n] }
        for e in rim {
            let a = UInt32(e >> 32), b = UInt32(e & 0xffff_ffff)
            indices += [b, a, a + n, b, a + n, b + n]
        }

        // Fine enough for its thickness, but no finer than a few hundred
        // thousand triangles unless the sculpt itself is.
        var size: Float = 0
        for t in area { size += sculptLength(sculptCross(points[Int(t.y)] - points[Int(t.x)], points[Int(t.z)] - points[Int(t.x)])) / 2 }
        let finest = (Double(size) * 2 * 2.3 / 1_500_000).squareRoot()
        let mesh = max(min(detail, thickness / 2.5), finest)
        guard mesh <= thickness / 1.5 else { throw SculptError(String(format: "%.4f m is too thin for an area this big; the thinnest it takes is about %.4f m", thickness, finest * 1.5)) }
        return try SculptRemesher.remesh(positions: all, indices: indices, detail: mesh)
    }
}
