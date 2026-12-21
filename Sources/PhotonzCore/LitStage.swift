import CoreGraphics
import Foundation

// MARK: - A document stood up in a lit room
//
// How a document's pieces become a scene a real light can shine on
// (`SceneLight.real`, rendered by `LightTransport`). The set (whatever fills
// the frame at the bottom of the stack) is the back wall, seen whole by a
// camera square on to it. Every other piece is a card cut to its own picture,
// standing off the wall by its lift and shrunk toward the eye by exactly as
// much as standing forward grows it, so it lands on screen on the very frame
// it was laid out in. The scene light is placed in the room where its Angle
// and Altitude say, and the air between the wall and the eye carries its
// haze and dust.
//
// Pure: the pictures themselves are named, never held, and the renderer
// supplies them.

/// One piece of a document as the stage stands it up: the picture's name in
/// the render's set of pictures, where on the canvas that picture covers
/// (points, top-left origin), and how far in front of the set it stands
/// (points; the piece's own depth).
public struct LitStagePiece: Hashable, Sendable {
    public var name: String
    public var frame: CGRect
    public var lift: Double
    /// Set for a piece that is a solid of its own (a 3D model, an extruded
    /// layer): it stands in the room as its mesh rather than as a card.
    public var solid: LitStageSolid?
    /// For a card that shines with its own light in places (a device's
    /// screen): the name of a picture laid over the same frame whose
    /// coverage marks where. There the card glows with its own colours, as a
    /// display does, and a light only gleams on it as on glass, instead of
    /// lighting it as paint.
    public var shines: String?
    /// Where the piece's own bottom edge is on the canvas (points, y down),
    /// for a card whose picture's frame reaches further than what it draws:
    /// what a floor stands it on. Nil is the frame's bottom.
    public var foot: CGFloat?
    /// Where the piece's own top edge is on the canvas (points, y down), for
    /// the same card: how tall what it draws is, which is how far it reaches
    /// down for something to rest on. Nil is the frame's top. Until
    /// 2026-12-10 a card reached by its picture, the whole canvas, so words
    /// lying on the wall were pulled forward onto any solid under them.
    public var top: CGFloat?
    /// Set for a piece its own keys carry about (`Layer.keysCarryItAbout`):
    /// it stands exactly where they put it and nothing rests on it
    /// (`LitRest`), so it never jumps onto or off another piece it passes.
    public var moves: Bool
    /// For a member of a group that stands apart under the light
    /// (`Layer.standsApartInLight`): the moves of the groups round it,
    /// innermost first. It is stood where it stands with its groups still,
    /// then carried by them as one rigid thing (`LitStage.carry`), and it
    /// never rests on anything nor holds anything up (`LitRest`), which
    /// would pull it out of its group's shape. Empty for a lone piece.
    public var carried: [LitStageCarry]
    /// The light a solid piece gives off from within (`LitGlow`).
    public var glow: LitGlow?
    /// How a floor holds it (`LitFloorHold`).
    public var hold: LitFloorHold
    /// Whether it carries words meant to be read (`Layer.readsAsWords`):
    /// where the focus lands on its depth, it lands on it
    /// (`LitStage.focusDepth`).
    public var reads: Bool

    public init(name: String, frame: CGRect, lift: Double, solid: LitStageSolid? = nil, shines: String? = nil,
                foot: CGFloat? = nil, top: CGFloat? = nil, moves: Bool = false, carried: [LitStageCarry] = [],
                glow: LitGlow? = nil, hold: LitFloorHold = .asLaid, reads: Bool = false) {
        self.name = name
        self.frame = frame
        self.lift = lift
        self.solid = solid
        self.shines = shines
        self.foot = foot
        self.top = top
        self.moves = moves
        self.carried = carried
        self.glow = glow
        self.hold = hold
        self.reads = reads
    }
}

/// How a lit room's floor holds a piece.
public enum LitFloorHold: Hashable, Sendable {
    /// Where it was laid; a solid made from numbers still comes to rest on a
    /// floor just under it (`LitRest`).
    case asLaid
    /// It comes to rest on a floor just under it, as a solid made from
    /// numbers does, and stays there while its keys only turn it.
    case rests
    /// It stands on the floor from wherever it was laid, whatever its keys do.
    case stands
}

/// A piece that is a real solid: its mesh by name in the render's set of
/// meshes, how big that mesh is in its own units (width, height, depth), and
/// how the layer turns it (degrees, as `LayerTurn3D` says: positive tip takes
/// the top away, positive swing the right side).
public struct LitStageSolid: Hashable, Sendable {
    public var mesh: String
    public var extent: Vec3
    public var tip: Double
    public var swing: Double
    /// Its layer's flat turn, in degrees clockwise on the screen, after the
    /// other two: what the turn knob and Rotation set.
    public var roll: Double
    /// The points of it whose outline on screen is stood over the piece's
    /// frame, in the mesh's own units about its middle (a device's screen
    /// corners, so its screen lands on the pixels it covers unlit); nil
    /// stands its box's corners over it.
    public var outlinePoints: [Vec3]?
    /// What a solid made from numbers was made from: such a solid rests on
    /// what is under it (`LitStage.rest`). Nil for a model file or a block.
    public var primitive: SolidPrimitive?
    /// Every way its keys turn it (`Layer.turnsItPassesThrough`), empty for
    /// one they do not. On a floor it is stood once for all of them, one size
    /// in one place, and only turns there, as a car on a turntable does:
    /// fitted to its frame anew at each angle it grew, shrank and bobbed as
    /// it turned, and the floor under it rose and fell (the sports car reel,
    /// 2026-12-17: its size ran from 0.32 to 0.38 and back).
    public var turns: [ModelPose]
    /// Set for words, a shape or a picture pushed back into a block: it is
    /// stood as it was laid out (`LitStage.standLaid`), not fitted to its
    /// frame as an object is.
    public var laid: LaidSolid?

    public init(mesh: String, extent: Vec3, tip: Double = 0, swing: Double = 0, roll: Double = 0,
                outlinePoints: [Vec3]? = nil,
                primitive: SolidPrimitive? = nil, turns: [ModelPose] = [], laid: LaidSolid? = nil) {
        self.mesh = mesh
        self.extent = extent
        self.tip = tip
        self.swing = swing
        self.roll = roll
        self.outlinePoints = outlinePoints
        self.primitive = primitive
        self.turns = turns
        self.laid = laid
    }
}

public enum LitStage {
    /// How tall the wall the canvas is drawn on stands, in metres: a room's
    /// height, so a light a couple of metres off behaves like one in a room.
    public static let wallHeight = 3.0
    /// The camera's vertical field of view, in degrees.
    public static let fieldOfView = 34.0
    /// How far a piece of no depth of its own stands off the wall, as a
    /// share of the wall's height: far enough that its shadow is thrown
    /// clear of it and the beam behind it shows a gap.
    public static let standardLift = 0.07
    /// The nearest a piece stands to the wall, in metres, whatever its depth.
    public static let nearestLift = 0.02
    /// How much light the air catches per metre at full Haze. Light crosses
    /// the room twice (to the wall and back to the eye, nine metres or so),
    /// so this is thin: full haze still lets a third of the wall through.
    public static let hazeDensity = 0.13
    /// A card's thickness, in metres.
    public static let cardThickness = 0.004

    /// Metres per document point for a canvas.
    public static func metresPerPoint(_ canvas: CGSize) -> Double {
        wallHeight / Double(max(canvas.height, 1))
    }

    /// How far the camera stands from the wall so the wall fills the frame.
    public static func eyeDistance() -> Double {
        wallHeight / 2 / tan(fieldOfView * .pi / 360)
    }

    /// The stage's angle of view seen through `view`: the document camera's
    /// own where it wears a lens (`CameraLens`, its focal length), the
    /// stage's standard one otherwise, which every lit scene drawn before
    /// lenses was seen through.
    public static func angleOfView(for view: SceneCamera?) -> Double {
        guard let view, view.lens != nil, view.perspective.isFinite else { return fieldOfView }
        return min(max(view.perspective, 1), SceneCamera.widestPerspective)
    }

    /// How far the camera stands from the wall so the wall fills the frame
    /// at `view`'s angle of view.
    public static func eyeDistance(for view: SceneCamera?) -> Double {
        wallHeight / 2 / tan(angleOfView(for: view) * .pi / 360)
    }

    public static func camera() -> LitCamera {
        LitCamera(position: Vec3(0, 0, eyeDistance()), target: .zero, fieldOfView: fieldOfView)
    }

    /// The stage's camera seen as the document's camera `view` has it, so a
    /// lit scene moves on screen as an unlit one does: on the set's plane a
    /// pan, a push, a zoom and a roll land every point exactly where the
    /// unlit canvas puts it (`Projection3D`). A pan slides the camera and
    /// what it looks at across the wall; a push brings it nearer by the share
    /// of the way to the canvas the document's own perspective says; a zoom
    /// narrows its field of view; a tip or a swing goes round the point it
    /// looks at. The pieces stand where they stand in the room, so the ones
    /// lifted off the wall slide against it as the camera moves.
    public static func camera(seenAs view: SceneCamera?, canvas: CGSize) -> LitCamera {
        guard let view, !view.leavesTheCanvasAlone || view.lens != nil else { return camera() }
        let unit = metresPerPoint(canvas)
        func finite(_ v: Double, _ fallback: Double) -> Double { v.isFinite ? v : fallback }
        let target = Vec3(finite(view.x, 0) * unit, -finite(view.y, 0) * unit, 0)
        let eye = eyeDistance(for: view)
        // The document's eye, in its points: where the canvas fills its view.
        let perspective = min(max(view.perspective, 0), SceneCamera.widestPerspective) * .pi / 180
        let documentEye = perspective > 1e-6 ? Double(canvas.height) / 2 / tan(perspective / 2) : .infinity
        let pushed = documentEye.isFinite ? finite(view.depth, 0) / documentEye : 0
        let distance = eye * max(1 - pushed, 0.02)
        let tip = finite(view.tip, 0) * .pi / 180, swing = finite(view.swing, 0) * .pi / 180
        let back = Vec3(distance * cos(tip) * sin(swing), distance * sin(tip), distance * cos(tip) * cos(swing))
        let zoom = finite(view.zoom, 100) > 0 ? max(view.zoom, SceneCamera.narrowestZoom) / 100 : 1
        let fov = 2 * atan(tan(angleOfView(for: view) * .pi / 360) / zoom) * 180 / .pi
        let roll = finite(view.roll, 0)
        return LitCamera(position: target + back, target: target, fieldOfView: fov, roll: roll == 0 ? nil : roll)
    }

    /// How much bigger than its own frame the camera `view` shows a piece
    /// lifted `lift` document points off the wall: 1 with no camera, where a
    /// piece covers exactly its frame. A piece's picture is drawn this much
    /// finer, so a push in on it is a sharper picture rather than the flat
    /// one enlarged (`a-device-s-screen-stays-sharp-when-the-camera-pu`).
    /// Read at the middle of the frame: a tip or a swing makes one side of a
    /// piece a little nearer than the other.
    public static func magnification(ofPieceLift lift: Double, view: SceneCamera?, canvas: CGSize) -> Double {
        guard let view, !view.leavesTheCanvasAlone || view.lens != nil else { return 1 }
        let unit = metresPerPoint(canvas)
        let eye = eyeDistance(for: view)
        let metres = min(max(standardLift * wallHeight + (lift.isFinite ? lift : 0) * unit, nearestLift), eye * 0.8)
        let camera = self.camera(seenAs: view, canvas: canvas)
        let forward = camera.basis.forward
        // How far in front of the camera the piece's plane is, along its view.
        let toPiece = Vec3(camera.target.x, camera.target.y, metres) - camera.position
        let ahead = toPiece.x * forward.x + toPiece.y * forward.y + toPiece.z * forward.z
        guard ahead > 1e-6, ahead.isFinite else { return 1 }
        let zoom = tan(angleOfView(for: view) * .pi / 360) / tan(camera.fieldOfView * .pi / 360)
        let seen = (eye - metres) * zoom / ahead
        return seen.isFinite && seen > 0 ? seen : 1
    }

    /// How far in front of the wall a piece of no depth of its own stands in
    /// the room `light` lights, in document points: the standard lift, and a
    /// swept floor's curve. A piece at depth d in the document stands d plus
    /// this off the wall, which is where a camera aimed at it has to look.
    public static func standingPoints(light: SceneLight, canvas: CGSize) -> Double {
        let sweep = (light.bounded.floor?.bounded.sweep).flatMap { $0 } ?? 0
        return (standardLift * wallHeight + sweep * wallHeight) / metresPerPoint(canvas)
    }

    /// A height off the wall in the room, in metres, as a depth in the
    /// document's own points toward the viewer: the wall, and a piece of no
    /// depth of its own standing its standard way off it, are both at 0, as
    /// they are in the document; a piece lifted further reads its own depth.
    public static func documentDepth(ofSceneZ z: Double, canvas: CGSize) -> Double {
        guard z.isFinite else { return 0 }
        return max(z - standardLift * wallHeight, 0) / metresPerPoint(canvas)
    }

    /// The scene for a document: its canvas, its light (rendered as
    /// `light.real`, a spot where that is nil), the set's picture by name
    /// (nil for a bare wall), the pieces in front of it bottom first, and the
    /// moment drawn.
    /// `floorPieces` are every piece the set holds at any moment of the
    /// document, so a floor stays put while pieces come and go; nil is the
    /// pieces drawn now.
    public static func scene(canvas: CGSize, light: SceneLight, setPicture: String?,
                             setColorHex: String? = nil, pieces: [LitStagePiece],
                             seconds: Double, view: SceneCamera? = nil,
                             floorPieces: [LitStagePiece]? = nil) -> LitScene {
        let light = light.bounded
        let unit = metresPerPoint(canvas)
        let width = Double(max(canvas.width, 1)) * unit
        let height = wallHeight
        let eye = eyeDistance(for: view)

        // A bare wall over a swept floor is one sheet with it, as a paper
        // roll is: the same colour and gloss, so no seam shows where the
        // curve ends.
        var wall = LitMaterial(colorHex: setColorHex ?? bareWallHex, roughness: 0.82, clearcoat: 0.05)
        let isSheet = setColorHex == nil && setPicture == nil && (light.floor?.bounded.sweep ?? 0) > 0
        if isSheet, let floor = light.floor?.bounded {
            wall = floorMaterial(floor)
            // Paper, not plaster: the sweep carries no mottling either.
            if wall.surface == nil { wall.surface = LitSurface(coatRoughness: sheetPolish) }
        }
        // Words in one line stand on one foot.
        let everyPiece = floorPieces ?? []
        let pieces = linedUp(pieces, among: everyPiece)
        let floorPieces = floorPieces.map { linedUp($0, among: pieces) }
        var solids: [LitSolid] = []
        solids.append(.box(size: Vec3(width, height, 0.1), at: Vec3(0, 0, -0.05),
                           material: wall,
                           name: "Set", pictureName: setPicture))

        // On a swept floor every piece stands in front of its curve, as a
        // product on a cyc stands out on its flat.
        let standing = standardLift * height + ((light.floor?.bounded.sweep).flatMap { $0 } ?? 0) * wallHeight
        // How low the lowest piece reaches in the room: where a floor goes.
        var lowestFoot = Double.infinity
        // Pieces as stood, to rest on what is under them (`LitRest`).
        var resting: [LitRest.Resting] = []
        // Members of groups, carried by their groups once all are stood.
        var carried: [(index: Int, moves: [LitStageCarry])] = []
        for piece in pieces {
            let frame = piece.frame.standardized
            guard frame.width > 0, frame.height > 0 else { continue }
            if var solid = piece.solid {
                if light.floor == nil { solid.turns = [] }
                if let made = standSolid(solid, piece: piece, frame: frame, canvas: canvas, unit: unit,
                                       standing: standing, eye: eye) {
                    if piece.carried.isEmpty {
                        resting.append(LitRest.Resting(index: solids.count, piece: piece,
                                                       mover: LitRest.Mover(solid)))
                        // One its keys move stands the floor where it rests
                        // (`floorPieces`, `Layer.restingFrame`), never where
                        // the move has it now: a pane rising out of the floor
                        // lifted the floor with it.
                        if !(piece.moves && floorPieces != nil) {
                            lowestFoot = min(lowestFoot, foot(of: made, as: solid))
                        }
                    } else {
                        carried.append((solids.count, piece.carried))
                    }
                    solids.append(made)
                }
                continue
            }
            let (card, shrink) = standCard(piece, frame: frame, canvas: canvas, unit: unit, standing: standing, eye: eye)
            solids.append(card)
            if !piece.carried.isEmpty {
                carried.append((solids.count - 1, piece.carried))
                continue
            }
            // Where it stands: its own foot, above its frame's bottom when
            // its picture reaches past what it draws.
            let foot = piece.foot.map { Double(min(max($0, frame.minY), frame.maxY)) } ?? Double(frame.maxY)
            let top = piece.top.map { Double(min(max($0, frame.minY), CGFloat(foot))) } ?? Double(frame.minY)
            resting.append(LitRest.Resting(index: solids.count - 1, piece: piece,
                                           mover: .card(footInset: (Double(frame.maxY) - foot) * unit * shrink,
                                                        drawn: max(foot - top, 0) * unit * shrink)))
            if !(piece.moves && floorPieces != nil) {
                lowestFoot = min(lowestFoot, cardFoot(piece, canvas: canvas, unit: unit, standing: standing, eye: eye))
            }
        }
        // A group's members, carried by its move as one.
        carryGroups(carried, in: &solids, canvas: canvas, unit: unit, standing: standing, eye: eye)
        for entry in carried {
            lowestFoot = min(lowestFoot, foot(of: solids[entry.index],
                                              as: pieces.first { $0.name == solids[entry.index].name }?.solid))
        }
        // Every piece the set holds at any moment, a group's members carried
        // as they are.
        var floorStood: [LitSolid] = []
        var floorSolids: [LitStageSolid?] = []
        var floorCarried: [(index: Int, moves: [LitStageCarry])] = []
        for piece in floorPieces ?? [] {
            // A solid stands on its own real foot, which is higher on the
            // wall than the foot of a flat card covering the same frame: a
            // card's foot put the floor under every solid, not at it.
            if let solid = piece.solid, let made = standSolid(solid, piece: piece, frame: piece.frame.standardized,
                                                              canvas: canvas, unit: unit, standing: standing, eye: eye) {
                if piece.carried.isEmpty {
                    lowestFoot = min(lowestFoot, foot(of: made, as: solid))
                } else {
                    floorCarried.append((floorStood.count, piece.carried))
                    floorStood.append(made)
                    floorSolids.append(solid)
                }
                continue
            }
            if !piece.carried.isEmpty, piece.frame.width > 0, piece.frame.height > 0 {
                floorCarried.append((floorStood.count, piece.carried))
                floorStood.append(standCard(piece, frame: piece.frame.standardized, canvas: canvas, unit: unit,
                                            standing: standing, eye: eye).card)
                floorSolids.append(nil)
                continue
            }
            lowestFoot = min(lowestFoot, cardFoot(piece, canvas: canvas, unit: unit, standing: standing, eye: eye))
        }
        carryGroups(floorCarried, in: &floorStood, canvas: canvas, unit: unit, standing: standing, eye: eye)
        for entry in floorCarried { lowestFoot = min(lowestFoot, foot(of: floorStood[entry.index],
                                                                                as: floorSolids[entry.index])) }

        var floorTop: Double?
        if let floor = light.floor {
            var made = self.floor(floor, top: lowestFoot, width: width, height: height, eye: eye)
            if isSheet { made.material = wall }
            floorTop = Self.floorTop(made)
            solids.append(made)
        }
        rest(resting, in: &solids, floorTop: floorTop, unit: unit)

        let room = LitBounds(min: Vec3(-width * 0.75, -height * 0.75, -0.02),
                             max: Vec3(width * 0.75, height * 0.75, eye * 0.92))
        var lights = [self.light(light, width: width, height: height)]
        if let rim = light.rim { lights.append(self.rim(rim, softness: light.softness, height: height)) }
        var scene = LitScene(camera: camera(seenAs: view, canvas: canvas), lights: lights,
                        solids: solids,
                        air: LitAir(density: light.haze * LitStage.hazeDensity, forwardScatter: 0.45, colorHex: "#FFFFFF",
                                    dust: light.dust, wisps: 0.35, room: room),
                        lens: LitLens(bloom: 0.3, flare: 0.4, exposure: 0),
                        backgroundHex: "#000000", backgroundIntensity: 0,
                        ambient: 0.015 + 0.1 * (1 - light.strength),
                        seconds: seconds, environment: light.environment)
        // Past its built edges the set carries on, for the eye alone.
        scene.backdrop = backdrop(wall: solids[0], floor: solids.first { $0.name == floorName }, width: width,
                                  height: height, eye: eye)
        return scene
    }

    /// A flat piece stood up as a card cut to its picture, standing off the
    /// wall by its lift and shrunk toward the eye by exactly as much as
    /// standing forward grows it, so it covers on screen exactly the frame
    /// it was laid out in; and how much it was shrunk.
    static func standCard(_ piece: LitStagePiece, frame: CGRect, canvas: CGSize, unit: Double, standing: Double,
                          eye: Double) -> (card: LitSolid, shrink: Double) {
        let lift = min(max(standing + (piece.lift.isFinite ? piece.lift : 0) * unit, nearestLift),
                       eye * 0.8)
        let shrink = (eye - lift) / eye
        let centre = Vec3((Double(frame.midX) - Double(canvas.width) / 2) * unit * shrink,
                          (Double(canvas.height) / 2 - Double(frame.midY)) * unit * shrink,
                          lift)
        let card = LitSolid(name: piece.name,
                            shape: .cutout(width: Double(frame.width) * unit * shrink,
                                           height: Double(frame.height) * unit * shrink),
                            position: centre,
                            material: LitMaterial(colorHex: "#FFFFFF", roughness: 0.5, clearcoat: 0.2),
                            pictureName: piece.name, shinePictureName: piece.shines)
        return (card, shrink)
    }

    /// A solid piece stood up as its mesh: turned as its layer is, held off
    /// the wall by its lift plus however far its turned shape reaches back
    /// (so no corner of it goes into the wall), and sized and placed so that
    /// its whole outline on screen fits the frame it was laid out in, middle
    /// on middle, as big as fits: what stands forward of the wall is bigger
    /// to the eye, so a turned solid is not let grow past its frame.
    static func standSolid(_ solid: LitStageSolid, piece: LitStagePiece, frame: CGRect, canvas: CGSize,
                           unit: Double, standing: Double, eye: Double) -> LitSolid? {
        if solid.laid != nil {
            return standLaid(solid, piece: piece, frame: frame, canvas: canvas, unit: unit, standing: standing, eye: eye)
        }
        let e = solid.extent
        guard e.x > 0 || e.y > 0, e.x.isFinite, e.y.isFinite, e.z.isFinite else { return nil }
        let across = Double(frame.width) * unit, down = Double(frame.height) * unit
        let fit = min(e.x > 0 ? across / e.x : .infinity, e.y > 0 ? down / e.y : .infinity)
        guard fit.isFinite, fit > 0 else { return nil }
        let size = Vec3(e.x * fit, e.y * fit, max(e.z, 0) * fit)
        let tip = solid.tip.isFinite ? solid.tip : 0, swing = solid.swing.isFinite ? solid.swing : 0
        // Clockwise on the screen is the other way about an axis pointing at
        // the eye.
        let roll = solid.roll.isFinite ? -solid.roll : 0
        var placed = LitSolid(name: piece.name, shape: .mesh(solid.mesh, size: size), position: .zero,
                              rotation: Vec3(-tip, swing, roll),
                              material: LitMaterial(colorHex: "#FFFFFF", roughness: 0.5))
        placed.glow = piece.glow
        let lifted = max(standing + (piece.lift.isFinite ? piece.lift : 0) * unit, nearestLift)
        let cam = camera()
        let target = CGPoint(x: frame.midX, y: frame.midY)
        // Turned by its keys, it is stood once for every way they turn it.
        let passes = (solid.outlinePoints ?? []).isEmpty ? solid.turns : []
        let placing = Placing(solid: solid, frame: frame, canvas: canvas, lifted: lifted, eye: eye)
        if passes.count > 1, let kept = placings.value(for: placing) {
            placed.position = kept.position
            placed.shape = .mesh(solid.mesh, size: kept.size)
            return placed
        }
        let poses: [LitSolid] = passes.count > 1 ? passes.map {
            var turned = placed
            turned.rotation = Vec3(-($0.rotationX.isFinite ? $0.rotationX : 0), $0.rotationY.isFinite ? $0.rotationY : 0, roll)
            return turned
        } : [placed]
        // Where it would land if it stood flat on the wall, as a start.
        var aim = Vec3((Double(frame.midX) - Double(canvas.width) / 2) * unit,
                       (Double(canvas.height) / 2 - Double(frame.midY)) * unit, 0)
        let base = size
        let outline = (solid.outlinePoints ?? []).filter { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }
        // Stood at `scale` times its flat size, aimed at `aim`: placed, with
        // its outline on screen (the box's corners, projected), or nil where
        // a corner passes the eye.
        func stand(_ scale: Double, _ aim: Vec3) -> (LitSolid, CGPoint, CGPoint)? {
            let size = base * scale
            // How far its turned box reaches toward the wall from its middle.
            let back = poses.map { pose in
                let r2 = pose.rotationRows.2
                return abs(r2.x) * size.x / 2 + abs(r2.y) * size.y / 2 + abs(r2.z) * size.z / 2
            }.max() ?? 0
            let lift = min(lifted + back, eye * 0.8)
            let shrink = (eye - lift) / eye
            var placed = placed
            placed.position = Vec3(aim.x * shrink, aim.y * shrink, lift)
            placed.shape = .mesh(solid.mesh, size: size)
            var lo = CGPoint(x: CGFloat.infinity, y: .infinity), hi = CGPoint(x: -CGFloat.infinity, y: -.infinity)
            // Its box's corners, past the eye or not: a solid whose near
            // corner passes the eye is too big whatever its outline reads.
            for pose in poses {
                var turned = placed
                turned.rotation = pose.rotation
                for sx in [-1.0, 1] { for sy in [-1.0, 1] { for sz in [-1.0, 1] {
                    guard let p = cam.project(turned.toWorld(Vec3(size.x / 2 * sx, size.y / 2 * sy, size.z / 2 * sz)),
                                              in: canvas) else { return nil }
                    guard outline.isEmpty else { continue }
                    lo = CGPoint(x: min(lo.x, p.x), y: min(lo.y, p.y))
                    hi = CGPoint(x: max(hi.x, p.x), y: max(hi.y, p.y))
                } } }
            }
            for point in outline {
                guard let p = cam.project(placed.toWorld(point * (fit * scale)), in: canvas) else { return nil }
                lo = CGPoint(x: min(lo.x, p.x), y: min(lo.y, p.y))
                hi = CGPoint(x: max(hi.x, p.x), y: max(hi.y, p.y))
            }
            return hi.x > lo.x && hi.y > lo.y ? (placed, lo, hi) : nil
        }
        // As big as fits: what stands forward of the wall is bigger to the
        // eye, and the more so the bigger it is (its middle comes forward
        // with its depth), so the size is found by halving the range it lies
        // in rather than stepped toward, which overshot a laptop lifted near
        // the eye until its near corners passed it. Then aimed again at its
        // miss, a few times over.
        var scale = 1.0
        for _ in 0..<12 {
            var small = 0.0, big = 4.0
            for _ in 0..<40 {
                let mid = (small + big) / 2
                if let (_, lo, hi) = stand(mid, aim), hi.x - lo.x <= frame.width, hi.y - lo.y <= frame.height {
                    small = mid
                } else {
                    big = mid
                }
            }
            scale = small
            guard scale > 0, let (_, lo, hi) = stand(scale, aim) else { break }
            let off = CGPoint(x: (lo.x + hi.x) / 2 - target.x, y: (lo.y + hi.y) / 2 - target.y)
            if abs(off.x) < 0.05, abs(off.y) < 0.05 { break }
            // Moved back by its miss, in the wall's points.
            aim = aim - Vec3(Double(off.x) * unit, -Double(off.y) * unit, 0)
        }
        guard scale > 0, let (stood, _, _) = stand(scale, aim) else { return nil }
        if passes.count > 1, case let .mesh(_, size) = stood.shape {
            placings.keep(Placed(position: stood.position, size: size), for: placing)
        }
        return stood
    }

    /// What decides where a turning solid is stood: all but the way it is
    /// turned now.
    struct Placing: Hashable {
        var extent: Vec3
        var turns: [ModelPose]
        var roll: Double
        var frame: CGRect
        var canvas: CGSize
        var lifted: Double
        var eye: Double

        init(solid: LitStageSolid, frame: CGRect, canvas: CGSize, lifted: Double, eye: Double) {
            extent = solid.extent
            turns = solid.turns
            roll = solid.roll
            self.frame = frame
            self.canvas = canvas
            self.lifted = lifted
            self.eye = eye
        }
    }

    struct Placed: Sendable {
        var position: Vec3
        var size: Vec3
    }

    /// Where turning solids were stood, kept: it is the same on every frame
    /// of the turn, and finding it tries every way they turn.
    final class Placings: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [Placing: Placed] = [:]
        private var order: [Placing] = []

        func value(for key: Placing) -> Placed? { lock.withLock { kept[key] } }

        func keep(_ placed: Placed, for key: Placing) {
            lock.withLock {
                if kept.updateValue(placed, forKey: key) == nil { order.append(key) }
                while order.count > 64 { kept[order.removeFirst()] = nil }
            }
        }
    }

    static let placings = Placings()

    /// Which way the light is from the middle of the set: Angle round the
    /// picture (counter-clockwise from the right), Altitude up off it toward
    /// the eye.
    public static func direction(of light: SceneLight) -> Vec3 {
        direction(angle: light.angle, altitude: light.altitude)
    }

    public static func direction(angle: Double, altitude: Double) -> Vec3 {
        let a = angle * .pi / 180, e = altitude * .pi / 180
        return Vec3(cos(a) * cos(e), sin(a) * cos(e), sin(e))
    }

    /// How low a card stood up for `piece` reaches in the room, in metres:
    /// its own foot, or its frame's bottom.
    static func cardFoot(_ piece: LitStagePiece, canvas: CGSize, unit: Double, standing: Double,
                         eye: Double) -> Double {
        let frame = piece.frame.standardized
        guard frame.width > 0, frame.height > 0 else { return .infinity }
        let lift = min(max(standing + (piece.lift.isFinite ? piece.lift : 0) * unit, nearestLift), eye * 0.8)
        let shrink = (eye - lift) / eye
        let foot = piece.foot.map { Double(min(max($0, frame.minY), frame.maxY)) } ?? Double(frame.maxY)
        return foot.isFinite ? (Double(canvas.height) / 2 - foot) * unit * shrink : .infinity
    }

    /// A wall with no set layer in front of it: warm and near black.
    static let bareWallHex = "#2A2724"

    /// How rough a swept sheet's gloss is: satin, so what stands on it is
    /// mirrored crisply where it touches and the lights far off melt into a
    /// glow. As smooth as a plain floor's, every soft box stood behind the
    /// piece as a hard white shape.
    static let sheetPolish = 0.15

    /// What a floor is made of: glossy is smooth and coated, matte rough,
    /// unless it wears a real material.
    static func floorMaterial(_ floor: SceneFloor) -> LitMaterial {
        if let natural = floor.material { return natural.material(tintHex: floor.colorHex) }
        return LitMaterial(colorHex: floor.colorHex, roughness: 0.9 - (0.9 - LitMaterial.smoothest) * floor.gloss,
                           clearcoat: floor.gloss)
    }

    /// The floor solid's name in a lit scene.
    public static let floorName = "Floor"
    /// How far up the wall a floor with nothing on it stands, as a share of
    /// the wall's height below the middle.
    static let bareFloorDrop = 0.3
    /// How far under eye level the highest floor is, as a share of the wall's
    /// height: any nearer and it is seen edge on.
    static let edgeOnFloorDrop = 0.02

    /// The floor: a slab from inside the wall out past the eye, wider than
    /// the set, its top at the foot of the lowest piece so every piece rests
    /// on it or stands above it. Glossy is smooth and coated, matte rough.
    static func floor(_ floor: SceneFloor, top lowestFoot: Double, width: Double, height: Double,
                      eye: Double) -> LitSolid {
        let floor = floor.bounded
        var top = lowestFoot
        if !top.isFinite { top = -height * bareFloorDrop }
        // A floor over eye level is seen from below and hides all that stands
        // on it, so a set hung high keeps its floor below the eye, easing down
        // to where a bare one stands the higher it hangs.
        let edgeOn = -height * edgeOnFloorDrop
        if top > edgeOn { top = max(2 * edgeOn - top, -height * bareFloorDrop) }
        top = max(top, -height / 2)
        let thickness = 0.05
        let back = -0.1, front = eye * 1.2
        let material = floorMaterial(floor)
        // A sweep: the floor curving up into the wall by its radius, its
        // back at the wall's face, as a mesh built to the room's size
        // (`sweepMesh(for:)`): nothing of a corner for the eye to find.
        if let sweep = floor.sweep {
            let radius = min(sweep * wallHeight, height / 2 - top)
            let depth = front
            let size = Vec3(width * 2, radius + sweepThickness, depth + sweepThickness)
            // The mesh's middle: its floor's top at `top`, its curve's back at z 0.
            // The lip above the curve stands a hair in front of the wall: in
            // the wall's own plane the two fought, and part of it drew black.
            let middle = Vec3(0, top - sweepThickness + size.y / 2, sweepClearance - sweepThickness + size.z / 2)
            return LitSolid(name: floorName, shape: .mesh(sweepMeshName, size: size), position: middle,
                            material: material)
        }
        return .box(size: Vec3(width * 2, thickness, front - back),
                    at: Vec3(0, top - thickness / 2, (front + back) / 2), material: material, name: floorName)
    }

    /// The mesh name a swept floor stands as: the renderer builds it to the
    /// size the scene asks for (`sweepMesh(for:)`).
    public static let sweepMeshName = "floor.sweep"
    /// How thick a swept floor is behind its curve and under its floor.
    public static let sweepThickness = 0.04
    /// How far in front of the wall its lip stands, in metres.
    static let sweepClearance = 0.001

    /// A swept floor's triangles, exactly the size the scene stands it at,
    /// or nil for any other solid.
    public static func sweepMesh(for floor: LitSolid) -> PrimitiveMesh? {
        guard case let .mesh(name, size) = floor.shape, name == sweepMeshName else { return nil }
        let radius = size.y - sweepThickness
        return PrimitiveMesh.sweep(width: Float(size.x), height: Float(radius), depth: Float(size.z - sweepThickness),
                                   radius: Float(radius), thickness: Float(sweepThickness))
    }

    /// The height of a floor's top, plain or swept.
    public static func floorTop(_ floor: LitSolid) -> Double {
        switch floor.shape {
        case let .box(size, _): return floor.position.y + size.y / 2
        case let .mesh(_, size): return floor.position.y - size.y / 2 + sweepThickness
        default: return floor.position.y
        }
    }

    /// The lowest point of a piece stood up in the room, in metres: a solid
    /// made from numbers by its real shape, anything else by its box.
    static func lowest(of solid: LitSolid, primitive: SolidPrimitive?) -> Double {
        if let primitive, let low = LitRest.points(of: solid, .primitive(primitive)).map(\.y).min() { return low }
        return lowest(of: solid)
    }

    /// The lowest point of a piece stood up in the room, in metres.
    static func lowest(of solid: LitSolid) -> Double {
        let half: Vec3
        switch solid.shape {
        case let .cutout(w, h): half = Vec3(w / 2, h / 2, 0)
        case let .mesh(_, size): half = size * 0.5
        case let .box(size, _): half = size * 0.5
        case let .extrudedText(_, _, h, d, _): half = Vec3(0, h / 2, d / 2)
        }
        var low = Double.infinity
        for sx in [-1.0, 1] { for sy in [-1.0, 1] { for sz in [-1.0, 1] {
            low = min(low, solid.toWorld(Vec3(half.x * sx, half.y * sy, half.z * sz)).y)
        } } }
        return low
    }

    /// The rim light's cone: wide enough to rake across the whole set from
    /// a low angle.
    public static let rimCone = 60.0

    /// The rim light as a real spot from its own side, aimed at the middle
    /// of the set, as far off as the key spot. Its size is its Softness, or
    /// the key's while it has none of its own, as big as the key then is; at
    /// its softest it is a soft box well over two metres across, so its
    /// gleam on a screen's glass is a broad dim streak rather than a hot
    /// dot (a light's power holds whatever its size, so what the glass
    /// mirrors dims as the light grows).
    static func rim(_ rim: SceneRimLight, softness key: Double, height: Double) -> LitLight {
        let rim = rim.bounded
        let toward = direction(angle: rim.angle, altitude: rim.altitude)
        let power = 0.35 + 1.65 * rim.strength
        let soft = rim.softness(withKey: key)
        // The cone's edge softens as the key's did, reaching its softest
        // where a rim following the key's softest stood.
        let share = SceneRimLight.followedSize / (SceneRimLight.largestSize - SceneRimLight.smallestSize)
        // Three quarters of the key at the same Strength: it rakes the
        // pieces' edges and throws its shadow without washing the wall.
        return .spot(at: toward * (height * 1.5), aimedAt: .zero, coneAngle: rimCone,
                     softEdge: 0.3 + 0.4 * min(soft / share, 1), colorHex: rim.colorHex, intensity: 180 * power,
                     size: SceneRimLight.smallestSize + (SceneRimLight.largestSize - SceneRimLight.smallestSize) * soft)
    }

    /// The scene light as a real light of its kind, placed in the room.
    public static func light(_ light: SceneLight, width: Double, height: Double) -> LitLight {
        let toward = direction(of: light)
        let soft = light.softness
        // Strength is how bright the light is against the room.
        let power = 0.35 + 1.65 * light.strength
        let color = light.shaftColorHex
        switch light.real ?? .spot {
        case .spot:
            let reach = height * 1.5
            return .spot(at: toward * reach, aimedAt: Vec3(0, 0, 0), coneAngle: light.cone,
                         softEdge: 0.15 + 0.6 * soft, colorHex: color, intensity: 240 * power,
                         size: 0.03 + 0.45 * soft)
        case .omni:
            // A bare bulb hangs in the room, near enough that it may be in view.
            let reach = height * 0.6
            return .omni(at: toward * reach, colorHex: color, intensity: 26 * power, size: 0.03 + 0.3 * soft)
        case .sun:
            return .sun(from: toward * (height * 4), colorHex: color, intensity: 3.2 * power,
                        angularSize: 0.5 + 8 * soft)
        case .area:
            // Far enough off that the window itself is out of view: what
            // shows is the soft light it throws.
            let reach = height * 1.9
            return .area(at: toward * reach, aimedAt: .zero, size: 0.5 + 1.5 * soft, colorHex: color,
                         intensity: 150 * power)
        }
    }
}

extension Layer {
    /// Words, a shape or a path pushed back into a block, as the lit room
    /// stands it: its own box, as deep as it is pushed, `pointsPerDepth` how
    /// many of its frame's points one of its depth's is. Nil for a layer
    /// that is not extruded. The room stands it as a solid, so a floor must
    /// find its foot as a solid's: read as a flat card its foot came out
    /// lower, and the floor sank away under the whole set.
    public func extrudedStageSolid(named mesh: String = "", pointsPerDepth: Double = 1) -> LitStageSolid? {
        guard let extrusion = drawnExtrusion, frame.width > 0, frame.height > 0 else { return nil }
        let pose = modelPose
        return LitStageSolid(mesh: mesh, extent: Vec3(Double(frame.width), Double(frame.height),
                                                      max(extrusion.depth, 0) * pointsPerDepth),
                             tip: pose.rotationX, swing: pose.rotationY, roll: flatTurnDegrees,
                             turns: turnsItPassesThrough, laid: laidSolid)
    }
}

extension LitStage {
    /// The depth, in the document's points off its standing place, that a
    /// camera focus at `depth` reads in the lit room. A piece stands where
    /// the room can hold it: a solid deeper than its depth off the wall
    /// stands further out than the document draws it (the document draws
    /// it through the wall). So each piece standing in `scene` says where
    /// its own depth really is, a focus at a piece's depth lands on that
    /// piece, between two pieces it blends, and past the nearest or the
    /// furthest it moves with that one.
    public static func focusDepth(_ depth: Double, pieces: [LitStagePiece], scene: LitScene, canvas: CGSize) -> Double {
        let unit = metresPerPoint(canvas)
        guard unit > 0, depth.isFinite else { return depth }
        let standing = standardLift * wallHeight
        var stood: [String: LitSolid] = [:]
        for solid in scene.solids { stood[solid.name] = solid }
        // How far out of its depth each depth stands, pieces at one depth
        // taken together, unless words to be read stand among them: then
        // they are what the focus is for, and a laptop as deep as it is wide
        // at the same depth does not pull it off them. A solid is read where
        // the eye is drawn: the front face of a block, the
        // middle of the outline it was fitted by (a device's screen, which
        // stands at the back of a laptop as deep as it is wide), or else
        // its middle.
        var offsets: [Double: [Double]] = [:]
        let read = Set(pieces.filter { $0.reads && stood[$0.name] != nil }.map(\.lift))
        for piece in pieces where piece.lift.isFinite && !piece.name.isEmpty && (piece.reads || !read.contains(piece.lift)) {
            guard let solid = stood[piece.name] else { continue }
            var z = piece.solid?.laid == nil ? solid.position.z : faceMiddle(of: solid).z
            if let outline = piece.solid?.outlinePoints, !outline.isEmpty, let extent = piece.solid?.extent,
               case let .mesh(_, size) = solid.shape {
                let k = extent.x > 0 ? size.x / extent.x : extent.y > 0 ? size.y / extent.y : 0
                let middle = outline.reduce(Vec3(0, 0, 0), +) * (1 / Double(outline.count))
                z = solid.toWorld(middle * k).z
            }
            let at = (z - standing) / unit
            guard at.isFinite else { continue }
            offsets[piece.lift, default: []].append(at - piece.lift)
        }
        let anchors = offsets.map { (lift: $0.key, offset: $0.value.reduce(0, +) / Double($0.value.count)) }
            .sorted { $0.lift < $1.lift }
        guard let first = anchors.first, let last = anchors.last else { return depth }
        if depth <= first.lift { return depth + first.offset }
        if depth >= last.lift { return depth + last.offset }
        for (low, high) in zip(anchors, anchors.dropFirst()) where depth <= high.lift {
            let t = (depth - low.lift) / (high.lift - low.lift)
            return depth + low.offset + (high.offset - low.offset) * t
        }
        return depth + last.offset
    }
}
