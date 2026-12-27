import Foundation

// MARK: - What to start a 3D layer with
//
// `modeler.html`, "What to start with". An empty 3D view offers four ways to
// begin, each a picture and a name: a ball of clay, a skeleton of balls, a
// rectangle to draw, or a ready shape. Using any tool does as well, and the
// four go. Until 2026-12-26 the Layer menu asked instead, with New Prop, New
// 3D Shape and Model a Solid side by side, and the row that sounded right was
// not the one that let a person build (the user, that day).

/// One of the four ways to begin.
public enum ModelerStart: String, CaseIterable, Hashable, Sendable {
    /// A ball to push and pull.
    case clay
    /// A first ball to grow others from, for a figure.
    case skeleton
    /// A rectangle on the ground, then push and pull it.
    case draw
    /// A shape ready made.
    case shape

    public var title: String { rawValue.capitalized }

    /// What it is for, under its name.
    public var detail: String {
        switch self {
        case .clay: "A ball to sculpt"
        case .skeleton: "Balls that make a figure"
        case .draw: "A rectangle to pull up"
        case .shape: "Box, sphere and more"
        }
    }

    /// What to do next, said once it is picked.
    public var next: String? {
        switch self {
        case .clay: SculptTool.pull.firstWords
        case .skeleton: SculptTool.balls.firstWords
        case .draw: "Click two corners"
        case .shape: nil
        }
    }

    /// What it puts in the empty model; nothing for one that only takes up a
    /// tool or asks which shape.
    public var steps: [ModelerStep] {
        switch self {
        case .clay: [.sculpt(.skeleton([SculptBall(center: Vec3(0, 1, 0), radius: 1)], mirror: false, detail: 0.03, on: nil))]
        case .skeleton: [.sculpt(.skeleton([SculptBall(center: Vec3(0, 1.2, 0), radius: 0.4)], mirror: false, detail: nil, on: nil))]
        case .draw, .shape: []
        }
    }
}

/// A shape ready made: everything New Prop and New 3D Shape made, now a part
/// of a model that can be worked on.
public enum ModelerStartShape: String, CaseIterable, Hashable, Sendable {
    case box, roundedBox = "rounded-box", sphere, cylinder, cone, ring, pill, pedestal, arch, cloth, curtain

    public var title: String {
        switch self {
        case .roundedBox: "Rounded Box"
        case .cloth: "Draped Cloth"
        default: rawValue.capitalized
        }
    }

    /// What it is to work with, in its tooltip.
    public var detail: String {
        switch self {
        case .box, .roundedBox, .cylinder: "Faces to push and pull"
        case .cloth, .curtain: "Folds to sculpt"
        default: "One smooth piece"
        }
    }

    /// The word for it an agent or an older name uses.
    public init?(named word: String) {
        let word = word.lowercased().replacingOccurrences(of: " ", with: "-")
        switch word {
        case "torus": self = .ring
        case "tube": self = .cylinder
        case "block": self = .roundedBox
        case "capsule": self = .pill
        case "draped-cloth": self = .cloth
        default: self.init(rawValue: word)
        }
    }

    /// The shape New 3D Shape's `kind` is here; a turned shape has a profile
    /// of its own and is the agent's.
    public init?(_ kind: SolidKind) {
        switch kind {
        case .sphere: self = .sphere
        case .box: self = .roundedBox
        case .cylinder: self = .cylinder
        case .cone: self = .cone
        case .torus: self = .ring
        case .pedestal: self = .pedestal
        case .arch: self = .arch
        case .cloth: self = .cloth
        case .curtain: self = .curtain
        case .turned: return nil
        }
    }

    /// The shape New Prop's `kind` is here.
    public init(_ kind: PropKind) {
        switch kind {
        case .pill: self = .pill
        case .tube: self = .cylinder
        case .ring: self = .ring
        case .sphere: self = .sphere
        case .block: self = .roundedBox
        }
    }

    /// Hanging and lying sheets come in velvet, as they did.
    public var material: NaturalMaterial? { self == .cloth || self == .curtain ? .velvet : nil }

    /// Half its width at full size, metres.
    private var halfWidth: Double { self == .pill ? 0.5 : 1 }

    /// Where it stands and how big it is beside what is there: at the middle
    /// and two metres across in an empty model, else to the right of it with
    /// a gap, no longer than the longest side of what is there.
    public func place(beside bounds: (Vec3, Vec3)?) -> (at: Vec3, scale: Double) {
        guard let (lo, hi) = bounds else { return (.zero, 1) }
        let longest = max(hi.x - lo.x, hi.y - lo.y, hi.z - lo.z)
        let scale = min(1, max(longest / 2, 0.005))
        return (Vec3(hi.x + (0.5 + halfWidth) * scale, 0, (lo.z + hi.z) / 2), scale)
    }

    /// The steps that make it standing on the ground at `at`.
    public func steps(at: Vec3 = .zero, scale k: Double = 1) -> [ModelerStep] {
        switch self {
        case .box: Self.block(at, k)
        case .roundedBox: Self.block(at, k) + [.soften(.solid(.last), ModelerSoftening(.round, size: 0.25 * k))]
        case .cylinder: [.draw(.circle(center: at, radius: k), on: nil), .pushPull(.last, by: 2 * k, newFace: false)]
        case .ring:
            [Self.round(ModelerProfileLoop.circle(centre: ModelerXY(0, 0), radius: 0.3 * k), at + Vec3(0, 0.3 * k, 0), 0.7 * k)]
        case .sphere:
            [Self.turned(from: (0, 0), [.arc(through: ModelerXY(1, 1), to: ModelerXY(0, 2))], at, k)]
        case .cone:
            [Self.turned(from: (0, 0), [.line(to: ModelerXY(1, 0)), .line(to: ModelerXY(0, 2))], at, k)]
        case .pill:
            [Self.turned(from: (0, 0), [Self.corner(0, 0.5, 0.5, -1), .line(to: ModelerXY(0.5, 1.5)), Self.corner(0, 1.5, 0.5, 1)], at, k)]
        case .pedestal:
            [Self.turned(from: (0, 0), [.line(to: ModelerXY(0.85, 0)), Self.corner(0.85, 0.15, 0.15, -1), .line(to: ModelerXY(1, 0.95)),
                                        Self.corner(0.85, 0.95, 0.15, 1), .line(to: ModelerXY(0, 1.1))], at, k)]
        case .arch: [Self.arch(at, k)]
        case .cloth: Self.sheet(.cloth, at, k)
        case .curtain: Self.sheet(.curtain, at, k)
        }
    }

    // MARK: How each is made

    private static func block(_ at: Vec3, _ k: Double) -> [ModelerStep] {
        [.draw(.rectangle(center: at, width: 2 * k, height: 2 * k), on: nil), .pushPull(.last, by: 2 * k, newFace: false)]
    }

    /// A quarter circle round (x, y): out and up from its foot (`up` -1), or
    /// in and up to its top (`up` 1).
    private static func corner(_ x: Double, _ y: Double, _ r: Double, _ up: Double) -> ModelerProfileSegment {
        let half = r * 0.5.squareRoot()
        return .arc(through: ModelerXY(x + half, y + half * up), to: up < 0 ? ModelerXY(x + r, y) : ModelerXY(x, y + r))
    }

    /// A profile carried round a level ring.
    private static func round(_ profile: ModelerProfileLoop, _ centre: Vec3, _ r: Double) -> ModelerStep {
        let path = ModelerSweepPath(start: centre + Vec3(r, 0, 0), segments: [
            .arc(through: centre + Vec3(0, 0, -r), to: centre + Vec3(-r, 0, 0)),
            .arc(through: centre + Vec3(0, 0, r), to: centre + Vec3(r, 0, 0)),
        ], closed: true)
        return .followPath(ModelerSweep(profile: ModelerProfile(outline: profile), path: path), reshape: nil)
    }

    /// An outline turned on a lathe: how far out, then how high, from the
    /// upright line through `at` and back to it.
    private static func turned(from start: (Double, Double), _ outline: [ModelerProfileSegment], _ at: Vec3, _ k: Double) -> ModelerStep {
        func out(_ p: ModelerXY) -> ModelerXY { ModelerXY((p.x - 1) * k, p.y * k) }
        let loop = ModelerProfileLoop(start: out(ModelerXY(start.0, start.1)), segments: outline.map {
            switch $0 {
            case .line(let to): .line(to: out(to))
            case .arc(let through, let to): .arc(through: out(through), to: out(to))
            default: $0
            }
        })
        return round(loop, at, k)
    }

    /// A panel with a round top standing on its foot.
    private static func arch(_ at: Vec3, _ k: Double) -> ModelerStep {
        let loop = ModelerProfileLoop(start: ModelerXY(-k, 0), segments: [
            .line(to: ModelerXY(k, 0)), .line(to: ModelerXY(k, 1.9 * k)),
            .arc(through: ModelerXY(0, 2.9 * k), to: ModelerXY(-k, 1.9 * k)),
        ])
        let half = Vec3(0, 0, 0.14 * k)
        return .followPath(ModelerSweep(profile: ModelerProfile(outline: loop), path: ModelerSweepPath(start: at - half, segments: [.line(to: at + half)])),
                           reshape: nil)
    }

    /// A sheet as it falls (`SolidPrimitive`), a sculpt from here on: its
    /// folds are no shape a face can hold, and a brush can go on with them.
    private static func sheet(_ kind: SolidKind, _ at: Vec3, _ k: Double) -> [ModelerStep] {
        guard let sheet = SculptMesh(joining: SolidPrimitive(kind: kind).mesh(detail: .fine)), let (lo, hi) = sheet.bounds else { return [] }
        let size = 2 * k / max(hi.x - lo.x, 1e-9)
        let mesh = sheet.moved(.move(Vec3(-(lo.x + hi.x) / 2, -lo.y, -(lo.z + hi.z) / 2)))
            .moved(.scale(centre: .zero, factors: Vec3(size, size, size))).moved(.move(at))
        return [.sculpt(.made(mesh, detail: mesh.quality.typicalEdge))]
    }
}

extension SculptMesh {
    /// A mesh cut into surfaces made one skin: corners in the same place are
    /// one point, and triangles that close up on themselves are gone.
    init?(joining mesh: PrimitiveMesh) {
        var places: [SIMD3<Int32>: UInt32] = [:]
        var points: [SIMD3<Float>] = []
        let ids = mesh.positions.map { p -> UInt32 in
            let key = SIMD3<Int32>((p * 100_000).rounded(.toNearestOrAwayFromZero))
            if let seen = places[key] { return seen }
            points.append(p)
            places[key] = UInt32(points.count - 1)
            return UInt32(points.count - 1)
        }
        var triangles: [SIMD3<UInt32>] = []
        for indices in mesh.surfaces.map(\.indices) {
            for i in stride(from: 0, to: indices.count - 2, by: 3) {
                let t = SIMD3(ids[Int(indices[i])], ids[Int(indices[i + 1])], ids[Int(indices[i + 2])])
                if t.x != t.y, t.y != t.z, t.x != t.z { triangles.append(t) }
            }
        }
        guard !triangles.isEmpty else { return nil }
        self.init(positions: points, triangles: triangles)
    }
}

// MARK: - Their pictures

extension ModelerBody {
    /// It as `eye` sees it, its edges drawn, clear where there is nothing.
    public func picture(_ eye: SculptEyepiece, width: Int, height: Int) -> SculptPicture {
        let mesh = mesh(detail: .standard)
        let all = mesh.surfaces.flatMap(\.indices)
        let triangles = stride(from: 0, to: all.count - 2, by: 3).map { SIMD3(all[$0], all[$0 + 1], all[$0 + 2]) }
        return SculptMesh(positions: mesh.positions, triangles: triangles)
            .picture(eye, width: width, height: height, facing: mesh.normals,
                     // A rounded edge has no line of its own to draw.
                     lines: (softenings ?? [:]).isEmpty ? edgeLines(detail: .standard) : [],
                     // What is only sculpts is seen as it is worked on.
                     clay: mesh.surfaces.allSatisfy { PrimitiveMesh.isSculpt($0.name) } ? SculptClay.standard.look : nil)
    }

    /// The same, whole and a little from above, whatever its size.
    public func picture(width: Int, height: Int, room: Double = 1.12) -> SculptPicture? {
        guard let (lo, hi) = bounds() else { return nil }
        let forward = Vec3(-0.5, -0.42, -1).normalized, right = forward.cross(Vec3(0, 1, 0)).normalized, up = right.cross(forward)
        var across = (Double.infinity, -Double.infinity), tall = across
        for x in [lo.x, hi.x] {
            for y in [lo.y, hi.y] {
                for z in [lo.z, hi.z] {
                    let p = Vec3(x, y, z)
                    across = (min(across.0, p.dot(right)), max(across.1, p.dot(right)))
                    tall = (min(tall.0, p.dot(up)), max(tall.1, p.dot(up)))
                }
            }
        }
        let middle = (lo + hi) * 0.5
        let target = middle + right * ((across.0 + across.1) / 2 - middle.dot(right)) + up * ((tall.0 + tall.1) / 2 - middle.dot(up))
        let needs = max(tall.1 - tall.0, (across.1 - across.0) * Double(height) / Double(max(width, 1)))
        return picture(SculptEyepiece(target: target, forward: forward, height: max(needs, 1e-6) * room), width: width, height: height)
    }
}

extension ModelerStartShape {
    /// It, made and looked at: nothing drawn by hand.
    public func picture(width: Int, height: Int) -> SculptPicture? {
        var body = ModelerBody()
        guard (try? body.run(steps())) != nil else { return nil }
        return body.picture(width: width, height: height)
    }
}

extension ModelerStart {
    /// What it leads to, made with the tools it hands over.
    public func picture(width: Int, height: Int) -> SculptPicture? {
        var body = ModelerBody()
        guard (try? body.run(shown)) != nil else { return nil }
        return body.picture(width: width, height: height)
    }

    /// The clay with a piece pulled out and a groove pressed in, a little figure of balls, a
    /// block pulled up out of another, three of the shapes.
    private var shown: [ModelerStep] {
        switch self {
        case .clay:
            func stroke(_ tool: SculptTool, _ path: [Vec3], _ radius: Double) -> ModelerStep? {
                var desk = SculptDesk()
                desk.take(tool)
                desk.settings.size = 100
                desk.settings.strength = 1
                guard var s = desk.stroke(metresPerPoint: radius / 50, detail: 0.03) else { return nil }
                s.path = path
                return .sculpt(.stroke(s, on: .last))
            }
            return steps + [stroke(.pull, [Vec3(0.3, 1.8, 0.4), Vec3(0.5, 2.3, 0.4), Vec3(0.9, 2.6, 0.4)], 0.45),
                            stroke(.crease, [Vec3(-0.6, 1.0, 0.8), Vec3(0, 0.75, 0.95), Vec3(0.6, 1.0, 0.8)], 0.3)].compactMap { $0 }
        case .skeleton:
            let joints: [(Double, Double, Double)] = [(0, 1.25, 0.38), (0, 1.98, 0.31), (0.62, 1.45, 0.19), (1, 1.08, 0.17), (-0.62, 1.45, 0.19),
                                                      (-1, 1.08, 0.17), (0.3, 0.62, 0.22), (0.38, 0.05, 0.17), (-0.3, 0.62, 0.22), (-0.38, 0.05, 0.17)]
            let grows = [nil, 0, 0, 2, 0, 4, 0, 6, 0, 8]
            var steps: [ModelerStep] = []
            for (joint, from) in zip(joints, grows) {
                let at = Vec3(joint.0, joint.1, 0)
                steps.append(.sculpt(.skeleton([SculptBall(center: at, radius: joint.2)], mirror: false, detail: 0.03, on: nil)))
                guard let from else { continue }
                let was = Vec3(joints[from].0, joints[from].1, 0)
                steps.append(.followPath(ModelerSweep(profile: ModelerProfile(outline: .circle(centre: ModelerXY(0, 0), radius: 0.08)),
                                                      path: ModelerSweepPath(start: was, segments: [.line(to: at)])), reshape: nil))
            }
            return steps
        case .draw:
            return [.draw(.rectangle(center: .zero, width: 2.4, height: 1.8), on: nil), .pushPull(.last, by: 0.5, newFace: false),
                    .draw(.rectangle(center: Vec3(-0.45, 0.5, 0), width: 1, height: 1.2), on: .last), .pushPull(.last, by: 0.9, newFace: false)]
        case .shape:
            return ModelerStartShape.box.steps(at: Vec3(-1.3, 0, -0.6), scale: 0.8) + ModelerStartShape.cone.steps(at: Vec3(0.9, 0, -0.6), scale: 0.85)
                + ModelerStartShape.sphere.steps(at: Vec3(0.1, 0, 1), scale: 0.6)
        }
    }
}
