import CoreGraphics
import Foundation

// MARK: - Picking what is seen on a softened body
//
// A body keeps its sharp edges and builds its rounds when it is drawn
// (`ModelerSoften.swift`), so its own edges and corners are not what a person
// sees: a round draws lines, a curve at each end and a surface, and takes the
// corners it replaced away. Everything here works on what is drawn. The loop
// round a face runs along the curve a round leaves in it, a round's surface is
// picked as a surface, and each end of its curves is a point.
//
// A round's lines and its surface are picked as the edge they stand for, with
// which of them was picked beside it (`ModelerSession.pickedParts`), so the
// round stays editable as one thing; its ends are points of their own.

/// A point a round draws: where the round along `edge` meets `face`, at the
/// end of it nearest the body's corner `corner`. Where two rounds share a
/// point it goes by the lower edge, then face.
public struct ModelerRoundPoint: Hashable, Sendable {
    public var corner: Int
    public var edge: Int
    public var face: Int

    public init(corner: Int, edge: Int, face: Int) {
        (self.corner, self.edge, self.face) = (corner, edge, face)
    }
}

/// One thing drawn that a click picks: the pick, and which piece of a softened
/// body it was picked by.
public struct ModelerSeen: Hashable, Sendable {
    public var pick: ModelerPick
    public var part: ModelerSoftPart?

    public init(_ pick: ModelerPick, _ part: ModelerSoftPart? = nil) {
        self.pick = pick
        self.part = part
    }

    /// The line `part`, picked.
    init?(line part: ModelerSoftPart) {
        guard let edge = part.edge else { return nil }
        self.init(.edge(edge), part.isRoundLine || part.isEnd ? part : nil)
    }

    /// A round's surface, or the patch where rounds meet.
    public var isRoundSurface: Bool {
        switch part {
        case .round?, .corner?: true
        default: false
        }
    }
}

// MARK: - The picks and their pieces, changed together

extension ModelerPicking {
    typealias Parts = [ModelerPick: Set<ModelerSoftPart>]

    /// `found` changing the picks and the pieces they were picked by, the way
    /// `change` says. Two lines of one round are two things picked: Command on
    /// one leaves the other. A pick with no pieces is the whole of it.
    static func apply(_ found: [ModelerSeen], to picks: [ModelerPick], parts: Parts,
                      _ change: ModelerPickChange) -> (picks: [ModelerPick], parts: Parts) {
        var picks = change == .replace ? [] : picks, parts = change == .replace ? [:] : parts
        let before = (picks: Set(picks), parts: parts)
        func add(_ one: ModelerSeen) {
            if !picks.contains(one.pick) {
                picks.append(one.pick)
                parts[one.pick] = one.part.map { [$0] }
            } else if parts[one.pick] != nil {
                if let part = one.part { parts[one.pick]?.insert(part) } else { parts[one.pick] = nil }
            }
        }
        func remove(_ one: ModelerSeen) {
            if let part = one.part, var left = parts[one.pick] {
                left.remove(part)
                parts[one.pick] = left
                guard left.isEmpty else { return }
            }
            picks.removeAll { $0 == one.pick }
            parts[one.pick] = nil
        }
        for one in found {
            switch change {
            case .replace, .add: add(one)
            case .remove: remove(one)
            case .toggle:
                let whole = before.parts[one.pick] == nil || one.part == nil
                let had = before.picks.contains(one.pick) && (whole || one.part.map { before.parts[one.pick]?.contains($0) == true } == true)
                if had { remove(one) } else { add(one) }
            }
        }
        return (picks, parts)
    }
}

// MARK: - What a softened body shows

extension ModelerSoftened {
    /// Where a round's point is now; nil when the round is not drawn.
    func place(of point: ModelerRoundPoint, in body: ModelerBody) -> Vec3? {
        guard let edge = body.edges[point.edge], edge.start == point.corner || edge.end == point.corner,
              let line = pieces.first(where: { $0.part == .side(edge: point.edge, face: point.face) }) else { return nil }
        return edge.start == point.corner ? line.points.first : line.points.last
    }

    /// Every round and patch drawn, by the names it is picked by.
    var surfacesSeen: [ModelerSoftPart] {
        var out: Set<ModelerSoftPart> = []
        for t in triangles {
            switch t.owner {
            case .round(let e, _): out.insert(.round(edge: e))
            case .corner(let v, _): out.insert(.corner(vertex: v))
            case .face: break
            }
        }
        return out.sorted { a, b in
            func key(_ p: ModelerSoftPart) -> (Int, Int) {
                switch p {
                case .corner(let v): (1, v)
                default: (0, p.edge ?? 0)
                }
            }
            return key(a) < key(b)
        }
    }
}

extension ModelerPicker {
    /// How near two ends are to be one point.
    static let samePoint = 1e-6

    /// Every point the body is drawn with: its corners, but for those a round
    /// replaced, and the ends of its rounds' lines.
    static func seenPoints(_ body: ModelerBody, lines: [ModelerSoftLine], hidden: Set<Int>) -> [(pick: ModelerPick, at: Vec3)] {
        var out: [(pick: ModelerPick, at: Vec3)] = body.vertices.keys.sorted().compactMap { id in
            hidden.contains(id) ? nil : body.vertices[id].map { (.vertex(id), $0.position) }
        }
        var sides: [(edge: Int, face: Int, points: [Vec3])] = []
        for line in lines { if case .side(let e, let f) = line.part { sides.append((e, f, line.points)) } }
        // Points at one corner that fall together are one.
        var at: [Int: [Vec3]] = [:]
        for side in sides.sorted(by: { ($0.edge, $0.face) < ($1.edge, $1.face) }) {
            guard let edge = body.edges[side.edge], let a = side.points.first, let b = side.points.last else { continue }
            for (corner, p) in [(edge.start, a), (edge.end, b)] where at[corner]?.contains(where: { ($0 - p).length < samePoint }) != true {
                at[corner, default: []].append(p)
                out.append((.roundPoint(.init(corner: corner, edge: side.edge, face: side.face)), p))
            }
        }
        return out
    }

    /// Where a picked point is drawn; nil for one that is not drawn now, or
    /// any other pick.
    public func place(of pick: ModelerPick) -> Vec3? {
        switch pick {
        case .vertex(let id): body.vertices[id]?.position
        case .roundPoint(let point): soft?.place(of: point, in: body)
        case .face, .edge: nil
        }
    }

    /// The point drawn at `p`.
    func point(at p: Vec3) -> ModelerPick? {
        var best: (pick: ModelerPick, gap: Double)?
        for seen in seenPoints {
            let gap = (seen.at - p).length
            if gap < Self.samePoint, gap < best?.gap ?? .infinity { best = (seen.pick, gap) }
        }
        return best?.pick
    }

    /// The point the ray passes nearest, within `angle` as seen from its
    /// origin, unless a face stands in front of it (with `throughFaces`
    /// nothing does).
    public func point(along ray: ModelerRay, angle: Double = ModelerSession.snapAngle * 1.5,
                      throughFaces: Bool = false) -> ModelerPick? {
        var best: (pick: ModelerPick, score: Double)?
        for (pick, p) in seenPoints {
            let t = (p - ray.origin).dot(ray.direction)
            guard t > 1e-6 else { continue }
            let score = (ray.point(at: t) - p).length / t
            guard score <= angle, score < (best?.score ?? .infinity) else { continue }
            if !throughFaces, isHidden(p, from: ray.origin) { continue }
            best = (pick, score)
        }
        return best?.pick
    }

    /// A face stands between `eye` and `p`.
    public func isHidden(_ p: Vec3, from eye: Vec3) -> Bool {
        let run = p - eye
        let t = run.length
        guard t > 1e-9, let wall = face(along: ModelerRay(origin: eye, direction: run)) else { return false }
        // A flat view's eye stands far off: that is no reason to be vaguer.
        return wall.t < t - min(max(1e-4, t * 1e-3), 0.01)
    }

    /// The points the camera sees in a view of `size`, where they fall on
    /// it: what point mode draws as dots. With `throughFaces` (X-ray,
    /// Wireframe) every point in the view.
    public func visiblePoints(camera: ModelerCamera, in size: CGSize, throughFaces: Bool) -> [(pick: ModelerPick, at: CGPoint)] {
        var out: [(pick: ModelerPick, at: CGPoint)] = []
        for (pick, p) in seenPoints {
            guard let at = camera.project(p, in: size),
                  at.x >= -4, at.y >= -4, at.x <= size.width + 4, at.y <= size.height + 4 else { continue }
            if !throughFaces {
                let ray = camera.ray(at: at, in: size)
                if isHidden(p, from: ray.origin) { continue }
            }
            out.append((pick, at))
        }
        return out
    }

    // MARK: Loops

    /// The line drawn as `part`.
    private func line(_ part: ModelerSoftPart) -> ModelerSoftLine? { lineIndex[part].map { seenLines[$0] } }

    /// The end of a sharp edge or a round's side nearest the corner `v`.
    private func end(_ line: ModelerSoftLine, at v: Int) -> Vec3? {
        guard let id = line.part.edge, let edge = body.edges[id] else { return nil }
        return edge.start == v ? line.points.first : line.points.last
    }

    /// The end curves at the corners `at` that lead from `a` to `b`, fewest
    /// first; none when the two are one point, or nothing leads there.
    private func bridge(_ at: Set<Int>, from a: Vec3, to b: Vec3, without: Set<ModelerSoftPart> = []) -> [ModelerSoftPart] {
        func same(_ p: Vec3, _ q: Vec3) -> Bool { (p - q).length < Self.samePoint }
        guard !same(a, b) else { return [] }
        let curves = seenLines.compactMap { line -> (part: ModelerSoftPart, a: Vec3, b: Vec3)? in
            guard let v = line.part.corner, at.contains(v), !without.contains(line.part), let ends = line.ends else { return nil }
            return (line.part, ends.0, ends.1)
        }
        var reached: [(at: Vec3, by: [ModelerSoftPart])] = [(a, [])]
        var next = 0
        while next < reached.count {
            let here = reached[next]
            next += 1
            for curve in curves where !here.by.contains(curve.part) {
                guard let far = same(curve.a, here.at) ? curve.b : same(curve.b, here.at) ? curve.a : nil,
                      !reached.contains(where: { same($0.at, far) }) else { continue }
                let by = here.by + [curve.part]
                if same(far, b) { return by }
                reached.append((far, by))
            }
        }
        return []
    }

    /// Lines in order round a loop (closed or not), with the curves between
    /// them. `corners` are the body's corners between each line and the next.
    private func joined(_ lines: [ModelerSoftLine], corners: [Set<Int>], closed: Bool) -> [ModelerSoftPart] {
        func lies(_ p: Vec3, on line: ModelerSoftLine) -> Bool {
            zip(line.points, line.points.dropFirst()).contains { ModelerBody.distance(from: p, toSegment: $0, $1) < Self.samePoint }
        }
        var out: [ModelerSoftPart] = []
        for (i, line) in lines.enumerated() {
            out.append(line.part)
            guard closed || i + 1 < lines.count else { break }
            let next = lines[(i + 1) % lines.count]
            let between = corners[i]
            // The ends that face each other across the corner.
            guard let v = between.first(where: { body.touches(line.part.edge, $0) }), let a = end(line, at: v),
                  let w = between.first(where: { body.touches(next.part.edge, $0) }), let b = end(next, at: w) else { continue }
            // An edge between faces cut back by different amounts runs on to
            // the nearer cut, past where the next line begins.
            if lies(a, on: next) || lies(b, on: line) { continue }
            // Two rounds that run on into each other do so past the curves
            // they are cut across at, when there is a way past.
            var cuts: Set<ModelerSoftPart> = []
            if case .side(let e, _) = line.part, case .side(let f, _) = next.part {
                cuts = Set(between.flatMap { [.end(edge: e, vertex: $0), .end(edge: f, vertex: $0)] })
            }
            let past = bridge(between, from: a, to: b, without: cuts)
            out += past.isEmpty ? bridge(between, from: a, to: b) : past
        }
        return out
    }

    /// The lines `face` is outlined with, loop by loop, its outer first: its
    /// edges, the sides of the rounds beside it, and the curves the rounds
    /// ending on it leave.
    public func seenOutline(of face: Int) -> [[ModelerSoftPart]] { outline(of: face) { _ in face } }

    /// The far edge of the band of rounds round `face`, loop by loop: where
    /// each round meets the face on its other side, and the curves between.
    private func bandEdge(round face: Int) -> [[ModelerSoftPart]] {
        outline(of: face) { edge in ModelerPicking.faces(of: edge, in: body).first { $0 != face } ?? face }
    }

    /// The lines along `face`'s loops, a round's on the side `side` says.
    private func outline(of face: Int, side: (Int) -> Int) -> [[ModelerSoftPart]] {
        (body.faces[face]?.loops ?? []).map { loop in
            var lines: [ModelerSoftLine] = [], corners: [Set<Int>] = [], before: Set<Int> = []
            for c in loop {
                let from = body.start(of: c), to = body.start(of: c.reversed)
                guard let line = line(.side(edge: c.edge, face: side(c.edge))) ?? line(.edge(c.edge)) else {
                    // Its rounds took all of it: what is either side meets here.
                    if corners.isEmpty { before.formUnion([from, to]) } else { corners[corners.count - 1].formUnion([from, to]) }
                    continue
                }
                lines.append(line)
                corners.append([to])
            }
            if !before.isEmpty, !corners.isEmpty { corners[corners.count - 1].formUnion(before) }
            return joined(lines, corners: corners, closed: true)
        }
    }

    /// The faces a line is part of the outline of.
    private func faces(outlinedBy part: ModelerSoftPart) -> [Int] {
        switch part {
        case .edge(let e): return ModelerPicking.faces(of: e, in: body).sorted()
        case .side(_, let f): return [f]
        case .end(_, let v), .rim(_, let v):
            return body.faces.keys.sorted().filter { id in
                ModelerPicking.vertices(of: id, in: body).contains(v) && seenOutline(of: id).contains { $0.contains(part) }
            }
        case .round, .corner: return []
        }
    }

    /// The loop through a curve that lies between rounds and outlines no flat
    /// face. The curve a round ends on where the two beside it run on round it
    /// is part of their band's far edge; any other is part of the outline of
    /// the patch at its corner, or of the round it ends.
    private func curveLoop(_ part: ModelerSoftPart) -> [ModelerSoftPart]? {
        guard let v = part.corner, let edge = part.edge, let ends = line(part)?.ends else { return nil }
        let beside = ModelerPicking.faces(of: edge, in: body)
        for id in body.faces.keys.sorted() where !beside.contains(id) && ModelerPicking.vertices(of: id, in: body).contains(v) {
            if let ring = bandEdge(round: id).first(where: { $0.contains(part) }) { return ring }
        }
        let patch = bridge([v], from: ends.0, to: ends.1, without: [part])
        if !patch.isEmpty { return [part] + patch }
        return roundLines[edge].flatMap { $0.contains(part) && $0.count > 1 ? $0 : nil }
    }

    /// The loop a drawn line runs in, as `ModelerPicking.loop` finds it on a
    /// sharp body: straight on across corners where four edges meet, else
    /// round the face `near` it. Where it comes to a round it runs along the
    /// round's curve.
    public func seenLoop(from part: ModelerSoftPart, near face: Int?) -> [ModelerSoftPart] {
        if let edge = part.edge, let first = line(part), !part.isEnd,
           let walk = ModelerPicking.straightOn(from: edge, in: body) {
            var lines: [ModelerSoftLine] = [], corners: [Set<Int>] = []
            // From the edge picked, forward and back, each next line the one
            // nearest the end it carries on from.
            func following(_ id: Int, _ from: ModelerSoftLine, _ v: Int) -> ModelerSoftLine? {
                guard let at = end(from, at: v) else { return nil }
                return seenLines.filter { $0.part.edge == id && !$0.part.isEnd }.min { a, b in
                    (end(a, at: v).map { ($0 - at).length } ?? .infinity) < (end(b, at: v).map { ($0 - at).length } ?? .infinity)
                }
            }
            guard let at = walk.edges.firstIndex(of: edge) else { return [part] }
            lines = [first]
            for i in walk.edges.indices.dropFirst(at + 1) {
                guard let last = lines.last, let line = following(walk.edges[i], last, walk.corners[i - 1]) else { break }
                lines.append(line)
                corners.append([walk.corners[i - 1]])
            }
            for i in stride(from: at - 1, through: 0, by: -1) {
                guard let next = lines.first, let line = following(walk.edges[i], next, walk.corners[i]) else { break }
                lines.insert(line, at: 0)
                corners.insert([walk.corners[i]], at: 0)
            }
            let closed = walk.closed && lines.count == walk.edges.count
            if closed, let last = walk.corners.last { corners.append([last]) }
            return joined(lines, corners: corners, closed: closed)
        }
        let round = faces(outlinedBy: part)
        guard let id = face.flatMap({ round.contains($0) ? $0 : nil }) ?? round.first,
              let ring = seenOutline(of: id).first(where: { $0.contains(part) }) else { return curveLoop(part) ?? [part] }
        return ring
    }

    // MARK: Kinds

    /// The picks one by one, each line of a round on its own; a round picked
    /// with no word of how is its surface.
    func seen(_ picks: [ModelerPick], parts: ModelerPicking.Parts) -> [ModelerSeen] {
        picks.flatMap { pick -> [ModelerSeen] in
            if let its = parts[pick], !its.isEmpty {
                return its.compactMap { lineIndex[$0] }.sorted().map { ModelerSeen(pick, seenLines[$0].part) }
                    + its.filter { if case .round = $0 { true } else { false } }.map { ModelerSeen(pick, $0) }
                    + its.compactMap { if case .corner(let v) = $0 { v } else { nil } }.sorted().map { ModelerSeen(pick, .corner(vertex: $0)) }
            }
            if case .edge(let id) = pick, roundLines[id] != nil { return [ModelerSeen(pick, .round(edge: id))] }
            return [ModelerSeen(pick)]
        }
    }

    /// The lines one thing picked is drawn with.
    private func lines(of one: ModelerSeen) -> [ModelerSoftPart] {
        switch (one.pick, one.part) {
        case (.face(let id), _): seenOutline(of: id).flatMap { $0 }
        case (.edge(let id), .round?): roundLines[id] ?? []
        case (.edge(let id), .corner(let v)?): [.end(edge: id, vertex: v)]
        case (.edge, let part?): [part]
        case (.edge(let id), nil): [.edge(id)]
        case (.vertex, _), (.roundPoint, _): []
        }
    }

    /// `ModelerPicking.convert` on what is drawn.
    func convert(_ picked: [ModelerSeen], to kind: ModelerPickKind) -> [ModelerSeen] {
        var out: [ModelerSeen] = [], have: Set<ModelerSeen> = []
        func add(_ one: ModelerSeen) { if have.insert(one).inserted { out.append(one) } }
        func ends(_ part: ModelerSoftPart) -> [ModelerPick] {
            guard let ends = line(part)?.ends else { return [] }
            return [ends.0, ends.1].compactMap(point(at:))
        }
        let points = Set(picked.map(\.pick).filter { $0.kind == .vertex })
        let lined = Set(picked.filter { $0.pick.kind == .edge && !$0.isRoundSurface }.flatMap(lines(of:)))
        func within(_ parts: [ModelerSoftPart]) -> Bool {
            guard !parts.isEmpty else { return false }
            return Set(parts).isSubset(of: lined) || (!points.isEmpty && Set(parts.flatMap(ends)).isSubset(of: points))
        }
        switch kind {
        case .vertex:
            for one in picked {
                if one.pick.kind == .vertex { add(one) }
                for part in lines(of: one) { ends(part).forEach { add(ModelerSeen($0)) } }
            }
        case .edge:
            for one in picked { lines(of: one).compactMap(ModelerSeen.init(line:)).forEach(add) }
            guard !points.isEmpty else { break }
            for part in seenLines.map(\.part) where within([part]) { ModelerSeen(line: part).map(add) }
        case .face:
            for one in picked where one.pick.kind == .face || one.isRoundSurface { add(one) }
            for id in body.faces.keys.sorted() where within(seenOutline(of: id).flatMap { $0 }) { add(ModelerSeen(.face(id))) }
            for id in roundLines.keys.sorted() where within(roundLines[id] ?? []) { add(ModelerSeen(.edge(id), .round(edge: id))) }
        }
        return out
    }

    /// Everything drawn of the solid holding `edges` and `faces`, as `kind`.
    func everything(vertices: [Int], edges: [Int], faces: [Int], as kind: ModelerPickKind?) -> [ModelerSeen] {
        let corners = Set(vertices), edges = Set(edges)
        guard kind != .vertex else {
            return seenPoints.map(\.pick).filter { pick in
                switch pick {
                case .vertex(let v): corners.contains(v)
                case .roundPoint(let p): corners.contains(p.corner)
                default: false
                }
            }.map { ModelerSeen($0) }
        }
        var out: [ModelerSeen] = []
        if kind != .edge {
            out += faces.map { ModelerSeen(.face($0)) }
            out += (soft?.surfacesSeen ?? []).flatMap(surface).filter { one in
                if case .edge(let id) = one.pick { edges.contains(id) } else { false }
            }
        }
        if kind != .face {
            out += seenLines.map(\.part).filter { $0.edge.map(edges.contains) == true }.compactMap(ModelerSeen.init(line:))
        }
        return out
    }

    /// A round's surface, or a patch, as it is picked: the patch is every
    /// round meeting there, or the ones that run on round it.
    func surface(_ part: ModelerSoftPart) -> [ModelerSeen] {
        guard case .corner(let v) = part else { return part.edge.map { [ModelerSeen(.edge($0), part)] } ?? [] }
        if let its = soft?.turns[v] { return its.sorted().map { ModelerSeen(.edge($0), part) } }
        let rounds = seenLines.compactMap { line -> Int? in
            if case .end(let e, v) = line.part { return e }
            return nil
        }
        return Set(rounds).sorted().map { ModelerSeen(.edge($0), part) }
    }

    /// The rounds and patches picked: each picked itself, and the patch
    /// between two picked rounds that meet at it, so rounds that run on round
    /// a corner light as one band.
    func surfacesLit(_ picks: [ModelerPick], parts: ModelerPicking.Parts) -> Set<ModelerSoftPart> {
        var out = Set(seen(picks, parts: parts).filter(\.isRoundSurface).compactMap(\.part))
        guard let soft else { return out }
        let rounds = Set(out.compactMap { if case .round(let e) = $0 { e } else { nil } })
        guard !rounds.isEmpty else { return out }
        for part in soft.surfacesSeen {
            guard case .corner(let v) = part else { continue }
            let here = rounds.count { body.touches($0, v) }
            if here > 1 || soft.turns[v]?.isSubset(of: rounds) == true { out.insert(part) }
        }
        return out
    }

    // MARK: A box

    /// `ModelerPicking.box` on what is drawn.
    func box(_ rect: CGRect, _ how: ModelerBoxPick, mode: ModelerPickKind?, camera: ModelerCamera, size: CGSize) -> [ModelerSeen] {
        let rect = rect.standardized
        let projector = ModelerPicking.BoxProjector(camera: camera, size: size)
        if mode == .vertex {
            return seenPoints.filter { projector.project($0.at).map(rect.contains) == true }.map { ModelerSeen($0.pick) }
        }
        var taken: Set<ModelerSoftPart> = []
        for line in seenLines {
            let run = line.points.map(projector.project)
            if how == .window ? ModelerPicking.wholly(run, in: rect) : ModelerPicking.touches(run, rect) { taken.insert(line.part) }
        }
        var out: [ModelerSeen] = []
        if mode != .edge {
            let middle = CGPoint(x: rect.midX, y: rect.midY)
            for id in body.faces.keys.sorted() {
                guard let outline = seenOutline(of: id).first, !outline.isEmpty else { continue }
                let picked: Bool
                if how == .window {
                    picked = outline.allSatisfy(taken.contains)
                } else {
                    picked = outline.contains(where: taken.contains) || ModelerPicking.contains(
                        (soft?.faceOutlines[id]?.first ?? body.outline(of: id, detail: .coarse) ?? []).compactMap(projector.project), middle)
                }
                if picked { out.append(ModelerSeen(.face(id))) }
            }
            // A round or a patch by the triangles it is drawn with.
            var drawn: [ModelerSoftPart: [[CGPoint?]]] = [:]
            for t in triangles {
                guard let part: ModelerSoftPart = t.edge.map({ .round(edge: $0) }) ?? t.corner.map({ .corner(vertex: $0) }) else { continue }
                drawn[part, default: []].append([t.a, t.b, t.c, t.a].map(projector.project))
            }
            for part in soft?.surfacesSeen ?? [] {
                let its = drawn[part] ?? []
                let picked = how == .window ? !its.isEmpty && its.allSatisfy { ModelerPicking.wholly($0, in: rect) }
                    : its.contains { ModelerPicking.touches($0, rect) || ModelerPicking.contains($0.compactMap(\.self), middle) }
                if picked { out += surface(part) }
            }
        }
        if mode != .face { out += seenLines.map(\.part).filter(taken.contains).compactMap(ModelerSeen.init(line:)) }
        return out
    }
}

extension ModelerSoftPart {
    /// A curve at a corner: one a round ends on, or runs on along.
    var isEnd: Bool { corner != nil }

    /// The name a round's strip or a corner piece is drawn by.
    var surfaceName: String? {
        switch self {
        case .round(let e): "Round\(e)"
        case .corner(let v): "Corner\(v)"
        default: nil
        }
    }

    /// The corner such a curve is at.
    var corner: Int? {
        switch self {
        case .end(_, let v), .rim(_, let v): v
        default: nil
        }
    }
}

extension ModelerBody {
    /// Whether `edge` starts or ends at the corner `v`.
    func touches(_ edge: Int?, _ v: Int) -> Bool {
        edge.flatMap { edges[$0] }.map { $0.start == v || $0.end == v } ?? false
    }
}

// MARK: - Working on the pick

extension ModelerSession {
    /// The picks a tool or a command works on: all of them, but a round picked
    /// only by the curve it ends on, along with something else, is there to
    /// close a loop. Rounding, moving or deleting the loop leaves that round
    /// as it is.
    public var worked: [ModelerPick] {
        let along = Set(picks.filter { pick in
            guard let parts = pickedParts[pick], !parts.isEmpty else { return false }
            return parts.allSatisfy(\.isEnd)
        })
        return along.isEmpty || along.count == picks.count ? picks : picks.filter { !along.contains($0) }
    }

    /// The surfaces picked, by the names they are drawn by: faces, rounds and
    /// the patches where rounds meet.
    public var litSurfaces: Set<String> {
        let shown = preview ?? body
        var out = shown.surfaces(ofFaces: Set(picks.compactMap { if case .face(let id) = $0 { id } else { nil } }))
        out.formUnion(picker.surfacesLit(picks, parts: pickedParts).compactMap(\.surfaceName))
        return out
    }

    /// The surfaces Make Sharp asked to have picked too, by the same names:
    /// tinted red just as the picked ones are tinted blue.
    public var askedSurfaces: Set<String> { Set(askedPieces.compactMap(\.surfaceName)) }

    /// `found` changing what is picked.
    mutating func take(_ found: [ModelerSeen], _ change: ModelerPickChange) {
        let now = ModelerPicking.apply(found, to: picks, parts: pickedParts, change)
        picks = now.picks
        pickedParts = now.parts
    }

    /// The picks and their pieces on the body as it is drawn now, after an
    /// edit: a round's point goes by its name there, or is the corner again
    /// once the round is sharp; a line that is gone takes its place in a loop
    /// with it, and alone leaves the round picked.
    mutating func settlePicks() {
        var kept: [ModelerPick] = [], parts: ModelerPicking.Parts = [:]
        let drawn = Set(picker.seenLines.map(\.part)).union(picker.soft?.surfacesSeen ?? [])
        // A corner piece picked along with an edge is not that edge's
        // neighbour once it is gone.
        func isCorner(_ part: ModelerSoftPart) -> Bool { if case .corner = part { true } else { part.isEnd } }
        let besideMore = picks.contains { pickedParts[$0]?.allSatisfy(isCorner) != true }
        for pick in picks {
            var now: ModelerPick? = pick
            switch pick {
            case .roundPoint(let point):
                now = picker.place(of: pick).flatMap(picker.point(at:))
                    ?? (body.vertices[point.corner] != nil && !picker.hiddenVertices.contains(point.corner) ? .vertex(point.corner) : nil)
            case .vertex(let id):
                if picker.hiddenVertices.contains(id) { now = nil }
            case .edge(let id):
                guard let its = pickedParts[pick] else { break }
                let left = its.intersection(drawn)
                if !left.isEmpty {
                    parts[pick] = left
                } else if its.allSatisfy(\.isEnd) ? picks.count > 1 : besideMore && its.allSatisfy(isCorner) {
                    now = nil
                }
                _ = id
            case .face: break
            }
            if let now, !kept.contains(now) { kept.append(now) }
        }
        // The curve that closed a loop past a rounded corner has done its
        // job once the loop is round itself and its patch closes it.
        let whole = Set(kept.compactMap { pick -> Int? in
            guard case .edge(let id) = pick, body.softening(of: id) != nil, parts[pick] == nil else { return nil }
            return id
        })
        kept.removeAll { pick in
            guard case .edge = pick, let its = parts[pick], !its.isEmpty, its.allSatisfy({ part in
                part.corner.map { v in whole.count { body.touches($0, v) } > 1 } ?? false
            }) else { return false }
            parts[pick] = nil
            return true
        }
        if kept != picks { picks = kept }
        if parts != pickedParts { pickedParts = parts }
    }
}
