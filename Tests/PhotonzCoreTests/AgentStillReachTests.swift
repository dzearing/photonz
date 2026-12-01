import CoreGraphics
import Foundation
import PhotonzCore
import Testing

/// A still picture, a Library background and a clip of a set length, put on a
/// video by an agent the way a person drops them on the timeline
/// (`AgentReelReach.swift`, task `every-reel-feature-photonz-already-has-is-reacha`).
///
/// Reel labs 2 and 3 (2026-11-29, 11-30) held every art card, dialog and end
/// lockup as a silent MP4 made with ffmpeg, eight times across three ads,
/// because add_clip refused a PNG; and a recording landed at its whole length,
/// cutting every later clip it covered before it could be trimmed.
@Suite("Agent still reach: pictures, backgrounds and lengths on a video")
struct AgentStillReachTests {

    static func request(_ json: String) throws -> Result<AgentRequest, AgentToolError> {
        AgentTools.request(tool: "add_clip", arguments: try AgentJSON.parse(Data(json.utf8)))
    }

    static func refusal(_ json: String) throws -> String? {
        guard case .failure(let error) = try request(json) else { return nil }
        return error.message
    }

    // MARK: Asking

    @Test("add_clip takes a length, and a Library background by its name")
    func asked() throws {
        let clip = try Self.request(#"{"path": "/tmp/a.png", "seconds": 2, "lengthSeconds": 3.5}"#).get()
        #expect(clip == .addClip(document: nil, clip: .path("/tmp/a.png"), atMS: 2000, track: nil, lengthMS: 3500))
        let aurora = try Self.request(#"{"background": "Aurora", "seconds": 1, "lengthSeconds": 4, "track": "T"}"#).get()
        #expect(aurora == .addBackground(document: nil, look: .aurora, atMS: 1000, lengthMS: 4000, track: "T"))
        let under = try Self.request(#"{"background": "Aurora", "behind": true}"#).get()
        #expect(under == .addBackground(document: nil, look: .aurora, atMS: nil, lengthMS: nil, track: nil, behind: true))
        let card = try Self.request(#"{"path": "/tmp/a.png", "behind": true}"#).get()
        #expect(card == .addClip(document: nil, clip: .path("/tmp/a.png"), atMS: nil, track: nil, behind: true))
        #expect(try Self.refusal(#"{"background": "Aurora", "behind": true, "track": "T"}"#) != nil,
                "behind says where; a track says where too")
        let spaced = try Self.request(#"{"background": "light leaks"}"#).get()
        #expect(spaced == .addBackground(document: nil, look: .lightLeaks, atMS: nil, lengthMS: nil, track: nil),
                "a background is found by its name however it is cased or spaced")
        #expect(try Self.refusal(#"{"background": "Plasma"}"#)?.contains("Aurora") == true,
                "an unknown background is answered with the ones there are")
        #expect(try Self.refusal(#"{"background": "Aurora", "path": "/tmp/a.png"}"#)?.contains("not both") == true)
        #expect(try Self.refusal(#"{"path": "/tmp/a.m4a", "lengthSeconds": 2, "untilSeconds": 9}"#) != nil,
                "untilSeconds lays a sound end to end; lengthSeconds is one clip's length")
        #expect(try Self.refusal(#"{"background": "Aurora", "untilSeconds": 9}"#) != nil)
    }

    @Test("The tool says it takes pictures and backgrounds, and names them, so an agent finds them from the tool list")
    func described() throws {
        let tool = try #require(AgentTools.all.first { $0.name == "add_clip" })
        #expect(tool.description.contains("picture"))
        let properties = try #require(tool.inputSchema["properties"]?.objectValue)
        #expect(properties["lengthSeconds"] != nil)
        let background = try #require(properties["background"]?["description"]?.stringValue)
        for look in LiveLook.allCases { #expect(background.contains(look.title), "\(look.title) is named") }
    }

    // MARK: Where it lands

    static func video() -> (doc: PhotonzDocument, take: UUID, next: UUID) { AgentVideoTests.edit() }

    @Test("A still with no track goes over the footage on a Gfx track, and the next one after it shares that row")
    func overTheFootage() throws {
        var (doc, take, _) = Self.video()
        let v1 = try #require(doc.trackID(ofClip: take))
        let first = try doc.agentStillLanding(atMS: 1000, lengthMS: 3000, track: nil).get()
        #expect(first.target == .newTrack(at: 0), "never onto the footage")
        #expect(first.trackName == DocumentTrack.graphicsTrackName)
        let ref = ImageRef(pixelSize: CGSize(width: 800, height: 600))
        let landedCard = doc.landPicture(ref, named: "Card", at: first)
        let card = try #require(landedCard)
        let gfx = try #require(doc.trackID(ofClip: card))
        #expect(gfx != v1)
        #expect(doc.layer(id: card)?.time == LayerTime(inMS: 1000, outMS: 4000))
        #expect(doc.layer(id: take)?.time?.outMS == 12_000, "the footage under it is untouched")
        let second = try doc.agentStillLanding(atMS: 4000, lengthMS: 2000, track: nil).get()
        #expect(second.target == .onto(gfx), "cards one after another share one row")
        let overlapping = try doc.agentStillLanding(atMS: 3000, lengthMS: 2000, track: nil).get()
        #expect(overlapping.target == .newTrack(at: 0), "one that would cover a card gets a row of its own")
    }

    @Test("A still on a named picture track goes into the cut there, over what it covers")
    func intoTheCut() throws {
        var (doc, take, next) = Self.video()
        let v1 = try #require(doc.trackID(ofClip: take))
        let landing = try doc.agentStillLanding(atMS: 12_000, lengthMS: 2000, track: v1).get()
        #expect(landing.target == .onto(v1))
        #expect(landing.edit == .overwrite)
        let landedCard = doc.landPicture(ImageRef(pixelSize: CGSize(width: 1920, height: 1080)), named: "Card", at: landing)
        let card = try #require(landedCard)
        #expect(doc.trackID(ofClip: card) == v1)
        #expect(doc.layer(id: next)?.time?.inMS == 14_000, "the clip it covered keeps what it did not")
    }

    @Test("Behind lays a backdrop under every picture track, and the next backdrop after it shares that row")
    func behind() throws {
        var (doc, take, _) = Self.video()
        let v1 = try #require(doc.trackID(ofClip: take))
        let first = try doc.agentStillLanding(atMS: 0, lengthMS: 10_000, track: nil, behind: true).get()
        let lanes = doc.timelineTracks
        let v1Index = try #require(lanes.firstIndex { $0.id == v1 })
        #expect(first.target == .newTrack(at: v1Index + 1), "a new row straight under the footage")
        let landedID = doc.landBackground(.aurora, at: first)
        let backdrop = try #require(landedID)
        let row = try #require(doc.trackID(ofClip: backdrop))
        let rows = doc.timelineTracks.filter { $0.kind == .video }.map(\.id)
        #expect(rows.last == row, "under every picture track")
        #expect(rows.firstIndex(of: v1)! < rows.firstIndex(of: row)!)
        let next = try doc.agentStillLanding(atMS: 10_000, lengthMS: 2000, track: nil, behind: true).get()
        #expect(next.target == .onto(row), "a backdrop after it shares the row")
        guard case .failure = doc.agentStillLanding(atMS: 0, lengthMS: 2000, track: v1, behind: true)
        else { Issue.record("behind and a named track were both taken"); return }
    }

    @Test("A recording with no track named goes on V1, never onto a backdrop row under it")
    func recordingsStayOnV1() throws {
        // A fresh video: an empty V1, and a backdrop laid behind it.
        var fresh = PhotonzDocument.emptyVideo(size: CGSize(width: 1920, height: 1080), lengthMS: 20_000)
        let v1 = try #require(fresh.agentDefaultPictureTrack)
        let landing = try fresh.agentStillLanding(atMS: 0, lengthMS: 20_000, track: nil, behind: true).get()
        let landedID = fresh.landBackground(.aurora, at: landing)
        let backdrop = try #require(landedID)
        #expect(fresh.trackID(ofClip: backdrop) != v1)
        #expect(fresh.agentDefaultPictureTrack == v1, "the empty V1, not the backdrop's row under it")

        // Recordings on V1, a backdrop moved onto a track added below it.
        var (doc, take, _) = Self.video()
        let footage = try #require(doc.trackID(ofClip: take))
        let under = try doc.agentStillLanding(atMS: 0, lengthMS: 17_000, track: nil, behind: true).get()
        let underID = doc.landBackground(.lightLeaks, at: under)
        _ = try #require(underID)
        #expect(doc.agentDefaultPictureTrack == footage, "the row holding the recordings")
    }

    @Test("A still is refused on a sound track, past the end, and too short to see")
    func refused() throws {
        let doc = PhotonzDocument.emptyVideo(size: CGSize(width: 1920, height: 1080), lengthMS: 10_000)
        let audio = try #require(doc.timelineLanes.first { $0.kind == .audio }?.id)
        guard case .failure(let sound) = doc.agentStillLanding(atMS: 0, lengthMS: 2000, track: audio)
        else { Issue.record("a picture landed on a sound track"); return }
        #expect(sound.message.contains("sound track"))
        guard case .failure(let past) = doc.agentStillLanding(atMS: 12_000, lengthMS: 2000, track: nil)
        else { Issue.record("a still past the end was accepted"); return }
        #expect(past.message.contains("10"))
        guard case .failure = doc.agentStillLanding(atMS: 0, lengthMS: 1, track: nil)
        else { Issue.record("a still too short to see was accepted"); return }
    }

    @Test("A background lands as the whole frame wearing its look, for as long as asked")
    func background() throws {
        var (doc, _, _) = Self.video()
        let landing = try doc.agentStillLanding(atMS: 0, lengthMS: 6000, track: nil).get()
        let landedID = doc.landBackground(.aurora, at: landing)
        let id = try #require(landedID)
        let layer = try #require(doc.layer(id: id))
        #expect(layer.name == "Aurora")
        #expect(layer.time == LayerTime(inMS: 0, outMS: 6000))
        #expect(layer.frame.size == doc.canvasSize)
    }

    // MARK: A clip's length

    @Test("A recording asked for a length keeps that much of its start and covers nothing after it")
    func recordingLength() throws {
        #expect(AgentClipLength.keep(askedMS: 4000, recordingMS: 9000) == .success(4000))
        #expect(AgentClipLength.keep(askedMS: nil, recordingMS: 9000) == .success(9000))
        guard case .failure(let longer) = AgentClipLength.keep(askedMS: 12_000, recordingMS: 9000)
        else { Issue.record("a length past the recording was accepted"); return }
        #expect(longer.message.contains("9"))
    }

    // MARK: Reading a clip's time back

    @Test("read_document says each retimed piece's speed and a held frame's length, and nothing for a clip as recorded")
    func speedsAreRead() throws {
        var (doc, take, next) = Self.video()
        let context = AgentDocumentRead.Context(id: "d1", title: "T", file: nil, playheadMS: 0, canUndo: false, canRedo: false)
        func clip(_ id: UUID, in doc: PhotonzDocument) -> AgentDocumentRead.Clip? {
            AgentDocumentRead.make(doc, context: context).tracks?.flatMap(\.clips).first { $0.layer == id.uuidString }
        }
        #expect(clip(next, in: doc)?.pieces == nil)
        #expect(clip(next, in: doc)?.speeds == nil, "a clip as recorded says nothing")
        let slowed = doc.setClipSpeed(next, ofPiece: 0, percent: 50)
        #expect(slowed)
        let read = try #require(clip(next, in: doc)?.speeds)
        #expect(read.count == 1)
        #expect(read.first?.speedPercent == 50)
        #expect(read.first?.inSeconds == 12 && read.first?.outSeconds == 22, "five seconds at half speed run ten")
        let held = doc.holdFrame(take, atMS: 3000, forMS: 2000)
        #expect(held)
        let pieces = try #require(clip(take, in: doc)?.speeds)
        let hold = try #require(pieces.first { $0.holdsFrame == true })
        #expect(hold.inSeconds == 3 && hold.outSeconds == 5)
        #expect(hold.speedPercent == nil)
    }

    // MARK: Save As

    @Test("Save As is a command that takes the path a person would pick in the save box")
    func saveAs() throws {
        let command = try #require(AppCommandTable.command(.saveAs))
        #expect(command.menu == "File")
        let required = command.inputSchema["required"]?.arrayValue?.compactMap(\.stringValue) ?? []
        #expect(required.contains("path"))
        guard case .failure = AppCommandTable.call("save_as", arguments: nil)
        else { Issue.record("Save As ran with no path"); return }
        let call = try AppCommandTable.call("save_as", arguments: .object(["path": "/tmp/reel.photonz"])).get()
        #expect(call.word("path") == "/tmp/reel.photonz")
    }
}
