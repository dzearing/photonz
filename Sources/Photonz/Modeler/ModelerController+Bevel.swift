import PhotonzCore

// MARK: - Bevel from the panel, the menus and the right-click
//
// The Bevel tool (B) sizes by hand (`ModelerSession+Bevel.swift`); these are
// the other ways in: the panel's Soften, Size, Steps and Profile rows for the
// picked edges, the right-click on an edge or its round, and Make Sharp.
// Every change is one soften step, one undo.

extension ModelerController {

    /// The picked edges Bevel can soften (a picked face's edges too).
    var pickedSoftenable: [Int] { session.bevelEdges(from: session.picks) }

    /// How the first softened picked edge is softened; nil when none is.
    var pickedSoftening: ModelerSoftening? {
        pickedSoftenable.lazy.compactMap { self.session.body.softening(of: $0) }.first
    }

    /// The picked edges softened as `softening` (nil: sharp again).
    func softenPicked(_ softening: ModelerSoftening?) {
        let edges = pickedSoftenable
        guard !edges.isEmpty else { return }
        apply([.soften(.ids(edges), softening)])
    }

    /// The picked edges made `shape`, keeping a size they have, else the
    /// last bevel's, else a quarter of the most they take.
    func softenPicked(shape: ModelerSoftening.Shape) {
        let edges = pickedSoftenable
        guard !edges.isEmpty else { return }
        var s = pickedSoftening ?? session.lastBevel ?? ModelerSoftening(shape, size: defaultSoftSize(edges, shape))
        s.shape = shape
        if shape == .round { s.segments = nil }
        apply([.soften(.ids(edges), s)])
    }

    /// The picked softened edges changed by `edit`.
    func changePickedSoftening(_ edit: (inout ModelerSoftening) -> Void) {
        guard var s = pickedSoftening else { return }
        edit(&s)
        softenPicked(s)
    }

    func defaultSoftSize(_ edges: [Int], _ shape: ModelerSoftening.Shape) -> Double {
        let most = edges.compactMap { session.body.largestSoftSize($0, shape: shape) }.min() ?? 0.01
        return max(most * 0.25, ModelerBody.tolerance * 1_000)
    }

    /// The right-click's Bevel: the edge (or the picked edges, when it is
    /// one of them) taken up by the Bevel tool, ready to drag or type.
    func startBevel(edge: Int) {
        change { session in
            if !session.bevelEdges(from: session.picks).contains(edge) { session.pickExactly([.edge(edge)]) }
            session.setTool(.bevel)
        }
    }

    /// The right-click's Make Sharp on an edge (or the picked edges, when
    /// it is one of them).
    func makeSharp(edge: Int) {
        let picked = pickedSoftenable
        apply([.soften(.ids(picked.contains(edge) ? picked : [edge]), nil)])
    }

    /// Option with Bevel in hand: Round or Bevel.
    func toggleBevelShape() {
        change { $0.toggleRoundCorners() }
        say(session.bevelShape.title)
    }
}
