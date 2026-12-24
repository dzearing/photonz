import Foundation
import Testing
@testable import PhotonzCore

/// What the Sun and Sky section says and draws (`DaylightPanel`).
@Suite("The Sun and Sky section")
struct DaylightPanelTests {

    @Test("Home is the city the Mac's time zone is named for, or one that keeps its clocks")
    func home() {
        #expect(DaylightPlace.home(timeZone: "Europe/Oslo").name == "Oslo")
        #expect(DaylightPlace.home(timeZone: "America/Los_Angeles").name == "Los Angeles")
        #expect(DaylightPlace.home(timeZone: "Asia/Qatar").name == "Doha")
        #expect(DaylightPlace.home(timeZone: "Mars/Olympus") == .standard)
        #expect(DaylightPlace.home(timeZone: "") == .standard)
    }

    @Test("Today is read on that zone's own calendar")
    func today() throws {
        // Half past eleven at night in Greenwich on 1 March is 2 March in Tokyo.
        let date = Date(timeIntervalSince1970: 1_772_407_800)
        let tokyo = Daylight.today(date, timeZone: try #require(TimeZone(identifier: "Asia/Tokyo")))
        let london = Daylight.today(date, timeZone: try #require(TimeZone(identifier: "Europe/London")))
        #expect(tokyo.place.name == "Tokyo" && tokyo.day == 2 && tokyo.month == 3)
        #expect(london.day == 1 && london.month == 3 && london.year == 2026)
        #expect(london.hour == 15)
    }

    @Test("The strip is dark at both ends, blue at noon and warm where the sun goes down")
    func strip() throws {
        let day = Daylight()
        let colours = day.strip(97)
        #expect(colours.count == 97)
        func light(_ c: Vec3) -> Double { 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z }
        let noon = colours[Int((12.0 + 1) * 4)]
        #expect(light(colours[0]) < 0.12 && light(colours[96]) < 0.12)
        #expect(light(noon) > 0.55)
        #expect(noon.z > noon.x, "noon is blue")
        let sunset = try #require(day.time(of: .sunset))
        let dusk = colours[Int((sunset * 4).rounded())]
        #expect(dusk.x > dusk.z + 0.08, "sunset is warm: \(dusk)")
        for c in colours { #expect((0...1).contains(c.x) && (0...1).contains(c.y) && (0...1).contains(c.z)) }
        // No step a person would see as a hard line.
        for (a, b) in zip(colours, colours.dropFirst()) { #expect(abs(light(a) - light(b)) < 0.28) }
        // Midwinter in the far north has hardly any day.
        var north = Daylight(place: try #require(DaylightPlace(named: "Tromso")), month: 12, day: 21)
        #expect(north.strip(97).map(light).max() ?? 1 < light(noon))
        north.month = 6
        #expect(light(north.strip(97)[0]) > 0.3, "and midsummer has no night")
    }

    @Test("The menu ticks the moment the time stands at")
    func moment() throws {
        var day = Daylight()
        day.hour = try #require(day.time(of: .goldenHour))
        #expect(day.moment == .goldenHour)
        day.hour = 14
        #expect(day.moment == nil)
    }

    @Test("A lamp clicked on a wall faces out of it, on a ceiling hangs, on a table stands")
    func lampAtAPoint() {
        let at = Vec3(1, 1.6, -2)
        #expect(LampSpec.placed(.sconce, at: at, normal: Vec3(0, 0, 1)).lamp.facing == 0)
        #expect(LampSpec.placed(.sconce, at: at, normal: Vec3(-1, 0, 0)).lamp.facing == 270)
        #expect(LampSpec.placed(.pendant, at: at, normal: Vec3(0, -1, 0)).at == at)
        let under = LampSpec.placed(.strip, at: at, normal: Vec3(0, -1, 0))
        #expect(!under.lamp.up && under.at.y < at.y)
        #expect(LampSpec.placed(.strip, at: at, normal: Vec3(0, 1, 0)).lamp.up)
        // Its box meets the wall and does not sink into it.
        let onWall = LampSpec.placed(.sconce, at: at, normal: Vec3(1, 0, 0))
        let box = onWall.lamp.box(at: onWall.at, size: LampKind.sconce.standardSize)
        #expect(abs(box.foot.x - box.size.x / 2 - at.x) < 1e-9)
    }

    @Test("A lamp's dimmer is keyed at the playhead, and its key taken off, on the layer's own clock")
    func lampKeys() throws {
        var (doc, id) = DaylightDocumentTests.document(seconds: 10)
        var part = ModelerPart(name: "Lamp", body: ModelRef(fileExtension: "pzsolid"))
        part.lamp = LampSpec(kind: .table, level: 0.6)
        let tree = ModelerPartTree([part])
        doc.updateLayer(id: id) { $0.model?.modeled?.partTree = tree }
        #expect(doc.lampLevel(part.id, in: id, atDocumentTimeMS: 0) == 60)
        #expect(doc.lampKeyDiamond(part.id, in: id, atDocumentTimeMS: 0) == .dormant)
        doc.toggleLampKey(part.id, in: id, atDocumentTimeMS: 2000)
        #expect(doc.lampKeyDiamond(part.id, in: id, atDocumentTimeMS: 2000) == .onKey)
        doc.keyLamp(part.id, in: id, to: 100, atDocumentTimeMS: 8000)
        #expect(doc.lampLevel(part.id, in: id, atDocumentTimeMS: 2000) == 60)
        #expect(doc.lampLevel(part.id, in: id, atDocumentTimeMS: 9000) == 100)
        #expect(doc.lampKeyDiamond(part.id, in: id, atDocumentTimeMS: 5000) == .betweenKeys)
        doc.toggleLampKey(part.id, in: id, atDocumentTimeMS: 8000)
        doc.toggleLampKey(part.id, in: id, atDocumentTimeMS: 2000)
        #expect(doc.lampKeyDiamond(part.id, in: id, atDocumentTimeMS: 0) == .dormant)
        #expect(doc.lampLevel(UUID(), in: id, atDocumentTimeMS: 0) == nil)
    }

    @Test("The surface under the pointer is met on the side the eye is on")
    func surfaceUnderTheRay() throws {
        var body = ModelerBody()
        try body.run(PlantSpec.boxSteps(at: Vec3(0, 0, 0), size: Vec3(2, 1, 2)))
        let picker = ModelerPicker(body)
        let down = try #require(picker.landing(along: ModelerRay(origin: Vec3(0.3, 5, 0.2), direction: Vec3(0, -1, 0))))
        #expect((down.point - Vec3(0.3, 1, 0.2)).length < 1e-6 && down.normal.y > 0.99)
        let up = try #require(picker.landing(along: ModelerRay(origin: Vec3(0.3, -5, 0.2), direction: Vec3(0, 1, 0))))
        #expect(up.normal.y < -0.99)
        #expect(picker.landing(along: ModelerRay(origin: Vec3(9, 5, 9), direction: Vec3(0, -1, 0))) == nil)
    }

    @Test("The date steps across months and years, and reads as people type it")
    func dates() {
        var day = Daylight(year: 2026, month: 12, day: 31)
        #expect(day.dateWords == "31 Dec 2026")
        day.dayNumber += 1
        #expect((day.year, day.month, day.day) == (2027, 1, 1))
        day.dayNumber += 365 + 59
        #expect(day.dateWords == "29 Feb 2028")
        for text in ["21 Jun 2026", "June 21", "21 june", "2026-06-21", "Jun 21, 2026", "21st Jun 26"] {
            #expect(Daylight.dayNumber(from: text, year: 2026).map(Daylight.dateWords(dayNumber:)) == "21 Jun 2026", "\(text)")
        }
        for text in ["", "31 Feb 2026", "noon", "21", "6/21/2026", "ju 4"] {
            #expect(Daylight.dayNumber(from: text, year: 2026) == nil, "\(text)")
        }
    }
}
