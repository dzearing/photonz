import Foundation

// MARK: - The Model menu
//
// Every modelling command by family, in the menu bar while the modelling
// view is up (UX-PATTERNS, the Menu bar row): what a person browses to see
// what exists. A row that does not fit the pick is greyed, and its tooltip
// says what to pick. The right-click menus and the canvas notices read the
// same words from here, so a command is called one thing everywhere.
//
// `ModelerReach` says where each thing an agent can do is found; a new agent
// step with no place fails `ModelerReachTests`.

/// A family of modelling commands: a submenu of the Model menu.
public enum ModelerMenuFamily: String, CaseIterable, Hashable, Sendable {
    case draw, shape, smooth, surfaces, sculpt, parts

    public var title: String { rawValue.capitalized }
}

/// The key a row prints.
public struct ModelerMenuKey: Hashable, Sendable {
    public var character: Character
    public var shift = false, option = false, control = false

    public init(_ character: Character, shift: Bool = false, option: Bool = false, control: Bool = false) {
        (self.character, self.shift, self.option, self.control) = (character, shift, option, control)
    }
}

/// One row: a tool taken up, or a command run on the pick.
public struct ModelerMenuRow: Hashable, Sendable {
    public enum Act: Hashable, Sendable {
        case tool(ModelerTool)
        case command(AppCommandID, [String: AgentJSON])
    }

    public var title: String
    public var act: Act
    public var key: ModelerMenuKey?
    /// What to pick first: the tooltip while the row is greyed.
    public var need: String?
    /// The tooltip while it is live, for a row with more to it.
    public var tip: String?
    /// It shows a tick while it is on.
    public var isToggle: Bool

    public var tool: ModelerTool? {
        if case .tool(let tool) = act { return tool }
        return nil
    }

    public var command: AppCommandID? {
        if case .command(let id, _) = act { return id }
        return nil
    }

    public var options: [String: AgentJSON] {
        if case .command(_, let options) = act { return options }
        return [:]
    }

    /// The tooltip: why it is greyed, else what more there is to it.
    public func help(isLive: Bool) -> String { (isLive ? tip : need ?? tip) ?? "" }
}

public enum ModelerMenuItem: Hashable, Sendable {
    case row(ModelerMenuRow)
    case submenu(String, [[ModelerMenuRow]])

    public var rows: [ModelerMenuRow] {
        switch self {
        case .row(let row): [row]
        case .submenu(_, let groups): groups.flatMap { $0 }
        }
    }
}

public enum ModelerMenu {

    public static let title = MenuBarOrder.model

    /// Every row, in the order it reads.
    public static let rows: [ModelerMenuRow] =
        (picking + ModelerMenuFamily.allCases.flatMap { items(in: $0) } + measuring).flatMap { $0 }.flatMap(\.rows)

    /// The row that runs `id` (with `options`, for a command with a row each).
    public static func row(_ id: AppCommandID, _ options: [String: AgentJSON] = [:]) -> ModelerMenuRow? {
        rows.first { $0.command == id && $0.options == options } ?? rows.first { $0.command == id }
    }

    // MARK: Building rows

    private static func tool(_ tool: ModelerTool, tip: String? = nil) -> ModelerMenuItem {
        .row(ModelerMenuRow(title: tool.title, act: .tool(tool), key: tool.letter.map { ModelerMenuKey($0) },
                            need: nil, tip: tip ?? tool.detail, isToggle: true))
    }

    private static func make(_ title: String, _ id: AppCommandID, _ options: [String: AgentJSON] = [:],
                             key: ModelerMenuKey? = nil, need: String? = nil, tip: String? = nil,
                             toggle: Bool = false) -> ModelerMenuRow {
        ModelerMenuRow(title: title, act: .command(id, options), key: key, need: need, tip: tip, isToggle: toggle)
    }

    private static func row(_ title: String, _ id: AppCommandID, _ options: [String: AgentJSON] = [:],
                            key: ModelerMenuKey? = nil, need: String? = nil, tip: String? = nil,
                            toggle: Bool = false) -> ModelerMenuItem {
        .row(make(title, id, options, key: key, need: need, tip: tip, toggle: toggle))
    }

    private static func cage(_ command: ModelerCageCommand, _ id: AppCommandID, key: ModelerMenuKey? = nil) -> ModelerMenuItem {
        row(command.title, id, key: key, need: command.need)
    }

    private static func skin(_ command: ModelerSkinCommand, _ id: AppCommandID, key: ModelerMenuKey? = nil,
                             tip: String? = nil, toggle: Bool = false) -> ModelerMenuItem {
        row(command.title, id, key: key, need: command.need, tip: tip, toggle: toggle)
    }

    // MARK: The menu, top to bottom

    /// Select and what it picks.
    public static let picking: [[ModelerMenuItem]] = [[
        tool(.select),
        .submenu("Pick", [
            ModelerPickKind.allCases.map { kind in
                make("Pick \(kind.title)s", .modelerPickMode, ["mode": .string(kind.rawValue)],
                     key: ModelerMenuKey(kind.keyDigit), toggle: true)
            },
            [make("Pick Whole Solid", .modelerPickWholeSolid, need: "Pick part of a solid first", tip: "Or click it three times")],
        ]),
    ]]

    /// A family's rows, a line between each group.
    public static func items(in family: ModelerMenuFamily) -> [[ModelerMenuItem]] {
        switch family {
        case .draw: [
            [tool(.line), tool(.rectangle), tool(.circle)],
            [tool(.pen), tool(.path), tool(.helix)],
            [tool(.eraser), row("Divide", .modelerDivide, need: "Pick an edge first")],
        ]
        case .shape: [
            [tool(.pushPull),
             row("Leave the Outline", .modelerLeaveOutline, tip: "For Push Pull. Or hold \u{2325}", toggle: true),
             tool(.offset),
             row("Round Corners", .modelerRoundCorners, tip: "For Offset. \u{2325} switches it", toggle: true)],
            [tool(.followPath),
             row("Keep Level", .modelerKeepLevel, tip: "For Follow Path. \u{2325} switches it", toggle: true),
             .submenu("Blend", blend)],
            [tool(.move), tool(.rotate), tool(.scale),
             row("Leave a Copy", .modelerLeaveCopy, tip: "Then type x5 for five, or /5 between", toggle: true)],
            [tool(.bevel), row("Make Sharp", .modelerMakeSharp, need: "Pick a rounded or bevelled edge"),
             row("Shell", .modelerShell, key: ModelerMenuKey("h", shift: true), need: "Pick the flat faces to leave open")],
            [row("Reverse Faces", .modelerReverseFaces, need: "Pick a face of an open surface"),
             row("Position Pattern", .modelerPositionPattern, need: "Give the model a pattern first", toggle: true)],
        ]
        case .smooth: [
            [row("Make Smooth", .modelerMakeSmooth, need: ModelerCageCommand.makeSmooth.need)],
            [cage(.extrude, .modelerExtrude, key: ModelerMenuKey("e", option: true)),
             cage(.inset, .modelerInset, key: ModelerMenuKey("i")),
             cage(.loopCut, .modelerLoopCut, key: ModelerMenuKey("r", control: true)),
             cage(.slide, .modelerSlide, key: ModelerMenuKey("g", option: true))],
            [cage(.crease, .modelerCrease, key: ModelerMenuKey("e", shift: true)),
             cage(.merge, .modelerMerge, key: ModelerMenuKey("m", option: true)),
             cage(.dissolve, .modelerDissolve, key: ModelerMenuKey("x", control: true)),
             cage(.bridge, .modelerBridge)],
            [.submenu("Smoothness", ["view", "render"].map { place in
                (0...ModelerCage.maxLevel).map { level in
                    make("\(place.capitalized) \(level)", .modelerSmoothness, [place: .number(Double(level))],
                         need: "Pick a smooth object first", toggle: true)
                }
            })],
        ]
        case .surfaces: [
            [skin(.surface, .modelerSurface, key: ModelerMenuKey("s", shift: true)),
             skin(.sectionsSolid, .modelerSolidFromSections, tip: "Both ends filled"),
             skin(.keepHeight, .modelerKeepSectionHeight, tip: "Off, it grows as the rails part", toggle: true)],
            [skin(.trim, .modelerTrim, key: ModelerMenuKey("t", shift: true)),
             skin(.removeTrim, .modelerRemoveTrim),
             skin(.join, .modelerJoin, key: ModelerMenuKey("j")),
             skin(.separate, .modelerSeparate),
             .submenu("Meet", [ModelerSkin.Meeting.allCases.map { meeting in
                 make(meeting.word.capitalized, .modelerMeet, ["how": .string(meeting.word)],
                      need: ModelerSkinCommand.meetTangent.need, toggle: true)
             }]),
             skin(.soften, .modelerSoftenEdge, tip: "Type a radius, then Return")],
            [skin(.cutPanel, .modelerCutPanel, key: ModelerMenuKey("p", shift: true), tip: "Type a gap, then Return"),
             skin(.keepPanel, .modelerKeepOnlyPanel),
             skin(.putBack, .modelerPutPanelsBack),
             skin(.removeCut, .modelerRemoveCut)],
            [row("Thicken", .modelerThicken, need: "Pick a surface or a smooth object",
                 tip: "Type a thickness, then Return")],
        ]
        case .sculpt: [
            [tool(.sculpt)],
            [brush(.balls), brush(.moveBall), row("Turn into Clay", .modelerMakeSkin, need: "Draw balls first", tip: "One skin over the balls, to sculpt")],
            [row("Symmetry", .modelerSymmetry, need: "Take up Sculpt first", tip: "Y while sculpting", toggle: true)]
                + SculptSideWord.allCases.map { row($0.title, .modelerCopySide, ["from": .string($0.rawValue)], need: "Sculpt something first", tip: "Makes both sides alike") }
        ] + SculptGroup.allCases.dropFirst().map { $0.tools.map(brush) + ($0 == .mask ? maskRows + regionRows : []) } + [
            [row("Remesh", .modelerRemesh, need: "Draw something first", tip: "Even triangles, everything joined in one")],
        ]
        case .parts: [
            [row("Edit Part", .modelerEditPart, need: partNeed), row("Show Only This", .modelerShowOnlyThis, need: partNeed)],
            [row("Set Hinge\u{2026}", .modelerSetHinge, need: partNeed, tip: "Swing it in Properties")],
            [row("Group", .group, need: "Pick parts in Layers first", tip: "\u{2318}G"),
             row("Ungroup", .ungroup, need: "Pick a group in Layers first", tip: "\u{21E7}\u{2318}G")],
            [row("Make Component", .makeComponent, need: "Pick parts in Layers first", tip: "Copies change together"),
             row("Make Unique", .makeUnique, need: "Pick a component copy first", tip: "It stops following")],
            [.submenu("Add Shape", [ModelerStartShape.allCases.map { make($0.title, .modelerAddShape, ["kind": .string($0.rawValue)]) }]),
             .submenu("Add Lamp", [LampKind.allCases.map { make($0.title, .modelerAddLamp, ["kind": .string($0.rawValue)]) }])],
        ]
        }
    }

    /// What is done to a whole mask, under the brush that paints it.
    private static let maskRows: [ModelerMenuItem] = SculptMaskChange.allCases.map {
        row($0.title, .modelerMask, ["change": .string($0.rawValue)], need: "Paint a mask first")
    } + [row("Extract", .modelerExtract, need: "Paint a mask first", tip: "The masked area as a part of its own")]

    /// What is done to a painted region, or to all of them.
    private static let regionRows: [ModelerMenuItem] = SculptRegionWord.allCases.map {
        row($0.title, .modelerRegion, ["change": .string($0.rawValue)], need: $0 == .fromMask ? "Paint a mask first" : "Paint regions first")
    }

    /// A sculpting tool. Its key works only while the sculpting bar is up,
    /// so its tooltip says it and the row does not.
    private static func brush(_ tool: SculptTool) -> ModelerMenuItem {
        row(tool.title, .modelerBrush, ["brush": .string(tool.rawValue)], tip: tool.keyName.map { "\($0) while sculpting" } ?? tool.detail, toggle: true)
    }

    private static let partNeed = "Pick one part in Layers first"

    /// Where along its path a blended sweep changes shape, and its seam.
    static let blend: [[ModelerMenuRow]] = [
        ModelerBlendEase.allCases.map { ease in
            make(ease.label, .modelerBlend, ["ease": .string(ease.rawValue)], need: "For one blend. With more, right-click it", toggle: true)
        },
        [make(ModelerSkinCommand.turnLeft.title, .modelerBlend, ["turn": .string("left")], need: "For one blend. With more, right-click it"),
         make(ModelerSkinCommand.turnRight.title, .modelerBlend, ["turn": .string("right")], need: "For one blend. With more, right-click it")],
    ]

    /// Measuring, and moving the view.
    public static let measuring: [[ModelerMenuItem]] = [
        [tool(.tape), tool(.protractor)],
        [tool(.orbit), tool(.pan), tool(.zoom)],
    ]
}

extension ModelerCageCommand {
    /// What to pick first, when the pick does not suit it.
    public var need: String {
        switch self {
        case .makeSmooth: "Pick a solid's face, or a surface"
        case .extrude: "Pick faces or open edges of a smooth object"
        case .inset: "Pick faces of a smooth object"
        case .loopCut: "Pick an edge of a smooth object"
        case .slide: "Pick a loop of edges of a smooth object"
        case .crease: "Pick edges or points of a smooth object"
        case .merge: "Pick two points or an edge of a smooth object"
        case .dissolve: "Pick edges or points of a smooth object"
        case .bridge: "Pick two faces or loops of a smooth object"
        }
    }
}
