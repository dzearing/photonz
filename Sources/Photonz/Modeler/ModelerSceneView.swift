import AppKit
import PhotonzCore
import PhotonzRender
import SceneKit
import SwiftUI

// MARK: - The modelling view's 3D pictures and their pointer
//
// One SceneKit scene (`ModelerStage`) holds what the session says (the body,
// its edges, the ground's grid and axes, the shape being drawn), and each
// viewport (`ModelerSceneNSView`, one or four of them) draws it through its
// own camera, so a ray the session casts from a point lands exactly on what
// is drawn there, and a change shows in every viewport on the same frame.
// A viewport's display mode and Show rows pick which of the scene's nodes its
// camera draws (`ModelerViewport.Category`): viewports that draw the model
// alike share one drawing of it, so four-up in Wireframe and Shaded cuts the
// body once and draws it twice. Each viewport turns the pointer into session
// calls:
//
// * the tool in hand takes the left button: press, drag, release, or click,
//   move, click; a double click repeats a push-pull;
// * Select's click picks; its drag from empty space draws a box that picks
//   (left to right what is wholly inside, right to left what it touches), and
//   a drag that starts on a thing only clicks it, so nothing moves by surprise;
// * the Orbit tool's left drag (O), Control and the left button, and the
//   middle button orbit, Shift pans; the Pan tool (H) pans and the Zoom
//   tool (Z) zooms, up moves in;
// * two fingers on a trackpad orbit, Shift pans, Option zooms; a pinch or a
//   mouse wheel zooms toward the pointer;
// * an orbit turns about the point of the model under the pointer where it
//   began, else the pick, else the model (`ModelerSession.orbitPivot`);
// * Option double click, or a double click with the middle button, centres
//   the view on the point clicked.
//
// A press or a scroll in a viewport makes it the active one first.

struct ModelerSceneRepresentable: NSViewRepresentable {
    let controller: ModelerController
    let editor: EditorState
    let pane: Int

    func makeNSView(context: Context) -> ModelerSceneNSView {
        let view = ModelerSceneNSView(stage: controller.sharedStage(), pane: pane, editor: editor)
        view.stage.redraw()
        return view
    }

    func updateNSView(_ view: ModelerSceneNSView, context: Context) {}

    static func dismantleNSView(_ view: ModelerSceneNSView, coordinator: ()) {
        view.stage.forget(view)
    }
}

// MARK: The scene the viewports share

@MainActor
final class ModelerStage {
    unowned let controller: ModelerController
    let scene = SCNScene()

    private let world = SCNNode()
    private let edgeNode = SCNNode()
    private let draftNode = SCNNode()
    private let gridNode = SCNNode()
    private let pointNode = SCNNode()
    private let hiddenNode = SCNNode()
    /// The document's blueprints (`ModelerBlueprint`), and the picked one's
    /// outline and Set Size's line over them.
    private let blueprintNode = SCNNode()
    private let blueprintMarks = SCNNode()
    /// Each blueprint's two nodes (flat behind, standing) and the picture
    /// they were made with, by its id.
    private var blueprintsDrawn: [UUID: (image: ImageRef, behind: SCNNode, standing: SCNNode)] = [:]
    /// The key light, and the ground the model's soft shadow falls on.
    private let groundShadow = ModelerGroundShadow()
    /// One drawing of the model per look the viewports on screen need
    /// (`ModelerViewSettings.drawings`), and what each was drawn from.
    private let drawingNodes = (0..<ModelerViewSettings.paneCount).map { _ in SCNNode() }
    /// The smooth objects in each of those drawings, and the buffers they
    /// are all drawn from, which a dragged cage changes where they lie.
    private let cageNodes = (0..<ModelerViewSettings.paneCount).map { _ in SCNNode() }
    private var cageDrawings: [ModelerCageDrawing] = []
    /// Each sculpt of the body being worked on, drawn from buffers of its
    /// own that a brush writes into (`ModelerSculptDrawing`).
    private let sculptNodes = (0..<ModelerViewSettings.paneCount).map { _ in SCNNode() }
    private var sculptDrawings: [Int: ModelerSculptDrawing] = [:]
    private var sculptsDrawn: [SculptsKey?] = Array(repeating: nil, count: ModelerViewSettings.paneCount)
    /// Counts up each time a sculpt's buffers are made anew.
    private var sculptsMade = 0
    /// The balls, the brush's ring and the mirror's (`drawSculpting`).
    let sculptMarks = SCNNode()
    var ballsDrawn: BallsKey?
    let ballsNode = SCNNode()
    let ringNode = SCNNode()
    let openingNode = SCNNode()

    private struct SculptsKey: Equatable {
        var look: ModelerViewport.Look
        var made: Int
        /// The sculpt drawn clear, over its balls.
        var clear: Int?
    }

    /// The number a sculpt not made yet is drawn under: the skin of the
    /// first balls while they are dragged.
    static let newSculpt = -1
    private var cagesDrawn: [(look: ModelerViewport.Look, made: Int)?] = Array(repeating: nil, count: ModelerViewSettings.paneCount)
    /// Counts up each time a smooth object's buffers are made anew.
    private var cagesMade = 0
    private let device = MTLCreateSystemDefaultDevice()
    private var drawn: [Drawn?] = Array(repeating: nil, count: ModelerViewSettings.paneCount)
    /// The look the hidden edges were last drawn in; nil when they are to be
    /// drawn again.
    private var dottedLook: ModelerViewport.Look?
    /// The body drawn now, cut into triangles and edges.
    private var shape: (body: ModelerBody, sweepDetail: ModelerDetail?, shape: ModelerViewport.Shape)?
    /// What each viewport draws over the model (`ModelerStageOver.swift`).
    private var overLayers: [Int: ModelerMarkLayer] = [:]
    /// Takes a camera's moves off the main thread.
    let hand = ModelerSceneHand()
    /// The main thread placed the cameras itself since the last move: what it
    /// set reaches the scene when its run loop next rests, and would lie over
    /// a newer move made meanwhile.
    var isPlaced = false
    let labels = ModelerLabelPictures()
    /// Where each viewport's size and hint stand off their points, so they
    /// hold their side.
    var tagPlaces: [Int: [String: CGSize]] = [:]
    var traced: [Int: ModelerTracedPicture] = [:]
    /// The viewports drawing the scene.
    private var views: [ObjectIdentifier: Weak] = [:]

    private struct Weak {
        weak var view: ModelerSceneNSView?
    }

    /// The accent of a redline: what is being drawn, and its measurement.
    static let redline = ModelerSceneNSView.redline

    init(controller: ModelerController) {
        self.controller = controller
        scene.rootNode.addChildNode(world)
        for node in [blueprintNode, gridNode] + drawingNodes + cageNodes + sculptNodes + [sculptMarks, hiddenNode, blueprintMarks, draftNode, pointNode] {
            world.addChildNode(node)
        }
        sculptMarks.addChildNode(ballsNode)
        sculptMarks.addChildNode(ringNode)
        sculptMarks.addChildNode(openingNode)
        addLights(to: scene.rootNode)
        groundShadow.add(to: scene.rootNode)
        layGround(controller.view.units.unit.groundLine)
        ModelerRoom.prepare(for: controller.dress.light)
    }

    /// The ground grid's line spacing now drawn: a metre, or a yard in
    /// inches and feet (`ModelerUnit.groundLine`).
    private var groundLine = 0.0

    /// Lays the ground grid and axes at `spacing`, replacing any laid.
    private func layGround(_ spacing: Double) {
        guard spacing != groundLine else { return }
        groundLine = spacing
        gridNode.childNodes.forEach { $0.removeFromParentNode() }
        let ground = ModelerSceneNSView.groundGrid(spacing: spacing)
        for node in ground { gridNode.addChildNode(node) }
        if let grid = gridNode.childNode(withName: ModelerSceneNSView.gridName, recursively: false) {
            ModelerViewport.setCategory(grid, ModelerViewport.Category.grid)
        }
        if let axes = gridNode.childNode(withName: ModelerSceneNSView.axesName, recursively: false) {
            ModelerViewport.setCategory(axes, ModelerViewport.Category.axes)
        }
        Self.castNoShadow(gridNode)
    }

    func add(_ view: ModelerSceneNSView) {
        views[ObjectIdentifier(view)] = Weak(view: view)
    }

    func forget(_ view: ModelerSceneNSView) {
        views[ObjectIdentifier(view)] = nil
        view.detach()
    }

    var liveViews: [ModelerSceneNSView] { views.values.compactMap(\.view) }

    func overLayer(_ pane: Int) -> ModelerMarkLayer {
        if let layer = overLayers[pane] { return layer }
        let layer = ModelerMarkLayer(pane: pane)
        overLayers[pane] = layer
        world.addChildNode(layer.node)
        isPlaced = true
        return layer
    }

    /// The ground's look follows the viewports' appearance.
    private var isDark: Bool {
        let appearance = liveViews.first?.effectiveAppearance ?? NSApp.effectiveAppearance
        return appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    /// Light and dark switched: draw the model again in the new colours.
    func appearanceChanged() {
        drawn = Array(repeating: nil, count: drawn.count)
        cagesDrawn = Array(repeating: nil, count: cagesDrawn.count)
        sculptsDrawn = Array(repeating: nil, count: sculptsDrawn.count)
        redraw()
    }

    private func addLights(to root: SCNNode) {
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 420
        root.addChildNode(ambient)
        let fill = SCNNode()
        fill.light = SCNLight()
        fill.light?.type = .directional
        fill.light?.intensity = 220
        fill.eulerAngles = SCNVector3(-0.3, -2.4, 0)
        root.addChildNode(fill)
    }

    /// Everything under `node` cast no shadow but the model's faces.
    private static func castNoShadow(_ node: SCNNode) {
        node.castsShadow = false
        node.childNodes.forEach(castNoShadow)
    }

    // MARK: Drawing

    /// Everything one drawing of the model depends on: drawn again only when
    /// one of these changes, never on an orbit.
    struct Drawn: Equatable {
        var body: ModelerBody
        var sweepDetail: ModelerDetail?
        var look: ModelerViewport.Look
        /// The parts drawn round it (`ModelerController+Parts.swift`), the
        /// numbers of those picked whole, and whether they are dimmed.
        var round: ModelerBody?
        var roundLit: Set<Int> = []
        var dimmed = false
        /// The plants round it, drawn as plants (`ModelerViewport.plants`),
        /// and those picked.
        var plants: [ModelerViewport.PlantCopy] = []
        var pickedPlants: Set<UUID> = []
    }

    /// The surroundings cut into triangles, kept while they stay the same.
    private var roundShape: (body: ModelerBody, shape: ModelerViewport.Shape)?
    /// The plants drawn for each viewport's drawing, kept while they and the
    /// look stay the same: a hover lighting a face draws the model again,
    /// and fifty grown trees are not built again for it.
    private var plantsDrawn: [Int: (key: PlantsKey, node: SCNNode)] = [:]
    struct PlantsKey: Equatable {
        var plants: [ModelerViewport.PlantCopy]
        var picked: Set<UUID>
        var look: ModelerViewport.Look
    }

    /// The clay its sculpts are drawn in.
    private var clay = SculptClays.shared.worn.look

    /// The sculpts in the clay picked now: told to what is drawn already, so
    /// nothing is built again however big the model is.
    private func changeClay() {
        let next = SculptClays.shared.worn.look
        guard next != clay else { return }
        clay = next
        for slot in drawingNodes.indices {
            ModelerViewport.changeClay(to: next, under: drawingNodes[slot])
            if drawn[slot]?.look.clay != nil { drawn[slot]?.look.clay = next }
            if cagesDrawn[slot]?.look.clay != nil { cagesDrawn[slot]?.look.clay = next }
            if sculptsDrawn[slot]?.look.clay != nil { sculptsDrawn[slot]?.look.clay = next }
        }
        sculptDrawings.values.forEach { $0.changeClay(to: next) }
    }

    func redraw() {
        changeClay()
        let session = controller.session
        let view = controller.view
        layGround(view.units.unit.groundLine)
        // Smooth objects are drawn on their own (`drawCages`), so a drag of a
        // cage never cuts the rest of the model again.
        let whole = session.preview ?? session.body
        let shown = whole.withoutCages.withoutSculpts
        let hover = session.litFace
        let pulling: Int? = switch session.draft {
        case .pull(let face, _, _, _)?, .offset(let face, _, _, _, _, _)?: face
        default: nil
        }
        let lit = (pulling ?? hover).map { shown.surfaces(ofFaces: [$0]) } ?? session.litSurfaces
        let dark = isDark
        let scale = liveViews.first?.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let drawings = view.drawings
        let wearsMaterials = drawings.looks.contains { $0.display.wearsMaterials }
        let dress = wearsMaterials ? controller.dress : ModelerViewport.Dress()
        // The body is cut into triangles and edges once, not again for a
        // mode switch, a second viewport or a face lit under the pointer; a
        // new body draws the hidden edges again.
        // A sweep whose point is being dragged is drawn at the coarse cut
        // its check made (the full cut costs most of a frame on a long
        // path), and at full detail again where it lands.
        // A cut smooth object is worked out again as it is dragged, so it is
        // drawn at the coarse cut too.
        let cutCage = session.movingCage.map { session.body.finishes?[$0.cage] != nil } ?? false
        let sweepDetail: ModelerDetail? = session.reshapingASweep || session.movingSkin != nil || (cutCage && session.preview != nil) ? .coarse : nil
        // One cut into panels is drawn as its pieces, with the body.
        let cageNudge = updateCages((whole.cages ?? [:]).filter { whole.finishes?[$0.key] == nil })
        let sculptNudge = updateSculpts(whole)
        let clear = controller.sculpting.isDrawingBalls ? controller.sculpting.sculptID ?? Self.newSculpt : nil
        let stale = shape?.body != shown || shape?.sweepDetail != sweepDetail
        if stale {
            hiddenNode.childNodes.forEach { $0.removeFromParentNode() }
            dottedLook = nil
        }
        if stale {
            // A size typed on a big model comes cut already.
            if sweepDetail == nil, let ahead = controller.cutAhead, ahead.body == shown {
                shape = (shown, nil, ahead.shape)
            } else {
                shape = (shown, sweepDetail, ModelerViewport.Shape(shown, sweepDetail: sweepDetail, drawsCages: false))
            }
        }
        // The ground a hair under the faces nudged behind their edges, so a
        // face drawn on the ground is never under it.
        let y = min(ModelerViewport.groundHeight(below: shape?.shape), -2 * max(cageNudge, sculptNudge))
        if y != groundY {
            groundY = y
            gridNode.position = SCNVector3(0, y, 0)
        }
        for slot in drawingNodes.indices {
            guard slot < drawings.looks.count else {
                if drawn[slot] != nil {
                    drawingNodes[slot].childNodes.forEach { $0.removeFromParentNode() }
                    drawn[slot] = nil
                }
                if cagesDrawn[slot] != nil {
                    cageNodes[slot].childNodes.forEach { $0.removeFromParentNode() }
                    cagesDrawn[slot] = nil
                }
                if sculptsDrawn[slot] != nil {
                    sculptNodes[slot].childNodes.forEach { $0.removeFromParentNode() }
                    sculptDrawings.values.forEach { $0.forget(slot: slot) }
                    sculptsDrawn[slot] = nil
                }
                continue
            }
            let paneLook = drawings.looks[slot]
            var look = ModelerViewport.Look(display: paneLook.display, showsEdges: paneLook.showsEdges,
                                            colourHex: controller.colorHex, lit: lit,
                                            dress: paneLook.display.wearsMaterials ? dress : ModelerViewport.Dress(),
                                            dark: dark, scale: scale)
            look.asked = session.askedSurfaces
            if paneLook.display == .shaded { look.clay = clay }
            let round = controller.drawnSurroundings
            let wanted = Drawn(body: shown, sweepDetail: sweepDetail, look: look, round: round.body,
                               roundLit: controller.pickedPartNumbers, dimmed: controller.openPart != nil,
                               plants: round.plants, pickedPlants: controller.pickedPlants)
            if wanted != drawn[slot] {
                drawn[slot] = wanted
                drawModel(look, slot: slot)
            }
            if cagesDrawn[slot].map({ $0.look != look || $0.made != cagesMade }) ?? true {
                cagesDrawn[slot] = (look, cagesMade)
                drawCages(look, slot: slot)
            }
            let sculpts = SculptsKey(look: look, made: sculptsMade, clear: clear)
            if sculptsDrawn[slot] != sculpts {
                sculptsDrawn[slot] = sculpts
                drawSculpts(look, clear: clear, slot: slot)
            }
        }
        drawSculpting()
        // Hidden edges are dots one size on the screen wherever the camera
        // stands (`ModelerViewport.hiddenEdges`): drawn again only for a new
        // body, ground or screen, and one drawing serves every viewport.
        if let pane = view.visiblePanes.first(where: { view.panes[$0].display.showsHiddenEdges }),
           let slot = drawings.slot[pane], let look = drawn[slot]?.look,
           dottedLook.map({ $0.hiddenColour != look.hiddenColour || $0.scale != look.scale }) ?? true {
            drawHiddenEdges(look)
        }

        draftNode.childNodes.forEach { $0.removeFromParentNode() }
        if let draft = session.draft {
            let outline = draft.outline
            // The grid of the plane being drawn on, faintly, round the shape.
            if session.grid > 0, let (face, plane) = Self.plane(of: draft) {
                let runs = ModelerSnap.gridLines(
                    on: plane, around: outline.first ?? plane.origin, spacing: session.grid, reach: 3,
                    inside: face.flatMap { session.picker.soft?.faceOutlines[$0]?.first ?? session.body.outline(of: $0) })
                    .map { $0.map { $0 + plane.normal * 0.0005 } }
                if let grid = Self.lines(runs, colour: Self.redline.withAlphaComponent(0.18)) {
                    draftNode.addChildNode(grid)
                }
            }
        }

        drawGuides(session)
        drawHinge()
        drawBlueprints()
        placeGroundShadow()

        // What the tool in hand is about to draw is a mark, one width on the
        // screen (`ModelerSession.previewMarks`).
        drawSweepPoints(session)

        pointNode.childNodes.forEach { $0.removeFromParentNode() }
        if let hint = session.inference { drawGuide(hint, session: session) }

        // Lines never cast a shadow: only the model's faces do.
        Self.castNoShadow(draftNode)
        Self.castNoShadow(pointNode)
        Self.castNoShadow(blueprintMarks)

        placeViewports(drawings.slot)
    }

    /// A camera moved and nothing else did: each viewport takes its camera
    /// and SceneKit draws it at the next refresh. The model, the ground and
    /// the surroundings stay as drawn. What is drawn at a size that reads
    /// from where the camera stands (the marks of a line being drawn, the
    /// snap point, guides, blueprints) is drawn again whole.
    func cameraMoved() {
        controller.lastWorked = .now
        let sized = [draftNode, pointNode, blueprintNode, blueprintMarks].contains { !$0.childNodes.isEmpty }
        if sized {
            redraw()
            return
        }
        let slots = controller.view.drawings.slot
        // What is drawn of a sculpt goes with the camera, in one step.
        guard sculptDrawings.isEmpty else { return placeViewports(slots) }
        let moves = liveViews.flatMap { [$0.placing(slots[$0.pane] ?? 0), over($0)] }.compactMap(\.self)
        if isPlaced {
            isPlaced = false
            SCNTransaction.flush()
        }
        hand.change { moves.forEach { $0() } }
    }

    /// Every viewport's camera where it stands, and each sculpt drawn for
    /// what they can see of it.
    private func placeViewports(_ slots: [Int: Int]) {
        hand.settle()
        isPlaced = true
        var eyes: [Int: [SculptEye]] = [:]
        for viewport in liveViews {
            let slot = slots[viewport.pane] ?? 0
            viewport.placing(slot)?()
            eyes[slot, default: []].append(viewport.eye)
        }
        for drawing in sculptDrawings.values { for (slot, eyes) in eyes { drawing.reveal(to: eyes, slot: slot) } }
        // In the same step as the cameras, so one frame shows both moved.
        drawOver()
    }

    /// The size of viewport `pane` on screen, when it is.
    func size(of pane: Int) -> CGSize? {
        liveViews.first { $0.pane == pane }?.bounds.size
    }

    /// The blueprints, each drawn by the viewports that show it: flat behind
    /// everything in its own view, standing in its place in a perspective
    /// one that asks for it (`ModelerBlueprint.showing`). A node is made
    /// once per picture and only moved, sized and faded after that. The
    /// picked one is outlined in the accent; Set Size's line is a mark
    /// (`ModelerController.sizingMarks`).
    private func drawBlueprints() {
        let shown = controller.shownBlueprints
        let cameras = controller.paneCameras
        let ids = Set(shown.map(\.id))
        for (id, drawn) in blueprintsDrawn where !ids.contains(id) {
            drawn.behind.removeFromParentNode()
            drawn.standing.removeFromParentNode()
            blueprintsDrawn[id] = nil
        }
        for b in shown {
            var drawn = blueprintsDrawn[b.id]
            if drawn?.image != b.image {
                drawn?.behind.removeFromParentNode()
                drawn?.standing.removeFromParentNode()
                let picture = controller.editor?.store.image(for: b.image)
                let made = (image: b.image,
                            behind: ModelerViewport.blueprintNode(b, picture: picture, behind: true),
                            standing: ModelerViewport.blueprintNode(b, picture: picture, behind: false))
                blueprintNode.addChildNode(made.behind)
                blueprintNode.addChildNode(made.standing)
                blueprintsDrawn[b.id] = made
                drawn = made
            }
            guard let drawn else { continue }
            for (node, showing) in [(drawn.behind, ModelerBlueprint.Showing.behind), (drawn.standing, .standing)] {
                let mask = ModelerViewport.blueprintCategories(b, as: showing, cameras: cameras)
                node.isHidden = mask == 0
                node.categoryBitMask = mask
                if mask != 0 { ModelerViewport.fit(node, to: b) }
            }
        }
        // Their order on screen is the document's: the last on top.
        for (i, b) in shown.enumerated() {
            blueprintsDrawn[b.id]?.behind.renderingOrder = ModelerViewport.BlueprintOrder.behind + i
            blueprintsDrawn[b.id]?.standing.renderingOrder = ModelerViewport.BlueprintOrder.standing
        }

        blueprintMarks.childNodes.forEach { $0.removeFromParentNode() }
        guard let picked = controller.blueprint(controller.pickedBlueprint), ids.contains(picked.id) else { return }
        let mask = ModelerViewport.blueprintCategories(picked, as: .behind, cameras: cameras)
            | ModelerViewport.blueprintCategories(picked, as: .standing, cameras: cameras)
        guard mask != 0 else { return }
        let corners = picked.corners
        if let outline = Self.lines([corners + [corners[0]]], colour: .controlAccentColor, onTop: true) {
            ModelerViewport.setCategory(outline, mask)
            blueprintMarks.addChildNode(outline)
        }
    }

    /// The line a hint runs along, from the corner it runs from, in its
    /// axis's colour: dashed while it is only found, whole and running on
    /// past the pointer while it is held. An edge it is parallel or at
    /// right angles to is lit in the same colour.
    private func drawGuide(_ hint: ModelerInference, session: ModelerSession) {
        guard let guide = hint.guide, let from = hint.from else { return }
        let colour = ModelerSceneNSView.colour(of: guide)
        let run = hint.point - from
        guard run.length > 1e-9 else { return }
        let dir = run.normalized
        // Sized for the viewport the pointer is in.
        let distance = controller.camera(of: controller.pointerPane ?? controller.activePane).distance
        if hint.locked {
            let reach = max(distance * 4, run.length * 2)
            if let node = Self.lines([[from - dir * reach, from + dir * reach]], colour: colour, onTop: true) {
                pointNode.addChildNode(node)
            }
        } else {
            // Dashes run on past the pointer, where the line being drawn
            // does not cover them.
            let dash = ModelerGuide.dashLength(at: distance)
            let total = run.length + max(run.length * 0.35, distance * 0.12)
            let count = min(Int(total / dash), 600)
            var runs: [[Vec3]] = []
            for i in stride(from: 0, to: count, by: 2) {
                runs.append([from + dir * (Double(i) * dash), from + dir * min(Double(i + 1) * dash, total)])
            }
            if let node = Self.lines(runs, colour: colour, onTop: true) { pointNode.addChildNode(node) }
        }
        switch guide {
        case .parallel(let edge), .perpendicular(let edge):
            if let node = Self.lines(session.seenRuns(ofEdge: edge), colour: colour, onTop: true) {
                pointNode.addChildNode(node)
            }
        case .axis, .held, .faceNormal:
            break
        }
    }

    /// Small squares facing the eye round `points`, `size` across, for the
    /// points of a path being drawn or reshaped.
    private func squares(_ points: [Vec3], size: Double) -> [[Vec3]] {
        let camera = controller.camera(of: controller.pointerPane ?? controller.activePane)
        let r = camera.right * (size / 2), u = camera.up * (size / 2)
        return points.map { p in [p - r - u, p + r - u, p + r + u, p - r + u, p - r - u] }
    }

    /// The shape Follow Path has picked, and, with Select, the path of the
    /// sweep under the pointer with its points to drag (the one under the
    /// pointer is a mark, larger).
    private func drawSweepPoints(_ session: ModelerSession) {
        let mark = controller.camera(of: controller.pointerPane ?? controller.activePane).distance * 0.012
        if session.tool == .followPath, let shape = session.profileShape,
           let node = Self.lines([session.body.pathPoints(shape)], colour: .controlAccentColor, onTop: true) {
            draftNode.addChildNode(node)
        }
        if let id = session.shownSweep, let sweep = (session.preview ?? session.body).sweeps?[id] {
            let path = sweep.path
            let run = path.points(detail: .standard)
            // The path, and every shape standing where it stands (a blend's end too): all
            // are handles a drag reshapes (`ModelerSweep.handles`).
            if let node = Self.lines([run] + sweep.shapeOutlines, colour: .controlAccentColor, onTop: true) {
                draftNode.addChildNode(node)
            }
            let anchors = sweep.handles
            let hot = session.hotSweepAnchor
            let cold = anchors.enumerated().filter { $0.offset != hot }.map(\.element)
            if let node = Self.lines(squares(cold, size: mark), colour: .controlAccentColor, onTop: true) {
                draftNode.addChildNode(node)
            }
        }
    }

    /// The tape measure's guides, dashed dark and light by turns so a guide
    /// reads over a pale face and the dark ground alike (the picked one in
    /// the accent). A guide point is a small cross. Dashes are sized for the
    /// viewport the pointer is in, and a line runs well past the view.
    private func drawGuides(_ session: ModelerSession) {
        let distance = controller.camera(of: controller.pointerPane ?? controller.activePane).distance
        let ink = NSColor(white: 0.16, alpha: 1)
        let paper = NSColor(white: 0.92, alpha: 1)
        func runs(_ guide: ModelerGuide) -> [[Vec3]] {
            switch guide.normalized {
            case .line:
                return guide.dashes(about: controller.camera(of: controller.pointerPane ?? controller.activePane).target, distance: distance)
            case .point(let p):
                let k = distance * 0.012
                return [[p - Vec3(k, 0, 0), p + Vec3(k, 0, 0)], [p - Vec3(0, k, 0), p + Vec3(0, k, 0)],
                        [p - Vec3(0, 0, k), p + Vec3(0, 0, k)]]
            }
        }
        if session.showsGuides {
            var inked: [[Vec3]] = []
            var papered: [[Vec3]] = []
            var picked: [[Vec3]] = []
            for (i, guide) in session.guides.enumerated() {
                if i == session.pickedGuide {
                    picked += runs(guide)
                } else if case .point = guide {
                    inked += runs(guide)
                } else {
                    // The dashes in ink, the gaps between them in paper.
                    let dashes = runs(guide)
                    inked += dashes
                    for (a, b) in zip(dashes, dashes.dropFirst()) {
                        if let end = a.last, let start = b.first { papered.append([end, start]) }
                    }
                }
            }
            if let node = Self.lines(papered, colour: paper, onTop: true) { draftNode.addChildNode(node) }
            if let node = Self.lines(inked, colour: ink, onTop: true) { draftNode.addChildNode(node) }
            if let node = Self.lines(picked, colour: .controlAccentColor, onTop: true) { draftNode.addChildNode(node) }
        }
    }

    /// The picked part's hinge as an accent line along it, and, while Set
    /// Hinge waits for its second click, a cross on the first point.
    private func drawHinge() {
        guard let run = controller.hingeRun else { return }
        if run.count == 1, let p = run.first {
            let k = controller.camera(of: controller.pointerPane ?? controller.activePane).distance * 0.015
            let cross = [[p - Vec3(k, 0, 0), p + Vec3(k, 0, 0)], [p - Vec3(0, k, 0), p + Vec3(0, k, 0)],
                         [p - Vec3(0, 0, k), p + Vec3(0, 0, k)]]
            if let node = Self.lines(cross, colour: .controlAccentColor, onTop: true) { draftNode.addChildNode(node) }
            return
        }
        if let node = Self.lines([run], colour: .controlAccentColor, onTop: true) { draftNode.addChildNode(node) }
    }

    static func plane(of draft: ModelerDraft) -> (Int?, ModelerPlane)? {
        switch draft {
        case .rectangle(let face, let plane, _, _), .circle(let face, let plane, _, _), .line(let face, let plane, _, _): (face, plane)
        case .helix(let plane, _, _, _, _): (nil, plane)
        case .pen(let d): (d.face, d.plane)
        case .pull, .tape, .offset, .protractor, .move, .rotate, .scale, .path, .reshape, .divide, .bevel, .shell: nil
        }
    }

    /// Runs of points as lines (`ModelerViewport.lines`).
    static func lines(_ runs: [[Vec3]], colour: NSColor, onTop: Bool = false) -> SCNNode? {
        ModelerViewport.lines(runs, colour: colour, onTop: onTop)
    }

    /// Where the ground lies now, a hair under 0.
    private var groundY: Float = 0

    /// The ground's shadow, given how low what is drawn goes: a model, the
    /// parts round it, a blueprint or a ball reaching under the ground is
    /// seen whole through it.
    private func placeGroundShadow() {
        var low = [shape?.shape.lowest].compactMap { $0 }
        low += cageDrawings.compactMap(\.lowest)
        low += sculptDrawings.values.compactMap(\.lowest)
        if let round = drawn.lazy.compactMap({ $0 }).first {
            if round.round != nil, let there = roundShape?.shape.lowest { low.append(there) }
            low += round.plants.map(\.foot.y)
        }
        for b in controller.shownBlueprints { low += b.corners.map { Float($0.y) } }
        if let balls = ballsDrawn { low += balls.skeleton.balls.map { Float($0.center.y - $0.radius) } }
        groundShadow.place(ground: groundY, lowest: low.min())
    }

    /// Each smooth object's buffers brought up to `cages`, made or let go;
    /// how far back the furthest of them is drawn behind its wires.
    private func updateCages(_ cages: [Int: ModelerCage]) -> Float {
        let gone = cageDrawings.filter { cages[$0.id] == nil }
        if !gone.isEmpty {
            cageDrawings.removeAll { cages[$0.id] == nil }
            cagesMade += 1
        }
        for id in cages.keys.sorted() {
            guard let cage = cages[id], let device else { continue }
            if let there = cageDrawings.first(where: { $0.id == id }) {
                if !there.update(cage) { cagesMade += 1 }
            } else if let new = ModelerCageDrawing(id: id, cage: cage, device: device) {
                cageDrawings.append(new)
                cagesMade += 1
            }
        }
        return cageDrawings.map(\.nudge).max() ?? 0
    }

    /// Each sculpt's buffers brought up to the body's, made or let go; how far
    /// back the furthest is drawn. The skin of balls under a drag stands in
    /// for the one it will replace.
    private func updateSculpts(_ body: ModelerBody) -> Float {
        var wanted = (body.sculpts ?? [:]).mapValues(\.mesh)
        if let skin = controller.sculpting.skin { wanted[controller.sculpting.sculptID ?? Self.newSculpt] = skin }
        wanted.merge(controller.sculpting.standIns) { $1 }
        guard !wanted.isEmpty || !sculptDrawings.isEmpty else { return 0 }
        for id in sculptDrawings.keys where wanted[id] == nil {
            sculptDrawings[id] = nil
            sculptsMade += 1
        }
        for (id, mesh) in wanted { showSculpt(id, mesh) }
        return sculptDrawings.values.map(\.nudge).max() ?? 0
    }

    /// Draws `mesh` as sculpt `id` from now on; `again` even when it is the
    /// one shown last.
    func showSculpt(_ id: Int, _ mesh: SculptMesh, again: Bool = false) {
        if let there = sculptDrawings[id] {
            there.show(mesh, again: again)
            if there.hasOutgrown { sculptsMade += 1 }
        } else if let device, let new = ModelerSculptDrawing(id: id, mesh: mesh, device: device, tintsRegions: controller.sculpting.showsRegions) {
            sculptDrawings[id] = new
            sculptsMade += 1
        }
    }

    /// The line where the two sides of sculpt `id` meet; nil draws none.
    /// `faint`: only to show where it is.
    func drawMiddle(_ middle: SculptMiddle?, faint: Bool = false, on id: Int?) {
        for drawing in sculptDrawings.values where drawing.middleIsFaint != faint { drawing.middleIsFaint = faint }
        for (one, drawing) in sculptDrawings { drawing.middle = one == id ?? Self.newSculpt ? middle : nil }
    }

    /// The regions' colours come on or go.
    func tintRegions(_ on: Bool) {
        for drawing in sculptDrawings.values where drawing.tintsRegions != on {
            drawing.tintsRegions = on
            if drawing.mesh.region != nil { drawing.show(drawing.mesh, again: true) }
        }
        redraw()
    }

    /// What a brush changed of sculpt `id`, drawn at the next refresh.
    func brushed(_ id: Int, _ change: SculptChange) {
        guard let drawing = sculptDrawings[id], !change.isEmpty else { return }
        drawing.apply(change)
        placeGroundShadow()
        controller.lastWorked = .now
        for view in liveViews { view.needsDisplay = true }
    }

    /// The sculpt `ray` meets first as they are drawn: among millions of
    /// triangles in a tenth of a millisecond.
    func sculpt(along ray: ModelerRay) -> (id: Int, hit: SculptHit)? {
        sculptDrawings.compactMap { id, drawing in id < 0 ? nil : drawing.hit(ray).map { (id: id, hit: $0) } }
            .min { $0.hit.distance < $1.hit.distance }
    }

    /// Where `ray` meets sculpt `id` as it is drawn.
    func hit(_ ray: ModelerRay, sculpt id: Int) -> SculptHit? { sculptDrawings[id]?.hit(ray) }

    /// The stroke on `id` left `mesh`, which is what is drawn already.
    func settled(_ id: Int, _ mesh: SculptMesh) {
        sculptDrawings[id]?.settled(mesh)
        // Its shade on the floor is of what it was half as big ago.
        if sculptDrawings[id]?.hasOutgrown == true { sculptsMade += 1 }
    }

    /// Several changes of a brush, drawn once.
    func takingBrushing(_ work: () -> Void) {
        for drawing in sculptDrawings.values { drawing.isHeld = true }
        work()
        for drawing in sculptDrawings.values { drawing.isHeld = false }
    }

    private func drawSculpts(_ look: ModelerViewport.Look, clear: Int?, slot: Int) {
        let holder = sculptNodes[slot]
        holder.childNodes.forEach { $0.removeFromParentNode() }
        for (id, drawing) in sculptDrawings {
            show(drawing.nodes(look: look, style: id == clear ? .skin : .model, slot: slot), in: holder, slot: slot)
        }
    }

    private func drawCages(_ look: ModelerViewport.Look, slot: Int) {
        let holder = cageNodes[slot]
        holder.childNodes.forEach { $0.removeFromParentNode() }
        for drawing in cageDrawings { show(drawing.nodes(look: look, slot: slot), in: holder, slot: slot) }
    }

    // MARK: The model, as each display mode draws it

    private func drawModel(_ look: ModelerViewport.Look, slot: Int) {
        let holder = drawingNodes[slot]
        holder.childNodes.forEach { $0.removeFromParentNode() }
        drawSurroundings(look, slot: slot, into: holder)
        guard let cut = shape?.shape else { return }
        show(ModelerViewport.model(cut, look: look), in: holder, slot: slot)
    }

    private func show(_ made: ModelerViewport.Model, in holder: SCNNode, slot: Int) {
        ModelerViewport.categorize(made, slot: slot)
        if let faces = made.faces { holder.addChildNode(faces) }
        if let shadow = made.shadow { holder.addChildNode(shadow) }
        if let depth = made.depth {
            Self.castNoShadow(depth)
            holder.addChildNode(depth)
        }
        if let edges = made.edges {
            Self.castNoShadow(edges)
            holder.addChildNode(edges)
        }
        if let loose = made.loose {
            Self.castNoShadow(loose)
            holder.addChildNode(loose)
        }
        if let cage = made.cage {
            Self.castNoShadow(cage)
            holder.addChildNode(cage)
        }
    }

    /// The other parts round the body being worked on: as the model is
    /// drawn at the top level (the picked ones lit), faint inside a part,
    /// SketchUp's Edit Group look.
    private func drawSurroundings(_ look: ModelerViewport.Look, slot: Int, into holder: SCNNode) {
        guard let wanted = drawn[slot] else { return }
        drawPlants(wanted, look: look, slot: slot, into: holder)
        guard let round = wanted.round, round.holdsSurfaces else { return }
        if roundShape?.body != round { roundShape = (round, ModelerViewport.Shape(round)) }
        guard let cut = roundShape?.shape else { return }
        var roundLook = look
        roundLook.lit = wanted.roundLit.isEmpty ? [] : ModelerAssembly.surfaces(cut.mesh.surfaces.map(\.name), ofParts: wanted.roundLit)
        // Names are each body's own: what is asked for is on the one worked on.
        roundLook.asked = []
        let made = ModelerViewport.model(cut, look: roundLook)
        ModelerViewport.categorize(made, slot: slot)
        let node = SCNNode()
        for part in [made.faces, made.depth, made.edges, made.loose, made.cage].compactMap({ $0 }) {
            if part !== made.faces { Self.castNoShadow(part) }
            node.addChildNode(part)
        }
        if wanted.dimmed { node.opacity = 0.28 }
        holder.addChildNode(node)
    }

    /// The plants round the body, grown in their boxes; their outlines cast
    /// no shadow. Faint, as the rest is, inside a part.
    private func drawPlants(_ wanted: Drawn, look: ModelerViewport.Look, slot: Int, into holder: SCNNode) {
        guard !wanted.plants.isEmpty else {
            plantsDrawn[slot] = nil
            return
        }
        var plain = look
        plain.lit = []
        plain.asked = []
        let key = PlantsKey(plants: wanted.plants, picked: wanted.pickedPlants, look: plain)
        let node: SCNNode
        if let kept = plantsDrawn[slot], kept.key == key {
            node = kept.node
        } else {
            node = ModelerViewport.plants(wanted.plants, look: plain, picked: wanted.pickedPlants)
            let bit = ModelerViewport.Category.drawing(slot)
            ModelerViewport.setCategory(node, bit | ModelerViewport.Category.castsShadow)
            node.enumerateHierarchy { child, _ in
                if child.name == ModelerViewport.plantBoxName {
                    ModelerViewport.setCategory(child, bit)
                    Self.castNoShadow(child)
                }
            }
            plantsDrawn[slot] = (key, node)
        }
        node.opacity = wanted.dimmed ? 0.28 : 1
        holder.addChildNode(node)
    }

    private func drawHiddenEdges(_ look: ModelerViewport.Look) {
        hiddenNode.childNodes.forEach { $0.removeFromParentNode() }
        dottedLook = look
        if let cut = shape?.shape, case let runs = cut.runs + cut.looseRuns, let node = ModelerViewport.hiddenEdges(runs, look: look) {
            Self.castNoShadow(node)
            ModelerViewport.setCategory(node, ModelerViewport.Category.hiddenEdges)
            hiddenNode.addChildNode(node)
        }
    }
}

// MARK: One viewport

final class ModelerSceneNSView: SCNView {
    let stage: ModelerStage
    /// Which of the four viewports this is, in reading order.
    let pane: Int
    weak var editor: EditorState?

    private let cameraNode = SCNNode()
    private var orbiting: (last: CGPoint, pan: Bool, pivot: Vec3?)?
    /// The Zoom tool's drag: where it went down and where it was last.
    private var zooming: (at: CGPoint, last: CGPoint)?
    /// What a two-finger orbit turns about, found where the gesture began.
    private var scrollPivot: (pivot: Vec3?, at: TimeInterval)?
    /// Where Select's press went down, and whether it went down on empty
    /// space (a drag from there draws a box) or on a thing (only a click).
    private var selecting: (at: CGPoint, onEmpty: Bool)?
    /// Select's drag has gone far enough to be a box.
    private var boxing = false
    /// Where a drag moving the picked blueprint last was.
    private var movingBlueprintFrom: CGPoint?
    /// The corner a drag sizes the picked blueprint by, and it as it was.
    private var sizingBlueprint: (corner: Int, was: ModelerBlueprint)?
    /// Where a press beside the clay went down.
    private var pressedOff: CGPoint?
    private var tracking: NSTrackingArea?
    /// The Sculpt tool has the left button.
    private var isSculpting = false
    /// The point of the model a right click opened its menu on.
    private var lampSpot: (point: Vec3, normal: Vec3)?

    var controller: ModelerController { stage.controller }

    /// The accent of a redline: what is being drawn, and its measurement.
    static let redline = ModelerViewport.redline

    init(stage: ModelerStage, pane: Int, editor: EditorState) {
        self.stage = stage
        self.pane = pane
        self.editor = editor
        super.init(frame: .zero, options: nil)
        scene = stage.scene
        allowsCameraControl = false
        autoenablesDefaultLighting = false
        antialiasingMode = .multisampling4X
        rendersContinuously = false
        #if PHOTONZ_PLAYTEST
        delegate = ModelerFrameClock.shared
        #endif
        // As many frames as the display shows: 120 a second on a ProMotion
        // screen (SceneKit's own default is 60).
        preferredFramesPerSecond = 120
        let camera = SCNCamera()
        camera.zNear = 0.01
        camera.zFar = 5_000
        camera.projectionDirection = .vertical
        cameraNode.camera = camera
        stage.scene.rootNode.addChildNode(cameraNode)
        pointOfView = cameraNode
        stage.add(self)
        // A picture let go on a viewport becomes a blueprint in its view.
        registerForDraggedTypes([.fileURL])
        setAccessibilityLabel(pane == ModelerViewSettings.mainPane ? "Model" : "Model, viewport \(pane + 1)")
        setAccessibilityRole(.group)
        // Unseen until SceneKit has drawn it once with its camera placed:
        // its first render came in the system's look with the camera at the
        // origin, a white frame with a flat horizon on every way into the
        // modelling view (modeler-door-walk, 2026-12-15). The viewport draws
        // the ground's colour behind it meanwhile (`ModelingView`).
        updateBackground()
        alphaValue = 0
    }

    /// Whether the view has been shown after its first placed render.
    private var revealed = false

    private func revealOnceDrawn() {
        guard !revealed, window != nil, bounds.width > 0, bounds.height > 0 else { return }
        revealed = true
        Task { @MainActor [weak self] in
            // Two or three display frames: the placed camera's render lands.
            try? await Task.sleep(for: .milliseconds(50))
            self?.alphaValue = 1
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    /// Taken off the screen: its camera leaves the shared scene.
    func detach() {
        cameraNode.removeFromParentNode()
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Keys reach the view through the window's key router, ahead of any
        // key equivalent (`TimelineKeyRouter`).
        if let window, let editor { TimelineKeyRouter.register(editor, in: window) }
        // A window that opens straight into 3D (the head guide's) has no flat
        // canvas to size it when it lands, and stood at the smallest it goes.
        if let window { editor?.canvasDidMoveToWindow(window) }
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(windowLostKey), name: NSWindow.didResignKeyNotification, object: window)
        }
        if let screen = window?.screen ?? NSScreen.main { preferredFramesPerSecond = screen.maximumFramesPerSecond }
        updateBackground()
    }

    /// Option may come up again where this window cannot see it.
    @objc private func windowLostKey(_ note: Notification) { controller.optionLost() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBackground()
        stage.appearanceChanged()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect, .mouseEnteredAndExited],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func layout() {
        super.layout()
        stage.redraw()
    }

    private var isDark: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }

    private func updateBackground() {
        let ground = isDark ? NSColor(white: 0.13, alpha: 1) : NSColor(white: 0.93, alpha: 1)
        backgroundColor = ground
        // The layer too, which is what shows before SceneKit has drawn.
        wantsLayer = true
        layer?.backgroundColor = ground.cgColor
    }

    /// Points in the view, top-left origin, as the session reads them.
    private func viewPoint(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: p.x, y: bounds.height - p.y)
    }

    private func ray(_ point: CGPoint) -> ModelerRay {
        controller.camera(of: pane).ray(at: point, in: bounds.size)
    }

    /// Where it looks from, for what of a sculpt it can see.
    var eye: SculptEye {
        SculptEye(controller.camera(of: pane), size: bounds.size, scale: Double(window?.backingScaleFactor ?? 2))
    }

    /// Puts this viewport's camera where its camera stands, drawing the
    /// model's drawing `slot` and what its Show rows ask for.
    func placing(_ slot: Int) -> ModelerSceneHand.Change? {
        let camera = controller.camera(of: pane)
        let look = controller.view.panes.indices.contains(pane) ? controller.view.panes[pane] : ModelerPane.defaults[3]
        revealOnceDrawn()
        guard cameraNode.camera != nil else { return nil }
        let categories = ModelerViewport.cameraCategories(slot: slot, pane: look, eyeAboveGround: camera.eye.y >= 0)
            | ModelerViewport.Category.blueprint(pane) | ModelerViewport.Category.overlay(pane)
        // Moved by one thread at a time (`ModelerSceneHand`).
        nonisolated(unsafe) let node = cameraNode
        return {
            guard let lens = node.camera else { return }
            lens.fieldOfView = camera.fieldOfView
            // Parallel shows as much as perspective does at the target's depth,
            // so the switch does not jump (`ModelerCamera.halfHeightAtTarget`).
            lens.usesOrthographicProjection = camera.parallel
            lens.orthographicScale = camera.halfHeightAtTarget
            lens.categoryBitMask = categories
            // The camera's own axes, so a view straight down (Top, Bottom) keeps
            // the back at the top of the view. Not `simdLook`: asked for an
            // exact half turn, Back, it faces the wrong way as soon as the
            // target is off the middle, and the view came up empty.
            func axis(_ v: Vec3, _ w: Float) -> SIMD4<Float> { SIMD4(Float(v.x), Float(v.y), Float(v.z), w) }
            node.simdTransform = simd_float4x4(axis(camera.right, 0), axis(camera.up, 0), axis(camera.forward * -1, 0), axis(camera.eye, 1))
        }
    }

    static let axisColours: [ModelerAxis: NSColor] = [
        .red: NSColor(srgbRed: 0.86, green: 0.2, blue: 0.18, alpha: 1),
        .green: NSColor(srgbRed: 0.2, green: 0.66, blue: 0.3, alpha: 1),
        .blue: NSColor(srgbRed: 0.2, green: 0.4, blue: 0.9, alpha: 1),
    ]

    /// Parallel and at right angles to an edge: one colour, apart from the
    /// three axes and the redline red.
    static let edgeGuide = NSColor(srgbRed: 0.78, green: 0.22, blue: 0.78, alpha: 1)

    static func colour(of guide: ModelerInference.Guide) -> NSColor {
        switch guide {
        case .axis(let a): axisColours[a] ?? redline
        case .parallel, .perpendicular: edgeGuide
        case .held: NSColor(white: 0.45, alpha: 1)
        case .faceNormal: edgeGuide
        }
    }

    /// The ground: a faint grid (a metre, or a yard), and the three axes in red (across),
    /// blue (up) and green (in depth), each a node of its own so Show can
    /// leave one out.
    static func groundGrid(spacing: Double = 1) -> [SCNNode] {
        let (grid, axes) = ModelerViewport.ground(spacing: spacing, axisColours: axisColours)
        grid.name = gridName
        axes.name = axesName
        return [grid, axes]
    }

    static let gridName = "Ground grid"
    static let axesName = "Axes"

    // MARK: Pointer

    override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        controller.shift(event.modifierFlags.contains(.shift))
        controller.modifiers(event.modifierFlags, at: event.timestamp)
        controller.sculpting.dragSlice(to: nil, flags: event.modifierFlags)
        controller.sculpting.optionHeld(event.modifierFlags.contains(.option))
    }

    override func mouseEntered(with event: NSEvent) {
        controller.pointer(in: pane)
    }

    override func mouseExited(with event: NSEvent) {
        if controller.session.tool == .sculpt { controller.sculpting.left() }
    }

    /// How hard a pen presses; a mouse always presses whole.
    private static func pressure(_ event: NSEvent) -> Double {
        event.subtype == .tabletPoint ? Double(event.pressure) : 1
    }

    override func mouseMoved(with event: NSEvent) {
        controller.pointer(in: pane)
        controller.pointerMovesOn(at: event.timestamp)
        let tool = controller.session.tool
        if tool == .select || tool == .sculpt { controller.hoverBlueprint(at: viewPoint(event), pane: pane, size: bounds.size) }
        if tool == .sculpt {
            let p = viewPoint(event)
            // The key itself goes to whatever is being typed in, so the pointer says it too.
            controller.sculpting.optionHeld(event.modifierFlags.contains(.option))
            controller.sculpting.hover(ray(p), camera: controller.camera(of: pane), at: p, size: bounds.size)
            return
        }
        controller.shift(event.modifierFlags.contains(.shift))
        let p = viewPoint(event)
        // The ray is read before the change: the session cannot be read
        // while it is being changed. An edge behind a face can be found in
        // a viewport drawn see-through, whichever is active.
        let r = ray(p)
        let through = controller.view.panes.indices.contains(pane) && controller.view.panes[pane].display.picksThroughFaces
        let height = Double(bounds.height)
        let refusedBefore = controller.session.followRefused
        controller.change {
            $0.holdOption(event.modifierFlags.contains(.option))
            $0.seesThrough = through
            $0.viewHeight = height
            $0.move(r, at: p)
        }
        // A path Follow Path would refuse says why before the click.
        if let refused = controller.session.followRefused, refused != refusedBefore {
            controller.say(ModelerSession.label(for: .pathAlongFace(refused.end)))
        }
        if controller.sizing != nil { controller.sizingHover(r) }
    }

    override func mouseDown(with event: NSEvent) {
        controller.optionTap.spoil()
        // A number typed in the tool's options and not sent with Return is the
        // size this very press is to draw.
        if !controller.session.options.isEmpty { _ = NumberFieldDraft.landNow() }
        window?.makeFirstResponder(self)
        controller.activate(pane)
        controller.pointer(in: pane)
        let p = viewPoint(event)
        // Set Size takes its two clicks on the blueprint, whatever is in hand.
        if controller.sizing != nil {
            controller.sizingClick(ray(p))
            return
        }
        // Set Hinge takes its two clicks on the part's edges, whatever is in
        // hand (`ModelerController+Hinge.swift`); Control still orbits.
        if controller.hingeSetting != nil, !event.modifierFlags.contains(.control) {
            _ = controller.hingeClick(ray(p))
            return
        }
        // Position Pattern: a press on a patterned face carries its pattern.
        if controller.positioningPattern, !event.modifierFlags.contains(.control), controller.pressPattern(ray(p)) {
            return
        }
        // With Select or a brush in hand the picked blueprint is sized by a
        // corner, and slid from anywhere the model or the clay does not cover.
        let isFree = controller.session.tool == .select ? !controller.session.pressesSomething
            : controller.session.tool == .sculpt && !controller.sculpting.takes(ray(p), camera: controller.camera(of: pane), size: bounds.size)
        let isPlacing = [.select, .sculpt].contains(controller.session.tool) && !event.modifierFlags.contains(.control)
        if isPlacing, let corner = controller.blueprintCorner(at: p, pane: pane, size: bounds.size), let was = controller.blueprint(controller.pickedBlueprint) {
            sizingBlueprint = (corner, was)
            return
        }
        if isPlacing, isFree, controller.pressesPickedBlueprint(ray(p), pane: pane) {
            movingBlueprintFrom = p
            return
        }
        // Control and Option with a brush in hand: the drag sets its size and
        // strength (`SculptBrushDrag`), on the sculpt or off it.
        if controller.session.tool == .sculpt, event.modifierFlags.isSuperset(of: [.control, .option]),
           controller.sculpting.beginSetting(at: p, ray: ray(p), camera: controller.camera(of: pane), size: bounds.size, pane: pane) {
            isSculpting = true
            return
        }
        // Sculpt: balls and brushes take a press on the sculpt; off it the
        // drag turns the view. Control still orbits.
        if controller.session.tool == .sculpt, !event.modifierFlags.contains(.control) {
            if controller.sculpting.isSlicing {
                isSculpting = true
                controller.sculpting.pressSlice(at: p, ray: ray(p), pane: pane, size: bounds.size, flags: event.modifierFlags)
                return
            }
            controller.sculpting.optionHeld(event.modifierFlags.contains(.option))
            isSculpting = controller.sculpting.press(ray(p), camera: controller.camera(of: pane), at: p, size: bounds.size,
                                                     flags: event.modifierFlags, pressure: Self.pressure(event))
            if isSculpting {
                controller.pickBlueprint(nil)
            } else {
                pressedOff = p
                orbiting = (p, event.modifierFlags.contains(.shift), pivot(at: p))
            }
            return
        }
        // Option double click: the view centres on the point clicked.
        if event.clickCount == 2, event.modifierFlags.contains(.option), controller.session.draft == nil {
            centre(at: p)
            return
        }
        // Control, or the Orbit tool, turns the camera (Shift pans); the Pan
        // tool slides it; the Zoom tool moves it in and out.
        let tool = controller.session.tool
        if event.modifierFlags.contains(.control) || tool == .orbit || tool == .pan {
            let pan = tool == .pan || event.modifierFlags.contains(.shift)
            orbiting = (p, pan, pan ? nil : pivot(at: p))
            return
        }
        if tool == .zoom {
            zooming = (p, p)
            return
        }
        // Select on a sweep's path point moves it; anywhere else a click
        // picks and a drag from empty space draws a box.
        // A press on a smooth object's cage picks that part and drags it;
        // with Shift or Command it changes the pick, as a click on a solid.
        let changing = event.modifierFlags.contains(.shift) || event.modifierFlags.contains(.command)
        let onCage = controller.session.tool == .select && controller.session.draft == nil
            && !controller.session.cageCommandUnderWay && controller.session.cageUnder(ray(p)) != nil
        // A press on a drawn curve or a point of one drags it; with Shift or
        // Command it changes the pick.
        let onCurve = !onCage && controller.session.tool == .select && controller.session.skinGrab(ray(p)) != nil
        // A double click on a cage's edge picks its loop (with Shift or
        // Command the release below does, as a click on a solid's does).
        if onCage, !changing, event.clickCount == 2 {
            let r = ray(p)
            controller.change { $0.pickLoop(r) }
            return
        }
        if controller.session.tool == .select,
           onCage || onCurve ? changing : !controller.session.pressesSomething {
            selecting = (p, !onCage && controller.session.skinUnder(ray(p)) == nil && controller.session.under(ray(p)) == nil)
            boxing = false
            return
        }
        let r = ray(p)
        if event.clickCount == 2 {
            controller.act { $0.doubleClick(r, at: p) }
            return
        }
        // Clay is sized by its own handles: Scale did nothing to it and said
        // nothing.
        if tool == .scale, controller.session.body.sculpt(along: r) != nil {
            controller.sculpting.take(.stretch)
            controller.say("Stretch sizes clay")
            return
        }
        // Move, Rotate or Scale on parts picked whole carries them.
        controller.carryPickedParts()
        controller.act {
            $0.holdOption(event.modifierFlags.contains(.option))
            return $0.press(r, at: p)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let p = viewPoint(event)
        if controller.patternDrag != nil {
            let flags = event.modifierFlags
            controller.dragPattern(ray(p), shift: flags.contains(.shift), option: flags.contains(.option))
            return
        }
        if let (corner, was) = sizingBlueprint {
            controller.sizeBlueprint(was, corner: corner, to: ray(p))
            return
        }
        if let from = movingBlueprintFrom {
            controller.moveBlueprint(from: from, to: p, pane: pane, size: bounds.size)
            movingBlueprintFrom = p
            return
        }
        if isSculpting {
            if controller.sculpting.set(to: p, ray: ray(p)) { return }
            if !controller.sculpting.dragSlice(to: p, flags: event.modifierFlags) {
                controller.sculpting.dragged(ray(p), at: p, option: event.modifierFlags.contains(.option), pressure: Self.pressure(event))
            }
            return
        }
        if orbiting != nil {
            orbit(to: p)
            return
        }
        if let (at, last) = zooming {
            let size = bounds.size
            controller.cameraMovedByHand()
            controller.moveCamera { $0.zoomDrag(by: Double(p.y - last.y), toward: at, in: size) }
            controller.moved(.zoom)
            zooming = (at, p)
            return
        }
        if let (from, onEmpty) = selecting {
            guard onEmpty, boxing || hypot(p.x - from.x, p.y - from.y) > ModelerSession.dragSlop else { return }
            boxing = true
            let flags = event.modifierFlags
            controller.dragPickBox(pane: pane, from: from, to: p, size: bounds.size,
                                   ModelerPickChange(shift: flags.contains(.shift), command: flags.contains(.command)))
            return
        }
        let r = ray(p)
        controller.change {
            $0.holdOption(event.modifierFlags.contains(.option))
            $0.drag(r, at: p)
        }
    }

    override func mouseUp(with event: NSEvent) {
        let p = viewPoint(event)
        if controller.patternDrag != nil {
            controller.releasePattern()
            return
        }
        if movingBlueprintFrom != nil || sizingBlueprint != nil {
            movingBlueprintFrom = nil
            sizingBlueprint = nil
            controller.endBlueprintMove()
            return
        }
        if isSculpting {
            isSculpting = false
            controller.sculpting.released()
            return
        }
        if orbiting != nil || zooming != nil {
            if controller.session.tool == .sculpt {
                controller.sculpting.clickedOff(at: p)
                // A click beside the clay picks the blueprint there, to be
                // placed, or lets go of it.
                if let off = pressedOff, hypot(p.x - off.x, p.y - off.y) <= ModelerSession.dragSlop, !controller.sculpting.putsLumps {
                    controller.pickBlueprint(controller.blueprint(under: ray(off), pane: pane)?.id)
                }
                pressedOff = nil
            }
            orbiting = nil
            zooming = nil
            controller.turnEnded()
            return
        }
        if let (from, _) = selecting {
            selecting = nil
            if boxing {
                boxing = false
                controller.endPickBox()
                return
            }
            // Select's click picks what is under it (where it went down: a
            // hand that slid a little still means the thing it pressed):
            // what Frame Selection frames. Shift adds, Command takes away,
            // both toggle; a double click picks a loop, a triple click
            // everything joined (`ModelerPicking`).
            let r = ray(from)
            let flags = event.modifierFlags
            let change = ModelerPickChange(shift: flags.contains(.shift), command: flags.contains(.command))
            // A part picked whole, entered, or left (`ModelerController+Parts`).
            if controller.selectClick(r, clicks: event.clickCount, change: change) { return }
            switch event.clickCount {
            case 2: controller.change { $0.pickLoop(r, change) }
            case 3...: controller.change { $0.pickConnected(r, change) }
            default:
                controller.change { $0.pick(r, change) }
                // Nothing of the model under it: an unlocked blueprint.
                if change == .replace { controller.pickAfterModel(r, pane: pane) }
            }
            return
        }
        let r = ray(p)
        controller.act(letsGo: true) {
            $0.holdOption(event.modifierFlags.contains(.option))
            return $0.release(r, at: p)
        }
    }

    /// The right-click menu on a flat face: Follow Path from it (the face
    /// is the profile; the next click picks the path).
    override func menu(for event: NSEvent) -> NSMenu? {
        guard event.type == .rightMouseDown else { return nil }
        controller.optionTap.spoil()
        let r = ray(viewPoint(event))
        let session = controller.session
        let menu = NSMenu()
        // Sculpting, beside the clay: the reference picture there.
        if session.tool == .sculpt, session.body.sculpt(along: r) == nil, controller.sculpting.sketch.isEmpty || !controller.sculpting.isDrawingBalls,
           let b = controller.blueprint(under: r, pane: pane, takingLocked: true) {
            if !b.locked { controller.pickBlueprint(b.id) }
            for item in blueprintItems(b) { menu.addItem(item) }
            controller.activate(pane)
            return menu
        }
        // Sculpting: the ball under the pointer, or the sculpt's own rows.
        if session.tool == .sculpt || session.body.sculpt(along: r) != nil, let rows = sculptItems(r) {
            menu.autoenablesItems = false
            for item in rows { menu.addItem(item) }
            controller.activate(pane)
            return menu
        }
        // A part standing whole: it is picked, and Delete takes it.
        if let part = controller.partUnder(r) {
            if !controller.pickedParts.contains(part.id) { controller.pickPart(part.id) }
            for action in controller.partFacts?.actions ?? [] { menu.addItem(actionItem(action)) }
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            if let lamps = lampItem(r) { menu.addItem(lamps); menu.addItem(.separator()) }
            menu.addItem(deleteItem())
            controller.activate(pane)
            return menu
        }
        // On an edge: Divide, SketchUp's place for it, and Bevel (B) to
        // round or cut it; on a softened edge's round, Bevel and Make Sharp.
        let onEdge = session.picker.edge(along: r, throughFaces: session.seesThrough)?.edge
        if let edge = onEdge {
            let item = NSMenuItem(title: "Divide", action: #selector(divideFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = edge
            menu.addItem(item)
        }
        if let edge = onEdge ?? session.picker.softEdge(along: r)?.edge, session.body.softenProblem(edge) == nil {
            let bevel = NSMenuItem(title: ModelerTool.bevel.title, action: #selector(bevelFromMenu(_:)),
                                   keyEquivalent: ModelerTool.bevel.letter.map { String($0) } ?? "")
            bevel.keyEquivalentModifierMask = []
            bevel.target = self
            bevel.representedObject = edge
            if session.body.softening(of: edge) == nil {
                let round = NSMenuItem(title: ModelerPickAction.round.title, action: #selector(roundFromMenu(_:)), keyEquivalent: "")
                round.target = self
                round.representedObject = edge
                menu.addItem(round)
            }
            menu.addItem(bevel)
            if session.body.softening(of: edge) != nil {
                let sharp = NSMenuItem(title: "Make Sharp", action: #selector(makeSharpFromMenu(_:)), keyEquivalent: "")
                sharp.target = self
                sharp.representedObject = edge
                menu.addItem(sharp)
            }
        }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        // On a smooth object: its part is picked (unless it already is),
        // and the cage's commands act on the pick.
        if let hit = session.cageUnder(r) {
            if session.cagePick?.cage != hit.cage || session.cagePick?.contains(hit.part) != true {
                controller.change { $0.setCagePick(ModelerCagePick.applying([hit.part], cage: hit.cage, to: nil, .replace)) }
            }
            menu.autoenablesItems = false
            for item in cageItems() { menu.addItem(item) }
            menu.addItem(.separator())
            if let thicken = modelRow(.modelerThicken) { menu.addItem(thicken) }
            if controller.session.suits(.putBack) { menu.addItem(skinRow(.putBack)) }
            menu.addItem(.separator())
            let delete = deleteItem()
            delete.isEnabled = controller.session.canDeletePick
            menu.addItem(delete)
            controller.activate(pane)
            return menu
        }
        // On a drawn curve or a surface: it is picked (unless it already
        // is), and the surface commands act on the pick.
        if onEdge == nil, let hit = session.skinUnder(r) {
            controller.change { $0.pickSkinUnderMenu(hit) }
            menu.autoenablesItems = false
            for item in skinItems() { menu.addItem(item) }
            menu.addItem(.separator())
            let delete = deleteItem()
            delete.isEnabled = controller.session.canDeletePick
            menu.addItem(delete)
            controller.activate(pane)
            return menu
        }
        // On a sweep: how it holds its profile, switched in place.
        if let sweep = session.picker.sweep(along: r), let hold = session.body.sweeps?[sweep]?.hold {
            let item = NSMenuItem(title: "Keep Level", action: #selector(switchSweepHold(_:)), keyEquivalent: "")
            item.state = hold == .level ? .on : .off
            item.target = self
            item.representedObject = sweep
            menu.addItem(item)
            if let row = ModelerMenu.row(.modelerThicken) {
                let thicken = NSMenuItem(title: row.title, action: #selector(thickenSweepFromMenu(_:)), keyEquivalent: "")
                thicken.target = self
                thicken.toolTip = row.tip
                thicken.representedObject = sweep
                menu.addItem(thicken)
            }
            // A blended sweep: where along the path it changes shape, and
            // its end shape's seam turned when the match is not the one wanted.
            if let blend = session.body.sweeps?[sweep]?.blend {
                let sub = NSMenu()
                for ease in ModelerBlendEase.allCases {
                    let row = NSMenuItem(title: ease.label, action: #selector(setBlendEase(_:)), keyEquivalent: "")
                    row.state = blend.curve == nil && blend.ease == ease ? .on : .off
                    row.target = self
                    row.representedObject = [sweep, ModelerBlendEase.allCases.firstIndex(of: ease) ?? 0]
                    sub.addItem(row)
                }
                // A curve of the person's own, drawn with the curve editor keys use.
                let draw = NSMenuItem(title: "Draw a Curve\u{2026}", action: #selector(drawBlendCurve(_:)), keyEquivalent: "")
                draw.state = blend.curve != nil ? .on : .off
                draw.target = self
                draw.representedObject = [Double(sweep), Double(viewPoint(event).x), Double(viewPoint(event).y)]
                sub.addItem(draw)
                sub.addItem(.separator())
                for (title, by) in [("Turn Seam Left", -1.0 / 16), ("Turn Seam Right", 1.0 / 16)] {
                    let row = NSMenuItem(title: title, action: #selector(turnBlendSeam(_:)), keyEquivalent: "")
                    row.target = self
                    row.representedObject = [Double(sweep), by]
                    sub.addItem(row)
                }
                let blendItem = NSMenuItem(title: "Blend", action: nil, keyEquivalent: "")
                blendItem.submenu = sub
                menu.addItem(blendItem)
            }
        } else if let face = session.picker.surface(along: r)?.face, case .plane? = session.body.faces[face]?.surface {
            // What people do most to a face, first.
            for (action, tool) in [(ModelerPickAction.pushPull, ModelerTool.pushPull), (.offset, .offset)] {
                let row = NSMenuItem(title: action.title, action: #selector(faceActionFromMenu(_:)),
                                     keyEquivalent: tool.letter.map { String($0) } ?? "")
                row.keyEquivalentModifierMask = []
                row.target = self
                row.representedObject = [action.rawValue, String(face)]
                menu.addItem(row)
            }
            menu.addItem(.separator())
            let item = NSMenuItem(title: ModelerTool.followPath.title, action: #selector(followPathFromMenu(_:)),
                                  keyEquivalent: ModelerTool.followPath.letter.map { String($0) } ?? "")
            item.keyEquivalentModifierMask = []
            item.target = self
            item.representedObject = NSValue(point: viewPoint(event))
            menu.addItem(item)
            // Which side of an open surface is its front is the person's
            // call; a closed solid's faces already face out.
            let reverse = NSMenuItem(title: "Reverse Faces", action: #selector(reverseFacesFromMenu(_:)), keyEquivalent: "")
            reverse.target = self
            reverse.representedObject = face
            reverse.isEnabled = session.body.canReverseFaces(of: face)
            menu.autoenablesItems = false
            item.isEnabled = true
            menu.addItem(reverse)
            // The solid hollowed, this face (or the picked ones) left open.
            let shell = NSMenuItem(title: "Shell", action: #selector(shellFromMenu(_:)), keyEquivalent: "H")
            shell.keyEquivalentModifierMask = .shift
            shell.target = self
            shell.representedObject = face
            menu.addItem(shell)
            // The solid it is part of, made a smooth object.
            let smooth = NSMenuItem(title: ModelerCageCommand.makeSmooth.title, action: #selector(makeSmoothFromMenu(_:)),
                                    keyEquivalent: "")
            smooth.target = self
            smooth.representedObject = face
            menu.addItem(smooth)
        }
        if onEdge == nil, session.picker.surface(along: r) != nil, let lamps = lampItem(r) {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            menu.addItem(lamps)
        }
        // On a face showing a pattern: Position Pattern, SketchUp's
        // Position Texture (`ModelerController+PatternPlace`).
        if session.picker.surface(along: r)?.face != nil, controller.canPositionPattern {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            let place = NSMenuItem(title: "Position Pattern", action: #selector(positionPatternFromMenu(_:)), keyEquivalent: "")
            place.target = self
            place.state = controller.positioningPattern ? .on : .off
            menu.addItem(place)
        }
        // Delete, last of the geometry's rows: the line under the pointer,
        // else the face, with the rest of the pick when it is part of it.
        let target = (onEdge ?? session.picker.softEdge(along: r)?.edge).map(ModelerPick.edge)
            ?? session.picker.surface(along: r)?.face.map(ModelerPick.face)
        if let target, session.body.canDelete([target]) {
            if !menu.items.isEmpty, menu.items.last?.isSeparatorItem != true { menu.addItem(.separator()) }
            controller.pickUnderMenu(target)
            menu.addItem(deleteItem())
        }
        // On a blueprint, locked or not: its own rows (a locked one only
        // offers to unlock).
        if let b = controller.blueprint(under: r, pane: pane, takingLocked: true) {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            for item in blueprintItems(b) { menu.addItem(item) }
        }
        if menu.items.last?.isSeparatorItem == true { menu.removeItem(at: menu.items.count - 1) }
        guard !menu.items.isEmpty else { return nil }
        controller.activate(pane)
        return menu
    }

    /// Add Lamp's kinds, for the point of the model under the pointer.
    private func lampItem(_ r: ModelerRay) -> NSMenuItem? {
        guard let spot = controller.surfaceUnder(r) else { return nil }
        lampSpot = spot
        let item = NSMenuItem(title: "Add Lamp", action: nil, keyEquivalent: "")
        let kinds = NSMenu(title: "Add Lamp")
        for kind in LampKind.allCases {
            let row = NSMenuItem(title: kind.title, action: #selector(addLampFromMenu(_:)), keyEquivalent: "")
            row.target = self
            row.representedObject = kind.rawValue
            kinds.addItem(row)
        }
        item.submenu = kinds
        return item
    }

    @objc private func addLampFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let kind = LampKind(rawValue: raw), let spot = lampSpot else { return }
        controller.addLamp(kind, at: spot)
    }

    /// The right-click's Delete, on the pick.
    private func deleteItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Delete", action: #selector(deleteFromMenu(_:)), keyEquivalent: "\u{8}")
        item.keyEquivalentModifierMask = []
        item.target = self
        return item
    }

    @objc private func deleteFromMenu(_ sender: NSMenuItem) { controller.deletePicked() }

    /// A row for one of the pick's actions, as its button in Properties.
    private func actionItem(_ action: ModelerPickAction) -> NSMenuItem {
        let item = NSMenuItem(title: action.title, action: #selector(pickActionFromMenu(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = action.rawValue
        return item
    }

    @objc private func pickActionFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let action = ModelerPickAction(rawValue: raw) else { return }
        controller.run(action)
    }

    /// Push Pull or Offset on the face under the menu.
    @objc private func faceActionFromMenu(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [String], pair.count == 2, let action = ModelerPickAction(rawValue: pair[0]),
              let face = Int(pair[1]) else { return }
        controller.change { $0.pickExactly([.face(face)]) }
        controller.run(action)
    }

    /// Round on the edge under the menu, or the picked edges when it is one.
    @objc private func roundFromMenu(_ sender: NSMenuItem) {
        guard let edge = sender.representedObject as? Int else { return }
        if !controller.pickedSoftenable.contains(edge) { controller.change { $0.pickExactly([.edge(edge)]) } }
        controller.run(.round)
    }

    /// The right-click rows on a smooth object: its cage's commands, live
    /// when the pick suits them, with their keys, and its smoothness.
    private func cageItems() -> [NSMenuItem] {
        let session = controller.session
        func row(_ command: ModelerCageCommand, _ key: String = "", _ mask: NSEvent.ModifierFlags = []) -> NSMenuItem {
            let item = NSMenuItem(title: command.title, action: #selector(cageCommandFromMenu(_:)), keyEquivalent: key)
            item.keyEquivalentModifierMask = mask
            item.target = self
            item.representedObject = command.rawValue
            item.isEnabled = session.cageCommand(command) != nil
            item.toolTip = item.isEnabled ? nil : command.need
            return item
        }
        let levels = NSMenu(title: "Smoothness")
        let cage = session.cageInFocus.flatMap { session.body.cages?[$0] }
        for (title, render) in [("View", false), ("Render", true)] {
            for level in 0...ModelerCage.maxLevel {
                let item = NSMenuItem(title: "\(title) \(level)", action: #selector(cageLevelFromMenu(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = [render ? 1 : 0, level]
                item.state = (render ? cage?.renderLevel : cage?.viewLevel) == level ? .on : .off
                levels.addItem(item)
            }
            if !render { levels.addItem(.separator()) }
        }
        let smoothness = NSMenuItem(title: "Smoothness", action: nil, keyEquivalent: "")
        smoothness.submenu = levels
        return [row(.extrude, "e", .option), row(.inset, "i"), row(.loopCut, "r", .control), row(.slide, "g", .option), .separator(),
                row(.crease, "E", .shift), row(.merge, "m", .option), row(.dissolve, "x", .control), row(.bridge),
                .separator(), smoothness]
    }

    /// The right-click rows while sculpting, or on a sculpt with the
    /// modelling tools: a ball is picked, so Delete takes it.
    private func sculptItems(_ r: ModelerRay) -> [NSMenuItem]? {
        let sculpting = controller.sculpting
        let symmetry = sculpting.isActive ? [modelRow(.modelerSymmetry)].compactMap { $0 }
            + SculptSideWord.allCases.compactMap { modelRow(.modelerCopySide, ["from": .string($0.rawValue)]) } : []
        if sculpting.isDrawingBalls {
            sculpting.pickBall(r, camera: controller.camera(of: pane), height: Double(bounds.height))
            let delete = NSMenuItem(title: "Delete Ball", action: #selector(deleteBallFromMenu(_:)), keyEquivalent: "\u{8}")
            delete.keyEquivalentModifierMask = []
            delete.target = self
            delete.isEnabled = sculpting.canDeleteBall
            return [modelRow(.modelerMakeSkin), .separator()].compactMap { $0 } + symmetry + [.separator(), delete]
        }
        let balls = modelRow(.modelerBrush, ["brush": .string(SculptTool.balls.rawValue)])
        let brushes = SculptTool.bar.compactMap { modelRow(.modelerBrush, ["brush": .string($0.rawValue)]) }
        // A mask's rows are there once there is one.
        let masks = sculpting.isMasked
            ? SculptMaskChange.allCases.compactMap { modelRow(.modelerMask, ["change": .string($0.rawValue)]) } + [modelRow(.modelerExtract)].compactMap { $0 } + [.separator()]
            : []
        // The region under the pointer is picked, and its rows are about it.
        sculpting.pickRegion(r)
        let regions = sculpting.regionList.isEmpty ? []
            : [SculptRegionWord.only, .hide, .showAll, .mask].compactMap { modelRow(.modelerRegion, ["change": .string($0.rawValue)]) } + [.separator()]
        return masks + regions + brushes + [.separator()] + (symmetry.isEmpty ? [] : symmetry + [.separator()]) + [balls, modelRow(.modelerRemesh)].compactMap { $0 }
    }

    @objc private func deleteBallFromMenu(_ sender: NSMenuItem) { controller.sculpting.deleteBall() }

    /// The right-click rows on picked curves and surfaces, live when the
    /// pick suits them, with their keys.
    private func skinItems() -> [NSMenuItem] {
        let row = skinRow
        // The rarer ones are there only when they fit the pick.
        func fitting(_ ids: [AppCommandID]) -> [NSMenuItem] {
            ids.compactMap { modelRow($0) }.filter(\.isEnabled)
        }
        if controller.session.skinPick?.panels.isEmpty == false {
            return fitting([.modelerKeepOnlyPanel]) + [row(.putBack, "", [])] + fitting([.modelerRemoveCut, .modelerThicken])
        }
        let ways = NSMenu(title: "Meet")
        ways.autoenablesItems = false
        let facts = controller.skinFacts
        for command in [ModelerSkinCommand.meetTouching, .meetTangent, .meetCurvature] {
            let item = row(command, "", [])
            item.isEnabled = facts?.angle != nil
            item.state = facts?.angle != nil && facts?.meeting == command.meeting ? .on : .off
            ways.addItem(item)
        }
        let meet = NSMenuItem(title: "Meet", action: nil, keyEquivalent: "")
        meet.submenu = ways
        meet.isEnabled = facts?.angle != nil
        let turns = controller.session.suits(.turnLeft)
            ? ["left", "right"].compactMap { modelRow(.modelerBlend, ["turn": .string($0)]) } : []
        return [row(.surface, "S", .shift)] + fitting([.modelerSolidFromSections, .modelerKeepSectionHeight]) + turns
            + [row(.trim, "T", .shift)] + fitting([.modelerRemoveTrim]) + [row(.join, "j", []), row(.separate, "", []), .separator(),
               row(.cutPanel, "P", .shift), row(.putBack, "", [])] + fitting([.modelerRemoveCut, .modelerThicken])
            + [.separator(), meet, row(.soften, "", []), row(.makeSmooth, "", [])]
    }

    private func skinRow(_ command: ModelerSkinCommand, _ key: String = "", _ mask: NSEvent.ModifierFlags = []) -> NSMenuItem {
        let item = NSMenuItem(title: command.title, action: #selector(skinCommandFromMenu(_:)), keyEquivalent: key)
        item.keyEquivalentModifierMask = mask
        item.target = self
        item.representedObject = command.rawValue
        item.isEnabled = controller.session.suits(command)
        item.toolTip = item.isEnabled ? nil : command.need
        return item
    }

    /// The Model menu's row for `id`, here on what is under the pointer:
    /// the same words, tick and tooltip.
    private func modelRow(_ id: AppCommandID, _ options: [String: AgentJSON] = [:]) -> NSMenuItem? {
        guard let editor = controller.editor, let row = ModelerMenu.row(id, options) else { return nil }
        let item = NSMenuItem(title: row.title, action: #selector(modelRowFromMenu(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = ModelerMenu.rows.firstIndex(of: row)
        item.isEnabled = editor.canRunModelRow(row)
        item.state = editor.isModelRowOn(row) ? .on : .off
        item.toolTip = row.help(isLive: item.isEnabled)
        return item
    }

    @objc private func modelRowFromMenu(_ sender: NSMenuItem) {
        guard let index = sender.representedObject as? Int, ModelerMenu.rows.indices.contains(index) else { return }
        controller.editor?.runModelRow(ModelerMenu.rows[index])
    }

    /// The right-click's Thicken on the sweep under the pointer.
    @objc private func thickenSweepFromMenu(_ sender: NSMenuItem) {
        guard let sweep = sender.representedObject as? Int else { return }
        controller.ask(.thicken, target: sweep)
    }

    @objc private func shellFromMenu(_ sender: NSMenuItem) {
        guard let face = sender.representedObject as? Int else { return }
        controller.startShell(face: face)
    }

    @objc private func skinCommandFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let command = ModelerSkinCommand(rawValue: raw) else { return }
        controller.runSkin(command)
    }

    @objc private func cageCommandFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let command = ModelerCageCommand(rawValue: raw) else { return }
        controller.runCage(command)
    }

    @objc private func cageLevelFromMenu(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [Int], pair.count == 2 else { return }
        if pair[0] == 1 {
            controller.setSmoothness(view: nil, render: pair[1])
        } else {
            controller.setSmoothness(view: pair[1], render: nil)
        }
    }

    @objc private func makeSmoothFromMenu(_ sender: NSMenuItem) {
        guard let face = sender.representedObject as? Int else { return }
        controller.change { $0.pickFace(face) }
        controller.runCage(.makeSmooth)
    }

    /// The right-click rows of blueprint `b`.
    private func blueprintItems(_ b: ModelerBlueprint) -> [NSMenuItem] {
        func row(_ title: String, _ action: Selector, _ value: Any? = nil, on: Bool = false) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = value ?? b.id
            item.state = on ? .on : .off
            return item
        }
        if b.locked { return [row("Unlock Blueprint", #selector(unlockBlueprint(_:)))] }
        let opacity = NSMenuItem(title: "Opacity", action: nil, keyEquivalent: "")
        let levels = NSMenu(title: "Opacity")
        for percent in [25, 50, 75, 100] {
            levels.addItem(row("\(percent)%", #selector(setBlueprintOpacity(_:)), [b.id, percent] as [Any],
                               on: Int((b.opacity * 100).rounded()) == percent))
        }
        opacity.submenu = levels
        return [row("Set Size\u{2026}", #selector(sizeBlueprint(_:))),
                row("Rotate 90\u{00B0} Right", #selector(turnBlueprintRight(_:))),
                row("Rotate 90\u{00B0} Left", #selector(turnBlueprintLeft(_:))),
                row("Flip Horizontal", #selector(flipBlueprint(_:)), on: b.flipped),
                opacity,
                row("Show in Perspective", #selector(toggleBlueprintPerspective(_:)), on: b.inPerspective),
                row("Lock Blueprint", #selector(lockBlueprint(_:))),
                .separator(),
                row("Delete Blueprint", #selector(deleteBlueprint(_:)))]
    }

    @objc private func bevelFromMenu(_ sender: NSMenuItem) {
        guard let edge = sender.representedObject as? Int else { return }
        controller.startBevel(edge: edge)
    }

    @objc private func makeSharpFromMenu(_ sender: NSMenuItem) {
        guard let edge = sender.representedObject as? Int else { return }
        controller.makeSharp(edge: edge)
    }

    @objc private func divideFromMenu(_ sender: NSMenuItem) {
        guard let edge = sender.representedObject as? Int else { return }
        controller.startDivide(edge: edge)
    }

    @objc private func sizeBlueprint(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        controller.startSizing(id)
    }

    @objc private func turnBlueprintRight(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        controller.turnBlueprint(id, clockwise: true)
    }

    @objc private func turnBlueprintLeft(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        controller.turnBlueprint(id, clockwise: false)
    }

    @objc private func flipBlueprint(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        controller.flipBlueprint(id)
    }

    @objc private func setBlueprintOpacity(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [Any], let id = pair.first as? UUID,
              let percent = pair.last as? Int else { return }
        controller.setBlueprintOpacity(id, Double(percent) / 100)
    }

    @objc private func toggleBlueprintPerspective(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID, let b = controller.blueprint(id) else { return }
        controller.setBlueprintInPerspective(id, !b.inPerspective)
    }

    @objc private func lockBlueprint(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        controller.setBlueprintLocked(id, true)
    }

    @objc private func unlockBlueprint(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        controller.setBlueprintLocked(id, false)
    }

    @objc private func deleteBlueprint(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        controller.deleteBlueprint(id)
    }

    // MARK: A picture let go on the viewport

    /// The picture files on a drag, if all it carries are pictures.
    private func blueprintFiles(_ info: NSDraggingInfo) -> [URL] {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                       options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.allSatisfy(EditorState.isBlueprintPicture) ? urls : []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        blueprintFiles(sender).isEmpty ? [] : .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        blueprintFiles(sender).isEmpty ? [] : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = blueprintFiles(sender)
        guard !urls.isEmpty else { return false }
        controller.activate(pane)
        // One photo let go on the model dresses it; on empty space, or
        // several at once, they are blueprints to trace.
        let p = convert(sender.draggingLocation, from: nil)
        if urls.count == 1, controller.dropPhoto(urls[0], along: ray(CGPoint(x: p.x, y: bounds.height - p.y))) {
            return true
        }
        var took = false
        for url in urls where controller.dropBlueprint(url, pane: pane, size: bounds.size) { took = true }
        return took
    }

    @objc private func setBlendEase(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [Int], pair.count == 2,
              ModelerBlendEase.allCases.indices.contains(pair[1]) else { return }
        controller.setBlend(of: pair[0], ease: ModelerBlendEase.allCases[pair[1]])
    }

    /// Draw a Curve on a blend: the curve editor keys use, in a popover where
    /// the right click was, starting from the blend's own curve.
    @objc private func drawBlendCurve(_ sender: NSMenuItem) {
        guard let v = sender.representedObject as? [Double], v.count == 3,
              let blend = controller.session.body.sweeps?[Int(v[0])]?.blend else { return }
        let sweep = Int(v[0])
        let start: EasingCurve = blend.curve ?? {
            switch blend.ease {
            case .even: .linear
            case .easeIn: .easeIn
            case .easeOut: .easeOut
            case .easeInOut: .easeInOut
            }
        }()
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: CurveEditor(curve: start) { [weak self, weak popover] drawn in
            self?.controller.setBlend(of: sweep, curve: drawn)
            popover?.performClose(nil)
        })
        popover.show(relativeTo: NSRect(x: v[1] - 2, y: bounds.height - v[2] - 2, width: 4, height: 4), of: self, preferredEdge: .maxX)
    }

    @objc private func turnBlendSeam(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [Double], pair.count == 2 else { return }
        controller.turnBlendSeam(of: Int(pair[0]), by: pair[1])
    }

    @objc private func switchSweepHold(_ sender: NSMenuItem) {
        guard let sweep = sender.representedObject as? Int else { return }
        controller.switchHold(of: sweep)
    }

    @objc private func positionPatternFromMenu(_ sender: NSMenuItem) {
        controller.setPositioningPattern(!controller.positioningPattern)
    }

    @objc private func reverseFacesFromMenu(_ sender: NSMenuItem) {
        guard let face = sender.representedObject as? Int else { return }
        controller.reverseFaces(face)
    }

    @objc private func followPathFromMenu(_ sender: NSMenuItem) {
        guard let p = (sender.representedObject as? NSValue)?.pointValue else { return }
        controller.followFrom(ray(p))
    }

    /// Who is driving the middle button: a mouse.
    private var middleIsDown = false

    override func otherMouseDown(with event: NSEvent) {
        controller.activate(pane)
        let p = viewPoint(event)
        // A double click with the middle button centres, as SketchUp's does.
        if event.clickCount == 2 {
            centre(at: p)
            return
        }
        middleIsDown = true
        let pan = event.modifierFlags.contains(.shift)
        orbiting = (p, pan, pan ? nil : pivot(at: p))
    }

    override func otherMouseDragged(with event: NSEvent) {
        orbit(to: viewPoint(event))
    }

    override func otherMouseUp(with event: NSEvent) {
        orbiting = nil
        middleIsDown = false
    }

    /// Centres the view on the point of the model, or the ground, at `p`.
    private func centre(at p: CGPoint) {
        controller.activate(pane)
        guard let point = controller.session.centrePoint(along: ray(p), sculpt: drawnSculpt) else { return }
        controller.centre(on: point)
        controller.moved(.pan, with: middleIsDown ? .mouse : nil)
    }

    /// What an orbit begun at `p` turns about, asked of the sculpts as they
    /// are drawn: a fine one's every triangle is never read for it.
    private func pivot(at p: CGPoint) -> Vec3? {
        controller.session.orbitPivot(along: ray(p), sculpt: drawnSculpt)
    }

    private var drawnSculpt: ((ModelerRay) -> SculptHit?)? {
        controller.stage.map { stage in { stage.sculpt(along: $0)?.hit } }
    }

    private func orbit(to p: CGPoint) {
        guard let (last, pan, pivot) = orbiting else { return }
        controller.cameraMovedByHand()
        let dx = Double(p.x - last.x), dy = Double(p.y - last.y)
        let size = bounds.size
        controller.moveCamera {
            if pan { $0.pan(by: dx, dy, in: size) } else { $0.orbit(by: dx, dy, about: pivot) }
        }
        controller.moved(pan ? .pan : .orbit, with: middleIsDown ? .mouse : nil)
        orbiting = (p, pan, pivot)
    }

    override func scrollWheel(with event: NSEvent) {
        controller.optionTap.spoil()
        let p = viewPoint(event)
        if event.hasPreciseScrollingDeltas {
            let fresh = event.phase == .began || event.phase == .mayBegin
                || (event.phase.isEmpty && event.momentumPhase.isEmpty && event.timestamp - (scrollPivot?.at ?? 0) > 0.3)
            twoFingers(dx: Double(event.scrollingDeltaX), dy: Double(event.scrollingDeltaY), at: p,
                       flags: event.modifierFlags, began: fresh, time: event.timestamp)
        } else {
            wheel(notches: Double(event.scrollingDeltaY), at: p)
        }
    }

    /// Two fingers on a trackpad moved `dx`, `dy` at `p`: orbit, pan with
    /// Shift, zoom with Option. `began` is a new gesture: an orbit finds what
    /// it turns about there and keeps it through the gesture and its glide,
    /// so the pivot never jumps as the model turns under a still pointer.
    func twoFingers(dx rawX: Double, dy rawY: Double, at p: CGPoint, flags: NSEvent.ModifierFlags, began: Bool,
                    time: TimeInterval) {
        controller.activate(pane)
        controller.cameraMovedByHand()
        let size = bounds.size
        let dx = -rawX, dy = -rawY
        if flags.contains(.option) {
            // Fingers up moves in, as the Zoom tool's drag up does.
            controller.moveCamera { $0.zoomDrag(by: rawY, toward: p, in: size) }
            controller.moved(.zoom, with: .trackpad)
        } else if flags.contains(.shift) {
            controller.moveCamera { $0.pan(by: -dx, -dy, in: size) }
            controller.moved(.pan, with: .trackpad)
        } else {
            if began || scrollPivot == nil {
                scrollPivot = (pivot(at: p), time)
            } else if let kept = scrollPivot {
                scrollPivot = (kept.pivot, time)
            }
            let pivot = scrollPivot?.pivot
            controller.moveCamera { $0.orbit(by: dx, dy, about: pivot) }
            controller.moved(.orbit, with: .trackpad)
        }
    }

    /// A mouse wheel turned `notches` at `p`: zoom toward it.
    func wheel(notches: Double, at p: CGPoint) {
        controller.activate(pane)
        controller.cameraMovedByHand()
        let size = bounds.size
        controller.moveCamera { $0.zoom(by: pow(0.88, notches), toward: p, in: size) }
        controller.moved(.zoom, with: .mouse)
    }

    override func magnify(with event: NSEvent) {
        controller.optionTap.spoil()
        pinch(by: Double(event.magnification), at: viewPoint(event))
    }

    /// A pinch of `magnification` at `p` (a trackpad's own, or a walk's).
    func pinch(by magnification: Double, at p: CGPoint) {
        controller.activate(pane)
        controller.cameraMovedByHand()
        let size = bounds.size
        controller.moveCamera { $0.zoom(by: 1 / max(1 + magnification, 0.2), toward: p, in: size) }
        controller.moved(.zoom, with: .trackpad)
    }
}
