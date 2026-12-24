import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// set_daylight, model_solid's lamp and what set_light keeps for the whole
/// film, as an agent says them.
@Suite("Daylight and lamps said by an agent")
struct AgentDaylightTests {

    private static func args(_ json: String) throws -> [String: AgentJSON] {
        try #require(try JSONDecoder().decode(AgentJSON.self, from: Data(json.utf8)).objectValue)
    }

    private static func call(_ json: String) throws -> AgentDaylightCall {
        guard case .setDaylight(_, let call) = try AgentTools.request(tool: "set_daylight", arguments: .object(args(json))).get() else {
            throw AgentToolError("another request")
        }
        return call
    }

    private static func refusal(_ json: String) throws -> String? {
        switch AgentTools.request(tool: "set_daylight", arguments: .object(try args(json))) {
        case .success: nil
        case .failure(let error): error.message
        }
    }

    @Test("A place, a date, a time and a camera are read as said")
    func reads() throws {
        let call = try Self.call(#"""
        {"place": "Oslo", "date": "2026-10-01", "time": "6:30 pm", "weather": "hazy", "north": 90, "stops": 0.5,
         "ev": "auto", "white": 4000, "look": "neutral",
         "view": {"eye": [1, 1.5, 2], "target": [0, 1, 0], "fieldOfView": 60}}
        """#)
        #expect(call.place?.name == "Oslo")
        #expect(call.date?.year == 2026 && call.date?.month == 10 && call.date?.day == 1)
        #expect(call.time == .hour(18.5))
        #expect(call.weather == .hazy)
        #expect(call.north == 90 && call.stops == 0.5)
        #expect(call.ev == .some(nil))
        #expect(call.white == .some(4000))
        #expect(call.look == .neutral)
        #expect(call.view?.eye == Vec3(1, 1.5, 2))
        #expect(try Self.call(#"{"time": "blueHour"}"#).time == .moment(.blueHour))
        #expect(try Self.call(#"{"time": 14.25}"#).time == .hour(14.25))
        #expect(try Self.call(#"{"date": "06-21"}"#).date?.year == nil)
    }

    @Test("What it cannot read is refused in words that say what it can", arguments: [
        #"{"place": "Atlantisville"}"#, #"{"date": "June"}"#, #"{"date": "2026-13-01"}"#, #"{"time": "teatime"}"#,
        #"{"weather": "snow"}"#, #"{"stops": 9}"#, #"{"ev": "bright"}"#, #"{"ease": "linear"}"#,
        #"{"view": {"eye": [1, 2]}}"#, #"{"look": "sepia"}"#,
    ])
    func refuses(json: String) throws {
        let words = try #require(try Self.refusal(json))
        #expect(words.hasPrefix("set_daylight: "))
    }

    @Test("Said on a document it lights the model, moves the camera and reads back")
    func lights() throws {
        var (doc, id) = DaylightDocumentTests.document()
        try doc.agentSetDaylight(Self.call(#"""
        {"place": "Oslo", "date": "2026-10-01", "time": "sunset", "view": {"eye": [1, 1.5, 2], "target": [0, 1, 0], "fieldOfView": 60}}
        """#)).get()
        let camera = try #require(doc.layer(id: id)?.model?.placeCamera)
        #expect((camera.eye - Vec3(1, 1.5, 2)).length < 1e-9)
        #expect(camera.fieldOfView == 60)
        let read = try #require(AgentDocumentRead.daylight(of: doc))
        #expect(read.place == "Oslo" && read.date == "2026-10-01")
        #expect(abs(read.sunHeight) < 1.5)
        #expect(read.moments["sunset"] == read.time)
        #expect(read.ev == "auto" && read.white == "auto" && read.keyed == nil)
        // The next call keeps what it does not say.
        try doc.agentSetDaylight(Self.call(#"{"weather": "overcast"}"#)).get()
        #expect(doc.light?.daylight?.place.name == "Oslo")
        try doc.agentSetDaylight(Self.call(#"{"on": false}"#)).get()
        #expect(AgentDocumentRead.daylight(of: doc) == nil)
    }

    @Test("With seconds the time is keyed, and a day passes between the keys")
    func keys() throws {
        var (doc, _) = DaylightDocumentTests.document(seconds: 10)
        try doc.agentSetDaylight(Self.call(#"{"place": "Oslo", "time": "6:00", "seconds": 0}"#)).get()
        try doc.agentSetDaylight(Self.call(#"{"time": "22:00", "seconds": 10}"#)).get()
        #expect(abs((doc.daylight(atDocumentTimeMS: 5000)?.hour ?? 0) - 14) < 0.05)
        #expect(AgentDocumentRead.daylight(of: doc, atMS: 5000)?.keyed?.first?.keys.count == 2)
        // A time said without seconds would fight the keys.
        guard case .failure = doc.agentSetDaylight(try Self.call(#"{"time": "9:00"}"#)) else {
            Issue.record("a keyed time was set over")
            return
        }
    }

    @Test("A picture has no clock, a flat document has nothing to light, and neither changes")
    func leavesAlone() throws {
        var (picture, _) = DaylightDocumentTests.document()
        let before = picture
        guard case .failure = picture.agentSetDaylight(try Self.call(#"{"time": "9:00", "seconds": 1}"#)) else {
            Issue.record("keyed with no clock")
            return
        }
        #expect(picture == before)
        var flat = PhotonzDocument(canvasSize: CGSize(width: 10, height: 10))
        guard case .failure(let error) = flat.agentSetDaylight(try Self.call("{}")) else {
            Issue.record("lit a document with no model")
            return
        }
        #expect(error.message.contains("model_solid"))
    }

    // MARK: Lamps

    private static func lamp(_ json: String) throws -> AgentLampCall {
        try AgentLampCall.parse(.object(args(json))).get()
    }

    @Test("A lamp is read as said, and said again it changes only that")
    func lamps() throws {
        let first = try #require(try Self.lamp(#"{"kind": "table-lamp", "at": [1, 0.5, 0], "lumens": 500, "light": 50}"#).spec(over: nil))
        #expect(first.kind.rawValue == "table-lamp" && first.lumens == 500 && first.level == 0.5 && first.kelvin == 2700)
        let again = try #require(try Self.lamp(#"{"kelvin": 4000}"#).spec(over: first))
        #expect(again.lumens == 500 && again.level == 0.5 && again.kelvin == 4000)
        #expect(try Self.lamp(#"{"at": [0, 0, 0]}"#).spec(over: nil) == nil)
        for wrong in [#"{"kind": "torch-of-olympus"}"#, #"{"light": 400}"#, #"{"at": [1, 2]}"#, #"{"size": [0, 1, 1]}"#] {
            guard case .failure = AgentLampCall.parse(.object(try Self.args(wrong))) else {
                Issue.record("took \(wrong)")
                continue
            }
        }
    }

    @Test("Where a lamp is said to be is where its box says it is", arguments: LampKind.allCases)
    func anchored(kind: LampKind) {
        for facing in [0.0, 90, 200] {
            let spec = LampSpec(kind: kind, facing: facing), at = Vec3(1, 2, -3), size = kind.standardSize
            let (foot, made) = spec.box(at: at, size: size)
            let lo = Vec3(foot.x - made.x / 2, foot.y, foot.z - made.z / 2)
            #expect((spec.anchor(lo, lo + made) - at).length < 1e-6)
        }
    }

    // MARK: set_light

    @Test("At a moment set_light keys the surroundings' strength and leaves the floor to the whole film")
    func setLightAtAMoment() throws {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 100, height: 100))
        doc.durationMS = 5000
        func say(_ json: String) throws -> Result<Void, AgentToolError> {
            guard case .setLight(_, let call) = try AgentTools.request(tool: "set_light", arguments: .object(Self.args(json))).get() else {
                throw AgentToolError("another request")
            }
            return doc.agentSetLight(call).map { _ in }
        }
        try say(##"{"kind": "spot", "floorColor": "#202020", "environment": "studio", "environmentStrength": 1}"##).get()
        let floor = doc.light?.floor?.colorHex
        guard case .failure = try say(##"{"angle": 40, "seconds": 2, "floorColor": "#FF0000"}"##) else {
            Issue.record("a key changed the floor for the whole film")
            return
        }
        #expect(doc.light?.floor?.colorHex == floor)
        try say(#"{"environmentStrength": 0.2, "seconds": 0}"#).get()
        try say(#"{"environmentStrength": 1, "seconds": 4}"#).get()
        #expect(doc.lightKeyCount(.lightSurround) == 2)
    }
}
