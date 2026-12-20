import Foundation
import Testing
@testable import PhotonzCore

/// Cutting a body into panels: the gap, the rolled edges, the thickness.
@Suite("Panels cut from smooth bodies")
struct ModelerPanelTests {

    /// A box `w` by `h` by `d` made smooth, its middle at the origin's height.
    static func pebble(_ w: Double = 2, _ h: Double = 1, _ d: Double = 1) throws -> (ModelerBody, Int) {
        var body = ModelerBody()
        let base = try body.draw(.polygon([Vec3(-w / 2, 0, -d / 2), Vec3(-w / 2, 0, d / 2), Vec3(w / 2, 0, d / 2), Vec3(w / 2, 0, -d / 2)]), on: .plane(.ground))
        let top = try body.pushPull(base, by: h)
        let cage = try body.smooth(solidWith: top)
        return (body, cage)
    }

    /// A rectangle with round corners, standing at `z`.
    static func door(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, corner r: Double, z: Double) -> ModelerSweepPath {
        func p(_ x: Double, _ y: Double) -> Vec3 { Vec3(x, y, z) }
        let k = r * (1 - 0.5.squareRoot())
        guard r > 0 else {
            return ModelerSweepPath(start: p(x0, y0), segments: [.line(to: p(x1, y0)), .line(to: p(x1, y1)), .line(to: p(x0, y1)), .line(to: p(x0, y0))], closed: true)
        }
        return ModelerSweepPath(start: p(x0 + r, y0), segments: [
            .line(to: p(x1 - r, y0)), .arc(through: p(x1 - k, y0 + k), to: p(x1, y0 + r)),
            .line(to: p(x1, y1 - r)), .arc(through: p(x1 - k, y1 - k), to: p(x1 - r, y1)),
            .line(to: p(x0 + r, y1)), .arc(through: p(x0 + k, y1 - k), to: p(x0, y1 - r)),
            .line(to: p(x0, y0 + r)), .arc(through: p(x0 + k, y0 + k), to: p(x0 + r, y0)),
        ], closed: true)
    }

    /// Each gap read straight from the drawn triangles, with nothing of how
    /// it was made: from every place on one piece's walls to the other piece.
    static func gap(from a: ModelerSkinMesh, to b: ModelerSkinMesh, deep: Double) -> (Double, Double) {
        // A wall's corners are lit into the gap; the ones at its top.
        var lo = Double.infinity, hi = 0.0
        var tried = 0
        let tris = b.corners
        for (p, q) in a.edgeLines.flatMap({ zip($0, $0.dropFirst()) }) {
            let m = (p + q) * 0.5 - Vec3.zero
            var best = Double.infinity
            for t in tris { best = min(best, (ModelerSheet.closest(m, t.0, t.1, t.2).0 - m).length) }
            lo = min(lo, best); hi = max(hi, best)
            tried += 1
        }
        return tried == 0 ? (0, .infinity) : (lo, hi)
    }

    @Test("A door cut from a smooth body has an even 4 mm gap all the way round")
    func door() throws {
        var (body, cage) = try Self.pebble()
        let line = try body.addPath(Self.door(-0.35, 0.28, 0.3, 0.72, corner: 0.06, z: 1))
        let before = body.finishedPieces().count
        #expect(before == 0)
        let start = Date()
        let cut = try body.cutPanel(cage, .init(path: line))
        print("[panels] door worked out in \(Date().timeIntervalSince(start) * 1000) ms")
        let pieces = body.finishedPieces()
        #expect(pieces.count == 2)
        let found = (pieces.first { $0.isPanel }, pieces.first { !$0.isPanel })
        let door = try #require(found.0), rest = try #require(found.1)
        print("[panels] door \(door.mesh.triangles.count) triangles, body \(rest.mesh.triangles.count), area \(door.area)")
        #expect(abs(door.area - 0.65 * 0.44) < 0.02)
        #expect(door.center.z > 0.2)
        let g = try #require(body.gaps().first)
        print("[panels] gap \(g.narrowest * 1000) to \(g.widest * 1000) mm over \(g.length) m")
        #expect(g.cut == cut && g.asked == 0.004)
        #expect(abs(g.narrowest - 0.004) < 1e-4 && abs(g.widest - 0.004) < 1e-4)
        #expect(g.length > 1.9)
        let seen = Self.gap(from: door.mesh, to: rest.mesh, deep: 0.012)
        print("[panels] read from the triangles \(seen.0 * 1000) to \(seen.1 * 1000) mm")
        #expect(abs(seen.0 - 0.004) < 1e-4 && abs(seen.1 - 0.004) < 1e-4)
        #expect(door.mesh.triangles.count < 20_000)
        _ = cage
    }

    static func show(_ name: String, _ meshes: [ModelerSkinMesh], _ view: SkinStripes.View = .init()) {
        guard let folder = ProcessInfo.processInfo.environment["PHOTONZ_STRIPES"], let image = SkinStripes.picture(meshes, view) else { return }
        SkinStripes.save(image, URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }

    @Test("What a cut may be, on one body", arguments: ["sharp", "no gap", "no roll", "line", "through", "two", "open", "in", "out", "wide"])
    func cuts(_ kind: String) throws {
        var (body, cage) = try Self.pebble()
        let z = 1.0
        var pieces = 2, gaps = 1
        switch kind {
        case "sharp": try body.cutPanel(cage, .init(path: body.addPath(Self.door(-0.35, 0.28, 0.3, 0.72, corner: 0, z: z))))
        case "no gap": try body.cutPanel(cage, .init(path: body.addPath(Self.door(-0.35, 0.28, 0.3, 0.72, corner: 0.06, z: z)), gap: 0))
        case "no roll": try body.cutPanel(cage, .init(path: body.addPath(Self.door(-0.35, 0.28, 0.3, 0.72, corner: 0.06, z: z)), roll: 0))
        case "line":
            // Straight over the whole body: in two, all the way round.
            try body.cutPanel(cage, .init(path: body.addPath(.init(start: Vec3(0.2, -0.5, 1), segments: [.line(to: Vec3(0.2, 1.5, 1))])), along: Vec3(0, 0, -1), through: true))
        case "through":
            try body.cutPanel(cage, .init(path: body.addPath(Self.door(-0.35, 0.28, 0.3, 0.72, corner: 0.06, z: z)), through: true))
            (pieces, gaps) = (3, 1)
        case "two":
            try body.cutPanel(cage, .init(path: body.addPath(Self.door(-0.35, 0.28, 0.3, 0.72, corner: 0.06, z: z))))
            try body.cutPanel(cage, .init(path: body.addPath(.init(start: Vec3(0, 0.1, z), segments: [.line(to: Vec3(0, 0.9, z))]))))
            (pieces, gaps) = (3, 2)
        case "open":
            let cut = try body.cutPanel(cage, .init(path: body.addPath(Self.door(-0.35, 0.28, 0.3, 0.72, corner: 0.06, z: z))))
            _ = cut
            let id = try #require(body.finishes?[cage]?.panels?.keys.first)
            try body.removeFinish(id)
            (pieces, gaps) = (1, 1)
        case "in": 
            try body.cutPanel(cage, .init(path: body.addPath(Self.door(-0.35, 0.28, 0.3, 0.72, corner: 0.06, z: z))))
            try body.thicken(cage, by: 0.01)
        case "out":
            try body.cutPanel(cage, .init(path: body.addPath(Self.door(-0.35, 0.28, 0.3, 0.72, corner: 0.06, z: z))))
            try body.thicken(cage, by: -0.01)
        default: try body.cutPanel(cage, .init(path: body.addPath(Self.door(-0.35, 0.28, 0.3, 0.72, corner: 0.06, z: z)), gap: 0.03, roll: 0.01, depth: 0.05))
        }
        let made = body.finishedPieces(), g = body.gaps()
        print("[panels] \(kind): \(made.map { "\($0.isPanel ? "panel" : "body") area \(($0.area * 1e4).rounded() / 1e4) closed \($0.closed) volume \(($0.volume * 1e5).rounded() / 1e5) tris \($0.mesh.triangles.count)" }) gaps \(g.map { "\(($0.narrowest * 1e5).rounded() / 100) to \(($0.widest * 1e5).rounded() / 100) over \(($0.length * 1e3).rounded() / 1e3)" })")
        #expect(made.count == pieces)
        #expect(g.count == gaps)
        for x in g { 
            // Round the outside of a sharp corner the gap is measured slantwise.
            let by = kind == "sharp" ? 0.42 * x.asked : max(1e-4, 0.04 * x.asked)
            #expect(abs(x.narrowest - x.asked) < by && abs(x.widest - x.asked) < by) }
        if kind == "in" || kind == "out" {
            for p in made { #expect(p.closed); #expect(abs(p.volume / (p.area * 0.01) - 1) < 0.1) }
        }
        Self.show("cut-\(kind.replacingOccurrences(of: " ", with: "-"))", made.map(\.mesh), .init(yaw: 20, pitch: 18))
    }

    @Test("A panel follows its curve and its body, and is stored")
    func follows() throws {
        var (body, cage) = try Self.pebble()
        let line = try body.addPath(Self.door(-0.35, 0.28, 0.3, 0.72, corner: 0.06, z: 1))
        let cut = try body.cutPanel(cage, .init(path: line))
        let panel = try #require(body.finishes?[cage]?.panels?.keys.first)
        func door(_ b: ModelerBody) throws -> ModelerPanelMesh { try #require(b.finishedPieces(detail: .coarse).first { $0.id == panel }) }
        let was = try door(body)
        // Kept as what was asked for, and read back the same.
        let read = try JSONDecoder().decode(ModelerBody.self, from: JSONEncoder().encode(body))
        #expect(read.finishes == body.finishes)
        #expect(try door(read).area == was.area)
        // Its curve moved, the panel is the same one somewhere else.
        var moved = body
        try moved.movePaths([line], .move(Vec3(0.2, 0, 0)))
        let there = try door(moved)
        #expect(abs(there.center.x - was.center.x - 0.2) < 0.02)
        // Numbers changed on the cut that is there.
        try moved.setCut(cut) { $0.gap = 0.01 }
        let wide = try #require(moved.gaps().first)
        #expect(wide.asked == 0.01 && abs(wide.widest - 0.01) < 2e-4)
        // The cut taken away, the body is whole.
        try moved.removeFinish(cut)
        #expect(moved.finishes == nil && moved.finishedPieces().isEmpty)
        // A curve in use is kept.
        #expect(throws: ModelerError.self) { var b = body; try b.removePath(line) }
        // Carried off the body it lands on nothing; the body is drawn whole.
        var off = body
        try off.movePaths([line], .move(Vec3(0, 5, 0)))
        #expect(off.finishProblem(cage)?.contains("does not land") == true)
        #expect(off.finishedPieces().isEmpty)
        #expect(off.mesh(detail: .coarse).surfaceNames.contains("Cage\(cage)"))
    }

    @Test("A cut running down a sharp crease has its whole gap, rolled or not", arguments: [0.0, 0.01])
    func downACrease(_ roll: Double) throws {
        // A tent of two flats, its ridge along x, cut along the ridge.
        func line(_ b: inout ModelerBody, _ a: Vec3, _ z: Vec3) throws -> Int { try b.addPath(.init(start: a, segments: [.line(to: z)])) }
        var body = ModelerBody()
        let ridge = try line(&body, Vec3(0, 0.5, 0), Vec3(2, 0.5, 0))
        var sides: [Int] = []
        for z in [0.5, -0.5] {
            let c = [try line(&body, Vec3(2, 0.5, 0), Vec3(2, 0, z)), try line(&body, Vec3(2, 0, z), Vec3(0, 0, z)), try line(&body, Vec3(0, 0, z), Vec3(0, 0.5, 0))]
            sides.append(try body.addSkin(.init(kind: .edges, curves: ([ridge] + c).map(ModelerSkin.Curve.path))))
        }
        let tent = try body.joinSkins(sides)
        let cut = try line(&body, Vec3(-1, 1, 0), Vec3(3, 1, 0))
        try body.cutPanel(tent, .init(path: cut, gap: 0.03, roll: roll, along: Vec3(0, 1, 0)))
        let g = try #require(body.gaps().first)
        print("[panels] down a crease, roll \(roll): \(g.narrowest * 1000) to \(g.widest * 1000) mm over \(g.length) m")
        #expect(body.finishedPieces().count == 2)
        #expect(g.narrowest > 0.0285 && g.widest < 0.0345 && g.length > 1.9)
    }

    @Test("One panel kept alone is a closed part of its own, and the rest comes back")
    func alone() throws {
        var (body, cage) = try Self.pebble()
        body.cages?[cage]?.renderLevel = 2
        let line = try body.addPath(Self.door(-0.35, 0.28, 0.3, 0.72, corner: 0.06, z: 1))
        try body.cutPanel(cage, .init(path: line))
        let door = try #require(body.finishedPieces().first { $0.isPanel })
        let whole = body.gaps()
        try body.thicken(cage, by: 0.01)
        // Kept alone: the rest of the body goes, though it was never a panel.
        try body.keepPanel(door.id)
        var left = body.finishedPieces()
        #expect(left.map(\.id) == [door.id])
        #expect(left[0].closed && left[0].volume > 0.002 && abs(left[0].area - door.area) < 1e-9)
        // Its gap is still measured against the edge it was cut from.
        #expect(abs(body.gaps()[0].narrowest - whole[0].narrowest) < 1e-6)
        #expect(throws: ModelerError.self) { try body.removeFinish(door.id) }
        #expect(body.finishedPieces().count == 1)
        // Cut again, right over the body: the door's halves are panels, and
        // both halves of the rest stay away.
        let across = try body.addPath(ModelerSweepPath(start: Vec3(0, 0, 1), segments: [.line(to: Vec3(0, 1, 1))]))
        try body.cutPanel(cage, .init(path: across))
        left = body.finishedPieces()
        #expect(left.count == 2 && left.allSatisfy { $0.isPanel })
        #expect(left.contains { $0.id == door.id })
        // It is stored, and the rest comes back.
        let again = try JSONDecoder().decode(ModelerBody.self, from: JSONEncoder().encode(body))
        #expect(again.finishedPieces().map(\.id) == left.map(\.id))
        try body.restorePanel(cage)
        #expect(body.finishedPieces().count == 3)
        // The rest alone: every panel goes.
        try body.keepPanel(cage)
        #expect(body.finishedPieces().map(\.isPanel) == [false])
    }

    @Test("A piece taken out never stops the rest having a wall")
    func wallPastOpenings() throws {
        // A box with one hard corner too tight for the wall, cut away.
        var (body, cage) = try Self.pebble()
        body.cages?[cage]?.renderLevel = 2
        let cageNow = try #require(body.cages?[cage])
        let hard = cageNow.faces.flatMap { f in f.indices.map { ModelerCage.EdgeKey(f[$0], f[($0 + 1) % f.count]) } }
            .filter { cageNow.points[$0.a].x > 0.9 && cageNow.points[$0.b].x > 0.9 }
        for e in hard { body.cages?[cage]?.setCrease(e, 0.9) }
        let line = try body.addPath(Self.door(-0.35, 0.28, 0.3, 0.72, corner: 0.06, z: 1))
        try body.cutPanel(cage, .init(path: line, gap: 0.03, roll: 0.01))
        let door = try #require(body.finishedPieces().first { $0.isPanel }).id
        #expect(throws: ModelerError.self) { var b = body; try b.thicken(cage, by: 0.15) }
        try body.keepPanel(door)
        try body.thicken(cage, by: 0.15)
        #expect(body.finishedPieces().allSatisfy { $0.closed && $0.volume > 0 })
    }

    @Test("A model of many cut parts keeps every part worked out")
    func manyPartsStayWorkedOut() throws {
        var (body, cage) = try Self.pebble()
        body.cages?[cage]?.renderLevel = 1
        let line = try body.addPath(Self.door(-0.35, 0.28, 0.3, 0.72, corner: 0.06, z: 1))
        // Twenty-six panels, each a little different, as parts are.
        let parts = try (0..<26).map { i in
            var b = body
            try b.cutPanel(cage, .init(path: line, gap: 0.05 + 0.0005 * Double(i), roll: 0.02))
            return b
        }
        func ask() -> Double {
            let start = Date()
            for p in parts { _ = p.finishedPieces() }
            return Date().timeIntervalSince(start)
        }
        _ = ask()
        // Asked again, none is cut again.
        let again = ask(), cut = Date()
        var fresh = body
        try fresh.cutPanel(cage, .init(path: line, gap: 0.0655, roll: 0.02))
        #expect(again < Date().timeIntervalSince(cut) * 4)
    }

    @Test("What cannot be done is refused in a sentence")
    func refusals() throws {
        var (body, cage) = try Self.pebble()
        let line = try body.addPath(Self.door(-0.35, 0.28, 0.3, 0.72, corner: 0.06, z: 1))
        let far = try body.addPath(Self.door(5, 5, 6, 6, corner: 0, z: 1))
        func why(_ work: (inout ModelerBody) throws -> Void) -> String {
            var b = body
            do { try work(&b) } catch ModelerError.wouldBreak(let w) { #expect(b == body || !(b.finishes ?? [:]).isEmpty); return w } catch { return "\(error)" }
            return "done"
        }
        let said = [
            why { try $0.cutPanel(cage, .init(path: far)) }, why { try $0.cutPanel(cage, .init(path: 99)) }, why { try $0.cutPanel(cage, .init(path: line, gap: 0, roll: 0)) },
            why { try $0.cutPanel(cage, .init(path: line, gap: 2)) }, why { try $0.cutPanel(cage, .init(path: line, gap: -1)) }, why { try $0.thicken(cage, by: 0.6) },
            why { try $0.cutPanel(cage, .init(path: line, roll: 0.02)); try $0.thicken(cage, by: 0.01) }, why { try $0.removeFinish(77) },
        ]
        said.forEach { print("[panels] refused: \($0)") }
        #expect(said.allSatisfy { $0 != "done" && $0.count > 15 })
        var solid = ModelerBody()
        let f = try solid.draw(.polygon([Vec3(0, 0, 0), Vec3(0, 0, 1), Vec3(1, 0, 1), Vec3(1, 0, 0)]), on: .plane(.ground))
        let top = try solid.pushPull(f, by: 1)
        #expect(throws: ModelerError.self) { try solid.cutPanel(top, .init(path: 1)) }
    }

    @Test("Surfaces, joins of them and swept bodies are cut and thickened too", arguments: ["surface", "join", "sweep", "hollow"])
    func others(_ kind: String) throws {
        func circle(_ c: Vec3, _ r: Double, _ x: Vec3, _ y: Vec3) -> ModelerSweepPath {
            .init(start: c + x * r, segments: [.arc(through: c + y * r, to: c - x * r), .arc(through: c - y * r, to: c + x * r)], closed: true)
        }
        var body: ModelerBody, target = 0, pieces = 2
        switch kind {
        case "surface":
            let (b, c) = try SkinKit.body(SkinKit.bonnet)
            body = b
            target = try body.addSkin(.init(kind: .loft, curves: c))
        case "join":
            body = try ModelerSkinStripesTests().pair(.tangent)
            target = try body.joinSkins(Array((body.skins ?? [:]).keys).sorted())
        default:
            body = ModelerBody()
            // A pipe with a bend in it, open at both ends when hollow.
            let path = ModelerSweepPath(start: Vec3(0, 0.2, 0), segments: [.line(to: Vec3(0.4, 0.2, 0)), .arc(through: Vec3(0.4 + 0.2 * sin(.pi / 4), 0.2, 0.2 * (1 - cos(.pi / 4))), to: Vec3(0.6, 0.2, 0.2)), .line(to: Vec3(0.6, 0.2, 0.6))])
            target = try body.addSweep(ModelerSweep(profile: .init(outline: .circle(centre: .init(0, 0), radius: 0.06)), path: path, capped: kind != "hollow"))
        }
        let shell = try #require(body.skinBoxForTest)
        let (lo, hi) = shell, m = (lo + hi) * 0.5, size = hi - lo
        if kind == "hollow" {
            pieces = 1
        } else {
            let across = size.y < min(size.x, size.z) || kind == "join"
            let r = 0.18 * min(size.x, across ? size.z : size.y)
            let ring = across ? circle(Vec3(kind == "sweep" ? lo.x + 0.2 : m.x, hi.y + 0.1, kind == "sweep" ? 0 : m.z), kind == "sweep" ? 0.03 : r, Vec3(0, 0, 1), Vec3(1, 0, 0)) : circle(Vec3(m.x, m.y, hi.z), r, Vec3(1, 0, 0), Vec3(0, 1, 0))
            let line = try body.addPath(ring)
            try body.cutPanel(target, .init(path: line, gap: 0.004, roll: 0.0015, depth: 0.005))
        }
        try body.thicken(target, by: 0.003)
        let made = body.finishedPieces(), g = body.gaps()
        print("[panels] \(kind): \(made.map { "\($0.isPanel ? "panel" : "body") area \(($0.area * 1e4).rounded() / 1e4) closed \($0.closed) volume \(($0.volume * 1e7).rounded() / 1e7) tris \($0.mesh.triangles.count)" }) gaps \(g.map { "\(($0.narrowest * 1e5).rounded() / 100) to \(($0.widest * 1e5).rounded() / 100) over \(($0.length * 1e3).rounded() / 1e3)" })")
        Self.show("other-\(kind)", made.map(\.mesh), .init(yaw: 25, pitch: 35))
        #expect(made.count == pieces)
        for p in made { #expect(p.closed); #expect(abs(p.volume / (p.area * 0.003) - 1) < 0.1) }
        for x in g { #expect(abs(x.narrowest - x.asked) < 1e-4 && abs(x.widest - x.asked) < 1e-4) }
    }
}

extension ModelerBody {
    /// The box round everything drawn.
    var skinBoxForTest: (Vec3, Vec3)? {
        let all = mesh(detail: .coarse).positions.map { Vec3(Double($0.x), Double($0.y), Double($0.z)) }
        guard let f = all.first else { return nil }
        return all.reduce((f, f)) { (Vec3(min($0.0.x, $1.x), min($0.0.y, $1.y), min($0.0.z, $1.z)), Vec3(max($0.1.x, $1.x), max($0.1.y, $1.y), max($0.1.z, $1.z))) }
    }
}

/// Soft edges between two drawn surfaces.
@Suite("Soft edges between surfaces")
struct ModelerEdgeBlendTests {

    /// Two flats, 1 long and 0.5 deep, meeting square along the x axis.
    static func angle(_ body: inout ModelerBody) throws -> (Int, Int, Int) {
        func line(_ a: Vec3, _ b: Vec3) throws -> Int { try body.addPath(.init(start: a, segments: [.line(to: b)])) }
        let s = try line(Vec3(0, 0, 0), Vec3(1, 0, 0))
        let (a, b, c) = (try line(Vec3(1, 0, 0), Vec3(1, 0, 0.5)), try line(Vec3(1, 0, 0.5), Vec3(0, 0, 0.5)), try line(Vec3(0, 0, 0.5), Vec3(0, 0, 0)))
        let (d, e, f) = (try line(Vec3(1, 0, 0), Vec3(1, 0.5, 0)), try line(Vec3(1, 0.5, 0), Vec3(0, 0.5, 0)), try line(Vec3(0, 0.5, 0), Vec3(0, 0, 0)))
        return (s, try body.addSkin(.init(kind: .edges, curves: [s, a, b, c].map(ModelerSkin.Curve.path))), try body.addSkin(.init(kind: .edges, curves: [s, d, e, f].map(ModelerSkin.Curve.path))))
    }

    @Test("A round of one radius between two flats is a true arc")
    func even() throws {
        var body = ModelerBody()
        let (s, _, _) = try Self.angle(&body)
        let id = try body.softenSeam(.path(s), radii: [.init(at: 0, radius: 0.1)])
        let target = try #require(body.finishHolding(id))
        let made = try body.finished(target, detail: .standard)
        let piece = try #require(made.pieces.first)
        let on = Set(piece.mesh.triangles.enumerated().filter { piece.owner[$0.offset] == id }.flatMap { [$0.element.0, $0.element.1, $0.element.2] })
        let r = on.map { hypot(piece.mesh.positions[$0].y - 0.1, piece.mesh.positions[$0].z - 0.1) }
        print("[panels] round of 100 mm: \(r.min()! * 1000) to \(r.max()! * 1000) mm, strip \(made.blends.first!.area), tris \(piece.mesh.triangles.count)")
        #expect((r.min() ?? 0) > 0.0999 && (r.max() ?? 1) < 0.1001)
        let strip = made.blends.first?.area ?? 0
        #expect(abs(strip - 0.05 * Double.pi) < 1e-3)
        let whole: Double = 0.8 + 0.05 * Double.pi
        #expect(abs(piece.area - whole) < 1e-3)
        let round: Double = 2 * (1 + 0.8 + 0.05 * Double.pi) + 0.01
        #expect(Self.openLength(piece.mesh) < round)
    }

    /// How long the edges no second triangle shares are.
    static func openLength(_ m: ModelerSkinMesh) -> Double {
        struct Side: Hashable { var a: Vec3, b: Vec3 }
        var sides: [Side: Int] = [:]
        for t in m.triangles { for (i, j) in [(t.0, t.1), (t.1, t.2), (t.2, t.0)] {
            let (p, q) = (m.positions[i], m.positions[j])
            if let n = sides[Side(a: q, b: p)] { sides[Side(a: q, b: p)] = n == 1 ? nil : n - 1 } else { sides[Side(a: p, b: q), default: 0] += 1 }
        } }
        return sides.reduce(0) { $0 + ($1.key.a - $1.key.b).length * Double($1.value) }
    }

    /// The bend of the drawn section at a strip's edge, against the surface's.
    @Test("A radius typed at places along the edge is that radius there", arguments: [ModelerSkin.Meeting.tangent, .curvature])
    func changing(_ meets: ModelerSkin.Meeting) throws {
        var body = ModelerBody()
        let (s, _, _) = try Self.angle(&body)
        let id = try body.softenSeam(.path(s), radii: [.init(at: 0, radius: 0.03), .init(at: 0.5, radius: 0.12), .init(at: 1, radius: 0.05)], meets: meets)
        let target = try #require(body.finishHolding(id))
        let made = try body.finished(target, detail: .standard)
        let piece = try #require(made.pieces.first)
        let strip = piece.mesh.triangles.enumerated().filter { piece.owner[$0.offset] == id }.flatMap { [$0.element.0, $0.element.1, $0.element.2] }
        // How far back each flat was cut is the radius.
        let cutBack = strip.map { piece.mesh.positions[$0] }.filter { $0.y < 1e-9 }.sorted { $0.x < $1.x }
        func back(_ x: Double) -> Double {
            guard let k = cutBack.indices.first(where: { cutBack[$0].x >= x - 1e-9 }) else { return -1 }
            let (p, q) = (cutBack[max(0, k - 1)], cutBack[k])
            return q.x - p.x > 1e-9 ? p.z + (q.z - p.z) * (x - p.x) / (q.x - p.x) : q.z
        }
        print("[panels] \(meets) radius at 0, half, 1: \(back(0)) \(back(0.5)) \(back(1)), open \(Self.openLength(piece.mesh))")
        for (x, r) in [(0.0, 0.03), (0.5, 0.12), (1.0, 0.05)] { #expect(abs(back(x) - r) < 2e-4) }
        ModelerPanelTests.show("round-changing-\(meets)", [piece.mesh], .init(yaw: 40, pitch: 30, count: 13))
    }

    @Test("Between two bowed panels it meets both smoothly", arguments: [ModelerSkin.Meeting.tangent, .curvature])
    func bowed(_ meets: ModelerSkin.Meeting) throws {
        var b = try ModelerSkinStripesTests().pair(.touch, lift: 0.3)
        let seam = try #require(b.skinSeams().first)
        let id = try b.softenSeam(seam.curve, radii: [.init(at: 0, radius: 0.05), .init(at: 0.6, radius: 0.14), .init(at: 1, radius: 0.06)], meets: meets)
        let target = try #require(b.finishHolding(id))
        let start = Date()
        let piece = try #require(b.finished(target, detail: .coarse).pieces.first)
        print("[panels] bowed \(meets) tris \(piece.mesh.triangles.count) in \(Date().timeIntervalSince(start) * 1000) ms, open \(Self.openLength(piece.mesh)), lit \(Self.lit(piece.mesh))")
        let all = try b.finished(target, detail: .standard)
        let fine = try #require(all.pieces.first), m = try #require(all.blends.first)
        print("[panels] bowed \(meets) leaves \(m.angle) degrees, bend jumps \(m.jump)")
        #expect(m.angle < 0.02)
        #expect(meets == .curvature ? m.jump < 0.03 : m.jump > 0.5)
        #expect(Self.lit(fine.mesh) < 10)
        print("[panels] bowed \(meets) fine tris \(fine.mesh.triangles.count), lit \(Self.lit(fine.mesh))")
        ModelerPanelTests.show("round-bowed-\(meets)", [fine.mesh], .init(yaw: 18, pitch: 24, count: 11))
        ModelerPanelTests.show("round-bowed-before", b.skinMeshes(detail: .standard).map(\.1), .init(yaw: 18, pitch: 24, count: 11))
    }

    /// The most a drawn corner's facing leans from a triangle there, degrees.
    static func lit(_ m: ModelerSkinMesh) -> Double {
        var worst = 0.0
        for t in m.triangles {
            let (a, b, c) = (m.positions[t.0], m.positions[t.1], m.positions[t.2]), n = (b - a).cross(c - a)
            guard n.length > 1e-12 else { continue }
            for k in [t.0, t.1, t.2] { worst = max(worst, ModelerCurveSampler.angle(n, m.normals[k]) * 180 / .pi) }
        }
        return worst
    }

    @Test("A panel the size of a car's door costs thousands of triangles, not tens of thousands")
    func aBigPanelIsLight() throws {
        var (body, cage) = try ModelerPanelTests.pebble(4.5, 1.2, 2)
        let line = try body.addPath(ModelerPanelTests.door(-1.2, 0.3, 1.0, 0.9, corner: 0.1, z: 2))
        _ = try body.cutPanel(cage, .init(path: line, gap: 0.004, roll: 0.002))
        try body.thicken(cage, by: 0.009)
        let pieces = body.finishedPieces()
        #expect(pieces.count == 2)
        for p in pieces {
            // 48,600 and 43,200 before 2026-12-19: every point on an edge with
            // only two triangles was kept, two millimetres from the next.
            #expect(p.mesh.triangles.count < 20_000)
            #expect(p.closed)
            // No triangle is folded over its neighbours.
            #expect(Self.lit(p.mesh) < 60)
        }
        let gap = try #require(body.gaps().first)
        #expect(gap.narrowest > 0.0038 && gap.widest < 0.0042)
    }

    @Test("Cut panels are kept worked out when another part goes in above them, and come back under their new numbers")
    func insertingAPartKeepsTheRest() throws {
        var (body, cage) = try ModelerPanelTests.pebble()
        let line = try body.addPath(ModelerPanelTests.door(-0.35, 0.28, 0.3, 0.72, corner: 0.06, z: 1))
        _ = try body.cutPanel(cage, .init(path: line, gap: 0.0233))
        let finish = try #require(body.finishes?[cage]), path = try #require(body.paths?[line]), c = try #require(body.cages?[cage])
        let cache = ModelerFinishCache()
        var made = 0
        func read(_ shift: Int) throws -> ModelerFinished {
            let whole = ModelerBody().placing(body, shift: shift)
            return try cache.read(.init(target: cage + shift, source: .cage(c, 1), finish: finish.shifted(by: shift), paths: [line + shift: path], detail: .standard)) {
                made += 1
                return try whole.finished(cage + shift, detail: .standard)
            }
        }
        let block = ModelerAssembly.block
        let own = try read(0), fourth = try read(4 * block), fifth = try read(5 * block)
        #expect(made == 1, "the same cut was worked out \(made) times")
        #expect(fourth.pieces.map(\.id) == own.pieces.map { $0.id + 4 * block })
        #expect(fifth.pieces.map(\.target) == own.pieces.map { $0.target + 5 * block })
        #expect(Set(fifth.pieces.flatMap(\.owner)) == Set(own.pieces.flatMap(\.owner).map { $0 + 5 * block }))
        #expect(fifth.gaps.map(\.cut) == own.gaps.map { $0.cut + 5 * block } && fifth.claimed == Set(own.claimed.map { $0 + 5 * block }))
        // Read straight, it says the same.
        let straight = try ModelerBody().placing(body, shift: 5 * block).finished(cage + 5 * block, detail: .standard)
        #expect(straight.pieces.map(\.id) == fifth.pieces.map(\.id) && straight.pieces.map(\.owner) == fifth.pieces.map(\.owner))
    }
}
