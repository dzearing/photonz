import Foundation

// MARK: - A solid that glows from within
//
// A pane of frosted glass lit from inside, a light box, a sign: a solid that
// gives off light of its own colour. Under a real light it is real light,
// not a picture of one. The eye sees the surface shine (and sees it in a
// glossy floor and in glass), and the glow lights what is near it: the
// floor under a pane and the panes beside it take its colour, the haze in
// front of it lights up, the dust in it sparkles. It only ever ADDS to the
// light in the room.
//
// It is the layer's own Glow (its Effects list), read as light: the colour
// is the glow's colour, how bright is its strength, and the Inner kind
// brightens the rim seen edge on (`Layer.solidGlow`). So the glow is keyed,
// shown in the panel and set by agents exactly as any glow is, with no
// second model.
//
// A solid shaped like a pane or a card (one side much thinner than the
// other two) also stands a light in the room the size of its face, lit on
// both sides (`LitScene.glowLights`): that is what lets the renderer find
// the light it throws without waiting for a bounce to hit it by chance.
// The renderer weighs the two ways of finding it against each other, so
// it is never counted twice.

/// The light a solid gives off from within.
public struct LitGlow: Hashable, Codable, Sendable {
    /// Its colour, #RRGGBB.
    public var colorHex: String
    /// How bright: 0 is none, 1 a lit panel the eye reads as the brightest
    /// thing near it. More is brighter still, to `brightest`.
    public var strength: Double
    /// How much brighter it is in a band round the edges of each face (the
    /// rim of a frosted pane), 0 even across it.
    public var rim: Double
    /// How far its light reaches into the room: how much more light it
    /// throws on what is near it (the floor, a neighbour, the haze) than a
    /// panel as bright as its face would, 1 being exactly that. A face dim
    /// enough to keep words on it legible throws little light by itself;
    /// this is the film light's trick of a panel that lights a room while
    /// its face holds its colour. What the eye sees of the glass, directly
    /// or in a mirror, stays its face's own brightness.
    public var reach: Double

    public init(colorHex: String, strength: Double = 1, rim: Double = 0.5, reach: Double = 1) {
        self.colorHex = colorHex
        self.strength = strength
        self.rim = rim
        self.reach = reach
    }

    /// The furthest a glow's light reaches (`reach`).
    public static let furthest = 21.0

    /// The brightest a glow is drawn: a lamp's filament beside a lit panel.
    public static let brightest = 60.0

    /// How much light a glow of strength 1 gives off from each square metre
    /// of its surface, in the renderer's units (the light it sees per unit
    /// of solid angle, before the colour). Chosen so a pane at 1 reads at
    /// least three times brighter than the dark room behind it under the
    /// standard exposure, and well below a bulb's own glare.
    public static let radianceAtFull = 0.32

    /// How much further a glow's light reaches for each point of its Size:
    /// a new glow (Size 6) throws four times a plain panel's light,
    /// the most (Size 40) twenty one times.
    public static let reachPerPoint = 0.5

    /// A solid is a pane (it gets a light the size of its face) when its
    /// thinnest side is at most this share of the next.
    public static let paneShare = 0.5

    public var bounded: LitGlow {
        var g = self
        g.strength = strength.isFinite ? min(max(strength, 0), Self.brightest) : 0
        g.rim = rim.isFinite ? min(max(rim, 0), 2) : 0
        g.reach = reach.isFinite ? min(max(reach, 1), Self.furthest) : 1
        return g
    }

    /// Whether it gives off any light at all.
    public var shines: Bool { bounded.strength > 0 }

    /// Its colour, 0 to 1 red, green and blue as written.
    public var rgb: Vec3 { LitColor.rgb(colorHex) }

    /// How much light each square metre gives off, before the colour.
    public var radiance: Double { bounded.strength * Self.radianceAtFull }
}

/// The face a glowing pane lights the room from: its middle, which way it
/// faces, the way across it, and how big it is (half sizes, in metres).
public struct LitGlowPanel: Hashable, Codable, Sendable {
    /// The way across the face (its width). Its height is square to this
    /// and to the way it faces (the light's own direction).
    public var across: Vec3
    public var halfWidth: Double
    public var halfHeight: Double
    /// Half the pane's thickness: the light is taken from the face on the
    /// side of whatever it lights, just off the glass.
    public var halfThickness: Double

    public init(across: Vec3, halfWidth: Double, halfHeight: Double, halfThickness: Double) {
        self.across = across
        self.halfWidth = halfWidth
        self.halfHeight = halfHeight
        self.halfThickness = halfThickness
    }

    /// The area of one face, in square metres.
    public var area: Double { 4 * halfWidth * halfHeight }
}

extension LitSolid {
    /// How big it stands in the room, width, height and depth in metres,
    /// where its shape says (a box or a mesh fitted to a size); nil for
    /// words and cards.
    public var standingSize: Vec3? {
        switch shape {
        case let .box(size, _): return size
        case let .mesh(_, size): return size
        case .extrudedText, .cutout: return nil
        }
    }

    /// The light a glowing pane throws into the room: an area light over
    /// its face, lit on both sides, as bright over its face as the glass
    /// is. Nil when it does not glow or is not shaped like a pane.
    public var glowLight: LitLight? {
        guard let glow = glow?.bounded, glow.shines, let size = standingSize else { return nil }
        let sides = [(size.x, Vec3(1, 0, 0)), (size.y, Vec3(0, 1, 0)), (size.z, Vec3(0, 0, 1))]
            .filter { $0.0.isFinite && $0.0 >= 0 }
        guard sides.count == 3 else { return nil }
        let ordered = sides.sorted { $0.0 < $1.0 }
        let thin = ordered[0], middle = ordered[1], wide = ordered[2]
        guard middle.0 > 0, thin.0 <= middle.0 * LitGlow.paneShare else { return nil }
        let (r0, r1, r2) = rotationRows
        func world(_ v: Vec3) -> Vec3 { Vec3(r0.dot(v), r1.dot(v), r2.dot(v)) }
        let facing = world(thin.1).normalized
        // Width along the solid's own x where that is one of the face's
        // sides, so a pane's light runs the way the pane does.
        let acrossIsWide = wide.1 == Vec3(1, 0, 0) || middle.1 != Vec3(1, 0, 0)
        let (w, h) = acrossIsWide ? (wide, middle) : (middle, wide)
        let panel = LitGlowPanel(across: world(w.1).normalized, halfWidth: w.0 / 2, halfHeight: h.0 / 2,
                                 halfThickness: thin.0 / 2)
        var light = LitLight.area(at: position, aimedAt: position + facing, size: max(w.0, h.0),
                                  colorHex: glow.colorHex, intensity: glow.radiance * panel.area * glow.reach)
        light.panel = panel
        light.glowOf = name
        return light
    }
}

extension LitScene {
    /// The lights its glowing panes throw, one a pane, in the order the
    /// solids stand: what the renderer adds to the scene's own lights.
    public var glowLights: [LitLight] { solids.compactMap(\.glowLight) }
}

extension Layer {
    /// The light this layer gives off from within when it stands as a solid
    /// under a real light: its first Glow that is switched on, with its
    /// colour and its strength (opacity times its Brightness), its Size saying how far its light
    /// reaches (`LitGlow.reachPerPoint`), an Inner glow brightening the rim
    /// twice as much. Nil when it has none on.
    public var solidGlow: LitGlow? {
        guard let glow = style.glowEffects.first(where: { $0.isOn && $0.opacity > 0 }) else { return nil }
        return LitGlow(colorHex: glow.colorHex, strength: glow.opacity * glow.shownBrightness, rim: glow.kind == .inner ? 1 : 0.5,
                       reach: 1 + max(Double(glow.size), 0) * LitGlow.reachPerPoint)
    }
}
