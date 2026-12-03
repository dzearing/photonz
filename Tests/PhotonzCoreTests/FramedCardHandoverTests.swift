import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// **The handover between two framed recordings** (task
/// `a-transition-between-framed-recordings-never-fla`): on a soft backdrop
/// the card is one card, so a transition from one framed clip to the next
/// never leaves a piece of the previous card standing behind the new one.
///
/// The fault it pins (the user, 2026-12-02, on the reel "Floating 3D at full
/// size"): two framed clips sit in the same box, so a dissolve took its
/// shortcut for two shots in one box and kept the outgoing card at full
/// strength under the incoming one. Floating 3D tilts each card on its own
/// keys, so the outgoing card's edges stood out past the incoming one for the
/// whole transition, then vanished in one frame when it ended.
@Suite("The handover between two framed recordings")
struct FramedCardHandoverTests {

    static let reel = MovieRef(pixelSize: CGSize(width: 3456, height: 2234), durationMS: 60_000)

    /// Two four second recordings butted on V1 at 4 s, as `new_video` lays
    /// them, the cut carrying `kind` (nil: a hard cut), every recording
    /// framed as `look`.
    static func edit(_ kind: ClipTransitionKind?, look: FramingLook = .floating,
                     clips count: Int = 2) throws -> (PhotonzDocument, [UUID]) {
        let box = CGRect(x: 125, y: 0, width: 1670, height: 1080)
        var document = PhotonzDocument.recording(reel, name: "One")
        document.canvasSize = CGSize(width: 1920, height: 1080)
        var ids = [document.layers[0].id]
        document.updateLayer(id: ids[0]) {
            $0.time = LayerTime(inMS: 0, outMS: 4000, sourceInMS: 5000, sourceLengthMS: 60_000)
            $0.frame = box
        }
        let v1 = try #require(document.timelineTracks.first { $0.name == "V1" }?.id)
        for index in 1..<count {
            var clip = Layer(name: "Clip \(index + 1)", content: .image(reel.frameRef(atSourceMS: 5000)), frame: box)
            clip.movie = reel
            clip.time = LayerTime(inMS: 0, outMS: 4000, sourceInMS: 5000, sourceLengthMS: 60_000)
            let landing = document.clipLanding(kind: .video, lengthMS: 4000, atMS: 4000 * index,
                                               over: .onto(v1), edit: .overwrite)
            let landed = document.land(clip, at: landing)
            ids.append(try #require(landed))
        }
        document.durationMS = 4000 * count
        if let kind {
            let set = document.setTransition(ClipTransition(kind: kind, lengthMS: 800),
                                             at: .edit(outgoing: ids[0], incoming: ids[1]))
            #expect(set)
        }
        document.frameRecordings(look)
        return (document, ids)
    }

    /// Every picture of a clip drawn at `ms`: the clips themselves, the
    /// transition's partner and cards, never the backdrop.
    static func cards(_ document: PhotonzDocument, atMS ms: Int) -> [Layer] {
        func flat(_ layer: Layer) -> [Layer] {
            guard layer.isVisible, layer.style.opacity > 0 else { return [] }
            if layer.movie == nil, layer.isGroup { return layer.children.flatMap(flat) }
            return layer.movie != nil || layer.imageRef != nil ? [layer] : []
        }
        return document.drawn(atTimeMS: ms).layers.filter { $0.backdrop == nil }.flatMap(flat)
    }

    /// Where every card on screen at `ms` lands on the canvas: the four
    /// corners of each clip picture drawn, turned and seen through the
    /// camera, the way the renderer and the click both place it.
    static func cardCorners(_ document: PhotonzDocument, atMS ms: Int) -> [[CGPoint]] {
        let projection = document.projection
        func walk(_ layer: Layer, offset: CGPoint) -> [[CGPoint]] {
            guard layer.isVisible, layer.style.opacity > 0 else { return [] }
            if layer.movie == nil, layer.isGroup {
                let inner = CGPoint(x: offset.x + layer.frame.minX, y: offset.y + layer.frame.minY)
                return layer.children.flatMap { walk($0, offset: inner) }
            }
            guard layer.movie != nil || layer.imageRef != nil else { return [] }
            // Blurred's soft copy fills the frame behind the card: backdrop.
            guard layer.frame.width < document.canvasSize.width else { return [] }
            let box = layer.frame.offsetBy(dx: offset.x, dy: offset.y)
            let move = layer.spaceAffine(offset: offset) ?? .identity
            return Space3D.quad(of: box, through: move, projection).map { [$0] } ?? []
        }
        return document.drawn(atTimeMS: ms).layers.filter { $0.backdrop == nil }
            .flatMap { walk($0, offset: .zero) }
    }

    /// The farthest any corner of `quad` sits from the matching corner of `other`.
    static func cornerGap(_ quad: [CGPoint], _ other: [CGPoint]) -> CGFloat {
        zip(quad, other).map { hypot($0.x - $1.x, $0.y - $1.y) }.max() ?? .infinity
    }

    /// **The measured bar**: over a second either side of the cut, at 30
    /// frames a second, how many card outlines are on screen at once that
    /// are not the same card (corners more than a point apart), and the
    /// biggest step any corner takes from one frame to the next. Printed so
    /// a run shows the numbers, before and after.
    @Test("Measured: one card outline per frame, corners moving a point or two a frame",
          arguments: FramingLook.allCases.flatMap { look in
              [ClipTransitionKind?.none, .dissolve, .blurThrough, .push, .wipe].map { (look, $0) }
          })
    func measuredBar(_ look: FramingLook, _ kind: ClipTransitionKind?) throws {
        let (document, _) = try Self.edit(kind, look: look)
        var mostOutlines = 0, steps: [(ms: Int, step: CGFloat)] = []
        var last: [[CGPoint]] = []
        for ms in stride(from: 3400, through: 4600, by: 33) {
            let quads = Self.cardCorners(document, atMS: ms)
            var distinct: [[CGPoint]] = []
            for quad in quads where !distinct.contains(where: { Self.cornerGap($0, quad) <= 1 }) {
                distinct.append(quad)
            }
            // A push slides two cards side by side, each one card.
            if kind != .push { mostOutlines = max(mostOutlines, distinct.count) }
            if !last.isEmpty {
                if kind == .push {
                    // A push slides its two cards across the frame on purpose:
                    // each card is matched with itself a frame ago (the
                    // outgoing one first, the incoming one second) and judged
                    // with its slide taken out.
                    let pairs: [([CGPoint], [CGPoint])] =
                        last.count == quads.count ? Array(zip(last, quads))
                        : last.count < quads.count ? [(last[0], quads[0])] : [(last[1], quads[0])]
                    steps.append((ms, pairs.map { Self.stepWithoutSlide($0, $1) }.max() ?? 0))
                } else {
                    steps.append((ms, distinct.map { quad in
                        last.map { Self.cornerGap($0, quad) }.min() ?? 0
                    }.max() ?? 0))
                }
            }
            last = kind == .push ? quads : distinct
        }
        // A jolt is a step bigger than the steps either side of it.
        var jolt: CGFloat = 0, joltAt = 0
        for index in steps.indices {
            let before = index > 0 ? steps[index - 1].step : steps[index].step
            let after = index + 1 < steps.count ? steps[index + 1].step : steps[index].step
            let over = steps[index].step - max(before, after)
            if over > jolt { jolt = over; joltAt = steps[index].ms }
        }
        let biggest = steps.map(\.step).max() ?? 0
        print("BAR \(look.rawValue) \(kind.map { "\($0)" } ?? "cut"): outlines \(mostOutlines), biggest corner step \(String(format: "%.1f", biggest)) pt, jolt \(String(format: "%.1f", jolt)) pt at \(joltAt) ms")
        #expect(mostOutlines <= 1, "\(look) \(String(describing: kind)): \(mostOutlines) card outlines at once")
        #expect(jolt < 2, "\(look) \(String(describing: kind)): a corner jumped \(jolt) pt more than the frames either side at \(joltAt) ms")
    }

    /// How far a card's corners moved from one frame to the next once the
    /// sideways slide they share is taken out.
    static func stepWithoutSlide(_ was: [CGPoint], _ now: [CGPoint]) -> CGFloat {
        let slide = zip(was, now).map { $1.x - $0.x }.reduce(0, +) / CGFloat(max(1, now.count))
        return cornerGap(was.map { CGPoint(x: $0.x + slide, y: $0.y) }, now)
    }

    static func biggestTurnStep(_ a: LayerTurn3D?, _ b: LayerTurn3D?) -> Double {
        let a = a ?? LayerTurn3D(), b = b ?? LayerTurn3D()
        return max(abs(a.rotationX - b.rotationX), abs(a.rotationY - b.rotationY))
    }

    @Test("Through a dissolve or blur through, every card on screen wears the same tilt and frame",
          arguments: [ClipTransitionKind.dissolve, .blurThrough, .wipe])
    func oneCardThroughTheTransition(_ kind: ClipTransitionKind) throws {
        let (document, _) = try Self.edit(kind)
        for ms in stride(from: 3500, through: 4500, by: 33) {
            let drawn = Self.cards(document, atMS: ms)
            #expect(!drawn.isEmpty, "nothing drawn at \(ms)")
            guard let first = drawn.first else { continue }
            for card in drawn.dropFirst() {
                #expect(card.turn3D == first.turn3D, "two tilts on screen at \(ms) ms: \(String(describing: first.turn3D)) and \(String(describing: card.turn3D))")
            }
        }
    }

    @Test("The card's tilt moves a little each frame across a cut and every transition, never a jump",
          arguments: [ClipTransitionKind?.none, .dissolve, .blurThrough, .push, .wipe])
    func noJolt(_ kind: ClipTransitionKind?) throws {
        let (document, _) = try Self.edit(kind)
        var last: [LayerTurn3D?]?
        for ms in stride(from: 3400, through: 4600, by: 33) {
            let turns = Self.cards(document, atMS: ms).map(\.turn3D)
            if let last {
                // Each card now is within a fraction of a degree of some card
                // a frame ago: the whole drift is six degrees over four
                // seconds, a fifth of a degree a frame at most.
                for turn in turns {
                    let nearest = last.map { Self.biggestTurnStep($0, turn) }.min() ?? .infinity
                    #expect(nearest < 0.5, "the card jumped \(nearest) degrees at \(ms) ms")
                }
            }
            last = turns
        }
    }

    @Test("The outgoing shot never stays whole under an incoming one turned differently")
    func noLeftoverUnderADifferentTurn() {
        let box = CGRect(x: 100, y: 100, width: 800, height: 500)
        var out = Layer(name: "out", content: .image(Self.reel.frameRef(atSourceMS: 0)), frame: box)
        out.turn3D = LayerTurn3D(rotationX: 8, rotationY: -4)
        var into = Layer(name: "into", content: .image(Self.reel.frameRef(atSourceMS: 0)), frame: box)
        into.turn3D = LayerTurn3D(rotationX: 4, rotationY: -10)
        let drawn = Layer.crossFaded(out, into: into, progress: 0.75)
        let outgoing = drawn.first { $0.id == out.id }
        // Fading as the incoming one comes up, rather than whole until it goes.
        #expect(outgoing.map { $0.style.opacity < 0.5 } ?? true)
    }

    @Test("Consecutive Floating 3D clips drift back and forth, so a hard cut meets at the same tilt")
    func driftPingPongs() throws {
        let (document, ids) = try Self.edit(nil, clips: 3)
        for (index, cut) in [4000, 8000].enumerated() {
            let before = try #require(document.drawn(atTimeMS: cut - 1).layers.first { $0.id == ids[index] }?.turn3D)
            let after = try #require(document.drawn(atTimeMS: cut).layers.first { $0.id == ids[index + 1] }?.turn3D)
            #expect(Self.biggestTurnStep(before, after) < 0.1, "cut at \(cut): \(before) then \(after)")
        }
        // Still a drift of a few degrees over each clip, both ways.
        let start = try #require(document.drawn(atTimeMS: 4000).layers.first { $0.id == ids[1] }?.turn3D)
        let end = try #require(document.drawn(atTimeMS: 7999).layers.first { $0.id == ids[1] }?.turn3D)
        #expect(abs(start.rotationY - end.rotationY) >= 4)
    }
}
