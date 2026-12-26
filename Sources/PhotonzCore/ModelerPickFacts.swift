import Foundation

// MARK: - What the panel says about the pick while modelling
//
// While the modelling view is up the pick is a face, an edge or nothing in
// the model, and the panel says that (`modeler.html`, "The panel while
// modelling"): a face by a human name (Top, Front, Front 2; none for a
// slanted or round face) with its width, height and area, an edge with its
// length and ends, nothing picked with the whole model's size. A size typed
// in becomes push-pull steps, the steps an agent's model_solid takes, so a
// typed width is one undo through History like any push.
//
// The surface name a face carries in the model file (`Face12`) stays inside:
// it is how the renderer tells faces apart, never what a person reads.

public enum ModelerPickFacts {

    /// The way an upright or level face looks, as the standard views name
    /// it: Front faces +z (the Front view looks from there), Right +x, Top +y.
    public enum Side: String, CaseIterable, Sendable {
        case top, bottom, front, back, left, right

        public var title: String { rawValue.capitalized }

        public var normal: Vec3 {
            switch self {
            case .top: Vec3(0, 1, 0)
            case .bottom: Vec3(0, -1, 0)
            case .front: Vec3(0, 0, 1)
            case .back: Vec3(0, 0, -1)
            case .left: Vec3(-1, 0, 0)
            case .right: Vec3(1, 0, 0)
            }
        }

        /// The side a normal looks to; nil when it leans between them.
        public init?(normal: Vec3) {
            guard let side = Self.allCases.first(where: { $0.normal.dot(normal.normalized) > 1 - ModelerPickFacts.square })
            else { return nil }
            self = side
        }
    }

    /// How far off square still reads as square (about a tenth of a degree).
    static let square = 2e-6

    public struct FaceFacts: Hashable, Sendable {
        public var id: Int
        public var name: String?
        /// Across and up the face (`ModelerPlane.drawingAxes`), in metres.
        public var width: Double
        public var height: Double
        public var area: Double
        /// Degrees from level, for a flat face that leans (a roof); nil for
        /// an upright or level one and for a round one.
        public var slope: Double?
        /// Flat: a typed width or height can push its neighbours.
        public var isFlat: Bool
    }

    public struct EdgeFacts: Hashable, Sendable {
        public var id: Int
        public var name: String?
        public var length: Double
        public var start: Vec3
        public var end: Vec3
        public var isStraight: Bool
        /// A round's surface, picked as a face is.
        public var isSurface = false
    }

    public struct ModelFacts: Hashable, Sendable {
        public var faces: Int
        /// Surfaces made from curves.
        public var surfaces = 0
        /// Smooth objects, shaped by a cage.
        public var smooth = 0
        /// Shapes in one smooth piece: turned, carried along a path, sculpted.
        public var pieces = 0
        /// Along x, z and up.
        public var width: Double
        public var depth: Double
        public var height: Double

        /// Whether there is nothing in the model to size or dress.
        public var isEmpty: Bool { faces == 0 && surfaces == 0 && smooth == 0 && pieces == 0 }

        public init(faces: Int, surfaces: Int = 0, smooth: Int = 0, pieces: Int = 0, width: Double, depth: Double, height: Double) {
            self.faces = faces
            self.surfaces = surfaces
            self.smooth = smooth
            self.pieces = pieces
            self.width = width
            self.depth = depth
            self.height = height
        }
    }

    public struct VertexFacts: Hashable, Sendable {
        public var id: Int
        public var position: Vec3
        /// "End of round" for the end of a round's lines.
        public var name: String?
    }

    /// More than one thing picked: how many of each, and the edges' length
    /// end to end.
    public struct SeveralFacts: Hashable, Sendable {
        public var vertices: Int
        public var edges: Int
        public var faces: Int
        public var length: Double
        /// How many of the faces are rounds, bevels and the patches where
        /// they meet.
        public var rounds = 0
        /// What every edge picked is when they are all softened and picked
        /// whole: "rounds", "bevels", or "softened edges" for some of each.
        public var softened: String?
    }

    public enum Facts: Hashable, Sendable {
        case face(FaceFacts)
        case edge(EdgeFacts)
        case vertex(VertexFacts)
        case several(SeveralFacts)
        case model(ModelFacts)
    }

    /// The size a person types into.
    public enum Dimension: String, CaseIterable, Sendable {
        case width, height, depth, length
    }

    // MARK: Names

    /// Every upright or level face's name, by the way it looks; the second
    /// face looking the same way is "Front 2", counted in the order the faces
    /// were made. A slanted or round face has none.
    public static func faceNames(_ body: ModelerBody) -> [Int: String] {
        // A whole model's parts are each numbered in a block of their own,
        // and counted by themselves, as one open by itself is.
        struct Counted: Hashable { var side: Side, part: Int }
        var count: [Counted: Int] = [:]
        var names: [Int: String] = [:]
        for id in body.faces.keys.sorted() {
            guard let side = side(of: id, in: body) else { continue }
            let counted = Counted(side: side, part: id / ModelerAssembly.block)
            let n = (count[counted] ?? 0) + 1
            count[counted] = n
            names[id] = n == 1 ? side.title : "\(side.title) \(n)"
        }
        return names
    }

    static func side(of face: Int, in body: ModelerBody) -> Side? {
        guard case .plane(let p)? = body.faces[face]?.surface else { return nil }
        return Side(normal: p.normal)
    }

    /// The edges a face's loops run along.
    public static func edges(of face: Int, in body: ModelerBody) -> Set<Int> {
        Set(body.faces[face]?.loops.flatMap { $0.map(\.edge) } ?? [])
    }

    /// The faces an edge bounds.
    static func faces(of edge: Int, in body: ModelerBody) -> [Int] {
        body.faces.keys.sorted().filter { edges(of: $0, in: body).contains(edge) }
    }

    /// An edge's name: Ridge where two slanted faces meet at a level top,
    /// else the two faces it joins ("Top and Front"), else none.
    static func edgeName(_ edge: Int, in body: ModelerBody, names: [Int: String]) -> String? {
        let pair = faces(of: edge, in: body)
        guard pair.count == 2, let e = body.edges[edge] else { return nil }
        let a = body.position(e.start), b = body.position(e.end)
        if names[pair[0]] == nil, names[pair[1]] == nil, abs(a.y - b.y) < 1e-6,
           pair.allSatisfy({ isBelow(face: $0, edgeAt: a.y, in: body) }) {
            return "Ridge"
        }
        let order = Side.allCases
        let named = pair.compactMap { id in names[id].map { (id, $0) } }
        guard named.count == 2 else { return nil }
        let sorted = named.sorted { l, r in
            let ls = side(of: l.0, in: body).flatMap { order.firstIndex(of: $0) } ?? 0
            let rs = side(of: r.0, in: body).flatMap { order.firstIndex(of: $0) } ?? 0
            return ls == rs ? l.0 < r.0 : ls < rs
        }
        return "\(sorted[0].1) and \(sorted[1].1)"
    }

    /// A slanted face lying under a level edge: it leans up to it.
    static func isBelow(face: Int, edgeAt y: Double, in body: ModelerBody) -> Bool {
        guard case .plane(let p)? = body.faces[face]?.surface, abs(p.normal.y) > 1e-6, abs(p.normal.y) < 1 - square,
              let outline = body.outline(of: face) else { return false }
        return p.normal.y > 0 && outline.allSatisfy { $0.y <= y + 1e-6 }
    }

    // MARK: Facts

    /// What `pick` is in `body`: a face's, an edge's or the model's facts. A
    /// pick that is gone reads as nothing picked.
    /// Faces and edges read as they are drawn, cut back where they meet a
    /// round; `soft` is the rounds as built, when the caller has them.
    public static func facts(of pick: ModelerPick?, in body: ModelerBody, soft: ModelerSoftened? = nil) -> Facts {
        switch pick {
        case .face(let id)?:
            if let facts = faceFacts(id, in: body, soft: soft) { return .face(facts) }
        case .edge(let id)?:
            if let facts = edgeFacts(id, in: body, soft: soft) { return .edge(facts) }
        case .vertex(let id)?:
            if let v = body.vertices[id] { return .vertex(VertexFacts(id: id, position: v.position)) }
        case .roundPoint(let point)?:
            if let softening = body.softening(of: point.edge), let p = body.seenSoft(soft)?.place(of: point, in: body) {
                return .vertex(VertexFacts(id: point.corner, position: p, name: "End of \(softening.word)"))
            }
        case nil:
            break
        }
        let (lo, hi) = body.bounds() ?? (.zero, .zero)
        return .model(ModelFacts(faces: body.faces.count, surfaces: body.skins?.count ?? 0,
                                 smooth: body.cages?.count ?? 0,
                                 pieces: (body.sweeps?.count ?? 0) + (body.sculpts?.count ?? 0), width: hi.x - lo.x, depth: hi.z - lo.z, height: hi.y - lo.y))
    }

    /// What several picks are: one alone reads as itself, more as how many
    /// of each.
    public static func facts(of picks: [ModelerPick], in body: ModelerBody, soft given: ModelerSoftened? = nil) -> Facts {
        let soft = picks.isEmpty ? nil : body.seenSoft(given)
        guard picks.count > 1 else { return facts(of: picks.first, in: body, soft: soft) }
        let count = ModelerPickCount(picks)
        var length = 0.0
        for case .edge(let id) in picks { length += edgeFacts(id, in: body, soft: soft)?.length ?? 0 }
        return .several(SeveralFacts(vertices: count.vertices, edges: count.edges, faces: count.faces, length: length))
    }

    /// "4 edges", "1 face, 4 edges".
    public static func countText(_ facts: SeveralFacts) -> String {
        func n(_ k: Int, _ one: String, _ many: String) -> String? { k == 0 ? nil : "\(k) \(k == 1 ? one : many)" }
        return [n(facts.faces, "face", "faces"), facts.softened.map { "\(facts.edges) \($0)" } ?? n(facts.edges, "edge", "edges"), n(facts.vertices, "point", "points")]
            .compactMap { $0 }.joined(separator: ", ")
    }

    /// "4 edges" for what is picked on the body drawn; "nothing" for none.
    public static func countText(_ picks: [ModelerPick], parts: [ModelerPick: Set<ModelerSoftPart>], in picker: ModelerPicker,
                                 mode: ModelerPickKind? = nil) -> String {
        let text = countText(several(picker.seen(picks, parts: parts), in: picker, mode: mode))
        return text.isEmpty ? "nothing" : text
    }

    /// Several things picked, counted as they are drawn: a round's surface is
    /// a face, each of its lines an edge, a patch where rounds meet one face.
    /// With only edges to pick, a round clicked on its surface is the edge it
    /// stands for.
    static func several(_ seen: [ModelerSeen], in picker: ModelerPicker, mode: ModelerPickKind? = nil) -> SeveralFacts {
        var out = SeveralFacts(vertices: 0, edges: 0, faces: 0, length: 0), patches: Set<Int> = []
        var whole: [ModelerSoftening.Shape] = []
        for one in seen {
            if case (.edge(let id), .round?) = (one.pick, one.part), mode == .edge, let its = picker.body.softening(of: id) {
                // The round from the middle of one end curve to the other's.
                let middles = picker.seenLines.filter { if case .end(id, _) = $0.part { true } else { false } }.map(\.middle)
                out.edges += 1
                out.length += middles.count == 2 ? (middles[1] - middles[0]).length : 0
                whole.append(its.shape)
                continue
            }
            switch (one.pick, one.part) {
            case (.face, _): out.faces += 1
            case (.edge, .round?) where mode != .edge: out.rounds += 1
            case (.edge, .corner(let v)?) where mode != .edge: patches.insert(v)
            case (.edge(let id), let part):
                out.edges += 1
                out.length += part.flatMap { picker.lineIndex[$0] }.map { picker.seenLines[$0].length }
                    ?? edgeFacts(id, in: picker.body, soft: picker.soft)?.length ?? 0
            case (.vertex, _), (.roundPoint, _): out.vertices += 1
            }
        }
        out.rounds += patches.count
        out.faces += out.rounds
        if let first = whole.first, whole.count == out.edges, out.edges > 1 {
            out.softened = whole.allSatisfy { $0 == first } ? "\(first.rawValue)s" : "softened edges"
        }
        return out
    }

    /// A point as the panel reads it, in the axes' order: "0, 4, 2.6 m".
    public static func pointText(_ p: Vec3, _ units: ModelerUnits = ModelerUnits()) -> String {
        units.words([p.x, p.z, p.y], separator: ", ")
    }

    static func faceFacts(_ id: Int, in body: ModelerBody, soft: ModelerSoftened? = nil) -> FaceFacts? {
        guard let face = body.faces[id] else { return nil }
        guard case .plane(let p) = face.surface else {
            let read = ModelerRead(body).faces.first { $0.id == id }
            return FaceFacts(id: id, name: faceNames(body)[id], width: read?.size.first ?? 0,
                             height: read?.size.dropFirst().first ?? 0, area: body.area(of: id), slope: nil, isFlat: false)
        }
        // As it is seen: a round takes its strip off the face.
        let triangles = body.seenSoft(soft).flatMap { ModelerBody.seenFaceTriangles($0)[id] }
            ?? body.faceTriangles(id, face, detail: .standard)
        let (across, up) = p.drawingAxes
        let points = triangles.flatMap { [$0.0, $0.1, $0.2] }
        var slope: Double?
        if Side(normal: p.normal) == nil { slope = acos(min(1, abs(p.normal.normalized.y))) * 180 / .pi }
        return FaceFacts(id: id, name: faceNames(body)[id], width: extent(points, along: across), height: extent(points, along: up),
                         area: triangles.reduce(0) { $0 + ($1.1 - $1.0).cross($1.2 - $1.0).length / 2 }, slope: slope, isFlat: true)
    }

    static func extent(_ points: [Vec3], along axis: Vec3) -> Double {
        let ds = points.map { $0.dot(axis) }
        return (ds.max() ?? 0) - (ds.min() ?? 0)
    }

    static func edgeFacts(_ id: Int, in body: ModelerBody, soft: ModelerSoftened? = nil) -> EdgeFacts? {
        guard let edge = body.edges[id] else { return nil }
        let straight: Bool
        if case .line = edge.curve { straight = true } else { straight = false }
        // An edge that ends at a round is drawn cut back to it.
        let drawn = straight ? body.seenSoft(soft)?.pieces.first { $0.part == .edge(id) }?.points : nil
        let points = drawn ?? body.points(ofEdge: id)
        var length = 0.0
        for i in points.indices.dropFirst() { length += (points[i] - points[i - 1]).length }
        return EdgeFacts(id: id, name: edgeName(id, in: body, names: faceNames(body)), length: length,
                         start: drawn?.first ?? body.position(edge.start), end: drawn?.last ?? body.position(edge.end), isStraight: straight)
    }

    // MARK: Keeping the pick across an edit

    /// The face or edge in `new` that `pick` in `old` became. A push can
    /// make a stretched edge again under a new number, so an edge that is
    /// gone is found along its old line (the longest straight edge lying on
    /// it and overlapping where it was), and a face that is gone on its old
    /// plane. Nil when nothing is there any more.
    public static func following(_ pick: ModelerPick, from old: ModelerBody, to new: ModelerBody) -> ModelerPick? {
        switch pick {
        case .vertex(let id):
            if new.vertices[id] != nil { return pick }
            guard let p = old.vertices[id]?.position else { return nil }
            return new.vertices.keys.sorted().first { (new.vertices[$0]?.position ?? .zero) == p }.map { .vertex($0) }
        case .roundPoint(let point):
            // Its place on the new body is looked for once that is drawn
            // (`ModelerSession.settlePicks`).
            return new.vertices[point.corner] != nil ? pick : nil
        case .face(let id):
            if new.faces[id] != nil { return pick }
            guard case .plane(let p)? = old.faces[id]?.surface else { return nil }
            let same = new.faces.keys.sorted().first { fid in
                guard case .plane(let q)? = new.faces[fid]?.surface else { return false }
                return q.normal.dot(p.normal) > 1 - square && abs(q.distance(to: p.origin)) < 1e-6
            }
            return same.map { .face($0) }
        case .edge(let id):
            if new.edges[id] != nil { return pick }
            guard let e = old.edges[id], case .line = e.curve else { return nil }
            let a = old.position(e.start), b = old.position(e.end)
            let d = (b - a).normalized
            func onLine(_ p: Vec3) -> Bool { ((p - a) - d * (p - a).dot(d)).length < 1e-6 }
            var best: (id: Int, length: Double)?
            for (eid, edge) in new.edges {
                guard case .line = edge.curve else { continue }
                let p = new.position(edge.start), q = new.position(edge.end)
                guard onLine(p), onLine(q) else { continue }
                let lo = min((p - a).dot(d), (q - a).dot(d)), hi = max((p - a).dot(d), (q - a).dot(d))
                let reach = (b - a).length
                guard hi > 1e-6, lo < reach - 1e-6 else { continue }
                let length = hi - lo
                if best.map({ length > $0.length || (length == $0.length && eid < $0.id) }) ?? true {
                    best = (eid, length)
                }
            }
            return best.map { .edge($0.id) }
        }
    }

    // MARK: In words

    /// An edge's two ends as the panel reads them, in the axes' order (red,
    /// green, blue: x, z, then up): "0, 4, 2.6 → 5, 4, 2.6 m".
    public static func endsText(_ edge: EdgeFacts, _ units: ModelerUnits = ModelerUnits()) -> String {
        let (a, b) = (edge.start, edge.end)
        return units.words([[a.x, a.z, a.y], [b.x, b.z, b.y]], separator: ", ", between: " → ")
    }

    /// An area: "13 m²".
    public static func areaText(_ squareMetres: Double, _ units: ModelerUnits = ModelerUnits()) -> String {
        units.area(squareMetres)
    }

    /// A slope to the nearest degree: "29°".
    public static func slopeText(_ degrees: Double) -> String { "\(Int(degrees.rounded()))°" }

    // MARK: Typing a size

    /// The push-pull steps that make `dimension` of `pick` (nil: the whole
    /// model) `value` metres: the face beside it (or the end of an edge, or
    /// the model's far side) pushed out or in. Nil when there is nothing to
    /// do or no push reaches it; the steps are tried on a copy first, so
    /// steps handed back run.
    public static func steps(setting dimension: Dimension, to value: Double, of pick: ModelerPick?,
                             in body: ModelerBody) -> [ModelerStep]? {
        guard value.isFinite, value > ModelerBody.tolerance * 100 else { return nil }
        let tries: [(axis: Vec3, points: [Vec3], near: Set<Int>?)]
        switch (pick, dimension) {
        case (.face(let id)?, .width), (.face(let id)?, .height):
            guard case .plane(let p)? = body.faces[id]?.surface,
                  let outline = body.outline(of: id, detail: .standard) else { return nil }
            let (across, up) = p.drawingAxes
            let axis = dimension == .width ? across : up
            // The faces that share an edge with it: the walls of its width.
            let mine = edges(of: id, in: body)
            let near = Set(body.faces.keys.filter { $0 != id && !edges(of: $0, in: body).isDisjoint(with: mine) })
            tries = [(axis, outline, near)]
        case (.edge(let id)?, .length):
            guard let e = body.edges[id], case .line = e.curve else { return nil }
            let a = body.position(e.start), b = body.position(e.end)
            guard (b - a).length > ModelerBody.tolerance else { return nil }
            // The faces that meet the edge at an end, not along it.
            let ends: Set<Int> = [e.start, e.end]
            let near = Set(body.faces.keys.filter { fid in
                !edges(of: fid, in: body).contains(id) && edges(of: fid, in: body).contains { eid in
                    guard let other = body.edges[eid] else { return false }
                    return ends.contains(other.start) || ends.contains(other.end)
                }
            })
            tries = [((b - a).normalized, [a, b], near)]
        case (nil, .width), (nil, .height), (nil, .depth):
            guard let (lo, hi) = body.bounds() else { return nil }
            let axis = dimension == .width ? Vec3(1, 0, 0) : dimension == .depth ? Vec3(0, 0, 1) : Vec3(0, 1, 0)
            tries = [(axis, [lo, hi], nil)]
        default:
            return nil
        }
        // What the size reads now: the face or edge as it is seen, which a
        // round leaves shorter than from corner to corner.
        let shown = pick.flatMap { _ in reading(dimension, of: pick, in: body) }
        /// Whether `steps` run, and leave the pick reading the number typed:
        /// a wall pushed in under its roof runs and leaves the width alone.
        func lands(_ steps: [ModelerStep]) -> Bool {
            var trial = body
            guard (try? trial.run(steps)) != nil else { return false }
            let now = pick.flatMap { following($0, from: body, to: trial) }
            guard pick == nil || now != nil, let read = reading(dimension, of: now, in: trial) else { return false }
            return abs(read - value) < 1e-5 * max(1, value)
        }
        for t in tries {
            let along = t.points.map { $0.dot(t.axis) }
            guard let lo = along.min(), let hi = along.max() else { continue }
            let delta = value - (shown ?? hi - lo)
            guard abs(delta) > 1e-9 else { return nil }
            // The far side first, then the near one.
            for (sign, level) in [(1.0, hi), (-1.0, lo)] {
                let pushed = body.faces.keys.sorted().filter { fid in
                    if let near = t.near, !near.contains(fid) { return false }
                    guard case .plane(let p)? = body.faces[fid]?.surface else { return false }
                    return p.normal.normalized.dot(t.axis * sign) > 1 - square
                        && abs(p.origin.dot(t.axis) - level) < 1e-6
                }
                guard !pushed.isEmpty else { continue }
                let steps = pushed.map { ModelerStep.pushPull(.id($0), by: delta, newFace: false) }
                if lands(steps) { return steps }
            }
            // No face stands square to it (a roof's slanted edge): the
            // pick's own corners at that end move along it, alone or with
            // an edge that leaves them, taking what they are joined to.
            guard let pick else { continue }
            for (sign, level) in [(1.0, hi), (-1.0, lo)] {
                let corners = body.corners(of: [pick]).sorted().filter { abs(body.position($0).dot(t.axis) - level) < 1e-6 }
                guard !corners.isEmpty else { continue }
                let leaving = body.edges.keys.sorted().filter { id in
                    guard let e = body.edges[id], pick != .edge(id) else { return false }
                    return corners.contains(e.start) != corners.contains(e.end)
                }
                let motion = ModelerMotion.move(t.axis * (delta * sign))
                for moved in [corners.map { ModelerPick.vertex($0) }] + leaving.map({ [ModelerPick.edge($0)] + corners.map { .vertex($0) } }) {
                    let steps = [ModelerStep.transform(moved, motion)]
                    if lands(steps) { return steps }
                }
            }
        }
        return nil
    }
}

extension ModelerPickFacts {
    /// What the picks are, read off the body as it is drawn: an edge picked
    /// by a line of its round reads as that line (its own ends and length),
    /// by the round's strip as the round, never as the sharp corner the
    /// round replaced. Anything else reads as `facts(of:in:)` says.
    public static func facts(of picks: [ModelerPick], parts: [ModelerPick: Set<ModelerSoftPart>],
                             in picker: ModelerPicker, mode: ModelerPickKind? = nil) -> Facts {
        let body = picker.body
        guard let soft = picker.soft else { return facts(of: picks, in: body) }
        guard !picks.isEmpty else {
            // The model's faces as they are picked, its rounds among them.
            guard case .model(var model) = facts(of: nil, in: body) else { return facts(of: nil, in: body) }
            model.faces += soft.surfacesSeen.count
            return .model(model)
        }
        let seen = picker.seen(picks, parts: parts)
        guard seen.count == 1, let one = seen.first else { return .several(several(seen, in: picker, mode: mode)) }
        guard case .edge(let id) = one.pick, let part = one.part,
              let softening = body.softening(of: id) else { return facts(of: picks, in: body, soft: picker.soft) }
        let word = softening.word
        let lines = picker.seenLines
        switch part {
        case .side(_, let face):
            guard let line = lines.first(where: { $0.part == part }), let (a, b) = line.ends else { break }
            let side = faceNames(body)[face] ?? "Side"
            return .edge(EdgeFacts(id: id, name: "\(side) edge of \(word)", length: line.length, start: a, end: b,
                                   isStraight: false))
        case .end:
            guard let line = lines.first(where: { $0.part == part }), let (a, b) = line.ends else { break }
            return .edge(EdgeFacts(id: id, name: "End of \(word)", length: line.length, start: a, end: b, isStraight: false))
        case .rim:
            guard let line = lines.first(where: { $0.part == part }), let (a, b) = line.ends else { break }
            return .edge(EdgeFacts(id: id, name: "Edge of \(word)", length: line.length, start: a, end: b, isStraight: false))
        case .round, .corner:
            // The round from the middle of one end curve to the other's.
            let middles = lines.filter { if case .end(id, _) = $0.part { return true } else { return false } }.map(\.middle)
            guard middles.count == 2 else { break }
            return .edge(EdgeFacts(id: id, name: softening.shape.title, length: (middles[1] - middles[0]).length,
                                   start: middles[0], end: middles[1], isStraight: false, isSurface: mode != .edge))
        case .edge:
            break
        }
        return facts(of: picks, in: body, soft: picker.soft)
    }
}
