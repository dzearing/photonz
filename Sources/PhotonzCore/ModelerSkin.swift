import Foundation

// MARK: - Surfaces made from curves
//
// The precise way to make a car body: draw its lines, then stretch smooth
// surfaces through them. A surface keeps the curves it was made from (drawn
// paths of the body, or the edges of other surfaces), never a copy of their
// shape, so moving a point of a curve moves every surface made from it.
//
// Four ways to say which surface:
//
// * loft: through two or more cross-sections, open or closed, in order;
// * rails: a cross-section (or several) carried along two rails;
// * network: through two crossing families of curves, exactly through all;
// * edges: inside a boundary: one closed curve, or two or more that close a
//   loop (four edges, three, any number).
//
// Where an edge is shared with another surface the meeting is chosen: touching
// (the curve is shared and nothing more), tangent (no crease: both face the
// same way all along it) or curvature (the bend across it matches too, so a
// reflection runs over the seam without a kink). The later surface bends to
// the earlier one, and the match is solved for, not fitted
// (`ModelerSkinSolve.swift`).

public struct ModelerSkin: Hashable, Codable, Sendable {

    public enum Kind: String, Hashable, Codable, Sendable {
        case loft, rails, network, edges
    }

    /// A curve a surface is made from: a drawn path, or an edge of another
    /// surface.
    public enum Curve: Hashable, Codable, Sendable {
        case path(Int)
        case side(surface: Int, side: Int)
    }

    /// How two surfaces meet along a curve they share.
    public enum Meeting: String, Hashable, Codable, Sendable, CaseIterable {
        /// They share the curve (G0).
        case touch
        /// No crease across it (G1).
        case tangent
        /// The bend across it matches too (G2).
        case curvature
    }

    public struct Seam: Hashable, Codable, Sendable {
        public var curve: Curve
        /// The surface this one is matched to.
        public var surface: Int
        public var meeting: Meeting
        public init(curve: Curve, surface: Int, meeting: Meeting) {
            self.curve = curve
            self.surface = surface
            self.meeting = meeting
        }
    }

    public struct Trim: Hashable, Codable, Sendable {
        public enum Keep: Hashable, Codable, Sendable {
            case inside, outside
            /// The piece nearest this point.
            case near(Vec3)
        }
        public var path: Int
        public var keep: Keep
        /// The way the curve is cast onto the surface; nil is square to the
        /// plane it was drawn in, or straight down onto the surface when it
        /// lies in none.
        public var along: Vec3?
        public init(path: Int, keep: Keep, along: Vec3? = nil) {
            self.path = path
            self.keep = keep
            self.along = along
        }
    }

    public var kind: Kind
    /// A loft's sections in order, a rail surface's sections, a network's
    /// curves in any order, or the edges of a boundary in any order.
    public var curves: [Curve]
    /// The two rails of a rail surface.
    public var rails: [Curve]?
    /// How far round each closed section's match is turned, as a share of the
    /// way round, for a loft that twists.
    public var turns: [Double]?
    /// A rail surface keeps its section's height as the rails open and
    /// close, rather than growing with them.
    public var keepsHeight: Bool?
    public var seams: [Seam]?
    public var trims: [Trim]?

    public init(kind: Kind, curves: [Curve], rails: [Curve]? = nil, turns: [Double]? = nil, keepsHeight: Bool? = nil,
                seams: [Seam]? = nil, trims: [Trim]? = nil) {
        self.kind = kind
        self.curves = curves
        self.rails = rails
        self.turns = turns
        self.keepsHeight = keepsHeight
        self.seams = seams
        self.trims = trims
    }

    /// Every curve it is made from.
    public var madeFrom: [Curve] { curves + (rails ?? []) }

    /// The drawn paths it is made from or cut by.
    public var paths: Set<Int> {
        var out = Set<Int>()
        for case .path(let id) in madeFrom { out.insert(id) }
        for t in trims ?? [] { out.insert(t.path) }
        return out
    }

    /// The other surfaces it hangs on: whose edges it is made from, or that
    /// it is matched to.
    public var surfaces: Set<Int> {
        var out = Set<Int>()
        for case .side(let id, _) in madeFrom { out.insert(id) }
        for s in seams ?? [] { out.insert(s.surface) }
        return out
    }

    /// The same surface with every id moved by `shift`.
    func shifted(by shift: Int) -> ModelerSkin {
        func moved(_ c: Curve) -> Curve {
            switch c {
            case .path(let id): .path(id + shift)
            case .side(let id, let s): .side(surface: id + shift, side: s)
            }
        }
        var out = self
        out.curves = curves.map(moved)
        out.rails = rails?.map(moved)
        out.seams = seams?.map { Seam(curve: moved($0.curve), surface: $0.surface + shift, meeting: $0.meeting) }
        out.trims = trims?.map { Trim(path: $0.path + shift, keep: $0.keep, along: $0.along) }
        return out
    }

    /// Carried by a motion; its curves are carried on their own.
    func moved(_ motion: ModelerMotion) -> ModelerSkin {
        var out = self
        out.trims = trims?.map { t in
            var t = t
            if case .near(let p) = t.keep { t.keep = .near(motion.apply(p)) }
            if let d = t.along { t.along = motion.apply(d) - motion.apply(.zero) }
            return t
        }
        return out
    }
}

/// How two surfaces really meet along a curve they share, measured.
public struct ModelerSkinSeam: Hashable, Sendable {
    public var curve: ModelerSkin.Curve
    public var surfaces: [Int]
    /// The largest angle between the two surfaces along it, in degrees: 0 is
    /// no crease.
    public var angle: Double
    /// The largest difference in how they bend across it, as a share of the
    /// most either bends along it.
    public var curvature: Double
    /// How steeply another edge of either surface leaves the other at an end
    /// of it, in degrees. A smooth meeting whose side edges leave it at an
    /// angle has to bend back hard in that corner.
    public var corner = 0.0
    /// What that amounts to: within 0.5 degree is tangent, and within 5
    /// percent as well is curvature.
    public var meeting: ModelerSkin.Meeting {
        angle > 0.5 ? .touch : curvature > 0.05 ? .tangent : .curvature
    }
}

func skinRefusal(_ words: String) -> ModelerError { .wouldBreak(words) }
