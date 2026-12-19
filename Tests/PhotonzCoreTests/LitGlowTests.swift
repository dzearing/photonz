import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// A solid that glows from within (`a-solid-can-glow-from-within-in-a-colour-
/// frosted`): a layer's Glow read as the light it gives off, and the area
/// light a glowing pane stands in the room so its light is found.
@Suite("A solid glows from within")
struct LitGlowTests {

    static func pane(size: Vec3 = Vec3(0.3, 0.25, 0.02), at position: Vec3 = Vec3(0, 0.5, 0),
                     rotation: Vec3 = .zero, glow: LitGlow? = LitGlow(colorHex: "#FF8800")) -> LitSolid {
        var solid = LitSolid(name: "pane", shape: .mesh("pane", size: size), position: position, rotation: rotation,
                             material: LitMaterial.glass(roughness: 0.4))
        solid.glow = glow
        return solid
    }

    @Test func aPaneThatGlowsStandsALightOverItsFace() throws {
        let light = try #require(Self.pane().glowLight)
        #expect(light.kind == .area)
        #expect(light.position == Vec3(0, 0.5, 0))
        // It faces the way the pane's thin side does.
        #expect(abs(abs(light.direction.z) - 1) < 1e-9)
        let panel = try #require(light.panel)
        #expect(abs(panel.halfWidth - 0.15) < 1e-12)
        #expect(abs(panel.halfHeight - 0.125) < 1e-12)
        #expect(abs(panel.halfThickness - 0.01) < 1e-12)
        #expect(abs(abs(panel.across.x) - 1) < 1e-9, "its width runs along the pane's own width")
        #expect(light.glowOf == "pane")
        #expect(light.colorHex == "#FF8800")
        // As bright over its face as the glass is: radiance times area.
        #expect(abs(light.intensity - LitGlow.radianceAtFull * 0.3 * 0.25) < 1e-9)
    }

    @Test func theLightTurnsWithThePane() throws {
        // Swung a quarter turn about the upright: the face now looks along x.
        let light = try #require(Self.pane(rotation: Vec3(0, 90, 0)).glowLight)
        #expect(abs(abs(light.direction.x) - 1) < 1e-9)
        let panel = try #require(light.panel)
        #expect(abs(abs(panel.across.z) - 1) < 1e-9)
    }

    @Test func aPaneLyingFlatFacesUp() throws {
        let light = try #require(Self.pane(size: Vec3(0.4, 0.01, 0.3)).glowLight)
        #expect(abs(abs(light.direction.y) - 1) < 1e-9)
        let panel = try #require(light.panel)
        #expect(abs(panel.halfWidth - 0.2) < 1e-12)
        #expect(abs(panel.halfHeight - 0.15) < 1e-12)
    }

    @Test func aBlockOrABallIsNotAPaneAndStandsNoLight() {
        #expect(Self.pane(size: Vec3(0.3, 0.3, 0.3)).glowLight == nil)
        #expect(Self.pane(size: Vec3(0.3, 0.25, 0.2)).glowLight == nil)
    }

    @Test func noGlowOrNoStrengthIsNoLight() {
        #expect(Self.pane(glow: nil).glowLight == nil)
        #expect(Self.pane(glow: LitGlow(colorHex: "#FFFFFF", strength: 0)).glowLight == nil)
        #expect(Self.pane(glow: LitGlow(colorHex: "#FFFFFF", strength: .nan)).glowLight == nil)
    }

    @Test func aGlowThatReachesFurtherThrowsMoreLightFromTheSameFace() throws {
        let near = try #require(Self.pane(glow: LitGlow(colorHex: "#FF8800", reach: 1)).glowLight)
        let far = try #require(Self.pane(glow: LitGlow(colorHex: "#FF8800", reach: 3)).glowLight)
        #expect(abs(far.intensity - 3 * near.intensity) < 1e-9)
        #expect(LitGlow(colorHex: "#FFFFFF", reach: 0.2).bounded.reach == 1, "never less than its face's own")
        #expect(LitGlow(colorHex: "#FFFFFF", reach: 99).bounded.reach == LitGlow.furthest)
    }

    @Test func strengthIsHeldToTheBrightest() {
        #expect(LitGlow(colorHex: "#FFFFFF", strength: 500).bounded.strength == LitGlow.brightest)
        #expect(LitGlow(colorHex: "#FFFFFF", strength: -1).bounded.strength == 0)
    }

    @Test func theSceneListsOneLightPerGlowingPane() {
        let scene = LitScene(camera: LitCamera(position: Vec3(0, 1, 5), target: .zero), lights: [], solids: [Self.pane(), Self.pane(glow: nil), Self.pane(size: Vec3(0.3, 0.3, 0.3)),
                        Self.pane(at: Vec3(1, 0.5, 0), glow: LitGlow(colorHex: "#2288FF"))])
        #expect(scene.glowLights.map(\.colorHex) == ["#FF8800", "#2288FF"])
    }

    @Test func aGlowingSolidCarriesItsGlowAndAPlacedLightHasNoPanel() throws {
        let data = try JSONEncoder().encode(Self.pane())
        let back = try JSONDecoder().decode(LitSolid.self, from: data)
        #expect(back.glow == LitGlow(colorHex: "#FF8800"))
        #expect(LitLight.omni(at: .zero).panel == nil)
    }

    // MARK: A layer's Glow is the light it gives off

    @Test func aLayersFirstGlowThatIsOnIsItsGlow() {
        var layer = Layer(name: "pane", content: .image(ImageRef(id: UUID(), pixelSize: CGSize(width: 4, height: 4))),
                          frame: CGRect(x: 0, y: 0, width: 300, height: 250))
        #expect(layer.solidGlow == nil)
        layer.style.effects = [.glow(GlowEffect(colorHex: "#112233", opacity: 0.5, isOn: false)),
                               .glow(GlowEffect(colorHex: "#FF8800", opacity: 0.75, kind: .inner))]
        let glow = layer.solidGlow
        #expect(glow?.colorHex == "#FF8800")
        #expect(glow?.strength == 0.75)
        #expect(glow?.rim == 1, "an inner glow brightens the rim")
        // Its Size says how far its light reaches.
        #expect(abs((glow?.reach ?? 0) - (1 + Double(GlowEffect.startingSize) * LitGlow.reachPerPoint)) < 1e-9)
        layer.style.effects = [.glow(GlowEffect(colorHex: "#FF8800", opacity: 0))]
        #expect(layer.solidGlow == nil)
    }

    @Test func aBrighterGlowShinesThatManyTimesALitPanel() throws {
        var layer = Layer(name: "spark", content: .image(ImageRef(id: UUID(), pixelSize: CGSize(width: 4, height: 4))),
                          frame: CGRect(x: 0, y: 0, width: 20, height: 20))
        layer.style.effects = [.glow(GlowEffect(colorHex: "#FFB648", opacity: 0.5, brightness: 20))]
        #expect(layer.solidGlow?.strength == 10)
        // A saved file from before has none, and reads as the panel it was.
        let old = try JSONDecoder().decode(GlowEffect.self, from: JSONEncoder().encode(GlowEffect(colorHex: "#FFB648")))
        #expect(old.brightness == nil && old.shownBrightness == 1)
        #expect(GlowEffect(brightness: 500).shownBrightness == GlowEffect.brightnessRange.upperBound)
        // Through an agent's set_effect, and read back.
        let hot = try layer.style.agentChangingEffect(AgentEffectChange(layer: "L", index: 0, brightness: 30)).get()
        #expect(hot.glowEffect(at: 0)?.brightness == 30)
        layer.style = hot
        #expect(AgentDocumentRead.effectSettings(of: layer)?.first?.brightness == 30)
    }

    @Test func aGlowingPieceStandsAsAGlowingSolid() throws {
        let canvas = CGSize(width: 1920, height: 1080)
        let piece = LitStagePiece(name: "p", frame: CGRect(x: 800, y: 500, width: 300, height: 250), lift: 0,
                                  solid: LitStageSolid(mesh: "p", extent: Vec3(1, 0.83, 0.2), tip: 0, swing: 0),
                                  glow: LitGlow(colorHex: "#22CC88"))
        let scene = LitStage.scene(canvas: canvas, light: SceneLight(), setPicture: nil, pieces: [piece], seconds: 0)
        let solid = try #require(scene.solids.first { $0.name == "p" })
        #expect(solid.glow?.colorHex == "#22CC88")
        #expect(scene.glowLights.count == 1)
    }
}
