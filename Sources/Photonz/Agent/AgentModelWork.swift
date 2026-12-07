import AppKit
import PhotonzCore

/// What add_model and set_model do in the running app (`AgentModel.swift`):
/// Layer > New 3D Layer from File… with the file named, and a surface of a
/// model shown a picture or a clip. Each lands as one step to undo.
@MainActor
enum AgentModelWork {

    typealias Failure = AgentWork.Failure
    typealias Answer = AgentWork.Answer

    static func answer(_ request: AgentRequest) throws -> Answer {
        switch request {
        case .addModel(let id, let call):
            return try addModel(AgentDocuments.editor(id).get(), call)
        case .setModel(let id, let call):
            return try setModel(AgentDocuments.editor(id).get(), call)
        case .extrude(let id, let call):
            return try extrude(AgentDocuments.editor(id).get(), call)
        case .setDevice(let id, let call):
            return try setDevice(AgentDocuments.editor(id).get(), call)
        default:
            throw Failure("not a model request")
        }
    }

    private static func addModel(_ editor: EditorState, _ call: AgentModelCall) throws -> Answer {
        let url = URL(fileURLWithPath: (call.path as NSString).expandingTildeInPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw Failure("add_model: there is no file at \(call.path).")
        }
        guard editor.document != nil else { throw Failure("add_model: no document is open.") }
        let centre = call.frame.map { CGPoint(x: $0.midX, y: $0.midY) }
        guard let id = editor.addModel(from: url, centredAt: centre, frame: call.frame, name: call.name),
              let layer = editor.document?.layer(id: id) else {
            throw Failure("add_model: the Mac could not read \(url.lastPathComponent) as a model.")
        }
        return .json(Added(layer: id.uuidString, name: layer.name,
                           frame: AgentDocumentRead.Rect(x: Double(layer.frame.minX), y: Double(layer.frame.minY),
                                                         width: Double(layer.frame.width), height: Double(layer.frame.height)),
                           surfaces: layer.model?.materials ?? []))
    }

    private static func setModel(_ editor: EditorState, _ call: AgentModelScreenCall) throws -> Answer {
        var probe = try AgentWork.document(of: editor)
        if case .failure(let error) = probe.agentSetModel(call) { throw Failure(error.message) }
        if probe != editor.document {
            editor.perform { doc in _ = doc.agentSetModel(call) }
        }
        guard let id = UUID(uuidString: call.layer), let layer = editor.document?.layer(id: id),
              let model = AgentDocumentRead.model(of: layer) else {
            throw Failure("set_model: the layer went away.")
        }
        return .json(model)
    }

    private static func extrude(_ editor: EditorState, _ call: AgentExtrudeCall) throws -> Answer {
        var probe = try AgentWork.document(of: editor)
        if case .failure(let error) = probe.agentExtrude(call) { throw Failure(error.message) }
        if probe != editor.document {
            editor.perform { doc in _ = doc.agentExtrude(call) }
        }
        guard let id = UUID(uuidString: call.layer), let layer = editor.document?.layer(id: id) else {
            throw Failure("extrude: the layer went away.")
        }
        return .json(Extruded(layer: id.uuidString, name: layer.name, solid: AgentDocumentRead.solid(of: layer)))
    }

    private static func setDevice(_ editor: EditorState, _ call: AgentDeviceCall) throws -> Answer {
        var probe = try AgentWork.document(of: editor)
        if case .failure(let error) = probe.agentSetDevice(call) { throw Failure(error.message) }
        if probe != editor.document {
            editor.perform { doc in _ = doc.agentSetDevice(call) }
        }
        guard let id = UUID(uuidString: call.layer), let layer = editor.document?.layer(id: id) else {
            throw Failure("set_device: the layer went away.")
        }
        return .json(InDevice(layer: id.uuidString, name: layer.name,
                              frame: AgentDocumentRead.Rect(x: Double(layer.frame.minX), y: Double(layer.frame.minY),
                                                            width: Double(layer.frame.width),
                                                            height: Double(layer.frame.height)),
                              device: AgentDocumentRead.device(of: layer)))
    }

    private struct InDevice: Encodable {
        var layer: String
        var name: String
        var frame: AgentDocumentRead.Rect
        /// Nil once it is out of its device.
        var device: AgentDocumentRead.DeviceRead?
    }

    private struct Extruded: Encodable {
        var layer: String
        var name: String
        /// Nil once it is flat again.
        var solid: AgentDocumentRead.SolidRead?
    }

    private struct Added: Encodable {
        var layer: String
        var name: String
        var frame: AgentDocumentRead.Rect
        var surfaces: [String]
    }
}
