import CoreGraphics
import Foundation

// MARK: - Shaping a smooth object by hand
//
// Select picks a cage's points, edges and faces (`ModelerCagePicking.swift`)
// and a press on one drags the pick on the plane facing the eye, the smooth
// surface following live (an arrow key holds an axis, a typed distance goes
// exactly that far, as Move's). Move, Rotate and Scale take the cage pick the
// way they take a solid's. The cage commands work on the pick, each one
// step: Make Smooth (a solid's picked face: the solid becomes a smooth
// object), Extrude, Inset, Slide and Crease (each following the pointer, or a
// number typed: `ModelerSession+CagePull.swift`), Loop Cut (a count typed
// while it is under way), Merge, Dissolve and Bridge. Each
// command says what to pick after it lands (`ModelerCageCommandResult`).

/// A loop cut under way across one edge of a cage.
public struct ModelerCageLoopCut: Hashable, Sendable {
    public var cage: Int
    public var edge: ModelerCage.EdgeKey
    public var count: Int
}

/// The cage commands a person runs on the pick.
public enum ModelerCageCommand: String, CaseIterable, Hashable, Sendable {
    case makeSmooth, extrude, inset, loopCut, slide, crease, merge, dissolve, bridge

    /// It follows the pointer, or takes a number, before it lands.
    public var isPulled: Bool { [.extrude, .inset, .slide, .crease].contains(self) }

    public var title: String {
        switch self {
        case .makeSmooth: "Make Smooth"
        case .extrude: "Extrude"
        case .inset: "Inset"
        case .loopCut: "Loop Cut"
        case .slide: "Slide"
        case .crease: "Crease"
        case .merge: "Merge"
        case .dissolve: "Dissolve"
        case .bridge: "Bridge"
        }
    }
}

/// A cage command's steps and what to pick once they land.
public struct ModelerCageCommandResult: Hashable, Sendable {
    public var steps: [ModelerStep]
    public var after: ModelerCagePick?
}

extension ModelerSession {

    // MARK: What is under the pointer

    /// The part of a cage a click picks, by the pick mode: a point, an edge
    /// or a face only, or with none an edge when the pointer is on one,
    /// else the face. Nothing behind the surface or a solid's face, unless
    /// the view sees through.
    public func cageUnder(_ ray: ModelerRay) -> ModelerCageHit? {
        guard !cagePicker.isEmpty else { return nil }
        let surface = cagePicker.surface(along: ray)
        let solid = picker.face(along: ray)?.t ?? .infinity
        let wall = seesThrough ? .infinity : min(surface?.t ?? .infinity, solid)
        var face: ModelerCageHit? {
            guard let surface, surface.t <= solid * 1.0001 else { return nil }
            // A panel cut from it comes first, unless faces are what is
            // being picked.
            if pickMode == nil, let p = skinPicker.piece(along: ray), case .panel? = p.part, p.t <= surface.t * 1.01 { return nil }
            return surface
        }
        switch pickMode {
        case .vertex?: return cagePicker.point(along: ray, wall: wall)
        case .edge?: return cagePicker.edge(along: ray, wall: wall)
        case .face?: return face
        case nil:
            // A curve drawn in front of it (the outline to cut a panel by)
            // is what is clicked, not the body behind.
            if skinPicker.curve(along: ray, wall: wall) != nil { return nil }
            return cagePicker.edge(along: ray, wall: wall) ?? face
        }
    }

    /// The cage points `pick` moves, where they are.
    func cagePoints(_ pick: ModelerCagePick) -> [Vec3] {
        guard let cage = body.cages?[pick.cage] else { return [] }
        return pick.movedPoints(in: cage).sorted().map { cage.points[$0] }
    }

    /// The smooth object the commands work on: the picked one, else the
    /// only one.
    public var cageInFocus: Int? {
        if let pick = cagePick { return pick.cage }
        if let cages = body.cages, cages.count == 1 { return cages.keys.first }
        return nil
    }

    // MARK: Picking

    /// Select's click on a cage: picks its part. False when no cage is under
    /// the ray (a click that changes the pick in place lets go of the cage).
    mutating func pickCage(_ ray: ModelerRay, _ change: ModelerPickChange) -> Bool {
        guard let hit = cageUnder(ray) else {
            if change == .replace { cagePick = nil }
            return false
        }
        cagePick = ModelerCagePick.applying([hit.part], cage: hit.cage, to: cagePick, change)
        picks = []
        pickedGuide = nil
        return true
    }

    /// Select's double click on a cage: the loop of edges through the one
    /// under it (Shift adds a second loop, for Bridge). False when no cage's
    /// edge is there.
    mutating func pickCageLoop(_ ray: ModelerRay, _ change: ModelerPickChange) -> Bool {
        guard pickMode != .face, pickMode != .vertex, let hit = cageUnder(ray), let cage = body.cages?[hit.cage] else { return false }
        guard case .edge(let edge) = hit.part else { return true }
        // The double click's first click has already turned the edge itself
        // on or off: the loop is always added by Shift, never flickered.
        cagePick = ModelerCagePick.applying(cage.edgeLoop(through: edge).map { .edge($0) }, cage: hit.cage, to: cagePick,
                                            change == .toggle ? .add : change)
        picks = []
        pickedGuide = nil
        return true
    }

    /// Select's box over cages: a box that takes nothing of a solid picks
    /// the cage parts in it. Run for every step of the drag, so it only ever
    /// adds or takes away (a switch would flicker).
    mutating func pickCageBox(_ rect: CGRect, _ how: ModelerBoxPick, camera: ModelerCamera, size: CGSize,
                              _ change: ModelerPickChange, solidFound: Bool) {
        guard !solidFound, let found = cagePicker.box(rect, how, mode: pickMode, camera: camera, size: size) else {
            if change == .replace { cagePick = nil }
            return
        }
        let steady: ModelerPickChange = change == .toggle ? .add : change
        cagePick = ModelerCagePick.applying(found.parts, cage: found.cage, to: cagePick, steady)
        if cagePick != nil { picks = [] }
    }

    /// Sets the cage pick (what a command leaves picked); a solid's pick
    /// is let go.
    public mutating func setCagePick(_ pick: ModelerCagePick?) {
        cagePick = pick.flatMap { p in body.cages?[p.cage].flatMap(p.fitting) }
        if cagePick != nil {
            picks = []
            pickedGuide = nil
        }
    }

    /// Picks a solid's face alone (the face's right-click Make Smooth).
    public mutating func pickFace(_ face: Int) {
        guard body.faces[face] != nil else { return }
        picks = [.face(face)]
        cagePick = nil
        pickedGuide = nil
    }

    // MARK: Dragging

    /// The plane facing the eye through `p`, that a dragged pick slides on.
    static func facingPlane(through p: Vec3, _ ray: ModelerRay) -> ModelerPlane {
        ModelerPlane(origin: p, normal: (ray.direction * -1).normalized)
    }

    /// Select's press on a cage part: picks it (Shift adds; Shift on a
    /// picked part takes it away) and starts dragging the pick.
    mutating func pressCage(_ hit: ModelerCageHit, ray: ModelerRay) {
        let picked = cagePick?.cage == hit.cage && cagePick?.contains(hit.part) == true
        if picked, shiftHeld {
            cagePick = ModelerCagePick.applying([hit.part], cage: hit.cage, to: cagePick, .remove)
            return
        }
        if !picked {
            cagePick = ModelerCagePick.applying([hit.part], cage: hit.cage, to: cagePick, shiftHeld ? .add : .replace)
            picks = []
            pickedGuide = nil
        }
        guard let pick = cagePick else { return }
        startCageMove(pick, grab: hit.point, ray: ray)
    }

    private mutating func startCageMove(_ pick: ModelerCagePick, grab: Vec3, ray: ModelerRay) {
        lastCopy = nil
        moving = []
        movingCage = pick
        inference = nil
        preview = nil
        draft = .move(grab: grab, plane: Self.facingPlane(through: grab, ray), to: grab)
    }

    /// Move, Rotate or Scale's press with a cage picked (and no solid), or
    /// with nothing picked over a cage: it takes the cage pick. False when
    /// there is no cage to take.
    mutating func pressToMoveCage(_ ray: ModelerRay) -> Bool {
        guard [.move, .rotate, .scale].contains(tool), picks.isEmpty else { return false }
        let hit = cageUnder(ray)
        var pick = cagePick
        if pick == nil, let hit {
            pick = ModelerCagePick.applying([hit.part], cage: hit.cage, to: nil, .replace)
        }
        guard let pick else { return false }
        let points = cagePoints(pick)
        guard !points.isEmpty else { return false }
        let middle = points.reduce(Vec3.zero, +) * (1 / Double(points.count))
        let grab = hit?.cage == pick.cage ? hit?.point ?? middle : middle
        let plane = Self.facingPlane(through: grab, ray)
        lastCopy = nil
        moving = []
        movingCage = pick
        inference = nil
        preview = nil
        switch tool {
        case .move:
            draft = .move(grab: grab, plane: plane, to: grab)
        case .rotate:
            draft = .rotate(plane: plane, centre: grab, base: nil, to: grab)
        default:
            guard let anchor = scaleAnchor(grab: grab, aboutMiddle: copyFace), (grab - anchor).length > 1e-6 else {
                movingCage = nil
                return true
            }
            draft = .scale(anchor: anchor, grab: grab, factors: Vec3(1, 1, 1))
        }
        return true
    }

    /// The body with `pick`'s points moved by `motion`, to draw while it is
    /// dragged.
    func movedCage(_ pick: ModelerCagePick, _ motion: ModelerMotion) -> ModelerBody? {
        guard var cage = body.cages?[pick.cage] else { return nil }
        for i in pick.movedPoints(in: cage) { cage.points[i] = motion.apply(cage.points[i]) }
        var trial = body
        trial.cages?[pick.cage] = cage
        return trial
    }

    // MARK: Commands

    /// The steps `command` makes of the pick at once, and what to pick after;
    /// nil when the pick does not suit it. `amount` is Extrude's or Inset's
    /// metres, Slide's -1 to 1 or Crease's 0 to 1; left out, the one the
    /// command starts from (half way, for a slide).
    public func cageCommand(_ command: ModelerCageCommand, amount: Double? = nil) -> ModelerCageCommandResult? {
        if command == .makeSmooth {
            guard let face = picks.lazy.compactMap({ pick -> Int? in if case .face(let f) = pick { f } else { nil } }).first
            else { return nil }
            return ModelerCageCommandResult(steps: [.smooth(.id(face))], after: nil)
        }
        guard let pick = cagePick, let cage = body.cages?[pick.cage] else { return nil }
        let id = pick.cage
        switch command {
        case .makeSmooth:
            return nil
        case .extrude, .inset, .slide, .crease:
            var said = amount
            if command == .slide { said = min(max(amount ?? 0.5, -1), 1) }
            if command == .crease { said = amount.map { min(max($0, 0), 1) } }
            guard let pull = cagePullFor(command, amount: said) else { return nil }
            return ModelerCageCommandResult(steps: [.cage(id, pull.change)], after: pick)
        case .loopCut:
            guard let edge = loopCutEdge(pick, cage) else { return nil }
            return ModelerCageCommandResult(steps: [.cage(id, .loopCut(edge, count: 1))], after: nil)
        case .merge:
            let pts = pick.faces.isEmpty ? pick.movedPoints(in: cage) : []
            guard pts.count >= 2 else { return nil }
            return ModelerCageCommandResult(steps: [.cage(id, .merge(pts))], after: nil)
        case .dissolve:
            if !pick.edges.isEmpty {
                return ModelerCageCommandResult(steps: [.cage(id, .dissolveEdges(pick.edges.sorted()))], after: nil)
            }
            guard !pick.points.isEmpty else { return nil }
            return ModelerCageCommandResult(steps: [.cage(id, .dissolvePoints(pick.points))], after: nil)
        case .bridge:
            if pick.faces.isEmpty, !pick.edges.isEmpty {
                // Two loops of edges, when they can be joined.
                var trial = cage
                guard (try? trial.bridge(edges: pick.edges.sorted())) != nil else { return nil }
                return ModelerCageCommandResult(steps: [.cage(id, .bridgeEdges(pick.edges.sorted()))], after: nil)
            }
            guard pick.faces.count == 2 else { return nil }
            let fs = pick.faces.sorted()
            return ModelerCageCommandResult(steps: [.cage(id, .bridge(fs[0], fs[1]))], after: nil)
        }
    }

    /// The step setting the smooth object's levels in the view and for
    /// render (0 to 4); nil with no smooth object in focus.
    public func cageLevelsStep(view: Int?, render: Int?) -> ModelerStep? {
        guard let id = cageInFocus, view != nil || render != nil else { return nil }
        return .cage(id, .levels(view: view, render: render))
    }

    // MARK: Loop Cut

    /// The edge a loop cut goes across: the picked edge, else the first
    /// side of the picked face.
    private func loopCutEdge(_ pick: ModelerCagePick, _ cage: ModelerCage) -> ModelerCage.EdgeKey? {
        if let e = pick.edges.sorted().first { return e }
        guard let f = pick.faces.sorted().first, f < cage.faces.count, cage.faces[f].count >= 2 else { return nil }
        return ModelerCage.EdgeKey(cage.faces[f][0], cage.faces[f][1])
    }

    /// Loop Cut with a cage edge (or face) picked: a ring of edges shows
    /// across it; a count typed (2 to 64) makes that many, and Return or a
    /// click lands it. False when nothing picked can be cut across.
    @discardableResult
    public mutating func startCageLoopCut() -> Bool {
        guard let pick = cagePick, let cage = body.cages?[pick.cage], let edge = loopCutEdge(pick, cage) else { return false }
        var trial = cage
        guard (try? trial.loopCut(through: edge, count: 1)) != nil else { return false }
        cancel()
        cageLoopCut = ModelerCageLoopCut(cage: pick.cage, edge: edge, count: 1)
        return true
    }

    /// The rings the loop cut under way would make: the count typed, else
    /// its own.
    public var cageLoopCutCount: Int? {
        guard let cut = cageLoopCut else { return nil }
        if let n = Int(typed.trimmingCharacters(in: .whitespaces)) { return min(max(n, 1), 64) }
        return cut.count
    }

    /// The new edges the loop cut under way would make, to draw.
    public var cageLoopCutPreview: [[Vec3]] {
        guard let cut = cageLoopCut, let n = cageLoopCutCount, var cage = body.cages?[cut.cage],
              let made = try? cage.loopCut(through: cut.edge, count: n) else { return [] }
        return made.map { [cage.points[$0.a], cage.points[$0.b]] }
    }

    /// Return or a click: the loop cut lands at the count typed or shown.
    mutating func commitCageLoopCut() -> [ModelerStep]? {
        guard let cut = cageLoopCut else { return nil }
        if !typed.isEmpty, Int(typed.trimmingCharacters(in: .whitespaces)) == nil {
            typed = ""
            return nil
        }
        let n = cageLoopCutCount ?? cut.count
        cancel()
        return [.cage(cut.cage, .loopCut(cut.edge, count: n))]
    }
}
