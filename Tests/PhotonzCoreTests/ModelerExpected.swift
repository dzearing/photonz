import Foundation
@testable import PhotonzCore

/// What a person expects each modelling tool to do, worked out from the model
/// as it is drawn before and after (`ComboSeen`) and the size asked for, never
/// from the tool's own code. `Combo.problems` asks whether a result is sound;
/// this asks whether it is the right one (the user, 2026-12-24: Offset on a
/// rounded box was sound, and measured from an edge nobody could see).
enum ComboVerdict: Equatable, Sendable {
    case right
    case wrong([String])
    /// Nothing could be worked out for this case, and why: counted, so a check
    /// that never asks anything shows.
    case unasked(String)
}

enum ComboExpected {

    static func verdict(_ step: ModelerStep, before a: ComboSeen, after b: ComboSeen, made: Int?) -> ComboVerdict {
        switch step {
        case .draw(let shape, .id(let f)?): drawn(shape, on: f, a, b, made)
        case .split(.id(let f), let p, let q): lines([p, q], on: f, a, b)
        case .line(.id(let f), let points): lines(points, on: f, a, b)
        case .pushPull(.id(let f), let d, _): pushed(f, d, a, b, made)
        case .offset(.id(let f), let d, let round, let radius): offset(f, d, round ? radius ?? abs(d) : nil, a, b, made)
        case .transform(let picks, let motion, _): faceMoved(picks, motion, a, b)
        case .transformSolid(.id(let f), let motion, _): solidMoved(f, motion, a, b)
        case .soften(let choice, let s?): softened(choice, s, a, b)
        case .followFace(.id(let f), .given(let path), _, _, _, _, _): swept(f, path, a, b, made)
        case .erase(let p): erased(p, a, b)
        case .delete(let picks, _): deleted(picks, a, b)
        case .finish(.shell(let open, let t)): shelled(open, t, a, b)
        case .finish(.thicken(.id(let on), let t)): thickened(on, t, a, b)
        case .finish(.cut(.id, .drawn(let path), let gap, let along, _, _)): gap.gap.map { cut(path, $0, roll: gap.roll ?? 0, along, a, b) } ?? .unasked("the usual gap")
        case .skin(.make(let draft, _, _)): lofted(draft, a, b)
        default: .unasked("no expected result for this step")
        }
    }

    // MARK: Pieces

    static func say(_ words: [String]) -> ComboVerdict { words.isEmpty ? .right : .wrong(words) }
    static func mm(_ d: Double) -> String { String(format: "%.1f mm", d * 1000) }

    /// Whether a face reads the same in both: as big, in the same place,
    /// looking the same way.
    static func same(_ x: ComboSeen.Face, _ y: ComboSeen.Face, tol: Double) -> Bool {
        let reach = x.area.squareRoot()
        return abs(x.area - y.area) <= 4 * tol * reach + 1e-9 && (x.middle - y.middle).length <= 2 * tol + 1e-6
            && (!x.isFlat || x.normal.dot(y.normal) > 1 - 1e-6)
    }

    /// Every face but `changed` is where it was, as big as it was.
    static func others(_ changed: Set<Int>, _ a: ComboSeen, _ b: ComboSeen) -> [String] {
        for id in a.faces.keys.sorted() where !changed.contains(id) {
            guard let x = a.faces[id] else { continue }
            if let y = b.faces[id], same(x, y, tol: a.tol) { continue }
            // It may have come back under another number.
            if b.faces[id] == nil, b.faces.values.contains(where: { same(x, $0, tol: a.tol) }) { continue }
            if let y = b.faces[id], y.normal.dot(x.normal) > 1 - 1e-6, reshapedByARound(id, changed, a, b) { continue }
            guard let y = b.faces[id] else { return ["face \(id) had nothing done to it and is gone"] }
            return ["face \(id) had nothing done to it and changed (area \(x.area) to \(y.area), moved \(mm((x.middle - y.middle).length)))"]
        }
        return []
    }

    /// Whether a face is drawn otherwise only for a round it shares with a
    /// face that changed: the round ends on it and still stands, its end cut
    /// at another slant, or went with a face that is gone.
    static func reshapedByARound(_ id: Int, _ changed: Set<Int>, _ a: ComboSeen, _ b: ComboSeen) -> Bool {
        guard let f = a.body.faces[id] else { return false }
        let corners = Set(f.loops.joined().compactMap { a.body.edges[$0.edge] }.flatMap { [$0.start, $0.end] })
        // A round on it or ending on it, gone while both faces beside the
        // round stand, is a loss.
        for e in (a.body.softenings ?? [:]).keys where b.body.softenings?[e] == nil {
            let pair = ModelerPickFacts.faces(of: e, in: a.body)
            guard let edge = a.body.edges[e], pair.contains(id) || corners.contains(edge.start) || corners.contains(edge.end) else { continue }
            if pair.allSatisfy({ b.body.faces[$0] != nil }) { return false }
        }
        return (a.body.softenings ?? [:]).contains { e, was in
            let pair = ModelerPickFacts.faces(of: e, in: a.body)
            guard !changed.isDisjoint(with: pair) else { return false }
            if pair.contains(id) { return pair.contains { changed.contains($0) && b.body.faces[$0] == nil } }
            guard let edge = a.body.edges[e], corners.contains(edge.start) || corners.contains(edge.end) else { return false }
            return b.body.softenings?[e] == was
        }
    }

    /// Every point of `points` is within `tol` of what is drawn in `rims`.
    static func stray(_ points: [Vec3], _ rims: [[Vec3]]) -> Double {
        points.map { ComboSeen.gap($0, rims) }.max() ?? 0
    }

    /// The lines drawn on a plane: every face's outline there, and loose lines.
    static func inked(_ s: ComboSeen, through p: Vec3, facing n: Vec3) -> [[Vec3]] {
        let detail: ModelerDetail = s.tol < 1e-3 ? .standard : .coarse
        // A loose line there and back is a closed run with no area.
        return s.flats(through: p, facing: n).flatMap { s.faces[$0]?.rims() ?? [] }
            + s.body.wires.sorted().map { s.body.samples(of: $0, detail: detail) }.map { $0 + $0.dropFirst().dropLast().reversed() }
    }

    static func area(_ ids: [Int], _ s: ComboSeen) -> Double { ids.reduce(0) { $0 + (s.faces[$1]?.area ?? 0) } }
    static func length(_ rims: [[Vec3]]) -> Double {
        rims.reduce(0) { sum, r in sum + r.indices.reduce(0) { $0 + (r[($1 + 1) % r.count] - r[$1]).length } }
    }

    // MARK: Drawing

    /// The shape is drawn where it was put at the size typed, as far as the
    /// face goes, and nothing else on the model moves.
    static func drawn(_ shape: ModelerShape, on f: Int, _ a: ComboSeen, _ b: ComboSeen, _ made: Int?) -> ComboVerdict {
        guard let host = a.faces[f], let at = host.tris.first?.0 else { return .unasked("no face to draw on") }
        let n = host.normal, ring: [Vec3], full: Double
        switch shape {
        case .rectangle(let c, let w, let h):
            // Width level, height up the face; on a level face along red and
            // green.
            let level = abs(n.y) > 1 - 1e-9 ? Vec3(1, 0, 0) : Vec3(0, 1, 0).cross(n).normalized
            let up = n.cross(level)
            ring = [(-1.0, -1.0), (1, -1), (1, 1), (-1, 1)].map { c + level * (w / 2 * $0.0) + up * (h / 2 * $0.1) }
            full = w * h
        case .circle(let c, let r):
            let u = n.anyPerpendicular, v = n.cross(u)
            ring = (0..<96).map { let t = 2 * Double.pi * Double($0) / 96; return c + u * (cos(t) * r) + v * (sin(t) * r) }
            full = .pi * r * r
        case .polygon(let p):
            ring = p
            full = ComboSeen.Face.flat(p)
        }
        let rims = host.rims(), points: [Vec3]
        // A circle's own points; a straight side's all along it.
        if case .circle = shape { points = ring } else { points = comboAlong(ring) }
        let on = points.filter { host.contains($0) && ComboSeen.gap($0, rims) > 2 * a.tol }
        guard !on.isEmpty else { return .unasked("the shape is off the face") }
        let ink = inked(b, through: at, facing: n)
        var out: [String] = []
        let off = stray(on, ink)
        if off > 2 * a.tol { out.append("the shape is drawn \(mm(off)) from where it was put") }
        // Nothing drawn that is neither the shape nor was there before.
        let old = inked(a, through: at, facing: n) + [ring]
        let extra = stray(ink.flatMap { comboAlong($0) }, old)
        if extra > 2 * a.tol + 1e-3 * full.squareRoot() { out.append("a line is drawn \(mm(extra)) from the shape and from what was there") }
        if on.count == points.count {
            guard let made, let face = b.faces[made] else { return .wrong(out + ["the shape did not become a face"]) }
            let inside = rims.dropFirst().filter { ComboSeen.Face.holds(ring, $0[0], n) }.reduce(0) { $0 + ComboSeen.Face.flat($1) }
            if abs(face.area - (full - inside)) > 2 * a.tol * length([ring]) + 1e-3 * full {
                out.append("the shape's area is \(face.area), typed \(full)")
            }
        }
        return say(out + others([f], a, b))
    }

    /// The lines run where they were drawn, the face they cross is cut there
    /// and no area is lost.
    static func lines(_ points: [Vec3], on f: Int, _ a: ComboSeen, _ b: ComboSeen) -> ComboVerdict {
        guard let host = a.faces[f], let at = host.tris.first?.0 else { return .unasked("no face to draw on") }
        let n = host.normal
        let path = zip(points, points.dropFirst()).flatMap { p, q in (0...8).map { p + (q - p) * (Double($0) / 8) } }
        // A stroke drawn outside from the edge of a rounded face grows the face
        // from its sharp edge, the round between them gone: what lies in that
        // strip is not looked at.
        let was = a.flats(through: at, facing: n)
        let sharp = a.body.softenings?.isEmpty == false ? was.compactMap { a.body.outline(of: $0, detail: .standard) } : []
        func under(_ p: Vec3) -> Bool {
            !sharp.isEmpty && !was.contains { a.faces[$0]?.contains(p) == true }
                && (sharp.contains { ComboSeen.Face.holds($0, p, n) } || ComboSeen.gap(p, sharp) < 1e-6)
        }
        // A round whose radius changes is read again along each piece when its
        // edge is cut in two.
        let tol = a.body.softenings?.values.contains { $0.radii != nil } == true ? 6 * a.tol : 2 * a.tol
        let ink = inked(b, through: at, facing: n)
        var out: [String] = []
        let off = stray(path.filter { !under($0) }, ink)
        if off > tol { out.append("the line is drawn \(mm(off)) from where it was") }
        let there = points + points.dropFirst().dropLast().reversed()
        let now = b.flats(through: at, facing: n)
        let extra = stray(ink.flatMap { comboAlong($0) }.filter { !under($0) }, inked(a, through: at, facing: n) + [there])
        if extra > tol { out.append("a line is drawn \(mm(extra)) from the one asked for") }
        // Inside the face the pieces are the face; outside, what the lines
        // close is added.
        guard !path.allSatisfy({ host.contains($0, slack: 2 * a.tol) }) else {
            let (x, y) = (area(was, a), area(now, b))
            if abs(x - y) > 2 * tol * length(host.rims()) { out.append("the face's pieces add up to \(y), it was \(x)") }
            return say(out + others(Set(was), a, b))
        }
        return say(out + others(sharp.isEmpty ? Set(was) : a.beside(was), a, b))
    }

    /// The copy is an even distance from every edge the face shows, and holds
    /// everything further in than that. `corner` is the radius its corners
    /// were asked for, nil sharp.
    static func offset(_ f: Int, _ d: Double, _ corner: Double?, _ a: ComboSeen, _ b: ComboSeen, _ made: Int?) -> ComboVerdict {
        guard d < 0 else { return outset(f, d, a, b, made) }
        guard let host = a.faces[f], let outline = host.rims().first else { return .unasked("no face") }
        guard let made, made != f, let copy = b.faces[made], let ring = copy.rims().first else { return .wrong(["there is no copy"]) }
        let far = -d, tol = 2 * a.tol
        var out: [String] = []
        let gaps = comboAlong(ring).map { ComboSeen.gap($0, [outline]) }
        if let least = gaps.min(), abs(least - far) > tol { out.append("the copy comes to \(mm(least)) from the edge seen, asked for \(mm(far))") }
        // Along each straight side seen that is long enough, straight in by
        // the distance is a point of the copy.
        let n = host.normal
        var asked = 0
        // A copy with round corners leaves the side this far before a corner:
        // where a circle that much bigger rests against both sides.
        var bends: [(at: Vec3, reach: Double)] = []
        if let corner {
            for t in turns(outline) {
                let tan = max(0, t.long * t.long - 1).squareRoot()
                bends.append((t.at, 1.05 * (far + corner) * tan + 2 * tol + far))
            }
        }
        // Where the copy is further in than asked it is going round a corner.
        let around = comboAlong(ring, [0, 0.5])
        for i in outline.indices {
            let p = outline[i], q = outline[(i + 1) % outline.count], long = (q - p).length
            guard long > 4 * a.tol else { continue }
            let to = n.cross((q - p) * (1 / long))
            for s in [0.25, 0.5, 0.75] {
                let m = p + (q - p) * s + to * far
                // Where another edge is nearer, the copy is cut off there; near
                // a corner it is rounded off.
                guard abs(ComboSeen.gap(m, [outline]) - far) < 1e-7 else { continue }
                if bends.contains(where: { ($0.at - m).length < $0.reach }) { continue }
                let g = ComboSeen.gap(m, [ring])
                if corner != nil, g > tol, let near = around.min(by: { ($0 - m).length < ($1 - m).length }), ComboSeen.gap(near, [outline]) > far + tol / 2 { continue }
                asked += 1
                if g > 1.5 * tol { out.append("beside the edge at \(Combo.fmt(p + (q - p) * s)) the copy is \(mm(g)) out of place"); break }
            }
            if !out.isEmpty { break }
        }
        if let corner { out += corners(ring, outline, far, corner, tol) }
        if asked == 0, corner == nil { return .unasked("no side long enough") }
        return say(out + others([f], a, b))
    }

    /// Outward, a frame round the face, its outside an even distance from
    /// every edge the face shows and its inside those edges.
    static func outset(_ f: Int, _ d: Double, _ a: ComboSeen, _ b: ComboSeen, _ made: Int?) -> ComboVerdict {
        guard let face = a.faces[f], let outline = face.rims().first else { return .unasked("no face") }
        guard let made, made != f, let frame = b.faces[made], let ring = frame.rims().first else { return .wrong(["there is no copy"]) }
        let tol = 2 * a.tol, n = face.normal
        var out: [String] = []
        if let least = comboAlong(ring).map({ ComboSeen.gap($0, [outline]) }).min(), abs(least - d) > tol {
            out.append("the copy comes to \(mm(least)) from the edge seen, asked for \(mm(d))")
        }
        for i in outline.indices {
            let p = outline[i], q = outline[(i + 1) % outline.count]
            guard (q - p).length > 4 * a.tol else { continue }
            let m = (p + q) / 2 - n.cross((q - p).normalized) * d
            guard abs(ComboSeen.gap(m, [outline]) - d) < 1e-7 else { continue }
            if ComboSeen.gap(m, [ring]) > 1.5 * tol { out.append("beside the edge at \(Combo.fmt((p + q) / 2)) the copy is \(mm(ComboSeen.gap(m, [ring]))) out of place") }
        }
        if frame.rims().count < 2 || !frame.rims().dropFirst().contains(where: { stray(comboAlong($0), [outline]) < tol }) {
            out.append("the frame does not close on the face")
        }
        return say(out + others(Set(a.flats(through: outline[0], facing: n)).subtracting([f]), a, b))
    }

    /// The corners of an outline: where it turns more than a curve drawn in
    /// short sides does, how much longer than the distance the copy's corner
    /// is off it.
    static func turns(_ ring: [Vec3]) -> [(at: Vec3, long: Double)] {
        ring.indices.compactMap { i in
            let p = ring[(i + ring.count - 1) % ring.count], q = ring[i], r = ring[(i + 1) % ring.count]
            let u = (q - p).normalized, v = (r - q).normalized
            let turn = acos(max(-1, min(1, u.dot(v))))
            return turn > 0.25 ? (q, 1 / cos(turn / 2)) : nil
        }
    }

    /// Corners asked to be rounded are, to the radius asked for, or as round
    /// as there is room for: until two of them meet.
    static func corners(_ ring: [Vec3], _ outline: [Vec3], _ far: Double, _ asked: Double, _ tol: Double) -> [String] {
        let square = turns(outline)
        guard square.count == outline.count, asked > 20 * tol else { return [] }
        if let sharp = turns(ring).first { return ["the copy has a sharp corner at \(Combo.fmt(sharp.at)), asked for \(mm(asked)) round"] }
        // The circle through each three neighbouring points of an arc.
        let sides = ring.indices.map { (ring[($0 + 1) % ring.count] - ring[$0]).length }
        let radii = ring.indices.compactMap { i -> Double? in
            let p = ring[(i + ring.count - 1) % ring.count], q = ring[i], r = ring[(i + 1) % ring.count]
            let u = q - p, v = r - q, w = r - p, s = u.cross(v).length
            guard s > 1e-12, abs(u.length - v.length) < 1e-6 else { return nil }
            return u.length * v.length * w.length / (2 * s)
        }.sorted()
        guard !radii.isEmpty else { return ["the copy has no round corner, asked for \(mm(asked))"] }
        let made = radii[radii.count / 2]
        if made > asked + tol { return ["the copy's corners are \(mm(made)) round, asked for \(mm(asked))"] }
        let straight = sides.count { $0 > 0.02 * made + 4 * tol && $0 > 3 * (sides.sorted()[sides.count / 2]) }
        let turnsIn = square.count > 4
        if made < asked - tol, straight >= square.count, !turnsIn { return ["the copy's corners are \(mm(made)) round with room for more, asked for \(mm(asked))"] }
        return []
    }

    // MARK: Moving

    /// The face stands as far out as was asked, the same outline.
    static func pushed(_ f: Int, _ d: Double, _ a: ComboSeen, _ b: ComboSeen, _ made: Int?) -> ComboVerdict {
        guard let was = a.faces[f], let p = was.tris.first?.0 else { return .unasked("no face") }
        let n = was.normal, at = p + n * d
        let landed = b.flats(through: at, facing: n) + b.flats(through: at, facing: -n)
        guard !landed.isEmpty else {
            // Pushed right through, or down to what is under it.
            return a.body.faces[f] != nil && b.body.faces[f] == nil ? .unasked("the push went through") : .wrong(["nothing is drawn \(mm(d)) out from where the face was"])
        }
        var out: [String] = []
        let moved = was.rims().flatMap { comboAlong($0) }.map { $0 + n * d }
        // A round the push could not keep is taken off, and the face shows
        // out to the sharp edge there.
        func soft(_ s: ComboSeen, _ ids: some Sequence<Int>) -> Int {
            Set(ids.flatMap { ModelerPicking.vertices(of: $0, in: s.body) }.flatMap { ModelerPicking.edges(at: $0, in: s.body) }).count { s.body.softenings?[$0] != nil }
        }
        let kept = soft(a, [f]) == 0 || made.map { soft(b, [$0]) >= soft(a, [f]) } ?? false
        let rims = landed.flatMap { b.faces[$0]?.rims() ?? [] }
        if kept {
            let off = stray(moved, rims)
            if off > 2 * a.tol { out.append("the face pushed \(mm(d)) is \(mm(off)) from the outline that was seen") }
            if let made, let now = b.faces[made], landed.contains(made), abs(now.area - was.area) > 4 * a.tol * length(was.rims()) {
                out.append("the face pushed is \(now.area), it was \(was.area)")
            }
        }
        return say(out + others(a.beside([f]), a, b))
    }

    static func apply(_ m: ModelerMotion, _ p: Vec3) -> Vec3 {
        switch m {
        case .move(let d): return p + d
        case .rotate(let c, let axis, let degrees):
            let k = axis.normalized, t = degrees * .pi / 180, v = p - c
            return c + v * cos(t) + k.cross(v) * sin(t) + k * (k.dot(v) * (1 - cos(t)))
        case .scale(let c, let f):
            let v = p - c
            return c + Vec3(v.x * f.x, v.y * f.y, v.z * f.z)
        }
    }

    /// One face moved or sized where it is: its outline goes with it.
    static func faceMoved(_ picks: [ModelerPick], _ motion: ModelerMotion, _ a: ComboSeen, _ b: ComboSeen) -> ComboVerdict {
        let all = picks.compactMap { if case .face(let f) = $0 { f } else { nil } }
        if let f = all.first, all.count > 1, let mine = a.body.components().first(where: { $0.faces.contains(f) })?.faces, Set(mine) == Set(all) {
            return solidMoved(f, motion, a, b)
        }
        guard all.count == 1, picks.count == 1, let f = all.first, let was = a.faces[f] else { return .unasked("not one face") }
        guard let now = b.faces[f] else { return .wrong(["the face moved is gone"]) }
        let near = a.beside([f])
        // Beside a round the outline seen is set back from the edge that
        // moves; how far depends on how the sides lean once it has.
        let soft = near.contains { ModelerPickFacts.edges(of: $0, in: a.body).contains { a.body.softenings?[$0] != nil } }
        var out: [String] = []
        let moved = was.rims().flatMap { comboAlong($0) }.map { apply(motion, $0) }
        if soft {
            let off = moved.map { abs(($0 - (now.tris.first?.0 ?? .zero)).dot(now.normal)) }.max() ?? 0
            if off > 1e-6 { out.append("the face moved is \(mm(off)) out of the plane it was moved to") }
        } else {
            let off = stray(moved, now.rims())
            if off > 2 * a.tol { out.append("the face moved is \(mm(off)) from where it was moved to") }
        }
        // The faces past a round lean with it.
        return say(out + others(soft ? a.beside(near) : near, a, b))
    }

    /// A whole solid moved: every face of it goes, and nothing else does.
    static func solidMoved(_ f: Int, _ motion: ModelerMotion, _ a: ComboSeen, _ b: ComboSeen) -> ComboVerdict {
        guard let mine = a.body.components().first(where: { $0.faces.contains(f) })?.faces else { return .unasked("no solid") }
        var out: [String] = []
        let soft = a.strips.keys.contains { e in mine.contains { ModelerPickFacts.edges(of: $0, in: a.body).contains(e) } }
        var stretches = false
        // Sized evenly, a solid keeps its shape, rounds and all.
        if case .scale(_, let k) = motion { stretches = abs(k.x - k.y) + abs(k.y - k.z) > 1e-9 }
        if stretches, soft {
            // The solid as a whole is sized, and its rounds keep their size
            // (`roundsAreSizedWithTheSolid`), so a rounded corner stands off
            // from where it would be stretched by up to that much.
            var most = 0.0
            if case .scale(_, let k) = motion { most = max(abs(k.x - 1), abs(k.y - 1), abs(k.z - 1)) }
            let slack = 2 * a.tol + most * (a.body.softenings?.values.map(\.size).max() ?? 0)
            var lo = Vec3(.infinity, .infinity, .infinity), hi = -lo
            for id in mine { for r in a.faces[id]?.rims() ?? [] { for q in r {
                let p = apply(motion, q)
                lo = Vec3(min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z)); hi = Vec3(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z))
            } } }
            let after = mine.compactMap { b.faces[$0] }
            for (axis, x, y) in [(Vec3(1, 0, 0), lo.x, hi.x), (Vec3(0, 1, 0), lo.y, hi.y), (Vec3(0, 0, 1), lo.z, hi.z)] {
                let e = after.map { $0.extent(axis) }
                let l = e.map(\.lo).min() ?? 0, h = e.map(\.hi).max() ?? 0
                if max(abs(l - x), abs(h - y)) > slack { out.append("the solid sized runs \(l) to \(h), expected \(x) to \(y)"); break }
            }
        } else {
            // The rounds go with it: every point drawn on one is on it after.
            for (e, points) in a.strips.sorted(by: { $0.key < $1.key }) where mine.contains(where: { ModelerPickFacts.edges(of: $0, in: a.body).contains(e) }) {
                guard let now = b.strips[e] else { out.append("the round on edge \(e) went when its solid moved"); break }
                let ends = points.map { apply(motion, $0) }.filter { p in !now.contains { ($0 - p).length < 4 * a.tol + 2e-3 } }
                if !ends.isEmpty, points.count == now.count { out.append("the round on edge \(e) is not where its solid went"); break }
            }
            for id in mine.sorted() {
                guard let was = a.faces[id] else { continue }
                guard let now = b.faces[id] else { out.append("face \(id) went when its solid moved"); break }
                guard was.isFlat else {
                    // A round side: every corner of it stays on a round side.
                    let (x, y) = (apply(motion, was.middle), now.middle)
                    if (x - y).length > 4 * a.tol + 1e-3 * was.area.squareRoot() { out.append("face \(id) is \(mm((x - y).length)) from where its solid went"); break }
                    continue
                }
                let off = stray(was.rims().flatMap { comboAlong($0) }.map { apply(motion, $0) }, now.rims())
                if off > 4 * a.tol { out.append("face \(id) is \(mm(off)) from where its solid went"); break }
            }
        }
        return say(out + others(Set(mine), a, b))
    }

    // MARK: Rounds

    /// Every edge asked for is as round, or cut back as far, as was asked, or
    /// by as much as there is room for, and as Properties says it is.
    static func softened(_ choice: ModelerEdgeChoice, _ s: ModelerSoftening, _ a: ComboSeen, _ b: ComboSeen) -> ComboVerdict {
        let faces: Set<Int>
        switch choice {
        case .face(.id(let f)): faces = [f]
        case .solid(.id(let f)): faces = Set(a.body.components().first { $0.faces.contains(f) }?.faces ?? [])
        case .ids(let ids): faces = Set(ids.flatMap { ModelerPickFacts.faces(of: $0, in: a.body) })
        default: return .unasked("no edges named")
        }
        var edges = Set(faces.flatMap { ModelerPickFacts.edges(of: $0, in: a.body) })
        if case .ids(let ids) = choice { edges = Set(ids) }
        var out: [String] = [], asked = 0
        for e in edges.sorted() {
            guard let edge = a.body.edges[e], case .line = edge.curve else { continue }
            let pair = ModelerPickFacts.faces(of: e, in: a.body)
            guard pair.count == 2, let x = a.body.faces[pair[0]], let y = a.body.faces[pair[1]],
                  case .plane(let p) = x.surface, case .plane(let q) = y.surface, p.normal.cross(q.normal).length > 1e-6 else { continue }
            guard let strip = b.strips[e], !strip.isEmpty else { out.append("edge \(e) was asked to be soft and is sharp"); break }
            asked += 1
            let from = a.body.position(edge.start), to = a.body.position(edge.end), way = (to - from).normalized
            // Into each face from the edge, square to it: a face lies to the
            // left of its outline.
            func into(_ f: ModelerBody.Face, _ n: Vec3) -> Vec3 {
                (f.loops.joined().contains { $0.edge == e && $0.forward } ? n.cross(way) : way.cross(n)).normalized
            }
            let t1 = into(x, p.normal), t2 = into(y, q.normal)
            // Which way the faces fold: a ridge or a valley.
            let convex = t1.dot(q.normal) < 0 ? 1.0 : -1.0
            // Where a ball of radius 1 rests against both faces, seen along
            // the edge.
            let c = (p.normal + q.normal) * (-convex / (1 + p.normal.dot(q.normal)))
            func across(_ v: Vec3) -> Vec3 { let o = v - from; return o - way * o.dot(way) }
            /// The size each point drawn is on: the radius of the ball it is
            /// on, or how far back the cut it is on runs.
            func size(_ v: Vec3) -> Double {
                let o = across(v)
                if s.shape == .bevel {
                    // o = t1 i + t2 j, and i + j is the cut.
                    let d = t1.dot(t2), k = 1 - d * d
                    return ((o.dot(t1) - d * o.dot(t2)) + (o.dot(t2) - d * o.dot(t1))) / k
                }
                let qa = c.dot(c) - 1, qb = o.dot(c), qc = o.dot(o)
                guard qa > 1e-12 else { return 0 }
                return (qb + max(0, qb * qb - qa * qc).squareRoot()) / qa
            }
            let sizes = strip.map(size), least = sizes.min() ?? 0, most = sizes.max() ?? 0
            guard let set = b.body.softenings?[e] else { out.append("edge \(e) is drawn soft and Properties calls it sharp"); break }
            let name = s.shape == .round ? "round" : "bevel"
            let slack = 1e-5 + 1e-4 * s.size
            if s.radii == nil {
                if most - least > slack { out.append("the \(name) on edge \(e) runs from \(mm(least)) to \(mm(most))"); break }
            } else {
                // The middle is asked for twice as round as the ends, and
                // nothing between is rounder than the one or flatter than the
                // other.
                let long = (to - from).length, k = set.size / s.size
                let ends = s.radii.map { $0.map(\.radius) } ?? []
                let lowest = (ends.min() ?? 0) * k, highest = (ends.max() ?? 0) * k
                if least < lowest - slack || most > highest + slack { out.append("the round on edge \(e) runs from \(mm(least)) to \(mm(most)), asked for \(mm(lowest)) to \(mm(highest))"); break }
                let middle = zip(strip, sizes).filter { abs(($0.0 - from).dot(way) / long - 0.5) < 0.02 }.map(\.1)
                if let m = middle.max(), abs(m - highest) > 0.02 * highest { out.append("the round on edge \(e) is \(mm(m)) in the middle, asked for \(mm(highest))"); break }
            }
            if abs(most - set.size) > (s.radii == nil ? slack : 0.02 * set.size) { out.append("the \(name) on edge \(e) is drawn \(mm(most)) and Properties says \(mm(set.size))"); break }
            if most < s.size * 0.98 - slack, let room = room(e, from, way, pair, a) {
                // Smaller than asked: only for want of room. A round needs its
                // set back on each face, and leaves the edge across its half.
                let back = s.shape == .bevel ? 1.0 : abs(c.dot(t1))
                let alone = !edges.subtracting([e]).contains { a.body.edges[$0].map { [edge.start, edge.end].contains($0.start) || [edge.start, edge.end].contains($0.end) } ?? false }
                if alone, s.size * back < room * 0.45 { out.append("edge \(e) was asked for \(mm(s.size)) and got \(mm(most)) with \(mm(room)) of room") ; break }
            }
        }
        // A round that was there and was not asked for keeps its size.
        for (e, was) in a.body.softenings ?? [:] where !edges.contains(e) {
            if b.body.softenings?[e] != was { out.append("edge \(e) was not picked and its round changed"); break }
        }
        guard asked > 0 || !out.isEmpty else { return .unasked("no edge between two flat faces") }
        return say(out + others(a.beside(Set(edges.flatMap { ModelerPickFacts.faces(of: $0, in: a.body) })), a, b))
    }

    /// How far the faces beside an edge are drawn away from it, along the
    /// middle of its length, before something on them is in the way: at its
    /// ends another edge's round may start on it.
    static func room(_ e: Int, _ from: Vec3, _ way: Vec3, _ pair: [Int], _ a: ComboSeen) -> Double? {
        var best = Double.infinity
        let long = a.body.edges[e].map { (a.body.position($0.end) - a.body.position($0.start)).length } ?? 0
        for f in pair {
            for r in a.faces[f]?.rims() ?? [] {
                for v in comboAlong(r, (0..<16).map { Double($0) / 16 }) {
                    let o = v - from, along = o.dot(way), d = (o - way * along).length
                    if along > 0.2 * long, along < 0.8 * long, d > 1e-6 { best = min(best, d) }
                }
            }
        }
        return best.isFinite ? best : nil
    }

    // MARK: Solids made from a face

    /// The solid swept from a face begins on the outline seen, runs the length
    /// of the path and holds the face's area all the way.
    static func swept(_ f: Int, _ path: ModelerSweepPath, _ a: ComboSeen, _ b: ComboSeen, _ made: Int?) -> ComboVerdict {
        guard path.segments.count == 1, case .line(let end) = path.segments[0], let was = a.faces[f],
              was.contains(path.start, slack: 1e-6), abs((path.start - (was.tris.first?.0 ?? .zero)).dot(was.normal)) < 1e-6 else { return .unasked("not a straight path off the face") }
        guard let made, let sweep = b.body.sweeps?[made], let m = try? sweep.mesh() else { return .wrong(["there is no sweep"]) }
        let n = was.normal, d = (end - path.start).dot(n), at = was.tris.first?.0 ?? .zero
        let p = m.positions
        var out: [String] = []
        let high = p.map { ($0 - at).dot(n) }
        if abs((high.min() ?? 0) - min(0, d)) > 1e-6 || abs((high.max() ?? 0) - max(0, d)) > 1e-6 { out.append("the sweep runs \(mm(high.min() ?? 0)) to \(mm(high.max() ?? 0)) off the face, asked for \(mm(d))") }
        let foot = p.filter { abs(($0 - at).dot(n)) < 1e-6 }, rims = was.rims()
        let off = foot.map { was.contains($0) ? 0 : ComboSeen.gap($0, rims) }.max() ?? 0
        if off > 2 * a.tol { out.append("the sweep starts \(mm(off)) outside the face seen") }
        let reach = foot.isEmpty ? .infinity : rims.flatMap { $0 }.map { q in foot.map { ($0 - q).length }.min() ?? 0 }.max() ?? 0
        if off <= 2 * a.tol, turns(rims.first ?? []).count == rims.first?.count, reach > 4 * a.tol { out.append("the sweep starts \(mm(reach)) inside the face seen") }
        // The face of an open solid is taken in, and rounds that ended on it
        // with it.
        let sides = a.body.standsAlone(f) ? a.beside(a.beside([f])) : []
        return say(out + others(sides, a, b))
    }

    /// A wall the thickness asked for behind every face that stays, and the
    /// outside where it was.
    static func shelled(_ open: [ModelerFaceChoice], _ t: Double, _ a: ComboSeen, _ b: ComboSeen) -> ComboVerdict {
        let opened = Set(open.compactMap { if case .id(let f) = $0 { f } else { nil } })
        guard let f = opened.first, let mine = a.body.components().first(where: { $0.faces.contains(f) })?.faces else { return .unasked("no solid") }
        var out: [String] = [], asked = 0
        for id in mine.sorted() where !opened.contains(id) {
            // The faces on the outside as drawn, or their far side when the
            // wall grew outward.
            // Away from the face's own edges: beside one the way in runs down
            // the length of the wall next door.
            guard let was = a.faces[id] else { continue }
            let rims = was.rims()
            let clear = was.tris.filter { ComboSeen.gap(($0.0 + $0.1 + $0.2) * (1.0 / 3), rims) > 1.5 * abs(t) }
            guard let big = clear.max(by: { ($0.1 - $0.0).cross($0.2 - $0.0).length < ($1.1 - $1.0).cross($1.2 - $1.0).length }) else { continue }
            let n = (big.1 - big.0).cross(big.2 - big.0).normalized, m = (big.0 + big.1 + big.2) * (1.0 / 3)
            // From just off the side that did not move, through the wall.
            guard let thick = b.hit(from: m, along: t > 0 ? -n : n) else { continue }
            asked += 1
            if abs(thick - abs(t)) > 2 * a.tol { out.append("the wall behind face \(id) is \(mm(thick)) thick, asked for \(mm(abs(t)))"); break }
        }
        guard asked > 0 else { return .unasked("no wall to measure") }
        // Hollowed inward, the outside stays put but for the faces left open.
        return say(out + others(t > 0 ? a.beside(opened).union(mine.filter { a.body.softenings?.isEmpty == false && a.faces[$0] != nil }) : Set(mine), a, b))
    }

    /// Every point of the sheet has another side the thickness away.
    static func thickened(_ on: Int, _ t: Double, _ a: ComboSeen, _ b: ComboSeen) -> ComboVerdict {
        let pieces = b.body.finishedPieces().filter { $0.target == on }
        guard let mesh = pieces.first?.mesh else { return .wrong(["there is no thick piece"]) }
        var solid = ComboSeen(ModelerBody())
        for c in mesh.corners { solid.faces[0, default: .init()].add(c) }
        // Where a sheet curves or folds the way across is a little longer: the
        // middling triangle is the thickness.
        var across: [Double] = []
        let n = mesh.corners.count
        for k in stride(from: 0, to: n, by: max(1, n / 60)) {
            let c = mesh.corners[k], g = (c.1 - c.0).cross(c.2 - c.0)
            guard g.length > 1e-10 else { continue }
            if let h = solid.hit(from: (c.0 + c.1 + c.2) * (1.0 / 3), along: -g.normalized) { across.append(h) }
        }
        guard across.count > 5 else { return .unasked("too little to measure") }
        across.sort()
        let m = across[across.count / 2]
        return say(abs(m - abs(t)) > 0.05 * abs(t) ? ["it is \(mm(m)) thick, asked for \(mm(abs(t)))"] : [])
    }

    /// Two pieces with the gap asked for between them, the cut down the middle
    /// of it.
    static func cut(_ path: ModelerSweepPath, _ gap: Double, roll: Double, _ along: Vec3?, _ a: ComboSeen, _ b: ComboSeen) -> ComboVerdict {
        guard case .line(let end)? = path.segments.first, path.segments.count == 1, let along else { return .unasked("not a straight cut") }
        let pieces = b.body.finishedPieces()
        guard pieces.count > 1 else { return .wrong(["it is in \(pieces.count) piece"]) }
        // The sheet the saw runs in: along the line and the way it cuts. Each
        // piece's edge there turns in behind the surface, so only what is on
        // the surface as it was is read.
        let n = (end - path.start).cross(along).normalized
        let whole = (a.body.sweeps ?? [:]).values.compactMap { try? $0.mesh() }.flatMap { m in m.triangles.map { (m.positions[$0.0], m.positions[$0.1], m.positions[$0.2]) } }
            + a.body.skinMeshes().flatMap { $0.1.corners }
        func off(_ p: Vec3) -> Double { (p - path.start).dot(n) }
        let folds = a.body.skinMeshes().flatMap { $0.1.edgeLines }
        guard !folds.contains(where: { l in zip(l, l.dropFirst()).reduce(0, { $0 + ($1.1 - $1.0).length }) > 4 * gap && l.allSatisfy { abs(off($0)) < 2 * gap } }) else { return .unasked("the cut runs along a fold") }
        let near = whole.filter { t in min(abs(off(t.0)), abs(off(t.1)), abs(off(t.2))) < 4 * gap || off(t.0) * off(t.1) < 0 || off(t.1) * off(t.2) < 0 }
        typealias Side = (Vec3, Vec3)
        var over: [Side] = [], under: [Side] = []
        for piece in pieces {
            let m = piece.mesh
            let close = m.positions.map { abs(off($0)) < 1.2 * gap }
            let beside = m.triangles.filter { close[$0.0] || close[$0.1] || close[$0.2] }
            // Whether each corner is on the surface as it was, and one number
            // for corners in one place.
            var on: [Int: Bool] = [:], same: [Int: Int] = [:], first: [ModelerSoftMesh.Key: Int] = [:]
            for i in Set(beside.flatMap { [$0.0, $0.1, $0.2] }).sorted() {
                let p = m.positions[i], key = ModelerSoftMesh.key(p)
                same[i] = first[key] ?? i
                if first[key] == nil { first[key] = i }
                on[i] = (abs(off(p)) < 3 * gap ? near : whole).contains { ComboSeen.gap(p, $0) < 1e-4 }
            }
            // Where the surface left on this piece ends: a line one triangle
            // on it walks and no other.
            var walks: [[Int]: Int] = [:]
            for t in beside where on[t.0] == true && on[t.1] == true && on[t.2] == true {
                guard let x = same[t.0], let y = same[t.1], let z = same[t.2] else { continue }
                for (i, j) in [(x, y), (y, z), (z, x)] where i != j { walks[[min(i, j), max(i, j)], default: 0] += 1 }
            }
            for (e, n) in walks where n == 1 {
                let a = m.positions[e[0]], b = m.positions[e[1]]
                guard max(abs(off(a)), abs(off(b))) < 1.2 * gap else { continue }
                if off(a) > 0 { over.append((a, b)) } else { under.append((a, b)) }
            }
        }
        guard over.count > 5, under.count > 5 else { return .unasked("the cut only clips it") }
        // The middling distance: where the cut crosses a fold it is less.
        func across(_ x: [Side], _ y: [Side]) -> Double {
            let all = x.map { s in y.map { Combo.segGap(s.0, $0.0, $0.1) }.min() ?? 0 }.sorted()
            return all[all.count / 2]
        }
        let wide = min(across(over, under), across(under, over))
        // The surface ends where its edge starts to roll in, a roll back from
        // the gap on each side.
        let flat = gap + 2 * roll
        return say(wide < min(gap, flat) * 0.95 || wide > flat * 1.05 ? ["the gap is \(mm(wide)) between the surfaces, asked for \(mm(gap)) and rolled \(mm(roll))"] : [])
    }

    /// The surface runs through every curve it was made from.
    static func lofted(_ draft: ModelerSkinStep.Draft, _ a: ComboSeen, _ b: ComboSeen) -> ComboVerdict {
        let old = Set((a.body.skins ?? [:]).keys)
        let tris = b.body.skinMeshes().filter { !old.contains($0.0) }.flatMap { $0.1.corners }
        guard !tris.isEmpty else { return .wrong(["there is no surface"]) }
        for (k, curve) in draft.curves.enumerated() {
            guard case .drawn(let path) = curve else { return .unasked("a curve that is not drawn here") }
            var ring = [path.start]
            for s in path.segments { if case .line(let to) = s { ring.append(to) } else { return .unasked("a curve that is not straight") } }
            for p in comboAlong(ring) {
                let near = tris.reduce(Double.infinity) { min($0, ComboSeen.gap(p, $1)) }
                if near > 2 * a.tol { return .wrong(["the surface passes \(mm(near)) from curve \(k + 1)"]) }
            }
        }
        return say(others([], a, b))
    }

    // MARK: Taking away

    /// The line is gone; two pieces of one flat face are one again, as big as
    /// both; everything else stays.
    static func erased(_ p: Vec3, _ a: ComboSeen, _ b: ComboSeen) -> ComboVerdict {
        guard let e = a.body.edge(nearest: p, within: 0.05) else { return .unasked("no edge") }
        let pair = ModelerPickFacts.faces(of: e, in: a.body)
        var out: [String] = []
        if b.body.edges[e] != nil { out.append("the edge erased is still there") }
        if pair.count == 2, let x = a.faces[pair[0]], let y = a.faces[pair[1]], x.isFlat, y.isFlat, let at = x.tris.first?.0 {
            let was = a.flats(through: at, facing: x.normal), now = b.flats(through: at, facing: x.normal)
            if x.normal.dot(y.normal) > 1 - 1e-9 {
                if abs(area(was, a) - area(now, b)) > 4 * a.tol * length(x.rims()) { out.append("two pieces of \(area(was, a)) joined into \(area(now, b))") }
                if now.count != was.count - 1 { out.append("\(was.count) pieces became \(now.count)") }
            }
        }
        return say(out + others(Set(pair), a, b))
    }

    /// What was picked is gone, with the faces that needed it, and the rest of
    /// the model is where it was.
    static func deleted(_ picks: [ModelerPick], _ a: ComboSeen, _ b: ComboSeen) -> ComboVerdict {
        var going = Set<Int>(), out: [String] = []
        for p in picks { if case .face(let f) = p { going.insert(f); if b.body.faces[f] != nil { out.append("face \(f) was deleted and is still there") } } }
        for p in picks {
            guard case .edge(let e) = p else { continue }
            let pair = ModelerPickFacts.faces(of: e, in: a.body)
            if a.body.softenings?[e] != nil {
                // The round is what was picked: it goes, and the edge is sharp.
                if b.strips[e] != nil { out.append("the round on edge \(e) was deleted and is still drawn") }
                going.formUnion(a.beside(pair))
                continue
            }
            if b.body.edges[e] != nil { out.append("edge \(e) was deleted and is still there") }
            going.formUnion(pair)
        }
        // With a face gone the rounds that ended on it go, so the faces beside
        // it show out to their sharp edges.
        // A round that ran on past the opening has nothing to end on either.
        if a.body.softenings?.isEmpty == false { going.formUnion(a.beside(a.beside(going))) }
        return say(out + others(going, a, b))
    }
}

extension ComboSeen.Face {
    /// The area inside a flat closed run.
    static func flat(_ r: [Vec3]) -> Double {
        guard let o = r.first else { return 0 }
        return r.indices.reduce(Vec3.zero) { $0 + (r[$1] - o).cross(r[($1 + 1) % r.count] - o) }.length / 2
    }

    /// Whether `p` is inside a flat closed run looking along `n`.
    static func holds(_ r: [Vec3], _ p: Vec3, _ n: Vec3) -> Bool {
        let u = n.anyPerpendicular, v = n.cross(u)
        return ModelerTriangulate.contains(r.map { ($0.dot(u), $0.dot(v)) }, (p.dot(u), p.dot(v)), strictly: false)
    }
}
