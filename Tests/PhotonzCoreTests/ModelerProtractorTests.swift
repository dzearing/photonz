import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// The protractor (`ModelerProtractor.swift`), as SketchUp's works: click a
/// centre on a face or the ground, click a base direction (it snaps to the
/// axes and to edges like a line does), then an angled guide swings round
/// the centre in 15 degree steps; type an angle (45) or a slope (1:2) and
/// Return lays the guide through the centre at exactly that angle. The
/// angle reading and the 15 degree steps are shared with the rotate tool
/// (`ModelerAngle`).
@Suite("Modeler protractor")
struct ModelerProtractorTests {

    static func near(_ a: Double, _ b: Double, _ tol: Double = 1e-9) -> Bool { abs(a - b) <= tol }

    static func session(tool: ModelerTool = .protractor) throws -> ModelerSession {
        var s = ModelerSession(body: try ModelerGuideTests.block())
        s.grid = 0
        s.setTool(tool)
        return s
    }

    /// The angle in degrees `guide` makes with +x, in the ground's plane,
    /// measured toward -z (anticlockwise seen from above, y up).
    static func degrees(of guide: ModelerGuide?) -> Double? {
        guard case .line(_, let along)? = guide else { return nil }
        return atan2(-along.z, along.x) * 180 / .pi
    }

    // MARK: Reading an angle

    @Test("An angle is typed in degrees, with or without the sign, or as a slope")
    func readsAngles() {
        #expect(ModelerAngle.degrees("45") == 45)
        #expect(ModelerAngle.degrees("45°") == 45)
        #expect(ModelerAngle.degrees("-30") == -30)
        #expect(ModelerAngle.degrees("22.5") == 22.5)
        #expect(ModelerAngle.degrees("22,5") == 22.5)
        // A slope is rise : run, as a roof pitch is.
        #expect(Self.near(ModelerAngle.degrees("1:2") ?? 0, atan(0.5) * 180 / .pi))
        #expect(Self.near(ModelerAngle.degrees("1:1") ?? 0, 45))
        #expect(Self.near(ModelerAngle.degrees("-1:2") ?? 0, -atan(0.5) * 180 / .pi))
        #expect(ModelerAngle.degrees("") == nil)
        #expect(ModelerAngle.degrees("abc") == nil)
        #expect(ModelerAngle.degrees("1:0") == nil)
        #expect(ModelerAngle.degrees("1:2:3") == nil)
    }

    @Test("A dragged angle keeps to 15 degree steps")
    func snapsTo15() {
        #expect(ModelerAngle.snapped(44) == 45)
        #expect(ModelerAngle.snapped(52) == 45)
        #expect(ModelerAngle.snapped(53) == 60)
        #expect(ModelerAngle.snapped(-8) == -15)
        #expect(ModelerAngle.snapped(7) == 0)
    }

    @Test("An angle reads as degrees with at most one decimal")
    func words() {
        #expect(ModelerAngle.words(45) == "45°")
        #expect(ModelerAngle.words(26.565) == "26.6°")
        #expect(ModelerAngle.words(-30) == "30°")
        #expect(ModelerAngle.words(0) == "0°")
    }

    // MARK: The tool

    @Test("The protractor is D, named in its tooltip, after the tape measure")
    func toolKey() {
        #expect(ModelerTool.tool(forLetter: "d") == .protractor)
        #expect(ModelerTool.protractor.help == "Protractor (D)")
        let all = ModelerTool.allCases
        #expect(all.firstIndex(of: .protractor) == (all.firstIndex(of: .tape) ?? 0) + 1)
        // D is never part of a typed size.
        #expect(!ModelerSession.sizeCharacters.contains("d"))
    }

    // MARK: Laying an angled guide

    @Test("Centre, base along an axis, then a typed angle lays a guide through the centre at that angle")
    func typedAngleLaysAGuide() throws {
        var s = try Self.session()
        // The centre on the top's middle, the base along red (+x).
        _ = ModelerGuideTests.click(&s, 0.001, 0.001)
        guard case .protractor(_, let centre, nil, _)? = s.draft else {
            Issue.record("no protractor under way: \(String(describing: s.draft))")
            return
        }
        #expect((centre - Vec3(0.001, 1, 0.001)).length < 1e-6)
        _ = ModelerGuideTests.click(&s, 0.6, 0.003)
        guard case .protractor(_, _, let base?, _)? = s.draft else {
            Issue.record("no base was set: \(String(describing: s.draft))")
            return
        }
        #expect((base - Vec3(1, 0, 0)).length < 1e-9)
        // Swing it up toward -z (anticlockwise from above): it reads 30°.
        ModelerGuideTests.move(&s, 0.5, -0.29)
        #expect(s.readout == "30°")
        #expect(Self.near(Self.degrees(of: s.layingGuide) ?? 0, 30))
        ModelerGuideTests.type(&s, "40")
        #expect(s.readout == "40")
        _ = s.enter()
        #expect(s.draft == nil)
        #expect(s.guides.count == 1)
        #expect(Self.near(Self.degrees(of: s.guides.first) ?? 0, 40))
        guard case .line(let through, _)? = s.guides.first else { return }
        #expect((through - Vec3(0.001, 1, 0.001)).length < 1e-6)
    }

    @Test("A typed angle goes the way the pointer swung; a minus sign turns it back")
    func typedAngleKeepsTheSide() throws {
        var s = try Self.session()
        _ = ModelerGuideTests.click(&s, 0.001, 0.001)
        _ = ModelerGuideTests.click(&s, 0.6, 0.003)
        // Swung clockwise (toward +z).
        ModelerGuideTests.move(&s, 0.5, 0.3)
        ModelerGuideTests.type(&s, "45")
        _ = s.enter()
        #expect(Self.near(Self.degrees(of: s.guides.first) ?? 0, -45))
    }

    @Test("A slope typed as rise:run lays a guide at that pitch")
    func slope() throws {
        var s = try Self.session()
        _ = ModelerGuideTests.click(&s, 0.001, 0.001)
        _ = ModelerGuideTests.click(&s, 0.6, 0.003)
        ModelerGuideTests.move(&s, 0.5, -0.2)
        ModelerGuideTests.type(&s, "1:2")
        _ = s.enter()
        #expect(Self.near(Self.degrees(of: s.guides.first) ?? 0, atan(0.5) * 180 / .pi, 1e-6))
    }

    @Test("Swinging free keeps to 15 degree steps, and a click lays the guide there")
    func clickLaysAtTheStep() throws {
        var s = try Self.session()
        _ = ModelerGuideTests.click(&s, 0.001, 0.001)
        _ = ModelerGuideTests.click(&s, 0.6, 0.003)
        // 50 degrees up from red: the nearest step is 45.
        let a = 50 * Double.pi / 180
        _ = ModelerGuideTests.click(&s, 0.5 * cos(a), -0.5 * sin(a))
        #expect(s.guides.count == 1)
        #expect(Self.near(Self.degrees(of: s.guides.first) ?? 0, 45))
    }

    @Test("The base can be dragged out from the centre, then a click lays the guide")
    func dragTheBase() throws {
        var s = try Self.session()
        let at = ModelerGuideTests.at
        let far = CGPoint(x: at.x + 40, y: at.y)
        s.move(ModelerGuideTests.ray(down: 0.001, 0.001), at: at)
        _ = s.press(ModelerGuideTests.ray(down: 0.001, 0.001), at: at)
        s.drag(ModelerGuideTests.ray(down: 0.002, 0.6), at: far)
        _ = s.release(ModelerGuideTests.ray(down: 0.002, 0.6), at: far)
        guard case .protractor(_, _, let base?, _)? = s.draft else {
            Issue.record("the drag set no base: \(String(describing: s.draft))")
            return
        }
        // Down blue on screen here is +z on the top.
        #expect((base - Vec3(0, 0, 1)).length < 1e-9)
        _ = ModelerGuideTests.click(&s, 0.5, 0.5)
        #expect(s.guides.count == 1)
    }

    @Test("Return before the base is set lays nothing and keeps the protractor in hand")
    func enterBeforeBase() throws {
        var s = try Self.session()
        _ = ModelerGuideTests.click(&s, 0.001, 0.001)
        ModelerGuideTests.type(&s, "45")
        _ = s.enter()
        #expect(s.guides.isEmpty)
        #expect(s.tool == .protractor)
    }

    @Test("The guide snaps exactly onto a corner it swings to, off the 15 degree steps")
    func snapsToACorner() throws {
        var s = try Self.session()
        // Centre at the top's front left corner (-1, 1, 1), base along red.
        _ = ModelerGuideTests.click(&s, -0.99, 0.99)
        _ = ModelerGuideTests.click(&s, -0.2, 0.998)
        // The back right corner (1, 1, -1) is at 45 degrees; the middle of
        // the right edge (1, 1, 0) is at atan(1/2), no 15 degree step.
        ModelerGuideTests.move(&s, 0.995, 0.005)
        #expect(s.inference?.kind == .midpoint)
        #expect(Self.near(Self.degrees(of: s.layingGuide) ?? 0, atan(0.5) * 180 / .pi, 1e-6))
    }

    @Test("An arrow key turns the protractor to stand across that axis before the base is set")
    func arrowTurnsThePlane() throws {
        var s = try Self.session()
        _ = ModelerGuideTests.click(&s, 0.001, 0.001)
        let held = s.lockAxis(.red)
        #expect(held)
        guard case .protractor(let plane, _, nil, _)? = s.draft else {
            Issue.record("no protractor: \(String(describing: s.draft))")
            return
        }
        #expect(abs(abs(plane.normal.x) - 1) < 1e-9)
    }

    @Test("The dial is ticks every 15 degrees round the centre, in the protractor's plane")
    func dial() {
        let ticks = ModelerProtractor.dial(centre: .zero, plane: .ground, base: Vec3(1, 0, 0), radius: 1)
        #expect(ticks.count == 24)
        for tick in ticks {
            #expect(tick.count == 2)
            for p in tick { #expect(abs(p.y) < 1e-12) }
        }
    }

    @Test("Laying a guide with the protractor is kept with the model like a tape measure's")
    func keptLikeTape() throws {
        var s = try Self.session()
        _ = ModelerGuideTests.click(&s, 0.001, 0.001)
        _ = ModelerGuideTests.click(&s, 0.6, 0.003)
        ModelerGuideTests.move(&s, 0.5, -0.3)
        _ = s.enter()
        #expect(s.guides.count == 1)
        // A line snaps onto it afterwards.
        s.setTool(.line)
        let a = 30 * Double.pi / 180
        ModelerGuideTests.move(&s, 0.6 * cos(a) + 0.005, -0.6 * sin(a))
        #expect(s.inference?.kind == .onGuide)
    }
}
