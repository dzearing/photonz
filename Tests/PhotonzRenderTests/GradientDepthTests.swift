import CoreGraphics
import CoreImage
import CoreVideo
import Foundation
import PhotonzCore
@testable import PhotonzRender
import Testing

/// **A gradient fill is drawn deeper than 8 bits** (task
/// `export-a-video-in-10-bit-hevc-so-a-dark-gradient`).
///
/// A 10-bit file can only be as smooth as the picture handed to it. A shape's
/// gradient was baked into an 8-bit bitmap, so a slow dark ramp reached the
/// composite already in steps (sRGB 16 to 48 across 1080 rows: 33 steps, each
/// 33 rows tall) and a 10-bit HEVC export wrote those same steps. A gradient
/// is now baked at 16 bits a channel, kept on its GPU surface at 16 bits, and
/// reaches a 10-bit buffer with four times the steps. A flat colour has no
/// steps to lose and stays 8 bits, so nothing else costs more memory.
@Suite("Gradient fills keep more than 8 bits")
struct GradientDepthTests {

    static let box = CGSize(width: 64, height: 1080)

    static func shape(gradient: Bool) -> AnnotationContent {
        var content = AnnotationContent(shape: .rectangle, strokeWidth: 0, colorHex: "#101010",
                                        start: .zero, end: CGPoint(x: box.width, y: box.height))
        content.fill = gradient
            ? Paint(hex: "#101010", kind: .linear,
                    stops: [GradientStop(hex: "#101010", position: 0), GradientStop(hex: "#303030", position: 1)],
                    angle: 180)
            : Paint(hex: "#202020")
        return content
    }

    /// How many values the middle column holds once drawn into a 10-bit
    /// packed buffer, the kind a 10-bit HEVC export draws into.
    static func tenBitLevels(_ image: CIImage, height: Int) throws -> Int {
        var made: CVPixelBuffer?
        let attributes: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]
        CVPixelBufferCreate(nil, 8, height, kCVPixelFormatType_ARGB2101010LEPacked, attributes as CFDictionary, &made)
        let buffer = try #require(made)
        let destination = CIRenderDestination(pixelBuffer: buffer)
        destination.colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
        destination.alphaMode = .none
        let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.extendedSRGB) as Any])
        let middle = image.transformed(by: CGAffineTransform(translationX: -image.extent.midX + 4, y: -image.extent.minY))
        try context.startTask(toRender: middle.cropped(to: CGRect(x: 0, y: 0, width: 8, height: height)),
                              to: destination).waitUntilCompleted()
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let base = try #require(CVPixelBufferGetBaseAddress(buffer))
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        var seen = Set<UInt32>()
        for y in 2..<(height - 2) {
            seen.insert(((base + y * stride).assumingMemoryBound(to: UInt32.self)[4] >> 10) & 0x3FF)
        }
        return seen.count
    }

    @Test("A gradient is baked at 16 bits a channel; a flat fill stays 8")
    func gradientIsDeep() throws {
        let deep = try #require(AnnotationRasterizer.rasterize(Self.shape(gradient: true), size: Self.box))
        let flat = try #require(AnnotationRasterizer.rasterize(Self.shape(gradient: false), size: Self.box))
        #expect(deep.bitsPerComponent == 16)
        #expect(flat.bitsPerComponent == 8)
    }

    @Test("The ramp reaches a 10-bit buffer with four times the 8-bit steps, straight and off its GPU surface")
    func rampKeepsItsSteps() throws {
        let deep = try #require(AnnotationRasterizer.rasterize(Self.shape(gradient: true), size: Self.box))
        let height = deep.height
        let straight = try Self.tenBitLevels(CIImage(cgImage: deep), height: height)
        let kept = try #require(FrameOnASurface.keep(deep))
        let onSurface = try Self.tenBitLevels(kept, height: height)
        // 33 steps of 8 bits; 10 bits hold up to four times that.
        print("[gradient depth] sRGB 16 to 48 over \(height) rows in a 10-bit buffer: "
              + "\(straight) values from the bitmap, \(onSurface) off its surface")
        #expect(straight > 33 * 3)
        #expect(onSurface == straight, "the GPU surface lost depth: \(onSurface) against \(straight)")
    }
}
