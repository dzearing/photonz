import Foundation
import PhotonzCore

/// Keeps the Photonz skill an agent reads current with this copy of the app
/// (`AgentSkillRefresh`): on every launch, off the main thread, a skill Photonz
/// installed is replaced by this build's when this build's own server is the
/// one Claude Code or Copilot runs and the copy there is older. No click, no
/// window; Settings > Agents reads it as installed afterwards.
enum AgentSkillKeeper {

    @MainActor static func refreshOnLaunch() {
        let refresher = AgentInstaller.forThisApp.refresher
        Task.detached(priority: .utility) {
            let outcomes = refresher.run()
            for (tool, outcome) in outcomes.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
                switch outcome {
                case .updated: NSLog("Photonz agents: brought the %@ skill up to date", tool.rawValue)
                case .failed(let words): NSLog("Photonz agents: could not update the %@ skill: %@", tool.rawValue, words)
                default: break
                }
            }
        }
    }
}
