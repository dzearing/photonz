import Foundation
import Testing
@testable import PhotonzCore

/// Curves to make surfaces from, in metres.
enum SkinKit {
    static func curve(_ a: Vec3, _ b: Vec3, _ c: Vec3, _ d: Vec3) -> ModelerSweepPath {
        ModelerSweepPath(start: a, segments: [.curve(b, c, to: d)])
    }
    static func line(_ a: Vec3, _ b: Vec3) -> ModelerSweepPath { ModelerSweepPath(start: a, segments: [.line(to: b)]) }
    static func loop(_ p: [Vec3]) -> ModelerSweepPath {
        ModelerSweepPath(start: p[0], segments: (p.dropFirst() + [p[0]]).map { .line(to: $0) }, closed: true)
    }
    /// A circle standing square to z (or lying flat), from `turn` round.
    static func circle(_ c: Vec3, _ r: Double, turn: Double = 0, back: Bool = false, flat: Bool = false) -> ModelerSweepPath {
        func p(_ w: Double) -> Vec3 {
            let a = turn + (back ? -w : w)
            return c + (flat ? Vec3(cos(a) * r, 0, sin(a) * r) : Vec3(cos(a) * r, sin(a) * r, 0))
        }
        return ModelerSweepPath(start: p(0), segments: [.arc(through: p(.pi / 2), to: p(.pi)), .arc(through: p(1.5 * .pi), to: p(0))], closed: true)
    }

    /// A front fender's four edges: the line along the top, the edge at the
    /// door, the line along the bottom, the edge at the nose.
    static let fender = [
        curve(Vec3(0, 0.6, 0), Vec3(0.4, 0.85, 0.02), Vec3(0.8, 0.85, 0.02), Vec3(1.2, 0.75, 0)),
        curve(Vec3(1.2, 0.75, 0), Vec3(1.2, 0.7, 0.2), Vec3(1.2, 0.5, 0.35), Vec3(1.2, 0.3, 0.35)),
        curve(Vec3(0, 0.2, 0.3), Vec3(0.4, 0.25, 0.45), Vec3(0.8, 0.3, 0.45), Vec3(1.2, 0.3, 0.35)),
        curve(Vec3(0, 0.6, 0), Vec3(0, 0.55, 0.15), Vec3(0, 0.4, 0.3), Vec3(0, 0.2, 0.3)),
    ]

    /// Five sections across a bonnet, from the windscreen to the nose.
    static let bonnet: [ModelerSweepPath] = [(0.0, 0.7, 0.16, 0.75), (0.3, 0.72, 0.17, 0.71), (0.6, 0.72, 0.16, 0.65),
                                             (0.9, 0.68, 0.14, 0.57), (1.2, 0.6, 0.1, 0.46)].map { z, w, h, y in
        curve(Vec3(-w, y, z), Vec3(-w * 0.6, y + h, z), Vec3(w * 0.6, y + h, z), Vec3(w, y, z))
    }

    /// A roof's height over (x, z): what its crossing curves are drawn on.
    static func roofHeight(_ x: Double, _ z: Double) -> Double { 1.2 - 0.25 * x * x - 0.18 * (z - 0.7) * (z - 0.7) - 0.05 * x * x * z }
    /// Three curves across a roof and four along it.
    static let roof: [ModelerSweepPath] = {
        func through(_ p: [Vec3]) -> ModelerSweepPath { ModelerSweepPath(start: p[0], segments: p.dropFirst().map { .line(to: $0) }) }
        let n = 16
        let across = [0.0, 0.7, 1.4].map { z in
            through((0...n).map { let x = -0.6 + 1.2 * Double($0) / Double(n); return Vec3(x, roofHeight(x, z), z) })
        }
        let along = [-0.6, -0.2, 0.25, 0.6].map { x in
            through((0...n).map { let z = 1.4 * Double($0) / Double(n); return Vec3(x, roofHeight(x, z), z) })
        }
        return across + along
    }()

    static func body(_ paths: [ModelerSweepPath]) throws -> (ModelerBody, [ModelerSkin.Curve]) {
        var b = ModelerBody()
        let ids = try paths.map { try b.addPath($0) }
        return (b, ids.map { .path($0) })
    }

    /// Every surface's own edges, end to end.
    static func edgeLength(_ b: ModelerBody) -> Double {
        var out = 0.0
        for (_, m) in b.skinMeshes() {
            for l in m.edgeLines { for i in 1..<l.count { out += (l[i] - l[i - 1]).length } }
        }
        return out
    }

    /// The furthest any point of `path` lies from the surface's triangles'
    /// own corners and faces.
    static func stray(_ path: ModelerSweepPath, from s: ModelerSkinSolved, _ c: ModelerSkin.Curve) throws -> Double {
        let curve = try #require(ModelerSkinCurve(path))
        var worst = 0.0
        for k in 0...40 {
            let t = Double(k) / 40
            let at = try #require(s.place(of: c, t), "the surface does not know where \(c) is at \(t)")
            worst = max(worst, (s.jet(at.at.0, at.at.1).p - curve.point(t)).length)
        }
        return worst
    }
}

@Suite("Surfaces made from curves")
struct ModelerSkinTests {

    @Test func aCurveIsReadEvenlyAndExactly() throws {
        let c = try #require(ModelerSkinCurve(SkinKit.circle(Vec3(1, 2, 3), 0.5, turn: 0.3)))
        #expect(c.closed && c.corners.isEmpty)
        #expect(abs(c.length - .pi) < 1e-6)
        for k in 0..<37 {
            let r = c.at(Double(k) / 37)
            #expect(abs((r.p - Vec3(1, 2, 3)).length - 0.5) < 3e-7)
            #expect(abs(r.d.length - .pi) < 1e-5)
            // A circle bends by one over its radius everywhere.
            #expect(abs(r.d.cross(r.dd).length / pow(r.d.length, 3) - 2) < 3e-3)
        }
        let square = try #require(ModelerSkinCurve(SkinKit.loop([Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(1, 1, 0), Vec3(0, 1, 0)])))
        #expect(square.corners.count == 4)
        // Points drawn along a curve are that curve, with no corners.
        let drawn = try #require(ModelerSkinCurve(SkinKit.roof[0]))
        #expect(drawn.corners.isEmpty)
        let back = drawn.reversed
        #expect((back.point(0.2) - drawn.point(0.8)).length < 1e-12)
        #expect((drawn.part(0.25, 0.75).point(0.5) - drawn.point(0.5)).length < 1e-12)
    }

    @Test func fourEdgesMakeAFender() throws {
        // In any order, whichever way each was drawn.
        for order in [[0, 1, 2, 3], [2, 0, 3, 1], [3, 2, 1, 0]] {
            var (b, c) = try SkinKit.body(SkinKit.fender)
            let id = try b.addSkin(.init(kind: .edges, curves: order.map { c[$0] }))
            let s = try #require(try b.solvedSkins()[id])
            for (k, path) in SkinKit.fender.enumerated() { #expect(try SkinKit.stray(path, from: s, c[k]) < 1e-9) }
            let m = try #require(b.skinMeshes().first?.1)
            #expect(m.triangles.count > 400)
            #expect(m.normals.allSatisfy { abs($0.length - 1) < 1e-9 })
            // Faces up and out, every triangle the way its shading says.
            #expect(m.triangles.allSatisfy { t in
                let n = (m.positions[t.1] - m.positions[t.0]).cross(m.positions[t.2] - m.positions[t.0])
                return n.dot(m.normals[t.0]) > 0
            })
            #expect(m.normals.reduce(0) { $0 + $1.y } > 0)
        }
    }

    @Test func aBonnetRunsThroughAllFiveSections() throws {
        var (b, c) = try SkinKit.body(SkinKit.bonnet)
        // One section drawn the other way round still lines up.
        try b.reshapePath(3, to: #require(SkinKit.bonnet[2].reversed()))
        let id = try b.addSkin(.init(kind: .loft, curves: c))
        let s = try #require(try b.solvedSkins()[id])
        for k in [0, 1, 3, 4] { #expect(try SkinKit.stray(SkinKit.bonnet[k], from: s, c[k]) < 1e-9) }
        // No jump in how it bends anywhere along it, sections included.
        var last: Double?
        for k in 0...400 {
            let j = s.jet(0.31, Double(k) / 400)
            let bend = j.bend(along: j.b, normal: j.normal)
            if let last { #expect(abs(bend - last) < 0.03) }
            last = bend
        }
    }

    @Test func aRoofRunsThroughEveryCrossingCurve() throws {
        var (b, c) = try SkinKit.body(SkinKit.roof)
        let id = try b.addSkin(.init(kind: .network, curves: [c[5], c[1], c[0], c[6], c[3], c[2], c[4]]))
        let s = try #require(try b.solvedSkins()[id])
        for (k, path) in SkinKit.roof.enumerated() { #expect(try SkinKit.stray(path, from: s, c[k]) < 2e-4) }
        // Between them it is the surface they were drawn on.
        var worst = 0.0
        for p in try #require(b.skinMeshes().first?.1).positions { worst = max(worst, abs(p.y - SkinKit.roofHeight(p.x, p.z))) }
        #expect(worst < 0.002)
    }

    @Test func aSectionRidesTwoRails() throws {
        let railA = SkinKit.curve(Vec3(-0.5, 0, 0), Vec3(-0.6, 0.1, 0.4), Vec3(-0.4, 0.2, 0.8), Vec3(-0.3, 0.2, 1.2))
        let railB = SkinKit.curve(Vec3(0.5, 0, 0), Vec3(0.7, 0.1, 0.4), Vec3(0.5, 0.2, 0.8), Vec3(0.3, 0.2, 1.2))
        let section = SkinKit.curve(Vec3(-0.5, 0, 0), Vec3(-0.3, 0.3, 0), Vec3(0.3, 0.3, 0), Vec3(0.5, 0, 0))
        for keeps in [false, true] {
            // The second rail drawn the other way is the same rail.
            for second in [railB, try #require(railB.reversed())] {
                var (b, c) = try SkinKit.body([railA, second, section])
                let id = try b.addSkin(.init(kind: .rails, curves: [c[2]], rails: [c[0], c[1]], keepsHeight: keeps ? true : nil))
                let s = try #require(try b.solvedSkins()[id])
                #expect(try SkinKit.stray(railA, from: s, c[0]) < 1e-9)
                #expect(try SkinKit.stray(second, from: s, c[1]) < 1e-9)
                #expect(try SkinKit.stray(section, from: s, c[2]) < 1e-6)
                // Its crown stands as high at the far end, or in step.
                let end = s.jet(0.5, 1).p.y - 0.2, start = s.jet(0.5, 0).p.y
                #expect(abs(end - (keeps ? start : start * 0.6)) < 8e-3)
            }
        }
        // A section at each end and one in the middle: through all three.
        let a = try #require(ModelerSkinCurve(railA)), z = try #require(ModelerSkinCurve(railB))
        func arch(_ t: Double, _ h: Double) -> ModelerSweepPath {
            let p = a.point(t), q = z.point(t)
            return SkinKit.curve(p, p + (q - p) * 0.2 + Vec3(0, h, 0), p + (q - p) * 0.8 + Vec3(0, h, 0), q)
        }
        let arches = [arch(0, 0.3), arch(0.5, 0.1), arch(1, 0.4)]
        var (b, c) = try SkinKit.body([railA, railB] + arches)
        let id = try b.addSkin(.init(kind: .rails, curves: Array(c[2...]), rails: [c[0], c[1]]))
        let s = try #require(try b.solvedSkins()[id])
        for (k, path) in ([railA, railB] + arches).enumerated() where k != 3 { #expect(try SkinKit.stray(path, from: s, c[k]) < 1e-5) }
        let crown = try #require(ModelerSkinCurve(arches[1])).point(0.5)
        let across = (0...200).map { (s.jet(0.5, Double($0) / 200).p - crown).length }.min() ?? 1
        #expect(across < 0.004)
    }

    @Test func anyClosedBoundaryIsFilled() throws {
        // Three edges: an eighth of a ball comes out close to the ball.
        func quarter(_ a: Vec3, _ b: Vec3) -> ModelerSweepPath {
            ModelerSweepPath(start: a, segments: [.arc(through: (a + b).normalized, to: b)])
        }
        let (x, y, z) = (Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0, 0, 1))
        var (b, c) = try SkinKit.body([quarter(x, y), quarter(y, z), quarter(z, x)])
        _ = try b.addSkin(.init(kind: .edges, curves: c))
        for p in try #require(b.skinMeshes().first?.1).positions { #expect(abs(p.length - 1) < 0.08) }

        // Five sides lying flat stay flat, and cover what they enclose.
        let five = (0..<5).map { k -> Vec3 in let w = 2 * Double.pi * Double(k) / 5; return Vec3(cos(w), 0, sin(w)) }
        for one in [true, false] {
            var (b, c) = try SkinKit.body(one ? [SkinKit.loop(five)] : (0..<5).map { SkinKit.line(five[$0], five[($0 + 1) % 5]) })
            _ = try b.addSkin(.init(kind: .edges, curves: c))
            let m = try #require(b.skinMeshes().first?.1)
            #expect(m.positions.allSatisfy { abs($0.y) < 1e-9 })
            #expect(abs(m.area - 2.37764) < 1e-3)
        }

        // One smooth closed curve, saddle shaped: met all the way round.
        let ring = (0..<24).map { k -> Vec3 in let w = 2 * Double.pi * Double(k) / 24; return Vec3(cos(w), 0.2 * cos(2 * w), sin(w)) }
        (b, c) = try SkinKit.body([SkinKit.loop(ring)])
        let id = try b.addSkin(.init(kind: .edges, curves: c))
        let s = try #require(try b.solvedSkins()[id])
        let off = try SkinKit.stray(SkinKit.loop(ring), from: s, c[0])
        #expect(off < 5e-6)
        #expect(abs(s.jet(0, 0).p.y) < 1e-6)

        // Two curves that meet at both ends.
        (b, c) = try SkinKit.body([SkinKit.curve(Vec3(0, 0, 0), Vec3(0.3, 0, 0.4), Vec3(0.7, 0, 0.4), Vec3(1, 0, 0)),
                                   SkinKit.curve(Vec3(1, 0, 0), Vec3(0.7, 0, -0.4), Vec3(0.3, 0, -0.4), Vec3(0, 0, 0))])
        _ = try b.addSkin(.init(kind: .edges, curves: c))
        let leaf = try #require(b.skinMeshes().first?.1)
        #expect(abs(leaf.area - 2 * 0.204) < 2e-3)
        #expect(leaf.normals.allSatisfy { $0.y > 0.99 })
    }

    @Test func closedSectionsLineUpWhereverTheyStart() throws {
        // Each ring starts somewhere else and one runs backwards; sharp
        // sections a tenth as far apart as they are wide are no trouble.
        let rings = (0..<12).map { (k: Int) -> ModelerSweepPath in
            SkinKit.circle(Vec3(0, 0, Double(k) * 0.1), 0.5 + 0.02 * Double(k % 3), turn: Double(k) * 0.9, back: k % 4 == 1)
        }
        var (b, c) = try SkinKit.body(rings)
        let id = try b.addSkin(.init(kind: .loft, curves: c))
        let s = try #require(try b.solvedSkins()[id])
        // No twist: a line along it stays at one clock position.
        for u in [0.1, 0.4, 0.8] {
            let p = (0...40).map { s.jet(u, Double($0) / 40).p }
            let w = p.map { atan2($0.y, $0.x) }
            #expect(w.allSatisfy { abs(sin($0 - w[0])) < 0.05 && cos($0 - w[0]) > 0 })
        }
        // Filled at both ends and sewn, it is a solid facing out.
        let caps = try [c[0], c[11]].map { try b.addSkin(.init(kind: .edges, curves: [$0])) }
        try b.joinSkins([id] + caps)
        let join = try #require(b.joins().first)
        #expect(join.closed, "\(join.openLength) m open")
        #expect(abs(join.volume - .pi * 0.27 * 1.1) < 0.03)
        #expect(abs(b.volume() - join.volume) < 1e-9)
        let all = b.skinMeshes().flatMap { $0.1.corners }
        #expect(ModelerMeshSoundness(triangles: all, size: 1).watertight)
    }

    @Test func squareSectionsKeepTheirCorners() throws {
        func square(_ r: Double, _ y: Double, from k: Int) -> ModelerSweepPath {
            let p = [Vec3(-r, y, -r), Vec3(r, y, -r), Vec3(r, y, r), Vec3(-r, y, r)]
            return SkinKit.loop((0..<4).map { p[($0 + k) % 4] })
        }
        var (b, c) = try SkinKit.body([square(1, 0, from: 0), square(0.5, 1, from: 2)])
        let id = try b.addSkin(.init(kind: .loft, curves: c))
        let caps = try c.map { try b.addSkin(.init(kind: .edges, curves: [$0])) }
        try b.joinSkins([id] + caps)
        let join = try #require(b.joins().first)
        #expect(join.closed, "\(join.openLength) m open")
        // A cut-off pyramid: h/3 (A + B + √AB).
        #expect(abs(join.volume - (4 + 1 + 2) / 3) < 1e-6)
    }

    @Test func movingAPointMovesEverythingMadeFromIt() throws {
        var (b, c) = try SkinKit.body(SkinKit.fender)
        let id = try b.addSkin(.init(kind: .edges, curves: c))
        let before = b
        // The corner two edges share: both move, and the surface with them.
        try b.movePathPoint(1, 1, by: Vec3(0, 0.05, 0.02))
        let corner = Vec3(1.2, 0.8, 0.02)
        let second = try #require(b.paths?[2])
        #expect((second.start - corner).length < 1e-12)
        let m = try #require(b.skinMeshes().first?.1)
        #expect(m.positions.contains { ($0 - corner).length < 1e-9 })
        #expect(b != before)
        #expect(b.skins?[id] == before.skins?[id])
        // Kept and read back the same.
        let again = try JSONDecoder().decode(ModelerBody.self, from: JSONEncoder().encode(b))
        #expect(again == b)
        // A curve in use is not taken away from under its surface.
        #expect(throws: ModelerError.self) { try b.removePath(1) }
        try b.removeSkin(id)
        try b.removePath(1)
        #expect(b.skins == nil)
        // A move that leaves no surface moves nothing.
        var (n, nc) = try SkinKit.body(SkinKit.roof)
        try n.addSkin(.init(kind: .network, curves: nc))
        let kept = n
        #expect(throws: ModelerError.self) { try n.movePathPoint(5, 8, by: Vec3(0, 0.5, 0)) }
        let same = n == kept
        #expect(same)
    }

    @Test func whatIsWrongIsSaid() throws {
        func said(_ paths: [ModelerSweepPath], _ make: ([ModelerSkin.Curve]) -> ModelerSkin) throws -> String {
            var (b, c) = try SkinKit.body(paths)
            let kept = b
            do { try b.addSkin(make(c)) } catch ModelerError.wouldBreak(let why) {
                #expect(b.skins == nil && b.paths == kept.paths)
                return why
            }
            return ""
        }
        var apart = SkinKit.fender
        apart[2] = SkinKit.curve(Vec3(0, 0.1, 0.3), Vec3(0.4, 0.25, 0.45), Vec3(0.8, 0.3, 0.45), Vec3(1.2, 0.3, 0.35))
        #expect(try said(apart) { .init(kind: .edges, curves: $0) }.contains("do not close a loop"))
        #expect(try said([SkinKit.bonnet[0]]) { .init(kind: .loft, curves: $0) }.contains("two or more"))
        #expect(try said([SkinKit.bonnet[0]]) { .init(kind: .edges, curves: $0) }.contains("is open"))
        #expect(try said([SkinKit.bonnet[0], SkinKit.circle(.zero, 1)]) { .init(kind: .loft, curves: $0) }.contains("closed and some are open"))
        var missing = SkinKit.roof
        missing[6] = SkinKit.line(Vec3(0.6, 1.3, 0), Vec3(0.6, 1.3, 1.4))
        #expect(try said(missing) { .init(kind: .network, curves: $0) }.contains("misses"))
    }
}

@Suite("Seams between surfaces made from curves")
struct ModelerSkinSeamTests {

    /// Two panels over the same arch, meeting at z 0: the first bent along
    /// its length, the second running on from it.
    static func pair(_ how: ModelerSkin.Meeting) throws -> (ModelerBody, Int, Int) {
        let a = SkinKit.bonnet[0]
        let w = 0.7, y = 0.75, h = 0.16
        func arch(_ z: Double, _ dy: Double) -> ModelerSweepPath {
            SkinKit.curve(Vec3(-w, y + dy, z), Vec3(-w * 0.6, y + h + dy, z), Vec3(w * 0.6, y + h + dy, z), Vec3(w, y + dy, z))
        }
        var (b, c) = try SkinKit.body([arch(-0.8, -0.3), arch(-0.4, -0.06), a, arch(0.5, -0.4)])
        let first = try b.addSkin(.init(kind: .loft, curves: Array(c[0...2])))
        let second = try b.addSkin(.init(kind: .loft, curves: [c[2], c[3]],
                                         seams: how == .touch ? nil : [.init(curve: c[2], surface: first, meeting: how)]))
        return (b, first, second)
    }

    @Test func aSeamIsAsSmoothAsAsked() throws {
        let touch = try #require(try Self.pair(.touch).0.skinSeams().first)
        #expect(touch.angle > 10 && touch.meeting == .touch)
        let tangent = try #require(try Self.pair(.tangent).0.skinSeams().first)
        #expect(tangent.angle < 0.01, "\(tangent.angle) degrees")
        #expect(tangent.curvature > 0.2 && tangent.meeting == .tangent)
        let curved = try #require(try Self.pair(.curvature).0.skinSeams().first)
        #expect(curved.angle < 0.01 && curved.curvature < 0.01, "\(curved)")
        #expect(curved.meeting == .curvature)
        // Still exactly on its curves.
        let (b, _, second) = try Self.pair(.curvature)
        let s = try #require(try b.solvedSkins()[second])
        for id in [3, 4] { let path = try #require(b.paths?[id])
            #expect(try SkinKit.stray(path, from: s, .path(id)) < 1e-9) }
        // One follows when the other moves.
        var moved = b
        try moved.movePathPoint(2, 0, by: Vec3(0, 0.1, 0))
        let after = try #require(moved.skinSeams().first)
        #expect(after.meeting == .curvature)
        #expect(moved.skinMeshes()[1].1.positions != b.skinMeshes()[1].1.positions)
    }

    /// Every shape of surface meets its neighbour as asked, at every edge
    /// that has one: the hole a patch fills among four others.
    @Test func aPatchMeetsAllItsNeighbours() throws {
        // A dome cut by a square hole: four panels run down from the hole.
        func dome(_ x: Double, _ z: Double) -> Vec3 { Vec3(x, 1 - 0.3 * x * x - 0.2 * z * z + 0.05 * x * z, z) }
        func run(_ a: (Double, Double), _ b: (Double, Double)) -> ModelerSweepPath {
            let p = (0...12).map { k -> Vec3 in
                let f = Double(k) / 12
                return dome(a.0 + (b.0 - a.0) * f, a.1 + (b.1 - a.1) * f)
            }
            return ModelerSweepPath(start: p[0], segments: p.dropFirst().map { .line(to: $0) })
        }
        for sides in [4, 3, 5, 6] {
            let ring = (0..<sides).map { k -> (Double, Double) in
                let w = 2 * Double.pi * (Double(k) + 0.5) / Double(sides)
                return (0.4 * cos(w), 0.4 * sin(w))
            }
            for how in [ModelerSkin.Meeting.tangent, .curvature] {
                var b = ModelerBody()
                let inner = try (0..<sides).map { try b.addPath(run(ring[$0], ring[($0 + 1) % sides])) }
                let spokes = try ring.map { try b.addPath(run($0, ($0.0 * 2.5, $0.1 * 2.5))) }
                func round(_ by: Double) throws -> [Int] {
                    try (0..<sides).map { k -> Int in
                        let p = ring[k], q = ring[(k + 1) % sides]
                        return try b.addPath(run((p.0 * by, p.1 * by), (q.0 * by, q.1 * by)))
                    }
                }
                let (near, far, outer) = (try round(1.4), try round(1.9), try round(2.5))
                let panels = try (0..<sides).map { k in
                    try b.addSkin(.init(kind: .network, curves: [inner[k], near[k], far[k], outer[k], spokes[(k + 1) % sides], spokes[k]]
                        .map { .path($0) }))
                }
                let patch = try b.addSkin(.init(kind: .edges, curves: inner.map { .path($0) }, seams: (0..<sides).map {
                    .init(curve: .path(inner[$0]), surface: panels[$0], meeting: how)
                }))
                let seams = b.skinSeams().filter { $0.surfaces.contains(patch) }
                #expect(seams.count == sides)
                for s in seams {
                    #expect(s.angle < 0.5, "\(sides) sides, \(how): \(s.angle) degrees")
                    if how == .curvature { #expect(s.curvature < 0.05, "\(sides) sides: \(s.curvature)") }
                }
                // And it is a fair patch: near the dome it fills.
                let off = try #require(b.skinMeshes().first { $0.0 == patch }?.1).positions.map { abs($0.y - dome($0.x, $0.z).y) }.max() ?? 1
                #expect(off < 0.02, "\(sides) sides, \(how)")
                // Sewn, the sheet has no gap but its rim.
                try b.joinSkins(panels + [patch])
                let join = try #require(b.joins().first)
                #expect(!join.closed)
                var rim = 0.0
                for id in outer { rim += b.paths?[id].flatMap { ModelerSkinCurve($0) }?.length ?? 0 }
                #expect(abs(join.openLength - rim) < 0.01 * rim, "\(join.openLength) open, the rim is \(rim)")
            }
        }
    }

    @Test func aRoundHoleIsFilledWithNoSeam() throws {
        // The end of a round body: a wall of rings closed by a cap that runs
        // on from it.
        let rings = [(0.0, 0.5), (0.3, 0.5), (0.6, 0.45), (0.8, 0.35)].map { z, r in SkinKit.circle(Vec3(0, 0, z), r) }
        for how in [ModelerSkin.Meeting.tangent, .curvature] {
            var (b, c) = try SkinKit.body(rings)
            let wall = try b.addSkin(.init(kind: .loft, curves: c))
            let cap = try b.addSkin(.init(kind: .edges, curves: [c[3]], seams: [.init(curve: c[3], surface: wall, meeting: how)]))
            let seam = try #require(b.skinSeams().first)
            #expect(seam.angle < 0.05, "\(seam)")
            if how == .curvature { #expect(seam.curvature < 0.02, "\(seam)") }
            // It swells out past its rim rather than lying flat in it.
            let top = try #require(b.skinMeshes().first { $0.0 == cap }?.1).positions.map(\.z).max() ?? 0
            #expect(top > 0.85 && top < 1.3, "\(top)")
        }
    }

    @Test func twoSurfacesCannotEachHangOnTheOther() throws {
        var (b, first, second) = try Self.pair(.tangent)
        var skin = try #require(b.skins?[first])
        skin.seams = [.init(curve: .path(3), surface: second, meeting: .tangent)]
        let kept = b
        #expect(throws: ModelerError.self) { try b.setSkin(first, to: skin) }
        #expect(b == kept)
        #expect(throws: ModelerError.self) { try b.removeSkin(first) }
    }

    @Test func aSurfaceStartsFromAnothersFreeEdge() throws {
        var (b, c) = try SkinKit.body([SkinKit.bonnet[0], SkinKit.bonnet[1], SkinKit.bonnet[2],
                                       SkinKit.curve(Vec3(1.1, 0.4, 0), Vec3(1.12, 0.4, 0.2), Vec3(1.12, 0.35, 0.4), Vec3(1.1, 0.3, 0.6))])
        let top = try b.addSkin(.init(kind: .loft, curves: Array(c[0...2])))
        let edge = ModelerSkin.Curve.side(surface: top, side: 1)
        _ = try b.addSkin(.init(kind: .loft, curves: [edge, c[3]], seams: [.init(curve: edge, surface: top, meeting: .curvature)]))
        let seam = try #require(b.skinSeams().first)
        #expect(seam.meeting == .curvature, "\(seam)")
        try b.joinSkins([top, 6])
        let join = try #require(b.joins().first)
        let rims = SkinKit.edgeLength(b)
        let shared = try #require(try b.solvedSkins()[top]?.edgeCurve(1)).length
        #expect(abs(join.openLength - (rims - 2 * shared)) < 1e-3)
    }
}

@Suite("Cutting and sewing surfaces made from curves")
struct ModelerSkinTrimTests {

    static func sheet() throws -> (ModelerBody, Int) {
        let p = [Vec3(0, 0, 0), Vec3(2, 0, 0), Vec3(2, 0, 1), Vec3(0, 0, 1)]
        var (b, c) = try SkinKit.body((0..<4).map { SkinKit.line(p[$0], p[($0 + 1) % 4]) })
        let id = try b.addSkin(.init(kind: .edges, curves: c))
        return (b, id)
    }

    @Test func aFlatSheetIsCutToSize() throws {
        let disc = Double.pi * 0.3 * 0.3
        // A round hole, what is inside it, an arch bitten out of the edge,
        // and the side of a line, all from the same sheet.
        let cases: [(ModelerSweepPath, ModelerSkin.Trim.Keep, Double)] = [
            (SkinKit.circle(Vec3(1, 0.4, 0.5), 0.3, flat: true), .outside, 2 - disc),
            (SkinKit.circle(Vec3(1, 0.4, 0.5), 0.3, flat: true), .inside, disc),
            (SkinKit.circle(Vec3(1, 0, 1), 0.3, flat: true), .outside, 2 - disc / 2),
            (SkinKit.line(Vec3(0.5, 0.1, -0.2), Vec3(0.5, 0.1, 1.3)), .near(Vec3(1.5, 0, 0.5)), 1.5),
            (SkinKit.line(Vec3(0.5, 0.1, -0.2), Vec3(0.5, 0.1, 1.3)), .near(Vec3(0.1, 0, 0.5)), 0.5),
        ]
        for (path, keep, area) in cases {
            var (b, id) = try Self.sheet()
            let cut = try b.addPath(path)
            try b.trimSkin(id, by: .init(path: cut, keep: keep))
            let m = try #require(b.skinMeshes().first?.1)
            #expect(abs(m.area - area) < 0.002, "\(m.area), not \(area)")
            #expect(try b.solvedSkins()[id]?.trimEdges.count == 1)
            let again = try JSONDecoder().decode(ModelerBody.self, from: JSONEncoder().encode(b))
            #expect(again == b)
        }
        // A curve that misses it, or stops on it, is refused and nothing changes.
        var (b, id) = try Self.sheet()
        let short = try b.addPath(SkinKit.line(Vec3(0.5, 0, 0.2), Vec3(0.5, 0, 0.6)))
        let away = try b.addPath(SkinKit.circle(Vec3(9, 0, 9), 0.3, flat: true))
        let kept = b
        #expect(throws: ModelerError.self) { try b.trimSkin(id, by: .init(path: short, keep: .near(.zero))) }
        #expect(throws: ModelerError.self) { try b.trimSkin(id, by: .init(path: away, keep: .outside)) }
        #expect(b == kept)
    }

    @Test func aWheelArchIsCutFromAFender() throws {
        var (b, c) = try SkinKit.body(SkinKit.fender)
        let id = try b.addSkin(.init(kind: .edges, curves: c))
        let whole = try #require(b.skinMeshes().first?.1).area
        let arch = try b.addPath(SkinKit.circle(Vec3(0.6, 0.25, 0.8), 0.28))
        try b.trimSkin(id, by: .init(path: arch, keep: .outside))
        let m = try #require(b.skinMeshes().first?.1)
        #expect(m.area < whole * 0.9 && m.area > whole * 0.5)
        // Nothing of it is left inside the arch, and the cut is the arch.
        let inside = m.positions.map { hypot($0.x - 0.6, $0.y - 0.25) }.min() ?? 0
        #expect(abs(inside - 0.28) < 5e-4)
        #expect(m.triangles.allSatisfy { t in
            (m.positions[t.1] - m.positions[t.0]).cross(m.positions[t.2] - m.positions[t.0]).dot(m.normals[t.0]) > -1e-9
        })
        // The lip: a surface from the cut edge inward, sewn to it.
        let lip = SkinKit.circle(Vec3(0.6, 0.25, 0.2), 0.28)
        _ = lip
        let cut = ModelerSkin.Curve.side(surface: id, side: ModelerSkin.trimSide)
        let edge = try #require(try b.solvedSkins()[id]?.edgeCurve(ModelerSkin.trimSide))
        let back = try b.addPath(ModelerSweepPath(start: edge.point(0) - Vec3(0, 0, 0.08), segments: (1...24).map {
            .line(to: edge.point(Double($0) / 24) - Vec3(0, 0, 0.08))
        }))
        let made = try b.addSkin(.init(kind: .loft, curves: [cut, .path(back)]))
        try b.joinSkins([id, made])
        let join = try #require(b.joins().first)
        let rims = SkinKit.edgeLength(b)
        #expect(abs(join.openLength - (rims - 2 * edge.length)) < 0.01, "\(join.openLength) of \(rims), the cut is \(edge.length)")
        // Moving the arch moves the cut.
        try b.movePathPoint(arch, 0, by: Vec3(0.02, 0, 0))
        let movedArea = try #require(b.skinMeshes().first?.1).area
        #expect(movedArea != m.area)
    }

    @Test func sixFacesSewIntoABox() throws {
        var b = ModelerBody()
        let p = [0, 1].flatMap { y in [Vec3(0, y, 0), Vec3(1, y, 0), Vec3(1, y, 1), Vec3(0, y, 1)] }
        func edge(_ i: Int, _ j: Int) throws -> ModelerSkin.Curve { .path(try b.addPath(SkinKit.line(p[i], p[j]))) }
        let low = try (0..<4).map { try edge($0, ($0 + 1) % 4) }
        let high = try (0..<4).map { try edge($0 + 4, ($0 + 1) % 4 + 4) }
        let posts = try (0..<4).map { try edge($0, $0 + 4) }
        var faces = [try b.addSkin(.init(kind: .edges, curves: low)), try b.addSkin(.init(kind: .edges, curves: high))]
        for k in 0..<4 { faces.append(try b.addSkin(.init(kind: .edges, curves: [low[k], posts[(k + 1) % 4], high[k], posts[k]]))) }
        try b.joinSkins(faces)
        let join = try #require(b.joins().first)
        #expect(join.closed && abs(join.volume - 1) < 1e-9)
        let mesh = b.mesh()
        #expect(mesh.positions.count > 0)
        // Five of them are not closed, and say how much is open.
        try b.removeSkin(faces[1])
        let open = try #require(b.joins().first)
        #expect(!open.closed && abs(open.openLength - 4) < 1e-9 && b.volume() == 0)
    }
}

@Suite("Surfaces made from curves turned into smooth objects")
struct ModelerSkinCageTests {

    /// How far the smooth surface's points are from the surface's own.
    static func off(_ cage: ModelerCageMesh, from s: ModelerSkinMesh) -> Double {
        var worst = 0.0
        for p in stride(from: 0, to: cage.positions.count, by: max(1, cage.positions.count / 160)).map({ cage.positions[$0] }) {
            var best = Double.infinity
            for (a, b, c) in s.corners {
                let n = (b - a).cross(c - a)
                guard n.length > 0 else { continue }
                let q = p - n.normalized * (p - a).dot(n.normalized)
                let inside = (b - a).cross(q - a).dot(n) >= -1e-9 && (c - b).cross(q - b).dot(n) >= -1e-9 && (a - c).cross(q - c).dot(n) >= -1e-9
                best = min(best, inside ? (p - q).length : min(ModelerSkinCurve.gap(p, a, b), ModelerSkinCurve.gap(p, b, c), ModelerSkinCurve.gap(p, c, a)))
            }
            worst = max(worst, best)
        }
        return worst
    }

    @Test func theSmoothObjectFollowsTheSurface() throws {
        let ring = SkinKit.circle(Vec3(0, 0, 0), 0.5)
        let five = (0..<5).map { k -> Vec3 in let w = 2 * Double.pi * Double(k) / 5; return Vec3(cos(w), 0.2 * cos(2 * w), sin(w)) }
        let cases: [(ModelerSkin.Kind, [ModelerSweepPath])] = [
            (.loft, SkinKit.bonnet), (.edges, SkinKit.fender), (.network, SkinKit.roof), (.edges, [ring]), (.edges, [SkinKit.loop(five)]),
            (.loft, [ring, SkinKit.circle(Vec3(0, 0, 0.5), 0.4), SkinKit.circle(Vec3(0, 0, 1), 0.5)]),
        ]
        for (kind, paths) in cases {
            var (b, c) = try SkinKit.body(paths)
            let id = try b.addSkin(.init(kind: kind, curves: c))
            let was = try #require(b.skinMeshes().first?.1)
            let cage = try b.smoothSkins([id], density: 12)
            #expect(b.skins == nil && b.paths?.count == paths.count)
            let mesh = try #require(b.cageMeshes(.render).first?.1)
            let off = Self.off(mesh, from: was)
            #expect(off < 0.004, "\(kind) of \(paths.count): \(off)")
            #expect(b.cages?[cage]?.isClosed == false)
        }
    }

    @Test func aJoinedSolidBecomesOneClosedObject() throws {
        let rings = [0.0, 0.5, 1].map { SkinKit.circle(Vec3(0, 0, $0), 0.5) }
        var (b, c) = try SkinKit.body(rings)
        let wall = try b.addSkin(.init(kind: .loft, curves: c))
        let caps = try [c[0], c[2]].map { try b.addSkin(.init(kind: .edges, curves: [$0])) }
        try b.joinSkins([wall] + caps)
        let held = b.volume()
        let cage = try b.smoothSkins([wall], density: 16)
        #expect(b.cages?[cage]?.isClosed == true)
        #expect((b.cages?[cage]?.creases.count ?? 0) == 32)
        #expect(abs(b.volume() - held) < 0.01 * held, "\(b.volume()) against \(held)")
    }
}

/// Sections taken every 15 cm along a car's side: what a blended sweep
/// refused ("would not close into a sound solid") until surfaces came.
@Suite("Surfaces through close sections")
struct ModelerSkinDenseTests {
    /// Where along the car, then each section's corners (across, up).
    static let dense: [(Double, [[Double]])] = [
        (0.91, [[0.6200, 0.8565], [0.6617, 0.8616], [0.7033, 0.8669], [0.7450, 0.8724], [0.7867, 0.8781], [0.8283, 0.8840], [0.8700, 0.8900], [0.9154, 0.8758], [0.9509, 0.8364], [0.9672, 0.7903], [0.9700, 0.7600], [0.9650, 0.7250], [0.9580, 0.6900], [0.6200, 0.6900]]),
        (0.76, [[0.6200, 0.8575], [0.6612, 0.8615], [0.7023, 0.8657], [0.7435, 0.8700], [0.7846, 0.8744], [0.8258, 0.8790], [0.8670, 0.8837], [0.9124, 0.8696], [0.9479, 0.8302], [0.9642, 0.7841], [0.9670, 0.7537], [0.9620, 0.7187], [0.9550, 0.6837], [0.6200, 0.6837]]),
        (0.61, [[0.6200, 0.8574], [0.6600, 0.8595], [0.7001, 0.8617], [0.7401, 0.8639], [0.7802, 0.8662], [0.8202, 0.8686], [0.8602, 0.8711], [0.9056, 0.8569], [0.9411, 0.8175], [0.9575, 0.7714], [0.9602, 0.7411], [0.9552, 0.7061], [0.9482, 0.6711], [0.6200, 0.6711]]),
        (0.46, [[0.6200, 0.8532], [0.6589, 0.8544], [0.6978, 0.8557], [0.7367, 0.8570], [0.7756, 0.8583], [0.8145, 0.8597], [0.8534, 0.8611], [0.8988, 0.8470], [0.9343, 0.8076], [0.9506, 0.7615], [0.9534, 0.7311], [0.9484, 0.6961], [0.9414, 0.6611], [0.6200, 0.6611]]),
        (0.31, [[0.6200, 0.8556], [0.6583, 0.8564], [0.6967, 0.8571], [0.7350, 0.8579], [0.7733, 0.8588], [0.8117, 0.8596], [0.8500, 0.8605], [0.8954, 0.8463], [0.9309, 0.8069], [0.9473, 0.7608], [0.9500, 0.7305], [0.9450, 0.6955], [0.9380, 0.6605], [0.6200, 0.6605]]),
        (0.16, [[0.6200, 0.8616], [0.6586, 0.8618], [0.6972, 0.8619], [0.7358, 0.8621], [0.7744, 0.8623], [0.8130, 0.8625], [0.8516, 0.8627], [0.8970, 0.8486], [0.9325, 0.8091], [0.9489, 0.7631], [0.9516, 0.7327], [0.9466, 0.6977], [0.9396, 0.6627], [0.6200, 0.6627]]),
        (0.01, [[0.6200, 0.8691], [0.6593, 0.8686], [0.6987, 0.8681], [0.7380, 0.8676], [0.7773, 0.8670], [0.8166, 0.8664], [0.8560, 0.8659], [0.9014, 0.8517], [0.9369, 0.8123], [0.9532, 0.7662], [0.9560, 0.7359], [0.9510, 0.7009], [0.9440, 0.6659], [0.6200, 0.6659]]),
        (-0.14, [[0.6200, 0.8770], [0.6602, 0.8757], [0.7005, 0.8744], [0.7407, 0.8730], [0.7810, 0.8716], [0.8212, 0.8702], [0.8615, 0.8687], [0.9069, 0.8545], [0.9424, 0.8151], [0.9587, 0.7690], [0.9615, 0.7387], [0.9565, 0.7037], [0.9495, 0.6687], [0.6200, 0.6687]]),
        (-0.29, [[0.6200, 0.8836], [0.6611, 0.8815], [0.7022, 0.8793], [0.7433, 0.8771], [0.7844, 0.8748], [0.8255, 0.8724], [0.8666, 0.8700], [0.9120, 0.8558], [0.9475, 0.8164], [0.9638, 0.7703], [0.9666, 0.7400], [0.9616, 0.7050], [0.9546, 0.6700], [0.6200, 0.6700]]),
    ]

    private func lofted(every n: Int) throws -> (ModelerBody, [Int]) {
        var b = ModelerBody()
        var sections: [ModelerSkin.Curve] = []
        for k in stride(from: 0, to: Self.dense.count, by: n) {
            let (x, p) = Self.dense[k]
            sections.append(.path(try b.addPath(SkinKit.loop(p.map { Vec3(x, $0[1], $0[0]) }))))
        }
        let side = try b.addSkin(.init(kind: .loft, curves: sections))
        let one = try b.addSkin(.init(kind: .edges, curves: [try #require(sections.first)]))
        let two = try b.addSkin(.init(kind: .edges, curves: [try #require(sections.last)]))
        try b.joinSkins([side, one, two])
        return (b, [side, one, two])
    }

    @Test(arguments: [1, 2, 4]) func closeSectionsMakeASoundSolid(_ every: Int) throws {
        let (b, ids) = try lofted(every: every)
        let join = try #require(b.joins().first)
        #expect(join.closed, "open for \(join.openLength) m at \(String(describing: join.openAt))")
        // What the sections hold, slice by slice.
        func area(_ p: [[Double]]) -> Double {
            abs(p.indices.reduce(0.0) { sum, i in
                let a = p[i], c = p[(i + 1) % p.count]
                return sum + a[0] * c[1] - c[0] * a[1]
            }) / 2
        }
        var held = 0.0
        for (a, c) in zip(Self.dense, Self.dense.dropFirst()) { held += (a.0 - c.0) * (area(a.1) + area(c.1)) / 2 }
        #expect(abs(join.volume - held) / held < 0.02, "holds \(join.volume), the sections \(held)")
        // No folds: along the car, the skin of the side never turns back.
        let solved = try b.solvedSkins()
        let side = try #require(solved[ids[0]])
        for i in 0..<48 {
            var last: Double?
            for j in 0...32 {
                let p = side.jet(Double(i) / 48, Double(j) / 32).p
                if let was = last { #expect(p.x < was + 1e-9, "folds back at \(p)") }
                last = p.x
            }
        }
    }
}

/// What an agent says and is told back.
@Suite("Surfaces by model_solid")
struct ModelerSkinAgentTests {
    private func steps(_ json: String) throws -> [ModelerStep] {
        let args = try AgentJSON.parse(Data("{\"steps\": \(json)}".utf8))
        switch AgentTools.modelerRequest(try #require(args.objectValue), document: nil) {
        case .success(.modelSolid(_, let call)): return call.steps
        case .success(let other): Issue.record("not a model: \(other)"); return []
        case .failure(let e): throw e
        }
    }
    private func said(_ body: ModelerBody, _ json: String) throws -> String {
        var b = body
        do { _ = try b.run(try steps(json)) } catch let e as ModelerStepFailure {
            #expect(b == body, "a refused call left something behind")
            return e.words
        } catch let e as AgentToolError { return e.message }
        return ""
    }

    /// Two panels side by side on one shared line, and the blend between.
    static let panels = """
    [{"drawPath": [[0,0.6,0], {"through": [[0.4,0.78,0.02],[0.8,0.8,0.02],[1.2,0.75,0]]}], "as": "shoulder"},
     {"drawPath": [[1.2,0.75,0], {"curve": [[1.2,0.7,0.2],[1.2,0.5,0.35],[1.2,0.3,0.35]]}], "as": "door edge"},
     {"surface": "fill", "as": "fender", "curves": ["shoulder", "door edge",
        [[0,0.2,0.3], {"curve": [[0.4,0.25,0.45],[0.8,0.3,0.45],[1.2,0.3,0.35]]}],
        [[0,0.6,0], {"curve": [[0,0.55,0.15],[0,0.4,0.3],[0,0.2,0.3]]}]]},
     {"surface": "fill", "as": "bonnet", "meet": "curvature", "curves": ["shoulder",
        [[0,0.6,0], {"curve": [[0,0.66,-0.15],[0,0.72,-0.4],[0,0.72,-0.6]]}],
        [[1.2,0.75,0], {"curve": [[1.2,0.82,-0.15],[1.2,0.9,-0.4],[1.2,0.9,-0.6]]}],
        [[0,0.72,-0.6], {"curve": [[0.4,0.9,-0.6],[0.8,0.95,-0.6],[1.2,0.9,-0.6]]}]]}]
    """

    @Test func namedCurvesMakePanelsThatMeet() throws {
        var b = ModelerBody()
        try b.run(try steps(Self.panels))
        let read = ModelerRead(b)
        let surfaces = try #require(read.surfaces)
        #expect(surfaces.map(\.name) == ["fender", "bonnet"] && surfaces.allSatisfy { $0.kind == "fill" && $0.sides.count == 4 && $0.area > 0.3 })
        #expect(surfaces[0].curves.prefix(2) == ["shoulder", "door edge"])
        let seam = try #require(read.seams?.first)
        #expect(read.seams?.count == 1 && seam.curve == "shoulder" && seam.meets == "curvature" && seam.asked == nil)
        #expect(seam.angle < 0.5 && seam.bend < 5)
        let shoulder = try #require(read.paths?.first { $0.name == "shoulder" })
        #expect(shoulder.points?.count == 4)

        // The shoulder moves and both follow, the meeting kept.
        try b.run(try steps(#"[{"movePoint": "shoulder", "point": 1, "by": [0, 0.05, 0]}]"#))
        let after = ModelerRead(b)
        #expect(after.surfaces?[0].area != surfaces[0].area && after.surfaces?[1].area != surfaces[1].area)
        #expect(after.seams?.first?.meets == "curvature")
        // A looser meeting asked for by name.
        try b.run(try steps(#"[{"surface": "bonnet", "meet": [{"curve": "shoulder", "how": "touching"}]}]"#))
        #expect(ModelerRead(b).seams?.first?.meets == "touching")
        // It is the same body read back from a file.
        let back = try JSONDecoder().decode(ModelerBody.self, from: JSONEncoder().encode(b))
        #expect(ModelerRead(back) == ModelerRead(b))
    }

    @Test func aClosedLoftWithItsEndsIsASolid() throws {
        var b = ModelerBody()
        try b.run(try steps("""
        [{"surface": "loft", "ends": true, "as": "pod", "curves": [
          {"path": [[0.3,0.3,0], {"through": [[0,0.6,0],[-0.3,0.3,0],[0,0,0]]}], "closed": true},
          {"path": [[0.4,0.35,0.8], {"through": [[0,0.75,0.8],[-0.4,0.35,0.8],[0,-0.05,0.8]]}], "closed": true},
          {"path": [[0.2,0.3,1.6], {"through": [[0,0.5,1.6],[-0.2,0.3,1.6],[0,0.1,1.6]]}], "closed": true}]}]
        """))
        let read = ModelerRead(b)
        let join = try #require(read.joins?.first)
        #expect(join.closed && join.open == nil && join.volume > 0.5 && read.volume == join.volume)
        // Turned into a smooth object of the same size.
        try b.run([.smooth(.id(join.id))])
        #expect(b.skins == nil && b.cages?.count == 1)
        #expect(abs((ModelerRead(b).cages?.first?.volume ?? 0) - join.volume) / join.volume < 0.01)
    }

    @Test func aRailSurfaceIsTrimmedJoinedAndErased() throws {
        var b = ModelerBody()
        try b.run(try steps("""
        [{"surface": "rails", "as": "sill", "rails": [[[0,0,0],[2,0,0]], [[0,0,1],[2,0,1]]],
          "curves": [[[0,0,0], {"curve": [[0,0.3,0.2],[0,0.3,0.8],[0,0,1]]}]]},
         {"trim": "sill", "with": {"path": [[0.7,0,0.5], {"arc": [[1,0,0.8],[1.3,0,0.5]]}, {"arc": [[1,0,0.2],[0.7,0,0.5]]}], "closed": true}, "keep": "outside", "along": [0,1,0]},
         {"surface": "fill", "as": "lid", "curves": [{"surface": "sill", "side": "trim 1"}]},
         {"join": ["sill", "lid"]}]
        """))
        let read = ModelerRead(b)
        #expect(read.surfaces?.first?.cutBy?.count == 1 && read.surfaces?.first?.sides.last?.side == "trim 1")
        let join = try #require(read.joins?.first)
        #expect(!join.closed)
        // Open only round the sill's own outline.
        let outline = try #require(read.surfaces?.first).sides.filter { !$0.side.hasPrefix("trim") }.reduce(0) { $0 + $1.length }
        #expect(abs((join.open ?? 0) - outline) < 0.01)
        #expect(try said(b, #"[{"eraseSurface": "sill"}]"#).contains("made from or matched to it"))
        try b.run(try steps(#"[{"eraseSurface": "lid"}, {"trim": "sill", "with": "none"}]"#))
        #expect(b.skins?.count == 1 && b.skinJoins == nil && ModelerRead(b).surfaces?.first?.cutBy == nil)
    }

    @Test func refusalsSayWhatToDo() throws {
        var b = ModelerBody()
        try b.run(try steps(Self.panels))
        #expect(try said(b, #"[{"surface": "fill", "curves": ["sholder", 3]}]"#).contains("there is door edge, shoulder") == true)
        #expect(try said(b, #"[{"surface": "loft"}]"#).contains("curves to make it from"))
        #expect(try said(b, #"[{"surface": "loft", "curves": ["shoulder", "door edge"], "ends": true}]"#).contains("closed sections"))
        #expect(try said(b, #"[{"trim": "fender", "with": "shoulder"}]"#).contains("what to keep"))
        #expect(try said(b, #"[{"movePoint": "shoulder", "point": 9, "by": [0,1,0]}]"#).contains("points 0 to 3"))
        #expect(try said(b, #"[{"join": ["fender", "roof"]}]"#).contains("no surface called roof"))
        #expect(try said(b, #"[{"surface": "fender", "meet": "tangent"}]"#).contains("made before it"))
    }
}
