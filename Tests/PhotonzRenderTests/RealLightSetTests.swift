import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// A real light's set lit like a product film's, rendered
/// (`a-lit-set-in-a-document-gets-a-key-and-a-rim-lig`): a key and a rim
/// light each throw a shadow of every piece, a glossy floor mirrors the
/// pieces standing on it, and a spot's cone sets how wide its pool is. Every
/// place measured is worked out in the stage's own 3D and projected with its
/// camera.
@Suite("Real light: rim, floor and cone", .serialized, .filmFrameLight)
struct RealLightSetTests {
    typealias Doc = RealLightDocumentTests
    static let canvas = Doc.canvas
    static let card = Doc.card

    static func scene(_ document: PhotonzDocument) throws -> LitScene {
        let lift = document.layers.last?.turn3D?.depth ?? 0
        return LitStage.scene(canvas: canvas, light: try #require(document.light), setPicture: "set",
                              pieces: [LitStagePiece(name: "c", frame: card, lift: lift)], seconds: 0)
    }

    /// A mid-tone card stood well off the wall, so its two shadows fall
    /// clear of it and of the glow round it.
    static var standingCard: Layer {
        var card = Doc.rect(card, fill: "#8C8478", name: "Card")
        card.turn3D = LayerTurn3D(depth: 40)
        return card
    }

    /// Where on screen the shadow of a point of the card lands on the wall,
    /// from the middle of the scene's light number `lamp`.
    static func shadow(of point: CGPoint, in document: PhotonzDocument, lamp index: Int) throws -> CGPoint {
        let scene = try scene(document)
        let solid = try #require(scene.solids.first { $0.pictureName == "c" })
        guard case let .cutout(w, h) = solid.shape else { throw Doc.Missing() }
        let u = (point.x - card.minX) / card.width, v = (point.y - card.minY) / card.height
        let world = Vec3(solid.position.x - w / 2 + Double(u) * w, solid.position.y + h / 2 - Double(v) * h,
                         solid.position.z)
        let lamp = scene.lights[index]
        let landed = try #require(lamp.shadow(of: world, on: LitPlane(point: .zero, normal: Vec3(0, 0, 1))))
        return try #require(scene.camera.project(landed, in: canvas))
    }

    static func keyAndRim(piece: Layer? = standingCard,
                          rim: Bool = true) -> PhotonzDocument {
        var document = Doc.document(kind: .spot, angle: 150, altitude: 40, piece: piece, haze: 0)
        // A dark set, as a product film's is, so two lights on it
        // stay inside what a frame can hold.
        document.layers[0] = Doc.rect(CGRect(origin: .zero, size: canvas), fill: "#3A3631", name: "Wall")
        if rim {
            document.setRimLight { $0.angle = 20; $0.altitude = 35; $0.strength = 0.8 }
        }
        return document
    }

    // MARK: Two lights, two shadows

    @Test func aKeyAndARimThrowTwoShadowsInTheirOwnDirections() throws {
        let lit = Self.keyAndRim()
        #expect(try Self.scene(lit).lights.count == 2)
        let withCard = try Doc.shot(lit)
        let bare = try Doc.shot(Self.keyAndRim(piece: nil))
        // The key, from the top left, throws the card's right edge off to
        // the right; the rim, from the right, throws its left edge off to
        // the left.
        let keyFall = try Self.shadow(of: CGPoint(x: Self.card.maxX - 14, y: Self.card.midY), in: lit, lamp: 0)
        let rimFall = try Self.shadow(of: CGPoint(x: Self.card.minX + 14, y: Self.card.midY), in: lit, lamp: 1)
        let clear = Self.card.insetBy(dx: -8, dy: -8)
        #expect(!clear.contains(keyFall) && !clear.contains(rimFall), "\(keyFall) \(rimFall)")
        #expect(keyFall.x > Self.card.midX && rimFall.x < Self.card.midX, "they fall on opposite sides")
        // Each shadow is measured against its own light: how much of the
        // light that one lamp brings to that spot of the wall the card takes
        // away. Where both light the wall, the other lamp still lights it.
        let keyOnly = try Doc.shot(Self.keyAndRim(rim: false))
        let keyOnlyBare = try Doc.shot(Self.keyAndRim(piece: nil, rim: false))
        func at(_ shot: LightTransportMeasureTests.Shot, _ p: CGPoint) -> Double { shot.mean(p, radius: 4) }
        let keyOwn = at(keyOnlyBare, keyFall)
        let keyTaken = at(bare, keyFall) - at(withCard, keyFall)
        let rimOwn = at(bare, rimFall) - at(keyOnlyBare, rimFall)
        let rimTaken = at(bare, rimFall) - at(withCard, rimFall)
        print(String(format: "[real light set] key shadow at (%.0f, %.0f) takes %.3f of the key's %.3f; rim shadow at (%.0f, %.0f) takes %.3f of the rim's %.3f",
                     keyFall.x, keyFall.y, keyTaken, keyOwn, rimFall.x, rimFall.y, rimTaken, rimOwn))
        print(String(format: "[real light set] with the card the wall keeps %.2f in the key's shadow, %.2f in the rim's",
                     at(withCard, keyFall) / max(at(bare, keyFall), 1e-6), at(withCard, rimFall) / max(at(bare, rimFall), 1e-6)))
        #expect(rimOwn > 0.03, "the rim does not light the wall there")
        #expect(keyTaken > keyOwn * 0.6, "no key shadow")
        #expect(rimTaken > rimOwn * 0.6, "no rim shadow")
        // With the key alone, there is no shadow where the rim's falls.
        let none = at(keyOnly, rimFall) / max(at(keyOnlyBare, rimFall), 1e-6)
        print(String(format: "[real light set] the key alone keeps %.2f where the rim's shadow falls", none))
        #expect(none > 0.9)
    }

    // MARK: A soft rim

    /// How wide the outer edge of the rim's shadow of a card standing 20
    /// points off the wall is: along the card's middle rows, left from the
    /// card, the share of the rim's own light the card takes from the wall,
    /// and the run over which that falls from nine tenths of its deepest to
    /// a tenth.
    static func rimShadowFade(rimSoftness: Double?, keySoftness: Double) throws -> (fade: Int, deepest: Double) {
        func lit(card: Bool, rim: Bool) -> PhotonzDocument {
            var piece = Doc.rect(Self.card, fill: "#8C8478", name: "Card")
            piece.turn3D = LayerTurn3D(depth: 20)
            var document = Doc.document(kind: .spot, angle: 150, altitude: 40, piece: card ? piece : nil, haze: 0)
            document.layers[0] = Doc.rect(CGRect(origin: .zero, size: canvas), fill: "#3A3631", name: "Wall")
            document.light?.softness = keySoftness
            if rim {
                document.setRimLight { $0.angle = 20; $0.altitude = 35; $0.strength = 0.8; $0.softness = rimSoftness }
            }
            return document
        }
        let withCard = try Doc.shot(lit(card: true, rim: true))
        let bare = try Doc.shot(lit(card: false, rim: true))
        let keyOnly = try Doc.shot(lit(card: false, rim: false))
        // Where the card's left edge falls on the wall from the rim's middle.
        let edge = try Self.shadow(of: CGPoint(x: Self.card.minX, y: Self.card.midY), in: lit(card: true, rim: true), lamp: 1)
        let rows = Int(edge.y) - 20...Int(edge.y) + 20
        func mean(_ shot: LightTransportMeasureTests.Shot, _ x: Int) -> Double {
            rows.map { Double(shot.linear[$0 * shot.width + x]) }.reduce(0, +) / Double(rows.count)
        }
        func share(_ x: Int) -> Double {
            let own = mean(bare, x) - mean(keyOnly, x)
            return own > 0.004 ? (mean(bare, x) - mean(withCard, x)) / own : 0
        }
        let from = max(Int(edge.x) - 160, 0), to = Int(Self.card.minX) - 2
        let profile = (from...to).map { share($0) }
        let deepest = profile.max() ?? 0
        guard let deep = profile.lastIndex(where: { $0 >= deepest * 0.98 }) else { return (0, deepest) }
        // Out from the deepest, leftward: where it passes nine tenths, then a tenth.
        let left = profile[...deep].reversed()
        let ninety = left.firstIndex { $0 < deepest * 0.9 }.map { left.distance(from: left.startIndex, to: $0) } ?? 0
        let tenth = left.firstIndex { $0 < deepest * 0.1 }.map { left.distance(from: left.startIndex, to: $0) } ?? left.count
        return (tenth - ninety, deepest)
    }

    /// A rim with a softness of its own reaches a studio soft box at its
    /// softest: the rim's shadow of a card standing 20 points off the wall
    /// fades over three times the width it did when the rim could only be
    /// as soft as the key (`a-real-light-can-be-soft-like-a-studio-soft-box`).
    @Test func aSoftRimsShadowFadesOverThreeTimesTheWidth() throws {
        let reel = try Self.rimShadowFade(rimSoftness: nil, keySoftness: 0.15)
        let standard = try Self.rimShadowFade(rimSoftness: nil, keySoftness: 0.5)
        let soft = try Self.rimShadowFade(rimSoftness: 1, keySoftness: 0.15)
        print("[real light set] rim shadow fades over: following a key at 0.15 \(reel.fade) px (deepest \(String(format: "%.2f", reel.deepest))), at 0.5 \(standard.fade) px, its own softness 1 \(soft.fade) px (deepest \(String(format: "%.2f", soft.deepest)))")
        #expect(reel.fade > 0 && reel.deepest > 0.6, "no hard rim shadow to compare against")
        #expect(soft.deepest > 0.2, "the soft rim throws no shadow at all")
        #expect(soft.fade >= standard.fade * 3, "the soft rim's shadow is not three times as soft as the standard rim's")
    }

    // MARK: A glossy floor mirrors

    static func onAFloor(gloss: Double) -> PhotonzDocument {
        var document = Doc.document(kind: .spot, angle: 120, altitude: 45, haze: 0)
        document.setFloor { $0.gloss = gloss; $0.colorHex = "#101012" }
        return document
    }

    @Test func aGlossyFloorMirrorsThePieceStandingOnIt() throws {
        let glossy = Self.onAFloor(gloss: 1), matte = Self.onAFloor(gloss: 0)
        let scene = try Self.scene(glossy)
        let floor = try #require(scene.solids.first { $0.name == LitStage.floorName })
        let solid = try #require(scene.solids.first { $0.pictureName == "c" })
        guard case let .box(size, _) = floor.shape, case let .cutout(_, h) = solid.shape else { throw Doc.Missing() }
        let top = floor.position.y + size.y / 2
        // Points of the card a quarter and a half way up it, mirrored in the
        // floor: where its reflection shows.
        var places: [CGPoint] = []
        for share in [0.15, 0.3, 0.45] {
            for across in [-0.25, 0.0, 0.25] {
                let w: Double = { if case let .cutout(w, _) = solid.shape { return w }; return 0 }()
                let mirrored = Vec3(solid.position.x + across * w, top - share * h, solid.position.z)
                places.append(try #require(scene.camera.project(mirrored, in: Self.canvas)))
            }
        }
        for p in places { #expect(p.y > Self.card.maxY && p.y < Self.canvas.height, "\(p) is not under the card") }
        let a = try Doc.shot(glossy), b = try Doc.shot(matte)
        let shine = places.map { a.mean($0, radius: 3) }.reduce(0, +) / Double(places.count)
        let dull = places.map { b.mean($0, radius: 3) }.reduce(0, +) / Double(places.count)
        print(String(format: "[real light set] under the card: glossy floor %.4f, matte %.4f (%.1fx)",
                     shine, dull, shine / max(dull, 1e-6)))
        #expect(shine > dull * 3, "the glossy floor does not mirror the card")
    }

    // MARK: The cone

    /// How wide the pool of a bare wall lit by a spot of `cone` degrees is
    /// across the middle row: the run of the row brighter than half its
    /// brightest.
    static func poolWidth(cone: Double) throws -> Int {
        var document = Doc.document(kind: .spot, angle: 90, altitude: 80, piece: nil, haze: 0)
        document.light?.softness = 0
        document.setLightCone(cone)
        let shot = try Doc.shot(document)
        let middle = Int(canvas.height / 2)
        let row = (middle - 2...middle + 2).map { shot.row($0) }
        let smooth = (0..<shot.width).map { x in row.map { $0[x] }.reduce(0, +) / Double(row.count) }
        let peak = smooth.max() ?? 0
        let floor = smooth.min() ?? 0
        let half = floor + (peak - floor) / 2
        return smooth.filter { $0 > half }.count
    }

    @Test func aNarrowerConeLightsANarrowerPool() throws {
        let narrow = try Self.poolWidth(cone: 10), wide = try Self.poolWidth(cone: 40)
        print("[real light set] pool across the middle: \(narrow) px at 10 degrees, \(wide) px at 40")
        #expect(narrow > 0)
        #expect(Double(narrow) < Double(wide) / 3, "a 10 degree cone is not under a third of a 40 degree one")
    }
}
