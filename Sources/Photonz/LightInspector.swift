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
        + "the set with light from the same side, drifting slowly."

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
                LightValueRow(title: "Angle", property: .lightAngle, suffix: "°",
                              floor: nil, ceiling: nil, step: 5)
                LightValueRow(title: "Altitude", property: .lightAltitude, suffix: "°",
                              floor: CGFloat(SceneLight.lowestAltitude), ceiling: 90, step: 5)
                LightValueRow(title: "Softness", property: .lightSoftness, suffix: "%",
                              floor: 0, ceiling: 100, step: 5, percent: true)
                LightValueRow(title: "Strength", property: .lightStrength, suffix: "%",
                              floor: 0, ceiling: 100, step: 5, percent: true)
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
            }
        }
        .padding(.horizontal, EditorChromeLayout.panelEdgeInset)
        .padding(.vertical, 6)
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

/// Depth of field on the Camera section: the depth that stays sharp and how
/// much the rest blurs, After Effects' Focus Distance and Blur Level.
struct CameraFocusRows: View {
    @Environment(EditorState.self) private var editorState

    var body: some View {
        let focus = editorState.document?.camera?.focus
        VStack(alignment: .leading, spacing: 2) {
            row("Focus", value: focus?.depth, suffix: "px", floor: nil) { editorState.setCameraFocus(depth: $0, blur: nil) }
            row("Blur Level", value: focus?.amount ?? 0, suffix: nil, floor: 0) {
                editorState.setCameraFocus(depth: nil, blur: $0)
            }
        }
    }

    private func row(_ title: String, value: Double?, suffix: String?, floor: CGFloat?,
                     land: @escaping (Double) -> Void) -> some View {
        HStack(spacing: 4) {
            Color.clear.frame(width: 18, height: 18)
            PanelNumberField(
                showing: value.map { .number(SpaceRowText.text($0)) } ?? .standIn("Off"),
                label: title,
                suffix: value == nil ? nil : suffix,
                width: .flexible(least: 60),
                floor: floor,
                playtest: (title, "Camera"),
                spell: { SpaceRowText.text(Double($0)) },
                look: .well,
                land: { typed in
                    land(Double(typed))
                    return nil
                })
                .frame(maxWidth: .infinity)
                .panelReadout(value.map(SpaceRowText.text) ?? "Off")
                .playtestField("\(title) Value")
        }
        .frame(minHeight: 24)
        .playtestField(title)
    }
}

extension EditorState {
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

    func setCameraFocus(depth: Double?, blur: Double?) {
        perform { $0.setCameraFocus(depth: depth, blur: blur) }
    }
}
