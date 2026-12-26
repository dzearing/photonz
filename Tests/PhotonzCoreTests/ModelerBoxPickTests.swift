import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// Picking by a box in the modelling view (`ModelerPicking.box`), as
/// SketchUp's Select does: a box dragged left to right picks only what lies
/// wholly inside it, right to left everything it touches. It follows the pick
/// mode, and Shift adds, Command takes away, both together toggle.
struct ModelerBoxPickTests {

    static let size = CGSize(width: 1000, height: 700)

    static func camera(_ body: ModelerBody) throws -> ModelerCamera {
        let (lo, hi) = try #require(body.bounds())
        return .framing(lo, hi)
    }

    /// The box round these model points as the camera shows them, grown by
    /// `margin` points.
    static func box(round points: [Vec3], _ camera: ModelerCamera, margin: CGFloat = 3) throws -> CGRect {
        let seen = try points.map { try #require(camera.project($0, in: size)) }
        let xs = seen.map(\.x), ys = seen.map(\.y)
        let lo = CGPoint(x: try #require(xs.min()), y: try #require(ys.min()))
        let hi = CGPoint(x: try #require(xs.max()), y: try #require(ys.max()))
        return CGRect(x: lo.x, y: lo.y, width: hi.x - lo.x, height: hi.y - lo.y).insetBy(dx: -margin, dy: -margin)
    }

    static let topCorners = [Vec3(-1, 1, -1), Vec3(1, 1, -1), Vec3(1, 1, 1), Vec3(-1, 1, 1)]
    static let allCorners = topCorners + topCorners.map { Vec3($0.x, 0, $0.z) }

    static func faces(_ picks: [ModelerPick]) -> Set<Int> {
        Set(picks.compactMap { if case .face(let f) = $0 { f } else { nil } })
    }

    static func edges(_ picks: [ModelerPick]) -> Set<Int> {
        Set(picks.compactMap { if case .edge(let e) = $0 { e } else { nil } })
    }

    @Test("Left to right is a window and right to left a crossing, as SketchUp's Select")
    func direction() {
        #expect(ModelerBoxPick(from: CGPoint(x: 10, y: 50), to: CGPoint(x: 90, y: 5)) == .window)
        #expect(ModelerBoxPick(from: CGPoint(x: 90, y: 5), to: CGPoint(x: 10, y: 50)) == .crossing)
    }

    @Test("A window round the whole block picks its 6 faces and 12 edges; with no pick mode faces come before edges")
    func windowRoundEverything() throws {
        let body = try ModelerPickingTests.block()
        let camera = try Self.camera(body)
        let rect = try Self.box(round: Self.allCorners, camera)
        let picks = ModelerPicking.box(rect, .window, mode: nil, camera: camera, size: Self.size, in: body)
        #expect(Self.faces(picks).count == 6)
        #expect(Self.edges(picks).count == 12)
        #expect(picks.count == 18)
        if case .face? = picks.first {} else { Issue.record("faces first: \(picks)") }
    }

    @Test("A window round the top picks the top and its four edges, and the one edge behind it that lies wholly inside too (SketchUp picks hidden things), never one it only crosses")
    func windowRoundTheTop() throws {
        let body = try ModelerPickingTests.block()
        let camera = try Self.camera(body)
        let top = try ModelerPickingTests.face(body, normal: Vec3(0, 1, 0))
        let rect = try Self.box(round: Self.topCorners, camera)
        let picks = ModelerPicking.box(rect, .window, mode: nil, camera: camera, size: Self.size, in: body)
        #expect(Self.faces(picks) == [top])
        let topEdges = ModelerPickFacts.edges(of: top, in: body)
        #expect(Self.edges(picks).isSuperset(of: topEdges))
        // From the starting angle the back corner's upright stands behind
        // the top, inside its outline; every other upright reaches below it.
        let back = try ModelerPickingTests.edge(body, from: Vec3(-1, 0, -1), to: Vec3(-1, 1, -1))
        #expect(Self.edges(picks).subtracting(topEdges) == [back])
    }

    @Test("A small box inside the top: a crossing picks the top it lies on and the wall behind it, a window picks nothing")
    func boxInsideAFace() throws {
        let body = try ModelerPickingTests.block()
        let camera = try Self.camera(body)
        let top = try ModelerPickingTests.face(body, normal: Vec3(0, 1, 0))
        let c = try #require(camera.project(Vec3(0, 1, 0), in: Self.size))
        let rect = CGRect(x: c.x - 4, y: c.y - 4, width: 8, height: 8)
        let crossing = ModelerPicking.box(rect, .crossing, mode: nil, camera: camera, size: Self.size, in: body)
        #expect(crossing.first == .face(top) || crossing.last == .face(top))
        #expect(crossing.count == 2, "the top, and the one wall its middle is in front of: \(crossing)")
        // Its projection matches the camera's own.
        let projector = ModelerPicking.BoxProjector(camera: camera, size: Self.size)
        let p = Vec3(0.3, 1, -0.2)
        #expect(projector.project(p) == camera.project(p, in: Self.size))
        #expect(ModelerPicking.box(rect, .window, mode: nil, camera: camera, size: Self.size, in: body).isEmpty)
    }

    @Test("A crossing over the middle of an edge picks the edge and both faces it bounds")
    func crossingOverAnEdge() throws {
        let body = try ModelerPickingTests.block()
        let camera = try Self.camera(body)
        let edge = try ModelerPickingTests.edge(body, from: Vec3(-1, 1, 1), to: Vec3(1, 1, 1))
        let top = try ModelerPickingTests.face(body, normal: Vec3(0, 1, 0))
        let front = try ModelerPickingTests.face(body, normal: Vec3(0, 0, 1))
        let c = try #require(camera.project(Vec3(0, 1, 1), in: Self.size))
        let rect = CGRect(x: c.x - 3, y: c.y - 3, width: 6, height: 6)
        let picks = ModelerPicking.box(rect, .crossing, mode: nil, camera: camera, size: Self.size, in: body)
        #expect(Self.faces(picks).isSuperset(of: [top, front]))
        let side = try ModelerPickingTests.face(body, normal: Vec3(1, 0, 0))
        #expect(!Self.faces(picks).contains(side))
        #expect(Self.edges(picks) == [edge])
    }

    @Test("A box follows the pick mode: points, edges or faces only")
    func followsThePickMode() throws {
        let body = try ModelerPickingTests.block()
        let camera = try Self.camera(body)
        let top = try ModelerPickingTests.face(body, normal: Vec3(0, 1, 0))
        let rect = try Self.box(round: Self.topCorners, camera)
        let points = ModelerPicking.box(rect, .window, mode: .vertex, camera: camera, size: Self.size, in: body)
        let corners = try Set((Self.topCorners + [Vec3(-1, 0, -1)]).map { try ModelerPickingTests.vertex(body, $0) })
        #expect(Set(points) == Set(corners.map { ModelerPick.vertex($0) }))
        #expect(points.count == 5)
        let edges = ModelerPicking.box(rect, .window, mode: .edge, camera: camera, size: Self.size, in: body)
        #expect(Self.edges(edges).isSuperset(of: ModelerPickFacts.edges(of: top, in: body)))
        #expect(edges.count == 5)
        #expect(Self.faces(edges).isEmpty)
        #expect(ModelerPicking.box(rect, .window, mode: .face, camera: camera, size: Self.size, in: body) == [.face(top)])
    }

    @Test("A box on empty ground picks nothing, and a box that misses the model picks nothing either way")
    func emptyBox() throws {
        let body = try ModelerPickingTests.block()
        let camera = try Self.camera(body)
        let rect = CGRect(x: 2, y: 2, width: 20, height: 20)
        #expect(ModelerPicking.box(rect, .window, mode: nil, camera: camera, size: Self.size, in: body).isEmpty)
        #expect(ModelerPicking.box(rect, .crossing, mode: nil, camera: camera, size: Self.size, in: body).isEmpty)
    }

    @Test("A face partly behind the eye is never wholly inside a window")
    func behindTheEye() throws {
        let body = try ModelerPickingTests.block()
        // Standing inside the block, looking at its back wall.
        let camera = ModelerCamera(target: Vec3(0, 0.5, -0.9), yaw: 0, pitch: 0, distance: 1.5)
        let rect = CGRect(x: -1e5, y: -1e5, width: 2e5, height: 2e5)
        let picks = ModelerPicking.box(rect, .window, mode: .face, camera: camera, size: Self.size, in: body)
        let back = try ModelerPickingTests.face(body, normal: Vec3(0, 0, -1))
        #expect(picks == [.face(back)])
    }

    @Test("Shift and Command together toggle: what was picked goes, what was not comes in")
    func toggle() {
        let before: [ModelerPick] = [.face(1), .edge(2)]
        #expect(ModelerPicking.apply([ModelerSeen(.edge(2)), ModelerSeen(.edge(3))], to: before, parts: [:], .toggle).picks == [.face(1), .edge(3)])
    }

    @Test("The session's box pick changes the pick it started from, by Shift, Command or both, and only with Select")
    func sessionBox() throws {
        let body = try ModelerPickingTests.block()
        var session = ModelerSession(body: body)
        session.camera = try Self.camera(body)
        let top = try ModelerPickingTests.face(body, normal: Vec3(0, 1, 0))
        let rect = try Self.box(round: Self.topCorners, session.camera)
        let from = CGPoint(x: rect.minX, y: rect.minY), to = CGPoint(x: rect.maxX, y: rect.maxY)
        session.pickBox(from: from, to: to, camera: session.camera, size: Self.size, .replace, over: [])
        let base = session.picks
        #expect(base == ModelerPicking.box(rect, .window, mode: nil, camera: session.camera, size: Self.size, in: body))
        #expect(base.first == .face(top))
        // A second box over the same place: Command takes it all away again.
        session.pickBox(from: from, to: to, camera: session.camera, size: Self.size, .remove, over: base)
        #expect(session.picks.isEmpty)
        // Growing and shrinking the box live is always against where it began.
        session.pickBox(from: from, to: CGPoint(x: from.x + 1, y: from.y + 1), camera: session.camera, size: Self.size,
                        .add, over: base)
        #expect(session.picks == base)
        session.pickBox(from: from, to: to, camera: session.camera, size: Self.size, .toggle, over: [.face(99), base[0]])
        #expect(session.picks == [.face(99)] + base.dropFirst())
        let toggled = session.picks
        session.setTool(.line)
        session.pickBox(from: from, to: to, camera: session.camera, size: Self.size, .replace, over: [])
        #expect(session.picks == toggled, "only Select picks")
    }

    @Test("Orbit is a tool of its own on O, kept out of the tool bar: how you look is the viewport's")
    func orbitTool() {
        #expect(ModelerTool.orbit.letter == "o")
        #expect(ModelerTool.orbit.help == "Orbit (O)")
        #expect(!ModelerTool.orbit.inToolBar)
        #expect(ModelerTool.allCases.filter { !$0.inToolBar } == [.orbit, .pan, .zoom])
        #expect(ModelerTool.select.detail != nil)
        for tool in ModelerTool.allCases {
            if let detail = tool.detail { #expect(detail.count <= 30, "\(tool): \(detail)") }
        }
    }
}

/// Picking by a box stays inside a frame on a big model: timed on its own,
/// against the CPU ruler (`CPUYardstick`), so a busy machine does not turn it
/// red.
@Suite("Box pick speed", .serialized)
struct ModelerBoxPickPerfTests {
    static let size = ModelerBoxPickTests.size

    /// 10,000 faces: a 50 by 50 floor of squares raised as 2,500 separate
    /// blocks would take too long to build; a grid of 100 by 100 squares
    /// drawn straight into the body is what is timed.
    static func grid(_ n: Int) -> ModelerBody {
        var body = ModelerBody()
        var ids: [Int: Int] = [:]
        func vertex(_ i: Int, _ j: Int) -> Int {
            let key = i * (n + 1) + j
            if let id = ids[key] { return id }
            let id = body.addVertex(Vec3(Double(i) * 0.1, 0, Double(j) * 0.1))
            ids[key] = id
            return id
        }
        var edgeIDs: [String: Int] = [:]
        func edge(_ a: Int, _ b: Int) -> ModelerBody.Coedge {
            let key = "\(min(a, b))-\(max(a, b))"
            if let id = edgeIDs[key] { return .init(edge: id, forward: body.edges[id]?.start == a) }
            let id = body.addEdge(.line, a, b)
            edgeIDs[key] = id
            return .init(edge: id, forward: true)
        }
        for i in 0..<n {
            for j in 0..<n {
                let a = vertex(i, j), b = vertex(i + 1, j), c = vertex(i + 1, j + 1), d = vertex(i, j + 1)
                _ = body.addFace(.plane(ModelerPlane(origin: Vec3(0, 0, 0), normal: Vec3(0, 1, 0))),
                                 [[edge(a, b), edge(b, c), edge(c, d), edge(d, a)]])
            }
        }
        return body
    }

    @Test("A box over 10,000 faces picks in under 2 ms, either way")
    func speed() throws {
        let body = Self.grid(100)
        #expect(body.faces.count == 10_000)
        let camera = try ModelerBoxPickTests.camera(body)
        let rect = CGRect(x: 100, y: 100, width: 800, height: 500)
        var count = 0
        let windowMS = CPUYardstick.calibratedMS(rounds: 5) {
            count = ModelerPicking.box(rect, .window, mode: nil, camera: camera, size: Self.size, in: body).count
        }
        let crossingMS = CPUYardstick.calibratedMS(rounds: 5) {
            count = ModelerPicking.box(rect, .crossing, mode: nil, camera: camera, size: Self.size, in: body).count
        }
        #expect(count > 1_000)
        print("Box pick over 10,000 faces: window \(String(format: "%.2f", windowMS)) ms, crossing \(String(format: "%.2f", crossingMS)) ms")
        if PerfGate.isOn {
            #expect(windowMS < 2, "window \(windowMS) ms")
            #expect(crossingMS < 2, "crossing \(crossingMS) ms")
        }
    }
}
