import PhotonzCore
import SwiftUI

// MARK: - The Model menu's rows
//
// What `ModelerMenu` lists, drawn: Select and what it picks, a submenu per
// family, then measuring, the view's tools and the axis an arrow key holds. A
// row that does not fit the pick is greyed and its tooltip says what to pick.

struct ModelMenuRows: View {
    let editor: EditorState
    let modeler: ModelerController

    var body: some View {
        groups(ModelerMenu.picking)
        Divider()
        ForEach(ModelerMenuFamily.allCases, id: \.self) { family in
            Menu(family.title) { groups(ModelerMenu.items(in: family)) }
        }
        Divider()
        groups(ModelerMenu.measuring)
        Divider()
        Menu("Hold Axis") {
            ForEach(ModelerAxis.allCases, id: \.self) { axis in
                Button("Lock \(axis.title) Axis") { modeler.holdAxis(axis) }
                    .keyboardShortcut(Self.arrowKey(for: axis), modifiers: [])
                    .disabled(!modeler.session.holdsAnAxis)
            }
            Button("Unlock Axis") { modeler.change { $0.unlock() } }
                .keyboardShortcut(.downArrow, modifiers: [])
                .disabled(modeler.session.lock == nil)
        }
    }

    private func groups(_ groups: [[ModelerMenuItem]]) -> some View {
        ForEach(Array(groups.enumerated()), id: \.offset) { index, items in
            if index > 0 { Divider() }
            ForEach(items, id: \.self) { item in
                switch item {
                case .row(let row): self.row(row)
                case .submenu(let title, let inner):
                    Menu(title) {
                        ForEach(Array(inner.enumerated()), id: \.offset) { index, rows in
                            if index > 0 { Divider() }
                            ForEach(rows, id: \.self) { self.row($0) }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func row(_ row: ModelerMenuRow) -> some View {
        let live = editor.canRunModelRow(row)
        if row.isToggle {
            Toggle(row.title, isOn: Binding(get: { editor.isModelRowOn(row) }, set: { _ in editor.runModelRow(row) }))
                .keyboardShortcut(row.key.map(Self.shortcut))
                .disabled(!live)
                .help(row.help(isLive: live))
        } else {
            Button(row.title) { editor.runModelRow(row) }
                .keyboardShortcut(row.key.map(Self.shortcut))
                .disabled(!live)
                .help(row.help(isLive: live))
        }
    }

    private static func shortcut(_ key: ModelerMenuKey) -> KeyboardShortcut {
        var flags: EventModifiers = []
        if key.shift { flags.insert(.shift) }
        if key.option { flags.insert(.option) }
        if key.control { flags.insert(.control) }
        return KeyboardShortcut(KeyEquivalent(key.character), modifiers: flags)
    }

    private static func arrowKey(for axis: ModelerAxis) -> KeyEquivalent {
        switch axis {
        case .red: .rightArrow
        case .green: .leftArrow
        case .blue: .upArrow
        }
    }
}

// MARK: What a row does, and whether it can

extension EditorState {

    /// A row of the Model menu, wherever it stands (the menu bar, or a
    /// right-click on what it works on).
    func runModelRow(_ row: ModelerMenuRow) {
        if let tool = row.tool { modeler?.setTool(tool) }
        guard let id = row.command else { return }
        // The kind picked already: picking edges and faces again.
        let letsGo = id == .modelerPickMode && isModelRowOn(row)
        run(id, letsGo ? ["mode": .string("any")] : row.options)
    }

    func canRunModelRow(_ row: ModelerMenuRow) -> Bool {
        row.command.map { canRun($0, row.options) } ?? (modeler != nil)
    }

    /// Whether the row's tick is on.
    func isModelRowOn(_ row: ModelerMenuRow) -> Bool {
        guard let modeler, row.isToggle else { return false }
        let session = modeler.session, options = row.options
        guard let id = row.command else { return session.tool == row.tool }
        switch id {
        case .modelerPickMode:
            return session.pickMode?.rawValue == options["mode"]?.stringValue
        case .modelerPositionPattern: return modeler.positioningPattern
        case .modelerBrush: return modeler.sculpting.isActive && modeler.sculpting.desk.tool.rawValue == options["brush"]?.stringValue
        case .modelerMeet:
            guard let facts = modeler.skinFacts, facts.angle != nil else { return false }
            return facts.meeting?.word == options["how"]?.stringValue
        case .modelerSmoothness:
            guard let cage = session.cageInFocus.flatMap({ session.body.cages?[$0] }) else { return false }
            return options["view"]?.intValue == cage.viewLevel || options["render"]?.intValue == cage.renderLevel
        case .modelerBlend:
            guard let blend = session.blendInHand.flatMap({ session.body.sweeps?[$0]?.blend }) else { return false }
            return blend.curve == nil && blend.ease.rawValue == options["ease"]?.stringValue
        default: return isOn(id) ?? false
        }
    }
}
