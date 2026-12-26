import Foundation
import Testing
@testable import PhotonzCore

/// The Model section names a modelled solid's faces as the modelling view does.
@Suite("A model's surfaces by the names a person knows")
struct ModelSurfaceLabelTests {
    private func box(_ size: Double = 2, at x: Double = 0) throws -> ModelerBody {
        var b = ModelerBody()
        let f = try b.draw(.polygon([Vec3(x, 0, 0), Vec3(x + size, 0, 0), Vec3(x + size, 0, size), Vec3(x, 0, size)]), on: .plane(.ground))
        _ = try b.pushPull(f, by: size)
        return b
    }

    @Test("Every face reads as the modelling view has it, never by its number")
    func faces() throws {
        var body = try box()
        let top = try #require(ModelerPickFacts.faceNames(body).first { $0.value == "Top" }?.key)
        let hole = try body.draw(.circle(centre: Vec3(1, 2, 1), radius: 0.4), on: .face(top))
        _ = try body.pushPull(hole, by: -1)
        let names = body.mesh().surfaceNames
        let labels = ModelSurfaceLabel.labels(names, in: body)
        for (id, name) in ModelerPickFacts.faceNames(body) where names.contains("Face\(id)") { #expect(labels["Face\(id)"] == name) }
        #expect(Set(labels.values).isSuperset(of: ["Top", "Front", "Left", "Right", "Back", "Bottom", "Round Face"]))
        #expect(labels.count == names.count && Set(labels.values).count == names.count, "one name each")
        #expect(!labels.values.contains { $0.contains("Face") && $0.last?.isNumber == true && !$0.contains(" ") })
    }

    @Test("Rounds, corners and bevels say what they are")
    func rounds() throws {
        var body = try box()
        try body.soften(body.softenableEdges(), ModelerSoftening(.round, size: 0.2))
        let names = body.mesh().surfaceNames, labels = ModelSurfaceLabel.labels(names, in: body)
        #expect(labels.values.contains("Rounded Edge") && labels.values.contains("Rounded Edge 12") && labels.values.contains("Rounded Corner 8"))
        #expect(Set(labels.values).count == names.count)
        var bevelled = try box()
        try bevelled.soften(bevelled.softenableEdges(), ModelerSoftening(.bevel, size: 0.2))
        #expect(ModelSurfaceLabel.labels(bevelled.mesh().surfaceNames, in: bevelled).values.contains("Bevelled Edge"))
    }

    @Test("A part's faces are counted by themselves and carry its name")
    func parts() throws {
        let leg = ModelRef(fileExtension: "body"), seat = ModelRef(fileExtension: "body")
        let bodies = [leg.id: try box(1, at: 5), seat.id: try box(1, at: 8)]
        var tree = ModelerPartTree([])
        tree.insert(ModelerPart(name: "Leg", body: leg))
        tree.insert(ModelerPart(name: "Seat", body: seat))
        let whole = ModelerAssembly(loose: try box(), tree: tree) { bodies[$0.id] }
        let labels = ModelSurfaceLabel.labels(whole.body.mesh().surfaceNames, in: whole.body, parts: whole.parts.map(\.name))
        #expect(Set(labels.values).isSuperset(of: ["Top", "Leg: Top", "Seat: Top", "Leg: Front"]))
        #expect(!labels.values.contains("Top 2") && labels.count == 18)
    }

    @Test("A file's own names stay as they are")
    func files() {
        #expect(ModelSurfaceLabel.labels(["Shell", "Screen"], in: nil) == ["Shell": "Shell", "Screen": "Screen"])
    }
}
