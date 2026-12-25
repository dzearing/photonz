import CoreGraphics
import Foundation

// MARK: - The craft floors only the document can show
//
// `queue/reel-lessons.md` lists the defects no finished reel has. A picture of
// the export shows most of them (`Scripts/reel-floors.mjs`); these three need
// to know where each face, floor and pane is, which only the document does,
// so watch_video reads them here:
//
//   1  words on an object stay on it: words laid OVER a pane rather than put
//      ON its face stand apart from it in depth, and slide off it as the
//      camera or the pane moves (the user: "why is the text off the glass").
//   2  things on a floor stand on it: a piece standing still with its foot
//      under the floor line is cut off by it (the user: "it seems like the
//      screenshot is sunken into the floor"). A piece rising out of the
//      floor, or sinking into it, is moving on purpose and is not named.
//      A 3D model leaning against the floor it stands on, or hanging a
//      little over it, is named too (the user, of a car whose own tip had
//      been keyed to look from higher: "its wheels are not cemented on the
//      ground").
//   5  glass reads as an object: a pane that leaves what is behind it as it
//      was, no brighter, no darker and no softer, reads as nothing (the
//      user: "the glass surfaces are hard to understand because they are
//      clear").

public enum StageFloors {

    // MARK: 1. Words on an object stay on it

    public struct WordsOffAFace: Hashable, Sendable {
        public var words: UUID
        public var wordsName: String
        public var solid: UUID
        public var solidName: String
        /// The first moment both are on screen.
        public var atMS: Int
    }

    /// The most of a line's box that may hang off the solid's box for the
    /// line to count as lying over it.
    static let overShare: CGFloat = 0.6

    /// Every line of words drawn over a solid (above it in the stack, its
    /// box mostly inside the solid's, on screen with it) that is not put on
    /// one of its faces, where the two stand apart in depth: under a real
    /// light (the words stand as their own card) or at another depth or turn.
    public static func wordsOffTheirFace(in document: PhotonzDocument) -> [WordsOffAFace] {
        let real = document.light?.real != nil
        let order = document.drawingOrder.filter(\.isVisible)
        var found: [WordsOffAFace] = []
        for (i, solid) in order.enumerated() where solid.model != nil {
            for words in order.dropFirst(i + 1) {
                guard case .text(let text) = words.content,
                      !text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      !document.isOnAFace(words.id) else { continue }
                let box = words.frame.standardized
                let inside = box.intersection(solid.frame.standardized)
                guard !inside.isNull, box.width * box.height > 0,
                      inside.width * inside.height >= box.width * box.height * overShare else { continue }
                guard let atMS = together(solid, words, in: document) else { continue }
                let apart = real || (solid.turn3D ?? LayerTurn3D()) != (words.turn3D ?? LayerTurn3D())
                guard apart else { continue }
                found.append(WordsOffAFace(words: words.id, wordsName: words.name, solid: solid.id,
                                           solidName: solid.name, atMS: atMS))
            }
        }
        return found
    }

    /// The first moment two layers are on screen together, nil for never.
    static func together(_ a: Layer, _ b: Layer, in document: PhotonzDocument) -> Int? {
        let end = max(document.documentDurationMS, 1)
        let aIn = a.time?.inMS ?? 0, aOut = a.time?.outMS ?? end
        let bIn = b.time?.inMS ?? 0, bOut = b.time?.outMS ?? end
        let from = max(aIn, bIn), to = min(aOut, bOut)
        return to > from ? from : nil
    }

    // MARK: 2. Things on a floor stand on it

    public struct BelowTheFloor: Hashable, Sendable {
        public var layer: UUID
        public var name: String
        /// The stretch it stands still under the floor line, on the
        /// document's clock (the first and last moments read so).
        public var fromMS: Int
        public var toMS: Int
        /// The most of its height under the floor line.
        public var shareBelow: Double
    }

    /// How far under the floor's top a foot may stand before it reads as cut
    /// off, in metres: a hair, so a piece resting on the floor never counts.
    static let sunkTolerance = 0.004
    /// How far apart two readings of a piece are, to tell whether it moves.
    static let stillStepMS = 60

    /// Every piece of a lit room with a floor that stands still cut by the
    /// floor line, part under it and part above, read at `timesMS`; one finding per piece,
    /// its longest stretch.
    public static func belowTheFloor(in document: PhotonzDocument, timesMS: [Int]) -> [BelowTheFloor] {
        RoomyStack.run(for: document) {
            belowTheFloorWithRoom(in: document, timesMS: timesMS)
        }
    }

    /// `belowTheFloor`, once it has room for the document's groups (`RoomyStack`).
    private static func belowTheFloorWithRoom(in document: PhotonzDocument, timesMS: [Int]) -> [BelowTheFloor] {
        guard document.light?.real != nil, document.light?.floor != nil else { return [] }
        var stretches: [UUID: [(ms: Int, share: Double)]] = [:]
        var names: [UUID: String] = [:]
        for ms in timesMS {
            guard let now = feet(document, atMS: ms) else { continue }
            let before = feet(document, atMS: max(0, ms - stillStepMS))
            let after = feet(document, atMS: ms + stillStepMS)
            for (id, foot) in now.feet {
                let below = now.floorTop - foot.low
                // Wholly under the floor it is hidden, waiting to rise, not
                // cut off.
                guard below > sunkTolerance, foot.high > now.floorTop + sunkTolerance else { continue }
                let moving = [before, after].contains { other in
                    guard let was = other?.feet[id] else { return false }
                    return abs(was.low - foot.low) > 0.001
                }
                guard !moving else { continue }
                stretches[id, default: []].append((ms, min(below / max(foot.high - foot.low, 1e-6), 1)))
                names[id] = foot.name
            }
        }
        let step = zip(timesMS, timesMS.dropFirst()).map { $1 - $0 }.max() ?? 0
        return stretches.compactMap { id, readings -> BelowTheFloor? in
            guard let run = longestRun(readings.map { ($0.ms, $0.share) }, step: step),
                  let first = run.first, let last = run.last else { return nil }
            return BelowTheFloor(layer: id, name: names[id] ?? "", fromMS: first.ms, toMS: last.ms,
                                 shareBelow: run.map(\.by).max() ?? 0)
        }.sorted { $0.fromMS < $1.fromMS }
    }

    // MARK: 2, a model that leans on its floor or hangs over it

    public struct OffTheFloor: Hashable, Sendable {
        public enum Fault: Hashable, Sendable {
            /// It leans against the floor by up to this many degrees.
            case leans(Double)
            /// Its foot hangs over the floor by up to this share of its height.
            case hangs(Double)
        }
        public var layer: UUID
        public var name: String
        public var fromMS: Int
        public var toMS: Int
        public var fault: Fault
    }

    /// How far from level a model on a floor may stand, in degrees.
    public static let levelTolerance = 0.2
    /// How far over the floor, as a share of its height, a model still reads
    /// as meant to stand on it. Higher, it is floating on purpose.
    static let hangingReach = 0.4

    /// Every 3D model (one modelled here or brought in, its size in `sizes`)
    /// that leans against the floor it stands on, or stands still a little
    /// over it with nothing under it, read at `timesMS`; one finding per
    /// model and fault, over its longest stretch.
    public static func offTheFloor(in document: PhotonzDocument, timesMS: [Int],
                                   sizes: [UUID: Vec3]) -> [OffTheFloor] {
        RoomyStack.run(for: document) {
            offTheFloorWithRoom(in: document, timesMS: timesMS, sizes: sizes)
        }
    }

    /// `offTheFloor`, once it has room for the document's groups (`RoomyStack`).
    private static func offTheFloorWithRoom(in document: PhotonzDocument, timesMS: [Int], sizes: [UUID: Vec3]) -> [OffTheFloor] {
        guard document.light?.real != nil, document.light?.floor != nil, !sizes.isEmpty else { return [] }
        struct Stood { var name: String; var low: Double; var high: Double; var lean: Double; var held: Bool }
        func stood(_ ms: Int) -> (top: Double, models: [UUID: Stood])? {
            let shown = document.drawn(atTimeMS: ms)
            guard let room = litRoom(of: shown, sizes: sizes), let top = floorTop(of: room.scene) else { return nil }
            var models: [UUID: Stood] = [:]
            let boxes = room.scene.solids.filter { UUID(uuidString: $0.name) != nil }.map { ($0.name, LitStage.corners(of: $0)) }
            for solid in room.scene.solids {
                guard let id = UUID(uuidString: solid.name), sizes[id] != nil, let layer = shown.layer(id: id),
                      let model = layer.model, model.primitive == nil,
                      let box = boxes.first(where: { $0.0 == solid.name })?.1,
                      let low = box.map(\.y).min(), let high = box.map(\.y).max() else { continue }
                let up = solid.rotationRows.1.y
                let lean = acos(min(max(up, -1), 1)) * 180 / .pi
                // Something else under it holds it up: a plinth, a table.
                let held = boxes.contains { name, other in
                    guard name != solid.name, let x0 = other.map(\.x).min(), let x1 = other.map(\.x).max(),
                          let z0 = other.map(\.z).min(), let z1 = other.map(\.z).max(),
                          let y1 = other.map(\.y).max() else { return false }
                    return solid.position.x >= x0 && solid.position.x <= x1 && solid.position.z >= z0
                        && solid.position.z <= z1 && abs(y1 - low) < (high - low) * 0.1
                }
                models[id] = Stood(name: layer.name, low: low, high: high, lean: lean, held: held)
            }
            return (top, models)
        }
        var leans: [UUID: [(ms: Int, by: Double)]] = [:], hangs: [UUID: [(ms: Int, by: Double)]] = [:]
        var names: [UUID: String] = [:]
        for ms in timesMS {
            guard let now = stood(ms) else { continue }
            var before: [UUID: Stood]?
            for (id, model) in now.models {
                let height = max(model.high - model.low, 1e-6), gap = model.low - now.top
                guard !model.held, gap < height * hangingReach, model.high > now.top else { continue }
                names[id] = model.name
                if model.lean > levelTolerance { leans[id, default: []].append((ms, model.lean)) }
                guard gap > sunkTolerance else { continue }
                // Coming down onto the floor, or lifting off it, is a move.
                if before == nil { before = stood(max(0, ms - stillStepMS))?.models ?? [:] }
                if let was = before?[id], abs(was.low - model.low) > 0.001 { continue }
                hangs[id, default: []].append((ms, gap / height))
            }
        }
        let step = zip(timesMS, timesMS.dropFirst()).map { $1 - $0 }.max() ?? 0
        func longest(_ found: [UUID: [(ms: Int, by: Double)]], _ fault: (Double) -> OffTheFloor.Fault) -> [OffTheFloor] {
            found.compactMap { id, readings in
                guard let run = longestRun(readings, step: step), let first = run.first, let last = run.last
                else { return nil }
                return OffTheFloor(layer: id, name: names[id] ?? "", fromMS: first.ms, toMS: last.ms,
                                   fault: fault(run.map(\.by).max() ?? 0))
            }
        }
        // One that leans hangs by its lean alone: named once, for the lean.
        return (longest(leans) { .leans($0) } + longest(hangs.filter { leans[$0.key] == nil }) { .hangs($0) })
            .sorted { $0.fromMS < $1.fromMS }
    }

    /// The longest run of readings next to each other.
    private static func longestRun(_ readings: [(ms: Int, by: Double)], step: Int) -> [(ms: Int, by: Double)]? {
        var runs: [[(ms: Int, by: Double)]] = []
        for reading in readings {
            if let last = runs.last?.last, reading.ms - last.ms <= step { runs[runs.count - 1].append(reading) }
            else { runs.append([reading]) }
        }
        return runs.max { $0.count < $1.count }
    }

    struct Feet {
        var floorTop: Double
        var feet: [UUID: (name: String, low: Double, high: Double)]
    }

    /// Where each piece's lowest and highest points stand in the lit room
    /// at `ms`, and the floor's top.
    static func feet(_ document: PhotonzDocument, atMS ms: Int) -> Feet? {
        let shown = document.drawn(atTimeMS: ms)
        guard let room = litRoom(of: shown),
              let floor = room.scene.solids.first(where: { $0.name == LitStage.floorName }) else { return nil }
        var feet: [UUID: (String, Double, Double)] = [:]
        let solids = Dictionary(room.pieces.compactMap { piece in piece.solid.map { (piece.name, $0) } },
                                uniquingKeysWith: { a, _ in a })
        for solid in room.scene.solids {
            guard let id = UUID(uuidString: solid.name), let layer = shown.layer(id: id) else { continue }
            // A model brought from a file stands by its mesh, which the
            // document does not hold: its box here is not where it stands.
            if layer.model != nil, layer.model?.primitive == nil { continue }
            let primitive = layer.model?.primitive
            let points = primitive.map { LitRest.points(of: solid, .primitive($0)) } ?? []
            // Words stand on their baseline: the room under it is empty.
            let low = points.map(\.y).min() ?? LitStage.foot(of: solid, as: solids[solid.name])
            let high = points.map(\.y).max() ?? (2 * solid.position.y - LitStage.lowest(of: solid))
            feet[id] = (layer.name, low, high)
        }
        return Feet(floorTop: LitStage.floorTop(floor), feet: feet)
    }

    /// The share of the frame a layer covers to be the set (the back wall)
    /// rather than a piece: as the real-light renderer reads it
    /// (`LightShafts.setShare`).
    static let setShare: CGFloat = 0.96

    /// The lit room as the real-light renderer stands a moment of the
    /// document, without its pictures: every piece named by its layer's id.
    /// Cards stand on their own frames (the renderer's are cut to their
    /// drawn picture, a few points bigger), solids made from numbers on
    /// their real shapes. Nil without a real light. A 3D model stands as its
    /// own shape where `sizes` has its size (`DocumentRenderer.modelSizes`),
    /// as a card where it does not.
    public static func litRoom(of shown: PhotonzDocument, sizes: [UUID: Vec3] = [:]) -> (scene: LitScene, pieces: [LitStagePiece])? {
        guard let light = shown.light, light.real != nil else { return nil }
        let canvas = shown.canvasSize
        let whole = CGRect(origin: .zero, size: canvas)
        let order = shown.drawingOrder.filter { layer in
            if case .sound = layer.content { return false }
            return layer.isVisible
        }
        var setCount = 0
        for layer in order {
            // A 3D model is never the set, however big it is made.
            guard layer.model == nil else { break }
            let box = layer.frame.intersection(whole)
            guard !box.isNull, box.width * box.height >= whole.width * whole.height * setShare else { break }
            setCount += 1
        }
        func solid(_ layer: Layer) -> LitStageSolid? {
            guard let model = layer.model else { return layer.extrudedStageSolid() }
            let extent: Vec3
            if let size = sizes[layer.id] {
                extent = size
            } else if let primitive = model.primitive {
                let e = primitive.mesh(detail: .coarse).extent
                extent = Vec3(Double(e.x), Double(e.y), Double(e.z))
            } else {
                return nil
            }
            let pose = layer.modelPose
            return LitStageSolid(mesh: layer.id.uuidString, extent: extent, tip: pose.rotationX, swing: pose.rotationY,
                                 roll: layer.flatTurnDegrees,
                                 primitive: model.primitive, turns: layer.turnsItPassesThrough)
        }
        var pieces: [LitStagePiece] = []
        for top in order.dropFirst(setCount) {
            for member in PhotonzDocument.litMembers(of: top, canvas: canvas) {
                let layer = member.layer
                guard layer.isVisible else { continue }
                if case .sound = layer.content { continue }
                let moves = top.keysCarryItAbout || layer.keysCarryItAbout
                pieces.append(LitStagePiece(name: layer.id.uuidString, frame: layer.frame,
                                            lift: layer.turn3D?.depth ?? 0, solid: solid(layer),
                                            foot: layer.frame.maxY, top: layer.frame.minY, moves: moves,
                                            carried: member.carried,
                                            hold: member.carried.isEmpty ? layer.floorHold : .asLaid,
                                            reads: layer.readsAsWords))
            }
        }
        var floorPieces: [LitStagePiece]?
        if light.floor != nil {
            floorPieces = shown.layers.flatMap { PhotonzDocument.litMembers(of: $0, canvas: canvas) }
                .compactMap { member -> LitStagePiece? in
                    let layer = member.layer
                    if case .sound = layer.content { return nil }
                    if !layer.isVisible, shown.isOnAFace(layer.id) { return nil }
                    let box = layer.frame.intersection(whole)
                    guard !box.isNull, member.carried.isEmpty && layer.model == nil
                            ? box.width * box.height < whole.width * whole.height * setShare : true
                    else { return nil }
                    let frame = member.carried.isEmpty ? layer.restingFrame : layer.frame
                    return LitStagePiece(name: "", frame: frame, lift: layer.turn3D?.depth ?? 0, solid: solid(layer),
                                         moves: layer.keysCarryItAbout, carried: member.carried)
                }
        }
        let scene = LitStage.scene(canvas: canvas, light: light, setPicture: "set", pieces: pieces,
                                   seconds: Double(light.clockMS) / 1000, view: shown.camera,
                                   floorPieces: floorPieces)
        return (scene, pieces)
    }

    // MARK: 5. Glass reads as an object

    public struct GlassRead: Hashable, Sendable, CustomStringConvertible {
        /// The pane's area drawn with it against without it: its mean level
        /// (plus a little, so black on black reads 1).
        public var brightness: Double
        /// How much fine detail there is through it: the mean step between
        /// neighbouring pixels with it against without it.
        public var detail: Double
        /// The mean change of a pixel, in levels of 255.
        public var change: Double
        /// How much of what is behind still shows through as it was: the
        /// correlation of the steps between neighbouring pixels with it and
        /// without it, 1 for glass that changes nothing.
        public var through: Double = 1
        /// How much there is behind to see: the root mean step between
        /// neighbouring pixels without it, in levels.
        public var behind: Double = 0

        public init(brightness: Double, detail: Double, change: Double, through: Double = 1, behind: Double = 0) {
            self.brightness = brightness
            self.detail = detail
            self.change = change
            self.through = through
            self.behind = behind
        }

        /// It reads as an object: it brightens or darkens what is behind it
        /// by nearly a third, something is drawn on its face (half as much
        /// detail again), or what is behind no longer shows through as it
        /// was (frosted).
        public var reads: Bool {
            brightness >= Self.brighter || brightness <= Self.darker || detail >= Self.drawnOn
                || (behind >= Self.somethingBehind && through <= Self.seenThrough)
        }

        /// Whether it can be judged at all: with little behind it to see
        /// through (a smooth glow, a dark hall) clear and frosted glass look
        /// alike, so a pane that neither brightens, darkens nor carries
        /// anything is not judged there.
        public var judged: Bool { reads || behind >= Self.somethingBehind }

        /// The floor broken: judged, and it does not read.
        public var readsAsNothing: Bool { judged && !reads }

        // Calibrated 2026-12-13 on the real trace (`StageFloorsRenderTests`):
        // clear panes let 0.93 to 1.00 of what is behind show through (the
        // synthetic block, the Lamplighter pass 7 hall with 12 to 31 levels
        // of detail behind); frosted ones 0.07 to 0.25 (a block behind,
        // pass 8's panes with their words). Pass 8's dark opening has 1 to
        // 3.5 levels behind and is not judged.
        public static let brighter = 1.3
        public static let darker = 0.7
        public static let drawnOn = 1.5
        public static let somethingBehind = 6.0
        public static let seenThrough = 0.5

        public var description: String {
            String(format: "brightness %.2fx, detail %.2fx, through %.2f of %.1f levels behind, change %.1f levels",
                   brightness, detail, through, behind, change)
        }
    }

    /// The least of a pane's box that must be in the frame, and the least
    /// share of the frame it must cover, for it to be read at all.
    static let leastInFrame: CGFloat = 0.6
    static let leastOfFrame: CGFloat = 0.005
    /// The darkest a pane's area may be, with it and without it, and still
    /// be read: glass in the dark is the light's business, not the glass's.
    static let darkest = 6.0

    /// Whether enough of a pane's box is in a frame of `size`, and big
    /// enough, for it to be read.
    public static func seen(_ box: CGRect, in size: CGSize) -> Bool {
        let frame = CGRect(origin: .zero, size: size)
        let seen = box.standardized.intersection(frame)
        return !seen.isNull && box.width * box.height > 0
            && seen.width * seen.height >= box.width * box.height * leastInFrame
            && seen.width * seen.height >= frame.width * frame.height * leastOfFrame
    }

    /// A moment to read a glass pane at: where it lands in a frame of the
    /// size asked, and the glass to hide to see what is behind it (itself
    /// and any pane standing in its place).
    public struct GlassLook: Hashable, Sendable {
        public var pane: UUID
        public var name: String
        public var atMS: Int
        public var box: CGRect
        public var hide: [UUID]
    }

    /// Where in a pane's time it is tried, in order.
    public static let glassMoments = [0.5, 0.3, 0.7, 0.1, 0.9]

    /// Every glass pane under a real light in the stretch (at most `most`),
    /// each with the moments it is in view, in the order to try them.
    public static func glassLooks(in document: PhotonzDocument, from: Int, to: Int, size: CGSize,
                                  most: Int = 6) -> [[GlassLook]] {
        guard document.light?.real != nil else { return [] }
        let panes = Array(document.flattenedLayers.filter { $0.isVisible && isGlass($0) }.prefix(most))
        return panes.map { pane in
            let inMS = max(pane.time?.inMS ?? from, from), outMS = min(pane.time?.outMS ?? to, to)
            guard outMS > inMS else { return [] }
            return glassMoments.compactMap { share -> GlassLook? in
                let ms = inMS + Int(Double(outMS - inMS) * share)
                guard let room = litRoom(of: document.drawn(atTimeMS: ms))?.scene,
                      let box = screenBox(of: pane.id.uuidString, in: room, size: size), seen(box, in: size)
                else { return nil }
                let hide = panes.filter { other in
                    other.id == pane.id
                        || screenBox(of: other.id.uuidString, in: room, size: size).map { sameStand($0, box) } == true
                }.map(\.id)
                return GlassLook(pane: pane.id, name: pane.name, atMS: ms, box: box, hide: hide)
            }
        }
    }

    /// Whether two panes' boxes on screen are one standing in the other's
    /// place: they share most of the smaller one.
    public static func sameStand(_ a: CGRect, _ b: CGRect) -> Bool {
        let both = a.standardized.intersection(b.standardized)
        guard !both.isNull else { return false }
        return both.width * both.height >= min(a.width * a.height, b.width * b.height) * 0.5
    }

    /// How a pane changes what is behind it, read inside `box` (pixels, top
    /// left origin) of the same frame drawn with it and without it, as grey
    /// levels row by row. Nil when too little of the box is in the frame,
    /// it is too small to read, or both are dark.
    public static func glassRead(with: [UInt8], without: [UInt8], width: Int, height: Int,
                                 box: CGRect) -> GlassRead? {
        let frame = CGRect(x: 0, y: 0, width: width, height: height)
        let seen = box.standardized.intersection(frame)
        guard Self.seen(box, in: frame.size), with.count >= width * height, without.count >= width * height
        else { return nil }
        let x0 = max(0, Int(seen.minX.rounded(.down))), x1 = min(width, Int(seen.maxX.rounded(.up)))
        let y0 = max(0, Int(seen.minY.rounded(.down))), y1 = min(height, Int(seen.maxY.rounded(.up)))
        guard x1 - x0 > 2, y1 - y0 > 2 else { return nil }
        var sumWith = 0.0, sumWithout = 0.0, change = 0.0, stepWith = 0.0, stepWithout = 0.0, n = 0.0, steps = 0.0
        var ab = 0.0, aa = 0.0, bb = 0.0
        for y in y0..<y1 {
            for x in x0..<x1 {
                let i = y * width + x
                let a = Double(with[i]), b = Double(without[i])
                sumWith += a; sumWithout += b; change += abs(a - b); n += 1
                if x + 1 < x1 {
                    let ga = Double(with[i + 1]) - a, gb = Double(without[i + 1]) - b
                    stepWith += abs(ga); stepWithout += abs(gb); steps += 1
                    ab += ga * gb; aa += ga * ga; bb += gb * gb
                }
                if y + 1 < y1 {
                    let ga = Double(with[i + width]) - a, gb = Double(without[i + width]) - b
                    ab += ga * gb; aa += ga * ga; bb += gb * gb
                }
            }
        }
        guard sumWith / n >= darkest || sumWithout / n >= darkest else { return nil }
        let lift = 4.0
        return GlassRead(brightness: (sumWith / n + lift) / (sumWithout / n + lift),
                         detail: (stepWith / steps + 0.5) / (stepWithout / steps + 0.5),
                         change: change / n,
                         through: aa > 0 && bb > 0 ? ab / (aa * bb).squareRoot() : (aa == bb ? 1 : 0),
                         behind: (bb / max(steps * 2, 1)).squareRoot())
    }

    /// The height of the room's floor top in metres, nil for no floor.
    public static func floorTop(of scene: LitScene) -> Double? {
        scene.solids.first { $0.name == LitStage.floorName }.map(LitStage.floorTop)
    }

    /// Where a piece of the room lands in a picture of `size` (top-left
    /// origin): the bounds of its box's corners seen through the room's
    /// camera. Nil when it is not in the room or is behind the camera.
    public static func screenBox(of name: String, in scene: LitScene, size: CGSize) -> CGRect? {
        guard let solid = scene.solids.first(where: { $0.name == name }) else { return nil }
        let half: Vec3
        switch solid.shape {
        case let .cutout(w, h): half = Vec3(w / 2, h / 2, 0)
        case let .mesh(_, size): half = size * 0.5
        case let .box(size, _): half = size * 0.5
        case let .extrudedText(_, _, h, d, _): half = Vec3(0, h / 2, d / 2)
        }
        var points: [CGPoint] = []
        for sx in [-1.0, 1] { for sy in [-1.0, 1] { for sz in [-1.0, 1] {
            guard let p = scene.camera.project(solid.toWorld(Vec3(half.x * sx, half.y * sy, half.z * sz)), in: size)
            else { return nil }
            points.append(p)
        } } }
        let xs = points.map(\.x), ys = points.map(\.y)
        guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return nil }
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    /// Whether a solid is glass: what it wears on the whole of it.
    public static func isGlass(_ layer: Layer) -> Bool {
        guard let worn = layer.model?.worn?.first(where: { $0.surface == nil }) else { return false }
        return worn.material == .clearGlass || worn.material == .frostedGlass
    }
}
