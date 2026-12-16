import AppKit
import PhotonzCore
import SwiftUI

/// A model's parts as rows in the Layers list, nested under the model's own
/// row while it is being modelled (`ModelerParts.swift`). One list, not a
/// second outliner: the rows wear the Layers list's twist, indent, eye and
/// padlock, and do what a layer row does. A click picks the part in the
/// viewport (and a part picked there lights its row), a double click steps
/// into it, a double click on the name renames, the eye hides it and Option
/// click on the eye shows it alone, as in Photoshop. Its right-click menu
/// (Edit Part, Show Only This, Make Component) waits for its menu bar rows.
struct ModelPartRows: View {
    let controller: ModelerController
    @Environment(EditorState.self) private var editorState
    /// The depth of the model's own row, so the parts sit one in from it.
    let depth: Int
    @State private var shut: Set<UUID> = []
    @State private var renaming: UUID?
    @State private var draft = ""
    @FocusState private var nameFocused: Bool

    var body: some View {
        let tree = controller.partTree
        VStack(spacing: LayerListMetrics.spacing) {
            ForEach(rows(tree), id: \.part.id) { row in
                partRow(row.part, depth: row.depth, tree: tree)
            }
        }
    }

    private func rows(_ tree: ModelerPartTree) -> [(part: ModelerPart, depth: Int)] {
        var out: [(ModelerPart, Int)] = []
        func walk(_ list: [ModelerPart], _ d: Int) {
            for row in list {
                out.append((row, d))
                if let kids = row.children, !shut.contains(row.id) { walk(kids, d + 1) }
            }
        }
        walk(tree.rows, depth + 1)
        return out.map { (part: $0.0, depth: $0.1) }
    }

    private func partRow(_ part: ModelerPart, depth: Int, tree: ModelerPartTree) -> some View {
        let picked = controller.pickedParts.contains(part.id)
        let open = controller.openPart == part.id
        let shown = !part.isHidden
        return HStack(spacing: 8) {
            if part.isGroup {
                Button {
                    if shut.contains(part.id) { shut.remove(part.id) } else { shut.insert(part.id) }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(shut.contains(part.id) ? 0 : 90))
                        .frame(width: 12)
                }
                .buttonStyle(.plain)
                .playtestControl(shut.contains(part.id) ? "Open Group" : "Close Group", detail: part.name)
            } else {
                Color.clear.frame(width: 12, height: 1)
            }
            Image(systemName: part.isGroup ? "folder" : (part.component != nil ? "cube.transparent" : "cube"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 18)
                // The row's handle for a walk: a press here is a click on
                // the row (picks; twice steps in), never the name's rename.
                .playtestControl(part.name, detail: part.isGroup ? "group row" : "part row")
            if renaming == part.id {
                TextField("Name", text: $draft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .focused($nameFocused)
                    .onSubmit { commitRename(part.id) }
                    .onExitCommand { renaming = nil }
            } else {
                Text(part.name)
                    .font(.system(size: 12, weight: open ? .semibold : .regular))
                    .lineLimit(1)
                    .foregroundStyle(tree.isShown(part.id) ? .primary : .secondary)
                    // Answered on every click, never held back to wait for
                    // a second: the second click of a double click renames.
                    .onTapGesture {
                        if Self.clicks >= 2 { beginRename(part) } else { click(part) }
                    }
            }
            // The Layers list's component mark, by its rule: it sits with
            // the name. Every copy of a model's component is equal, so each
            // wears the filled mark.
            if tree.isComponent(part.id) {
                ComponentGlyphShape(isInstance: false)
                    .fill(ComponentGlyph.color)
                    .frame(width: 12, height: 12)
                    .panelHelp("A component: its copies change together")
            }
            Spacer(minLength: 4)
            if part.isGroup {
                Text("\(part.children?.count ?? 0)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }
            Button {
                guard let layerID = controller.layerID else { return }
                editorState.setModelPartLocked(layerID, part.id, !part.isLocked)
            } label: {
                Image(systemName: part.isLocked ? "lock.fill" : "lock.open")
                    .font(.system(size: 11))
                    .frame(width: EditorChromeLayout.panelEdgeIconWidth)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.panelIcon(isOn: part.isLocked))
            .panelHelp(part.isLocked ? "Unlock Part" : "Lock Part")
            .playtestControl("Lock", detail: "\(part.name), \(part.isLocked ? "locked" : "unlocked")")
            Button {
                guard let layerID = controller.layerID else { return }
                if Self.clickFlags.contains(.option) {
                    editorState.soloModelPart(layerID, part.id)
                } else {
                    editorState.setModelPartHidden(layerID, part.id, shown)
                }
            } label: {
                Image(systemName: shown ? "eye" : "eye.slash")
                    .font(.system(size: 11))
                    .frame(width: EditorChromeLayout.panelEdgeIconWidth)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.panelIcon(isOn: shown))
            .panelHelp(shown ? "Hide Part (Option click shows it alone)" : "Show Part")
            .playtestControl("Visibility", detail: "\(part.name), \(shown ? "shown" : "hidden")")
        }
        .padding(.leading, 6)
        .panelEdgeRowPadding()
        .padding(.vertical, 4)
        .padding(.leading, CGFloat(depth) * LayerRowDragSession.indentPerLevel)
        .background {
            if picked || open {
                RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(open ? 0.32 : 0.22))
            }
        }
        .contentShape(Rectangle())
        // One gesture that reads the click count itself, so a single click
        // picks at once instead of waiting out a double click's interval.
        .onTapGesture {
            if Self.clicks >= 2 { controller.enter(part.id) } else { click(part) }
        }
        // The row's verbs, the Layer menu's own rows on the part (picked
        // first, as a right click on a layer row picks it).
        .contextMenu {
            Button("Make Component") { rowCommand(part) { $0.makeComponent() } }
                .disabled(tree.isComponent(part.id))
            Button("Make Unique") { rowCommand(part) { $0.makeUnique() } }
                .disabled(!tree.holdsComponent(part.id))
            if part.isGroup {
                Button("Ungroup") { rowCommand(part) { $0.ungroup() } }
            }
        }
        .playtestTarget(part.name, kind: .row,
                        detail: [part.isGroup ? "group" : "part", picked ? "picked" : nil, open ? "open" : nil,
                                 shown ? nil : "hidden"].compactMap { $0 }.joined(separator: ", "))
    }

    /// A right-click row's command on `part`: picked first unless it
    /// already is.
    private func rowCommand(_ part: ModelerPart, _ run: (ModelerController) -> Bool) {
        if !controller.pickedParts.contains(part.id) { controller.pickPart(part.id) }
        _ = run(controller)
    }

    /// The keys held for the click being answered: the click's own, so a
    /// scripted click with Option is read as one, else the keyboard's.
    static var clickFlags: NSEvent.ModifierFlags {
        NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
    }

    static var clicks: Int { NSApp.currentEvent?.clickCount ?? 1 }

    private func click(_ part: ModelerPart) {
        let flags = Self.clickFlags
        controller.pickPart(part.id, ModelerPickChange(shift: flags.contains(.shift), command: flags.contains(.command)))
    }

    private func beginRename(_ part: ModelerPart) {
        draft = part.name
        renaming = part.id
        nameFocused = true
    }

    private func commitRename(_ id: UUID) {
        if let layerID = controller.layerID { editorState.renameModelPart(layerID, id, to: draft) }
        renaming = nil
    }
}
