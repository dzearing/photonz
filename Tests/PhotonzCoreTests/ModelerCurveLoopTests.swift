import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// Double clicking a curve a round draws picks a loop that runs through it,
/// also where the curve lies between two rounded surfaces and no flat face is
/// outlined by it (found by a second pair of eyes on 2026-12-26: the lower
/// curve of a rounded corner picked only itself).
@Suite("Modeler loops through every curve a round draws")
struct ModelerCurveLoopTests {

    /// The reported box, 1.75 x 3.5 x 1.5 m high, one upright rounded 0.386
    /// and the loop round its top rounded or bevelled.
    static func reported(_ upright: ModelerSoftening = .init(.round, size: 0.386), _ loop: ModelerSoftening? = .init(.round, size: 0.1),
                         edges count: Int = 4) throws -> (body: ModelerBody, upright: Int) {
        let (w, h, d) = (1.75, 1.5, 3.5)
        var body = try ModelerSoftenTests.box(w, h, d)
        let up = try #require(ModelerSoftenTests.edge(body, Vec3(w, 0, d), Vec3(w, h, d)))
        try body.soften([up], upright)
        // The two edges beside the upright first.
        let ring = [Vec3(0, h, d), Vec3(w, h, d), Vec3(w, h, 0), Vec3(0, h, 0)]
        let top = try (0..<count).map { try #require(ModelerSoftenTests.edge(body, ring[$0], ring[($0 + 1) % 4])) }
        if let loop { try body.soften(top, loop) }
        return (body, up)
    }

    /// The lines run end to end into one closed ring: every end is met by one
    /// other line's end, or lies on a line that runs on past it.
    static func rings(_ parts: [ModelerSoftPart], _ picker: ModelerPicker) -> Bool {
        let all = parts.compactMap { picker.lineIndex[$0] }.map { picker.seenLines[$0].points }
        guard all.count == parts.count, Set(parts).count == parts.count else { return false }
        // Closing a loop on a cut edge can leave an edge of no length there.
        let runs = all.filter { run in run.contains { ($0 - run[0]).length > ModelerPicker.samePoint } }
        guard runs.count > 1 else { return false }
        return runs.indices.allSatisfy { i in
            [runs[i][0], runs[i][runs[i].count - 1]].allSatisfy { p in
                runs.indices.count { j in
                    j != i && zip(runs[j], runs[j].dropFirst()).contains { ModelerBody.distance(from: p, toSegment: $0, $1) < ModelerPicker.samePoint }
                } == 1
            }
        }
    }

    @Test("Double click the lower curve: the loop round the band's outer edge, through the curve", arguments: [nil, ModelerPickKind.edge])
    func lowerCurve(mode: ModelerPickKind?) throws {
        let (body, upright) = try Self.reported()
        let middle = Vec3(1.75 - 0.386, 1.4, 3.5 - 0.386)
        for turn in [Double.pi / 4, 0.3, 1.25] {
            let at = middle + Vec3(cos(turn), 0, sin(turn)) * 0.386
            var s = ModelerSeenPickingTests.session(body, mode)
            s.pickLoop(ModelerSeenPickingTests.ray(at + Vec3(2, 1.5, 2), at))
            #expect(s.pickedParts[.edge(upright)]?.contains(where: \.isEnd) == true)
            let runs = s.pickMarks().edges
            #expect(runs.count == 5)
            #expect(ModelerSeenPickingTests.closes(runs))
            #expect(runs.joined().allSatisfy { abs($0.y - 1.4) < 1e-6 }, "all at the band's lower edge")
            let want = 2 * (1.75 + 3.5) - 2 * 0.386 + Double.pi / 2 * 0.386
            #expect(abs(try ModelerSeenPickingTests.several(s).length - want) < 0.002)
        }
    }

    @Test("Every curve drawn on a softened box is in a closed loop of its own double click")
    func everyCurve() throws {
        var bodies: [(String, ModelerBody)] = []
        let shapes: [ModelerSoftening] = [.init(.round, size: 0.386), .init(.bevel, size: 0.386), .init(.round, size: 0.1), .init(.round, size: 0.6)]
        for up in shapes {
            for loop in shapes {
                for n in 1...4 { bodies.append(("upright \(up.word) \(up.size), \(n) of the top \(loop.word) \(loop.size)", try Self.reported(up, loop, edges: n).body)) }
            }
        }
        for (n, r) in [(12, 0.15), (12, 0.3)] {
            for shape in [ModelerSoftening.Shape.round, .bevel] {
                var body = try ModelerSoftenTests.box()
                try body.soften(Array(body.edges.keys.sorted().prefix(n)), .init(shape, size: r))
                bodies.append(("all \(shape) \(r)", body))
            }
        }
        for (said, body) in bodies {
            let missed = Combo.unpicked(ModelerPicker(body))
            #expect(missed.isEmpty, "\(said): \(missed)")
        }
    }
}
