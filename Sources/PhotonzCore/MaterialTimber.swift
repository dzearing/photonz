import Foundation

// MARK: - Grain that runs along a timber
//
// Task `realistic-wood-species-grain-cuts-and-finishes-p`. A beam, a post, a
// rail or a table's leg is one piece of wood, not a surface to lay boards on:
// its grain runs along its longest side and its cut ends show its rings. Which
// parts are timbers, and which way each runs, is read off the triangles as a
// model is drawn (`TimberFinder`), as a round face's axis is
// (`MaterialPlacement.Round`), so nobody has to say it and a part that is
// stretched or turned keeps its grain along it. A flat frame made in one piece
// (a picture's, a door's) is found the same way, and its grain turns at each
// mitre.

extension MaterialPlacement {

    /// One piece of wood: which way it runs, how far it reaches, and which of
    /// a model's timbers it is, in the model's own metres.
    public struct Timber: Hashable, Codable, Sendable {
        /// Unit length, square to each other: along the grain, across it, and
        /// out of its widest side.
        public var along: Vec3
        public var across: Vec3
        public var facing: Vec3
        /// Its middle, and how far it reaches from it each of those ways.
        public var centre: Vec3
        public var half: Vec3
        /// Which log it was cut from, so two alike differ.
        public var number: Int
        /// A frame in one piece: how wide its members are, those that stand
        /// at its two ends along and those along its two sides, and which of
        /// the four are there (1 the far end, 2 the near, 4 the far side, 8
        /// the near). Nil for a plain timber.
        public var frame: Frame?

        public struct Frame: Hashable, Codable, Sendable {
            public var ends: Double
            public var sides: Double
            public var members: Int

            public init(ends: Double, sides: Double, members: Int) {
                self.ends = ends
                self.sides = sides
                self.members = members
            }
        }

        public init(along: Vec3, across: Vec3, facing: Vec3, centre: Vec3 = .zero, half: Vec3, number: Int = 0,
                    frame: Frame? = nil) {
            self.along = along
            self.across = across
            self.facing = facing
            self.centre = centre
            self.half = half
            self.number = number
            self.frame = frame
        }

        /// Narrow enough beside its length to be one length of wood, and no
        /// wider than timber is sawn: straight boards of a species laid on it
        /// become this one timber.
        public var isMember: Bool {
            if frame != nil { return true }
            let wide = max(half.y, half.z)
            return wide <= 0.2 && half.x >= wide * 2.5
        }

        /// How far it reaches across the grain, where a heart may lie inside
        /// it; a thin plank is sawn clear of the heart instead.
        public var boxesHeart: Bool { min(half.y, half.z) > max(half.y, half.z) * 0.35 && frame == nil }
    }
}

extension MaterialPattern {
    /// Straight boards of a wood, laid on a timber, are that timber: one
    /// length of the wood, its grain along it. Anything else is left as it is,
    /// and so are boards laid out on purpose (`layout`).
    public func cut(as timber: MaterialPlacement.Timber?) -> MaterialPattern {
        guard let timber, timber.isMember, kind == .stripes, let look = wood, layout == nil else { return self }
        var p = self
        p.kind = .rings
        p.size = grain ?? look.species.numbers.grain
        p.stretch = 1
        return p
    }

    /// One whole log of a wood follows the timber it is on.
    public var followsTimber: Bool { wood != nil && (kind == .rings || (kind == .stripes && layout == nil)) }
}

/// Finds a model's timbers from its triangles.
public enum TimberFinder {

    /// Above this many triangles the pieces are told apart only by part, not
    /// by which triangles touch.
    static let mostWelded = 200_000

    /// The timber each surface in `wanted` belongs to. `corners` and `normals`
    /// are three to a triangle, `surface` one, and `part` says which part of a
    /// model a surface is of, so two parts that touch are two pieces.
    public static func timbers(corners: [Vec3], normals: [Vec3], surface: [Int], wanted: Set<Int>,
                               part: (Int) -> Int) -> [Int: MaterialPlacement.Timber] {
        let count = surface.count
        guard !wanted.isEmpty, corners.count == count * 3, normals.count == corners.count else { return [:] }
        let parts = Dictionary(uniqueKeysWithValues: Set(surface).map { ($0, part($0)) })
        let wantedParts = Set(wanted.compactMap { parts[$0] })
        let used = (0..<count).filter { wantedParts.contains(parts[surface[$0]] ?? 0) }
        // Pieces: surfaces of one part whose triangles share a corner.
        var root: [Int: Int] = [:]
        func find(_ s: Int) -> Int {
            var at = s
            while let up = root[at], up != at { at = up }
            return at
        }
        if used.count <= mostWelded {
            var first: [SIMD4<Int32>: Int] = [:]
            first.reserveCapacity(used.count * 2)
            for t in used {
                let s = surface[t], block = Int32(truncatingIfNeeded: parts[s] ?? 0)
                for k in 0..<3 {
                    let c = corners[t * 3 + k] * 20_000
                    guard abs(c.x) < 1e9, abs(c.y) < 1e9, abs(c.z) < 1e9 else { continue }
                    let key = SIMD4(Int32(c.x.rounded()), Int32(c.y.rounded()), Int32(c.z.rounded()), block)
                    if let other = first[key] {
                        let a = find(s), b = find(other)
                        if a != b { root[max(a, b)] = min(a, b) }
                    } else {
                        first[key] = s
                    }
                }
            }
        } else {
            var first: [Int: Int] = [:]
            for s in Set(surface).sorted() {
                let block = parts[s] ?? 0
                if let other = first[block] { root[s] = other } else { first[block] = s }
            }
        }
        var piece: [Int: [Int]] = [:]
        for t in used { piece[find(surface[t]), default: []].append(t) }
        var found: [Int: MaterialPlacement.Timber] = [:]
        for (key, triangles) in piece { found[key] = timber(of: triangles, corners: corners, normals: normals) }
        // Which log: its part, then its place among that part's pieces, so
        // every way of drawing the model cuts it from the same one and a part
        // that is moved keeps its grain.
        for (block, keys) in Dictionary(grouping: found.keys, by: { parts[$0] ?? 0 }) {
            func place(_ key: Int) -> [Double] {
                let c = found[key]?.centre ?? .zero
                return [c.x, c.y, c.z].map { ($0 * 10_000).rounded() }
            }
            for (rank, key) in keys.sorted(by: { place($0).lexicographicallyPrecedes(place($1)) }).enumerated() {
                found[key]?.number = (block % 4096) * 64 + rank % 64
            }
        }
        return wanted.reduce(into: [:]) { out, s in out[s] = found[find(s)] }
    }

    /// The way one piece runs, how far it reaches, and whether it is a frame.
    static func timber(of triangles: [Int], corners: [Vec3], normals: [Vec3]) -> MaterialPlacement.Timber? {
        // The ways its faces look, by how much of it looks each way.
        var ways: [(way: Vec3, area: Double)] = []
        var whole = 0.0
        var areas: [(Vec3, Double)] = []
        areas.reserveCapacity(triangles.count)
        for t in triangles {
            let a = corners[t * 3], b = corners[t * 3 + 1], c = corners[t * 3 + 2]
            let cross = (b - a).cross(c - a)
            let area = cross.length * 0.5
            guard area > 1e-12 else { continue }
            let n = cross.normalized
            whole += area
            areas.append((n, area))
            if let i = ways.firstIndex(where: { abs($0.way.dot(n)) > 0.995 }) {
                ways[i].area += area
            } else if ways.count < 48 {
                ways.append((n, area))
            }
        }
        guard whole > 0 else { return nil }
        ways.sort { $0.area > $1.area }
        let main = ways.prefix(8).map(\.way)
        // The run is square to most of its faces: a face's own way, or the way
        // two of them meet.
        var candidates = main
        for i in main.indices {
            for j in main.indices where j > i {
                let c = main[i].cross(main[j])
                if c.length > 0.2 { candidates.append(c.normalized) }
            }
        }
        func reach(_ way: Vec3) -> (low: Double, high: Double) {
            var low = Double.infinity, high = -Double.infinity
            for t in triangles {
                for k in 0..<3 {
                    let v = corners[t * 3 + k].dot(way)
                    low = min(low, v)
                    high = max(high, v)
                }
            }
            return (low, high)
        }
        var best: (way: Vec3, length: Double)?
        for way in candidates {
            let square = areas.reduce(0.0) { $0 + (abs($1.0.dot(way)) < 0.1 ? $1.1 : 0) }
            guard square >= whole * 0.45 else { continue }
            let r = reach(way)
            if (best?.length ?? 0) * 1.001 < r.high - r.low { best = (way, r.high - r.low) }
        }
        guard var along = best?.way else { return nil }
        if along.x + along.y * 1.01 + along.z * 1.02 < 0 { along = -along }
        // Its widest side.
        let side = ways.first { abs($0.way.dot(along)) < 0.1 }?.way ?? along.anyPerpendicular
        var facing = (side - along * side.dot(along)).normalized
        if facing.y + facing.z * 1.01 + facing.x * 1.02 < 0 { facing = -facing }
        let across = facing.cross(along).normalized
        let a = reach(along), c = reach(across), f = reach(facing)
        let centre = along * ((a.low + a.high) / 2) + across * ((c.low + c.high) / 2) + facing * ((f.low + f.high) / 2)
        let half = Vec3((a.high - a.low) / 2, (c.high - c.low) / 2, (f.high - f.low) / 2)
        var timber = MaterialPlacement.Timber(along: along, across: across, facing: facing, centre: centre, half: half)
        timber.frame = frame(timber, triangles: triangles, corners: corners)
        return timber
    }

    /// Whether a flat piece is a frame round an opening: its widest side drawn
    /// on a grid, with nothing in the middle, wood at two sides or more, and
    /// wood at the corners those sides meet in.
    static func frame(_ timber: MaterialPlacement.Timber, triangles: [Int], corners: [Vec3]) -> MaterialPlacement.Timber.Frame? {
        let n = 96
        guard timber.half.z < min(timber.half.x, timber.half.y) * 0.8, timber.half.x > 0, timber.half.y > 0 else { return nil }
        var wood = [Bool](repeating: false, count: n * n)
        for t in triangles {
            var p: [(x: Double, y: Double)] = []
            let v = (0..<3).map { corners[t * 3 + $0] - timber.centre }
            // Every face seen from its front, eased edges and mouldings too;
            // only those edge on to it draw nothing.
            guard abs((v[1] - v[0]).cross(v[2] - v[0]).normalized.dot(timber.facing)) > 0.05 else { continue }
            for c in v {
                p.append((x: (c.dot(timber.along) / timber.half.x + 1) * 0.5 * Double(n),
                          y: (c.dot(timber.across) / timber.half.y + 1) * 0.5 * Double(n)))
            }
            let lowX = max(0, Int(p.map(\.x).min() ?? 0)), highX = min(n - 1, Int(p.map(\.x).max() ?? 0))
            let lowY = max(0, Int(p.map(\.y).min() ?? 0)), highY = min(n - 1, Int(p.map(\.y).max() ?? 0))
            guard lowX <= highX, lowY <= highY else { continue }
            func edge(_ a: Int, _ b: Int, _ x: Double, _ y: Double) -> Double {
                (p[b].x - p[a].x) * (y - p[a].y) - (p[b].y - p[a].y) * (x - p[a].x)
            }
            for j in lowY...highY {
                for i in lowX...highX where !wood[j * n + i] {
                    let x = Double(i) + 0.5, y = Double(j) + 0.5
                    let e = (edge(0, 1, x, y), edge(1, 2, x, y), edge(2, 0, x, y))
                    if (e.0 >= 0 && e.1 >= 0 && e.2 >= 0) || (e.0 <= 0 && e.1 <= 0 && e.2 <= 0) { wood[j * n + i] = true }
                }
            }
        }
        let mid = n / 2
        guard !wood[mid * n + mid] else { return nil }
        // Walking in from each side at its middle: how far the wood goes.
        func depth(_ at: (Int) -> Int) -> Int {
            var k = 0
            while k < mid, wood[at(k)] { k += 1 }
            return k
        }
        let far = depth { mid * n + (n - 1 - $0) }, near = depth { mid * n + $0 }
        let top = depth { (n - 1 - $0) * n + mid }, bottom = depth { $0 * n + mid }
        var members = 0
        if far > 0 { members |= 1 }
        if near > 0 { members |= 2 }
        if top > 0 { members |= 4 }
        if bottom > 0 { members |= 8 }
        guard members.nonzeroBitCount >= 2 else { return nil }
        func corner(_ x: Bool, _ y: Bool) -> Bool { wood[(y ? n - 1 : 0) * n + (x ? n - 1 : 0)] }
        for (x, end) in [(true, 1), (false, 2)] {
            for (y, side) in [(true, 4), (false, 8)] where members & end != 0 && members & side != 0 {
                guard corner(x, y) else { return nil }
            }
        }
        let cell = (x: 2 * timber.half.x / Double(n), y: 2 * timber.half.y / Double(n))
        let ends = Double(max(far, near)) * cell.x, sides = Double(max(top, bottom)) * cell.y
        let given = max(ends, sides)
        return .init(ends: ends > 0 ? ends : given, sides: sides > 0 ? sides : given, members: members)
    }
}

// MARK: Starting at a wall

/// The side of a surface a floor's first board lies along.
public enum PatternStart: String, CaseIterable, Hashable, Codable, Sendable {
    case left, right, back, front

    public var title: String { rawValue.capitalized }

    /// The way it is from the middle of a surface looking `facing`: on a floor
    /// back is away from the front of the model, on a wall it is up.
    public func way(facing: Vec3) -> Vec3 {
        let level = abs(facing.normalized.y) > 0.7
        switch self {
        case .left, .right:
            let right = level ? Vec3(1, 0, 0) : Vec3(0, 1, 0).cross(facing).normalized
            return self == .right ? right : -right
        case .back: return level ? Vec3(0, 0, -1) : Vec3(0, 1, 0)
        case .front: return level ? Vec3(0, 0, 1) : Vec3(0, -1, 0)
        }
    }
}

extension MaterialPlacement {
    /// This placement with its first board's edge on the side `start` of the
    /// surface through `points`: moved along or across the run, whichever
    /// that side is square to.
    public func started(at points: [Vec3]) -> MaterialPlacement {
        guard let start, !points.isEmpty else { return self }
        let a = axes(facing: nil), way = start.way(facing: a.facing)
        var p = self
        let onAcross = abs(way.dot(a.across)) >= abs(way.dot(a.along))
        let axis = onAcross ? a.across : a.along
        let reach = points.map { $0.dot(axis) }
        guard let edge = way.dot(axis) >= 0 ? reach.max() : reach.min() else { return self }
        if onAcross { p.shiftAcross += edge } else { p.shiftAlong += edge }
        p.start = nil
        return p
    }
}
