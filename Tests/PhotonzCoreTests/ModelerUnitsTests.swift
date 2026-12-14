import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// The model's unit and precision (`ModelerUnits.swift`), as SketchUp's
/// Model Info > Units: every readout and panel size speaks the unit, a bare
/// typed number is in it, a number with a unit of its own converts, and the
/// snapping grid follows it.
@Suite("Modeler units and precision")
struct ModelerUnitsTests {

    static func close(_ v: [Double]?, _ x: Double) -> Bool {
        guard let v, v.count == 1 else { return false }
        return Swift.abs(v[0] - x) < 1e-9
    }

    @Test("Each unit reads a length its own way, at its precision")
    func readings() {
        #expect(ModelerUnits(.metres).words(2.5) == "2.5 m")
        #expect(ModelerUnits(.metres).words(1.23456) == "1.235 m")
        #expect(ModelerUnits(.metres, precision: 1).words(1.23456) == "1.2 m")
        #expect(ModelerUnits(.millimetres).words(2.5) == "2500 mm")
        #expect(ModelerUnits(.millimetres).words(0.0004) == "0 mm")
        #expect(ModelerUnits(.centimetres).words(0.123) == "12.3 cm")
        #expect(ModelerUnits(.inches).words(0.0254 * 98.426) == "98.43\"")
        #expect(ModelerUnits(.feetAndInches).words(0.0254 * 98.5) == "8' 2 1/2\"")
        #expect(ModelerUnits(.feetAndInches).words(0.0254 * 6) == "6\"")
        #expect(ModelerUnits(.feetAndInches).words(0.3048 * 12) == "12'")
        #expect(ModelerUnits(.feetAndInches).words(0.0254 * 0.125) == "1/8\"")
        #expect(ModelerUnits(.feetAndInches, precision: 0).words(0.0254 * 98.5) == "8' 3\"")
        #expect(ModelerUnits(.feetAndInches).words(-0.0254 * 18) == "-1' 6\"")
        #expect(ModelerUnits(.feetAndInches).words(0) == "0\"")
    }

    @Test("Several lengths share one mark in metric, each carries its own in inches")
    func groups() {
        #expect(ModelerUnits(.metres).words([2, 1.5], separator: " × ") == "2 × 1.5 m")
        #expect(ModelerUnits(.millimetres).words([2, 1.5], separator: " × ") == "2000 × 1500 mm")
        #expect(ModelerUnits(.inches).words([0.0254 * 5, 0.0254 * 2], separator: " × ") == "5\" × 2\"")
        #expect(ModelerUnits(.feetAndInches).words([0.3048, 0.0254 * 6], separator: " × ") == "1' × 6\"")
    }

    @Test("A bare typed number is in the model's unit; a number with a unit converts")
    func typing() throws {
        let mm = ModelerUnits(.millimetres)
        #expect(mm.values("2500") == [2.5])
        #expect(Self.close(mm.values("2'"), 0.6096))
        #expect(mm.values("1.5m") == [1.5])
        #expect(mm.values("900, 1000") == [0.9, 1.0])
        let ftin = ModelerUnits(.feetAndInches)
        #expect(Self.close(ftin.values("6"), 0.1524))
        #expect(Self.close(ftin.values("8' 2 1/2\""), 0.0254 * 98.5))
        #expect(Self.close(ftin.values("2 1/2"), 0.0254 * 2.5))
        #expect(Self.close(ftin.values("30cm"), 0.3))
        #expect(ModelerUnits(.metres).values("2.5") == [2.5])
        #expect(mm.values("abc") == nil)
        #expect(mm.length("900") == 0.9)
        #expect(mm.length("900, 2") == nil)
    }

    @Test("The snapping grid follows the unit")
    func grid() {
        #expect(ModelerUnits(.metres).grid == 0.25)
        #expect(ModelerUnits(.millimetres).grid == 0.1)
        #expect(ModelerUnits(.feetAndInches).grid == 0.3048)
        var s = ModelerSession(body: ModelerBody())
        #expect(s.grid == 0.25)
        s.units = ModelerUnits(.feetAndInches)
        #expect(s.grid == 0.3048)
        s.units = ModelerUnits(.inches)
        #expect(abs(s.grid - 0.1524) < 1e-12)
    }

    @Test("A size typed while drawing is in the model's unit and the readout speaks it")
    func sessionSpeaksTheUnit() throws {
        var s = ModelerSession(body: ModelerBody())
        s.units = ModelerUnits(.millimetres)
        #expect(s.tool == .rectangle)
        s.press(ModelerSessionTests.ray(down: 0.02, -0.03), at: CGPoint(x: 100, y: 100))
        s.drag(ModelerSessionTests.ray(down: 2.04, 1.53), at: CGPoint(x: 200, y: 160))
        #expect(s.readout == "2000 × 1500 mm")
        for ch in "900,1000" { _ = s.type(ch) }
        let entered = s.enter()
        let steps = try #require(entered)
        guard case .draw(.rectangle(_, let w, let h), _)? = steps.first else {
            Issue.record("no rectangle: \(steps)")
            return
        }
        #expect(abs(abs(w) - 0.9) < 1e-9)
        #expect(abs(abs(h) - 1.0) < 1e-9)
    }

    @Test("The panel's readings speak the unit")
    func panelTexts() {
        let mm = ModelerUnits(.millimetres)
        #expect(ModelerPickFacts.pointText(Vec3(0, 2.6, 4), mm) == "0, 4000, 2600 mm")
        #expect(ModelerPickFacts.areaText(9.96, mm) == "9.96 m²")
        #expect(ModelerPickFacts.areaText(0.3048 * 0.3048 * 20, ModelerUnits(.feetAndInches)) == "20 ft²")
        #expect(ModelerPickFacts.pointText(Vec3(0, 2.6, 4)) == "0, 4, 2.6 m")
    }

    @Test("Precision is kept inside what its unit offers, and its title reads as a step")
    func precision() throws {
        #expect(ModelerUnits(.millimetres, precision: 9).precision == 2)
        #expect(ModelerUnits(.metres, precision: -1).precision == 0)
        #expect(ModelerUnits(.metres).switched(to: .feetAndInches) == ModelerUnits(.feetAndInches, precision: 3))
        #expect(ModelerUnits(.metres).precisionTitle(2) == "0.01 m")
        #expect(ModelerUnits(.millimetres).precisionTitle(0) == "1 mm")
        #expect(ModelerUnits(.inches).precisionTitle(1) == "0.1\"")
        #expect(ModelerUnits(.feetAndInches).precisionTitle(3) == "1/8\"")
        let data = try JSONEncoder().encode(ModelerUnits(.centimetres, precision: 2))
        #expect(try JSONDecoder().decode(ModelerUnits.self, from: data) == ModelerUnits(.centimetres, precision: 2))
        let odd = Data(#"{"unit":"parsec","precision":40}"#.utf8)
        #expect(try JSONDecoder().decode(ModelerUnits.self, from: odd) == ModelerUnits(.metres, precision: 4))
    }

    @Test("The document keeps its unit with the modelling view's settings")
    func keptWithTheView() throws {
        var v = ModelerViewSettings()
        #expect(v.units == ModelerUnits())
        v.units = ModelerUnits(.feetAndInches, precision: 4)
        let back = try JSONDecoder().decode(ModelerViewSettings.self, from: JSONEncoder().encode(v))
        #expect(back.units == ModelerUnits(.feetAndInches, precision: 4))
        let old = try JSONDecoder().decode(ModelerViewSettings.self, from: JSONEncoder().encode(ModelerViewSettings()))
        #expect(old.units == ModelerUnits())
    }

    @Test("The panel's size box reads feet and inches and another unit through the model's units")
    func boxReadsTheUnit() {
        let ftin = ModelerUnits(.feetAndInches)
        let inches: (String) -> CGFloat? = { ftin.length($0).map { CGFloat($0 / 0.0254) } }
        let showing = NumberBox.Showing.number(ftin.number(4))
        #expect(NumberBox.landing(draft: "8' 4\"", showing: showing, canClear: false, floor: nil,
                                  wholeNumbers: false, read: inches) == .land(100))
        let mm = ModelerUnits(.millimetres)
        let inMM: (String) -> CGFloat? = { mm.length($0).map { CGFloat($0 / 0.001) } }
        guard case .land(let v) = NumberBox.landing(draft: "2'", showing: .number("4000"), canClear: false,
                                                    floor: nil, wholeNumbers: false, read: inMM) else {
            Issue.record("2' did not land")
            return
        }
        #expect(Swift.abs(v - 609.6) < 1e-6)
        #expect(NumberBox.landing(draft: "8' 4\"", showing: showing, canClear: false, floor: nil,
                                  wholeNumbers: false) == .putBack)
    }
}
