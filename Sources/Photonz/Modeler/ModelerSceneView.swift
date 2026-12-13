import AppKit
import PhotonzCore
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
    private var drawnBody: ModelerBody?
    private var drawnHover: Int?
    private var drawnColour: String?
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
        for node in [gridNode, bodyNode, edgeNode, draftNode, pointNode] { world.addChildNode(node) }
        let camera = SCNCamera()
        camera.zNear = 0.01
        camera.zFar = 5_000
        camera.projectionDirection = .vertical
        cameraNode.camera = camera
        scene.rootNode.addChildNode(cameraNode)
        pointOfView = cameraNode
        addLights(to: scene.rootNode)
        gridNode.addChildNode(Self.groundGrid())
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
        drawnBody = nil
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
        if shown != drawnBody || lit != drawnHover || controller.colorHex != drawnColour {
            drawnBody = shown
            drawnHover = lit
            drawnColour = controller.colorHex
            bodyNode.childNodes.forEach { $0.removeFromParentNode() }
            edgeNode.childNodes.forEach { $0.removeFromParentNode() }
            if let node = Self.bodyGeometry(shown, colourHex: controller.colorHex, lit: lit) {
                bodyNode.addChildNode(node)
            }
            if let node = Self.lines(shown.edgeLines(detail: .standard),
                                     colour: isDark ? NSColor(white: 0.05, alpha: 1) : NSColor(white: 0.12, alpha: 1)) {
                edgeNode.addChildNode(node)
            }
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

    static func flat(_ colour: NSColor, onTop: Bool = false) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = colour
        m.isDoubleSided = true
        if onTop {
            m.readsFromDepthBuffer = false
            m.writesToDepthBuffer = false
        }
        return m
    }

    static func colour(_ hex: String) -> NSColor {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return NSColor(white: 0.85, alpha: 1) }
        return NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                       blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    /// The faces, one element each, the face `lit` tinted with the accent.
    static func bodyGeometry(_ body: ModelerBody, colourHex: String, lit: Int?) -> SCNNode? {
        let mesh = body.mesh(detail: .standard)
        guard !mesh.positions.isEmpty else { return nil }
        let vertices = mesh.positions.map { SCNVector3($0.x, $0.y, $0.z) }
        let normals = mesh.normals.map { SCNVector3($0.x, $0.y, $0.z) }
        let base = SCNMaterial()
        base.lightingModel = .lambert
        base.diffuse.contents = colour(colourHex)
        base.isDoubleSided = true
        let picked = SCNMaterial()
        picked.lightingModel = .lambert
        picked.diffuse.contents = colour(colourHex).blended(withFraction: 0.45, of: .controlAccentColor)
        picked.isDoubleSided = true
        var elements: [SCNGeometryElement] = []
        var materials: [SCNMaterial] = []
        for surface in mesh.surfaces where !surface.indices.isEmpty {
            elements.append(SCNGeometryElement(indices: surface.indices, primitiveType: .triangles))
            materials.append(lit.map { surface.name == "Face\($0)" } == true ? picked : base)
        }
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normals)],
                                   elements: elements)
        geometry.materials = materials
        return SCNNode(geometry: geometry)
    }

    /// Runs of points as lines.
    static func lines(_ runs: [[Vec3]], colour: NSColor, onTop: Bool = false) -> SCNNode? {
        var vertices: [SCNVector3] = []
        var indices: [UInt32] = []
        for run in runs where run.count > 1 {
            let start = UInt32(vertices.count)
            vertices += run.map { SCNVector3($0.x, $0.y, $0.z) }
            for i in 0..<(run.count - 1) { indices += [start + UInt32(i), start + UInt32(i + 1)] }
        }
        guard !indices.isEmpty else { return nil }
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices)],
                                   elements: [SCNGeometryElement(indices: indices, primitiveType: .line)])
        geometry.firstMaterial = flat(colour, onTop: onTop)
        let node = SCNNode(geometry: geometry)
        if onTop { node.renderingOrder = 100 }
        return node
    }

    /// The ground: a faint metre grid, and the three axes in red (across),
    /// blue (up) and green (in depth).
    static func groundGrid() -> SCNNode {
        let node = SCNNode()
        var runs: [[Vec3]] = []
        let reach = 40.0
        for i in -40...40 where i != 0 {
            let k = Double(i)
            runs.append([Vec3(k, 0, -reach), Vec3(k, 0, reach)])
            runs.append([Vec3(-reach, 0, k), Vec3(reach, 0, k)])
        }
        if let grid = lines(runs, colour: NSColor(white: 0.5, alpha: 0.22)) { node.addChildNode(grid) }
        for axis in ModelerAxis.allCases {
            let d = axis.direction
            if let line = lines([[d * -reach, d * reach]], colour: axisColours[axis] ?? redline) { node.addChildNode(line) }
        }
        return node
    }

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
