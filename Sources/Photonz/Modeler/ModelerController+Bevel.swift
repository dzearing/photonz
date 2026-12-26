import PhotonzCore

// MARK: - Bevel from the panel, the menus and the right-click
//
// The Bevel tool (B) sizes by hand (`ModelerSession+Bevel.swift`); these are
// the other ways in: the panel's Soften, Size, Steps and Profile rows for the
// picked edges, the right-click on an edge or its round, and Make Sharp.
// Every change is one soften step, one undo.

extension ModelerController {

    /// The picked edges Bevel can soften (a picked face's edges too).
    var pickedSoftenable: [Int] { session.bevelEdges(from: session.worked) }

    /// How the first softened picked edge is softened; nil when none is.
    var pickedSoftening: ModelerSoftening? {
        pickedSoftenable.lazy.compactMap { self.session.body.softening(of: $0) }.first
    }

    /// The picked edges softened as `softening` (nil: sharp again, or what is
    /// missing from the pick for that).
    func softenPicked(_ softening: ModelerSoftening?) {
        if softening == nil {
            var why: String?
            change { why = $0.askToSharpen() }
            if let why { return say(why) }
            clearNotice()
        }
        guard let steps = session.softenSteps(softening) else { return }
        apply(steps)
    }

    /// The picked edges made `shape`, keeping a size they have, else the
    /// last bevel's, else a quarter of the most they take.
    func softenPicked(shape: ModelerSoftening.Shape) {
        let edges = pickedSoftenable
        guard !edges.isEmpty else { return }
        // Some soft already: each keeps its own size.
        if session.softMix != nil {
            return changePickedSoftening { s in
                s.shape = shape
                if shape == .round { s.segments = nil } else { s.radii = nil }
            }
        }
        var s = session.lastBevel ?? ModelerSoftening(shape, size: defaultSoftSize(edges, shape))
        s.shape = shape
        if shape == .round { s.segments = nil }
        apply([.soften(.ids(edges), s)])
    }

    /// The picked edges changed by `edit`, each keeping the rest of its own.
    func changePickedSoftening(_ edit: (inout ModelerSoftening) -> Void) {
        guard let steps = session.softenSteps(changing: edit) else { return }
        apply(steps)
    }

    func defaultSoftSize(_ edges: [Int], _ shape: ModelerSoftening.Shape) -> Double {
        let most = edges.compactMap { session.body.largestSoftSize($0, shape: shape, together: Set(edges)) }.min() ?? 0.01
        return max(most * 0.25, ModelerBody.tolerance * 1_000)
    }

    /// The right-click's Bevel: the edge (or the picked edges, when it is
    /// one of them) taken up by the Bevel tool, ready to drag or type.
    func startBevel(edge: Int) {
        change { session in
            if !session.bevelEdges(from: session.worked).contains(edge) { session.pickExactly([.edge(edge)]) }
            session.setTool(.bevel)
        }
    }

    /// The right-click's Make Sharp on an edge (or the picked edges, when
    /// it is one of them).
    func makeSharp(edge: Int) {
        let picked = session.sharpening
        if picked.refusal != nil || picked.edges.contains(edge) { return softenPicked(nil) }
        let alone = session.sharpening(of: edge)
        if alone.refusal != nil {
            change { $0.pickExactly([.edge(edge)]) }
            return softenPicked(nil)
        }
        clearNotice()
        if !alone.edges.isEmpty { apply([.soften(.ids(alone.edges), nil)]) }
    }

    /// Option with Bevel in hand: Round or Bevel.
    func toggleBevelShape() {
        change { $0.toggleRoundCorners() }
        say(session.bevelShape.title)
    }
}
