import Foundation

/// Keeping the installed Photonz skill current (`docs/design/agent-mcp.md`,
/// "Keeping the skill current"). Install copies the skill that ships inside the
/// app into the folder Claude Code or Copilot reads skills from, a copy so it
/// keeps working if the app moves. A copy goes stale the moment the app is
/// updated, and until 2026-12-07 nothing brought it back up to date unless the
/// person found Settings > Agents and pressed Install again: on the user's Mac
/// the copy an agent read was six weeks and a fifth of the skill behind.
///
/// So every launch runs this. It replaces a copy only when all of these hold:
///  * Photonz put it there (the marker), and it is not the repo's own link;
///  * this build's own server is the one that tool runs, so the skill always
///    describes the tools the agent will actually be talking to, and a build
///    the person never registered (the loop's probe, a second copy) leaves it be;
///  * the copy there is not newer than this build's (the stamp), so two
///    registered builds never undo each other.
/// Nothing is ever installed where it was not, and a skill of the same name
/// that is not Photonz's is never touched.
public struct AgentSkillRefresh: Sendable {

    public let home: String
    /// The skill folder inside the bundle (`Contents/Resources/AgentSkill/photonz`).
    public let bundledSkill: String
    /// What the marker records: the copy of the app that put the skill there.
    public let bundlePath: String
    /// This build's bridge program, to tell whether a tool runs this build.
    public let helperPath: String
    /// The name this build installs its server under (`AgentSetup.serverName`).
    public let serverName: String

    public init(home: String, bundledSkill: String, bundlePath: String, helperPath: String, serverName: String) {
        self.home = home
        self.bundledSkill = bundledSkill
        self.bundlePath = bundlePath
        self.helperPath = helperPath
        self.serverName = serverName
    }

    public enum Outcome: Equatable, Sendable {
        case updated
        case upToDate
        /// No skill of Photonz's there: nothing to keep current.
        case notInstalled
        /// A skill of that name that Photonz did not put there.
        case notOurs
        /// The repo's own link to `plugin/skills/photonz`, always current.
        case aLink
        /// The tool runs another build's server; that build keeps the skill.
        case anotherBuildsServer
        /// The copy there came from a newer build.
        case newerThere
        /// This build carries no skill (a bare `swift build`).
        case noBundledSkill
        case failed(String)
    }

    /// Brings each tool's copy up to date, and says what it did.
    public func run() -> [AgentSetup.Tool: Outcome] {
        var outcomes: [AgentSetup.Tool: Outcome] = [:]
        for tool in AgentSetup.Tool.allCases { outcomes[tool] = refresh(tool) }
        return outcomes
    }

    public func refresh(_ tool: AgentSetup.Tool) -> Outcome {
        guard let bundled = read(bundledSkill + "/SKILL.md") else { return .noBundledSkill }
        let skills = skillsDirectory(tool)
        let folder = skills + "/" + AgentSetup.skillName
        let manager = FileManager.default
        let link = try? manager.destinationOfSymbolicLink(atPath: folder)
        let exists = link != nil || manager.fileExists(atPath: folder)
        let slot = AgentSetup.skillSlot(exists: exists, linkDestination: link,
                                        marked: link == nil && manager.fileExists(atPath: folder + "/" + AgentSetup.markerName),
                                        installed: link == nil ? read(folder + "/SKILL.md") : nil, bundled: bundled)
        let decision = AgentSetup.skillRefresh(
            slot: slot, isLink: link != nil, ownServerRuns: ownServerRuns(tool),
            installedStamp: link == nil ? AgentSetup.stamp(from: read(folder + "/" + AgentSetup.stampName)) : nil,
            bundledStamp: AgentSetup.stamp(from: read(bundledSkill + "/" + AgentSetup.stampName)))
        switch decision {
        case .leave(let outcome): return outcome
        case .replace:
            do {
                try place(in: skills)
                return .updated
            } catch {
                return .failed(error.localizedDescription)
            }
        }
    }

    /// Puts this build's skill in `skills`, marked as Photonz's, in one swap:
    /// an agent session starting at that moment reads the old copy or the new
    /// one, never half of each. Install calls this too. A link there (the
    /// repo's) is taken out first; whether anything there may be replaced at
    /// all is the caller's call.
    public func place(in skills: String) throws {
        let manager = FileManager.default
        let folder = skills + "/" + AgentSetup.skillName
        try manager.createDirectory(atPath: skills, withIntermediateDirectories: true)
        let incoming = skills + "/.photonz-incoming-" + UUID().uuidString
        try manager.copyItem(atPath: bundledSkill, toPath: incoming)
        do {
            try Data((bundlePath + "\n").utf8).write(to: URL(fileURLWithPath: incoming + "/" + AgentSetup.markerName))
            if (try? manager.destinationOfSymbolicLink(atPath: folder)) != nil {
                try manager.removeItem(atPath: folder)
            }
            if manager.fileExists(atPath: folder) {
                _ = try manager.replaceItemAt(URL(fileURLWithPath: folder), withItemAt: URL(fileURLWithPath: incoming))
            } else {
                try manager.moveItem(atPath: incoming, toPath: folder)
            }
        } catch {
            try? manager.removeItem(atPath: incoming)
            throw error
        }
    }

    // MARK: Where each tool looks

    func skillsDirectory(_ tool: AgentSetup.Tool) -> String {
        switch tool {
        case .claudeCode: AgentSetup.claudeSkillsDirectory(home: home)
        case .copilot: AgentSetup.copilotSkillsDirectory(home: home)
        }
    }

    /// Whether the tool runs this build's server under this build's name.
    func ownServerRuns(_ tool: AgentSetup.Tool) -> Bool {
        let configs: [(String, AgentSetup.ConfigFormat)] = switch tool {
        case .claudeCode: [(AgentSetup.claudeConfigPath(home: home), .claudeCode)]
        case .copilot:
            [(AgentSetup.copilotConfigPath(home: home), .copilotCLI)]
                + AgentSetup.VSCodeEdition.allCases.map { (AgentSetup.vsCodeConfigPath(home: home, edition: $0), .vsCode) }
        }
        return configs.contains { path, format in
            AgentSetup.command(named: serverName, in: read(path), format: format) == helperPath
        }
    }

    private func read(_ path: String) -> String? {
        try? String(contentsOfFile: path, encoding: .utf8)
    }
}

extension AgentSetup {

    /// The file `Scripts/build-app.sh` writes into the bundled skill: when the
    /// skill last changed, in seconds since 1970. It travels with every copy,
    /// so two builds can tell which skill is newer.
    public static let stampName = ".photonz-skill-stamp"

    public static func stamp(from text: String?) -> Int? {
        text.flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    public enum SkillRefresh: Equatable, Sendable {
        case replace
        case leave(AgentSkillRefresh.Outcome)
    }

    /// Whether a launch puts its skill in place of the copy there. A copy with
    /// no stamp is from before stamps, so older than any build that has one.
    public static func skillRefresh(slot: Slot, isLink: Bool, ownServerRuns: Bool,
                                    installedStamp: Int?, bundledStamp: Int?) -> SkillRefresh {
        if isLink { return .leave(.aLink) }
        switch slot {
        case .absent: return .leave(.notInstalled)
        case .theirs: return .leave(.notOurs)
        case .current where installedStamp == bundledStamp: return .leave(.upToDate)
        case .current, .stale: break
        }
        guard ownServerRuns else { return .leave(.anotherBuildsServer) }
        guard (bundledStamp ?? -1) >= (installedStamp ?? -1) else { return .leave(.newerThere) }
        return .replace
    }
}
