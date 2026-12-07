import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// A callout is a label on a line whose tip stays on a spot of a recording
/// through zooms, camera moves and a lift (`FootagePin.swift`).
@Suite("Callouts that follow the app")
struct CalloutTests {

    static let movieID = UUID(uuidString: "CA110001-1111-2222-3333-444444444444")!

    static func movie() -> MovieRef {
        MovieRef(id: movieID, pixelSize: CGSize(width: 2000, height: 1000), durationMS: 12_000)
    }

    /// A recording laid out at half its size, filling a 1000 x 500 canvas.
    static func clip() -> Layer {
        let reel = movie()
        var layer = Layer(name: "screen-recording", content: .image(reel.frameRef(atSourceMS: 0)),
                          frame: CGRect(x: 0, y: 0, width: 1000, height: 500))
        layer.movie = reel
        layer.time = LayerTime(inMS: 0, outMS: 12_000, sourceInMS: 0, sourceLengthMS: 12_000)
        return layer
    }

    static func document(zoomed: Bool = false) -> (PhotonzDocument, UUID) {
        var layer = clip()
        if zoomed {
            // 2x on the right of the picture from 1 s to 6 s, easing both ways.
            var zoom = ClipZoom(startMS: 1000, endMS: 6000, easeInMS: 800, easeOutMS: 800, scale: 2,
                                center: CGPoint(x: 0.7, y: 0.4))
            zoom.aimedAtWhatIsSeen = true
            layer.zooms = [zoom]
        }
        var document = PhotonzDocument(canvasSize: CGSize(width: 1000, height: 500), layers: [layer])
        document.durationMS = 12_000
        return (document, layer.id)
    }

    /// The spot the callouts point at: in the recording's own pixels.
    static let spot = CGPoint(x: 1500, y: 400)

    /// Where the clip shows the spot at a moment, and where the callout's tip
    /// is then. Nil tip where the callout is not drawn.
    static func reading(_ document: PhotonzDocument, clip: UUID, callout: UUID,
                        at ms: Int) -> (spot: CGPoint?, tip: CGPoint?) {
        let drawn = document.drawn(atTimeMS: ms)
        let shownClip = drawn.layer(id: clip)
        let spot = shownClip.flatMap { $0.canvasPoint(ofClickAt: Self.spot, movie: Self.movie()) }
        let label = drawn.layer(id: callout)
        let tip = (label?.isVisible == true) ? label?.pinTip : nil
        return (spot, tip)
    }

    static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot()
    }

    // MARK: - Making one

    @Test func aCalloutIsAnArrowWithALabelPinnedToTheSpotUnderThePoint() throws {
        var (document, clip) = Self.document()
        let idMade = document.addCallout(toClip: clip, atMS: 1000, canvasPoint: CGPoint(x: 750, y: 200),
                                                  text: "Share")
        let id = try #require(idMade)
        let callout = try #require(document.layer(id: id))
        #expect(callout.footagePin == FootagePin(clipID: clip, point: Self.spot))
        guard case .annotation(let arrow) = callout.content else {
            Issue.record("not an arrow")
            return
        }
        #expect(arrow.shape == .arrow)
        #expect(arrow.caption == "Share")
        #expect(arrow.arrowheadStyle == .dot)
        // Wears a chip style, the same ones every arrow label wears.
        #expect(arrow.chipStyle == Callout.defaultChip)
        #expect(callout.time?.inMS == 1000 && callout.time?.outMS == 3500)
        // Its tip is on the spot.
        #expect(Self.distance(callout.pinTip, CGPoint(x: 750, y: 200)) < 0.5)
        // On a track of its own over everything.
        #expect(document.layers.last?.id == id)
    }

    @Test func aCalloutRefusesAPointOffTheClipOrAMomentItIsNotPlaying() {
        var (document, clip) = Self.document()
        #expect(document.addCallout(toClip: clip, atMS: 13_000, canvasPoint: CGPoint(x: 100, y: 100)) == nil)
        #expect(document.addCallout(toClip: clip, atMS: 1000, canvasPoint: CGPoint(x: 1100, y: 100)) == nil)
    }

    @Test func theLabelSitsTowardTheMiddleOfTheClip() throws {
        var (document, clip) = Self.document()
        let rightMade = document.addCallout(toClip: clip, atMS: 0, canvasPoint: CGPoint(x: 900, y: 400))
        let right = try #require(rightMade)
        let leftMade = document.addCallout(toClip: clip, atMS: 0, canvasPoint: CGPoint(x: 80, y: 50))
        let left = try #require(leftMade)
        for (id, tip) in [(right, CGPoint(x: 900, y: 400)), (left, CGPoint(x: 80, y: 50))] {
            guard case .annotation(let arrow)? = document.layer(id: id)?.content,
                  let frame = document.layer(id: id)?.frame else { return }
            let tail = CGPoint(x: frame.minX + arrow.start.x, y: frame.minY + arrow.start.y)
            #expect(abs(tail.x - 500) < abs(tip.x - 500))
            #expect(abs(tail.y - 250) < abs(tip.y - 250))
        }
    }

    // MARK: - Following

    @Test func throughATwoTimesZoomTheTipStaysOnTheSpotEveryFrame() throws {
        var (document, clip) = Self.document(zoomed: true)
        let idMade = document.addCallout(toClip: clip, atMS: 500, canvasPoint: CGPoint(x: 750, y: 200),
                                                  lengthMS: 7000)
        let id = try #require(idMade)
        var worst: CGFloat = 0
        var travelled: CGFloat = 0
        var first: CGPoint?
        for ms in stride(from: 1000, to: 7500, by: 33) {
            let (spot, tip) = Self.reading(document, clip: clip, callout: id, at: ms)
            guard let spot else { continue }
            let drawnTip = try #require(tip, "the callout is drawn at \(ms) ms")
            worst = max(worst, Self.distance(spot, drawnTip))
            if let first { travelled = max(travelled, Self.distance(first, spot)) } else { first = spot }
        }
        // The spot really moved: the zoom carries it a long way.
        #expect(travelled > 60)
        #expect(worst < 0.5)
    }

    @Test func aPlainLabelLeftWhereItWasPutDoesNotFollow() throws {
        var (document, clip) = Self.document(zoomed: true)
        let idMade = document.addCallout(toClip: clip, atMS: 500, canvasPoint: CGPoint(x: 750, y: 200),
                                                  lengthMS: 7000)
        let id = try #require(idMade)
        document.setFootagePin(id, nil)
        var worst: CGFloat = 0
        for ms in stride(from: 1000, to: 7500, by: 33) {
            let (spot, tip) = Self.reading(document, clip: clip, callout: id, at: ms)
            guard let spot, let tip else { continue }
            worst = max(worst, Self.distance(spot, tip))
        }
        // The bar a pinned callout clears and a plain one fails.
        #expect(worst > 4)
    }

    @Test func aSpotZoomedOutOfViewTakesTheCalloutOffUntilItIsBack() throws {
        var (document, clip) = Self.document(zoomed: true)
        // Low on the left: out of a 2x zoom on the right.
        let idMade = document.addCallout(toClip: clip, atMS: 500, canvasPoint: CGPoint(x: 60, y: 450),
                                                  lengthMS: 7000)
        let id = try #require(idMade)
        #expect(Self.reading(document, clip: clip, callout: id, at: 600).tip != nil)
        #expect(document.drawn(atTimeMS: 3000).layer(id: id)?.isVisible == false)
        #expect(document.drawn(atTimeMS: 7200).layer(id: id)?.isVisible == true)
    }

    @Test func aClickRingAndACalloutOnTheSameSpotMeet() throws {
        var (document, clip) = Self.document(zoomed: true)
        let click = PointerClick(downMS: 3000, upMS: 3080, point: Self.spot, button: .left)
        document.setClickEffect(onClip: clip, recorded: [click]) { $0.isOn = true }
        let idMade = document.addCallout(toClip: clip, atMS: 2500, canvasPoint: CGPoint(x: 700, y: 200))
        let id = try #require(idMade)
        document.updateLayer(id: id) { $0.footagePin?.point = Self.spot }
        let drawn = document.drawn(atTimeMS: 3100)
        let ring = try #require(drawn.layers.first { $0.name.hasSuffix("click") })
        let tip = try #require(drawn.layer(id: id)?.pinTip)
        #expect(Self.distance(CGPoint(x: ring.frame.midX, y: ring.frame.midY), tip) < 0.5)
    }

    @Test func throughALiftTheTipFollowsTheLiftedPieceAndStandsAtItsDepth() throws {
        var (doc, clip, lens) = RegionLiftTests.document()
        let pieceIDMade = doc.liftOut(lensIDs: [lens]).first
        let pieceID = try #require(pieceIDMade)
        // A spot inside the lifted area (the recording fills the canvas 1:1).
        let idMade = doc.addCallout(toClip: clip, atMS: 1000, canvasPoint: CGPoint(x: 700, y: 420),
                                             lengthMS: 6000)
        let id = try #require(idMade)
        let movie = try #require(doc.layer(id: clip)?.movie)
        let spot = try #require(doc.layer(id: id)?.footagePin?.point)
        for ms in stride(from: 1000, to: 6900, by: 33) {
            let drawn = doc.drawn(atTimeMS: ms)
            let piece = try #require(drawn.layer(id: pieceID))
            let callout = try #require(drawn.layer(id: id))
            let host = piece.isVisible ? piece : try #require(drawn.layer(id: clip))
            let at = try #require(host.canvasPoint(ofClickAt: spot, movie: movie))
            #expect(Self.distance(callout.pinTip, at) < 0.5, "at \(ms) ms")
            #expect((callout.turn3D?.depth ?? 0) == (host.turn3D?.depth ?? 0), "at \(ms) ms")
        }
        // At the top of the lift the piece is grown and forward, and so is the
        // spot on it.
        let top = doc.drawn(atTimeMS: 4000)
        #expect((top.layer(id: id)?.turn3D?.depth ?? 0) > 0)
    }

    // MARK: - In and out

    @Test func itComesInAndGoesOutInAFifthOfASecondWithItsTipStill() throws {
        var (document, clip) = Self.document()
        let idMade = document.addCallout(toClip: clip, atMS: 1000, canvasPoint: CGPoint(x: 750, y: 200))
        let id = try #require(idMade)
        let fade = try #require(document.layer(id: id)?.pictureFade)
        #expect((150...300).contains(fade.inMS))
        #expect((150...300).contains(fade.outMS))
        var levels: [Double] = []
        for ms in stride(from: 1000, through: 1000 + fade.inMS, by: 11) {
            let callout = try #require(document.drawn(atTimeMS: ms).layer(id: id))
            levels.append(callout.style.opacity)
            // The pop is about the tip: the tip never leaves the spot.
            #expect(Self.distance(callout.pinTip, CGPoint(x: 750, y: 200)) < 0.5, "at \(ms) ms")
        }
        #expect(levels.first ?? 1 < 0.05)
        #expect(levels.last ?? 0 > 0.99)
        // Rising every step and never by most of the way at once: no step frame.
        for (a, b) in zip(levels, levels.dropFirst()) {
            #expect(b >= a - 1e-9)
            #expect(b - a < 0.5)
        }
        // It grows into place: smaller on the way in.
        let early = try #require(document.drawn(atTimeMS: 1040).layer(id: id)?.frame.width)
        let full = try #require(document.drawn(atTimeMS: 2000).layer(id: id)?.frame.width)
        #expect(early < full)
    }

    // MARK: - Kept

    @Test func thePinIsSavedAndCopied() throws {
        var (document, clip) = Self.document()
        let idMade = document.addCallout(toClip: clip, atMS: 1000, canvasPoint: CGPoint(x: 750, y: 200))
        let id = try #require(idMade)
        let callout = try #require(document.layer(id: id))
        let read = try JSONDecoder().decode(Layer.self, from: try JSONEncoder().encode(callout))
        #expect(read.footagePin == callout.footagePin)
        #expect(callout.duplicated().footagePin == callout.footagePin)
    }

    @Test func theRecordingPointIsTheClickMappingTurnedAround() throws {
        let (document, clip) = Self.document(zoomed: true)
        let shown = try #require(document.drawn(atTimeMS: 3000).layer(id: clip))
        for p in [CGPoint(x: 1500, y: 400), CGPoint(x: 1300, y: 300), CGPoint(x: 1700, y: 600)] {
            let canvas = try #require(shown.canvasPoint(ofClickAt: p, movie: Self.movie()))
            let back = try #require(shown.recordingPoint(ofCanvasPoint: canvas, movie: Self.movie()))
            #expect(Self.distance(back, p) < 0.01)
        }
    }
}

/// An agent reaches keycaps and callouts through set_clip (`AgentClipReach.swift`).
@Suite("Keycaps and callouts for an agent")
struct CalloutAgentTests {

    @Test func setClipPinsACalloutAndTurnsOnKeycaps() throws {
        var (document, clip) = CalloutTests.document()
        var call = AgentClipCall(layer: clip.uuidString)
        call.callout = AgentCallout(text: "Share", x: 0.75, y: 0.4, atMS: 1000)
        call.keycaps = true
        call.keycapLook = .light
        let strokes = [RecordedKeystroke(downMS: 2000, keys: ["⌘", "S"])]
        let result = document.agentSetClip(call, recorded: nil, keystrokes: strokes)
        #expect((try? result.get()) == clip)
        let callout = try #require(document.allLayers.first { $0.footagePin != nil })
        #expect(callout.footagePin?.point == CalloutTests.spot)
        let shown = try #require(document.layer(id: clip))
        let read = try #require(AgentDocumentRead.keycaps(of: shown))
        #expect(read.on && read.look == "light" && read.shortcuts == 1)
    }

    @Test func setClipSaysWhyItCannot() {
        var (document, clip) = CalloutTests.document()
        var call = AgentClipCall(layer: clip.uuidString)
        call.keycaps = true
        guard case .failure(let error) = document.agentSetClip(call, recorded: nil) else {
            Issue.record("keycaps on a recording with no shortcuts was taken")
            return
        }
        #expect(error.message.contains("Keep Shortcuts"))
        let request = AgentTools.clipReachRequest("set_clip", ["layer": .string(clip.uuidString),
                                                               "callout": .string("Hi")], document: nil)
        guard case .failure(let words) = request else {
            Issue.record("a callout with no spot was taken")
            return
        }
        #expect(words.message.contains("calloutX"))
    }
}

@Suite("A pinned callout's outline sits where it is drawn")
struct CalloutCanvasPoseTests {
    @Test func theCanvasPosesACalloutOnItsSpot() throws {
        var (document, clip) = CalloutTests.document(zoomed: true)
        let made = document.addCallout(toClip: clip, atMS: 500, canvasPoint: CGPoint(x: 750, y: 200), lengthMS: 7000)
        let id = try #require(made)
        for ms in [600, 3000, 5000] {
            let posed = try #require(document.posedForCanvas(atTimeMS: ms).layer(id: id))
            let drawn = try #require(document.drawn(atTimeMS: ms).layer(id: id))
            #expect(CalloutTests.distance(posed.pinTip, drawn.pinTip) < 0.5, "at \(ms) ms")
            // Slid, never resized.
            #expect(posed.frame.size == document.layer(id: id)?.frame.size)
        }
    }
}
