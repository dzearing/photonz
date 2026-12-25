import Foundation

// MARK: - Panels, thickness, shells and soft edges by hand
//
// A drawn curve picked and Cut Panel cuts the body it lies over along it;
// the panel it left is clicked like any surface, dressed on its own, and
// Delete takes it out. What was asked for stays as numbers in the panel: the
// gap, the roll and how deep each edge turns in, and the sheet's thickness,
// each typed over again whenever. Soften Edge does the same for an edge two
// surfaces share, with one radius or three along it. Shell works on a solid's
// picked faces, following the pointer in from their rim until a click, a
// number or Return lands it.

/// What the panel says of the cuts and thickness in hand.
public struct ModelerFinishFacts: Hashable, Sendable {
    /// What they are kept on: a surface, a join, a smooth object or a sweep.
    public var target: Int
    /// The cuts the numbers are of: the picked curve's, else every one.
    public var cuts: [Int]
    /// nil when the cuts differ, or there are none.
    public var gap: Double?
    public var roll: Double?
    /// nil as well with a thickness, which is how deep the edges go then.
    public var depth: Double?
    public var thickness: Double?
    /// The gap as it came out.
    public var narrowest: Double?
    public var widest: Double?
    /// Why it is drawn whole, or nil.
    public var problem: String?
}

/// What the panel says of a picked edge that is softened.
public struct ModelerSoftSeamFacts: Hashable, Sendable {
    public var id: Int
    public var radii: [ModelerRadius]
    public var meets: ModelerSkin.Meeting
    /// The worst corner it leaves, degrees, and the worst jump in bend, as a
    /// part of the round's own.
    public var angle: Double
    public var bend: Double
}

extension ModelerSession {

    // MARK: What is in hand

    /// What a cut or a thickness in the panel is of: what the picked panel,
    /// surface, curve or smooth object belongs to; with nothing picked the
    /// only thing in the model there is.
    public var finishInHand: Int? {
        if let cage = cagePick?.cage { return cage }
        if let pick = skinPick {
            if let id = pick.panels.first ?? pick.surfaces.first { return try? body.finishTarget(id) }
            return pick.curves.lazy.compactMap { c in
                guard case .path(let id) = c else { return nil }
                return (self.body.finishes ?? [:]).first { $0.value.paths.contains(id) }?.key
            }.first
        }
        return picks.isEmpty && body.faces.isEmpty ? body.onlyFinishable() : nil
    }

    public var finishFacts: ModelerFinishFacts? {
        guard let target = finishInHand else { return nil }
        var out = ModelerFinishFacts(target: target, cuts: [])
        guard let f = body.finishes?[target] else { return out }
        out.thickness = f.thickness
        out.problem = body.finishProblem(target)
        let picked = Set((skinPick?.curves ?? []).compactMap { if case .path(let id) = $0 { id } else { nil } })
        let mine = (f.cuts ?? [:]).filter { picked.isDisjoint(with: f.paths) || picked.contains($0.value.path) }
        out.cuts = mine.keys.sorted()
        func one(_ read: (ModelerFinish.Cut) -> Double) -> Double? {
            let said = Set(mine.values.map(read))
            return said.count == 1 ? said.first : nil
        }
        out.gap = one(\.gap)
        out.roll = one(\.roll)
        out.depth = f.thickness == nil ? one(\.depth) : nil
        let measured = ((try? body.finished(target, detail: .standard))?.gaps ?? []).filter { mine[$0.cut] != nil }
        out.narrowest = measured.map(\.narrowest).min()
        out.widest = measured.map(\.widest).max()
        return out
    }

    /// The cuts in hand with new numbers.
    public func finishSteps(_ numbers: ModelerFinishStep.Numbers) -> [ModelerStep]? {
        guard let cuts = finishFacts?.cuts, !cuts.isEmpty else { return nil }
        return cuts.map { .finish(.setCut($0, numbers)) }
    }

    /// What is in hand given a thickness: in from it, out below 0, none at 0.
    public func thicknessSteps(_ thickness: Double) -> [ModelerStep]? {
        finishInHand.map { [.finish(.thicken(.id($0), by: thickness))] }
    }

    // MARK: Cutting

    /// The picked curves nothing is cut along or made from yet.
    func newCuts(_ pick: ModelerSkinPick) -> [Int] {
        pick.curves.compactMap { c in
            guard case .path(let id) = c, !(body.finishes ?? [:]).values.contains(where: { $0.paths.contains(id) }),
                  !pick.surfaces.contains(where: { body.skins?[$0]?.madeFrom.contains(c) == true }) else { return nil }
            return id
        }
    }

    /// Cut Panel: the picked surface (or the body nearest the curve, with
    /// none picked) cut along each picked curve. A line right over a body
    /// goes through both its sides, or it would part nothing.
    func cutPanelSteps(gap: Double? = nil) -> [ModelerStep]? {
        guard suits(.cutPanel), let pick = skinPick else { return nil }
        var trial = body
        var out: [ModelerStep] = []
        for path in newCuts(pick) {
            let picked = Set((pick.surfaces + pick.panels).compactMap { try? body.finishTarget($0) }).sorted()
            let targets = picked.isEmpty ? nearest(to: path) : picked
            var first: ModelerStep?
            var done = false
            search: for through in [false, true] {
                for t in targets {
                    let step = ModelerStep.finish(.cut(of: .id(t), with: .id(path), .init(gap: gap), along: nil, through: through, name: nil))
                    first = first ?? step
                    var next = trial
                    if (try? next.run([step])) != nil {
                        trial = next
                        out.append(step)
                        done = true
                        break search
                    }
                }
            }
            // Nothing takes it: the step is run anyway, to say why.
            if !done, let first { return [first] }
        }
        return out.isEmpty ? nil : out
    }

    /// What can be cut, nearest curve `path` first.
    private func nearest(to path: Int) -> [Int] {
        let run = body.pathPoints(path, detail: .coarse)
        guard let lo = run.first else { return [] }
        let middle = run.reduce(lo) { $0 + $1 } * (1 / Double(run.count + 1))
        let joined = Set((body.skinJoins ?? [:]).values.flatMap { $0 })
        var at: [(Int, [Vec3])] = (body.skinJoins ?? [:]).map { j, members in (j, skinPicker.surfaces.filter { members.contains($0.id) }.flatMap { $0.corners.map(\.0) }) }
        at += skinPicker.surfaces.filter { !joined.contains($0.id) }.map { ($0.id, $0.corners.map(\.0)) }
        at += skinPicker.pieces.map { ($0.mesh.target, $0.corners.map(\.0)) }
        at += (body.cages ?? [:]).map { ($0.key, $0.value.points) }
        at += body.sweepMeshes(detail: .coarse).map { ($0.0, $0.1.positions) }
        var best: [Int: Double] = [:]
        for (id, points) in at {
            let l = points.reduce(Double.infinity) { min($0, ($1 - middle).length) }
            best[id] = min(best[id] ?? .infinity, l)
        }
        return best.sorted { ($0.value, $0.key) < ($1.value, $1.key) }.map(\.key)
    }

    /// Panels taken out of what is in hand.
    var panelsTakenOut: [Int] {
        guard let t = finishInHand else { return [] }
        return (body.finishes?[t]?.panels ?? [:]).filter { $0.value.gone == true }.keys.sorted() + (body.finishes?[t]?.rest == nil ? [] : [t])
    }

    func putBackSteps() -> [ModelerStep]? {
        let out = panelsTakenOut
        return out.isEmpty ? nil : out.map { .finish(.panel(.id($0), open: false, name: nil)) }
    }

    // MARK: Softening an edge two surfaces share

    private var pickedEdgeAlone: ModelerSkin.Curve? {
        guard let pick = skinPick, pick.curves.count == 1, pick.surfaces.isEmpty, pick.panels.isEmpty, pick.point == nil else { return nil }
        return pick.curves.first
    }

    /// The one picked edge and the two surfaces that share it.
    var seamInHand: (curve: ModelerSkin.Curve, surfaces: [Int])? {
        guard let c = pickedEdgeAlone, let s = body.skinSeams().first(where: { $0.curve == c && $0.surfaces.count == 2 }) else { return nil }
        return (c, s.surfaces)
    }

    /// How the picked edge is softened, or nil.
    var softSeam: ModelerSoftSeamFacts? {
        guard let c = pickedEdgeAlone else { return nil }
        for (t, f) in body.finishes ?? [:] {
            guard let (id, b) = f.blends?.first(where: { $0.value.curve == c }) else { continue }
            let m = (try? body.finished(t, detail: .standard))?.blends.first { $0.blend == id }
            return .init(id: id, radii: b.radii, meets: b.meets, angle: m?.angle ?? 0, bend: m?.jump ?? 0)
        }
        return nil
    }

    /// Soften Edge: a round a twelfth of how long the edge is, or the most
    /// that fits under it.
    func softenSeamStep() -> [ModelerStep]? {
        guard suits(.soften), let seam = seamInHand else { return nil }
        let run = skinPicker.curves.first { $0.curve == seam.curve }?.run ?? []
        var radius = zip(run, run.dropFirst()).reduce(0) { $0 + ($1.1 - $1.0).length } / 12
        var first: [ModelerStep]?
        for _ in 0..<6 {
            let steps = soften(seam.curve, [.init(at: 0, radius: ModelerRadius.round(radius))], .tangent)
            first = first ?? steps
            var trial = body
            if (try? trial.run(steps)) != nil { return steps }
            radius /= 2
        }
        return first
    }

    /// The picked edge softened with these radii, or sharp again with nil.
    public func softSeamSteps(radii: [ModelerRadius]?, meets: ModelerSkin.Meeting) -> [ModelerStep]? {
        guard let c = pickedEdgeAlone else { return nil }
        if let radii { return soften(c, radii, meets) }
        return softSeam.map { [.finish(.uncut($0.id))] }
    }

    private func soften(_ c: ModelerSkin.Curve, _ radii: [ModelerRadius], _ meets: ModelerSkin.Meeting) -> [ModelerStep] {
        [.finish(.soften(Self.choice(c), between: nil, radii: radii, meets: meets))]
    }

    // MARK: Shell

    /// The flat faces picked, all of them, that Shell would leave open.
    public var shellFaces: [Int]? {
        guard !picks.isEmpty, draft == nil else { return nil }
        var out: [Int] = []
        for p in picks {
            guard case .face(let f) = p, case .plane? = body.faces[f]?.surface else { return nil }
            out.append(f)
        }
        return out
    }

    /// Shell on the picked faces, following the pointer. False with none.
    @discardableResult
    public mutating func startShell() -> Bool {
        guard let open = shellFaces, let lead = open.last, case .plane(let plane)? = body.faces[lead]?.surface else { return false }
        let ring = body.outline(of: lead) ?? []
        let at = ring.isEmpty ? plane.origin : ring.reduce(Vec3.zero, +) * (1 / Double(ring.count))
        draft = .shell(open: open, plane: plane, thickness: 0, to: at)
        return true
    }

    public func shellSteps(_ thickness: Double) -> [ModelerStep]? {
        shellFaces.map { [.finish(.shell(open: $0.map { .id($0) }, thickness: thickness))] }
    }

    /// The wall as thick as the pointer is in from the face's rim, or
    /// growing out when it is outside.
    mutating func followShell(_ ray: ModelerRay) {
        guard case .shell(let open, let plane, _, _)? = draft, let lead = open.last, let t = ray.hit(plane) ?? ray.hit(plane.flipped) else { return }
        let p = plane.project(ray.point(at: t))
        guard var d = body.offsetDistance(of: p, from: lead, sharp: true) else { return }
        if grid > 0 { d = ModelerSnap.grid(d, spacing: grid / 25) }
        inference = nil
        draft = .shell(open: open, plane: plane, thickness: -d, to: p)
        var trial = body
        preview = abs(d) > ModelerBody.tolerance * 100 && (try? trial.shell(open: open, thickness: -d)) != nil ? trial : nil
    }

    // MARK: Words

    /// Why a cut, shell or soft edge was refused, as a short label.
    static func finishLabel(_ words: String) -> String {
        let said: [(String, String)] = [
            ("does not land on", "The curve misses the body"), ("parts nothing", "Run the curve right across"),
            ("parting", "Run the curve right across"), ("leaves nothing between", "Give it a gap or a roll"),
            ("wider than the body", "That gap is too wide"), ("roll them less", "That rolls past the sheet"),
            ("already run on smoothly", "There is no edge to soften"), ("fold back", "No room for a round"),
            ("does not fit", "That radius is too big"), ("runs past the far side", "That radius is too big"),
            ("smaller radius", "That radius is too big"), ("thicker than the body bends", "Thicker than it bends"),
            ("too thick", "That is too thick"), ("do not meet again", "The walls do not meet there"),
            ("on an open sheet", "Shell a closed solid"), ("is round: open", "Leave a flat face open"),
            ("no wall left", "Leave a face closed"), ("one solid at a time", "Shell one solid at a time"),
            ("would undo a cut", "A panel is cut from it"), ("not an edge two", "Pick an edge two surfaces share"),
        ]
        return said.first { words.contains($0.0) }?.1 ?? "Can't cut that here"
    }
}

extension ModelerRadius {
    /// To two figures, as a person would type it.
    static func round(_ r: Double) -> Double {
        guard r > 0, r.isFinite else { return 0.01 }
        let step = pow(10, floor(log10(r)) - 1)
        return (r / step).rounded() * step
    }
}

// MARK: - Small sizes

extension ModelerUnits {
    /// Gaps, rolls, walls and rounds are a few millimetres on a body metres
    /// long, so they read in millimetres (inches in an imperial model)
    /// whatever the model's unit is.
    public var fineMetres: Double { unit.isImperial ? 0.0254 : 0.001 }
    public var fineMark: String { unit.isImperial ? "in" : "mm" }
    public func fine(_ metres: Double) -> String { Self.decimal(metres / fineMetres, places: unit.isImperial ? 4 : 2) }
    /// One typed there: a bare number is in that small unit.
    public func fineLength(_ text: String) -> Double? {
        guard let v = ModelerTyped.values(text, bare: fineMetres), v.count == 1 else { return nil }
        return v[0]
    }
    /// A measured range: "3.97 to 4.03 mm".
    public func fineSpan(_ a: Double, _ b: Double) -> String {
        let (lo, hi) = (fine(a), fine(b))
        return (lo == hi ? lo : "\(lo) to \(hi)") + " \(fineMark)"
    }
}
