import CoreGraphics
import Foundation

// MARK: - 3D models, for an agent

/// An add_model call: a model file on this Mac, brought in as a layer.
public struct AgentModelCall: Hashable, Sendable {
    public var path: String
    /// The box it is fitted in, in canvas points. Nil centres it.
    public var frame: CGRect?
    public var name: String?

    public init(path: String, frame: CGRect? = nil, name: String? = nil) {
        self.path = path
        self.frame = frame
        self.name = name
    }
}

/// A set_model call: a layer's picture shown on one surface of a model, or
/// taken off it.
public struct AgentModelScreenCall: Hashable, Sendable {
    public var layer: String
    public var surface: String
    /// The id of the layer to show there; nil takes the picture off.
    public var show: String?

    public init(layer: String, surface: String, show: String?) {
        self.layer = layer
        self.surface = surface
        self.show = show
    }
}

extension PhotonzDocument {

    /// A set_model call made on this document, or why not in words.
    public mutating func agentSetModel(_ call: AgentModelScreenCall) -> Result<Void, AgentToolError> {
        guard let id = UUID(uuidString: call.layer), let layer = layer(id: id) else {
            return .failure(AgentToolError("set_model: no layer \(call.layer); read_document lists them."))
        }
        guard let model = layer.model else {
            return .failure(AgentToolError("set_model: \(layer.name) is not a model; add_model brings one in."))
        }
        guard model.materials.contains(call.surface) else {
            let names = model.materials.joined(separator: ", ")
            return .failure(AgentToolError("set_model: \(layer.name) has no surface \(call.surface); its surfaces are \(names)."))
        }
        var source: UUID?
        if let shown = call.show {
            guard let showID = UUID(uuidString: shown), let picture = self.layer(id: showID) else {
                return .failure(AgentToolError("set_model: no layer \(shown) to show."))
            }
            guard showID != id, picture.model == nil, case .image = picture.content else {
                return .failure(AgentToolError("set_model: show a picture or a clip, not \(picture.name)."))
            }
            source = showID
        }
        updateLayer(id: id) { $0.model?.setScreen(material: call.surface, source: source) }
        return .success(())
    }
}

extension AgentTools {

    static let modelTools: [AgentTool] = [
        AgentTool(
            name: "add_model",
            description: "Bring a 3D model file on this Mac (USDZ, USD, OBJ, PLY, STL) in as a layer: a real object lit by the scene light (set_light), seen through the camera, casting its shadow on the layers behind. Turn and place it with set_layer's tip, swing, rotation and depth; put a picture or clip on a surface with set_model. read_document lists its surfaces.",
            inputSchema: schema([
                "document": ["type": "string", "description": "The document's id from list_documents, such as d2. Leave it out to use the document in front."],
                "path": ["type": "string", "description": "The model file's full path on this Mac."],
                "frame": boxProperty("The box the model is fitted in, in canvas points. Centred, half the canvas's shorter side, when left out."),
                "name": ["type": "string", "description": "The layer's name in the Layers list. The file's name when left out."],
            ], required: ["path"])),
        AgentTool(
            name: "set_model",
            description: "Show a picture or a clip layer on one surface of a model layer, by the surface's name from read_document (a laptop's Screen playing a recording, frame for frame), or take it off with show null. One undo step.",
            inputSchema: schema([
                "document": ["type": "string", "description": "The document's id from list_documents, such as d2. Leave it out to use the document in front."],
                "layer": ["type": "string", "description": "The model layer's id from read_document."],
                "surface": ["type": "string", "description": "The surface's name, as read_document lists it under model.surfaces."],
                "show": ["type": ["string", "null"], "description": "The id of the picture or clip layer to show there; null takes it off."],
            ], required: ["layer", "surface"])),
    ]

    static let modelToolNames: Set<String> = Set(modelTools.map(\.name))

    static func modelRequest(_ name: String, _ args: [String: AgentJSON],
                             document: String?) -> Result<AgentRequest, AgentToolError> {
        func fail(_ words: String) -> Result<AgentRequest, AgentToolError> { .failure(AgentToolError("\(name): \(words)")) }
        switch name {
        case "add_model":
            let path = (args["path"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !path.isEmpty else { return fail("say path: the model file's full path on this Mac.") }
            let kind = URL(fileURLWithPath: path).pathExtension
            if ModelFileKind.needsConversion(kind) {
                return fail("a .\(kind.lowercased()) file is turned into USDZ first (Reality Converter does it in one drop).")
            }
            guard ModelFileKind.opens(kind) else {
                return fail("give a USDZ, USD, OBJ, PLY or STL file, not .\(kind).")
            }
            if let frame = region(args["frame"]), frame.width < 1 || frame.height < 1 {
                return fail("the frame needs a width and height of at least 1.")
            }
            return .success(.addModel(document: document, call: AgentModelCall(
                path: path, frame: region(args["frame"]), name: args["name"]?.stringValue)))
        default:
            guard let layer = args["layer"]?.stringValue, !layer.isEmpty else {
                return fail("say layer: the model layer's id from read_document.")
            }
            guard let surface = args["surface"]?.stringValue, !surface.isEmpty else {
                return fail("say surface: one of the model's surfaces from read_document.")
            }
            return .success(.setModel(document: document, call: AgentModelScreenCall(
                layer: layer, surface: surface, show: args["show"]?.stringValue)))
        }
    }
}

// MARK: - Read back

extension AgentDocumentRead {
    /// A model layer, in add_model's, set_model's and set_layer's words.
    public struct ModelRead: Codable, Hashable, Sendable {
        /// The surfaces its file names, which set_model's surface takes.
        public var surfaces: [String]
        public var screens: [ModelScreenRead]?
        /// set_layer's 3D tip, swing and depth.
        public var tip: Double?
        public var swing: Double?
        public var depth: Double?
    }

    public struct ModelScreenRead: Codable, Hashable, Sendable {
        public var surface: String
        /// The id of the layer shown there.
        public var shows: String
    }

    public static func model(of layer: PhotonzCore.Layer) -> ModelRead? {
        guard let model = layer.model else { return nil }
        func said(_ value: Double?) -> Double? {
            guard let value, abs(value) > 1e-9 else { return nil }
            return tidy(value)
        }
        let screens = (model.screens ?? []).map { ModelScreenRead(surface: $0.material, shows: $0.source.uuidString) }
        return ModelRead(surfaces: model.materials, screens: screens.isEmpty ? nil : screens,
                         tip: said(layer.turn3D?.rotationX), swing: said(layer.turn3D?.rotationY),
                         depth: said(layer.turn3D?.depth))
    }
}
