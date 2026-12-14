import Foundation
@testable import PhotonzCore
import Testing

/// Move, Rotate and Scale on the exact body (`ModelerTransform.swift`): what
/// is picked goes where the motion takes it, what it is joined to stretches
/// to follow and the solid stays closed; copies leave it and make it again,
/// spaced alike (x5) or dividing the move (/5).
@Suite("Modeler move, rotate and scale")
struct ModelerTransformTests {

    /// A 2 by 2 floor pulled up 1: x and z from -1 to 1, y from 0 to 1.
    static func block() throws -> ModelerBody {
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: Vec3(0, 0, 0), width: 2, height: 2), on: nil),
                      .pushPull(.last, by: 1, newFace: false)])
        return body
    }

    static func face(_ body: ModelerBody, facing n: Vec3, through p: Vec3) -> Int? {
        body.faces.keys.sorted().first { fid in
            guard case .plane(let q)? = body.faces[fid]?.surface else { return false }
            return q.normal.dot(n) > 0.999 && abs(q.distance(to: p)) < 1e-9
        }
    }

    static func top(_ body: ModelerBody) -> Int? { face(body, facing: Vec3(0, 1, 0), through: Vec3(0, 1, 0)) }

    static func edge(_ body: ModelerBody, from a: Vec3, to b: Vec3) -> Int? {
        body.edges.keys.sorted().first { id in
            guard let e = body.edges[id] else { return false }
            let p = body.position(e.start), q = body.position(e.end)
            return ((p - a).length < 1e-9 && (q - b).length < 1e-9) || ((p - b).length < 1e-9 && (q - a).length < 1e-9)
        }
    }

    static func everything(_ body: ModelerBody) -> [ModelerPick] { body.faces.keys.sorted().map { .face($0) } }

    static func near(_ a: Double, _ b: Double, _ tol: Double = 1e-6) -> Bool { abs(a - b) < tol }

    // MARK: Moving

    @Test("A whole solid moves whole: same volume, every corner shifted")
    func wholeSolidMoves() throws {
        var body = try Self.block()
        try body.transform(Self.everything(body), .move(Vec3(3, 0, 1)))
        #expect(body.check().isEmpty)
        #expect(Self.near(body.volume(), 4))
        let (lo, hi) = try #require(body.bounds())
        #expect(Self.near(lo.x, 2) && Self.near(hi.x, 4) && Self.near(lo.z, 0) && Self.near(hi.z, 2))
    }

    @Test("Lifting the top face stretches the sides: the box grows taller and stays closed")
    func topFaceLifts() throws {
        var body = try Self.block()
        let top = try #require(Self.top(body))
        try body.transform([.face(top)], .move(Vec3(0, 0.5, 0)))
        #expect(body.check().isEmpty)
        #expect(Self.near(body.volume(), 6))
        #expect(body.components().allSatisfy { $0.closed })
    }

    @Test("Sliding the top face sideways leans the box: the volume is kept")
    func topFaceSlides() throws {
        var body = try Self.block()
        let top = try #require(Self.top(body))
        try body.transform([.face(top)], .move(Vec3(0.7, 0, 0)))
        #expect(body.check().isEmpty)
        #expect(Self.near(body.volume(), 4))
    }

    @Test("Lifting one top edge tilts the top into a slope, a lean-to roof")
    func edgeLifts() throws {
        var body = try Self.block()
        let front = try #require(Self.edge(body, from: Vec3(-1, 1, 1), to: Vec3(1, 1, 1)))
        try body.transform([.edge(front)], .move(Vec3(0, 1, 0)))
        #expect(body.check().isEmpty)
        // Cross-section (z, y): (-1,0) (1,0) (1,2) (-1,1), area 3, 2 deep.
        #expect(Self.near(body.volume(), 6))
    }

    @Test("A corner lifted alone would bend the faces round it, so nothing moves")
    func cornerAloneRefuses() throws {
        var body = try Self.block()
        let before = body
        let corner = try #require(body.vertices.first { (_, v) in (v.position - Vec3(1, 1, 1)).length < 1e-9 }?.key)
        #expect(throws: ModelerError.wouldBend) { try body.transform([.vertex(corner)], .move(Vec3(0, 0.3, 0))) }
        #expect(body == before)
    }

    @Test("A move of nothing, or with nothing picked, is refused")
    func nothingRefused() throws {
        var body = try Self.block()
        let top = try #require(Self.top(body))
        #expect(throws: ModelerError.zeroDistance) { try body.transform([.face(top)], .move(.zero)) }
        #expect(throws: ModelerError.nothingPicked) { try body.transform([], .move(Vec3(1, 0, 0))) }
    }

    @Test("Pushing the top below the floor would turn the box inside out, so nothing moves")
    func insideOutRefused() throws {
        var body = try Self.block()
        let before = body
        let top = try #require(Self.top(body))
        #expect(throws: (any Error).self) { try body.transform([.face(top)], .move(Vec3(0, -1.5, 0))) }
        #expect(body == before)
    }

    @Test("A window drawn on a wall slides along it, the wall's hole with it")
    func windowSlidesAlongTheWall() throws {
        var body = try Self.block()
        let front = try #require(Self.face(body, facing: Vec3(0, 0, 1), through: Vec3(0, 0, 1)))
        let window = try body.draw(.polygon([Vec3(-0.8, 0.3, 1), Vec3(-0.4, 0.3, 1), Vec3(-0.4, 0.7, 1), Vec3(-0.8, 0.7, 1)]),
                                   on: .face(front))
        try body.transform([.face(window)], .move(Vec3(0.9, 0, 0)))
        #expect(body.check().isEmpty)
        #expect(Self.near(body.area(of: window), 0.16))
        #expect(Self.near(body.area(of: front), 2 - 0.16))
        let (lo, hi) = try #require(body.outline(of: window).map { pts in
            (pts.map(\.x).min() ?? 0, pts.map(\.x).max() ?? 0)
        })
        #expect(Self.near(lo, 0.1) && Self.near(hi, 0.5))
        // Past the wall's edge: refused, nothing moved.
        let before = body
        #expect(throws: (any Error).self) { try body.transform([.face(window)], .move(Vec3(1, 0, 0))) }
        #expect(body == before)
    }

    @Test("A cylinder's top lifts along its axis; slid sideways it would shear its round side, so it refuses")
    func cylinderTop() throws {
        var body = ModelerBody()
        try body.run([.draw(.circle(center: .zero, radius: 0.5), on: nil), .pushPull(.last, by: 1, newFace: false)])
        let top = try #require(Self.top(body))
        try body.transform([.face(top)], .move(Vec3(0, 1, 0)))
        #expect(body.check().isEmpty)
        #expect(abs(body.volume(detail: .standard) / (.pi * 0.25 * 2) - 1) < 2e-3)
        let before = body
        #expect(throws: ModelerError.wouldBend) { try body.transform([.face(top)], .move(Vec3(0.2, 0, 0))) }
        #expect(body == before)
    }

    // MARK: Rotating and scaling

    @Test("A whole solid turns about an upright: a quarter turn swaps its width and depth")
    func wholeSolidTurns() throws {
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: Vec3(1, 0, 0), width: 2, height: 1), on: nil),
                      .pushPull(.last, by: 1, newFace: false)])
        try body.transform(Self.everything(body), .rotate(centre: Vec3(0, 0, 0), axis: Vec3(0, 1, 0), degrees: 90))
        #expect(body.check().isEmpty)
        #expect(Self.near(body.volume(), 2))
        let (lo, hi) = try #require(body.bounds())
        #expect(Self.near(hi.x - lo.x, 1) && Self.near(hi.z - lo.z, 2))
        #expect(Self.near(lo.z, -2) && Self.near(hi.z, 0))
    }

    @Test("Turning only the top face would twist the sides, so nothing moves")
    func topTurnsOnItself() throws {
        var body = try Self.block()
        let top = try #require(Self.top(body))
        // Each side would have to twist: refused, nothing moved.
        let before = body
        #expect(throws: (any Error).self) {
            try body.transform([.face(top)], .rotate(centre: Vec3(0, 1, 0), axis: Vec3(0, 1, 0), degrees: 30))
        }
        #expect(body == before)
    }

    @Test("A whole solid scaled by 2 about its foot is eight times the volume and still stands on the ground")
    func wholeSolidScales() throws {
        var body = try Self.block()
        try body.transform(Self.everything(body), .scale(centre: .zero, factors: Vec3(2, 2, 2)))
        #expect(body.check().isEmpty)
        #expect(Self.near(body.volume(), 32))
        let (lo, _) = try #require(body.bounds())
        #expect(Self.near(lo.y, 0))
    }

    @Test("Scaling only the top face makes a tapered block, a plinth")
    func topScales() throws {
        var body = try Self.block()
        let top = try #require(Self.top(body))
        try body.transform([.face(top)], .scale(centre: Vec3(0, 1, 0), factors: Vec3(0.5, 1, 0.5)))
        #expect(body.check().isEmpty)
        // A frustum from 2 by 2 to 1 by 1, 1 high: (4 + 1 + 2) / 3.
        #expect(Self.near(body.volume(), 7.0 / 3.0))
    }

    @Test("A cylinder scaled alike stays a true cylinder; stretched one way across it, it would be an oval, so it refuses")
    func cylinderScales() throws {
        var body = ModelerBody()
        try body.run([.draw(.circle(center: .zero, radius: 0.5), on: nil), .pushPull(.last, by: 1, newFace: false)])
        var grown = body
        try grown.transform(Self.everything(grown), .scale(centre: .zero, factors: Vec3(2, 2, 2)))
        #expect(grown.check().isEmpty)
        #expect(abs(grown.volume(detail: .standard) / (.pi * 0.25 * 8) - 1) < 2e-3)
        var taller = body
        try taller.transform(Self.everything(taller), .scale(centre: .zero, factors: Vec3(1, 3, 1)))
        #expect(taller.check().isEmpty)
        #expect(abs(taller.volume(detail: .standard) / (.pi * 0.25 * 3) - 1) < 2e-3)
        let before = body
        #expect(throws: ModelerError.wouldBend) {
            try body.transform(Self.everything(body), .scale(centre: .zero, factors: Vec3(2, 1, 1)))
        }
        #expect(body == before)
    }

    // MARK: Copies

    static func wall() throws -> (ModelerBody, front: Int, window: Int) {
        var body = ModelerBody()
        // A wall 6 wide, 3 high, 0.3 thick, its front at z = 0.15.
        try body.run([.draw(.rectangle(center: Vec3(0, 0, 0), width: 6, height: 0.3), on: nil),
                      .pushPull(.last, by: 3, newFace: false)])
        let front = try #require(Self.face(body, facing: Vec3(0, 0, 1), through: Vec3(0, 0, 0.15)))
        let window = try body.draw(.polygon([Vec3(-2.6, 1, 0.15), Vec3(-2, 1, 0.15), Vec3(-2, 2, 0.15), Vec3(-2.6, 2, 0.15)]),
                                   on: .face(front))
        return (body, front, window)
    }

    @Test("A window copied along the wall five times (x5): five more windows cut into the wall, spaced alike")
    func windowArray() throws {
        var (body, front, window) = try Self.wall()
        let picks: [ModelerPick] = [.face(window)] + ModelerPickFacts.edges(of: window, in: body).sorted().map { .edge($0) }
        let made = try body.copy(picks, .move(Vec3(1, 0, 0)), shares: [1, 2, 3, 4, 5])
        #expect(made.count == 5)
        #expect(body.check().isEmpty)
        for id in made { #expect(Self.near(body.area(of: id), 0.6)) }
        #expect(Self.near(body.area(of: front), 18 - 6 * 0.6))
        let lefts = made.compactMap { body.outline(of: $0)?.map(\.x).min() }.sorted()
        #expect(zip(lefts, [-1.6, -0.6, 0.4, 1.4, 2.4]).allSatisfy { Self.near($0, $1) })
        #expect(Self.near(body.volume(), 6 * 0.3 * 3))
    }

    @Test("Dividing a copy (/4) spaces four between the window and where the copy went")
    func windowDivided() throws {
        var (body, _, window) = try Self.wall()
        let made = try body.copy([.face(window)], .move(Vec3(4, 0, 0)), shares: [0.25, 0.5, 0.75, 1])
        #expect(made.count == 4)
        #expect(body.check().isEmpty)
        let lefts = made.compactMap { body.outline(of: $0)?.map(\.x).min() }.sorted()
        #expect(zip(lefts, [-1.6, -0.6, 0.4, 1.4]).allSatisfy { Self.near($0, $1) })
    }

    @Test("A whole solid copied three times along x: four closed solids, four times the volume")
    func solidArray() throws {
        var body = try Self.block()
        try body.copy(Self.everything(body), .move(Vec3(3, 0, 0)), shares: [1, 2, 3])
        #expect(body.check().isEmpty)
        #expect(Self.near(body.volume(), 16))
        #expect(body.components().count == 4 && body.components().allSatisfy { $0.closed })
    }

    @Test("A post copied round a centre (a polar array) keeps every copy upright and whole")
    func polarArray() throws {
        var body = ModelerBody()
        try body.run([.draw(.circle(center: Vec3(2, 0, 0), radius: 0.2), on: nil), .pushPull(.last, by: 1, newFace: false)])
        try body.copy(Self.everything(body), .rotate(centre: .zero, axis: Vec3(0, 1, 0), degrees: 90), shares: [1, 2, 3])
        #expect(body.check().isEmpty)
        #expect(body.components().count == 4)
        #expect(abs(body.volume(detail: .standard) / (4 * .pi * 0.04) - 1) < 2e-3)
    }

    @Test("Edges alone are not copied: a copy needs a face")
    func edgesAloneNotCopied() throws {
        var body = try Self.block()
        let e = try #require(body.edges.keys.sorted().first)
        #expect(throws: ModelerError.nothingPicked) { try body.copy([.edge(e)], .move(Vec3(1, 0, 0)), shares: [1]) }
    }

    @Test("Moves and copies run as model steps, all or none")
    func asSteps() throws {
        var body = try Self.block()
        let top = try #require(Self.top(body))
        try body.run([.transform([.face(top)], .move(Vec3(0, 1, 0))),
                      .transform(Self.everything(body), .move(Vec3(3, 0, 0)), copies: [1])])
        // 2 by 2 by 2, then a copy of it.
        #expect(Self.near(body.volume(), 16))
        let before = body
        #expect(throws: ModelerStepFailure.self) {
            try body.run([.transform([.face(top)], .move(Vec3(0, 1, 0))), .transform([], .move(Vec3(1, 0, 0)))])
        }
        #expect(body == before)
    }

    @Test("A motion's share: half a move, three turns, a scale to the power")
    func motionShares() {
        #expect(ModelerMotion.move(Vec3(2, 0, 0)).times(0.5) == .move(Vec3(1, 0, 0)))
        #expect(ModelerMotion.rotate(centre: .zero, axis: Vec3(0, 1, 0), degrees: 15).times(3)
            == .rotate(centre: .zero, axis: Vec3(0, 1, 0), degrees: 45))
        let p = ModelerMotion.rotate(centre: .zero, axis: Vec3(0, 1, 0), degrees: 90).apply(Vec3(1, 0, 0))
        #expect((p - Vec3(0, 0, -1)).length < 1e-12)
    }
}
