import Foundation
@testable import PhotonzCore
import Testing

/// Which way a face drawn in the modelling view faces. A face drawn on the
/// ground faces up, toward the eye that drew it; a face drawn on a face faces
/// the way that face does; every closed solid's faces point outward.
@Suite("Modeler face orientation")
struct ModelerFaceOrientationTests {

    static func planeNormal(_ body: ModelerBody, _ id: Int) -> Vec3? {
        if case .plane(let p) = body.faces[id]?.surface { return p.normal }
        return nil
    }

    @Test("A rectangle drawn on the ground faces up, and its triangles' normals say so")
    func groundRectangleFacesUp() throws {
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: Vec3(0, 0, 0), width: 4, height: 3), on: nil)])
        let ids = Array(body.faces.keys)
        #expect(ids.count == 1)
        let n = try #require(ids.first.flatMap { Self.planeNormal(body, $0) })
        print("[orient] ground rectangle plane normal", n)
        #expect(n.y > 0.99)
        let mesh = body.mesh(detail: .standard)
        print("[orient] mesh normals", mesh.normals.prefix(4))
        #expect(mesh.normals.allSatisfy { $0.y > 0.99 })
    }

    @Test("Reverse Faces turns a flat face over: its back becomes its front, the body stays sound, and doing it twice puts it back")
    func reverseAFlatFace() throws {
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: Vec3(0, 0, 0), width: 4, height: 3), on: nil)])
        let original = body
        let id = try #require(body.faces.keys.first)
        try body.run([.reverse(.id(id))])
        #expect(body.check().isEmpty)
        let n = try #require(Self.planeNormal(body, id))
        #expect(n.y < -0.99)
        #expect(body.mesh(detail: .standard).normals.allSatisfy { $0.y < -0.99 })
        try body.run([.reverse(.id(id))])
        #expect(body.check().isEmpty)
        #expect(Self.planeNormal(body, id).map { $0.y > 0.99 } == true)
        #expect(body.mesh(detail: .standard).positions.count == original.mesh(detail: .standard).positions.count)
    }

    @Test("Reverse Faces turns the whole open surface a face is part of, so its faces still agree")
    func reverseTurnsTheWholeSurface() throws {
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: Vec3(0, 0, 0), width: 4, height: 2), on: nil)])
        let id = try #require(body.faces.keys.first)
        try body.run([.split(.id(id), from: Vec3(0, 0, -1), to: Vec3(0, 0, 1))])
        #expect(body.faces.count == 2)
        try body.run([.reverse(.id(id))])
        #expect(body.check().isEmpty)
        for fid in body.faces.keys { #expect(Self.planeNormal(body, fid).map { $0.y < -0.99 } == true) }
    }

    @Test("A closed solid's faces already face out: Reverse Faces on one is refused and changes nothing")
    func reverseRefusesAClosedSolid() throws {
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: Vec3(0, 0, 0), width: 2, height: 2), on: nil),
                      .pushPull(.last, by: 1, newFace: false)])
        let before = body
        let id = try #require(body.faces.keys.first)
        #expect(throws: ModelerStepFailure.self) { try body.run([.reverse(.id(id))]) }
        #expect(body == before)
    }
}
