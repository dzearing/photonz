import Foundation
@testable import PhotonzCore
import Testing

/// Where along the path a blend makes its change is a curve: one of the four
/// named eases, or one a person draws (the two handles of a
/// `cubic-bezier(x1, y1, x2, y2)`, the same curve editor keys use). The task:
/// "a blend curve (even, ease in, ease out, or a custom curve) decides where
/// along the path the change happens".
@Suite("Follow Path blends: a drawn blend curve")
struct ModelerBlendCurveTests {

    /// How far the shape a quarter and three quarters of the way along lies
    /// from the start shape, summed over its points.
    static func distances(_ blend: ModelerBlend) throws -> (quarter: Double, threeQuarters: Double) {
        let match = try ModelerBlendMatch(start: ModelerBlendTests.square(0.1), blend: blend, detail: .standard)
        func d(_ t: Double) -> Double {
            zip(match.shape(at: t), match.rows[0]).reduce(0) { $0 + hypot($1.0.x - $1.1.x, $1.0.y - $1.1.y) }
        }
        return (d(0.25), d(0.75))
    }

    static func blend(ease: ModelerBlendEase = .even, curve: EasingCurve? = nil) -> ModelerBlend {
        ModelerBlend(sections: [ModelerBlendSection(profile: ModelerBlendTests.circle(0.15), at: 1)], ease: ease, curve: curve)
    }

    @Test("A drawn curve decides where the change happens and wins over the named ease; a straight drawn curve is the even blend")
    func drawnCurve() throws {
        let even = try Self.distances(Self.blend())
        // Hardly any change for the first three quarters, then all of it.
        let late = try Self.distances(Self.blend(ease: .easeOut, curve: .custom(x1: 0.9, y1: 0, x2: 1, y2: 0.1)))
        #expect(late.quarter < even.quarter * 0.1)
        #expect(late.threeQuarters < even.threeQuarters * 0.5)
        // Most of the change in the first quarter.
        let early = try Self.distances(Self.blend(curve: .custom(x1: 0, y1: 0.9, x2: 0.1, y2: 1)))
        #expect(early.quarter > even.quarter * 2.5)
        // cubic-bezier(1/3, 1/3, 2/3, 2/3) is a straight line: the even blend.
        let straight = try Self.distances(Self.blend(curve: .custom(x1: 1.0 / 3, y1: 1.0 / 3, x2: 2.0 / 3, y2: 2.0 / 3)))
        #expect(abs(straight.quarter - even.quarter) < 1e-6 * max(1, even.quarter))
        // Every one is a sound solid.
        for curve in [EasingCurve.custom(x1: 0.9, y1: 0, x2: 1, y2: 0.1), .custom(x1: 0, y1: 0.9, x2: 0.1, y2: 1), .easeInOutSine] {
            let sweep = ModelerSweep(profile: ModelerBlendTests.square(0.1), path: ModelerBlendTests.sBend, blend: Self.blend(curve: curve))
            try ModelerBlendTests.expectSound(sweep, "\(curve.title)")
        }
    }

    @Test("A blend saved before drawn curves reads back as it was, and a drawn curve is kept through saving")
    func saved() throws {
        let plain = ModelerSweep(profile: ModelerBlendTests.square(0.1), path: ModelerBlendTests.straight, blend: Self.blend(ease: .easeIn))
        var json = String(decoding: try JSONEncoder().encode(plain), as: UTF8.self)
        json = json.replacingOccurrences(of: ",\"curve\":null", with: "").replacingOccurrences(of: "\"curve\":null,", with: "")
        #expect(!json.contains("curve"))
        let back = try JSONDecoder().decode(ModelerSweep.self, from: Data(json.utf8))
        #expect(back == plain && back.blend?.curve == nil)
        let drawn = ModelerSweep(profile: ModelerBlendTests.square(0.1), path: ModelerBlendTests.straight,
                                 blend: Self.blend(curve: .custom(x1: 0.7, y1: 0, x2: 0.3, y2: 1)))
        #expect(try JSONDecoder().decode(ModelerSweep.self, from: JSONEncoder().encode(drawn)) == drawn)
    }

    @Test("An agent gives a drawn curve as ease: [x1, y1, x2, y2], to followPath or blend; a named ease clears it; the answer reads it back")
    func agentCurve() throws {
        let call = try AgentModelerTests.call(#"{"steps": [{"followPath": {"profile": 1, "path": 2, "ease": [0.8, 0, 1, 0.2]}}]}"#)
        guard case .followFace(_, _, _, _, _, _, let curve)? = call.steps.last else {
            Issue.record("not a followPath step")
            return
        }
        #expect(curve == .custom(x1: 0.8, y1: 0, x2: 1, y2: 0.2))

        var body = ModelerBody()
        let steps = try AgentModelerTests.call(ModelerBlendStepTests.squareCirclePath).steps
        let firsts = try body.run(Array(steps.prefix(3)))
        let made = try body.run([.followFace(.id(firsts[0]), along: .path(firsts[2]), hold: .follow, capped: true, into: .found,
                                             ease: .even, curve: .custom(x1: 0.8, y1: 0, x2: 1, y2: 0.2))])
        let id = try #require(made.first)
        #expect(body.sweeps?[id]?.blend?.curve == .custom(x1: 0.8, y1: 0, x2: 1, y2: 0.2))
        #expect(ModelerRead(body).sweeps?.first?.ease == "cubic-bezier(0.8, 0, 1, 0.2)")

        let named = try AgentModelerTests.call(#"{"steps": [{"blend": \#(id), "ease": "easeIn"}]}"#)
        #expect(named.steps == [.blendSweep(id, ease: .easeIn, turns: nil)])
        try body.run(named.steps)
        #expect(body.sweeps?[id]?.blend?.curve == nil && body.sweeps?[id]?.blend?.ease == .easeIn)
        #expect(ModelerRead(body).sweeps?.first?.ease == "easeIn")

        let drawn = try AgentModelerTests.call(#"{"steps": [{"blend": \#(id), "ease": [0, 0.9, 0.1, 1]}]}"#)
        #expect(drawn.steps == [.blendSweep(id, ease: nil, turns: nil, curve: .custom(x1: 0, y1: 0.9, x2: 0.1, y2: 1))])
        try body.run(drawn.steps)
        #expect(body.sweeps?[id]?.blend?.curve == .custom(x1: 0, y1: 0.9, x2: 0.1, y2: 1))

        // Not four numbers, or a handle off the 0 to 1 run along the path: refused with a sentence.
        #expect(throws: (any Error).self) { try AgentModelerTests.call(#"{"steps": [{"blend": 1, "ease": [0.1, 0.2]}]}"#) }
        #expect(throws: (any Error).self) { try AgentModelerTests.call(#"{"steps": [{"blend": 1, "ease": [1.5, 0, 0.5, 1]}]}"#) }
    }
}
