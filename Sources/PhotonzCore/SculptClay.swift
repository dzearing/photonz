import Foundation

// MARK: - The clays a sculpt is worked in
//
// A clay is how a sculpt looks while it is being worked on, never what it is
// made of: its own colour, its material and every picture of it stay as they
// are. Each is a ball lit by lights that go with the eye, asked for its colour
// by the way the surface faces, so it costs one lookup a pixel, and by how the
// surface bends there (`SculptChange.Point.bend`), which darkens a hollow and
// lightens a ridge whichever way it runs. The bend is the surface's own, so it
// is the same near and far and leaves no halo at the outline.
//
// The view draws it on the graphics chip (`ModelerViewport.wearClay`) and the
// small pictures here (`SculptMesh.picture`), both by `Look.colour`.

extension SculptClay {
    /// What a clay is made of. Colours are linear light.
    public struct Look: Hashable, Sendable {
        /// A light by the way to it, seen from the eye: x right, y up, z toward it.
        public struct Light: Hashable, Sendable {
            public var from: SIMD3<Float>
            public var colour: SIMD3<Float>
            /// How far past its own side it reaches: 0 not at all, 1 all round.
            public var wrap: Float

            public init(_ from: SIMD3<Float>, _ colour: SIMD3<Float>, wrap: Float = 0) {
                (self.from, self.colour, self.wrap) = (from / sculptLength(from), colour, wrap)
            }
        }

        /// A highlight: the light it is of, and how small it is.
        public struct Shine: Hashable, Sendable {
            public var from: SIMD3<Float>
            public var colour: SIMD3<Float>
            public var power: Float

            public init(_ from: SIMD3<Float>, _ colour: SIMD3<Float>, power: Float) {
                (self.from, self.colour, self.power) = (from / sculptLength(from), colour, power)
            }
        }

        public var base: SIMD3<Float>
        /// The light all round, from above and from below.
        public var sky: SIMD3<Float>
        public var ground: SIMD3<Float>
        public var lights: [Light]
        public var shines: [Shine]
        /// What is added toward the outline.
        public var rim: SIMD3<Float>
        /// What a deep hollow is multiplied by, and what a sharp ridge gains.
        public var hollow: SIMD3<Float>
        public var ridge: SIMD3<Float>

        public init(base: SIMD3<Float>, sky: SIMD3<Float>, ground: SIMD3<Float>, lights: [Light], shines: [Shine] = [],
                    rim: SIMD3<Float> = .zero, hollow: SIMD3<Float> = SIMD3(repeating: 1), ridge: SIMD3<Float> = .zero) {
            (self.base, self.sky, self.ground, self.lights, self.shines) = (base, sky, ground, lights, shines)
            (self.rim, self.hollow, self.ridge) = (rim, hollow, ridge)
        }

        /// A bend, times how big the sculpt is, that goes half way to the
        /// deepest hollow and to the sharpest ridge. A limb is round all over
        /// and must not read as one long ridge, so a ridge asks for more.
        public static let halfHollow: Float = 45, halfRidge: Float = 140
        /// Bends under this say nothing: a smooth surface has a grain.
        public static let least: Float = 5

        /// The ball: the colour of a smooth surface facing `n` (x right, y up,
        /// z toward the eye), linear.
        public func ball(_ n: SIMD3<Float>) -> SIMD3<Float> {
            var light = ground + (sky - ground) * (0.5 + 0.5 * n.y)
            for l in lights { light += l.colour * max(0, (sculptDot(n, l.from) + l.wrap) / (1 + l.wrap)) }
            var out = base * light
            for s in shines {
                let half = s.from + SIMD3<Float>(0, 0, 1)
                out += s.colour * pow(max(0, sculptDot(n, half / sculptLength(half))), s.power)
            }
            let out1 = 1 - min(max(n.z, 0), 1)
            out += rim * (out1 * out1 * out1)
            return out
        }

        /// How deep in a hollow and how far along to a ridge a bend is, 0 to 1
        /// each, `bend` being the surface's times the sculpt's size.
        public static func bent(_ bend: Float) -> (hollow: Float, ridge: Float) {
            let into = max(-bend - least, 0), out = max(bend - least, 0)
            return (into / (into + halfHollow), out / (out + halfRidge))
        }

        /// The colour of the surface facing `n` and bending by `bend` times
        /// the sculpt's size, linear.
        public func colour(_ n: SIMD3<Float>, bend: Float = 0) -> SIMD3<Float> {
            let (into, out) = Self.bent(bend)
            let c = ball(n)
            return c * (SIMD3(repeating: 1) + (hollow - SIMD3(repeating: 1)) * into) + ridge * out
        }

        /// How bright its ball is over all of it, linear: what a colour laid
        /// over the clay is shaded against, so a region reads as well in a
        /// dark clay as in a pale one.
        public var mid: Float {
            var sum: Float = 0, n: Float = 0
            for y in stride(from: Float(-0.95), through: 0.95, by: 0.1) {
                for x in stride(from: Float(-0.95), through: 0.95, by: 0.1) where x * x + y * y < 1 {
                    sum += Self.grey(ball(SIMD3(x, y, (1 - x * x - y * y).squareRoot())))
                    n += 1
                }
            }
            return sum / max(n, 1)
        }

        static func grey(_ c: SIMD3<Float>) -> Float { sculptDot(c, SIMD3(0.2126, 0.7152, 0.0722)) }

        /// How bright a colour laid over the clay is where the clay is
        /// `colour`: the clay's own light and dark, about the same in all.
        public static func shade(_ colour: SIMD3<Float>, mid: Float) -> Float {
            min(0.5 * pow(max(grey(colour), 0) / max(mid, 1e-4), 0.75), 1.1)
        }

        /// `colour` under what the sculpt itself wears there: dark where it is
        /// masked, a region's own colour where those show.
        public static func worn(_ colour: SIMD3<Float>, by tint: SIMD3<Float>, mid: Float) -> SIMD3<Float> {
            let most = max(tint.max(), 1e-4), hue = tint / most, strong = min((1 - hue.min()) / 0.3, 1), t = strong * strong * (3 - 2 * strong)
            // The colour deepened, so it reads as itself in a strong light.
            let laid = shade(colour, mid: mid) * most * hue * hue * 1.25
            return colour * tint * (1 - t) + laid * t
        }

        /// The ball as a picture `side` pixels square, red, green, blue and a
        /// solid alpha, a byte each in sRGB, the top row first. It reaches a
        /// little past the ball so its rim is never mixed with nothing.
        public func ballPicture(_ side: Int) -> [UInt8] {
            var bytes = [UInt8](repeating: 255, count: side * side * 4)
            for y in 0..<side {
                for x in 0..<side {
                    var at = SIMD2(Float(x) + 0.5, Float(y) + 0.5) / Float(side) * 2 - 1
                    at /= Self.reach
                    let l = (at.x * at.x + at.y * at.y).squareRoot()
                    if l > 1 { at /= l }
                    let c = ball(SIMD3(at.x, -at.y, max(0, 1 - at.x * at.x - at.y * at.y).squareRoot()))
                    for k in 0..<3 { bytes[(y * side + x) * 4 + k] = UInt8((Self.sRGB(c[k]) * 255).rounded()) }
                }
            }
            return bytes
        }

        /// How much of the picture's half width the ball takes.
        public static let reach: Float = 0.97

        /// 0xRRGGBB in sRGB, as linear light.
        static func linear(_ hex: UInt32) -> SIMD3<Float> {
            func one(_ shift: UInt32) -> Float {
                let v = Float((hex >> shift) & 255) / 255
                return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
            }
            return SIMD3(one(16), one(8), one(0))
        }

        static func sRGB(_ v: Float) -> Float {
            let v = min(max(v, 0), 1)
            return v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055
        }
    }
}

/// The clays to choose from, the one a sculpt starts in first. Six, each for
/// something the others show less well; how they were chosen, and what each
/// scored, is `queue/audits/2026-12-27-sculpt-clays.json`.
public enum SculptClay: String, CaseIterable, Codable, Sendable, Hashable {
    case umber, slate, bronze, onyx, chalk, dusk

    /// The one a sculpt is worked in until another is picked, and the one the
    /// pictures of the brushes are drawn in whichever is.
    public static let standard = SculptClay.umber

    /// By its name, however it is written.
    public init?(named name: String) {
        self.init(rawValue: name.trimmingCharacters(in: .whitespaces).lowercased())
    }

    public var title: String { rawValue.capitalized }

    /// What it is best at.
    public var purpose: String {
        switch self {
        case .umber: "Shows every mark"
        case .slate: "Neutral, to judge the form"
        case .bronze: "Soft sheen, picks out ridges"
        case .onyx: "Polished, finds dents and bumps"
        case .chalk: "Pale, with creases drawn dark"
        case .dusk: "Two lights, shows how sides turn"
        }
    }

    public var look: Look {
        typealias V = SIMD3<Float>
        func grey(_ v: Float) -> V { V(repeating: v) }
        switch self {
        case .umber:
            return Look(base: Look.linear(0x6E4A38), sky: V(0.12, 0.12, 0.14), ground: V(0.07, 0.06, 0.07),
                        lights: [.init(V(-0.66, 0.62, 0.42), V(1.10, 1.05, 0.98), wrap: 0.12),
                                 .init(V(0.80, -0.42, 0.42), V(0.40, 0.44, 0.60), wrap: 0.1)],
                        shines: [.init(V(-0.62, 0.62, 0.48), V(0.46, 0.39, 0.34), power: 10),
                                 .init(V(0.80, -0.45, 0.40), V(0.13, 0.14, 0.18), power: 12)],
                        hollow: V(0.26, 0.20, 0.20), ridge: V(0.13, 0.10, 0.08))
        case .slate:
            return Look(base: Look.linear(0x747A80), sky: grey(0.11), ground: grey(0.05),
                        lights: [.init(V(-0.66, 0.62, 0.42), grey(1.1), wrap: 0.08), .init(V(0.82, -0.40, 0.36), grey(0.42))],
                        shines: [.init(V(-0.6, 0.6, 0.5), grey(0.28), power: 10), .init(V(0.82, -0.42, 0.34), grey(0.10), power: 14)],
                        hollow: grey(0.26), ridge: grey(0.11))
        case .bronze:
            return Look(base: Look.linear(0x6B4A2C), sky: grey(0.11), ground: grey(0.05),
                        lights: [.init(V(-0.5, 0.7, 0.5), grey(0.5)), .init(V(0.8, -0.4, 0.4), grey(0.28))],
                        shines: [.init(V(-0.65, 0.6, 0.45), V(0.75, 0.52, 0.30), power: 13),
                                 .init(V(0.82, -0.35, 0.32), V(0.30, 0.25, 0.20), power: 14)],
                        rim: V(0.08, 0.06, 0.05), hollow: grey(0.34), ridge: V(0.16, 0.11, 0.06))
        case .onyx:
            return Look(base: Look.linear(0x3A3436), sky: grey(0.24), ground: grey(0.12),
                        lights: [.init(V(-0.5, 0.7, 0.5), grey(0.6))],
                        shines: [.init(V(-0.58, 0.62, 0.5), grey(0.60), power: 42), .init(V(-0.6, 0.6, 0.5), grey(0.13), power: 7),
                                 .init(V(0.8, -0.25, 0.35), V(0.24, 0.28, 0.36), power: 20),
                                 .init(V(0.35, 0.8, 0.2), grey(0.10), power: 18), .init(V(-0.2, -0.9, 0.3), grey(0.14), power: 16)],
                        rim: grey(0.05), hollow: grey(0.4), ridge: grey(0.07))
        case .chalk:
            return Look(base: Look.linear(0xE2DDD2), sky: grey(0.22), ground: grey(0.10),
                        lights: [.init(V(-0.70, 0.6, 0.38), grey(0.88), wrap: 0.05), .init(V(0.82, -0.35, 0.40), grey(0.26))],
                        hollow: V(0.15, 0.10, 0.08), ridge: grey(0.06))
        case .dusk:
            return Look(base: Look.linear(0xB4AEAC), sky: grey(0.03), ground: grey(0.02),
                        lights: [.init(V(-0.80, 0.22, 0.42), V(1.10, 0.48, 0.20)), .init(V(0.72, 0.52, 0.42), V(0.10, 0.36, 0.95)),
                                 .init(V(0.25, -0.88, 0.34), V(0.34, 0.09, 0.30))],
                        shines: [.init(V(-0.75, 0.25, 0.5), V(0.26, 0.13, 0.06), power: 12),
                                 .init(V(0.7, 0.5, 0.5), V(0.05, 0.13, 0.28), power: 12)],
                        hollow: grey(0.28), ridge: grey(0.08))
        }
    }
}

/// How a surface bends at each of its corners, as `SculptChange.Point.bend`
/// has it, from its triangles alone.
struct SculptBends {
    private var turn: [Float], run: [Float]

    init(count: Int) { (turn, run) = ([Float](repeating: 0, count: count), [Float](repeating: 0, count: count)) }

    mutating func add(_ corners: (Int, Int, Int), _ positions: [SIMD3<Float>], _ normals: [SIMD3<Float>]) {
        for (a, b) in [(corners.0, corners.1), (corners.1, corners.2), (corners.2, corners.0)] {
            let d = positions[a] - positions[b], far = sculptDot(d, d)
            let turned = sculptDot(normals[a] - normals[b], d)
            turn[a] += turned
            turn[b] += turned
            run[a] += far
            run[b] += far
        }
    }

    /// How far the points round one count toward its bend, 0 to 1, `least` and
    /// `most` being the shortest and longest `run` among them. On even
    /// triangles not at all: a shallow mark would lose half of what shows it.
    /// Where a brush split clay already folded, small ones beside big, a
    /// point's own turn is mostly noise, and a fine line drawn across a socket
    /// stood in crumbs that were not in the clay.
    static func pooled(_ least: Float, _ most: Float) -> Float {
        guard least > 0 else { return 1 }
        return max(0, min(1, (most / least - 2.5) / 2.5))
    }

    /// Each corner's, as `SculptReader.bend`: with all `triangles` added. A
    /// neighbour is met in two of them, so counts half.
    func each(_ triangles: some Sequence<(Int, Int, Int)>) -> [Float] {
        var wide = self, least = run, most = run
        for (a, b, c) in triangles {
            for (p, q, r) in [(a, b, c), (b, c, a), (c, a, b)] {
                wide.turn[p] += (turn[q] + turn[r]) / 2
                wide.run[p] += (run[q] + run[r]) / 2
                least[p] = min(least[p], run[q], run[r])
                most[p] = max(most[p], run[q], run[r])
            }
        }
        return turn.indices.map { p in
            let k = Self.pooled(least[p], most[p]), all = run[p] + (wide.run[p] - run[p]) * k
            return all > 0 ? (turn[p] + (wide.turn[p] - turn[p]) * k) / all : 0
        }
    }
}
