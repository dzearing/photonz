import CoreGraphics
import Foundation

// A screen recording framed like a product film (task
// `screen-recordings-sit-on-a-designed-backdrop-no`).
//
// A Mac screen is 16:10 and a video is 16:9, so a recording laid in a video
// sits between black bars. Launch films never show that: the app sits on a
// soft gradient or a blurred copy of itself, as a card with rounded corners
// and a deep shadow, a little smaller than the frame, sometimes tilting and
// drifting slowly. Screen Studio and FocuSee made that the expected look for a
// screen recording.
//
// It is made of things the app already has, so a person can take any part of
// it further by hand:
//
// * **the card** is the clip's own frame, corners and shadows, and for the
//   floating look two slow keys on its tip and swing (`LayerMotion`);
// * **the backdrop** is an ordinary rectangle on a track of its own under the
//   picture ("Backdrop"), filling the frame for the whole edit, painted with a
//   drifting mesh or a live look (`Paint`). The blurred look also draws a
//   soft, dimmed copy of every framed recording over it at the moment, worked
//   out with the rest of the drawn document (`withBlurredBackdropsShown`), so
//   trimming or cutting a clip never leaves its copy behind.
//
// A zoom on a framed recording (`ClipZoom`) zooms the picture inside the card
// with the card staying put. A person may choose instead to have the card grow
// to fill the frame while the zoom holds (`FramingChoices.zoomFillsFrame`,
// `cardGrown`), eased on the zoom's own curve, as Screen Studio's zoom takes
// the padding away.

/// One of the ready made ways a recording is framed.
public enum FramingLook: String, CaseIterable, Hashable, Codable, Sendable {
    case cleanLight
    case deepDark
    case aurora
    case blurred
    case floating

    public var title: String {
        switch self {
        case .cleanLight: "Clean Light"
        case .deepDark: "Deep Dark"
        case .aurora: "Aurora"
        case .blurred: "Blurred"
        case .floating: "Floating 3D"
        }
    }

    /// A word an agent may say for it: its raw value, its title, or the
    /// title without spaces, in any case.
    public static func named(_ word: String) -> FramingLook? {
        let squeezed = word.lowercased().filter { $0.isLetter || $0.isNumber }
        return allCases.first {
            $0.rawValue.lowercased() == squeezed || $0.title.lowercased().filter { $0.isLetter || $0.isNumber } == squeezed
        }
    }

    /// A look a later build no longer offers opens as Clean Light rather than
    /// failing the whole document.
    public init(from decoder: any Decoder) throws {
        let word = try decoder.singleValueContainer().decode(String.self)
        self = FramingLook(rawValue: word) ?? .cleanLight
    }

    /// How much of the frame is left round the card on each side, as a share
    /// of the frame's width and height. About a twelfth: the card reads as
    /// the subject and the backdrop as a setting, not a border.
    public var inset: CGFloat {
        switch self {
        case .cleanLight, .deepDark: 0.08
        case .aurora: 0.09
        case .blurred: 0.07
        // A card that tilts reaches further toward the viewer on one side,
        // so it starts a little smaller.
        case .floating: 0.12
        }
    }

    /// The insets a person may choose: none at all (the card as big as fits)
    /// to a quarter of the frame each side, past which the card is too small
    /// to read.
    public static let insets: ClosedRange<Double> = 0...0.25

    /// The shadows the card throws, nearest first: a tight contact shadow
    /// and a wide soft lift, scaled to the card so a small card is not
    /// drowned in its own shadow.
    public func shadows(for card: CGRect) -> [ShadowStyle] {
        let size = max(1, min(card.width, card.height))
        let (lift, contact): (Double, Double) = switch self {
        case .cleanLight: (0.22, 0.14)
        case .floating: (0.3, 0.16)
        case .deepDark, .aurora, .blurred: (0.55, 0.35)
        }
        return [
            ShadowStyle(radius: (size * 0.012).rounded(), offset: CGSize(width: 0, height: (size * 0.004).rounded()),
                        opacity: contact),
            ShadowStyle(radius: (size * 0.07).rounded(), offset: CGSize(width: 0, height: (size * 0.035).rounded()),
                        opacity: lift),
        ]
    }

    /// What the backdrop is painted. Every one moves slowly, so the frame is
    /// never a still picture behind a moving one.
    public var backdropPaint: Paint {
        switch self {
        case .cleanLight:
            Paint(hex: "#EEF1FB", kind: .mesh,
                  stops: Self.stops(["#F3F1FF", "#DDE9FF", "#FBE4EE", "#E6F6F1"]), angle: 140, drift: 12)
        case .deepDark:
            Paint(hex: "#0B0D17", kind: .mesh,
                  stops: Self.stops(["#0B0D17", "#1C1E4A", "#2A1640", "#0E2233"]), angle: 200, drift: 12)
        case .aurora:
            Paint(hex: "#070A18", kind: .live,
                  stops: Self.stops(["#070A18", "#2EC4B6", "#7B5CFF", "#FF6FB5"]),
                  live: LiveBackdrop(look: .aurora, speed: 45, strength: 85))
        case .blurred:
            // Under the blurred copy: only seen where the copy does not reach.
            Paint(hex: "#101114")
        case .floating:
            Paint(hex: "#E9E4F7", kind: .mesh,
                  stops: Self.stops(["#E9E4F7", "#CFE0FF", "#FFD9E6", "#D9F1FF"]), angle: 30, drift: 14)
        }
    }

    static func stops(_ hexes: [String]) -> [GradientStop] {
        hexes.enumerated().map { GradientStop(hex: $0.element, position: Double($0.offset) / Double(max(1, hexes.count - 1))) }
    }

    /// The slow turn a floating card makes over its clip: where its tip and
    /// swing start and where they end, in degrees. Nil for a flat look.
    public var drift: (tip: ClosedRange<Double>, swing: ClosedRange<Double>)? {
        guard self == .floating else { return nil }
        return (tip: 4...8, swing: -10 ... -4)
    }

    /// Whether a card in this look wears a window's thin rim unless a person
    /// says otherwise: on the dark looks, where a dark recording's edge would
    /// otherwise sink into the backdrop, as a Mac window's does in Dark Mode.
    public var hasRim: Bool {
        switch self {
        case .deepDark, .aurora, .blurred: true
        case .cleanLight, .floating: false
        }
    }

    /// The thin rim round a card this big: a faint light line just inside
    /// the edge on a dark look, a faint dark one on a light look, as a Mac
    /// window has in Dark and Light Mode. A point wide at the size a card is
    /// usually drawn.
    public func rim(for card: CGRect) -> BorderEffect {
        let width = max(1, (card.width * 0.0008).rounded())
        return BorderEffect(width: width, colorHex: hasRim ? "#FFFFFF2E" : "#0000001F",
                            position: .inside, follows: .box)
    }

    /// How round the card's corners are: about a Mac window's at the size
    /// the card is drawn, and never less than a small window's.
    public static func cornerRadius(for card: CGRect) -> CGFloat {
        max(8, (card.width * 0.012).rounded())
    }
}

/// What a person has tuned on one framed recording, over its look's own.
/// Nil fields are the look's; a recording with none tuned carries none.
public struct FramingChoices: Hashable, Codable, Sendable {
    /// How much of the frame is left round the card on each side, as a
    /// share of the frame (0.08 is 8%). Nil is the look's own.
    public var inset: Double?
    /// Whether a zoom grows the card to fill the frame, eased with the zoom,
    /// rather than zooming the picture inside a card that stays put.
    public var zoomFillsFrame: Bool?
    /// Whether the card wears a window's thin rim (`FramingLook.rim`). Nil is
    /// the look's own (`FramingLook.hasRim`).
    public var edge: Bool?

    public init(inset: Double? = nil, zoomFillsFrame: Bool? = nil, edge: Bool? = nil) {
        self.inset = inset
        self.zoomFillsFrame = zoomFillsFrame == true ? true : nil
        self.edge = edge
    }

    var isEmpty: Bool { inset == nil && zoomFillsFrame != true && edge == nil }
}

/// What makes a layer the edit's backdrop.
public struct EditBackdrop: Hashable, Codable, Sendable {
    /// The look it was painted for.
    public var look: FramingLook
    /// Whether a soft, dimmed copy of each framed recording is drawn over it.
    public var blursClips: Bool?
    /// The picture it shows instead of the look's own paint, where a person
    /// chose one. Nil is the look's paint.
    public var picture: ImageRef?

    public init(look: FramingLook, blursClips: Bool? = nil, picture: ImageRef? = nil) {
        self.look = look
        self.picture = picture
        // The blurred copies would cover a chosen picture.
        self.blursClips = blursClips == true && picture == nil ? true : nil
    }

    /// What the backdrop track is called.
    public static let trackName = "Backdrop"
}

extension Layer {

    /// Whether this layer is a recording a look can frame: a moving picture
    /// on the timeline.
    public var isFrameableRecording: Bool {
        movie != nil && time != nil && !isSoundOnly && backdrop == nil
    }

    /// The ids the framing keys are written under, worked out from the clip's
    /// own, so framing a clip again replaces them rather than adding more.
    static func framingDriftID(of id: UUID, _ salt: UInt8) -> UUID {
        var raw = withUnsafeBytes(of: id.uuid) { Array($0) }
        raw[5] ^= 0xF7 &+ salt
        raw[10] ^= 0x2D &+ salt
        return UUID(uuid: (raw[0], raw[1], raw[2], raw[3], raw[4], raw[5], raw[6], raw[7],
                           raw[8], raw[9], raw[10], raw[11], raw[12], raw[13], raw[14], raw[15]))
    }

    /// The id the blurred copy of this clip is drawn under.
    static func blurredBackdropID(of id: UUID) -> UUID { framingDriftID(of: id, 0x51) }

    /// This clip framed as `look` would have it on a frame of `canvas`.
    ///
    /// `driftsBack` runs a floating look's drift the other way, from where it
    /// usually ends to where it starts: every other clip on a track does, so
    /// each one takes the card up where the clip before it left it and a hard
    /// cut between them changes the picture, never the card's tilt
    /// (`frameRecordings`).
    mutating func frame(as look: FramingLook, canvas: CGSize, driftsBack: Bool = false) {
        let aspect = pictureAspect(canvas: canvas)
        let inset = CGFloat(framingChoices?.inset ?? Double(look.inset))
        let room = CGRect(origin: .zero, size: canvas).insetBy(dx: canvas.width * inset,
                                                               dy: canvas.height * inset)
        frame = Self.fitted(aspect: aspect, in: room)
        style.cornerRadius = FramingLook.cornerRadius(for: frame)
        style.shadows = look.shadows(for: frame)
        // A floating look's tilt goes with it when a flat look takes over.
        if framing?.drift != nil, look.drift == nil { turn3D = nil }
        removeFramingDrift()
        if let drift = look.drift, let time {
            let timing = MotionTiming(startMS: time.sourceInMS, durationMS: max(1, time.lengthMS))
            let tip = driftsBack ? (drift.tip.upperBound, drift.tip.lowerBound) : (drift.tip.lowerBound, drift.tip.upperBound)
            let swing = driftsBack ? (drift.swing.upperBound, drift.swing.lowerBound)
                : (drift.swing.lowerBound, drift.swing.upperBound)
            var turn = turn3D ?? LayerTurn3D()
            turn.rotationX = tip.0
            turn.rotationY = swing.0
            turn3D = turn
            var keys = motions ?? []
            keys.append(LayerMotion(id: Self.framingDriftID(of: id, 1), property: .rotationX,
                                    from: .number(tip.0), to: .number(tip.1),
                                    timing: timing, curve: .easeInOutSine, repeats: .once))
            keys.append(LayerMotion(id: Self.framingDriftID(of: id, 2), property: .rotationY,
                                    from: .number(swing.0), to: .number(swing.1),
                                    timing: timing, curve: .easeInOutSine, repeats: .once))
            motions = keys
        }
        framing = look
    }

    /// This clip back to filling the frame as a recording is first laid in:
    /// as big as fits, square corners, no shadow, flat.
    mutating func unframe(canvas: CGSize) {
        frame = Self.fitted(aspect: pictureAspect(canvas: canvas), in: CGRect(origin: .zero, size: canvas),
                            wholePoints: false)
        style.cornerRadius = 0
        style.shadows = []
        if framing?.drift != nil { turn3D = nil }
        removeFramingDrift()
        framing = nil
        framingChoices = nil
    }

    /// This clip's tuned choices changed, with none left behind when every
    /// one is back to the look's own.
    mutating func changeFramingChoices(_ change: (inout FramingChoices) -> Void) {
        var choices = framingChoices ?? FramingChoices()
        change(&choices)
        choices.zoomFillsFrame = choices.zoomFillsFrame == true ? true : nil
        framingChoices = choices.isEmpty ? nil : choices
    }

    /// Whether this framed card wears a window's rim now: the person's choice,
    /// else its look's own. False when it is not framed.
    public var wearsFramingRim: Bool {
        guard let look = framing else { return false }
        return framingChoices?.edge ?? look.hasRim
    }

    /// The rim this framed card wears, or nil.
    var framingRim: BorderEffect? {
        guard wearsFramingRim, let look = framing else { return nil }
        return look.rim(for: frame)
    }

    /// This clip as drawn with its window rim on, last in its Effects so it
    /// sits nearest the eye. Put on the drawn clip only, so a person's
    /// Effects list holds only what they added.
    func withFramingRimShown() -> Layer {
        guard let rim = framingRim, isVisible else { return self }
        var shown = self
        shown.style.effects.append(.border(rim))
        return shown
    }

    /// The card grown `amount` of the way to filling the frame (0 is the
    /// card, 1 as big as fits in the frame): square, unshadowed and flat by
    /// the end, so at the top of a zoom it reads as the recording full frame.
    /// Put on the drawn clip only, at `origin` on a canvas `canvas` big.
    func cardGrown(_ amount: Double, origin: CGPoint, canvas: CGSize) -> Layer {
        let p = CGFloat(min(1, max(0, amount)))
        guard p > 0, frame.width > 0, frame.height > 0 else { return self }
        let room = CGRect(x: -origin.x, y: -origin.y, width: canvas.width, height: canvas.height)
        let full = Self.fitted(aspect: frame.width / frame.height, in: room, wholePoints: false)
        var grown = self
        grown.frame = CGRect(x: frame.minX + (full.minX - frame.minX) * p,
                             y: frame.minY + (full.minY - frame.minY) * p,
                             width: frame.width + (full.width - frame.width) * p,
                             height: frame.height + (full.height - frame.height) * p)
        grown.style.cornerRadius = style.cornerRadius * (1 - p)
        grown.style.shadows = style.shadows.map { shadow in
            var faded = shadow
            faded.opacity = shadow.opacity * Double(1 - p)
            return faded
        }
        if var turn = turn3D {
            turn.rotationX *= Double(1 - p)
            turn.rotationY *= Double(1 - p)
            grown.turn3D = turn
        }
        // The rim goes with the shadow: past half way it is the recording
        // full frame, which has no window edge drawn round it.
        if p >= 0.5, let rim = framingRim {
            grown.style.effects.removeAll { $0 == .border(rim) }
        }
        return grown
    }

    private mutating func removeFramingDrift() {
        let mine: Set<UUID> = [Self.framingDriftID(of: id, 1), Self.framingDriftID(of: id, 2)]
        guard let keys = motions, keys.contains(where: { mine.contains($0.id) }) else { return }
        let kept = keys.filter { !mine.contains($0.id) }
        motions = kept.isEmpty ? nil : kept
    }

    /// The biggest box of `aspect` that fits in `room`, centred in it, in
    /// whole points so its edges sit on pixels.
    static func fitted(aspect: CGFloat, in room: CGRect, wholePoints: Bool = true) -> CGRect {
        guard aspect > 0, room.width > 0, room.height > 0 else { return room }
        var size = CGSize(width: room.width, height: room.width / aspect)
        if size.height > room.height { size = CGSize(width: room.height * aspect, height: room.height) }
        guard wholePoints else {
            return CGRect(x: room.midX - size.width / 2, y: room.midY - size.height / 2,
                          width: size.width, height: size.height)
        }
        size = CGSize(width: size.width.rounded(), height: size.height.rounded())
        return CGRect(x: (room.midX - size.width / 2).rounded(), y: (room.midY - size.height / 2).rounded(),
                      width: size.width, height: size.height)
    }

    /// The shape of the picture this clip shows: its crop's where it is
    /// cropped, else the recording's own, else its box's.
    func pictureAspect(canvas: CGSize) -> CGFloat {
        if let crop, crop.width > 0, crop.height > 0 { return crop.width / crop.height }
        if let size = movie?.pixelSize, size.width > 0, size.height > 0 { return size.width / size.height }
        if frame.width > 0, frame.height > 0 { return frame.width / frame.height }
        return canvas.width / max(1, canvas.height)
    }

    /// A soft, dimmed copy of this clip as it is drawn now, filling `canvas`:
    /// what the blurred backdrop shows behind it.
    func blurredBackdrop(filling canvas: CGSize) -> Layer {
        let box = CGRect(origin: .zero, size: canvas)
        let scale = frame.width > 0 && frame.height > 0
            ? max(box.width / frame.width, box.height / frame.height) : 1
        let size = CGSize(width: frame.width * scale, height: frame.height * scale)
        let place = CGRect(x: box.midX - size.width / 2, y: box.midY - size.height / 2,
                           width: size.width, height: size.height)
        var copy = Layer(id: Self.blurredBackdropID(of: id), name: "\(name) backdrop", content: content,
                         frame: place, crop: crop, isLocked: true, placement: placement)
        copy.movie = movie
        copy.style.opacity = style.opacity
        copy.style.blurRadius = max(24, min(canvas.width, canvas.height) * 0.06)
        copy.darken(byStops: -0.8)
        return copy
    }
}

extension PhotonzDocument {

    /// Every recording a look can frame, bottom of the stack first.
    public var frameableRecordingIDs: [UUID] {
        layers.filter(\.isFrameableRecording).map(\.id)
    }

    /// The edit's backdrop, if it has one.
    public var backdropLayer: Layer? { layers.first { $0.backdrop != nil } }

    /// Frame these recordings as `look`, or every recording when `clips` is
    /// nil, and give the edit the look's backdrop under them. Nil `look`
    /// takes the framing off and, once no recording is framed, the backdrop
    /// with it. False when there was nothing it could change.
    @discardableResult
    public mutating func frameRecordings(_ look: FramingLook?, clips: [UUID]? = nil) -> Bool {
        let wanted = Set(clips ?? frameableRecordingIDs)
        let targets = layers.filter { wanted.contains($0.id) && $0.isFrameableRecording }.map(\.id)
        guard !targets.isEmpty else { return false }
        let before = self
        let canvas = canvasSize
        let back = recordingsDriftingBack()
        for id in targets {
            updateLayer(id: id) { clip in
                if let look {
                    clip.frame(as: look, canvas: canvas, driftsBack: back.contains(id))
                } else {
                    clip.unframe(canvas: canvas)
                }
            }
        }
        if let look {
            setBackdrop(look)
        } else if !layers.contains(where: { $0.framing != nil }) {
            removeBackdrop()
        }
        return self != before
    }

    /// Every other recording on each track, counted in the order they play:
    /// the ones whose floating drift runs back, so the card's tilt carries
    /// straight on over each cut (`frame(as:canvas:driftsBack:)`). Counted
    /// over every recording a look can frame, framed now or not, so framing
    /// one clip on its own gives it the direction it has among the rest.
    func recordingsDriftingBack() -> Set<UUID> {
        let recordings = layers.filter(\.isFrameableRecording)
        let home = Dictionary(uniqueKeysWithValues: recordings.map { ($0.id, trackID(ofClip: $0.id)) })
        var back = Set<UUID>()
        for track in Set(home.values) {
            let inOrder = recordings.filter { home[$0.id] == track }
                .sorted { ($0.time?.inMS ?? 0) < ($1.time?.inMS ?? 0) }
            for (index, clip) in inOrder.enumerated() where index % 2 == 1 { back.insert(clip.id) }
        }
        return back
    }

    /// The inset round these framed recordings' cards set to `share` of the
    /// frame (held to `FramingLook.insets`), or back to each look's own when
    /// nil. A recording that is not framed is left alone. False when nothing
    /// changed.
    @discardableResult
    public mutating func setFramingInset(_ share: Double?, clips: [UUID]) -> Bool {
        let before = self
        let canvas = canvasSize
        let held = share.map { min(max($0, FramingLook.insets.lowerBound), FramingLook.insets.upperBound) }
        let back = recordingsDriftingBack()
        for id in clips {
            guard let look = layer(id: id)?.framing else { continue }
            updateLayer(id: id) { clip in
                clip.changeFramingChoices { $0.inset = held }
                clip.frame(as: look, canvas: canvas, driftsBack: back.contains(id))
            }
        }
        return self != before
    }

    /// Whether a zoom on these framed recordings grows the card to fill the
    /// frame. False when nothing changed.
    @discardableResult
    public mutating func setFramingZoomFillsFrame(_ on: Bool, clips: [UUID]) -> Bool {
        let before = self
        for id in clips where layer(id: id)?.framing != nil {
            updateLayer(id: id) { clip in clip.changeFramingChoices { $0.zoomFillsFrame = on } }
        }
        return self != before
    }

    /// Whether these framed recordings' cards wear a window's thin rim. A
    /// choice that matches the look's own is stored as the look's own, so a
    /// later look brings its own. False when nothing changed.
    @discardableResult
    public mutating func setFramingEdge(_ on: Bool, clips: [UUID]) -> Bool {
        let before = self
        for id in clips {
            guard let look = layer(id: id)?.framing else { continue }
            updateLayer(id: id) { clip in clip.changeFramingChoices { $0.edge = on == look.hasRim ? nil : on } }
        }
        return self != before
    }

    /// The edit's backdrop showing `picture`, cut to the frame's shape out of
    /// its middle so it covers the frame without stretching, or back to its
    /// look's own paint when nil. False when there is no backdrop (nothing is
    /// framed) or nothing changed.
    @discardableResult
    public mutating func setBackdropPicture(_ picture: ImageRef?) -> Bool {
        guard let backdrop = backdropLayer, let marker = backdrop.backdrop else { return false }
        let box = CGRect(origin: .zero, size: canvasSize)
        let before = self
        updateLayer(id: backdrop.id) { layer in
            layer.frame = box
            if let picture {
                layer.content = .image(picture)
                layer.crop = Self.coverCrop(of: picture.pixelSize, toShape: box.size)
                layer.backdrop = EditBackdrop(look: marker.look, picture: picture)
            } else {
                layer.content = .annotation(Self.backdropShape(marker.look, box: box))
                layer.crop = nil
                layer.backdrop = EditBackdrop(look: marker.look, blursClips: marker.look == .blurred)
            }
        }
        return self != before
    }

    /// The middle of a picture `pixels` big cut to the shape of `shape`: the
    /// part a backdrop shows so it covers the frame unstretched.
    static func coverCrop(of pixels: CGSize, toShape shape: CGSize) -> CGRect? {
        guard pixels.width > 0, pixels.height > 0, shape.width > 0, shape.height > 0 else { return nil }
        let aspect = shape.width / shape.height
        var size = CGSize(width: pixels.width, height: pixels.width / aspect)
        if size.height > pixels.height { size = CGSize(width: pixels.height * aspect, height: pixels.height) }
        return CGRect(x: (pixels.width - size.width) / 2, y: (pixels.height - size.height) / 2,
                      width: size.width, height: size.height)
    }

    /// The rectangle a look paints the backdrop with, filling `box`.
    static func backdropShape(_ look: FramingLook, box: CGRect) -> AnnotationContent {
        var shape = AnnotationContent(shape: .rectangle, strokeWidth: 0,
                                      start: .zero, end: CGPoint(x: box.width, y: box.height))
        shape.fill = look.backdropPaint
        return shape
    }

    /// The backdrop stretched or shortened to run from the start of the edit
    /// to its end: the written duration where there is one, else where the
    /// last thing other than the backdrop ends. Run after every edit, so a
    /// clip laid in after the look was chosen never sits on black and the
    /// backdrop never holds an edit open past its last clip. False when it
    /// already spans it, or there is none.
    @discardableResult
    public mutating func keepBackdropSpanningTheEdit() -> Bool {
        guard let backdrop = backdropLayer else { return false }
        let end = durationMS ?? (allLayers.filter { $0.backdrop == nil }.compactMap { $0.time?.outMS }.max() ?? 0)
        let length = max(LayerTime.shortestMS, end)
        guard backdrop.time?.inMS != 0 || backdrop.time?.outMS != length else { return false }
        updateLayer(id: backdrop.id) { $0.time = LayerTime(inMS: 0, outMS: length) }
        return true
    }

    /// The edit's backdrop painted as `look`, made if there is none: a
    /// rectangle filling the frame for the whole edit, on its own track under
    /// every picture track.
    mutating func setBackdrop(_ look: FramingLook) {
        let box = CGRect(origin: .zero, size: canvasSize)
        let length = max(LayerTime.shortestMS, documentDurationMS)
        let shape = Self.backdropShape(look, box: box)
        if let existing = backdropLayer {
            // A picture a person chose stays through a change of look.
            let picture = existing.backdrop?.picture
            updateLayer(id: existing.id) { layer in
                if picture == nil {
                    layer.content = .annotation(shape)
                    layer.frame = box
                }
                layer.backdrop = EditBackdrop(look: look, blursClips: look == .blurred, picture: picture)
            }
            keepBackdropSpanningTheEdit()
            return
        }
        let marker = EditBackdrop(look: look, blursClips: look == .blurred)
        var layer = Layer(name: EditBackdrop.trackName, content: .annotation(shape), frame: box)
        // A fine grain, so a soft gradient keeps no bands through an 8-bit
        // movie encoder (`GrainEffect.startingAmount` was measured for this).
        layer.style.effects.append(.grain(GrainEffect()))
        layer.time = LayerTime(inMS: 0, outMS: length)
        layer.backdrop = marker
        materializeTracks()
        let under = (tracks.lastIndex { $0.kind == .video } ?? -1) + 1
        layer.trackID = addTrack(.video, at: under, named: EditBackdrop.trackName)
        layers.insert(layer, at: 0)
        restackByTracks()
        keepBackdropSpanningTheEdit()
    }

    /// The backdrop and its track taken away.
    mutating func removeBackdrop() {
        guard let backdrop = backdropLayer else { return }
        let track = backdrop.trackID
        layers.removeAll { $0.id == backdrop.id }
        if let track, !layers.contains(where: { $0.trackID == track }) { deleteTrack(track) }
    }

    /// The blurred backdrop's copies drawn over it: one per framed recording
    /// above it that is on screen now. Run on a drawn moment, never on the
    /// document a person edits.
    func withBlurredBackdropsShown(_ drawn: [Layer]) -> [Layer] {
        guard let base = drawn.firstIndex(where: { $0.backdrop?.blursClips == true && $0.isVisible }) else {
            return drawn
        }
        let copies = drawn[(base + 1)...]
            .filter { $0.isVisible && $0.framing != nil && $0.movie != nil }
            .map { $0.blurredBackdrop(filling: canvasSize) }
        guard !copies.isEmpty else { return drawn }
        var shown = drawn
        shown.insert(contentsOf: copies, at: base + 1)
        return shown
    }
}
