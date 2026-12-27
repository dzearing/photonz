import Foundation

// MARK: - Brushes on a sculpt
//
// A stroke is a brush drawn along a path of points on the surface. It is
// laid down as dabs a fifth of the brush's radius apart (closer when the
// detail is fine), each moving the points inside the brush by how near the
// middle they are (the falloff), and after every dab the triangles under it
// are remade to the detail size (`SculptEditMesh.refine`), so a pull of any
// length keeps even triangles.
//
// How far a brush moves the surface does not depend on how many dabs make
// the stroke: each dab does its share of a whole pass. One pass of draw at
// strength 1 raises the middle of the path by about half the radius.
//
// Symmetry repeats the stroke mirrored across x = 0 (and y = 0, z = 0 when
// asked). Each point takes the brush nearest it, so a stroke along the
// middle is not done twice.

/// What a brush does.
public enum SculptBrush: String, CaseIterable, Codable, Sendable {
    /// Raises the surface along the path (inverted, cuts in).
    case draw
    /// Fills hollows and builds a smooth mass over them, like clay smeared
    /// on with a thumb: passes side by side join (inverted, scrapes).
    case clay
    /// Lays clay in thick layers with a flat top and steep sides, one more
    /// on each pass (inverted, digs the same).
    case clayLayers
    /// Lays thin square-edged strips, turned the way the stroke goes, that
    /// fill the hollows they cross (inverted, digs).
    case clayStrips
    /// Swells the surface outward along its own normals (inverted, shrinks).
    case inflate
    /// Evens out bumps.
    case smooth
    /// Levels the surface to its average plane.
    case flatten
    /// Planes the surface hard and shiny smooth, with an edge where the
    /// plane ends.
    case polish
    /// Shaves off what stands up, never raising anything (inverted, fills
    /// what lies low).
    case trim
    /// Draws the surface in toward the path, sharpening a line.
    case pinch
    /// Cuts a sharp groove (inverted, a sharp ridge).
    case crease
    /// Cuts a channel with steep sides, a flat floor and a small raised lip,
    /// like a crack (inverted, a flat rib).
    case groove
    /// Knocks out one flat chip after another along the path, each with a
    /// hard edge (inverted, raises them).
    case chisel
    /// Drags a row of teeth, cutting fine lines side by side (inverted,
    /// raises them).
    case rake
    /// Picks up everything inside the brush at the path's first point, both
    /// sides of a thin part, and carries it along.
    case grab
    /// Grab, but only the surface joined to the first point, by how far it
    /// is along the surface: one lip and not the other.
    case grabConnected
    /// Pulls the surface out along the path, a horn or a limb, adding
    /// triangles as it stretches.
    case snakeHook
    /// Covers the area with a texture (`SculptTextureKind`, laid by
    /// `SculptHide`): scales, bark, cloth and more.
    case texturing
    /// Four of the textures by the names they had as brushes of their own.
    case scales
    case pebbles
    case wrinkles
    case grain
    /// Grows one tapered horn along the path, out of the skin
    /// (`SculptGrowth.swift`).
    case horn
    /// Grows a row of spikes along the path: teeth, claws, spines.
    case spikes
    /// Lids laid over a ball: the line is the opening's edge
    /// (`SculptOpening.swift`).
    case opening
    /// Covers the surface so no other brush moves it (inverted, uncovers).
    case mask
    /// Paints a region, which can be shown alone, hidden or masked
    /// (`SculptRegions.swift`; inverted, takes it out of any).
    case region

    /// Brushes whose path is a pull through space after its first point,
    /// not a line on the surface.
    public var drags: Bool { carries || self == .snakeHook || self == .horn }

    /// Brushes that pick the surface up once and carry the same points along.
    public var carries: Bool { self == .grab || self == .grabConnected }

    /// Brushes that mark the surface and move none of it.
    public var marks: Bool { self == .mask || self == .region }

    /// How its pull fades when a stroke does not say.
    public var standardFalloff: SculptFalloff {
        switch self {
        case .clayLayers, .clayStrips, .chisel, .polish, .trim, .rake, .groove, .mask, .region: .flat
        // Fading over its outer half, so an area of skin ends softly.
        case .texturing, .scales, .pebbles, .wrinkles, .grain: .smooth
        case .draw, .clay, .inflate, .smooth, .flatten, .pinch, .crease, .grab, .grabConnected, .snakeHook, .horn, .spikes, .opening: .smooth
        }
    }

    /// How many of its triangles stand side by side across its radius: the
    /// brushes that leave a hard edge or a fine line need more of them.
    public var fineness: Double {
        switch self {
        case .rake: 16
        case .clayLayers, .clayStrips: 14
        case .groove, .chisel, .crease: 12
        case .draw, .clay, .inflate, .smooth, .flatten, .polish, .trim, .pinch, .grab, .grabConnected, .snakeHook, .mask, .horn, .spikes, .opening: 8
        // Its edge has no soft side to hide the triangles' own.
        case .region: 24
        // A texture is as fine as what it is made of, whatever the brush.
        case .texturing, .scales, .pebbles, .wrinkles, .grain: 8
        }
    }
}

/// How a brush's pull fades from its middle to its edge.
public enum SculptFalloff: String, CaseIterable, Codable, Sendable {
    /// A soft round fade.
    case smooth
    /// Strong in the middle, fading quickly.
    case sharp
    /// Even across most of the brush, fading only at its rim.
    case flat

    public var title: String { rawValue.capitalized }

    /// The share of the pull at `t` of the radius out from the middle.
    func weight(_ t: Float) -> Float {
        guard t < 1 else { return 0 }
        let u = max(0, t)
        switch self {
        case .smooth: return 1 - u * u * (3 - 2 * u)
        case .sharp: return (1 - u) * (1 - u) * (1 - u)
        case .flat:
            guard u > 0.7 else { return 1 }
            let v = (u - 0.7) / 0.3
            return 1 - v * v * (3 - 2 * v)
        }
    }
}

/// What a stroke is repeated across.
public struct SculptSymmetry: OptionSet, Hashable, Codable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    /// Across the sculpt's middle, left to right.
    public static let x = SculptSymmetry(rawValue: 1)
    /// Across y = 0 and z = 0.
    public static let y = SculptSymmetry(rawValue: 2)
    public static let z = SculptSymmetry(rawValue: 4)
    /// Nobody said: as the sculpt it is laid on has it.
    public static let ofTheSculpt = SculptSymmetry(rawValue: 8)
}

/// What the brushes that lay skin and grow pieces are told besides.
public struct SculptShape: Hashable, Codable, Sendable {
    /// Texturing: which one; nil scales.
    public var kind: SculptTextureKind?
    /// How long one scale, pebble, fold or brick is, metres.
    public var size: Double?
    /// How long a spike is, metres.
    public var length: Double?
    /// How big they are along the stroke, each a share of `size` or
    /// `length`, evenly spaced from its start to its end.
    public var along: [Double]?
    /// How far apart spikes stand, metres.
    public var spacing: Double?
    /// Which way spikes point.
    public var lean: Vec3?
    /// 0 round to 1 a blade.
    public var flat: Double?
    /// 0 a straight taper to 1 full: narrow at the skin and swelling over it.
    public var swell: Double?
    /// Growth rings round a horn or spike.
    public var ridges: Int?
    /// Lines cut along the length of a horn or spike, deep at its root.
    public var flutes: Int?
    /// Horns and spikes: how far the skin climbs round the root, 0 planted
    /// on it to 1 a deep collar.
    public var root: Double?
    /// How far it climbs when nobody says.
    static let root = 0.6
    /// Scales and pebbles: how many times wider than long, for a belly's
    /// plates or the tall beads under an eye.
    public var wide: Double?
    /// Pebbles: 0 round plates to 1 studs drawn to a point along the stroke,
    /// or the way they `lean`.
    public var point: Double?
    /// How unlike each other they are, 0 to 1.
    public var vary: Double?
    /// Another arrangement of the same.
    public var seed: Int?
    /// Skin laid over the skin already there, and not round it: fine folds
    /// and pores across finished plates.
    public var over: Bool?
    /// An opening: the ball its lids are laid on.
    public var ball: SculptBall?
    /// The picture the brush presses through (`SculptTexture.swift`), and
    /// how wide one of it is laid, a share of the ring's width.
    public var texture: SculptTexture?
    public var textureSize: Double?
    /// Where an agent says the picture is, a layer's id or a file, until it is
    /// read (`AgentModelerCall.readTextures`).
    public var textureFrom: String?
    /// The region the region brush paints; nil a new one.
    public var region: Int?

    public init(size: Double? = nil, length: Double? = nil, along: [Double]? = nil, spacing: Double? = nil, lean: Vec3? = nil,
                flat: Double? = nil, ridges: Int? = nil, flutes: Int? = nil, root: Double? = nil, vary: Double? = nil, seed: Int? = nil, over: Bool? = nil) {
        self.size = size
        self.length = length
        self.along = along
        self.spacing = spacing
        self.lean = lean
        self.flat = flat
        self.ridges = ridges
        self.flutes = flutes
        self.root = root
        self.vary = vary
        self.seed = seed
        self.over = over
    }

    /// The share `t` of the way along the stroke.
    func scale(at t: Double) -> Double {
        guard let along, let first = along.first else { return 1 }
        guard along.count > 1 else { return first }
        let at = max(0, min(1, t)) * Double(along.count - 1), i = min(Int(at), along.count - 2)
        return along[i] + (along[i + 1] - along[i]) * (at - Double(i))
    }
}

/// One brush stroke.
public struct SculptStroke: Hashable, Sendable {
    public var brush: SculptBrush
    /// Where the brush goes, metres. For draw-like brushes, points on (or
    /// near) the surface; for grab and snake hook, the first point picks
    /// the surface and the rest are where it is pulled to.
    public var path: [Vec3]
    /// The brush's radius, metres.
    public var radius: Double
    /// 0 to 1.
    public var strength: Double
    public var invert: Bool
    public var falloff: SculptFalloff
    public var symmetry: SculptSymmetry
    /// The sculpt's middle, which `.x` is across; nil x = 0.
    public var middle: SculptMiddle?
    /// A pen's pressure at each path point, 0 to 1, scaling the strength.
    public var pressure: [Double]?
    /// The triangle size the stroke remakes the surface to, metres; nil
    /// picks the sculpt's detail or a quarter of the radius, whichever is
    /// finer.
    public var detail: Double?
    /// The same brush lifted and set down again along each of these too, as
    /// part of the one stroke: rows beside each other cover one area of skin.
    public var more: [[Vec3]] = []
    /// Looking this way, the path is where it is seen: each point is put on
    /// the first surface met. Nil: the path is on the surface already.
    public var through: Vec3?
    /// For the brushes that lay skin and grow pieces.
    public var shape = SculptShape()
    /// A grab that takes all there is between its two sides as one mass, for
    /// a sculpt seen straight from the side.
    public var isThrough = false

    public init(brush: SculptBrush, path: [Vec3], radius: Double, strength: Double = 0.5, invert: Bool = false,
                falloff: SculptFalloff? = nil, symmetry: SculptSymmetry = .x, pressure: [Double]? = nil, detail: Double? = nil) {
        self.brush = brush
        self.path = path
        self.radius = radius
        self.strength = strength
        self.invert = invert
        self.falloff = falloff ?? brush.standardFalloff
        self.symmetry = symmetry
        self.pressure = pressure
        self.detail = detail
    }
}

extension SculptMesh {

    /// The mesh with `stroke` laid on it. `detail` is the sculpt's own
    /// triangle size, used when the stroke names none.
    public func stroked(_ stroke: SculptStroke, detail sculptDetail: Double? = nil) throws -> SculptMesh {
        try stroked([stroke], detail: sculptDetail) { _, error in error }
    }

    /// The mesh with every one of `strokes` laid on it in turn. The mesh is
    /// opened once: on a big sculpt opening and packing it costs far more
    /// than a stroke does. A refusal is handed to `said` with the stroke's
    /// number, to be thrown.
    public func stroked(_ strokes: [SculptStroke], detail sculptDetail: Double? = nil,
                        said: (Int, SculptError) -> Error) throws -> SculptMesh {
        guard !triangles.isEmpty else { throw said(0, SculptError("the sculpt has no surface to stroke")) }
        var edit = SculptEditMesh(self)
        for (i, stroke) in strokes.enumerated() {
            if let from = stroke.shape.textureFrom { throw said(i, SculptError("the picture \(from) was not read")) }
            do {
                try edit.lay(stroke, detail: sculptDetail, last: i == strokes.count - 1)
            } catch let error as SculptError {
                throw said(i, error)
            }
        }
        let out = edit.mesh
        guard out.quality.closed else {
            throw said(strokes.count - 1, SculptError("the stroke tore the surface; try a smaller radius or a shorter pull"))
        }
        return out
    }
}

extension SculptStroke {
    /// The triangle size it works at on a sculpt of `detail`.
    func target(detail: Double?) -> Double {
        if let own = self.detail { return own }
        if let texturing {
            let least = shape.along?.min() ?? 1
            if isRow { return min(detail ?? .infinity, (path.count == 1 ? radius * 2 : min(skinSize * max(least, 0.05), radius * 2)) / SculptHide.rowFineness) }
            return min(detail ?? .infinity, skinSize * max(least, 0.05) / texturing.weave().fineness)
        }
        if brush.grows { return min(detail ?? .infinity, radius / 5) }
        return min(detail ?? .infinity, radius / (brush == .region ? brush.fineness : brush.fineness / 2), textureTarget ?? .infinity)
    }

    /// Every path the brush is laid along. Skin fills the area between one
    /// path and the next, however far apart they are drawn.
    var rows: [[Vec3]] {
        let given = [path] + more
        guard brush.isSkin, more.count > 0 else { return given }
        func even(_ p: [Vec3], _ n: Int) -> [Vec3] {
            guard p.count > 1 else { return [Vec3](repeating: p.first ?? .zero, count: n) }
            var far = [0.0]
            for i in 1..<p.count { far.append(far[i - 1] + (p[i] - p[i - 1]).length) }
            let all = max(far[p.count - 1], 1e-9)
            var i = 0
            return (0..<n).map { k in
                let at = all * Double(k) / Double(n - 1)
                while i < p.count - 2, far[i + 1] < at { i += 1 }
                return p[i] + (p[i + 1] - p[i]) * min(1, (at - far[i]) / max(far[i + 1] - far[i], 1e-9))
            }
        }
        let rows = given.filter { !$0.isEmpty }.map { even(Self.curved($0).path, 24) }
        var out: [[Vec3]] = []
        for (a, b) in zip(rows, rows.dropFirst()) {
            let apart = zip(a, b).map { flat($0 - $1) }.max() ?? 0
            let n = min(40, max(1, Int((apart / (radius * 0.95)).rounded(.up))))
            for k in 0..<n { out.append(zip(a, b).map { $0 + ($1 - $0) * (Double(k) / Double(n)) }) }
        }
        return out + [rows[rows.count - 1]]
    }

    /// The path as one flowing line through its points, `each` steps to a
    /// span: a curve drawn with a handful of points is a curve and not a
    /// polygon. A sharp turn stays a corner. `at` says how far along the
    /// points given each new one lies.
    static func curved(_ p: [Vec3], each: Int = 8) -> (path: [Vec3], at: [Double]) {
        guard p.count > 2 else { return (p, p.indices.map(Double.init)) }
        func isCorner(_ i: Int) -> Bool {
            let a = p[i] - p[i - 1], b = p[i + 1] - p[i], l = a.length * b.length
            return l < 1e-18 || a.dot(b) / l < 0.2
        }
        // The way it goes at each point: from the one before to the one
        // after, the nearer weighing more, so a long span beside a short one
        // does not bulge.
        func way(_ i: Int, out: Bool) -> Vec3 {
            if i == 0 || i == p.count - 1 || isCorner(i) { return .zero }
            let a = p[i] - p[i - 1], b = p[i + 1] - p[i], la = a.length, lb = b.length
            let t = (a * (lb / la) + b * (la / lb)) * (1 / (la + lb))
            return t * (out ? lb : la)
        }
        var path = [p[0]], at = [0.0]
        for i in 0..<(p.count - 1) {
            let a = p[i], b = p[i + 1]
            var u = way(i, out: true), v = way(i + 1, out: false)
            // An end that has no way of its own bends toward the other's.
            if u.length == 0 { u = (b - a) * 1.5 - v * 0.5 }
            if v.length == 0 { v = (b - a) * 1.5 - u * 0.5 }
            for k in 1...each {
                let t = Double(k) / Double(each), t2 = t * t, t3 = t2 * t
                path.append(k == each ? b : a * (2 * t3 - 3 * t2 + 1) + u * (t3 - 2 * t2 + t) + b * (3 * t2 - 2 * t3) + v * (t3 - t2))
                at.append(Double(i) + t)
            }
        }
        return (path, at)
    }

    /// How far apart two points are as they are seen.
    private func flat(_ d: Vec3) -> Double {
        guard let through, through.length > 0 else { return d.length }
        let w = through.normalized
        return (d - w * d.dot(w)).length
    }

    /// Pebbles under a brush about as wide as one of them: a single row of
    /// plates, or with one touch one round plate, and not an area. A plate
    /// told to be wider than long stands that much taller across the row.
    var isRow: Bool {
        guard texturing == .pebbles, more.isEmpty else { return false }
        return path.count == 1 || radius * 2 <= skinSize * (shape.along?.min() ?? 1) * 1.6 * max(1, shape.wide ?? 1)
    }

    /// How long one scale is.
    var skinSize: Double { shape.size ?? (texturing ?? .scales).size(radius: radius) }
}

extension SculptEditMesh {

    /// Lays one whole stroke. `last` reads the whole sculpt for thin
    /// triangles after it; before others only what it came near is read.
    mutating func lay(_ stroke: SculptStroke, detail sculptDetail: Double?, last: Bool) throws {
        guard !stroke.path.isEmpty else { throw SculptError("a stroke needs a path of at least one point") }
        guard stroke.radius > 0, stroke.radius.isFinite else { throw SculptError("a brush's radius is above 0") }
        guard (0...1).contains(stroke.strength) else { throw SculptError("strength is 0 to 1") }
        if stroke.brush.drags, stroke.path.count < 2 {
            throw SculptError("\(stroke.brush.rawValue) needs two points or more: where it picks up the surface and where it pulls it to")
        }
        if stroke.shape.texture != nil, !SculptTexture.fits(stroke.brush) { throw SculptError("\(stroke.brush.rawValue) has a shape of its own and takes no texture; draw, inflate or clayLayers do") }
        if stroke.brush == .opening {
            guard let ball = stroke.shape.ball, ball.radius > 0 else { throw SculptError("an opening needs its \"ball\", [x, y, z, radius]: the eye its lids are laid on") }
            guard stroke.path.count > 2 else { throw SculptError("an opening's path goes round its edge: three points or more") }
        }
        let target = Float(stroke.target(detail: sculptDetail))
        guard target > 0, target.isFinite else { throw SculptError("detail is above 0") }
        ceiling = max(Float(sculptDetail ?? 0), target) * 1.5
        startStroke()
        let began = positions.count
        var brush = SculptBrushRun(stroke: stroke, target: target)
        if stroke.brush == .region, !stroke.invert, stroke.shape.region == nil {
            guard let next = nextRegion else { throw SculptError("a sculpt takes 255 regions") }
            brush.stroke.shape.region = next
        }
        for (k, given) in stroke.rows.enumerated() where !given.isEmpty {
            brush.stroke.path = try seen(given, stroke)
            if !stroke.brush.drags {
                let (path, at) = SculptStroke.curved(brush.stroke.path)
                brush.stroke.path = path
                if let p = stroke.pressure, !p.isEmpty {
                    // An area's paths are drawn anew with points of their own,
                    // its pressures spread evenly along them as its sizes are.
                    let spread = stroke.more.isEmpty ? 1 : Double(p.count - 1) / Double(max(given.count - 1, 1))
                    brush.stroke.pressure = at.map { t in
                        let t = t * spread, i = min(Int(t), p.count - 1), j = min(i + 1, p.count - 1)
                        return p[i] + (p[j] - p[i]) * (t - t.rounded(.down))
                    }
                }
            }
            let first = brush.stroke.path[0]
            let start = SIMD3(Float(first.x), Float(first.y), Float(first.z))
            guard let seed = nearest(to: start) else { throw SculptError("the sculpt has no surface to stroke") }
            let gap = sculptLength(positions[seed] - start)
            // An agent's points are read off its own plan, a little in or out
            // of the surface: they are taken to the surface nearest them.
            let reach = max(Float(stroke.radius), target * 3, span * 0.03)
            guard gap <= reach else {
                throw SculptError(String(format: "the stroke\(k > 0 ? "'s path \(k + 1)" : "") starts %.3f m from the sculpt's surface; start its path on the surface (the answer's bounds say where it is), or say \"through\", the way you look at it", gap))
            }
            brush.setFrames(self, at: start, reach: reach)
            if stroke.brush.carries {
                brush.grab(&self)
            } else {
                brush.dabs(&self)
            }
        }
        brush.finish(&self)
        if stroke.brush.drags, !stroke.brush.grows, !brush.isTrue { settle(newerThan: began, tip: brush.tip) }
        minds = !stroke.brush.marks
        defer { minds = true }
        mendTouched(detail: brush.fineness, everywhere: last)
        if brush.isTrue { brush.trueUp(&self, touchedAlive) }
        guard isSoundWhereTouched else { throw SculptError("the stroke tore the surface; try a smaller radius or a shorter pull") }
    }

    /// How far it is across the whole sculpt.
    private var span: Float {
        guard var lo = positions.first else { return 0 }
        var hi = lo
        for p in positions {
            lo = pointwiseMin(lo, p)
            hi = pointwiseMax(hi, p)
        }
        return sculptLength(hi - lo)
    }

    /// The path put on the surface as it is seen looking `through`. A brush
    /// that drags is put down there and carried as given.
    private func seen(_ path: [Vec3], _ stroke: SculptStroke) throws -> [Vec3] {
        guard let through = stroke.through else { return path }
        guard through.length > 0 else { throw SculptError("through is a direction, such as [0, 0, -1] from the front") }
        let span = span, way = through.normalized, far = Double(span) * 4 + 1
        func land(_ p: Vec3) -> Vec3? {
            let ray = ModelerRay(origin: p - way * far, direction: way)
            if let hit = SculptRayCast.first(ray, triangles: triangles, positions: positions, dead: unseen) { return ray.point(at: Double(hit.t)) }
            // Just past its outline: the outline there.
            let from = SIMD3(Float(p.x), Float(p.y), Float(p.z)), w = SIMD3(Float(way.x), Float(way.y), Float(way.z))
            var best = max(Float(stroke.radius) * 1.5, span * 0.04), at: Int?
            for i in positions.indices where !deadPoint[i] {
                let d = positions[i] - from, off = sculptLength(d - w * sculptDot(d, w))
                if off < best { (best, at) = (off, i) }
            }
            return at.map { Vec3(Double(positions[$0].x), Double(positions[$0].y), Double(positions[$0].z)) }
        }
        func missed(_ i: Int) -> SculptError {
            SculptError(String(format: "point \(i) of the path, (%.3f, %.3f, %.3f), misses the sculpt looking that way", path[i].x, path[i].y, path[i].z))
        }
        guard let first = land(path[0]) else { throw missed(0) }
        if stroke.brush.drags { return [first] + path.dropFirst().map { $0 + (first - path[0]) } }
        return try [first] + path.indices.dropFirst().map { i in
            guard let p = land(path[i]) else { throw missed(i) }
            return p
        }
    }
}

/// One stroke being laid down.
struct SculptBrushRun {
    var stroke: SculptStroke
    let target: Float
    /// The skin laid so far, for the brushes that lay it.
    var hide: SculptHide?
    /// How many spikes the stroke has grown, how far it has gone since the
    /// last, and the pieces of a horn still being drawn.
    var grown = 0
    private var sinceSpike = Float.infinity
    var horns: [SculptEditMesh.Piece] = []
    /// Where the skin is still to climb round what was grown.
    var roots: [SculptRoot] = []
    /// An opening's edge as far as it is drawn; it is cut when the stroke
    /// ends.
    private var edge: [SIMD3<Float>] = []
    /// What a hand has drawn of a horn.
    private var drawn: [SIMD3<Float>] = []
    /// Points a fine line made or found on coarse clay, and how much of the
    /// easing out of its old folds each has still to come (`softenFirst`).
    var unsoftened: [Int: Float] = [:], coarseWidth: Float = 0
    var frames: [Frame] = []
    /// What grab picked up: each point, whose frame it follows, its share.
    var carried: [(Int, Int, Float)] = []
    /// The middles a pull's sides meet at, and how much less each point in
    /// `carried` goes across each (`SculptMeeting`); empty without any.
    /// Where each point a grab holds lay when it was picked up, and how many
    /// points there were when that was last seen to.
    private var lays: [Int: SIMD3<Float>] = [:]
    private var known = 0
    /// How long an edge under it was then.
    private var grain: Float = 0
    private var meetings: [SculptMeeting] = []
    private var lags: [SIMD3<Float>] = []
    /// How far it has been carried, and the points whose share does not
    /// follow from how far they lay from the brush's middle (Grab Connected,
    /// where the way there by the surface is a long one).
    var carriedBy = SIMD3<Float>.zero
    /// How far the hand has gone, the middle or not.
    private var pulledBy = SIMD3<Float>.zero
    /// How far a grab has gone since its triangles were last remade.
    private var unmade: Float = 0
    var byTheSurface: Set<Int> = []
    /// The surface a grab took hold of (`SculptGrabTrue.swift`).
    private var old: SculptOldSurface?
    /// How fine its triangles are now: finer the further it goes, since its
    /// rim turns the tighter.
    private var fine: Float = .infinity
    /// Every point stands where the old surface and the hand put it, with
    /// nothing left to even out.
    var isTrue: Bool { old != nil }
    /// How fine it left its triangles.
    var fineness: Float { isTrue ? min(fine, target) : target }
    /// The points a pull moved last: its tip.
    var tip: [Int] = []
    private var steps = 0
    /// How much narrower a pull has become than it began.
    var narrowed: Float = 1

    struct Frame {
        /// Carries the stroke as drawn to this frame's side of the sculpt.
        var across: SculptSide
        var seed: Int
        var center: SIMD3<Float>
        /// Which way the surface faces under a brush with a shape of its own
        /// (`SculptBrushMarks.swift`), and which way the stroke goes there.
        var facing = SIMD3<Float>.zero
        var heading = SIMD3<Float>.zero
        /// Which way up a picture pressed through it lies, which way is
        /// across it, how far it has rolled and where from.
        var way = SIMD3<Float>.zero
        var side = SIMD3<Float>.zero
        var gone: Float = 0
        var wasAt: SIMD3<Float>?
    }

    /// The picture is pressed once, whole, and not rolled out.
    var stampsAlone = false

    init(stroke: SculptStroke, target: Float) {
        self.stroke = stroke
        self.target = target
        if stroke.brush.isSkin {
            hide = SculptHide(stroke)
            hide?.sizeForGrain = Float(stroke.skinSize)
        }
    }

    var radius: Float { Float(stroke.radius) }

    /// What a grab right through takes hold of the clay round.
    var through: SculptThrough? {
        stroke.isThrough && stroke.brush == .grab && frames.count == 2 ? SculptThrough(from: frames[0].center, to: frames[1].center) : nil
    }

    /// The brush and each of its mirrors, on the surface at `start`; a mirror
    /// further than `reach` from the surface is left out.
    mutating func setFrames(_ edit: SculptEditMesh, at start: SIMD3<Float>, reach: Float) {
        frames = SculptSide.all(stroke.symmetry, middle: stroke.middle).compactMap { side in
            let at = side.point(start)
            guard let s = edit.nearest(to: at), sculptLength(edit.positions[s] - at) <= reach else { return nil }
            return Frame(across: side, seed: s, center: edit.positions[s])
        }
        if stroke.brush.drags, !stroke.brush.grows { pairFrames() }
    }

    /// The two sides of a pull are carried alike: the far brushes are put
    /// down exactly across from the hand's own where the surface is there,
    /// and one put down on the very middle is taken to be just on one side
    /// of it.
    private mutating func pairFrames() {
        guard frames.count > 1 else { return }
        var own = frames[0].center
        for m in SculptMiddle.all(stroke.symmetry, middle: stroke.middle) {
            let one = SculptMeeting(m, center: own, least: 0)
            if one.far < radius * 0.01 { own += one.way * (radius * 0.01 - one.far) }
        }
        for f in frames.indices {
            let at = frames[f].across.point(own)
            if sculptLength(at - frames[f].center) < max(target * 2, radius * 0.1) { frames[f].center = at }
        }
    }

    /// Where the path is at each dab, and the pressure there.
    func samples(spacing: Float) -> [(SIMD3<Float>, Float)] {
        let pts = stroke.path.map { SIMD3(Float($0.x), Float($0.y), Float($0.z)) }
        func pressure(_ i: Int, _ f: Float) -> Float {
            guard let p = stroke.pressure, !p.isEmpty else { return 1 }
            let a = Float(p[min(i, p.count - 1)]), b = Float(p[min(i + 1, p.count - 1)])
            return max(0, min(1, a + (b - a) * f))
        }
        // Evenly along the whole path, however many points draw it: a dab at
        // least for each point would press a finely drawn path in deeper.
        var ends: [Float] = [0]
        for i in 0..<(pts.count - 1) { ends.append(ends[i] + sculptLength(pts[i + 1] - pts[i])) }
        let total = ends[pts.count - 1]
        var out: [(SIMD3<Float>, Float)] = [(pts[0], pressure(0, 0))]
        guard total > 0 else { return out }
        let n = max(1, Int((total / spacing).rounded(.up)))
        var i = 0
        for k in 1...n {
            let far = total * Float(k) / Float(n)
            while i < pts.count - 2, ends[i + 1] < far { i += 1 }
            let run = ends[i + 1] - ends[i]
            let f = run > 0 ? min(1, (far - ends[i]) / run) : 1
            out.append((k == n ? pts[pts.count - 1] : pts[i] + (pts[i + 1] - pts[i]) * f, pressure(i, f)))
        }
        return out
    }

    // MARK: Dabs along the surface (and the snake hook's pull)

    /// How far apart the dabs are: a fifth of the brush apart; a pull steps
    /// a tenth of the radius, so an edge in the fading band stretches by at
    /// most about a third a step (the fade runs over half the radius) and a
    /// split keeps up at any detail.
    /// A grab fades over the whole radius, so it can step twice as far, and a
    /// chisel knocks out its chips side by side.
    var spacing: Float {
        switch stroke.brush {
        case .snakeHook: radius * 0.1
        case .chisel: radius * 1.15
        case .texturing, .scales, .pebbles, .wrinkles, .grain: radius * 0.4
        case .horn: radius * 0.35
        case .spikes: gap / 4
        default: radius * 0.2
        }
    }

    /// How far apart spikes stand.
    private var gap: Float { Float(stroke.shape.spacing ?? stroke.radius * 2.3) }

    mutating func dabs(_ edit: inout SculptEditMesh) {
        if stroke.brush == .horn {
            horn(&edit, stroke.path.map { SIMD3(Float($0.x), Float($0.y), Float($0.z)) })
            horns = []
            return
        }
        if stroke.brush == .opening {
            edge = stroke.path.map { SIMD3(Float($0.x), Float($0.y), Float($0.z)) }
            return
        }
        let points = samples(spacing: spacing)
        sinceSpike = .infinity
        hide?.waits = true
        // Each dab does its share of a pass: a one-point stroke is one
        // whole dab.
        let share = points.count == 1 ? 1 : spacing / radius
        var previous = points[0].0
        for (k, (at, pressure)) in points.enumerated() {
            let move = at - previous
            previous = at
            if stroke.brush == .snakeHook {
                guard k > 0 else { continue }
                pull(&edit, by: move)
                continue
            }
            dab(&edit, at: at, ahead: k + 1 < points.count ? points[k + 1].0 - at : move, pressure: pressure, share: share,
                t: points.count > 1 ? Float(k) / Float(points.count - 1) : 0)
        }
    }

    /// One dab at `at`, the stroke going `ahead` from there, doing `share`
    /// of a whole pass.
    mutating func dab(_ edit: inout SculptEditMesh, at: SIMD3<Float>, ahead: SIMD3<Float>, pressure: Float, share: Float, t: Float = 0,
                      between: ((inout SculptEditMesh) -> Void)? = nil) {
        guard stroke.brush != .opening else {
            edge.append(at)
            return
        }
        let sign: Float = stroke.invert ? -1 : 1
        // Find each frame's centre on the surface as it now is.
        for f in frames.indices {
            let q = frames[f].across.point(at)
            var s = edit.walk(from: frames[f].seed, toward: q)
            // A path that crosses a gap, as over an open mouth: the walk can
            // only stop at the near edge, so it is put down on the far side.
            let off = sculptLength(edit.positions[s] - q)
            if stroke.brush != .snakeHook, off > radius * 1.5, let far = edit.nearest(to: q), sculptLength(edit.positions[far] - q) < off * 0.5 { s = far }
            // Over skin the walk stops at the first scale's lip: what lies
            // near is looked through.
            if let hide, !hide.waits {
                let found = edit.within(radius * 1.6, of: edit.positions[s], from: s).min { sculptLength(edit.positions[$0] - q) < sculptLength(edit.positions[$1] - q) }
                if let found { s = found }
            }
            frames[f].seed = s
            // Straight down onto the surface as it lay under the last dab:
            // down the normal of the one point it meets, a second pass along
            // a groove would slide to one of its walls.
            let n = frames[f].facing == .zero ? edit.normal(at: s) : frames[f].facing
            frames[f].center = q - n * sculptDot(q - edit.positions[s], n)
        }
        if stroke.brush == .spikes {
            sinceSpike += share * radius
            // The gap shrinks with the spikes.
            let next = gap * max(0.15, Float(stroke.shape.scale(at: Double(t))))
            guard sinceSpike >= next * 0.98 else { return }
            sinceSpike = sinceSpike.isFinite ? sinceSpike - next : 0
            spike(&edit, t: t, ahead: ahead)
            return
        }
        if var skin = hide {
            // Taken out while it works, never copied.
            hide = nil
            defer { hide = skin }
            let way = sculptLength(ahead) > 0 ? ahead / sculptLength(ahead) : SIMD3<Float>.zero
            let big = Float(stroke.shape.scale(at: Double(t)))
            let fine = stroke.detail == nil ? target * max(1, big / Float(max(stroke.shape.along?.min() ?? 1, 0.05))) : target
            skin.dab(&edit, frames.map { ($0.center, $0.seed, $0.across.way(way)) }, radius: radius, falloff: stroke.falloff,
                      size: Float(stroke.skinSize) * big, pressure: pressure, target: fine, between: between)
            for f in frames.indices where edit.deadPoint[frames[f].seed] { frames[f].seed = edit.nearest(to: frames[f].center) ?? frames[f].seed }
            return
        }
        roll(edit, to: at, ahead: ahead, alone: share == 1 && ahead == .zero)
        let w0 = Float(stroke.strength) * pressure
        if stroke.brush == .mask {
            cover(&edit, w0)
            return
        }
        if stroke.brush == .region {
            part(&edit)
            return
        }
        if stroke.shape.texture != nil { refineFirst(&edit) }
        if stroke.brush == .crease || stroke.brush == .pinch { softenFirst(&edit) }
        var owned = regions(edit)
        guard !owned.isEmpty else { return }
        // Which way the stroke is going here: pinch and crease pull
        // across it, toward its line, never along it (that bunches
        // points into slivers at each dab).
        let travel = sculptLength(ahead) > 0 ? ahead / sculptLength(ahead) : SIMD3<Float>.zero
        // Each frame's average plane under the brush.
        var planes: [(c: SIMD3<Float>, n: SIMD3<Float>)] = frames.map { _ in (.zero, .zero) }
        var totals = [Float](repeating: 0, count: frames.count)
        let all = owned
        let normals = edit.reading { r in sculptMap(all.count) { r.normal(at: all[$0].0) } }
        for (i, (p, f, w)) in owned.enumerated() {
            planes[f].c += edit.positions[p] * w
            planes[f].n += normals[i] * w
            totals[f] += w
        }
        for f in planes.indices where totals[f] > 0 {
            planes[f].c /= totals[f]
            let l = sculptLength(planes[f].n)
            planes[f].n = l > 0 ? planes[f].n / l : SIMD3(0, 1, 0)
        }
        // What the picture lets through, once the plane under the whole
        // brush is known.
        let prints = printed(edit, &owned, share: share)
        // A pull toward the stroke's line that stops a third of a
        // triangle short of it, so points from either side never land
        // on top of each other (a pinch that cannot be joined away).
        let floor = target / 3
        func gather(_ toward: SIMD3<Float>, _ k: Float) -> SIMD3<Float> {
            let dist = sculptLength(toward)
            guard dist > floor, k > 0 else { return k < 0 ? toward * k : .zero }
            return toward / dist * min(dist * k, dist - floor)
        }
        for f in frames.indices where totals[f] > 0 { frames[f].take(plane: planes[f].n, stroke.brush, along: frames[f].across.way(travel)) }
        // What evens a surface takes the skin on it away.
        let wears = [.smooth, .flatten, .polish, .trim].contains(stroke.brush)
        // Where each point goes, worked out on every core before any moves.
        let under = owned
        let moves = edit.reading { r in sculptMap(under.count) { i -> SIMD3<Float> in
            let (p, f, fall) = under[i]
            let w = fall * w0
            let pos = r.positions[p]
            let (c, n) = planes[f]
            let height = sculptDot(pos - c, n)
            var toCentre = frames[f].center - pos
            toCentre -= n * sculptDot(toCentre, n)
            // Level with the surface, or taking it out would put back some of
            // what was just taken out along the normal: a crest pinched
            // along its length sank a little at every dab.
            var along = frames[f].across.way(travel)
            along -= n * sculptDot(along, n)
            let run = sculptDot(along, along)
            if run > 1e-6 { toCentre -= along * (sculptDot(toCentre, along) / run) }
            var d = SIMD3<Float>.zero
            switch stroke.brush {
            case .draw:
                d = n * (sign * 0.5 * radius * w * share)
            case .inflate:
                d = normals[i] * (sign * 0.4 * radius * w * share)
            case .clay:
                // Hollows fill at once; above that it is laid on slowly and
                // less the higher it stands, so passes side by side join
                // into one smooth mass. Flat across its middle.
                // Through a picture it lays the same at every dab: less as it
                // rises, the first would lay more than the last, and rolled
                // out that is a line across the print at each of them.
                let prints = !prints.isEmpty
                let up = height * sign, u = prints ? w : min(1, fall / 0.6) * w0, thick = 0.6 * radius
                let lays = prints ? 1 : max(0, min(1.3, 1 - up / thick))
                d = n * (sign * (thick * u * share * lays + max(0, -up) * min(1, u * share * 3)))
            case .smooth:
                guard let mid = r.neighbourMean(p) else { return pos }
                d = (mid - pos) * min(1, w * share * 5)
            case .flatten:
                d = n * (-height * min(1, w * share * 3))
            case .pinch:
                d = gather(toCentre, sign * w * share * 0.8)
            case .crease:
                // A narrow V: deep only near the line, its sides drawn in.
                d = n * (-sign * 0.75 * radius * w * fall * fall * share) + gather(toCentre, w * share * 0.6)
            case .clayLayers, .clayStrips, .groove, .chisel, .rake, .polish, .trim:
                d = blade(at: pos, frames[f], height: height, share: share, strength: w0) * (prints.isEmpty ? 1 : prints[i])
            case .grab, .grabConnected, .snakeHook, .mask, .region, .texturing, .scales, .pebbles, .wrinkles, .grain, .horn, .spikes, .opening:
                break
            }
            if stroke.brush == .polish, let mid = r.neighbourMean(p) { d += (mid - pos) * min(1, w * share * 4) }
            // Clay and flatten press points onto a plane, which squashes
            // the walls of any finer detail under them into slivers:
            // they smooth a little as they go, as sculpting apps do.
            if stroke.brush == .clay || stroke.brush == .flatten {
                if let mid = r.neighbourMean(p) { d += (mid - pos) * min(1, w * share * (stroke.brush == .clay ? 1 : 2)) }
            }
            return pos + d
        } }
        for (i, (p, _, fall)) in owned.enumerated() {
            if wears, fall * w0 > 0.4 { edit.wearSkin(p) }
            edit.move(p, to: moves[i])
        }
        if stroke.brush == .smooth { smoothOn(&edit, owned, w0 * share) }
        let gathers = stroke.brush == .pinch || stroke.brush == .crease
        let lines = frames.map { ($0.center, $0.across.way(travel)) }
        edit.refine(edit.withRing(owned.map(\.0)), detail: target, ease: !gathers, easeAlong: gathers && frames.count == 1 ? travel : nil,
                    keeps: gathers ? { p in
                        // How far from the nearest brush's line.
                        lines.reduce(Float.infinity) { best, line in
                            let d = p - line.0
                            let off = d - line.1 * sculptDot(d, line.1)
                            return min(best, sculptDot(off, off))
                        }
                    } : nil)
        reseed(edit, near: owned.map(\.0))
    }

    /// The brush is lifted for good.
    mutating func finish(_ edit: inout SculptEditMesh) {
        horns = []
        if !roots.isEmpty {
            // Horns that are no part of the skin yet.
            var loose = [Bool](repeating: false, count: edit.positions.count)
            for root in roots { for p in root.piece.points { loose[p] = true } }
            for root in roots { root.raise(&edit, detail: target, loose: loose) }
            for root in roots {
                root.weld(&edit, detail: target, loose: loose)
                for p in root.piece.points { loose[p] = false }
            }
        }
        roots = []
        if stroke.brush == .opening, let ball = stroke.shape.ball {
            for frame in frames { SculptOpening(stroke, ball, edge: edge, across: frame.across)?.cut(&edit, detail: target) }
        }
        edge = []
        hide?.raiseAll(&edit)
        hide?.finish(&edit, target: target)
        hide = nil
    }

    /// The rest of a dab of smoothing. Going toward its neighbours takes a
    /// point only as far as they are, so where the surface is finer than the
    /// brush's own triangles it takes more goes to smooth the same bump:
    /// four times as many over triangles half as long. A wide brush is meant
    /// for a wide bump, whatever the triangles: one of 170 points at full
    /// strength left a newcomer's lumps standing over clay coarser than an
    /// eighth of it.
    private func smoothOn(_ edit: inout SculptEditMesh, _ owned: [(Int, Int, Float)], _ w: Float) {
        var sum: Float = 0, count: Float = 0
        for i in stride(from: 0, to: owned.count, by: max(1, owned.count / 64)) {
            for q in edit.neighbours(owned[i].0) {
                sum += sculptLength(edit.positions[q] - edit.positions[owned[i].0])
                count += 1
            }
        }
        guard sum > 0 else { return }
        let finer = max(target, radius / 8) * count / sum
        // Over a great many points no more than a frame has room for.
        let most = min(30, max(12, 400_000 / Float(owned.count)))
        let goes = Int(min(most, max(1, finer * finer) * 2.5).rounded())
        guard goes > 1 else { return }
        edit.ease(owned.map { ($0.0, min(1, $0.2 * w * 5)) }, times: goes - 1)
    }

    /// The snake hook: the surface round each frame's tip moves with it.
    mutating func pull(_ edit: inout SculptEditMesh, by move: SIMD3<Float>) {
        if stroke.brush == .horn {
            if drawn.isEmpty { drawn = [frames.first.map { $0.across.point($0.center) } ?? .zero] }
            drawn.append(drawn[drawn.count - 1] + move)
            horn(&edit, drawn)
            return
        }
        for f in frames.indices {
            let s = edit.walk(from: frames[f].seed, toward: frames[f].center)
            frames[f].seed = s
        }
        // The brush is a tube along the pull, not a ball: a point's share is
        // how far it is from the line of the pull, so the tip keeps its
        // width as it goes instead of thinning to a needle (a ball's points
        // round the tip lag a little each step until it is a spike). Points more
        // than a radius behind the tip are left.
        // Its two sides stop where they touch at the middle.
        var move = move
        let meetings = frames.count > 1 ? SculptMiddle.all(stroke.symmetry, middle: stroke.middle).map {
            SculptMeeting($0, center: frames[0].center, least: radius * 0.6 * narrowed)
        } : []
        for one in meetings { move = one.held(move) }
        let length = sculptLength(move)
        guard length > 0 else { return }
        var best: [Int: (Int, Float)] = [:]
        for (f, frame) in frames.enumerated() {
            let along = frame.across.way(move) / length
            let c = frame.center
            func across(_ p: SIMD3<Float>) -> Float {
                let d = p - c
                return sculptLength(d - along * sculptDot(d, along))
            }
            for p in edit.within(from: frame.seed, { q in
                across(q) < radius && sculptDot(q - c, along) > -radius
            }) {
                let back = max(0, -sculptDot(edit.positions[p] - c, along))
                // The far side's points are the far side's to pull.
                if meetings.contains(where: { $0.parts(edit.positions[p], c) }) { continue }
                // Full strength out to half the radius, the falloff beyond:
                // a tube thinner than a few triangles would fold into a line.
                let out = max(0, across(edit.positions[p]) / radius - 0.5) * 2
                // The same behind the tip: the cap's rim keeps up, or the
                // tube narrows a little every step.
                let behind = max(0, back / radius - 0.5) * 2
                let w = stroke.falloff.weight(out) * SculptFalloff.smooth.weight(behind)
                if let was = best[p], was.1 >= w { continue }
                best[p] = (f, w)
            }
        }
        let owned = best.map { ($0.key, $0.value.0, $0.value.1) }.filter { $0.2 > 0 }.sorted { $0.0 < $1.0 }
        // It narrows as it goes, as a horn does, but never to where its
        // triangles would no longer go round it.
        let least = min(1, max(0.35, 3.5 * target / radius))
        let narrow: Float = narrowed > least ? exp(-0.07 * length / radius) : 1
        narrowed *= narrow
        for (p, f, fall) in owned {
            let along = frames[f].across.way(move) / length
            let from = edit.positions[p] - frames[f].center
            let deep = sculptDot(from, along)
            let side = from - along * deep
            // A round tip: what stands further forward than a dome over the
            // brush's middle hangs back until it does not.
            let out = min(1, sculptLength(side) / (0.75 * radius * narrowed))
            let over = deep + 0.57 * radius * narrowed * (1 - (1 - out * out).squareRoot())
            let hold = min(1, max(0, over / (0.15 * radius)))
            let share = fall * (1 - 0.6 * hold), way = frames[f].across.way(move)
            var step = way * share - side * ((1 - narrow) * fall)
            for one in meetings { step -= one.way * (sculptDot(way, one.way) * one.lag(one.distance(edit.positions[p]), share)) }
            edit.move(p, to: edit.positions[p] + step)
        }
        tip = owned.map(\.0)
        for f in frames.indices { frames[f].center += frames[f].across.way(move) }
        // The very tip holds still while the triangles behind it are
        // remade, or joining and easing would drag it back.
        let lead = Set(owned.filter { $0.2 >= 0.95 }.map(\.0))
        // Inside the tip everything goes along together and its triangles
        // hardly change: they are looked at every fourth step.
        steps += 1
        let all = steps % 4 == 0 || owned.count < 400
        edit.refine(edit.withRing(owned.filter { all || $0.2 < 0.98 }.map(\.0)), detail: target, pinned: lead)
        reseed(edit, near: owned.map(\.0))
    }

    /// The points under every frame's brush, each given to the frame whose
    /// centre is nearest, with its falloff there.
    func regions(_ edit: SculptEditMesh) -> [(Int, Int, Float)] {
        // Under one brush: each point's place in `near`, by its number.
        var near: [(Int, Int, Float)] = []
        let isNear = edit.scratch.near
        isNear.start(edit.positions.count)
        var place: [Int: Int] = [:]
        for (f, frame) in frames.enumerated() {
            let before = near.count
            for p in edit.within(radius, of: frame.center, from: frame.seed) where !edit.isHidden(p) {
                let d = sculptLength(edit.positions[p] - frame.center)
                if isNear.mark(p) {
                    near.append((p, f, d))
                    continue
                }
                // Under two: the nearer has it. That is only along the seam.
                if place.isEmpty { for i in 0..<before { place[near[i].0] = i } }
                if let i = place[p], near[i].2 > d { near[i] = (p, f, d) }
            }
            if !place.isEmpty { for i in before..<near.count { place[near[i].0] = i } }
        }
        let own = near
        let shares = sculptMap(own.count) { stroke.falloff.weight(own[$0].2 / radius) }
        var out: [(Int, Int, Float)] = []
        out.reserveCapacity(own.count)
        for (i, one) in own.enumerated() where shares[i] > 0 { out.append((one.0, one.1, shares[i])) }
        return sculptSorted(out)
    }

    /// A frame whose point was joined away takes the nearest of those the
    /// brush worked on.
    mutating func reseed(_ edit: SculptEditMesh, near: [Int]) {
        for f in frames.indices where edit.deadPoint[frames[f].seed] {
            let c = frames[f].center
            var best: Int?, bestD = Float.infinity
            for p in near where !edit.deadPoint[p] {
                let d = sculptDot(edit.positions[p] - c, edit.positions[p] - c)
                if d < bestD { (best, bestD) = (p, d) }
            }
            frames[f].seed = best ?? edit.nearest(to: c) ?? frames[f].seed
        }
    }

    // MARK: Grab

    /// Picks up the points under each frame's brush at the start and
    /// carries them along the path, a little at a time so the triangles
    /// can keep up.
    mutating func grab(_ edit: inout SculptEditMesh) {
        pickUp(edit)
        let points = samples(spacing: spacing)
        var previous = points[0].0
        for (at, _) in points.dropFirst() {
            carry(&edit, by: at - previous)
            previous = at
        }
        remake(&edit)
    }

    /// What each point under the brushes will carry: its share of the pull
    /// and whose frame it follows.
    mutating func pickUp(_ edit: SculptEditMesh) {
        (carriedBy, pulledBy, byTheSurface, fine) = (.zero, .zero, [], target)
        old = stroke.brush == .grab ? SculptOldSurface(edit, within: radius * 1.1 + target * 2, of: through?.along(every: radius * 0.8, radius: radius) ?? frames.map(\.center), reach: target * 0.75) : nil
        meetings = frames.count > 1 ? SculptMiddle.all(stroke.symmetry, middle: stroke.middle).map {
            SculptMeeting($0, center: frames[0].center, least: target)
        } : []
        if stroke.brush == .grab {
            carried = everythingInside(edit)
        } else {
            let (points, long) = alongTheSurface(edit)
            (carried, byTheSurface) = (points, long)
        }
        // What is masked comes along by that much less, and its share no
        // longer follows from where it lay.
        carried = carried.compactMap { p, f, w in
            let give = edit.give(p)
            if give < 1 { byTheSurface.insert(p) }
            return give > 0 ? (p, f, w * give) : nil
        }
        known = edit.positions.count
        lays = [:]
        if isTrue {
            for (p, _, _) in carried { lays[p] = edit.positions[p] }
            let some = stride(from: 0, to: carried.count, by: max(1, carried.count / 200)).map { i -> Float in
                let p = carried[i].0, round = edit.neighbours(p)
                return round.reduce(0) { $0 + sculptLength(edit.positions[$1] - edit.positions[p]) } / Float(max(round.count, 1))
            }
            grain = some.isEmpty ? target : some.reduce(0, +) / Float(some.count)
        }
        guard !meetings.isEmpty else {
            lags = []
            return
        }
        // Put down on the middle, both sides begin at one point and the first
        // would have everything: each point goes with its own side's.
        for (i, (p, f, w)) in carried.enumerated() {
            let at = edit.positions[p], c = frames[f].center
            guard meetings.contains(where: { $0.parts(at, c) }) else { continue }
            let nearest = frames.indices.min { sculptLength(frames[$0].center - at) < sculptLength(frames[$1].center - at) }
            carried[i] = (p, nearest ?? f, w)
        }
        lags = carried.map { p, _, w in lag(edit.positions[p], w) }
    }

    private func lag(_ rest: SIMD3<Float>, _ w: Float) -> SIMD3<Float> {
        var out = SIMD3<Float>.zero
        for (m, one) in meetings.enumerated() {
            let d = one.distance(rest)
            out[m] = isTrue ? one.softLag(d, w, lever: one.lever(carriedBy, least: radius * 0.5)) : one.lag(d, w)
        }
        return out
    }

    /// The points picked up, moved on by `move`.
    mutating func carry(_ edit: inout SculptEditMesh, by move: SIMD3<Float>) {
        pulledBy += move
        let to = meetings.reduce(pulledBy) { $1.held($0) }, move = meetings.isEmpty ? move : to - carriedBy
        guard move != .zero else { return }
        let ways = frames.map { $0.across.way(move) }
        if meetings.isEmpty {
            for (p, f, w) in carried { edit.place(p, at: edit.positions[p] + ways[f] * w) }
        } else {
            for (i, (p, f, w)) in carried.enumerated() {
                var step = ways[f] * w
                if lags[i] != .zero {
                    for (m, one) in meetings.enumerated() { step -= one.way * (sculptDot(ways[f], one.way) * lags[i][m]) }
                }
                edit.place(p, at: edit.positions[p] + step)
            }
        }
        carriedBy += move
        unmade += sculptLength(move)
        // A little way stretches no triangle enough to matter, and remaking
        // those under a wide ring takes most of a step's time.
        if unmade >= 0.04 * radius { remake(&edit) }
    }

    /// Remakes the triangles under a grab, and what is left to at its end.
    mutating func remake(_ edit: inout SculptEditMesh) {
        guard unmade > 0 else { return }
        unmade = 0
        let before = edit.positions.count
        // Its fade is so many times as steep as it has gone far, and its rim
        // turns that much the tighter.
        // Clay this fine already can follow that as it is.
        if isTrue, grain > target * 0.6 { fine = min(fine, max(target * 0.4, 0.07 * radius * radius / max(sculptLength(carriedBy), 1e-9))) } else { fine = target }
        let lead = Set(carried.filter { $0.2 >= 0.6 }.map(\.0))
        let patch = edit.refine(edit.withRing(carried.map(\.0)), detail: fine, pinned: lead)
        // The old surface says it of every point, new ones with the rest.
        if isTrue, byTheSurface.isEmpty {
            carried.removeAll { edit.deadPoint[$0.0] }
            trueUp(&edit, patch)
            lags = meetings.isEmpty ? [] : carried.map { p, _, w in lag(lays[p] ?? edit.positions[p], w) }
            return
        }
        var share: [Int: (Int, Float)] = [:]
        share.reserveCapacity(carried.count)
        for (p, f, w) in carried where !edit.deadPoint[p] { share[p] = (f, w) }
        // New points carry the share of the points round them.
        for p in patch where p >= before {
            let ns = edit.neighbours(p).filter { $0 < before }
            guard !ns.isEmpty else { continue }
            let w = ns.reduce(Float(0)) { $0 + (share[$1]?.1 ?? 0) } / Float(ns.count)
            guard w > 0 else { continue }
            let most = ns.max { (share[$0]?.1 ?? 0) < (share[$1]?.1 ?? 0) }.flatMap { share[$0]?.0 } ?? 0
            share[p] = (most, w)
            if ns.contains(where: byTheSurface.contains) { byTheSurface.insert(p) }
        }
        carried = share.map { p, v in
            (p, v.0, byTheSurface.contains(p) ? v.1 : settled(v.1, at: edit.positions[p], frames[v.0]))
        }.filter { $0.2 > 0 }.sorted { $0.0 < $1.0 }
        trueUp(&edit, patch)
        lags = meetings.isEmpty ? [] : carried.map { p, f, w in lag(rest(edit.positions[p], w, frames[f].across.way(carriedBy)), w) }
    }

    /// Puts every point that was remade where the old surface and the hand have
    /// it (`SculptGrabTrue.swift`), and its share with it.
    mutating func trueUp(_ edit: inout SculptEditMesh, _ patch: [Int]) {
        guard let old else { return }
        let ways = frames.map { $0.across.way(carriedBy) }, centers = frames.map(\.center), meetings = meetings
        old.reading { old in
            centers.withUnsafeBufferPointer { centers in
                ways.withUnsafeBufferPointer { ways in
                    meetings.withUnsafeBufferPointer { meetings in
                        trueUp(&edit, patch, old, SculptGrabMap(centers: centers, ways: ways, meetings: meetings, pull: carriedBy, radius: radius,
                                                                falloff: stroke.falloff, through: through))
                    }
                }
            }
        }
    }

    private mutating func trueUp(_ edit: inout SculptEditMesh, _ patch: [Int], _ old: SculptOldSurface.Reader, _ map: SculptGrabMap) {
        typealias Found = (at: SIMD3<Float>, lay: SIMD3<Float>, share: Float)
        let fine = min(fine, grain)
        /// Where a point at `at` belongs, no further off than `most`, looked
        /// for from each of `starts` until one will do.
        @Sendable func find(_ at: SIMD3<Float>, _ starts: [SIMD3<Float>], most: Float) -> Found? {
            var best: Found?, gap = Float.infinity
            for start in starts where gap > fine * 0.1 {
                // Where it is says where it lay: on the wall of a deep dent a
                // hair's difference there is a long way here. Then it is put on
                // the surface that was there.
                let (lay, far) = map.lay(of: at, from: start, near: fine * 0.005)
                guard far < gap, let on = old.onto(lay) else { continue }
                let (to, share) = map.goes(on), miss = sculptLength(to - at)
                if miss < gap { (best, gap) = ((to, on, share), miss) }
            }
            // Not near enough is another place's answer.
            return gap < most ? best : nil
        }
        var held: [Int: Int] = [:]
        held.reserveCapacity(carried.count)
        for (i, c) in carried.enumerated() { held[c.0] = i }
        typealias Point = (p: Int, at: SIMD3<Float>, was: SIMD3<Float>?, share: Float)
        var points: [Point] = []
        points.reserveCapacity(patch.count)
        for p in patch where (byTheSurface.isEmpty || !byTheSurface.contains(p)) && !edit.isHeld(p) {
            points.append((p, edit.positions[p], lays[p], held[p].map { carried[$0].2 } ?? 0))
        }
        // As the hand left it, nothing having moved it since, is done with.
        // Else from about where it lay, then from where it lay the last time,
        // then from where those round it did.
        let known = known, asked = points
        let first = asked.withUnsafeBufferPointer { asked in
            sculptMap(asked.count, least: 64) { k -> (done: Bool, found: Found?) in
                let one = asked[k]
                if one.p < known, sculptLength(map.goes(one.was ?? one.at).at - one.at) < fine * 0.02 { return (true, nil) }
                let start = map.before(one.at, share: one.share)
                return (false, find(one.at, one.p < known ? [start, one.was ?? one.at] : [start], most: fine * 0.2))
            }
        }
        var more = false
        func take(_ p: Int, _ one: Found) {
            edit.move(p, to: one.at)
            lays[p] = one.lay
            if let i = held[p] { carried[i] = (p, map.side(one.lay), one.share) } else if one.share > 0 {
                carried.append((p, map.side(one.lay), one.share))
                more = true
            }
        }
        var lost: [Int] = []
        for (k, one) in first.enumerated() where !one.done { if let found = one.found { take(points[k].p, found) } else { lost.append(points[k].p) } }
        // One whose place is not found is looked for again from where those
        // round it lay, and then among them, where they should be.
        for round in 0..<4 where !lost.isEmpty {
            if round > 0 { for p in lost { if let mean = edit.neighbourMean(p) { edit.move(p, to: mean) } } }
            let some = lost.map { p in (p: p, at: edit.positions[p], from: edit.neighbours(p).compactMap { lays[$0] }) }, most = fine * (round == 3 ? 1.5 : 0.2)
            let found = some.withUnsafeBufferPointer { some in sculptMap(some.count, least: 32) { find(some[$0].at, some[$0].from, most: most) } }
            lost = []
            for (k, one) in found.enumerated() { if let one { take(some[k].p, one) } else { lost.append(some[k].p) } }
        }
        self.known = edit.positions.count
        carried.removeAll { $0.2 <= 0 }
        if more { carried.sort { $0.0 < $1.0 } }
    }

    /// Where a point now at `at` was before its frame's `pull`, its share `w`.
    private func rest(_ at: SIMD3<Float>, _ w: Float, _ pull: SIMD3<Float>) -> SIMD3<Float> {
        var out = at - pull * w
        for one in meetings {
            let d = one.distance(at), was = one.before(d, w, pull: carriedBy), free = d - sculptDot(carriedBy, one.way) * w
            out += one.away(at) * (was - free)
        }
        return out
    }

    /// The share a point now at `at` must have had to be there. Remaking the
    /// triangles moves points a little, and a point left with the share of
    /// where it was goes on too fast or too slow from then on, which grows
    /// into a lump the further it is pulled. `was` is near enough to begin
    /// from; it is kept where the answer is not clear.
    private func settled(_ was: Float, at: SIMD3<Float>, _ frame: Frame) -> Float {
        let pull = frame.across.way(carriedBy)
        func off(_ w: Float) -> Float { w - share(at: rest(at, w, pull)) }
        var w = was
        for _ in 0..<3 {
            let here = off(w)
            if abs(here) < 1e-4 { break }
            let slope = (off(w + 0.01) - here) / 0.01
            guard slope > 0.3 else { return was }
            w = max(0, min(1, w - here / slope))
        }
        return abs(w - was) < 0.15 ? w : was
    }
}
