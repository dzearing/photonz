import Foundation

// MARK: - A picture on a brush
//
// Texturing lays a picture of the person's own as it lays any other texture
// (an agent can put one on any brush that presses): where it is white the
// brush works in full, where it is black not at all (sculptors call it an
// alpha). Drawn along, the picture rolls out behind the brush, its
// top the way the stroke goes, the next one beginning where the last ended;
// pressed once, it is stamped whole and upright. Smaller than the ring, it is
// laid side by side across it, which covers an area with pores or stone, and
// with variety each is turned and sized a little unlike the next.
//
// The picture is what the person or the agent gives: a layer of the document
// or a file. None is kept in the app.

/// A picture as a brush reads it: how much of the brush each place lets
/// through, the first row its top.
public struct SculptTexture: Hashable, Codable, Sendable {
    public var name: String
    public let width: Int
    public let height: Int
    /// 0 none of the brush, 255 all of it.
    public let values: [UInt8]

    /// As wide or as tall as one is ever kept: its triangles are far coarser.
    public static let most = 256

    /// Nil when the values are not `width` by `height` of them. The darkest
    /// place is made black and the lightest white, so a grey photograph
    /// presses as deep as a drawing does.
    public init?(name: String, width: Int, height: Int, values: [UInt8]) {
        guard width > 0, height > 0, values.count == width * height, let low = values.min(), let high = values.max(), high > low else { return nil }
        let span = Float(high) - Float(low)
        (self.name, self.width, self.height) = (name, width, height)
        self.values = values.map { UInt8(((Float($0) - Float(low)) / span * 255).rounded()) }
    }

    /// Brushes that can press through one: those that work on what lies under
    /// the ring. Pulls carry the surface, and skin and horns have shapes of
    /// their own.
    public static func fits(_ brush: SculptBrush) -> Bool {
        !brush.drags && !brush.isSkin && !brush.grows && brush != .opening && brush != .region
    }

    /// How much it lets through at `a` across and `b` up, each 0 to 1 over
    /// the picture and round again beyond, between its pixels.
    func value(_ a: Float, _ b: Float) -> Float {
        let x = (a - a.rounded(.down)) * Float(width) - 0.5, y = (1 - (b - b.rounded(.down))) * Float(height) - 0.5
        let fx = x.rounded(.down), fy = y.rounded(.down)
        func at(_ i: Int, _ j: Int) -> Float {
            let i = (i % width + width) % width, j = (j % height + height) % height
            return Float(values[j * width + i])
        }
        let (i, j, u, v) = (Int(fx), Int(fy), x - fx, y - fy)
        let top = at(i, j) * (1 - u) + at(i + 1, j) * u, low = at(i, j + 1) * (1 - u) + at(i + 1, j + 1) * u
        return (top * (1 - v) + low * v) / 255
    }

    /// One picture alone: nothing outside it.
    func alone(_ a: Float, _ b: Float) -> Float {
        a >= 0 && a <= 1 && b >= 0 && b <= 1 ? value(min(a, 0.9999), max(b, 0.0001)) : 0
    }

    /// Laid out side by side over the plane, cell by cell, each turned and
    /// sized by up to `vary` of what it can be. `a` and `b` count pictures.
    /// Read at `a`, `b` and at the eight places a `step` round it, evened.
    func laid(_ a: Float, _ b: Float, step: SIMD2<Float>, vary: Float, seed: UInt32) -> Float {
        guard vary > 0 else {
            var sum: Float = 0
            for j in -1...1 { for i in -1...1 { sum += value(a + Float(i) * step.x, b + Float(j) * step.y) } }
            return sum / 9
        }
        let tall = Float(height) / Float(width), reach = (0.25 + 0.25 * tall * tall).squareRoot()
        let ci = Int(a.rounded(.down)), cj = Int(b.rounded(.down))
        return withUnsafeTemporaryAllocation(of: Float.self, capacity: 9) { most in
            most.initialize(repeating: 0)
            // One turned or grown reaches into the cells beside its own.
            for j in (cj - 1)...(cj + 1) {
                for i in (ci - 1)...(ci + 1) {
                    let h = SculptNoise.mix(UInt32(truncatingIfNeeded: i &* 73_856_093) ^ SculptNoise.mix(UInt32(truncatingIfNeeded: j &* 19_349_663) ^ seed))
                    func roll(_ k: UInt32) -> Float { Float(SculptNoise.mix(h &+ k) % 10_000) / 5_000 - 1 }
                    let size = 1 + roll(2) * 0.4 * vary
                    let x = (a - Float(i) - 0.5 - roll(3) * 0.2 * vary) / size, y = (b - Float(j) - 0.5 - roll(4) * 0.2 * vary) * tall / size
                    // Most lie clear of it however they are turned.
                    let far = reach + (abs(step.x) + abs(step.y) * tall) / size
                    guard x * x + y * y < far * far else { continue }
                    let turn = roll(1) * .pi * vary, c = cos(turn), s = sin(turn)
                    for k in 0..<9 {
                        let x = x + Float(k % 3 - 1) * step.x / size, y = y + Float(k / 3 - 1) * step.y * tall / size
                        most[k] = max(most[k], alone(x * c + y * s + 0.5, (y * c - x * s) / tall + 0.5))
                    }
                }
            }
            return most.reduce(0, +) / 9
        }
    }
}

extension AgentModelerCall {
    /// Puts the pictures the strokes name in them, each read once by `read`,
    /// which throws for one it cannot.
    public mutating func readTextures(_ read: (String) throws -> SculptTexture) rethrows {
        var had: [String: SculptTexture] = [:]
        for i in steps.indices {
            guard case .sculpt(.stroke(var stroke, let on)) = steps[i], let from = stroke.shape.textureFrom else { continue }
            let texture = try had[from] ?? read(from)
            had[from] = texture
            (stroke.shape.texture, stroke.shape.textureFrom) = (texture, nil)
            steps[i] = .sculpt(.stroke(stroke, on: on))
        }
    }
}

extension SculptStroke {
    /// How wide one picture is laid, metres.
    var textureWidth: Double { radius * 2 * (shape.textureSize ?? 1) }

    /// Triangles fine enough to show the picture, but no more of them under
    /// the ring than a hand can be kept up with.
    var textureTarget: Double? {
        shape.texture == nil ? nil : max(textureWidth / 64, radius / 40)
    }
}

extension SculptBrushRun {

    /// Where the picture lies under each brush for the dab about to be laid
    /// at `at`: how far the stroke has gone, and which way it goes there.
    mutating func roll(_ edit: SculptEditMesh, to at: SIMD3<Float>, ahead: SIMD3<Float>, alone: Bool) {
        guard stroke.shape.texture != nil else { return }
        stampsAlone = alone && (stroke.shape.textureSize ?? 1) == 1
        for f in frames.indices {
            let side = frames[f].across, n = frames[f].facing == .zero ? edit.normal(at: frames[f].seed) : frames[f].facing
            // A press has no way to go: the picture stands upright.
            let going = ahead == .zero ? (abs(n.y) < 0.95 ? SIMD3<Float>(0, 1, 0) : SIMD3(0, 0, -1)) : side.way(ahead) / sculptLength(ahead)
            var way = frames[f].way == .zero ? going : ahead == .zero ? frames[f].way : frames[f].way * 0.6 + going * 0.4
            way -= n * sculptDot(way, n)
            let long = sculptLength(way)
            if long > 1e-4 { frames[f].way = way / long }
            if let was = frames[f].wasAt { frames[f].gone += sculptLength(at - was) }
            frames[f].wasAt = at
            // A mirror's picture is mirrored too.
            frames[f].side = sculptCross(frames[f].way, n) * (side.isMirror ? -1 : 1)
        }
    }

    /// Takes off each point's share what the picture holds back, and says how
    /// much it lets through there; empty with no picture.
    /// `share` is how much of a pass this dab does: 1 for one alone.
    func printed(_ edit: SculptEditMesh, _ owned: inout [(Int, Int, Float)], share: Float = 1) -> [Float] {
        guard let texture = stroke.shape.texture else { return [] }
        let under = owned, wide = Float(stroke.textureWidth), tall = Float(texture.height) / Float(texture.width)
        let vary = Float(stroke.shape.vary ?? 0), seed = UInt32(truncatingIfNeeded: stroke.shape.seed ?? 1)
        // Pressed alone its corners reach the ring.
        let w = wide / (1 + tall * tall).squareRoot()
        let grain = target * 0.7
        let lets = edit.reading { r in sculptMap(under.count) { i -> Float in
            let frame = frames[under[i].1], from = r.positions[under[i].0] - frame.center
            let x = sculptDot(from, frame.side), y = sculptDot(from, frame.way)
            // Read over about a triangle, not at one spot: a hard edge in
            // the picture would come out in teeth.
            guard stampsAlone else {
                return texture.laid(x / wide + 0.5, (y + frame.gone) / (wide * tall) + 0.5, step: SIMD2(grain, grain / tall) / wide, vary: vary, seed: seed)
            }
            var sum: Float = 0
            for j in -1...1 { for i in -1...1 { sum += texture.alone((x + Float(i) * grain) / w + 0.5, (y + Float(j) * grain) / (w * tall) + 0.5) } }
            return sum / 9
        } }
        // Whole up to its corners: a ring would round them off.
        let isWhole = stampsAlone && stroke.falloff == .flat
        guard !isWhole, share < 1, stroke.falloff == .flat else {
            for i in owned.indices { owned[i].2 = isWhole ? lets[i] : owned[i].2 * lets[i] }
            return lets
        }
        // Rolled out, a flat ring starts and ends each dab with a step, and
        // the steps stand in lines across the print. Each dab comes in over
        // the length of a few instead, a whole number of them, so what they
        // lay still adds up even.
        let radius = Float(stroke.radius), step = share * radius * max(1, (0.6 / share).rounded(.down))
        let ends = edit.reading { r in sculptMap(under.count) { i -> Float in
            let frame = frames[under[i].1], from = r.positions[under[i].0] - frame.center
            let along = sculptDot(from, frame.way)
            // The ring is a ball: over clay already raised it ends sooner.
            let half = max(0, radius * radius - max(0, sculptDot(from, from) - along * along)).squareRoot()
            return min(1, max(0, (half - abs(along)) / step))
        } }
        for i in owned.indices { owned[i].2 = lets[i] * ends[i] }
        return zip(lets, ends).map { $0 * $1 }
    }
}
