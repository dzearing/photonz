import CoreGraphics
import Foundation
@testable import PhotonzCore

// MARK: - Every basic modelling tool on the output of every other
//
// The user, 2026-12-17, after three bugs in five minutes (round then click
// picked a ghost edge, round then push tore the solid, bevel then push made
// it vanish): "these are basic features and this feels untested and
// unpolished". Each tool had been tested on a fresh box. This is the kit that
// runs them on each other's output: four bodies to start from, one step maker
// per tool aimed at a face, and the checks every result must pass (sound,
// closed, never empty, what is seen can be picked and snapped to and nothing
// else can, and a stored copy, as undo and redo keep it, is the same body).
// `ModelerCombinationTests` runs it as a matrix and as random sequences.

/// The basic tools, as the steps model_solid takes for them.
enum ComboTool: String, CaseIterable, Sendable {
    case line, closeLoop, rectangle, circle, pushPull, move, rotate, scale, offset, followPath, round, bevel, split, erase, delete, surface
    case shell, changingRound, cutPanel, thicken
}

/// What a combination starts from.
enum ComboStart: String, CaseIterable, Sendable {
    case box, cylinder, roundedBox, blend
    /// Only the front's top edge soft: the face beside it is as wide as it was
    /// and not as tall, which is where the user found Offset wrong.
    case oneRound, oneBevel
    /// The same edge rounded 0.3 and the one across the top 0.1.
    case twoRounds
    /// One upright edge rounded 0.4, then the loop round the top rounded 0.2:
    /// the small round runs on round the big one.
    case roundedRim

    func body() throws -> ModelerBody {
        var b = ModelerBody()
        switch self {
        case .box, .roundedBox, .oneRound, .oneBevel, .twoRounds, .roundedRim:
            let f = try b.draw(.polygon([Vec3(0, 0, 0), Vec3(2, 0, 0), Vec3(2, 0, 2), Vec3(0, 0, 2)]), on: .plane(.ground))
            _ = try b.pushPull(f, by: 2)
            func top(_ z: Double) -> [Int] { b.edge(nearest: Vec3(1, 2, z), within: 1e-6).map { [$0] } ?? [] }
            switch self {
            case .roundedBox: try b.soften(b.softenableEdges(), ModelerSoftening(.round, size: 0.2))
            case .oneRound: try b.soften(top(2), ModelerSoftening(.round, size: 0.2))
            case .oneBevel: try b.soften(top(2), ModelerSoftening(.bevel, size: 0.2))
            case .twoRounds:
                try b.soften(top(2), ModelerSoftening(.round, size: 0.3))
                try b.soften(top(0), ModelerSoftening(.round, size: 0.1))
            case .roundedRim:
                try b.soften(b.edge(nearest: Vec3(2, 1, 2), within: 1e-6).map { [$0] } ?? [], ModelerSoftening(.round, size: 0.4))
                let rim = [Vec3(1, 2, 2), Vec3(1, 2, 0), Vec3(0, 2, 1), Vec3(2, 2, 1)].compactMap { b.edge(nearest: $0, within: 1e-6) }
                try b.soften(rim, ModelerSoftening(.round, size: 0.2))
            default: break
            }
        case .cylinder:
            let f = try b.draw(.circle(centre: Vec3(1, 0, 1), radius: 0.8), on: .plane(.ground))
            _ = try b.pushPull(f, by: 1.5)
        case .blend:
            // A square standing up blended into a circle a metre behind it.
            let facingZ = { (o: Vec3) in ModelerPlane(origin: o, normal: Vec3(0, 0, 1), u: Vec3(1, 0, 0)) }
            let square = try b.draw(.polygon([Vec3(0.5, 0.5, 2), Vec3(1.5, 0.5, 2), Vec3(1.5, 1.5, 2), Vec3(0.5, 1.5, 2)]),
                                    on: .plane(facingZ(Vec3(0, 0.5, 2))))
            _ = try b.draw(.circle(centre: Vec3(1, 1, 0), radius: 0.6), on: .plane(facingZ(Vec3(1, 1, 0))))
            let path = try b.addPath(ModelerSweepPath(start: Vec3(1, 1, 2), segments: [.line(to: Vec3(1, 1, 0))]))
            _ = try b.followPath(face: square, along: .path(path), hold: .follow)
        }
        return b
    }
}

/// A seeded random source (SplitMix64), the same sequence every run.
struct ComboRandom: RandomNumberGenerator, Sendable {
    var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// A flat face's geometry for aiming a step at it.
struct ComboFace {
    var id: Int
    var plane: ModelerPlane
    /// Its loops as seen, in the plane's own coordinates, finely drawn.
    var loops: [[(Double, Double)]]
    /// A point well inside it (in no hole) and how far it is from any edge.
    var inside: (Double, Double)
    var clearance: Double

    init?(_ body: ModelerBody, _ id: Int) {
        guard let f = body.faces[id], case .plane(let p) = f.surface else { return nil }
        // The face as it is seen, its rounds taken off, which is what a person
        // aims at: a line runs to the edge drawn, not the one before rounding.
        let seen = body.softenings?.isEmpty == false ? body.softened(detail: .standard).faceOutlines[id] : nil
        let loops = (seen ?? f.loops.map { body.polygon(of: $0, detail: .standard) }).map { $0.map(p.local) }
        guard let outer = loops.first, outer.count >= 3 else { return nil }
        var lo = outer[0], hi = outer[0]
        for q in outer {
            lo = (min(lo.0, q.0), min(lo.1, q.1))
            hi = (max(hi.0, q.0), max(hi.1, q.1))
        }
        func clearance(_ q: (Double, Double)) -> Double {
            guard ModelerTriangulate.contains(outer, q, strictly: true),
                  !loops.dropFirst().contains(where: { ModelerTriangulate.contains($0, q, strictly: false) }) else { return -1 }
            var d = Double.infinity
            for l in loops {
                for i in l.indices { d = min(d, Self.gap(q, l[i], l[(i + 1) % l.count])) }
            }
            return d
        }
        var best: ((Double, Double), Double)?
        let n = 12
        for i in 0...n {
            for j in 0...n {
                let q = (lo.0 + (hi.0 - lo.0) * Double(i) / Double(n), lo.1 + (hi.1 - lo.1) * Double(j) / Double(n))
                let c = clearance(q)
                if c > (best?.1 ?? 0) { best = (q, c) }
            }
        }
        guard let best, best.1 > 1e-4 else { return nil }
        self.id = id
        self.plane = p
        self.loops = loops
        self.inside = best.0
        self.clearance = best.1
    }

    var centre: Vec3 { plane.point(inside.0, inside.1) }

    static func gap(_ q: (Double, Double), _ a: (Double, Double), _ b: (Double, Double)) -> Double {
        let ab = (b.0 - a.0, b.1 - a.1), aq = (q.0 - a.0, q.1 - a.1)
        let len2 = ab.0 * ab.0 + ab.1 * ab.1
        let t = len2 > 0 ? max(0, min(1, (aq.0 * ab.0 + aq.1 * ab.1) / len2)) : 0
        let d = (aq.0 - ab.0 * t, aq.1 - ab.1 * t)
        return (d.0 * d.0 + d.1 * d.1).squareRoot()
    }

    /// The line through the inside point at `angle` (radians, from the
    /// plane's across) run to the nearest edge each way: a cut across the
    /// face from edge to edge.
    func chord(angle: Double, body: ModelerBody) -> (Vec3, Vec3)? {
        let d = (cos(angle), sin(angle))
        var plus = Double.infinity, minus = -Double.infinity
        for l in loops {
            for i in l.indices {
                let a = l[i], b = l[(i + 1) % l.count]
                let e = (b.0 - a.0, b.1 - a.1)
                let den = d.0 * e.1 - d.1 * e.0
                guard abs(den) > 1e-12 else { continue }
                let w = (a.0 - inside.0, a.1 - inside.1)
                let t = (w.0 * e.1 - w.1 * e.0) / den
                let s = (w.0 * d.1 - w.1 * d.0) / den
                guard s >= -1e-9, s <= 1 + 1e-9 else { continue }
                if t > 0 { plus = min(plus, t) } else { minus = max(minus, t) }
            }
        }
        guard plus.isFinite, minus.isFinite else { return nil }
        func onEdge(_ t: Double) -> Vec3 {
            var p = plane.point(inside.0 + d.0 * t, inside.1 + d.1 * t)
            // A point on a drawn arc's chord, put back on the arc.
            if let e = body.edge(nearest: p, within: 0.05), case .arc(let c, let axis, let r)? = body.edges[e]?.curve {
                let flat = (p - c) - axis * (p - c).dot(axis)
                if flat.length > 0 { p = c + flat.normalized * r }
            }
            return p
        }
        return (onEdge(minus), onEdge(plus))
    }
}

/// What one step did.
enum ComboOutcome: Equatable, Sendable {
    case works
    /// Refused, in the sentence model_solid answers with.
    case refused(String)
    /// It landed and left something wrong.
    case wrong([String])

    var word: String {
        switch self {
        case .works: "works"
        case .refused: "refused"
        case .wrong: "wrong"
        }
    }
}

enum Combo {

    /// The flat faces of a body, lowest id first.
    static func flatFaces(_ b: ModelerBody) -> [Int] {
        b.faces.keys.sorted().filter { if case .plane? = b.faces[$0]?.surface { true } else { false } }
    }

    /// The face a step aims at when it is not told: the highest-facing flat
    /// face (the top), the largest among equals.
    static func defaultFace(_ b: ModelerBody) -> Int? {
        flatFaces(b).max { x, y in
            guard case .plane(let p)? = b.faces[x]?.surface, case .plane(let q)? = b.faces[y]?.surface else { return false }
            if abs(p.normal.y - q.normal.y) > 1e-6 { return p.normal.y < q.normal.y }
            return (ComboFace(b, x)?.clearance ?? 0) < (ComboFace(b, y)?.clearance ?? 0)
        }
    }

    /// The step `tool` makes on face `id`, with its sizes drawn from `rng`
    /// (or the middle choice of each when nil). Nil when the face gives it
    /// nothing to aim at.
    static func step(_ tool: ComboTool, on id: Int?, in b: ModelerBody, rng: inout ComboRandom?) -> ModelerStep? {
        func pick<T>(_ options: [T]) -> T {
            guard var g = rng else { return options[options.count / 2] }
            let v = options[Int(g.next() % UInt64(options.count))]
            rng = g
            return v
        }
        let all = b.edges.keys.sorted()
        if tool == .erase {
            // An edge of the face, or any edge when there is no face.
            let pool = id.map { ModelerPickFacts.edges(of: $0, in: b).sorted() } ?? all
            guard !pool.isEmpty else { return nil }
            let e = pick(pool)
            return .erase(near: b.middle(of: ModelerBody.Coedge(edge: e, forward: true)).point)
        }
        if tool == .delete {
            // The face, one of its edges (the faces there go too), or both.
            guard let id, b.faces[id] != nil else { return nil }
            let e = pick(ModelerPickFacts.edges(of: id, in: b).sorted())
            return .delete(pick([[.edge(e)], [.face(id)], [.face(id), .edge(e)]]))
        }
        if tool == .cutPanel || tool == .thicken {
            // The blended sweep, or the solid the surface tool joined; what
            // is all flat faces says why it takes neither.
            guard let on = (b.skinJoins ?? [:]).keys.min() ?? (b.sweeps ?? [:]).keys.min() ?? id, let (lo, hi) = b.bounds(detail: .coarse) else { return nil }
            if tool == .thicken { return .finish(.thicken(.id(on), by: pick([0.01, 0.02, -0.02]))) }
            // Sawn across, one way or another.
            let m = (lo + hi) * 0.5, e = hi - lo
            let (a, z, along) = pick([(Vec3(lo.x - 1, m.y, m.z), Vec3(hi.x + 1, m.y, m.z), Vec3(0, 0, 1)),
                                      (Vec3(m.x, m.y, lo.z - 1), Vec3(m.x, m.y, hi.z + 1), Vec3(0, 1, 0)),
                                      (Vec3(lo.x - 1, m.y + e.y * 0.1, m.z), Vec3(hi.x + 1, m.y + e.y * 0.2, m.z), Vec3(0, 0, 1))])
            return .finish(.cut(of: .id(on), with: .drawn(ModelerSweepPath(start: a, segments: [.line(to: z)])),
                                .init(gap: pick([0.02, 0.03, 0.04]), roll: pick([0, 0.005, 0.01])), along: along, through: true, name: nil))
        }
        guard let id, let f = ComboFace(b, id) else {
            // Steps on the whole model need no face.
            return nil
        }
        let c = f.centre, n = f.plane.normal
        switch tool {
        case .line, .split:
            guard let (a, z) = f.chord(angle: pick([0, 0.4, .pi / 2, 1.1]), body: b) else { return nil }
            return tool == .line ? .line(.id(id), points: [a, z]) : .split(.id(id), from: a, to: z)
        case .closeLoop:
            // Two lines out from one stretch of the face's outline and back:
            // a triangle closed against the face's edge, outside the face
            // (the L's notch, SketchUp style).
            guard let outer = f.loops.first, outer.count >= 3 else { return nil }
            let i = pick(Array(outer.indices))
            let a = outer[i], z = outer[(i + max(1, outer.count / 8)) % outer.count]
            let m = ((a.0 + z.0) / 2, (a.1 + z.1) / 2)
            var out = (m.0 - f.inside.0, m.1 - f.inside.1)
            let len = hypot(out.0, out.1)
            guard len > 1e-9 else { return nil }
            out = (out.0 / len, out.1 / len)
            let reach = hypot(z.0 - a.0, z.1 - a.1) * pick([0.3, 0.6, 1.0]) + 0.05
            let apex = (m.0 + out.0 * reach, m.1 + out.1 * reach)
            return .line(.id(id), points: [f.plane.point(a.0, a.1), f.plane.point(apex.0, apex.1), f.plane.point(z.0, z.1)])
        case .rectangle:
            let s = f.clearance * pick([0.6, 1.0, 1.2])
            return .draw(.rectangle(center: c, width: s, height: s * pick([0.7, 1, 1.3]) / 1.3), on: .id(id))
        case .circle:
            return .draw(.circle(center: c, radius: f.clearance * pick([0.3, 0.6, 0.9])), on: .id(id))
        case .pushPull:
            return .pushPull(.id(id), by: pick([-0.3, 0.15, 0.4, 0.8]), newFace: pick([false, false, true]))
        case .move:
            if pick([true, false]) {
                return .transform([.face(id)], .move(n * pick([-0.2, 0.25, 0.5])))
            }
            return .transformSolid(.id(id), .move(Vec3(pick([-0.5, 0.3, 1]), pick([0, 0.4]), pick([0, -0.7]))))
        case .rotate:
            let axis = pick([Vec3(0, 1, 0), Vec3(1, 0, 0), n])
            return .transformSolid(.id(id), .rotate(centre: c, axis: axis, degrees: pick([-45, 30, 90])))
        case .scale:
            if pick([true, false]) {
                let k = pick([0.6, 0.8, 1.25])
                let factors = Vec3(abs(n.x) > 0.9 ? 1 : k, abs(n.y) > 0.9 ? 1 : k, abs(n.z) > 0.9 ? 1 : k)
                return .transform([.face(id)], .scale(centre: c, factors: factors))
            }
            return .transformSolid(.id(id), .scale(centre: c, factors: pick([Vec3(1.5, 1, 1), Vec3(0.5, 0.5, 0.5), Vec3(1, 2, 1)])))
        case .offset:
            // Rounded by the distance, by a radius of its own that fits, or by
            // one that has to be held: told apart by the face, not by another
            // number drawn, so every seed still makes the solids it always did
            // up to here.
            let by = -f.clearance * pick([0.3, 0.5, 0.8]), round = pick([false, true])
            return .offset(.id(id), by: by, round: round, radius: round ? [nil, 0.15, 5][id % 3].map { $0 * f.clearance } : nil)
        case .followPath:
            let path = ModelerSweepPath(start: c, segments: [.line(to: c + n * pick([0.3, 0.6]))])
            return .followFace(.id(id), along: .given(path), hold: .follow, capped: true, into: .none)
        case .round, .bevel:
            let s = ModelerSoftening(tool == .round ? .round : .bevel, size: pick([0.05, 0.1, 0.2, 0.35]))
            return .soften(pick([.face(.id(id)), .face(.id(id)), .solid(.id(id))]), s)
        case .changingRound:
            let k = pick([0.05, 0.1, 0.15])
            return .soften(pick([.face(.id(id)), .solid(.id(id))]),
                           ModelerSoftening(.round, size: 2 * k, radii: [.init(at: 0, radius: k), .init(at: 0.5, radius: 2 * k), .init(at: 1, radius: k)]))
        case .shell:
            return .finish(.shell(open: [.id(id)], thickness: pick([0.03, 0.08, -0.05])))
        case .surface:
            // A loft standing on the face, through three four-sided curves
            // drawn in the step itself, its ends filled and joined into a
            // solid. Round ones (ModelerSkinTests) cost four times as much to
            // draw, and what is asked here is how the tools get on.
            let (u, v) = (f.plane.u.normalized, n.cross(f.plane.u.normalized))
            func ring(_ r: Double, _ h: Double) -> ModelerCurveChoice {
                let p = (0..<4).map { k -> Vec3 in
                    let a = 2 * Double.pi * Double(k) / 4
                    return c + u * (cos(a) * r) + v * (sin(a) * r) + n * h
                }
                return .drawn(ModelerSweepPath(start: p[0], segments: p.dropFirst().map { .line(to: $0) }, closed: true))
            }
            let r = f.clearance * pick([0.3, 0.5, 0.8]), h = pick([0.2, 0.4])
            var draft = ModelerSkinStep.Draft(kind: .loft, curves: [ring(r, 0), ring(r * pick([0.7, 1.1]), h / 2), ring(r * 0.5, h)])
            draft.capped = true
            return .skin(.make(draft, name: nil, reshape: nil))
        case .erase, .delete, .cutPanel, .thicken:
            return nil
        }
    }

    // MARK: Checks

    /// Everything wrong with a body after a step landed, in words; empty
    /// when it is sound. `before` is the body the step ran on.
    static func problems(_ b: ModelerBody, before: ModelerBody, step: ModelerStep, picking: Bool = true) -> [String] {
        var seen: ComboSeen?
        return problems(b, before: before, step: step, picking: picking, drawn: &seen)
    }

    /// What a softened model draws and cannot pick: a line's end that is no
    /// point, a face whose loop has a gap in it, or a curve no loop runs
    /// through.
    static func unpicked(_ picker: ModelerPicker) -> [String] {
        var out: [String] = []
        for line in picker.seenLines where line.part.isRoundLine {
            guard let ends = line.ends else { continue }
            for p in [ends.0, ends.1] where !picker.seenPoints.contains(where: { ($0.at - p).length < ModelerPicker.samePoint }) {
                out.append("no point to pick at the end of \(line.part)")
            }
        }
        for face in picker.body.faces.keys.sorted() {
            for loop in picker.seenOutline(of: face) where loop.count > 1 {
                let runs = loop.compactMap { picker.lineIndex[$0] }.map { picker.seenLines[$0].points }
                // Each line meets the next, one's end on the other; a ring is
                // closed on its own.
                func meet(_ p: [Vec3], _ q: [Vec3]) -> Bool {
                    [p[0], p[p.count - 1]].contains { end in
                        zip(q, q.dropFirst()).contains { ModelerBody.distance(from: end, toSegment: $0, $1) < ModelerPicker.samePoint }
                    }
                }
                let open = runs.filter { ($0[0] - $0[$0.count - 1]).length > ModelerPicker.samePoint }
                let gap = open.count > 1 && open.indices.contains { i in
                    let a = open[i], b = open[(i + 1) % open.count]
                    return !meet(a, b) && !meet(b, a)
                }
                if gap { out.append("the loop round face \(face) has a gap") }
            }
        }
        for part in picker.seenLines.map(\.part) where part.isEnd {
            let loop = picker.seenLoop(from: part, near: nil)
            if !loop.contains(part) || !ModelerCurveLoopTests.rings(loop, picker) { out.append("no closed loop through \(part): \(loop)") }
        }
        return out
    }

    /// `problems`, handing back the model as it was drawn to find them.
    static func problems(_ b: ModelerBody, before: ModelerBody, step: ModelerStep, picking: Bool, drawn: inout ComboSeen?) -> [String] {
        var out = b.check().map { "check: " + $0 }
        // Never empty, unless the step was an erase.
        let empty = b.faces.isEmpty && (b.sweeps ?? [:]).isEmpty && (b.cages ?? [:]).isEmpty
        if empty, !before.faces.isEmpty || !(before.sweeps ?? [:]).isEmpty {
            switch step {
            case .erase, .delete: break
            default: out.append("the model is gone")
            }
        }
        // Delete opens a solid on purpose, and what is done to an open one
        // may leave it open: its gaps are checked to be where its faces are
        // missing, not that there are none.
        var opened = before.components().contains { !$0.closed }
        if case .delete = step { opened = true }
        // A lone flat face is a sheet waiting to be pushed (a triangle
        // closed against a solid's edge, as a shape drawn on the ground is):
        // open by nature, and allowed to lie along the solid's edge.
        // Each solid is judged on its own: two sound solids may touch along
        // a line (a prism pulled up off a triangle closed against a box's
        // edge), as SketchUp lets them.
        var sheets = Set<Int>()
        var pieceOf: [Int: Int] = [:]
        for (k, c) in b.components().enumerated() {
            for f in c.faces { pieceOf[f] = k }
            guard !c.closed else { continue }
            let planes = c.faces.compactMap { f -> ModelerPlane? in
                if case .plane(let p)? = b.faces[f]?.surface { return p }
                return nil
            }
            if planes.count == c.faces.count, let p0 = planes.first,
               planes.allSatisfy({ abs($0.normal.dot(p0.normal)) > 1 - 1e-9 && abs(p0.distance(to: $0.origin)) < 1e-6 }) {
                sheets.formUnion(c.faces)
                continue
            }
            if !opened { out.append("the solid with face \(c.faces.first ?? -1) is open") }
        }
        // A round that is set must be built: nothing silently dropped. With
        // picking, the drawn triangles are the picker's own, so the body is
        // built once; without, it is built at the coarse detail, the check's
        // quick look.
        let size = max(b.boundsSize(), 1e-6)
        var session: ModelerSession?
        if picking {
            var s = ModelerSession(body: b)
            s.grid = 0
            s.setTool(.select)
            session = s
        }
        let detail: ModelerDetail = picking ? .standard : .coarse
        let tris: [(Vec3, Vec3, Vec3)]
        var seen: [(Vec3, Vec3, Vec3)] = []
        var pieces: [Int] = []
        let normals: [Vec3]
        let soft: ModelerSoftened? = b.softenings?.isEmpty == false ? (session?.picker.soft ?? b.softened(detail: detail)) : nil
        if let s = soft {
            if s.triangles.isEmpty, !b.faces.isEmpty { out.append("a softened model draws nothing") }
            if !s.isSound { out.append("its rounds are not sound") }
            if !s.dropped.isEmpty { out.append("rounds set but not drawn on edges \(s.dropped.sorted())") }
            seen = s.triangles.map { $0.p }
            let solid = s.triangles.filter { !sheets.contains($0.owner.face) }
            tris = solid.map { $0.p }
            pieces = solid.map { pieceOf[$0.owner.face] ?? -1 }
            normals = solid.map { $0.n.0 + $0.n.1 + $0.n.2 }
            drawn = ComboSeen(b, detail: detail, soft: s)
        } else {
            let t = session?.picker.triangles ?? b.triangles(detail: detail)
            seen = t.map { ($0.a, $0.b, $0.c) }
            drawn = ComboSeen(b, detail: detail, triangles: t)
            let solid = t.filter { !sheets.contains($0.face) }
            tris = solid.map { ($0.a, $0.b, $0.c) }
            pieces = solid.map { pieceOf[$0.face] ?? -1 }
            normals = solid.map { ($0.b - $0.a).cross($0.c - $0.a) }
        }
        if let picker = session?.picker, picker.soft != nil { out += unpicked(picker) }
        var openEdges = 0, tangledEdges = 0
        if Set(pieces).count > 1 {
            var groups: [Int: [(Vec3, Vec3, Vec3)]] = [:]
            for (k, t) in tris.enumerated() { groups[pieces[k], default: []].append(t) }
            for g in groups.values {
                let s = ModelerMeshSoundness(triangles: g, size: size)
                openEdges += s.openEdges
                tangledEdges += s.tangledEdges
            }
        } else {
            let sound = ModelerMeshSoundness(triangles: tris, size: size)
            openEdges = sound.openEdges
            tangledEdges = sound.tangledEdges
        }
        if openEdges > 0, !(opened && Self.gapsAreRims(b, tris, soft, detail)) { out.append("the drawn model has \(openEdges) open edges (a gap)") }
        if tangledEdges > 0 { out.append("the drawn model has \(tangledEdges) tangled edges") }
        var specks = 0, insideOut = 0
        // A small round is drawn in small pieces.
        let speck = min(size * 1e-4, (b.softenings?.values.map(\.size).min() ?? .infinity) * 0.02)
        for (k, t) in tris.enumerated() {
            let g = (t.1 - t.0).cross(t.2 - t.0)
            if g.dot(normals[k]) < 0 { insideOut += 1 }
            if max((t.1 - t.0).length, (t.2 - t.1).length, (t.0 - t.2).length) < speck { specks += 1 }
        }
        if insideOut > 0 { out.append("\(insideOut) drawn triangles face inward") }
        if specks > 0 { out.append("\(specks) specks (slivers under 1e-4 of the model)") }
        for (id, sweep) in (b.sweeps ?? [:]).sorted(by: { $0.key < $1.key }) {
            guard let m = try? sweep.mesh() else {
                out.append("sweep \(id) cannot be drawn")
                continue
            }
            let s = ModelerMeshSoundness(mesh: m, size: ModelerSweep.extent(m.positions))
            if !s.watertight { out.append("sweep \(id) is not watertight") }
        }
        // Surfaces still come out of their curves, what was joined into a
        // solid is closed, and each is picked where it is seen.
        if b.skins != nil {
            if (try? b.solvedSkins()) == nil { out.append("a surface no longer comes out of its curves") }
            for j in b.joins(detail: .coarse) where !j.closed { out.append("joined surfaces came open for \(j.openLength) m") }
            if b.skins?.count != b.skinMeshes(detail: .coarse).filter({ $0.1.area > 0 }).count { out.append("a surface draws nothing") }
        }
        if (before.skins?.count ?? 0) > (b.skins?.count ?? 0) { out.append("a surface is gone") }
        // What was cut or thickened still works out: an even gap, and every
        // piece of a thick one closed.
        for (t, f) in b.finishes ?? [:] {
            if let why = b.finishProblem(t) {
                out.append("\(t) is drawn whole: \(why)")
                continue
            }
            for p in b.finishedPieces().filter({ $0.target == t }) where f.thickness != nil && !p.closed { out.append("thick piece \(p.id) of \(t) is open") }
        }
        // (Where a cut crosses a hard crease at a slant its two edges come
        // nearer straight across the fold, and `gaps` says by how much; on a
        // smooth surface ModelerPanelTests hold it to a tenth of a millimetre.)
        for g in b.gaps() where g.narrowest < 0.15 * g.asked { out.append("a gap of \(g.asked) pinches to \(g.narrowest)") }
        // Undo and redo keep the body as its stored bytes: the copy must be
        // the same body.
        if ModelerBody(stored: b.stored()) != b { out.append("the stored copy (what undo and redo keep) differs") }
        if let session, out.isEmpty { out += pickProblems(session, tris: seen) }
        return out
    }

    /// Whether every gap in the model as drawn is where a face is missing.
    static func gapsAreRims(_ b: ModelerBody, _ tris: [(Vec3, Vec3, Vec3)], _ soft: ModelerSoftened?,
                            _ detail: ModelerDetail) -> Bool {
        if let soft { return b.isOpenOnlyAtRims(soft.triangles.map(\.p)) }
        let uses = b.edgeUses()
        let rims = b.edges.keys.filter { uses[$0]?.count == 1 }.map { b.samples(of: $0, detail: detail) }
        return ModelerSoftMesh.gaps(tris).allSatisfy { p, q in
            let m = (p + q) * 0.5
            return rims.contains { r in zip(r, r.dropFirst()).contains { segGap(m, $0, $1) <= 1e-3 * max(b.boundsSize(), 1) } }
        }
    }

    /// What is seen can be picked and snapped to, and nothing else can.
    static func pickProblems(_ b: ModelerBody, clicks: Int = clicksPerBody) -> [String] {
        var s = ModelerSession(body: b)
        s.grid = 0
        s.setTool(.select)
        let tris: [(Vec3, Vec3, Vec3)] = s.picker.soft.map { $0.triangles.map(\.p) } ?? s.picker.triangles.map { ($0.a, $0.b, $0.c) }
        return pickProblems(s, tris: tris, clicks: clicks)
    }

    /// At most this many faces and lines are clicked per body, spread
    /// evenly over all of them: enough to catch a ghost, quick enough to
    /// run on every cell.
    static let clicksPerBody = 8

    static func pickProblems(_ s: ModelerSession, tris: [(Vec3, Vec3, Vec3)], clicks: Int = clicksPerBody) -> [String] {
        guard !tris.isEmpty else { return [] }
        let b = s.body
        var out: [String] = []
        let size = max(b.boundsSize(), 1e-6)
        let near = size * 1e-6 + 1e-9
        let picker = s.picker
        // The drawn model's corners, and the triangles at each: a line or a
        // corner that is drawn is made of them.
        var at: [ModelerSoftMesh.Key: [Int]] = [:]
        for (k, t) in tris.enumerated() {
            for p in [t.0, t.1, t.2] { at[ModelerSoftMesh.key(p), default: []].append(k) }
        }
        // A corner of the drawing is found by its key; a point part way
        // along a drawn edge (a line's end where a round runs past it) is
        // found the slow way, on any triangle, which is rare.
        func touching(_ p: Vec3) -> [Int] {
            if let ks = at[ModelerSoftMesh.key(p)] { return ks }
            let tol = near * 10
            return tris.indices.filter { i in
                let (a, b, c) = tris[i]
                if segGap(p, a, b) <= tol || segGap(p, b, c) <= tol || segGap(p, c, a) <= tol { return true }
                let g = (b - a).cross(c - a)
                guard g.length > 0 else { return false }
                let n = g.normalized
                guard abs((p - a).dot(n)) <= tol else { return false }
                return (b - a).cross(p - a).dot(n) >= 0 && (c - b).cross(p - b).dot(n) >= 0 && (a - c).cross(p - c).dot(n) >= 0
            }
        }
        // A loose line is a drawn line of its own (edges first, faces after):
        // it and its ends count as the model.
        let wireRuns = b.wires.sorted().map { b.samples(of: $0, detail: .standard) }
        func onWire(_ p: Vec3) -> Bool {
            wireRuns.contains { r in zip(r, r.dropFirst()).contains { segGap(p, $0, $1) <= near * 10 } }
        }
        func onModel(_ p: Vec3) -> Bool { !touching(p).isEmpty || onWire(p) }
        func spread<T>(_ all: [T]) -> [T] {
            guard all.count > clicks else { return all }
            return (0..<clicks).map { all[$0 * all.count / clicks] }
        }
        // No line or corner floating off the drawn model (a ghost).
        for line in picker.seenLines {
            if let p = line.points.first(where: { !onModel($0) }) {
                out.append("a \(line.part) line floats off the model at \(fmt(p))")
                break
            }
        }
        for c in picker.seenCorners where !onModel(c) {
            out.append("a corner floats off the model at \(fmt(c))")
            break
        }
        // Every face that is drawn can be clicked from just in front of it.
        var faceTri: [Int: (Vec3, Vec3)] = [:]
        var best: [Int: Double] = [:]
        if b.softenings?.isEmpty == false {
            for t in picker.soft?.triangles ?? [] {
                guard case .face(let f) = t.owner else { continue }
                let g = (t.p.1 - t.p.0).cross(t.p.2 - t.p.0)
                if g.length > best[f] ?? 0 { best[f] = g.length; faceTri[f] = ((t.p.0 + t.p.1 + t.p.2) * (1.0 / 3), g.normalized) }
            }
        } else {
            for t in picker.triangles {
                let g = (t.b - t.a).cross(t.c - t.a)
                if g.length > best[t.face] ?? 0 { best[t.face] = g.length; faceTri[t.face] = ((t.a + t.b + t.c) * (1.0 / 3), g.normalized) }
            }
        }
        let eps = size * 1e-3
        for (f, (m, n)) in spread(faceTri.sorted(by: { $0.key < $1.key })) {
            let ray = ModelerRay(origin: m + n * eps, direction: -n)
            let seen = s.seen(under: ray).map(\.pick)
            if seen.contains(.face(f)) || seen.contains(where: { if case .edge = $0 { true } else { false } }) { continue }
            out.append("face \(f) cannot be clicked (a click on it picks \(seen))")
            break
        }
        // Every line that is drawn can be clicked at its middle, from the
        // side its faces look to.
        for line in spread(picker.seenLines) {
            guard let edge = line.part.edge, line.points.count >= 2 else { continue }
            let k = (line.points.count - 1) / 2
            let m = (line.points[k] + line.points[k + 1]) * 0.5
            var outward = Vec3.zero
            for i in touching(line.points[k]) {
                let t = tris[i]
                let g = (t.1 - t.0).cross(t.2 - t.0)
                if g.length > 0 { outward = outward + g.normalized }
            }
            // Looked at from across it, never along it: a line with a face
            // missing beside it can have every face at its end look its way.
            let along = (line.points[k + 1] - line.points[k]).normalized
            let bare = b.wires.contains(edge) || isRim(edge, of: b)
            if bare || outward.length > 1e-9 {
                outward = outward - along * outward.dot(along)
                if outward.length <= 1e-6 {
                    let up = abs(along.y) < 0.9 ? Vec3(0, 1, 0) : Vec3(0, 0, 1)
                    outward = up - along * up.dot(along)
                }
            }
            guard outward.length > 1e-9 else {
                out.append("the \(line.part) line has no face beside it")
                break
            }
            let d = outward.normalized
            let ray = ModelerRay(origin: m + d * eps, direction: -d)
            // Lines drawn on top of each other (two rounds' ends meeting in a
            // mitre) are one line to the eye: picking either is right.
            let found = picker.line(along: ray, throughFaces: false)
            let onIt = found.map { f in zip(f.line.points, f.line.points.dropFirst()).contains { segGap(m, $0, $1) < near * 10 } } ?? false
            if !onIt, !s.seen(under: ray).contains(where: { $0.pick == .edge(edge) }) {
                out.append("the \(line.part) line cannot be clicked at \(fmt(m)) (picks \(s.seen(under: ray).map(\.pick)))")
                break
            }
        }
        // Every snap point on a flat face lies on the drawn model: a corner
        // on its corners, a middle or a division on its own drawn line (a
        // curve's middle on the true curve, within one chord of the drawing).
        var planes: [ModelerPlane] = []
        for id in flatFaces(b) {
            guard case .plane(let p)? = b.faces[id]?.surface, !planes.contains(where: { $0.coincidence(with: p) }) else { continue }
            planes.append(p)
        }
        func onLine(_ p: Vec3, of edge: Int) -> Bool {
            picker.seenLines.contains { l in
                l.part.edge == edge && zip(l.points, l.points.dropFirst()).contains { segGap(p, $0, $1) <= near + ModelerDetail.standard.chord }
            }
        }
        for p in planes {
            for sp in picker.snapPoints(on: p) where sp.kind != .center {
                // A drawn curve's own points are points to snap to as well,
                // wherever the faces beside it have since gone.
                let fine = sp.edge.map { onLine(sp.point, of: $0) } ?? (onModel(sp.point) || b.pathAnchors.contains { ($0 - sp.point).length < 1e-9 })
                if !fine {
                    out.append("a \(sp.kind) snap floats off the model at \(fmt(sp.point))")
                    return out
                }
            }
        }
        return out
    }

    /// Whether a face is missing beside `edge`: only one walks it.
    static func isRim(_ edge: Int, of b: ModelerBody) -> Bool { b.edgeUses()[edge]?.count == 1 }

    static func segGap(_ p: Vec3, _ a: Vec3, _ b: Vec3) -> Double {
        let ab = b - a
        let len2 = ab.dot(ab)
        let t = len2 > 0 ? max(0, min(1, (p - a).dot(ab) / len2)) : 0
        return (p - (a + ab * t)).length
    }

    static func fmt(_ p: Vec3) -> String { String(format: "(%.3f, %.3f, %.3f)", p.x, p.y, p.z) }

    // MARK: Running

    /// Runs one step the way model_solid does: all or nothing.
    static func run(_ step: ModelerStep, on b: inout ModelerBody, picking: Bool = true) -> ComboOutcome {
        var made: Int?
        return run(step, on: &b, made: &made, picking: picking)
    }

    /// `run`, also saying which face the step made or moved.
    static func run(_ step: ModelerStep, on b: inout ModelerBody, made: inout Int?, picking: Bool = true) -> ComboOutcome {
        var seen: ComboSeen?, unasked: String?
        return run(step, on: &b, made: &made, seen: &seen, unasked: &unasked, picking: picking)
    }

    /// `run`, with the model as it is drawn now in `seen` (read here when it
    /// is nil), left as it is drawn after; and why, when what the step should
    /// have done could not be worked out.
    static func run(_ step: ModelerStep, on b: inout ModelerBody, made: inout Int?, seen: inout ComboSeen?,
                    unasked: inout String?, picking: Bool = true) -> ComboOutcome {
        let before = b
        do {
            made = try b.run([step]).last
        } catch let f as ModelerStepFailure {
            if b != before { return .wrong(["a refused step changed the body: \(f.words)"]) }
            return .refused(f.words)
        } catch {
            if b != before { return .wrong(["a refused step changed the body: \(error)"]) }
            return .refused("\(error)")
        }
        let was = seen ?? ComboSeen(before, detail: picking ? .standard : .coarse)
        var now: ComboSeen?
        let p = problems(b, before: before, step: step, picking: picking, drawn: &now)
        seen = now
        guard p.isEmpty, let now else { return p.isEmpty ? .works : .wrong(p) }
        // Sound: is it what was asked for?
        switch ComboExpected.verdict(step, before: was, after: now, made: made) {
        case .right: return .works
        case .wrong(let words): return .wrong(words.map { "expected: " + $0 })
        case .unasked(let why):
            unasked = why
            return .works
        }
    }

    /// Runs `steps` from `start`; the first step that lands wrong, with the
    /// body it ran on, or nil when every one is sound.
    static func firstWrong(_ steps: [ModelerStep], from start: ModelerBody, picking: Bool = true) -> (index: Int, problems: [String])? {
        var b = start
        for (i, s) in steps.enumerated() {
            if case .wrong(let p) = run(s, on: &b, picking: picking) { return (i, p) }
        }
        return nil
    }

    /// The shortest run of `steps` (in order, some left out) that still
    /// lands wrong.
    static func shrink(_ steps: [ModelerStep], from start: ModelerBody) -> [ModelerStep] {
        var cur = steps
        if let w = firstWrong(cur, from: start) { cur = Array(cur.prefix(w.index + 1)) }
        var i = 0
        while i < cur.count {
            var trial = cur
            trial.remove(at: i)
            if !trial.isEmpty, let w = firstWrong(trial, from: start) {
                cur = Array(trial.prefix(w.index + 1))
            } else {
                i += 1
            }
        }
        return cur
    }
}
