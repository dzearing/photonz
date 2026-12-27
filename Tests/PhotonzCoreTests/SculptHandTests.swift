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
                        steps: Int = 24, across: SculptMiddle? = nil) throws -> (mesh: SculptMesh, hit: SculptHit) {
        let done = try ringed(tool, from: from, to: to, option: option, on: mesh, steps: steps, across: across)
        return (done.mesh, done.hit)
    }

    /// The same, with where the ring was drawn as it went.
    static func ringed(_ tool: SculptTool, from: CGPoint, to: CGPoint, option: Bool = false, on mesh: SculptMesh = ball,
                       steps: Int = 24, across: SculptMiddle? = nil) throws -> (mesh: SculptMesh, hit: SculptHit, rings: [SculptHit]) {
        final class Box: @unchecked Sendable { var mesh: SculptMesh?; var words: String?; var rings: [SculptHit] = [] }
        let box = Box()
        let worker = SculptWorker { event in
            switch event {
            case .landed(let m, _, _): box.mesh = m
            case .refused(let w, _): box.words = w
            case .progress(let p): if let at = p.at { box.rings.append(at) }
            default: break
            }
        }
        worker.open(mesh, detail: detail, generation: 1)
        let hit = try #require(mesh.hit(ray(from)))
        var desk = SculptDesk()
        desk.take(tool)
        let stroke = try #require(desk.stroke(metresPerPoint: camera.metresPerPoint(at: hit.point, height: size.height), detail: detail, across: across, option: option))
        worker.begin(stroke, along: ray(from), forward: camera.forward, way: desk.way(option: option), line: 0, pressure: 1)
        for k in 1...steps {
            let t = Double(k) / Double(steps)
            worker.move(ray(CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)), pressure: 1)
            worker.wait()
        }
        worker.end()
        worker.wait()
        #expect(box.words == nil)
        return (try #require(box.mesh), hit, box.rings)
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

    @Test("A handle is found a few points off and no further")
    func handleReach() throws {
        let s = try #require(SculptStretch(Self.ball))
        let at = try #require(Self.camera.project(s.place(.side(axis: 1, high: true)), in: Self.size))
        #expect(s.handle(at: CGPoint(x: at.x + 6, y: at.y - 5), camera: Self.camera, in: Self.size) == .side(axis: 1, high: true))
        #expect(s.handle(at: CGPoint(x: at.x + 60, y: at.y - 60), camera: Self.camera, in: Self.size) == nil)
    }

    /// The ball with an arm pulled out of its upper right, as a person pulls
    /// one, and where on the screen its end is.
    static let armed: (mesh: SculptMesh, tip: CGPoint) = {
        let m = middle, to = CGPoint(x: m.x + 268, y: m.y - 220)
        return (try! dragged(.pull, from: CGPoint(x: m.x + 108, y: m.y - 90), to: to).mesh, to)
    }()

    /// What a drag on the clay at `p` going `by` on the screen comes to.
    static func pulled(_ mesh: SculptMesh, at p: CGPoint, by: CGVector, middle: SculptMiddle?, camera: ModelerCamera = camera) throws -> (about: Vec3, factors: Vec3, hit: Vec3) {
        let s = try #require(SculptStretch(mesh, middle: middle)), hit = try #require(mesh.hit(camera.ray(at: p, in: size))).point
        let (about, f) = s.scale(holding: hit, to: camera.ray(at: CGPoint(x: p.x + by.dx, y: p.y + by.dy), in: size), camera: camera)
        return (about, f, hit)
    }

    @Test("Dragging an arm away from the ball lengthens it that way and squashes nothing", arguments: [true, false])
    func armLengthens(_ symmetric: Bool) throws {
        // A little inside its end, dragged on away from the ball.
        let (mesh, tip) = Self.armed, at = CGPoint(x: tip.x - 14, y: tip.y + 11)
        let (about, f, hit) = try Self.pulled(mesh, at: at, by: CGVector(dx: 100, dy: -80), middle: symmetric ? .x : nil)
        #expect(f.x > 1.05 && f.y > 1.05 && f.z >= 1, "\(f)")
        // What is held stays under the pointer.
        let d = hit - about, went = about + Vec3(d.x * f.x, d.y * f.y, d.z * f.z), seen = try #require(Self.camera.project(went, in: Self.size))
        #expect(hypot(seen.x - at.x - 100, seen.y - at.y + 80) < 12, "\(seen) from \(at)")
        if symmetric { #expect(about.x == 0) }
        // Back toward the ball it is shorter again.
        let less = try Self.pulled(mesh, at: at, by: CGVector(dx: -60, dy: 48), middle: symmetric ? .x : nil).factors
        #expect(less.x < 1 && less.y < 1 && less.z <= 1, "\(less)")
    }

    @Test("Straight up or straight along the clay is that way alone, from either end")
    func oneWay() throws {
        let m = Self.middle
        let up = try Self.pulled(Self.ball, at: CGPoint(x: m.x, y: m.y - 150), by: CGVector(dx: 2, dy: -60), middle: .x)
        #expect(up.factors.x == 1 && up.factors.z == 1 && up.factors.y > 1.1 && abs(up.about.y) < 0.02)
        let down = try Self.pulled(Self.ball, at: CGPoint(x: m.x, y: m.y + 150), by: CGVector(dx: 0, dy: 60), middle: .x)
        #expect(down.factors.y > 1.1 && abs(down.about.y - 2) < 0.02)
        let front = ModelerCamera(target: Vec3(0, 1, 0), yaw: 0, pitch: 0, distance: 5.375)
        let wide = try Self.pulled(Self.ball, at: CGPoint(x: m.x + 160, y: m.y), by: CGVector(dx: 60, dy: 3), middle: .x, camera: front)
        #expect(wide.factors.x > 1.1 && wide.factors.y == 1 && wide.factors.z == 1, "\(wide.factors)")
        // Held at the very middle of a sculpt alike on both sides: wider either way.
        for dx in [40.0, -40] {
            let mid = try Self.pulled(Self.ball, at: m, by: CGVector(dx: dx, dy: 0), middle: .x, camera: front)
            #expect(mid.factors.x > 1.05, "\(dx): \(mid.factors)")
        }
    }

    /// The most two triangles side by side turn from each other anywhere but
    /// on the line where two dents meet, which is a true edge, and how many
    /// pairs turn past `degrees`.
    static func folds(_ m: SculptMesh, past degrees: Float) -> (worst: Float, past: Int) {
        var sides: [UInt64: SIMD3<Float>] = [:], worst: Float = 0, past = 0
        for t in m.triangles {
            let a = m.positions[Int(t.x)], n0 = sculptCross(m.positions[Int(t.y)] - a, m.positions[Int(t.z)] - a), n = n0 / max(sculptLength(n0), 1e-20)
            for c in 0..<3 {
                let i = t[c], j = t[(c + 1) % 3], key = UInt64(min(i, j)) << 32 | UInt64(max(i, j))
                guard let was = sides.updateValue(n, forKey: key) else { continue }
                guard max(abs(m.positions[Int(i)].x), abs(m.positions[Int(j)].x)) > 0.015 else { continue }
                let turn = acos(max(-1, min(1, sculptDot(was, n)))) * 180 / .pi
                worst = max(worst, turn)
                if turn > degrees { past += 1 }
            }
        }
        return (worst, past)
    }

    @Test("Pressed beside the middle with symmetry on, the dents and the ridge between them are smooth",
          arguments: [(-87.0, -36.0, -27.0, 4.0), (-120, 0, 0, 60), (-60, 60, 60, 60), (-140, -60, 0, -60), (-70, -30, 50, 30)])
    func besideTheMiddle(_ x: Double, _ y: Double, _ x1: Double, _ y1: Double) throws {
        let m = Self.middle
        let mesh = try Self.dragged(.push, from: CGPoint(x: m.x + x, y: m.y + y), to: CGPoint(x: m.x + x1, y: m.y + y1), across: .x).mesh
        Self.expectSound(mesh, "dents", corner: 12)
        let folds = Self.folds(mesh, past: 40)
        #expect(folds.past == 0, "\(folds.past) folds, the worst of \(folds.worst) degrees")
    }

    @Test("Clay pressed thin is as smooth let go of as it was held, and drawn out after", arguments: [0.15, 0.05])
    func thin(_ f: Double) throws {
        let mesh = Self.armed.mesh, s = try #require(SculptStretch(mesh))
        let flat = try s.landed(mesh, about: s.low, factors: Vec3(1, 1, f), detail: Self.detail)
        let q = flat.quality
        #expect(q.closed && q.pieces == 1)
        // How far its outline seen from the front strays from what was held.
        func strays(_ m: SculptMesh, from held: SculptMesh) -> Double {
            let near = SculptRemesher.NearestTriangle(tris: held.triangles.map { t in
                (SculptMesh.vec(held.positions[Int(t.x)]), SculptMesh.vec(held.positions[Int(t.y)]), SculptMesh.vec(held.positions[Int(t.z)]))
            }, reach: 0.1)
            return m.triangles.map { t -> Double in
                let c = SculptMesh.vec((m.positions[Int(t.x)] + m.positions[Int(t.y)] + m.positions[Int(t.z)]) / 3)
                return (near.closest(to: c) - c).length
            }.max() ?? 1
        }
        let held = s.stretched(mesh, about: s.low, factors: Vec3(1, 1, f)), off = strays(flat, from: held)
        let (lo, hi) = try #require(flat.bounds), (heldLow, heldHigh) = try #require(held.bounds)
        #expect((lo - heldLow).length < 0.01 && (hi - heldHigh).length < 0.01)
        #expect(off < Self.detail * 0.12, "\(off) metres from where it was held")
        let next = try #require(SculptStretch(flat)), long = try next.landed(flat, about: next.low, factors: Vec3(3, 1, 1), detail: Self.detail)
        #expect(long.quality.closed && long.quality.pieces == 1)
        let offLong = strays(long, from: next.stretched(flat, about: next.low, factors: Vec3(3, 1, 1)))
        #expect(offLong < Self.detail * 0.3, "\(offLong) metres from where it was held")
    }

    @Test("The ring stays round the dent Push presses, and goes with what Pull draws out")
    func ringStays() throws {
        let from = Self.middle, to = CGPoint(x: from.x + 160, y: from.y + 20)
        for (tool, stays) in [(SculptTool.push, true), (.pull, false)] {
            let (_, hit, rings) = try Self.ringed(tool, from: from, to: to)
            let last = try #require(rings.last)
            #expect(rings.count > 5)
            if stays {
                let off = rings.map { max(($0.point - hit.point).length, ($0.normal - hit.normal).length) }.max() ?? 1
                #expect(off < 1e-3, "\(off)")
            } else {
                let seen = try #require(Self.camera.project(last.point, in: Self.size))
                #expect(hypot(seen.x - to.x, seen.y - to.y) < 3, "\(seen)")
            }
        }
    }

    // MARK: Lumps

    @Test("Size reads the lump: the ring's width for a click, then as wide as the drag has made it")
    func lumpWidth() {
        var lump = SculptLump(at: .zero, size: 300, metresPerPoint: 0.01)
        #expect(lump.width == 300)
        lump.drag(to: 3)
        #expect(lump.width == 300, "a shake is a click")
        lump.drag(to: 40)
        #expect(lump.width == 80 && abs(lump.radius * 2 - 0.8) < 1e-9)
    }

    @Test("A lump is as wide as the ring for a click and reaches the pointer for a drag, a short one too")
    func lumpSize() {
        var l = SculptLump(at: Vec3(1, 0, 0), size: 80, metresPerPoint: 0.01)
        #expect(abs(l.radius - 0.4) < 1e-9)
        l.drag(to: 5)
        #expect(abs(l.radius - 0.4) < 1e-9, "a click with a shake in it")
        l.drag(to: 20)
        #expect(abs(l.radius - 0.2) < 1e-9)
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

    @Test("A press just outside the outline takes the outline; further out, nothing")
    func outlineFromOutside() throws {
        func press(_ y: Double, _ z: Double) -> (hit: SculptHit, by: Vec3)? {
            SculptOutline.beside(ModelerRay(origin: Vec3(5, y, z), direction: Vec3(-1, 0, 0)), reach: 0.1) { Self.ball.hit($0) }
        }
        let found = try #require(press(1, 1.06))
        #expect(found.hit.point.z > 0.98 && abs(found.hit.point.x) < 0.2)
        #expect(abs(found.by.z + 0.06) < 0.01 && abs(found.by.x) < 1e-6)
        // The nearest outline, not the first one found.
        let up = try #require(press(1 + 1.06 * sin(0.7), 1.06 * cos(0.7)))
        #expect(up.by.length < 0.07)
        #expect(press(1, 1.2) == nil && press(1, 0.5) == nil)
        #expect(SculptTool.bar.contains(.pull) && SculptTool.grab.takesOutline)
    }

    /// `ball` grabbed in the view from the right at (`y`, `z`) and carried by
    /// `by`, both sides alike.
    private static func grabbed(_ radius: Double, y: Double, z: Double, by: Vec3, from: SculptMesh? = nil) throws -> SculptMesh {
        final class Kept: @unchecked Sendable { let lock = NSLock(); var mesh: SculptMesh? }
        let kept = Kept()
        let worker = SculptWorker { event in if case .landed(let m, _, _) = event { kept.lock.withLock { kept.mesh = m } } }
        worker.open(from ?? ball, detail: detail, generation: 1)
        var stroke = SculptStroke(brush: .grab, path: [], radius: radius, strength: 1, symmetry: .x)
        stroke.detail = detail
        let way = Vec3(-1, 0, 0), at = Vec3(5, y, z)
        worker.begin(stroke, along: ModelerRay(origin: at, direction: way), forward: way, outline: radius * 0.4, line: 0, pressure: 1)
        for k in 1...12 { worker.move(ModelerRay(origin: at + by * (Double(k) / 12), direction: way), pressure: 1) }
        worker.end()
        worker.wait()
        return try #require(kept.lock.withLock { kept.mesh })
    }

    /// How far the clay went down, and how far above its lowest the middle is.
    private static func tusks(_ m: SculptMesh) throws -> (low: Double, dip: Double) {
        let low = try #require(m.positions.map(\.y).min()), middle = try #require(m.positions.filter { abs($0.x) < 0.03 }.map(\.y).min())
        return (Double(low), Double(middle - low))
    }

    @Test("Seen from the side, a grab across the outline draws one chin down, not a tusk on each side", arguments: [(0.2, 0.2), (0.45, 0.35)])
    func oneChin(_ y: Double, _ z: Double) throws {
        let by = Vec3(0, -0.6, 0)
        let m = try Self.grabbed(0.7, y: y, z: z, by: by)
        Self.expectSound(m, "chin", corner: 10)
        let one = try Self.tusks(m)
        // The same with a ring on each side, as it was.
        let at = try #require(Self.ball.hit(ModelerRay(origin: Vec3(5, y, z), direction: Vec3(-1, 0, 0)))).point
        var stroke = SculptStroke(brush: .grab, path: [at, at + by], radius: 0.7, strength: 1, symmetry: .x)
        stroke.detail = Self.detail
        let two = try Self.tusks(try Self.ball.stroked(stroke, detail: Self.detail))
        #expect(one.low < -0.18 && one.dip < 0.02, "\(one) and with two rings \(two)")
        #expect(one.dip < two.dip * 0.25, "\(one) and with two rings \(two)")
    }

    @Test("A chin drawn forward from the side in a few pulls stands out furthest in the middle, no arch hung from its sides")
    func noArch() throws {
        // A jaw as it was first drawn: down and forward, three pulls on.
        var m = Self.ball
        for (y, z, by) in [(0.62, 0.72, Vec3(0, -0.12, 0.3)), (0.5, 0.95, Vec3(0, -0.3, 0.1)), (0.25, 0.95, Vec3(0, -0.25, 0.08))] {
            m = try Self.grabbed(0.6, y: y, z: z, by: by, from: m)
        }
        Self.expectSound(m, "jaw", corner: 6)
        // The lowest the front of it hangs, in the middle and off to each side.
        func hangs(_ x: Double) -> Double { m.positions.filter { abs(abs(Double($0.x)) - x) < 0.04 && $0.z > 0.75 }.map { Double($0.y) }.min() ?? 9 }
        let across = [0, 0.15, 0.3, 0.45, 0.6].map(hangs)
        print("[hand] a jaw drawn from the side hangs, from the middle out: \(across)")
        #expect(across[1...].allSatisfy { $0 > across[0] - 0.03 }, "\(across)")
    }

    @Test("From the side a lump at the outline goes on the middle, a neck and not two; an ear, or a lump from the front, goes where it is put")
    func oneNeck() throws {
        let middle = try #require(SculptMiddle.all(.x, middle: nil).first)
        func one(_ from: Vec3, _ way: Vec3) -> Bool {
            SculptOutline.takesMiddle(ModelerRay(origin: from, direction: way), middle, radius: 0.3) { Self.ball.hit($0) }
        }
        #expect(one(Vec3(5, 0.12, -0.2), Vec3(-1, 0, 0)) && one(Vec3(-5, 0.12, -0.2), Vec3(1, 0, 0)))
        #expect(!one(Vec3(5, 1, 0), Vec3(-1, 0, 0)))
        #expect(!one(Vec3(0.9, 1, 5), Vec3(0, 0, -1)))
        let joined = try #require(try SculptLump(at: middle.onto(Vec3(0.5, 0.05, -0.2)), size: 100, metresPerPoint: 0.006).joined(to: Self.ball, softness: 0.5, detail: Self.detail, across: middle))
        let now = try Self.tusks(joined)
        #expect(now.low < -0.2 && now.dip < 0.02, "\(now)")
    }

    @Test("Seen from the side, a grab with clay all round it moves each side's own, as an ear is moved")
    func twoEars() throws {
        let m = try Self.grabbed(0.25, y: 1, z: 0, by: Vec3(0, 0.12, 0))
        let was = Self.ball.positions.filter { abs($0.x) < 0.03 }.map(\.y).max() ?? 0, now = m.positions.filter { abs($0.x) < 0.03 }.map(\.y).max() ?? 1
        #expect(abs(was - now) < 1e-4)
        #expect(m != Self.ball)
    }

    @Test("A small lump just inside the front of the face, from the side, is one nose; further in it is an ear each side, and it says which")
    func oneNoseFromTheSide() throws {
        let middle = try #require(SculptMiddle.all(.x, middle: nil).first)
        func put(z: Double, drag: Double, from: Vec3 = Vec3(-1, 0, 0)) -> SculptLump.Place {
            var l = SculptLump(at: Vec3(0.7, 1, z), size: 14, metresPerPoint: 0.004)
            l.drag(to: drag)
            return l.place(ModelerRay(origin: Vec3(5, 1, z), direction: from), across: middle) { Self.ball.hit($0) }
        }
        #expect(put(z: 0.92, drag: 0) == .middle && put(z: 0.8, drag: 40) == .middle)
        #expect(put(z: 0.8, drag: 0) == .eachSide && put(z: 0, drag: 40) == .eachSide)
        // From in front it is plain to see which.
        let l = SculptLump(at: Vec3(0.7, 1, 0.7), size: 14, metresPerPoint: 0.004)
        #expect(l.place(ModelerRay(origin: Vec3(0.7, 1, 5), direction: Vec3(0, 0, -1)), across: middle) { Self.ball.hit($0) } == .asSeen)
        #expect(SculptLump.Place.asSeen.words == nil && SculptLump.Place.middle.words != SculptLump.Place.eachSide.words)
    }

    @Test("A stroke begun a little off the clay is on it from its edge, with any brush; further off it is nothing",
          arguments: [SculptBrush.smooth, .clay, .crease])
    func begunBeside(_ brush: SculptBrush) throws {
        final class Kept: @unchecked Sendable { let lock = NSLock(); var mesh: SculptMesh? }
        func mark(from x: Double) throws -> SculptMesh? {
            let kept = Kept()
            let worker = SculptWorker { event in if case .landed(let m, _, _) = event { kept.lock.withLock { kept.mesh = m } } }
            worker.open(Self.ball, detail: Self.detail, generation: 1)
            var stroke = SculptStroke(brush: brush, path: [], radius: 0.2, strength: 1, symmetry: [])
            stroke.detail = Self.detail
            func ray(_ x: Double) -> ModelerRay { ModelerRay(origin: Vec3(x, 1, 5), direction: Vec3(0, 0, -1)) }
            worker.begin(stroke, along: ray(x), forward: Vec3(0, 0, -1), beside: 0.06, line: 0, pressure: 1)
            for k in 1...10 { worker.move(ray(x + (0.5 - x) * Double(k) / 10), pressure: 1) }
            worker.end()
            worker.wait()
            return kept.lock.withLock { kept.mesh }
        }
        let m = try #require(try mark(from: 1.04))
        #expect(m != Self.ball)
        #expect(m.positions.count { $0.x < 0.2 } == Self.ball.positions.count { $0.x < 0.2 }, "nothing past where the pointer went")
        #expect(try mark(from: 1.2) == nil)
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

    @Test("Smooth takes down a lump as wide as its ring in a few passes, on coarse clay and on fine", arguments: [0.03, 0.018])
    func smoothTakesALump(_ detail: Double) throws {
        let hit = try #require(Self.ball.hit(ModelerRay(origin: Vec3(0, 1, 5), direction: Vec3(0, 0, -1))))
        let bumped = try #require(try SculptLump(at: hit.point, size: 60, metresPerPoint: 0.006).joined(to: Self.ball, softness: 0.4, detail: detail))
        func high(_ m: SculptMesh) -> Double { Double(m.positions.map(\.z).max() ?? 0) - 1 }
        let live = SculptLive(bumped, detail: detail)
        var stroke = SculptStroke(brush: .smooth, path: [], radius: 0.45, strength: 0.8, symmetry: [])
        stroke.falloff = SculptBrushSettings.standard(for: .smooth).falloff
        var tops = [high(bumped)]
        for k in 0..<4 {
            let way = k % 2 == 0 ? 1.0 : -1.0
            func on(_ x: Double) -> Vec3 { live.hit(ModelerRay(origin: Vec3(x, 1, 5), direction: Vec3(0, 0, -1)))?.point ?? .zero }
            try live.begin(stroke, at: on(-0.4 * way))
            for s in 1...8 { _ = live.move(to: on((-0.4 + 0.1 * Double(s)) * way)) }
            _ = try live.end()
            tops.append(high(live.mesh))
        }
        print("[hand] a lump smoothed at \(detail): \(tops)")
        #expect(tops[4] < tops[0] * 0.4, "\(tops)")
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
