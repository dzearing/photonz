import AppKit
import PhotonzCore
import SwiftUI

// MARK: - The modelling view
//
// Layer > Model a Solid (`next-modeler`) puts this in place of the canvas: one
// area with one purpose, modelling. The 3D picture fills it
// (`ModelerSceneNSView`); its own tool bar floats where the editor's does, in
// the same glass, holding the modelling tools and Done; the size of what is
// being drawn rides beside it in the redline look; a refusal shows for a
// moment as a short pill. Escape with nothing being drawn, or Done, goes back
// to the canvas with the solid picked.

struct ModelingView: View {
    @Environment(EditorState.self) private var editorState
    @Environment(\.colorScheme) private var colorScheme
    let controller: ModelerController
    @Namespace private var toolNamespace

    var body: some View {
        let view = controller.view
        Group {
            if view.layout == .four {
                // Four viewports in reading order, 2 points apart on a dark
                // gutter, the active one outlined in the accent
                // (`pages/modeler.html`, state Four viewports).
                Grid(horizontalSpacing: 2, verticalSpacing: 2) {
                    GridRow {
                        viewport(0, four: true)
                        viewport(1, four: true)
                    }
                    GridRow {
                        viewport(2, four: true)
                        viewport(3, four: true)
                    }
                }
                .background(colorScheme == .dark ? Color(white: 0.05) : Color(white: 0.62))
            } else {
                viewport(view.active, four: false)
            }
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: 10) {
                if let notice = controller.notice {
                    Text(notice)
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .glassEffect(.regular, in: .capsule)
                        .transition(.opacity)
                }
                toolBar
            }
            .padding(.bottom, 16)
            .animation(.easeOut(duration: 0.18), value: controller.notice)
        }
        // An undo or redo from the menu changes the document under the view.
        .onChange(of: bodyRef) { _, _ in controller.syncFromDocument() }
        // An undo of a guide laid or deleted changes no body.
        .onChange(of: documentGuides) { _, _ in controller.syncFromDocument() }
        // View ▸ Standard Views ▸ Save View…: a name is typed, so a sheet
        // asks for it (`pages/modeler.html`).
        .sheet(isPresented: Binding(get: { controller.isNamingView }, set: { controller.isNamingView = $0 })) {
            SaveModelerViewDialog(controller: controller)
        }
    }

    /// One viewport: its 3D picture, the size being drawn and the snap hint
    /// where the pointer is, and its own header.
    private func viewport(_ pane: Int, four: Bool) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                ModelerSceneRepresentable(controller: controller, editor: editorState, pane: pane)
                if !four || (controller.pointerPane ?? controller.activePane) == pane {
                    hint(in: geo.size, pane: pane)
                    readout(in: geo.size, pane: pane)
                }
            }
        }
        .overlay(alignment: .top) {
            ModelerViewportHeader(controller: controller, pane: pane, compact: four)
        }
        .overlay {
            if four, controller.activePane == pane {
                Rectangle().strokeBorder(Color.accentColor, lineWidth: 2).allowsHitTesting(false)
            }
        }
        .clipped()
        .id(pane)
    }

    /// The modelled layer's guides as the document has them now.
    private var documentGuides: [ModelerGuide]? {
        controller.layerID.flatMap { editorState.document?.layer(id: $0)?.model?.modeled?.guides }
    }

    /// The modelled layer's body as the document has it now.
    private var bodyRef: ModelRef? {
        controller.layerID.flatMap { editorState.document?.layer(id: $0)?.model?.modeled?.body }
    }

    @ViewBuilder
    private func readout(in size: CGSize, pane: Int) -> some View {
        let _ = controller.revision
        if let words = controller.session.readout, let anchor = controller.session.readoutAnchor,
           let p = controller.camera(of: pane).project(anchor, in: size) {
            Text(words)
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color(nsColor: ModelerSceneNSView.redline)))
                .fixedSize()
                .position(x: min(max(p.x + 14, 40), size.width - 40), y: min(max(p.y - 16, 14), size.height - 14))
                .allowsHitTesting(false)
                .accessibilityLabel("Size \(words)")
                .playtestControl("Size", detail: words)
        }
    }

    /// What the point being drawn snapped to: a small mark in the redline
    /// red, its shape the kind of point (a dot for a corner, a diamond for a
    /// middle, a ring for a center, a square on an edge, an open square on a
    /// face), and a short tag saying it; along an axis the tag wears the
    /// axis's colour.
    @ViewBuilder
    private func hint(in size: CGSize, pane: Int) -> some View {
        let _ = controller.revision
        if let hint = controller.session.inference, let p = controller.camera(of: pane).project(hint.point, in: size),
           p.x >= 0, p.y >= 0, p.x <= size.width, p.y <= size.height {
            ModelerHintMark(kind: hint.kind)
                .position(p)
                .allowsHitTesting(false)
            if let label = hint.label {
                Text(label)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Self.tagFill(hint)))
                    .fixedSize()
                    .position(x: min(max(p.x + 16, 40), size.width - 40), y: min(max(p.y + 18, 12), size.height - 12))
                    .allowsHitTesting(false)
                    .accessibilityLabel("Snapped: \(label)")
                    .playtestControl("Snap hint", detail: label)
            }
        }
    }

    /// Dark for a point, the axis's own colour along an axis, both deep
    /// enough for white words in light and dark.
    private static func tagFill(_ hint: ModelerInference) -> Color {
        switch hint.guide {
        case .axis(let a)? where hint.kind == .grid || hint.kind == .onFace:
            Color(nsColor: (ModelerSceneNSView.axisColours[a] ?? .black).blended(withFraction: 0.25, of: .black) ?? .black)
        case .parallel?, .perpendicular?:
            Color(nsColor: ModelerSceneNSView.edgeGuide.blended(withFraction: 0.25, of: .black) ?? .black)
        default:
            Color.black.opacity(0.78)
        }
    }

    private var toolBar: some View {
        HStack(spacing: 6) {
            ForEach(ModelerTool.allCases, id: \.self) { tool in
                Button {
                    controller.setTool(tool)
                } label: {
                    Image(systemName: tool.symbol).font(.system(size: 15, weight: .medium))
                }
                .buttonStyle(.tool(isActive: controller.session.tool == tool, in: toolNamespace))
                .toolTip(tool.title, key: tool.keyName, fallback: tool.help)
                .accessibilityLabel(tool.title)
                .playtestControl(tool.title, detail: "Modeler tool bar")
            }
            Divider().frame(height: 18).padding(.horizontal, 4)
            Button("Done") { editorState.closeModeler() }
                .buttonStyle(.activeProminent)
                .help("Back to the picture (\u{238B})")
                .playtestControl("Done", detail: "Modeler tool bar")
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .glassEffect(.regular, in: .capsule)
        .contentShape(.capsule)
    }
}

/// The small mark where a point being drawn snapped, in the redline red,
/// shaped by what it landed on.
struct ModelerHintMark: View {
    let kind: ModelerInference.Kind

    var body: some View {
        let red = Color(nsColor: ModelerSceneNSView.redline)
        Group {
            switch kind {
            case .endpoint:
                Circle().fill(red).frame(width: 9, height: 9)
                    .overlay(Circle().stroke(.white, lineWidth: 1.5))
            case .midpoint:
                Rectangle().fill(red).frame(width: 8, height: 8).rotationEffect(.degrees(45))
                    .overlay(Rectangle().stroke(.white, lineWidth: 1.2).frame(width: 8, height: 8).rotationEffect(.degrees(45)))
            case .center:
                ZStack {
                    Circle().stroke(red, lineWidth: 2).frame(width: 11, height: 11)
                    Circle().fill(red).frame(width: 3, height: 3)
                }
            case .onEdge:
                Rectangle().fill(red).frame(width: 7, height: 7)
                    .overlay(Rectangle().stroke(.white, lineWidth: 1))
            case .onFace:
                Rectangle().stroke(red, lineWidth: 1.5).frame(width: 8, height: 8)
            case .grid:
                Circle().fill(red).frame(width: 6, height: 6)
            case .guideCrossing:
                ZStack {
                    Rectangle().fill(.white).frame(width: 3.5, height: 13)
                    Rectangle().fill(.white).frame(width: 13, height: 3.5)
                    Rectangle().fill(red).frame(width: 2, height: 12)
                    Rectangle().fill(red).frame(width: 12, height: 2)
                }
                .rotationEffect(.degrees(45))
            case .guideEdge:
                Rectangle().fill(red).frame(width: 7, height: 7)
                    .overlay(Rectangle().stroke(.white, lineWidth: 1))
                    .rotationEffect(.degrees(45))
            case .guidePoint:
                ZStack {
                    Rectangle().fill(.white).frame(width: 3.5, height: 13)
                    Rectangle().fill(.white).frame(width: 13, height: 3.5)
                    Rectangle().fill(red).frame(width: 2, height: 12)
                    Rectangle().fill(red).frame(width: 12, height: 2)
                }
            case .onGuide:
                Circle().stroke(red, lineWidth: 1.5).frame(width: 8, height: 8)
            }
        }
        .shadow(color: .black.opacity(0.35), radius: 1)
    }
}

/// Save View…: the name a view is kept under, for this model.
struct SaveModelerViewDialog: View {
    let controller: ModelerController
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Save View").font(.headline)
            Form {
                TextField("Name", text: $name)
                    .focused($nameFocused)
                    .playtestField("View name")
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { close() }
                    .keyboardShortcut(.cancelAction)
                    .playtestControl("Cancel", detail: "Save View")
                Button("Save") {
                    controller.saveView(named: name)
                    close()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .playtestControl("Save", detail: "Save View")
            }
        }
        .padding(20)
        .frame(width: 300)
        .onAppear {
            name = controller.suggestedViewName
            nameFocused = true
        }
    }

    private func close() {
        controller.isNamingView = false
        dismiss()
    }
}
