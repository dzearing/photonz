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

    static let height: CGFloat = 30

    var body: some View {
        let view = controller.view
        HStack(spacing: 4) {
            // The keys are View ▸ Standard Views' (⌥⌘ and Blender's number
            // pad digit), so the tip names them.
            pullDown(controller.viewTitle, name: "View", tip: "View (\u{2325}\u{2318}0 Iso, 7 Top, 1 Front, 3 Right)") {
                ForEach(ModelerStandardView.allCases, id: \.self) { standard in
                    Toggle(isOn: Binding(
                        get: { controller.viewTitle == standard.title },
                        set: { _ in editorState.run(.modelerView, ["view": .string(standard.rawValue)]) })) {
                        Text(standard.title)
                    }
                }
                Divider()
                ForEach(controller.savedViews, id: \.name) { saved in
                    Toggle(isOn: Binding(
                        get: { controller.viewTitle == saved.name },
                        set: { _ in editorState.run(.modelerView, ["view": .string(saved.name)]) })) {
                        Text(saved.name)
                    }
                }
                Button("Save View\u{2026}") { editorState.run(.modelerSaveView) }
                    .disabled(controller.layerID == nil)
            }
            ModelerProjectionPullDown(controller: controller)
            // The keys are View ▸ Display's: no two rows print one key
            // (UX-PATTERNS, the menu bar's row), so the tip names them.
            pullDown(view.display.title, name: "Display", tip: "Display (\u{2303}1 to \u{2303}4)") {
                ForEach(ModelerDisplay.allCases, id: \.self) { mode in
                    Toggle(isOn: Binding(
                        get: { controller.view.display == mode },
                        set: { _ in editorState.run(.modelerDisplay, ["mode": .string(mode.rawValue)]) })) {
                        Text(mode.title)
                    }
                }
            }
            pullDown("Show", name: "Show", tip: "Show") {
                showRow("Grid", .modelerShowGrid, isOn: view.showsGrid)
                showRow("Axes", .modelerShowAxes, isOn: view.showsAxes)
                showRow("Ground Shadow", .modelerShowGroundShadow, isOn: view.showsGroundShadow)
                    // Wireframe and X-ray draw no solid to cast one.
                    .disabled(!view.display.drawsFaces || view.display.facesSeeThrough)
                showRow("Edges", .modelerShowEdges, isOn: view.showsEdges)
                    // Wireframe and X-ray always draw their edges, so there
                    // the row stands dimmed.
                    .disabled(!view.display.drawsFaces || view.display.facesSeeThrough)
            }
            Spacer(minLength: 0)
            iconButton("arrow.up.left.and.arrow.down.right", name: "Frame All", tip: "Frame All (\u{2318}0)") {
                editorState.run(.modelerFrameAll)
            }
            iconButton("plus.magnifyingglass", name: "Frame Selection", tip: "Frame Selection (\u{21E7}\u{2318}0)") {
                editorState.run(.modelerFrameSelection)
            }
            .disabled(!controller.hasPick)
        }
        .padding(.horizontal, 8)
        .frame(height: Self.height)
        .frame(maxWidth: .infinity)
        .glassEffect(.regular, in: .rect)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Viewport header")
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
        .playtestControl(name, detail: "Viewport header")
    }

    private func showRow(_ title: String, _ command: AppCommandID, isOn: Bool) -> some View {
        Toggle(isOn: Binding(get: { editorState.isOn(command) ?? isOn },
                             set: { _ in editorState.run(command) })) {
            Text(title)
        }
    }

    /// A pull-down wearing `value`, borderless, with its chevron.
    private func pullDown<Rows: View>(_ value: String, name: String, tip: String,
                                      @ViewBuilder rows: () -> Rows) -> some View {
        Menu {
            rows()
        } label: {
            Text(value).font(.system(size: 12, weight: .medium))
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
        .playtestControl(name, detail: "Viewport header")
    }
}

// MARK: Projection, and the field of view under it

/// The header's Projection pull-down: Perspective and Parallel, and the field
/// of view as a stepper under them, as the mock draws it. A menu cannot hold
/// a stepper, so this one is a popover dressed as the menu beside it.
struct ModelerProjectionPullDown: View {
    @Environment(EditorState.self) private var editorState
    let controller: ModelerController
    @State private var isOpen = false

    var body: some View {
        Button {
            isOpen.toggle()
        } label: {
            HStack(spacing: 3) {
                Text(controller.isParallel ? "Parallel" : "Perspective").font(.system(size: 12, weight: .medium))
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
        .playtestControl("Projection", detail: "Viewport header")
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
        ModelerMenuRow(title: title, on: on, action: action)
            .playtestControl(title, detail: "Projection")
    }
}

/// One row of a popover dressed as a menu.
private struct ModelerMenuRow: View {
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
