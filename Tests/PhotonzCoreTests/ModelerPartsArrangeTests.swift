import Foundation
@testable import PhotonzCore
import Testing

/// Parts carried, copied and shared (`ModelerPartsArrange.swift`): a group
/// moved whole, a window made a component and copied, a copy made unique,
/// and the arrange list an agent sends.
@Suite("Modeler parts arranged")
struct ModelerPartsArrangeTests {

    static func ref() -> ModelRef { ModelRef(fileExtension: ModeledSolid.fileExtension) }

    static func corners(_ body: ModelerBody) -> [Vec3] {
        body.vertices.values.map(\.position).sorted { a, b in
            a.x != b.x ? a.x < b.x : a.y != b.y ? a.y < b.y : a.z < b.z
        }
    }

    static func same(_ a: [Vec3], _ b: [Vec3]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { ($0 - $1).length < 1e-9 }
    }

    // MARK: Where a copy stands after it is carried

    @Test func aCopyMovedKeepsItsBodyAndMovesItsPlace() throws {
        let shared = try ModelerPartsTests.box(at: Vec3(1, 0, 0), width: 1, depth: 0.2, height: 1)
        let start = ModelerPartPlace(offset: Vec3(0, 0, 2), turn: 0)
        let motions: [ModelerMotion] = [
            .move(Vec3(0.5, 0.1, -3)),
            .rotate(centre: Vec3(2, 0, 1), axis: Vec3(0, 1, 0), degrees: 90),
            .rotate(centre: Vec3(-1, 4, 0), axis: Vec3(0, -1, 0), degrees: 30),
        ]
        for motion in motions {
            let place = try #require(start.moved(by: motion))
            var expected = try shared.placed(at: start)
            try expected.moveWhole(motion)
            let got = try shared.placed(at: place)
            #expect(Self.same(Self.corners(got), Self.corners(expected)), "\(motion)")
        }
    }

    @Test func aCopyCannotBeStretchedOrTippedAlone() {
        let start = ModelerPartPlace.identity
        #expect(start.moved(by: .scale(centre: .zero, factors: Vec3(2, 2, 2))) == nil)
        #expect(start.moved(by: .rotate(centre: .zero, axis: Vec3(1, 0, 0), degrees: 90)) == nil)
    }

    // MARK: Copying a row whole

    @Test func copyingAGroupCopiesEveryRowWithNewIdsAboveTheOriginal() throws {
        let frame = ModelerPart(name: "Frame", body: Self.ref())
        let glass = ModelerPart(name: "Glass", body: Self.ref())
        let window = ModelerPart(group: "Window", children: [frame, glass])
        let wall = ModelerPart(name: "Wall", body: Self.ref())
        var tree = ModelerPartTree([wall, window])
        var touched: [String] = []
        let copy = try #require(tree.duplicate(window.id) { part in
            touched.append(part.name)
            return true
        })
        #expect(touched == ["Frame", "Glass"])
        #expect(tree.rows.map(\.name) == ["Wall", "Window 2", "Window"])
        let made = try #require(tree.node(copy))
        let kids = try #require(made.children)
        #expect(kids.map(\.name) == ["Frame", "Glass"])
        #expect(Set(kids.map(\.id)).isDisjoint(with: [frame.id, glass.id]))
        #expect(made.id != window.id)
        // The bodies are the same refs until the caller moves them.
        #expect(kids.map(\.body) == [frame.body, glass.body])
    }

    @Test func aCopyThatCannotFollowLeavesTheTreeAsItWas() {
        let part = ModelerPart(name: "Door", body: Self.ref())
        var tree = ModelerPartTree([part])
        let before = tree
        #expect(tree.duplicate(part.id) { _ in false } == nil)
        #expect(tree == before)
    }

    // MARK: Components

    @Test func makeComponentOnAGroupSharesEachPartInIt() {
        let frame = ModelerPart(name: "Frame", body: Self.ref())
        let glass = ModelerPart(name: "Glass", body: Self.ref())
        let window = ModelerPart(group: "Window", children: [frame, glass])
        var tree = ModelerPartTree([window])
        let made = tree.makeComponent(window.id)
        #expect(made.count == 2)
        #expect(tree.node(frame.id)?.component != nil)
        #expect(tree.node(frame.id)?.component != tree.node(glass.id)?.component)
        // Again: nothing new.
        #expect(tree.makeComponent(window.id).isEmpty)
        #expect(tree.isComponent(window.id))
    }

    @Test func copiesOfAComponentGroupFollowAnEditToOne() throws {
        let frame = ModelerPart(name: "Frame", body: Self.ref())
        let window = ModelerPart(group: "Window", children: [frame])
        var tree = ModelerPartTree([window])
        tree.makeComponent(window.id)
        let copy = try #require(tree.duplicate(window.id) { part in
            part.place = part.place?.moved(by: .move(Vec3(2, 0, 0))) ?? ModelerPartPlace(offset: Vec3(2, 0, 0))
            return true
        })
        let copiedFrame = try #require(tree.node(copy)?.children?.first)
        #expect(copiedFrame.component == tree.node(frame.id)?.component)
        // Changing one copy's body changes them all.
        let edited = Self.ref()
        let component = try #require(copiedFrame.component)
        tree.setComponentBody(component, to: edited)
        #expect(tree.node(frame.id)?.body == edited)
        #expect(tree.node(copiedFrame.id)?.body == edited)
        #expect(tree.node(copiedFrame.id)?.place?.offset == Vec3(2, 0, 0))
    }

    @Test func makeUniqueGivesACopyItsOwnBodyAndStopsFollowing() throws {
        var a = ModelerPart(name: "Window", body: Self.ref())
        a.component = UUID()
        var b = ModelerPart(name: "Window 2", body: a.body ?? Self.ref())
        b.component = a.component
        b.place = ModelerPartPlace(offset: Vec3(3, 0, 0))
        var tree = ModelerPartTree([a, b])
        let own = Self.ref()
        #expect(tree.makeUnique(b.id) { _ in own })
        #expect(tree.node(b.id)?.component == nil)
        #expect(tree.node(b.id)?.place == nil)
        #expect(tree.node(b.id)?.body == own)
        #expect(tree.node(a.id)?.component != nil)
        // A part that is no copy has nothing to make unique.
        #expect(!tree.makeUnique(b.id) { _ in own })
    }

    // MARK: Parts never merge

    /// Boxes stacked and pushed against each other as parts, then drawn
    /// and pushed on at random: the assembly always has exactly the faces
    /// of its parts added up (0 merges across parts), and work in one part
    /// leaves every other part's corners where they were.
    @Test func partsThatTouchNeverMerge() throws {
        var rng = SplitMix(seed: 0x9A27)
        var merges = 0
        for _ in 0..<40 {
            var bodies: [ModelerBody] = []
            for i in 0..<3 {
                // Each box sits on, or against, the one before.
                let x = Double(i) * 1.0, y = rng.next() < 0.5 ? 0 : Double(i)
                bodies.append(try ModelerPartsTests.box(at: Vec3(x, y, 0), width: 1, depth: 1, height: 1))
            }
            // Work inside one part at random: draw on a face and push it.
            let pick = Int(rng.next() * 3) % 3
            var worked = bodies[pick]
            if let top = worked.faces.keys.sorted().last {
                _ = try? worked.run([.pushPull(.id(top), by: 0.1 + rng.next() * 0.5, newFace: false)])
            }
            let before = bodies
            bodies[pick] = worked
            for i in bodies.indices where i != pick {
                #expect(Self.same(Self.corners(bodies[i]), Self.corners(before[i])))
            }
            var store: [ModelRef: ModelerBody] = [:]
            var rows: [ModelerPart] = []
            for (i, b) in bodies.enumerated() {
                let r = Self.ref()
                store[r] = b
                rows.append(ModelerPart(name: "P\(i)", body: r))
            }
            let tree = ModelerPartTree([ModelerPart(group: "G", children: Array(rows.prefix(2)))] + rows.suffix(1))
            let whole = ModelerAssembly(loose: nil, tree: tree) { store[$0] }
            if whole.body.faces.count != bodies.map(\.faces.count).reduce(0, +) { merges += 1 }
        }
        #expect(merges == 0)
    }

    // MARK: What an agent says

    @Test func anAgentArrangesPartsByName() throws {
        let args: [String: AgentJSON] = [
            "layer": .string("L1"),
            "arrange": .array([
                .object(["do": .string("hide"), "part": .string("Roof")]),
                .object(["do": .string("solo"), "part": .string("Ground Floor")]),
                .object(["do": .string("move"), "part": .string("Upper Floor"), "by": .array([.number(0), .number(0.1), .number(0)])]),
                .object(["do": .string("copy"), "part": .string("Window"), "by": .array([.number(1.5), .number(0), .number(0)]), "copies": .number(2)]),
                .object(["do": .string("rotate"), "part": .string("Door"), "center": .array([.number(0), .number(0), .number(0)]), "angle": .number(90)]),
                .object(["do": .string("group"), "part": .array([.string("Wall"), .string("Roof")]), "name": .string("Shell")]),
                .object(["do": .string("component"), "part": .string("Window")]),
                .object(["do": .string("unique"), "part": .string("Window 2")]),
                .object(["do": .string("showAll")]),
            ]),
        ]
        guard case .success(.modelSolid(_, let call)) = AgentTools.modelerRequest(args, document: nil) else {
            Issue.record("refused")
            return
        }
        #expect(call.steps.isEmpty)
        #expect(call.arrange == [
            .hide(["Roof"]),
            .solo("Ground Floor"),
            .move(["Upper Floor"], .move(Vec3(0, 0.1, 0)), copies: 0),
            .move(["Window"], .move(Vec3(1.5, 0, 0)), copies: 2),
            .move(["Door"], .rotate(centre: .zero, axis: Vec3(0, 1, 0), degrees: 90), copies: 0),
            .group(["Wall", "Roof"], name: "Shell"),
            .component(["Window"]),
            .unique(["Window 2"]),
            .showAll,
        ])
    }

    // MARK: Moving rows into another group

    @Test func rowsMoveIntoAnotherGroupInTheOrderSaid() throws {
        let floor = ModelerPart(name: "Floor", body: Self.ref())
        let window = ModelerPart(name: "Window", body: Self.ref())
        let window2 = ModelerPart(name: "Window 2", body: Self.ref())
        let ground = ModelerPart(group: "Ground Floor", children: [floor, window, window2])
        let slab = ModelerPart(name: "Slab", body: Self.ref())
        let upper = ModelerPart(group: "Upper Floor", children: [slab])
        var tree = ModelerPartTree([ground, upper])
        let moved1 = tree.move([window2.id, window.id], into: upper.id, at: 1)
        #expect(moved1)
        #expect(tree.node(ground.id)?.children?.map(\.name) == ["Floor"])
        #expect(tree.node(upper.id)?.children?.map(\.name) == ["Slab", "Window 2", "Window"])
        // Out to the top list, below the rest.
        let moved2 = tree.move([window.id], into: nil, at: .max)
        #expect(moved2)
        #expect(tree.rows.map(\.name) == ["Ground Floor", "Upper Floor", "Window"])
    }

    @Test func aGroupNeverMovesIntoItselfOrWhatIsInIt() {
        let leg = ModelerPart(name: "Leg", body: Self.ref())
        let inner = ModelerPart(group: "Legs", children: [leg])
        let outer = ModelerPart(group: "Table", children: [inner])
        var tree = ModelerPartTree([outer])
        let before = tree
        let moved3 = tree.move([outer.id], into: outer.id)
        #expect(!moved3)
        let moved4 = tree.move([outer.id], into: inner.id)
        #expect(!moved4)
        let moved5 = tree.move([leg.id], into: leg.id)
        #expect(!moved5)
        #expect(tree == before)
    }

    @Test func aRowDroppedLandsInsideAboveOrBelowAndNeverInsideItself() {
        let a = ModelerPart(name: "A", body: Self.ref())
        let b = ModelerPart(name: "B", body: Self.ref())
        let c = ModelerPart(name: "C", body: Self.ref())
        let leg = ModelerPart(name: "Leg", body: Self.ref())
        let g = ModelerPart(group: "G", children: [leg])
        let tree = ModelerPartTree([a, b, c, g])
        func after(_ ids: [UUID], _ spot: ModelerPartDrop) -> [String]? {
            var t = tree
            guard t.drop(ids, at: spot) else { return nil }
            return t.all.map(\.name)
        }
        // A down below C, B up above A, within one list.
        #expect(after([a.id], .below(c.id)) == ["B", "C", "A", "G", "Leg"])
        #expect(after([b.id], .above(a.id)) == ["B", "A", "C", "G", "Leg"])
        // Into a group, at its top; out of it, beside a row.
        #expect(after([b.id], .into(g.id)) == ["A", "C", "G", "B", "Leg"])
        #expect(after([leg.id], .above(a.id)) == ["Leg", "A", "B", "C", "G"])
        // Onto itself or inside itself: nothing.
        #expect(after([g.id], .into(g.id)) == nil)
        #expect(after([g.id], .below(leg.id)) == nil)
        #expect(after([a.id], .above(a.id)) == nil)
        // A part is no group to drop into.
        #expect(after([a.id], .into(b.id)) == nil)
    }

    @Test func anAgentRegroupsByName() throws {
        let args: [String: AgentJSON] = [
            "layer": .string("L1"),
            "arrange": .array([
                .object(["do": .string("regroup"), "part": .array([.string("Window 3"), .string("Window 4")]),
                         "into": .string("Upper Floor")]),
                .object(["do": .string("regroup"), "part": .string("Door")]),
            ]),
        ]
        guard case .success(.modelSolid(_, let call)) = AgentTools.modelerRequest(args, document: nil) else {
            Issue.record("refused")
            return
        }
        #expect(call.arrange == [.regroup(["Window 3", "Window 4"], into: "Upper Floor"), .regroup(["Door"], into: nil)])
        #expect(call.arrange[0].names == ["Window 3", "Window 4"])
    }

    @Test func anArrangeWithoutAPartOrWithNothingToDoIsRefused() {
        func refused(_ item: AgentJSON) -> Bool {
            if case .failure = AgentTools.modelerRequest(["layer": .string("L1"), "arrange": .array([item])], document: nil) {
                return true
            }
            return false
        }
        #expect(refused(.object(["do": .string("hide")])))
        #expect(refused(.object(["do": .string("fly"), "part": .string("Roof")])))
        #expect(refused(.object(["do": .string("move"), "part": .string("Roof")])))
        // Neither steps nor arrange.
        if case .success = AgentTools.modelerRequest(["layer": .string("L1")], document: nil) {
            Issue.record("a call with nothing to do was taken")
        }
        // Arranging needs a model already there.
        if case .success = AgentTools.modelerRequest(["arrange": .array([.object(["do": .string("showAll")])])],
                                                     document: nil) {
            Issue.record("arrange without a layer was taken")
        }
    }
}

/// A small seeded random source, the same every run.
private struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Double(z >> 11) / Double(1 << 53)
    }
}

extension ModelerPartsArrangeTests {
    /// Parts being carried by Move are left out of what is drawn round the
    /// worked body: they are drawn with it.
    @Test func theAssemblyLeavesOutPartsBeingCarried() throws {
        var store: [ModelRef: ModelerBody] = [:]
        var rows: [ModelerPart] = []
        for i in 0..<3 {
            let r = Self.ref()
            store[r] = try ModelerPartsTests.box(at: Vec3(Double(i) * 3, 0, 0))
            rows.append(ModelerPart(name: "P\(i)", body: r))
        }
        let tree = ModelerPartTree(rows)
        let all = ModelerAssembly(loose: nil, tree: tree) { store[$0] }
        let left = ModelerAssembly(loose: nil, tree: tree, leaving: [rows[0].id, rows[2].id]) { store[$0] }
        #expect(all.body.faces.count == 18)
        #expect(left.body.faces.count == 6)
        #expect(left.body.faces.keys.allSatisfy { left.part(owning: $0)?.id == rows[1].id })
    }
}

extension ModelerPartsArrangeTests {
    /// Parts copied whole leave the session holding another body; the copy
    /// it remembers still answers x3 with the array of the parts' picks.
    @Test func aCopyRememberedAcrossABodySwapStillTakesAnArray() throws {
        let box = try ModelerPartsTests.box(at: .zero)
        var session = ModelerSession(body: box)
        session.setTool(.move)
        let picks = box.faces.keys.sorted().map { ModelerPick.face($0) }
        let made = ModelerCopyMade(picks: picks, motion: .move(Vec3(1.5, 0, 0)), at: .zero)
        session.replaceBody(ModelerBody())
        session.rememberCopy(made)
        #expect(session.takesArrayCount)
        for ch in "x3" { _ = session.type(ch) }
        let steps = session.enter()
        #expect(steps == [.transform(picks, .move(Vec3(1.5, 0, 0)), copies: [2, 3])])
    }
}
