import AppKit
import PhotonzCore

// What a guide's card has to keep off in the modelling view: the clay as it is
// drawn this moment, the handles on it, the ring of a stroke under way, and the
// bar, its words and the cube. Placed by `TutorialClayCard`.

struct ModelerGuideStage {
    /// Under the view's header; everything here from the window's top left.
    var view: CGRect
    var bar: CGRect?
    var clay: [CGRect]
    var taken: [CGRect]
    /// A hand is on the clay.
    var isWorking: Bool
}

extension ModelerController {
    /// The clay's outline as last worked out, and what it was worked out from.
    struct GuideOutline {
        var revision: Int
        /// The tool whose handles are in it, if any.
        var picks: SculptTool?
        var camera: ModelerCamera
        var size: CGSize
        var rects: [CGRect]
        /// How long that took, and when: a heavy sculpt is asked less often.
        var took: TimeInterval
        var at: TimeInterval
    }

    /// Nil with no viewport on screen. `picks` when the step is about a tool,
    /// so its handles are what the person takes hold of.
    func guideStage(in window: NSWindow, picks: Bool) -> ModelerGuideStage? {
        guard let scene = stage?.liveViews.first(where: { $0.pane == activePane && $0.window === window }), scene.bounds.width > 1 else { return nil }
        let height = window.frame.height
        func fromTop(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: height - r.maxY, width: r.width, height: r.height) }
        let whole = fromTop(scene.convert(scene.bounds, to: nil)), size = scene.bounds.size
        let camera = camera(of: activePane), working = sculpting.drag != nil || !sculpting.standIns.isEmpty
        let now = ProcessInfo.processInfo.systemUptime
        var outline = guideOutline
        let tool = picks ? sculpting.desk.tool : nil
        let isSame = outline.map { $0.revision == revision && $0.picks == tool && $0.camera == camera && $0.size == size } ?? false
        if !isSame || !sculpting.standIns.isEmpty, outline.map({ now - $0.at > $0.took * 10 }) ?? true {
            var seen = ClayOutline(in: size)
            var meshes = (session.body.sculpts ?? [:]).mapValues(\.mesh)
            meshes.merge(sculpting.standIns) { $1 }
            for mesh in meshes.values { seen.add(mesh, from: camera) }
            if picks { for at in sculpting.stretchHandles(pane: activePane) { seen.add(at, points: 7, from: camera) } }
            outline = GuideOutline(revision: revision, picks: tool, camera: camera, size: size, rects: seen.rects,
                                   took: ProcessInfo.processInfo.systemUptime - now, at: now)
            guideOutline = outline
        }
        var clay = outline?.rects ?? []
        // A stroke's own clay is drawn by its worker: the ring is where it is.
        if sculpting.drag == .stroke, let ring = sculpting.ring {
            var hand = ClayOutline(in: size)
            hand.add(ring: ring.hit.point, radius: ring.radius, from: camera)
            clay += hand.rects
        }
        clay = clay.map { $0.offsetBy(dx: whole.minX, dy: whole.minY) }

        let anchors = TutorialAnchorRegistry.shared
        func place(_ anchor: TutorialAnchor) -> CGRect? {
            anchors.screenFrame(of: anchor, in: window).map { fromTop(window.convertFromScreen($0)) }
        }
        let tools = SculptTool.bar.compactMap { place(.clay($0)) } + [place(.claySymmetry), place(.clayBrushes)].compactMap(\.self)
        var bar: CGRect?, taken: [CGRect] = []
        if let row = tools.first {
            let one = tools.reduce(row) { $0.union($1) }
            let wide = max((editor?.modelerBarRoom ?? 0) - ModelingView.barAir * 2, one.width)
            let box = CGRect(x: whole.midX - wide / 2, y: one.midY - ModelingView.barHeight / 2, width: wide, height: ModelingView.barHeight)
            bar = box
            // Its words, whether or not it is saying any.
            taken += [box, CGRect(x: whole.midX - 130, y: box.minY - 40, width: 260, height: 34)]
        }
        if let cube = place(.viewCube) { taken.append(cube) }
        for child in window.childWindows ?? [] where child.isVisible && child.className.contains("Popover") {
            taken.append(fromTop(window.convertFromScreen(child.frame)))
        }
        let top = ModelerViewportHeader.height
        return ModelerGuideStage(view: CGRect(x: whole.minX, y: whole.minY + top, width: whole.width, height: whole.height - top),
                                 bar: bar, clay: clay, taken: taken, isWorking: working)
    }
}
