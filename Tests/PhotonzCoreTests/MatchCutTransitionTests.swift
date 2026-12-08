import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// The match cut (task `match-cuts-and-morphs-one-shot-s-element-becomes`):
/// one element of the outgoing shot, a region or a layer by name, carried and
/// grown into its place in the incoming one, solid the whole way, while the
/// rest of the frame dissolves softly round it. What it looks like through the
/// real renderer is `MatchCutRenderTests`; this is the model.
@Suite("The match cut")
struct MatchCutTransitionTests {

    static let size = CGSize(width: 1920, height: 1080)

    static func shot(_ name: String, frame: CGRect = CGRect(origin: .zero, size: size)) -> Layer {
        Layer(name: name, content: .image(ImageRef(id: UUID(), pixelSize: frame.size)), frame: frame)
    }

    static func text(_ name: String, _ frame: CGRect) -> Layer {
        Layer(name: name, content: .annotation(AnnotationContent(
            shape: .rectangle, strokeWidth: 0, colorHex: "#FFFFFF", start: .zero,
            end: CGPoint(x: frame.width, y: frame.height), fillColorHex: "#FFFFFF")), frame: frame)
    }

    static func page(_ name: String, _ children: [Layer]) -> Layer {
        Layer(name: name, content: .group(GroupContent(children: children, isFrame: true)),
              frame: CGRect(origin: .zero, size: size))
    }

    /// A region a fifth of the shot, low on the left, landing large on the right.
    static let match = TransitionMatch(from: CGRect(x: 0.1, y: 0.6, width: 0.2, height: 0.2),
                                       to: CGRect(x: 0.4, y: 0.1, width: 0.5, height: 0.6))

    static func element(in pictures: [Layer], of outgoing: Layer) -> Layer? {
        pictures.first { $0.id == Layer.transitionMatchID(of: outgoing.id, 1) }
    }

    // MARK: - What it says about itself

    @Test("It is called Match cut, says what you see, overlaps, smears and lands on a spring")
    func theKind() {
        let kind = ClipTransitionKind.matchCut
        #expect(kind.title == "Match cut")
        #expect(kind.seen == "Carries one thing into the next shot")
        #expect(kind.needsOverlap)
        #expect(kind.carriesAnElement)
        #expect(!kind.isModern && !kind.isInDepth && !kind.hasDirection)
        #expect(kind.defaultLengthMS == 600)
        #expect(kind.defaultMotionBlur)
        #expect(kind.defaultCurve == .custom(x1: 0.25, y1: 0.25, x2: 0.15, y2: 1))
        #expect(ClipTransitionKind.element == [.matchCut])
    }

    @Test("Its curve is a spring with no bounce: away fast, never past the landing, settling long")
    func springCurve() {
        let curve = ClipTransitionKind.matchCut.defaultCurve
        let samples = (0...50).map { curve.value(at: Double($0) / 50) }
        #expect(zip(samples, samples.dropFirst()).allSatisfy { $0 <= $1 + 1e-9 }, "never turns back")
        #expect(samples.allSatisfy { $0 <= 1 + 1e-9 }, "never overshoots")
        // A critically damped spring, 1 - (1 + 7t)e^(-7t), normalised.
        for (n, value) in samples.enumerated() {
            let t = Double(n) / 50
            let spring = (1 - (1 + 7 * t) * exp(-7 * t)) / (1 - 8 * exp(-7))
            #expect(abs(value - spring) < 0.03, "at \(t): \(value) against the spring's \(spring)")
        }
    }

    // MARK: - What it carries

    @Test("A region is held inside the shot, and one side said is both sides")
    func regions() {
        let wild = TransitionMatch(from: CGRect(x: -0.2, y: 0.5, width: 2, height: 0))
        #expect(wild.from == CGRect(x: 0, y: 0.5, width: 1, height: 0.01))
        #expect(wild.regions?.from == wild.regions?.to)
        let named = TransitionMatch(fromLayer: " Logo ")
        #expect(named.names?.from == "Logo" && named.names?.to == "Logo")
        #expect(!named.isRegion && !named.isEmpty)
        #expect(TransitionMatch(fromLayer: "  ").isEmpty)
    }

    @Test("What it carries is saved with the transition, and a transition carrying nothing saves as it did")
    func saved() throws {
        let carrying = ClipTransition(kind: .matchCut, match: Self.match)
        let data = try JSONEncoder().encode(carrying)
        #expect(try JSONDecoder().decode(ClipTransition.self, from: data) == carrying)
        let plain = try JSONEncoder().encode(ClipTransition(kind: .dissolve))
        #expect(String(decoding: plain, as: UTF8.self).contains("match") == false)
        #expect(ClipTransition(kind: .matchCut, match: TransitionMatch()).match == nil)
    }

    // MARK: - A region

    @Test("At either end it is just the shot on that side")
    func ends() {
        let a = Self.shot("A"), b = Self.shot("B")
        #expect(Layer.transitionDrawn(.matchCut, progress: 0, outgoing: a, incoming: b,
                                      matching: MatchCutMoment(match: Self.match, time: 0)) == [a])
        #expect(Layer.transitionDrawn(.matchCut, progress: 1, outgoing: a, incoming: b,
                                      matching: MatchCutMoment(match: Self.match, time: 1)) == [b])
    }

    @Test("Half way on the clock, the frame is half dissolved and the element is whole: its two sides sum to all of it")
    func midpoint() throws {
        let a = Self.shot("A"), b = Self.shot("B")
        let transition = ClipTransition(kind: .matchCut, match: Self.match)
        let half = transition.lengthMS / 2
        let pictures = Layer.transitionFrame(ClipTransition(kind: .matchCut, motionBlur: false, match: Self.match),
                                             atMS: 1000 - transition.beforeMS + half, cutAtMS: 1000,
                                             outgoing: a, incoming: b, canvas: Self.size)
        // The frame: the incoming shot half way up over the outgoing one.
        let coming = try #require(pictures.first { $0.id == b.id })
        #expect(abs(coming.style.opacity - 0.5) < 0.02)
        // The element: both sides at half, the incoming one added, so where
        // both cover it the two sum to the whole.
        let card = try #require(Self.element(in: pictures, of: a))
        let sides = card.children
        #expect(abs(sides.map(\.style.opacity).reduce(0, +) - 1) < 1e-6)
        if sides.count == 2 { #expect(sides.last?.style.blendMode == .add) }
        #expect(pictures.last?.id == card.id, "the element is drawn over the frame")
        // ...and every moment of the hand-over sums to the whole too.
        for p in stride(from: 0.05, through: 0.95, by: 0.05) {
            let drawn = Layer.transitionDrawn(.matchCut, progress: p, outgoing: a, incoming: b,
                                              matching: MatchCutMoment(match: Self.match, time: p))
            let shares = Self.element(in: drawn, of: a)?.children.map(\.style.opacity).reduce(0, +) ?? 0
            #expect(abs(shares - 1) < 1e-6, "at \(p): \(shares)")
        }
    }

    @Test("The element starts exactly where the region was and lands exactly where it goes")
    func path() throws {
        let a = Self.shot("A"), b = Self.shot("B")
        let elements = Layer.matchCutElements(a, b, match: Self.match)
        let element = try #require(elements.first)
        #expect(element.from == CGRect(x: 192, y: 648, width: 384, height: 216))
        #expect(element.to == CGRect(x: 768, y: 108, width: 960, height: 648))
        #expect(element.box(at: 0) == element.from)
        #expect(element.box(at: 1) == element.to)
        let early = Layer.transitionDrawn(.matchCut, progress: 0.001, outgoing: a, incoming: b,
                                          matching: MatchCutMoment(match: Self.match, time: 0.001))
        let card = try #require(Self.element(in: early, of: a))
        #expect(abs(card.frame.minX - element.from.minX) < 1 && abs(card.frame.width - element.from.width) < 1)
    }

    @Test("Frame by frame the element's path is smooth: it only ever goes on, and no step jumps against the ones beside it")
    func smoothPath() {
        let transition = ClipTransition(kind: .matchCut, match: Self.match)
        let a = Self.shot("A"), b = Self.shot("B")
        let element = Layer.matchCutElements(a, b, match: Self.match)[0]
        let start = 1000 - transition.beforeMS
        let frames = Int((Double(transition.lengthMS) / 1000 * 60).rounded())
        let centres = (0...frames).map { n -> CGPoint in
            let ms = start + Int((Double(n) * 1000 / 60).rounded())
            let box = element.box(at: ClipTransition.shownProgress(atMS: ms, cutAtMS: 1000, transition))
            return CGPoint(x: box.midX, y: box.midY)
        }
        let steps = zip(centres, centres.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
        #expect(steps.allSatisfy { $0 >= 0 })
        let total = steps.reduce(0, +)
        // No frame carries more than a sixth of the whole path, and no step
        // more than doubles or halves (beyond the long soft tail) the one
        // before it.
        #expect(steps.max() ?? 0 <= total / 6, "\(steps)")
        for (before, after) in zip(steps, steps.dropFirst()) where before > total / 200 {
            #expect(after <= before * 2.0 + 0.5, "\(steps)")
        }
    }

    @Test("A moving element is smeared along its path; the frame round it, holding still, is not")
    func smear() throws {
        let a = Self.shot("A"), b = Self.shot("B")
        let transition = ClipTransition(kind: .matchCut, match: Self.match)
        let pictures = Layer.transitionFrame(transition, atMS: 1000 - transition.beforeMS + 120, cutAtMS: 1000,
                                             outgoing: a, incoming: b, canvas: Self.size)
        let card = try #require(Self.element(in: pictures, of: a))
        #expect(card.motionSmear != nil)
        #expect(pictures.first { $0.id == a.id }?.motionSmear == nil)
    }

    @Test("With nothing to carry between two pictures, it is a soft dissolve")
    func nothingToCarry() {
        let a = Self.shot("A"), b = Self.shot("B")
        let pictures = Layer.transitionDrawn(.matchCut, progress: 0.7, outgoing: a, incoming: b,
                                             matching: MatchCutMoment(match: nil, time: 0.5))
        #expect(pictures.count == 2)
        #expect(Self.element(in: pictures, of: a) == nil)
        #expect(pictures.allSatisfy { $0.style.blurRadius > 0 })
    }

    // MARK: - Layers by name (Magic Move)

    @Test("Between two pages, a layer with the same name on both moves and grows from where it was to where it is")
    func magicMove() throws {
        let title = Self.text("Title", CGRect(x: 100, y: 100, width: 400, height: 100))
        let sub = Self.text("Sub", CGRect(x: 100, y: 240, width: 300, height: 40))
        let bigTitle = Self.text("Title", CGRect(x: 560, y: 440, width: 800, height: 200))
        let logo = Self.text("Logo", CGRect(x: 900, y: 800, width: 120, height: 120))
        let from = Self.page("One", [title, sub]), to = Self.page("Two", [bigTitle, logo])
        let elements = Layer.matchCutElements(from, to, match: nil)
        #expect(elements == [MatchCutElement(from: title.frame, to: bigTitle.frame)])
        let pictures = Layer.transitionDrawn(.matchCut, progress: 0.5, outgoing: from, incoming: to,
                                             matching: MatchCutMoment(match: nil, time: 0.5))
        // The title: one card half way along, both sides summing to the whole.
        let card = try #require(pictures.first { $0.name == "Title" && $0.isGroup })
        let expected = elements[0].box(at: 0.5)
        #expect(abs(card.frame.midX - expected.midX) < 1 && abs(card.frame.midY - expected.midY) < 1)
        #expect(abs(card.children.map(\.style.opacity).reduce(0, +) - 1) < 1e-6)
        // The rest fades where it stands.
        #expect(abs((pictures.first { $0.id == sub.id }?.style.opacity ?? 0) - 0.5) < 0.01)
        #expect(abs((pictures.first { $0.id == logo.id }?.style.opacity ?? 0) - 0.5) < 0.01)
        #expect(pictures.first { $0.id == logo.id }?.frame == logo.frame)
    }

    @Test("A matched background stays behind the words that come and go over it")
    func order() throws {
        let back = Self.text("Background", CGRect(origin: .zero, size: Self.size))
        let words = Self.text("Words", CGRect(x: 100, y: 100, width: 400, height: 100))
        let other = Self.text("Other", CGRect(x: 600, y: 600, width: 400, height: 100))
        let from = Self.page("One", [back, words]), to = Self.page("Two", [back.duplicated(), other])
        var renamed = to
        renamed.children[0].name = "Background"
        let pictures = Layer.transitionDrawn(.matchCut, progress: 0.5, outgoing: from, incoming: renamed,
                                             matching: MatchCutMoment(match: nil, time: 0.5))
        let names = pictures.map(\.name)
        #expect(names.first == "Background")
        #expect(Set(names.dropFirst()) == ["Words", "Other"])
    }

    @Test("Named pairs: a layer may become one with another name, and only that pair is carried")
    func namedPair() {
        let logo = Self.text("Logo", CGRect(x: 100, y: 100, width: 100, height: 100))
        let mark = Self.text("Mark", CGRect(x: 800, y: 400, width: 300, height: 300))
        let same = Self.text("Same", CGRect(x: 0, y: 900, width: 100, height: 50))
        let from = Self.page("One", [logo, same]), to = Self.page("Two", [mark, same.duplicated()])
        var two = to
        two.children[1].name = "Same"
        let elements = Layer.matchCutElements(from, two, match: TransitionMatch(fromLayer: "Logo", toLayer: "Mark"))
        #expect(elements == [MatchCutElement(from: logo.frame, to: mark.frame)])
    }

    // MARK: - Where it is drawn

    @Test("A cut inside one clip hands the renderer what it carries and how far through it is on the clock")
    func clipMoment() throws {
        var pieces = ClipPieces(pieces: [ClipPiece(sourceInMS: 0, lengthMS: 5000),
                                         ClipPiece(sourceInMS: 6000, lengthMS: 4000)], sourceLengthMS: 12_000)
        let set = pieces.setTransition(ClipTransition(kind: .matchCut, match: Self.match), atCut: 1)
        #expect(set)
        let moment = try #require(pieces.moment(atMS: 5000))
        #expect(moment.kind == .matchCut)
        #expect(moment.matching?.match == Self.match)
        #expect(abs((moment.matching?.time ?? 0) - 0.5) < 0.01)
        #expect((moment.matching?.time ?? 0) < moment.progress, "the element runs ahead of the clock on its spring")
    }
}

@Suite("The match cut, as the panel says it")
struct MatchCutPanelTests {

    @Test("The Carries row says same names, a name, a pair of names or a region")
    func carriesTitle() {
        #expect(TransitionMatch.carriesTitle(nil) == "Same names")
        #expect(TransitionMatch.carriesTitle(TransitionMatch(fromLayer: "Logo")) == "Logo")
        #expect(TransitionMatch.carriesTitle(TransitionMatch(fromLayer: "Logo", toLayer: "Mark")) == "Logo to Mark")
        #expect(TransitionMatch.carriesTitle(MatchCutTransitionTests.match) == "A region")
    }

    @Test("Between two pages on a track, the names it could carry are the ones both hold once")
    func names() throws {
        let size = MatchCutTransitionTests.size
        var one = MatchCutTransitionTests.page("One", [MatchCutTransitionTests.text("Title", CGRect(x: 0, y: 0, width: 10, height: 10)),
                                                       MatchCutTransitionTests.text("Sub", CGRect(x: 0, y: 20, width: 10, height: 10))])
        var two = MatchCutTransitionTests.page("Two", [MatchCutTransitionTests.text("Logo", CGRect(x: 0, y: 0, width: 10, height: 10)),
                                                       MatchCutTransitionTests.text("Title", CGRect(x: 50, y: 50, width: 20, height: 20))])
        one.time = LayerTime(inMS: 0, outMS: 2000)
        two.time = LayerTime(inMS: 2000, outMS: 4000)
        let document = PhotonzDocument(canvasSize: size, layers: [one, two])
        #expect(document.matchCutNames(at: .edit(outgoing: one.id, incoming: two.id)) == ["Title"])
        #expect(document.matchCutNames(at: .join(clip: one.id, index: 1)) == [])
    }
}

@Suite("The match cut keeps what it carries")
struct MatchCutKeptTests {

    @Test("Between two clips it reads back what it carries, pasted it carries the same, and a change of kind keeps it")
    func kept() throws {
        let edit = try EditPointTransitionTests.edit()
        var document = edit.doc
        let place = TimelineCutPlace.edit(outgoing: edit.take, incoming: edit.broll)
        let transition = ClipTransition(kind: .matchCut, match: MatchCutTransitionTests.match)
        let set = document.setTransition(transition, at: place)
        #expect(set)
        let cut = try #require(document.documentCut(at: place))
        #expect(cut.cut.transition?.match == MatchCutTransitionTests.match)
        #expect(cut.cut.fitted(pasting: transition)?.match == MatchCutTransitionTests.match)
        #expect(cut.cut.fitted(.dissolve)?.match == MatchCutTransitionTests.match)
    }
}

@Suite("A match cut between two real title pages")
struct MatchCutTitlePagesTests {

    /// Two Keynote pages in front of the recording, back to back at 4 s,
    /// with a match cut on the join between them.
    static func pages() throws -> (doc: PhotonzDocument, first: UUID, second: UUID, cut: DocumentCut) {
        var (doc, take, _) = TitleBeforeClipTests.recording()
        let f = doc.insertTitle(.builtIn(.keynote), beforeClip: take)
        let first = try #require(f)
        let s = doc.insertTitle(.builtIn(.keynote), beforeClip: take)
        let second = try #require(s)
        let place = TimelineCutPlace.edit(outgoing: first.layerID, incoming: second.layerID)
        let set = doc.setTransition(ClipTransition(kind: .matchCut), at: place)
        #expect(set)
        let cut = try #require(doc.documentCut(at: place))
        return (doc, first.layerID, second.layerID, cut)
    }

    @Test("Every part both pages share is carried, and stays whole all the way through the join")
    func wholeThroughTheJoin() throws {
        let (doc, _, _, cut) = try Self.pages()
        #expect(doc.matchCutNames(at: cut.place) == ["Background", "Title", "Subtitle"])
        let transition = try #require(cut.cut.drawnTransition)
        let start = cut.atMS - transition.beforeMS, end = cut.atMS + transition.afterMS
        for ms in stride(from: start + 10, to: end, by: 40) {
            let drawn = doc.drawn(atTimeMS: ms)
            for name in ["Background", "Title", "Subtitle"] {
                let card = try #require(drawn.layers.first { $0.name == name && $0.isGroup }, "\(name) at \(ms)")
                let whole = card.children.map(\.style.opacity).reduce(0, +)
                #expect(abs(whole - 1) < 0.02, "\(name) at \(ms) ms is \(whole) of itself")
            }
        }
    }

    @Test("Around the move the carried parts stand settled: the title has not begun to leave before it, nor is it still arriving after it")
    func settledEitherSide() throws {
        let (doc, first, second, cut) = try Self.pages()
        let transition = try #require(cut.cut.drawnTransition)
        func title(_ page: UUID, at ms: Int) -> Layer? {
            doc.drawn(atTimeMS: ms).layers.first { $0.id == page }?.children.first { $0.name == "Title" }
        }
        let before = try #require(title(first, at: cut.atMS - transition.beforeMS - 40))
        #expect(before.style.opacity > 0.99)
        let after = try #require(title(second, at: cut.atMS + transition.afterMS + 40))
        #expect(after.style.opacity > 0.99)
        // ...and well away from the join each page plays its own design.
        let opening = try #require(title(first, at: 40)), settled = try #require(title(first, at: 2000))
        #expect(opening != settled, "the first page's title still comes in its own way at its start")
    }
}
