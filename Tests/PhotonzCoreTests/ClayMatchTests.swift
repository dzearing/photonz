import Foundation
@testable import PhotonzCore
import Testing

/// Clay matched to pictures of a subject, and the score that says how far off
/// it is and why (`docs/design/clay-from-pictures.md`).
@Suite("Clay matched to pictures")
struct ClayMatchTests {

    static let toy = ClayToy().mesh()
    static let pictures = ClayToy.pictures(toy)
    static let matched: SculptMesh? = {
        var m = ClayMatcher(pictures: pictures, symmetric: true)
        return try? m.match(detail: 0.012)
    }()

    // MARK: Drawing

    @Test("Clay drawn like a picture lands where the picture has it")
    func drawn() throws {
        let eye = ClayPicture(width: 200, height: 200, yaw: 90, pitch: 0, scale: 500, origin: SIMD2(100, 160))
        // At 90 degrees round, x above 0 faces the eye and the front is on the left.
        let front = eye.at(SIMD3(0, 0, 0.1)), top = eye.at(SIMD3(0, 0.2, 0)), near = eye.at(SIMD3(0.1, 0, 0))
        #expect(abs(front.x - 50) < 0.01 && abs(top.y - 60) < 0.01 && abs(near.z - 0.1) < 1e-5)
        let (p, depth) = Self.toy.drawn(like: eye), b = try #require(p.bounds)
        #expect(abs(b.y.count - 120) < 4, "\(b)")
        let k = 100 * 200 + 100
        #expect(p.mask[k] == 1 && depth[k] > 0.05 && abs(sculptLength(p.normals[k]) - 1) < 1e-3)
        #expect(p.mask[0] == 0 && depth[0] == -.infinity)
    }

    @Test("How far inside the outline a pixel is, and how far outside")
    func inside() {
        var p = ClayPicture(width: 20, height: 20, yaw: 0, pitch: 0, scale: 1, origin: .zero)
        for y in 5..<15 { for x in 5..<15 { p.mask[y * 20 + x] = 1 } }
        let d = p.inside()
        #expect(abs(d[10 * 20 + 5] - 0.5) < 0.01 && abs(d[10 * 20 + 9] - 4.5) < 0.01 && abs(d[10 * 20 + 2] + 2.5) < 0.01)
    }

    // MARK: Matching

    @Test("From a ball's worth of nothing, clay fits every picture: outlines and the way it faces")
    func fits() throws {
        let made = try #require(Self.matched), drawn = ClayToy.pictures(made)
        let score = ClayJudge(wanted: Self.pictures, made: drawn, tall: ClayToy.tall).score(areas: ClayToy.areas)
        #expect(score.outline > 0.975, "\(score.views)")
        #expect(score.facing < 6, "\(score.views)")
        // A side nobody took a picture of, since the two are alike.
        let left = [(yaw: -90.0, pitch: 0.0)]
        let other = ClayJudge(wanted: ClayToy.pictures(Self.toy, views: left), made: ClayToy.pictures(made, views: left), tall: ClayToy.tall).score(areas: [])
        #expect(other.outline > 0.97 && other.facing < 7, "\(other.views)")
    }

    @Test("It is one clean closed surface, alike on both sides, that a brush works on")
    func isClay() throws {
        let made = try #require(Self.matched), q = made.quality
        #expect(q.closed && made.largest.triangles.count == made.triangles.count)
        #expect(q.smallestAngle > 5, "\(q.smallestAngle)")
        var sides: [SIMD3<Int>: Int] = [:]
        func key(_ p: SIMD3<Float>) -> SIMD3<Int> { SIMD3(Int((p.x * 1e5).rounded()), Int((p.y * 1e5).rounded()), Int((p.z * 1e5).rounded())) }
        for p in made.positions { sides[key(p), default: 0] += 1 }
        let alone = made.positions.filter { p in
            let k = key(SIMD3(-p.x, p.y, p.z))
            return !(-1...1).contains { a in (-1...1).contains { b in (-1...1).contains { c in sides[SIMD3(k.x + a, k.y + b, k.z + c)] != nil } } }
        }
        #expect(alone.count < made.positions.count / 200, "\(alone.count) of \(made.positions.count)")
    }

    @Test("Two sides that differ stay different when nobody says they are alike")
    func lopsided() throws {
        let toy = ClayToy(isLopsided: true).mesh(), pictures = ClayToy.pictures(toy, side: 160)
        var m = ClayMatcher(pictures: pictures, symmetric: false)
        let made = try m.match(detail: 0.02)
        #expect(made.quality.closed)
        let box = made.positions.reduce(into: (Float(0), Float(0))) { $0 = (min($0.0, $1.x), max($0.1, $1.x)) }
        #expect(box.1 > -box.0 * 1.1, "\(box)")
    }

    // MARK: The score

    @Test("The same clay has nothing to complain of")
    func same() {
        let score = ClayJudge(wanted: Self.pictures, made: Self.pictures, tall: ClayToy.tall).score(areas: ClayToy.areas)
        #expect(score.isAlike && score.wrong.isEmpty && score.areas.count == ClayToy.areas.count && score.areas.allSatisfy(\.faults.isEmpty))
    }

    @Test("What is wrong is named first: the area, the fault and which way", arguments: [
        ("lobes gone", ClayToy(lobes: 0.02), ["right lobe", "left lobe"], [ClayFault.Kind.short, .flat]),
        ("lobes too big", ClayToy(lobes: 0.75), ["right lobe", "left lobe"], [.out]),
        ("knob set back", ClayToy(knob: 0.1), ["knob"], [.short, .flat]),
        ("knob too long", ClayToy(knob: 0.65), ["knob"], [.out]),
        ("knob too high", ClayToy(knobUp: 0.16), ["knob"], [.moved]),
        ("ridge worn away", ClayToy(ridge: 0), ["ridge"], [.flat, .missingRidge, .short]),
        ("dent filled in", ClayToy(dent: 0), ["dent"], [.flat, .missingGroove, .out]),
        ("crown pressed in", ClayToy(crown: 0.18), ["crown"], [.short, .moved]),
    ] as [(String, ClayToy, [String], [ClayFault.Kind])])
    func faults(_ name: String, _ toy: ClayToy, _ areas: [String], _ kinds: [ClayFault.Kind]) throws {
        let made = ClayToy.pictures(toy.mesh())
        let score = ClayJudge(wanted: Self.pictures, made: made, tall: ClayToy.tall).score(areas: ClayToy.areas)
        let worst = try #require(score.wrong.first, "\(name): nothing said"), fault = try #require(worst.faults.first)
        #expect(areas.contains(worst.name) && kinds.contains(fault.kind), "\(name): \(worst.name), \(worst.faults.map(\.words))")
        #expect(!score.isAlike && fault.amount > 0.001 && !fault.words.contains("\u{2014}"))
    }

    @Test("A good outline alone never passes")
    func outlineIsNotEnough() {
        // The same outline, everything inside it facing straight on.
        let flat = Self.pictures.map { p in
            var p = p
            for k in p.normals.indices where p.mask[k] >= 0.5 { p.normals[k] = SIMD3(0, 0, 1) }
            return p
        }
        let score = ClayJudge(wanted: Self.pictures, made: flat, tall: ClayToy.tall).score(areas: ClayToy.areas)
        #expect(score.outline == 1 && !score.isAlike && score.facing > 20)
    }

    @Test("A landmark is found on the clay by the shape round it, and says how far off it is")
    func marks() throws {
        let mark = ClayMark(name: "knob", picture: 0, x: 0.5, y: 0.49), judge = { (t: ClayToy) in
            ClayJudge(wanted: Self.pictures, made: ClayToy.pictures(t.mesh()), tall: ClayToy.tall).score(areas: [], marks: [mark]).marksOff
        }
        let here = try #require(judge(ClayToy())), up = try #require(judge(ClayToy(knobUp: 0.12)))
        #expect(here < 0.005 && up > 0.02 && up < 0.09, "\(here) \(up)")
        let told = ClayJudge(wanted: Self.pictures, made: Self.pictures, tall: ClayToy.tall)
            .score(areas: [], marks: [ClayMark(name: "a", picture: 0, x: 0.5, y: 0.5, on: [0.5, 0.6])])
        #expect(abs((told.marksOff ?? 0) - 0.1 * 0.31 / 0.24) < 0.002)
    }

    // MARK: Where the pictures stand

    static func shot(_ mesh: SculptMesh, yaw: Double, side: Int, scale: Float, x: Float, y: Float) -> ClayShot {
        let p = mesh.drawn(like: ClayPicture(width: side, height: side, yaw: yaw, pitch: 0, scale: scale, origin: SIMD2(x, y))).picture
        return ClayShot(width: side, height: side, mask: p.mask, yaw: yaw, pitch: 0)
    }

    @Test("Pictures of any size and framing find their place from their outlines")
    func placed() throws {
        let shots = [Self.shot(Self.toy, yaw: 0, side: 400, scale: 1200, x: 190, y: 350), Self.shot(Self.toy, yaw: 90, side: 300, scale: 700, x: 170, y: 230)]
        let out = try ClayPlacing.placed(shots, height: ClayToy.tall)
        for (i, scale) in [Float(1200), 700].enumerated() {
            let known = try #require(out[i].known)
            #expect(abs(known.scale / scale - 1) < 0.03, "\(known) \(scale)")
        }
        // A smaller copy of the same picture gives the same clay.
        let crop = try #require(ClayPlacing.crop(out[0])), p = ClayPlacing.framed(out[0], crop, side: 128), b = try #require(p.bounds)
        #expect(b.y.count > 105 && b.y.count < 116, "\(b)")
        #expect(abs(p.at(SIMD3(0, ClayToy.tall, 0)).y - Float(b.y.lowerBound)) < 4)
    }

    @Test("A picture with nothing in it, or none of them level, is refused in words")
    func refusals() {
        let empty = ClayShot(width: 50, height: 50, mask: [Float](repeating: 0, count: 2500), yaw: 0, pitch: 0)
        #expect(throws: SculptError.self) { try ClayPlacing.placed([empty], height: 1) }
        var high = Self.shot(Self.toy, yaw: 0, side: 100, scale: 300, x: 50, y: 85)
        high.pitch = 40
        #expect(throws: SculptError.self) { try ClayPlacing.placed([high], height: 1) }
    }

    @Test("A picture a little off slides onto the clay")
    func nudged() {
        let clay = Self.pictures[0]
        var off = clay
        // What it shows is right; where it thinks the model is is not.
        off.origin.x += 5
        off.scale *= 1.02
        let back = ClayPlacing.nudged(off, onto: Self.toy.drawn(like: off).picture)
        #expect(abs(back.origin.x - clay.origin.x) < 2 && abs(back.scale / clay.scale - 1) < 0.012, "\(back.origin) \(back.scale / clay.scale)")
    }

    @Test("A picture said to be from the wrong angle is found to be from the right one")
    func turned() {
        let sure = [Self.pictures[0], Self.pictures[1]], hub = SIMD3<Float>(0, 0.12, 0)
        let real = ClayToy.pictures(Self.toy, views: [(yaw: 38, pitch: 9)])[0]
        for about in [hub, nil] {
            let back = ClayPlacing.turned(real.from(yaw: 46, pitch: 0, about: hub), onto: Self.toy, sure: sure, hub: about)
            #expect(abs(back.yaw - 38) < 2 && abs(back.pitch - 9) < 2, "\(back.yaw) \(back.pitch)")
            #expect(abs(back.at(hub).x - real.at(hub).x) < 3 && abs(back.at(hub).y - real.at(hub).y) < 3)
        }
        #expect(abs(real.yaw - 38) < 0.01 && abs(real.pitch - 9) < 0.01 && !real.isSquare && sure[1].isSquare)
    }

    // MARK: The whole of it

    static let work: Task<(ClayWork, ClayWork.Made), Error> = Task {
        // Three photos, each framed its own way.
        let photos = ClayToy.views.enumerated().map { i, v in
            let eye = ClayPicture(width: 420, height: 420, yaw: v.yaw, pitch: 0, scale: 1300, origin: SIMD2(210, 370))
            return ClayToy.photo(toy.drawn(like: eye).picture, yaw: v.yaw == 45 ? 38 : v.yaw)
        }
        var work = ClayWork(photos: photos, height: Double(ClayToy.tall))
        work.symmetric = true
        work.detail = 0.003
        work.areas = [ClayArea(name: "all of it", boxes: [0: .init(x: 0, y: 0, width: 1, height: 1)])]
        return (work, try await work.matched(read: ClayToy.reader))
    }

    @Test("Pictures in, clay and its score out")
    func whole() async throws {
        let (_, made) = try await Self.work.value
        #expect(made.mesh.quality.closed && made.middle != nil)
        #expect(made.score.outline > 0.98 && made.score.areas.count == 1, "\(made.score.views)")
        // Against the toy itself, not what the made up reader says of it.
        // It stands with its own middle over the origin, so slid back first.
        func middle(_ m: SculptMesh) -> Float { ((m.positions.map(\.z).min() ?? 0) + (m.positions.map(\.z).max() ?? 0)) / 2 }
        let back = middle(Self.toy) - middle(made.mesh)
        let slid = SculptMesh(positions: made.mesh.positions.map { $0 + SIMD3(0, 0, back) }, triangles: made.mesh.triangles)
        let truth = ClayJudge(wanted: Self.pictures, made: ClayToy.pictures(slid), tall: ClayToy.tall).score(areas: [])
        #expect(truth.outline > 0.97 && truth.facing < 8, "\(truth.views)")
        let top = made.mesh.positions.map(\.y).max() ?? 0, foot = made.mesh.positions.map(\.y).min() ?? 1
        #expect(abs(top - foot - ClayToy.tall) < 0.004 && abs(foot) < 0.004, "\(foot) \(top)")
        #expect(made.seconds["matching"] != nil)
    }

    @Test("A sculpt already there is scored the same way, and a wrong one fails")
    func scored() async throws {
        let (work, _) = try await Self.work.value
        async let good = work.scored(Self.toy, read: ClayToy.reader)
        async let bad = work.scored(ClayToy(lobes: 0.02, knob: 0.02).mesh(), read: ClayToy.reader)
        let (a, b) = try await (good.score, bad.score)
        #expect(a.outline > 0.95, "\(a.views)")
        #expect(!b.isAlike && b.facing > a.facing + 3 && b.outline < 0.95, "\(b.views)")
    }

    @Test("A sculpt that goes on where its pictures stop is laid over the piece they show", arguments: [true, false])
    func goesOn(_ isFootOff: Bool) async throws {
        // The lowest or the highest quarter is off the picture.
        let photos = ClayToy.views.map { v in
            let eye = ClayPicture(width: 400, height: 400, yaw: v.yaw, pitch: 0, scale: 1700, origin: SIMD2(200, isFootOff ? 502 : 320))
            return ClayToy.photo(Self.toy.drawn(like: eye).picture, yaw: v.yaw)
        }
        var work = ClayWork(photos: photos, height: Double(ClayToy.tall))
        let box = try #require(Self.toy.bounds)
        work.at = SIMD3(Float((box.0.x + box.1.x) / 2), Float(box.0.y), Float((box.0.z + box.1.z) / 2))
        let score = try await work.scored(Self.toy, read: ClayToy.reader).score
        // As it scores when all of it shows.
        #expect(score.outline > 0.985 && score.facing < 12, "\(score.views)")
    }

    // MARK: Into the model

    @Test("The clay takes the place of the sculpt that was there, or is a new one, and brushes work on it")
    func intoTheModel() throws {
        let made = try #require(Self.matched)
        var body = ModelerBody()
        _ = try body.runSculpt(.matched(made, detail: 0.003, middle: 0, on: nil), last: nil)
        #expect(body.sculpts?.count == 1)
        let first = try #require(body.sculpts?.first)
        #expect(first.value.symmetry == true && first.value.mesh.triangles.count == made.triangles.count)
        _ = try body.runSculpt(.matched(Self.toy, detail: 0.004, middle: nil, on: nil), last: nil)
        #expect(body.sculpts?.count == 2)
        let open = SculptMesh(positions: [.zero, SIMD3(1, 0, 0), SIMD3(0, 1, 0)], triangles: [SIMD3(0, 1, 2)])
        #expect(throws: ModelerStepFailure.self) { try body.runSculpt(.matched(open, detail: 0.1, middle: nil, on: nil), last: nil) }
    }

    // MARK: Light

    @Test("Clay drawn in a picture's light is as bright where it faces the same way")
    func light() {
        let p = Self.pictures[0], lamp = ClayReading.unit3(SIMD3<Float>(0.5, 0.6, 0.6))
        var rgba = [UInt8](repeating: 255, count: p.mask.count * 4)
        for k in p.mask.indices {
            let c = p.mask[k] >= 0.5 ? 0.15 + 0.6 * max(sculptDot(p.normals[k], lamp), 0) : 0
            for a in 0..<3 { rgba[k * 4 + a] = UInt8(pow(c, 1 / 2.2) * 255) }
        }
        let made = ClayLight(rgba: rgba, facing: p.normals, mask: p.mask, width: p.width, height: p.height).lit(p.normals, mask: p.mask)
        let on = p.mask.indices.filter { p.mask[$0] >= 0.5 }, off = on.reduce(0.0) { $0 + abs(Double(made[$1 * 4]) - Double(rgba[$1 * 4])) } / Double(on.count)
        #expect(off < 9, "\(off)")
        #expect(made[0] == ClayLight.ground)
        // A way of facing the picture never showed is no darker than what it did.
        let half = p.normals.indices.map { p.normals[$0].x < 0.2 ? p.mask[$0] : 0 }
        let guessed = ClayLight(rgba: rgba, facing: p.normals, mask: half, width: p.width, height: p.height).lit([SIMD3(1, 0, 0), SIMD3(0.9, -0.4, 0.1)], mask: [1, 1])
        #expect(guessed[0] > 60 && guessed[4] > 60, "\(guessed)")
    }
}
