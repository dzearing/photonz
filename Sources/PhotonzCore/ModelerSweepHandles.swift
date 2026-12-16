import Foundation

// MARK: - A sweep's handles: its path points and its profile's points
//
// With Select over a sweep a person sees the points of its path and the
// corners of its profile where the sweep starts, and drags either to reshape
// it (`ModelerSession+Pen.swift`, "Reshaping a sweep"). SketchUp's Follow Me
// leaves plain faces behind, so a moulding there is redrawn to change its
// profile; here the profile is kept as the curves it was drawn with, so a
// corner moved on the starting cross-section reshapes the whole run.
//
// Handles are counted path first (as `ModelerSweepPath.anchors` counts them),
// then the profile's outline, then each hole (as `ModelerProfile.anchors`),
// then each shape a blend turns into, in order along the path, each where it
// stands (as drawn when it keeps its facing), so a blend's end shape is
// reshaped after the blend exactly like its start shape.

extension ModelerXY {
    static func + (a: ModelerXY, b: ModelerXY) -> ModelerXY { ModelerXY(a.x + b.x, a.y + b.y) }
    static func * (a: ModelerXY, k: Double) -> ModelerXY { ModelerXY(a.x * k, a.y * k) }
}

extension ModelerProfileLoop {

    /// The points a person drew: the start and the end of every stretch (a
    /// last stretch that ends back on the start is not counted twice).
    public var anchors: [ModelerXY] {
        var out = [start]
        for s in segments { out.append(Self.end(of: s)) }
        if out.count > 2, let last = out.last, Self.same(last, start) { out.removeLast() }
        return out
    }

    static func end(of s: ModelerProfileSegment) -> ModelerXY {
        switch s {
        case .line(let to), .curve(_, _, let to), .arc(_, let to): to
        }
    }

    static func same(_ a: ModelerXY, _ b: ModelerXY) -> Bool {
        abs(a.x - b.x) <= 1e-12 * max(1, abs(a.x)) && abs(a.y - b.y) <= 1e-12 * max(1, abs(a.y))
    }

    /// The loop with point `k` (as `anchors` counts) moved by `d`: the
    /// handles either side of it go with it, and an arc keeps passing between
    /// its ends. Out of range changes nothing.
    public func moving(anchor k: Int, by d: ModelerXY) -> ModelerProfileLoop {
        func movedEnd(_ s: ModelerProfileSegment) -> ModelerProfileSegment {
            switch s {
            case .line(let to): .line(to: to + d)
            case .curve(let a, let b, let to): .curve(a, b + d, to: to + d)
            case .arc(let through, let to): .arc(through: through + d * 0.5, to: to + d)
            }
        }
        func movedStart(_ s: ModelerProfileSegment) -> ModelerProfileSegment {
            switch s {
            case .line: s
            case .curve(let a, let b, let to): .curve(a + d, b, to: to)
            case .arc(let through, let to): .arc(through: through + d * 0.5, to: to)
            }
        }
        let count = anchors.count
        guard k >= 0, k < count else { return self }
        var loop = self
        if k == 0 {
            loop.start = start + d
            if let first = segments.first { loop.segments[0] = movedStart(first) }
            // A loop whose last stretch ends back on its start.
            if count < segments.count + 1, let last = segments.indices.last, last > 0 {
                loop.segments[last] = movedEnd(loop.segments[last])
            }
            return loop
        }
        loop.segments[k - 1] = movedEnd(loop.segments[k - 1])
        if k < loop.segments.count { loop.segments[k] = movedStart(loop.segments[k]) }
        return loop
    }
}

extension ModelerProfile {

    /// Every loop's points, the outline's first and then each hole's.
    public var anchors: [ModelerXY] {
        ([outline] + holes).flatMap(\.anchors)
    }

    /// The profile with point `k` (as `anchors` counts) moved by `d`.
    public func moving(anchor k: Int, by d: ModelerXY) -> ModelerProfile {
        var k = k
        guard k >= 0 else { return self }
        let n = outline.anchors.count
        if k < n { return ModelerProfile(outline: outline.moving(anchor: k, by: d), holes: holes) }
        k -= n
        var out = self
        for i in holes.indices {
            let m = holes[i].anchors.count
            if k < m {
                out.holes[i] = holes[i].moving(anchor: k, by: d)
                return out
            }
            k -= m
        }
        return self
    }
}

extension ModelerSweep {

    /// How many of `handles` are the path's points; the rest are the shapes'.
    public var pathHandleCount: Int { path.anchors.count }

    /// Every shape the sweep carries, in order along the path: its profile,
    /// then a blend's shapes.
    var shapeProfiles: [ModelerProfile] { [profile] + (blend?.sections.map(\.profile) ?? []) }

    /// Where shape `k` (0 the profile, then a blend's shapes) stands: the
    /// point of the path it is read about and its own axes there. A shape
    /// kept as drawn stands on the axes it was drawn with; any other stands
    /// square to the path where it falls along it.
    public func placement(ofShape k: Int) -> (origin: Vec3, across: Vec3, up: Vec3)? {
        let at: Double
        let facing: ModelerBlendFacing?
        if k == 0 {
            at = 0
            facing = blend?.startFacing
        } else {
            guard let sections = blend?.sections, k - 1 < sections.count else { return nil }
            at = min(1, sections[k - 1].at)
            facing = sections[k - 1].facing
        }
        let frame = k == 0 ? Self.startFrame(of: path, hold: hold) : Self.frame(of: path, hold: hold, at: at)
        guard let frame else { return nil }
        if let facing { return (frame.origin, facing.across, facing.up) }
        return (frame.origin, frame.across, frame.up)
    }

    /// Which shape handle `k` belongs to and which of its points it is; nil
    /// for a path handle or out of range.
    func shapeHandle(_ k: Int) -> (shape: Int, anchor: Int)? {
        var k = k - pathHandleCount
        guard k >= 0 else { return nil }
        for (i, p) in shapeProfiles.enumerated() {
            let n = p.anchors.count
            if k < n { return (i, k) }
            k -= n
        }
        return nil
    }

    /// The points a person can drag: the path's, then each shape's points
    /// standing where that shape stands (the profile where the sweep starts,
    /// then a blend's shapes in order along the way).
    public var handles: [Vec3] {
        var out = path.anchors
        for (i, p) in shapeProfiles.enumerated() {
            guard let f = placement(ofShape: i) else { continue }
            out += p.anchors.map { f.origin + f.across * $0.x + f.up * $0.y }
        }
        return out
    }

    /// The plane a shape handle moves on (the plane its shape stands in);
    /// nil for a path handle.
    public func handlePlane(_ k: Int) -> ModelerPlane? {
        guard let (i, _) = shapeHandle(k), let f = placement(ofShape: i) else { return nil }
        return ModelerPlane(origin: f.origin, normal: f.across.cross(f.up).normalized, u: f.across)
    }

    /// The sweep with handle `k` moved by `d`: a path point moves the path
    /// (`ModelerSweepPath.moving`); a shape's point moves across the plane
    /// that shape stands in by the part of `d` that lies in it.
    public func moving(handle k: Int, by d: Vec3) -> ModelerSweep {
        guard k >= 0 else { return self }
        var out = self
        if k < pathHandleCount {
            out.path = path.moving(anchor: k, by: d)
            return out
        }
        guard let (i, a) = shapeHandle(k), let f = placement(ofShape: i) else { return self }
        let step = ModelerXY(d.dot(f.across), d.dot(f.up))
        if i == 0 {
            out.profile = profile.moving(anchor: a, by: step)
        } else {
            out.blend?.sections[i - 1].profile = shapeProfiles[i].moving(anchor: a, by: step)
        }
        return out
    }

    /// Each shape's loops standing where it stands, each closed, to draw
    /// while the sweep is being reshaped: the profile's first, then a
    /// blend's shapes in order.
    public var shapeOutlines: [[Vec3]] {
        var out: [[Vec3]] = []
        for (i, p) in shapeProfiles.enumerated() {
            guard let f = placement(ofShape: i) else { continue }
            for loop in [p.outline] + p.holes {
                let pts = loop.points(detail: .standard).points.map { f.origin + f.across * $0.x + f.up * $0.y }
                if !pts.isEmpty { out.append(pts + [pts[0]]) }
            }
        }
        return out
    }
}
