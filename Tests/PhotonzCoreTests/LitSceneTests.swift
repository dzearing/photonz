import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// The scene a real-light render is made from (`real-light-a-scene-rendered-
/// by-modelled-light-wi`): pieces as solids with materials, lights placed in
/// the room, the air between them, and the camera looking at it.
@Suite("Lit scene")
struct LitSceneTests {

    // MARK: Vectors

    @Test func vectorArithmetic() {
        let a = Vec3(1, 2, 3), b = Vec3(4, -1, 0.5)
        #expect(a + b == Vec3(5, 1, 3.5))
        #expect(a - b == Vec3(-3, 3, 2.5))
        #expect(a * 2 == Vec3(2, 4, 6))
        #expect(a.dot(b) == 4 - 2 + 1.5)
        #expect(Vec3(1, 0, 0).cross(Vec3(0, 1, 0)) == Vec3(0, 0, 1))
        #expect(abs(Vec3(3, 4, 0).length - 5) < 1e-12)
        #expect(abs(Vec3(3, 4, 0).normalized.length - 1) < 1e-12)
        #expect(Vec3.zero.normalized == Vec3.zero)
    }

    // MARK: Camera

    @Test func theCameraSeesWhatItLooksAtInTheMiddle() throws {
        let camera = LitCamera(position: Vec3(0, 1, 5), target: Vec3(0, 1, 0), fieldOfView: 40)
        let p = try #require(camera.project(Vec3(0, 1, 0), in: CGSize(width: 1920, height: 1080)))
        #expect(abs(p.x - 960) < 1e-9)
        #expect(abs(p.y - 540) < 1e-9)
    }

    @Test func projectionIsTopLeftOriginWithYDown() throws {
        let camera = LitCamera(position: Vec3(0, 0, 5), target: .zero, fieldOfView: 40)
        let size = CGSize(width: 1000, height: 500)
        let up = try #require(camera.project(Vec3(0, 1, 0), in: size))
        let right = try #require(camera.project(Vec3(1, 0, 0), in: size))
        #expect(up.y < 250, "a point above the target is higher on screen (smaller y)")
        #expect(right.x > 500)
        // The vertical field of view is the frame's height: a point at the
        // top edge of the view lands on y = 0.
        let edge = 5 * tan(20 * Double.pi / 180)
        let top = try #require(camera.project(Vec3(0, edge, 0), in: size))
        #expect(abs(top.y) < 1e-6)
    }

    @Test func aPointBehindTheCameraHasNoPlaceOnScreen() {
        let camera = LitCamera(position: Vec3(0, 0, 5), target: .zero, fieldOfView: 40)
        #expect(camera.project(Vec3(0, 0, 9), in: CGSize(width: 100, height: 100)) == nil)
    }

    @Test func aRayThroughAProjectedPixelPassesThroughThePoint() throws {
        let camera = LitCamera(position: Vec3(2, 3, 7), target: Vec3(0, 1, 0), fieldOfView: 35)
        let size = CGSize(width: 1280, height: 720)
        let point = Vec3(0.7, 1.4, -0.3)
        let pixel = try #require(camera.project(point, in: size))
        let ray = camera.ray(through: pixel, in: size)
        let toPoint = (point - camera.position).normalized
        #expect((ray - toPoint).length < 1e-9)
    }

    // MARK: Lights

    @Test func aSpotlightIsFullInsideItsConeAndDarkOutside() {
        let spot = LitLight.spot(at: Vec3(0, 4, 0), aimedAt: .zero, coneAngle: 30, softEdge: 0.2)
        #expect(spot.coneFactor(toward: Vec3(0, 0, 0)) == 1)
        #expect(spot.coneFactor(toward: Vec3(0.2, 0, 0)) == 1)
        // 15 degrees off the axis is the cone's edge; well past it is dark.
        #expect(spot.coneFactor(toward: Vec3(4 * tan(25 * Double.pi / 180), 0, 0)) == 0)
        let edge = spot.coneFactor(toward: Vec3(4 * tan(14 * Double.pi / 180), 0, 0))
        #expect(edge > 0 && edge < 1, "inside the soft edge is part lit, got \(edge)")
    }

    @Test func anOmniAndASunLightEveryDirection() {
        let bulb = LitLight.omni(at: Vec3(0, 2, 0))
        #expect(bulb.coneFactor(toward: Vec3(5, -3, 2)) == 1)
        let sun = LitLight.sun(from: Vec3(1, 1, 0))
        #expect(sun.coneFactor(toward: .zero) == 1)
        #expect((sun.direction - Vec3(-1, -1, 0).normalized).length < 1e-12)
    }

    @Test func lightColourReadsItsHex() {
        let light = LitLight.omni(at: .zero, colorHex: "#FF8000")
        #expect(abs(light.rgb.x - 1) < 1e-9)
        #expect(abs(light.rgb.y - 128.0 / 255) < 1e-9)
        #expect(light.rgb.z == 0)
    }

    // MARK: Shadows, predicted

    /// Where a point's shadow from a light lands on a plane: the line from the
    /// light through the point, met with the plane. This is what the render's
    /// measured shadow must agree with when the light moves.
    @Test func aPointsShadowFallsOnTheLineFromTheLightThroughIt() throws {
        let light = LitLight.omni(at: Vec3(0, 4, 0))
        let floor = LitPlane(point: .zero, normal: Vec3(0, 1, 0))
        let shadow = try #require(light.shadow(of: Vec3(1, 2, 0), on: floor))
        #expect((shadow - Vec3(2, 0, 0)).length < 1e-12)
        // A point above the light throws no shadow down.
        #expect(light.shadow(of: Vec3(1, 5, 0), on: floor) == nil)
    }

    @Test func theSunsShadowsAreParallel() throws {
        let sun = LitLight.sun(from: Vec3(1, 1, 0))
        let floor = LitPlane(point: .zero, normal: Vec3(0, 1, 0))
        let a = try #require(sun.shadow(of: Vec3(0, 1, 0), on: floor))
        let b = try #require(sun.shadow(of: Vec3(3, 1, 0), on: floor))
        #expect((a - Vec3(-1, 0, 0)).length < 1e-12)
        #expect((b - a - Vec3(3, 0, 0)).length < 1e-12)
    }

    // MARK: Solids

    @Test func aSolidMapsPointsIntoItsOwnFrame() {
        var card = LitSolid.box(size: Vec3(2, 1, 0.1), at: Vec3(1, 0.5, 0))
        card.rotation = Vec3(0, 90, 0)
        // Turned a quarter about y, the solid's own +x points along world -z.
        let local = card.toLocal(Vec3(1, 0.5, -1))
        #expect((local - Vec3(1, 0, 0)).length < 1e-9)
        #expect((card.toWorld(Vec3(1, 0, 0)) - Vec3(1, 0.5, -1)).length < 1e-9)
    }

    @Test func aSolidCanBeStoodFacingAWay() {
        for (front, up) in [(Vec3(1, 0.3, 0.5), Vec3(0, 1, 0)), (Vec3(-0.2, -0.9, 0.4), Vec3(0, 0, 1)),
                            (Vec3(0, 0, 1), Vec3(0, 1, 0)), (Vec3(0.6, 0, -0.8), Vec3(0.1, 1, 0.2))] {
            var s = LitSolid.box(size: Vec3(1, 1, 1), at: Vec3(1, 2, 3))
            s.rotation = LitSolid.rotation(facing: front, up: up)
            let n = s.toWorld(Vec3(0, 0, 1)) - s.position
            #expect((n - front.normalized).length < 1e-9, "front \(front) came out \(n)")
            let top = s.toWorld(Vec3(0, 1, 0)) - s.position
            #expect(top.dot(front.normalized).magnitude < 1e-9)
            #expect(top.dot(up) > 0)
        }
    }

    @Test func aMaterialStaysInRange() {
        let wild = LitMaterial(colorHex: "#FFFFFF", roughness: 3, metalness: -1, clearcoat: 9, transmission: 2)
        let b = wild.bounded
        #expect(b.roughness == 1 && b.metalness == 0 && b.clearcoat == 1 && b.transmission == 1)
        #expect(LitMaterial(colorHex: "#FFFFFF", roughness: 0).bounded.roughness == LitMaterial.smoothest)
    }

    // MARK: Glass

    @Test func lightBendsIntoGlassBySnellsLaw() throws {
        // 30 degrees in air bends to asin(sin 30 / 1.5) = 19.47 degrees in glass.
        let inside = try #require(LitGlass.refract(Vec3(sin(.pi / 6), -cos(.pi / 6), 0), normal: Vec3(0, 1, 0),
                                                   from: 1, into: LitGlass.ior))
        let angle = asin(inside.x) * 180 / .pi
        #expect(abs(angle - 19.4712) < 1e-3, "bent to \(angle) degrees")
        #expect(inside.y < 0)
        // Leaving at a steep angle, glass reflects it all back in.
        #expect(LitGlass.refract(Vec3(sin(1.0), -cos(1.0), 0), normal: Vec3(0, 1, 0), from: LitGlass.ior, into: 1) == nil)
    }

    @Test func aTiltedPaneShiftsWhatIsBehindItSideways() {
        // Square on, nothing shifts; tilted, the shift grows with the tilt
        // and the thickness: t sin i (1 - cos i / sqrt(n^2 - sin^2 i)).
        #expect(LitGlass.sidewaysShift(thickness: 0.3, tiltDegrees: 0) == 0)
        let shift = LitGlass.sidewaysShift(thickness: 0.3, tiltDegrees: 45)
        #expect(abs(shift - 0.0987) < 5e-4, "shifted \(shift) m")
        #expect(LitGlass.sidewaysShift(thickness: 0.6, tiltDegrees: 45) > shift * 1.99)
        #expect(LitGlass.sidewaysShift(thickness: 0.3, tiltDegrees: 60) > shift)
    }

    @Test func glassReflectsMoreAtAGlance() {
        let squareOn = LitGlass.reflectance(cosine: 1, from: 1, into: LitGlass.ior)
        #expect(abs(squareOn - 0.04) < 1e-3)
        #expect(LitGlass.reflectance(cosine: 0.1, from: 1, into: LitGlass.ior) > 0.4)
        #expect(LitGlass.reflectance(cosine: 0.3, from: LitGlass.ior, into: 1) == 1)
    }

    @Test func aMaterialIsGlassOnlyWhenLightPassesThroughIt() {
        #expect(LitMaterial.glass().transmission == 1)
        #expect(LitMaterial.glass().isGlass)
        #expect(!LitMaterial(colorHex: "#FFFFFF").isGlass)
    }

    // MARK: Motes

    @Test func motesAreTheSameForTheSameMomentAndDrift() {
        let air = LitAir(density: 0.3, dust: 0.5)
        let box = LitBounds(min: Vec3(-2, 0, -2), max: Vec3(2, 3, 2))
        let a = air.motes(in: box, atSeconds: 1)
        let again = air.motes(in: box, atSeconds: 1)
        let later = air.motes(in: box, atSeconds: 1.5)
        #expect(a == again)
        #expect(!a.isEmpty)
        #expect(a.count == later.count)
        let moved = zip(a, later).map { ($0.position - $1.position).length }
        #expect(moved.allSatisfy { $0 > 0 && $0 < 0.2 }, "motes drift slowly, a little each moment")
        #expect(a.allSatisfy { box.contains($0.position) })
        #expect(LitAir(density: 0.3, dust: 0).motes(in: box, atSeconds: 1).isEmpty)
        #expect(LitAir(density: 0.3, dust: 1).motes(in: box, atSeconds: 1).count > a.count,
                "more dust is more motes")
    }

    /// Real dust in a beam is mostly faint specks with a few bright glints,
    /// not a field of equally bright dots (the blind look ranking of
    /// 2026-12-06 read ours as "pasted dots"): the brightest twentieth of the
    /// motes shine many times brighter than the middle one.
    @Test func mostMotesAreFaintAndAFewGlint() {
        let air = LitAir(density: 0.3, dust: 1)
        let box = LitBounds(min: Vec3(-3, 0, -3), max: Vec3(3, 3, 3))
        let sheens = air.motes(in: box, atSeconds: 2).map(\.sheen).sorted()
        #expect(sheens.count > 200)
        let median = sheens[sheens.count / 2]
        let top = sheens[sheens.count * 19 / 20]
        #expect(median < 0.2, "the middle mote is faint: \(median)")
        #expect(top > median * 5, "the brightest glint well above the middle: \(top) vs \(median)")
        #expect(sheens.allSatisfy { $0 >= 0 && $0 <= 1 })
    }

    /// A flake tumbles as it drifts, so it flashes and fades: the same mote
    /// shines differently a second later, and the dust as a whole does not.
    @Test func aMoteGlintsAsItTumbles() {
        let air = LitAir(density: 0.3, dust: 1)
        let box = LitBounds(min: Vec3(-3, 0, -3), max: Vec3(3, 3, 3))
        let a = air.motes(in: box, atSeconds: 2), b = air.motes(in: box, atSeconds: 3)
        let changed = zip(a, b).filter { abs($0.sheen - $1.sheen) > 0.05 }.count
        #expect(changed > a.count / 4, "\(changed) of \(a.count) motes changed their shine")
        let meanA = a.map(\.sheen).reduce(0, +) / Double(a.count)
        let meanB = b.map(\.sheen).reduce(0, +) / Double(b.count)
        #expect(abs(meanA - meanB) < meanA * 0.25, "the dust overall keeps its shine: \(meanA) vs \(meanB)")
    }

    // MARK: A scene on disk

    @Test func aSceneRoundTripsThroughJSON() throws {
        let scene = LitScene(
            camera: LitCamera(position: Vec3(0, 1.5, 6), target: Vec3(0, 1, 0), fieldOfView: 38),
            lights: [.spot(at: Vec3(-3, 4, 1), aimedAt: Vec3(1, 0, 0), coneAngle: 28, softEdge: 0.3),
                     .omni(at: Vec3(0, 2, 0)), .sun(from: Vec3(1, 2, 1)),
                     .area(at: Vec3(0, 3, -2), aimedAt: .zero, size: 1.2)],
            solids: [.box(size: Vec3(10, 0.1, 10), at: Vec3(0, -0.05, 0)),
                     .extrudedText("Ship", height: 1, depth: 0.3, bevel: 0.04, at: Vec3(0, 1, 0))],
            air: LitAir(density: 0.25, dust: 0.4))
        let data = try JSONEncoder().encode(scene)
        let back = try JSONDecoder().decode(LitScene.self, from: data)
        #expect(back == scene)
    }

    // MARK: The lens

    /// A camera's own marks, the corners falling off and a fine grain, are
    /// off unless a scene asks; a lens written before they existed reads
    /// back with both off.
    @Test func aLensFallsOffAndGrainsOnlyWhenAsked() throws {
        let plain = LitLens()
        #expect(plain.vignette == 0 && plain.grain == 0)
        let filmic = LitLens(bloom: 0.4, flare: 0.2, exposure: 0.3, vignette: 0.35, grain: 0.25)
        let back = try JSONDecoder().decode(LitLens.self, from: JSONEncoder().encode(filmic))
        #expect(back == filmic)
        let old = Data(#"{"bloom":0.3,"flare":0.5,"exposure":1}"#.utf8)
        let read = try JSONDecoder().decode(LitLens.self, from: old)
        #expect(read == LitLens(bloom: 0.3, flare: 0.5, exposure: 1))
        // Out of range is held to 0...1 where it is used.
        #expect(LitLens(vignette: 3, grain: -1).bounded.vignette == 1)
        #expect(LitLens(vignette: 3, grain: -1).bounded.grain == 0)
    }
}
