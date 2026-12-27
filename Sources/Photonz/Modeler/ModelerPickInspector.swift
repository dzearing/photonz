import PhotonzCore
import SwiftUI

// MARK: - The panel while modelling
//
// `modeler.html`, "Properties, one panel per pick". The heading says what is
// picked in plain words (Edge, Face, Part: Left Door, Smooth body, or Model
// with nothing picked), under it the few values that matter for it, typed in
// the model's units, and two or three buttons that do what people do most to
// it, the same rows as its right-click menu. A value no typed number can
// change is plain text. What few people need (an edge's end points, a
// thickness nobody set) is folded under Details, and Finish is folded until
// one is set or it is opened. The picture layer's own sections (Opacity,
// Blending, Key It, Masked by, Corner Radius, Effects, Motion) come back with
// Done.
//
// What is said and what can be typed is worked out in PhotonzCore
// (`ModelerPickFacts`, `ModelerPickPanel`, tested); a typed value is one undo
// step (`ModelerController+Pick`).

struct ModelerPickInspector: View {
    @Environment(EditorState.self) private var editorState

    /// The sections under Layers while modelling: Properties, once there is
    /// a model to say something about.
    @MainActor static func sections(_ modeler: ModelerController) -> [InspectorSectionID] {
        [.modelerPick]
    }

    /// What the panel is about.
    private enum Subject {
        case sculpting(ModelerSculpting)
        case parts(ModelerPartFacts)
        case smooth(ModelerSmoothFacts)
        case skin(ModelerSkinFacts)
        case pick(ModelerPickFacts.Facts)
    }

    @MainActor private static func subject(_ modeler: ModelerController) -> Subject {
        if modeler.session.tool == .sculpt { return .sculpting(modeler.sculpting) }
        if let parts = modeler.partFacts { return .parts(parts) }
        if let smooth = modeler.smoothFacts { return .smooth(smooth) }
        if let skin = modeler.skinFacts { return .skin(skin) }
        return .pick(modeler.pickFacts)
    }

    @MainActor private static func hasPick(_ modeler: ModelerController) -> Bool {
        switch subject(modeler) {
        case .parts, .skin, .sculpting: true
        case .smooth(let s): s.picked != nil
        case .pick(.model): false
        case .pick: true
        }
    }

    /// Nothing picked: the model's Units section shows under its size, and
    /// on an empty model alone, so the unit can be set before drawing.
    @MainActor static func hasUnits(_ modeler: ModelerController) -> Bool { !hasPick(modeler) }

    @MainActor static func isEmpty(_ modeler: ModelerController) -> Bool {
        if case .pick(.model(let m)) = subject(modeler) { return m.isEmpty && modeler.wholeFacts == nil }
        return false
    }

    /// A face, a part or the whole model has a Finish once there is a layer
    /// to dress; an edge or a point has none.
    @MainActor static func hasFinish(_ modeler: ModelerController) -> Bool {
        guard modeler.layerID != nil else { return false }
        switch subject(modeler) {
        case .sculpting: return false
        case .parts, .smooth: return true
        case .skin(let skin): return (skin.surface ?? skin.panel) != nil
        case .pick(.face), .pick(.model): return true
        case .pick: return false
        }
    }

    /// The chip on the Properties header.
    @MainActor static func title(_ modeler: ModelerController) -> String {
        switch subject(modeler) {
        case .sculpting(let s): s.desk.tool.title
        case .parts(let parts): parts.heading.kind
        case .smooth: "Smooth body"
        case .skin(let skin): skin.title
        case .pick(.face): "Face"
        case .pick(.edge(let e)): e.isSurface ? "Face" : "Edge"
        case .pick(.vertex): "Point"
        case .pick(.several): "Picked"
        case .pick(.model): modeler.openPart == nil ? "Model" : "Part"
        }
    }

    /// The heading over the values: a part by its name.
    @MainActor static func heading(_ modeler: ModelerController) -> String {
        if case .parts(let parts) = subject(modeler) { return parts.heading.title }
        if case .sculpting(let s) = subject(modeler) { return s.isDrawingBalls ? "Ball" : s.isSlicing ? "Slice" : s.desk.tool.brush == nil ? s.desk.tool.title : "Brush" }
        if !hasPick(modeler), let open = modeler.openPartNode { return "Part: \(open.name)" }
        return title(modeler)
    }

    /// The muted name at the right of the header.
    @MainActor static func headerName(_ modeler: ModelerController) -> String? {
        switch subject(modeler) {
        case .sculpting(let s): return s.isDrawingBalls ? ballCount(s) : s.desk.tool.brush == nil && !s.isSlicing ? nil : s.desk.tool.title
        case .parts(let parts): return parts.heading.note
        case .smooth(let s): return s.picked
        case .skin(let skin): return skin.note
        case .pick(.face(let f)): return f.name
        case .pick(.edge(let e)): return e.name
        case .pick(.vertex(let v)): return v.name
        case .pick(.several(let s)): return ModelerPickFacts.countText(s)
        case .pick(.model(let m)):
            if let whole = modeler.wholeFacts { return whole.parts == 1 ? "1 part" : "\(whole.parts) parts" }
            if m.faces == 0, m.surfaces == 0, m.smooth > 0 { return "Smooth" }
            if m.faces == 0, m.surfaces > 0 { return m.surfaces == 1 ? "1 surface" : "\(m.surfaces) surfaces" }
            if m.faces == 0, m.pieces > 0 { return m.pieces == 1 ? "1 shape" : "\(m.pieces) shapes" }
            return m.faces == 1 ? "1 face" : "\(m.faces) faces"
        }
    }

    var body: some View {
        if let modeler = editorState.modeler {
            VStack(alignment: .leading, spacing: 0) {
                let lamp = ModelerLampRows.picked(modeler), sky = Self.showsSky(modeler)
                if let lamp {
                    PropertiesSubsection(id: "modelerLamp", title: "Lamp", note: nil, help: nil, isFirst: true) {
                        ModelerLampRows(controller: modeler, part: lamp.0, lamp: lamp.1)
                    }
                }
                if sky { skySections(modeler) }
                // The tool in hand's own, as they stand over the tool bar.
                let tool = !modeler.session.options.isEmpty
                if tool {
                    PropertiesSubsection(id: "modelerTool", title: modeler.session.tool.title, note: nil, help: nil, isFirst: lamp == nil && !sky) {
                        ModelerToolOptionRows(controller: modeler)
                    }
                }
                if !Self.isEmpty(modeler) {
                    PropertiesSubsection(id: "modelerPick", title: Self.heading(modeler), note: Self.headerName(modeler),
                                         help: nil, isFirst: lamp == nil && !sky && !tool) {
                        rows(modeler)
                    }
                    if case .sculpting(let s) = Self.subject(modeler), s.desk.tool == .mask {
                        PropertiesSubsection(id: "modelerMask", title: "Mask", note: s.coveredText, help: nil, isFirst: false) {
                            maskRows(s, modeler)
                        }
                    }
                    if case .sculpting(let s) = Self.subject(modeler), s.desk.tool == .regions {
                        PropertiesSubsection(id: "modelerRegions", title: "Regions", note: nil, help: nil, isFirst: false) {
                            regionRows(s)
                        }
                    }
                    if case .sculpting(let s) = Self.subject(modeler), !s.isDrawingBalls {
                        PropertiesSubsection(id: "modelerSculpt", title: "Sculpt", note: Self.triangles(s), help: nil, isFirst: false) {
                            sculptRows(s, modeler)
                        }
                    }
                    if hasDetails(modeler) {
                        PropertiesFold(title: "Details", isOpen: $detailsOpen) { details(modeler) }
                    }
                }
                if Self.hasFinish(modeler), !Self.isEmpty(modeler) {
                    if ModelerFinishInspector.isSet(modeler) {
                        PropertiesSubsection(id: "modelerFinish", title: "Finish", note: ModelerFinishInspector.scopeNote(modeler),
                                             help: nil, isFirst: false) {
                            ModelerFinishInspector()
                        }
                    } else {
                        PropertiesFold(title: "Finish", note: ModelerFinishInspector.scopeNote(modeler, folded: !finishOpen),
                                       isOpen: $finishOpen) { ModelerFinishInspector() }
                    }
                }
                if Self.hasUnits(modeler) {
                    PropertiesSubsection(id: "modelerUnits", title: "Units", note: nil, help: nil,
                                         isFirst: Self.isEmpty(modeler) && !tool) {
                        unitRows(modeler.view.units)
                    }
                }
            }
            .padding(.bottom, 4)
        }
    }

    /// Nothing picked, with a model to light: the sun and sky it stands in.
    @MainActor static func showsSky(_ modeler: ModelerController) -> Bool {
        modeler.layerID != nil && modeler.openPart == nil && !hasPick(modeler) && !isEmpty(modeler)
    }

    /// Sun and Sky, one switch until it is on, and the camera's Exposure
    /// under it (`modeler.html`, "Light: a place, a date and a time").
    @ViewBuilder private func skySections(_ modeler: ModelerController) -> some View {
        let on = editorState.document?.hasDaylight == true
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("Sun and Sky").font(.system(size: 11, weight: .semibold))
                Spacer(minLength: 4)
                Toggle("Sun and Sky", isOn: Binding(get: { on }, set: { editorState.turnDaylight(on: $0) }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .playtestControl("Sun and Sky", detail: on ? "on" : "off")
            }
            .padding(.horizontal, EditorChromeLayout.panelEdgeInset)
            .padding(.top, 6)
            if on {
                SunSkyRows(useThisView: { editorState.run(.modelerUseView) })
                    .padding(.horizontal, EditorChromeLayout.panelEdgeInset)
                    .padding(.vertical, 6)
                PropertiesSubsection(id: "exposure", title: "Exposure", note: nil, help: nil, isFirst: false) {
                    ExposureRows()
                        .padding(.horizontal, EditorChromeLayout.panelEdgeInset)
                        .padding(.vertical, 6)
                }
            }
        }
        .padding(.bottom, on ? 0 : 4)
    }

    /// Whether Details and Finish are unfolded, kept from pick to pick.
    static let detailsKey = "modeler.panel.details", finishKey = "modeler.panel.finish"
    @AppStorage(Self.detailsKey) private var detailsOpen = false
    @AppStorage(Self.finishKey) private var finishOpen = false

    private func rows(_ modeler: ModelerController) -> some View {
        let units = modeler.view.units
        return VStack(alignment: .leading, spacing: 2) {
            switch Self.subject(modeler) {
            case .sculpting(let s):
                if s.isDrawingBalls { ballRows(s, modeler) } else if s.isSlicing || s.desk.tool == .stretch { symmetryRow(s) } else { brushRows(s) }
            case .parts(let parts):
                partRows(parts, modeler)
            case .smooth(let smooth):
                smoothRows(smooth, modeler)
            case .skin(let skin):
                skinRows(skin, modeler)
            case .pick(.face(let f)):
                size("Width", f.width, .width, modeler)
                size("Height", f.height, .height, modeler)
                readOnly("Area", ModelerPickFacts.areaText(f.area, units))
                if let slope = f.slope { readOnly("Slope", ModelerPickFacts.slopeText(slope)) }
                actions(ModelerPickAction.face(isFlat: f.isFlat), modeler)
            case .pick(.edge(let e)):
                size("Length", e.length, .length, modeler)
                softRows(modeler)
                actions(ModelerPickAction.edge(softened: modeler.pickedSoftening != nil,
                                               softens: !modeler.pickedSoftenable.isEmpty), modeler)
            case .pick(.vertex(let v)):
                let at = (v.position, v.position)
                ForEach(ModelerBoxValue.places, id: \.self) { place in
                    boxValue(place, at, typeable: modeler.pointSettable.contains(place), modeler) { modeler.setPoint(place, to: $0) }
                }
            case .pick(.several(let s)):
                if s.faces > 0 { readOnly("Faces", "\(s.faces)") }
                if s.edges > 0 {
                    readOnly(s.softened?.capitalized ?? "Edges", "\(s.edges)")
                    readOnly("Length", units.words(s.length))
                }
                if s.edges > 0 || s.rounds > 0 { softRows(modeler) }
                if s.vertices > 0 { readOnly("Points", "\(s.vertices)") }
                if s.faces == s.rounds, !modeler.pickedSoftenable.isEmpty {
                    actions([modeler.pickedSoftening == nil ? .round : .makeSharp], modeler)
                }
            case .pick(.model(let m)):
                if let whole = modeler.wholeFacts {
                    ForEach(ModelerBoxValue.sizes, id: \.self) { value in
                        readOnly(value.title, units.words(value.read((whole.low, whole.high))))
                    }
                } else {
                    size("Width", m.width, .width, modeler)
                    size("Depth", m.depth, .depth, modeler)
                    size("Height", m.height, .height, modeler)
                }
            }
            if modeler.partFacts == nil, modeler.session.tool != .sculpt, let finish = modeler.finishFacts { finishRows(finish, modeler) }
        }
        .padding(.horizontal, EditorChromeLayout.panelEdgeInset)
        .padding(.vertical, 6)
    }

    /// Parts picked whole: how big, where they stand, how far a hinged one
    /// is swung, and what people do to a part.
    @ViewBuilder
    private func partRows(_ parts: ModelerPartFacts, _ modeler: ModelerController) -> some View {
        if let box = parts.box {
            ForEach(ModelerBoxValue.allCases, id: \.self) { value in
                boxValue(value, box, typeable: parts.settable.contains(value), modeler) { modeler.setPart(value, to: $0) }
            }
        }
        ModelerHingeRows(controller: modeler)
        if modeler.hingeSetting == nil { actions(parts.actions, modeler) }
    }

    /// A smooth body: how smooth, how big, and what suits the points, edges
    /// or faces picked on it.
    @ViewBuilder
    private func smoothRows(_ smooth: ModelerSmoothFacts, _ modeler: ModelerController) -> some View {
        level("Smoothness", smooth.level) { modeler.setSmoothness($0) }
            .panelHelp("How round it is. 0 has flat sides, 4 is smoothest.")
        ForEach(ModelerBoxValue.sizes, id: \.self) { value in
            boxValue(value, (smooth.low, smooth.high), typeable: true, modeler) { modeler.setSmooth(value, to: $0) }
        }
        actions(ModelerPickAction.smooth(modeler.session.cagePick), modeler)
    }

    /// The buttons under the values: the right-click menu's own rows.
    @ViewBuilder
    private func actions(_ list: [ModelerPickAction], _ modeler: ModelerController) -> some View {
        if !list.isEmpty {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible())], spacing: 6) {
                ForEach(list, id: \.self) { action in
                    Button { modeler.run(action) } label: {
                        Text(action.title).lineLimit(1).minimumScaleFactor(0.85).frame(maxWidth: .infinity)
                    }
                    .controlSize(.small)
                    .playtestControl(action.title.replacingOccurrences(of: "\u{2026}", with: ""), detail: "Properties")
                }
            }
            .padding(.top, 6)
        }
    }

    // MARK: Sculpting (`modeler.html`, the sculpting panels)

    @MainActor private static func ballCount(_ s: ModelerSculpting) -> String? {
        let n = s.sketch.skeleton.mirroredBalls.count
        return n == 0 ? nil : n == 1 ? "1 ball" : "\(n) balls"
    }

    @MainActor private static func triangles(_ s: ModelerSculpting) -> String? {
        s.sculpt.map { "\($0.mesh.triangles.count.formatted()) triangles" }
    }

    /// The brush in hand: how wide, how hard, how it fades, both sides at
    /// once, and how steady a line it is towed on.
    @ViewBuilder
    private func brushRows(_ s: ModelerSculpting) -> some View {
        let set = s.desk.settings, tool = s.desk.tool
        if tool == .insert { insertRow(s) }
        if tool == .texturing { SculptTextureRow(sculpting: s) }
        // A lump being dragged out is as wide as it is, whatever a click makes.
        let wide = (s.lumpWidth ?? set.size).rounded()
        softNumber("Size", wide, suffix: "pt", step: 1, floor: SculptBrushSettings.sizes.lowerBound,
                   ceiling: SculptBrushSettings.sizes.upperBound, whole: true, shown: "\(Int(wide))", read: nil) { v in
            s.change { $0.settings.size = v }
        }
        .panelHelp(tool == .addClay ? "What a click adds. A drag sets its own size."
            : "How wide on screen. Zoom in to work finer. \(SculptBrushDrag.keys) sets it on the model.")
        if tool != .insert, tool != .regions {
            percent(tool.strengthTitle, set.strength) { v in
                s.change { $0.settings.strength = v }
                if tool == .addClay { s.softenLastLump() }
            }
        }
        ForEach(s.desk.extras, id: \.self) { extra in
            let by: Double = extra.isPercent ? 100 : 1, shown = (set[extra] * by).rounded(), range = extra.range(s.desk.texture)
            if extra.isSwitch {
                let isOn = shown > 0
                VideoKit.DropdownRow(label: extra.title(for: tool), value: isOn ? "On" : "Off", choices: [
                    .item("Off", isOn: !isOn) { s.change { $0.settings[extra] = 0 } },
                    .item("On", isOn: isOn) { s.change { $0.settings[extra] = 1 } },
                ])
                .panelReadout(isOn ? "On" : "Off")
                .playtestField("Modeler On Top")
            } else { softNumber(extra.title(for: tool), shown, suffix: extra.isPercent ? "%" : extra == .turn ? "\u{00B0}" : nil, step: 1, floor: (range.lowerBound * by).rounded(),
                       ceiling: range.upperBound * by, whole: true, shown: "\(Int(shown))", read: nil) { v in
                s.change { $0.settings[extra] = v / by }
            } }
        }
        if tool != .insert, tool != .regions, tool != .addClay {
        VideoKit.DropdownRow(label: "Falloff", value: set.falloff.title, choices: SculptFalloff.allCases.map { f in
            .item(f.title, isOn: f == set.falloff) { s.change { $0.settings.falloff = f } }
        })
        .panelReadout(set.falloff.title)
        .playtestField("Modeler Falloff")
        }
        symmetryRow(s)
        if tool.brush != nil {
            percent("Steady", s.desk.steady) { v in s.change { $0.steady = v } }
                .panelHelp("Tows the brush on a line, for smooth curves.")
        }
    }

    /// The part a click puts on the surface.
    private func insertRow(_ s: ModelerSculpting) -> some View {
        let parts = s.insertParts, now = s.insertSource
        return VideoKit.DropdownRow(label: "Part", value: now?.name ?? "No parts yet", choices: parts.map { part in
            .item(part.name, isOn: part.id == now?.id) { s.insertPart = part.id }
        })
        .panelReadout(now?.name ?? "No parts yet")
        .playtestField("Modeler Insert Part")
        .panelHelp("A click puts a copy on the surface, as wide as the ring.")
    }

    /// Each region by its colour, with its eye, and what is done to them.
    @ViewBuilder
    private func regionRows(_ s: ModelerSculpting) -> some View {
        let all = s.regionList, inHand = s.regionInHand
        VStack(alignment: .leading, spacing: 2) {
            ForEach(all, id: \.id) { region in
                let name = region.id == 0 ? "The rest" : "Region \(region.id)", tint = SculptRegionTint.rgb(region.id)
                HStack(spacing: 7) {
                    Button { s.pickedRegion = region.id } label: {
                        HStack(spacing: 7) {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(Color(red: Double(tint.x) * 0.9, green: Double(tint.y) * 0.9, blue: Double(tint.z) * 0.9))
                                .frame(width: 12, height: 12)
                            Text(name).font(.system(size: 11.5, weight: region.id == inHand ? .semibold : .regular)).lineLimit(1)
                            Spacer(minLength: 0)
                            Text(region.share < 0.01 ? "<1%" : "\(Int((region.share * 100).rounded()))%")
                                .font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(region.id == inHand ? .isSelected : [])
                    .playtestControl(name, detail: "Regions")
                    Button { s.setRegion(region.id, hidden: !region.hidden) } label: {
                        Image(systemName: region.hidden ? "eye.slash" : "eye").font(.system(size: 11))
                            .frame(width: EditorChromeLayout.panelEdgeIconWidth).contentShape(.rect)
                    }
                    .buttonStyle(.panelIcon(isOn: !region.hidden))
                    .panelHelp(region.hidden ? "Show Region" : "Hide Region")
                    .playtestControl("Eye \(name)", detail: "Regions")
                }
                .frame(height: 22)
                .padding(.horizontal, 6)
                .background(RoundedRectangle(cornerRadius: 5).fill(.primary.opacity(region.id == inHand ? 0.1 : 0)))
            }
            HStack(spacing: 6) {
                sculptButton("Show Only", live: s.can(.only)) { s.changeRegions(.only) }
                sculptButton("Show All", live: s.can(.showAll)) { s.changeRegions(.showAll) }
            }
            HStack(spacing: 6) {
                sculptButton("Mask Region", live: s.can(.mask)) { s.changeRegions(.mask) }
                sculptButton("From Mask", live: s.can(.fromMask)) { s.changeRegions(.fromMask) }
            }
            sculptButton("Clear Regions", live: s.can(.clear)) { s.changeRegions(.clear) }
        }
        .padding(.horizontal, EditorChromeLayout.panelEdgeInset)
        .padding(.vertical, 6)
    }

    /// The mask as a whole, and the plate lifted off where it lies.
    @ViewBuilder
    private func maskRows(_ s: ModelerSculpting, _ modeler: ModelerController) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                sculptButton("Invert", live: s.isMasked) { s.changeMask(.invert) }
                sculptButton("Blur", live: s.isMasked) { s.changeMask(.blur) }
                sculptButton("Clear", live: s.isMasked) { s.changeMask(.clear) }
            }
            .padding(.bottom, 6)
            if let thick = s.shownThickness {
                fineNumber("Thickness", thick, modeler.view.units, floor: 0.0001) { s.setThickness($0) }
                    .panelHelp("How thick Extract makes the part it lifts off.")
            }
            sculptButton("Extract", live: s.isMasked) { s.extract() }
        }
        .padding(.horizontal, EditorChromeLayout.panelEdgeInset)
        .padding(.vertical, 6)
    }

    /// The sculpt itself: how fine, and everything in the part made one.
    @ViewBuilder
    private func sculptRows(_ s: ModelerSculpting, _ modeler: ModelerController) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            detailRow(s, modeler)
            sculptButton(s.isHard ? "Make Sculpt" : "Remesh", live: s.canRemesh) { s.remesh() }
                .toolTip(s.isHard ? "Make Sculpt" : "Remesh", detail: "Even triangles. Lines finer than Detail go soft",
                         fallback: "Even triangles. Lines finer than Detail go soft")
        }
        .padding(.horizontal, EditorChromeLayout.panelEdgeInset)
        .padding(.vertical, 6)
    }

    /// The picked ball, and the skin made of them all.
    @ViewBuilder
    private func ballRows(_ s: ModelerSculpting, _ modeler: ModelerController) -> some View {
        if let i = s.sketch.picked, s.sketch.skeleton.balls.indices.contains(i) {
            length("Radius", s.sketch.skeleton.balls[i].radius, typeable: true, floor: 0.001, modeler) { s.setRadius($0) }
        }
        symmetryRow(s)
        detailRow(s, modeler)
    }

    private func symmetryRow(_ s: ModelerSculpting) -> some View {
        VideoKit.DropdownRow(label: "Symmetry", value: s.isSymmetric ? "Left and Right" : "Off", choices: [
            .item("Off", isOn: !s.isSymmetric) { s.setSymmetry(false) },
            .item("Left and Right", isOn: s.isSymmetric) { s.setSymmetry(true) },
        ])
        .panelReadout(s.isSymmetric ? "Left and Right" : "Off")
        .playtestField("Modeler Symmetry")
    }

    @ViewBuilder
    private func detailRow(_ s: ModelerSculpting, _ modeler: ModelerController) -> some View {
        if let detail = s.shownDetail {
            fineNumber("Detail", detail, modeler.view.units, floor: 0.0001) { s.setDetail($0) }
                .panelHelp("How big its triangles are. Smaller is finer.")
        }
    }

    private func percent(_ label: String, _ value: Double, land: @escaping (Double) -> Void) -> some View {
        softNumber(label, (value * 100).rounded(), suffix: "%", step: 5, floor: 0, ceiling: 100, whole: true,
                   shown: "\(Int((value * 100).rounded()))", read: nil) { land($0 / 100) }
    }

    private func sculptButton(_ title: String, live: Bool, act: @escaping () -> Void) -> some View {
        Button(action: act) { Text(title).lineLimit(1).frame(maxWidth: .infinity) }
            .controlSize(.small)
            .disabled(!live)
            .playtestControl(title, detail: "Properties")
            .padding(.top, 6)
    }

    // MARK: Details

    private func hasDetails(_ modeler: ModelerController) -> Bool {
        switch Self.subject(modeler) {
        case .parts, .sculpting: false
        case .smooth: true
        case .skin(let skin): skin.angle != nil || skin.softened != nil || unsetThickness(modeler)
        case .pick(.edge): true
        case .pick(.several): hasProfile(modeler)
        case .pick: unsetThickness(modeler)
        }
    }

    /// It can be given a thickness, and has none.
    private func unsetThickness(_ modeler: ModelerController) -> Bool {
        modeler.finishFacts.map { $0.thickness == nil } ?? false
    }

    @ViewBuilder
    private func details(_ modeler: ModelerController) -> some View {
        let units = modeler.view.units
        VStack(alignment: .leading, spacing: 2) {
            switch Self.subject(modeler) {
            case .pick(.edge(let e)):
                readOnly("Starts", ModelerPickFacts.pointText(e.start, units))
                readOnly("Ends", ModelerPickFacts.pointText(e.end, units))
                profileRow(modeler)
            case .pick(.several):
                profileRow(modeler)
            case .smooth(let smooth):
                level("Final Picture", smooth.finalLevel) { modeler.setSmoothness(view: nil, render: $0) }
                    .panelHelp("How smooth it is in renders and exports.")
            case .skin(let skin):
                if let angle = skin.softened?.angle ?? skin.angle { readOnly("Crease", String(format: "%.1f\u{00B0}", angle)) }
                if let bend = skin.softened?.bend ?? skin.bend { readOnly("Bend Change", "\(Int((bend * 100).rounded()))%") }
            default:
                EmptyView()
            }
            if unsetThickness(modeler) {
                fineNumber("Thickness", nil, units, floor: nil, unset: "None") { modeler.setThickness($0) }
            }
        }
        .padding(.horizontal, EditorChromeLayout.panelEdgeInset)
        .padding(.vertical, 6)
    }

    /// A softened corner has a profile, unless its round changes along it.
    private func hasProfile(_ modeler: ModelerController) -> Bool {
        modeler.session.softMix.map { !$0.isMixed && !($0.first.shape == .round && $0.first.radii != nil) } ?? false
    }

    @ViewBuilder
    private func profileRow(_ modeler: ModelerController) -> some View {
        if hasProfile(modeler), let soft = modeler.pickedSoftening {
            softNumber("Profile", soft.profile * 100, suffix: "%", step: 5, floor: 0, ceiling: 100, whole: true,
                       shown: "\(Int((soft.profile * 100).rounded()))", read: nil) { v in
                modeler.changePickedSoftening { $0.profile = v / 100 }
            }
            .panelHelp("How full the corner's curve is. 50 is a true round.")
        }
    }

    /// 0 to 4, how finely a smooth body is rounded.
    private func level(_ label: String, _ now: Int, land: @escaping (Int) -> Void) -> some View {
        softNumber(label, Double(now), suffix: "of \(ModelerCage.maxLevel)", step: 1, floor: 0,
                   ceiling: Double(ModelerCage.maxLevel), whole: true, shown: "\(now)", read: nil) { land(Int($0.rounded())) }
    }

    /// Picked curves and surfaces: how big, and how the surfaces meet along
    /// the edges they share, with what that measures as.
    @ViewBuilder
    private func skinRows(_ skin: ModelerSkinFacts, _ modeler: ModelerController) -> some View {
        let units = modeler.view.units
        if let p = skin.position {
            ForEach(ModelerBoxValue.places, id: \.self) { readOnly($0.title, units.words($0.read((p, p)))) }
        }
        if let l = skin.length { readOnly("Length", units.words(l)) }
        if let a = skin.area { readOnly("Area", ModelerPickFacts.areaText(a, units)) }
        if skin.softens { softSeamRows(skin.softened, modeler) }
        // Once it is softened the round is what meets them.
        if skin.angle != nil, skin.softened == nil {
            VideoKit.DropdownRow(
                label: "Meets", value: skin.meeting?.word.capitalized ?? "Several",
                choices: ModelerSkin.Meeting.allCases.map { way in
                    .item(way.word.capitalized, isOn: skin.meeting == way) {
                        editorState.run(.modelerMeet, ["how": .string(way.word)])
                    }
                })
            .panelReadout(skin.meeting?.word.capitalized ?? "Several")
            .playtestField("Modeler Meets")
        }
    }

    /// The picked edges' softening once they have one (Round, or Bevel,
    /// `ModelerController+Bevel`): Sharp, Round or Bevel, its size, a
    /// bevel's steps (its profile is under Details). Each change is one undo. A sharp edge
    /// shows none of it: the Round button starts it.
    @ViewBuilder
    private func softRows(_ modeler: ModelerController) -> some View {
        if let mix = modeler.session.softMix {
            let soft = mix.first, shape = mix.shape
            VideoKit.DropdownRow(
                label: "Corner", value: shape?.title ?? MixedValue.text,
                choices: [
                    .item("Sharp", isOn: false) { modeler.softenPicked(nil) },
                    .item("Round", isOn: shape == .round) { modeler.softenPicked(shape: .round) },
                    .item("Bevel", isOn: shape == .bevel) { modeler.softenPicked(shape: .bevel) },
                ])
            .panelReadout(shape?.title ?? MixedValue.text)
            .playtestField("Modeler Soften")
            if !mix.isMixed, soft.shape == .round, let edge = soft.radii {
                radiusRows(edge, matches: soft.matchesBend == true, modeler) { radii, matches in
                    modeler.changePickedSoftening { s in
                        s.size = radii.map(\.radius).max() ?? s.size
                        s.radii = radii.count > 1 ? radii : nil
                        s.matchesBend = matches ? true : nil
                    }
                }
            } else {
                softNumber(mix.sizeLabel, Double(soft.size) / modeler.view.units.unit.metres, suffix: modeler.view.units.fieldMark,
                           step: modeler.view.units.unit == .metres ? 0.01 : 1,
                           floor: 0.0001 / modeler.view.units.unit.metres, ceiling: nil, whole: false,
                           shown: mix.size.map(modeler.view.units.number), field: "Size",
                           read: { modeler.view.units.length($0).map { CGFloat($0 / modeler.view.units.unit.metres) } }) { v in
                    modeler.changePickedSoftening { $0.size = v * modeler.view.units.unit.metres }
                }
                if shape == .bevel {
                    softNumber("Steps", Double(soft.segments ?? 1), suffix: nil, step: 1, floor: 1, ceiling: 64, whole: true,
                               shown: "\(soft.segments ?? 1)", read: nil) { v in
                        modeler.changePickedSoftening { $0.segments = Int(v.rounded()) }
                    }
                }
                if shape == .round, mix.size != nil {
                    radiusKind(changing: false) {
                        let r = soft.size
                        modeler.changePickedSoftening { $0.radii = Self.changing(r) }
                    }
                }
            }
        }
    }

    /// A picked edge two surfaces share: sharp, or round with one radius or
    /// one that changes along it, and how the round meets them.
    @ViewBuilder
    private func softSeamRows(_ soft: ModelerSoftSeamFacts?, _ modeler: ModelerController) -> some View {
        VideoKit.DropdownRow(
            label: "Soften", value: soft == nil ? "Sharp" : "Round",
            choices: [
                .item("Sharp", isOn: soft == nil) { if soft != nil { modeler.softenSeam(nil, .tangent) } },
                .item("Round", isOn: soft != nil) { if soft == nil { modeler.runSkin(.soften) } },
            ])
        .panelReadout(soft == nil ? "Sharp" : "Round")
        .playtestField("Modeler Soften")
        if let soft {
            radiusRows(soft.radii, matches: soft.meets == .curvature, modeler) { radii, matches in
                modeler.softenSeam(radii, matches ? .curvature : .tangent)
            }
        }
    }

    /// One radius made three, the middle half as big again.
    private static func changing(_ r: Double) -> [ModelerRadius] {
        [.init(at: 0, radius: r), .init(at: 0.5, radius: r * 1.5), .init(at: 1, radius: r)]
    }

    private func radiusKind(changing: Bool, turn: @escaping () -> Void) -> some View {
        VideoKit.DropdownRow(
            label: "Radius", value: changing ? "Changing" : "Even",
            choices: [.item("Even", isOn: !changing) { if changing { turn() } },
                      .item("Changing", isOn: changing) { if !changing { turn() } }])
        .panelReadout(changing ? "Changing" : "Even")
        .playtestField("Modeler Radius")
    }

    /// The radius of a round along its edge: one, or one at its start, its
    /// middle and its end (as many rows as places were typed).
    @ViewBuilder
    private func radiusRows(_ radii: [ModelerRadius], matches: Bool, _ modeler: ModelerController,
                            land: @escaping ([ModelerRadius], Bool) -> Void) -> some View {
        let units = modeler.view.units
        let changes = radii.count > 1
        radiusKind(changing: changes) {
            land(changes ? [.init(at: 0, radius: radii.map(\.radius).max() ?? 0.01)] : Self.changing(radii.first?.radius ?? 0.01), matches)
        }
        ForEach(Array(radii.enumerated()), id: \.offset) { k, r in
            let name = !changes ? "Size" : r.at <= 0 ? "Start" : r.at >= 1 ? "End" : abs(r.at - 0.5) < 1e-6 ? "Middle" : "At \(Int((r.at * 100).rounded()))%"
            fineNumber(name, r.radius, units, floor: 0.0001) { v in
                var next = radii
                next[k].radius = v
                land(next, matches)
            }
        }
        VideoKit.DropdownRow(
            label: "Joins", value: matches ? "Curvature" : "Tangent",
            choices: [.item("Tangent", isOn: !matches) { land(radii, false) }, .item("Curvature", isOn: matches) { land(radii, true) }])
        .panelReadout(matches ? "Curvature" : "Tangent")
        .playtestField("Modeler Joins")
    }

    /// What is cut into panels or given a thickness: the gap between them,
    /// how each edge rolls in, the gap as it measures, and how thick the
    /// sheet is.
    @ViewBuilder
    private func finishRows(_ finish: ModelerFinishFacts, _ modeler: ModelerController) -> some View {
        let units = modeler.view.units
        if !finish.cuts.isEmpty {
            fineNumber("Gap", finish.gap, units, floor: 0) { modeler.setCuts(.init(gap: $0)) }
            fineNumber("Roll", finish.roll, units, floor: 0) { modeler.setCuts(.init(roll: $0)) }
            if finish.thickness == nil { fineNumber("Depth", finish.depth, units, floor: 0) { modeler.setCuts(.init(depth: $0)) } }
            if let lo = finish.narrowest, let hi = finish.widest { readOnly("Measures", units.fineSpan(lo, hi)) }
        }
        if let thickness = finish.thickness { fineNumber("Thickness", thickness, units, floor: nil) { modeler.setThickness($0) } }
    }

    /// A few millimetres on a body metres long: in millimetres, or inches in
    /// an imperial model, whatever the model's own unit is.
    private func fineNumber(_ label: String, _ metres: Double?, _ units: ModelerUnits, floor: Double?,
                            unset: String? = nil, land: @escaping (Double) -> Void) -> some View {
        let per = units.fineMetres, step = units.unit.isImperial ? 0.0625 : 0.5
        let shown = metres.map(units.fine)
        return VideoKit.FieldRow(label: label) {
            PanelNumberField(
                showing: shown.map(NumberBox.Showing.number) ?? .standIn(unset ?? MixedValue.text),
                label: label,
                leading: "",
                suffix: shown == nil && unset != nil ? nil : units.fineMark,
                width: .flexible(least: 60),
                floor: floor.map { CGFloat($0 / per) },
                playtest: (label, "Modeler"),
                stepEach: { direction, coarse in
                    let next = (metres ?? 0) / per + Double(direction) * step * (coarse ? 10 : 1)
                    land(max(floor.map { $0 / per } ?? -.infinity, next) * per)
                },
                spell: { units.fine(Double($0) * per) },
                look: .well,
                read: { text in units.fineLength(text).map { CGFloat($0 / per) } },
                land: { typed in
                    let v = Double(typed) * per
                    if v.isFinite, metres.map({ abs(v - $0) > 1e-9 }) ?? true { land(v) }
                    return nil
                })
            .frame(maxWidth: .infinity)
        }
        .panelReadout(shown.map { "\($0) \(units.fineMark)" } ?? unset ?? "Mixed")
        .playtestField("Modeler \(label)")
    }

    private func softNumber(_ label: String, _ value: Double, suffix: String?, step: Double, floor: Double, ceiling: Double?, whole: Bool,
                            shown: String?, field: String? = nil, read: ((String) -> CGFloat?)?, land: @escaping (Double) -> Void) -> some View {
        VideoKit.FieldRow(label: label) {
            PanelNumberField(
                showing: shown.map(NumberBox.Showing.number) ?? .standIn(MixedValue.text),
                label: label,
                leading: "",
                suffix: suffix,
                width: .flexible(least: 60),
                floor: CGFloat(floor),
                ceiling: ceiling.map { CGFloat($0) },
                wholeNumbers: whole,
                playtest: (field ?? label, "Modeler"),
                stepEach: { direction, coarse in
                    var next = value + Double(direction) * step * (coarse ? 10 : 1)
                    next = max(floor, ceiling.map { min($0, next) } ?? next)
                    land(next)
                },
                spell: { whole ? "\(Int($0.rounded()))" : String(format: "%g", Double($0)) },
                look: .well,
                read: read,
                land: { typed in
                    let v = Double(typed)
                    if v.isFinite, shown == nil || abs(v - value) > 1e-9 { land(v) }
                    return nil
                })
            .frame(maxWidth: .infinity)
        }
        .panelReadout(shown.map { $0 + (suffix.map { " " + $0 } ?? "") } ?? MixedValue.text)
        .playtestField("Modeler \(field ?? label)")
    }

    /// The model's unit and how finely it reads: SketchUp's Model Info >
    /// Units, kept with the document (`ModelerViewSettings.units`).
    private func unitRows(_ units: ModelerUnits) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            VideoKit.DropdownRow(
                label: "Units", value: units.unit.title,
                choices: ModelerUnit.allCases.map { unit in
                    .item(unit.title, isOn: unit == units.unit) {
                        editorState.run(.modelerUnits, ["unit": .string(unit.rawValue)])
                    }
                })
            .panelReadout(units.unit.title)
            .playtestField("Modeler Units")
            VideoKit.DropdownRow(
                label: "Precision", value: units.precisionTitle(units.precision),
                choices: units.unit.precisions.map { p in
                    .item(units.precisionTitle(p), isOn: p == units.precision) {
                        editorState.run(.modelerUnits, ["unit": .string(units.unit.rawValue),
                                                        "precision": .number(Double(p))])
                    }
                })
            .panelReadout(units.precisionTitle(units.precision))
            .playtestField("Modeler Precision")
        }
        .padding(.horizontal, EditorChromeLayout.panelEdgeInset)
        .padding(.vertical, 6)
    }

    private func readOnly(_ label: String, _ value: String) -> some View {
        // Read, not set: plain figures at the right, as the mock's `.md-ro`.
        VideoKit.FieldRow(label: label) {
            Text(value)
                .font(.system(size: 11.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 6)
        }
        .panelReadout(value)
        .playtestField("Modeler \(label)")
    }

    /// A size of the pick, typed over where some number lands
    /// (`ModelerPickFacts.sizable`): a round face's or a curved edge's is
    /// plain text.
    private func size(_ label: String, _ metres: Double, _ dimension: ModelerPickFacts.Dimension,
                      _ modeler: ModelerController) -> some View {
        length(label, metres, typeable: modeler.sizable.contains(dimension), floor: 0.001, modeler) {
            modeler.setSize(dimension, to: $0)
        }
    }

    /// A size or place read off a box (a part, a smooth body, a point).
    private func boxValue(_ value: ModelerBoxValue, _ box: (Vec3, Vec3), typeable: Bool, _ modeler: ModelerController,
                          land: @escaping (Double) -> Void) -> some View {
        length(value.title, value.read(box), typeable: typeable, floor: value.isSize ? 0.001 : nil, modeler, land: land)
    }

    /// A length in the model's unit (`ModelerUnits`): a bare number is in
    /// it, 2' or 300mm convert.
    @ViewBuilder
    private func length(_ label: String, _ metres: Double, typeable: Bool, floor: Double?, _ modeler: ModelerController,
                        land: @escaping (Double) -> Void) -> some View {
        let units = modeler.view.units
        // The box holds the unit's number (inches, in feet and inches, so an
        // arrow steps an inch); what it shows is the unit's own spelling.
        let per = units.unit.metres
        let shown = units.number(metres)
        let set: (Double) -> Void = { next in
            guard next.isFinite, abs(next - metres) > 0.0005 else { return }
            land(next)
        }
        if typeable {
            VideoKit.FieldRow(label: label) {
                PanelNumberField(
                    showing: .number(shown),
                    label: label,
                    // The row says its name at the left, as the mock's
                    // stepper does: nothing repeats it inside the well.
                    leading: "",
                    suffix: units.fieldMark,
                    width: .flexible(least: 60),
                    floor: floor.map { CGFloat($0 / per) },
                    playtest: (label, "Modeler"),
                    stepEach: { direction, coarse in
                        let step = units.unit == .feetAndInches ? (coarse ? 0.3048 : 0.0254)
                            : units.unit == .metres ? (coarse ? 1 : 0.1) : per * (coarse ? 10 : 1)
                        set(metres + Double(direction) * step)
                    },
                    spell: { units.number(Double($0) * per) },
                    look: .well,
                    read: { text in units.length(text).map { CGFloat($0 / per) } },
                    land: { typed in
                        set(Double(typed) * per)
                        return nil
                    })
                .frame(maxWidth: .infinity)
            }
            .panelReadout(units.words(metres))
            .playtestField("Modeler \(label)")
        } else {
            readOnly(label, units.words(metres))
        }
    }
}

/// A section of the pane folded to its name until it is opened, and drawn
/// like its neighbours once it is.
struct PropertiesFold<Content: View>: View {
    let title: String
    /// Said beside the title: whose finish the rows are.
    var note: String?
    @Binding var isOpen: Bool
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .fill(VideoKit.Palette.line)
                .frame(height: 1)
                .padding(.horizontal, EditorChromeLayout.panelEdgeInset)
                .padding(.vertical, 6)
            Button { isOpen.toggle() } label: {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 4)
                    if let note {
                        Text(note)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(VideoKit.Palette.faint)
                            .lineLimit(1)
                            .panelReadout(note)
                            .playtestField("\(title) header")
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(VideoKit.Palette.faint)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                }
                .padding(.horizontal, EditorChromeLayout.panelEdgeInset)
                .frame(minHeight: 20)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isOpen ? "Open" : "Folded")
            .playtestControl(title, detail: isOpen ? "open" : "folded")
            if isOpen { content }
        }
    }
}

/// Finish while modelling: what the picked face (or the whole model) is made
/// of, and on a face the picture or clip it shows.
struct ModelerFinishInspector: View {
    @Environment(EditorState.self) private var editorState

    /// The surface of the one curve surface, panel or face picked, as the
    /// model's file names it.
    @MainActor private static func surface(_ modeler: ModelerController) -> String? {
        if let skin = modeler.skinFacts {
            return skin.panel.map { modeler.surfaceName("Panel", $0) } ?? skin.surface.map { modeler.surfaceName("Surface", $0) }
        }
        if modeler.partFacts == nil, modeler.smoothFacts == nil, case .face(let f) = modeler.pickFacts { return modeler.surfaceName("Face", f.id) }
        return nil
    }

    /// Whose finish and pattern the rows are (`ModelFinishScope`), for the
    /// section's header. Folded, a pick with nothing on it says nothing.
    @MainActor static func scopeNote(_ modeler: ModelerController, folded: Bool = false) -> String? {
        guard let scope = scope(modeler) else { return nil }
        if folded, case .unset = scope { return nil }
        return scope.note
    }

    @MainActor private static func scope(_ modeler: ModelerController) -> ModelFinishScope? {
        guard let id = modeler.layerID, let model = modeler.editor?.document?.layer(id: id)?.model else { return nil }
        if let surface = surface(modeler) {
            return model.finishScope(of: [surface], as: ModelFinishPick(surface: surface))
        }
        if let mine = modeler.partSurfaces(model) {
            let isGroup = modeler.pickedParts.count > 1 || modeler.pickedParts.first.flatMap { modeler.partTree.node($0) }?.isGroup == true
            return model.finishScope(of: mine, as: isGroup ? .group : .part)
        }
        return model.finishScope(of: nil, as: .face)
    }

    /// Something is already set on this very thing (not the whole model's
    /// finish showing through), so the section stands open.
    @MainActor static func isSet(_ modeler: ModelerController) -> Bool {
        guard let id = modeler.layerID, let model = modeler.editor?.document?.layer(id: id)?.model else { return false }
        if let surface = surface(modeler) {
            return model.ownMaterial(for: surface) != nil || model.screen(for: surface) != nil
        }
        if let mine = modeler.partSurfaces(model) { return mine.contains { model.ownMaterial(for: $0) != nil } }
        return model.worn?.isEmpty == false
    }

    var body: some View {
        if let modeler = editorState.modeler, let id = modeler.layerID,
           let layer = editorState.document?.layer(id: id), let model = layer.model {
            let units = modeler.view.units
            VStack(alignment: .leading, spacing: 2) {
                if let surface = Self.surface(modeler) {
                    ModelMaterialRow(layer: id, model: model, surface: surface)
                    ModelerFinishRows(layer: id, model: model, surface: surface, units: units)
                    ModelerPatternRows(layer: id, model: model, surface: surface, units: units)
                    if surface.hasPrefix("Face") { shows(layer: id, model: model, surface: surface) }
                } else if let mine = modeler.partSurfaces(model) {
                    // A part's own surfaces and no one else's.
                    ModelPartMaterialRow(layer: id, model: model, surfaces: mine)
                    ModelerPatternRows(layer: id, model: model, surface: nil, surfaces: mine, units: units)
                } else {
                    ModelMaterialRow(layer: id, model: model, surface: nil, saysSeveral: true)
                    ModelerFinishRows(layer: id, model: model, surface: nil, units: units)
                    ModelerPatternRows(layer: id, model: model, surface: nil, units: units)
                }
            }
            .padding(.horizontal, EditorChromeLayout.panelEdgeInset)
            .padding(.vertical, 6)
        }
    }

    private func shows(layer: UUID, model: ModelContent, surface: String) -> some View {
        let shown = model.screen(for: surface)
        let sources = editorState.modelScreenSources(excluding: layer)
        return VideoKit.DropdownRow(
            label: "Shows", value: sources.first { $0.id == shown }?.name ?? "Nothing",
            choices: [.item("Nothing", isOn: shown == nil) {
                editorState.setModelScreen(layer: layer, surface: surface, source: nil)
            }] + (sources.isEmpty ? [] : [.divider]) + sources.map { source in
                .item(source.name, isOn: source.id == shown) {
                    editorState.setModelScreen(layer: layer, surface: surface, source: source.id)
                }
            })
        .playtestField("Modeler Shows")
        .panelHelp("The picture or clip drawn on this face.")
    }
}
