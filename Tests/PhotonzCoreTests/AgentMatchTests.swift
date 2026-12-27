import Foundation
@testable import PhotonzCore
import Testing

@Suite("Agents: match_pictures")
struct AgentMatchTests {

    private func call(_ json: String) throws -> AgentMatchCall {
        guard case .matchPictures(_, let call) = try AgentTools.request(tool: "match_pictures", arguments: try AgentJSON.parse(Data(json.utf8))).get() else {
            throw AgentToolError("not match_pictures")
        }
        return call
    }

    private func refusal(_ json: String) -> String {
        do {
            _ = try call(json)
            return ""
        } catch { return (error as? AgentToolError)?.message ?? "\(error)" }
    }

    @Test("Pictures from named sides and from any way round, with everything unsaid left to Photonz")
    func reads() throws {
        let c = try call(#"{"pictures": [{"path": "~/a.png", "from": "front"}, {"path": "b.png", "from": "right"}, {"layer": "L", "yaw": 45, "pitch": 10}]}"#)
        #expect(c.pictures.map(\.yaw) == [0, 90, 45] && c.pictures.map(\.pitch) == [0, 0, 10])
        #expect(c.pictures[2].layer == "L" && c.pictures[0].says == "front" && c.pictures[2].says == "45 degrees round")
        #expect(!c.isScore && c.symmetric == nil && c.height == nil && c.layer == nil)
    }

    @Test("Areas, points by eye, size and symmetry")
    func details() throws {
        let c = try call(#"{"score": true, "layer": "X", "part": "head", "sculpt": 4, "symmetric": true, "height": 0.3, "detail": 0.001, "pictures": [{"path": "a", "from": "left", "points": {"tip": [0.2, 0.4]}}], "areas": [{"name": "nose", "boxes": [{"picture": 1, "x": 0.1, "y": 0.2, "width": 0.3, "height": 0.4}]}]}"#)
        #expect(c.isScore && c.symmetric == true && c.height == 0.3 && c.detail == 0.001 && c.part == "head" && c.sculpt == 4)
        #expect(c.pictures[0].yaw == -90 && c.pictures[0].points["tip"] == CGPoint(x: 0.2, y: 0.4))
        #expect(c.areas == [ClayArea(name: "nose", boxes: [0: .init(x: 0.1, y: 0.2, width: 0.3, height: 0.4)])])
    }

    @Test("What cannot be done is refused in words")
    func refuses() {
        #expect(refusal(#"{}"#).contains("pictures"))
        #expect(refusal(#"{"pictures": [{"path": "a", "from": "front"}]}"#).contains("two"))
        #expect(refusal(#"{"pictures": [{"path": "a", "from": "front"}, {"path": "b", "from": "front"}]}"#).contains("same side"))
        #expect(refusal(#"{"pictures": [{"from": "front"}, {"path": "b", "from": "right"}]}"#).contains("path"))
        #expect(refusal(#"{"pictures": [{"path": "a"}, {"path": "b", "from": "right"}]}"#).contains("from"))
        #expect(refusal(#"{"pictures": [{"path": "a", "from": "iso"}, {"path": "b", "from": "right"}]}"#).contains("from"))
        #expect(refusal(#"{"height": 0, "pictures": [{"path": "a", "from": "front"}, {"path": "b", "from": "right"}]}"#).contains("height"))
        #expect(refusal(#"{"score": true, "pictures": [{"path": "a", "from": "front"}]}"#).contains("layer"))
        #expect(refusal(#"{"pictures": [{"path": "a", "from": "front"}, {"path": "b", "from": "right"}], "areas": [{"name": "x", "boxes": [{"picture": 3, "x": 0, "y": 0, "width": 1, "height": 1}]}]}"#).contains("picture"))
        #expect(refusal(#"{"pictures": [{"path": "a", "from": "front", "points": {"tip": [200, 40]}}, {"path": "b", "from": "right"}]}"#).contains("0 to 1"))
    }

    @Test("With no areas named, each picture is scored in twelve")
    func grid() {
        var p = ClayPicture(width: 100, height: 100, yaw: 0, pitch: 0, scale: 1, origin: .zero)
        for y in 10..<90 { for x in 20..<80 { p.mask[y * 100 + x] = 1 } }
        let shot = ClayShot(width: 100, height: 100, mask: p.mask, yaw: 0, pitch: 0)
        let areas = ClayArea.everywhere([shot], names: ["front"])
        #expect(areas.count == 12 && areas.contains { $0.name == "front, top left" } && areas.contains { $0.name == "front, bottom middle" })
        #expect(areas.allSatisfy { a in a.boxes[0].map { $0.x >= 0.199 && $0.x + $0.width <= 0.801 && $0.y >= 0.099 && $0.y + $0.height <= 0.901 } ?? false })
    }

    @Test("The answer says what is wrong, where and by how much, worst first, and names what is right")
    func answer() throws {
        let fault = ClayFault(kind: .flat, amount: 0.004, picture: 0, words: "it is flattened: only 20% of its form is there", at: [0.51234, 0.6], way: [0, 0, -1])
        let score = ClayScore(views: [.init(outline: 0.955, facing: 14.26)],
                              areas: [.init(name: "lips", facing: 20, off: 2.35, faults: [fault]), .init(name: "chin", facing: 4, off: 0.5, faults: [])],
                              marks: [.init(name: "mouth", off: 0.031), .init(name: "gone", off: nil)])
        let read = AgentMatchScore(score, names: ["front"])
        #expect(!read.alike && read.pictures[0].from == "front" && read.pictures[0].outline == 95.5 && read.pictures[0].facing == 14.3)
        #expect(read.wrong.map(\.area) == ["lips"] && read.wrong[0].off == 2.4 && read.right == ["chin"])
        #expect(read.wrong[0].why[0].says == fault.words && read.wrong[0].why[0].at == [0.512, 0.6] && read.wrong[0].why[0].picture == 1)
        #expect(read.landmarks?.off == 3.1 && read.landmarks?.each["mouth"] == 3.1 && read.landmarks?.unsure == ["gone"])
    }
}
