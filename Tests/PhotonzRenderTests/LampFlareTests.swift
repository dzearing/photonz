import CoreGraphics
import Foundation
import PhotonzCore
@testable import PhotonzRender
import simd
import Testing

/// A lamp on a model with a beam (`MaterialTuning.beam`) flares the lens as
/// the camera looks down its beam, rising as it lines up and fading as it
/// passes, and not at all where the camera cannot see it.
@Suite("A lamp's flare", .serialized)
struct LampFlareTests {
    typealias Shot = NaturalMaterialRenderTests.Shot
    static let size = CGSize(width: 480, height: 270)
    static let quality = LightTransport.Quality(samples: 4, airSteps: 4, bounces: 1, samplesPerPass: 4)
    nonisolated(unsafe) static let renderer = LightTransport()

    /// A round lamp, a drum shining along +z, as a model's part.
    static func lamp(beam: Double?, material: NaturalMaterial = .light, color: Float = 1) -> LitMesh {
        var mesh = PrimitiveMesh()
        CarStudio.add("Lamp", to: &mesh, rows: 3, across: 48) { j, i in
            let a = Double(i) / 48 * 2 * .pi
            let (r, z): (Double, Double) = [(0, 0.03), (0.06, 0.03), (0.06, -0.03), (0, -0.03)][j]
            return SIMD3(Float(r * cos(a)), Float(r * sin(a)), Float(z))
        }
        var lit = CarStudio.lit(mesh)
        // Each triangle's own facing: a drum has square edges.
        for t in 0..<lit.triangleCount {
            let (a, b, c) = (lit.positions[t * 3], lit.positions[t * 3 + 1], lit.positions[t * 3 + 2])
            var n = simd_cross(b - a, c - a)
            guard simd_dot(n, n) > 1e-14 else { continue }
            n = simd_normalize(n)
            if simd_dot(n, (a + b + c) / 3) < 0 { n = -n }
            for k in 0..<3 { lit.normals[t * 3 + k] = n }
        }
        for i in lit.surfaces.indices { lit.surfaces[i].color = SIMD3(repeating: color) }
        return lit.wearing(finish: { _ in MaterialTuning(brightness: 10, beam: beam) }) { _ in material }
    }

    /// A thick round lens, bulging on both sides: no two of its faces are
    /// parallel off its middle.
    static func lens(_ material: NaturalMaterial) -> LitMesh {
        var mesh = PrimitiveMesh()
        CarStudio.add("Lens", to: &mesh, rows: 16, across: 48) { j, i in
            let a = Double(i) / 48 * 2 * .pi, up = Double(j) / 16 * .pi
            return SIMD3(Float(0.15 * sin(up) * cos(a)), Float(0.15 * sin(up) * sin(a)), Float(0.06 * cos(up)))
        }
        return CarStudio.lit(mesh).wearing(material)
    }

    /// The mean light a flare adds to the picture, seen from `degrees` round
    /// the lamp.
    static func flare(_ mesh: LitMesh, from degrees: Double, behindAWall: Bool = false,
                      behindALens: NaturalMaterial? = nil) throws -> Double {
        let lt = try #require(renderer)
        let a = degrees * .pi / 180
        func picture(_ flare: Double) throws -> Double {
            var solids = [LitSolid(name: "Lamp", shape: .mesh("Lamp", size: Vec3(0.12, 0.12, 0.06)), position: Vec3(0, 1, 0))]
            if behindAWall { solids.append(.box(size: Vec3(1, 1, 0.05), at: Vec3(0, 1, 0.5), name: "Wall")) }
            var meshes = ["Lamp": mesh]
            if let behindALens {
                meshes["Lens"] = lens(behindALens)
                solids.append(LitSolid(name: "Lens", shape: .mesh("Lens", size: Vec3(0.3, 0.3, 0.12)), position: Vec3(0, 1, 0.2)))
            }
            let scene = LitScene(camera: LitCamera(position: Vec3(3 * sin(a), 1, 3 * cos(a)), target: Vec3(0.2 * cos(a), 1.1, -0.2 * sin(a)), fieldOfView: 30),
                                 lights: [], solids: solids, air: LitAir(density: 0, dust: 0),
                                 lens: LitLens(bloom: 0, flare: flare, exposure: 0), ambient: 0.02)
            let frame = try #require(lt.render(scene, size: size, quality: quality, meshes: meshes))
            let shot = Shot(frame.image)
            var sum = 0.0, n = 0.0
            for y in stride(from: 0, to: Int(size.height), by: 2) {
                for x in stride(from: 0, to: Int(size.width), by: 2) { sum += Shot.luma(shot.at(x, y)); n += 1 }
            }
            return sum / n
        }
        return try picture(0.5) - picture(0)
    }

    @Test func itRisesAsTheCameraCrossesTheBeamAndFadesAfter() throws {
        let mesh = Self.lamp(beam: 1)
        let steps = stride(from: -40.0, through: 40, by: 5).map { $0 }
        let seen = try steps.map { try Self.flare(mesh, from: $0) }
        print("[lamp flare]", zip(steps, seen).map { String(format: "%.0f: %.4f", $0, $1) }.joined(separator: " "))
        let peak = try #require(seen.max()), middle = steps.count / 2
        // Averaged over the whole picture, most of which no flare touches.
        #expect(peak > 0.0005)
        #expect(seen[middle] == peak)
        // Up all the way in, down all the way out, never a jump.
        for i in 0..<middle { #expect(seen[i + 1] >= seen[i] - 0.00004) }
        for i in middle..<(steps.count - 1) { #expect(seen[i + 1] <= seen[i] + 0.00004) }
        for (a, b) in zip(seen, seen.dropFirst()) { #expect(abs(b - a) < peak * 0.5) }
        #expect(seen[0] < peak * 0.05)
        #expect(seen[steps.count - 1] < peak * 0.05)
    }

    @Test func noBeamNoFlareAndNoneThroughAWall() throws {
        #expect(abs(try Self.flare(Self.lamp(beam: nil), from: 0)) < 0.0002)
        #expect(abs(try Self.flare(Self.lamp(beam: 1), from: 0, behindAWall: true)) < 0.0002)
        // From behind, its back is dark.
        #expect(abs(try Self.flare(Self.lamp(beam: 1, material: .glossyPlastic), from: 0)) < 0.0002)
    }

    /// A lamp dipped by its colour gives less light, and flares that much less.
    @Test func aDimmedLampFlaresLess() throws {
        let full = try Self.flare(Self.lamp(beam: 1), from: 0)
        let dipped = try Self.flare(Self.lamp(beam: 1, color: 0.25), from: 0)
        #expect(dipped < full * 0.5 && dipped > full * 0.05)
    }

    /// A lens in front of a lamp is what a lighthouse and a headlamp are: it
    /// bends the beam and lets it by, so the flare still comes. Frosted
    /// glass scatters it, and there is none. Until 2026-12-20 only a pane
    /// with parallel faces let it through.
    @Test func aLensInFrontOfALampLetsItsFlareThrough() throws {
        let bare = try Self.flare(Self.lamp(beam: 1), from: 0)
        let through = try Self.flare(Self.lamp(beam: 1), from: 0, behindALens: .clearGlass)
        let frosted = try Self.flare(Self.lamp(beam: 1), from: 0, behindALens: .frostedGlass)
        #expect(through > bare * 0.5, "through a lens \(through), bare \(bare)")
        #expect(frosted < bare * 0.1, "through frosted glass \(frosted), bare \(bare)")
    }
}
