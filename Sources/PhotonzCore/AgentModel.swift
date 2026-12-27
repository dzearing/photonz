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
    /// A pattern made by code to lay on the material (`MaterialPattern`):
    /// what it says changes, the rest stays. Nil leaves it.
    public var pattern: MaterialPattern.Change?
    /// Takes the pattern off, leaving the material.
    public var takesPatternOff = false
    /// What is tuned on the finish (`MaterialTuning`): what it says changes,
    /// the rest stays. Nil leaves it.
    public var finish: MaterialTuning?
    /// Whether the model stands on the lit set's floor (`ModelContent.standsOnFloor`);
    /// nil leaves it.
    public var floor: Bool?
    /// Degrees the pattern's run is turned; nil leaves it.
    public var turn: Double?
    /// Metres the pattern is moved along its run and across it; nil leaves it.
    public var shift: [Double]?
    /// The way the face it is set on looks, in the model's frame, which a
    /// turn swings the run about: filled in by the app from a modelled
    /// solid's face, never said by an agent.
    public var facing: Vec3?

    public init(layer: String, surface: String?, show: String?, touchesScreen: Bool = true,
                material: NaturalMaterial?? = nil) {
        self.layer = layer
        self.surface = surface
        self.show = show
        self.touchesScreen = touchesScreen
        self.material = material
    }

    /// Whether the call lays, changes, moves or takes off a pattern.
    public var touchesPattern: Bool { pattern != nil || takesPatternOff || turn != nil || shift != nil }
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
        // A part or group by its name: every surface of it, in the one step.
        if let said = call.surface, !model.showSurfaces.contains(said),
           let tree = model.modeled?.parts.map(ModelerPartTree.init), let part = tree.node(named: said) {
            guard !call.touchesScreen else {
                return .failure(AgentToolError("set_model: \(part.name) is a part; show a picture on one of its faces."))
            }
            let mine = tree.surfaces(of: [part.id], in: model.materials)
            guard !mine.isEmpty else { return .failure(AgentToolError("set_model: \(part.name) has no surfaces to dress.")) }
            var whole = self
            for surface in mine {
                var one = call
                one.surface = surface
                one.facing = nil
                if case .failure(let error) = whole.agentSetModel(one) { return .failure(error) }
            }
            self = whole
            return .success(())
        }
        if let surface = call.surface, !model.showSurfaces.contains(surface) {
            let names = model.showSurfaces.joined(separator: ", ")
            return .failure(AgentToolError("set_model: \(layer.name) has no surface \(surface); its surfaces are \(names)."))
        }
        if call.touchesScreen && call.surface == nil {
            return .failure(AgentToolError("set_model: say surface, the one to show a picture on; read_document lists them."))
        }
        let face = call.surface.flatMap { model.face(named: $0) }
        if face != nil, call.material != nil || call.touchesPattern || call.finish != nil {
            return .failure(AgentToolError("set_model: a face takes words or a picture, not a material; dress the solid without a surface."))
        }
        if call.touchesPattern {
            // A pattern lies on a material: the surface's own, the one this
            // call puts on, or the whole model's (which it then takes as its
            // own, so the pattern is its alone). A built surface brings its own.
            let under: NaturalMaterial? = switch call.material {
            case .some(let said): said
            case .none: model.material(for: call.surface)
            }
            if under == nil, !call.takesPatternOff, call.pattern?.surface == nil {
                let what = call.surface.map { "on \($0)" } ?? "on the model"
                return .failure(AgentToolError("set_model: a pattern lies on a material, and there is none \(what); say material too."))
            }
        }
        if let finish = call.finish, !finish.isEmpty {
            let under: NaturalMaterial? = switch call.material {
            case .some(let said): said
            case .none: model.material(for: call.surface)
            }
            guard let under else {
                let what = call.surface.map { "on \($0)" } ?? "on the model"
                return .failure(AgentToolError("set_model: finish tunes a material, and there is none \(what); say material too."))
            }
            if let lacking = finish.says.first(where: { !under.tunes.contains($0) }) {
                let has = under.tunes.map(\.rawValue).joined(separator: ", ")
                let instead = has.isEmpty ? "it wears its own" : "it has \(has)"
                return .failure(AgentToolError("set_model: \(under.rawValue) has no \(lacking.rawValue) to tune; \(instead)."))
            }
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
            if let material = call.material { $0.model?.wear(material, on: call.surface, showing: call.pattern == nil) }
            if let finish = call.finish { $0.model?.tune(finish, on: call.surface) }
            if let floor = call.floor { $0.standOnFloor(floor) }
            if call.touchesPattern, var m = $0.model {
                m.layPattern(call)
                $0.model = m
            }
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

    /// set_model's pattern object read into what it changes.
    static func patternChange(_ json: AgentJSON) -> Result<MaterialPattern.Change, AgentToolError> {
        guard let o = json.objectValue else {
            return .failure(AgentToolError("pattern is an object of named numbers (kind, size, color, ...) or \"none\"."))
        }
        var change = MaterialPattern.Change()
        for (key, value) in o {
            switch key {
            case "kind":
                guard let said = value.stringValue, let kind = MaterialPattern.Kind(named: said) else {
                    let names = MaterialPattern.Kind.said.map(\.rawValue).joined(separator: ", ")
                    return .failure(AgentToolError("pattern kind is one of \(names), not \(value.stringValue ?? value.typeName)."))
                }
                change.kind = kind
            case "color":
                guard let said = value.stringValue, let hex = hexColour(said) else {
                    return .failure(AgentToolError("pattern color is #RRGGBB, not \(value.stringValue ?? value.typeName)."))
                }
                change.colorHex = hex
            case "seed":
                guard let n = value.intValue ?? value.doubleValue.map({ Int($0) }) else {
                    return .failure(AgentToolError("pattern seed is a whole number."))
                }
                change.seed = n
            case "photo":
                guard let said = value.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !said.isEmpty else {
                    return .failure(AgentToolError("pattern photo is the full path of a picture file on this Mac."))
                }
                let path = (said as NSString).expandingTildeInPath
                guard path.hasPrefix("/") else {
                    return .failure(AgentToolError("pattern photo needs the full path of the picture (from /), not \(said)."))
                }
                guard FileManager.default.fileExists(atPath: path) else {
                    return .failure(AgentToolError("pattern photo: there is no file at \(path)."))
                }
                change.photo = path
            case "species":
                guard let said = value.stringValue, let species = WoodSpecies(named: said) else {
                    let names = WoodSpecies.allCases.map(\.rawValue).joined(separator: ", ")
                    return .failure(AgentToolError("pattern species is one of \(names), not \(value.stringValue ?? value.typeName)."))
                }
                change.species = species
            case "cut":
                guard let said = value.stringValue, let cut = WoodCut(named: said) else {
                    let names = WoodCut.allCases.map(\.rawValue).joined(separator: ", ")
                    return .failure(AgentToolError("pattern cut is one of \(names), not \(value.stringValue ?? value.typeName)."))
                }
                change.cut = cut
            case "figure":
                guard let said = value.stringValue, let figure = WoodFigure(named: said) else {
                    let names = WoodFigure.allCases.map(\.rawValue).joined(separator: ", ")
                    return .failure(AgentToolError("pattern figure is one of \(names), not \(value.stringValue ?? value.typeName)."))
                }
                change.figure = figure
            case "finish":
                // Wood and the surfaces a building is made of each have theirs;
                // what the pattern is says which is meant.
                let said = value.stringValue ?? ""
                change.finish = WoodFinish(named: said)
                change.builtFinish = BuiltFinish(named: said)
                if change.finish == nil, change.builtFinish == nil {
                    return .failure(AgentToolError("pattern finish is one of \(finishNames), not \(value.stringValue ?? value.typeName)."))
                }
            case "tint":
                guard let said = value.stringValue, let hex = hexColour(said) else {
                    return .failure(AgentToolError("pattern tint is the paint's or stain's #RRGGBB, not \(value.stringValue ?? value.typeName)."))
                }
                change.tintHex = hex
            case "layout":
                let said = value.stringValue ?? ""
                change.layout = BoardLayout(named: said)
                change.bond = BuiltLayout(named: said)
                if change.layout == nil, change.bond == nil {
                    return .failure(AgentToolError("pattern layout is one of \(layoutNames), not \(value.stringValue ?? value.typeName)."))
                }
            case "surface", "cutFrom":
                if key == "cutFrom", value.stringValue?.lowercased() == "none" {
                    change.cutFrom = .some(nil)
                    continue
                }
                guard let said = value.stringValue, let surface = BuiltSurface(named: said),
                      key == "surface" || surface.family == .stone || surface == .terrazzo else {
                    let names = (key == "surface" ? BuiltSurface.allCases : BuiltSurface.Family.stone.surfaces + [.terrazzo])
                        .map(\.rawValue).joined(separator: ", ")
                    return .failure(AgentToolError("pattern \(key) is one of \(names), not \(value.stringValue ?? value.typeName)."))
                }
                if key == "surface" { change.surface = surface } else { change.cutFrom = surface }
            case "grout":
                guard let said = value.stringValue, let hex = hexColour(said) else {
                    return .failure(AgentToolError("pattern grout is the grout's or mortar's #RRGGBB (joint is its width in metres), not \(value.stringValue ?? value.typeName)."))
                }
                change.groutHex = hex
            case "start":
                if value.stringValue?.lowercased() == "none" {
                    change.start = .some(nil)
                    continue
                }
                guard let said = value.stringValue, let start = PatternStart(rawValue: said.lowercased()) else {
                    let names = PatternStart.allCases.map(\.rawValue).joined(separator: ", ")
                    return .failure(AgentToolError("pattern start is one of \(names) or none, not \(value.stringValue ?? value.typeName)."))
                }
                change.start = start
            case "size", "contrast", "sharpness", "warp", "stretch", "roughness", "relief", "grain", "knots", "joint":
                guard let v = value.doubleValue, v.isFinite else {
                    return .failure(AgentToolError("pattern \(key) is a number."))
                }
                switch key {
                case "size": change.size = v
                case "contrast": change.contrast = v
                case "sharpness": change.sharpness = v
                case "warp": change.warp = v
                case "stretch": change.stretch = v
                case "roughness": change.roughness = v
                case "grain": change.grain = v
                case "knots": change.knots = v
                case "joint": change.grout = v
                default: change.relief = v
                }
            default:
                let names = MaterialPattern.Change.names.joined(separator: ", ")
                return .failure(AgentToolError("pattern has no \(key); its numbers are \(names)."))
            }
        }
        // A finish or a layout said with a surface or a species is that one's.
        if let surface = change.surface {
            if let said = o["finish"]?.stringValue, change.builtFinish?.nearest(in: surface.finishes) == nil {
                let names = surface.finishes.map(\.rawValue).joined(separator: ", ")
                return .failure(AgentToolError(names.isEmpty ? "\(surface.rawValue) has no finish to choose."
                    : "\(surface.rawValue)'s finish is one of \(names), not \(said)."))
            }
            if let said = o["layout"]?.stringValue, change.bond.map(surface.layouts.contains) != true {
                let names = surface.layouts.map(\.rawValue).joined(separator: ", ")
                return .failure(AgentToolError(names.isEmpty ? "\(surface.rawValue) has no layout to choose."
                    : "\(surface.rawValue)'s layout is one of \(names), not \(said)."))
            }
        } else if change.species != nil {
            if let said = o["finish"]?.stringValue, change.finish == nil {
                return .failure(AgentToolError("a wood's finish is one of \(WoodFinish.allCases.map(\.rawValue).joined(separator: ", ")), not \(said)."))
            }
            if let said = o["layout"]?.stringValue, change.layout == nil {
                return .failure(AgentToolError("a wood's layout is one of \(BoardLayout.allCases.map(\.rawValue).joined(separator: ", ")), not \(said)."))
            }
        }
        // A photo alone says what kind of pattern it is.
        if change.photo != nil, change.kind == nil { change.kind = .photo }
        return .success(change)
    }

    /// What a pattern's finish and layout may be: wood's, then a built surface's.
    static let finishNames = "for wood \(WoodFinish.allCases.map(\.rawValue).joined(separator: ", ")); for a surface \(BuiltFinish.allCases.map(\.rawValue).joined(separator: ", "))"
    static let layoutNames = "for boards \(BoardLayout.allCases.map(\.rawValue).joined(separator: ", ")); for tile and brick \(BuiltLayout.allCases.map(\.rawValue).joined(separator: ", "))"

    /// set_model's finish object read into what it tunes.
    static func finishTuning(_ json: AgentJSON) -> Result<MaterialTuning, AgentToolError> {
        let names = MaterialTuning.Tune.allCases.map(\.rawValue).joined(separator: ", ")
        guard let o = json.objectValue else {
            return .failure(AgentToolError("finish is an object of named settings (\(names))."))
        }
        var tuning = MaterialTuning()
        for (key, value) in o {
            guard let tune = MaterialTuning.Tune(rawValue: key) else {
                return .failure(AgentToolError("finish has no \(key); its settings are \(names)."))
            }
            if tune == .color {
                guard let said = value.stringValue, let hex = hexColour(said) else {
                    return .failure(AgentToolError("finish color is #RRGGBB, not \(value.stringValue ?? value.typeName)."))
                }
                tuning.colorHex = hex
                continue
            }
            guard let number = value.doubleValue, number.isFinite else {
                return .failure(AgentToolError("finish \(key) is a number."))
            }
            tuning[tune] = number
        }
        return .success(tuning.bounded)
    }

    /// What a call's pattern, turn and shift say (set_model's and
    /// model_solid's alike).
    struct PatternWords {
        var pattern: MaterialPattern.Change?
        var takesOff = false
        var turn: Double?
        var shift: [Double]?
        var touches: Bool { pattern != nil || takesOff || turn != nil || shift != nil }
    }

    /// Reads pattern ("none" takes it off), turn and shift from a call.
    static func patternWords(_ args: [String: AgentJSON]) -> Result<PatternWords, AgentToolError> {
        var words = PatternWords()
        if let said = args["pattern"] {
            if said.stringValue?.lowercased() == "none" {
                words.takesOff = true
            } else {
                switch patternChange(said) {
                case .success(let change): words.pattern = change
                case .failure(let error): return .failure(error)
                }
            }
        }
        if let said = args["turn"] {
            guard let turn = said.doubleValue, turn.isFinite else { return .failure(AgentToolError("turn is degrees, a number.")) }
            words.turn = turn
        }
        if let said = args["shift"] {
            guard let pair = said.arrayValue?.compactMap(\.doubleValue), pair.count == 2, pair.allSatisfy(\.isFinite) else {
                return .failure(AgentToolError("shift is [along, across] in metres, two numbers."))
            }
            words.shift = pair
        }
        return .success(words)
    }

    /// set_model's pattern argument.
    static let patternProperty: AgentJSON = [
        "description": "A pattern made by code laid on the material, its numbers in the model's own metres; what you leave out stays (a new kind starts from its own). \"none\" takes it off. The surface takes the whole model's material as its own when it has none. Each kind made by code fills space, so it wraps corners and round faces with no seam. kind: noise (mottling: plaster, stone, concrete), cells (pieces with joints: tiles, flagstones), stripes (bands across the run, broken into lengths: boards, planks, siding), rings (growth rings about the run: wood grain), or photo: a picture file of a real surface on this Mac (photo: its full path; it stays where it is), made to tile with no seam, its relief and polish read from its light and dark, laid on each face from the side it faces. size: metres of one blot, piece, band or ring gap (a plank 0.15, a tile 0.3, a ring 0.006), or how wide one copy of a photo is. color #RRGGBB it runs toward and contrast 0 to 1 how far. sharpness 0 soft to 1 hard edged. warp 0 ruled to 1 wandering. stretch 1 or more: a feature's length to its width (a board 11.8, each board then its own length about that). roughness 0 to 1 its polish where it is on. relief metres deep (a tile joint 0.002). grain: metres between the growth lines each stripe board is cut through (0.004), every board its own slice of one log; 0 none. A new kind comes at its true size on the material (on wood, stripes are 14 cm boards with 4 mm grain; a photo spans 1 m). seed: another arrangement of the same look (Vary); photos are laid in randomly placed patches so no copy repeats. species: which wood boards or rings are (each with its own colours, ring spacing, rays, pores and knots; boards unless kind is rings). cut: plain (arches), quarter (straight lines, oak's flecks), rift, end (end grain blocks). figure: none, curly, burl. knots 0 clear to 1 rustic. finish: what was done to the wood, with its own sheen (tint #RRGGBB: the paint or stain). layout: how a floor's boards are laid, at that layout's usual board size; each board its own grain. start: the side the first full board lies along. A species on a beam, post or rail part, with no layout, is one timber: grain along its length, rings on its ends, turned at a one-piece frame's mitres. surface: a whole built surface at its real size instead of a kind: painted wall textures, stucco, stone, tile, brick, concrete, carpet, or patina over a metal; tint is its paint, glaze or yarn, finish its sheen or polish, layout its bond, grout #RRGGBB and joint metres wide between tiles or bricks, cutFrom the stone its tiles are cut from. Stone's veins run on over an edge. A surface needs no material of its own.",
        "anyOf": .array([
            .object(["type": "string", "enum": .array([.string("none")])]),
            .object(["type": "object", "properties": .object([
                "kind": .object(["type": "string", "description": .string(MaterialPattern.Kind.said.map(\.rawValue).joined(separator: ", "))]),
                "size": .object(["type": "number"]), "color": .object(["type": "string"]),
                "contrast": .object(["type": "number"]), "sharpness": .object(["type": "number"]),
                "warp": .object(["type": "number"]), "stretch": .object(["type": "number"]),
                "roughness": .object(["type": "number"]), "relief": .object(["type": "number"]),
                "seed": .object(["type": "integer"]),
                "grain": .object(["type": "number"]),
                "photo": .object(["type": "string"]),
                "species": .object(["type": "string", "description": .string(WoodSpecies.allCases.map(\.rawValue).joined(separator: ", "))]),
                "cut": .object(["type": "string", "description": .string(WoodCut.allCases.map(\.rawValue).joined(separator: ", "))]),
                "figure": .object(["type": "string", "description": .string(WoodFigure.allCases.map(\.rawValue).joined(separator: ", "))]),
                "knots": .object(["type": "number"]),
                "finish": .object(["type": "string", "description": .string(finishNames)]),
                "tint": .object(["type": "string"]),
                "layout": .object(["type": "string", "description": .string(layoutNames)]),
                "surface": .object(["type": "string", "description": .string(BuiltSurface.allCases.map(\.rawValue).joined(separator: ", "))]),
                "grout": .object(["type": "string"]), "joint": .object(["type": "number"]),
                "cutFrom": .object(["type": "string", "description": .string("a stone, terrazzo or none")]),
                "start": .object(["type": "string", "description": .string(PatternStart.allCases.map(\.rawValue).joined(separator: ", ") + ", none")]),
            ])]),
        ]),
    ]

    static let finishProperty: AgentJSON = [
        "type": "object",
        "description": "Settings of the material worn there; what you leave out stays. color #RRGGBB: the surface's own colour (any material that takes one). car-paint: flake 0 (solid) to 1 (full metallic), flakeSize metres across (0.0004), gloss 0 satin to 1 a mirror. carbon-fiber: weave metres a tow is wide (0.002), gloss. tinted-glass: tint 0 clear to 1 nearly black. light: brightness 0 to 60 in lit panels (4; a lamp seen on is 10 and up), gloss 1 a clear lens to 0 a paper or frosted shade, beam 0 (none) to 1: a headlamp's, so the camera's lens flares as it looks down it. water: wind 0 (still, a mirror) to 1 (rough waves), 0.25 a breeze; color tints it over metres.",
        "properties": .object([
            "color": .object(["type": "string"]), "flake": .object(["type": "number"]),
            "flakeSize": .object(["type": "number"]), "weave": .object(["type": "number"]),
            "gloss": .object(["type": "number"]), "tint": .object(["type": "number"]),
            "brightness": .object(["type": "number"]), "beam": .object(["type": "number"]),
            "wind": .object(["type": "number"]),
        ]),
    ]

    static let modelTools: [AgentTool] = [
        AgentTool(
            name: "add_model",
            description: "Bring a 3D model file on this Mac (USDZ, USD, OBJ, PLY, STL) in as a layer: a real object lit by the scene light (set_light), seen through the camera, casting its shadow on the layers behind. Turn and place it with set_layer's tip, swing, rotation and depth; put a picture or clip on a surface with set_model. read_document lists its surfaces.",
            inputSchema: schema([
                "document": ["type": "string", "description": "The document's id from list_documents, such as d2. Left out: the one you last made or opened, else the one in front."],
                "path": ["type": "string", "description": "The model file's full path on this Mac."],
                "frame": boxProperty("The box the model is fitted in, in canvas points. Centred, half the canvas's shorter side, when left out."),
                "name": ["type": "string", "description": "The layer's name in the Layers list. The file's name when left out."],
            ], required: ["path"])),
        AgentTool(
            name: "set_model",
            description: "Show a picture or a clip layer on one surface of a model layer, by the surface's name from read_document (a laptop's Screen playing a recording), or words, a picture or a clip on a solid box's face (a terminal on a glass pane), part of the box from then on; take it off with show null; or dress a surface or the whole model in a real material with a pattern (boards, tiles, grain). One undo step.",
            inputSchema: schema([
                "document": ["type": "string", "description": "The document's id from list_documents, such as d2. Left out: the one you last made or opened, else the one in front."],
                "layer": ["type": "string", "description": "The model layer's id from read_document."],
                "surface": ["type": "string", "description": "The surface's name, as read_document lists it under model.surfaces, or a solid box's face under model.faces (Front, Back, Left, Right, Top, Bottom): words, a picture or a clip shown on a face become part of the box, kept where they lay over it and drawn only there. With material, finish or pattern it may also be a part's or a group's name: every surface of it is dressed in one step. Leave it out with material to dress the whole model."],
                "show": ["type": ["string", "null"], "description": "The id of the picture or clip layer to show there (on a face, words or a drawing too); null takes it off."],
                "material": ["type": "string", "enum": .array((NaturalMaterial.allCases.map(\.rawValue) + ["none"]).map { .string($0) }), "description": "A real material for the surface, or the whole model with no surface, drawn in full under a real light (set_light): the same list as extrude's. Plastic, cloth, ceramic, rubber, paper, anodized metal and glass keep the file's own colour; bare metals and wood wear their own. none takes it off (a surface then wears the whole model's). Leaves a screen as it is."],
                "finish": finishProperty,
                "pattern": patternProperty,
                "turn": ["type": "number", "description": "Degrees the pattern's run is turned about the face. 0 runs level; 90 stands boards up, round a post too. On the whole model or a part it turns the level faces, and standing ones keep their boards level."],
                "shift": ["type": "array", "items": ["type": "number"], "description": "[along, across] metres the pattern is moved, so a board's edge or a tile's joint lands where you want it."],
                "floor": ["type": "boolean", "description": "true: the model stands on the lit set's floor wherever its frame lays it, and stays planted while keys turn it. false: it stands where it is laid."],
            ], required: ["layer"])),
    ]

    static let extrudeTool = AgentTool(
        name: "extrude",
        description: "Push words, a shape, a path or a still picture back into a solid, lit by set_light, turned with set_layer's tip and swing. Words stay editable and, in a lit room, stand on the floor by their baseline where they were laid flat; group a line's words to turn them as one. Use 3D type rarely, on one solid colour, and let light and a slow turn do the work. depth 0 or look flat makes it flat again.",
        inputSchema: schema([
            "document": ["type": "string", "description": "The document's id from list_documents, such as d2. Left out: the one you last made or opened, else the one in front."],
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
            "document": ["type": "string", "description": "The document's id from list_documents, such as d2. Left out: the one you last made or opened, else the one in front."],
            "layer": ["type": "string", "description": "The picture or clip layer's id from read_document."],
            "device": ["type": "string", "enum": .array(DeviceKind.allCases.map { .string($0.rawValue) }), "description": "macbook-pro (the standard), display (Studio Display on its stand), iphone (upright) or ipad (landscape)."],
            "finish": ["type": "string", "enum": .array(DeviceFinish.allCases.map { .string($0.rawValue) }), "description": "light (silver, the standard) or dark (near black)."],
            "fit": ["type": "string", "enum": ["auto", "fill", "fit"], "description": "How a picture whose shape is not the screen's sits on it, never stretched: fill (its middle kept, the overhang cut), fit (shown whole with black bars) or auto (fill unless that cuts more than a fifth, the standard)."],
            "remove": ["type": "boolean", "description": "true takes the picture out of its device, back where the screen was."],
        ], required: ["layer"]))

    static let modelToolNames: Set<String> = Set((modelTools + [extrudeTool, deviceTool, solidTool, modelerTool, blueprintTool, matchTool]).map(\.name))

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
        case "match_pictures":
            return matchRequest(args, document: document)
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
            let words: PatternWords
            switch Self.patternWords(args) {
            case .success(let read): words = read
            case .failure(let error): return fail(error.message)
            }
            let (pattern, takesPatternOff, turn, shift) = (words.pattern, words.takesOff, words.turn, words.shift)
            let touchesPattern = words.touches
            var finish: MaterialTuning?
            if let said = args["finish"] {
                switch Self.finishTuning(said) {
                case .success(let read): finish = read
                case .failure(let error): return fail(error.message)
                }
            }
            // About the screen when show is said, or when nothing else is.
            let floor = args["floor"]?.boolValue
            let touchesScreen = args["show"] != nil || (material == nil && finish == nil && !touchesPattern && floor == nil)
            guard surface != nil || !touchesScreen else {
                return fail("say surface: one of the model's surfaces from read_document (leave it out only with material, for the whole model).")
            }
            var call = AgentModelScreenCall(layer: layer, surface: surface, show: args["show"]?.stringValue,
                                            touchesScreen: touchesScreen, material: material)
            call.pattern = pattern
            call.floor = floor
            call.finish = finish
            call.takesPatternOff = takesPatternOff
            call.turn = turn
            call.shift = shift
            return .success(.setModel(document: document, call: call))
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
        /// True where it stands on the lit set's floor (set_model floor).
        public var floor: Bool?
        /// set_layer's 3D tip, swing and depth.
        public var tip: Double?
        public var swing: Double?
        public var depth: Double?
    }

    public struct ModelMaterialRead: Codable, Hashable, Sendable {
        /// The surface; nil is the whole model.
        public var surface: String?
        public var material: String
        /// What is tuned on it, by set_model finish's names; nil for its own.
        public var finish: FinishRead?
        /// The pattern laid on it, in set_model's words; nil for none.
        public var pattern: PatternRead?
        /// Degrees its run is turned, and metres it is moved along and
        /// across; nil when not.
        public var turn: Double?
        public var shift: [Double]?

        public init(surface: String?, material: String, finish: FinishRead? = nil, pattern: PatternRead? = nil, turn: Double? = nil,
                    shift: [Double]? = nil) {
            self.surface = surface
            self.material = material
            self.finish = finish
            self.pattern = pattern
            self.turn = turn
            self.shift = shift
        }
    }

    /// What is tuned on a finish, by the names set_model's finish takes.
    public struct FinishRead: Codable, Hashable, Sendable {
        public var color: String?
        public var flake: Double?
        public var flakeSize: Double?
        public var weave: Double?
        public var gloss: Double?
        public var tint: Double?
        public var brightness: Double?
        public var beam: Double?
        public var wind: Double?

        init(_ tuning: MaterialTuning) {
            color = tuning.colorHex
            flake = tuning.flake
            flakeSize = tuning.flakeSize
            weave = tuning.weave
            gloss = tuning.gloss
            tint = tuning.tint
            brightness = tuning.brightness
            beam = tuning.beam
            wind = tuning.wind
        }
    }

    /// A pattern made by code, every number by the name set_model takes.
    public struct PatternRead: Codable, Hashable, Sendable {
        /// Nil for a built surface, which `surface` names; so are the
        /// numbers it does not use.
        public var kind: String?
        public var size: Double
        public var color: String?
        public var contrast: Double?
        public var sharpness: Double?
        public var warp: Double?
        public var stretch: Double?
        public var roughness: Double?
        public var relief: Double
        public var seed: Int
        /// A photo pattern's file.
        public var photo: String?
        /// Metres between a board's growth lines, when its boards have grain.
        public var grain: Double?
        /// Which wood, how it was cut, its figure and how knotty, when the
        /// pattern is a species' boards or rings.
        public var species: String?
        public var cut: String?
        public var figure: String?
        public var knots: Double?
        /// What was done to the wood, and its paint's or stain's colour.
        public var finish: String?
        public var tint: String?
        /// How its boards are laid, and the side the first lies along.
        public var layout: String?
        public var start: String?
        /// Which stone, tile, brick, plaster, concrete or carpet it is, its
        /// grout's colour and width, and the stone its tiles are cut from.
        public var surface: String?
        public var grout: String?
        public var joint: Double?
        public var cutFrom: String?

        init(_ p: MaterialPattern, placement: MaterialPlacement? = nil) {
            size = p.size
            if let look = p.bounded.built {
                relief = p.relief
                seed = p.seed
                roughness = p.roughness
                surface = look.surface.rawValue
                finish = look.shownFinish?.rawValue
                layout = look.shownLayout?.rawValue
                tint = look.surface.takesTint && look.cutFrom == nil ? look.shownTintHex : nil
                grout = look.shownGroutHex
                joint = look.shownGrout
                cutFrom = look.cutFrom?.rawValue
                return
            }
            kind = p.kind.rawValue
            color = p.colorHex
            contrast = p.contrast
            sharpness = p.sharpness
            warp = p.warp
            stretch = p.stretch
            roughness = p.roughness
            relief = p.relief
            seed = p.seed
            photo = p.photo
            grain = p.grain
            if let wood = p.wood {
                species = wood.species.rawValue
                cut = wood.cut.rawValue
                figure = wood.figure.rawValue
                knots = wood.knotAmount
                finish = wood.finish?.rawValue
                tint = wood.finish?.takesTint == true ? wood.tintHex ?? wood.finish?.standardTint : nil
            }
            layout = p.layout?.rawValue
            start = placement?.start?.rawValue
        }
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
        let worn = (model.worn ?? []).map { w -> ModelMaterialRead in
            let place = w.placement?.bounded
            let shift = place.map { [tidy($0.shiftAlong), tidy($0.shiftAcross)] }
            return ModelMaterialRead(surface: w.surface, material: w.material.rawValue, finish: w.finish.map(FinishRead.init), pattern: w.pattern.map { PatternRead($0, placement: w.placement) },
                                     turn: said(place?.turn), shift: shift == [0, 0] ? nil : shift)
        }
        return ModelRead(surfaces: model.materials, faces: model.faceNames.isEmpty ? nil : model.faceNames, screens: screens.isEmpty ? nil : screens,
                         materials: worn.isEmpty ? nil : worn, shape: shape(of: model),
                         modeled: model.modeled == nil ? nil : true,
                         floor: layer.floorHold == .stands ? true : nil,
                         tip: said(layer.turn3D?.rotationX), swing: said(layer.turn3D?.rotationY),
                         depth: said(layer.turn3D?.depth))
    }
}
