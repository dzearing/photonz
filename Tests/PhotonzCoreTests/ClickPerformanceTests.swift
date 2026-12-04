import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// Click It: a click on a rebuilt screen as a performance
/// (`a-click-is-a-performance-the-pointer-dances-and`, `ClickPerformance.swift`).
@Suite("A click is a performance: the pointer dances in, leans, the piece pops, the rest steps back")
struct ClickPerformanceTests {

    typealias Rebuilt = ShotCompositionTests.Rebuilt
    static func rebuilt() -> Rebuilt { ShotCompositionTests.rebuilt(seconds: 10) }

    static let press = ClickPerformance.leadMS

    @Test("A pointer that only glides to the piece fails the reference's bar")
    func plainGlideFails() throws {
        var r = Self.rebuilt()
        let card = try #require(r.doc.layer(id: r.cardB)).frame
        let id = try r.doc.addPointer(clicks: [PointerRigClick(atMS: Self.press, point: CGPoint(x: card.midX, y: card.midY))]).get()
        let reading = try #require(r.doc.readClickPerformance(pointer: id, click: 0, piece: r.cardB))
        let misses = ClickPerformanceBar.reference.misses(reading)
        #expect(reading.directionChangesPerSecond < 1, "\(reading)")
        #expect(reading.lift == 0)
        #expect(reading.neighboursSteppedBack == 0)
        #expect(reading.frameShare < 0.14 || reading.frameShare > 0.6 || reading.frameShare == 0.4,
                "the card is \(reading.frameShare) of the frame")
        #expect(misses.contains { $0.contains("direction changes") })
        #expect(misses.contains { $0.contains("lift") })
        #expect(misses.contains { $0.contains("neighbours") })
    }

    @Test("Click It keys the whole performance inside the reference's ranges")
    func clickItPassesTheBar() throws {
        var r = Self.rebuilt()
        let pointer = try r.doc.clickIt(r.cardB, atDocumentTimeMS: 0).get()
        let reading = try #require(r.doc.readClickPerformance(pointer: pointer, click: 0, piece: r.cardB))
        let misses = ClickPerformanceBar.reference.misses(reading)
        #expect(misses.isEmpty, "\(misses) \(reading)")
        // The scene light is on, so the lift throws a shadow.
        #expect(r.doc.light != nil)
        // The press is where the piece is seen then, inside it.
        let rig = try #require(r.doc.layer(id: pointer)?.pointer)
        let seen = try #require(r.doc.seenBox(of: r.cardB, atDocumentTimeMS: Self.press))
        #expect(seen.contains(rig.clicks[0].point))
        #expect(rig.clicks[0].isChoreographed)
    }

    @Test("A small piece is brought close: a button fills a measured share of the frame")
    func cameraMovesIn() throws {
        var r = Self.rebuilt()
        // A button a tenth of the frame wide, on the card at the lower left.
        let button = Layer(name: "Copy", content: .annotation(AnnotationContent(shape: .rectangle, colorHex: "#3478F6")),
                           frame: CGRect(x: 220, y: 540, width: 100, height: 36))
        r.doc.updateLayer(id: r.set) { layer in
            guard var group = layer.group else { return }
            group.children.append(button)
            layer.content = .group(group)
        }
        let before = try #require(r.doc.seenBox(of: button.id, atDocumentTimeMS: Self.press))
        _ = try r.doc.clickIt(button.id, atDocumentTimeMS: 0).get()
        let after = try #require(r.doc.seenBox(of: button.id, atDocumentTimeMS: Self.press))
        let share = max(after.width / 1000, after.height / 800)
        #expect(after.width > before.width * 1.5)
        #expect(share >= 0.14 && share <= 0.6, "share \(share)")
        #expect(abs(after.midX - 500) < 40 && abs(after.midY - 416) < 40, "\(after)")
        // Grown close, the pop is still seen the size the reference's is,
        // not grown with the camera.
        let pointer = try #require(r.doc.pointerLayers.first?.id)
        let reading = try #require(r.doc.readClickPerformance(pointer: pointer, click: 0, piece: button.id))
        #expect(ClickPerformanceBar.reference.lift.contains(reading.lift), "lift \(reading.lift)")
    }

    @Test("The neighbours step back the way chosen, and the surface and the piece's own words stay")
    func neighboursStepBack() throws {
        let late = Self.press + 800
        for way in ClickNeighbours.allCases {
            var r = Self.rebuilt()
            _ = try r.doc.clickIt(r.cardB, atDocumentTimeMS: 0, neighbours: way).get()
            func opacity(_ id: UUID) -> Double {
                if case let .number(n)? = r.doc.keyedValue(layerID: id, .motion(.opacity), atDocumentTimeMS: late) { return n }
                return 100
            }
            func blur(_ id: UUID) -> Double {
                if case let .number(n)? = r.doc.keyedValue(layerID: id, .motion(.blur), atDocumentTimeMS: late) { return n }
                return 0
            }
            let depth = r.doc.spaceValue(.depth, layerID: r.cardC, atDocumentTimeMS: late) ?? 0
            switch way {
            case .vanish: #expect(opacity(r.cardC) == 0 && opacity(r.cardA) == 0)
            case .dim: #expect(opacity(r.cardC) <= 35 && blur(r.cardC) >= 5)
            case .drop: #expect(depth < -10)
            case .stay: #expect(opacity(r.cardC) == 100 && depth == 0)
            }
            // The capture, the words on the card and the card's own row stay.
            #expect(opacity(r.body) == 100, "\(way)")
            #expect(opacity(r.wordsB) == 100, "\(way)")
            #expect(opacity(r.rowB) == 100, "\(way)")
        }
    }

    @Test("A piece like it that the camera has left out of the frame stays where it is")
    func offFrameNeighboursStay() throws {
        var r = Self.rebuilt()
        // A card far off to the right, the same size as the clicked one.
        let far = Layer(name: "Far", content: .annotation(AnnotationContent(shape: .rectangle, colorHex: "#444444")),
                        frame: CGRect(x: 3000, y: 200, width: 400, height: 300))
        r.doc.updateLayer(id: r.set) { layer in
            guard var group = layer.group else { return }
            group.children.append(far)
            layer.content = .group(group)
        }
        _ = try r.doc.clickIt(r.cardB, atDocumentTimeMS: 0).get()
        let late = Self.press + 800
        if case let .number(n)? = r.doc.keyedValue(layerID: far.id, .motion(.opacity), atDocumentTimeMS: late) {
            #expect(n == 100)
        }
        if case let .number(n)? = r.doc.keyedValue(layerID: r.cardC, .motion(.opacity), atDocumentTimeMS: late) {
            #expect(n == 0)
        }
    }

    @Test("The piece pops with a spring and what rides on it comes with it")
    func popWithSpring() throws {
        var r = Self.rebuilt()
        _ = try r.doc.clickIt(r.cardB, atDocumentTimeMS: 0).get()
        let p = Self.press
        let at = { (ms: Int) in r.doc.spaceValue(.depth, layerID: r.cardB, atDocumentTimeMS: ms) ?? 0 }
        let peak = at(p + ClickPerformance.springMS.peak), dip = at(p + ClickPerformance.springMS.dip)
        let rest = at(p + 900)
        #expect(at(p) == 0)
        #expect(peak > rest && dip < rest && rest > 0)
        // The row on the card rides at the same depth.
        #expect(r.doc.spaceValue(.depth, layerID: r.rowB, atDocumentTimeMS: p + 900) == rest)
    }

    @Test("Two clicks share one pointer and go two different ways in")
    func eachPathDiffers() throws {
        var r = Self.rebuilt()
        let first = try r.doc.clickIt(r.cardB, atDocumentTimeMS: 0).get()
        let second = try r.doc.clickIt(r.cardC, atDocumentTimeMS: 3000).get()
        #expect(first == second)
        let rig = try #require(r.doc.layer(id: first)?.pointer)
        #expect(rig.clicks.count == 2)
        func shape(_ click: PointerRigClick, from: CGPoint) -> [CGPoint] {
            // Each stop relative to the run from where it set off to the spot.
            let dx = click.point.x - from.x, dy = click.point.y - from.y
            let l2 = max(dx * dx + dy * dy, 1)
            return (click.via ?? []).map { s in
                let x = ((s.point.x - from.x) * dx + (s.point.y - from.y) * dy) / l2
                let y = ((s.point.x - from.x) * -dy + (s.point.y - from.y) * dx) / l2
                return CGPoint(x: (x * 100).rounded(), y: (y * 100).rounded())
            }
        }
        let a = shape(rig.clicks[0], from: try #require(rig.enterFrom))
        let b = shape(rig.clicks[1], from: rig.clicks[0].point)
        #expect(!a.isEmpty && !b.isEmpty)
        #expect(a != b)
        // Both still pass the bar.
        for (n, piece) in [r.cardB, r.cardC].enumerated() {
            let reading = try #require(r.doc.readClickPerformance(pointer: first, click: n, piece: piece))
            let misses = ClickPerformanceBar.reference.misses(reading)
            #expect(!misses.contains { $0.contains("direction") || $0.contains("press turn") }, "\(n): \(misses)")
        }
    }

    @Test("The press lands on a beat near it, and the hovers on beats where they can")
    func pressOnTheBeat() throws {
        var r = Self.rebuilt()
        let beats = stride(from: 0, through: 4000, by: 480).map { $0 + 90 }
        let pointer = try r.doc.clickIt(r.cardB, atDocumentTimeMS: 0, beatsMS: beats).get()
        let rig = try #require(r.doc.layer(id: pointer)?.pointer)
        #expect(beats.contains(rig.clicks[0].atMS))
        #expect((rig.clicks[0].via ?? []).contains { beats.contains($0.atMS) })
    }

    @Test("Every move is an ordinary key a person can see and drag")
    func keysArePlain() throws {
        var r = Self.rebuilt()
        let pointer = try r.doc.clickIt(r.cardB, atDocumentTimeMS: 0).get()
        let layer = try #require(r.doc.layer(id: pointer))
        let position = try #require(layer.keyedMotion(.position))
        // The way in is keys: set off, hovers in and out, overshoot, arrive, press.
        #expect(position.keyframes.count >= 7)
        #expect(layer.keyedMotion(.rotation) != nil)
        #expect(r.doc.layer(id: r.cardB)?.keyedMotion(.depth) != nil)
        #expect(r.doc.layer(id: r.set)?.keyedMotion(.scale) != nil)
        // Moving the click rebuilds its way in.
        let moved = CGPoint(x: 300, y: 300)
        _ = r.doc.setPointer(pointer) { $0.clicks[0].point = moved }
        let after = try #require(r.doc.layer(id: pointer)?.pointer)
        #expect(after.clicks[0].point == moved)
    }

    @Test("Only a piece of a set in a video can be clicked")
    func whereItApplies() throws {
        let r = Self.rebuilt()
        #expect(r.doc.canClickIt(r.cardB))
        #expect(r.doc.clickItPiece(for: r.wordsB) == r.rowB)
        #expect(r.doc.clickItPiece(for: r.fillA) == r.cardA)
        // Words lying on nothing but a card's own fill: the card.
        #expect(r.doc.clickItPiece(for: r.labelA) == r.cardA)
        #expect(!r.doc.canClickIt(r.set))
        #expect(!r.doc.canClickIt(r.body))
        #expect(!r.doc.canClickIt(r.outside))
        let picture = ShotCompositionTests.rebuilt(seconds: nil)
        #expect(!picture.doc.canClickIt(picture.cardB))
    }

    @Test("A click made before the way in existed reads back as a plain glide")
    func oldClicksDecode() throws {
        let json = #"{"atMS":1200,"point":[10,20]}"#
        let click = try JSONDecoder().decode(PointerRigClick.self, from: Data(json.utf8))
        #expect(click.via == nil && click.departMS == nil && !click.isChoreographed)
    }
}
