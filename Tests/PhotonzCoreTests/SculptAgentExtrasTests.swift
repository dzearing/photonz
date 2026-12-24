import Foundation
import Testing
@testable import PhotonzCore

/// What an agent says of textures, regions and Insert, and what it is told.
@Suite("model_solid: textures, regions, insert")
struct SculptAgentExtrasTests {

    private static func stroke(_ json: String) throws -> SculptStroke? {
        guard case .sculpt(.stroke(let s, _))? = try AgentModelerTests.call(#"{"steps": [\#(json)]}"#).steps.first else { return nil }
        return s
    }

    @Test("A texture is named by its layer or file and read once, whole up to its corners unless told to fade")
    func texture() throws {
        let one = #"{"stroke": "draw", "path": [[0,0,1]], "radius": 0.1, "texture": "bark.png", "textureSize": 0.25, "vary": 0.4}"#
        let s = try #require(try Self.stroke(one))
        #expect(s.shape.textureFrom == "bark.png" && s.shape.textureSize == 0.25 && s.shape.vary == 0.4 && s.falloff == .flat)
        let faded = try Self.stroke(#"{"stroke": "clay", "path": [[0,0,1]], "radius": 0.1, "texture": "bark.png", "falloff": "smooth"}"#)
        #expect(faded?.falloff == .smooth)
        var call = try AgentModelerTests.call(#"{"steps": [\#(one), \#(one)]}"#)
        var reads = 0
        let picture = try #require(SculptTexture(name: "bark", width: 2, height: 1, values: [0, 9]))
        call.readTextures { _ in
            reads += 1
            return picture
        }
        #expect(reads == 1)
        for case .sculpt(.stroke(let s, _)) in call.steps { #expect(s.shape.texture == picture && s.shape.textureFrom == nil) }
    }

    @Test("Refusals say what to do", arguments: [
        (#"{"stroke": "grab", "path": [[0,0,1],[0,1,1]], "radius": 0.1, "texture": "a.png"}"#, "takes no texture"),
        (#"{"stroke": "draw", "path": [[0,0,1]], "radius": 0.1, "texture": "a.png", "textureSize": 9}"#, "textureSize"),
        (#"{"regions": "hide"}"#, "needs region"), (#"{"regions": "vanish"}"#, "regions should be one of"),
        (#"{"stroke": "region", "path": [[0,0,1]], "radius": 0.1, "region": 0}"#, "1 to 255"),
    ])
    func refusals(_ json: String, _ words: String) throws {
        let said = try AgentModelerTests.refusal(#"{"steps": [\#(json)]}"#)
        #expect(said?.contains(words) == true, "\(json): \(said ?? "accepted")")
    }

    @Test("A stroke whose picture was never read is refused, not laid plain")
    func unread() throws {
        var s = SculptRegionsTests.stroke(.draw, [SculptRegionsTests.front])
        s.shape.textureFrom = "bark.png"
        #expect(throws: SculptError.self) { try SculptRegionsTests.ball.stroked(s, detail: 0.008) }
    }

    @Test("Insert says a part and its places; the skin nearest each says where and which way")
    func insert() throws {
        let call = try AgentModelerTests.call(#"{"layer": "a", "arrange": [{"do": "insert", "part": "Eye", "at": [[0.1,0,0.2],[0,0.1,0.2]], "width": 0.02, "turn": 30, "mirror": true}]}"#)
        guard case .insert(let name, let put)? = call.arrange.first else { Issue.record("no insert"); return }
        #expect(name == "Eye" && put.at.count == 2 && put.width == 0.02 && put.mirror && put.sink == 0.15)
        let spots = try #require(put.spots(own: 1) { (Vec3($0.x, $0.y, 0.19), Vec3(0, 0, 1)) })
        #expect(spots.count == 3 && spots[1].isMirrored && spots[0].at.z == 0.19, "the one on the middle has no other side")
        #expect(put.spots(own: 1) { _ in nil } == nil)
        #expect(try AgentModelerTests.refusal(#"{"layer": "a", "arrange": [{"do": "insert", "part": "Eye"}]}"#)?.contains("needs at") == true)
        #expect(try AgentModelerTests.refusal(#"{"layer": "a", "arrange": [{"do": "insert", "part": "Eye", "at": [[0,0,0]], "sink": 3}]}"#)?.contains("sink") == true)
    }

    @Test("One hidden region is seen again on its own")
    func show() throws {
        let m = try SculptRegionsTests.parted.parted(.hide(1)).parted(.hide(2))
        let back = try m.parted(.show(1))
        #expect(!back.isHidden(1) && back.isHidden(2) && back.regionShares.map(\.id) == [0, 1, 2])
        #expect(try back.parted(.show(2)).hidden == nil)
    }
}
