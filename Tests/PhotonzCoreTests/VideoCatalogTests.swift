import Foundation
import PhotonzCore
import Testing

@Suite("Video catalog")
struct VideoCatalogTests {

    private func picture(_ name: String) -> LibraryEntry {
        LibraryEntry(id: UUID().uuidString, scope: .media, name: name, detail: "1 layer")
    }

    private func component(_ name: String) -> LibraryEntry {
        LibraryEntry(id: UUID().uuidString, scope: .components, name: name, detail: "Starter")
    }

    private var everything: VideoCatalog {
        VideoCatalog.assemble(titles: TitlePreset.shelf(saved: []),
                              backgrounds: LiveLook.allCases,
                              transitions: ClipTransitionKind.allCases,
                              pictures: [picture("Logo")],
                              components: [component("Badge"), component("Button")])
    }

    // MARK: Which pivots a document gets

    @Test func aVideoGetsMediaAndTheCatalogOnly() {
        #expect(LibraryScope.scopes(hasTime: true) == [.media, .catalog])
        #expect(!LibraryScope.scopes(hasTime: true).contains(.styles))
        #expect(!LibraryScope.scopes(hasTime: true).contains(.systems))
    }

    @Test func aPictureKeepsItsFourPivotsAndNoCatalog() {
        #expect(LibraryScope.scopes(hasTime: false) == [.media, .components, .styles, .systems])
    }

    @Test func aStoredPivotTheDocumentDoesNotOfferFallsToTheNearestOne() {
        // A shelf left on Components or Styles in a picture opens a video on
        // its catalog, and the catalog left behind opens a picture on
        // Components: the nearest thing to what was being browsed.
        #expect(LibraryScope.resolved(.components, hasTime: true) == .catalog)
        #expect(LibraryScope.resolved(.styles, hasTime: true) == .catalog)
        #expect(LibraryScope.resolved(.systems, hasTime: true) == .catalog)
        #expect(LibraryScope.resolved(.media, hasTime: true) == .media)
        #expect(LibraryScope.resolved(.catalog, hasTime: false) == .components)
        #expect(LibraryScope.resolved(.styles, hasTime: false) == .styles)
    }

    @Test func theCatalogPivotHasShortHumanCopy() {
        #expect(LibraryScope.catalog.segmentTitle.count <= 8)
        #expect(LibraryScope.catalog.title == "Catalog")
        #expect(!LibraryScope.catalog.emptyMessage.contains("\u{2014}"))
    }

    // MARK: Every item is filed under its kind

    @Test func titlesSplitIntoTitlePagesAndNameCards() {
        let catalog = everything
        let pages = catalog.items.filter { $0.category == .titlePages }
        let cards = catalog.items.filter { $0.category == .nameCards }
        #expect(pages.count == BuiltInTitle.presets(of: .titlePage).count)
        #expect(cards.count == BuiltInTitle.presets(of: .nameCard).count)
        // A title keeps its shelf id, so picking it opens the same section and
        // a drag carries the same preset as before.
        #expect(pages.first?.id == TitlePreset.builtIn(.keynoteSection).id)
    }

    @Test func backgroundsTransitionsAndPicturesHaveTheirOwnCategories() {
        let catalog = everything
        #expect(catalog.items.filter { $0.category == .backgrounds }.count == LiveLook.allCases.count)
        #expect(catalog.items.filter { $0.category == .transitions }.count == ClipTransitionKind.allCases.count)
        #expect(catalog.items.filter { $0.category == .logos }.map(\.entry.name) == ["Logo"])
    }

    @Test func everyItemButAComponentIsBuiltForVideo() {
        for item in everything.items {
            #expect(item.builtForVideo == (item.category != .components), "\(item.entry.name)")
        }
    }

    @Test func itemsCarryTheirKindAsTheirDetail() {
        let cube = everything.items.first { $0.id == VideoCatalog.transitionID(.cube) }
        #expect(cube?.entry.name == "Cube")
        #expect(cube?.entry.detail == "Transition")
        let aurora = everything.items.first { $0.id == VideoCatalog.backgroundID(.aurora) }
        #expect(aurora?.entry.detail == "Background")
        #expect(VideoCatalog.transition(id: VideoCatalog.transitionID(.cube)) == .cube)
        #expect(VideoCatalog.background(id: VideoCatalog.backgroundID(.aurora)) == .aurora)
        #expect(VideoCatalog.background(id: "title.builtIn.keynote") == nil)
    }

    // MARK: Categories and counts

    @Test func onlyCategoriesWithSomethingInThemAreShown() {
        let counts = everything.categories(builtForVideoOnly: true)
        #expect(counts.map(\.category) == [.titlePages, .nameCards, .animatedCharts, .backgrounds, .transitions,
                                             .logos])
        #expect(counts.first { $0.category == .backgrounds }?.count == LiveLook.allCases.count)
        #expect(counts.first { $0.category == .animatedCharts }?.count == ChartKind.allCases.count)
        // Nothing ships under these yet, so they are not chips to click into
        // an empty shelf.
        #expect(!counts.contains { $0.category == .endCards })
    }

    @Test func componentsAppearOnlyWithBuiltForVideoOff() {
        let on = everything.categories(builtForVideoOnly: true)
        let off = everything.categories(builtForVideoOnly: false)
        #expect(!on.contains { $0.category == .components })
        #expect(off.last?.category == .components)
        #expect(off.last?.count == 2)
        #expect(VideoCatalogCategory.components.title == "Components")
        #expect(VideoCatalogCategory.components.note == "for mockups")
    }

    @Test func aDocumentWithNoPicturesHasNoLogoCategory() {
        let catalog = VideoCatalog.assemble(titles: TitlePreset.shelf(saved: []), backgrounds: [],
                                            transitions: [], pictures: [], components: [])
        #expect(catalog.categories(builtForVideoOnly: true).map(\.category) == [.titlePages, .nameCards,
                                                                               .animatedCharts])
    }

    // MARK: What the shelf shows

    @Test func allShowsEveryCategoryInItsOwnGroup() {
        let groups = everything.groups(category: nil, query: "", builtForVideoOnly: true)
        // The title pages the calm set replaced sit under a header of their
        // own, More Styles, still filed as title pages.
        #expect(groups.map(\.category) == [.titlePages, .titlePages, .nameCards, .animatedCharts, .backgrounds,
                                            .transitions, .logos])
        #expect(groups.map(\.title).prefix(3) == ["Title Pages", "More Styles", "Name Cards"])
    }

    @Test func aCategoryShowsOnlyItsOwnItems() {
        let groups = everything.groups(category: .nameCards, query: "", builtForVideoOnly: true)
        #expect(groups.map(\.category) == [.nameCards])
        #expect(groups.first?.items.allSatisfy { $0.category == .nameCards } == true)
    }

    @Test func aHiddenCategoryShowsNothingRatherThanComponentsWithTheFilterOn() {
        #expect(everything.groups(category: .components, query: "", builtForVideoOnly: true).isEmpty)
        #expect(everything.groups(category: .components, query: "", builtForVideoOnly: false).count == 1)
    }

    @Test func searchRunsAcrossEveryCategoryWhateverIsPicked() {
        let groups = everything.groups(category: .titlePages, query: "light", builtForVideoOnly: true)
        let names = groups.flatMap(\.items).map(\.entry.name)
        // Light Leak is a title page, Light Rays and Light Leaks are backgrounds,
        // and Light leak and Light sweep are transitions.
        #expect(names.contains("Light Leak"))
        #expect(names.contains("Light Rays"))
        #expect(Set(groups.map(\.category)) == [.titlePages, .backgrounds, .transitions])
    }

    @Test func searchFindsItemsByTheirKind() {
        let groups = everything.groups(category: nil, query: "transition", builtForVideoOnly: true)
        #expect(groups.map(\.category) == [.transitions])
        #expect(groups.first?.items.count == ClipTransitionKind.allCases.count)
        let cards = everything.groups(category: nil, query: "name card", builtForVideoOnly: true)
        #expect(cards.map(\.category) == [.nameCards])
    }

    @Test func searchCountsAreWhatTheSearchFound() {
        let counts = everything.categories(builtForVideoOnly: true, query: "cube")
        #expect(counts.map(\.category) == [.transitions])
        #expect(counts.first?.count == 1)
    }

    @Test func searchLeavesComponentsOutWhileTheFilterIsOn() {
        #expect(everything.groups(category: nil, query: "badge", builtForVideoOnly: true).isEmpty)
        #expect(everything.groups(category: nil, query: "badge", builtForVideoOnly: false)
            .map(\.category) == [.components])
    }

    // MARK: The remembered category

    @Test func aRememberedCategoryStandsWhileItHasItems() {
        let shown = everything.categories(builtForVideoOnly: true).map(\.category)
        #expect(VideoCatalog.resolvedCategory("nameCards", shown: shown) == .nameCards)
        // Gone (components with the filter back on, or a typo): All.
        #expect(VideoCatalog.resolvedCategory("components", shown: shown) == nil)
        #expect(VideoCatalog.resolvedCategory("", shown: shown) == nil)
        #expect(VideoCatalog.resolvedCategory("nope", shown: shown) == nil)
    }

    @Test func categoryNamesAreShortEnoughForAChip() {
        for category in VideoCatalogCategory.allCases {
            #expect(category.title.count <= 16, "\(category.title)")
            #expect(!category.title.contains("\u{2014}"))
        }
    }

    // MARK: A background off the catalog

    @Test func aBackgroundLandsFullFrameOnAGfxTrackForFiveSeconds() throws {
        var document = PhotonzDocument(canvasSize: CGSize(width: 1920, height: 1080), layers: [])
        document.durationMS = 8_000
        let landing = document.backgroundLanding(atMS: 2_000, over: nil)
        #expect(landing.trackName == "Gfx")
        #expect(landing.lengthMS == VideoCatalog.backgroundLengthMS)
        let landed = document.landBackground(.aurora, at: landing)
        let id = try #require(landed)
        let layer = try #require(document.layer(id: id))
        #expect(layer.name == "Aurora")
        #expect(layer.time?.inMS == 2_000)
        #expect(layer.time?.outMS == 7_000)
        #expect(layer.frame == CGRect(x: 0, y: 0, width: 1920, height: 1080))
        guard case .annotation(let content) = layer.content else {
            Issue.record("a background is a filled rectangle")
            return
        }
        #expect(content.fill?.kind == .live)
        #expect(content.fill?.live?.look == .aurora)
        #expect(document.trackID(ofClip: id) != nil)
    }

    @Test func everyBackgroundHasItsOwnColours() {
        // Ten tiles in one palette read as one tile ten times.
        let grounds = Set(LiveLook.allCases.map { VideoCatalog.backgroundPaint($0).stops.map(\.hex) })
        #expect(grounds.count > 1)
        for look in LiveLook.allCases {
            #expect(VideoCatalog.backgroundPaint(look).live?.look == look)
        }
    }
}

@Suite("Video catalog: the Music shelf")
struct VideoCatalogMusicTests {

    private func catalog(_ music: [VideoCatalogMusicTake]?) -> VideoCatalog {
        VideoCatalog.assemble(titles: [], backgrounds: [], transitions: [], pictures: [], components: [],
                              music: music)
    }

    @Test("without Make Music in the release there is no Music kind at all")
    func absentWithoutTheCommand() {
        #expect(catalog(nil).items.isEmpty)
        #expect(!catalog(nil).categories(builtForVideoOnly: true).contains { $0.category == .music })
    }

    @Test("Music holds Make Music first, then every take made for this edit in order")
    func makeFirstThenTakes() throws {
        let made = catalog([
            VideoCatalogMusicTake(words: "Calm and premium", seconds: 30, bpm: 92),
            VideoCatalogMusicTake(words: "Calm and premium", seconds: 30, bpm: nil),
            VideoCatalogMusicTake(words: "Playful", seconds: 61.6, bpm: 120),
        ])
        let music = made.items.filter { $0.category == .music }
        #expect(music.map(\.id) == [VideoCatalog.makeMusicID, VideoCatalog.musicTakeID(0),
                                    VideoCatalog.musicTakeID(1), VideoCatalog.musicTakeID(2)])
        #expect(music[0].entry.name == "Make Music")
        #expect(music[1].entry.name == "Calm and premium")
        #expect(music[1].entry.detail == "Take 1 · 0:30")
        #expect(music[3].entry.detail == "Take 3 · 1:02")
        #expect(VideoCatalog.musicTake(id: music[2].id) == 1)
        #expect(VideoCatalog.musicTake(id: VideoCatalog.makeMusicID) == nil)
        #expect(VideoCatalog.musicTake(id: VideoCatalog.backgroundID(.aurora)) == nil)
        #expect(VideoCatalogCategory.music.isBuiltForVideo)
        // With nothing made yet, the shelf still offers to make some.
        #expect(catalog([]).items.map(\.id) == [VideoCatalog.makeMusicID])
    }

    @Test("a search finds a take by the words it was asked for, and the kind by its name")
    func searchReadsTheWords() {
        let made = catalog([VideoCatalogMusicTake(words: "Tense reveal", seconds: 30, bpm: nil),
                            VideoCatalogMusicTake(words: "Playful", seconds: 30, bpm: nil)])
        let tense = made.groups(category: nil, query: "tense", builtForVideoOnly: true)
        #expect(tense.flatMap(\.items).map(\.id) == [VideoCatalog.musicTakeID(0)])
        let all = made.groups(category: nil, query: "music", builtForVideoOnly: true)
        #expect(all.flatMap(\.items).count == 3)
    }

    @Test("the ready made presets sit under their own Presets header after the takes")
    func presetsUnderTheirOwnHeader() throws {
        let presets = [VideoCatalogMusicPreset(id: "epic", name: "Epic", bpm: 110),
                       VideoCatalogMusicPreset(id: "ambient", name: "Ambient", bpm: nil)]
        let made = VideoCatalog.assemble(titles: [], backgrounds: [], transitions: [], pictures: [], components: [],
                                         music: [VideoCatalogMusicTake(words: "Calm", seconds: 30, bpm: nil)],
                                         musicPresets: presets)
        let music = made.items.filter { $0.category == .music }
        #expect(music.map(\.id) == [VideoCatalog.makeMusicID, VideoCatalog.musicTakeID(0),
                                    VideoCatalog.musicPresetID("epic"), VideoCatalog.musicPresetID("ambient")])
        #expect(music[2].entry.name == "Epic")
        #expect(music[2].entry.detail == "Preset · 110 BPM")
        #expect(music[3].entry.detail == "Preset · Even")
        #expect(VideoCatalog.musicPreset(id: music[2].id) == "epic")
        #expect(VideoCatalog.musicPreset(id: VideoCatalog.musicTakeID(0)) == nil)
        #expect(VideoCatalog.musicTake(id: music[2].id) == nil)
        let groups = made.groups(category: .music, query: "", builtForVideoOnly: true)
        #expect(groups.map(\.title) == ["Music", VideoCatalog.musicPresetsHeader])
        #expect(groups[1].items.count == 2)
        // A search for the genre finds its preset.
        #expect(made.groups(category: nil, query: "ambient", builtForVideoOnly: true).flatMap(\.items).map(\.id)
                == [VideoCatalog.musicPresetID("ambient")])
        // A mood's word finds the cues with that mood, never the retired Fun.
        let moody = VideoCatalog.assemble(
            titles: [], backgrounds: [], transitions: [], pictures: [], components: [],
            music: [], musicPresets: presets + [VideoCatalogMusicPreset(id: "dance", name: "Dance", bpm: 124)])
        for mood in ["fun", "Playful"] {
            #expect(moody.groups(category: nil, query: mood, builtForVideoOnly: true).flatMap(\.items).map(\.id)
                    == [VideoCatalog.musicPresetID("dance")], "\(mood)")
        }
        for item in music { #expect(item.entry.detail.count <= 30) }
    }

    @Test("the chip and tile copy stay inside the chrome budget, with no em dash")
    func copyIsShort() {
        #expect(VideoCatalogCategory.music.title == "Music")
        let long = VideoCatalog.musicTakeEntryDetail(index: 11, seconds: 3_599)
        #expect(long.count <= 30)
        #expect(!long.contains("\u{2014}"))
        #expect(VideoCatalog.makeMusicDetail.count <= 30)
    }
}
