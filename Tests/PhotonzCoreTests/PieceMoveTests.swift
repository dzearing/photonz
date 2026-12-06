import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// Pieces lifted from an app move like real things: the named moves, the
/// landing rule, the pointer's click and the beat
/// (task `pieces-lifted-from-an-app-move-like-real-things`).
@Suite("Pieces move like real things")
struct PieceMoveTests {

    static let canvas = CGSize(width: 1920, height: 1200)
    static let cardFrame = CGRect(x: 148, y: 943, width: 544, height: 140)

    /// An 8 second video: a surface filling the frame and one card on it.
    static func video(cardDepth: Double = 0) -> (PhotonzDocument, UUID) {
        var surface = Layer(name: "Surface",
                            content: .annotation(AnnotationContent(shape: .rectangle, strokeWidth: 0,
                                                                   start: .zero, end: CGPoint(x: 1920, y: 1200),
                                                                   fillColorHex: "#1F1F1F")),
                            frame: CGRect(origin: .zero, size: canvas))
        surface.time = LayerTime(inMS: 0, outMS: 8000)
        var card = Layer(name: "Card",
                         content: .annotation(AnnotationContent(shape: .rectangle, strokeWidth: 0,
                                                                start: .zero, end: CGPoint(x: 544, y: 140),
                                                                fillColorHex: "#3A3A3A")),
                         frame: cardFrame)
        card.time = LayerTime(inMS: 0, outMS: 8000)
        if cardDepth != 0 { card.turn3D = LayerTurn3D(depth: cardDepth) }
        var document = PhotonzDocument(canvasSize: canvas, layers: [surface, card])
        document.durationMS = 8000
        return (document, card.id)
    }

    static func moved(_ move: PieceMove, depth: Double = 0) throws -> (PhotonzDocument, UUID) {
        var (document, id) = video(cardDepth: depth)
        _ = try document.addPieceMove(move, to: id).get()
        return (document, id)
    }

    static func drawn(_ document: PhotonzDocument, _ id: UUID, at ms: Int) -> Layer? {
        document.drawn(atTimeMS: ms).layers.first { $0.id == id }
    }

    /// The depth of each corner of the piece as drawn: its box turned about
    /// its hinge and pushed toward the viewer.
    static func cornerDepths(_ layer: Layer) -> [Double] {
        let box = layer.frame.standardized
        let turn = layer.turn3D ?? LayerTurn3D()
        let hinge = turn.hinge ?? CGPoint(x: 0.5, y: 0.5)
        let pivot = CGPoint(x: box.minX + hinge.x * box.width, y: box.minY + hinge.y * box.height)
        let affine = turn.affine(pivot: pivot)
        return [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY),
                CGPoint(x: box.minX, y: box.maxY), CGPoint(x: box.maxX, y: box.maxY)]
            .map { affine.apply(Point3D(x: Double($0.x), y: Double($0.y), z: 0)).z }
    }

    /// Every frame at 30 a second from a little before the move to a little
    /// after it.
    static func frames(_ move: PieceMove) -> [Int] {
        Array(stride(from: max(0, move.startMS - 100), through: min(8000, move.endMS + 300), by: 33))
    }

    // MARK: - The moves

    @Test("Every move that arrives ends exactly where the piece sits, flat and fully seen")
    func arrivingMovesEndAtRest() throws {
        for kind in PieceMoveKind.allCases where kind.arrives {
            let move = PieceMove(kind: kind, startMS: 1000, lengthMS: 900)
            let (document, id) = try Self.moved(move)
            let end = try #require(Self.drawn(document, id, at: move.endMS + 50))
            #expect(abs(end.frame.minX - Self.cardFrame.minX) < 0.5, "\(kind) x \(end.frame.minX)")
            #expect(abs(end.frame.minY - Self.cardFrame.minY) < 0.5, "\(kind) y \(end.frame.minY)")
            #expect(abs(end.frame.width - Self.cardFrame.width) < 0.5, "\(kind) width")
            #expect((end.turn3D ?? LayerTurn3D()).isFlat, "\(kind) still turned at its end")
            #expect(abs(end.style.opacity - 1) < 0.001, "\(kind) opacity \(end.style.opacity)")
            // And before it starts, it is not there yet or not where it lands.
            let before = try #require(Self.drawn(document, id, at: move.startMS))
            let differs = before.style.opacity < 0.01 || !(before.turn3D ?? LayerTurn3D()).isFlat
                || before.frame.origin != end.frame.origin || abs(before.frame.width - end.frame.width) > 1
            #expect(differs, "\(kind) does nothing at its start")
        }
    }

    @Test("The landing rule: no frame of any move puts a corner of the piece behind the surface it rests on")
    func landingRule() throws {
        var worst: [String: Double] = [:]
        var frameCount = 0
        for kind in PieceMoveKind.allCases {
            for edge in kind.usesEdge ? PieceEdge.allCases : [kind.standardEdge] {
                var move = PieceMove(kind: kind, startMS: 1000, lengthMS: 900, edge: edge)
                if kind == .flyTo { move.to = CGPoint(x: 900, y: 300) }
                if kind == .lift { move.holdMS = 1200 }
                for depth in [0.0, 40.0] {
                    let (document, id) = try Self.moved(move, depth: depth)
                    // The surface it rests on: the depth it sits at, or for a
                    // press (which squashes down onto the surface under it)
                    // that surface, at nought.
                    let floor = kind == .press ? 0 : depth
                    var lowest = Double.infinity
                    for ms in Self.frames(move) {
                        frameCount += 1
                        guard let layer = Self.drawn(document, id, at: ms), layer.style.opacity > 0.001 else { continue }
                        lowest = min(lowest, Self.cornerDepths(layer).min() ?? 0)
                    }
                    worst["\(kind.rawValue) \(edge.rawValue) at \(Int(depth))"] = lowest - floor
                    #expect(lowest >= floor - 0.01,
                            "\(kind) about \(edge) from depth \(depth): a corner went \(floor - lowest) pt behind")
                }
            }
        }
        // For the audit: the smallest clearance any move keeps, and how many
        // frames were read.
        let tightest = worst.min { $0.value < $1.value }
        #expect(tightest != nil)
        if ProcessInfo.processInfo.environment["PHOTONZ_PIECE_REPORT"] != nil {
            print("landing rule: \(worst.count) moves, frames read \(frameCount), behind 0, tightest \(tightest.map { "\($0.key) \($0.value)" } ?? "")")
        }
    }

    @Test("A landing decelerates into its place: the last stretch moves less than the one before it")
    func landingsDecelerate() throws {
        for kind in [PieceMoveKind.deal, .drawer, .flip] {
            let move = PieceMove(kind: kind, startMS: 1000, lengthMS: 900)
            let (document, id) = try Self.moved(move)
            func depth(_ ms: Int) -> Double { Self.drawn(document, id, at: ms)?.turn3D?.depth ?? 0 }
            let late = depth(move.endMS - 100) - depth(move.endMS)
            let earlier = depth(move.endMS - 300) - depth(move.endMS - 200)
            #expect(late >= 0 && late < earlier, "\(kind) lands \(late) after \(earlier)")
        }
    }

    @Test("A hinge swings its free edge toward the viewer, about the edge it is hinged on")
    func hingeSwingsTowardTheViewer() throws {
        for edge in PieceEdge.allCases {
            let move = PieceMove(kind: .hinge, startMS: 1000, lengthMS: 900, edge: edge)
            let (document, id) = try Self.moved(move)
            let early = try #require(Self.drawn(document, id, at: 1150))
            #expect(early.turn3D?.hinge == edge.hinge)
            let depths = Self.cornerDepths(early)
            // The two corners on the hinge stay on the surface; the other two
            // stand out in front of it.
            let sorted = depths.sorted()
            #expect(abs(sorted[0]) < 0.5 && abs(sorted[1]) < 0.5, "\(edge): \(depths)")
            #expect(sorted[2] > 50 && sorted[3] > 50, "\(edge): \(depths)")
        }
    }

    @Test("Spring open grows out of its edge: that edge stays put while the rest grows")
    func springOpenKeepsItsEdge() throws {
        let move = PieceMove(kind: .springOpen, startMS: 1000, lengthMS: 900, edge: .top)
        let (document, id) = try Self.moved(move)
        for ms in stride(from: 1000, through: 1900, by: 100) {
            let layer = try #require(Self.drawn(document, id, at: ms))
            #expect(abs(layer.frame.minY - Self.cardFrame.minY) < 1, "top at \(layer.frame.minY) at \(ms)")
            #expect(abs(layer.frame.midX - Self.cardFrame.midX) < 1)
        }
        let start = try #require(Self.drawn(document, id, at: 1000))
        #expect(start.frame.width < Self.cardFrame.width * 0.5)
    }

    @Test("A press goes down and comes back; a lift goes up, holds, and settles back")
    func pressAndLift() throws {
        let press = PieceMove(kind: .press, startMS: 2000, lengthMS: 500)
        let (pressed, key) = try Self.moved(press, depth: 12)
        let down = try #require(Self.drawn(pressed, key, at: 2100))
        #expect((down.turn3D?.depth ?? 99) < 1)
        #expect(down.frame.width < Self.cardFrame.width)
        #expect(abs((Self.drawn(pressed, key, at: 2600)?.turn3D?.depth ?? 0) - 12) < 0.01)
        // It lights as it goes down, and the light is gone before and after.
        #expect((down.style.glowEffects.first?.opacity ?? 0) > 0.8)
        #expect((Self.drawn(pressed, key, at: 1900)?.style.glowEffects.first?.opacity ?? 1) < 0.01)
        #expect((Self.drawn(pressed, key, at: 2600)?.style.glowEffects.first?.opacity ?? 1) < 0.01)

        let lift = PieceMove(kind: .lift, startMS: 1000, lengthMS: 400, holdMS: 1000)
        let (lifted, card) = try Self.moved(lift)
        #expect(abs((Self.drawn(lifted, card, at: 1400)?.turn3D?.depth ?? 0) - 110) < 0.5)
        #expect(abs((Self.drawn(lifted, card, at: 2200)?.turn3D?.depth ?? 0) - 110) < 0.5)
        #expect(abs(Self.drawn(lifted, card, at: lift.endMS + 10)?.turn3D?.depth ?? 99) < 0.5)
    }

    @Test("Fly to arcs up through depth and lands at its target")
    func flyToArcs() throws {
        let move = PieceMove(kind: .flyTo, startMS: 1000, lengthMS: 1000, to: CGPoint(x: 900, y: 300))
        let (document, id) = try Self.moved(move)
        let middle = try #require(Self.drawn(document, id, at: 1500))
        #expect((middle.turn3D?.depth ?? 0) > 300)
        let end = try #require(Self.drawn(document, id, at: 2050))
        #expect(abs(end.frame.minX - 900) < 0.5 && abs(end.frame.minY - 300) < 0.5)
        #expect(abs(end.turn3D?.depth ?? 99) < 0.5)
    }

    @Test("A move is kept on the piece, can be read under the playhead and taken off with its keys")
    func keptReadAndRemoved() throws {
        let move = PieceMove(kind: .flip, startMS: 1000, lengthMS: 900)
        var (document, id) = try Self.moved(move)
        #expect(document.layer(id: id)?.pieceMoves == [move])
        #expect(document.pieceMove(of: id, atMS: 1500) == move)
        #expect(document.pieceMove(of: id, atMS: 3000) == nil)
        let data = try JSONEncoder().encode(document)
        let back = try JSONDecoder().decode(PhotonzDocument.self, from: data)
        #expect(back.layer(id: id)?.pieceMoves == [move])
        let removed = document.removePieceMove(move, from: id)
        #expect(removed)
        let after = try #require(document.layer(id: id))
        #expect(after.pieceMoves == nil)
        #expect(after.keyedMotion(.rotationX) == nil && after.keyedMotion(.opacity) == nil)
    }

    @Test("A move that would run past the piece's time is refused in words, and changes nothing")
    func refusedOutsideItsTime() {
        var (document, id) = Self.video()
        let before = document
        guard case .failure(let error) = document.addPieceMove(
            PieceMove(kind: .deal, startMS: 7800, lengthMS: 900), to: id) else {
            Issue.record("a move past the end was accepted"); return
        }
        #expect(error.message.contains("on screen from"))
        #expect(document == before)
    }

    // MARK: - The click

    @Test("A click starts the move: the pointer presses the piece's middle on the move's first moment")
    func clickDrivesTheMove() throws {
        var (document, id) = Self.video()
        let move = PieceMove(kind: .lift, startMS: 1500, lengthMS: 400)
        let made = try document.agentMovePiece(AgentMovePiece(layer: id.uuidString, move: move, click: true)).get()
        let pointer = try #require(document.pointerLayers.first)
        #expect(made.pointer == pointer.id.uuidString)
        #expect(made.clickSeconds == 1.5)
        let click = try #require(pointer.pointer?.clicks.first)
        #expect(click.atMS == 1500)
        #expect(click.point == CGPoint(x: Self.cardFrame.midX, y: Self.cardFrame.midY))
        #expect(pointer.pointer?.ripple ?? true)
        // A second piece clicked joins the same pointer.
        let second = PieceMove(kind: .press, startMS: 3000, lengthMS: 500)
        _ = try document.agentMovePiece(AgentMovePiece(layer: id.uuidString, move: second, click: true)).get()
        #expect(document.pointerLayers.count == 1)
        #expect(document.pointerLayers.first?.pointer?.clicks.map(\.atMS) == [1500, 3000])
    }

    // MARK: - The tool

    static func request(_ json: String) throws -> Result<AgentRequest, AgentToolError> {
        AgentTools.request(tool: "move_piece", arguments: try AgentJSON.parse(Data(json.utf8)))
    }

    @Test("move_piece is read into a move, with its length from beats or an end")
    func toolCall() throws {
        let id = UUID().uuidString
        guard case .movePiece(_, let call) = try Self.request("""
            {"layer": "\(id)", "move": "hinge", "seconds": 2, "untilSeconds": 2.75, "edge": "right", "click": true}
            """).get() else { Issue.record("not move_piece"); return }
        #expect(call.move == PieceMove(kind: .hinge, startMS: 2000, lengthMS: 750, edge: .right))
        #expect(call.click)
        guard case .movePiece(_, let flown) = try Self.request("""
            {"layer": "\(id)", "move": "fly-to", "seconds": 1, "untilSeconds": 2, "to": {"x": 10, "y": 20}, "height": 200}
            """).get() else { Issue.record("not move_piece"); return }
        #expect(flown.move.to == CGPoint(x: 10, y: 20) && flown.move.height == 200)
        for bad in [
            #"{"layer": "\#(id)", "move": "wobble", "untilSeconds": 1}"#,
            #"{"layer": "\#(id)", "move": "hinge", "seconds": 2, "untilSeconds": 1}"#,
            #"{"layer": "\#(id)", "move": "hinge", "untilSeconds": 1, "edge": "middle"}"#,
        ] {
            guard case .failure(let error) = try Self.request(bad) else { Issue.record("accepted \(bad)"); continue }
            #expect(error.message.hasPrefix("move_piece"))
        }
    }

    @Test("Left without an end, a move's length is counted in beats on the music, and bars place its start")
    func lengthInBeats() throws {
        let id = UUID().uuidString
        // No end given: the call goes round by the music, which is where
        // beats are counted.
        guard case .musicTime = try Self.request(#"{"layer": "\#(id)", "move": "press", "seconds": 1}"#).get() else {
            Issue.record("a move with no end was not counted on the music"); return
        }
        let (document, _) = Self.video()
        // With no music, 120 a minute: a press is one beat, half a second.
        let alone = try AgentMusicTime.resolve(tool: "move_piece", arguments: try AgentJSON.parse(Data(
            #"{"layer": "\#(id)", "move": "press", "seconds": 1}"#.utf8)), document: document, analyses: [:]).get()
        #expect(alone["untilSeconds"]?.doubleValue == 1.5)
    }

    // MARK: - The beat

    static func grid(bpm: Double = 100, beats count: Int = 32) -> MusicGrid {
        let gap = 60_000 / bpm
        let beats = (0..<count).map { index in
            MusicGrid.Beat(ms: 400 + Int((Double(index) * gap).rounded()), bar: index / 4 + 1, beat: index % 4 + 1)
        }
        return MusicGrid(layerID: UUID(), bpm: bpm, beatsPerBar: 4, beats: beats, sections: [], barEnergy: [],
                         tempoChanges: [])
    }

    @Test("A moment dropped near the beat lands on the nearest beat or half beat")
    func snapsToHalfBeats() {
        let grid = Self.grid() // a beat every 600 ms from 400
        #expect(grid.nearestHalfBeat(toMS: 390) == 400)
        #expect(grid.nearestHalfBeat(toMS: 680) == 700)
        #expect(grid.nearestHalfBeat(toMS: 980) == 1000)
        let silent = MusicGrid(layerID: UUID(), bpm: 100, beatsPerBar: 4, beats: [], sections: [], barEnergy: [],
                               tempoChanges: [])
        #expect(silent.nearestHalfBeat(toMS: 500) == nil)
    }

    @Test("Beats are counted along the music as heard, a fraction being that share of its beat")
    func beatsAfter() {
        let grid = Self.grid()
        #expect(grid.ms(afterBeats: 1, from: 400) == 1000)
        #expect(grid.ms(afterBeats: 1.5, from: 400) == 1300)
        #expect(grid.ms(afterBeats: 2, from: 700) == 1900)
        // Past the last beat it carries on at the tempo.
        let last = 400 + 31 * 600
        #expect(grid.ms(afterBeats: 2, from: last) == last + 1200)
    }

    @Test("Four bars a feature with the headline on the bar line: bar words place both on the beat")
    func fourBarsAFeature() throws {
        let grid = Self.grid()
        // Bar 5 is the downbeat of the second feature.
        let bar = try grid.ms(of: MusicMoment(bar: 5)).get()
        let halfBeat = try grid.ms(of: MusicMoment(bar: 5, beat: 2.5)).get()
        #expect(bar == 400 + 16 * 600)
        #expect(halfBeat == 400 + 17 * 600 + 300)
    }
}

/// The inspector's Move row (`pickPieceMove`).
@Suite("The Move row")
struct PieceMoveRowTests {

    @Test("A move picked at the playhead lands on the nearest half beat, lasts its beats, and replaces the move there")
    func pickAtThePlayhead() throws {
        var (document, id) = PieceMoveTests.video()
        let grid = PieceMoveTests.grid() // a beat every 600 ms from 400
        let picked = try document.pickPieceMove(.hinge, for: id, atMS: 1580, music: grid).get()
        #expect(picked?.startMS == 1600)
        #expect(picked?.lengthMS == 900) // a hinge is a beat and a half
        #expect(document.pieceMove(of: id, atMS: 1800)?.kind == .hinge)
        // Another pick under the playhead replaces it, keeping its start.
        let flipped = try document.pickPieceMove(.flip, for: id, atMS: 1800, music: grid).get()
        #expect(flipped?.startMS == 1600)
        #expect(document.layer(id: id)?.pieceMoves?.map(\.kind) == [.flip])
        // The edge changes the move there.
        let edged = try document.pickPieceMove(.flip, edge: .left, for: id, atMS: 1800, music: grid).get()
        #expect(edged?.edge == .left)
        // None takes it off, keys and all.
        _ = try document.pickPieceMove(nil, for: id, atMS: 1800, music: grid).get()
        #expect(document.layer(id: id)?.pieceMoves == nil)
        #expect(document.layer(id: id)?.keyedMotion(.rotationX) == nil)
    }

    @Test("The Click switch has the pointer press the piece on the move's first moment, and reads it back")
    func clickSwitch() throws {
        var (document, id) = PieceMoveTests.video()
        let grid = PieceMoveTests.grid()
        let picked = try #require(try document.pickPieceMove(.hinge, for: id, atMS: 1580, music: grid).get())
        #expect(document.pieceMoveClick(of: id, atMS: 1800) == nil)
        // On: a new pointer presses the piece's middle as the move starts.
        #expect(try document.setPieceMoveClick(true, for: id, atMS: 1800).get())
        let pointer = try #require(document.pointerLayers.first)
        #expect(pointer.pointer?.clicks.map(\.atMS) == [picked.startMS])
        #expect(pointer.pointer?.clicks.first?.point == CGPoint(x: PieceMoveTests.cardFrame.midX,
                                                               y: PieceMoveTests.cardFrame.midY))
        #expect(document.pieceMoveClick(of: id, atMS: 1800) == pointer.id)
        // Changing the move there keeps its click; its start has not moved.
        _ = try document.pickPieceMove(.flip, for: id, atMS: 1800, music: grid).get()
        #expect(document.pieceMoveClick(of: id, atMS: 1800) == pointer.id)
        // Off: the click goes, and a pointer left with none goes with it.
        #expect(try document.setPieceMoveClick(false, for: id, atMS: 1800).get() == false)
        #expect(document.pieceMoveClick(of: id, atMS: 1800) == nil)
        #expect(document.pointerLayers.isEmpty)
    }

    @Test("Turning Click off leaves a pointer's other clicks, and None takes the move's click with it")
    func clickSwitchKeepsOtherClicks() throws {
        var (document, id) = PieceMoveTests.video()
        _ = try document.addPointer(clicks: [PointerRigClick(atMS: 5000, point: CGPoint(x: 900, y: 300))]).get()
        _ = try document.pickPieceMove(.press, for: id, atMS: 1500, music: nil).get()
        _ = try document.setPieceMoveClick(true, for: id, atMS: 1600).get()
        // It joins the pointer already on the video rather than adding one.
        #expect(document.pointerLayers.count == 1)
        #expect(document.pointerLayers.first?.pointer?.clicks.map(\.atMS) == [1500, 5000])
        _ = try document.pickPieceMove(nil, for: id, atMS: 1600, music: nil).get()
        #expect(document.pointerLayers.first?.pointer?.clicks.map(\.atMS) == [5000])
        // A click the pointer makes elsewhere on the frame is not this piece's.
        _ = try document.pickPieceMove(.press, for: id, atMS: 4900, music: nil).get()
        #expect(document.pieceMoveClick(of: id, atMS: 5000) == nil)
    }

    @Test("Click with no move under the playhead is refused in words")
    func clickNeedsAMove() {
        var (document, id) = PieceMoveTests.video()
        guard case .failure(let refused) = document.setPieceMoveClick(true, for: id, atMS: 1000) else {
            Issue.record("expected a refusal"); return
        }
        #expect(refused.message.contains("move"))
    }

    @Test("With no music a move starts at the playhead and lasts its beats at 120 a minute")
    func pickWithNoMusic() throws {
        var (document, id) = PieceMoveTests.video()
        let picked = try document.pickPieceMove(.press, for: id, atMS: 2345, music: nil).get()
        #expect(picked?.startMS == 2345 && picked?.lengthMS == 500)
    }

    @Test("Near the piece's end a move is shortened to fit rather than refused")
    func shortenedToFit() throws {
        var (document, id) = PieceMoveTests.video()
        let picked = try document.pickPieceMove(.drawer, for: id, atMS: 7600, music: nil).get()
        #expect(picked?.endMS == 8000)
    }
}
