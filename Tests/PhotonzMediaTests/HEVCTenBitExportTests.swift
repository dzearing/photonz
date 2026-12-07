import AVFoundation
import CoreGraphics
import Foundation
import PhotonzCore
@testable import PhotonzMedia
import PhotonzRender
import Testing
import VideoToolbox

/// **A 10-bit HEVC export keeps a dark gradient smooth** (task
/// `export-a-video-in-10-bit-hevc-so-a-dark-gradient`).
///
/// Three things are checked, each on a real 1080p file at the Export sheet's
/// High quality, drawn the way the app draws an export: the renderer's
/// composite written straight into the encoder's buffer
/// (`DocumentMovieWriter.Pictures.drawnInto`).
///
/// - The buffer handed to the encoder is 10 bits deep and the renderer fills
///   it with 10 bits of ramp, not 8 bits shifted up.
/// - The file, decoded at more than 10 bits, holds four times the steps of the
///   H.264 file of the same ramp.
/// - Under each of the six looks, with the look's grain OFF so the depth alone
///   has to do it, the bands are at most three quarters as tall as the H.264
///   file's: the bar `GrainBandingExportTests` holds grain to.
///
/// Every file is read back through one reader, at half float, so both codecs
/// are measured by the same ruler.
@Suite("10-bit HEVC export keeps a dark gradient smooth", .serialized)
struct HEVCTenBitExportTests {

    static let folder = TestTone.scratch()
    static let canvas = CGSize(width: 1920, height: 1080)
    static let lengthMS = 400

    /// A slow grey ramp in the dark, top to bottom: sRGB 16 to 48, so 33
    /// steps of 8 bits across 1080 rows.
    static func greyRamp() -> PhotonzDocument {
        let paint = Paint(hex: "#101010", kind: .linear,
                          stops: [GradientStop(hex: "#101010", position: 0),
                                  GradientStop(hex: "#303030", position: 1)],
                          angle: 180)
        var content = AnnotationContent(shape: .rectangle, strokeWidth: 0, colorHex: paint.hex,
                                        start: .zero, end: CGPoint(x: canvas.width, y: canvas.height))
        content.fill = paint
        var layer = Layer(name: "Ramp", content: .annotation(content), frame: CGRect(origin: .zero, size: canvas))
        layer.time = LayerTime(inMS: 0, outMS: lengthMS, sourceInMS: 0)
        var document = PhotonzDocument(canvasSize: canvas, layers: [layer])
        document.durationMS = lengthMS
        return document
    }

    /// The document written to a 1080p MP4 at High in `codec`, drawn into the
    /// encoder's own buffer as the app's export draws it.
    static func write(_ document: PhotonzDocument, codec: VideoCodec, to name: String,
                      onBuffer: (@Sendable (CVPixelBuffer) -> Void)? = nil) async throws -> URL {
        let plan = DocumentVideoExport.plan(durationMS: document.durationMS ?? lengthMS, canvasSize: canvas,
                                            format: .mp4, quality: .high, size: .p1080, codec: codec)
        let out = folder.appendingPathComponent(name)
        try await DocumentMovieWriter.write(plan: plan, mix: [], soundURLs: [:], to: out,
                                            pictures: .drawnInto { ms, buffer in
            let drawn = DocumentRenderer().render(document.drawn(atTimeMS: ms), store: ImageStore(),
                                                  scale: 1, into: buffer)
            onBuffer?(buffer)
            return drawn
        })
        return out
    }

    /// One channel of every frame of the file, decoded at half float, as raw
    /// half-float bit patterns, rows top first.
    static func decoded(_ url: URL, channel: Int) async throws -> [(data: [UInt16], width: Int, height: Int)] {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw TestTone.Failure.noBuffer }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_64RGBAHalf,
        ])
        reader.add(output)
        reader.startReading()
        var frames: [(data: [UInt16], width: Int, height: Int)] = []
        while let sample = output.copyNextSampleBuffer() {
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddress(buffer) else { continue }
            let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
            let stride = CVPixelBufferGetBytesPerRow(buffer)
            var data = [UInt16](repeating: 0, count: width * height)
            for y in 0..<height {
                let row = (base + y * stride).assumingMemoryBound(to: UInt16.self)
                for x in 0..<width { data[y * width + x] = row[x * 4 + channel] }
            }
            frames.append((data, width, height))
        }
        return frames
    }

    /// The tallest run of one exact value down each of `columns` columns, the
    /// median of them, as `GrainBandingExportTests.bandHeight` reads it, with
    /// one difference: pure black is not a band. Cinematic Dark, Neon Night
    /// and Mono Accent take the top third of Midnight's ramp to black (0.000
    /// in every channel, both codecs, measured 2026-12-06), which is the look
    /// crushing its shadows, a flat field no bit depth changes; counted, it
    /// read as a 374 row "band" in H.264 and 344 in HEVC. The run starts again
    /// after it, for both codecs alike.
    static func bandHeight(_ picture: (data: [UInt16], width: Int, height: Int), columns: Int = 40) -> Int {
        var runs: [Int] = []
        for step in 0..<columns {
            let x = picture.width / 4 + step * (picture.width / 2) / columns
            var longest = 0, current = 0
            var last: UInt16?
            for y in 40..<(picture.height - 40) {
                let value = picture.data[y * picture.width + x]
                // Half float nought, either sign.
                guard value & 0x7FFF != 0 else { current = 0; last = nil; continue }
                current = value == last ? current + 1 : 1
                last = value
                longest = max(longest, current)
            }
            runs.append(longest)
        }
        return runs.sorted()[runs.count / 2]
    }

    /// The middle band height over every frame of the file.
    static func typicalBandHeight(of url: URL, channel: Int) async throws -> Int {
        let heights = try await decoded(url, channel: channel).map { bandHeight($0) }.sorted()
        return heights.isEmpty ? 0 : heights[heights.count / 2]
    }

    /// How many different values one column down the middle of the picture
    /// holds.
    static func levels(_ picture: (data: [UInt16], width: Int, height: Int)) -> Int {
        let x = picture.width / 2
        return Set((0..<picture.height).map { picture.data[$0 * picture.width + x] }).count
    }

    // MARK: -

    @Test("The encoder is asked for HEVC Main10 on 10-bit buffers; H.264 is as it was")
    func settings() {
        let deep = DocumentVideoExport.plan(durationMS: 1000, canvasSize: Self.canvas, format: .mp4,
                                            quality: .high, codec: .hevc10)
        let settings = DocumentMovieWriter.videoSettings(plan: deep, holdsToBudget: false)
        #expect(settings[AVVideoCodecKey] as? AVVideoCodecType == .hevc)
        let compression = settings[AVVideoCompressionPropertiesKey] as? [String: Any]
        #expect(compression?[AVVideoProfileLevelKey] as? String == kVTProfileLevel_HEVC_Main10_AutoLevel as String)
        #expect(DocumentMovieWriter.pixelFormat(for: .hevc10) == kCVPixelFormatType_ARGB2101010LEPacked)

        let plain = DocumentVideoExport.plan(durationMS: 1000, canvasSize: Self.canvas, format: .mp4, quality: .high)
        let old = DocumentMovieWriter.videoSettings(plan: plain, holdsToBudget: false)
        #expect(old[AVVideoCodecKey] as? AVVideoCodecType == .h264)
        #expect((old[AVVideoCompressionPropertiesKey] as? [String: Any])?[AVVideoProfileLevelKey] as? String
                == AVVideoProfileLevelH264HighAutoLevel)
        #expect(DocumentMovieWriter.pixelFormat(for: .h264) == kCVPixelFormatType_32BGRA)
    }

    /// What the renderer wrote into the first buffer the encoder was handed.
    final class FirstBuffer: @unchecked Sendable {
        // @unchecked: written once by the drawer, read after the write ends.
        var format: OSType = 0
        var levels = 0
    }

    /// How many values a column of a 10-bit packed or 8-bit BGRA buffer holds
    /// in its green channel.
    static func bufferLevels(_ buffer: CVPixelBuffer) -> Int {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return 0 }
        let stride = CVPixelBufferGetBytesPerRow(buffer), x = CVPixelBufferGetWidth(buffer) / 2
        var seen = Set<UInt32>()
        for y in 0..<CVPixelBufferGetHeight(buffer) {
            let pixel = (base + y * stride).assumingMemoryBound(to: UInt32.self)[x]
            if CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_ARGB2101010LEPacked {
                seen.insert((pixel >> 10) & 0x3FF)
            } else {
                seen.insert((pixel >> 8) & 0xFF)
            }
        }
        return seen.count
    }

    @Test("10 bits run from the renderer into the file: nearly four times the steps of the H.264 file")
    func tenBitsAllTheWay() async throws {
        let ramp = Self.greyRamp()
        var buffers: [VideoCodec: FirstBuffer] = [:]
        var files: [VideoCodec: Int] = [:]
        for codec in VideoCodec.allCases {
            let first = FirstBuffer()
            buffers[codec] = first
            let url = try await Self.write(ramp, codec: codec, to: "ramp-\(codec.rawValue).mp4") { buffer in
                guard first.format == 0 else { return }
                first.format = CVPixelBufferGetPixelFormatType(buffer)
                first.levels = Self.bufferLevels(buffer)
            }
            let frames = try await Self.decoded(url, channel: 1)
            let middle = frames[frames.count / 2]
            files[codec] = Self.levels(middle)
        }
        let plainBuffer = buffers[.h264]?.levels ?? 0, deepBuffer = buffers[.hevc10]?.levels ?? 0
        let plainFile = files[.h264] ?? 0, deepFile = files[.hevc10] ?? 0
        print("[10-bit] sRGB 16 to 48 over 1080 rows, one column: the encoder's buffer holds \(plainBuffer) "
              + "values at 8 bits and \(deepBuffer) at 10; decoded, the H.264 file holds \(plainFile) and "
              + "the HEVC file \(deepFile)")
        #expect(buffers[.hevc10]?.format == kCVPixelFormatType_ARGB2101010LEPacked)
        // The renderer really drew 10 bits: an 8-bit picture shifted up into a
        // 10-bit buffer would hold the same 33 values.
        #expect(deepBuffer > plainBuffer * 3, "buffer: \(deepBuffer) values at 10 bits against \(plainBuffer)")
        // Four times is the ceiling, not a bar: the H.264 file already holds
        // every 8-bit level of the ramp (28 in video range), and 10 bits hold
        // four for each. Measured 2026-12-06: 106 against 28, 3.8 times. An
        // 8-bit picture in a 10-bit file reads about the same here, since the
        // encoder smooths a step into a slope, which is why the buffer is
        // checked above and the bands below.
        #expect(deepFile * 2 >= plainFile * 7, "file: \(deepFile) values against \(plainFile)")
    }

    @Test("Under every look, its grain off, a 10-bit HEVC file's bands are a quarter shorter than H.264's or better")
    // A flat black stretch is not counted as a band (`bandHeight`).
    func everyLookWithoutBands() async throws {
        var lines: [String] = []
        var failing: [String] = []
        for look in FinishLook.allCases {
            let drawing = FinishLookBandingExportTests.ramp(look, grain: false)
            var heights: [VideoCodec: Int] = [:]
            for codec in VideoCodec.allCases {
                let url = try await Self.write(drawing, codec: codec, to: "look-\(look.rawValue)-\(codec.rawValue).mp4")
                // Blue, the channel Midnight's ramp climbs furthest in.
                heights[codec] = try await Self.typicalBandHeight(of: url, channel: 2)
            }
            let plain = heights[.h264] ?? 0, deep = heights[.hevc10] ?? 0
            lines.append("\(look.title): H.264 \(plain) rows, HEVC 10-bit \(deep)")
            if deep * 4 > plain * 3 { failing.append(look.title) }
        }
        print("[10-bit] 1080p MP4 High, Midnight's ramp under each look with its grain off, tallest run of one blue value above black:\n  "
              + lines.joined(separator: "\n  "))
        #expect(failing.isEmpty, "bands survived 10 bits under \(failing)")
    }

    /// The whole finish as a person picks it, grain and all (task
    /// `a-finish-pass-for-the-whole-edit-one-look-with-g`, "a 10-bit export of
    /// a dark gradient under the finish has no visible bands"). The grain is
    /// fine at 10 bits: the runs left are a few rows of one value, as short as
    /// the 8-bit grain gets them or shorter, never a stripe.
    @Test("Under every look as it comes, grain on, a 10-bit HEVC file's bands are no taller than H.264's")
    func everyLookAsItComes() async throws {
        var lines: [String] = []
        var failing: [String] = []
        for look in FinishLook.allCases {
            let drawing = FinishLookBandingExportTests.ramp(look, grain: true)
            var heights: [VideoCodec: Int] = [:]
            for codec in VideoCodec.allCases {
                let url = try await Self.write(drawing, codec: codec, to: "finish-\(look.rawValue)-\(codec.rawValue).mp4")
                heights[codec] = try await Self.typicalBandHeight(of: url, channel: 2)
            }
            let plain = heights[.h264] ?? 0, deep = heights[.hevc10] ?? 0
            lines.append("\(look.title): H.264 \(plain) rows, HEVC 10-bit \(deep)")
            if deep > plain { failing.append(look.title) }
        }
        print("[10-bit] 1080p MP4 High, Midnight's ramp under each look as it comes (grain on), tallest run of one blue value above black:\n  "
              + lines.joined(separator: "\n  "))
        #expect(failing.isEmpty, "the finish banded more at 10 bits than at 8 under \(failing)")
    }
}
