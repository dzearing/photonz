import CoreGraphics
import Foundation
import PhotonzCore
import Testing

/// A capture rebuilt as pieces, pulled apart in depth and put back together
/// (`take-an-app-s-screen-apart-into-clean-pieces-tha`, `PullApart.swift`).
@Suite("A capture rebuilt as pieces comes apart in depth and goes back together")
struct PullApartTests {

    struct Rebuilt {
        var doc: PhotonzDocument
        let group: UUID, base: UUID, card: UUID, fill: UUID, label: UUID, title: UUID, outside: UUID
    }

    /// What Rebuild as Pieces leaves: one group holding the repaired capture at
    /// the bottom, a card (its fill and the label on it) and a heading, with a
    /// layer of somebody's own beside the group that nothing here may touch.
    static func rebuilt(seconds: Int? = nil) -> Rebuilt {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 1000, height: 800))
        let base = Layer(name: "Background", content: .image(ImageRef(pixelSize: CGSize(width: 1000, height: 800))),
                         frame: CGRect(x: 0, y: 0, width: 1000, height: 800))
        let fill = Layer(name: "Fill", content: .annotation(AnnotationContent(shape: .rectangle, colorHex: "#333333")),
                         frame: CGRect(x: 0, y: 0, width: 400, height: 120))
        let label = Layer(name: "Open at login", content: .text(TextContent(string: "Open at login", fontSize: 26)),
                          frame: CGRect(x: 20, y: 40, width: 200, height: 34))
        let card = Layer(name: "Box 1", content: .group(GroupContent(children: [fill, label])),
                         frame: CGRect(x: 40, y: 200, width: 0, height: 0))
        let title = Layer(name: "General", content: .text(TextContent(string: "General", fontSize: 26)),
                          frame: CGRect(x: 40, y: 120, width: 140, height: 34))
        var group = Layer(name: "Settings Pieces", content: .group(GroupContent(children: [base, card, title])),
                          frame: CGRect(x: 0, y: 0, width: 0, height: 0))
        var outside = Layer(name: "Mine", content: .annotation(AnnotationContent(shape: .rectangle, colorHex: "#FF0000")),
                            frame: CGRect(x: 10, y: 10, width: 50, height: 50))
        if let seconds {
            group.time = LayerTime(inMS: 0, outMS: seconds * 1000)
            outside.time = LayerTime(inMS: 0, outMS: seconds * 1000)
            doc.durationMS = seconds * 1000
        }
        doc.layers = [group, outside]
        return Rebuilt(doc: doc, group: group.id, base: base.id, card: card.id, fill: fill.id,
                       label: label.id, title: title.id, outside: outside.id)
    }

    @Test("Each piece comes forward by how deep it sits: the capture stays at the back, the card one step forward, and its label rides on it")
    func depthByNesting() {
        var r = Self.rebuilt()
        r.doc.pullApart(groupID: r.group, atDocumentTimeMS: 0, spacing: 50)
        #expect(r.doc.layer(id: r.base)?.turn3D == nil)
        #expect(r.doc.layer(id: r.card)?.turn3D?.depth == 50)
        // Words lying on nothing but the capture stay on it: lifted off a
        // capture whose panel did not come out as a piece, they float off
        // a row that is still painted there.
        #expect(r.doc.layer(id: r.title)?.turn3D == nil)
        // The card's own fill is the card: it goes where the card goes.
        #expect(r.doc.layer(id: r.fill)?.turn3D == nil)
        // And so do its words: a label standing a step off its card is seen
        // off it once the set is turned (`a-rebuilt-screen-stays-whole-...`).
        #expect(r.doc.layer(id: r.label)?.turn3D == nil)
    }

    @Test("The whole set turns toward the viewer so the depth reads, and keeps its pieces in space")
    func theSetTurns() throws {
        var r = Self.rebuilt()
        r.doc.pullApart(groupID: r.group, atDocumentTimeMS: 0, spacing: 50)
        let group = try #require(r.doc.layer(id: r.group))
        #expect(group.turn3D?.rotationX == PullApart.tip)
        #expect(group.turn3D?.rotationY == PullApart.swing)
        // Pushed back so the turned set still fits in the frame.
        #expect(group.turn3D?.depth == PullApart.pushBack(for: CGSize(width: 1000, height: 800)))
        #expect(PullApart.pushBack(for: CGSize(width: 1000, height: 800)) == -333)
        #expect(group.group?.keeps3D == true)
        #expect(r.doc.layer(id: r.card)?.group?.keeps3D == true)
        #expect(r.doc.isPulledApart(groupID: r.group, atDocumentTimeMS: 0))
    }

    @Test("Put back together, every piece is flat on the canvas again and the set faces the viewer")
    func backTogether() {
        var r = Self.rebuilt()
        r.doc.pullApart(groupID: r.group, atDocumentTimeMS: 0, spacing: 50)
        r.doc.putBackTogether(groupID: r.group, atDocumentTimeMS: 0)
        for id in [r.group, r.base, r.card, r.fill, r.label, r.title] {
            #expect(r.doc.layer(id: id)?.turn3D == nil)
        }
        #expect(!r.doc.isPulledApart(groupID: r.group, atDocumentTimeMS: 0))
    }

    @Test("Nothing outside the set is moved")
    func leavesTheRestAlone() {
        var r = Self.rebuilt()
        let before = r.doc.layer(id: r.outside)
        r.doc.pullApart(groupID: r.group, atDocumentTimeMS: 0, spacing: 50)
        #expect(r.doc.layer(id: r.outside) == before)
    }

    @Test("In a video it is keyed: flat at the playhead, apart a second later, so it plays as a move")
    func keyedInAVideo() {
        var r = Self.rebuilt(seconds: 10)
        r.doc.pullApart(groupID: r.group, atDocumentTimeMS: 2000, spacing: 50)
        let done = 2000 + PullApart.wholeMoveMS
        #expect(r.doc.spaceValue(.depth, layerID: r.card, atDocumentTimeMS: 2000) == 0)
        #expect(r.doc.spaceValue(.depth, layerID: r.card, atDocumentTimeMS: done) == 50)
        #expect(r.doc.spaceValue(.rotationY, layerID: r.group, atDocumentTimeMS: 2000) == 0)
        #expect(r.doc.spaceValue(.rotationY, layerID: r.group, atDocumentTimeMS: 3000) == PullApart.swing)
        let along = stride(from: 2000, through: done, by: 50).map {
            r.doc.spaceValue(.depth, layerID: r.card, atDocumentTimeMS: $0) ?? 0
        }
        #expect(along.contains { $0 > 0 && $0 < 50 })
        // Holds apart after the move.
        #expect(r.doc.spaceValue(.depth, layerID: r.card, atDocumentTimeMS: 6000) == 50)
        #expect(!r.doc.isPulledApart(groupID: r.group, atDocumentTimeMS: 2000))
        #expect(r.doc.isPulledApart(groupID: r.group, atDocumentTimeMS: done))
    }

    @Test("Put back together later in the video keys the way back, and the pieces land flat")
    func keyedBackTogether() {
        var r = Self.rebuilt(seconds: 10)
        r.doc.pullApart(groupID: r.group, atDocumentTimeMS: 2000, spacing: 50)
        r.doc.putBackTogether(groupID: r.group, atDocumentTimeMS: 5000)
        #expect(r.doc.spaceValue(.depth, layerID: r.card, atDocumentTimeMS: 4000) == 50)
        #expect(r.doc.spaceValue(.depth, layerID: r.card, atDocumentTimeMS: 5000) == 50)
        let done = 5000 + PullApart.wholeMoveMS
        #expect(r.doc.spaceValue(.depth, layerID: r.card, atDocumentTimeMS: done) == 0)
        #expect(r.doc.spaceValue(.rotationX, layerID: r.group, atDocumentTimeMS: done) == 0)
        #expect(!r.doc.isPulledApart(groupID: r.group, atDocumentTimeMS: 7000))
    }

    /// What Rebuild as Pieces leaves on a screen read from pixels alone: one
    /// flat set, every piece a sibling of every other. A card, a row on the
    /// card, the words on the row and a heading beside the card.
    struct FlatSet {
        var doc: PhotonzDocument
        let group: UUID, base: UUID, card: UUID, row: UUID, words: UUID, heading: UUID, low: UUID, lowBox: UUID
    }

    static func flatSet(seconds: Int? = nil) -> FlatSet {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 1000, height: 800))
        func box(_ name: String, _ frame: CGRect) -> Layer {
            Layer(name: name, content: .annotation(AnnotationContent(shape: .rectangle, colorHex: "#333333")),
                  frame: frame)
        }
        func words(_ string: String, _ frame: CGRect) -> Layer {
            Layer(name: string, content: .text(TextContent(string: string, fontSize: 20)), frame: frame)
        }
        let base = Layer(name: "Background", content: .image(ImageRef(pixelSize: CGSize(width: 1000, height: 800))),
                         frame: CGRect(x: 0, y: 0, width: 1000, height: 800))
        let card = box("Box 1", CGRect(x: 40, y: 200, width: 600, height: 300))
        let row = box("Box 2", CGRect(x: 60, y: 220, width: 560, height: 60))
        let label = words("Open at login", CGRect(x: 80, y: 235, width: 200, height: 30))
        let heading = words("General", CGRect(x: 40, y: 120, width: 140, height: 30))
        let lowBox = box("Box 3", CGRect(x: 60, y: 690, width: 400, height: 50))
        let low = words("Quality", CGRect(x: 80, y: 700, width: 140, height: 30))
        var group = Layer(name: "Settings Pieces",
                          content: .group(GroupContent(children: [base, card, row, label, heading, lowBox, low])),
                          frame: CGRect(x: 0, y: 0, width: 0, height: 0))
        if let seconds {
            group.time = LayerTime(inMS: 0, outMS: seconds * 1000)
            doc.durationMS = seconds * 1000
        }
        doc.layers = [group]
        return FlatSet(doc: doc, group: group.id, base: base.id, card: card.id, row: row.id,
                       words: label.id, heading: heading.id, low: low.id, lowBox: lowBox.id)
    }

    @Test("In a flat set each box stands one step forward of whatever it sits on, so a card and its row come apart in two planes, and the row's words ride on the row")
    func flatSetStacksByWhatItSitsOn() {
        var f = Self.flatSet()
        f.doc.pullApart(groupID: f.group, atDocumentTimeMS: 0, spacing: 50)
        #expect(f.doc.layer(id: f.base)?.turn3D == nil)
        #expect(f.doc.layer(id: f.card)?.turn3D?.depth == 50)
        #expect(f.doc.layer(id: f.row)?.turn3D?.depth == 100)
        #expect(f.doc.layer(id: f.words)?.turn3D?.depth == 100)
        // The screen came apart into panels, so a heading on none of them
        // stands level with them rather than being covered as they ride up.
        #expect(f.doc.layer(id: f.heading)?.turn3D?.depth == 50)
    }

    @Test("When only words came off a screen, they stay on it rather than floating off rows still painted there")
    func wordsOnlyStayOnTheScreen() {
        var r = Self.rebuilt()
        // The card here covers a sliver of the screen: not a screen that
        // came apart into panels.
        r.doc.pullApart(groupID: r.group, atDocumentTimeMS: 0, spacing: 50)
        #expect(r.doc.layer(id: r.title)?.turn3D == nil)
        #expect(r.doc.layer(id: r.card)?.turn3D?.depth == 50)
    }

    @Test("A label rides on its button the whole way: same depth, and it starts and stops when the button does")
    func aLabelRidesItsButton() {
        var f = Self.flatSet(seconds: 10)
        f.doc.pullApart(groupID: f.group, atDocumentTimeMS: 1000, spacing: 50)
        for ms in stride(from: 1000, through: 1000 + PullApart.wholeMoveMS, by: 50) {
            let row = f.doc.spaceValue(.depth, layerID: f.row, atDocumentTimeMS: ms) ?? 0
            let words = f.doc.spaceValue(.depth, layerID: f.words, atDocumentTimeMS: ms) ?? 0
            #expect(abs(row - words) < 1e-6, "at \(ms) ms the row is at \(row) and its words at \(words)")
            let box = f.doc.spaceValue(.depth, layerID: f.lowBox, atDocumentTimeMS: ms) ?? 0
            let low = f.doc.spaceValue(.depth, layerID: f.low, atDocumentTimeMS: ms) ?? 0
            #expect(abs(box - low) < 1e-6)
        }
        f.doc.putBackTogether(groupID: f.group, atDocumentTimeMS: 5000)
        for ms in stride(from: 5000, through: 5000 + PullApart.wholeMoveMS, by: 50) {
            let row = f.doc.spaceValue(.depth, layerID: f.row, atDocumentTimeMS: ms) ?? 0
            let words = f.doc.spaceValue(.depth, layerID: f.words, atDocumentTimeMS: ms) ?? 0
            #expect(abs(row - words) < 1e-6, "at \(ms) ms on the way back")
        }
    }

    @Test("In a video the pieces peel off one after another, not all in the same instant")
    func peelsOffInTurn() {
        var f = Self.flatSet(seconds: 10)
        f.doc.pullApart(groupID: f.group, atDocumentTimeMS: 1000, spacing: 50)
        func depth(_ id: UUID, _ ms: Int) -> Double { f.doc.spaceValue(.depth, layerID: id, atDocumentTimeMS: ms) ?? 0 }
        func starts(_ id: UUID) -> Int? {
            stride(from: 1000, through: 1000 + PullApart.wholeMoveMS, by: 10).first { depth(id, $0) > 0.01 }
        }
        // The card is on its way before the row on it; the row's words go with the row.
        let card = starts(f.card) ?? .max, row = starts(f.row) ?? .max, words = starts(f.words) ?? .max
        #expect(card < row && row == words)
        // A piece near the top of the screen leads one near the bottom.
        #expect((starts(f.card) ?? .max) < (starts(f.lowBox) ?? .max))
        // Everyone is home by the end of the move, and holds.
        let done = 1000 + PullApart.wholeMoveMS
        #expect(depth(f.card, done) == 50)
        #expect(depth(f.words, done) == 100)
        #expect(depth(f.lowBox, done) == 50)
        #expect(depth(f.low, 8000) == 50)
    }

    @Test("Put back together in a video, the row lands first with its words on it and the card last, and all are flat by the end")
    func goesBackInTurn() {
        var f = Self.flatSet(seconds: 10)
        f.doc.pullApart(groupID: f.group, atDocumentTimeMS: 1000, spacing: 50)
        f.doc.putBackTogether(groupID: f.group, atDocumentTimeMS: 5000)
        func depth(_ id: UUID, _ ms: Int) -> Double { f.doc.spaceValue(.depth, layerID: id, atDocumentTimeMS: ms) ?? 0 }
        func leaves(_ id: UUID, from: Double) -> Int? {
            stride(from: 5000, through: 5000 + PullApart.wholeMoveMS, by: 10).first { depth(id, $0) < from - 0.01 }
        }
        #expect((leaves(f.row, from: 100) ?? .max) < (leaves(f.card, from: 50) ?? .max))
        #expect(leaves(f.words, from: 100) == leaves(f.row, from: 100))
        let done = 5000 + PullApart.wholeMoveMS
        for id in [f.card, f.row, f.words, f.heading, f.lowBox, f.low] { #expect(depth(id, done) == 0) }
        #expect(f.doc.spaceValue(.rotationX, layerID: f.group, atDocumentTimeMS: done) == 0)
    }

    @Test("Pull Out brings one card forward whole, everything on it riding along, and leaves the rest of the screen where it is")
    func pullOutACard() {
        var f = Self.flatSet()
        #expect(f.doc.canPullOut(pieceID: f.card))
        f.doc.pullOut(pieceID: f.card, atDocumentTimeMS: 0, spacing: 50)
        let lifted = 50 * Double(PullApart.pullOutSteps)
        #expect(f.doc.layer(id: f.card)?.turn3D?.depth == lifted)
        #expect(f.doc.layer(id: f.row)?.turn3D?.depth == lifted)
        #expect(f.doc.layer(id: f.words)?.turn3D?.depth == lifted)
        #expect(f.doc.layer(id: f.heading)?.turn3D == nil)
        #expect(f.doc.layer(id: f.lowBox)?.turn3D == nil)
        // The set turns so the card reads as standing off it.
        #expect(f.doc.layer(id: f.group)?.turn3D?.rotationY == PullApart.swing)
        #expect(f.doc.isPulledApart(groupID: f.group, atDocumentTimeMS: 0))
        f.doc.putBackTogether(groupID: f.group, atDocumentTimeMS: 0)
        for id in [f.card, f.row, f.words] { #expect((f.doc.layer(id: id)?.turn3D?.depth ?? 0) == 0) }
        #expect(!f.doc.isPulledApart(groupID: f.group, atDocumentTimeMS: 0))
    }

    @Test("In a video a pulled out card moves as one piece: it and its rows are at the same depth in every frame")
    func pullOutMovesAsOne() {
        var f = Self.flatSet(seconds: 10)
        f.doc.pullOut(pieceID: f.card, atDocumentTimeMS: 1000, spacing: 50)
        let lifted = 50 * Double(PullApart.pullOutSteps)
        #expect((f.doc.spaceValue(.depth, layerID: f.card, atDocumentTimeMS: 1000) ?? 0) == 0)
        for ms in stride(from: 1000, through: 3000, by: 50) {
            let card = f.doc.spaceValue(.depth, layerID: f.card, atDocumentTimeMS: ms) ?? 0
            for id in [f.row, f.words] {
                #expect(abs((f.doc.spaceValue(.depth, layerID: id, atDocumentTimeMS: ms) ?? 0) - card) < 1e-6)
            }
        }
        #expect(f.doc.spaceValue(.depth, layerID: f.card, atDocumentTimeMS: 3000) == lifted)
    }

    @Test("Pull Out applies to a piece inside a set, never to the set itself, the capture at its bottom or a layer outside")
    func pullOutAppliesToPieces() {
        let r = Self.rebuilt()
        #expect(r.doc.canPullOut(pieceID: r.card))
        #expect(r.doc.canPullOut(pieceID: r.title))
        #expect(!r.doc.canPullOut(pieceID: r.group))
        #expect(!r.doc.canPullOut(pieceID: r.base))
        #expect(!r.doc.canPullOut(pieceID: r.outside))
        // Inside a card it is the card that comes out, so the label on it
        // names the card.
        #expect(r.doc.pullOutPiece(for: r.label) == r.card)
        #expect(r.doc.pullOutPiece(for: r.fill) == r.card)
    }

    @Test("A card with its own shadow is drawn as one flat picture, so it comes forward whole: its words ride on it rather than being pushed off inside it")
    func aShadowedCardComesForwardWhole() {
        var r = Self.rebuilt()
        r.doc.updateLayer(id: r.card) { $0.style.shadows = [ShadowStyle(radius: 10, offset: CGSize(width: 0, height: 4))] }
        r.doc.pullApart(groupID: r.group, atDocumentTimeMS: 0, spacing: 50)
        #expect(r.doc.layer(id: r.card)?.turn3D?.depth == 50)
        #expect(r.doc.layer(id: r.label)?.turn3D == nil)
        #expect(r.doc.layer(id: r.card)?.group?.keeps3D != true)
    }

    @Test("The step between levels grows with the canvas, so a big capture comes apart as far as a small one looks")
    func spacingFollowsTheCanvas() {
        #expect(PullApart.spacing(for: CGSize(width: 1000, height: 800)) == 80)
        #expect(PullApart.spacing(for: CGSize(width: 2000, height: 1600)) == 160)
        #expect(PullApart.spacing(for: CGSize(width: 100, height: 100)) >= 12)
    }

    @Test("A piece standing off the far half of a turned capture is still drawn over it, not hidden behind it")
    func farPiecesDrawOverTheBase() {
        let base = Layer(name: "Base", content: .annotation(AnnotationContent(shape: .rectangle, colorHex: "#EEEEEE")),
                         frame: CGRect(x: 0, y: 0, width: 1000, height: 800))
        var far = Layer(name: "Far", content: .annotation(AnnotationContent(shape: .rectangle, colorHex: "#000000")),
                        frame: CGRect(x: 20, y: 20, width: 60, height: 30))
        far.turn3D = LayerTurn3D(depth: 40)
        // The set swung so its left edge goes well away from the viewer: the
        // far piece's middle ends up deeper than the base's middle.
        let swung = LayerTurn3D(rotationY: -40).affine(pivot: CGPoint(x: 500, y: 400))
        let order = PhotonzDocument.depthOrder(of: [base, far], offset: .zero, inherited: swung)
        #expect(order == [0, 1])
    }

    @Test("Only a group can be pulled apart")
    func onlyAGroup() {
        let r = Self.rebuilt()
        #expect(r.doc.canPullApart(groupID: r.group))
        #expect(!r.doc.canPullApart(groupID: r.outside))
        #expect(!r.doc.canPullApart(groupID: r.label))
    }
}

/// Rebuild as Pieces: the capture's pieces AND the repaired capture under them
/// land in one group, so the set moves, turns and comes apart as one.
@Suite("Rebuild as Pieces gathers the capture and its pieces into one set")
struct RebuildAsPiecesTests {

    @Test("The repaired capture goes to the bottom of a new group and the pieces sit above it")
    func gathersEverything() throws {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 600, height: 400))
        let capture = ImageRef(pixelSize: CGSize(width: 600, height: 400))
        let picture = Layer(name: "Background", content: .image(capture),
                            frame: CGRect(x: 0, y: 0, width: 600, height: 400))
        doc.layers = [picture]
        let run = PhotonzDocument.SeparatedPiece(frame: CGRect(x: 20, y: 20, width: 100, height: 20),
                                                 ref: ImageRef(pixelSize: CGSize(width: 100, height: 20)),
                                                 name: "Text 1", isRunOfText: true)
        let patched = ImageRef(pixelSize: CGSize(width: 600, height: 400))
        let rebuilt = doc.rebuildAsPieces(id: picture.id, patched: patched, pieces: [run], named: "Settings Pieces")
        let made = try #require(rebuilt)
        #expect(doc.layers.count == 1)
        let group = try #require(doc.layer(id: made.group))
        #expect(group.name == "Settings Pieces")
        let children = try #require(group.group?.children)
        #expect(children.count == 2)
        #expect(children.first?.id == picture.id)
        #expect(children.first?.imageRef == patched)
        #expect(children.last?.id == made.pieces.first)
        // Lands exactly where it was.
        #expect(doc.layer(id: picture.id)?.frame == CGRect(x: 0, y: 0, width: 600, height: 400))
        #expect(doc.canPullApart(groupID: made.group))
    }

    @Test("In a video the set takes over the capture's clip: its stretch of time and its track")
    func takesOverTheClip() throws {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 1920, height: 1080))
        let track = UUID()
        var picture = Layer(name: "Capture", content: .image(ImageRef(pixelSize: CGSize(width: 1040, height: 1184))),
                            frame: CGRect(x: 485, y: 0, width: 948, height: 1080))
        picture.time = LayerTime(inMS: 0, outMS: 6000)
        picture.trackID = track
        doc.layers = [picture]
        doc.durationMS = 6000
        let run = PhotonzDocument.SeparatedPiece(frame: CGRect(x: 540, y: 90, width: 100, height: 34),
                                                 ref: ImageRef(pixelSize: CGSize(width: 100, height: 34)),
                                                 name: "Text 1", isRunOfText: true)
        let rebuilt = doc.rebuildAsPieces(id: picture.id, patched: ImageRef(pixelSize: CGSize(width: 1040, height: 1184)),
                                          pieces: [run], named: "Capture pieces")
        let made = try #require(rebuilt)
        let group = try #require(doc.layer(id: made.group))
        #expect(group.time == LayerTime(inMS: 0, outMS: 6000))
        #expect(group.trackID == track)
        #expect(doc.layer(id: picture.id)?.time == nil)
        #expect(doc.layer(id: picture.id)?.trackID == nil)
    }

    @Test("Nothing to rebuild leaves the document alone")
    func nothingMade() {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 600, height: 400))
        let picture = Layer(name: "Background", content: .image(ImageRef(pixelSize: CGSize(width: 600, height: 400))),
                            frame: CGRect(x: 0, y: 0, width: 600, height: 400))
        doc.layers = [picture]
        let before = doc
        let rebuilt = doc.rebuildAsPieces(id: picture.id, patched: ImageRef(pixelSize: CGSize(width: 600, height: 400)),
                                          pieces: [], named: "X")
        #expect(rebuilt == nil)
        #expect(doc == before)
    }
}
