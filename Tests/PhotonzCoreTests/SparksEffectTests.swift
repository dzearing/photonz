import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// Trails and bursts on a piece in the lit room
/// (`sparks-bursts-and-glowing-trails-belong-to-a-pie`).
@Suite("Sparks: a trail and a burst")
struct SparksEffectTests {
    static let canvas = CGSize(width: 1920, height: 1080)

    /// A small box that slides 900 points across in the first second, waits,
    /// and drops in the next, under a real light over a floor.
    static func document(_ effects: [SparksEffect], lit: Bool = true) throws -> (PhotonzDocument, UUID) {
        var layer = Layer(name: "bead", content: .annotation(AnnotationContent(shape: .rectangle, colorHex: "#FFFFFF")),
                          frame: CGRect(x: 200, y: 400, width: 60, height: 60))
        layer.time = LayerTime(inMS: 0, outMS: 10_000)
        layer.style.effects = effects.map(LayerEffect.sparks)
        var document = PhotonzDocument(canvasSize: canvas, layers: [layer])
        document.durationMS = 10_000
        if lit {
            var light = SceneLight(haze: 0)
            light.real = .spot
            light.floor = SceneFloor()
            document.light = light
        }
        _ = try document.agentSetKeys(AgentSetKeys(layer: layer.id.uuidString, property: .position, keys: [
            AgentKey(atMS: 1000, value: .point(CGPoint(x: 200, y: 400))),
            AgentKey(atMS: 2000, value: .point(CGPoint(x: 1100, y: 400))),
            AgentKey(atMS: 3000, value: .point(CGPoint(x: 1100, y: 400))),
            AgentKey(atMS: 4000, value: .point(CGPoint(x: 1100, y: 800)))])).get()
        return (document, layer.id)
    }

    /// The room's sparks at a moment, as the renderer works them out.
    static func sparks(_ document: PhotonzDocument, _ ms: Int) throws -> LitSparks? {
        let shown = document.drawn(atTimeMS: ms)
        let light = try #require(shown.light)
        var stood: [UUID: SparkStage.Stood] = [:]
        var pieces: [LitStagePiece] = []
        var members: [String: LitMember] = [:]
        for member in shown.layers.flatMap({ PhotonzDocument.litMembers(of: $0, canvas: canvas) }) {
            // A group's card is its picture, which covers the canvas.
            let piece = LitStagePiece(name: member.layer.id.uuidString,
                                      frame: member.layer.isGroup ? CGRect(origin: .zero, size: canvas) : member.layer.frame,
                                      lift: member.layer.turn3D?.depth ?? 0, moves: true, carried: member.carried)
            pieces.append(piece)
            members[piece.name] = member
        }
        let scene = LitStage.scene(canvas: canvas, light: light, setPicture: nil, pieces: pieces, seconds: 0)
        for piece in pieces {
            guard let member = members[piece.name], let solid = scene.solids.first(where: { $0.name == piece.name }) else { continue }
            stood[member.layer.id] = .init(member: member, piece: piece, solid: solid)
        }
        let floor = scene.solids.first { $0.name == LitStage.floorName }.map(LitStage.floorTop)
        return shown.litSparks(in: SparkStage(canvas: canvas, light: light, view: nil, stood: stood), floor: floor)
    }

    @Test func aFileKeepsThemAndOldFilesOpen() throws {
        let part = UUID()
        let made = SparksEffect(kind: .burst, colorHex: "#FF2040", amount: 14, life: 1.2, spread: 70, gravity: -20,
                                brightness: 30, fires: .times, timesMS: [900, 100, 900], part: part, isOn: false)
        let back = try JSONDecoder().decode(LayerEffect.self, from: JSONEncoder().encode(LayerEffect.sparks(made)))
        #expect(back == .sparks(made))
        #expect(made.timesMS == [100, 900])
        let bare = try JSONDecoder().decode(SparksEffect.self, from: Data(#"{"kind":"trail"}"#.utf8))
        #expect(bare == SparksEffect(kind: .trail))
        // What the renderer is told is never in the file.
        let (document, _) = try Self.document([SparksEffect(kind: .trail)])
        let shown = document.drawn(atTimeMS: 1500)
        #expect(shown.shownSparks?.count == 1)
        let text = String(decoding: try JSONEncoder().encode(shown), as: UTF8.self)
        #expect(!text.contains("shownSparks"))
    }

    @Test func aPieceLandsWhereItsKeysBringItToRest() throws {
        let (document, id) = try Self.document([])
        let layer = try #require(document.layer(id: id))
        #expect(layer.landingsMS() == [2000, 4000])
    }

    @Test func anOvershootLandsWhenItArrivesAndAnotherMoveHoldsItUp() throws {
        var (document, id) = try Self.document([])
        _ = try document.agentSetKeys(AgentSetKeys(layer: id.uuidString, property: .position, keys: [
            AgentKey(atMS: 1000, value: .point(CGPoint(x: 200, y: 400))),
            AgentKey(atMS: 2000, value: .point(CGPoint(x: 1120, y: 400))),
            AgentKey(atMS: 2200, value: .point(CGPoint(x: 1095, y: 400))),
            AgentKey(atMS: 2400, value: .point(CGPoint(x: 1100, y: 400)))], replace: true)).get()
        #expect(document.layer(id: id)?.landingsMS() == [2000])
        // Still coming toward the eye: not landed until that ends too.
        _ = try document.agentSetKeys(AgentSetKeys(layer: id.uuidString, property: .depth, keys: [
            AgentKey(atMS: 1500, value: .number(0)), AgentKey(atMS: 2900, value: .number(300))])).get()
        #expect(document.layer(id: id)?.landingsMS() == [2900])
    }

    @Test func aTrailLiesWhereThePieceHasBeen() throws {
        let (document, _) = try Self.document([SparksEffect(kind: .trail, spread: 0, gravity: 0)])
        #expect(try Self.sparks(document, 900) == nil)
        let sparks = try #require(try Self.sparks(document, 1500))
        let ribbon = sparks.streaks.filter(\.isTrail)
        #expect(ribbon.count > 10)
        let unit = LitStage.metresPerPoint(Self.canvas)
        let head = try #require(ribbon.first).from
        let frame = try #require(document.drawn(atTimeMS: 1500).layers.first).frame
        // It starts at the piece, runs back the way it came and stays level.
        #expect(abs(head.x - (Double(frame.midX) - 960) * unit * (LitStage.eyeDistance() - head.z) / LitStage.eyeDistance()) < 1e-6)
        #expect(ribbon.allSatisfy { $0.to.x <= $0.from.x + 1e-9 && abs($0.to.y - head.y) < 1e-6 })
        // No seam: each length starts where the last one ended, as bright.
        for (a, b) in zip(ribbon, ribbon.dropFirst()) {
            #expect((a.to - b.from).length < 1e-9)
            #expect(abs(a.toLight - b.fromLight) < 1e-9)
        }
        #expect(sparks.streaks.contains { !$0.isTrail })
        #expect(!sparks.lights.isEmpty)
        // Long at rest, it has burnt out.
        #expect(try Self.sparks(document, 2900) == nil)
    }

    @Test func aBurstFiresWhenItLandsAndMovesWithTheKey() throws {
        var (document, id) = try Self.document([SparksEffect(kind: .burst, amount: 14)])
        #expect(try Self.sparks(document, 1990) == nil)
        let first = try #require(try Self.sparks(document, 2040))
        #expect(first.streaks.count == 14)
        #expect(try Self.sparks(document, 2000 + 900) == nil)
        _ = try document.agentSetKeys(AgentSetKeys(layer: id.uuidString, property: .position, keys: [
            AgentKey(atMS: 1000, value: .point(CGPoint(x: 200, y: 400))),
            AgentKey(atMS: 1500, value: .point(CGPoint(x: 1100, y: 400)))], replace: true)).get()
        #expect(try Self.sparks(document, 1540) != nil)
        #expect(try Self.sparks(document, 2440) == nil)
    }

    @Test func theSameFileDrawsTheSameSparksAndScrubbingBackShowsTheSameFrame() throws {
        let (document, _) = try Self.document([SparksEffect(kind: .trail), SparksEffect(kind: .burst)])
        let there = try Self.sparks(document, 2100)
        _ = try Self.sparks(document, 4200)
        #expect(try Self.sparks(document, 2100) == there)
        let opened = try JSONDecoder().decode(PhotonzDocument.self, from: JSONEncoder().encode(document))
        #expect(try Self.sparks(opened, 2100) == there)
        // Two bursts of one piece are not the same burst twice.
        let here = try Self.sparks(document, 2060)?.streaks ?? [], later = try Self.sparks(document, 4060)?.streaks ?? []
        #expect(!here.isEmpty && !later.isEmpty)
        #expect(here.map(\.fromLight) != later.map(\.fromLight))
    }

    @Test func everySparkShrinksAndDimsAndNoneSwitchesOff() throws {
        let effect = SparksEffect(kind: .burst, amount: 40, life: 0.8)
        let origin = SparkOrigin(position: Vec3(0, 1, 1), half: Vec3(0.05, 0.05, 0.05))
        // Frame by frame at 60 a second, spark by spark: by its own colour
        // and size, the sum of what is there only ever falls smoothly.
        var last: [Double] = []
        for frame in 0...48 {
            let sparks = effect.burst(from: origin, age: Double(frame) / 60, number: 0, floor: nil, seed: 7)
            let light = sparks.streaks.map { $0.fromLight * $0.fromRadius * $0.fromRadius }.sorted(by: >)
            let total = light.reduce(0, +)
            if let before = last.last { #expect(total <= before + 1e-12) }
            // One gone since the last frame had next to nothing left.
            if frame > 0 {
                let gone = effect.burst(from: origin, age: Double(frame - 1) / 60, number: 0, floor: nil, seed: 7).streaks.count - light.count
                #expect(gone >= 0)
            }
            last.append(total)
        }
        #expect(SparksEffect.glow(0.95) * pow(SparksEffect.size(0.95), 2) < 0.001)
        #expect(last[47] < last[0] * 0.001)
    }

    /// One spark at a time, frame by frame at 60 a second: it only ever
    /// shrinks and dims, and what is left of it in the frame before it goes
    /// is under a hundredth of what it started with. The ad's sparks were
    /// balls held at full light and switched off by an opacity key.
    @Test func oneSparkFadesOutRatherThanSwitchingOff() throws {
        let origin = SparkOrigin(position: Vec3(0, 1, 1), half: Vec3(0.05, 0.05, 0.05))
        for seed in 0..<50 {
            let effect = SparksEffect(kind: .burst, amount: 1, life: 0.6)
            var seen: [LitSpark] = []
            for frame in 0...60 {
                seen += effect.burst(from: origin, age: Double(frame) / 60, number: 0, floor: nil, seed: UInt64(seed)).streaks
            }
            #expect(seen.count > 15)
            for (a, b) in zip(seen, seen.dropFirst()) {
                #expect(b.fromLight < a.fromLight && b.fromRadius < a.fromRadius)
            }
            func left(_ s: LitSpark) -> Double { s.fromLight * s.fromRadius * s.fromRadius }
            #expect(left(try #require(seen.last)) < left(try #require(seen.first)) * 0.01)
        }
    }

    @Test func gravityPullsDownAndTheFloorStopsThem() {
        let origin = SparkOrigin(position: Vec3(0, 0.3, 1), half: Vec3(0.05, 0.05, 0.05))
        func height(_ gravity: Double) -> Double {
            let sparks = SparksEffect(kind: .burst, gravity: gravity).burst(from: origin, age: 0.35, number: 0, floor: 0, seed: 7)
            return sparks.streaks.map(\.from.y).reduce(0, +) / Double(max(sparks.streaks.count, 1))
        }
        #expect(height(100) < height(0))
        #expect(height(-100) > height(0))
        let falling = SparksEffect(kind: .burst, amount: 100, life: 2, gravity: 100)
        for age in stride(from: 0.0, to: 2, by: 0.05) {
            #expect(falling.burst(from: origin, age: age, number: 0, floor: 0, seed: 7).streaks.allSatisfy { $0.from.y >= 0 })
        }
    }

    @Test func aGroupAndAPieceInsideOneAreFollowedToo() throws {
        var (document, id) = try Self.document([SparksEffect(kind: .trail)])
        let layer = try #require(document.layer(id: id))
        // The same piece inside a group that carries it instead.
        var child = layer
        child.motions = nil
        child.time = nil
        child.frame.origin = .zero
        child.turn3D = LayerTurn3D(rotationX: 0, rotationY: 0, depth: 40)
        var group = Layer(name: "group", content: .group(GroupContent(children: [child])), frame: layer.frame)
        group.time = layer.time
        group.motions = layer.motions
        document.layers = [group]
        let inside = try Self.sparks(document, 1500)?.streaks.filter(\.isTrail) ?? []
        #expect(inside.count > 10)
        #expect(inside.allSatisfy { $0.to.x <= $0.from.x })
        id = group.id
        document.updateLayer(id: id) { $0.style.effects = [.sparks(SparksEffect(kind: .trail))] }
        document.updateLayer(id: child.id) { $0.style.effects = [] }
        #expect((try Self.sparks(document, 1500)?.streaks.filter(\.isTrail).count ?? 0) > 10)
    }

    @Test func nothingIsWorkedOutWithoutARealLight() throws {
        let (document, _) = try Self.document([SparksEffect(kind: .trail)], lit: false)
        #expect(document.drawn(atTimeMS: 1500).shownSparks == nil)
    }

    @Test func magnifyingForASharperFrameMovesNothingInTheRoom() throws {
        let (document, _) = try Self.document([SparksEffect(kind: .trail)])
        let shown = document.drawn(atTimeMS: 1500)
        let big = shown.magnified(by: 2)
        #expect(big.shownSparks?.first?.path[3].top.frame.minX == (shown.shownSparks?.first?.path[3].top.frame.minX ?? 0) * 2)
    }

    // MARK: set_sparks

    static func call(_ json: String) -> Result<AgentSparks, AgentToolError> {
        let arguments = try? JSONDecoder().decode(AgentJSON.self, from: Data(json.utf8))
        return AgentTools.request(tool: "set_sparks", arguments: arguments ?? .null).flatMap {
            guard case .setSparks(_, let call) = $0 else { return .failure(AgentToolError("not it")) }
            return .success(call)
        }
    }

    @Test func oneCallGivesATrailAndTwelveBursts() throws {
        var (document, id) = try Self.document([])
        let at = (0..<12).map { "\(1.0 + Double($0) * 0.5)" }.joined(separator: ",")
        let call = try Self.call(##"{"layer":"\##(id)","trail":{"amount":10,"color":"#FF8800"},"burst":{"amount":14,"at":[\##(at)]}}"##).get()
        #expect(try document.agentSetSparks(call, grid: nil).get() == id)
        let effects = try #require(document.layer(id: id)).style.effects.compactMap(\.sparks)
        #expect(effects.map(\.kind) == [.trail, .burst])
        #expect(effects.map(\.amount) == [10, 14])
        #expect(effects[0].colorHex == "#FF8800")
        #expect(effects[1].timesMS.count == 12)
        let lit = try #require(document.layer(id: id))
        let read = try #require(AgentDocumentRead.effectSettings(of: lit, in: document))
        #expect(read.map(\.kind) == ["trail", "burst"])
        #expect(read[1].firesAt?.first == 1)
        // Said again, the same two change; nothing is added.
        _ = try document.agentSetSparks(try Self.call(#"{"layer":"\#(id)","trail":false,"burst":{"fires":"landings"}}"#).get(), grid: nil).get()
        let left = try #require(document.layer(id: id)).style.effects.compactMap(\.sparks)
        #expect(left.count == 1 && left[0].fires == .landing && left[0].amount == 14)
    }

    @Test func itSaysWhatIsWrong() throws {
        var (dark, id) = try Self.document([], lit: false)
        let call = try Self.call(#"{"layer":"\#(id)","trail":true}"#).get()
        guard case .failure(let why) = dark.agentSetSparks(call, grid: nil) else { Issue.record("made in the dark"); return }
        #expect(why.message.contains("set_light"))
        guard case .failure = Self.call(#"{"layer":"x"}"#) else { Issue.record("nothing said"); return }
        guard case .failure = Self.call(#"{"layer":"x","burst":{"fires":"beats","at":[1]}}"#) else { Issue.record("both said"); return }
        var (document, other) = try Self.document([])
        guard case .failure(let beats) = document.agentSetSparks(try Self.call(#"{"layer":"\#(other)","burst":{"fires":"beats"}}"#).get(), grid: nil)
        else { Issue.record("no music"); return }
        #expect(beats.message.contains("music"))
    }

    @Test func aBurstOnTheMusicFiresOnItsBeats() throws {
        var (document, id) = try Self.document([])
        let beats = (0..<16).map { MusicGrid.Beat(ms: 500 + $0 * 500, bar: $0 / 4 + 1, beat: $0 % 4 + 1) }
        let grid = MusicGrid(layerID: UUID(), bpm: 120, beatsPerBar: 4, beats: beats, sections: [], barEnergy: [], tempoChanges: [])
        _ = try document.agentSetSparks(try Self.call(#"{"layer":"\#(id)","burst":{"fires":"bars"}}"#).get(), grid: grid).get()
        #expect(document.layer(id: id)?.style.effects.first?.sparks?.timesMS == [500, 2500, 4500, 6500])
        #expect(try Self.sparks(document, 2600) != nil)
    }

    @Test func aBarCanBeWrittenAsAMoment() throws {
        let said = try JSONDecoder().decode(AgentJSON.self, from: Data(#"{"layer":"x","burst":{"at":[1,"bar 2 beat 1"]}}"#.utf8))
        guard case .success(.musicTime) = AgentTools.request(tool: "set_sparks", arguments: said) else {
            Issue.record("the bar was not counted"); return
        }
    }

    @Test("A spark's colour deepens as it cools and keeps its brightest part")
    func aSparkCoolsToItsOwnDeeperColour() {
        let gold = Vec3(1, 0.7, 0.28)
        #expect(SparksEffect.cooled(gold, 0) == gold)
        let late = SparksEffect.cooled(gold, 1)
        #expect(late.x == 1 && late.y < 0.5 && late.z < 0.1)
        #expect(SparksEffect.cooled(Vec3(0.5, 0.5, 0.5), 1) == Vec3(0.5, 0.5, 0.5))
    }

    // MARK: Clocks, groups, laps and several at once

    /// What the burst at `index` of the sources is doing at a moment.
    private static func ages(_ document: PhotonzDocument, _ ms: Int) -> [Int] {
        (document.drawn(atTimeMS: ms).shownSparks ?? []).flatMap { $0.bursts.map(\.1.ageMS) }
    }

    @Test func aBurstOnASpedUpClipGoesOffAndFadesInRealTime() throws {
        var (document, id) = try Self.document([SparksEffect(kind: .burst, life: 0.8)])
        document.updateLayer(id: id) {
            $0.setClipPieces(ClipPieces(pieces: [ClipPiece(sourceInMS: 0, lengthMS: 5000, speedPercent: 200)], sourceLengthMS: 10_000))
        }
        // Lands at 2 s of its own clock, which plays at 1 s.
        #expect(Self.ages(document, 1200) == [200])
        #expect(Self.ages(document, 1600) == [600])
        #expect(Self.ages(document, 900).isEmpty)
        let layer = try #require(document.layer(id: id))
        #expect(AgentDocumentRead.effectSettings(of: layer, in: document)?.first?.firesAt == [1, 2])
    }

    /// Two cards in a group that plays for ten seconds.
    private static func grouped(_ change: (inout Layer, inout Layer) -> Void = { _, _ in }) -> (PhotonzDocument, group: UUID, child: UUID) {
        func card(_ x: CGFloat) -> Layer {
            Layer(name: "card", content: .annotation(AnnotationContent(shape: .rectangle, colorHex: "#FFFFFF")),
                  frame: CGRect(x: x, y: 0, width: 100, height: 100))
        }
        var child = card(300)
        var group = Layer(name: "pair", content: .group(GroupContent(children: [])), frame: CGRect(x: 200, y: 400, width: 0, height: 0))
        group.time = LayerTime(inMS: 0, outMS: 10_000)
        change(&group, &child)
        let id = child.id
        group.content = .group(GroupContent(children: [card(0), child]))
        var document = PhotonzDocument(canvasSize: canvas, layers: [group])
        document.durationMS = 10_000
        var light = SceneLight(haze: 0)
        light.real = .spot
        document.light = light
        return (document, group.id, id)
    }

    @Test func aPartSlidAlongTimeBurstsWhenItLandsNotBefore() throws {
        var (document, _, child) = Self.grouped { $1.style.effects = [.sparks(SparksEffect(kind: .burst))] }
        _ = try document.agentSetKeys(AgentSetKeys(layer: child.uuidString, property: .depth, keys: [
            AgentKey(atMS: 1000, value: .number(300)), AgentKey(atMS: 2000, value: .number(0))])).get()
        #expect(Self.ages(document, 2100) == [100])
        document.updateLayer(id: child) { $0.partTime = LayerPartTime(fromMS: 0, toMS: 9000, shiftMS: 500) }
        #expect(Self.ages(document, 2100).isEmpty)
        #expect(Self.ages(document, 2600) == [100])
        // A moment set at the playhead is that moment.
        document.updateLayer(id: child) { $0.style.effects = [] }
        document.toggleBurst(layer: child, atMS: 4000)
        #expect(Self.ages(document, 4100) == [100])
        #expect(AgentDocumentRead.effectSettings(of: try #require(document.layer(id: child)), in: document)?.first?.firesAt == [4])
    }

    @Test func aGroupsTrailAndBurstLastThroughItLandingFlat() throws {
        var (document, group, _) = Self.grouped { group, _ in
            group.style.effects = [.sparks(SparksEffect(kind: .trail)),
                                   .sparks(SparksEffect(kind: .burst, fires: .times, timesMS: [1900, 2950]))]
        }
        _ = try document.agentSetKeys(AgentSetKeys(layer: group.uuidString, property: .depth, keys: [
            AgentKey(atMS: 1000, value: .number(600)), AgentKey(atMS: 2000, value: .number(0)),
            AgentKey(atMS: 3000, value: .number(0)), AgentKey(atMS: 4000, value: .number(600))])).get()
        for ms in [1990, 2000, 2100] {
            let lit = try #require(try Self.sparks(document, ms), "at \(ms)")
            #expect(lit.streaks.contains { $0.isTrail }, "the trail at \(ms)")
            #expect(lit.streaks.filter { !$0.isTrail }.count > 20, "the burst at \(ms)")
        }
        // Gone off flat, still burning as it lifts again.
        #expect(try #require(try Self.sparks(document, 3100)).streaks.filter { !$0.isTrail }.count > 20)
    }

    @Test func aPieceInAFlatGroupShedsFromWhereItStands() throws {
        let trail = LayerEffect.sparks(SparksEffect(kind: .burst, fires: .times, timesMS: [1000]))
        let (document, _, child) = Self.grouped { $1.style.effects = [trail] }
        // The same id, as a piece's id picks which way its sparks fly.
        var alone = Layer(id: child, name: "card", content: .annotation(AnnotationContent(shape: .rectangle, colorHex: "#FFFFFF")),
                          frame: CGRect(x: 500, y: 400, width: 100, height: 100))
        alone.time = LayerTime(inMS: 0, outMS: 10_000)
        alone.style.effects = [trail]
        var single = document
        single.layers = [alone]
        func middle(_ d: PhotonzDocument) throws -> Vec3 {
            let all = try #require(try Self.sparks(d, 1010)).streaks.map(\.to)
            return all.reduce(Vec3.zero, +) * (1 / Double(all.count))
        }
        #expect((try middle(document) - middle(single)).length < 0.05)
    }

    @Test func aLongTrailOnABusyPieceRunsItsWholeLife() throws {
        var (document, id) = try Self.document([SparksEffect(kind: .trail, life: 3)])
        _ = try document.agentSetKeys(AgentSetKeys(layer: id.uuidString, property: .position, keys: (0...200).map { k in
            AgentKey(atMS: k * 33, value: .point(CGPoint(x: 200 + Double(k) * 5, y: 400 + 60 * sin(Double(k) / 5))))
        }, replace: true)).get()
        let path = try #require(document.drawn(atTimeMS: 6000).shownSparks?.first?.path)
        #expect(path.count <= 90)
        #expect(path.last?.ageMS == 3000)
        // ...with no long gap anywhere in it.
        #expect(zip(path, path.dropFirst()).allSatisfy { $1.ageMS - $0.ageMS <= 100 })
    }

    @Test func aJumpDrawsNoBarAcrossTheRoom() throws {
        // A loop's lap: from its last key straight back to its first.
        var (document, id) = try Self.document([SparksEffect(kind: .trail)])
        document.durationMS = nil
        document.updateLayer(id: id) { $0.time = nil }
        document.motionCycleMS = 2000
        let shown = document.moved(toMotionTimeMS: 2100)
        #expect(shown.shownSparks?.isEmpty == false)
        // A held key: there one frame, here the next.
        var (held, other) = try Self.document([SparksEffect(kind: .trail)])
        _ = try held.agentSetKeys(AgentSetKeys(layer: other.uuidString, property: .position, keys: [
            AgentKey(atMS: 1000, value: .point(CGPoint(x: 200, y: 400)), curve: .steps(1)),
            AgentKey(atMS: 2000, value: .point(CGPoint(x: 1100, y: 400)))], replace: true)).get()
        let ribbon = (try Self.sparks(held, 2100)?.streaks ?? []).filter(\.isTrail)
        #expect(ribbon.allSatisfy { ($0.from - $0.to).length < 0.2 })
    }

    @Test func aRowReachesOnlyItsOwnKind() throws {
        var (document, id) = try Self.document([SparksEffect(kind: .trail)])
        let copy = try #require(document.layer(id: id))
        var other = Layer(name: "other", content: copy.content, frame: copy.frame)
        other.style.effects = [.sparks(SparksEffect(kind: .burst))]
        document.layers.append(other)
        let rows = document.layerEffectRows(layerIDs: [id, other.id])
        #expect(Set(rows.map(\.id)).count == rows.count)
        let picked = document.layerStyleSelection(layerIDs: [id, other.id])
        #expect(picked.sparks(at: 0, kind: .trail).layerIDs == [id])
        #expect(picked.sparks(at: 0, kind: .burst).layerIDs == [other.id])
    }

    @Test func takingATrailOffKeepsTheOtherEffectsSavedStyles() throws {
        var (document, id) = try Self.document([SparksEffect(kind: .trail)])
        let saved = UUID()
        document.updateLayer(id: id) {
            $0.style.effects.append(.glow(GlowEffect()))
            $0.bindEffectStyle(saved, forEffectAt: 1)
        }
        _ = try document.agentSetSparks(try Self.call(#"{"layer":"\#(id)","trail":false}"#).get(), grid: nil).get()
        #expect(document.layer(id: id)?.effectStyleID(forEffectAt: 0) == saved)
    }

    @Test func pickingSetTimesAgainKeepsThem() {
        var burst = SparksEffect(kind: .burst, fires: .times, timesMS: [100, 900, 1700])
        burst.fire(.times, beats: [], at: 5000)
        #expect(burst.timesMS == [100, 900, 1700])
        burst.fire(.beat, beats: [0, 500, 1000], at: 5000)
        #expect(burst.fires == .beat && burst.timesMS == [0, 500, 1000])
        // The beats become moments of its own, to take one out or add one.
        burst.fire(.times, beats: [], at: 5000)
        #expect(burst.fires == .times && burst.timesMS == [0, 500, 1000])
        burst.fire(.landing, beats: [], at: 5000)
        #expect(burst.timesMS.isEmpty)
        burst.fire(.times, beats: [], at: 5000)
        #expect(burst.timesMS == [5000])
    }
}
