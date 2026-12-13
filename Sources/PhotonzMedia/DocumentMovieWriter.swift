import AVFoundation
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import PhotonzCore
import UniformTypeIdentifiers

// Writing a DOCUMENT out as a video (`docs/design/video.md` §8).
//
// `VideoExporter` writes a recording out: one source file, a cut list and a
// crop, re-timed by AVFoundation. It cannot say a piece carried into a
// different order, a held frame, a piece at double speed, a second sound layer
// with a level line on it or an arrow drawn over the picture, because none of
// those are things one source file can be asked for. This writes the other
// kind of file: **a photograph of the document at every moment, in order.**
//
// The split that makes it small:
//
// - *What the picture at a moment looks like* is not this file's business. The
//   caller hands in a closure that answers it, and in the app that closure is
//   the very renderer the canvas draws with, handed
//   `PhotonzDocument.drawn(atTimeMS:)`. So the exported frame and the frame on
//   screen cannot be two different pictures.
// - *What it sounds like* is not this file's business either. `AudioMixdown`
//   already turns `PhotonzDocument.audioMix()` into a mix with the volume ramps
//   on it, and its own comment said video export would take that unchanged when
//   it arrived. It does: the very function Export Sound calls writes the mix,
//   and this lays it beside the pictures. So a mix that sounds right on its own
//   sounds right in the video, because it IS the same file.
// - *Which moments and how big* is `DocumentVideoExport.plan`, which is pure
//   and tested without writing a file at all.
//
// The last step is a PASSTHROUGH copy of both tracks into one container, so the
// pictures are never compressed twice and the sound is byte for byte the mix.
// (Feeding both into one `AVAssetWriter` would be one pass fewer, and it
// deadlocks: a writer holds one input back until the other catches up, and the
// pictures cannot be interleaved with a mix that is not made yet.)
public enum DocumentMovieWriter {

    /// What a moment of the document looks like. Nil means the frame could not
    /// be made, and the one before it stands in rather than a hole appearing.
    public typealias FrameSource = @Sendable (Int) async -> CGImage?

    /// A moment of the document drawn straight into the buffer the encoder
    /// reads (the plan's size, in `pixelFormat(for:)` of its codec: 32BGRA
    /// for H.264, 10-bit packed RGB for HEVC). False means it could not be
    /// drawn, and the frame before it stands in.
    public typealias FrameDrawer = @Sendable (Int, CVPixelBuffer) async -> Bool

    /// Where the pictures of an MP4 come from.
    public enum Pictures: Sendable {
        /// Each moment as a picture, drawn into the encoder's buffer here.
        case images(FrameSource)
        /// Each moment drawn into the encoder's buffer by the caller, so a
        /// picture made on the GPU never comes back to the CPU between being
        /// drawn and being encoded: on a Retina recording that round trip was
        /// a third of every frame (measured 2026-11-16).
        case drawnInto(FrameDrawer)

        /// The same pictures on a clock that runs on from nought through
        /// `stretches`, one after another, each moment read from the stretch
        /// it falls in.
        func joined(_ stretches: [Range<Int>]) -> Pictures {
            @Sendable func at(_ ms: Int) -> Int {
                var start = 0
                for stretch in stretches {
                    if ms < start + stretch.count { return stretch.lowerBound + ms - start }
                    start += stretch.count
                }
                return (stretches.last?.upperBound ?? 1) - 1
            }
            switch self {
            case .images(let frames): return .images { ms in await frames(at(ms)) }
            case .drawnInto(let draw): return .drawnInto { ms, buffer in await draw(at(ms), buffer) }
            }
        }
    }

    public enum WriteError: Error {
        /// A plan with nothing in it: a document with no time.
        case nothingToWrite
        /// AVFoundation would not take the file.
        case writerFailed(String)
        /// Not one frame could be made, so there is no video to write.
        case noFrames
    }

    /// Write the document out as an MP4.
    ///
    /// `onProgress` is called with how much of it is done, nought to one, off
    /// the main actor. Cancelling the task stops the write and takes the
    /// half-written file with it, so a cancelled export leaves the disk as it
    /// found it.
    ///
    /// Three steps, in this order: photograph the document into a silent movie,
    /// write the mix out as one sound file, and lay the two beside each other
    /// in one container without touching either. The last step is a passthrough
    /// copy, so the pictures are never compressed twice and the mix in the file
    /// is byte for byte the mix Export Sound would have written.
    ///
    /// A picture whose stretches say it would land over its budget is held to
    /// it (`MovieCompression`), which costs a few seconds of
    /// writing stretches before the write itself; an easy one is written
    /// unheld, exactly as it always was.
    public static func write(plan: VideoFramePlan, mix: [AudioMixSegment],
                             soundURLs: [UUID: URL], to destination: URL,
                             frames: @escaping FrameSource,
                             onProgress: (@Sendable (Double) -> Void)? = nil) async throws {
        try await write(plan: plan, mix: mix, soundURLs: soundURLs, to: destination,
                        pictures: .images(frames), onProgress: onProgress)
    }

    /// The same, with the pictures drawn however `pictures` says.
    ///
    /// - slowPictures: the pictures are slow to make (a set under a real
    ///   light, about a second a frame at 720p). The file is written once,
    ///   unheld, and weighed as it lands rather than weighed first by
    ///   writing stretches of it, which drew about half a 30 second film a
    ///   second time; one that lands over its budget is written again from
    ///   itself, held to it (`heldToBudget`).
    public static func write(plan: VideoFramePlan, mix: [AudioMixSegment],
                             soundURLs: [UUID: URL], to destination: URL,
                             pictures frames: Pictures, slowPictures: Bool = false,
                             onProgress: (@Sendable (Double) -> Void)? = nil) async throws {
        guard !plan.isEmpty else { throw WriteError.nothingToWrite }
        // Weighing the stretches is the first twentieth of the bar, so a long
        // document's card is seen moving from the start.
        let weighShare = slowPictures ? 0 : 0.05
        let holds = slowPictures ? false : try await holdsToBudget(plan: plan, frames: frames) { done in
            onProgress?(done * weighShare)
        }
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("photonz-export-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        try? FileManager.default.removeItem(at: destination)

        let silent = scratch.appendingPathComponent("picture.mp4")
        // The pictures are nearly all of the work, so they are nearly all of
        // the bar. What is left covers the sound and the join.
        let pictureShare = mix.isEmpty ? 1.0 : 0.9
        do {
            try await writeSilentMovie(plan: plan, to: silent, frames: frames,
                                       holdsToBudget: holds) { done in
                onProgress?(weighShare + done * (pictureShare - weighShare))
            }
            try Task.checkCancellation()
            if slowPictures {
                try await heldToBudget(silent, plan: plan, scratch: scratch)
                try Task.checkCancellation()
            }
            guard !mix.isEmpty else {
                try FileManager.default.moveItem(at: silent, to: destination)
                onProgress?(1)
                return
            }
            let sound = scratch.appendingPathComponent("sound.m4a")
            try await AudioMixdown.write(mix, urls: soundURLs, to: sound)
            try Task.checkCancellation()
            try await join(picture: silent, sound: sound, to: destination)
            onProgress?(1)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    /// A picture written unheld that landed over its budget
    /// (`VideoExportSample.holdsToBudget`), written again from its own frames
    /// with the encoder held to it, in place. One under its budget is left
    /// as it is. Reading the frames back is seconds; drawing them was the
    /// slow part, and is not done again.
    static func heldToBudget(_ picture: URL, plan: VideoFramePlan, scratch: URL) async throws {
        let landed = (try? picture.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard VideoExportSample.holdsToBudget(pictureBytes: landed, budgetBytes: pictureBudget(plan)),
              let stream = await MovieFrameStream(url: picture) else { return }
        let reading = StreamBox(stream)
        let held = scratch.appendingPathComponent("picture-held.mp4")
        let start = plan.startMS
        try await writeSilentMovie(plan: plan, to: held,
                                   frames: .images { ms in reading.frame(atMS: ms - start) },
                                   holdsToBudget: true, onProgress: nil)
        try FileManager.default.removeItem(at: picture)
        try FileManager.default.moveItem(at: held, to: picture)
    }

    /// A pass through a file read one frame after another by the one write
    /// asking for them in order, so never by two at once: the `@unchecked`
    /// is that promise.
    private final class StreamBox: @unchecked Sendable {
        let stream: MovieFrameStream
        init(_ stream: MovieFrameStream) { self.stream = stream }
        func frame(atMS ms: Int) -> CGImage? { stream.frame(atMS: ms) }
    }

    /// What an MP4 of `span` of the document will weigh at this choice, found
    /// by writing stretches of it and counting them up (`VideoExportSample`),
    /// for the Export sheet to say before anybody commits to the whole write.
    ///
    /// The budget alone is not the answer: on a page of text scrolling past
    /// the encoder cannot be held to it (`MovieCompression`). The stretches are
    /// written without sound, and the mix is written whole beside them exactly
    /// as the export writes it and counted as it lands. Nothing is left on the
    /// disk.
    public static func weigh(span: Range<Int>, canvasSize: CGSize,
                             quality: VideoExportQuality, size: VideoExportSize? = nil,
                             codec: VideoCodec = .h264,
                             mix: [AudioMixSegment] = [], soundURLs: [UUID: URL] = [:],
                             frames: @escaping FrameSource,
                             onProgress: (@Sendable (Double) -> Void)? = nil) async throws -> Int {
        try await weigh(span: span, canvasSize: canvasSize, quality: quality, size: size,
                        codec: codec, mix: mix, soundURLs: soundURLs, pictures: .images(frames),
                        onProgress: onProgress)
    }

    /// The same, with the pictures drawn however `pictures` says.
    public static func weigh(span: Range<Int>, canvasSize: CGSize,
                             quality: VideoExportQuality, size: VideoExportSize? = nil,
                             codec: VideoCodec = .h264,
                             mix: [AudioMixSegment] = [], soundURLs: [UUID: URL] = [:],
                             pictures frames: Pictures,
                             onProgress: (@Sendable (Double) -> Void)? = nil) async throws -> Int {
        let plan = DocumentVideoExport.plan(range: span, canvasSize: canvasSize, format: .mp4,
                                            quality: quality, size: size, codec: codec)
        guard !plan.isEmpty else { return 0 }
        var picture = try await pictureEstimate(plan: plan, frames: frames,
                                                holdsToBudget: false, onProgress: onProgress)
        // The export holds a picture that would overshoot, so the weigh says
        // what the held one comes to.
        if VideoExportSample.holdsToBudget(pictureBytes: picture,
                                           budgetBytes: pictureBudget(plan)) {
            picture = try await pictureEstimate(plan: plan, frames: frames,
                                                holdsToBudget: true, onProgress: nil)
        }
        guard picture > 0 else { return 0 }
        var soundBytes = 0
        if !mix.isEmpty {
            let sound = FileManager.default.temporaryDirectory
                .appendingPathComponent("photonz-weigh-sound-\(UUID().uuidString).m4a")
            defer { try? FileManager.default.removeItem(at: sound) }
            try Task.checkCancellation()
            try await AudioMixdown.write(mix, urls: soundURLs, to: sound)
            soundBytes = (try? sound.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        }
        return picture + soundBytes
    }

    /// What the picture is allowed for the whole plan.
    private static func pictureBudget(_ plan: VideoFramePlan) -> Int {
        guard plan.videoBitsPerSecond > 0 else { return 0 }
        return Int((Double(plan.videoBitsPerSecond) * Double(plan.durationMS) / 8000).rounded())
    }

    /// Whether this write should be held to its budget: only where its
    /// stretches, written unheld, say the picture would overshoot it
    /// (`VideoExportSample.holdsToBudget`).
    private static func holdsToBudget(plan: VideoFramePlan, frames: Pictures,
                                      onProgress: (@Sendable (Double) -> Void)?) async throws
        -> Bool {
        guard plan.videoBitsPerSecond > 0 else { return false }
        let picture = try await pictureEstimate(plan: plan, frames: frames,
                                                holdsToBudget: false, onProgress: onProgress)
        return VideoExportSample.holdsToBudget(pictureBytes: picture,
                                               budgetBytes: pictureBudget(plan))
    }

    /// What the picture of the whole plan would come to, from its stretches
    /// written one after another behind a warm-up
    /// (`VideoExportSample.writingOrder`).
    private static func pictureEstimate(plan: VideoFramePlan, frames: Pictures,
                                        holdsToBudget: Bool,
                                        onProgress: (@Sendable (Double) -> Void)?) async throws
        -> Int {
        let span = plan.startMS..<(plan.startMS + plan.durationMS)
        let order = VideoExportSample.writingOrder(of: span)
        guard !order.stretches.isEmpty else { return 0 }
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("photonz-weigh-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let written = order.stretches.reduce(0) { $0 + $1.count }
        if order.stretches == [span] {
            // Short enough to write whole: the scratch file is the export's
            // own picture, warm-up and all.
            try await writeSilentMovie(plan: plan, to: scratch, frames: frames,
                                       holdsToBudget: holdsToBudget, onProgress: onProgress)
        } else {
            // Every stretch one after another in one file, behind the warm-up:
            // the file's own clock runs on from nought, and each moment of it
            // is read from the stretch it falls in.
            let joined = frames.joined(order.stretches)
            let run = VideoFramePlan(
                frameCount: max(1, Int((Double(written) / 1000 * plan.fps).rounded())),
                fps: plan.fps, size: plan.size, durationMS: written,
                videoBitsPerSecond: plan.videoBitsPerSecond,
                audioBitsPerSecond: plan.audioBitsPerSecond, startMS: 0, codec: plan.codec)
            try await writeSilentMovie(plan: run, to: scratch, frames: joined,
                                       holdsToBudget: holdsToBudget, onProgress: onProgress)
        }
        let pictureBytes = await MovieCompression.pictureBytes(of: scratch,
                                                               fromMS: order.countedFromMS)
        return VideoExportSample.estimate(pictureBytes: pictureBytes,
                                          sampledMS: written - order.countedFromMS,
                                          spanMS: span.count)
    }

    /// The document photographed at every moment of the plan, with no sound on
    /// it yet.
    private static func writeSilentMovie(plan: VideoFramePlan, to destination: URL,
                                         frames: Pictures, holdsToBudget: Bool,
                                         onProgress: (@Sendable (Double) -> Void)?) async throws {
        // On the hardware encoder, waiting for it when the Mac's sessions are
        // all taken: the software one does not keep to the budget
        // (`HardwareEncoder`).
        let (writer, (input, adaptor)) = try await HardwareEncoder.start(
            at: destination,
            wouldNotStart: { WriteError.writerFailed($0.map(String.init(describing:)) ?? "it would not start") }
        ) { hardware in
            let writer = try AVAssetWriter(outputURL: destination, fileType: .mp4)
            var settings = videoSettings(plan: plan, holdsToBudget: holdsToBudget)
            if hardware { settings[AVVideoEncoderSpecificationKey] = HardwareEncoder.required }
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            input.expectsMediaDataInRealTime = false
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: input,
                sourcePixelBufferAttributes: [
                    kCVPixelBufferPixelFormatTypeKey as String: pixelFormat(for: plan.codec),
                    kCVPixelBufferWidthKey as String: Int(plan.size.width),
                    kCVPixelBufferHeightKey as String: Int(plan.size.height),
                    // On a surface the GPU can draw into, so a frame drawn
                    // there is handed to the encoder without a copy.
                    kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
                    kCVPixelBufferMetalCompatibilityKey as String: true,
                ])
            guard writer.canAdd(input) else {
                throw WriteError.writerFailed("the file will not take a picture track")
            }
            writer.add(input)
            return (writer, (input, adaptor))
        }
        writer.startSession(atSourceTime: .zero)
        do {
            try await writePictures(plan: plan, frames: frames, writer: writer, input: input,
                                    adaptor: adaptor, onProgress: onProgress)
        } catch {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
        // The last picture stays up until the document ends, so the file runs
        // as long as the document rather than stopping a frame early.
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(plan.durationMS),
                                               timescale: 1000))
        await writer.finishWriting()
        guard writer.status == .completed else {
            try? FileManager.default.removeItem(at: destination)
            throw WriteError.writerFailed(
                writer.error.map(String.init(describing:)) ?? "it did not finish")
        }
    }

    /// The picture and the sound in one file, neither of them re-encoded.
    static func join(picture: URL, sound: URL, to destination: URL) async throws {
        let composition = AVMutableComposition()
        let pictureAsset = AVURLAsset(url: picture)
        guard let source = try? await pictureAsset.loadTracks(withMediaType: .video).first,
              let track = composition.addMutableTrack(withMediaType: .video,
                                                      preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw WriteError.writerFailed("the pictures could not be read back") }
        let length = try await pictureAsset.load(.duration)
        try track.insertTimeRange(CMTimeRange(start: .zero, duration: length),
                                  of: source, at: .zero)

        let soundAsset = AVURLAsset(url: sound)
        if let heard = try? await soundAsset.loadTracks(withMediaType: .audio).first,
           let lane = composition.addMutableTrack(withMediaType: .audio,
                                                  preferredTrackID: kCMPersistentTrackID_Invalid) {
            let heardLength = (try? await soundAsset.load(.duration)) ?? length
            // Never longer than the picture: a mix that runs past the last
            // frame would leave the file playing a black nothing.
            let kept = CMTimeMinimum(heardLength, length)
            try? lane.insertTimeRange(CMTimeRange(start: .zero, duration: kept),
                                      of: heard, at: .zero)
        }

        guard let session = AVAssetExportSession(asset: composition,
                                                 presetName: AVAssetExportPresetPassthrough)
        else { throw WriteError.writerFailed("the two could not be put in one file") }
        try await session.export(to: destination, as: .mp4)
    }

    /// The same pictures and sound in another container, copied rather than
    /// encoded again: an edit saved over a QuickTime recording in history is
    /// written as an MP4 and handed over as a `.mov`, so the file is what its
    /// name says (`HistoryVideoSave`).
    public static func rewrap(_ movie: URL, to destination: URL, as fileType: AVFileType) async throws {
        try? FileManager.default.removeItem(at: destination)
        guard let session = AVAssetExportSession(asset: AVURLAsset(url: movie),
                                                 presetName: AVAssetExportPresetPassthrough)
        else { throw WriteError.writerFailed("the movie could not be put in another file") }
        try await session.export(to: destination, as: fileType)
    }

    /// Write the same frames out as an animated GIF or HEIC.
    ///
    /// The picture half of the recording export's animated path, aimed at a
    /// document: same planner, same containers, same loop-forever behaviour,
    /// and no sound because neither format can hold any.
    public static func writeAnimated(plan: VideoFramePlan, format: RecordingFormat,
                                     to destination: URL, frames: FrameSource,
                                     onProgress: (@Sendable (Double) -> Void)? = nil) async throws {
        guard !plan.isEmpty else { throw WriteError.nothingToWrite }
        guard let utType = animatedUTType(for: format) else {
            throw WriteError.writerFailed("\(format.rawValue) is not an animated picture")
        }
        try? FileManager.default.removeItem(at: destination)
        guard let dest = CGImageDestinationCreateWithURL(destination as CFURL, utType,
                                                         plan.frameCount, nil) else {
            throw WriteError.writerFailed("the file could not be opened for writing")
        }
        CGImageDestinationSetProperties(dest, containerProperties(for: format) as CFDictionary)
        let delays = frameDelays(for: format, plan: plan)

        var wroteAny = false
        var owed: TimeInterval = 0
        for index in 0..<plan.frameCount {
            if Task.isCancelled {
                try? FileManager.default.removeItem(at: destination)
                throw CancellationError()
            }
            // A frame that could not be drawn hands its time to the next one,
            // so the file still runs as long as the edit.
            owed += delays[index]
            guard let picture = await frames(plan.documentTimeMS(at: index)) else { continue }
            let frameProps = frameProperties(for: format, delay: owed)
            owed = 0
            CGImageDestinationAddImage(dest, fitted(picture, to: plan.size), frameProps as CFDictionary)
            wroteAny = true
            onProgress?(Double(index + 1) / Double(plan.frameCount))
        }
        guard wroteAny, CGImageDestinationFinalize(dest) else {
            try? FileManager.default.removeItem(at: destination)
            throw WriteError.noFrames
        }
    }

    // MARK: - The picture

    private static func writePictures(plan: VideoFramePlan, frames: Pictures,
                                      writer: AVAssetWriter,
                                      input: AVAssetWriterInput,
                                      adaptor: AVAssetWriterInputPixelBufferAdaptor,
                                      onProgress: (@Sendable (Double) -> Void)?) async throws {
        let width = Int(plan.size.width), height = Int(plan.size.height)
        var wroteAny = false
        var last: CGImage?
        var lastBuffer: CVPixelBuffer?
        // Our own pool, never the adaptor's (`WriterFramePool`).
        let framePool = WriterFramePool.make(for: adaptor)
        for index in 0..<plan.frameCount {
            try Task.checkCancellation()
            // The document's moment, which is the file's own counted on from
            // the In where the export keeps to the marks.
            let ms = plan.documentTimeMS(at: index)
            let buffer: CVPixelBuffer
            switch frames {
            case .images(let source):
                let picture = await source(ms) ?? last
                guard let picture else { continue }
                last = picture
                try await waitUntilHungry(input, writer: writer)
                guard let pool = framePool,
                      let drawn = plan.codec == .h264
                        ? pixelBuffer(from: picture, pool: pool, width: width, height: height)
                        : deepPixelBuffer(from: picture, pool: pool)
                else { continue }
                buffer = drawn
            case .drawnInto(let draw):
                // Drawn before waiting on the encoder, so the two overlap.
                guard let pool = framePool else { continue }
                var fresh: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &fresh)
                if let fresh, await draw(ms, fresh) {
                    buffer = fresh
                    lastBuffer = fresh
                } else if let lastBuffer {
                    // The file holds the frame before for one frame: a
                    // stutter, so say where, for whoever goes looking.
                    NSLog("Export: the frame at \(ms) ms could not be drawn; the one before it is held")
                    buffer = lastBuffer
                } else {
                    continue
                }
                try await waitUntilHungry(input, writer: writer)
            }
            // Where the picture sits on the file's own clock. Milliseconds,
            // because the document's clock is milliseconds and rounding it into
            // a frame-rate timebase is how a long export drifts.
            let at = CMTime(value: CMTimeValue(plan.timeMS(at: index)), timescale: 1000)
            adaptor.append(buffer, withPresentationTime: at)
            wroteAny = true
            onProgress?(Double(index + 1) / Double(plan.frameCount))
        }
        guard wroteAny else { throw WriteError.noFrames }
        // The last picture is on screen until the document ends, so the file
        // runs as long as the document rather than stopping a frame early.
        input.markAsFinished()
    }

    /// Waits for the encoder to take another picture.
    private static func waitUntilHungry(_ input: AVAssetWriterInput,
                                        writer: AVAssetWriter) async throws {
        while !input.isReadyForMoreMediaData {
            try Task.checkCancellation()
            // A writer that has given up never becomes hungry again, so
            // without this the export waits for it forever with nothing on
            // screen moving. Say what it said instead.
            guard writer.status == .writing else {
                throw WriteError.writerFailed(
                    writer.error.map(String.init(describing:))
                        ?? "it stopped taking pictures")
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    /// What the encoder is asked for. The budget comes from the plan rather
    /// than being left to AVFoundation, so the Export sheet can say what the
    /// file will weigh before anybody commits to it (`VideoExportRecipe`).
    static func videoSettings(plan: VideoFramePlan,
                              holdsToBudget: Bool) -> [String: Any] {
        var settings: [String: Any] = [
            AVVideoCodecKey: plan.codec == .hevc10 ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: Int(plan.size.width),
            AVVideoHeightKey: Int(plan.size.height),
            // The pictures are drawn in sRGB, and the file says so (`MovieColour`).
            AVVideoColorPropertiesKey: MovieColour.properties,
        ]
        guard plan.videoBitsPerSecond > 0 else { return settings }
        settings[AVVideoCompressionPropertiesKey] = MovieCompression.properties(
            bitsPerSecond: plan.videoBitsPerSecond, fps: plan.fps, holdsToBudget: holdsToBudget,
            codec: plan.codec)
        return settings
    }

    /// What the encoder's buffers hold for each codec.
    ///
    /// H.264 takes 8-bit BGRA, as it always has. 10-bit HEVC takes 10-bit
    /// packed RGB: the same four bytes a pixel, so a frame costs no more
    /// memory or bandwidth, and Core Image draws its half-float composite
    /// straight into it, so the 10 bits run from the renderer into the file
    /// (`HEVCTenBitExportTests`). Measured 2026-12-06 against 10-bit 4:2:0
    /// and half float: all three gave the same steps in the file and the same
    /// speed, and this one leaves the colour conversion to the encoder exactly
    /// where the 8-bit path leaves it, so the two files cannot disagree about
    /// colour.
    public static func pixelFormat(for codec: VideoCodec) -> OSType {
        switch codec {
        case .h264: return kCVPixelFormatType_32BGRA
        case .hevc10: return kCVPixelFormatType_ARGB2101010LEPacked
        }
    }

    /// Draws a picture into a 10-bit buffer. A CGContext cannot write 10-bit
    /// packed pixels, so Core Image does it, laid on black and fitted to the
    /// buffer as `pixelBuffer(from:)` does for 8 bits. A picture that is only
    /// 8 bits deep stays 8 bits of detail in a 10-bit file; the deep path is
    /// `Pictures.drawnInto`.
    private static let deepContext = CIContext(options: [.cacheIntermediates: false])

    private static func deepPixelBuffer(from image: CGImage, pool: CVPixelBufferPool) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
              let buffer else { return nil }
        let target = CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(buffer),
                            height: CVPixelBufferGetHeight(buffer))
        guard image.width > 0, image.height > 0 else { return nil }
        let picture = CIImage(cgImage: image)
            .transformed(by: CGAffineTransform(scaleX: target.width / CGFloat(image.width),
                                               y: target.height / CGFloat(image.height)))
            .composited(over: CIImage(color: .black).cropped(to: target))
            .cropped(to: target)
        let destination = CIRenderDestination(pixelBuffer: buffer)
        destination.colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
        destination.alphaMode = .none
        guard let task = try? deepContext.startTask(toRender: picture, to: destination),
              (try? task.waitUntilCompleted()) != nil
        else { return nil }
        return buffer
    }

    private static func pixelBuffer(from image: CGImage, pool: CVPixelBufferPool,
                                    width: Int, height: Int) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
              let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
                | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        // **Clear it first.** Buffers come out of a pool, so the one handed
        // over still holds whatever frame used it last, and a picture is drawn
        // OVER what is there rather than replacing it. Without this, a frame
        // with nothing on it — a document whose music runs past its last clip —
        // comes out as the previous picture, which reads as a freeze frame
        // nobody asked for. A movie has no transparency to keep, so what shows
        // through an empty frame is black.
        let whole = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(whole)
        // A frame that is not exactly the file's size is drawn to fit it rather
        // than refused: the canvas is the truth about what the picture is, and
        // a rounded-to-even movie size is a pixel off it at most.
        context.interpolationQuality = .high
        context.draw(image, in: whole)
        return buffer
    }

    /// The picture at the size the file wants, where it is not already.
    private static func fitted(_ image: CGImage, to size: CGSize) -> CGImage {
        let width = Int(size.width.rounded()), height = Int(size.height.rounded())
        guard width > 0, height > 0, image.width != width || image.height != height else { return image }
        guard let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return image }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage() ?? image
    }

    // MARK: - ImageIO property maps

    private static func animatedUTType(for format: RecordingFormat) -> CFString? {
        switch format {
        case .gif: return UTType.gif.identifier as CFString
        case .heic: return "public.heics" as CFString
        case .mp4: return nil
        }
    }

    private static func containerProperties(for format: RecordingFormat) -> [CFString: Any] {
        switch format {
        case .gif: return [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]]
        case .heic: return [kCGImagePropertyHEICSDictionary: [kCGImagePropertyHEICSLoopCount: 0]]
        case .mp4: return [:]
        }
    }

    /// How long each frame is held, in seconds. A GIF's are whole hundredths
    /// spread so they add up to the edit (`GIFFrameTiming`); a HEIC keeps
    /// whatever it is given, so every frame is 1/fps.
    private static func frameDelays(for format: RecordingFormat, plan: VideoFramePlan) -> [TimeInterval] {
        guard format == .gif else { return Array(repeating: plan.frameDelay, count: plan.frameCount) }
        return plan.gifDelaysInHundredths.map { Double($0) / 100 }
    }

    private static func frameProperties(for format: RecordingFormat,
                                        delay: TimeInterval) -> [CFString: Any] {
        switch format {
        case .gif:
            return [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFUnclampedDelayTime: delay]]
        case .heic:
            return [kCGImagePropertyHEICSDictionary: [kCGImagePropertyHEICSUnclampedDelayTime: delay]]
        case .mp4:
            return [:]
        }
    }
}
