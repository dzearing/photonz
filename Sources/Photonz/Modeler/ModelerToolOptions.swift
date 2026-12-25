import PhotonzCore
import SwiftUI

// What the modelling tool in hand can be set to, shown the moment it is picked
// (`modeler.html`, "Tool options"): a capsule in the tool bar's glass just over
// it, as the picture tools have (`ToolSettingsCapsule`, UX-PATTERNS D15), and
// the same rows in Properties. Nothing at all for a tool with none. It stands
// clear of what is in hand, and where a face fills the view it is a strip along
// the top with the view starting under it (`ModelerOptionsPlace`).

struct ModelerToolOptions: View {
    let controller: ModelerController
    /// The size the options came out at when the tool was picked, and the
    /// widest they have been: they grow to the right of where they opened.
    @State private var opening: (tool: ModelerTool, size: CGSize)?
    @State private var widest: [ModelerTool: Double] = [:]

    /// The mock's capsule: 28 point controls with 5 over and under.
    static let height: CGFloat = 38

    /// The width with every choice's boxes showing, measured in the app.
    private static func room(_ tool: ModelerTool) -> Double {
        switch tool {
        case .offset: 520
        case .bevel: 560
        default: 0
        }
    }

    var body: some View {
        let tool = controller.session.tool, options = controller.session.options
        GeometryReader { geo in
            if !options.isEmpty {
                let size = opening?.tool == tool ? opening?.size ?? .zero : .zero, room = max(Self.room(tool), widest[tool] ?? 0)
                let place = controller.optionsPlace
                let at = place.frame(size, room: room, in: geo.size, bar: ModelingView.barHeight, foot: ModelingView.barFoot,
                                     top: ModelerViewportHeader.height)
                let key = ModelerController.OptionsKey(
                    tool: tool, picks: controller.session.picks, working: controller.optionsWorking, cameraRests: controller.cameraRests,
                    area: geo.size, panes: controller.view.layout == .four ? 4 : 1, active: controller.view.active, opening: size, room: room)
                capsule(options, strip: place == .strip, width: geo.size.width,
                        lead: ModelerOptionsPlace.overBar.frame(size, room: room, in: geo.size, bar: 0, foot: 0, top: 0).minX)
                    .offset(x: at.minX, y: at.minY)
                    .opacity(size == .zero ? 0 : 1)
                    .animation(.easeOut(duration: 0.18), value: place)
                    .onChange(of: key, initial: true) { old, new in controller.placeOptions(new, was: old) }
                    .id(tool)
            }
        }
    }

    private func capsule(_ options: [ModelerOption], strip: Bool, width: CGFloat, lead: CGFloat) -> some View {
        HStack(spacing: 16) {
            ForEach(options, id: \.self) { option in
                HStack(spacing: 8) {
                    Text(option.title)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.primary)
                        .fixedSize()
                    ModelerOptionControl(option: option, controller: controller, inCapsule: true)
                }
                .playtestField("Tool \(option.title)")
            }
        }
        .padding(.horizontal, 16)
        .frame(height: Self.height)
        .fixedSize()
        // Its own size, whichever way it stands.
        .onGeometryChange(for: CGSize.self, of: { $0.size }) { made in
            let tool = controller.session.tool
            if opening?.tool != tool { opening = (tool, made) }
            widest[tool] = max(widest[tool] ?? 0, made.width)
        }
        // Opened in the middle, and grown to the right from there.
        .padding(.leading, strip ? lead : 0)
        .frame(width: strip ? width : nil, alignment: .leading)
        // The bar's glass, a little fuller: its words are small, and a pale
        // model showing through left them grey on grey.
        .glassEffect(.regular.tint(Color(nsColor: .windowBackgroundColor).opacity(0.4)), in: .rect(cornerRadius: strip ? 0 : Self.height / 2))
        .contentShape(.rect(cornerRadius: strip ? 0 : Self.height / 2))
        .playtestHover("Tool options") { controller.optionsHovered($0) }
        .onDisappear { controller.optionsHovered(false) }
        .playtestControl("Tool options", detail: controller.optionsPlace.rawValue)
    }
}

/// The same settings in Properties, over what is picked.
struct ModelerToolOptionRows: View {
    let controller: ModelerController

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(controller.session.options, id: \.self) { option in
                VideoKit.FieldRow(label: option.title) {
                    ModelerOptionControl(option: option, controller: controller, inCapsule: false)
                }
                .playtestField("Modeler Tool \(option.title)")
            }
        }
        .padding(.horizontal, EditorChromeLayout.panelEdgeInset)
        .padding(.vertical, 6)
    }
}

/// One setting's control.
struct ModelerOptionControl: View {
    let option: ModelerOption
    let controller: ModelerController
    let inCapsule: Bool

    private var units: ModelerUnits { controller.view.units }

    var body: some View {
        let s = controller.session
        switch option {
        case .corners:
            choice([(false, "Sharp"), (true, "Round")], s.roundsCorners) { on in controller.change { $0.setRoundCorners(on) } }
        case .radius:
            HStack(spacing: 8) {
                length({ $0.cornerNow.radius }, follows: s.cornerRadius == nil, clear: { controller.change { $0.setCornerRadius(nil) } }) { r in
                    controller.change { $0.setCornerRadius(r) }
                }
                if s.cornerNow.isHeld { largest }
            }
        case .distance:
            length({ $0.offsetAmount }, signed: true) { d in controller.change { $0.setOffsetDistance(d) } }
        case .shape:
            choice([(.round, "Round"), (.bevel, "Bevel")], s.bevelShape) { shape in controller.change { $0.setBevelShape(shape) } }
        case .size:
            HStack(spacing: 8) {
                length({ $0.bevelAmount }) { d in controller.change { $0.setBevelSize(d) } }
                if s.bevelIsHeld { largest }
            }
        case .steps:
            number("\(s.bevelSegments ?? 1)", Double(s.bevelSegments ?? 1), floor: 1, ceiling: 64, step: 1) { n in
                controller.change { $0.setBevelSteps(Int(n.rounded())) }
            }
        case .profile:
            number("\(Int((s.bevelProfile * 100).rounded()))", s.bevelProfile * 100, suffix: "%", floor: 0, ceiling: 100, step: 5) { p in
                controller.change { $0.setBevelProfile(p / 100) }
            }
        case .turns:
            number(String(format: "%g", abs(s.turnsNow)), abs(s.turnsNow), step: 0.5, whole: false) { t in
                controller.change { $0.setTurns(t) }
            }
        case .winds:
            choice([(true, "Left"), (false, "Right")], s.turnsNow < 0) { left in controller.change { $0.setWindsLeft(left) } }
        case .hold:
            choice([(.level, "Level"), (.follow, "Turn")], s.sweepHold) { hold in controller.change { $0.setSweepHold(hold) } }
        }
    }

    /// The number is the largest that fits, not the one asked for.
    private var largest: some View {
        Text("Largest")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.primary)
            .fixedSize()
            .help("The largest that fits here")
            .playtestControl("\(name) held", detail: "Largest")
    }

    private var name: String { (inCapsule ? "Tool " : "Modeler Tool ") + option.title }

    @ViewBuilder private func choice<V: Hashable>(_ choices: [(V, String)], _ now: V, pick: @escaping (V) -> Void) -> some View {
        let control = SegmentedControl(option.title, selection: now,
                                       options: choices.map { .init($0.0, $0.1, help: option.help) },
                                       size: .small, form: inCapsule ? .natural : .fill, pick: pick)
        if inCapsule { control.controlSize(.small).fixedSize() } else { control }
    }

    /// A length in the model's unit: a bare number is in it, 2' or 300mm convert.
    private func length(_ value: @escaping (ModelerSession) -> Double, follows: Bool = false, signed: Bool = false, clear: (() -> Void)? = nil,
                        land: @escaping (Double) -> Void) -> some View {
        let units = units, per = units.unit.metres
        let metres = value(controller.session), shown = units.number(metres)
        return PanelNumberField(
            showing: .number(shown), label: option.title, identity: controller.session.tool, leading: "", suffix: units.fieldMark,
            width: inCapsule ? .fixed(46) : .flexible(least: 60), floor: signed ? nil : 0, help: option.help, isFollowing: follows,
            playtest: (name, "Modeler"), clear: clear,
            stepEach: { direction, coarse in
                let step = units.unit == .feetAndInches ? (coarse ? 0.3048 : 0.0254)
                    : units.unit == .metres ? (coarse ? 0.1 : 0.01) : per * (coarse ? 10 : 1)
                land(max(metres + Double(direction) * step, 0))
            },
            spell: { units.number(abs(Double($0)) * per) },
            look: .well,
            read: { text in units.length(text).map { CGFloat($0 / per) } },
            land: { typed in
                let v = Double(typed) * per
                if v.isFinite { land(v) }
                // What it came out at: held to what fits, or without its minus.
                return .number(units.number(value(controller.session)))
            })
        .frame(maxWidth: inCapsule ? nil : .infinity)
    }

    private func number(_ shown: String, _ value: Double, suffix: String? = nil, floor: Double? = nil, ceiling: Double? = nil, step: Double,
                        whole: Bool = true, land: @escaping (Double) -> Void) -> some View {
        PanelNumberField(
            showing: .number(shown), label: option.title, identity: controller.session.tool, leading: "", suffix: suffix,
            width: inCapsule ? .fixed(30) : .flexible(least: 60), floor: floor.map { CGFloat($0) }, ceiling: ceiling.map { CGFloat($0) },
            wholeNumbers: whole, help: option.help, playtest: (name, "Modeler"),
            stepEach: { direction, coarse in
                let next = value + Double(direction) * step * (coarse ? 10 : 1)
                land(min(max(next, floor ?? step), ceiling ?? .infinity))
            },
            spell: { whole ? "\(Int($0.rounded()))" : String(format: "%g", abs(Double($0))) },
            look: .well,
            land: { typed in
                land(Double(typed))
                return nil
            })
        .frame(maxWidth: inCapsule ? nil : .infinity)
    }
}
