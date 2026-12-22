import Foundation

// MARK: - Steps that cut panels, give thickness and soften edges
//
// What a person does by hand in the modelling view and an agent does with
// model_solid, on a surface, a join of surfaces, a smooth object or a swept
// body: cut it along a curve into panels with an even gap, take a panel out
// or put it back, give it a thickness, soften the edge two surfaces share;
// and on a solid of flat faces, hollow it.

public enum ModelerFinishStep: Hashable, Sendable {
    /// How an edge is rolled and how wide the gap is; nil keeps what it is
    /// (the usual, for a new cut).
    public struct Numbers: Hashable, Sendable {
        public var gap: Double?, roll: Double?, depth: Double?
        public init(gap: Double? = nil, roll: Double? = nil, depth: Double? = nil) { (self.gap, self.roll, self.depth) = (gap, roll, depth) }
        func set(_ c: inout ModelerFinish.Cut) {
            c.gap = gap ?? c.gap
            c.roll = roll ?? c.roll
            c.depth = depth ?? c.depth
        }
    }
    /// Cuts what `of` names along a curve; `name` is the new panel's.
    case cut(of: ModelerSkinChoice, with: ModelerCurveChoice, Numbers, along: Vec3?, through: Bool, name: String?)
    case setCut(Int, Numbers)
    /// Takes a cut or a soft edge off again.
    case uncut(Int)
    /// A panel taken out (an opening) or put back, or named.
    case panel(ModelerSkinChoice, open: Bool?, name: String?)
    /// Everything but one panel taken out, what is left of the body too.
    case only(ModelerSkinChoice)
    case thicken(ModelerSkinChoice, by: Double)
    case shell(open: [ModelerFaceChoice], thickness: Double)
    /// The edge two surfaces share, rounded; radii are places along it and
    /// the radius there.
    case soften(ModelerCurveChoice, between: [ModelerSkinChoice]?, radii: [ModelerRadius], meets: ModelerSkin.Meeting)
    /// Another step whose smooth object or sweep is called a name from then
    /// on, so a later step of the same call can cut it.
    indirect case made(ModelerStep, as: String)
    /// A cage step on a smooth object by its name.
    case cage(String, ModelerCageChange)
}

extension ModelerBody {

    /// What a cut, panel or thickness is asked of.
    func finishChoice(_ choice: ModelerSkinChoice, last: Int?) throws -> Int {
        switch choice {
        case .id(let id): return try finishTarget(id)
        case .named(let n):
            if let id = names?.first(where: { $0.value == n && (skins?[$0.key] != nil || cages?[$0.key] != nil || sweeps?[$0.key] != nil || finishHolding($0.key) != nil) })?.key { return try finishTarget(id) }
            throw skinRefusal("there is no surface or panel called \(n)")
        case .last:
            if let last, let t = try? finishTarget(last) { return t }
            if let only = onlyFinishable() { return only }
            throw skinRefusal("\"last\" is what the step before made, and it made no surface, smooth object or sweep: name one by its id")
        }
    }

    private func panel(_ choice: ModelerSkinChoice, last: Int?) throws -> Int {
        // What is left of a body is named by the body's own id.
        let all = (finishes ?? [:]).flatMap { t, f in (f.panels ?? [:]).keys + (f.cuts == nil ? [] : [t]) }.sorted()
        let id: Int? = switch choice {
        case .id(let id): id
        case .named(let n): all.first { names?[$0] == n }
        case .last: last
        }
        guard let id, all.contains(id) else {
            throw skinRefusal("there is no such panel" + (all.isEmpty ? ": cutPanel makes one" : " (there is \(all.map { names?[$0] ?? String($0) }.joined(separator: ", ")))"))
        }
        return id
    }

    mutating func run(_ step: ModelerFinishStep, last: Int?) throws -> Int {
        switch step {
        case .cut(let of, let with, let numbers, let along, let through, let name):
            let target = try finishChoice(of, last: last), had = Set((finishes?[target]?.panels ?? [:]).keys)
            var cut = ModelerFinish.Cut(path: try path(with, last: last), along: along, through: through ? true : nil)
            numbers.set(&cut)
            let id = try cutPanel(target, cut)
            let made = (finishes?[target]?.panels ?? [:]).keys.filter { !had.contains($0) }.sorted()
            guard let first = made.first ?? (had.isEmpty ? nil : id) else {
                throw skinRefusal("the curve cuts a slot but parts nothing: run it right across the body, or close it")
            }
            self.name(first, name)
            return first
        case .setCut(let id, let numbers):
            try setCut(id) { numbers.set(&$0) }
            return id
        case .uncut(let id):
            let t = finishHolding(id)
            guard t.flatMap({ finishes?[$0]?.panels?[id] }) == nil else { throw skinRefusal("\(id) is a panel, not a cut: \"panel\" with \"open\": true takes it out, and the cut's own id is in the answer's gaps") }
            try removeFinish(id)
            return t ?? id
        case .panel(let choice, let open, let name):
            let id = try panel(choice, last: last)
            if open == true {
                guard finishes?[id] == nil else { throw skinRefusal("\(id) is what is left of the body: \"panel\" with \"only\": true keeps one panel and takes the rest out") }
                try removeFinish(id)
            } else if open == false { try restorePanel(id) }
            self.name(id, name)
            return id
        case .only(let choice):
            let id = try panel(choice, last: last)
            try keepPanel(id)
            return id
        case .thicken(let choice, let t):
            return try thicken(finishChoice(choice, last: last), by: t)
        case .shell(let faces, let t):
            let open = try faces.map { c -> Int in
                switch c {
                case .id(let id): return id
                case .last: if let last { return last }; throw skinRefusal("\"last\" is the face the step before made, and there is no step before")
                case .air: throw ModelerError.noSuchFace
                }
            }
            let made = try shell(open: open, thickness: t)
            return made.rims.first ?? last ?? -1
        case .soften(let c, let between, let radii, let meets):
            let pair = try between.map { try $0.map { try skin($0, last: last) } }
            let on: (Int, Int)? = pair.flatMap { $0.count == 2 ? ($0[0], $0[1]) : nil }
            return try softenSeam(curve(c, last: last), between: on, radii: radii, meets: meets)
        case .made(let step, let name):
            let id = try runOne(step, last: last)
            self.name(id, name)
            return id
        case .cage(let name, let change):
            guard let id = names?.first(where: { $0.value == name && cages?[$0.key] != nil })?.key else {
                throw ModelerStepFailure(step: 0, words: "there is no smooth object called \(name): \"cage\" is its id from the answer's cages, the name it was made with, or last.")
            }
            return try runOne(.cage(id, change), last: last)
        }
    }

    /// After steps: what was cut or thickened before and no longer works out
    /// is refused, saying why, and pieces the steps made get ids.
    mutating func settleFinishes(since before: ModelerBody) throws {
        for t in (finishes ?? [:]).keys.sorted() {
            if finishes?[t] == before.finishes?[t], cages?[t] == before.cages?[t], sweeps?[t] == before.sweeps?[t],
               skins == before.skins, paths == before.paths { continue }
            if let why = finishProblem(t) {
                if before.finishes?[t] != nil, before.finishProblem(t) != nil { continue }
                throw skinRefusal("that would undo a cut in \(t): \(why)")
            }
            try settlePanels(t)
        }
    }
}

// MARK: - What the answer says of them

extension ModelerRead {

    /// One piece of a body cut into panels, or of one given a thickness.
    public struct Panel: Encodable, Hashable, Sendable {
        public var id: Int
        public var name: String?
        /// What it was cut from; a piece with the same id is what is left.
        public var of: Int
        /// Taken out: an opening.
        public var open: Bool?
        public var area: Double?
        public var center: [Double]?
        public var facing: [Double]?
        /// Its sheet's thickness: in from the surface, or out when below 0.
        public var thickness: Double?
        /// No edge is open: a solid, with this volume.
        public var volume: Double?
    }

    /// A gap between panels, measured across it all the way along.
    public struct Gap: Encodable, Hashable, Sendable {
        /// The cut's id, to change it by.
        public var cut: Int
        public var of: Int
        public var curve: Int
        public var asked: Double
        public var narrowest: Double
        public var widest: Double
        public var length: Double
        public var roll: Double
        public var depth: Double?
    }

    /// The soft edge between two surfaces, as it came out.
    public struct SoftSeam: Encodable, Hashable, Sendable {
        public var id: Int
        public var curve: String
        public var surfaces: [Int]
        public var radii: [[Double]]
        public var meets: String
        public var length: Double
        /// The worst corner where it joins either surface, degrees, and the
        /// worst jump in bend there as a percent of the round's own.
        public var angle: Double
        public var bend: Double
    }

    static func fine(_ v: Double) -> Double { (v * 1_000_000).rounded() / 1_000_000 }

    static func finishes(_ body: ModelerBody) -> (panels: [Panel]?, gaps: [Gap]?, softSeams: [SoftSeam]?, problems: [String]?) {
        guard let all = body.finishes, !all.isEmpty else { return (nil, nil, nil, nil) }
        var panels: [Panel] = [], gaps: [Gap] = [], soft: [SoftSeam] = [], problems: [String] = []
        for t in all.keys.sorted() {
            guard let f = all[t] else { continue }
            if let why = body.finishProblem(t) { problems.append("\(t) is drawn whole: \(why)"); continue }
            guard let made = try? body.finished(t, detail: .standard) else { continue }
            for p in made.pieces {
                panels.append(Panel(id: p.id, name: body.names?[p.id], of: t, open: nil, area: rounded(p.area), center: triple(p.center), facing: triple(p.facing),
                                    thickness: f.thickness.map(fine), volume: p.closed ? fine(p.volume) : nil))
            }
            for (id, p) in (f.panels ?? [:]).sorted(by: { $0.key < $1.key }) where p.gone == true {
                panels.append(Panel(id: id, name: body.names?[id], of: t, open: true))
            }
            if f.rest != nil { panels.append(Panel(id: t, name: body.names?[t], of: t, open: true)) }
            for g in made.gaps {
                guard let c = f.cuts?[g.cut] else { continue }
                gaps.append(Gap(cut: g.cut, of: t, curve: c.path, asked: fine(g.asked), narrowest: fine(g.narrowest), widest: fine(g.widest),
                                length: rounded(g.length), roll: fine(c.roll), depth: f.thickness == nil ? fine(c.depth) : nil))
            }
            for m in made.blends {
                guard let b = f.blends?[m.blend] else { continue }
                let on = switch b.curve {
                case .path(let id): body.names?[id] ?? String(id)
                case .side(let s, let i): "\(ModelerSkin.sideWord(i)) of \(body.names?[s] ?? String(s))"
                }
                soft.append(SoftSeam(id: m.blend, curve: on, surfaces: [b.a, b.b], radii: b.radii.map { [rounded($0.at), fine($0.radius)] },
                                     meets: b.meets.word, length: rounded(m.length), angle: (m.angle * 1000).rounded() / 1000, bend: (m.jump * 1000).rounded() / 10))
            }
        }
        return (panels.isEmpty ? nil : panels, gaps.isEmpty ? nil : gaps, soft.isEmpty ? nil : soft, problems.isEmpty ? nil : problems)
    }
}

// MARK: - Reading a step

extension AgentTools {

    static let finishStepSchema: [String: AgentJSON] = [
        "cutPanel": ["type": ["string", "integer"], "description": "Cuts a surface, join, smooth object or sweep (its id, a name, or last) along \"with\", a curve, into panels with an even gap: a door, a cover, a hatch. The curve is cast square to the plane it lies in onto the side it meets first (\"along\" [x,y,z] casts it another way, \"through\": true cuts every side it passes, as a straight line right over a body needs). \"gap\" is the space between the edges (0.004), \"roll\" the radius each edge turns in with (0.002; 0 sharp), \"depth\" how far it turns in (0.012), \"as\" names the panel. The answer's gaps measure each along its length, its panels list the pieces. A cut's id from gaps with new gap, roll or depth changes it; with \"with\": \"none\" takes it off. Round the curve's corners, or the gap is wider across a sharp one."],
        "gap": ["type": "number", "minimum": 0],
        "roll": ["type": "number", "minimum": 0],
        "depth": ["type": "number", "minimum": 0],
        "through": ["type": ["boolean", "array"], "items": ["type": "number"]],
        "panel": ["type": ["string", "integer"], "description": "A panel's id or name: \"open\": true takes it out and leaves the opening (a window, a wheel arch), false puts it back; \"only\": true keeps it and takes out all the rest (of a copy of the body: a door as its own part); \"as\" names it. set_model's surface Panel<id> gives one its own material."],
        "open": ["type": "boolean"],
        "only": ["type": "boolean"],
        "thicken": ["type": ["string", "integer"], "description": "Gives a surface, join, smooth object or sweep (id, name or last) a \"thickness\" in metres, inward, or outward when below 0; 0 takes it off. Its panels become solids, their gaps as deep as the sheet; an open end or a panel taken out is an opening."],
        "thickness": ["type": "number"],
        "shell": ["type": ["array", "integer", "string"], "description": "Hollows a solid of flat and round faces: the ids of the flat faces to leave open, with \"thickness\", inward or (below 0) outward."],
        "radii": ["type": "array", "description": "With soften, instead of size: the radius at places along each edge, [[0, 0.02], [0.5, 0.06], [1, 0.02]], 0 the edge's start and 1 its end, changing smoothly between.", "items": ["type": "array", "items": ["type": "number"], "minItems": 2, "maxItems": 2]],
    ]

    /// `"radii"`, or nil when the step has none.
    static func radii(_ step: [String: AgentJSON]) -> Result<[ModelerRadius]?, AgentToolError> {
        guard let raw = step["radii"] else { return .success(nil) }
        let rows = (raw.arrayValue ?? []).compactMap { $0.arrayValue?.compactMap(\.doubleValue) }
        guard !rows.isEmpty, rows.count == raw.arrayValue?.count, rows.allSatisfy({ $0.count == 2 && $0[0] >= 0 && $0[0] <= 1 && $0[1] > 0 && $0[1].isFinite }) else {
            return .failure(AgentToolError("radii is [[how far along, radius], ...]: 0 is the edge's start and 1 its end, each radius above 0."))
        }
        return .success(rows.map { ModelerRadius(at: $0[0], radius: $0[1]) }.sorted { $0.at < $1.at })
    }

    /// A step on panels, thickness or a soft edge; nil when it is another.
    static func finishStep(_ step: [String: AgentJSON]) -> Result<ModelerStep, AgentToolError>? {
        func fail(_ words: String) -> Result<ModelerStep, AgentToolError> { .failure(AgentToolError(words)) }
        func done(_ s: ModelerFinishStep) -> Result<ModelerStep, AgentToolError> { .success(.finish(s)) }
        func number(_ key: String) -> Result<Double?, AgentToolError> {
            guard let raw = step[key] else { return .success(nil) }
            guard let v = raw.doubleValue, v.isFinite, v >= 0 else { return .failure(AgentToolError("\(key) is metres, 0 or more.")) }
            return .success(v)
        }
        let name = step["as"]?.stringValue
        if let raw = step["cutPanel"] {
            guard let of = surfaceChoice(raw) else { return fail("cutPanel is a surface's, join's, smooth object's or sweep's id, a name, or last.") }
            var n = ModelerFinishStep.Numbers()
            for (key, at) in [("gap", \ModelerFinishStep.Numbers.gap), ("roll", \.roll), ("depth", \.depth)] as [(String, WritableKeyPath<ModelerFinishStep.Numbers, Double?>)] {
                switch number(key) {
                case .success(let v): n[keyPath: at] = v
                case .failure(let e): return .failure(e)
                }
            }
            if step["with"] == nil {
                guard case .id(let id) = of, n != .init() else { return fail("cutPanel needs \"with\", the curve to cut along; or a cut's id (from the answer's gaps) with a new gap, roll or depth.") }
                return done(.setCut(id, n))
            }
            if step["with"]?.stringValue?.lowercased() == "none" {
                guard case .id(let id) = of else { return fail("to take a cut off, cutPanel is the cut's id, from the answer's gaps.") }
                return done(.uncut(id))
            }
            let along = step["along"]?.arrayValue?.compactMap(\.doubleValue)
            if step["along"] != nil, along?.count != 3 { return fail("along is a direction, [x, y, z].") }
            return curveChoice(step["with"]).flatMap {
                done(.cut(of: of, with: $0, n, along: along.map { Vec3($0[0], $0[1], $0[2]) }, through: step["through"]?.boolValue ?? false, name: name))
            }.mapError { AgentToolError("with: \($0.message)") }
        }
        if let raw = step["panel"] {
            guard let p = surfaceChoice(raw), step["open"]?.boolValue != nil || step["only"]?.boolValue == true || name != nil else {
                return fail("panel is a panel's id or name, with \"open\": true to take it out, false to put it back, \"only\": true to take out all the rest, or \"as\" to name it.")
            }
            if step["only"]?.boolValue == true { return done(.only(p)) }
            return done(.panel(p, open: step["open"]?.boolValue, name: name))
        }
        if step["thicken"] != nil || step["shell"] != nil {
            guard let t = step["thickness"]?.doubleValue, t.isFinite else { return fail("say the thickness in metres: inward, or outward when below 0.") }
            if let raw = step["thicken"] {
                guard let of = surfaceChoice(raw) else { return fail("thicken is a surface's, join's, smooth object's or sweep's id, a name, or last.") }
                return done(.thicken(of, by: t))
            }
            let list = step["shell"]?.arrayValue ?? [step["shell"] ?? .null]
            let faces = list.compactMap { raw -> ModelerFaceChoice? in raw.intValue.map { .id($0) } ?? (raw.stringValue?.lowercased() == "last" ? .last : raw.stringValue.flatMap(Int.init).map { .id($0) }) }
            guard faces.count == list.count, !faces.isEmpty else { return fail("shell is the ids of the faces to leave open, or last.") }
            return done(.shell(open: faces, thickness: t))
        }
        if let o = step["soften"]?.objectValue, o["curve"] != nil || o["surface"] != nil {
            let raw = o["curve"] ?? step["soften"]
            let list: [ModelerRadius]
            switch radii(step) {
            case .success(let r):
                guard let r = r ?? step["size"]?.doubleValue.flatMap({ $0 > 0 ? [ModelerRadius(at: 0, radius: $0)] : nil }) else { return fail("say the radius: size, or radii at places along the edge.") }
                list = r
            case .failure(let e): return .failure(e)
            }
            var meets = ModelerSkin.Meeting.tangent
            if let word = step["meet"]?.stringValue {
                guard let m = ModelerSkin.Meeting(word: word), m != .touch else { return fail("a soft edge meets tangent or curvature.") }
                meets = m
            }
            var between: [ModelerSkinChoice]?
            if let pair = o["between"]?.arrayValue {
                between = pair.compactMap { surfaceChoice($0) }
                guard between?.count == 2 else { return fail("between is the two surfaces' ids or names.") }
            }
            return curveChoice(raw).flatMap { done(.soften($0, between: between, radii: list, meets: meets)) }.mapError { AgentToolError("soften: \($0.message)") }
        }
        return nil
    }
}
