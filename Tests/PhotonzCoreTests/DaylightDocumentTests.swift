import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// A sun and sky over a document's modelled solids (`DaylightDocument`).
@Suite("Daylight over a document")
struct DaylightDocumentTests {
    static func document(seconds: Double? = nil) -> (PhotonzDocument, UUID) {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 800, height: 600))
        if let seconds { doc.durationMS = Int(seconds * 1000) }
        var content = ModelContent(asset: ModelRef(fileExtension: "scn"))
        content.modeled = ModeledSolid(body: ModelRef(fileExtension: "pzsolid"), colorHex: "#D9D6D0")
        var layer = Layer(name: "House", content: .image(ImageRef(pixelSize: CGSize(width: 4, height: 4))),
                          frame: CGRect(x: 100, y: 50, width: 300, height: 200))
        layer.model = content
        doc.layers = [layer]
        return (doc, layer.id)
    }

    @Test("Switched on, a lone model opens to the whole canvas; off, everything is as it was")
    func onAndOff() throws {
        var (doc, id) = Self.document()
        let before = doc
        #expect(!doc.hasDaylight)
        doc.setDaylight(on: true)
        #expect(doc.hasDaylight)
        #expect(doc.light?.isTraced == true)
        #expect(doc.layer(id: id)?.frame == CGRect(x: 0, y: 0, width: 800, height: 600))
        doc.setPhoto { $0.stops = 1 }
        #expect(doc.light?.photo?.stops == 1)
        doc.setDaylight(on: false)
        #expect(doc == before)
    }

    /// The Light section's own ways out of the sky: its switch, and every
    /// other kind of light.
    @Test("Leaving the sky by the Light switch or another kind puts the model back in its box")
    func leavingTheSky() {
        let (start, id) = Self.document()
        let box = start.layer(id: id)?.frame
        var sky = start
        sky.setDaylight(on: true)
        #expect(sky.layer(id: id)?.frame != box)

        var off = sky
        off.turnLight(on: false)
        #expect(off == start)

        for kind in [nil, .spot, .omni, .sun, .area] as [LitLight.Kind?] {
            var other = sky
            other.setLightKind(kind)
            #expect(!other.hasDaylight, "\(String(describing: kind))")
            #expect(other.light != nil)
            #expect(other.light?.real == kind)
            #expect(other.layer(id: id)?.frame == box, "\(String(describing: kind))")
        }
        var studio = sky
        studio.setStudioLight()
        #expect(studio.light?.isStudio == true)
        #expect(studio.layer(id: id)?.frame == box)
    }

    @Test("A picked model has the light in its panel, on or off; a picture beside it does not")
    func hasTheLight() {
        var (doc, id) = Self.document()
        let photo = Layer(name: "Photo", content: .image(ImageRef(pixelSize: CGSize(width: 4, height: 4))),
                          frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        doc.layers.append(photo)
        // Off too: its switch is where a person turns a light on.
        #expect(doc.showsLight(on: id))
        doc.setDaylight(on: true)
        #expect(doc.showsLight(on: id))
        #expect(!doc.showsLight(on: photo.id))
        // One brought in from a file, not modelled here, is lit as well.
        var brought = Layer(name: "Chair", content: .image(ImageRef(pixelSize: CGSize(width: 4, height: 4))),
                            frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        brought.model = ModelContent(asset: ModelRef(fileExtension: "usdz"))
        doc.layers.append(brought)
        #expect(doc.showsLight(on: brought.id))
    }

    @Test("Built on under the sky, its picture stays the whole canvas and only its own box grows")
    func builtOn() throws {
        var model = ModelContent(asset: ModelRef(fileExtension: "usdz"))
        model.frameBeforeDaylight = CGRect(x: 10, y: 10, width: 50, height: 50)
        let canvas = CGRect(x: 0, y: 0, width: 400, height: 300), grown = CGRect(x: 0, y: 0, width: 90, height: 60)
        #expect(model.settled(in: grown, shown: canvas, isPlace: true) == canvas)
        #expect(model.frameBeforeDaylight == grown)
        model.frameBeforeDaylight = nil
        #expect(model.settled(in: grown, shown: canvas, isPlace: true) == canvas)
        #expect(model.frameBeforeDaylight == nil)
        #expect(model.settled(in: grown, shown: canvas, isPlace: false) == grown)
    }

    @Test("A model sized or moved by hand under the sky keeps that when it goes")
    func keepsAHandsFrame() throws {
        var (doc, id) = Self.document()
        doc.setDaylight(on: true)
        let mine = CGRect(x: 10, y: 10, width: 400, height: 300)
        doc.updateLayer(id: id) { $0.frame = mine }
        doc.setDaylight(on: false)
        #expect(doc.layer(id: id)?.frame == mine)
        #expect(doc.layer(id: id)?.model?.frameBeforeDaylight == nil)
    }

    @Test("A sky and a set's light take each other's place")
    func oneLightAtATime() {
        var (doc, _) = Self.document()
        doc.setDaylight(on: true)
        doc.setLightKind(.spot)
        #expect(doc.light?.daylight == nil)
        #expect(doc.light?.real != nil)
        doc.setDaylight(on: true)
        #expect(doc.light?.real == nil)
        #expect(doc.light?.daylight != nil)
    }

    @Test("The time is keyed like any light value, and read between its keys")
    func keyedTime() throws {
        var (doc, _) = Self.document(seconds: 10)
        doc.setDaylight { $0.hour = 6 }
        doc.toggleLightKey(.lightHour, atDocumentTimeMS: 0)
        doc.setLightValue(.lightHour, 22, atDocumentTimeMS: 10_000)
        let mid = try #require(doc.daylight(atDocumentTimeMS: 5000)?.hour)
        #expect(abs(mid - 14) < 0.05, "a day passes evenly")
        #expect(doc.daylight(atDocumentTimeMS: 0)?.hour == 6)
        #expect(MotionProperty.lightHour.format(.number(18.5)) == "6:30 PM")
        // The light as drawn at that moment stands at that time.
        #expect(abs((doc.light?.shown(atMS: 5000, cycleMS: 10_000).daylight?.hour ?? 0) - mid) < 0.01)
        doc.setDaylight(on: false)
        #expect(doc.light?.motions == nil)
    }

    @Test("Saved and opened again it is the same, and an older file has none")
    func saved() throws {
        var (doc, _) = Self.document()
        doc.setDaylight {
            $0.place = DaylightPlace(named: "Oslo") ?? .standard
            $0.weather = .overcast
            $0.north = 45
        }
        doc.setPhoto { $0.look = .neutral; $0.kelvin = 4000 }
        let light = try #require(doc.light)
        #expect(try JSONDecoder().decode(SceneLight.self, from: JSONEncoder().encode(light)) == light)
        let plain = try JSONDecoder().decode(SceneLight.self, from: Data("{}".utf8))
        #expect(plain.daylight == nil && plain.photo == nil)
        let words = String(decoding: try JSONEncoder().encode(SceneLight()), as: UTF8.self)
        #expect(!words.contains("daylight") && !words.contains("photo"))
    }

    @Test("A building is first seen from a person's height, a small thing as the modelling view shows it")
    func firstLook() {
        let house = ModelerCamera.place(Vec3(-4, 0, -3), Vec3(4, 5, 3))
        #expect(abs(house.eye.y - 1.6) < 0.25)
        #expect(!house.parallel)
        let cup = ModelerCamera.place(Vec3(-0.05, 0, -0.05), Vec3(0.05, 0.1, 0.05))
        #expect(cup.eye.y > 0.1)
        // A parallel view is a long lens from far off, seeing the same height.
        var flat = house
        flat.parallel = true
        let far = flat.photographed
        #expect(far.fieldOfView == 2)
        let tall = 2 * house.distance * tan(house.fieldOfView * .pi / 360)
        #expect(abs(2 * (far.position - far.target).length * tan(.pi / 180) - tall) < 0.01 * tall)
    }
}
