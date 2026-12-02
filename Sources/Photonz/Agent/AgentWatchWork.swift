import AppKit
import PhotonzCore
import PhotonzMedia
import PhotonzRender

/// What `watch_video` does in the running app (`AgentWatch.swift`): the span
/// drawn frame by frame through the export's own `DocumentFrames` and mixed
/// through the export's own `AudioMixdown`, measured by `VideoWatch`, and
/// answered as a report and one sheet of the frames that matter.
@MainActor
enum AgentWatchWork {

    typealias Failure = AgentWork.Failure
    typealias Answer = AgentWork.Answer

    /// How wide the frames motion is read on are: plenty to see a stutter,
    /// small enough that two minutes of them weigh a few megabytes.
    static let motionWidth: CGFloat = 256
    /// How wide a frame is when a line of type is read against it.
    static let typeWidth: CGFloat = 640
    /// The most lines whose letters are followed frame by frame, and the most
    /// frames each.
    static let mostSteadyLines = 8
    static let mostSteadyFrames = 30
    static let sheetCellWidth: CGFloat = 320

    static func answer(_ id: String?, _ call: AgentWatchCall) async throws -> Answer {
        let editor = try AgentDocuments.editor(id).get()
        guard let document = editor.document, document.hasTime else {
            throw Failure("watch_video watches a video; this document has no time in it.")
        }
        let length = document.documentDurationMS
        let from = min(call.fromMS ?? 0, max(0, length - 1))
        let to = min(call.toMS ?? length, length)
        guard to > from else { throw Failure("watch_video: that stretch is empty; the video is \(AgentContactSheet.label(ms: length)) long.") }
        guard to - from <= AgentWatchCall.longestMS else {
            throw Failure("watch_video: watch at most 120 s at a time; give fromSeconds and toSeconds.")
        }
        let plan = DocumentVideoExport.plan(range: from..<to, canvasSize: document.canvasSize,
                                            format: .mp4, quality: .high)
        let frameMS = max(1, Int((1000 / plan.fps).rounded()))
        let times = (0..<plan.frameCount).map { plan.documentTimeMS(at: $0) }
        guard times.count > 1 else { throw Failure("watch_video: that stretch is shorter than two frames.") }

        // The frames, small and grey, and which lines of type each shows.
        let canvas = document.canvasSize
        let small = CGSize(width: motionWidth, height: max(1, (motionWidth * canvas.height / max(1, canvas.width)).rounded()))
        let frames = DocumentFrames(document: document, store: editor.store,
                                    movieURLs: MovieLibrary.shared.urls(in: document), size: small, streaming: true)
        var greys: [VideoWatch.Grey] = []
        var shown: [(ms: Int, text: [(id: UUID, text: String)])] = []
        var flatIsFault: [Bool] = []
        greys.reserveCapacity(times.count)
        for ms in times {
            let picture = await frames.frame(atMS: ms)
            greys.append(grey(picture, size: small))
            let moment = document.drawn(atTimeMS: ms)
            shown.append((ms, VideoWatch.textShown(in: moment)))
            flatIsFault.append(VideoWatch.flatIsFault(in: moment))
        }
        frames.putTheStoreBack()
        let changes = [0] + zip(greys, greys.dropFirst()).map { VideoWatch.change($0, $1) }
        let tones = greys.map(VideoWatch.tone)
        greys.removeAll()

        // Where a step is the edit's own: a cut and its transition, and a
        // picture or line coming on or going off.
        let cuts = document.transitionCuts().filter { $0.atMS > from && $0.atMS < to }
        var meant: [ClosedRange<Int>] = cuts.map { cut in
            let reach = (cut.cut.transition?.lengthMS ?? 0) + frameMS
            return (cut.atMS - reach)...(cut.atMS + reach)
        }
        document.forEachLayer { layer in
            guard let time = layer.time, !layer.isSoundOnly else { return }
            for edge in [time.inMS, time.outMS] where edge > from && edge < to {
                meant.append((edge - frameMS)...(edge + frameMS))
            }
        }

        // The beats: the music Photonz has heard, else what was passed in.
        let grid = editor.musicGrid
        let sections = (grid?.sections ?? []).filter { $0.inMS >= from && $0.inMS < to }

        // The lines of type: how well each reads over what is behind it, and
        // whether its letters hold together as it moves. A line's entrance
        // steps on purpose (a letter at a time), so it is the edit's own.
        let lines = VideoWatch.lines(shown: shown, frameMS: frameMS)
        var entrances: [ClosedRange<Int>] = []
        for line in lines {
            if let id = UUID(uuidString: line.layer), let entrance = VideoWatch.entrance(of: id, in: document),
               entrance.upperBound > entrance.lowerBound {
                entrances.append(entrance)
                meant.append((entrance.lowerBound - frameMS)...(entrance.upperBound + frameMS))
            }
        }
        var contrast: [String: (read: VideoWatch.TypeContrast, atMS: Int)] = [:]
        var slip: [String: Double] = [:]
        let exportScale = plan.size.width / max(1, canvas.width)
        for (index, line) in lines.enumerated() {
            guard let id = UUID(uuidString: line.layer) else { continue }
            let middle = (line.inMS + line.outMS) / 2
            if contrast[line.layer] == nil,
               let read = await typeContrast(of: id, in: document, store: editor.store, atMS: middle) {
                contrast[line.layer] = (read, middle)
            }
            if index < mostSteadyLines, slip[line.layer] == nil,
               let layer = document.layer(id: id), !VideoWatch.lettersMoveOnTheirOwn(layer),
               let read = steadiness(of: id, in: document, store: editor.store, line: line, frameMS: frameMS,
                                     scale: exportScale) {
                slip[line.layer] = read
            }
        }

        // The sound, mixed as the export mixes it.
        let mix = AudioMixSegment.windowed(document.audioMix(), to: from..<to)
        var sound: VideoWatch.Sound?
        if !mix.isEmpty {
            let urls = await SoundLibrary.shared.readyURLs(for: mix)
            sound = try await AudioMixdown.samples(of: mix, urls: urls, lengthMS: to - from, rate: 32_000)
        }
        // The reveal: asked for, else a marker named Drop or Reveal, else the
        // music's drop.
        let named = document.markers.first {
            ["drop", "reveal"].contains($0.name.lowercased().trimmingCharacters(in: .whitespaces))
        }?.atMS
        let drop = sections.first { $0.kind.lowercased().contains("drop") }?.inMS

        let (report, moments) = VideoWatchReport.make(.init(
            fromMS: from, toMS: to, fps: plan.fps, frameMS: frameMS, timesMS: times, changes: changes, tones: tones,
            meant: meant,
            cuts: cuts.map { .init(atMS: $0.atMS, transition: $0.cut.transition?.kind.rawValue,
                                   lengthMS: $0.cut.transition?.lengthMS ?? 0) },
            beatsMS: grid.map { $0.beats.map(\.ms) } ?? call.beatsMS ?? [],
            barsMS: grid.map { $0.bars.map(\.ms) } ?? call.barsMS ?? [],
            beatSource: grid != nil ? "music" : (call.beatsMS?.isEmpty == false ? "supplied" : "none"),
            bpm: grid?.bpm, parts: sections.map { ($0.kind, $0.inMS) }, lines: lines,
            contrast: contrast, slip: slip, sound: sound, revealMS: call.revealMS ?? named ?? drop,
            pictures: call.pictures, flatIsFault: flatIsFault,
            cutPicturesMS: cuts.map { cut in
                VideoWatchReport.settledMS(cutMS: cut.atMS, transitionMS: cut.cut.transition?.lengthMS ?? 0,
                                           frameMS: frameMS, entrances: entrances)
            }))
        sound = nil
        let json = String(decoding: try report.encoded(), as: UTF8.self)
        guard call.pictures, !moments.isEmpty else { return Answer(content: [.text(json)]) }
        let sheet = await self.sheet(document, store: editor.store, moments: moments)
        guard let sheet, let data = ImageCodec.encode(sheet, format: .png) else { return Answer(content: [.text(json)]) }
        return Answer(content: [.text(json), .png(data)])
    }

    // MARK: Frames

    /// A frame as grey values, on black as the file shows it.
    private static func grey(_ picture: CGImage?, size: CGSize) -> VideoWatch.Grey {
        let width = Int(size.width), height = Int(size.height)
        var values = [UInt8](repeating: 0, count: width * height)
        if let picture {
            values.withUnsafeMutableBytes { raw in
                guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                              bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
                context.interpolationQuality = .medium
                context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
        }
        return VideoWatch.Grey(values: values, width: width, height: height)
    }

    /// RGBA bytes of a picture, top row first.
    private static func rgba(_ picture: CGImage, width: Int, height: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        bytes.withUnsafeMutableBytes { raw in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return bytes
    }

    /// A line of type drawn alone with nothing round it (no plate, no
    /// highlight, no shadow): where its letters are.
    private static func letters(of id: UUID, in document: PhotonzDocument, store: ImageStore, atMS ms: Int,
                                scale: CGFloat) -> CGImage? {
        var bare = document
        bare.updateLayer(id: id) { layer in
            layer.style.shadows = []
            if case .text(var words) = layer.content {
                words.plateHex = nil
                words.plateEndHex = nil
                words.plateGradient = nil
                words.highlight = nil
                layer.content = .text(words)
            }
        }
        return DocumentRenderer(forStills: true).render(bare.drawn(atTimeMS: ms), store: store, only: id, scale: scale)
    }

    /// The coverage of each pixel of a picture drawn on clear.
    private static func coverage(_ picture: CGImage, width: Int, height: Int) -> [UInt8] {
        let bytes = rgba(picture, width: width, height: height)
        return (0..<(width * height)).map { bytes[$0 * 4 + 3] }
    }

    private static func typeContrast(of id: UUID, in document: PhotonzDocument, store: ImageStore,
                                     atMS ms: Int) async -> VideoWatch.TypeContrast? {
        let scale = typeWidth / max(1, document.canvasSize.width)
        guard let frame = await AgentWork.frame(of: document, store: store, atMS: ms, scale: scale),
              let alone = letters(of: id, in: document, store: store, atMS: ms, scale: scale) else { return nil }
        let width = frame.width, height = frame.height
        guard alone.width == width, alone.height == height else { return nil }
        // Small type: a cap height under 3% of the picture's height.
        var small = false
        if case .text(let words)? = document.layer(id: id)?.content {
            small = words.fontSize * 0.7 < document.canvasSize.height * 0.03
        }
        return VideoWatch.typeContrast(frame: rgba(frame, width: width, height: height),
                                       ink: coverage(alone, width: width, height: height),
                                       width: width, height: height, small: small)
    }

    /// How far the letters of a line slip against one another while it holds
    /// (from the middle of its time to a fifth of a second before it goes),
    /// drawn at the export's size (`LetterSteadiness`).
    private static func steadiness(of id: UUID, in document: PhotonzDocument, store: ImageStore,
                                   line: VideoWatch.Line, frameMS: Int, scale: CGFloat) -> Double? {
        // Once it has arrived, from the middle of its time at the earliest.
        let arrived = VideoWatch.entrance(of: id, in: document)?.upperBound ?? line.inMS
        let start = max((line.inMS + line.outMS) / 2, arrived + frameMS), end = line.outMS - 200
        guard end - start >= frameMS * 6 else { return nil }
        var marks: [[LetterSteadiness.Mark]] = []
        var ms = start
        while ms < end, marks.count < mostSteadyFrames {
            guard let alone = letters(of: id, in: document, store: store, atMS: ms, scale: scale) else { return nil }
            marks.append(LetterSteadiness.marks(in: coverage(alone, width: alone.width, height: alone.height),
                                                width: alone.width, height: alone.height))
            ms += frameMS
        }
        let read = LetterSteadiness(marks)
        // Letters that touch cannot be followed one by one.
        guard read.unread * 2 < marks.count else { return nil }
        return read.slip
    }

    // MARK: The sheet

    private static func sheet(_ document: PhotonzDocument, store: ImageStore,
                              moments: [VideoWatch.Moment]) async -> CGImage? {
        let layout = AgentContactSheet.layout(count: moments.count, columns: min(4, moments.count),
                                              cellWidth: sheetCellWidth, pictureSize: document.canvasSize)
        guard let pictureSize = layout.pictures.first?.size,
              let context = CGContext(data: nil, width: Int(layout.size.width), height: Int(layout.size.height),
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 0.12, alpha: 1))
        context.fill(CGRect(origin: .zero, size: layout.size))
        let frames = DocumentFrames(document: document, store: store,
                                    movieURLs: MovieLibrary.shared.urls(in: document), size: pictureSize)
        defer { frames.putTheStoreBack() }
        let height = layout.size.height
        for (index, moment) in moments.enumerated() {
            let box = layout.pictures[index]
            let flipped = CGRect(x: box.minX, y: height - box.maxY, width: box.width, height: box.height)
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fill(flipped)
            if let shown = await frames.frame(atMS: moment.ms) { context.draw(shown, in: flipped) }
            let label = layout.labels[index]
            AgentWork.draw(AgentContactSheet.label(ms: moment.ms) + " " + moment.why.rawValue, in: context,
                           at: CGPoint(x: label.minX + 2, y: height - label.maxY + 6))
        }
        return context.makeImage()
    }
}
