import CoreGraphics
import Testing
@testable import PhotonzCore

/// Control and Option held, one drag sets the brush in hand: sideways its
/// size, up and down its strength (`SculptBrushDrag`).
@Suite("Setting a sculpting brush with one drag")
struct SculptBrushDragTests {

    private let start = CGPoint(x: 400, y: 300)

    private func drag(size: Double = 60, strength: Double = 0.5) -> SculptBrushDrag {
        SculptBrushDrag(SculptBrushSettings(size: size, strength: strength), at: start)
    }

    /// The hand moves to `to`, `every` points at a time, as events come.
    private func move(_ d: inout SculptBrushDrag, from: CGPoint, to: CGPoint, every: Double = 3) {
        let n = max(1, Int((hypot(to.x - from.x, to.y - from.y) / every).rounded(.up)))
        for i in 1...n {
            let t = Double(i) / Double(n)
            d.move(to: CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t))
        }
    }

    @Test("Right is bigger, left smaller, and the strength stays")
    func size() {
        var d = drag()
        move(&d, from: start, to: CGPoint(x: 450, y: 300))
        #expect(d.axis == .size && d.settings.size > 60 && d.settings.strength == 0.5)
        d = drag()
        move(&d, from: start, to: CGPoint(x: 350, y: 300))
        #expect(d.axis == .size && d.settings.size < 60 && d.settings.strength == 0.5)
    }

    @Test("Up is stronger, down weaker, and the size stays")
    func strength() {
        var d = drag(size: 61.3)
        move(&d, from: start, to: CGPoint(x: 400, y: 250))
        #expect(d.axis == .strength && d.settings.strength > 0.5 && d.settings.size == 61.3, "what is not dragged is not even rounded")
        d = drag()
        move(&d, from: start, to: CGPoint(x: 400, y: 350))
        #expect(d.axis == .strength && d.settings.strength < 0.5 && d.settings.size == 60)
    }

    @Test("A press that hardly moves changes nothing")
    func press() {
        var d = drag(size: 61.3, strength: 0.437)
        move(&d, from: start, to: CGPoint(x: 402, y: 298), every: 1)
        #expect(d.axis == nil && d.settings == SculptBrushSettings(size: 61.3, strength: 0.437))
    }

    @Test("A large brush's edge keeps up with the hand; a small one is set more finely")
    func mapping() {
        // 100 points of travel past the slop: the radius grows by as much.
        var d = drag(size: 200)
        move(&d, from: start, to: CGPoint(x: 400 + 100 + SculptBrushDrag.slop, y: 300))
        #expect(abs(d.settings.size - 400) <= 1, "\(d.settings.size)")
        d = drag(size: 10)
        move(&d, from: start, to: CGPoint(x: 400 + 10 + SculptBrushDrag.slop, y: 300))
        #expect((11...14).contains(d.settings.size), "\(d.settings.size)")
        // Half the way across a small window goes from nothing to everything.
        d = drag(strength: 0.01)
        move(&d, from: start, to: CGPoint(x: 400, y: 300 - 200 - SculptBrushDrag.slop))
        #expect(d.settings.strength == 1)
    }

    @Test("There and back again is where it began, however the moves were cut up", arguments: [1.0, 3, 17])
    func back(every: Double) {
        var d = drag(size: 90, strength: 0.4)
        move(&d, from: start, to: CGPoint(x: 560, y: 300), every: every)
        // The first few points only settled which way it goes.
        move(&d, from: CGPoint(x: 560, y: 300), to: CGPoint(x: 400 + SculptBrushDrag.slop, y: 300), every: every)
        #expect(abs(d.settings.size - 90) <= 1 && d.settings.strength == 0.4, "\(d.settings)")
    }

    @Test("Both stop at their ends, and answer at once when the hand turns back")
    func limits() {
        var d = drag()
        move(&d, from: start, to: CGPoint(x: 2400, y: 300))
        #expect(d.settings.size == SculptBrushSettings.sizes.upperBound)
        move(&d, from: CGPoint(x: 2400, y: 300), to: CGPoint(x: 2380, y: 300))
        #expect(d.settings.size < SculptBrushSettings.sizes.upperBound)
        d = drag()
        move(&d, from: start, to: CGPoint(x: -1600, y: 300))
        #expect(d.settings.size == SculptBrushSettings.sizes.lowerBound)
        d = drag()
        move(&d, from: start, to: CGPoint(x: 400, y: -900))
        #expect(d.settings.strength == 1)
        d = drag()
        move(&d, from: start, to: CGPoint(x: 400, y: 1500))
        #expect(d.settings.strength == SculptBrushDrag.weakest && SculptBrushDrag.weakest > 0, "never a brush that does nothing")
    }

    @Test("Values come out as the panel shows them: whole points and whole percents")
    func whole() {
        var d = drag(size: 33.3, strength: 0.333)
        move(&d, from: start, to: CGPoint(x: 437, y: 300))
        #expect(d.settings.size == d.settings.size.rounded())
        d = drag(size: 33.3, strength: 0.333)
        move(&d, from: start, to: CGPoint(x: 400, y: 263))
        #expect(abs(d.settings.strength * 100 - (d.settings.strength * 100).rounded()) < 1e-9)
    }

    @Test("A wobble never touches the other value, however long the drag")
    func wobble() {
        for axis in [SculptBrushDrag.Axis.size, .strength] {
            var d = drag(), at = start
            // Whichever way the first shake goes: it is put right.
            for i in 1...60 {
                let along = Double(i) * 3, across = 9 * sin(Double(i) * 0.9)
                let next = axis == .size ? CGPoint(x: 400 + along, y: 300 + across) : CGPoint(x: 400 + across, y: 300 - along)
                move(&d, from: at, to: next)
                at = next
            }
            #expect(d.axis == axis)
            #expect(axis == .size ? d.settings.strength == 0.5 : d.settings.size == 60, "\(d.settings)")
        }
    }

    @Test("A slanted drag keeps to the way it began, and a shake while the hand rests changes nothing else")
    func slant() {
        var d = drag()
        move(&d, from: start, to: CGPoint(x: 600, y: 180))
        #expect(d.axis == .size && d.settings.strength == 0.5)
        for i in 0..<40 { d.move(to: CGPoint(x: 600 + Double(i % 3), y: 180 + (i % 2 == 0 ? 9 : -4))) }
        #expect(d.axis == .size && d.settings.strength == 0.5)
    }

    @Test("Clearly going the other way changes over, with no jump, and keeps what was set")
    func turn() {
        var d = drag()
        move(&d, from: start, to: CGPoint(x: 460, y: 300))
        let size = d.settings.size
        var last = d.settings.strength, biggest = 0.0
        var y = 300.0
        while y > 220 {
            y -= 2
            d.move(to: CGPoint(x: 460, y: y))
            biggest = max(biggest, abs(d.settings.strength - last))
            last = d.settings.strength
        }
        #expect(d.axis == .strength && d.settings.size == size && d.settings.strength > 0.7)
        #expect(biggest <= 0.02, "\(biggest)")
        // And back to size.
        move(&d, from: CGPoint(x: 460, y: 220), to: CGPoint(x: 400, y: 220))
        #expect(d.axis == .size && d.settings.size < size)
    }

    @Test("One quick flick the other way changes over too")
    func flick() {
        var d = drag()
        move(&d, from: start, to: CGPoint(x: 460, y: 300))
        let size = d.settings.size
        d.move(to: CGPoint(x: 470, y: 200))
        #expect(d.axis == .strength && d.settings.size == size && d.settings.strength > 0.8)
    }

    @Test("Nothing else the brush is set to changes, and the start is kept for Escape")
    func rest() {
        var set = SculptBrushSettings.standard(for: .scales)
        set[.width, .scales] = 2.5
        set.falloff = .flat
        var d = SculptBrushDrag(set, at: start)
        move(&d, from: start, to: CGPoint(x: 500, y: 300))
        #expect(d.start == set && d.settings != set)
        var same = d.settings
        same.size = set.size
        #expect(same == set)
    }

    // MARK: The values beside the ring

    private let view = CGRect(x: 0, y: 30, width: 900, height: 600), label = CGSize(width: 120, height: 44)

    @Test("The values stand beside the ring and never on it, wherever it is and however wide")
    func beside() {
        for x in stride(from: 0.0, through: 900, by: 75) {
            for y in stride(from: 30.0, through: 630, by: 75) {
                for size in [4.0, 40, 110, 220, 400] {
                    let at = CGPoint(x: x, y: y)
                    let r = SculptBrushDrag.labelFrame(label, ring: at, size: size, in: view)
                    #expect(view.contains(r), "\(r) for \(at), \(size)")
                    let near = hypot(max(r.minX - x, 0, x - r.maxX), max(r.minY - y, 0, y - r.maxY))
                    #expect(near >= size / 2, "\(r) lies on \(at), \(size)")
                }
            }
        }
        #expect(SculptBrushDrag.labelFrame(label, ring: CGPoint(x: 400, y: 300), size: 60, in: view).minX > 430, "to its right where there is room")
    }

    @Test("The mirror's ring is kept clear of too, where there is a side that is")
    func mirrored() {
        let ring = CGPoint(x: 400, y: 300), mirror = CGPoint(x: 540, y: 320)
        let r = SculptBrushDrag.labelFrame(label, ring: ring, mirror: mirror, size: 180, in: view)
        #expect(r.maxX < 310, "to its left: \(r)")
        let tight = CGRect(x: 380, y: 200, width: 220, height: 160)
        let squeezed = SculptBrushDrag.labelFrame(label, ring: CGPoint(x: 390, y: 300), mirror: CGPoint(x: 480, y: 300), size: 40, in: tight)
        #expect(squeezed.minY >= 320 || squeezed.maxY <= 280 || squeezed.minX >= 410, "never on its own ring: \(squeezed)")
    }

    @Test("A ring wider than the view leaves the values in the corner furthest from its middle")
    func wide() {
        let r = SculptBrushDrag.labelFrame(label, ring: CGPoint(x: 100, y: 100), size: 2400, in: view)
        #expect(view.contains(r) && r.maxX == view.maxX && r.maxY == view.maxY)
    }

    // MARK: Finding it

    @Test("Each brush's hint and the list of keys say how")
    func found() {
        for tool in SculptTool.allCases {
            let says = tool.hint.contains(SculptBrushDrag.keys)
            #expect(says == (tool.brush != nil), "\(tool)")
            #expect(tool.hint.hasPrefix(tool.detail))
            for line in tool.hint.split(separator: "\n") { #expect(line.count <= 40, "\(line)") }
        }
        for pointer in ModelerPointerKind.allCases {
            let rows = ModelerNavigationHint.rows(for: pointer, everything: true)
            #expect(rows.contains { $0.label == "Brush size, strength" && $0.how.contains(SculptBrushDrag.keys) })
            #expect(!ModelerNavigationHint.rows(for: pointer, everything: false).contains { $0.label.contains("Brush") })
        }
    }
}
