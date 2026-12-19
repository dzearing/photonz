import Foundation

// MARK: - Panels, soft edges and thickness in a body

/// What was last worked out, so drawing, picking and measuring one change cut
/// it once.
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
    }
    private let lock = NSLock()
    private var kept: [(Key, Result<ModelerFinished, ModelerError>)] = []

    func read(_ key: Key, _ make: () throws -> ModelerFinished) throws -> ModelerFinished {
        lock.lock()
        if let k = kept.lastIndex(where: { $0.0 == key }) {
            let hit = kept.remove(at: k)
            kept.append(hit)
            lock.unlock()
            return try hit.1.get()
        }
        lock.unlock()
        let made: Result<ModelerFinished, ModelerError>
        do { made = .success(try make()) } catch let e as ModelerError { made = .failure(e) }
        keep(key, made)
        return try made.get()
    }

    func keep(_ key: Key, _ made: ModelerFinished) { keep(key, .success(made)) }
    private func keep(_ key: Key, _ made: Result<ModelerFinished, ModelerError>) {
        lock.lock()
        defer { lock.unlock() }
        kept.removeAll { $0.0 == key }
        kept.append((key, made))
        if kept.count > 24 { kept.removeFirst(kept.count - 24) }
    }
}

extension ModelerBody {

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
            let s = try whole()
            let rolled = try (finish.blends ?? [:]).sorted { $0.key < $1.key }.map { id, b -> ModelerEdgeBlend.Cut in
                let solved = try solvedSkins()
                guard let one = solved[b.a], let two = solved[b.b] else { throw skinRefusal("soft edge \(id) has lost a surface it was between") }
                return try b.rolled(id, one, two, edge: edgeCurve(b.curve, solved), detail: detail)
            }
            return try ModelerFinisher(target: target, finish: finish, paths: mine, detail: detail).run(s, lines: lines(), blends: rolled)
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
            if (f.cuts ?? [:]).isEmpty { f.panels = nil }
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
        var rest = false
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
        do { try change(target) { $0.cuts = ($0.cuts ?? [:]).merging([new: cut]) { $1 } } } catch {
            self = saved
            throw error
        }
        return new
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

    /// Puts a panel taken away back.
    public mutating func restorePanel(_ id: Int) throws {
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
