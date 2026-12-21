import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// The set never ends in view (`the-wall-of-a-lit-set-never-ends-in-view-when-th`):
/// every line of sight of a camera swung, tipped and pulled about lands on
/// the wall or the floor, built or carried on.
@Suite("A lit set carries on past its built edges")
struct LitBackdropTests {
    static let canvas = CGSize(width: 1280, height: 720)

    static func scene(floor: SceneFloor?, view: SceneCamera?) -> LitScene {
        var light = SceneLight(angle: 140, altitude: 42, softness: 0.55, strength: 0.7)
        light.real = .area
        light.floor = floor
        return LitStage.scene(canvas: canvas, light: light, setPicture: "set", pieces: [], seconds: 0, view: view)
    }

    static func view(swing: Double = 0, tip: Double = 0, focal: Double? = 50, depth: Double = 0) -> SceneCamera {
        var view = SceneCamera()
        if let focal {
            view.lens = CameraLens()
            view.perspective = CameraLens.angleOfView(focalLength: focal)
        }
        view.swing = swing
        view.tip = tip
        view.depth = depth
        return view
    }

    /// The way a pixel looks, `x` and `y` from -1 to 1.
    static func ray(_ camera: LitCamera, _ x: Double, _ y: Double) -> Vec3 {
        let (f, r, u) = camera.basis
        let half = tan(camera.fieldOfView * .pi / 360)
        return (f + r * (x * half * canvas.width / canvas.height) + u * (y * half)).normalized
    }

    static let floors: [SceneFloor?] = [nil, SceneFloor(gloss: 0, colorHex: "#B08040"),
                                        SceneFloor(gloss: 0, colorHex: "#B08040", sweep: 0.25)]

    @Test func everyLineOfSightLandsOnTheSetFromAnyCameraInReach() throws {
        for floor in Self.floors {
            for swing in stride(from: -45.0, through: 45, by: 15) {
                for tip in stride(from: -30.0, through: 30, by: 10) {
                    for focal in [18.0, 24, 50, 200] {
                        for depth in [-900.0, 0, 200] {
                            let scene = Self.scene(floor: floor, view: Self.view(swing: swing, tip: tip, focal: focal, depth: depth))
                            let drop = try #require(scene.backdrop)
                            for x in stride(from: -1.0, through: 1, by: 0.25) {
                                for y in stride(from: -1.0, through: 1, by: 0.25) {
                                    let met = drop.meet(from: scene.camera.position, along: Self.ray(scene.camera, x, y))
                                    #expect(met != nil, "swing \(swing) tip \(tip) lens \(focal) depth \(depth) at \(x), \(y)")
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    @Test func itLiesOnTheBuiltWallAndFloorWhereTheyAre() throws {
        for floor in Self.floors {
            let scene = Self.scene(floor: floor, view: nil)
            let drop = try #require(scene.backdrop)
            let eye = scene.camera.position
            for x in stride(from: -0.99, through: 0.99, by: 0.09) {
                for y in stride(from: -0.99, through: 0.99, by: 0.09) {
                    let d = Self.ray(scene.camera, x, y)
                    let met = try #require(drop.meet(from: eye, along: d))
                    let p = eye + d * met.distance
                    // Straight on, never past the wall's ends.
                    #expect(abs(p.x) <= drop.halfWidth && p.y <= drop.halfHeight)
                    let top = drop.floorTop ?? -.infinity
                    if p.y > top + max(drop.lip, 1e-4) {
                        #expect(abs(p.z) < 1e-6 && !met.isFloor && met.normal == Vec3(0, 0, 1))
                    } else if p.z > drop.sweep + 1e-6 {
                        #expect(abs(p.y - top) < 1e-6 && met.isFloor && met.normal.y > 0.9999)
                    } else if p.y < top + drop.sweep {
                        // On the curve: its own radius from its middle.
                        let r = hypot(p.z - drop.sweep, p.y - top - drop.sweep)
                        #expect(abs(r - drop.sweep) < 1e-5 && met.isFloor)
                        #expect(abs(met.normal.length - 1) < 1e-9)
                    }
                }
            }
        }
    }

    @Test func theCurveItCarriesOnIsTheOneTheFloorIsBuiltWith() throws {
        let scene = Self.scene(floor: SceneFloor(gloss: 0, sweep: 0.25), view: nil)
        let drop = try #require(scene.backdrop)
        let floor = try #require(scene.solids.first { $0.name == LitStage.floorName })
        let mesh = try #require(LitStage.sweepMesh(for: floor))
        guard case let .mesh(_, size) = floor.shape else { Issue.record("no mesh"); return }
        let top = try #require(drop.floorTop)
        // Every point of the built sweep's face is on it, to a millimetre.
        var checked = 0
        for (p, n) in zip(mesh.positions, mesh.normals) where n.y > 0.3 && n.z > 0.3 {
            let at = floor.position + Vec3(Double(p.x), Double(p.y), Double(p.z))
            let eye = Vec3(0, top + 1.2, 4)
            let d = (Vec3(at.x * 0.5, at.y, at.z) - eye).normalized
            let met = try #require(drop.meet(from: eye, along: d))
            let hit = eye + d * met.distance
            #expect((hit - Vec3(at.x * 0.5, at.y, at.z)).length < 0.004, "\(hit) \(at)")
            checked += 1
        }
        #expect(checked > 10, "\(size)")
    }

    @Test func farOffTheWallBendsRoundTowardTheViewerWithNoCorner() throws {
        let drop = try #require(Self.scene(floor: nil, view: nil).backdrop)
        // The way it faces turns smoothly from the wall's to the side's.
        var last = Vec3(0, 0, 1)
        for angle in stride(from: 0.0, through: 120, by: 0.25) {
            let a = angle * .pi / 180
            let met = try #require(drop.meet(from: Vec3(0, 0, 5), along: Vec3(sin(a), 0, -cos(a))))
            #expect((met.normal - last).length < 0.06, "a corner at \(angle)")
            last = met.normal
        }
        #expect(last.x < -0.999)
    }

    @Test func itSaysWhichCamerasLookPastTheBuiltWall() throws {
        func within(_ view: SceneCamera?) throws -> Bool {
            let scene = Self.scene(floor: nil, view: view)
            return try #require(scene.backdrop).isAllThatShows(to: scene.camera, aspect: 1280.0 / 720)
        }
        #expect(try within(nil))
        #expect(try within(Self.view()) && within(Self.view(focal: 24)) && within(Self.view(depth: 200)))
        #expect(try !within(Self.view(swing: 5)) && !within(Self.view(tip: -5)) && !within(Self.view(depth: -200)))
    }

    @Test func aSetWithAGlassFloorHasOnlyItsWallCarriedOn() throws {
        guard let glass = NaturalMaterial.allCases.first(where: { $0.material(tintHex: nil).transmission > 0 }) else { return }
        let drop = try #require(Self.scene(floor: SceneFloor(material: glass), view: nil).backdrop)
        #expect(drop.floorTop == nil && drop.floor == nil)
    }
}
