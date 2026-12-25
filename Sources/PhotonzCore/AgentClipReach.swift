import CoreGraphics
import Foundation

// The last reel settings an agent could not reach
// (task `every-reel-feature-photonz-already-has-is-reacha`, slice 4): how a
// recording's clicks look, the curve a picture fades on, how a speed ramp
// blends between its stops, and the camera every frame is seen through. Each
// is a typed way in to the edit the panel already makes, read back by
// read_document in the same words.

// MARK: - A clip's own settings

/// A set_clip call: the Clicks rows on a recording, the Fades curve, and the
/// Speed section's Between stops. Each field left out stays.
public struct AgentClipCall: Hashable, Sendable {
    public var layer: String
    public var clicks: Bool?
    public var clickStyle: ClickEffectStyle?
    public var clickColorHex: String?
    public var clickSize: ClickEffectSize?
    public var fadeCurve: EasingCurve?
    /// Which piece's ramp, counting from 0 in read_document's speeds. The
    /// first ramped piece when left out.
    public var piece: Int?
    public var rampBlend: SpeedRampBlend?
    /// The Keycaps rows: the shortcuts the recording kept, drawn as keys.
    public var keycaps: Bool?
    public var keycapLook: KeycapStyle?
    public var keycapPlace: KeycapPlace?
    /// A callout to pin to a spot of the recording (`FootagePin.swift`).
    public var callout: AgentCallout?

    public init(layer: String, clicks: Bool? = nil, clickStyle: ClickEffectStyle? = nil, clickColorHex: String? = nil,
                clickSize: ClickEffectSize? = nil, fadeCurve: EasingCurve? = nil, piece: Int? = nil,
                rampBlend: SpeedRampBlend? = nil) {
        self.layer = layer
        self.clicks = clicks
        self.clickStyle = clickStyle
        self.clickColorHex = clickColorHex
        self.clickSize = clickSize
        self.fadeCurve = fadeCurve
        self.piece = piece
        self.rampBlend = rampBlend
    }

    var touchesClicks: Bool { clicks != nil || clickStyle != nil || clickColorHex != nil || clickSize != nil }
    var touchesKeycaps: Bool { keycaps != nil || keycapLook != nil || keycapPlace != nil }
    var changesNothing: Bool {
        !touchesClicks && !touchesKeycaps && callout == nil && fadeCurve == nil && rampBlend == nil
    }
}

/// A callout set_clip pins to a spot of a recording: a label on a line whose
/// tip stays on the spot through zooms, camera moves and a lift.
public struct AgentCallout: Hashable, Sendable {
    public var text: String
    /// The spot, as fractions of the recording's picture from its top-left.
    public var x: Double
    public var y: Double
    /// When it comes up, on the video's clock.
    public var atMS: Int
    public var durationMS: Int?
    public var colorHex: String?
    public var chip: ChipStyle?

    public init(text: String, x: Double, y: Double, atMS: Int, durationMS: Int? = nil,
                colorHex: String? = nil, chip: ChipStyle? = nil) {
        self.text = text
        self.x = x
        self.y = y
        self.atMS = atMS
        self.durationMS = durationMS
        self.colorHex = colorHex
        self.chip = chip
    }
}

extension PhotonzDocument {

    /// A set_clip call made on this document, answering the clip's id, or why
    /// not in words. `recorded` is the recording's own clicks, which only the
    /// app can read beside the file.
    public mutating func agentSetClip(_ call: AgentClipCall, recorded: [PointerClick]?,
                                      keystrokes: [RecordedKeystroke]? = nil) -> Result<UUID, AgentToolError> {
        func fail(_ words: String) -> Result<UUID, AgentToolError> { .failure(AgentToolError("set_clip: \(words)")) }
        guard let id = UUID(uuidString: call.layer), let clip = layer(id: id) else {
            return fail("there is no layer \(call.layer). read_document lists each track's clips with their ids.")
        }
        guard clip.time != nil else { return fail("\(clip.name) is not on the timeline.") }
        var doc = self
        if call.touchesClicks {
            guard clip.movie != nil else { return fail("\(clip.name) is not a recording; clicks belong to a screen recording.") }
            if call.clicks == true, !clip.hasClicksToShow(recorded: recorded) {
                return fail("\(clip.name) kept no clicks. run_command add_click adds one at the playhead.")
            }
            doc.setClickEffect(onClip: id, recorded: recorded) { effect in
                if let on = call.clicks { effect.isOn = on }
                if let style = call.clickStyle { effect.style = style }
                if let hex = call.clickColorHex { effect.colorHex = hex }
                if let size = call.clickSize { effect.size = size }
            }
        }
        if call.touchesKeycaps {
            guard clip.movie != nil else { return fail("\(clip.name) is not a recording; keycaps belong to a screen recording.") }
            if call.keycaps == true, clip.keystrokes(recorded: keystrokes).isEmpty {
                return fail("\(clip.name) kept no shortcuts: Keep Shortcuts was off when it was recorded.")
            }
            doc.setKeycaps(onClip: id, recorded: keystrokes) { effect in
                if let on = call.keycaps { effect.isOn = on }
                if let look = call.keycapLook { effect.style = look }
                if let place = call.keycapPlace { effect.place = place }
            }
        }
        if let callout = call.callout {
            guard let movie = clip.movie else { return fail("\(clip.name) is not a recording; a callout points at a spot in one.") }
            guard (0...1).contains(callout.x), (0...1).contains(callout.y) else {
                return fail("calloutX and calloutY are fractions of the recording's picture, 0 to 1.")
            }
            let point = CGPoint(x: callout.x * movie.pixelSize.width, y: callout.y * movie.pixelSize.height)
            guard doc.addCallout(toClip: id, recordingPoint: point, atMS: callout.atMS, text: callout.text,
                                 lengthMS: callout.durationMS ?? Callout.defaultLengthMS,
                                 colorHex: callout.colorHex ?? Callout.defaultColorHex,
                                 chip: callout.chip ?? Callout.defaultChip) != nil else {
                return fail("\(clip.name) is not playing at \(AgentDocumentRead.seconds(callout.atMS)) s.")
            }
        }
        if let curve = call.fadeCurve {
            guard clip.canFadePicture, let fade = clip.pictureFade, !fade.isNone else {
                return fail("\(clip.name) has no fade to shape. run_command set_fade puts one on first.")
            }
            doc.setPictureFadeCurve(id, curve)
        }
        if let blend = call.rampBlend {
            let pieces = clip.clipPieces?.pieces ?? []
            let index = call.piece ?? pieces.firstIndex { $0.speedRamp != nil }
            guard let index, pieces.indices.contains(index) else {
                if let asked = call.piece { return fail("\(clip.name) has \(pieces.count) piece\(pieces.count == 1 ? "" : "s"); piece \(asked) is not one.") }
                return fail("\(clip.name) has no speed ramp. run_command add_speed_stop makes one with the clip picked.")
            }
            guard pieces[index].speedRamp != nil else {
                return fail("piece \(index) of \(clip.name) has no speed ramp. run_command add_speed_stop makes one.")
            }
            doc.setRampBlend(id, ofPiece: index, blend)
        }
        self = doc
        return .success(id)
    }
}

// MARK: - The camera

/// A set_camera call: the Camera section's four values, as the camera's own
/// setting or as keys at a moment, and how the camera eases and travels.
public struct AgentCameraCall: Hashable, Sendable {
    /// On the video's clock: key each value given at this moment. Left out,
    /// the values are the camera's own, unkeyed.
    public var atMS: Int?
    public var values: [MotionProperty: Double]
    /// How the keys at `atMS` ease.
    public var ease: KeyEase?
    /// The curve the camera travels on through the stretch at `atMS`.
    public var curve: EasingCurve?
    /// Put the camera back as it was, keys and all, before anything else.
    public var reset: Bool
    /// Depth of field: the depth that stays sharp, in points.
    public var focusDepth: Double?
    /// Depth of field: how much it blurs per hundred points away from the
    /// focus. Nought takes depth of field away.
    public var focusBlur: Double?
    /// A camera move written as keys in one step, from `atMS` (centred on it
    /// for a whip).
    public var move: CameraMove?
    /// How long the move takes; its standard length when nil.
    public var durationMS: Int?
    /// The shutter a camera move smears under, in degrees; 0 turns it off.
    public var shutterAngle: Double?
    /// Depth of field: hold this layer sharp, focusing on the depth it is
    /// drawn at, at `atMS` (`PhotonzDocument.focusDepth`). In place of
    /// `focusDepth`, never with it.
    public var focusOn: UUID?
    /// A focus pull: the lens holds this layer sharp at `atMS` and
    /// `focusOn` sharp `durationMS` later.
    public var pullFrom: UUID?
    /// The focus follows this layer as it moves; `stopFollowing` lets go.
    public var follow: UUID?
    public var stopFollowing = false
    /// The lens's opening and glass (`CameraLens`), never keyed.
    public var blades: Int?
    public var catsEye: Double?
    public var distortion: Double?
    public var vignette: Double?
    public var tilt: Double?
    public var tiltDirection: Double?

    /// Whether the call shapes the lens's glass.
    var shapesLens: Bool {
        blades != nil || catsEye != nil || distortion != nil || vignette != nil || tilt != nil || tiltDirection != nil
    }

    public init(atMS: Int? = nil, values: [MotionProperty: Double] = [:], ease: KeyEase? = nil,
                curve: EasingCurve? = nil, reset: Bool = false, focusDepth: Double? = nil,
                focusBlur: Double? = nil, move: CameraMove? = nil, durationMS: Int? = nil,
                shutterAngle: Double? = nil, focusOn: UUID? = nil) {
        self.focusOn = focusOn
        self.atMS = atMS
        self.values = values
        self.ease = ease
        self.curve = curve
        self.reset = reset
        self.focusDepth = focusDepth
        self.focusBlur = focusBlur
        self.move = move
        self.durationMS = durationMS
        self.shutterAngle = shutterAngle
    }

    /// set_camera's words for its values, in the panel's order.
    static let fields: [(field: String, property: MotionProperty)] = [
        ("perspective", .cameraPerspective), ("depth", .cameraDepth), ("x", .cameraX), ("y", .cameraY),
        ("zoom", .cameraZoom), ("roll", .cameraRoll), ("tip", .cameraTip), ("swing", .cameraSwing),
        ("focus", .cameraFocus), ("blur", .cameraBlur), ("bloom", .cameraBloom), ("halation", .cameraHalation),
        ("focalLength", .cameraFocalLength), ("aperture", .cameraAperture), ("focusDistance", .cameraFocusDistance),
    ]

    static func field(of property: MotionProperty) -> String {
        fields.first { $0.property == property }?.field ?? property.rawValue
    }
}

extension PhotonzDocument {

    /// A set_camera call made on this document, or why not in words.
    public mutating func agentSetCamera(_ call: AgentCameraCall) -> Result<Void, AgentToolError> {
        func fail(_ words: String) -> Result<Void, AgentToolError> { .failure(AgentToolError("set_camera: \(words)")) }
        var call = call
        var lensFocus: (UUID, Int)?
        // Focus on a layer through the lens (Focus on This): every camera
        // but one already blurring the old way, which keeps its focus depth.
        let oldFocus = call.focusBlur != nil || ((camera?.focus?.amount ?? 0) > 0 && camera?.lens?.aperture == nil)
        if let id = call.focusOn, !oldFocus {
            guard call.focusDepth == nil else { return fail("give focus or focusOn, not both.") }
            guard layer(id: id) != nil else { return fail("there is no layer \(id.uuidString) in this document.") }
            guard call.values[.cameraFocusDistance] == nil else { return fail("give focusDistance or focusOn, not both.") }
            lensFocus = (id, call.atMS ?? 0)
            call.focusOn = nil
        }
        if let from = call.pullFrom {
            guard lensFocus != nil else { return fail("pullFrom goes with focusOn: the layer the focus is pulled to.") }
            guard layer(id: from) != nil else { return fail("there is no layer \(from.uuidString) in this document.") }
            guard call.atMS != nil, let length = call.durationMS, length > 0 else {
                return fail("a focus pull needs seconds (where it starts) and duration (how long it takes).")
            }
        }
        if let id = call.focusOn {
            guard call.focusDepth == nil else { return fail("give focus or focusOn, not both.") }
            guard layer(id: id) != nil else { return fail("there is no layer \(id.uuidString) in this document.") }
            guard let depth = focusDepths(atMS: call.atMS ?? 0)[id] else {
                return fail("that layer is drawn flat on the canvas, where depth of field does not reach it: give it a depth (set_layer depth) to put it in space first.")
            }
            call.focusDepth = depth
        }
        var doc = self
        if call.reset { doc.resetCamera() }
        if let at = call.atMS {
            guard doc.hasKeyClock else { return fail("this picture has no clock to key on; leave seconds out to set the camera itself.") }
            guard at <= max(doc.documentDurationMS, doc.motionCycleLengthMS) else {
                return fail("\(AgentDocumentRead.seconds(at)) s is past the end.")
            }
        }
        var values = call.values
        // With a moment, depth of field is keyed like the camera's other
        // values; without one it is the camera's own setting, below.
        if call.atMS != nil {
            if let depth = call.focusDepth { values[.cameraFocus] = depth }
            if let blur = call.focusBlur { values[.cameraBlur] = blur }
        }
        if call.shapesLens || call.follow != nil || call.stopFollowing {
            if let id = call.follow, doc.layer(id: id) == nil { return fail("there is no layer \(id.uuidString) in this document.") }
            doc.camera = (doc.camera ?? .default).withLens { lens in
                if let v = call.blades { lens.blades = v }
                if let v = call.catsEye { lens.catsEye = v }
                if let v = call.distortion { lens.distortion = v }
                if let v = call.vignette { lens.vignette = v }
                if let v = call.tilt { lens.tilt = v }
                if let v = call.tiltDirection { lens.tiltDirection = v }
            }
            if call.stopFollowing { doc.followFocus(nil, atMS: call.atMS ?? 0) }
            if let id = call.follow { doc.followFocus(id, atMS: call.atMS ?? 0) }
        }
        if let move = call.move {
            guard let at = call.atMS else { return fail("say seconds: where the \(move.title.lowercased()) starts (a whip is centred on it).") }
            if let length = call.durationMS, length < 2 { return fail("duration is more than 0.") }
            guard doc.addCameraMove(move, atMS: at, durationMS: call.durationMS) != nil else {
                return fail("there is no room for a \(move.title.lowercased()) at \(AgentDocumentRead.seconds(at)) s.")
            }
        }
        if let angle = call.shutterAngle {
            guard angle.isFinite, MotionBlurEffect.angleRange.contains(angle) else {
                return fail("shutter is 0 to 360 degrees: 0 turns the camera's motion blur off.")
            }
            var camera = doc.camera ?? .default
            camera.shutterAngle = angle == SceneCamera.standardShutterAngle ? nil : angle
            doc.camera = camera == .default ? nil : camera
        }
        for (property, value) in values.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            guard value.isFinite else { return fail("\(AgentCameraCall.field(of: property)) needs a number.") }
            let keyed = doc.cameraKeyCount(property) > 0
            if let at = call.atMS {
                if keyed {
                    doc.setCameraValue(property, value, atDocumentTimeMS: at, ease: call.ease)
                } else {
                    var camera = doc.camera ?? .default
                    let bounded = SceneCamera.default.applying(.number(value), for: property).current(property) ?? .number(value)
                    camera.motions = (camera.motions ?? []) + [.keyed(property, atMS: at, value: bounded, ease: call.ease)]
                    doc.camera = camera
                }
            } else {
                guard !keyed else {
                    return fail("the camera's \(AgentCameraCall.field(of: property)) is keyed; give seconds to set it at a moment, or reset: true to start again.")
                }
                doc.setCameraValue(property, value, atDocumentTimeMS: 0)
            }
        }
        if let at = call.atMS, let ease = call.ease, values.isEmpty, call.move == nil {
            guard doc.easeCameraKeys(atMS: at, ease) else { return fail("the camera has no key at \(AgentDocumentRead.seconds(at)) s to ease.") }
        }
        if call.atMS == nil, call.focusDepth != nil || call.focusBlur != nil {
            guard doc.cameraKeyCount(.cameraFocus) == 0 || call.focusDepth == nil,
                  doc.cameraKeyCount(.cameraBlur) == 0 || call.focusBlur == nil else {
                return fail("the camera's depth of field is keyed; give seconds to set it at a moment, or reset: true to start again.")
            }
            guard call.focusDepth?.isFinite ?? true, call.focusBlur?.isFinite ?? true else {
                return fail("focus and blur are numbers.")
            }
            guard (call.focusBlur ?? 0) >= 0 else { return fail("blur is 0 or more: 0 takes depth of field away.") }
            doc.setCameraFocus(depth: call.focusDepth, blur: call.focusBlur)
        }
        if let (id, at) = lensFocus {
            if let from = call.pullFrom, let length = call.durationMS {
                guard doc.pullFocus(from: from, to: id, atMS: at, durationMS: length) != nil else {
                    return fail("could not pull focus between those layers.")
                }
            } else {
                doc.focusLens(on: id, atMS: at, keyed: call.atMS != nil)
            }
            // An aperture given in the same call is the person's word over
            // the one Focus on This opened to.
            if let n = call.values[.cameraAperture] { doc.setCameraValue(.cameraAperture, n, atDocumentTimeMS: at) }
        }
        if let curve = call.curve {
            guard let at = call.atMS else { return fail("say seconds: the curve shapes the camera's move at that moment.") }
            guard doc.cameraHasStretch(atDocumentTimeMS: at) else {
                return fail("the camera does not move at \(AgentDocumentRead.seconds(at)) s; key it at two moments first.")
            }
            doc.curveCameraStretch(atDocumentTimeMS: at, curve)
        }
        self = doc
        return .success(())
    }
}

// MARK: - The tools

extension AgentTools {

    static let clipReachTools: [AgentTool] = [
        AgentTool(
            name: "set_clip",
            description: "Set what a clip on a video's timeline does, as its panel rows do: a screen recording's click effect (Clicks, Style, Color, Size), its keycaps (the shortcuts it kept, drawn as keys), a callout pinned to a spot of it, the curve its picture fades run on, and how a speed ramp blends between its stops. Every field left out stays. read_document gives each back on the clip. One undo step.",
            inputSchema: schema([
                "document": ["type": "string", "description": "The video's id from list_documents, such as d2. Left out: the one you last made or opened, else the one in front."],
                "layer": ["type": "string", "description": "The clip's layer id from read_document's tracks."],
                "clicks": ["type": "boolean", "description": "A recording: true draws an effect at every click it kept, false stops."],
                "clickStyle": ["type": "string", "enum": .array(ClickEffectStyle.allCases.map { .string($0.rawValue) }),
                               "description": "How each click looks: a ring that spreads, a dot that pulses, or a spotlight that dims the rest."],
                "clickColor": ["type": "string", "description": "The ring's or dot's colour, #RRGGBB."],
                "clickSize": ["type": "string", "enum": .array(ClickEffectSize.allCases.map { .string($0.rawValue) }),
                              "description": "How big each click's effect is."],
                "keycaps": ["type": "boolean", "description": "A recording made with Keep Shortcuts: true shows each shortcut pressed as keycaps over it (never typed text), false stops."],
                "keycapLook": ["type": "string", "enum": .array(KeycapStyle.allCases.map { .string($0.rawValue) }),
                               "description": "The keycaps' look: dark keys with white marks, or light keys with dark marks."],
                "keycapPlace": ["type": "string", "enum": .array(KeycapPlace.allCases.map { .string($0.rawValue) }),
                                "description": "Where the keycaps sit: auto keeps them out of the way of the clicks, else along the bottom or the top."],
                "callout": ["type": "string", "description": "A recording: add a callout with these words, a label on a line whose tip stays on a spot of the recording through zooms, camera moves and a lift. Its own layer, an arrow with a label (set_layer restyles it). Give calloutX, calloutY and calloutSeconds."],
                "calloutX": ["type": "number", "minimum": 0, "maximum": 1, "description": "The callout's spot across the recording's picture, 0 left to 1 right (a click's x over the recording's width)."],
                "calloutY": ["type": "number", "minimum": 0, "maximum": 1, "description": "The callout's spot down the recording's picture, 0 top to 1 bottom."],
                "calloutSeconds": ["type": "number", "minimum": 0, "description": "When the callout comes up, on the video's clock."],
                "calloutDuration": ["type": "number", "exclusiveMinimum": 0, "description": "How long it stays up, in seconds: 2.5 when left out."],
                "calloutColor": ["type": "string", "description": "The callout's line and label colour, #RRGGBB: the accent blue when left out."],
                "calloutChip": ["type": "string", "enum": .array(ChipStyle.allCases.map { .string($0.rawValue) }),
                                "description": "The chip the callout's label wears, one of the arrow label's styles: solid when left out."],
                "fadeCurve": ["type": "string", "description": .string("How its fades in and out (run_command set_fade) rise and fall: \(AgentKeyCurve.words).")],
                "rampBlend": ["type": "string", "enum": .array(SpeedRampBlend.allCases.map { .string($0.rawValue) }),
                              "description": "A speed ramp (run_command add_speed_stop): ramp eases from one stop's speed to the next, hold jumps."],
                "piece": ["type": "integer", "minimum": 0, "description": "Which piece's ramp, counting from 0 in read_document's speeds. The first ramped piece when left out."],
            ], required: ["layer"])),
        AgentTool(
            name: "set_camera",
            description: "The one camera every frame is seen through: a real lens (focalLength mm, aperture f-number, focusDistance m, focusOn a layer), depth pushes in, x and y slide, zoom, roll, tip, swing. Its own setting, or keys at seconds so it travels. move keys a whole move in one step: drift, push, whip, orbit, dolly zoom, shake. Fast moves smear. read_document gives it back under camera. One undo step.",
            inputSchema: schema([
                "document": ["type": "string", "description": "The document's id from list_documents, such as d2. Left out: the one you last made or opened, else the one in front."],
                "seconds": ["type": "number", "minimum": 0, "description": "Key each value given at this moment, on the video's clock. Left out, they are the camera's own, unkeyed."],
                "focalLength": ["type": "number", "minimum": 12, "maximum": 200, "description": "The lens in millimetres on a full frame camera: 14 to 24 wide (space, drama, near things loom), 35 to 50 natural, 85 to 135 long (a product or a face, flat and calm, the background melts). The canvas stays framed, the camera stepping back for a long lens, so changing it changes the depth, not the size. With seconds, a key: keyed against depth it is a dolly zoom."],
                "aperture": ["type": "number", "minimum": 0, "maximum": 22, "description": "The lens's f-number: 1.4 to 2.8 wide open, what is off the focus melts; 8 to 16 nearly everything sharp. 0 closes the lens to a pinhole (nothing blurs). Traced through the glass under a real light. With seconds, a key."],
                "focusDistance": ["type": "number", "minimum": 0, "description": "How far from the camera the lens holds sharp, in metres (read_document gives each layer's focusDistance). 0 is the canvas. With seconds, a key, so focus can rack."],
                "pullFrom": ["type": "string", "description": "A focus pull in one step: with focusOn, seconds and duration, the focus starts on this layer at seconds and lands on focusOn's layer duration later."],
                "follow": ["type": "string", "description": "A layer id the focus follows wherever it moves, read every frame; none lets go."],
                "blades": ["type": "number", "minimum": 0, "maximum": 12, "description": "How many blades close the aperture: 0 round bokeh, 5 to 9 the polygon a real lens draws round out of focus lights."],
                "catsEye": ["type": "number", "minimum": 0, "maximum": 1, "description": "How far out of focus lights are squeezed toward the frame's edge, as a fast lens wide open does: 0 none, 1 strong."],
                "distortion": ["type": "number", "minimum": -1, "maximum": 1, "description": "Straight lines bending toward the edges under a real light: negative barrel (a wide lens), positive pincushion, 0 none."],
                "vignette": ["type": "number", "minimum": 0, "maximum": 1, "description": "The lens darkening toward the corners under a real light, 0 to 1."],
                "tilt": ["type": "number", "minimum": -80, "maximum": 80, "description": "Tilt-shift under a real light: the plane held sharp tipped by this many degrees about the frame's middle, so a band stays sharp and the rest falls soft (the miniature look, 50 to 70). 0 square on."],
                "tiltDirection": ["type": "number", "description": "Which way the tilt tips, in degrees on the screen: 0 top to bottom, 90 side to side."],
                "perspective": ["type": "number", "minimum": 0, "maximum": 150, "description": "The angle of view in degrees: 45 as standard, wider is stronger, 0 none. focalLength says the same in millimetres."],
                "depth": ["type": "number", "description": "How far the camera is pushed in, in points: positive is closer, so everything is bigger."],
                "x": ["type": "number", "description": "Where the camera has moved across, in points: right moves the picture left."],
                "y": ["type": "number", "description": "Where the camera has moved down, in points: down moves the picture up."],
                "ease": ["type": "string", "enum": .array(KeyEase.allCases.filter { $0 != .bezier }.map { .string($0.rawValue) }),
                         "description": "How the keys at seconds ease, as a key's right-click menu offers. autoBezier keeps the move going through the key without stopping or turning a corner: key a drift at a few moments with it and it glides on one path."],
                "curve": ["type": "string", "description": .string("With seconds: the curve the camera travels on through its move there: \(AgentKeyCurve.words).")],
                "reset": ["type": "boolean", "description": "true puts the camera back as standard, keys and all, before anything else in the call."],
                "zoom": ["type": "number", "minimum": 5, "description": "The lens's zoom as a percent: 100 as standard, 110 grows the frame a tenth about its middle without changing the perspective (depth pushes in instead)."],
                "roll": ["type": "number", "description": "How far the camera rolls, in degrees: positive turns the picture clockwise."],
                "tip": ["type": "number", "minimum": -85, "maximum": 85, "description": "How far the camera tips over the middle of the frame, in degrees: positive looks down from above."],
                "swing": ["type": "number", "minimum": -85, "maximum": 85, "description": "How far the camera swings round the middle of the frame, in degrees: positive goes round to the right. Keyed, an orbit."],
                "focus": ["type": "number", "description": "Depth of field: the depth that stays sharp, in points: a layer's focusDepth in read_document (inside a grown group more than its set_layer depth). Things further from it blur, a turned layer more toward its far edge. With seconds, a key, so focus can rack."],
                "focusOn": ["type": "string", "description": "Focus on this: a layer id the lens holds sharp at seconds, opening the aperture until what stands half a metre in front of it or behind it is plainly soft, so the eye goes there. With pullFrom and duration, a focus pull onto it. (A camera already blurring with blur keeps that, focusing on the layer's depth.)"],
                "blur": ["type": "number", "minimum": 0, "description": "Depth of field: how much things blur per 100 points away from the focus, in points. 0 takes depth of field away. With seconds, a key."],
                "bloom": ["type": "number", "minimum": 0, "maximum": 100, "description": "A soft glow the lens spreads round the brightest parts of the frame (white words, light, highlights on a dark set), as a percent: 0 none, 40 a launch-film glow, 100 dreamy. With seconds, a key, so a glow can swell on a beat."],
                "halation": ["type": "number", "minimum": 0, "maximum": 100, "description": "Film's warm red fringe round bright edges, as a percent: 0 none, 30 a filmic touch. With seconds, a key."],
                "move": ["type": "string", "enum": .array(CameraMove.allCases.map { .string($0.rawValue) }),
                         "description": "With seconds: a whole camera move written as keys from that moment, starting where the camera already is. drift creeps 1.5% across and 2% in at a steady speed (4 s), pushIn and pullOut move the camera 15% nearer or further (1.5 s), whipLeft/Right/Up/Down send the picture half a frame off and bring it back from the other side, centred on seconds so it lies across a cut (0.25 s, smeared by the shutter), orbit swings 20 degrees round the middle (4 s), shake jolts and dies away (0.4 s)."],
                "duration": ["type": "number", "exclusiveMinimum": 0, "description": "With move: how long it takes, in seconds. Its standard length when left out."],
                "shutter": ["type": "number", "minimum": 0, "maximum": 360, "description": "How much of each frame the shutter is open over a camera move, in degrees: 180 as standard (film), 0 turns the camera's motion blur off."],
            ])),
    ]

    static let clipReachToolNames: Set<String> = Set(clipReachTools.map(\.name))

    static func clipReachRequest(_ name: String, _ args: [String: AgentJSON],
                                 document: String?) -> Result<AgentRequest, AgentToolError> {
        func fail(_ words: String) -> Result<AgentRequest, AgentToolError> { .failure(AgentToolError("\(name): \(words)")) }
        func curve(_ field: String) -> Result<EasingCurve?, AgentToolError> {
            guard let word = args[field]?.stringValue else { return .success(nil) }
            guard let named = AgentKeyCurve.curve(named: word) else {
                return .failure(AgentToolError("\(name): there is no curve called \(word). The curves are \(AgentKeyCurve.words)."))
            }
            return .success(named)
        }
        switch name {
        case "set_clip":
            guard let layer = args["layer"]?.stringValue else { return fail("say which clip: layer.") }
            var call = AgentClipCall(layer: layer, clicks: args["clicks"]?.boolValue, piece: args["piece"]?.intValue)
            if let word = args["clickStyle"]?.stringValue {
                guard let style = ClickEffectStyle(rawValue: word.lowercased()) else { return fail("clickStyle is ripple, pulse or spotlight.") }
                call.clickStyle = style
            }
            if let said = args["clickColor"]?.stringValue {
                guard case .hex(let hex)? = AgentInk(said) else { return fail("clickColor is \(said); give a colour as #RRGGBB.") }
                call.clickColorHex = hex.uppercased()
            }
            if let word = args["clickSize"]?.stringValue {
                guard let size = ClickEffectSize(rawValue: word.lowercased()) else { return fail("clickSize is small, medium or large.") }
                call.clickSize = size
            }
            switch curve("fadeCurve") {
            case .failure(let error): return .failure(error)
            case .success(let named): call.fadeCurve = named
            }
            if let word = args["rampBlend"]?.stringValue {
                guard let blend = SpeedRampBlend(rawValue: word.lowercased()) else { return fail("rampBlend is ramp or hold.") }
                call.rampBlend = blend
            }
            if let on = args["keycaps"]?.boolValue { call.keycaps = on }
            if let word = args["keycapLook"]?.stringValue {
                guard let look = KeycapStyle(rawValue: word.lowercased()) else { return fail("keycapLook is dark or light.") }
                call.keycapLook = look
            }
            if let word = args["keycapPlace"]?.stringValue {
                guard let place = KeycapPlace(rawValue: word.lowercased()) else { return fail("keycapPlace is auto, bottom or top.") }
                call.keycapPlace = place
            }
            if let text = args["callout"]?.stringValue {
                guard let x = args["calloutX"]?.doubleValue, let y = args["calloutY"]?.doubleValue,
                      let at = args["calloutSeconds"]?.doubleValue else {
                    return fail("a callout needs calloutX, calloutY (fractions of the recording) and calloutSeconds.")
                }
                var callout = AgentCallout(text: text, x: x, y: y, atMS: Int((at * 1000).rounded()),
                                           durationMS: args["calloutDuration"]?.doubleValue.map { Int(($0 * 1000).rounded()) })
                if let said = args["calloutColor"]?.stringValue {
                    guard case .hex(let hex)? = AgentInk(said) else { return fail("calloutColor is \(said); give a colour as #RRGGBB.") }
                    callout.colorHex = hex.uppercased()
                }
                if let word = args["calloutChip"]?.stringValue {
                    guard let chip = ChipStyle(rawValue: word) else {
                        return fail("calloutChip is \(ChipStyle.allCases.map(\.rawValue).joined(separator: ", ")).")
                    }
                    callout.chip = chip
                }
                call.callout = callout
            }
            guard !call.changesNothing else {
                return fail("say clicks, clickStyle, clickColor, clickSize, keycaps, keycapLook, keycapPlace, callout, fadeCurve or rampBlend.")
            }
            return .success(.setClip(document: document, call: call))
        case "set_camera":
            var call = AgentCameraCall(atMS: args["seconds"]?.doubleValue.map { Int(($0 * 1000).rounded()) },
                                       reset: args["reset"]?.boolValue ?? false,
                                       focusDepth: args["focus"]?.doubleValue, focusBlur: args["blur"]?.doubleValue,
                                       durationMS: args["duration"]?.doubleValue.map { Int(($0 * 1000).rounded()) },
                                       shutterAngle: args["shutter"]?.doubleValue)
            if let blur = call.focusBlur, !(blur >= 0) { return fail("blur is 0 or more: 0 takes depth of field away.") }
            if let said = args["focusOn"]?.stringValue {
                guard let id = UUID(uuidString: said) else { return fail("focusOn is a layer id from read_document.") }
                guard call.focusDepth == nil else { return fail("give focus or focusOn, not both.") }
                call.focusOn = id
            }
            if let said = args["pullFrom"]?.stringValue {
                guard let id = UUID(uuidString: said) else { return fail("pullFrom is a layer id from read_document.") }
                call.pullFrom = id
            }
            if let said = args["follow"]?.stringValue {
                if said.isEmpty || said == "none" {
                    call.stopFollowing = true
                } else {
                    guard let id = UUID(uuidString: said) else { return fail("follow is a layer id from read_document, or none.") }
                    call.follow = id
                }
            }
            if let v = args["blades"]?.doubleValue {
                guard v.isFinite, v == 0 || (3...12).contains(v) else { return fail("blades is 0 (round) or 3 to 12.") }
                call.blades = Int(v.rounded())
            }
            call.catsEye = args["catsEye"]?.doubleValue
            call.distortion = args["distortion"]?.doubleValue
            call.vignette = args["vignette"]?.doubleValue
            call.tilt = args["tilt"]?.doubleValue
            call.tiltDirection = args["tiltDirection"]?.doubleValue
            for (field, property) in AgentCameraCall.fields where property != .cameraFocus && property != .cameraBlur {
                if let value = args[field]?.doubleValue { call.values[property] = value }
            }
            if let word = args["move"]?.stringValue {
                guard let move = CameraMove(rawValue: word) else {
                    return fail("move is \(CameraMove.allCases.map(\.rawValue).joined(separator: ", ")).")
                }
                call.move = move
            }
            if call.durationMS != nil, call.move == nil, call.pullFrom == nil { return fail("duration goes with move or pullFrom.") }
            if let word = args["ease"]?.stringValue {
                guard let ease = KeyEase(rawValue: word), ease != .bezier else {
                    return fail("ease is linear, easeIn, easeOut, easeInAndOut, autoBezier or hold.")
                }
                call.ease = ease
            }
            switch curve("curve") {
            case .failure(let error): return .failure(error)
            case .success(let named): call.curve = named
            }
            guard !call.values.isEmpty || call.ease != nil || call.curve != nil || call.reset
                    || call.focusDepth != nil || call.focusBlur != nil || call.focusOn != nil || call.move != nil
                    || call.shutterAngle != nil || call.shapesLens || call.follow != nil || call.stopFollowing else {
                return fail("say focalLength, aperture, focusDistance, focusOn, perspective, depth, x, y, zoom, roll, tip, swing, focus, blur, bloom, halation, move, shutter, ease, curve or reset.")
            }
            if call.ease != nil, call.atMS == nil { return fail("say seconds: ease shapes the keys at that moment.") }
            return .success(.setCamera(document: document, call: call))
        default:
            return .failure(AgentToolError("There is no tool called \(name).", isUnknownTool: true))
        }
    }
}

// MARK: - Read back

extension AgentDocumentRead {

    /// A recording's click effect, in set_clip's words.
    public struct ClicksRead: Codable, Hashable, Sendable {
        public var on: Bool
        public var style: String
        public var color: String?
        public var size: String
    }

    /// A recording's keycaps, in set_clip's words.
    public struct KeycapsRead: Codable, Hashable, Sendable {
        public var on: Bool
        public var look: String
        public var place: String
        public var shortcuts: Int
    }

    public static func keycaps(of layer: PhotonzCore.Layer) -> KeycapsRead? {
        guard layer.movie != nil, let effect = layer.keycaps else { return nil }
        return KeycapsRead(on: effect.isOn, look: effect.style.rawValue, place: effect.place.rawValue,
                           shortcuts: effect.recorded?.count ?? 0)
    }

    static func clicks(of layer: PhotonzCore.Layer) -> ClicksRead? {
        guard layer.movie != nil, let effect = layer.clickEffect else { return nil }
        return ClicksRead(on: effect.isOn, style: effect.style.rawValue,
                          color: effect.style.takesAColour ? effect.colorHex : nil, size: effect.size.rawValue)
    }

    /// The camera, when it is not standard: its values now and its keys.
    public struct CameraRead: Codable, Hashable, Sendable {
        public var perspective: Double
        public var depth: Double
        public var x: Double
        public var y: Double
        /// The lens's zoom as a percent, where it is not 100.
        public var zoom: Double?
        /// Roll, tip and swing in degrees, where they are not nought.
        public var roll: Double?
        public var tip: Double?
        public var swing: Double?
        /// The shutter a camera move smears under, where it is not 180.
        public var shutter: Double?
        /// Depth of field: the depth that stays sharp, where it is on.
        public var focus: Double?
        /// Depth of field: blur per hundred points from the focus.
        public var blur: Double?
        /// What the lens does to the brightest parts, as percents, where
        /// they are on.
        public var bloom: Double?
        public var halation: Double?
        /// Each keyed value, in set_camera's words, its keys on the video's clock.
        public var keyed: [CameraKeyed]?
        /// The lens, where one is on: millimetres, f-number (nil: a
        /// pinhole), metres held sharp, the layer followed, and its glass.
        public var focalLength: Double?
        public var aperture: Double?
        public var focusDistance: Double?
        public var follow: String?
        public var blades: Int?
        public var catsEye: Double?
        public var distortion: Double?
        public var vignette: Double?
        public var tilt: Double?
        /// The one-take flight through stops, where the camera flies one
        /// (fly_camera): it sets x, y, depth, tip, swing and roll.
        public var flight: FlightRead?
    }

    public struct CameraKeyed: Codable, Hashable, Sendable {
        public var value: String
        public var keys: [CameraKey]
    }

    public struct CameraKey: Codable, Hashable, Sendable {
        public var seconds: Double
        public var value: Double
        /// How it eases, where somebody chose.
        public var ease: String?
        /// The run leaving this key. The last key has none.
        public var curve: String?
    }

    public static func camera(of document: PhotonzDocument, atMS ms: Int) -> CameraRead? {
        guard document.hasCameraChanges else { return nil }
        func value(_ property: MotionProperty) -> Double { tidy(document.cameraValue(property, atDocumentTimeMS: ms) ?? 0) }
        let keyed = (document.camera?.motions ?? []).filter(\.property.isCamera).map { motion in
            CameraKeyed(value: AgentCameraCall.field(of: motion.property), keys: motion.keyframes.indices.map { index in
                let frame = motion.keyframes[index]
                var number: Double = 0
                if case .number(let n) = frame.value { number = tidy(n) }
                return CameraKey(seconds: seconds(frame.atMS), value: number, ease: frame.ease?.rawValue,
                                 curve: motion.stretchCurve(index).map(AgentKeyCurve.word))
            })
        }
        func unless(_ property: MotionProperty, _ standard: Double) -> Double? {
            let now = value(property)
            return now == standard ? nil : now
        }
        let blur = value(.cameraBlur)
        let glows = document.camera?.glows ?? false
        let focused = document.camera?.focus != nil || blur != 0 || document.cameraKeyCount(.cameraFocus) > 0
        var read = CameraRead(perspective: value(.cameraPerspective), depth: value(.cameraDepth),
                              x: value(.cameraX), y: value(.cameraY),
                              zoom: unless(.cameraZoom, 100), roll: unless(.cameraRoll, 0),
                              tip: unless(.cameraTip, 0), swing: unless(.cameraSwing, 0),
                              shutter: document.camera?.shutterAngle.map(tidy),
                              focus: focused ? value(.cameraFocus) : nil, blur: focused ? blur : nil,
                              bloom: glows ? value(.cameraBloom) : nil, halation: glows ? value(.cameraHalation) : nil,
                              keyed: keyed.isEmpty ? nil : keyed)
        if let lens = document.camera?.lens {
            read.focalLength = tidy(value(.cameraFocalLength))
            read.aperture = value(.cameraAperture) > 0 ? value(.cameraAperture) : nil
            read.focusDistance = value(.cameraFocusDistance)
            read.follow = lens.follow?.uuidString
            read.blades = lens.blades == 0 ? nil : lens.blades
            read.catsEye = lens.catsEye == 0 ? nil : tidy(lens.catsEye)
            read.distortion = lens.distortion == 0 ? nil : tidy(lens.distortion)
            read.vignette = lens.vignette == 0 ? nil : tidy(lens.vignette)
            read.tilt = lens.tilt == 0 ? nil : tidy(lens.tilt)
        }
        read.flight = flight(of: document)
        return read
    }
}

extension AgentDocumentRead {
    /// What set_clip answers with: the clip's clicks, fades and speeds as
    /// read_document gives them.
    public static func clipRead(of layer: PhotonzCore.Layer) -> (clicks: ClicksRead?, fade: Fade?, speeds: [Piece]?) {
        (clicks(of: layer), fade(of: layer), speeds(of: layer))
    }
}

extension AgentDocumentRead {
    /// The camera as set_camera answers it: standard when it has not moved.
    public static func cameraAnswer(of document: PhotonzDocument, atMS ms: Int) -> CameraRead {
        camera(of: document, atMS: ms) ?? CameraRead(perspective: SceneCamera.defaultPerspective, depth: 0, x: 0, y: 0)
    }
}

// MARK: - Masks and keys

/// A set_mask call: the Compositing section's Masked by and Key rows.
public struct AgentMaskCall: Hashable, Sendable {
    public struct Key: Hashable, Sendable {
        public var colorHex: String?
        public var tolerance: Double?
        public var softness: Double?
        public var spill: Double?
        public var on: Bool?

        public init(colorHex: String? = nil, tolerance: Double? = nil, softness: Double? = nil,
                    spill: Double? = nil, on: Bool? = nil) {
            self.colorHex = colorHex
            self.tolerance = tolerance
            self.softness = softness
            self.spill = spill
            self.on = on
        }
    }

    public var layer: String
    /// `.some(nil)` takes the mask away.
    public var maskedBy: LayerMatte??
    public var key: AgentSoundChange.Row<Key>?

    public init(layer: String, maskedBy: LayerMatte?? = nil, key: AgentSoundChange.Row<Key>? = nil) {
        self.layer = layer
        self.maskedBy = maskedBy
        self.key = key
    }
}

extension PhotonzDocument {

    /// A set_mask call made on this document, answering the layer's id, or why not.
    public mutating func agentSetMask(_ call: AgentMaskCall) -> Result<UUID, AgentToolError> {
        func fail(_ words: String) -> Result<UUID, AgentToolError> { .failure(AgentToolError("set_mask: \(words)")) }
        guard let id = UUID(uuidString: call.layer), let layer = layer(id: id) else {
            return fail("there is no layer \(call.layer). read_document lists the layer ids.")
        }
        guard !layer.isLocked else { return fail("\(layer.name) is locked.") }
        var style = layer.style
        if let matte = call.maskedBy {
            if matte != nil, siblings(of: id).map({ $0.index == 0 }) ?? true {
                return fail("\(layer.name) has nothing under it to be cut to; put the shape or words it should take below it in the same group or track first.")
            }
            style.matte = matte
        }
        switch call.key {
        case .remove?: style.key = nil
        case .set(let asked)?:
            for (name, value) in [("tolerance", asked.tolerance), ("softness", asked.softness), ("spill", asked.spill)] {
                if let value, !(0...100).contains(value) { return fail("key \(name) goes from 0 to 100.") }
            }
            guard var key = style.key ?? asked.colorHex.map({ ChromaKey(colorHex: $0) }) else {
                return fail("a new key needs the colour to take out, such as #00B140 for a green screen.")
            }
            if let hex = asked.colorHex { key.colorHex = hex }
            if let value = asked.tolerance { key.tolerance = value / 100 }
            if let value = asked.softness { key.softness = value / 100 }
            if let value = asked.spill { key.spill = value / 100 }
            key.isOn = asked.on ?? true
            style.key = key
        case nil: break
        }
        updateLayer(id: id) { $0.style = style }
        return .success(id)
    }
}

extension AgentTools {

    static let maskTools: [AgentTool] = [
        AgentTool(
            name: "set_mask",
            description: "Cut a layer to the one under it, as the Compositing section's Masked by does (Photoshop's clipping mask: footage inside big words), or key a colour out of it (a green screen). read_document gives both back on the layer. One undo step.",
            inputSchema: schema([
                "document": ["type": "string", "description": "The document's id from list_documents, such as d1. Left out: the one you last made or opened, else the one in front."],
                "layer": ["type": "string", "description": "The layer's id from read_document."],
                "maskedBy": ["type": "string", "enum": .array((LayerMatte.allCases.map(\.rawValue) + ["none"]).map { .string($0) }),
                             "description": "shape shows it only where the layer under it is solid; brightness where that layer is light; none takes the mask away. The layer under it stops drawing on its own."],
                "key": ["description": "A colour keyed out, false to take the key away.",
                        "anyOf": [["type": "boolean"], ["type": "object", "properties": [
                            "color": ["type": "string", "description": "The colour taken out, #RRGGBB. Needed for a new key."],
                            "tolerance": ["type": "number", "minimum": 0, "maximum": 100, "description": "How much round that colour goes too, in percent: 18 to start."],
                            "softness": ["type": "number", "minimum": 0, "maximum": 100, "description": "How gently the edge fades, in percent: 10 to start."],
                            "spill": ["type": "number", "minimum": 0, "maximum": 100, "description": "How much of the colour is pulled back out of what is left (a green rim off a shoulder), in percent: 60 to start."],
                            "on": ["type": "boolean", "description": "false stops it and keeps its settings."],
                        ], "additionalProperties": false]]],
            ], required: ["layer"])),
    ]

    static let maskToolNames: Set<String> = Set(maskTools.map(\.name))

    static func maskRequest(_ name: String, _ args: [String: AgentJSON],
                            document: String?) -> Result<AgentRequest, AgentToolError> {
        func fail(_ words: String) -> Result<AgentRequest, AgentToolError> { .failure(AgentToolError("\(name): \(words)")) }
        guard let layer = args["layer"]?.stringValue else { return fail("say which layer: layer.") }
        var call = AgentMaskCall(layer: layer)
        if let word = args["maskedBy"]?.stringValue {
            if word.lowercased() == "none" { call.maskedBy = .some(nil) }
            else if let matte = LayerMatte(rawValue: word.lowercased()) { call.maskedBy = .some(matte) }
            else { return fail("maskedBy is shape, brightness or none.") }
        }
        if let key = args["key"] {
            if key.boolValue == false { call.key = .remove } else {
                var asked = AgentMaskCall.Key(tolerance: key["tolerance"]?.doubleValue, softness: key["softness"]?.doubleValue,
                                              spill: key["spill"]?.doubleValue, on: key["on"]?.boolValue)
                if let said = key["color"]?.stringValue {
                    guard case .hex(let hex)? = AgentInk(said) else { return fail("key color is \(said); give a colour as #RRGGBB.") }
                    asked.colorHex = hex.uppercased()
                }
                call.key = .set(asked)
            }
        }
        guard call.maskedBy != nil || call.key != nil else { return fail("say maskedBy or key.") }
        return .success(.setMask(document: document, call: call))
    }
}

extension AgentDocumentRead {

    public struct KeyRead: Codable, Hashable, Sendable {
        public var color: String
        public var tolerance: Double
        public var softness: Double
        public var spill: Double
        public var on: Bool?
    }

    static func key(of layer: PhotonzCore.Layer) -> KeyRead? {
        guard let key = layer.style.key else { return nil }
        return KeyRead(color: key.colorHex, tolerance: tidy(key.tolerance * 100), softness: tidy(key.softness * 100),
                       spill: tidy(key.spill * 100), on: key.isOn ? nil : false)
    }
}
