import Foundation
import Testing
@testable import PhotonzCore

/// The way into 3D modelling from a picture (`ModelerDoor`), and where its
/// entry sits on the picture's tool bar (`pages/modeler.html`, Getting in and
/// out).
@Suite("Modeler door")
struct ModelerDoorTests {

    // MARK: The bar

    @Test("With the 3D entry on, it is its own family after Fill and before the Hand")
    func theEntrySitsBeforeTheHand() {
        let bar = ToolBarLayout.bar(withFrame: true, withLens: true, withPen: true,
                                    withComponent: true, withHand: true, withBrush: true, withModel: true)
        #expect(bar.families.suffix(3) == [[.tool(.fill)], [.model], [.tool(.hand)]])
        #expect(bar.entries.filter { $0 == .model }.count == 1)
    }

    @Test("Without the Hand it is the last family")
    func lastWithoutTheHand() {
        let bar = ToolBarLayout.bar(withFrame: false, withModel: true)
        #expect(bar.families.last == [.model])
    }

    @Test("With the 3D entry off, the bar is exactly what it was")
    func offChangesNothing() {
        let on = ToolBarLayout.bar(withFrame: true, withLens: true, withPen: true,
                                   withComponent: true, withHand: true, withBrush: true, withModel: true)
        let off = ToolBarLayout.bar(withFrame: true, withLens: true, withPen: true,
                                    withComponent: true, withHand: true, withBrush: true)
        #expect(!off.entries.contains(.model))
        #expect(on.families.filter { $0 != [.model] } == off.families)
    }

    @Test("No tool moves for it: every slot keeps its place among the others")
    func noToolMoves() {
        let on = ToolBarLayout.bar(withFrame: true, withPen: true, withHand: true, withModel: true)
        let off = ToolBarLayout.bar(withFrame: true, withPen: true, withHand: true)
        #expect(on.entries.filter { $0 != .model } == off.entries)
    }

    @Test("Edit > Tools lists canvas tools only: the 3D entry is not one of them")
    func notInTheToolsMenu() {
        let bar = ToolBarLayout.bar(withFrame: true, withHand: true, withModel: true)
        let off = ToolBarLayout.bar(withFrame: true, withHand: true)
        #expect(ToolMenu.tools(bar, bounds: [.crop]) == ToolMenu.tools(off, bounds: [.crop]))
    }

    @Test("A narrow bar folds the 3D entry under More like any slot, and keeps it when it fits")
    func foldsLikeAnySlot() {
        let bar = ToolBarLayout.bar(withFrame: false, withHand: true, withModel: true)
        let all = ToolBarFold(bar, front: bar.families)
        #expect(all.shownEntries.contains(.model))
        #expect(all.folded.isEmpty)
        let front = Array(bar.families.prefix(2))
        let narrow = ToolBarFold(bar, front: front)
        #expect(narrow.folded.contains(.model))
        #expect(!narrow.shownEntries.contains(.model))
    }

    // MARK: Words

    @Test("The entry, the chip and the layer say 3D Layer, inside the chrome's budget")
    func words() {
        #expect(ModelerDoor.title == "3D Layer")
        #expect(ModelerDoor.chipTitle == "3D Layer")
        #expect(ModelerDoor.layerName == "3D Layer")
        #expect(ModelerDoor.title.count <= 30)
        #expect(ModelerDoor.detail.count <= 30)
        #expect(!ModelerDoor.detail.contains("\u{2014}"))
        #expect(!ModelerDoor.symbol.isEmpty)
    }

    // MARK: Stepping in

    @Test("A double click steps into a modelled solid, never into a model brought from a file")
    func stepsIntoModelledSolidsOnly() {
        var modelled = ModelContent(asset: ModelRef(fileExtension: "usdz"))
        modelled.modeled = ModeledSolid(body: ModelRef(fileExtension: ModeledSolid.fileExtension))
        #expect(ModelerDoor.stepsIn(model: modelled))
        #expect(!ModelerDoor.stepsIn(model: ModelContent(asset: ModelRef(fileExtension: "usdz"))))
        #expect(!ModelerDoor.stepsIn(model: nil))
    }

    @Test("The 3D entry opens the picked modelled solid, else a new model")
    func whatTheEntryOpens() {
        var modelled = ModelContent(asset: ModelRef(fileExtension: "usdz"))
        modelled.modeled = ModeledSolid(body: ModelRef(fileExtension: ModeledSolid.fileExtension))
        #expect(ModelerDoor.opens(picked: modelled) == .pickedModel)
        #expect(ModelerDoor.opens(picked: ModelContent(asset: ModelRef(fileExtension: "usdz"))) == .newModel)
        #expect(ModelerDoor.opens(picked: nil) == .newModel)
    }

    // MARK: What is in hand

    private static func body(_ steps: [ModelerStep]) throws -> ModelerBody {
        var body = ModelerBody()
        try body.run(steps)
        return body
    }

    /// A sculpt as it is once a brush has been over it.
    private static func brushed(_ body: ModelerBody) -> ModelerBody {
        var body = body
        for id in (body.sculpts ?? [:]).keys { body.sculpts?[id]?.strokes = 1 }
        return body
    }

    @Test("Clay and a skeleton open again on the tools Done was pressed with")
    func comesBackToItsTools() throws {
        var balls = SculptDesk(), grab = SculptDesk()
        balls.take(.balls)
        grab.take(.grab)
        grab.settings.size = 222
        let clay = try Self.body(ModelerStart.clay.steps), skeleton = try Self.body(ModelerStart.skeleton.steps)
        #expect(ModelerDoor.sculpting(skeleton, left: balls)?.tool == .balls)
        #expect(ModelerDoor.sculpting(clay, left: grab) == grab)
        // Stroked since: the balls are gone, so a brush.
        #expect(ModelerDoor.sculpting(Self.brushed(skeleton), left: balls)?.tool.brush != nil)
    }

    @Test("A sculpt with nothing kept opens on a brush, a drawn skeleton on its balls")
    func withNothingKept() throws {
        let clay = try Self.body(ModelerStart.clay.steps), cloth = try Self.body(ModelerStartShape.cloth.steps())
        let figure = try Self.body([.sculpt(.skeleton([SculptBall(center: Vec3(0, 1, 0), radius: 0.4),
                                                       SculptBall(center: Vec3(0, 1.7, 0), radius: 0.3, parent: 0)],
                                                      mirror: false, detail: nil, on: nil))])
        #expect(ModelerDoor.sculpting(clay)?.tool.brush != nil)
        #expect(ModelerDoor.sculpting(cloth)?.tool.brush != nil)
        #expect(ModelerDoor.sculpting(figure)?.tool == .balls)
        #expect(ModelerDoor.sculpting(Self.brushed(figure))?.tool.brush != nil)
    }

    @Test("Hard shapes open on the modelling tools, and so does a mix not left sculpting")
    func hardShapes() throws {
        let box = try Self.body(ModelerStartShape.box.steps())
        let both = try Self.body(ModelerStartShape.box.steps() + ModelerStart.clay.steps)
        #expect(ModelerDoor.sculpting(box) == nil && ModelerDoor.sculpting(box, left: SculptDesk()) == nil)
        #expect(ModelerDoor.sculpting(ModelerBody()) == nil)
        #expect(ModelerDoor.sculpting(both) == nil)
        #expect(ModelerDoor.sculpting(both, left: SculptDesk()) != nil)
    }

    @Test("The tools it was left with are kept with the document, and an older or a newer file still opens")
    func keptWithTheDocument() throws {
        let id = UUID()
        var desk = SculptDesk(), settings = ModelerViewSettings()
        desk.take(.crease)
        desk.settings.size = 77
        settings.setSculptDesk(nil, for: id)
        #expect(settings.views.isEmpty)
        settings.setCamera(.start, for: id)
        let before = try JSONEncoder().encode(settings)
        #expect(!String(decoding: before, as: UTF8.self).contains("desk"))
        settings.setSculptDesk(desk, for: id)
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(ModelerViewSettings.self, from: data).sculptDesk(for: id) == desk)
        // A brush this app does not have.
        let newer = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\"crease\"", with: "\"laser\"")
        let read = try JSONDecoder().decode(ModelerViewSettings.self, from: Data(newer.utf8))
        #expect(read.sculptDesk(for: id) == nil && read.camera(for: id) != nil)
        settings.setSculptDesk(nil, for: id)
        #expect(settings.sculptDesk(for: id) == nil)
    }

    @Test("A second 3D layer is 3D Layer 2")
    func secondName() {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 100, height: 100))
        for _ in 0..<2 {
            doc.addLayer(Layer(name: ModelerDoor.layerName, content: .annotation(AnnotationContent(shape: .rectangle)),
                               frame: CGRect(x: 0, y: 0, width: 10, height: 10)))
        }
        #expect(doc.layers.map(\.name) == ["3D Layer", "3D Layer 2"])
    }

    @Test("A new model opens with Rectangle in hand, so the first click draws")
    func aNewModelStartsDrawing() {
        #expect(ModelerSession(body: ModelerBody()).tool == .rectangle)
    }
}

/// The bar swap's timing (`ModelerDoor.Swap`): the picture's tools fade out
/// while the glass reshapes, the modelling tools fade in as they go.
@Suite("Modeler door swap")
struct ModelerDoorSwapTests {
    @Test("At every moment one tool set shows, and never both")
    func neverBothNeverNeither() {
        var t = 0.0
        while t <= ModelerDoor.Swap.total {
            let (p, m) = ModelerDoor.Swap.presence(at: t)
            #expect(!(p >= 0.25 && m >= 0.25), "both sets at \(t)s: \(p), \(m)")
            #expect(max(p, m) >= 0.1, "neither set at \(t)s: \(p), \(m)")
            t += 0.001
        }
    }

    @Test("It starts on the picture's tools and ends on the modelling tools, inside 0.3s")
    func endsWhereItShould() {
        #expect(ModelerDoor.Swap.presence(at: 0) == (1, 0))
        let end = ModelerDoor.Swap.presence(at: ModelerDoor.Swap.total)
        #expect(end.picture == 0)
        #expect(end.modelling > 0.999)
        #expect(ModelerDoor.Swap.total <= 0.3)
        #expect(ModelerDoor.Swap.reshape <= 0.3)
    }
}
