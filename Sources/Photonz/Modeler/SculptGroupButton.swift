import AppKit
import PhotonzCore
import SwiftUI

/// One group of brushes on the sculpting bar (`modeler.html`, "With every
/// brush"): the button wears the brush last used from it, a click takes that
/// one up, and press-and-hold lists the rest, the way the picture's own tool
/// groups work (`ToolGroupButton`). Its keys are the modelling view's
/// (`ModelerSculpting.key`), so it registers none.
struct SculptGroupButton: View {
    let group: SculptGroup
    let sculpting: ModelerSculpting
    let namespace: Namespace.ID

    private var worn: SculptTool { sculpting.desk.worn(by: group) }
    private var isActive: Bool { sculpting.desk.tool.group == group }

    var body: some View {
        if group.tools.count == 1 {
            Button { sculpting.take(worn) } label: { SculptMarkShape(tool: worn).glyph }
                .buttonStyle(.tool(isActive: isActive, in: namespace))
                .modifier(Described(group: group, tool: worn))
        } else {
            Menu {
                ForEach(group.tools, id: \.self) { tool in
                    Button { sculpting.take(tool) } label: {
                        Label { Text(tool.title) } icon: { Image(nsImage: SculptMarkShape.image(tool)) }
                    }
                    // Printed, not fired: the view takes the letters itself.
                    .keyboardShortcut(tool.letter.map { KeyboardShortcut(KeyEquivalent($0), modifiers: []) })
                }
                if let line = group.cycleLine {
                    Divider()
                    Text(line)
                }
            } label: {
                SculptMarkShape(tool: worn).glyph
                    .overlay(alignment: .bottomTrailing) { ToolBarMoreMarker(isActive: isActive).offset(x: 3, y: 3) }
            } primaryAction: {
                sculpting.take(worn)
            }
            .menuIndicator(.hidden)
            .menuStyle(.button)
            .buttonStyle(.tool(isActive: isActive, in: namespace))
            .fixedSize()
            .modifier(Described(group: group, tool: worn))
            .toolFlyoutProbe(tool: group.title, signature: "\(sculpting.desk.tool)") {
                group.tools.map { tool in
                    ToolFlyoutRow(title: tool.title, symbol: "", isLive: sculpting.desk.tool == tool) { sculpting.take(tool) }
                }
            }
        }
    }

    /// The name of the brush it wears, and what it does.
    private struct Described: ViewModifier {
        let group: SculptGroup
        let tool: SculptTool

        func body(content: Content) -> some View {
            content
                .toolTip(tool.title, key: tool.keyName, detail: tool.detail,
                         fallback: "\(group.title): \(group.tools.map(\.title).joined(separator: ", "))")
                .accessibilityLabel(tool.title)
                .playtestControl(tool.title, detail: "Modeler tool bar")
        }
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

    /// The same for a menu row, which takes a picture and tints it.
    static func image(_ tool: SculptTool) -> NSImage {
        let side = SculptTool.markSide
        let image = NSImage(size: NSSize(width: side, height: side), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.addPath(tool.mark)
            context.setLineWidth(line.lineWidth)
            context.setLineCap(line.lineCap)
            context.setLineJoin(line.lineJoin)
            context.strokePath()
            return true
        }
        image.isTemplate = true
        return image
    }
}
