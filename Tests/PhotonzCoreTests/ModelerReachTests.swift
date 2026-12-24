import Foundation
@testable import PhotonzCore
import Testing

/// Everything an agent can do to a model, a person can do from the modelling
/// window. The list of what an agent can do is read from the tool itself, so
/// a new step, choice or command with no place in the window fails here until
/// one is given to it (`ModelerReach`), and every place named is checked
/// against the window's own source.
@Suite("Every modelling step has a place in the window")
struct ModelerReachTests {

    // MARK: What an agent can do

    /// Every key a step may carry, from the schema agents are sent.
    static func stepKeys() throws -> [String: AgentJSON] {
        let json = try #require(AgentTools.modelerTool.inputSchema.objectValue?["properties"]?.objectValue?["steps"])
        return try #require(json.objectValue?["items"]?.objectValue?["properties"]?.objectValue)
    }

    static func enumWords(_ json: AgentJSON?) -> [String] {
        json?.objectValue?["enum"]?.arrayValue?.compactMap(\.stringValue) ?? []
    }

    /// Keys whose choices are each a step of their own.
    static let spread: [String: String] = ["draw": "draw", "do": "cage", "shape": "soften"]

    @Test("Every step and value model_solid takes is in the inventory")
    func everyStepIsListed() throws {
        let keys = try Self.stepKeys()
        #expect(keys.count > 60, "the schema was not read")
        let known = Set(ModelerReach.choices.keys).union(ModelerReach.given).union(ModelerReach.workedOut.keys)
            .union(ModelerReach.owed.keys)
        for (key, json) in keys.sorted(by: { $0.key < $1.key }) {
            if let family = Self.spread[key] {
                let words = Self.enumWords(json)
                #expect(!words.isEmpty)
                for word in words {
                    #expect(ModelerReach.steps["\(family).\(word)"] != nil,
                            "\(family) \(word) has no place in the modelling window: give it one in ModelerReach.steps")
                }
            } else {
                let isStep = ModelerReach.steps[key] != nil || ModelerReach.steps.keys.contains { $0.hasPrefix(key + ".") }
                #expect(isStep || known.contains(key), "model_solid's \(key) has no place in the modelling window: give it one in ModelerReach")
            }
            // What is inside one (followPath's profile, its ease).
            for inner in json.objectValue?["properties"]?.objectValue?.keys.sorted() ?? [] {
                let isIt = known.contains(inner) || Self.insideFollowPath[inner] != nil
                #expect(isIt, "\(key)'s \(inner) has no place in the modelling window")
            }
        }
    }

    /// followPath's own values a person gives by what they draw or click.
    static let insideFollowPath = [
        "holes": "a face with holes in it carries them", "path": "the path clicked",
        "hold": "Keep Level", "open": "a drawn face is always capped",
    ]

    /// The repository's root, from this file's place in it.
    static var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    @Test("A step owed a place names a task that is still open, and is a step model_solid takes")
    func owedStepsNameOpenTasks() throws {
        let keys = try Self.stepKeys()
        let tasks = Self.root.appendingPathComponent("queue/tasks")
        let folders = (try? FileManager.default.contentsOfDirectory(atPath: tasks.path)) ?? []
        for (step, task) in ModelerReach.owed.sorted(by: { $0.key < $1.key }) {
            #expect(keys[step] != nil, "\(step) is owed a place but model_solid no longer takes it")
            let file = folders.lazy.map { tasks.appendingPathComponent($0).appendingPathComponent(task + ".json") }
                .first { FileManager.default.fileExists(atPath: $0.path) }
            let found = try #require(file, "\(step) is owed a place by \(task), which is not in the queue")
            let json = try JSONSerialization.jsonObject(with: Data(contentsOf: found)) as? [String: Any]
            let status = json?["status"] as? String ?? ""
            #expect(!["done", "dropped"].contains(status),
                    "\(task) is \(status) but \(step) still has no place in the modelling window: give it one in ModelerReach")
        }
    }

    @Test("Nothing in the inventory is a step that is gone")
    func nothingIsStale() throws {
        let keys = try Self.stepKeys()
        for step in ModelerReach.steps.keys {
            let parts = step.split(separator: ".").map(String.init)
            if parts.count == 2 {
                let key = try #require(Self.spread.first { $0.value == parts[0] }?.key, "\(step)")
                #expect(Self.enumWords(keys[key]).contains(parts[1]), "\(step)")
            } else {
                #expect(keys[step] != nil, "\(step)")
            }
        }
        let inner = Set(keys["followPath"]?.objectValue?["properties"]?.objectValue?.keys.map { $0 } ?? [])
        for value in Set(ModelerReach.choices.keys).union(ModelerReach.given).union(ModelerReach.workedOut.keys) {
            #expect(keys[value] != nil || inner.contains(value), "\(value)")
        }
    }

    @Test("Every arrange word is in the inventory")
    func everyArrangeWordIsListed() {
        #expect(Set(ModelerReach.arrange.keys) == Set(AgentTools.arrangeWords))
    }

    @Test("Every modeler command is a row of the Model menu, or of the menu its place is in")
    func everyCommandIsInAMenu() throws {
        let inModel = Set(ModelerMenu.rows.compactMap(\.command))
        let commands = try MenuSource.text("Sources/Photonz/EditorCommands.swift")
        for id in AppCommandID.allCases where id.rawValue.hasPrefix("modeler_") && !inModel.contains(id) {
            #expect(commands.contains("\(id)"), "\(id.rawValue) has no menu bar row")
            let path = AppCommandTable.all.first { $0.id == id }?.menu ?? ""
            #expect(!path.hasPrefix(ModelerMenu.title), "\(id.rawValue) says it is in \(path) and is not")
        }
    }

    // MARK: The places are real

    @Test("Every place the inventory names is in the window")
    func everyPlaceIsReal() throws {
        let all = Array(ModelerReach.steps) + Array(ModelerReach.choices) + Array(ModelerReach.arrange)
        for (name, places) in all {
            #expect(!places.isEmpty, "\(name) has no place")
            for place in places { #expect(try Self.isReal(place), "\(name): \(place.words) is not there") }
        }
        let checked = try Self.isReal(.rightClick("Not a Row")) || Self.isReal(.menu("Not a Row"))
            || Self.isReal(.panel("Not a Row")) || Self.isReal(.layers("Not a Row"))
        #expect(!checked, "the check finds rows that are not there")
    }

    static func isReal(_ place: ModelerPlace) throws -> Bool {
        switch place {
        case .tool(let tool): return ModelerMenu.rows.contains { $0.act == .tool(tool) }
        case .menu(let title): return ModelerMenu.rows.contains { $0.title == title }
        case .rightClick(let title): return try says(title, in: ["ModelerSceneView.swift"])
        // The rows only some brushes have are written out in `SculptExtra`.
        case .panel(let label) where SculptTool.allCases.contains { tool in
            ([.made(.scales), .made(.pebbles)] as [SculptTextureChoice]).contains { SculptExtra.of(tool, $0).contains { $0.title(for: tool) == label } }
        }:
            return try MenuSource.text("Sources/Photonz/Modeler/ModelerPickInspector.swift").contains("s.desk.extras")
        // How hard a brush works, by what the brush in hand calls it.
        case .panel(let label) where SculptTool.allCases.contains { $0.strengthTitle == label }:
            return try MenuSource.text("Sources/Photonz/Modeler/ModelerPickInspector.swift").contains("tool.strengthTitle")
        case .panel(let label): return try says(label, in: ["ModelerPickInspector.swift", "ModelerFinishRows.swift", "SculptTextureGallery.swift"])
        case .layers(let what): return try says(what, in: ["ModelPartRows.swift"])
        }
    }

    /// Written out in one of the files, or by the name of the case that is
    /// titled so.
    private static func says(_ title: String, in files: [String]) throws -> Bool {
        let text = try files.map { try MenuSource.text("Sources/Photonz/Modeler/" + $0) }.joined()
        if text.contains("\"\(title)") || text.contains("\(title)(") { return true }
        let cases = ModelerTool.allCases.filter { $0.title == title }.map { "\($0)" }
            + ModelerCageCommand.allCases.filter { $0.title == title }.map { "\($0)" }
            + ModelerSkinCommand.allCases.filter { $0.title == title }.map { "\($0)" }
            + ModelerSoftening.Shape.allCases.filter { $0.title == title }.map { "\($0)" }
            + ModelerMenu.rows.filter { $0.title == title }.compactMap { $0.command.map { "\($0)" } }
            + (MenuToggleNames.layerVisible == title ? ["layerVisible"] : [])
        return cases.contains { name in
            text.range(of: "\\.\(name)\\b", options: .regularExpression) != nil
        }
    }
}

/// A source file of the app, read as text.
enum MenuSource {
    static func text(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }
}
