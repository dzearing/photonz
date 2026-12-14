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
    /// The surface by its file's name; nil is the whole model (a material
    /// only, never a screen).
    public var surface: String?
    /// The id of the layer to show there; nil takes the picture off.
    public var show: String?
    /// Whether the call is about the screen at all: a call that only
    /// dresses a surface leaves its picture as it is.
    public var touchesScreen: Bool
    /// A real material for the surface (or the whole model): nil leaves it,
    /// `.some(nil)` takes it off.
    public var material: NaturalMaterial??

    public init(layer: String, surface: String?, show: String?, touchesScreen: Bool = true,
                material: NaturalMaterial?? = nil) {
        self.layer = layer
        self.surface = surface
        self.show = show
        self.touchesScreen = touchesScreen
        self.material = material
    }
}

/// An extrude call: words, a shape or a still picture pushed back into a
/// solid, changed, or made flat again with a depth of 0. What it leaves out
/// stays as it was (or the standard block, the first time).
public struct AgentExtrudeCall: Hashable, Sendable {
    public var layer: String
    public var depth: Double?
    public var bevel: Double?
    public var finish: ExtrusionFinish?
    public var edge: ExtrusionEdge?
    /// A whole look in one word: its finish, with the depth and chamfer that
    /// finish takes for these letters (`Extrusion.look`). Depth, bevel, finish
    /// and edge said beside it win over the look's own.
    public var look: ExtrusionFinish?
    /// A real material by name (`NaturalMaterial`): nil leaves it as it is,
    /// `.some(nil)` takes it off. A finish said alone takes it off too.
    public var material: NaturalMaterial??
    /// How fur, plush or felt's strands grow, each 0 to 1; what it leaves
    /// out stays as it was.
    public var fibres: FibreLook.Change?

    public init(layer: String, depth: Double? = nil, bevel: Double? = nil, finish: ExtrusionFinish? = nil,
                edge: ExtrusionEdge? = nil, look: ExtrusionFinish? = nil, material: NaturalMaterial?? = nil,
                fibres: FibreLook.Change? = nil) {
        self.layer = layer
        self.depth = depth
        self.bevel = bevel
        self.finish = finish
        self.edge = edge
        self.look = look
        self.material = material
        self.fibres = fibres
    }
}

/// A set_device call: a picture or a clip shown inside a device, changed, or
/// taken out with `remove`. What it leaves out stays as it was (a MacBook in
/// silver, fitted automatically, the first time).
public struct AgentDeviceCall: Hashable, Sendable {
    public var layer: String
    public var device: DeviceKind?
    public var remove: Bool
    public var finish: DeviceFinish?
    /// Nil leaves the fit alone; `.some(nil)` goes back to choosing for the picture.
    public var fit: ScreenFit??

    public init(layer: String, device: DeviceKind? = nil, remove: Bool = false, finish: DeviceFinish? = nil,
                fit: ScreenFit?? = nil) {
        self.layer = layer
        self.device = device
        self.remove = remove
        self.finish = finish
        self.fit = fit
    }
}

extension PhotonzDocument {

    /// A set_device call made on this document, or why not in words.
    public mutating func agentSetDevice(_ call: AgentDeviceCall) -> Result<Void, AgentToolError> {
        guard let id = UUID(uuidString: call.layer), let layer = layer(id: id) else {
            return .failure(AgentToolError("set_device: no layer \(call.layer); read_document lists them."))
        }
        guard layer.canWearDevice else {
            return .failure(AgentToolError("set_device: \(layer.name) cannot go in a device; give a picture or a clip layer."))
        }
        if call.remove {
            putInDevice(id, nil)
            return .success(())
        }
        var device = layer.device ?? DeviceFrame(kind: call.device ?? .macBookPro)
        if let kind = call.device { device.kind = kind }
        if let finish = call.finish { device.finish = finish }
        if let fit = call.fit { device.fit = fit }
        putInDevice(id, device)
        return .success(())
    }

    /// An extrude call made on this document, or why not in words.
    public mutating func agentExtrude(_ call: AgentExtrudeCall) -> Result<Void, AgentToolError> {
        guard let id = UUID(uuidString: call.layer), let layer = layer(id: id) else {
            return .failure(AgentToolError("extrude: no layer \(call.layer); read_document lists them."))
        }
        guard layer.canExtrude else {
            return .failure(AgentToolError("extrude: \(layer.name) cannot be extruded; give words, a shape, a path or a still picture."))
        }
        if let depth = call.depth, depth <= 0 {
            extrude(id, nil)
            return .success(())
        }
        let start = call.look.map { Extrusion.look($0, letterHeight: layer.extrusionLetterHeight) }
            ?? layer.extrusion ?? Extrusion.standard(for: layer)
        let depth = call.depth ?? start.depth
        // A bevel kept from before shrinks with a shallower block.
        let bevel = call.bevel ?? min(start.bevel, depth / 2)
        var made = Extrusion(depth: depth, bevel: bevel, finish: call.finish ?? start.finish,
                             edge: call.edge ?? start.edge, material: call.finish == nil ? start.material : nil)
        if made.material == start.material { made.fibres = start.fibres }
        if let material = call.material { made.wear(material) }
        if let change = call.fibres {
            guard let look = made.fibreLook else {
                return .failure(AgentToolError("extrude: fibres grow only on fur, plush or felt; say material too."))
            }
            made.fibres = change.applied(to: look)
        }
        extrude(id, made)
        return .success(())
    }

    /// Whether the layer `id` is shown on a face of any solid.
    public func isOnAFace(_ id: UUID) -> Bool {
        flattenedLayers.contains { layer in
            guard let model = layer.model else { return false }
            return (model.screens ?? []).contains { $0.source == id && model.face(named: $0.material) != nil }
        }
    }

    /// A set_model call made on this document, or why not in words.
    public mutating func agentSetModel(_ call: AgentModelScreenCall) -> Result<Void, AgentToolError> {
        guard let id = UUID(uuidString: call.layer), let layer = layer(id: id) else {
            return .failure(AgentToolError("set_model: no layer \(call.layer); read_document lists them."))
        }
        guard let model = layer.model else {
            return .failure(AgentToolError("set_model: \(layer.name) is not a model; add_model brings one in."))
        }
        if let surface = call.surface, !model.showSurfaces.contains(surface) {
            let names = model.showSurfaces.joined(separator: ", ")
            return .failure(AgentToolError("set_model: \(layer.name) has no surface \(surface); its surfaces are \(names)."))
        }
        if call.touchesScreen && call.surface == nil {
            return .failure(AgentToolError("set_model: say surface, the one to show a picture on; read_document lists them."))
        }
        let face = call.surface.flatMap { model.face(named: $0) }
        if face != nil, call.material != nil {
            return .failure(AgentToolError("set_model: a face takes words or a picture, not a material; dress the solid without a surface."))
        }
        var source: UUID?
        var area: CGRect?
        if call.touchesScreen, let shown = call.show {
            guard let showID = UUID(uuidString: shown), let picture = self.layer(id: showID) else {
                return .failure(AgentToolError("set_model: no layer \(shown) to show."))
            }
            if let face {
                // A face takes words, a picture, a clip or a drawing, and
                // keeps it where it sat over the solid.
                guard showID != id, picture.canGoOnAFace else {
                    return .failure(AgentToolError("set_model: put words, a picture, a clip or a drawing on a face, not \(picture.name)."))
                }
                area = Self.faceArea(of: picture.frame, on: face, of: layer)
            } else {
                guard showID != id, picture.model == nil, case .image = picture.content else {
                    return .failure(AgentToolError("set_model: show a picture or a clip, not \(picture.name)."))
                }
            }
            source = showID
        }
        // What was on the face before, which may stand on its own again.
        let before = call.touchesScreen ? call.surface.flatMap { model.screen(for: $0) } : nil
        updateLayer(id: id) {
            if call.touchesScreen, let surface = call.surface {
                $0.model?.setScreen(material: surface, source: source, area: area)
            }
            if let material = call.material { $0.model?.wear(material, on: call.surface) }
        }
        // Words on a face are drawn only there; taken off every face, they
        // stand on their own again.
        if face != nil {
            if let source { updateLayer(id: source) { $0.isVisible = false } }
            if let before, before != source, !isOnAFace(before) { updateLayer(id: before) { $0.isVisible = true } }
        }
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
            description: "Show a picture or a clip layer on one surface of a model layer, by the surface's name from read_document (a laptop's Screen playing a recording, frame for frame), or words, a picture or a clip on a solid box's face (a terminal on a glass pane), part of the box from then on; take it off with show null; or dress a surface, or the whole model, in a real material. One undo step.",
            inputSchema: schema([
                "document": ["type": "string", "description": "The document's id from list_documents, such as d2. Leave it out to use the document in front."],
                "layer": ["type": "string", "description": "The model layer's id from read_document."],
                "surface": ["type": "string", "description": "The surface's name, as read_document lists it under model.surfaces, or a solid box's face under model.faces (Front, Back, Left, Right, Top, Bottom): words, a picture or a clip shown on a face become part of the box, kept where they lay over it and drawn only there. Leave it out with material to dress the whole model."],
                "show": ["type": ["string", "null"], "description": "The id of the picture or clip layer to show there (on a face, words or a drawing too); null takes it off."],
                "material": ["type": "string", "enum": .array((NaturalMaterial.allCases.map(\.rawValue) + ["none"]).map { .string($0) }), "description": "A real material for the surface, or the whole model with no surface, drawn in full under a real light (set_light): the same list as extrude's. Plastic, cloth, ceramic, rubber, paper, anodized metal and glass keep the file's own colour; bare metals and wood wear their own. none takes it off (a surface then wears the whole model's). Leaves a screen as it is."],
            ], required: ["layer"])),
    ]

    static let extrudeTool = AgentTool(
        name: "extrude",
        description: "Push words, a shape, a path or a still picture back into a solid, lit by the scene light (set_light), turned with set_layer's tip and swing. Words keep their font's letter shapes. Use 3D type rarely: most launch film end cards are a flat wordmark. When you do, pick a look on one solid colour, never a gradient, and let light and a slow turn do the work. depth 0 or look flat makes it flat again.",
        inputSchema: schema([
            "document": ["type": "string", "description": "The document's id from list_documents, such as d2. Leave it out to use the document in front."],
            "layer": ["type": "string", "description": "The layer's id from read_document."],
            "look": ["type": "string", "enum": .array((ExtrusionFinish.looks.map(\.rawValue) + ["flat"]).map { .string($0) }), "description": "A whole look sized to the letters: satin (the standard, a soft sheen with a thin chamfer catching one line of light), brushed (the colour as brushed metal), glass (clear, tinted by the colour), graphite (a dark block, the face keeps its colour) or flat (no 3D)."],
            "depth": ["type": "number", "description": "How far the block goes back, in points. A look sets about a sixth of the letters' height; 0 makes it flat again."],
            "bevel": ["type": "number", "description": "How far the edge reaches into the front and back, in points, at most half the depth. A look sets about 3 percent of the letters' height: a line, not a pillow."],
            "edge": ["type": "string", "enum": .array(ExtrusionEdge.allCases.map { .string($0.rawValue) }), "description": "chamfer (a flat 45 degree cut, the standard) or round."],
            "finish": ["type": "string", "enum": .array(ExtrusionFinish.allCases.map { .string($0.rawValue) }), "description": "The surface alone: satin, brushed, glass, graphite, matte, gloss (a clear coat, rarely right for type) or metal (polished). Takes a material off."],
            "material": ["type": "string", "enum": .array((NaturalMaterial.allCases.map(\.rawValue) + ["none"]).map { .string($0) }), "description": "A real material, drawn in full under a real light (set_light): clear or frosted glass, polished steel, brushed or anodized aluminum, gold, copper, glossy or soft-touch plastic, varnished or raw wood, velvet, fabric, ceramic, rubber, paper, or fur, plush or felt (real strands standing off it, glowing where a light comes from behind). Plastic, cloth, ceramic, rubber, paper, fur, plush, felt, anodized metal and glass wear the layer's colour; bare metals and wood keep their own. none takes it off."],
            "fibres": ["type": "object", "description": "For fur, plush or felt: how its strands grow, each 0 to 1; what you leave out stays. length (half a millimetre to five centimetres), density (sparse tufts to a dense pile), curl, clumping (strands gathered into tufts) and variation (one strand's colour against the next).", "properties": .object([
                "length": .object(["type": "number"]), "density": .object(["type": "number"]),
                "curl": .object(["type": "number"]), "clumping": .object(["type": "number"]),
                "variation": .object(["type": "number"]),
            ])],
        ], required: ["layer"]))

    static let deviceTool = AgentTool(
        name: "set_device",
        description: "Show a picture or clip layer inside a device Photonz draws (MacBook Pro, Studio Display, iPhone, iPad), lit by the scene light, its screen playing the clip under faint glass, with a soft contact shadow. It lands turned three quarter; turn it with set_layer tip and swing, key those with set_keys (Ease out back settles like a spring). The frame becomes the device. remove: true takes it out.",
        inputSchema: schema([
            "document": ["type": "string", "description": "The document's id from list_documents, such as d2. Leave it out to use the document in front."],
            "layer": ["type": "string", "description": "The picture or clip layer's id from read_document."],
            "device": ["type": "string", "enum": .array(DeviceKind.allCases.map { .string($0.rawValue) }), "description": "macbook-pro (the standard), display (Studio Display on its stand), iphone (upright) or ipad (landscape)."],
            "finish": ["type": "string", "enum": .array(DeviceFinish.allCases.map { .string($0.rawValue) }), "description": "light (silver, the standard) or dark (near black)."],
            "fit": ["type": "string", "enum": ["auto", "fill", "fit"], "description": "How a picture whose shape is not the screen's sits on it, never stretched: fill (its middle kept, the overhang cut), fit (shown whole with black bars) or auto (fill unless that cuts more than a fifth, the standard)."],
            "remove": ["type": "boolean", "description": "true takes the picture out of its device, back where the screen was."],
        ], required: ["layer"]))

    static let modelToolNames: Set<String> = Set((modelTools + [extrudeTool, deviceTool, solidTool, modelerTool, blueprintTool]).map(\.name))

    static func modelRequest(_ name: String, _ args: [String: AgentJSON],
                             document: String?) -> Result<AgentRequest, AgentToolError> {
        func fail(_ words: String) -> Result<AgentRequest, AgentToolError> { .failure(AgentToolError("\(name): \(words)")) }
        switch name {
        case "add_solid":
            return solidRequest(args, document: document)
        case "model_solid":
            return modelerRequest(args, document: document)
        case "set_blueprint":
            return blueprintRequest(args, document: document)
        case "set_device":
            guard let layer = args["layer"]?.stringValue, !layer.isEmpty else {
                return fail("say layer: the id of the picture or clip from read_document.")
            }
            var kind: DeviceKind?
            if let said = args["device"]?.stringValue {
                guard let known = DeviceKind(rawValue: said.lowercased()) else {
                    let kinds = DeviceKind.allCases.map(\.rawValue).joined(separator: ", ")
                    return fail("device is one of \(kinds), not \(said).")
                }
                kind = known
            }
            var finish: DeviceFinish?
            if let said = args["finish"]?.stringValue {
                guard let known = DeviceFinish(rawValue: said.lowercased()) else {
                    return fail("finish is light or dark, not \(said).")
                }
                finish = known
            }
            var fit: ScreenFit??
            if let said = args["fit"]?.stringValue?.lowercased() {
                if said == "auto" {
                    fit = .some(nil)
                } else if let known = ScreenFit(rawValue: said) {
                    fit = .some(known)
                } else {
                    return fail("fit is auto, fill or fit, not \(said).")
                }
            }
            return .success(.setDevice(document: document, call: AgentDeviceCall(
                layer: layer, device: kind, remove: args["remove"]?.boolValue ?? false, finish: finish, fit: fit)))
        case "extrude":
            guard let layer = args["layer"]?.stringValue, !layer.isEmpty else {
                return fail("say layer: the id of the words, shape or picture from read_document.")
            }
            let depth = args["depth"]?.doubleValue
            if let depth, depth < 0 || !depth.isFinite { return fail("depth is 0 or more points.") }
            let bevel = args["bevel"]?.doubleValue
            if let bevel, bevel < 0 || !bevel.isFinite { return fail("bevel is 0 or more points.") }
            let finishes = ExtrusionFinish.allCases.map(\.rawValue).joined(separator: ", ")
            var finish: ExtrusionFinish?
            if let said = args["finish"]?.stringValue {
                guard let known = ExtrusionFinish(rawValue: said.lowercased()) else {
                    return fail("finish is one of \(finishes), not \(said).")
                }
                finish = known
            }
            var material: NaturalMaterial??
            if let said = args["material"]?.stringValue {
                if said.lowercased() == "none" {
                    material = .some(nil)
                } else if let known = NaturalMaterial(named: said) {
                    material = .some(known)
                } else {
                    let names = NaturalMaterial.allCases.map(\.rawValue).joined(separator: ", ")
                    return fail("material is one of \(names) or none, not \(said).")
                }
            }
            var edge: ExtrusionEdge?
            if let said = args["edge"]?.stringValue {
                guard let known = ExtrusionEdge(rawValue: said.lowercased()) else {
                    return fail("edge is chamfer or round, not \(said).")
                }
                edge = known
            }
            var look: ExtrusionFinish?
            if let said = args["look"]?.stringValue?.lowercased() {
                if said == "flat" {
                    return .success(.extrude(document: document, call: AgentExtrudeCall(layer: layer, depth: 0)))
                }
                guard let known = ExtrusionFinish(rawValue: said), ExtrusionFinish.looks.contains(known) else {
                    let looks = (ExtrusionFinish.looks.map(\.rawValue) + ["flat"]).joined(separator: ", ")
                    return fail("look is one of \(looks), not \(said).")
                }
                look = known
            }
            var fibres: FibreLook.Change?
            if let said = args["fibres"] {
                guard case .object(let fields) = said else {
                    return fail("fibres is an object of \(FibreLook.Change.names.joined(separator: ", ")), each 0 to 1.")
                }
                var change = FibreLook.Change()
                for (key, value) in fields {
                    guard FibreLook.Change.names.contains(key) else {
                        return fail("fibres takes \(FibreLook.Change.names.joined(separator: ", ")), not \(key).")
                    }
                    guard let v = value.doubleValue, v.isFinite, v >= 0, v <= 1 else {
                        return fail("fibres \(key) is a number from 0 to 1.")
                    }
                    switch key {
                    case "length": change.length = v
                    case "density": change.density = v
                    case "curl": change.curl = v
                    case "clumping": change.clumping = v
                    default: change.variation = v
                    }
                }
                fibres = change
            }
            return .success(.extrude(document: document, call: AgentExtrudeCall(
                layer: layer, depth: depth, bevel: bevel, finish: finish, edge: edge, look: look,
                material: material, fibres: fibres)))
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
            var material: NaturalMaterial??
            if let said = args["material"]?.stringValue {
                if said.lowercased() == "none" {
                    material = .some(nil)
                } else if let known = NaturalMaterial(named: said) {
                    material = .some(known)
                } else {
                    let names = NaturalMaterial.allCases.map(\.rawValue).joined(separator: ", ")
                    return fail("material is one of \(names) or none, not \(said).")
                }
            }
            let surface = args["surface"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
            // About the screen when show is said, or when nothing else is.
            let touchesScreen = args["show"] != nil || material == nil
            guard surface != nil || !touchesScreen else {
                return fail("say surface: one of the model's surfaces from read_document (leave it out only with material, for the whole model).")
            }
            return .success(.setModel(document: document, call: AgentModelScreenCall(
                layer: layer, surface: surface, show: args["show"]?.stringValue, touchesScreen: touchesScreen,
                material: material)))
        }
    }
}

// MARK: - Read back

extension AgentDocumentRead {
    /// A model layer, in add_model's, set_model's and set_layer's words.
    public struct ModelRead: Codable, Hashable, Sendable {
        /// The surfaces its file names, which set_model's surface takes.
        public var surfaces: [String]
        /// A solid box's faces, which set_model's surface also takes: words,
        /// a picture or a clip shown there is part of the solid.
        public var faces: [String]?
        public var screens: [ModelScreenRead]?
        /// The real materials it wears, the whole model's (no surface) first.
        public var materials: [ModelMaterialRead]?
        /// What a solid made from numbers was made from, in add_solid's words.
        public var shape: ShapeRead?
        /// True for a solid drawn with model_solid: give this layer to
        /// model_solid to keep working on it (its answer lists the faces).
        public var modeled: Bool?
        /// set_layer's 3D tip, swing and depth.
        public var tip: Double?
        public var swing: Double?
        public var depth: Double?
    }

    public struct ModelMaterialRead: Codable, Hashable, Sendable {
        /// The surface; nil is the whole model.
        public var surface: String?
        public var material: String
    }

    public struct ModelScreenRead: Codable, Hashable, Sendable {
        public var surface: String
        /// The id of the layer shown there.
        public var shows: String
    }

    /// An extruded layer, in extrude's and set_layer's words.
    public struct SolidRead: Codable, Hashable, Sendable {
        public var depth: Double
        public var bevel: Double
        public var finish: String
        public var edge: String?
        /// Its real material by name, when it has one.
        public var material: String?
        /// Fur, plush or felt's strands, as extrude's fibres says them.
        public var fibres: FibreLook?
        public var tip: Double?
        public var swing: Double?
    }

    /// A picture or clip shown inside a device, in set_device's words.
    public struct DeviceRead: Codable, Hashable, Sendable {
        public var device: String
        public var finish: String
        /// fill or fit, as it is drawn now; `auto` says it is chosen for the picture.
        public var fit: String
        public var auto: Bool?
        /// Where the screen lies inside the layer's frame at rest, in canvas points.
        public var screen: Rect
        public var tip: Double?
        public var swing: Double?
    }

    public static func device(of layer: PhotonzCore.Layer) -> DeviceRead? {
        guard let device = layer.drawnDevice else { return nil }
        func said(_ value: Double?) -> Double? {
            guard let value, abs(value) > 1e-9 else { return nil }
            return tidy(value)
        }
        let screen = device.kind.shape.screenRect(in: layer.frame)
        let fit = device.fit(pictureAspect: layer.devicePictureAspect ?? device.kind.shape.screenAspect)
        return DeviceRead(device: device.kind.rawValue, finish: device.finish.rawValue, fit: fit.rawValue,
                          auto: device.fit == nil ? true : nil,
                          screen: Rect(x: tidy(Double(screen.minX)), y: tidy(Double(screen.minY)),
                                       width: tidy(Double(screen.width)), height: tidy(Double(screen.height))),
                          tip: said(layer.turn3D?.rotationX), swing: said(layer.turn3D?.rotationY))
    }

    public static func solid(of layer: PhotonzCore.Layer) -> SolidRead? {
        guard layer.model == nil, let extrusion = layer.drawnExtrusion else { return nil }
        func said(_ value: Double?) -> Double? {
            guard let value, abs(value) > 1e-9 else { return nil }
            return tidy(value)
        }
        return SolidRead(depth: tidy(extrusion.depth), bevel: tidy(extrusion.bevel), finish: extrusion.finish.rawValue,
                         edge: extrusion.edge.rawValue, material: extrusion.material?.rawValue,
                         fibres: extrusion.fibreLook.map { look in
                             FibreLook(length: tidy(look.length), density: tidy(look.density), curl: tidy(look.curl),
                                       clumping: tidy(look.clumping), variation: tidy(look.variation))
                         },
                         tip: said(layer.turn3D?.rotationX), swing: said(layer.turn3D?.rotationY))
    }

    public static func model(of layer: PhotonzCore.Layer) -> ModelRead? {
        guard let model = layer.model else { return nil }
        func said(_ value: Double?) -> Double? {
            guard let value, abs(value) > 1e-9 else { return nil }
            return tidy(value)
        }
        let screens = (model.screens ?? []).map { ModelScreenRead(surface: $0.material, shows: $0.source.uuidString) }
        let worn = (model.worn ?? []).map { ModelMaterialRead(surface: $0.surface, material: $0.material.rawValue) }
        return ModelRead(surfaces: model.materials, faces: model.faceNames.isEmpty ? nil : model.faceNames, screens: screens.isEmpty ? nil : screens,
                         materials: worn.isEmpty ? nil : worn, shape: shape(of: model),
                         modeled: model.modeled == nil ? nil : true,
                         tip: said(layer.turn3D?.rotationX), swing: said(layer.turn3D?.rotationY),
                         depth: said(layer.turn3D?.depth))
    }
}
