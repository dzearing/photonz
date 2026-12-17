import CoreGraphics
import Foundation

// MARK: - Picking points, edges and faces, one or many
//
// Select in the modelling view picks what is under the pointer. With no pick
// mode it picks an edge, else a face (SketchUp's Select); a pick mode (keys
// 1, 2, 3, as Blender's vertex, edge and face modes, and in each viewport's
// header) picks only that kind, and the pointer lights only that kind on its
// way. Shift adds to the pick, Command takes away. A double click on an edge
// picks its loop (straight on across every corner where four edges meet, as
// Blender's edge loop; round the face nearest the eye where the walk cannot
// go on); a double click on a face picks it with its edges (SketchUp); a
// triple click picks everything joined to it. In a pick mode every one of
// these comes out as that mode's kind: a loop in point mode is its corners.

/// The kind of thing a pick mode picks.
public enum ModelerPickKind: String, CaseIterable, Hashable, Codable, Sendable {
    case vertex, edge, face

    public var title: String {
        switch self {
        case .vertex: "Point"
        case .edge: "Edge"
        case .face: "Face"
        }
    }

    /// The key that holds it, Blender's: 1, 2, 3.
    public var keyDigit: Character {
        switch self {
        case .vertex: "1"
        case .edge: "2"
        case .face: "3"
        }
    }

    public static func forDigit(_ ch: Character) -> ModelerPickKind? { allCases.first { $0.keyDigit == ch } }
}

extension ModelerPick {
    public var kind: ModelerPickKind {
        switch self {
        case .vertex: .vertex
        case .edge: .edge
        case .face: .face
        }
    }
}

/// How a click or a box changes the pick: in its place, added (Shift), taken
/// away (Command), or each thing found switched (Shift and Command together).
public enum ModelerPickChange: Hashable, Sendable {
    case replace, add, remove, toggle

    /// The change the keys held say.
    public init(shift: Bool, command: Bool) {
        switch (shift, command) {
        case (true, true): self = .toggle
        case (false, true): self = .remove
        case (true, false): self = .add
        case (false, false): self = .replace
        }
    }
}

/// How a box dragged with Select picks, by the way it was dragged
/// (SketchUp's): left to right a window, picking only what lies wholly inside
/// it; right to left a crossing, picking everything it touches.
public enum ModelerBoxPick: Hashable, Sendable {
    case window, crossing

    public init(from: CGPoint, to: CGPoint) {
        self = to.x < from.x ? .crossing : .window
    }
}

/// What a picks list holds, counted.
public struct ModelerPickCount: Hashable, Sendable {
    public var vertices = 0, edges = 0, faces = 0
    public init(_ picks: [ModelerPick]) {
        for p in picks {
            switch p {
            case .vertex: vertices += 1
            case .edge: edges += 1
            case .face: faces += 1
            }
        }
    }
}

public enum ModelerPicking {

    // MARK: Neighbours

    /// Every edge meeting at `vertex`, an edge closed on itself counted once.
    static func edges(at vertex: Int, in body: ModelerBody) -> [Int] {
        body.edges.keys.sorted().filter { id in
            guard let e = body.edges[id] else { return false }
            return e.start == vertex || e.end == vertex
        }
    }

    /// The corners a face's loops pass through, in loop order.
    public static func vertices(of face: Int, in body: ModelerBody) -> [Int] {
        var out: [Int] = []
        for loop in body.faces[face]?.loops ?? [] {
            for c in loop where !out.contains(body.start(of: c)) { out.append(body.start(of: c)) }
        }
        return out
    }

    /// An edge's two ends (one for an edge closed on itself).
    static func ends(of edge: Int, in body: ModelerBody) -> [Int] {
        guard let e = body.edges[edge] else { return [] }
        return e.start == e.end ? [e.start] : [e.start, e.end]
    }

    /// Faces an edge bounds, in id order.
    static func faces(of edge: Int, in body: ModelerBody) -> Set<Int> {
        var out: Set<Int> = []
        for (fid, f) in body.faces where f.loops.contains(where: { $0.contains { $0.edge == edge } }) {
            out.insert(fid)
        }
        return out
    }

    // MARK: Loops

    /// The loop an edge runs in. Straight on across every corner where
    /// exactly four edges meet, taking the one edge that shares no face with
    /// the edge it came from (Blender's edge loop: the band round a box
    /// whose sides were cut across). Where that walk goes nowhere (a box's
    /// corner has three edges), the loop round the face `near` it, or the
    /// first face it bounds: a face's outline, or the outline of a hole.
    public static func loop(from edge: Int, near face: Int?, in body: ModelerBody) -> [Int] {
        guard let start = body.edges[edge] else { return [] }
        var walked = [edge]
        var closed = false
        for first in [start.end, start.start] where !closed {
            var from = edge
            var at = first
            while true {
                let meeting = edges(at: at, in: body)
                guard meeting.count == 4 else { break }
                let sides = faces(of: from, in: body)
                let across = meeting.filter { $0 != from && faces(of: $0, in: body).isDisjoint(with: sides) }
                guard across.count == 1, let next = across.first else { break }
                if next == edge {
                    closed = true
                    break
                }
                guard !walked.contains(next), let e = body.edges[next] else { break }
                if first == start.end { walked.append(next) } else { walked.insert(next, at: 0) }
                from = next
                at = e.start == at ? e.end : e.start
            }
        }
        if closed || walked.count > 1 { return walked }
        // Round a face: the one asked for when it has this edge, else the
        // first that does.
        let bounding = faces(of: edge, in: body)
        let fid = face.flatMap { bounding.contains($0) ? $0 : nil } ?? bounding.sorted().first
        guard let fid, let f = body.faces[fid],
              let ring = f.loops.first(where: { $0.contains { $0.edge == edge } }) else { return [edge] }
        return ring.map(\.edge)
    }

    /// Everything joined to the pick through its edges: every corner, edge
    /// and face of the piece it is part of.
    public static func connected(to pick: ModelerPick, in body: ModelerBody) -> (vertices: [Int], edges: [Int], faces: [Int]) {
        var seeds: [Int]
        switch pick {
        case .vertex(let v): seeds = [v]
        case .edge(let e): seeds = ends(of: e, in: body)
        case .face(let f): seeds = vertices(of: f, in: body)
        }
        var byVertex: [Int: [Int]] = [:]
        for (id, e) in body.edges {
            byVertex[e.start, default: []].append(id)
            if e.end != e.start { byVertex[e.end, default: []].append(id) }
        }
        // A face joins its outline to its holes, which share no edge with
        // it: a recess in a top is part of the box.
        var facesByEdge: [Int: [Int]] = [:]
        for (fid, f) in body.faces {
            for loop in f.loops { for c in loop { facesByEdge[c.edge, default: []].append(fid) } }
        }
        var seen = Set(seeds)
        var edgeSet: Set<Int> = []
        var facesSeen: Set<Int> = []
        while let v = seeds.popLast() {
            for id in byVertex[v] ?? [] {
                edgeSet.insert(id)
                var next = ends(of: id, in: body)
                for fid in facesByEdge[id] ?? [] where facesSeen.insert(fid).inserted {
                    next += vertices(of: fid, in: body)
                }
                for w in next where !seen.contains(w) {
                    seen.insert(w)
                    seeds.append(w)
                }
            }
        }
        let faceList = body.faces.keys.sorted().filter { fid in
            body.faces[fid]?.loops.contains { $0.contains { edgeSet.contains($0.edge) } } ?? false
        }
        return (seen.sorted(), edgeSet.sorted(), faceList)
    }

    // MARK: Kinds

    /// `picks` as `kind`: a face becomes its edges or corners, an edge its
    /// ends; going the other way an edge comes in when both its ends are
    /// picked and a face when all its edges (or corners) are.
    public static func convert(_ picks: [ModelerPick], to kind: ModelerPickKind, in body: ModelerBody) -> [ModelerPick] {
        var out: [ModelerPick] = []
        func add(_ p: ModelerPick) { if !out.contains(p) { out.append(p) } }
        switch kind {
        case .vertex:
            for p in picks {
                switch p {
                case .vertex: add(p)
                case .edge(let e): ends(of: e, in: body).forEach { add(.vertex($0)) }
                case .face(let f): vertices(of: f, in: body).forEach { add(.vertex($0)) }
                }
            }
        case .edge:
            let corners = Set(picks.compactMap { if case .vertex(let v) = $0 { v } else { nil } })
            for p in picks {
                switch p {
                case .vertex: break
                case .edge: add(p)
                case .face(let f): ModelerPickFacts.edges(of: f, in: body).sorted().forEach { add(.edge($0)) }
                }
            }
            if !corners.isEmpty {
                for id in body.edges.keys.sorted() where ends(of: id, in: body).allSatisfy(corners.contains) {
                    add(.edge(id))
                }
            }
        case .face:
            let edgeSet = Set(picks.compactMap { if case .edge(let e) = $0 { e } else { nil } })
            let corners = Set(picks.compactMap { if case .vertex(let v) = $0 { v } else { nil } })
            for p in picks { if case .face = p { add(p) } }
            for fid in body.faces.keys.sorted() {
                let its = ModelerPickFacts.edges(of: fid, in: body)
                if !edgeSet.isEmpty, its.isSubset(of: edgeSet) { add(.face(fid)) }
                if !corners.isEmpty, Set(vertices(of: fid, in: body)).isSubset(of: corners) { add(.face(fid)) }
            }
        }
        return out
    }

    /// `found` changing `picks` the way `change` says.
    public static func apply(_ found: [ModelerPick], to picks: [ModelerPick], _ change: ModelerPickChange) -> [ModelerPick] {
        switch change {
        case .replace:
            var out: [ModelerPick] = []
            for p in found where !out.contains(p) { out.append(p) }
            return out
        case .add:
            var out = picks
            for p in found where !out.contains(p) { out.append(p) }
            return out
        case .remove:
            return picks.filter { !found.contains($0) }
        case .toggle:
            var out = picks.filter { !found.contains($0) }
            for p in found where !picks.contains(p) && !out.contains(p) { out.append(p) }
            return out
        }
    }

    // MARK: A box

    /// What a box `rect` (view points, top-left origin) picks in a view of
    /// `size` seen through `camera`: in a pick mode only that kind, with none
    /// faces then edges. Everything in the box is picked, in front or behind,
    /// as SketchUp's Select picks. A window takes what lies wholly inside,
    /// a crossing what any part of touches, a face touched when the box lies
    /// on it. Each edge is seen once, and a face is read from its edges.
    public static func box(_ rect: CGRect, _ how: ModelerBoxPick, mode: ModelerPickKind?, camera: ModelerCamera,
                           size: CGSize, in body: ModelerBody) -> [ModelerPick] {
        let rect = rect.standardized
        // Each corner seen once, in flat arrays by id: a big model has tens
        // of thousands, and dictionaries and little arrays per edge are most
        // of the time otherwise.
        let projector = BoxProjector(camera: camera, size: size)
        var lastVertex = 0
        for id in body.vertices.keys where id > lastVertex { lastVertex = id }
        var seen = [CGPoint](repeating: .zero, count: lastVertex + 1)
        var visible = [Bool](repeating: false, count: lastVertex + 1)
        for (id, v) in body.vertices {
            if let at = projector.project(v.position) {
                seen[id] = at
                visible[id] = true
            }
        }
        if mode == .vertex {
            // In id order without a sort: every id is a place in the arrays.
            return visible.indices.compactMap { visible[$0] && rect.contains(seen[$0]) ? .vertex($0) : nil }
        }
        // Whether the box takes each edge: straight ones from their corners,
        // curved ones from their points.
        var lastEdge = 0
        for id in body.edges.keys where id > lastEdge { lastEdge = id }
        var taken = [Bool](repeating: false, count: lastEdge + 1)
        var curved: [Int: [CGPoint?]] = [:]
        for (id, e) in body.edges {
            if case .line = e.curve {
                let a: CGPoint? = visible[e.start] ? seen[e.start] : nil
                let b: CGPoint? = visible[e.end] ? seen[e.end] : nil
                if how == .window {
                    if let a, let b { taken[id] = rect.contains(a) && rect.contains(b) }
                } else if let a, let b {
                    taken[id] = rect.contains(a) || rect.contains(b) || Self.segment(a, b, crosses: rect)
                } else if let p = a ?? b {
                    taken[id] = rect.contains(p)
                }
            } else {
                let run = body.samples(of: id, detail: .coarse).map { projector.project($0) }
                curved[id] = run
                taken[id] = how == .window ? Self.wholly(run, in: rect) : Self.touches(run, rect)
            }
        }
        var faces: [Int] = []
        // The seam a round face is closed along is no edge a person sees.
        var seams: Set<Int> = []
        for (fid, face) in body.faces {
            guard let outline = face.loops.first, !outline.isEmpty else { continue }
            if case .plane = face.surface {} else {
                var met: Set<Int> = []
                for loop in face.loops { for c in loop where !met.insert(c.edge).inserted { seams.insert(c.edge) } }
            }
            guard mode != .edge else { continue }
            let picked: Bool
            if how == .window {
                picked = outline.allSatisfy { taken[$0.edge] }
            } else if outline.contains(where: { taken[$0.edge] }) {
                picked = true
            } else {
                // The box lies on the face: its middle is inside the outline
                // as drawn.
                var polygon: [CGPoint] = []
                polygon.reserveCapacity(outline.count)
                for c in outline {
                    if let run = curved[c.edge] {
                        let points = run.compactMap { $0 }
                        polygon += c.forward ? points : points.reversed()
                    } else if let e = body.edges[c.edge] {
                        let corner = c.forward ? e.start : e.end
                        if visible[corner] { polygon.append(seen[corner]) }
                    }
                }
                picked = Self.contains(polygon, CGPoint(x: rect.midX, y: rect.midY))
            }
            if picked { faces.append(fid) }
        }
        var out: [ModelerPick] = faces.sorted().map { .face($0) }
        if mode != .face {
            for id in taken.indices where taken[id] && !seams.contains(id) { out.append(.edge(id)) }
        }
        return out
    }

    /// `ModelerCamera.project` with its basis worked out once.
    struct BoxProjector {
        let eye: Vec3, forward: Vec3, right: Vec3, up: Vec3
        let parallel: Bool, distance: Double, sx: Double, sy: Double, w: Double, h: Double

        init(camera: ModelerCamera, size: CGSize) {
            eye = camera.eye
            forward = camera.forward
            right = camera.right
            up = camera.up
            parallel = camera.parallel
            distance = camera.distance
            w = max(Double(size.width), 1)
            h = max(Double(size.height), 1)
            let half = tan(camera.fieldOfView * .pi / 360)
            sx = half * (w / h)
            sy = half
        }

        func project(_ world: Vec3) -> CGPoint? {
            let d = world - eye
            let depth = d.dot(forward)
            guard depth > 1e-6 else { return nil }
            let scale = parallel ? distance : depth
            let x = d.dot(right) / (scale * sx)
            let y = d.dot(up) / (scale * sy)
            return CGPoint(x: (x + 1) / 2 * w, y: (1 - y) / 2 * h)
        }
    }

    /// Every point of the run is on screen and in the box.
    static func wholly(_ run: [CGPoint?], in rect: CGRect) -> Bool {
        !run.isEmpty && run.allSatisfy { $0.map(rect.contains) ?? false }
    }

    /// Some part of the run (the parts in front of the eye) is in the box.
    static func touches(_ run: [CGPoint?], _ rect: CGRect) -> Bool {
        if run.contains(where: { $0.map(rect.contains) ?? false }) { return true }
        for (a, b) in zip(run, run.dropFirst()) {
            if let a, let b, Self.segment(a, b, crosses: rect) { return true }
        }
        return false
    }

    /// The segment from `a` to `b` passes through the box (Liang and Barsky's
    /// clip).
    static func segment(_ a: CGPoint, _ b: CGPoint, crosses rect: CGRect) -> Bool {
        let dx = b.x - a.x, dy = b.y - a.y
        var t0: CGFloat = 0, t1: CGFloat = 1
        for (p, q) in [(-dx, a.x - rect.minX), (dx, rect.maxX - a.x), (-dy, a.y - rect.minY), (dy, rect.maxY - a.y)] {
            if p == 0 {
                if q < 0 { return false }
                continue
            }
            let r = q / p
            if p < 0 { t0 = max(t0, r) } else { t1 = min(t1, r) }
            if t0 > t1 { return false }
        }
        return true
    }

    /// `p` lies inside the polygon (even-odd).
    static func contains(_ polygon: [CGPoint], _ p: CGPoint) -> Bool {
        guard polygon.count > 2 else { return false }
        var inside = false
        var j = polygon.count - 1
        for i in polygon.indices {
            let a = polygon[i], b = polygon[j]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            j = i
        }
        return inside
    }

    /// The place of every pick, for Frame Selection.
    public static func points(of picks: [ModelerPick], in body: ModelerBody) -> [Vec3] {
        picks.flatMap { pick -> [Vec3] in
            switch pick {
            case .face(let id): body.outline(of: id, detail: .standard) ?? []
            case .edge(let id): body.points(ofEdge: id)
            case .vertex(let id): body.vertices[id].map { [$0.position] } ?? []
            }
        }
    }
}

extension ModelerPicker {

    /// The corner the ray passes nearest, within `angle` as seen from its
    /// origin, unless a face stands in front of it (with `throughFaces`
    /// nothing does).
    public func vertex(along ray: ModelerRay, angle: Double = ModelerSession.snapAngle * 1.5,
                       throughFaces: Bool = false) -> Int? {
        var best: (id: Int, score: Double)?
        for id in body.vertices.keys.sorted() where !hiddenVertices.contains(id) {
            guard let p = body.vertices[id]?.position else { continue }
            let t = (p - ray.origin).dot(ray.direction)
            guard t > 1e-6 else { continue }
            let score = (ray.point(at: t) - p).length / t
            guard score <= angle, score < (best?.score ?? .infinity) else { continue }
            if !throughFaces, isHidden(p, from: ray.origin) { continue }
            best = (id, score)
        }
        return best?.id
    }

    /// A face stands between `eye` and `p`.
    public func isHidden(_ p: Vec3, from eye: Vec3) -> Bool {
        let run = p - eye
        let t = run.length
        guard t > 1e-9, let wall = face(along: ModelerRay(origin: eye, direction: run)) else { return false }
        return wall.t < t - max(1e-4, t * 1e-3)
    }

    /// The corners the camera sees in a view of `size`, where they fall on
    /// it: what point mode draws as dots. With `throughFaces` (X-ray,
    /// Wireframe) every corner in the view.
    public func visibleVertices(camera: ModelerCamera, in size: CGSize, throughFaces: Bool) -> [(id: Int, at: CGPoint)] {
        var out: [(id: Int, at: CGPoint)] = []
        for id in body.vertices.keys.sorted() where !hiddenVertices.contains(id) {
            guard let p = body.vertices[id]?.position, let at = camera.project(p, in: size),
                  at.x >= -4, at.y >= -4, at.x <= size.width + 4, at.y <= size.height + 4 else { continue }
            if !throughFaces {
                let ray = camera.ray(at: at, in: size)
                if isHidden(p, from: ray.origin) { continue }
            }
            out.append((id, at))
        }
        return out
    }
}
