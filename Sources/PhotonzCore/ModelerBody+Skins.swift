import Foundation

// MARK: - Surfaces made from curves, in a body
//
// A body keeps its surfaces beside its faces, sweeps and cages
// (`ModelerBody.skins`, nil when none, so an older body stores the same
// bytes), each as the curves it was made from. The curves stay in
// `ModelerBody.paths`, so moving a point of one moves every surface made from
// it, and a change that would leave any of them impossible is refused whole.

/// Surfaces sewn together along the curves they share.
public struct ModelerSkinJoin: Hashable, Sendable {
    public var id: Int
    public var surfaces: [Int]
    /// No edge is left open: it is a solid.
    public var closed: Bool
    /// How much edge is still open, in metres.
    public var openLength: Double
    /// The box round what is open, to find it by; nil when closed.
    public var openAt: (Vec3, Vec3)? { lo.flatMap { l in hi.map { (l, $0) } } }
    var lo: Vec3?, hi: Vec3?
    public var volume: Double
}

/// The surfaces last worked out, kept by the curves they were made from: a
/// drag asks for the same ones to check, draw and measure them.
final class ModelerSkinCache: @unchecked Sendable {
    static let shared = ModelerSkinCache()

    /// Everything one surface is worked out from.
    struct Recipe: Hashable, Sendable {
        var id: Int
        var skin: ModelerSkin
        var paths: [Int: ModelerSweepPath]
        var from: [Recipe]

        func shifted(by s: Int) -> Recipe {
            Recipe(id: id + s, skin: skin.shifted(by: s), paths: Dictionary(paths.map { ($0.key + s, $0.value) }) { a, _ in a },
                   from: from.map { $0.shifted(by: s) })
        }
    }

    private let lock = NSLock()
    private var kept: [(recipe: Recipe, solved: ModelerSkinSolved, meshes: [(ModelerDetail, ModelerSkinMesh)])] = []
    private let size = 192

    func solved(_ r: Recipe) -> ModelerSkinSolved? {
        lock.lock()
        defer { lock.unlock() }
        guard let k = kept.lastIndex(where: { $0.recipe == r }) else { return nil }
        let hit = kept.remove(at: k)
        kept.append(hit)
        return hit.solved
    }

    func keep(_ r: Recipe, _ s: ModelerSkinSolved) {
        lock.lock()
        defer { lock.unlock() }
        kept.append((r, s, []))
        if kept.count > size { kept.removeFirst(kept.count - size) }
    }

    func mesh(_ s: ModelerSkinSolved, _ detail: ModelerDetail) -> ModelerSkinMesh {
        lock.lock()
        let hit = kept.last { $0.solved === s }?.meshes.first { $0.0 == detail }?.1
        lock.unlock()
        if let hit { return hit }
        let made = s.mesh(detail)
        lock.lock()
        if let k = kept.lastIndex(where: { $0.solved === s }) {
            kept[k].meshes.append((detail, made))
            if kept[k].meshes.count > 3 { kept[k].meshes.removeFirst() }
        }
        lock.unlock()
        return made
    }

    /// Joins sewn and measured, by the surfaces in them: a join is asked for
    /// by the drawing, the picking and the panel alike, many times a change.
    struct Sewn {
        var parts: [ModelerSkinSolved]
        var detail: ModelerDetail
        var meshes: [Int: ModelerSkinMesh]
        var join: ModelerSkinJoin
    }
    private var sewn: [Sewn] = []

    func join(_ id: Int, _ members: [Int], _ solved: [Int: ModelerSkinSolved], _ detail: ModelerDetail) -> Sewn {
        let parts = members.sorted().compactMap { solved[$0] }
        lock.lock()
        let hit = sewn.last { $0.detail == detail && $0.parts.count == parts.count && zip($0.parts, parts).allSatisfy { $0 === $1 } }
        lock.unlock()
        if var hit {
            hit.join.id = id
            hit.join.surfaces = members
            return hit
        }
        var meshes = Dictionary(parts.map { ($0.id, mesh($0, detail)) }) { a, _ in a }
        ModelerBody.sew(members, &meshes, size: parts.map(\.size).max() ?? 1)
        let made = Sewn(parts: parts, detail: detail, meshes: meshes, join: ModelerBody.measured(id, members, meshes))
        lock.lock()
        sewn.append(made)
        if sewn.count > 64 { sewn.removeFirst(sewn.count - 64) }
        lock.unlock()
        return made
    }
}

extension ModelerBody {

    // MARK: Working them out

    /// Every surface worked out, by id. Throws for the first that its curves
    /// no longer describe.
    func solvedSkins() throws -> [Int: ModelerSkinSolved] {
        var done: [Int: ModelerSkinSolved] = [:]
        var recipes: [Int: ModelerSkinCache.Recipe] = [:]
        var busy = Set<Int>()
        func solve(_ id: Int) throws {
            guard done[id] == nil, let skin = skins?[id] else { return }
            guard busy.insert(id).inserted else {
                throw skinRefusal("surface \(id) would hang on itself: two surfaces cannot each be matched to the other")
            }
            defer { busy.remove(id) }
            for other in skin.surfaces.sorted() {
                guard skins?[other] != nil else { throw skinRefusal("there is no surface \(other)") }
                try solve(other)
            }
            let recipe = ModelerSkinCache.Recipe(
                id: id, skin: skin, paths: (paths ?? [:]).filter { skin.paths.contains($0.key) },
                from: skin.surfaces.sorted().compactMap { recipes[$0] })
            recipes[id] = recipe
            if let hit = ModelerSkinCache.shared.solved(recipe) {
                done[id] = hit
                return
            }
            let made = try SkinBuilder(id: id, skin: skin, paths: recipe.paths, neighbours: done).solve()
            try made.trim(by: recipe.paths)
            ModelerSkinCache.shared.keep(recipe, made)
            done[id] = made
        }
        for id in (skins ?? [:]).keys.sorted() { try solve(id) }
        return done
    }

    /// Every surface as triangles, by id, joined ones all facing out.
    public func skinMeshes(detail: ModelerDetail = .standard) -> [(Int, ModelerSkinMesh)] {
        guard skins != nil, let solved = try? solvedSkins() else { return [] }
        var out = solved.mapValues { ModelerSkinCache.shared.mesh($0, detail) }
        for (id, members) in skinJoins ?? [:] {
            for (k, m) in ModelerSkinCache.shared.join(id, members, solved, detail).meshes { out[k] = m }
        }
        return out.keys.sorted().compactMap { id in out[id].map { (id, $0) } }
    }

    /// The surfaces of a join made one: edge points that are the same point
    /// put on it exactly, and each turned to face as its neighbours do, out
    /// when they close.
    static func sew(_ members: [Int], _ meshes: inout [Int: ModelerSkinMesh], size: Double) {
        let near = 3e-4 * max(size, 1e-9)
        struct Cell: Hashable { var x: Int, y: Int, z: Int }
        func cell(_ p: Vec3) -> Cell {
            Cell(x: Int((p.x / near).rounded(.down)), y: Int((p.y / near).rounded(.down)), z: Int((p.z / near).rounded(.down)))
        }
        var found: [Cell: [(Int, Vec3)]] = [:]
        var count = 0
        func weld(_ p: Vec3) -> (Int, Vec3) {
            let c = cell(p)
            for x in -1...1 { for y in -1...1 { for z in -1...1 {
                for (i, q) in found[Cell(x: c.x + x, y: c.y + y, z: c.z + z)] ?? [] where (q - p).length <= near { return (i, q) }
            } } }
            found[c, default: []].append((count, p))
            count += 1
            return (count - 1, p)
        }
        struct Way: Hashable { var a: Int, b: Int }
        var rims: [Int: [Way]] = [:]
        for id in members.sorted() {
            guard var m = meshes[id] else { continue }
            // Its open edges, by place rather than by corner (a crease has
            // two corners at one place).
            struct P: Hashable { var x: Double, y: Double, z: Double }
            var place: [P: Int] = [:]
            let at = m.positions.map { p -> Int in
                let key = P(x: p.x, y: p.y, z: p.z)
                if let i = place[key] { return i }
                place[key] = place.count
                return place.count - 1
            }
            var uses: [Way: (Int, Int)] = [:]
            for t in m.triangles {
                for (a, b) in [(t.0, t.1), (t.1, t.2), (t.2, t.0)] {
                    let w = Way(a: at[a], b: at[b])
                    if uses[Way(a: w.b, b: w.a)] != nil { uses[Way(a: w.b, b: w.a)] = nil } else { uses[w] = (a, b) }
                }
            }
            var to: [Int: (Int, Vec3)] = [:]
            var rim: [Way] = []
            for (w, (a, b)) in uses.sorted(by: { ($0.key.a, $0.key.b) < ($1.key.a, $1.key.b) }) {
                let p = to[w.a] ?? weld(m.positions[a]), q = to[w.b] ?? weld(m.positions[b])
                to[w.a] = p
                to[w.b] = q
                if p.0 != q.0 { rim.append(Way(a: p.0, b: q.0)) }
            }
            for i in m.positions.indices { if let q = to[at[i]] { m.positions[i] = q.1 } }
            rims[id] = rim
            meshes[id] = m
        }
        // Each turned to walk a shared edge the other way from its neighbour.
        var owner: [Way: [Int]] = [:]
        for (id, rim) in rims { for w in rim { owner[w, default: []].append(id) } }
        var turned: [Int: Bool] = [:]
        for first in members.sorted() where turned[first] == nil && meshes[first] != nil {
            turned[first] = false
            var queue = [first], piece = [first]
            while let id = queue.popLast() {
                for w in rims[id] ?? [] {
                    for other in owner[w] ?? [] where other != id && turned[other] == nil {
                        turned[other] = !(turned[id] ?? false)
                        queue.append(other)
                        piece.append(other)
                    }
                    for other in owner[Way(a: w.b, b: w.a)] ?? [] where other != id && turned[other] == nil {
                        turned[other] = turned[id]
                        queue.append(other)
                        piece.append(other)
                    }
                }
            }
            for id in piece where turned[id] == true { meshes[id] = meshes[id]?.turnedOver }
            // Facing out: what they hold is positive, read from their middle.
            let all = piece.compactMap { meshes[$0] }
            let n = Double(max(1, all.reduce(0) { $0 + $1.positions.count }))
            let mid = all.reduce(Vec3.zero) { $0 + $1.positions.reduce(Vec3.zero) { $0 + $1 } } / n
            var held = 0.0
            for m in all { for c in m.corners { held += (c.0 - mid).dot((c.1 - mid).cross(c.2 - mid)) } }
            if held < 0 { for id in piece { meshes[id] = meshes[id]?.turnedOver } }
        }
    }

    /// Each join as it stands: closed or not, and what it holds.
    public func joins(detail: ModelerDetail = .standard) -> [ModelerSkinJoin] {
        guard let joined = skinJoins, let solved = try? solvedSkins() else { return [] }
        return joined.keys.sorted().map { ModelerSkinCache.shared.join($0, joined[$0] ?? [], solved, detail).join }
    }

    static func measured(_ id: Int, _ members: [Int], _ meshes: [Int: ModelerSkinMesh]) -> ModelerSkinJoin {
        struct P: Hashable { var x: Double, y: Double, z: Double }
        struct Way: Hashable { var a: P, b: P }
        var uses: [Way: Int] = [:]
        var volume = 0.0
        for m in members.compactMap({ meshes[$0] }) {
            volume += m.volume
            func p(_ i: Int) -> P { P(x: m.positions[i].x, y: m.positions[i].y, z: m.positions[i].z) }
            for t in m.triangles {
                for (a, b) in [(t.0, t.1), (t.1, t.2), (t.2, t.0)] {
                    let w = Way(a: p(a), b: p(b)), back = Way(a: w.b, b: w.a)
                    guard w.a != w.b else { continue }
                    if let n = uses[back] { uses[back] = n == 1 ? nil : n - 1 } else { uses[w, default: 0] += 1 }
                }
            }
        }
        var open = 0.0
        var lo: Vec3?, hi: Vec3?
        for (w, n) in uses {
            let a = Vec3(w.a.x, w.a.y, w.a.z), b = Vec3(w.b.x, w.b.y, w.b.z)
            open += (b - a).length * Double(n)
            for p in [a, b] {
                lo = lo.map { Vec3(min($0.x, p.x), min($0.y, p.y), min($0.z, p.z)) } ?? p
                hi = hi.map { Vec3(max($0.x, p.x), max($0.y, p.y), max($0.z, p.z)) } ?? p
            }
        }
        return ModelerSkinJoin(id: id, surfaces: members, closed: uses.isEmpty, openLength: open, lo: lo, hi: hi,
                               volume: uses.isEmpty ? volume : 0)
    }

    func skinVolume(detail: ModelerDetail, leavingOut finished: Set<Int> = []) -> Double {
        skinJoins == nil ? 0 : joins(detail: detail).filter { !finished.contains($0.id) }.reduce(0) { $0 + $1.volume }
    }

    /// Paths a surface is made from or cut by, or a panel is cut along: drawn as lines, never filled
    /// as shapes of their own.
    public var skinPaths: Set<Int> { (skins ?? [:]).values.reduce(into: finishPaths) { $0.formUnion($1.paths) } }

    // MARK: Seams, measured

    /// How every pair of surfaces that share a curve really meets along it.
    public func skinSeams() -> [ModelerSkinSeam] {
        guard let solved = try? solvedSkins() else { return [] }
        var on: [ModelerSkin.Curve: Set<Int>] = [:]
        for (id, s) in solved {
            for side in s.sides where !side.collapsed { if let c = side.curve { on[c, default: []].insert(id) } }
            for k in s.inner { on[k.curve, default: []].insert(id) }
            for case .side(let other, let i) in s.skin.madeFrom { on[.side(surface: other, side: i), default: []].insert(other) }
        }
        var out: [ModelerSkinSeam] = []
        for (c, ids) in on where ids.count > 1 {
            let list = ids.sorted()
            for i in list.indices {
                for j in list.indices where j > i {
                    guard let a = solved[list[i]], let b = solved[list[j]], let m = Self.seam(c, a, b) else { continue }
                    out.append(ModelerSkinSeam(curve: c, surfaces: [a.id, b.id], angle: m.angle, curvature: m.curvature,
                                               corner: max(Self.corner(c, a, b), Self.corner(c, b, a))))
                }
            }
        }
        return out.sorted { ($0.surfaces[0], $0.surfaces[1], $0.curve.words) < ($1.surfaces[0], $1.surfaces[1], $1.curve.words) }
    }

    /// The steepest angle an edge of `x` next to the shared curve leaves `y`
    /// at.
    private static func corner(_ c: ModelerSkin.Curve, _ x: ModelerSkinSolved, _ y: ModelerSkinSolved) -> Double {
        switch x.domain {
        case .square, .polygon: break
        case .tube, .disk: return 0
        }
        var worst = 0.0
        let n = x.sides.count
        for (i, side) in x.sides.enumerated() where side.curve == c && !side.collapsed {
            for atEnd in [false, true] {
                let next = x.sides[(i + (atEnd ? 1 : n - 1)) % n]
                let t = atEnd != side.read.flip ? side.read.t1 : side.read.t0
                guard !next.collapsed, let q = y.place(of: c, t) else { continue }
                let way = atEnd ? next.read.point(1e-3) - next.read.point(0) : next.read.point(1 - 1e-3) - next.read.point(1)
                guard way.length > 0 else { continue }
                let off = abs(way.normalized.dot(y.firmJet(q.at.0, q.at.1).normal))
                worst = max(worst, asin(min(1, off)) * 180 / .pi)
            }
        }
        return worst
    }

    /// Read at 97 places between the ends, a hair in from the corners (a
    /// corner is where three surfaces may each have a say).
    private static func seam(_ c: ModelerSkin.Curve, _ a: ModelerSkinSolved, _ b: ModelerSkinSolved) -> (angle: Double, curvature: Double)? {
        var angle = 0.0
        var bends: [(Double, Double)] = []
        for k in 0...96 {
            let t = 0.02 + 0.96 * Double(k) / 96
            guard let p = a.place(of: c, t), let q = b.place(of: c, t) else { continue }
            let x = a.firmJet(p.at.0, p.at.1), y = b.firmJet(q.at.0, q.at.1)
            let n = x.normal
            var m = y.normal
            if n.dot(m) < 0 { m = m * -1 }
            let turn = ModelerCurveSampler.angle(n, m) * 180 / .pi
            angle = max(angle, turn)
            // Across the curve: square to it, in the surface.
            let p2 = a.place(of: c, min(1, t + 1e-4)) ?? p
            let step = a.jet(p2.at.0, p2.at.1).p - x.p
            guard step.length > 0 else { continue }
            let across = n.cross(step.normalized), acrossB = m.cross(step.normalized)
            bends.append((x.bend(along: across, normal: n), y.bend(along: acrossB, normal: m)))
        }
        guard !bends.isEmpty else { return nil }
        let most = bends.reduce(0) { max($0, abs($1.0), abs($1.1)) }
        // Nearly flat both sides is the same bend however the shares fall.
        let floor = max(most, 0.02 / max(a.size, 1e-9))
        let off = bends.reduce(0) { max($0, abs($1.0 - $1.1)) }
        return (angle, off / floor)
    }

    // MARK: Changing them

    /// An edge named by its surface and side read as the drawn curve it lies
    /// on, when it lies on one.
    func settled(_ c: ModelerSkin.Curve, _ solved: [Int: ModelerSkinSolved]) -> ModelerSkin.Curve {
        guard case .side(let s, let i) = c, let side = solved[s]?.sides, side.indices.contains(i), let on = side[i].curve else { return c }
        return on
    }

    /// Adds a surface, refused unless its curves describe one; returns its
    /// id.
    @discardableResult
    public mutating func addSkin(_ skin: ModelerSkin) throws -> Int {
        let id = newID()
        try setSkin(id, to: skin)
        return id
    }

    /// Changes a surface (its curves, its meetings, its trims); it and
    /// everything made from it must still be a surface.
    public mutating func setSkin(_ id: Int, to skin: ModelerSkin) throws {
        let saved = self
        do {
            let solved = skin.madeFrom.contains(where: { if case .side = $0 { true } else { false } }) || skin.seams != nil
                ? try solvedSkins() : [:]
            var skin = skin
            skin.curves = skin.curves.map { settled($0, solved) }
            skin.rails = skin.rails?.map { settled($0, solved) }
            skin.seams = skin.seams?.map { .init(curve: settled($0.curve, solved), surface: $0.surface, meeting: $0.meeting) }
            if skin.seams?.isEmpty == true { skin.seams = nil }
            if skin.trims?.isEmpty == true { skin.trims = nil }
            skins = (skins ?? [:]).merging([id: skin]) { $1 }
            _ = try solvedSkins()
        } catch {
            self = saved
            throw error
        }
    }

    /// Takes a surface away; one that others are made from or matched to
    /// stays.
    public mutating func removeSkin(_ id: Int) throws {
        guard skins?[id] != nil else { throw skinRefusal("there is no surface \(id)") }
        let needs = (skins ?? [:]).filter { $0.value.surfaces.contains(id) }.keys.sorted()
        guard needs.isEmpty else {
            throw skinRefusal("surface \(needs.map(String.init).joined(separator: ", ")) is made from or matched to it; take that away first")
        }
        skins?[id] = nil
        if skins?.isEmpty == true { skins = nil }
        for (j, members) in skinJoins ?? [:] where members.contains(id) {
            let left = members.filter { $0 != id }
            skinJoins?[j] = left.count > 1 ? left : nil
            for (k, b) in finishes?[j]?.blends ?? [:] where b.a == id || b.b == id { finishes?[j]?.blends?[k] = nil }
            if left.count < 2 { moveFinish(from: [j], to: left.first) }
        }
        dropFinish(id)
        if skinJoins?.isEmpty == true { skinJoins = nil }
    }

    /// Cuts a surface with a drawn curve.
    public mutating func trimSkin(_ id: Int, by trim: ModelerSkin.Trim) throws {
        guard var skin = skins?[id] else { throw skinRefusal("there is no surface \(id)") }
        guard paths?[trim.path] != nil else { throw skinRefusal("there is no drawn curve \(trim.path)") }
        skin.trims = (skin.trims ?? []) + [trim]
        try setSkin(id, to: skin)
    }

    /// Sews surfaces together where they share curves; surfaces already in a
    /// join bring it with them. Returns the join's id.
    @discardableResult
    public mutating func joinSkins(_ ids: [Int]) throws -> Int {
        var members = Set(ids)
        for id in ids where skins?[id] == nil { throw skinRefusal("there is no surface \(id)") }
        guard members.count >= 2 else { throw skinRefusal("a join takes two or more surfaces") }
        var were: [Int] = []
        for (j, m) in skinJoins ?? [:] where !members.isDisjoint(with: m) {
            members.formUnion(m)
            skinJoins?[j] = nil
            were.append(j)
        }
        let id = newID()
        skinJoins = (skinJoins ?? [:]).merging([id: members.sorted()]) { $1 }
        // What was cut or thickened before goes on being, as part of it.
        moveFinish(from: (were + members).sorted(), to: id)
        return id
    }

    /// Takes a join apart again; its surfaces stay.
    public mutating func unjoinSkins(_ id: Int) throws {
        guard skinJoins?[id] != nil else { throw skinRefusal("there is no join \(id)") }
        if let f = finishes?[id], !(f.cuts ?? [:]).isEmpty || !(f.blends ?? [:]).isEmpty {
            throw skinRefusal("join \(id) is cut into panels or softened along an edge; take that off first")
        }
        dropFinish(id)
        skinJoins?[id] = nil
        if skinJoins?.isEmpty == true { skinJoins = nil }
    }

    // MARK: Moving curves

    /// Moves point `k` of drawn path `id` (as its `anchors` count), with
    /// every other path's point at the same place, so curves that meet there
    /// go on meeting; every surface made from them follows, or nothing moves.
    public mutating func movePathPoint(_ id: Int, _ k: Int, by d: Vec3) throws {
        guard let path = paths?[id] else { throw ModelerError.noSuchEdge }
        let anchors = path.anchors
        guard anchors.indices.contains(k) else { throw skinRefusal("curve \(id) has points 0 to \(anchors.count - 1), not \(k)") }
        guard d.isFiniteVector else { throw ModelerError.zeroDistance }
        let at = anchors[k]
        let near = 1e-6 * max(1, ModelerSweepPath.extent(of: path.start, path.segments))
        var out = paths ?? [:]
        for (other, p) in out {
            var q = p
            for (j, a) in p.anchors.enumerated() where other == id ? j == k : (a - at).length <= near {
                q = q.moving(anchor: j, by: d)
            }
            out[other] = q
        }
        try takePaths(out)
    }

    /// Moves drawn curves whole, every point of another curve that lay on one
    /// of theirs going with it.
    public mutating func movePaths(_ ids: [Int], _ motion: ModelerMotion) throws {
        var out = paths ?? [:]
        var whole = Set(ids)
        // Everything a surface is made from moving is the surface moving, and
        // what it is cut along goes with it.
        for (t, f) in finishes ?? [:] {
            let mine = Set((skinJoins?[t] ?? [t]).flatMap { skins?[$0]?.paths ?? [] })
            if !mine.isEmpty, mine.isSubset(of: whole) { whole.formUnion(f.paths) }
        }
        var at: [Vec3] = []
        for id in whole.sorted() {
            guard let p = out[id] else { throw ModelerError.noSuchEdge }
            at += p.anchors
            out[id] = try p.moved(motion)
        }
        for (other, p) in out where !whole.contains(other) {
            let near = 1e-6 * max(1, ModelerSweepPath.extent(of: p.start, p.segments))
            var q = p
            for (j, a) in p.anchors.enumerated() where at.contains(where: { ($0 - a).length <= near }) {
                q = q.moving(anchor: j, by: motion.apply(a) - a)
            }
            out[other] = q
        }
        let saved = finishes
        for (t, f) in finishes ?? [:] {
            let mine = Set((skinJoins?[t] ?? [t]).flatMap { skins?[$0]?.paths ?? [] })
            if !mine.isEmpty, mine.isSubset(of: whole) { finishes?[t] = f.moved(motion) }
        }
        do { try takePaths(out) } catch {
            finishes = saved
            throw error
        }
    }

    /// Redraws path `id`; every surface made from it follows.
    public mutating func reshapePath(_ id: Int, to path: ModelerSweepPath) throws {
        guard paths?[id] != nil else { throw ModelerError.noSuchEdge }
        guard path.joints(detail: .coarse).points.count >= 2 else { throw ModelerError.tooFewCorners }
        try takePaths((paths ?? [:]).merging([id: path]) { $1 })
    }

    private mutating func takePaths(_ new: [Int: ModelerSweepPath]) throws {
        let saved = paths
        paths = new
        do { _ = try solvedSkins() } catch {
            paths = saved
            throw error
        }
    }
}
