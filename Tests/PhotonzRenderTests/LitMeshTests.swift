import CoreGraphics
import Foundation
import Metal
import SceneKit
import Testing
import PhotonzCore
@testable import PhotonzRender

/// Meshes in a lit scene (`LitMesh`, `LitSolid.Shape.mesh`): a model file's
/// triangles or an extruded layer's block, met by the graphics chip's own ray
/// tracing, lit and shadowed by their real shape. Every mesh here is made by
/// the test.
@Suite("Real light meshes", .serialized)
struct LitMeshTests {
    typealias Shot = LightTransportMeasureTests.Shot
    static let size = LightTransportMeasureTests.size

    static func mesh(_ geometry: SCNGeometry, color: CGColor = CGColor(gray: 0.85, alpha: 1)) throws -> LitMesh {
        let material = SCNMaterial()
        material.name = "Body"
        material.lightingModel = .physicallyBased
        material.diffuse.contents = color
        material.roughness.contents = 0.6
        geometry.materials = [material]
        let root = SCNNode()
        root.addChildNode(SCNNode(geometry: geometry))
        return try #require(LitMesh.make(from: root))
    }

    static func shot(_ scene: LitScene, meshes: [String: LitMesh],
                     quality: LightTransport.Quality = LightTransport.Quality(samples: 24, airSteps: 1, bounces: 1,
                                                                              samplesPerPass: 8)) throws -> Shot {
        let lt = try #require(LightTransportMeasureTests.renderer)
        let frame = try #require(lt.render(scene, size: size, quality: quality, meshes: meshes))
        return Shot(frame.image)
    }

    // MARK: Reading SceneKit

    @Test func aBoxIsTwelveTrianglesTheSizeOfTheBox() throws {
        let m = try Self.mesh(SCNBox(width: 2, height: 1, length: 0.5, chamferRadius: 0))
        #expect(m.triangleCount == 12)
        #expect(abs(m.extent.x - 2) < 1e-4 && abs(m.extent.y - 1) < 1e-4 && abs(m.extent.z - 0.5) < 1e-4)
        // Centred on its bounds, normals one long.
        let mid = m.positions.reduce(SIMD3<Float>.zero, +) / Float(m.positions.count)
        #expect(simd_length(mid) < 1e-4)
        #expect(m.normals.allSatisfy { abs(simd_length($0) - 1) < 1e-3 })
        #expect(m.surfaces.count == 1 && m.surfaceNames == ["Body"])
    }

    @Test func aChildsOwnPlaceAndTurnAreKept() throws {
        let root = SCNNode()
        let a = SCNNode(geometry: SCNBox(width: 1, height: 1, length: 1, chamferRadius: 0))
        let b = SCNNode(geometry: SCNBox(width: 1, height: 1, length: 1, chamferRadius: 0))
        b.position = SCNVector3(3, 0, 0)
        b.scale = SCNVector3(1, 2, 1)
        root.addChildNode(a)
        root.addChildNode(b)
        let m = try #require(LitMesh.make(from: root))
        #expect(abs(m.extent.x - 4) < 1e-4 && abs(m.extent.y - 2) < 1e-4)
    }

    @Test func anExtrudedOutlineIsReadToo() throws {
        let path = NSBezierPath(roundedRect: CGRect(x: 0, y: 0, width: 4, height: 2), xRadius: 0.4, yRadius: 0.4)
        let shape = SCNShape(path: path, extrusionDepth: 0.5)
        shape.chamferRadius = 0.1
        shape.chamferMode = .both
        let m = try Self.mesh(shape)
        #expect(m.triangleCount > 50)
        #expect(abs(m.extent.x - 4) < 0.05 && abs(m.extent.z - 0.5) < 0.05)
    }

    @Test func aFilesMeshesAreReadAndItsLightsLeftOut() throws {
        let data = try ModelRenderTests.fixture()
        let m = try #require(LitMesh.make(modelData: data, fileExtension: "usdz"))
        #expect(m.triangleCount >= 12)
        #expect(m.surfaceNames.contains("Body") && m.surfaceNames.contains("Screen"))
        #expect(abs(m.extent.x / m.extent.y - 2 / 1.2) < 0.05)
    }

    // MARK: Lit and shadowed by its real shape

    /// The post-and-floor scene, with the post a mesh box instead of the
    /// built-in box: its shadow lands in the same place as the built-in
    /// one's, and is as dark.
    @Test func aMeshBoxThrowsTheSameShadowAsTheBuiltInBox() throws {
        let box = try Self.mesh(SCNBox(width: 0.12, height: 1.6, length: 0.12, chamferRadius: 0))
        let builtIn = LitStudio.shadowScene(lightX: -1.5)
        var meshed = builtIn
        meshed.solids[1] = LitSolid(name: "Post", shape: .mesh("post", size: Vec3(0.12, 1.6, 0.12)),
                                    position: Vec3(0, 0.8, 0), material: LitStudio.card)
        let a = try Self.shot(builtIn, meshes: [:])
        let b = try Self.shot(meshed, meshes: ["post": box])
        let floor = LitPlane(point: .zero, normal: Vec3(0, 1, 0))
        let light = LitLight.omni(at: Vec3(-1.5, 3.0, 1.2))
        let tip = try #require(light.shadow(of: Vec3(0, 1.2, 0), on: floor))
        let inShadow = try LightTransportMeasureTests.onScreen(tip, builtIn.camera)
        let beside = try LightTransportMeasureTests.onScreen(tip + Vec3(0, 0, 0.8), builtIn.camera)
        let lit = b.mean(beside)
        #expect(b.mean(inShadow) < lit * 0.4, "mesh shadow \(b.mean(inShadow)) vs lit floor \(lit)")
        #expect(abs(b.mean(inShadow) - a.mean(inShadow)) < max(a.mean(inShadow), 0.01) * 0.5 + 0.01)
        // The post itself shows, lit, where the built-in one does.
        let face = try LightTransportMeasureTests.onScreen(Vec3(0, 1.0, 0.061), builtIn.camera)
        #expect(b.mean(face) > lit * 0.3)
        #expect(abs(b.mean(face) - a.mean(face)) < a.mean(face) * 0.3)
    }

    /// A sphere lit from its left: its left side bright, its right side in
    /// its own shade, its shadow a round dark patch on the wall behind it to
    /// the right. A card of its picture would be lit flat all over.
    @Test func aSphereIsLitOnTheLightsSideAndShadesItself() throws {
        let sphere = try Self.mesh(SCNSphere(radius: 1))
        let camera = LitCamera(position: Vec3(0, 0, 6), target: .zero, fieldOfView: 40)
        let scene = LitScene(camera: camera,
                             lights: [.omni(at: Vec3(-4, 0.5, 2.5), colorHex: "#FFFFFF", intensity: 60, size: 0.05)],
                             solids: [.box(size: Vec3(20, 20, 0.1), at: Vec3(0, 0, -1.6), material: LitStudio.floorMatte,
                                           name: "Wall"),
                                      LitSolid(name: "Ball", shape: .mesh("ball", size: Vec3(1.2, 1.2, 1.2)),
                                               position: .zero, material: LitStudio.card)],
                             air: LitAir(density: 0, dust: 0), lens: LitLens(bloom: 0, flare: 0), ambient: 0.004)
        let s = try Self.shot(scene, meshes: ["ball": sphere])
        let left = s.mean(try LightTransportMeasureTests.onScreen(Vec3(-0.4, 0, 0.4), camera))
        let right = s.mean(try LightTransportMeasureTests.onScreen(Vec3(0.4, 0, 0.4), camera))
        #expect(left > right * 4, "lit side \(left) vs shaded side \(right)")
        // Its shadow on the wall, where the light says, against the lit wall
        // further out on the same side.
        let wall = LitPlane(point: Vec3(0, 0, -1.55), normal: Vec3(0, 0, 1))
        let light = LitLight.omni(at: Vec3(-4, 0.5, 2.5))
        let shade = try #require(light.shadow(of: .zero, on: wall))
        let inShade = s.mean(try LightTransportMeasureTests.onScreen(shade, camera))
        let open = s.mean(try LightTransportMeasureTests.onScreen(Vec3(shade.x, shade.y + 1.6, shade.z), camera))
        #expect(inShade < open * 0.3, "shadow \(inShade) vs open wall \(open)")
    }

    /// A graphics chip with no ray tracing of its own (GitHub's runners, any
    /// Mac in a virtual machine) walks a tree of boxes instead, and draws the
    /// same sphere, lit side, shade and shadow, as the chip's own ray tracing.
    /// Before 2026-12-07 such a chip dropped every mesh from the picture.
    @Test func walkingTheTreeInSoftwareDrawsTheSamePicture() throws {
        let sphere = try Self.mesh(SCNSphere(radius: 1))
        let camera = LitCamera(position: Vec3(0, 0, 6), target: .zero, fieldOfView: 40)
        let scene = LitScene(camera: camera,
                             lights: [.omni(at: Vec3(-4, 0.5, 2.5), colorHex: "#FFFFFF", intensity: 60, size: 0.05)],
                             solids: [.box(size: Vec3(20, 20, 0.1), at: Vec3(0, 0, -1.6), material: LitStudio.floorMatte,
                                           name: "Wall"),
                                      LitSolid(name: "Ball", shape: .mesh("ball", size: Vec3(1.2, 1.2, 1.2)),
                                               position: .zero, material: LitStudio.card)],
                             air: LitAir(density: 0, dust: 0), lens: LitLens(bloom: 0, flare: 0), ambient: 0.004)
        let quality = LightTransport.Quality(samples: 24, airSteps: 1, bounces: 1, samplesPerPass: 8)
        let soft = try #require(LightTransport(meshesInSoftware: true))
        #expect(soft.softMeshes)
        let s = Shot(try #require(soft.render(scene, size: Self.size, quality: quality, meshes: ["ball": sphere])).image)
        let left = s.mean(try LightTransportMeasureTests.onScreen(Vec3(-0.4, 0, 0.4), camera))
        let right = s.mean(try LightTransportMeasureTests.onScreen(Vec3(0.4, 0, 0.4), camera))
        #expect(left > right * 4, "software: lit side \(left) vs shaded side \(right)")
        // Beside the chip's own, where it has one: the same picture.
        if let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing {
            let chip = try #require(LightTransport(device: device, meshesInSoftware: false))
            let c = Shot(try #require(chip.render(scene, size: Self.size, quality: quality,
                                                  meshes: ["ball": sphere])).image)
            var diff = 0.0
            for i in 0..<s.linear.count { diff += Double(abs(s.linear[i] - c.linear[i])) }
            diff /= Double(s.linear.count)
            #expect(diff < 0.004, "mean difference \(diff)")
        }
    }

    /// A picture on a mesh's surface shows on it, at its texture places.
    @Test func aMeshWearsItsPicture() throws {
        let red = ModelRenderTests.solid(16, 16, red: 1, green: 0, blue: 0)
        let plane = SCNPlane(width: 2, height: 2)
        var m = try Self.mesh(plane)
        m.surfaces[0].picture = red
        m.surfaces[0].color = SIMD3(1, 1, 1)
        let camera = LitCamera(position: Vec3(0, 0, 4), target: .zero, fieldOfView: 40)
        let scene = LitScene(camera: camera,
                             lights: [.omni(at: Vec3(1.6, 1.4, 2), colorHex: "#FFFFFF", intensity: 30, size: 0.05)],
                             solids: [LitSolid(name: "Sign", shape: .mesh("sign", size: Vec3(2, 2, 0)),
                                               position: .zero)],
                             air: LitAir(density: 0, dust: 0), lens: LitLens(bloom: 0, flare: 0), ambient: 0.01)
        let lt = try #require(LightTransportMeasureTests.renderer)
        let frame = try #require(lt.render(scene, size: Self.size,
                                           quality: LightTransport.Quality(samples: 4, airSteps: 1, bounces: 0),
                                           meshes: ["sign": m]))
        let pixel = try #require(Self.rgb(frame.image, at: CGPoint(x: Self.size.width / 2, y: Self.size.height / 2)))
        #expect(pixel.r > 0.4 && pixel.g < pixel.r * 0.2 && pixel.b < pixel.r * 0.2, "\(pixel)")
    }

    /// A screen glows in the dark: a surface marked as glowing is seen with
    /// no light on it at all.
    @Test func aScreenGlowsWithNoLightOnIt() throws {
        let plane = SCNPlane(width: 2, height: 2)
        var m = try Self.mesh(plane)
        m = m.dressed(screens: ["Body": ModelRenderTests.solid(8, 8, red: 0, green: 0.6, blue: 1)])
        let camera = LitCamera(position: Vec3(0, 0, 4), target: .zero, fieldOfView: 40)
        let scene = LitScene(camera: camera, lights: [],
                             solids: [LitSolid(name: "Screen", shape: .mesh("s", size: Vec3(2, 2, 0)), position: .zero)],
                             air: LitAir(density: 0, dust: 0), lens: LitLens(bloom: 0, flare: 0), ambient: 0)
        let lt = try #require(LightTransportMeasureTests.renderer)
        let frame = try #require(lt.render(scene, size: Self.size,
                                           quality: LightTransport.Quality(samples: 2, airSteps: 1, bounces: 0),
                                           meshes: ["s": m]))
        let pixel = try #require(Self.rgb(frame.image, at: CGPoint(x: Self.size.width / 2, y: Self.size.height / 2)))
        #expect(pixel.b > 0.5 && pixel.r < 0.15, "\(pixel)")
    }

    static func rgb(_ image: CGImage, at p: CGPoint) -> (r: Double, g: Double, b: Double)? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let data = ctx.data else { return nil }
        ctx.draw(image, in: CGRect(x: -p.x, y: -(CGFloat(image.height) - p.y), width: CGFloat(image.width),
                                   height: CGFloat(image.height)))
        let b = data.assumingMemoryBound(to: UInt8.self)
        return (Double(b[0]) / 255, Double(b[1]) / 255, Double(b[2]) / 255)
    }

    @Test("A mesh past the most it brings leaves out its smallest triangles, never a piece of a wide face")
    func thinningKeepsTheWideFaces() {
        // Every other triangle is a metre wide, the rest a millimetre.
        var positions: [SIMD3<Float>] = []
        for i in 0..<100 {
            let l: Float = i % 2 == 0 ? 1 : 0.001
            positions += [SIMD3(0, 0, Float(i)), SIMD3(l, 0, Float(i)), SIMD3(0, l, Float(i))]
        }
        var mesh = LitMesh(positions: positions, normals: Array(repeating: SIMD3(0, 0, 1), count: 300),
                           uvs: Array(repeating: .zero, count: 300), surfaceOfTriangle: Array(repeating: 0, count: 100),
                           surfaces: [], surfaceNames: [], extent: .zero)
        mesh.thin(to: 60)
        #expect(mesh.triangleCount == 60)
        let wide = (0..<60).filter { mesh.positions[$0 * 3 + 1].x == 1 }
        #expect(wide.count == 50)
        // A creature sculpted down to its scales is four million, and the scales
        // are the smallest of them.
        #expect(LitMesh.mostTriangles >= 5_000_000)
    }
}
