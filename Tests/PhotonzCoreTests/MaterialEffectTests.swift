import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// A layer's Material: lit as a rounded solid by the scene light, and the
/// props (pill, tube, ring, sphere, block) made of it.
@Suite("A layer drawn as a lit solid")
struct MaterialEffectTests {

    @Test("Material is one effect a layer wears once, added from the plus with a finish already on it")
    func materialIsAnEffect() {
        #expect(EffectKind.material.title == "Material")
        #expect(!EffectKind.material.isCountable)
        #expect(EffectKind.material.colorSlot == nil)
        #expect(AddableEffect.allCases.contains(.material))
        guard case .material(let made) = AddableEffect.material.newEffect else {
            Issue.record("the plus did not make a material")
            return
        }
        #expect(made.finish == .glossy)
        #expect(made.roundness == nil)
        #expect(made.isOn)
    }

    @Test("A material saves as it reads and opens back the same")
    func roundTrips() throws {
        var style = LayerStyle()
        style.effects = [.material(MaterialEffect(finish: .frosted, roundness: 24))]
        let data = try JSONEncoder().encode(style)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("\"kind\":\"material\""))
        #expect(text.contains("\"frosted\""))
        let back = try JSONDecoder().decode(LayerStyle.self, from: data)
        #expect(back.effects == style.effects)
        #expect(back.material?.finish == .frosted)
    }

    @Test("Roundness is how far in from the edge the surface curves, the whole of the shorter half by default")
    func roundnessDefaultsToHalfTheShortSide() {
        let auto = MaterialEffect()
        #expect(auto.curve(forBox: CGSize(width: 300, height: 100)) == 50)
        let set = MaterialEffect(roundness: 20)
        #expect(set.curve(forBox: CGSize(width: 300, height: 100)) == 20)
        // Never more than half the short side: a curve past the middle has
        // nothing to curve into.
        let tooMuch = MaterialEffect(roundness: 400)
        #expect(tooMuch.curve(forBox: CGSize(width: 300, height: 100)) == 50)
        #expect(MaterialEffect(roundness: -5).roundness == 0)
    }

    @Test("An off material, or a layer without one, draws flat")
    func offDrawsFlat() {
        var style = LayerStyle()
        #expect(style.material == nil)
        style.effects = [.material(MaterialEffect(isOn: false))]
        #expect(style.material == nil)
        style.effects = [.material(MaterialEffect())]
        #expect(style.material != nil)
    }

    @Test("Where the light comes from on a layer turned flat: the light stays put while the layer turns under it")
    func lightTurnsAgainstTheLayer() {
        let light = SceneLight(angle: 120, altitude: 60)
        let flat = MaterialEffect.lightDirection(light, layerRotationDegrees: 0)
        #expect(abs(flat.z - sin(60 * .pi / 180)) < 1e-9)
        // y up, as the picture is drawn: 120 is up and to the left.
        #expect(flat.x < 0 && flat.y > 0)
        // A layer turned 30 degrees clockwise on screen sees the light 30
        // degrees further round counter-clockwise in its own frame.
        let turned = MaterialEffect.lightDirection(light, layerRotationDegrees: 30)
        let angle = atan2(turned.y, turned.x) * 180 / .pi
        #expect(abs(angle - 150) < 1e-6)
    }

    @Test("Each prop is a filled shape lifted off the set, wearing a material whose curve fits its shape")
    func propsAreShapesWithAMaterial() throws {
        for kind in PropKind.allCases {
            let layer = kind.layer(centeredAt: CGPoint(x: 500, y: 400))
            #expect(layer.name == kind.title)
            #expect(abs(layer.frame.midX - 500) < 0.5 && abs(layer.frame.midY - 400) < 0.5)
            let material = try #require(layer.style.material)
            let curve = material.curve(forBox: layer.frame.size)
            #expect(curve > 0)
            #expect((layer.turn3D?.depth ?? 0) > 0, "\(kind) is lifted so the light throws its shadow")
            guard let shape = layer.annotation else {
                Issue.record("\(kind) is not a shape")
                continue
            }
            switch kind {
            case .sphere:
                #expect(shape.shape == .ellipse)
                #expect(layer.frame.width == layer.frame.height)
                #expect(abs(curve - Double(layer.frame.width) / 2) < 0.001)
            case .ring:
                #expect(shape.shape == .ellipse)
                #expect(shape.fillColorHex == nil, "a ring is its border only")
                #expect(layer.style.borderWidth > 0)
                #expect(abs(curve - Double(layer.style.borderWidth) / 2) < 0.001, "a ring's tube is as round as it is thick")
            case .pill, .tube:
                #expect(shape.shape == .rectangle)
                let short = min(layer.frame.width, layer.frame.height)
                #expect(layer.boxCornerRadius(boxSize: layer.frame.size) == short / 2)
                #expect(shape.fillColorHex != nil)
                #expect(abs(curve - Double(short) / 2) < 0.001)
            case .block:
                #expect(shape.shape == .rectangle)
                #expect(curve < min(layer.frame.width, layer.frame.height) / 2, "a block has a flat top")
            }
        }
    }

    @Test("An agent sets a material's finish and roundness with set_effect, is refused a setting it has not got, and reads it back")
    func agentReach() throws {
        var style = LayerStyle()
        style.effects = [.material(MaterialEffect()), .grain(GrainEffect())]
        var change = AgentEffectChange(layer: "L", index: 0)
        change.finish = .frosted
        change.roundness = 30
        let frosted = try style.agentChangingEffect(change).get()
        #expect(frosted.material == MaterialEffect(finish: .frosted, roundness: 30))
        var whole = AgentEffectChange(layer: "L", index: 0)
        whole.roundness = -1
        #expect(try frosted.agentChangingEffect(whole).get().material?.roundness == nil)
        guard case .failure = style.agentChangingEffect(AgentEffectChange(layer: "L", index: 0, amount: 20)) else {
            Issue.record("a material took an amount")
            return
        }
        var onGrain = AgentEffectChange(layer: "L", index: 1)
        onGrain.finish = .matte
        guard case .failure = style.agentChangingEffect(onGrain) else {
            Issue.record("grain took a finish")
            return
        }
        var layer = Layer(name: "Ball", content: .annotation(AnnotationContent(shape: .ellipse)),
                          frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        layer.style = frosted
        let read = try #require(AgentDocumentRead.effectSettings(of: layer)?.first)
        #expect(read.kind == "material")
        #expect(read.finish == "frosted")
        #expect(read.roundness == 30)
        let parsed = AgentTools.reelRequest("set_effect", ["layer": .string("L"), "effect": .number(0),
                                                           "finish": .string("shiny")], document: nil)
        guard case .failure(let refused) = parsed else {
            Issue.record("a finish that does not exist was taken")
            return
        }
        #expect(refused.message.contains("matte, glossy, frosted"))
    }

    @Test("New Prop is a command a person finds in the Layer menu and an agent runs with a kind")
    func newPropCommand() throws {
        let command = try #require(AppCommandTable.command(.newProp))
        #expect(command.title == "New Prop")
        #expect(command.menu == "Layer > New Prop")
        #expect(command.options.first?.name == "kind")
    }
}

