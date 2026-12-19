import CoreGraphics
import Foundation

/// Reference to pixel data held outside the document model (in an `ImageStore`).
/// Keeping raw bitmaps out of the model keeps documents value-typed, Sendable,
/// diffable, and serializable.
public struct ImageRef: Hashable, Codable, Sendable {
    public let id: UUID
    public let pixelSize: CGSize

    public init(id: UUID = UUID(), pixelSize: CGSize) {
        self.id = id
        self.pixelSize = pixelSize
    }
}

public enum AnnotationShape: String, CaseIterable, Codable, Sendable {
    case arrow
    case rectangle
    case highlight
    case ellipse
    case line
}

/// Text weight, kept as its own model type (not a CTFont trait value) so the
/// core stays free of CoreText; the rasterizer maps it to font traits.
public enum TextWeight: String, CaseIterable, Hashable, Codable, Sendable {
    case regular
    case medium
    case semibold
    case bold
}

public struct TextContent: Hashable, Codable, Sendable {
    public var string: String
    public var fontName: String
    public var fontSize: CGFloat
    public var colorHex: String
    public var weight: TextWeight
    /// Where the words sit across their box, or nil for the left edge every
    /// piece of text was drawn at before this existed. Only visible when the
    /// box is wider than the words — which is exactly what stretching one does.
    /// See `TextAlign.swift`.
    public var alignment: TextAlign?
    /// And down it, or nil for the top edge.
    public var verticalAlignment: TextVerticalAlign?
    /// True where these words are one line and stay one line, however narrow
    /// the box around them gets — a bar title, a field's label, a row's name.
    /// Nil, and text wraps to whatever room it is given, which is what every
    /// piece of text did before this existed.
    ///
    /// A bar is 48 points tall because a bar is 48 points tall, and its title
    /// has no say in that. So the words are never re-wrapped by anything, the
    /// box stays exactly one line tall, and a title too long for the room ends
    /// in an ellipsis where the room ran out, the way a real one does.
    public var staysOnOneLine: Bool?
    /// A rounded plate drawn behind the lines, hugging them, or nil for words
    /// straight on whatever is under them. A caption's background
    /// (`CaptionLook.swift`); nil on every piece of text written before it.
    public var plateHex: String?
    /// Where the plate runs to, left to right, for a plate that is a
    /// gradient (the lower third's violet), or nil for one flat colour.
    public var plateEndHex: String?
    /// Any other ramp the plate runs, as the colour picker made it (another
    /// angle, more stops, a spreading one), or nil. Wins over `plateEndHex`.
    public var plateGradient: Paint?
    /// The colour the word being said lights up in, for a caption whose look
    /// lights one. Nil for everything else.
    public var activeWordHex: String?
    /// True where every word said so far stays lit (Karaoke), not just the
    /// one being said.
    public var activeWordSung: Bool?
    /// Characters drawn in another colour. Never saved by anything: it is set
    /// on the frame drawn at a moment, the way a clip carries the frame of its
    /// recording, so the document itself never has a word lit.
    public var highlight: TextHighlight?
    /// How a caption's words are drawn at this moment, beyond a lit colour:
    /// the word being said mid-pop, its pill and glow, and the words either
    /// side of it dimmed or waiting (`CaptionWordStyle.swift`). Like
    /// `highlight`, set only on the frame drawn at a moment.
    public var wordPaint: CaptionWordPaint?
    /// How the words come in, a line, a word or a letter at a time
    /// (`TextReveal.swift`), or nil for words that are simply there.
    public var reveal: TextReveal?
    /// How far into its reveal this text is. Never saved by anything: like
    /// `wordPaint`, it is set only on the frame drawn at a moment, where the
    /// renderer reads it.
    public var revealElapsedMS: Int?
    /// How long the shutter is open over this text, in milliseconds, where a
    /// motion blur covers it: each piece of its reveal is smeared along the
    /// way it travels in that time (`MotionSmear.swift`). Set only on the
    /// frame drawn at a moment, like `revealElapsedMS`.
    public var revealShutterMS: Double?
    /// How many times bigger than they were set these words are being drawn,
    /// where a motion has grown them (`MotionScale.swift`): `fontSize` and the
    /// box are already that much bigger, and this is what divides back out to
    /// the type as it was set. The renderer lays the words out at THAT size
    /// and magnifies the result, so a word growing from half its size is one
    /// shape growing, rather than a fresh setting of the type on every frame
    /// with its letters a little differently spaced. Set only on the frame
    /// drawn at a moment, like `revealElapsedMS`, and nil for words drawn at
    /// the size they were set.
    public var drawnScale: CGFloat?
    /// When the number in these words counts up from nought to its value
    /// (`TextCount.swift`), or nil for words that simply show it.
    public var count: TextCount?
    /// How far apart the letters are pulled, as a share of the type size: the
    /// CSS `letter-spacing` in em that every Apple title is set with (-0.028
    /// on a 184 point headline, +0.16 on a small caps eyebrow). Nil for the
    /// face's own spacing, which is every piece of text written before this.
    public var tracking: CGFloat?
    /// How tall each line is, as a multiple of the type size: the CSS
    /// `line-height` (1.06 on a New York headline). Nil for the face's own,
    /// which the panel calls Auto.
    public var lineHeight: CGFloat?
    /// A ramp running through the letters instead of one colour, or nil for
    /// words in `colorHex`. Only drawn while its flat stand-in IS `colorHex`
    /// (`fillPaint`), so anything that recolours the words flat wins.
    public var fill: Paint?
    /// How long the ramp is, as a multiple of each line's width: the CSS
    /// `background-size` across. Nil is the line's own width.
    public var fillLength: Double?
    /// Which part of a ramp longer than the line the letters show, nought to
    /// one: the CSS `background-position` across. Nought puts the ramp's
    /// start on the first letter, one puts its end on the last. A title sweeps
    /// colour through its words by keying this (`MotionProperty.gradientShift`).
    public var fillShift: Double?
    /// How the ramp's colours keep moving while the words are up, or nil for
    /// a ramp that moves only where it is keyed (`TextColorFlow.swift`). A
    /// ramp that flows is laid down wrapped round, so `fillShift` is then how
    /// far round one turn it has gone.
    public var colorFlow: TextColorFlow?
    /// The curve these words are set along, letter by letter, or nil for
    /// words set in their box (`TextOnPath.swift`).
    public var onPath: TextOnPath?
    /// How heavy the words are set on the CSS `font-weight` scale, 100 to
    /// 900, where that is somewhere the four named weights do not reach: a
    /// commercial's headline at 900, a hairline at 200. Nil is `weight`, which
    /// is kept the nearest named weight (`KineticType.swift`).
    public var weightValue: Double?
    /// Stretches of the words set apart from the rest: their own colour,
    /// weight, size or face (`TextStyledRun`). Nil for words all alike, which
    /// is every text written before this existed.
    public var runs: [TextStyledRun]?
    /// Letters drawn as their outline only, this thick as a share of the
    /// type size, in the words' own colour or ramp: the hollow display type
    /// a commercial sets its loud word in (`KineticType.swift`). Nil for
    /// filled letters, which is every text written before this existed.
    public var hollow: CGFloat?
    /// How wide the letters are drawn, as a percent of the face's own: the
    /// width dial of a variable face (the CSS `font-stretch`), 75 condensed,
    /// 125 expanded. Faces without the dial ignore it. Nil is the face as it
    /// comes, which is every text written before this existed.
    public var stretch: Double?

    public init(string: String, fontName: String = "SF Pro", fontSize: CGFloat = 24,
                colorHex: String = "#FFFFFF", weight: TextWeight = .regular,
                alignment: TextAlign? = nil, verticalAlignment: TextVerticalAlign? = nil) {
        self.string = string
        self.fontName = fontName
        self.fontSize = fontSize
        self.colorHex = colorHex
        self.weight = weight
        self.alignment = alignment
        self.verticalAlignment = verticalAlignment
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        string = try container.decode(String.self, forKey: .string)
        fontName = try container.decode(String.self, forKey: .fontName)
        fontSize = try container.decode(CGFloat.self, forKey: .fontSize)
        colorHex = try container.decode(String.self, forKey: .colorHex)
        // `weight` postdates TextContent; old payloads omit it.
        weight = try container.decodeIfPresent(TextWeight.self, forKey: .weight) ?? .regular
        // So do both alignments: text saved before them draws from the top
        // left, which is what a missing key means here.
        alignment = try container.decodeIfPresent(TextAlign.self, forKey: .alignment)
        verticalAlignment = try container.decodeIfPresent(TextVerticalAlign.self,
                                                          forKey: .verticalAlignment)
        // And so does this: text saved before it wraps, which is the answer a
        // missing key has always meant.
        staysOnOneLine = try container.decodeIfPresent(Bool.self, forKey: .staysOnOneLine)
        // Captions' plate and lit word postdate all of it; text from before
        // has neither.
        plateHex = try container.decodeIfPresent(String.self, forKey: .plateHex)
        plateEndHex = try container.decodeIfPresent(String.self, forKey: .plateEndHex)
        plateGradient = try container.decodeIfPresent(Paint.self, forKey: .plateGradient)
        activeWordHex = try container.decodeIfPresent(String.self, forKey: .activeWordHex)
        activeWordSung = try container.decodeIfPresent(Bool.self, forKey: .activeWordSung)
        highlight = try container.decodeIfPresent(TextHighlight.self, forKey: .highlight)
        wordPaint = try container.decodeIfPresent(CaptionWordPaint.self, forKey: .wordPaint)
        // A reveal postdates all of it: older text simply has its words.
        reveal = try container.decodeIfPresent(TextReveal.self, forKey: .reveal)
        revealElapsedMS = try container.decodeIfPresent(Int.self, forKey: .revealElapsedMS)
        // A count postdates the reveal: older numbers simply show.
        count = try container.decodeIfPresent(TextCount.self, forKey: .count)
        // How the words are set postdates everything: older text is set in
        // its face's own spacing, in one colour.
        tracking = try container.decodeIfPresent(CGFloat.self, forKey: .tracking)
        lineHeight = try container.decodeIfPresent(CGFloat.self, forKey: .lineHeight)
        fill = try container.decodeIfPresent(Paint.self, forKey: .fill)
        fillLength = try container.decodeIfPresent(Double.self, forKey: .fillLength)
        fillShift = try container.decodeIfPresent(Double.self, forKey: .fillShift)
        // A flow postdates the ramp: older words move only where keyed.
        colorFlow = try container.decodeIfPresent(TextColorFlow.self, forKey: .colorFlow)
        // Words on a curve postdate everything: older text sits in its box.
        onPath = try container.decodeIfPresent(TextOnPath.self, forKey: .onPath)
        // A weight past bold and words set apart postdate everything: older
        // text is set at its named weight, every word alike.
        weightValue = try container.decodeIfPresent(Double.self, forKey: .weightValue)
        runs = try container.decodeIfPresent([TextStyledRun].self, forKey: .runs)
        // Hollow letters postdate everything: older text is filled.
        hollow = try container.decodeIfPresent(CGFloat.self, forKey: .hollow)
        // A width postdates hollow letters: older text is the face's own width.
        stretch = try container.decodeIfPresent(Double.self, forKey: .stretch)
    }
}

extension TextContent {

    /// The letter spacing a person may set, in em. Tighter than a fifth of the
    /// type and the letters sit on each other; looser than one em and they are
    /// not a word any more.
    public static let trackingRange: ClosedRange<CGFloat> = -0.2...1
    /// The line spacing a person may set, as a multiple of the type size.
    public static let lineHeightRange: ClosedRange<CGFloat> = 0.5...3
    /// The line spacing words in their face's own spacing are read as, where
    /// a number is needed: about what the system face draws.
    public static let usualLineHeight: CGFloat = 1.2

    /// The letter spacing in points: what is added after every letter.
    public var trackingPoints: CGFloat { (tracking ?? 0) * fontSize }

    /// The ramp the letters are filled with, or nil for words in one colour.
    ///
    /// A ramp only while its flat stand-in is still the words' colour: a title
    /// restyle, a saved colour or a colour key writes `colorHex` alone, and
    /// the words then wear that colour rather than a ramp nobody can see is
    /// still there.
    public var fillPaint: Paint? {
        guard let fill, fill.isGradient,
              fill.hex.caseInsensitiveCompare(colorHex) == .orderedSame else { return nil }
        return fill
    }

    /// The box the ramp runs across for one line whose words sit in `line`:
    /// the line itself, or a box `fillLength` times as wide slid across it by
    /// `fillShift`, the way CSS sizes and places a background behind each
    /// line of `background-clip: text`. Any coordinates; only x changes.
    public func fillBox(forLine line: CGRect) -> CGRect {
        let length = max(1, fillLength ?? 1)
        guard length > 1 else { return line }
        let width = line.width * CGFloat(length)
        let shift = CGFloat(min(max(fillShift ?? 0, 0), 1))
        return CGRect(x: line.minX - (width - line.width) * shift, y: line.minY,
                      width: width, height: line.height)
    }

    /// Takes on how `existing` is set, for words typed over it: re-wording a
    /// title keeps its spacing, and keeps its ramp unless a different colour
    /// was chosen while typing. Alignment rides separately
    /// (`EditorState.commitTextEdit`), as it always has.
    public mutating func keepSetting(of existing: TextContent) {
        tracking = existing.tracking
        lineHeight = existing.lineHeight
        stretch = existing.stretch
        fillLength = existing.fillLength
        fillShift = existing.fillShift
        colorFlow = existing.colorFlow
        onPath = existing.onPath
        if let ramp = existing.fillPaint, ramp.hex.caseInsensitiveCompare(colorHex) == .orderedSame {
            fill = ramp
        }
    }

    /// What the plate is painted with: one flat colour, the lower third's
    /// two-colour ramp, or any ramp the picker made; nil for no plate.
    public var platePaint: Paint? {
        guard let hex = plateHex else { return nil }
        if var ramp = plateGradient, ramp.isGradient {
            ramp.hex = hex
            return ramp
        }
        if let end = plateEndHex { return CaptionPlate.ramp(from: hex, to: end) }
        return Paint(hex: hex)
    }
}

/// A stretch of a text layer's characters drawn in another colour, counted in
/// UTF-16 units the way text layout counts them.
public struct TextHighlight: Hashable, Codable, Sendable {
    public var location: Int
    public var length: Int
    public var colorHex: String

    public init(location: Int, length: Int, colorHex: String) {
        self.location = location
        self.length = length
        self.colorHex = colorHex
    }
}

public struct AnnotationContent: Hashable, Codable, Sendable {
    public var shape: AnnotationShape
    public var strokeWidth: CGFloat
    /// What the outline is drawn in — and the whole of a line, arrow or
    /// highlight. Flat by default; it holds a gradient once one is chosen.
    public var paint: Paint {
        // One colour tints the chip: a caption wearing a chip style takes its
        // plate, edge and words from the line's ink (`ChipStyle.swift`). A
        // pill from before styles keeps the colours it was given.
        didSet { if paint.hex != oldValue.hex { rederiveChipParts() } }
    }
    /// The flat color of the outline. Everything that can only draw one color
    /// reads this: the caption pill's tone, a swatch, a contrast reading.
    /// Setting it makes the outline flat, which is what painting a shape a
    /// color means.
    public var colorHex: String {
        get { paint.hex }
        set { paint.hex = newValue; paint.kind = .solid }
    }
    /// Arrow-only: what the HEAD is painted, which is not what the shaft is.
    ///
    /// One colour used to drive both, so there was no way to point at something
    /// with a grey line and a red tip. The head is its own part now, with its
    /// own colour, exactly like a box's inside is its own part next to its
    /// edge. A new arrow's head starts the colour of its line, and an arrow
    /// drawn before this opens wearing the one colour it was drawn in
    /// (`init(from:)`), so nothing on an existing picture moves.
    public var headPaint: Paint
    /// The head's flat colour, for everything that can only read one. Setting
    /// it makes the head flat, which is what painting a part a colour means.
    public var headColorHex: String {
        get { headPaint.hex }
        set { headPaint.hex = newValue; headPaint.kind = .solid }
    }
    /// Where the outline sits relative to the shape's own box: wholly inside
    /// it, straddling the edge, or wholly outside it. Inside is what every
    /// shape drawn before there was a choice wears, and it is what an older
    /// document opens as (`BorderPosition.swift`).
    public var strokePosition: BorderPosition = .inside
    /// What the ENDS of an open line look like: flat, round or square.
    ///
    /// The same three answers a drawn path gives, read off the same model
    /// (`PathLineStyle.swift`), because "what does a line end in" is one
    /// question wherever the line was drawn. Round is what every line and
    /// every arrow in the app ended in before there was a choice, so nothing
    /// already on a canvas moves.
    ///
    /// It reaches a line's two ends and an arrow's tail. A box, an oval and a
    /// highlight have no ends at all and are never asked
    /// (`AnnotationContent.showsLineEnds`).
    public var lineEnd: PathLineEnd = .round
    /// For arrows/lines: start and end in layer-local coordinates.
    public var start: CGPoint
    public var end: CGPoint
    /// Arrow-only: user-facing arrowhead size multiplier (1 = the bold default).
    public var arrowheadScale: CGFloat
    /// Arrow-only: what the arrow ENDS IN — a solid head, a fine open one, a
    /// dot, a hollow dot, or nothing at all. The solid head is what every arrow
    /// had before there was a choice, so it is what an older document opens as.
    public var arrowheadStyle: ArrowheadStyle
    /// Arrow-only: how the arrow is DRAWN: clean and geometric, or one of the
    /// hand-made looks (`ArrowStyle.swift`). Paint, not drawing: the ends,
    /// colour, thickness and head size stay what they are whichever it wears.
    public var arrowStyle: ArrowStyle = .standard
    /// Arrow-only: the hand a hand-made arrow is drawn with. Every wobble, gap
    /// and swell comes from this number, so the same arrow is drawn the same
    /// way on the canvas, after reopening and in an export; Reshuffle picks a
    /// new one. Zero for every arrow drawn before there were styles.
    public var styleSeed: UInt32 = 0
    /// Arrow-only: where the bend handle has been dragged to, stated against
    /// the straight line between the ends so moving either end keeps the
    /// curve's shape (`ArrowBend.swift`). Nil is a straight arrow, which is
    /// every arrow drawn before arrows could bend.
    public var bend: ArrowBend?
    /// Line-only: the saved stroke this line wears (`SavedStrokes.swift`), or
    /// nil for a line of its own. The width and caps are all here as well:
    /// this only says where they came from.
    public var savedStrokeID: UUID?
    /// Rectangle-only: how round each of the four corners is (layer-local
    /// units). Square everywhere = sharp corners. The rasterizer draws a
    /// rounded stroke, so the border follows the corners instead of being
    /// clipped away by a layer-level rounded mask.
    ///
    /// One number is still the common case and still the way in
    /// (`CornerRadii`); four is what draws a card with a rounded top and a
    /// square bottom without laying a second shape over the first.
    public var cornerRadii: CornerRadii
    /// The one number all four corners are, for everything that only ever
    /// wanted even corners. Reading it while they disagree gives the roundest;
    /// writing it makes all four the same.
    public var cornerRadius: CGFloat {
        get { cornerRadii.uniform ?? cornerRadii.largest }
        set { cornerRadii = CornerRadii(newValue) }
    }
    /// Rectangle/ellipse-only: what the inside is painted with. Nil = no fill
    /// (the classic outline-only redline). Highlight ignores it (its color IS
    /// the fill).
    public var fill: Paint?
    /// The fill's flat color, for everything that can only read one. Setting
    /// it makes the fill flat.
    public var fillColorHex: String? {
        get { fill?.hex }
        set { fill = newValue.map { Paint(hex: $0) } }
    }
    /// How much of the line is drawn, start to end along it: an underline
    /// drawing itself on is this keyed (`StrokeTrim.swift`). Nil, the whole
    /// line, is what every shape drawn before it is.
    public var trim: StrokeTrim?
    /// Arrow-only: label text rendered as a pill at the arrow's tail, matching
    /// the measure tool's readout treatment. Nil = plain arrow.
    ///
    /// It goes through a setter rather than being stored directly for one
    /// reason: a label's three colours are the arrow's own now, and the moment
    /// a label first gets words is the moment they have to exist. Seeding them
    /// here rather than at each call site means EVERY way of captioning an
    /// arrow — the panel field, the canvas editor, a scripted walk, a copy
    /// taking its original's words — lands the same pill, toned from the
    /// arrow's colour AT THAT MOMENT rather than the colour it was drawn in.
    public var caption: String? {
        get { storedCaption }
        set {
            let had = Self.isRealCaption(storedCaption)
            storedCaption = newValue
            if !had, Self.isRealCaption(newValue) { seedCaptionColors() }
        }
    }
    /// Where the words actually live. Private so nothing can put words on an
    /// arrow without its label gaining the colours to draw them in.
    private var storedCaption: String?
    /// Arrow-only: what the label pill's inside is painted. Nil = no fill, the
    /// same way a box with no `fill` has no inside: the switch on the Label
    /// Fill row writes exactly this.
    public var captionFill: Paint?
    /// Arrow-only: what the ring round the label pill is painted. Nil = no
    /// edge. Its WIDTH still follows the arrow's thickness
    /// (`captionBorderWidth`); this is only what it is drawn in.
    public var captionBorder: Paint?
    /// Arrow-only: the label's own ink.
    ///
    /// Nil means this label has never had colours of its own — it is a pill
    /// from before the parts existed, or an arrow with no words yet. It is the
    /// one of the three that can never be switched off, which is what makes it
    /// the honest mark of "seeded or not": a fill of nil is a fill somebody
    /// took away, but a text colour of nil can only be a pill nobody has
    /// painted yet.
    public var captionTextColorHex: String?
    /// The label's ink, resolved: the white every caption has always been
    /// written in until somebody says otherwise.
    public var captionTextHex: String { captionTextColorHex ?? Self.captionTextDefaultHex }
    /// Arrow-only: the caption's text size in image pixels.
    public var captionFontSize: CGFloat
    /// Arrow-only: how round the caption pill's corners are, 0 square through
    /// 1 fully round. A PROPORTION of the pill's half-height rather than a
    /// number of points, so making the words bigger keeps the shape the label
    /// was given: a badge stays a badge instead of creeping towards square.
    public var captionRoundness: CGFloat
    /// Arrow-only: where the pill HANGS FROM, relative to the TAIL (`start`):
    /// the point on the pill's near side that stays put while the caption gets
    /// longer. Nil = the default, one `captionGap` past the tail along the
    /// shaft. Relative to the tail so an endpoint rebuild keeps it valid;
    /// `AnnotationBuilder.planningCaption` picks it against the canvas.
    public var captionOffset: CGSize?
    /// Arrow-only: which way the pill grows from that point, as a unit vector.
    /// Nil = along the shaft, away from the head. Picked once (when the caption
    /// field opens, or when the arrow changes) so a caption being typed grows
    /// away from the arrow instead of the whole bubble sliding off it.
    public var captionGrowth: CGSize?
    /// Arrow-only: true once the pill was dragged by hand. `captionOffset` is
    /// then the spot the user chose (relative to the tail) and the planner
    /// leaves it alone, only pulling it back onto the picture; false means
    /// the planner owns the offset and re-picks it whenever the arrow changes.
    public var captionPinned: Bool
    /// Arrow-only: the chip the caption sits on, one of ten premade looks
    /// (`ChipStyle.swift`). Nil is the pill every caption wore before there
    /// was a choice, painted in exactly the three colours it was given and
    /// left alone when the line is repainted; that is what an older document
    /// opens as.
    public var chipStyle: ChipStyle?
    /// Arrow-only: what sits at the front of the chip.
    public var chipMarker: ChipMarker {
        get { storedChipMarker ?? .standard }
        set { storedChipMarker = newValue == .standard ? nil : newValue }
    }
    /// The chip parts painted by hand under Advanced. A styled chip derives
    /// the rest from the line's ink; these keep what they were given until
    /// they are reset.
    public var captionPartsByHand: Set<CaptionPart> {
        get { storedCaptionPartsByHand ?? [] }
        set { storedCaptionPartsByHand = newValue.isEmpty ? nil : newValue }
    }
    /// Stored as nil when they say nothing, so a document with no chip styles
    /// in it is written exactly as it always was.
    private var storedChipMarker: ChipMarker?
    private var storedCaptionPartsByHand: Set<CaptionPart>?

    public init(shape: AnnotationShape, strokeWidth: CGFloat = 4, colorHex: String = "#FF3B30",
                start: CGPoint = .zero, end: CGPoint = .zero, arrowheadScale: CGFloat = 1,
                cornerRadii: CornerRadii = .none, fillColorHex: String? = nil,
                caption: String? = nil, captionFontSize: CGFloat = Self.captionFontSizeDefault) {
        self.shape = shape
        self.strokeWidth = strokeWidth
        self.paint = Paint(hex: colorHex)
        // A new arrow's head is the colour of its line. They part company the
        // moment either one is painted, and not before: nobody draws an arrow
        // meaning to give it a tip in a different colour.
        self.headPaint = Paint(hex: colorHex)
        self.start = start
        self.end = end
        self.arrowheadScale = arrowheadScale
        self.arrowheadStyle = .standard
        self.cornerRadii = cornerRadii
        self.fill = fillColorHex.map { Paint(hex: $0) }
        self.storedCaption = caption
        self.captionFill = nil
        self.captionBorder = nil
        self.captionTextColorHex = nil
        self.captionFontSize = captionFontSize
        self.captionRoundness = Self.captionRoundnessDefault
        self.captionOffset = nil
        self.captionGrowth = nil
        self.captionPinned = false
        // Words handed straight to the initialiser get their pill too: the
        // setter cannot run during initialisation, so this is the same seeding
        // said once more where Swift will not do it for us.
        if hasCaption { seedCaptionColors() }
    }

    /// `paint` and `fill` keep the key names their flat ancestors wrote —
    /// `colorHex`, `fillColorHex` — because a flat paint still writes a bare
    /// hex string there. Only a gradient writes an object, so a document with
    /// none in it is byte for byte what it always was.
    private enum CodingKeys: String, CodingKey {
        case shape, strokeWidth, strokePosition, lineEnd
        case paint = "colorHex"
        // The head's own colour, and the label's three. All four postdate every
        // arrow already on disk, so an absent key is what says "this one was
        // drawn before its parts came apart" and the decoder fills it in with
        // exactly what that arrow used to draw.
        case headPaint = "headColorHex"
        case captionFill = "captionFillColorHex"
        case captionBorder = "captionBorderColorHex"
        case captionTextColorHex
        case start, end, arrowheadScale, arrowheadStyle
        case arrowStyle, styleSeed, bend
        // The four corners keep the key one radius always wrote, and
        // `CornerRadii` reads either shape out of it.
        case cornerRadii = "cornerRadius"
        case fill = "fillColorHex"
        case storedCaption = "caption"
        case captionFontSize, captionRoundness
        case captionOffset, captionGrowth, captionPinned
        case trim
        case chipStyle
        case storedChipMarker = "chipMarker"
        case storedCaptionPartsByHand = "captionPartsByHand"
        case savedStrokeID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        shape = try c.decode(AnnotationShape.self, forKey: .shape)
        strokeWidth = try c.decode(CGFloat.self, forKey: .strokeWidth)
        // A bare hex string is what this key has always held; a gradient
        // writes an object under the same key, so old documents are untouched.
        paint = try c.decode(Paint.self, forKey: .paint)
        start = try c.decode(CGPoint.self, forKey: .start)
        end = try c.decode(CGPoint.self, forKey: .end)
        // The stroke had nowhere but inside to be until 2026-09-07, so every
        // shape written before then is wearing `inside` and draws unchanged.
        strokePosition = try c.decodeIfPresent(BorderPosition.self, forKey: .strokePosition)
            ?? .inside
        // Every line and every arrow drawn before 2026-09-15 ended in a half
        // circle, so an absent key is `round` and an old picture is unchanged.
        lineEnd = try c.decodeIfPresent(PathLineEnd.self, forKey: .lineEnd) ?? .round
        // `arrowheadScale` postdates AnnotationContent; old payloads omit it.
        arrowheadScale = try c.decodeIfPresent(CGFloat.self, forKey: .arrowheadScale) ?? 1
        // `arrowheadStyle` postdates the head being one shape; every arrow
        // drawn before it ended in the solid triangle and still does.
        arrowheadStyle = try c.decodeIfPresent(ArrowheadStyle.self, forKey: .arrowheadStyle)
            ?? .standard
        // How it is drawn postdates both; every arrow before it was the clean
        // one, drawn by no hand at all.
        arrowStyle = try c.decodeIfPresent(ArrowStyle.self, forKey: .arrowStyle) ?? .standard
        styleSeed = try c.decodeIfPresent(UInt32.self, forKey: .styleSeed) ?? 0
        // Bends postdate styles; every arrow before them was straight.
        bend = try c.decodeIfPresent(ArrowBend.self, forKey: .bend)
        // `cornerRadius` postdates AnnotationContent too, and reads either
        // shape: the single number every document written before there were
        // four corners holds, or the four a card with a rounded top needs.
        cornerRadii = try c.decodeIfPresent(CornerRadii.self, forKey: .cornerRadii) ?? .none
        // `fillColorHex` postdates both; legacy shapes are outline-only.
        fill = try c.decodeIfPresent(Paint.self, forKey: .fill)
        // The head postdates the one colour that drove the whole arrow, so an
        // arrow drawn before it opens with its head the colour of its line —
        // which is exactly what it drew.
        headPaint = try c.decodeIfPresent(Paint.self, forKey: .headPaint) ?? paint
        // Captions postdate everything above; legacy arrows are caption-free.
        storedCaption = try c.decodeIfPresent(String.self, forKey: .storedCaption)
        captionFill = try c.decodeIfPresent(Paint.self, forKey: .captionFill)
        captionBorder = try c.decodeIfPresent(Paint.self, forKey: .captionBorder)
        captionTextColorHex = try c.decodeIfPresent(String.self, forKey: .captionTextColorHex)
        captionFontSize = try c.decodeIfPresent(CGFloat.self, forKey: .captionFontSize)
            ?? Self.captionFontSizeDefault
        // The corner postdates the pill; every pill drawn before it was fully
        // round, which is what 1 means.
        captionRoundness = try c.decodeIfPresent(CGFloat.self, forKey: .captionRoundness)
            ?? Self.captionRoundnessDefault
        // Planned placement postdates captions; absent = the tail default.
        captionOffset = try c.decodeIfPresent(CGSize.self, forKey: .captionOffset)
        // Growth direction postdates the offset; absent = along the shaft.
        captionGrowth = try c.decodeIfPresent(CGSize.self, forKey: .captionGrowth)
        // Hand placement postdates planning; an old offset was the planner's.
        captionPinned = try c.decodeIfPresent(Bool.self, forKey: .captionPinned) ?? false
        // A trim postdates every shape; absent is the whole line.
        trim = try c.decodeIfPresent(StrokeTrim.self, forKey: .trim)
        // Chip styles postdate every caption above: absent is the pill it was.
        chipStyle = try c.decodeIfPresent(ChipStyle.self, forKey: .chipStyle)
        storedChipMarker = try c.decodeIfPresent(ChipMarker.self, forKey: .storedChipMarker)
        storedCaptionPartsByHand = try c.decodeIfPresent(Set<CaptionPart>.self,
                                                         forKey: .storedCaptionPartsByHand)
        // A saved stroke on a line postdates everything above.
        savedStrokeID = try c.decodeIfPresent(UUID.self, forKey: .savedStrokeID)
        // A label written before it had colours of its own keeps the three it
        // was drawn in: the darkened tone of the arrow's colour, that colour
        // for its edge, white for its words. `captionTextColorHex` is the mark,
        // because it is the one of the three nobody can switch off — so nil
        // there can only mean a pill nobody has painted. Nothing on an existing
        // picture moves.
        if hasCaption, captionTextColorHex == nil { seedCaptionColors() }
    }
}

extension AnnotationContent {
    /// Default caption text size (image pixels) — the measure label's default.
    public static let captionFontSizeDefault: CGFloat = 20
    /// How round a caption pill is unless it is told otherwise: fully, which is
    /// the only shape the pill had before the corner was adjustable.
    public static let captionRoundnessDefault: CGFloat = 1
    /// The corner control's travel: square at one end, fully round at the other.
    public static let captionRoundnessRange: ClosedRange<CGFloat> = 0...1
    /// The breathing space the caption planner keeps: how far the pill has to
    /// clear the arrowhead by, and how far past the tail the shaft has to run
    /// before the pill counts as sitting ON it. NOT a gap between the tail and
    /// the pill — the pill touches the tail (see `captionAttachment`).
    public static let captionGap: CGFloat = 6
    /// Extra frame slack around the chip reservation so the pill's drop shadow
    /// never clips at the layer edge.
    public static let captionShadowPadding: CGFloat = 12

    /// Whether this annotation renders a caption pill: arrows only, and only
    /// when the caption has real text.
    public var hasCaption: Bool {
        shape == .arrow && Self.isRealCaption(caption)
    }

    /// Words rather than nothing and rather than blank space. Written down once
    /// because `caption`'s own setter has to ask the same question to know
    /// whether a label has just come into being.
    static func isRealCaption(_ text: String?) -> Bool {
        guard let text else { return false }
        return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Gives the label the three colours it has always been drawn in: the
    /// darkened tone of the arrow's own colour behind white words, ringed in
    /// that colour.
    ///
    /// Called when a label first gets words, and when an arrow captioned by an
    /// older build is opened. From then on the three are the arrow's own and
    /// nothing derives them again, so repainting the line leaves the pill
    /// exactly as it was.
    mutating func seedCaptionColors() {
        if chipStyle != nil {
            rederiveChipParts()
            return
        }
        captionTextColorHex = Self.captionTextDefaultHex
        captionFill = Paint(hex: captionChipColor.hexString)
        captionBorder = Paint(hex: paint.hex)
    }

    /// Padding inside the caption pill, each side — the measure chip's
    /// proportions (8px of padding per 18px of text) at the caption's size.
    public var captionPadding: CGFloat {
        captionFontSize * MeasureContent.labelPadding / MeasureContent.labelFontSize
    }

    /// The height a caption pill is assumed to draw at, without measuring a
    /// single glyph — the line box plus padding top and bottom, in the same
    /// shape a measure readout's `labelPillHeight` takes. It is deliberately a
    /// hair generous: SF Pro's line box is about 1.19 em plus the two points of
    /// slack `TextRasterizer` leaves on each side, and this has to be at least
    /// the drawn height at every caption size or the badge floor below comes
    /// out short of its proportion on the canvas
    /// (`CaptionPillShapeTests.theAssumedPillHeightIsNeverShorterThanTheDrawnOne`).
    public var captionPillHeight: CGFloat {
        captionPillHeight(forLines: 1)
    }

    /// The same assumption for a caption of several lines: one line's box per
    /// line, evenly, on top of the single line pill. The extra per line is a
    /// hair more than a line box (1.3 em against the 1.19 SF Pro lays out), so
    /// a four line pill is reserved a little roomier than it draws rather than
    /// a little tighter, which is the direction that cannot clip.
    public func captionPillHeight(forLines lines: Int) -> CGFloat {
        let extra = CGFloat(max(lines, 1) - 1) * captionFontSize * 1.3
        return captionFontSize * 1.2 + 5 + 2 * captionPadding + extra
    }

    /// The narrowest a caption pill is ever drawn: `labelBadgeAspect` wider
    /// than a ONE LINE pill is tall, so a one character caption (or an empty
    /// field) still reads as a badge lying on its side rather than a lozenge
    /// standing on end.
    ///
    /// One line, whatever the caption really has: it is a floor on how narrow a
    /// SHORT label may be, not a proportion the pill has to keep. Scaled with
    /// the line count, four short words stacked up would be blown out into a
    /// banner three times wider than the words in it.
    ///
    /// It is the measure readout's proportion, not a number of its own. A
    /// caption and a measurement are the same pill, and a "1" beside a "4 px"
    /// used to be a nearly round bubble (1.2 wide for tall) next to a badge
    /// (1.7), which read as two different kinds of object on one canvas.
    ///
    /// Derived from the font size and padding alone, never from measured
    /// glyphs, because two places need the SAME number: the rasterizer, which
    /// knows the real text height, and `estimatedCaptionSize`, which reserves
    /// the frame from a character count and has no text measurement at all. A
    /// floor either of them could compute differently is a floor the drawn pill
    /// can spill out of.
    public var captionMinPillWidth: CGFloat {
        captionPillHeight * MeasureContent.labelBadgeAspect
    }

    /// The tone a label pill is SEEDED from: the arrow color darkened the way
    /// the measure defaults pair #FF3B30 ink with a #8C201A chip, so any arrow
    /// color gets a matching dark pill that white text stays legible on.
    ///
    /// It is no longer what gets DRAWN. `captionFill` is, and a label's fill
    /// starts as a copy of this the moment the label first has words. That is
    /// the whole point of the change: the pill's colours are chosen, and this
    /// is only where the choosing starts from so that nobody has to make one.
    public var captionChipColor: RGBA {
        // `LabelPlate` IS this rule, lifted out so the canvas name chips can
        // sit on the same plate rather than on a second one invented beside it.
        LabelPlate.tone(from: RGBA(hex: colorHex) ?? RGBA(r: 1, g: 0.23, b: 0.19))
    }

    /// The lightest a caption chip gets: dark enough that white text reads on
    /// it. The default red pair (#8C201A) sits just under this.
    public static let captionChipMaxLuminance: Double = LabelPlate.maximumLuminance

    /// The pill's fill opacity — as solid as the measure chip. It used to be
    /// 92%, which read as a softer, different control beside a caliper's
    /// readout; the two labels are one treatment.
    public static let captionChipOpacity = Double(MeasureColors.standard.chipOpacity)

    /// The caption's text color unless a label says otherwise — the measure
    /// readout's white. Renamed off `captionTextColorHex`, which is now the
    /// label's OWN colour, so the two can never be mistaken for each other.
    public static let captionTextDefaultHex = MeasureColors.standard.textColorHex

    /// The pill's border, in the arrow's own ink like the measure chip's border
    /// is in the caliper's: heavy enough to read on a thin arrow, still a
    /// hairline beside a thick shaft.
    public var captionBorderWidth: CGFloat { min(max(1.5, strokeWidth / 2), 3) }

    /// The width the pill's edge is actually DRAWN at: nothing at all when the
    /// edge has been switched off.
    ///
    /// Kept apart from `captionBorderWidth` on purpose. That one is geometry —
    /// where the pill hangs, how much room it reserves — and it has to stay the
    /// same whether the edge is painted or not, or the label would jump
    /// sideways the moment somebody took its ring off.
    public var drawnCaptionBorderWidth: CGFloat {
        captionBorder == nil ? 0 : captionBorderWidth
    }

    /// This annotation with its label's colours filled in, for anything that
    /// has to draw the pill BEFORE there are words in it.
    ///
    /// The on-canvas caption field is the case: it opens on an arrow with no
    /// caption at all, and it draws the bubble you are about to type into. The
    /// label has no colours of its own yet, so it borrows the ones it is about
    /// to be given — which is the same seeding, one moment early, and means the
    /// bubble you type in is the bubble that lands.
    public var withSeededCaptionColors: AnnotationContent {
        guard captionTextColorHex == nil else { return self }
        var copy = self
        copy.seedCaptionColors()
        return copy
    }

    /// What to say when the label's words would not read on its fill, or nil
    /// when they will.
    ///
    /// The old derivation could not produce an unreadable pill: it darkened the
    /// tone until white sat on it. Choosing the two colours is worth more than
    /// that guarantee, so the guarantee becomes a sentence instead of a rule —
    /// nothing is refused and nothing is corrected behind anyone's back, the
    /// panel just says the words will be hard to read.
    ///
    /// Silent when there is no fill: the words then sit on whatever is under
    /// the arrow, which nothing here can see, so a warning would be a guess.
    public var captionLegibilityNote: String? {
        // WCAG contrast as drawn, under the 4.5:1 every chip style keeps by
        // itself (markup.md section 3). A panel label, not a sentence.
        guard let ratio = captionWordContrast, ratio < 4.5 else { return nil }
        return "Words are hard to read on this chip"
    }

    /// The pill around a laid-out line of caption text: padding on every side,
    /// and never narrower than `captionMinPillWidth`. The rasterizer and the
    /// on-canvas field both size themselves with this, so the bubble you type
    /// in is the bubble that lands.
    public func captionPillSize(forTextSize text: CGSize) -> CGSize {
        CGSize(width: max(text.width + 2 * captionPadding, captionMinPillWidth) + captionLeadWidth,
               height: text.height + 2 * captionPadding)
    }

    /// A capsule, whatever the pill's height — the measure chip's corner.
    ///
    /// A pill of SEVERAL lines takes its curve from one line's share of itself,
    /// not from half its own height: half of a four line pill's height is a
    /// radius wider than the words in it, and four short words come out as an
    /// egg standing on end. One line's share keeps a tall label the same kind
    /// of object as a short one, only taller. One line is untouched.
    public func captionCornerRadius(pillHeight: CGFloat) -> CGFloat {
        let lines = CGFloat(ArrowCaptionEntry.lineCount(of: caption ?? ""))
        let oneLine = lines > 1
            ? (pillHeight - 2 * captionPadding) / lines + 2 * captionPadding
            : pillHeight
        return max(min(pillHeight, oneLine), 0) / 2 * min(max(captionRoundness, 0), 1)
    }

    /// A generous estimate of the caption pill's footprint, used for frame
    /// reservation and hit-testing. The rasterizer measures the real text and
    /// hangs the (smaller) pill from the same attachment, so it always sits
    /// inside the box this estimate reserved — which is why the same width
    /// floor the rasterizer draws with is applied here too: without it a one
    /// character caption reserves less room than it draws.
    /// A caption of several lines is as wide as its LONGEST line and as tall as
    /// all of them, the same way the drawn pill is.
    public var estimatedCaptionSize: CGSize {
        let text = caption ?? ""
        let chars = CGFloat(max(ArrowCaptionEntry.longestLine(of: text).count, 1) + 1)
        let w = max(chars * captionFontSize * 0.75 + 2 * captionPadding, captionMinPillWidth)
            + captionLeadWidth
        let h = captionPillHeight(forLines: ArrowCaptionEntry.lineCount(of: text))
        return CGSize(width: w.rounded(.up), height: h.rounded(.up))
    }

    /// The pill a caption's spot is picked against when the field opens: room
    /// for a real sentence (about 24 characters) at this caption's size, so the
    /// direction chosen on the first keystroke still holds the last one.
    public var captionRoomProbeSize: CGSize {
        var probe = self
        probe.caption = String(repeating: "n", count: 24)
        let room = probe.estimatedCaptionSize
        let now = estimatedCaptionSize
        return CGSize(width: max(room.width, now.width), height: max(room.height, now.height))
    }

    /// Which way the pill grows from its attachment: a unit vector. The picked
    /// direction when there is one, otherwise the way the shaft runs away from
    /// the head, squared off to that shaft's dominant axis. A zero-length arrow
    /// grows upward.
    ///
    /// Squared off because a caption is a wide, short capsule: let it grow on a
    /// diagonal and the corner nearest the arrow slides sideways with every
    /// character, which is the drift this whole anchoring exists to stop. On the
    /// axes — where most arrows are drawn — this is exactly the shaft direction.
    public func captionGrowthDirection() -> CGSize {
        if let captionGrowth {
            let length = hypot(captionGrowth.width, captionGrowth.height)
            if length > 0 {
                return CGSize(width: captionGrowth.width / length,
                              height: captionGrowth.height / length)
            }
        }
        // Away from the head along the shaft as it LEAVES the tail, which on a
        // bent arrow is not the straight line to the tip.
        var dx = start.x - end.x
        var dy = start.y - end.y
        if bend != nil, bends {
            let tail = spine.direction(at: 0)
            dx = -tail.dx
            dy = -tail.dy
        }
        if dx == 0, dy == 0 { return CGSize(width: 0, height: -1) }
        if abs(dx) >= abs(dy) { return CGSize(width: dx < 0 ? -1 : 1, height: 0) }
        return CGSize(width: 0, height: dy < 0 ? -1 : 1)
    }

    /// The point the pill hangs from (same coordinate space as `start`/`end`):
    /// the middle of its near side. By default that point IS the tail, so the
    /// shaft runs into the pill and the two read as one object; a planned or
    /// hand-placed spot overrides it. This point does NOT move when the caption
    /// gets longer, which is what makes a caption being typed grow away from
    /// the arrow instead of walking off it.
    ///
    /// It used to sit one `captionGap` past the tail. The pill then floated
    /// beside the arrow rather than being attached to it, which is what the
    /// user reported on 2026-09-05.
    public func captionAttachment() -> CGPoint {
        if let captionOffset {
            return CGPoint(x: start.x + captionOffset.width, y: start.y + captionOffset.height)
        }
        return start
    }

    /// Where a pill of `size` centers: the attachment plus half the pill's
    /// reach along the growth direction. Pass the measured pill (the rasterizer
    /// and the on-canvas field both do) and the near side lands exactly on the
    /// attachment; pass the estimate and you get `captionAnchor`.
    public func captionPillCenter(forPillSize size: CGSize) -> CGPoint {
        let d = captionGrowthDirection()
        let attachment = captionAttachment()
        let extent = (abs(d.width) * size.width + abs(d.height) * size.height) / 2
        return CGPoint(x: attachment.x + d.width * extent, y: attachment.y + d.height * extent)
    }

    /// Where the pill centers at its ESTIMATED size: what frame reservation and
    /// hit-testing use, so the generous box they draw around the label always
    /// starts at the same attachment the real pill does.
    public func captionAnchor() -> CGPoint {
        captionPillCenter(forPillSize: estimatedCaptionSize)
    }
}

/// How big an arrow caption's pill REALLY is, asked of whoever can lay out
/// type. PhotonzCore cannot, so its own `estimatedCaptionSize` is a generous
/// reservation — 408pt wide for a sentence that measures 245 — which is right
/// for keeping a frame big enough and wrong for anything a hand aims at.
///
/// Hit-testing takes one of these so a click lands on the label a person can
/// see. Returning nil for a caption means "no measurement here", and the
/// estimate stands in.
public typealias CaptionPillSizing = @Sendable (AnnotationContent) -> CGSize?

/// The silhouette of a zoom callout's box and its source outline. Circle is
/// drawn as a maximal rounded rect (a capsule when the box isn't square), so
/// box and outline read as the same shape at different aspect ratios.
public enum ZoomCalloutShape: String, CaseIterable, Hashable, Codable, Sendable {
    case rectangle
    case circle
}

public struct ZoomCalloutContent: Hashable, Codable, Sendable {
    /// Region of the canvas being magnified, in canvas coordinates.
    public var sourceRect: CGRect
    public var magnification: CGFloat
    public var shape: ZoomCalloutShape
    /// How strongly the band between the two leader lines is tinted with the
    /// line colour, nought to one. Nought draws no band at all.
    public var fillOpacity: CGFloat {
        didSet { fillOpacity = Self.clampedFillOpacity(fillOpacity) }
    }

    /// What a new callout's band is tinted at (the user, 2026-10-13).
    public static let defaultFillOpacity: CGFloat = 0.1

    /// What a callout saved before the band existed opens with: none, so a
    /// saved document opens looking exactly as it was saved, and the Current
    /// release, which has no control for the band, keeps drawing what it drew.
    public static let savedBeforeBandFillOpacity: CGFloat = 0

    public static func clampedFillOpacity(_ value: CGFloat) -> CGFloat {
        guard value.isFinite else { return defaultFillOpacity }
        return min(max(value, 0), 1)
    }

    public init(sourceRect: CGRect, magnification: CGFloat = 2,
                shape: ZoomCalloutShape = .rectangle,
                fillOpacity: CGFloat = ZoomCalloutContent.defaultFillOpacity) {
        self.sourceRect = sourceRect
        self.magnification = magnification
        self.shape = shape
        self.fillOpacity = Self.clampedFillOpacity(fillOpacity)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sourceRect = try container.decode(CGRect.self, forKey: .sourceRect)
        magnification = try container.decode(CGFloat.self, forKey: .magnification)
        // `shape` postdates ZoomCalloutContent; old payloads omit it.
        shape = try container.decodeIfPresent(ZoomCalloutShape.self, forKey: .shape) ?? .rectangle
        // So does the band's tint.
        fillOpacity = Self.clampedFillOpacity(
            try container.decodeIfPresent(CGFloat.self, forKey: .fillOpacity)
                ?? Self.savedBeforeBandFillOpacity)
    }

    /// The corner radius a box of `boxSize` actually renders with: circles max
    /// it out (capsule on non-square boxes), rectangles follow the style.
    public func effectiveCornerRadius(boxSize: CGSize, styleRadius: CGFloat) -> CGFloat {
        shape == .circle ? min(boxSize.width, boxSize.height) / 2 : styleRadius
    }
}

/// A layer whose content is other layers.
///
/// Children are held in the same bottom-up order as the document's top-level
/// stack (index 0 draws first). Each child's `frame` is measured from the
/// GROUP'S OWN ORIGIN, not from the canvas, which is what lets the same subtree
/// sit in two places at once without rewriting a number inside it. Groups only
/// translate — they never scale or rotate what they hold — so a layer's canvas
/// position is the sum of the origins from it up to the canvas, plain addition.
/// See `docs/design/ui-building.md`.
/// A **frame** is this same group with `isFrame` set: the one difference is
/// that its layer's stored `frame.size`, unused by an ordinary group, becomes
/// a real box the contents live in. That is what a screen is built on, and it
/// is why a document can hold several screens side by side without growing a
/// pages concept of its own.
public struct GroupContent: Hashable, Codable, Sendable {
    public var children: [Layer]
    /// Whether this group is a frame: a fixed box with a size of its own,
    /// rather than a box that follows whatever is inside it.
    public var isFrame: Bool
    /// What somebody has SAID about hiding whatever sticks out past this
    /// container's box, or nil while nobody has said anything. Kept apart from
    /// the answer below because the two kinds of container start from opposite
    /// places: a screen has always cut off what leaves it, and a group has
    /// always let it hang out, so a document saved before a group could be
    /// asked opens drawing exactly what it drew.
    var clipsContentsSetting: Bool?

    /// Whether this container hides what sticks out past its box. Meaningless
    /// for a container with no box of its own (`Layer.hasBoxOfItsOwn`), which
    /// has nothing hanging out of it in the first place.
    public var clipsContents: Bool {
        get { clipsContentsSetting ?? isFrame }
        set { clipsContentsSetting = newValue }
    }
    /// The surface a frame paints behind its contents ("#FFFFFF" for a white
    /// screen), or nil for a frame you can see straight through. Ordinary
    /// groups never paint one. Flat by default; it holds a gradient once one
    /// is chosen.
    public var background: Paint?
    /// The surface's flat color, for everything that can only read one.
    /// Setting it makes the surface flat.
    public var backgroundHex: String? {
        get { background?.hex }
        set { background = newValue.map { Paint(hex: $0) } }
    }
    /// Set on a **main component**: the identity every future instance points
    /// at, and what the Library lists (`docs/design/ui-building.md`, step C4).
    /// It is not the layer's own id, because a copy of a main is its own
    /// component and needs an identity that did not exist before.
    public var componentID: UUID?
    /// Set on a **main component** that is one of several versions of itself:
    /// which version this drawing is (`ComponentVersion`). Nil on a component
    /// that has only ever had one, which is every component saved before
    /// versions existed.
    public var versionID: UUID?
    /// Set on a **main component**: what this version is called in the menu on
    /// a copy — "Default", "Disabled". Nil while the component has one version,
    /// because there is nothing to tell it apart from.
    public var versionName: String?
    /// Set on a **main component**: what the PROPERTY these drawings are
    /// options of is called — "Variant" until somebody calls it State or Type
    /// (`ComponentVariantProperty`). Every drawing of the component carries the
    /// same answer, so deleting the one it was typed on does not take it away.
    /// Nil is a component nobody has renamed it on, which is every component
    /// saved before a variant was a property.
    public var variantName: String?
    /// Set on a **main component** whose component asks more than one variant
    /// question: this drawing's answers to every question AFTER the first, Size
    /// beside Variant (`ComponentVariantProperty`). The first question keeps
    /// its answer in `versionName` and its name in `variantName`, so a
    /// component asking only one writes nothing here and a document saved
    /// before a second question existed is byte for byte what it was.
    public var variantAnswers: [ComponentVariantAnswer] = []
    /// Set on an **instance**: the combination of answers this copy asked for,
    /// when nobody drew that combination. The copy shows the nearest drawing
    /// that was drawn (`instanceVersion`) and keeps asking for this, so its
    /// rows on the panel say what was picked. Empty is a copy showing exactly
    /// the drawing it asked for, which is every copy of a one-question
    /// component.
    public var instanceAnswers: [ComponentVariantAnswer] = []
    /// Set on an **instance**: the component this copy follows
    /// (`docs/design/ui-building.md`, step C5). Its children are not its own —
    /// the document keeps them equal to the main's, so editing the main is the
    /// only way anything inside a copy changes.
    public var instanceOf: UUID?
    /// Set on an **instance**: which version of its component this copy shows.
    /// Nil is a copy showing the component's first version, which is every copy
    /// of a component that has only one.
    public var instanceVersion: UUID?
    /// Set on a **main component**: the knobs it exposes, which are the only
    /// things a copy of it may set (`docs/design/ui-building.md`, step C6).
    /// Each one reaches one layer inside this group.
    public var properties: [ComponentProperty]
    /// Set on an **instance**: this copy's answers to the knobs its original
    /// exposes. They are the only things a copy owns; everything else inside it
    /// is refilled from the original after every edit.
    public var overrides: [ComponentOverride]
    /// Set on an **instance**: the type this copy has chosen for pieces inside
    /// it (`ComponentPieceTextStyle`). A saved text style let go on the words
    /// inside ONE copy sets that copy and nothing else, which is one more of
    /// the things a copy is allowed to own alongside its colour, its size, its
    /// room and its wording. Empty is a copy whose type is all its original's,
    /// which is every copy until somebody drops a style on it.
    public var pieceTextStyles: [ComponentPieceTextStyle] = []
    /// Set on an **instance**: the original's look as of the last time this
    /// copy was put in step with it. Anything the copy's own look differs from
    /// this by is a part somebody set on the copy, and that part stops
    /// following (`docs/design/ui-building.md`, "A copy follows the original's
    /// look"). Nil means this copy has never met its original — a document
    /// saved before the look followed — and the next sync adopts the
    /// original's look as the memory without changing one pixel.
    public var followedStyle: LayerStyle?
    /// Set on an **instance**: the width and height this copy has been given
    /// for itself, where it has been given them (`InstanceSize`). Nil, or a nil
    /// side, is a copy that is the size of its original on that side — which is
    /// every copy until somebody drags its handle or types a number. It is
    /// written OVER the original's layout after every edit rather than refilled
    /// from it, which is what makes the same nav bar 1200 wide on a desktop
    /// screen and 375 on a phone without either one leaving the family.
    public var instanceSize: InstanceSize?
    /// How everything inside this group lines up when the group is resized —
    /// the container's default, which any one child may override with its own
    /// `Layer.placement` (`docs/design/ui-building.md`, "Resizing places the
    /// pieces"). Nil, or a nil axis, means the proportional multiply this app
    /// did before placement existed, so a group made before it decodes and
    /// resizes exactly as it always has.
    public var contentPlacement: LayerPlacement?
    /// Set when this group arranges its own contents: a stack along one axis,
    /// or a grid of rows (`GroupLayout`). Nil is a group that holds whatever
    /// you dragged into it wherever you dragged it, which is every group this
    /// app has ever made and every group in every document saved before this.
    public var layout: GroupLayout?
    /// Set on a **frame**: the column layout this screen is designed to, drawn
    /// over it and pulling at a drag (`FrameColumns`). Nil is a screen nobody
    /// has given columns, which is every screen made before this existed.
    public var columns: FrameColumns?
    /// Set on a **main component** that follows the shared shelf
    /// (`SharedComponents`): editing it publishes it, and an edit made to it in
    /// another document arrives here. False is a component that belongs to this
    /// document alone, which is every component made before the shelf existed.
    public var isShared: Bool = false
    /// Set on a **Captions layer**: the look every caption inside it wears
    /// (`CaptionLook.swift`). Its children are the transcript, one cue each,
    /// and every one of them fills this group's box. Nil is an ordinary group.
    public var captionLook: CaptionLook?
    /// Set on a Captions layer a lower third moved: the box it had before,
    /// so another style puts it back (`CaptionLook.sitsLowLeft`).
    public var captionsHome: CGRect?
    /// Set on a Captions layer: the recording its words were heard off (the
    /// sound's id), so a freeze of that recording's clip takes them with it
    /// (`HoldPush.swift`). Nil on every other group, and on captions written
    /// before this was kept.
    public var captionsHeardOff: UUID?
    /// Set on a title's group: the design it was built from and where its
    /// knobs stand (`TitleRestyle.swift`). Nil on every other group.
    public var titleRecipe: TitleRecipe?
    /// Set on a group that keeps what it holds in space: its children turn
    /// along with it and are drawn furthest first, Apple Motion's 3D group and
    /// CSS's `preserve-3d` (`Space3D.swift`). Nil, the default, flattens: what
    /// the group holds is drawn in the order the layers list gives it, as one
    /// flat card, and the card turns as one, which is Keynote's and Motion's
    /// ordinary group. Nil is every group in every document written before
    /// this existed.
    public var keeps3D: Bool?
    /// Set on the group a Size measurement lands as: a faint box over what was
    /// measured, its width caliper and its height caliper (`MeasureSizeGroup`).
    /// Nil on every other group, and on every group written before a size was
    /// one thing rather than two loose calipers.
    public var measuresSize: Bool?

    public init(children: [Layer] = [], isFrame: Bool = false,
                clipsContents: Bool? = nil, backgroundHex: String? = nil,
                componentID: UUID? = nil, instanceOf: UUID? = nil,
                properties: [ComponentProperty] = [], overrides: [ComponentOverride] = [],
                followedStyle: LayerStyle? = nil, contentPlacement: LayerPlacement? = nil) {
        self.children = children
        self.isFrame = isFrame
        // A screen is born with the answer it has always given, so it saves and
        // opens byte for byte as it did. A group is born with none.
        self.clipsContentsSetting = clipsContents ?? (isFrame ? true : nil)
        self.background = backgroundHex.map { Paint(hex: $0) }
        self.componentID = componentID
        self.instanceOf = instanceOf
        self.properties = properties
        self.overrides = overrides
        self.followedStyle = followedStyle
        self.contentPlacement = contentPlacement
    }

    private enum CodingKeys: String, CodingKey {
        case children, isFrame, clipsContents, backgroundHex, componentID, instanceOf
        case properties, overrides, followedStyle, instanceSize, contentPlacement, layout
        case versionID, versionName, instanceVersion, columns, shared, pieceTextStyles
        case variantName, captions, variantAnswers, instanceAnswers, captionsHome, title
        case keeps3D, measuresSize, heardOff
    }

    /// Only a frame writes the frame keys and only a main writes the component
    /// key, so an ordinary group encodes exactly as it did before either
    /// existed and a document saved then decodes unchanged.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(children, forKey: .children)
        try c.encodeIfPresent(componentID, forKey: .componentID)
        try c.encodeIfPresent(instanceOf, forKey: .instanceOf)
        // Only a component somebody gave a second version to writes these, so
        // one saved before versions existed is byte for byte what it was.
        if componentID != nil {
            try c.encodeIfPresent(versionID, forKey: .versionID)
            try c.encodeIfPresent(versionName, forKey: .versionName)
            // ...and only a component whose variant property somebody renamed
            // writes this one, so one still calling it Variant is byte for byte
            // what it was.
            try c.encodeIfPresent(variantName, forKey: .variantName)
            // ...and only one asking a second question writes its answers.
            if !variantAnswers.isEmpty { try c.encode(variantAnswers, forKey: .variantAnswers) }
            // Only a component somebody put on the shared shelf writes this, so
            // one that belongs to its document alone is byte for byte what it
            // always was.
            if isShared { try c.encode(true, forKey: .shared) }
        }
        if instanceOf != nil { try c.encodeIfPresent(instanceVersion, forKey: .instanceVersion) }
        if instanceOf != nil, !instanceAnswers.isEmpty {
            try c.encode(instanceAnswers, forKey: .instanceAnswers)
        }
        // A group that exposes nothing and answers nothing writes neither key,
        // so a document saved before knobs existed is byte for byte what it was.
        if !properties.isEmpty { try c.encode(properties, forKey: .properties) }
        if !overrides.isEmpty { try c.encode(overrides, forKey: .overrides) }
        // ...and only a copy somebody gave its own type to writes this one, so
        // a document saved before a copy could wear a style of its own is byte
        // for byte what it was.
        if !pieceTextStyles.isEmpty { try c.encode(pieceTextStyles, forKey: .pieceTextStyles) }
        // Only a copy remembers a look, so a group that is not one encodes
        // exactly as it did before the look followed.
        if instanceOf != nil { try c.encodeIfPresent(followedStyle, forKey: .followedStyle) }
        // ...and only a copy somebody has resized writes a size of its own, so
        // a copy that follows its original is byte for byte what it always was.
        if instanceOf != nil, instanceSize?.isFollowing == false {
            try c.encode(instanceSize, forKey: .instanceSize)
        }
        // A group that never had a placement set writes no key, so a document
        // saved before placement existed is byte for byte what it was.
        try c.encodeIfPresent(contentPlacement?.normalized, forKey: .contentPlacement)
        // Only a Captions layer writes its look, so every other group is byte
        // for byte what it was.
        try c.encodeIfPresent(captionLook, forKey: .captions)
        try c.encodeIfPresent(captionsHome, forKey: .captionsHome)
        try c.encodeIfPresent(captionsHeardOff, forKey: .heardOff)
        // Only a title writes its recipe, so every other group is byte for
        // byte what it was.
        try c.encodeIfPresent(titleRecipe, forKey: .title)
        // Only a group somebody asked to arrange itself writes this key, so a
        // document saved before stacks and grids existed is byte for byte what
        // it was.
        try c.encodeIfPresent(layout, forKey: .layout)
        // Only a group told to keep its contents in space writes this, so
        // every other group is byte for byte what it was.
        if keeps3D == true { try c.encode(true, forKey: .keeps3D) }
        // Only a Size measurement writes this, so every other group is byte
        // for byte what it was.
        if measuresSize == true { try c.encode(true, forKey: .measuresSize) }
        // A group nobody has asked about cutting off its overflow writes no
        // key, so a document saved before it could be asked is byte for byte
        // what it was.
        if !isFrame { try c.encodeIfPresent(clipsContentsSetting, forKey: .clipsContents) }
        guard isFrame else { return }
        try c.encode(true, forKey: .isFrame)
        try c.encode(clipsContents, forKey: .clipsContents)
        try c.encodeIfPresent(background, forKey: .backgroundHex)
        // Only a screen somebody gave columns writes this key, so a document
        // saved before columns existed is byte for byte what it was.
        try c.encodeIfPresent(columns, forKey: .columns)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        children = try c.decode([Layer].self, forKey: .children)
        isFrame = try c.decodeIfPresent(Bool.self, forKey: .isFrame) ?? false
        keeps3D = try c.decodeIfPresent(Bool.self, forKey: .keeps3D) == true ? true : nil
        measuresSize = try c.decodeIfPresent(Bool.self, forKey: .measuresSize) == true ? true : nil
        clipsContentsSetting = try c.decodeIfPresent(Bool.self, forKey: .clipsContents)
        // A bare hex string is what this key has always held; a gradient
        // writes an object under the same key.
        background = try c.decodeIfPresent(Paint.self, forKey: .backgroundHex)
        componentID = try c.decodeIfPresent(UUID.self, forKey: .componentID)
        instanceOf = try c.decodeIfPresent(UUID.self, forKey: .instanceOf)
        versionID = try c.decodeIfPresent(UUID.self, forKey: .versionID)
        versionName = try c.decodeIfPresent(String.self, forKey: .versionName)
        variantName = try c.decodeIfPresent(String.self, forKey: .variantName)
        variantAnswers = try c.decodeIfPresent([ComponentVariantAnswer].self,
                                               forKey: .variantAnswers) ?? []
        instanceAnswers = try c.decodeIfPresent([ComponentVariantAnswer].self,
                                                forKey: .instanceAnswers) ?? []
        instanceVersion = try c.decodeIfPresent(UUID.self, forKey: .instanceVersion)
        properties = try c.decodeIfPresent([ComponentProperty].self, forKey: .properties) ?? []
        overrides = try c.decodeIfPresent([ComponentOverride].self, forKey: .overrides) ?? []
        pieceTextStyles = try c.decodeIfPresent([ComponentPieceTextStyle].self,
                                                forKey: .pieceTextStyles) ?? []
        followedStyle = try c.decodeIfPresent(LayerStyle.self, forKey: .followedStyle)
        instanceSize = try c.decodeIfPresent(InstanceSize.self, forKey: .instanceSize)
        contentPlacement = try c.decodeIfPresent(LayerPlacement.self, forKey: .contentPlacement)
        layout = try c.decodeIfPresent(GroupLayout.self, forKey: .layout)
        columns = try c.decodeIfPresent(FrameColumns.self, forKey: .columns)
        isShared = try c.decodeIfPresent(Bool.self, forKey: .shared) ?? false
        captionLook = try c.decodeIfPresent(CaptionLook.self, forKey: .captions)
        captionsHome = try c.decodeIfPresent(CGRect.self, forKey: .captionsHome)
        captionsHeardOff = try c.decodeIfPresent(UUID.self, forKey: .heardOff)
        titleRecipe = try c.decodeIfPresent(TitleRecipe.self, forKey: .title)
    }
}

public enum LayerContent: Hashable, Codable, Sendable {
    case image(ImageRef)
    case text(TextContent)
    case annotation(AnnotationContent)
    /// A shape that is any outline you like: as many anchors as you want, each
    /// a corner or a smooth bend, so straight edges and curves live in one
    /// shape. Its own case rather than a sixth `AnnotationShape` because an
    /// annotation is a two-point mark and a path has no fixed number of points
    /// (`docs/design/vector-paths.md`).
    case path(PathContent)
    /// Strokes a Brush painted: data, not pixels, so the picture underneath is
    /// never written to and every stroke re-renders the same way
    /// (`Brush.swift`, `docs/design/brushes.md`).
    case paint(PaintContent)
    case zoomCallout(ZoomCalloutContent)
    /// A layer that draws what is composited BELOW it, through one adjustment
    /// (`Lens.swift`). Beside the zoom callout rather than in the Effects list
    /// on purpose: both take the picture underneath as their input, which is
    /// what makes them content rather than something added on top.
    case lens(LensContent)
    case measure(MeasureContent)
    case collage(CollageContent)
    case group(GroupContent)
    /// A layer that is nothing but sound (`SoundClip.swift`). It occupies a
    /// stretch of the document's time and draws not one pixel, which is what
    /// lets a mixer be lanes on the timeline rather than a separate app.
    ///
    /// Its own case rather than a picture with no picture in it, so that every
    /// switch in the app is asked by the compiler what it means by a layer
    /// with nothing to draw, instead of quietly drawing an empty rectangle.
    case sound(SoundRef)

    /// True when this content's rendered appearance scales uniformly with the
    /// frame. Photos and collages do — every pixel is frame-relative. Annotation
    /// strokes, text glyphs, zoom-callout chrome, and measure ticks are all sized
    /// in fixed points, so scaling a start-frame sprite stretches them; a resize
    /// of that content must re-render rather than scale a sprite.
    var scalesUniformlyOnResize: Bool {
        switch self {
        // Sound has no rendered appearance to scale.
        case .sound: false
        case .image, .collage: true
        // A group holds strokes, glyphs and ticks whose sizes are fixed in
        // points, so scaling a sprite of it stretches them.
        // A lens shows MORE of the picture as it grows, it does not stretch
        // what was already inside it, so a sprite of its start frame is never
        // the right picture.
        // A path's line is stated in points like every other stroke, so a
        // sprite of it stretches when the box grows.
        // A stroke's tip is stated in points too.
        case .annotation, .text, .zoomCallout, .lens, .measure, .group, .path, .paint: false
        }
    }

    /// The same content with a fresh identity everywhere inside it. Leaves have
    /// no identity of their own so they come back unchanged; a group's children
    /// are copied all the way down, so duplicating a group never leaves two
    /// layers in the document sharing one id.
    func reidentified(map: inout [UUID: UUID]) -> LayerContent {
        guard case .group(var group) = self else { return self }
        group.children = group.children.map { $0.reidentified(map: &map) }
        // A copy of a main is a component of its own, not a second layer
        // claiming to be the same one: editing either must never move the
        // other, and the shelf must be able to tell them apart.
        if group.componentID != nil {
            group.componentID = UUID()
            // ...and it is a component of ONE version again: the versions of
            // the component it was copied from are not its.
            group.versionID = nil
            group.versionName = nil
            group.variantAnswers = []
        }
        // `instanceOf` is deliberately kept: a copy of a copy is another copy
        // of the same component, which is what ⌘J on an instance has to mean,
        // and its answers come with it or a configured copy would silently
        // reset when duplicated.
        return .group(group)
    }
}

/// Non-destructive per-layer styling, applied at render time.
public struct LayerStyle: Hashable, Codable, Sendable {
    public var opacity: Double
    /// How round each corner of the mask cut out of this layer is. A picture, a
    /// frame or a group rounds by being masked rather than by curving an
    /// outline it draws, and this is that mask's four corners (`CornerRadii`).
    public var cornerRadii: CornerRadii
    /// The one number all four corners are, for everything that only ever
    /// wanted even corners. Reading it while they disagree gives the roundest;
    /// writing it makes all four the same.
    public var cornerRadius: CGFloat {
        get { cornerRadii.uniform ?? cornerRadii.largest }
        set { cornerRadii = CornerRadii(newValue) }
    }
    /// Everything somebody ADDED to this layer, in the order it paints: the
    /// Effects list, top of the list nearest the eye.
    ///
    /// Blur and shadow used to be two unrelated fields, one of them a plain
    /// number that was always there. They are entries in one list now, because
    /// Effects is a list you add to and a glow, a bevel or a filter has to be
    /// able to join it without anything else changing
    /// (`docs/design/shape-parts.md`, "Appearance and Effects").
    ///
    /// `blurRadius` and `shadows` below read and write this list, so every
    /// caller written before it — and the renderer above all — goes on working
    /// unchanged.
    public var effects: [LayerEffect]
    public var blendMode: BlendMode
    /// A colour made transparent wherever it appears in this layer, or nil for
    /// the layers nobody has keyed (`LayerCompositing.swift`).
    public var key: ChromaKey?
    /// What this layer borrows its shape from the layer directly under it, or
    /// nil for the layers nobody has masked (`LayerCompositing.swift`).
    public var matte: LayerMatte?

    /// The layer's softness, as a plain number: what the renderer asks for and
    /// what every slider written before Effects became a list sets.
    ///
    /// Zero when there is no blur in the list, and zero when the blur that IS
    /// in the list is switched off, because off has to look off. Setting it
    /// tunes the entry that is there and adds one when there is not, so
    /// `style.blurRadius = 8` still means what it always meant.
    ///
    /// Only a LAYER blur: a background blur softens what is behind the layer,
    /// never the layer, and reads as `backgroundBlurRadius` instead. So a
    /// transition blurring a clip through a cut tunes a layer blur of its own
    /// rather than turning somebody's frosted glass into a fuzzy card.
    public var blurRadius: CGFloat {
        get {
            guard let blur = effects.compactMap(\.blur).first(where: { $0.kind == .layer }) else { return 0 }
            return blur.isOn ? blur.radius : 0
        }
        set {
            if let index = effects.firstIndex(where: { $0.blur?.kind == .layer }) {
                effects[index].blur?.radius = newValue
                if newValue > 0 { effects[index].blur?.isOn = true }
            } else if newValue > 0 {
                effects.insert(.blur(BlurEffect(radius: newValue)),
                               at: insertionIndex(for: .blur))
            }
        }
    }

    /// How much what is BEHIND the layer is softened where the layer paints:
    /// frosted glass (`BlurKind.background`). Nought when there is none or it
    /// is switched off.
    public var backgroundBlurRadius: CGFloat {
        guard let blur = effects.compactMap(\.blur).first(where: { $0.kind == .background }),
              blur.isOn else { return 0 }
        return max(0, blur.radius)
    }

    /// How much bigger what is behind the glass is drawn, as a percent: 100
    /// where there is no background blur or it is off (`BlurEffect.zoom`).
    public var backgroundBlurZoom: Double {
        guard let blur = effects.compactMap(\.blur).first(where: { $0.kind == .background }),
              blur.isOn else { return 100 }
        return blur.zoom
    }

    /// Changes the first background blur, and does nothing where there is none.
    mutating func updateBackgroundBlur(_ mutate: (inout BlurEffect) -> Void) {
        guard let index = effects.firstIndex(where: { $0.blur?.kind == .background }) else { return }
        updateBlurEffect(at: index, mutate)
    }

    /// The layer's ring, as a plain number: the Border nearest the eye.
    ///
    /// There used to be a ring HERE, a stored width and colour of its own,
    /// drawn under every border in the Effects list. That was the second way to
    /// draw a line round a box, and the user reported it as exactly that on
    /// 2026-09-07: two controls, both drawing a line round the same shape, and
    /// no way to tell which one you were looking at. So the ring left
    /// Appearance and became an entry in the list like any other
    /// (`OutlineRetirement.swift`).
    ///
    /// These three stay as a VIEW over that entry, the way `blurRadius` and
    /// `shadows` are views over theirs: every caller written before the change
    /// — a component copying a style across, a magnifier scaling one up, a
    /// document opened from disk — goes on saying `style.borderWidth = 4` and
    /// goes on meaning it.
    ///
    /// Zero when there is no border in the list, and zero when the border that
    /// IS there is switched off, because off has to look off.
    public var borderWidth: CGFloat {
        get {
            guard let border = effects.compactMap(\.border).first else { return 0 }
            return border.isOn ? border.width : 0
        }
        set {
            if let index = borderEffectIndex {
                effects[index].border?.width = newValue
                if newValue > 0 { effects[index].border?.isOn = true }
            } else if newValue > 0 {
                effects.append(.border(BorderEffect(width: newValue,
                                                    position: .inside)))
            }
        }
    }

    /// What that ring is painted. Setting it on a layer with NO ring does
    /// nothing at all, rather than leaving a Border of no width sitting in the
    /// list: a row that draws nothing is a row in the way, and the way to a
    /// coloured edge is to give the layer one.
    public var borderColorHex: String {
        get { effects.compactMap(\.border).first?.colorHex ?? "#000000" }
        set {
            guard let index = borderEffectIndex else { return }
            effects[index].border?.colorHex = newValue
        }
    }

    /// Where that ring sits relative to the layer edge. Inside is where every
    /// ring drawn before there was a choice sat, and it is what an older
    /// document opens as (`BorderPosition.swift`).
    public var borderPosition: BorderPosition {
        get { effects.compactMap(\.border).first?.position ?? .inside }
        set {
            guard let index = borderEffectIndex else { return }
            effects[index].border?.position = newValue
        }
    }

    /// Where the ring nearest the eye sits in the list. This is a layer's EDGE:
    /// the one a shape arrives with, and the one everything that used to speak
    /// of "the border" means (`OutlineRetirement.swift`).
    public var borderEffectIndex: Int? { effects.firstIndex { $0.kind == .border } }

    /// Every shadow this layer throws, nearest the eye FIRST.
    ///
    /// It used to be one, and one is not enough: a card wants a tight dark
    /// contact shadow and a wide soft lift at the same time, and a field wants
    /// a shadow cast INTO it rather than behind it.
    ///
    /// A view over `effects`, keeping the shadows in the order the list holds
    /// them. Writing puts each shadow back where the list already had one and
    /// appends anything left over, so `shadows.append`, `remove(at:)` and
    /// `shadows[0] = …` all mean what they read as.
    public var shadows: [ShadowStyle] {
        get { effects.compactMap(\.shadow) }
        set {
            var rest = newValue[...]
            var rebuilt: [LayerEffect] = []
            rebuilt.reserveCapacity(max(effects.count, newValue.count))
            for effect in effects {
                guard effect.kind == .shadow else { rebuilt.append(effect); continue }
                guard let next = rest.first else { continue }
                rest = rest.dropFirst()
                rebuilt.append(.shadow(next))
            }
            rebuilt.append(contentsOf: rest.map { LayerEffect.shadow($0) })
            effects = rebuilt
        }
    }

    /// The first shadow, for everything written before a layer could have two.
    ///
    /// Reading gives the one nearest the eye. Writing nil clears the lot,
    /// because every caller that ever wrote nil meant "this layer has no
    /// shadow" rather than "drop the top one".
    public var shadow: ShadowStyle? {
        get { shadows.first }
        set {
            guard let newValue else { shadows = []; return }
            if shadows.isEmpty { shadows = [newValue] } else { shadows[0] = newValue }
        }
    }

    public init(opacity: Double = 1, blurRadius: CGFloat = 0, cornerRadius: CornerRadii = .none,
                borderWidth: CGFloat = 0, borderColorHex: String = "#000000", shadow: ShadowStyle? = nil,
                blendMode: BlendMode = .normal) {
        self.init(opacity: opacity, blurRadius: blurRadius, cornerRadius: cornerRadius,
                  borderWidth: borderWidth, borderColorHex: borderColorHex,
                  shadows: shadow.map { [$0] } ?? [], blendMode: blendMode)
    }

    public init(opacity: Double = 1, blurRadius: CGFloat = 0, cornerRadius: CornerRadii = .none,
                borderWidth: CGFloat = 0, borderColorHex: String = "#000000",
                shadows: [ShadowStyle], blendMode: BlendMode = .normal) {
        self.opacity = opacity
        self.cornerRadii = cornerRadius
        self.effects = LayerStyle.effects(blurRadius: blurRadius, shadows: shadows)
        self.blendMode = blendMode
        appendRing(width: borderWidth, colorHex: borderColorHex)
    }

    public init(opacity: Double = 1, cornerRadius: CornerRadii = .none,
                borderWidth: CGFloat = 0, borderColorHex: String = "#000000",
                effects: [LayerEffect], blendMode: BlendMode = .normal) {
        self.opacity = opacity
        self.cornerRadii = cornerRadius
        self.effects = effects
        self.blendMode = blendMode
        appendRing(width: borderWidth, colorHex: borderColorHex)
    }

    /// A ring asked for the way a ring used to be asked for: one more Border at
    /// the FOOT of the list, which is where the layer's own ring painted —
    /// under every border somebody added (`OutlineRetirement.swift`).
    ///
    /// Nothing at all when there is no width, so a colour handed to a layer
    /// that has no ring cannot leave a Border row of nought behind it.
    mutating func appendRing(width: CGFloat, colorHex: String,
                             position: BorderPosition = .inside) {
        guard width > 0 else { return }
        effects.append(.border(BorderEffect(width: width, colorHex: colorHex,
                                            position: position)))
    }

    /// The Effects list a layer written before the list existed opens with.
    ///
    /// Blur first, then the shadows in the order they were already in: the
    /// blur is laid over the layer and the shadows are thrown behind it, which
    /// is exactly what the renderer has always done, so a document opened
    /// today paints what it painted yesterday and the shadows keep the numbers
    /// they have always been addressed by.
    static func effects(blurRadius: CGFloat, shadows: [ShadowStyle]) -> [LayerEffect] {
        var built: [LayerEffect] = []
        if blurRadius > 0 { built.append(.blur(BlurEffect(radius: blurRadius))) }
        built.append(contentsOf: shadows.map { LayerEffect.shadow($0) })
        return built
    }

    private enum CodingKeys: String, CodingKey {
        case opacity, blurRadius, cornerRadius, borderWidth, borderColorHex
        case borderPosition, ringIsAnEffect
        case shadow, shadows, effects, blendMode, key, matte
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 1
        // Either shape: the single number every older document holds, or four
        // corners that disagree (`CornerRadii`).
        cornerRadii = try c.decodeIfPresent(CornerRadii.self, forKey: .cornerRadius) ?? .none
        // Read as a plain word and matched, so a mode a later build adds
        // opens as Normal here instead of throwing and taking the whole
        // document with it (`BlendMode.named`).
        blendMode = BlendMode.named(try c.decodeIfPresent(String.self, forKey: .blendMode))
        key = try c.decodeIfPresent(ChromaKey.self, forKey: .key)
        // Read as a plain word and matched, for the same reason the blend mode
        // above is: a matte kind a later build adds opens as no matte here
        // rather than throwing and taking the document with it.
        matte = LayerMatte.named(try c.decodeIfPresent(String.self, forKey: .matte))
        if let list = try c.decodeIfPresent([LayerEffect].self, forKey: .effects) {
            effects = list
        } else {
            // Every document written before Effects was a list carries a plain
            // blur number and either `shadows` or the single `shadow` that
            // came before it. It opens as the list those add up to and paints
            // exactly as it always did.
            let blur = try c.decodeIfPresent(CGFloat.self, forKey: .blurRadius) ?? 0
            let shadows: [ShadowStyle]
            if let list = try c.decodeIfPresent([ShadowStyle].self, forKey: .shadows) {
                shadows = list
            } else if let one = try c.decodeIfPresent(ShadowStyle.self, forKey: .shadow) {
                shadows = [one]
            } else {
                shadows = []
            }
            effects = LayerStyle.effects(blurRadius: blur, shadows: shadows)
        }
        // The layer's own ring, from back when it had one of its own. It comes
        // in at the FOOT of the list because that is where it painted: under
        // every border somebody added, which the renderer laid over it
        // (`OutlineRetirement.swift`).
        //
        // `ringIsAnEffect` is how a file written since the retirement says so.
        // Without it a document saved by a build that had both — an added
        // border in the list AND a ring of its own — would open with the ring
        // dropped, and every one of them would look thinner than it was saved.
        // With it, `borderWidth` below is a mirror for older builds and is read
        // by nobody here.
        let alreadyRetired = try c.decodeIfPresent(Bool.self, forKey: .ringIsAnEffect) ?? false
        if !alreadyRetired {
            appendRing(width: try c.decodeIfPresent(CGFloat.self, forKey: .borderWidth) ?? 0,
                       colorHex: try c.decodeIfPresent(String.self, forKey: .borderColorHex)
                           ?? "#000000",
                       // A ring had nowhere but inside to be until 2026-09-07.
                       position: try c.decodeIfPresent(BorderPosition.self,
                                                       forKey: .borderPosition) ?? .inside)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(opacity, forKey: .opacity)
        try c.encode(blurRadius, forKey: .blurRadius)
        try c.encode(cornerRadii, forKey: .cornerRadius)
        // The ring nearest the eye, written where a ring has always been
        // written, so a file saved today still draws an edge in a build from
        // before the retirement. Nothing here reads it back: `ringIsAnEffect`
        // says it is a mirror.
        try c.encode(borderWidth, forKey: .borderWidth)
        try c.encode(borderColorHex, forKey: .borderColorHex)
        // Written only when it is not where rings have always been, so a
        // document that has never moved one is byte for byte what it was.
        if borderPosition != .inside { try c.encode(borderPosition, forKey: .borderPosition) }
        try c.encode(true, forKey: .ringIsAnEffect)
        try c.encode(blendMode, forKey: .blendMode)
        // Written only when there is one, so a document nobody has keyed or
        // masked is byte for byte what it always was.
        try c.encodeIfPresent(key, forKey: .key)
        try c.encodeIfPresent(matte, forKey: .matte)
        // The first shadow and the blur are written where they have always been
        // written, so a file saved today still opens in a build from yesterday
        // with its shadow and its blur on. The list goes in beside them, which
        // older builds ignore, so what they lose is the extra entries and never
        // the layer.
        let shadows = self.shadows
        try c.encodeIfPresent(shadows.first, forKey: .shadow)
        if shadows.count > 1 { try c.encode(shadows, forKey: .shadows) }
        if !effects.isEmpty { try c.encode(effects, forKey: .effects) }
    }
}

extension LayerStyle {
    /// The shadow at a place in the list, or nil when the list is shorter than
    /// that. Every panel row that speaks for one entry reads through here, so a
    /// row left over from a longer selection cannot crash on a shorter layer.
    public func shadow(at index: Int) -> ShadowStyle? {
        shadows.indices.contains(index) ? shadows[index] : nil
    }

    /// Changes one entry in place, and does nothing at all when there is no
    /// such entry.
    public mutating func updateShadow(at index: Int, _ mutate: (inout ShadowStyle) -> Void) {
        guard shadows.indices.contains(index) else { return }
        mutate(&shadows[index])
    }

    /// The shadows that actually paint: switched on, and not invisible.
    public var paintedShadows: [ShadowStyle] { shadows.filter(\.paints) }
}

extension LayerStyle {
    /// How far this style's effects can reach past the layer frame, in document
    /// points. Drag-preview sprites pad their canvas by this much so shadows
    /// and blur aren't clipped. 3σ covers a gaussian's visible tail.
    public var previewPadding: CGFloat { previewPadding(aroundOpenLine: false) }

    /// The same reach on a layer that may be an OPEN LINE, where a ring is
    /// centred on the line whatever its Position says, so even an Inside one
    /// leaves half its width outside (`BorderEffect.ringOutset(aroundOpenLine:)`).
    public func previewPadding(aroundOpenLine: Bool) -> CGFloat {
        var padding = blurRadius * 3
        // The furthest-reaching halo decides, not the sum of them: two shadows
        // and a glow round the same box overlap rather than stacking end to
        // end. An inner shadow and an inner glow never leave the layer, so
        // they ask for nothing.
        var reach = shadows.filter { $0.paints && $0.kind == .drop }.map {
            $0.radius * 3 + max(abs($0.offset.width), abs($0.offset.height)) + max($0.spread, 0)
        }
        reach.append(contentsOf: paintedGlows.map(\.outset))
        padding += reach.max() ?? 0
        // A ring that sits on or past the edge draws outside the box, so the
        // room it needs is part of how far this style reaches. Rings round the
        // same box overlap, so the furthest of them decides; they do not stack
        // end to end.
        padding += borderEffectOutset(aroundOpenLine: aroundOpenLine)
        return padding.rounded(.up)
    }

    /// True when this style carries no decoration whose pixel size is fixed in
    /// document points (border stroke, corner radius, blur, drop shadow). Such
    /// decoration can't be represented by uniformly scaling a start-frame sprite
    /// during a resize — the stroke would stretch, the blur/shadow would bloat —
    /// so a resize of a layer with any of it must re-render the frame instead.
    var hasNoFixedSizeDecoration: Bool {
        !cornerRadii.isRound && blurRadius == 0 && backgroundBlurRadius == 0
            && paintedShadows.isEmpty && paintedBorders.isEmpty && paintedGlows.isEmpty
    }

    /// True when this style draws nothing of its own: no fade, no blur, no
    /// rounded corners, no border, no shadow, plain blending. A group styled
    /// like this is a container rather than an object, so its children can draw
    /// straight onto the canvas and grouping changes no pixels.
    public var isPlain: Bool {
        opacity >= 1 && blurRadius <= 0 && backgroundBlurRadius <= 0 && !cornerRadii.isRound
            && paintedShadows.isEmpty && paintedBorders.isEmpty && paintedGlows.isEmpty
            && blendMode == .normal
            // A key and a matte are both cuts taken out of the whole layer, so
            // a group wearing either has to become one picture before the cut
            // can be made. Passing its children straight through would key or
            // mask each of them on its own instead.
            && key == nil && matte == nil
    }
}

/// Which way a shadow is thrown: behind the layer, or into it.
///
/// The same effect in two places rather than two effects. That is the whole
/// reason the Appearance list does not need six more rows: an inner shadow is a
/// shadow with its Kind set, so it carries the same colour, the same blur, the
/// same distance and the same direction, and there is nothing new to learn
/// (`docs/design/shape-parts.md`, "How the list grows").
public enum ShadowKind: String, Hashable, Codable, Sendable, CaseIterable {
    /// Cast behind the layer, on the canvas. What every shadow was until now.
    case drop
    /// Cast into the layer, clipped to its own silhouette: what makes a field
    /// look pressed in rather than raised.
    case inner

    /// What the Kind popup calls it.
    public var title: String {
        switch self {
        case .drop: return "Drop"
        case .inner: return "Inner"
        }
    }

    /// The full name, for the menu that ADDS one, where a person is scanning
    /// for the words they came looking for rather than opening popups.
    public var addTitle: String {
        switch self {
        case .drop: return "Shadow"
        case .inner: return "Inner Shadow"
        }
    }
}

public struct ShadowStyle: Hashable, Codable, Sendable {
    /// Softness — gaussian blur sigma of the shadow.
    public var radius: CGFloat
    /// Offset of the shadow from the object (model y-down).
    public var offset: CGSize
    /// Spread — how much bigger (>0, dilate) or smaller (<0, erode) the shadow
    /// SHAPE is than the object, before blurring. Distinct from blur (softness)
    /// and offset (distance).
    public var spread: CGFloat
    public var colorHex: String
    public var opacity: Double
    /// Behind the layer, or into it.
    public var kind: ShadowKind
    /// Whether this entry paints at all.
    ///
    /// A list you can add to needs off and remove to mean different things.
    /// Off keeps everything about the shadow and stops it drawing, which is the
    /// move people make constantly — look at it with and without. Remove takes
    /// the entry out of the list.
    public var isOn: Bool

    public init(radius: CGFloat = 12, offset: CGSize = CGSize(width: 0, height: 4), spread: CGFloat = 0,
                colorHex: String = "#000000", opacity: Double = 0.4,
                kind: ShadowKind = .drop, isOn: Bool = true) {
        self.radius = radius
        self.offset = offset
        self.spread = spread
        self.colorHex = colorHex
        self.opacity = opacity
        self.kind = kind
        self.isOn = isOn
    }

    /// Whether this entry puts anything on the canvas.
    public var paints: Bool { isOn && opacity > 0 }

    private enum CodingKeys: String, CodingKey {
        case radius, offset, spread, colorHex, opacity, kind, isOn
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        radius = try c.decode(CGFloat.self, forKey: .radius)
        offset = try c.decode(CGSize.self, forKey: .offset)
        colorHex = try c.decode(String.self, forKey: .colorHex)
        opacity = try c.decode(Double.self, forKey: .opacity)
        // `spread` postdates ShadowStyle; old payloads omit it.
        spread = try c.decodeIfPresent(CGFloat.self, forKey: .spread) ?? 0
        // So do `kind` and `isOn`: every shadow written before the Appearance
        // list grew is a drop shadow that is switched on.
        kind = try c.decodeIfPresent(ShadowKind.self, forKey: .kind) ?? .drop
        isOn = try c.decodeIfPresent(Bool.self, forKey: .isOn) ?? true
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(radius, forKey: .radius)
        try c.encode(offset, forKey: .offset)
        try c.encode(spread, forKey: .spread)
        try c.encode(colorHex, forKey: .colorHex)
        try c.encode(opacity, forKey: .opacity)
        // Written only when it is not the answer an older build would assume,
        // so an ordinary drop shadow still saves exactly the bytes it did.
        if kind != .drop { try c.encode(kind, forKey: .kind) }
        if !isOn { try c.encode(isOn, forKey: .isOn) }
    }
}

public struct Layer: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public var name: String
    public var content: LayerContent
    /// Position and size in the coordinate space of whatever contains this
    /// layer: the canvas for a top-level layer, the enclosing group's origin
    /// for a child. For a GROUP the origin is the anchor its children are
    /// measured from and the size is unused — a group's box follows its
    /// contents and is read from `localBounds`, never stored, so drawing a
    /// child that sticks out never silently rewrites its siblings' numbers.
    public var frame: CGRect
    /// Optional crop applied to the layer's own content, in layer-local coordinates.
    public var crop: CGRect?
    /// Geometric transform (rotation/skew/flip) applied at render time, around the frame's center.
    public var transform: LayerTransform
    /// How this layer is turned about X and Y and moved in depth, seen through
    /// the document's camera (`Space3D.swift`). Nil is flat, which is every
    /// layer in every document written before this existed, so those read and
    /// write byte for byte the same.
    public var turn3D: LayerTurn3D?
    /// How the picture itself is skewed or distorted, in its own plane before
    /// any turn (`LayerReshape.swift`). Nil is the box as it is, which is every
    /// layer written before Skew & distort, so those read and write the same.
    public var reshape: LayerReshape?
    public var style: LayerStyle
    public var isVisible: Bool
    public var isLocked: Bool
    /// Which of this layer's colors come from a named style rather than being
    /// its own (`docs/design/ui-building.md`, step D8). Nil until somebody
    /// saves a color as a style and points this layer at it, so a layer that
    /// has never met one writes exactly what it always wrote.
    public var colorStyleBindings: [ColorStyleBinding]?
    /// The named text treatment this layer's words are set in, when they came
    /// from one rather than being typed here (`TextStyleLibrary.swift`). Nil
    /// until somebody saves a text style and dresses this layer in it, so a
    /// layer that has never met one writes exactly what it always wrote.
    public var textStyleID: UUID?
    /// Which entries in this layer's Effects list came from a named effect
    /// rather than being tuned here (`EffectStyles.swift`). Nil until somebody
    /// saves an effect and puts it on this layer, so a layer that has never met
    /// one writes exactly what it always wrote.
    public var effectStyleBindings: [EffectStyleBinding]?
    /// What this layer does when the group holding it is resized, overriding
    /// that group's default one axis at a time (`docs/design/ui-building.md`,
    /// "Resizing places the pieces"). Nil, or a nil axis, means follow the
    /// container, so a layer that has never been given one behaves exactly as
    /// it always did.
    public var placement: LayerPlacement?
    /// Set where this piece has been told to take the room the stack holding
    /// it has left over along the way that stack runs, instead of keeping the
    /// size it was drawn at (`docs/design/ui-building.md`, "A piece can take
    /// the room a row has left over"). Nil is every piece that has never been
    /// told to, which is every piece in every document written before this.
    public var flowFill: FlowFill?
    /// Set where this piece has been taken out of the line its group arranges
    /// and placed by hand, in front of the rest: a notification dot on the
    /// corner of a card, a New ribbon over the top of one
    /// (`FloatingPiece.swift`). Nil is every piece that is still one of the
    /// pieces being arranged, which is every piece in every document written
    /// before this.
    public var floating: FloatingPiece?

    /// Set where this label's width is not a width somebody chose but the room
    /// the container had left for it: the words outgrew a box with a width of
    /// its own, so the flow wrapped them at that width and wrote it down here
    /// (`docs/design/ui-building.md`, "A label grows to fit what it says").
    ///
    /// The flow undoes this at the top of every pass and works the width out
    /// again, which is the whole reason it is recorded. Without it a label
    /// narrowed once is indistinguishable from a paragraph somebody dragged
    /// narrower on purpose, so raising the ceiling would leave the words stuck
    /// on two lines for ever. Nil is every text box whose width is its own
    /// answer, which is every one written before this.
    public var wrappedByItsContainer: Bool?

    /// The height somebody GAVE this text box, in stored points, when that is
    /// more than its words need. Nil is a box that hugs its words, which is
    /// every text box until it is dragged or typed taller and every one written
    /// before this existed.
    ///
    /// A text box works its own height out from the words in it, which is why
    /// Middle and Bottom had nothing to move them in: there was never any room
    /// to share out unless a container stretched the box. This is that room
    /// made by hand, and it has to be written down rather than read off the
    /// frame, because the frame's height is re-derived every time the words
    /// re-wrap (`docs/design/ui-building.md`, "Where the words sit in their
    /// box").
    public var heightChosenByHand: CGFloat?

    /// The moment on its own clock this layer is being DRAWN at, for a look
    /// that runs on time by itself: a mesh fill drifting, grain moving every
    /// frame. Stamped on the copy the renderer is handed
    /// (`moved(toMotionTimeMS:)`), never on the layer in the document, and
    /// only where something about it moves, so nothing else pays for it.
    public var drawnAtMS: Int?

    /// Whether its opacity keys are taking it away at the moment being drawn,
    /// so a lit room can cross-dissolve it with what comes in (`LitFade`).
    /// Like `drawnAtMS`, stamped only on the copy the renderer is handed, and
    /// nil everywhere else: a document saved before it opens as it was.
    public var fadesAway: Bool?

    /// Where this layer was while the shutter was open, relative to where it
    /// is drawn, for a layer under a motion blur that moved far enough
    /// (`MotionSmear.swift`). Like `drawnAtMS`, stamped only on the copy the
    /// renderer is handed, never on the layer in the document.
    public var motionSmear: MotionSmear?

    /// What this layer has been told to CHANGE over time: one entry per
    /// property that moves, read the same way the Effects list above it is
    /// read (`LayerMotion.swift`). Nil is a layer that does not move, which is
    /// every layer in every document written before this existed.
    ///
    /// Nothing here is ever baked into pixels. A motion is sampled at the
    /// moment the canvas is drawn, exactly like the blur and the shadow, so
    /// the layer stored here is always the one you can still drag.
    public var motions: [LayerMotion]?

    /// Moments on the layer's own clock where Add Key put a key with nothing
    /// keyed in it yet: a hollow diamond on the clip's key line, which the
    /// first value changed there turns into a real key (`KeyMoments.swift`).
    /// Nil on every layer nobody has done that to.
    public var hollowKeyMoments: [Int]?

    /// The stretch of the document's timeline this layer occupies: a point
    /// where it starts and a point where it ends (`DocumentTime.swift`). Nil
    /// is a layer that is simply there the whole time, which is every layer in
    /// every document written before this existed.
    ///
    /// Nothing here is ever pixels. A clip is this plus a reference to what it
    /// plays, so cutting a recording into pieces copies no frames and throwing
    /// a piece away throws none away.
    public var time: LayerTime?

    /// For a PART of something placed in time: when it is on screen, on the
    /// clock of the thing it is inside (`LayerPartTime.swift`). Nil is a part on
    /// screen whenever its parent is, which is every layer in every document
    /// written before this existed.
    public var partTime: LayerPartTime?

    /// The pieces this layer's stretch is cut into, when somebody has cut it
    /// (`ClipPieces.swift`). Nil is the ordinary case and always means the
    /// same thing: one piece, playing at the speed it was recorded, which is
    /// exactly what `time` already says. So a clip nobody has cut writes
    /// nothing extra, and every document written before this existed reads
    /// back identical.
    ///
    /// Read it through `clipPieces` and write it through `setClipPieces`,
    /// which keeps `time` in step. The pieces are the truth about what plays;
    /// `time` is where the row sits and how long it runs for.
    public internal(set) var cuts: ClipPieces?

    /// How this clip arrives from the clip that ends where it starts on its
    /// track (`EditPointTransitions.swift`): the transition on the cut between
    /// two clips. Nil is a hard cut, which is every clip in every document
    /// written before this existed.
    ///
    /// Carried by the arriving clip for the reason a join's transition is
    /// carried by the arriving piece: a cut has no object of its own. It is
    /// only drawn while the two clips actually meet.
    public internal(set) var arrivalTransition: ClipTransition?

    /// The clips this layer holds, for clips merged into one
    /// (`MergedClip.swift`). Nil is every other layer, which is every layer
    /// in every document written before this existed.
    ///
    /// Not the layers list's children on purpose: they are on a clock of
    /// their own, and nothing that walks the document may meet them and move
    /// them on the document's.
    public internal(set) var merged: MergedClip?

    /// The recording this layer plays, for a layer that plays one
    /// (`MovieClip.swift`). Nil is every layer in every document written
    /// before this existed, and every layer in every screenshot ever.
    ///
    /// Never pixels and never a path: which file, how big, how long. The frame
    /// under the playhead is a picture reference derived from this, fetched by
    /// the app and drawn by the ordinary picture path, which is what makes a
    /// clip stylable, maskable and effectable like anything else.
    public var movie: MovieRef?

    /// The 3D model this layer draws, for a model layer (`ModelLayer.swift`).
    /// Its content is then the picture of the model at rest. Nil is every
    /// other layer, which is every layer in every document written before
    /// models existed.
    public var model: ModelContent?

    /// How deep, bevelled and finished this layer is pushed back into a
    /// solid (`LayerExtrusion.swift`): words or a shape drawn as a block by
    /// the model renderer. Nil is flat, which is every layer written before
    /// extrusions existed.
    public var extrusion: Extrusion?

    /// The device this picture or clip is shown inside (`DeviceFrame.swift`):
    /// a MacBook, a display, an iPhone or an iPad drawn by the model renderer
    /// with this layer's picture on its screen. Nil is a plain picture, which
    /// is every layer written before devices existed.
    public var device: DeviceFrame?

    /// Clicks added to this clip by hand (`PointerTrack.swift`), in its
    /// recording's own time and pixels, for a recording made before clicks
    /// were kept or one the pointer missed. The clicks the recorder took down
    /// itself live beside the file, never here. Nil is every layer in every
    /// document written before this existed.
    public var addedClicks: [PointerClick]?

    /// The zoom regions on this clip (`ClipZoom.swift`), on its recording's
    /// own clock. Nil is every layer in every document written before this
    /// existed.
    public var zooms: [ClipZoom]?

    /// The effect drawn at each click of this clip's recording, and what a
    /// person changed about its clicks (`ClickEffect.swift`). Nil is every
    /// layer in every document written before this existed.
    public var clickEffect: ClickEffect?

    /// The shortcuts pressed while this clip was recorded, shown as keycaps
    /// over it (`Keycaps.swift`). Nil is every layer in every document
    /// written before this existed.
    public var keycaps: KeycapEffect?

    /// The spot of a recording this layer's tip is pinned to, so it keeps
    /// pointing at it through zooms, camera moves and a lift: a callout
    /// (`FootagePin.swift`). Nil is every other layer.
    public var footagePin: FootagePin?

    /// What makes this layer a pointer for product shots: its look, its size
    /// and its clicks, from which its keys are worked out (`PointerRig.swift`).
    /// Nil is every other layer.
    public var pointer: PointerRig?

    /// The named moves this piece was given (`PieceMove.swift`): deal, drawer,
    /// hinge and the rest, each written onto its ordinary keys. Kept so the
    /// inspector can say which move is under the playhead and take it off
    /// again. Nil is every layer never given one.
    public var pieceMoves: [PieceMove]?

    /// The part of the picture a zoom shows at the moment being drawn, as
    /// fractions of it from the top-left. Set only on a drawn document
    /// (`PhotonzDocument.drawn(atTimeMS:)`), never on one somebody edits: it
    /// is the answer to "where is the zoom now", worked out once so every
    /// renderer reads the same one.
    public var zoomWindow: CGRect?

    /// The words the machine heard in this caption and when it heard each one
    /// (`Captions.swift`). Nil for every layer that is not a caption, which is
    /// every layer in every document written before captions existed.
    ///
    /// Read and written through `captionWords`, which refuses to store an
    /// empty list: a caption with no words in it is not a caption.
    internal var captionWordsStorage: [TranscribedWord]?

    /// Set on a clip whose sound has been taken off its picture and laid on a
    /// layer of its own (`SoundClip.swift`). Nil, and so false, for every
    /// layer in every document written before this existed.
    ///
    /// A flag rather than clearing something, because a clip's sound is its
    /// recording's sound and the recording is still the same file: what changed
    /// is that this layer no longer speaks for it.
    public var soundDetached: Bool?

    /// How loud this layer plays, and how that changes as it runs
    /// (`AudioMix.swift`). Nil is the ordinary case and always means the same
    /// thing: at the level it was recorded at, the whole way through.
    public var soundLevel: AudioLevel?

    /// A piece of music's parts, each its own file adding back up to the
    /// sound this layer plays (`SoundStems.swift`). When set, the stems play
    /// in its place. Nil for every layer in every document written before
    /// stems existed, and for every sound that is not music.
    public var soundStems: [SoundStem]?

    /// How this layer's PICTURE rises out of black at the start of its bar and
    /// sinks back into it at the end (`PictureFade.swift`). Nil is the
    /// ordinary case: it cuts on and cuts off, which is every layer in every
    /// document written before this existed.
    public internal(set) var pictureFade: PictureFade?

    /// Whether this layer stays at full strength through a transition on a
    /// cut it ends or starts on, rather than going down or coming up with it
    /// (`TransitionCarry.swift`). Nil, and so false, for every layer in every
    /// document written before this existed: they leave with the transition.
    public var keepsThroughTransitions: Bool?

    /// Whether this layer's words are meant to be read, said outright
    /// (`WordsInFocus.swift`): false lets the lens, its smear and its glow
    /// soften a line kept only for texture; true holds a picture's words
    /// (a screenshot on a pane) as sharp as a line of type. Nil is the
    /// layer's own kind: words are read, anything else is not. Every layer
    /// written before this existed is nil.
    public var meantToBeRead: Bool?

    /// Set on a recording framed by a look (`RecordingFraming.swift`): which
    /// one. Its card is its own frame, corners and shadows; this only says
    /// which look made them, for the panel and read_document. Nil is every
    /// other layer, which is every layer written before this existed.
    public var framing: FramingLook?

    /// What a person tuned on a framed recording over its look's own: the
    /// inset, and whether a zoom grows the card to fill the frame
    /// (`RecordingFraming.swift`). Nil is the look's own, and every layer
    /// written before this existed.
    public var framingChoices: FramingChoices?

    /// Set on the edit's backdrop, the rectangle under every picture track
    /// a framing look paints (`RecordingFraming.swift`). Nil is every other
    /// layer.
    public var backdrop: EditBackdrop?

    /// The timeline track this clip sits on (`DocumentTracks.swift`). Nil is a
    /// clip on a track of its own, worked out when the timeline is read, which
    /// is every layer in every document written before tracks existed.
    public var trackID: UUID?

    /// The audio track this clip's own sound is drawn on, once the tracks have
    /// been written down (`DocumentTracks.swift`), so the sound stays on its
    /// track when the tracks are carried up and down. Nil is a sound placed on
    /// the first audio track it fits, which is every clip in every document
    /// written before this existed.
    public var soundTrackID: UUID?

    /// Set on the bar of sound a title plays as it builds
    /// (`TitleSounds.swift`): which title it belongs to and the score it
    /// plays. Nil is every other layer, which is every layer in every
    /// document written before this existed.
    public var titleSound: TitleSoundLink?

    /// Set on a sound effect cut from the video's own music
    /// (`MusicSoundEffects.swift`): its kind and where in the song it came
    /// from, so the next one is cut from somewhere else. Nil is every other
    /// layer, which is every layer in every document written before this
    /// existed.
    public var musicEffect: MusicEffectLink?

    /// Set on the sound a transition carries (`TransitionSoundBars.swift`):
    /// which cut it belongs to and what was cut from the music for it. Nil is
    /// every other layer, which is every layer in every document written
    /// before this existed.
    public var transitionSound: TransitionSoundLink?

    /// Set on a picture that Separate into Layers lifted off a screenshot as a
    /// RUN OF TEXT: the label on a button, a row's caption, a heading. It is
    /// still a picture, because reading the words is a separate step, and this
    /// is how the app can offer that step on the one gesture that already means
    /// "I want to change these words" without offering it on every photo in the
    /// document. Nil is everything else, which is every picture in every
    /// document written before this existed.
    ///
    /// It stays set once the words have been read, so undoing the reading
    /// leaves a run that can be read again.
    public var isARunOfText: Bool?

    /// The picture whose WORDS name this layer: set on a box Separate into
    /// Layers lifted off a screenshot, pointing at the run of text sitting
    /// inside it or beside it on the same row (`SeparatedBoxNames`). Nil is
    /// everything else, which is every layer in every document written before
    /// this existed.
    ///
    /// A box has no words of its own — that is what makes it a box — so the
    /// only honest name for it is the one a person would use out loud: the
    /// switch beside Launch at login. It points at the PICTURE rather than
    /// holding a name, for the same reason a run of text does not hold one:
    /// the words are read off the pixels in the background, they are a guess
    /// about a picture, and nothing about the document should change when one
    /// arrives.
    public var labelledBy: ImageRef?

    /// The window this picture was captured from, as macOS described it at
    /// capture time: element frames and labels in the picture's own pixels
    /// (`ScreenStructure`). Set on a clicked window's capture; Rebuild as
    /// Pieces reads it beside the pixels. Nil is every other picture, and
    /// every layer written before this existed.
    public var screenStructure: ScreenStructure?

    /// Whether a double click on this layer means "read these words": a run of
    /// text the separation lifted off a screenshot that nobody has read yet.
    ///
    /// Deliberately narrow. Reading replaces the picture with the words it
    /// found, so a double click that did this to an ordinary photo would turn
    /// a picture into whatever word happened to be on a sign in it. The same
    /// conditions Turn into Text is offered under otherwise: a picture drawn
    /// the way its box says it is, since the words are found in the bitmap's
    /// own pixels and a cropped or turned one has no honest way back.
    public var holdsWordsToRead: Bool {
        isARunOfText == true && imageRef != nil && text == nil
            && crop == nil && transform.isIdentity && !isLocked
    }

    public init(id: UUID = UUID(), name: String, content: LayerContent, frame: CGRect,
                crop: CGRect? = nil, transform: LayerTransform = .identity,
                style: LayerStyle = LayerStyle(), isVisible: Bool = true, isLocked: Bool = false,
                colorStyleBindings: [ColorStyleBinding]? = nil,
                placement: LayerPlacement? = nil,
                flowFill: FlowFill? = nil) {
        self.id = id
        self.name = name
        self.content = content
        self.frame = frame
        self.crop = crop
        self.transform = transform
        self.style = style
        self.isVisible = isVisible
        self.isLocked = isLocked
        self.colorStyleBindings = colorStyleBindings
        self.placement = placement
        self.flowFill = flowFill
        // A box or an oval asked for with a stroke of its own gets that stroke
        // as a Border in its Effects list instead. There is one kind of edge in
        // the app now, and this is what keeps everything that builds a layer in
        // code — a starter component, the shape tool, a test — building the
        // same one the panel can edit (`OutlineRetirement.swift`).
        moveItsOutlineIntoEffects()
    }

    /// A copy with a fresh identity, for duplicate/paste. The frame offset
    /// keeps the copy from landing invisibly on top of the original.
    public func duplicated(offsetBy offset: CGPoint = .zero) -> Layer {
        var map: [UUID: UUID] = [:]
        var copy = Layer(name: name + " copy", content: content.reidentified(map: &map),
                         frame: frame.offsetBy(dx: offset.x, dy: offset.y),
                         crop: crop, transform: transform, style: style,
                         isVisible: isVisible, isLocked: false,
                         colorStyleBindings: colorStyleBindings, placement: placement,
                         flowFill: flowFill)
        copy.floating = floating
        copy.wrappedByItsContainer = wrappedByItsContainer
        copy.heightChosenByHand = heightChosenByHand
        copy.textStyleID = textStyleID
        copy.effectStyleBindings = effectStyleBindings
        // A copy of a layer does what the original does: copying the look and
        // dropping the movement would be half a duplicate.
        copy.motions = motions
        // ...and is turned in space the way the original is.
        copy.turn3D = turn3D
        copy.reshape = reshape
        // ...and it occupies the same stretch of time, for the same reason.
        copy.time = time
        copy.partTime = partTime
        // A copy of a clip somebody has cut is still cut: the pieces come
        // along with the stretch they are pieces of.
        copy.cuts = cuts
        copy.movie = movie
        copy.model = model
        copy.extrusion = extrusion
        copy.device = device
        copy.addedClicks = addedClicks
        copy.zooms = zooms
        copy.clickEffect = clickEffect
        copy.keycaps = keycaps
        copy.footagePin = footagePin
        copy.pointer = pointer
        copy.pieceMoves = pieceMoves
        // A copy of clips merged into one holds copies of them, so no clip
        // is in two places under one id.
        copy.merged = merged?.reidentified()
        // A copy of a clip whose sound was taken off is still a clip with no
        // sound on it, and a copy of a sound plays at the level the original
        // was set to.
        copy.soundDetached = soundDetached
        copy.soundLevel = soundLevel
        copy.soundStems = soundStems
        copy.pictureFade = pictureFade
        copy.keepsThroughTransitions = keepsThroughTransitions
        copy.meantToBeRead = meantToBeRead
        copy.framing = framing
        copy.framingChoices = framingChoices
        // ...and sits on the same track.
        copy.trackID = trackID
        copy.soundTrackID = soundTrackID
        // A copy of a title's sounds still belongs to that title, which has
        // its own already, so the copy goes on the next step
        // (`keepTitleSoundsInStep`); a copy of the title gets its own.
        copy.titleSound = titleSound
        copy.musicEffect = musicEffect
        // A copy of a transition's sound still names that cut, which has its
        // own, so the copy goes on the next step (`keepTransitionSoundsInStep`).
        copy.transitionSound = transitionSound
        // A copy of a run of text is still a run of text, so double clicking it
        // still offers to read the words.
        copy.isARunOfText = isARunOfText
        // And a copy of a named box is still named after the same words.
        copy.labelledBy = labelledBy
        copy.screenStructure = screenStructure
        // A copy of a caption says the same words at the same moments, so a
        // copied Captions layer is a second transcript, not a pile of titles.
        copy.captionWordsStorage = captionWordsStorage
        copy.repointComponentProperties(map)
        return copy
    }

    /// A copy of this layer and everything inside it with fresh ids, keeping
    /// the names, geometry and styling exactly as they are. This is what makes
    /// the same subtree able to sit in two places: the insides are identical
    /// and, because children are stored against their parent, not one number
    /// inside them has to change.
    public func reidentified() -> Layer {
        var map: [UUID: UUID] = [:]
        var copy = reidentified(map: &map)
        copy.repointComponentProperties(map)
        return copy
    }

    /// The same layer with fresh ids, recording what became what so anything
    /// that pointed at an old id can be pointed at the new one.
    func reidentified(map: inout [UUID: UUID]) -> Layer {
        var copy = Layer(name: name, content: content.reidentified(map: &map), frame: frame,
                         crop: crop, transform: transform, style: style,
                         isVisible: isVisible, isLocked: isLocked,
                         colorStyleBindings: colorStyleBindings, placement: placement,
                         flowFill: flowFill)
        copy.floating = floating
        copy.wrappedByItsContainer = wrappedByItsContainer
        copy.heightChosenByHand = heightChosenByHand
        copy.textStyleID = textStyleID
        copy.effectStyleBindings = effectStyleBindings
        copy.motions = motions
        copy.turn3D = turn3D
        copy.reshape = reshape
        copy.time = time
        copy.pointer = pointer
        copy.pieceMoves = pieceMoves
        copy.musicEffect = musicEffect
        copy.isARunOfText = isARunOfText
        copy.labelledBy = labelledBy
        copy.screenStructure = screenStructure
        copy.captionWordsStorage = captionWordsStorage
        map[id] = copy.id
        return copy
    }

    /// Points a duplicated original's knobs at its OWN layers.
    ///
    /// Duplicating a main mints a second component, and every knob on it names
    /// a layer inside by id. Without this the second component's knobs would
    /// still reach into the first one, so setting a copy of the new component
    /// would quietly edit the old one's insides. A copy's ANSWERS are left
    /// alone on purpose: they name knobs and shapes belonging to the original
    /// it follows, which is not being duplicated here.
    mutating func repointComponentProperties(_ map: [UUID: UUID]) {
        guard var group else { return }
        if !group.properties.isEmpty {
            for index in group.properties.indices {
                if let moved = map[group.properties[index].target] {
                    group.properties[index].target = moved
                }
            }
        }
        for index in group.children.indices {
            group.children[index].repointComponentProperties(map)
        }
        content = .group(group)
    }

    /// This layer's own content, if it is a group.
    public var group: GroupContent? {
        if case .group(let g) = content { return g }
        return nil
    }

    /// Whether this layer holds other layers.
    public var isGroup: Bool { group != nil }

    /// Whether this layer is a frame: a group with a size of its own, which is
    /// what a screen gets built on.
    public var isFrame: Bool { group?.isFrame == true }

    /// Whether this layer has a box of its own that its contents can hang out
    /// of: a screen, or a group somebody gave a width, a height or a largest
    /// size. A group that closes around its contents has nothing sticking out
    /// of it, so there is nothing there to cut off and no switch to offer.
    public var hasBoxOfItsOwn: Bool {
        guard let group else { return false }
        return group.isFrame || group.layout?.hasSizeOfItsOwn == true
    }

    /// Whether this layer hides what sticks out past its box. False for
    /// everything with no box of its own, however it is set.
    public var clipsToBounds: Bool { hasBoxOfItsOwn && group?.clipsContents == true }

    /// The canvas region this layer magnifies, for a zoom callout; nil for
    /// everything else.
    public var magnifiedSource: CGRect? {
        if case .zoomCallout(let callout) = content { return callout.sourceRect.standardized }
        return nil
    }

    /// The layers this one contains, empty for everything that is not a group.
    public var children: [Layer] {
        get { group?.children ?? [] }
        set {
            guard case .group(var g) = content else { return }
            g.children = newValue
            content = .group(g)
        }
    }

    /// `children`, read and written in a function of their own, for the
    /// walks over the tree that call themselves once a level
    /// (`movedTree(atDocumentTimeMS:)`, `smeared(reads:)`). A Layer's size is
    /// only known when the app runs (it holds a UUID, which Foundation keeps
    /// free to change), so every Layer or group a function holds, the copies
    /// `children` makes on the way in and out included, is a stack allocation
    /// of its own that lasts as long as the call. Kept out here they are gone
    /// before the next level starts, and a background task's 512 KB thread
    /// does not run out of stack a few groups deep (`MotionSmearStackTests`).
    @inline(never)
    static func childList(of layer: Layer) -> [Layer] { layer.children }

    @inline(never)
    static func setChildList(_ kids: [Layer], of layer: inout Layer) { layer.children = kids }

    /// This layer and every layer inside it, outermost first.
    public var selfAndDescendants: [Layer] {
        [self] + children.flatMap(\.selfAndDescendants)
    }

    /// Whether this layer or any layer inside it answers yes, without building
    /// the flattened list `selfAndDescendants` would: asked of every layer on
    /// every redraw of a long timeline, the copying was the cost.
    public func containsSelfOrDescendant(where test: (Layer) -> Bool) -> Bool {
        if test(self) { return true }
        guard case .group(let group) = content else { return false }
        for index in group.children.indices where group.children[index].containsSelfOrDescendant(where: test) {
            return true
        }
        return false
    }

    /// The box this layer occupies in its PARENT'S coordinate space. A leaf is
    /// just its frame. A group is the union of its children's boxes shifted by
    /// the group's origin, so the box is always derived and never stored; an
    /// empty group is a zero-size box sitting on its own anchor.
    public var localBounds: CGRect {
        guard let group else { return frame }
        // A frame is the exception that makes screens possible: its box is the
        // size it was given and holds still, so drawing something that hangs
        // off the edge never resizes the screen you are building.
        if group.isFrame { return frame.standardized }
        // A group that arranges itself flows from its own corner, so its box
        // starts there: as wide and as tall as it was told to be, and where it
        // was told nothing, as big as what is inside it plus the space it keeps
        // clear at the edges.
        if let layout = group.layout { return arrangedBounds(group, layout) }
        var union: CGRect?
        for child in group.children {
            let box = child.localBounds
            union = union.map { $0.union(box) } ?? box
        }
        guard let union else { return CGRect(origin: frame.origin, size: .zero) }
        return union.offsetBy(dx: frame.origin.x, dy: frame.origin.y)
    }

    /// The box a group with a layout occupies: the size it was given on each
    /// axis, and on an axis it was given none, its contents plus the room it
    /// keeps on both of that axis' edges. Measured from the corner it flows
    /// from, never from the leftmost thing in it, so hiding the first row
    /// cannot slide the box.
    ///
    /// The sum itself lives in `GroupFlow.size`, with the flow that puts the
    /// contents there, so the box and the arrangement can never disagree about
    /// what counts (`docs/design/ui-building.md`, "A container closes around
    /// its contents").
    private func arrangedBounds(_ group: GroupContent, _ layout: GroupLayout) -> CGRect {
        CGRect(origin: frame.origin,
               size: GroupFlow.size(of: group.children, layout: layout,
                                    contentPlacement: group.contentPlacement,
                                    bounds: GroupFlow.Bounds.of(self, group, layout),
                                    onAScreen: group.isFrame))
    }

    /// The box this layer's DRAWING can touch in its parent's space, which is
    /// bigger than `localBounds` wherever a shadow or a blur reaches past the
    /// box. A group renders into a buffer this size, so nothing inside it is
    /// clipped: its own reach unioned with the reach of everything it holds.
    public var renderBounds: CGRect { renderBounds(contentScale: 1) }

    /// `renderBounds` of a layer in a document magnified by `contentScale`
    /// (`DocumentMagnification.swift`). Its boxes and effects have been grown
    /// and its lines have not, because a line is stated in points and drawn at
    /// the render's scale, so a part's line has to be grown here. Sized without
    /// that, a group turned on a Retina canvas or sent out at 2x cuts the outer
    /// half of a thick line off flat.
    public func renderBounds(contentScale: CGFloat) -> CGRect {
        let box = localBounds
        let pad = reachPadding(contentScale: contentScale)
        guard let group else { return box.insetBy(dx: -pad, dy: -pad) }
        // Nothing inside a clipping container can draw past its edge, so its
        // reach is its box plus whatever its own shadow and its own ring add.
        // The ring is the container's, not its contents', so it is drawn after
        // the clip and is never cut off by it.
        if clipsToBounds { return box.insetBy(dx: -pad, dy: -pad) }
        var reach = box
        for child in group.children {
            // Through the child's own TURN: a card on a slant reaches corners
            // its upright box never had, and a buffer sized without them cuts
            // the card off at the moment it is turned.
            reach = reach.union(child.turnedReach(contentScale: contentScale)
                .offsetBy(dx: frame.origin.x, dy: frame.origin.y))
        }
        return reach.insetBy(dx: -pad, dy: -pad)
    }

    /// `renderBounds` with this layer's own turn taken into account: the
    /// upright box around everything the turned drawing can touch, in its
    /// parent's space. What a container has to make room for.
    public var turnedReach: CGRect { turnedReach(contentScale: 1) }

    /// `turnedReach` of a layer in a document magnified by `contentScale`.
    public func turnedReach(contentScale: CGFloat) -> CGRect {
        let reach = renderBounds(contentScale: contentScale)
        guard !transform.isIdentity else { return reach }
        return reach.applying(transform.affineTransform(around: turnPivot))
    }

    /// The clear margin a picture of this layer needs on every side of its box
    /// so that nothing it draws is cut off: its shadow and blur, what the
    /// pieces of a group reach, and the corners its own turn swings out past
    /// the upright box. What the canvas pads the picture it floats under the
    /// pointer by, which is drawn centred on the box.
    ///
    /// Only the shadow used to count, so a rectangle turned 45 degrees had its
    /// corners sliced off flat for the whole of a move and looked as if it had
    /// lost its rotation until the mouse came up.
    public var dragSpritePadding: CGFloat {
        let box = localBounds
        let reach = renderBounds.union(turnedReach)
        return max(reachPadding, box.minX - reach.minX, box.minY - reach.minY,
                   reach.maxX - box.maxX, reach.maxY - box.maxY, 0).rounded(.up)
    }

    /// Whether "Turn Into Picture" applies: the layer is a shape or a piece of
    /// text, so it can be baked into pixels. Both draw entirely inside their own
    /// frame (plus the reach `reachPadding` already accounts for), which is what
    /// makes the bitmap look identical the instant after.
    ///
    /// An image layer is already pixels, so there is nothing to turn. The rest
    /// are left out: a measurement re-reads itself and a zoom callout mirrors
    /// the canvas under it, so a lone bitmap would freeze a number or a picture
    /// that is supposed to keep up; a collage and a group hold other layers.
    public var isRasterizable: Bool {
        switch content {
        case .annotation, .text: return true
        default: return false
        }
    }

    /// The blend mode the renderer actually uses: highlight annotations always
    /// multiply so underlying detail shows through; everything else follows
    /// the layer's style.
    public var effectiveBlendMode: BlendMode {
        if mixingIsFixed { return .multiply }
        return style.blendMode
    }

    /// True when this layer's mixing is part of what it IS, so nobody may set
    /// it. A highlighter that painted straight over the words would not be a
    /// highlighter, so a highlight mark always mixes, whatever its style says.
    ///
    /// The panel asks this rather than knowing it, and leaves the Blending row
    /// out for one — a menu whose every choice did nothing would be worse than
    /// no menu. It sits beside `effectiveBlendMode` so the two cannot drift.
    public var mixingIsFixed: Bool {
        if case .annotation(let annotation) = content, annotation.shape == .highlight {
            return true
        }
        return false
    }

    /// Whether a frame resize can be faithfully previewed by uniformly scaling a
    /// bitmap of the layer captured at its *start* frame. True only when both the
    /// content (photo/collage) and the styling scale uniformly with the frame.
    /// When false — annotation strokes, text, callouts, measures, or any
    /// border/corner-radius/blur/shadow decoration — a scaled sprite would
    /// stretch the fixed-size detail (and drift the anchored edge once padding is
    /// scaled too), so the live drag must re-render the frame each move instead.
    ///
    /// A turn or a skew rules it out as well: the bitmap has the turn baked
    /// in, so stretching it along the screen's axes shears the picture rather
    /// than resizing it along its own sides. A flip is square to the axes and
    /// stretches faithfully.
    public var resizeScalesUniformly: Bool {
        content.scalesUniformlyOnResize && style.hasNoFixedSizeDecoration
            && transform.rotation == 0 && transform.skewX == 0 && transform.skewY == 0
    }

    /// Whether a canvas-space point lands on this layer's transformed shape.
    /// The layer's render-time transform is applied around the frame center,
    /// so hit-testing inverts it and tests against the untransformed frame.
    /// Lines/arrows hit near their stroke, not their whole (mostly empty)
    /// padded bounding box; `zoom` keeps that slop constant in screen points.
    ///
    /// `captionPillSize` measures an arrow caption's pill (only PhotonzRender
    /// can lay out type). Without one the caption's own generous estimate
    /// stands in, and blank picture well past the end of a label answers to
    /// the arrow.
    public func contains(canvasPoint point: CGPoint, zoom: CGFloat = 1,
                         captionPillSize: CaptionPillSizing? = nil) -> Bool {
        var p = point
        if !transform.isIdentity {
            p = point.applying(transform.affineTransform(around: turnPivot).inverted())
        }
        // A reshaped picture is clicked where it is drawn: the point is
        // carried back onto the box it was reshaped from.
        if shownReshape != nil {
            guard let back = unreshaped(p) else { return false }
            p = back
        }
        if let a = annotation, a.shape == .line || a.shape == .arrow {
            let start = CGPoint(x: frame.minX + a.start.x, y: frame.minY + a.start.y)
            let end = CGPoint(x: frame.minX + a.end.x, y: frame.minY + a.end.y)
            let tolerance = a.strokeWidth / 2 + (zoom > 0 ? 6 / zoom : 6)
            if a.bend != nil, a.bends {
                // A bent arrow is hit along its curve, and the straight line
                // between its ends is empty air.
                if a.spine.distance(to: CGPoint(x: p.x - frame.minX, y: p.y - frame.minY))
                    <= tolerance {
                    return true
                }
            } else if Geometry.distance(from: p, toSegmentFrom: start, to: end) <= tolerance {
                return true
            }
            // A hand-made arrow is hit where its ink is: a bowed line, a
            // brush's swell or a sketch's outline body can sit well off the
            // straight line between the ends.
            if a.shape == .arrow, a.arrowStyle.drawsOwnInk,
               HandMadeArrow.ink(of: a, reaches: CGPoint(x: p.x - frame.minX, y: p.y - frame.minY),
                                 within: tolerance - a.strokeWidth / 2) {
                return true
            }
            // The caption pill hangs off the tail with no stroke of its own, so
            // its footprint is hittable too — same rule as the measure chip.
            if a.hasCaption {
                let size = captionPillSize?(a) ?? a.estimatedCaptionSize
                let centre = a.captionPillCenter(forPillSize: size)
                let chip = CGRect(x: frame.minX + centre.x - size.width / 2,
                                  y: frame.minY + centre.y - size.height / 2,
                                  width: size.width, height: size.height)
                if chip.insetBy(dx: -tolerance, dy: -tolerance).contains(p) { return true }
            }
            return false
        }
        if let path {
            // A path is hit where the SHAPE is, not where its box is: an open
            // path is a line and a hollow one is a ring, so the empty room
            // inside either one takes no click at all
            // (`docs/design/vector-paths.md`).
            let local = CGPoint(x: p.x - frame.minX, y: p.y - frame.minY)
            return path.isHit(at: local, slop: zoom > 0 ? 6 / zoom : 6)
        }
        if let group {
            // A group has no shape of its own: the point lands on it only when
            // it lands on something it actually holds, so the empty space
            // between two children never swallows a click. Children are stored
            // against the group's origin, so the point moves into their space.
            let local = CGPoint(x: p.x - frame.origin.x, y: p.y - frame.origin.y)
            if group.isFrame {
                // A frame IS a surface — a screen you build on — so its whole
                // box takes a click even where it is empty, and a child that
                // hangs outside a clipping frame is not on screen to be hit.
                if localBounds.contains(p) { return true }
                guard !group.clipsContents else { return false }
            } else if clipsToBounds, !localBounds.contains(p) {
                // A group that cuts off what leaves it is not a surface: it
                // takes no click of its own, but what it cut away is not on
                // screen to be hit either.
                return false
            }
            return group.children.contains {
                $0.contains(canvasPoint: local, zoom: zoom, captionPillSize: captionPillSize)
            }
        }
        if var m = measure {
            // Hit near the drawn strokes (the squared-U outline), not the padded
            // box. Express feet in document space, then walk the caliper path.
            m.start = CGPoint(x: frame.minX + m.start.x, y: frame.minY + m.start.y)
            m.end = CGPoint(x: frame.minX + m.end.x, y: frame.minY + m.end.y)
            let tolerance = m.strokeWidth / 2 + (zoom > 0 ? 6 / zoom : 6)
            let geo = m.caliperGeometry()
            let path = geo.path // footA → headA → headB → footB
            for i in 0..<(path.count - 1)
            where Geometry.distance(from: p, toSegmentFrom: path[i], to: path[i + 1]) <= tolerance {
                return true
            }
            // The label chip sits in the head-line gap (no stroke there), so make
            // its footprint hittable too — otherwise clicking the pill's blank
            // background selects nothing. `estimatedLabelSize` is a generous
            // upper bound, which makes the biggest visual target easy to click.
            if m.showLabel {
                let size = m.estimatedLabelSize
                let chip = CGRect(x: geo.labelAnchor.x - size.width / 2,
                                  y: geo.labelAnchor.y - size.height / 2,
                                  width: size.width, height: size.height)
                if chip.insetBy(dx: -tolerance, dy: -tolerance).contains(p) { return true }
            }
            return false
        }
        return frame.contains(p)
    }
}
