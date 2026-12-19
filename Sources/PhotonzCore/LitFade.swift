import Foundation

// MARK: - Fading in a lit room
//
// A real light's picture is traced: the eye's ray meets a solid or it does
// not, so there is no drawing one half there. What fades is instead there in
// a share of the rooms the frame is made from: the room is traced with it and
// without it, and the two pictures are blended by its opacity, which is what
// a fade is. Its shadow, its reflection in the floor and the light it gives
// off fade with it, and nothing is grainier for it.
//
// Several things fading at once share the rooms. What comes in is there up to
// its opacity of the way along them; what goes out is there from the other
// end, so one pane fading out as another fades in is a cross-dissolve with no
// moment where both are missing.

/// How far something in a lit room has faded, and which way it is going.
public struct LitFade: Hashable, Sendable {
    /// 0 gone, 1 solid.
    public var opacity: Double
    /// Whether it is on its way out.
    public var leaves: Bool

    public init(opacity: Double, leaves: Bool = false) {
        self.opacity = opacity.isFinite ? min(max(opacity, 0), 1) : 1
        self.leaves = leaves
    }

    public static let solid = LitFade(opacity: 1)

    /// Nearer than this to solid or gone is solid or gone: less than one
    /// step of an 8 bit picture.
    public static let least = 0.003

    public var isGone: Bool { opacity < Self.least }
    public var isSolid: Bool { opacity > 1 - Self.least }

    /// This, inside something faded by `outer`.
    public func inside(_ outer: LitFade) -> LitFade {
        LitFade(opacity: opacity * outer.opacity, leaves: leaves || outer.leaves)
    }

    /// Whether it is there in the room `at` of the way along them.
    public func shows(at: Double) -> Bool {
        if isSolid { return true }
        if isGone { return false }
        return leaves ? at >= 1 - opacity : at < opacity
    }

    /// The rooms a frame holding `fades` is blended from, as few as show each
    /// in proportion. Past `most` the smallest is folded into its smaller
    /// neighbour, so a crowd of fades costs no more than that.
    public static func rooms(for fades: [LitFade], most: Int = 8) -> [LitFadeRoom] {
        let partly = fades.filter { !$0.isGone && !$0.isSolid }
        var cuts: [Double] = [0]
        for cut in partly.map({ $0.leaves ? 1 - $0.opacity : $0.opacity }).sorted() where cut - (cuts.last ?? 0) > 1e-6 {
            cuts.append(cut)
        }
        cuts.append(1)
        var rooms = zip(cuts, cuts.dropFirst()).map { LitFadeRoom(at: ($0 + $1) / 2, share: $1 - $0) }
        while rooms.count > max(most, 1), let least = rooms.indices.min(by: { rooms[$0].share < rooms[$1].share }) {
            let beside = [least - 1, least + 1].filter(rooms.indices.contains)
            guard let into = beside.min(by: { rooms[$0].share < rooms[$1].share }) else { break }
            rooms[into].share += rooms[least].share
            rooms.remove(at: least)
        }
        return rooms
    }
}

/// One of the rooms a frame is blended from: where along them it is (what
/// `LitFade.shows` is asked) and its share of the frame.
public struct LitFadeRoom: Hashable, Sendable {
    public var at: Double
    public var share: Double
}
