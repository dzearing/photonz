import CoreGraphics
import Foundation

// MARK: - The brush set with one drag
//
// Control and Option held, a drag sets the brush in hand without going to a
// control: sideways its size, up and down its strength. Photoshop's drag on
// the Mac. It sets one value at a time: it settles on a direction once the
// hand has plainly gone one way, and changes over only when the hand plainly
// goes the other, so a wobble never moves the value that was not meant.

public struct SculptBrushDrag: Hashable, Sendable {
    public enum Axis: Hashable, Sendable { case size, strength }

    /// How the brush was set when the button went down: Escape's.
    public let start: SculptBrushSettings
    /// How it is set now.
    public private(set) var settings: SculptBrushSettings
    /// Which value the hand is on; nil until it has gone one way.
    public private(set) var axis: Axis?

    /// Where the hand was last, and where it last got somewhere along `axis`.
    private var last: CGPoint
    private var mark: CGPoint
    /// Both values before they are rounded: the size in points of travel
    /// (`travel(to:)`), the strength 0 to 1.
    private var reach: Double
    private var force: Double
    /// The first way it went has not been borne out yet: going the other way
    /// before it is puts that value back as it was.
    private var isGuess = true

    /// Travel before a press is a drag.
    public static let slop = 4.0
    /// Travel across before it changes over, while it goes less than half as
    /// far along.
    static let turn = 20.0
    /// Travel along that forgets a lesser drift across.
    static let onward = 8.0
    /// The weakest it sets: a brush at nothing would seem broken.
    public static let weakest = 0.01
    /// Travel from nothing to full strength.
    static let full = 200.0

    /// `at` is where the button went down, points from the top left.
    public init(_ settings: SculptBrushSettings, at: CGPoint) {
        start = settings
        self.settings = settings
        (last, mark) = (at, at)
        reach = Self.travel(to: settings.size)
        force = settings.strength
    }

    public mutating func move(to p: CGPoint) {
        let gone = CGVector(dx: p.x - mark.x, dy: mark.y - p.y)
        let step = CGVector(dx: p.x - last.x, dy: last.y - p.y)
        last = p
        guard let axis else {
            guard max(abs(gone.dx), abs(gone.dy)) >= Self.slop else { return }
            settle(on: abs(gone.dx) >= abs(gone.dy) ? .size : .strength, at: p, gone: gone, less: Self.slop)
            return
        }
        let along = axis == .size ? gone.dx : gone.dy, across = axis == .size ? gone.dy : gone.dx
        if abs(across) >= Self.turn, abs(across) > 2 * abs(along) {
            if isGuess { putBack(axis) }
            settle(on: axis == .size ? .strength : .size, at: p, gone: gone, less: Self.turn)
            return
        }
        change(by: axis == .size ? step.dx : step.dy)
        if abs(along) >= Self.onward, abs(along) >= abs(across) { (mark, isGuess) = (p, false) }
    }

    private mutating func putBack(_ axis: Axis) {
        switch axis {
        case .size: (settings.size, reach) = (start.size, Self.travel(to: start.size))
        case .strength: (settings.strength, force) = (start.strength, start.strength)
        }
    }

    /// Takes up a value, less the travel it took to tell, so nothing jumps.
    private mutating func settle(on next: Axis, at p: CGPoint, gone: CGVector, less: Double) {
        axis = next
        mark = p
        let way = next == .size ? gone.dx : gone.dy
        change(by: way - (way < 0 ? -less : less))
    }

    private mutating func change(by travel: Double) {
        guard travel != 0 else { return }
        switch axis {
        case .size:
            let ends = SculptBrushSettings.sizes
            reach = min(max(reach + travel, Self.travel(to: ends.lowerBound)), Self.travel(to: ends.upperBound))
            settings.size = min(max(Self.size(at: reach).rounded(), ends.lowerBound), ends.upperBound)
        case .strength:
            force = min(max(force + travel / Self.full, Self.weakest), 1)
            settings.strength = (force * 100).rounded() / 100
        case nil: break
        }
    }

    // MARK: Travel and size
    //
    // From `even` up, the ring's edge goes exactly as far as the hand. Below
    // it each point of travel is the same share of the size, so a small brush
    // is set as finely as a large one. The two meet at one slope.

    private static let even = 120.0

    static func travel(to size: Double) -> Double {
        size < even ? even / 2 * log(max(size, 1e-3) / even) : (size - even) / 2
    }

    static func size(at travel: Double) -> Double {
        travel < 0 ? even * exp(travel * 2 / even) : even + travel * 2
    }

    // MARK: The values beside the ring

    /// Where a label of `label` goes for a ring `size` points wide about
    /// `ring`: to its right, else its left, below or above, inside `view`
    /// and never on the ring; clear of the mirror's too, about `mirror`,
    /// where it can be. A ring too wide for that leaves it in the corner
    /// furthest from the ring's middle.
    public static func labelFrame(_ label: CGSize, ring: CGPoint, mirror: CGPoint? = nil, size: Double, in view: CGRect) -> CGRect {
        let out = size / 2 + 12, w = label.width, h = label.height
        func inside(_ v: Double, _ lo: Double, _ hi: Double) -> Double { min(max(v, lo), max(lo, hi)) }
        let x = inside(ring.x - w / 2, view.minX, view.maxX - w), y = inside(ring.y - h / 2, view.minY, view.maxY - h)
        let beside = [CGPoint(x: ring.x + out, y: y), CGPoint(x: ring.x - out - w, y: y),
                      CGPoint(x: x, y: ring.y + out), CGPoint(x: x, y: ring.y - out - h)]
        let free = beside.map { CGRect(origin: $0, size: label) }.filter { view.contains($0) }
        func isClear(_ r: CGRect) -> Bool {
            guard let m = mirror else { return true }
            return hypot(max(r.minX - m.x, 0, m.x - r.maxX), max(r.minY - m.y, 0, m.y - r.maxY)) >= size / 2
        }
        if let r = free.first(where: isClear) ?? free.first { return r }
        return CGRect(x: ring.x < view.midX ? view.maxX - w : view.minX, y: ring.y < view.midY ? view.maxY - h : view.minY, width: w, height: h)
    }

    // MARK: Finding it

    /// How it is written wherever it is taught.
    public static let keys = "\u{2303}\u{2325} drag"
}

extension SculptTool {
    /// The tooltip under a brush's name: what it does, then how to set it.
    public var hint: String {
        brush == nil ? detail : detail + "\n\(SculptBrushDrag.keys) sets size and \(strengthTitle.lowercased())"
    }
}
