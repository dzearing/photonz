import Foundation
import Testing
@testable import PhotonzCore

/// Car paint, chrome, tinted glass, carbon fibre and a part that gives off
/// light: what each is made of and what a person or an agent tunes.
@Suite("Car materials")
struct CarMaterialTests {

    @Test func carPaintIsAClearCoatOverColourWithFlake() throws {
        let m = NaturalMaterial.carPaint.material(tintHex: "#8E0A12")
        #expect(m.colorHex == "#8E0A12")
        #expect(m.clearcoat == 1)
        #expect(m.metalness > 0.5)
        let s = try #require(m.surface)
        #expect(s.coatRoughness <= 0.05)
        #expect((s.flake ?? 0) > 0)
        #expect((s.flakeSize ?? 0) > 0)
    }

    @Test func paintWithNoFlakeIsSolidColour() throws {
        let m = NaturalMaterial.carPaint.material(tintHex: "#8E0A12", finish: MaterialTuning(flake: 0))
        #expect(m.metalness == 0)
        #expect(m.surface?.flake == nil)
        #expect(m.clearcoat == 1)
    }

    @Test func flakeSizeAmountGlossAndColourAreTuned() throws {
        let look = MaterialTuning(colorHex: "#114488", flake: 0.9, flakeSize: 0.0008, gloss: 0.2)
        let m = NaturalMaterial.carPaint.material(tintHex: "#8E0A12", finish: look)
        #expect(m.colorHex == "#114488")
        let s = try #require(m.surface)
        #expect(s.flake == 0.9)
        #expect(s.flakeSize == 0.0008)
        let standard = try #require(NaturalMaterial.carPaint.material(tintHex: nil).surface)
        #expect(s.coatRoughness > standard.coatRoughness * 3)
    }

    @Test func chromeMirrorsMoreEvenlyAndSharperThanSteel() throws {
        let chrome = NaturalMaterial.chrome.material(tintHex: "#FF0000")
        let steel = NaturalMaterial.polishedSteel.material(tintHex: nil)
        #expect(!NaturalMaterial.chrome.takesColor)
        #expect(chrome.roughness < steel.roughness)
        let r = try #require(chrome.surface?.conductor).reflectance(cosine: 1)
        #expect(r.x > 0.5 && r.y > 0.5 && r.z > 0.5)
        #expect(max(r.x, r.y, r.z) - min(r.x, r.y, r.z) < 0.06)
    }

    @Test func tintedGlassLetsThroughWhatItsTintSaysAndNeverGoesBlack() throws {
        let m = NaturalMaterial.tintedGlass.material(tintHex: "#1A1F24", finish: MaterialTuning(tint: 0.35))
        let s = try #require(m.surface)
        #expect(s.isWindow)
        func through(_ metres: Double) -> Double {
            let c = s.windowTransmittance(color: m.rgbLinear, through: metres)
            return 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z
        }
        // A pane as thick as a car's window stops its tint.
        #expect(abs(through(LitSurface.windowThickness) - 0.65) < 0.02)
        // Thinner is lighter, thicker darker...
        #expect(through(0.001) > through(0.006) + 0.1)
        #expect(through(0.02) < through(0.006) - 0.02)
        // ...and a canopy modelled as one solid block is still a window.
        #expect(through(2) > 0.55)
    }

    @Test func aLightGivesOffItsColourAsBrightAsItIsSet() throws {
        let m = NaturalMaterial.light.material(tintHex: "#FFE0B0", finish: MaterialTuning(brightness: 12))
        #expect(m.surface?.emission == 12)
        #expect(NaturalMaterial.light.material(tintHex: nil).surface?.emission == MaterialTuning.standardBrightness)
        #expect(MaterialTuning(brightness: 500).bounded.brightness == LitGlow.brightest)
    }

    @Test func aLampHasABeamOnlyWhereItIsGivenOne() throws {
        // A light is a glow all round until it is given a beam.
        #expect(NaturalMaterial.light.material(tintHex: nil).surface?.beam == nil)
        let lamp = NaturalMaterial.light.material(tintHex: nil, finish: MaterialTuning(brightness: 12, beam: 0.8))
        #expect(lamp.surface?.beam == 0.8)
        #expect(MaterialTuning(beam: 4).bounded.beam == 1)
        // Nothing else has one.
        #expect(NaturalMaterial.carPaint.material(tintHex: nil, finish: MaterialTuning(beam: 1)).surface?.beam == nil)
        // It comes up with the light as a part turns into a lamp.
        let off = NaturalMaterial.glossyPlastic.material(tintHex: "#303030")
        let half = off.bounded.dissolved(into: lamp.bounded, by: 0.5)
        #expect(abs((half.surface?.beam ?? 0) - 0.4) < 1e-9)
    }

    @Test func carbonFibreIsATwillUnderAClearCoat() throws {
        let m = NaturalMaterial.carbonFiber.material(tintHex: nil)
        #expect(m.clearcoat == 1)
        #expect(m.surface?.detail == .twill)
        #expect(m.surface?.detailScale == 0.002)
    }

    @Test func eachMaterialOffersOnlyWhatItHas() {
        #expect(NaturalMaterial.carPaint.tunes == [.color, .flake, .flakeSize, .gloss])
        #expect(NaturalMaterial.tintedGlass.tunes == [.color, .tint])
        #expect(NaturalMaterial.light.tunes == [.color, .brightness, .gloss, .beam])
        let lens = NaturalMaterial.light.material(tintHex: nil)
        let paper = NaturalMaterial.light.material(tintHex: nil, finish: MaterialTuning(gloss: 0))
        #expect(lens.clearcoat == 1 && paper.clearcoat == 0 && paper.roughness > 0.8)
        #expect(NaturalMaterial.carbonFiber.tunes == [.color, .weave, .gloss])
        #expect(NaturalMaterial.chrome.tunes.isEmpty)
        #expect(NaturalMaterial.rubber.tunes == [.color])
    }

    @Test func carWordsFindThem() {
        #expect(NaturalMaterial(named: "car paint") == .carPaint)
        #expect(NaturalMaterial(named: "metallic paint") == .carPaint)
        #expect(NaturalMaterial(named: "clear coat") == .carPaint)
        #expect(NaturalMaterial(named: "Chrome") == .chrome)
        #expect(NaturalMaterial(named: "carbon fibre") == .carbonFiber)
        #expect(NaturalMaterial(named: "carbon") == .carbonFiber)
        #expect(NaturalMaterial(named: "tinted glass") == .tintedGlass)
        #expect(NaturalMaterial(named: "tyre rubber") == .rubber)
        #expect(NaturalMaterial(named: "headlamp") == nil)
        #expect(NaturalMaterial(named: "emissive") == .light)
    }

    // MARK: Worn on a model

    static func model() -> ModelContent {
        ModelContent(asset: ModelRef(id: UUID(), fileExtension: "usdz"), materials: ["Body", "Lamp"])
    }

    @Test func aFacesLookIsItsOwnAndSurvivesSaving() throws {
        var model = Self.model()
        model.wear(.carPaint, on: nil)
        model.wear(.light, on: "Lamp")
        model.tune(MaterialTuning(colorHex: "#FFFFFF", brightness: 20, beam: 0.6), on: "Lamp")
        model.tune(MaterialTuning(colorHex: "#003366"), on: nil)
        #expect(model.finish(for: "Lamp")?.brightness == 20)
        #expect(model.finish(for: "Lamp")?.beam == 0.6)
        #expect(model.finish(for: "Body")?.colorHex == "#003366")
        let back = try JSONDecoder().decode(ModelContent.self, from: JSONEncoder().encode(model))
        #expect(back == model)
        // The same material again keeps the look; another starts clean but
        // keeps the colour it was given.
        model.wear(.carPaint, on: "Lamp")
        #expect(model.finish(for: "Lamp") == MaterialTuning(colorHex: "#FFFFFF"))
    }

    @Test func glassCarbonAndLampsComeInTheirOwnColourOnAPaintedBody() {
        var model = Self.model()
        model.wear(.carPaint, on: nil)
        model.tune(MaterialTuning(colorHex: "#B3121D"), on: nil)
        for material in [NaturalMaterial.tintedGlass, .carbonFiber, .light] {
            model.wear(material, on: nil)
            #expect(model.finish(for: nil)?.colorHex == material.defaultColorHex, "\(material)")
        }
        // ...and a colour nobody chose does not follow onto the next one.
        model.wear(.rubber, on: nil)
        #expect(model.finish(for: nil) == nil)
    }

    @Test func tuningKeepsWhatItDoesNotName() {
        var model = Self.model()
        model.wear(.carPaint, on: nil)
        model.tune(MaterialTuning(flake: 0.2), on: nil)
        model.tune(MaterialTuning(gloss: 0.5), on: nil)
        #expect(model.finish(for: nil) == MaterialTuning(flake: 0.2, gloss: 0.5))
    }

    // MARK: The studio

    @Test func theStudioIsSoftBoxesOverAReflectingFloorInClearAir() throws {
        let light = SceneLight.studio
        #expect(light.real == .area)
        #expect(light.environment?.kind == .studio)
        let floor = try #require(light.floor)
        #expect(floor.gloss > 0.4 && (floor.sweep ?? 0) > 0)
        #expect(light.haze == 0 && light.dust == 0 && light.softness == 1)
        #expect(light.isStudio)
        #expect(!SceneLight.standard.isStudio)
    }

    @Test func aBareWallIsOneSheetWithTheStudiosFloor() throws {
        let canvas = CGSize(width: 800, height: 450)
        func wall(_ light: SceneLight, picture: String? = nil) throws -> LitMaterial {
            let scene = LitStage.scene(canvas: canvas, light: light, setPicture: picture, pieces: [], seconds: 0)
            return try #require(scene.solids.first { $0.name == "Set" }).material
        }
        let scene = LitStage.scene(canvas: canvas, light: .studio, setPicture: nil, pieces: [], seconds: 0)
        let floor = try #require(scene.solids.first { $0.name == LitStage.floorName }).material
        let sheet = try wall(.studio)
        #expect(sheet.colorHex == floor.colorHex && sheet.roughness == floor.roughness && sheet.clearcoat == floor.clearcoat)
        #expect(sheet.surface != nil, "a real surface, so no plaster mottling is laid over it")
        #expect(sheet == floor, "the floor is the same sheet, as satin as the wall")
        #expect((floor.surface?.coatRoughness ?? 0) > LitSurface().coatRoughness, "satin: the soft boxes melt into a glow")
        // The curve's lip stands in front of the wall, never in its plane.
        let sweep = try #require(scene.solids.first { $0.name == LitStage.floorName })
        guard case let .mesh(_, size) = sweep.shape else { Issue.record("not a sweep"); return }
        #expect(sweep.position.z - size.z / 2 + LitStage.sweepThickness > 0.0005)
        // A set layer keeps its own surface, and a flat floor its corner.
        #expect(try wall(.studio, picture: "set") != floor)
        var flat = SceneLight.studio
        flat.floor?.sweep = nil
        #expect(try wall(flat) != floor)
    }

    @Test func theStudioIsOneUndoStep() {
        var history = History(document: PhotonzDocument(canvasSize: CGSize(width: 100, height: 100)))
        let before = history.current
        history.perform { $0.setStudioLight() }
        #expect(history.current.light == .studio)
        history.undo()
        #expect(history.current == before)
    }

    // MARK: An agent's words

    static func request(_ tool: String, _ json: String) throws -> Result<AgentRequest, AgentToolError> {
        AgentTools.request(tool: tool, arguments: try AgentJSON.parse(Data(json.utf8)))
    }

    static func scene() throws -> (doc: PhotonzDocument, model: Layer) {
        let layer = Layer.model(Self.model(), poster: ImageRef(pixelSize: CGSize(width: 10, height: 10)), name: "Car",
                                frame: CGRect(x: 100, y: 100, width: 100, height: 100))
        return (PhotonzDocument(canvasSize: CGSize(width: 400, height: 300), layers: [layer]), layer)
    }

    @Test func anAgentTunesAFinishByName() throws {
        var (doc, car) = try Self.scene()
        guard case .setModel(_, let call) = try Self.request("set_model", #"""
            {"layer": "\#(car.id.uuidString)", "surface": "Body", "material": "car-paint",
             "finish": {"color": "#0b3d91", "flake": 0.8, "flakeSize": 0.0006, "gloss": 0.9}}
            """#).get() else { Issue.record("not a set_model"); return }
        #expect(!call.touchesScreen)
        _ = try doc.agentSetModel(call).get()
        let worn = try #require(doc.layer(id: car.id)?.model)
        #expect(worn.finish(for: "Body") == MaterialTuning(colorHex: "#0B3D91", flake: 0.8, flakeSize: 0.0006, gloss: 0.9))
        let dressed = try #require(doc.layer(id: car.id))
        let read = try #require(AgentDocumentRead.model(of: dressed))
        #expect(read.materials?.first?.finish?.flake == 0.8)
        #expect(read.materials?.first?.finish?.color == "#0B3D91")
        #expect(read.materials?.first?.finish?.tint == nil)
    }

    @Test func aFinishNeedsAMaterialThatHasTheSetting() throws {
        var (doc, car) = try Self.scene()
        let layer = car.id.uuidString
        guard case .setModel(_, let bare) = try Self.request("set_model", #"{"layer": "\#(layer)", "finish": {"tint": 0.5}}"#).get()
        else { Issue.record("not a set_model"); return }
        guard case .failure(let none) = doc.agentSetModel(bare) else { Issue.record("tuned nothing"); return }
        #expect(none.message.contains("say material too"))
        guard case .setModel(_, let wrong) = try Self.request("set_model", #"""
            {"layer": "\#(layer)", "material": "car-paint", "finish": {"tint": 0.5}}
            """#).get() else { Issue.record("not a set_model"); return }
        guard case .failure(let lacks) = doc.agentSetModel(wrong) else { Issue.record("paint has no tint"); return }
        #expect(lacks.message.contains("tint") && lacks.message.contains("flakeSize"))
        guard case .failure(let word) = try Self.request("set_model", #"{"layer": "\#(layer)", "finish": {"shine": 1}}"#)
        else { Issue.record("no such setting"); return }
        #expect(word.message.contains("brightness"))
        guard case .failure = try Self.request("set_model", #"{"layer": "\#(layer)", "finish": {"color": "blue-ish"}}"#)
        else { Issue.record("not a colour"); return }
    }

    @Test func anAgentSetsUpTheStudioInOneStep() throws {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 400, height: 300))
        guard case .setLight(_, let call) = try Self.request("set_light", #"{"setup": "studio"}"#).get()
        else { Issue.record("not a set_light"); return }
        _ = try doc.agentSetLight(call).get()
        #expect(doc.light == .studio)
        // What is said beside it changes the studio.
        guard case .setLight(_, let turned) = try Self.request("set_light",
            ##"{"setup": "studio", "environmentTurn": 40, "floorColor": "#202020"}"##).get()
        else { Issue.record("not a set_light"); return }
        _ = try doc.agentSetLight(turned).get()
        #expect(doc.light?.environment?.turn == 40 && doc.light?.floor?.colorHex == "#202020")
        guard case .failure = try Self.request("set_light", #"{"setup": "moon"}"#) else { Issue.record("no such setup"); return }
    }
}
