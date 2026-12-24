import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// Balls drawn by hand: what a press, a drag and a release do to a skeleton.
@Suite("Balls drawn by hand")
struct SculptSketchTests {

    /// Looking straight at the front, from 5 m: a point on the screen is a
    /// centimetre.
    static let eye = SculptSketch.Eye(forward: Vec3(0, 0, -1), metresPerPoint: 0.01)
    static func ray(_ x: Double, _ y: Double) -> ModelerRay {
        ModelerRay(origin: Vec3(x, y, 5), direction: Vec3(0, 0, -1))
    }

    static func body() -> SculptSketch {
        var s = SculptSketch()
        _ = s.placeFirst(ray(0.05, 1), target: Vec3(0, 0.5, 0), eye: eye, radius: 30)
        return s
    }

    /// Presses at `a`, drags to `b`, lets go.
    @discardableResult
    static func drag(_ s: inout SculptSketch, _ a: (Double, Double), _ b: (Double, Double), moving: Bool = false) throws -> Bool {
        let hit = try #require(s.hit(ray(a.0, a.1), eye: eye))
        s.press(hit, ray: ray(a.0, a.1), eye: eye, moving: moving)
        for k in 1...10 {
            let t = Double(k) / 10
            s.move(ray(a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t))
        }
        return s.release()
    }

    @Test("The first ball lands under the pointer, on the middle when near it, never in the ground")
    func first() {
        var s = Self.body()
        #expect(s.skeleton.balls == [SculptBall(center: Vec3(0, 1, 0), radius: 0.3)])
        #expect(s.picked == 0)
        let again = s.placeFirst(Self.ray(1, 1), target: .zero, eye: Self.eye)
        #expect(!again)
        var low = SculptSketch()
        let down = ModelerRay(origin: Vec3(0, 3, 5), direction: Vec3(0, -3, -5))
        let did = low.placeFirst(down, target: .zero, eye: .init(forward: down.direction, metresPerPoint: 0.01), radius: 30)
        #expect(did && abs(low.skeleton.balls[0].center.y - 0.3) < 1e-9)
    }

    @Test("A drag from a ball grows one from it; a click only picks it")
    func grows() throws {
        var s = Self.body()
        let clicked = try Self.drag(&s, (0, 1), (0.01, 1))
        #expect(!clicked && s.skeleton.balls.count == 1 && s.picked == 0)
        let grew = try Self.drag(&s, (0.1, 1), (0.9, 1.4))
        let b = try #require(s.skeleton.balls.last)
        #expect(grew && s.skeleton.balls.count == 2 && b.parent == 0 && s.picked == 1)
        #expect((b.center - Vec3(0.9, 1.4, 0)).length < 1e-9 && abs(b.radius - 0.24) < 1e-9)
        #expect(!s.isDragging)
    }

    @Test("The other side's copy is as good a ball: growing from it draws the side it copies")
    func mirrored() throws {
        var s = Self.body()
        try Self.drag(&s, (0.1, 1), (0.9, 1.4))
        // From the copy on the left, out and down on the left.
        try Self.drag(&s, (-0.9, 1.4), (-1.5, 1.1))
        let hand = try #require(s.skeleton.balls.last)
        #expect(hand.parent == 1 && (hand.center - Vec3(1.5, 1.1, 0)).length < 1e-9)
        #expect(s.skeleton.mirroredBalls.count == 5)
        s.setMirror(false)
        #expect(s.hit(Self.ray(-0.9, 1.4), eye: Self.eye) == nil)
    }

    @Test("The rim sizes, and a small ball still has a middle to take")
    func sizes() throws {
        var s = Self.body()
        #expect(s.hit(Self.ray(0.29, 1), eye: Self.eye)?.spot == .rim(0))
        let sized = try Self.drag(&s, (0.3, 1), (0.5, 1))
        #expect(sized && abs(s.skeleton.balls[0].radius - 0.5) < 1e-9 && s.skeleton.balls.count == 1)
        let set = s.setRadius(0.03)
        #expect(set)
        #expect(s.hit(Self.ray(0, 1), eye: Self.eye)?.spot == .ball(0))
        #expect(s.hit(Self.ray(0.4, 1), eye: Self.eye) == nil)
    }

    @Test("Command carries a ball and all that grows from it; near the middle it goes onto it")
    func moves() throws {
        var s = Self.body()
        try Self.drag(&s, (0, 1), (0, 1.8))
        try Self.drag(&s, (0, 1.8), (0.6, 2.2))
        try Self.drag(&s, (0, 1.8), (0.03, 2.0), moving: true)
        #expect((s.skeleton.balls[1].center - Vec3(0, 2, 0)).length < 1e-9)
        #expect((s.skeleton.balls[2].center - Vec3(0.6, 2.4, 0)).length < 1e-9)
        #expect(s.skeleton.balls[0].center == Vec3(0, 1, 0))
    }

    @Test("A click on a link puts a ball between, and the list still grows from earlier ones")
    func between() throws {
        var s = Self.body()
        try Self.drag(&s, (0.1, 1), (1.3, 1))
        try Self.drag(&s, (1.3, 1), (2.3, 1))
        #expect(s.hit(Self.ray(0.7, 1), eye: Self.eye)?.spot == .link(1))
        let did = try Self.drag(&s, (0.7, 1), (0.7, 1))
        #expect(did && s.skeleton.balls.count == 4 && s.picked == 1)
        #expect(s.skeleton.balls.map(\.parent) == [nil, 0, 1, 2])
        #expect(abs(s.skeleton.balls[1].center.x - 0.7) < 1e-9)
        _ = try s.skeleton.validated()
    }

    @Test("Delete takes the ball and what grows from it, and never the last")
    func deletes() throws {
        var s = Self.body()
        try Self.drag(&s, (0, 1), (0, 1.8))
        try Self.drag(&s, (0.1, 1), (0.9, 1))
        try Self.drag(&s, (0, 1.8), (0.8, 2.2))
        s.pick(1)
        let did = s.deletePicked()
        #expect(did && s.skeleton.balls.map(\.parent) == [nil, 0] && s.picked == 0)
        #expect(abs(s.skeleton.balls[1].center.x - 0.9) < 1e-9)
        let last = s.deletePicked()
        #expect(!last && s.skeleton.balls.count == 2)
    }

    @Test("Escape in the middle of a drag puts it all back")
    func cancels() throws {
        var s = Self.body()
        let was = s.skeleton
        let hit = try #require(s.hit(Self.ray(0, 1), eye: Self.eye))
        s.press(hit, ray: Self.ray(0, 1), eye: Self.eye)
        s.move(Self.ray(0.8, 1))
        #expect(s.skeleton.balls.count == 2)
        s.cancel()
        #expect(s.skeleton == was && !s.isDragging && s.picked == nil)
    }

    // MARK: The tools

    @Test("Every tool is in one group, and every group is a letter away")
    func letters() {
        #expect(SculptGroup.allCases.flatMap(\.tools) == SculptTool.allCases)
        let letters = SculptTool.allCases.compactMap(\.letter)
        #expect(Set(letters).count == letters.count)
        #expect(SculptGroup.allCases.allSatisfy { $0.tools.contains { $0.letter != nil } })
        #expect(Set(SculptTool.allCases.compactMap(\.brush)) == Set(SculptBrush.allCases))
        #expect(SculptTool.tool(forLetter: "K") == .pull && SculptTool.tool(forLetter: "z") == nil)
        for tool in SculptTool.allCases { #expect(tool.title.count <= 14 && tool.detail.count <= 40, "\(tool)") }
    }

    @Test("Each brush keeps its own size; Shift smooths at the hand's size; Option turns it round")
    func desk() throws {
        var d = SculptDesk()
        #expect(d.tool == .balls && d.stroke(metresPerPoint: 0.001) == nil)
        d.takeBrush()
        #expect(d.tool == .clayLayers)
        #expect(d.settings.size == 60, "the mock's size")
        d.take(.draw)
        d.settings.size = 100
        d.take(.crease)
        #expect(d.settings.size == 36)
        d.take(.draw)
        let s = try #require(d.stroke(metresPerPoint: 0.002, option: true))
        #expect(s.brush == .draw && abs(s.radius - 0.1) < 1e-12 && s.invert && s.symmetry == .x)
        // Triangles an eighth of the brush, or the sculpt's own if finer.
        #expect(abs((s.detail ?? 0) - 0.0125) < 1e-12)
        #expect(d.stroke(metresPerPoint: 0.002, detail: 0.004)?.detail == 0.004)
        let smooth = try #require(d.stroke(metresPerPoint: 0.002, shift: true))
        #expect(smooth.brush == .smooth && abs(smooth.radius - 0.1) < 1e-12)
        d.mirror = false
        #expect(d.stroke(metresPerPoint: 1)?.symmetry == [])
        d.settings.grow(false)
        #expect(d.settings.size == 90)
        d.settings.size = 4
        d.settings.grow(false)
        #expect(d.settings.size == 4)
        d.take(.balls)
        d.takeBrush()
        #expect(d.tool == .draw)
    }

    @Test("A point on the screen measures what the camera shows")
    func screenSize() throws {
        for parallel in [false, true] {
            var camera = ModelerCamera.start
            camera.parallel = parallel
            let size = CGSize(width: 900, height: 700)
            let p = camera.target
            let m = camera.metresPerPoint(at: p, height: 700)
            let a = try #require(camera.project(p, in: size)), b = try #require(camera.project(p + camera.right * (m * 50), in: size))
            #expect(abs(hypot(b.x - a.x, b.y - a.y) - 50) < 0.5)
        }
    }
}

/// Pictures on brushes, regions and Insert as the desk hands them on.
@Suite("Sculpt desk: textures, regions, insert")
struct SculptDeskExtrasTests {

    private static let picture = SculptTexture(name: "a", width: 2, height: 1, values: [0, 255])

    @Test("A stroke carries its brush's picture, its size and variety, in triangles fine enough to show it")
    func texture() throws {
        var desk = SculptDesk()
        desk.take(.clay)
        let plain = try #require(desk.stroke(metresPerPoint: 0.001))
        desk.settings.setTexture(Self.picture, on: .clay)
        desk.settings[.textureSize, .clay] = 0.25
        desk.settings[.vary, .clay] = 0.3
        let s = try #require(desk.stroke(metresPerPoint: 0.001))
        #expect(s.shape.texture == Self.picture && s.shape.textureSize == 0.25 && s.shape.vary == 0.3)
        #expect(try #require(s.detail) < #require(plain.detail) && plain.shape == SculptShape())
        // Shift smooths, and presses nothing into it.
        #expect(desk.stroke(metresPerPoint: 0.001, shift: true)?.shape.texture == nil)
        #expect(SculptExtra.of(.clay).isEmpty && SculptExtra.of(.clay, textured: true) == [.textureSize, .vary])
        #expect(SculptExtra.of(.scales, textured: true) == SculptExtra.of(.scales), "scales are their own shape")
    }

    @Test("A picture stands up to its corners: a fade nobody chose goes with it and comes back after")
    func fade() {
        var set = SculptBrushSettings.standard(for: .draw)
        set.setTexture(Self.picture, on: .draw)
        #expect(set.falloff == .flat)
        set.setTexture(nil, on: .draw)
        #expect(set.falloff == .smooth && set.texture == nil)
        set.falloff = .sharp
        set.setTexture(Self.picture, on: .draw)
        #expect(set.falloff == .sharp, "chosen, so kept")
    }

    @Test("Regions paints; Insert lays no stroke and keeps the brush that was in hand")
    func tools() {
        var desk = SculptDesk()
        desk.take(.crease)
        desk.take(.insert)
        #expect(desk.stroke(metresPerPoint: 0.001) == nil && SculptTool.insert.hasRing)
        desk.takeBrush()
        #expect(desk.tool == .crease)
        desk.take(.mask)
        #expect(desk.cycled(forLetter: "m") == .regions)
        #expect(SculptTool.regions.brush == .region && !SculptTool.regions.takesTexture && !SculptTool.sliceLine.hasRing)
    }
}
