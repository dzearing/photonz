import Foundation

// MARK: - What each brush does, as a picture
//
// The brush chooser shows every sculpting tool by a mark it made: the tool
// itself, at its own settings, on a ball of clay. Nothing here is drawn by
// hand, so a brush that is retuned shows its new mark the next time the app
// opens. The textures are shown the same way, each laid over the ball. All of
// it is in the standard clay whichever is being worked in, so a brush keeps
// its picture and changing clays draws nothing again.

public enum SculptSample {
    /// The tools shown, in the chooser's order.
    public static let tools: [SculptTool] = SculptGroup.chooserRows.flatMap { $0 }.flatMap(\.tools)

    /// The ball everything is tried on, a metre in radius.
    private static let ball = try? SculptSkeleton(balls: [SculptBall(center: .zero, radius: 1, parent: nil)], mirror: false).skin(detail: 0.05)

    /// How `tool` is shown: `width` by `height` pixels; nil when it has no
    /// mark to show. `coarse` makes the clay's triangles that many times
    /// bigger, and a row of spikes that many times shorter, for a small or a
    /// quick picture.
    public static func picture(_ tool: SculptTool, width: Int, height: Int, coarse: Double = 1) -> SculptPicture? {
        guard let ball, let mesh = try? mark(tool, on: ball, coarse: coarse) else { return nil }
        // What stands up is seen against the sky, over the ball's shoulder;
        // what is cut in or laid on, straight on.
        let stands: Set<SculptTool> = [.grab, .pull, .horn, .spikes, .flatten, .insert]
        let eye = if tool.slices {
            SculptEyepiece(target: Vec3(0, 0, 0), forward: Vec3(-0.3, -0.35, -1), height: 2.3)
        } else if stands.contains(tool) {
            SculptEyepiece(target: Vec3(0, 0.98, 0), height: 1.3)
        } else if tool == .inflate || tool == .grabConnected {
            SculptEyepiece(target: Vec3(0, tool == .inflate ? 0 : 0.08, 0), height: 1.15)
        } else {
            SculptEyepiece(target: Vec3(0, 0.06, 0), height: 1.04)
        }
        return mesh.picture(eye, width: width, height: height, clay: SculptClay.standard.look)
    }

    /// How `texture` is shown: the ball covered with it, or with the person's
    /// own picture pressed whole into its middle.
    public static func picture(_ texture: SculptTextureChoice, width: Int, height: Int, coarse: Double = 1) -> SculptPicture? {
        guard let ball, let mesh = try? covered(texture, ball, coarse: coarse) else { return nil }
        return mesh.picture(SculptEyepiece(target: Vec3(0, 0.02, 0), height: 1.12), width: width, height: height, clay: SculptClay.standard.look)
    }

    /// Every clay as a ball of it with a crease cut in and a lump laid on,
    /// `side` pixels square: what it does to a hollow and a ridge is what
    /// there is to choose between.
    public static func pictures(side: Int) -> [SculptClay: SculptPicture] {
        guard let ball, let mesh = try? worked(ball) else { return [:] }
        return Dictionary(uniqueKeysWithValues: SculptClay.allCases.map { clay in
            (clay, mesh.picture(SculptEyepiece(height: 2.1), width: side, height: side, clay: clay.look))
        })
    }

    private static func worked(_ ball: SculptMesh) throws -> SculptMesh {
        func stroke(_ tool: SculptTool, _ path: [(Double, Double)], _ radius: Double) -> SculptStroke? {
            var desk = SculptDesk()
            desk.take(tool)
            desk.settings.size = 100
            desk.settings.strength = 1
            var s = desk.stroke(metresPerPoint: radius / 50, detail: 0.05)
            s?.path = path.map { Vec3($0.0, $0.1, 0) }
            s?.through = Vec3(0, 0, -1)
            return s
        }
        let groove = (0...10).map { i in
            let t = Double(i) / 5 - 1
            return (0.72 * t, -0.12 - 0.3 * t * t + 0.18 * t)
        }
        return try ball.stroked([stroke(.crease, groove, 0.34), stroke(.draw, [(0.3, 0.42)], 0.34)].compactMap { $0 },
                                detail: 0.05) { _, error in error }
    }

    /// The ball with `texture` laid over the side that is seen.
    private static func covered(_ texture: SculptTextureChoice, _ ball: SculptMesh, coarse: Double) throws -> SculptMesh {
        var desk = SculptDesk()
        desk.take(.texturing)
        desk.texture = texture
        desk.settings.size = 100
        // Columns of stitches stay straight in one wide pass.
        let isOne = texture.kind == .knit, radius = isOne ? 0.95 : 0.4
        func laid(_ paths: [[Vec3]], _ radius: Double) -> SculptStroke? {
            var s = desk.stroke(metresPerPoint: radius / 50, detail: 0.05)
            s?.path = paths[0]
            s?.more = Array(paths.dropFirst())
            s?.through = Vec3(0, 0, -1)
            s?.shape.seed = 3
            return s
        }
        guard let kind = texture.kind else {
            // One press is the whole picture, upright.
            guard var s = laid([[Vec3(0, 0.02, 0)]], 0.64) else { return ball }
            s.detail = 0.014 * coarse
            return try ball.stroked(s, detail: 0.05)
        }
        desk.settings.strength = 0.75
        desk.settings[.size] = kind.shownSize / (2 * radius)
        let at = isOne ? [0] : [-0.44, 0, 0.44], ends = kind.grows
        let rows: [[Vec3]] = at.map { a in
            switch ends {
            case .across: [Vec3(-0.85, a, 0), Vec3(0, a, 0), Vec3(0.85, a, 0)]
            case .up: [Vec3(a * 1.5, -0.7, 0), Vec3(a * 1.5, 0, 0), Vec3(a * 1.5, 0.7, 0)]
            case .down: [Vec3(a * 1.5, 0.7, 0), Vec3(a * 1.5, 0, 0), Vec3(a * 1.5, -0.7, 0)]
            }
        }
        guard var s = laid(rows, radius) else { return ball }
        s.detail = (s.detail ?? 0.02) * coarse
        return try ball.stroked(s, detail: 0.05)
    }

    /// The ball with the tool's mark on it.
    private static func mark(_ tool: SculptTool, on ball: SculptMesh, coarse: Double) throws -> SculptMesh {
        typealias Path = [(Double, Double)]
        /// A brush drawn along points of the picture, landing on the ball.
        func stroke(_ laid: SculptTool, _ path: Path, _ radius: Double, strength: Double? = nil) -> SculptStroke? {
            var desk = SculptDesk()
            desk.take(laid)
                desk.settings.size = 100
            if let strength { desk.settings.strength = strength }
            var s = desk.stroke(metresPerPoint: radius / 50, detail: 0.05)
            s?.path = path.map { Vec3($0.0, $0.1, 0) }
            s?.through = Vec3(0, 0, -1)
            if let fine = s?.target(detail: 0.05) { s?.detail = fine * coarse }
            return s
        }
        func lay(_ strokes: [SculptStroke?], on m: SculptMesh = ball) throws -> SculptMesh { try m.stroked(strokes.compactMap { $0 }, detail: 0.05) { _, error in error } }
        /// A wave from one side to the other.
        func wave(_ y: Double, _ tall: Double) -> Path {
            (0...16).map { i in
                let t = Double(i) / 8 - 1
                return (0.6 * t, y + tall * sin(t * .pi))
            }
        }
        func line(_ a: (Double, Double), _ b: (Double, Double)) -> Path { [a, ((a.0 + b.0) / 2, (a.1 + b.1) / 2), b] }
        /// Lumpy ground, for the brushes that even it.
        func lumps() throws -> SculptMesh {
            var all: [SculptStroke?] = []
            for j in -3...3 {
                for i in -5...5 {
                    let x = Double(i) * 0.17 + (j % 2 == 0 ? 0 : 0.085), y = 0.06 + Double(j) * 0.16
                    guard x * x + y * y < 0.9 else { continue }
                    all.append(stroke(.draw, [(x, y)], 0.085, strength: 0.7))
                }
            }
            return try lay(all)
        }

        switch tool {
        case .balls, .moveBall, .push, .stretch, .addClay: return ball
        case .clayLayers:
            return try lay([stroke(tool, line((-0.5, -0.14), (0.42, 0.02)), 0.2), stroke(tool, line((-0.42, 0.3), (0.5, -0.12)), 0.2),
                            stroke(tool, line((0.06, 0.4), (0.24, -0.34)), 0.16)])
        case .clayStrips:
            var all: [SculptStroke?] = []
            for y in [0.36, 0.16, -0.04, -0.24] { all.append(stroke(tool, line((-0.5, y), (0.3, y + 0.08)), 0.12)) }
            all.append(stroke(tool, line((0.38, 0.46), (0.5, -0.3)), 0.12))
            return try lay(all)
        case .clay:
            var zig: Path = []
            for i in 0...6 { zig.append((-0.42 + Double(i) * 0.14, i % 2 == 0 ? 0.3 : -0.18)) }
            return try lay([stroke(tool, zig, 0.2)])
        case .draw, .crease, .groove, .rake:
            return try lay([stroke(tool, wave(0.06, 0.2), tool == .draw ? 0.1 : tool == .rake ? 0.2 : 0.13, strength: tool == .rake ? 0.8 : 0.9)])
        case .chisel: return try lay([stroke(tool, line((-0.5, 0.28), (0.52, -0.16)), 0.22, strength: 1)])
        case .inflate:
            // A limb, fuller in the middle.
            var balls: [SculptBall] = []
            for i in 0..<5 { balls.append(SculptBall(center: Vec3(-1 + 0.5 * Double(i), -0.2 + 0.1 * Double(i), 0), radius: 0.17, parent: i == 0 ? nil : i - 1)) }
            let ground = try SculptSkeleton(balls: balls, mirror: false).skin(detail: 0.04)
            guard var s = stroke(tool, [], 0.42, strength: 1) else { return ball }
            s.through = nil
            s.path = [Vec3(-0.06, -0.01, 0.17), Vec3(0.06, 0.01, 0.17)]
            var back = s
            back.path = s.path.map { Vec3($0.x, $0.y, -0.17) }
            return try lay([s, back, s, back], on: ground)
        case .pinch:
            let rib = try lay([stroke(.draw, wave(0.06, 0.2), 0.2, strength: 0.7)])
            return try lay([stroke(tool, wave(0.06, 0.2), 0.2, strength: 1), stroke(tool, wave(0.06, 0.2), 0.2, strength: 1)], on: rib)
        case .smooth, .polish, .trim:
            let path = line((-0.5, -0.06), (0.5, 0.18)), passes = tool == .smooth ? 4 : tool == .polish ? 2 : 1
            // Trim only takes the tops off: what lies low is left.
            return try lay((0..<passes).map { _ in stroke(tool, path, 0.27, strength: tool == .trim ? 0.45 : 1) }, on: try lumps())
        case .flatten:
            // The round top levelled, seen from the side.
            guard var s = stroke(tool, [], 0.5, strength: 1) else { return ball }
            s.through = nil
            s.path = [Vec3(-0.2, 0.98, 0), Vec3(0, 1, 0), Vec3(0.2, 0.98, 0)]
            return try lay([s, s, s])
        case .grabConnected:
            // A bent rod: its upper arm is lifted, the lower one let be.
            let rod = [(0.62, -0.02), (0.2, -0.02), (-0.2, -0.02), (-0.6, 0.04), (-0.66, 0.2), (-0.6, 0.36), (-0.2, 0.36), (0.2, 0.36), (0.62, 0.36)]
            var balls: [SculptBall] = []
            for (i, at) in rod.enumerated() { balls.append(SculptBall(center: Vec3(at.0, at.1 - 0.2, 0), radius: 0.15, parent: i == 0 ? nil : i - 1)) }
            let ground = try SculptSkeleton(balls: balls, mirror: false).skin(detail: 0.03)
            guard var s = stroke(tool, [], 0.42, strength: 1) else { return ball }
            s.through = nil
            s.path = (0...6).map { i in Vec3(0.1, 0.31 + 0.038 * Double(i), 0) }
            return try lay([s], on: ground)
        case .grab, .pull, .horn:
            guard var s = stroke(tool, [], tool == .horn ? 0.17 : tool == .pull ? 0.2 : 0.42, strength: tool == .horn ? nil : 1) else { return ball }
            s.through = nil
            let foot = Vec3(-0.12, 0.99, 0.05), reach = tool == .grab ? 0.3 : 0.5
            s.path = (0...10).map { i in
                let t = Double(i) / 10
                return foot + Vec3(reach * 0.75 * t * t, reach * t, 0)
            }
            return try lay([s])
        case .spikes:
            guard var s = stroke(tool, [], 0.075) else { return ball }
            s.through = nil
            s.path = (0...12).map { i in
                let a = (-0.62 + Double(i) / 12 * 1.24) / coarse
                return Vec3(sin(a), cos(a), 0)
            }
            return try lay([s])
        case .opening:
            guard var s = stroke(tool, [], 0.1) else { return ball }
            // An eye's ball stands in the ground, half out.
            let eye = SculptBall(center: Vec3(0, 0.06, 0.82), radius: 0.34)
            s.through = nil
            s.shape.ball = eye
            s.path = (0..<18).map { i in
                let a = Double(i) / 18 * 2 * .pi, x = 0.27 * cos(a), y = 0.13 * sin(a)
                return Vec3(x, 0.06 + y, 0.82 + (0.34 * 0.34 - x * x - y * y).squareRoot())
            }
            let ground = try SculptSkeleton(balls: [SculptBall(center: .zero, radius: 1, parent: nil), SculptBall(center: eye.center, radius: 0.32, parent: 0)],
                                            mirror: false).skin(detail: 0.05)
            return try lay([s], on: ground)
        case .texturing: return try covered(.made(.scales), ball, coarse: coarse)
        case .regions:
            // Two areas side by side, each its own.
            var one = stroke(tool, wave(0.3, 0.05), 0.24), two = stroke(tool, wave(-0.2, 0.05), 0.24)
            one?.shape.region = 1
            two?.shape.region = 2
            return try lay([one, two])
        case .insert:
            // A cone of its own, stood on the ground three times over.
            guard var s = stroke(.horn, [], 0.13) else { return ball }
            s.through = nil
            s.shape.root = 0
            return try lay([-0.42, 0.02, 0.44].map { a in
                var one = s
                let up = Vec3(sin(a), cos(a), 0)
                one.path = [0.99, 1.1, 1.22, 1.34].map { up * $0 }
                return one
            })
        case .mask: return try lay([stroke(tool, wave(0.06, 0.18), 0.2, strength: 1)])
        case .sliceLasso, .sliceLine, .sliceCurve:
            var path: Path, closed = false
            switch tool {
            case .sliceLine: path = [(-1.2, 0.0), (1.2, 0.62)]
            case .sliceCurve:
                path = []
                for i in 0...12 {
                    let x = Double(i) / 6 - 1
                    path.append((1.2 * x, 0.1 + 0.42 * x * x))
                }
            default:
                closed = true
                path = []
                for i in 0..<20 {
                    let a = Double(i) * .pi / 10
                    path.append((0.52 + 0.42 * cos(a), 0.6 + 0.42 * sin(a)))
                }
            }
            let seen: [Vec3] = path.map { Vec3($0.0, $0.1, 0) }
            let cut = SculptCut(path: seen, through: Vec3(0, 0, -1), closed: closed, away: closed ? nil : Vec3(0, 0.95, 0))
            return try ball.sliced(cut, detail: 0.05)
        }
    }
}

extension SculptTextureKind {
    /// Which way a stroke of it goes in its picture.
    enum Grows { case across, up, down }

    var grows: Grows {
        switch self {
        case .bark, .knit: .up
        case .fur, .feathers: .down
        default: .across
        }
    }

    /// How long one is in its picture, on a ball a metre in radius: enough
    /// of them to be a surface, each big enough to be told.
    var shownSize: Double {
        switch self {
        case .grain: 0.07
        case .pores: 0.13
        case .cloth: 0.15
        case .hammered: 0.17
        case .scales, .pebbles, .wrinkles, .bark, .knit: 0.2
        case .rock, .coral: 0.23
        case .mud, .brick: 0.27
        case .feathers, .fur: 0.38
        }
    }
}
