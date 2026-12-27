import Foundation

/// The way into 3D modelling from a picture (`pages/modeler.html`, Getting in
/// and out; task someone-who-has-never-used-photonz-finds-3d-mode).
///
/// A model is a layer of the picture, and the modelling view is a second way
/// of working on the same document, so there is no New Model: File > New
/// stays Image or Video (the user, 2026-10-22). The doors are the 3D Layer
/// entry on a picture's tool bar (`ToolBarLayout.Entry.model`), a double
/// click on a modelled solid on the canvas or on its thumbnail in Layers, and
/// Layer > New 3D Layer. Done, or Escape with nothing being drawn, is the way
/// back.
public enum ModelerDoor {
    /// The tool bar entry's name, in its tip and under More.
    public static let title = "3D Layer"
    /// The tip's second line.
    public static let detail = "Build in 3D on this picture"
    /// The entry's SF Symbol, and the chip's while modelling.
    public static let symbol = "cube"
    /// What the title bar's chip reads while the modelling view is up.
    public static let chipTitle = "3D Layer"

    /// What a new one is called in Layers.
    public static let layerName = "3D Layer"

    /// How the picture's tool bar becomes the modelling bar: one glass that
    /// reshapes from the picture bar's width to its own, the picture's tools
    /// fading out on it and the modelling tools fading in as they go. Linear
    /// fades, overlapped just enough that one set always reads and both never
    /// do (`ModelerDoorSwapTests`; filmed by `modeler-door-walk`).
    public enum Swap {
        /// The picture's tools, from full to gone.
        public static let fadeOut = 0.08
        /// When the modelling tools start in, after the picture's start out.
        public static let fadeInDelay = 0.045
        /// The modelling tools, from gone to full.
        public static let fadeIn = 0.12
        /// The glass reshaping from one bar's width to the other's.
        public static let reshape = 0.3
        /// When both fades are over.
        public static var total: Double { max(fadeOut, fadeInDelay + fadeIn) }

        /// How much of each tool set shows `t` seconds into the swap, 0 to 1.
        public static func presence(at t: Double) -> (picture: Double, modelling: Double) {
            let picture = min(max(1 - t / fadeOut, 0), 1)
            let modelling = min(max((t - fadeInDelay) / fadeIn, 0), 1)
            return (picture, modelling)
        }
    }

    /// What the 3D entry opens.
    public enum Opening: Equatable, Sendable {
        /// The picked layer is a modelled solid: step into it.
        case pickedModel
        /// Anything else, or nothing, picked: a new model, Rectangle in hand.
        case newModel
    }

    /// What the 3D entry opens with `picked` (the picked layer's model, nil
    /// for a layer that is not one or for nothing picked).
    public static func opens(picked: ModelContent?) -> Opening {
        stepsIn(model: picked) ? .pickedModel : .newModel
    }

    /// The sculpting tools a model opens with in hand; nil for the modelling
    /// tools. One left with them (`left`) comes back to them as they were;
    /// one that is all sculpt opens on them whatever it was left with, for
    /// nothing on the modelling bar works on clay. Balls only while there are
    /// balls to work on: a brush takes their place once the skin is stroked.
    public static func sculpting(_ body: ModelerBody, left: SculptDesk? = nil) -> SculptDesk? {
        guard let sculpt = body.sculpts?.max(by: { $0.key < $1.key })?.value, left != nil || body.isAllSculpt else { return nil }
        let hasBalls = sculpt.skeleton != nil && (sculpt.strokes ?? 0) == 0
        var desk = left ?? SculptDesk()
        if left == nil, hasBalls, (sculpt.skeleton?.balls.count ?? 0) > 1 { return desk }
        if desk.tool.isOfBalls, left == nil || !hasBalls { desk.takeBrush() }
        return desk
    }

    /// Whether a double click on a layer holding `model` steps into the
    /// modelling view: only a solid that was modelled has a body to edit. A
    /// model brought in from a file is a picture of that file.
    public static func stepsIn(model: ModelContent?) -> Bool {
        model?.modeled != nil
    }
}
