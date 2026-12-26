import Foundation

// MARK: - What Properties offers for the pick while modelling
//
// `modeler.html`, "Properties, one panel per pick". The heading says what is
// picked in plain words, the values under it are the ones that matter for it,
// and two or three buttons do what people do most to it. The rules here:
//
// * A size is a field only when some typed number really lands
//   (`ModelerPickFacts.sizable`), so there is never a box that does nothing;
//   a round face's width or an area is plain text.
// * A part (or several) takes a size, stretched one way, or, when it has
//   circles in it that would turn oval, grown evenly so it keeps its
//   proportions; and a place: its middle along the two ground lines and how
//   far its underside is off the ground.
// * A smooth body says how smooth it is and how big, and takes both.
// * The actions are the right-click menu's own.

/// A size or place of a part, as its box reads it, in metres.
public enum ModelerBoxValue: String, CaseIterable, Hashable, Sendable {
    case width, depth, height, x, y, offGround

    public static let sizes: [ModelerBoxValue] = [.width, .depth, .height]
    public static let places: [ModelerBoxValue] = [.x, .y, .offGround]

    public var title: String {
        switch self {
        case .width: "Width"
        case .depth: "Depth"
        case .height: "Height"
        case .x: "X"
        case .y: "Y"
        case .offGround: "Off Ground"
        }
    }

    public var isSize: Bool { Self.sizes.contains(self) }

    /// The way it runs: width and X along the red line, depth and Y along
    /// the green one, height and Off Ground up.
    var axis: Vec3 {
        switch self {
        case .width, .x: Vec3(1, 0, 0)
        case .depth, .y: Vec3(0, 0, 1)
        case .height, .offGround: Vec3(0, 1, 0)
        }
    }

    public func read(_ box: (Vec3, Vec3)) -> Double {
        let lo = box.0.dot(axis), hi = box.1.dot(axis)
        switch self {
        case .width, .depth, .height: return hi - lo
        case .x, .y: return (lo + hi) / 2
        case .offGround: return lo
        }
    }

    /// The motion that makes it `value` for `bodies` standing in `box`: a
    /// move, a stretch one way, or an even growth when a stretch would bend
    /// one of them. A size keeps the middle where it stands and the
    /// underside where it is. Nil when there is nothing to do or none works.
    public func motion(to value: Double, box: (Vec3, Vec3), bodies: [ModelerBody]) -> ModelerMotion? {
        let now = read(box)
        guard value.isFinite, now.isFinite, abs(value - now) > 1e-9 else { return nil }
        guard isSize else { return .move(axis * (value - now)) }
        guard value > ModelerBody.tolerance * 100, now > ModelerBody.tolerance * 100 else { return nil }
        let k = value / now
        let stands = Vec3((box.0.x + box.1.x) / 2, box.0.y, (box.0.z + box.1.z) / 2)
        let oneWay = Vec3(1 + (k - 1) * axis.x, 1 + (k - 1) * axis.y, 1 + (k - 1) * axis.z)
        return [oneWay, Vec3(k, k, k)].lazy
            .map { ModelerMotion.scale(centre: stands, factors: $0) }
            .first { motion in
                bodies.allSatisfy { body in
                    var trial = body
                    return (try? trial.moveWhole(motion)) != nil
                }
            }
    }

    /// The values that can be typed. A component's copies share one body,
    /// so with one among them only the place can.
    public static func settable(_ bodies: [ModelerBody], box: (Vec3, Vec3), holdsCopies: Bool = false) -> Set<ModelerBoxValue> {
        var out = Set(places)
        guard !holdsCopies else { return out }
        for size in sizes where size.motion(to: size.read(box) * 1.05, box: box, bodies: bodies) != nil { out.insert(size) }
        return out
    }
}

// MARK: - Actions

/// A button under the pick's values, and the row of the same name in its
/// right-click menu.
public enum ModelerPickAction: String, CaseIterable, Hashable, Sendable {
    case divide, round, makeSharp
    case pushPull, offset
    case editPart, setHinge, moveHinge, makeComponent, makeUnique, group
    case extrude, inset, loopCut, slide, crease, merge, dissolve

    public var title: String {
        switch self {
        case .divide: "Divide"
        case .round: "Round"
        case .makeSharp: "Make Sharp"
        case .pushPull: ModelerTool.pushPull.title
        case .offset: ModelerTool.offset.title
        case .editPart: "Edit Part"
        case .setHinge: "Set Hinge\u{2026}"
        case .moveHinge: "Move Hinge\u{2026}"
        case .makeComponent: "Make Component"
        case .makeUnique: "Make Unique"
        case .group: "Group"
        case .extrude, .inset, .loopCut, .slide, .crease, .merge, .dissolve: cageCommand?.title ?? ""
        }
    }

    /// The smooth body command it runs.
    public var cageCommand: ModelerCageCommand? {
        switch self {
        case .extrude: .extrude
        case .inset: .inset
        case .loopCut: .loopCut
        case .slide: .slide
        case .crease: .crease
        case .merge: .merge
        case .dissolve: .dissolve
        default: nil
        }
    }

    public static func edge(softened: Bool, softens: Bool) -> [ModelerPickAction] {
        softened ? [.divide, .makeSharp] : softens ? [.divide, .round] : [.divide]
    }

    public static func face(isFlat: Bool) -> [ModelerPickAction] { isFlat ? [.pushPull, .offset] : [] }

    public static func part(isGroup: Bool, hinged: Bool, isComponent: Bool) -> [ModelerPickAction] {
        [.editPart, hinged ? .moveHinge : .setHinge, isComponent ? .makeUnique : .makeComponent]
    }

    /// What suits the part of a smooth body picked; none with it only shown.
    public static func smooth(_ pick: ModelerCagePick?) -> [ModelerPickAction] {
        guard let pick else { return [] }
        if !pick.faces.isEmpty { return [.extrude, .inset, .loopCut] }
        if !pick.edges.isEmpty { return [.loopCut, .slide, .crease] }
        return pick.points.count > 1 ? [.merge, .dissolve] : pick.points.isEmpty ? [] : [.crease, .dissolve]
    }
}

// MARK: - Sizes of a face, an edge and the model

extension ModelerPickFacts {

    /// The sizes of `pick` (nil: the whole body) some typed number lands
    /// for. A size not here is read, never offered as a field.
    public static func sizable(_ pick: ModelerPick?, in body: ModelerBody) -> Set<Dimension> {
        let asked: [Dimension] = switch pick {
        case .face?: [.width, .height]
        case .edge?: [.length]
        case .vertex?, .roundPoint?: []
        case nil: [.width, .depth, .height]
        }
        return Set(asked.filter { size in
            guard let now = reading(size, of: pick, in: body), now > ModelerBody.tolerance * 100 else { return false }
            return [1.05, 0.95].contains { steps(setting: size, to: now * $0, of: pick, in: body) != nil }
        })
    }

    /// `dimension` of `pick` as the panel reads it; nil when it has none.
    public static func reading(_ dimension: Dimension, of pick: ModelerPick?, in body: ModelerBody) -> Double? {
        switch (facts(of: pick, in: body), dimension) {
        case (.face(let f), .width): f.width
        case (.face(let f), .height): f.height
        case (.edge(let e), .length): e.length
        case (.model(let m), .width): m.width
        case (.model(let m), .depth): m.depth
        case (.model(let m), .height): m.height
        default: nil
        }
    }
}

// MARK: - A smooth body

/// What the panel says of a smooth body.
public struct ModelerSmoothFacts: Hashable, Sendable {
    public var id: Int
    /// How finely it is rounded in the view, 0 (flat sides) to
    /// `ModelerCage.maxLevel`, and in the final picture.
    public var level: Int
    public var finalLevel: Int
    /// How many of its points, edges or faces are picked: "1 face".
    public var picked: String?
    /// The box round its smooth surface, as the model's own size reads it.
    public var low: Vec3
    public var high: Vec3
}

extension ModelerCage {
    /// The view's and the final picture's levels for a typed smoothness: the
    /// final picture stays as much finer than the view as it was, and flat
    /// sides (0) are flat in both.
    public static func levels(smoothness: Int, from now: (view: Int, render: Int)) -> (view: Int, render: Int) {
        let view = min(max(smoothness, 0), maxLevel)
        guard view > 0 else { return (view: 0, render: 0) }
        let finer = now.view == 0 && now.render == 0 ? 1 : max(0, now.render - now.view)
        return (view: view, render: min(view + finer, maxLevel))
    }
}

extension ModelerSession {

    /// What the panel says of the smooth body picked, or of the only thing
    /// in the body when that is one; nil otherwise.
    public var smoothFacts: ModelerSmoothFacts? {
        let alone = picks.isEmpty && skinPick == nil && body.faces.isEmpty && (body.skins ?? [:]).isEmpty
            && (body.sweeps ?? [:]).isEmpty && (body.paths ?? [:]).isEmpty
        guard cagePick != nil || alone, let id = cageInFocus, let cage = body.cages?[id],
              let mesh = try? cage.mesh(level: cage.renderLevel), let first = mesh.positions.first else { return nil }
        let (low, high) = mesh.positions.reduce((first, first)) { box, p in
            (Vec3(min(box.0.x, p.x), min(box.0.y, p.y), min(box.0.z, p.z)),
             Vec3(max(box.1.x, p.x), max(box.1.y, p.y), max(box.1.z, p.z)))
        }
        return ModelerSmoothFacts(id: id, level: cage.viewLevel, finalLevel: cage.renderLevel,
                                  picked: cagePick.map(\.countText).flatMap { $0.isEmpty ? nil : $0 }, low: low, high: high)
    }

    /// The step sizing the smooth body so `size` reads `value` metres, its
    /// middle and its underside where they were. A smooth surface follows
    /// its cage in step, so the number lands exactly.
    public func smoothSizeStep(_ size: ModelerBoxValue, to value: Double) -> ModelerStep? {
        guard size.isSize, let facts = smoothFacts, let cage = body.cages?[facts.id],
              let motion = size.motion(to: value, box: (facts.low, facts.high), bodies: []) else { return nil }
        return .cage(facts.id, .transform(points: Set(cage.points.indices), faces: [], edges: [], motion))
    }

    /// The step setting how smooth it is, the final picture with it.
    public func smoothnessStep(_ level: Int) -> ModelerStep? {
        guard let facts = smoothFacts else { return nil }
        let next = ModelerCage.levels(smoothness: level, from: (view: facts.level, render: facts.finalLevel))
        return cageLevelsStep(view: next.view, render: next.render)
    }

    /// Push Pull or Offset taken up on the face picked: it follows the
    /// pointer until a click, or takes a typed distance and Return. False
    /// for any other tool or pick.
    @discardableResult
    public mutating func startOnPickedFace(_ tool: ModelerTool) -> Bool {
        guard tool == .pushPull || tool == .offset,
              let face = picks.reversed().lazy.compactMap({ pick -> Int? in if case .face(let f) = pick { f } else { nil } }).first,
              case .plane(let plane)? = body.faces[face]?.surface else { return false }
        let ring = picker.soft?.faceOutlines[face]?.first ?? body.outline(of: face) ?? []
        let middle = ring.isEmpty ? plane.origin : ring.reduce(Vec3.zero, +) * (1 / Double(ring.count))
        setTool(tool)
        startDraft(on: face, plane: plane, at: middle)
        return true
    }
}

// MARK: - A point

extension ModelerPickFacts {
    /// The step that puts the corner `id` where `value` reads `metres`; nil
    /// when a face it holds would have to bend.
    public static func pointSteps(_ value: ModelerBoxValue, to metres: Double, of id: Int, in body: ModelerBody) -> [ModelerStep]? {
        guard let p = body.vertices[id]?.position,
              let motion = value.isSize ? nil : value.motion(to: metres, box: (p, p), bodies: []) else { return nil }
        let steps = [ModelerStep.transform([.vertex(id)], motion)]
        var trial = body
        return (try? trial.run(steps)) != nil ? steps : nil
    }

    /// The same for any picked point. The end of a round goes with the corner
    /// the round was made at, and only a step that leaves it reading the
    /// number typed is handed back.
    public static func pointSteps(_ value: ModelerBoxValue, to metres: Double, of pick: ModelerPick, in body: ModelerBody) -> [ModelerStep]? {
        if case .vertex(let id) = pick { return pointSteps(value, to: metres, of: id, in: body) }
        guard let p = ModelerPicker(body).place(of: pick),
              let motion = value.isSize ? nil : value.motion(to: metres, box: (p, p), bodies: []) else { return nil }
        let steps = [ModelerStep.transform([pick], motion)]
        var trial = body
        guard (try? trial.run(steps)) != nil, let now = ModelerPicker(trial).place(of: pick),
              abs(value.read((now, now)) - metres) < 1e-6 else { return nil }
        return steps
    }
}

// MARK: - Whose surfaces they are

/// What the panel calls the parts picked whole.
public struct ModelerPartHeading: Hashable, Sendable {
    /// The chip on the Properties header: Part, Group or Parts.
    public var kind: String
    public var title: String
    public var note: String?
}

extension ModelerPartTree {

    /// "Part: Left Door", "Group: Door L" with how many parts it holds, or
    /// "Parts" with how many are picked; nil when none of `ids` is here.
    public func heading(of ids: [UUID]) -> ModelerPartHeading? {
        let rows = ids.compactMap { node($0) }
        guard let first = rows.first else { return nil }
        guard rows.count == 1 else { return ModelerPartHeading(kind: "Parts", title: "Parts", note: "\(rows.count) picked") }
        guard first.isGroup else {
            return ModelerPartHeading(kind: "Part", title: "Part: \(first.name)", note: isComponent(first.id) ? "Component" : nil)
        }
        let n = parts(in: first.id).count
        return ModelerPartHeading(kind: "Group", title: "Group: \(first.name)", note: n == 1 ? "1 part" : "\(n) parts")
    }

    /// Where the part `id`'s face numbers start in the model's file; 0 for
    /// the loose body.
    private func start(of id: UUID?) -> Int {
        guard let id, let n = parts.firstIndex(where: { $0.id == id }) else { return 0 }
        return ModelerAssembly.block * (n + 1)
    }

    /// The model file's name for the surface `number` of `kind` ("Face",
    /// "Surface", "Panel") of the part `id` (nil: the loose body), as it is
    /// numbered while the part is open.
    public func surface(_ kind: String, _ number: Int, in id: UUID?) -> String { "\(kind)\(start(of: id) + number)" }

    /// The surfaces among `names` that belong to the parts inside `ids`.
    public func surfaces(of ids: [UUID], in names: [String]) -> [String] {
        let mine = Set(ids.flatMap { parts(in: $0).map(\.id) })
        let blocks = Set(parts.enumerated().filter { mine.contains($0.element.id) }.map { $0.offset + 1 })
        return names.filter { name in
            guard let number = Int(name.drop { !$0.isNumber }) else { return false }
            return blocks.contains(number / ModelerAssembly.block)
        }
    }
}
