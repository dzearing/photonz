import Foundation
import PhotonzCore

/// make_reel in the running app (`AgentMakeReel.swift`): the storyboard laid
/// down through the tools' own door, call by call, the way an agent would
/// have sent them (new_video, add_clip background, place_music_preset,
/// add_shot per beat, set_transition, add_title), with the cuts moved onto the
/// music's beats once the music has landed. After the video is made, all of
/// it is ONE undo step. Nothing it makes is special.
@MainActor
enum AgentMakeReelWork {

    struct Beat: Encodable {
        let beat: Int
        let fromSeconds: Double
        let toSeconds: Double
        let headline: String?
        let picture: String?
        let made: [String: String]
    }

    struct Made: Encodable {
        let document: String
        let seconds: Double
        let beats: [Beat]
        let handovers: [String]
        let music: String?
        /// The music asked for is retired, and what plays instead.
        let musicNote: String?
        let backdrop: String?
        let endCard: String?
        let endCardFromSeconds: Double?
        /// How many beats end with the camera diving in on their detail.
        let dives: Int
        /// What watch_video found in the reel just made, worst first, so an
        /// agent fixes those first rather than spending a call to ask
        /// (every agent in the reel-cost eval called watch_video next).
        /// Nil when the watch could not run.
        var problems: [String]?
        var next: String
    }

    static func answer(_ id: String?, _ call: AgentMakeReel) async throws -> AgentWork.Answer {
        var plan = call.plan()
        // What can be refused is refused before a window opens for it.
        if let preset = call.music, MusicPresets.library.pick(named: preset) == nil {
            throw AgentWork.Failure("make_reel: there is no music preset called \(preset). list_music_presets lists them: "
                                    + MusicPresets.library.presets.map(\.id).joined(separator: ", ") + ".")
        }
        // The video: the one named, or a new one at the reel's length.
        let document: String
        if let id {
            document = id
        } else {
            var made: [String: AgentJSON] = ["seconds": .number(Double(plan.totalMS) / 1000)]
            if let size = call.size {
                made["width"] = .number(Double(size.width))
                made["height"] = .number(Double(size.height))
            }
            let opened = try await run("new_video", made)
            guard let named = opened?["video"]?["id"]?.stringValue else {
                throw AgentWork.Failure("make_reel: the new video did not open.")
            }
            document = named
        }
        let editor = try AgentDocuments.editor(document).get()
        guard editor.document?.hasTime == true else {
            throw AgentWork.Failure("make_reel: \(AgentWork.title(of: editor)) is a picture; a reel goes on a video. Leave document out to make one.")
        }
        let pinned = editor.agentID ?? document
        var result: Made?
        try await editor.agentStep {
            if editor.document.map({ $0.documentDurationMS < plan.totalMS }) == true {
                editor.perform { $0.durationMS = plan.totalMS }
            }
            // Music first, so the cuts land on its beats.
            var music: String?
            var musicNote: String?
            if let preset = call.music {
                var args: [String: AgentJSON] = ["document": .string(pinned), "preset": .string(preset),
                                                 "seconds": .number(Double(plan.totalMS) / 1000)]
                if call.end != nil { args["peakSeconds"] = .number(Double(plan.endAtMS) / 1000) }
                let placed = try await run("place_music_preset", args)
                music = placed?["clip"]?.stringValue
                musicNote = placed?["note"]?.stringValue
                let offset = placed?["startSeconds"]?.doubleValue ?? 0
                let beats = (placed?["beats"]?.arrayValue ?? []).compactMap(\.doubleValue).map { $0 + offset }
                plan = plan.snapped(toBeats: beats)
                if call.end != nil, plan.endAtMS < plan.totalMS {
                    // The card lands on the hit as it is HEARD near where it
                    // was planned: the preset's answered peak is rounded to a
                    // bar, and its audible hit sat 120 ms before the card in
                    // every watch (2026-12-08). Up to a beat away: on the
                    // electronic preset the hit is heard 0.5 s after its
                    // answered peak, and every agent then laid a hit of its
                    // own on the card and spent calls making it lift.
                    var peakMS = plan.endAtMS
                    let at = Double(peakMS) / 1000
                    if let heard = try? await run("watch_video", [
                        "document": .string(pinned), "pictures": .bool(false), "revealSeconds": .number(at),
                        "fromSeconds": .number(max(0, at - 2)),
                        "toSeconds": .number(min(Double(plan.totalMS) / 1000, at + 2)),
                    ]), let hit = heard["sound"]?["reveal"]?["nearestHitSeconds"]?.doubleValue, abs(hit - at) <= 0.6 {
                        peakMS = Int((hit * 1000).rounded())
                    }
                    plan = plan.endingOn(peakMS: peakMS)
                }
            }
            var backdrop: String?
            if let look = call.backdrop {
                let laid = try await run("add_clip", [
                    "document": .string(pinned), "background": .string(look.title), "behind": .bool(true),
                    "seconds": .number(0), "lengthSeconds": .number(Double(plan.totalMS) / 1000),
                ])
                backdrop = laid?["clip"]?.stringValue ?? laid?["layer"]?.stringValue
            }
            var beats: [Beat] = []
            var dives = 0
            for index in call.shots.indices {
                let shot = try await run("add_shot", call.shotArguments(index, plan: plan, document: pinned).objectValue ?? [:])
                let beat = plan.beats[index]
                var made: [String: String] = [:]
                for (key, value) in shot?["made"]?.objectValue ?? [:] { made[key] = value.stringValue }
                beats.append(Beat(beat: index + 1, fromSeconds: Double(beat.atMS) / 1000,
                                  toSeconds: Double(beat.atMS + beat.lengthMS) / 1000,
                                  headline: call.shots[index].headline,
                                  picture: shot?["shot"]?["picture"]?.stringValue, made: made))
                // Its second moment: the words fade once read and the camera
                // dives in on its first click, or its screen's upper middle.
                if call.divesInto(index), let framed = shot?["shot"], let canvas = editor.document?.canvasSize,
                   let target = Self.diveTarget(framed),
                   let dive = AgentMakeReel.dive(beat: beat, target: target,
                                                 side: framed["side"]?.stringValue.flatMap(ShotSide.init(rawValue:)) ?? .right,
                                                 canvas: canvas, sharpZoom: framed["sharpZoom"]?.doubleValue,
                                                 readMS: AgentMakeReel.readMS(headline: call.shots[index].headline,
                                                                              line: call.shots[index].line)) {
                    for keys in AgentMakeReel.cameraCalls(for: dive, document: pinned) {
                        _ = try await run("set_camera", keys.objectValue ?? [:])
                    }
                    for words in [made["headline"], made["line"]].compactMap({ $0 }) {
                        _ = try? await run("set_keys", AgentMakeReel.wordsFade(for: dive, layer: words, document: pinned).objectValue ?? [:])
                    }
                    dives += 1
                }
            }
            var handovers: [String] = []
            for (atMS, kind) in call.handovers(plan: plan) {
                let at = Double(atMS) / 1000
                do {
                    _ = try await run("set_transition", ["document": .string(pinned), "seconds": .number(at),
                                                         "kind": .string(kind.rawValue)])
                    handovers.append("\(kind.rawValue) at \(at) s")
                } catch {
                    handovers.append("\(kind.rawValue) at \(at) s refused: \(error.localizedDescription)")
                }
            }
            var endCard: String?
            if let end = call.end {
                var args: [String: AgentJSON] = ["document": .string(pinned), "kind": .string("titlePage"),
                                                 "text": .string(end.text), "seconds": .number(Double(plan.endAtMS) / 1000)]
                if let subtitle = end.subtitle { args["subtitle"] = .string(subtitle) }
                if let style = end.style { args["style"] = .string(style) }
                let titled = try await run("add_title", args)
                endCard = titled?["title"]?.stringValue
                if let endCard {
                    // It holds to the end, over the backdrop when there is one.
                    _ = try? await run("trim", ["document": .string(pinned), "clip": .string(endCard),
                                                "fromSeconds": .number(0),
                                                "toSeconds": .number(Double(plan.totalMS - plan.endAtMS) / 1000)])
                    // The card's own look, when the agent chose one: what
                    // it restyled by hand afterwards, in one to four calls.
                    if let end = call.end, end.theme != nil || end.background != nil {
                        var restyle: [String: AgentJSON] = ["document": .string(pinned), "layer": .string(endCard)]
                        if let theme = end.theme { restyle["theme"] = .string(theme) }
                        if let background = end.background {
                            restyle["background"] = .string(background)
                            restyle["showBackground"] = .bool(true)
                        } else if call.backdrop != nil {
                            restyle["showBackground"] = .bool(false)
                        }
                        _ = try? await run("restyle_title", restyle)
                    } else if call.backdrop != nil {
                        // Its words in the beats' ink: a style's own theme
                        // can set a grey subtitle that reads 4.2:1 over a
                        // bright backdrop, and a part's fill does not
                        // override a theme (the reel-cost eval, 2026-12-07).
                        _ = try? await run("restyle_title", ["document": .string(pinned), "layer": .string(endCard),
                                                             "showBackground": .bool(false),
                                                             "theme": .string(AgentShot.lightInk(call.textColorHex) ? "Aurora" : "Daylight")])
                    }
                    if call.backdrop != nil, call.end?.background == nil {
                        // Its words over a moving backdrop with no card of
                        // their own: a firm shadow keeps them legible where
                        // the backdrop runs bright (a small subtitle read
                        // 4.2:1 over Aurora without one, and 3.2:1 under a
                        // softer one over Light Rays, 2026-12-08).
                        for part in titled?["parts"]?.arrayValue ?? [] {
                            guard let layer = part["layer"]?.stringValue else { continue }
                            _ = try? await run("set_layer", [
                                "document": .string(pinned), "layer": .string(layer),
                                "shadow": .object(["color": .string("#000000"), "opacity": .number(0.8),
                                                   "radius": .number(20), "y": .number(2)]),
                            ])
                        }
                    }
                }
            }
            // The moment the music builds to is the reveal watch_video
            // judges the sound by; left unmarked, it judged the preset's own
            // drop, seconds from where this reel lands (2026-12-08).
            if music != nil, call.end != nil {
                editor.perform { document in
                    if let marker = document.addMarker(atMS: plan.endAtMS) { document.nameMarker(marker, "Reveal") }
                }
            }
            if let length = editor.document?.documentDurationMS, length > plan.totalMS {
                editor.perform { $0.durationMS = plan.totalMS }
            }
            editor.moveDocumentPlayhead(toMS: 0)
            result = Made(document: pinned, seconds: Double(plan.totalMS) / 1000, beats: beats, handovers: handovers,
                          music: music, musicNote: musicNote, backdrop: backdrop, endCard: endCard,
                          endCardFromSeconds: call.end == nil ? nil : Double(plan.endAtMS) / 1000,
                          dives: dives, next: "watch_video, fix what it names, then export.")
            // It watches what it made, as the agent's next call would have, and its
            // fixes go in the same undo step: an agent's one undo once took off
            // only the last fix and left the whole reel (round 19, 2026-12-08).
            if result != nil {
                var watched = try? await run("watch_video", ["document": .string(pinned), "pictures": .bool(false)])
                // A preset fitted to the reel's length is no longer at the
                // loudness it was made at (tense-epic cut to 30 s measured -16.6
                // LUFS): set the music's fader to land the mix on the target.
                if let clip = result?.music, let sound = watched?["sound"],
                   let loudness = sound["loudnessLUFS"]?.doubleValue, let target = sound["targetLUFS"]?.doubleValue,
                   abs(loudness - target) > 0.75 {
                    let fader = min(6, max(-20, ((target - loudness) * 10).rounded() / 10))
                    if (try? await run("set_sound", ["document": .string(pinned), "layer": .string(clip),
                                                     "volumeDB": .number(fader)])) != nil {
                        watched = try? await run("watch_video", ["document": .string(pinned), "pictures": .bool(false)]) ?? watched
                    }
                }
                // A card the sound does not lift: the music sinks before it and
                // comes back on it, the fix an agent reached by hand.
                if let clip = result?.music, let card = result?.endCardFromSeconds,
                   AgentMakeReel.saysNoLift((watched?["problems"]?.arrayValue ?? []).compactMap(\.stringValue)),
                   let dip = AgentMakeReel.liftDip(cardMS: Int((card * 1000).rounded()), document: pinned, clip: clip),
                   (try? await run("set_sound", dip.objectValue ?? [:])) != nil {
                    watched = try? await run("watch_video", ["document": .string(pinned), "pictures": .bool(false)]) ?? watched
                }
                // An end card whose words its watch finds hard to read over the
                // backdrop gets its own background, the fix agents reached for
                // by hand (a subtitle at 3.2 to 3.7:1 over Light Rays and Liquid
                // Gradient, 2026-12-08), and is watched again.
                if let card = result?.endCard, let end = call.end {
                    let words = [end.text, end.subtitle].compactMap { $0 }.map { String($0.prefix(20)) }
                    let unread = (watched?["problems"]?.arrayValue ?? []).compactMap(\.stringValue).contains { said in
                        said.contains("hard to read") && words.contains { said.contains($0) }
                    }
                    // A dark gradient of its own (light ink) or a pale one: the
                    // style's own background clashed with the set (a pink card
                    // over a blue one, round 18), and the agent then spent eight
                    // calls landing on exactly this.
                    if unread, (try? await run("restyle_title", ["document": .string(pinned), "layer": .string(card),
                                                                 "showBackground": .bool(true), "background": .string("gradient"),
                                                                 "theme": .string(AgentShot.lightInk(call.textColorHex) ? "Night" : "Daylight")])) != nil {
                        watched = try? await run("watch_video", ["document": .string(pinned), "pictures": .bool(false)]) ?? watched
                    }
                }
                if let watched {
                    let problems = (watched["problems"]?.arrayValue ?? []).compactMap(\.stringValue)
                    result?.problems = problems
                    result?.next = problems.isEmpty
                        ? "watch_video found nothing to fix. contact_sheet to see it as the viewer, then export."
                        : "Fix each of problems with the tool that changes that part, then export."
                }
            }
        }
        return .json(result)
    }

    /// Where a beat dives: its first press as add_shot landed it, else the
    /// upper middle of the box its screen settles in.
    static func diveTarget(_ framed: AgentJSON) -> CGPoint? {
        if let click = framed["clicks"]?.arrayValue?.first, let x = click["x"]?.doubleValue, let y = click["y"]?.doubleValue {
            return CGPoint(x: x, y: y)
        }
        // A CGRect is written as [[x, y], [width, height]].
        guard let parts = framed["box"]?.arrayValue, parts.count == 2,
              let origin = parts[0].arrayValue, let size = parts[1].arrayValue, origin.count == 2, size.count == 2,
              let x = origin[0].doubleValue, let y = origin[1].doubleValue,
              let w = size[0].doubleValue, let h = size[1].doubleValue else { return nil }
        return CGPoint(x: x + w / 2, y: y + h * 0.4)
    }

    /// One tool call through the tools' own door, its answer read as JSON or
    /// its refusal thrown under make_reel's name.
    private static func run(_ tool: String, _ arguments: [String: AgentJSON]) async throws -> AgentJSON? {
        let request: AgentRequest
        switch AgentTools.request(tool: tool, arguments: .object(arguments)) {
        case .failure(let refused): throw AgentWork.Failure("make_reel: " + refused.message)
        case .success(let read): request = read
        }
        let answer = await AgentWork.run(request)
        let text = answer.content.compactMap { if case .text(let words) = $0 { words } else { nil } }.joined()
        if answer.isError { throw AgentWork.Failure("make_reel: " + text) }
        return try? AgentJSON.parse(Data(text.utf8))
    }
}
