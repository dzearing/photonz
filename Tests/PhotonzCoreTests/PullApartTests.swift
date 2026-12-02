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

    @Test("Each piece comes forward by how deep it sits: the capture stays at the back, the card one step forward, its label two")
    func depthByNesting() {
        var r = Self.rebuilt()
        r.doc.pullApart(groupID: r.group, atDocumentTimeMS: 0, spacing: 50)
        #expect(r.doc.layer(id: r.base)?.turn3D == nil)
        #expect(r.doc.layer(id: r.card)?.turn3D?.depth == 50)
        #expect(r.doc.layer(id: r.title)?.turn3D?.depth == 50)
        // The card's own fill is the card: it goes where the card goes.
        #expect(r.doc.layer(id: r.fill)?.turn3D == nil)
        // Measured from the card, so one more step forward in the scene.
        #expect(r.doc.layer(id: r.label)?.turn3D?.depth == 50)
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
        #expect(r.doc.spaceValue(.depth, layerID: r.label, atDocumentTimeMS: 2000) == 0)
        #expect(r.doc.spaceValue(.depth, layerID: r.label, atDocumentTimeMS: 3000) == 50)
        #expect(r.doc.spaceValue(.rotationY, layerID: r.group, atDocumentTimeMS: 2000) == 0)
        #expect(r.doc.spaceValue(.rotationY, layerID: r.group, atDocumentTimeMS: 3000) == PullApart.swing)
        let midway = r.doc.spaceValue(.depth, layerID: r.card, atDocumentTimeMS: 2500) ?? 0
        #expect(midway > 0 && midway < 50)
        // Holds apart after the move.
        #expect(r.doc.spaceValue(.depth, layerID: r.card, atDocumentTimeMS: 6000) == 50)
        #expect(!r.doc.isPulledApart(groupID: r.group, atDocumentTimeMS: 2000))
        #expect(r.doc.isPulledApart(groupID: r.group, atDocumentTimeMS: 3000))
    }

    @Test("Put back together later in the video keys the way back, and the pieces land flat")
    func keyedBackTogether() {
        var r = Self.rebuilt(seconds: 10)
        r.doc.pullApart(groupID: r.group, atDocumentTimeMS: 2000, spacing: 50)
        r.doc.putBackTogether(groupID: r.group, atDocumentTimeMS: 5000)
        #expect(r.doc.spaceValue(.depth, layerID: r.label, atDocumentTimeMS: 4000) == 50)
        #expect(r.doc.spaceValue(.depth, layerID: r.label, atDocumentTimeMS: 5000) == 50)
        #expect(r.doc.spaceValue(.depth, layerID: r.label, atDocumentTimeMS: 6000) == 0)
        #expect(r.doc.spaceValue(.rotationX, layerID: r.group, atDocumentTimeMS: 6000) == 0)
        #expect(!r.doc.isPulledApart(groupID: r.group, atDocumentTimeMS: 7000))
    }

    @Test("The step between levels grows with the canvas, so a big capture comes apart as far as a small one looks")
    func spacingFollowsTheCanvas() {
        #expect(PullApart.spacing(for: CGSize(width: 1000, height: 800)) == 40)
        #expect(PullApart.spacing(for: CGSize(width: 2000, height: 1600)) == 80)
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
