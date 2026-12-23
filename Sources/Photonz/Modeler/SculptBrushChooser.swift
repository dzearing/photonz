import AppKit
import Observation
import PhotonzCore
import SwiftUI

// The brushes on the sculpting bar (`modeler.html`, "Every brush in one
// click"): Brushes opens all of them at once, each by its name and a mark it
// really made, and the four last used stand beside it, a click each. Until
// 2026-12-23 the bar was seven groups and a brush was found by pressing and
// holding one: the user, after an evening of new brushes, saw "just draw".

// MARK: - The pictures

/// Every brush's picture, laid by the brush itself (`SculptSample`) off the
/// main thread when sculpting starts, and kept: about two seconds of one
/// core, shared out, and two megabytes.
@MainActor
@Observable
final class SculptSamples {
    static let shared = SculptSamples()
    /// How big one is in the chooser, points.
    nonisolated static let size = CGSize(width: 78, height: 52)

    private(set) var pictures: [SculptTool: CGImage] = [:]
    @ObservationIgnored private var isStarted = false

    /// Begins them, the ones looked at first soonest.
    func start() {
        guard !isStarted else { return }
        isStarted = true
        Task(priority: .userInitiated) {
            await withTaskGroup(of: (SculptTool, CGImage?).self) { group in
                var waiting = SculptSample.tools[...]
                func next() {
                    guard let tool = waiting.popFirst() else { return }
                    group.addTask { (tool, Self.made(tool)) }
                }
                // Three at once: a hand may already be sculpting.
                for _ in 0..<3 { next() }
                for await (tool, picture) in group {
                    pictures[tool] = picture
                    next()
                }
            }
        }
    }

    private nonisolated static func made(_ tool: SculptTool) -> CGImage? {
        guard let p = SculptSample.picture(tool, width: Int(size.width) * 2, height: Int(size.height) * 2),
              let data = CGDataProvider(data: Data(p.bytes) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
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

    func take(_ tool: SculptTool) {
        guard let sculpting else { return }
        set(open: false, for: sculpting)
        sculpting.take(tool)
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
        case .pick: if let highlight { take(highlight) } else { set(open: false, for: sculpting) }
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
        Binding(get: { sculpting.chooser.isOpen }, set: { sculpting.chooser.set(open: $0, for: sculpting) })
    }

    var body: some View {
        Button { isOpen.wrappedValue.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: "paintbrush.pointed").font(.system(size: 13, weight: .medium))
                Text("Brushes").font(.system(size: 13, weight: .medium))
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Capsule().fill(.primary.opacity(isOpen.wrappedValue ? 0.18 : 0.08)))
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .toolTip("Brushes", detail: "Every brush, by the mark it makes", fallback: "Every brush, by the mark it makes")
        .accessibilityLabel("Brushes")
        .playtestControl("Brushes", detail: "Modeler tool bar")
        .popover(isPresented: isOpen, arrowEdge: .top) { SculptBrushGrid(sculpting: sculpting) }
        .onDisappear { isOpen.wrappedValue = false }
    }
}

/// One of the brushes last used, or the balls: a click takes it up.
struct SculptToolButton: View {
    let tool: SculptTool
    let sculpting: ModelerSculpting
    let namespace: Namespace.ID

    var body: some View {
        Button { sculpting.take(tool) } label: { SculptMarkShape(tool: tool).glyph }
            .buttonStyle(.tool(isActive: sculpting.desk.tool == tool, in: namespace))
            .toolTip(tool.title, key: tool.keyName, detail: tool.detail, fallback: "\(tool.title). \(tool.detail)")
            .accessibilityLabel(tool.title)
            .playtestControl(tool.title, detail: "Modeler tool bar")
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
                                    SculptBrushTile(tool: tool, isInHand: sculpting.desk.tool == tool,
                                                    isReached: sculpting.chooser.highlight == tool) { sculpting.chooser.take(tool) }
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(14)
        .fixedSize()
        .playtestField("Sculpting brushes")
    }
}

private struct SculptBrushTile: View {
    let tool: SculptTool
    let isInHand: Bool
    let isReached: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                ZStack {
                    // The view's own ground, light or dark: the clay reads
                    // against it either way.
                    Color(white: 0.16)
                    if let picture = SculptSamples.shared.pictures[tool] {
                        Image(decorative: picture, scale: 2).resizable().interpolation(.high)
                    } else {
                        SculptMarkShape(tool: tool).glyph.foregroundStyle(.white.opacity(0.7))
                    }
                }
                .frame(width: SculptSamples.size.width, height: SculptSamples.size.height)
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(border, lineWidth: isInHand || isReached ? 2 : 1))
                HStack(spacing: 3) {
                    Text(tool.title)
                        .font(.system(size: 11, weight: isInHand ? .semibold : .regular))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    if let key = tool.keyName {
                        Spacer(minLength: 0)
                        Text(key).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                    }
                }
                .frame(width: SculptSamples.size.width - 4, alignment: .leading)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .playtestHover("Brush \(tool.title)") { hover = $0 }
        .help(tool.detail)
        .accessibilityLabel(tool.title)
        .accessibilityHint(tool.detail)
        .accessibilityAddTraits(isInHand ? .isSelected : [])
        .playtestControl(tool.title, detail: "Sculpting brushes")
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
