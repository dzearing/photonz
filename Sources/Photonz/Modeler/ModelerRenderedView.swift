import AppKit
import PhotonzCore
import PhotonzRender
import SwiftUI

// MARK: - Display > Rendered
//
// `modeler.html`, "Light: a place, a date and a time": the viewport as the
// picture will be, by its sun, sky and lamps. The 3D view draws it over the
// model and it takes no clicks, so every tool works through it. While the view
// moves, or something is being drawn or dragged, the 3D view itself shows
// (Textured, at the display's own rate); the moment it rests the light is
// traced, rough first and sharper after, and nothing is traced once nobody
// looks.

struct ModelerRenderedView: View {
    @Environment(EditorState.self) private var editorState
    let controller: ModelerController
    let pane: Int
    let size: CGSize
    @State private var picture: CGImage?
    /// What `picture` is of, but for how sharp it is.
    @State private var taken: Ask?

    /// Everything the picture depends on.
    struct Ask: Equatable {
        var layer: Layer
        var light: SceneLight?
        var hour: Double?
        var camera: ModelerCamera
        var size: CGSize
    }

    private var ask: Ask? {
        guard let document = editorState.document, let id = controller.layerID, let layer = document.layer(id: id),
              layer.model?.modeled != nil, size.width > 8, size.height > 8 else { return nil }
        // Read so an orbit asks again; the camera itself is not observed.
        _ = controller.cameraRevision
        return Ask(layer: layer, light: document.light, hour: editorState.daylightShown?.hour,
                   camera: controller.camera(of: pane), size: size)
    }

    var body: some View {
        let ask = ask, shows = picture != nil && taken == ask && !controller.isWorking
        // The scene draws the picture, under the picks and gone in the very
        // frame the view moves (`ModelerStage.showTraced`).
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .playtestControl("Rendered View", detail: shows ? "traced" : "live")
            .task(id: ask) { await trace(ask) }
            .onChange(of: shows) { _, shows in hand(over: shows) }
            .onChange(of: picture.map(ObjectIdentifier.init)) { _, _ in hand(over: shows) }
            .onDisappear { controller.stage?.showTraced(nil, pane: pane) }
    }

    private func hand(over shows: Bool) {
        let traced = shows ? picture.flatMap { image in taken.map { ModelerTracedPicture(image: image, camera: $0.camera) } } : nil
        controller.stage?.showTraced(traced, pane: pane)
    }

    private func trace(_ ask: Ask?) async {
        guard let ask, let document = editorState.document, let id = controller.layerID else { return }
        // A view still moving asks again before this is up.
        try? await Task.sleep(for: .milliseconds(140))
        guard !Task.isCancelled else { return }
        let store = editorState.store, moment = editorState.documentTimeMS, home = EditorState.dayAtHome
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let pixels = CGSize(width: ask.size.width * scale, height: ask.size.height * scale)
        let renderer = editorState.previewRenderer
        for sharpness in [DocumentRenderer.ViewSharpness.rough, .clear, .sharp] {
            guard !Task.isCancelled else { return }
            let stop = TraceStop()
            let made = await withTaskCancellationHandler {
                await Task.detached(priority: .utility) {
                    renderer.renderedView(of: id, in: document, store: store, camera: ask.camera, size: pixels,
                                          sharpness: sharpness, fallback: home, atMS: moment, givesUp: { stop.isSet })
                }.value
            } onCancel: { stop.set() }
            guard !Task.isCancelled, let made else { return }
            picture = made
            taken = ask
        }
    }
}

/// Set once nobody waits for a trace any more.
private final class TraceStop: @unchecked Sendable {
    private let lock = NSLock()
    private var on = false
    var isSet: Bool { lock.withLock { on } }
    func set() { lock.withLock { on = true } }
}

// MARK: - A lamp's rows

/// The lamp in hand, on top of its part's own values: which kind, how far up
/// its dimmer is, how bright and how warm its bulb. One undo step each.
struct ModelerLampRows: View {
    @Environment(EditorState.self) private var editorState
    let controller: ModelerController
    let part: ModelerPart
    let lamp: LampSpec
    @State private var isHovering = false

    /// The one part picked whole, or open, that is a lamp.
    @MainActor static func picked(_ modeler: ModelerController) -> (ModelerPart, LampSpec)? {
        guard modeler.session.tool != .sculpt, modeler.pickedParts.count == 1, let id = modeler.pickedParts.first,
              let part = modeler.partTree.node(id), let lamp = part.lamp else { return nil }
        return (part, lamp)
    }

    var body: some View {
        let level = controller.lampLevel(part)
        VStack(alignment: .leading, spacing: 2) {
            VideoKit.DropdownRow(label: "Kind", value: lamp.kind.title, choices: LampKind.allCases.map { kind in
                .item(kind.title, isOn: kind == lamp.kind) { change { $0.kind = kind } }
            })
            .panelReadout(lamp.kind.title)
            .playtestField("Lamp Kind")
            HStack(spacing: 4) {
                if editorState.documentHasTime { diamond }
                number("Light", level, "%", 0...100, 5) { controller.setLampLevel(part, to: $0) }
            }
            number("Brightness", lamp.lumens, "lm", LampSpec.lumensRange, 50) { v in change { $0.lumens = v } }
            number("Warmth", lamp.kelvin, "K", LampSpec.kelvinRange, 100) { v in change { $0.kelvin = v } }
        }
        .padding(.horizontal, EditorChromeLayout.panelEdgeInset)
        .padding(.vertical, 6)
    }

    private func change(_ say: (inout AgentLampCall) -> Void) {
        var call = AgentLampCall()
        say(&call)
        controller.changeLamp(part, call)
    }

    private var diamond: some View {
        let state = controller.lampKeyDiamond(part)
        let help = state == .onKey ? "Remove this light key" : state == .dormant ? "Animate light from here" : "Add a light key here"
        return Button { controller.toggleLampKey(part) } label: {
            VideoKit.KeyDiamond(state: state == .onKey ? .onKey : state == .dormant ? .dormant : .armed, isHovering: isHovering)
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .playtestHover("Key Lamp Light") { isHovering = $0 }
        .panelHelp(help)
        .accessibilityLabel(help)
        .playtestControl("Key", detail: "Lamp Light")
    }

    private func number(_ label: String, _ value: Double, _ suffix: String, _ range: ClosedRange<Double>, _ step: Double,
                        land: @escaping (Double) -> Void) -> some View {
        let shown = Int(value.rounded())
        return VideoKit.FieldRow(label: label) {
            PanelNumberField(
                showing: .number("\(shown)"),
                label: label,
                leading: "",
                suffix: suffix,
                width: .flexible(least: 60),
                floor: CGFloat(range.lowerBound),
                ceiling: CGFloat(range.upperBound),
                wholeNumbers: true,
                playtest: (label, "Lamp"),
                stepEach: { direction, coarse in
                    land(min(max(value + Double(direction) * step * (coarse ? 5 : 1), range.lowerBound), range.upperBound))
                },
                look: .well,
                land: { typed in
                    if abs(Double(typed) - value) > 1e-9 { land(Double(typed)) }
                    return nil
                })
            .frame(maxWidth: .infinity)
        }
        .panelReadout("\(shown) \(suffix)")
        .playtestField("Lamp \(label)")
    }
}

// MARK: - Putting a lamp in, and changing one

extension ModelerController {
    /// The nearest surface of the whole model `ray` meets, parts and the body
    /// being worked on alike.
    func surfaceUnder(_ ray: ModelerRay) -> (point: Vec3, normal: Vec3)? {
        let hits = [session.picker.landing(along: ray), surroundings.flatMap { ModelerPicker($0.body).landing(along: ray) }]
        return hits.compactMap { $0 }.min { $0.t < $1.t }.map { ($0.point, $0.normal) }
    }

    /// Add Lamp, from a right click: `kind` at the point clicked.
    func addLamp(_ kind: LampKind, at spot: (point: Vec3, normal: Vec3)) {
        let placed = LampSpec.placed(kind, at: spot.point, normal: spot.normal)
        var call = AgentLampCall()
        call.kind = kind
        call.at = placed.at
        call.facing = placed.lamp.facing
        call.up = placed.lamp.up
        add(call)
    }

    /// Add Lamp, from the menu bar: on the surface in the middle of the view,
    /// or in the middle of nothing.
    func addLamp(_ kind: LampKind) {
        let size = stage?.size(of: activePane) ?? CGSize(width: 1000, height: 800)
        let eye = camera(of: activePane), middle = CGPoint(x: size.width / 2, y: size.height / 2)
        // A hanging lamp wants what is over the middle of the view.
        if let hit = surfaceUnder(eye.ray(at: middle, in: size)) {
            if kind.hangs, hit.normal.y > -0.5,
               let over = surfaceUnder(ModelerRay(origin: hit.point + hit.normal * 0.6 + Vec3(0, 0.05, 0), direction: Vec3(0, 1, 0))) {
                return addLamp(kind, at: over)
            }
            return addLamp(kind, at: hit)
        }
        var call = AgentLampCall()
        call.kind = kind
        add(call)
    }

    private func add(_ call: AgentLampCall) {
        guard let editor else { return }
        do {
            let (layer, part, _) = try editor.modelLamp(layerID, part: nil, group: nil, lamp: call)
            startedWith(layer)
            pickPart(part)
        } catch {
            say("Can't put a lamp there")
        }
    }

    /// What is said of a lamp changes; the rest stays. One undo step.
    func changeLamp(_ part: ModelerPart, _ call: AgentLampCall) {
        guard let editor, let layerID else { return }
        do {
            _ = try editor.modelLamp(layerID, part: part.id.uuidString, group: nil, lamp: call)
            pickedParts = [part.id]
            bump()
        } catch {
            say("Can't change that lamp here")
        }
    }

    // MARK: Its dimmer, keyed

    /// How far up `part`'s dimmer is at the playhead, in percent.
    func lampLevel(_ part: ModelerPart) -> Double {
        guard let editor, let layerID else { return (part.lamp?.level ?? 1) * 100 }
        return editor.document?.lampLevel(part.id, in: layerID, atDocumentTimeMS: editor.documentTimeMS) ?? (part.lamp?.level ?? 1) * 100
    }

    func lampKeyDiamond(_ part: ModelerPart) -> KeyDiamond {
        guard let editor, let layerID else { return .dormant }
        return editor.document?.lampKeyDiamond(part.id, in: layerID, atDocumentTimeMS: editor.documentTimeMS) ?? .dormant
    }

    /// Its dimmer set: a key at the playhead where it is keyed, its own
    /// level otherwise.
    func setLampLevel(_ part: ModelerPart, to percent: Double) {
        guard let editor, let layerID else { return }
        guard lampKeyDiamond(part) != .dormant else {
            var call = AgentLampCall()
            call.light = percent
            return changeLamp(part, call)
        }
        let at = editor.documentTimeMS
        editor.perform { $0.keyLamp(part.id, in: layerID, to: percent, atDocumentTimeMS: at) }
        bump()
    }

    func toggleLampKey(_ part: ModelerPart) {
        guard let editor, let layerID, editor.documentHasTime else { return }
        let at = editor.documentTimeMS
        editor.perform { $0.toggleLampKey(part.id, in: layerID, atDocumentTimeMS: at) }
        bump()
    }
}
