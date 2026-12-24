import CoreGraphics
import Foundation

// MARK: - What can move

/// One property of a layer that can be told to change over time.
///
/// There is no list of named motions here and there never will be: the user
/// rejected "Pulse, Wiggle, Bounce, Spin" on 2026-09-15 as a closed vocabulary
/// pretending to be a model, and they were right. A preset is a COMBINATION of
/// these, and combinations are what you make, not what you pick.
///
/// So the plus on the Motion header is built out of the layer in front of you.
/// Every item names something that layer actually has and shows the value it
/// has right now, because that is what you would be animating away from.
public enum MotionProperty: String, CaseIterable, Hashable, Codable, Sendable {
    /// Where it sits, in the coordinates of whatever contains it.
    case position
    /// How big it is, as a percentage of the size it was drawn.
    case scale
    /// How far it is turned, in degrees, clockwise on screen.
    case rotation
    /// How see-through it is, as a percentage.
    case opacity
    /// What it is painted.
    case color
    /// How thick the one line round it is, in document points.
    case strokeWidth
    /// How soft the blur in its Effects list is, in document points.
    ///
    /// **An effect changing over a shot is this machinery pointed at a
    /// different property, never a second one.** A blur that comes on over a
    /// second is a motion like any other: it gets the curve list, the lane on
    /// the strip, the From and To row, undo and the export without a line
    /// written for it (`docs/design/video-transitions.md`).
    case blur
    /// How round its corners are, in document points: the mask a picture, a
    /// clip or a box is cut out with (`LayerStyle.cornerRadius`).
    case cornerRadius
    /// How soft and far its shadow spreads, in document points: one shadow
    /// of its Effects list (`LayerMotion.effect`, the first unless it says),
    /// and the first is brought in by a key when there is none.
    ///
    /// Every shadow, glow and border value below is the same: it belongs to
    /// one entry of its kind, which the motion names.
    case shadow
    /// How big its type is, in document points. Words only.
    case textSize
    /// How far apart its letters are pulled, in thousandths of the type size,
    /// the way Photoshop and After Effects count tracking: a line that tracks
    /// out as it fades is this going from nought to 300. Words only. The box
    /// widens with the words, away from the edge they are aligned to, so they
    /// never wrap on the way (`KineticType.swift`).
    case tracking
    /// How heavy its letters are, on the CSS 100 to 900 scale: a headline
    /// that thickens as it lands is this going from 300 to 900. The system
    /// face's weight is a dial, so every value between is its own weight;
    /// a face with only a few weights steps between them. Words only.
    case fontWeight = "weight"
    /// How wide its letters are drawn, in percent of the face's own: a word
    /// that stretches out on the drop is this going from 100 to 150. Faces
    /// without a width dial ignore it. Words only.
    case fontStretch = "stretch"
    /// How tall each of its lines is, in percent of the type size: a stack
    /// of lines opening up as it holds is this going from 90 to 140. The box
    /// grows taller about its middle with it. Words only.
    case lineHeight
    /// Where the ramp through its words sits, as a percent: nought puts the
    /// ramp's start on the first letter, 100 its end on the last
    /// (`TextContent.fillShift`). A title sweeping colour through its words
    /// is this going from 100 to nought. Words wearing a gradient only.
    case gradientShift
    /// Where along their curve the words start, as a percent of its length
    /// (`TextOnPath.startPercent`). Words travelling along a curve are this
    /// keyed. Words on a curve only.
    case pathStart
    /// How far the first glow in its Effects list reaches, in document points:
    /// an effect's amount, keyed like any other length.
    case glow
    /// How far its first shadow is thrown, in document points, the way the
    /// shadow already points: the Effects panel's Distance. A title lifting
    /// off the page is this growing.
    case shadowDistance
    /// Which way its first shadow is thrown, in degrees clockwise from
    /// pointing right: the Effects panel's Direction.
    case shadowDirection
    /// What its first shadow is painted.
    case shadowColor
    /// How strong its first shadow is, as a percentage.
    case shadowOpacity
    /// What its first glow is painted.
    case glowColor
    /// How strong its first glow is, as a percentage.
    case glowOpacity
    /// How thick the first border in its Effects list is, in document points:
    /// a frame growing round a picture as it lands. Not a line's own stroke,
    /// which is `strokeWidth`, and the two are named apart in every list.
    case borderWidth
    /// What the first border in its Effects list is painted: a title's
    /// outline changing colour.
    case borderColor
    /// How much of a picture or a clip is cut away from each edge, as a
    /// percent of the picture: Premiere's Crop effect, whose four edges are
    /// keyed one at a time. The picture that is kept stays where it was drawn
    /// (`KeyedCrop.swift`).
    case cropLeft
    case cropTop
    case cropRight
    case cropBottom
    /// How soft what is BEHIND it is, in document points: its background
    /// blur, the frosted glass a title over a recording sharpens to nothing
    /// as it leaves. Never the layer's own blur, which is `blur`.
    case backgroundBlur
    /// How much bigger what is behind its glass is drawn, as a percent
    /// (`BlurEffect.zoom`): the footage behind a title slowly settling.
    case backgroundZoom
    /// Where the drawn part of its line starts, as a percent along it
    /// (`StrokeTrim.swift`). Lines and paths only.
    case trimStart
    /// Where the drawn part of its line ends, as a percent along it: an
    /// underline drawing itself on is this going from nought to 100.
    case trimEnd
    /// How far it is tipped about its sideways axis, in degrees: positive
    /// tips the top edge away (`LayerTurn3D`, `Space3D.swift`).
    case rotationX
    /// How far it is swung about its upright axis, in degrees: positive
    /// swings the right edge away. A card flip is this going to 180.
    case rotationY
    /// How far toward the viewer it is, in document points.
    case depth
    /// How far in front of it the point it turns about sits, in points: a
    /// cube's face turns about the cube's middle, behind it.
    case pivotDepth
    /// The camera's angle of view, in degrees: how strong the perspective is
    /// (`SceneCamera`). The four camera values are keyed on the camera, never
    /// on a layer.
    case cameraPerspective
    /// How far the camera is pushed in toward the canvas, in points.
    case cameraDepth
    /// Where the camera has moved across and down the canvas, in points.
    case cameraX
    case cameraY
    /// How far the camera's lens zooms, as a percent: 100 is the picture as
    /// it is, 110 grows the whole frame by a tenth about its middle with no
    /// change of perspective (a push in by `cameraDepth` changes it).
    case cameraZoom
    /// How far the camera rolls about the way it looks, in degrees: positive
    /// turns the picture clockwise on the screen.
    case cameraRoll
    /// How far the camera tips about the point it looks at, in degrees:
    /// positive looks down on the canvas from above, so its top edge comes
    /// nearer. An orbit up and over.
    case cameraTip
    /// How far the camera swings round the point it looks at, in degrees:
    /// positive goes round to the right, so the canvas's right edge comes
    /// nearer. An orbit.
    case cameraSwing
    /// The depth the camera holds sharp, in points (`CameraFocus.depth`).
    case cameraFocus
    /// How soft the camera's depth of field is, in points of blur for every
    /// hundred points from its focus (`CameraFocus.amount`). Nought is
    /// everything sharp.
    case cameraBlur
    /// What the lens and film do to the brightest parts of the frame
    /// (`SceneCamera.bloom`, `.halation`): a soft glow round them, and film's
    /// warm red fringe round a bright edge, as percents. Nought is none.
    case cameraBloom
    case cameraHalation
    /// The camera's lens (`CameraLens`): its focal length in millimetres on a
    /// full frame sensor (the angle of view, read another way, keyed in
    /// millimetres so a dolly zoom keyed straight keeps its subject's size),
    /// its aperture as an f-number (nought: a pinhole, nothing blurs), and
    /// the distance it holds sharp in metres (nought: the canvas).
    case cameraFocalLength
    case cameraAperture
    case cameraFocusDistance
    /// The scene light's four numbers (`SceneLight`): where it comes from
    /// and how high, in degrees, and how soft and how dark, 0 to 1. Keyed on
    /// the light, never on a layer, and shown on the Camera row.
    case lightAngle
    case lightAltitude
    case lightSoftness
    case lightStrength
    /// The set dressed with light (`SceneLight.window` and the rest): how
    /// much window light, shimmer, bounced colour and haze, 0 to 1. Keyed on
    /// the light like its first four.
    case lightWindow
    case lightShimmer
    case lightBounce
    case lightHaze
    /// Light shafts from the light (`SceneLight.shafts`): how strong and how
    /// far they reach, 0 to 1. Keyed on the light like the rest.
    case lightShafts
    case lightShaftLength
    /// The day over a model (`SceneLight.daylight`): the time by the clock
    /// there, in hours, and the camera's exposure over what it meters, in
    /// stops. And how bright the light all round a real light's set is
    /// (`LitEnvironment.intensity`).
    case lightHour
    case lightExposure
    case lightSurround
    /// The five values of its colour grade (`ColorGradeEffect`): warmer or
    /// cooler, greener or more magenta, brighter in stops, punchier, and how
    /// colourful as a percent. Saturation is offered on every picture, the
    /// video mock's catalogue at a still of 100, and a key off its middle
    /// brings a grade in; the other four arrive with the grade.
    case gradeTemperature
    case gradeTint
    case gradeExposure
    case gradeContrast
    case gradeSaturation
    /// The rest of a grade's values, the ones a look sets
    /// (`ColorGradeEffect.lift` and on): the three tone wheels, the one
    /// colour kept, how far the rest fall to grey, and the vignette.
    case gradeLift
    case gradeGamma
    case gradeGain
    case gradeAccentHue
    case gradeAccent
    case gradeVignette
    /// A bloom's three values (`BloomEffect`): how much glow, how much red
    /// halation, how far red and blue split. Keyed, they make a look flare at
    /// a transition or on a beat.
    case bloomAmount
    case bloomHalation
    case bloomFringe

    /// What the menu item and the row are called.
    public var title: String {
        switch self {
        case .position: "Position"
        case .scale: "Scale"
        case .rotation: "Rotation"
        case .opacity: "Opacity"
        case .color: "Color"
        case .strokeWidth: "Stroke width"
        case .blur: "Blur"
        case .cornerRadius: "Corner radius"
        case .shadow: "Shadow size"
        case .textSize: "Text size"
        case .tracking: "Tracking"
        case .fontWeight: "Weight"
        case .fontStretch: "Width"
        case .lineHeight: "Line height"
        case .gradientShift: "Gradient position"
        case .pathStart: "Path start"
        case .glow: "Glow size"
        case .shadowDistance: "Shadow distance"
        case .shadowDirection: "Shadow direction"
        case .shadowColor: "Shadow color"
        case .shadowOpacity: "Shadow opacity"
        case .glowColor: "Glow color"
        case .glowOpacity: "Glow opacity"
        case .borderWidth: "Border width"
        case .borderColor: "Border color"
        case .cropLeft: "Crop left"
        case .cropTop: "Crop top"
        case .cropRight: "Crop right"
        case .cropBottom: "Crop bottom"
        case .backgroundBlur: "Background blur"
        case .backgroundZoom: "Background zoom"
        case .trimStart: "Trim start"
        case .trimEnd: "Trim end"
        case .rotationX: "Rotation X"
        case .rotationY: "Rotation Y"
        case .depth: "Depth"
        case .pivotDepth: "Pivot depth"
        case .cameraPerspective: "Perspective"
        case .cameraDepth: "Camera depth"
        case .cameraX: "Camera X"
        case .cameraY: "Camera Y"
        case .cameraZoom: "Camera zoom"
        case .cameraRoll: "Camera roll"
        case .cameraTip: "Camera tip"
        case .cameraSwing: "Camera swing"
        case .cameraFocus: "Focus"
        case .cameraBlur: "Blur level"
        case .cameraBloom: "Bloom"
        case .cameraHalation: "Halation"
        case .cameraFocalLength: "Focal length"
        case .cameraAperture: "Aperture"
        case .cameraFocusDistance: "Focus distance"
        case .lightAngle: "Light angle"
        case .lightAltitude: "Light altitude"
        case .lightSoftness: "Light softness"
        case .lightStrength: "Light strength"
        case .lightWindow: "Light window"
        case .lightShimmer: "Light shimmer"
        case .lightBounce: "Light bounce"
        case .lightHaze: "Light haze"
        case .lightShafts: "Light shafts"
        case .lightShaftLength: "Light shaft length"
        case .lightHour: "Time of day"
        case .lightExposure: "Exposure"
        case .lightSurround: "Environment strength"
        case .gradeTemperature: "Temperature"
        case .gradeTint: "Tint"
        case .gradeExposure: "Exposure"
        case .gradeContrast: "Contrast"
        case .gradeSaturation: "Saturation"
        case .gradeLift: "Lift"
        case .gradeGamma: "Gamma"
        case .gradeGain: "Gain"
        case .gradeAccentHue: "Accent hue"
        case .gradeAccent: "Accent"
        case .gradeVignette: "Vignette"
        case .bloomAmount: "Bloom"
        case .bloomHalation: "Halation"
        case .bloomFringe: "Fringe"
        }
    }

    /// The kind of Effects list entry this value belongs to, where it belongs
    /// to one: a layer may have several shadows, glows or borders, and a key
    /// says which of them it moves (`LayerMotion.effect`).
    public var effectKind: EffectKind? {
        switch self {
        case .shadow, .shadowDistance, .shadowDirection, .shadowColor, .shadowOpacity: .shadow
        case .glow, .glowColor, .glowOpacity: .glow
        case .borderWidth, .borderColor: .border
        default: nil
        }
    }

    /// What the row is called on a layer holding `count` entries of this
    /// value's kind, for the one at `effect` (counting from nought): a lone
    /// shadow's distance is "Shadow distance", the third of three is "Shadow 3
    /// distance", the name its Effects row already has (`LayerEffectRow.title`)
    /// with the value after it.
    public func title(effect: Int, of count: Int) -> String {
        guard let kind = effectKind, count > 1 || effect > 0 else { return title }
        let value: String = switch self {
        case .shadow, .glow: "size"
        case .shadowDistance: "distance"
        case .shadowDirection: "direction"
        case .shadowColor, .glowColor, .borderColor: "color"
        case .shadowOpacity, .glowOpacity: "opacity"
        case .borderWidth: "width"
        default: title
        }
        return "\(kind.title) \(effect + 1) \(value)"
    }

    /// The four edges of a keyed crop.
    public static let cropEdges: [MotionProperty] = [.cropLeft, .cropTop, .cropRight, .cropBottom]

    /// One of the four edges of a keyed crop.
    public var isCrop: Bool { Self.cropEdges.contains(self) }

    /// The four values that turn a layer and move it in depth, in the order
    /// the panel's 3D section lists them (`video-depth.html`).
    public static let spaceProperties: [MotionProperty] = [.rotationX, .rotationY, .depth, .pivotDepth]

    /// The four values the camera keys, in the order the frame's Camera
    /// section lists them.
    public static let cameraProperties: [MotionProperty] =
        [.cameraFocalLength, .cameraPerspective, .cameraDepth, .cameraX, .cameraY, .cameraZoom, .cameraRoll,
         .cameraTip, .cameraSwing, .cameraFocusDistance, .cameraAperture,
         .cameraFocus, .cameraBlur, .cameraBloom, .cameraHalation]

    /// The lens's own values.
    public static let lensProperties: [MotionProperty] = [.cameraFocalLength, .cameraAperture, .cameraFocusDistance]

    /// The camera's values that turn it, in degrees.
    public static let cameraTurns: [MotionProperty] = [.cameraRoll, .cameraTip, .cameraSwing]

    /// One of the values that turn a layer in space.
    public var isSpace: Bool { Self.spaceProperties.contains(self) }

    /// One of the camera's values, which a layer never carries.
    public var isCamera: Bool { Self.cameraProperties.contains(self) }

    /// The four values the scene light keys, in the order its section lists
    /// them.
    public static let lightProperties: [MotionProperty] =
        [.lightAngle, .lightAltitude, .lightSoftness, .lightStrength] + ambienceProperties + shaftProperties + dayProperties

    /// The day over a model, the camera's exposure of it, and a real light's
    /// environment.
    public static let dayProperties: [MotionProperty] = [.lightHour, .lightExposure, .lightSurround]

    /// The light's shafts: how strong, and how far they reach.
    public static let shaftProperties: [MotionProperty] = [.lightShafts, .lightShaftLength]

    /// The four effects that dress the set with light, in the order the
    /// Light section lists them.
    public static let ambienceProperties: [MotionProperty] = [.lightWindow, .lightShimmer, .lightBounce, .lightHaze]

    /// One of the effects that dress the set with light.
    public var isAmbience: Bool { Self.ambienceProperties.contains(self) }

    /// One of the scene light's values, which a layer never carries either.
    public var isLight: Bool { Self.lightProperties.contains(self) }

    /// A value of the frame rather than of a layer: the camera's or the
    /// light's. These are the keys on the timeline's Camera row.
    public var isFrame: Bool { isCamera || isLight }

    /// A distance in document points, which the panel writes in the app's one
    /// word for a length (`DocumentUnit`).
    public var isLength: Bool {
        [.strokeWidth, .blur, .cornerRadius, .shadow, .shadowDistance, .glow, .borderWidth, .textSize,
         .backgroundBlur, .depth, .pivotDepth, .cameraDepth, .cameraX, .cameraY, .cameraFocus].contains(self)
    }

    /// The order the menu offers them in: where it is, how big, how turned,
    /// how faded, then what it is painted and what its line is. Transform
    /// first, because that is what an icon animation is nearly always made of.
    public static let menuOrder: [MotionProperty] =
        [.position, .scale, .rotation, .opacity, .color, .strokeWidth, .blur]

    /// How the properties NEST when more than one is on the same layer,
    /// outermost first: a fade over everything, then the move, then the turn,
    /// then the growth, and inside all of them what the shape is painted and
    /// how thick its line is.
    ///
    /// One list, read by both halves of the promise. An exported file wraps the
    /// layer in this order literally (`SVGMotionExport`), and the canvas works
    /// the same picture out by applying them from the INSIDE out, so a shape
    /// told to double and to thicken its line ends up with the same line in the
    /// app and in a browser. Without it the two disagree the moment a layer
    /// carries both, because growing something multiplies the line it is drawn
    /// with and setting that line afterwards throws the multiplication away.
    ///
    /// Corner, shadow and type size sit innermost with the line, for the same
    /// reason: they are lengths the growth multiplies, so they are set before
    /// it rather than after. A glow's size is one more of those lengths.
    ///
    /// A shadow's distance, direction, colour and opacity sit just outside its
    /// size, so a shadow a size key brings in is thrown and painted by them
    /// too; the distance is a length the growth multiplies, like the size.
    ///
    /// A border's colour sits just outside its width, for the same reason: a
    /// ring a width key brings in is painted by it too. The width is a length
    /// the growth multiplies, set before it.
    ///
    /// The crop is innermost of all: Premiere crops the picture first and
    /// moves, turns and grows what is left, so a crop is a cut in the picture
    /// the growth then magnifies, and the growth keeps its middle where the
    /// whole picture's middle is (`applied`, the scale case).
    public static let nestingOrder: [MotionProperty] =
        [.opacity, .blur, .backgroundBlur, .backgroundZoom, .depth, .rotationY, .rotationX, .pivotDepth,
         .position, .rotation, .scale, .color,
         .strokeWidth, .trimStart, .trimEnd,
         .cornerRadius, .shadowDistance, .shadowDirection, .shadowColor, .shadowOpacity, .shadow,
         .glowColor, .glowOpacity, .glow, .borderColor, .borderWidth, .textSize, .tracking, .fontWeight, .fontStretch, .lineHeight,
         .gradientShift, .pathStart,
         .cropLeft, .cropTop, .cropRight, .cropBottom,
]
        + MotionProperty.cameraProperties
        + MotionProperty.lightProperties
        // A grade changes the picture's colours, which nothing else here
        // touches, so where it nests changes nothing; innermost with the crop.
        + MotionProperty.gradeProperties
        + MotionProperty.bloomProperties

    /// One item of the plus's menu: a property, the value the layer is wearing
    /// now, and whether this layer is already animating it.
    public struct Offer: Hashable, Sendable {
        public let property: MotionProperty
        public let current: MotionValue
        /// True when there is already a motion on this property. One property
        /// is one answer: a second rotation would be two answers to one
        /// question, so the menu says so by going quiet rather than by letting
        /// it in and then ignoring one of them.
        public let isAlreadyMoving: Bool

        public init(property: MotionProperty, current: MotionValue, isAlreadyMoving: Bool) {
            self.property = property
            self.current = current
            self.isAlreadyMoving = isAlreadyMoving
        }

        /// What the menu prints down the right hand edge.
        public var reading: String { property.format(current) }
    }

    /// What this layer can be told to change, with the numbers it is wearing.
    ///
    /// A photograph is not offered a colour it has not got, and a rectangle is
    /// not offered a stroke width now that a box's edge is a Border in the
    /// Effects list. A row that cannot change anything is a row that lies about
    /// what the layer is.
    public static func offered(for layer: Layer) -> [Offer] {
        let moving = Set((layer.motions ?? []).map(\.property))
        return menuOrder.compactMap { property in
            guard let value = property.current(of: layer) else { return nil }
            return Offer(property: property, current: value,
                         isAlreadyMoving: moving.contains(property))
        }
    }

    /// The value this layer is wearing now, or nil where the layer has no such
    /// property at all. `effect` says which shadow, glow or border, counting
    /// from nought among those of its kind; everything else ignores it.
    public func current(of layer: Layer, effect: Int = 0) -> MotionValue? {
        // Read only by the cases that need them: this is asked for every
        // value a panel lists, and Position should not build three lists.
        var shadow: ShadowStyle? { layer.style.shadows.dropFirst(effect).first }
        var glow: GlowEffect? { layer.style.glowEffects.dropFirst(effect).first }
        var border: BorderEffect? { layer.style.borderEffects.dropFirst(effect).first }
        switch self {
        case .position:
            return .point(layer.frame.origin)
        case .scale:
            // Always a hundred percent of what was drawn. Before anything has
            // moved there is nothing else it could mean.
            return .number(100)
        case .rotation:
            return .number(Double(layer.transform.rotation) * 180 / .pi)
        case .opacity:
            return .number(layer.style.opacity * 100)
        case .color:
            return MotionProperty.paintedColorHex(of: layer).map { .color($0) }
        case .strokeWidth:
            // Only where the line IS the layer: a path's outline, a line, an
            // arrow. A box's edge lives in the Effects list and is that
            // effect's business, not the layer's.
            //
            // The line's OWN width, never a Border's: a line can wear a ring
            // as well, and that ring keys as Border width. Reading the wider
            // of the two put the border's number in this row while a key here
            // changed only the line.
            guard layer.drawsItsOwnOutline else { return nil }
            if let path = layer.path { return .number(Double(path.strokeWidth)) }
            return layer.annotation.map { .number(Double($0.strokeWidth)) }
        case .blur:
            // Only where there is a blur in the Effects list to change. The
            // menu says what the layer HAS, and offering a blur to a layer
            // with none would be offering to animate a thing that is not
            // there.
            // A layer BLUR, that is: the glass behind a layer is not the
            // layer's softness, and a key here moves only the layer's own.
            guard layer.style.effects.contains(where: { $0.blur?.kind == .layer }) else { return nil }
            return .number(Double(layer.style.blurRadius))
        case .cornerRadius:
            guard layer.hasRoundableCorners else { return nil }
            return .number(Double(layer.roundedCornerRadius))
        case .shadow:
            return shadow.map { .number(Double($0.radius)) }
        case .textSize:
            return layer.text.map { .number(Double($0.fontSize)) }
        case .tracking:
            return layer.text.map { .number(Double($0.tracking ?? 0) * 1000) }
        case .fontWeight:
            return layer.text.map { .number($0.resolvedWeightValue) }
        case .fontStretch:
            return layer.text.map { .number($0.resolvedStretch) }
        case .lineHeight:
            // Words in their face's own spacing read as the spacing a face
            // is usually drawn with, about a fifth more than the type size.
            return layer.text.map { .number(Double($0.lineHeight ?? TextContent.usualLineHeight) * 100) }
        case .gradientShift:
            guard let text = layer.text, text.fillPaint != nil else { return nil }
            return .number((text.fillShift ?? 0) * 100)
        case .pathStart:
            return layer.text?.onPath.map { .number($0.startPercent) }
        case .glow:
            return glow.map { .number(Double($0.size)) }
        case .shadowDistance:
            return shadow.map { .number(Double($0.distance)) }
        case .shadowDirection:
            return shadow.map { .number(Double($0.directionDegrees)) }
        case .shadowColor:
            return shadow.map { .color($0.colorHex) }
        case .shadowOpacity:
            return shadow.map { .number($0.opacity * 100) }
        case .glowColor:
            return glow.map { .color($0.colorHex) }
        case .glowOpacity:
            return glow.map { .number($0.opacity * 100) }
        case .borderWidth:
            // A layer with no border is still offered the first one's width at
            // nought (`keyStill`), as with a shadow's size, and a key above
            // nought brings one in (`applied`).
            return border.map { .number(Double($0.width)) }
        case .borderColor:
            return border.map { .color($0.colorHex) }
        case .cropLeft, .cropTop, .cropRight, .cropBottom:
            // Nothing cut away: a keyed crop is measured from the picture as
            // it is drawn, whatever the Crop tool already took off it.
            return layer.supportsContentCrop ? .number(0) : nil
        case .backgroundBlur:
            // Only where there is glass to change, as with a layer blur.
            guard let glass = layer.style.effects.compactMap(\.blur).first(where: { $0.kind == .background })
            else { return nil }
            return .number(Double(glass.radius))
        case .backgroundZoom:
            guard let glass = layer.style.effects.compactMap(\.blur).first(where: { $0.kind == .background })
            else { return nil }
            return .number(glass.zoom)
        case .trimStart, .trimEnd:
            // Only a line that is drawn: a box whose edge is a ring in its
            // Effects list, or a shape with no line at all, has no stroke
            // to draw on.
            guard layer.drawsItsOwnOutline, let trim = layer.strokeTrimForMotion else { return nil }
            return .number((self == .trimStart ? trim.start : trim.end) * 100)
        case .rotationX, .rotationY, .depth, .pivotDepth:
            // Every layer that draws anything can be turned in space; sound
            // has nothing to turn. Flat reads nought.
            guard !layer.isSoundOnly else { return nil }
            return .number((layer.turn3D ?? LayerTurn3D()).value(of: self) ?? 0)
        case .cameraPerspective, .cameraDepth, .cameraX, .cameraY, .cameraZoom, .cameraRoll, .cameraTip,
             .cameraSwing, .cameraFocus, .cameraBlur, .cameraBloom, .cameraHalation,
             .cameraFocalLength, .cameraAperture, .cameraFocusDistance:
            // The camera's, never a layer's (`SceneCamera.current`).
            return nil
        case .lightAngle, .lightAltitude, .lightSoftness, .lightStrength,
             .lightWindow, .lightShimmer, .lightBounce, .lightHaze, .lightShafts, .lightShaftLength,
             .lightHour, .lightExposure, .lightSurround:
            // The scene light's (`SceneLight.current`).
            return nil
        case .gradeTemperature, .gradeTint, .gradeExposure, .gradeContrast, .gradeSaturation,
             .gradeLift, .gradeGamma, .gradeGain, .gradeAccentHue, .gradeAccent, .gradeVignette:
            // The layer's grade, on or off. A picture with none is still
            // offered Saturation at its middle (`keyStill`), as the video
            // mock's catalogue has it, and a key off it brings one in.
            guard !layer.isSoundOnly,
                  let grade = layer.style.effects.compactMap(\.colorGrade).first else { return nil }
            return grade.value(of: self).map { .number($0) }
        case .bloomAmount, .bloomHalation, .bloomFringe:
            // Only where there is a bloom to change, on or off: a clip is not
            // offered a bloom it has not got (a look's grade track has one).
            guard !layer.isSoundOnly,
                  let bloom = layer.style.effects.compactMap(\.bloom).first else { return nil }
            return bloom.value(of: self).map { .number($0) }
        }
    }

    /// The one flat colour this layer reads as, or nil where it paints nothing
    /// of its own. Mirrors what the paint bucket means by "make this that
    /// colour" (`Fill.filled`), so the property the menu offers and the thing
    /// the motion changes can never be two different colours.
    static func paintedColorHex(of layer: Layer) -> String? {
        switch layer.content {
        // Sound paints nothing, so there is no colour of its own to change.
        case .sound: return nil
        case let .annotation(annotation):
            switch annotation.shape {
            case .rectangle, .ellipse: return annotation.fillColorHex ?? annotation.colorHex
            case .line, .arrow, .highlight: return annotation.colorHex
            }
        case let .text(text): return text.colorHex
        case let .path(path): return path.fill?.hex ?? path.paint.hex
        case let .collage(collage): return collage.backdropColorHex
        // Paint is as many colours as were painted with, so no one of them
        // is the layer's.
        case .image, .measure, .zoomCallout, .lens, .group, .paint: return nil
        }
    }

    /// The value written the way a person reads it.
    public func format(_ value: MotionValue) -> String {
        switch (self, value) {
        case let (.rotation, .number(degrees)): return "\(MotionNumber.text(degrees))°"
        case let (.scale, .number(percent)), let (.cameraZoom, .number(percent)),
             let (.cameraBloom, .number(percent)), let (.cameraHalation, .number(percent)):
            return "\(MotionNumber.text(percent))%"
        case let (.opacity, .number(percent)), let (.shadowOpacity, .number(percent)),
             let (.glowOpacity, .number(percent)):
            return "\(MotionNumber.text(percent))%"
        case let (.shadowDirection, .number(degrees)), let (.rotationX, .number(degrees)),
             let (.rotationY, .number(degrees)), let (.cameraPerspective, .number(degrees)),
             let (.cameraRoll, .number(degrees)), let (.cameraTip, .number(degrees)),
             let (.cameraSwing, .number(degrees)),
             let (.lightAngle, .number(degrees)), let (.lightAltitude, .number(degrees)):
            return "\(MotionNumber.text(degrees))°"
        case let (.lightSoftness, .number(share)), let (.lightStrength, .number(share)),
             let (.lightWindow, .number(share)), let (.lightShimmer, .number(share)),
             let (.lightBounce, .number(share)), let (.lightHaze, .number(share)),
             let (.lightShafts, .number(share)), let (.lightShaftLength, .number(share)),
             let (.lightSurround, .number(share)):
            return "\(MotionNumber.text(share * 100))%"
        case let (.lightHour, .number(hour)): return Daylight.words(hour: hour)
        case let (.lightExposure, .number(stops)):
            return "\(stops > 0 ? "+" : "")\(MotionNumber.text(stops)) stops"
        case let (.cropLeft, .number(percent)), let (.cropTop, .number(percent)),
             let (.cropRight, .number(percent)), let (.cropBottom, .number(percent)),
             let (.gradeSaturation, .number(percent)), let (.gradientShift, .number(percent)),
             let (.gradeAccent, .number(percent)), let (.gradeVignette, .number(percent)),
             let (.bloomAmount, .number(percent)), let (.bloomHalation, .number(percent)),
             let (.bloomFringe, .number(percent)),
             let (.pathStart, .number(percent)):
            return "\(MotionNumber.text(percent))%"
        case let (.strokeWidth, .number(points)): return "\(MotionNumber.text(points)) pt"
        case let (.blur, .number(points)), let (.cornerRadius, .number(points)),
             let (.shadow, .number(points)), let (.textSize, .number(points)),
             let (.glow, .number(points)), let (.shadowDistance, .number(points)),
             let (.borderWidth, .number(points)), let (.depth, .number(points)),
             let (.pivotDepth, .number(points)), let (.cameraDepth, .number(points)),
             let (.cameraX, .number(points)), let (.cameraY, .number(points)):
            return "\(MotionNumber.text(points)) pt"
        case let (.position, .point(point)):
            return "\(MotionNumber.text(Double(point.x))), \(MotionNumber.text(Double(point.y)))"
        case let (.color, .color(hex)): return hex
        case let (_, .number(number)): return MotionNumber.text(number)
        case let (_, .point(point)):
            return "\(MotionNumber.text(Double(point.x))), \(MotionNumber.text(Double(point.y)))"
        case let (_, .color(hex)): return hex
        }
    }
}

/// Numbers in a summary, written the way somebody would say them: no trailing
/// zeroes, and never enough decimals to turn a row into a wall of digits.
enum MotionNumber {
    static func text(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        if rounded == rounded.rounded() { return String(Int(rounded)) }
        return String(format: "%g", rounded)
    }
}

// MARK: - What a property's value IS

/// The From and the To of a motion: a number, a place, or a colour.
///
/// One type rather than one motion kind per property, because everything above
/// this — the row, the summary, the blend, the timeline bar in the slice after
/// this one — is the same for all of them, and only the last step of applying
/// it cares which property it was.
public enum MotionValue: Hashable, Codable, Sendable {
    case number(Double)
    case point(CGPoint)
    /// `#RRGGBB` or `#RRGGBBAA`, the same strings the document stores.
    case color(String)

    /// Where this sits `progress` of the way to `other`, or nil where the two
    /// are not the same kind of thing at all. Overshoot is allowed through on
    /// purpose: a back or an elastic curve goes past one and comes home, and
    /// clamping here would quietly turn both of them into ease out.
    public func blended(to other: MotionValue, progress: Double) -> MotionValue? {
        switch (self, other) {
        case let (.number(from), .number(to)):
            return .number(from + (to - from) * progress)
        case let (.point(from), .point(to)):
            return .point(CGPoint(x: from.x + (to.x - from.x) * progress,
                                  y: from.y + (to.y - from.y) * progress))
        case let (.color(from), .color(to)):
            guard let a = RGBA(hex: from), let b = RGBA(hex: to) else { return nil }
            let mix = RGBA(r: a.r + (b.r - a.r) * progress,
                           g: a.g + (b.g - a.g) * progress,
                           b: a.b + (b.b - a.b) * progress,
                           a: a.a + (b.a - a.a) * progress)
            return .color(MotionValue.hex(mix))
        default:
            return nil
        }
    }

    /// `#RRGGBB`, or `#RRGGBBAA` where there is any transparency to keep.
    static func hex(_ color: RGBA) -> String {
        func byte(_ value: Double) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        if byte(color.a) == 255 { return color.hexString }
        return color.hexString + String(format: "%02X", byte(color.a))
    }
}

// MARK: - Curves

/// The one list of curves, named the same way everywhere.
///
/// Settled on the icon pages of the design study: each name is drawn beside its
/// shape, because nobody can tell ease out back from ease out quint by reading,
/// and a curve you draw yourself sits at the end. Video inherits this list
/// rather than keeping one of its own
/// (task `one-set-of-easing-curves-named-the-same-way-ever`).
///
/// The three the design language already had in `tokens.css` are in here under
/// the names people use: `--ease-standard` is Ease in out, `--ease-decel` is
/// Ease out, and `--ease-spring` is what Ease out back is doing.
public enum EasingCurve: Hashable, Codable, Sendable {
    case linear
    case easeInOut
    case easeIn
    case easeOut
    /// A fast start and a long soft landing: `cubic-bezier(0.22, 1, 0.36, 1)`.
    /// What a background or a panel arrives on (`docs/design/video-titles-polish.md`).
    case easeOutQuint
    /// The professional ease: very fast off the mark, then a soft landing,
    /// `cubic-bezier(0.16, 1, 0.3, 1)`. What polished title words arrive on.
    case easeOutExpo
    case easeInOutSine
    case easeOutBack
    case easeOutElastic
    /// Slow off the mark and slow to settle, with no jolt at either end: the
    /// curve a zoom has always eased on (smootherstep). Not on the shared list
    /// the key mock draws; it is offered where it is the default
    /// (task `every-transition-can-be-picked-from-presets-and`).
    case smooth
    /// Jumps rather than slides, in this many equal steps.
    case steps(Int)
    /// One you drew: the two control points of `cubic-bezier(x1,y1,x2,y2)`.
    case custom(x1: Double, y1: Double, x2: Double, y2: Double)
    /// A run between two keys the move glides through (`KeyEase.autoBezier`).
    /// Its shape comes from the keys round it (`AutoBezier.swift`), so it is
    /// said of a run of keys only: choosing it eases both the run's keys
    /// (`LayerMotion.curvingStretch`) and no key ever stores it. With nothing
    /// round it, it starts from rest and settles.
    case autoBezier

    /// The menu, in order. `custom` is not in here: it arrives from the curve
    /// editor at the bottom of the same menu, under "Draw a Curve".
    public static let named: [EasingCurve] = [
        .linear, .easeInOut, .easeIn, .easeOut, .easeOutQuint, .easeOutExpo,
        .easeInOutSine, .easeOutBack, .easeOutElastic, .steps(4),
    ]

    /// How many of `named` are the standard eases, listed before the shaped
    /// ones that overshoot or jump: every curve menu draws its two headings
    /// from this.
    public static let standardCount = 6

    public var title: String {
        switch self {
        case .linear: "Linear"
        case .easeInOut: "Ease in out"
        case .easeIn: "Ease in"
        case .easeOut: "Ease out"
        case .easeOutQuint: "Ease out quint"
        case .easeOutExpo: "Ease out expo"
        case .easeInOutSine: "Ease in out sine"
        case .easeOutBack: "Ease out back"
        case .easeOutElastic: "Ease out elastic"
        case .smooth: "Smooth"
        case let .steps(count): "Steps, \(count)"
        case let .custom(x1, y1, x2, y2):
            "cubic-bezier(\(MotionNumber.text(x1)), \(MotionNumber.text(y1)), "
                + "\(MotionNumber.text(x2)), \(MotionNumber.text(y2)))"
        case .autoBezier: "Auto Bezier"
        }
    }

    /// True for the one you drew, so a row can draw its real shape rather than
    /// print four numbers.
    public var isDrawn: Bool {
        if case .custom = self { return true }
        return false
    }

    /// How far along the change is, `t` of the way through the time.
    ///
    /// Leaves 0 at 0 and lands on 1 at 1 for every curve on the list, which is
    /// what keeps a curve from quietly moving the From and To somebody typed.
    /// In between it is free to overshoot, and two of them do.
    public func value(at t: Double) -> Double {
        let t = min(max(t, 0), 1)
        switch self {
        case .linear:
            return t
        case .easeInOut:
            return EasingCurve.bezier(t, 0.4, 0, 0.2, 1)
        case .easeIn:
            return EasingCurve.bezier(t, 0.4, 0, 1, 1)
        case .easeOut:
            return EasingCurve.bezier(t, 0, 0, 0.2, 1)
        case .easeOutQuint:
            return EasingCurve.bezier(t, 0.22, 1, 0.36, 1)
        case .easeOutExpo:
            return EasingCurve.bezier(t, 0.16, 1, 0.3, 1)
        case .easeInOutSine:
            return -(cos(.pi * t) - 1) / 2
        case .easeOutBack:
            let c1 = 1.70158
            let c3 = c1 + 1
            let p = t - 1
            return 1 + c3 * p * p * p + c1 * p * p
        case .easeOutElastic:
            if t == 0 || t == 1 { return t }
            let c4 = (2 * Double.pi) / 3
            return pow(2, -10 * t) * sin((t * 10 - 0.75) * c4) + 1
        case .smooth:
            return t * t * t * (t * (t * 6 - 15) + 10)
        case let .steps(count):
            let steps = max(1, count)
            if t >= 1 { return 1 }
            return (Double(steps) * t).rounded(.down) / Double(steps)
        case let .custom(x1, y1, x2, y2):
            return EasingCurve.bezier(t, x1, y1, x2, y2)
        case .autoBezier:
            return t * t * (3 - 2 * t)
        }
    }

    /// `cubic-bezier(x1,y1,x2,y2)`, the way a browser evaluates it (`CubicBezier`).
    static func bezier(_ t: Double, _ x1: Double, _ y1: Double,
                       _ x2: Double, _ y2: Double) -> Double {
        CubicBezier.value(t, x1, y1, x2, y2)
    }
}

// MARK: - What a turn turns AROUND

/// The point a rotation turns the layer about.
///
/// A bell that swings hangs from its MOUNT, not from its middle. Put the pivot
/// in the middle and the top of the bell swings one way while the bottom
/// swings the other, which reads as a bobblehead: nothing about the two angles
/// is wrong, the pivot is. So a rotation carries one of these from the moment
/// it exists, and it is a handle on the picture rather than a field somebody
/// has to know to go looking for.
///
/// It is kept as a FRACTION of the layer's own box rather than as a place on
/// the canvas, and that is the whole design:
///
/// - move the bell and its mount comes with it, instead of the swing tearing
///   loose from the drawing;
/// - resize it and the mount stays where it was on the shape;
/// - the named spots are ordinary values rather than a second kind of thing —
///   the middle IS `(0.5, 0.5)`, the top edge IS `(0.5, 0)`.
///
/// Nothing clamps it into `0...1`. A mount is very often ABOVE the shape that
/// swings, which is a negative y, and that is the case the feature exists for.
public struct MotionPivot: Hashable, Codable, Sendable {

    /// Where the point sits across the layer's box, as a fraction of it.
    /// `(0, 0)` is the box's top-left corner, because the document model is
    /// top-left origin, and `(0.5, 0.5)` is its middle.
    public var unit: CGPoint

    /// A PLACE rather than a fraction, where the turn is about the middle of
    /// the artboard the layer is drawn on: stated in the space the layer's own
    /// box is stated in, so for a shape in an icon frame (12, 12) is the middle
    /// of a 24 unit icon. Nil on every pivot that is a spot on the layer, so
    /// those read back byte for byte the same.
    ///
    /// A spinner is the reason. An arc's own middle is not the middle of the
    /// circle it belongs to, so an arc turned about its own box orbits; and a
    /// fraction of the arc's box would wander off the icon's middle the moment
    /// the arc was nudged or reshaped. A place does not.
    public var artboard: CGPoint?

    public init(unit: CGPoint) { self.unit = unit }

    /// The middle of the artboard, `point`, for a layer whose box is `box`.
    /// `unit` keeps the fraction it is of that box today, which is only ever
    /// read if the place is let go of.
    public static func artboard(at point: CGPoint, in box: CGRect) -> MotionPivot {
        var pivot = MotionPivot(at: point, in: box)
        pivot.artboard = point
        return pivot
    }

    /// True where the turn is about the artboard rather than a spot on the
    /// layer.
    public var isOnArtboard: Bool { artboard != nil }

    /// What the Around menu calls it. The mock's word (`icon-loop-wt.html`,
    /// `#miArtCenter`).
    public static let artboardTitle = "Artboard"

    /// Where a drag on the crosshair lets go of it, at `point` on a layer
    /// whose box is `box`.
    ///
    /// The two middles a person aims at pull it in: the artboard's, where
    /// there is one, and the shape's own. Each reaches `reach` (document
    /// points, worked out from the zoom by the canvas); the nearer wins and a
    /// dead heat goes to the shape, whose middle follows it about. Anywhere
    /// else is exactly where the hand let go.
    public static func dragged(to point: CGPoint, in box: CGRect,
                               artboard: MotionPivot?, reach: CGFloat) -> MotionPivot {
        func distance(_ other: CGPoint) -> CGFloat { hypot(other.x - point.x, other.y - point.y) }
        let own = distance(centre.point(in: box))
        let board = artboard.map { distance($0.point(in: box)) } ?? .infinity
        if own <= reach, own <= board { return centre }
        if let artboard, board <= reach { return artboard }
        return MotionPivot(at: point, in: box)
    }

    /// The pivot that puts this place on the canvas at that fraction of
    /// `box` — what a drag on the handle and a number typed into the row both
    /// hand in.
    ///
    /// A box with no width or no height cannot say where along itself a point
    /// is, so that axis answers the middle: the alternative is a NaN, and a
    /// NaN in the pivot goes straight into the render transform and takes the
    /// layer off the canvas.
    public init(at point: CGPoint, in box: CGRect) {
        let standard = box.standardized
        self.unit = CGPoint(
            x: standard.width > 0 ? (point.x - standard.minX) / standard.width : 0.5,
            y: standard.height > 0 ? (point.y - standard.minY) / standard.height : 0.5)
    }

    /// Where this lands on a layer whose box is `box`, in the space that box
    /// is stated in.
    public func point(in box: CGRect) -> CGPoint {
        if let artboard { return artboard }
        let standard = box.standardized
        return CGPoint(x: standard.minX + standard.width * unit.x,
                       y: standard.minY + standard.height * unit.y)
    }

    /// The three spots worth a name.
    ///
    /// Deliberately short. Everything else is a drag or two typed numbers, and
    /// a menu of nine corners and edges is a menu nobody reads: what a person
    /// wants by NAME is the middle they started at, the top a thing hangs
    /// from, and the bottom a thing stands on.
    public enum Named: String, CaseIterable, Hashable, Codable, Sendable {
        case centre
        case topCentre
        case bottomCentre

        public var title: String {
            switch self {
            case .centre: "Its centre"
            case .topCentre: "Top centre"
            case .bottomCentre: "Bottom centre"
            }
        }

        public var pivot: MotionPivot {
            switch self {
            case .centre: MotionPivot(unit: CGPoint(x: 0.5, y: 0.5))
            case .topCentre: MotionPivot(unit: CGPoint(x: 0.5, y: 0))
            case .bottomCentre: MotionPivot(unit: CGPoint(x: 0.5, y: 1))
            }
        }
    }

    public static let centre = Named.centre.pivot
    public static let topCentre = Named.topCentre.pivot
    public static let bottomCentre = Named.bottomCentre.pivot

    /// The spot this is sitting on, or nil where it is somewhere of its own.
    /// It is asked after every drag, so a drag that happens to land on the top
    /// edge reads back as "Top centre" rather than as a pair of numbers that
    /// happen to mean it.
    public var named: Named? {
        guard artboard == nil else { return nil }
        return Named.allCases.first { spot in
            let other = spot.pivot.unit
            return abs(other.x - unit.x) < 0.0005 && abs(other.y - unit.y) < 0.0005
        }
    }

    /// What the Around row reads when it is not showing numbers.
    public var title: String {
        isOnArtboard ? Self.artboardTitle : named?.title ?? "Custom"
    }

    /// The way to a point no menu can name: the Around menu's last row, the
    /// move button beside it, and Y all hand you the pivot, and the next press
    /// on the canvas puts it down under the pointer (a drag carries it on).
    /// The words and the key are the mock's (`icon-animate-wt.html`,
    /// `#oriMenu`, `#btnPickOrigin`).
    public enum PlaceOnCanvas {
        public static let menuTitle = "Somewhere else\u{2026}"
        /// No tool answers it, and the timeline leaves it to the canvas.
        public static let key: Character = "y"
        public static let buttonHelp = "Move the pivot on the canvas (Y)"
        /// The same command in the menu bar, where every command lives with
        /// its key.
        public static let menuBarTitle = "Move the Pivot"
    }
}

// MARK: - When, and how long

/// The two numbers that say WHEN a motion happens: how long after the top of
/// the cycle it starts, and how long it takes.
///
/// One type, because the timing strip in the slice after this one draws a bar
/// whose left edge is the start and whose width is the duration: they are the
/// same two numbers and moving either has to move both.
public struct MotionTiming: Hashable, Codable, Sendable {
    public private(set) var startMS: Int
    public private(set) var durationMS: Int

    /// A start is never before the top of the cycle and a duration is never
    /// nought, whatever gets typed into either box: nought would be a division
    /// by nought at the one place that has to be safe, the frame loop.
    public init(startMS: Int, durationMS: Int) {
        self.startMS = max(0, startMS)
        self.durationMS = max(1, durationMS)
    }

    /// When this motion is over, measured from the top of the cycle.
    public var endMS: Int { startMS + durationMS }

    /// The same stretch, moved along the clock. What turns a motion's own
    /// timing into where it happens on the DOCUMENT's timeline
    /// (`Layer.motionShiftMS`).
    public func shifted(byMS ms: Int) -> MotionTiming {
        MotionTiming(startMS: startMS + ms, durationMS: durationMS)
    }

    public mutating func setStart(_ ms: Int) { startMS = max(0, ms) }
    public mutating func setDuration(_ ms: Int) { durationMS = max(1, ms) }
}

/// What happens after a motion has played once.
///
/// The mock's panel offered Once, 3 times and Forever, and its own bell swung
/// out and back inside one cycle, which none of those three can say. Rather
/// than a seventh field, the answer lives here, because "what happens after it
/// plays" is one question: a one way repeat snaps back to the start every
/// cycle, which is a jump cut, and there and back is what an icon nearly always
/// wants.
public enum MotionRepeat: Hashable, Codable, Sendable {
    case once
    case times(Int)
    case forever
    case foreverThereAndBack
    /// Keys on a picture's repeating lap, as they PLAY: once a lap, for ever.
    /// Never written down and never offered. Keys are stored as `once` so
    /// they are keys wherever they are read, and this is what a drawing or an
    /// export turns them into (`PhotonzDocument.lappingKeys`).
    case everyLap

    /// What the Repeat menu offers, in order.
    public static let choices: [MotionRepeat] = [.once, .times(3), .forever, .foreverThereAndBack]

    public var title: String {
        switch self {
        case .once: "Once"
        case let .times(count): "\(count) times"
        case .forever: "Forever"
        case .foreverThereAndBack: "Forever, there and back"
        case .everyLap: "Every lap"
        }
    }

    /// True where the motion goes out and comes home inside one cycle.
    public var reverses: Bool { self == .foreverThereAndBack }

    /// True where the motion repeats every one of its own lengths rather than
    /// once a lap. The mock: "with Forever on it, a length becomes a rate", so
    /// Over says how long one turn takes. Only one way Forever: there and back
    /// lands home every lap, so a lap longer than it is a rest at home, and the
    /// lag between two swings is what the shared lap keeps.
    public var keepsItsOwnPace: Bool { self == .forever }

    /// How many cycles it plays, or nil for ever.
    public var cycles: Int? {
        switch self {
        case .once: 1
        case let .times(count): max(1, count)
        case .forever, .foreverThereAndBack, .everyLap: nil
        }
    }
}

// MARK: - A value nailed down part way through

/// One value a property is nailed to part way through a motion.
///
/// **This is what a punch-in forced, and it is general.** A move that goes out
/// and comes back is not two motions on one property — one property is still
/// one answer — it is one motion with more than two keys on it. From and To are
/// the first and the last of them; these are the ones in between, and a gap
/// between two stops holding the same value is a HOLD, which is what a camera
/// does when it has arrived somewhere and stays.
///
/// Measured in the same clock as `MotionTiming`, and always inside it: a stop
/// outside the span is a key on a lane the bar does not cover, which is a
/// number nothing can draw.
public struct MotionStop: Hashable, Codable, Sendable {
    public var atMS: Int
    public var value: MotionValue
    /// How the value arrives at this key and leaves it, where somebody has
    /// said (`KeyEase`). Nil follows the motion's own curve, which is every
    /// key written before keys could be eased, so those read back unchanged.
    public var ease: KeyEase?
    /// Where this key's Bezier handles are, once somebody has drawn them
    /// (`KeyHandles`). Nil on every key nobody has, so those encode nothing new.
    public var handles: KeyHandles?
    /// How the path LEAVING this key bends on its way to the next one, where
    /// somebody has bent it (`MotionPathSegment.bend`). Only a move has a
    /// path; nil is a straight run, which is every key nobody has bent, so
    /// those encode nothing new.
    public var bend: CGPoint?
    /// The curve the stretch LEAVING this key runs on, where somebody picked
    /// one for the stretch that a pair of keys cannot say (a bounce, steps:
    /// `StretchCurve`). It wins over both keys' eases until either key is
    /// eased again. Nil on every stretch nobody has, so those encode nothing new.
    public var curve: EasingCurve?

    public init(atMS: Int, value: MotionValue, ease: KeyEase? = nil, handles: KeyHandles? = nil,
                bend: CGPoint? = nil, curve: EasingCurve? = nil) {
        self.atMS = atMS
        self.value = value
        self.ease = ease
        self.handles = handles
        self.bend = bend
        self.curve = curve
    }

    /// The control point of the stretch LEAVING this key, in that stretch's
    /// unit square: `x1, y1` of its cubic Bezier.
    func leavingHandle(_ fallback: KeyEase) -> CGPoint {
        let ease = self.ease ?? fallback
        if ease == .bezier, let handles { return handles.leaving }
        return KeyHandles.implied(by: ease == .bezier ? .easeInAndOut : ease).leaving
    }

    /// The control point of the stretch ARRIVING at this key, in that
    /// stretch's unit square: `x2, y2` of its cubic Bezier.
    func arrivingHandle(_ fallback: KeyEase) -> CGPoint {
        let ease = self.ease ?? fallback
        if ease == .bezier, let handles { return handles.arriving }
        return KeyHandles.implied(by: ease == .bezier ? .easeInAndOut : ease).arriving
    }
}

/// A key's two Bezier handles (task `a-layer-s-track-opens-into-one-lane-per-
/// keyed-va`): the curve view's handles, one either side of the key.
///
/// Each is stated in the unit square of the stretch it shapes, the way CSS
/// states `cubic-bezier`: `leaving` is `x1, y1` of the stretch that leaves this
/// key, `arriving` is `x2, y2` of the stretch that arrives at it. So a handle
/// stays the same shape when its keys are dragged further apart or given new
/// values, and time never runs backwards: `x` is kept between 0 and 1.
public struct KeyHandles: Hashable, Codable, Sendable {
    public var arriving: CGPoint
    public var leaving: CGPoint

    public init(arriving: CGPoint, leaving: CGPoint) {
        self.arriving = CGPoint(x: min(max(arriving.x, 0), 1), y: arriving.y)
        self.leaving = CGPoint(x: min(max(leaving.x, 0), 1), y: leaving.y)
    }

    /// Where the handles of a key eased any other way sit: exactly the curves
    /// `EasingCurve` already plays for those eases, so turning a key into a
    /// Bezier one changes nothing until a handle is dragged.
    public static func implied(by ease: KeyEase) -> KeyHandles {
        KeyHandles(arriving: ease.easesIn ? CGPoint(x: 0.2, y: 1) : CGPoint(x: 1, y: 1),
                   leaving: ease.easesOut ? CGPoint(x: 0.4, y: 0) : CGPoint(x: 0, y: 0))
    }
}

/// Which of a key's two handles.
public enum KeyHandleSide: String, Hashable, Sendable {
    case arriving, leaving
}

/// How a value moves through one key: a key's right-click in Premiere
/// (Temporal Interpolation), under Premiere's names and with Premiere's
/// meaning. **Ease In is how it ARRIVES at the key, Ease Out is how it LEAVES**,
/// so a move that should settle into place gets Ease In on the key it lands on.
///
/// Each stretch between two keys is shaped by both of them: it leaves slowly
/// where the left key eases out, and arrives slowly where the right key eases
/// in. That is what makes the choice per key rather than per stretch, and it
/// is why the last key can be eased at all.
public enum KeyEase: String, Hashable, Codable, Sendable, CaseIterable {
    case linear
    case easeIn
    case easeOut
    case easeInAndOut
    /// The value stays where this key puts it until the next key, and then
    /// jumps: Premiere's Hold.
    case hold
    /// Shaped by the key's own handles in the curve view (`KeyHandles`).
    case bezier
    /// The move keeps going through this key without stopping or turning a
    /// corner: Premiere's Auto Bezier. How fast it passes is worked out from
    /// the keys either side, so a drift keyed at a few moments glides on one
    /// path (`AutoBezier.swift`).
    case autoBezier

    public var title: String {
        switch self {
        case .linear: "Linear"
        case .easeIn: "Ease In"
        case .easeOut: "Ease Out"
        case .easeInAndOut: "Ease In and Out"
        case .hold: "Hold"
        case .bezier: "Bezier"
        case .autoBezier: "Auto Bezier"
        }
    }

    /// Its row in a key's menu: Premiere's name, and for Auto Bezier, whose
    /// name says nothing to anyone else, what it does.
    public var menuTitle: String { self == .autoBezier ? "\(title) (Glide Through)" : title }

    /// Slows as it arrives at the key.
    public var easesIn: Bool { self == .easeIn || self == .easeInAndOut }
    /// Slows as it leaves the key.
    public var easesOut: Bool { self == .easeOut || self == .easeInAndOut }

    public init(easesIn: Bool, easesOut: Bool) {
        switch (easesIn, easesOut) {
        case (true, true): self = .easeInAndOut
        case (true, false): self = .easeIn
        case (false, true): self = .easeOut
        case (false, false): self = .linear
        }
    }

    /// What a key nobody has eased does under a motion's curve: the curve's
    /// slow start is the left key easing out, its slow end the right key
    /// easing in. A curve with no such reading (a bounce, steps) counts as
    /// easing both ways, the nearest of the four.
    public init(following curve: EasingCurve) {
        // (`hold` and `bezier` are only ever chosen, never read off a curve.)
        switch curve {
        case .linear, .steps: self = .linear
        case .easeIn: self = .easeOut
        case .easeOut, .easeOutQuint, .easeOutExpo: self = .easeIn
        default: self = .easeInAndOut
        }
    }

    /// The curve a stretch runs on, from how its two keys say to move.
    static func curve(leaving left: KeyEase, arriving right: KeyEase) -> EasingCurve {
        switch (left.easesOut, right.easesIn) {
        case (true, true): .easeInOut
        case (true, false): .easeIn
        case (false, true): .easeOut
        case (false, false): .linear
        }
    }
}

// MARK: - One motion

/// One property of one layer, changing over time.
///
/// Read exactly the way an entry in the Effects list is read: a switch, a name,
/// a small drawing and a summary you can say out loud. The difference is only
/// what a row MEANS. An Effects row is something the layer paints; this is
/// something about the layer that changes.
public struct LayerMotion: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public var property: MotionProperty
    public var from: MotionValue
    public var to: MotionValue
    public var timing: MotionTiming
    /// The keys BETWEEN From and To, where there are any.
    ///
    /// Nil on everything that simply goes from one value to another, which is
    /// nearly everything, so a document written before a move could hold in the
    /// middle reads back byte for byte the same (`MotionStop`).
    public var stops: [MotionStop]?
    public var curve: EasingCurve
    /// How the value moves through From and To, where somebody has eased
    /// those keys (`KeyEase`). The keys in between carry their own.
    public var fromEase: KeyEase?
    public var toEase: KeyEase?
    /// The Bezier handles of From and To, where somebody has drawn them
    /// (`KeyHandles`). The keys in between carry their own.
    public var fromHandles: KeyHandles?
    public var toHandles: KeyHandles?
    /// How the path leaving From bends (`MotionStop.bend`). To has no path
    /// leaving it, and the keys in between carry their own.
    public var fromBend: CGPoint?
    /// The curve the stretch leaving From runs on, where somebody picked one
    /// for it (`MotionStop.curve`).
    public var fromCurve: EasingCurve?
    public var repeats: MotionRepeat
    /// What a TURN turns around, and nil on everything else: a fade and a
    /// slide have no axis, and a pivot sitting unused on one would be a number
    /// the row cannot explain. Optional so that a motion written before pivots
    /// existed reads back untouched, and nil means the middle, which is what
    /// it drew then (`turnsAbout`).
    public var pivot: MotionPivot?
    /// The last pivot of your own this turn left for a named spot, which is
    /// what the Around menu's Custom puts back (`CustomChoice`). Nil until
    /// there has been one, so a document that never had one reads back byte
    /// for byte the same.
    public var ownPivot: MotionPivot?
    /// The last curve you drew for this motion, which the Curve menu's Drawn
    /// puts back after a named curve has been tried in its place.
    public var ownCurve: EasingCurve?
    /// The switch on the row. Off keeps every number on it and stops it
    /// moving, which is the same bargain the eye on an effect strikes:
    /// with-and-without is the thing you do constantly, so it is the gesture
    /// that keeps your work.
    public var isOn: Bool
    /// Which shadow, glow or border a value of one of those moves, counting
    /// from nought among the layer's entries of that kind: 2 is "Shadow 3".
    /// Nil is the first, which is every key written before a layer's second
    /// shadow could be keyed, so those read back byte for byte the same and
    /// keep moving the shadow they always moved (`effectOrdinal`).
    public var effect: Int?

    /// Which of its kind this moves, the first where nothing has said.
    public var effectOrdinal: Int { max(0, effect ?? 0) }

    public init(id: UUID = UUID(), property: MotionProperty,
                from: MotionValue, to: MotionValue,
                timing: MotionTiming, curve: EasingCurve = .linear,
                repeats: MotionRepeat = .foreverThereAndBack, isOn: Bool = true,
                pivot: MotionPivot? = nil, stops: [MotionStop]? = nil,
                fromEase: KeyEase? = nil, toEase: KeyEase? = nil,
                fromHandles: KeyHandles? = nil, toHandles: KeyHandles? = nil,
                effect: Int? = nil) {
        self.id = id
        // Only a shadow, glow or border value names one of its kind, and the
        // first is written as nothing at all.
        self.effect = property.effectKind != nil && (effect ?? 0) > 0 ? effect : nil
        self.fromEase = fromEase
        self.toEase = toEase
        self.fromHandles = fromHandles
        self.toHandles = toHandles
        self.property = property
        self.from = from
        self.to = to
        self.timing = timing
        self.stops = stops.flatMap { $0.isEmpty ? nil : $0 }
        self.curve = curve
        self.repeats = repeats
        self.isOn = isOn
        self.pivot = pivot
    }

    /// This motion re-timed, with everything nailed down inside it carried
    /// along.
    ///
    /// Dragging a bar on the timing strip moves and stretches the span, and a
    /// stop is stated in the same clock the span is, so leaving the stops where
    /// they were would slide a hold out of the move that owns it — or right off
    /// the end of it. They travel in proportion instead, which is what dragging
    /// the bar looks like it is doing: the whole move, later or slower.
    public func retimed(to timing: MotionTiming) -> LayerMotion {
        var moved = self
        moved.timing = timing
        guard let stops, !stops.isEmpty, self.timing.durationMS > 0 else { return moved }
        let stretch = Double(timing.durationMS) / Double(self.timing.durationMS)
        moved.stops = stops.map {
            let along = Double($0.atMS - self.timing.startMS) * stretch
            var stop = $0
            stop.atMS = timing.startMS + Int(along.rounded())
            return stop
        }
        return moved
    }

    /// The point this turn turns about, with the middle standing in wherever
    /// nothing has been said. One place asks the question so nothing can read
    /// nil as "do not pivot at all".
    public var turnsAbout: MotionPivot { pivot ?? .centre }

    // MARK: What it is at a given millisecond

    /// The value this property has `ms` into the preview, with the whole
    /// picture's cycle being `cycleMS` long.
    ///
    /// The clock is one cycle in milliseconds and it wraps, which is what an
    /// icon is: it repeats. A video finishes, and that is why the study is
    /// explicit that the two cannot share a ruler.
    public func value(atMS ms: Int, cycleMS: Int) -> MotionValue {
        value(atMS: ms, cycleMS: cycleMS, keys: nil)
    }

    /// The same, with this motion's own `keys` already in hand, for a walk
    /// along many moments that would otherwise gather them once a moment.
    func value(atMS ms: Int, cycleMS: Int, keys gathered: [MotionStop]?) -> MotionValue {
        guard isOn else { return from }
        let elapsed = max(0, ms)
        if repeats.keepsItsOwnPace {
            // Waits for its start once, then goes round every `durationMS`
            // whatever the lap is: tied to the lap, a spinner shorter than it
            // would sit at 360 degrees until the lap came round, a stutter
            // every turn, and one longer would be cut off and jump.
            guard elapsed > timing.startMS else { return from }
            let turn = max(1, timing.durationMS)
            let local = (elapsed - timing.startMS) % turn
            return value(atProgress: Double(local) / Double(turn), keys: gathered)
        }
        let cycle = max(1, cycleMS)
        let iteration = elapsed / cycle
        if let cycles = repeats.cycles, iteration >= cycles {
            // It has played the number of times it was asked to and stays
            // where it landed. There and back always lands home, so this is
            // only ever reached by Once and N times.
            return repeats.reverses ? from : to
        }
        let local = elapsed % cycle
        if local <= timing.startMS { return from }
        if local >= timing.endMS { return repeats.reverses ? from : to }

        var progress = Double(local - timing.startMS) / Double(timing.durationMS)
        if repeats.reverses {
            // Out to To at the half way mark and home by the end, so the next
            // cycle starts exactly where the last one ended and there is no
            // seam to see.
            progress = progress < 0.5 ? progress * 2 : (1 - progress) * 2
        }
        return value(atProgress: progress, keys: gathered)
    }

    /// Every key on this motion, first to last: From at the start, whatever was
    /// nailed down in between, To at the end.
    ///
    /// Stops outside the span are dropped rather than clamped, because a key
    /// dragged past the end of the bar means the bar should have been longer,
    /// and silently piling several onto the last millisecond would draw one key
    /// where there were three.
    public var keys: [MotionStop] {
        var list = [MotionStop(atMS: timing.startMS, value: from, ease: fromEase, handles: fromHandles,
                               bend: fromBend, curve: fromCurve)]
        let between = stops ?? []
        list.reserveCapacity(between.count + 2)
        // They are kept in order, and a motion can hold thousands read many
        // times a second: only a file that says otherwise is sorted.
        let inOrder = zip(between, between.dropFirst()).allSatisfy { $0.atMS <= $1.atMS }
        for stop in inOrder ? between : between.sorted(by: { $0.atMS < $1.atMS })
        where stop.atMS > timing.startMS && stop.atMS < timing.endMS {
            list.append(stop)
        }
        list.append(MotionStop(atMS: timing.endMS, value: to, ease: toEase, handles: toHandles))
        return list
    }

    /// This motion with the key at `index` among the ones BETWEEN its ends
    /// moved to `ms`, and every other number on it left alone.
    ///
    /// What dragging a mark on the timing strip writes down. It is about WHEN
    /// and never about what: the key keeps its value, the two ends keep theirs,
    /// and the span is untouched, which is exactly what a bar drag does not do.
    ///
    /// The moment is kept inside the span, and the stops come back in order, so
    /// a key carried past its neighbour settles beside it rather than swapping
    /// the two over and drawing a different move.
    public func movingKey(_ index: Int, toMS ms: Int) -> LayerMotion {
        var middle = Array(keys.dropFirst().dropLast())
        guard middle.indices.contains(index) else { return self }
        middle[index].atMS = min(max(ms, timing.startMS + 1), timing.endMS - 1)
        // Anything already outside the span is left where it is rather than
        // quietly dropped: it is not drawn and it does not play, but losing it
        // on an unrelated drag would be an edit nobody asked for.
        let outside = (stops ?? []).filter { $0.atMS <= timing.startMS || $0.atMS >= timing.endMS }
        var moved = self
        moved.stops = (middle + outside).sorted { $0.atMS < $1.atMS }
        return moved
    }

    /// The value this motion has a fraction of the way along its span.
    ///
    /// One segment between each pair of keys, each eased by the motion's own
    /// curve, so a two-key motion is exactly what it always was and a longer
    /// one leans in and settles at every key rather than only at the ends. Two
    /// keys holding the same value make a segment that does not move, which is
    /// the HOLD, and it costs nothing to draw.
    func value(atProgress progress: Double, keys gathered: [MotionStop]? = nil) -> MotionValue {
        let list = gathered ?? keys
        guard list.count > 2 else {
            if let glided = autoBezierValue(keys: list, segment: 0, local: progress) { return glided }
            let shaped = segmentCurve(leaving: list[0], arriving: list[list.count - 1])
            return travelled(from: list[0], to: list[list.count - 1], progress: shaped.value(at: progress)) ?? from
        }
        let at = Double(timing.startMS) + progress * Double(timing.durationMS)
        // The first stretch that ends after this moment, or the last: found by
        // halving, so a motion of thousands of keys costs what one of ten does.
        var index = 0, last = list.count - 2
        while index < last {
            let middle = (index + last) / 2
            if at < Double(list[middle + 1].atMS) { last = middle } else { index = middle + 1 }
        }
        let left = list[index]
        let right = list[index + 1]
        let span = Double(right.atMS - left.atMS)
        guard span > 0 else { return right.value }
        let local = min(max((at - Double(left.atMS)) / span, 0), 1)
        if let glided = autoBezierValue(keys: list, segment: index, local: local) { return glided }
        let shaped = segmentCurve(leaving: left, arriving: right)
        return travelled(from: left, to: right, progress: shaped.value(at: local)) ?? left.value
    }

    /// The curve the stretch between two keys runs on: the motion's own where
    /// neither key has been eased, which is every motion made before keys
    /// could be, and otherwise what the two keys say (`KeyEase`).
    func segmentCurve(leaving left: MotionStop, arriving right: MotionStop) -> EasingCurve {
        if let chosen = left.curve { return chosen }
        if left.ease == nil, right.ease == nil { return curve }
        let fallback = KeyEase(following: curve)
        let leaving = left.ease ?? fallback
        let arriving = right.ease ?? fallback
        // A held key keeps its value for the whole stretch and the next key's
        // value arrives on the next key's own frame.
        if leaving == .hold { return .steps(1) }
        if leaving == .bezier || arriving == .bezier {
            let a = left.leavingHandle(fallback)
            let b = right.arrivingHandle(fallback)
            return .custom(x1: Double(a.x), y1: Double(a.y), x2: Double(b.x), y2: Double(b.y))
        }
        return KeyEase.curve(leaving: leaving, arriving: arriving)
    }

    /// True once this motion has stopped moving for good, so the preview can
    /// stop drawing frames rather than burning them on a finished icon.
    public func hasSettled(atMS ms: Int, cycleMS: Int) -> Bool {
        guard isOn else { return true }
        guard let cycles = repeats.cycles else { return false }
        return max(0, ms) >= cycles * max(1, cycleMS)
    }

    // MARK: What the row says

    /// The row, read back as a sentence about the drawing: what it goes from,
    /// what it goes to, how long that takes, and how late it starts when it
    /// does not start at the top.
    public var summary: String {
        let seconds = MotionNumber.text(Double(timing.durationMS) / 1000)
        var text: String
        if let middle = stops?.sorted(by: { $0.atMS < $1.atMS }), !middle.isEmpty {
            // A move with keys in the middle is read as the journey it is
            // rather than as its two ends, which on a punch-in that comes back
            // out would otherwise read "100% → 100%" and look like nothing.
            let steps = ([from] + middle.map(\.value) + [to]).map { property.format($0) }
            text = steps.joined(separator: " → ") + " over \(seconds)s"
        } else {
            text = "\(property.format(from)) → \(property.format(to)) over \(seconds)s"
        }
        if timing.startMS > 0 {
            text += ", after \(MotionNumber.text(Double(timing.startMS) / 1000))s"
        }
        return text
    }

    // MARK: What a fresh one starts as

    /// A motion just added to this layer.
    ///
    /// It ALREADY MOVES. The mock seeds From and To at the value the layer has
    /// now, so its own row reads "0° → 0°": add a motion and nothing whatsoever
    /// happens, which is a feature that looks broken on the first press. These
    /// start at something worth watching and get tuned from there.
    ///
    /// `inIcon` says the layer is drawn inside an icon frame. There a ring or
    /// an arc given Rotation is a spinner, so it arrives as one.
    public static func starting(_ property: MotionProperty, on layer: Layer,
                                inIcon: Bool = false) -> LayerMotion {
        let current = property.current(of: layer)
        // **A document finishes; an icon repeats.** A motion added to something
        // that occupies a stretch of a timeline plays ONCE and stays where it
        // landed, because a blur that came on over a second and then quietly
        // took itself back off again is not what anybody meant by a blur coming
        // on. Everything without a stretch keeps the icon's own answer, which
        // is there and back for ever, because that is what an icon is.
        let plays: MotionRepeat = layer.occupiesTime ? .once : .foreverThereAndBack
        switch property {
        case .rotation:
            // The swing: out one way, through where it was drawn, and back.
            // Measured from the angle the layer is ALREADY at, so a shape
            // somebody turned on purpose does not jerk upright the moment it
            // is told to move.
            let angle = if case let .number(number) = current ?? .number(0) { number } else { 0.0 }
            // **A ring in an icon is a spinner.** The mock (icon-loop-wt.html
            // step 3) has it arrive at a full turn, Linear, Forever, over the
            // 1.2 s it draws, "because that is what you would have typed". A
            // swing on a ring is a shape rocking that nobody asked for. A
            // stretch of a timeline still finishes, so that keeps its swing.
            if inIcon, layer.isRingOrArc, !layer.occupiesTime {
                return LayerMotion(property: .rotation,
                                   from: .number(angle), to: .number(angle + 360),
                                   timing: MotionTiming(startMS: 0, durationMS: 1200),
                                   curve: .linear, repeats: .forever, pivot: .centre)
            }
            // The pivot arrives WITH it, on the middle of the layer, and the
            // handle for it is on the picture the same instant. That is
            // deliberately the wrong answer for a bell — it rocks like a
            // bobblehead — and the one drag that repairs it is the argument
            // for the whole feature.
            return LayerMotion(property: .rotation,
                               from: .number(angle - 12), to: .number(angle + 12),
                               timing: MotionTiming(startMS: 0, durationMS: 900),
                               curve: .easeInOutSine, repeats: plays, pivot: .centre)
        case .scale:
            return LayerMotion(property: .scale, from: .number(100), to: .number(120),
                               timing: MotionTiming(startMS: 0, durationMS: 600),
                               curve: .easeInOut, repeats: plays)
        case .opacity:
            // Fades out from wherever it is now, and a layer that is already
            // invisible fades IN instead: either way something happens.
            let now = if case let .number(number) = current ?? .number(100) { number } else { 100.0 }
            return LayerMotion(property: .opacity, from: .number(now),
                               to: .number(now > 1 ? 0 : 100),
                               timing: MotionTiming(startMS: 0, durationMS: 600),
                               curve: .easeInOut, repeats: plays)
        case .position:
            let origin = layer.frame.origin
            // Up and back by a handful of points: enough to see at icon size,
            // small enough not to leave the artboard.
            return LayerMotion(property: .position,
                               from: .point(origin),
                               to: .point(CGPoint(x: origin.x, y: origin.y - 8)),
                               timing: MotionTiming(startMS: 0, durationMS: 600),
                               curve: .easeInOut, repeats: plays)
        case .strokeWidth:
            let width = if case let .number(number) = current ?? .number(1) { number } else { 1.0 }
            return LayerMotion(property: .strokeWidth, from: .number(width),
                               to: .number((width * 2 * 10).rounded() / 10),
                               timing: MotionTiming(startMS: 0, durationMS: 600),
                               curve: .easeInOut, repeats: plays)
        case .blur:
            // Comes ON, from clear to the softness the layer is already
            // wearing: that is the shot going out of focus, which is what
            // somebody asking for a blur over time nearly always means. The
            // other direction is one swap of two numbers away.
            let radius = if case let .number(number) = current ?? .number(8) { number } else { 8.0 }
            return LayerMotion(property: .blur, from: .number(0),
                               to: .number(radius > 0 ? radius : 8),
                               timing: MotionTiming(startMS: 0, durationMS: 1000),
                               curve: .easeInOut, repeats: plays)
        case .color:
            // The one property whose second value nobody can guess, so it
            // starts where the layer is and waits for the colour you mean.
            let hex = if case let .color(hex) = current ?? .color("#000000") { hex } else { "#000000" }
            return LayerMotion(property: .color, from: .color(hex), to: .color(hex),
                               timing: MotionTiming(startMS: 0, durationMS: 600),
                               curve: .easeInOut, repeats: plays)
        case .cornerRadius, .shadow, .textSize:
            // Reached through a key diamond rather than the plus, but a motion
            // of any property can be asked for, so these start from what the
            // layer has and grow by half: something to see, tuned from there.
            let now = if case let .number(number) = current ?? .number(0) { number } else { 0.0 }
            let to = now > 0 ? (now * 1.5 * 10).rounded() / 10 : 12
            return LayerMotion(property: property, from: .number(now), to: .number(to),
                               timing: MotionTiming(startMS: 0, durationMS: 600),
                               curve: .easeInOut, repeats: plays)
        case .fontWeight:
            // The words thicken from a light cut to where they are set, the
            // way a headline lands heavy.
            let now = if case let .number(number) = current ?? .number(400) { number } else { 400.0 }
            return LayerMotion(property: .fontWeight, from: .number(max(100, now - 400)), to: .number(now),
                               timing: MotionTiming(startMS: 0, durationMS: 800),
                               curve: .easeOut, repeats: plays)
        case .fontStretch:
            // The letters open out wide from where they are set.
            let now = if case let .number(number) = current ?? .number(100) { number } else { 100.0 }
            return LayerMotion(property: .fontStretch, from: .number(now),
                               to: .number(min(TextContent.stretchRange.upperBound, now + 40)),
                               timing: MotionTiming(startMS: 0, durationMS: 1200),
                               curve: .easeOut, repeats: plays)
        case .lineHeight:
            // The lines open up from where they are set, the slow spread of
            // a held stack.
            let now = if case let .number(number) = current ?? .number(120) { number } else { 120.0 }
            return LayerMotion(property: .lineHeight, from: .number(now), to: .number(now + 30),
                               timing: MotionTiming(startMS: 0, durationMS: 2400),
                               curve: .easeOut, repeats: plays)
        case .tracking:
            // The line tracks out: its letters drift apart from where they
            // are set, the slow spread a held headline lives on.
            let now = if case let .number(number) = current ?? .number(0) { number } else { 0.0 }
            return LayerMotion(property: .tracking, from: .number(now), to: .number(now + 150),
                               timing: MotionTiming(startMS: 0, durationMS: 2400),
                               curve: .easeOut, repeats: plays)
        case .pathStart:
            // The words travel the length of their curve, arriving from off
            // its start: the move the mock's "Follow the curve" card shows.
            return LayerMotion(property: .pathStart, from: .number(-100), to: .number(0),
                               timing: MotionTiming(startMS: 0, durationMS: 2000),
                               curve: .easeOut, repeats: plays)
        case .gradientShift:
            // The sweep the Gradient Word title plays: the colours come in
            // from the far end of the ramp and settle on its start.
            return LayerMotion(property: .gradientShift, from: .number(100), to: .number(0),
                               timing: MotionTiming(startMS: 0, durationMS: 1600),
                               curve: .easeOut, repeats: plays)
        case .glow:
            // Grows the glow it has by half, the same as the lengths above.
            let now = if case let .number(number) = current ?? .number(0) { number } else { 0.0 }
            let to = now > 0 ? (now * 1.5 * 10).rounded() / 10 : Double(GlowEffect.startingSize)
            return LayerMotion(property: .glow, from: .number(now), to: .number(to),
                               timing: MotionTiming(startMS: 0, durationMS: 600),
                               curve: .easeInOut, repeats: plays)
        case .shadowDistance:
            // Thrown further: the title lifting off the page.
            let now = if case let .number(number) = current ?? .number(0) { number } else { 0.0 }
            return LayerMotion(property: property, from: .number(now), to: .number(max(now * 2, 12)),
                               timing: MotionTiming(startMS: 0, durationMS: 600),
                               curve: .easeInOut, repeats: plays)
        case .shadowDirection:
            // An eighth of a turn round, the light moving across.
            let now = if case let .number(number) = current ?? .number(90) { number } else { 90.0 }
            return LayerMotion(property: property, from: .number(now), to: .number(now + 45),
                               timing: MotionTiming(startMS: 0, durationMS: 600),
                               curve: .easeInOut, repeats: plays)
        case .borderWidth:
            // A frame growing in round the picture, from what it is now.
            let now = if case let .number(number) = current ?? .number(0) { number } else { 0.0 }
            return LayerMotion(property: property, from: .number(now), to: .number(max(now * 2, 8)),
                               timing: MotionTiming(startMS: 0, durationMS: 600),
                               curve: .easeInOut, repeats: plays)
        case .shadowColor, .glowColor, .borderColor:
            // As with the layer's own colour, the second one is yours to pick.
            let hex = if case let .color(hex) = current ?? .color("#000000") { hex } else { "#000000" }
            return LayerMotion(property: property, from: .color(hex), to: .color(hex),
                               timing: MotionTiming(startMS: 0, durationMS: 600),
                               curve: .easeInOut, repeats: plays)
        case .shadowOpacity, .glowOpacity:
            // Fades it away, or in where it is already gone.
            let now = if case let .number(number) = current ?? .number(100) { number } else { 100.0 }
            return LayerMotion(property: property, from: .number(now), to: .number(now > 1 ? 0 : 100),
                               timing: MotionTiming(startMS: 0, durationMS: 600),
                               curve: .easeInOut, repeats: plays)
        case .cropLeft, .cropTop, .cropRight, .cropBottom:
            // A wipe in from that edge: nothing cut away, then a quarter.
            return LayerMotion(property: property, from: .number(0), to: .number(25),
                               timing: MotionTiming(startMS: 0, durationMS: 600),
                               curve: .easeInOut, repeats: plays)
        case .backgroundBlur:
            // The glass clearing: from the softness it has to none, which is
            // what a title sharpening into its recording is.
            let now = if case let .number(number) = current ?? .number(0) { number } else { 0.0 }
            return LayerMotion(property: property, from: .number(now), to: .number(0),
                               timing: MotionTiming(startMS: 0, durationMS: 600),
                               curve: .easeInOut, repeats: plays)
        case .gradeTemperature, .gradeTint, .gradeExposure, .gradeContrast, .gradeSaturation,
             .gradeLift, .gradeGamma, .gradeGain, .gradeAccentHue, .gradeAccent, .gradeVignette:
            // A look arriving: from its middle to where the grade has it now,
            // or to a clear step past the middle where it has none yet (a
            // clip draining to grey is Saturation from 100 to nought).
            let middle = property.gradeMiddle ?? 0
            let now = if case let .number(number) = current ?? .number(middle) { number } else { middle }
            let step: Double = switch property {
            case .gradeSaturation: 0
            case .gradeExposure: 1
            default: 40
            }
            let to = now != middle ? now : step
            return LayerMotion(property: property, from: .number(middle), to: .number(to),
                               timing: MotionTiming(startMS: 0, durationMS: 1000),
                               curve: .easeInOut, repeats: plays)
        case .bloomAmount, .bloomHalation, .bloomFringe:
            // A flare: up from where it is and back, over a third of a
            // second, the burst a look gives a cut.
            let now = if case let .number(number) = current ?? .number(0) { number } else { 0.0 }
            return LayerMotion(property: property, from: .number(now), to: .number(min(now + 50, 100)),
                               timing: MotionTiming(startMS: 0, durationMS: 330),
                               curve: .easeOut, repeats: plays)
        case .backgroundZoom:
            // Settling back from a little in: the slow pull a title's
            // recording backdrop makes.
            return LayerMotion(property: property, from: .number(105), to: .number(100),
                               timing: MotionTiming(startMS: 0, durationMS: 4000),
                               curve: .linear, repeats: plays)
        case .trimStart, .trimEnd:
            // The line drawing itself on from its start: the end runs from
            // nothing to all of it, the start from all of it to nothing.
            let on = property == .trimEnd
            return LayerMotion(property: property, from: .number(on ? 0 : 100), to: .number(on ? 100 : 0),
                               timing: MotionTiming(startMS: 0, durationMS: 600),
                               curve: .easeOutExpo, repeats: plays)
        case .rotationY, .rotationX:
            // A flip: half a turn from where it is, the card flip on the mock.
            let now = if case let .number(number) = current ?? .number(0) { number } else { 0.0 }
            return LayerMotion(property: property, from: .number(now), to: .number(now + 180),
                               timing: MotionTiming(startMS: 0, durationMS: 1200),
                               curve: .easeInOut, repeats: plays)
        case .depth:
            // Arrives from further away: the title swinging in from depth
            // starts 900 back and lands where it was drawn.
            let now = if case let .number(number) = current ?? .number(0) { number } else { 0.0 }
            return LayerMotion(property: property, from: .number(now - 900), to: .number(now),
                               timing: MotionTiming(startMS: 0, durationMS: 900),
                               curve: .easeOut, repeats: plays)
        case .pivotDepth:
            let now = if case let .number(number) = current ?? .number(0) { number } else { 0.0 }
            return LayerMotion(property: property, from: .number(now), to: .number(now - 100),
                               timing: MotionTiming(startMS: 0, durationMS: 600),
                               curve: .easeInOut, repeats: plays)
        case .cameraPerspective, .cameraDepth, .cameraX, .cameraY, .cameraZoom, .cameraRoll, .cameraTip,
             .cameraSwing, .cameraFocus, .cameraBlur, .cameraBloom, .cameraHalation,
             .cameraFocalLength, .cameraAperture, .cameraFocusDistance:
            // A slow push in, or a slight drift: the camera moves that make a
            // title feel shot rather than placed.
            let now = if case let .number(number) = current ?? .number(0) { number } else { 0.0 }
            let to: Double = switch property {
            case .cameraPerspective: min(now + 15, SceneCamera.widestPerspective)
            case .cameraDepth: now + 200
            case .cameraZoom: now + 10
            case .cameraRoll, .cameraTip, .cameraSwing: now + 8
            case .cameraBlur: now + 4
            case .cameraFocalLength: min(now * 2, CameraLens.focalLengths.upperBound)
            case .cameraAperture: now > 0 ? max(now / 2, CameraLens.apertures.lowerBound) : CameraLens.defaultAperture
            case .cameraFocusDistance: now > 0 ? now / 2 : 2
            case .cameraBloom, .cameraHalation: min(now + 40, 100)
            default: now + 40
            }
            return LayerMotion(property: property, from: .number(now), to: .number(to),
                               timing: MotionTiming(startMS: 0, durationMS: 4000),
                               curve: .easeInOut, repeats: plays)
        case .lightAngle, .lightAltitude, .lightSoftness, .lightStrength,
             .lightWindow, .lightShimmer, .lightBounce, .lightHaze, .lightShafts, .lightShaftLength,
             .lightHour, .lightExposure, .lightSurround:
            // The light swinging slowly round the set: a quarter turn of
            // angle, or a little higher, softer or darker.
            let now = if case let .number(number) = current ?? .number(0) { number } else { 0.0 }
            let to: Double = switch property {
            case .lightAngle: now - 90
            case .lightAltitude: min(now + 20, 90)
            default: min(now + 0.3, 1)
            }
            return LayerMotion(property: property, from: .number(now), to: .number(to),
                               timing: MotionTiming(startMS: 0, durationMS: 4000),
                               curve: .easeInOut, repeats: plays)
        }
    }
}

extension Layer {

    /// Whether this is a ring or an arc: the shape a spinner is made of.
    ///
    /// An ellipse, an open line with a bend in it, or any curved outline with
    /// only part of its line drawn (a trimmed circle). A closed curve drawn
    /// whole is a blob, a bell or a ball, and a straight line is a stroke:
    /// those swing.
    public var isRingOrArc: Bool {
        if annotation?.shape == .ellipse { return true }
        guard let path else { return false }
        let bends = path.anchors.contains { $0.handleIn != nil || $0.handleOut != nil }
        guard bends else { return false }
        if !path.isClosed { return true }
        return path.trim.map { !$0.isWhole } ?? false
    }
}

// MARK: - The picture at a moment

extension Layer {

    /// Whether anything about this layer is moving.
    public var hasMotion: Bool { !(motions ?? []).isEmpty }

    /// Whether this layer or anything inside it moves.
    ///
    /// An icon frame almost never moves itself: what swings is the shapes drawn
    /// in it. So the question "does this frame have anything to play" has to
    /// reach all the way down, and `hasMotion` on the frame alone would answer
    /// no for every icon anybody makes.
    public var hasMotionInside: Bool {
        hasMotion || (group?.children.contains { $0.hasMotionInside } ?? false)
    }

    /// The longest any motion on this layer runs, measured from the top of the
    /// cycle. Nought when nothing on it moves.
    var motionEndMS: Int {
        (motions ?? []).filter(\.isOn).map(\.timing.endMS).max() ?? 0
    }

    /// This layer as it looks `ms` into the preview.
    ///
    /// Never stored. The document keeps the layer you drew, and this is what
    /// the canvas is handed to draw instead — the same bargain the rest of the
    /// styling strikes, where nothing is ever baked into pixels.
    ///
    /// `magnification` is how much bigger than drawn everything ABOVE this
    /// layer is at this moment. It matters because the lengths a motion states
    /// in points — how far to slide, how thick a line to draw — are stated in
    /// the size the layer was drawn at, and an exported file writes them
    /// inside the growth, where a browser multiplies them without being asked
    /// (`MotionProperty.nestingOrder`). One is passed in rather than read off
    /// the layer because a layer cannot see what contains it.
    ///
    /// `home` is where this layer was drawn, when what is handed in is a copy
    /// something containing it has already grown (`movedTree`): a position
    /// key is measured from there.
    public func moved(toMotionTimeMS ms: Int, cycleMS: Int,
                      magnification: CGFloat = 1, home: CGPoint? = nil) -> Layer {
        var moved = self
        // From the INSIDE out, so the picture does not depend on which order
        // somebody happened to add the rows in and matches the way an exported
        // file nests them (`MotionProperty.nestingOrder`).
        for motion in (motions ?? []).filter(\.isOn).sorted(by: { left, right in
            let order = MotionProperty.nestingOrder
            let l = order.firstIndex(of: left.property) ?? 0
            let r = order.firstIndex(of: right.property) ?? 0
            return l > r
        }) {
            moved = motion.property.applied(motion.value(atMS: ms, cycleMS: cycleMS),
                                            to: moved, authored: self,
                                            magnification: magnification, effect: motion.effectOrdinal, passing: true,
                                            home: home)
            if motion.property == .opacity,
               case let .number(now) = motion.value(atMS: ms, cycleMS: cycleMS),
               case let .number(next) = motion.value(atMS: ms + 17, cycleMS: cycleMS) {
                moved.fadesAway = next < now ? true : nil
            }
        }
        // ...and text whose words come in a piece at a time says how far in
        // it is, on the same clock (`TextReveal.swift`).
        // ...and a number that counts up says where it has got to.
        // ...and a model's parts stand where their own keys put them
        // (`ModelerPartKeys.swift`), its faces as far out as theirs do
        // (`ModelerShapeKeys.swift`).
        return moved.withTextRevealShown(atMotionMS: ms).withTextCountShown(atMotionMS: ms)
            .withClockShown(atMotionMS: ms).withModelPartsShown(atMotionMS: ms, cycleMS: cycleMS)
            .withModelShapesShown(atMotionMS: ms, cycleMS: cycleMS)
    }
}

extension MotionProperty {

    /// `layer` wearing `value` for this property.
    ///
    /// `authored` is the layer as it was drawn, which is what scale is a
    /// percentage OF: reading the size off a layer another motion has already
    /// grown would compound frame by frame and run away.
    ///
    /// `magnification` is how much everything containing this layer has
    /// already grown it, which is what the two lengths stated in points get
    /// multiplied by.
    ///
    /// `effect` is which shadow, glow or border a value of one of those moves,
    /// counting from nought among its kind (`LayerMotion.effect`).
    ///
    /// `passing` is a value a motion has for one frame, rather than one the
    /// layer is being given to keep (`Layer.drawnLarger`).
    ///
    /// `home` is where the layer was drawn before anything containing it grew
    /// it, which is what a position key is measured from; `authored`'s own
    /// origin when nothing did.
    func applied(_ value: MotionValue, to layer: Layer, authored: Layer,
                 magnification: CGFloat = 1, effect: Int = 0, passing: Bool = false,
                 home: CGPoint? = nil) -> Layer {
        var moved = layer
        // A growth of nought leaves nothing to draw and a growth that is not a
        // number is not one, so neither is allowed to eat the distance.
        let grown = magnification.isFinite && magnification > 0 ? magnification : 1
        switch (self, value) {
        case let (.position, .point(point)):
            // Written as a MOVE from where it was drawn rather than as an
            // origin set outright, so that animating position and scale on the
            // same layer gives the same box whichever order the two are in. An
            // origin set outright would be the top-left of whatever size scale
            // had just made it, which is a different place.
            //
            // The distance is multiplied by whatever has already magnified
            // this layer from above: a piece told to slide 20pt inside an icon
            // drawn at twice the size travels 40pt, because that is what the
            // same file does in a browser, where the translate is written
            // inside the scale.
            //
            // The key is measured from where the layer was DRAWN: inside a
            // group that has grown, the copy handed in already sits where the
            // growth put it, and measuring from there sent the layer off by
            // the growth's own distance.
            let drawn = home ?? authored.frame.origin
            moved.frame.origin = CGPoint(
                x: moved.frame.origin.x + (point.x - drawn.x) * grown,
                y: moved.frame.origin.y + (point.y - drawn.y) * grown)
        case let (.scale, .number(percent)):
            // A real magnification about the middle of the box, so the drawing
            // grows and not just the box round it: anchors, endpoints, line
            // weight, type size, corner and shadow all multiplied together
            // (`MotionScale.swift`). Setting the frame alone left a 40pt shape
            // painted into an 80pt box, which is why Scale looked broken.
            //
            // Read off `moved` rather than `authored`, and safely: scale is the
            // only motion that changes the size of anything, and a layer is
            // offered it once, so there is nothing here to compound. Growing
            // what the other motions have already done is also what the export
            // does, where the scale wraps everything inside it.
            // The middle of what is DRAWN, which on a group is the box its
            // contents make rather than its own anchor: a group's frame is a
            // corner to measure its children from, and swelling about that
            // corner would send the drawing off across the canvas.
            //
            // A picture with a keyed crop grows about the middle of the WHOLE
            // picture, the way Premiere grows about its anchor whatever is
            // cropped: about the middle of what is left, the part kept would
            // slide across the screen as the crop moved.
            let middle = moved.group == nil
                ? (moved.hasKeyedCrop ? authored.frame.standardized : moved.frame.standardized)
                : moved.localBounds
            moved = moved.drawnLarger(by: CGFloat(percent) / 100,
                                      about: CGPoint(x: middle.midX, y: middle.midY), passing: passing)
        case let (.rotation, .number(degrees)):
            moved.transform.rotation = CGFloat(degrees) * .pi / 180
        case let (.opacity, .number(percent)):
            moved.style.opacity = min(max(percent / 100, 0), 1)
        case let (.color, .color(hex)):
            if let painted = Fill.filled(moved, colorHex: hex, solidRef: nil) { moved = painted }
        case let (.blur, .number(points)):
            // The same number the Effects panel's own slider sets, so a blur
            // being animated and a blur being dragged are one value with one
            // meaning. Magnified from above like the other two lengths said in
            // points: a drawing at twice the size blurs twice as softly.
            moved.style.blurRadius = CGFloat(max(0, points)) * grown
        case let (.strokeWidth, .number(points)):
            // Points again, and magnified for the same reason: the file writes
            // the width inside the growth, so 3pt of line on a drawing at
            // twice the size is drawn 6pt thick. The layer's OWN growth does
            // this already by wrapping this row (`nestingOrder`); what is
            // multiplied here is only what came from above.
            moved.setOutlineWidthForMotion(CGFloat(max(0, points)) * grown)
        case let (.cornerRadius, .number(points)):
            // Rounded the way the layer rounds: a box curves its own outline,
            // a picture or a clip is masked (`setRoundedCorners`).
            moved.setRoundedCorners(CGFloat(max(0, points)) * grown)
        case let (.shadow, .number(points)):
            // The softness of the shadow the motion names. A layer with none
            // is given one the moment the FIRST shadow's size rises above
            // nothing, which is what keying a shadow onto a title that never
            // had one means; at nothing it is left without one rather than
            // carrying an invisible entry. A later shadow is never brought in:
            // there is no "third" of a list with nothing in it.
            let radius = CGFloat(max(0, points)) * grown
            if moved.style.shadows.isEmpty {
                if effect == 0, radius > 0 { moved.style.shadows = [ShadowStyle(radius: radius)] }
            } else {
                moved.style.updateShadow(at: effect) { $0.radius = radius }
            }
        case let (.pathStart, .number(percent)):
            guard var text = moved.text, var onPath = text.onPath else { break }
            onPath.startPercent = min(max(percent, TextOnPath.startRange.lowerBound),
                                      TextOnPath.startRange.upperBound)
            text.onPath = onPath
            moved.content = .text(text)
        case let (.gradientShift, .number(percent)):
            // A ramp exactly as long as the words has nowhere to slide, so
            // sliding one first makes it twice their length: the colours then
            // have somewhere to come in from.
            guard var text = moved.text else { break }
            text.fillShift = min(max(percent / 100, 0), 1)
            // A ramp that flows is wrapped round and has somewhere to slide
            // at any length (`TextColorFlow.swift`).
            if (text.fillLength ?? 1) <= 1, !text.rampFlows { text.fillLength = 2 }
            moved.content = .text(text)
        case let (.tracking, .number(thousandths)):
            guard var text = moved.text, text.onPath == nil else {
                if var text = moved.text {
                    text.tracking = TextContent.clampedTracking(thousandths / 1000)
                    moved.content = .text(text)
                }
                break
            }
            let was = text.tracking ?? 0
            let now = TextContent.clampedTracking(thousandths / 1000)
            text.tracking = now == 0 ? nil : now
            moved.content = .text(text)
            moved.frame = text.frame(moved.frame.standardized, trackedFrom: was, to: now)
        case let (.fontWeight, .number(css)):
            guard var text = moved.text else { break }
            let was = text
            // To a whole weight: a step nobody can see, and it keeps the
            // faces the renderer has to find to one per weight.
            text.setWeight(value: TextContent.clampedWeight(css).rounded())
            moved.content = .text(text)
            if text.onPath == nil { moved.frame = text.frame(moved.frame.standardized, resetFrom: was) }
        case let (.fontStretch, .number(percent)):
            guard var text = moved.text else { break }
            let was = text
            // To a quarter of a percent, for the same reason.
            text.setStretch((TextContent.clampedStretch(percent) * 4).rounded() / 4)
            moved.content = .text(text)
            if text.onPath == nil { moved.frame = text.frame(moved.frame.standardized, resetFrom: was) }
        case let (.lineHeight, .number(percent)):
            guard var text = moved.text else { break }
            let was = text
            let range = TextContent.lineHeightRange
            text.lineHeight = min(max(CGFloat(percent) / 100, range.lowerBound), range.upperBound)
            moved.content = .text(text)
            if text.onPath == nil { moved.frame = text.frame(moved.frame.standardized, resetFrom: was) }
        case let (.textSize, .number(points)):
            // The type grows and so does the box it is set in, about the box's
            // middle, so the words neither wrap nor get cut off on the way up.
            guard var text = moved.text, text.fontSize > 0 else { break }
            let size = CGFloat(max(1, points)) * grown
            let factor = size / text.fontSize
            text.fontSize = size
            if passing, text.onPath == nil { text.drawnScale = (text.drawnScale ?? 1) * factor }
            moved.content = .text(text)
            let box = moved.frame.standardized
            let grownBox = CGSize(width: box.width * factor, height: box.height * factor)
            moved.frame = CGRect(x: box.midX - grownBox.width / 2, y: box.midY - grownBox.height / 2,
                                 width: grownBox.width, height: grownBox.height)
        case let (.glow, .number(points)):
            // The named glow's reach. A key never brings a glow in: the row is
            // only offered where one is already there.
            guard let index = moved.style.place(of: .glow, ordinal: effect) else { break }
            moved.style.updateGlowEffect(at: index) { $0.size = CGFloat(max(0, points)) * grown }
        case let (.shadowDistance, .number(points)):
            // Thrown further the way it already points. Like the size, a key
            // never brings a shadow in on its own: these rows are offered only
            // where one is there, or where a size key has just brought one.
            moved.style.updateShadow(at: effect) { $0.setDistance(CGFloat(max(0, points)) * grown) }
        case let (.shadowDirection, .number(degrees)):
            // Turned about the layer, as far away as it was. Worked out here
            // rather than with the panel's own setter, which steps a shadow
            // sitting right under its layer one point out so the dial shows
            // something: a key must not move a shadow nobody threw.
            moved.style.updateShadow(at: effect) { shadow in
                let distance = shadow.distance
                let radians = CGFloat(degrees) * .pi / 180
                shadow.offset = CGSize(width: distance * cos(radians), height: distance * sin(radians))
            }
        case let (.shadowColor, .color(hex)):
            moved.style.updateShadow(at: effect) { $0.colorHex = hex }
        case let (.shadowOpacity, .number(percent)):
            moved.style.updateShadow(at: effect) { $0.opacity = min(max(percent / 100, 0), 1) }
        case let (.glowColor, .color(hex)):
            guard let index = moved.style.place(of: .glow, ordinal: effect) else { break }
            moved.style.updateGlowEffect(at: index) { $0.colorHex = hex }
        case let (.glowOpacity, .number(percent)):
            guard let index = moved.style.place(of: .glow, ordinal: effect) else { break }
            moved.style.updateGlowEffect(at: index) { $0.opacity = min(max(percent / 100, 0), 1) }
        case let (.borderWidth, .number(points)):
            // The named ring, wherever it sits among the other effects.
            // Magnified from above like the other lengths: a frame on a
            // picture drawn at twice the size is twice as thick.
            let width = CGFloat(max(0, points)) * grown
            guard let index = moved.style.place(of: .border, ordinal: effect) else {
                // None yet: a width above nothing brings the first one in,
                // INSIDE the edge, so a picture that fills the frame shows it
                // (the frame growing round a recording as it lands). Like a
                // shadow's size, which brings a shadow in the same way.
                if effect == 0, width > 0 {
                    moved.style.effects.insert(.border(BorderEffect(width: width, position: .inside)),
                                               at: moved.style.insertionIndex(for: .border))
                }
                break
            }
            moved.style.updateBorderEffect(at: index) { $0.width = width }
        case let (.borderColor, .color(hex)):
            // Painting a ring a colour makes it flat, as the panel's well does.
            guard let index = moved.style.place(of: .border, ordinal: effect) else { break }
            moved.style.updateBorderEffect(at: index) { $0.colorHex = hex }
        case let (.cropLeft, .number(percent)), let (.cropTop, .number(percent)),
             let (.cropRight, .number(percent)), let (.cropBottom, .number(percent)):
            moved = moved.croppedByKey(self, percent: percent, authored: authored)
        case let (.backgroundBlur, .number(points)):
            // Magnified from above like every length: glass on a title drawn
            // at twice the size is twice as soft.
            moved.style.updateBackgroundBlur { $0.radius = CGFloat(max(0, points)) * grown }
        case let (.backgroundZoom, .number(percent)):
            moved.style.updateBackgroundBlur { $0.zoom = min(max(percent, 50), 400) }
        case let (.trimStart, .number(percent)), let (.trimEnd, .number(percent)):
            guard var trim = moved.strokeTrimForMotion else { break }
            if self == .trimStart {
                trim.start = min(max(percent / 100, 0), 1)
            } else {
                trim.end = min(max(percent / 100, 0), 1)
            }
            moved.setStrokeTrimForMotion(trim)
        case let (.rotationX, .number(number)), let (.rotationY, .number(number)),
             let (.depth, .number(number)), let (.pivotDepth, .number(number)):
            guard number.isFinite else { break }
            var turn = moved.turn3D ?? LayerTurn3D()
            switch self {
            case .rotationX: turn.rotationX = number
            case .rotationY: turn.rotationY = number
            // Lengths in points, magnified from above like every other: a
            // piece pushed back 100pt inside an icon drawn at twice the size
            // is pushed back 200pt.
            case .depth: turn.depth = number * Double(grown)
            default: turn.pivotDepth = number * Double(grown)
            }
            moved.turn3D = turn
        case let (.gradeTemperature, .number(number)), let (.gradeTint, .number(number)),
             let (.gradeExposure, .number(number)), let (.gradeContrast, .number(number)),
             let (.gradeSaturation, .number(number)), let (.gradeLift, .number(number)),
             let (.gradeGamma, .number(number)), let (.gradeGain, .number(number)),
             let (.gradeAccentHue, .number(number)), let (.gradeAccent, .number(number)),
             let (.gradeVignette, .number(number)):
            // The layer's grade. None yet: a value off its middle brings one
            // in, every other value at its middle, the way a shadow's size
            // brings a shadow (Saturation keyed down to grey on a clip that
            // has never been graded).
            guard let index = moved.style.effects.firstIndex(where: { $0.kind == .colorGrade }) else {
                var grade = ColorGradeEffect.neutral
                grade.set(self, to: number)
                if !grade.isNeutral {
                    moved.style.effects.insert(.colorGrade(grade),
                                               at: moved.style.insertionIndex(for: .colorGrade))
                }
                break
            }
            moved.style.updateColorGradeEffect(at: index) { $0.set(self, to: number) }
        case let (.bloomAmount, .number(number)), let (.bloomHalation, .number(number)),
             let (.bloomFringe, .number(number)):
            // The layer's bloom. None yet: a value above nought brings one in
            // with the other two at nought, as a key off a grade's middle
            // brings a grade.
            guard let index = moved.style.effects.firstIndex(where: { $0.kind == .bloom }) else {
                var bloom = BloomEffect(amount: 0)
                bloom.set(self, to: number)
                if bloom.paints {
                    moved.style.effects.insert(.bloom(bloom), at: moved.style.insertionIndex(for: .bloom))
                }
                break
            }
            moved.style.updateBloomEffect(at: index) { $0.set(self, to: number) }
        default:
            break
        }
        return moved
    }
}

extension Layer {

    /// The width of the one line round this layer, set. The mirror of
    /// `outlineWidth`, and only ever reached by a stroke-width motion: every
    /// other caller sets the line through the panel that owns it.
    mutating func setOutlineWidthForMotion(_ width: CGFloat) {
        if var path {
            path.strokeWidth = width
            content = .path(path)
            return
        }
        if annotation != nil, drawsItsOwnOutline {
            setOwnStrokeWidth(width)
            return
        }
        style.borderWidth = width
    }
}

extension PhotonzDocument {

    /// Whether anything in this document moves at all. Asked before a clock is
    /// started, so a still document costs nothing.
    public var hasMotion: Bool {
        allLayers.contains { $0.hasMotion } || !frameMotions.isEmpty
    }

    /// Whether the picture is ever drawn at more than one moment: it has time
    /// in it, or something on it moves. What such a picture draws is put down
    /// on exactly the part of a pixel it belongs on, so it never jitters.
    public var isDrawnOverTime: Bool {
        hasTime || layers.contains { $0.hasMotionInside } || !frameMotions.isEmpty
    }

    /// How long one cycle of the loop is, in milliseconds: whatever has been
    /// written down for this document, and otherwise as long as the last thing
    /// to finish.
    ///
    /// ONE CYCLE, not a document timeline. An icon repeats and a video
    /// finishes, and the study is explicit that the two cannot share a ruler.
    ///
    /// The written length is what lets a bar run PAST the point the lap starts
    /// over, which is what a lag in something that loops IS: with the lap
    /// always growing to fit its longest motion, nothing could ever overrun it
    /// (`MotionStrip.swift`).
    public var motionCycleLengthMS: Int {
        if let motionCycleMS { return max(1, motionCycleMS) }
        return automaticMotionCycleLengthMS
    }

    /// How long the lap would be if nobody had written one down: as long as the
    /// last thing to finish. Nought where nothing moves.
    public var automaticMotionCycleLengthMS: Int {
        var longest = 0
        forEachLayer { longest = max(longest, $0.motionEndMS) }
        for motion in frameMotions where motion.isOn {
            longest = max(longest, motion.timing.endMS)
        }
        return longest
    }

    /// Whether the canvas's looping preview has anything to play: a picture
    /// with something on it that moves, or a picture animated by keys. A
    /// document with time never: its motion plays under the transport, on the
    /// document's own clock (`DocumentTime.drawn(atTimeMS:)`), and a loop left
    /// running on a video redraws the whole of it thirty times a second until
    /// its last motion ends, which on the hour-long reference edit was an hour.
    public var hasALoopToPlay: Bool {
        guard !hasTime else { return false }
        return automaticMotionCycleLengthMS > 0 || isKeyedPicture
    }

    /// Whether the lap simply follows the longest motion, which is what it does
    /// until somebody says otherwise.
    public var motionCycleIsAutomatic: Bool { motionCycleMS == nil }

    /// The whole picture as it looks `ms` into the preview, groups and all.
    ///
    /// The document itself is untouched: what comes back is what the canvas is
    /// handed to draw, so the layer you can still drag is the one you drew.
    public func moved(toMotionTimeMS ms: Int) -> PhotonzDocument {
        let cycle = motionCycleLengthMS
        guard cycle > 0 else { return self }
        var moved = self
        moved.layers = lappingKeys.layers.map { $0.movedTree(toMotionTimeMS: ms, cycleMS: cycle) }
        moved.camera = camera?.shown(atMS: ms, cycleMS: cycle)
        moved.light = light?.shown(atMS: ms, cycleMS: cycle)
        let lapping = lappingKeys.layers
        return withSparksShown(moved, atMS: ms, lapMS: cycle) { lapping[$0].movedTree(toMotionTimeMS: $1, cycleMS: cycle) }
    }

    /// The same, for ONE layer and everything inside it.
    ///
    /// What the previews strip needs: it draws one icon frame at four small
    /// sizes, thirty times a second, and moving every layer of a document it is
    /// not showing would be a copy of the whole picture per frame for a picture
    /// of one frame. Everything outside `layerID` comes back exactly as it was
    /// drawn.
    public func moved(layerID: UUID, toMotionTimeMS ms: Int) -> PhotonzDocument {
        let cycle = motionCycleLengthMS
        guard cycle > 0 else { return self }
        var moved = self
        let shown = lappingKeys.layer(id: layerID)
        moved.updateLayer(id: layerID) { layer in
            layer = (shown ?? layer).movedTree(toMotionTimeMS: ms, cycleMS: cycle)
        }
        return moved
    }

    /// True once nothing in the document is moving any more, so the preview
    /// can stop.
    public func motionHasSettled(atMS ms: Int) -> Bool {
        let cycle = motionCycleLengthMS
        guard cycle > 0 else { return true }
        // A keyed picture is one lap long or goes round for ever, whatever a
        // motion on it would say for itself.
        if isKeyedPicture, let keyLap { return !keyLap.repeats && ms >= cycle }
        return allLayers.allSatisfy { layer in
            (layer.motions ?? []).allSatisfy { $0.hasSettled(atMS: ms, cycleMS: cycle) }
        } && frameMotions.allSatisfy { $0.hasSettled(atMS: ms, cycleMS: cycle) }
    }
}

extension Layer {

    /// This layer and everything inside it, moved. A motion on a layer INSIDE
    /// a group has to be found or half an icon would animate.
    ///
    /// The growth carries DOWN. Applying this layer's own motions magnifies
    /// everything inside it, so by the time a child is asked what it does, it
    /// is already drawn bigger, and the distances its own motions state in
    /// points have to be read at that size or the app and an exported file
    /// part company on the first nested slide.
    ///
    /// `drawn` is this layer as it was drawn, when what is handed in is a copy
    /// something containing it has already grown: its position keys, and its
    /// children's, are measured from there.
    func movedTree(toMotionTimeMS ms: Int, cycleMS: Int,
                   magnification: CGFloat = 1, drawn: Layer? = nil) -> Layer {
        var moved = moved(toMotionTimeMS: ms, cycleMS: cycleMS, magnification: magnification,
                          home: drawn?.frame.origin)
        if var group = moved.group {
            let inside = magnification * motionMagnification(atMS: ms, cycleMS: cycleMS)
            let asDrawn = (drawn ?? self).group?.children ?? []
            group.children = group.children.enumerated().map { index, child in
                child.movedTree(toMotionTimeMS: ms, cycleMS: cycleMS, magnification: inside,
                                drawn: Layer.drawnChild(index, child, in: asDrawn))
            }
            moved.content = .group(group)
        }
        return moved
    }

    /// The child at `index` among `drawn` (a group's children as they were
    /// drawn, before anything moved or grew them) when it is `child`: what
    /// its position keys are measured from. Growing a group keeps its
    /// children in order, so this is a lookup by place, checked by id.
    static func drawnChild(_ index: Int, _ child: Layer, in drawn: [Layer]) -> Layer? {
        guard drawn.indices.contains(index), drawn[index].id == child.id else { return nil }
        return drawn[index]
    }

    /// How much this layer's own growth magnifies what is drawn inside it at
    /// `ms`: the scale row's value as a factor, and 1 where it has no scale
    /// row or the row says something that is not a size.
    func motionMagnification(atMS ms: Int, cycleMS: Int) -> CGFloat {
        guard let growth = (motions ?? []).first(where: { $0.isOn && $0.property == .scale }),
              case let .number(percent) = growth.value(atMS: ms, cycleMS: cycleMS)
        else { return 1 }
        let factor = CGFloat(percent) / 100
        return factor.isFinite && factor > 0 ? factor : 1
    }
}

extension Layer {
    /// True where this layer's own keys carry it about: a position, size,
    /// turn or depth keyed to more than one value. A lit room stands such a
    /// piece exactly where its keys put it, and rests nothing on it
    /// (`LitRest`): resting is for a set as it is laid out, and judged anew
    /// every frame it let a pane rising past another jump onto it and off it
    /// again (`panes-rising-in-a-3d-scene-move-smoothly-none-ju`, 2026-12-10).
    public var keysCarryItAbout: Bool {
        (motions ?? []).contains { motion in
            guard motion.isOn,
                  [.position, .scale, .rotation].contains(motion.property) || motion.property.isSpace
            else { return false }
            let values = motion.keys.map(\.value)
            return values.contains { $0 != values.first }
        }
    }

    /// Where this layer stands when its position keys are not carrying it:
    /// its frame at the place they hold it longest over its time on screen,
    /// before its first key, between two keys of the same place, or after its
    /// last. What a lit room's floor is stood at (`LitStage.scene`), so a
    /// pane keyed to rise out of the floor comes up through a floor that
    /// holds still, where the floor stood at its foot at every moment rose
    /// with it (the glass pane test, 2026-12-12). Its own frame when no
    /// position key moves it, or when its move repeats.
    public var restingFrame: CGRect {
        guard let motion = (motions ?? []).first(where: { $0.isOn && $0.property == .position }),
              motion.repeats == .once
        else { return frame }
        let keys = motion.keys.compactMap { key -> (ms: Int, at: CGPoint)? in
            if case let .point(point) = key.value { return (key.atMS, point) }
            return nil
        }
        guard let first = keys.first, let last = keys.last, keys.contains(where: { $0.at != first.at })
        else { return frame }
        let start = min(time?.inMS ?? first.ms, first.ms), end = max(time?.outMS ?? last.ms, last.ms)
        var held: [(at: CGPoint, ms: Int)] = [(first.at, first.ms - start)]
        for (a, b) in zip(keys, keys.dropFirst()) where a.at == b.at { held.append((a.at, b.ms - a.ms)) }
        held.append((last.at, end - last.ms))
        var totals: [(at: CGPoint, ms: Int)] = []
        for entry in held {
            if let i = totals.firstIndex(where: { $0.at == entry.at }) { totals[i].ms += entry.ms }
            else { totals.append(entry) }
        }
        // The latest of the places held longest: where a move ends wins a tie.
        guard let rest = totals.reversed().max(by: { $0.ms < $1.ms }) else { return frame }
        return CGRect(origin: rest.at, size: frame.size)
    }
}
