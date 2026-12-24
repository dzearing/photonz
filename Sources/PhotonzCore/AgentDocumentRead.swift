import CoreGraphics
import Foundation

/// A document as an agent reads it: plain structured data, small enough to
/// read in one go (`docs/design/agent-mcp.md`, `read_document`).
///
/// It is a summary, not the file. Defaults are left out (a visible, unlocked,
/// fully opaque layer says none of that), numbers are rounded to what a person
/// would type, long text is cut, and past `mostLayersListed` the rest are
/// counted rather than listed. Ids are the layers' own, so a later tool can
/// name the layer it means. Times are in seconds, the unit people ask in.
public struct AgentDocumentRead: Codable, Hashable, Sendable {

    public static let mostLayersListed = 400
    /// Caption lines past this are counted, not listed.
    public static let mostCaptionLinesListed = 300
    public static let longestText = 200

    /// What the app knows about the window that the document does not.
    public struct Context: Hashable, Sendable {
        public var id: String
        public var title: String
        public var file: String?
        public var playheadMS: Int
        public var canUndo: Bool
        public var canRedo: Bool
        /// The layers picked in the window, in any order.
        public var selected: [UUID]
        /// What Photonz heard in each sound, by its id (`MusicAnalysis`).
        public var music: [UUID: MusicAnalysis] = [:]

        public init(id: String, title: String, file: String?, playheadMS: Int, canUndo: Bool, canRedo: Bool,
                    selected: [UUID] = []) {
            self.id = id
            self.title = title
            self.file = file
            self.playheadMS = playheadMS
            self.canUndo = canUndo
            self.canRedo = canRedo
            self.selected = selected
        }
    }

    /// A layer the person has picked.
    public struct Picked: Codable, Hashable, Sendable {
        public var id: String
        public var name: String

        public init(id: String, name: String) {
            self.id = id
            self.name = name
        }
    }

    public struct Size: Codable, Hashable, Sendable {
        public var width: Double
        public var height: Double
        public init(width: Double, height: Double) {
            self.width = width
            self.height = height
        }
    }

    public struct Rect: Codable, Hashable, Sendable {
        public var x: Double
        public var y: Double
        public var width: Double
        public var height: Double
        public init(x: Double, y: Double, width: Double, height: Double) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }
    }

    public struct Text: Codable, Hashable, Sendable {
        public var string: String
        public var font: String
        public var size: Double
        public var color: String
        public var weight: String
        /// The CSS weight, where it is not one of the named ones.
        public var weightValue: Double?
        public var tracking: Double?
        public var lineHeight: Double?
        /// How thick the outline of hollow letters is, a share of the size.
        public var hollow: Double?
        /// How wide the letters are drawn, percent of the face's own.
        public var stretch: Double?
        /// The ramp through the letters, first colour to last.
        public var gradient: [String]?
        /// Words set apart, as said to add_text.
        public var emphasis: [Emphasis]?
        /// How the words come in, in add_text's words.
        public var reveal: Reveal?
        /// How the ramp's colours keep moving, in add_text's words.
        public var colorFlow: ColorFlow?

        public struct ColorFlow: Codable, Hashable, Sendable {
            public var behaviour: String
            public var direction: String
            public var speed: Double
        }

        public init(string: String, font: String, size: Double, color: String, weight: String) {
            self.string = string
            self.font = font
            self.size = size
            self.color = color
            self.weight = weight
        }
    }

    public struct Emphasis: Codable, Hashable, Sendable {
        public var text: String
        public var color: String?
        public var weight: Double?
        public var scale: Double?
        public var fontName: String?
    }

    public struct Reveal: Codable, Hashable, Sendable {
        public var style: String
        public var unit: String
        public var staggerSeconds: Double
        public var lengthSeconds: Double
        public var order: String
        public var curve: String
        /// How long from the first piece starting to the last one home.
        public var totalSeconds: Double
        /// The weight each piece starts at, where it moves on the way in.
        public var fromWeight: Double?
    }

    public struct Shape: Codable, Hashable, Sendable {
        public var shape: String
        public var stroke: String
        public var strokeWidth: Double
        public var fill: String?
        public var caption: String?
        /// A gradient fill's colours, first to last (set_layer gradient).
        public var gradient: [String]?
        public var gradientAngle: Double?
    }

    public struct Path: Codable, Hashable, Sendable {
        public var anchors: Int
        public var closed: Bool
        public var stroke: String
        public var strokeWidth: Double
        public var fill: String?
        /// The medium the line is painted with, when it is brushed.
        public var brush: String?
        public var gradient: [String]?
        public var gradientAngle: Double?
    }

    /// A paint layer: how many strokes it holds and the media they were
    /// painted in, in the order each was first used.
    public struct Painted: Codable, Hashable, Sendable {
        public var strokes: Int
        public var media: [String]
        /// What its strokes paint, by the names they were planned with, in
        /// the order each was first painted: what change_part takes.
        public var parts: [String]?

        public init(strokes: Int, media: [String], parts: [String]? = nil) {
            self.strokes = strokes
            self.media = media
            self.parts = parts
        }
    }

    public struct Time: Codable, Hashable, Sendable {
        public var inSeconds: Double
        public var outSeconds: Double
        public init(inSeconds: Double, outSeconds: Double) {
            self.inSeconds = inSeconds
            self.outSeconds = outSeconds
        }
    }

    public struct Layer: Codable, Hashable, Sendable {
        public var id: String
        public var name: String
        /// image, clip, model, text, shape, path, group, frame, component,
        /// zoom-callout, lens, measurement, collage or sound.
        public var kind: String
        public var frame: Rect
        public var hidden: Bool?
        public var locked: Bool?
        public var opacity: Double?
        /// Degrees, clockwise.
        public var rotation: Double?
        /// horizontal and or vertical, where it wears a flip (Edit ▸
        /// Transform ▸ Flip, or set_layer's flip). A path, a line or a box is
        /// mirrored in its own points instead, and reads unflipped.
        public var flipped: [String]?
        public var cornerRadius: Double?
        public var effects: [String]?
        public var pixels: Size?
        public var text: Text?
        public var shape: Shape?
        public var path: Path?
        public var paint: Painted?
        public var time: Time?
        /// How a group arranges its contents, when it does.
        public var layout: Layout?
        /// Which look of its component this drawing is (Default, Hover,
        /// Pressed), when the component is drawn in more than one.
        public var look: String?
        public var children: [Layer]?
        /// Set only when Ask says this layer in short to fit its model's
        /// window (`AskDocumentDigest`): what it holds, in place of `children`.
        public var parts: Parts?
        /// What is keyed on it, in the words set_keys takes.
        public var keyed: [Keyed]?
        /// Moments Add Key left with nothing keyed in them yet, in seconds.
        public var emptyKeys: [Double]?
        /// The settings of its grain, motion blur, glow and blur, in the
        /// words set_effect takes.
        public var effectSettings: [EffectSettings]?
        /// Cut to the layer under it: shape or brightness (set_mask).
        public var maskedBy: String?
        /// A colour keyed out of it (set_mask).
        public var key: KeyRead?
        /// A lens's settings, in the words add_lens takes.
        public var lens: LensRead?
        /// A title's theme, fonts, energy and background, in the words
        /// restyle_title takes.
        public var title: TitleRead?
        /// A Captions layer's look, in the words set_captions takes.
        public var captions: CaptionsRead?
        /// A 3D model's surfaces, screens and turn (add_model, set_model).
        public var model: ModelRead?
        /// Words, a shape or a picture extruded into a solid (extrude).
        public var solid: SolidRead?
        /// A picture or a clip shown inside a device (set_device).
        public var device: DeviceRead?
        /// A recording framed as a card, the look set_framing gave it.
        public var framing: String?
        /// The framed card's inset each side, as a percent of the frame,
        /// where it was tuned away from the look's own (set_framing inset).
        public var framingInset: Double?
        /// "fill" where a zoom grows the framed card to fill the frame
        /// (set_framing zoom); left out where the zoom stays inside the card.
        public var framingZoom: String?
        /// Whether the framed card wears a window's thin rim, where it was
        /// chosen away from the look's own (set_framing edge).
        public var framingEdge: Bool?
        /// How far toward the camera its middle is drawn at the playhead, in
        /// points, where it is in space: set_camera focus (or focusOn) at this
        /// holds it sharp. Inside a grown group it is more than its keyed
        /// depth, because the growth grows depth too.
        public var focusDepth: Double?
        /// Where the camera wears a lens: how far from it the layer stands, in
        /// metres, the focusDistance that holds it sharp.
        public var focusDistance: Double?
        /// Whether its words are meant to be read, where that was said
        /// against its kind (set_layer read): false for words left to the
        /// lens, true for a picture whose words are held sharp.
        public var read: Bool?
        /// Set on the edit's backdrop: the look it is painted for.
        public var backdrop: String?
        /// "picture" where the backdrop is a picture rather than the look's
        /// own paint (set_framing backdrop).
        public var backdropKind: String?
    }

    /// A key's value: a number, a place or a colour.
    public enum KeyValue: Codable, Hashable, Sendable {
        case number(Double)
        case point(x: Double, y: Double)
        case color(String)

        private enum Place: String, CodingKey { case x, y }

        init(_ value: MotionValue) {
            switch value {
            case .number(let number): self = .number(tidy(number))
            case .point(let point): self = .point(x: tidy(point.x), y: tidy(point.y))
            case .color(let hex): self = .color(hex)
            }
        }

        public func encode(to encoder: Encoder) throws {
            switch self {
            case .number(let number):
                var single = encoder.singleValueContainer()
                try single.encode(number)
            case .color(let hex):
                var single = encoder.singleValueContainer()
                try single.encode(hex)
            case .point(let x, let y):
                var place = encoder.container(keyedBy: Place.self)
                try place.encode(x, forKey: .x)
                try place.encode(y, forKey: .y)
            }
        }

        public init(from decoder: Decoder) throws {
            if let place = try? decoder.container(keyedBy: Place.self),
               let x = try? place.decode(Double.self, forKey: .x), let y = try? place.decode(Double.self, forKey: .y) {
                self = .point(x: x, y: y)
                return
            }
            let single = try decoder.singleValueContainer()
            if let number = try? single.decode(Double.self) {
                self = .number(number)
            } else {
                self = .color(try single.decode(String.self))
            }
        }
    }

    public struct Key: Codable, Hashable, Sendable {
        public var seconds: Double
        public var value: KeyValue
        /// The run leaving this key. The last key has none.
        public var curve: String?
    }

    /// What a rotation turns about, where that is not the layer's middle.
    public struct Pivot: Codable, Hashable, Sendable {
        public var x: Double
        public var y: Double
        public var artboard: Bool?

        public init(x: Double, y: Double, artboard: Bool? = nil) {
            self.x = x
            self.y = y
            self.artboard = artboard
        }
    }

    /// One keyed value of a layer.
    public struct Keyed: Codable, Hashable, Sendable {
        public var property: String
        /// Which shadow, glow or border, past the first.
        public var effect: Int?
        public var pivot: Pivot?
        public var keys: [Key]
    }

    /// How a keyed picture plays.
    public struct Lap: Codable, Hashable, Sendable {
        public var seconds: Double
        public var loop: Bool

        public init(seconds: Double, loop: Bool) {
            self.seconds = seconds
            self.loop = loop
        }
    }

    /// A group's Layout section: how it arranges what is inside and the room
    /// it keeps. Only what differs from a group that arranges nothing.
    /// A layer said in short: how many layers it holds, nested ones
    /// included; its parts' names, alike names once with how many share
    /// them ("Teal (38)"); its colours, most used first; and, when the
    /// layer was opened and its parts listed, how many of them are.
    public struct Parts: Codable, Hashable, Sendable {
        public var count: Int
        public var names: [String]
        public var colors: [String]?
        public var listed: Int?

        public init(count: Int, names: [String], colors: [String]?, listed: Int? = nil) {
            self.count = count
            self.names = names
            self.colors = colors
            self.listed = listed
        }
    }

    public struct Layout: Codable, Hashable, Sendable {
        /// stack, grid or free.
        public var arrange: String
        /// row or column, on a stack.
        public var direction: String?
        public var gap: Double?
        public var rowGap: Double?
        public var columns: Int?
        /// The same room on all four sides.
        public var padding: Double?
        /// Top, right, bottom, left, when the sides differ.
        public var paddingSides: [Double]?
        public var width: Double?
        public var height: Double?
        public var spread: Bool?
        public var wraps: Bool?

        static func make(_ layout: GroupLayout) -> Layout {
            let pad = layout.padding
            let sides = [pad.top, pad.right, pad.bottom, pad.left].map(tidy)
            let uniform = Set(sides).count == 1
            let arranges = layout.kind != nil
            return Layout(
                arrange: layout.kind?.rawValue ?? "free",
                direction: layout.kind == .stack ? layout.direction.rawValue : nil,
                gap: arranges ? tidy(layout.gap) : nil,
                rowGap: layout.kind == .grid || layout.wraps ? tidy(layout.rowGap) : nil,
                columns: layout.kind == .grid ? layout.columns : nil,
                padding: uniform ? (sides[0] == 0 ? nil : sides[0]) : nil,
                paddingSides: uniform ? nil : sides,
                width: layout.width.map(tidy), height: layout.height.map(tidy),
                spread: layout.spreadsGap ? true : nil, wraps: layout.wraps ? true : nil)
        }
    }

    public struct Clip: Codable, Hashable, Sendable {
        /// The clip's layer id.
        public var layer: String
        public var name: String
        public var kind: String
        public var inSeconds: Double
        public var outSeconds: Double
        /// Where in its recording the clip starts reading, when it is not the start.
        public var sourceInSeconds: Double?
        /// How many pieces cuts have made of it, when more than one.
        public var pieces: Int?
        /// How many zooms it carries.
        public var zooms: Int?
        /// How loud it plays, when that has been changed (set_sound).
        public var sound: Sound?
        /// Its picture's fades (run_command set_fade).
        public var fade: Fade?
        /// Each piece's speed and where it runs, when any piece is not as
        /// recorded: set_speed, a held frame, a ramp.
        public var speeds: [Piece]?
        /// A recording's click effect, once anybody set it (set_clip).
        public var clicks: ClicksRead?
        /// A recording's keycaps, once anybody set them (set_clip).
        public var keycaps: KeycapsRead?
        /// What Photonz heard in a sound clip of music, on the video's clock.
        public var music: MusicRead?
        /// Music's parts, each muted, soloed and levelled on its own
        /// (set_sound with a stem), where the clip has them.
        public var stems: [StemRead]?
    }

    /// One part of a clip of music (`SoundStems.swift`).
    public struct StemRead: Codable, Hashable, Sendable {
        /// What set_sound's stem takes: drums, bass, chords, lead.
        public var stem: String
        public var name: String
        public var muted: Bool?
        public var soloed: Bool?
        /// Its own fader, where it is not as separated.
        public var volumeDB: Double?
        /// Its own level line on the video's clock.
        public var level: [LevelPoint]?
    }

    /// A sound clip's music as it plays in the video: bar 1 is the first
    /// downbeat heard, and every time is on the video's clock, after trims,
    /// cuts and speed.
    public struct MusicRead: Codable, Hashable, Sendable {
        public var bpm: Double?
        public var beatsPerBar: Int?
        /// Every downbeat, bar 1 first.
        public var bars: [Double]?
        /// Every beat, a beat before bar 1 included.
        public var beats: [Double]?
        public var sections: [MusicSectionRead]?
        /// Each bar's energy, nought to one, bar 1 first.
        public var energy: [Double]?
        public var tempoChanges: [TempoChange]?
        /// The music a bar such as "bar 9" is counted on.
        public var countsBars: Bool?
        /// Nothing with a beat was heard in it.
        public var noBeat: Bool?
    }

    public struct MusicSectionRead: Codable, Hashable, Sendable {
        public var kind: String
        public var fromBar: Int
        /// One past its last bar.
        public var toBar: Int
        public var inSeconds: Double
        public var outSeconds: Double
    }

    public struct TempoChange: Codable, Hashable, Sendable {
        public var atSeconds: Double
        public var bpm: Double
    }

    static func music(of layer: PhotonzCore.Layer, analysis: MusicAnalysis, countsBars: Bool) -> MusicRead {
        guard analysis.bpm != nil, let grid = MusicGrid.make(layer: layer, analysis: analysis) else {
            return MusicRead(noBeat: true)
        }
        func round3(_ ms: Int) -> Double { Double(ms) / 1000 }
        return MusicRead(
            bpm: grid.bpm, beatsPerBar: grid.beatsPerBar,
            bars: grid.bars.map { round3($0.ms) }, beats: grid.beats.map { round3($0.ms) },
            sections: grid.sections.map {
                MusicSectionRead(kind: $0.kind, fromBar: $0.fromBar, toBar: $0.toBar,
                                 inSeconds: round3($0.inMS), outSeconds: round3($0.outMS))
            },
            energy: grid.barEnergy.map { (Double($0) * 100).rounded() / 100 },
            tempoChanges: grid.tempoChanges.isEmpty ? nil
                : grid.tempoChanges.map { TempoChange(atSeconds: round3($0.ms), bpm: $0.bpm) },
            countsBars: countsBars ? true : nil)
    }

    /// One piece of a retimed clip, on the video's clock.
    public struct Piece: Codable, Hashable, Sendable {
        public var inSeconds: Double
        public var outSeconds: Double
        /// 100 as recorded. Nil on a held frame.
        public var speedPercent: Int?
        /// It holds one frame (freeze_frame).
        public var holdsFrame: Bool?
        /// Its speed ramps between stops (add_speed_stop).
        public var ramped: Bool?
        /// A ramp's Between stops: ramp or hold (set_clip rampBlend).
        public var blend: String?
    }

    static func speeds(of layer: PhotonzCore.Layer) -> [Piece]? {
        guard let time = layer.time, let pieces = layer.clipPieces?.pieces,
              pieces.contains(where: { $0.speedPercent != ClipPiece.asRecordedPercent || $0.speedRamp != nil }) else { return nil }
        var start = time.inMS
        return pieces.map { piece in
            defer { start += piece.lengthMS }
            return Piece(inSeconds: seconds(start), outSeconds: seconds(start + piece.lengthMS),
                         speedPercent: piece.isHeld ? nil : piece.speedPercent,
                         holdsFrame: piece.isHeld ? true : nil,
                         ramped: piece.speedRamp != nil ? true : nil,
                         blend: piece.speedRamp?.blend.rawValue)
        }
    }

    /// One word of a caption, and when it starts being said.
    public struct CaptionWord: Codable, Hashable, Sendable {
        public var text: String
        public var atSeconds: Double
    }

    /// One caption line: its layer, its words, when it is up. A command on a
    /// caption word picks the word being said at `seconds`.
    public struct CaptionLine: Codable, Hashable, Sendable {
        public var layer: String
        public var text: String
        public var inSeconds: Double
        public var outSeconds: Double
        public var words: [CaptionWord]
    }

    public struct Track: Codable, Hashable, Sendable {
        public var id: String
        public var name: String
        public var kind: String
        public var hidden: Bool?
        public var muted: Bool?
        public var locked: Bool?
        public var clips: [Clip]
    }

    public struct Transition: Codable, Hashable, Sendable {
        public var kind: String
        public var seconds: Double
        /// Which way it goes, for a kind that goes one way or another.
        public var direction: String?
        /// Whether what moves is smeared; said only for a kind that moves.
        public var motionBlur: Bool?
        /// The sound that lands with it (whoosh, hit, riser, tap), cut from
        /// the music; nil for none.
        public var sound: String?
        /// What a match cut carries, in set_transition's words.
        public var carries: Carried?
    }

    /// What a match cut carries: the two regions, or the two layers by name,
    /// or `sameNames` for Magic Move over every name two pages share.
    public struct Carried: Codable, Hashable, Sendable {
        public var from: Region?
        public var to: Region?
        public var fromLayer: String?
        public var toLayer: String?
        public var sameNames: Bool?
    }

    public struct Region: Codable, Hashable, Sendable {
        public var x: Double
        public var y: Double
        public var width: Double
        public var height: Double

        init(_ rect: CGRect) {
            func round(_ v: CGFloat) -> Double { (Double(v) * 1000).rounded() / 1000 }
            x = round(rect.minX)
            y = round(rect.minY)
            width = round(rect.width)
            height = round(rect.height)
        }
    }

    /// What `transition` carries, or nil for a kind that carries nothing.
    public static func carried(_ transition: ClipTransition) -> Carried? {
        guard transition.kind.carriesAnElement else { return nil }
        guard let match = transition.match else { return Carried(sameNames: true) }
        if let regions = match.regions { return Carried(from: Region(regions.from), to: Region(regions.to)) }
        return Carried(fromLayer: match.names?.from, toLayer: match.names?.to)
    }

    public struct Cut: Codable, Hashable, Sendable {
        public var atSeconds: Double
        public var from: String
        public var to: String
        public var transition: Transition?
    }

    public var id: String
    public var title: String
    public var file: String?
    /// picture or video.
    public var kind: String
    public var canvas: Size
    /// Pixels per point of the capture, when it is not 1 (a Retina screenshot is 2).
    public var pixelScale: Double?
    public var durationSeconds: Double?
    public var playheadSeconds: Double?
    /// A picture's lap, once it has one.
    public var lap: Lap?
    /// The camera, when it has been moved (set_camera).
    public var camera: CameraRead?
    /// The scene light, when there is one (set_light).
    public var light: LightRead?
    /// The sun and sky over its modelled solids (set_daylight).
    public var daylight: DaylightRead?
    public var canUndo: Bool
    public var canRedo: Bool
    /// Every layer in the document, nested ones included.
    public var layerCount: Int
    /// Top of the stack first, each group's children nested inside it.
    public var layers: [Layer]
    /// What the person has picked in the window, in the order of the stack,
    /// nested layers included. Left out when nothing is. Kept apart from
    /// `layers` so a pick still reads when a long list stops short of it.
    public var selected: [Picked]?
    /// Layers past `mostLayersListed`, counted and not listed.
    public var layersNotListed: Int?
    /// Top to bottom, as the timeline shows them.
    public var tracks: [Track]?
    /// Every cut a transition can go on, in time order.
    public var cuts: [Cut]?
    public var markers: [Double]?
    /// The caption lines in time order, when there are captions.
    public var captions: [CaptionLine]?
    /// Caption lines past `mostCaptionLinesListed`, counted and not listed.
    public var captionLinesNotListed: Int?

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    // MARK: Making one

    /// The read, or with `only` just that layer and its contents, listed with
    /// the whole budget (a board of hundreds of layers stops listing long
    /// before the group an agent is working on).
    public static func make(_ document: PhotonzDocument, context: Context, only: UUID? = nil) -> AgentDocumentRead {
        let hasTime = document.hasTime
        var budget = mostLayersListed
        let looks = LookNames(document)
        var layers = only.flatMap(document.layer(id:)).map { [summarize($0, in: document, looks: looks, budget: &budget)] }
            ?? summarize(document.layers, in: document, looks: looks, budget: &budget)
        let depths = document.focusDepths(atMS: context.playheadMS)
        if !depths.isEmpty {
            let camera = document.camera?.lens == nil ? nil : document.drawn(atTimeMS: context.playheadMS).camera
            layers = layers.map { withFocusDepths($0, depths, camera: camera, canvas: document.canvasSize) }
        }
        let count = document.allLayers.count
        var read = AgentDocumentRead(
            id: context.id, title: context.title, file: context.file,
            kind: hasTime ? "video" : "picture",
            canvas: Size(width: tidy(document.canvasSize.width), height: tidy(document.canvasSize.height)),
            pixelScale: document.pixelScale == 1 ? nil : Double(document.pixelScale),
            durationSeconds: hasTime ? seconds(document.documentDurationMS) : nil,
            playheadSeconds: document.hasKeyClock ? seconds(context.playheadMS) : nil,
            canUndo: context.canUndo, canRedo: context.canRedo,
            layerCount: count, layers: layers,
            layersNotListed: only == nil && count > mostLayersListed ? count - mostLayersListed : nil)
        let wanted = Set(context.selected)
        let picked = wanted.isEmpty ? [] : document.allLayers.filter { wanted.contains($0.id) }
        read.selected = picked.isEmpty ? nil : picked.map { Picked(id: $0.id.uuidString, name: cut($0.name)) }
        read.camera = camera(of: document, atMS: context.playheadMS)
        // Under a sun and sky nothing of the painted or set light is drawn.
        read.light = document.hasDaylight ? nil : light(of: document, atMS: context.playheadMS)
        read.daylight = daylight(of: document, atMS: context.playheadMS)
        if !hasTime, let lap = document.keyLap {
            read.lap = Lap(seconds: seconds(document.motionCycleLengthMS), loop: lap.repeats)
        }
        guard hasTime else { return read }
        let byID = Dictionary(document.layers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let counted = context.music.isEmpty ? nil : document.musicGrid(context.music)?.layerID
        let lanes = document.timelineLanes.map { track in
            Track(id: track.id.uuidString, name: track.name, kind: track.kind.rawValue,
                  hidden: track.isHidden ? true : nil, muted: track.isMuted ? true : nil,
                  locked: track.isLocked ? true : nil,
                  clips: document.clipIDs(onTrack: track.id).compactMap { byID[$0] }.compactMap { layer -> Clip? in
                      guard var said = clip(layer) else { return nil }
                      if layer.isSoundOnly, let id = layer.sound?.id, let analysis = context.music[id] {
                          said.music = music(of: layer, analysis: analysis, countsBars: layer.id == counted)
                      }
                      return said
                  })
        }
        // One layer asked for: only the track it sits on. Every track of a
        // long reel came back with it until 2026-11-28 (about 20k tokens).
        if let only {
            let home = document.trackID(ofClip: only)?.uuidString
            let kept = lanes.filter { $0.id == home }
            read.tracks = kept.isEmpty ? nil : kept
            return read
        }
        read.tracks = lanes
        let cuts = document.transitionCuts().map { cut in
            Cut(atSeconds: seconds(cut.atMS), from: cut.outgoingName, to: cut.incomingName,
                transition: cut.cut.transition.map {
                    Transition(kind: $0.kind.rawValue, seconds: seconds($0.lengthMS),
                               direction: $0.kind.hasDirection ? $0.direction.rawValue : nil,
                               motionBlur: $0.kind.needsOverlap ? $0.motionBlur : nil,
                               sound: $0.sound?.rawValue, carries: Self.carried($0))
                })
        }
        read.cuts = cuts.isEmpty ? nil : cuts
        read.markers = document.markers.isEmpty ? nil : document.markers.map { seconds($0.atMS) }
        let cues = document.captionLayers
        if !cues.isEmpty {
            read.captions = cues.prefix(mostCaptionLinesListed).compactMap { cue in
                guard let time = cue.time, let words = document.captionWordsAsShown(of: cue.id) else { return nil }
                return CaptionLine(layer: cue.id.uuidString, text: cut(words.map(\.text).joined(separator: " ")),
                                   inSeconds: seconds(time.inMS), outSeconds: seconds(time.outMS),
                                   words: words.map { CaptionWord(text: $0.text, atSeconds: seconds($0.startMS)) })
            }
            read.captionLinesNotListed = cues.count > mostCaptionLinesListed ? cues.count - mostCaptionLinesListed : nil
        }
        return read
    }

    private static func clip(_ layer: PhotonzCore.Layer) -> Clip? {
        guard let time = layer.time else { return nil }
        let pieces = layer.clipPieces?.pieces.count ?? 1
        return Clip(layer: layer.id.uuidString, name: layer.name, kind: kind(of: layer),
                    inSeconds: seconds(time.inMS), outSeconds: seconds(time.outMS),
                    sourceInSeconds: time.sourceInMS > 0 ? seconds(time.sourceInMS) : nil,
                    pieces: pieces > 1 ? pieces : nil,
                    zooms: (layer.zooms?.isEmpty ?? true) ? nil : layer.zooms?.count,
                    sound: sound(of: layer), fade: fade(of: layer), speeds: speeds(of: layer),
                    clicks: clicks(of: layer), keycaps: keycaps(of: layer), stems: stems(of: layer, inMS: time.inMS))
    }

    public static func stems(of layer: PhotonzCore.Layer, inMS: Int) -> [StemRead]? {
        guard let stems = layer.soundStems, !stems.isEmpty else { return nil }
        return stems.map { stem in
            let level = stem.level
            return StemRead(stem: stem.part.rawValue, name: stem.part.name,
                            muted: stem.isMuted ? true : nil, soloed: stem.isSoloed ? true : nil,
                            volumeDB: level.flatMap { $0.gain == AudioLevel.unityGain ? nil : AgentSoundChange.dB($0.gain) },
                            level: level.flatMap { $0.points.isEmpty ? nil : $0.points.map {
                                LevelPoint(seconds: seconds(inMS + $0.atMS), dB: AgentSoundChange.dB($0.gain),
                                           curve: $0.curve.map(AgentKeyCurve.word))
                            } })
        }
    }

    /// The layers top first, spending `budget` as they are listed.
    /// What each look of each component is called, so a drawing or a copy
    /// on the canvas can say which look it shows.
    struct LookNames {
        var byVersion: [UUID: String] = [:]
        var first: [UUID: String] = [:]

        init(_ document: PhotonzDocument) {
            for main in document.mainComponents {
                guard let componentID = main.componentID, let name = main.componentVersionName else { continue }
                if let version = main.componentVersionID { byVersion[version] = name }
                if first[componentID] == nil { first[componentID] = name }
            }
        }

        func look(of group: GroupContent) -> String? {
            if group.componentID != nil { return group.versionName }
            guard let componentID = group.instanceOf else { return nil }
            return group.instanceVersion.flatMap { byVersion[$0] } ?? first[componentID]
        }
    }

    private static func summarize(_ layers: [PhotonzCore.Layer], in document: PhotonzDocument, looks: LookNames,
                                  budget: inout Int) -> [Layer] {
        var out: [Layer] = []
        for layer in layers.reversed() {
            guard budget > 0 else { break }
            budget -= 1
            out.append(summarize(layer, in: document, looks: looks, budget: &budget))
        }
        return out
    }

    /// What is keyed on `layer`, on the document's clock. Nothing where the
    /// document has no key clock: a motion on a still picture is not a key.
    private static func keyed(_ layer: PhotonzCore.Layer, in document: PhotonzDocument) -> [Keyed]? {
        guard document.hasKeyClock else { return nil }
        let owner = document.clockOwner(of: layer)
        let list = document.keyedMotions(of: layer).map { motion -> Keyed in
            let frames = motion.keyframes
            let keys = frames.indices.compactMap { index -> Key? in
                guard let ms = document.clipKeyDocumentMS(owner, clock: frames[index].atMS) else { return nil }
                return Key(seconds: seconds(ms), value: KeyValue(frames[index].value),
                           curve: motion.stretchCurve(index).map(AgentKeyCurve.word))
            }
            return Keyed(property: motion.property.rawValue,
                         effect: motion.effectOrdinal == 0 ? nil : motion.effectOrdinal,
                         pivot: pivot(of: motion), keys: keys)
        }
        return list.isEmpty ? nil : list
    }

    private static func pivot(of motion: LayerMotion) -> Pivot? {
        guard motion.property == .rotation, let pivot = motion.pivot, pivot != .centre else { return nil }
        return Pivot(x: Double(pivot.unit.x), y: Double(pivot.unit.y), artboard: pivot.isOnArtboard ? true : nil)
    }

    /// A fill's ramp, first to last, where it draws one.
    static func ramp(_ paint: Paint?) -> [String]? {
        guard let paint, paint.isGradient else { return nil }
        return paint.orderedStops.map(\.hex)
    }

    static func rampAngle(_ paint: Paint?) -> Double? {
        guard let paint, paint.isGradient, paint.kind == .linear || paint.kind == .angular else { return nil }
        return tidy(paint.angle)
    }

    private static func summarize(_ layer: PhotonzCore.Layer, in document: PhotonzDocument, looks: LookNames,
                                  budget: inout Int) -> Layer {
        let style = layer.style
        let degrees = Double(layer.transform.rotation) * 180 / .pi
        // A group's stored size is unused: its frame here is the box it covers.
        let box = AgentDrawing.box(of: layer)
        // A shape rounds its own outline; any layer can also be masked round.
        var corners = style.cornerRadius
        if case .annotation(let annotation) = layer.content { corners = max(corners, annotation.cornerRadius) }
        var node = Layer(
            id: layer.id.uuidString, name: layer.name, kind: kind(of: layer),
            frame: Rect(x: tidy(box.minX), y: tidy(box.minY), width: tidy(box.width), height: tidy(box.height)),
            hidden: layer.isVisible ? nil : true,
            locked: layer.isLocked ? true : nil,
            opacity: style.opacity < 1 ? (style.opacity * 100).rounded() / 100 : nil,
            rotation: abs(degrees) < 0.05 ? nil : tidy(degrees),
            cornerRadius: corners > 0 ? tidy(corners) : nil,
            effects: style.effects.isEmpty ? nil : style.effects.map(\.kind.rawValue),
            time: layer.time.map { Time(inSeconds: seconds($0.inMS), outSeconds: seconds($0.outMS)) })
        let flips = FlipAxis.allCases.filter { layer.transform.isFlipped($0) }.map(\.rawValue)
        if !flips.isEmpty { node.flipped = flips }
        node.keyed = keyed(layer, in: document)
        node.effectSettings = effectSettings(of: layer, in: document)
        node.maskedBy = layer.style.matte?.rawValue
        node.key = key(of: layer)
        node.lens = lens(of: layer)
        node.title = title(of: layer, in: document)
        node.captions = captions(of: layer)
        node.model = model(of: layer)
        node.solid = solid(of: layer)
        node.device = device(of: layer)
        node.read = layer.meantToBeRead
        node.framing = layer.framing?.rawValue
        node.framingInset = layer.framingChoices?.inset.map { ($0 * 1000).rounded() / 10 }
        node.framingZoom = layer.framingChoices?.zoomFillsFrame == true ? "fill" : nil
        node.framingEdge = layer.framingChoices?.edge
        node.backdrop = layer.backdrop?.look.rawValue
        node.backdropKind = layer.backdrop?.picture != nil ? "picture" : nil
        if document.hasKeyClock {
            let empty = document.clipKeyMarks(layerID: layer.id).filter(\.isHollow).map { seconds($0.documentMS) }
            node.emptyKeys = empty.isEmpty ? nil : empty
        }
        switch layer.content {
        case .image(let ref):
            node.pixels = Size(width: tidy(ref.pixelSize.width), height: tidy(ref.pixelSize.height))
        case .text(let text):
            var said = Text(string: cut(text.string), font: text.fontName, size: tidy(text.fontSize),
                            color: text.colorHex, weight: text.weight.rawValue)
            said.weightValue = text.weightValue
            said.tracking = text.tracking.map { Double($0) }
            said.lineHeight = text.lineHeight.map { Double($0) }
            said.hollow = text.hollow.map { Double($0) }
            said.stretch = text.stretch
            said.gradient = text.fillPaint?.orderedStops.map(\.hex)
            if let flow = text.colorFlow, text.rampFlows {
                said.colorFlow = Text.ColorFlow(behaviour: flow.behaviour.rawValue, direction: flow.direction.rawValue,
                                                speed: flow.speed)
            }
            let words = text.string as NSString
            let runs = text.runsFittingTheWords.map { run in
                Emphasis(text: words.substring(with: NSRange(location: run.location, length: run.length)),
                         color: run.colorHex, weight: run.weightValue, scale: run.sizeScale, fontName: run.fontName)
            }
            said.emphasis = runs.isEmpty ? nil : runs
            if let reveal = text.reveal {
                let count = AgentTextReveal.pieceCount(of: text.string, unit: reveal.unit)
                said.reveal = Reveal(style: reveal.style.rawValue, unit: reveal.unit.rawValue,
                                     staggerSeconds: Double(reveal.staggerMS) / 1000,
                                     lengthSeconds: Double(reveal.lengthMS) / 1000, order: reveal.order.rawValue,
                                     curve: AgentKeyCurve.word(reveal.curve),
                                     totalSeconds: Double(reveal.lengthMS(count: count)) / 1000,
                                     fromWeight: reveal.startWeight)
            }
            node.text = said
        case .annotation(let shape):
            node.shape = Shape(shape: shape.shape.rawValue, stroke: shape.colorHex,
                               strokeWidth: tidy(shape.strokeWidth), fill: shape.fillColorHex,
                               caption: shape.caption.map(cut),
                               gradient: ramp(shape.fill), gradientAngle: rampAngle(shape.fill))
        case .path(let path):
            node.path = Path(anchors: path.anchors.count, closed: path.isClosed, stroke: path.colorHex,
                             strokeWidth: tidy(path.strokeWidth), fill: path.fillColorHex,
                             brush: path.brush?.medium.rawValue,
                             gradient: ramp(path.fill), gradientAngle: rampAngle(path.fill))
        case .group(let group):
            node.layout = group.layout.map(Layout.make)
            node.look = looks.look(of: group)
            let children = summarize(group.children, in: document, looks: looks, budget: &budget)
            node.children = children.isEmpty ? nil : children
        case .paint(let paint):
            var media: [String] = []
            for stroke in paint.strokes where !media.contains(stroke.settings.medium.rawValue) {
                media.append(stroke.settings.medium.rawValue)
            }
            var parts: [String] = []
            for stroke in paint.strokes {
                if let part = stroke.part, !parts.contains(part) { parts.append(part) }
            }
            node.paint = Painted(strokes: paint.strokes.count, media: media, parts: parts.isEmpty ? nil : parts)
        case .zoomCallout, .lens, .measure, .collage, .sound:
            break
        }
        return node
    }

    /// `node` and everything listed inside it with the depth each is drawn
    /// at, where depth of field reaches it.
    private static func withFocusDepths(_ node: Layer, _ depths: [UUID: Double], camera: SceneCamera?,
                                        canvas: CGSize) -> Layer {
        var out = node
        if let id = UUID(uuidString: node.id), let depth = depths[id] {
            out.focusDepth = tidy(depth)
            out.focusDistance = camera.map { tidy($0.distance(ofDepth: depth, canvas: canvas)) }
        }
        out.children = node.children?.map { withFocusDepths($0, depths, camera: camera, canvas: canvas) }
        return out
    }

    static func kind(of layer: PhotonzCore.Layer) -> String {
        switch layer.content {
        case .image: layer.movie != nil ? "clip" : layer.model != nil ? "model" : "image"
        case .text: "text"
        case .annotation: "shape"
        case .path: "path"
        case .paint: "paint"
        case .zoomCallout: "zoom-callout"
        case .lens: "lens"
        case .measure: "measurement"
        case .collage: "collage"
        case .sound: "sound"
        case .group(let group):
            if group.componentID != nil || group.instanceOf != nil { "component" } else if group.isFrame { "frame" } else { "group" }
        }
    }

    /// One decimal place: as precise as anybody types a position.
    static func tidy(_ value: CGFloat) -> Double { tidy(Double(value)) }
    static func tidy(_ value: Double) -> Double { (value * 10).rounded() / 10 }

    static func seconds(_ ms: Int) -> Double { Double(ms) / 1000 }

    static func cut(_ text: String) -> String {
        text.count > longestText ? String(text.prefix(longestText)) + "…" : text
    }
}
