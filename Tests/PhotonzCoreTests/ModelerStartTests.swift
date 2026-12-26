import Foundation
@testable import PhotonzCore
import Testing

/// What an empty 3D view offers to start with (`ModelerStart`), and the
/// shapes New Prop and New 3D Shape used to make, now solids that can be
/// worked on.
@Suite("Starting a 3D layer")
struct ModelerStartTests {

    static func made(_ steps: [ModelerStep]) throws -> ModelerBody {
        var body = ModelerBody()
        try body.run(steps)
        return body
    }

    static func soundness(_ body: ModelerBody) -> ModelerMeshSoundness {
        let m = body.mesh(detail: .standard)
        func at(_ i: UInt32) -> Vec3 { let p = m.positions[Int(i)]; return Vec3(Double(p.x), Double(p.y), Double(p.z)) }
        let ids = m.surfaces.flatMap(\.indices)
        return ModelerMeshSoundness(triangles: stride(from: 0, to: ids.count, by: 3).map { (at(ids[$0]), at(ids[$0 + 1]), at(ids[$0 + 2])) }, size: 2)
    }

    @Test("Clay, Skeleton, Draw, Shape, in plain words")
    func words() {
        #expect(ModelerStart.allCases.map(\.title) == ["Clay", "Skeleton", "Draw", "Shape"])
        for start in ModelerStart.allCases {
            for words in [start.title, start.detail, start.next ?? "x"] {
                #expect(words.count <= 30 && !words.hasSuffix(".") && !words.contains("\u{2014}"), "\(words)")
            }
        }
        let titles = ModelerStartShape.allCases.map(\.title)
        #expect(Set(titles).count == titles.count && titles.allSatisfy { $0.count <= 14 })
    }

    @Test("Clay is one ball on the ground, a skeleton one ball to grow from")
    func balls() throws {
        for start in [ModelerStart.clay, .skeleton] {
            let body = try Self.made(start.steps)
            let sculpt = try #require(body.sculpts?.values.first)
            #expect(body.sculpts?.count == 1 && sculpt.skeleton?.balls.count == 1 && !sculpt.isSymmetric)
            #expect(sculpt.mesh.quality.closed)
        }
        let (lo, hi) = try #require(try Self.made(ModelerStart.clay.steps).bounds())
        #expect(abs(lo.y) < 0.02 && abs(hi.y - 2) < 0.02)
    }

    /// Each shape's volume when it is two metres across, by its own formula.
    static let volumes: [ModelerStartShape: Double] = [
        .box: 8, .sphere: 4 / 3 * .pi, .cylinder: 2 * .pi, .cone: 2 / 3 * .pi, .ring: 2 * .pi * .pi * 0.7 * 0.09,
        .pill: .pi * 0.25 + 4 / 3 * .pi * 0.125, .arch: (2 * 1.9 + .pi / 2) * 0.28,
    ]

    @Test("Every shape is one sound solid standing on the ground", arguments: ModelerStartShape.allCases)
    func sound(shape: ModelerStartShape) throws {
        let body = try Self.made(shape.steps())
        let s = Self.soundness(body), (lo, hi) = try #require(body.bounds())
        #expect(s.openEdges == 0 && s.tangledEdges == 0)
        #expect(body.check().isEmpty)
        #expect(abs(lo.y) < 1e-3 && abs(lo.x + hi.x) < 2e-2 && abs(lo.z + hi.z) < 2e-2)
        #expect(abs(hi.x - lo.x - (shape == .pill ? 1 : 2)) < 2e-2)
        if let volume = Self.volumes[shape] { #expect(abs(s.volume - volume) < 0.01 * volume, "\(s.volume) for \(volume)") }
        #expect(s.volume > 0)
    }

    @Test("What a face can hold is faces to push and pull; a cloth and a curtain are sculpts")
    func kinds() throws {
        for shape in [ModelerStartShape.box, .roundedBox, .cylinder] { #expect(try Self.made(shape.steps()).faces.count >= 3, "\(shape)") }
        for shape in [ModelerStartShape.sphere, .cone, .ring, .pill, .pedestal, .arch] {
            #expect(try Self.made(shape.steps()).sweeps?.count == 1, "\(shape)")
        }
        for shape in [ModelerStartShape.cloth, .curtain] {
            #expect(try Self.made(shape.steps()).sculpts?.count == 1 && shape.material == .velvet, "\(shape)")
        }
    }

    @Test("Nothing New Prop or New 3D Shape made is lost")
    func nothingLost() {
        for kind in SolidKind.menuKinds { #expect(ModelerStartShape(kind) != nil, "\(kind)") }
        #expect(PropKind.allCases.map { ModelerStartShape($0) } == [.pill, .cylinder, .ring, .sphere, .roundedBox])
        #expect(ModelerStartShape(named: "Torus") == .ring && ModelerStartShape(named: "Rounded Box") == .roundedBox)
    }

    @Test("One added to a model stands beside it, no longer than it is", arguments: ModelerStartShape.allCases)
    func beside(shape: ModelerStartShape) throws {
        for size in [0.1, 2, 12] {
            var body = ModelerBody()
            try body.run([.draw(.rectangle(center: Vec3(3, 0, 1), width: size, height: size / 2), on: nil), .pushPull(.last, by: size / 2, newFace: false)])
            let was = try #require(body.bounds()), faces = body.faces.count
            let place = shape.place(beside: was)
            try body.run(shape.steps(at: place.at, scale: place.scale))
            let added = try Self.made(shape.steps(at: place.at, scale: place.scale)), (lo, hi) = try #require(added.bounds())
            #expect(lo.x > was.1.x + 1e-3 && abs(lo.y) < 1e-3 && abs((lo.z + hi.z) / 2 - 1) < 2e-2)
            #expect(hi.x - lo.x <= max(size, 0.1) * 1.01 && hi.x - lo.x <= 2.02)
            #expect(body.faces.count >= faces && body.check().isEmpty)
            #expect(Self.soundness(body).openEdges == 0)
        }
    }

    @Test("Each is shown by a picture of the thing itself")
    func pictures() throws {
        for (name, picture) in ModelerStart.allCases.map({ ("\($0)", $0.picture(width: 96, height: 72)) })
            + ModelerStartShape.allCases.map({ ("\($0)", $0.picture(width: 96, height: 72)) }) {
            let p = try #require(picture, "\(name)")
            #expect(p.bytes.count == 96 * 72 * 4)
            let solid = stride(from: 3, to: p.bytes.count, by: 4).filter { p.bytes[$0] > 200 }.count
            #expect(solid > 96 * 72 / 12 && solid < 96 * 72 * 9 / 10, "\(name) fills \(solid)")
            // None of it runs off the edge.
            #expect((0..<96).allSatisfy { p.bytes[$0 * 4 + 3] == 0 && p.bytes[(71 * 96 + $0) * 4 + 3] == 0 }, "\(name)")
            if let folder = ProcessInfo.processInfo.environment["START_PICTURES"] {
                try Data(p.bytes).write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).rgba"))
            }
        }
    }
}

/// A profile that reaches the middle of the ring it goes round is turned on
/// a lathe (`ModelerSweep.mesh`).
@Suite("Turned on a lathe")
struct ModelerLatheTests {

    static func turned(_ outline: ModelerProfileLoop, radius: Double = 1) -> ModelerSweep {
        func at(_ x: Double, _ z: Double) -> Vec3 { Vec3(x, 3, z) }
        return ModelerSweep(profile: ModelerProfile(outline: outline),
                            path: ModelerSweepPath(start: at(radius, 0), segments: [.arc(through: at(0, -radius), to: at(-radius, 0)),
                                                                                    .arc(through: at(0, radius), to: at(radius, 0))], closed: true))
    }

    static func room(_ points: [Vec3]) -> (Vec3, Vec3) {
        points.reduce((Vec3(9, 9, 9), Vec3(-9, -9, -9))) { box, p in
            (Vec3(min(box.0.x, p.x), min(box.0.y, p.y), min(box.0.z, p.z)), Vec3(max(box.1.x, p.x), max(box.1.y, p.y), max(box.1.z, p.z)))
        }
    }

    static let ball = ModelerProfileLoop(start: ModelerXY(-1, -1), segments: [.arc(through: ModelerXY(0, 0), to: ModelerXY(-1, 1))])

    @Test("A half circle turned is a true ball at any detail", arguments: [ModelerDetail.coarse, .standard])
    func ballIsRound(detail: ModelerDetail) throws {
        let m = try Self.turned(Self.ball).validated(detail: detail)
        for (p, n) in zip(m.positions, m.normals) {
            let out = p - Vec3(0, 3, 0)
            #expect(abs(out.length - 1) < 1e-6)
            #expect(out.normalized.dot(n) > 0.98)
        }
        #expect(m.edgeLines.isEmpty, "a ball has no edges")
    }

    @Test("Tipped over with its part it is the same shape at any detail",
          arguments: [ModelerStartShape.sphere, .cone, .pill, .pedestal], [ModelerDetail.coarse, .standard])
    func tipped(shape: ModelerStartShape, detail: ModelerDetail) throws {
        var body = ModelerBody()
        try body.run(shape.steps())
        let was = try #require(body.sweeps?.values.first).validated(detail: detail)
        for (axis, degrees) in [(Vec3(1, 0, 0), 37.0), (Vec3(0.3, 0.2, 1), 90), (Vec3(0, 0, 1), 180)] {
            var turned = body
            let motion = ModelerMotion.rotate(centre: Vec3(0, 1, 0), axis: axis.normalized, degrees: degrees)
            try turned.moveWhole(motion)
            let now = try #require(turned.sweeps?.values.first).validated(detail: detail)
            // Turned back, it takes up the room it did. (Rounding may cut an
            // arc into one piece more, so the points are not told one by one.)
            let back = ModelerMotion.rotate(centre: Vec3(0, 1, 0), axis: axis.normalized, degrees: -degrees)
            let (a, b) = (Self.room(was.positions), Self.room(now.positions.map { back.apply($0) }))
            #expect((a.0 - b.0).length < 0.02 && (a.1 - b.1).length < 0.02)
        }
    }

    @Test("A ball the size of a marble says how much it holds")
    func small() throws {
        var body = ModelerBody()
        try body.run(ModelerStartShape.sphere.steps(scale: 0.01))
        let read = ModelerRead(body)
        let truth = 4.0 / 3 * Double.pi * 1e-6
        #expect(abs(read.volume - truth) < truth * 0.01)
        #expect(read.sweeps?.first.map { abs($0.volume - truth) < truth * 0.01 } == true)
    }

    @Test("One that stops short of the middle, or goes past it, is as it was")
    func onlyAtTheMiddle() throws {
        let short = ModelerProfileLoop.polygon([ModelerXY(-0.9, 0), ModelerXY(0, 0), ModelerXY(-0.9, 1)])
        #expect(throws: Never.self) { try Self.turned(short).validated() }
        let past = ModelerProfileLoop.polygon([ModelerXY(-1.3, 0), ModelerXY(0, 0), ModelerXY(-1.3, 1)])
        #expect(throws: (any Error).self) { try Self.turned(past).validated() }
    }
}
