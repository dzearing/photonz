import CoreGraphics
import Foundation
import Metal
import PhotonzCore
@testable import PhotonzRender
import Testing

/// What the tracer keeps for a picture or a mesh is only ever that one's.
///
/// It was kept under where the picture sat in memory, and the picture itself
/// was let go: the next one made could land in the same place and be drawn as
/// the one before it. A glass pane stood in front of another document's dark
/// wall, about once in eight full test runs here and most runs on GitHub
/// (2026-12-12 to 2026-12-25).
@Suite("Real light: what is kept for a picture is that picture's")
struct LightTransportKeptThingsTests {
    static func plain(_ red: UInt8) throws -> CGImage {
        let c = try #require(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.setFillColor(CGColor(srgbRed: CGFloat(red) / 255, green: 0, blue: 0, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        return try #require(c.makeImage())
    }

    @Test func aPictureIsNeverDrawnAsOneLetGoBeforeIt() throws {
        let tracer = try #require(LightTransport())
        var wrong = 0
        for k in 0..<400 {
            try autoreleasepool {
                let red = UInt8(k % 250)
                let texture = try #require(tracer.pictureTexture(try Self.plain(red)))
                var pixel = [UInt8](repeating: 0, count: 4)
                texture.getBytes(&pixel, bytesPerRow: 4, from: MTLRegionMake2D(20, 20, 1, 1), mipmapLevel: 0)
                if pixel[0] != red { wrong += 1 }
            }
        }
        #expect(wrong == 0, "\(wrong) of 400 pictures were drawn as another")
    }

    @Test func aPictureStillThereIsReadOnce() throws {
        let tracer = try #require(LightTransport())
        let picture = try Self.plain(90)
        let first = try #require(tracer.pictureTexture(picture))
        #expect(tracer.pictureTexture(picture) === first)
    }

    /// Where the graphics chip cannot trace meshes itself (a Mac in a
    /// virtual machine) they are walked through a tree, kept the same way.
    @Test func aMeshIsNeverWalkedAsOneLetGoBeforeIt() throws {
        let tracer = try #require(LightTransport(meshesInSoftware: true))
        var wrong = 0
        for k in 0..<400 {
            try autoreleasepool {
                let mesh = CarStudio.lit(SolidPrimitive(kind: .box, depth: 0.1 + Double(k) * 0.01, height: 1).mesh(detail: .coarse))
                let local = try #require(tracer.localMesh(mesh, name: "mesh \(k)"))
                let tree = try #require(tracer.softTree(local, mesh: mesh))
                if tree.corners != mesh.positions.map({ SIMD4($0, 0) }) { wrong += 1 }
            }
        }
        #expect(wrong == 0, "\(wrong) of 400 meshes were walked as another")
    }
}
