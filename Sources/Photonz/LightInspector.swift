import PhotonzCore
import SwiftUI
import UniformTypeIdentifiers

/// **Light**: the one light the scene is lit by, a setting of the frame like
/// the Camera above it (`SceneLight`). Click empty canvas and the panel shows
/// both. Off, it is one switch; on, Photoshop's Global Light (Angle and
/// Altitude) and how soft and how dark its shadows are, and their colour.
struct LightInspector: View {
    @Environment(EditorState.self) private var editorState

    static let sectionHelp = "Layers moved forward in depth cast shadows from this light onto the layers "
        + "behind them. Angle and Altitude are where it shines from. Window, Shimmer, Bounce and Haze dress "
        + "the set with light from the same side, drifting slowly. Shafts stream rays from the light that "
        + "every piece in front of it cuts; layers that fill the whole frame are the set and do not. "
        + "Kind Spot, Bulb, Sun or Window renders the scene by a real light: the set becomes a wall, every "
        + "other layer stands in front of it, and the light shines through dusty air onto them. "
        + "Cone narrows a spot. Rim Light adds a second light from the other side, Floor stands "
        + "the layers on a floor that can mirror them, and Environment puts a studio, a sky or a room "
        + "all round the set, lighting it from every way and showing in every reflection."

    /// The kinds the Kind dropdown offers: the painted Global Light, then
    /// the real ones.
    static let kinds: [(title: String, kind: LitLight.Kind?)] = [
        ("Global", nil), ("Spot", .spot), ("Bulb", .omni), ("Sun", .sun), ("Window", .area),
    ]

    static func title(_ kind: LitLight.Kind?) -> String {
        kinds.first { $0.kind == kind }?.title ?? "Global"
    }

    /// What the Kind dropdown reads: Studio while the light is the studio
    /// preset untouched, else the kind it is.
    static func title(_ light: SceneLight) -> String {
        light.daylight != nil ? "Sun and Sky" : light.isStudio ? "Studio" : title(light.real)
    }

    static let ambience: [(title: String, property: MotionProperty)] = [
        ("Window", .lightWindow), ("Shimmer", .lightShimmer), ("Bounce", .lightBounce), ("Haze", .lightHaze),
    ]

    /// A sun and sky light solids modelled here, whose units are metres.
    private var offersSky: Bool { editorState.document?.placeLayers.isEmpty == false }

    var body: some View {
        let light = editorState.document?.light
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Color.clear.frame(width: 18, height: 18)
                PanelRowLabel(text: "Light")
                Spacer(minLength: 0)
                Toggle("", isOn: Binding(get: { light != nil },
                                             set: { editorState.turnSceneLight(on: $0) }))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .playtestControl("Scene Light", detail: light != nil ? "on" : "off")
            }
            .frame(minHeight: 24)
            .playtestField("Light")
            if let light {
                HStack(spacing: 4) {
                    Color.clear.frame(width: 18, height: 18)
                    PanelRowLabel(text: "Kind")
                    Spacer(minLength: 0)
                    VideoKit.Dropdown(
                        label: "Light Kind", value: Self.title(light),
                        choices: Self.kinds.map { row in
                            .item(row.title, isOn: row.kind == light.real && !light.isStudio && light.daylight == nil) {
                                editorState.setSceneLightKind(row.kind)
                            }
                        } + [.divider, .item("Studio", isOn: light.isStudio) { editorState.setSceneStudioLight() }]
                            + (offersSky ? [.item("Sun and Sky", isOn: light.daylight != nil) { editorState.turnDaylight(on: true) }] : []))
                        .frame(width: 112)
                }
                .frame(minHeight: 24)
                .panelReadout(Self.title(light))
                .playtestField("Light Kind")
                if light.daylight != nil {
                    // A modelled solid in the real world: the modelling
                    // view's own two sections.
                    SunSkyRows().padding(.top, 2)
                    ExposureRows().padding(.top, 6)
                } else {
                LightValueRow(title: "Angle", property: .lightAngle, suffix: "°",
                              floor: nil, ceiling: nil, step: 5)
                LightValueRow(title: "Altitude", property: .lightAltitude, suffix: "°",
                              floor: CGFloat(SceneLight.lowestAltitude), ceiling: 90, step: 5)
                LightValueRow(title: "Softness", property: .lightSoftness, suffix: "%",
                              floor: 0, ceiling: 100, step: 5, percent: true)
                LightValueRow(title: "Strength", property: .lightStrength, suffix: "%",
                              floor: 0, ceiling: 100, step: 5, percent: true)
                if light.real != nil {
                    realRows(light)
                } else {
                    paintedRows(light)
                }
                }
            }
        }
        .padding(.horizontal, EditorChromeLayout.panelEdgeInset)
        .padding(.vertical, 6)
    }

    /// A real light's air and colour: how hazy the room is, how much dust
    /// floats in it, and the light's colour. Its shadows are its own, so
    /// none of the painted light's dressing applies.
    @ViewBuilder private func realRows(_ light: SceneLight) -> some View {
        if light.real == .spot {
            LightPlainRow(title: "Cone", name: "Light Cone", value: light.cone, suffix: "°",
                          floor: SceneLight.narrowestCone, ceiling: SceneLight.widestCone, step: 2) {
                editorState.setSceneLightCone($0)
            }
        }
        LightValueRow(title: "Haze", property: .lightHaze, suffix: "%",
                      floor: 0, ceiling: 100, step: 5, percent: true, offWhenNought: true)
        LightPlainRow(title: "Dust", name: "Light Dust", value: light.dust * 100, suffix: "%",
                      floor: 0, ceiling: 100, step: 5, offWhenNought: true) {
            editorState.setSceneLightDust($0 / 100)
        }
        HStack(spacing: 4) {
            Color.clear.frame(width: 18, height: 18)
            PanelRowLabel(text: "Colour")
            Spacer(minLength: 0)
            ColorWellButton(hex: light.shaftColorHex, name: "Light Colour", wellKey: "light-shafts") { hex in
                editorState.setSceneLightShaftColor(hex)
            }
        }
        .frame(minHeight: 24)
        .playtestField("Light Colour")
        rimRows(light.rim, keySoftness: light.softness)
        floorRows(light.floor)
        environmentRows(light.environment)
    }

    /// The light all round the set: Off, a built-in studio, sky or room, or
    /// the person's own HDR or EXR picture; its strength and turn once on.
    @ViewBuilder private func environmentRows(_ env: LitEnvironment?) -> some View {
        let shown = env.map { env in
            env.kind == .picture
                ? (env.picturePath.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }
                    ?? env.kind.title)
                : env.kind.title
        } ?? "Off"
        HStack(spacing: 4) {
            Color.clear.frame(width: 18, height: 18)
            PanelRowLabel(text: "Environment")
            Spacer(minLength: 0)
            VideoKit.Dropdown(
                label: "Light Environment", value: shown,
                choices: [.item("Off", isOn: env == nil) { editorState.setSceneEnvironment(nil) }]
                    + LitEnvironment.Kind.procedural.map { kind in
                        .item(kind.title, isOn: env?.kind == kind) { editorState.setSceneEnvironment(kind) }
                    }
                    + [.item("Your Own Picture…", isOn: env?.kind == .picture) {
                        editorState.chooseSceneEnvironmentPicture()
                    }])
                .frame(width: 132)
        }
        .frame(minHeight: 24)
        .panelReadout(shown)
        .playtestField("Light Environment")
        if let env {
            LightPlainRow(title: "Environment Strength", name: "Light Environment Strength",
                          value: env.intensity * 100, suffix: "%",
                          floor: 0, ceiling: LitEnvironment.mostIntensity * 100, step: 10) { v in
                editorState.setSceneEnvironment { $0.intensity = v / 100 }
            }
            LightPlainRow(title: "Environment Turn", name: "Light Environment Turn", value: env.turn, suffix: "°",
                          step: 15) { v in
                editorState.setSceneEnvironment { $0.turn = v }
            }
        }
    }

    /// The rim light: a switch, and its own angle, height, brightness,
    /// softness and colour once it is on. Its softness reads the key's until
    /// it is given its own.
    @ViewBuilder private func rimRows(_ rim: SceneRimLight?, keySoftness: Double) -> some View {
        HStack(spacing: 4) {
            Color.clear.frame(width: 18, height: 18)
            PanelRowLabel(text: "Rim Light")
            Spacer(minLength: 0)
            Toggle("", isOn: Binding(get: { rim != nil }, set: { editorState.turnRimLight(on: $0) }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .playtestControl("Rim Light", detail: rim != nil ? "on" : "off")
        }
        .frame(minHeight: 24)
        .playtestField("Light Rim")
        if let rim {
            LightPlainRow(title: "Rim Angle", name: "Light Rim Angle", value: rim.angle, suffix: "°", step: 5) { v in
                editorState.setRimLight { $0.angle = v }
            }
            LightPlainRow(title: "Rim Altitude", name: "Light Rim Altitude", value: rim.altitude, suffix: "°",
                          floor: SceneLight.lowestAltitude, ceiling: 90, step: 5) { v in
                editorState.setRimLight { $0.altitude = v }
            }
            LightPlainRow(title: "Rim Strength", name: "Light Rim Strength", value: rim.strength * 100, suffix: "%",
                          floor: 0, ceiling: 100, step: 5) { v in
                editorState.setRimLight { $0.strength = v / 100 }
            }
            LightPlainRow(title: "Rim Softness", name: "Light Rim Softness",
                          value: (rim.softness(withKey: keySoftness) * 100).rounded(), suffix: "%",
                          floor: 0, ceiling: 100, step: 5) { v in
                editorState.setRimLight { $0.softness = v / 100 }
            }
            HStack(spacing: 4) {
                Color.clear.frame(width: 18, height: 18)
                PanelRowLabel(text: "Rim Colour")
                Spacer(minLength: 0)
                ColorWellButton(hex: rim.colorHex, name: "Rim Colour", wellKey: "light-rim") { hex in
                    editorState.setRimLight { $0.colorHex = hex.uppercased() }
                    editorState.recordRecentColor(hex: hex)
                }
            }
            .frame(minHeight: 24)
            .playtestField("Light Rim Colour")
        }
    }

    /// The floor: Off or a finish, and its colour once it is down.
    @ViewBuilder private func floorRows(_ floor: SceneFloor?) -> some View {
        let shown = floor?.finish ?? "Off"
        HStack(spacing: 4) {
            Color.clear.frame(width: 18, height: 18)
            PanelRowLabel(text: "Floor")
            Spacer(minLength: 0)
            VideoKit.Dropdown(
                label: "Light Floor", value: shown,
                choices: [.item("Off", isOn: floor == nil) { editorState.setSceneFloor(gloss: nil) }]
                    + SceneFloor.finishes.map { row in
                        .item(row.title, isOn: floor != nil && shown == row.title) {
                            editorState.setSceneFloor(gloss: row.gloss)
                        }
                    })
                .frame(width: 112)
        }
        .frame(minHeight: 24)
        .panelReadout(shown)
        .playtestField("Light Floor")
        if let floor {
            HStack(spacing: 4) {
                Color.clear.frame(width: 18, height: 18)
                PanelRowLabel(text: "Floor Colour")
                Spacer(minLength: 0)
                ColorWellButton(hex: floor.colorHex, name: "Floor Colour", wellKey: "light-floor") { hex in
                    editorState.setSceneFloorColor(hex)
                }
            }
            .frame(minHeight: 24)
            .playtestField("Light Floor Colour")
            // A photographer's sweep: the floor curving up into the wall.
            LightPlainRow(title: "Sweep", name: "Light Floor Sweep", value: (floor.sweep ?? 0) * 100, suffix: "%",
                          floor: 0, ceiling: SceneFloor.mostSweep * 100, step: 5, offWhenNought: true) {
                editorState.setSceneFloorSweep($0 / 100)
            }
            let material = floor.material?.title ?? "None"
            HStack(spacing: 4) {
                Color.clear.frame(width: 18, height: 18)
                PanelRowLabel(text: "Floor Material")
                Spacer(minLength: 0)
                VideoKit.Dropdown(
                    label: "Light Floor Material", value: material,
                    choices: [.item("None", isOn: floor.material == nil) { editorState.setSceneFloorMaterial(nil) }]
                        + NaturalMaterial.allCases.filter { $0.fibreLook == nil }.map { m in
                            .item(m.title, isOn: floor.material == m) { editorState.setSceneFloorMaterial(m) }
                        })
                    .frame(width: 112)
            }
            .frame(minHeight: 24)
            .panelReadout(material)
            .playtestField("Light Floor Material")
        }
    }

    @ViewBuilder private func paintedRows(_ light: SceneLight) -> some View {
                HStack(spacing: 4) {
                    Color.clear.frame(width: 18, height: 18)
                    PanelRowLabel(text: "Shadow")
                    Spacer(minLength: 0)
                    ColorWellButton(hex: light.shadowColorHex, name: "Shadow", wellKey: "light-shadow") { hex in
                        editorState.setSceneLightShadowColor(hex)
                    }
                }
                .frame(minHeight: 24)
                .playtestField("Light Shadow")
                // The set dressed with light instead of props: off until a
                // step up turns one on at an amount that reads.
                ForEach(Self.ambience, id: \.property) { row in
                    LightValueRow(title: row.title, property: row.property, suffix: "%",
                                  floor: 0, ceiling: 100, step: 5, percent: true, offWhenNought: true)
                }
                // Shafts of light from where the light stands, cut by the
                // pieces; their length and colour only once there are some.
                LightValueRow(title: "Shafts", property: .lightShafts, suffix: "%",
                              floor: 0, ceiling: 100, step: 5, percent: true, offWhenNought: true)
                if light.hasShafts {
                    LightValueRow(title: "Length", property: .lightShaftLength, suffix: "%",
                                  floor: 0, ceiling: 100, step: 5, percent: true)
                    HStack(spacing: 4) {
                        Color.clear.frame(width: 18, height: 18)
                        PanelRowLabel(text: "Rays")
                        Spacer(minLength: 0)
                        ColorWellButton(hex: light.shaftColorHex, name: "Rays", wellKey: "light-shafts") { hex in
                            editorState.setSceneLightShaftColor(hex)
                        }
                    }
                    .frame(minHeight: 24)
                    .playtestField("Light Rays")
                }
    }
}

/// One of a real light's unkeyed numbers (its dust, the spot's cone, the
/// rim light's values): name, value, arrows to step it.
private struct LightPlainRow: View {
    let title: String
    /// The row's name for walks: "<name>" and "<name> Value".
    let name: String
    /// As the box shows it: degrees, or a percentage.
    let value: Double
    let suffix: String
    var floor: Double?
    var ceiling: Double?
    let step: Double
    /// Reads Off at nought.
    var offWhenNought = false
    let set: (Double) -> Void

    var body: some View {
        let shown = value.isFinite ? value.rounded() : 0
        let off = offWhenNought && shown <= 0
        HStack(spacing: 4) {
            Color.clear.frame(width: 18, height: 18)
            PanelNumberField(
                showing: off ? .standIn("Off") : .number(SpaceRowText.text(shown)),
                label: title,
                suffix: off ? nil : suffix,
                width: .flexible(least: 60),
                floor: floor.map { CGFloat($0) },
                ceiling: ceiling.map { CGFloat($0) },
                playtest: (title, "Light"),
                stepEach: { direction, coarse in
                    set(shown + Double(direction) * (coarse ? step * 3 : step))
                },
                spell: { SpaceRowText.text(Double($0)) },
                look: .well,
                land: { typed in
                    set(Double(typed))
                    return nil
                })
                .frame(maxWidth: .infinity)
                .panelReadout(off ? "Off" : SpaceRowText.text(shown))
                .playtestField("\(name) Value")
        }
        .frame(minHeight: 24)
        .playtestField(name)
    }
}

/// One of the light's numbers: a key diamond in a video (the light keys the
/// way the camera does, its keys on the Camera row), name, value at the
/// playhead, arrows to step it.
private struct LightValueRow: View {
    @Environment(EditorState.self) private var editorState
    let title: String
    let property: MotionProperty
    let suffix: String
    let floor: CGFloat?
    let ceiling: CGFloat?
    let step: Double
    var percent = false
    /// Reads Off at nought, and a step up from there turns it on at the
    /// amount that reads (`SceneLight.onAmount`): one step, not twelve.
    var offWhenNought = false
    @State private var isHovering = false

    /// As the box shows it: degrees, or a percentage.
    private var value: Double {
        let raw = editorState.sceneLightValue(property) ?? 0
        return percent ? raw * 100 : raw
    }

    private func set(_ shown: Double) {
        editorState.setSceneLightValue(property, percent ? shown / 100 : shown)
    }

    var body: some View {
        HStack(spacing: 4) {
            if editorState.documentHasTime {
                let state = editorState.sceneLightKeyDiamond(property)
                Button {
                    editorState.toggleSceneLightKey(property)
                } label: {
                    VideoKit.KeyDiamond(state: kitState(state), isHovering: isHovering)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .playtestHover("Key Light \(title)") { isHovering = $0 }
                .panelHelp(help(state))
                .accessibilityLabel(help(state))
                .playtestControl("Key", detail: "Light \(title)")
            } else {
                Color.clear.frame(width: 18, height: 18)
            }
            PanelNumberField(
                showing: offWhenNought && value <= 0 ? .standIn("Off") : .number(SpaceRowText.text(value)),
                label: title,
                suffix: offWhenNought && value <= 0 ? nil : suffix,
                width: .flexible(least: 60),
                floor: floor,
                ceiling: ceiling,
                playtest: (title, "Light"),
                stepEach: { direction, coarse in
                    if offWhenNought, value <= 0, direction > 0 {
                        set(SceneLight.onAmount(property) * 100)
                        return
                    }
                    set(value + Double(direction) * (coarse ? step * 3 : step))
                },
                spell: { SpaceRowText.text(Double($0)) },
                look: .well,
                land: { typed in
                    set(Double(typed))
                    return nil
                })
                .frame(maxWidth: .infinity)
                .panelReadout(offWhenNought && value <= 0 ? "Off" : SpaceRowText.text(value))
                .playtestField("Light \(title) Value")
        }
        .frame(minHeight: 24)
        .playtestField("Light \(title)")
    }

    private func kitState(_ state: KeyDiamond) -> VideoKit.KeyState {
        switch state {
        case .dormant: .dormant
        case .betweenKeys: .armed
        case .onKey: .onKey
        }
    }

    private func help(_ state: KeyDiamond) -> String {
        let name = "light \(title.lowercased())"
        return switch state {
        case .dormant: "Animate \(name) from here"
        case .betweenKeys: "Add a \(name) key here"
        case .onKey: "Remove this \(name) key"
        }
    }
}

extension EditorState {
    /// The scene light rendered as a real light of `kind`, or as the painted
    /// Global Light for nil. One undo step.
    func setSceneLightKind(_ kind: LitLight.Kind?) {
        // The studio is a window light with a whole room round it: picking
        // Window then means a plain one.
        if kind == .area, document?.light?.isStudio == true {
            perform { doc in
                doc.light = .standard
                doc.setLightKind(kind)
            }
            return
        }
        guard document?.light?.real != kind || document?.light == nil || document?.hasDaylight == true else { return }
        perform { $0.setLightKind(kind) }
    }

    /// The whole photographer's studio in one step: soft boxes over a dark
    /// floor that catches reflections and a soft shadow.
    func setSceneStudioLight() {
        guard document?.light?.isStudio != true else { return }
        perform { $0.setStudioLight() }
    }

    /// How much dust floats in a real light's air, 0 to 1. One undo step.
    func setSceneLightDust(_ dust: Double) {
        guard dust.isFinite else { return }
        perform { $0.setLightValue(\.dust, dust) }
    }

    /// A real spot's cone, in degrees. One undo step.
    func setSceneLightCone(_ degrees: Double) {
        guard degrees.isFinite, document?.light?.cone != degrees else { return }
        perform { $0.setLightCone(degrees) }
    }

    /// The rim light switched on (mirrored from the key) or taken away. One
    /// undo step.
    func turnRimLight(on: Bool) {
        guard (document?.light?.rim != nil) != on else { return }
        perform { $0.setRimLight(on: on) }
    }

    /// One of the rim light's values changed. One undo step.
    func setRimLight(_ change: @escaping (inout SceneRimLight) -> Void) {
        perform { $0.setRimLight(change) }
    }

    /// The floor put down at a finish's gloss, or taken up for nil. One undo
    /// step.
    func setSceneFloor(gloss: Double?) {
        guard let gloss else {
            guard document?.light?.floor != nil else { return }
            perform { $0.setFloor(on: false) }
            return
        }
        perform { $0.setFloor { $0.gloss = gloss } }
    }

    /// How far the floor curves up into the wall (0 a corner). One undo step.
    func setSceneFloorSweep(_ share: Double) {
        guard share.isFinite else { return }
        perform { $0.setFloor { $0.sweep = share } }
    }

    /// The floor made of a real material, or its plain finish again for
    /// nil. One undo step.
    func setSceneFloorMaterial(_ material: NaturalMaterial?) {
        guard document?.light?.floor?.material != material else { return }
        perform { $0.setFloor { $0.material = material } }
    }

    /// The light all round the set made a built-in kind, or taken away for
    /// nil. One undo step.
    func setSceneEnvironment(_ kind: LitEnvironment.Kind?) {
        guard document?.light?.environment?.kind != kind || (kind == nil) != (document?.light?.environment == nil)
        else { return }
        perform { $0.setEnvironment(kind) }
    }

    /// One of the environment's numbers changed. One undo step.
    func setSceneEnvironment(_ change: @escaping (inout LitEnvironment) -> Void) {
        perform { $0.setEnvironment(change) }
    }

    /// The person's own HDR or EXR picture of a place, picked in an Open
    /// panel and put round the set. One undo step; nothing where they cancel.
    func chooseSceneEnvironmentPicture() {
        #if PHOTONZ_PLAYTEST
        // A walk cannot click inside an Open panel: it names the file instead.
        if let picked = playtestImportPicks?.first {
            playtestImportPicks = nil
            perform { $0.setEnvironment(picture: picked.path) }
            return
        }
        if PlaytestHarness.isDrivingAWalk {
            NSLog("Environment > Your Own Picture… under a walk with no importPicks step: no Open panel shown")
            return
        }
        #endif
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "hdr"), UTType(filenameExtension: "exr")]
            .compactMap { $0 }
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = "Use"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        perform { $0.setEnvironment(picture: url.path) }
    }

    func setSceneFloorColor(_ hex: String) {
        perform { $0.setFloor { $0.colorHex = hex.uppercased() } }
        recordRecentColor(hex: hex)
    }

    /// The scene light switched on as standard, or taken away. One undo step.
    func turnSceneLight(on: Bool) {
        guard (document?.light != nil) != on else { return }
        perform { $0.turnLight(on: on) }
    }

    /// One of the light's four numbers at the playhead, where its keys have
    /// it.
    func sceneLightValue(_ property: MotionProperty) -> Double? {
        document?.lightValue(property, atDocumentTimeMS: documentTimeMS)
    }

    /// A light number typed or stepped: a key at the playhead where it is
    /// keyed, the light's own value otherwise.
    func setSceneLightValue(_ property: MotionProperty, _ value: Double) {
        guard value.isFinite else { return }
        let time = documentTimeMS
        // The hours pass evenly unless a key is told otherwise.
        let ease = property == .lightHour ? nil : newKeyEaseToWrite
        perform { $0.setLightValue(property, value, atDocumentTimeMS: time, ease: ease) }
    }

    func sceneLightKeyDiamond(_ property: MotionProperty) -> KeyDiamond {
        document?.lightKeyDiamond(property, atDocumentTimeMS: documentTimeMS) ?? .dormant
    }

    func toggleSceneLightKey(_ property: MotionProperty) {
        guard documentHasTime else { return }
        let time = documentTimeMS
        let ease = property == .lightHour ? nil : newKeyEaseToWrite
        perform { $0.toggleLightKey(property, atDocumentTimeMS: time, ease: ease) }
    }

    func setSceneLightShadowColor(_ hex: String) {
        perform { $0.setLightShadowColor(hex) }
        recordRecentColor(hex: hex)
    }

    func setSceneLightShaftColor(_ hex: String) {
        perform { $0.setLightShaftColor(hex) }
        recordRecentColor(hex: hex)
    }

    func setCameraFocus(depth: Double?, blur: Double?) {
        perform { $0.setCameraFocus(depth: depth, blur: blur) }
    }
}
