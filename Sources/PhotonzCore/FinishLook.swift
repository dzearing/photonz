import CoreGraphics
import Foundation

/// **A look: one finish over the whole edit** (task
/// `a-finish-pass-for-the-whole-edit-one-look-with-g`).
///
/// The finish a launch film ends on is the same few things every time: one
/// consistent grade with lifted blacks and a single accent colour, fine grain
/// that stops a dark gradient banding, a soft bloom on the highlights and a
/// vignette (`queue/audits/2026-11-28-sizzle-research.md`, "Colour, grade and
/// finishing", and its top 25, #21 and #22).
///
/// A look is not a new kind of thing. It is a preset for the colour grade
/// track (`ColorGradeLayer`): one grade layer the size of the frame, on its
/// own track at the very top, from the first frame to the last, wearing a
/// Color Grade, a Bloom and Grain from the ordinary Effects list. So a person
/// tunes a look with rows they already know, keys any of them, switches any
/// off, and read_document shows it as that track. Premiere calls these Looks
/// (Lumetri's Creative > Look) and so does Final Cut, hence the word.
///
/// Each is tuned against films the research names (in `reference`), and named
/// for what it looks like rather than where it came from. Nothing in them is
/// keyed to a subject: a look is a grade, so it works on any footage.
public enum FinishLook: String, CaseIterable, Hashable, Codable, Sendable {
    /// A dark neutral grade, lifted blacks, a cool accent and a firm vignette:
    /// a developer tool's launch film.
    case cinematicDark
    /// Bright, airy and clean, the highlights blooming softly: a hardware or
    /// system launch on light glass.
    case cleanBright
    /// Warm, a little faded, grain you can feel and a red halation round the
    /// lights: film stock.
    case warmFilm
    /// Deep violet night, saturated neon, strong bloom with a touch of lens
    /// fringe at the corners.
    case neonNight
    /// Soft warm paper: low contrast, raised blacks, muted colour.
    case editorialPaper
    /// Black and white with one colour left in it.
    case monoAccent

    /// The track a look lands on.
    public static let trackName = "Look"

    /// What the menu row and the layer are called.
    public var title: String {
        switch self {
        case .cinematicDark: "Cinematic Dark"
        case .cleanBright: "Clean Bright"
        case .warmFilm: "Warm Film"
        case .neonNight: "Neon Night"
        case .editorialPaper: "Editorial Paper"
        case .monoAccent: "Mono Accent"
        }
    }

    /// The look a menu row or a layer name means.
    public init?(title: String) {
        guard let look = Self.allCases.first(where: { $0.title == title }) else { return nil }
        self = look
    }

    /// The films it was judged against: the research's reference table
    /// (`queue/audits/2026-11-28-sizzle-research.md`), corrected on
    /// 2026-12-07 by measuring frames of the films themselves (the research
    /// had Cursor 2.0 as a dark grade; its film is white and bright, and
    /// Linear's and Raycast's are neutral near-black, not violet or red).
    public var reference: String {
        switch self {
        case .cinematicDark: "Introducing Linear Releases, Introducing Linear Agent (neutral near-black, dim highlights, heavy vignette)"
        case .cleanBright: "iOS 26: Introducing Liquid Glass; Introducing Cursor 2.0 (bright, clean, lifted floor)"
        case .warmFilm: "Introducing Apple Vision Pro (warm, low contrast, soft bloom); no frames of it on this Mac"
        case .neonNight: "New Raycast, Coming 2026 (glossy black, white highlights) with a violet accent of its own"
        case .editorialPaper: "Anthropic launches (warm beige fields, paper-like, grain-forward); no frames of them on this Mac"
        case .monoAccent: "Vercel Ship 2024 (black and white; grain)"
        }
    }

    /// The grade, the bloom and the grain it wears, in the order the Effects
    /// list holds them.
    public var effects: [LayerEffect] {
        [.colorGrade(grade), .bloom(bloom), .grain(GrainEffect(amount: grain))]
    }

    var grade: ColorGradeEffect {
        switch self {
        case .cinematicDark:
            ColorGradeEffect(temperature: -6, exposure: -0.2, contrast: 18, saturation: 70,
                             lift: 10, gamma: -6, gain: -4, accentHue: 30, accent: 35, vignette: 50)
        case .cleanBright:
            ColorGradeEffect(temperature: -3, exposure: 0.2, contrast: -6, saturation: 104,
                             lift: 4, gamma: 14, gain: 6, vignette: 12)
        case .warmFilm:
            ColorGradeEffect(temperature: 40, tint: 6, contrast: 4, saturation: 85,
                             lift: 12, gamma: 4, gain: -6, accentHue: 32, accent: 35, vignette: 32)
        case .neonNight:
            ColorGradeEffect(temperature: -18, tint: 22, exposure: -0.2, contrast: 22, saturation: 125,
                             lift: 6, gamma: -10, accentHue: 285, accent: 35, vignette: 45)
        case .editorialPaper:
            ColorGradeEffect(temperature: 60, tint: 4, contrast: -16, saturation: 62,
                             lift: 16, gamma: 8, gain: -4, accentHue: 35, accent: 55, vignette: 14)
        case .monoAccent:
            ColorGradeEffect(contrast: 20, saturation: 110,
                             lift: 5, gamma: -4, accentHue: 210, accent: 100, vignette: 30)
        }
    }

    var bloom: BloomEffect {
        switch self {
        case .cinematicDark: BloomEffect(amount: 30, halation: 8)
        case .cleanBright: BloomEffect(amount: 40)
        case .warmFilm: BloomEffect(amount: 28, halation: 40)
        case .neonNight: BloomEffect(amount: 60, halation: 10, fringe: 25)
        case .editorialPaper: BloomEffect(amount: 14, halation: 10)
        case .monoAccent: BloomEffect(amount: 24)
        }
    }

    /// Grain, as the Grain row's percent: two pixel grain at a 1080 line
    /// frame, enough to break a dark gradient's bands in the exported movie
    /// and never a texture that is the look. Measured under each look on
    /// 2026-12-07 (`FinishLookBandingExportTests`): the encoder wipes out
    /// grain under 28 in a graded dark ramp (22 took 294 rows of band to 238
    /// under Cinematic Dark, 14 left Clean Bright's 80 at 80), where 28 to 32
    /// broke them to a quarter.
    var grain: Double {
        switch self {
        case .cinematicDark: 32
        case .cleanBright: 28
        case .warmFilm: 32
        case .neonNight: 32
        case .editorialPaper: 30
        case .monoAccent: 32
        }
    }
}

extension PhotonzDocument {

    /// The look over this edit: the colour grade layer named for one, or nil
    /// when there is none. A grade a person added by hand is named Color Grade
    /// and is never taken for one.
    public var lookLayerID: UUID? {
        allLayers.last { $0.isColorGrade && FinishLook(title: $0.name) != nil }?.id
    }

    /// Put `look` over the whole edit, one step: on a new Look track at the
    /// very top from the first frame to the last, or, where the edit already
    /// has a look, in its place, its grade, bloom and grain swapped for the
    /// new one's. Its id, or nil and nothing changed for a document with no
    /// time.
    @discardableResult
    public mutating func addLook(_ look: FinishLook) -> UUID? {
        if let id = lookLayerID {
            updateLayer(id: id) {
                $0.name = look.title
                $0.style.effects = look.effects
            }
            return id
        }
        guard let length = colorGradeLengthMS else { return nil }
        let landing = titleLanding(lengthMS: length, atMS: 0, over: nil, newTrackNamed: FinishLook.trackName)
        var layer = ColorGradeLayer.layer(canvas: canvasSize, time: LayerTime(inMS: 0, outMS: length))
        layer.name = look.title
        layer.style.effects = look.effects
        return land(layer, at: landing)
    }
}
