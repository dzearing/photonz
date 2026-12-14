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
                showRow("Edges", .modelerShowEdges, isOn: view.showsEdges)
                    // Wireframe and X-ray always draw their edges, so there
                    // the row stands dimmed.
                    .disabled(!view.display.drawsFaces || view.display.facesSeeThrough)
            }
            Spacer(minLength: 0)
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
