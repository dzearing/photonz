import CoreGraphics
import Foundation
import PhotonzCore
import Testing

/// The video tools of the agent channel (`docs/design/agent-mcp.md`, slice
/// 4): their calls checked before the app sees them, and the timeline
/// arithmetic they stand on (`AgentVideo.swift`).
@Suite("Agent tools: cutting a video")
struct AgentVideoTests {

    static func args(_ json: String) throws -> AgentJSON {
        try AgentJSON.parse(Data(json.utf8))
    }

    static func request(_ tool: String, _ json: String?) throws -> Result<AgentRequest, AgentToolError> {
        AgentTools.request(tool: tool, arguments: try json.map(args))
    }

    static func refusal(_ tool: String, _ json: String?) throws -> String? {
        guard case .failure(let error) = try request(tool, json) else { return nil }
        return error.message
    }

    // MARK: Checking calls

    @Test("new_video takes clips from History and from files, in order, and sizes itself unless told")
    func newVideo() throws {
        let made = try Self.request("new_video", #"{"clips": [{"historyIndex": 4}, {"path": "/tmp/a.mp4"}, {"historyIndex": 0}]}"#).get()
        #expect(made == .newVideo(AgentNewVideo(clips: [.history(index: 4), .path("/tmp/a.mp4"), .history(index: 0)])))
        let sized = try Self.request("new_video", #"{"width": 1280, "height": 720, "seconds": 5}"#).get()
        #expect(sized == .newVideo(AgentNewVideo(size: CGSize(width: 1280, height: 720), lengthMS: 5000)))
        #expect(try Self.refusal("new_video", #"{"width": 1280}"#)?.contains("together") == true)
        #expect(try Self.refusal("new_video", #"{"clips": [{}]}"#)?.contains("clips[0]") == true)
        #expect(try Self.refusal("new_video", #"{"clips": [{"path": "a.mp4"}]}"#)?.contains("absolute") == true)
        #expect(try Self.refusal("new_video", #"{"clips": [{"path": "/a.mp4", "historyIndex": 1}]}"#)?.contains("not both") == true)
    }

    @Test("add_clip needs exactly one recording, and takes a time and a track")
    func addClip() throws {
        let call = try Self.request("add_clip", #"{"document": "d2", "historyIndex": 1, "seconds": 2.5, "track": "T"}"#).get()
        #expect(call == .addClip(document: "d2", clip: .history(index: 1), atMS: 2500, track: "T"))
        #expect(try Self.refusal("add_clip", #"{"seconds": 1}"#) != nil)
        #expect(try Self.refusal("add_clip", #"{"historyIndex": -1}"#) != nil, "a negative index passed the schema")
    }

    @Test("cut, trim, move_clip and set_playhead read seconds as milliseconds and refuse a call that says nothing")
    func editing() throws {
        #expect(try Self.request("cut", #"{"seconds": 3.25}"#).get() == .cut(document: nil, atMS: 3250, clip: nil))
        #expect(try Self.refusal("cut", "{}") != nil, "a cut with no time")
        #expect(try Self.request("trim", #"{"clip": "C", "fromSeconds": 1, "ripple": true}"#).get()
                == .trim(document: nil, clip: "C", keepFromMS: 1000, keepToMS: nil, ripple: true))
        #expect(try Self.refusal("trim", #"{"clip": "C"}"#)?.contains("fromSeconds") == true)
        #expect(try Self.refusal("trim", #"{"clip": "C", "fromSeconds": 4, "toSeconds": 2}"#)?.contains("after") == true)
        #expect(try Self.request("move_clip", #"{"clip": "C", "seconds": 0}"#).get()
                == .moveClip(document: nil, clip: "C", toMS: 0, track: nil))
        #expect(try Self.refusal("move_clip", #"{"clip": "C"}"#) != nil)
        #expect(try Self.request("set_playhead", #"{"seconds": 12}"#).get() == .setPlayhead(document: nil, atMS: 12_000))
    }

    @Test("set_transition offers the picker's kinds and none, with an optional length")
    func setTransition() throws {
        #expect(try Self.request("set_transition", #"{"seconds": 4, "kind": "dipToBlack", "lengthSeconds": 0.6}"#).get()
                == .setTransition(document: nil, atMS: 4000, kind: .dipToBlack, lengthMS: 600))
        #expect(try Self.request("set_transition", #"{"seconds": 4, "kind": "none"}"#).get()
                == .setTransition(document: nil, atMS: 4000, kind: nil, lengthMS: nil))
        #expect(try Self.refusal("set_transition", #"{"seconds": 4, "kind": "none", "lengthSeconds": 1}"#) != nil)
        #expect(try Self.refusal("set_transition", #"{"seconds": 4, "kind": "swirl"}"#)?.contains("one of") == true)
        // The modern set, which way it goes and whether it smears.
        #expect(try Self.request("set_transition",
                                 #"{"seconds": 4, "kind": "whipPan", "direction": "up", "motionBlur": false}"#).get()
                == .setTransition(document: nil, atMS: 4000, kind: .whipPan, lengthMS: nil,
                                  direction: .up, motionBlur: false))
        #expect(try Self.refusal("set_transition", #"{"seconds": 4, "kind": "whipPan", "direction": "sideways"}"#) != nil)
        #expect(try Self.refusal("set_transition", #"{"seconds": 4, "kind": "none", "motionBlur": true}"#) != nil)
        // ...and the sound that lands with it, or none.
        #expect(try Self.request("set_transition", #"{"seconds": 4, "kind": "flash", "sound": "riser"}"#).get()
                == .setTransition(document: nil, atMS: 4000, kind: .flash, lengthMS: nil, sound: .effect(.riser)))
        #expect(try Self.request("set_transition", #"{"seconds": 4, "kind": "whipPan", "sound": "none"}"#).get()
                == .setTransition(document: nil, atMS: 4000, kind: .whipPan, lengthMS: nil, sound: .off))
        #expect(try Self.refusal("set_transition", #"{"seconds": 4, "kind": "whipPan", "sound": "kazoo"}"#) != nil)
        #expect(try Self.refusal("set_transition", #"{"seconds": 4, "kind": "none", "sound": "hit"}"#) != nil)
        // A match cut: two regions, a layer by name, or nothing for Magic Move.
        #expect(try Self.request("set_transition", #"{"seconds": 4, "kind": "matchCut", "from": {"x": 0.1, "y": 0.6, "width": 0.2, "height": 0.2}, "to": {"x": 0.4, "y": 0.1, "width": 0.5, "height": 0.6}}"#).get()
                == .setTransition(document: nil, atMS: 4000, kind: .matchCut, lengthMS: nil,
                                  match: TransitionMatch(from: CGRect(x: 0.1, y: 0.6, width: 0.2, height: 0.2),
                                                         to: CGRect(x: 0.4, y: 0.1, width: 0.5, height: 0.6))))
        #expect(try Self.request("set_transition", #"{"seconds": 4, "kind": "matchCut", "fromLayer": "Logo"}"#).get()
                == .setTransition(document: nil, atMS: 4000, kind: .matchCut, lengthMS: nil,
                                  match: TransitionMatch(fromLayer: "Logo")))
        #expect(try Self.request("set_transition", #"{"seconds": 4, "kind": "matchCut"}"#).get()
                == .setTransition(document: nil, atMS: 4000, kind: .matchCut, lengthMS: nil))
        #expect(try Self.refusal("set_transition", #"{"seconds": 4, "kind": "dissolve", "fromLayer": "Logo"}"#) != nil)
        #expect(try Self.refusal("set_transition", #"{"seconds": 4, "kind": "matchCut", "fromLayer": "Logo", "to": {"x": 0, "y": 0, "width": 1, "height": 1}}"#) != nil)
        let schema = try #require(AgentTools.tool(named: "set_transition")?.inputSchema)
        let kinds = schema["properties"]?["kind"]?["enum"]?.arrayValue?.compactMap(\.stringValue) ?? []
        #expect(Set(kinds) == Set(ClipTransitionKind.allCases.map(\.rawValue) + ["none"]))
    }

    @Test("add_title is a title page unless it says, and goes in front of a clip or at a time, not both")
    func addTitle() throws {
        let page = try Self.request("add_title", #"{"text": "Case 1", "subtitle": "Signing in", "clip": "C", "style": "Clean"}"#).get()
        #expect(page == .addTitle(document: nil, title: AgentTitle(kind: .titlePage, style: "Clean", text: "Case 1",
                                                                    subtitle: "Signing in", beforeClip: "C")))
        let card = try Self.request("add_title", #"{"kind": "nameCard", "text": "Ada", "seconds": 2}"#).get()
        #expect(card == .addTitle(document: nil, title: AgentTitle(kind: .nameCard, text: "Ada", atMS: 2000)))
        #expect(try Self.refusal("add_title", #"{"text": "  "}"#)?.contains("empty") == true)
        #expect(try Self.refusal("add_title", #"{"text": "A", "clip": "C", "seconds": 1}"#) != nil)
        #expect(try Self.refusal("add_title", #"{"text": "A", "kind": "nameCard", "clip": "C"}"#) != nil)
        #expect(try Self.refusal("add_title", #"{"text": "A", "kind": "chart"}"#) != nil, "a chart is not a title an agent words")
    }

    @Test("export writes an MP4 at the Export sheet's sizes, and keeps picture arguments for pictures")
    func exportMP4() throws {
        let call = try Self.request("export", #"{"format": "mp4", "path": "/tmp/montage.mp4", "size": "1080p", "quality": "standard"}"#).get()
        #expect(call == .exportVideo(document: nil, path: "/tmp/montage.mp4", size: .p1080, quality: .standard))
        #expect(try Self.request("export", #"{"format": "mp4", "path": "/tmp/m.mp4"}"#).get()
                == .exportVideo(document: nil, path: "/tmp/m.mp4", size: .full, quality: .high))
        #expect(try Self.refusal("export", #"{"format": "mp4", "path": "/tmp/m.mov"}"#)?.contains(".mp4") == true)
        #expect(try Self.refusal("export", #"{"format": "mp4", "path": "/tmp/m.mp4", "scale": 2}"#) != nil)
        #expect(try Self.refusal("export", #"{"format": "png", "path": "/tmp/m.png", "size": "720p"}"#) != nil)
        #expect(try Self.request("export", #"{"format": "mp4", "path": "/tmp/m.mp4", "size": "4K"}"#).get()
                == .exportVideo(document: nil, path: "/tmp/m.mp4", size: .p2160, quality: .high))
        // 10-bit HEVC on asking, H.264 otherwise; a picture has no codec.
        #expect(try Self.request("export", #"{"format": "mp4", "path": "/tmp/m.mp4", "codec": "hevc"}"#).get()
                == .exportVideo(document: nil, path: "/tmp/m.mp4", size: .full, quality: .high, codec: .hevc10))
        #expect(try Self.request("export", #"{"format": "mp4", "path": "/tmp/m.mp4", "codec": "h264"}"#).get()
                == .exportVideo(document: nil, path: "/tmp/m.mp4", size: .full, quality: .high, codec: .h264))
        #expect(try Self.refusal("export", #"{"format": "mp4", "path": "/tmp/m.mp4", "codec": "prores"}"#) != nil)
        #expect(try Self.refusal("export", #"{"format": "png", "path": "/tmp/m.png", "codec": "hevc"}"#) != nil)
        // A draft: the canvas's look of a real light, at 480p unless a size is given.
        #expect(try Self.request("export", #"{"format": "mp4", "path": "/tmp/m.mp4", "draft": true}"#).get()
                == .exportVideo(document: nil, path: "/tmp/m.mp4", size: .p480, quality: .high, draft: true))
        #expect(try Self.request("export", #"{"format": "mp4", "path": "/tmp/m.mp4", "draft": true, "size": "720p"}"#).get()
                == .exportVideo(document: nil, path: "/tmp/m.mp4", size: .p720, quality: .high, draft: true))
        #expect(try Self.refusal("export", #"{"format": "png", "path": "/tmp/m.png", "draft": true}"#) != nil)
    }

    // MARK: The timeline arithmetic

    static func movie(durationMS: Int) -> MovieRef {
        MovieRef(id: UUID(), pixelSize: CGSize(width: 1920, height: 1080), durationMS: durationMS)
    }

    /// What new_video with two clips makes: a twelve second take and a five
    /// second one straight after it, on V1 of an empty video.
    static func edit() -> (doc: PhotonzDocument, take: UUID, next: UUID) {
        var doc = PhotonzDocument.emptyVideo(size: CGSize(width: 1920, height: 1080), lengthMS: BlankVideo.shortestLengthMS)
        func land(_ name: String, _ length: Int) -> UUID {
            let movie = movie(durationMS: length)
            var layer = Layer(name: name, content: .image(movie.frameRef(atSourceMS: 0)),
                              frame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
            layer.movie = movie
            layer.time = LayerTime(inMS: 0, outMS: length, sourceInMS: 0, sourceLengthMS: length)
            let track = doc.agentDefaultPictureTrack
            let landing = doc.clipLanding(kind: .video, lengthMS: length, atMS: track.map(doc.endOfTrackMS) ?? 0,
                                          over: track.map { .onto($0) }, edit: .overwrite)
            return doc.land(layer, at: landing) ?? UUID()
        }
        let take = land("Take", 12_000)
        let next = land("Next", 5000)
        return (doc, take, next)
    }

    @Test("Where a line of words ends on the same frame as two pictures meet, the transition goes between the pictures")
    func cutBetweenPicturesWins() throws {
        // make_reel, 2026-12-08: the next beat's screenshot landed on the
        // track where the last beat's line ended, so a dissolve asked for at
        // that moment went between the line and the screenshot, and the line
        // came back for two frames as a copy over the cut.
        var (doc, take, next) = Self.edit()
        for index in [0, nil] as [Int?] {
            var edit = doc
            let above = edit.addTrack(.video, at: index)
            var words = Layer(name: "Line", content: .text(TextContent(string: "Every pane")),
                              frame: CGRect(x: 100, y: 100, width: 800, height: 60))
            words.time = LayerTime(inMS: 8000, outMS: 12_000)
            let wordsLanding = edit.clipLanding(kind: .video, lengthMS: 4000, atMS: 8000, over: .onto(above), edit: .overwrite)
            let landedLine = edit.land(words, at: wordsLanding)
            let line = try #require(landedLine)
            let still = Self.movie(durationMS: 5000)
            var picture = Layer(name: "Shot", content: .image(still.frameRef(atSourceMS: 0)),
                                frame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
            picture.movie = still
            picture.time = LayerTime(inMS: 12_000, outMS: 17_000, sourceInMS: 0, sourceLengthMS: 5000)
            let pictureLanding = edit.clipLanding(kind: .video, lengthMS: 5000, atMS: 12_000, over: .onto(above), edit: .overwrite)
            #expect(edit.land(picture, at: pictureLanding) != nil)
            #expect(edit.transitionCuts().filter { $0.atMS == 12_000 }.count == 2, "two cuts at 12 s: \(edit.transitionCuts().map(\.place))")
            let cut = try #require(edit.agentCut(nearMS: 12_000))
            #expect(cut.place == .edit(outgoing: take, incoming: next), "track at \(String(describing: index)): \(cut.place), line \(line)")
        }
        doc.durationMS = 17_000
    }

    @Test("A clip goes after the last one on V1, and the cut between them is found from its rounded time")
    func placesAndCuts() throws {
        let (doc, take, next) = Self.edit()
        let track = try #require(doc.agentDefaultPictureTrack)
        #expect(doc.trackID(ofClip: take) == track)
        #expect(doc.trackID(ofClip: next) == track)
        #expect(doc.layer(id: next)?.time?.inMS == 12_000)
        #expect(doc.endOfTrackMS(track) == 17_000)
        #expect(doc.documentDurationMS == 17_000, "the video grew to hold its clips")
        let cut = try #require(doc.agentCut(nearMS: 12_001))
        #expect(cut.atMS == 12_000)
        #expect(doc.agentCut(nearMS: 6000) == nil)
        #expect(doc.agentClipUnder(ms: 13_000) == next)
        #expect(doc.agentClipInTheWay(of: next, span: 10_000..<15_000, onTrack: track) == take)
        #expect(doc.agentClipInTheWay(of: next, span: 12_000..<17_000, onTrack: track) == nil)
    }

    @Test("A plain trim keeps the clip's start and leaves the gap; a ripple trim closes it")
    func trims() throws {
        var plain = Self.edit()
        #expect(plain.doc.agentTrim(plain.take, keepFromMS: 2000, keepToMS: 7000, ripple: false) == nil)
        #expect(plain.doc.layer(id: plain.take)?.time?.inMS == 0)
        #expect(plain.doc.layer(id: plain.take)?.time?.lengthMS == 5000)
        #expect(plain.doc.layer(id: plain.take)?.clipPieces?.sourceMS(atMS: 0) == 2000)
        #expect(plain.doc.layer(id: plain.next)?.time?.inMS == 12_000, "a plain trim moved the next clip")

        var ripple = Self.edit()
        #expect(ripple.doc.agentTrim(ripple.take, keepFromMS: 2000, keepToMS: 7000, ripple: true) == nil)
        #expect(ripple.doc.layer(id: ripple.take)?.time?.lengthMS == 5000)
        #expect(ripple.doc.layer(id: ripple.take)?.clipPieces?.sourceMS(atMS: 0) == 2000)
        #expect(ripple.doc.layer(id: ripple.next)?.time?.inMS == 5000)
        #expect(ripple.doc.documentDurationMS == 10_000)
    }

    /// The take at `percent`, its next clip carried along.
    static func sped(_ percent: Int) throws -> (doc: PhotonzDocument, take: UUID, next: UUID) {
        var edit = Self.edit()
        let sped = edit.doc.setClipSpeed(edit.take, ofPiece: 0, percent: percent)
        #expect(sped)
        let piece = try #require(edit.doc.layer(id: edit.take)?.clipPieces?.piece(at: 0))
        #expect(piece.speedPercent == percent)
        return edit
    }

    /// What the take reads from its recording, first frame to last, and how
    /// long it is on the timeline.
    static func reads(_ doc: PhotonzDocument, _ id: UUID) -> (from: Int?, to: Int?, length: Int?, speed: Int?) {
        let pieces = doc.layer(id: id)?.clipPieces
        let last = pieces.flatMap { $0.piece(at: $0.count - 1) }
        return (pieces?.piece(at: 0)?.sourceInMS, last?.sourceOutMS,
                doc.layer(id: id)?.time?.lengthMS, pieces?.piece(at: 0)?.speedPercent)
    }

    @Test("A trim on a slowed clip keeps its speed, reads the recording's own times and runs as long as they take at that speed")
    func trimsASlowedClip() throws {
        for ripple in [false, true] {
            var edit = try Self.sped(50)
            #expect(edit.doc.agentTrim(edit.take, keepFromMS: 500, keepToMS: 2500, ripple: ripple) == nil)
            let read = Self.reads(edit.doc, edit.take)
            #expect(read.from == 500, "ripple \(ripple)")
            #expect(read.to == 2500, "ripple \(ripple)")
            #expect(read.length == 4000, "two seconds of recording at half speed, ripple \(ripple)")
            #expect(read.speed == 50, "ripple \(ripple)")
            #expect(edit.doc.layer(id: edit.take)?.time?.sourceInMS == 500, "read_document's sourceInSeconds")
        }
    }

    @Test("A trim on a sped-up clip from each end on its own moves only that end, on the recording's clock")
    func trimsASpedClipFromEachEnd() throws {
        var edit = try Self.sped(200)
        #expect(edit.doc.agentTrim(edit.take, keepFromMS: 1000, keepToMS: nil, ripple: false) == nil)
        var read = Self.reads(edit.doc, edit.take)
        #expect(read.from == 1000)
        #expect(read.to == 12_000)
        #expect(read.length == 5500)
        #expect(edit.doc.agentTrim(edit.take, keepFromMS: nil, keepToMS: 9000, ripple: false) == nil)
        read = Self.reads(edit.doc, edit.take)
        #expect(read.from == 1000)
        #expect(read.to == 9000)
        #expect(read.length == 4000)
        #expect(read.speed == 200)
        // And back out again, past where it was, at the far end of the speed range.
        var fast = try Self.sped(1000)
        #expect(fast.doc.agentTrim(fast.take, keepFromMS: 2000, keepToMS: nil, ripple: false) == nil)
        read = Self.reads(fast.doc, fast.take)
        #expect(read.from == 2000)
        #expect(read.to == 12_000)
        #expect(read.length == 1000)
    }

    @Test("A clip placed short and trimmed once to a later stretch keeps exactly that stretch")
    func trimsAShortClipToALaterStretch() throws {
        for ripple in [false, true] {
            var edit = Self.edit()
            // add_clip lengthSeconds 2.5 on the twelve second take.
            #expect(edit.doc.agentTrim(edit.take, keepFromMS: nil, keepToMS: 2500, ripple: true) == nil)
            #expect(Self.reads(edit.doc, edit.take).length == 2500)
            #expect(edit.doc.agentTrim(edit.take, keepFromMS: 4900, keepToMS: 7400, ripple: ripple) == nil)
            let read = Self.reads(edit.doc, edit.take)
            #expect(read.from == 4900, "ripple \(ripple)")
            #expect(read.to == 7400, "ripple \(ripple)")
            #expect(read.length == 2500, "ripple \(ripple)")
        }
    }

    @Test("A trim session on a slowed clip measures its spare on the timeline, as its handles are drawn")
    func trimSessionOnASlowedClip() throws {
        var edit = try Self.sped(50)
        #expect(edit.doc.agentTrim(edit.take, keepFromMS: 500, keepToMS: 2500, ripple: false) == nil)
        let layer = try #require(edit.doc.layer(id: edit.take))
        let session = try #require(ClipTrimSession(layer: layer))
        #expect(session.openedInMS == 1000, "half a second of recording before it is a second at half speed")
        #expect(session.openedOutMS == 5000)
        #expect(session.wholeLengthMS == 24_000, "the whole twelve second recording at half speed")
    }

    @Test("A trim that keeps nothing, or reaches past the recording, says why and changes nothing")
    func trimRefusals() {
        var (doc, take, _) = Self.edit()
        let before = doc
        #expect(doc.agentTrim(take, keepFromMS: 13_000, keepToMS: nil, ripple: false)?.contains("12") == true)
        #expect(doc.agentTrim(take, keepFromMS: 0, keepToMS: 12_000, ripple: false)?.contains("already") == true)
        #expect(doc.agentTrim(UUID(), keepFromMS: 0, keepToMS: 1000, ripple: false) != nil)
        #expect(doc == before)
    }

    @Test("An opening page goes in front of a clip's own page, both moving along with what follows")
    func pageInFrontOfAPage() throws {
        var (doc, take, next) = Self.edit()
        let page = try #require(TitlePreset.builtIn(of: .titlePage, movingBackdrops: false).first)
        let insertedFirst = doc.insertTitle(page, beforeClip: take)
        let caseOne = try #require(insertedFirst)
        #expect(doc.canInsertTitle(beforeClip: caseOne.layerID) == false, "the person's door takes recordings only")
        #expect(doc.canInsertTitle(inFrontOf: caseOne.layerID))
        let insertedOpening = doc.insertTitle(page, inFrontOf: caseOne.layerID)
        let opening = try #require(insertedOpening)
        #expect(doc.layer(id: opening.layerID)?.time?.inMS == 0)
        #expect(doc.layer(id: caseOne.layerID)?.time?.inMS == page.lengthMS)
        #expect(doc.layer(id: take)?.time?.inMS == 2 * page.lengthMS)
        #expect(doc.layer(id: next)?.time?.inMS == 2 * page.lengthMS + 12_000)
        #expect(doc.trackID(ofClip: opening.layerID) == doc.trackID(ofClip: take))
    }

    @Test("A title page or a shape has no recording behind it: trim sets how long it lasts, from its own first frame")
    func trimsAPlacedLayer() throws {
        var (doc, take, _) = Self.edit()
        let page = try #require(TitlePreset.builtIn(of: .titlePage, movingBackdrops: false).first)
        let inserted = doc.insertTitle(page, beforeClip: take)
        let title = try #require(inserted).layerID
        #expect(doc.agentTrim(title, keepFromMS: nil, keepToMS: 6000, ripple: true) == nil)
        #expect(doc.layer(id: title)?.time?.inMS == 0)
        #expect(doc.layer(id: title)?.time?.outMS == 6000)
        #expect(doc.layer(id: take)?.time?.inMS == 6000, "ripple carried the clip after the page along")

        var plain = Self.edit()
        let shape = Layer(name: "Box", content: .annotation(AnnotationContent(shape: .rectangle, colorHex: "#000000")),
                          frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        var timed = shape
        timed.time = LayerTime(inMS: 2000, outMS: 5000)
        plain.doc.addLayer(timed)
        #expect(plain.doc.agentTrim(timed.id, keepFromMS: 0, keepToMS: 10_000, ripple: false) == nil)
        #expect(plain.doc.layer(id: timed.id)?.time?.inMS == 2000)
        #expect(plain.doc.layer(id: timed.id)?.time?.outMS == 12_000)
        #expect(plain.doc.layer(id: plain.next)?.time?.inMS == 12_000, "a plain trim moved nothing else")
    }
}
