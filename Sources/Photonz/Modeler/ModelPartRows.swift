import AppKit
import PhotonzCore
import SwiftUI

/// A model's parts as rows in the Layers list, nested under the model's own
/// row while it is being modelled (`ModelerParts.swift`). One list, not a
/// second outliner: the rows wear the Layers list's twist, indent, eye and
/// padlock, and do what a layer row does. A click picks the part in the
/// viewport (and a part picked there lights its row, the groups round it
/// opened and the list scrolled to it), a double click steps into it, a
/// double click on the name renames, the eye hides it and Option click on
/// the eye shows it alone, as in Photoshop. A big model opens folded to its
/// groups, and the Layers list's find field finds a part by name
/// (`ModelerPartHinge.swift`). Right click: Edit Part, Rename, Visible,
/// Show Only This, Group, Set Hinge, the component rows, Delete.
struct ModelPartRows: View {
    let controller: ModelerController
    @Environment(EditorState.self) private var editorState
    /// The depth of the model's own row, so the parts sit one in from it.
    let depth: Int
    /// Scrolls the list to show a span of it, in the list's own points
    /// (`LayersListView`): how a row picked in the viewport comes into view.
    var reveal: ((ClosedRange<CGFloat>) -> Void)?
    /// The groups folded; nil until the list first shows, when a big model
    /// starts folded to its groups (`ModelerPartTree.foldedAtFirst`).
    @State private var folded: Set<UUID>?
    /// Where the rows start in the list's own points, for `reveal`.
    @State private var top: CGFloat = 0
    @State private var renaming: UUID?
    @State private var draft = ""
    @FocusState private var nameFocused: Bool
    /// Each row's frame in the list, for finding the row a drag is over.
    @State private var frames: [UUID: CGRect] = [:]
    /// The row being dragged to regroup, and where it would land.
    @State private var dragged: UUID?
    @State private var spot: ModelerPartDrop?

    static let space = "modelPartRows"

    /// The groups folded now.
    private func shut(_ tree: ModelerPartTree) -> Set<UUID> { folded ?? tree.foldedAtFirst }

    private func toggle(_ id: UUID, _ tree: ModelerPartTree) {
        var now = shut(tree)
        if now.contains(id) { now.remove(id) } else { now.insert(id) }
        folded = now
    }

    var body: some View {
        let tree = controller.partTree
        VStack(spacing: LayerListMetrics.spacing) {
            ForEach(rows(tree), id: \.part.id) { row in
                partRow(row.part, depth: row.depth, tree: tree)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { frames[row.part.id] = $0 }
            }
        }
        .coordinateSpace(.named(Self.space))
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            if abs(controller.partRowsHeight - height) > 0.5 { controller.partRowsHeight = height }
        }
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(LayersListView.stackSpace)).minY } action: { top = $0 }
        // A part picked in the viewport: the groups round it open and the
        // list comes to its row.
        .onChange(of: controller.pickedParts) { _, picked in
            guard let id = picked.last else { return }
            let tree = controller.partTree
            let opened = tree.opening(shut(tree), toShow: id)
            if opened != shut(tree) { folded = opened }
            DispatchQueue.main.async { scrollTo(id) }
        }
    }

    /// Asks the list to bring the row `id` into view, once it is laid out.
    private func scrollTo(_ id: UUID) {
        guard let frame = frames[id], let reveal else { return }
        reveal((top + frame.minY)...(top + frame.maxY))
    }

    // MARK: Dragging a row to regroup it

    /// The rows a drag of `part` carries: every part picked when it is one
    /// of them, else it alone.
    private func carried(_ part: ModelerPart) -> [UUID] {
        controller.pickedParts.contains(part.id) ? controller.pickedParts : [part.id]
    }

    /// Whether `part` is one of the rows in the hand.
    private func isLifted(_ part: ModelerPart) -> Bool {
        guard let dragged else { return false }
        return dragged == part.id || (controller.pickedParts.contains(dragged) && controller.pickedParts.contains(part.id))
    }

    /// Where a drag of `part` would land with the pointer at `y`: inside a
    /// group's row when over its middle, else above or below the row under
    /// it. Nil over nothing, or where it cannot go.
    private func spot(for part: ModelerPart, at y: CGFloat, tree: ModelerPartTree) -> ModelerPartDrop? {
        guard let (id, frame) = frames.first(where: { $0.value.minY <= y && y < $0.value.maxY }),
              let row = tree.node(id) else { return nil }
        let t = (y - frame.minY) / max(frame.height, 1)
        let made: ModelerPartDrop = row.isGroup && t > 0.25 && t < 0.75 ? .into(id) : (t < 0.5 ? .above(id) : .below(id))
        var trial = tree
        return trial.drop(carried(part), at: made) ? made : nil
    }

    private func regroupDrag(_ part: ModelerPart, tree: ModelerPartTree) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named(Self.space))
            .onChanged { drag in
                guard renaming == nil else { return }
                if dragged != part.id { dragged = part.id }
                let next = spot(for: part, at: drag.location.y, tree: tree)
                if next != spot { spot = next }
            }
            .onEnded { drag in
                defer {
                    dragged = nil
                    spot = nil
                }
                guard dragged == part.id, let layerID = controller.layerID,
                      let landed = spot(for: part, at: drag.location.y, tree: tree) else { return }
                let ids = carried(part)
                if editorState.dropModelParts(layerID, ids, at: landed) {
                    if case .into(let g) = landed { folded = shut(tree).subtracting([g]) }
                    controller.pickParts(ids)
                }
            }
    }

    /// The line or the ring that says where the row being dragged will land.
    @ViewBuilder
    private func dropMark(_ part: ModelerPart) -> some View {
        switch spot {
        case .into(let g) where g == part.id:
            RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 2)
        case .above(let r) where r == part.id:
            VStack { Capsule().fill(Color.accentColor).frame(height: 2); Spacer(minLength: 0) }
        case .below(let r) where r == part.id:
            VStack { Spacer(minLength: 0); Capsule().fill(Color.accentColor).frame(height: 2) }
        default:
            EmptyView()
        }
    }

    /// The rows drawn: folded as the person left them, or only what the
    /// Layers list's find field names and the groups round it.
    private func rows(_ tree: ModelerPartTree) -> [(part: ModelerPart, depth: Int)] {
        tree.visibleRows(folded: shut(tree), filter: editorState.partSearchQuery)
            .map { (part: $0.part, depth: $0.depth + depth + 1) }
    }

    private func partRow(_ part: ModelerPart, depth: Int, tree: ModelerPartTree) -> some View {
        let picked = controller.pickedParts.contains(part.id)
        let open = controller.openPart == part.id
        let shown = !part.isHidden
        return HStack(spacing: 8) {
            if part.isGroup {
                // Open when its rows are showing: folded, or a find that
                // shows none of them, reads shut.
                let isShut = editorState.partSearchQuery.isEmpty
                    ? shut(tree).contains(part.id)
                    : !tree.visibleRows(folded: shut(tree), filter: editorState.partSearchQuery)
                        .contains { row in part.children?.contains { $0.id == row.part.id } ?? false }
                Button {
                    toggle(part.id, tree)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(isShut ? 0 : 90))
                        .frame(width: 12)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .playtestControl(isShut ? "Open Group" : "Close Group", detail: part.name)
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
            if part.pivot != nil {
                Image(systemName: "door.left.hand.open")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .panelHelp("Hinged")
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
        .overlay { dropMark(part).allowsHitTesting(false) }
        .opacity(isLifted(part) ? 0.5 : 1)
        .contentShape(Rectangle())
        .simultaneousGesture(regroupDrag(part, tree: tree))
        // One gesture that reads the click count itself, so a single click
        // picks at once instead of waiting out a double click's interval.
        .onTapGesture {
            if Self.clicks >= 2 { controller.enter(part.id) } else { click(part) }
        }
        // The row's verbs, the Layer menu's own rows on the part (picked
        // first, as a right click on a layer row picks it).
        .contextMenu {
            Button("Edit Part") { controller.enter(part.id) }
                .disabled(!tree.isEditable(part.id))
            Button("Rename") { beginRename(part) }
            Toggle(MenuToggleNames.layerVisible, isOn: Binding(
                get: { !part.isHidden },
                set: { shown in
                    if let layerID = controller.layerID { editorState.setModelPartHidden(layerID, part.id, !shown) }
                }))
            Button("Show Only This") {
                if let layerID = controller.layerID { editorState.soloModelPart(layerID, part.id) }
            }
            Divider()
            Button("Group") { rowCommand(part) { $0.makeGroup() } }
                .disabled(!tree.isEditable(part.id))
            if part.isGroup {
                Button("Ungroup") { rowCommand(part) { $0.ungroup() } }
            }
            Button("Set Hinge…") { controller.beginHinge(part.id) }
                .disabled(!tree.isEditable(part.id))
            Divider()
            Button("Make Component") { rowCommand(part) { $0.makeComponent() } }
                .disabled(tree.isComponent(part.id))
            Button("Make Unique") { rowCommand(part) { $0.makeUnique() } }
                .disabled(!tree.holdsComponent(part.id))
            Divider()
            Button("Delete", role: .destructive) { rowCommand(part) { $0.deletePicked(); return true } }
                .disabled(!tree.isEditable(part.id))
        }
        .playtestTarget(part.name, kind: .row,
                        detail: [part.isGroup ? "group" : "part", picked ? "picked" : nil, open ? "open" : nil,
                                 shown ? nil : "hidden", part.pivot != nil ? "hinged" : nil].compactMap { $0 }.joined(separator: ", "))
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
