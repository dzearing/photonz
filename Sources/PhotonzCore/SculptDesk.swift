import Foundation

// MARK: - What a person has in hand while sculpting
//
// The modelling view's Sculpt tool (K) swaps the tool bar for these. What is
// done to clay every day stands on it by name: Push, Pull, Stretch, Add Clay
// and Smooth (`bar`); Brushes opens every brush at once by its picture and
// name (`modeler.html`, "Clay you can push and pull"). Until 2026-12-26 the bar
// was four brushes by their pictures, and a person could not tell which of
// them pulled. The letters are Blender's sculpting ones, live only while the
// sculpting bar is up; a brush without one is a Shift and a letter away, which
// steps through its group. Shift smooths and Option turns a brush round
// whichever is in hand, so neither needs a button.

public enum SculptTool: String, CaseIterable, Codable, Hashable, Sendable {
    case balls, moveBall
    case push, stretch, addClay
    case clayLayers, clayStrips, clay, draw, inflate, horn, spikes
    case grab, grabConnected, pull
    case crease, groove, chisel, rake, opening
    case smooth, flatten, polish, trim, pinch
    case texturing
    case mask, regions
    case sliceLasso, sliceLine, sliceCurve
    case insert

    /// The ones on the bar by name, before Symmetry and Brushes.
    public static let bar: [SculptTool] = [.push, .pull, .stretch, .addClay, .smooth]

    /// The ones on a skeleton's bar by name.
    public static let skeletonBar: [SculptTool] = [.balls, .moveBall]

    /// Works on the balls of a skeleton, not on clay.
    public var isOfBalls: Bool { group == .balls }

    /// The brush it lays; nil for the balls, Stretch, Add Clay, the slicing
    /// tools and Insert.
    public var brush: SculptBrush? {
        switch self {
        case .balls, .moveBall, .stretch, .addClay, .sliceLasso, .sliceLine, .sliceCurve, .insert: nil
        case .mask: .mask
        case .regions: .region
        case .draw: .draw
        case .clay: .clay
        case .clayLayers: .clayLayers
        case .clayStrips: .clayStrips
        case .inflate: .inflate
        case .grab, .push: .grab
        case .grabConnected: .grabConnected
        case .pull: .snakeHook
        case .crease: .crease
        case .groove: .groove
        case .chisel: .chisel
        case .rake: .rake
        case .opening: .opening
        case .smooth: .smooth
        case .flatten: .flatten
        case .polish: .polish
        case .trim: .trim
        case .pinch: .pinch
        case .texturing: .texturing
        case .horn: .horn
        case .spikes: .spikes
        }
    }

    public var title: String {
        switch self {
        case .moveBall: "Move"
        case .addClay: "Add Clay"
        case .clayLayers: "Clay Layers"
        case .clayStrips: "Clay Strips"
        case .grabConnected: "Grab Connected"
        case .sliceLasso: "Lasso Slice"
        case .sliceLine: "Line Slice"
        case .sliceCurve: "Curve Slice"
        default: rawValue.capitalized
        }
    }

    /// What its strength is called: how deep a texture is, how softly a lump
    /// of clay runs into what it is put on.
    public var strengthTitle: String { self == .texturing ? "Depth" : self == .addClay ? "Softness" : "Strength" }

    /// Draws a cut over the model instead of stroking it.
    public var slices: Bool { group == .slice }

    public var group: SculptGroup { SculptGroup.allCases.first { $0.tools.contains(self) } ?? .build }

    /// Its own letter; nil for one reached through its group.
    public var letter: Character? {
        switch self {
        case .balls: "b"
        case .moveBall: "v"
        case .push: "u"
        case .stretch: "w"
        case .addClay: "d"
        case .draw: "x"
        case .clay: "c"
        case .inflate: "i"
        case .grab: "g"
        case .pull: "k"
        case .smooth: "s"
        case .flatten: "t"
        case .pinch: "p"
        case .crease: "r"
        case .texturing: "e"
        case .mask: "m"
        case .sliceLasso: "l"
        case .insert: "a"
        case .clayLayers, .clayStrips, .grabConnected, .groove, .chisel, .rake, .opening, .polish, .trim, .sliceLine, .sliceCurve,
             .horn, .spikes, .regions: nil
        }
    }

    /// Whether a ring lies on the surface under the pointer while it is in
    /// hand.
    public var hasRing: Bool { brush != nil || self == .insert || self == .addClay }

    public var keyName: String? { letter.map { String($0).uppercased() } }

    public static func tool(forLetter letter: Character) -> SculptTool? {
        allCases.first { $0.letter.map(String.init) == letter.lowercased() }
    }

    /// The tooltip's second line.
    public var detail: String {
        switch self {
        case .balls: "Drag a ball to grow the next"
        case .moveBall: "Drag a ball and what grew from it"
        case .push: "Drag to press clay in. \u{2325} lifts it"
        case .stretch: "Taller, wider, thinner. \u{2325} both ways"
        case .addClay: "Press to put a lump on. Drag for bigger"
        case .draw: "Raises a smooth ridge. \u{2325} cuts in"
        case .clay: "Fills and joins. \u{2325} scrapes"
        case .clayLayers: "Slabs that stack. \u{2325} digs, \u{21E7} smooths"
        case .clayStrips: "Square strips with crisp edges. \u{2325} digs"
        case .inflate: "Swells. \u{2325} shrinks"
        case .grab: "Drag moves everything in the ring"
        case .grabConnected: "Moves one lip, not the other"
        case .pull: "Drag to pull clay out. \u{2325} presses in"
        case .crease: "Cuts a fine line. \u{2325} raises one"
        case .groove: "Cuts a channel. \u{2325} raises a rib"
        case .chisel: "Knocks out flat chips. \u{2325} adds"
        case .rake: "Scores fine lines"
        case .opening: "Circle the slit over an eye's ball"
        case .smooth: "Evens out bumps"
        case .flatten: "Levels the surface"
        case .polish: "Hard, smooth planes"
        case .trim: "Shaves off what stands up"
        case .pinch: "Sharpens a ridge"
        case .texturing: "Lays scales, bark, brick and more"
        case .horn: "Drag draws a horn out of the surface"
        case .spikes: "Teeth, claws or spines along a line"
        case .mask: "Covers what stays put. \u{2325} uncovers"
        case .regions: "Paint areas to hide, show or mask"
        case .insert: "Click to stand a part on the surface"
        case .sliceLasso: "Cuts away what you circle"
        case .sliceLine: "Cuts one side off flat. \u{21E7} level"
        case .sliceCurve: "Cuts one side off along a curve"
        }
    }
}

extension SculptTool {
    /// Pressed just inside the clay's outline, or just outside it, it takes
    /// the outline.
    public var takesOutline: Bool { self == .grab || self == .pull || self == .push || self == .addClay }

    /// What to do with it, said over the bar the first time it is taken up.
    public var firstWords: String? {
        switch self {
        case .balls: "Drag off a ball to grow more"
        case .moveBall: "Drag a ball to move it"
        case .push: "One dent, deeper as you drag"
        case .pull: "Drag the clay to pull it out"
        case .stretch: "Drag a handle, or the clay"
        case .addClay: "Adds a ball as big as you drag"
        case .smooth: "Rub the clay to smooth it"
        case .sliceLine: "Drag a line across the clay"
        case .sliceCurve: "Drag a curve across the clay"
        case .sliceLasso: "Drag round what is to go"
        default: nil
        }
    }

    /// Taken for a brush and rubbed along the clay, `points` across a ring
    /// `size` wide: the brush that does what was meant, said once. Push makes
    /// one dent however far it goes, and Add Clay one ball.
    public func meantWords(dragged points: Double, size: Double) -> String? {
        switch self {
        case .push where points > size * 1.2: "A channel? Groove, in Brushes"
        case .addClay where points >= SculptLump.shake: "Thin layer? Clay, in Brushes"
        default: nil
        }
    }

    /// What Option makes of it, said as the key goes down and once after its
    /// first stroke, for one that goes the other way round with it.
    public var turnedWords: String? {
        switch self {
        case .push: "\u{2325} drag lifts the clay"
        case .pull: "\u{2325} drag presses the clay in"
        default: nil
        }
    }
}

extension SculptTool {
    /// The words that take something up: every tool's own, then every
    /// texture's, four of which were brushes until 2026-12-24.
    public static let names = allCases.map(\.rawValue) + SculptTextureKind.allCases.map(\.rawValue)

    /// What `name` takes up: a tool, or Texturing with that texture in hand.
    public static func named(_ name: String) -> (tool: SculptTool, texture: SculptTextureKind?)? {
        if let tool = SculptTool(rawValue: name) { return (tool, nil) }
        return SculptTextureKind(rawValue: name).map { (.texturing, $0) }
    }
}

/// Brushes that do one kind of thing, a heading in the chooser.
public enum SculptGroup: String, CaseIterable, Codable, Hashable, Sendable {
    case balls, shape, build, move, carve, even, texture, mask, slice, stamp

    public var title: String { rawValue.capitalized }

    public var tools: [SculptTool] {
        switch self {
        case .balls: [.balls, .moveBall]
        case .shape: [.push, .stretch, .addClay]
        case .build: [.clayLayers, .clayStrips, .clay, .draw, .inflate, .horn, .spikes]
        case .move: [.grab, .grabConnected, .pull]
        case .carve: [.crease, .groove, .chisel, .rake, .opening]
        case .even: [.smooth, .flatten, .polish, .trim, .pinch]
        case .texture: [.texturing]
        case .mask: [.mask, .regions]
        case .slice: [.sliceLasso, .sliceLine, .sliceCurve]
        case .stamp: [.insert]
        }
    }

    /// The tool after `tool` in the group, round to the first again.
    public func next(after tool: SculptTool) -> SculptTool {
        guard let i = tools.firstIndex(of: tool) else { return tools[0] }
        return tools[(i + 1) % tools.count]
    }

    /// The chooser's rows: two groups to a row where they fit, eight brushes
    /// across, what builds first. Balls and Shape are not brushes, and stand
    /// on the bar.
    public static let chooserRows: [[SculptGroup]] = [[.build, .stamp], [.move, .carve], [.even, .slice], [.texture, .mask]]
    /// Every full row is this many brushes, so the arrow keys go straight up
    /// and down.
    public static let chooserColumns = 8

    /// How the keys walk it: "\u{21E7}X cycles".
    public var cycleLine: String? {
        guard tools.count > 1 || self == .texture, let key = tools.compactMap(\.keyName).first else { return nil }
        return "\u{21E7}\(key) cycles"
    }
}

/// A value only the brushes that lay skin or grow pieces have, shown in
/// Properties while one of them is in hand.
public enum SculptExtra: String, CaseIterable, Codable, Hashable, Sendable {
    /// How long one piece of a texture is, a spike is, and how far apart
    /// spikes stand: shares of the ring's width, so they zoom with it.
    case size, length, spacing
    /// How many times wider than usual a scale or a pebble is.
    case width
    /// Growth rings round a horn, lines cut along it, how much of a blade it
    /// is, how far the skin climbs its root, and how unlike each other things
    /// are.
    case rings, lines, flat, root, vary
    /// Laid across texture already there, 1, or round it, 0.
    case over
    /// How far a horn or spike swells out over the skin it leaves.
    case swell
    /// How far a pebble is drawn to a point, as a stud is.
    case point
    /// How far round an inserted part is turned, degrees, and how much of it
    /// is under the surface.
    case turn, sink

    /// The ones `tool` has; Texturing's go by the texture in hand, what only
    /// one of them has beside what all have.
    public static func of(_ tool: SculptTool, _ texture: SculptTextureChoice = .made(.scales)) -> [SculptExtra] {
        switch tool {
        case .texturing:
            switch texture {
            case .own: [.size, .vary]
            case .made(.scales): [.size, .width, .vary, .over]
            case .made(.pebbles): [.size, .width, .point, .flat, .lines, .vary, .over]
            case .made: [.size, .vary, .over]
            }
        case .opening: [.size]
        case .horn: [.root, .swell, .lines, .rings, .flat, .vary]
        case .spikes: [.length, .spacing, .root, .swell, .lines, .flat, .vary]
        case .insert: [.turn, .sink]
        default: []
        }
    }

    public func title(for tool: SculptTool) -> String {
        switch self {
        case .size: tool == .opening ? "Lid" : "Texture Size"
        case .length: "Length"
        case .spacing: "Spacing"
        case .width: "Width"
        case .rings: "Rings"
        case .lines: "Lines"
        case .flat: "Flatness"
        case .root: "Root"
        case .vary: "Variety"
        case .over: "On Top"
        case .swell: "Swell"
        case .point: "Point"
        case .turn: "Turn"
        case .sink: "Sink"
        }
    }

    public var range: ClosedRange<Double> {
        switch self {
        case .size: 0.03...1.5
        case .length: 0.3...8
        case .spacing: 0.5...5
        case .width: 0.5...4
        case .rings, .lines: 0...60
        case .flat, .root, .vary, .over, .swell, .point, .sink: 0...1
        case .turn: -180...180
        }
    }

    /// Its range with `texture` in hand: none is made smaller than its
    /// triangles can show, and a picture never wider than the ring.
    public func range(_ texture: SculptTextureChoice) -> ClosedRange<Double> {
        guard self == .size else { return range }
        return texture.leastSize...(texture.picture == nil ? range.upperBound : 1)
    }

    /// Whether the panel shows it as a percentage.
    public var isPercent: Bool { self != .rings && self != .lines && self != .turn }

    /// On or off.
    public var isSwitch: Bool { self == .over }

    public func standard(for tool: SculptTool, _ texture: SculptTextureChoice = .made(.scales)) -> Double {
        switch self {
        case .size: tool == .opening ? 0.1 : texture.kind.map { $0.size(radius: 0.5) } ?? 1
        case .length: 1.5
        case .spacing: 1.2
        case .width: 1
        case .rings: 0
        case .lines: tool == .horn ? 12 : 0
        case .flat, .over, .swell, .point, .turn: 0
        case .sink: 0.15
        case .root: SculptShape.root
        case .vary: tool == .spikes ? 0.25 : tool == .texturing && texture.kind == nil ? 0 : 0.5
        }
    }
}

/// What Texturing lays: one the app makes, or a picture of the person's own.
public enum SculptTextureChoice: Hashable, Codable, Sendable {
    case made(SculptTextureKind)
    case own(SculptTexture)

    public var title: String {
        switch self {
        case .made(let kind): kind.title
        case .own(let picture): picture.name
        }
    }

    public var kind: SculptTextureKind? { if case .made(let kind) = self { kind } else { nil } }
    public var picture: SculptTexture? { if case .own(let picture) = self { picture } else { nil } }

    /// The smallest one that still reads, a share of the ring's width.
    var leastSize: Double {
        switch self {
        case .own: 0.05
        // About fifteen triangles along it at the finest a hand is given.
        case .made(let kind): kind.wasBrush ? SculptExtra.size.range.lowerBound : kind.weave().fineness / 300
        }
    }
}

/// How a brush is set. Each brush keeps its own.
public struct SculptBrushSettings: Hashable, Codable, Sendable {
    /// The ring's width on the screen, in points: zoomed in, the same brush
    /// works finer.
    public var size: Double
    /// 0 to 1. Texturing's is how deep it is.
    public var strength: Double
    public var falloff: SculptFalloff
    /// What textures, horns and spikes are told besides.
    private var extras: [SculptExtra: Double] = [:]

    public init(size: Double = 40, strength: Double = 0.5, falloff: SculptFalloff = .smooth) {
        self.size = size
        self.strength = strength
        self.falloff = falloff
    }

    public static let sizes: ClosedRange<Double> = 4...600

    /// One of the values only some brushes have.
    public subscript(_ extra: SculptExtra) -> Double {
        get { extras[extra] ?? 0 }
        set { extras[extra] = min(max(newValue, extra.range.lowerBound), extra.range.upperBound) }
    }

    /// What a brush starts as: the ones that move the surface are wide, the
    /// ones that cut a line narrow.
    public static func standard(for tool: SculptTool, _ texture: SculptTextureChoice = .made(.scales)) -> SculptBrushSettings {
        var set = switch tool {
        case .grab, .grabConnected: SculptBrushSettings(size: 110, strength: 1)
        // Wide enough that the first drag on a new ball is seen across a room.
        case .pull: SculptBrushSettings(size: 110, strength: 1)
        case .push: SculptBrushSettings(size: 130, strength: 1)
        case .addClay: SculptBrushSettings(size: 110, strength: 0.5)
        case .smooth: SculptBrushSettings(size: 110, strength: 0.8)
        case .mask, .regions: SculptBrushSettings(size: 60, strength: 1)
        case .insert: SculptBrushSettings(size: 60, strength: 1)
        case .opening: SculptBrushSettings(size: 60, strength: 1)
        case .crease, .groove: SculptBrushSettings(size: 36, strength: 0.6)
        case .pinch: SculptBrushSettings(size: 40, strength: 0.6)
        case .texturing: SculptBrushSettings(size: 100, strength: 0.6)
        case .horn: SculptBrushSettings(size: 44, strength: 0.5)
        case .spikes: SculptBrushSettings(size: 20, strength: 0.5)
        // Clay is there after one stroke; Draw is a narrow ridge, not a swelling.
        case .clayLayers, .clayStrips: SculptBrushSettings(size: 60, strength: 0.6)
        // Gone over a few times it fills; any harder it stood up in horns.
        case .clay: SculptBrushSettings(size: 60, strength: 0.5)
        case .draw: SculptBrushSettings(size: 30, strength: 0.8)
        case .chisel, .rake, .polish, .trim: SculptBrushSettings(size: 60, strength: 0.5)
        case .balls, .moveBall, .stretch, .inflate, .flatten, .sliceLasso, .sliceLine, .sliceCurve: SculptBrushSettings()
        }
        // A picture stands up to its corners, which a fade would round off.
        set.falloff = tool == .texturing && texture.picture != nil ? .flat : tool.brush?.standardFalloff ?? .smooth
        for extra in SculptExtra.of(tool, texture) { set.extras[extra] = extra.standard(for: tool, texture) }
        return set
    }

    /// `[` and `]`: the picture's own steps, a point at a time when small
    /// and by a tenth when large.
    public mutating func grow(_ up: Bool) {
        let step = max(1, (size / 10).rounded())
        size = min(max(size + (up ? step : -step), Self.sizes.lowerBound), Self.sizes.upperBound)
    }
}

/// The sculpting tools as they are set now.
public struct SculptDesk: Hashable, Codable, Sendable {
    public var tool: SculptTool
    private var kept: [SculptTool: SculptBrushSettings]
    /// What Texturing lays.
    public var texture: SculptTextureChoice
    /// How each texture is set, by its name: a picture's are any picture's.
    private var textured: [String: SculptBrushSettings]
    /// How long a line the brush is towed on, 0 to 1 of twice its width.
    public var steady: Double
    /// The brush taken up when the skin is made.
    private var lastBrush: SculptTool
    /// The brush last used from each group, which its letter goes back to.
    private var worn: [SculptGroup: SculptTool]

    public init() {
        tool = .balls
        kept = [:]
        texture = .made(.scales)
        textured = [:]
        steady = 0
        lastBrush = .pull
        worn = [:]
    }

    /// The same with a picture of the person's own let go of: Texturing goes
    /// back to the texture it starts with.
    var withoutPictures: SculptDesk {
        guard texture.picture != nil else { return self }
        var desk = self
        desk.texture = SculptDesk().texture
        return desk
    }

    /// The tool last used from a group.
    public func worn(by group: SculptGroup) -> SculptTool { worn[group] ?? group.tools[0] }

    /// Shift and a letter: the next tool of that letter's group. From
    /// another group, the one last used from it first.
    public func cycled(forLetter letter: Character) -> SculptTool? {
        guard let group = SculptTool.tool(forLetter: letter)?.group else { return nil }
        return tool.group == group ? group.next(after: tool) : worn(by: group)
    }

    /// The tool in hand's settings.
    public var settings: SculptBrushSettings {
        get { settings(for: tool) }
        set {
            kept[tool] = newValue
            if tool == .texturing { textured[textureKey] = newValue }
        }
    }

    private var textureKey: String { texture.kind?.rawValue ?? "own" }

    /// Each texture keeps its own depth, size and variety; the ring is one,
    /// and stays as wide as it is when the texture changes.
    public func settings(for tool: SculptTool) -> SculptBrushSettings {
        guard tool == .texturing else { return kept[tool] ?? .standard(for: tool) }
        var set = textured[textureKey] ?? .standard(for: tool, texture)
        if let ring = kept[tool]?.size { set.size = ring }
        return set
    }

    /// The values only what is in hand has.
    public var extras: [SculptExtra] { SculptExtra.of(tool, texture) }

    /// Shift and its letter with Texturing in hand: the next texture.
    public mutating func nextTexture() {
        let all = SculptTextureKind.allCases
        texture = .made(texture.kind.flatMap(all.firstIndex(of:)).map { all[($0 + 1) % all.count] } ?? all[0])
    }

    /// What is in hand, in a few words: the texture with Texturing.
    public var title: String { tool == .texturing ? texture.title : tool.title }

    public mutating func take(_ next: SculptTool) {
        tool = next
        worn[next.group] = next
        if next.brush != nil { lastBrush = next }
    }

    /// Turn into Clay: the balls put down, the last brush used taken up.
    public mutating func takeBrush() { tool = lastBrush }

    /// Which way a press with the tool in hand carries the clay it holds.
    public func way(shift: Bool = false, option: Bool = false) -> SculptCarry.Way {
        guard !shift else { return .across }
        return switch tool {
        case .pull: option ? .into : .out
        case .push: option ? .raise : .into
        default: .across
        }
    }

    /// Which brush a press lays: Shift smooths with any brush in hand.
    public func brush(shift: Bool) -> SculptTool? {
        guard tool.brush != nil else { return nil }
        return shift ? .smooth : tool
    }

    /// The stroke a press at `metresPerPoint` begins. Shift smooths at the
    /// hand's own size with Smooth's strength; Option turns the brush round.
    /// Its triangles are an eighth of its radius or finer
    /// (`SculptBrush.fineness`), never coarser than the sculpt's own
    /// `detail`: a smaller brush cuts finer. `across` is the sculpt's middle
    /// when what is done on one side is done on the other.
    public func stroke(metresPerPoint: Double, detail: Double? = nil, across: SculptMiddle? = nil, shift: Bool = false, option: Bool = false) -> SculptStroke? {
        guard let laid = brush(shift: shift), var brush = laid.brush else { return nil }
        // Pull turned round presses in, as wide as it pulls.
        let isCarried = way(shift: shift, option: option) != .across
        if way(shift: shift, option: option) == .into { brush = .grab }
        let own = settings, with = settings(for: laid)
        let radius = max(own.size / 2 * metresPerPoint, 1e-5)
        // A picture of one's own is pressed up out of the surface.
        let picture = laid == .texturing ? texture.picture : nil
        if picture != nil { brush = .draw }
        var stroke = SculptStroke(brush: brush, path: [], radius: radius, strength: with.strength, invert: option && !isCarried, falloff: with.falloff,
                                  symmetry: across == nil ? [] : .x)
        stroke.middle = across
        if laid == .texturing { (stroke.shape.kind, stroke.shape.texture) = (texture.kind, picture) }
        for extra in SculptExtra.of(laid, texture) {
            let range = laid == .texturing ? extra.range(texture) : extra.range, v = min(max(with[extra], range.lowerBound), range.upperBound)
            switch extra {
            case .size where picture != nil:
                // As deep for its size as any other texture.
                stroke.shape.textureSize = v
                stroke.strength *= v
            case .size: stroke.shape.size = v * radius * 2
            case .length: stroke.shape.length = v * radius * 2
            case .spacing: stroke.shape.spacing = v * radius * 2
            case .width: stroke.shape.wide = v
            case .rings: stroke.shape.ridges = Int(v.rounded())
            case .lines: stroke.shape.flutes = Int(v.rounded())
            case .flat: stroke.shape.flat = v
            case .root: stroke.shape.root = v
            case .vary: stroke.shape.vary = v
            case .over: stroke.shape.over = v > 0.5
            case .swell: stroke.shape.swell = v
            case .point: stroke.shape.point = v
            case .turn, .sink: break
            }
        }
        // A texture is as fine as what it is made of, whatever the brush, as
        // far as a hand can be kept up with.
        if let kind = stroke.texturing, !kind.wasBrush {
            stroke.detail = max(stroke.target(detail: detail), radius / 60)
        } else {
            stroke.detail = brush.isSkin || brush.grows ? stroke.target(detail: detail) : min(detail ?? .infinity, radius / brush.fineness, stroke.textureTarget ?? .infinity)
        }
        return stroke
    }

    /// The line the brush is towed on, metres.
    public func line(radius: Double) -> Double { steady * radius * 4 }
}

extension ModelerCamera {
    /// How many metres one point on the screen is at `point`, in a view
    /// `height` points tall.
    public func metresPerPoint(at point: Vec3, height: Double) -> Double {
        guard height > 0 else { return 0 }
        let deep = parallel ? distance : max((point - eye).dot(forward), 1e-6)
        return halfHeightAtTarget / max(distance, 1e-9) * deep * 2 / height
    }
}
