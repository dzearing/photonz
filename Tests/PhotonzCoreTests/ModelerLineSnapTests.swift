import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// With the Line tool, whatever corner, edge middle or edge is visibly under
/// the pointer is where the line lands, at every step of it and whatever
/// plane the line began on (the user, 2026-12-17: "i can't snap to the vertex
/// here. Usually i can"). Before, only points lying in the plane the first
/// click happened to touch were offered, and a first click on a block's bottom
/// corner touched the wall or the ground by a hair (`ModelerLineSnap.swift`).
@Suite("The line tool lands on what you can see")
struct ModelerLineSnapTests {

    static let at = CGPoint(x: 100, y: 100)
    static let eye = Vec3(-4.2, 1.9, 4.6)
    /// Where the low part's top meets the tall part's upright edge.
    static let inner = Vec3(0, 0.8, 2.3)

    static func near(_ a: Vec3, _ b: Vec3, _ tol: Double = 1e-6) -> Bool { (a - b).length <= tol }

    static func ray(_ p: Vec3, from eye: Vec3 = eye) -> ModelerRay { ModelerRay(origin: eye, direction: p - eye) }

    /// The user's model: a block 2.37 wide, tall (2) for z 0...2.3 and low
    /// (0.8) for z 2.3...4.335, all one solid.
    static func stepped() throws -> ModelerBody {
        var b = ModelerBody()
        try b.run([.draw(.polygon([Vec3(0, 0, 0), Vec3(2.37, 0, 0), Vec3(2.37, 0, 4.335), Vec3(0, 0, 4.335)]), on: nil),
                   .pushPull(.last, by: 0.8, newFace: false)])
        let top = try #require(face(b, normal: Vec3(0, 1, 0)))
        try b.run([.draw(.rectangle(center: Vec3(1.185, 0.8, 1.15), width: 2.37, height: 2.3), on: .id(top)),
                   .pushPull(.last, by: 1.2, newFace: false)])
        return b
    }

    static func face(_ body: ModelerBody, normal: Vec3) -> Int? {
        body.faces.keys.sorted().first { id in
            if case .plane(let p)? = body.faces[id]?.surface { return (p.normal - normal).length < 1e-9 }
            return false
        }
    }

    static func session(_ body: ModelerBody) -> ModelerSession {
        var s = ModelerSession(body: body)
        s.setTool(.line)
        return s
    }

    /// Clicks aiming at `p`, and lands what the click makes.
    static func click(_ s: inout ModelerSession, _ p: Vec3, from eye: Vec3 = eye) throws {
        let r = ray(p, from: eye)
        s.move(r, at: at)
        if let steps = s.press(r, at: at) {
            var body = s.body
            try body.run(steps)
            #expect(body.check().isEmpty)
            s.replaceBody(body)
        }
        _ = s.release(r, at: at)
    }

    static func line(_ s: ModelerSession) -> (from: Vec3, to: Vec3)? {
        guard case .line(_, _, let points, let to)? = s.draft, let last = points.last else { return nil }
        return (last, to)
    }

    @Test("From the tall block's bottom corner, the inner corner is an endpoint whether the first click fell on the wall or the ground",
          arguments: [Vec3(0, 0.01, 0.01), Vec3(-0.02, 0, 0)])
    func theUsersCorner(nudge: Vec3) throws {
        var s = Self.session(try Self.stepped())
        try Self.click(&s, nudge)
        #expect(Self.near(try #require(Self.line(s)).from, Vec3(0, 0, 0)))
        s.move(Self.ray(Self.inner + Vec3(0, 0.004, -0.004)), at: Self.at)
        #expect(s.inference?.kind == .endpoint)
        #expect(Self.near(try #require(Self.line(s)).to, Self.inner))
        // It lands there, dividing the wall it runs across.
        let faces = s.body.faces.count
        try Self.click(&s, Self.inner)
        #expect(s.body.faces.count == faces + 1)
        #expect(s.draft == nil)
    }

    @Test("A segment carried on from one on the ground goes up to a corner off the ground")
    func offTheCarriedPlane() throws {
        var s = Self.session(try Self.stepped())
        try Self.click(&s, Vec3(-2, 0, 1))
        try Self.click(&s, Vec3(-1, 0, 2))
        #expect(Self.near(try #require(Self.line(s)).from, Vec3(-1, 0, 2)))
        s.move(Self.ray(Self.inner), at: Self.at)
        #expect(s.inference?.kind == .endpoint)
        #expect(Self.near(try #require(Self.line(s)).to, Self.inner))
        try Self.click(&s, Self.inner)
        #expect(s.body.wires.count == 2)
        // And on again, from that corner, to one on another height.
        #expect(Self.near(try #require(Self.line(s)).from, Self.inner))
        s.move(Self.ray(Vec3(0, 2, 2.3)), at: Self.at)
        #expect(s.inference?.kind == .endpoint)
        #expect(Self.near(try #require(Self.line(s)).to, Vec3(0, 2, 2.3)))
    }

    @Test("The first click lands on a corner with the pointer a hair off the model, over nothing at all")
    func firstClickOffTheEdge() throws {
        var s = Self.session(try Self.stepped())
        let aim = Vec3(0, 2, 0) + Vec3(0, 0.01, -0.01)
        s.move(Self.ray(aim), at: Self.at)
        #expect(s.inference?.kind == .endpoint)
        #expect(Self.near(s.hoverPoint ?? .zero, Vec3(0, 2, 0)))
        try Self.click(&s, aim)
        #expect(Self.near(try #require(Self.line(s)).from, Vec3(0, 2, 0)))
    }

    @Test("Where one solid's edge meets the middle of another's face, its corner is an endpoint from any plane")
    func tJunction() throws {
        // A tall slab, and a separate low bar standing against its face.
        var b = ModelerBody()
        try b.run([.draw(.rectangle(center: Vec3(0, 0, 0), width: 4, height: 1), on: nil), .pushPull(.last, by: 2, newFace: false)])
        try b.run([.draw(.polygon([Vec3(-0.5, 0, 0.5), Vec3(-0.5, 0, 2.5), Vec3(0.5, 0, 2.5), Vec3(0.5, 0, 0.5)]), on: .air), .pushPull(.last, by: 0.6, newFace: false)])
        let eye = Vec3(-5, 3, 6)
        let corner = Vec3(-0.5, 0.6, 0.5)
        var s = Self.session(b)
        try Self.click(&s, Vec3(-3, 0, 2), from: eye)
        s.move(Self.ray(corner, from: eye), at: Self.at)
        #expect(s.inference?.kind == .endpoint)
        #expect(Self.near(try #require(Self.line(s)).to, corner))
    }

    @Test("A corner beside the line an axis runs along wins over the axis")
    func cornerBesideAnAxis() throws {
        var s = Self.session(try Self.stepped())
        s.grid = 0
        // On the ground, its green axis passing a hair beside the low part's
        // bottom corner.
        let start = Vec3(-0.03, 0, 6)
        try Self.click(&s, start, from: Vec3(-4, 3, 9))
        s.move(Self.ray(Vec3(-0.03, 0, 4.335), from: Vec3(-4, 3, 9)), at: Self.at)
        #expect(s.inference?.kind == .endpoint)
        #expect(Self.near(try #require(Self.line(s)).to, Vec3(0, 0, 4.335)))
    }

    @Test("The middle of an edge and anywhere along an edge win off the plane too, and say so")
    func middlesAndEdges() throws {
        var s = Self.session(try Self.stepped())
        try Self.click(&s, Vec3(-2, 0, 1))
        s.move(Self.ray(Vec3(0, 2, 1.15)), at: Self.at)
        #expect(s.inference?.kind == .midpoint)
        #expect(Self.near(try #require(Self.line(s)).to, Vec3(0, 2, 1.15)))
        s.move(Self.ray(Vec3(0, 2, 0.5)), at: Self.at)
        #expect(s.inference?.kind == .onEdge)
        let to = try #require(Self.line(s)).to
        #expect(abs(to.x) < 1e-9 && abs(to.y - 2) < 1e-9 && abs(to.z - 0.5) < 0.02)
    }

    @Test("A corner hidden behind the model is not offered off the plane, unless the view sees through")
    func hiddenCorners() throws {
        var s = Self.session(try Self.stepped())
        try Self.click(&s, Vec3(-2, 0, 1))
        // The tall part's far top corner behind its near wall.
        let hidden = Vec3(2.37, 0.8, 2.3)
        let low = Vec3(-4, 0.5, 1)
        s.move(Self.ray(hidden, from: low), at: Self.at)
        #expect(!Self.near(s.inference?.point ?? .zero, hidden))
        s.seesThrough = true
        s.move(Self.ray(hidden, from: low), at: Self.at)
        #expect(Self.near(s.inference?.point ?? .zero, hidden))
    }

    @Test("A corner on the line's own plane but hidden behind a wall is not offered as an endpoint")
    func hiddenCornerOnThePlane() throws {
        var s = Self.session(try Self.stepped())
        s.grid = 0
        try Self.click(&s, Vec3(-2, 0, 1))
        // The far bottom corner, on the ground behind the near wall.
        s.move(Self.ray(Vec3(2.37, 0, 0)), at: Self.at)
        #expect(s.inference?.kind != .endpoint)
        s.seesThrough = true
        s.move(Self.ray(Vec3(2.37, 0, 0)), at: Self.at)
        #expect(s.inference?.kind == .endpoint)
    }

    @Test("A line begun on a wall's bottom corner is drawn on the wall while the pointer is over it, and on the ground beside it")
    func drawsOnTheFaceUnderThePointer() throws {
        var s = Self.session(try Self.stepped())
        s.grid = 0
        try Self.click(&s, Vec3(-0.02, 0, 0))
        s.move(Self.ray(Vec3(0, 0.63, 1.31)), at: Self.at)
        #expect(Self.near(try #require(Self.line(s)).to, Vec3(0, 0.63, 1.31)))
        s.move(Self.ray(Vec3(-1.3, 0, 1.1)), at: Self.at)
        #expect(Self.near(try #require(Self.line(s)).to, Vec3(-1.3, 0, 1.1)))
    }

    @Test("A line through the air from the tall part's top to the low part's far corner closes the step's side into a face")
    func closesThroughTheAir() throws {
        var s = Self.session(try Self.stepped())
        let eye = Vec3(-4, 5, 8)
        let faces = s.body.faces.count
        // The first click falls on the tall part's front, which the line leaves.
        try Self.click(&s, Vec3(0, 2, 2.3) + Vec3(0.01, -0.01, 0), from: eye)
        s.move(Self.ray(Vec3(0, 0.8, 4.335), from: eye), at: Self.at)
        #expect(s.inference?.kind == .endpoint)
        try Self.click(&s, Vec3(0, 0.8, 4.335), from: eye)
        #expect(s.body.faces.count == faces + 1)
        #expect(s.draft == nil)
        let made = try #require(s.body.faces.keys.max())
        #expect(abs(s.body.area(of: made) - 1.2 * 2.035 / 2) < 1e-6)
    }

    @Test("On a softened body every corner away from the round is still offered")
    func softenedBody() throws {
        var b = try Self.stepped()
        let edge = try #require(b.edges.keys.sorted().first { id in
            guard let e = b.edges[id] else { return false }
            let p = b.position(e.start), q = b.position(e.end)
            return abs(p.y - 0.8) < 1e-9 && abs(q.y - 0.8) < 1e-9 && abs(p.z - 4.335) < 1e-9 && abs(q.z - 4.335) < 1e-9
        })
        try b.soften([edge], ModelerSoftening(.round, size: 0.2))
        var s = Self.session(b)
        try Self.click(&s, Vec3(-0.02, 0, 0))
        s.move(Self.ray(Self.inner), at: Self.at)
        #expect(s.inference?.kind == .endpoint)
        #expect(Self.near(try #require(Self.line(s)).to, Self.inner))
    }
}
