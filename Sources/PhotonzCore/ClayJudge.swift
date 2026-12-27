import Foundation

// MARK: - How far off a sculpt is, and why
//
// The pictures and our own clay drawn like them, both read the same way
// (`ClayReading`), laid over each other area by area. An outline that agrees
// proves little: a head with melted ears and no lips overlaps its picture by
// 95 parts in 100. So what decides is the way the surface faces inside the
// outline, and outlines and landmarks can only count against it.
//
// For each area it says what is wrong first: that it sits elsewhere, that it
// stands too far out or in, that it is flattened, and which ridge or groove is
// missing, where, and by how much. The words come from the shapes alone;
// nothing here knows a nose from a handle.

/// A part of the subject boxed in one or more of the pictures.
public struct ClayArea: Hashable, Sendable {
    public var name: String
    /// By the picture's number: x and y from the top left, 0 to 1.
    public var boxes: [Int: Box]

    public struct Box: Hashable, Codable, Sendable {
        public var x: Double, y: Double, width: Double, height: Double
        public init(x: Double, y: Double, width: Double, height: Double) {
            (self.x, self.y, self.width, self.height) = (x, y, width, height)
        }
    }

    public init(name: String, boxes: [Int: Box]) {
        self.name = name
        self.boxes = boxes
    }
}

/// A point on the picture and where the same point is on the clay.
public struct ClayMark: Hashable, Sendable {
    public var name: String
    public var picture: Int
    public var x: Double, y: Double
    /// Nil: looked for by the shape round it.
    public var on: [Double]?
    public init(name: String, picture: Int, x: Double, y: Double, on: [Double]? = nil) {
        (self.name, self.picture, self.x, self.y, self.on) = (name, picture, x, y, on)
    }
}

public struct ClayFault: Hashable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// All there, somewhere else.
        case moved
        /// Stands too far out, or not far enough.
        case out, short
        /// Its form is faint or gone.
        case flat
        case missingRidge, missingGroove, extraRidge, extraGroove
    }
    public var kind: Kind
    /// Metres.
    public var amount: Double
    /// Which picture shows it.
    public var picture: Int
    /// In plain words, for whoever is to put it right.
    public var words: String
    /// The middle of it on the picture, 0 to 1 from the top left.
    public var at: [Double]
    /// The way it has gone, in the model.
    public var way: [Double]
}

public struct ClayScore: Hashable, Codable, Sendable {
    public struct View: Hashable, Codable, Sendable {
        /// How much of the two outlines is shared, 0 to 1.
        public var outline: Double
        /// How far the surface is turned from the picture's, degrees, on average.
        public var facing: Double
    }
    public struct Area: Hashable, Codable, Sendable {
        public var name: String
        public var facing: Double
        /// 1 is as far off as two readings of the same thing may be; above
        /// that it is wrong.
        public var off: Double
        /// What is wrong, worst first. Empty when nothing is.
        public var faults: [ClayFault]
    }
    public struct Mark: Hashable, Codable, Sendable {
        public var name: String
        /// How far off, a share of the subject's height; nil: nothing like it was found.
        public var off: Double?
    }
    public var views: [View]
    /// Worst first.
    public var areas: [Area]
    public var marks: [Mark]

    public var outline: Double { views.map(\.outline).min() ?? 0 }
    public var facing: Double { views.isEmpty ? 0 : views.map(\.facing).reduce(0, +) / Double(views.count) }
    /// The marks' average, of those found.
    public var marksOff: Double? {
        let all = marks.compactMap(\.off)
        return all.isEmpty ? nil : all.reduce(0, +) / Double(all.count)
    }
    public var wrong: [Area] { areas.filter { $0.off > 1 } }
    /// Good outlines alone never pass it.
    public var isAlike: Bool { wrong.isEmpty && facing < 9 && outline > 0.95 && (marksOff ?? 0) < 0.02 }
}

public struct ClayJudge: Sendable {
    /// The pictures as read, and the clay drawn like each and read the same way.
    public var wanted: [ClayPicture]
    public var made: [ClayPicture]
    /// The subject's height, metres.
    public var tall: Float

    /// How far apart two readings of the same thing are at most, degrees.
    static let same: Float = 8.5

    public init(wanted: [ClayPicture], made: [ClayPicture], tall: Float) {
        self.wanted = wanted
        self.made = made
        self.tall = tall
    }

    public func score(areas: [ClayArea], marks: [ClayMark] = []) -> ClayScore {
        let pairs = zip(wanted, made).map { ($0, $1) }
        let views = pairs.map { w, m in
            var both: Float = 0, any: Float = 0, turned: Float = 0
            for k in w.mask.indices {
                let a = w.mask[k] >= 0.5, b = m.mask[k] >= 0.5
                if a || b { any += 1 }
                guard a, b else { continue }
                both += 1
                turned += Self.degrees(w.normals[k], m.normals[k])
            }
            return ClayScore.View(outline: Double(both / max(any, 1)), facing: Double(turned / max(both, 1)))
        }
        let inside = made.map { $0.inside() }
        var found = [ClayScore.Area?](repeating: nil, count: areas.count)
        found.withUnsafeMutableBufferPointer { out in
            nonisolated(unsafe) let out = out
            DispatchQueue.concurrentPerform(iterations: areas.count) { out[$0] = judge(areas[$0], inside) }
        }
        return ClayScore(views: views, areas: found.compactMap { $0 }.sorted { $0.off > $1.off },
                         marks: marks.compactMap(mark))
    }

    static func degrees(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { acos(min(max(sculptDot(a, b), -1), 1)) * 180 / .pi }

    // MARK: One area

    private struct Found {
        var fault: ClayFault
        var rank: Float
        /// Said by the outline.
        var outlines = false
    }

    private func judge(_ area: ClayArea, _ inside: [[Float]]) -> ClayScore.Area? {
        var parts: [(facing: Float, weight: Float, found: [Found], outline: Float)] = []
        for (i, box) in area.boxes.sorted(by: { $0.key < $1.key }) where wanted.indices.contains(i) && made.indices.contains(i) {
            if let p = judge(box, i, inside[i]) { parts.append(p) }
        }
        let all = parts.reduce(0) { $0 + $1.weight }
        guard all > 0 else { return nil }
        let facing = parts.reduce(0) { $0 + $1.facing * $1.weight } / all, most = parts.map(\.weight).max() ?? 0
        let outline = parts.map(\.outline).max() ?? 0, least = 0.012 * tall
        let off = max(facing / Self.same, 0) + (outline > least ? outline / (0.03 * tall) : 0)
        // What a picture only shows edge on is said by its outline alone.
        let faults = parts.flatMap { p in p.found.filter { p.weight > most / 2 || $0.outlines } }
            .sorted { $0.rank > $1.rank }.map(\.fault)
        var said: [ClayFault] = []
        for f in faults where !said.contains(where: { $0.kind == f.kind }) && said.count < 3 { said.append(f) }
        return ClayScore.Area(name: area.name, facing: Double(facing), off: Double(off), faults: off > 1 ? said : [])
    }

    /// One box of one picture: how far it is turned, how many pixels it is,
    /// what is wrong, and how far its outline is off.
    private func judge(_ box: ClayArea.Box, _ i: Int, _ inside: [Float]) -> (facing: Float, weight: Float, found: [Found], outline: Float)? {
        let w = wanted[i], m = made[i], W = w.width, H = w.height, pixel = 1 / w.scale, high = tall * w.scale
        let x0 = max(0, Int(box.x * Double(W))), x1 = min(W, Int((box.x + box.width) * Double(W)))
        let y0 = max(0, Int(box.y * Double(H))), y1 = min(H, Int((box.y + box.height) * Double(H)))
        guard x1 - x0 > 4, y1 - y0 > 4 else { return nil }
        // The box and what is round it.
        let pad = Int(max(0.04 * high, 0.5 * Float(max(x1 - x0, y1 - y0))))
        let X = max(0, x0 - pad), Y = max(0, y0 - pad), cw = min(W, x1 + pad) - X, ch = min(H, y1 + pad) - Y, n = cw * ch
        func whole(_ k: Int) -> Int { (k / cw + Y) * W + k % cw + X }
        let a = (0..<n).map { w.mask[whole($0)] >= 0.5 ? Float(1) : 0 }, b = (0..<n).map { m.mask[whole($0)] >= 0.5 ? Float(1) : 0 }
        let isIn = (0..<n).map { k in (x0..<x1).contains(k % cw + X) && (y0..<y1).contains(k / cw + Y) }
        let A = (0..<n).map { w.normals[whole($0)] }, B = (0..<n).map { m.normals[whole($0)] }
        let shared = (0..<n).map { a[$0] * b[$0] }, spots = (0..<n).filter { isIn[$0] && shared[$0] > 0 }
        guard !spots.isEmpty else { return nil }
        let facing = spots.reduce(Float(0)) { $0 + Self.degrees(A[$1], B[$1]) } / Float(spots.count)
        var found: [Found] = []
        let least = 0.012 * tall, much = 0.03 * tall
        func place(_ k: [Int]) -> [Double] {
            let x = k.reduce(0) { $0 + $1 % cw } / max(k.count, 1) + X, y = k.reduce(0) { $0 + $1 / cw } / max(k.count, 1) + Y
            return [Double(x) / Double(W), Double(y) / Double(H)]
        }
        func add(_ kind: ClayFault.Kind, _ amount: Float, _ words: String, at: [Double], way: SIMD3<Float>, rank: Float, outlines: Bool = false) {
            found.append(Found(fault: ClayFault(kind: kind, amount: Double(amount), picture: i, words: words, at: at,
                                                way: [Double(way.x), Double(way.y), Double(way.z)]), rank: rank, outlines: outlines))
        }

        // Its outline: how far the clay's stands past the picture's, or short of it.
        var outline: Float = 0
        let edge = (0..<n).filter { k in
            let x = k % cw, y = k / cw
            guard isIn[k], a[k] > 0, x > 0, y > 0, x < cw - 1, y < ch - 1 else { return false }
            return a[k - 1] == 0 || a[k + 1] == 0 || a[k - cw] == 0 || a[k + cw] == 0
        }
        if edge.count > 12 {
            let soft = ClayReading.blurred(a, cw, ch, 2)
            for turn in [Float(1), -1] {
                let far = edge.map { inside[whole($0)] * turn }.sorted(by: >), worst = far.prefix(max(8, far.count / 4))
                let amount = worst.reduce(0, +) / Float(worst.count)
                guard amount * pixel > least else { continue }
                outline = max(outline, amount * pixel)
                let where_ = edge.filter { inside[whole($0)] * turn >= 0.6 * amount }
                var out = SIMD2<Float>.zero
                for k in where_ where k >= cw && k < n - cw { out -= SIMD2(soft[k + 1] - soft[k - 1], soft[k + cw] - soft[k - cw]) }
                let way = w.right * out.x - w.up * out.y, unit = ClayReading.unit3(way), side = Self.side(unit)
                let words = turn > 0 ? "its outline stands \(Self.length(amount * pixel)) too far out \(side)" : "its outline is \(Self.length(amount * pixel)) short \(side)"
                add(turn > 0 ? .out : .short, amount * pixel, words, at: place(where_), way: unit * turn,
                    rank: (amount * pixel > much ? 2000 : 600) + amount * pixel / tall * 100, outlines: true)
            }
        }
        guard spots.count > 60 else { return (facing, Float(spots.count), found, outline) }

        // Whether it is all there, only somewhere else.
        let middle = place(spots)
        if let (dx, dy, fit) = Self.elsewhere(A, a, B, b, cw, ch, spots, reach: Int(0.06 * high)), fit > 0.6 {
            let amount = SIMD2(Float(dx), Float(dy)), l = (amount.x * amount.x + amount.y * amount.y).squareRoot() * pixel
            if l > least {
                let way = ClayReading.unit3(w.right * amount.x - w.up * amount.y)
                add(.moved, l, "it sits \(Self.length(l)) \(Self.too(way))", at: middle, way: way, rank: 3000 + l / tall * 100)
            }
        }

        // How far it stands out of what is round it: the two surfaces'
        // slopes set against each other and added up.
        let safe = ClayReading.eroded(shared, cw, ch, by: 2), kept = (0..<n).filter { isIn[$0] && safe[$0] > 0 }
        guard kept.count > 60 else { return (facing, Float(spots.count), found, outline) }
        let hw = Self.height(A, safe, cw, ch), hm = Self.height(B, safe, cw, ch)
        var gap = (0..<n).map { safe[$0] > 0 ? hm[$0] - hw[$0] : 0 }
        let round = (0..<n).filter { !isIn[$0] && safe[$0] > 0 }, base = (round.count > 30 ? round : kept).map { gap[$0] }.sorted()
        let level = base[base.count / 2]
        for k in 0..<n where safe[k] > 0 { gap[k] -= level }
        for turn in [Float(1), -1] {
            let far = kept.map { gap[$0] * turn }.sorted(by: >), worst = far.prefix(max(20, far.count / 5))
            let amount = worst.reduce(0, +) / Float(worst.count)
            guard amount * pixel > least else { continue }
            let where_ = kept.filter { gap[$0] * turn >= 0.6 * amount }, l = amount * pixel
            let spot = place(where_), part = Self.part(spot, box)
            add(turn > 0 ? .out : .short, l, turn > 0 ? "\(part) stands about \(Self.length(l)) too far out" : "\(part) lies about \(Self.length(l)) too deep",
                at: spot, way: w.toward * turn, rank: (l > much ? 1900 : 550) + l / tall * 100)
        }

        // Its own form: the ridges and grooves in it, and how much of them is there.
        let fine = max(2, 0.012 * high), shareFine = ClayReading.blurred(safe, cw, ch, 1), shareBroad = ClayReading.blurred(safe, cw, ch, 2 * fine)
        func form(_ h: [Float]) -> [Float] {
            let masked = (0..<n).map { h[$0] * safe[$0] }
            let s = ClayReading.blurred(masked, cw, ch, 1), l = ClayReading.blurred(masked, cw, ch, 2 * fine)
            return (0..<n).map { safe[$0] > 0 ? s[$0] / max(shareFine[$0], 0.05) - l[$0] / max(shareBroad[$0], 0.05) : 0 }
        }
        let fw = form(hw), fm = form(hm)
        let power = kept.reduce(Float(0)) { $0 + fw[$1] * fw[$1] }, common = kept.reduce(Float(0)) { $0 + fw[$1] * fm[$1] }
        let relief = (power / Float(kept.count)).squareRoot() * pixel, there = common / max(power, 1e-9)
        if there < 0.65, relief > 0.003 * tall {
            let lost = (1 - max(there, 0)) * relief * 2.5
            add(.flat, lost, "it is flattened: only \(Int((max(there, 0) * 100).rounded()))% of its form is there", at: middle, way: -w.toward, rank: 1000 + lost / tall * 100)
        }
        if let f = Self.strongest(fw, fm, kept, cw) {
            let l = f.amount * pixel * 1.5
            if l > 0.006 * tall {
                let spot = place(f.spots), part = Self.where_(spot, box), run = f.run
                let words = switch f.kind {
                case .missingRidge: "a ridge\(run) \(part) is missing or too faint, by about \(Self.length(l))"
                case .missingGroove: "a groove\(run) \(part) is missing or too shallow, by about \(Self.length(l))"
                case .extraRidge: "a bump\(run) \(part) is not in the picture, about \(Self.length(l)) high"
                default: "a dent\(run) \(part) is not in the picture, about \(Self.length(l)) deep"
                }
                add(f.kind, l, words, at: spot, way: w.toward, rank: 500 + l / tall * 100)
            }
        }
        return (facing, Float(spots.count), found, outline)
    }

    /// Where the same shape is on the clay: how many pixels across and down,
    /// and how much better it agrees there than where it should be.
    private static func elsewhere(_ A: [SIMD3<Float>], _ a: [Float], _ B: [SIMD3<Float>], _ b: [Float], _ w: Int, _ h: Int,
                                  _ spots: [Int], reach: Int) -> (dx: Int, dy: Int, fit: Float)? {
        let fw = (0..<A.count).map { A[$0] * a[$0] }, fm = (0..<B.count).map { B[$0] * b[$0] }
        let some = stride(from: 0, to: spots.count, by: max(1, spots.count / 1200)).map { spots[$0] }
        func cost(_ dx: Int, _ dy: Int) -> Float {
            var s: Float = 0
            for k in some {
                let x = min(max(k % w + dx, 0), w - 1), y = min(max(k / w + dy, 0), h - 1), d = fw[k] - fm[y * w + x]
                s += sculptDot(d, d)
            }
            return s / Float(some.count)
        }
        let here = cost(0, 0)
        guard here > 1e-6, reach > 1 else { return nil }
        var best = (cost: here, dx: 0, dy: 0)
        for dy in stride(from: -reach, through: reach, by: 2) {
            for dx in stride(from: -reach, through: reach, by: 2) {
                let c = cost(dx, dy)
                if c < best.cost { best = (c, dx, dy) }
            }
        }
        for dy in best.dy - 1...best.dy + 1 {
            for dx in best.dx - 1...best.dx + 1 {
                let c = cost(dx, dy)
                if c < best.cost { best = (c, dx, dy) }
            }
        }
        return (best.dx, best.dy, 1 - best.cost / here)
    }

    /// The ridge or groove that differs most: one the picture has and the
    /// clay has not, or the other way about.
    private static func strongest(_ wanted: [Float], _ made: [Float], _ spots: [Int], _ w: Int)
        -> (kind: ClayFault.Kind, amount: Float, spots: [Int], run: String)? {
        guard let top = spots.max(by: { abs(wanted[$0] - made[$0]) < abs(wanted[$1] - made[$1]) }) else { return nil }
        let gap = wanted[top] - made[top], most = abs(gap)
        guard most > 0 else { return nil }
        // Everything joined to it that is half as far off, the same way.
        let allowed = Set(spots.filter { (wanted[$0] - made[$0]) * gap > 0.5 * gap * gap })
        var seen: Set<Int> = [top], queue = [top]
        while let k = queue.popLast() {
            for o in [k - 1, k + 1, k - w, k + w] where allowed.contains(o) && seen.insert(o).inserted { queue.append(o) }
        }
        let blob = Array(seen), has = blob.reduce(Float(0)) { $0 + wanted[$1] } / Float(blob.count)
        let isLost = has * gap > 0 && abs(has) > 0.4 * most
        let kind: ClayFault.Kind = isLost ? (gap > 0 ? .missingRidge : .missingGroove) : (gap > 0 ? .extraGroove : .extraRidge)
        // Long and thin, it runs some way.
        let n = Float(blob.count), mx = blob.reduce(Float(0)) { $0 + Float($1 % w) } / n, my = blob.reduce(Float(0)) { $0 + Float($1 / w) } / n
        var xx: Float = 0, yy: Float = 0, xy: Float = 0
        for k in blob {
            let x = Float(k % w) - mx, y = Float(k / w) - my
            (xx, yy, xy) = (xx + x * x, yy + y * y, xy + x * y)
        }
        let spread = ((xx - yy) * (xx - yy) + 4 * xy * xy).squareRoot(), long = (xx + yy + spread) / 2, thin = max((xx + yy - spread) / 2, 1e-3)
        var run = ""
        if long > 4 * thin, blob.count > 12 {
            let angle = abs(atan2(2 * xy, xx - yy) / 2) * 180 / .pi
            run = angle < 25 ? " running across" : angle > 65 ? " running up and down" : " running at a slant"
        }
        return (kind, most, blob, run)
    }

    /// The surface with these normals, in pixels toward the eye: the heights
    /// whose slopes come nearest to theirs, off the mask free to be anything.
    static func height(_ n: [SIMD3<Float>], _ on: [Float], _ w: Int, _ h: Int) -> [Float] {
        let gx = n.indices.map { -n[$0].x / max(n[$0].z, 0.25) }, gy = n.indices.map { n[$0].y / max(n[$0].z, 0.25) }
        // Coarse to fine, each level evened out in place.
        struct Grid { var w: Int, h: Int, on: [Float], right: [Float], down: [Float] }
        func link(_ g: [Float], _ step: Int) -> [Float] { g.indices.map { $0 + step < g.count && on[$0] > 0 && on[$0 + step] > 0 ? (g[$0] + g[$0 + step]) / 2 : 0 } }
        var levels = [Grid(w: w, h: h, on: on, right: link(gx, 1), down: link(gy, w))]
        while let g = levels.last, min(g.w, g.h) > 8 {
            let W = (g.w + 1) / 2, H = (g.h + 1) / 2
            var c = Grid(w: W, h: H, on: [Float](repeating: 0, count: W * H), right: [], down: [])
            (c.right, c.down) = (c.on, c.on)
            var nr = c.on, nd = c.on
            for y in 0..<g.h {
                for x in 0..<g.w where g.on[y * g.w + x] > 0 {
                    let k = y * g.w + x, q = y / 2 * W + x / 2
                    c.on[q] = 1
                    // Two fine steps to a coarse one.
                    if x + 1 < g.w, g.on[k + 1] > 0 { (c.right[q], nr[q]) = (c.right[q] + 2 * g.right[k], nr[q] + 1) }
                    if y + 1 < g.h, g.on[k + g.w] > 0 { (c.down[q], nd[q]) = (c.down[q] + 2 * g.down[k], nd[q] + 1) }
                }
            }
            for q in c.on.indices { (c.right[q], c.down[q]) = (c.right[q] / max(nr[q], 1), c.down[q] / max(nd[q], 1)) }
            levels.append(c)
        }
        var z: [Float] = []
        for (i, g) in levels.enumerated().reversed() {
            var f = [Float](repeating: 0, count: g.w * g.h)
            if i < levels.count - 1 {
                let c = levels[i + 1]
                for y in 0..<g.h { for x in 0..<g.w { f[y * g.w + x] = z[y / 2 * c.w + x / 2] + ((x & 1) == 0 ? -0.5 : 0.5) * g.right[y * g.w + x] + ((y & 1) == 0 ? -0.5 : 0.5) * g.down[y * g.w + x] } }
            }
            for _ in 0..<(i == 0 ? 60 : 80) {
                for odd in 0...1 {
                    for y in 0..<g.h {
                        for x in stride(from: (y + odd) & 1, to: g.w, by: 2) where g.on[y * g.w + x] > 0 {
                            let k = y * g.w + x
                            var s: Float = 0, c: Float = 0
                            if x + 1 < g.w, g.on[k + 1] > 0 { (s, c) = (s + f[k + 1] - g.right[k], c + 1) }
                            if x > 0, g.on[k - 1] > 0 { (s, c) = (s + f[k - 1] + g.right[k - 1], c + 1) }
                            if y + 1 < g.h, g.on[k + g.w] > 0 { (s, c) = (s + f[k + g.w] - g.down[k], c + 1) }
                            if y > 0, g.on[k - g.w] > 0 { (s, c) = (s + f[k - g.w] + g.down[k - g.w], c + 1) }
                            if c > 0 { f[k] += 1.6 * (s / c - f[k]) }
                        }
                    }
                }
            }
            z = f
        }
        return z
    }

    // MARK: Landmarks

    /// How far a point is from where the picture has it: by the shape round
    /// it when nobody says where it is on the clay.
    private func mark(_ mark: ClayMark) -> ClayScore.Mark? {
        guard wanted.indices.contains(mark.picture), made.indices.contains(mark.picture) else { return nil }
        let w = wanted[mark.picture], m = made[mark.picture], high = tall * w.scale
        if let on = mark.on, on.count == 2 {
            let dx = Float(on[0] - mark.x) * Float(w.width), dy = Float(on[1] - mark.y) * Float(w.height)
            return ClayScore.Mark(name: mark.name, off: Double((dx * dx + dy * dy).squareRoot() / high))
        }
        let r = max(6, Int(0.045 * high)), reach = Int(0.08 * high), cx = Int(mark.x * Double(w.width)), cy = Int(mark.y * Double(w.height))
        var spots: [(Int, Int)] = []
        for y in stride(from: cy - r, through: cy + r, by: 2) {
            for x in stride(from: cx - r, through: cx + r, by: 2) where (x - cx) * (x - cx) + (y - cy) * (y - cy) <= r * r {
                if x >= 0, y >= 0, x < w.width, y < w.height { spots.append((x, y)) }
            }
        }
        guard spots.count > 12 else { return nil }
        /// How alike the two are round there, each against its own average: 1 the same.
        func alike(_ dx: Int, _ dy: Int) -> Float {
            var a: [SIMD3<Float>] = [], b: [SIMD3<Float>] = [], sa = SIMD3<Float>.zero, sb = sa
            for (x, y) in spots {
                let X = min(max(x + dx, 0), m.width - 1), Y = min(max(y + dy, 0), m.height - 1), p = w.normals[y * w.width + x], q = m.normals[Y * m.width + X]
                a.append(p)
                b.append(q)
                (sa, sb) = (sa + p, sb + q)
            }
            (sa, sb) = (sa / Float(spots.count), sb / Float(spots.count))
            var ab: Float = 0, aa: Float = 1e-6, bb: Float = 1e-6
            for (p, q) in zip(a, b) { (ab, aa, bb) = (ab + sculptDot(p - sa, q - sb), aa + sculptDot(p - sa, p - sa), bb + sculptDot(q - sb, q - sb)) }
            // Round things look like themselves a little further along, so
            // which way they face on the whole counts too.
            return ab / (aa * bb).squareRoot() - 0.5 * sculptLength(sa - sb) - 0.004 * Float(dx * dx + dy * dy).squareRoot() / Float(max(reach, 1)) * 10
        }
        var best = (score: alike(0, 0), dx: 0, dy: 0)
        for step in [3, 1] {
            let (cx, cy) = step == 3 ? (0, 0) : (best.dx, best.dy), far = step == 3 ? reach : 3
            for dy in stride(from: cy - far, through: cy + far, by: step) {
                for dx in stride(from: cx - far, through: cx + far, by: step) {
                    let s = alike(dx, dy)
                    if s > best.score { best = (s, dx, dy) }
                }
            }
        }
        guard best.score > 0.5 else { return ClayScore.Mark(name: mark.name, off: nil) }
        return ClayScore.Mark(name: mark.name, off: Double(Float(best.dx * best.dx + best.dy * best.dy).squareRoot() / high))
    }

    // MARK: Words

    static func length(_ metres: Float) -> String {
        let mm = metres * 1000
        return mm < 10 ? String(format: "%.1f mm", mm) : mm < 1000 ? "\(Int(mm.rounded())) mm" : String(format: "%.2f m", metres)
    }

    /// Which way in the model is most of it: x right, y up, z to the front.
    private static func axis(_ v: SIMD3<Float>) -> (Int, Bool) {
        let a = (0..<3).max { abs(v[$0]) < abs(v[$1]) } ?? 0
        return (a, v[a] > 0)
    }

    static func too(_ v: SIMD3<Float>) -> String {
        switch axis(v) {
        case (0, true): "too far toward x above 0"
        case (0, false): "too far toward x below 0"
        case (1, true): "too high"
        case (1, false): "too low"
        case (_, true): "too far forward"
        default: "too far back"
        }
    }

    static func side(_ v: SIMD3<Float>) -> String {
        switch axis(v) {
        case (0, true): "on the side of x above 0"
        case (0, false): "on the side of x below 0"
        case (1, true): "at the top"
        case (1, false): "underneath"
        case (_, true): "at the front"
        default: "at the back"
        }
    }

    /// Where in its box a spot is, in the picture's own left and right.
    private static func spot(_ at: [Double], _ b: ClayArea.Box) -> (String, String) {
        let x = (at[0] - b.x) / b.width, y = (at[1] - b.y) / b.height
        return (y < 0.36 ? "upper" : y > 0.64 ? "lower" : "", x < 0.36 ? "left" : x > 0.64 ? "right" : "")
    }

    private static func part(_ at: [Double], _ b: ClayArea.Box) -> String {
        let (v, h) = spot(at, b)
        return v.isEmpty && h.isEmpty ? "its middle" : "its " + [v, h].filter { !$0.isEmpty }.joined(separator: " ") + " part"
    }

    private static func where_(_ at: [Double], _ b: ClayArea.Box) -> String {
        let (v, h) = spot(at, b)
        return v.isEmpty && h.isEmpty ? "in its middle" : "in its " + [v, h].filter { !$0.isEmpty }.joined(separator: " ") + " part"
    }
}
