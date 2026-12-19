import Foundation

// MARK: - Surfaces in model_solid: what its answer says, and reading a step

extension ModelerRead {

    /// A surface made from curves.
    public struct Surface: Encodable, Hashable, Sendable {
        public struct Side: Encodable, Hashable, Sendable {
            /// What to call it: start, right, end, left, 5, trim 1.
            public var side: String
            /// The drawn curve it lies on; nil for an edge nothing was drawn
            /// for (a loft's left and right).
            public var curve: Int?
            public var length: Double
            public var from: [Double]
            public var to: [Double]
        }
        public var id: Int
        public var name: String?
        /// loft, rails, network or fill.
        public var kind: String
        public var curves: [String]
        public var rails: [String]?
        public var sides: [Side]
        public var area: Double
        /// The curves it is cut by.
        public var cutBy: [Int]?
        public var bounds: Bounds
    }

    /// Two surfaces along an edge they share, as measured.
    public struct Seam: Encodable, Hashable, Sendable {
        public var curve: String
        public var surfaces: [Int]
        /// The largest angle between them, degrees.
        public var angle: Double
        /// The largest difference in how they bend across it, percent.
        public var bend: Double
        /// What it measures as: touching, tangent or curvature.
        public var meets: String
        /// What was asked for, when it measures as less.
        public var asked: String?
        /// How steeply an edge beside it leaves the neighbour at a corner,
        /// degrees, when that is enough to ripple a smooth meeting.
        public var corner: Double?
    }

    /// Surfaces joined along the edges they share.
    public struct Join: Encodable, Hashable, Sendable {
        public var id: Int
        public var surfaces: [Int]
        /// No edge is open: a solid.
        public var closed: Bool
        public var volume: Double
        /// Metres of edge still open, and the box they lie in.
        public var open: Double?
        public var openFrom: [Double]?
        public var openTo: [Double]?
    }

    static func surfaces(_ body: ModelerBody) -> (surfaces: [Surface]?, seams: [Seam]?, joins: [Join]?) {
        guard body.skins != nil, let solved = try? body.solvedSkins() else { return (nil, nil, nil) }
        let meshes = Dictionary(body.skinMeshes()) { a, _ in a }
        func words(_ c: ModelerSkin.Curve) -> String {
            switch c {
            case .path(let id): body.names?[id] ?? String(id)
            case .side(let s, let i): "\(ModelerSkin.sideWord(i)) of \(body.names?[s] ?? String(s))"
            }
        }
        let list = solved.keys.sorted().compactMap { id -> Surface? in
            guard let s = solved[id], let m = meshes[id] else { return nil }
            var lo = m.positions.first ?? .zero, hi = lo
            for p in m.positions {
                lo = Vec3(min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z))
                hi = Vec3(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z))
            }
            var sides: [Surface.Side] = []
            for (i, side) in s.sides.enumerated() where !side.collapsed {
                let pts = (0...32).map { side.read.point(Double($0) / 32) }
                var on: Int?
                if case .path(let p)? = side.curve { on = p }
                sides.append(.init(side: ModelerSkin.sideWord(i), curve: on,
                                   length: rounded(zip(pts, pts.dropFirst()).reduce(0) { $0 + ($1.1 - $1.0).length }),
                                   from: triple(pts[0]), to: triple(pts[32])))
            }
            for k in s.trimEdges.indices {
                guard let c = s.edgeCurve(ModelerSkin.trimSide + k) else { continue }
                sides.append(.init(side: ModelerSkin.sideWord(ModelerSkin.trimSide + k), curve: nil, length: rounded(c.length),
                                   from: triple(c.point(0)), to: triple(c.point(1))))
            }
            return Surface(id: id, name: body.names?[id], kind: s.skin.kind.word, curves: s.skin.curves.map(words), rails: s.skin.rails?.map(words),
                           sides: sides, area: rounded(m.area), cutBy: s.skin.trims?.map(\.path),
                           bounds: Bounds(min: triple(lo), max: triple(hi)))
        }
        let seams = body.skinSeams().map { s -> Seam in
            let asked = s.surfaces.lazy.compactMap { id in
                body.skins?[id]?.seams?.first { $0.curve == s.curve && s.surfaces.contains($0.surface) }?.meeting
            }.first
            let order: [ModelerSkin.Meeting] = [.touch, .tangent, .curvature]
            let less = asked.flatMap { a in (order.firstIndex(of: s.meeting) ?? 0) < (order.firstIndex(of: a) ?? 0) ? a.word : nil }
            return Seam(curve: words(s.curve), surfaces: s.surfaces, angle: rounded(s.angle), bend: (s.curvature * 1000).rounded() / 10,
                        meets: s.meeting.word, asked: less,
                        corner: s.meeting != .touch && s.corner > 3 ? (s.corner * 10).rounded() / 10 : nil)
        }
        let joins = body.joins().map {
            Join(id: $0.id, surfaces: $0.surfaces, closed: $0.closed, volume: rounded($0.volume),
                 open: $0.closed ? nil : rounded($0.openLength), openFrom: $0.openAt.map { triple($0.0) }, openTo: $0.openAt.map { triple($0.1) })
        }
        return (list.isEmpty ? nil : list, seams.isEmpty ? nil : seams, joins.isEmpty ? nil : joins)
    }
}

extension ModelerSkin.Kind {
    /// What a step calls it.
    public var word: String { self == .edges ? "fill" : rawValue }
    public init?(word: String) {
        switch word.lowercased() {
        case "loft": self = .loft
        case "rails", "sweep", "tworails": self = .rails
        case "network": self = .network
        case "fill", "edges", "patch": self = .edges
        default: return nil
        }
    }
}

extension AgentTools {

    static let curveWords = "a curve is a drawn one's id or name, {\"surface\": id or name, \"side\": \"start\"} for a surface's own edge, or drawn right there as a path's list ({\"path\": [...], \"closed\": true} for a closed one)"

    /// Schema for the steps on curves and surfaces, merged into model_solid's.
    static let skinStepSchema: [String: AgentJSON] = [
        "as": ["type": "string", "description": "With drawPath, surface, smooth or followPath: a name to call it by from now on (\"shoulder\"), in later steps of the same call and in later calls. A named path is a curve to make surfaces from."],
        "surface": ["type": ["string", "integer"], "description": "Make a smooth surface from curves, tied to them: loft (curves: two or more cross-sections in order, all open or all closed, starts matched by themselves; \"ends\": true fills a closed loft's two ends and joins all three into a solid; \"turn\": fractions, one per section, to twist the match), rails (rails: two curves; curves: one or more sections running from rail to rail; \"keepHeight\": true so a section does not grow taller where the rails open out), network (curves: two crossing sets in any order, every one crossing all the others' set, the surface passes through all), or fill (curves: one closed curve, or two to 24 that close a loop end to end: four edges, three). Add \"meet\" for how it joins its neighbours, \"as\" to name it, \"reshape\": a surface's id or name to make that one again from new curves. Or give a surface's id or name with meet alone to change how it meets. In curves, a curve is a drawn one's id or name, {\"surface\": id or name, \"side\": \"start\"} for a surface's own edge, or drawn right there as a path's list ({\"path\": [...], \"closed\": true} for a closed one). Surfaces share an edge only when both are made from the same curve. The answer's surfaces list sides and area, seams how each shared edge measures, joins whether a join is closed."],
        "curves": ["type": "array", "minItems": 1],
        "rails": ["type": "array", "minItems": 2, "maxItems": 2],
        "meet": ["type": ["string", "array"], "description": "How a surface meets those made before it along the edges they share: touching (a crease may show), tangent (no crease) or curvature (a reflection runs over it unbroken), for every shared edge, or per edge [{\"curve\": c, \"how\": \"curvature\", \"to\": surface when more than one lies on it}]. The later surface bends to the earlier, so make the main panels first and the blends between them last."],
        "ends": ["type": "boolean"],
        "closed": ["type": "boolean"],
        "reshape": ["type": ["string", "integer"]],
        "keepHeight": ["type": "boolean"],
        "trim": ["type": ["string", "integer"], "description": "A surface's id, name or last, cut by a drawn curve: \"with\" the curve (\"none\" takes every cut off), \"keep\" inside or outside a closed one, or a point [x,y,z] on the piece to keep; the curve is cast onto the surface square to the plane it lies in, or along \"along\" [x,y,z]. The cut is an edge (side \"trim 1\") other surfaces can be made from."],
        "with": ["type": ["string", "integer", "array", "object"]],
        "keep": ["type": ["string", "array"]],
        "along": ["type": "array", "items": ["type": "number"], "minItems": 3, "maxItems": 3],
        "join": ["type": "array", "minItems": 2, "description": "Surfaces (ids, names) sewn along the edges they share; with no edge left open they are a solid with a volume, else the answer says how much is open and where. {\"unjoin\": a join's id} takes it apart."],
        "unjoin": ["type": "integer"],
        "eraseSurface": ["type": ["string", "integer"], "description": "A surface's id or name: takes it away; its curves stay."],
        "density": ["type": "integer", "minimum": 4, "maximum": 32],
        "movePoint": ["type": ["string", "integer", "array"], "description": "A drawn curve's id or name: its \"point\" (0 its start; the answer lists them) moved \"by\" or \"to\" [x,y,z]; with no point the whole curve (or a list of them) moves by. Every curve that meets it there and every surface made from them follow. To redraw a curve whole: drawPath with \"reshape\": its id or name."],
        "point": ["type": "integer", "minimum": 0],
        "to": ["type": "array", "items": ["type": "number"]],
    ]

    /// A surface (or a panel, join, smooth object or sweep) as a step names it,
    /// and a curve.
    static func surfaceChoice(_ raw: AgentJSON?) -> ModelerSkinChoice? {
        if let id = raw?.intValue { return .id(id) }
        guard let word = raw?.stringValue, !word.isEmpty else { return nil }
        return word.lowercased() == "last" ? .last : Int(word).map { .id($0) } ?? .named(word)
    }

    static func curveChoice(_ raw: AgentJSON?) -> Result<ModelerCurveChoice, AgentToolError> {
        guard let raw else { return .failure(AgentToolError("say which curve: " + curveWords + ".")) }
        if let id = raw.intValue { return .success(.id(id)) }
        if let name = raw.stringValue { return .success(Int(name).map { .id($0) } ?? .named(name)) }
        if let o = raw.objectValue, let s = o["surface"] {
            guard let chosen = surfaceChoice(s), let word = o["side"]?.stringValue ?? o["side"]?.intValue.map(String.init), let side = ModelerSkin.side(word) else {
                return .failure(AgentToolError("a surface's edge is {\"surface\": its id or name, \"side\": start, right, end, left, 5, or trim 1}, as the answer's surfaces list them."))
            }
            return .success(.side(chosen, side))
        }
        let o = raw.objectValue
        let closed = o?["closed"]?.boolValue ?? false
        return pathValue(o?["path"] ?? raw, closed: closed).map {
            var p = $0
            p.closed = closed
            return .drawn(p)
        }.mapError { AgentToolError(curveWords + ": " + $0.message) }
    }

    /// A step on curves or surfaces; nil when `step` is some other step.
    static func skinStep(_ step: [String: AgentJSON]) -> Result<ModelerStep, AgentToolError>? {
        func fail(_ words: String) -> Result<ModelerStep, AgentToolError> { .failure(AgentToolError(words)) }
        func done(_ s: ModelerSkinStep) -> Result<ModelerStep, AgentToolError> { .success(.skin(s)) }
        func vec(_ raw: AgentJSON?) -> Vec3? {
            guard let xs = raw?.arrayValue?.compactMap(\.doubleValue), xs.count == 3, xs.allSatisfy(\.isFinite) else { return nil }
            return Vec3(xs[0], xs[1], xs[2])
        }
        func surface(_ raw: AgentJSON?) -> ModelerSkinChoice? { surfaceChoice(raw) }
        func curve(_ raw: AgentJSON?) -> Result<ModelerCurveChoice, AgentToolError> { curveChoice(raw) }
        func curves(_ key: String) -> Result<[ModelerCurveChoice], AgentToolError> {
            var out: [ModelerCurveChoice] = []
            for (i, raw) in (step[key]?.arrayValue ?? []).enumerated() {
                switch curve(raw) {
                case .success(let c): out.append(c)
                case .failure(let e): return .failure(AgentToolError("\(key) \(i + 1): \(e.message)"))
                }
            }
            return .success(out)
        }
        /// What "meet" says: one word for every edge, or a list.
        func meeting() -> Result<(ModelerSkin.Meeting?, [ModelerSkinStep.Seam]), AgentToolError> {
            guard let raw = step["meet"] else { return .success((nil, [])) }
            let help = "meet is touching, tangent or curvature, or a list of {\"curve\", \"how\", \"to\"}."
            if let word = raw.stringValue {
                guard let m = ModelerSkin.Meeting(word: word) else { return .failure(AgentToolError(help)) }
                return .success((m, []))
            }
            var out: [ModelerSkinStep.Seam] = []
            for item in raw.arrayValue ?? raw.objectValue.map({ [.object($0)] }) ?? [] {
                guard let o = item.objectValue, let how = (o["how"]?.stringValue).flatMap(ModelerSkin.Meeting.init(word:)) else { return .failure(AgentToolError(help)) }
                switch curve(o["curve"]) {
                case .success(let c): out.append(.init(curve: c, surface: surface(o["to"]), meeting: how))
                case .failure(let e): return .failure(e)
                }
            }
            return out.isEmpty ? .failure(AgentToolError(help)) : .success((nil, out))
        }
        let name = step["as"]?.stringValue

        if let raw = step["drawPath"], name != nil || step["reshape"] != nil {
            let closed = step["closed"]?.boolValue ?? false
            switch pathValue(raw, closed: closed) {
            case .success(var path):
                path.closed = closed
                guard step["reshape"] != nil else { return done(.draw(path, name: name, reshape: nil)) }
                switch curve(step["reshape"]) {
                case .success(let c): return done(.draw(path, name: name, reshape: c))
                case .failure(let e): return fail("reshape: \(e.message)")
                }
            case .failure(let e): return fail("drawPath: \(e.message)")
            }
        }
        if let raw = step["surface"] {
            let (all, seams): (ModelerSkin.Meeting?, [ModelerSkinStep.Seam])
            switch meeting() {
            case .success(let m): (all, seams) = m
            case .failure(let e): return fail(e.message)
            }
            guard step["curves"] != nil || step["rails"] != nil else {
                guard all != nil || !seams.isEmpty, let chosen = surface(raw) else {
                    return fail("surface is loft, rails, network or fill with curves to make it from; or a surface's id or name with meet, to change how it meets its neighbours.")
                }
                return done(.meet(chosen, all, seams))
            }
            guard let kind = raw.stringValue.flatMap(ModelerSkin.Kind.init(word:)) else { return fail("surface is loft, rails, network or fill.") }
            var draft = ModelerSkinStep.Draft(kind: kind, curves: [])
            switch curves("curves") {
            case .success(let c): draft.curves = c
            case .failure(let e): return fail(e.message)
            }
            switch curves("rails") {
            case .success(let c): draft.rails = c.isEmpty ? nil : c
            case .failure(let e): return fail(e.message)
            }
            (draft.meeting, draft.seams) = (all, seams)
            draft.capped = step["ends"]?.boolValue ?? false
            draft.keepsHeight = step["keepHeight"]?.boolValue ?? false
            draft.turns = step["turn"]?.arrayValue?.compactMap(\.doubleValue) ?? step["turn"]?.doubleValue.map { t in
                draft.curves.indices.map { Double($0) / Double(max(1, draft.curves.count - 1)) * t }
            }
            if step["reshape"] != nil {
                guard let was = surface(step["reshape"]) else { return fail("reshape is a surface's id or name.") }
                return done(.make(draft, name: name, reshape: was))
            }
            return done(.make(draft, name: name, reshape: nil))
        }
        if step["trim"] != nil {
            guard let chosen = surface(step["trim"]) else { return fail("trim is a surface's id, name or last.") }
            if step["with"]?.stringValue?.lowercased() == "none" { return done(.untrim(chosen)) }
            let cut: ModelerCurveChoice
            switch curve(step["with"]) {
            case .success(let c): cut = c
            case .failure(let e): return fail("with: \(e.message)")
            }
            let keep: ModelerSkinStep.Keep
            switch step["keep"]?.stringValue?.lowercased() {
            case "inside": keep = .inside
            case "outside": keep = .outside
            default:
                guard let p = vec(step["keep"]) else { return fail("say what to keep: inside, outside, or a point [x, y, z] on the piece to keep.") }
                keep = .near(p)
            }
            if step["along"] != nil, vec(step["along"]) == nil { return fail("along is a direction, [x, y, z].") }
            return done(.trim(chosen, with: cut, keep: keep, along: vec(step["along"])))
        }
        if let list = step["join"]?.arrayValue {
            let ids = list.compactMap { surface($0) }
            guard ids.count == list.count, ids.count >= 2 else { return fail("join is a list of two or more surfaces' ids or names.") }
            return done(.join(ids))
        }
        if step["unjoin"] != nil {
            guard let id = step["unjoin"]?.intValue else { return fail("unjoin is a join's id, from the answer's joins.") }
            return done(.unjoin(id))
        }
        if step["eraseSurface"] != nil {
            guard let chosen = surface(step["eraseSurface"]) else { return fail("eraseSurface is a surface's id or name.") }
            return done(.erase(chosen))
        }
        if let list = step["smooth"]?.arrayValue ?? (step["density"] != nil ? step["smooth"].map { [$0] } : nil) {
            let ids = list.compactMap { surface($0) }
            guard ids.count == list.count, !ids.isEmpty else { return fail("smooth is a face's id, or a list of surfaces' ids or names.") }
            return done(.smooth(ids, density: step["density"]?.intValue ?? 8))
        }
        if step["movePoint"] != nil {
            let by = vec(step["by"]), to = vec(step["to"])
            guard by != nil || to != nil else { return fail("say by or to, [x, y, z].") }
            guard let k = step["point"]?.intValue else {
                guard let by, step["point"] == nil else { return fail("point is a number, 0 the curve's start; left out, the whole curve moves by [x, y, z].") }
                var whole: [ModelerCurveChoice] = []
                for raw in step["movePoint"]?.arrayValue ?? [step["movePoint"] ?? .null] {
                    switch curve(raw) {
                    case .success(let c): whole.append(c)
                    case .failure(let e): return fail("movePoint: \(e.message)")
                    }
                }
                return done(.moveCurves(whole, .move(by)))
            }
            switch curve(step["movePoint"]) {
            case .success(let c): return done(.movePoint(c, point: k, by: by, to: to))
            case .failure(let e): return fail("movePoint: \(e.message)")
            }
        }
        return nil
    }
}

extension ModelerSkin {
    /// A side by what it is called (`sideWord`).
    public static func side(_ word: String) -> Int? {
        let w = word.lowercased()
        if let i = sideWords.firstIndex(of: w) { return i }
        if w.hasPrefix("trim") {
            let n = Int(w.dropFirst(4).trimmingCharacters(in: .whitespaces)) ?? 1
            return n > 0 ? trimSide + n - 1 : nil
        }
        return Int(w).flatMap { $0 > 0 ? $0 - 1 : nil }
    }
}
