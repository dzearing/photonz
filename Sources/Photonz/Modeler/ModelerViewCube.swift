import AppKit
import PhotonzCore
import SwiftUI

// MARK: - The view cube and the card that names the gestures
//
// Each viewport's one permanent navigation control: a small cube in its top
// right corner, under the header, turned as the camera is (`ModelerViewCube`).
// A click on a face looks straight at it, on an edge or a corner from between;
// a drag orbits; the small house beside it is Iso. Orbit, pan and zoom are
// gestures and keys (SketchUp's O, H and Z), so they are named in the cube's
// tip, in a card the first time the view opens, and in Help ▸ Modelling
// Controls, never as a row of buttons (`pages/modeler.html`, "Moving around").

/// The cube, drawn and clicked in AppKit so a press and a drag reach it as a
/// hand's do, over the viewport's own picture.
final class ModelerViewCubeNSView: NSView {
    weak var controller: ModelerController?
    var pane = 0
    /// The spot under the pointer, lit in the accent.
    private var hovered: ModelerViewCube.Spot?
    private var pressed: (at: CGPoint, last: CGPoint, dragging: Bool, pivot: Vec3?)?
    private var tracking: NSTrackingArea?

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Points per cube unit: the cube's corners clear the box it sits in
    /// whichever way it is turned.
    var scale: Double { (Double(min(bounds.width, bounds.height)) / 2 - 3) / 3.0.squareRoot() }

    private var camera: ModelerCamera? { controller?.camera(of: pane) }

    /// A point of this view in the cube's own terms: from its middle, y down.
    private func cubePoint(_ p: CGPoint) -> CGPoint {
        CGPoint(x: p.x - bounds.midX, y: p.y - bounds.midY)
    }

    /// The side, edge or corner a click at `p` looks from: the cube's own, or
    /// an arrow's beside it.
    private func spot(at p: CGPoint, _ camera: ModelerCamera) -> ModelerViewCube.Spot? {
        let p = cubePoint(p)
        return ModelerViewCube.spot(at: p, camera: camera, scale: scale)
            ?? ModelerViewCube.turn(at: p, camera: camera, scale: scale, half: Double(min(bounds.width, bounds.height)) / 2)?.spot
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Only the cube itself takes a click; the corners of its box let the
        // viewport have it.
        guard let camera, let local = superview.map({ convert(point, from: $0) }),
              spot(at: local, camera) != nil else { return nil }
        return self
    }

    override func mouseMoved(with event: NSEvent) {
        hover(convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        if hovered != nil {
            hovered = nil
            repaint()
        }
    }

    private func hover(_ p: CGPoint) {
        let spot = camera.flatMap { self.spot(at: p, $0) }
        if spot != hovered {
            hovered = spot
            repaint()
        }
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        controller?.activate(pane)
        pressed = (p, p, false, controller?.session.orbitPivot(along: nil))
    }

    override func mouseDragged(with event: NSEvent) {
        guard let controller, var press = pressed else { return }
        let p = convert(event.locationInWindow, from: nil)
        if !press.dragging, hypot(p.x - press.at.x, p.y - press.at.y) > 3 { press.dragging = true }
        if press.dragging {
            // Dragging the cube turns the view as dragging the viewport does.
            let dx = Double(p.x - press.last.x), dy = Double(p.y - press.last.y)
            let pivot = press.pivot
            controller.cameraMovedByHand()
            controller.moveCamera { $0.orbit(by: dx, dy, about: pivot) }
            controller.moved(.orbit)
        }
        press.last = p
        pressed = press
    }

    override func mouseUp(with event: NSEvent) {
        defer { pressed = nil }
        guard let controller, let press = pressed, !press.dragging, let camera else { return }
        if let spot = self.spot(at: press.at, camera) {
            controller.showCube(spot, pane: pane)
        }
    }

    // MARK: Drawing

    private var isDark: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }

    /// What the last picture was painted from.
    private struct Painted: Equatable {
        var yaw: Double, pitch: Double
        var hovered: ModelerViewCube.Spot?
        var dark: Bool
        var size: CGSize
        var scale: Double
        var accent: CGColor
    }

    private var kept: (of: Painted, image: CGImage)?
    private var lines: [String: CTLine] = [:]

    /// The cube as the camera sees it now, for the scene to draw where this
    /// view lies: the view itself draws nothing, or the cube would turn frames
    /// before the model (`ModelerStageOver.swift`).
    func painted(scale pixels: Double) -> CGImage? {
        guard let camera else { return nil }
        let wanted = Painted(yaw: camera.yaw, pitch: camera.pitch, hovered: hovered, dark: isDark, size: bounds.size, scale: pixels,
                             accent: NSColor.controlAccentColor.cgColor)
        if let kept, kept.of == wanted { return kept.image }
        let width = Int((bounds.width * pixels).rounded()), height = Int((bounds.height * pixels).rounded())
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        // y down, as the view has it.
        context.translateBy(x: 0, y: Double(height))
        context.scaleBy(x: pixels, y: -pixels)
        effectiveAppearance.performAsCurrentDrawingAppearance { paint(in: context, camera) }
        guard let image = context.makeImage() else { return nil }
        kept = (wanted, image)
        return image
    }

    private func repaint() { controller?.stage?.drawOver() }

    override func layout() {
        super.layout()
        repaint()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsLayout = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        repaint()
    }

    private func paint(in context: CGContext, _ camera: ModelerCamera) {
        let scale = self.scale
        let dark = isDark
        context.saveGState()
        context.translateBy(x: bounds.midX, y: bounds.midY)
        let faces = ModelerViewCube.faces(camera: camera, scale: scale)
        let edge = NSColor(white: dark ? 0.62 : 0.42, alpha: 1).cgColor
        let accent = NSColor.controlAccentColor
        for face in faces {
            // Lit from above and the front a little, so the three faces in
            // view read as a solid.
            let light = 0.55 + 0.45 * max(0, face.spot.direction.dot(Vec3(0.3, 0.8, 0.5).normalized))
            let fill = dark ? NSColor(white: 0.20 + 0.16 * light, alpha: 0.94) : NSColor(white: 0.80 + 0.18 * light, alpha: 0.96)
            context.saveGState()
            context.concatenate(face.transform)
            let square = CGRect(x: -1, y: -1, width: 2, height: 2)
            context.setFillColor(fill.cgColor)
            context.fill(square)
            if let hovered {
                context.setFillColor(accent.withAlphaComponent(0.55).cgColor)
                for tile in ModelerViewCube.tiles(of: hovered, on: face.spot) { context.fill(tile) }
            }
            context.restoreGState()
            // Its outline, one point wide whatever the turn.
            let corners = [CGPoint(x: -1, y: -1), CGPoint(x: 1, y: -1), CGPoint(x: 1, y: 1), CGPoint(x: -1, y: 1)]
                .map { $0.applying(face.transform) }
            context.setStrokeColor(edge)
            context.setLineWidth(1)
            context.setLineJoin(.round)
            context.addLines(between: corners)
            context.closePath()
            context.strokePath()
            label(face, in: context, dark: dark, scale: scale)
        }
        for turn in ModelerViewCube.turns(camera: camera, scale: scale, half: Double(min(bounds.width, bounds.height)) / 2) {
            let (x, y, dx, dy) = (turn.at.x, turn.at.y, turn.way.dx, turn.way.dy)
            context.setFillColor(turn.spot == hovered ? accent.cgColor : NSColor(white: dark ? 0.78 : 0.34, alpha: 1).cgColor)
            context.addLines(between: [CGPoint(x: x + dx * 3, y: y + dy * 3), CGPoint(x: x - dx * 2.5 - dy * 5, y: y - dy * 2.5 + dx * 5),
                                       CGPoint(x: x - dx * 2.5 + dy * 5, y: y - dy * 2.5 - dx * 5)])
            context.closePath()
            context.fillPath()
        }
        context.restoreGState()
    }

    /// The face's name, drawn on the face as it lies, when it is seen well
    /// enough to read.
    private func label(_ face: ModelerViewCube.Face, in context: CGContext, dark: Bool, scale: Double) {
        guard face.facing > 0.32 else { return }
        let size = min(10, max(7, scale * 0.5))
        let lit = hovered.map { !ModelerViewCube.tiles(of: $0, on: face.spot).isEmpty && $0 == face.spot } ?? false
        let colour: NSColor = lit ? .white : (dark ? NSColor(white: 0.94, alpha: 1) : NSColor(white: 0.16, alpha: 1))
        // Kept: the cube is painted at every move of the camera.
        let key = "\(face.label) \(size) \(lit) \(dark)"
        let line = lines[key] ?? {
            let text = NSAttributedString(string: face.label.uppercased(), attributes: [
                .font: NSFont.systemFont(ofSize: size, weight: .semibold),
                .foregroundColor: colour,
                .kern: 0.3,
            ])
            let new = CTLineCreateWithAttributedString(text)
            lines[key] = new
            return new
        }()
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        context.saveGState()
        context.concatenate(face.transform)
        // Back to points on the face, the right way up for text in a flipped
        // view: Core Text draws y up.
        context.scaleBy(x: 1 / scale, y: -1 / scale)
        let fits = min(1, (scale * 1.8) / max(width, 1))
        context.scaleBy(x: fits, y: fits)
        context.textPosition = CGPoint(x: -width / 2, y: -size * 0.35)
        CTLineDraw(line, context)
        context.restoreGState()
    }
}

/// The cube in SwiftUI's terms: its AppKit view, the house for Iso, its tip,
/// and each face it shows named for a walk.
struct ModelerViewCubeOverlay: View {
    @Environment(EditorState.self) private var editorState
    let controller: ModelerController
    let pane: Int
    let compact: Bool

    var side: CGFloat { compact ? 56 : 72 }

    var body: some View {
        let _ = controller.revision
        // The faces' places for a walk follow the camera once it comes to
        // rest, never at every move of an orbit: the cube draws itself.
        let _ = controller.cameraRests
        let camera = controller.camera(of: pane)
        let scale = (Double(side) / 2 - 3) / 3.0.squareRoot()
        ZStack(alignment: .topLeading) {
            ModelerViewCubeRepresentable(controller: controller, pane: pane)
                .frame(width: side, height: side)
                .toolTip("View Cube", key: nil, detail: "Click a side. Drag to turn")
                .accessibilityLabel("View Cube")
                .playtestControl("View Cube", detail: "Viewport \(pane + 1)")
                .overlay {
                    // Where each face it shows lies, for a walk to click
                    // with a real press (the cube itself takes it).
                    ForEach(ModelerViewCube.faces(camera: camera, scale: scale).filter { $0.facing > 0.3 }, id: \.label) { face in
                        let c = CGPoint.zero.applying(face.transform)
                        // Named before it is placed, so the name marks the
                        // small square at the face's middle, not the box.
                        Color.clear
                            .frame(width: 6, height: 6)
                            .playtestControl("View Cube \(face.label)", detail: "Viewport \(pane + 1)")
                            .position(x: side / 2 + c.x, y: side / 2 + c.y)
                            .allowsHitTesting(false)
                    }
                    ForEach(ModelerViewCube.turns(camera: camera, scale: scale, half: Double(side) / 2), id: \.spot) { turn in
                        Color.clear
                            .frame(width: 6, height: 6)
                            .playtestControl("View Cube \(turn.spot.name)", detail: "Viewport \(pane + 1)")
                            .position(x: side / 2 + turn.at.x, y: side / 2 + turn.at.y)
                            .allowsHitTesting(false)
                    }
                }
            Button {
                controller.activate(pane)
                editorState.run(.modelerView, ["view": .string(ModelerStandardView.iso.rawValue)])
            } label: {
                Image(systemName: "house")
                    .font(.system(size: compact ? 9 : 10, weight: .medium))
                    .frame(width: 16, height: 16)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .toolTip("Home", key: "\u{2325}\u{2318}0")
            .accessibilityLabel("Home")
            .playtestControl("View Cube Home", detail: "Viewport \(pane + 1)")
            .offset(x: -14, y: -2)
        }
    }
}

struct ModelerViewCubeRepresentable: NSViewRepresentable {
    let controller: ModelerController
    let pane: Int

    func makeNSView(context: Context) -> ModelerViewCubeNSView {
        let view = ModelerViewCubeNSView()
        view.controller = controller
        view.pane = pane
        view.setAccessibilityLabel("View Cube")
        view.setAccessibilityRole(.group)
        controller.cubes.removeAll { $0.view == nil }
        controller.cubes.append(.init(view: view))
        return view
    }

    func updateNSView(_ view: ModelerViewCubeNSView, context: Context) {
        view.pane = pane
        view.needsLayout = true
    }
}

/// The card naming orbit, pan and zoom: the first time the modelling view
/// opens, until a move is made or it is closed, and from Help ▸ Modelling
/// Controls with every key. Labels and values, no sentences (UX-PATTERNS §4).
struct ModelerNavigationCard: View {
    let controller: ModelerController

    var body: some View {
        let hint = controller.navigation
        let everything = controller.showsAllControls
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Moving Around")
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
                Spacer(minLength: 8)
                SegmentedControl("Pointer", selection: hint.pointer,
                                 options: ModelerPointerKind.allCases.map { .init($0, $0.title) },
                                 size: .small, form: .natural) { controller.setNavigationPointer($0) }
                .fixedSize()
                .playtestControl("Moving Around Pointer", detail: hint.pointer.title)
                Button {
                    controller.closeNavigationCard()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .frame(width: 16, height: 16)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Close")
                .accessibilityLabel("Close")
                .playtestControl("Close Moving Around", detail: "Modeler")
            }
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 5) {
                ForEach(ModelerNavigationHint.rows(for: hint.pointer, everything: everything), id: \.label) { row in
                    GridRow {
                        Text(row.label)
                            .foregroundStyle(.secondary)
                        Text(row.how)
                            .foregroundStyle(.primary)
                    }
                    .font(.system(size: 11))
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(width: everything ? 290 : 260, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 12))
        .playtestControl("Moving Around", detail: everything ? "Every key" : "First time")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Moving Around")
    }
}
