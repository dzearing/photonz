import PhotonzCore
import SwiftUI

/// **Light**: the one light the scene is lit by, a setting of the frame like
/// the Camera above it (`SceneLight`). Click empty canvas and the panel shows
/// both. Off, it is one switch; on, Photoshop's Global Light (Angle and
/// Altitude) and how soft and how dark its shadows are, and their colour.
struct LightInspector: View {
    @Environment(EditorState.self) private var editorState

    static let sectionHelp = "Layers moved forward in depth cast shadows from this light onto the layers "
        + "behind them. Angle and Altitude are where it shines from."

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
                LightValueRow(title: "Angle", value: light.angle, suffix: "°", path: \.angle,
                              floor: nil, ceiling: nil, step: 5)
                LightValueRow(title: "Altitude", value: light.altitude, suffix: "°", path: \.altitude,
                              floor: CGFloat(SceneLight.lowestAltitude), ceiling: 90, step: 5)
                LightValueRow(title: "Softness", value: light.softness * 100, suffix: "%", path: \.softness,
                              floor: 0, ceiling: 100, step: 5, percent: true)
                LightValueRow(title: "Strength", value: light.strength * 100, suffix: "%", path: \.strength,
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
            }
        }
        .padding(.horizontal, EditorChromeLayout.panelEdgeInset)
        .padding(.vertical, 6)
    }
}

/// One of the light's numbers: name, value, arrows to step it.
private struct LightValueRow: View {
    @Environment(EditorState.self) private var editorState
    let title: String
    /// As the box shows it: degrees, or a percentage.
    let value: Double
    let suffix: String
    let path: WritableKeyPath<SceneLight, Double>
    let floor: CGFloat?
    let ceiling: CGFloat?
    let step: Double
    var percent = false

    private func set(_ shown: Double) {
        editorState.setSceneLightValue(path, percent ? shown / 100 : shown)
    }

    var body: some View {
        HStack(spacing: 4) {
            Color.clear.frame(width: 18, height: 18)
            PanelNumberField(
                showing: .number(SpaceRowText.text(value)),
                label: title,
                suffix: suffix,
                width: .flexible(least: 60),
                floor: floor,
                ceiling: ceiling,
                playtest: (title, "Light"),
                stepEach: { direction, coarse in
                    set(value + Double(direction) * (coarse ? step * 3 : step))
                },
                spell: { SpaceRowText.text(Double($0)) },
                look: .well,
                land: { typed in
                    set(Double(typed))
                    return nil
                })
                .frame(maxWidth: .infinity)
                .panelReadout(SpaceRowText.text(value))
                .playtestField("Light \(title) Value")
        }
        .frame(minHeight: 24)
        .playtestField("Light \(title)")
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

    func setSceneLightValue(_ path: WritableKeyPath<SceneLight, Double>, _ value: Double) {
        guard value.isFinite else { return }
        perform { $0.setLightValue(path, value) }
    }

    func setSceneLightShadowColor(_ hex: String) {
        perform { $0.setLightShadowColor(hex) }
        recordRecentColor(hex: hex)
    }

    func setCameraFocus(depth: Double?, blur: Double?) {
        perform { $0.setCameraFocus(depth: depth, blur: blur) }
    }
}
