import Foundation
import Testing
@testable import PhotonzCore

/// Regions: painted onto a sculpt, shown alone or hidden while it is worked
/// on, masked in one go.
struct SculptRegionsTests {

    static let ball = SculptBrushMarksTests.ball, R = SculptBrushMarksTests.ballRadius
    static let front = Vec3(0, 0, R), back = Vec3(0, 0, -R)

    static func stroke(_ brush: SculptBrush, _ path: [Vec3], radius: Double = 0.05, region: Int? = nil, invert: Bool = false) -> SculptStroke {
        var s = SculptStroke(brush: brush, path: path, radius: radius, strength: 1, invert: invert, symmetry: [])
        s.shape.region = region
        return s
    }

    /// The ball with its front cap region 1 and its back cap region 2.
    static let parted: SculptMesh = {
        (try? ball.stroked(stroke(.region, [front]), detail: 0.008).stroked(stroke(.region, [back]), detail: 0.008)) ?? ball
    }()

    static let fromFront = ModelerRay(origin: Vec3(0, 0, 1), direction: Vec3(0, 0, -1))

    @Test("Each stroke paints a region of its own, moves nothing, and Option takes it away")
    func paints() throws {
        let m = Self.parted
        #expect(m.regions == [1, 2] && m.region(at: Self.front) == 1 && m.region(at: Self.back) == 2 && m.region(at: Vec3(0, Self.R, 0)) == 0)
        for p in m.positions { #expect(abs(sculptLength(p) - Float(Self.R)) < 0.0009) }
        #expect(m.quality.closed && m.quality.smallestAngle >= 15, "\(m.quality.smallestAngle)")
        let more = try m.stroked(Self.stroke(.region, [Vec3(Self.R, 0, 0)], region: 1), detail: 0.008)
        #expect(more.regions == [1, 2] && more.region(at: Vec3(Self.R, 0, 0)) == 1)
        let less = try m.stroked(Self.stroke(.region, [Self.front], radius: 0.08, invert: true), detail: 0.008)
        #expect(less.regions == [2])
        let none = try less.stroked(Self.stroke(.region, [Self.back], radius: 0.08, invert: true), detail: 0.008)
        #expect(none.region == nil, "with nothing painted there are none")
    }

    @Test("A region's edge is a line, not teeth the size of the triangles")
    func straightEdge() throws {
        let r = 0.03, R = SculptBrushMarksTests.ballRadius
        let path = (0...12).map { i -> Vec3 in
            let a = (Double(i) / 12 - 0.5) * 1.2
            return Vec3(R * sin(a), 0, R * cos(a))
        }
        let m = try SculptBrushMarksTests.ball.stroked(Self.stroke(.region, path, radius: r), detail: 0.008)
        let at = try #require(m.region)
        // The points whose neighbours are across the edge, over the middle.
        var edge: [Double] = []
        for t in m.triangles {
            let c = [Int(t.x), Int(t.y), Int(t.z)]
            guard Set(c.map { at[$0] }).count == 2 else { continue }
            for i in c where at[i] > 0 && m.positions[i].y > 0 && abs(m.positions[i].x) < 0.03 && m.positions[i].z > 0 { edge.append(Double(m.positions[i].y)) }
        }
        let spread = ((edge.max() ?? 1) - (edge.min() ?? 0)) / r
        print("[regions] edge wanders \(spread) of the brush's radius over \(edge.count) places")
        #expect(edge.count > 20 && spread < 0.13, "\(spread)")
    }

    @Test("What it is said to have is how much surface it covers, however fine its triangles are")
    func shareIsArea() throws {
        // One cap painted on a ball. How much of a ball a cap has goes by the
        // square of how far its rim is from its middle.
        let m = try Self.ball.stroked(Self.stroke(.region, [Self.front], radius: 0.04), detail: 0.008)
        let which = try #require(m.region)
        let rim = m.positions.indices.filter { which[$0] == 1 }.map { Double(sculptLength(m.positions[$0] - SIMD3(0, 0, Float(Self.R)))) }.max() ?? 0
        let real = rim * rim / (4 * Self.R * Self.R)
        #expect(abs(m.share(of: 1) - real) < real * 0.1, "\(m.share(of: 1)) of \(real)")
        #expect(abs(m.regionShares.reduce(0) { $0 + $1.share } - 1) < 1e-6 && m.regionShares.map(\.id) == [0, 1])
        #expect(Self.ball.share(of: 0) == 1 && Self.ball.share(of: 1) == 0 && Self.ball.regionShares.isEmpty)
    }

    @Test("Its edge is as clean as the mask's: no triangle along it longer than the brush cuts")
    func cleanEdge() {
        let m = Self.parted
        for t in m.triangles {
            let c = [t.x, t.y, t.z].map(Int.init)
            guard Set(c.map { m.region![$0] }).count > 1 else { continue }
            for (a, b) in [(0, 1), (1, 2), (2, 0)] { #expect(sculptLength(m.positions[c[a]] - m.positions[c[b]]) < 0.0125) }
        }
    }

    @Test("A hidden region is gone from the hand: a ray goes through it and no brush moves it")
    func hides() throws {
        let m = try Self.parted.parted(.hide(1))
        #expect(m.isHidden(1) && !m.isHidden(2) && m.hiddenTriangles.contains(true))
        let live = SculptLive(m, detail: 0.008)
        #expect(live.hit(Self.fromFront) == nil, "the far side faces away, so nothing is met")
        #expect(live.hit(ModelerRay(origin: Vec3(0, 0, -1), direction: Vec3(0, 0, 1))) != nil)
        // Every brush across its middle, the mask and the regions too.
        for brush in [SculptBrush.draw, .inflate, .smooth, .grab, .mask, .region] {
            let path = brush == .grab ? [Self.front, Self.front * 1.3] : [Self.front]
            let after = try m.stroked(Self.stroke(brush, path, radius: 0.03), detail: 0.008)
            #expect(abs(after.volume - m.volume) < 1e-7 && after.mask == nil && after.regions == [1, 2], "\(brush)")
            #expect(after.hidden == [1])
        }
        // What is handed out to be drawn leaves it out.
        let drawn = live.everything().triangles
        #expect(drawn.filter { $0.corners == .zero }.count == m.hiddenTriangles.filter { $0 }.count)
    }

    @Test("Beside what is hidden a stroke pushes only what is seen, and the surface stays whole")
    func edgeOfHidden() throws {
        let m = try Self.parted.parted(.only(0))
        #expect(m.hidden == [1, 2])
        let at = Vec3(0.055, 0, 0.0835)
        let after = try m.stroked(Self.stroke(.draw, [at], radius: 0.03), detail: 0.008)
        #expect(after.volume > m.volume + 1e-7 && after.quality.closed && after.quality.smallestAngle >= 14, "\(after.quality.smallestAngle)")
        let shown = try after.parted(.showAll)
        #expect(shown.hidden == nil && shown.regions == [1, 2])
        let hit = try #require(shown.hit(Self.fromFront))
        #expect(abs(hit.point.z - Self.R) < 0.0005)
    }

    @Test("A region is masked in one go, and a mask becomes a region")
    func masks() throws {
        let m = try Self.parted.parted(.mask(1))
        #expect(m.isCovered(at: Self.front) && !m.isCovered(at: Self.back))
        let r = try SculptMaskTests.masked().parted(.fromMask)
        #expect(r.regions == [1] && r.region(at: Self.front) == 1)
        #expect(throws: SculptError.self) { try Self.ball.parted(.fromMask) }
        #expect(throws: SculptError.self) { try Self.ball.parted(.hide(1)) }
        #expect(throws: SculptError.self) { try Self.parted.parted(.hide(7)) }
        let two = try Self.parted.parted(.hide(1)).parted(.hide(2))
        #expect(throws: SculptError.self) { try two.parted(.hide(0)) }
        #expect(try Self.parted.parted(.clear).region == nil)
    }

    @Test("They are kept in the file, follow a slice and a move, and an old file has none")
    func kept() throws {
        let m = try Self.parted.parted(.hide(2))
        #expect(try JSONDecoder().decode(SculptMesh.self, from: JSONEncoder().encode(m)) == m)
        #expect(String(data: try JSONEncoder().encode(Self.ball), encoding: .utf8)?.contains("region") == false)
        let cut = try Self.parted.sliced(SculptCut(path: [Vec3(-1, -0.05, 0), Vec3(1, -0.05, 0)], through: Vec3(0, 0, -1)), detail: 0.008)
        #expect(cut.regions == [1, 2] && cut.region?.count == cut.positions.count && cut.region(at: Self.front) == 1)
        #expect(m.moved(.move(Vec3(1, 0, 0))).regions == [1, 2])
    }

    @Test("By hand: a new region on bare skin, the one under the press on a region")
    func byHand() throws {
        let live = SculptLive(Self.parted, detail: 0.008)
        try live.begin(Self.stroke(.region, [], radius: 0.02), at: Vec3(Self.R, 0, 0))
        _ = try live.end()
        #expect(live.mesh.regions == [1, 2, 3])
        try live.begin(Self.stroke(.region, [], radius: 0.02), at: Self.front)
        _ = live.move(to: Vec3(0, 0.07, 0.0714))
        _ = try live.end()
        #expect(live.mesh.regions == [1, 2, 3] && live.mesh.region(at: Vec3(0, 0.07, 0.0714)) == 1)
    }

    @Test("The model's steps: painted, hidden, no slice through what is out of sight, told to an agent")
    func steps() throws {
        var body = ModelerBody()
        try body.run([.sculpt(.skeleton([SculptBall(center: .zero, radius: 0.1, parent: nil)], mirror: false, detail: 0.008, on: nil)),
                      .sculpt(.stroke(Self.stroke(.region, [Self.front]), on: .last)), .sculpt(.region(.hide(1), on: .last))])
        let read = try #require(ModelerRead.sculpts(body)?.first)
        #expect(read.regions?.map(\.id) == [0, 1] && read.regions?.last?.hidden == true)
        #expect(throws: ModelerStepFailure.self) {
            try body.run([.sculpt(.slice(SculptCut(path: [Vec3(-1, 0, 0), Vec3(1, 0, 0)], through: Vec3(0, 0, -1)), mirror: false, on: .last))])
        }
        #expect(ModelerStep.sculpt(.region(.showAll, on: .last)).isBrushed, "the picture is the same")
    }
}
