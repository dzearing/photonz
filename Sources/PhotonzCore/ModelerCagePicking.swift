import CoreGraphics
import Foundation

// MARK: - Picking a smooth object's cage
//
// A smooth object is drawn as its surface with its cage as a light wireframe
// over it (`ModelerBody+Cage.swift`). Select picks the cage's points, edges
// and faces the way it picks a solid's (`ModelerPicking.swift`): in a pick
// mode (1, 2, 3) only that kind, with none an edge when the pointer is on
// one, else the face; Shift adds, Command takes away. A face is picked by
// clicking anywhere on the stretch of surface it describes (what a person
// sees), a point or an edge by clicking on the wireframe. What lies behind
// the surface is not picked unless the view sees through (X-ray, Wireframe).
// The pick is kept apart from a solid's picks (`ModelerSession.cagePick`):
// a cage's parts are numbered by the cage, not by the body.

/// One part of a cage: a point, an edge (by its two points) or a face.
public enum ModelerCagePart: Hashable, Sendable {
    case point(Int)
    case edge(ModelerCage.EdgeKey)
    case face(Int)

    public var kind: ModelerPickKind {
        switch self {
        case .point: .vertex
        case .edge: .edge
        case .face: .face
        }
    }
}

/// What Select has picked of one smooth object's cage.
public struct ModelerCagePick: Hashable, Sendable {
    /// The smooth object's id in the body.
    public var cage: Int
    public var points: Set<Int>
    public var edges: Set<ModelerCage.EdgeKey>
    public var faces: Set<Int>

    public init(cage: Int, points: Set<Int> = [], edges: Set<ModelerCage.EdgeKey> = [], faces: Set<Int> = []) {
        self.cage = cage
        self.points = points
        self.edges = edges
        self.faces = faces
    }

    public var isEmpty: Bool { points.isEmpty && edges.isEmpty && faces.isEmpty }

    public var count: Int { points.count + edges.count + faces.count }

    public func contains(_ part: ModelerCagePart) -> Bool {
        switch part {
        case .point(let p): points.contains(p)
        case .edge(let e): edges.contains(e)
        case .face(let f): faces.contains(f)
        }
    }

    mutating func insert(_ part: ModelerCagePart) {
        switch part {
        case .point(let p): points.insert(p)
        case .edge(let e): edges.insert(e)
        case .face(let f): faces.insert(f)
        }
    }

    mutating func remove(_ part: ModelerCagePart) {
        switch part {
        case .point(let p): points.remove(p)
        case .edge(let e): edges.remove(e)
        case .face(let f): faces.remove(f)
        }
    }

    /// Every cage point the pick moves: its points, its edges' ends and its
    /// faces' corners.
    public func movedPoints(in cage: ModelerCage) -> Set<Int> {
        var out = points
        for e in edges { out.insert(e.a); out.insert(e.b) }
        out.formUnion(cage.points(ofFaces: faces.filter { $0 >= 0 && $0 < cage.faces.count }))
        return out.filter { $0 >= 0 && $0 < cage.points.count }
    }

    /// The pick with `parts` (all of `cage`) put in, taken out or switched;
    /// nil when it is left empty.
    public static func applying(_ parts: [ModelerCagePart], cage: Int, to pick: ModelerCagePick?,
                         _ change: ModelerPickChange) -> ModelerCagePick? {
        var out = pick?.cage == cage ? pick ?? ModelerCagePick(cage: cage) : ModelerCagePick(cage: cage)
        switch change {
        case .replace:
            out = ModelerCagePick(cage: cage)
            for p in parts { out.insert(p) }
        case .add:
            for p in parts { out.insert(p) }
        case .remove:
            for p in parts { out.remove(p) }
        case .toggle:
            for p in parts { if out.contains(p) { out.remove(p) } else { out.insert(p) } }
        }
        return out.isEmpty ? nil : out
    }

    /// The pick as it still fits `cage`: parts the cage no longer has are
    /// dropped; nil when nothing is left.
    func fitting(_ cage: ModelerCage) -> ModelerCagePick? {
        let live = Set(cage.edges)
        var out = self
        out.points = points.filter { $0 >= 0 && $0 < cage.points.count }
        out.faces = faces.filter { $0 >= 0 && $0 < cage.faces.count }
        out.edges = edges.filter { live.contains($0) }
        return out.isEmpty ? nil : out
    }

    /// The pick as one kind: faces become their corners or edges, edges
    /// their ends, and points, edges or faces whose every point is picked.
    func converted(to kind: ModelerPickKind, in cage: ModelerCage) -> ModelerCagePick? {
        let pts = movedPoints(in: cage)
        var out = ModelerCagePick(cage: self.cage)
        switch kind {
        case .vertex:
            out.points = pts
        case .edge:
            out.edges = edges
            for f in faces where f >= 0 && f < cage.faces.count {
                let face = cage.faces[f]
                for i in face.indices { out.edges.insert(ModelerCage.EdgeKey(face[i], face[(i + 1) % face.count])) }
            }
            if faces.isEmpty, edges.isEmpty {
                out.edges = Set(cage.edges.filter { pts.contains($0.a) && pts.contains($0.b) })
            }
        case .face:
            out.faces = faces
            if faces.isEmpty {
                out.faces = Set(cage.faces.indices.filter { cage.faces[$0].allSatisfy(pts.contains) })
            }
        }
        return out.isEmpty ? nil : out
    }
}

/// A part of a cage under the pointer: which smooth object, which part, the
/// point the ray meets it at and how far along the ray that is.
public struct ModelerCageHit: Hashable, Sendable {
    public var cage: Int
    public var part: ModelerCagePart
    public var point: Vec3
    public var t: Double
}

/// The cages of a body kept for finding what is under the pointer: each
/// cage's points and edges, and its surface at the view's level cut into
/// triangles, grouped by the cage face each came from behind a box, so a
/// ray tests only the faces it passes near.
public struct ModelerCagePicker: Sendable {

    struct Entry: Sendable {
        let id: Int
        let cage: ModelerCage
        let edges: [ModelerCage.EdgeKey]
        let corners: [(Vec3, Vec3, Vec3)]
        /// The surface's triangles in the order of the cage face each is
        /// part of; a face's are `triangles[starts[f]..<starts[f + 1]]`. One
        /// list, since a list for each of 5,000 faces took longer to make
        /// than everything else letting go of a dragged point does.
        let triangles: [Int]
        let starts: [Int]
        /// The box round each face's stretch of surface in a tree, so a ray looks at a few of them: every
        /// point of a 5,000 face cage is asked whether it is hidden.
        let tree: ModelerBoxTree
    }

    let entries: [Entry]

    public var isEmpty: Bool { entries.isEmpty }

    public init(_ body: ModelerBody) {
        var out: [Entry] = []
        for (id, mesh) in body.cageMeshes(.view) {
            guard let cage = body.cages?[id] else { continue }
            let corners = mesh.corners
            let n = cage.faces.count
            var starts = [Int](repeating: 0, count: n + 1)
            for f in mesh.triangleFace where f >= 0 && f < n { starts[f + 1] += 1 }
            for f in 0..<n { starts[f + 1] += starts[f] }
            var next = starts
            var triangles = [Int](repeating: 0, count: starts[n])
            var boxes = [(Vec3, Vec3)](
                repeating: (Vec3(.infinity, .infinity, .infinity), Vec3(-.infinity, -.infinity, -.infinity)), count: n)
            for (i, f) in mesh.triangleFace.enumerated() where f >= 0 && f < n {
                let (a, b, c) = corners[i]
                var (lo, hi) = boxes[f]
                lo = Vec3(min(lo.x, a.x, b.x, c.x), min(lo.y, a.y, b.y, c.y), min(lo.z, a.z, b.z, c.z))
                hi = Vec3(max(hi.x, a.x, b.x, c.x), max(hi.y, a.y, b.y, c.y), max(hi.z, a.z, b.z, c.z))
                boxes[f] = (lo, hi)
                triangles[next[f]] = i
                next[f] += 1
            }
            out.append(Entry(id: id, cage: cage, edges: cage.edges, corners: corners, triangles: triangles, starts: starts,
                             tree: ModelerBoxTree(boxes, empty: { starts[$0] == starts[$0 + 1] })))
        }
        entries = out
    }

    /// Whether the ray passes through the box `lo`...`hi`.
    static func passes(_ ray: ModelerRay, _ lo: Vec3, _ hi: Vec3) -> Bool {
        var t0 = 0.0, t1 = Double.infinity
        for (o, d, l, h) in [(ray.origin.x, ray.direction.x, lo.x, hi.x), (ray.origin.y, ray.direction.y, lo.y, hi.y),
                             (ray.origin.z, ray.direction.z, lo.z, hi.z)] {
            let pad = 1e-9 * max(1, abs(l), abs(h))
            if abs(d) < 1e-15 {
                if o < l - pad || o > h + pad { return false }
                continue
            }
            var a = (l - pad - o) / d, b = (h + pad - o) / d
            if a > b { swap(&a, &b) }
            t0 = max(t0, a)
            t1 = min(t1, b)
            if t0 > t1 { return false }
        }
        return true
    }

    /// The nearest smooth surface along the ray, as the cage face that
    /// stretch of surface belongs to.
    public func surface(along ray: ModelerRay) -> ModelerCageHit? {
        var best: ModelerCageHit?
        for e in entries {
            e.tree.visit(ray) { f in
                for i in e.triangles[e.starts[f]..<e.starts[f + 1]] {
                    let (a, b, c) = e.corners[i]
                    guard let t = ModelerPicker.hit(ray, a, b, c), t < (best?.t ?? .infinity) else { continue }
                    best = ModelerCageHit(cage: e.id, part: .face(f), point: ray.point(at: t), t: t)
                }
                return true
            }
        }
        return best
    }

    /// The cage point the ray passes nearest, within `angle` as seen from
    /// its origin, not further than `wall` along it.
    public func point(along ray: ModelerRay, angle: Double = ModelerSession.snapAngle * 1.5,
                      wall: Double = .infinity) -> ModelerCageHit? {
        var best: (hit: ModelerCageHit, score: Double)?
        for e in entries {
            for (i, p) in e.cage.points.enumerated() {
                let t = (p - ray.origin).dot(ray.direction)
                guard t > 1e-6, t <= wall * 1.02 + 1e-6 else { continue }
                let score = (ray.point(at: t) - p).length / t
                guard score <= angle, score < (best?.score ?? .infinity) else { continue }
                best = (ModelerCageHit(cage: e.id, part: .point(i), point: p, t: t), score)
            }
        }
        return best?.hit
    }

    /// The cage edge the ray passes nearest, within `angle`, not further
    /// than `wall` along it, and the point on it there.
    public func edge(along ray: ModelerRay, angle: Double = ModelerSession.snapAngle,
                     wall: Double = .infinity) -> ModelerCageHit? {
        var best: (hit: ModelerCageHit, score: Double)?
        for e in entries {
            for key in e.edges {
                let (t, q, gap) = ModelerPicker.closest(ray, e.cage.points[key.a], e.cage.points[key.b])
                guard t > 1e-6, t <= wall * 1.02 + 1e-6 else { continue }
                let score = gap / t
                guard score <= angle, score < (best?.score ?? .infinity) else { continue }
                best = (ModelerCageHit(cage: e.id, part: .edge(key), point: q, t: t), score)
            }
        }
        return best?.hit
    }

    /// What a box from Select's drag picks of the cages, in the way it was
    /// dragged and by the pick mode (none: faces and edges): the cage with
    /// the most parts in it, and those parts. Like a solid's box, it takes
    /// what lies behind as well as in front.
    public func box(_ rect: CGRect, _ how: ModelerBoxPick, mode: ModelerPickKind?, camera: ModelerCamera,
                    size: CGSize) -> (cage: Int, parts: [ModelerCagePart])? {
        let rect = rect.standardized
        var best: (cage: Int, parts: [ModelerCagePart])?
        for e in entries {
            let seen = e.cage.points.map { camera.project($0, in: size) }
            func taken(_ ids: [Int]) -> Bool {
                let at = ids.map { seen[$0] }
                if how == .window { return at.allSatisfy { $0.map(rect.contains) ?? false } }
                let flat = at.compactMap { $0 }
                if flat.contains(where: rect.contains) { return true }
                for i in flat.indices where flat.count > 1 {
                    if ModelerPicking.segment(flat[i], flat[(i + 1) % flat.count], crosses: rect) { return true }
                }
                return false
            }
            var parts: [ModelerCagePart] = []
            switch mode {
            case .vertex?:
                parts = seen.indices.filter { seen[$0].map(rect.contains) ?? false }.map { .point($0) }
            case .edge?:
                parts = e.edges.filter { taken([$0.a, $0.b]) }.map { .edge($0) }
            case .face?:
                parts = e.cage.faces.indices.filter { taken(e.cage.faces[$0]) }.map { .face($0) }
            case nil:
                parts = e.cage.faces.indices.filter { taken(e.cage.faces[$0]) }.map { .face($0) }
                    + e.edges.filter { taken([$0.a, $0.b]) }.map { .edge($0) }
            }
            if !parts.isEmpty, parts.count > (best?.parts.count ?? 0) { best = (e.id, parts) }
        }
        return best
    }
}

// MARK: Drawing the pick

extension ModelerCagePick {
    /// "2 faces", "1 edge, 3 points", as a solid's pick reads.
    public var countText: String {
        let text = ModelerPickFacts.countText(ModelerPickFacts.SeveralFacts(
            vertices: points.count, edges: edges.count, faces: faces.count, length: 0))
        return text.isEmpty ? "nothing" : text
    }

    /// The pick as runs to draw, from `body`'s cage (the one being dragged,
    /// while it is): edges as their two points, faces as closed outlines,
    /// points as places.
    public func marks(in body: ModelerBody) -> (edges: [[Vec3]], outlines: [[Vec3]], points: [Vec3]) {
        guard let c = body.cages?[cage] else { return ([], [], []) }
        let n = c.points.count
        let edges = self.edges.sorted().compactMap { e -> [Vec3]? in
            e.a < n && e.b < n ? [c.points[e.a], c.points[e.b]] : nil
        }
        let outlines = faces.sorted().compactMap { f -> [Vec3]? in
            guard f < c.faces.count, c.faces[f].allSatisfy({ $0 < n }) else { return nil }
            let o = c.faces[f].map { c.points[$0] }
            return o + [o[0]]
        }
        return (edges, outlines, points.sorted().compactMap { $0 < n ? c.points[$0] : nil })
    }
}

extension ModelerBody {
    /// Every creased edge of every cage, with its weight (0 to 1), to draw
    /// on the cage; and every creased point.
    public func cageCreases() -> (edges: [(run: [Vec3], weight: Double)], points: [(at: Vec3, weight: Double)]) {
        var edges: [(run: [Vec3], weight: Double)] = []
        var points: [(at: Vec3, weight: Double)] = []
        for id in (cages ?? [:]).keys.sorted() {
            guard let c = cages?[id] else { continue }
            for k in c.creases where k.edge.a < c.points.count && k.edge.b < c.points.count {
                edges.append(([c.points[k.edge.a], c.points[k.edge.b]], k.weight))
            }
            for k in c.cornerCreases where k.point < c.points.count { points.append((c.points[k.point], k.weight)) }
        }
        return (edges, points)
    }
}

extension ModelerCagePicker {
    /// Whether a smooth surface stands between `eye` and `p`.
    public func isHidden(_ p: Vec3, from eye: Vec3) -> Bool {
        let d = (p - eye).length
        guard d > 1e-9 else { return false }
        let ray = ModelerRay(origin: eye, direction: p - eye)
        var blocked = false
        for e in entries where !blocked {
            e.tree.visit(ray) { f in
                for i in e.triangles[e.starts[f]..<e.starts[f + 1]] {
                    let (a, b, c) = e.corners[i]
                    if let t = ModelerPicker.hit(ray, a, b, c), t < d * 0.98 {
                        blocked = true
                        return false
                    }
                }
                return true
            }
        }
        return blocked
    }

    /// Every cage point, and whether a smooth surface hides it from `eye`.
    /// A big cage's are asked on every core at once.
    public func points(seenFrom eye: Vec3) -> [ModelerCagePoint] {
        entries.flatMap { e -> [ModelerCagePoint] in
            let points = e.cage.points
            let runs = points.count < 512 ? 1 : 16
            let each = (points.count + runs - 1) / runs
            var out = points.enumerated().map { ModelerCagePoint(cage: e.id, point: $0.offset, at: $0.element, hidden: false) }
            out.withUnsafeMutableBufferPointer { buffer in
                // Each run writes only its own stretch of the list.
                nonisolated(unsafe) let into = buffer
                DispatchQueue.concurrentPerform(iterations: runs) { r in
                    for i in min(r * each, points.count)..<min((r + 1) * each, points.count) {
                        into[i].hidden = isHidden(points[i], from: eye)
                    }
                }
            }
            return out
        }
    }
}

/// A cage's point as a viewport dots it.
public struct ModelerCagePoint: Equatable, Sendable {
    public var cage: Int
    public var point: Int
    public var at: Vec3
    /// Whether a smooth surface stands in front of it.
    public var hidden: Bool
}

/// Boxes in a tree of boxes, each half the one above: a ray visits the few it
/// passes through.
struct ModelerBoxTree: Sendable {
    private struct Node {
        var lo: Vec3, hi: Vec3
        /// A leaf's boxes are `order[first..<first + count]`; a branch has
        /// count 0, its children the next node and `first`.
        var first: Int
        var count: Int
    }

    private var nodes: [Node] = []
    private var order: [Int] = []

    init(_ boxes: [(Vec3, Vec3)], empty: (Int) -> Bool = { _ in false }) {
        order = boxes.indices.filter { !empty($0) }
        guard !order.isEmpty else { return }
        let middles = boxes.map { ($0.0 + $0.1) * 0.5 }
        func build(_ from: Int, _ to: Int) {
            var lo = boxes[order[from]].0, hi = boxes[order[from]].1
            var mlo = middles[order[from]], mhi = mlo
            for k in from..<to {
                let (l, h) = boxes[order[k]], m = middles[order[k]]
                lo = Vec3(min(lo.x, l.x), min(lo.y, l.y), min(lo.z, l.z))
                hi = Vec3(max(hi.x, h.x), max(hi.y, h.y), max(hi.z, h.z))
                mlo = Vec3(min(mlo.x, m.x), min(mlo.y, m.y), min(mlo.z, m.z))
                mhi = Vec3(max(mhi.x, m.x), max(mhi.y, m.y), max(mhi.z, m.z))
            }
            let me = nodes.count
            nodes.append(Node(lo: lo, hi: hi, first: from, count: to - from))
            guard to - from > 4 else { return }
            let d = mhi - mlo
            let key: (Int) -> Double = d.x >= d.y && d.x >= d.z ? { middles[$0].x } : d.y >= d.z ? { middles[$0].y } : { middles[$0].z }
            order[from..<to].sort { (key($0), $0) < (key($1), $1) }
            let mid = (from + to) / 2
            build(from, mid)
            nodes[me].first = nodes.count
            nodes[me].count = 0
            build(mid, to)
        }
        build(0, order.count)
    }

    /// Every box in a leaf the ray passes through, until `look` says stop.
    func visit(_ ray: ModelerRay, _ look: (Int) -> Bool) {
        guard !nodes.isEmpty else { return }
        var stack = [0]
        while let n = stack.popLast() {
            let node = nodes[n]
            guard ModelerCagePicker.passes(ray, node.lo, node.hi) else { continue }
            if node.count == 0 {
                stack.append(node.first)
                stack.append(n + 1)
            } else {
                for k in node.first..<(node.first + node.count) where !look(order[k]) { return }
            }
        }
    }
}
