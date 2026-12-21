import Foundation
@testable import PhotonzCore
import Testing

/// Floors laid as one setting, finishes over the grain, and grain that runs
/// along a timber (`realistic-wood-species-grain-cuts-and-finishes-p`).
@Suite("Floors and finishes")
struct BoardLayoutTests {

    static func pattern(_ fill: (inout MaterialPattern.Change) -> Void, over: MaterialPattern? = nil) -> MaterialPattern {
        var change = MaterialPattern.Change()
        fill(&change)
        return change.applied(to: over, on: .rawWood)
    }

    @Test func layoutsAreSaidLoosely() {
        #expect(BoardLayout(named: "Herringbone") == .herringbone)
        #expect(BoardLayout(named: "wide plank") == .widePlank)
        #expect(BoardLayout(named: "parquet") == .basketweave)
        #expect(BoardLayout(named: "end grain block") == .block)
        #expect(BoardLayout(named: "Hungarian Point") == .chevron)
        #expect(BoardLayout(named: "spiral") == nil)
    }

    @Test func aLayoutLaysBoardsAtItsUsualSizeAndKeepsTheWood() {
        let walnut = Self.pattern { $0.species = .walnut; $0.finish = .oiled }
        let laid = Self.pattern({ $0.layout = .herringbone }, over: walnut)
        #expect(laid.kind == .stripes)
        #expect(laid.layout == .herringbone)
        #expect(laid.size == BoardLayout.herringbone.usual.size)
        #expect(laid.wood?.species == .walnut)
        #expect(laid.wood?.finish == .oiled)
        // A size said with it wins, and saying it again keeps that size.
        let small = Self.pattern({ $0.layout = .chevron; $0.size = 0.06 }, over: walnut)
        #expect(small.size == 0.06)
        #expect(Self.pattern({ $0.layout = .chevron }, over: small).size == 0.06)
    }

    @Test func aBlockFloorStandsItsBoardsOnEndAndAPlankOneLaysThemFlat() {
        let block = Self.pattern { $0.species = .whiteOak; $0.layout = .block }
        #expect(block.wood?.cut == .end)
        #expect(Self.pattern({ $0.layout = .plank }, over: block).wood?.cut == .plain)
    }

    @Test func aTintAloneIsAStainAndPaintKeepsItsTint() {
        let stained = Self.pattern { $0.species = .pine; $0.tintHex = "#224466" }
        #expect(stained.wood?.finish == .stained)
        let painted = Self.pattern { $0.species = .pine; $0.finish = .painted; $0.tintHex = "#224466" }
        #expect(painted.wood?.finish == .painted)
        #expect(painted.wood?.tintHex == "#224466")
        let other = Self.pattern({ $0.species = .oakLike }, over: painted)
        #expect(other.wood?.finish == .painted, "changing the wood keeps what was done to it")
    }

    static func luma(_ hex: String) -> Double { LitColor.rgb(hex).dot(Vec3(0.2126, 0.7152, 0.0722)) }

    @Test func everyFinishKeepsTheGrainDarkerThanTheWood() {
        for species in WoodSpecies.allCases {
            let n = species.numbers
            for finish in WoodFinish.allCases {
                let c = finish.colours(light: n.lightHex, dark: n.darkHex, tint: nil)
                #expect(Self.luma(c.dark) < Self.luma(c.light), "\(species) \(finish): the grain is lost")
            }
        }
    }

    @Test func finishesDoWhatTheySay() {
        let n = WoodSpecies.whiteOak.numbers
        func light(_ f: WoodFinish, _ tint: String? = nil) -> String { f.colours(light: n.lightHex, dark: n.darkHex, tint: tint).light }
        #expect(light(.raw) == n.lightHex)
        #expect(Self.luma(light(.oiled)) < Self.luma(n.lightHex), "oil wets it deeper")
        #expect(Self.luma(light(.whitewashed)) > Self.luma(n.lightHex), "whitewash pales it")
        let grey = LitColor.rgb(light(.weathered)), raw = LitColor.rgb(n.lightHex)
        #expect(grey.x - grey.z < (raw.x - raw.z) * 0.6, "weather takes the colour out")
        let blue = LitColor.rgb(light(.stained, "#1F3F8F"))
        #expect(blue.z > blue.x, "a blue stain is blue")
    }

    @Test func glossIsAClearCoatAndRawIsNot() {
        func dressed(_ f: WoodFinish) -> LitMaterial {
            let p = Self.pattern { $0.species = .walnut; $0.finish = f }
            return LitMaterial(colorHex: "#808080").laid(p, placement: nil)
        }
        #expect(dressed(.gloss).clearcoat > 0.8)
        #expect(dressed(.raw).clearcoat == 0)
        #expect(dressed(.satin).clearcoat < dressed(.gloss).clearcoat || dressed(.satin).surface != dressed(.gloss).surface)
    }

    @Test func oldDocumentsReadAndNewOnesSurviveSaving() throws {
        let p = Self.pattern { $0.species = .cherry; $0.finish = .stained; $0.tintHex = "#402010"; $0.layout = .versailles }
        #expect(try JSONDecoder().decode(MaterialPattern.self, from: JSONEncoder().encode(p)) == p)
        var place = MaterialPlacement(turn: 45)
        place.start = .left
        #expect(try JSONDecoder().decode(MaterialPlacement.self, from: JSONEncoder().encode(place)) == place)
        let old = ##"{"turn":30,"shiftAlong":0,"shiftAcross":0.1}"##
        let read = try JSONDecoder().decode(MaterialPlacement.self, from: Data(old.utf8))
        #expect(read.start == nil && read.timber == nil)
    }

    // MARK: Starting at a wall

    @Test func theFirstBoardsEdgeLiesOnTheChosenWall() {
        let floor = [Vec3(-2, 0, -1.5), Vec3(3, 0, -1.5), Vec3(3, 0, 2.5), Vec3(-2, 0, 2.5)]
        for (side, at) in [(PatternStart.left, Vec3(-2, 0, 0)), (.right, Vec3(3, 0, 0)), (.back, Vec3(0, 0, -1.5)), (.front, Vec3(0, 0, 2.5))] {
            for turn in [0.0, 90] {
                var place = MaterialPlacement(turn: turn)
                place.start = side
                let begun = place.started(at: floor)
                let q = begun.patternPoint(at, size: 0.14, facing: nil)
                // The wall lies on a board's edge: a whole number along or across.
                let way = side.way(facing: Vec3(0, 1, 0)), a = begun.axes(facing: nil)
                let v = abs(way.dot(a.across)) > 0.5 ? q.y : q.x
                #expect(abs(v) < 1e-9, "\(side) at \(turn): \(v)")
            }
        }
    }

    // MARK: The agent's words

    @Test func setModelReadsFinishTintLayoutAndStart() throws {
        let c = try AgentPatternTests.call(#"""
        {"layer":"L","pattern":{"species":"walnut","layout":"herringbone","finish":"stained","tint":"#402010","start":"left"}}
        """#)
        #expect(c.pattern?.layout == .herringbone)
        #expect(c.pattern?.finish == .stained)
        #expect(c.pattern?.tintHex == "#402010")
        #expect(c.pattern?.start == .some(.left))
        for (words, wanted) in [(#"{"layout":"spiral"}"#, "herringbone"), (#"{"finish":"sticky"}"#, "whitewashed"),
                                (#"{"start":"up"}"#, "left"), (#"{"tint":"red"}"#, "#RRGGBB")] {
            let said = try AgentModelTests.refusal("set_model", #"{"layer":"L","pattern":\#(words)}"#)
            #expect(said?.contains(wanted) == true, "\(words) refused with: \(said ?? "nothing")")
        }
    }

    @Test func readDocumentSaysTheFloorAndAStartComesOff() throws {
        var (doc, model) = AgentPatternTests.doc()
        func lay(_ json: String) throws { try doc.agentSetModel(try AgentPatternTests.call(json)).get() }
        let id = model.id.uuidString
        try lay(#"{"layer":"\#(id)","material":"raw-wood","pattern":{"species":"ash","layout":"chevron","finish":"painted","start":"back"},"turn":90}"#)
        func read() throws -> AgentDocumentRead.PatternRead {
            let layer = try #require(doc.layer(id: model.id))
            return try #require(AgentDocumentRead.model(of: layer)?.materials?.first?.pattern)
        }
        let p = try read()
        #expect(p.layout == "chevron" && p.finish == "painted" && p.start == "back")
        #expect(p.tint == WoodFinish.painted.standardTint)
        try lay(#"{"layer":"\#(id)","pattern":{"start":"none"}}"#)
        #expect(try read().start == nil)
        #expect(try read().layout == "chevron")
    }
}

/// Which way a piece of timber runs, read off its triangles.
@Suite("Grain along a timber")
struct MaterialTimberTests {

    struct Mesh {
        var corners: [Vec3] = [], normals: [Vec3] = [], surface: [Int] = []

        mutating func quad(_ a: Vec3, _ b: Vec3, _ c: Vec3, _ d: Vec3, _ s: Int) {
            let n = (b - a).cross(c - a).normalized
            corners += [a, b, c, a, c, d]
            normals += Array(repeating: n, count: 6)
            surface += [s, s]
        }

        /// A box, its six sides surfaces `first` to `first + 5`, turned by `turned`.
        mutating func box(_ low: Vec3, _ high: Vec3, first: Int, turned: (Vec3) -> Vec3 = { $0 }) {
            func p(_ x: Bool, _ y: Bool, _ z: Bool) -> Vec3 {
                turned(Vec3(x ? high.x : low.x, y ? high.y : low.y, z ? high.z : low.z))
            }
            quad(p(true, false, false), p(true, true, false), p(true, true, true), p(true, false, true), first)
            quad(p(false, false, false), p(false, false, true), p(false, true, true), p(false, true, false), first + 1)
            quad(p(false, true, false), p(false, true, true), p(true, true, true), p(true, true, false), first + 2)
            quad(p(false, false, false), p(true, false, false), p(true, false, true), p(false, false, true), first + 3)
            quad(p(false, false, true), p(true, false, true), p(true, true, true), p(false, true, true), first + 4)
            quad(p(false, false, false), p(false, true, false), p(true, true, false), p(true, false, false), first + 5)
        }

        func found(part: (Int) -> Int = { _ in 0 }) -> [Int: MaterialPlacement.Timber] {
            TimberFinder.timbers(corners: corners, normals: normals, surface: surface, wanted: Set(surface), part: part)
        }
    }

    /// A flat frame standing in x and y: `w` by `h` outside, members `m` wide,
    /// 3 cm deep, with a sill or without.
    static func frame(w: Double, h: Double, m: Double, sill: Bool) -> Mesh {
        var mesh = Mesh()
        let low = sill ? m : 0.0
        for (z, s) in [(0.0, 0), (0.03, 1)] {
            mesh.quad(Vec3(0, 0, z), Vec3(m, 0, z), Vec3(m, h, z), Vec3(0, h, z), s)
            mesh.quad(Vec3(w - m, 0, z), Vec3(w, 0, z), Vec3(w, h, z), Vec3(w - m, h, z), s)
            mesh.quad(Vec3(m, h - m, z), Vec3(w - m, h - m, z), Vec3(w - m, h, z), Vec3(m, h, z), s)
            if sill { mesh.quad(Vec3(m, 0, z), Vec3(w - m, 0, z), Vec3(w - m, low, z), Vec3(m, low, z), s) }
        }
        mesh.quad(Vec3(0, 0, 0), Vec3(0, 0, 0.03), Vec3(0, h, 0.03), Vec3(0, h, 0), 2)
        mesh.quad(Vec3(w, 0, 0), Vec3(w, 0, 0.03), Vec3(w, h, 0.03), Vec3(w, h, 0), 2)
        mesh.quad(Vec3(0, h, 0), Vec3(0, h, 0.03), Vec3(w, h, 0.03), Vec3(w, h, 0), 2)
        return mesh
    }

    @Test func aBeamAPostAndARafterEachRunAlongTheirLength() throws {
        let slope = 35 * Double.pi / 180
        let rafter: (Vec3) -> Vec3 = { Vec3($0.x * cos(slope) - $0.y * sin(slope), $0.x * sin(slope) + $0.y * cos(slope), $0.z) }
        let cases: [(low: Vec3, high: Vec3, turned: (Vec3) -> Vec3, way: Vec3)] = [
            (Vec3(0, 2, 0), Vec3(4, 2.2, 0.15), { $0 }, Vec3(1, 0, 0)),
            (Vec3(0, 0, 0), Vec3(0.12, 2.4, 0.12), { $0 }, Vec3(0, 1, 0)),
            (Vec3(0, 0, 0), Vec3(0.1, 0.1, 3), { $0 }, Vec3(0, 0, 1)),
            (Vec3(0, 0, 0), Vec3(3, 0.15, 0.08), rafter, Vec3(cos(slope), sin(slope), 0)),
        ]
        for c in cases {
            var mesh = Mesh()
            mesh.box(c.low, c.high, first: 0, turned: c.turned)
            let found = mesh.found()
            #expect(found.count == 6)
            let t = try #require(found[0])
            #expect(abs(abs(t.along.dot(c.way)) - 1) < 1e-6, "runs \(t.along), not \(c.way)")
            #expect(t.isMember)
            #expect(found.values.allSatisfy { $0 == t }, "every side is of one length of wood")
        }
    }

    @Test func aTableTopAndAFloorAreBoardsNotOneTimber() throws {
        var mesh = Mesh()
        mesh.box(Vec3(0, 0, 0), Vec3(1.8, 0.04, 0.9), first: 0)
        let t = try #require(mesh.found()[0])
        #expect(!t.isMember)
        let boards = BoardLayoutTests.pattern { $0.species = .walnut }
        #expect(boards.cut(as: t).kind == .stripes)
    }

    @Test func aSpeciesOnAMemberIsOneLogUnlessBoardsWereLaidOnPurpose() throws {
        var mesh = Mesh()
        mesh.box(Vec3(0, 0, 0), Vec3(3, 0.2, 0.15), first: 0)
        let t = try #require(mesh.found()[0])
        let oak = BoardLayoutTests.pattern { $0.species = .whiteOak }
        #expect(oak.cut(as: t).kind == .rings)
        #expect(oak.cut(as: t).size == oak.grain)
        #expect(BoardLayoutTests.pattern { $0.species = .whiteOak; $0.layout = .plank }.cut(as: t).kind == .stripes)
        #expect(MaterialPattern(kind: .stripes, on: .rawWood).cut(as: t).kind == .stripes, "boards of no species stay boards")
    }

    @Test func partsThatTouchAreTwoLogsAndPiecesOfOnePartTooWhenTheyStandApart() throws {
        var mesh = Mesh()
        mesh.box(Vec3(0, 0, 0), Vec3(0.1, 2, 0.1), first: 0)
        mesh.box(Vec3(0, 2, 0), Vec3(2, 2.1, 0.1), first: 6)
        let split = mesh.found(part: { $0 / 6 })
        let post = try #require(split[0]), beam = try #require(split[6])
        #expect(abs(post.along.y) > 0.99 && abs(beam.along.x) > 0.99)
        #expect(post.number != beam.number)
        var legs = Mesh()
        legs.box(Vec3(0, 0, 0), Vec3(0.05, 0.7, 0.05), first: 0)
        legs.box(Vec3(1, 0, 0), Vec3(1.05, 0.7, 0.05), first: 6)
        let found = legs.found()
        #expect(found[0]?.number != found[6]?.number, "two legs of one table are cut from different places")
    }

    @Test(arguments: [0.003, 0.008, 0.02]) func aMouldedCasingIsStillAFrame(bevel: Double) throws {
        // Every edge of a real casing is eased or moulded, so nothing at its
        // very outline looks straight out.
        let w = 1.04, h = 2.17, m = 0.09, deep = 0.024
        let outer = [(0.0, 0.0), (0.0, h), (w, h), (w, 0.0)], inner = [(m, 0.0), (m, h - m), (w - m, h - m), (w - m, 0.0)]
        func at(_ k: Int, _ t: Double, _ z: Double) -> Vec3 {
            Vec3(outer[k].0 + (inner[k].0 - outer[k].0) * t, outer[k].1 + (inner[k].1 - outer[k].1) * t, z)
        }
        let rings: [(Double, Double)] = [(0, 0), (0, deep - bevel), (bevel / m, deep), (1 - bevel / m, deep), (1, deep - bevel), (1, 0)]
        var mesh = Mesh()
        for k in 0..<3 {
            for r in 0..<5 {
                mesh.quad(at(k, rings[r].0, rings[r].1), at(k + 1, rings[r].0, rings[r].1),
                          at(k + 1, rings[r + 1].0, rings[r + 1].1), at(k, rings[r + 1].0, rings[r + 1].1), 0)
            }
        }
        let t = try #require(mesh.found()[0])
        let frame = try #require(t.frame, "a casing with a \(bevel * 1000) mm eased edge is a frame")
        #expect(frame.members.nonzeroBitCount == 3)
        #expect(abs(max(frame.ends, frame.sides) - m) < 0.03)
    }

    @Test func aPictureFrameHasFourMembersAndADoorCasingThree() throws {
        let picture = try #require(Self.frame(w: 0.6, h: 0.8, m: 0.05, sill: true).found()[0]?.frame)
        #expect(picture.members == 15)
        #expect(abs(picture.ends - 0.05) < 0.012 && abs(picture.sides - 0.05) < 0.012)
        let casing = try #require(Self.frame(w: 0.95, h: 2.1, m: 0.09, sill: false).found()[0]?.frame)
        #expect(casing.members.nonzeroBitCount == 3)
        var solid = Mesh()
        solid.box(Vec3(0, 0, 0), Vec3(0.9, 2, 0.04), first: 0)
        #expect(solid.found()[0]?.frame == nil, "a door is no frame")
    }
}
