import AppKit
import Observation
import PhotonzCore
import SwiftUI

// The sculpting bar (`modeler.html`, "Clay you can push and pull"): what is
// done to clay every day by name, and Brushes, which opens all the rest at
// once, each by its name and a mark it really made. The four last used stood
// beside it as pictures until 2026-12-26: the user could not see which of them
// pushed or pulled.

// MARK: - The pictures

/// Every brush's picture, and every texture's, laid by the brush itself
/// (`SculptSample`) off the main thread when sculpting starts, and kept:
/// about seven seconds of one core, shared out, and three megabytes.
@MainActor
@Observable
final class SculptSamples {
    static let shared = SculptSamples()
    /// How big one is in the chooser, points.
    nonisolated static let size = CGSize(width: 78, height: 52)
    /// How big a texture is in the gallery, points.
    nonisolated static let textureSize = CGSize(width: 96, height: 72)

    private(set) var pictures: [SculptTool: CGImage] = [:]
    private(set) var textures: [SculptTextureKind: CGImage] = [:]
    @ObservationIgnored private var isStarted = false
    private enum Shown { case tool(SculptTool), texture(SculptTextureKind) }
    /// Those not begun yet, the next first.
    @ObservationIgnored private var waiting: [Shown] = []

    /// The textures are being looked at: they come before the brushes.
    func startTextures() {
        start()
        waiting = waiting.filter { if case .texture = $0 { true } else { false } } + waiting.filter { if case .tool = $0 { true } else { false } }
    }

    /// Begins them, the ones looked at first soonest.
    func start() {
        guard !isStarted else { return }
        isStarted = true
        // Texturing's own is the texture in hand's.
        waiting = SculptSample.tools.filter { $0 != .texturing }.map(Shown.tool) + SculptTextureKind.allCases.map(Shown.texture)
        Task(priority: .userInitiated) {
            await withTaskGroup(of: (Shown, CGImage?).self) { group in
                @MainActor func next() {
                    guard !waiting.isEmpty else { return }
                    let one = waiting.removeFirst()
                    group.addTask {
                        switch one {
                        case .tool(let tool): (one, Self.image(SculptSample.picture(tool, width: Int(Self.size.width) * 2, height: Int(Self.size.height) * 2)))
                        case .texture(let kind): (one, Self.made(.made(kind)))
                        }
                    }
                }
                // Three at once: a hand may already be sculpting.
                for _ in 0..<3 { next() }
                for await (one, picture) in group {
                    switch one {
                    case .tool(let tool): pictures[tool] = picture
                    case .texture(let kind): textures[kind] = picture
                    }
                    next()
                }
            }
        }
    }

    nonisolated static func made(_ texture: SculptTextureChoice) -> CGImage? {
        image(SculptSample.picture(texture, width: Int(textureSize.width) * 2, height: Int(textureSize.height) * 2))
    }

    nonisolated static func image(_ picture: SculptPicture?) -> CGImage? {
        guard let p = picture, let data = CGDataProvider(data: Data(p.bytes) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: p.width, height: p.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: p.width * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: data,
                       decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

// MARK: - Which one the keyboard is on

/// The open chooser: the arrow keys move between its brushes, Return takes
/// the one reached, a brush's own letter takes that one, Escape closes it.
@MainActor
@Observable
final class SculptChooser {
    private(set) var isOpen = false
    private(set) var highlight: SculptTool?
    @ObservationIgnored private var keys: Any?
    @ObservationIgnored private weak var sculpting: ModelerSculpting?

    func set(open: Bool, for sculpting: ModelerSculpting) {
        guard open != isOpen else { return }
        isOpen = open
        self.sculpting = sculpting
        highlight = nil
        if open {
            SculptSamples.shared.start()
            keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                MainActor.assumeIsolated { self?.took(event) ?? false } ? nil : event
            }
        } else if let watch = keys {
            NSEvent.removeMonitor(watch)
            keys = nil
        }
    }

    /// `showing`: Texturing picked by its picture shows its textures next, in
    /// the same place.
    func take(_ tool: SculptTool, showing: Bool = false) {
        guard let sculpting else { return }
        set(open: false, for: sculpting)
        sculpting.take(tool)
        if showing, tool == .texturing { sculpting.gallery.open(at: .brushes, for: sculpting) }
    }

    /// True when the open chooser had a use for the key. A key reaches it two
    /// ways: through its own watch when its popover has the keyboard, and from
    /// the modelling view (`ModelerController.keyDown`) when the window has,
    /// which is offered every key there first and would leave sculpting on an
    /// Escape meant for the chooser.
    func took(_ event: NSEvent) -> Bool {
        guard isOpen, let sculpting, event.modifierFlags.isDisjoint(with: [.command, .option, .control]) else { return false }
        let code = event.keyCode, letter = event.charactersIgnoringModifiers?.first
        let all = SculptSample.tools
        switch BrushChooserKey(keyCode: code) {
        case .arrow(let arrow):
            let from = all.firstIndex(of: highlight ?? sculpting.desk.tool)
            if let to = BrushLibrary.step(from: from, arrow, count: all.count, columns: SculptGroup.chooserColumns) { highlight = all[to] }
        case .pick: if let highlight { take(highlight, showing: true) } else { set(open: false, for: sculpting) }
        case .close: set(open: false, for: sculpting)
        case nil:
            guard let letter, let tool = SculptTool.tool(forLetter: letter) else { return false }
            take(tool)
        }
        return true
    }
}

// MARK: - On the bar

/// Opens every brush.
struct SculptBrushesButton: View {
    let sculpting: ModelerSculpting

    private var isOpen: Binding<Bool> {
        Binding(get: { sculpting.chooser.isOpen || sculpting.gallery.place == .brushes }, set: { open in
            sculpting.chooser.set(open: open, for: sculpting)
            if !open { sculpting.gallery.close(.brushes) }
        })
    }

    var body: some View {
        // A brush that has no button of its own is in hand here.
        let other = SculptTool.bar.contains(sculpting.desk.tool) ? nil : sculpting.desk.tool
        Button { isOpen.wrappedValue.toggle() } label: {
            SculptBarLabel(title: "Brushes", isOn: other != nil, isPressed: isOpen.wrappedValue, opens: true) {
                if let other { SculptMarkShape(tool: other).glyph } else {
                    Image(systemName: "paintbrush.pointed").font(.system(size: 13, weight: .medium)).frame(width: SculptTool.markSide)
                }
            }
        }
        .buttonStyle(.plain)
        .fixedSize()
        .toolTip("Brushes", detail: "Every brush, by the mark it makes", fallback: "Every brush, by the mark it makes")
        .accessibilityLabel("Brushes")
        .accessibilityValue(other?.title ?? "")
        .tutorialAnchor(.clayBrushes)
        .playtestControl("Brushes", detail: "Modeler tool bar")
        .popover(isPresented: isOpen, arrowEdge: .top) {
            if sculpting.gallery.place == .brushes { SculptTextureGrid(sculpting: sculpting) } else { SculptBrushGrid(sculpting: sculpting) }
        }
        .onDisappear { isOpen.wrappedValue = false }
    }
}

/// A picture and a name in a capsule, filled while it is in hand or on.
struct SculptBarLabel<Mark: View>: View {
    let title: String
    let isOn: Bool
    var isPressed = false
    var opens = false
    @ViewBuilder let mark: Mark

    var body: some View {
        HStack(spacing: 5) {
            mark
            Text(title).font(.system(size: 13, weight: .medium))
            if opens { Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).opacity(0.7) }
        }
        .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .padding(.horizontal, 9)
        .frame(height: 28)
        .background(Capsule().fill(isOn ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary.opacity(isPressed ? 0.18 : 0.08))))
        .contentShape(.capsule)
    }
}

/// Symmetry on or off for the sculpt being worked on. Filled while it is on,
/// as a tool in hand is.
struct SculptSymmetryButton: View {
    let sculpting: ModelerSculpting

    var body: some View {
        let isOn = sculpting.isSymmetric
        Button { sculpting.toggleSymmetry() } label: {
            SculptBarLabel(title: "Symmetry", isOn: isOn) {
                Image(systemName: AppCommandID.modelerSymmetry.symbol).font(.system(size: 13, weight: .medium))
            }
        }
        .buttonStyle(.plain)
        .fixedSize()
        .toolTip("Symmetry", key: "Y", detail: "Works both sides at once", fallback: "Works both sides at once")
        .accessibilityLabel("Symmetry")
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(isOn ? [.isToggle, .isSelected] : .isToggle)
        .tutorialAnchor(.claySymmetry)
        .playtestControl("Symmetry", detail: isOn ? "on" : "off")
    }
}

/// Something done to clay, or the balls, by name: a click takes it up.
struct SculptToolButton: View {
    let tool: SculptTool
    let sculpting: ModelerSculpting

    var body: some View {
        let isOn = sculpting.desk.tool == tool
        Button { sculpting.take(tool) } label: {
            SculptBarLabel(title: tool.title, isOn: isOn) { SculptMarkShape(tool: tool).glyph }
        }
        .buttonStyle(.plain)
        .fixedSize()
        .toolTip(tool.title, key: tool.keyName, detail: tool.hint, fallback: "\(tool.title). \(tool.hint)")
        .accessibilityLabel(tool.title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .tutorialAnchor(.clay(tool))
        .playtestControl(tool.title, detail: "Modeler tool bar")
    }
}

/// The balls made one skin, to be sculpted.
struct SculptIntoClayButton: View {
    let sculpting: ModelerSculpting

    var body: some View {
        Button { sculpting.makeSkin() } label: {
            SculptBarLabel(title: "Turn into Clay", isOn: false) {
                Image(systemName: AppCommandID.modelerMakeSkin.symbol).font(.system(size: 13, weight: .medium))
            }
        }
        .buttonStyle(.plain)
        .fixedSize()
        .disabled(!sculpting.canMakeSkin)
        .opacity(sculpting.canMakeSkin ? 1 : 0.4)
        .toolTip("Turn into Clay", key: "\u{21A9}", detail: "One skin over the balls, to sculpt", fallback: "One skin over the balls, to sculpt")
        .accessibilityLabel("Turn into Clay")
        .playtestControl("Turn into Clay", detail: "Modeler tool bar")
    }
}

/// The way back to a skeleton's balls, up until the clay is first worked, and
/// that it goes then.
struct SculptBackToBalls: View {
    let sculpting: ModelerSculpting

    var body: some View {
        Button { sculpting.take(.balls) } label: {
            HStack(spacing: 6) {
                SculptMarkShape(tool: .balls).glyph
                Text("Back to Balls").font(.system(size: 12, weight: .medium))
                Text("until the first brush stroke").font(.system(size: 12)).opacity(0.72)
            }
            .padding(.horizontal, 12)
            .frame(height: 28)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .fixedSize()
        .help("Change the skeleton again (B)")
        .accessibilityLabel("Back to Balls")
        .accessibilityHint("Until you sculpt")
        .playtestControl("Back to Balls", detail: "Modeler tool bar")
    }
}

// MARK: - The chooser

/// Every brush by its picture, name and letter, under what it does.
private struct SculptBrushGrid: View {
    let sculpting: ModelerSculpting

    private static let gap: CGFloat = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(SculptGroup.chooserRows, id: \.self) { row in
                HStack(alignment: .top, spacing: Self.gap) {
                    ForEach(row, id: \.self) { group in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(group.title)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .accessibilityAddTraits(.isHeader)
                            HStack(alignment: .top, spacing: Self.gap) {
                                ForEach(group.tools, id: \.self) { tool in
                                    SculptBrushTile(tool: tool, picture: tool == .texturing ? sculpting.gallery.picture(of: sculpting.desk.texture) : nil, isInHand: sculpting.desk.tool == tool,
                                                    isReached: sculpting.chooser.highlight == tool) { sculpting.chooser.take(tool, showing: true) }
                                }
                            }
                        }
                    }
                }
            }
            Divider()
            // What is not a brush: the balls, and the way out of sculpting.
            HStack(spacing: 8) {
                foot("Skeleton of Balls", key: SculptTool.balls.keyName) { SculptMarkShape(tool: .balls).glyph } act: { sculpting.take(.balls) }
                foot("Modelling Tools", key: "esc") {
                    Image(systemName: ModelerTool.select.symbol).font(.system(size: 13, weight: .medium))
                } act: { sculpting.controller.setTool(.select) }
            }
        }
        .padding(14)
        .fixedSize()
        .playtestField("Sculpting brushes")
    }

    private func foot(_ title: String, key: String?, @ViewBuilder mark: () -> some View, act: @escaping () -> Void) -> some View {
        let mark = mark()
        return Button {
            sculpting.chooser.set(open: false, for: sculpting)
            act()
        } label: {
            HStack(spacing: 6) {
                mark
                Text(title).font(.system(size: 12, weight: .medium))
                if let key { Text(key).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Capsule().fill(.primary.opacity(0.08)))
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .playtestControl(title, detail: "Sculpting brushes")
    }
}

private struct SculptBrushTile: View {
    let tool: SculptTool
    /// Texturing's: the texture it lays.
    let picture: CGImage?
    let isInHand: Bool
    let isReached: Bool
    let action: () -> Void

    var body: some View {
        SculptTile(title: tool.title, key: tool.keyName, picture: picture ?? SculptSamples.shared.pictures[tool], size: SculptSamples.size,
                   isInHand: isInHand, isReached: isReached, hint: tool.hint, place: "Sculpting brushes", action: action) {
            SculptMarkShape(tool: tool).glyph
        }
    }
}

/// A brush or a texture by the mark it makes, its name under it.
struct SculptTile<Waiting: View>: View {
    let title: String
    var key: String?
    let picture: CGImage?
    let size: CGSize
    let isInHand: Bool
    let isReached: Bool
    let hint: String
    /// The chooser it is in, for a walk.
    let place: String
    let action: () -> Void
    /// Shown until the picture is there.
    @ViewBuilder let waiting: Waiting
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                ZStack {
                    // The view's own ground, light or dark: the clay reads
                    // against it either way.
                    Color(white: 0.16)
                    if let picture {
                        Image(decorative: picture, scale: 2).resizable().interpolation(.high).scaledToFill()
                            .frame(width: size.width, height: size.height)
                    } else {
                        waiting.foregroundStyle(.white.opacity(0.7))
                    }
                }
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(border, lineWidth: isInHand || isReached ? 2 : 1))
                HStack(spacing: 3) {
                    Text(title)
                        .font(.system(size: 11, weight: isInHand ? .semibold : .regular))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .minimumScaleFactor(0.8)
                    if let key {
                        Spacer(minLength: 0)
                        Text(key).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                    }
                }
                .frame(width: size.width - 4, alignment: .leading)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .playtestHover("Brush \(title)") { hover = $0 }
        .help(hint)
        .accessibilityLabel(title)
        .accessibilityHint(hint.split(separator: "\n").first.map(String.init) ?? "")
        .accessibilityAddTraits(isInHand ? .isSelected : [])
        .playtestControl(title, detail: place)
    }

    private var border: AnyShapeStyle {
        if isReached { return AnyShapeStyle(.primary) }
        if isInHand { return AnyShapeStyle(Color.accentColor) }
        return AnyShapeStyle(.primary.opacity(hover ? 0.55 : 0.12))
    }
}

/// A sculpting tool's mark (`SculptTool.mark`), a line the height of the
/// bar's other symbols.
struct SculptMarkShape: Shape {
    let tool: SculptTool

    private static let line = StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)

    func path(in rect: CGRect) -> Path {
        let k = min(rect.width, rect.height) / SculptTool.markSide
        return Path(tool.mark).applying(CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: k, y: k))
    }

    var glyph: some View { stroke(style: Self.line).frame(width: SculptTool.markSide, height: SculptTool.markSide) }
}
