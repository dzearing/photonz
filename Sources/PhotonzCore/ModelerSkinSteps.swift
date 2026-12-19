import Foundation

// MARK: - Steps on curves and surfaces
//
// What a person does by hand in the modelling view and an agent does with
// model_solid: draw a curve (with a name to call it by), make a surface from
// curves, choose how it meets its neighbours, cut it, join it, turn it into a
// smooth object, and move a point of a curve with every surface made from it
// following.

/// A curve a step names: one already in the body, an edge of a surface, or
/// one drawn by the step itself.
public enum ModelerCurveChoice: Hashable, Sendable {
    case id(Int)
    case named(String)
    /// An edge of a surface (`ModelerSkin.sideWord`).
    case side(ModelerSkinChoice, Int)
    case drawn(ModelerSweepPath)
}

/// A surface a step names.
public enum ModelerSkinChoice: Hashable, Sendable {
    case id(Int)
    case named(String)
    /// The one the step before made or changed.
    case last
}

public enum ModelerSkinStep: Hashable, Sendable {

    /// A surface to make.
    public struct Draft: Hashable, Sendable {
        public var kind: ModelerSkin.Kind
        public var curves: [ModelerCurveChoice]
        public var rails: [ModelerCurveChoice]?
        public var turns: [Double]?
        public var keepsHeight = false
        /// Every edge it shares with a surface already there meets this way.
        public var meeting: ModelerSkin.Meeting?
        public var seams: [Seam] = []
        /// A loft through closed sections has its two ends filled and all
        /// three joined: a solid.
        public var capped = false
        public init(kind: ModelerSkin.Kind, curves: [ModelerCurveChoice]) {
            self.kind = kind
            self.curves = curves
        }
    }

    /// One edge's meeting: the curve, and the surface it is matched to when
    /// more than one other lies on it.
    public struct Seam: Hashable, Sendable {
        public var curve: ModelerCurveChoice
        public var surface: ModelerSkinChoice?
        public var meeting: ModelerSkin.Meeting
        public init(curve: ModelerCurveChoice, surface: ModelerSkinChoice? = nil, meeting: ModelerSkin.Meeting) {
            self.curve = curve
            self.surface = surface
            self.meeting = meeting
        }
    }

    public enum Keep: Hashable, Sendable { case inside, outside, near(Vec3) }

    /// A curve drawn to make surfaces from, or (with `reshape`) one redrawn,
    /// its surfaces following.
    case draw(ModelerSweepPath, name: String?, reshape: ModelerCurveChoice?)
    case make(Draft, name: String?, reshape: ModelerSkinChoice?)
    /// How a surface's edges meet their neighbours, and nothing else of it.
    case meet(ModelerSkinChoice, ModelerSkin.Meeting?, [Seam])
    case trim(ModelerSkinChoice, with: ModelerCurveChoice, keep: Keep, along: Vec3?)
    /// Every cut taken off again.
    case untrim(ModelerSkinChoice)
    case join([ModelerSkinChoice])
    case unjoin(Int)
    case erase(ModelerSkinChoice)
    case smooth([ModelerSkinChoice], density: Int)
    /// Point `point` of a curve (0 its start) moved by `by`, or to `to`.
    case movePoint(ModelerCurveChoice, point: Int, by: Vec3?, to: Vec3?)
    /// Whole curves moved, turned or sized together; a curve that meets one
    /// at a point keeps meeting it.
    case moveCurves([ModelerCurveChoice], ModelerMotion)
}

extension ModelerBody {

    // MARK: Names

    /// A curve or surface given a name to call it by; one name is one thing.
    public mutating func name(_ id: Int, _ name: String?) {
        guard let name, !name.isEmpty else { return }
        var all = (names ?? [:]).filter { $0.value != name }
        all[id] = name
        names = all
    }

    private func named(_ name: String, in ids: some Sequence<Int>, _ what: String) throws -> Int {
        if let id = ids.first(where: { names?[$0] == name }) { return id }
        let known = ids.compactMap { names?[$0] }.sorted()
        throw skinRefusal("there is no \(what) called \(name)" + (known.isEmpty ? "" : " (there is \(known.joined(separator: ", ")))"))
    }

    func skin(_ choice: ModelerSkinChoice, last: Int?) throws -> Int {
        switch choice {
        case .id(let id):
            guard skins?[id] != nil else { throw skinRefusal("there is no surface \(id)") }
            return id
        case .named(let n): return try named(n, in: (skins ?? [:]).keys.sorted(), "surface")
        case .last:
            if let last, skins?[last] != nil { return last }
            if let last, let m = skinJoins?[last]?.first { return m }
            if let only = skins?.keys.first, skins?.count == 1 { return only }
            throw skinRefusal("\"last\" is the surface the step before made, and it made none")
        }
    }

    private mutating func curve(_ choice: ModelerCurveChoice, last: Int?) throws -> ModelerSkin.Curve {
        switch choice {
        case .id(let id):
            guard paths?[id] != nil else {
                throw skinRefusal(skins?[id] != nil ? "\(id) is a surface; say which of its edges" : "there is no drawn curve \(id)")
            }
            return .path(id)
        case .named(let n): return .path(try named(n, in: (paths ?? [:]).keys.sorted(), "curve"))
        case .side(let s, let i): return .side(surface: try skin(s, last: last), side: i)
        case .drawn(let p): return .path(try addPath(p))
        }
    }

    private mutating func path(_ choice: ModelerCurveChoice, last: Int?) throws -> Int {
        guard case .path(let id) = try curve(choice, last: last) else { throw skinRefusal("that takes a drawn curve, not a surface's edge") }
        return id
    }

    // MARK: Meetings

    /// Who lies on each edge of surface `id`, leaving out those that hang on
    /// it (a surface cannot be matched to one matched to it).
    public func neighbours(of id: Int) -> [(curve: ModelerSkin.Curve, surface: Int)] {
        var hang: Set<Int> = [id]
        while true {
            let more = (skins ?? [:]).filter { !hang.contains($0.key) && !$0.value.surfaces.isDisjoint(with: hang) }.map(\.key)
            if more.isEmpty { break }
            hang.formUnion(more)
        }
        var out: [(ModelerSkin.Curve, Int)] = []
        for s in skinSeams() where s.surfaces.contains(id) {
            for other in s.surfaces where !hang.contains(other) && !out.contains(where: { $0.0 == s.curve }) { out.append((s.curve, other)) }
        }
        return out
    }

    private mutating func meet(_ id: Int, _ all: ModelerSkin.Meeting?, _ seams: [ModelerSkinStep.Seam], last: Int?) throws {
        guard var skin = skins?[id] else { return }
        var set = skin.seams ?? []
        func put(_ c: ModelerSkin.Curve, _ other: Int, _ m: ModelerSkin.Meeting) {
            set.removeAll { $0.curve == c }
            if m != .touch { set.append(.init(curve: c, surface: other, meeting: m)) }
        }
        let beside = neighbours(of: id)
        if let all {
            guard !beside.isEmpty || all == .touch else {
                throw skinRefusal("surface \(id) shares no edge with a surface made before it, so there is nothing for it to be \(all.word) to")
            }
            for (c, other) in beside { put(c, other, all) }
        }
        let solved = seams.isEmpty ? [:] : try solvedSkins()
        for s in seams {
            let c = settled(try curve(s.curve, last: last), solved)
            if let said = s.surface {
                put(c, try self.skin(said, last: last), s.meeting)
            } else if let (_, other) = beside.first(where: { $0.curve == c }) {
                put(c, other, s.meeting)
            } else {
                throw skinRefusal("no other surface lies on \(c.words) for surface \(id) to meet")
            }
        }
        skin.seams = set.isEmpty ? nil : set
        try setSkin(id, to: skin)
    }

    // MARK: Doing one

    mutating func run(_ step: ModelerSkinStep, last: Int?) throws -> Int {
        switch step {
        case .draw(let path, let name, let reshape):
            if let reshape {
                let id = try self.path(reshape, last: last)
                try reshapePath(id, to: path)
                self.name(id, name)
                return id
            }
            let id = try addPath(path)
            self.name(id, name)
            return id
        case .make(let draft, let name, let reshape):
            let was = try reshape.map { try skin($0, last: last) }
            var made = ModelerSkin(kind: draft.kind, curves: [], turns: draft.turns, keepsHeight: draft.keepsHeight ? true : nil)
            for c in draft.curves { made.curves.append(try curve(c, last: last)) }
            if let rails = draft.rails {
                var ids: [ModelerSkin.Curve] = []
                for c in rails { ids.append(try curve(c, last: last)) }
                made.rails = ids
            }
            let id: Int
            if let was {
                made.trims = skins?[was]?.trims
                made.seams = skins?[was]?.seams?.filter { made.madeFrom.contains($0.curve) }
                try setSkin(was, to: made)
                id = was
            } else {
                id = try addSkin(made)
            }
            self.name(id, name)
            if draft.meeting != nil || !draft.seams.isEmpty { try meet(id, draft.meeting, draft.seams, last: last) }
            if draft.capped {
                guard draft.kind == .loft, let a = skins?[id]?.curves.first, let b = skins?[id]?.curves.last,
                      let s = try solvedSkins()[id], case .tube = s.domain else {
                    throw skinRefusal("only a loft through closed sections has ends to fill")
                }
                try joinSkins([id, try addSkin(.init(kind: .edges, curves: [a])), try addSkin(.init(kind: .edges, curves: [b]))])
            }
            return id
        case .meet(let s, let all, let seams):
            let id = try skin(s, last: last)
            try meet(id, all, seams, last: last)
            return id
        case .trim(let s, let with, let keep, let along):
            let id = try skin(s, last: last)
            let kept: ModelerSkin.Trim.Keep = switch keep {
            case .inside: .inside
            case .outside: .outside
            case .near(let p): .near(p)
            }
            try trimSkin(id, by: .init(path: try path(with, last: last), keep: kept, along: along))
            return id
        case .untrim(let s):
            let id = try skin(s, last: last)
            guard var skin = skins?[id], skin.trims != nil else { throw skinRefusal("surface \(id) has no cut to take off") }
            skin.trims = nil
            try setSkin(id, to: skin)
            return id
        case .join(let list):
            var ids: [Int] = []
            for s in list {
                // A join named by its id brings its surfaces.
                if case .id(let j) = s, let members = skinJoins?[j] { ids += members } else { ids.append(try skin(s, last: last)) }
            }
            let j = try joinSkins(ids)
            guard let made = joins(detail: .coarse).first(where: { $0.id == j }) else { return j }
            let touching = Set(skinSeams().flatMap { $0.surfaces })
            if let alone = made.surfaces.first(where: { !touching.contains($0) }) {
                throw skinRefusal("surface \(alone) shares no edge with another to be joined along; make them from the same curve")
            }
            return j
        case .unjoin(let id):
            try unjoinSkins(id)
            return id
        case .erase(let s):
            let id = try skin(s, last: last)
            try removeSkin(id)
            names?[id] = nil
            return id
        case .smooth(let list, let density):
            var ids: [Int] = []
            for s in list {
                if case .id(let j) = s, let members = skinJoins?[j] { ids += members } else { ids.append(try skin(s, last: last)) }
            }
            return try smoothSkins(ids, density: density)
        case .movePoint(let c, let k, let by, let to):
            let id = try path(c, last: last)
            let at = paths?[id]?.anchors ?? []
            guard at.indices.contains(k) else { throw skinRefusal("curve \(id) has points 0 to \(at.count - 1), not \(k)") }
            let d = to.map { $0 - at[k] } ?? by ?? .zero
            guard d.length > 1e-9 else { throw ModelerError.zeroDistance }
            try movePathPoint(id, k, by: d)
            return id
        case .moveCurves(let list, let motion):
            var ids: [Int] = []
            for c in list { ids.append(try path(c, last: last)) }
            guard !motion.isNothing, let first = ids.first else { throw ModelerError.zeroDistance }
            try movePaths(ids, motion)
            return first
        }
    }
}

extension ModelerSkin.Meeting {
    /// What a person calls it.
    public var word: String {
        switch self {
        case .touch: "touching"
        case .tangent: "tangent"
        case .curvature: "curvature"
        }
    }
    public init?(word: String) {
        switch word.lowercased() {
        case "touch", "touching", "position", "g0": self = .touch
        case "tangent", "smooth", "g1": self = .tangent
        case "curvature", "flow", "g2": self = .curvature
        default: return nil
        }
    }
}

// MARK: - A smooth curve through points

extension ModelerSweepPath {

    /// The stretches of one smooth curve from `start` through every point of
    /// `points` in order: no corner and no sudden change of bend at any of
    /// them. Closed, it runs on from the last back to the start.
    public static func smooth(from start: Vec3, through points: [Vec3], closed: Bool = false) -> [ModelerPathSegment] {
        var at = [start]
        for p in points where (p - (at.last ?? start)).length > 1e-9 { at.append(p) }
        if closed, at.count > 2, let l = at.last, (l - start).length <= 1e-9 { at.removeLast() }
        guard at.count >= 2 else { return [] }
        let ring = closed && at.count >= 3
        // Spaced by the root of each chord: even through long and short gaps.
        let h = (0..<(ring ? at.count : at.count - 1)).map { (at[($0 + 1) % at.count] - at[$0]).length.squareRoot() }
        let slopes: [Vec3]
        if ring {
            slopes = SkinSpline.ringSlopes(h, at)
        } else {
            var x = [0.0]
            for d in h { x.append(x[x.count - 1] + d) }
            slopes = SkinSpline.slopes(x, at)
        }
        return h.indices.map { i in
            let j = (i + 1) % at.count
            return .curve(at[i] + slopes[i] * (h[i] / 3), at[j] - slopes[j] * (h[i] / 3), to: at[j])
        }
    }
}
