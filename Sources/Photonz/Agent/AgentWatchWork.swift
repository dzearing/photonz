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
        // Where a step is the edit's own: a cut and its transition, and a
        // picture or line coming on or going off.
        let cuts = document.transitionCuts().filter { $0.atMS > from && $0.atMS < to }
        // A transition's blink is read from its own frames while they are at
        // hand: a frame that leaves the move and comes back, or one that does
        // the whole change at once (`VideoWatch.blink(frames:...)`).
        let blinks: [VideoWatch.Blink?] = cuts.map { cut in
            guard let transition = cut.cut.transition else { return nil }
            return VideoWatch.blink(frames: greys, timesMS: times, cutMS: cut.atMS, lengthMS: transition.lengthMS,
                                    throughColour: !transition.kind.needsOverlap)
        }
        greys.removeAll()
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
        // Words of a rebuilt picture come on with it, not on a beat of their own.
        let withTheirPicture = Set(lines.compactMap { line in
            UUID(uuidString: line.layer).flatMap {
                VideoWatch.arrivesWithItsPicture($0, in: document, atMS: line.inMS, frameMS: frameMS) ? line.layer : nil
            }
        })
        var contrast: [String: (read: VideoWatch.TypeContrast, atMS: Int)] = [:]
        var slip: [String: Double] = [:]
        // Lines that come on together are read at the same moment: one frame.
        var typeFrames: [String: CGImage] = [:]
        let exportScale = plan.size.width / max(1, canvas.width)
        for (index, line) in lines.enumerated() {
            guard let id = UUID(uuidString: line.layer) else { continue }
            let middle = (line.inMS + line.outMS) / 2
            if contrast[line.layer] == nil,
               let read = await typeContrast(of: id, in: document, store: editor.store, atMS: middle,
                                             exportWidth: plan.size.width, frames: &typeFrames) {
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

        var measured = VideoWatchReport.Measured(
            fromMS: from, toMS: to, fps: plan.fps, frameMS: frameMS, timesMS: times, changes: changes, tones: tones,
            meant: meant,
            cuts: zip(cuts, blinks).map { cut, blink in
                .init(atMS: cut.atMS, transition: cut.cut.transition?.kind.rawValue,
                      lengthMS: cut.cut.transition?.lengthMS ?? 0, blink: blink)
            },
            beatsMS: grid.map { $0.beats.map(\.ms) } ?? call.beatsMS ?? [],
            barsMS: grid.map { $0.bars.map(\.ms) } ?? call.barsMS ?? [],
            beatSource: grid != nil ? "music" : (call.beatsMS?.isEmpty == false ? "supplied" : "none"),
            bpm: grid?.bpm, parts: sections.map { ($0.kind, $0.inMS) }, lines: lines,
            contrast: contrast, slip: slip, sound: sound, revealMS: call.revealMS ?? named ?? drop,
            pictures: call.pictures, flatIsFault: flatIsFault,
            cutPicturesMS: cuts.map { cut in
                VideoWatchReport.settledMS(cutMS: cut.atMS, transitionMS: cut.cut.transition?.lengthMS ?? 0,
                                           frameMS: frameMS, entrances: entrances)
            })
        measured.withTheirPicture = withTheirPicture
        measured.softWords = await softWords(in: document, store: editor.store, from: from, to: to,
                                             exportWidth: plan.size.width)
        // Every transition as one continuous tween: each piece of it drawn on
        // its own, frame by frame (`TransitionContinuitySampler`).
        measured.weirdFrames = await weirdFrames(in: document, store: editor.store, from: from, to: to,
                                                 fps: plan.fps)
        // The craft floors only the document can show (`StageFloors`): words
        // laid over a pane, a piece under the floor line, glass that reads as
        // nothing.
        measured.wordsOffFaces = StageFloors.wordsOffTheirFace(in: document).filter { $0.atMS < to }
        measured.belowTheFloor = await belowTheFloor(in: document, from: from, to: to)
        measured.offTheFloor = await offTheFloor(in: document, store: editor.store, from: from, to: to)
        measured.glass = await glass(in: document, store: editor.store, from: from, to: to)
        // A hit made by turning the music up rather than by the music.
        measured.levelJumps = VideoWatch.levelJumps(document.audioMix(), fromMS: from, toMS: to)
        let (report, moments) = VideoWatchReport.make(measured)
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
    /// highlight, no shadow): where its letters are. It is drawn in place,
    /// inside its groups, so a set turned in space carries it to where the
    /// frame draws it (`VideoWatch.lettersAlone`).
    private static func letters(of id: UUID, in document: PhotonzDocument, store: ImageStore, atMS ms: Int,
                                scale: CGFloat) -> CGImage? {
        guard let alone = VideoWatch.lettersAlone(id, in: document.drawn(atTimeMS: ms)) else { return nil }
        return DocumentRenderer(forStills: true).render(alone, store: store, scale: scale)
    }

    /// The coverage of each pixel of a picture drawn on clear.
    private static func coverage(_ picture: CGImage, width: Int, height: Int) -> [UInt8] {
        let bytes = rgba(picture, width: width, height: height)
        return (0..<(width * height)).map { bytes[$0 * 4 + 3] }
    }

    /// How well one line reads over what the frame draws round it, read
    /// where its letters are solid pixels (`VideoWatch.typeReadScale`): the
    /// frame at that scale, kept for the lines read at the same moment, and
    /// the line alone drawn only in the box round its letters.
    private static func typeContrast(of id: UUID, in document: PhotonzDocument, store: ImageStore,
                                     atMS ms: Int, exportWidth: CGFloat,
                                     frames: inout [String: CGImage]) async -> VideoWatch.TypeContrast? {
        guard case .text(let words)? = document.layer(id: id)?.content else { return nil }
        let canvas = document.canvasSize
        let small = typeWidth / max(1, canvas.width)
        let scale = VideoWatch.typeReadScale(fontSize: words.fontSize, canvasWidth: canvas.width,
                                             exportWidth: exportWidth)
        // Where the letters are, found on the small picture.
        guard let found = letters(of: id, in: document, store: store, atMS: ms, scale: small) else { return nil }
        let foundInk = coverage(found, width: found.width, height: found.height)
        guard let box = VideoWatch.inkBox(foundInk, width: found.width, height: found.height, padding: 1) else {
            return nil
        }
        let grow = scale / small
        let region = CGRect(x: box.minX * grow, y: box.minY * grow, width: box.width * grow, height: box.height * grow)
            .insetBy(dx: -8, dy: -8).integral
        let key = "\(ms)@\(scale)"
        if frames[key] == nil {
            if frames.count >= 3 { frames.removeAll() }
            frames[key] = await AgentWork.frame(of: document, store: store, atMS: ms, scale: scale)
        }
        guard let whole = frames[key] else { return nil }
        let within = region.intersection(CGRect(x: 0, y: 0, width: whole.width, height: whole.height))
        guard !within.isNull, within.width >= 1, within.height >= 1,
              let frame = whole.cropping(to: within),
              let bare = VideoWatch.lettersAlone(id, in: document.drawn(atTimeMS: ms)),
              let alone = DocumentRenderer(forStills: true).render(bare, store: store, scale: scale, region: within)
        else { return nil }
        let width = frame.width, height = frame.height
        guard alone.width == width, alone.height == height else { return nil }
        // Small type: a cap height under 3% of the picture's height.
        let smallType = words.fontSize * 0.7 < canvas.height * 0.03
        return VideoWatch.typeContrast(frame: rgba(frame, width: width, height: height),
                                       ink: coverage(alone, width: width, height: height),
                                       width: width, height: height, small: smallType)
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

    // MARK: Words in focus

    /// How often words are read for sharpness, and the most moments read.
    static let sharpnessEveryMS = 500
    static let mostSharpnessMoments = 60
    /// The widest frame they are read on: the export's own size up to 720p,
    /// where a soft line is plainly soft.
    static let sharpnessWidth: CGFloat = 1280

    /// Every line of words drawn softer than the same moment drawn flat
    /// (`LetterSharpness`, `PhotonzDocument.drawnFlatForReading`): read every
    /// half second where the camera can soften anything at all, the lines
    /// found by the recogniser on the flat frame so a line too soft to read
    /// is still found where it stands.
    private static func softWords(in document: PhotonzDocument, store: ImageStore, from: Int, to: Int,
                                  exportWidth: CGFloat) async -> [VideoWatch.SoftWords] {
        let canvas = document.canvasSize
        guard canvas.width > 0 else { return [] }
        let scale = min(exportWidth, sharpnessWidth) / canvas.width
        let flat = document.drawnFlatForReading()
        var found: [VideoWatch.SoftWords] = []
        var ms = from + sharpnessEveryMS / 2, read = 0
        while ms < to, read < mostSharpnessMoments {
            defer { ms += sharpnessEveryMS }
            guard document.drawn(atTimeMS: ms).cameraSoftens else { continue }
            read += 1
            guard let drawn = await AgentWork.frame(of: document, store: store, atMS: ms, scale: scale),
                  let crisp = await AgentWork.frame(of: flat, store: store, atMS: ms, scale: scale),
                  drawn.width == crisp.width, drawn.height == crisp.height else { continue }
            let lines = TextReader.readLines(in: crisp).map { (text: $0.words, box: $0.frame) }
            guard !lines.isEmpty else { continue }
            let size = CGSize(width: drawn.width, height: drawn.height)
            found += VideoWatch.softWords(lines: lines, frame: grey(drawn, size: size).values,
                                          flat: grey(crisp, size: size).values, width: drawn.width,
                                          height: drawn.height, atMS: ms)
        }
        return found
    }

    /// Every weird frame of every transition that runs in the stretch: a
    /// piece that pops, flickers, has its clip switched or snaps out of a
    /// blur, judged with everything else hidden, at the export's rate, drawn
    /// small (a fifth of the canvas is plenty to see a jump). Off the main
    /// thread: a reel's worth is a few seconds of drawing.
    ///
    /// Between two pictures (screenshots, stills, titles) only: a recording's
    /// frames are read as it plays, and a measure that met one half read
    /// would call the gap a pop. Every built-in transition is held to the
    /// same rule on recordings by `TransitionContinuityRenderTests`.
    private static func weirdFrames(in document: PhotonzDocument, store: ImageStore, from: Int, to: Int,
                                    fps: Double) async -> [(stretch: TransitionStretch, fault: ContinuityFault)] {
        let stretches = document.transitionStretches.filter {
            $0.endMS > from && $0.startMS < to && !$0.readsRecordings
        }
        guard !stretches.isEmpty else { return [] }
        return await Task.detached(priority: .userInitiated) {
            stretches.flatMap { stretch in
                let pieces = TransitionContinuitySampler.pieces(of: document, over: stretch, store: store,
                                                                fps: max(fps, 1), scale: 0.2)
                return TransitionContinuity.faults(in: pieces).map { (stretch: stretch, fault: $0) }
            }
        }.value
    }

    // MARK: Floors only the document can show

    /// The most moments a stretch is read for pieces under the floor line,
    /// and the closest together.
    static let mostFloorMoments = 150
    static let floorEveryMS = 200

    /// Every piece standing still under the floor line in the stretch, read
    /// off the room the real light stands up (`StageFloors.belowTheFloor`),
    /// off the main thread: a few milliseconds a moment.
    private static func belowTheFloor(in document: PhotonzDocument, from: Int,
                                      to: Int) async -> [StageFloors.BelowTheFloor] {
        guard document.light?.real != nil, document.light?.floor != nil else { return [] }
        let step = max(floorEveryMS, (to - from) / mostFloorMoments)
        let times = Array(stride(from: from, to: to, by: step))
        return await Task.detached(priority: .userInitiated) {
            StageFloors.belowTheFloor(in: document, timesMS: times)
        }.value
    }

    /// Every 3D model leaning on the floor it stands on, or hanging a little
    /// over it (`StageFloors.offTheFloor`), read at the same moments.
    private static func offTheFloor(in document: PhotonzDocument, store: ImageStore, from: Int,
                                    to: Int) async -> [StageFloors.OffTheFloor] {
        guard document.light?.real != nil, document.light?.floor != nil else { return [] }
        let step = max(floorEveryMS, (to - from) / mostFloorMoments)
        let times = Array(stride(from: from, to: to, by: step))
        return await Task.detached(priority: .userInitiated) {
            StageFloors.offTheFloor(in: document, timesMS: times,
                                    sizes: DocumentRenderer.modelSizes(in: document, store: store))
        }.value
    }

    /// How wide a frame is when a glass pane is read against what is behind
    /// it, and the most panes read: each is two small traced frames.
    static let glassWidth: CGFloat = 320
    static let mostGlass = 6

    /// Every glass pane under a real light read at the middle of its time
    /// in the stretch: the frame drawn with it and without it, compared
    /// inside where it lands (`StageFloors.glassRead`, calibrated by
    /// `StageFloorsRenderTests`).
    private static func glass(in document: PhotonzDocument, store: ImageStore, from: Int,
                              to: Int) async -> [(layer: UUID, name: String, atMS: Int, read: StageFloors.GlassRead)] {
        guard document.light?.real != nil, document.canvasSize.width > 0 else { return [] }
        let scale = glassWidth / document.canvasSize.width
        let size = CGSize(width: (document.canvasSize.width * scale).rounded(),
                          height: (document.canvasSize.height * scale).rounded())
        var found: [(layer: UUID, name: String, atMS: Int, read: StageFloors.GlassRead)] = []
        for looks in StageFloors.glassLooks(in: document, from: from, to: to, size: size, most: mostGlass) {
            for look in looks {
                var without = document
                for id in look.hide { without.updateLayer(id: id) { $0.isVisible = false } }
                guard let with = await AgentWork.frame(of: document, store: store, atMS: look.atMS, scale: scale),
                      let behind = await AgentWork.frame(of: without, store: store, atMS: look.atMS, scale: scale),
                      with.width == behind.width, with.height == behind.height else { continue }
                let drawn = CGSize(width: with.width, height: with.height)
                let box = look.box.applying(CGAffineTransform(scaleX: drawn.width / size.width,
                                                              y: drawn.height / size.height))
                guard let read = StageFloors.glassRead(with: grey(with, size: drawn).values,
                                                       without: grey(behind, size: drawn).values,
                                                       width: with.width, height: with.height,
                                                       box: box.insetBy(dx: box.width * 0.12, dy: box.height * 0.12))
                      // Nothing behind to see through here: try its next moment.
                      , read.judged
                else { continue }
                found.append((look.pane, look.name, look.atMS, read))
                break
            }
        }
        return found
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
