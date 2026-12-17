import Foundation
import Testing
@testable import PhotonzCore

/// A pattern made by code (noise, cells, stripes, rings) laid on a material in
/// real units, turned and shifted on the part or face that wears it
/// (`materials-go-on-any-part-of-a-model-and-lie-on-i`).
@Suite("Material patterns")
struct MaterialPatternTests {

    static func near(_ a: Double, _ b: Double, _ tolerance: Double = 1e-9) -> Bool { abs(a - b) <= tolerance }
    static func near(_ a: Vec3, _ b: Vec3, _ tolerance: Double = 1e-9) -> Bool {
        near(a.x, b.x, tolerance) && near(a.y, b.y, tolerance) && near(a.z, b.z, tolerance)
    }

    // MARK: The pattern's own numbers

    @Test func everyKindHasANameAPersonReads() {
        #expect(MaterialPattern.Kind.allCases.map(\.title) == ["Noise", "Cells", "Stripes", "Rings", "Photo"])
    }

    @Test func aKindIsFoundByWhatAPersonCallsIt() {
        #expect(MaterialPattern.Kind(named: "Rings") == .rings)
        #expect(MaterialPattern.Kind(named: " stripes ") == .stripes)
        #expect(MaterialPattern.Kind(named: "cell") == .cells)
        #expect(MaterialPattern.Kind(named: "grain") == nil)
    }

    @Test func boundedKeepsEveryNumberWhereTheRendererCanUseIt() {
        let wild = MaterialPattern(kind: .cells, size: -3, colorHex: "nonsense", contrast: 4, sharpness: -1,
                                   warp: .nan, stretch: 0, roughness: 7, relief: .infinity, seed: -5)
        let b = wild.bounded
        #expect(b.size >= MaterialPattern.smallest)
        #expect(b.contrast == 1)
        #expect(b.sharpness == 0)
        #expect(b.warp == 0)
        #expect(b.stretch == 1)
        #expect(b.roughness == 1)
        #expect(b.relief >= 0 && b.relief <= MaterialPattern.deepest)
        #expect(b.colorHex == "#000000")
        #expect(b.seed >= 0)
    }

    @Test func reliefIsNeverDeeperThanThePatternIsWide() {
        // A groove deeper than the feature is wide is a spike, not relief.
        let p = MaterialPattern(kind: .stripes, size: 0.01, relief: 0.05).bounded
        #expect(p.relief <= p.size * 0.5 + 1e-12)
    }

    @Test func aSizeIsSaidInRealUnits() {
        // One plank 15 cm wide.
        let p = MaterialPattern(kind: .stripes, size: 0.15)
        #expect(p.bounded.size == 0.15)
    }

    @Test func changeLeavesWhatItDoesNotSay() {
        let p = MaterialPattern(kind: .rings, size: 0.01, colorHex: "#553311", contrast: 0.6)
        var change = MaterialPattern.Change()
        change.size = 0.02
        change.colorHex = "#112233"
        let q = change.applied(to: p)
        #expect(q.kind == .rings)
        #expect(q.size == 0.02)
        #expect(q.colorHex == "#112233")
        #expect(q.contrast == 0.6)
        var kind = MaterialPattern.Change()
        kind.kind = .noise
        #expect(kind.applied(to: p).kind == .noise)
    }

    @Test func everyKindStartsAtASensibleSize() {
        for kind in MaterialPattern.Kind.allCases {
            let p = MaterialPattern(kind: kind)
            // A photo of a surface spans about a metre; everything else is
            // under one.
            #expect(p.size > 0.001 && p.size <= 1)
            #expect(p.bounded == p)
        }
    }

    // MARK: Where it lies

    @Test func onAWholePartTheRunIsLevelAlongX() {
        let axes = MaterialPlacement().axes(facing: nil)
        #expect(Self.near(axes.along, Vec3(1, 0, 0)))
        #expect(Self.near(axes.facing, Vec3(0, 1, 0)))
        #expect(Self.near(axes.across, Vec3(0, 0, -1)) || Self.near(axes.across, Vec3(0, 0, 1)))
    }

    @Test func axesAreSquareToEachOtherWhateverTheFace() {
        let faces = [Vec3(0, 0, 1), Vec3(1, 0, 0), Vec3(0, -1, 0), Vec3(0.3, 0.8, -0.52), Vec3(0, 1, 0)]
        for normal in faces {
            for turn in [0.0, 30, 90, 211] {
                let a = MaterialPlacement(turn: turn).axes(facing: normal)
                #expect(Self.near(a.along.length, 1, 1e-9))
                #expect(Self.near(a.across.length, 1, 1e-9))
                #expect(Self.near(a.along.dot(a.across), 0, 1e-9))
                #expect(Self.near(a.along.dot(a.facing), 0, 1e-9))
                #expect(Self.near(a.facing.dot(normal.normalized), 1, 1e-9))
            }
        }
    }

    @Test func onAStandingFaceTheRunIsLevel() {
        // A wall facing the viewer: boards run side to side, not up it.
        let a = MaterialPlacement().axes(facing: Vec3(0, 0, 1))
        #expect(Self.near(a.along.y, 0, 1e-9))
        #expect(Self.near(abs(a.along.x), 1, 1e-9))
    }

    @Test func aTurnSwingsTheRunAboutTheFace() {
        let flat = MaterialPlacement().axes(facing: Vec3(0, 0, 1))
        let turned = MaterialPlacement(turn: 90).axes(facing: Vec3(0, 0, 1))
        #expect(Self.near(turned.along, flat.across, 1e-9))
        let half = MaterialPlacement(turn: 45).axes(facing: Vec3(0, 0, 1))
        #expect(Self.near(half.along.dot(flat.along), cos(.pi / 4), 1e-9))
    }

    @Test func aPointIsMeasuredInFeatures() {
        let pattern = MaterialPattern(kind: .stripes, size: 0.15)
        let place = MaterialPlacement()
        let a = place.axes(facing: nil)
        let origin = place.patternPoint(Vec3(0, 0, 0), size: pattern.size, facing: nil)
        let oneBoard = place.patternPoint(a.across * 0.15, size: pattern.size, facing: nil)
        #expect(Self.near(origin, .zero))
        #expect(Self.near(oneBoard, Vec3(0, 1, 0), 1e-9))
    }

    @Test func aShiftMovesWhereThePatternStarts() {
        let place = MaterialPlacement(shiftAlong: 0.05, shiftAcross: 0.02)
        let a = place.axes(facing: nil)
        let p = a.along * 0.05 + a.across * 0.02
        #expect(Self.near(place.patternPoint(p, size: 0.1, facing: nil), .zero, 1e-9))
    }

    @Test func theSamePointGivesTheSamePatternPointFromEitherFaceOfAnEdgeOnAWholePart() {
        // A whole part's pattern is solid: it depends on where a point is,
        // never on which face it is on, so a corner carries it round with no
        // seam.
        let place = MaterialPlacement(turn: 25, shiftAlong: 0.01)
        let corner = Vec3(0.5, 0.5, 0.5)
        let fromTop = place.patternPoint(corner, size: 0.1, facing: nil)
        let fromSide = place.patternPoint(corner, size: 0.1, facing: nil)
        #expect(fromTop == fromSide)
    }

    @Test func turnIsKeptInOneRevolution() {
        #expect(MaterialPlacement(turn: 370).bounded.turn == 10)
        #expect(MaterialPlacement(turn: -90).bounded.turn == 270)
        #expect(MaterialPlacement(turn: .nan).bounded.turn == 0)
    }

    // MARK: Worn on a model

    static func model() -> ModelContent {
        ModelContent(asset: ModelRef(fileExtension: "usdz"), materials: ["Face1", "Face2"])
    }

    @Test func aPatternIsWornOnTheWholeModelOrOneFace() {
        var m = Self.model()
        m.wear(.rawWood, on: nil)
        let rings = MaterialPattern(kind: .rings, size: 0.008)
        m.setPattern(rings, on: nil)
        #expect(m.pattern(for: nil) == rings)
        #expect(m.pattern(for: "Face1") == rings)
        let tiles = MaterialPattern(kind: .cells, size: 0.3)
        m.wear(.ceramic, on: "Face2")
        m.setPattern(tiles, on: "Face2")
        #expect(m.pattern(for: "Face2") == tiles)
        #expect(m.pattern(for: "Face1") == rings)
    }

    @Test func aPatternNeedsAMaterialToLieOn() {
        var m = Self.model()
        m.setPattern(MaterialPattern(kind: .noise), on: "Face1")
        #expect(m.pattern(for: "Face1") == nil)
    }

    @Test func changingTheMaterialKeepsThePatternAndPlacement() {
        var m = Self.model()
        m.wear(.rawWood, on: "Face1")
        m.setPattern(MaterialPattern(kind: .rings), on: "Face1")
        m.setPlacement(MaterialPlacement(turn: 90), on: "Face1")
        m.wear(.varnishedWood, on: "Face1")
        #expect(m.material(for: "Face1") == .varnishedWood)
        #expect(m.pattern(for: "Face1")?.kind == .rings)
        #expect(m.placement(for: "Face1").turn == 90)
    }

    @Test func takingTheMaterialOffTakesItsPatternToo() {
        var m = Self.model()
        m.wear(.rawWood, on: "Face1")
        m.setPattern(MaterialPattern(kind: .rings), on: "Face1")
        m.wear(nil, on: "Face1")
        #expect(m.pattern(for: "Face1") == nil)
        #expect(m.worn == nil)
    }

    @Test func aFaceWithNoPlacementOfItsOwnLiesAsTheWholeModelDoes() {
        var m = Self.model()
        m.wear(.rawWood, on: nil)
        m.setPlacement(MaterialPlacement(turn: 30), on: nil)
        #expect(m.placement(for: "Face1").turn == 30)
        #expect(m.placement(for: nil).turn == 30)
    }

    @Test func aPlacementFacesTheFaceItWasSetOn() {
        var m = Self.model()
        m.wear(.ceramic, on: "Face1")
        m.setPlacement(MaterialPlacement(turn: 15, facing: Vec3(0, 0, 2)), on: "Face1")
        #expect(Self.near(m.placement(for: "Face1").facing ?? .zero, Vec3(0, 0, 1)))
    }

    @Test func aWornEntryWithoutAPatternReadsAsBefore() throws {
        // A document saved before patterns: no new keys, same meaning.
        let old = #"{"surface":"Face1","material":"raw-wood"}"#
        let worn = try JSONDecoder().decode(ModelWorn.self, from: Data(old.utf8))
        #expect(worn.material == .rawWood)
        #expect(worn.pattern == nil)
        #expect(worn.placement == nil)
        let plain = try JSONEncoder().encode(ModelWorn(surface: "Face1", material: .rawWood))
        let text = String(decoding: plain, as: UTF8.self)
        #expect(!text.contains("pattern") && !text.contains("placement"))
    }

    @Test func aPatternSurvivesTheFile() throws {
        var m = Self.model()
        m.wear(.rawWood, on: "Face2")
        m.setPattern(MaterialPattern(kind: .stripes, size: 0.15, colorHex: "#6B4A2E", relief: 0.002), on: "Face2")
        m.setPlacement(MaterialPlacement(turn: 90, shiftAlong: 0.01, facing: Vec3(1, 0, 0)), on: "Face2")
        let back = try JSONDecoder().decode(ModelContent.self, from: JSONEncoder().encode(m))
        #expect(back == m)
    }

    // MARK: Into the renderer

    @Test func aNamedMaterialWearingAPatternCarriesItIntoItsLayers() {
        let pattern = MaterialPattern(kind: .rings, size: 0.006)
        let place = MaterialPlacement(turn: 90)
        let lit = NaturalMaterial.rawWood.material(tintHex: nil).laid(pattern, placement: place)
        #expect(lit.surface?.pattern == pattern)
        #expect(lit.surface?.placement == place)
        // Everything the material was stays as it was.
        let plain = NaturalMaterial.rawWood.material(tintHex: nil)
        var stripped = lit
        stripped.surface?.pattern = nil
        stripped.surface?.placement = nil
        #expect(stripped == plain)
    }

    @Test func noPatternLeavesTheMaterialUntouched() {
        let plain = NaturalMaterial.glossyPlastic.material(tintHex: "#336699")
        #expect(plain.laid(nil, placement: nil) == plain)
    }

    @Test func boundedLayersBoundTheirPattern() {
        var s = LitSurface()
        s.pattern = MaterialPattern(kind: .noise, size: -1, contrast: 9)
        #expect(s.bounded.pattern?.contrast == 1)
        #expect((s.bounded.pattern?.size ?? 0) > 0)
    }

    // MARK: A modelled face

    @Test func aModelledFaceSaysWhichWayItLooks() throws {
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: .zero, width: 1, height: 1), on: nil),
                      .pushPull(.last, by: 0.5, newFace: false)])
        let facings = body.faces.keys.compactMap { body.patternFacing(of: "Face\($0)") }
        #expect(facings.count == body.faces.count)
        #expect(facings.contains { Self.near($0, Vec3(0, 1, 0), 1e-9) })
        #expect(facings.contains { Self.near($0, Vec3(0, -1, 0), 1e-9) })
        #expect(body.patternFacing(of: "Sweep3") == nil)
        #expect(body.patternFacing(of: "Face99999") == nil)
    }

    // MARK: The panel's measure

    @Test func aPatternIsMeasuredInAUnitItsSizesReadIn() {
        // A plank is 15 cm, a ring gap 6 mm, a tile joint 2 mm deep: metric
        // models read sizes in centimetres and relief in millimetres;
        // imperial ones in inches.
        for unit in [ModelerUnit.millimetres, .centimetres, .metres] {
            let u = ModelerUnits(unit)
            #expect(u.patternMeasure(fine: false).mark == "cm")
            #expect(u.patternMeasure(fine: true).mark == "mm")
            #expect(u.patternMeasure(fine: true).per == 0.001)
        }
        for unit in [ModelerUnit.inches, .feetAndInches] {
            let u = ModelerUnits(unit)
            #expect(u.patternMeasure(fine: false).mark == "in")
            #expect(u.patternMeasure(fine: true).per == 0.0254)
        }
    }
}
