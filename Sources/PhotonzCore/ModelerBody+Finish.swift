import Foundation

// MARK: - Panels, soft edges and thickness in a body

/// What was last worked out, so drawing, picking and measuring one change cut
/// it once. Bounded by what it holds and not by how many: a body of thirty
/// panels, each its own part, asks for all thirty at every change. About
/// 100 MB at the most.
final class ModelerFinishCache: @unchecked Sendable {
    static let shared = ModelerFinishCache()

    enum Source: Hashable, Sendable {
        case cage(ModelerCage, Int)
        case sweep(ModelerSweep)
        case skins([ModelerSkinCache.Recipe])
    }
    struct Key: Hashable, Sendable {
        var target: Int
        var source: Source
        var finish: ModelerFinish
        var paths: [Int: ModelerSweepPath]
        var detail: ModelerDetail

        /// How far its ids are moved up by standing among other parts
        /// (`ModelerAssembly`). What is kept is kept without it: a part added
        /// above this one, or this one drawn alone and then with the rest,
        /// is the same cut.
        var shift: Int { target / ModelerAssembly.block * ModelerAssembly.block }

        func moved(by s: Int) -> Key {
            guard s != 0 else { return self }
            var out = self
            out.target += s
            out.finish = finish.shifted(by: s)
            out.paths = Dictionary(paths.map { ($0.key + s, $0.value) }) { a, _ in a }
            if case .skins(let recipes) = source { out.source = .skins(recipes.map { $0.shifted(by: s) }) }
            return out
        }
    }
    private let lock = NSLock()
    private var kept: [(Key, Result<ModelerFinished, ModelerError>)] = []
    private static let most = 3_000_000
    private var held = 0
    private static func size(_ made: Result<ModelerFinished, ModelerError>) -> Int {
        (try? made.get())?.pieces.reduce(0) { $0 + $1.mesh.triangles.count } ?? 0
    }

    func read(_ key: Key, _ make: () throws -> ModelerFinished) throws -> ModelerFinished {
        let shift = key.shift, key = key.moved(by: -shift)
        lock.lock()
        if let k = kept.lastIndex(where: { $0.0 == key }) {
            let hit = kept.remove(at: k)
            kept.append(hit)
            lock.unlock()
            return try hit.1.get().shifted(by: shift)
        }
        lock.unlock()
        let made: Result<ModelerFinished, ModelerError>
        do { made = .success(try make()) } catch let e as ModelerError { made = .failure(e) }
        keep(key, made.map { $0.shifted(by: -shift) })
        return try made.get()
    }

    func letGo() {
        lock.lock()
        defer { lock.unlock() }
        (kept, held) = ([], 0)
    }

    func keep(_ key: Key, _ made: ModelerFinished) {
        let shift = key.shift
        keep(key.moved(by: -shift), .success(made.shifted(by: -shift)))
    }
    private func keep(_ key: Key, _ made: Result<ModelerFinished, ModelerError>) {
        lock.lock()
        defer { lock.unlock() }
        for k in kept.indices.reversed() where kept[k].0 == key { held -= Self.size(kept.remove(at: k).1) }
        kept.append((key, made))
        held += Self.size(made)
        while kept.count > 400 || (kept.count > 24 && held > Self.most) { held -= Self.size(kept.removeFirst().1) }
    }
}

/// The last few sheets as they were cut. Cutting is the slow part, and taking
/// a panel out, giving it a wall or cutting one more line all start from the
/// cuts already there.
final class ModelerCutCache: @unchecked Sendable {
    static let shared = ModelerCutCache()

    struct Key: Hashable, Sendable {
        var source: ModelerFinishCache.Source
        var cuts: [Int: ModelerFinish.Cut]
        var paths: [Int: ModelerSweepPath]
        var detail: ModelerDetail
    }
    /// A handful of megabytes each, so only the one being worked on and the
    /// one before are kept.
    private static let most = 2
    private let lock = NSLock()
    private var cut: [(Key, ModelerSheet, ModelerCutField)] = []
    private var fine: [(Key, ModelerSheet)] = []

    func known(_ key: Key) -> (ModelerSheet, ModelerCutField)? {
        lock.lock(); defer { lock.unlock() }
        return cut.last { $0.0 == key }.map { ($0.1, $0.2) }
    }

    func keep(_ key: Key, _ sheet: ModelerSheet, _ field: ModelerCutField) {
        lock.lock(); defer { lock.unlock() }
        cut.removeAll { $0.0 == key }
        cut = Array((cut + [(key, sheet, field)]).suffix(Self.most))
    }

    /// A sheet made fine beside the first of these cuts, and how many: what a
    /// body with fewer lines left, when the rest only come after them.
    func refined(_ key: Key, order: [Int]) -> (ModelerSheet, Int)? {
        lock.lock(); defer { lock.unlock() }
        return fine.filter { k, _ in
            k.source == key.source && k.detail == key.detail && Set(order.prefix(k.cuts.count)) == Set(k.cuts.keys)
                && k.cuts.allSatisfy { key.cuts[$0.key] == $0.value } && k.paths.allSatisfy { key.paths[$0.key] == $0.value }
        }.max { $0.0.cuts.count < $1.0.cuts.count }.map { ($0.1, $0.0.cuts.count) }
    }

    func letGo() {
        lock.lock(); defer { lock.unlock() }
        (cut, fine) = ([], [])
    }

    func keepRefined(_ key: Key, _ sheet: ModelerSheet) {
        lock.lock(); defer { lock.unlock() }
        fine.removeAll { $0.0 == key }
        fine = Array((fine + [(key, sheet)]).suffix(Self.most))
    }
}

extension ModelerBody {

    /// Everything worked out and kept for speed, let go when the Mac is short
    /// of memory; it is worked out again when next asked for.
    public static func letGoOfCaches() {
        ModelerFinishCache.shared.letGo()
        ModelerCutCache.shared.letGo()
        ModelerSweepMeshCache.shared.letGo()
    }

    /// The drawn curves panels are cut along.
    var finishPaths: Set<Int> { (finishes ?? [:]).values.reduce(into: Set()) { $0.formUnion($1.paths) } }

    /// The surfaces drawn as part of finished joins, and finished on their
    /// own.
    func finishedMembers(_ targets: Set<Int>) -> Set<Int> {
        targets.reduce(into: targets) { $0.formUnion(skinJoins?[$1] ?? []) }
    }

    /// What a piece's triangles are called, to dress them by.
    public func surfaceName(_ piece: ModelerPanelMesh, _ owner: Int) -> String {
        if piece.isPanel { return "Panel\(piece.id)" }
        if finishes?[piece.target]?.blends?[owner] != nil { return "Blend\(owner)" }
        if cages?[piece.target] != nil { return "Cage\(piece.target)" }
        return sweeps?[piece.target] != nil ? "Sweep\(piece.target)" : "Surface\(owner)"
    }

    // MARK: Working them out

    /// Every piece of everything cut or thickened. One that can no longer be
    /// worked out (its curve moved off the body) is left out, and so drawn
    /// whole: a body never vanishes for a cut that fails.
    public func finishedPieces(detail: ModelerDetail = .standard, cageLevel: ModelerCageLevel = .render) -> [ModelerPanelMesh] {
        (finishes ?? [:]).keys.sorted().flatMap { (try? finished($0, detail: detail, cageLevel: cageLevel))?.pieces ?? [] }
    }

    /// Something on it is cut or thickened, so its size is only known by
    /// making it: a second or more on a big smooth body.
    public var hasCuts: Bool { finishes?.isEmpty == false }

    /// Why a target's cuts cannot be worked out now, or nil.
    public func finishProblem(_ target: Int) -> String? {
        guard finishes?[target] != nil else { return nil }
        do { _ = try finished(target, detail: .standard) } catch ModelerError.wouldBreak(let why) { return why } catch { return "it cannot be worked out" }
        return nil
    }

    public func gaps() -> [ModelerGapMeasure] {
        (finishes ?? [:]).keys.sorted().flatMap { (try? finished($0, detail: .standard))?.gaps ?? [] }
    }

    func finished(_ target: Int, detail: ModelerDetail, cageLevel: ModelerCageLevel = .render) throws -> ModelerFinished {
        guard let finish = finishes?[target] else { return ModelerFinished() }
        let (source, whole, lines) = try sheet(of: target, detail: detail, cageLevel: cageLevel)
        let mine = (paths ?? [:]).filter { finish.paths.contains($0.key) }
        return try ModelerFinishCache.shared.read(.init(target: target, source: source, finish: finish, paths: mine, detail: detail)) {
            let rolled = try (finish.blends ?? [:]).sorted { $0.key < $1.key }.map { id, b -> ModelerEdgeBlend.Cut in
                let solved = try solvedSkins()
                guard let one = solved[b.a], let two = solved[b.b] else { throw skinRefusal("soft edge \(id) has lost a surface it was between") }
                return try b.rolled(id, one, two, edge: edgeCurve(b.curve, solved), detail: detail)
            }
            return try ModelerFinisher(target: target, finish: finish, paths: mine, detail: detail, source: source).run(whole, lines: lines(), blends: rolled)
        }
    }

    private func edgeCurve(_ c: ModelerSkin.Curve, _ solved: [Int: ModelerSkinSolved]) throws -> ModelerSkinCurve {
        switch c {
        case .path(let id): if let p = paths?[id], let c = ModelerSkinCurve(p) { return c }
        case .side(let s, let i): if let c = solved[s]?.edgeCurve(i) { return c }
        }
        throw skinRefusal("\(c.words) is gone")
    }

    /// What a target is drawn as before any of it, and what it is known by.
    private func sheet(of target: Int, detail: ModelerDetail, cageLevel: ModelerCageLevel) throws
        -> (ModelerFinishCache.Source, () throws -> ModelerSheet, () -> [[Vec3]]) {
        if let c = cages?[target] {
            let level: Int = switch cageLevel {
            case .view: c.viewLevel
            case .render: c.renderLevel
            case .level(let n): n
            }
            return (.cage(c, level), {
                var s = ModelerSheet()
                guard let m = try? c.mesh(level: level) else { throw skinRefusal("smooth object \(target) cannot be drawn") }
                s.add(positions: m.positions, normals: m.normals, uvs: [], triangles: m.triangles, owner: target)
                s.weld()
                return s
            }, { [] })
        }
        if let w = sweeps?[target] {
            return (.sweep(w), {
                var s = ModelerSheet()
                let m = try w.cachedMesh(detail: detail)
                s.add(positions: m.positions, normals: m.normals, uvs: m.uvs, triangles: m.triangles, owner: target)
                s.weld()
                return s
            }, { ((try? w.cachedMesh(detail: detail))?.edgeLines ?? []) })
        }
        let members = skinJoins?[target] ?? (skins?[target] != nil ? [target] : [])
        guard !members.isEmpty else { throw skinRefusal("there is no surface, smooth object or sweep \(target)") }
        let solved = try solvedSkins()
        let recipes = skinRecipes()
        return (.skins(members.compactMap { recipes[$0] }), {
            var s = ModelerSheet()
            let meshes = members.count == 1 ? Dictionary(members.compactMap { id in solved[id].map { (id, ModelerSkinCache.shared.mesh($0, detail)) } }) { a, _ in a }
                : ModelerSkinCache.shared.join(target, members, solved, detail).meshes
            for id in members.sorted() {
                guard let m = meshes[id] else { continue }
                s.add(positions: m.positions, normals: m.normals, uvs: m.uvs, triangles: m.triangles, owner: id)
            }
            s.weld()
            return s
        }, { members.flatMap { id in solved[id].map { ModelerSkinCache.shared.mesh($0, detail).edgeLines } ?? [] } })
    }

    /// What each surface is worked out from, to know it by.
    private func skinRecipes() -> [Int: ModelerSkinCache.Recipe] {
        var out: [Int: ModelerSkinCache.Recipe] = [:]
        func make(_ id: Int) -> ModelerSkinCache.Recipe? {
            if let r = out[id] { return r }
            guard let skin = skins?[id] else { return nil }
            let r = ModelerSkinCache.Recipe(id: id, skin: skin, paths: (paths ?? [:]).filter { skin.paths.contains($0.key) },
                                            from: skin.surfaces.sorted().compactMap(make))
            out[id] = r
            return r
        }
        for id in (skins ?? [:]).keys.sorted() { _ = make(id) }
        return out
    }

    // MARK: Changing them

    /// What a cut on `id` is kept on: the join a surface is part of, or the
    /// surface, smooth object or sweep itself.
    func finishTarget(_ id: Int) throws -> Int {
        if cages?[id] != nil || sweeps?[id] != nil || skinJoins?[id] != nil { return id }
        if skins?[id] != nil { return (skinJoins ?? [:]).first { $0.value.contains(id) }?.key ?? id }
        if let t = (finishes ?? [:]).first(where: { $0.value.panels?[id] != nil })?.key { return t }
        if faces[id] != nil {
            throw skinRefusal("face \(id) is part of a solid of flat faces: draw the line on the face to part it, or Make Smooth first to cut panels from it")
        }
        throw skinRefusal("there is no surface, smooth object or sweep \(id)")
    }

    /// The only thing here a cut can be made in.
    func onlyFinishable() -> Int? {
        let joined = Set((skinJoins ?? [:]).values.flatMap { $0 })
        let all = Array((cages ?? [:]).keys) + Array((sweeps ?? [:]).keys) + Array((skinJoins ?? [:]).keys)
            + (skins ?? [:]).keys.filter { !joined.contains($0) }
        return all.count == 1 ? all.first : nil
    }

    private mutating func change(_ target: Int, _ edit: (inout ModelerFinish) throws -> Void) throws {
        let saved = self
        do {
            var f = finishes?[target] ?? ModelerFinish()
            try edit(&f)
            if f.cuts?.isEmpty == true { f.cuts = nil }
            if f.blends?.isEmpty == true { f.blends = nil }
            if (f.cuts ?? [:]).isEmpty { (f.panels, f.rest) = (nil, nil) }
            finishes = (finishes ?? [:]).merging([target: f]) { $1 }
            if f.isNothing { dropFinish(target) } else { try settlePanels(target) }
        } catch {
            self = saved
            throw error
        }
    }

    /// Every piece but the biggest given an id, keeping the ones it had;
    /// panels no piece answers to any more are forgotten.
    mutating func settlePanels(_ target: Int) throws {
        var made = try finished(target, detail: .standard)
        for id in (finishes?[target]?.panels ?? [:]).keys where !made.claimed.contains(id) {
            finishes?[target]?.panels?[id] = nil
            names?[id] = nil
        }
        var all = finishes?[target]?.panels ?? [:]
        // With the rest of the body taken away, every piece left is a panel.
        var rest = finishes?[target]?.rest != nil
        for (k, p) in made.pieces.enumerated() {
            if !p.isPanel {
                guard rest else { rest = true; continue }
                made.pieces[k].id = newID()
                made.pieces[k].isPanel = true
            }
            all[made.pieces[k].id, default: .init(near: p.near)].near = p.near
        }
        finishes?[target]?.panels = all.isEmpty ? nil : all
        // Only what its pieces are called changed: not worked out again.
        made.claimed.formUnion(all.keys)
        made.claimed.remove(target)
        if let finish = finishes?[target], let source = try? sheet(of: target, detail: .standard, cageLevel: .render).0 {
            ModelerFinishCache.shared.keep(.init(target: target, source: source, finish: finish, paths: (paths ?? [:]).filter { finish.paths.contains($0.key) },
                                                 detail: .standard), made)
        }
    }

    mutating func dropFinish(_ target: Int) {
        for id in (finishes?[target]?.panels ?? [:]).keys { names?[id] = nil }
        finishes?[target] = nil
        if finishes?.isEmpty == true { finishes = nil }
        if names?.isEmpty == true { names = nil }
    }

    /// A whole smooth object moved, turned or sized: what it is cut along goes
    /// with it, unless something else is made from that curve too.
    mutating func carryFinish(_ target: Int, _ motion: ModelerMotion) throws {
        guard let f = finishes?[target] else { return }
        var others = (skins ?? [:]).values.reduce(into: Set<Int>()) { $0.formUnion($1.paths) }
        for (t, g) in finishes ?? [:] where t != target { others.formUnion(g.paths) }
        for id in f.paths where !others.contains(id) {
            let now = try paths?[id]?.moved(motion)
            paths?[id] = now
        }
        finishes?[target] = f.moved(motion)
    }

    /// Cuts, panels and soft edges of `from` gathered on another target, as
    /// surfaces join or one is made into something else.
    mutating func moveFinish(from: [Int], to target: Int?) {
        var all: ModelerFinish?
        for id in from {
            guard let f = finishes?[id] else { continue }
            var out = all ?? ModelerFinish()
            out.cuts = (out.cuts ?? [:]).merging(f.cuts ?? [:]) { a, _ in a }
            out.blends = (out.blends ?? [:]).merging(f.blends ?? [:]) { a, _ in a }
            out.panels = (out.panels ?? [:]).merging(f.panels ?? [:]) { a, _ in a }
            out.thickness = out.thickness ?? f.thickness
            out.rest = out.rest ?? f.rest
            all = out
            finishes?[id] = nil
        }
        if let target, var all {
            if all.cuts?.isEmpty == true { all.cuts = nil }
            if all.blends?.isEmpty == true { all.blends = nil }
            if all.panels?.isEmpty == true { all.panels = nil }
            finishes = (finishes ?? [:]).merging([target: all]) { $1 }
        }
        if finishes?.isEmpty == true { finishes = nil }
    }

    /// Cuts `target` along a drawn curve; returns the cut's id.
    @discardableResult
    public mutating func cutPanel(_ id: Int, _ cut: ModelerFinish.Cut) throws -> Int {
        guard cut.gap >= 0, cut.roll >= 0, cut.depth >= 0, cut.gap.isFinite, cut.roll.isFinite, cut.depth.isFinite else {
            throw skinRefusal("gap, roll and depth are 0 or more")
        }
        let target = try finishTarget(id)
        guard paths?[cut.path] != nil else { throw skinRefusal("there is no drawn curve \(cut.path)") }
        let saved = self
        let new = newID()
        do {
            try change(target) { $0.cuts = ($0.cuts ?? [:]).merging([new: cut]) { $1 } }
            try keepOpenings(target, as: saved)
        } catch {
            self = saved
            throw error
        }
        return new
    }

    /// A cut across something taken out leaves both its halves out.
    private mutating func keepOpenings(_ target: Int, as before: ModelerBody) throws {
        guard let was = before.finishes?[target], was.rest != nil || (was.panels ?? [:]).values.contains(where: { $0.gone == true }) else { return }
        var whole = before
        whole.finishes?[target]?.rest = nil
        for id in (was.panels ?? [:]).keys { whole.finishes?[target]?.panels?[id]?.gone = nil }
        let pieces = try whole.finished(target, detail: .standard).pieces
        func far(_ p: ModelerPanelMesh, _ q: Vec3) -> Double {
            p.mesh.triangles.reduce(.infinity) { best, t in
                min(best, (ModelerSheet.closest(q, p.mesh.positions[t.0], p.mesh.positions[t.1], p.mesh.positions[t.2]).0 - q).length)
            }
        }
        let halves = (finishes?[target]?.panels ?? [:]).filter { was.panels?[$0.key] == nil }.filter { half in
            guard let from = pieces.min(by: { far($0, half.value.near) < far($1, half.value.near) }) else { return false }
            return from.isPanel ? was.panels?[from.id]?.gone == true : was.rest != nil
        }
        guard !halves.isEmpty else { return }
        try change(target) { f in for id in halves.keys { f.panels?[id]?.gone = true } }
    }

    /// The target a cut, soft edge or panel is on.
    public func finishHolding(_ id: Int) -> Int? {
        (finishes ?? [:]).first { $0.value.cuts?[id] != nil || $0.value.blends?[id] != nil || $0.value.panels?[id] != nil }?.key
    }

    /// Changes a cut's numbers.
    public mutating func setCut(_ id: Int, _ edit: (inout ModelerFinish.Cut) -> Void) throws {
        guard let t = finishHolding(id), var cut = finishes?[t]?.cuts?[id] else { throw skinRefusal("there is no cut \(id)") }
        edit(&cut)
        guard cut.gap >= 0, cut.roll >= 0, cut.depth >= 0 else { throw skinRefusal("gap, roll and depth are 0 or more") }
        try change(t) { $0.cuts?[id] = cut }
    }

    /// Takes a cut, a soft edge or a panel away (a panel leaves an opening).
    public mutating func removeFinish(_ id: Int) throws {
        guard let t = finishHolding(id) else { throw skinRefusal("there is no cut, soft edge or panel \(id)") }
        try change(t) { f in
            f.cuts?[id] = nil
            f.blends?[id] = nil
            f.panels?[id]?.gone = true
        }
    }

    /// Takes away everything but one piece: the panel `id`, or with the
    /// body's own id what is left of it. So a panel can be a part of its own.
    public mutating func keepPanel(_ id: Int) throws {
        let t = finishHolding(id) ?? id
        guard let f = finishes?[t], !(f.panels ?? [:]).isEmpty else { throw skinRefusal("there is no panel \(id)") }
        guard id == t ? f.rest == nil : f.panels?[id]?.gone != true else { throw skinRefusal("\(id) is taken out: put it back first") }
        let body = try finished(t, detail: .standard).pieces.first { !$0.isPanel }
        try change(t) { f in
            for k in (f.panels ?? [:]).keys where k != id { f.panels?[k]?.gone = true }
            if id != t, let body { f.rest = .init(near: body.near, gone: true) }
        }
    }

    /// Puts a panel taken away back; with the body's own id, what was left of
    /// the body.
    public mutating func restorePanel(_ id: Int) throws {
        if finishes?[id]?.rest != nil {
            finishes?[id]?.rest = nil
            return
        }
        guard let t = finishHolding(id), finishes?[t]?.panels?[id] != nil else { throw skinRefusal("there is no panel \(id)") }
        finishes?[t]?.panels?[id]?.gone = nil
    }

    /// Gives a surface, smooth object or sweep a thickness, in from it or
    /// (below 0) out; nil or 0 takes it off. Returns what it is kept on.
    @discardableResult
    public mutating func thicken(_ id: Int, by thickness: Double?) throws -> Int {
        let target = try finishTarget(id)
        if let t = thickness, !t.isFinite { throw ModelerError.zeroDistance }
        try change(target) { $0.thickness = thickness == 0 ? nil : thickness }
        return target
    }

    /// Softens the edge two surfaces share, joining them; one already
    /// softened there takes the new radii. Returns the soft edge's id.
    @discardableResult
    public mutating func softenSeam(_ curve: ModelerSkin.Curve, between pair: (Int, Int)? = nil, radii: [ModelerRadius],
                                    meets: ModelerSkin.Meeting = .tangent) throws -> Int {
        let saved = self
        do {
            let solved = try solvedSkins(), c = settled(curve, solved)
            let on = (pair.map { [$0.0, $0.1] } ?? skinSeams().first { $0.curve == c }?.surfaces ?? [])
            guard on.count == 2, on[0] != on[1] else { throw skinRefusal("\(c.words) is not an edge two surfaces share, so there is nothing to soften there") }
            let joined = (skinJoins ?? [:]).first { $0.value.contains(on[0]) && $0.value.contains(on[1]) }?.key
            let target = try joined ?? joinSkins(on)
            let was = finishes?[target]?.blends?.first { $0.value.curve == c }?.key
            let id = was ?? newID()
            try change(target) {
                $0.blends = ($0.blends ?? [:]).merging([id: .init(a: min(on[0], on[1]), b: max(on[0], on[1]), curve: c, radii: radii.sorted { $0.at < $1.at }, meets: meets)]) { $1 }
            }
            return id
        } catch {
            self = saved
            throw error
        }
    }
}
