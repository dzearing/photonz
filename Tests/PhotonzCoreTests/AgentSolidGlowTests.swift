import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// add_solid's glow (`a-solid-can-glow-from-within-in-a-colour-frosted`): a
/// solid glowing from within in a colour, how strong and how far its light
/// reaches, and a colour cycle written as keys on the glow's colour, so a
/// person sees, picks and changes them on the timeline like any keys.
@Suite("Agent solids glow")
struct AgentSolidGlowTests {

    static func request(_ json: String) throws -> Result<AgentRequest, AgentToolError> {
        AgentTools.request(tool: "add_solid", arguments: try AgentJSON.parse(Data(json.utf8)))
    }

    static func call(_ json: String) throws -> AgentSolidCall? {
        guard case .addSolid(_, let call) = try request(json).get() else { return nil }
        return call
    }

    static func refusal(_ json: String) throws -> String? {
        guard case .failure(let error) = try request(json) else { return nil }
        return error.message
    }

    /// A video five seconds long with one pane on it for all of it.
    static func video() -> (document: PhotonzDocument, id: UUID) {
        var pane = Layer(name: "Pane", content: .image(ImageRef(pixelSize: CGSize(width: 4, height: 4))),
                         frame: CGRect(x: 100, y: 100, width: 300, height: 250))
        pane.time = LayerTime(inMS: 0, outMS: 5000)
        var document = PhotonzDocument(canvasSize: CGSize(width: 1280, height: 720), layers: [pane])
        document.durationMS = 5000
        return (document, pane.id)
    }

    @Test func addSolidReadsAGlow() throws {
        let schema = AgentTools.tool(named: "add_solid")?.inputSchema["properties"]
        for name in ["glow", "glowStrength", "glowReach", "glowCycle", "glowCycleSeconds"] {
            #expect(schema?[name] != nil, "add_solid takes \(name)")
        }
        let call = try #require(try Self.call(#"""
            {"kind": "box", "material": "frosted-glass", "glow": "ff8a3d", "glowStrength": 60, "glowReach": 20,
             "glowCycle": ["#FF8A3D", "#3DA9FF"], "glowCycleSeconds": 1.5}
            """#))
        let glow = try #require(call.glow)
        #expect(glow.colorHex == "#FF8A3D")
        #expect(glow.strength == 0.6)
        #expect(glow.reach == 20)
        #expect(glow.cycle == ["#FF8A3D", "#3DA9FF"])
        #expect(glow.cycleSeconds == 1.5)
        #expect(try Self.call(#"{"kind": "box", "glow": "none"}"#)?.glow?.off == true)
        #expect(try Self.call(#"{"kind": "box"}"#)?.glow == nil)
    }

    @Test func aGlowSaysWhatIsWrong() throws {
        #expect(try Self.refusal(#"{"kind": "box", "glow": "orange"}"#)?.contains("#RRGGBB") == true)
        #expect(try Self.refusal(##"{"kind": "box", "glowCycle": ["#FF0000", "blue"]}"##)?.contains("#RRGGBB") == true)
        #expect(try Self.refusal(##"{"kind": "box", "glowCycle": ["#FF0000"]}"##)?.contains("two") == true)
        #expect(try Self.refusal(#"{"kind": "box", "glowCycleSeconds": 0}"#)?.contains("glowCycleSeconds") == true)
    }

    @Test func aGlowIsTheSolidsGlowEffect() throws {
        var (document, id) = Self.video()
        try document.agentGlow(AgentSolidGlow(colorHex: "#FF8A3D", strength: 0.6, reach: 20), on: id).get()
        let layer = try #require(document.layer(id: id))
        let glow = try #require(layer.style.glowEffects.first)
        #expect(glow.colorHex == "#FF8A3D")
        #expect(glow.opacity == 0.6)
        #expect(glow.size == 20)
        #expect(glow.kind == .inner, "a solid glows from within")
        #expect(layer.solidGlow?.colorHex == "#FF8A3D")
        // Again changes the same glow, never a second one.
        try document.agentGlow(AgentSolidGlow(strength: 1), on: id).get()
        #expect(document.layer(id: id)?.style.glowEffects.count == 1)
        #expect(document.layer(id: id)?.style.glowEffects.first?.colorHex == "#FF8A3D")
        #expect(document.layer(id: id)?.style.glowEffects.first?.opacity == 1)
        // None takes it off, and its keys with it.
        try document.agentGlow(AgentSolidGlow(off: true), on: id).get()
        #expect(document.layer(id: id)?.style.glowEffects.isEmpty == true)
        #expect(document.layer(id: id)?.solidGlow == nil)
    }

    @Test func aColourCycleIsKeysOnTheGlowsColourAcrossTheSolidsTime() throws {
        var (document, id) = Self.video()
        try document.agentGlow(AgentSolidGlow(cycle: ["#FF0000", "#00FF00", "#0000FF"], cycleSeconds: 1), on: id).get()
        let layer = try #require(document.layer(id: id))
        #expect(layer.style.glowEffects.first?.colorHex == "#FF0000", "a new glow starts at the cycle's first colour")
        let motion = try #require(layer.keyedMotion(.glowColor, effect: 0))
        let keys = motion.keyframes
        // A key a second, round the palette and back, from its start to its end.
        #expect(keys.count == 6)
        #expect(keys.first?.value == .color("#FF0000"))
        #expect(keys.map(\.value).prefix(4) == [.color("#FF0000"), .color("#00FF00"), .color("#0000FF"), .color("#FF0000")])
        // Played, the glow is each colour on its key and between them between.
        for (ms, hex) in [(0, "#FF0000"), (1000, "#00FF00"), (2000, "#0000FF")] {
            let shown = document.drawn(atTimeMS: ms).layer(id: id)?.solidGlow?.colorHex
            #expect(shown?.uppercased() == hex, "at \(ms) ms the glow is \(hex), not \(shown ?? "none")")
        }
        let between = document.drawn(atTimeMS: 500).layer(id: id)?.solidGlow?.colorHex
        #expect(between != "#FF0000" && between != "#00FF00", "half way it is on its way: \(between ?? "none")")
    }
}
