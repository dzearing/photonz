import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// Clay pushed, pulled and stretched by hand, as a person sees it on a screen:
/// the ball Clay starts with, the camera framing it, a drag in points.
struct SculptHandTests {

    static let size = CGSize(width: 1250, height: 900)
    static let detail = 0.0288
    static let ball: SculptMesh = { try! SculptMesh.ball(at: Vec3(0, 1, 0), radius: 1, detail: detail) }()
    /// The ball 460 points across, as Clay frames it.
    static let camera = ModelerCamera(target: Vec3(0, 1, 0), yaw: ModelerCamera.start.yaw, pitch: ModelerCamera.start.pitch, distance: 5.375)

    static func ray(_ p: CGPoint) -> ModelerRay { camera.ray(at: p, in: size) }

    /// One press on the clay at `from` and a drag to `to`, laid by the worker
    /// as the hand lays it.
    static func dragged(_ tool: SculptTool, from: CGPoint, to: CGPoint, option: Bool = false, on mesh: SculptMesh = ball,
                        steps: Int = 24) throws -> (mesh: SculptMesh, hit: SculptHit) {
        final class Box: @unchecked Sendable { var mesh: SculptMesh?; var words: String? }
        let box = Box()
        let worker = SculptWorker { event in
            switch event {
            case .landed(let m, _, _): box.mesh = m
            case .refused(let w, _): box.words = w
            default: break
            }
        }
        worker.open(mesh, detail: detail, generation: 1)
        let hit = try #require(mesh.hit(ray(from)))
        var desk = SculptDesk()
        desk.take(tool)
        let stroke = try #require(desk.stroke(metresPerPoint: camera.metresPerPoint(at: hit.point, height: size.height), detail: detail, option: option))
        worker.begin(stroke, along: ray(from), forward: camera.forward, way: desk.way(option: option), line: 0, pressure: 1)
        for k in 1...steps {
            let t = Double(k) / Double(steps)
            worker.move(ray(CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)), pressure: 1)
            worker.wait()
        }
        worker.end()
        worker.wait()
        #expect(box.words == nil)
        return (try #require(box.mesh), hit)
    }

    static var middle: CGPoint { camera.project(Vec3(0, 1, 0), in: size) ?? .zero }

    static func expectSound(_ m: SculptMesh, _ what: String, corner: Double = 15) {
        let q = m.quality
        #expect(q.closed && q.pieces == 1, "\(what): \(q.openEdges) open")
        #expect(q.smallestAngle >= corner, "\(what): a corner of \(q.smallestAngle)")
        #expect(q.longestEdge < detail * 2.2, "\(what): an edge of \(q.longestEdge)")
    }

    @Test("The first drag of 100 points shows: a tenth of the ball's width out with Pull and in with Push",
          arguments: [(0.0, 0.0), (0.45, 0.2), (-0.5, -0.4)])
    func firstDrag(_ x: Double, _ y: Double) throws {
        let from = CGPoint(x: Self.middle.x + 230 * x, y: Self.middle.y + 230 * y), to = CGPoint(x: from.x + 85, y: from.y - 52)
        let pulled = try Self.dragged(.pull, from: from, to: to)
        let out = pulled.mesh.positions.map { (SculptMesh.vec($0) - Vec3(0, 1, 0)).length }.max() ?? 0
        #expect((out - 1) / 2 >= 0.1, "pulled out \((out - 1) / 2) of the ball's width")
        Self.expectSound(pulled.mesh, "pull")
        // What was taken hold of is still under the pointer.
        let tip = try #require(pulled.mesh.positions.max { (SculptMesh.vec($0) - Vec3(0, 1, 0)).length < (SculptMesh.vec($1) - Vec3(0, 1, 0)).length })
        let seen = try #require(Self.camera.project(SculptMesh.vec(tip), in: Self.size))
        #expect(hypot(seen.x - to.x, seen.y - to.y) < 50, "the tip is \(hypot(seen.x - to.x, seen.y - to.y)) points from the pointer")

        let pushed = try Self.dragged(.push, from: from, to: to)
        let deep = pushed.mesh.positions.map { (SculptMesh.vec($0) - Vec3(0, 1, 0)).length }.min() ?? 1
        #expect((1 - deep) / 2 >= 0.1, "pressed in \((1 - deep) / 2) of the ball's width")
        Self.expectSound(pushed.mesh, "push")
        #expect(pushed.mesh.volume < Self.ball.volume && pulled.mesh.volume > Self.ball.volume)
    }

    @Test("However far Push is dragged it stops short of the far side")
    func neverThrough() throws {
        let from = Self.middle
        let m = try Self.dragged(.push, from: from, to: CGPoint(x: from.x + 560, y: from.y + 200), steps: 40).mesh
        let q = m.quality
        #expect(q.closed && q.pieces == 1 && q.volume > 0)
        let hit = try #require(Self.ball.hit(Self.ray(from)))
        // Still clay behind where it went in.
        let far = hit.point - hit.normal * 1.9
        #expect(m.holds(SculptMesh.float(far)))
    }

    @Test("Option turns each round: Pull presses in, Push lifts")
    func turnedRound() throws {
        let from = Self.middle, to = CGPoint(x: from.x + 100, y: from.y)
        #expect(try Self.dragged(.pull, from: from, to: to, option: true).mesh.volume < Self.ball.volume)
        #expect(try Self.dragged(.push, from: from, to: to, option: true).mesh.volume > Self.ball.volume)
        var d = SculptDesk()
        d.take(.pull)
        #expect(d.way() == .out && d.way(option: true) == .into && d.way(shift: true) == .across)
        #expect(d.stroke(metresPerPoint: 0.001, option: true)?.brush == .grab)
        d.take(.push)
        #expect(d.way() == .into && d.way(option: true) == .raise)
        d.take(.grab)
        #expect(d.way() == .across && d.way(option: true) == .across)
    }

    // MARK: Stretch

    /// Where the pointer goes to have `handle` moved `by` metres outward.
    static func scale(_ s: SculptStretch, _ handle: SculptStretch.Handle, by: Vec3, both: Bool = false) throws -> (about: Vec3, factors: Vec3) {
        let at = s.place(handle)
        let a = try #require(camera.project(at, in: size)), b = try #require(camera.project(at + by, in: size))
        return s.scale(handle, from: ray(a), to: ray(b), both: both)
    }

    @Test("The top handle drawn up makes it taller and nothing else, its foot where it was")
    func taller() throws {
        let s = try #require(SculptStretch(Self.ball))
        let (about, f) = try Self.scale(s, .side(axis: 1, high: true), by: Vec3(0, 1, 0))
        #expect(abs(f.y - 1.5) < 0.02 && f.x == 1 && f.z == 1)
        let m = try s.landed(Self.ball, about: about, factors: f, detail: Self.detail)
        let (lo, hi) = try #require(m.bounds)
        #expect(abs(hi.y - 3) < 0.05 && abs(lo.y) < 0.02 && abs(hi.x - 1) < 0.02)
        Self.expectSound(m, "taller")
        // Option: both ways from the middle.
        let both = try Self.scale(s, .side(axis: 1, high: true), by: Vec3(0, 0.5, 0), both: true)
        #expect(abs(both.about.y - 1) < 0.02 && abs(both.factors.y - 1.5) < 0.02)
        // A corner keeps its shape.
        let whole = try Self.scale(s, .corner(7), by: Vec3(0.5, 0.5, 0.5))
        #expect(whole.factors.x == whole.factors.y && whole.factors.y == whole.factors.z && whole.factors.x > 1.1)
    }

    @Test("Drawn out three times or pressed to a third, its triangles are made even again", arguments: [3.0, 0.3])
    func even(_ f: Double) throws {
        let s = try #require(SculptStretch(Self.ball))
        Self.expectSound(try s.landed(Self.ball, about: Vec3(0, 0, 0), factors: Vec3(1, f, 1), detail: Self.detail), "stretched \(f)", corner: 12)
    }

    @Test("What is masked stays put: a stretch takes only the rest")
    func masked() throws {
        var m = Self.ball
        m.mask = m.positions.map { $0.y < 1 ? 255 : 0 }
        let s = try #require(SculptStretch(m))
        #expect(s.low.y > 0.9, "the handles stand round what is free")
        let (about, f) = try Self.scale(s, .side(axis: 1, high: true), by: Vec3(0, 0.8, 0))
        let out = try s.landed(m, about: about, factors: f, detail: Self.detail)
        let (lo, hi) = try #require(out.bounds)
        #expect(hi.y > 2.6 && abs(lo.y) < 0.01)
        let still = Set(out.positions), covered = m.positions.filter { $0.y < 0.8 }
        #expect(covered.allSatisfy(still.contains), "covered clay moved")
        Self.expectSound(out, "masked", corner: 10)
        m.mask = m.positions.map { _ in 255 }
        #expect(SculptStretch(m) == nil)
    }

    @Test("Clay eases away from a masked strip rather than tearing along its edge")
    func eased() throws {
        var m = Self.ball
        m.mask = m.positions.map { abs($0.y - 1) < 0.25 && $0.z > 0 ? 255 : 0 }
        let s = try #require(SculptStretch(m))
        let out = s.stretched(m, about: Vec3(s.low.x, 1, 0), factors: Vec3(1.4, 1, 1))
        var worst: Float = 0
        for t in m.triangles {
            for c in 0..<3 {
                let (a, b) = (Int(t[c]), Int(t[(c + 1) % 3]))
                worst = max(worst, sculptLength(out.positions[a] - out.positions[b]) / sculptLength(m.positions[a] - m.positions[b]))
            }
        }
        #expect(worst < 2.2, "an edge was drawn out \(worst) times")
        #expect(zip(m.positions, out.positions).enumerated().allSatisfy { m.mask?[$0.offset] == 0 || $0.element.0 == $0.element.1 })
    }

    @Test("With symmetry, wider goes both ways from the middle")
    func alike() throws {
        let s = try #require(SculptStretch(Self.ball, middle: .x))
        let (about, f) = try Self.scale(s, .side(axis: 0, high: true), by: Vec3(0.5, 0, 0))
        #expect(about.x == 0 && abs(f.x - 1.5) < 0.02)
    }

    @Test("A drag on the clay itself takes the side it goes toward")
    func byTheClay() throws {
        let s = try #require(SculptStretch(Self.ball))
        let top = Vec3(0, 1.6, 0.8), low = Vec3(0, 0.4, 0.8)
        #expect(s.handle(from: top, dragged: CGVector(dx: 2, dy: -40), camera: Self.camera, in: Self.size) == .side(axis: 1, high: true))
        #expect(s.handle(from: low, dragged: CGVector(dx: 0, dy: 40), camera: Self.camera, in: Self.size) == .side(axis: 1, high: false))
        let at = try #require(Self.camera.project(s.place(.side(axis: 1, high: true)), in: Self.size))
        #expect(s.handle(at: CGPoint(x: at.x + 6, y: at.y - 5), camera: Self.camera, in: Self.size) == .side(axis: 1, high: true))
        #expect(s.handle(at: CGPoint(x: at.x + 60, y: at.y - 60), camera: Self.camera, in: Self.size) == nil)
    }

    // MARK: Lumps

    @Test("A lump is as wide as the ring for a click and reaches the pointer for a drag")
    func lumpSize() {
        var l = SculptLump(at: Vec3(1, 0, 0), size: 80, metresPerPoint: 0.01)
        #expect(abs(l.radius - 0.4) < 1e-9)
        l.drag(to: 20)
        #expect(abs(l.radius - 0.4) < 1e-9)
        l.drag(to: 90)
        #expect(abs(l.radius - 0.9) < 1e-9)
        #expect(l.centres(across: nil).count == 1 && l.centres(across: .x) == [Vec3(1, 0, 0), Vec3(-1, 0, 0)])
        #expect(SculptLump(at: Vec3(0.05, 0, 0), size: 80, metresPerPoint: 0.01).centres(across: .x) == [.zero], "one on the middle")
    }

    @Test("A lump blends in where it is put, on both sides with symmetry, softer or harder as asked")
    func lumpJoins() throws {
        let hit = try #require(Self.ball.hit(ModelerRay(origin: Vec3(0.5, 1, 5), direction: Vec3(0, 0, -1))))
        let lump = SculptLump(at: hit.point, size: 100, metresPerPoint: 0.005)
        let hard = try #require(try lump.joined(to: Self.ball, softness: 0.1, detail: Self.detail))
        let soft = try #require(try lump.joined(to: Self.ball, softness: 1, detail: Self.detail))
        Self.expectSound(hard, "hard", corner: 8)
        Self.expectSound(soft, "soft", corner: 8)
        #expect(soft.volume > hard.volume && hard.volume > Self.ball.volume)
        let pair = try #require(try lump.joined(to: Self.ball, softness: 0.5, detail: Self.detail, across: .x))
        Self.expectSound(pair, "pair", corner: 8)
        #expect(pair.holds(SculptMesh.float(hit.point + hit.normal * 0.2)) && pair.holds(SculptMesh.float(SculptMiddle.x.over(hit.point + hit.normal * 0.2))))
        #expect(try SculptLump(at: Vec3(4, 1, 0), size: 100, metresPerPoint: 0.005).joined(to: Self.ball, softness: 0.5, detail: Self.detail) == nil)
    }

    @Test("A lump put down away from the clay stands by itself, and is one with it when moved to touch")
    func looseLump() throws {
        var body = ModelerBody()
        try body.run([.sculpt(.lump(Self.ball, detail: Self.detail))])
        #expect(body.sculpts?.values.first?.isLoose == nil, "the only clay there is")
        let clay = try #require(body.sculpts?.keys.first)
        let lump = try SculptLump(at: Vec3(2.5, 1, 0), size: 100, metresPerPoint: 0.008).mesh(detail: Self.detail)
        try body.run([.sculpt(.lump(lump, detail: Self.detail))])
        let loose = try #require(body.sculpts?.first { $0.value.isLoose == true }?.key)
        try body.run([.sculpt(.slid(loose, by: Vec3(-1.4, 0, 0)))])
        let at = try #require(body.sculpts?[loose]), on = try #require(body.sculpts?[clay])
        let one = try #require(try on.mesh.taking(at.mesh, softness: 0.5, detail: Self.detail, across: .x))
        Self.expectSound(one, "taken in, both sides", corner: 8)
        #expect(one.holds(SIMD3(-1.3, 1, 0)))
        try body.run([.sculpt(.joined(one, on: clay, taking: loose))])
        #expect(body.sculpts?.count == 1 && body.sculpts?[clay]?.strokes == 1 && body.sculpts?[clay]?.isLoose == nil)
        #expect(ModelerStep.sculpt(.joined(one, on: clay, taking: nil)).isBrushed && !ModelerStep.sculpt(.joined(one, on: clay, taking: loose)).isBrushed)
        // It is kept, and one never loose stores as before.
        let kept = try JSONDecoder().decode(ModelerSculpt.self, from: JSONEncoder().encode(at))
        #expect(kept.isLoose == true)
        #expect(!String(decoding: try JSONEncoder().encode(on), as: UTF8.self).contains("isLoose"))
    }

    @Test("A press just inside the outline takes the outline; further in, what is under it")
    func outline() throws {
        // From the right, the ball's front edge toward +z.
        func press(_ z: Double) throws -> (SculptHit, (hit: SculptHit, by: Vec3)?) {
            let ray = ModelerRay(origin: Vec3(5, 1, z), direction: Vec3(-1, 0, 0))
            let hit = try #require(Self.ball.hit(ray))
            return (hit, SculptOutline.near(hit, along: ray, reach: 0.1) { Self.ball.hit($0) })
        }
        let (was, edge) = try press(0.94), found = try #require(edge)
        #expect(was.point.x > 0.3, "what is under the pointer is well round toward the eye")
        #expect(abs(found.hit.point.x) < 0.12 && found.hit.point.z > 0.99)
        #expect(abs(found.by.z - 0.06) < 0.01 && abs(found.by.x) < 1e-6)
        #expect(try press(0.8).1 == nil)
        #expect(try press(0).1 == nil)
    }

    @Test("Pulled from near the middle with symmetry on it is one lump, not two side by side")
    func oneNose() throws {
        final class Kept: @unchecked Sendable { let lock = NSLock(); var mesh: SculptMesh? }
        let kept = Kept()
        let worker = SculptWorker { event in if case .landed(let m, _, _) = event { kept.lock.withLock { kept.mesh = m } } }
        worker.open(Self.ball, detail: Self.detail, generation: 1)
        var stroke = SculptStroke(brush: .snakeHook, path: [], radius: 0.24, strength: 1, symmetry: .x)
        stroke.detail = Self.detail
        func ray(_ x: Double) -> ModelerRay { ModelerRay(origin: Vec3(x, 1, 5), direction: Vec3(0, 0, -1)) }
        worker.begin(stroke, along: ray(0.06), forward: Vec3(0, 0, -1), way: .out, outline: 0.1, line: 0, pressure: 1)
        for k in 1...20 { worker.move(ModelerRay(origin: Vec3(0.06, 1 - 0.02 * Double(k), 5), direction: Vec3(0, 0, -1)), pressure: 1) }
        worker.end()
        worker.wait()
        let m = try #require(kept.lock.withLock { kept.mesh }), top = try #require(m.positions.max { $0.z < $1.z })
        #expect(top.z > 1.1 && abs(top.x) < 0.04, "furthest out at \(top)")
    }

    @Test("A sculpt stretched off its middle takes its middle along")
    func middleGoesAlong() throws {
        var body = ModelerBody()
        try body.run([.sculpt(.made(Self.ball, detail: Self.detail))])
        let id = try #require(body.sculpts?.keys.first), motion = ModelerMotion.scale(centre: Vec3(-1, 0, 0), factors: Vec3(2, 1, 1))
        let s = try #require(SculptStretch(Self.ball))
        try body.run([.sculpt(.stretched(s.stretched(Self.ball, about: Vec3(-1, 0, 0), factors: Vec3(2, 1, 1)), on: id, by: motion))])
        #expect(abs((body.sculpts?[id]?.ownMiddle.onto(.zero).x ?? 0) - 1) < 1e-6)
    }
}
