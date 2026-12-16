import Foundation
@testable import PhotonzRender
import Testing

/// The traced picture keeps each mesh on the graphics chip between frames,
/// looked up by what the mesh is. Until 2026-12-16 that was its triangle
/// count, its size and its first and last corners, and two Follow Path
/// blends that differ only in where along the path they change shape (an
/// even blend against an ease in) share all four: the second was drawn with
/// the first's triangles, in a walk and in the app after Blend > Ease In.
@Suite("A lit mesh's shape key tells apart meshes alike at their ends")
struct LitMeshShapeKeyTests {

    static func mesh(middle: Float) -> LitMesh {
        // Three triangles; only the middle one's corners differ.
        let positions: [SIMD3<Float>] = [
            SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0),
            SIMD3(0.5, middle, 0), SIMD3(1, 0.2, 0), SIMD3(0.2, 1, 0),
            SIMD3(1, 1, 0), SIMD3(0, 1, 0), SIMD3(1, 1, 1),
        ]
        return LitMesh(positions: positions, normals: Array(repeating: SIMD3(0, 0, 1), count: 9),
                       uvs: Array(repeating: .zero, count: 9), surfaceOfTriangle: [0, 0, 0],
                       surfaces: [LitMesh.Surface(color: SIMD3(1, 1, 1))], surfaceNames: [nil], extent: SIMD3(1, 1, 1))
    }

    @Test("Same count, size and ends but a different middle: different keys; the same mesh: the same key")
    func middleCounts() {
        let a = Self.mesh(middle: 0.3), b = Self.mesh(middle: 0.4)
        #expect(a.triangleCount == b.triangleCount && a.extent == b.extent)
        #expect(a.positions.first == b.positions.first && a.positions.last == b.positions.last)
        #expect(a.shapeKey != b.shapeKey)
        #expect(a.shapeKey == Self.mesh(middle: 0.3).shapeKey)
    }
}
