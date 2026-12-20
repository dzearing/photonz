import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// A long move keyed at many moments keeps going through them (task
/// `keyed-motion-through-several-keys-flows-at-an-ev`). The user on a car
/// turning on 45 keys: "we move to a new place and then slow and then move to
/// a new place and then slow ... it should be smooth with no lag."
@Suite("A move glides through its keys")
struct GlideThroughKeysTests {

    /// A video of 12 seconds with one box on it.
    static func video() -> (document: PhotonzDocument, id: UUID) {
        var (document, id) = AgentKeysTests.picture()
        document.durationMS = 12_000
        return (document, id)
    }

    /// Twenty keys half a second apart, a turn of 12 degrees between each.
    static func turn(_ id: UUID, curve: String?) -> String {
        let said = curve.map { #", "curve": "\#($0)""# } ?? ""
        let keys = (0..<20).map { #"{"seconds": \#(Double($0) * 0.5), "value": \#($0 * 12)\#(said)}"# }
        return #"{"layer": "\#(id)", "property": "rotationY", "replace": true, "keys": [\#(keys.joined(separator: ", "))]}"#
    }

    static func keyed(curve: String?) throws -> LayerMotion {
        var (document, id) = video()
        guard case .setKeys(_, let call) = try AgentKeysTests.request("set_keys", turn(id, curve: curve)).get() else {
            Issue.record("not set_keys"); throw CancellationError()
        }
        _ = try document.agentSetKeys(call).get()
        return try #require(document.layer(id: id)?.keyedMotion(.rotationY))
    }

    static func number(_ motion: LayerMotion, _ ms: Int) -> Double {
        if case let .number(n) = motion.value(atMS: ms, cycleMS: 12_000) { return n }
        return .nan
    }

    /// How far it moves from each frame to the next at 30 a second.
    static func steps(from: Int, to: Int, _ value: (Int) -> Double) -> [Double] {
        let moments = (0...).lazy.map { from + Int((Double($0) * 1000 / 30).rounded()) }.prefix { $0 <= to }
        return zip(moments, moments.dropFirst()).map { abs(value($1) - value($0)) / Double($1 - $0) * 1000 / 30 }
    }

    /// The most the motion drops from one frame to the next, as a share.
    static func worstDrop(_ steps: [Double]) -> Double {
        zip(steps, steps.dropFirst()).map { $0 > 1e-9 ? ($0 - $1) / $0 : 0 }.max() ?? 0
    }

    // MARK: The twenty key turn

    @Test("Eased at every key, a long turn all but stops at each one: the stutter, reproduced")
    func easedKeysPulse() throws {
        for curve in ["Ease in out sine", "Ease in out", nil] {
            let motion = try Self.keyed(curve: curve)
            let steps = Self.steps(from: 500, to: 9000) { Self.number(motion, $0) }
            let dip = (steps.min() ?? 0) / (steps.max() ?? 1)
            #expect(dip < 0.2, "\(curve ?? "none said"): slowest frame \(dip) of the fastest")
            #expect(Self.worstDrop(steps) > 0.3)
            print(String(format: "[glide] %@: slowest %.3f of the fastest, worst drop between two frames %.1f%%", "20 keys, " + (curve ?? "no curve said"), (steps.min() ?? 0) / (steps.max() ?? 1), Self.worstDrop(steps) * 100))
        }
    }

    @Test("On Auto Bezier the same turn never drops a tenth from one frame to the next")
    func autoBezierIsEven() throws {
        let motion = try Self.keyed(curve: "Auto Bezier")
        let steps = Self.steps(from: 500, to: 9000) { Self.number(motion, $0) }
        #expect(Self.worstDrop(steps) <= 0.1, "worst drop \(Self.worstDrop(steps))")
        print(String(format: "[glide] %@: slowest %.3f of the fastest, worst drop between two frames %.1f%%", "20 keys, Auto Bezier", (steps.min() ?? 0) / (steps.max() ?? 1), Self.worstDrop(steps) * 100))
        // Between the second key and the last but one it is one even speed.
        #expect((steps.min() ?? 0) / (steps.max() ?? 1) > 0.95)
        // Every key is still met, and the ends still settle.
        for key in 0..<20 { #expect(abs(Self.number(motion, key * 500) - Double(key * 12)) < 1e-9) }
        #expect(Self.number(motion, 33) < 0.2)
    }

    @Test("A turn whose speed rises and falls as it goes is as smooth, with keys unevenly apart")
    func unevenTurn() throws {
        var (document, id) = Self.video()
        // Slow, then quick, then slow: the car's own turn, keyed 0.3 to 0.8 s apart.
        let seconds = [0.0, 0.5, 0.8, 1.4, 2.2, 2.7, 3.0, 3.8, 4.4, 5.0, 5.3, 6.0, 6.8, 7.4, 8.0]
        let at = { (t: Double) in 20 * t - 60 / .pi * sin(2 * .pi * t / 8) / 2 }
        _ = try document.agentSetKeys(AgentSetKeys(
            layer: id.uuidString, property: .rotationY,
            keys: seconds.map { AgentKey(atMS: Int($0 * 1000), value: .number(at($0)), curve: .autoBezier) })).get()
        let motion = try #require(document.layer(id: id)?.keyedMotion(.rotationY))
        let steps = Self.steps(from: 500, to: 7400) { Self.number(motion, $0) }
        #expect(Self.worstDrop(steps) <= 0.1, "worst drop \(Self.worstDrop(steps))")
        print(String(format: "[glide] %@: slowest %.3f of the fastest, worst drop between two frames %.1f%%", "uneven keys, Auto Bezier", (steps.min() ?? 0) / (steps.max() ?? 1), Self.worstDrop(steps) * 100))
    }

    // MARK: Every other keyed path

    @Test("A part turns through many keys as evenly, and so does a part that moves and recolours")
    func parts() throws {
        var house = ModelerPartKeysTests.house()
        house.modeled.settingPartKeys(house.door, .turn, (0..<20).map { ($0 * 500, Double($0 * 12), .autoBezier) })
        let motion = try #require(house.modeled.partMotion(house.door, .turn))
        let steps = Self.steps(from: 500, to: 9000) { Self.number(motion, $0) }
        #expect(Self.worstDrop(steps) <= 0.1)
        let id = UUID().uuidString
        for property in ["turn", "size"] {
            let call = try AgentKeysTests.request("key_part", """
                {"layer": "\(id)", "part": "Door", "property": "\(property)", "keys": [
                  {"seconds": 0, "value": 10, "curve": "Auto Bezier"}, {"seconds": 1, "value": 45}]}
                """).get()
            guard case .keyPart(_, let part) = call else { Issue.record("not key_part"); return }
            #expect(part.keys.map(\.curve) == [.autoBezier, nil])
        }
        guard case .keyShape(_, let shape) = try AgentKeysTests.request("key_shape", """
            {"layer": "\(id)", "face": 3, "property": "pushPull", "keys": [
              {"seconds": 0, "value": 0, "curve": "Auto Bezier"}, {"seconds": 1, "value": 2}]}
            """).get() else { Issue.record("not key_shape"); return }
        #expect(shape.keys.first?.curve == .autoBezier)
    }

    @Test("A place and a colour glide through their keys too")
    func placesAndColours() throws {
        var (document, id) = Self.video()
        _ = try document.agentSetKeys(AgentKeysTests.keys(id, .position, (0..<8).map {
            ($0 * 500, .point(CGPoint(x: $0 * 40, y: $0 * 10)), .autoBezier)
        })).get()
        _ = try document.agentSetKeys(AgentKeysTests.keys(id, .color, (0..<6).map {
            ($0 * 500, .color(MotionValue.hex(RGBA(r: Double($0) * 0.2, g: 0, b: 0, a: 1))), .autoBezier)
        })).get()
        let place = try #require(document.layer(id: id)?.keyedMotion(.position))
        let moved = Self.steps(from: 500, to: 3000) {
            if case let .point(p) = place.value(atMS: $0, cycleMS: 12_000) { return Double(p.x) }
            return .nan
        }
        #expect(Self.worstDrop(moved) <= 0.1)
        let ink = try #require(document.layer(id: id)?.keyedMotion(.color))
        func red(_ ms: Int) -> Double {
            if case let .color(hex) = ink.value(atMS: ms, cycleMS: 12_000), let c = RGBA(hex: hex) { return c.r }
            return .nan
        }
        // Through the key at one second: as quick after as before, not at rest.
        let before = red(1000) - red(900), after = red(1100) - red(1000)
        #expect(abs(before - after) < 0.01 && before > 0.03)
    }

    // MARK: Beside other curves

    @Test("The speed either side of a key it glides through is the same, whatever the next run is on")
    func speedsMeet() throws {
        func speeds(_ curves: [EasingCurve?], at ms: Int) throws -> (before: Double, after: Double) {
            var (document, id) = Self.video()
            let values: [Double] = [0, 30, 80, 100]
            _ = try document.agentSetKeys(AgentKeysTests.keys(id, .rotationY, values.enumerated().map {
                ($0.offset * 1000, .number($0.element), $0.offset < curves.count ? curves[$0.offset] : nil)
            })).get()
            let motion = try #require(document.layer(id: id)?.keyedMotion(.rotationY))
            return ((Self.number(motion, ms) - Self.number(motion, ms - 2)) / 2, (Self.number(motion, ms + 2) - Self.number(motion, ms)) / 2)
        }
        for next: EasingCurve? in [.autoBezier, .linear, .easeIn, .easeInOut, .easeInOutSine, .steps(1), nil] {
            let met = try speeds([.autoBezier, .autoBezier, next], at: 2000)
            // A held key's own value stands; the move settles into it.
            #expect(abs(met.before - met.after) < 0.003, "\(next.map(\.title) ?? "none said"): \(met)")
        }
        // Coming off a steady run, it carries that run's speed on.
        let off = try speeds([.linear, .autoBezier, .autoBezier], at: 1000)
        #expect(abs(off.before - off.after) < 0.003 && off.after > 0.02, "\(off)")
        // The run after one that says nothing is eased, as set_keys says.
        let quiet = try speeds([.autoBezier], at: 2000)
        #expect(abs(quiet.after) < 0.003)
    }

    @Test("An Auto Bezier run keeps the runs beside it on the curves they had")
    func neighboursKeep() throws {
        var (document, id) = Self.video()
        _ = try document.agentSetKeys(AgentKeysTests.keys(id, .scale, [
            (0, .number(100), .easeOutElastic), (1000, .number(120), .autoBezier), (2000, .number(140), .steps(1)), (3000, .number(90), nil),
        ])).get()
        let motion = try #require(document.layer(id: id)?.keyedMotion(.scale))
        #expect((0..<3).map { motion.stretchCurve($0) } == [.easeOutElastic, .autoBezier, .steps(1)])
        #expect(Self.number(motion, 2900) == 140, "held until the next key")
        // Keying one moment again leaves the rest as they were.
        _ = try document.agentSetKeys(AgentKeysTests.keys(id, .scale, [(1000, .number(125), nil)])).get()
        let again = try #require(document.layer(id: id)?.keyedMotion(.scale))
        #expect((0..<3).map { again.stretchCurve($0) } == [.easeOutElastic, .autoBezier, .steps(1)])
    }

    @Test("Choosing a plain curve for a run takes it off Auto Bezier")
    func takenOff() throws {
        let motion = try Self.keyed(curve: "Auto Bezier")
        for curve: EasingCurve in [.linear, .easeIn, .easeOut, .easeInOut, .easeOutBack, .custom(x1: 0.3, y1: 0.1, x2: 0.6, y2: 0.9)] {
            let made = motion.curvingStretch(4, curve)
            #expect(made.stretchCurve(4) == curve)
            #expect(made.stretchCurve(3) == .autoBezier && made.stretchCurve(5) != nil)
        }
    }

    // MARK: Words

    @Test("set_keys, key_part and key_shape list Auto Bezier, take it in either spelling, and refuse a curve that is none by naming the real ones")
    func words() throws {
        for name in ["set_keys", "key_part", "key_shape"] {
            let tool = try #require(AgentTools.all.first { $0.name == name })
            #expect(tool.inputSchema.encodedString().contains("Auto Bezier"), "\(name)")
        }
        let id = UUID().uuidString
        func call(_ tool: String, _ curve: String) throws -> Result<AgentRequest, AgentToolError> {
            let rest = tool == "set_keys" ? #""property": "rotationY""#
                : tool == "key_part" ? #""part": "Door", "property": "turn""# : #""face": 3, "property": "pushPull""#
            return try AgentKeysTests.request(tool, """
                {"layer": "\(id)", \(rest), "keys": [{"seconds": 0, "value": 1, "curve": "\(curve)"}, {"seconds": 1, "value": 2}]}
                """)
        }
        for tool in ["set_keys", "key_part", "key_shape"] {
            for word in ["Auto Bezier", "auto bezier", "autoBezier"] { _ = try call(tool, word).get() }
            guard case .failure(let refused) = try call(tool, "Auto") else { Issue.record("\(tool) took Auto"); continue }
            for word in ["Auto Bezier", "Linear", "Ease in out", "Hold"] { #expect(refused.message.contains(word), "\(refused.message)") }
        }
        // A fade or a title's entrance has no key to pass through.
        #expect(AgentKeyCurve.curve(named: "Auto Bezier") == nil)
    }

    @Test("read_document says Auto Bezier, and handing it back plays the same move")
    func readsBack() throws {
        let motion = try Self.keyed(curve: "Auto Bezier")
        #expect((0..<19).allSatisfy { motion.stretchCurve($0) == .autoBezier })
        #expect(AgentKeyCurve.word(.autoBezier) == "Auto Bezier")
        #expect(AgentKeyCurve.keyCurve(named: AgentKeyCurve.word(.autoBezier)) == .autoBezier)
    }

    @Test("The key menu's row says what it does, under Premiere's name")
    func menuName() {
        #expect(KeyEase.autoBezier.menuTitle == "Auto Bezier (Glide Through)")
        #expect(KeyEase.autoBezier.menuTitle.count <= 30)
        #expect(KeyEase.allCases.filter { $0 != .autoBezier }.allSatisfy { $0.menuTitle == $0.title })
    }

    // MARK: What is drawn of it

    @Test("The graph draws the run it plays, and a point added on it keeps the shape")
    func graph() throws {
        var (document, id) = Self.video()
        _ = try document.agentSetKeys(AgentKeysTests.keys(id, .rotationY, [
            (0, .number(0), .autoBezier), (1000, .number(20), .autoBezier), (2000, .number(90), .autoBezier), (3000, .number(100), nil),
        ])).get()
        let motion = try #require(document.layer(id: id)?.keyedMotion(.rotationY))
        let drawn = try #require(document.keyGraph(layerID: id, motionID: motion.id))
        for point in drawn.stretches.flatMap({ $0 }) {
            #expect(abs(Double(point.y) - Self.number(motion, Int(point.x.rounded()))) < 0.2, "at \(point.x)")
        }
        _ = document.addKeyOnCurve(layerID: id, motionID: motion.id, atDocumentMS: 1500)
        let split = try #require(document.layer(id: id)?.keyedMotion(.rotationY))
        #expect((0..<4).allSatisfy { split.stretchCurve($0) == .autoBezier })
    }
}
