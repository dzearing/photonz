import CoreGraphics
import Foundation

// MARK: - The Pen in the modelling view, shapes, and reshaping a sweep
//
// Pen (N): Photonz's own Pen (`PenSession`, the picture's Pen and its
// gesture, not a second one) laid on a plane: the ground, the face clicked,
// or, when the first click lands on a corner (a profile's foot), the level
// plane through that corner, so a path runs along the floor from a
// moulding's corner. A click is a corner point, a press and drag a smooth
// point with handles (Option leaves the two sides untied, as the picture's
// Pen does), a click on the first point closes, Return or a double click
// keeps it open. Points land on corners, axes and the grid as every drawing
// tool's do. What it draws is kept as true cubic Beziers (`ModelerSweepPath`).
//
// A closed path lying flat is a SHAPE: drawn filled, as a face is, and a
// profile Follow Path carries (`ModelerFollowFace.swift`), its curves kept
// as curves. An open one is a path for a profile to follow.
//
// Reshaping a sweep: with Select, the pointer over a sweep shows its path's
// points; a point dragged (or clicked, moved and clicked) moves on the level
// through it (an arrow key holds an axis, Up lifts it), the sweep follows
// live, and it lands as one step. A curve's handles go with its point.

/// Photonz's Pen on a plane in the modelling view: the face it draws on (nil
/// on the ground or in the air), the plane (the pen's x and y are metres
/// along its `u` and `v`), the pen itself, and where the pointer is.
public struct ModelerPenDraft: Hashable, Sendable {
    public var face: Int?
    public var plane: ModelerPlane
    public var pen: PenSession
    public var to: Vec3

    public static func == (a: Self, b: Self) -> Bool {
        a.face == b.face && a.plane == b.plane && a.pen == b.pen && a.to == b.to
    }

    public func hash(into h: inout Hasher) {
        h.combine(face)
        h.combine(plane)
        h.combine(pen.anchors)
        h.combine(to)
    }

    /// A point of the plane as the pen's own.
    func local(_ p: Vec3) -> CGPoint {
        let (a, b) = plane.local(p)
        return CGPoint(x: a, y: b)
    }

    /// A pen point back in the model.
    public func world(_ q: CGPoint) -> Vec3 { plane.point(Double(q.x), Double(q.y)) }

    /// What the pen has drawn as a path in the model: a corner's runs
    /// straight, a smooth point's runs true cubic Beziers.
    public static func path(from content: PathContent, on plane: ModelerPlane) -> ModelerSweepPath? {
        let anchors = content.anchors
        guard anchors.count >= 2 else { return nil }
        func at(_ q: CGPoint) -> Vec3 { plane.point(Double(q.x), Double(q.y)) }
        func plus(_ q: CGPoint, _ h: CGPoint?) -> Vec3 { at(CGPoint(x: q.x + (h?.x ?? 0), y: q.y + (h?.y ?? 0))) }
        let n = anchors.count
        var segs: [ModelerPathSegment] = []
        for i in 0..<(content.isClosed ? n : n - 1) {
            let a = anchors[i], b = anchors[(i + 1) % n]
            if a.handleOut == nil, b.handleIn == nil {
                segs.append(.line(to: at(b.point)))
            } else {
                segs.append(.curve(plus(a.point, a.handleOut), plus(b.point, b.handleIn), to: at(b.point)))
            }
        }
        return ModelerSweepPath(start: at(anchors[0].point), segments: segs, closed: content.isClosed)
    }

    /// The path as it would be with the run to the pointer, as points to draw.
    var outline: [Vec3] {
        guard let content = pen.previewPath, let path = Self.path(from: content, on: plane) else {
            return pen.anchors.map { world($0.point) } + [to]
        }
        let pts = path.joints(detail: .standard).points
        return path.closed && pts.count > 2 ? pts + [pts[0]] : pts
    }
}

/// A point of a sweep's path: the sweep's id and which point, counting the
/// path's start as 0.
public struct ModelerSweepJoint: Hashable, Sendable {
    public var sweep: Int
    public var anchor: Int
    public init(sweep: Int, anchor: Int) {
        self.sweep = sweep
        self.anchor = anchor
    }
}

// MARK: Paths: their points, moving one, lying flat

extension ModelerSweepPath {

    /// The points a person drew: the start and the end of every stretch (a
    /// closed path's end, back on its start, is not counted twice).
    public var anchors: [Vec3] {
        var out = [start]
        var p = start
        for s in segments {
            p = Self.end(of: p, [s]) ?? p
            out.append(p)
        }
        if closed, out.count > 2, let last = out.last,
           (last - start).length <= 1e-9 * max(1, Self.extent(of: start, segments)) {
            out.removeLast()
        }
        return out
    }

    /// The path with point `k` (as `anchors` counts) moved by `d`: the
    /// handles either side of it go with it, an arc keeps passing between
    /// its ends, and a helix starting there moves whole.
    public func moving(anchor k: Int, by d: Vec3) -> ModelerSweepPath {
        var path = self
        func movedEnd(_ s: ModelerPathSegment) -> ModelerPathSegment {
            switch s {
            case .line(let to): .line(to: to + d)
            case .curve(let a, let b, let to): .curve(a, b + d, to: to + d)
            case .arc(let through, let to): .arc(through: through + d * 0.5, to: to + d)
            case .helix: s
            }
        }
        func movedStart(_ s: ModelerPathSegment) -> ModelerPathSegment {
            switch s {
            case .line: s
            case .curve(let a, let b, let to): .curve(a + d, b, to: to)
            case .arc(let through, let to): .arc(through: through + d * 0.5, to: to)
            case .helix(let c, let axis, let turns, let rise, let left):
                .helix(centre: c + d, axis: axis, turns: turns, rise: rise, leftHanded: left)
            }
        }
        let count = anchors.count
        guard k >= 0, k < count else { return self }
        if k == 0 {
            path.start = start + d
            if let first = path.segments.first { path.segments[0] = movedStart(first) }
            // A closed path's last stretch ends back on its start.
            if closed, count < segments.count + 1, let last = path.segments.indices.last {
                path.segments[last] = movedEnd(path.segments[last])
            }
            return path
        }
        path.segments[k - 1] = movedEnd(path.segments[k - 1])
        if k < path.segments.count { path.segments[k] = movedStart(path.segments[k]) }
        return path
    }

    /// The path as a run of points to draw, a closed one ending where it
    /// began.
    public func points(detail: ModelerDetail = .standard) -> [Vec3] {
        let pts = joints(detail: detail).points
        return closed && pts.count > 2 ? pts + [pts[0]] : pts
    }

    /// The plane a closed path lies flat in, looking the way it winds
    /// anticlockwise; nil when it is open, not flat, or encloses nothing.
    public func flatPlane() -> ModelerPlane? {
        guard closed else { return nil }
        let pts = joints(detail: .standard).points
        guard pts.count >= 3 else { return nil }
        var n = Vec3.zero
        for i in pts.indices {
            let a = pts[i], b = pts[(i + 1) % pts.count]
            n = n + Vec3((a.y - b.y) * (a.z + b.z), (a.z - b.z) * (a.x + b.x), (a.x - b.x) * (a.y + b.y))
        }
        let size = max(Self.extent(of: start, segments), 1e-9)
        guard n.length > 1e-9 * size * size else { return nil }
        let normal = n.normalized
        for p in pts where abs((p - start).dot(normal)) > 1e-7 * max(1, size) { return nil }
        return ModelerPlane(origin: start, normal: normal)
    }
}

extension ModelerProfile {
    /// Every point of the profile passed through `f` (handles and arc
    /// middles too).
    func mapped(_ f: (ModelerXY) -> ModelerXY) -> ModelerProfile {
        func loop(_ l: ModelerProfileLoop) -> ModelerProfileLoop {
            ModelerProfileLoop(start: f(l.start), segments: l.segments.map {
                switch $0 {
                case .line(let to): .line(to: f(to))
                case .curve(let a, let b, let to): .curve(f(a), f(b), to: f(to))
                case .arc(let through, let to): .arc(through: f(through), to: f(to))
                }
            })
        }
        return ModelerProfile(outline: loop(outline), holes: holes.map(loop))
    }
}

// MARK: Shapes and sweeps in the body

extension ModelerBody {

    /// Whether drawn path `id` is a shape: closed and lying flat, so it is a
    /// face Follow Path can carry.
    public func isShape(_ id: Int) -> Bool { paths?[id]?.flatPlane() != nil }

    /// The points of every path drawn on its own, to snap to.
    public var pathAnchors: [Vec3] {
        (paths ?? [:]).keys.sorted().flatMap { paths?[$0]?.anchors ?? [] }
    }

    /// A shape as triangles to draw, looking up (or toward +z when it stands
    /// edge on to up), with the way it looks.
    func shapeTriangles(_ id: Int, detail: ModelerDetail) -> (normal: Vec3, triangles: [(Vec3, Vec3, Vec3)])? {
        guard let path = paths?[id], let plane = path.flatPlane() else { return nil }
        let pts = path.joints(detail: detail).points
        let flat = pts.map(plane.local)
        var tris = ModelerTriangulate.triangulate(outer: flat).map { (pts[$0.0], pts[$0.1], pts[$0.2]) }
        let n = plane.normal
        let faceUp = abs(n.y) > 1e-6 ? n.y > 0 : (abs(n.z) > 1e-6 ? n.z > 0 : n.x > 0)
        // Wound anticlockwise seen from the side it looks to.
        tris = tris.map { t in
            let wound = (t.1 - t.0).cross(t.2 - t.0).dot(n) >= 0 ? t : (t.0, t.2, t.1)
            return faceUp ? wound : (wound.0, wound.2, wound.1)
        }
        return (faceUp ? n : -n, tris)
    }

    /// The step that switches sweep `id` between level hold and turning
    /// with the path, its profile kept where it stands at the start; nil
    /// when there is no such sweep.
    public func switchingHold(of id: Int) -> ModelerStep? {
        guard let sweep = sweeps?[id] else { return nil }
        var changed = sweep
        changed.hold = sweep.hold == .level ? .follow : .level
        // A shape kept as drawn is read on its own axes, which no hold turns.
        if sweep.blend?.startFacing == nil, let old = ModelerSweep.startFrame(of: sweep.path, hold: sweep.hold),
           let new = ModelerSweep.startFrame(of: sweep.path, hold: changed.hold) {
            // Read the profile in the new start frame, so it does not turn.
            changed.profile = sweep.profile.mapped { p in
                let w = old.across * p.x + old.up * p.y
                return ModelerXY(w.dot(new.across), w.dot(new.up))
            }
        }
        // A blend's shapes too, each in the frame where it stands.
        if var blend = changed.blend {
            for k in blend.sections.indices where blend.sections[k].facing == nil {
                let at = blend.sections[k].at
                guard let old = ModelerSweep.frame(of: sweep.path, hold: sweep.hold, at: at),
                      let new = ModelerSweep.frame(of: sweep.path, hold: changed.hold, at: at) else { continue }
                blend.sections[k].profile = blend.sections[k].profile.mapped { p in
                    let w = old.across * p.x + old.up * p.y
                    return ModelerXY(w.dot(new.across), w.dot(new.up))
                }
            }
            changed.blend = blend
        }
        return .followPath(changed, reshape: id)
    }
}

// MARK: Finding shapes, sweeps and their points under the pointer

extension ModelerPicker {

    /// The shape whose inside the ray meets first; nil when none.
    public func shape(along ray: ModelerRay) -> Int? {
        var best: (Int, Double)?
        for id in (body.paths ?? [:]).keys.sorted() {
            guard let path = body.paths?[id], let plane = path.flatPlane() else { continue }
            guard let t = ray.hit(plane) ?? ray.hit(plane.flipped), t < (best?.1 ?? .infinity) else { continue }
            let loop = path.joints(detail: .coarse).points.map(plane.local)
            if ModelerTriangulate.contains(loop, plane.local(ray.point(at: t)), strictly: false) { best = (id, t) }
        }
        return best?.0
    }

    /// The sweep the ray meets first; nil when none.
    public func sweep(along ray: ModelerRay) -> Int? {
        var best: (Int, Double)?
        for (id, m) in body.sweepMeshes(detail: .coarse) {
            for (a, b, c) in m.corners {
                guard let t = Self.hit(ray, a, b, c), t < (best?.1 ?? .infinity) else { continue }
                best = (id, t)
            }
        }
        return best?.0
    }

    /// The handle of a sweep (a point of its path, or a corner of its profile
    /// where it starts, `ModelerSweep.handles`) the ray passes nearest, within `angle`
    /// seen from its origin; nil when none.
    public func sweepJoint(along ray: ModelerRay, angle: Double = ModelerSession.snapAngle * 1.5) -> ModelerSweepJoint? {
        var best: (ModelerSweepJoint, Double)?
        for id in (body.sweeps ?? [:]).keys.sorted() {
            guard let sweep = body.sweeps?[id] else { continue }
            for (k, p) in sweep.handles.enumerated() {
                let w = p - ray.origin
                let t = w.dot(ray.direction)
                guard t > 1e-6 else { continue }
                let score = (w - ray.direction * t).length / (t * ray.direction.length)
                if score <= angle, score < (best?.1 ?? .infinity) { best = (ModelerSweepJoint(sweep: id, anchor: k), score) }
            }
        }
        return best?.0
    }
}

// MARK: The session

extension ModelerSession {

    /// Screen points per metre at `p` in the view being drawn in, for the
    /// pen's screen-sized tolerances.
    func pointsPerMetre(at p: Vec3) -> Double {
        let depth = max((p - camera.eye).dot(camera.forward), 1e-6)
        let half = camera.parallel ? camera.halfHeightAtTarget : camera.halfHeightAtTarget / max(camera.distance, 1e-9) * depth
        return max(viewHeight, 1) / (2 * max(half, 1e-9))
    }

    /// Where the pointer meets the pen's plane, landed on a corner, an axis
    /// or the grid when `snap`; nil when it misses the plane.
    func penPoint(_ ray: ModelerRay, _ d: ModelerPenDraft, snap: Bool) -> (Vec3, ModelerInference?)? {
        guard let t = ray.hit(d.plane) ?? ray.hit(d.plane.flipped) else { return nil }
        let p = d.plane.project(ray.point(at: t))
        guard snap else { return (p, nil) }
        let last = d.pen.anchors.last.map { d.world($0.point) }
        let first = d.pen.anchors.count >= 2 ? d.pen.anchors.first.map { [d.world($0.point)] } ?? [] : []
        let found = infer(ray, on: d.plane, near: p, from: last, extra: first, onFace: d.face != nil)
        return (found.point, found.kind == .grid && found.guide == nil ? nil : found)
    }

    /// The Pen's first press: the plane it draws on (the face or ground
    /// under the pointer, or level through a corner it lands on), then the
    /// press.
    mutating func startPen(_ ray: ModelerRay, hit: ModelerSurfaceHit) {
        guard let under = hit.plane else { return }
        var face = hit.face
        var plane: ModelerPlane
        if let axis = penStandsAcross {
            // Stood across an axis by an arrow key: upright through the
            // corner it starts on, else where the pointer meets what is
            // under it.
            let at = corner(along: ray) ?? infer(ray, on: under, near: hit.point, onFace: hit.face != nil).point
            let n = axis.direction
            face = nil
            plane = ModelerPlane(origin: at, normal: n, u: abs(under.u.dot(n)) < 1e-6 ? under.u : n.anyPerpendicular)
        } else if let corner = corner(along: ray) {
            // From a corner (a profile's foot): level through it.
            let level = abs(under.normal.y) > 0.999 && abs(under.distance(to: corner)) < 1e-6
            face = level ? face : nil
            plane = ModelerPlane(origin: corner, normal: Vec3(0, 1, 0), u: Vec3(1, 0, 0))
        } else {
            let found = infer(ray, on: under, near: hit.point, onFace: hit.face != nil)
            plane = ModelerPlane(origin: found.point, normal: under.normal, u: under.u)
        }
        draft = .pen(ModelerPenDraft(face: face, plane: plane, pen: PenSession(), to: plane.origin))
        pressPen(ray)
    }

    /// A press with the pen under way.
    mutating func pressPen(_ ray: ModelerRay) {
        guard case .pen(var d)? = draft else { return }
        var p = d.to
        if d.pen.anchors.isEmpty {
            inference = nil
        } else if let (q, found) = penPoint(ray, d, snap: true) {
            p = q
            inference = found
        }
        d.pen.press(at: d.local(p), constrained: shiftHeld, breaking: copyFace, zoom: CGFloat(pointsPerMetre(at: p)))
        d.to = p
        draft = .pen(d)
    }

    /// The pointer moved with the pen under way: a handle pulled out while
    /// the button is down, else where the next point would go.
    mutating func followPen(_ ray: ModelerRay) {
        guard case .pen(var d)? = draft else { return }
        if d.pen.isPressing {
            // A handle only once the pointer has really moved on screen: the
            // press landed on a snapped point, so the raw pointer a click
            // comes up on is a little off it, and that is not a drag.
            guard dragged, let (p, _) = penPoint(ray, d, snap: false) else { return }
            d.pen.drag(to: d.local(p), constrained: shiftHeld, zoom: CGFloat(pointsPerMetre(at: p)))
            inference = nil
        } else {
            guard let (p, found) = penPoint(ray, d, snap: true) else { return }
            d.pen.pointer = d.local(p)
            d.pen.zoom = CGFloat(pointsPerMetre(at: p))
            d.to = p
            inference = found
        }
        draft = .pen(d)
    }

    /// The button came up with the pen under way: the point lands, or the
    /// path closes or ends and lands as one step.
    mutating func releasePen() -> [ModelerStep]? {
        guard case .pen(var d)? = draft else { return nil }
        switch d.pen.release() {
        case .closed(let content), .finished(let content):
            cancel()
            return ModelerPenDraft.path(from: content, on: d.plane).map { [.drawPath($0)] }
        default:
            draft = .pen(d)
            return nil
        }
    }

    /// Return or a double click: the pen's path so far lands, open.
    mutating func finishPen() -> [ModelerStep]? {
        guard case .pen(var d)? = draft else { return nil }
        let content = d.pen.finish()
        cancel()
        return content.flatMap { ModelerPenDraft.path(from: $0, on: d.plane) }.map { [.drawPath($0)] }
    }

    // MARK: Reshaping a sweep

    /// Whether a press with Select acts rather than orbiting: it lands on a
    /// sweep's path point, or one is being moved.
    public var pressesSomething: Bool {
        if case .reshape? = draft { return true }
        // A divide under way lands on the next click, whatever is in hand.
        if case .divide? = draft { return true }
        // A cage command lands on the next click; Select on a cage picks and drags.
        if cageCommandUnderWay { return true }
        if tool == .select, movingCage != nil || movingSkin != nil { return true }
        return tool == .select && draft == nil && (hoverJoint != nil || hoverCage != nil || grabsSkin)
    }

    /// The sweep whose path points the view shows: the one being reshaped,
    /// else the one under the pointer with Select in hand.
    public var shownSweep: Int? {
        if case .reshape(let id, _, _, _, _)? = draft { return id }
        guard tool == .select else { return nil }
        return hoverJoint?.sweep ?? hoverSweep
    }

    /// A sweep's path point is being dragged: the view draws sweeps at the
    /// coarse cut the drag's check makes, and at full detail where it lands.
    public var reshapingASweep: Bool {
        if case .reshape? = draft { return true }
        return false
    }

    /// Select's press on a sweep's path point: it starts moving.
    mutating func startReshape(_ joint: ModelerSweepJoint, ray: ModelerRay) {
        guard let sweep = body.sweeps?[joint.sweep] else { return }
        let handles = sweep.handles
        guard joint.anchor < handles.count else { return }
        let p = handles[joint.anchor]
        var plane = ModelerPlane(origin: p, normal: Vec3(0, 1, 0), u: Vec3(1, 0, 0))
        if let section = sweep.handlePlane(joint.anchor) {
            // A profile corner moves across the cross-section it stands on.
            plane = ModelerPlane(origin: p, normal: section.normal, u: section.u)
        } else if abs(ray.direction.normalized.y) < 0.08 {
            let flat = Vec3(-ray.direction.x, 0, -ray.direction.z)
            plane = ModelerPlane(origin: p, normal: flat.length > 1e-9 ? flat.normalized : Vec3(0, 0, 1))
        }
        draft = .reshape(sweep: joint.sweep, anchor: joint.anchor, plane: plane, from: p, to: p)
        inference = nil
        preview = nil
    }

    /// The pointer moved with a path point being moved: it follows on the
    /// level through it (or along a held axis), and the sweep with it.
    mutating func followReshape(_ ray: ModelerRay) {
        guard case .reshape(let id, let k, let plane, let from, _)? = draft, let sweep = body.sweeps?[id] else { return }
        var to: Vec3
        if let lock {
            guard let d = ModelerSnap.pullDistance(ray, from: from, along: lock.direction) else { return }
            to = from + lock.direction * ModelerSnap.grid(d, spacing: grid)
            inference = ModelerInference(point: to, kind: .grid, guide: lock.guide, from: from, locked: true)
        } else {
            guard let t = ray.hit(plane) ?? ray.hit(plane.flipped) else { return }
            let found = infer(ray, on: plane, near: plane.project(ray.point(at: t)), from: from, onFace: false)
            to = found.point
            inference = found.kind == .grid && found.guide == nil ? nil : found
        }
        let moved = sweep.moving(handle: k, by: to - from)
        var trial = body
        // A shape that would not be sound keeps the last one that was. Each
        // move is checked where it changed the sweep; the landing is checked
        // whole.
        guard (try? trial.reshapeSweep(id, to: moved, whileDragging: true)) != nil else { return }
        draft = .reshape(sweep: id, anchor: k, plane: plane, from: from, to: to)
        preview = trial
    }

    /// The point lands where it was moved to: one step.
    mutating func commitReshape() -> [ModelerStep]? {
        guard case .reshape(let id, let k, _, let from, let to)? = draft, let sweep = body.sweeps?[id] else { return nil }
        cancel()
        guard (to - from).length > ModelerBody.tolerance * 100 else { return nil }
        let moved = sweep.moving(handle: k, by: to - from)
        return [.followPath(moved, reshape: id)]
    }
}
