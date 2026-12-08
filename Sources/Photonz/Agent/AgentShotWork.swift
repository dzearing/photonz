import Foundation
import PhotonzCore

/// add_shot in the running app (`AgentShot.swift`): the screenshot laid on
/// the video the way add_clip lays a still, framed and keyed as a shot, then
/// its words, its light and its pointer through the tools' own door, all as
/// ONE undo step. Nothing it makes is special: every piece is the layer the
/// tool that made it always makes.
@MainActor
enum AgentShotWork {

    struct Made: Encodable {
        var shot: AgentShotFramed
        /// The ids of what else it made: the headline, the line, the pointer.
        var made: [String: String]
    }

    static func answer(_ id: String?, _ call: AgentShot) async throws -> AgentWork.Answer {
        let editor = try AgentDocuments.editor(id).get()
        guard editor.document?.hasTime == true else {
            throw AgentWork.Failure("add_shot: a shot plays in time, so it goes on a video (new_video).")
        }
        // Every part lands in the document the shot started in, by its id: a
        // call that named none once landed its picture in one window and,
        // with another window brought forward meanwhile, its words in that
        // one (the reel-cost eval, 2026-12-07, two agents on one app).
        let pinned = editor.agentID ?? id
        var result: Made?
        try await editor.agentStep {
            // After another beat's screen, on its track, so the two meet at a cut.
            let after = editor.document?.agentShotTrack(atMS: call.atMS)?.uuidString
            let landed = await AgentWork.run(.addClip(document: pinned, clip: call.source, atMS: call.atMS, track: after,
                                                      lengthMS: call.lengthMS))
            let placed = try reply(landed, "add_shot")
            guard let clip = placed?["clip"]?.stringValue, let picture = UUID(uuidString: clip) else {
                throw AgentWork.Failure("add_shot: the screenshot did not land on the video.")
            }
            var document = try AgentWork.document(of: editor)
            let framed: AgentShotFramed
            let followUps: [AgentShotFollowUp]
            switch document.agentFrameShot(call, picture: picture) {
            case .failure(let refused): throw AgentWork.Failure(refused.message)
            case .success(let made): (framed, followUps) = made
            }
            editor.perform { $0 = document }
            var made: [String: String] = [:]
            for followUp in followUps {
                var arguments = followUp.arguments.objectValue ?? [:]
                if let pinned { arguments["document"] = .string(pinned) }
                // The line goes under the headline as it was really set: its
                // height was only a guess from its length until now.
                if let gap = followUp.gapBelowHeadline, let headline = made["headline"].flatMap(UUID.init(uuidString:)),
                   let set = editor.document?.layer(id: headline) {
                    arguments["y"] = .number((Double(set.frame.standardized.maxY) + gap).rounded())
                }
                let request: AgentRequest
                switch AgentTools.request(tool: followUp.tool, arguments: .object(arguments)) {
                case .failure(let refused): throw AgentWork.Failure("add_shot: " + refused.message)
                case .success(let read): request = read
                }
                let answer = try reply(await AgentWork.run(request), "add_shot")
                let key = followUp.tool == "add_text"
                    ? (made["headline"] == nil && call.headline?.isEmpty == false ? "headline" : "line")
                    : followUp.tool == "add_pointer" ? "pointer" : "light"
                if let made1 = answer?["layer"]?.stringValue ?? answer?["id"]?.stringValue {
                    made[key] = made1
                    if let shadow = followUp.shadow {
                        var firm: [String: AgentJSON] = ["layer": .string(made1), "shadow": shadow]
                        if let pinned { firm["document"] = .string(pinned) }
                        if case .success(let set) = AgentTools.request(tool: "set_layer", arguments: .object(firm)) {
                            _ = await AgentWork.run(set)
                        }
                    }
                }
            }
            editor.selectLayer(picture)
            result = Made(shot: framed, made: made)
        }
        return .json(result)
    }

    /// A tool's answer read as JSON, or its refusal thrown under this tool's name.
    private static func reply(_ answer: AgentWork.Answer, _ tool: String) throws -> AgentJSON? {
        let text = answer.content.compactMap { if case .text(let words) = $0 { words } else { nil } }.joined()
        if answer.isError {
            throw AgentWork.Failure(text.hasPrefix(tool) ? text : "\(tool): \(text)")
        }
        return try? AgentJSON.parse(Data(text.utf8))
    }
}
