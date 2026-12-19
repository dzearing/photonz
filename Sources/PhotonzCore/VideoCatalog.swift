import Foundation

// The Library's Catalog pivot in a video (task
// `in-a-video-the-library-is-a-catalog-of-things-bu`, mock
// `docs/design/mocks/pages/video-library.html`).
//
// The user, 2026-10-17: "It should be a catalog that is easy to find things
// which can apply to videos ... title page, name plates, animated charts".
// So everything made for video is filed under what it IS, each kind a chip
// with its count, and the shelf shows one kind (or all of them, a group each).
// Components are built for mockups: they sit behind the Built for video
// filter, which is on until a person turns it off.
//
// Pure list policy, like `LibrarySearch`: what a tile draws and what a double
// click does are the app's business.

/// A kind of thing in the catalog, in the order the chips are drawn.
public enum VideoCatalogCategory: String, CaseIterable, Hashable, Codable, Sendable {
    case titlePages
    case nameCards
    /// The charts (`AnimatedChart.swift`): bars, a line, a donut, a big
    /// number and a comparison, each building in.
    case animatedCharts
    case callouts
    case backgrounds
    case transitions
    /// Music made for this edit by the music model (`MusicModelPlan`), with
    /// Make Music first: the Library's Music shelf.
    case music
    /// The pictures this document holds: a logo, a product shot.
    case logos
    case endCards
    /// The UI components a mockup is built from. Not made for video.
    case components

    /// The chip's name.
    public var title: String {
        switch self {
        case .titlePages: "Title Pages"
        case .nameCards: "Name Cards"
        case .animatedCharts: "Animated Charts"
        case .callouts: "Callouts"
        case .backgrounds: "Backgrounds"
        case .transitions: "Transitions"
        case .music: "Music"
        case .logos: "Logos & Brand"
        case .endCards: "End Cards"
        case .components: "Components"
        }
    }

    /// One of them, named in the singular: an item's detail line, and what
    /// search reads as its kind.
    public var singular: String {
        switch self {
        case .titlePages: "Title Page"
        case .nameCards: "Name Card"
        case .animatedCharts: "Chart"
        case .callouts: "Callout"
        case .backgrounds: "Background"
        case .transitions: "Transition"
        case .music: "Music"
        case .logos: "Picture"
        case .endCards: "End Card"
        case .components: "Component"
        }
    }

    /// The quiet word after a group's header, for the one kind that is not
    /// made for video.
    public var note: String? {
        self == .components ? "for mockups" : nil
    }

    /// Whether this kind was made and animated for video, which is what the
    /// Built for video filter keeps.
    public var isBuiltForVideo: Bool { self != .components }
}

/// A take of music made for the open edit, as the Music shelf shows it: the
/// words it was asked for, how long it is, and its tempo when it was heard.
public struct VideoCatalogMusicTake: Hashable, Sendable {
    public let words: String
    public let seconds: Double
    public let bpm: Double?

    public init(words: String, seconds: Double, bpm: Double?) {
        self.words = words
        self.seconds = seconds
        self.bpm = bpm
    }
}

/// A ready made music preset as the Music shelf shows it: its genre's name
/// and its tempo (nil for held tones with no beat).
public struct VideoCatalogMusicPreset: Hashable, Sendable {
    public let id: String
    public let name: String
    public let bpm: Double?

    public init(id: String, name: String, bpm: Double?) {
        self.id = id
        self.name = name
        self.bpm = bpm
    }
}

/// One tile in the catalog: the entry the shelf captions and searches, and
/// the kind it is filed under.
public struct VideoCatalogItem: Identifiable, Hashable, Sendable {
    public let entry: LibraryEntry
    public let category: VideoCatalogCategory
    /// The header it sits under within its kind, where that is not the kind's
    /// own: the title pages the calm set replaced, under More Styles (task
    /// `title-pages-that-look-like-apple-designed-them`). Nil for the kind's.
    public let section: String?

    public init(entry: LibraryEntry, category: VideoCatalogCategory, section: String? = nil) {
        self.entry = entry
        self.category = category
        self.section = section
    }

    public var id: String { entry.id }
    public var builtForVideo: Bool { category.isBuiltForVideo }
}

/// The tiles under one header.
public struct VideoCatalogGroup: Hashable, Sendable {
    public let category: VideoCatalogCategory
    public let items: [VideoCatalogItem]
    /// What the header says: the kind's name, or the section's.
    public let title: String

    public init(category: VideoCatalogCategory, items: [VideoCatalogItem], title: String? = nil) {
        self.category = category
        self.items = items
        self.title = title ?? category.title
    }

    /// The header the title pages the calm set replaced sit under, on the
    /// shelf and in the Insert menus.
    public static let moreStyles = "More Styles"
}

/// Everything the catalog holds for one document.
public struct VideoCatalog: Hashable, Sendable {
    public let items: [VideoCatalogItem]

    public init(items: [VideoCatalogItem]) {
        self.items = items
    }

    // MARK: Ids

    private static let backgroundPrefix = "catalog.background."
    private static let transitionPrefix = "catalog.transition."
    private static let musicTakePrefix = "catalog.music.take."
    private static let musicPresetPrefix = "catalog.music.preset."

    /// The header the ready made music sits under on the Music shelf.
    public static let musicPresetsHeader = "Presets"

    /// The tile of the music preset `id`.
    public static func musicPresetID(_ id: String) -> String { musicPresetPrefix + id }

    /// The music preset a tile id names, nil for any other tile.
    public static func musicPreset(id: String) -> String? {
        guard id.hasPrefix(musicPresetPrefix) else { return nil }
        return String(id.dropFirst(musicPresetPrefix.count))
    }

    /// A preset's line under its name: "Preset · 110 BPM", or "Preset · Even"
    /// for held tones with no beat.
    public static func musicPresetEntryDetail(bpm: Double?) -> String {
        guard let bpm else { return "Preset · Even" }
        return "Preset · \(Int(bpm.rounded())) BPM"
    }

    /// The Music shelf's first tile, which opens Make Music.
    public static let makeMusicID = "catalog.music.make"
    /// What the Make Music tile says under its name.
    public static let makeMusicDetail = "Words or a mood"

    /// The tile of take `index` (from 0) made for this edit.
    public static func musicTakeID(_ index: Int) -> String { musicTakePrefix + String(index) }

    /// The take a tile id names, nil for any other tile.
    public static func musicTake(id: String) -> Int? {
        guard id.hasPrefix(musicTakePrefix) else { return nil }
        return Int(id.dropFirst(musicTakePrefix.count))
    }

    /// A take's line under its words: "Take 2 · 0:30".
    public static func musicTakeEntryDetail(index: Int, seconds: Double) -> String {
        let whole = max(0, Int(seconds.rounded()))
        return "Take \(index + 1) · \(whole / 60):" + String(format: "%02d", whole % 60)
    }

    /// A background's tile id. Never a bare UUID, so it can never be read as
    /// a picture's or a component's.
    public static func backgroundID(_ look: LiveLook) -> String { backgroundPrefix + look.rawValue }
    public static func transitionID(_ kind: ClipTransitionKind) -> String { transitionPrefix + kind.rawValue }

    /// The moving look a tile id names, nil for any other tile.
    public static func background(id: String) -> LiveLook? {
        guard id.hasPrefix(backgroundPrefix) else { return nil }
        return LiveLook(rawValue: String(id.dropFirst(backgroundPrefix.count)))
    }

    public static func transition(id: String) -> ClipTransitionKind? {
        guard id.hasPrefix(transitionPrefix) else { return nil }
        return ClipTransitionKind(rawValue: String(id.dropFirst(transitionPrefix.count)))
    }

    // MARK: Filling it

    /// The catalog for a document: its titles split into pages and name
    /// cards (keeping their shelf ids, so a pick or a drag means what it
    /// always meant), the moving backgrounds, the transitions, the pictures
    /// it holds, and the components it could take.
    public static func assemble(titles: [TitlePreset], backgrounds: [LiveLook],
                                transitions: [ClipTransitionKind], pictures: [LibraryEntry],
                                components: [LibraryEntry],
                                music: [VideoCatalogMusicTake]? = nil,
                                musicPresets: [VideoCatalogMusicPreset] = []) -> VideoCatalog {
        func item(_ id: String, _ name: String, _ detail: String, _ category: VideoCatalogCategory,
                  section: String? = nil) -> VideoCatalogItem {
            VideoCatalogItem(entry: LibraryEntry(id: id, scope: .catalog, name: name, detail: detail),
                             category: category, section: section)
        }
        var items: [VideoCatalogItem] = []
        for preset in titles {
            let category: VideoCatalogCategory = switch preset.kind {
            case .nameCard: .nameCards
            case .chart: .animatedCharts
            case .titlePage: .titlePages
            }
            items.append(item(preset.id, preset.name, preset.entry.detail, category,
                              section: preset.isMoreStyle ? VideoCatalogGroup.moreStyles : nil))
        }
        items += backgrounds.map { item(backgroundID($0), $0.title, VideoCatalogCategory.backgrounds.singular,
                                        .backgrounds) }
        items += transitions.map { item(transitionID($0), $0.title, VideoCatalogCategory.transitions.singular,
                                        .transitions) }
        if let music {
            items.append(item(makeMusicID, "Make Music", makeMusicDetail, .music))
            items += music.enumerated().map { index, take in
                item(musicTakeID(index), take.words, musicTakeEntryDetail(index: index, seconds: take.seconds), .music)
            }
            items += musicPresets.map {
                item(musicPresetID($0.id), $0.name, musicPresetEntryDetail(bpm: $0.bpm), .music, section: musicPresetsHeader)
            }
        }
        items += pictures.map { item($0.id, $0.name, VideoCatalogCategory.logos.singular, .logos) }
        items += components.map { item($0.id, $0.name, VideoCatalogCategory.components.singular, .components) }
        return VideoCatalog(items: items)
    }

    // MARK: Reading it

    /// The items a search and the filter keep, across every category. Search
    /// reads the name, the detail line and the kind's own names, so "name
    /// card" finds every name card and "transition" every transition. A
    /// mood's word ("fun") finds the music presets with that mood.
    private func kept(query: String, builtForVideoOnly: Bool) -> [VideoCatalogItem] {
        let moody = MusicGenre.ofMood(query)
        return items.filter { item in
            guard !builtForVideoOnly || item.builtForVideo else { return false }
            if let preset = Self.musicPreset(id: item.id), moody.contains(preset) { return true }
            return LibrarySearch.matches(
                name: "\(item.entry.name) \(item.entry.detail) \(item.category.title) \(item.category.singular)",
                query: query)
        }
    }

    /// The chips: every kind with something in it, and how many, in order.
    /// While a search is typed the counts are what it found.
    public func categories(builtForVideoOnly: Bool, query: String = "")
        -> [(category: VideoCatalogCategory, count: Int)] {
        let kept = kept(query: query, builtForVideoOnly: builtForVideoOnly)
        return VideoCatalogCategory.allCases.compactMap { category in
            let count = kept.count { $0.category == category }
            return count > 0 ? (category, count) : nil
        }
    }

    /// What the shelf draws: one group per kind with something to show. A
    /// picked category narrows it to that kind; a search runs across every
    /// kind whatever is picked, because a person typing a name does not know
    /// (or care) which chip it lives under.
    public func groups(category: VideoCatalogCategory?, query: String,
                       builtForVideoOnly: Bool) -> [VideoCatalogGroup] {
        let searching = !LibrarySearch.normalized(query).isEmpty
        let kept = kept(query: query, builtForVideoOnly: builtForVideoOnly)
        return VideoCatalogCategory.allCases.flatMap { kind -> [VideoCatalogGroup] in
            if !searching, let category, category != kind { return [] }
            let inKind = kept.filter { $0.category == kind }
            let own = VideoCatalogGroup(category: kind, items: inKind.filter { $0.section == nil })
            let sections = Self.sections(of: inKind).map { VideoCatalogGroup(category: kind, items: $0.1, title: $0.0) }
            return ([own] + sections).filter { !$0.items.isEmpty }
        }
    }

    /// A kind's items that sit under a header of their own, a group per
    /// header in the order they first appear.
    private static func sections(of items: [VideoCatalogItem]) -> [(String, [VideoCatalogItem])] {
        var order: [String] = []
        var held: [String: [VideoCatalogItem]] = [:]
        for item in items {
            guard let section = item.section else { continue }
            if held[section] == nil { order.append(section) }
            held[section, default: []].append(item)
        }
        return order.map { ($0, held[$0] ?? []) }
    }

    /// The category to open on, from the one remembered: it stands while it
    /// still has a chip, otherwise the shelf opens on All (nil).
    public static func resolvedCategory(_ stored: String?,
                                        shown: [VideoCatalogCategory]) -> VideoCatalogCategory? {
        guard let stored, let category = VideoCatalogCategory(rawValue: stored),
              shown.contains(category) else { return nil }
        return category
    }
}

// MARK: - A moving background off the catalog

extension VideoCatalog {
    /// How long a background runs when it lands: a still's five seconds,
    /// Premiere's default for a generator as for a picture.
    public static let backgroundLengthMS = PictureClip.lengthMS

    /// The colours each look is offered in: the curated title themes taken in
    /// turn, so ten tiles never read as one tile ten times.
    public static func backgroundTheme(_ look: LiveLook) -> TitleTheme {
        let themes = TitleTheme.curated
        let index = LiveLook.allCases.firstIndex(of: look) ?? 0
        return themes[index % max(1, themes.count)]
    }

    /// The paint a background tile plays and a landed background wears.
    public static func backgroundPaint(_ look: LiveLook) -> Paint {
        let theme = backgroundTheme(look)
        return Paint(hex: theme.ground, kind: .live, stops: theme.liveStops, live: LiveBackdrop(look: look))
    }
}

extension PhotonzDocument {

    /// Where a background lands: as a picture does, laid over what is there
    /// on a free track or a new one called Gfx, never cutting a clip.
    public func backgroundLanding(atMS ms: Int, over pointed: TrackDrop?) -> ClipLanding {
        titleLanding(lengthMS: VideoCatalog.backgroundLengthMS, atMS: ms, over: pointed,
                     newTrackNamed: DocumentTrack.graphicsTrackName)
    }

    /// A moving background, the whole frame, where `landing` says: one
    /// ordinary filled rectangle wearing the look, so everything a shape takes
    /// (a fade, keys, a title over it) it takes. Nil, and nothing changed,
    /// where the landing is refused.
    @discardableResult
    public mutating func landBackground(_ look: LiveLook, at landing: ClipLanding) -> UUID? {
        let start = max(0, landing.startMS)
        var layer = TitlePen(canvas: canvasSize).fullFrame(VideoCatalog.backgroundPaint(look))
        layer.name = look.title
        layer.time = LayerTime(inMS: start, outMS: start + max(LayerTime.shortestMS, landing.lengthMS))
        return land(layer, at: landing)
    }
}
