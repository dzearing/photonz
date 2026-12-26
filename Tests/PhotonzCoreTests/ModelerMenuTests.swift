import Foundation
@testable import PhotonzCore
import Testing

/// The Model menu: every modelling command by family, each with its key and
/// what to pick first (`ModelerMenu`).
@Suite("The Model menu")
struct ModelerMenuTests {

    @Test("Draw, Shape, Smooth, Surfaces, Sculpt, Parts, in that order")
    func families() {
        #expect(ModelerMenuFamily.allCases.map(\.title) == ["Draw", "Shape", "Smooth", "Surfaces", "Sculpt", "Parts"])
        #expect(MenuBarOrder.documentMenus.contains(ModelerMenu.title))
    }

    @Test("Every tool is in it once, with its key")
    func everyTool() {
        let tools = ModelerMenu.rows.compactMap { row -> ModelerTool? in if case .tool(let t) = row.act { t } else { nil } }
        #expect(Set(tools) == Set(ModelerTool.allCases) && tools.count == ModelerTool.allCases.count)
        for row in ModelerMenu.rows {
            if case .tool(let tool) = row.act { #expect(row.key?.character == tool.letter, "\(tool)") }
        }
    }

    @Test("No two rows share a key, and no two in a submenu a title")
    func oneRowEach() {
        let keys = ModelerMenu.rows.compactMap(\.key)
        #expect(Set(keys).count == keys.count)
        for family in ModelerMenuFamily.allCases {
            for group in [ModelerMenu.items(in: family).flatMap { $0 }] {
                let titles = group.map { item -> String in
                    switch item {
                    case .row(let row): row.title
                    case .submenu(let title, _): title
                    }
                }
                #expect(Set(titles).count == titles.count, "\(family.title)")
            }
        }
    }

    @Test("A command an agent runs says it is in the submenu it is in")
    func pathsAgree() throws {
        for family in ModelerMenuFamily.allCases {
            for id in Set(ModelerMenu.items(in: family).flatMap { $0 }.flatMap(\.rows).compactMap(\.command)) {
                let command = try #require(AppCommandTable.all.first { $0.id == id }, "\(id)")
                guard id.rawValue.hasPrefix("modeler_") else { continue }
                #expect(command.menu == "Model > \(family.title)", "\(id.rawValue)")
            }
        }
    }

    @Test("A row that can be grey says what to pick, in a few words")
    func everyGreyRowSaysWhy() {
        // Live whenever the view is up.
        let always: Set<AppCommandID> = [.modelerPickMode, .modelerRoundCorners, .modelerKeepLevel, .modelerLeaveCopy,
                                           .modelerLeaveOutline, .modelerBrush, .modelerAddLamp, .modelerAddShape]
        for row in ModelerMenu.rows {
            guard let id = row.command else { continue }
            #expect((row.need != nil) != always.contains(id), "\(row.title)")
            if row.need != nil { #expect(!row.help(isLive: false).isEmpty) }
            for words in [row.need, row.tip].compactMap({ $0 }) {
                #expect(words.count <= 45 && !words.hasSuffix(".") && !words.contains("\u{2014}"), "\(words)")
            }
            #expect(row.title.count <= 30)
        }
        for command in ModelerSkinCommand.allCases { #expect(!command.need.isEmpty && command.need.count <= 45, "\(command.need)") }
    }
}
