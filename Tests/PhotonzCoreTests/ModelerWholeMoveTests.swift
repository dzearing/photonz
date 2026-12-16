@testable import PhotonzCore
import Testing

/// A part carried with its group (or standing where a component copy stands)
/// takes everything in it along: its sweeps, the paths drawn on their own
/// and its smooth objects, not only its faces. Until 2026-12-16 those stayed
/// where they were drawn while the walls round them moved.
@Suite("Modeler: a whole part moves with everything in it")
struct ModelerWholeMoveTests {

    /// A bent rail: an L-shaped square tube with a rounded corner.
    static func rail(hold: ModelerSweepHold = .follow) -> ModelerSweep {
        let square = ModelerProfileLoop.polygon([ModelerXY(-0.05, -0.05), ModelerXY(0.05, -0.05),
                                                 ModelerXY(0.05, 0.08), ModelerXY(-0.05, 0.08)])
        let path = ModelerSweepPath(start: Vec3(0, 1, 0), segments: [
            .line(to: Vec3(1, 1, 0)),
            .arc(through: Vec3(1.3, 1, 0.1), to: Vec3(1.4, 1, 0.4)),
            .curve(Vec3(1.4, 1.1, 0.8), Vec3(1.5, 1.2, 1.0), to: Vec3(1.4, 1.3, 1.5)),
        ])
        return ModelerSweep(profile: ModelerProfile(outline: square), path: path, hold: hold)
    }

    static func body() throws -> ModelerBody {
        var body = ModelerBody()
        _ = try body.addSweep(rail())
        _ = try body.addPath(ModelerSweepPath(start: Vec3(2, 0, 0), segments: [
            .line(to: Vec3(2, 1, 0)),
            .helix(centre: Vec3(2.5, 1, 0), axis: Vec3(0, 1, 0), turns: 1.5, rise: 0.6, leftHanded: false),
        ]))
        _ = try body.addCage(ModelerCage.box(centre: Vec3(-2, 0.5, 0), size: Vec3(1, 1, 1)))
        return body
    }

    /// Every point of `after` is `motion` applied to the same point of
    /// `before`, in the same order.
    static func expectCarried(_ before: [Vec3], _ after: [Vec3], _ motion: ModelerMotion,
                              _ what: String, within: Double = 1e-6,
                              sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(before.count == after.count && !before.isEmpty, "\(what): \(before.count) vs \(after.count) points",
                sourceLocation: sourceLocation)
        let worst = zip(before, after).map { (motion.apply($0) - $1).length }.max() ?? 0
        #expect(worst < within, "\(what) is \(worst) m from where it should be", sourceLocation: sourceLocation)
    }

    /// The least and greatest corners of the box round `points`.
    static func box(_ points: [Vec3]) -> [Vec3] {
        guard let first = points.first else { return [] }
        var lo = first, hi = first
        for p in points {
            lo = Vec3(min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z))
            hi = Vec3(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z))
        }
        return [lo, hi]
    }

    static func meshes(_ body: ModelerBody) throws -> (sweep: [Vec3], path: [Vec3], cage: [Vec3]) {
        let sweep = try #require(body.sweeps?.values.first)
        let path = try #require(body.paths?.values.first)
        let cage = try #require(body.cages?.values.first)
        return (try sweep.mesh().positions, path.joints(detail: .standard).points, try cage.mesh(level: 2).positions)
    }

    static let motions: [(String, ModelerMotion)] = [
        ("a move", .move(Vec3(0.3, 0.1, -2))),
        ("a turn about the up axis", .rotate(centre: Vec3(1, 0, 1), axis: Vec3(0, 1, 0), degrees: 37)),
        ("a tip about a level axis", .rotate(centre: Vec3(0.5, 0, 0), axis: Vec3(1, 0, 0.4), degrees: 52)),
        ("a scale the same every way", .scale(centre: Vec3(0.2, 0, 0.1), factors: Vec3(1.5, 1.5, 1.5))),
    ]

    @Test("Sweeps, paths and smooth objects go with the part", arguments: 0..<motions.count)
    func everythingFollows(_ index: Int) throws {
        let (name, motion) = Self.motions[index]
        let body = try Self.body()
        var moved = body
        try moved.moveWhole(motion)
        let before = try Self.meshes(body), after = try Self.meshes(moved)
        if case .scale = motion {
            // Grown, the rail is cut into more pieces: its box grows exactly.
            Self.expectCarried(Self.box(before.sweep), Self.box(after.sweep), motion, "\(name): the rail's box",
                               within: 1e-4)
        } else {
            Self.expectCarried(before.sweep, after.sweep, motion, "\(name): the rail")
        }
        Self.expectCarried(before.path, after.path, motion, "\(name): the path")
        Self.expectCarried(before.cage, after.cage, motion, "\(name): the smooth object")
    }

    @Test("A level rail turned about the up axis is carried exactly")
    func levelRailTurns() throws {
        var body = ModelerBody()
        _ = try body.addSweep(Self.rail(hold: .level))
        var moved = body
        let turn = ModelerMotion.rotate(centre: .zero, axis: Vec3(0, 1, 0), degrees: -70)
        try moved.moveWhole(turn)
        Self.expectCarried(try #require(body.sweeps?.values.first).mesh().positions,
                           try #require(moved.sweeps?.values.first).mesh().positions, turn, "the level rail")
    }

    @Test("A stretch that would make a round rail oval is refused and changes nothing")
    func ovalStretchRefused() throws {
        var body = try Self.body()
        let before = body
        #expect(throws: (any Error).self) {
            try body.moveWhole(.scale(centre: .zero, factors: Vec3(2, 1, 1)))
        }
        #expect(body == before)
    }

    @Test("A component copy standing elsewhere carries its rail there")
    func copyCarriesItsRail() throws {
        let body = try Self.body()
        let place = ModelerPartPlace(offset: Vec3(3, 0, 1), turn: 90)
        let placed = try body.placed(at: place)
        let back = try placed.unplaced(from: place)
        let a = try Self.meshes(body), b = try Self.meshes(back)
        Self.expectCarried(a.sweep, b.sweep, .move(.zero), "the rail taken back")
        Self.expectCarried(a.cage, b.cage, .move(.zero), "the smooth object taken back")
        let there = try Self.meshes(placed).sweep
        #expect(abs((there.first ?? .zero).x - (a.sweep.first ?? .zero).x) > 0.5, "the copy's rail stayed home")
    }
}
