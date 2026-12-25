import CoreGraphics
import Foundation
import Metal
import Testing
import PhotonzCore
@testable import PhotonzRender

/// A command buffer the graphics chip drops (a timeout when the machine is
/// loaded, as GitHub's runners were on 2026-12-07 in runs 47894393654 and
/// 47912077358) is tried once more before a render gives up, and a render
/// that does give up says why.
@Suite("Real light, a dropped command buffer", .serialized)
struct LightTransportRetryTests {

    static let size = CGSize(width: 160, height: 90)

    @Test func oneDroppedCommandBufferIsTriedAgain() throws {
        let lt = try #require(LightTransport())
        lt.dropNextCommandBuffers = 1
        let frame = lt.render(LitStudio.spotScene(), size: Self.size, quality: .preview)
        #expect(frame != nil)
        #expect(lt.lastFailure == nil)
        #expect(lt.dropNextCommandBuffers == 0)
    }

    @Test func twoDroppedInARowGiveUpAndSayWhy() throws {
        let lt = try #require(LightTransport())
        lt.dropNextCommandBuffers = 2
        let frame = lt.render(LitStudio.spotScene(), size: Self.size, quality: .preview)
        #expect(frame == nil)
        let why = try #require(lt.lastFailure)
        #expect(why.contains("dropped"))
        // And the next render, with nothing dropped, draws again.
        #expect(lt.render(LitStudio.spotScene(), size: Self.size, quality: .preview) != nil)
        #expect(lt.lastFailure == nil)
    }

    /// The oak of `PlantRenderTests` from straight above, at a small size.
    static func oak() throws -> (LitScene, [String: LitMesh]) {
        let size = Vec3(6, 7.5, 5.5)
        let mesh = try #require(PlantRenderTests.plant(PlantSpec(kind: .broadleaf, seed: 3), size: size))
        let s = LitScene(camera: LitCamera(position: Vec3(0, 18, 0.01), target: .zero, fieldOfView: 50),
                         lights: [.sun(from: Vec3(0, 1, 0.02), colorHex: "#FFFFFF", intensity: 1.5)],
                         solids: [PlantRenderTests.standing("Oak", size: size, at: .zero),
                                  .box(size: Vec3(40, 0.1, 40), at: Vec3(0, -0.05, 0),
                                       material: LitMaterial(colorHex: "#9A9286", roughness: 0.9), name: "Ground")],
                         air: LitAir(density: 0, dust: 0), ambient: 0)
        return (s, ["Oak": mesh])
    }

    static func isGreen(_ image: CGImage) throws -> Bool {
        let c = try #require(PlantRenderTests.meanColour(image, x: 0.42...0.58, y: 0.42...0.58))
        return c.1 > c.0 && c.1 > c.2
    }

    /// GitHub run 51824744222 drew the bare ground where the oak stands and
    /// called it a finished frame. A picture with its solids left out is never
    /// handed back: the shaders that meet them are made again.
    @Test func aSolidIsNeverLeftOutBecauseItsShadersFailedOnce() throws {
        let (scene, meshes) = try Self.oak()
        for software in [false, true] {
            let lt = try #require(LightTransport(meshesInSoftware: software))
            if !software, MTLCreateSystemDefaultDevice()?.supportsRaytracing != true { continue }
            lt.failNextMeshShaders = 1
            let frame = try #require(lt.render(scene, size: Self.size, quality: .preview, meshes: meshes))
            #expect(try Self.isGreen(frame.image), "software \(software)")
            #expect(lt.lastFailure == nil)
        }
    }

    @Test func shadersThatFailTwiceGiveUpAndSayWhyAndAreMadeTheNextTime() throws {
        let (scene, meshes) = try Self.oak()
        let lt = try #require(LightTransport(meshesInSoftware: true))
        lt.failNextMeshShaders = 2
        #expect(lt.render(scene, size: Self.size, quality: .preview, meshes: meshes) == nil)
        #expect(try #require(lt.lastFailure).contains("solid"))
        let next = try #require(lt.render(scene, size: Self.size, quality: .preview, meshes: meshes))
        #expect(try Self.isGreen(next.image))
    }
}
