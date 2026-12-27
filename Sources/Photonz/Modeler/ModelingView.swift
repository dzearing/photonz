import AppKit
import PhotonzCore
import SwiftUI

// MARK: - The modelling view
//
// Layer > New 3D Layer (`next-modeler`) puts this in place of the canvas: one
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

    init(controller: ModelerController) {
        self.controller = controller
        // Hidden from the very first frame when stepping in from a picture's
        // bar: set in onAppear, the tools flashed for one frame on top of the
        // picture's (modeler-door-walk, 2026-12-15).
        let arriving = controller.editor?.modelerBarArrival
        _barWidth = State(initialValue: arriving)
        _barToolsShown = State(initialValue: arriving == nil)
    }
    /// Stepping in from a picture: the width the bar's glass starts at (the
    /// picture's bar), reshaping to its own; nil once it has (`ModelerDoor`).
    @State private var barWidth: CGFloat?
    /// The tools themselves, which arrive once the picture's have gone.
    @State private var barToolsShown = true
    /// The bar's own width, measured, for the glass to reshape to.
    @State private var barNaturalWidth: CGFloat = 0
    @State private var barArrivalPending = false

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
        // Options with nowhere clear to float stand in a strip over the view.
        .padding(.top, showsStrip ? ModelerOptionsPlace.stripHeight : 0)
        .overlay(alignment: .topLeading) { ModelerToolOptions(controller: controller) }
        .overlay(alignment: .bottom) {
            VStack(spacing: 10) {
                if let notice = controller.words {
                    Text(notice)
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .glassEffect(.regular, in: .capsule)
                        .transition(.opacity)
                        .playtestControl("Modeler notice", detail: notice)
                        // Over the options when they stand over the bar.
                        .padding(.bottom, floatsOverBar ? ModelerToolOptions.height + 10 : 0)
                }
                // An empty model's ways to begin, by the tools, never over
                // the ground a person draws on.
                if controller.showsStarts {
                    ModelerStartPanel(controller: controller).transition(.opacity)
                }
                // While the balls under the clay can still be changed.
                if controller.sculpting.canGoBackToBalls {
                    SculptBackToBalls(sculpting: controller.sculpting).transition(.opacity)
                }
                toolBar
            }
            .padding(.bottom, Self.barFoot)
            .animation(.easeOut(duration: 0.18), value: controller.sculpting.canGoBackToBalls)
            .animation(.easeOut(duration: 0.18), value: controller.words)
            .animation(.easeOut(duration: 0.18), value: controller.showsStarts)
        }
        // An undo or redo from the menu changes the document under the view.
        .onChange(of: bodyRef) { _, _ in controller.syncFromDocument() }
        // An undo of a guide laid or deleted changes no body.
        .onChange(of: documentGuides) { _, _ in controller.syncFromDocument() }
        // Nor does a part hidden, grouped, moved or renamed (`ModelerParts`).
        .onChange(of: documentParts) { _, _ in controller.syncFromDocument() }
        // Nor does a blueprint added, moved or taken away, by hand, undo or agent.
        .onChange(of: editorState.document?.blueprints ?? []) { _, _ in controller.blueprintsChanged() }
        // View ▸ Standard Views ▸ Save View…: a name is typed, so a sheet
        // asks for it (`pages/modeler.html`).
        .sheet(isPresented: Binding(get: { controller.isNamingView }, set: { controller.isNamingView = $0 })) {
            SaveModelerViewDialog(controller: controller)
        }
    }

    /// One viewport: its 3D picture and its own header.
    private func viewport(_ pane: Int, four: Bool) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                // The ground's colour, what shows for the moment before the
                // 3D view has drawn (`ModelerSceneNSView.revealOnceDrawn`).
                Color(white: colorScheme == .dark ? 0.13 : 0.93)
                ModelerSceneRepresentable(controller: controller, editor: editorState, pane: pane)
                if controller.view.panes.indices.contains(pane), controller.view.panes[pane].display.isTraced {
                    ModelerRenderedView(controller: controller, pane: pane, size: geo.size)
                }
                // Everything drawn over the model at a point of it is drawn by
                // the scene (`ModelerStageOver.swift`), never here.
                ModelerSliceLine(sculpting: controller.sculpting, pane: pane, size: geo.size)
                ModelerMarkNames(controller: controller, pane: pane, size: geo.size, four: four)
                SculptBrushReadout(sculpting: controller.sculpting, pane: pane, view: geo.size)
            }
        }
        .overlay(alignment: .topTrailing) {
            // The view cube: the viewport's one permanent way to move
            // around, clear of the header (`pages/modeler.html`).
            ModelerViewCubeOverlay(controller: controller, pane: pane, compact: four)
                .padding(.top, ModelerViewportHeader.height + (four ? 6 : 10))
                .padding(.trailing, four ? 8 : 12)
        }
        .overlay(alignment: .topLeading) {
            // The first time the view opens, the card naming orbit, pan and
            // zoom, in the active viewport only.
            if controller.showsNavigationCard, pane == controller.activePane {
                ModelerNavigationCard(controller: controller)
                    .padding(.top, ModelerViewportHeader.height + 10)
                    .padding(.leading, 12)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: controller.showsNavigationCard)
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

    /// The modelled layer's parts as the document has them now.
    private var documentParts: [ModelerPart]? {
        controller.layerID.flatMap { editorState.document?.layer(id: $0)?.model?.modeled?.parts }
    }

    /// The modelled layer's guides as the document has them now.
    private var documentGuides: [ModelerGuide]? {
        controller.layerID.flatMap { editorState.document?.layer(id: $0)?.model?.modeled?.guides }
    }

    /// The modelled layer's body as the document has it now.
    private var bodyRef: ModelRef? {
        controller.layerID.flatMap { editorState.document?.layer(id: $0)?.model?.modeled?.body }
    }

    /// A tool's tip's second line, ending with how to move around until
    /// orbit, pan and zoom have each been used once.
    private func toolDetail(_ tool: ModelerTool) -> String? {
        let lines = [tool.detail, controller.navigation.reminder].compactMap { $0 }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    private var toolBar: some View {
        HStack(spacing: 6) {
            if controller.session.tool == .sculpt {
                sculptTools
            } else {
                modelTools
            }
            Divider().frame(height: 18).padding(.horizontal, 4)
            Button("Done") { editorState.closeModeler() }
                .buttonStyle(.activeProminent)
                .help("Back to the picture (\u{238B})")
                .playtestControl("Done", detail: "Modeler tool bar")
        }
        .padding(.horizontal, 12)
        .fixedSize()
        .opacity(barToolsShown ? 1 : 0)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width in
            let was = barNaturalWidth
            barNaturalWidth = width
            if barArrivalPending, barWidth != nil, editorState.pictureBarFaded {
                withAnimation(.spring(duration: 0.3, bounce: 0)) { barWidth = width }
            } else if was > 0, abs(was - width) > 1, barWidth == nil {
                swapTools(from: was, to: width)
            }
        }
        // The picture's bar height, so stepping in and out never moves the
        // bar's line (`EditorChromeLayout.ToolBarSpacing`).
        .frame(width: barWidth, height: Self.barHeight)
        .glassEffect(.regular, in: .capsule)
        .contentShape(.capsule)
        .onAppear { arriveFromThePictureBar() }
    }

    /// The sculpting tools in place of the modelling ones, or back: the
    /// glass goes from one bar's width to the other's and the new tools fade
    /// in on it, as they do coming in from a picture.
    private func swapTools(from: CGFloat, to: CGFloat) {
        barWidth = from
        barToolsShown = false
        Task { @MainActor in
            withAnimation(.spring(duration: 0.3, bounce: 0)) { barWidth = to }
            withAnimation(.linear(duration: 0.12).delay(0.08)) { barToolsShown = true }
            try? await Task.sleep(for: .milliseconds(340))
            barWidth = nil
        }
    }

    /// What is done to clay by name, then Symmetry and every other brush; for
    /// a skeleton its balls and what makes clay of them (`modeler.html`, "Clay
    /// you can push and pull").
    @ViewBuilder private var sculptTools: some View {
        let sculpting = controller.sculpting
        if sculpting.isDrawingBalls {
            Button { controller.setTool(.select) } label: {
                Image(systemName: ModelerTool.select.symbol).font(.system(size: 15, weight: .medium))
            }
            .buttonStyle(.tool(isActive: false, in: toolNamespace))
            .toolTip(ModelerTool.select.title, key: ModelerTool.select.keyName, detail: "Back to the modelling tools",
                     fallback: ModelerTool.select.help)
            .accessibilityLabel(ModelerTool.select.title)
            .playtestControl(ModelerTool.select.title, detail: "Modeler tool bar")
            Divider().frame(height: 18).padding(.horizontal, 4)
            SculptToolButton(tool: .balls, sculpting: sculpting)
            SculptSymmetryButton(sculpting: sculpting)
            Divider().frame(height: 18).padding(.horizontal, 4)
            SculptIntoClayButton(sculpting: sculpting)
        } else {
            ForEach(SculptTool.bar, id: \.self) { SculptToolButton(tool: $0, sculpting: sculpting) }
            Divider().frame(height: 18).padding(.horizontal, 4)
            SculptSymmetryButton(sculpting: sculpting)
            SculptBrushesButton(sculpting: sculpting)
        }
    }

    private var modelTools: some View {
        ForEach(ModelerTool.allCases.filter(\.inToolBar), id: \.self) { tool in
            Button {
                controller.setTool(tool)
            } label: {
                Image(systemName: tool.symbol).font(.system(size: 15, weight: .medium))
            }
            .buttonStyle(.tool(isActive: controller.session.tool == tool, in: toolNamespace))
            // Until each of orbit, pan and zoom has been used once, every
            // tool's tip ends by naming them.
            .toolTip(tool.title, key: tool.keyName, detail: toolDetail(tool), fallback: tool.help)
            .accessibilityLabel(tool.title)
            .playtestControl(tool.title, detail: "Modeler tool bar")
        }
    }

    private var showsStrip: Bool { !controller.session.options.isEmpty && controller.optionsPlace == .strip }
    private var floatsOverBar: Bool { !controller.session.options.isEmpty && controller.optionsPlace == .overBar }

    /// The bar's air under it.
    static let barFoot: CGFloat = 16
    static var barHeight: CGFloat { max(Experiments.shared.toolBar.height, 38) }

    /// Stepping in from a picture whose bar was up: the glass starts at that
    /// bar's width with no tools on it, reshapes to this bar's own, and the
    /// modelling tools fade in once the picture's have faded out above it.
    /// Never both sets at once and never no bar (`ModelerDoor`; measured by
    /// `modeler-door-walk`).
    private func arriveFromThePictureBar() {
        guard let from = editorState.modelerBarArrival, from > 0 else { return }
        editorState.modelerBarArrival = nil
        barWidth = from
        barToolsShown = false
        barArrivalPending = true
        // Begun only once the view has drawn: opening the modelling view
        // holds the main thread for a moment, and a swap timed from the click
        // was over before its first frame (the picture's bar gone, an empty
        // capsule for 100ms; modeler-door-walk, 2026-12-15). Until then the
        // picture's bar stays up in front, so there is always a bar.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(40))
            barArrivalPending = false
            reshapeBar(to: barNaturalWidth)
        }
    }

    private func reshapeBar(to width: CGFloat) {
        let swap = ModelerDoor.Swap.self
        editorState.pictureBarFaded = true
        if width > 0 { withAnimation(.spring(duration: swap.reshape, bounce: 0)) { barWidth = width } }
        withAnimation(.linear(duration: swap.fadeIn).delay(swap.fadeInDelay)) { barToolsShown = true }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(swap.total + 0.04))
            editorState.pictureBarLeaving = false
            try? await Task.sleep(for: .seconds(max(0, swap.reshape - swap.total)))
            barWidth = nil
        }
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
            case .division:
                // A tick across the edge: a point Divide left.
                ZStack {
                    Circle().fill(.white).frame(width: 10, height: 10)
                    Circle().stroke(red, lineWidth: 2).frame(width: 8, height: 8)
                    Circle().fill(red).frame(width: 3, height: 3)
                }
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

/// The line of a slice being drawn over a sculpt, where the pointer went: in
/// the view's own points, and the view stands still while it is drawn.
struct ModelerSliceLine: View {
    let sculpting: ModelerSculpting
    let pane: Int
    let size: CGSize

    var body: some View {
        let slice = sculpting.cutting.flatMap { $0.pane == pane ? $0 : nil }
        Canvas { ctx, _ in
            // What goes washed red, the line white on a dark edge.
            if let slice { Self.draw(slice, in: size, ctx) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private static func draw(_ slice: ModelerSculpting.Cutting, in size: CGSize, _ ctx: GraphicsContext) {
        func outline(_ points: [CGPoint], closed: Bool) -> Path {
            Path { p in
                p.addLines(points)
                if closed { p.closeSubpath() }
            }
        }
        let closed = slice.drag.closed
        if slice.drag.isCut {
            var gone = outline(slice.drag.shade(left: slice.takesLeft), closed: true)
            // Outside a lasso: the view less what is circled.
            if closed && !slice.takesLeft { gone.addRect(CGRect(origin: .zero, size: size)) }
            ctx.fill(gone, with: .color(Color(nsColor: .systemRed).opacity(0.26)), style: FillStyle(eoFill: closed))
        }
        let line = outline(slice.drag.isCut ? slice.drag.stroke : slice.drag.points, closed: closed && slice.drag.isCut)
        ctx.stroke(line, with: .color(.black.opacity(0.45)), style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
        ctx.stroke(line, with: .color(.white), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
    }
}

/// What the scene draws over the model, named: for VoiceOver, which cannot
/// read a picture, and for a walk. Placed once the camera rests, since the
/// place matters to neither while it moves.
struct ModelerMarkNames: View {
    let controller: ModelerController
    let pane: Int
    let size: CGSize
    let four: Bool

    var body: some View {
        let _ = controller.revision
        let _ = controller.cameraRests
        let session = controller.session
        let camera = controller.camera(of: pane)
        let picked = controller.sculpting.pickedText ?? session.cagePick?.countText ?? session.skinPick?.countText
            ?? ModelerPickFacts.countText(session.picks, parts: session.pickedParts, in: session.picker, mode: session.pickMode)
        ZStack(alignment: .topLeading) {
            Color.clear
                .accessibilityHidden(true)
                .playtestControl("Picked", detail: picked)
            if !four || (controller.pointerPane ?? controller.activePane) == pane {
                if let (words, at) = controller.sizeShown, let p = camera.project(at, in: size) {
                    name("Size", "Size \(words)", words, CGPoint(x: p.x + 14, y: p.y - 16))
                }
                if let hint = session.inference, let label = hint.label, let p = camera.project(hint.point, in: size),
                   CGRect(origin: .zero, size: size).contains(p) {
                    name("Snap hint", "Snapped: \(label)", label, CGPoint(x: p.x + 16, y: p.y + 18))
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func name(_ control: String, _ said: String, _ detail: String, _ at: CGPoint) -> some View {
        Color.clear
            .frame(width: 60, height: 18)
            .accessibilityElement()
            .accessibilityLabel(said)
            .playtestControl(control, detail: detail)
            .position(x: min(max(at.x, 40), size.width - 40), y: min(max(at.y, 14), size.height - 14))
    }
}
