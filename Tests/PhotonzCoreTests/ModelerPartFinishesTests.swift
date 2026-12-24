import Foundation
import Testing
@testable import PhotonzCore

@Suite("Finishes stay on their parts as the list of parts changes")
struct ModelerPartFinishesTests {
    private let block = ModelerAssembly.block

    private func content(_ parts: [ModelerPart]) -> ModelContent {
        var modeled = ModeledSolid(body: ModelRef(fileExtension: "json"), colorHex: "#FFFFFF")
        modeled.partTree = ModelerPartTree(parts)
        var made = ModelContent(asset: ModelRef(fileExtension: "usdz"))
        made.modeled = modeled
        return made
    }

    private func part(_ name: String) -> ModelerPart { ModelerPart(name: name, body: ModelRef(fileExtension: "json")) }

    @Test("A part put in first pushes the others' surfaces along with what they wear, show and key")
    func added() {
        let floor = part("Floor"), wall = part("Wall")
        var made = content([floor, wall])
        made.worn = [ModelWorn(surface: nil, material: .copper), ModelWorn(surface: "Face\(block + 5)", material: .rawWood),
                     ModelWorn(surface: "Round\(2 * block + 7)", material: .copper), ModelWorn(surface: "Face3", material: .copper)]
        let shown = UUID()
        made.screens = [ModelScreen(material: "Face\(2 * block + 9)", source: shown)]
        var next = made.modeled!
        next.partTree.insert(part("Lamp"))
        _ = made.followingParts(into: next)
        #expect(made.worn?.map(\.surface) == [nil, "Face\(2 * block + 5)", "Round\(3 * block + 7)", "Face3"])
        #expect(made.worn?[1].material == .rawWood)
        #expect(made.screens?.map(\.material) == ["Face\(3 * block + 9)"])
    }

    @Test("A part taken out takes its own finish with it and leaves the others theirs")
    func removed() {
        let floor = part("Floor"), wall = part("Wall")
        var made = content([floor, wall])
        made.worn = [ModelWorn(surface: "Face\(block + 5)", material: .rawWood), ModelWorn(surface: "Face\(2 * block + 5)", material: .copper)]
        var next = made.modeled!
        next.partTree = ModelerPartTree([wall])
        _ = made.followingParts(into: next)
        #expect(made.worn == [ModelWorn(surface: "Face\(block + 5)", material: .copper)])
    }

    @Test("Shape keys follow their faces, unless the change brings keys of its own")
    func keys() {
        let floor = part("Floor"), wall = part("Wall")
        var made = content([floor, wall])
        let motion = LayerMotion(property: .rotation, from: .number(0), to: .number(1), timing: MotionTiming(startMS: 0, durationMS: 500))
        made.modeled?.shapeKeys = [ModelerShapeKeys(face: block + 5, property: .pushPull, built: 1, motion: motion)]
        var next = made.modeled!
        next.partTree = ModelerPartTree([wall, floor])
        var a = made
        #expect(a.followingParts(into: next).shapeKeys?.map(\.face) == [2 * block + 5])
        next.shapeKeys = [ModelerShapeKeys(face: 2 * block + 8, property: .pushPull, built: 1, motion: motion)]
        #expect(made.followingParts(into: next).shapeKeys?.map(\.face) == [2 * block + 8])
    }
}
