#if PHOTONZ_PLAYTEST
import AppKit
import PhotonzCore

/// Probe-only (`--agent-skill-diag <home>`): runs the refresh every launch
/// runs (`AgentSkillKeeper`), with this bundle's real skill and helper, against
/// the home folder given instead of the person's, then writes what it did to
/// /tmp/photonz-agent-skill-diag.txt and quits. `queue/bin/skill-refresh-drill.sh`
/// sets up homes in each state and reads the answer.
@MainActor
enum AgentSkillDiag {
    static let argument = "--agent-skill-diag"

    static var requested: Bool { CommandLine.arguments.contains(argument) }

    static func runIfRequested() {
        guard requested else { return }
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: argument), index + 1 < arguments.count else { return }
        let home = arguments[index + 1]
        let ours = AgentInstaller.forThisApp
        let refresher = AgentSkillRefresh(home: home, bundledSkill: ours.bundledSkill, bundlePath: ours.bundlePath,
                                          helperPath: ours.helperPath, serverName: ours.serverName)
        Task.detached {
            let outcomes = refresher.run()
            let lines = ["home: \(home)", "helper: \(refresher.helperPath)", "server: \(refresher.serverName)"]
                + AgentSetup.Tool.allCases.map { "\($0.rawValue): \(outcomes[$0].map { "\($0)" } ?? "none")" }
            try? (lines.joined(separator: "\n") + "\n").write(toFile: "/tmp/photonz-agent-skill-diag.txt",
                                                               atomically: true, encoding: .utf8)
            await MainActor.run { NSApp.terminate(nil) }
        }
    }
}
#endif
