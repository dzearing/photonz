import Foundation

// MARK: - Parts: a model built from pieces that never merge
//
// SketchUp's groups, the way the Layers list already groups pictures. A
// model's loose geometry is its `ModeledSolid.body`, exactly as before parts:
// drawing on a face cuts it, pushing a face grows the solid it belongs to,
// and two loose pieces that touch join. A PART is a body of its own, kept
// beside the loose one: nothing drawn or pushed in one ever changes another,
// so a wall standing on a floor stays a wall. Parts nest in groups, the same
// tree the Layers list draws (a row per part, a folder per group), and each
// can be hidden or locked; Option click on an eye shows one alone.
//
// Make Group (Cmd G) does both jobs SketchUp gives it. With geometry picked
// in the loose body, the pieces the pick belongs to leave the loose body and
// become a new part. With parts picked, they are wrapped in a group.
//
// A part's body is stored where it sits in the world, so a part is drawn,
// picked and measured exactly as the loose body is; moving a group moves the
// corners of every body in it. Copies of a component share ONE body (the
// same ref) and each stands where its own `place` puts it.
//
// Ids: every node has a UUID, so a part keeps its row, its name and its
// switches however the tree is rearranged.

/// Where a copy of a component stands: its shared body turned about the
/// upright by `turn` degrees (about the world origin), then moved by `offset`.
/// A part that is not a copy has no place: its body already stands in the
/// world.
public struct ModelerPartPlace: Hashable, Codable, Sendable {
    public var offset: Vec3
    /// Degrees about the upright (y), anticlockwise seen from above.
    public var turn: Double

    public init(offset: Vec3 = .zero, turn: Double = 0) {
        self.offset = offset
        self.turn = turn
    }

    public static let identity = ModelerPartPlace()

    public var isIdentity: Bool { offset.length < ModelerBody.tolerance && abs(turn) < 1e-12 }

    /// Where a point of the shared body lands in the world.
    public func apply(_ p: Vec3) -> Vec3 {
        ModelerMotion.rotate(centre: .zero, axis: Vec3(0, 1, 0), degrees: turn).apply(p) + offset
    }

    /// The motions that take the shared body to where this copy stands.
    public var motions: [ModelerMotion] {
        var out: [ModelerMotion] = []
        if abs(turn) > 1e-12 { out.append(.rotate(centre: .zero, axis: Vec3(0, 1, 0), degrees: turn)) }
        if offset.length > ModelerBody.tolerance { out.append(.move(offset)) }
        return out
    }
}

/// One row of a model's parts tree: a part (a body of its own) or a group of
/// rows. A group has `children`; a part has a `body`.
public struct ModelerPart: Hashable, Codable, Sendable, Identifiable {
    public let id: UUID
    public var name: String
    /// The part's own body in the store (`ModelerBody.stored()`); nil on a
    /// group.
    public var body: ModelRef?
    /// What a group holds, in list order (first is the top row); nil on a
    /// part.
    public var children: [ModelerPart]?
    /// Hidden by its eye. Nil is shown.
    public var hidden: Bool?
    /// Locked: shown, but nothing picks or changes it. Nil is unlocked.
    public var locked: Bool?
    /// The component this part is a copy of: every part carrying the same id
    /// shares one body, so changing one changes them all. Nil is a part of
    /// its own.
    public var component: UUID?
    /// Where a component's copy stands (`ModelerPartPlace`); nil is where its
    /// body says.
    public var place: ModelerPartPlace?
    /// What its keys turn and size it about (`ModelerPartKeys.swift`): a
    /// door's hinge. Nil is the middle of its bounds, upright, written here
    /// when it is first keyed.
    public var pivot: ModelerPartPivot?
    /// How far it stands swung open about its hinge, in degrees, as a person
    /// set it in the modelling view (`ModelerPartHinge.swift`): its bodies
    /// are turned that far. Nil is shut, as built.
    public var swing: Double?
    /// A plant grown in the part's body, which is the box it fills
    /// (`PlantGrowth.swift`): wherever the model is drawn the box is swapped
    /// for the plant. Nil is a part drawn as its body.
    public var plant: PlantSpec?
    /// A lamp built in the part's body, the box it fills, the same way
    /// (`LampFixture.swift`): its bulb lights the model under a sun and sky.
    public var lamp: LampSpec?

    public init(id: UUID = UUID(), name: String, body: ModelRef) {
        self.id = id
        self.name = name
        self.body = body
    }

    public init(id: UUID = UUID(), group name: String, children: [ModelerPart]) {
        self.id = id
        self.name = name
        self.children = children
    }

    public var isGroup: Bool { children != nil }
    public var isHidden: Bool { hidden == true }
    public var isLocked: Bool { locked == true }

    /// This row and every row inside it, depth first, top row first.
    public var selfAndDescendants: [ModelerPart] {
        [self] + (children ?? []).flatMap(\.selfAndDescendants)
    }
}

/// A model's parts tree and what can be done to it. Pure: bodies are named by
/// ref and read by the caller.
/// Where rows dragged in Layers are let go (`ModelerPartTree.drop`).
public enum ModelerPartDrop: Hashable, Sendable {
    /// Inside a group, at the top of its list.
    case into(UUID)
    case above(UUID)
    case below(UUID)
}

public struct ModelerPartTree: Hashable, Codable, Sendable {
    public var rows: [ModelerPart]

    public init(_ rows: [ModelerPart] = []) { self.rows = rows }

    public var isEmpty: Bool { rows.isEmpty }

    /// Every row, depth first, top row first.
    public var all: [ModelerPart] { rows.flatMap(\.selfAndDescendants) }

    /// Every part (not group), depth first.
    public var parts: [ModelerPart] { all.filter { !$0.isGroup } }

    public func node(_ id: UUID) -> ModelerPart? { all.first { $0.id == id } }

    /// The first row called `name`, ignoring case.
    public func node(named name: String) -> ModelerPart? {
        all.first { $0.name.compare(name, options: .caseInsensitive) == .orderedSame }
    }

    /// The indices from the top list down to `id`; nil when it is not here.
    public func path(of id: UUID) -> [Int]? {
        func find(_ list: [ModelerPart], _ prefix: [Int]) -> [Int]? {
            for (i, row) in list.enumerated() {
                if row.id == id { return prefix + [i] }
                if let kids = row.children, let p = find(kids, prefix + [i]) { return p }
            }
            return nil
        }
        return find(rows, [])
    }

    /// The group holding `id`; nil at the top or when it is not here.
    public func parent(of id: UUID) -> ModelerPart? {
        guard let p = path(of: id), p.count > 1 else { return nil }
        return node(atPath: Array(p.dropLast()))
    }

    /// The groups round `id`, outermost first.
    public func ancestors(of id: UUID) -> [ModelerPart] {
        guard let p = path(of: id) else { return [] }
        return (1..<max(p.count, 1)).compactMap { node(atPath: Array(p.prefix($0))) }
    }

    func node(atPath path: [Int]) -> ModelerPart? {
        var list = rows
        var found: ModelerPart?
        for i in path {
            guard list.indices.contains(i) else { return nil }
            found = list[i]
            list = list[i].children ?? []
        }
        return found
    }

    /// Whether `id` is drawn: neither it nor any group round it is hidden.
    public func isShown(_ id: UUID) -> Bool {
        guard let n = node(id), !n.isHidden else { return false }
        return !ancestors(of: id).contains { $0.isHidden }
    }

    /// Whether `id` can be changed: neither it nor any group round it is
    /// locked.
    public func isEditable(_ id: UUID) -> Bool {
        guard let n = node(id), !n.isLocked else { return false }
        return !ancestors(of: id).contains { $0.isLocked }
    }

    /// The parts drawn, depth first.
    public var shownParts: [ModelerPart] { parts.filter { isShown($0.id) } }

    /// The parts inside `id` (itself when it is a part).
    public func parts(in id: UUID) -> [ModelerPart] {
        node(id)?.selfAndDescendants.filter { !$0.isGroup } ?? []
    }

    // MARK: Changing it

    /// Changes the row `id` in place. False when it is not here.
    @discardableResult
    public mutating func update(_ id: UUID, _ change: (inout ModelerPart) -> Void) -> Bool {
        func walk(_ list: inout [ModelerPart]) -> Bool {
            for i in list.indices {
                if list[i].id == id { change(&list[i]); return true }
                if var kids = list[i].children {
                    if walk(&kids) { list[i].children = kids; return true }
                }
            }
            return false
        }
        return walk(&rows)
    }

    /// Takes the row `id` out of the tree and hands it back.
    @discardableResult
    public mutating func remove(_ id: UUID) -> ModelerPart? {
        func walk(_ list: inout [ModelerPart]) -> ModelerPart? {
            if let i = list.firstIndex(where: { $0.id == id }) { return list.remove(at: i) }
            for i in list.indices {
                guard var kids = list[i].children else { continue }
                if let found = walk(&kids) { list[i].children = kids; return found }
            }
            return nil
        }
        return walk(&rows)
    }

    /// Puts `row` at the top of `group`'s list, or of the top list when nil.
    /// False when `group` is not a group here.
    @discardableResult
    public mutating func insert(_ row: ModelerPart, into group: UUID? = nil, at index: Int = 0) -> Bool {
        guard let group else {
            rows.insert(row, at: min(max(index, 0), rows.count))
            return true
        }
        guard node(group)?.isGroup == true else { return false }
        return update(group) { g in
            var kids = g.children ?? []
            kids.insert(row, at: min(max(index, 0), kids.count))
            g.children = kids
        }
    }

    /// Moves the rows `ids` into `group` (the top list when nil), in the
    /// order given, from `index` in its list (a row dragged in Layers, or an
    /// agent's regroup). False, and nothing changes, when one is missing or
    /// `group` is one of them or inside one.
    @discardableResult
    public mutating func move(_ ids: [UUID], into group: UUID?, at index: Int = 0) -> Bool {
        var seen = Set<UUID>()
        let ids = ids.filter { seen.insert($0).inserted }
        guard !ids.isEmpty, ids.allSatisfy({ node($0) != nil }) else { return false }
        if let group {
            guard node(group)?.isGroup == true else { return false }
            for id in ids where node(id)?.selfAndDescendants.contains(where: { $0.id == group }) ?? true { return false }
        }
        var next = self
        var taken: [ModelerPart] = []
        for id in ids {
            // A row inside another row being moved goes with it.
            if next.node(id) == nil { continue }
            guard let row = next.remove(id) else { return false }
            taken.append(row)
        }
        let room = group.map { next.node($0)?.children?.count ?? 0 } ?? next.rows.count
        let at = min(max(index, 0), room)
        for (i, row) in taken.enumerated() where !next.insert(row, into: group, at: at + i) { return false }
        self = next
        return true
    }

    /// Rows dropped in Layers at `spot`: inside a group (at its top), or
    /// above or below a row in that row's list. False, and nothing changes,
    /// when the spot is one of them, inside one, or a part to drop into.
    @discardableResult
    public mutating func drop(_ ids: [UUID], at spot: ModelerPartDrop) -> Bool {
        let moving = Set(ids)
        func inside(_ id: UUID) -> Bool {
            moving.contains(id) || ancestors(of: id).contains { moving.contains($0.id) }
        }
        switch spot {
        case .into(let g):
            guard node(g)?.isGroup == true, !inside(g) else { return false }
            return move(ids, into: g, at: 0)
        case .above(let r), .below(let r):
            guard !inside(r), let at = path(of: r)?.last else { return false }
            let parentID = parent(of: r)?.id
            let list = parentID.flatMap { node($0)?.children } ?? rows
            // Rows leaving the same list from above it move it up.
            let leaving = list.prefix(at).filter { moving.contains($0.id) }.count
            var index = at - leaving
            if case .below = spot { index += 1 }
            return move(ids, into: parentID, at: index)
        }
    }

    /// Wraps the rows `ids` in a new group named `name`, where the first of
    /// them stood. Only rows sharing that first row's list join (the Layers
    /// list's rule, `canGroup`); nil when fewer than one would.
    @discardableResult
    public mutating func group(_ ids: [UUID], name: String) -> UUID? {
        let paths = ids.compactMap { id in path(of: id).map { (id, $0) } }
        guard let anchor = paths.min(by: { a, b in
            a.1.count != b.1.count ? a.1.count < b.1.count : a.1.lexicographicallyPrecedes(b.1)
        }) else { return nil }
        let parentPath = Array(anchor.1.dropLast())
        let siblings = parentPath.isEmpty ? rows : (node(atPath: parentPath)?.children ?? [])
        let joining = siblings.enumerated().filter { _, row in ids.contains(row.id) }
        guard let first = joining.first?.offset else { return nil }
        let parentID = parentPath.isEmpty ? nil : node(atPath: parentPath)?.id
        let members = joining.map(\.element)
        for m in members { remove(m.id) }
        let made = ModelerPart(group: name, children: members)
        insert(made, into: parentID, at: first)
        return made.id
    }

    /// Takes the group `id` apart: its rows go back where it stood. Returns
    /// their ids; empty when `id` is no group.
    @discardableResult
    public mutating func ungroup(_ id: UUID) -> [UUID] {
        guard let g = node(id), let kids = g.children, let p = path(of: id) else { return [] }
        let parentID = parent(of: id)?.id
        let at = p.last ?? 0
        remove(id)
        for (i, kid) in kids.enumerated() { insert(kid, into: parentID, at: at + i) }
        return kids.map(\.id)
    }

    public mutating func rename(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        update(id) { $0.name = trimmed }
    }

    public mutating func setHidden(_ id: UUID, _ hidden: Bool) {
        update(id) { $0.hidden = hidden ? true : nil }
    }

    public mutating func setLocked(_ id: UUID, _ locked: Bool) {
        update(id) { $0.locked = locked ? true : nil }
    }

    /// Whether `id` is shown alone: it, the groups round it and everything in
    /// it are shown, and every other row is hidden.
    public func isSolo(_ id: UUID) -> Bool {
        guard node(id) != nil else { return false }
        let keep = Set([id] + ancestors(of: id).map(\.id) + (node(id)?.selfAndDescendants.map(\.id) ?? []))
        return all.allSatisfy { keep.contains($0.id) ? !$0.isHidden : !isShown($0.id) }
    }

    /// Option click on an eye, as in Photoshop: shows `id` alone, or, when it
    /// already is, shows every row again.
    public mutating func solo(_ id: UUID) {
        guard let target = node(id) else { return }
        if isSolo(id) {
            for row in all { setHidden(row.id, false) }
            return
        }
        let keep = Set([id] + ancestors(of: id).map(\.id) + target.selfAndDescendants.map(\.id))
        // Each row outside is hidden at the outermost level it can be: a
        // sibling of the path, not every part inside it.
        var hide: [UUID] = []
        func walk(_ list: [ModelerPart]) {
            for row in list {
                if keep.contains(row.id) {
                    if row.id != id, let kids = row.children { walk(kids) }
                } else {
                    hide.append(row.id)
                }
            }
        }
        walk(rows)
        for row in all { setHidden(row.id, false) }
        for h in hide { setHidden(h, true) }
    }

    /// A name no row is using yet: "Part", then "Part 2"...
    public func freshName(_ base: String) -> String {
        let taken = Set(all.map { $0.name.lowercased() })
        if !taken.contains(base.lowercased()) { return base }
        var n = 2
        while taken.contains("\(base) \(n)".lowercased()) { n += 1 }
        return "\(base) \(n)"
    }

    /// The parts that are copies of `component`.
    public func copies(of component: UUID) -> [ModelerPart] {
        parts.filter { $0.component == component }
    }

    /// Points every copy of `component` at `body`: what changing one copy
    /// does to them all.
    public mutating func setComponentBody(_ component: UUID, to body: ModelRef) {
        for copy in copies(of: component) { update(copy.id) { $0.body = body } }
    }
}

extension ModeledSolid {
    /// The parts tree, empty when the model has none.
    public var partTree: ModelerPartTree {
        get { ModelerPartTree(parts ?? []) }
        set { parts = newValue.isEmpty ? nil : newValue.rows }
    }

    /// The same with every part, or the loose body, that `old` was now `new`.
    public func replacing(_ old: ModelRef, with new: ModelRef) -> ModeledSolid {
        var out = self
        if out.body == old { out.body = new }
        var tree = partTree
        for part in tree.all where part.body == old { tree.update(part.id) { $0.body = new } }
        if tree != partTree { out.partTree = tree }
        return out
    }
}

// MARK: - Bodies apart and together

extension ModelerBody {

    /// This body and `other` side by side in one, joined nowhere: `other`'s
    /// ids are moved past this body's, so every face, edge and corner of both
    /// is kept exactly as it was. What the model's picture and its file are
    /// made from when it has parts.
    public func placing(_ other: ModelerBody) -> ModelerBody {
        let shift = nextID - 1
        var out = self
        for (id, v) in other.vertices { out.vertices[id + shift] = v }
        for (id, e) in other.edges {
            out.edges[id + shift] = Edge(curve: e.curve, start: e.start + shift, end: e.end + shift)
        }
        for (id, f) in other.faces {
            out.faces[id + shift] = Face(surface: f.surface, loops: f.loops.map { loop in
                loop.map { Coedge(edge: $0.edge + shift, forward: $0.forward) }
            })
        }
        if let s = other.sweeps, !s.isEmpty {
            var list = out.sweeps ?? [:]
            for (id, sweep) in s { list[id + shift] = sweep }
            out.sweeps = list
        }
        if let s = other.paths, !s.isEmpty {
            var list = out.paths ?? [:]
            for (id, path) in s { list[id + shift] = path }
            out.paths = list
        }
        if let s = other.cages, !s.isEmpty {
            var list = out.cages ?? [:]
            for (id, cage) in s { list[id + shift] = cage }
            out.cages = list
        }
        if let s = other.sculpts, !s.isEmpty {
            var list = out.sculpts ?? [:]
            for (id, sculpt) in s { list[id + shift] = sculpt }
            out.sculpts = list
        }
        if let s = other.skins, !s.isEmpty {
            var list = out.skins ?? [:]
            for (id, skin) in s { list[id + shift] = skin.shifted(by: shift) }
            out.skins = list
        }
        if let s = other.skinJoins, !s.isEmpty {
            var list = out.skinJoins ?? [:]
            for (id, members) in s { list[id + shift] = members.map { $0 + shift } }
            out.skinJoins = list
        }
        if let f = other.finishes, !f.isEmpty {
            var list = out.finishes ?? [:]
            for (id, finish) in f { list[id + shift] = finish.shifted(by: shift) }
            out.finishes = list
        }
        if let s = other.softenings, !s.isEmpty {
            var list = out.softenings ?? [:]
            for (id, softening) in s { list[id + shift] = softening }
            out.softenings = list
        }
        if let loose = other.looseEdges, !loose.isEmpty { out.looseEdges = (out.looseEdges ?? []).union(loose.map { $0 + shift }) }
        for (id, name) in other.names ?? [:] where !(out.names ?? [:]).values.contains(name) { out.name(id + shift, name) }
        if let d = other.divisions, !d.isEmpty { out.divisions = (out.divisions ?? []) + d }
        out.nextID = shift + other.nextID
        return out
    }

    /// How far `placing` moves the ids of the body placed beside this one.
    public var placingShift: Int { nextID - 1 }

    /// Several bodies side by side in one (`placing`).
    public static func placed(_ bodies: [ModelerBody]) -> ModelerBody {
        bodies.reduce(ModelerBody()) { $0.placing($1) }
    }

    /// Whether the body holds anything at all: a face, a sweep, a path or a
    /// smooth object.
    public var isEmpty: Bool {
        faces.isEmpty && (sweeps ?? [:]).isEmpty && (paths ?? [:]).isEmpty && (cages ?? [:]).isEmpty && (skins ?? [:]).isEmpty && edges.isEmpty
            && (sculpts ?? [:]).isEmpty
    }

    /// The pieces `picks` belong to, taken out: what is left, and what was
    /// taken as a body of its own (same ids). A pick takes the whole piece it
    /// is joined to, so a face picked on a box takes the box, never a box
    /// with a hole in it. Nil when nothing is picked.
    public func takingPieces(of picks: [ModelerPick]) -> (left: ModelerBody, taken: ModelerBody)? {
        var vs = Set<Int>(), es = Set<Int>(), fs = Set<Int>()
        for pick in picks {
            let piece = ModelerPicking.connected(to: pick, in: self)
            vs.formUnion(piece.vertices)
            es.formUnion(piece.edges)
            fs.formUnion(piece.faces)
        }
        guard !vs.isEmpty || !fs.isEmpty else { return nil }
        var left = self, taken = self
        taken.vertices = vertices.filter { vs.contains($0.key) }
        taken.edges = edges.filter { es.contains($0.key) }
        taken.faces = faces.filter { fs.contains($0.key) }
        taken.sweeps = nil
        taken.paths = nil
        taken.cages = nil
        taken.sculpts = nil
        taken.skins = nil
        taken.skinJoins = nil
        taken.finishes = nil
        taken.names = nil
        taken.divisions = nil
        left.vertices = vertices.filter { !vs.contains($0.key) }
        left.edges = edges.filter { !es.contains($0.key) }
        left.faces = faces.filter { !fs.contains($0.key) }
        taken.softenings = softenings?.filter { es.contains($0.key) }
        left.softenings = softenings?.filter { !es.contains($0.key) }
        return (left, taken)
    }

    /// Everything in the body moved by `motion`: corners, edges and faces,
    /// its sweeps, paths and smooth objects (`ModelerWholeMotion.swift`);
    /// used to carry a part with its group and to stand a component copy
    /// where it stands. Throws, changing nothing, when something round
    /// cannot follow (a scale that is not the same every way across a
    /// circle, a sweep's shape or an arc in a path).
    public mutating func moveWhole(_ motion: ModelerMotion) throws {
        guard !motion.isNothing else { return }
        var out = self
        let curves = try curvesMoved(motion)
        try out.transformUnchecked(Set(vertices.keys), motion)
        out.sweeps = curves.sweeps
        out.paths = curves.paths
        out.cages = curves.cages
        out.skins = skins?.mapValues { $0.moved(motion) }
        out.sculpts = sculpts?.mapValues { $0.moved(motion) }
        out.finishes = finishes?.mapValues { $0.moved(motion) }
        self = out
    }
}

extension ModelerBody {
    /// A component's shared body where one copy of it stands.
    public func placed(at place: ModelerPartPlace?) throws -> ModelerBody {
        guard let place, !place.isIdentity else { return self }
        var out = self
        for m in place.motions { try out.moveWhole(m) }
        return out
    }

    /// A copy's body as it stands, taken back to the shared body: what an
    /// edit made in place is kept as.
    public func unplaced(from place: ModelerPartPlace?) throws -> ModelerBody {
        guard let place, !place.isIdentity else { return self }
        var out = self
        if place.offset.length > ModelerBody.tolerance { try out.moveWhole(.move(-place.offset)) }
        if abs(place.turn) > 1e-12 {
            try out.moveWhole(.rotate(centre: .zero, axis: Vec3(0, 1, 0), degrees: -place.turn))
        }
        return out
    }

    /// `other` beside this body with its ids moved up by `shift` (at least
    /// past this body's own): a part keeps the same face names in the
    /// model's file however the loose body grows.
    public func placing(_ other: ModelerBody, shift: Int) -> ModelerBody {
        var out = self
        let floor = nextID - 1
        if shift > floor { out.nextID = shift + 1 }
        return out.placing(other)
    }
}

/// A model's loose body and shown parts drawn together as one body, each
/// part's ids in a block of its own (`block`), so a face found in it names
/// the part it belongs to. What the model's picture and file are made from,
/// and, leaving out the part being worked on, what the modelling view draws
/// round it.
public struct ModelerAssembly: Sendable {
    /// Ids from `block` times (n + 1) up belong to the nth part of the tree.
    public static let block = 10_000_000

    /// Which part a drawn surface's name (`Face<id>`) belongs to: 0 for the
    /// loose body or any other name, else one more than its place in the tree.
    public static func partNumber(ofSurface name: String?) -> Int {
        guard let name, name.hasPrefix("Face"), let id = Int(name.dropFirst(4)) else { return 0 }
        return max(id / block, 0)
    }

    /// Those of the drawn surfaces `names` that belong to the parts numbered
    /// `parts` (`numbers(of:)`), whatever they are made of: a sculpt, a sweep
    /// and a smooth object have no faces, and are named by their own id.
    public static func surfaces(_ names: [String], ofParts parts: Set<Int>) -> Set<String> {
        guard !parts.isEmpty else { return [] }
        return Set(names.filter { name in
            let digits = name.drop { !$0.isNumber }.prefix { $0.isNumber }
            return Int(digits).map { $0 >= block && parts.contains($0 / block) } ?? false
        })
    }

    /// The numbers the parts `ids` have in a drawn surface's name.
    public func numbers(of ids: Set<UUID>) -> Set<Int> {
        Set(parts.indices.filter { ids.contains(parts[$0].id) }.map { $0 + 1 })
    }

    public let body: ModelerBody
    /// The tree's parts in order; a face's block indexes it.
    public let parts: [ModelerPart]

    /// Everything shown: the loose body unless `leavingOutLoose`, and every
    /// shown part but `leavingOut`, each where it stands. `bodies` reads a
    /// part's stored body; a part whose body cannot be read is left out.
    public init(loose: ModelerBody?, tree: ModelerPartTree, leavingOut: UUID? = nil,
                bodies: (ModelRef) -> ModelerBody?) {
        self.init(loose: loose, tree: tree, leaving: leavingOut.map { [$0] } ?? [], bodies: bodies)
    }

    /// The same, leaving out every part in `leaving` (parts being carried
    /// by Move, drawn with the worked body instead).
    public init(loose: ModelerBody?, tree: ModelerPartTree, leaving: Set<UUID>,
                bodies: (ModelRef) -> ModelerBody?) {
        let all = tree.parts
        var out = loose ?? ModelerBody()
        for (i, part) in all.enumerated() where !leaving.contains(part.id) && tree.isShown(part.id) {
            guard let ref = part.body, let stored = bodies(ref), let placed = try? stored.placed(at: part.place) else { continue }
            out = out.placing(placed, shift: Self.block * (i + 1))
        }
        body = out
        parts = all
    }

    /// The part a face, edge or corner id belongs to; nil for the loose body.
    public func part(owning id: Int) -> ModelerPart? {
        let n = id / Self.block - 1
        return parts.indices.contains(n) ? parts[n] : nil
    }
}
