import AppKit
import CoreText
import PhotonzCore
import PhotonzMedia
import PhotonzRender

/// What each agent tool does in the running app (`docs/design/agent-mcp.md`).
///
/// Every tool here goes through what the app already runs for a person: the
/// same open door as File > Open and History, the same renderer as the canvas
/// and Export, the same frames as a video export, the same undo as Edit > Undo.
/// Pictures are drawn offscreen, so none of it needs the screen.
@MainActor
enum AgentWork {

    struct Failure: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }

    struct Answer {
        var content: [AgentContent]
        var isError = false

        static func failure(_ failure: Failure) -> Answer { Answer(content: [.text(failure.message)], isError: true) }
        static func json(_ value: some Encodable) -> Answer {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            let data = (try? encoder.encode(value)) ?? Data("null".utf8)
            return Answer(content: [.text(String(decoding: data, as: UTF8.self))])
        }
    }

    static weak var coordinator: AppCoordinator?

    static func run(_ request: AgentRequest) async -> Answer {
        do {
            return try await answer(request)
        } catch let failure as Failure {
            return .failure(failure)
        } catch {
            return .failure(Failure("Photonz could not do that: \(error.localizedDescription)"))
        }
    }

    private static func answer(_ request: AgentRequest) async throws -> Answer {
        switch request {
        case .listDocuments:
            return .json(AgentDocuments.open.enumerated().map { index, editor in listing(editor, front: index == 0) })
        case .musicTime(let tool, let arguments):
            // A moment written as a bar: counted on the music under the
            // video, then the call is read again with seconds in its place.
            let editor = try AgentDocuments.editor(arguments["document"]?.stringValue).get()
            let document = try document(of: editor)
            let heard = await MusicHearing.shared.analyses(for: document)
            switch AgentMusicTime.resolve(tool: tool, arguments: arguments, document: document, analyses: heard) {
            case .failure(let refused): throw Failure(refused.message)
            case .success(var resolved):
                // Into the document whose music was counted, though another
                // may have become this session's while it was heard.
                if let id = editor.agentID, case .object(var fields) = resolved {
                    fields["document"] = .string(id)
                    resolved = .object(fields)
                }
                switch AgentTools.request(tool: tool, arguments: resolved) {
                case .failure(let refused): throw Failure(refused.message)
                case .success(.musicTime): throw Failure("\(tool): a bar could not be turned into seconds.")
                case .success(let request): return try await answer(request)
                }
            }
        case .listHistory(let limit):
            return try listHistory(limit: limit)
        case .openDocument(let target):
            return try await open(target)
        case .readDocument(let id, let layer, let picked):
            let editor = try AgentDocuments.editor(id).get()
            let document = try document(of: editor)
            var only: UUID?
            if let layer {
                guard let found = UUID(uuidString: layer), document.layer(id: found) != nil else {
                    throw Failure("There is no layer \(layer) in this document. read_document with no layer lists them.")
                }
                only = found
            }
            var context = context(of: editor)
            if let picked { context.selected = picked }
            // The music in it, heard first where it has not been (once per
            // song: it is kept beside the file afterwards).
            if document.hasTime { context.music = await MusicHearing.shared.analyses(for: document) }
            let read = AgentDocumentRead.make(document, context: context, only: only)
            return Answer(content: [.text(String(decoding: try read.encoded(), as: UTF8.self))])
        case .renderPicture(let id, let layer, let region, let maxSize, let clay):
            let editor = try AgentDocuments.editor(id).get()
            return try await renderPicture(editor, layer: layer, region: region, maxSize: maxSize, clay: clay)
        case .videoFrame(let id, let atMS, let region, let maxSize):
            let editor = try AgentDocuments.editor(id).get()
            return try await videoFrame(editor, atMS: atMS, region: region, maxSize: maxSize)
        case .contactSheet(let id, let fromMS, let toMS, let count, let columns, let cellWidth):
            let editor = try AgentDocuments.editor(id).get()
            return try await contactSheet(editor, fromMS: fromMS, toMS: toMS, count: count,
                                          columns: columns, cellWidth: cellWidth)
        case .undo(let id, let steps):
            return try step(AgentDocuments.editor(id).get(), steps: steps, back: true)
        case .redo(let id, let steps):
            return try step(AgentDocuments.editor(id).get(), steps: steps, back: false)
        case .listCommands(let id, let area, let readyOnly):
            return try listCommands(AgentDocuments.editor(id).get(), area: area, readyOnly: readyOnly)
        case .runCommand(let id, let call):
            return try await runCommand(AgentDocuments.editor(id).get(), call)
        case .newPicture, .addShape, .addPath, .addDrawing, .addPhoto, .addText, .setLayer, .findElements,
             .addMeasurement, .findMeasurements, .markMeasurements, .findMisalignments, .markMisalignments, .listComponents, .placeComponent, .export,
             .previewWebPage:
            return try await AgentDrawingWork.answer(request)
        case .newVideo, .addClip, .addBackground, .cut, .trim, .moveClip, .setTransition, .addTitle, .listTitles,
             .recommendedZooms, .applyZooms, .setPlayhead, .exportVideo:
            return try await AgentVideoWork.answer(request)
        case .listStyles, .addStyle, .applyStyle, .setLayout, .addComponent:
            return try await AgentDesignWork.answer(request)
        case .listBrushes, .setBrush, .paintStroke:
            return try AgentPaintWork.answer(request)
        case .changePart(let id, let change):
            return try changePart(AgentDocuments.editor(id).get(), change)
        case .restyleIcon(let id, let change):
            return try restyleIcon(AgentDocuments.editor(id).get(), change)
        case .setKeys(let id, let call):
            return try landKeys(AgentDocuments.editor(id).get()) { $0.agentSetKeys(call) }
        case .removeKeys(let id, let call):
            return try landKeys(AgentDocuments.editor(id).get()) { $0.agentRemoveKeys(call) }
        case .setTiming(let id, let timing):
            return try landKeys(AgentDocuments.editor(id).get()) { $0.agentSetTiming(timing) }
        case .changeKeys(let id, let call):
            return try landKeys(AgentDocuments.editor(id).get()) { $0.agentChangeKeys(call) }
        case .addPointer(let id, let call):
            let editor = try AgentDocuments.editor(id).get()
            let recorded = call.fromClip.flatMap(UUID.init(uuidString:))
                .flatMap { editor.recordedPointerTrack(ofClip: $0)?.clicks }
            let answer = try landKeys(editor) { $0.agentAddPointer(call, recorded: recorded) }
            if let made = editor.document?.pointerLayers.last { editor.selectLayer(made.id) }
            return answer
        case .movePiece(let id, let call):
            let editor = try AgentDocuments.editor(id).get()
            let answer = try landKeys(editor) { $0.agentMovePiece(call) }
            if let moved = UUID(uuidString: call.layer) { editor.selectLayer(moved) }
            return answer
        case .setSound, .addLens, .setEffect, .setSparks, .restyleTitle, .setCaptions, .setClip, .setCamera, .setMask,
             .setFraming, .setLight, .setDaylight, .flyCamera:
            return try await AgentReelWork.answer(request)
        case .addModel, .addSolid, .modelSolid, .setModel, .extrude, .setDevice, .setBlueprint, .keyPart, .keyShape:
            return try AgentModelWork.answer(request)
        case .matchPictures(let id, let call):
            return try await AgentMatchWork.answer(id, call)
        case .makeMusic, .listMusicTakes, .placeMusic, .listMusicPresets, .listMusicGenres, .placeMusicPreset,
             .addSoundEffect:
            return try await AgentMusicWork.answer(request)
        case .watchVideo(let id, let call):
            return try await AgentWatchWork.answer(id, call)
        case .addShot(let id, let call):
            return try await AgentShotWork.answer(id, call)
        case .makeReel(let id, let call):
            return try await AgentMakeReelWork.answer(id, call)
        }
    }

    /// set_keys, remove_keys and set_timing (`AgentKeys`), as one undo step. A
    /// picture's first keys arrive the way Add Key's do: the playhead at the
    /// top of the lap and the strip up, so a person sees what was made.
    private static func landKeys<Made: Encodable>(
        _ editor: EditorState, _ change: (inout PhotonzDocument) -> Result<Made, AgentToolError>) throws -> Answer {
        var changed = try document(of: editor)
        let answer: Made
        switch change(&changed) {
        case .success(let made): answer = made
        case .failure(let refused): throw Failure(refused.message)
        }
        if changed.isKeyedPicture, !editor.isKeyedPicture { editor.beginPictureLap() }
        editor.asOneUndoStep { editor.perform { $0 = changed } }
        return .json(answer)
    }

    /// restyle_icon: the whole icon's look, line weight or colour changed in
    /// place (`AgentIconRestyle`), as one undo step.
    private static func restyleIcon(_ editor: EditorState, _ change: AgentIconRestyle) throws -> Answer {
        var changed = try document(of: editor)
        let answer: AgentIconRestyled
        switch changed.agentRestyleIcon(change) {
        case .success(let made): answer = made
        case .failure(let refused): throw Failure(refused.message)
        }
        editor.asOneUndoStep { editor.perform { $0 = changed } }
        return .json(answer)
    }

    /// change_part: one named part of a painting or a drawing changed in
    /// place (`AgentPartChange`), as one undo step.
    private static func changePart(_ editor: EditorState, _ change: AgentPartChange) throws -> Answer {
        var changed = try document(of: editor)
        let answer: AgentPartChanged
        switch changed.agentChangePart(change) {
        case .success(let made): answer = made
        case .failure(let refused): throw Failure(refused.message)
        }
        editor.asOneUndoStep { editor.perform { $0 = changed } }
        return .json(answer)
    }

    // MARK: Documents

    struct Listing: Encodable {
        let id: String
        let title: String
        let file: String?
        let kind: String
        let width: Double
        let height: Double
        let durationSeconds: Double?
        let front: Bool
        let canUndo: Bool
        let canRedo: Bool
        /// Ask at work in this window, absent when it is not.
        let ask: AskWorking?
    }

    /// What Ask is doing in a window, the same line its Agent panel shows.
    struct AskWorking: Encodable {
        /// The request's words.
        let request: String
        /// The stage it is at, in a few plain words: "Painting a fox, 2 of 3".
        let doing: String
        /// How long it has been at that stage.
        let seconds: Double
        /// Requests waiting behind it.
        let waiting: Int
    }

    @MainActor
    static func askWorking(_ ask: AskSession) -> AskWorking? {
        guard let request = ask.current else { return nil }
        return AskWorking(request: request, doing: ask.liveStage.fullLine,
                          seconds: (Date().timeIntervalSince(ask.stageSince) * 10).rounded() / 10,
                          waiting: ask.line.waiting.count)
    }

    static func title(of editor: EditorState) -> String {
        (editor.documentURL ?? editor.openedFileURL ?? editor.recordingURL)?.lastPathComponent ?? editor.untitledName
    }

    private static func file(of editor: EditorState) -> String? {
        (editor.documentURL ?? editor.openedFileURL ?? editor.recordingURL)?.path
    }

    static func listing(_ editor: EditorState, front: Bool) -> Listing {
        let document = editor.document
        let hasTime = document?.hasTime ?? false
        return Listing(id: editor.agentID ?? "?", title: title(of: editor), file: file(of: editor),
                       kind: hasTime ? "video" : "picture",
                       width: Double(document?.canvasSize.width ?? 0), height: Double(document?.canvasSize.height ?? 0),
                       durationSeconds: hasTime ? Double(document?.documentDurationMS ?? 0) / 1000 : nil,
                       front: front, canUndo: editor.canUndo, canRedo: editor.canRedo,
                       ask: askWorking(editor.ask))
    }

    static func document(of editor: EditorState) throws -> PhotonzDocument {
        guard let document = editor.document else { throw Failure("That window has no document in it yet.") }
        return document
    }

    private static func context(of editor: EditorState) -> AgentDocumentRead.Context {
        AgentDocumentRead.Context(id: editor.agentID ?? "?", title: title(of: editor), file: file(of: editor),
                                  playheadMS: editor.documentTimeMS,
                                  canUndo: editor.canUndo, canRedo: editor.canRedo,
                                  selected: editor.pickedForAsk)
    }

    struct HistoryItem: Encodable {
        let index: Int
        let name: String
        let file: String
        let kind: String
        let taken: String
    }

    private static func listHistory(limit: Int) throws -> Answer {
        guard let coordinator else { throw Failure("Photonz is still starting up. Try again in a moment.") }
        let stamp = ISO8601DateFormatter()
        let items = coordinator.capture.store.entries.prefix(limit).enumerated().map { index, entry in
            HistoryItem(index: index, name: entry.fileName, file: entry.url.path,
                        kind: entry.kind == .video ? "video" : "picture", taken: stamp.string(from: entry.createdAt))
        }
        return .json(items)
    }

    /// How long an open may take before the agent is told it did not land: a
    /// long recording reads its first frames before its window has a document.
    static let openPatienceSeconds: Double = 30

    private static func open(_ target: AgentRequest.OpenTarget) async throws -> Answer {
        guard let coordinator else { throw Failure("Photonz is still starting up. Try again in a moment.") }
        let url: URL
        switch target {
        case .path(let path):
            url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL
            guard FileManager.default.fileExists(atPath: url.path) else { throw Failure("There is no file at \(path).") }
            let before = Set(AgentDocuments.open.compactMap(\.agentID))
            coordinator.openFileWindow(url)
            return try await opened(url, before: before)
        case .history(let index):
            let entries = coordinator.capture.store.entries
            guard entries.indices.contains(index) else {
                throw Failure(entries.isEmpty ? "History is empty."
                                              : "History has \(entries.count) items; historyIndex goes from 0 to \(entries.count - 1).")
            }
            let entry = entries[index]
            url = entry.url.standardizedFileURL
            let before = Set(AgentDocuments.open.compactMap(\.agentID))
            // The same door History's own strip uses.
            if entry.kind == .video { coordinator.openRecording(entry.url) } else { coordinator.editCapture(entry.url) }
            return try await opened(url, before: before)
        }
    }

    /// Waits for the window the open asked for to hold its document.
    private static func opened(_ url: URL, before: Set<String>) async throws -> Answer {
        let deadline = Date().addingTimeInterval(openPatienceSeconds)
        while Date() < deadline {
            let open = AgentDocuments.open
            // The window holding the file, or failing that a window that came
            // up since this open was asked for and could be the file's. Never
            // a window another tool made from nothing (a new video or picture
            // an agent asked for at the same moment) or one holding some
            // other file: either would hand this agent somebody else's work.
            let resolved = url.resolvingSymlinksInPath()
            let match = open.first { AgentDocuments.files(of: $0).contains(url) }
                ?? open.first { editor in
                    let files = AgentDocuments.files(of: editor)
                    return !before.contains(editor.agentID ?? "") && editor.seededFrom?.madeID == nil
                        && (files.isEmpty || files.contains { $0.resolvingSymlinksInPath() == resolved })
                }
            if let match {
                AgentDocuments.took(match)
                return .json(listing(match, front: AgentDocuments.front === match))
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw Failure("\(url.lastPathComponent) did not open within \(Int(openPatienceSeconds)) seconds.")
    }

    // MARK: Pictures

    /// The scale that brings `size` within `maxSize` on its longer side, never
    /// larger than the document's own pixels.
    private static func scale(fitting size: CGSize, maxSize: Int) -> CGFloat {
        let longest = max(size.width, size.height)
        guard longest > 0 else { return 1 }
        return min(1, CGFloat(maxSize) / longest)
    }

    private static func checkedRegion(_ region: CGRect?, in document: PhotonzDocument) throws -> CGRect? {
        guard let region else { return nil }
        let canvas = CGRect(origin: .zero, size: document.canvasSize)
        let inside = region.intersection(canvas)
        guard !inside.isNull, inside.width >= 1, inside.height >= 1 else {
            throw Failure("That region is outside the canvas, which is \(Int(canvas.width)) by \(Int(canvas.height)).")
        }
        return inside
    }

    /// `picture` cut down to `region` (document points, top left).
    private static func crop(_ picture: CGImage, to region: CGRect?, canvas: CGSize) -> CGImage? {
        guard let region, canvas.width > 0, canvas.height > 0 else { return picture }
        let sx = CGFloat(picture.width) / canvas.width
        let sy = CGFloat(picture.height) / canvas.height
        let pixels = CGRect(x: region.minX * sx, y: region.minY * sy,
                            width: region.width * sx, height: region.height * sy).integral
        return picture.cropping(to: pixels)
    }

    static func png(_ picture: CGImage?, saying words: String) throws -> Answer {
        guard let picture, let data = ImageCodec.encode(picture, format: .png) else {
            throw Failure("Photonz could not draw that picture.")
        }
        return Answer(content: [.text("\(words) (\(picture.width)x\(picture.height) PNG)"), .png(data)])
    }

    private static func renderPicture(_ editor: EditorState, layer: String?, region: CGRect?,
                                      maxSize: Int, clay: SculptClay? = nil) async throws -> Answer {
        var document = try document(of: editor)
        let region = try checkedRegion(region, in: document)
        var layerID: UUID?
        if let layer {
            guard let id = UUID(uuidString: layer), document.layer(id: id) != nil else {
                throw Failure("There is no layer \(layer) in this document. read_document lists the layer ids.")
            }
            layerID = id
        }
        let scale = scale(fitting: region?.size ?? document.canvasSize, maxSize: maxSize)
        if let clay {
            guard document.flattenedLayers.contains(where: editor.holdsASculpt) else {
                throw Failure("There is no sculpt in this document to draw in clay. Leave clay out.")
            }
            // Clay brings its own light, so the scene's is not traced.
            if document.hasDaylight { document.setDaylight(on: false) }
            document.light?.real = nil
        }
        if document.hasTime {
            let ms = editor.documentTimeMS
            if let layerID, let alone = document.detachedLayer(id: layerID) {
                var only = PhotonzDocument(canvasSize: document.canvasSize, layers: [alone],
                                           pixelScale: document.pixelScale)
                only.durationMS = document.documentDurationMS
                document = only
            }
            let picture = await frame(of: document, store: editor.store, atMS: ms, scale: scale, clay: clay?.look)
            return try png(crop(picture, region: region, canvas: document.canvasSize),
                           saying: "\(title(of: editor)) at \(AgentContactSheet.label(ms: ms))")
        }
        // A keyed picture is seen at its playhead, as the canvas shows it.
        if document.isKeyedPicture { document = document.moved(toMotionTimeMS: editor.documentTimeMS) }
        // Drawn here, the way Copy draws a picture, with a renderer of its own
        // so the canvas's caches are left alone, as a finished still
        // (`DocumentRenderer.forStills`).
        let renderer = DocumentRenderer(forStills: true)
        renderer.looksInPassing = true
        renderer.clay = clay?.look
        let picture: CGImage?
        if let layerID {
            picture = renderer.render(document, store: editor.store, only: layerID, scale: scale)
        } else {
            picture = scale == 1 ? renderer.render(document, store: editor.store)
                                 : renderer.render(document, store: editor.store, scale: scale)
        }
        return try png(crop(picture, region: region, canvas: document.canvasSize),
                       saying: layer.map { "Layer \($0) of \(title(of: editor))" } ?? title(of: editor))
    }

    private static func crop(_ picture: CGImage?, region: CGRect?, canvas: CGSize) -> CGImage? {
        picture.flatMap { crop($0, to: region, canvas: canvas) }
    }

    /// The document at a moment, drawn the way a video export draws it.
    static func frame(of document: PhotonzDocument, store: ImageStore, atMS ms: Int,
                      scale: CGFloat, clay: SculptClay.Look? = nil) async -> CGImage? {
        let size = CGSize(width: (document.canvasSize.width * scale).rounded(),
                          height: (document.canvasSize.height * scale).rounded())
        let frames = DocumentFrames(document: document, store: store,
                                    movieURLs: MovieLibrary.shared.urls(in: document), size: size)
        defer { frames.putTheStoreBack() }
        if let clay { frames.look(in: clay) }
        return await frames.frame(atMS: ms).flatMap(onBlack)
    }

    /// A video frame as the file holds it: a movie has no see-through, so
    /// where nothing is drawn (a page fading in over the end of a clip) the
    /// file shows black. Handed back with its see-through left in, the frame
    /// read as white in any picture viewer, and an agent checking a fade saw
    /// a white flash the film does not have.
    static func onBlack(_ picture: CGImage) -> CGImage? {
        guard let context = CGContext(data: nil, width: picture.width, height: picture.height,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return picture }
        let box = CGRect(x: 0, y: 0, width: picture.width, height: picture.height)
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(box)
        context.draw(picture, in: box)
        return context.makeImage() ?? picture
    }

    /// A document with moments to look at: a video, or a picture with keys.
    private static func timedDocument(_ editor: EditorState) throws -> PhotonzDocument {
        let document = try document(of: editor)
        guard document.hasKeyClock else {
            throw Failure("\(title(of: editor)) is a picture with no keys. Use render_picture to see it.")
        }
        return document
    }

    /// How long a video runs, or one lap of a keyed picture.
    static func timedLengthMS(_ document: PhotonzDocument) -> Int {
        document.isKeyedPicture ? document.motionCycleLengthMS : document.documentDurationMS
    }

    /// A keyed picture at a moment of its lap.
    private static func lapPicture(of document: PhotonzDocument, store: ImageStore, atMS ms: Int,
                                   scale: CGFloat) -> CGImage? {
        DocumentRenderer(forStills: true).render(document.moved(toMotionTimeMS: ms), store: store, scale: scale)
    }

    private static func videoFrame(_ editor: EditorState, atMS ms: Int, region: CGRect?,
                                   maxSize: Int) async throws -> Answer {
        let document = try timedDocument(editor)
        let length = timedLengthMS(document)
        guard ms < length else {
            throw Failure("It is \(AgentContactSheet.label(ms: length)) long; ask for a moment before that.")
        }
        let region = try checkedRegion(region, in: document)
        let scale = scale(fitting: region?.size ?? document.canvasSize, maxSize: maxSize)
        let picture = document.isKeyedPicture
            ? lapPicture(of: document, store: editor.store, atMS: ms, scale: scale)
            : await frame(of: document, store: editor.store, atMS: ms, scale: scale)
        return try png(crop(picture, region: region, canvas: document.canvasSize),
                       saying: "\(title(of: editor)) at \(AgentContactSheet.label(ms: ms))")
    }

    private static func contactSheet(_ editor: EditorState, fromMS: Int?, toMS: Int?, count: Int,
                                     columns: Int?, cellWidth: Int) async throws -> Answer {
        let document = try timedDocument(editor)
        let length = timedLengthMS(document)
        let from = min(fromMS ?? 0, max(0, length - 1))
        let to = min(toMS ?? length, length)
        let times = AgentContactSheet.times(fromMS: from, toMS: max(to, from), count: count)
        let layout = AgentContactSheet.layout(count: times.count, columns: columns, cellWidth: CGFloat(cellWidth),
                                              pictureSize: document.canvasSize)
        guard let pictureSize = layout.pictures.first?.size,
              let context = CGContext(data: nil, width: Int(layout.size.width), height: Int(layout.size.height),
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw Failure("Photonz could not draw that sheet.") }
        context.setFillColor(CGColor(gray: 0.12, alpha: 1))
        context.fill(CGRect(origin: .zero, size: layout.size))
        let frames = DocumentFrames(document: document, store: editor.store,
                                    movieURLs: MovieLibrary.shared.urls(in: document), size: pictureSize)
        defer { frames.putTheStoreBack() }
        let height = layout.size.height
        for (index, ms) in times.enumerated() {
            // The sheet's rectangles are top-left; the context's are bottom-left.
            let box = layout.pictures[index]
            let flipped = CGRect(x: box.minX, y: height - box.maxY, width: box.width, height: box.height)
            // On black, as the file shows a frame (`onBlack`).
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fill(flipped)
            let scale = pictureSize.width / max(1, document.canvasSize.width)
            let shown = document.isKeyedPicture
                ? lapPicture(of: document, store: editor.store, atMS: ms, scale: scale)
                : await frames.frame(atMS: ms)
            if let shown { context.draw(shown, in: flipped) }
            let label = layout.labels[index]
            draw(AgentContactSheet.label(ms: ms), in: context,
                 at: CGPoint(x: label.minX + 2, y: height - label.maxY + 6))
        }
        let said = times.map { AgentContactSheet.label(ms: $0) }.joined(separator: ", ")
        return try png(context.makeImage(),
                       saying: "\(title(of: editor)): \(times.count) frames at \(said), left to right, top to bottom")
    }

    /// Frames of a keyed picture's lap at `times` on white, each with its
    /// time under it, as a PNG: what Ask's planning model looks at before a
    /// moving icon lands (`AskMotionLook`). On white, not black like
    /// `contact_sheet`, since an icon's dark lines on black read as nothing.
    static func lapSheet(of editor: EditorState, times: [Int], columns: Int, cellSide: Int) -> Data? {
        guard let document = editor.document, document.isKeyedPicture, !times.isEmpty else { return nil }
        let layout = AgentContactSheet.layout(count: times.count, columns: columns, cellWidth: CGFloat(cellSide),
                                              pictureSize: document.canvasSize)
        guard let context = CGContext(data: nil, width: Int(layout.size.width), height: Int(layout.size.height),
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let height = layout.size.height
        context.setFillColor(CGColor(gray: 0.85, alpha: 1))
        context.fill(CGRect(origin: .zero, size: layout.size))
        let scale = CGFloat(cellSide) / max(1, document.canvasSize.width)
        for (index, ms) in times.enumerated() {
            let box = layout.pictures[index]
            let flipped = CGRect(x: box.minX, y: height - box.maxY, width: box.width, height: box.height)
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(flipped)
            if let shown = lapPicture(of: document, store: editor.store, atMS: ms, scale: scale) {
                context.draw(shown, in: flipped)
            }
            let label = layout.labels[index]
            draw(String(format: "%.2f s", Double(ms) / 1000), in: context,
                 at: CGPoint(x: label.minX + 2, y: height - label.maxY + 6), gray: 0.1)
        }
        return context.makeImage().flatMap { ImageCodec.encode($0, format: .png) }
    }

    static func draw(_ text: String, in context: CGContext, at point: CGPoint, gray: CGFloat = 0.92) {
        let font = CTFontCreateUIFontForLanguage(.system, 13, nil)
            ?? CTFontCreateWithName("Helvetica" as CFString, 13, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: gray, alpha: 1),
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        context.textPosition = point
        CTLineDraw(line, context)
    }

    // MARK: Undo

    struct Stepped: Encodable {
        let did: Int
        let canUndo: Bool
        let canRedo: Bool
    }

    private static func step(_ editor: EditorState, steps: Int, back: Bool) throws -> Answer {
        var did = 0
        while did < steps, back ? editor.canUndo : editor.canRedo {
            if back { editor.undo() } else { editor.redo() }
            did += 1
        }
        let answer = Answer.json(Stepped(did: did, canUndo: editor.canUndo, canRedo: editor.canRedo))
        guard did > 0 else {
            throw Failure(back ? "There is nothing to undo in \(title(of: editor))."
                               : "There is nothing to redo in \(title(of: editor)).")
        }
        return answer
    }

    // MARK: Commands

    /// The command table, each with whether it can run now on `editor` as it
    /// stands, and a toggle's state.
    private static func listCommands(_ editor: EditorState, area: AppCommand.Area?, readyOnly: Bool) throws -> Answer {
        _ = try document(of: editor)
        var listed: [AgentJSON] = []
        for command in AppCommandTable.all where area == nil || command.area == area {
            let ready = editor.canRun(.menu(command.id))
            if readyOnly && !ready { continue }
            var entry = AppCommandTable.listing(command, ready: ready).objectValue ?? [:]
            if let on = editor.isOn(command.id) { entry["on"] = .bool(on) }
            listed.append(.object(entry))
        }
        return Answer(content: [.text(AgentJSON.array(listed).encodedString())])
    }

    struct Ran: Encodable {
        let ran: String
        let title: String
        let changed: Bool
        let playheadSeconds: Double?
        let picked: [String]
        let canUndo: Bool
        let canRedo: Bool
        /// Tracks the command made (Add Track Above and the like), so the id
        /// can go straight back as track without a read_document.
        var addedTracks: [AddedTrack]?
        /// Where Save and Save As wrote the project.
        var savedTo: String?
    }

    struct AddedTrack: Encodable {
        let track: String
        let name: String
        let kind: String
    }

    /// Picks what the call names, the way a person clicks it before choosing
    /// the row, then runs the command as its row does, all as one undo step.
    private static func runCommand(_ editor: EditorState, _ call: AppCommandCall) async throws -> Answer {
        guard let command = AppCommandTable.command(call.id) else {
            throw Failure("There is no command called \(call.id.rawValue).")
        }
        let before = try document(of: editor)
        if command.area == .timeline && !editor.documentHasKeyClock {
            throw Failure("\(command.name) works on a video, and \(title(of: editor)) is a picture.")
        }
        var refusal: String?
        editor.agentIsRunning = true
        defer { editor.agentIsRunning = false }
        await editor.asOneUndoStepAwaiting {
            do {
                try pick(call, in: editor, document: before)
            } catch let failure as Failure {
                refusal = failure.message
                return
            } catch {
                refusal = error.localizedDescription
                return
            }
            // A speed the clip in hand already plays at is done, not refused:
            // the menu greys that row out, and read out to an agent as a
            // refusal it said no clip was picked while one was (2026-11-28).
            if call.id == .setSpeed, let percent = call.integer("percent"),
               editor.clipSpeedInHand == percent, editor.clipPieceInHandPiece?.speedRamp == nil {
                return
            }
            guard editor.canRun(call) else {
                refusal = "\(command.title) cannot run now: it needs \(command.needs)." + hint(for: call, in: editor)
                return
            }
            await editor.runAwaiting(call)
        }
        if let refusal { throw Failure(refusal) }
        let after = editor.document
        var ran = Ran(ran: command.name, title: command.title, changed: after != before,
                      playheadSeconds: editor.documentHasKeyClock ? Double(editor.documentTimeMS) / 1000 : nil,
                      picked: editor.actionableLayerIDs.map(\.uuidString).sorted(),
                      canUndo: editor.canUndo, canRedo: editor.canRedo)
        let had = Set(before.timelineTracks.map(\.id))
        let added = (after?.timelineTracks ?? []).filter { !had.contains($0.id) }
            .map { AddedTrack(track: $0.id.uuidString, name: $0.name, kind: $0.kind.rawValue) }
        ran.addedTracks = added.isEmpty ? nil : added
        if call.id == .save || call.id == .saveAs {
            if editor.hasUnsavedChanges { throw Failure("\(command.title) did not write the project.") }
            ran.savedTo = editor.documentURL?.path
        }
        return .json(ran)
    }

    /// The choices a refused call could have made, where the app knows them
    /// better than the table does.
    private static func hint(for call: AppCommandCall, in editor: EditorState) -> String {
        switch call.id {
        case .setTransitionLength where !editor.clipTransitionLengthOffers.isEmpty:
            " This cut offers " + editor.clipTransitionLengthOffers.map { "\($0)" }.joined(separator: ", ") + " ms."
        case .setFade:
            if let layer = editor.pictureFadeLayerInHand,
               let end = call.word("end").flatMap(FadeEnd.init(rawValue:)) {
                " It offers " + editor.pictureFadeStops(end, layer: layer).map { "\($0)" }.joined(separator: ", ") + " ms."
            } else { "" }
        case .liftOut:
            if let document = editor.document {
                document.liftOutRefusal(lensIDs: editor.liftOutTargets).map { " " + $0.prefix(1).uppercased() + $0.dropFirst() } ?? ""
            } else { "" }
        case .fillTheStack: editor.flowFillCommand.reason.map { " " + $0 } ?? ""
        case .surfaceBehind, .inFrontOfTheRest: editor.surfaceCommand.reason.map { " " + $0 } ?? ""
        case .save where editor.saveAsksWhere:
            " This document has no file to save back to yet; save_as with a path writes it there."
        case .saveAs:
            " path must be absolute, end in .photonz and be in a folder that is there."
        case .insertTitle:
            if let kind = call.word("kind").flatMap(TitleKind.init(rawValue:)) {
                " The \(kind.name) styles are " + editor.titlePresetNames(kind).joined(separator: ", ") + "."
            } else { "" }
        case .animateProperty:
            if let layer = editor.layerToAnimate {
                " It can animate " + editor.animateGroups(layerID: layer.id).flatMap(\.properties)
                    .map { $0.title(on: layer) }.joined(separator: ", ") + "."
            } else { "" }
        case .stopAnimating:
            if let layer = editor.keyLayer, !editor.animatingRows.isEmpty {
                " It is animating " + editor.animatingRows.map { $0.title(on: layer) }.joined(separator: ", ") + "."
            } else { "" }
        default: ""
        }
    }

    /// Puts the playhead, the track, the clips and the piece where the call
    /// says, checking each exists first.
    private static func pick(_ call: AppCommandCall, in editor: EditorState, document: PhotonzDocument) throws {
        if let ms = call.atMS {
            let length = timedLengthMS(document)
            guard document.hasKeyClock else { throw Failure("seconds only means something on a video or a picture with keys.") }
            guard ms <= length else {
                throw Failure("It is \(AgentContactSheet.label(ms: length)) long; seconds must be inside it.")
            }
            editor.moveDocumentPlayhead(toMS: ms)
        }
        if let track = call.track {
            guard let id = UUID(uuidString: track), document.track(id: id) != nil else {
                throw Failure("There is no track \(track). read_document lists the track ids.")
            }
            editor.pickTrack(id, extending: false)
        }
        if call.id == .section, let range = document.markedRangeMS { editor.rulerRangeInHand = range }
        guard !call.layers.isEmpty else {
            try pickWithin(call, in: editor, document: document)
            return
        }
        var ids: [UUID] = []
        for layer in call.layers {
            guard let id = UUID(uuidString: layer), document.layer(id: id) != nil else {
                throw Failure("There is no layer \(layer). read_document lists the layer ids.")
            }
            ids.append(id)
        }
        if let piece = call.piece, let id = ids.first {
            let count = document.layer(id: id)?.clipPieces?.count ?? 1
            guard piece < count else {
                throw Failure("That clip has \(count) piece\(count == 1 ? "" : "s"); piece goes from 0 to \(count - 1).")
            }
            editor.selectClipPiece(layerID: id, index: piece)
        } else if ids.count == 1, let id = ids.first {
            editor.selectLayer(id)
        } else {
            editor.selectLayers(Set(ids))
        }
        try pickWithin(call, in: editor, document: document)
    }

    /// What a command acts on inside what was picked, the way a click on it
    /// picks it: the zoom at the playhead, or the gap at the playhead on the
    /// track named.
    private static func pickWithin(_ call: AppCommandCall, in editor: EditorState, document: PhotonzDocument) throws {
        switch call.id {
        case .followCursor, .setZoomAmount, .deleteZoom:
            guard editor.pickZoomAtPlayhead() else {
                throw Failure("There is no zoom at the playhead. read_document says how many zooms a clip "
                              + "carries; seconds puts the playhead inside one.")
            }
        case .delete where call.track != nil && call.layers.isEmpty && call.atMS != nil:
            guard let track = call.track.flatMap(UUID.init(uuidString:)), editor.pickGap(onTrack: track) else {
                throw Failure("There is no gap at the playhead on that track: a gap is empty time between two clips.")
            }
        default:
            break
        }
    }
}
