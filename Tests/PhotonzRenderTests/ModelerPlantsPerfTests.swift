import AppKit
import CoreGraphics
import Foundation
import Metal
@testable import PhotonzCore
@testable import PhotonzRender
import SceneKit
import Testing

/// Plants in the modelling view (`ModelerViewportPlants.swift`): drawn as
/// plants, not boxes, in the modes that show faces; outlined as their box in
/// Wireframe and when picked; and many copies cost little, because every copy
/// of a plant shares one of four grown shapes. A garden of 50 trees and a
/// lawn orbits inside a 60 fps frame (task
/// `foliage-and-water-in-a-model-trees-shrubs-grass`).
@Suite("Modelling view: plants drawn as plants, fifty trees and a lawn at 60 fps", .serialized)
struct ModelerPlantsPerfTests {

    /// Fifty oaks, five rows of ten 8 m apart, and a lawn under them.
    static let garden: [ModelerViewport.PlantCopy] = {
        var out: [ModelerViewport.PlantCopy] = []
        for row in 0..<5 {
            for column in 0..<10 {
                let id = UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", row * 10 + column + 1)) ?? UUID()
                out.append(ModelerViewport.PlantCopy(part: id, spec: PlantSpec(kind: .broadleaf, seed: 3),
                                                     foot: SIMD3(Float(column) * 8 - 36, 0, Float(row) * 8 - 16),
                                                     size: SIMD3(6, 8, 6)))
            }
        }
        out.append(ModelerViewport.PlantCopy(part: UUID(uuidString: "00000000-0000-0000-0000-0000000000FF") ?? UUID(),
                                             spec: PlantSpec(kind: .lawn), foot: SIMD3(0, 0, 0),
                                             size: SIMD3(84, 0.06, 44)))
        return out
    }()

    /// Every node under `node` with geometry.
    static func drawn(_ node: SCNNode) -> [SCNNode] {
        var out: [SCNNode] = []
        node.enumerateHierarchy { n, _ in if n.geometry != nil { out.append(n) } }
        return out
    }

    static func triangles(_ node: SCNNode) -> Int {
        drawn(node).reduce(0) { sum, n in
            sum + (n.geometry?.elements.filter { $0.primitiveType == .triangles }.reduce(0) { $0 + $1.primitiveCount } ?? 0)
        }
    }

    @Test func fiftyTreesShareAHandfulOfGrownShapes() {
        let look = ModelerViewport.Look(display: .shaded, colourHex: ModeledSolid.defaultColor, dark: true)
        let before = ModelerViewport.PlantShapeMemo.shared.grown
        let node = ModelerViewport.plants(Self.garden, look: look)
        let grown = ModelerViewport.PlantShapeMemo.shared.grown - before
        // A tree per copy is drawn, from at most four shapes and the lawn.
        #expect(node.childNodes.count == 51)
        #expect(grown <= ModelerViewport.plantShapes + 1, "grew \(grown)")
        let trees = Self.drawn(node).filter { $0.parent?.name?.hasPrefix("Plant") == true || $0.name?.hasPrefix("Plant") == true
            || $0.parent?.parent?.name?.hasPrefix("Plant") == true }
        let geometries = Set(trees.compactMap { $0.geometry.map(ObjectIdentifier.init) })
        // Every copy shares its shape's geometry: five to draw, not 51.
        #expect(geometries.count <= ModelerViewport.plantShapes + 1, "\(geometries.count) geometries")
        #expect(Self.triangles(node) > 50 * 2000, "\(Self.triangles(node)) triangles")
        // Drawn again (the next mode switch), nothing is grown again.
        let again = ModelerViewport.PlantShapeMemo.shared.grown
        _ = ModelerViewport.plants(Self.garden, look: look)
        #expect(ModelerViewport.PlantShapeMemo.shared.grown == again)
    }

    @Test func aCopyStandsInItsBoxAndCopiesDiffer() {
        let look = ModelerViewport.Look(display: .textured, colourHex: ModeledSolid.defaultColor, dark: true)
        let node = ModelerViewport.plants(Array(Self.garden.prefix(8)), look: look)
        for (copy, placed) in zip(Self.garden.prefix(8), node.childNodes) {
            let (lo, hi) = placed.boundingBox
            let s = placed.simdScale
            let size = SIMD3<Float>(Float(hi.x - lo.x), Float(hi.y - lo.y), Float(hi.z - lo.z)) * s
            #expect(abs(size.y - copy.size.y) < 0.3, "\(size)")
            #expect(size.x <= copy.size.x * 1.05 && size.x > copy.size.x * 0.7, "\(size)")
            #expect(simd_distance(placed.simdPosition, copy.foot) < 1e-4)
        }
        // Eight copies are drawn as more than one shape.
        #expect(Set(Self.garden.prefix(8).map(\.shape)).count > 1)
    }

    @Test func wireframeOutlinesTheBoxAndAPickedPlantIsOutlined() {
        let one = [Self.garden[0]]
        let wire = ModelerViewport.plants(one, look: ModelerViewport.Look(display: .wireframe, colourHex: "#808080", dark: true))
        #expect(Self.triangles(wire) == 0 || Self.drawn(wire).allSatisfy { n in
            n.geometry?.elements.allSatisfy { $0.primitiveType != .triangles || n.geometry?.firstMaterial?.lightingModel == .constant } ?? true
        })
        #expect(!Self.drawn(wire).isEmpty, "the box's outline")
        let shaded = ModelerViewport.Look(display: .shaded, colourHex: "#808080", dark: true)
        let plain = ModelerViewport.plants(one, look: shaded)
        let picked = ModelerViewport.plants(one, look: shaded, picked: [one[0].part])
        #expect(picked.childNodes.count == plain.childNodes.count + 1, "the picked plant's box")
    }

    @Test func aModelsPlantPartsAreFoundWhereTheirBoxesStand() throws {
        var wall = ModelerBody()
        try wall.run([.draw(.rectangle(center: Vec3(0, 0, -2), width: 4, height: 0.2), on: nil),
                      .pushPull(.last, by: 2.5, newFace: false)])
        var box = ModelerBody()
        try box.run(PlantSpec.boxSteps(at: Vec3(3, 0, 1), size: Vec3(2, 3, 2.5)))
        let wallRef = ModelRef(fileExtension: ModeledSolid.fileExtension)
        let boxRef = ModelRef(fileExtension: ModeledSolid.fileExtension)
        var tree = ModelerPart(name: "Shrub", body: boxRef)
        tree.plant = PlantSpec(kind: .shrub, seed: 2)
        let wallPart = ModelerPart(name: "Wall", body: wallRef)
        let parts = ModelerPartTree([wallPart, tree])
        let bodies = [wallRef: wall, boxRef: box]
        // Only the plants, as the view asks for them.
        let plants = ModelerAssembly(loose: nil, tree: parts, leaving: [wallPart.id]) { bodies[$0] }
        let copies = ModelerViewport.plantCopies(plants)
        #expect(copies.count == 1)
        let copy = try #require(copies.first)
        #expect(copy.part == tree.id && copy.spec == .plant(PlantSpec(kind: .shrub, seed: 2)))
        #expect(simd_distance(copy.foot, SIMD3(3, 0, 1)) < 1e-3, "\(copy.foot)")
        #expect(simd_distance(copy.size, SIMD3(2, 3, 2.5)) < 1e-3, "\(copy.size)")
        #expect(copy.faces != nil)
    }

    @Test("Orbiting fifty trees and a lawn, 2030 by 1736 pixels at 4x multisampling, Shaded and Textured draw inside 16.7 ms")
    func fiftyTreesAndALawnOrbitAtSixty() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return }
        let width = 2030, height = 1736
        let scene = SCNScene()
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.zNear = 0.05
        camera.camera?.zFar = 2_000
        camera.camera?.fieldOfView = 40
        scene.rootNode.addChildNode(camera)
        renderer.pointOfView = camera
        for (type, intensity, angles) in [(SCNLight.LightType.ambient, 420.0, SCNVector3Zero),
                                          (.directional, 750, SCNVector3(-0.9, 0.55, 0))] {
            let n = SCNNode()
            n.light = SCNLight()
            n.light?.type = type
            n.light?.intensity = CGFloat(intensity)
            n.eulerAngles = angles
            scene.rootNode.addChildNode(n)
        }
        func texture(_ format: MTLPixelFormat, samples: Int, _ usage: MTLTextureUsage) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
            d.textureType = samples > 1 ? .type2DMultisample : .type2D
            d.sampleCount = samples
            d.usage = usage
            d.storageMode = .private
            return device.makeTexture(descriptor: d)
        }
        let target = try #require(texture(.bgra8Unorm, samples: 4, .renderTarget))
        let resolve = try #require(texture(.bgra8Unorm, samples: 1, [.renderTarget, .shaderRead]))
        let depth = try #require(texture(.depth32Float, samples: 4, .renderTarget))
        func draw(_ step: Int) {
            let yaw = Float(step) * 3 * .pi / 180
            camera.simdPosition = SIMD3(sin(yaw) * 60, 30, cos(yaw) * 60)
            camera.simdLook(at: SIMD3(0, 3, 0), up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = target
            pass.colorAttachments[0].resolveTexture = resolve
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].storeAction = .multisampleResolve
            pass.depthAttachment.texture = depth
            pass.depthAttachment.loadAction = .clear
            pass.depthAttachment.storeAction = .dontCare
            guard let buffer = queue.makeCommandBuffer() else { return }
            SCNTransaction.flush()
            renderer.render(atTime: CFAbsoluteTimeGetCurrent(), viewport: CGRect(x: 0, y: 0, width: width, height: height),
                            commandBuffer: buffer, passDescriptor: pass)
            buffer.commit()
            buffer.waitUntilCompleted()
        }
        _ = ModelerRoom.made(for: .studio)
        var lines: [String] = []
        for display in [ModelerDisplay.shaded, .textured] {
            let look = ModelerViewport.Look(display: display, colourHex: ModeledSolid.defaultColor,
                                            dress: ModelerViewport.Dress(light: nil), dark: true)
            let began = ContinuousClock.now
            let node = ModelerViewport.plants(Self.garden, look: look)
            let built = ModelerViewportPerfTests.ms(ContinuousClock.now - began)
            scene.rootNode.childNodes.filter { $0.name == "Plants" }.forEach { $0.removeFromParentNode() }
            scene.rootNode.addChildNode(node)
            scene.lightingEnvironment.contents = display.wearsMaterials ? ModelRenderer.studio : nil
            draw(0)
            draw(1)
            var frames: [Double] = []
            // This Mac, 2026-12-21: medians 1.1ms Shaded, 4.6ms Textured (788k
            // triangles, leaves and bark patterned); 60 fps is 16.7 ms.
            _ = MachineSpeed.checkFrames("Modelling view orbit, \(display.title), 50 trees and a lawn, 2030x1736 4x MSAA",
                                         baselineMS: 5, frames: 20) { step in
                let start = ContinuousClock.now
                draw(step + 2)
                frames.append(ModelerViewportPerfTests.ms(ContinuousClock.now - start))
            }
            frames.sort()
            let small = renderer.snapshot(atTime: 0, with: CGSize(width: 406, height: 348), antialiasingMode: .none)
            if let dump = ProcessInfo.processInfo.environment["PHOTONZ_MODELER_PERF_DUMP"], let tiff = small.tiffRepresentation {
                try? tiff.write(to: URL(fileURLWithPath: "\(dump)/garden-\(display.rawValue).tiff"))
            }
            let seen = ModelerViewportPerfTests.drawnShare(small)
            #expect(seen > 0.1, "\(display.title) drew \(seen) of the picture")
            let median = frames[frames.count / 2]
            lines.append(String(format: "%@: built %.0fms, frame median %.2fms, slowest %.2fms (%d triangles)",
                                display.title, built, median, frames.last ?? 0, Self.triangles(node)))
            if MachineSpeed.isGating { #expect(median < 16.7, "\(display.title) median \(median)") }
        }
        print("[perf] modelling view, 50 trees and a lawn, 2030x1736 4x MSAA orbit:\n  " + lines.joined(separator: "\n  "))
    }
}
