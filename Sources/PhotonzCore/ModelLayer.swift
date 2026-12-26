import CoreGraphics
import Foundation

// MARK: - A 3D model as a layer
//
// A real object on the set: a laptop whose screen plays the recording, a
// logo turned into a solid, a shape that turns and catches the light. The
// document holds which file and how it is set up, never a mesh: the file's
// bytes live beside the pictures in PhotonzRender (`ModelStore`), the way a
// picture's pixels live in `ImageStore`.
//
// A model layer is a picture layer with a model on it, the way a clip is a
// picture layer with a recording on it (`Layer.movie`): its content is the
// picture of the model at rest (its poster, what anything that reads pixels
// sees), and the renderer draws the model afresh in its place every frame.
// So it moves, resizes, fades, grades, blurs and casts its shadow exactly as
// any picture does, and none of that had to be written twice.
//
// One camera and one light. The model is drawn from the document's camera
// (`ModelView`), lit from where the scene light stands (`towardLight`), and
// its turn about X and Y is the layer's own 3D turn: the same handles and the
// same keys as a turned card. The difference is who takes the turn. A card
// is a flat picture warped onto its turned corners; a model turns INSIDE its
// picture, so its card only ever moves toward or away from the camera
// (`spaceAffine`), and the box on the canvas is the box the model sits in.

/// A 3D model file the document holds, by id. Its bytes live in PhotonzRender.
public struct ModelRef: Hashable, Codable, Sendable {
    public let id: UUID
    /// The kind of file it is (`usdz`, `obj`), lower case: what it is read as.
    public let fileExtension: String

    public init(id: UUID = UUID(), fileExtension: String) {
        self.id = id
        self.fileExtension = fileExtension.lowercased()
    }
}

/// A picture or a clip shown on one surface of a model: a laptop's screen
/// playing a recording. The source is another layer in the document, so a clip
/// plays on the screen frame for frame as it plays anywhere else.
public struct ModelScreen: Hashable, Codable, Sendable {
    /// The surface it is shown on, by the name the model's file gives it.
    public var material: String
    /// The layer whose picture is shown there.
    public var source: UUID
    /// On a solid's face (`SolidFace`): where on the face the layer sits, as
    /// shares of the face with its top left at 0, 0. Nil fills the surface,
    /// which is how a model file's own screen is shown.
    public var area: CGRect?

    public init(material: String, source: UUID, area: CGRect? = nil) {
        self.material = material
        self.source = source
        self.area = area
    }
}

/// A real material a model wears (`NaturalMaterial`): on one surface, by
/// the name its file gives it, or on the whole model when `surface` is nil.
/// The file's own colours and textures stay where the material takes a
/// colour (plastic, cloth, glass); a bare metal or wood wears its own.
public struct ModelWorn: Hashable, Codable, Sendable {
    /// The surface it is worn on; nil is every surface.
    public var surface: String?
    public var material: NaturalMaterial
    /// A pattern made by code laid on the material (`MaterialPattern`): boards,
    /// tiles, mottling, rings. Nil is the material plain.
    public var pattern: MaterialPattern?
    /// Where the pattern lies (`MaterialPlacement`); nil is level, from the
    /// model's own origin.
    public var placement: MaterialPlacement?
    /// What is tuned about the finish (`MaterialTuning`): nil is as it comes.
    public var finish: MaterialTuning?

    public init(surface: String?, material: NaturalMaterial, pattern: MaterialPattern? = nil,
                placement: MaterialPlacement? = nil, finish: MaterialTuning? = nil) {
        self.surface = surface
        self.material = material
        self.pattern = pattern
        self.placement = placement
        self.finish = finish
    }
}

/// What makes a layer a 3D model.
public struct ModelContent: Hashable, Codable, Sendable {
    public var asset: ModelRef
    /// The surfaces the file names, in its own order, read when it was
    /// brought in: what a screen can be put on, and what an agent is told.
    public var materials: [String]
    /// The pictures shown on its surfaces. Nil is none.
    public var screens: [ModelScreen]?
    /// The real materials it wears: the whole model's first, then each
    /// surface's own over it. Nil is the file's own look.
    public var worn: [ModelWorn]?
    /// What a solid made from numbers was made from (`SolidPrimitive`), so
    /// it can be read back and made again; nil for a file a person brought.
    public var primitive: SolidPrimitive?
    /// A solid drawn and push-pulled (`ModeledSolid`): its exact body by ref,
    /// so it can be opened and edited again; nil for anything else.
    public var modeled: ModeledSolid?
    /// It stands on the lit set's floor wherever its frame lays it, still or
    /// keyed to move (set_model floor), as `SolidPrimitive.standsOnFloor`
    /// says for a solid made from numbers. Nil stands it where it is laid.
    public var standsOnFloor: Bool?
    /// Where the photograph of it is taken from while the document has a sun
    /// and sky (`SceneLight.daylight`), in the model's own metres. Nil is
    /// the view it opens at.
    public var placeCamera: ModelerCamera?
    /// Its box on the canvas before the sun and sky opened its picture to
    /// the whole canvas, to go back to.
    public var frameBeforeDaylight: CGRect?
    /// The angle Done left it at, the one it was being looked at from
    /// (`ModelerSeenAngle`); nil for one never turned so.
    public var leftAt: ModelerSeenAngle?
    /// The eye it was seen from then, which it is still drawn from; nil for
    /// one seen from the document's camera.
    public var seenThrough: ModelLens?

    /// The frame for a layer shown as `shown` once its model, edited, stands
    /// in `box`. A place is a
    /// picture taken from a camera, so building more of it never moves its
    /// frame, only the box it goes back to without a sky.
    public mutating func settled(in box: CGRect, shown: CGRect, isPlace: Bool) -> CGRect {
        guard isPlace else { return box }
        if frameBeforeDaylight != nil { frameBeforeDaylight = box }
        return shown
    }

    public init(asset: ModelRef, materials: [String] = [], screens: [ModelScreen]? = nil,
                worn: [ModelWorn]? = nil, primitive: SolidPrimitive? = nil) {
        self.asset = asset
        self.materials = materials
        self.screens = screens
        self.worn = worn
        self.primitive = primitive
    }

    /// The material `surface` wears: its own, else the whole model's. With
    /// nil, the whole model's alone.
    public func material(for surface: String?) -> NaturalMaterial? {
        if let surface, let own = worn?.first(where: { $0.surface == surface }) { return own.material }
        return worn?.first { $0.surface == nil }?.material
    }

    /// The material `surface` wears by its own choice, not the whole model's.
    public func ownMaterial(for surface: String) -> NaturalMaterial? {
        worn?.first { $0.surface == surface }?.material
    }

    /// Dresses `surface` in `material`, or the whole model with a nil
    /// surface (which also clears every surface's own, so the whole model
    /// is one material). Nil takes it off: a surface then wears the whole
    /// model's again; the whole model's goes back to the file's look. A
    /// surface the model does not have is left alone.
    public mutating func wear(_ material: NaturalMaterial?, on surface: String?) {
        var list = worn ?? []
        if let surface {
            guard materials.contains(surface) else { return }
            // A new material keeps the pattern and placement laid on the
            // old one: boards stay boards from raw wood to varnished.
            let was = list.first { $0.surface == surface }
            list.removeAll { $0.surface == surface }
            if let material {
                list.append(ModelWorn(surface: surface, material: material, pattern: was?.pattern,
                                      placement: was?.placement, finish: carried(was, to: material)))
            }
        } else {
            let was = list.first { $0.surface == nil }
            list = material.map { [ModelWorn(surface: nil, material: $0, pattern: was?.pattern,
                                             placement: was?.placement, finish: carried(was, to: $0))] } ?? []
        }
        // The whole model's first, then the surfaces' in the file's order.
        // Places looked up once: a part of hundreds of faces is dressed face
        // by face.
        let place = Dictionary(materials.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: min)
        list.sort { a, b in
            guard let sa = a.surface else { return b.surface != nil }
            guard let sb = b.surface else { return false }
            return (place[sa] ?? 0) < (place[sb] ?? 0)
        }
        worn = list.isEmpty ? nil : list
    }

    /// The same, and where a new finish would be hidden under a tile or a
    /// stone laid on it (`MaterialPattern.hidesFinish`) that comes off, so the
    /// finish asked for is the one seen.
    public mutating func wear(_ material: NaturalMaterial?, on surface: String?, showing: Bool) {
        if showing, let was = worn?.first(where: { $0.surface == surface }), was.material != material,
           was.pattern?.hidesFinish == true {
            setPattern(nil, on: surface)
        }
        wear(material, on: surface)
    }

    /// The look a new material takes from the one it replaces: all of it on
    /// the same material, on another only the surface's colour. Carbon, window
    /// glass and a lamp come in their own colour instead, whatever the body
    /// they are on is painted: a red car's windows are smoked, not red.
    private func carried(_ was: ModelWorn?, to material: NaturalMaterial) -> MaterialTuning? {
        if let was, was.material == material { return was.finish }
        if material.comesInItsOwnColor, primitive == nil {
            return MaterialTuning(colorHex: material.defaultColorHex)
        }
        guard let hex = was?.finish?.colorHex, material.takesColor else { return nil }
        // A colour the last material only came in is not one a person chose.
        if let was, was.material.comesInItsOwnColor, hex == was.material.defaultColorHex { return nil }
        return MaterialTuning(colorHex: hex)
    }

    /// The layer shown on `material`, if one is.
    public func screen(for material: String) -> UUID? {
        screens?.first { $0.material == material }?.source
    }

    /// Shows `source` on `material` (a surface or a solid's face, `area`
    /// saying where on a face), or takes it off with nil. A surface the
    /// model does not have is left alone; one surface shows one picture,
    /// and one layer goes on one face of a solid.
    public mutating func setScreen(material: String, source: UUID?, area: CGRect? = nil) {
        guard showSurfaces.contains(material) else { return }
        var list = screens ?? []
        list.removeAll { $0.material == material }
        if let source {
            if face(named: material) != nil {
                list.removeAll { $0.source == source && face(named: $0.material) != nil }
            }
            list.append(ModelScreen(material: material, source: source, area: area))
        }
        screens = list.isEmpty ? nil : list
    }
}

/// Which files a person can bring in as a model.
public enum ModelFileKind {
    /// What macOS reads itself: USD (Apple's and Pixar's, what Reality
    /// Composer and most stores hand out as USDZ), OBJ, PLY, STL and Alembic.
    public static let opened: Set<String> = ["usdz", "usd", "usda", "usdc", "obj", "ply", "stl", "abc"]
    /// What people also bring and the Mac does not read: they are turned into
    /// USDZ first (Reality Converter does it in one drop).
    public static let converted: Set<String> = ["glb", "gltf", "fbx"]

    public static func opens(_ fileExtension: String) -> Bool {
        opened.contains(fileExtension.lowercased())
    }

    public static func opens(url: URL) -> Bool { opens(url.pathExtension) }

    public static func needsConversion(_ fileExtension: String) -> Bool {
        converted.contains(fileExtension.lowercased())
    }
}

/// How a model is turned inside its own picture.
public struct ModelPose: Hashable, Sendable {
    /// Degrees, as `LayerTurn3D` states them: positive X tips the top away,
    /// positive Y swings the right side away.
    public var rotationX: Double
    public var rotationY: Double

    public init(rotationX: Double = 0, rotationY: Double = 0) {
        self.rotationX = rotationX
        self.rotationY = rotationY
    }
}

extension Layer {

    /// A model layer: `poster` is the picture of it at rest, which is what
    /// anything that reads pixels sees.
    public static func model(_ model: ModelContent, poster: ImageRef, name: String, frame: CGRect) -> Layer {
        var layer = Layer(name: name, content: .image(poster), frame: frame)
        layer.model = model
        return layer
    }

    /// Whether this layer is a 3D model.
    public var isModel: Bool { model != nil }

    /// How the model is turned inside its picture: the layer's own turn.
    public var modelPose: ModelPose {
        ModelPose(rotationX: turn3D?.rotationX ?? 0, rotationY: turn3D?.rotationY ?? 0)
    }

    /// The layer's flat turn in degrees, clockwise.
    public var flatTurnDegrees: Double { Double(transform.rotation) * 180 / .pi }

    /// How a lit room's floor holds this layer (`LitFloorHold`): told to
    /// stand on it, or modelled here and carried about by no keys but a turn,
    /// in which case it rests on a floor just under it.
    public var floorHold: LitFloorHold {
        guard let model else { return .asLaid }
        if model.standsOnFloor == true || model.primitive?.standsOnFloor == true { return .stands }
        guard model.modeled != nil else { return .asLaid }
        let carried = (motions ?? []).contains { motion in
            guard motion.isOn, [.position, .scale, .rotation, .depth].contains(motion.property) else { return false }
            let values = motion.keys.map(\.value)
            return values.contains { $0 != values.first }
        }
        return carried ? .asLaid : .rests
    }

    /// Every way this layer's keys turn it in space, read evenly from its
    /// first turn key to its last and at each key; empty when none turn it.
    public var turnsItPassesThrough: [ModelPose] {
        let turns = (motions ?? []).filter {
            $0.isOn && ($0.property == .rotationX || $0.property == .rotationY)
        }
        let moments = turns.flatMap { $0.keys.map(\.atMS) }
        guard let first = moments.min(), let last = moments.max(), last > first,
              turns.contains(where: { motion in motion.keys.contains { $0.value != motion.keys.first?.value } })
        else { return [] }
        let steps = 24
        let times = Set(moments + (0...steps).map { first + (last - first) * $0 / steps }).sorted()
        let cycle = last + 1
        func angle(_ property: MotionProperty, _ ms: Int, _ still: Double) -> Double {
            guard let motion = turns.first(where: { $0.property == property }),
                  case let .number(value) = motion.value(atMS: ms, cycleMS: cycle) else { return still }
            return value
        }
        // An axis no key turns is held as it stands now.
        return times.map { ms in
            ModelPose(rotationX: angle(.rotationX, ms, turn3D?.rotationX ?? 0),
                      rotationY: angle(.rotationY, ms, turn3D?.rotationY ?? 0))
        }
    }

    /// The room round a model's box its picture is drawn with, in the layer's
    /// own units: half its longer side each way, so a model swung round is not
    /// cut off at the edge of the box it stood in.
    ///
    /// The renderer works out exactly what a model needs from where its camera
    /// stands (`PosedSolid.room`). This is what holds without one: a model
    /// deeper than it is wide swings out by half its own diagonal.
    public var modelRoom: CGFloat {
        let half = max(frame.width, frame.height) / 2
        guard let outline = model?.outline, outline.extent.x > 0 || outline.extent.y > 0 else { return half }
        let e = outline.extent, widest = max(e.x, e.y, e.z)
        let fit = min(Double(frame.width) / max(e.x, widest * 1e-6), Double(frame.height) / max(e.y, widest * 1e-6))
        let reach = CGFloat(e.length * fit / 2) - min(frame.width, frame.height) / 2
        return reach.isFinite ? max(half, reach) : half
    }
}

extension SceneLight {

    /// A step toward where the light stands, in the document's space (x right,
    /// y down, z toward the viewer), one long: what a model is lit along.
    public var towardLight: Point3D {
        let around = angle * .pi / 180
        let up = min(max(altitude, 0), 90) * .pi / 180
        return Point3D(x: cos(up) * cos(around), y: -cos(up) * sin(around), z: sin(up))
    }
}

/// Where a model is seen from: the document's one camera, brought to the
/// plane the model's box lies in.
///
/// The model's picture is drawn as if its box lay on the canvas, from an eye
/// standing as far in front of it as the camera really is from the box at its
/// depth. Carried to its depth by the camera as any card is, every point of
/// the model then lands exactly where the camera would put it
/// (`ModelLayerTests.viewMatchesTheCamera`): so the model needs no camera of
/// its own and no scene of its own.
public struct ModelView: Hashable, Sendable {
    /// The eye, across the canvas: the camera's centre, moved.
    public var eye: CGPoint
    /// How far the eye stands in front of the box's plane, in document points.
    /// Nil where there is no perspective: the model is drawn straight on.
    public var eyeDistance: Double?
    /// How much further off than the model's nearest point the eye is kept
    /// (`clear(of:)`).
    var standoff = ModelView.standoff

    public init(projection: Projection3D, depth: Double) {
        eye = CGPoint(x: Double(projection.centre.x) + projection.offset.x,
                      y: Double(projection.centre.y) + projection.offset.y)
        if projection.hasPerspective {
            let away = projection.eyeDistance - projection.offset.z - depth
            eyeDistance = away >= Projection3D.nearest ? away : Projection3D.nearest
        } else {
            eyeDistance = nil
        }
    }

    /// Where a point of the model (z toward the viewer, from the box's plane)
    /// lands on that plane, seen from the eye. Nil at or behind the eye.
    public func projectOntoPlane(_ p: Point3D) -> CGPoint? {
        guard let distance = eyeDistance else { return CGPoint(x: p.x, y: p.y) }
        let away = distance - p.z
        guard away > 1e-9 else { return nil }
        let factor = distance / away
        return CGPoint(x: Double(eye.x) + (p.x - Double(eye.x)) * factor,
                       y: Double(eye.y) + (p.y - Double(eye.y)) * factor)
    }

    /// The view volume that draws exactly `region` of the box's plane, at a
    /// near plane `near` in front of the eye, with y UP the way a 3D renderer
    /// counts it. Nil with no perspective.
    public func frustum(region: CGRect, near: Double) -> (left: Double, right: Double, bottom: Double, top: Double)? {
        guard let distance = eyeDistance, distance > 0 else { return nil }
        let k = near / distance
        return (left: (Double(region.minX) - Double(eye.x)) * k,
                right: (Double(region.maxX) - Double(eye.x)) * k,
                bottom: (Double(eye.y) - Double(region.maxY)) * k,
                top: (Double(eye.y) - Double(region.minY)) * k)
    }
}

extension PhotonzDocument {

    /// Every clip a model shows on a surface, at the top of the layers list,
    /// showing the frame `ms` lands on even where its own layer is hidden
    /// (hidden, it is not otherwise moved on, since nobody sees it). It stays
    /// hidden: it is drawn only on the screen. `source` is the document as
    /// stored, whose clips still hold their own stretch.
    mutating func playScreenSources(of source: PhotonzDocument, atTimeMS ms: Int,
                                    framesInHand: MovieFramesInHand?) {
        let shownOnScreens = source.screenSourceIDs
        guard !shownOnScreens.isEmpty else { return }
        for index in layers.indices where shownOnScreens.contains(layers[index].id) {
            let stored = source.layers[index]
            guard stored.movie != nil, !layers[index].isVisible, stored.isOnScreen(atTimeMS: ms) else { continue }
            var lit = stored
            lit.isVisible = true
            layers[index].content = lit.playing(atTimeMS: ms, framesInHand: framesInHand).content
        }
    }

    /// The ids of the clips a model shows on a surface, at the top of the list.
    var screenSourceIDs: Set<UUID> {
        var ids = Set<UUID>()
        for layer in layers {
            for screen in layer.model?.screens ?? [] { ids.insert(screen.source) }
        }
        return ids
    }

    /// The frames hidden clips shown on a model's screen need at `ms`: a
    /// hidden clip asks for none of its own, since nobody sees it.
    func screenSourceFrameRequests(atTimeMS ms: Int) -> [MovieFrameRequest] {
        let ids = screenSourceIDs
        guard !ids.isEmpty else { return [] }
        return layers.filter { ids.contains($0.id) && !$0.isVisible && $0.movie != nil && $0.isOnScreen(atTimeMS: ms) }
            .flatMap { layer -> [MovieFrameRequest] in
                var lit = layer
                lit.isVisible = true
                return lit.movieFrameRequests(atTimeMS: ms)
            }
    }
}
