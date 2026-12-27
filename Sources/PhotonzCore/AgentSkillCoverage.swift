import Foundation

/// Whether the Photonz skill (`plugin/skills/photonz/SKILL.md`) keeps up with
/// the tools the app offers (`AgentTools.all`). Every tool is named in the
/// skill in code type, and every argument either is too or is written in the
/// ledger (`plugin/skill-ledger.json`) as left to the tool's own schema, which
/// an agent always receives with the tool. Saying neither fails the suite, so
/// a new tool or argument cannot land without someone deciding whether the
/// skill teaches it.
public enum AgentSkillCoverage {

    /// `SKILL.md` is read whole the moment the skill is picked, before the
    /// first call; the recipes beside it only when that kind of work starts.
    /// About 6,000 tokens up front.
    public static let mainBudgetBytes = 24_000
    /// One recipe, read when its kind of work starts: about 5,500 tokens, so
    /// SKILL.md and the two recipes a piece of work needs stay near 17,000.
    /// A recipe over it is split by the work an agent starts, never trimmed
    /// of what that work needs (2026-12-13: the reel recipe was 44 KB).
    public static let recipeBudgetBytes = 22_000
    /// The whole skill, every recipe included: about 30,000 tokens. No agent
    /// reads all of it; this only stops the skill sprawling. Raised from
    /// 110,000 on 2026-12-18 for one new kind of work with its own recipe
    /// (surfaces through drawn curves), and by 3,000 on 2026-12-19 for another
    /// (panels cut with even gaps, walls, rounds that change), and by 2,000 on
    /// 2026-12-21 for a third (wood: floors, finishes, timbers), and by 3,000
    /// the same day for a fourth (walls, stone, tile, brick, carpet, rails),
    /// and by 2,500 on 2026-12-21 for a fifth (sculpting organic forms from a
    /// skeleton of balls), and by 2,000 on 2026-12-21 for that work's brushes
    /// (the strokes that sculpt the skin), and by 1,300 on 2026-12-22 for what is
    /// done with a mask and a cut (armour lifted off, a flat base), and by 2,500
    /// the same day for skin, horns, spikes and the order a sculpt is finished
    /// in, and by 1,900 on 2026-12-22 for sculpting from references (gather,
    /// measure, stand up, compare), and by 1,300 on 2026-12-23 for pressing a
    /// picture, regions and inserted parts, and by 3,000 on 2026-12-24 for one
    /// new kind of work with its own recipe (daylight, lamps and exposure),
    /// and by 500 on 2026-12-27 for the clays a sculpt is judged in, and by
    /// 2,000 the same day for clay matched to pictures and scored;
    /// what an agent
    /// reads at once is held by the two budgets above.
    public static let wholeBudgetBytes = 141_000

    /// The skill's text an agent can read: `SKILL.md` first, then every
    /// recipe (`recipes/*.md`), as one string for the checks.
    public static func readSkill(folder: URL) throws -> (main: String, recipes: [String: String]) {
        let main = try String(contentsOf: folder.appendingPathComponent("SKILL.md"), encoding: .utf8)
        let recipesFolder = folder.appendingPathComponent("recipes")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: recipesFolder.path)) ?? []
        var recipes: [String: String] = [:]
        for name in names where name.hasSuffix(".md") {
            recipes[name] = try String(contentsOf: recipesFolder.appendingPathComponent(name), encoding: .utf8)
        }
        return (main, recipes)
    }

    public struct Ledger: Codable, Equatable, Sendable {
        /// Tools the skill does not teach, each with why.
        public var toolsLeftOut: [String: String]
        /// By tool, the arguments whose schema description says all an agent
        /// needs, so the skill does not repeat them.
        public var argumentsLeftToTheSchema: [String: [String]]
        /// `tool.argument` lists whose every choice the skill names: the ones
        /// that pick a kind of thing (a transition, a camera move, a light), so
        /// a new kind added to the app is a kind the skill teaches.
        public var everyValueTaught: [String]

        public init(toolsLeftOut: [String: String], argumentsLeftToTheSchema: [String: [String]],
                    everyValueTaught: [String] = []) {
            self.toolsLeftOut = toolsLeftOut
            self.argumentsLeftToTheSchema = argumentsLeftToTheSchema
            self.everyValueTaught = everyValueTaught
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            toolsLeftOut = try container.decodeIfPresent([String: String].self, forKey: .toolsLeftOut) ?? [:]
            argumentsLeftToTheSchema = try container.decodeIfPresent([String: [String]].self,
                                                                     forKey: .argumentsLeftToTheSchema) ?? [:]
            everyValueTaught = try container.decodeIfPresent([String].self, forKey: .everyValueTaught) ?? []
        }
    }

    public struct Report: Equatable, Sendable {
        public var missingTools: [String]
        /// `tool.argument`.
        public var missingArguments: [String]
        /// `tool.argument=value` for a choice the skill never names.
        public var missingValues: [String] = []
        /// Ledger lines naming a tool or argument that no longer exists.
        public var ledgerForWhatIsGone: [String]
        public var isClean: Bool {
            missingTools.isEmpty && missingArguments.isEmpty && missingValues.isEmpty && ledgerForWhatIsGone.isEmpty
        }
    }

    public static func check(tools: [AgentTool], skill: String, ledger: Ledger) -> Report {
        let named = namesInCode(skill)
        var missingTools: [String] = []
        var missingArguments: [String] = []
        var gone: [String] = []
        let byName = Dictionary(tools.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        for tool in tools {
            let reason = ledger.toolsLeftOut[tool.name]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !reason.isEmpty { continue }
            if !named.contains(tool.name) { missingTools.append(tool.name) }
            let leftToSchema = Set(ledger.argumentsLeftToTheSchema[tool.name] ?? [])
            for argument in arguments(of: tool) where !named.contains(argument) && !leftToSchema.contains(argument) {
                missingArguments.append(tool.name + "." + argument)
            }
        }
        for name in ledger.toolsLeftOut.keys where byName[name] == nil { gone.append(name) }
        for (name, list) in ledger.argumentsLeftToTheSchema {
            let real = byName[name].map { Set(arguments(of: $0)) } ?? []
            for argument in list where !real.contains(argument) { gone.append(name + "." + argument) }
        }
        var missingValues: [String] = []
        for entry in ledger.everyValueTaught {
            let parts = entry.split(separator: ".", maxSplits: 1).map(String.init)
            guard parts.count == 2, let tool = byName[parts[0]],
                  let property = tool.inputSchema["properties"]?.objectValue?[parts[1]] else {
                gone.append(entry)
                continue
            }
            for value in choices(of: property) where !named.contains(value) {
                missingValues.append(entry + "=" + value)
            }
        }
        return Report(missingTools: missingTools.sorted(), missingArguments: missingArguments.sorted(),
                      missingValues: missingValues.sorted(), ledgerForWhatIsGone: gone.sorted())
    }

    /// The string choices an argument offers: its `enum`, or the `enum` of
    /// each of its `anyOf` alternatives.
    static func choices(of property: AgentJSON) -> [String] {
        var out: [String] = []
        if case .array(let values)? = property["enum"] { out += values.compactMap(\.stringValue) }
        if case .array(let alternatives)? = property["anyOf"] {
            for alternative in alternatives { out += choices(of: alternative) }
        }
        return out
    }

    /// A tool's top-level argument names.
    public static func arguments(of tool: AgentTool) -> [String] {
        (tool.inputSchema["properties"]?.objectValue ?? [:]).keys.sorted()
    }

    /// Every identifier inside code type: `inline spans` and fenced blocks.
    /// A tool or argument counts as named only there, so `cut` names the tool
    /// and "cut the clip" does not.
    public static func namesInCode(_ skill: String) -> Set<String> {
        var names = Set<String>()
        var code = ""
        var inFence = false
        for line in skill.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                inFence.toggle()
                continue
            }
            if inFence {
                code += line + "\n"
                continue
            }
            let parts = line.split(separator: "`", omittingEmptySubsequences: false)
            for (index, part) in parts.enumerated() where index % 2 == 1 { code += part + "\n" }
        }
        // A name may carry hyphens (`fly-to`, `macbook-pro`): it counts whole,
        // and each part counts on its own too.
        func keep(_ token: String) {
            for word in [token] + token.split(separator: "-").map(String.init) {
                let trimmed = word.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
                if !trimmed.isEmpty, !(trimmed.first?.isNumber ?? true) { names.insert(trimmed) }
            }
        }
        var current = ""
        for character in code {
            if character.isASCII, character.isLetter || character.isNumber || character == "_" || character == "-" {
                current.append(character)
            } else {
                keep(current)
                current = ""
            }
        }
        keep(current)
        return names
    }
}
