import Foundation

// MARK: - Sculpts in a body
//
// A body keeps its sculpts beside its faces, sweeps and smooth objects
// (`ModelerBody.sculpts`, nil when none, so an older body stores the same
// bytes). A sculpt is drawn as one surface `Sculpt<id>`, shaded smooth, and
// is a part like any other: it takes a material, sits in a group, moves with
// its part, is keyed on a video and lit by the real-light renderer, because
// every one of those reads the body's mesh.
//
// A sculpt made from a skeleton keeps the skeleton, so the balls can be
// moved, added or resized and the skin made again before any sculpting.

/// A sculpted surface and what it was made from.
public struct ModelerSculpt: Hashable, Codable, Sendable {
    /// The balls it was skinned from; nil for one made another way.
    public var skeleton: SculptSkeleton?
    /// The edge length it is meshed to, metres.
    public var detail: Double
    public var mesh: SculptMesh
    /// How many brush strokes have been laid on it since its skin was
    /// made; nil for none, so a sculpt never stroked stores as before.
    public var strokes: Int?
    /// What is done on one side is done on the other (`SculptSymmetry.swift`);
    /// nil as its skeleton has it, or off without one.
    public var symmetry: Bool?
    /// Where its two sides meet; nil where nobody has asked, or x = 0.
    public var middle: SculptMiddle?
    /// A lump of clay standing by itself (`SculptLump`), one with the first
    /// sculpt it is moved to touch; nil for every other.
    public var isLoose: Bool?
    /// The name of the part it is to be, for one just lifted off another
    /// sculpt (`ModelerBody.takeExtracted`); nil for every sculpt at rest.
    public var leavesFor: String?

    public init(skeleton: SculptSkeleton?, detail: Double, mesh: SculptMesh, strokes: Int? = nil) {
        self.skeleton = skeleton
        self.detail = detail
        self.mesh = mesh
        self.strokes = strokes
    }

    /// The sculpt moved, turned or sized as a whole, its skeleton with it.
    /// A ball's radius grows by the scale's average factor.
    public func moved(_ motion: ModelerMotion) -> ModelerSculpt {
        var out = self
        out.mesh = mesh.moved(motion)
        var grow = 1.0
        if case .scale(_, let f) = motion { grow = pow(abs(f.x * f.y * f.z), 1.0 / 3) }
        out.detail = detail * grow
        // Its middle goes with it.
        let at = middle ?? skeleton?.middle
        if isSymmetric || at != nil {
            let now = (at ?? .x).moved(motion), kept = now == .x ? nil : now
            out.middle = kept
            out.skeleton?.middle = kept
        }
        if var s = out.skeleton {
            s.balls = s.balls.map { b in
                var m = b
                m.center = motion.apply(b.center)
                m.radius = b.radius * grow
                return m
            }
            out.skeleton = s
        }
        return out
    }
}

/// A sculpt step of model_solid.
public enum ModelerSculptStep: Hashable, Sendable {
    /// A skeleton of balls skinned into a new sculpt, or, on a sculpt, its
    /// skeleton replaced and the skin made again. Nil mirror, middle and
    /// detail keep the sculpt's own (a new one has no symmetry, and the
    /// skeleton's suggested detail).
    case skeleton([SculptBall], mirror: Bool?, middle: SculptMiddle? = nil, detail: Double?, on: ModelerSculptTarget?)
    /// A closed surface made another way (a cloth, a curtain), a sculpt from
    /// here on.
    case made(SculptMesh, detail: Double)
    /// Clay matched to pictures (`ClayMatcher`), in place of the sculpt that
    /// was there, or a new one. `middle`: where its two sides meet, when it
    /// is alike on both.
    case matched(SculptMesh, detail: Double, middle: Double?, on: ModelerSculptTarget?)
    /// Symmetry turned on or off for one sculpt, its surface left as it is.
    case symmetry(Bool, on: ModelerSculptTarget)
    /// What is on one side put on the other too.
    case copySide(right: Bool, on: ModelerSculptTarget)
    /// A brush stroke laid on a sculpt.
    case stroke(SculptStroke, on: ModelerSculptTarget)
    /// A stroke a person drew, already laid on the open sculpt
    /// (`SculptLive`): the surface it left, counted as one stroke.
    case brushed(SculptMesh, on: Int)
    /// The same for a sculpt a person stretched, whose middle goes by `by`.
    case stretched(SculptMesh, on: Int, by: ModelerMotion)
    /// A lump of clay put down away from the rest.
    case lump(SculptMesh, detail: Double)
    /// A lump standing by itself moved.
    case slid(Int, by: Vec3)
    /// A lump already blended in (`SculptMesh.joined`): the surface it left,
    /// and the sculpt the lump was, when it stood by itself.
    case joined(SculptMesh, on: Int, taking: Int?)
    /// Everything solid in the part (faces, smooth objects, sculpts) made
    /// into one evenly meshed sculpt at `detail` (nil: the finest sculpt's
    /// own, or about 40,000 triangles' worth).
    case remesh(detail: Double?)
    /// A sculpt's whole mask inverted, blurred or cleared.
    case mask(SculptMaskChange, on: ModelerSculptTarget)
    /// A sculpt's regions shown, hidden, masked or made of the mask.
    case region(SculptRegionChange, on: ModelerSculptTarget)
    /// The masked area lifted off as a shell this thick, a sculpt that goes
    /// to a part of its own.
    case extract(thickness: Double, name: String?, on: ModelerSculptTarget)
    /// Everything on one side of a cut taken away.
    case slice(SculptCut, mirror: Bool, on: ModelerSculptTarget)
}

extension ModelerStep {
    /// A stroke a person drew, already laid, or a mask, a region or symmetry,
    /// which are not seen outside the modelling view.
    public var isBrushed: Bool {
        switch self {
        case .sculpt(.brushed), .sculpt(.stretched), .sculpt(.joined(_, on: _, taking: nil)), .sculpt(.mask), .sculpt(.region), .sculpt(.symmetry): true
        default: false
        }
    }
}

/// Which sculpt a step works on.
public enum ModelerSculptTarget: Hashable, Sendable {
    case id(Int)
    /// The one the step before made or changed, or the body's only one.
    case last
}

extension ModelerBody {

    /// Adds a sculpt skinned from `skeleton`; returns its id.
    public mutating func addSculpt(skeleton: SculptSkeleton, detail: Double? = nil) throws -> Int {
        let s = try skeleton.validated()
        let (mesh, d) = try s.skinned(detail: detail ?? s.suggestedDetail)
        let id = newID()
        sculpts = (sculpts ?? [:]).merging([id: ModelerSculpt(skeleton: s, detail: d, mesh: mesh)]) { $1 }
        return id
    }

    /// The sculpt's skeleton replaced by `skeleton` and its skin made again
    /// at `detail` (nil keeps its own).
    public mutating func reskin(_ id: Int, skeleton: SculptSkeleton, detail: Double?) throws {
        guard let was = sculpts?[id] else { throw SculptError("there is no sculpt \(id)") }
        if let n = was.strokes, n > 0 {
            throw SculptError("sculpt \(id) has \(n) brush stroke\(n == 1 ? "" : "s"); a new skin would throw them away. Undo the strokes first, or start a new sculpt")
        }
        let s = try skeleton.validated()
        let (mesh, d) = try s.skinned(detail: detail ?? was.detail)
        sculpts?[id] = ModelerSculpt(skeleton: s, detail: d, mesh: mesh)
    }

    /// Takes a sculpt away.
    public mutating func removeSculpt(_ id: Int) throws {
        guard sculpts?[id] != nil else { throw SculptError("there is no sculpt \(id)") }
        sculpts?[id] = nil
        if sculpts?.isEmpty == true { sculpts = nil }
    }

    /// The volume inside every sculpt.
    var sculptVolume: Double {
        (sculpts ?? [:]).values.reduce(0) { $0 + max(0, $1.mesh.volume) }
    }

    /// Two corners of each sculpt's box: enough for the body's bounds
    /// without reading every point twice.
    var sculptCorners: [Vec3] {
        (sculpts ?? [:]).values.flatMap { s -> [Vec3] in
            guard let (lo, hi) = s.mesh.bounds else { return [] }
            return [lo, hi]
        }
    }

    mutating func runSculpt(_ step: ModelerSculptStep, last: Int?) throws -> Int {
        do {
            switch step {
            case .skeleton(let balls, let mirror, let middle, let detail, let on):
                guard let on else {
                    return try addSculpt(skeleton: SculptSkeleton(balls: balls, mirror: mirror ?? false, middle: middle), detail: detail)
                }
                let id = try sculptID(on, last: last)
                guard let was = sculpts?[id] else { throw SculptError("there is no sculpt \(id); the answer's sculpts list them") }
                try reskin(id, skeleton: SculptSkeleton(balls: balls, mirror: mirror ?? was.isSymmetric, middle: middle ?? was.middle ?? was.skeleton?.middle),
                           detail: detail)
                return id
            case .made(let mesh, let detail):
                guard mesh.quality.closed else { throw SculptError("the surface does not close") }
                let id = newID()
                sculpts = (sculpts ?? [:]).merging([id: ModelerSculpt(skeleton: nil, detail: detail, mesh: mesh)]) { $1 }
                return id
            case .matched(let mesh, let detail, let middle, let on):
                guard mesh.quality.closed else { throw SculptError("the surface does not close") }
                let id: Int
                if let on { id = try sculptID(on, last: last) } else { id = newID() }
                var s = ModelerSculpt(skeleton: nil, detail: detail, mesh: mesh)
                if let middle { (s.symmetry, s.middle) = (true, abs(middle) < 1e-9 ? nil : SculptMiddle(x: middle)) }
                sculpts = (sculpts ?? [:]).merging([id: s]) { $1 }
                return id
            case .stroke(let stroke, let on):
                guard sculpts?.isEmpty == false else {
                    throw SculptError("there is no sculpt to stroke; make one first with a skeleton step")
                }
                let id = try sculptID(on, last: last)
                guard var s = sculpts?[id] else { throw SculptError("there is no sculpt \(id); the answer's sculpts list them") }
                s.mesh = try s.mesh.stroked(stroke.laid(on: s), detail: s.detail)
                s.strokes = (s.strokes ?? 0) + 1
                sculpts?[id] = s
                return id
            case .brushed(let mesh, let id):
                guard var s = sculpts?[id] else { throw SculptError("there is no sculpt \(id)") }
                s.mesh = mesh
                s.strokes = (s.strokes ?? 0) + 1
                sculpts?[id] = s
                return id
            case .stretched(let mesh, let id, let motion):
                guard var s = sculpts?[id] else { throw SculptError("there is no sculpt \(id)") }
                let was = s.ownMiddle, now = was.moved(motion)
                if now != was { s.middle = now }
                s.mesh = mesh
                s.strokes = (s.strokes ?? 0) + 1
                sculpts?[id] = s
                return id
            case .lump(let mesh, let detail):
                let id = newID()
                var s = ModelerSculpt(skeleton: nil, detail: detail, mesh: mesh)
                if sculpts?.isEmpty == false { s.isLoose = true }
                sculpts = (sculpts ?? [:]).merging([id: s]) { $1 }
                return id
            case .slid(let id, let by):
                guard let s = sculpts?[id] else { throw SculptError("there is no sculpt \(id)") }
                sculpts?[id] = s.moved(.move(by))
                return id
            case .joined(let mesh, let id, let taking):
                guard var s = sculpts?[id] else { throw SculptError("there is no sculpt \(id)") }
                if let taking, taking != id { sculpts?[taking] = nil }
                s.mesh = mesh
                s.strokes = (s.strokes ?? 0) + 1
                // One of two lumps that met is no longer by itself.
                if sculpts?.count == 1 { s.isLoose = nil }
                sculpts?[id] = s
                return id
            case .remesh(let detail):
                return try remesh(detail: detail)
            case .mask(let change, let on):
                let (id, s) = try sculpt(on, last: last)
                sculpts?[id]?.mesh = s.mesh.masked(change)
                return id
            case .region(let change, let on):
                let (id, s) = try sculpt(on, last: last)
                sculpts?[id]?.mesh = try s.mesh.parted(change)
                return id
            case .symmetry(let isOn, let on):
                let (id, s) = try sculpt(on, last: last)
                sculpts?[id] = s.symmetric(isOn)
                return id
            case .copySide(let right, let on):
                let (id, s) = try sculpt(on, last: last)
                sculpts?[id] = try s.copied(right: right)
                return id
            case .extract(let thickness, let name, let on):
                let (id, s) = try sculpt(on, last: last)
                let mesh = try s.mesh.extracted(thickness: thickness, detail: s.detail)
                var made = ModelerSculpt(skeleton: nil, detail: min(s.detail, thickness / 2.5), mesh: mesh)
                made.leavesFor = name ?? "Shell"
                let new = newID()
                sculpts?[new] = made
                // The next step is still about the one it came from.
                return id
            case .slice(let cut, let mirror, let on):
                var (id, s) = try sculpt(on, last: last)
                guard s.mesh.hidden == nil else { throw SculptError("part of the sculpt is hidden and would be cut unseen; show it all first") }
                s.mesh = try s.mesh.sliced(cut, detail: s.detail, across: mirror ? s.ownMiddle : nil)
                // Its balls no longer say what it is.
                s.strokes = (s.strokes ?? 0) + 1
                sculpts?[id] = s
                return id
            }
        } catch let e as SculptError {
            throw ModelerStepFailure(step: 0, words: e.description + ".")
        }
    }

    /// The strokes from step `first` on that are laid on the same sculpt,
    /// laid as one: how many steps they were and the sculpt's id. Nil when
    /// there are not two to gain by it. A refusal names its own step.
    mutating func runStrokes(_ steps: [ModelerStep], from first: Int, last: Int?) throws -> (steps: Int, id: Int)? {
        var strokes: [SculptStroke] = [], on: ModelerSculptTarget?
        for step in steps[first...] {
            guard case .sculpt(.stroke(let stroke, let target)) = step else { break }
            guard on == nil || on == target || target == .last else { break }
            on = on ?? target
            strokes.append(stroke)
        }
        guard strokes.count > 1, let on, sculpts?.isEmpty == false else { return nil }
        func failure(_ i: Int, _ error: SculptError) -> ModelerStepFailure {
            ModelerStepFailure(step: first + i + 1, words: error.description + ".")
        }
        let id: Int
        do { id = try sculptID(on, last: last) } catch let error as SculptError { throw failure(0, error) }
        guard var s = sculpts?[id] else { return nil }
        s.mesh = try s.mesh.stroked(strokes.map { $0.laid(on: s) }, detail: s.detail, said: failure)
        s.strokes = (s.strokes ?? 0) + strokes.count
        sculpts?[id] = s
        return (strokes.count, id)
    }

    private func sculpt(_ target: ModelerSculptTarget, last: Int?) throws -> (Int, ModelerSculpt) {
        guard sculpts?.isEmpty == false else { throw SculptError("there is no sculpt yet; make one first with a skeleton or remesh step") }
        let id = try sculptID(target, last: last)
        guard let s = sculpts?[id] else { throw SculptError("there is no sculpt \(id); the answer's sculpts list them") }
        return (id, s)
    }

    /// The shells lifted off its sculpts, taken out of it, each in a body of
    /// its own, for whoever keeps the parts to make parts of.
    public mutating func takeExtracted() -> [(name: String, body: ModelerBody)] {
        let leaving = (sculpts ?? [:]).filter { $0.value.leavesFor != nil }.sorted { $0.key < $1.key }
        guard !leaving.isEmpty else { return [] }
        return leaving.map { id, s in
            sculpts?[id] = nil
            var body = ModelerBody(), own = s
            own.leavesFor = nil
            body.sculpts = [body.newID(): own]
            return (s.leavesFor ?? "Shell", body)
        }
    }

    private func sculptID(_ target: ModelerSculptTarget, last: Int?) throws -> Int {
        switch target {
        case .id(let id):
            guard sculpts?[id] != nil else { throw SculptError("there is no sculpt \(id); the answer's sculpts list them") }
            return id
        case .last:
            if let last, sculpts?[last] != nil { return last }
            let all = (sculpts ?? [:]).keys
            guard all.count == 1, let only = all.first else {
                throw SculptError("say which sculpt by its id: \"last\" works when a step before made one or the body has only one")
            }
            return only
        }
    }
}

extension SculptStroke {
    /// The stroke as `sculpt` takes it: across that sculpt's own middle, and
    /// with its symmetry when the stroke says none.
    func laid(on sculpt: ModelerSculpt) -> SculptStroke {
        var out = self
        if symmetry == .ofTheSculpt { out.symmetry = sculpt.isSymmetric ? .x : [] }
        if out.middle == nil { out.middle = sculpt.ownMiddle }
        return out
    }
}

// MARK: Drawing

extension PrimitiveMesh {
    /// A whole sculpt as one named surface, shaded smooth but for its hard
    /// edges (`SculptHardEdge`): a point there is given once for each side.
    mutating func append(_ name: String, _ m: SculptMesh) {
        guard !m.triangles.isEmpty else { return }
        let base = UInt32(positions.count)
        let n = m.normals
        positions += m.positions
        normals += n
        uvs += m.positions.map { SIMD2($0.x + $0.z, $0.y) }
        var indices: [UInt32] = []
        indices.reserveCapacity(m.triangles.count * 3)
        for t in m.triangles { indices += [base + t.x, base + t.y, base + t.z] }
        for (p, sides) in m.sides(n).sorted(by: { $0.key < $1.key }) where sides.count > 1 {
            for (k, side) in sides.enumerated() {
                var own = base + UInt32(p)
                if k == 0 {
                    normals[Int(own)] = side.normal
                } else {
                    own = UInt32(positions.count)
                    positions.append(m.positions[p])
                    normals.append(side.normal)
                    uvs.append(uvs[Int(base) + p])
                }
                for t in side.triangles {
                    let c = m.triangles[t]
                    indices[3 * t + (Int(c.x) == p ? 0 : Int(c.y) == p ? 1 : 2)] = own
                }
            }
        }
        if let i = surfaces.firstIndex(where: { $0.name == name }) {
            surfaces[i].indices += indices
        } else {
            surfaces.append(Surface(name: name, indices: indices))
        }
    }
}

// MARK: What an agent is told

extension ModelerRead {
    /// A sculpt as an agent reads it.
    public struct Sculpt: Encodable, Hashable, Sendable {
        public var id: Int
        /// How many balls its skeleton was given (before the mirror); nil
        /// for one made without a skeleton.
        public var balls: Int?
        /// What is done on one side is done on the other.
        public var symmetry: Bool
        /// A place on its middle, where that is not x = 0.
        public var middle: [Double]?
        /// The balls as given, while there are few enough to list.
        public var skeleton: [Ball]?
        public var detail: Double
        public var triangles: Int
        public var points: Int
        public var closed: Bool
        /// The smallest corner of any triangle, degrees.
        public var smallestAngle: Double
        public var volume: Double
        public var bounds: Bounds
        /// Brush strokes laid on it; nil for none.
        public var strokes: Int?
        /// How much of its surface is masked, 0 to 1; nil for no mask.
        public var masked: Double?
        /// The regions painted on it; nil for none.
        public var regions: [Region]?
        /// The shortest, middle and longest edge, metres: dynamic detail
        /// keeps the triangles under a brush near the detail size.
        public var edges: [Double]

        public struct Region: Encodable, Hashable, Sendable {
            public var id: Int
            /// How much of the surface it has, 0 to 1.
            public var share: Double
            public var hidden: Bool?
        }

        public struct Ball: Encodable, Hashable, Sendable {
            public var at: [Double]
            public var radius: Double
            public var from: Int?
            /// Stands on its side alone though symmetry is on.
            public var alone: Bool?
        }
    }

    static func sculpts(_ body: ModelerBody) -> [Sculpt]? {
        let ids = (body.sculpts ?? [:]).keys.sorted()
        guard !ids.isEmpty else { return nil }
        return ids.compactMap { id in
            guard let s = body.sculpts?[id] else { return nil }
            let q = s.mesh.quality
            let (lo, hi) = s.mesh.bounds ?? (.zero, .zero)
            let few = (s.skeleton?.balls.count ?? 0) <= 60
            return Sculpt(id: id, balls: s.skeleton?.balls.count, symmetry: s.isSymmetric, middle: s.isSymmetric && s.ownMiddle != .x ? triple(s.ownMiddle.normal * s.ownMiddle.offset) : nil,
                          skeleton: few ? s.skeleton?.balls.map { Sculpt.Ball(at: triple($0.center), radius: rounded($0.radius), from: $0.parent, alone: $0.alone) } : nil,
                          detail: rounded(s.detail), triangles: s.mesh.triangles.count, points: s.mesh.positions.count,
                          closed: q.closed, smallestAngle: (q.smallestAngle * 10).rounded() / 10, volume: rounded(q.volume),
                          bounds: Bounds(min: triple(lo), max: triple(hi)), strokes: s.strokes, masked: s.mesh.mask.map { m in rounded(Double(m.filter { $0 >= 128 }.count) / Double(max(m.count, 1))) },
                          regions: s.mesh.region == nil ? nil : s.mesh.regionShares.map { Sculpt.Region(id: $0.id, share: rounded($0.share), hidden: $0.hidden ? true : nil) },
                          edges: [rounded(q.shortestEdge), rounded(q.typicalEdge), rounded(q.longestEdge)])
        }
    }
}
