import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// A screen recording framed like a product film: a card on a designed
/// backdrop, no black bars (task `screen-recordings-sit-on-a-designed-backdrop-no`,
/// `RecordingFraming.swift`).
@Suite("Recordings framed on a backdrop")
struct RecordingFramingTests {

    static let canvas = CGSize(width: 1920, height: 1080)

    /// A Mac screen recording (16:10ish, 3456 x 2234) laid in a 16:9 video the
    /// way new_video lays it: as big as fits, so black bars either side.
    static func recording(inMS: Int = 0, lengthMS: Int = 6000, name: String = "Recording") -> Layer {
        let reel = MovieRef(pixelSize: CGSize(width: 3456, height: 2234), durationMS: 60_000)
        let width = (1080 * 3456.0 / 2234).rounded()
        var layer = Layer(name: name, content: .image(reel.frameRef(atSourceMS: 0)),
                          frame: CGRect(x: (1920 - width) / 2, y: 0, width: width, height: 1080))
        layer.movie = reel
        layer.time = LayerTime(inMS: inMS, outMS: inMS + lengthMS, sourceInMS: 1000, sourceLengthMS: 60_000)
        return layer
    }

    static func edit() -> (PhotonzDocument, Layer, Layer) {
        let one = recording(name: "One")
        let two = recording(inMS: 6000, name: "Two")
        var document = PhotonzDocument(canvasSize: canvas, layers: [one, two])
        document.durationMS = 12_000
        return (document, one, two)
    }

    @Test("Five looks, each with a name a person reads and an agent can say")
    func theLooks() {
        #expect(FramingLook.allCases.map(\.title) == ["Clean Light", "Deep Dark", "Aurora", "Blurred", "Floating 3D"])
        #expect(FramingLook.named("Floating 3D") == .floating)
        #expect(FramingLook.named("deep-dark") == .deepDark)
        #expect(FramingLook.named("cleanLight") == .cleanLight)
        #expect(FramingLook.named("plaid") == nil)
    }

    @Test("A framed recording is a card inside the frame: its own shape, centred, rounded, with a shadow")
    func theCard() throws {
        var (document, one, two) = Self.edit()
        let aspect = one.frame.width / one.frame.height
        let changed1 = document.frameRecordings(.cleanLight, clips: [one.id])
        #expect(changed1)
        let card = try #require(document.layer(id: one.id))
        #expect(card.framing == .cleanLight)
        // Smaller than the frame on every side, by about the look's inset.
        #expect(card.frame.minX > 0 && card.frame.minY > 0)
        #expect(card.frame.maxX < Self.canvas.width && card.frame.maxY < Self.canvas.height)
        #expect(card.frame.height <= Self.canvas.height * (1 - 2 * FramingLook.cleanLight.inset) + 1)
        // The recording's own shape, not stretched.
        #expect(abs(card.frame.width / card.frame.height - aspect) < 0.01)
        // Centred.
        #expect(abs(card.frame.midX - Self.canvas.width / 2) <= 1)
        #expect(abs(card.frame.midY - Self.canvas.height / 2) <= 1)
        // A Mac window's corners and a shadow that lifts it.
        #expect(card.style.cornerRadius >= 12 && card.style.cornerRadius <= 24)
        #expect(card.style.shadows.count == 2)
        #expect(card.style.shadows.allSatisfy { $0.paints && $0.offset.height > 0 })
        // The other recording is untouched.
        #expect(document.layer(id: two.id)?.framing == nil)
        #expect(document.layer(id: two.id)?.frame == two.frame)
    }

    @Test("No black bars: a backdrop fills the whole frame for the whole edit, on its own track under the picture")
    func theBackdrop() throws {
        var (document, one, _) = Self.edit()
        document.frameRecordings(.deepDark, clips: [one.id])
        let backdrop = try #require(document.backdropLayer)
        #expect(backdrop.frame == CGRect(origin: .zero, size: Self.canvas))
        #expect(backdrop.time?.inMS == 0 && backdrop.time?.outMS == 12_000)
        #expect(backdrop.backdrop?.look == .deepDark)
        #expect(document.layers.first?.id == backdrop.id, "drawn under everything")
        let tracks = document.timelineTracks.filter { $0.kind == .video }
        #expect(tracks.last?.name == EditBackdrop.trackName, "the lowest picture track")
        #expect(document.trackID(ofClip: backdrop.id) == tracks.last?.id)
        #expect(document.trackID(ofClip: one.id) != tracks.last?.id)
        // It moves: never a still picture behind a moving one.
        guard case .annotation(let shape) = backdrop.content else { Issue.record("not a shape"); return }
        #expect(shape.fill?.moves == true)
        // ...and wears a grain, so its gradient keeps no bands in an export.
        #expect(backdrop.style.effects.contains { $0.kind == .grain })
        // At every moment of the edit it is drawn and covers the frame.
        for ms in [0, 3000, 11_000] {
            let drawn = document.drawn(atTimeMS: ms)
            let shown = try #require(drawn.layers.first { $0.id == backdrop.id })
            #expect(shown.isVisible)
        }
    }

    @Test("Every recording in one step, and a second look repaints the one backdrop rather than adding another")
    func everyRecordingOnce() throws {
        var (document, one, two) = Self.edit()
        let changed2 = document.frameRecordings(.aurora)
        #expect(changed2)
        #expect(document.layer(id: one.id)?.framing == .aurora)
        #expect(document.layer(id: two.id)?.framing == .aurora)
        let changed3 = document.frameRecordings(.cleanLight)
        #expect(changed3)
        #expect(document.layers.filter { $0.backdrop != nil }.count == 1)
        #expect(document.timelineTracks.filter { $0.name == EditBackdrop.trackName }.count == 1)
        #expect(document.backdropLayer?.backdrop?.look == .cleanLight)
        #expect(document.frameableRecordingIDs.count == 2, "the backdrop is not a recording")
    }

    @Test("Floating 3D tilts the card and drifts it slowly over the clip, a few degrees, never a spin")
    func floatingDrifts() throws {
        var (document, one, _) = Self.edit()
        document.frameRecordings(.floating, clips: [one.id])
        let early = try #require(document.drawn(atTimeMS: 100).layers.first { $0.id == one.id }?.turn3D)
        let late = try #require(document.drawn(atTimeMS: 5900).layers.first { $0.id == one.id }?.turn3D)
        #expect(abs(early.rotationY - late.rotationY) >= 4)
        #expect(abs(early.rotationX - late.rotationX) >= 2)
        for turn in [early, late] {
            #expect(abs(turn.rotationX) <= 12 && abs(turn.rotationY) <= 12)
        }
        // Framing it again replaces its drift keys rather than stacking more.
        document.frameRecordings(.floating, clips: [one.id])
        #expect(document.layer(id: one.id)?.motions?.count == 2)
        // A flat look takes the drift away, and the tilt with it.
        document.frameRecordings(.cleanLight, clips: [one.id])
        #expect(document.layer(id: one.id)?.motions == nil)
        #expect(document.layer(id: one.id)?.turn3D == nil)
        #expect(document.drawn(atTimeMS: 3000).layers.first { $0.id == one.id }?.turn3D == nil)
    }

    @Test("Blurred draws a soft, dimmed copy of the framed recording filling the frame behind its card")
    func blurredCopy() throws {
        var (document, one, _) = Self.edit()
        document.frameRecordings(.blurred, clips: [one.id])
        let drawn = document.drawn(atTimeMS: 2000)
        let backdropIndex = try #require(drawn.layers.firstIndex { $0.backdrop != nil })
        let cardIndex = try #require(drawn.layers.firstIndex { $0.id == one.id })
        let copy = try #require(drawn.layers.first { $0.id == Layer.blurredBackdropID(of: one.id) })
        let copyIndex = try #require(drawn.layers.firstIndex { $0.id == copy.id })
        #expect(backdropIndex < copyIndex && copyIndex < cardIndex)
        #expect(copy.frame.contains(CGRect(origin: .zero, size: Self.canvas)))
        #expect(copy.style.blurRadius >= 40)
        #expect(copy.style.cornerRadius == 0 && copy.style.shadows.isEmpty)
        #expect(copy.movie == one.movie)
        // Only while its recording is on screen.
        let later = document.drawn(atTimeMS: 8000)
        #expect(!later.layers.contains { $0.id == copy.id && $0.isVisible && later.layer(id: one.id)?.isVisible == true })
        // The document a person edits holds no copy.
        #expect(!document.layers.contains { $0.id == copy.id })
    }

    @Test("A zoom on a framed recording zooms the picture inside the card; the card stays put")
    func zoomInsideTheCard() throws {
        var (document, one, _) = Self.edit()
        document.frameRecordings(.deepDark, clips: [one.id])
        document.updateLayer(id: one.id) {
            $0.zooms = [ClipZoom(startMS: 2000, endMS: 5000, scale: 2, center: CGPoint(x: 0.3, y: 0.3))]
        }
        let card = try #require(document.layer(id: one.id)?.frame)
        let mid = try #require(document.drawn(atTimeMS: 2500).layers.first { $0.id == one.id })
        #expect(mid.frame == card)
        #expect(mid.zoomWindow != nil)
        // The blurred look's copy is the whole picture, never the zoomed part.
        document.frameRecordings(.blurred, clips: [one.id])
        let blurred = document.drawn(atTimeMS: 2500)
        #expect(blurred.layers.first { $0.id == Layer.blurredBackdropID(of: one.id) }?.zoomWindow == nil)
    }

    @Test("The inset is tunable per recording, kept when the look changes, and held to a sensible range")
    func tunableInset() throws {
        var (document, one, two) = Self.edit()
        document.frameRecordings(.cleanLight)
        let lookOwn = try #require(document.layer(id: one.id)?.frame)
        let changed = document.setFramingInset(0.16, clips: [one.id])
        #expect(changed)
        let tighter = try #require(document.layer(id: one.id))
        #expect(tighter.framing == .cleanLight)
        #expect(tighter.framingChoices?.inset == 0.16)
        #expect(tighter.frame.height < lookOwn.height)
        #expect(abs(tighter.frame.height - Self.canvas.height * (1 - 2 * 0.16)) <= 1)
        #expect(abs(tighter.frame.midX - Self.canvas.width / 2) <= 1)
        #expect(tighter.style.cornerRadius == FramingLook.cornerRadius(for: tighter.frame))
        #expect(document.layer(id: two.id)?.frame == lookOwn, "only the clip asked for")
        // Another look keeps the inset a person chose.
        document.frameRecordings(.deepDark, clips: [one.id])
        #expect(document.layer(id: one.id)?.frame == tighter.frame)
        // Held between nothing and a quarter of the frame.
        document.setFramingInset(0.9, clips: [one.id])
        #expect(document.layer(id: one.id)?.framingChoices?.inset == FramingLook.insets.upperBound)
        document.setFramingInset(-1, clips: [one.id])
        #expect(document.layer(id: one.id)?.framingChoices?.inset == 0)
        #expect(document.layer(id: one.id)?.frame.height == 1080)
        // Nil is the look's own again, and leaves no choices behind.
        document.setFramingInset(nil, clips: [one.id])
        #expect(document.layer(id: one.id)?.frame == lookOwn)
        #expect(document.layer(id: one.id)?.framingChoices == nil)
        // An unframed recording has no inset to tune.
        document.frameRecordings(nil, clips: [two.id])
        let unframedChanged = document.setFramingInset(0.1, clips: [two.id])
        #expect(!unframedChanged)
    }

    @Test("A zoom can grow the card to fill the frame, eased with the zoom, then settle back")
    func zoomFillsTheFrame() throws {
        var (document, one, _) = Self.edit()
        document.frameRecordings(.floating, clips: [one.id])
        document.updateLayer(id: one.id) {
            // On the recording's clock, which this clip starts 1 s into: the
            // edit's 2 s to 5 s.
            $0.zooms = [ClipZoom(startMS: 3000, endMS: 6000, easeInMS: 700, easeOutMS: 700, scale: 2)]
        }
        let card = try #require(document.layer(id: one.id))
        let changed = document.setFramingZoomFillsFrame(true, clips: [one.id])
        #expect(changed)
        #expect(document.layer(id: one.id)?.framingChoices?.zoomFillsFrame == true)
        #expect(document.layer(id: one.id)?.frame == card.frame, "the card itself is untouched")

        func shown(_ ms: Int) throws -> Layer {
            try #require(document.drawn(atTimeMS: ms).layers.first { $0.id == one.id })
        }
        // Before the zoom: the card as framed.
        #expect(try shown(1000).frame == card.frame)
        // Held: as big as fits in the frame, square, no shadow, flat, and the
        // picture still zoomed inside it.
        let held = try shown(3500)
        let full = Layer.fitted(aspect: card.frame.width / card.frame.height,
                                in: CGRect(origin: .zero, size: Self.canvas), wholePoints: false)
        #expect(abs(held.frame.height - full.height) < 1.5 && abs(held.frame.width - full.width) < 1.5)
        #expect(abs(held.frame.midX - Self.canvas.width / 2) < 1 && abs(held.frame.midY - Self.canvas.height / 2) < 1)
        #expect(held.style.cornerRadius < 0.5)
        #expect(held.style.shadows.allSatisfy { $0.opacity < 0.01 })
        #expect(abs(held.turn3D?.rotationX ?? 0) < 0.01 && abs(held.turn3D?.rotationY ?? 0) < 0.01)
        #expect(held.zoomWindow != nil)
        // On the way in: between the two, growing every step.
        var last = card.frame.width
        for ms in stride(from: 2050, through: 2650, by: 100) {
            let width = try shown(ms).frame.width
            #expect(width > last && width < full.width + 0.5)
            last = width
        }
        // After: back to the card.
        #expect(try shown(5500).frame == card.frame)
        // Off again: the card stays put through the zoom.
        document.setFramingZoomFillsFrame(false, clips: [one.id])
        #expect(try shown(3500).frame == card.frame)
        #expect(document.layer(id: one.id)?.framingChoices == nil)
    }

    @Test("The backdrop spans the whole edit as it grows and shrinks, so a clip added later never sits on black")
    func backdropFollowsTheEdit() throws {
        var (document, _, _) = Self.edit()
        document.durationMS = nil
        document.frameRecordings(.deepDark)
        #expect(document.backdropLayer?.time?.outMS == 12_000)
        // A clip laid in after the look was chosen.
        document.layers.append(Self.recording(inMS: 12_000, lengthMS: 6000, name: "Three"))
        let stretched = document.keepBackdropSpanningTheEdit()
        #expect(stretched)
        #expect(document.backdropLayer?.time?.inMS == 0 && document.backdropLayer?.time?.outMS == 18_000)
        #expect(document.drawn(atTimeMS: 15_000).layers.first { $0.backdrop != nil }?.isVisible == true)
        // Nothing to do when it already spans it.
        let again = document.keepBackdropSpanningTheEdit()
        #expect(!again)
        // The edit shortened: the backdrop does not hold it open.
        document.layers.removeAll { $0.name == "Three" || $0.name == "Two" }
        document.keepBackdropSpanningTheEdit()
        #expect(document.backdropLayer?.time?.outMS == 6000)
        #expect(document.documentDurationMS == 6000)
        // A written duration is the edit's length.
        document.durationMS = 9000
        document.keepBackdropSpanningTheEdit()
        #expect(document.backdropLayer?.time?.outMS == 9000)
    }

    @Test("set_framing takes an inset and a zoom choice")
    func agentChoices() throws {
        var (document, one, _) = Self.edit()
        let request = try AgentTools.framingRequest("set_framing", [
            "look": .string("deepDark"), "inset": .number(15), "zoom": .string("fill"),
        ], document: nil).get()
        guard case .setFraming(_, let call) = request else { Issue.record("not set_framing"); return }
        #expect(call.insetPercent == 15 && call.zoomFillsFrame == true)
        _ = document.agentSetFraming(call)
        let card = try #require(document.layer(id: one.id))
        #expect(card.framingChoices?.inset == 0.15 && card.framingChoices?.zoomFillsFrame == true)
        // Wrong words are refused in words.
        let bad = AgentTools.framingRequest("set_framing", ["look": .string("deepDark"), "zoom": .string("sideways")],
                                            document: nil)
        guard case .failure(let error) = bad else { Issue.record("took a bad zoom word"); return }
        #expect(error.message.contains("inside") && error.message.contains("fill"))
    }

    @Test("No look takes the framing off: the recording fills the frame again and the backdrop goes with the last one")
    func unframing() throws {
        var (document, one, two) = Self.edit()
        let original = one.frame
        document.frameRecordings(.floating)
        let changed4 = document.frameRecordings(nil, clips: [one.id])
        #expect(changed4)
        let back = try #require(document.layer(id: one.id))
        #expect(abs(back.frame.minX - original.minX) < 0.5 && abs(back.frame.width - original.width) < 0.5)
        #expect(back.frame.minY == 0 && back.frame.height == 1080)
        #expect(back.style.cornerRadius == 0 && back.style.shadows.isEmpty)
        #expect(back.turn3D == nil && back.motions == nil && back.framing == nil)
        #expect(document.backdropLayer != nil, "the other recording is still framed")
        document.frameRecordings(nil, clips: [two.id])
        #expect(document.backdropLayer == nil)
        #expect(!document.timelineTracks.contains { $0.name == EditBackdrop.trackName })
    }

    @Test("Framing and the backdrop survive saving, and a look a later build drops opens as Clean Light")
    func saving() throws {
        var (document, _, _) = Self.edit()
        document.frameRecordings(.blurred)
        let data = try JSONEncoder().encode(document)
        let read = try JSONDecoder().decode(PhotonzDocument.self, from: data)
        #expect(read.backdropLayer?.backdrop == EditBackdrop(look: .blurred, blursClips: true))
        #expect(read.layers.filter { $0.framing == .blurred }.count == 2)
        let unknown = try JSONDecoder().decode([FramingLook].self, from: Data(#"["neon"]"#.utf8))
        #expect(unknown == [.cleanLight])
    }

    @Test("A plain layer written before framing existed reads back with none and writes nothing new")
    func olderDocuments() throws {
        let layer = Self.recording()
        let json = String(decoding: try JSONEncoder().encode(layer), as: UTF8.self)
        #expect(!json.contains("framing") && !json.contains("backdrop"))
        var tuned = layer
        tuned.framingChoices = FramingChoices(inset: 0.1, zoomFillsFrame: true)
        let read = try JSONDecoder().decode(Layer.self, from: JSONEncoder().encode(tuned))
        #expect(read.framingChoices == tuned.framingChoices)
    }

    // MARK: The window's rim and a picture behind

    static func rim(of layer: Layer?) -> BorderEffect? {
        layer?.style.paintedBorders.first { $0.position == .inside && $0.follows == .box }
    }

    @Test("A framed card wears the thin rim a Mac window has: on by default on the dark looks, a choice on every look")
    func theWindowRim() throws {
        var (document, one, two) = Self.edit()
        document.frameRecordings(.deepDark, clips: [one.id])
        document.frameRecordings(.cleanLight, clips: [two.id])
        // Drawn, never written into the clip's own effects, so a person's
        // Effects list is what they made.
        #expect(document.layer(id: one.id)?.style.paintedBorders.isEmpty == true)
        let dark = try #require(Self.rim(of: document.drawn(atTimeMS: 1000).layers.first { $0.id == one.id }))
        #expect(dark.width >= 1 && dark.width <= 2)
        let light = try #require(RGBA(hex: dark.colorHex))
        #expect(light.r > 0.9 && light.a > 0.08 && light.a < 0.3, "a faint light line on a dark card")
        #expect(Self.rim(of: document.drawn(atTimeMS: 7000).layers.first { $0.id == two.id }) == nil,
                "a light look has none of its own")
        // Chosen on the light look, it is a faint dark line instead.
        let chose = document.setFramingEdge(true, clips: [two.id])
        #expect(chose)
        let shaded = try #require(Self.rim(of: document.drawn(atTimeMS: 7000).layers.first { $0.id == two.id }))
        let shade = try #require(RGBA(hex: shaded.colorHex))
        #expect(shade.r < 0.1 && shade.a > 0.05 && shade.a < 0.3)
        // Taken off on the dark look, kept across a change of look.
        let tookOff = document.setFramingEdge(false, clips: [one.id])
        #expect(tookOff)
        #expect(Self.rim(of: document.drawn(atTimeMS: 1000).layers.first { $0.id == one.id }) == nil)
        document.frameRecordings(.aurora, clips: [one.id])
        #expect(Self.rim(of: document.drawn(atTimeMS: 1000).layers.first { $0.id == one.id }) == nil)
        #expect(document.layer(id: one.id)?.framingChoices?.edge == false)
        // Back to the look's own when it matches it, so nothing is stored.
        document.setFramingEdge(true, clips: [one.id])
        #expect(document.layer(id: one.id)?.framingChoices == nil)
        // Not framed, no rim.
        document.frameRecordings(nil, clips: [one.id])
        #expect(Self.rim(of: document.drawn(atTimeMS: 1000).layers.first { $0.id == one.id }) == nil)
    }

    @Test("A grown card loses its rim with its shadow, so at the top of a zoom it reads as the recording full frame")
    func theRimGoesWithAGrownCard() throws {
        var (document, one, _) = Self.edit()
        document.frameRecordings(.deepDark, clips: [one.id])
        let card = try #require(document.drawn(atTimeMS: 1000).layers.first { $0.id == one.id })
        #expect(Self.rim(of: card) != nil)
        #expect(Self.rim(of: card.cardGrown(0.2, origin: .zero, canvas: Self.canvas)) != nil)
        #expect(Self.rim(of: card.cardGrown(0.9, origin: .zero, canvas: Self.canvas)) == nil)
    }

    @Test("A picture can be the backdrop in one step: it covers the frame unstretched and stays through a change of look")
    func aPictureBackdrop() throws {
        var (document, _, _) = Self.edit()
        let picture = ImageRef(pixelSize: CGSize(width: 4000, height: 2000))
        let early = document.setBackdropPicture(picture)
        #expect(!early, "no backdrop yet: nothing is framed")
        document.frameRecordings(.blurred)
        let put = document.setBackdropPicture(picture)
        #expect(put)
        let backdrop = try #require(document.backdropLayer)
        #expect(backdrop.imageRef == picture)
        #expect(backdrop.frame == CGRect(origin: .zero, size: Self.canvas))
        // Cut to the frame's shape out of the middle of the picture.
        let crop = try #require(backdrop.crop)
        #expect(abs(crop.width / crop.height - 16.0 / 9) < 0.01)
        #expect(crop.height == 2000 && abs(crop.midX - 2000) < 1)
        #expect(backdrop.backdrop?.picture == picture)
        // The blurred copies would hide it, so they step aside while it is there.
        #expect(backdrop.backdrop?.blursClips == nil)
        #expect(document.drawn(atTimeMS: 1000).layers.count == document.layers.count)
        // A new look keeps the picture and reframes the cards.
        document.frameRecordings(.floating)
        #expect(document.backdropLayer?.imageRef == picture)
        #expect(document.backdropLayer?.backdrop?.look == .floating)
        // Taken off, the look's own backdrop comes back.
        let back = document.setBackdropPicture(nil)
        #expect(back)
        let painted = try #require(document.backdropLayer)
        #expect(painted.imageRef == nil && painted.crop == nil && painted.backdrop?.picture == nil)
        guard case .annotation(let shape) = painted.content else { Issue.record("not painted"); return }
        #expect(shape.fill == FramingLook.floating.backdropPaint)
        // Blurred gets its copies back once the picture goes.
        document.frameRecordings(.blurred)
        document.setBackdropPicture(picture)
        document.setBackdropPicture(nil)
        #expect(document.backdropLayer?.backdrop?.blursClips == true)
    }

    @Test("A picture backdrop survives saving")
    func aPictureBackdropSaves() throws {
        var (document, _, _) = Self.edit()
        document.frameRecordings(.deepDark)
        let picture = ImageRef(pixelSize: CGSize(width: 1000, height: 1000))
        document.setBackdropPicture(picture)
        let read = try JSONDecoder().decode(PhotonzDocument.self, from: JSONEncoder().encode(document))
        #expect(read.backdropLayer?.backdrop?.picture == picture)
        #expect(read.backdropLayer?.imageRef == picture)
    }

    @Test("set_framing takes the rim and a picture for the backdrop")
    func agentRimAndPicture() throws {
        let request = try AgentTools.framingRequest("set_framing", [
            "look": .string("cleanLight"), "edge": .bool(true), "backdrop": .string("/tmp/wall.jpg"),
        ], document: nil).get()
        guard case .setFraming(_, let call) = request else { Issue.record("not set_framing"); return }
        #expect(call.edge == true && call.backdropPicture == "/tmp/wall.jpg")
        let look = try AgentTools.framingRequest("set_framing", [
            "look": .string("cleanLight"), "backdrop": .string("look"),
        ], document: nil).get()
        guard case .setFraming(_, let back) = look else { Issue.record("not set_framing"); return }
        #expect(back.backdropPicture == "look")
        var (document, one, _) = Self.edit()
        _ = document.agentSetFraming(call)
        #expect(document.layer(id: one.id)?.framingChoices?.edge == true)
    }
}
