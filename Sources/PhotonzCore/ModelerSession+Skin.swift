import CoreGraphics
import Foundation

// MARK: - Curves and surfaces by hand
//
// Select picks drawn curves, surfaces and (on a picked curve, or in point
// mode) the points a curve was drawn by; Shift adds, Command takes away. A
// press on a point drags it and a press on a curve drags the whole curve, on
// the plane facing the eye, as a smooth object's parts drag (an arrow key
// holds an axis, a typed distance goes exactly that far), and every surface
// made from it follows live. The commands work on the pick: Surface makes
// one from the picked curves, working out which kind they describe; Trim cuts
// the picked surface with the picked curve, keeping the part that was clicked;
// Join sews surfaces into one; Make Smooth turns them into a smooth object;
// and Meet says how a surface runs into its neighbours along the picked edge,
// or along every edge with none picked.

/// What Select has picked of the curves and surfaces, in the order picked.
public struct ModelerSkinPick: Hashable, Sendable {
    public var curves: [ModelerSkin.Curve] = []
    public var surfaces: [Int] = []
    /// Panels cut from a surface, smooth object or sweep (`ModelerFinish`).
    public var panels: [Int] = []
    /// One point of a drawn curve, as its `anchors` count.
    public var point: ModelerCurvePoint?
    /// Where each picked surface was clicked: the part Trim keeps.
    public var at: [Int: Vec3] = [:]
    public init() {}
    public var isEmpty: Bool { curves.isEmpty && surfaces.isEmpty && panels.isEmpty && point == nil }

    /// How many, in words, for the panel and a walk.
    public var countText: String {
        var parts: [String] = []
        if point != nil { parts.append("1 point") }
        if !curves.isEmpty { parts.append("\(curves.count) \(curves.count == 1 ? "curve" : "curves")") }
        if !surfaces.isEmpty { parts.append("\(surfaces.count) \(surfaces.count == 1 ? "surface" : "surfaces")") }
        if !panels.isEmpty { parts.append("\(panels.count) \(panels.count == 1 ? "panel" : "panels")") }
        return parts.joined(separator: ", ")
    }
}

public struct ModelerCurvePoint: Hashable, Sendable {
    public var path: Int
    public var index: Int
    public init(path: Int, index: Int) {
        self.path = path
        self.index = index
    }
}

/// What lies under the pointer.
public struct ModelerSkinHit: Hashable, Sendable {
    public enum Part: Hashable, Sendable {
        case point(ModelerCurvePoint)
        case curve(ModelerSkin.Curve)
        case surface(Int)
        case panel(Int)
    }
    public var part: Part
    public var at: Vec3
}

/// A body's curves and surfaces kept for picking.
public struct ModelerSkinPicker: Sendable {
    /// Drawn curves, then the surfaces' edges nothing was drawn for.
    let curves: [(curve: ModelerSkin.Curve, run: [Vec3])]
    let points: [(point: ModelerCurvePoint, at: Vec3)]
    let surfaces: [(id: Int, corners: [(Vec3, Vec3, Vec3)], middle: Vec3, reach: Double)]
    /// What is cut into panels, softened or thickened, as it came out.
    let pieces: [Piece]

    struct Piece: Sendable {
        let mesh: ModelerPanelMesh
        let corners: [(Vec3, Vec3, Vec3)]
        /// What a click on each triangle picks: the panel, else the surface
        /// it is of, or the edge a soft edge stands for.
        let parts: [ModelerSkinHit.Part?]
        let tree: ModelerBoxTree
    }

    public var isEmpty: Bool { curves.isEmpty && surfaces.isEmpty && pieces.isEmpty }

    public init(_ body: ModelerBody) {
        let paths = (body.paths ?? [:]).keys.sorted()
        var runs: [(curve: ModelerSkin.Curve, run: [Vec3])] = paths.map { (.path($0), body.pathPoints($0)) }
        points = paths.flatMap { id in
            (body.paths?[id]?.anchors ?? []).enumerated().map { (point: ModelerCurvePoint(path: id, index: $0.offset), at: $0.element) }
        }
        if body.skins != nil, let solved = try? body.solvedSkins() {
            for id in solved.keys.sorted() {
                guard let s = solved[id] else { continue }
                for (i, side) in s.sides.enumerated() where !side.collapsed && side.curve == nil {
                    runs.append((.side(surface: id, side: i), (0...48).map { side.read.point(Double($0) / 48) }))
                }
                for k in s.trimEdges.indices {
                    let side = ModelerSkin.trimSide + k
                    if let c = s.edgeCurve(side) { runs.append((.side(surface: id, side: side), (0...48).map { c.point(Double($0) / 48) })) }
                }
            }
        }
        curves = runs
        let done = body.finishedPieces(cageLevel: .view)
        pieces = done.map { p in
            let corners = p.mesh.corners, finish = body.finishes?[p.target]
            let parts = p.owner.map { o -> ModelerSkinHit.Part? in
                if p.isPanel { return .panel(p.id) }
                if let b = finish?.blends?[o] { return .curve(b.curve) }
                return body.skins?[o] != nil ? .surface(o) : nil
            }
            let boxes = corners.map { a, b, c in
                (Vec3(min(a.x, b.x, c.x), min(a.y, b.y, c.y), min(a.z, b.z, c.z)), Vec3(max(a.x, b.x, c.x), max(a.y, b.y, c.y), max(a.z, b.z, c.z)))
            }
            return Piece(mesh: p, corners: corners, parts: parts, tree: ModelerBoxTree(boxes))
        }
        let apart = body.finishedMembers(Set(done.map(\.target)))
        surfaces = body.skinMeshes(detail: .coarse).filter { !apart.contains($0.0) }.map { id, m in
            let mid = m.positions.reduce(Vec3.zero, +) * (1 / Double(max(1, m.positions.count)))
            return (id, m.corners, mid, m.positions.reduce(0) { max($0, ($1 - mid).length) })
        }
    }

    /// What of the cut and thickened pieces the ray meets first, and how far
    /// along it.
    func piece(along ray: ModelerRay) -> (part: ModelerSkinHit.Part?, t: Double)? {
        var best: (ModelerSkinHit.Part?, Double)?
        for p in pieces {
            p.tree.visit(ray) { i in
                let (a, b, c) = p.corners[i]
                if let t = ModelerPicker.hit(ray, a, b, c), t < (best?.1 ?? .infinity) { best = (p.parts[i], t) }
                return true
            }
        }
        return best
    }

    /// The surface the ray meets first, and how far along it.
    public func surface(along ray: ModelerRay) -> (id: Int, t: Double)? {
        var best: (Int, Double)?
        let k = max(ray.direction.length, 1e-12)
        for s in surfaces {
            let w = s.middle - ray.origin
            let along = w.dot(ray.direction) / k
            guard (w - ray.direction * (along / k)).length <= s.reach + 1e-9 else { continue }
            for (a, b, c) in s.corners {
                guard let t = ModelerPicker.hit(ray, a, b, c), t < (best?.1 ?? .infinity) else { continue }
                best = (s.id, t)
            }
        }
        return best
    }

    /// The curve the ray passes nearest, no further than `wall`.
    func curve(along ray: ModelerRay, wall: Double, angle: Double = ModelerSession.snapAngle) -> ModelerSkinHit? {
        var best: (ModelerSkinHit, Double)?
        for (c, run) in curves {
            for (a, b) in zip(run, run.dropFirst()) {
                let (t, p, gap) = ModelerPicker.closest(ray, a, b)
                guard t > 1e-6, t <= wall * 1.01 + 1e-6, gap / t <= angle, gap / t < (best?.1 ?? .infinity) else { continue }
                best = (.init(part: .curve(c), at: p), gap / t)
            }
        }
        return best?.0
    }

    /// The point the ray passes nearest, of `paths` only when given.
    func point(along ray: ModelerRay, wall: Double, of paths: Set<Int>?, angle: Double = ModelerSession.snapAngle * 1.5) -> ModelerSkinHit? {
        var best: (ModelerSkinHit, Double)?
        for (p, at) in points where paths?.contains(p.path) ?? true {
            let w = at - ray.origin
            let t = w.dot(ray.direction)
            guard t > 1e-6, t <= wall * 1.01 + 1e-6 else { continue }
            let score = (w - ray.direction * t).length / (t * ray.direction.length)
            if score <= angle, score < (best?.1 ?? .infinity) { best = (.init(part: .point(p), at: at), score) }
        }
        return best?.0
    }

    /// Whether a surface stands between the eye and `p`.
    public func isHidden(_ p: Vec3, from eye: Vec3) -> Bool {
        let ray = ModelerRay(origin: eye, direction: p - eye)
        let far = (p - eye).length
        // Cut edges sit a hair under what they were cut from, so what hides
        // one has to be a little clear of it.
        return min(surface(along: ray)?.t ?? .infinity, (piece(along: ray)?.t).map { $0 * 1.004 } ?? .infinity)
            < (1 - 1e-3) * far / max(ray.direction.length, 1e-12)
    }
}

/// The commands a person runs on picked curves and surfaces.
public enum ModelerSkinCommand: String, CaseIterable, Hashable, Sendable {
    case surface, trim, join, separate, makeSmooth, meetTouching, meetTangent, meetCurvature
    case cutPanel, soften, putBack
    case sectionsSolid, keepHeight, removeTrim, removeCut, keepPanel, turnLeft, turnRight

    public var title: String {
        switch self {
        case .surface: "Surface"
        case .trim: "Trim"
        case .join: "Join"
        case .separate: "Separate"
        case .makeSmooth: "Make Smooth"
        case .meetTouching: "Touching"
        case .meetTangent: "Tangent"
        case .meetCurvature: "Curvature"
        case .cutPanel: "Cut Panel"
        case .soften: "Soften Edge"
        case .putBack: "Put Panels Back"
        case .sectionsSolid: "Solid from Sections"
        case .keepHeight: "Keep Section Height"
        case .removeTrim: "Remove Trim"
        case .removeCut: "Remove Cut"
        case .keepPanel: "Keep Only This Panel"
        case .turnLeft: "Turn Seam Left"
        case .turnRight: "Turn Seam Right"
        }
    }

    public var meeting: ModelerSkin.Meeting? {
        switch self {
        case .meetTouching: .touch
        case .meetTangent: .tangent
        case .meetCurvature: .curvature
        default: nil
        }
    }

    /// What to pick first, when the pick does not suit it.
    public var need: String {
        switch self {
        case .surface: "Pick the curves first"
        case .trim: "Pick a surface and a curve across it"
        case .join: "Pick surfaces that share an edge"
        case .separate: "Pick a joined surface first"
        case .makeSmooth: "Pick a surface first"
        case .meetTouching, .meetTangent, .meetCurvature: "Pick a surface beside another"
        case .cutPanel: "Pick a curve over a surface"
        case .soften: "Pick an edge two surfaces share"
        case .putBack: "No panel is taken out"
        case .sectionsSolid: "Pick two or more closed curves"
        case .keepHeight: "Pick a surface run along two rails"
        case .removeTrim: "Pick a trimmed surface"
        case .removeCut: "Pick a panel, or the curve it was cut by"
        case .keepPanel: "Pick one panel first"
        case .turnLeft, .turnRight: "Pick a surface through closed curves"
        }
    }
}

/// What the panel says of picked curves and surfaces.
public struct ModelerSkinFacts: Hashable, Sendable {
    /// Surface, Curve, Point or Picked.
    public var title: String
    /// What it was named, else its kind or how many.
    public var note: String
    /// The one surface picked, for its finish.
    public var surface: Int?
    /// The one panel picked, for its finish.
    public var panel: Int?
    public var area: Double?
    public var length: Double?
    public var position: Vec3?
    /// How it was asked to meet its neighbours along the picked edges; nil
    /// when they differ.
    public var meeting: ModelerSkin.Meeting?
    /// The worst of those edges, measured; nil when there are none.
    public var angle: Double?
    public var bend: Double?
    /// The one picked edge, when two surfaces share it, as it is softened.
    public var softened: ModelerSoftSeamFacts?
    /// One edge two surfaces share is picked: it can be softened.
    public var softens = false
}

extension ModelerSession {

    /// What the panel says of the pick; nil with no curve or surface picked.
    public var skinFacts: ModelerSkinFacts? {
        guard let pick = skinPick else { return nil }
        let one = pick.surfaces.count == 1 && pick.curves.isEmpty && pick.panels.isEmpty ? pick.surfaces.first : nil
        var out = ModelerSkinFacts(title: "Picked", note: pick.countText, surface: one)
        func run(_ c: ModelerSkin.Curve) -> Double {
            (skinPicker.curves.first { $0.curve == c }?.run).map { r in zip(r, r.dropFirst()).reduce(0) { $0 + ($1.1 - $1.0).length } } ?? 0
        }
        if pick.point != nil {
            out.title = "Point"
            out.note = ""
            out.position = skinPoints(pick).first
            return out
        }
        if !pick.panels.isEmpty {
            if pick.curves.isEmpty, pick.surfaces.isEmpty { out.title = pick.panels.count == 1 ? "Panel" : "Panels" }
            let mine = skinPicker.pieces.filter { $0.mesh.isPanel && pick.panels.contains($0.mesh.id) }
            out.area = mine.reduce(0) { $0 + $1.mesh.area }
            if out.title == "Panel", let id = pick.panels.first {
                out.panel = id
                out.note = body.names?[id] ?? ""
            }
            return out
        }
        if pick.surfaces.isEmpty {
            out.title = pick.curves.count == 1 ? "Curve" : "Curves"
            if pick.curves.count == 1 {
                if case .path(let id) = pick.curves[0] { out.note = body.names?[id] ?? (body.paths?[id]?.closed == true ? "Closed" : "Open") } else { out.note = "Edge" }
            }
            out.length = pick.curves.reduce(0) { $0 + run($1) }
        } else {
            if pick.curves.isEmpty { out.title = pick.surfaces.count == 1 ? "Surface" : "Surfaces" }
            if let one { out.note = body.names?[one] ?? body.skins?[one]?.kind.word.capitalized ?? "" }
            out.area = body.skinMeshes().filter { pick.surfaces.contains($0.0) }.reduce(0) { $0 + $1.1.area }
        }
        out.softened = softSeam
        out.softens = out.softened != nil || seamInHand != nil
        let seams = meets(pick)
        if !seams.isEmpty {
            out.meeting = pickedMeeting
            let on = body.skinSeams().filter { s in seams.contains { $0.curve == s.curve && Set(s.surfaces) == [$0.surface, $0.other] } }
            out.angle = on.map(\.angle).max()
            out.bend = on.map(\.curvature).max()
        }
        return out
    }

    // MARK: What is under the pointer

    /// The curve, point or surface a click picks, by the pick mode; with none
    /// a point of a picked curve, else a curve, else the surface. Nothing
    /// behind a face, unless the view sees through.
    public func skinUnder(_ ray: ModelerRay) -> ModelerSkinHit? {
        guard !skinPicker.isEmpty else { return nil }
        var surface = skinPicker.surface(along: ray).map { (part: ModelerSkinHit.Part?.some(.surface($0.id)), t: $0.t) }
        if let p = skinPicker.piece(along: ray), p.t < (surface?.t ?? .infinity) { surface = p }
        let cage = cagePicker.surface(along: ray)
        // A smooth object under its own panels is not what hides them.
        let cut = cage.flatMap { body.finishes?[$0.cage] } != nil ? 1.01 : 1
        let solid = min(picker.face(along: ray)?.t ?? .infinity, (cage?.t ?? .infinity) * cut)
        let wall = seesThrough ? .infinity : min(surface?.t ?? .infinity, solid) * (surface?.part == nil ? 1 : 1.004)
        let skin = surface.flatMap { s -> ModelerSkinHit? in
            guard let part = s.part, s.t <= solid * 1.0001 else { return nil }
            return ModelerSkinHit(part: part, at: ray.point(at: s.t))
        }
        switch pickMode {
        case .vertex?: return skinPicker.point(along: ray, wall: wall, of: nil)
        case .edge?: return skinPicker.curve(along: ray, wall: wall)
        case .face?: return skin
        case nil:
            let shown = Set((skinPick?.curves ?? []).compactMap { if case .path(let id) = $0 { id } else { nil } } + [skinPick?.point?.path].compactMap { $0 })
            if !shown.isEmpty, let p = skinPicker.point(along: ray, wall: wall, of: shown) { return p }
            return skinPicker.curve(along: ray, wall: wall) ?? skin
        }
    }

    // MARK: Picking

    /// Select's click: picks what is under the ray. False when nothing is.
    mutating func pickSkin(_ ray: ModelerRay, _ change: ModelerPickChange) -> Bool {
        guard let hit = skinUnder(ray) else {
            if change == .replace { skinPick = nil }
            return false
        }
        setSkinPick(applying(hit, change))
        return true
    }

    private func applying(_ hit: ModelerSkinHit, _ change: ModelerPickChange) -> ModelerSkinPick? {
        var out = change == .replace ? ModelerSkinPick() : skinPick ?? ModelerSkinPick()
        func settle<T: Hashable>(_ list: inout [T], _ one: T) {
            let had = list.contains(one)
            list.removeAll { $0 == one }
            if change == .replace || change == .add || (change == .toggle && !had) { list.append(one) }
        }
        switch hit.part {
        case .point(let p):
            out.point = change == .remove || (change == .toggle && out.point == p) ? nil : p
            // Its curve stays picked, so its other points go on showing.
            if change == .replace { out.curves = [.path(p.path)] }
        case .curve(let c):
            out.point = nil
            settle(&out.curves, c)
        case .surface(let id):
            out.point = nil
            settle(&out.surfaces, id)
            out.at[id] = out.surfaces.contains(id) ? hit.at : nil
        case .panel(let id):
            out.point = nil
            settle(&out.panels, id)
        }
        return out.isEmpty ? nil : out
    }

    /// Sets the pick (what a command leaves picked); any other is let go.
    public mutating func setSkinPick(_ pick: ModelerSkinPick?) {
        if pick != nil {
            picks = []
            cagePick = nil
            pickedGuide = nil
        }
        skinPick = pick.flatMap { fitting($0, body) }
    }

    /// A right-click: what is under it is picked, unless it is part of the
    /// pick already.
    public mutating func pickSkinUnderMenu(_ hit: ModelerSkinHit) {
        let held: Bool = switch hit.part {
        case .point(let p): skinPick?.point == p
        case .curve(let c): skinPick?.curves.contains(c) == true
        case .surface(let id): skinPick?.surfaces.contains(id) == true
        case .panel(let id): skinPick?.panels.contains(id) == true
        }
        if !held { setSkinPick(applying(hit, .replace)) }
    }

    /// Picks surfaces `ids` alone.
    public mutating func pickSkins(_ ids: [Int]) {
        var pick = ModelerSkinPick()
        pick.surfaces = ids
        setSkinPick(pick)
    }

    /// The pick as it still fits `body`.
    func fitting(_ pick: ModelerSkinPick, _ body: ModelerBody) -> ModelerSkinPick? {
        var out = pick
        out.surfaces = pick.surfaces.filter { body.skins?[$0] != nil }
        out.panels = pick.panels.filter { id in (body.finishes ?? [:]).values.contains { $0.panels?[id].map { $0.gone != true } ?? false } }
        out.curves = pick.curves.filter { c in
            switch c {
            case .path(let id): body.paths?[id] != nil
            case .side(let s, _): body.skins?[s] != nil
            }
        }
        if let p = pick.point, !(body.paths?[p.path]?.anchors.indices.contains(p.index) ?? false) { out.point = nil }
        return out.isEmpty ? nil : out
    }

    /// What to draw of the pick and of what is under the pointer.
    public struct SkinMarks: Sendable {
        /// Picked curves, and the outline of picked surfaces.
        public var picked: [[Vec3]] = []
        /// The points of picked curves.
        public var points: [Vec3] = []
        /// The picked point, or the one a press would take.
        public var hot: Vec3?
        public var hotPicked = false
        public var hover: [[Vec3]] = []
    }

    public var skinMarks: SkinMarks {
        var out = SkinMarks()
        let shown = preview ?? body
        func panel(_ id: Int) -> [[Vec3]] { skinPicker.pieces.first { $0.mesh.isPanel && $0.mesh.id == id }?.mesh.mesh.edgeLines ?? [] }
        func outline(_ id: Int, _ body: ModelerBody) -> [[Vec3]] {
            // Coarse only while it is dragged, as the surface is drawn then.
            body.skinMeshes(detail: preview == nil ? .standard : .coarse).first { $0.0 == id }?.1.edgeLines ?? []
        }
        func run(_ c: ModelerSkin.Curve, _ body: ModelerBody) -> [Vec3] {
            if case .path(let id) = c { return body.pathPoints(id) }
            return skinPicker.curves.first { $0.curve == c }?.run ?? []
        }
        func at(_ p: ModelerCurvePoint, _ body: ModelerBody) -> Vec3? {
            (body.paths?[p.path]?.anchors).flatMap { $0.indices.contains(p.index) ? $0[p.index] : nil }
        }
        if let pick = skinPick {
            out.picked = pick.curves.map { run($0, shown) } + pick.surfaces.flatMap { outline($0, shown) } + pick.panels.flatMap(panel)
            for case .path(let id) in pick.curves { out.points += shown.paths?[id]?.anchors ?? [] }
            if let p = pick.point {
                out.hot = at(p, shown)
                out.hotPicked = true
            }
        }
        guard tool == .select, draft == nil, let hit = hoverSkin else { return out }
        switch hit.part {
        case .point(let p):
            if skinPick?.point != p, out.hot == nil { out.hot = at(p, body) }
        case .curve(let c):
            if skinPick?.curves.contains(c) != true { out.hover = [run(c, body)] }
        case .surface(let id):
            if skinPick?.surfaces.contains(id) != true { out.hover = outline(id, body) }
        case .panel(let id):
            if skinPick?.panels.contains(id) != true { out.hover = panel(id) }
        }
        return out
    }

    // MARK: Dragging

    /// Whether a press with Select takes hold of something here: a curve or a
    /// point (a surface is only picked).
    public func skinGrab(_ ray: ModelerRay) -> ModelerSkinHit? {
        guard tool == .select, draft == nil, let hit = skinUnder(ray) else { return nil }
        switch hit.part {
        case .surface, .panel, .curve(.side): return nil
        case .point, .curve(.path): return hit
        }
    }

    /// Select's press on a curve or a point: picks it and starts dragging it.
    mutating func pressSkin(_ hit: ModelerSkinHit, ray: ModelerRay) {
        let held: Bool = switch hit.part {
        case .point(let p): skinPick?.point == p
        case .curve(let c): skinPick?.curves.contains(c) == true && skinPick?.point == nil
        case .surface, .panel: false
        }
        if !held { setSkinPick(applying(hit, shiftHeld ? .add : .replace)) }
        guard let pick = skinPick else { return }
        startSkinMove(pick, grab: hit.at, ray: ray)
    }

    private mutating func startSkinMove(_ pick: ModelerSkinPick, grab: Vec3, ray: ModelerRay) {
        lastCopy = nil
        moving = []
        movingSkin = pick
        inference = nil
        preview = nil
        let plane = Self.facingPlane(through: grab, ray)
        draft = .move(grab: grab, plane: plane, to: grab)
    }

    /// Move, Rotate or Scale's press with curves picked (a surface stands for
    /// the curves it is made from). False when there is none to take.
    mutating func pressToMoveSkin(_ ray: ModelerRay) -> Bool {
        guard [.move, .rotate, .scale].contains(tool), picks.isEmpty, cagePick == nil else { return false }
        let hit = skinUnder(ray)
        if skinPick == nil, let hit { setSkinPick(applying(hit, .replace)) }
        guard let pick = skinPick else { return false }
        let points = skinPoints(pick)
        guard !points.isEmpty else { return false }
        let middle = points.reduce(Vec3.zero, +) * (1 / Double(points.count))
        let grab = hit?.at ?? middle
        startSkinMove(pick, grab: grab, ray: ray)
        let plane = Self.facingPlane(through: grab, ray)
        if tool == .rotate { draft = .rotate(plane: plane, centre: grab, base: nil, to: grab) }
        if tool == .scale {
            guard pick.point == nil, let anchor = scaleAnchor(grab: grab, aboutMiddle: copyFace), (grab - anchor).length > 1e-6 else {
                cancel()
                return true
            }
            draft = .scale(anchor: anchor, grab: grab, factors: Vec3(1, 1, 1))
        }
        return true
    }

    /// The drawn curves a pick moves.
    private func movedPaths(_ pick: ModelerSkinPick) -> [Int] {
        var out = Set<Int>()
        for case .path(let id) in pick.curves { out.insert(id) }
        for s in pick.surfaces { out.formUnion(body.skins?[s]?.paths ?? []) }
        return out.sorted()
    }

    /// The points a pick moves, where they are.
    func skinPoints(_ pick: ModelerSkinPick) -> [Vec3] {
        if let p = pick.point { return (body.paths?[p.path]?.anchors).flatMap { $0.indices.contains(p.index) ? [$0[p.index]] : nil } ?? [] }
        return movedPaths(pick).flatMap { body.pathPoints($0) }
    }

    /// What Frame Selection frames.
    func skinBox(_ pick: ModelerSkinPick) -> [Vec3] {
        if pick.point != nil { return skinPoints(pick) }
        return skinPicker.curves.filter { pick.curves.contains($0.curve) }.flatMap(\.run)
            + skinPicker.surfaces.filter { pick.surfaces.contains($0.id) }.flatMap { $0.corners.flatMap { [$0.0, $0.1, $0.2] } }
            + skinPicker.pieces.filter { p in p.mesh.isPanel ? pick.panels.contains(p.mesh.id) : !Set(p.mesh.owner).isDisjoint(with: pick.surfaces) }
                .flatMap(\.mesh.mesh.positions)
    }

    /// The step `pick` moved by `motion` is.
    func skinMoveStep(_ pick: ModelerSkinPick, _ motion: ModelerMotion) -> ModelerStep? {
        if let p = pick.point, let at = skinPoints(pick).first {
            let d = motion.apply(at) - at
            return d.length > 1e-9 ? .skin(.movePoint(.id(p.path), point: p.index, by: d, to: nil)) : nil
        }
        let ids = movedPaths(pick)
        return ids.isEmpty ? nil : .skin(.moveCurves(ids.map { .id($0) }, motion))
    }

    /// The body with the pick moved, to draw while it is dragged.
    func movedSkin(_ pick: ModelerSkinPick, _ motion: ModelerMotion) -> ModelerBody? {
        guard let step = skinMoveStep(pick, motion) else { return nil }
        var trial = body
        return (try? trial.run([step])) == nil ? nil : trial
    }

    // MARK: Commands

    /// The steps `command` makes of the pick; nil when the pick does not suit
    /// it.
    public func skinCommand(_ command: ModelerSkinCommand) -> [ModelerStep]? {
        switch command {
        case .cutPanel: return cutPanelSteps()
        case .soften: return softenSeamStep()
        case .putBack: return putBackSteps()
        case .sectionsSolid, .keepHeight, .removeTrim, .removeCut, .keepPanel, .turnLeft, .turnRight: return moreSkinSteps(command)
        default: break
        }
        guard let pick = skinPick else { return nil }
        switch command {
        case .cutPanel, .soften, .putBack, .sectionsSolid, .keepHeight, .removeTrim, .removeCut, .keepPanel, .turnLeft, .turnRight: return nil
        case .surface:
            guard suits(.surface) else { return nil }
            return [.skin(.make(body.skinDraft(through: pick.curves), name: nil, reshape: nil))]
        case .trim:
            let cuts = cutters(pick)
            guard !cuts.isEmpty, !pick.surfaces.isEmpty else { return nil }
            return pick.surfaces.flatMap { s in
                cuts.map { path -> ModelerStep in
                    let keep = pick.at[s] ?? skinPicker.surfaces.first { $0.id == s }?.middle ?? .zero
                    return .skin(.trim(.id(s), with: .id(path), keep: .near(keep), along: nil))
                }
            }
        case .join:
            let ids = joining(pick)
            return ids.count >= 2 ? [.skin(.join(ids.map { .id($0) }))] : nil
        case .separate:
            let ids = (body.skinJoins ?? [:]).filter { !Set($0.value).isDisjoint(with: pick.surfaces) }.keys.sorted()
            return ids.isEmpty ? nil : ids.map { .skin(.unjoin($0)) }
        case .makeSmooth:
            return pick.surfaces.isEmpty ? nil : [.skin(.smooth(pick.surfaces.map { .id($0) }, density: 8))]
        case .meetTouching, .meetTangent, .meetCurvature:
            guard let m = command.meeting else { return nil }
            let targets = meets(pick)
            return targets.isEmpty ? nil : targets.map { t in
                .skin(.meet(.id(t.surface), nil, [.init(curve: Self.choice(t.curve), surface: .id(t.other), meeting: m)]))
            }
        }
    }

    /// Whether the pick is the kind of thing `command` works on: quick, for a
    /// menu (`skinCommand` works the steps out).
    public func suits(_ command: ModelerSkinCommand) -> Bool {
        if command == .putBack { return !panelsTakenOut.isEmpty }
        guard let pick = skinPick else { return false }
        switch command {
        case .cutPanel: return !newCuts(pick).isEmpty && (body.skins != nil || body.sweeps?.isEmpty == false || body.cages?.isEmpty == false)
        case .soften: return seamInHand != nil && softSeam == nil
        case .putBack: return false
        case .surface:
            if pick.curves.count == 1, case .path(let id) = pick.curves[0] { return body.paths?[id]?.closed == true }
            return pick.curves.count >= 1
        case .trim: return !pick.surfaces.isEmpty && !cutters(pick).isEmpty
        case .join: return pick.surfaces.count >= 2 || (pick.surfaces.count == 1 && (body.skins?.count ?? 0) > 1)
        case .separate: return (body.skinJoins ?? [:]).values.contains { !Set($0).isDisjoint(with: pick.surfaces) }
        case .makeSmooth: return !pick.surfaces.isEmpty
        case .meetTouching, .meetTangent, .meetCurvature: return (body.skins?.count ?? 0) > 1
        case .sectionsSolid: return pick.surfaces.isEmpty && pick.curves.count > 1 && pick.curves.allSatisfy(isClosed)
        case .keepHeight, .removeTrim, .removeCut, .keepPanel, .turnLeft, .turnRight: return moreSkinSteps(command) != nil
        }
    }

    static func choice(_ c: ModelerSkin.Curve) -> ModelerCurveChoice {
        switch c {
        case .path(let id): .id(id)
        case .side(let s, let i): .side(.id(s), i)
        }
    }

    private func cutters(_ pick: ModelerSkinPick) -> [Int] {
        pick.curves.compactMap { c in
            guard case .path(let id) = c, !pick.surfaces.contains(where: { body.skins?[$0]?.madeFrom.contains(c) == true }) else { return nil }
            return id
        }
    }

    /// The surfaces a join takes: those picked, or with one picked every one
    /// reached from it across shared edges.
    private func joining(_ pick: ModelerSkinPick) -> [Int] {
        guard pick.surfaces.count == 1, let first = pick.surfaces.first else { return pick.surfaces }
        let pairs = body.skinSeams().map { Set($0.surfaces) }
        var reached: Set<Int> = [first]
        while true {
            let more = pairs.filter { !$0.isDisjoint(with: reached) }.reduce(reached) { $0.union($1) }
            if more == reached { return reached.sorted() }
            reached = more
        }
    }

    /// The seams a meeting is set on: along the picked curves, and of the
    /// picked surfaces; every edge of the surfaces with no curve picked.
    public func meets(_ pick: ModelerSkinPick) -> [(surface: Int, curve: ModelerSkin.Curve, other: Int)] {
        var out: [(Int, ModelerSkin.Curve, Int)] = []
        for s in body.skinSeams() {
            guard pick.curves.isEmpty || pick.curves.contains(s.curve), s.surfaces.count == 2,
                  pick.surfaces.isEmpty ? !pick.curves.isEmpty : !Set(pick.surfaces).isDisjoint(with: s.surfaces) else { continue }
            // The picked one bends to its neighbour, unless the neighbour
            // already hangs on it.
            let (a, b) = (s.surfaces[0], s.surfaces[1])
            let first = pick.surfaces.contains(a) && !pick.surfaces.contains(b) ? a : b
            let order = first == a ? [(a, b), (b, a)] : [(b, a), (a, b)]
            guard let (one, other) = order.first(where: { !body.hangs($0.1, on: $0.0) }) else { continue }
            out.append((one, s.curve, other))
        }
        return out
    }

    /// The meeting asked for along the picked seams, when it is one and the
    /// same: what a menu ticks.
    public var pickedMeeting: ModelerSkin.Meeting? {
        guard let pick = skinPick else { return nil }
        let said = Set(meets(pick).map { t in
            [t.surface, t.other].lazy.compactMap { id in body.skins?[id]?.seams?.first { $0.curve == t.curve }?.meeting }.first ?? .touch
        })
        return said.count == 1 ? said.first : nil
    }

    /// Delete on curves and surfaces: the surfaces, then the curves nothing
    /// is made from.
    var skinDeletion: [ModelerStep]? {
        guard let pick = skinPick else { return nil }
        var steps: [ModelerStep] = pick.panels.map { .finish(.panel(.id($0), open: true, name: nil)) }
        // One made from or matched to another goes before it.
        var left = Set(pick.surfaces)
        while !left.isEmpty {
            guard let id = left.sorted().last(where: { id in !left.contains { $0 != id && body.hangs($0, on: id) } }) else { return nil }
            steps.append(.skin(.erase(.id(id))))
            left.remove(id)
        }
        if pick.point == nil {
            for case .path(let id) in pick.curves {
                // What was cut along it is whole again.
                for f in (body.finishes ?? [:]).values { for (k, c) in f.cuts ?? [:] where c.path == id { steps.append(.finish(.uncut(k))) } }
                steps.append(.erasePath(id))
            }
        }
        guard !steps.isEmpty else { return nil }
        var trial = body
        return (try? trial.run(steps)) == nil ? nil : steps
    }

    /// Why surfaces were refused, as a short label.
    static func skinLabel(_ words: String) -> String {
        let said: [(String, String)] = [
            ("close a loop", "Those curves leave a gap"), ("misses", "The curves do not all cross"), ("at least two curves each way", "Use two curves each way"),
            ("some are open", "Mix of open and closed curves"), ("does not reach both rails", "The curve misses a rail"),
            ("made from", "A surface is made from it"), ("shares no edge", "They share no edge"), ("never crosses", "The curve misses the surface"),
            ("hang on itself", "The other already follows it"), ("is trimmed", "Make it smooth before trimming"),
        ]
        return said.first { words.contains($0.0) }?.1 ?? "Those curves make no surface"
    }
}

extension ModelerBody {

    /// Whether surface `a` is made from or matched to `b`, through any others.
    public func hangs(_ a: Int, on b: Int) -> Bool {
        var seen: Set<Int> = [a], next = [a]
        while let id = next.popLast() {
            for other in skins?[id]?.surfaces ?? [] where seen.insert(other).inserted { next.append(other) }
        }
        return a != b && seen.contains(b)
    }

    /// The surface picked curves describe: one closed curve or a loop of
    /// them is filled; two sets that cross are a network; a curve from rail to
    /// rail is swept along them; anything else is lofted through in order.
    public func skinDraft(through curves: [ModelerSkin.Curve]) -> ModelerSkinStep.Draft {
        func draft(_ kind: ModelerSkin.Kind, _ c: [ModelerSkin.Curve], rails: [ModelerSkin.Curve]? = nil) -> ModelerSkinStep.Draft {
            var d = ModelerSkinStep.Draft(kind: kind, curves: c.map(ModelerSession.choice))
            d.rails = rails?.map(ModelerSession.choice)
            return d
        }
        func works(_ skin: ModelerSkin) -> Bool {
            var trial = self
            return (try? trial.addSkin(skin)) != nil
        }
        let loft = draft(.loft, curves)
        if curves.count == 1 { return draft(.edges, curves) }
        // Two curves with no ends together are a loft, not a patch.
        let ends = curves.compactMap { c -> (Vec3, Vec3)? in
            guard case .path(let id) = c, let p = paths?[id], !p.closed else { return nil }
            let a = pathPoints(id)
            return a.first.flatMap { f in a.last.map { (f, $0) } }
        }
        if ends.count == curves.count, curves.count == 2 {
            let (a, b) = (ends[0], ends[1])
            let size = max((a.0 - a.1).length, (b.0 - b.1).length)
            if min((a.0 - b.0).length, (a.0 - b.1).length, (a.1 - b.0).length, (a.1 - b.1).length) > 0.004 * size { return loft }
        }
        if works(.init(kind: .edges, curves: curves)) { return draft(.edges, curves) }
        if curves.count >= 4, works(.init(kind: .network, curves: curves)) { return draft(.network, curves) }
        if curves.count >= 3 {
            // Two rails and what runs between them, whichever were picked
            // first.
            let n = curves.count
            for (i, j) in [(0, 1), (0, n - 1), (n - 2, n - 1)] + (0..<n).flatMap({ i in (i + 1..<n).map { (i, $0) } }) where i < j {
                let rest = curves.indices.filter { $0 != i && $0 != j }.map { curves[$0] }
                if works(.init(kind: .rails, curves: rest, rails: [curves[i], curves[j]])) {
                    return draft(.rails, rest, rails: [curves[i], curves[j]])
                }
                if n > 8 { break }
            }
        }
        return loft
    }
}
