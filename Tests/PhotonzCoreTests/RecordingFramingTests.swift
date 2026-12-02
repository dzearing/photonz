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
        // A flat look takes the drift away.
        document.frameRecordings(.cleanLight, clips: [one.id])
        #expect(document.layer(id: one.id)?.motions == nil)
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
    }
}
