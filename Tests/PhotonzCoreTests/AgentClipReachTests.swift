import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// The last reel settings an agent could not reach (task
/// `every-reel-feature-photonz-already-has-is-reacha`, slice 4): a sound's EQ,
/// compressor, noise reduction and the curve of each stretch of its level
/// line (set_sound); a recording's clicks, a picture fade's curve and a
/// ramp's blend (set_clip); the camera (set_camera); and one part of a
/// title's own in, hold and out (restyle_title). Each is read back by
/// read_document in the words the tool takes.
@Suite("Agent clip reach: sound effects, clicks, fades, ramps, camera and title parts")
struct AgentClipReachTests {

    static let context = AgentDocumentRead.Context(id: "d1", title: "T", file: nil, playheadMS: 0, canUndo: false, canRedo: false)

    static func request(_ tool: String, _ json: String) throws -> Result<AgentRequest, AgentToolError> {
        AgentTools.request(tool: tool, arguments: try AgentJSON.parse(Data(json.utf8)))
    }

    static func refusal(_ tool: String, _ json: String) throws -> String? {
        guard case .failure(let error) = try request(tool, json) else { return nil }
        return error.message
    }

    static func clip(_ read: AgentDocumentRead, _ id: UUID) -> AgentDocumentRead.Clip? {
        read.tracks?.flatMap(\.clips).first { $0.layer == id.uuidString }
    }

    // MARK: A sound's effects and segments

    @Test("set_sound takes an EQ, a compressor, noise reduction and a curve per level point")
    func soundEffectsAreAsked() throws {
        guard case .setSound(_, let change) = try Self.request("set_sound", #"""
            {"layer": "L", "eq": {"lowCutHz": 100, "highDB": 3}, "compressor": {"ratio": 4}, "noiseReduction": "strong",
             "level": [{"seconds": 1, "dB": 0, "curve": "Ease out"}, {"seconds": 2, "dB": -12}]}
            """#).get() else { Issue.record("not set_sound"); return }
        #expect(change.eq == .set(.init(lowCutHz: 100, highDB: 3)))
        #expect(change.compressor == .set(.init(ratio: 4)))
        #expect(change.noiseReduction == .set(.strong))
        #expect(change.level?.first?.curve == .easeOut)
        guard case .setSound(_, let off) = try Self.request("set_sound", #"{"layer": "L", "eq": false, "compressor": false, "noiseReduction": "off"}"#).get()
        else { Issue.record("not set_sound"); return }
        #expect(off.eq == .remove && off.compressor == .remove && off.noiseReduction == .remove)
        #expect(try Self.refusal("set_sound", #"{"layer": "L", "noiseReduction": "loud"}"#) != nil)
        #expect(try Self.refusal("set_sound", #"{"layer": "L", "level": [{"seconds": 1, "dB": 0, "curve": "Wobbly"}]}"#)?.contains("no curve called Wobbly") == true)
    }

    @Test("An EQ, a compressor and noise reduction go on the sound as the Audio Effects rows put them, and read back")
    func soundEffectsLand() throws {
        var doc = PhotonzDocument.emptyVideo(size: CGSize(width: 1920, height: 1080), lengthMS: 20_000)
        let id = doc.addSound(SoundRef(durationMS: 10_000), name: "Voice", atMS: 2000, stoppingWithThePicture: false)
        let (_, level) = try doc.agentSoundLevel(AgentSoundChange(
            layer: id.uuidString, eq: .set(.init(lowCutHz: 120, lowDB: -2)), compressor: .set(.init(thresholdDB: -24, on: false)),
            noiseReduction: .set(.light))).get()
        #expect(level.eq == SoundEQ(lowCutHz: 120, lowDB: -2, highDB: 0), "an EQ starts at the standard one, then takes what was said")
        #expect(level.compressor == SoundCompressor(thresholdDB: -24, ratio: 3))
        #expect(level.noiseReduction == .light)
        #expect(level.effectsOff == [.compressor], "on false keeps it and stops it, as the row's switch does")
        doc.updateLayer(id: id) { $0.setSoundLevel(level) }
        let sound = try #require(Self.clip(AgentDocumentRead.make(doc, context: Self.context), id)?.sound)
        #expect(sound.eq == .init(lowCutHz: 120, lowDB: -2, highDB: 0))
        #expect(sound.compressor == .init(thresholdDB: -24, ratio: 3))
        #expect(sound.noiseReduction == "light" && sound.effectsOff == ["compressor"])

        let (_, cleared) = try doc.agentSoundLevel(AgentSoundChange(layer: id.uuidString, eq: .remove, compressor: .remove, noiseReduction: .remove)).get()
        #expect(cleared.eq == nil && cleared.compressor == nil && cleared.noiseReduction == nil && cleared.effectsOff.isEmpty)
        guard case .failure(let wide) = doc.agentSoundLevel(AgentSoundChange(layer: id.uuidString, eq: .set(.init(lowCutHz: 900))))
        else { Issue.record("a low cut past 400 Hz was accepted"); return }
        #expect(wide.message.contains("20 to 400"))
    }

    @Test("A level point's curve shapes the stretch it starts, and reads back; the last point has none to shape")
    func levelSegments() throws {
        var doc = PhotonzDocument.emptyVideo(size: CGSize(width: 1920, height: 1080), lengthMS: 20_000)
        let id = doc.addSound(SoundRef(durationMS: 10_000), name: "Music", atMS: 0, stoppingWithThePicture: false)
        let (_, level) = try doc.agentSoundLevel(AgentSoundChange(layer: id.uuidString, level: [
            .init(atMS: 4000, dB: 0, curve: .easeIn), .init(atMS: 6000, dB: -14),
        ])).get()
        #expect(level.segmentCurve(startingAtMS: 4000) == .easeIn)
        doc.updateLayer(id: id) { $0.setSoundLevel(level) }
        let points = try #require(Self.clip(AgentDocumentRead.make(doc, context: Self.context), id)?.sound?.level)
        #expect(points.first { $0.seconds == 4 }?.curve == "Ease in")
        #expect(points.first { $0.seconds == 6 }?.curve == nil)
        guard case .failure(let last) = doc.agentSoundLevel(AgentSoundChange(layer: id.uuidString, level: [
            .init(atMS: 4000, dB: 0), .init(atMS: 6000, dB: -14, curve: .easeOut),
        ])) else { Issue.record("a curve on the last point was accepted"); return }
        #expect(last.message.contains("last on the line"))
    }

    // MARK: A clip's clicks, fade curve and ramp

    @Test("set_clip asks for clicks, a fade curve and a ramp's blend, and refuses an empty change")
    func clipIsAsked() throws {
        guard case .setClip(_, let call) = try Self.request("set_clip", #"""
            {"layer": "L", "clicks": true, "clickStyle": "pulse", "clickColor": "#ff3b30", "clickSize": "large",
             "fadeCurve": "Ease in out", "rampBlend": "hold", "piece": 1}
            """#).get() else { Issue.record("not set_clip"); return }
        #expect(call.clicks == true && call.clickStyle == .pulse && call.clickColorHex == "#FF3B30" && call.clickSize == .large)
        #expect(call.fadeCurve == .easeInOut && call.rampBlend == .hold && call.piece == 1)
        #expect(try Self.refusal("set_clip", #"{"layer": "L"}"#)?.contains("say clicks") == true)
        #expect(try Self.refusal("set_clip", #"{"layer": "L", "clickStyle": "confetti"}"#) != nil)
        #expect(try Self.refusal("set_clip", #"{"clicks": true}"#) != nil, "it needs the clip")
    }

    @Test("Clicks on a recording turn on with the recorded clicks kept, as the Clicks switch does, and read back")
    func clicks() throws {
        var doc = ClickEffectTests.document(ClickEffectTests.clip())
        let id = try #require(doc.layers.first?.id)
        let done = try doc.agentSetClip(AgentClipCall(layer: id.uuidString, clicks: true, clickStyle: .pulse,
                                                      clickColorHex: "#FF3B30", clickSize: .large),
                                        recorded: ClickEffectTests.recorded).get()
        #expect(done == id)
        let effect = try #require(doc.layer(id: id)?.clickEffect)
        #expect(effect.isOn && effect.style == .pulse && effect.colorHex == "#FF3B30" && effect.size == .large)
        #expect(effect.recorded == ClickEffectTests.recorded)
        let recording = try #require(doc.layer(id: id))
        let read = AgentDocumentRead.clipRead(of: recording)
        #expect(read.clicks == .init(on: true, style: "pulse", color: "#FF3B30", size: "large"))

        var bare = ClickEffectTests.document(ClickEffectTests.clip())
        let bareID = try #require(bare.layers.first?.id)
        guard case .failure(let none) = bare.agentSetClip(AgentClipCall(layer: bareID.uuidString, clicks: true), recorded: nil)
        else { Issue.record("clicks went on with nothing to show"); return }
        #expect(none.message.contains("kept no clicks"))
    }

    @Test("Clicks belong to a recording, a fade curve needs a fade, and a ramp's blend needs a ramp")
    func clipRefusals() throws {
        var (doc, take, _) = AgentVideoTests.edit()
        let words = AgentReelReachTests.drawn(&doc, "Words", LayerTime(inMS: 0, outMS: 1000))
        guard case .failure(let notRecording) = doc.agentSetClip(AgentClipCall(layer: words.uuidString, clicks: true), recorded: nil)
        else { Issue.record("words took clicks"); return }
        #expect(notRecording.message.contains("not a recording"))
        guard case .failure(let noFade) = doc.agentSetClip(AgentClipCall(layer: take.uuidString, fadeCurve: .easeIn), recorded: nil)
        else { Issue.record("a curve went on with no fade"); return }
        #expect(noFade.message.contains("set_fade"))
        guard case .failure(let noRamp) = doc.agentSetClip(AgentClipCall(layer: take.uuidString, rampBlend: .hold), recorded: nil)
        else { Issue.record("a blend went on with no ramp"); return }
        #expect(noRamp.message.contains("add_speed_stop"))
    }

    @Test("A fade's curve and a ramp's blend land as the panel writes them, and read back on the clip")
    func fadeCurveAndBlend() throws {
        var (doc, take, _) = AgentVideoTests.edit()
        let faded = doc.setPictureFade(take, .in, toMS: 1000)
        #expect(faded)
        let stop = doc.addSpeedStop(take, atMS: 3000)
        #expect(stop != nil)
        var panel = doc
        panel.setPictureFadeCurve(take, .easeOut)
        let piece = try #require(panel.layer(id: take)?.clipPieces?.pieces.firstIndex { $0.speedRamp != nil })
        panel.setRampBlend(take, ofPiece: piece, .hold)
        _ = try doc.agentSetClip(AgentClipCall(layer: take.uuidString, fadeCurve: .easeOut, rampBlend: .hold), recorded: nil).get()
        #expect(doc.layer(id: take) == panel.layer(id: take), "the same clip the panel would leave")
        let retimed = try #require(doc.layer(id: take))
        let read = AgentDocumentRead.clipRead(of: retimed)
        #expect(read.fade?.curve == "Ease out")
        #expect(read.speeds?.contains { $0.blend == "hold" } == true)
    }

    // MARK: The camera

    @Test("set_camera asks for values, keys at a moment, an ease, a curve and a reset")
    func cameraIsAsked() throws {
        guard case .setCamera(_, let call) = try Self.request("set_camera", #"""
            {"seconds": 2, "depth": 300, "x": -40, "perspective": 60, "ease": "easeInAndOut", "curve": "Ease out"}
            """#).get() else { Issue.record("not set_camera"); return }
        #expect(call.atMS == 2000)
        #expect(call.values == [.cameraDepth: 300, .cameraX: -40, .cameraPerspective: 60])
        #expect(call.ease == .easeInAndOut && call.curve == .easeOut && !call.reset)
        #expect(try Self.refusal("set_camera", #"{}"#)?.contains("say perspective") == true)
        #expect(try Self.refusal("set_camera", #"{"ease": "hold"}"#)?.contains("say seconds") == true)
        #expect(try Self.refusal("set_camera", #"{"seconds": 1, "ease": "wobble"}"#) != nil)
    }

    @Test("The camera pushes in over time from keys at two moments, on a curve, and reads back")
    func cameraMoves() throws {
        var (doc, _, _) = AgentVideoTests.edit()
        _ = try doc.agentSetCamera(AgentCameraCall(values: [.cameraPerspective: 60])).get()
        #expect(doc.camera?.perspective == 60, "no seconds: the camera's own value")
        _ = try doc.agentSetCamera(AgentCameraCall(atMS: 1000, values: [.cameraDepth: 0])).get()
        _ = try doc.agentSetCamera(AgentCameraCall(atMS: 4000, values: [.cameraDepth: 400], curve: .easeOut)).get()
        #expect(doc.cameraKeyCount(.cameraDepth) == 2)
        #expect(doc.cameraValue(.cameraDepth, atDocumentTimeMS: 4000) == 400)
        #expect((doc.cameraValue(.cameraDepth, atDocumentTimeMS: 2500) ?? 0) > 0, "it travels between the keys")
        #expect(doc.cameraStretchCurve(atDocumentTimeMS: 2500) == .easeOut)

        let camera = try #require(AgentDocumentRead.make(doc, context: Self.context).camera)
        #expect(camera.perspective == 60)
        let depth = try #require(camera.keyed?.first { $0.value == "depth" })
        #expect(depth.keys.map(\.seconds) == [1, 4] && depth.keys.map(\.value) == [0, 400])
        #expect(depth.keys.first?.curve == "Ease out")

        guard case .failure(let keyed) = doc.agentSetCamera(AgentCameraCall(values: [.cameraDepth: 100]))
        else { Issue.record("a keyed value was set without a moment"); return }
        #expect(keyed.message.contains("keyed"))
        _ = try doc.agentSetCamera(AgentCameraCall(reset: true)).get()
        #expect(!doc.hasCameraChanges)
        #expect(AgentDocumentRead.make(doc, context: Self.context).camera == nil, "a standard camera is not read")
    }

    // MARK: One part of a title

    @Test("restyle_title asks for a part's in, hold and out")
    func partIsAsked() throws {
        guard case .restyleTitle(_, let call) = try Self.request("restyle_title", #"""
            {"layer": "T", "part": 1, "partIn": {"kind": "maskReveal", "lengthSeconds": 0.45, "delaySeconds": 0.1, "by": "word", "curve": "Ease out"},
             "partHold": {"kind": "push", "amount": 4}, "partOut": {"kind": "none"}}
            """#).get() else { Issue.record("not restyle_title"); return }
        #expect(call.part == "1")
        #expect(call.partIn == .init(kind: .maskReveal, lengthMS: 450, delayMS: 100, curve: .easeOut, unit: .word))
        #expect(call.partHold == .init(kind: .push, amount: 4))
        #expect(call.partOut?.removes == true)
        #expect(try Self.refusal("restyle_title", #"{"layer": "T", "partIn": {"kind": "explode"}}"#) != nil)
    }

    @Test("A part's in, hold and out change as the Part section changes them, named by number, by name or by the piece")
    func partChanges() throws {
        var (doc, id) = try TitleRestyleTests.placed(.launch)
        let recipe = try #require(doc.titleRecipe(layerID: id))
        let names = AgentTitleRestyle.partNames(recipe.design)
        let headline = try #require(recipe.design.parts.firstIndex { $0.role == .headline })
        let call = AgentTitleRestyle(layer: id.uuidString)
        var asked = call
        asked.part = names[headline]
        asked.partIn = .init(kind: .springPop, lengthMS: 700, amount: 120)
        asked.partHold = .init(kind: .drift, direction: .left)
        _ = try doc.agentRestyleTitle(asked).get()
        let part = try #require(doc.titleRecipe(layerID: id)?.design.parts[headline])
        #expect(part.in?.kind == .springPop && part.in?.lengthMS == 700 && part.in?.amount == 120)
        #expect(part.in?.delayMS == recipe.design.parts[headline].in?.delayMS, "a new kind keeps the part's timing")
        #expect(part.hold.kind == .drift && part.hold.amount == 16 && part.hold.direction == .left)

        let title = try #require(doc.layer(id: id))
        let read = try #require(AgentDocumentRead.title(of: title, in: doc)?.parts)
        let shown = try #require(read.first { $0.part == headline })
        #expect(shown.name == names[headline])
        #expect(shown.in?.kind == "springPop" && shown.in?.lengthSeconds == 0.7 && shown.in?.amount == 120)
        #expect(shown.hold?.kind == "drift" && shown.hold?.direction == "left")

        // The piece itself names its part, as picking it on the canvas does.
        let piece = try #require(TitleDesign.find(recipe.design.parts[headline].path, in: title))
        var byPiece = AgentTitleRestyle(layer: piece.id.uuidString)
        byPiece.partOut = .init(kind: nil, removes: true)
        _ = try doc.agentRestyleTitle(byPiece).get()
        #expect(doc.titleRecipe(layerID: id)?.design.parts[headline].out == nil)

        var number = call
        number.part = "\(headline)"
        number.partIn = .init(lengthMS: 300)
        _ = try doc.agentRestyleTitle(number).get()
        #expect(doc.titleRecipe(layerID: id)?.design.parts[headline].in?.lengthMS == 300)
    }

    @Test("A part is named or refused in words, and a count is never a way off")
    func partRefusals() throws {
        var (doc, id) = try TitleRestyleTests.placed(.launch)
        var noPart = AgentTitleRestyle(layer: id.uuidString)
        noPart.partIn = .init(lengthMS: 300)
        guard case .failure(let which) = doc.agentRestyleTitle(noPart) else { Issue.record("no part was accepted"); return }
        #expect(which.message.contains("say which part"))
        var wrong = noPart
        wrong.part = "Banner"
        guard case .failure(let missing) = doc.agentRestyleTitle(wrong) else { Issue.record("a made up part was accepted"); return }
        #expect(missing.message.contains("no part Banner"))
        var count = AgentTitleRestyle(layer: id.uuidString)
        count.part = "0"
        count.partOut = .init(kind: .countUp)
        guard case .failure(let off) = doc.agentRestyleTitle(count) else { Issue.record("a count went on as a way off"); return }
        #expect(off.message.contains("countUp"))
    }

    // MARK: A gradient fill

    @Test("set_layer gradient fills a box or a path with a ramp, as the colour picker's Linear does, and reads back")
    func gradientFill() throws {
        guard case .setLayer(_, _, let change) = try Self.request("set_layer", ##"{"layer": "L", "gradient": ["#FF3B30", "#5856D6"], "gradientAngle": 180}"##).get()
        else { Issue.record("not set_layer"); return }
        let box = AgentDrawing.layer(for: AgentShape(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 400, height: 200)))
        let filled = try AgentDrawing.applying(change, to: box, canvas: nil).get()
        let paint = try #require(filled.annotation?.fill)
        #expect(paint.isGradient && paint.kind == .linear && paint.angle == 180)
        #expect(paint.orderedStops.map(\.hex) == ["#FF3B30", "#5856D6"])
        let doc = PhotonzDocument(canvasSize: CGSize(width: 400, height: 200), layers: [filled])
        let shape = try #require(AgentDocumentRead.make(doc, context: Self.context).layers.first?.shape)
        #expect(shape.gradient == ["#FF3B30", "#5856D6"] && shape.gradientAngle == 180)

        let arrow = AgentDrawing.layer(for: AgentShape(kind: .arrow, frame: CGRect(x: 0, y: 0, width: 100, height: 10)))
        guard case .failure(let refused) = AgentDrawing.applying(change, to: arrow, canvas: nil)
        else { Issue.record("an arrow took a gradient fill"); return }
        #expect(refused.message.contains("gradient goes on"))
    }

    // MARK: Masks and keys

    @Test("set_mask cuts a layer to the one under it and keys a colour out, as the Compositing rows do, and reads back")
    func masksAndKeys() throws {
        guard case .setMask(_, let asked) = try Self.request("set_mask", ##"{"layer": "L", "maskedBy": "shape", "key": {"color": "#00b140", "tolerance": 25}}"##).get()
        else { Issue.record("not set_mask"); return }
        #expect(asked.maskedBy == .some(.shape))
        #expect(asked.key == .set(.init(colorHex: "#00B140", tolerance: 25)))
        #expect(try Self.refusal("set_mask", #"{"layer": "L"}"#)?.contains("say maskedBy or key") == true)

        let words = AgentDrawing.layer(for: AgentShape(kind: .rectangle, frame: CGRect(x: 0, y: 0, width: 100, height: 100)))
        let footage = AgentDrawing.layer(for: AgentShape(kind: .ellipse, frame: CGRect(x: 0, y: 0, width: 100, height: 100)))
        var doc = PhotonzDocument(canvasSize: CGSize(width: 100, height: 100), layers: [words, footage])
        var call = asked
        call.layer = footage.id.uuidString
        _ = try doc.agentSetMask(call).get()
        let style = try #require(doc.layer(id: footage.id)?.style)
        #expect(style.matte == .shape)
        #expect(style.key?.colorHex == "#00B140" && style.key?.tolerance == 0.25 && style.key?.isOn == true)
        let read = try #require(AgentDocumentRead.make(doc, context: Self.context).layers.first { $0.id == footage.id.uuidString })
        #expect(read.maskedBy == "shape" && read.key?.color == "#00B140" && read.key?.tolerance == 25)

        _ = try doc.agentSetMask(AgentMaskCall(layer: footage.id.uuidString, maskedBy: .some(nil), key: .remove)).get()
        #expect(doc.layer(id: footage.id)?.style.matte == nil && doc.layer(id: footage.id)?.style.key == nil)

        guard case .failure(let bottom) = doc.agentSetMask(AgentMaskCall(layer: words.id.uuidString, maskedBy: .some(.shape)))
        else { Issue.record("the bottom layer was cut to nothing"); return }
        #expect(bottom.message.contains("nothing under it"))
        guard case .failure(let colourless) = doc.agentSetMask(AgentMaskCall(layer: footage.id.uuidString, key: .set(.init(tolerance: 20))))
        else { Issue.record("a key with no colour was made"); return }
        #expect(colourless.message.contains("needs the colour"))
    }

    // MARK: A shadow, border or grade switched off and on

    @Test("set_effect on switches a shadow, border or grade off and on as its row's switch does, and reads back off")
    func effectSwitch() throws {
        var style = LayerStyle()
        style.effects = [.shadow(ShadowStyle()), .colorGrade(ColorGradeEffect())]
        let off = try style.agentChangingEffect(AgentEffectChange(layer: "L", index: 0, on: false)).get()
        #expect(off.effects[0].isOn == false && off.effects[1].isOn == true)
        let graded = try off.agentChangingEffect(AgentEffectChange(layer: "L", index: 1, on: false)).get()
        #expect(graded.effects[1].isOn == false)
        var layer = Layer(name: "Shot", content: .text(TextContent(string: "x")), frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        layer.style = graded
        let read = try #require(AgentDocumentRead.effectSettings(of: layer))
        #expect(read.first { $0.kind == "shadow" }?.on == false)
        #expect(read.first { $0.kind == "colorGrade" }?.on == false)
        guard case .failure(let settings) = style.agentChangingEffect(AgentEffectChange(layer: "L", index: 0, opacity: 0.5))
        else { Issue.record("a shadow's opacity went through set_effect"); return }
        #expect(settings.message.contains("set_layer"))
    }
}
