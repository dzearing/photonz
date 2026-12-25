import Foundation

// MARK: - The line lands on what you can see
//
// The Line tool draws on a plane, but what it lands on is not tied to it:
// any corner, edge middle, centre or edge visibly under the pointer is where
// the next point goes, on the first click and on every segment after it, as
// in SketchUp (the user, 2026-12-17: "i can't snap to the vertex here.
// Usually i can, so something is broken"). Before this, only points lying in
// the plane the first click touched were offered, and a click on a block's
// bottom corner touched the wall or the ground by a hair: on the wall the
// next corner snapped, on the ground it never could.
//
// Three rules:
//
// 1. A point is found by the pointer's ray, not in the plane: the nearest
//    kind within the snap angle that no face hides.
// 2. With nothing to land on, the line is drawn on the face under the
//    pointer when the last point lies on that face, else on the plane it
//    began on.
// 3. A landed segment lies on the plane that makes the most of it: one it
//    closes or divides a face on, else the one being drawn on, else a face's,
//    else one standing through it.

extension ModelerPicker {

    /// How many points of one kind are checked for a wall in front of them.
    private static let mostLooks = 6

    /// What the ray passes within `angle` of that can be seen: a corner, else
    /// a middle, a division, a centre, else the nearest point on an edge.
    /// `skip` is the point being drawn from; with `throughFaces` nothing
    /// hides anything; `walls` are the other bodies that can stand in front.
    func seenSnap(along ray: ModelerRay, angle: Double = ModelerSession.snapAngle, extra: [Vec3] = [],
                  skip: Vec3? = nil, throughFaces: Bool = false,
                  walls: [ModelerPicker] = []) -> (found: ModelerInference, gap: Double)? {
        func gap(_ p: Vec3) -> Double {
            let w = p - ray.origin
            let t = w.dot(ray.direction)
            return t > 1e-6 ? (w - ray.direction * t).length / t : .infinity
        }
        func seen(_ p: Vec3) -> Bool {
            if let skip, (p - skip).length < 1e-9 { return false }
            return throughFaces || !(isHidden(p, from: ray.origin) || walls.contains { $0.isHidden(p, from: ray.origin) })
        }
        var near: [(snap: SnapPoint, gap: Double)] = []
        for snap in extra.map({ SnapPoint(point: $0, kind: .endpoint) }) + snapPoints(on: nil) {
            let g = gap(snap.point)
            if g <= angle { near.append((snap, g)) }
        }
        for kind in [ModelerInference.Kind.endpoint, .midpoint, .division, .center] {
            // Each look for a wall in front walks the whole model, so a dense
            // one seen from far off is asked only about the nearest few.
            let these = near.filter { $0.snap.kind == kind }.sorted { $0.gap < $1.gap }.prefix(Self.mostLooks)
            if let hit = these.first(where: { seen($0.snap.point) }) {
                return (ModelerInference(point: hit.snap.point, kind: kind, edge: hit.snap.edge), hit.gap)
            }
        }
        guard let hit = line(along: ray, angle: angle, throughFaces: throughFaces) else { return nil }
        var p = hit.point
        // On a round edge, on its true circle.
        if case .edge(let id) = hit.line.part, case .arc(let c, let axis, let r)? = body.edges[id]?.curve {
            let flat = (p - c) - axis * (p - c).dot(axis)
            if flat.length > 0 { p = c + flat.normalized * r }
        }
        guard seen(p) else { return nil }
        return (ModelerInference(point: p, kind: .onEdge), gap(p))
    }
}

extension ModelerInference.Kind {
    /// Which kind of point wins when several are under the pointer, lowest
    /// first (`ModelerPicker.infer`'s order); nil for no point at all.
    var snapRank: Int? {
        switch self {
        case .endpoint: 0
        case .guideCrossing: 1
        case .guideEdge: 2
        case .midpoint: 3
        case .division: 4
        case .guidePoint: 5
        case .center: 6
        case .onEdge: 7
        case .onGuide: 8
        case .onFace, .grid: nil
        }
    }

    var isGuide: Bool { [.guideCrossing, .guideEdge, .guidePoint, .onGuide].contains(self) }
}

/// The plane a line is drawn on: the face it lies on, when one, and whether
/// it is another part's (`ModelerSession.airPlane`).
struct ModelerLineBase: Sendable {
    var face: Int?
    var plane: ModelerPlane
    var air: ModelerPlane?
}

extension ModelerSession {

    /// What the Line tool's pointer lands on that is visibly under it, on
    /// any plane: the body's, or another part's when that is the better one.
    func seenSnap(_ ray: ModelerRay, from: Vec3? = nil, extra: [Vec3] = []) -> ModelerInference? {
        let own = picker.seenSnap(along: ray, extra: extra, skip: from, throughFaces: seesThrough,
                                  walls: surroundings.map { [$0] } ?? [])
        var other = surroundings?.seenSnap(along: ray, skip: from, throughFaces: seesThrough, walls: [picker])
        // Another part's edges have another body's numbers.
        other?.found.edge = nil
        let best = [own, other].compactMap { $0 }.min {
            ($0.found.kind.snapRank ?? 9, $0.gap) < ($1.found.kind.snapRank ?? 9, $1.gap)
        }
        return best.map { ModelerPicker.withAxis($0.found, from: from) }
    }

    /// The better of what is seen under the pointer and what the plane
    /// offers: what is seen, unless a guide of a nearer kind is there.
    static func better(_ seen: ModelerInference?, _ flat: ModelerInference?) -> ModelerInference? {
        guard let seen else { return flat }
        guard let flat, flat.kind.isGuide, let f = flat.kind.snapRank, let s = seen.kind.snapRank, f < s else { return seen }
        return flat
    }

    /// Where the Line tool's first point would land.
    func lineStart(_ ray: ModelerRay) -> ModelerInference? {
        let flat = hover.flatMap { hit in
            hit.plane.map { infer(ray, on: $0, near: hit.point, onFace: hit.face != nil, onlyDirections: true) }
        }
        return Self.better(seenSnap(ray), flat)
    }

    /// The Line tool's first click: the point is where it lands, and the
    /// plane is the one under the pointer when the point lies in it.
    mutating func startLine(_ ray: ModelerRay) {
        guard let found = lineStart(ray) else { return }
        inference = found
        let base: ModelerLineBase
        if let hit = hover, let plane = hit.plane, Self.lies(found.point, in: plane) {
            base = ModelerLineBase(face: hit.face, plane: plane, air: hoverOnSurroundings ? plane : nil)
        } else {
            base = resting(at: found.point, toward: ray.origin)
        }
        lineBase = base
        airPlane = base.air
        draft = .line(face: base.face, plane: base.plane, points: [found.point], to: found.point)
    }

    /// The pointer moved with a line under way.
    mutating func followLine(_ ray: ModelerRay) {
        guard case .line(var face, var plane, let points, _)? = draft, let last = points.last else { return }
        // Drawn on the face under the pointer when it starts from that face;
        // a held direction keeps the plane it was held on.
        if lock == nil, points.count == 1, let base = lineBase {
            var now = base
            if let hit = hover, let over = hit.plane, hit.face != nil || hoverOnSurroundings, Self.lies(last, in: over) {
                now = ModelerLineBase(face: hit.face, plane: over, air: hit.face == nil ? over : nil)
            }
            (face, plane, airPlane) = (now.face, now.plane, now.air)
        }
        let extra = points.count >= 3 ? [points[0]] : []
        let flat = (ray.hit(plane) ?? ray.hit(plane.flipped)).map { t in
            // A held direction still stops level with the points it meets.
            infer(ray, on: plane, near: plane.project(ray.point(at: t)), from: last, extra: lock == nil ? [] : extra,
                  onFace: face != nil, onlyDirections: lock == nil)
        }
        let seen = lock == nil ? seenSnap(ray, from: last, extra: extra) : nil
        guard let found = Self.better(seen, flat) else { return }
        inference = found
        draft = .line(face: face, plane: plane, points: points, to: found.point)
    }

    static func lies(_ p: Vec3, in plane: ModelerPlane) -> Bool { abs(plane.distance(to: p)) < 1e-6 }

    /// Where a line goes on from `p` when the pointer's own plane does not
    /// hold it: the face there that looks most toward `eye`, else level.
    private func resting(at p: Vec3, toward eye: Vec3) -> ModelerLineBase {
        let look = (eye - p).normalized
        let faces = facePlanes(through: [p]).filter { $0.plane.normal.dot(look) > 0.05 }
        if let best = faces.max(by: { $0.plane.normal.dot(look) < $1.plane.normal.dot(look) }) {
            return ModelerLineBase(face: best.face, plane: best.plane)
        }
        return Self.level(at: p)
    }

    /// The level through `p`: the ground itself at its height.
    private static func level(at p: Vec3) -> ModelerLineBase {
        if abs(p.y) < 1e-9 { return ModelerLineBase(plane: .ground) }
        return ModelerLineBase(plane: ModelerPlane(origin: p, normal: Vec3(0, 1, 0), u: Vec3(1, 0, 0)))
    }

    /// The flat faces whose outline or a hole's passes through every one of
    /// `points`; by number.
    private func facePlanes(through points: [Vec3]) -> [(face: Int, plane: ModelerPlane)] {
        body.faces.keys.sorted().compactMap { id in
            guard let plane = picker.plane(of: id), points.allSatisfy({ Self.lies($0, in: plane) }) else { return nil }
            let runs = picker.soft?.faceOutlines[id] ?? body.faces[id]?.loops.map { body.polygon(of: $0, detail: .coarse) } ?? []
            // On the face, not only in its plane.
            let touches = points.allSatisfy { p in
                runs.contains { run in
                    run.indices.contains(where: { i in
                        let a = run[i], b = run[(i + 1) % run.count], ab = b - a
                        let len2 = ab.dot(ab)
                        let u = len2 > 0 ? max(0, min(1, (p - a).dot(ab) / len2)) : 0
                        return (a + ab * u - p).length < 1e-6
                    })
                }
            }
            return touches ? (id, plane) : nil
        }
    }

    /// The planes the segment `a`-`b` could be drawn on, best first: the one
    /// being drawn on, those of faces, those it spans with an edge at either
    /// end, and one standing through it.
    private func planes(through a: Vec3, _ b: Vec3, drawn: ModelerPlane) -> [ModelerPlane] {
        var out: [ModelerPlane] = []
        func add(_ p: ModelerPlane) {
            guard Self.lies(a, in: p), Self.lies(b, in: p), !out.contains(where: { $0.coincidence(with: p) != nil }) else { return }
            out.append(p)
        }
        add(drawn)
        for id in body.faces.keys.sorted() { if let p = picker.plane(of: id) { add(p) } }
        let along = (b - a).normalized
        func spanned(by other: Vec3) -> ModelerPlane? {
            let n = along.cross(other)
            guard n.length > 1e-6 else { return nil }
            // A face closed there looks at whoever drew it.
            let unit = n.normalized
            return ModelerPlane(origin: a, normal: unit.dot(camera.eye - a) < 0 ? -unit : unit, u: along)
        }
        var spans = 0
        for id in body.edges.keys.sorted() where spans < Self.mostSpans {
            guard let e = body.edges[id], case .line = e.curve else { continue }
            let p = body.position(e.start), q = body.position(e.end)
            guard [p, q].contains(where: { ($0 - a).length < 1e-6 || ($0 - b).length < 1e-6 }),
                  let plane = spanned(by: (q - p).normalized) else { continue }
            let before = out.count
            add(plane)
            spans += out.count - before
        }
        if out.isEmpty, let p = spanned(by: Vec3(0, 1, 0)) ?? spanned(by: camera.right) { add(p) }
        return out
    }

    /// How many planes through other edges a segment is tried on.
    private static let mostSpans = 12

    /// The steps that land the line's segments (one segment, unless a run
    /// begun on another part's plane left it), and whether a face came of
    /// them. Nil when one cannot be drawn.
    func landing(_ points: [Vec3], drawn: ModelerPlane) -> (steps: [ModelerStep], closed: Bool)? {
        var steps: [ModelerStep] = []
        var now = body
        var closed = false
        for (a, b) in zip(points, points.dropFirst()) {
            var plain: (step: ModelerStep, body: ModelerBody)?
            var made: (step: ModelerStep, body: ModelerBody)?
            for plane in planes(through: a, b, drawn: drawn) {
                let step = ModelerStep.lines([a, b], on: plane)
                var trial = now
                guard (try? trial.run([step])) != nil else { continue }
                if Set(trial.faces.keys) != Set(now.faces.keys) {
                    made = (step, trial)
                    break
                }
                if plain == nil { plain = (step, trial) }
            }
            guard let landed = made ?? plain else { return nil }
            closed = closed || made != nil
            steps.append(landed.step)
            now = landed.body
        }
        return (steps, closed)
    }

    /// Where the line goes on from after a segment landed without closing
    /// anything: the plane it was drawn on while that holds its end.
    func carryingOn(from p: Vec3, drawn: ModelerPlane, face: Int?) -> ModelerLineBase {
        if Self.lies(p, in: drawn) { return ModelerLineBase(face: face, plane: drawn) }
        return resting(at: p, toward: camera.eye)
    }
}
