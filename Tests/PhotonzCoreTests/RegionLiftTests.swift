import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// Lift Out: a spotlight's area of a recording floats forward off it
/// (`RegionLift.swift`).
@Suite("Lift Out")
struct RegionLiftTests {

    static let canvas = CGSize(width: 1920, height: 1080)

    /// A ten second recording filling a 1080p canvas, with a spotlight over
    /// `box` from `from` to `to` seconds.
    static func document(box: CGRect = CGRect(x: 400, y: 300, width: 600, height: 240),
                         from: Double = 2, to: Double = 6, cut: Bool = false,
                         radius: CGFloat = 18) -> (PhotonzDocument, clip: UUID, lens: UUID) {
        var doc = PhotonzDocument.recording(
            MovieRef(pixelSize: canvas, durationMS: 10_000, hasSound: true), name: "Take")
        let clip = doc.layers[0].id
        if cut {
            // Cut at 1 s and 3 s, the middle piece at double speed: the piece
            // has to read the same frames through a cut and a retime.
            doc.updateLayer(id: clip) { layer in
                guard var pieces = layer.clipPieces else { return }
                _ = pieces.split(atMS: 1000)
                _ = pieces.split(atMS: 3000)
                _ = pieces.setSpeed(ofPiece: 1, percent: 200)
                layer.setClipPieces(pieces)
            }
        }
        var style = LensBuilder.defaultStyle
        style.cornerRadius = radius
        guard var lens = LensBuilder.layer(from: box.origin, to: CGPoint(x: box.maxX, y: box.maxY), canvas: canvas,
                                           adjustment: .spotlight, style: style) else {
            Issue.record("no spotlight")
            return (doc, clip, UUID())
        }
        lens.time = LayerTime(inMS: Int(from * 1000), outMS: Int(to * 1000))
        doc.layers.append(lens)
        return (doc, clip, lens.id)
    }

    static func number(_ doc: PhotonzDocument, _ id: UUID, _ property: MotionProperty, _ ms: Int) -> Double? {
        guard case let .number(value)? = doc.keyedValue(layerID: id, .motion(property), atDocumentTimeMS: ms) else {
            return nil
        }
        return value
    }

    @Test func aSpotlightLiftsThePieceOfTheRecordingUnderIt() throws {
        var (doc, clip, lens) = Self.document()
        #expect(doc.canLiftOut(lensIDs: [lens]))
        let lifted = doc.liftOut(lensIDs: [lens], holeHexes: [lens: "#334455"])
        let pieceID = try #require(lifted.first)
        let piece = try #require(doc.layer(id: pieceID))
        let source = try #require(doc.layer(id: clip))

        // Its own layer, on the spot it came from, with the spotlight's corners.
        #expect(piece.frame == CGRect(x: 400, y: 300, width: 600, height: 240))
        #expect(piece.crop == CGRect(x: 400, y: 300, width: 600, height: 240))
        #expect(piece.style.cornerRadius == 18)
        #expect(piece.movie == source.movie)
        // Silent, so the sound is not doubled, and nothing of the recording's
        // pointer or clicks comes along.
        #expect(piece.isAudible == false)
        #expect(piece.pointer == nil && piece.clickEffect == nil)
        // Only over the spotlight's stretch.
        #expect(piece.time?.inMS == 2000 && piece.time?.outMS == 6000)
    }

    @Test func theLiftedPieceShowsTheSameFrameAsTheRecordingAtEveryMoment() throws {
        for cut in [false, true] {
            var (doc, clip, lens) = Self.document(from: 0.5, to: 5, cut: cut)
            let pieceID = try #require(doc.liftOut(lensIDs: [lens]).first)
            let piece = try #require(doc.layer(id: pieceID))
            let source = try #require(doc.layer(id: clip))
            for ms in stride(from: 500, to: 5000, by: 33) {
                #expect(piece.movieFrameSourceMS(atTimeMS: ms) == source.movieFrameSourceMS(atTimeMS: ms),
                        "at \(ms) ms, cut \(cut)")
            }
        }
    }

    @Test func theHoleSitsUnderTheSpotlightAndThePieceOverIt() throws {
        var (doc, clip, lens) = Self.document()
        let pieceID = try #require(doc.liftOut(lensIDs: [lens], holeHexes: [lens: "#334455"]).first)
        let order = doc.layers.map(\.id)
        let hole = try #require(doc.layers.first { $0.name.hasPrefix("Behind") })
        let at = { (id: UUID) in order.firstIndex(of: id) ?? -1 }
        #expect(at(clip) < at(hole.id))
        #expect(at(hole.id) < at(lens))
        #expect(at(lens) < at(pieceID))
        // The hole is the colour round the spot, the spotlight's shape, as
        // long as the spotlight.
        #expect(hole.frame == CGRect(x: 400, y: 300, width: 600, height: 240))
        #expect(hole.annotation?.fill?.hex == "#334455")
        #expect(hole.annotation?.cornerRadii == CornerRadii(18))
        #expect(hole.time?.inMS == 2000 && hole.time?.outMS == 6000)
        // Each on a track of its own, in the same order top to bottom.
        let tracks = doc.timelineTracks.map(\.id)
        let row = { (id: UUID) in doc.trackID(ofClip: id).flatMap { tracks.firstIndex(of: $0) } ?? -1 }
        #expect(row(pieceID) < row(lens))
        #expect(row(lens) < row(hole.id))
        #expect(row(hole.id) < row(clip))
    }

    @Test func onAVideoWithTracksThePieceAndHoleTakeTracksEitherSideOfTheSpotlight() throws {
        // As the app adds a spotlight: tracks already written down, the
        // spotlight added the way a drawn layer is.
        var doc = PhotonzDocument.recording(MovieRef(pixelSize: Self.canvas, durationMS: 10_000), name: "Take")
        let clip = doc.layers[0].id
        doc.materializeTracks()
        var lens = try #require(LensBuilder.layer(from: CGPoint(x: 400, y: 300), to: CGPoint(x: 1000, y: 540),
                                                  canvas: Self.canvas, adjustment: .spotlight))
        lens.time = LayerTime(inMS: 1000, outMS: 4000)
        doc.addLayerDrawn(lens, atTimeMS: 1000)
        let pieceID = try #require(doc.liftOut(lensIDs: [lens.id]).first)
        let hole = try #require(doc.layers.first { $0.name.hasPrefix("Behind") })
        let tracks = doc.timelineTracks
        let row = { (id: UUID) in doc.trackID(ofClip: id).flatMap { t in tracks.firstIndex { $0.id == t } } ?? -1 }
        let named = tracks.map(\.name)
        #expect(row(pieceID) == 0, "\(named)")
        #expect(row(lens.id) == 1, "\(named)")
        #expect(row(hole.id) == 2, "\(named)")
        #expect(row(clip) == 3, "\(named)")
        // No empty track left behind.
        #expect(tracks.filter { $0.kind == .video }.allSatisfy { !doc.clipIDs(onTrack: $0.id).isEmpty }, "\(named)")
    }

    @Test func thePieceSpringsUpHoldsAndSettlesBackWithoutDippingUnderTheSurface() throws {
        var (doc, _, lens) = Self.document()
        let pieceID = try #require(doc.liftOut(lensIDs: [lens]).first)
        #expect(Self.number(doc, pieceID, .scale, 2000) == 100)
        #expect(Self.number(doc, pieceID, .scale, 4000) == RegionLift.scalePercent)
        #expect(Self.number(doc, pieceID, .scale, 5999).map { $0 < 100.5 } == true)
        #expect((Self.number(doc, pieceID, .depth, 4000) ?? 0) > 0)
        #expect((Self.number(doc, pieceID, .shadowOpacity, 4000) ?? 0) == RegionLift.shadowPercent)
        #expect((Self.number(doc, pieceID, .glowOpacity, 4000) ?? 0) == RegionLift.glowPercent)
        // A landing piece never goes under the surface it lands on, at any
        // moment: a few points under it and it sorts behind and blinks out.
        for ms in stride(from: 2000, through: 6000, by: 10) {
            #expect((Self.number(doc, pieceID, .depth, ms) ?? 0) >= 0, "at \(ms) ms")
        }
    }

    @Test func aPieceComesUpOverItsOwnSpotWhereverItIsInTheFrame() throws {
        // A box in the top right corner, far from the middle the camera looks
        // at: at its height its middle is seen where it was at rest.
        var (doc, _, lens) = Self.document(box: CGRect(x: 1500, y: 40, width: 380, height: 300))
        let pieceID = try #require(doc.liftOut(lensIDs: [lens]).first)
        let projection = Projection3D(camera: doc.camera, canvas: Self.canvas)
        #expect(projection.hasPerspective)
        let depth = try #require(Self.number(doc, pieceID, .depth, 4000))
        guard case let .point(origin)? = doc.keyedValue(layerID: pieceID, .motion(.position), atDocumentTimeMS: 4000) else {
            Issue.record("the piece's position is not keyed"); return
        }
        let seen = try #require(projection.project(Point3D(x: Double(origin.x) + 190, y: Double(origin.y) + 150, z: depth)))
        let rest = try #require(projection.project(Point3D(x: 1690, y: 190, z: 0)))
        #expect(abs(seen.x - rest.x) < 0.5 && abs(seen.y - rest.y) < 0.5, "\(seen) against \(rest)")
        // ...and lands exactly back on it.
        guard case let .point(landed)? = doc.keyedValue(layerID: pieceID, .motion(.position), atDocumentTimeMS: 5999),
              let piece = doc.layer(id: pieceID) else { return }
        #expect(abs(landed.x - 1500) < 1 && abs(landed.y - 40) < 1)
        #expect(piece.frame.origin == CGPoint(x: 1500, y: 40))
    }

    @Test func theRestDimsAsThePieceComesUp() throws {
        var (doc, _, lens) = Self.document()
        _ = doc.liftOut(lensIDs: [lens])
        #expect(Self.number(doc, lens, .opacity, 2000) == 0)
        #expect(Self.number(doc, lens, .opacity, 4000) == 100)
        #expect(Self.number(doc, lens, .opacity, 5999).map { $0 < 5 } == true)
    }

    @Test func liftOutSaysWhyItCannot() {
        // Not a spotlight.
        var (doc, _, lens) = Self.document()
        doc.updateLayer(id: lens) { $0.content = .lens(LensContent(adjustment: .blur)) }
        #expect(doc.liftOutRefusal(lensIDs: [lens])?.contains("spotlight") == true)

        // A recording that moves on keys of its own would leave the piece behind.
        var (moving, clip, spot) = Self.document()
        _ = moving.agentSetKeys(AgentSetKeys(layer: clip.uuidString, property: .scale, keys: [
            AgentKey(atMS: 0, value: .number(100)), AgentKey(atMS: 3000, value: .number(150)),
        ]))
        #expect(moving.liftOutRefusal(lensIDs: [spot])?.contains("moves") == true)
        #expect(moving.liftOut(lensIDs: [spot]).isEmpty)

        // A recording framed as a card is drawn smaller than its layer, so a
        // piece cut by the layer's box would not be the part under the box.
        var framed = Self.document()
        framed.0.frameRecordings(.cleanLight, clips: [framed.clip])
        #expect(framed.0.liftOutRefusal(lensIDs: [framed.lens])?.contains("frame of its own") == true)

        // Nothing under it.
        var (empty, _, far) = Self.document()
        empty.layers.removeFirst()
        #expect(empty.liftOutRefusal(lensIDs: [far]) != nil)

        // Too many at once.
        #expect(doc.liftOutRefusal(lensIDs: Array(repeating: lens, count: 6)) != nil)
    }

    @Test func theHoleTakesTheColourOfTheSurfaceRoundTheSpot() {
        // A 40 by 30 grey page with a blue card from (10, 10) to (30, 20) and
        // a red label touching the card's top edge: the hole is the page's
        // grey, not the card's blue and not the label's red.
        let width = 40, height = 30
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        func paint(_ x: Int, _ y: Int, _ rgb: (UInt8, UInt8, UInt8)) {
            let at = (y * width + x) * 4
            rgba[at] = rgb.0; rgba[at + 1] = rgb.1; rgba[at + 2] = rgb.2; rgba[at + 3] = 255
        }
        for y in 0..<height { for x in 0..<width { paint(x, y, (0x30, 0x30, 0x30)) } }
        for y in 10..<20 { for x in 10..<30 { paint(x, y, (0x20, 0x60, 0xF0)) } }
        for y in 3..<10 { for x in 12..<18 { paint(x, y, (0xF0, 0x10, 0x10)) } }
        // The card's own light rim, just outside the box drawn round it.
        for x in 8..<32 { paint(x, 9, (0x90, 0x90, 0x90)); paint(x, 20, (0x90, 0x90, 0x90)) }
        for y in 9..<21 { paint(9, y, (0x90, 0x90, 0x90)); paint(30, y, (0x90, 0x90, 0x90)) }
        #expect(RegionLift.surroundingHex(rgba: rgba, width: width, height: height,
                                          region: CGRect(x: 10, y: 10, width: 20, height: 10)) == "#303030")
        // A spot off the picture has nothing round it to read.
        #expect(RegionLift.surroundingHex(rgba: rgba, width: width, height: height,
                                          region: CGRect(x: 100, y: 100, width: 5, height: 5)) == nil)
    }

    @Test func severalSpotlightsLiftAsAnExplodedView() throws {
        var (doc, _, first) = Self.document(box: CGRect(x: 100, y: 100, width: 400, height: 200))
        var ids = [first]
        for (index, box) in [CGRect(x: 700, y: 400, width: 400, height: 200),
                             CGRect(x: 1300, y: 700, width: 400, height: 200)].enumerated() {
            var lens = try #require(LensBuilder.layer(from: box.origin, to: CGPoint(x: box.maxX, y: box.maxY),
                                                      canvas: Self.canvas, adjustment: .spotlight))
            lens.name = "Spot \(index + 2)"
            lens.time = LayerTime(inMS: 2000, outMS: 6000)
            doc.layers.append(lens)
            ids.append(lens.id)
        }
        let dim = Double(try #require(doc.layer(id: first)?.lens).spotlightDim)
        let pieces = doc.liftOut(lensIDs: ids)
        #expect(pieces.count == 3)
        // Each stands at its own depth.
        let depths = pieces.map { Self.number(doc, $0, .depth, 4000) ?? 0 }
        #expect(depths[0] < depths[1] && depths[1] < depths[2])
        // Together the spotlights dim the rest as much as the first did alone.
        let left = ids.compactMap { doc.layer(id: $0)?.lens }.reduce(1.0) { $0 * (1 - Double($1.spotlightDim)) }
        #expect(abs(left - (1 - dim)) < 0.01)
        // The camera sways slowly round the set, a few degrees each way, and
        // is back where it started once the pieces have landed.
        let swing = { (ms: Int) in doc.cameraValue(.cameraSwing, atDocumentTimeMS: ms) ?? 0 }
        #expect(abs(swing(3333) - swing(2000)) > 3)
        #expect(abs(swing(4666) - swing(2000)) > 3)
        #expect(stride(from: 2000, through: 6000, by: 50).allSatisfy { abs(swing($0)) <= RegionLift.swayDegrees + 0.01 })
        #expect(abs(swing(6000) - swing(2000)) < 0.01)
    }
}
