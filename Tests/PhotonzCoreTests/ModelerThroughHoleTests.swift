import Foundation
import Testing
@testable import PhotonzCore

/// Push-pull all the way through (`ModelerBody.pushPull`): a face drawn on a
/// solid and pushed in until it lands on the far side cuts a through-hole,
/// the way SketchUp's Push/Pull does when it stops on the face behind. The far
/// side keeps the outline as a hole, the pushed face is gone, and the solid
/// stays closed and outward facing.
@Suite("Modeler through-holes")
struct ModelerThroughHoleTests {

    static func rect(_ x: Double, _ z: Double, _ w: Double, _ d: Double, y: Double = 0) -> [Vec3] {
        [Vec3(x, y, z), Vec3(x + w, y, z), Vec3(x + w, y, z + d), Vec3(x, y, z + d)]
    }

    /// A 4 by 4 floor pulled up 2; returns the body and its top.
    static func block() throws -> (ModelerBody, Int) {
        var body = ModelerBody()
        let f = try body.draw(.polygon(rect(0, 0, 4, 4)), on: .plane(.ground))
        let top = try body.pushPull(f, by: 2)
        return (body, top)
    }

    static func face(_ body: ModelerBody, normal n: Vec3, at p: Vec3) -> Int? {
        body.faces.first { _, f in
            if case .plane(let pl) = f.surface { return pl.normal.dot(n) > 0.99 && abs(pl.distance(to: p)) < 1e-9 }
            return false
        }?.key
    }

    @Test("A rectangle pushed in to the far side cuts a hole right through, and the solid stays sound")
    func aRectangleGoesThrough() throws {
        var (body, top) = try Self.block()
        let inner = try body.draw(.polygon(Self.rect(1, 1, 2, 1, y: 2)), on: .face(top))
        let far = try body.pushPull(inner, by: -2)
        #expect(body.check().isEmpty)
        #expect(body.faces[inner] == nil)
        #expect(abs(body.volume() - (32 - 4)) < 1e-6)
        let bottom = try #require(Self.face(body, normal: Vec3(0, -1, 0), at: .zero))
        #expect(far == bottom)
        #expect(body.faces[bottom]?.loops.count == 2)
        #expect(body.faces[top]?.loops.count == 2)
        // Six outside faces and the four walls of the hole.
        #expect(body.faces.count == 10)
        #expect(abs(body.area(of: bottom) - 14) < 1e-6)
    }

    @Test("Past the far side is still refused: the hole is cut only when the push stops on it")
    func pastTheFarSideIsRefused() throws {
        var (body, top) = try Self.block()
        let inner = try body.draw(.polygon(Self.rect(1, 1, 2, 1, y: 2)), on: .face(top))
        let before = body
        #expect(throws: ModelerError.blocked(at: 2)) { try body.pushPull(inner, by: -3) }
        #expect(body == before)
    }

    @Test("A window drawn on a thin wall goes through the wall")
    func aWindowThroughAWall() throws {
        var body = ModelerBody()
        // A wall 4 wide, 3 high, 0.2 thick, standing on the ground.
        let footprint = try body.draw(.polygon(Self.rect(0, 0, 4, 0.2)), on: .plane(.ground))
        try body.pushPull(footprint, by: 3)
        let front = try #require(Self.face(body, normal: Vec3(0, 0, 1), at: Vec3(0, 0, 0.2)))
        let window = try body.draw(.polygon([Vec3(1, 1, 0.2), Vec3(3, 1, 0.2), Vec3(3, 2, 0.2), Vec3(1, 2, 0.2)]), on: .face(front))
        let back = try body.pushPull(window, by: -0.2)
        #expect(body.check().isEmpty)
        #expect(abs(body.volume() - (4 * 3 * 0.2 - 2 * 1 * 0.2)) < 1e-6)
        #expect(Self.face(body, normal: Vec3(0, 0, -1), at: .zero) == back)
        #expect(body.faces[back]?.loops.count == 2)
    }

    @Test("A circle pushed through leaves a round hole with a true cylinder for its wall")
    func aCircleGoesThrough() throws {
        var (body, top) = try Self.block()
        let disc = try body.draw(.circle(centre: Vec3(2, 2, 2), radius: 0.5), on: .face(top))
        try body.pushPull(disc, by: -2)
        #expect(body.check().isEmpty)
        #expect(abs(body.volume(detail: .exact) - (32 - Double.pi * 0.25 * 2)) < 1e-3)
        let walls = body.faces.values.filter { if case .cylinder = $0.surface { return true } else { return false } }
        #expect(walls.count == 1)
    }

    @Test("Landing across the edge of a pocket behind is refused, and nothing changes")
    func landingAcrossAnEdgeIsRefused() throws {
        var (body, top) = try Self.block()
        // A pocket pushed up into the block from below, 1 deep, under x 0..2.
        let bottom = try #require(Self.face(body, normal: Vec3(0, -1, 0), at: .zero))
        let pocket = try body.draw(.polygon([Vec3(0.5, 0, 0.5), Vec3(0.5, 0, 3.5), Vec3(2, 0, 3.5), Vec3(2, 0, 0.5)]), on: .face(bottom))
        try body.pushPull(pocket, by: -1)
        #expect(body.check().isEmpty)
        // A rectangle on top half over the pocket: pushed down 1 it lands on
        // the pocket's ceiling across its edge, which is no hole.
        let inner = try body.draw(.polygon(Self.rect(1.5, 1, 1, 1, y: 2)), on: .face(top))
        let before = body
        #expect(throws: ModelerError.self) { try body.pushPull(inner, by: -1) }
        #expect(body == before)
    }

    @Test("The push tool's drag past the far side settles on it, so the hole is cut")
    func theToolSettlesOnTheFarSide() throws {
        var (body, top) = try Self.block()
        let inner = try body.draw(.polygon(Self.rect(1, 1, 2, 1, y: 2)), on: .face(top))
        let s = ModelerSession(body: body)
        #expect(abs(s.settledDistance(inner, -2.7) - -2) < 1e-9)
    }

    @Test("A second hole beside the first goes through too, and one undo step each")
    func twoHoles() throws {
        var (body, top) = try Self.block()
        try body.run([.draw(.polygon(Self.rect(0.5, 0.5, 1, 1, y: 2)), on: .id(top)), .pushPull(.last, by: -2, newFace: false),
                      .draw(.polygon(Self.rect(2.5, 2.5, 1, 1, y: 2)), on: .id(top)), .pushPull(.last, by: -2, newFace: false)])
        #expect(body.check().isEmpty)
        #expect(abs(body.volume() - (32 - 4)) < 1e-6)
        let bottom = try #require(Self.face(body, normal: Vec3(0, -1, 0), at: .zero))
        #expect(body.faces[bottom]?.loops.count == 3)
    }
}
