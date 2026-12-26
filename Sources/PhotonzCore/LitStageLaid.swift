import CoreGraphics
import Foundation

// MARK: - Solid words stand in a lit room as they were laid out
//
// Words, a shape or a logo pushed back into a block (`LayerExtrusion.swift`)
// used to be stood as any object is (`LitStage.standSolid`): turned, then
// sized until its whole outline fitted its frame. That is right for a car and
// wrong for type. Each word was fitted on its own, so three words laid out on
// one line came out three sizes with uneven gaps, the more so the further
// they stood from the middle, and each stood on the bottom of its box, which
// for words is the empty room under their baseline, so they hung over the
// floor (task solid-words-stand-in-a-lit-room-as-neatly-as-fla).
//
// So a block stands exactly as its flat card does: its front face in the
// card's own plane, at the card's own size, whatever the lens, its depth
// going back from there. Words in one line are then one size, one distance
// off and one baseline in the room, and on screen they are where they were
// laid out. A floor meets them at the baseline, and a line of words settles
// onto it as one.

/// How a block made of a flat layer stands: as it was laid out.
public struct LaidSolid: Hashable, Sendable {
    /// How far up its box, as a share of its height, it stands: the
    /// baseline for words, nought for anything that fills its box.
    public var foot: Double
    /// How far up its box its last line's baseline is, nil for anything but
    /// words.
    public var baseline: Double?
    /// Whether it comes to rest on what is just under it. False for a word
    /// in a line that has another its keys carry about, which would stay up
    /// and leave the line stepped.
    public var settles: Bool

    public init(foot: Double = 0, baseline: Double? = nil, settles: Bool = true) {
        self.foot = foot
        self.baseline = baseline
        self.settles = settles
    }
}

extension Layer {
    /// How this layer stands in a lit room as a block, nil where it is not
    /// extruded.
    public var laidSolid: LaidSolid? {
        guard drawnExtrusion != nil else { return nil }
        guard case .text(let text) = content, text.onPath == nil, frame.height > 0,
              let shape = WordShapeBook.shared.shape(of: text, size: frame.size) else { return LaidSolid() }
        func up(_ down: CGFloat) -> Double { min(max(1 - Double(down / frame.height), 0), 1) }
        return LaidSolid(foot: up(shape.foot), baseline: up(shape.baseline))
    }
}

extension LitStage {
    /// The middle of a block's front face in the room, where its layer is
    /// drawn and where the eye reads it.
    static func faceMiddle(of solid: LitSolid) -> Vec3 {
        guard case let .mesh(_, size) = solid.shape else { return solid.position }
        return solid.toWorld(Vec3(0, 0, size.z / 2))
    }

    /// The nearest a block's front may come to the eye, as a share of the
    /// way there.
    static let nearestFace = 0.9

    /// How much of a flat card's distance off the wall a deep block's back
    /// keeps: flush against it, its shadow looked like more of the block.
    static let backClearance = 0.5

    /// A block stood as its flat card is (`standCard`): the middle of its
    /// face in the card's plane, at the card's size, turned there, its depth
    /// going back. Only a block too deep for the room behind it is brought
    /// forward, until its back clears the wall and a swept floor's curve, and
    /// shrunk toward the eye by as much, so it still covers what it covered.
    static func standLaid(_ solid: LitStageSolid, piece: LitStagePiece, frame: CGRect, canvas: CGSize,
                          unit: Double, standing: Double, eye: Double) -> LitSolid? {
        let e = solid.extent
        guard e.x > 0, e.y > 0, e.x.isFinite, e.y.isFinite, e.z.isFinite else { return nil }
        let fit = min(Double(frame.width) * unit / e.x, Double(frame.height) * unit / e.y)
        guard fit.isFinite, fit > 0 else { return nil }
        let flat = Vec3(e.x * fit, e.y * fit, max(e.z, 0) * fit)
        func turned(_ tip: Double, _ swing: Double) -> Vec3 {
            Vec3(tip.isFinite ? -tip : 0, swing.isFinite ? swing : 0, solid.roll.isFinite ? -solid.roll : 0)
        }
        var placed = LitSolid(name: piece.name, shape: .mesh(solid.mesh, size: flat), position: .zero,
                              rotation: turned(solid.tip, solid.swing),
                              material: LitMaterial(colorHex: "#FFFFFF", roughness: 0.5))
        placed.glow = piece.glow
        // How far it reaches behind the middle of its face, and in front of
        // it, every way its keys turn it.
        var back = 0.0, front = 0.0
        for rotation in [placed.rotation] + solid.turns.map({ turned($0.rotationX, $0.rotationY) }) {
            var pose = placed
            pose.rotation = rotation
            let face = faceMiddle(of: pose)
            for corner in corners(of: pose) {
                back = max(back, face.z - corner.z)
                front = max(front, corner.z - face.z)
            }
        }
        let lift = piece.lift.isFinite ? piece.lift * unit : 0
        // Behind it: the wall, and where the floor sweeps up into it, its curve.
        let sweep = max(standing - standardLift * wallHeight, 0)
        let clear = max(sweep + standardLift * wallHeight * backClearance + min(lift, 0), nearestLift)
        var z = max(standing + lift, nearestLift)
        z = max(z, (clear + back) / (1 + back / eye))
        z = min(z, eye * 0.8)
        var k = (eye - z) / eye
        let centre = Vec3((Double(frame.midX) - Double(canvas.width) / 2) * unit * k,
                          (Double(canvas.height) / 2 - Double(frame.midY)) * unit * k, z)
        // Turned hard and very wide, it would reach past the eye.
        if front > eye * nearestFace { k *= eye * nearestFace / front }
        placed.shape = .mesh(solid.mesh, size: flat * k)
        placed.position = centre - faceMiddle(of: placed)
        return placed
    }

    /// The lowest point of a block in the room: its foot, not its box's
    /// bottom.
    static func lowest(of solid: LitSolid, laid: LaidSolid) -> Double {
        LitRest.points(of: solid, .laid(foot: laid.foot)).map(\.y).min() ?? lowest(of: solid)
    }

    /// The foot of a piece's stood solid, by what it is.
    static func foot(of solid: LitSolid, as piece: LitStageSolid?) -> Double {
        if let laid = piece?.laid { return lowest(of: solid, laid: laid) }
        return lowest(of: solid, primitive: piece?.primitive)
    }

    /// `pieces`, every word standing on the foot of its whole line: the
    /// words that share its baseline, depth and turn, on the set now or at
    /// any other moment (`others`). A line with a y in it stands on the y,
    /// every word of it, so no word steps down off the baseline.
    static func linedUp(_ pieces: [LitStagePiece], among others: [LitStagePiece]) -> [LitStagePiece] {
        struct Word { var y: Double; var hang: Double; var piece: LitStagePiece }
        func word(_ piece: LitStagePiece) -> Word? {
            guard let laid = piece.solid?.laid, let baseline = laid.baseline, piece.solid?.roll == 0 else { return nil }
            let h = Double(piece.frame.height)
            return Word(y: Double(piece.frame.maxY) - baseline * h, hang: max(baseline - laid.foot, 0) * h, piece: piece)
        }
        func shares(_ a: Word, _ b: Word) -> Bool {
            abs(a.y - b.y) <= 1 && a.piece.lift == b.piece.lift && a.piece.solid?.tip == b.piece.solid?.tip
                && a.piece.solid?.swing == b.piece.solid?.swing && a.piece.carried == b.piece.carried
        }
        let words = (pieces + others).compactMap(word)
        guard words.count > 1 else { return pieces }
        return pieces.map { piece in
            guard let own = word(piece), let baseline = piece.solid?.laid?.baseline, piece.frame.height > 0 else { return piece }
            let line = words.filter { shares(own, $0) }
            let hang = line.map(\.hang).max() ?? own.hang
            var out = piece
            out.solid?.laid?.foot = baseline - hang / Double(piece.frame.height)
            out.solid?.laid?.settles = !line.contains { $0.piece.moves }
            return out
        }
    }
}

extension PhotonzDocument {
    /// Stands every block still at the angle the app gave it when it was
    /// extruded (`Extrusion.standardTip`) square, for a floor just put under
    /// it: tipped, it leans on the floor, and words each swung about their
    /// own middle are no longer one line. One a person or a key has turned
    /// is left as it is. A model still at the angle Done left it at stands up
    /// too, the same side round (`standModelsUpright`).
    mutating func standBlocksSquare() {
        standModelsUpright()
        let tilted = allLayers.filter { layer in
            guard layer.drawnExtrusion != nil, let turn = layer.turn3D,
                  turn.rotationX == Extrusion.standardTip, turn.rotationY == Extrusion.standardSwing else { return false }
            return !(layer.motions ?? []).contains { $0.property == .rotationX || $0.property == .rotationY }
        }
        for layer in tilted {
            updateLayer(id: layer.id) {
                $0.turn3D?.rotationX = 0
                $0.turn3D?.rotationY = 0
                if $0.turn3D == LayerTurn3D() { $0.turn3D = nil }
            }
        }
    }
}
