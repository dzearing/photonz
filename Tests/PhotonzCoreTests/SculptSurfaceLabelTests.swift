import Testing
@testable import PhotonzCore

/// The model panel's Surface menu names a sculpt in words, never by the id
/// it is stored under (it read "Sculpt10000001" on 2026-12-21).
struct SculptSurfaceLabelTests {
    @Test("One sculpt reads Sculpt; several read Sculpt, Sculpt 2, ... in the order they were made")
    func words() {
        #expect(ModelSurfaceLabel.label("Sculpt10000001", in: ["Body", "Sculpt10000001"]) == "Sculpt")
        let all = ["Sculpt10000007", "Paint", "Sculpt10000003", "Sculpt12"]
        #expect(ModelSurfaceLabel.label("Sculpt12", in: all) == "Sculpt")
        #expect(ModelSurfaceLabel.label("Sculpt10000003", in: all) == "Sculpt 2")
        #expect(ModelSurfaceLabel.label("Sculpt10000007", in: all) == "Sculpt 3")
    }

    @Test("Every other surface keeps its own name")
    func others() {
        #expect(ModelSurfaceLabel.label("Paint", in: ["Paint", "Sculpt4"]) == "Paint")
        #expect(ModelSurfaceLabel.label("Sculptor", in: ["Sculptor"]) == "Sculptor")
    }
}

/// A part that is only a sculpt holds a surface, so the modelling view draws
/// it among the parts round the one being worked on (until 2026-12-22 it was
/// skipped for having no face, and the view showed nothing).
struct SculptHoldsSurfacesTests {
    @Test("A body of one sculpt holds surfaces; a body of lines alone does not")
    func sculptCounts() throws {
        var body = ModelerBody()
        #expect(!body.holdsSurfaces)
        _ = try body.addSculpt(skeleton: SculptSkeleton(balls: [SculptBall(center: Vec3(0, 0.1, 0), radius: 0.1, parent: nil)],
                                                        mirror: false), detail: 0.03)
        #expect(body.holdsSurfaces)
        var lines = ModelerBody()
        try lines.run([.lines([Vec3(0, 0, 0), Vec3(1, 0, 0)], on: .ground)])
        #expect(!lines.holdsSurfaces)
    }
}
