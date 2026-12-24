import AppKit
import PhotonzCore
import PhotonzRender

/// What set_sound, add_lens and set_effect do in the running app
/// (`AgentReelReach.swift`): the panel's Volume, Gain and Fades rows and the
/// level line on the timeline, the Lens tool and its panel section, and an
/// effect's row in the Effects list. Each lands as one step to undo.
@MainActor
enum AgentReelWork {

    typealias Failure = AgentWork.Failure
    typealias Answer = AgentWork.Answer

    static func answer(_ request: AgentRequest) async throws -> Answer {
        switch request {
        case .setSound(let id, let change):
            return try setSound(AgentDocuments.editor(id).get(), change)
        case .addLens(let id, let call):
            return try addLens(AgentDocuments.editor(id).get(), call)
        case .setEffect(let id, let change):
            return try setEffect(AgentDocuments.editor(id).get(), change)
        case .setSparks(let id, let call):
            return try await setSparks(AgentDocuments.editor(id).get(), call)
        case .restyleTitle(let id, let call):
            return try await restyleTitle(AgentDocuments.editor(id).get(), call)
        case .setCaptions(let id, let call):
            return try setCaptions(AgentDocuments.editor(id).get(), call)
        case .setClip(let id, let call):
            return try setClip(AgentDocuments.editor(id).get(), call)
        case .setCamera(let id, let call):
            return try setCamera(AgentDocuments.editor(id).get(), call)
        case .flyCamera(let id, let call):
            return try flyCamera(AgentDocuments.editor(id).get(), call)
        case .setDaylight(let id, let call):
            return try setDaylight(AgentDocuments.editor(id).get(), call)
        case .setLight(let id, let call):
            return try setLight(AgentDocuments.editor(id).get(), call)
        case .setFraming(let id, let call):
            return try setFraming(AgentDocuments.editor(id).get(), call)
        case .setMask(let id, let call):
            var probe = try AgentWork.document(of: AgentDocuments.editor(id).get())
            let editor = try AgentDocuments.editor(id).get()
            let layer: UUID
            switch probe.agentSetMask(call) {
            case .failure(let error): throw Failure(error.message)
            case .success(let done): layer = done
            }
            if probe != editor.document {
                editor.perform { doc in _ = doc.agentSetMask(call) }
                editor.documentMomentChanged()
            }
            return AgentDrawingWork.drawn(layer, in: editor)
        default:
            throw Failure("That is not a reel tool.")
        }
    }

    struct Sounded: Encodable {
        let layer: String
        let name: String
        let sound: AgentDocumentRead.Sound?
        var stems: [AgentDocumentRead.StemRead]?
    }

    private static func setSound(_ editor: EditorState, _ change: AgentSoundChange) throws -> Answer {
        let document = try AgentWork.document(of: editor)
        // One part of a piece of music (`SoundStems.swift`).
        if change.stem != nil {
            let stem: SoundStem
            switch document.agentStemChange(change) {
            case .failure(let error): throw Failure(error.message)
            case .success(let done): stem = done
            }
            guard let id = UUID(uuidString: change.layer) else { throw Failure("set_sound: the sound went away.") }
            if editor.isClipLocked(id) { throw Failure("set_sound: it is on a locked track.") }
            editor.perform { $0.updateLayer(id: id) { $0.replaceStem(stem) } }
            guard let layer = editor.document?.layer(id: id), let time = layer.time else {
                throw Failure("set_sound: the sound went away.")
            }
            return .json(Sounded(layer: id.uuidString, name: layer.name, sound: AgentDocumentRead.sound(of: layer),
                                 stems: AgentDocumentRead.stems(of: layer, inMS: time.inMS)))
        }
        let (id, level): (UUID, AudioLevel)
        switch document.agentSoundLevel(change) {
        case .failure(let error): throw Failure(error.message)
        case .success(let done): (id, level) = done
        }
        if editor.isClipLocked(id) { throw Failure("set_sound: it is on a locked track.") }
        editor.setSoundLevels([id: level])
        guard let layer = editor.document?.layer(id: id) else { throw Failure("set_sound: the sound went away.") }
        // An EQ, a compressor or noise reduction is heard from a copy made
        // with them, started now as the Audio Effects rows start it.
        if let played = layer.playedSound, played.cleaning != nil {
            SoundLibrary.shared.clean(played, waitingFirst: false)
        }
        return .json(Sounded(layer: id.uuidString, name: layer.name, sound: AgentDocumentRead.sound(of: layer)))
    }

    private static func addLens(_ editor: EditorState, _ call: AgentLensCall) throws -> Answer {
        let document = try AgentWork.document(of: editor)
        guard let said = call.layer else {
            guard let layer = call.newLayer(canvas: document.canvasSize) else {
                throw Failure("add_lens: that box falls off the canvas, which is \(Int(document.canvasSize.width)) by \(Int(document.canvasSize.height)).")
            }
            return try AgentDrawingWork.add(layer, to: editor, placement: call.placement)
        }
        guard let id = UUID(uuidString: said), let was = document.layer(id: id) else {
            throw Failure("add_lens: there is no layer \(said). read_document lists the layer ids.")
        }
        guard let lens = was.lens else { throw Failure("add_lens: \(was.name) is not a lens.") }
        guard call.placement.isEmpty else {
            throw Failure("add_lens: a lens already there moves in time with move_clip and trim.")
        }
        let changed = call.applied(to: lens)
        var frame = was.frame
        if let box = call.frame {
            frame = Geometry.pixelAligned(box.intersection(CGRect(origin: .zero, size: document.canvasSize)))
            guard frame.width >= LensBuilder.minimumSide, frame.height >= LensBuilder.minimumSide else {
                throw Failure("add_lens: that box falls off the canvas.")
            }
        }
        editor.perform { doc in
            doc.updateLayer(id: id) {
                $0.content = .lens(changed)
                $0.frame = frame
                if let name = call.name { $0.name = name }
                if let radius = call.cornerRadius { $0.style.cornerRadius = max(0, radius) }
            }
        }
        return AgentDrawingWork.drawn(id, in: editor)
    }

    struct Effected: Encodable {
        let layer: String
        let effects: [String]
        let effectSettings: [AgentDocumentRead.EffectSettings]?
    }

    private static func setEffect(_ editor: EditorState, _ change: AgentEffectChange) throws -> Answer {
        let document = try AgentWork.document(of: editor)
        guard let id = UUID(uuidString: change.layer), let was = document.layer(id: id) else {
            throw Failure("set_effect: there is no layer \(change.layer). read_document lists the layer ids.")
        }
        guard !was.isLocked else { throw Failure("set_effect: \(was.name) is locked.") }
        let style: LayerStyle
        switch was.style.agentChangingEffect(change) {
        case .failure(let error): throw Failure(error.message)
        case .success(let changed): style = changed
        }
        editor.perform { doc in doc.updateLayer(id: id) { $0.style = style } }
        guard let layer = editor.document?.layer(id: id) else { throw Failure("set_effect: the layer went away.") }
        return .json(Effected(layer: id.uuidString, effects: layer.style.effects.map(\.kind.rawValue),
                              effectSettings: AgentDocumentRead.effectSettings(of: layer, in: document)))
    }

    /// A trail and a burst (`AgentSparks.swift`); the music is heard first
    /// where a burst is to fire on it.
    private static func setSparks(_ editor: EditorState, _ call: AgentSparks) async throws -> Answer {
        var grid: MusicGrid?
        if case .set(let values)? = call.burst, values.fires == .beat || values.fires == .bar {
            let document = try AgentWork.document(of: editor)
            grid = document.musicGrid(await MusicHearing.shared.analyses(for: document))
        }
        var probe = try AgentWork.document(of: editor)
        let id: UUID
        switch probe.agentSetSparks(call, grid: grid) {
        case .failure(let error): throw Failure(error.message)
        case .success(let done): id = done
        }
        if probe != editor.document {
            editor.perform { doc in _ = doc.agentSetSparks(call, grid: grid) }
            editor.documentMomentChanged()
        }
        guard let document = editor.document, let layer = document.layer(id: id) else {
            throw Failure("set_sparks: the layer went away.")
        }
        return .json(Effected(layer: id.uuidString, effects: layer.style.effects.map(\.kind.rawValue),
                              effectSettings: AgentDocumentRead.effectSettings(of: layer, in: document)))
    }

    struct Restyled: Encodable {
        let layer: String
        let name: String
        let title: AgentDocumentRead.TitleRead?
    }

    /// The Title section's knobs (`AgentTitleRestyle.swift`). The From
    /// Recording theme is sampled here, as the panel's swatch does, since
    /// only the app can read a frame.
    private static func restyleTitle(_ editor: EditorState, _ call: AgentTitleRestyle) async throws -> Answer {
        let document = try AgentWork.document(of: editor)
        var recording: TitleTheme?
        if call.wantsRecordingTheme, let said = UUID(uuidString: call.layer),
           let id = document.titleLayerID(containing: said),
           let frame = await editor.recordingFrame(under: id, in: document) {
            recording = TitleTheme.sampled(from: EditorState.samples(of: frame))
        }
        var probe = try AgentWork.document(of: editor)
        let id: UUID
        switch probe.agentRestyleTitle(call, recording: recording) {
        case .failure(let error): throw Failure(error.message)
        case .success(let title): id = title
        }
        if probe != editor.document {
            editor.perform { doc in _ = doc.agentRestyleTitle(call, recording: recording) }
        }
        guard let document = editor.document, let layer = document.layer(id: id) else {
            throw Failure("restyle_title: the title went away.")
        }
        return .json(Restyled(layer: id.uuidString, name: layer.name,
                              title: AgentDocumentRead.title(of: layer, in: document)))
    }

    struct Captioned: Encodable {
        /// The Captions layer dressed; none when there are no captions yet
        /// and the look is the one the next captions come out in.
        let layer: String?
        let captions: AgentDocumentRead.CaptionsRead
    }

    /// The Captions and Text sections' rows (`AgentCaptionsLook.swift`).
    private static func setCaptions(_ editor: EditorState, _ call: AgentCaptionsLook) throws -> Answer {
        var probe = try AgentWork.document(of: editor)
        let id: UUID?
        switch probe.agentSetCaptions(call) {
        case .failure(let error): throw Failure(error.message)
        case .success(let dressed): id = dressed
        }
        if probe != editor.document {
            editor.perform { doc in _ = doc.agentSetCaptions(call) }
            editor.documentMomentChanged()
        }
        guard let document = editor.document else { throw Failure("set_captions: the document went away.") }
        let look = id.flatMap { document.layer(id: $0)?.captionsLook } ?? document.captionLook ?? .standard
        return .json(Captioned(layer: id?.uuidString, captions: AgentDocumentRead.captionsRead(look)))
    }

    struct Clipped: Encodable {
        let layer: String
        let name: String
        let clicks: AgentDocumentRead.ClicksRead?
        let keycaps: AgentDocumentRead.KeycapsRead?
        /// The callout this call pinned, when it made one.
        let callout: String?
        let fade: AgentDocumentRead.Fade?
        let speeds: [AgentDocumentRead.Piece]?
    }

    /// A clip's Clicks rows, Fades curve and Between stops
    /// (`AgentClipReach.swift`). The clicks the recording kept are read
    /// beside its file, as the Clicks switch reads them.
    private static func setClip(_ editor: EditorState, _ call: AgentClipCall) throws -> Answer {
        var probe = try AgentWork.document(of: editor)
        guard let id = UUID(uuidString: call.layer), probe.layer(id: id) != nil else {
            throw Failure("set_clip: there is no layer \(call.layer). read_document lists each track's clips with their ids.")
        }
        if editor.isClipLocked(id) { throw Failure("set_clip: it is on a locked track.") }
        let track = editor.recordedPointerTrack(ofClip: id)
        let recorded = track?.clicks
        let keystrokes = track?.keystrokes
        let before = Set(editor.document?.allLayers.map(\.id) ?? [])
        if case .failure(let error) = probe.agentSetClip(call, recorded: recorded, keystrokes: keystrokes) {
            throw Failure(error.message)
        }
        if probe != editor.document {
            editor.perform { doc in _ = doc.agentSetClip(call, recorded: recorded, keystrokes: keystrokes) }
            editor.documentMomentChanged()
        }
        guard let layer = editor.document?.layer(id: id) else { throw Failure("set_clip: the clip went away.") }
        let read = AgentDocumentRead.clipRead(of: layer)
        let callout = editor.document?.allLayers.first { !before.contains($0.id) && $0.footagePin != nil }?.id.uuidString
        return .json(Clipped(layer: id.uuidString, name: layer.name, clicks: read.clicks,
                             keycaps: AgentDocumentRead.keycaps(of: layer), callout: callout,
                             fade: read.fade, speeds: read.speeds))
    }

    struct Framed: Encodable {
        let look: String
        let clips: [Clip]
        let backdrop: String?
        struct Clip: Encodable {
            let layer: String
            let name: String
            let frame: AgentDocumentRead.Rect
            let cornerRadius: Double
        }
    }

    /// Recordings framed as cards on a backdrop (`AgentFraming.swift`), as
    /// the panel's Frame row does.
    private static func setFraming(_ editor: EditorState, _ call: AgentFramingCall) throws -> Answer {
        var probe = try AgentWork.document(of: editor)
        let ids: [UUID]
        switch probe.agentSetFraming(call) {
        case .failure(let error): throw Failure(error.message)
        case .success(let done): ids = done
        }
        if let locked = ids.first(where: { editor.isClipLocked($0) }) {
            throw Failure("set_framing: \(probe.layer(id: locked)?.name ?? "a clip") is on a locked track.")
        }
        // A picture for the backdrop is read before anything changes, so a
        // file that is not there changes nothing.
        var picture: ImageRef??
        if let path = call.backdropPicture {
            if path == AgentFramingCall.lookBackdrop {
                picture = .some(nil)
            } else {
                let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
                guard FileManager.default.fileExists(atPath: url.path) else {
                    throw Failure("set_framing: there is no file at \(path).")
                }
                guard let image = EditorState.backdropPicture(at: url) else {
                    throw Failure("set_framing: \(url.lastPathComponent) is not a picture Photonz can read (PNG, JPEG, HEIC, TIFF).")
                }
                picture = .some(editor.store.register(image))
            }
        }
        if let picture { _ = probe.setBackdropPicture(picture) }
        if probe != editor.document {
            editor.perform { doc in
                _ = doc.agentSetFraming(call)
                if let picture { _ = doc.setBackdropPicture(picture) }
            }
            editor.documentMomentChanged()
        }
        guard let document = editor.document else { throw Failure("set_framing: the document went away.") }
        let clips = ids.compactMap { document.layer(id: $0) }.map { layer in
            Framed.Clip(layer: layer.id.uuidString, name: layer.name,
                        frame: AgentDocumentRead.Rect(x: layer.frame.minX, y: layer.frame.minY,
                                                      width: layer.frame.width, height: layer.frame.height),
                        cornerRadius: layer.style.cornerRadius)
        }
        let backdrop = document.backdropLayer?.backdrop
        return .json(Framed(look: call.look?.rawValue ?? "none", clips: clips,
                            backdrop: backdrop.map { $0.picture != nil ? "picture" : $0.look.rawValue }))
    }

    /// The Light section's values.
    private static func setLight(_ editor: EditorState, _ call: AgentLightCall) throws -> Answer {
        var probe = try AgentWork.document(of: editor)
        if case .failure(let error) = probe.agentSetLight(call) { throw Failure(error.message) }
        if probe != editor.document {
            editor.perform { doc in _ = doc.agentSetLight(call) }
        }
        guard let document = editor.document else { throw Failure("set_light: the document went away.") }
        return .json(AgentLightAnswer(light: AgentDocumentRead.light(of: document, atMS: editor.documentTimeMS)))
    }

    /// The Sun and Sky section's values, and where the camera stands.
    private static func setDaylight(_ editor: EditorState, _ call: AgentDaylightCall) throws -> Answer {
        var probe = try AgentWork.document(of: editor)
        let bounds: (UUID) -> (Vec3, Vec3)? = { id in
            probe.layer(id: id)?.model?.modeled.flatMap { editor.assembledModel($0).body.bounds() }
        }
        let known = Dictionary(uniqueKeysWithValues: probe.placeLayers.compactMap { l in bounds(l.id).map { (l.id, $0) } })
        if case .failure(let error) = probe.agentSetDaylight(call, bounds: { known[$0] }) { throw Failure(error.message) }
        if probe != editor.document {
            editor.perform { doc in _ = doc.agentSetDaylight(call, bounds: { known[$0] }) }
            editor.documentMomentChanged()
        }
        guard let document = editor.document else { throw Failure("set_daylight: the document went away.") }
        let views = document.placeLayers.compactMap { layer -> PlaceViewRead? in
            guard document.hasDaylight, let model = layer.model else { return nil }
            let (lo, hi) = known[layer.id] ?? (Vec3(-1, 0, -1), Vec3(1, 2, 1))
            let camera = model.placeCamera ?? .place(lo, hi), eye = camera.eye
            func three(_ v: Vec3) -> [Double] { [v.x, v.y, v.z].map { ($0 * 100).rounded() / 100 } }
            return PlaceViewRead(layer: layer.id.uuidString, eye: three(eye), target: three(camera.target),
                                 fieldOfView: camera.fieldOfView, size: three(hi - lo))
        }
        return .json(DaylightAnswer(daylight: AgentDocumentRead.daylight(of: document, atMS: editor.documentTimeMS), views: views))
    }

    private struct PlaceViewRead: Encodable {
        var layer: String
        var eye: [Double]
        var target: [Double]
        var fieldOfView: Double
        /// The model's width, height and depth in metres.
        var size: [Double]
    }

    private struct DaylightAnswer: Encodable {
        var daylight: AgentDocumentRead.DaylightRead?
        var views: [PlaceViewRead]
    }

    /// What set_light answers: the light now, or none.
    private struct AgentLightAnswer: Encodable {
        var light: AgentDocumentRead.LightRead?
    }

    /// A one-take flight through stops (`CameraFlight`).
    private static func flyCamera(_ editor: EditorState, _ call: AgentFlightCall) throws -> Answer {
        var probe = try AgentWork.document(of: editor)
        let sizes = DocumentRenderer.modelSizes(in: probe, store: editor.store)
        if case .failure(let error) = probe.agentFlyCamera(call, sizes: sizes) { throw Failure(error.message) }
        if probe != editor.document {
            editor.perform { doc in _ = doc.agentFlyCamera(call, sizes: sizes) }
            editor.documentMomentChanged()
        }
        guard let document = editor.document else { throw Failure("fly_camera: the document went away.") }
        return .json(AgentDocumentRead.cameraAnswer(of: document, atMS: editor.documentTimeMS))
    }

    /// The Camera section's values, keys and curve.
    private static func setCamera(_ editor: EditorState, _ call: AgentCameraCall) throws -> Answer {
        var probe = try AgentWork.document(of: editor)
        if case .failure(let error) = probe.agentSetCamera(call) { throw Failure(error.message) }
        if probe != editor.document {
            editor.perform { doc in _ = doc.agentSetCamera(call) }
            editor.documentMomentChanged()
        }
        guard let document = editor.document else { throw Failure("set_camera: the document went away.") }
        return .json(AgentDocumentRead.cameraAnswer(of: document, atMS: editor.documentTimeMS))
    }
}
