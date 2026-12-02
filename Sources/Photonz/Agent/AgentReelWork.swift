import AppKit
import PhotonzCore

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
        case .restyleTitle(let id, let call):
            return try await restyleTitle(AgentDocuments.editor(id).get(), call)
        case .setCaptions(let id, let call):
            return try setCaptions(AgentDocuments.editor(id).get(), call)
        default:
            throw Failure("That is not a reel tool.")
        }
    }

    struct Sounded: Encodable {
        let layer: String
        let name: String
        let sound: AgentDocumentRead.Sound?
    }

    private static func setSound(_ editor: EditorState, _ change: AgentSoundChange) throws -> Answer {
        let document = try AgentWork.document(of: editor)
        let (id, level): (UUID, AudioLevel)
        switch document.agentSoundLevel(change) {
        case .failure(let error): throw Failure(error.message)
        case .success(let done): (id, level) = done
        }
        if editor.isClipLocked(id) { throw Failure("set_sound: it is on a locked track.") }
        editor.setSoundLevels([id: level])
        guard let layer = editor.document?.layer(id: id) else { throw Failure("set_sound: the sound went away.") }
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
                              effectSettings: AgentDocumentRead.effectSettings(of: layer)))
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
}
