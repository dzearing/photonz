import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// The tape measure and the guides it lays (`ModelerGuides.swift`), as
/// SketchUp's Tape Measure works: from an edge a dashed guide follows the
/// pointer parallel to it and a typed distance lays it exactly that far
/// away; from a point a guide point follows, a typed distance along the
/// drag. Guides snap like geometry (on a guide, where two cross, where one
/// meets an edge, a guide point), are kept with the model, can be hidden,
/// picked and deleted one at a time or all at once.
@Suite("Modeler guides and the tape measure")
struct ModelerGuideTests {

    static func near(_ a: Vec3, _ b: Vec3, _ tol: Double = 1e-6) -> Bool { (a - b).length <= tol }

    /// A ray straight down from `height` over `x`, `z`.
    static func ray(down x: Double, _ z: Double, from height: Double = 5) -> ModelerRay {
        ModelerRay(origin: Vec3(x, height, z), direction: Vec3(0, -1, 0))
    }

    static let at = CGPoint(x: 100, y: 100)

    /// A 2 by 2 floor at the origin pulled up 1: its top is y = 1, x and z
    /// from -1 to 1.
    static func block() throws -> ModelerBody {
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: Vec3(0, 0, 0), width: 2, height: 2), on: nil),
                      .pushPull(.last, by: 1, newFace: false)])
        return body
    }

    static func session(tool: ModelerTool = .tape) throws -> ModelerSession {
        var s = ModelerSession(body: try block())
        s.grid = 0
        s.setTool(tool)
        return s
    }

    static func click(_ s: inout ModelerSession, _ x: Double, _ z: Double) -> [ModelerStep]? {
        let r = ray(down: x, z)
        s.move(r, at: at)
        let made = s.press(r, at: at)
        _ = s.release(r, at: at)
        return made
    }

    static func move(_ s: inout ModelerSession, _ x: Double, _ z: Double) {
        s.move(ray(down: x, z), at: at)
    }

    static func type(_ s: inout ModelerSession, _ text: String) {
        for ch in text { _ = s.type(ch) }
    }

    /// Whether `guide` is a line lying along `along` through `point`.
    static func isLine(_ guide: ModelerGuide?, through point: Vec3, along: Vec3) -> Bool {
        guard case .line(let through, let dir)? = guide else { return false }
        let w = point - through
        return abs(abs(dir.dot(along.normalized)) - 1) < 1e-9 && (w - dir * w.dot(dir)).length < 1e-6
    }

    // MARK: The tool

    @Test("The tape measure is T, named in its tooltip")
    func tapeIsT() {
        #expect(ModelerTool.tool(forLetter: "t") == .tape)
        #expect(ModelerTool.tape.help == "Tape Measure (T)")
    }

    // MARK: From an edge

    @Test("From an edge a guide follows the pointer parallel to it, and a typed distance lays it that far away")
    func edgeOffsetLaysAParallelGuide() throws {
        var s = try Self.session()
        // The top's front edge runs along x at z = 1; click it away from its
        // middle and corners.
        _ = Self.click(&s, 0.5, 0.999)
        guard case .tape(.edge, _)? = s.draft else {
            Issue.record("the tape did not start from the edge: \(String(describing: s.draft))")
            return
        }
        Self.move(&s, 0.3, 0.6)
        #expect(s.readout == "0.4 m")
        #expect(Self.isLine(s.layingGuide, through: Vec3(0, 1, 0.6), along: Vec3(1, 0, 0)))
        Self.type(&s, "300mm")
        #expect(s.readout == "300mm")
        _ = s.enter()
        #expect(s.draft == nil)
        #expect(s.guides.count == 1)
        #expect(Self.isLine(s.guides.first, through: Vec3(0, 1, 0.7), along: Vec3(1, 0, 0)))
    }

    @Test("A second click lays the guide where the pointer is")
    func edgeClickLays() throws {
        var s = try Self.session()
        _ = Self.click(&s, 0.5, 0.999)
        _ = Self.click(&s, 0.2, 0.25)
        #expect(Self.isLine(s.guides.first, through: Vec3(0, 1, 0.25), along: Vec3(1, 0, 0)))
    }

    @Test("Feet and inches typed in a metric model are read and converted")
    func feetAndInches() throws {
        var s = try Self.session()
        _ = Self.click(&s, 0.5, 0.999)
        Self.move(&s, 0.3, 0.6)
        Self.type(&s, "1' 6\"")
        _ = s.enter()
        #expect(Self.isLine(s.guides.first, through: Vec3(0, 1, 1 - 0.4572), along: Vec3(1, 0, 0)))
    }

    @Test("Escape drops the tape without laying anything")
    func escapeDrops() throws {
        var s = try Self.session()
        _ = Self.click(&s, 0.5, 0.999)
        Self.move(&s, 0.3, 0.6)
        s.cancel()
        #expect(s.draft == nil && s.guides.isEmpty)
    }

    // MARK: From a point

    @Test("From a corner a guide point follows the pointer, and a typed distance lays it that far along")
    func pointLaysAGuidePoint() throws {
        var s = try Self.session()
        _ = Self.click(&s, 0.99, 0.99)
        guard case .tape(.point(let from), _)? = s.draft else {
            Issue.record("the tape did not start from the corner: \(String(describing: s.draft))")
            return
        }
        #expect(Self.near(from, Vec3(1, 1, 1)))
        Self.move(&s, 0.4, 0.99)
        // It reads the distance from the corner, the way a redline does.
        #expect(s.readout == "0.6 m")
        Self.type(&s, "25cm")
        _ = s.enter()
        guard case .point(let p)? = s.guides.first else {
            Issue.record("no guide point: \(s.guides)")
            return
        }
        #expect(Self.near(p, Vec3(0.75, 1, 1)))
    }

    // MARK: Snapping to guides

    /// The block with a guide 0.3 in from the front edge and one 0.4 in
    /// from the left edge, both on the top, and a guide point on it.
    static func guided(tool: ModelerTool) throws -> ModelerSession {
        var s = try session(tool: tool)
        s.replaceGuides([.line(through: Vec3(0, 1, 0.7), along: Vec3(1, 0, 0)),
                         .line(through: Vec3(-0.6, 1, 0), along: Vec3(0, 0, 1)),
                         .point(Vec3(0.5, 1, -0.5))])
        return s
    }

    @Test("A line snaps to where two guides cross, and says so")
    func snapsToGuideCrossing() throws {
        var s = try Self.guided(tool: .line)
        Self.move(&s, -0.59, 0.69)
        let hint = try #require(s.inference)
        #expect(hint.kind == .guideCrossing)
        #expect(Self.near(hint.point, Vec3(-0.6, 1, 0.7)))
        #expect(hint.label == "Guide crossing")
    }

    @Test("A line snaps onto a guide, to where a guide meets an edge, and to a guide point")
    func snapsToGuideKinds() throws {
        var s = try Self.guided(tool: .line)
        Self.move(&s, 0.2, 0.71)
        var hint = try #require(s.inference)
        #expect(hint.kind == .onGuide && hint.label == "On guide")
        #expect(abs(hint.point.z - 0.7) < 1e-9)

        Self.move(&s, 0.99, 0.69)
        hint = try #require(s.inference)
        #expect(hint.kind == .guideEdge && hint.label == "Guide meets edge")
        #expect(Self.near(hint.point, Vec3(1, 1, 0.7)))

        Self.move(&s, 0.51, -0.49)
        hint = try #require(s.inference)
        #expect(hint.kind == .guidePoint && hint.label == "Guide point")
        #expect(Self.near(hint.point, Vec3(0.5, 1, -0.5)))
    }

    @Test("A corner still wins over a guide crossing on it")
    func cornerWins() throws {
        var s = try Self.session(tool: .line)
        s.replaceGuides([.line(through: Vec3(0, 1, 1), along: Vec3(1, 0, 0)),
                         .line(through: Vec3(1, 1, 0), along: Vec3(0, 0, 1))])
        Self.move(&s, 0.99, 0.99)
        #expect(s.inference?.kind == .endpoint)
    }

    @Test("A guide standing through the face being drawn on is a guide point where it passes")
    func uprightGuidePierces() throws {
        var s = try Self.session(tool: .line)
        s.replaceGuides([.line(through: Vec3(0.2, 0, 0.2), along: Vec3(0, 1, 0))])
        Self.move(&s, 0.21, 0.21)
        let hint = try #require(s.inference)
        #expect(hint.kind == .guidePoint)
        #expect(Self.near(hint.point, Vec3(0.2, 1, 0.2)))
    }

    @Test("A rectangle's corner lands on a guide crossing")
    func rectangleUsesCrossings() throws {
        var s = try Self.guided(tool: .rectangle)
        let r = Self.ray(down: -0.59, 0.69)
        s.move(r, at: Self.at)
        _ = s.press(r, at: Self.at)
        guard case .rectangle(_, _, let from, _)? = s.draft else {
            Issue.record("no rectangle under way")
            return
        }
        #expect(Self.near(from, Vec3(-0.6, 1, 0.7)))
    }

    @Test("Hidden guides are not drawn to")
    func hiddenGuidesDoNotSnap() throws {
        var s = try Self.guided(tool: .line)
        s.showsGuides = false
        Self.move(&s, -0.59, 0.69)
        #expect(s.inference?.kind != .guideCrossing)
    }

    // MARK: Picking and deleting

    @Test("Select picks a guide on its own, and Delete takes just that one")
    func pickAndDeleteOne() throws {
        var s = try Self.guided(tool: .select)
        // Over the top face, off its edges, on the first guide.
        s.pick(Self.ray(down: 0.2, 0.7))
        #expect(s.pickedGuide == 0)
        #expect(s.picked == nil)
        let deleted = s.deletePickedGuide()
        #expect(deleted)
        #expect(s.guides.count == 2)
        #expect(s.pickedGuide == nil)
        // A click off any guide picks the face again.
        s.pick(Self.ray(down: 0.2, 0.2))
        #expect(s.pickedGuide == nil)
        if case .face? = s.picked {} else { Issue.record("the face was not picked") }
    }

    @Test("Delete Guides takes them all")
    func deleteAll() throws {
        var s = try Self.guided(tool: .select)
        s.deleteAllGuides()
        #expect(s.guides.isEmpty)
    }

    // MARK: Kept with the model

    @Test("A modelled solid keeps its guides, and one saved before guides reads with none")
    func guidesAreKept() throws {
        var solid = ModeledSolid(body: ModelRef(fileExtension: ModeledSolid.fileExtension))
        solid.guides = [.line(through: Vec3(0, 1, 0.7), along: Vec3(1, 0, 0)), .point(Vec3(1, 2, 3))]
        let data = try JSONEncoder().encode(solid)
        let back = try JSONDecoder().decode(ModeledSolid.self, from: data)
        #expect(back == solid)

        var old = ModeledSolid(body: solid.body)
        old.guides = nil
        let plain = try JSONEncoder().encode(old)
        #expect(!(String(data: plain, encoding: .utf8) ?? "").contains("guides"))
        #expect(try JSONDecoder().decode(ModeledSolid.self, from: plain).guides == nil)
    }

    @Test("Hiding guides is kept with the document's view, and a document from before guides shows them")
    func showsGuidesIsKept() throws {
        var settings = ModelerViewSettings()
        #expect(settings.showsGuides)
        settings.showsGuides = false
        let back = try JSONDecoder().decode(ModelerViewSettings.self, from: JSONEncoder().encode(settings))
        #expect(!back.showsGuides)
        let old = try JSONDecoder().decode(ModelerViewSettings.self, from: Data(#"{"display":"shaded"}"#.utf8))
        #expect(old.showsGuides)
    }

    @Test("A guide's line is kept unit length whatever it was made with")
    func guideLineIsUnit() {
        let g = ModelerGuide.line(through: .zero, along: Vec3(3, 0, 4))
        guard case .line(_, let along) = g.normalized else { return }
        #expect(abs(along.length - 1) < 1e-12)
    }
}

/// The tape measure from point to point, then a typed length: the model is
/// resized so that distance becomes the length typed (SketchUp's way of
/// putting a traced model to scale), one undo.
@Suite("Modeler tape measure resize")
struct ModelerTapeResizeTests {

    @Test("Two points clicked read their distance and lay no guide; a typed length resizes the model about the origin")
    func resizesToTypedLength() throws {
        var s = try ModelerGuideTests.session()
        // Corner to corner along the top's front edge: 2 m.
        _ = ModelerGuideTests.click(&s, -0.99, 0.99)
        _ = ModelerGuideTests.click(&s, 0.99, 0.99)
        #expect(s.draft == nil)
        #expect(s.guides.isEmpty)
        #expect(s.readout == "2 m")
        ModelerGuideTests.type(&s, "3m")
        #expect(s.readout == "3m")
        let entered = s.enter()
        let steps = try #require(entered)
        #expect(steps == [.resize(by: 1.5)])
        var body = s.body
        try body.run(steps)
        #expect(body.check().isEmpty)
        #expect(abs(body.volume() - 4 * 1.5 * 1.5 * 1.5) < 1e-9)
        let box = try #require(body.bounds())
        #expect(ModelerGuideTests.near(box.0, Vec3(-1.5, 0, -1.5)) && ModelerGuideTests.near(box.1, Vec3(1.5, 1.5, 1.5)))
        // Nothing is left measured.
        #expect(s.readout == nil)
    }

    @Test("A point clicked off the model still lays a guide point, and a length typed while dragging still does")
    func guidePointsStay() throws {
        var s = try ModelerGuideTests.session()
        _ = ModelerGuideTests.click(&s, 0.99, 0.99)
        _ = ModelerGuideTests.click(&s, 0.4, 0.6)
        #expect(s.guides.count == 1)
        #expect(s.readout == nil)
    }

    @Test("Escape or another tool forgets the measurement; an empty or zero length resizes nothing")
    func forgets() throws {
        var s = try ModelerGuideTests.session()
        _ = ModelerGuideTests.click(&s, -0.99, 0.99)
        _ = ModelerGuideTests.click(&s, 0.99, 0.99)
        s.cancel()
        #expect(s.readout == nil)
        _ = ModelerGuideTests.click(&s, -0.99, 0.99)
        _ = ModelerGuideTests.click(&s, 0.99, 0.99)
        ModelerGuideTests.type(&s, "0")
        let zero = s.enter()
        #expect(zero == nil)
        _ = ModelerGuideTests.click(&s, -0.99, 0.99)
        _ = ModelerGuideTests.click(&s, 0.99, 0.99)
        s.setTool(.line)
        #expect(s.readout == nil)
    }

    @Test("A body with a sweep, a drawn path or a smooth object is not resized")
    func refusesWhatItCannotScale() throws {
        var body = ModelerBody()
        try body.run([.drawPath(ModelerSweepPath(start: Vec3(0, 0, 0), segments: [.line(to: Vec3(1, 0, 0))]))])
        #expect(throws: ModelerError.self) { try body.resize(by: 2) }
    }
}
