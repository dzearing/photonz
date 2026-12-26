import Foundation

// MARK: - Commands that show their number before they land
//
// Cut Panel needs a gap, Soften Edge a radius and Thicken a thickness. Each
// starts at one that fits, shown beside the work with the result already
// drawn; a number typed changes both, Return or a click lands it as one step,
// Escape leaves the model as it was. The rest of what a cut has (its roll and
// depth) stays in the panel afterwards.
//
// Below them, the smaller commands on surfaces and panels that an agent's
// steps had and a person did not: a solid made from closed sections, a trim
// or a cut taken off, one panel kept, a section's height held, and where a
// blend happens along its path.

/// One of those commands under way.
public struct ModelerAsk: Hashable, Sendable {
    public enum Kind: String, CaseIterable, Hashable, Sendable {
        case cutPanel, soften, thicken

        /// What the command is called.
        public var title: String {
            switch self {
            case .cutPanel: ModelerSkinCommand.cutPanel.title
            case .soften: ModelerSkinCommand.soften.title
            case .thicken: "Thicken"
            }
        }

        /// The number's name, before it in the readout.
        public var label: String {
            switch self {
            case .cutPanel: "Gap"
            case .soften: "Radius"
            case .thicken: "Thickness"
            }
        }
    }

    public var kind: Kind
    /// Metres.
    public var amount: Double
    /// Where the readout sits.
    public var at: Vec3
    /// What Thicken works on.
    var target: Int?

    /// "Gap 4 mm", or the number being typed.
    func words(_ units: ModelerUnits, typed: String) -> String {
        guard !typed.isEmpty else { return "\(kind.label) \(units.fine(amount)) \(units.fineMark)" }
        // A bare number is in the small unit, and says so.
        return "\(kind.label) \(typed)" + (Double(typed) == nil ? "" : " \(units.fineMark)")
    }
}

extension ModelerSession {

    /// Whether `kind` has something to work on.
    public func canAsk(_ kind: ModelerAsk.Kind) -> Bool {
        switch kind {
        case .cutPanel: suits(.cutPanel)
        case .soften: suits(.soften)
        case .thicken: finishInHand != nil
        }
    }

    /// The steps `kind` makes of the pick with `amount` metres.
    public func askSteps(_ kind: ModelerAsk.Kind, _ amount: Double, target: Int? = nil) -> [ModelerStep]? {
        switch kind {
        case .cutPanel: return cutPanelSteps(gap: amount)
        case .soften:
            guard suits(.soften), let seam = seamInHand else { return nil }
            return [.finish(.soften(Self.choice(seam.curve), between: nil, radii: [.init(at: 0, radius: amount)], meets: .tangent))]
        case .thicken:
            return (target ?? finishInHand).map { [.finish(.thicken(.id($0), by: amount))] }
        }
    }

    /// Starts `kind` on the pick (or Thicken on `target`, a sweep under the
    /// pointer). False when there is nothing for it to work on.
    @discardableResult
    public mutating func startAsk(_ kind: ModelerAsk.Kind, target: Int? = nil) -> Bool {
        guard target != nil || canAsk(kind), let first = firstAsk(kind, target: target) else { return false }
        cancel()
        ask = first
        refreshAsk()
        return true
    }

    /// `kind` landed at once with `amount` (an agent's).
    public mutating func askNow(_ kind: ModelerAsk.Kind, _ amount: Double) -> [ModelerStep]? {
        guard canAsk(kind), let steps = askSteps(kind, amount) else { return nil }
        cancel()
        if kind == .cutPanel { panelsBeforeCut = panelIDs }
        return steps
    }

    private var panelIDs: Set<Int> { Set((body.finishes ?? [:]).values.flatMap { ($0.panels ?? [:]).keys }) }

    /// The number it starts at, and where.
    private func firstAsk(_ kind: ModelerAsk.Kind, target: Int?) -> ModelerAsk? {
        func middle(_ run: [Vec3]) -> Vec3? { run.isEmpty ? nil : run[run.count / 2] }
        switch kind {
        case .cutPanel:
            guard let pick = skinPick, let path = newCuts(pick).first else { return nil }
            return ModelerAsk(kind: kind, amount: ModelerFinish.Cut.usualGap, at: middle(body.pathPoints(path)) ?? .zero)
        case .soften:
            guard let seam = seamInHand, case .finish(.soften(_, _, let radii, _))? = softenSeamStep()?.first,
                  let radius = radii.first?.radius else { return nil }
            let run = skinPicker.curves.first { $0.curve == seam.curve }?.run ?? []
            return ModelerAsk(kind: kind, amount: radius, at: middle(run) ?? .zero)
        case .thicken:
            guard let target = target ?? finishInHand, let (lo, hi) = body.bounds(detail: .coarse) else { return nil }
            let at = skinPick?.at.values.first ?? cagePick.map(cagePoints).flatMap { $0.first } ?? (lo + hi) * 0.5
            // The sheet it has, else a two hundredth of the model, or the
            // most that goes.
            var t = body.finishes?[target]?.thickness ?? ModelerRadius.round((hi - lo).length / 200)
            for _ in 0..<6 where !goes([.finish(.thicken(.id(target), by: t))]) { t /= 2 }
            return ModelerAsk(kind: kind, amount: t, at: at, target: target)
        }
    }

    private func goes(_ steps: [ModelerStep]) -> Bool {
        var trial = body
        return (try? trial.run(steps)) != nil
    }

    /// The number typed, in millimetres unless it says otherwise. A gap may
    /// be none; a radius may not, and only a thickness goes below 0 (out).
    private var typedAsk: Double? {
        guard let ask, let n = units.fineLength(typed), n.isFinite else { return nil }
        return switch ask.kind {
        case .cutPanel: n >= 0 ? n : nil
        case .soften: n > 0 ? n : nil
        case .thicken: n
        }
    }

    /// The result drawn at the number typed, or the one it has.
    mutating func refreshAsk() {
        guard let ask else { return }
        let amount = typed.isEmpty ? ask.amount : typedAsk
        guard let amount, let steps = askSteps(ask.kind, amount, target: ask.target) else { return }
        var trial = body
        preview = (try? trial.run(steps)) != nil ? trial : nil
    }

    /// Return or a click: it lands at the number typed or shown.
    mutating func commitAsk() -> [ModelerStep]? {
        guard let ask else { return nil }
        guard let amount = typed.isEmpty ? ask.amount : typedAsk else {
            typed = ""
            refreshAsk()
            return nil
        }
        let steps = askSteps(ask.kind, amount, target: ask.target)
        cancel()
        if ask.kind == .cutPanel { panelsBeforeCut = panelIDs }
        return steps
    }

    /// The panels a cut just made, picked: ready for a gap or a material.
    mutating func pickNewPanels() {
        guard let had = panelsBeforeCut else { return }
        panelsBeforeCut = nil
        var made = ModelerSkinPick()
        made.panels = panelIDs.subtracting(had).sorted()
        if !made.isEmpty { setSkinPick(made) }
    }

    // MARK: Smaller commands on surfaces and panels

    func moreSkinSteps(_ command: ModelerSkinCommand) -> [ModelerStep]? {
        guard let pick = skinPick else { return nil }
        let one = pick.surfaces.count == 1 ? pick.surfaces[0] : nil
        switch command {
        case .sectionsSolid:
            guard suits(.sectionsSolid) else { return nil }
            var draft = body.skinDraft(through: pick.curves)
            guard draft.kind == .loft else { return nil }
            draft.capped = true
            return [.skin(.make(draft, name: nil, reshape: nil))]
        case .keepHeight:
            guard let one, let skin = body.skins?[one], skin.kind == .rails else { return nil }
            var draft = Self.draft(of: skin)
            draft.keepsHeight.toggle()
            return [.skin(.make(draft, name: nil, reshape: .id(one)))]
        case .turnLeft, .turnRight:
            guard let one, let skin = body.skins?[one], skin.kind == .loft, skin.curves.allSatisfy(isClosed) else { return nil }
            var draft = Self.draft(of: skin)
            let by = command == .turnLeft ? -Self.seamTurn : Self.seamTurn, was = skin.turns ?? []
            draft.turns = skin.curves.indices.map { k in (was.indices.contains(k) ? was[k] : 0) + (k == 0 ? 0 : by) }
            return [.skin(.make(draft, name: nil, reshape: .id(one)))]
        case .removeTrim:
            let trimmed = pick.surfaces.filter { body.skins?[$0]?.trims?.isEmpty == false }
            return trimmed.isEmpty ? nil : trimmed.map { .skin(.untrim(.id($0))) }
        case .removeCut:
            let cuts = cutsInHand(pick)
            return cuts.isEmpty ? nil : cuts.map { .finish(.uncut($0)) }
        case .keepPanel:
            guard pick.panels.count == 1, pick.surfaces.isEmpty, pick.curves.isEmpty else { return nil }
            return [.finish(.only(.id(pick.panels[0])))]
        default:
            return nil
        }
    }

    /// A sixteenth of the way round: what one Turn Seam turns.
    public static let seamTurn = 1.0 / 16

    func isClosed(_ curve: ModelerSkin.Curve) -> Bool {
        guard case .path(let id) = curve else { return false }
        return body.paths?[id]?.closed == true
    }

    /// `skin` as the step that made it, to be made again changed.
    private static func draft(of skin: ModelerSkin) -> ModelerSkinStep.Draft {
        var draft = ModelerSkinStep.Draft(kind: skin.kind, curves: skin.curves.map(choice))
        draft.rails = skin.rails?.map(choice)
        draft.turns = skin.turns
        draft.keepsHeight = skin.keepsHeight ?? false
        return draft
    }

    /// The cuts along the picked curves, or the one cut there is in what the
    /// picked panel is of.
    private func cutsInHand(_ pick: ModelerSkinPick) -> [Int] {
        let paths = Set(pick.curves.compactMap { c -> Int? in if case .path(let id) = c { id } else { nil } })
        let along = (body.finishes ?? [:]).values.flatMap { ($0.cuts ?? [:]).filter { paths.contains($0.value.path) }.keys }
        if !along.isEmpty { return along.sorted() }
        guard pick.panels.count == 1, let target = try? body.finishTarget(pick.panels[0]),
              let cuts = body.finishes?[target]?.cuts, cuts.count == 1 else { return [] }
        return Array(cuts.keys)
    }

    /// Keep Section Height is on for the surface picked.
    public var keepsSectionHeight: Bool {
        guard let pick = skinPick, pick.surfaces.count == 1 else { return false }
        return body.skins?[pick.surfaces[0]]?.keepsHeight == true
    }

    /// The sweep Blend changes from the menu bar: the only one that turns
    /// from one shape into another. With more, the one right-clicked.
    public var blendInHand: Int? {
        let blended = (body.sweeps ?? [:]).filter { $0.value.blend != nil }.keys
        return blended.count == 1 ? blended.first : nil
    }

    /// Where along its path `sweep` (else the only blend) changes shape.
    public func blendSteps(_ ease: ModelerBlendEase, of sweep: Int? = nil) -> [ModelerStep]? {
        (sweep ?? blendInHand).map { [.blendSweep($0, ease: ease, turns: nil)] }
    }

    /// The picked face Reverse Faces would turn over, if one can be.
    public var reversibleFace: Int? {
        picks.lazy.compactMap { pick -> Int? in if case .face(let f) = pick { f } else { nil } }
            .first { self.body.canReverseFaces(of: $0) }
    }

    /// The open surface the picked face is part of turned over.
    public func reverseSteps() -> [ModelerStep]? {
        reversibleFace.map { [.reverse(.id($0))] }
    }

    /// The picked edges softened as `softening`, or made sharp again: then
    /// nil when it would take a piece that is not picked (`sharpRefusal`).
    public func softenSteps(_ softening: ModelerSoftening?) -> [ModelerStep]? {
        if softening == nil, softMix != nil {
            let sharp = sharpening
            return sharp.edges.isEmpty ? nil : [.soften(.ids(sharp.edges), nil)]
        }
        let edges = bevelEdges(from: worked)
        return edges.isEmpty ? nil : [.soften(.ids(edges), softening)]
    }

    /// The step that turns the blend's seam round by `by` of the way.
    public static func turnSeam(of sweep: Int, by: Double, in body: ModelerBody) -> ModelerStep? {
        body.sweeps?[sweep]?.blend.map { .blendSweep(sweep, ease: nil, turns: $0.sections.map { $0.turn + by }) }
    }
}
