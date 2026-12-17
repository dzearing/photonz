import CoreGraphics
import Foundation
import SceneKit
import simd
import Testing
import PhotonzCore
@testable import PhotonzRender

/// Relief that really moves the surface at final quality
/// (`MaterialDisplacement`): a model wearing a pattern with relief is cut
/// finer and each corner moved in by the pattern's own height, so its
/// joints sink, its outline is notched and a low sun throws their shadows
/// (`materials-go-on-any-part-of-a-model-and-lie-on-i`).
@Suite("Material relief that moves the surface", .serialized)
struct MaterialDisplacementTests {

    static let boards = MaterialPattern(kind: .stripes, size: 0.05, colorHex: "#2A2420", contrast: 0, sharpness: 0.6,
                                        warp: 0, stretch: 200, relief: 0.006)

    /// A box `side` metres square, every face wearing `pattern`.
    static func box(_ side: CGFloat = 0.4, pattern: MaterialPattern? = boards) throws -> LitMesh {
        var m = try LitMeshTests.mesh(SCNBox(width: side, height: side, length: side, chamferRadius: 0))
        for i in m.surfaces.indices {
            m.surfaces[i].layers = pattern.map { p in
                var s = LitSurface()
                s.pattern = p
                return s
            }
        }
        return m
    }

    /// A box whose six faces are each their own surface, only the first
    /// (the front, +z) wearing `pattern`.
    static func boxWithOnePatternedFace(_ side: CGFloat = 0.4) throws -> LitMesh {
        let geometry = SCNBox(width: side, height: side, length: side, chamferRadius: 0)
        geometry.materials = (0..<6).map { i in
            let m = SCNMaterial()
            m.name = "Face \(i)"
            m.lightingModel = .physicallyBased
            m.diffuse.contents = CGColor(gray: 0.85, alpha: 1)
            return m
        }
        let root = SCNNode()
        root.addChildNode(SCNNode(geometry: geometry))
        var mesh = try #require(LitMesh.make(from: root))
        var s = LitSurface()
        s.pattern = Self.boards
        mesh.surfaces[0].layers = s
        return mesh
    }

    /// Each edge (by its ends' places) and how many triangles use it.
    static func edgeUses(_ m: LitMesh) -> [String: Int] {
        func key(_ p: SIMD3<Float>) -> String {
            String(format: "%.5f,%.5f,%.5f", p.x, p.y, p.z)
        }
        var uses: [String: Int] = [:]
        for t in 0..<m.triangleCount {
            let c = (0..<3).map { key(m.positions[t * 3 + $0]) }
            for (a, b) in [(c[0], c[1]), (c[1], c[2]), (c[2], c[0])] {
                uses[a < b ? a + "|" + b : b + "|" + a, default: 0] += 1
            }
        }
        return uses
    }

    // MARK: When it does anything

    @Test func onlyAFinishedFrameMovesTheSurface() {
        #expect(LightTransport.Quality.export.displaces)
        #expect(LightTransport.Quality.still.displaces)
        #expect(!LightTransport.Quality.preview.displaces)
        #expect(!LightTransport.Quality.canvas.displaces)
        #expect(!LightTransport.Quality.moving.displaces)
    }

    @Test func aMeshWithNoReliefIsLeftAsItIs() throws {
        let plain = try Self.box(pattern: nil)
        let out = MaterialDisplacement.displaced(plain)
        #expect(out.triangleCount == plain.triangleCount)
        #expect(out.positions == plain.positions)
        var flat = Self.boards
        flat.relief = 0
        let painted = try Self.box(pattern: flat)
        #expect(MaterialDisplacement.displaced(painted).positions == painted.positions)
    }

    // MARK: The shape it makes

    @Test func aGroovedBoxIsCutFinerAndStaysClosed() throws {
        let m = try Self.box()
        let out = MaterialDisplacement.displaced(m)
        #expect(out.triangleCount > m.triangleCount * 100, "\(out.triangleCount) triangles from \(m.triangleCount)")
        #expect(out.triangleCount <= MaterialDisplacement.mostTriangles)
        #expect(out.surfaceOfTriangle.count == out.triangleCount)
        #expect(out.normals.count == out.positions.count)
        #expect(out.uvs.count == out.positions.count)
        // Every edge of a closed box is shared by exactly two triangles:
        // no crack opened anywhere, corners and edges included.
        let uses = Self.edgeUses(out)
        let open = uses.filter { $0.value != 2 }
        #expect(open.isEmpty, "\(open.count) of \(uses.count) edges not shared by two triangles")
        #expect(out.extent == m.extent && out.middle == m.middle)
        // Each corner says how far it sank, so its pattern is read where the
        // surface was.
        #expect(out.sinks.count == out.positions.count)
        let relief = Float(Self.boards.relief)
        #expect(out.sinks.allSatisfy { $0 >= 0 && $0 <= relief * 1.01 })
        #expect(out.sinks.contains { $0 > relief * 0.6 })
    }

    @Test func reliefCutsInAndNeverStandsProud() throws {
        let half: Float = 0.2
        let out = MaterialDisplacement.displaced(try Self.box())
        let relief = Float(Self.boards.relief)
        var deepest: Float = 0
        for p in out.positions {
            // Nothing outside the box the model measures.
            let reach: Float = max(abs(p.x), max(abs(p.y), abs(p.z)))
            #expect(reach <= half + 1e-5)
            // How far in from the nearest face.
            let depth: Float = half - reach
            deepest = max(deepest, depth)
        }
        #expect(deepest > relief * 0.6, "the joints sink \(deepest) m of a relief of \(relief)")
        #expect(deepest < relief * 1.6, "the joints sink \(deepest) m of a relief of \(relief)")
        // Most of each board's top stays on the face: tops stay where the
        // model is measured.
        let onFace = out.positions.filter { p -> Bool in
            let reach: Float = max(abs(p.x), max(abs(p.y), abs(p.z)))
            return half - reach < relief * 0.1
        }
        #expect(Double(onFace.count) > Double(out.positions.count) * 0.4)
    }

    @Test func aPlainFaceBesideAPatternedOneStaysPut() throws {
        let m = try Self.boxWithOnePatternedFace()
        let out = MaterialDisplacement.displaced(m)
        #expect(out.triangleCount > m.triangleCount)
        let half: Float = 0.2
        let relief = Float(Self.boards.relief)
        var moved = 0, sunk = 0
        for t in 0..<out.triangleCount {
            for k in 0..<3 {
                let p = out.positions[t * 3 + k]
                if out.surfaceOfTriangle[t] != 0 {
                    // A plain face's corners are where they were.
                    let offX: Bool = abs(abs(p.x) - half) > 1e-6
                    let offY: Bool = abs(abs(p.y) - half) > 1e-6
                    let offZ: Bool = abs(abs(p.z) - half) > 1e-6
                    if offX && offY && offZ { moved += 1 }
                } else {
                    // The patterned face's rim is pinned to the plain faces
                    // round it, so nothing opens at the edge.
                    let rimX: Bool = abs(abs(p.x) - half) < 1e-6
                    let rimY: Bool = abs(abs(p.y) - half) < 1e-6
                    if rimX || rimY {
                        #expect(abs(p.z - half) < 1e-6, "a rim corner moved to z \(p.z)")
                    }
                    if p.z < half - relief * 0.5 { sunk += 1 }
                }
            }
        }
        #expect(moved == 0, "\(moved) plain corners moved")
        #expect(sunk > 0, "the patterned face's joints sank")
    }

    @Test func aBigSurfaceStaysInsideItsBudget() throws {
        var fine = Self.boards
        fine.size = 0.004
        let m = try Self.box(2, pattern: fine)
        let out = MaterialDisplacement.displaced(m, budget: 60_000)
        #expect(out.triangleCount <= 60_000, "\(out.triangleCount) triangles")
        #expect(out.triangleCount > 10_000)
        let open = Self.edgeUses(out).filter { $0.value != 2 }
        #expect(open.isEmpty, "\(open.count) open edges")
    }

    // MARK: The pattern's own height

    @Test func heightsComeFromThePatternItself() throws {
        // Across the bands (along z on a level face), the height is a top
        // with narrow joints between: mostly high, low only at the joints.
        let points = stride(from: Float(0), to: 0.25, by: 0.0005).map { SIMD3<Float>(0.01, 0, $0) }
        let up = Array(repeating: SIMD3<Float>(0, 1, 0), count: points.count)
        let h = try #require(MaterialDisplacement.heights(points, facing: up, pattern: Self.boards,
                                                          placement: MaterialPlacement(), middle: .zero))
        #expect(h.count == points.count)
        #expect(h.min()! < 0.15 && h.max()! > 0.95, "heights \(h.min()!) to \(h.max()!)")
        let low = h.filter { $0 < 0.5 }.count
        #expect(low > 0 && Double(low) < Double(h.count) * 0.3, "\(low) of \(h.count) points in a joint")
        // Five bands' joints in 25 cm.
        let joints = zip(h.dropFirst(), h).filter { $0 < 0.5 && $1 >= 0.5 }.count
        #expect((4...6).contains(joints), "\(joints) joints in 25 cm of 5 cm boards")
    }

    @Test func aPhotoOfTilesSinksItsJoints() throws {
        // A photo's relief is estimated from its light and dark: the dark
        // joints of a tiled floor photo sink, the light tiles stay up.
        let path = try PhotoMaterialRenderTests.tiles()
        defer { try? FileManager.default.removeItem(atPath: path) }
        var photo = MaterialPattern(kind: .photo, size: 0.2, relief: 0.004)
        photo.photo = path
        let m = try Self.box(pattern: photo)
        let out = MaterialDisplacement.displaced(m)
        #expect(out.triangleCount > m.triangleCount * 50)
        let open = Self.edgeUses(out).filter { $0.value != 2 }
        #expect(open.isEmpty, "\(open.count) open edges")
        let deepest = out.sinks.max() ?? 0
        #expect(deepest > 0.002, "the photo's joints sink \(deepest) m")
        let points = stride(from: Float(-0.19), to: 0.19, by: 0.001).map { SIMD3<Float>(0.013, 0.2, $0) }
        let up = Array(repeating: SIMD3<Float>(0, 1, 0), count: points.count)
        let h = try #require(MaterialDisplacement.heights(points, facing: up, pattern: photo, placement: nil,
                                                          middle: .zero))
        #expect(h.max()! - h.min()! > 0.4, "photo heights \(h.min()!) to \(h.max()!)")
    }

    // MARK: Drawn

    static let size = CGSize(width: 480, height: 320)
    /// Looking along the boards, from their end.
    static let camera = LitCamera(position: Vec3(0.9, 0.5, 0), target: Vec3(0, 0.1, 0), fieldOfView: 36)

    /// A slab of boards with deep, soft V joints, under a sun that skims it
    /// square across the boards.
    static func slabShot(_ displaces: Bool) throws -> NaturalMaterialRenderTests.Shot {
        var m = try LitMeshTests.mesh(SCNBox(width: 0.7, height: 0.2, length: 0.7, chamferRadius: 0))
        var s = LitSurface()
        s.pattern = MaterialPattern(kind: .stripes, size: 0.1, colorHex: "#2A2420", contrast: 0, sharpness: 0,
                                    warp: 0, stretch: 200, relief: 0.02)
        for i in m.surfaces.indices { m.surfaces[i].layers = s }
        let slab = LitSolid(name: "Slab", shape: .mesh("slab", size: Vec3(0.7, 0.2, 0.7)), position: .zero,
                            material: LitMaterial(colorHex: "#D8D2C8", roughness: 1))
        let scene = LitScene(camera: camera, lights: [.sun(from: Vec3(0, 0.08, 1), intensity: 3)], solids: [slab],
                             ambient: 0)
        var q = LightTransport.Quality(samples: 16, airSteps: 2, bounces: 1, samplesPerPass: 8)
        q.displaces = displaces
        let lt = try #require(LightTransport())
        let frame = try #require(lt.render(scene, size: size, quality: q, meshes: ["slab": m]))
        MaterialPatternRenderTests.keep(frame.image)
        return NaturalMaterialRenderTests.Shot(frame.image)
    }

    /// Lumas across the boards, along the sun, over the slab's top.
    static func across(_ shot: NaturalMaterialRenderTests.Shot) throws -> [Double] {
        try stride(from: -0.3, through: 0.3, by: 0.001).map { z in
            let at = try #require(camera.project(Vec3(0.05, 0.1, z), in: size))
            return NaturalMaterialRenderTests.Shot.luma(shot.at(Int(at.x.rounded()), Int(at.y.rounded())))
        }
    }

    @Test func groovesCastShadowsUnderALowSun() throws {
        // With the bump alone, the side of each joint turned to the sun
        // takes it full on and shines; with the surface moved, the board
        // before it stands in the way and it falls into that board's
        // shadow.
        let bumped = try Self.across(try Self.slabShot(false))
        let moved = try Self.across(try Self.slabShot(true))
        let top = bumped.sorted()[bumped.count / 2]
        let shineA = bumped.filter { $0 > top * 1.5 }.count
        let shineB = moved.filter { $0 > top * 1.5 }.count
        #expect(shineA > 40, "bump alone: \(shineA) of \(bumped.count) shining")
        #expect(Double(shineB) < Double(shineA) * 0.4, "shining: \(shineB) moved against \(shineA) bump alone")
        let shadeA = bumped.filter { $0 < top * 0.5 }.count
        let shadeB = moved.filter { $0 < top * 0.5 }.count
        #expect(shadeB > shadeA, "in shadow: \(shadeB) moved against \(shadeA) bump alone")
    }

    @Test func theOutlineIsNotched() throws {
        // The slab's far end against the backdrop: its top edge dips at
        // every joint once the surface moves; with the bump it is a
        // straight line.
        func edgeRows(_ shot: NaturalMaterialRenderTests.Shot) throws -> [Int] {
            try stride(from: -0.3, through: 0.3, by: 0.004).map { z in
                let at = try #require(Self.camera.project(Vec3(-0.35, 0.1, z), in: Self.size))
                let x = Int(at.x.rounded())
                let from = max(Int(at.y.rounded()) - 20, 0)
                let backdrop = NaturalMaterialRenderTests.Shot.luma(shot.at(x, from))
                // From above the edge down, the first row that is the slab.
                for y in from..<min(from + 40, Int(Self.size.height))
                    where NaturalMaterialRenderTests.Shot.luma(shot.at(x, y)) > backdrop * 1.3 + 0.03 {
                    return y
                }
                return from + 40
            }
        }
        let flat = try edgeRows(try Self.slabShot(false))
        let notched = try edgeRows(try Self.slabShot(true))
        func wander(_ r: [Int]) -> Int { (r.max() ?? 0) - (r.min() ?? 0) }
        #expect(wander(notched) > wander(flat) + 3, "edge rows wander \(wander(notched)) moved, \(wander(flat)) flat")
    }
}

