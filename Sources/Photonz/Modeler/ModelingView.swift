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
        .overlay(alignment: .bottom) {
            VStack(spacing: 10) {
                if let notice = controller.notice {
                    Text(notice)
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .glassEffect(.regular, in: .capsule)
                        .transition(.opacity)
                        .playtestControl("Modeler notice", detail: notice)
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

    /// One viewport: its 3D picture, the size being drawn and the snap hint
    /// where the pointer is, and its own header.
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
                ModelerPickMarks(controller: controller, pane: pane, size: geo.size)
                SculptBrushReadout(sculpting: controller.sculpting, pane: pane, view: geo.size)
                if !four || (controller.pointerPane ?? controller.activePane) == pane {
                    hint(in: geo.size, pane: pane)
                    readout(in: geo.size, pane: pane)
                }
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

    @ViewBuilder
    private func readout(in size: CGSize, pane: Int) -> some View {
        let _ = controller.revision
        let sizing = controller.sizingReadout
        if let words = sizing?.words ?? controller.session.readout,
           let anchor = sizing?.at ?? controller.session.readoutAnchor,
           let p = controller.project(anchor, pane: pane, in: size) {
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
        if let hint = controller.session.inference, let p = controller.project(hint.point, pane: pane, in: size),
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
        case .parallel?, .perpendicular?, .faceNormal?:
            Color(nsColor: ModelerSceneNSView.edgeGuide.blended(withFraction: 0.25, of: .black) ?? .black)
        default:
            Color.black.opacity(0.78)
        }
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

    /// Balls, every brush in one button and the four last used, Select first
    /// (`modeler.html`, "Every brush in one click").
    @ViewBuilder private var sculptTools: some View {
        Button { controller.setTool(.select) } label: {
            Image(systemName: ModelerTool.select.symbol).font(.system(size: 15, weight: .medium))
        }
        .buttonStyle(.tool(isActive: false, in: toolNamespace))
        .toolTip(ModelerTool.select.title, key: ModelerTool.select.keyName, detail: "Back to the modelling tools",
                 fallback: ModelerTool.select.help)
        .accessibilityLabel(ModelerTool.select.title)
        .playtestControl(ModelerTool.select.title, detail: "Modeler tool bar")
        Divider().frame(height: 18).padding(.horizontal, 4)
        SculptToolButton(tool: .balls, sculpting: controller.sculpting, namespace: toolNamespace)
        Divider().frame(height: 18).padding(.horizontal, 4)
        SculptBrushesButton(sculpting: controller.sculpting)
        // By place, not by brush: a new brush in a spot is the same button.
        ForEach(Array(controller.sculpting.desk.spots.enumerated()), id: \.offset) { _, tool in
            SculptToolButton(tool: tool, sculpting: controller.sculpting, namespace: toolNamespace)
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

/// `ModelerCageDotsCanvas` in an AppKit view of its own. Apart from the marks
/// over them, so dragging a point of a big cage does not draw thousands of
/// dots that have not moved again for every frame: that alone took half the
/// main thread's time on a 5,000 face cage. As one more SwiftUI canvas it was
/// not enough: SwiftUI put both canvases in one layer, and painted every dot
/// again whenever a mark moved.
struct ModelerCageDots: NSViewRepresentable, Equatable {
    let canvas: ModelerCageDotsCanvas

    final class Host: NSHostingView<ModelerCageDotsCanvas> {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Host {
        let host = Host(rootView: canvas)
        host.sizingOptions = []
        host.setAccessibilityElement(false)
        return host
    }

    func updateNSView(_ host: Host, context: Context) {
        if host.rootView != canvas { host.rootView = canvas }
    }
}

/// The dots on a cage's points in point mode, small and dark ringed in white.
/// The picked points are left to the marks, which follow the drag.
struct ModelerCageDotsCanvas: View, Equatable {
    let points: [ModelerCagePoint]
    let picked: ModelerCagePick?
    let camera: ModelerCamera
    let size: CGSize

    var body: some View {
        Canvas { ctx, _ in
            for point in points where picked?.cage != point.cage || picked?.points.contains(point.point) != true {
                guard let c = camera.project(point.at, in: size) else { continue }
                let r = CGRect(x: c.x - 3, y: c.y - 3, width: 6, height: 6)
                var layer = ctx
                if point.hidden { layer.opacity = 0.3 }
                layer.fill(Path(ellipseIn: r), with: .color(.black.opacity(0.8)))
                layer.stroke(Path(ellipseIn: r), with: .color(.white.opacity(0.9)), lineWidth: 1)
            }
        }
    }
}

/// What Select has picked, drawn over the model the way `modeler.html` draws
/// a picked edge: in the accent, 3 points wide, a white dot ringed in the
/// accent at each end. A picked point is the same dot, larger. In a pick mode
/// what a click would pick is drawn fainter on the pointer's way, and in
/// point mode every corner the camera sees is a small dot.
struct ModelerPickMarks: View {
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

    let controller: ModelerController
    let pane: Int
    let size: CGSize

    var body: some View {
        let _ = controller.revision
        let _ = controller.cameraRevision
        let session = controller.session
        let camera = controller.camera(of: pane)
        let corners = session.pickMode == .vertex && session.tool == .select
            ? controller.visibleCorners(pane: pane, size: size) : []
        // While Move, Rotate or Scale is under way the picks ride along.
        // On a softened body the lines a round is drawn with, never the
        // sharp corner it replaced (`ModelerPickMarks`).
        let marks = session.pickMarks()
        let hover = session.hoverMarks()
        let pickedText = controller.sculpting.pickedText ?? session.cagePick?.countText ?? session.skinPick?.countText ?? ModelerPickFacts.countText(session.picks)
        // A smooth object's cage: its pick (riding along while it is
        // dragged), the part a press would take, its creases, the points in
        // point mode, and a loop cut's new ring.
        let shown = session.preview ?? session.body
        let cageMarks = session.cagePick.map { $0.marks(in: shown) }
        let cageHover = session.hoverCage.flatMap { hit -> (edges: [[Vec3]], outlines: [[Vec3]], points: [Vec3])? in
            guard session.tool == .select, session.cagePick?.contains(hit.part) != true || session.cagePick?.cage != hit.cage
            else { return nil }
            return ModelerCagePick.applying([hit.part], cage: hit.cage, to: nil, .replace)?.marks(in: session.body)
        }
        // Picked curves and surfaces, and what a press would take of them.
        let skinMarks = session.skinMarks
        let creases = shown.cageCreases()
        let cagePicker = session.cagePicker
        let skinPicker = session.skinPicker
        let cagePoints = session.pickMode == .vertex && session.tool == .select ? controller.cagePoints(pane: pane) : []
        let loopCut = session.cageLoopCutPreview
        // Behind a face (unless the view sees through) a pick is drawn
        // faint, so a hidden corner never reads as a point on the face in
        // front of it.
        let through = controller.view.panes.indices.contains(pane) && controller.view.panes[pane].display.picksThroughFaces
        let eye = camera.eye
        let picker = session.picker
        let hidden: (Vec3) -> Bool = {
            through ? false : picker.isHidden($0, from: eye) || cagePicker.isHidden($0, from: eye) || skinPicker.isHidden($0, from: eye)
        }
        let box = controller.pickBox.flatMap { $0.pane == pane ? $0 : nil }
        let slice = controller.sculpting.cutting.flatMap { $0.pane == pane ? $0 : nil }
        // Divide's points: the ones it left, and the ones it would leave.
        let divisions = session.body.liveDivisions
        let dividing = session.divisionPreview
        Canvas { ctx, _ in
            let accent = GraphicsContext.Shading.color(.accentColor)
            // A slice being drawn: what goes washed red, the line white on a
            // dark edge.
            if let slice { Self.draw(slice, in: size, ctx) }
            // Select's box, under everything it picks so the picks and the
            // pointer's hint read on top: the canvas's rubber band (a blue
            // line on a white one, washed faintly blue), unbroken left to
            // right where it takes what is wholly inside, dashed right to
            // left where it takes what it touches, as SketchUp draws it.
            if let box {
                let rect = CGRect(x: min(box.from.x, box.to.x), y: min(box.from.y, box.to.y),
                                  width: abs(box.to.x - box.from.x), height: abs(box.to.y - box.from.y))
                let band = Path(rect.insetBy(dx: 0.5, dy: 0.5))
                let crossing = ModelerBoxPick(from: box.from, to: box.to) == .crossing
                ctx.fill(band, with: .color(Color(nsColor: .systemBlue).opacity(0.14)))
                ctx.stroke(band, with: .color(.white), lineWidth: 1)
                ctx.stroke(band, with: .color(Color(nsColor: .systemBlue).opacity(0.9)),
                           style: StrokeStyle(lineWidth: 1, dash: crossing ? [4, 4] : []))
            }
            func path(_ run: [Vec3]) -> Path? {
                let pts = run.compactMap { camera.project($0, in: size) }
                guard pts.count == run.count, pts.count > 1 else { return nil }
                var p = Path()
                p.addLines(pts)
                return p
            }
            func dot(_ at: Vec3, radius: CGFloat) {
                guard let c = camera.project(at, in: size) else { return }
                let r = CGRect(x: c.x - radius, y: c.y - radius, width: radius * 2, height: radius * 2)
                var layer = ctx
                if hidden(at) { layer.opacity = 0.3 }
                layer.fill(Path(ellipseIn: r), with: .color(.white))
                layer.stroke(Path(ellipseIn: r), with: accent, lineWidth: 1.6)
            }
            // Every corner seen, in point mode: small, dark ringed in white
            // so it reads on a pale face and the dark ground alike.
            for corner in corners {
                let r = CGRect(x: corner.at.x - 3, y: corner.at.y - 3, width: 6, height: 6)
                ctx.fill(Path(ellipseIn: r), with: .color(.black.opacity(0.8)))
                ctx.stroke(Path(ellipseIn: r), with: .color(.white.opacity(0.9)), lineWidth: 1)
            }
            if let hover {
                for run in hover.outlines { if let p = path(run) { ctx.stroke(p, with: .color(.accentColor.opacity(0.55)), lineWidth: 1.5) } }
                for run in hover.edges { if let p = path(run) { ctx.stroke(p, with: .color(.accentColor.opacity(0.55)), style: StrokeStyle(lineWidth: 3, lineCap: .round)) } }
                for v in hover.points {
                    guard let c = camera.project(v, in: size) else { continue }
                    let r = CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10)
                    ctx.stroke(Path(ellipseIn: r), with: .color(.accentColor.opacity(0.8)), lineWidth: 1.5)
                }
            }
            // Each edge in short pieces: a piece behind a face is faint, so a
            // loop round the back of a solid never reads as one over its top.
            for run in marks.edges {
                for (piece, behind) in controller.pieces(of: run, pane: pane, hidden: hidden) {
                    guard let p = path(piece) else { continue }
                    var layer = ctx
                    if behind { layer.opacity = 0.3 }
                    layer.stroke(p, with: accent, style: StrokeStyle(lineWidth: 3, lineCap: behind ? .butt : .round))
                }
            }
            for run in marks.edges {
                if let a = run.first { dot(a, radius: 3.5) }
                if let b = run.last { dot(b, radius: 3.5) }
            }
            for v in marks.points { dot(v, radius: 4.5) }
            // Creases on the cage: pink, wider the sharper, fainter behind.
            let pink = Color(nsColor: .systemPink)
            for crease in creases.edges {
                guard let p = path(crease.run) else { continue }
                var layer = ctx
                if hidden((crease.run[0] + crease.run[1]) * 0.5) { layer.opacity = 0.3 }
                layer.stroke(p, with: .color(pink), style: StrokeStyle(lineWidth: 1.5 + 2 * crease.weight, lineCap: .round))
            }
            for crease in creases.points {
                guard let c = camera.project(crease.at, in: size) else { continue }
                let r = CGRect(x: c.x - 4, y: c.y - 4, width: 8, height: 8)
                ctx.stroke(Path(ellipseIn: r), with: .color(pink), lineWidth: 1.5 + 1.5 * crease.weight)
            }
            if let cageHover {
                for run in cageHover.outlines {
                    if let p = path(run) {
                        ctx.fill(p, with: .color(.accentColor.opacity(0.12)))
                        ctx.stroke(p, with: .color(.accentColor.opacity(0.55)), lineWidth: 1.5)
                    }
                }
                for run in cageHover.edges { if let p = path(run) { ctx.stroke(p, with: .color(.accentColor.opacity(0.55)), style: StrokeStyle(lineWidth: 3, lineCap: .round)) } }
                for v in cageHover.points {
                    guard let c = camera.project(v, in: size) else { continue }
                    let r = CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10)
                    ctx.stroke(Path(ellipseIn: r), with: .color(.accentColor.opacity(0.8)), lineWidth: 1.5)
                }
            }
            if let cageMarks {
                // A picked face is washed in the accent and outlined; its
                // corners are not dotted, so a face reads as a face.
                for run in cageMarks.outlines {
                    guard let p = path(run) else { continue }
                    var layer = ctx
                    if hidden(run.reduce(Vec3.zero, +) * (1 / Double(max(run.count, 1)))) { layer.opacity = 0.35 }
                    layer.fill(p, with: .color(.accentColor.opacity(0.28)))
                    layer.stroke(p, with: accent, style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
                }
                for run in cageMarks.edges {
                    guard let p = path(run) else { continue }
                    var layer = ctx
                    if hidden((run[0] + run[1]) * 0.5) { layer.opacity = 0.3 }
                    layer.stroke(p, with: accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                }
                for run in cageMarks.edges {
                    if let a = run.first { dot(a, radius: 3.5) }
                    if let b = run.last { dot(b, radius: 3.5) }
                }
                for v in cageMarks.points { dot(v, radius: 4.5) }
            }
            for run in skinMarks.hover {
                if let p = path(run) { ctx.stroke(p, with: .color(.accentColor.opacity(0.55)), style: StrokeStyle(lineWidth: 3, lineCap: .round)) }
            }
            for run in skinMarks.picked {
                for (piece, behind) in controller.pieces(of: run, pane: pane, hidden: hidden) {
                    guard let p = path(piece) else { continue }
                    var layer = ctx
                    if behind { layer.opacity = 0.3 }
                    layer.stroke(p, with: accent, style: StrokeStyle(lineWidth: 3, lineCap: behind ? .butt : .round, lineJoin: .round))
                }
            }
            for v in skinMarks.points { dot(v, radius: 3.5) }
            if let v = skinMarks.hot, let c = camera.project(v, in: size) {
                let r = CGRect(x: c.x - 5.5, y: c.y - 5.5, width: 11, height: 11)
                ctx.fill(Path(ellipseIn: r), with: skinMarks.hotPicked ? accent : .color(.white))
                ctx.stroke(Path(ellipseIn: r), with: skinMarks.hotPicked ? .color(.white) : accent, lineWidth: 2)
            }
            for run in loopCut {
                if let p = path(run) {
                    ctx.stroke(p, with: .color(Color(nsColor: ModelerSceneNSView.redline)),
                               style: StrokeStyle(lineWidth: 2, lineCap: .round))
                }
            }
            // Divide's points, over the picks (the edge being divided is
            // usually the picked one): small and dark ringed in white where they
            // were left, the redline red while a divide is under way.
            for p in divisions {
                guard let c = camera.project(p, in: size) else { continue }
                let r = CGRect(x: c.x - 3.5, y: c.y - 3.5, width: 7, height: 7)
                var layer = ctx
                if hidden(p) { layer.opacity = 0.3 }
                layer.fill(Path(ellipseIn: r), with: .color(.black.opacity(0.8)))
                layer.stroke(Path(ellipseIn: r), with: .color(.white.opacity(0.9)), lineWidth: 1)
            }
            for p in dividing {
                guard let c = camera.project(p, in: size) else { continue }
                let r = CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10)
                ctx.fill(Path(ellipseIn: r), with: .color(Color(nsColor: ModelerSceneNSView.redline)))
                ctx.stroke(Path(ellipseIn: r), with: .color(.white), lineWidth: 1.5)
            }
        }
        .background {
            if !cagePoints.isEmpty {
                ModelerCageDots(canvas: ModelerCageDotsCanvas(points: cagePoints, picked: session.cagePick,
                                                              camera: camera, size: size))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .playtestControl("Picked", detail: pickedText)
    }

    /// A run cut into pieces about a twelfth of each segment long, joined into
    /// stretches that are all in front of the faces or all behind them.
    static func pieces(_ run: [Vec3], hidden: (Vec3) -> Bool) -> [([Vec3], Bool)] {
        var points: [Vec3] = []
        for (a, b) in zip(run, run.dropFirst()) {
            for i in 0..<12 { points.append(a + (b - a) * (Double(i) / 12)) }
        }
        if let last = run.last { points.append(last) }
        var out: [([Vec3], Bool)] = []
        for (a, b) in zip(points, points.dropFirst()) {
            let behind = hidden((a + b) * 0.5)
            if let last = out.last, last.1 == behind {
                out[out.count - 1].0.append(b)
            } else {
                out.append(([a, b], behind))
            }
        }
        return out
    }
}
