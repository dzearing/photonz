import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// What is drawn over the model, and the mesh the scene draws it with. Where
/// it lands on the screen is `ModelerMarkLayerTests`' (PhotonzRender).
@Suite("Modelling view: marks over the model")
struct ModelerMarkTests {
    static func colour(_ ink: ModelerMark.Ink, _ opacity: Double) -> SIMD4<Float> {
        SIMD4(Float(ModelerMark.Ink.allCases.firstIndex(of: ink) ?? 0), 0, 0, Float(opacity))
    }

    static func mesh(_ marks: [ModelerMark], scale: Double = 2) -> ModelerMarkMesh { ModelerMarkMesh(marks, scale: scale, colour: colour) }

    static func sound(_ m: ModelerMarkMesh) -> Bool {
        let n = m.places.count
        return m.before.count == n && m.after.count == n && m.colours.count == n && m.corners.count == n && m.facts.count == n
            && m.indices.count % 3 == 0 && m.indices.allSatisfy { Int($0) < n }
    }

    @Test("A picked edge is a line in the accent, a white dot at each end")
    func pickedEdge() throws {
        let body = try ModelerSoftenTests.box()
        var session = ModelerSession(body: body)
        let edge = try #require(ModelerSoftenTests.edge(body, Vec3(0, 1, 1), Vec3(1, 1, 1)))
        session.pickExactly([.edge(edge)])
        let marks = session.marks(in: ModelerMarkView(hidden: { _ in false }))
        #expect(marks.count == 3)
        guard case .line(let run, .accent, 1, 3, true) = marks[0] else { return #expect(Bool(false), "\(marks[0])") }
        let ends = [run.first, run.last].compactMap { $0 }
        #expect(ends.contains { ($0 - Vec3(0, 1, 1)).length < 1e-9 } && ends.contains { ($0 - Vec3(1, 1, 1)).length < 1e-9 })
        for (mark, end) in zip(marks[1...], ends) {
            #expect(mark == .dot(end, radius: 3.5, fill: .white, opacity: 1, rim: .init(.accent, width: 1.6)))
        }
        // Behind a face it is all faint.
        let behind = session.marks(in: ModelerMarkView(hidden: { _ in true }))
        #expect(behind.count == 3)
        guard case .line(_, .accent, 0.3, 3, false) = behind[0] else { return #expect(Bool(false), "\(behind[0])") }
        guard case .dot(_, 3.5, .white, 0.3, let rim) = behind[1] else { return #expect(Bool(false), "\(behind[1])") }
        #expect(rim?.opacity == 0.3)
    }

    @Test("A run half behind a face is cut where it goes behind")
    func pieces() {
        let cut = ModelerMark.pieces([Vec3(0, 0, 0), Vec3(1, 0, 0)]) { $0.x > 0.5 }
        #expect(cut.count == 2)
        #expect(cut.map(\.1) == [false, true])
        #expect(cut[0].0.last == cut[1].0.first)
        #expect(abs((cut[0].0.last?.x ?? 0) - 0.5) < 1e-9)
    }

    @Test("A curve of many segments asks no more than a straight run")
    func curve() {
        let arc = (0...48).map { Vec3(cos(Double($0) / 48), sin(Double($0) / 48), 0) }
        var asked = 0
        let cut = ModelerMark.pieces(arc) { p in
            asked += 1
            return p.y > 0.4
        }
        #expect(asked == 48)
        #expect(cut.map(\.1) == [false, true])
        #expect(cut.flatMap(\.0).count == 50)
    }

    @Test("Select's box is under what it picks")
    func box() throws {
        let body = try ModelerSoftenTests.box()
        var session = ModelerSession(body: body)
        session.pickExactly(body.edges.keys.sorted().prefix(1).map { .edge($0) })
        let marks = session.marks(in: ModelerMarkView(box: (CGPoint(x: 90, y: 10), CGPoint(x: 10, y: 60)), hidden: { _ in false }))
        #expect(marks.first == .box(from: CGPoint(x: 90, y: 10), to: CGPoint(x: 10, y: 60), crossing: true))
        #expect(marks.count == 4)
    }

    @Test("A line's mesh knows its ends, and a closed one has none")
    func lines() {
        let open = Self.mesh([.line([.zero, Vec3(1, 0, 0), Vec3(1, 0, 0), Vec3(1, 1, 0)], .accent, opacity: 1, width: 3, round: true)])
        #expect(Self.sound(open))
        // Two corners at each of three points: the doubled one is one.
        #expect(open.places.count == 6 && open.indices.count == 12)
        #expect(open.facts.allSatisfy { $0.x == 3 })
        let codes = open.facts.map { Int($0.y) }
        #expect(codes[0] & ModelerMarkMesh.Code.start != 0 && codes[4] & ModelerMarkMesh.Code.end != 0)
        let shut = Self.mesh([.line([.zero, Vec3(1, 0, 0), Vec3(1, 1, 0), .zero], .accent, opacity: 1, width: 3, round: true)])
        #expect(Self.sound(shut))
        #expect(shut.places.count == 6 && shut.indices.count == 18)
        #expect(shut.facts.allSatisfy { Int($0.y) == ModelerMarkMesh.Code.line })
        #expect(Self.mesh([.line([.zero, .zero], .accent, opacity: 1, width: 3, round: true)]).isEmpty)
    }

    @Test("Marks are drawn in the order given, a dot's rim over its fill")
    func order() {
        let m = Self.mesh([.area([.zero, Vec3(1, 0, 0), Vec3(1, 1, 0)], .band, opacity: 0.5),
                           .dot(.zero, radius: 4, fill: .white, opacity: 1, rim: .init(.pink, width: 2))])
        #expect(Self.sound(m))
        #expect(m.colours.map(\.x) == [5, 5, 5, 1, 1, 1, 1, 3, 3, 3, 3])
        // Pixels: the rim from 3 to 5 points of radius.
        #expect(m.facts[7].x == 10 && m.before[7].x == 6)
    }

    @Test("Select's box is dashed only right to left")
    func dashes() {
        func count(_ crossing: Bool) -> Int {
            Self.mesh([.box(from: .zero, to: CGPoint(x: 100, y: 60), crossing: crossing)]).places.count
        }
        #expect(count(false) == 4 + 8 + 8)
        #expect(count(true) > 100)
        let m = Self.mesh([.box(from: .zero, to: CGPoint(x: 100, y: 60), crossing: true)])
        #expect(Self.sound(m))
        #expect(m.facts.allSatisfy { Int($0.y) & ModelerMarkMesh.Code.onView != 0 })
    }
}
