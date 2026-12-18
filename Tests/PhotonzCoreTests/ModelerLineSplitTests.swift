import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// A line drawn across a face splits it, whatever stands beside that face
/// (the user, 2026-12-17: "i drew some diagonals on a rect plan. I expected
/// to create new selectable surfaces, but instead i keep selecting the
/// rectangle"). Their model was a tall block with a low one closed against
/// its foot and pushed afterwards: the push welds the corners where the two
/// touch and leaves two edges lying on each other along the seam, and one
/// such pair anywhere on the wall's plane stopped every line on it from
/// splitting anything (`ModelerCloseLoops.swift`).
@Suite("A line drawn across a face splits it")
struct ModelerLineSplitTests {

    static func v(_ x: Double, _ y: Double, _ z: Double) -> Vec3 { Vec3(x, y, z) }

    static func wallPlane(x: Double = 0) -> ModelerPlane { ModelerPlane(origin: Vec3(x, 0, 0), normal: Vec3(-1, 0, 0), u: Vec3(0, 0, 1)) }

    /// The user's fan: from the wall's bottom corner to the top edge, the far
    /// top corner, and part way up the far edge.
    static let fan = [v(0, 2, 1.1), v(0, 2, 2.25), v(0, 1.4, 2.25)]

    /// A tall block, 2.37 by 2.25 and 2 high, and a low one 0.8 high closed
    /// against its foot with the Line tool, its side bending in.
    static func touching() throws -> ModelerBody {
        var b = ModelerBody()
        try b.run([.draw(.polygon([v(0, 0, 0), v(2.37, 0, 0), v(2.37, 0, 2.25), v(0, 0, 2.25)]), on: nil),
                   .pushPull(.last, by: 2, newFace: false)])
        let run = [v(0, 0, 2.25), v(0, 0, 2.9), v(0.3, 0, 4.335), v(2.37, 0, 4.335), v(2.37, 0, 2.25)]
        var made: Int?
        for (p, q) in zip(run, run.dropFirst()) { made = try b.drawEdges([p, q], on: .ground).first }
        try b.pushPull(try #require(made), by: 0.8)
        return b
    }

    /// The user's model as it was when the lines were drawn: one more push,
    /// of the low block's far side.
    static func usersModel() throws -> ModelerBody {
        var b = try touching()
        let side = try #require(b.faces.keys.sorted().first { id in
            guard case .plane(let p)? = b.faces[id]?.surface else { return false }
            return p.normal.x > 0.99 && near(b.area(of: id), 0.8 * 2.085)
        })
        try b.pushPull(side, by: 0.3)
        return b
    }

    static func near(_ a: Double, _ b: Double, _ tol: Double = 1e-6) -> Bool { abs(a - b) <= tol * max(1, abs(b)) }

    static func wall(of b: ModelerBody, holding p: Vec3) -> Int? {
        let eye = Vec3(-6, p.y, p.z)
        return ModelerPicker(b).face(along: ModelerRay(origin: eye, direction: p - eye))?.face
    }

    // MARK: The user's model

    @Test("The user's model reads 13 faces, its wall's outline has the low block's corner on it, and two edges lie on each other along the seam")
    func theModel() throws {
        let b = try Self.usersModel()
        #expect(b.check().isEmpty)
        #expect(b.faces.count == 13)
        let wall = try #require(Self.wall(of: b, holding: Self.v(0, 1.5, 1)))
        let corners = b.faces[wall]?.loops.first?.map { b.position(b.start(of: $0)) } ?? []
        #expect(corners.count == 5)
        #expect(corners.contains { ($0 - Self.v(0, 0.8, 2.25)).length < 1e-9 })
    }

    @Test("Three diagonals fanned from the wall's bottom corner each add a face, and every piece picks and pushes on its own",
          arguments: [false, true])
    func theFan(pushedAfter: Bool) throws {
        var b = pushedAfter ? try Self.usersModel() : try Self.touching()
        #expect(b.faces.count == 13)
        for (i, to) in Self.fan.enumerated() {
            let made = try b.drawEdges([.zero, to], on: Self.wallPlane())
            #expect(made.count == 2)
            #expect(b.faces.count == 14 + i)
            #expect(b.wires.isEmpty)
            #expect(b.check().isEmpty)
        }
        // One point in each of the four pieces.
        let spots = [Self.v(0, 1.5, 0.4), Self.v(0, 1.8, 1.6), Self.v(0, 1.5, 2.0), Self.v(0, 0.5, 1.8)]
        let picked = spots.compactMap { Self.wall(of: b, holding: $0) }
        #expect(Set(picked).count == 4)
        #expect(Self.near(picked.reduce(0) { $0 + b.area(of: $1) }, 4.5))
        for id in picked {
            var c = b
            let before = c.volume()
            try c.pushPull(id, by: 0.2)
            #expect(c.check().isEmpty)
            #expect(Self.near(c.volume(), before + 0.2 * b.area(of: id)))
        }
    }

    @Test("The same fan drawn click by click with the Line tool splits at every line, and Select then hovers and picks one piece")
    func theFanByHand() throws {
        var s = ModelerSession(body: try Self.usersModel())
        s.setTool(.line)
        let eye = Vec3(-5, 2.6, 1.4)
        for (i, to) in Self.fan.enumerated() {
            try ModelerLineSnapTests.click(&s, .zero, from: eye)
            try ModelerLineSnapTests.click(&s, to, from: eye)
            #expect(s.body.faces.count == 14 + i)
            #expect(s.draft == nil)
        }
        #expect(s.body.wires.isEmpty)
        s.setTool(.select)
        var picked = Set<ModelerPick>()
        for spot in [Vec3(0, 1.5, 0.4), Vec3(0, 1.8, 1.6), Vec3(0, 1.5, 2.0), Vec3(0, 0.5, 1.8)] {
            let ray = ModelerRay(origin: eye, direction: spot - eye)
            s.move(ray, at: ModelerLineSnapTests.at)
            let face = try #require(s.hover?.face)
            #expect(s.body.area(of: face) < 2.3)
            s.pick(ray)
            #expect(s.picks == [.face(face)])
            picked.formUnion(s.picks)
        }
        #expect(picked.count == 4)
    }

    @Test("Lines already lying loose on a wall split it as soon as one more line is drawn on it")
    func looseLinesHeal() throws {
        // A model saved with the bug: its lines are loose edges on the wall.
        var b = try Self.usersModel()
        let wall = try #require(Self.wall(of: b, holding: Self.v(0, 1.5, 1)))
        let corner = try #require(b.faces[wall]?.loops.first?.map { b.start(of: $0) }.first { b.position($0).length < 1e-9 })
        let top = try #require(b.faces[wall]?.loops.first?.map { b.start(of: $0) }.first { (b.position($0) - Self.fan[1]).length < 1e-9 })
        let e = b.addEdge(.line, corner, top)
        b.looseEdges = [e]
        #expect(b.faces.count == 13)
        try b.drawEdges([.zero, Self.fan[0]], on: Self.wallPlane())
        #expect(b.faces.count == 15)
        #expect(b.wires.isEmpty)
        #expect(b.check().isEmpty)
    }

    // MARK: Beside and over other geometry

    @Test("A line ending on the seam, where the two blocks' edges lie on each other, splits the wall it is on")
    func endsOnTheSeam() throws {
        for (name, body) in [("touching", try Self.touching()), ("pushed", try Self.usersModel())] {
            for (a, z) in [(Vec3(0, 0, 0), Vec3(0, 0.8, 2.25)), (Vec3(0, 1, 0), Vec3(0, 0.4, 2.25)), (Vec3(0, 2, 1), Vec3(0, 0, 2.25))] {
                var b = body
                try b.drawEdges([a, z], on: Self.wallPlane())
                #expect(b.faces.count == 14, "\(name) \(a) \(z)")
                #expect(b.wires.isEmpty)
                #expect(b.check().isEmpty)
            }
        }
    }

    @Test("A line right across both blocks splits each one's wall")
    func acrossBoth() throws {
        var b = try Self.usersModel()
        try b.drawEdges([Vec3(0, 0.6, 0), Vec3(0, 0.2, 2.9)], on: Self.wallPlane())
        #expect(b.faces.count == 15)
        #expect(b.wires.isEmpty)
        #expect(b.check().isEmpty)
    }

    @Test("A wall with another solid standing against it still splits where the line is drawn")
    func underAnotherSolid() throws {
        // The tall block's front, the low block's back lying on its foot.
        var b = try Self.touching()
        let front = ModelerPlane(origin: Vec3(0, 0, 2.25), normal: Vec3(0, 0, 1), u: Vec3(1, 0, 0))
        try b.drawEdges([Vec3(0, 0, 2.25), Vec3(2.37, 2, 2.25)], on: front)
        #expect(b.faces.count == 14)
        #expect(b.wires.isEmpty)
        #expect(b.check().isEmpty)
    }

    @Test("Two solids run into each other, their walls in one plane: a line across one splits it")
    func overlappingWalls() throws {
        var b = try Self.touching()
        let front = try #require(b.faces.keys.sorted().first { id in
            guard case .plane(let p)? = b.faces[id]?.surface else { return false }
            return p.normal.z > 0.99 && Self.near(b.area(of: id), 4.74)
        })
        var t = b
        if (try? t.pushPull(front, by: 0.4)) == nil {
            // Refused by the push: moved there instead.
            try t.run([.transform([.face(front)], .move(Vec3(0, 0, 0.4)))])
        }
        b = t
        let before = b.faces.count
        try b.drawEdges([.zero, Vec3(0, 2, 1)], on: Self.wallPlane())
        #expect(b.faces.count == before + 1)
        #expect(b.wires.isEmpty)
        #expect(b.check().isEmpty)
    }

    @Test("A triangle closed beside a face splits by a line of its own, though its edge lies on the face's")
    func aSheetBesideAFace() throws {
        var b = try ModelerCloseLoopTests.lBlock()
        let top = ModelerCloseLoopTests.top(b)
        try b.drawEdges([Vec3(2, 1, 1), Vec3(1, 1, 2)], on: top)
        let before = b.faces.count
        try b.drawEdges([Vec3(1, 1, 1), Vec3(1.5, 1, 1.5)], on: top)
        #expect(b.faces.count == before + 1)
        #expect(b.wires.isEmpty)
        #expect(b.check().isEmpty)
    }

    // MARK: Corner to edge, edge to edge

    @Test("Corner to edge, corner to corner and edge to edge each split a plain block's side")
    func plainLines() throws {
        for (a, z) in [(Vec3(0, 0, 0), Vec3(0, 2, 1)), (Vec3(0, 0, 0), Vec3(0, 2, 2)), (Vec3(0, 0.7, 0), Vec3(0, 1.6, 2)), (Vec3(0, 0, 0.5), Vec3(0, 0.5, 0))] {
            var b = ModelerBody()
            try b.run([.draw(.polygon([Vec3(0, 0, 0), Vec3(2, 0, 0), Vec3(2, 0, 2), Vec3(0, 0, 2)]), on: nil), .pushPull(.last, by: 2, newFace: false)])
            try b.drawEdges([a, z], on: Self.wallPlane())
            #expect(b.faces.count == 7)
            #expect(b.wires.isEmpty)
            #expect(b.check().isEmpty)
        }
    }

    @Test("A line ended by hand a hair short of an edge lands on the edge; one that stops well inside is loose and the face stays whole")
    func aHairShort() throws {
        var s = ModelerSession(body: try Self.usersModel())
        s.grid = 0
        s.setTool(.line)
        let eye = Vec3(-5, 2.6, 1.4)
        try ModelerLineSnapTests.click(&s, .zero, from: eye)
        // 2 cm short of the top edge, about 4 points on screen.
        try ModelerLineSnapTests.click(&s, Vec3(0, 1.98, 1.3), from: eye)
        #expect(s.body.faces.count == 14)
        #expect(s.body.wires.isEmpty)
        var loose = ModelerSession(body: try Self.usersModel())
        loose.grid = 0
        loose.setTool(.line)
        try ModelerLineSnapTests.click(&loose, .zero, from: eye)
        try ModelerLineSnapTests.click(&loose, Vec3(0, 1.3, 1.23), from: eye)
        #expect(loose.body.faces.count == 13)
        #expect(loose.body.wires.count == 1)
    }

    @Test("From under the ground a click on a wall is on the wall, not on the ground in front of it; with no face there it is on the ground")
    func fromBelow() throws {
        let picker = ModelerPicker(try Self.usersModel())
        let eye = Vec3(-5, -3, 1.4)
        let spot = Vec3(0, 1.3, 1.23)
        let hit = try #require(picker.surface(along: ModelerRay(origin: eye, direction: spot - eye)))
        #expect(hit.face != nil)
        #expect((hit.point - spot).length < 1e-9)
        let bare = Vec3(-3, 0, 1.4)
        #expect(picker.surface(along: ModelerRay(origin: eye, direction: bare - eye))?.face == nil)
        #expect(picker.surface(along: ModelerRay(origin: eye, direction: bare - eye))?.plane == .ground)
    }

    // MARK: Every face of combined solids

    /// A line from edge to edge through the inside of any flat face with no
    /// hole splits it, on 300 solids made by random runs of the tools, on two
    /// touching blocks pushed about, and on their results.
    @Test("On solids made by other tools, a line from edge to edge splits every flat face it is drawn across", arguments: 0..<4)
    func everyFace(slice: Int) throws {
        var tried = 0
        var missed: [String] = []
        for k in 0..<75 {
            let seed = UInt64(slice * 75 + k)
            var g: ComboRandom? = ComboRandom(seed: 4_242 &+ seed &* 7_919)
            func next(_ n: Int) -> Int { Int((g?.next() ?? 0) % UInt64(n)) }
            var b: ModelerBody
            switch k % 5 {
            case 0: b = try ComboStart.box.body()
            case 1: b = try ComboStart.cylinder.body()
            case 2: b = try ComboStart.roundedBox.body()
            default: b = try Self.touching()
            }
            var steps: [ModelerStep] = []
            for _ in 0..<(1 + k % 4) {
                let tool = k % 5 >= 3 && next(2) == 0 ? .pushPull : ComboTool.allCases[next(ComboTool.allCases.count)]
                let flats = Combo.flatFaces(b)
                guard !flats.isEmpty, let step = Combo.step(tool, on: flats[next(flats.count)], in: b, rng: &g) else { continue }
                if (try? b.run([step])) != nil { steps.append(step) }
            }
            for f in Combo.flatFaces(b) where b.faces[f]?.loops.count == 1 {
                guard let cf = ComboFace(b, f), let (a, z) = cf.chord(angle: 0.7, body: b) else { continue }
                tried += 1
                var c = b
                do {
                    _ = try c.drawEdges([a, z], on: cf.plane)
                    let split = c.faces.count > b.faces.count && c.area(of: f) < b.area(of: f) - 1e-12
                    if !split { missed.append("face \(f) is not split by \(Combo.fmt(a)) \(Combo.fmt(z)) after \(steps)") }
                } catch {
                    missed.append("\(error): face \(f) by \(Combo.fmt(a)) \(Combo.fmt(z)) after \(steps)")
                }
            }
        }
        #expect(tried > 400)
        #expect(missed.isEmpty, "\(missed.count) of \(tried): \(missed.prefix(3).joined(separator: "\n"))")
    }
}
