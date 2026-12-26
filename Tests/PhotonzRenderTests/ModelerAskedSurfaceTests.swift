import AppKit
import CoreGraphics
import Foundation
@testable import PhotonzCore
@testable import PhotonzRender
import SceneKit
import Testing

/// The corner piece Make Sharp asks for is red over just what it is blue over
/// once picked (sent back on 2026-12-26: the red was a flat shape laid over
/// the view, torn where the corner curves away and showing through the model).
@Suite("Modelling view: a piece asked for is tinted as a picked one is")
struct ModelerAskedSurfaceTests {

    static func picture(_ shape: ModelerViewport.Shape, _ display: ModelerDisplay, lit: Set<String> = [], asked: Set<String> = []) throws -> [UInt8]? {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        let scene = SCNScene()
        scene.background.contents = NSColor(white: 0.13, alpha: 1)
        let sun = SCNNode(), sky = SCNNode()
        (sun.light, sky.light) = (SCNLight(), SCNLight())
        sun.light?.type = .directional
        sun.eulerAngles = SCNVector3(-0.9, 0.55, 0)
        sky.light?.type = .ambient
        sky.light?.intensity = 420
        var look = ModelerViewport.Look(display: display, showsEdges: false, colourHex: ModeledSolid.defaultColor, lit: lit, dark: true)
        look.asked = asked
        let made = ModelerViewport.model(shape, look: look)
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 40
        camera.simdPosition = SIMD3(6, 3.2, 6.5)
        camera.simdLook(at: SIMD3(1.4, 0.6, 1), up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))
        for node in [sun, sky, camera, made.faces, made.depth].compactMap({ $0 }) { scene.rootNode.addChildNode(node) }
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = camera
        let image = renderer.snapshot(atTime: 0, with: CGSize(width: 480, height: 320), antialiasingMode: .none)
            .cgImage(forProposedRect: nil, context: nil, hints: nil)
        return ModelerViewportFaceTests.pixels(try #require(image)).bytes
    }

    @Test("Red where a pick is blue, to the pixel, on a corner that curves away", arguments: [ModelerDisplay.shaded, .textured, .xray])
    func sameShape(display: ModelerDisplay) throws {
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: Vec3(1.4, 0, 1), width: 2.8, height: 2), on: nil), .pushPull(.last, by: 1.25, newFace: false),
                      .soften(.near([Vec3(2.8, 0.6, 2)]), ModelerSoftening(.round, size: 0.3)),
                      .soften(.near([Vec3(0, 0.6, 2)]), ModelerSoftening(.round, size: 0.6)),
                      .soften(.near([Vec3(1.4, 1.25, 2), Vec3(2.8, 1.25, 1), Vec3(1.4, 1.25, 0), Vec3(0, 1.25, 1)]),
                              ModelerSoftening(.round, size: 0.4))])
        let shape = ModelerViewport.Shape(body)
        let corners = shape.mesh.surfaces.map(\.name).filter { $0.hasPrefix("Corner") }
        #expect(corners.count >= 2)
        var seen = 0
        for corner in corners {
            guard let plain = try Self.picture(shape, display), let blue = try Self.picture(shape, display, lit: [corner]),
                  let red = try Self.picture(shape, display, asked: [corner]) else { return }
            func changed(_ to: [UInt8]) -> Set<Int> {
                Set(stride(from: 0, to: plain.count, by: 4).filter { i in (0..<3).contains { abs(Int(plain[i + $0]) - Int(to[i + $0])) > 3 } })
            }
            let blues = changed(blue), reds = changed(red)
            #expect(blues.symmetricDifference(reds).count <= blues.count / 50, "\(display) \(corner): blue \(blues.count), red \(reds.count)")
            #expect(reds.allSatisfy { Int(red[$0]) + 3 >= Int(red[$0 + 2]) }, "\(display) \(corner): not red")
            if reds.count > 200 { seen += 1 }
        }
        #expect(seen >= 2)
    }
}
