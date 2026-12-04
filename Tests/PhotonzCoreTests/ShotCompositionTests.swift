import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// Compose Shot: a rebuilt screen re-composed for one shot of a launch film
/// (`re-mocking-the-app-for-an-ad-hero-compositions-t`, `ShotComposition.swift`).
@Suite("A rebuilt screen is re-composed for each shot, a different way each time")
struct ShotCompositionTests {

    struct Rebuilt {
        var doc: PhotonzDocument
        let set: UUID, body: UUID, cardA: UUID, fillA: UUID, labelA: UUID, iconA: UUID
        let cardB: UUID, rowB: UUID, wordsB: UUID, cardC: UUID, heading: UUID, outside: UUID
    }

    /// A screen as Rebuild as Pieces leaves it, captured at 2x: the capture at
    /// the bottom, a card that is a group (its fill, a label, a 2x icon), two
    /// flat cards (one with a row and words on it), a heading on the bare
    /// capture, and a layer of somebody's own beside the set.
    static func rebuilt(seconds: Int? = 10) -> Rebuilt {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 1000, height: 800))
        let body = Layer(name: "Background", content: .image(ImageRef(pixelSize: CGSize(width: 2000, height: 1600))),
                         frame: CGRect(x: 0, y: 0, width: 1000, height: 800))
        let fillA = Layer(name: "Fill", content: .annotation(AnnotationContent(shape: .rectangle, colorHex: "#333333")),
                          frame: CGRect(x: 0, y: 0, width: 400, height: 120))
        let labelA = Layer(name: "Open at login", content: .text(TextContent(string: "Open at login", fontSize: 26)),
                           frame: CGRect(x: 72, y: 40, width: 200, height: 34))
        let iconA = Layer(name: "Icon", content: .image(ImageRef(pixelSize: CGSize(width: 64, height: 64))),
                          frame: CGRect(x: 20, y: 44, width: 32, height: 32))
        let cardA = Layer(name: "Box 1", content: .group(GroupContent(children: [fillA, labelA, iconA])),
                          frame: CGRect(x: 40, y: 200, width: 0, height: 0))
        let cardB = Layer(name: "Box 2", content: .annotation(AnnotationContent(shape: .rectangle, colorHex: "#444444")),
                          frame: CGRect(x: 500, y: 200, width: 400, height: 300))
        let rowB = Layer(name: "Box 3", content: .annotation(AnnotationContent(shape: .rectangle, colorHex: "#555555")),
                         frame: CGRect(x: 520, y: 240, width: 360, height: 60))
        let wordsB = Layer(name: "Save Changes", content: .text(TextContent(string: "Save Changes", fontSize: 24)),
                           frame: CGRect(x: 540, y: 254, width: 180, height: 32))
        let cardC = Layer(name: "Box 4", content: .annotation(AnnotationContent(shape: .rectangle, colorHex: "#444444")),
                          frame: CGRect(x: 40, y: 400, width: 300, height: 200))
        let wordsC = Layer(name: "Copy to clipboard", content: .text(TextContent(string: "Copy to clipboard", fontSize: 24)),
                           frame: CGRect(x: 60, y: 420, width: 200, height: 32))
        let heading = Layer(name: "General", content: .text(TextContent(string: "General", fontSize: 30)),
                            frame: CGRect(x: 40, y: 100, width: 160, height: 40))
        var set = Layer(name: "Settings pieces",
                        content: .group(GroupContent(children: [body, cardA, cardB, rowB, wordsB, cardC, wordsC, heading])),
                        frame: .zero)
        var outside = Layer(name: "Mine", content: .annotation(AnnotationContent(shape: .rectangle, colorHex: "#FF0000")),
                            frame: CGRect(x: 10, y: 10, width: 50, height: 50))
        if let seconds {
            set.time = LayerTime(inMS: 0, outMS: seconds * 1000)
            outside.time = LayerTime(inMS: 0, outMS: seconds * 1000)
            doc.durationMS = seconds * 1000
        }
        doc.layers = [set, outside]
        return Rebuilt(doc: doc, set: set.id, body: body.id, cardA: cardA.id, fillA: fillA.id, labelA: labelA.id,
                       iconA: iconA.id, cardB: cardB.id, rowB: rowB.id, wordsB: wordsB.id, cardC: cardC.id,
                       heading: heading.id, outside: outside.id)
    }

    /// When the pieces have settled, before the camera moves.
    static let settled = ShotComposition.restageMS + ShotComposition.staggerMS * (ShotComposition.mostCards - 1)
    /// When the camera has finished.
    static let held = settled + ShotComposition.holdMS

    /// One piece as the frame shows it at `ms`.
    struct Shown {
        let layer: Layer
        /// Its box on the canvas.
        let box: CGRect
        /// How much it is drawn larger than it was authored, all the way down.
        let growth: CGFloat
        let opacity: Double
        let soft: Bool
        let tip: Double, swing: Double, rotation: Double
    }

    /// Every piece in the set as the frame shows it at `ms`.
    static func shown(_ doc: PhotonzDocument, set: UUID, at ms: Int) -> [UUID: Shown] {
        guard let authored = doc.layer(id: set) else { return [:] }
        let moved = authored.movedTree(atDocumentTimeMS: ms, documentCycleMS: max(1, doc.timelineLengthMS))
        var out: [UUID: Shown] = [:]
        var originals: [UUID: Layer] = [:]
        for layer in authored.selfAndDescendants { originals[layer.id] = layer }
        func walk(_ layer: Layer, corner: CGPoint, opacity: Double, soft: Bool, tip: Double, swing: Double, turn: Double) {
            let bounds = layer.localBounds.standardized.offsetBy(dx: corner.x, dy: corner.y)
            let original = originals[layer.id]
            let base = original.map { $0.isGroup ? $0.localBounds.standardized.width : $0.frame.width } ?? 1
            let growth = base > 0 ? bounds.width / base : 1
            let o = opacity * layer.style.opacity
            let s = soft || layer.authoredBlur > 0.5
            let t = tip + (layer.turn3D?.rotationX ?? 0), w = swing + (layer.turn3D?.rotationY ?? 0)
            let r = turn + Double(layer.transform.rotation) * 180 / .pi
            out[layer.id] = Shown(layer: layer, box: bounds, growth: growth, opacity: o, soft: s, tip: t, swing: w,
                                  rotation: r)
            guard let children = layer.group?.children else { return }
            let inside = CGPoint(x: corner.x + layer.frame.minX, y: corner.y + layer.frame.minY)
            for child in children {
                walk(child, corner: inside, opacity: o, soft: s, tip: t, swing: w, turn: r)
            }
        }
        walk(moved, corner: .zero, opacity: 1, soft: false, tip: 0, swing: 0, turn: 0)
        return out
    }

    @Test("Every composition applies to a screen with cards, and the ones about several cards need two")
    func everyCompositionApplies() {
        let r = Self.rebuilt()
        for composition in ShotComposition.allCases {
            #expect(r.doc.canComposeShot(composition, for: r.cardB), "\(composition.title)")
            #expect(r.doc.canComposeShot(composition, for: r.set), "\(composition.title) from the set")
        }
        // A screen with one card has nothing to stack, fan or line up.
        var one = Self.rebuilt()
        let gone: Set<UUID> = [one.cardB, one.cardC, one.rowB, one.wordsB]
        one.doc.updateLayer(id: one.set) { layer in
            guard var group = layer.group else { return }
            group.children.removeAll { gone.contains($0.id) }
            layer.content = .group(group)
        }
        #expect(!one.doc.canComposeShot(.stack, for: one.cardA))
        #expect(!one.doc.canComposeShot(.fan, for: one.cardA))
        #expect(!one.doc.canComposeShot(.lineUp, for: one.cardA))
        #expect(one.doc.canComposeShot(.hero, for: one.cardA))
        // A layer in no set has nothing to compose.
        #expect(!r.doc.canComposeShot(.hero, for: r.outside))
    }

    @Test("Hero keeps only the picked card, centred and filling the frame, and the rest is gone")
    func heroKeepsOnlyTheCard() throws {
        var r = Self.rebuilt()
        r.doc.composeShot(.hero, for: r.cardB, atDocumentTimeMS: 0)
        let shown = Self.shown(r.doc, set: r.set, at: Self.settled)
        let card = try #require(shown[r.cardB])
        // Fills the frame the long way: a measured share, not a feeling.
        #expect(max(card.box.width / 1000, card.box.height / 800) >= 0.6)
        #expect(abs(card.box.midX - 500) <= 8 && abs(card.box.midY - 400) <= 8)
        // Its row and words came with it, in the same place on it.
        let row = try #require(shown[r.rowB])
        #expect(card.box.insetBy(dx: -1, dy: -1).contains(row.box))
        #expect(row.opacity > 0.99)
        for id in [r.body, r.cardA, r.cardC, r.heading] {
            #expect((shown[id]?.opacity ?? 1) < 0.01)
        }
    }

    @Test("Every kept piece lands on the 8 point grid")
    func onTheGrid() throws {
        for composition in [ShotComposition.hero, .titleRoom, .stack, .lineUp] {
            var r = Self.rebuilt()
            r.doc.composeShot(composition, for: r.cardB, atDocumentTimeMS: 0)
            // Where the pieces land, before the camera picks up.
            let landed = composition.needsCards ? Self.settled : ShotComposition.restageMS
            let card = try #require(Self.shown(r.doc, set: r.set, at: landed)[r.cardB])
            #expect(abs(card.box.minX.remainder(dividingBy: 8)) < 0.01, "\(composition.title) x \(card.box.minX)")
            #expect(abs(card.box.minY.remainder(dividingBy: 8)) < 0.01, "\(composition.title) y \(card.box.minY)")
        }
    }

    @Test("No picture is ever shown above its own pixels in any composition, before or after the camera moves")
    func picturesStaySharp() {
        for composition in ShotComposition.allCases {
            for picked in [Self.rebuilt().cardA, Self.rebuilt().cardB] {
                var r = Self.rebuilt()
                let pick = picked == Self.rebuilt().cardA ? r.cardA : r.cardB
                r.doc.composeShot(composition, for: pick, atDocumentTimeMS: 0)
                for ms in [Self.settled, Self.held] {
                    for (_, piece) in Self.shown(r.doc, set: r.set, at: ms) {
                        guard let ref = piece.layer.imageRef, piece.opacity > 0.01, !piece.soft else { continue }
                        let density = ref.pixelSize.width / max(piece.box.width, 0.001)
                        #expect(density >= 0.999,
                                "\(composition.title): \(piece.layer.name) at \(density) pixels a point at \(ms) ms")
                    }
                }
            }
        }
    }

    @Test("Words stay real words and grow by their type size, so they are sharp at any size")
    func wordsStayWords() throws {
        var r = Self.rebuilt(seconds: nil)
        let before = try #require(r.doc.layer(id: r.wordsB)?.text?.fontSize)
        r.doc.composeShot(.hero, for: r.cardB, atDocumentTimeMS: 0)
        let after = try #require(r.doc.layer(id: r.wordsB)?.text)
        #expect(after.fontSize > before * 1.5)
        // On a picture the pieces simply take the values: no keys.
        #expect(r.doc.layer(id: r.cardB)?.motions == nil)
    }

    @Test("On a picture the composed shot is simply where the pieces are: the hero card centred and filling the frame")
    func heroOnAPicture() throws {
        for pick in [\Rebuilt.cardA, \Rebuilt.cardB] {
            var r = Self.rebuilt(seconds: nil)
            let id = r[keyPath: pick]
            r.doc.composeShot(.hero, for: id, atDocumentTimeMS: 0)
            let card = try #require(Self.shown(r.doc, set: r.set, at: 0)[id])
            #expect(max(card.box.width / 1000, card.box.height / 800) >= 0.6, "\(card.layer.name) \(card.box)")
            #expect(abs(card.box.midX - 500) <= 8 && abs(card.box.midY - 400) <= 8, "\(card.layer.name) \(card.box)")
        }
    }

    @Test("On a picture a line up keeps every card inside the frame")
    func lineUpOnAPicture() throws {
        var r = Self.rebuilt(seconds: nil)
        r.doc.composeShot(.lineUp, for: r.cardA, atDocumentTimeMS: 0)
        let shown = Self.shown(r.doc, set: r.set, at: 0)
        for id in [r.cardA, r.cardB, r.cardC] {
            let box = try #require(shown[id]?.box)
            #expect(CGRect(x: 0, y: 0, width: 1000, height: 800).contains(box), "\(box)")
        }
    }

    @Test("With the set picked, a shot is about the card with the most on it, never a big empty panel")
    func richestCardNotBiggest() throws {
        var r = Self.rebuilt()
        // A sidebar covering most of the screen with nothing on it.
        let empty = Layer(name: "Box 9", content: .annotation(AnnotationContent(shape: .rectangle, colorHex: "#222222")),
                          frame: CGRect(x: 0, y: 0, width: 700, height: 800))
        r.doc.updateLayer(id: r.set) { layer in
            guard var group = layer.group else { return }
            group.children.insert(empty, at: 1)
            layer.content = .group(group)
        }
        r.doc.composeShot(.hero, for: r.set, atDocumentTimeMS: 0)
        let shown = Self.shown(r.doc, set: r.set, at: Self.settled)
        #expect((shown[empty.id]?.opacity ?? 1) < 0.01)
        let kept = [r.cardA, r.cardB].filter { (shown[$0]?.opacity ?? 0) > 0.99 }
        #expect(kept.count == 1)
    }

    /// The rebuilt screen with `extra` laid on it, top of the set.
    static func rebuilt(adding extra: [Layer]) -> Rebuilt {
        var r = rebuilt()
        r.doc.updateLayer(id: r.set) { layer in
            guard var group = layer.group else { return }
            group.children.append(contentsOf: extra)
            layer.content = .group(group)
        }
        return r
    }

    /// A card that is a group: its fill, and words at `words` inside it.
    static func groupCard(_ name: String, at frame: CGRect, words: [CGRect]) -> Layer {
        let fill = Layer(name: "Fill", content: .annotation(AnnotationContent(shape: .rectangle, colorHex: "#2A2A2A")),
                         frame: CGRect(origin: .zero, size: frame.size))
        let labels = words.enumerated().map { k, box in
            Layer(name: "Row \(k)", content: .text(TextContent(string: "Row \(k)", fontSize: 14)), frame: box)
        }
        return Layer(name: name, content: .group(GroupContent(children: [fill] + labels)),
                     frame: CGRect(origin: frame.origin, size: .zero))
    }

    /// A panel down the screen's right edge, its six rows all in its top
    /// quarter and the rest of it empty: an inspector with little picked.
    static func edgePanel() -> Layer {
        groupCard("Box 8", at: CGRect(x: 900, y: 0, width: 100, height: 800),
                  words: (0..<6).map { CGRect(x: 10, y: 20 + CGFloat($0) * 30, width: 80, height: 20) })
    }

    @Test("With the set picked, a panel along the screen's edge with more words but mostly empty loses to the cards in the middle")
    func edgePanelIsNotTheSubject() throws {
        let panel = Self.edgePanel()
        var r = Self.rebuilt(adding: [panel])
        r.doc.composeShot(.hero, for: r.set, atDocumentTimeMS: 0)
        let shown = Self.shown(r.doc, set: r.set, at: Self.settled)
        #expect((shown[panel.id]?.opacity ?? 1) < 0.01)
        #expect([r.cardA, r.cardB].contains { (shown[$0]?.opacity ?? 0) > 0.99 })
    }

    @Test("Hero on a tall panel with little on it frames what is on it, large and in the middle, not the empty panel")
    func heroFramesTheInk() throws {
        let panel = Self.edgePanel()
        var r = Self.rebuilt(adding: [panel])
        r.doc.composeShot(.hero, for: panel.id, atDocumentTimeMS: 0)
        let shown = Self.shown(r.doc, set: r.set, at: Self.settled)
        let rows = try #require(shown[panel.id]?.layer.group?.children.dropFirst().map(\.id))
        let ink = rows.compactMap { shown[$0]?.box }.reduce(CGRect.null) { $0.union($1) }
        #expect(max(ink.width / 1000, ink.height / 800) >= 0.5, "\(ink)")
        #expect(abs(ink.midX - 500) <= 100 && abs(ink.midY - 400) <= 80, "\(ink)")
    }

    @Test("Macro frames the words inside a card, wherever on the card they are")
    func macroFindsWordsInsideACard() throws {
        let card = Self.groupCard("Box 7", at: CGRect(x: 420, y: 540, width: 500, height: 240),
                                  words: [CGRect(x: 370, y: 200, width: 120, height: 24)])
        var r = Self.rebuilt(adding: [card])
        r.doc.composeShot(.macro, for: card.id, atDocumentTimeMS: 0)
        let shown = Self.shown(r.doc, set: r.set, at: Self.settled)
        let wordsID = try #require(card.group?.children.last?.id)
        let words = try #require(shown[wordsID]?.box)
        #expect(CGRect(x: 0, y: 0, width: 1000, height: 800).contains(words), "\(words)")
        #expect(abs(words.midY - 400) <= 160, "\(words)")
    }

    @Test("With the set picked, a shot about one piece takes the one real card over a busier chip")
    func oneRealCardBeatsAChip() throws {
        let chip = Self.groupCard("Box 11", at: CGRect(x: 600, y: 620, width: 60, height: 40),
                                  words: (0..<3).map { CGRect(x: 2, y: 2 + CGFloat($0) * 12, width: 50, height: 10) })
        var r = Self.rebuilt(adding: [chip])
        let gone: Set<UUID> = [r.cardB, r.cardC, r.rowB, r.wordsB]
        r.doc.updateLayer(id: r.set) { layer in
            guard var group = layer.group else { return }
            group.children.removeAll { gone.contains($0.id) || $0.name == "Copy to clipboard" }
            layer.content = .group(group)
        }
        r.doc.composeShot(.hero, for: r.set, atDocumentTimeMS: 0)
        let shown = Self.shown(r.doc, set: r.set, at: Self.settled)
        #expect((shown[r.cardA]?.opacity ?? 0) > 0.99)
        #expect((shown[chip.id]?.opacity ?? 1) < 0.01)
    }

    @Test("Macro on words picked inside a card frames those words, not the card's first ones")
    func macroFramesThePickedWords() throws {
        let card = Self.groupCard("Box 7", at: CGRect(x: 420, y: 520, width: 500, height: 260),
                                  words: (0..<6).map { CGRect(x: 16, y: 12 + CGFloat($0) * 40, width: 120, height: 24) })
        var r = Self.rebuilt(adding: [card])
        let last = try #require(card.group?.children.last?.id)
        let first = try #require(card.group?.children.dropFirst().first?.id)
        r.doc.composeShot(.macro, for: last, atDocumentTimeMS: 0)
        let shown = Self.shown(r.doc, set: r.set, at: Self.settled)
        let picked = try #require(shown[last]?.box)
        #expect(CGRect(x: 0, y: 0, width: 1000, height: 800).contains(picked), "\(picked)")
        #expect(abs(picked.midY - 400) <= 40, "\(picked)")
        // The card's first words are off the top of the frame.
        let top = try #require(shown[first]?.box)
        #expect(top.maxY < 0, "\(top)")
    }

    @Test("Macro on a single word comes no closer than four times, so the word is in the frame and the screen soft round it")
    func macroOnAWordStaysInFrame() throws {
        var r = Self.rebuilt()
        r.doc.composeShot(.macro, for: r.heading, atDocumentTimeMS: 0)
        let shown = Self.shown(r.doc, set: r.set, at: Self.settled)
        let words = try #require(shown[r.heading])
        #expect(words.growth <= CGFloat(ShotComposition.mostMacro) + 0.01)
        #expect(CGRect(x: 0, y: 0, width: 1000, height: 800).contains(words.box), "\(words.box)")
        #expect(shown[r.cardB]?.soft == true)
    }

    @Test("Stack, fan and line up leave out tool bar strips and button chips while there are real cards to show")
    func chipsAndStripsAreNotCards() throws {
        let strip = Self.groupCard("Box 10", at: CGRect(x: 200, y: 700, width: 600, height: 28),
                                   words: (0..<4).map { CGRect(x: 10 + CGFloat($0) * 140, y: 4, width: 60, height: 20) })
        let chip = Self.groupCard("Box 11", at: CGRect(x: 900, y: 620, width: 48, height: 24),
                                  words: [CGRect(x: 4, y: 2, width: 40, height: 20)])
        for composition in [ShotComposition.stack, .fan, .lineUp] {
            var r = Self.rebuilt(adding: [strip, chip])
            r.doc.composeShot(composition, for: r.set, atDocumentTimeMS: 0)
            let shown = Self.shown(r.doc, set: r.set, at: Self.settled)
            #expect((shown[strip.id]?.opacity ?? 1) < 0.01, "\(composition.title) shows the strip")
            #expect((shown[chip.id]?.opacity ?? 1) < 0.01, "\(composition.title) shows the chip")
            #expect([r.cardA, r.cardB, r.cardC].allSatisfy { (shown[$0]?.opacity ?? 0) > 0.99 })
        }
    }

    @Test("Picking the words on a card makes the box they lie on the subject")
    func wordsStandForTheirBox() throws {
        var r = Self.rebuilt()
        r.doc.composeShot(.hero, for: r.wordsB, atDocumentTimeMS: 0)
        let shown = Self.shown(r.doc, set: r.set, at: Self.settled)
        let row = try #require(shown[r.rowB])
        #expect(max(row.box.width / 1000, row.box.height / 800) >= 0.6)
        #expect((shown[r.cardB]?.opacity ?? 1) < 0.01)
    }

    @Test("Spotlight lifts the card forward and leaves its neighbours as soft shapes, words and pictures gone")
    func spotlightSoftensTheRest() throws {
        var r = Self.rebuilt()
        r.doc.composeShot(.spotlight, for: r.cardB, atDocumentTimeMS: 0)
        let shown = Self.shown(r.doc, set: r.set, at: Self.settled)
        let card = try #require(shown[r.cardB])
        #expect((card.layer.turn3D?.depth ?? 0) > 0)
        let neighbour = try #require(shown[r.cardC])
        #expect(neighbour.opacity > 0.1 && neighbour.opacity < 0.5)
        #expect(neighbour.soft)
        #expect((shown[r.heading]?.opacity ?? 1) < 0.01)
        #expect((shown[r.body]?.opacity ?? 1) < 0.01)
    }

    @Test("Macro overruns the frame with the piece and puts the rest out of focus")
    func macroOverruns() throws {
        var r = Self.rebuilt()
        r.doc.composeShot(.macro, for: r.cardB, atDocumentTimeMS: 0)
        let shown = Self.shown(r.doc, set: r.set, at: Self.settled)
        let card = try #require(shown[r.cardB])
        // The flat card holds no picture, so nothing stops it overrunning.
        #expect(card.box.width >= 1000)
        #expect(shown[r.cardC]?.soft == true)
        #expect(shown[r.body]?.soft == true)
        #expect(!card.soft)
        // Framed on its words: they are in the frame, not an empty stretch.
        for pick in [r.cardB, r.cardA] {
            var m = Self.rebuilt()
            let id = pick == r.cardB ? m.cardB : m.cardA
            m.doc.composeShot(.macro, for: id, atDocumentTimeMS: 0)
            let s = Self.shown(m.doc, set: m.set, at: Self.settled)
            let words = (pick == r.cardB ? [m.wordsB] : [m.labelA]).compactMap { s[$0]?.box }
            for box in words {
                let inside = box.intersection(CGRect(x: 0, y: 0, width: 1000, height: 800))
                #expect(!inside.isNull && inside.width >= min(box.width, 1000) * 0.5, "\(box)")
            }
        }
    }

    @Test("Stack, fan and line up show the cards, the picked one in front, each its own way")
    func severalCards() throws {
        var stack = Self.rebuilt()
        stack.doc.composeShot(.stack, for: stack.cardA, atDocumentTimeMS: 0)
        let s = Self.shown(stack.doc, set: stack.set, at: Self.settled)
        // The picked card stands furthest forward.
        let depths = [stack.cardA, stack.cardB, stack.cardC].map { s[$0]?.layer.turn3D?.depth ?? 0 }
        #expect(depths[0] > depths[1] && depths[0] > depths[2])
        #expect((s[stack.heading]?.opacity ?? 1) < 0.01)

        var fan = Self.rebuilt()
        fan.doc.composeShot(.fan, for: fan.cardA, atDocumentTimeMS: 0)
        let f = Self.shown(fan.doc, set: fan.set, at: Self.settled)
        let turns = [fan.cardA, fan.cardB, fan.cardC].compactMap { f[$0]?.rotation }
        #expect(Set(turns.map { ($0 * 10).rounded() }).count == 3)
        #expect((turns.map(abs).max() ?? 0) > 10)
        // A card's words turn with it, about the card.
        let row = try #require(f[fan.rowB]), card = try #require(f[fan.cardB])
        #expect(abs(row.rotation - card.rotation) < 0.01)

        var line = Self.rebuilt()
        line.doc.composeShot(.lineUp, for: line.cardA, atDocumentTimeMS: 0)
        let l = Self.shown(line.doc, set: line.set, at: Self.settled)
        let boxes = [line.cardA, line.cardB, line.cardC].compactMap { l[$0]?.box }
        // One row: the same middle line, none overlapping.
        #expect(Set(boxes.map { ($0.midY / 8).rounded() }).count == 1)
        let sorted = boxes.sorted { $0.minX < $1.minX }
        for (a, b) in zip(sorted, sorted.dropFirst()) { #expect(a.maxX <= b.minX + 0.5) }
    }

    @Test("Every composition has a camera move of its own after the pieces settle")
    func theCameraMoves() throws {
        for composition in ShotComposition.allCases {
            var r = Self.rebuilt()
            r.doc.composeShot(composition, for: r.cardB, atDocumentTimeMS: 0)
            let a = try #require(Self.shown(r.doc, set: r.set, at: Self.settled)[r.set])
            let b = try #require(Self.shown(r.doc, set: r.set, at: Self.held)[r.set])
            let moved = abs(a.box.midX - b.box.midX) + abs(a.box.midY - b.box.midY)
                + abs(a.box.width - b.box.width) + abs(a.tip - b.tip) + abs(a.swing - b.swing)
            #expect(moved > 4, "\(composition.title) holds still")
        }
    }

    @Test("A shot told how long it lasts moves its camera right up to the cut, never holding still before it")
    func theCameraFillsTheShot() throws {
        for (composition, lasting) in [(ShotComposition.hero, 4500), (.macro, 6000), (.stack, 3000)] {
            var r = Self.rebuilt()
            r.doc.composeShot(composition, for: r.cardB, atDocumentTimeMS: 1000, lastingMS: lasting)
            let near = try #require(Self.shown(r.doc, set: r.set, at: 1000 + lasting - 200)[r.set])
            let end = try #require(Self.shown(r.doc, set: r.set, at: 1000 + lasting)[r.set])
            let after = try #require(Self.shown(r.doc, set: r.set, at: 1000 + lasting + 500)[r.set])
            // Still moving just before the cut, and settled by it.
            let moving = abs(near.box.midX - end.box.midX) + abs(near.box.width - end.box.width)
                + abs(near.tip - end.tip) + abs(near.swing - end.swing)
            #expect(moving > 0.05, "\(composition.title) holds still before the cut")
            // Cut on motion: the last half second carries a real share of the
            // camera's whole move, not the tail of an ease to a stop.
            let landed = 1000 + ShotComposition.restageMS
                + (composition.needsCards ? ShotComposition.staggerMS * (ShotComposition.mostCards - 1) : 0)
            let start = try #require(Self.shown(r.doc, set: r.set, at: landed)[r.set])
            let late = try #require(Self.shown(r.doc, set: r.set, at: 1000 + lasting - 500)[r.set])
            func travel(_ a: Shown, _ b: Shown) -> CGFloat {
                abs(a.box.midX - b.box.midX) + abs(a.box.midY - b.box.midY) + abs(a.box.width - b.box.width)
                    + CGFloat(abs(a.tip - b.tip) + abs(a.swing - b.swing)) * 10
            }
            // A steady move covers 500 / hold of itself in its last half
            // second; an ease to a stop covers a small part of that.
            let steadyShare = 500 / CGFloat(1000 + lasting - landed)
            #expect(travel(late, end) >= 0.8 * steadyShare * travel(start, end),
                    "\(composition.title) eases to a stop before the cut")
            #expect(abs(after.box.midX - end.box.midX) < 0.01 && abs(after.box.width - end.box.width) < 0.01)
        }
    }

    /// What a shot looks like for the variety rule: its angle and its framing.
    struct Look {
        let tip: Double, swing: Double, turn: Double
        let framing: CGRect
    }

    static func look(_ composition: ShotComposition) -> Look {
        var r = rebuilt()
        r.doc.composeShot(composition, for: r.cardB, atDocumentTimeMS: 0)
        let shown = Self.shown(r.doc, set: r.set, at: settled)
        let set = shown[r.set]
        let kept = shown.values.filter { $0.layer.id != r.set && $0.opacity > 0.01 && !$0.soft && !$0.layer.isGroup }
        let framing = kept.reduce(CGRect.null) { $0.union($1.box) }
        let turn = kept.map { abs($0.rotation) }.max() ?? 0
        return Look(tip: set?.tip ?? 0, swing: set?.swing ?? 0, turn: turn, framing: framing)
    }

    @Test("No two compositions look alike: the angle differs by more than 10 degrees or the framing by more than 20 per cent")
    func noTwoAlike() {
        let looks = ShotComposition.allCases.map { ($0, Self.look($0)) }
        for (i, (a, la)) in looks.enumerated() {
            for (b, lb) in looks.dropFirst(i + 1) {
                let angle = max(abs(la.tip - lb.tip), abs(la.swing - lb.swing), abs(la.turn - lb.turn))
                let f = la.framing, g = lb.framing
                let framing = max(abs(f.midX - g.midX) / 1000, abs(f.midY - g.midY) / 800,
                                  abs(f.width - g.width) / max(f.width, g.width),
                                  abs(f.height - g.height) / max(f.height, g.height))
                #expect(angle > 10 || framing > 0.2, "\(a.title) and \(b.title) look alike")
            }
        }
    }

    @Test("Every value is keyed, so the shot can be changed afterwards, and a second shot goes on from the first")
    func keyedAndChained() throws {
        var r = Self.rebuilt()
        r.doc.composeShot(.hero, for: r.cardB, atDocumentTimeMS: 0)
        #expect(r.doc.keyCount(layerID: r.cardB, .motion(.position)) >= 2)
        #expect(r.doc.keyCount(layerID: r.cardC, .motion(.opacity)) >= 2)
        #expect(r.doc.keyCount(layerID: r.set, .motion(.scale)) >= 2)
        // A stack later in the same clip brings the hidden cards back.
        r.doc.composeShot(.stack, for: r.cardA, atDocumentTimeMS: 5000)
        let later = Self.shown(r.doc, set: r.set, at: 5000 + Self.settled)
        #expect((later[r.cardC]?.opacity ?? 0) > 0.99)
        #expect((later[r.cardA]?.opacity ?? 0) > 0.99)
        // ...while the hero still plays before it.
        let before = Self.shown(r.doc, set: r.set, at: Self.settled)
        #expect((before[r.cardC]?.opacity ?? 1) < 0.01)
    }

    @Test("A shot after a shot puts every piece where the second shot alone would, even when the set has grown")
    func aSecondShotLandsLikeTheFirst() throws {
        for first in [ShotComposition.turntable, .hero, .stack] {
            var alone = Self.rebuilt()
            alone.doc.composeShot(.macro, for: alone.cardA, atDocumentTimeMS: 5000)
            var chain = Self.rebuilt()
            chain.doc.composeShot(first, for: chain.cardA, atDocumentTimeMS: 0)
            chain.doc.composeShot(.macro, for: chain.cardA, atDocumentTimeMS: 5000)
            let ms = 5000 + Self.settled
            let a = Self.shown(alone.doc, set: alone.set, at: ms)
            let c = Self.shown(chain.doc, set: chain.set, at: ms)
            for (id, other) in [(alone.cardA, chain.cardA), (alone.cardB, chain.cardB), (alone.labelA, chain.labelA)] {
                let x = try #require(a[id]?.box), y = try #require(c[other]?.box)
                #expect(abs(x.minX - y.minX) < 1 && abs(x.minY - y.minY) < 1 && abs(x.width - y.width) < 1,
                        "after \(first.title): \(y) where macro alone has \(x)")
            }
        }
    }

    @Test("Nothing outside the set is moved")
    func leavesTheRestAlone() {
        var r = Self.rebuilt()
        let mine = r.doc.layer(id: r.outside)
        for composition in ShotComposition.allCases {
            r.doc.composeShot(composition, for: r.cardB, atDocumentTimeMS: 0)
        }
        #expect(r.doc.layer(id: r.outside) == mine)
    }
}
