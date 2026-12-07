import Foundation
import PhotonzCore
import Testing

/// A skill Photonz installed is kept current by the app itself
/// (`docs/design/agent-mcp.md`, "Keeping the skill current"): every launch of
/// a build whose own server an agent tool runs puts that build's skill in place
/// of an older copy, with no click. These run against real folders on disk, a
/// home of their own each, so what they pin is what a person's home sees.
@Suite("Agent skill: kept current by the app")
struct AgentSkillRefreshTests {

    /// A home folder, a bundle with a skill and a helper in it, and the
    /// refresher pointed at both.
    struct Place {
        let root: URL
        var home: String { root.path + "/home" }
        var bundle: String { root.path + "/Photonz.app" }
        var bundledSkill: String { bundle + "/Contents/Resources/AgentSkill/photonz" }
        var helper: String { bundle + "/Contents/Helpers/photonz-mcp" }
        var claudeSkill: String { home + "/.claude/skills/photonz" }
        var copilotSkill: String { home + "/.copilot/skills/photonz" }

        init(bundled: String = "# new skill\n", stamp: Int? = 2000) throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("skill-refresh-" + UUID().uuidString)
            try FileManager.default.createDirectory(atPath: bundledSkill + "/demo-reel",
                                                    withIntermediateDirectories: true)
            try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
            try bundled.write(toFile: bundledSkill + "/SKILL.md", atomically: true, encoding: .utf8)
            try "kit".write(toFile: bundledSkill + "/demo-reel/kit.html", atomically: true, encoding: .utf8)
            if let stamp {
                try "\(stamp)\n".write(toFile: bundledSkill + "/" + AgentSetup.stampName,
                                        atomically: true, encoding: .utf8)
            }
        }

        var refresher: AgentSkillRefresh {
            AgentSkillRefresh(home: home, bundledSkill: bundledSkill, bundlePath: bundle,
                              helperPath: helper, serverName: "photonz")
        }

        /// A skill folder as an older Photonz left it: marked, optionally stamped.
        func installOld(at folder: String, text: String = "# old skill\n", stamp: Int? = nil,
                        marked: Bool = true) throws {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            try text.write(toFile: folder + "/SKILL.md", atomically: true, encoding: .utf8)
            if marked {
                try "/Applications/Photonz.app\n".write(toFile: folder + "/" + AgentSetup.markerName,
                                                         atomically: true, encoding: .utf8)
            }
            if let stamp {
                try "\(stamp)\n".write(toFile: folder + "/" + AgentSetup.stampName, atomically: true, encoding: .utf8)
            }
        }

        func registerClaude(command: String) throws {
            let text = try AgentSetup.adding(name: "photonz", command: command, to: nil, format: .claudeCode)
            try text.write(toFile: AgentSetup.claudeConfigPath(home: home), atomically: true, encoding: .utf8)
        }

        func registerCopilot(command: String) throws {
            let path = AgentSetup.copilotConfigPath(home: home)
            try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                    withIntermediateDirectories: true)
            let text = try AgentSetup.adding(name: "photonz", command: command, to: nil, format: .copilotCLI)
            try text.write(toFile: path, atomically: true, encoding: .utf8)
        }

        func read(_ path: String) -> String? { try? String(contentsOfFile: path, encoding: .utf8) }

        func cleanUp() { try? FileManager.default.removeItem(at: root) }
    }

    @Test("An older copy Photonz installed is replaced whole, demo kit and marker included, with no click")
    func replacesAnOlderCopy() throws {
        let place = try Place()
        defer { place.cleanUp() }
        try place.registerClaude(command: place.helper)
        try place.installOld(at: place.claudeSkill)

        let outcome = place.refresher.run()

        #expect(outcome[.claudeCode] == .updated)
        #expect(place.read(place.claudeSkill + "/SKILL.md") == "# new skill\n")
        #expect(place.read(place.claudeSkill + "/demo-reel/kit.html") == "kit")
        #expect(place.read(place.claudeSkill + "/" + AgentSetup.stampName) == "2000\n")
        #expect(place.read(place.claudeSkill + "/" + AgentSetup.markerName) == place.bundle + "\n")
        // Nothing is left beside it: no half-swapped folder an agent could find.
        let left = try FileManager.default.contentsOfDirectory(atPath: place.home + "/.claude/skills")
        #expect(left == ["photonz"])
    }

    @Test("Copilot's copy is kept current the same way")
    func copilotToo() throws {
        let place = try Place()
        defer { place.cleanUp() }
        try place.registerCopilot(command: place.helper)
        try place.installOld(at: place.copilotSkill)

        let outcome = place.refresher.run()

        #expect(outcome[.copilot] == .updated)
        #expect(place.read(place.copilotSkill + "/SKILL.md") == "# new skill\n")
        #expect(outcome[.claudeCode] == .notInstalled)
    }

    @Test("A copy that is already this build's is left as it is")
    func currentLeftAlone() throws {
        let place = try Place()
        defer { place.cleanUp() }
        try place.registerClaude(command: place.helper)
        try place.installOld(at: place.claudeSkill, text: "# new skill\n", stamp: 2000)
        let before = try FileManager.default.attributesOfItem(atPath: place.claudeSkill)[.modificationDate] as? Date

        #expect(place.refresher.run()[.claudeCode] == .upToDate)
        let after = try FileManager.default.attributesOfItem(atPath: place.claudeSkill)[.modificationDate] as? Date
        #expect(before == after)
    }

    @Test("A skill named photonz that Photonz did not put there is never touched")
    func theirsNeverTouched() throws {
        let place = try Place()
        defer { place.cleanUp() }
        try place.registerClaude(command: place.helper)
        try place.installOld(at: place.claudeSkill, text: "# my own photonz notes\n", marked: false)

        #expect(place.refresher.run()[.claudeCode] == .notOurs)
        #expect(place.read(place.claudeSkill + "/SKILL.md") == "# my own photonz notes\n")
    }

    @Test("The repo's own link to the skill is never replaced by a copy")
    func repoLinkLeftAlone() throws {
        let place = try Place()
        defer { place.cleanUp() }
        try place.registerClaude(command: place.helper)
        let repoSkill = place.root.path + "/src/photonz/plugin/skills/photonz"
        try place.installOld(at: repoSkill, text: "# the repo's\n", marked: false)
        try FileManager.default.createDirectory(atPath: place.home + "/.claude/skills", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: place.claudeSkill, withDestinationPath: repoSkill)

        #expect(place.refresher.run()[.claudeCode] == .aLink)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: place.claudeSkill) == repoSkill)
    }

    @Test("Nothing is installed where Photonz was never installed")
    func neverInstalledStaysThatWay() throws {
        let place = try Place()
        defer { place.cleanUp() }
        try place.registerClaude(command: place.helper)

        #expect(place.refresher.run()[.claudeCode] == .notInstalled)
        #expect(!FileManager.default.fileExists(atPath: place.claudeSkill))
    }

    @Test("A build whose own server the tool does not run leaves the skill to the build it does run")
    func anotherBuildsServer() throws {
        let place = try Place()
        defer { place.cleanUp() }
        try place.registerClaude(command: "/Applications/Photonz.app/Contents/Helpers/photonz-mcp")
        try place.installOld(at: place.claudeSkill)

        #expect(place.refresher.run()[.claudeCode] == .anotherBuildsServer)
        #expect(place.read(place.claudeSkill + "/SKILL.md") == "# old skill\n")
    }

    @Test("An older build never puts its older skill over a newer one")
    func neverDowngrades() throws {
        let place = try Place(stamp: 2000)
        defer { place.cleanUp() }
        try place.registerClaude(command: place.helper)
        try place.installOld(at: place.claudeSkill, text: "# newer skill\n", stamp: 3000)

        #expect(place.refresher.run()[.claudeCode] == .newerThere)
        #expect(place.read(place.claudeSkill + "/SKILL.md") == "# newer skill\n")
    }

    @Test("A copy from before stamps existed counts as older than any stamped one")
    func unstampedIsOlder() {
        #expect(AgentSetup.skillRefresh(slot: .stale, isLink: false, ownServerRuns: true,
                                        installedStamp: nil, bundledStamp: 1) == .replace)
        #expect(AgentSetup.skillRefresh(slot: .stale, isLink: false, ownServerRuns: true,
                                        installedStamp: 5, bundledStamp: nil) == .leave(.newerThere))
        #expect(AgentSetup.skillRefresh(slot: .stale, isLink: false, ownServerRuns: true,
                                        installedStamp: 5, bundledStamp: 5) == .replace)
        #expect(AgentSetup.skillRefresh(slot: .current, isLink: false, ownServerRuns: true,
                                        installedStamp: 5, bundledStamp: 5) == .leave(.upToDate))
    }

    @Test("The stamp file reads as a number and nothing else")
    func stampReading() {
        #expect(AgentSetup.stamp(from: "1733580000\n") == 1_733_580_000)
        #expect(AgentSetup.stamp(from: "  42 ") == 42)
        #expect(AgentSetup.stamp(from: "soon") == nil)
        #expect(AgentSetup.stamp(from: nil) == nil)
    }

    @Test("A skill whose stamp moved on counts as changed even when SKILL.md itself did not")
    func stampAloneCounts() throws {
        let place = try Place(bundled: "# same\n", stamp: 3000)
        defer { place.cleanUp() }
        try place.registerClaude(command: place.helper)
        try place.installOld(at: place.claudeSkill, text: "# same\n", stamp: 2000)

        #expect(place.refresher.run()[.claudeCode] == .updated)
        #expect(place.read(place.claudeSkill + "/demo-reel/kit.html") == "kit")
    }

    @Test("A bundle with no skill in it changes nothing")
    func noBundledSkill() throws {
        let place = try Place()
        defer { place.cleanUp() }
        try place.registerClaude(command: place.helper)
        try place.installOld(at: place.claudeSkill)
        try FileManager.default.removeItem(atPath: place.bundledSkill)

        #expect(place.refresher.run()[.claudeCode] == .noBundledSkill)
        #expect(place.read(place.claudeSkill + "/SKILL.md") == "# old skill\n")
    }
}
