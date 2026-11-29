import CoreGraphics
import Foundation
import PhotonzCore
import Testing

/// What an agent making a reel reaches that a person already has
/// (`AgentReelReach.swift`): words and shapes placed in time and on a shared
/// track, a sound's level and fades, a sound file on a sound track, the lens
/// and spotlight, and an added effect's settings, each read back by
/// read_document so an agent can check its work.
@Suite("Agent reel reach: time, sound, lens and effects")
struct AgentReelReachTests {

    static func request(_ tool: String, _ json: String) throws -> Result<AgentRequest, AgentToolError> {
        AgentTools.request(tool: tool, arguments: try AgentJSON.parse(Data(json.utf8)))
    }

    static func refusal(_ tool: String, _ json: String) throws -> String? {
        guard case .failure(let error) = try request(tool, json) else { return nil }
        return error.message
    }

    // MARK: Asking

    @Test("add_text and add_shape take when, how long and which track on a video")
    func placementIsAsked() throws {
        guard case .addText(_, let text) = try Self.request("add_text", #"{"text": "Hi", "x": 1, "y": 2, "seconds": 2.5, "lengthSeconds": 1.25, "track": "T"}"#).get()
        else { Issue.record("not add_text"); return }
        #expect(text.placement == AgentTimePlacement(startMS: 2500, lengthMS: 1250, track: "T"))
        guard case .addShape(_, let shape) = try Self.request("add_shape", #"{"shape": "rectangle", "frame": {"x": 0, "y": 0, "width": 10, "height": 10}, "seconds": 4}"#).get()
        else { Issue.record("not add_shape"); return }
        #expect(shape.placement == AgentTimePlacement(startMS: 4000))
        guard case .addText(_, let bare) = try Self.request("add_text", #"{"text": "Hi", "x": 1, "y": 2}"#).get()
        else { Issue.record("not add_text"); return }
        #expect(bare.placement.isEmpty, "a picture's words are asked for as they always were")
    }

    @Test("set_sound takes volume, gain, fades, curve and a level line, and refuses an empty change")
    func soundIsAsked() throws {
        guard case .setSound(_, let change) = try Self.request("set_sound", #"""
            {"layer": "L", "volumeDB": -12, "fadeInSeconds": 0.5, "fadeOutSeconds": 4, "fadeCurve": "Ease out",
             "level": [{"seconds": 10, "dB": 0}, {"seconds": 8, "dB": -14}]}
            """#).get() else { Issue.record("not set_sound"); return }
        #expect(change.volumeDB == -12)
        #expect(change.fadeInMS == 500 && change.fadeOutMS == 4000)
        #expect(change.fadeCurve == .easeOut)
        #expect(change.level?.map(\.atMS) == [8000, 10_000], "points are put in time order")
        #expect(try Self.refusal("set_sound", #"{"layer": "L"}"#)?.contains("say volumeDB") == true)
        #expect(try Self.refusal("set_sound", #"{"layer": "L", "fadeCurve": "Wobbly"}"#)?.contains("no curve called Wobbly") == true)
        #expect(try Self.refusal("set_sound", #"{"layer": "L", "volumeDB": 9}"#) != nil, "the fader stops at +6")
    }

    @Test("add_lens needs a frame for a new lens, and set_effect needs something to change")
    func lensAndEffectAreAsked() throws {
        #expect(try Self.refusal("add_lens", #"{"does": "spotlight"}"#)?.contains("needs a frame") == true)
        guard case .addLens(_, let lens) = try Self.request("add_lens", #"""
            {"frame": {"x": 10, "y": 20, "width": 300, "height": 200}, "does": "spotlight", "dim": 70, "feather": 30,
             "shape": "ellipse", "seconds": 1, "lengthSeconds": 2}
            """#).get() else { Issue.record("not add_lens"); return }
        #expect(lens.adjustment == .spotlight && lens.shape == .ellipse)
        #expect(lens.dim == 0.7 && lens.feather == 30)
        #expect(lens.placement == AgentTimePlacement(startMS: 1000, lengthMS: 2000))
        guard case .addLens(_, let change) = try Self.request("add_lens", #"{"layer": "L", "dim": 40}"#).get()
        else { Issue.record("a change to a lens needs no frame"); return }
        #expect(change.layer == "L" && change.frame == nil)
        #expect(try Self.refusal("set_effect", #"{"layer": "L", "effect": 0}"#)?.contains("say what changes") == true)
        guard case .setEffect(_, let effect) = try Self.request("set_effect", #"{"layer": "L", "effect": 1, "amount": 40, "opacity": 50}"#).get()
        else { Issue.record("not set_effect"); return }
        #expect(effect.index == 1 && effect.amount == 40 && effect.opacity == 0.5)
    }

    // MARK: When words and shapes run

    static let context = AgentDocumentRead.Context(id: "d1", title: "T", file: nil, playheadMS: 0, canUndo: false, canRedo: false)

    static func video() -> (doc: PhotonzDocument, take: UUID, next: UUID) { AgentVideoTests.edit() }

    @Test("A drawn layer runs exactly where it is asked, and never past the end")
    func drawnSpan() throws {
        let (doc, _, _) = Self.video()
        #expect(try doc.agentDrawnSpan(AgentTimePlacement(startMS: 3000, lengthMS: 1500), playheadMS: 0).get()
                == LayerTime(inMS: 3000, outMS: 4500))
        #expect(try doc.agentDrawnSpan(AgentTimePlacement(startMS: 13_000), playheadMS: 0).get()
                == LayerTime(inMS: 13_000, outMS: 17_000), "to the end of the clip under it")
        #expect(try doc.agentDrawnSpan(AgentTimePlacement(lengthMS: 2000), playheadMS: 1000).get()
                == LayerTime(inMS: 1000, outMS: 3000), "a length alone starts at the playhead")
        guard case .failure(let past) = doc.agentDrawnSpan(AgentTimePlacement(startMS: 16_000, lengthMS: 2000), playheadMS: 0)
        else { Issue.record("a card past the end was accepted"); return }
        #expect(past.message.contains("past the end"))
        guard case .failure = doc.agentDrawnSpan(AgentTimePlacement(startMS: 17_000), playheadMS: 0)
        else { Issue.record("a start at the very end was accepted"); return }
    }

    static func drawn(_ doc: inout PhotonzDocument, _ name: String, _ span: LayerTime) -> UUID {
        var layer = Layer(name: name, content: .text(TextContent(string: name)), frame: CGRect(x: 0, y: 0, width: 100, height: 40))
        layer.time = span
        doc.addLayerDrawn(layer, atTimeMS: span.inMS, placingInTime: true)
        return layer.id
    }

    @Test("Words one after another share the top track; words that overlap, or a top track of footage, get a new one")
    func overlayTrack() throws {
        var (doc, _, _) = Self.video()
        #expect(doc.agentOverlayTrack(for: 0..<2000) == nil, "the top track is footage")
        let first = Self.drawn(&doc, "One", LayerTime(inMS: 0, outMS: 2000))
        let top = try #require(doc.trackID(ofClip: first))
        #expect(doc.timelineLanes.first?.id == top)
        #expect(doc.agentOverlayTrack(for: 2000..<4000) == top, "the next card goes beside it")
        #expect(doc.agentOverlayTrack(for: 1500..<3000) == nil, "an overlap needs a row of its own")
        let second = Self.drawn(&doc, "Two", LayerTime(inMS: 2000, outMS: 4000))
        let moved = doc.moveClip(second, toTrack: top)
        #expect(moved)
        #expect(doc.clipIDs(onTrack: top).count == 2)
        let named = doc.agentDrawnTrack(named: top.uuidString, for: 3000..<5000)
        guard case .failure(let error) = named else { Issue.record("landing over Two was accepted"); return }
        #expect(error.message.contains("over Two"))
        #expect(try doc.agentDrawnTrack(named: top.uuidString, for: 4000..<5000).get() == top)
    }

    // MARK: Sound

    @Test("A sound goes on the first sound track free then, so a bed of loops shares one row")
    func soundTrack() throws {
        var doc = PhotonzDocument.emptyVideo(size: CGSize(width: 1920, height: 1080), lengthMS: 20_000)
        let empty = try #require(doc.timelineLanes.first { $0.kind == .audio }?.id, "a new video has an empty Audio track")
        #expect(doc.agentFirstSoundTrack == empty)
        #expect(doc.agentSoundTrack(for: 0..<4000) == empty, "the empty Audio track is used, not a new one")
        let loop = doc.addSound(SoundRef(durationMS: 4000), name: "Loop", atMS: 0, stoppingWithThePicture: false)
        let moved = doc.moveClip(loop, toTrack: empty)
        #expect(moved)
        #expect(doc.endOfTrackMS(empty) == 4000, "the next loop with no moment goes straight after it")
        #expect(doc.agentSoundTrack(for: 4000..<8000) == empty)
        #expect(doc.agentSoundTrack(for: 2000..<6000) != empty, "a sound never lands over another")
    }

    @Test("set_sound sets the fader, the fades and a level line on the video's clock, and read_document reads it back")
    func soundLevel() throws {
        var doc = PhotonzDocument.emptyVideo(size: CGSize(width: 1920, height: 1080), lengthMS: 20_000)
        let id = doc.addSound(SoundRef(durationMS: 10_000), name: "Music", atMS: 2000, stoppingWithThePicture: false)
        let (same, level) = try doc.agentSoundLevel(AgentSoundChange(
            layer: id.uuidString, volumeDB: -6, fadeInMS: 500, fadeOutMS: 4000,
            level: [.init(atMS: 6000, dB: 0), .init(atMS: 7000, dB: -14)])).get()
        #expect(same == id)
        #expect(abs((AudioLevel.decibels(forGain: level.gain) ?? 0) + 6) < 0.01)
        #expect(level.fadeInMS == 500)
        #expect(level.fadeOutMS(lengthMS: 10_000) == 4000)
        #expect(level.points.contains { $0.atMS == 4000 }, "a point at 6 s on the video is 4 s into a sound starting at 2 s")
        doc.updateLayer(id: id) { $0.setSoundLevel(level) }
        let read = AgentDocumentRead.make(doc, context: Self.context)
        let clip = try #require(read.tracks?.flatMap(\.clips).first { $0.layer == id.uuidString })
        let sound = try #require(clip.sound)
        #expect(sound.volumeDB == -6)
        #expect(sound.fadeInSeconds == 0.5 && sound.fadeOutSeconds == 4)
        #expect(sound.level?.first?.seconds == 2 && sound.level?.first?.dB == AgentSoundChange.silenceReadsDB,
                "the fade in starts in silence at the sound's own start")
        #expect(sound.level?.contains { $0.seconds == 6 && $0.dB == 0 } == true)

        guard case .failure(let outside) = doc.agentSoundLevel(AgentSoundChange(layer: id.uuidString, level: [.init(atMS: 15_000, dB: -3)]))
        else { Issue.record("a point after the sound ends was accepted"); return }
        #expect(outside.message.contains("outside Music"))
        guard case .failure(let long) = doc.agentSoundLevel(AgentSoundChange(layer: id.uuidString, fadeInMS: 7000))
        else { Issue.record("fades longer than the sound were accepted"); return }
        #expect(long.message.contains("add up to more"))
        let (_, silent) = try doc.agentSoundLevel(AgentSoundChange(layer: id.uuidString, volumeDB: -120)).get()
        #expect(silent.gain == 0)
    }

    @Test("A layer with no sound is refused by name")
    func noSound() throws {
        var (doc, _, _) = Self.video()
        let words = Self.drawn(&doc, "Words", LayerTime(inMS: 0, outMS: 1000))
        guard case .failure(let error) = doc.agentSoundLevel(AgentSoundChange(layer: words.uuidString, volumeDB: -3))
        else { Issue.record("words were given a volume"); return }
        #expect(error.message.contains("Words makes no sound"))
    }

    @Test("Landing over a track names what was removed or cut back")
    func overwritten() throws {
        var (doc, take, next) = Self.video()
        let track = try #require(doc.agentDefaultPictureTrack)
        let before = doc.agentClipsBefore(onTrack: track)
        #expect(before.count == 2)
        doc.updateLayer(id: take) { $0.time = LayerTime(inMS: 0, outMS: 6000, sourceInMS: 0, sourceLengthMS: 12_000) }
        _ = doc.removeLayer(id: next)
        let words = doc.agentOverwritten(before: before, except: nil)
        #expect(words == ["Take (now 0.0 to 6.0 s)", "Next (removed)"])
    }

    // MARK: Lens and effects

    @Test("A spotlight lens is drawn with its dim, feather and shape, and read back in add_lens's words")
    func spotlight() throws {
        var call = AgentLensCall(frame: CGRect(x: 100, y: 100, width: 400, height: 300), adjustment: .spotlight,
                                 dim: 0.7, feather: 30, shape: .ellipse, name: "Focus")
        let layer = try #require(call.newLayer(canvas: CGSize(width: 1920, height: 1080)))
        #expect(layer.name == "Focus")
        #expect(layer.frame == CGRect(x: 100, y: 100, width: 400, height: 300))
        let lens = try #require(layer.lens)
        #expect(lens.adjustment == .spotlight && lens.spotlightShape == .ellipse)
        #expect(lens.spotlightDim == 0.7 && lens.spotlightFeather == 30)
        call = AgentLensCall(adjustment: .blur, amount: 20)
        #expect(call.applied(to: lens).adjustment == .blur)
        #expect(call.applied(to: lens).blurRadius == 20)
        var doc = PhotonzDocument.emptyVideo(size: CGSize(width: 1920, height: 1080), lengthMS: 5000)
        doc.addLayer(layer)
        let whole = AgentDocumentRead.make(doc, context: Self.context)
        let node = try #require(whole.layers.first { $0.id == layer.id.uuidString })
        let read = try #require(node.lens)
        #expect(read.does == "spotlight" && read.dim == 70 && read.softness == 4 && read.feather == 30 && read.shape == "ellipse")
    }

    @Test("set_effect changes grain, motion blur, glow and blur, and refuses a setting the effect has not got")
    func effects() throws {
        var style = LayerStyle()
        style.effects = [.grain(GrainEffect()), .motionBlur(MotionBlurEffect()), .glow(GlowEffect()), .blur(BlurEffect())]
        let grained = try style.agentChangingEffect(AgentEffectChange(layer: "L", index: 0, amount: 60)).get()
        #expect(grained.effects[0].grain?.amount == 60)
        let smeared = try style.agentChangingEffect(AgentEffectChange(layer: "L", index: 1, shutter: 360)).get()
        #expect(smeared.effects[1].motionBlur?.shutterAngle == 360)
        let glowing = try style.agentChangingEffect(AgentEffectChange(layer: "L", index: 2, size: 20, colorHex: "#FF00AA", opacity: 0.5)).get()
        #expect(glowing.effects[2].glow?.size == 20 && glowing.effects[2].glow?.colorHex == "#FF00AA")
        let glass = try style.agentChangingEffect(AgentEffectChange(layer: "L", index: 3, radius: 20, behind: true, zoom: 120)).get()
        #expect(glass.effects[3].blur?.kind == .background && glass.effects[3].blur?.zoom == 120)
        guard case .failure(let wrong) = style.agentChangingEffect(AgentEffectChange(layer: "L", index: 0, shutter: 90))
        else { Issue.record("grain took a shutter"); return }
        #expect(wrong.message.contains("Grain has no shutter"))
        guard case .failure(let none) = style.agentChangingEffect(AgentEffectChange(layer: "L", index: 9, on: false))
        else { Issue.record("an effect that is not there was changed"); return }
        #expect(none.message.contains("from 0 to 3"))

        var layer = Layer(name: "Shot", content: .text(TextContent(string: "x")), frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        layer.style = grained
        var doc = PhotonzDocument.emptyVideo(size: CGSize(width: 100, height: 100), lengthMS: 5000)
        doc.addLayer(layer)
        let node = try #require(AgentDocumentRead.make(doc, context: Self.context).layers.first { $0.id == layer.id.uuidString })
        #expect(node.effectSettings?.first?.amount == 60 && node.effectSettings?.first?.kind == "grain")
        #expect(node.effectSettings?.map(\.kind) == ["grain", "motionBlur", "glow", "blur"])
    }

    // MARK: Reading one layer

    @Test("read_document of one layer lists only the track it is on")
    func oneLayerOneTrack() throws {
        var (doc, take, _) = Self.video()
        _ = doc.addSound(SoundRef(durationMS: 4000), name: "Loop", atMS: 0, stoppingWithThePicture: false)
        let whole = AgentDocumentRead.make(doc, context: Self.context)
        #expect((whole.tracks?.count ?? 0) > 1)
        let one = AgentDocumentRead.make(doc, context: Self.context, only: take)
        let home = try #require(doc.trackID(ofClip: take)?.uuidString)
        #expect(one.tracks?.map(\.id) == [home])
        #expect(one.cuts == nil)
    }

    @Test("The new tools are offered over the channel")
    func offered() {
        let names = AgentTools.all.map(\.name)
        for tool in ["set_sound", "add_lens", "set_effect"] { #expect(names.contains(tool)) }
    }
}
