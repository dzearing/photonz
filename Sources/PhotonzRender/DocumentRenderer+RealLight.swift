import CoreGraphics
import CoreImage
import Foundation
import PhotonzCore
import SceneKit

// MARK: - A document traced by real light
//
// Where a document's scene light is a real one (`SceneLight.real`), its frame
// is not composited at all: its pieces are stood up in a room (`LitStage`)
// and the picture is traced from the light through the air
// (`LightTransport`). The set (what fills the frame at the bottom of the
// stack) is the wall; every other top-level piece is drawn alone, with its
// own styling but without any painted shadow (the light throws the real
// one), and becomes a card cut to that picture.
//
// The canvas gets a quick look, a few samples at no more than
// `previewLongestSide` pixels and stretched to fit; a still picture or an
// export gets every sample at full size (`finishesRealLight`). While the
// playhead moves (playing, or a hand on it) the canvas's frames are traced
// with fewer samples still (`realLightQuality`), and stopped, the moment is
// drawn again at the canvas's look. The last frame is kept while the same
// document is asked for again, so a canvas redrawn for anything but a change
// does not trace it again.

extension DocumentRenderer {
    /// The longest side of the canvas's quick look, in pixels.
    static let previewLongestSide: CGFloat = 1280
    /// The most a piece's picture is drawn finer than its frame for a camera
    /// pushed in on it, the longest side it may have, and its most pixels:
    /// the tracer packs every piece into one atlas no wider than 8192.
    static let realLightPieceDetailCap: CGFloat = 4
    static let realLightPieceSide = 4096
    static let realLightPiecePixels: CGFloat = 16_000_000
    /// The share of the canvas a piece at the bottom of the stack must cover
    /// to be part of the set rather than a piece in front of it.
    static let setShare: CGFloat = 0.95

    /// How hard a frame is traced: every sample for a still picture or an
    /// export, the canvas's look for a canvas at rest, and a third of its
    /// samples, in one pass, while the playhead moves. Measured on the
    /// "Measured in light" reel (2026-12-09), the canvas's look was 80 ms a
    /// moment at 1280 by 720, about six new pictures a second.
    /// A finished still (`still`, a renderer made for stills) gets
    /// `.still`, four times a video frame's samples.
    static func realLightQuality(finished: Bool, moving: Bool, still: Bool = false) -> LightTransport.Quality {
        if finished { return still ? .still : .export }
        return moving ? .moving : .canvas
    }

    func realLightImage(_ document: PhotonzDocument, light: SceneLight, store: ImageStore,
                        contentScale: CGFloat, magnifyNearest: Bool, inPassing: Bool,
                        moving: Bool = false) -> CIImage? {
        // The document comes magnified to the render's own units (its canvas
        // is the picture's size already, `contentScale` only says by how
        // much), as every composite does.
        let canvas = document.canvasSize
        let extent = CGRect(origin: .zero, size: canvas)
        guard extent.width >= 1, extent.height >= 1 else { return nil }
        // So the canvas can say where each model stands in this room
        // (`PhotonzDocument.drawnSolidBox`).
        ModelRenderer.readOutlines(in: document, store: store)
        let finished = finishesRealLight
        let quality = Self.realLightQuality(finished: finished, moving: moving, still: forStills && !Self.tracesStillsAsFrames)
        let key = RealLightKey(document: document, scale: contentScale, quality: quality)
        // A document with time in it can change its pictures without
        // changing itself (a clip's next frame), so only a still one is kept.
        let keeps = !document.isDrawnOverTime
        if keeps, let hit = RealLightMemo.shared.frame(for: key) { return hit }

        let playing = document.isDrawnOverTime ? playing(document, inPassing: inPassing) : nil
        // The size it is traced at: the quick look no bigger than
        // `previewLongestSide`, and the pieces' pictures drawn at that size
        // too, never larger than they will be seen.
        var size = extent.size
        if !finished {
            let longest = max(size.width, size.height)
            if longest > Self.previewLongestSide {
                let shrink = Self.previewLongestSide / longest
                size = CGSize(width: (size.width * shrink).rounded(), height: (size.height * shrink).rounded())
            }
        }
        let shrink = CGAffineTransform(scaleX: size.width / extent.width, y: size.height / extent.height)
        let small = CGRect(origin: .zero, size: size)
        // A piece is drawn as fine as the camera will see it: a push in on a
        // laptop under the light is a sharper picture, not the flat one
        // enlarged (`LitStage.magnification`), within what one piece may cost.
        func detail(of layer: Layer, size: CGSize) -> CGFloat {
            // In the render's own units, as the stage itself is built below.
            let seen = CGFloat(LitStage.magnification(ofPieceLift: layer.turn3D?.depth ?? 0,
                                                      view: document.camera, canvas: canvas))
            // Everything it draws, the room a device or a model turns in
            // included: a device past the model renderer's largest side is
            // not drawn at all, and the bare picture shows in its place.
            let reach = layer.contentOutset
            let box = layer.frame.insetBy(dx: -reach, dy: -reach).applying(shrink)
            guard seen > 1.01, box.width >= 1, box.height >= 1 else { return 1 }
            let side = CGFloat(min(Self.realLightPieceSide, ModelRenderer.largestSide))
            return max(1, min(seen, Self.realLightPieceDetailCap, side / box.width, side / box.height,
                              (Self.realLightPiecePixels / (box.width * box.height)).squareRoot()))
        }
        func picture(of layers: [Layer], detail: CGFloat = 1, screenMask: Bool = false,
                     within: CGRect? = nil) -> (CGImage, CGRect)? {
            let fine = CGSize(width: (size.width * detail).rounded(), height: (size.height * detail).rounded())
            let key = RealLightMemo.PieceKey(layers: layers, canvas: canvas, scale: contentScale, size: fine,
                                             screenMask: screenMask, within: within)
            if keeps, let hit = RealLightMemo.shared.piece(for: key) { return hit }
            let k = fine.width / size.width
            let drawnIn = k > 1 ? document.magnified(by: k) : document
            let shown = k > 1 ? layers.map { $0.magnified(by: k) } : layers
            let whole = CGRect(origin: .zero, size: drawnIn.canvasSize)
            let smallFine = CGRect(origin: .zero, size: fine)
            let image = Self.$drawsDeviceScreenMasks.withValue(screenMask) {
                compositeLayers(shown, origin: .zero, onto: CIImage(color: .clear).cropped(to: whole),
                                underlay: nil, in: drawnIn, store: store, clip: whole,
                                onDesignedSurface: false, contentScale: contentScale * k,
                                magnifyNearest: magnifyNearest, projection: nil, playing: playing)
            }
                .transformed(by: shrink)
            // Only the part asked for (a sheet's words), not the whole
            // canvas around them at the camera's detail.
            var wanted = smallFine
            if let within {
                let kx = fine.width / canvas.width, ky = fine.height / canvas.height
                wanted = CGRect(x: within.minX * kx, y: fine.height - within.maxY * ky,
                                width: within.width * kx, height: within.height * ky).integral.intersection(smallFine)
            }
            let box = image.extent.intersection(wanted).integral.intersection(smallFine)
            guard !box.isNull, box.width >= 1, box.height >= 1,
                  let drawn = context.createCGImage(image, from: box) else { return nil }
            // Core Image's origin is the bottom left; the stage's frames are
            // the canvas's, top-left, in points.
            let points = CGSize(width: canvas.width / fine.width, height: canvas.height / fine.height)
            let frame = CGRect(x: box.minX * points.width, y: (fine.height - box.maxY) * points.height,
                               width: box.width * points.width, height: box.height * points.height)
            if keeps { RealLightMemo.shared.keep(piece: (drawn, frame), for: key) }
            return (drawn, frame)
        }

        // The set: the run at the bottom of the stack that fills the frame.
        // A sound layer (the edit's music) draws nothing; at the bottom of the
        // stack it would otherwise end the set before it starts and turn the
        // wall into a card standing in front of everything laid near it.
        let order = document.drawingOrder.filter { layer in
            if case .sound = layer.content { return false }
            return layer.isVisible
        }
        let whole = CGRect(origin: .zero, size: canvas)
        var setCount = 0
        for layer in order {
            // A 3D model is never the set, however big it is made: painted on
            // the wall it would be flat, and cut at the canvas's edge.
            guard layer.model == nil else { break }
            let box = layer.frame.intersection(whole)
            guard !box.isNull, box.width * box.height >= whole.width * whole.height * Self.setShare else { break }
            setCount += 1
        }
        var pictures: [String: CGImage] = [:]
        var setName: String?
        // The blank page a new picture starts as is no set behind a sweep.
        let pageIsSweep = setCount == 1 && (light.floor?.bounded.sweep ?? 0) > 0
            && BlankPage.isOne(order[0], canvas: canvas, store: store)
        if setCount > 0, !pageIsSweep, let (set, _) = picture(of: Array(order.prefix(setCount))) {
            setName = "set"
            pictures["set"] = set
        }

        // Every other piece, alone and without a painted shadow (the light
        // throws its own), as a card cut to its picture; a 3D model or an
        // extruded layer as its own mesh, so the light meets its real shape.
        // A group that stands apart under the light stands as its members,
        // each its own piece, carried by the group's move as one
        // (`PhotonzDocument.litMembers`, `LitStage.carry`).
        var pieces: [LitStagePiece] = []
        var meshes: [String: LitMesh] = [:]
        // How far each has faded, by its name: the room is traced with it and
        // without it (`LitFade`).
        var fades: [String: LitFade] = [:]
        // What each piece is of the document, where anything sheds sparks.
        var stoodMembers: [(name: String, member: LitMember)] = []
        for (index, top) in order.dropFirst(setCount).enumerated() {
            let members = PhotonzDocument.litMembers(of: top, canvas: canvas)
            let apart = members.count > 1 || members.contains { !$0.carried.isEmpty }
            for (k, member) in members.enumerated() {
                let layer = member.layer
                guard layer.isVisible else { continue }
                if case .sound = layer.content { continue }
                let name = apart ? "piece\(index).\(k)" : "piece\(index)"
                let moves = top.keysCarryItAbout || layer.keysCarryItAbout
                fades[name] = member.fade
                if document.shownSparks != nil { stoodMembers.append((name, member)) }
                if let piece = solidPiece(layer, named: name, carried: member.carried, moves: moves,
                                          seconds: Double(light.clockMS) / 1000,
                                          meshes: &meshes, in: document, store: store,
                                          contentScale: contentScale, size: size,
                                          detail: detail, picture: { picture(of: [$0], detail: $1, within: $2) }) {
                    pieces.append(piece)
                    continue
                }
                let bare = member.drawn
                // A member of a group is cut to its own box, so the group's
                // turn swings the member and not a card as big as the canvas.
                let reach = layer.contentOutset + 2
                let within = member.carried.isEmpty ? nil
                    : Space3D.bounds(of: layer.transformedCorners).insetBy(dx: -reach, dy: -reach)
                guard let (drawn, frame) = picture(of: [bare], detail: detail(of: layer, size: size), within: within)
                else { continue }
                pictures[name] = drawn
                // A device's screen shines with its own picture: where it shows
                // is drawn too, at the trace's own size (it only has to say
                // where), over the same frame.
                var shines: String?
                if layer.drawnDevice != nil, let (mask, maskFrame) = picture(of: [bare], screenMask: true, within: within),
                   Self.sameFrame(maskFrame, frame, within: max(1, canvas.width / size.width)) {
                    shines = name + ".screen"
                    pictures[name + ".screen"] = mask
                }
                // Its picture covers the canvas; it stands on its own bottom edge.
                pieces.append(LitStagePiece(name: name, frame: frame, lift: layer.turn3D?.depth ?? 0, shines: shines,
                                            foot: layer.frame.maxY, top: layer.frame.minY, moves: moves,
                                            carried: member.carried, reads: layer.readsAsWords))
            }
        }

        // Seen through the document's own camera: a pan, push, zoom, roll,
        // tip or swing moves the lit room on screen as it moves an unlit
        // canvas (`LitStage.camera(seenAs:)`).
        // A floor stands at the foot of the lowest piece the set holds at any
        // moment, so it holds still while a video's pieces come and go: a
        // piece off screen now is still in the list, switched off.
        var floorPieces: [LitStagePiece]?
        if light.floor != nil {
            floorPieces = document.layers.flatMap { PhotonzDocument.litMembers(of: $0, canvas: canvas) }.compactMap { member -> LitStagePiece? in
                let layer = member.layer
                if case .sound = layer.content { return nil }
                // Words on a solid's face stand where the solid does.
                if !layer.isVisible, document.isOnAFace(layer.id) { return nil }
                let box = layer.frame.intersection(whole)
                guard !box.isNull, member.carried.isEmpty && layer.model == nil ? box.width * box.height < whole.width * whole.height * Self.setShare : true
                else { return nil }
                // A model stands on its own real foot, not its frame's: its
                // mesh's shape (read once and kept) says where that is.
                var solid: LitStageSolid?
                if let model = layer.model, let data = store.modelData(for: model.asset),
                   let mesh = RealLightMemo.shared.mesh(for: .model(model.asset.id), make: {
                       LitMesh.make(modelData: data, fileExtension: model.asset.fileExtension)
                   }) {
                    let e = mesh.extent, pose = layer.modelPose
                    solid = LitStageSolid(mesh: "", extent: Vec3(Double(e.x), Double(e.y), Double(e.z)),
                                          tip: pose.rotationX, swing: pose.rotationY, roll: layer.flatTurnDegrees,
                                          primitive: model.primitive,
                                          turns: layer.turnsItPassesThrough)
                } else if layer.model == nil {
                    solid = layer.extrudedStageSolid(pointsPerDepth: contentScale > 0 && contentScale.isFinite ? Double(contentScale) : 1)
                }
                // Where its keys hold it longest, so a piece rising out of
                // the floor or sinking into it leaves the floor still.
                let frame = member.carried.isEmpty ? layer.restingFrame : layer.frame
                return LitStagePiece(name: "", frame: frame, lift: layer.turn3D?.depth ?? 0, solid: solid,
                                     moves: layer.keysCarryItAbout, carried: member.carried)
            }
        }
        var scene = LitStage.scene(canvas: canvas, light: light, setPicture: setName, pieces: pieces,
                                   seconds: Double(light.clockMS) / 1000, view: document.camera,
                                   floorPieces: floorPieces)
        scene.sparks = sparks(of: document, light: light, in: scene, pieces: pieces, stood: stoodMembers, store: store)
        // A swept floor is built to the room's size, in its colour and
        // finish or its real material.
        if let swept = scene.solids.first(where: { $0.name == LitStage.floorName }),
           let floor = light.floor?.bounded, let made = Self.sweptFloor(swept, floor: floor) {
            meshes[LitStage.sweepMeshName] = made
        }
        // A real lens is traced through its glass: depth of field, its
        // blades and cat's eye, distortion and a tipped focus come out of the
        // trace itself (`CameraLens`), and the softening after it is not used.
        let lens = document.camera?.lens
        scene.camera.optics = Self.optics(for: document, scene: scene, pieces: pieces, canvas: canvas)
        if let vignette = lens?.vignette, vignette > 0 { scene.lens.vignette = max(scene.lens.vignette, vignette) }
        let focus = lens?.aperture != nil ? nil : document.camera?.focus.flatMap { $0.amount > 0 ? $0 : nil }
        // The trace is kept while only the focus changes, so pulling focus
        // on a still softens the same frame again instead of tracing it.
        var unfocused = document
        unfocused.camera?.focus = nil
        unfocused.camera?.frameSmear = nil
        let traceKey = RealLightKey(document: unfocused, scale: contentScale, quality: quality)
        if let watch = Self.watchesStage {
            watch.saw(scene, pieces: pieces)
            if !watch.traces { return nil }
        }
        let kept = keeps ? RealLightMemo.shared.traced(for: traceKey) : nil
        guard let frames = kept.flatMap({ focus == nil || $0.allSatisfy { $0.frame.depth != nil } ? $0 : nil })
                ?? Self.traced(scene, fades: fades, size: size, quality: quality, finished: finished,
                               moving: moving, pictures: pictures, meshes: meshes, depths: focus != nil)
        else { return nil }
        if keeps { RealLightMemo.shared.keep(traced: frames, for: traceKey) }
        var picture: CIImage?
        var share = 0.0
        for (frame, weight) in frames {
            var traced = CIImage(cgImage: frame.image)
            // The camera's depth of field, by how far each pixel's point
            // stands from the focus (`RealLightFocus`).
            if var focus, let depth = frame.depth {
                // A focus on a piece's depth reads where that piece stands in
                // the room, which for a solid deeper than its depth off the
                // wall is further out than the document draws it.
                focus.depth = LitStage.focusDepth(focus.depth, pieces: pieces, scene: scene, canvas: canvas)
                let w = frame.image.width, h = frame.image.height
                let slices = RealLightFocus.slices(depth: depth, width: w, height: h, camera: scene.camera,
                                                   canvas: canvas, focus: focus,
                                                   pixelsPerPoint: Double(w) / Double(extent.width))
                traced = RealLightFocus.focused(traced, slices: slices, width: w, height: h)
            }
            share += weight
            picture = picture.map { before in
                before.applyingFilter("CIDissolveTransition", parameters: [
                    kCIInputTargetImageKey: traced, kCIInputTimeKey: weight / share]).cropped(to: before.extent)
            } ?? traced
        }
        guard let picture else { return nil }
        let fitted = picture.transformed(by: CGAffineTransform(scaleX: extent.width / picture.extent.width,
                                                               y: extent.height / picture.extent.height))
        if keeps { RealLightMemo.shared.keep(fitted, for: key) }
        return fitted
    }
}

extension DocumentRenderer {
    /// The trails and bursts alive in `scene` (`SparksEffect.swift`): where
    /// each piece wearing one has been, worked out from where it stands.
    func sparks(of document: PhotonzDocument, light: SceneLight, in scene: LitScene, pieces: [LitStagePiece],
                stood members: [(name: String, member: LitMember)], store: ImageStore) -> LitSparks? {
        guard document.shownSparks?.isEmpty == false else { return nil }
        var stood: [UUID: SparkStage.Stood] = [:]
        for (name, member) in members {
            guard let piece = pieces.first(where: { $0.name == name }),
                  let solid = scene.solids.first(where: { $0.name == name }) else { continue }
            stood[member.layer.id] = SparkStage.Stood(member: member, piece: piece, solid: solid)
        }
        let stage = SparkStage(canvas: document.canvasSize, light: light, view: document.camera, stood: stood) { layer, part in
            guard let model = layer.model, let data = store.modelData(for: model.asset) else { return nil }
            let inside = Set(model.modeled?.partTree.parts(in: part).map(\.id) ?? [])
            return RealLightMemo.shared.partBox(of: model.asset.id, parts: inside) {
                RealLightMemo.shared.mesh(for: .model(model.asset.id)) {
                    LitMesh.make(modelData: data, fileExtension: model.asset.fileExtension)
                }
            }
        }
        let floor = scene.solids.first { $0.name == LitStage.floorName }.map(LitStage.floorTop)
        return document.litSparks(in: stage, floor: floor)
    }

    /// The most rooms a frame is blended from: while the playhead moves the
    /// canvas has a sixtieth of a second or so, not an export's while.
    static func mostRooms(finished: Bool, moving: Bool) -> Int { finished ? 8 : moving ? 3 : 5 }

    /// `scene` traced, once where nothing in it is part way through a fade,
    /// or else once for each room the frame is blended from, with its share:
    /// what is fading there or not (`LitFade`). The room itself, its camera
    /// and where everything stands are the same in each.
    ///
    /// A room with a small share is traced with fewer samples, by the square
    /// root of its share: two even rooms come to 1.4 frames' work, and the
    /// blend is no grainier than one room traced in full.
    static func traced(_ scene: LitScene, fades: [String: LitFade], size: CGSize, quality: LightTransport.Quality,
                       finished: Bool, moving: Bool, pictures: [String: CGImage], meshes: [String: LitMesh],
                       depths: Bool) -> [(frame: LightTransport.Frame, share: Double)]? {
        let partly = fades.flatMap { name, fade in meshes[name]?.fades(of: fade) ?? [fade] }
        var frames: [(frame: LightTransport.Frame, share: Double)] = []
        for room in LitFade.rooms(for: partly, most: mostRooms(finished: finished, moving: moving)) {
            var there = scene
            there.solids.removeAll { fades[$0.name]?.shows(at: room.at) == false }
            var shown = meshes
            for (name, fade) in fades { shown[name] = meshes[name]?.showing(at: room.at, of: fade) }
            var effort = quality
            let pass = Double(max(quality.samplesPerPass, 1))
            let passes = (Double(quality.samples) * room.share.squareRoot() / pass).rounded(.up)
            effort.samples = min(quality.samples, max(Int(passes * pass), quality.samples / 4))
            guard let frame = RealLightMemo.shared.trace(there, size: size, quality: effort, finished: finished,
                                                         pictures: pictures, meshes: shown, depths: depths)
            else { return nil }
            frames.append((frame, room.share))
        }
        return frames
    }
}

/// The last lit room a real-light frame stood up, and its pieces, for a
/// test that measures where the renderer itself put them.
final class RealLightStageWatch: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: (scene: LitScene, pieces: [LitStagePiece])?
    /// False for a test that measures the room and never looks at the
    /// picture: the room is stood up and no light is traced through it.
    let traces: Bool

    init(traces: Bool = true) { self.traces = traces }

    func saw(_ scene: LitScene, pieces: [LitStagePiece]) {
        lock.withLock { seen = (scene, pieces) }
    }

    var last: (scene: LitScene, pieces: [LitStagePiece])? { lock.withLock { seen } }
}

extension DocumentRenderer {
    /// While set, a finished still is traced as a film's frame is, at a
    /// quarter of the samples. Tests that measure a patch's light or colour,
    /// and not its grain, ask for it (`FilmFrameLight`).
    @TaskLocal static var tracesStillsAsFrames = false
    /// Told the room of every real-light frame drawn while it is set. Tests.
    @TaskLocal static var watchesStage: RealLightStageWatch?

    /// A model, an extruded layer or a device stood as its own mesh, so the
    /// light meets its real shape, named `name` with its mesh put in
    /// `meshes`; nil for a layer that is not a solid (or whose mesh cannot be
    /// read), which stands as a card instead. `layer` stands where it is
    /// drawn on the canvas; `carried` are the moves of the groups round it.
    func solidPiece(_ layer: Layer, named name: String, carried: [LitStageCarry], moves: Bool, seconds: Double = 0,
                    meshes: inout [String: LitMesh], in document: PhotonzDocument, store: ImageStore,
                    contentScale: CGFloat, size: CGSize, detail: (Layer, CGSize) -> CGFloat,
                    picture: (Layer, CGFloat, CGRect?) -> (CGImage, CGRect)?) -> LitStagePiece? {
        guard var mesh = litMesh(for: layer, in: document, store: store, contentScale: contentScale) else { return nil }
        // A model's plants move in the wind as the scene plays (`PlantSway`).
        if seconds != 0, let plants = layer.model?.modeled?.plants, !plants.isEmpty {
            mesh = mesh.swaying(plants, seconds: seconds)
        }
        // Words, a picture or a clip put on a face are part of the
        // solid: a sheet of its mesh, so they move, turn, light and
        // blur with it and never slide off it under a real lens.
        let sheets = Self.faceSheets(of: layer, in: document) { shown in
            // As fine as the camera sees the solid they are on.
            var there = shown
            there.turn3D = layer.turn3D
            let reach = shown.contentOutset
            return picture(shown, detail(there, size), shown.frame.insetBy(dx: -reach - 2, dy: -reach - 2))
        }
        let size3 = mesh.extent
        let perUnit = min(layer.frame.width / CGFloat(max(size3.x, 1e-6)),
                          layer.frame.height / CGFloat(max(size3.y, 1e-6)))
        if !sheets.isEmpty, perUnit > 0, perUnit.isFinite {
            mesh = mesh.carrying(sheets, unitsPerPoint: Double(1 / perUnit))
        }
        meshes[name] = mesh
        let pose = layer.modelPose
        let e = mesh.extent
        // A device stands where it stood unlit: over the part of the
        // canvas its drawn picture covers, which its lift toward the
        // eye grows past its box.
        let device = layer.drawnDevice
        let outline = device.flatMap { Self.deviceOutline(layer, device: $0, in: document) }
        // Its screen's corners, about its middle: what is stood over
        // that outline.
        let screen = outline == nil ? nil : device.map { device -> [Vec3] in
            let shape = device.kind.shape, m = shape.middle
            return shape.screenCorners.map { Vec3($0.x - m.x, $0.y - m.y, $0.z - m.z) }
        }
        return LitStagePiece(
            name: name, frame: outline ?? layer.frame, lift: layer.turn3D?.depth ?? 0,
            solid: LitStageSolid(mesh: name, extent: Vec3(Double(e.x), Double(e.y), Double(e.z)),
                                 tip: pose.rotationX, swing: pose.rotationY, roll: layer.flatTurnDegrees,
                                 outlinePoints: screen,
                                 primitive: layer.model?.primitive, turns: layer.turnsItPassesThrough,
                                 laid: device == nil && layer.model == nil ? layer.laidSolid : nil),
            moves: moves, carried: carried,
            // A solid's Glow is light it gives off from within; a device's
            // screen already shines with its own picture.
            glow: device == nil ? layer.solidGlow : nil,
            hold: carried.isEmpty ? layer.floorHold : .asLaid,
            reads: layer.readsAsWords)
    }

    /// How big each 3D model's shape is at rest, in its own units, by layer:
    /// what the document does not hold and needs to say where a model stands
    /// in a lit room (`StageFloors.litRoom`, `PhotonzDocument.flyCamera`).
    public static func modelSizes(in document: PhotonzDocument, store: ImageStore) -> [UUID: Vec3] {
        RoomyStack.run(for: document) {
            modelSizesWithRoom(in: document, store: store)
        }
    }

    /// `modelSizes`, once it has room for the document's groups (`RoomyStack`).
    private static func modelSizesWithRoom(in document: PhotonzDocument, store: ImageStore) -> [UUID: Vec3] {
        WordShapeReader.lend()
        var sizes: [UUID: Vec3] = [:]
        for layer in document.flattenedLayers {
            guard let model = layer.model, let data = store.modelData(for: model.asset),
                  let mesh = RealLightMemo.shared.mesh(for: .model(model.asset.id), make: {
                      LitMesh.make(modelData: data, fileExtension: model.asset.fileExtension)
                  }) else { continue }
            let e = mesh.extent
            sizes[layer.id] = Vec3(Double(e.x), Double(e.y), Double(e.z))
        }
        return sizes
    }
}

extension DocumentRenderer {
    /// The document camera's lens as the traced camera's glass: the opening
    /// the thin lens needs at its focal length and f-number, and the plane
    /// held sharp where the lit room puts it. The focus distance is a depth
    /// in the document first (the piece followed, or the lens's distance),
    /// read where the pieces at that depth stand in the room
    /// (`LitStage.focusDepth`), so what is sharp unlit is sharp lit. Nil for
    /// a camera with no lens, or one with neither an aperture nor a bend.
    static func optics(for document: PhotonzDocument, scene: LitScene, pieces: [LitStagePiece],
                       canvas: CGSize) -> LitOptics? {
        guard let camera = document.camera, let lens = camera.lens?.bounded else { return nil }
        guard lens.aperture != nil || lens.distortion != 0 else { return nil }
        let followed = lens.follow.flatMap { document.focusDepth(of: $0) }
        let depth = followed ?? camera.depth(ofDistance: camera.focusDistance(canvas: canvas), canvas: canvas)
        let roomDepth = LitStage.focusDepth(depth, pieces: pieces, scene: scene, canvas: canvas)
        let z = LitStage.standardLift * LitStage.wallHeight + roomDepth * LitStage.metresPerPoint(canvas)
        let eye = scene.camera
        let forward = eye.basis.forward
        guard abs(forward.z) > 1e-6 else { return nil }
        let ahead = (z - eye.position.z) / forward.z
        guard ahead.isFinite, ahead > CameraLens.nearestFocus / 2 else { return nil }
        let radius = lens.aperture.map {
            CameraLens.tracedApertureRadius(focalLength: camera.focalLength, aperture: $0, focus: ahead)
        } ?? 0
        return LitOptics(radius: radius, focusDistance: ahead, blades: lens.blades, catsEye: lens.catsEye,
                         distortion: lens.distortion, tilt: lens.tilt, tiltDirection: lens.tiltDirection)
    }

    /// Whether two pictures of one piece cover the same part of the canvas,
    /// to within `slack` points (drawn at different sizes, their edges round
    /// to different pixels).
    static func sameFrame(_ a: CGRect, _ b: CGRect, within slack: CGFloat) -> Bool {
        abs(a.minX - b.minX) <= slack && abs(a.minY - b.minY) <= slack && abs(a.maxX - b.maxX) <= slack
            && abs(a.maxY - b.maxY) <= slack
    }

    /// The box on the canvas a device's screen covers as the unlit render
    /// draws it: fitted to its layer's box, turned by its pose, lifted by its
    /// depth toward the eye and seen through the document's perspective, the
    /// camera's own move left to the lit room's camera. Nil where a corner
    /// passes the eye.
    static func deviceOutline(_ layer: Layer, device: DeviceFrame, in document: PhotonzDocument) -> CGRect? {
        let shape = device.kind.shape
        let projection = document.projection.unmoved
        let depth = layer.turn3D?.depth ?? 0
        let pose = layer.modelPose
        var outline = CGRect.null
        for corner in shape.screenCorners {
            let placed = shape.place(corner, in: layer.frame, pose: pose)
            guard let p = projection.project(Point3D(x: placed.x, y: placed.y, z: placed.z + depth)) else { return nil }
            outline = outline.union(CGRect(origin: p, size: .zero))
        }
        return outline.width > 0 && outline.height > 0 ? outline : nil
    }

    /// A swept floor's mesh, the size the scene stands it at, in the floor's
    /// colour and gloss or its real material. Nil for a plain floor.
    static func sweptFloor(_ solid: LitSolid, floor: SceneFloor) -> LitMesh? {
        guard case let .mesh(_, size) = solid.shape else { return nil }
        var key = Hasher()
        key.combine(size.x); key.combine(size.y); key.combine(size.z)
        key.combine(floor)
        key.combine(solid.material)
        return RealLightMemo.shared.mesh(for: .sweep(key.finalize())) {
            guard let triangles = LitStage.sweepMesh(for: solid),
                  var mesh = PrimitiveModel.litMesh(triangles, colorHex: floor.colorHex) else { return nil }
            if let material = floor.material { return mesh.wearing(material) }
            let made = solid.material.bounded
            for i in mesh.surfaces.indices {
                mesh.surfaces[i].roughness = Float(made.roughness)
                mesh.surfaces[i].clearcoat = Float(made.clearcoat)
                mesh.surfaces[i].layers = made.surface
            }
            return mesh
        }
    }

    /// A model layer's meshes, its screens wearing what their layers show,
    /// or an extruded layer's block: nil for any other layer.
    /// `layer` comes magnified by `contentScale`, as the render draws it; an
    /// extruded block is built at the layer's own size, as its painted
    /// picture is, so zooming never builds it again.
    func litMesh(for layer: Layer, in document: PhotonzDocument, store: ImageStore,
                 contentScale: CGFloat = 1) -> LitMesh? {
        if let model = layer.model {
            guard let data = store.modelData(for: model.asset) else { return nil }
            // A model whose parts are keyed is read with each part where its
            // keys have it now, about the middle the model has at rest, so a
            // roof lifting off never shifts the house (`ModelerPartKeys.swift`).
            // Its keyed faces are as far out as their keys have them now
            // (`ModelerShapeKeys.swift`).
            let poses = model.modeled?.shownPoses ?? [:]
            let shapes = model.modeled.map { ModelShapeMemo.shared.meshes(for: $0, asset: model.asset.id, store: store) } ?? [:]
            // How far a part has faded is not in its mesh, only whether it is
            // there at all, so a part fading in place is read once.
            let placed = poses.mapValues { pose in
                var whole = pose
                whole.opacity = LitFade(opacity: pose.opacity).isGone ? 0 : 1
                return whole
            }
            var shown = Hasher()
            shown.combine(placed)
            shown.combine(model.modeled?.shownShifts?.mapValues { Int(($0 * 10_000).rounded()) })
            let mesh = poses.isEmpty && shapes.isEmpty
                ? RealLightMemo.shared.mesh(for: .model(model.asset.id)) {
                    LitMesh.make(modelData: data, fileExtension: model.asset.fileExtension)
                }
                : RealLightMemo.shared.posedMesh(of: model.asset.id, data: data, fileExtension: model.asset.fileExtension,
                                                 poses: poses, reshaped: shapes, key: shown.finalize())
            var screens: [String: CGImage] = [:]
            for screen in model.screens ?? [] where model.face(named: screen.material) == nil {
                guard let source = document.layer(id: screen.source),
                      case .image(let ref) = source.content, source.model == nil,
                      let picture = store.image(for: ref) else { continue }
                screens[screen.material] = picture
            }
            var dressed = mesh?.dressed(screens: screens)
            dressed?.partOpacities = poses.mapValues(\.opacity).filter { !LitFade(opacity: $0.value).isSolid }
            dressed?.inMetres = model.modeled != nil
            // A real material worn on a surface, or the whole model.
            if model.worn != nil {
                dressed = dressed?.wearing(finish: { model.finish(for: $0) }) { model.material(for: $0) }
                    .laying { name in model.pattern(for: name).map { ($0, model.placement(for: name)) } }
            }
            // ...and a keyed part's colour and material now (`ModelerPartLooks.swift`).
            if let modeled = model.modeled, let looks = modeled.shownLooks, !looks.isEmpty {
                dressed = dressed?.looking(looks, base: modeled.colorHex, finish: { model.finish(for: $0) }) { model.material(for: $0) }
            }
            return dressed
        }
        // A picture or clip shown in a device: the device's own parts (its
        // machined deck, key caps, chamfers and glass), so a real light
        // gleams along its edges and mirrors off its metal as it does off a
        // real laptop, its screen shining with the layer's picture.
        if let device = layer.drawnDevice, case .image(let ref) = layer.content {
            let mesh = RealLightMemo.shared.mesh(for: .device(device.kind, device.finish)) {
                // About the middle of its published bounds, as the unlit
                // device is drawn, so a point of it is the same point lit.
                let shape = device.kind.shape
                let centred = SCNNode()
                let built = DeviceBuilder.build(device, shadow: false).root
                built.simdPosition = -SIMD3(Float(shape.middle.x), Float(shape.middle.y), Float(shape.middle.z))
                centred.addChildNode(built)
                return LitMesh.make(from: centred, box: SIMD3(Float(shape.extent.x), Float(shape.extent.y),
                                                              Float(shape.extent.z)))
            }
            guard let mesh else { return nil }
            guard let picture = store.image(for: ref),
                  let shown = DeviceBuilder.screenPicture(picture, in: device) else { return mesh }
            return mesh.dressed(screens: [DeviceBuilder.screenMaterial: shown])
        }
        guard let extrusion = layer.drawnExtrusion, layer.frame.width > 0, layer.frame.height > 0 else { return nil }
        let scale = contentScale > 0 && contentScale.isFinite ? contentScale : 1
        let box = CGSize(width: layer.frame.width / scale, height: layer.frame.height / scale)
        let (flat, stamp) = Self.flatSolid(extrusion, layer: layer, boxInPoints: box, contentScale: scale)
        let made = RealLightMemo.shared.mesh(for: .solid(layer.id, stamp)) {
            guard let shape = Self.buildSolid(flat, extrusion: extrusion, boxInPoints: box, stamp: stamp,
                                              store: store),
                  let node = shape.node() else { return nil }
            let root = SCNNode()
            root.addChildNode(node)
            var mesh = LitMesh.make(from: root, box: SIMD3(Float(box.width), Float(box.height),
                                                           Float(max(extrusion.depth, 0))))
            // Where fur, plush or felt roots its strands.
            mesh?.fibreOutline = LitMesh.FibreOutline(path: shape.outline, size: shape.size,
                                                      depth: max(extrusion.depth, 0), bevel: extrusion.bevel,
                                                      key: stamp)
            return mesh
        }
        // A solid in a real material wears all its layers under a real
        // light (the painted look draws its nearest finish).
        if let material = extrusion.material {
            // Glass in a picked colour shows that colour through the block's
            // own depth, deeper where it is thicker: the colour a person
            // picks is the colour they see face on, at any size.
            let depth = LitStage.metresPerPoint(document.canvasSize) * extrusion.depth
            return made?.wearing(material, colorDepth: (material.family == .glass || material.family == .water) && material != .tintedGlass ? depth : nil,
                                 fibres: extrusion.fibres)
        }
        // A Glass block is real glass under a real light: it bends what is
        // seen through it and gathers light into bright patches, tinted by
        // its colour. (The painted look draws it as smoked glass, opaque.)
        guard var mesh = made, extrusion.finish == .glass else { return made }
        for i in mesh.surfaces.indices { mesh.surfaces[i].transmission = 1 }
        return mesh
    }
}

/// What a traced frame was traced for.
struct RealLightKey: Hashable {
    let document: PhotonzDocument
    let scale: CGFloat
    let quality: LightTransport.Quality
}

/// The two tracers every renderer shares (their pipelines take a moment to
/// make), one for the canvas and one for finished frames, and the last frame
/// traced. Guarded by locks: canvases, tiles and exports all draw from their
/// own threads.
///
/// Two, not one: a finished frame of a 1080p edit takes over a second to
/// trace, and while an export, a contact sheet or an agent's still held the
/// one tracer every frame of a playing canvas waited behind it, 1.0 to 1.5 s
/// each (2026-12-09). Each tracer passes the graphics chip its work a few
/// samples at a time, so the canvas's frames go between a finished frame's
/// passes rather than after all of them.
final class RealLightMemo: @unchecked Sendable {
    static let shared = RealLightMemo()
    private let lock = NSLock()

    /// One tracer, made the first time it is asked for, with its own lock.
    final class Lane: @unchecked Sendable {
        let lock = NSLock()
        private var transport: LightTransport?
        private var tried = false

        /// Called before each pass of the tracer this lane makes.
        var beforeEachPass: (() -> Void)?

        /// Must hold `lock`.
        func tracer() -> LightTransport? {
            if !tried {
                tried = true
                transport = LightTransport()
                transport?.beforeEachPass = beforeEachPass
            }
            return transport
        }

        func letGo() {
            lock.lock()
            defer { lock.unlock() }
            transport = nil
            tried = false
        }
    }
    /// The box of each part of a model as it was built, by the model and the
    /// parts asked for: read once from its mesh (`SparkStage`).
    struct PartBoxKey: Hashable {
        let model: UUID
        let parts: Set<UUID>
    }
    private var partBoxes: [PartBoxKey: (middle: Vec3, half: Vec3, modelMiddle: Vec3)] = [:]

    func partBox(of model: UUID, parts: Set<UUID>, mesh: () -> LitMesh?) -> (middle: Vec3, half: Vec3, modelMiddle: Vec3)? {
        let key = PartBoxKey(model: model, parts: parts)
        if let kept = lock.withLock({ partBoxes[key] }) { return kept }
        guard let made = mesh()?.box(ofParts: parts) else { return nil }
        lock.withLock {
            if partBoxes.count > 256 { partBoxes = [:] }
            partBoxes[key] = made
        }
        return made
    }

    private let canvasLane = Lane()
    private let finishedLane = Lane()
    /// How many canvas frames are being traced right now, under its own
    /// lock: a finished frame asks between passes while it holds its tracer,
    /// and `letGo` holds `lock` while it waits for that tracer, so asking
    /// under `lock` stopped both for good (2026-12-12).
    private var canvasFramesTracing = 0
    private let tracingLock = NSLock()
    /// The longest a finished frame's pass waits for the canvas, in
    /// milliseconds: an export keeps going under a canvas that never stops.
    static let mostGivenWayMS = 100

    init() {
        // The graphics chip takes the two tracers' work as it comes, and a
        // finished pass (1080p, every bounce) holds it about ten times as
        // long as a whole canvas frame: with stills being traced the whole
        // time, a playing canvas showed 2.5 new pictures a second
        // (2026-12-09). So a finished frame waits for a canvas frame before
        // each pass, a bounded while. Its picture is the same, only later.
        finishedLane.beforeEachPass = { [weak self] in self?.giveWayToTheCanvas() }
    }

    /// Waits while a canvas frame is being traced, at most `atMostMS`.
    func giveWayToTheCanvas(atMostMS: Int = mostGivenWayMS) {
        let until = ContinuousClock.now + .milliseconds(atMostMS)
        while ContinuousClock.now < until {
            let busy = tracingLock.withLock { canvasFramesTracing > 0 }
            guard busy else { return }
            Thread.sleep(forTimeInterval: 0.001)
        }
    }

    /// A canvas frame starts (`true`) or finishes (`false`) being traced.
    func canvasTracing(_ starts: Bool) {
        tracingLock.withLock { canvasFramesTracing = max(0, canvasFramesTracing + (starts ? 1 : -1)) }
    }
    private var last: (key: RealLightKey, image: CIImage)?
    /// The last frame as traced, before the lens: what a focus pull on a
    /// still softens again.
    private var lastTraced: (key: RealLightKey, frames: [(frame: LightTransport.Frame, share: Double)])?

    func traced(for key: RealLightKey) -> [(frame: LightTransport.Frame, share: Double)]? {
        lock.lock()
        defer { lock.unlock() }
        return lastTraced?.key == key ? lastTraced?.frames : nil
    }

    func keep(traced frames: [(frame: LightTransport.Frame, share: Double)], for key: RealLightKey) {
        lock.lock()
        defer { lock.unlock() }
        lastTraced = (key, frames)
    }

    /// A piece's picture as the stage draws it: what it is, on what canvas,
    /// at what magnification and traced at what size.
    struct PieceKey: Hashable {
        let layers: [Layer]
        let canvas: CGSize
        let scale: CGFloat
        let size: CGSize
        /// Drawn as where its devices' screens show, not as itself.
        var screenMask = false
        /// Only the part of the canvas asked for, nil for all of it.
        var within: CGRect?
    }
    /// Pieces' pictures, kept while only the light changes, so dragging the
    /// light's angle traces again without drawing every piece again.
    private var pieces: [PieceKey: (CGImage, CGRect)] = [:]
    /// The most pieces kept.
    static let mostPieces = 48

    func piece(for key: PieceKey) -> (CGImage, CGRect)? {
        lock.lock()
        defer { lock.unlock() }
        return pieces[key]
    }

    func keep(piece: (CGImage, CGRect), for key: PieceKey) {
        lock.lock()
        defer { lock.unlock() }
        if pieces.count >= Self.mostPieces { pieces.removeAll() }
        pieces[key] = piece
    }

    func frame(for key: RealLightKey) -> CIImage? {
        lock.lock()
        defer { lock.unlock() }
        return last?.key == key ? last?.image : nil
    }

    func keep(_ image: CIImage, for key: RealLightKey) {
        lock.lock()
        defer { lock.unlock() }
        last = (key, image)
    }

    func trace(_ scene: LitScene, size: CGSize, quality: LightTransport.Quality, finished: Bool,
               pictures: [String: CGImage], meshes: [String: LitMesh] = [:],
               depths: Bool = false, givesUp: (@Sendable () -> Bool)? = nil) -> LightTransport.Frame? {
        let lane = finished ? finishedLane : canvasLane
        if !finished { canvasTracing(true) }
        lane.lock.lock()
        defer {
            lane.lock.unlock()
            if !finished { canvasTracing(false) }
        }
        // What the graphics chip was handed for this frame goes with it: an
        // export is one long job, and a moving car's triangles, 100 MB a
        // frame, were all still held at its end (119 GB, 2026-12-19).
        let frame = autoreleasepool {
            let tracer = lane.tracer()
            tracer?.givesUp = givesUp
            defer { tracer?.givesUp = nil }
            let drawn = tracer?.render(scene, size: size, quality: quality, pictures: pictures, meshes: meshes, depths: depths)
            // The document is then drawn without its real light, which looks
            // like a wrong picture rather than a lost one, so it is said.
            if drawn == nil, givesUp?() != true {
                NSLog("%@", "Real light: a \(finished ? "finished" : "canvas") frame could not be traced: "
                    + (tracer?.lastFailure ?? "there is no tracer"))
            }
            return drawn
        }
        // Under a lock of its own: `lock` is held by `letGo` while it waits
        // for this tracer, so taking it here, with the lane held, stopped both.
        if finished, let frame {
            statsLock.withLock { lastFinished = frame.stagesMS.merging(["wall": frame.wallMS]) { a, _ in a } }
        }
        return frame
    }

    /// The last finished frame's graphics-chip time by stage
    /// (`LightTransport.Frame.stagesMS`) and its tracer's wall time, for
    /// measuring where an export's time goes.
    private var lastFinished: [String: Double] = [:]
    private let statsLock = NSLock()
    var lastFinishedStagesMS: [String: Double] { statsLock.withLock { lastFinished } }

    /// Runs `body` while the finished frames' tracer is held, as a long
    /// export frame holds it. For tests.
    func holdingFinishedTracer(_ body: () -> Void) {
        finishedLane.lock.lock()
        defer { finishedLane.lock.unlock() }
        body()
    }

    /// Which solid a mesh was read for: a model file, a layer extruded
    /// with everything it was built from, or a device.
    enum MeshKey: Hashable {
        case model(UUID)
        /// A model file with its keyed parts posed, by the poses' hash.
        case posedModel(UUID, Int)
        /// A swept floor, by its size and finish.
        case sweep(Int)
        case solid(UUID, Int)
        case device(DeviceKind, DeviceFinish)
    }
    /// Meshes read, kept while their pieces are drawn. A model is read once,
    /// not every frame; the oldest goes when there are too many. Kept for
    /// every solid an edit has, not a few: the "Measured in light" reel has
    /// ten, and kept six, a playing frame asking for all ten in turn found
    /// none and built every one again, 83 ms of each moment (2026-12-09).
    private var meshes: [MeshKey: LitMesh] = [:]
    private var meshOrder: [MeshKey] = []
    /// The most meshes kept (a few megabytes each).
    static let mostMeshes = 32
    /// And the most triangles they come to, about 120 bytes each: every
    /// frame of a moving model is a mesh of its own, and 32 of a car of 277
    /// parts were 3 GB. The newest is kept however big it is.
    static let mostTriangles = 4_000_000
    var trianglesKept: Int { lock.withLock { meshes.values.reduce(0) { $0 + $1.triangleCount } } }
    /// Model files read to be posed, the last few (`LitMesh.Posable`); nil
    /// for one that cannot be.
    private var posables: [(model: UUID, posable: LitMesh.Posable?)] = []

    /// A model with its keyed parts posed. Its file is read once, unless a
    /// key reshapes it (`reshaped`), which reads it again.
    func posedMesh(of model: UUID, data: Data, fileExtension: String, poses: [UUID: ModelerPartPose],
                   reshaped: [String: PrimitiveMesh], key: Int) -> LitMesh? {
        mesh(for: .posedModel(model, key)) {
            guard reshaped.isEmpty, let posable = posable(of: model, data: data, fileExtension: fileExtension) else {
                return LitMesh.make(modelData: data, fileExtension: fileExtension, posed: poses, reshaped: reshaped)
            }
            return posable.posed(poses)
        }
    }

    private func posable(of model: UUID, data: Data, fileExtension: String) -> LitMesh.Posable? {
        if let hit = lock.withLock({ posables.first { $0.model == model } }) { return hit.posable }
        let made = LitMesh.Posable(modelData: data, fileExtension: fileExtension)
        lock.withLock {
            posables.append((model, made))
            if posables.count > 3 { posables.removeFirst() }
        }
        return made
    }

    func mesh(for key: MeshKey, make: () -> LitMesh?) -> LitMesh? {
        lock.lock()
        if let hit = meshes[key] {
            meshOrder.removeAll { $0 == key }
            meshOrder.append(key)
            lock.unlock()
            return hit
        }
        lock.unlock()
        // Read outside the lock: a big file takes a moment.
        guard let made = autoreleasepool(invoking: make) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        meshes[key] = made
        meshOrder.removeAll { $0 == key }
        meshOrder.append(key)
        var triangles = meshes.values.reduce(0) { $0 + $1.triangleCount }
        while meshOrder.count > Self.mostMeshes || (triangles > Self.mostTriangles && meshOrder.count > 1) {
            triangles -= meshes.removeValue(forKey: meshOrder.removeFirst())?.triangleCount ?? 0
        }
        return made
    }

    /// Lets go of the tracer's textures and the kept frame, under memory
    /// pressure or when every window has closed.
    func letGo() {
        lock.lock()
        defer { lock.unlock() }
        last = nil
        lastTraced = nil
        pieces.removeAll()
        meshes.removeAll()
        meshOrder.removeAll()
        posables.removeAll()
        canvasLane.letGo()
        finishedLane.letGo()
    }
}
