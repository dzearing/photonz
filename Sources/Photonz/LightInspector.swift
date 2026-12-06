import PhotonzCore
import SwiftUI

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
        + "other layer stands in front of it, and the light shines through dusty air onto them."

    /// The kinds the Kind dropdown offers: the painted Global Light, then
    /// the real ones.
    static let kinds: [(title: String, kind: LitLight.Kind?)] = [
        ("Global", nil), ("Spot", .spot), ("Bulb", .omni), ("Sun", .sun), ("Window", .area),
    ]

    static func title(_ kind: LitLight.Kind?) -> String {
        kinds.first { $0.kind == kind }?.title ?? "Global"
    }

    static let ambience: [(title: String, property: MotionProperty)] = [
        ("Window", .lightWindow), ("Shimmer", .lightShimmer), ("Bounce", .lightBounce), ("Haze", .lightHaze),
    ]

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
                        label: "Light Kind", value: Self.title(light.real),
                        choices: Self.kinds.map { row in
                            .item(row.title, isOn: row.kind == light.real) { editorState.setSceneLightKind(row.kind) }
                        })
                        .frame(width: 112)
                }
                .frame(minHeight: 24)
                .panelReadout(Self.title(light.real))
                .playtestField("Light Kind")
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
        .padding(.horizontal, EditorChromeLayout.panelEdgeInset)
        .padding(.vertical, 6)
    }

    /// A real light's air and colour: how hazy the room is, how much dust
    /// floats in it, and the light's colour. Its shadows are its own, so
    /// none of the painted light's dressing applies.
    @ViewBuilder private func realRows(_ light: SceneLight) -> some View {
        LightValueRow(title: "Haze", property: .lightHaze, suffix: "%",
                      floor: 0, ceiling: 100, step: 5, percent: true, offWhenNought: true)
        LightDustRow(dust: light.dust)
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

/// How much dust floats in a real light's air, as a percentage: the motes
/// its beam picks out.
private struct LightDustRow: View {
    @Environment(EditorState.self) private var editorState
    let dust: Double

    var body: some View {
        let shown = (dust * 100).rounded()
        HStack(spacing: 4) {
            Color.clear.frame(width: 18, height: 18)
            PanelNumberField(
                showing: shown <= 0 ? .standIn("Off") : .number(SpaceRowText.text(shown)),
                label: "Dust",
                suffix: shown <= 0 ? nil : "%",
                width: .flexible(least: 60),
                floor: 0,
                ceiling: 100,
                playtest: ("Dust", "Light"),
                stepEach: { direction, coarse in
                    editorState.setSceneLightDust((shown + Double(direction) * (coarse ? 15 : 5)) / 100)
                },
                spell: { SpaceRowText.text(Double($0)) },
                look: .well,
                land: { typed in
                    editorState.setSceneLightDust(Double(typed) / 100)
                    return nil
                })
                .frame(maxWidth: .infinity)
                .panelReadout(shown <= 0 ? "Off" : SpaceRowText.text(shown))
                .playtestField("Light Dust Value")
        }
        .frame(minHeight: 24)
        .playtestField("Light Dust")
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
        guard document?.light?.real != kind || document?.light == nil else { return }
        perform { $0.setLightKind(kind) }
    }

    /// How much dust floats in a real light's air, 0 to 1. One undo step.
    func setSceneLightDust(_ dust: Double) {
        guard dust.isFinite else { return }
        perform { $0.setLightValue(\.dust, dust) }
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
        let ease = newKeyEaseToWrite
        perform { $0.setLightValue(property, value, atDocumentTimeMS: time, ease: ease) }
    }

    func sceneLightKeyDiamond(_ property: MotionProperty) -> KeyDiamond {
        document?.lightKeyDiamond(property, atDocumentTimeMS: documentTimeMS) ?? .dormant
    }

    func toggleSceneLightKey(_ property: MotionProperty) {
        guard documentHasTime else { return }
        let time = documentTimeMS
        let ease = newKeyEaseToWrite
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
