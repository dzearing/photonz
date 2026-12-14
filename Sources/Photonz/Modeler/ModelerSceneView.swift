import AppKit
import PhotonzCore
import PhotonzRender
import SceneKit
import SwiftUI

// MARK: - The modelling view's 3D picture and its pointer
//
// A SceneKit view that draws what the session says (the body, its edges, the
// ground's grid and axes, the shape being drawn) through the session's own
// camera, so a ray the session casts from a point lands exactly on what is
// drawn there. It turns the pointer into session calls:
//
// * the tool in hand takes the left button: press, drag, release, or click,
//   move, click; a double click repeats a push-pull;
// * Select's left drag orbits, Shift pans; the middle button orbits, Shift pans;
// * two fingers on a trackpad orbit, Shift pans; a pinch or a mouse wheel zooms
//   toward the pointer.

struct ModelerSceneRepresentable: NSViewRepresentable {
    let controller: ModelerController
    let editor: EditorState

    func makeNSView(context: Context) -> ModelerSceneNSView {
        let view = ModelerSceneNSView(controller: controller, editor: editor)
        view.redraw()
        return view
    }

    func updateNSView(_ view: ModelerSceneNSView, context: Context) {}
}

final class ModelerSceneNSView: SCNView {
    let controller: ModelerController
    weak var editor: EditorState?

    private let world = SCNNode()
    private let bodyNode = SCNNode()
    private let edgeNode = SCNNode()
    private let draftNode = SCNNode()
    private let gridNode = SCNNode()
    private let pointNode = SCNNode()
    private let cameraNode = SCNNode()
    private let depthNode = SCNNode()
    private let hiddenNode = SCNNode()
    private var drawn: Drawn?
    /// The camera distance the hidden edges' dashes were cut for.
    private var dashedAt: Double?
    private var dashedDark: Bool?
    /// The body drawn now, cut into triangles and edges.
    private var shape: (body: ModelerBody, shape: ModelerViewport.Shape)?
    private var orbiting: (last: CGPoint, pan: Bool)?
    private var tracking: NSTrackingArea?

    /// The accent of a redline: what is being drawn, and its measurement.
    static let redline = NSColor(srgbRed: 1, green: 0x3B / 255, blue: 0x30 / 255, alpha: 1)

    init(controller: ModelerController, editor: EditorState) {
        self.controller = controller
        self.editor = editor
        super.init(frame: .zero, options: nil)
        let scene = SCNScene()
        self.scene = scene
        allowsCameraControl = false
        autoenablesDefaultLighting = false
        antialiasingMode = .multisampling4X
        rendersContinuously = false
        scene.rootNode.addChildNode(world)
        for node in [gridNode, bodyNode, depthNode, hiddenNode, edgeNode, draftNode, pointNode] {
            world.addChildNode(node)
        }
        let camera = SCNCamera()
        camera.zNear = 0.01
        camera.zFar = 5_000
        camera.projectionDirection = .vertical
        cameraNode.camera = camera
        scene.rootNode.addChildNode(cameraNode)
        pointOfView = cameraNode
        addLights(to: scene.rootNode)
        for node in Self.groundGrid() { gridNode.addChildNode(node) }
        controller.redraw = { [weak self] in self?.redraw() }
        setAccessibilityLabel("Model")
        setAccessibilityRole(.group)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Keys reach the view through the window's key router, ahead of any
        // key equivalent (`TimelineKeyRouter`).
        if let window, let editor { TimelineKeyRouter.register(editor, in: window) }
        updateBackground()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBackground()
        drawn = nil
        redraw()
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
        redraw()
    }

    private var isDark: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }

    private func updateBackground() {
        backgroundColor = isDark ? NSColor(white: 0.13, alpha: 1) : NSColor(white: 0.93, alpha: 1)
    }

    private func addLights(to root: SCNNode) {
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 420
        root.addChildNode(ambient)
        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .directional
        key.light?.intensity = 750
        key.eulerAngles = SCNVector3(-0.9, 0.55, 0)
        root.addChildNode(key)
        let fill = SCNNode()
        fill.light = SCNLight()
        fill.light?.type = .directional
        fill.light?.intensity = 220
        fill.eulerAngles = SCNVector3(-0.3, -2.4, 0)
        root.addChildNode(fill)
    }

    // MARK: Drawing

    /// Points in the view, top-left origin, as the session reads them.
    private func viewPoint(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: p.x, y: bounds.height - p.y)
    }

    private func ray(_ point: CGPoint) -> ModelerRay {
        controller.session.camera.ray(at: point, in: bounds.size)
    }

    func redraw() {
        let session = controller.session
        let camera = session.camera
        cameraNode.camera?.fieldOfView = camera.fieldOfView
        cameraNode.simdPosition = SIMD3(Float(camera.eye.x), Float(camera.eye.y), Float(camera.eye.z))
        cameraNode.simdLook(at: SIMD3(Float(camera.target.x), Float(camera.target.y), Float(camera.target.z)),
                            up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))

        let shown = session.preview ?? session.body
        let hover = session.tool == .pushPull && session.draft == nil ? session.hover?.face : nil
        let pulling: Int? = if case .pull(let face, _, _, _)? = session.draft { face } else { nil }
        let lit = pulling ?? hover
        let view = controller.view
        let dress = view.display.wearsMaterials ? controller.dress : ModelerViewport.Dress()
        let look = ModelerViewport.Look(display: view.display, showsEdges: view.showsEdges,
                                        colourHex: controller.colorHex, lit: lit, dress: dress, dark: isDark)
        let drawn = Drawn(body: shown, look: look, view: view)
        if drawn != self.drawn {
            self.drawn = drawn
            drawModel(drawn)
        }
        // Hidden edges are dashed at a size that reads at the distance the
        // camera stands: drawn again only when a zoom has moved it far.
        if view.display.showsHiddenEdges,
           dashedAt.map({ abs(log(camera.distance / $0)) > 0.3 }) ?? true {
            drawHiddenEdges(drawn, distance: camera.distance)
        }

        draftNode.childNodes.forEach { $0.removeFromParentNode() }
        if let draft = session.draft {
            let outline = draft.outline
            if outline.count > 1, let node = Self.lines([outline], colour: Self.redline, onTop: true) {
                draftNode.addChildNode(node)
            }
            // The grid of the plane being drawn on, faintly, round the shape.
            if session.grid > 0, let (face, plane) = Self.plane(of: draft) {
                let runs = ModelerSnap.gridLines(
                    on: plane, around: outline.first ?? plane.origin, spacing: session.grid, reach: 3,
                    inside: face.flatMap { session.body.outline(of: $0) })
                    .map { $0.map { $0 + plane.normal * 0.0005 } }
                if let grid = Self.lines(runs, colour: Self.redline.withAlphaComponent(0.18)) {
                    draftNode.addChildNode(grid)
                }
            }
        }

        // The edge the eraser would take, in the redline red.
        if session.tool == .eraser, let edge = session.hoverEdge,
           let node = Self.lines([session.body.points(ofEdge: edge)], colour: Self.redline, onTop: true) {
            draftNode.addChildNode(node)
        }

        pointNode.childNodes.forEach { $0.removeFromParentNode() }
        if let hint = session.inference { drawGuide(hint, session: session) }
    }

    /// The line a hint runs along, from the corner it runs from, in its
    /// axis's colour: dashed while it is only found, whole and running on
    /// past the pointer while it is held. An edge it is parallel or at
    /// right angles to is lit in the same colour.
    private func drawGuide(_ hint: ModelerInference, session: ModelerSession) {
        guard let guide = hint.guide, let from = hint.from else { return }
        let colour = Self.colour(of: guide)
        let run = hint.point - from
        guard run.length > 1e-9 else { return }
        let dir = run.normalized
        if hint.locked {
            let reach = max(session.camera.distance * 4, run.length * 2)
            if let node = Self.lines([[from - dir * reach, from + dir * reach]], colour: colour, onTop: true) {
                pointNode.addChildNode(node)
            }
        } else {
            // Dashes run on past the pointer, where the line being drawn
            // does not cover them.
            let dash = max(session.camera.distance * 0.012, 0.01)
            let total = run.length + max(run.length * 0.35, session.camera.distance * 0.12)
            let count = min(Int(total / dash), 600)
            var runs: [[Vec3]] = []
            for i in stride(from: 0, to: count, by: 2) {
                runs.append([from + dir * (Double(i) * dash), from + dir * min(Double(i + 1) * dash, total)])
            }
            if let node = Self.lines(runs, colour: colour, onTop: true) { pointNode.addChildNode(node) }
        }
        switch guide {
        case .parallel(let edge), .perpendicular(let edge):
            if let node = Self.lines([session.body.points(ofEdge: edge)], colour: colour, onTop: true) {
                pointNode.addChildNode(node)
            }
        case .axis, .held:
            break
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
        }
    }

    static func plane(of draft: ModelerDraft) -> (Int?, ModelerPlane)? {
        switch draft {
        case .rectangle(let face, let plane, _, _), .circle(let face, let plane, _, _), .line(let face, let plane, _, _): (face, plane)
        case .pull: nil
        }
    }

    /// Runs of points as lines (`ModelerViewport.lines`).
    static func lines(_ runs: [[Vec3]], colour: NSColor, onTop: Bool = false) -> SCNNode? {
        ModelerViewport.lines(runs, colour: colour, onTop: onTop)
    }

    // MARK: The model, as the display mode draws it

    /// Everything the model's drawing depends on: drawn again only when one
    /// of these changes, never on an orbit.
    struct Drawn: Equatable {
        var body: ModelerBody
        var look: ModelerViewport.Look
        var view: ModelerViewSettings
    }

    private func drawModel(_ drawn: Drawn) {
        for node in [bodyNode, depthNode, edgeNode] { node.childNodes.forEach { $0.removeFromParentNode() } }
        let display = drawn.view.display
        // The dashes are kept across a switch between modes; a new body or
        // a new ground colour cuts them again.
        if shape?.body != drawn.body || dashedDark != drawn.look.dark {
            hiddenNode.childNodes.forEach { $0.removeFromParentNode() }
            dashedAt = nil
        }
        hiddenNode.isHidden = !display.showsHiddenEdges
        gridNode.childNode(withName: Self.gridName, recursively: false)?.isHidden = !drawn.view.showsGrid
        gridNode.childNode(withName: Self.axesName, recursively: false)?.isHidden = !drawn.view.showsAxes
        scene?.lightingEnvironment.contents = display.wearsMaterials ? ModelRenderer.studio : nil
        scene?.lightingEnvironment.intensity = display.wearsMaterials ? 1.2 : 1
        // The body is cut into triangles and edges once, not again for a
        // mode switch or a face lit under the pointer.
        if shape?.body != drawn.body { shape = (drawn.body, ModelerViewport.Shape(drawn.body)) }
        guard let cut = shape?.shape else { return }
        let made = ModelerViewport.model(cut, look: drawn.look)
        if let faces = made.faces { bodyNode.addChildNode(faces) }
        if let depth = made.depth { depthNode.addChildNode(depth) }
        if let edges = made.edges { edgeNode.addChildNode(edges) }
    }

    private func drawHiddenEdges(_ drawn: Drawn, distance: Double) {
        hiddenNode.childNodes.forEach { $0.removeFromParentNode() }
        dashedAt = distance
        dashedDark = drawn.look.dark
        if let runs = shape?.shape.runs, let node = ModelerViewport.hiddenEdges(runs, look: drawn.look, distance: distance) {
            hiddenNode.addChildNode(node)
        }
    }

    /// The ground: a faint metre grid, and the three axes in red (across),
    /// blue (up) and green (in depth), each a node of its own so Show can
    /// hide one.
    static func groundGrid() -> [SCNNode] {
        var runs: [[Vec3]] = []
        let reach = 40.0
        for i in -40...40 where i != 0 {
            let k = Double(i)
            runs.append([Vec3(k, 0, -reach), Vec3(k, 0, reach)])
            runs.append([Vec3(-reach, 0, k), Vec3(reach, 0, k)])
        }
        let grid = lines(runs, colour: NSColor(white: 0.5, alpha: 0.22)) ?? SCNNode()
        grid.name = gridName
        let axes = SCNNode()
        axes.name = axesName
        for axis in ModelerAxis.allCases {
            let d = axis.direction
            if let line = lines([[d * -reach, d * reach]], colour: axisColours[axis] ?? redline) { axes.addChildNode(line) }
        }
        return [grid, axes]
    }

    static let gridName = "Ground grid"
    static let axesName = "Axes"

    // MARK: Pointer

    override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        controller.shift(event.modifierFlags.contains(.shift))
    }

    override func mouseMoved(with event: NSEvent) {
        controller.shift(event.modifierFlags.contains(.shift))
        let p = viewPoint(event)
        // The ray is read before the change: the session cannot be read
        // while it is being changed.
        let r = ray(p)
        controller.change {
            $0.copyFace = event.modifierFlags.contains(.option)
            $0.move(r, at: p)
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let p = viewPoint(event)
        if controller.session.tool == .select || event.modifierFlags.contains(.control) {
            orbiting = (p, event.modifierFlags.contains(.shift))
            return
        }
        let r = ray(p)
        if event.clickCount == 2 {
            controller.act { $0.doubleClick(r, at: p) }
            return
        }
        controller.act {
            $0.copyFace = event.modifierFlags.contains(.option)
            return $0.press(r, at: p)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let p = viewPoint(event)
        if orbiting != nil {
            orbit(to: p)
            return
        }
        let r = ray(p)
        controller.change {
            $0.copyFace = event.modifierFlags.contains(.option)
            $0.drag(r, at: p)
        }
    }

    override func mouseUp(with event: NSEvent) {
        let p = viewPoint(event)
        if orbiting != nil {
            orbiting = nil
            return
        }
        let r = ray(p)
        controller.act {
            $0.copyFace = event.modifierFlags.contains(.option)
            return $0.release(r, at: p)
        }
    }

    override func otherMouseDown(with event: NSEvent) {
        orbiting = (viewPoint(event), event.modifierFlags.contains(.shift))
    }

    override func otherMouseDragged(with event: NSEvent) {
        orbit(to: viewPoint(event))
    }

    override func otherMouseUp(with event: NSEvent) {
        orbiting = nil
    }

    private func orbit(to p: CGPoint) {
        guard let (last, pan) = orbiting else { return }
        let dx = Double(p.x - last.x), dy = Double(p.y - last.y)
        let size = bounds.size
        controller.change {
            if pan { $0.camera.pan(by: dx, dy, in: size) } else { $0.camera.orbit(by: dx, dy) }
        }
        orbiting = (p, pan)
    }

    override func scrollWheel(with event: NSEvent) {
        let p = viewPoint(event)
        let size = bounds.size
        if event.hasPreciseScrollingDeltas {
            // Two fingers: orbit, or pan with Shift.
            let dx = -Double(event.scrollingDeltaX), dy = -Double(event.scrollingDeltaY)
            controller.change {
                if event.modifierFlags.contains(.shift) {
                    $0.camera.pan(by: -dx, -dy, in: size)
                } else {
                    $0.camera.orbit(by: dx, dy)
                }
            }
        } else {
            let steps = Double(event.scrollingDeltaY)
            controller.change { $0.camera.zoom(by: pow(0.88, steps), toward: p, in: size) }
        }
    }

    override func magnify(with event: NSEvent) {
        let p = viewPoint(event)
        let size = bounds.size
        controller.change { $0.camera.zoom(by: 1 / max(1 + Double(event.magnification), 0.2), toward: p, in: size) }
    }
}
