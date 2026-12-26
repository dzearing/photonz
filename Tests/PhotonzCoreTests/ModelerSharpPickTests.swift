import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// Make Sharp takes off what is picked and nothing else (found by a second
/// pair of eyes on 2026-12-26: one straight piece of a rounded loop took the
/// corner pieces beside it with it, and a corner piece took both its sides).
@Suite("Modeler Make Sharp changes only what is picked")
struct ModelerSharpPickTests {

    typealias Seen = ModelerSeenPickingTests

    static let (w, h, d) = (2.75, 1.5, 2.0)
    static let (up, cut) = (0.483, 0.4)

    /// The reported box: front right upright rounded, back right one bevelled,
    /// the loop round the top softened as `loop`; `top` is front, right, back,
    /// left.
    static func box(_ loop: ModelerSoftening, mode: ModelerPickKind? = .face) throws -> (s: ModelerSession, top: [Int], ups: [Int]) {
        var body = try ModelerSoftenTests.box(w, h, d)
        let ups = try [Vec3(w, 0, d), Vec3(w, 0, 0)].map { try #require(ModelerSoftenTests.edge(body, $0, $0 + Vec3(0, h, 0))) }
        try body.soften([ups[0]], ModelerSoftening(.round, size: up))
        try body.soften([ups[1]], ModelerSoftening(.bevel, size: cut))
        let ring = [Vec3(0, h, d), Vec3(w, h, d), Vec3(w, h, 0), Vec3(0, h, 0)]
        let top = try (0..<4).map { try #require(ModelerSoftenTests.edge(body, ring[$0], ring[($0 + 1) % 4])) }
        try body.soften(top, loop)
        return (Seen.session(body, mode), top, ups)
    }

    static func corner(_ s: ModelerSession, _ up: Int) -> Int { Seen.top(s.body, up) }

    /// A click on the piece over the rounded or the bevelled corner, on the
    /// right piece or on the front one, `r` the loop's size.
    enum Piece { case round, bevel, right, front }
    static func click(_ s: inout ModelerSession, _ piece: Piece, _ r: Double, _ change: ModelerPickChange = .replace) {
        let k = r * (1 - 0.5.squareRoot()), half = 0.5.squareRoot(), y = h - k
        let at: Vec3 = switch piece {
        case .right: Vec3(w - k, y, 1)
        case .front: Vec3(1, y, d - k)
        case .round: Vec3(w - up + (up - k) * half, y, d - up + (up - k) * half)
        case .bevel: Vec3(w - cut / 2 - k * half, y, cut / 2 + k * half)
        }
        s.pick(Seen.ray(at + Vec3(piece == .front ? 0 : 2, 2, piece == .bevel ? -1 : piece == .right ? 0 : 2), at), change)
    }

    static func sharpen(_ s: inout ModelerSession) throws {
        #expect(s.sharpRefusal == nil)
        try ModelerLoopRoundTests.land(try #require(s.softenSteps(nil)), &s)
    }

    @Test("One straight piece alone says to pick the corner pieces, and with them goes sharp", arguments: [0.08, 0.184, 0.3])
    func straightPiece(r: Double) throws {
        var (s, top, ups) = try Self.box(.init(.round, size: r))
        Self.click(&s, .right, r)
        #expect(s.picks == [.edge(top[1])])
        #expect(s.sharpRefusal == "Pick the corner pieces too")
        #expect(s.softenSteps(nil) == nil)
        Self.click(&s, .round, r, .add)
        #expect(s.sharpRefusal == "Pick the corner piece too", "the one over the bevel is not picked yet")
        Self.click(&s, .bevel, r, .add)
        try Self.sharpen(&s)
        #expect(top.map { s.body.softening(of: $0)?.size } == [r, nil, r, r], "the pieces beyond the corners keep their round")
        #expect(ups.allSatisfy { s.body.softening(of: $0) != nil })
        #expect(s.picks == [.edge(top[1])], "what went sharp is what stays picked")
        #expect(ModelerRunOutTests.wrong(s.body) == [])
    }

    @Test("The front piece names the one corner piece it runs into")
    func frontPiece() throws {
        var (s, top, _) = try Self.box(.init(.round, size: 0.184))
        Self.click(&s, .front, 0.184)
        #expect(s.sharpRefusal == "Pick the corner piece too")
        Self.click(&s, .round, 0.184, .add)
        try Self.sharpen(&s)
        #expect(top.map { s.body.softening(of: $0) == nil } == [true, false, false, false])
    }

    @Test("A corner piece alone says to pick an edge beside it and changes nothing, also where the loop is bigger than the corner",
          arguments: [0.184, 0.4, 0.7])
    func cornerPiece(r: Double) throws {
        for (up, piece) in [(0, Piece.round), (1, .bevel)] {
            var (s, _, ups) = try Self.box(.init(.round, size: r))
            let v = Self.corner(s, ups[up])
            guard s.picker.soft?.surfacesSeen.contains(.corner(vertex: v)) == true else { continue }
            s.pickExactly([])
            s.take(s.picker.surface(.corner(vertex: v)), .replace)
            #expect(s.sharpRefusal == "Pick an edge beside it too", "\(piece) \(r)")
            #expect(s.softenSteps(nil) == nil)
            #expect(s.deletePick() == nil)
            #expect(s.deleteRefusal == "Pick an edge beside it too")
        }
    }

    @Test("The corner of a box rounded all over is no edge of its own, and one edge there goes sharp with the corners at its ends")
    func ball() throws {
        var body = try ModelerSoftenTests.box(1, 1, 1)
        try body.soften(body.softenableEdges(), .init(.round, size: 0.2))
        var s = Seen.session(body, .face)
        let v = try #require(body.vertices.keys.min())
        s.take(s.picker.surface(.corner(vertex: v)), .replace)
        #expect(s.picks.count == 3 && s.sharpRefusal == "Pick an edge beside it too")
        let edge = try #require(body.edges.keys.min()), ends = try #require(body.edges[edge])
        s.pickExactly([.edge(edge)])
        #expect(s.sharpRefusal == "Pick the corner pieces too" && s.sharpening.missing == [.corner(vertex: ends.start), .corner(vertex: ends.end)])
        for v in [ends.start, ends.end] { s.take(s.picker.surface(.corner(vertex: v)), .add) }
        try Self.sharpen(&s)
        #expect(s.body.softenings?.count == 11 && s.body.softening(of: edge) == nil)
    }

    @Test("The whole loop, picked by a double click or left picked by Round, goes sharp in one go", arguments: [ModelerPickKind.edge, .face])
    func wholeLoop(mode: ModelerPickKind) throws {
        var (s, top, ups) = try Self.box(.init(.round, size: 0.184), mode: .edge)
        s.pickLoop(Seen.ray(Vec3(1, 6, 1), Vec3(1, Self.h, Self.d - 0.184)))
        s.setPickMode(mode)
        if mode == .face { s.pickExactly(top.map { .edge($0) }) }
        try Self.sharpen(&s)
        #expect(top.allSatisfy { s.body.softening(of: $0) == nil } && ups.allSatisfy { s.body.softening(of: $0) != nil })
    }

    @Test("With lines on, the curve over the corner is the corner piece")
    func lines() throws {
        var (s, top, ups) = try Self.box(.init(.round, size: 0.184), mode: .edge)
        s.pick(Seen.ray(Vec3(Self.w - 0.184, 6, 1), Vec3(Self.w - 0.184, Self.h, 1)))
        #expect(s.picks == [.edge(top[1])] && s.sharpRefusal == "Pick the corner pieces too")
        for up in ups {
            let v = Self.corner(s, up)
            let rim = try #require(s.picker.seenLines.first { if case .rim(_, v) = $0.part { true } else { false } })
            s.pick(Seen.ray(rim.middle + Vec3(0, 4, 0), rim.middle), .add)
        }
        try Self.sharpen(&s)
        #expect(top.map { s.body.softening(of: $0) == nil } == [false, true, false, false])
        // The curve alone.
        (s, top, ups) = try Self.box(.init(.round, size: 0.184), mode: .edge)
        for line in s.picker.seenLines.map(\.part) where line == .end(edge: ups[0], vertex: Self.corner(s, ups[0])) || line.edge.map(top.contains) == true {
            guard line.corner == Self.corner(s, ups[0]), case .end(let e, _) = line, e == ups[0] else { continue }
            s.take([ModelerSeen(.edge(e), line)], .replace)
            #expect(s.sharpRefusal == "Pick an edge beside it too")
        }
    }

    @Test("The upright asks for the piece the loop runs round it with, then the loop turns a plain corner there")
    func upright() throws {
        var (s, top, ups) = try Self.box(.init(.round, size: 0.184))
        s.pickExactly([.edge(ups[0])])
        #expect(s.sharpRefusal == "Pick the corner piece too")
        s.take(s.picker.surface(.corner(vertex: Self.corner(s, ups[0]))), .add)
        try Self.sharpen(&s)
        #expect(top.allSatisfy { s.body.softening(of: $0) != nil } && s.body.softening(of: ups[0]) == nil)
    }

    @Test("The right-click's Make Sharp asks for the same, and Delete on a round too")
    func otherWays() throws {
        var (s, top, ups) = try Self.box(.init(.round, size: 0.184))
        #expect(s.sharpening(of: top[1]).refusal == "Pick the corner pieces too")
        #expect(s.sharpening(of: ups[0]).refusal == "Pick the corner piece too")
        Self.click(&s, .right, 0.184)
        #expect(s.deletePick() == nil && s.deleteRefusal == "Pick the corner pieces too")
        Self.click(&s, .round, 0.184, .add)
        Self.click(&s, .bevel, 0.184, .add)
        #expect(s.deletePick() == [.delete([.edge(top[1])])], "the rounds past the corner pieces stay")
        #expect([s.deleteRefusal, "Pick an edge beside it too", "Pick the corner pieces too"].allSatisfy { $0.count <= 30 })
    }

    // MARK: Whatever the sizes

    /// The digest's box, 4 by 1.25 by 6: uprights of 0.25, one round and one
    /// bevelled, the loop round the top `size`.
    static func digest(_ shape: ModelerSoftening.Shape, _ size: Double) throws -> (s: ModelerSession, top: [Int], corners: [Int]) {
        var body = try ModelerSoftenTests.box(4, 1.25, 6)
        let ups = try [Vec3(4, 0, 6), Vec3(4, 0, 0)].map { try #require(ModelerSoftenTests.edge(body, $0, $0 + Vec3(0, 1.25, 0))) }
        try body.soften([ups[0]], .init(.round, size: 0.25))
        try body.soften([ups[1]], .init(.bevel, size: 0.25))
        let ring = [Vec3(0, 1.25, 6), Vec3(4, 1.25, 6), Vec3(4, 1.25, 0), Vec3(0, 1.25, 0)]
        let top = try (0..<4).map { try #require(ModelerSoftenTests.edge(body, ring[$0], ring[($0 + 1) % 4])) }
        try body.soften(top, .init(shape, size: size))
        return (Seen.session(body, .face), top, ups.map { Seen.top(body, $0) })
    }

    /// What is picked, in the words of the box.
    enum Picked: CaseIterable { case front, right, roundCorner, bevelCorner, cornerAndFront, cornerAndRight, wrongCorner }

    @Test("Smaller than the upright, as big or bigger: what was not lit is still there, and what is asked for is marked",
          arguments: [ModelerSoftening.Shape.round, .bevel], [0.1, 0.25, 0.4])
    func everySize(shape: ModelerSoftening.Shape, size: Double) throws {
        for picked in Picked.allCases {
            var (s, top, corners) = try Self.digest(shape, size)
            let pieces: [ModelerSoftPart] = switch picked {
            case .front: [.round(edge: top[0])]
            case .right: [.round(edge: top[1])]
            case .roundCorner: [.corner(vertex: corners[0])]
            case .bevelCorner: [.corner(vertex: corners[1])]
            case .cornerAndFront: [.corner(vertex: corners[0]), .round(edge: top[0])]
            case .cornerAndRight: [.corner(vertex: corners[0]), .round(edge: top[1])]
            case .wrongCorner: [.corner(vertex: corners[1]), .round(edge: top[0])]
            }
            for piece in pieces { s.take(s.picker.surface(piece), .add) }
            let before = Set(s.picker.soft?.surfacesSeen ?? []), body = s.body, name = "\(shape) \(size) \(picked)"
            #expect(before.isSuperset(of: pieces), "\(name)")
            #expect(s.askToSharpen() == (picked == .cornerAndFront ? nil : picked == .right ? "Pick the corner pieces too"
                    : pieces.count == 1 && picked != .front ? "Pick an edge beside it too" : "Pick the corner piece too"), "\(name)")
            let asked: Set<ModelerSoftPart> = switch picked {
            case .front, .wrongCorner: [.corner(vertex: corners[0])]
            case .right: Set(corners.map { .corner(vertex: $0) })
            case .cornerAndRight: [.corner(vertex: corners[1])]
            case .cornerAndFront: []
            case .roundCorner, .bevelCorner: s.askedPieces
            }
            #expect(s.askedPieces == asked && s.askedOutlines.count == asked.count && s.askedDots { _ in false }.count == asked.count, "\(name)")
            if picked != .cornerAndFront {
                #expect(!s.askedPieces.isEmpty && s.softenSteps(nil) == nil && s.body == body, "\(name)")
            }
            // Clicked, no Shift held, the pieces marked are added to the pick.
            for _ in 0..<4 where s.askToSharpen() != nil {
                let piece = try #require(s.askedPieces.min { "\($0)" < "\($1)" })
                let tri = try #require(s.picker.triangles.filter { piece.edge == nil ? .corner(vertex: $0.corner ?? -1) == piece : $0.edge == piece.edge }
                    .max { ($0.b - $0.a).cross($0.c - $0.a).length < ($1.b - $1.a).cross($1.c - $1.a).length })
                let at = (tri.a + tri.b + tri.c) * (1.0 / 3), n = (tri.b - tri.a).cross(tri.c - tri.a).normalized
                let had = s.picker.surfacesLit(s.picks, parts: s.pickedParts)
                s.pick(Seen.ray(at + n * 3, at))
                #expect(s.picker.surfacesLit(s.picks, parts: s.pickedParts).isSuperset(of: had.union([piece])), "\(name) \(piece)")
            }
            let lit = s.picker.surfacesLit(s.picks, parts: s.pickedParts)
            try Self.sharpen(&s)
            let after = Set(s.picker.soft?.surfacesSeen ?? [])
            #expect(before.subtracting(after).isSubset(of: lit), "\(name) took \(before.subtracting(after).subtracting(lit))")
            #expect(!before.subtracting(after).isEmpty && ModelerRunOutTests.wrong(s.body) == [], "\(name)")
            #expect(s.askedPieces.isEmpty)
        }
    }

    @Test("What was asked for is marked until the pick it goes with is let go")
    func askedFor() throws {
        var (s, top, corners) = try Self.digest(.round, 0.4)
        s.take([ModelerSeen(.edge(top[0]), .round(edge: top[0]))], .replace)
        #expect(s.askedPieces.isEmpty, "nothing is marked before it is asked for")
        #expect(s.deletePick() == nil && s.askedPieces == [.corner(vertex: corners[0])], "Delete marks it too")
        let marked = { (s: ModelerSession) in s.marks(in: ModelerMarkView(hidden: { _ in false })).contains { if case .line(_, .redline, _, _, _) = $0 { true } else { false } } }
        #expect(s.askedSurfaces == ["Corner\(corners[0])"], "the piece itself is tinted, not a flat shape laid over the view")
        #expect(marked(s))
        // Seen from the far side its dot is still drawn whole, and takes a click.
        let dot = try #require(s.askedDots { _ in true }.first)
        let dots = s.marks(in: ModelerMarkView(hidden: { _ in true })).filter { if case .dot(dot, _, .redline, 1, _) = $0 { true } else { false } }
        #expect(dots.count == 1)
        var behind = s
        behind.pick(Seen.ray(Vec3(-6, 4, -6), dot))
        #expect(behind.picker.surfacesLit(behind.picks, parts: behind.pickedParts) == [.round(edge: top[0]), .corner(vertex: corners[0])])
        #expect(behind.sharpRefusal == nil && behind.askedDots { _ in false }.isEmpty && behind.askedSurfaces.isEmpty)
        // A wrong corner added: the right one stays marked.
        s.take(s.picker.surface(.corner(vertex: corners[1])), .add)
        #expect(s.askToSharpen() == "Pick the corner piece too" && s.askedPieces == [.corner(vertex: corners[0])])
        s.clearPick()
        #expect(s.askedPieces.isEmpty && !marked(s))
        s.take([ModelerSeen(.edge(top[0]), .round(edge: top[0]))], .replace)
        #expect(s.askedPieces.isEmpty)
    }

    /// The second look's box: uprights of 0.3 on the right and 0.6 on the
    /// left, the top `size`, the front piece picked.
    static func curvedAway(_ size: Double = 0.4) throws -> (s: ModelerSession, top: [Int], left: Int, right: Int, ups: [Int]) {
        var body = try ModelerSoftenTests.box(2.8, 1.25, 2)
        let ups = try [Vec3(2.8, 0, 2), Vec3(0, 0, 2)].map { try #require(ModelerSoftenTests.edge(body, $0, $0 + Vec3(0, 1.25, 0))) }
        try body.soften([ups[0]], .init(.round, size: 0.3))
        try body.soften([ups[1]], .init(.round, size: 0.6))
        let ring = [Vec3(0, 1.25, 2), Vec3(2.8, 1.25, 2), Vec3(2.8, 1.25, 0), Vec3(0, 1.25, 0)]
        let top = try (0..<4).map { try #require(ModelerSoftenTests.edge(body, ring[$0], ring[($0 + 1) % 4])) }
        try body.soften(top, .init(.round, size: size))
        var s = Seen.session(body, .face)
        s.take(s.picker.surface(.round(edge: top[0])), .replace)
        return (s, top, Seen.top(body, ups[1]), Seen.top(body, ups[0]), ups)
    }

    @Test("A corner that curves away has its dot on the part that is seen, and its outline is faint only round the back")
    func curvesAway() throws {
        var (s, _, left, right, _) = try Self.curvedAway()
        #expect(s.askToSharpen() == "Pick the corner pieces too")
        #expect(s.askedSurfaces == ["Corner\(left)", "Corner\(right)"])
        // From the front right the middle of the left corner is out of sight.
        let eye = Vec3(9, 2.4, 3)
        let hidden = { [picker = s.picker] (p: Vec3) in picker.isHidden(p, from: eye) }
        #expect(s.askedDots { _ in false }.contains(where: hidden), "the view hides neither middle, so this shows nothing")
        let dots = s.askedDots(hidden: hidden)
        #expect(dots.count == 2 && !dots.contains(where: hidden))
        for dot in dots {
            let tri = try #require(s.picker.softPiece(along: Seen.ray(eye, dot)))
            #expect(tri.corner == left || tri.corner == right, "the dot is off the piece it marks")
        }
        let marks = s.marks(in: ModelerMarkView(hidden: hidden))
        let lines = marks.compactMap { if case .line(let run, .redline, let opacity, _, _) = $0 { (run, opacity) } else { nil } }
        #expect(lines.contains { $0.1 == 1 } && lines.contains { $0.1 < 0.5 }, "seen and unseen are told apart along one outline")
        #expect(!marks.contains { if case .area(_, .redline, _) = $0 { true } else { false } })
        // The dot takes the click where it is drawn.
        for dot in dots { s.pick(Seen.ray(eye, dot)) }
        #expect(s.sharpRefusal == nil && s.askedPieces.isEmpty)
    }

    @Test("The upright alone takes the corner only where the corner is lit with it, else asks", arguments: [0.1, 0.3, 0.302, 0.4, 0.55])
    func uprightEverySize(size: Double) throws {
        var (s, top, _, right, ups) = try Self.curvedAway(size)
        s.take(s.picker.surface(.round(edge: ups[0])), .replace)
        // The smaller round is the one that runs on round the corner, and
        // the corner is picked, and seen picked, with it.
        let lights = s.litSurfaces.contains("Corner\(right)")
        #expect(lights == (size > 0.3))
        #expect(s.askToSharpen() == (lights ? nil : "Pick the corner piece too"))
        #expect(s.askedPieces == (lights ? [] : [.corner(vertex: right)]))
        if !lights { s.take(s.picker.surface(.corner(vertex: right)), .add) }
        try Self.sharpen(&s)
        #expect(s.body.softening(of: ups[0]) == nil && s.body.softening(of: ups[1]) != nil)
        #expect(top.allSatisfy { s.body.softening(of: $0) != nil } && ModelerRunOutTests.wrong(s.body) == [])
    }

    @Test("A right click on a round picked only by its corner piece picks the round")
    func underTheMenu() throws {
        var (s, top, corners) = try Self.digest(.round, 0.1)
        s.take(s.picker.surface(.corner(vertex: corners[0])), .replace)
        s.pickForDelete(.edge(top[0]))
        #expect(s.picks == [.edge(top[0])] && s.sharpRefusal == "Pick the corner piece too")
    }

    // MARK: After every other tool

    @Test("Whatever tool came before, one piece made sharp leaves every other piece round, or says why not",
          arguments: [ComboStart.roundedBox, .oneRound, .oneBevel, .twoRounds, .roundedRim])
    func everyPiece(_ start: ComboStart) throws {
        var done = 0
        for tool in ComboTool.allCases {
            var none: ComboRandom?
            var b = try start.body()
            guard let step = Combo.step(tool, on: Combo.defaultFace(b), in: b, rng: &none), Combo.run(step, on: &b, picking: false) == .works,
                  b.softenings?.isEmpty == false else { continue }
            let fresh = Seen.session(b, .face)
            guard let soft = fresh.picker.soft else { continue }
            // Every piece on a small model, a few spread over a big one.
            let pieces = soft.surfacesSeen
            for piece in stride(from: 0, to: pieces.count, by: max(1, pieces.count / 6)).map({ pieces[$0] }) {
                var s = fresh
                s.take(s.picker.surface(piece), .replace)
                // What it asks for is marked, and picking that gets there.
                for _ in 0..<4 {
                    guard let why = s.askToSharpen() else { break }
                    #expect(why.count <= 30 && !s.askedPieces.isEmpty, "\(start), \(tool), \(piece): \(why)")
                    #expect(s.askedOutlines.count >= s.askedPieces.count, "\(start), \(tool), \(piece): asked for and not drawn")
                    for one in s.askedPieces.prefix(piece.edge == nil ? 1 : 9) { s.take(s.picker.surface(one), .add) }
                }
                let lit = s.picker.surfacesLit(s.picks, parts: s.pickedParts)
                guard let steps = s.softenSteps(nil) else {
                    Issue.record("\(start), \(tool), \(piece): asks and asks")
                    continue
                }
                // Half of an edge cut in two is refused by the model itself.
                var now = s.body
                do { try now.run(steps) } catch { continue }
                s.replaceBody(now)
                done += 1
                let left = Set(s.picker.soft?.surfacesSeen ?? [])
                // A corner piece still there is there as it was.
                func shape(_ soft: ModelerSoftened?, _ part: ModelerSoftPart) -> Set<[Int]> {
                    Set(soft?.outline(of: part).joined().map { p in [p.x, p.y, p.z].map { Int(($0 * 1e6).rounded()) } } ?? [])
                }
                for other in pieces where !lit.contains(other) && left.contains(other) {
                    guard case .corner = other else { continue }
                    #expect(shape(soft, other) == shape(s.picker.soft, other), "\(start), \(tool): \(piece) sharp reshaped \(other)")
                }
                for other in pieces where !lit.contains(other) && !left.contains(other) {
                    Issue.record("\(start), \(tool): \(piece) sharp took \(other)")
                }
            }
        }
        #expect(done > 10, "\(start): only \(done) made sharp")
    }

    // MARK: The line the cut leaves round a rounded corner

    @Test("A flat cut running out at a rounded corner leaves a smooth curve in it",
          arguments: [(0.184, 1), (0.08, 1), (0.4, 1), (0.184, 3)])
    func smoothCut(size: Double, steps: Int) throws {
        for detail in [ModelerDetail.standard, .exact] {
            var (s, top, ups) = try Self.box(.init(.bevel, size: size, segments: steps))
            let mark = Self.corner(s, ups[0])
            s.pickExactly([])
            var body = s.body
            try body.makeSharp([top[1]])
            let line = try #require(body.softened(detail: detail).pieces.first { $0.part == .end(edge: top[0], vertex: mark) })
            // Seen from above it runs round the upright: never far off its circle.
            let centre = Vec3(Self.w - Self.up, 0, Self.d - Self.up)
            var worst = 0.0
            for (a, b) in zip(line.points, line.points.dropFirst()) {
                let m = (a + b) * 0.5
                worst = max(worst, abs(hypot(m.x - centre.x, m.z - centre.z) - Self.up))
            }
            // As near as the upright's own curve is drawn, twice over.
            let own = Self.up * (1 - cos(.pi / 4 / Double(detail.segments(radius: Self.up, sweep: .pi / 2))))
            #expect(worst < own * 2, "\(worst) off its circle, the upright itself \(own), \(line.points.count) points")
            #expect(ModelerRunOutTests.wrong(body) == [])
        }
    }
}
