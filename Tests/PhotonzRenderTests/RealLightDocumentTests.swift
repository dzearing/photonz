import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// A document whose scene light is a real one (`SceneLight.real`): its set
/// is the wall, its pieces cards cut to their pictures standing off it, and
/// the frame is traced from the light (`DocumentRenderer+RealLight`). Every
/// place measured is worked out in the stage's own 3D and projected with its
/// camera, so the numbers are about where the light should physically land.
@Suite("Real light in a document", .serialized, .filmFrameLight)
struct RealLightDocumentTests {
    static let canvas = CGSize(width: 960, height: 540)
    static let card = CGRect(x: 380, y: 170, width: 200, height: 200)

    static func rect(_ frame: CGRect, fill: String?, stroke: CGFloat = 0, name: String) -> Layer {
        Layer(name: name, content: .annotation(AnnotationContent(
            shape: .rectangle, strokeWidth: stroke, colorHex: "#E8E2D8", start: .zero,
            end: CGPoint(x: frame.width, y: frame.height), fillColorHex: fill)),
            frame: frame)
    }

    /// A pale wall, and one card in front of it, lit by `kind` from `angle`.
    static func document(kind: LitLight.Kind? = .spot, angle: Double = 150, altitude: Double = 40,
                         piece: Layer? = rect(card, fill: "#E8E2D8", name: "Card"),
                         haze: Double = 0.5) -> PhotonzDocument {
        var document = PhotonzDocument(canvasSize: canvas)
        document.layers = [rect(CGRect(origin: .zero, size: canvas), fill: "#B8B0A4", name: "Wall")]
            + (piece.map { [$0] } ?? [])
        document.turnLight(on: true)
        document.light?.angle = angle
        document.light?.altitude = altitude
        document.light?.softness = 0.1
        document.light?.dust = 0
        document.setLightKind(kind)
        // After the kind: real light turned on in clear air brings haze.
        document.light?.haze = haze
        return document
    }

    /// A small layout on a dark set: a headline, a card, a round shape.
    static func layout(kind: LitLight.Kind?, angle: Double = 140, altitude: Double = 35) -> PhotonzDocument {
        var document = PhotonzDocument(canvasSize: CGSize(width: 1280, height: 720))
        document.layers = [
            rect(CGRect(x: 0, y: 0, width: 1280, height: 720), fill: "#3A3631", name: "Set"),
            Layer(name: "Words", content: .text(TextContent(string: "Real light", fontSize: 120, colorHex: "#F4EFE6")),
                  frame: CGRect(x: 130, y: 120, width: 640, height: 150)),
            rect(CGRect(x: 760, y: 300, width: 360, height: 240), fill: "#D9CBB4", name: "Card"),
            Layer(name: "Dot", content: .annotation(AnnotationContent(
                shape: .ellipse, strokeWidth: 0, colorHex: "#E0703A", start: .zero,
                end: CGPoint(x: 170, y: 170), fillColorHex: "#E0703A")),
                frame: CGRect(x: 280, y: 400, width: 170, height: 170)),
        ]
        document.turnLight(on: true)
        document.light?.angle = angle
        document.light?.altitude = altitude
        document.light?.softness = 0.2
        document.setLightKind(kind)
        return document
    }

    static func shot(_ document: PhotonzDocument, finished: Bool = true) throws -> LightTransportMeasureTests.Shot {
        let renderer = DocumentRenderer(forStills: finished)
        let image = try #require(renderer.render(document, store: ImageStore()))
        return LightTransportMeasureTests.Shot(image)
    }

    /// Where on screen the shadow of a point of the card (top-left canvas
    /// points) lands on the wall, from the middle of the document's light.
    static func shadow(of point: CGPoint, in document: PhotonzDocument) throws -> CGPoint {
        let light = try #require(document.light)
        let scene = LitStage.scene(canvas: canvas, light: light, setPicture: "set",
                                   pieces: [LitStagePiece(name: "c", frame: card, lift: 0)], seconds: 0)
        let solid = try #require(scene.solids.first { $0.pictureName == "c" })
        guard case let .cutout(w, h) = solid.shape else { throw Missing() }
        let u = (point.x - card.minX) / card.width, v = (point.y - card.minY) / card.height
        let world = Vec3(solid.position.x - w / 2 + Double(u) * w, solid.position.y + h / 2 - Double(v) * h,
                         solid.position.z)
        let lamp = try #require(scene.lights.first)
        let landed = try #require(lamp.shadow(of: world, on: LitPlane(point: .zero, normal: Vec3(0, 0, 1))))
        return try #require(scene.camera.project(landed, in: canvas))
    }
    struct Missing: Error {}

    @Test func aPlainDocumentIsDrawnAsItAlwaysWas() throws {
        // The painted light, and no light: nothing traced.
        let painted = try Self.shot(Self.document(kind: nil))
        let centre = painted.mean(CGPoint(x: 480, y: 270))
        #expect(centre > 0.5, "the card is drawn as itself, pale: \(centre)")
    }

    @Test func theCardThrowsItsShadowOnTheWallWhereTheLightSays() throws {
        let lit = Self.document()
        let withCard = try Self.shot(lit)
        let without = try Self.shot(Self.document(piece: nil))
        // The shadow of the corner furthest from the light (top left) lands
        // on the wall, clear of the card.
        let fall = try Self.shadow(of: CGPoint(x: Self.card.maxX - 6, y: Self.card.maxY - 6), in: lit)
        #expect(!Self.card.insetBy(dx: -8, dy: -8).contains(fall), "shadow at \(fall) hides behind the card")
        let shaded = withCard.mean(fall, radius: 4), open = without.mean(fall, radius: 4)
        print(String(format: "[real light doc] shadow at (%.0f, %.0f): %.4f with the card, %.4f without",
                     fall.x, fall.y, shaded, open))
        #expect(shaded < open * 0.6, "the wall is not darker where the card's shadow falls")
    }

    @Test func theShadowMovesWithTheLight() throws {
        let a = Self.document(angle: 150), b = Self.document(angle: 210)
        // From the top left the bottom right corner's shadow shows; from
        // the bottom left, the top right's.
        let fallA = try Self.shadow(of: CGPoint(x: Self.card.maxX - 6, y: Self.card.maxY - 6), in: a)
        let fallB = try Self.shadow(of: CGPoint(x: Self.card.maxX - 6, y: Self.card.minY + 6), in: b)
        #expect(!Self.card.insetBy(dx: -8, dy: -8).contains(fallA))
        #expect(!Self.card.insetBy(dx: -8, dy: -8).contains(fallB))
        let shotA = try Self.shot(a), shotB = try Self.shot(b)
        // Each shadow is where its own light puts it, and not where the
        // other's does.
        #expect(shotA.mean(fallA, radius: 4) < shotB.mean(fallA, radius: 4) * 0.6)
        #expect(shotB.mean(fallB, radius: 4) < shotA.mean(fallB, radius: 4) * 0.6)
    }

    @Test func lightPassesThroughWhereAPieceIsClear() throws {
        // A hollow frame: its shadow is a ring, light through its middle.
        let hollow = Self.rect(Self.card, fill: nil, stroke: 26, name: "Frame")
        let lit = Self.document(piece: hollow)
        let shot = try Self.shot(lit)
        let without = try Self.shot(Self.document(piece: nil))
        let middle = try Self.shadow(of: CGPoint(x: Self.card.midX, y: Self.card.midY), in: lit)
        let rim = try Self.shadow(of: CGPoint(x: Self.card.minX + 13, y: Self.card.midY), in: lit)
        let throughMiddle = shot.mean(middle, radius: 3) / max(without.mean(middle, radius: 3), 1e-6)
        let underRim = shot.mean(rim, radius: 2) / max(without.mean(rim, radius: 2), 1e-6)
        print(String(format: "[real light doc] hollow frame: middle keeps %.2f of the light, rim %.2f",
                     throughMiddle, underRim))
        #expect(throughMiddle > 0.8)
        #expect(underRim < 0.6)
    }

    @Test func theBeamShowsInTheHazeAndClearAirShowsNone() throws {
        // Points along the beam's own axis, in the air between the light and
        // the wall, where they cross the frame clear of the pool on the wall:
        // lit air through haze, nothing through clear air.
        let hazyDocument = Self.document(piece: nil, haze: 1)
        let hazy = try Self.shot(hazyDocument)
        let clear = try Self.shot(Self.document(piece: nil, haze: 0))
        let scene = LitStage.scene(canvas: Self.canvas, light: try #require(hazyDocument.light),
                                   setPicture: "set", pieces: [], seconds: 0)
        let lamp = try #require(scene.lights.first)
        for share in [0.55, 0.6] {
            let air = lamp.position + (lamp.target - lamp.position) * share
            let p = try #require(scene.camera.project(air, in: Self.canvas))
            #expect(CGRect(origin: .zero, size: Self.canvas).insetBy(dx: 10, dy: 10).contains(p))
            let lit = hazy.mean(p, radius: 6), bare = clear.mean(p, radius: 6)
            print(String(format: "[real light doc] beam at (%.0f, %.0f): %.4f through haze, %.4f through clear air",
                         p.x, p.y, lit, bare))
            #expect(lit > bare * 3 + 0.01, "the beam does not show in the haze at \(p)")
        }
    }

    @Test func theCanvasGetsAQuickLookOfTheSamePicture() throws {
        let lit = Self.document()
        let quick = try Self.shot(lit, finished: false)
        let full = try Self.shot(lit, finished: true)
        #expect(quick.width == full.width && quick.height == full.height)
        let fall = try Self.shadow(of: CGPoint(x: Self.card.maxX - 6, y: Self.card.maxY - 6), in: lit)
        // The shadow is where it is in the finished picture, within the
        // quick look's grain.
        let a = quick.mean(fall, radius: 6), b = full.mean(fall, radius: 6)
        #expect(abs(a - b) < max(0.03, b * 0.5))
        let wallA = quick.mean(CGPoint(x: 120, y: 450), radius: 8), wallB = full.mean(CGPoint(x: 120, y: 450), radius: 8)
        #expect(abs(wallA - wallB) < max(0.03, wallB * 0.4))
    }
}
