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

    @Test("The corner of a box rounded all over is no edge of its own, and one edge there goes sharp by itself")
    func ball() throws {
        var body = try ModelerSoftenTests.box(1, 1, 1)
        try body.soften(body.softenableEdges(), .init(.round, size: 0.2))
        var s = Seen.session(body, .face)
        let v = try #require(body.vertices.keys.min())
        s.take(s.picker.surface(.corner(vertex: v)), .replace)
        #expect(s.picks.count == 3 && s.sharpRefusal == "Pick an edge beside it too")
        let edge = try #require(body.edges.keys.min())
        s.pickExactly([.edge(edge)])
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

    @Test("The upright itself goes sharp alone: the loop turns a plain corner there")
    func upright() throws {
        var (s, top, ups) = try Self.box(.init(.round, size: 0.184))
        s.pickExactly([.edge(ups[0])])
        try Self.sharpen(&s)
        #expect(top.allSatisfy { s.body.softening(of: $0) != nil } && s.body.softening(of: ups[0]) == nil)
    }

    @Test("The right-click's Make Sharp asks for the same, and Delete on a round too")
    func otherWays() throws {
        var (s, top, ups) = try Self.box(.init(.round, size: 0.184))
        #expect(s.sharpening(of: top[1]).refusal == "Pick the corner pieces too")
        #expect(s.sharpening(of: ups[0]).edges == [ups[0]] && s.sharpening(of: ups[0]).refusal == nil)
        Self.click(&s, .right, 0.184)
        #expect(s.deletePick() == nil && s.deleteRefusal == "Pick the corner pieces too")
        Self.click(&s, .round, 0.184, .add)
        Self.click(&s, .bevel, 0.184, .add)
        #expect(s.deletePick() == [.delete([.edge(top[1])])], "the rounds past the corner pieces stay")
        #expect([s.deleteRefusal, "Pick an edge beside it too", "Pick the corner pieces too"].allSatisfy { $0.count <= 30 })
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
                guard let steps = s.softenSteps(nil) else {
                    #expect((s.sharpRefusal?.count ?? 99) <= 30, "\(start), \(tool), \(piece)")
                    continue
                }
                // Half of an edge cut in two is refused by the model itself.
                var now = s.body
                do { try now.run(steps) } catch { continue }
                s.replaceBody(now)
                done += 1
                let left = Set(s.picker.soft?.surfacesSeen ?? [])
                for other in pieces where other != piece && !left.contains(other) {
                    // A plain corner is where three rounds meet, not a piece
                    // that runs on round one; and it goes when what it ran
                    // round does.
                    guard case .corner(let v) = other else { Issue.record("\(start), \(tool): \(piece) sharp took \(other)"); continue }
                    let runs = soft.turns[v] ?? []
                    #expect(runs.count < 2 || piece.edge.map(runs.contains) == false, "\(start), \(tool): \(piece) sharp took \(other)")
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
