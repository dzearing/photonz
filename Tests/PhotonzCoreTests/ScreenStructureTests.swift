import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// A captured window's own structure (the element frames and labels macOS
/// reported at capture time), mapped into the capture's pixels, and the three
/// things Rebuild as Pieces asks of it. Task:
/// take-an-app-s-screen-apart-into-clean-pieces-tha.
@Suite("A capture keeps the window's own structure")
struct ScreenStructureTests {

    // MARK: Mapping

    @Test func framesLandInTheCapturesPixelsFromItsTopLeft() {
        let window = CGRect(x: 100, y: 50, width: 400, height: 300)
        let seen = [
            ScreenStructure.Seen(role: "AXWindow", words: "Doc", frame: window, depth: 0),
            ScreenStructure.Seen(role: "AXStaticText", words: "Width", frame: CGRect(x: 110, y: 60, width: 40, height: 16), depth: 3),
        ]
        let s = ScreenStructure.mapping(seen, app: "Photonz", window: window, pixelScale: 2)
        #expect(s.elements.count == 2)
        #expect(s.elements[0].frame == CGRect(x: 0, y: 0, width: 800, height: 600))
        #expect(s.elements[1].frame == CGRect(x: 20, y: 20, width: 80, height: 32))
        #expect(s.elements[1].kind == .text)
        #expect(s.elements[1].words == "Width")
    }

    @Test func whatIsOutsideTheWindowIsClippedOrDropped() {
        let window = CGRect(x: 0, y: 0, width: 100, height: 100)
        let seen = [
            ScreenStructure.Seen(role: "AXGroup", words: nil, frame: CGRect(x: 80, y: 80, width: 50, height: 50), depth: 1),
            ScreenStructure.Seen(role: "AXStaticText", words: "Gone", frame: CGRect(x: 200, y: 0, width: 40, height: 16), depth: 1),
            ScreenStructure.Seen(role: "AXStaticText", words: "Flat", frame: CGRect(x: 10, y: 10, width: 40, height: 0), depth: 1),
        ]
        let s = ScreenStructure.mapping(seen, app: "A", window: window, pixelScale: 1)
        #expect(s.elements.count == 1)
        #expect(s.elements[0].frame == CGRect(x: 80, y: 80, width: 20, height: 20))
    }

    @Test func rolesBecomeKinds() {
        #expect(ScreenStructure.kind(ofRole: "AXStaticText") == .text)
        #expect(ScreenStructure.kind(ofRole: "AXButton") == .control)
        #expect(ScreenStructure.kind(ofRole: "AXPopUpButton") == .control)
        #expect(ScreenStructure.kind(ofRole: "AXGroup") == .group)
        #expect(ScreenStructure.kind(ofRole: "AXScrollArea") == .group)
        #expect(ScreenStructure.kind(ofRole: "AXImage") == .image)
        #expect(ScreenStructure.kind(ofRole: "AXWindow") == .window)
        #expect(ScreenStructure.kind(ofRole: "AXUnknown") == .other)
    }

    @Test func wordsAreTrimmedAndEmptyWordsAreNone() {
        let s = ScreenStructure.mapping([
            .init(role: "AXStaticText", words: "  Save  ", frame: CGRect(x: 0, y: 0, width: 30, height: 10), depth: 1),
            .init(role: "AXStaticText", words: "   ", frame: CGRect(x: 0, y: 20, width: 30, height: 10), depth: 1),
        ], app: "A", window: CGRect(x: 0, y: 0, width: 100, height: 100), pixelScale: 1)
        #expect(s.elements.map(\.words) == ["Save", nil])
    }

    @Test func survivesARoundTripThroughJSON() throws {
        let s = ScreenStructure.mapping([
            .init(role: "AXStaticText", words: "Save", frame: CGRect(x: 1, y: 2, width: 30, height: 10), depth: 1),
        ], app: "A", window: CGRect(x: 0, y: 0, width: 100, height: 100), pixelScale: 2)
        let data = try JSONEncoder().encode(s)
        #expect(try JSONDecoder().decode(ScreenStructure.self, from: data) == s)
    }

    // MARK: Lines of words

    private func structure(_ texts: [(String, CGRect)], kind: String = "AXStaticText") -> ScreenStructure {
        ScreenStructure(app: "A", elements: texts.map {
            .init(kind: ScreenStructure.kind(ofRole: kind), role: kind, words: $0.0, frame: $0.1, depth: 2)
        })
    }

    @Test func singleLineTextIsALineAndAParagraphIsNot() {
        let s = structure([("One", CGRect(x: 0, y: 0, width: 60, height: 20)),
                           ("Two", CGRect(x: 0, y: 30, width: 60, height: 20)),
                           ("Three", CGRect(x: 0, y: 60, width: 60, height: 22)),
                           ("A whole paragraph", CGRect(x: 0, y: 90, width: 200, height: 64))])
        #expect(s.textLines.map(\.words) == ["One", "Two", "Three"])
    }

    @Test func aLineTheSweepMissedIsAdded() {
        let runs = [CGRect(x: 0, y: 0, width: 50, height: 12)]
        let line = CGRect(x: 0, y: 40, width: 70, height: 12)
        let out = ScreenStructure.runs(runs, withLines: [line])
        #expect(out == runs + [line])
    }

    @Test func wordsOfOneLineTheSweepCutApartBecomeOneRun() {
        // "Position" and "& Size" found as two runs, the bold P missed.
        let runs = [CGRect(x: 14, y: 0, width: 50, height: 12), CGRect(x: 70, y: 0, width: 40, height: 12),
                    CGRect(x: 0, y: 40, width: 30, height: 12)]
        let line = CGRect(x: 4, y: 0, width: 106, height: 12)
        let out = ScreenStructure.runs(runs, withLines: [line])
        #expect(out.count == 2)
        #expect(out.contains(CGRect(x: 0, y: 40, width: 30, height: 12)))
        #expect(out.contains(CGRect(x: 4, y: 0, width: 106, height: 12)))
    }

    @Test func aRunThatReachesWellPastTheLineIsLeftAlone() {
        // The sweep joined the label to its value; accessibility says the
        // label is only the left part. Not this pass's to split.
        let runs = [CGRect(x: 0, y: 0, width: 200, height: 12)]
        let out = ScreenStructure.runs(runs, withLines: [CGRect(x: 0, y: 0, width: 60, height: 12)])
        #expect(out == runs)
    }

    @Test func aMergeThatWouldSwallowANeighbourIsRefused() {
        let runs = [CGRect(x: 0, y: 0, width: 40, height: 12), CGRect(x: 50, y: 0, width: 40, height: 12)]
        // The line covers the first run and its ink box reaches the second
        // run's middle without holding it.
        let line = CGRect(x: 0, y: 0, width: 70, height: 12)
        #expect(ScreenStructure.runs(runs, withLines: [line]) == runs)
    }

    @Test func aLabelTheSweepJoinedToATallerPictureBesideItComesOffOnItsOwn() {
        // A layer row: a 60 px thumbnail and the 25 px label "Background"
        // after it, found as ONE run. The line becomes its own run and the
        // thumbnail is left a run of its own, so nothing goes unclaimed.
        let runs = [CGRect(x: 0, y: 0, width: 190, height: 60)]
        let line = CGRect(x: 100, y: 18, width: 90, height: 25)
        let out = ScreenStructure.runs(runs, withLines: [line])
        #expect(out.count == 2)
        #expect(out.contains(line))
        #expect(out.contains(CGRect(x: 0, y: 0, width: 97, height: 60)))
    }

    @Test func aTallRunALineSpansIsLeftAlone() {
        // Nothing beside the line: the run is not a label joined to a
        // picture, so this pass has nothing to take off it.
        let runs = [CGRect(x: 0, y: 0, width: 100, height: 60)]
        let out = ScreenStructure.runs(runs, withLines: [CGRect(x: 2, y: 18, width: 96, height: 25)])
        #expect(out == runs)
    }

    // MARK: Lines the page reads

    @Test func linesReadOffThePixelsActLikeAWindowsLabels() {
        let size = CGSize(width: 400, height: 300)
        let s = ScreenStructure.read([.init(frame: CGRect(x: 10, y: 10, width: 60, height: 16), words: "Fill"),
                                      .init(frame: CGRect(x: 10, y: 40, width: 30, height: 16), words: "0°")],
                                     pictureSize: size)
        #expect(s.fits(pixelSize: size))
        #expect(!s.fits(pixelSize: CGSize(width: 420, height: 300)))
        #expect(s.textLines.map(\.words) == ["Fill", "0°"])
        let runs = [CGRect(x: 12, y: 12, width: 56, height: 12), CGRect(x: 12, y: 42, width: 26, height: 12)]
        #expect(s.words(forRun: runs[1], among: runs) == "0°")
        // A page read gives no groups, so it never sends anybody looking for
        // a card.
        #expect(s.cardsToLookFor(in: size, notAlready: []).isEmpty)
    }

    @Test func aReadLineNeverJoinsRunsTheSweepKeptApart() {
        // The recogniser reads "• Summary live • updated just now" as one
        // line; the sweep's runs either side of the bullet stay as they are.
        let runs = [CGRect(x: 0, y: 0, width: 50, height: 12), CGRect(x: 70, y: 0, width: 40, height: 12)]
        let line = CGRect(x: 0, y: 0, width: 110, height: 12)
        #expect(ScreenStructure.runs(runs, withReadLines: [line]) == runs)
    }

    @Test func aReadLineAddsTheLineNoRunTouchedAndGrowsARunThatMissedLetters() {
        let runs = [CGRect(x: 14, y: 0, width: 96, height: 12), CGRect(x: 0, y: 40, width: 30, height: 12)]
        let out = ScreenStructure.runs(runs, withReadLines: [CGRect(x: 4, y: 0, width: 106, height: 12),
                                                             CGRect(x: 0, y: 80, width: 25, height: 12)])
        #expect(out.count == 3)
        #expect(out.contains(CGRect(x: 4, y: 0, width: 106, height: 12)))
        #expect(out.contains(CGRect(x: 0, y: 80, width: 25, height: 12)))
    }

    @Test func aReadLineTakesALabelOffTheTallerPictureBesideIt() {
        let runs = [CGRect(x: 0, y: 0, width: 190, height: 60)]
        let out = ScreenStructure.runs(runs, withReadLines: [CGRect(x: 100, y: 18, width: 90, height: 25)])
        #expect(out.count == 2)
    }

    @Test func aReadLineGrowsARunSidewaysAndNeverOntoWhatIsBelowIt() {
        // "100%" over a slider: the line's ink box reaches down onto the
        // track; the run keeps its own rows.
        let runs = [CGRect(x: 10, y: 0, width: 54, height: 15)]
        let out = ScreenStructure.runs(runs, withReadLines: [CGRect(x: 8, y: 0, width: 56, height: 21)])
        #expect(out == [CGRect(x: 8, y: 0, width: 56, height: 15)])
    }

    @Test func aLabelReachingPastTheRunItWasJoinedToStillComesOff() {
        // The sweep's run stops short of the label's last letters.
        let runs = [CGRect(x: 0, y: 0, width: 150, height: 60)]
        let line = CGRect(x: 100, y: 18, width: 139, height: 25)
        let out = ScreenStructure.runs(runs, withReadLines: [line])
        #expect(out.contains(line))
        #expect(out.contains(CGRect(x: 0, y: 0, width: 97, height: 60)))
    }

    @Test func onlyTheLinesThePageReadAreReadLines() {
        var s = ScreenStructure.read([.init(frame: CGRect(x: 0, y: 0, width: 40, height: 12), words: "Fill")],
                                     pictureSize: CGSize(width: 100, height: 100))
        s.elements.append(.init(kind: .text, role: "AXStaticText", words: "Width",
                                frame: CGRect(x: 0, y: 30, width: 40, height: 12), depth: 2))
        #expect(s.textLines.count == 2)
        #expect(s.readTextLines.compactMap(\.words) == ["Fill"])
        #expect(s.windowTextLines.compactMap(\.words) == ["Width"])
    }

    @Test func aWindowsOwnLabelsWinOverWhatThePageReads() {
        let size = CGSize(width: 400, height: 300)
        var live = structure([("Corner Radius", CGRect(x: 10, y: 10, width: 100, height: 20))])
        live.elements.insert(.init(kind: .window, role: "AXWindow", words: nil,
                                   frame: CGRect(origin: .zero, size: size), depth: 0), at: 0)
        let merged = live.addingReadLines([
            .init(frame: CGRect(x: 12, y: 12, width: 96, height: 16), words: "Comer Radius"),
            .init(frame: CGRect(x: 10, y: 60, width: 40, height: 16), words: "Width"),
        ])
        #expect(merged.textLines.compactMap(\.words).sorted() == ["Corner Radius", "Width"])
        #expect(merged.fits(pixelSize: size))
        #expect(merged.app == live.app)
    }

    // MARK: Known words for a run

    @Test func aRunInsideOneLabelTakesItsWords() {
        let s = structure([("Corner Radius", CGRect(x: 10, y: 10, width: 100, height: 20)),
                           ("Offset", CGRect(x: 10, y: 40, width: 50, height: 20))])
        let runs = [CGRect(x: 12, y: 14, width: 96, height: 12), CGRect(x: 12, y: 44, width: 44, height: 12)]
        #expect(s.words(forRun: runs[0], among: runs) == "Corner Radius")
        #expect(s.words(forRun: runs[1], among: runs) == "Offset")
    }

    @Test func aRunMuchNarrowerThanItsLabelTakesNoWords() {
        // One word of three: the label's words are not this run's.
        let s = structure([("Show in History", CGRect(x: 0, y: 0, width: 120, height: 20))])
        let runs = [CGRect(x: 2, y: 4, width: 30, height: 12)]
        #expect(s.words(forRun: runs[0], among: runs) == nil)
    }

    @Test func aButtonsTitleGoesToTheOneRunInsideIt() {
        let s = structure([("Save Changes", CGRect(x: 0, y: 0, width: 140, height: 40))], kind: "AXButton")
        let alone = [CGRect(x: 30, y: 14, width: 80, height: 12)]
        #expect(s.words(forRun: alone[0], among: alone) == "Save Changes")
        let two = alone + [CGRect(x: 8, y: 14, width: 14, height: 12)]
        #expect(s.words(forRun: two[0], among: two) == nil)
    }

    @Test func aLabelThatIsNotOneLineGivesNoWords() {
        let s = structure([("Line one\nLine two", CGRect(x: 0, y: 0, width: 100, height: 20))])
        let runs = [CGRect(x: 2, y: 4, width: 90, height: 12)]
        #expect(s.words(forRun: runs[0], among: runs) == nil)
    }

    // MARK: Cards

    @Test func aGroupNoBoxMatchedIsACardToLookFor() {
        let s = ScreenStructure(app: "A", elements: [
            .init(kind: .window, role: "AXWindow", words: nil, frame: CGRect(x: 0, y: 0, width: 1000, height: 800), depth: 0),
            .init(kind: .group, role: "AXGroup", words: nil, frame: CGRect(x: 40, y: 100, width: 400, height: 200), depth: 2),
            .init(kind: .group, role: "AXGroup", words: nil, frame: CGRect(x: 500, y: 100, width: 400, height: 200), depth: 2),
            // Too small to be a card.
            .init(kind: .group, role: "AXGroup", words: nil, frame: CGRect(x: 40, y: 400, width: 20, height: 20), depth: 2),
            // The whole content area: a layout, not a card.
            .init(kind: .group, role: "AXGroup", words: nil, frame: CGRect(x: 0, y: 0, width: 1000, height: 780), depth: 1),
        ])
        let found = [CGRect(x: 502, y: 101, width: 397, height: 199)]
        let cards = s.cardsToLookFor(in: CGSize(width: 1000, height: 800), notAlready: found)
        #expect(cards == [CGRect(x: 40, y: 100, width: 400, height: 200)])
    }

    @Test func twoGroupsOnOneFrameAreOneCard() {
        let frame = CGRect(x: 40, y: 100, width: 400, height: 200)
        let s = ScreenStructure(app: "A", elements: [
            .init(kind: .group, role: "AXGroup", words: nil, frame: frame, depth: 2),
            .init(kind: .group, role: "AXScrollArea", words: nil, frame: frame.insetBy(dx: 1, dy: 1), depth: 3),
        ])
        #expect(s.cardsToLookFor(in: CGSize(width: 1000, height: 800), notAlready: []).count == 1)
    }

    // MARK: How well the pieces line up

    @Test func lineUpIsTheMeanBestOverlapOfEveryLeaf() {
        let s = structure([("A", CGRect(x: 0, y: 0, width: 10, height: 10)),
                           ("B", CGRect(x: 20, y: 0, width: 10, height: 10))])
        let pieces = [CGRect(x: 0, y: 0, width: 10, height: 10), CGRect(x: 25, y: 0, width: 10, height: 10)]
        let up = ScreenStructure.lineUp(of: pieces, against: s)
        #expect(up.leaves == 2)
        #expect(abs(up.meanOverlap - (1 + 1.0 / 3) / 2) < 1e-9)
        #expect(up.matched == 1)
    }

    @Test func itFitsOnlyThePictureItWasTakenFor() {
        let s = ScreenStructure.mapping([
            .init(role: "AXWindow", words: nil, frame: CGRect(x: 0, y: 0, width: 100, height: 80), depth: 0),
            .init(role: "AXStaticText", words: "A", frame: CGRect(x: 10, y: 10, width: 20, height: 10), depth: 1),
        ], app: "A", window: CGRect(x: 0, y: 0, width: 100, height: 80), pixelScale: 2)
        #expect(s.fits(pixelSize: CGSize(width: 200, height: 160)))
        // Resized, or a different picture altogether.
        #expect(!s.fits(pixelSize: CGSize(width: 100, height: 80)))
        #expect(!s.fits(pixelSize: CGSize(width: 200, height: 170)))
    }

    @Test func hashingIgnoresTheElementsButEqualityDoesNot() {
        let a = structure([("A", CGRect(x: 0, y: 0, width: 10, height: 10))])
        let b = structure([("B", CGRect(x: 0, y: 0, width: 10, height: 10))])
        #expect(a != b)
        #expect(a.hashValue == b.hashValue)
    }

    @Test func aLayerCarriesItAndOldDocumentsReadWithout() throws {
        var layer = Layer(name: "Window", content: .image(ImageRef(pixelSize: CGSize(width: 10, height: 10))),
                          frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        #expect(layer.screenStructure == nil)
        layer.screenStructure = structure([("A", CGRect(x: 0, y: 0, width: 10, height: 10))])
        let data = try JSONEncoder().encode(layer)
        #expect(try JSONDecoder().decode(Layer.self, from: data).screenStructure == layer.screenStructure)
        var plain = layer
        plain.screenStructure = nil
        let old = try JSONEncoder().encode(plain)
        #expect(!String(decoding: old, as: UTF8.self).contains("screenStructure"))
    }
}

@Suite("The window's own words for a run, checked against its ink")
struct KnownWordsTests {
    @Test func theWindowsWordsWinWhenTheyFitAsWell() {
        #expect(TextReading.prefersKnownWords(knownBest: 0.80, readBest: 0.81))
        #expect(TextReading.prefersKnownWords(knownBest: 0.90, readBest: 0.70))
    }

    @Test func wordsTheInkDoesNotSayLose() {
        // An accessibility label that is not what is drawn ("Close" on an x).
        #expect(!TextReading.prefersKnownWords(knownBest: 0.40, readBest: 0.80))
        #expect(!TextReading.prefersKnownWords(knownBest: 0.70, readBest: 0.80))
    }

    @Test func theyStandInWhenNothingWasReadIfTheInkAgrees() {
        #expect(TextReading.prefersKnownWords(knownBest: 0.70, readBest: nil))
        #expect(!TextReading.prefersKnownWords(knownBest: 0.30, readBest: nil))
    }
}

/// A clicked window's capture keeps the window's structure beside its picture
/// (in the layered copy saved next to the file). Put on a video's timeline it
/// keeps it, so Rebuild as Pieces finds the same cards there as in a picture.
@Suite("A captured window's structure goes with its picture onto a timeline")
struct StructureTravelsWithAPictureTests {

    static let window = ScreenStructure(app: "A", elements: [
        .init(kind: .window, role: "AXWindow", words: nil, frame: CGRect(x: 0, y: 0, width: 1000, height: 800), depth: 0),
        .init(kind: .group, role: "AXGroup", words: nil, frame: CGRect(x: 40, y: 100, width: 400, height: 200), depth: 2),
    ])

    static func saved(structure: ScreenStructure?, pixels: CGSize) -> PhotonzDocument {
        var doc = PhotonzDocument(canvasSize: pixels)
        var picture = Layer(name: "Background", content: .image(ImageRef(pixelSize: pixels)),
                            frame: CGRect(origin: .zero, size: pixels))
        picture.screenStructure = structure
        doc.layers = [picture]
        return doc
    }

    @Test("The saved copy's structure is found for a picture of the same size")
    func foundForTheSamePicture() {
        let doc = Self.saved(structure: Self.window, pixels: CGSize(width: 1000, height: 800))
        #expect(ScreenStructure.kept(in: doc, forPixelSize: CGSize(width: 1000, height: 800)) == Self.window)
    }

    @Test("A picture of another size, or a saved copy with no structure, finds none")
    func noneOtherwise() {
        let doc = Self.saved(structure: Self.window, pixels: CGSize(width: 1000, height: 800))
        #expect(ScreenStructure.kept(in: doc, forPixelSize: CGSize(width: 900, height: 800)) == nil)
        let plain = Self.saved(structure: nil, pixels: CGSize(width: 1000, height: 800))
        #expect(ScreenStructure.kept(in: plain, forPixelSize: CGSize(width: 1000, height: 800)) == nil)
    }

    @Test("A capture saved with its shadow round it still finds its window, moved in by the margin")
    func foundAcrossTheShadowMargin() throws {
        // What a clicked window saves: the window's picture inset in a bigger
        // canvas, its shadow drawn in the margin, flattened to the file.
        var doc = PhotonzDocument(canvasSize: CGSize(width: 1184, height: 1328))
        var picture = Layer(name: "Window", content: .image(ImageRef(pixelSize: CGSize(width: 1040, height: 1184))),
                            frame: CGRect(x: 72, y: 56, width: 1040, height: 1184))
        picture.screenStructure = ScreenStructure(app: "A", elements: [
            .init(kind: .window, role: "AXWindow", words: nil, frame: CGRect(x: 0, y: 0, width: 1040, height: 1184), depth: 0),
            .init(kind: .group, role: "AXGroup", words: nil, frame: CGRect(x: 40, y: 100, width: 400, height: 200), depth: 2),
        ])
        doc.layers = [picture]
        let file = CGSize(width: 1184, height: 1328)
        let kept = try #require(ScreenStructure.kept(in: doc, forPixelSize: file))
        #expect(kept.elements[0].frame == CGRect(x: 72, y: 56, width: 1040, height: 1184))
        #expect(kept.elements[1].frame == CGRect(x: 112, y: 156, width: 400, height: 200))
        #expect(kept.fits(pixelSize: file))
        // Still only for the file it was saved as.
        #expect(!kept.fits(pixelSize: CGSize(width: 1040, height: 1184)))
        #expect(!kept.fits(pixelSize: CGSize(width: 1000, height: 1328)))
        // The window's whole content area is the window, not a card, margin or not.
        let content = ScreenStructure(app: "A", elements: kept.elements + [
            .init(kind: .group, role: "AXGroup", words: nil, frame: CGRect(x: 72, y: 100, width: 1040, height: 1130), depth: 1),
        ], pictureSize: file)
        #expect(content.cardsToLookFor(in: file, notAlready: []) == [CGRect(x: 112, y: 156, width: 400, height: 200)])
    }

    @Test("A picture landed on the timeline with a structure carries it on its clip")
    func landsWithIt() throws {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 1920, height: 1080))
        doc.durationMS = 6000
        doc.addTrack(.video)
        let landing = ClipLanding(target: .newTrack(at: 0), startMS: 0, lengthMS: 4000,
                                  edit: .overwrite, trackName: "Added", allowed: true)
        let landed = doc.landPicture(ImageRef(pixelSize: CGSize(width: 1000, height: 800)), named: "Shot",
                                     at: landing, structure: Self.window)
        let id = try #require(landed)
        #expect(doc.layer(id: id)?.screenStructure == Self.window)
    }
}
