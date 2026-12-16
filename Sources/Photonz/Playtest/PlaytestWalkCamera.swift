// The camera behind a walk's `filmStart` and `filmStop` steps: it films the
// editor's window, as the screen shows it, across any stretch of a walk and
// writes a real video of the feature in use.
//
// The user, 2026-12-16: "make sure it includes not just screenshots but
// footage of usage". `PlaytestWindowFilm` keeps a few hundred small stills of
// one press; this writes every frame of minutes of work straight into an MP4
// at the display's own size, so nothing piles up in memory.
//
// A walk's events never move the real cursor, so a take of a drag would show
// the model turning with no hand on it. The camera draws the walk's pointer
// in (the Mac's own arrow, where the walk's pointer is), with a ring where it
// presses. Frames are written on a clock of their own at the take's rate: the
// window server sends a picture only when the window changes, and a pointer
// gliding over a still window has to move in the film all the same.
//
// Probe builds only.
#if PHOTONZ_PLAYTEST
import AppKit
import AVFoundation
import CoreImage
import CoreMedia
import PhotonzCore
import ScreenCaptureKit

/// Where the walk's pointer is, for the camera to draw: what a hand on the
/// trackpad would be showing. Window points, AppKit's (bottom left) way up.
final class PlaytestWalkHand: @unchecked Sendable {
    static let shared = PlaytestWalkHand()

    struct State {
        var at: CGPoint?
        var down = false
        /// Host seconds at the last press, for the ring.
        var pressedAt: TimeInterval?
        /// A glide under way: its places one a frame at `HandGlide.fps`
        /// from `start` (host seconds), leaving `from`.
        var path: [CGPoint] = []
        var from: CGPoint?
        var start: TimeInterval = 0

        /// Where the pointer is drawn at host time `now`: along the glide by
        /// the clock, the way the window server moves a real cursor however
        /// busy the app is, else where it was last put.
        func drawn(at now: TimeInterval) -> CGPoint? {
            guard !path.isEmpty, let from else { return at }
            let index = (now - start) * HandGlide.fps
            if index >= Double(path.count - 1) { return path.last }
            if index <= 0 { return from }
            let whole = Int(index)
            let a = whole == 0 ? from : path[whole - 1], b = path[whole]
            let share = CGFloat(index - Double(whole))
            return CGPoint(x: a.x + (b.x - a.x) * share, y: a.y + (b.y - a.y) * share)
        }
    }

    private let lock = NSLock()
    private var state = State()

    var now: State {
        lock.lock()
        defer { lock.unlock() }
        return state
    }

    func put(_ at: CGPoint) {
        lock.lock()
        state.at = at
        state.path = []
        lock.unlock()
    }

    /// Starts a glide from `from` through `path`, one place a frame from now;
    /// answers the host time it starts at, for the walk to keep its events in
    /// step with it.
    func follow(_ path: [CGPoint], from: CGPoint) -> TimeInterval {
        let start = PlaytestWindowFilm.hostNow
        lock.lock()
        state.path = path
        state.from = from
        state.start = start
        state.at = path.last ?? from
        lock.unlock()
        return start
    }

    func press(_ down: Bool, at: CGPoint? = nil) {
        lock.lock()
        if let at { state.at = at; state.path = [] }
        if down, !state.down { state.pressedAt = PlaytestWindowFilm.hostNow }
        state.down = down
        lock.unlock()
    }

    func forget() {
        lock.lock()
        state = State()
        lock.unlock()
    }
}

final class PlaytestWalkCamera: NSObject, SCStreamOutput, @unchecked Sendable {
    let footage: PlaytestFootage
    let url: URL
    /// The part of the window kept, in window points, AppKit's way up.
    private let crop: CGRect
    private let scale: CGFloat
    private let pointer: CGImage?
    private let hotSpot: CGPoint
    private let pointerPoints: CGSize

    private let queue = DispatchQueue(label: "photonz.playtest.walk-camera", qos: .userInitiated)
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var stream: SCStream?
    private var timer: DispatchSourceTimer?
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private let outSize: CGSize

    // Touched only on `queue`.
    private var latest: CVPixelBuffer?
    private var startedAt: TimeInterval?
    private var written = 0
    private var readings: [FootageFrame] = []
    private var stopped = false
    /// Where the pointer was drawn in the last frame, in the take's pixels.
    private var lastPointer: CGPoint?

    /// `window` is filmed; `crop` is the part of it kept, window points with
    /// AppKit's origin; `scale` pixels a point.
    @MainActor
    init(footage: PlaytestFootage, url: URL, crop: CGRect, scale: CGFloat) {
        self.footage = footage
        self.url = url
        self.crop = crop
        self.scale = scale
        let arrow = NSCursor.arrow
        var rect = NSRect(origin: .zero, size: arrow.image.size)
        pointer = arrow.image.cgImage(forProposedRect: &rect, context: nil,
                                      hints: [.ctm: AffineTransform(scale: scale)])
        hotSpot = arrow.hotSpot
        pointerPoints = arrow.image.size
        // H.264 wants even sides.
        func even(_ value: CGFloat) -> CGFloat { CGFloat(Int((value * scale).rounded()) / 2 * 2) }
        outSize = CGSize(width: even(crop.width), height: even(crop.height))
        super.init()
    }

    /// Starts filming `scWindow`, `windowSize` points.
    @MainActor
    func start(_ scWindow: SCWindow, windowSize: CGSize) async throws {
        try? FileManager.default.removeItem(at: url)
        windowWidthPoints = windowSize.width
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(outSize.width),
            AVVideoHeightKey: Int(outSize.height),
            AVVideoCompressionPropertiesKey: [
                // Sharp text in a window at full Retina size: interface
                // footage is mostly flat colour, so this is plenty.
                AVVideoAverageBitRateKey: 40_000_000,
                AVVideoExpectedSourceFrameRateKey: footage.fps,
                AVVideoMaxKeyFrameIntervalKey: footage.fps,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = true
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(outSize.width),
            kCVPixelBufferHeightKey as String: Int(outSize.height),
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
        ])
        guard writer.canAdd(input) else { throw CameraError("the video writer would not take a picture track") }
        writer.add(input)
        guard writer.startWriting() else {
            throw CameraError("the video writer would not start: \(writer.error?.localizedDescription ?? "no reason")")
        }
        writer.startSession(atSourceTime: .zero)
        self.writer = writer
        self.input = input
        self.adaptor = adaptor

        let config = SCStreamConfiguration()
        config.width = Int((windowSize.width * scale).rounded())
        config.height = Int((windowSize.height * scale).rounded())
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(footage.fps * 2))
        config.showsCursor = false
        config.queueDepth = 8
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.captureResolution = .best
        config.colorSpaceName = CGColorSpace.sRGB
        let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: scWindow),
                              configuration: config, delegate: nil)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await stream.startCapture()
        self.stream = stream

        timer = makeTicker()
    }

    /// The take's own clock. Made outside the main actor: a closure written
    /// inside `start` would be the main actor's, and the queue running it
    /// would trap on the isolation check.
    private nonisolated func makeTicker() -> DispatchSourceTimer {
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        timer.schedule(deadline: .now(), repeating: 1.0 / Double(footage.fps), leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        return timer
    }

    /// Whether the window server has handed over a picture yet.
    var hasAPicture: Bool { queue.sync { latest != nil } }

    /// Stops filming, finishes the file and reads its frames.
    @MainActor
    func stop() async -> FootageReport {
        try? await stream?.stopCapture()
        stream = nil
        let readings: [FootageFrame] = queue.sync {
            stopped = true
            timer?.cancel()
            timer = nil
            return self.readings
        }
        if let input, let writer {
            input.markAsFinished()
            await writer.finishWriting()
        }
        return FootageCheck.read(readings)
    }

    var writerError: String? { writer?.status == .failed ? writer?.error?.localizedDescription : nil }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let pixels = buffer.imageBuffer else { return }
        let info = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false)
            as? [[SCStreamFrameInfo: Any]]
        guard let raw = info?.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete else { return }
        latest = pixels
    }

    /// One frame of the film: the window's latest picture, the pointer over
    /// it, written at the take's own clock.
    private func tick() {
        guard !stopped, let latest, let input, let adaptor, let pool = adaptor.pixelBufferPool else { return }
        let now = PlaytestWindowFilm.hostNow
        if startedAt == nil { startedAt = now }
        let time = now - (startedAt ?? now)
        // A frame the encoder is not ready for is skipped, and the check
        // reads the gap it leaves.
        guard input.isReadyForMoreMediaData else { return }
        var window = CIImage(cvPixelBuffer: latest)
        // The picture is the window at `scale`; how it came to be a few
        // pixels off that is the stream's rounding, so measure from it.
        let pixelsPerPoint = window.extent.width / max(1, windowWidthPoints)
        window = window.transformed(by: CGAffineTransform(scaleX: scale / pixelsPerPoint, y: scale / pixelsPerPoint))
        if footage.pointer { window = withPointer(over: window, now: now) }
        let kept = CGRect(x: crop.minX * scale, y: crop.minY * scale, width: outSize.width, height: outSize.height)
        let frame = window.cropped(to: kept).transformed(by: CGAffineTransform(translationX: -kept.minX, y: -kept.minY))
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
        guard let out else { return }
        let background = CIImage(color: CIColor(red: 0, green: 0, blue: 0))
            .cropped(to: CGRect(origin: .zero, size: outSize))
        context.render(frame.composited(over: background), to: out,
                       bounds: CGRect(origin: .zero, size: outSize),
                       colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        let stamp = CMTime(seconds: time, preferredTimescale: 6000)
        if adaptor.append(out, withPresentationTime: stamp) {
            written += 1
            var reading = read(frame, at: time)
            if footage.pointer, let at = PlaytestWalkHand.shared.now.drawn(at: now) {
                let drawn = CGPoint(x: at.x * scale - kept.minX, y: at.y * scale - kept.minY)
                if let lastPointer { reading.pointerJump = Double(hypot(drawn.x - lastPointer.x, drawn.y - lastPointer.y)) }
                lastPointer = drawn
            }
            readings.append(reading)
        }
    }

    /// Window width in points, set once the take starts.
    var windowWidthPoints: CGFloat = 1

    /// The Mac's arrow where the walk's pointer is, and a ring where it
    /// pressed: a soft spot while the button is down, and a ring that opens
    /// and fades over a third of a second from the press.
    private func withPointer(over image: CIImage, now: TimeInterval) -> CIImage {
        let hand = PlaytestWalkHand.shared.now
        guard let at = hand.drawn(at: now) else { return image }
        var result = image
        let centre = CGPoint(x: at.x * scale, y: at.y * scale)
        if hand.down {
            result = Self.disc(at: centre, radius: 11 * scale, alpha: 0.28).composited(over: result)
        }
        if let pressedAt = hand.pressedAt {
            let age = now - pressedAt
            if age >= 0, age < 0.4 {
                let share = age / 0.4
                let radius = (10 + 18 * share) * Double(scale)
                result = Self.ring(at: centre, radius: radius, width: 2.5 * Double(scale),
                                   alpha: 0.85 * (1 - share)).composited(over: result)
            }
        }
        if let pointer {
            // The arrow's own size on screen, its hot spot on the point.
            let width = pointerPoints.width * scale, height = pointerPoints.height * scale
            let sx = width / CGFloat(pointer.width), sy = height / CGFloat(pointer.height)
            let origin = CGPoint(x: centre.x - hotSpot.x * scale, y: centre.y - (pointerPoints.height - hotSpot.y) * scale)
            let arrow = CIImage(cgImage: pointer)
                .transformed(by: CGAffineTransform(scaleX: sx, y: sy))
                .transformed(by: CGAffineTransform(translationX: origin.x, y: origin.y))
            result = arrow.composited(over: result)
        }
        return result
    }

    private static func disc(at centre: CGPoint, radius: CGFloat, alpha: Double) -> CIImage {
        let gradient = CIFilter(name: "CIRadialGradient", parameters: [
            "inputCenter": CIVector(x: centre.x, y: centre.y),
            "inputRadius0": radius * 0.7, "inputRadius1": radius,
            "inputColor0": CIColor(red: 1, green: 1, blue: 1, alpha: alpha),
            "inputColor1": CIColor(red: 1, green: 1, blue: 1, alpha: 0),
        ])
        return (gradient?.outputImage ?? CIImage.empty())
            .cropped(to: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
    }

    /// A ring: white with a dark edge inside and out, so it reads over light
    /// and dark alike.
    private static func ring(at centre: CGPoint, radius: Double, width: Double, alpha: Double) -> CIImage {
        func band(_ inner: Double, _ outer: Double, _ white: Double, _ a: Double) -> CIImage {
            let soft = 0.8
            let outerFade = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": CIVector(x: centre.x, y: centre.y),
                "inputRadius0": outer - soft, "inputRadius1": outer,
                "inputColor0": CIColor(red: white, green: white, blue: white, alpha: a),
                "inputColor1": CIColor(red: white, green: white, blue: white, alpha: 0),
            ])?.outputImage ?? CIImage.empty()
            let hole = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": CIVector(x: centre.x, y: centre.y),
                "inputRadius0": max(0, inner - soft), "inputRadius1": inner,
                "inputColor0": CIColor(red: 0, green: 0, blue: 0, alpha: 1),
                "inputColor1": CIColor(red: 0, green: 0, blue: 0, alpha: 0),
            ])?.outputImage ?? CIImage.empty()
            // Keep the outer disc where the hole is clear.
            return outerFade.applyingFilter("CISourceOutCompositing", parameters: [kCIInputBackgroundImageKey: hole])
        }
        let dark = band(radius - width * 1.6, radius + width * 0.6, 0.1, alpha * 0.5)
        let light = band(radius - width, radius, 1, alpha)
        let box = CGRect(x: centre.x - radius - width * 2, y: centre.y - radius - width * 2,
                         width: (radius + width * 2) * 2, height: (radius + width * 2) * 2)
        return light.composited(over: dark).cropped(to: box)
    }

    /// The frame read small, for `FootageCheck`.
    private func read(_ frame: CIImage, at time: Double) -> FootageFrame {
        let width = 64, height = 40
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let small = frame.transformed(by: CGAffineTransform(scaleX: CGFloat(width) / outSize.width,
                                                            y: CGFloat(height) / outSize.height))
        context.render(small, toBitmap: &bytes, rowBytes: width * 4,
                       bounds: CGRect(x: 0, y: 0, width: width, height: height),
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        func spread(_ rows: Range<Int>) -> Double {
            var values: [Double] = []
            for y in rows {
                for x in 0..<width {
                    let at = (y * width + x) * 4
                    values.append(0.299 * Double(bytes[at]) + 0.587 * Double(bytes[at + 1]) + 0.114 * Double(bytes[at + 2]))
                }
            }
            guard !values.isEmpty else { return 0 }
            let mean = values.reduce(0, +) / Double(values.count)
            return (values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(values.count)).squareRoot()
        }
        // Rows count down from the top in the bitmap.
        return FootageFrame(time: time, spread: spread(0..<height),
                            topSpread: spread(0..<height / 2), bottomSpread: spread(height / 2..<height))
    }

    struct CameraError: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }
}
#endif
