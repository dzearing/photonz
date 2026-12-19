import Foundation
@testable import PhotonzCore
import Testing

/// The Photonz skill (`plugin/skills/photonz/SKILL.md`) keeps up with the
/// tools the app offers an agent. A tool the skill never names is a tool an
/// agent reaches for only by luck, and an argument it never names is one an
/// agent does the old, harder way. So every tool is named in the skill, and
/// every argument is either named there or written down in
/// `plugin/skill-ledger.json` as left to the tool's own schema (which an agent
/// always reads), on purpose. Adding a tool or an argument without doing one
/// of those fails here.
@Suite("Agent skill: knows every tool and argument")
struct AgentSkillCoverageTests {

    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    static func tool(_ name: String, _ arguments: [String]) -> AgentTool {
        AgentTool(name: name, description: "",
                  inputSchema: ["type": "object",
                                "properties": .object(Dictionary(uniqueKeysWithValues: arguments.map { ($0, AgentJSON.object([:])) }))])
    }

    // MARK: How a name counts

    @Test("A tool counts as named only in code type, never as a word in a sentence")
    func namesInCode() {
        let skill = "Cut the clip with `cut`, then trim it. Use `set_layer` (`x`, `y`) and `look: painting`."
        let names = AgentSkillCoverage.namesInCode(skill)
        #expect(names.contains("cut"))
        #expect(names.contains("set_layer"))
        #expect(names.contains("x"))
        #expect(names.contains("look"))
        #expect(!names.contains("trim"), "a word in prose is not a tool named")
        #expect(!names.contains("Cut"))
    }

    @Test("A fenced block's names count too")
    func fencedCounts() {
        let skill = "Like this:\n```\nmove_piece(piece: \"card\", move: \"deal\")\n```\n"
        let names = AgentSkillCoverage.namesInCode(skill)
        #expect(names.contains("move_piece"))
        #expect(names.contains("piece"))
    }

    @Test("A name with hyphens counts whole")
    func hyphens() {
        let names = AgentSkillCoverage.namesInCode("`move` `fly-to`, `device` `macbook-pro`, `--flag`")
        #expect(names.contains("fly-to"))
        #expect(names.contains("macbook-pro"))
        #expect(names.contains("flag"))
    }

    @Test("A missing tool, a missing argument and a ledger line for something gone are each reported")
    func reports() {
        let tools = [Self.tool("cut", ["seconds", "track"]), Self.tool("add_lens", ["kind", "shine"])]
        let skill = "Use `cut` at `seconds`. `kind` picks the lens."
        let ledger = AgentSkillCoverage.Ledger(
            toolsLeftOut: [:],
            argumentsLeftToTheSchema: ["cut": ["track"], "trim": ["edge"]])
        let report = AgentSkillCoverage.check(tools: tools, skill: skill, ledger: ledger)
        #expect(report.missingTools == ["add_lens"])
        #expect(report.missingArguments == ["add_lens.shine"])
        #expect(report.ledgerForWhatIsGone == ["trim.edge"])
        #expect(!report.isClean)
    }

    @Test("A tool left out on purpose needs its reason, and then its arguments need nothing")
    func leftOut() {
        let tools = [Self.tool("debug_dump", ["depth"])]
        let clean = AgentSkillCoverage.check(tools: tools, skill: "",
                                             ledger: .init(toolsLeftOut: ["debug_dump": "for the app's own tests"],
                                                           argumentsLeftToTheSchema: [:]))
        #expect(clean.isClean)
        let noReason = AgentSkillCoverage.check(tools: tools, skill: "",
                                                ledger: .init(toolsLeftOut: ["debug_dump": " "],
                                                              argumentsLeftToTheSchema: [:]))
        #expect(noReason.missingTools == ["debug_dump"])
    }

    @Test("A kind the app offers that the skill never names is reported, choice by choice")
    func everyValue() {
        let tool = AgentTool(name: "set_transition", description: "", inputSchema: [
            "type": "object",
            "properties": ["kind": ["type": "string", "enum": ["dissolve", "whipPan", "spin"]]],
        ])
        let skill = "`set_transition` `kind` `dissolve` or `whipPan`."
        let report = AgentSkillCoverage.check(
            tools: [tool], skill: skill,
            ledger: .init(toolsLeftOut: [:], argumentsLeftToTheSchema: [:],
                          everyValueTaught: ["set_transition.kind", "set_transition.gone"]))
        #expect(report.missingValues == ["set_transition.kind=spin"])
        #expect(report.ledgerForWhatIsGone == ["set_transition.gone"])
    }

    // MARK: The real skill against the real tools

    static var skillFolder: URL { root.appendingPathComponent("plugin/skills/photonz") }

    @Test("The skill names every tool the app offers, every argument or its ledger line, and every kind")
    func realSkillKeepsUp() throws {
        let skill = try AgentSkillCoverage.readSkill(folder: Self.skillFolder)
        let whole = ([skill.main] + skill.recipes.keys.sorted().compactMap { skill.recipes[$0] }).joined(separator: "\n")
        let ledger = try JSONDecoder().decode(
            AgentSkillCoverage.Ledger.self,
            from: Data(contentsOf: Self.root.appendingPathComponent("plugin/skill-ledger.json")))
        let report = AgentSkillCoverage.check(tools: AgentTools.all, skill: whole, ledger: ledger)
        #expect(report.missingTools.isEmpty,
                "Tools the skill never names (teach each in plugin/skills/photonz, or list it in plugin/skill-ledger.json's toolsLeftOut with why): \(report.missingTools)")
        #expect(report.missingArguments.isEmpty,
                "Arguments the skill never names (teach each in the skill where it changes how an agent works, or add it to plugin/skill-ledger.json's argumentsLeftToTheSchema when the tool's own schema says all an agent needs): \(report.missingArguments)")
        #expect(report.missingValues.isEmpty,
                "Kinds the app offers that the skill never names (teach each where an agent picks one): \(report.missingValues)")
        #expect(report.ledgerForWhatIsGone.isEmpty,
                "Ledger lines for tools or arguments that no longer exist (take them out of plugin/skill-ledger.json): \(report.ledgerForWhatIsGone)")
    }

    @Test("Every tool is on the map an agent reads first, not only in a recipe")
    func everyToolOnTheMap() throws {
        let skill = try AgentSkillCoverage.readSkill(folder: Self.skillFolder)
        let ledger = try JSONDecoder().decode(
            AgentSkillCoverage.Ledger.self,
            from: Data(contentsOf: Self.root.appendingPathComponent("plugin/skill-ledger.json")))
        let onTheMap = AgentSkillCoverage.namesInCode(skill.main)
        let missing = AgentTools.all.map(\.name).filter { !onTheMap.contains($0) && ledger.toolsLeftOut[$0] == nil }
        #expect(missing.isEmpty, "Tools SKILL.md itself never names, so an agent that has not opened the right recipe never hears of them: \(missing)")
    }

    @Test("Every recipe SKILL.md points to is there, and every recipe there is pointed to")
    func recipesLinked() throws {
        let skill = try AgentSkillCoverage.readSkill(folder: Self.skillFolder)
        for name in skill.recipes.keys {
            #expect(skill.main.contains("`recipes/" + name + "`"), "recipes/\(name) is never pointed to from SKILL.md")
        }
        let pointed = skill.main.components(separatedBy: "`recipes/").dropFirst().compactMap { $0.split(separator: "`").first }
        for name in pointed { #expect(skill.recipes[String(name)] != nil, "SKILL.md points to recipes/\(name), which is not there") }
    }

    @Test("The screenshot reel recipe names every music preset the app ships, so an agent picks one without listing them")
    func reelRecipeNamesTheMusic() throws {
        let recipe = try String(contentsOf: Self.skillFolder.appendingPathComponent("recipes/reel-from-screenshots.md"), encoding: .utf8)
        let shipped = try JSONSerialization.jsonObject(
            with: Data(contentsOf: Self.root.appendingPathComponent("Resources/MusicPresets/presets.json"))) as? [String: Any]
        let ids = (shipped?["presets"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
        #expect(!ids.isEmpty)
        let named = AgentSkillCoverage.namesInCode(recipe)
        let missing = ids.filter { !named.contains($0) }
        #expect(missing.isEmpty, "Presets recipes/reel-from-screenshots.md never names in code type: \(missing)")
        // Nor any music taken off the shelf.
        for id in RetiredMusic.standIns.keys { #expect(!named.contains(id), "the recipe still offers \(id)") }
    }

    @Test("The skill stays short enough to read")
    func skillStaysShort() throws {
        let skill = try AgentSkillCoverage.readSkill(folder: Self.skillFolder)
        let whole = skill.main.utf8.count + skill.recipes.values.map(\.utf8.count).reduce(0, +)
        // SKILL.md is read whole before an agent's first call, so it holds the
        // loop and the map; a method lives in its recipe. Cut the old way a
        // newer tool replaced before adding beside it.
        #expect(skill.main.utf8.count <= AgentSkillCoverage.mainBudgetBytes,
                "SKILL.md is \(skill.main.utf8.count) bytes, over its \(AgentSkillCoverage.mainBudgetBytes) budget")
        #expect(whole <= AgentSkillCoverage.wholeBudgetBytes,
                "The skill is \(whole) bytes with its recipes, over its \(AgentSkillCoverage.wholeBudgetBytes) budget")
        // A recipe is read when its kind of work starts, so what an agent
        // reads at once is SKILL.md and the one or two recipes its work needs.
        for (name, text) in skill.recipes {
            #expect(text.utf8.count <= AgentSkillCoverage.recipeBudgetBytes,
                    "recipes/\(name) is \(text.utf8.count) bytes, over the \(AgentSkillCoverage.recipeBudgetBytes) a recipe may be: split it by the work an agent starts")
        }
    }

    @Test("A recipe over its budget is caught, and the skill's ceiling leaves room for the split reel teaching")
    func recipeBudgetHasRoom() {
        // 2026-12-13: one 44 KB reel recipe filled the whole skill to 11 bytes
        // under its 80 KB ceiling, so each reel lesson cost another lesson.
        #expect(AgentSkillCoverage.recipeBudgetBytes <= AgentSkillCoverage.mainBudgetBytes)
        #expect(AgentSkillCoverage.wholeBudgetBytes >= 100_000)
    }
}
