import AppKit
import PhotonzCore
import SwiftUI

// MARK: - The viewport header
//
// One slim glass strip across the top of the modelling view's viewport: how
// you look at the model and nothing else (UX-PATTERNS placement table, the
// "Viewport header" row; `pages/modeler.html`). Each control is a pull-down
// that wears its current value, borderless until the pointer is on it, as the
// mock draws it. Every row is also in View with its key, and both go through
// the same commands an agent runs (`modeler_display`, `modeler_show_*`).

struct ModelerViewportHeader: View {
    @Environment(EditorState.self) private var editorState
    let controller: ModelerController
    /// Which viewport's header this is, in reading order.
    let pane: Int
    /// Four-up: Show is an eye, Frame Selection lives in View only, and the
    /// layout button shows this viewport alone (`pages/modeler.html`).
    let compact: Bool

    static let height: CGFloat = 30

    /// What the playtest register files this header's controls under: one
    /// header alone, or which of the four.
    private var place: String { compact ? "Viewport \(pane + 1) header" : "Viewport header" }

    /// Runs `command` on this viewport: it becomes the active one first.
    private func run(_ command: AppCommandID, _ options: [String: AgentJSON] = [:]) {
        controller.activate(pane)
        editorState.run(command, options)
    }

    var body: some View {
        let look = controller.view.panes.indices.contains(pane) ? controller.view.panes[pane] : ModelerPane.defaults[3]
        let title = controller.viewTitles[pane]
        HStack(spacing: 4) {
            // The keys are View ▸ Standard Views' (⌥⌘ and Blender's number
            // pad digit), so the tip names them.
            pullDown(title, room: Self.viewTitles + controller.savedViews.map(\.name), name: "View",
                     tip: "View (\u{2325}\u{2318}0 Iso, 7 Top, 1 Front, 3 Right)") {
                ForEach(ModelerStandardView.allCases, id: \.self) { standard in
                    Toggle(isOn: Binding(
                        get: { controller.viewTitles[pane] == standard.title },
                        set: { _ in run(.modelerView, ["view": .string(standard.rawValue)]) })) {
                        Text(standard.title)
                    }
                }
                Divider()
                ForEach(controller.savedViews, id: \.name) { saved in
                    Toggle(isOn: Binding(
                        get: { controller.viewTitles[pane] == saved.name },
                        set: { _ in run(.modelerView, ["view": .string(saved.name)]) })) {
                        Text(saved.name)
                    }
                }
                Button("Save View\u{2026}") { run(.modelerSaveView) }
                    .disabled(controller.layerID == nil)
            }
            ModelerProjectionPullDown(controller: controller, pane: pane, place: place)
            // The keys are View ▸ Display's: no two rows print one key
            // (UX-PATTERNS, the menu bar's row), so the tip names them.
            pullDown(look.display.title, name: "Display", tip: "Display (\u{2303}1 to \u{2303}5)") {
                ForEach(ModelerDisplay.allCases, id: \.self) { mode in
                    Toggle(isOn: Binding(
                        get: { controller.view.panes[pane].display == mode },
                        set: { _ in run(.modelerDisplay, ["mode": .string(mode.rawValue)]) })) {
                        Text(mode.title)
                    }
                }
            }
            // Only Shaded is drawn in clay.
            if look.display == .shaded, controller.hasSculpt {
                SculptClayPicker(place: place, isNarrow: compact) { run(.modelerClay, SculptClays.option($0)) }
            }
            pullDown(compact ? nil : "Show", symbol: "eye", name: "Show", tip: "Show") {
                showRow("Grid", .modelerShowGrid, isOn: look.showsGrid)
                showRow("Axes", .modelerShowAxes, isOn: look.showsAxes)
                showRow("Ground Shadow", .modelerShowGroundShadow, isOn: look.showsGroundShadow)
                    // Wireframe and X-ray draw no solid to cast one.
                    .disabled(!look.display.drawsFaces || look.display.facesSeeThrough)
                showRow("Edges", .modelerShowEdges, isOn: look.showsEdges)
                    // Wireframe and X-ray always draw their edges, so there
                    // the row stands dimmed.
                    .disabled(!look.display.drawsFaces || look.display.facesSeeThrough)
                // The tape measure's guides, in every viewport at once.
                showRow("Guides", .modelerShowGuides, isOn: controller.view.showsGuides)
                // Inside a part: the rest hidden rather than faint.
                showRow("Hide Rest of Model", .modelerHideRestOfModel, isOn: controller.view.hidesRestOfModel)
            }
            Rectangle().fill(Color.primary.opacity(0.15)).frame(width: 1, height: 14).padding(.horizontal, 2)
            // What Select picks, as Blender's header has it: points, edges
            // or faces only; none lit picks an edge, else a face.
            HStack(spacing: 1) {
                ForEach(ModelerPickKind.allCases, id: \.self) { kind in
                    pickModeButton(kind)
                }
            }
            // The part being worked on alone, and the groups round it, as
            // SketchUp's Edit Group: a click leaves it (as Esc does).
            if !controller.partTrail.isEmpty {
                Rectangle().fill(Color.primary.opacity(0.15)).frame(width: 1, height: 14).padding(.horizontal, 2)
                Button {
                    controller.leavePart()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "cube").font(.system(size: 10))
                        Text(controller.partTrail.joined(separator: " \u{203A} "))
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.accentColor.opacity(0.22)))
                }
                .buttonStyle(.plain)
                .panelHelp("Leave the part (Esc)")
                .playtestControl("Editing Part", detail: controller.partTrail.joined(separator: " > "))
            }
            Spacer(minLength: 0)
            iconButton("arrow.up.left.and.arrow.down.right", name: "Frame All", tip: "Frame All (\u{2318}0)") {
                run(.modelerFrameAll)
            }
            if !compact {
                iconButton("plus.magnifyingglass", name: "Frame Selection", tip: "Frame Selection (\u{21E7}\u{2318}0)") {
                    run(.modelerFrameSelection)
                }
                .disabled(!controller.hasPick)
            }
            Rectangle().fill(Color.primary.opacity(0.15)).frame(width: 1, height: 14).padding(.horizontal, 2)
            if compact {
                iconButton("square", name: "Show This Viewport Alone", tip: "Show This Viewport Alone (\u{2303}\u{2325}Q)") {
                    controller.activate(pane)
                    editorState.run(.modelerLayout, ["layout": .string(ModelerLayout.one.rawValue)])
                }
            } else {
                iconButton("rectangle.split.2x2", name: "Four Viewports", tip: "Four Viewports (\u{2303}\u{2325}Q)") {
                    editorState.run(.modelerLayout, ["layout": .string(ModelerLayout.four.rawValue)])
                }
            }
        }
        .padding(.horizontal, 8)
        .frame(height: Self.height)
        .frame(maxWidth: .infinity)
        .glassEffect(.regular, in: .rect)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(compact ? "Viewport \(pane + 1) header" : "Viewport header")
    }

    /// One of the three pick modes: a square with its corner, side or
    /// inside drawn strong, lit in the accent while held.
    private func pickModeButton(_ kind: ModelerPickKind) -> some View {
        let on = controller.pickMode == kind
        return Button {
            controller.activate(pane)
            editorState.run(.modelerPickMode, ["mode": .string(on ? "any" : kind.rawValue)])
        } label: {
            ModelerPickModeIcon(kind: kind)
                .foregroundStyle(on ? Color.accentColor : Color.primary)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 5).fill(on ? Color.accentColor.opacity(0.18) : .clear))
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .help("Pick \(kind.title)s (\(kind.keyDigit))")
        .accessibilityLabel("Pick \(kind.title)s")
        .accessibilityAddTraits(on ? .isSelected : [])
        .playtestControl("Pick \(kind.title)s", detail: on ? "\(place), on" : place)
    }

    /// A small borderless icon button, as the mock's ghost buttons.
    private func iconButton(_ symbol: String, name: String, tip: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium))
                .frame(width: 22, height: 22)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .help(tip)
        .accessibilityLabel(name)
        .playtestControl(name, detail: place)
    }

    private func showRow(_ title: String, _ command: AppCommandID, isOn: Bool) -> some View {
        Toggle(isOn: Binding(get: { isOn }, set: { _ in run(command) })) {
            Text(title)
        }
    }

    /// A pull-down wearing `value` (or `symbol` when there is none),
    /// borderless, with its chevron.
    /// It keeps room for the longest of `room`, so what stands after it stays
    /// put when its value changes under a turn of the view.
    private func pullDown<Rows: View>(_ value: String?, room: [String] = [], symbol: String = "", name: String, tip: String,
                                      @ViewBuilder rows: () -> Rows) -> some View {
        Menu {
            rows()
        } label: {
            if let value {
                Text(value).font(.system(size: 12, weight: .medium))
            } else {
                Image(systemName: symbol).font(.system(size: 12, weight: .medium))
            }
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .menuIndicator(.visible)
        .controlSize(.small)
        .fixedSize()
        .padding(.horizontal, 4)
        .frame(height: 22)
        .contentShape(.rect)
        .help(tip)
        .accessibilityLabel(name)
        .playtestControl(name, detail: place)
        .padding(.trailing, value.map { Self.spare(after: $0, of: room) } ?? 0)
    }

    private static let viewTitles = ModelerStandardView.allCases.map(\.title) + [ModelerViewSettings.customTitle]

    /// How much shorter `value` is than the longest of `titles`, points. A
    /// very long name of the person's own is not kept room for.
    static func spare(after value: String, of titles: [String]) -> CGFloat {
        let font = NSFont.systemFont(ofSize: 12, weight: .medium)
        func wide(_ s: String) -> CGFloat { (s as NSString).size(withAttributes: [.font: font]).width.rounded(.up) }
        let most = titles.map(wide).filter { $0 <= 110 }.max() ?? 0
        return max(0, most - wide(value))
    }
}

// MARK: Projection, and the field of view under it

/// The header's Projection pull-down: Perspective and Parallel, and the field
/// of view as a stepper under them, as the mock draws it. A menu cannot hold
/// a stepper, so this one is a popover dressed as the menu beside it.
struct ModelerProjectionPullDown: View {
    @Environment(EditorState.self) private var editorState
    let controller: ModelerController
    let pane: Int
    let place: String
    @State private var isOpen = false

    var body: some View {
        Button {
            // The popover's rows act on this viewport, and its field of
            // view is the active one's.
            controller.activate(pane)
            isOpen.toggle()
        } label: {
            HStack(spacing: 3) {
                Text(controller.parallels[pane] ? "Parallel" : "Perspective").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)
            .frame(height: 22)
            .contentShape(.rect)
        }
        // Plain, so its words read as bright as the menus beside it.
        .buttonStyle(.plain)
        .fixedSize()
        .help("Projection (\u{2325}\u{2318}5)")
        .accessibilityLabel("Projection")
        .playtestControl("Projection", detail: place)
        .padding(.trailing, ModelerViewportHeader.spare(after: controller.parallels[pane] ? "Parallel" : "Perspective", of: ["Parallel", "Perspective"]))
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 0) {
                row("Perspective", on: !controller.isParallel) { set(parallel: false) }
                row("Parallel", on: controller.isParallel) { set(parallel: true) }
                Divider().padding(.vertical, 4)
                HStack(spacing: 8) {
                    Text("Field of View").lineLimit(1).fixedSize()
                    Spacer(minLength: 12)
                    TextField("", value: Binding(
                        get: { controller.fieldOfView.rounded() },
                        set: { fieldOfView($0) }), format: .number.precision(.fractionLength(0)))
                        .multilineTextAlignment(.trailing)
                        .frame(width: 34)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Field of view, degrees")
                        .playtestField("Field of View")
                    Text("\u{00B0}").foregroundStyle(.secondary)
                    Stepper("", value: Binding(
                        get: { controller.fieldOfView.rounded() },
                        set: { fieldOfView($0) }), in: ModelerCamera.fieldOfViewRange, step: 5)
                        .labelsHidden()
                        .accessibilityLabel("Field of view")
                }
                .font(.system(size: 13))
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                // Parallel has no field of view: what is far is drawn as big
                // as what is near.
                .disabled(controller.isParallel)
            }
            .padding(5)
            .frame(width: 232)
        }
    }

    private func set(parallel: Bool) {
        editorState.run(.modelerProjection, ["projection": .string(parallel ? "parallel" : "perspective")])
        isOpen = false
    }

    private func fieldOfView(_ degrees: Double) {
        editorState.run(.modelerProjection, ["fieldOfView": .number(degrees)])
    }

    /// A menu row: a tick when on, the accent under the pointer.
    private func row(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        ModelerPopoverRow(title: title, on: on, action: action)
            .playtestControl(title, detail: "Projection")
    }
}

/// One row of a popover dressed as a menu.
struct ModelerPopoverRow: View {
    let title: String
    let on: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).opacity(on ? 1 : 0)
                Text(title).font(.system(size: 13))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .frame(height: 24)
            .foregroundStyle(hover ? Color.white : Color.primary)
            .background(RoundedRectangle(cornerRadius: 5).fill(hover ? Color.accentColor : .clear))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .playtestHover("Projection \(title)") { hover = $0 }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A pick mode's icon, as Blender draws its three: a square whose corners,
/// one side or inside are drawn strong.
struct ModelerPickModeIcon: View {
    let kind: ModelerPickKind

    var body: some View {
        Canvas { ctx, size in
            let r = CGRect(x: 3.5, y: 3.5, width: size.width - 7, height: size.height - 7)
            let faint = GraphicsContext.Shading.color(.primary.opacity(0.4))
            switch kind {
            case .vertex:
                ctx.stroke(Path(r), with: faint, lineWidth: 1)
                for p in [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
                          CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)] {
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - 2.2, y: p.y - 2.2, width: 4.4, height: 4.4)), with: .foreground)
                }
            case .edge:
                ctx.stroke(Path(r), with: faint, lineWidth: 1)
                var side = Path()
                side.move(to: CGPoint(x: r.minX, y: r.maxY))
                side.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
                ctx.stroke(side, with: .foreground, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
            case .face:
                ctx.fill(Path(r), with: .foreground)
            }
        }
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
    }
}
