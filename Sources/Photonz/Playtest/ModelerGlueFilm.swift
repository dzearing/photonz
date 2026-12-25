// Films the modelling view through a gesture and reads, frame by frame, how
// far what is drawn over the model is from the model (`ModelerGlue`): the
// camera behind a `modelerGesture` step's `glued`.
//
// A picture of a view at rest cannot show it: the picks and the model are both
// right once still. So this takes every frame the window server composites
// while the view turns, a point a pixel, and keeps the few numbers a frame is
// matched by rather than the frame.
//
// Probe builds only.
#if PHOTONZ_PLAYTEST
import AppKit
import CoreMedia
import PhotonzCore
import ScreenCaptureKit

final class ModelerGlueFilm: NSObject, SCStreamOutput, @unchecked Sendable {
    /// Where the model and the view cube are in the window, in points from its
    /// top left.
    private let view: CGRect
    private let cube: CGRect
    private let queue = DispatchQueue(label: "photonz.playtest.glue", qos: .userInitiated)
    private let lock = NSLock()
    private var kept: [(at: TimeInterval, frame: ModelerGlueFrame)] = []
    private var stream: SCStream?

    init(view: CGRect, cube: CGRect) {
        (self.view, self.cube) = (view, cube)
    }

    var frames: [(at: TimeInterval, frame: ModelerGlueFrame)] { lock.withLock { kept } }

    @MainActor func start(_ window: SCWindow, size: CGSize) async throws {
        let config = SCStreamConfiguration()
        config.width = Int(size.width.rounded())
        config.height = Int(size.height.rounded())
        config.minimumFrameInterval = CMTime(value: 1, timescale: 240)
        config.showsCursor = false
        config.queueDepth = 8
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB
        let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: window), configuration: config, delegate: nil)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await stream.startCapture()
        self.stream = stream
    }

    @MainActor func stop() async {
        try? await stream?.stopCapture()
        stream = nil
    }

    /// The frame a change made at `moment` settled on: one unlike `before` has
    /// come since, and then none for `quiet` seconds. Nil where none came: the
    /// film of a still window is sent a few times a second at best, and the
    /// last frame would then be of the pose before.
    @MainActor func settled(since moment: TimeInterval, unlike before: ModelerGlueFrame?, quiet: TimeInterval = 0.03) async -> ModelerGlueFrame? {
        while PlaytestWindowFilm.hostNow - moment < 0.7 {
            try? await Task.sleep(for: .milliseconds(6))
            guard let last = lock.withLock({ kept.last }), last.at > moment + 0.004, last.frame != before else { continue }
            if PlaytestWindowFilm.hostNow - last.at > quiet { return last.frame }
        }
        return nil
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let pixels = buffer.imageBuffer else { return }
        let info = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]]
        guard let raw = info?.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete else { return }
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixels) else { return }
        let row = CVPixelBufferGetBytesPerRow(pixels), height = CVPixelBufferGetHeight(pixels)
        let frame = ModelerGlueFrame(bgra: UnsafeRawBufferPointer(start: base, count: row * height), bytesPerRow: row,
                                     width: CVPixelBufferGetWidth(pixels), height: height, view: view, cube: cube)
        let at = CMTimeGetSeconds(buffer.presentationTimeStamp)
        lock.withLock { kept.append((at, frame)) }
    }
}

/// The gesture's film from its first move to the reading.
@MainActor
struct ModelerGlueMeter {
    let film: ModelerGlueFilm
    let scene: ModelerSceneNSView
    let modeler: ModelerController
    let marks: [ModelerGlueMark]
    /// Where the camera stood after each move, by how far along the gesture
    /// (which goes there and back) the hand was.
    private(set) var stood: [(along: Double, camera: ModelerCamera)] = []

    struct Unfilmed: Error, CustomStringConvertible { let description: String }

    static func start(_ marks: [ModelerGlueMark], scene: ModelerSceneNSView, modeler: ModelerController) async throws -> ModelerGlueMeter {
        guard CGPreflightScreenCaptureAccess() else {
            throw Unfilmed(description: "filming the marks needs the probe's Screen Recording grant, and it has none")
        }
        guard let window = scene.window else { throw Unfilmed(description: "the modelling view is in no window") }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let filmed = content.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) else {
            throw Unfilmed(description: "window \(window.windowNumber) is not in shareable content")
        }
        func fromTop(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX, y: window.frame.height - rect.maxY, width: rect.width, height: rect.height)
        }
        let all = fromTop(scene.convert(scene.bounds, to: nil))
        // Clear of the header, the tool bar and the cube's own corner.
        let view = CGRect(x: all.minX, y: all.minY + ModelerViewportHeader.height + 4, width: all.width - 104,
                          height: all.height - ModelerViewportHeader.height - 84)
        let cube = modeler.cubes.compactMap(\.view).first { $0.pane == scene.pane }.map { fromTop($0.convert($0.bounds, to: nil)) }
        let film = ModelerGlueFilm(view: view, cube: cube ?? .null)
        try await film.start(filmed, size: window.frame.size)
        return ModelerGlueMeter(film: film, scene: scene, modeler: modeler, marks: marks)
    }

    mutating func moved(along: Double) { stood.append((along, modeler.camera(of: scene.pane))) }

    /// The points of the model each mark marks, or its box where a mark says
    /// none of its own.
    private func anchors(_ mark: ModelerGlueMark) -> [Vec3] {
        let session = modeler.session
        var points: [Vec3] = []
        switch mark {
        case .picks:
            let picked = session.pickMarks(), hover = session.hoverMarks()
            points = picked.edges.flatMap { $0 } + picked.points + (hover?.edges.flatMap { $0 } ?? []) + (hover?.points ?? [])
            if let cage = session.cagePick?.marks(in: session.body) {
                points += cage.edges.flatMap { $0 } + cage.points + cage.outlines.flatMap { $0 }
            }
        case .measure:
            // The view turns about the point being drawn, which then stands
            // still, so the rest of the drawing speaks for it too.
            points = [session.readoutAnchor, session.inference?.point].compactMap { $0 } + (session.draft?.outline.flatMap { $0 } ?? [])
        case .dots, .cube: break
        }
        if points.isEmpty, let (lo, hi) = session.body.framingBounds() {
            points = [lo.x, hi.x].flatMap { x in [lo.y, hi.y].flatMap { y in [lo.z, hi.z].map { Vec3(x, y, $0) } } }
        }
        return points
    }

    /// Where the anchors of `mark` are drawn with the camera at `camera`.
    private func drawn(_ mark: ModelerGlueMark, _ anchors: [Vec3], _ camera: ModelerCamera) -> [CGPoint] {
        guard mark == .cube else { return anchors.map { camera.project($0, in: scene.bounds.size) ?? .zero } }
        let side = modeler.cubes.compactMap(\.view).first { $0.pane == scene.pane }?.scale ?? 20
        return ModelerViewCube.Spot.all.filter { $0.order == 3 }.map {
            CGPoint(x: $0.direction.dot(camera.right) * side, y: -$0.direction.dot(camera.up) * side)
        }
    }

    /// Films the poses again at rest, and matches the moving frames against
    /// them.
    func read(from: TimeInterval, to: TimeInterval) async -> (readings: [ModelerGlueReading], misfit: Double, frames: Int) {
        let moving = film.frames.filter { $0.at >= from && $0.at <= to }
        let home = modeler.camera(of: scene.pane)
        // Evenly along the gesture, not in time: it is slow at its ends.
        let sorted = stood.sorted { $0.along < $1.along }
        guard let low = sorted.first?.along, let high = sorted.last?.along, high > low else { return ([], 0, 0) }
        var poses: [ModelerCamera] = []
        var next = 0
        for k in 0...60 {
            let want = low + (high - low) * Double(k) / 60
            while next < sorted.count - 2, sorted[next + 1].along < want { next += 1 }
            let a = sorted[next], b = sorted[next + 1]
            let t = b.along > a.along ? min(max((want - a.along) / (b.along - a.along), 0), 1) : 0
            var pose = a.camera
            pose.target = a.camera.target + (b.camera.target - a.camera.target) * t
            pose.yaw += (b.camera.yaw - a.camera.yaw) * t
            pose.pitch += (b.camera.pitch - a.camera.pitch) * t
            pose.distance += (b.camera.distance - a.camera.distance) * t
            if poses.last != pose { poses.append(pose) }
        }
        var still: [ModelerGlueFrame] = []
        var kept: [ModelerCamera] = []
        // The far end first, thrown away: the film brings the turn's last
        // frames late, and one of those would pass for the first pose.
        if let far = poses.last { modeler.moveCamera { $0 = far } }
        let before = await film.settled(since: PlaytestWindowFilm.hostNow, unlike: nil, quiet: 0.25)
        for pose in poses {
            let moment = PlaytestWindowFilm.hostNow
            modeler.moveCamera { $0 = pose }
            guard let frame = await film.settled(since: moment, unlike: still.last ?? before) else { continue }
            still.append(frame)
            kept.append(pose)
        }
        modeler.moveCamera { $0 = home }
        await film.stop()
        let track = ModelerGlueTrack(poses: still)
        let models = moving.map { track.model($0.frame) }
        // Every frame's pose, for reading a surprise (/tmp/photonz-glue.json).
        var rows: [[String: Any]] = moving.indices.map { i in
            ["ms": ((moving[i].at - from) * 1000).rounded(), "model": models[i].map { Double($0.index) + $0.t } ?? -1,
             "misfit": models[i]?.misfit ?? -1]
        }
        let readings = marks.map { mark in
            let anchors = anchors(mark)
            let places = kept.map { drawn(mark, anchors, $0) }
            var gaps: [Double] = []
            for (row, (frame, model)) in zip(moving, models).enumerated() {
                guard let model, let over = track.mark(mark, frame.frame) else { continue }
                rows[row][mark.rawValue] = Double(over.index) + over.t
                rows[row][mark.rawValue + "Misfit"] = over.misfit
                var worst = 0.0
                for i in places.first?.indices ?? 0..<0 {
                    let line = places.map { $0[i] }
                    guard let a = model.value(line), let b = over.value(line) else { continue }
                    worst = max(worst, hypot(a.x - b.x, a.y - b.y))
                }
                gaps.append(worst)
            }
            return ModelerGlueReading(mark: mark, gaps: gaps)
        }
        let again = still.indices.compactMap { track.model(still[$0]).map { [Double($0.index) + $0.t, $0.misfit] } }
        let dump: [String: Any] = ["from": from, "to": to, "all": film.frames.map(\.at), "frames": rows, "poses": kept.map { [$0.yaw, $0.pitch, $0.distance] }, "still": again]
        if let data = try? JSONSerialization.data(withJSONObject: dump) {
            try? data.write(to: URL(fileURLWithPath: "/tmp/photonz-glue.json"))
        }
        return (readings, models.compactMap { $0?.misfit }.max() ?? 0, moving.count)
    }
}
#endif
