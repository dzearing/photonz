import Foundation

// MARK: - Panels, gaps, rolled edges and thickness
//
// What a car's doors and bonnet are made of: one smooth body cut along curves
// into panels, an even gap between them, each edge rolled in, and a thickness
// to the sheet. All of it is kept as what was asked for (`ModelerFinish`),
// never as the triangles it came to, on the thing it was asked of: a drawn
// surface, a join of them, a smooth object or a swept body. So the body still
// changes shape, the curve still moves, and the panels follow both.

public struct ModelerFinish: Hashable, Codable, Sendable {

    /// A cut along a drawn curve.
    public struct Cut: Hashable, Codable, Sendable {
        public var path: Int
        /// The gap between the two edges, metres; 0 parts them and leaves
        /// them touching.
        public var gap: Double
        /// The radius each edge rolls in with; 0 is a sharp edge.
        public var roll: Double
        /// How far each edge turns in, from the surface down. With a
        /// thickness the edge is as deep as the sheet is thick.
        public var depth: Double
        /// The way the curve is cast; nil as `ModelerSheet.cast` finds it.
        public var along: Vec3?
        /// Every side the curve passes through is cut, not only the first.
        public var through: Bool?

        public init(path: Int, gap: Double = Cut.usualGap, roll: Double = Cut.usualRoll, depth: Double = Cut.usualDepth,
                    along: Vec3? = nil, through: Bool? = nil) {
            (self.path, self.gap, self.roll, self.depth, self.along, self.through) = (path, gap, roll, depth, along, through)
        }
        /// A car door's: 4 mm, a 2 mm roll, 12 mm deep.
        public static let usualGap = 0.004, usualRoll = 0.002, usualDepth = 0.012
        /// How far the surface is cut back either side of the curve.
        var back: Double { gap / 2 + roll }
    }

    /// One piece the cuts left, other than the biggest.
    public struct Panel: Hashable, Codable, Sendable {
        /// A place on it, to know it by when everything is worked out again.
        public var near: Vec3
        /// Taken away: an opening.
        public var gone: Bool?
        public init(near: Vec3, gone: Bool? = nil) { (self.near, self.gone) = (near, gone) }
    }

    public var blends: [Int: ModelerEdgeBlend]?
    public var cuts: [Int: Cut]?
    public var panels: [Int: Panel]?
    /// Thickness, metres: in from the surface, or out when below 0.
    public var thickness: Double?

    public init() {}

    var isNothing: Bool {
        (blends ?? [:]).isEmpty && (cuts ?? [:]).isEmpty && (panels ?? [:]).isEmpty && thickness == nil
    }

    var paths: Set<Int> { Set((cuts ?? [:]).values.map(\.path)) }

    func shifted(by s: Int) -> ModelerFinish {
        var out = self
        out.blends = blends.map { Dictionary($0.map { ($0.key + s, $0.value.shifted(by: s)) }) { a, _ in a } }
        out.cuts = cuts.map { Dictionary($0.map { k, c in var c = c; c.path += s; return (k + s, c) }) { a, _ in a } }
        out.panels = panels.map { Dictionary($0.map { ($0.key + s, $0.value) }) { a, _ in a } }
        return out
    }

    func moved(_ m: ModelerMotion) -> ModelerFinish {
        var out = self
        out.cuts = cuts?.mapValues { c in
            var c = c
            if let d = c.along { c.along = m.apply(d) - m.apply(.zero) }
            return c
        }
        out.panels = panels?.mapValues { Panel(near: m.apply($0.near), gone: $0.gone) }
        return out
    }
}

/// One piece of a finished surface, drawn: a panel, or what is left of the
/// body it was cut from.
public struct ModelerPanelMesh: Sendable {
    /// The panel's id, or its body's.
    public var id: Int
    public var target: Int
    public var isPanel: Bool
    public var mesh: ModelerSkinMesh
    /// What each triangle was drawn as part of (a surface's id in a join).
    public var owner: [Int]
    /// Its own outside, without rolled edges or a back.
    public var area: Double
    public var center: Vec3
    public var facing: Vec3
    /// No edge is open: it is a solid, and holds `volume`.
    public var closed: Bool
    public var volume: Double
    /// A place well inside it.
    var near: Vec3
}

/// A gap as it came out, measured between the two edges it left.
public struct ModelerGapMeasure: Hashable, Sendable {
    public var cut: Int
    public var target: Int
    public var asked: Double
    /// The narrowest and widest the gap is, read square across it.
    public var narrowest: Double, widest: Double
    public var length: Double
}

/// A finished body worked out.
struct ModelerFinished: Sendable {
    var pieces: [ModelerPanelMesh] = []
    var gaps: [ModelerGapMeasure] = []
    var blends: [ModelerBlendMeasure] = []
    /// The panels a piece was found for, the ones taken away as well.
    var claimed = Set<Int>()
}

// MARK: - Working one out

struct ModelerFinisher {
    let target: Int
    let finish: ModelerFinish
    let paths: [Int: ModelerSweepPath]
    let detail: ModelerDetail

    /// `sheet` cut, rolled and thickened. `lines` are the body's own edges
    /// as it draws them, cut where the gaps are.
    func run(_ given: ModelerSheet, lines: [[Vec3]], blends: [ModelerEdgeBlend.Cut] = []) throws -> ModelerFinished {
        var sheet = given
        var out = ModelerFinished()
        if !blends.isEmpty { out.blends = try sheet.blend(blends, detail: detail) }
        var kept = lines
        let cuts = (finish.cuts ?? [:]).sorted { $0.key < $1.key }
        var field: ModelerCutField?
        if !cuts.isEmpty {
            let made = try cut(&sheet, cuts)
            field = made
            kept = lines.flatMap { Self.clip($0, by: made) }
        }
        guard !sheet.isEmpty else { throw skinRefusal("nothing of the body is left after the cut") }
        var pieces = sheet.pieces()
        // A crumb the width of a triangle is no panel.
        let whole = pieces.reduce(0.0) { $0 + $1.reduce(0.0) { $0 + sheet.area($1) } }
        if let field { pieces = pieces.filter { $0.reduce(0.0) { $0 + sheet.area($1) } > max(1e-6 * whole, field.widest * field.widest * 0.5) } }
        let claimed = claim(pieces, sheet)
        out.claimed = Set(claimed.values)
        let builder = Builder(sheet: sheet, cuts: Dictionary(cuts.map { ($0.key, $0.value) }) { a, _ in a }, thickness: finish.thickness, detail: detail)
        var walls: [Builder.Wall] = []
        for (k, piece) in pieces.enumerated() {
            let id = claimed[k]
            var made = try builder.build(piece)
            walls += made.walls.map { var w = $0; w.piece = k; return w }
            if let id, finish.panels?[id]?.gone == true { continue }
            made.mesh.edgeLines += k == 0 && pieces.count == 1 ? kept : kept.filter { on($0, piece, sheet) }
            out.pieces.append(describe(piece, made, id: id, sheet: sheet, field: field))
        }
        out.gaps = cuts.compactMap { measure($0.key, $0.value, walls) }
        return out
    }

    private func cut(_ sheet: inout ModelerSheet, _ cuts: [(key: Int, value: ModelerFinish.Cut)]) throws -> ModelerCutField {
        let size = sheet.extent
        func lay(_ c: ModelerFinish.Cut, _ id: Int, on sheet: ModelerSheet) throws -> [ModelerCutField.Run] {
            guard let path = paths[c.path], let curve = ModelerSkinCurve(path) else {
                throw skinRefusal("there is no drawn curve \(c.path) to cut along")
            }
            var t = curve.evenlyTurning(detail)
            if curve.closed { t.removeLast() }
            let stretches = sheet.cast(t.map(curve.point), closed: curve.closed, along: c.along, through: c.through ?? false)
                .filter { $0.length > 1e-4 * size }
            guard !stretches.isEmpty else { throw skinRefusal("curve \(c.path) does not land on the body") }
            return stretches.flatMap { s in s.runs.map { var r = $0; r.cut = id; r.wa = c.back; r.wb = c.back; return r } }
        }
        let own = sheet.at.count
        // Made finer near each curve, then cast again, so each curve lies on
        // the surface and not on the flats it was first drawn in.
        for (id, c) in cuts {
            guard c.back > 1e-5 * size else { throw skinRefusal("a gap of 0 with no roll leaves nothing between the panels: give it a gap or a roll") }
            guard c.back < 0.2 * size else { throw skinRefusal("the gap is wider than the body can be cut by") }
            sheet.refine(near: ModelerCutField(try lay(c, id, on: sheet)), step: step(c))
        }
        var runs: [ModelerCutField.Run] = []
        for (id, c) in cuts { runs += try lay(c, id, on: sheet) }
        let halves = Dictionary(cuts.map { ($0.key, $0.value.gap / 2) }) { a, _ in a }
        let field = ModelerCutField(runs).alongCreases(of: sheet, halves: halves)
        sheet.clip(by: field, step: cuts.map { step($0.value) }.min() ?? 0.001)
        let least = cuts.map(\.value.back).min() ?? 0.001
        sheet.thin(keeping: own, offBy: min(0.005 * least, detail.chord), turning: max(detail.maxAngle * 0.5, 0.02))
        return field
    }

    private func step(_ c: ModelerFinish.Cut) -> Double { 0.75 * c.back * (detail.maxAngle > 0.1 ? 1.3 : 1) }

    // MARK: Which piece is which

    /// Each piece's panel, nil for what is left of the body.
    private func claim(_ pieces: [[Int]], _ sheet: ModelerSheet) -> [Int: Int] {
        var out: [Int: Int] = [:]
        for (id, panel) in (finish.panels ?? [:]).sorted(by: { $0.key < $1.key }) {
            var best = (Double.infinity, -1)
            for (k, piece) in pieces.enumerated() where out[k] == nil {
                for i in piece {
                    let t = sheet.triangles[i]
                    let q = ModelerSheet.closest(panel.near, sheet.positions[t.0], sheet.positions[t.1], sheet.positions[t.2]).0
                    let l = (q - panel.near).length
                    if l < best.0 { best = (l, k) }
                }
            }
            if best.1 >= 0 { out[best.1] = id }
        }
        return out
    }

    private func describe(_ piece: [Int], _ made: Builder.Made, id: Int?, sheet: ModelerSheet, field: ModelerCutField?) -> ModelerPanelMesh {
        var area = 0.0, centre = Vec3.zero, facing = Vec3.zero
        var near = (-1.0, Vec3.zero)
        let biggest = piece.map(sheet.area).max() ?? 0
        for i in piece {
            let t = sheet.triangles[i], a = sheet.area(i)
            let m = (sheet.positions[t.0] + sheet.positions[t.1] + sheet.positions[t.2]) * (1.0 / 3)
            area += a
            centre = centre + m * a
            facing = facing + (sheet.normals[t.0] + sheet.normals[t.1] + sheet.normals[t.2]) * a
            // Far from every cut, so it stays on this piece as things move.
            if a > 0.05 * biggest {
                let far = field?.nearest(m, facing: nil, within: .infinity)?.f ?? 1
                if far > near.0 { near = (far, m) }
            }
        }
        let closed = made.closed
        return ModelerPanelMesh(id: id ?? target, target: target, isPanel: id != nil, mesh: made.mesh, owner: made.owner, area: area,
                                center: area > 0 ? centre * (1 / area) : centre, facing: facing.normalized,
                                closed: closed, volume: closed ? made.mesh.volume : 0, near: near.1)
    }

    private func on(_ line: [Vec3], _ piece: [Int], _ sheet: ModelerSheet) -> Bool {
        let m = line[line.count / 2], near = 1e-3 * sheet.extent
        return piece.contains { i in
            let t = sheet.triangles[i]
            return (ModelerSheet.closest(m, sheet.positions[t.0], sheet.positions[t.1], sheet.positions[t.2]).0 - m).length < near
        }
    }

    /// The parts of a drawn line outside every gap.
    static func clip(_ line: [Vec3], by field: ModelerCutField) -> [[Vec3]] {
        var out: [[Vec3]] = [], run: [Vec3] = []
        func f(_ p: Vec3) -> Double { field.nearest(p, facing: nil, within: .infinity)?.f ?? .infinity }
        for (a, b) in zip(line, line.dropFirst()) {
            let n = max(1, Int(((b - a).length / max(field.widest, 1e-9)).rounded(.up)))
            for k in 0..<min(n, 400) {
                let p = a + (b - a) * (Double(k) / Double(min(n, 400))), q = a + (b - a) * (Double(k + 1) / Double(min(n, 400)))
                let (x, y) = (f(p), f(q))
                func edge() -> Vec3 {
                    var (lo, hi) = (0.0, 1.0)
                    for _ in 0..<24 { let m = (lo + hi) / 2; if (f(p + (q - p) * m) > 0) == (y > 0) { hi = m } else { lo = m } }
                    return p + (q - p) * ((lo + hi) / 2)
                }
                if x > 0, run.isEmpty { run = [p] }
                if x > 0, y > 0 { if k == min(n, 400) - 1 { run.append(q) } } else if x > 0 {
                    run.append(edge())
                    if run.count > 1 { out.append(run) }
                    run = []
                } else if y > 0 { run = [edge()]; if k == min(n, 400) - 1 { run.append(q) } }
            }
        }
        if run.count > 1 { out.append(run) }
        return out
    }

    // MARK: Measuring

    /// The gap read from each edge to the nearest of the edge across it,
    /// clear of where other cuts cross it.
    private func measure(_ id: Int, _ cut: ModelerFinish.Cut, _ walls: [Builder.Wall]) -> ModelerGapMeasure? {
        let mine = walls.filter { $0.cut == id }
        let left = mine.filter(\.onLeft), right = mine.filter { !$0.onLeft }
        guard !left.isEmpty, !right.isEmpty else { return nil }
        var lo = Double.infinity, hi = 0.0
        let clear = max(cut.gap, cut.roll) * 3
        func field(_ list: [Builder.Wall]) -> ModelerCutField {
            ModelerCutField(list.map { .init(a: $0.a, b: $0.b, na: $0.facing, nb: $0.facing, left: .zero, cut: 0, wa: 0, wb: 0, ta: 0, tb: 0) })
        }
        let others = field(walls.filter { $0.cut != id })
        for (one, other) in [(left, field(right)), (right, field(left))] {
            for w in one {
                let m = (w.a + w.b) * 0.5
                if others.nearest(m, facing: nil, within: clear) != nil { continue }
                // The far edge is about a gap away: only where it is not is
                // all of it looked through.
                guard let h = other.nearest(m, facing: nil, within: clear) ?? other.nearest(m, facing: nil, within: .infinity) else { continue }
                // Straight across, not past the end of the cut.
                let d = (w.b - w.a).normalized
                guard h.d < 1e-9 || abs(h.way.normalized.dot(d)) < 0.12 else { continue }
                lo = min(lo, h.d)
                hi = max(hi, h.d)
            }
        }
        guard lo.isFinite else { return nil }
        let length = left.reduce(0.0) { $0 + ($1.b - $1.a).length }
        return ModelerGapMeasure(cut: id, target: target, asked: cut.gap, narrowest: lo, widest: hi, length: length)
    }
}

extension ModelerSkinCurve {
    /// Cut so no straight run turns more than `detail` lets it, wherever along
    /// the curve it turns: a round corner on a long outline is as round as a
    /// small circle.
    func evenlyTurning(_ detail: ModelerDetail) -> [Double] {
        let most = max(detail.maxAngle * 0.5, 0.01)
        var out: [Double] = []
        func split(_ a: Double, _ b: Double, _ depth: Int) {
            let m = (a + b) / 2, x = at(a, after: true), y = at(m), z = at(b)
            let turn = ModelerCurveSampler.angle(x.d, y.d) + ModelerCurveSampler.angle(y.d, z.d)
            if depth > 0, turn > most, (z.p - x.p).length > 1e-6 * length {
                split(a, m, depth - 1)
                split(m, b, depth - 1)
            } else { out.append(b) }
        }
        let base = samples(detail)
        out = [base.first ?? 0]
        for (a, b) in zip(base, base.dropFirst()) { split(a, b, 7) }
        return out
    }
}
