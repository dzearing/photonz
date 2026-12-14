import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// set_blueprint (`AgentBlueprint.swift`): an agent adds a reference drawing
/// to a standard view, sets its real size by two pixels and the distance
/// between them (or a width), moves, fades, locks or takes it away, and reads
/// the document's blueprints back.
@Suite("Agent blueprints")
struct AgentBlueprintTests {

    static func request(_ json: String) throws -> Result<AgentRequest, AgentToolError> {
        AgentTools.request(tool: "set_blueprint", arguments: try AgentJSON.parse(Data(json.utf8)))
    }

    static func call(_ json: String) throws -> AgentBlueprintCall {
        guard case .setBlueprint(_, let call) = try request(json).get() else { throw AgentToolError("not set_blueprint") }
        return call
    }

    static func refusal(_ json: String) throws -> String? {
        guard case .failure(let error) = try request(json) else { return nil }
        return error.message
    }

    @Test("The tool is offered to agents")
    func offered() {
        #expect(AgentTools.all.contains { $0.name == "set_blueprint" })
    }

    @Test("Nothing said lists the blueprints")
    func listsWithNothingSaid() throws {
        let c = try Self.call("{}")
        #expect(c.path == nil && c.blueprint == nil && !c.changes)
    }

    @Test("A picture is added to a view")
    func adds() throws {
        let c = try Self.call(#"{"path": "~/car-side.png", "view": "right"}"#)
        #expect(c.path == "~/car-side.png")
        #expect(c.view == .right)
        #expect(try Self.refusal(#"{"path": "a.png", "view": "iso"}"#)?.contains("top, front") == true)
        #expect(try Self.refusal(#"{"path": "a.png", "view": "diagonal"}"#) != nil)
    }

    @Test("Its size is set by two pixels and the distance between them, or a width")
    func sizes() throws {
        let c = try Self.call(#"{"blueprint": "B1", "measure": {"from": [545, 577], "to": [1454, 577], "distance": 2.45}}"#)
        #expect(c.blueprint == "B1")
        #expect(c.measure?.from == CGPoint(x: 545, y: 577))
        #expect(c.measure?.to == CGPoint(x: 1454, y: 577))
        #expect(c.measure?.distance == 2.45)
        #expect(try Self.call(#"{"blueprint": "B1", "width": 4.46}"#).width == 4.46)
        #expect(try Self.refusal(#"{"blueprint": "B1", "measure": {"from": [1, 2], "distance": 2}}"#) != nil)
        #expect(try Self.refusal(#"{"blueprint": "B1", "measure": {"from": [1, 2], "to": [5, 2], "distance": 0}}"#) != nil)
        #expect(try Self.refusal(#"{"blueprint": "B1", "width": -1}"#) != nil)
    }

    @Test("It is moved, faded, locked, shown in perspective or taken away")
    func changes() throws {
        let c = try Self.call(#"{"blueprint": "B1", "center": [0, 0.6, 0], "move": [0.1, 0, 0], "opacity": 0.35, "locked": true, "perspective": true}"#)
        #expect(c.center == Vec3(0, 0.6, 0))
        #expect(c.move == Vec3(0.1, 0, 0))
        #expect(c.opacity == 0.35)
        #expect(c.locked == true)
        #expect(c.perspective == true)
        #expect(c.changes)
        #expect(try Self.call(#"{"blueprint": "B1", "remove": true}"#).remove)
        let turned = try Self.call(#"{"blueprint": "B1", "turn": -1, "flipped": true}"#)
        #expect(turned.turn == -1 && turned.flipped == true)
        #expect(try Self.refusal(#"{"blueprint": "B1", "turn": 1.5}"#) != nil)
        #expect(try Self.refusal(#"{"opacity": 0.5}"#)?.contains("blueprint") == true)
        #expect(try Self.refusal(#"{"blueprint": "B1", "opacity": 2}"#) != nil)
        #expect(try Self.refusal(#"{"blueprint": "B1", "center": [0, 1]}"#) != nil)
    }

    @Test("What an agent reads back names each blueprint, its view, size and place")
    func readsBack() throws {
        let b = ModelerBlueprint(image: ImageRef(pixelSize: CGSize(width: 2000, height: 900)), name: "coupe-side.png",
                                 view: .right, centre: Vec3(0, 1, 0), metresPerPixel: 0.00245)
        let read = AgentBlueprintRead(b)
        #expect(read.id == b.id.uuidString)
        #expect(read.view == "right")
        #expect(abs(read.width - 4.9) < 1e-9)
        #expect(abs(read.height - 2.205) < 1e-9)
        #expect(read.pixels == [2000, 900])
        #expect(read.center == [0, 1, 0])
        #expect(read.opacity == ModelerBlueprint.defaultOpacity)
    }
}
