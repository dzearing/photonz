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
    let controller: ModelerController
    @Namespace private var toolNamespace

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                ModelerSceneRepresentable(controller: controller, editor: editorState)
                readout(in: geo.size)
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
    }

    /// The modelled layer's body as the document has it now.
    private var bodyRef: ModelRef? {
        controller.layerID.flatMap { editorState.document?.layer(id: $0)?.model?.modeled?.body }
    }

    @ViewBuilder
    private func readout(in size: CGSize) -> some View {
        let _ = controller.revision
        if let words = controller.session.readout, let anchor = controller.session.readoutAnchor,
           let p = controller.session.camera.project(anchor, in: size) {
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
