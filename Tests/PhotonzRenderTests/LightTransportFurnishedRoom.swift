import CoreGraphics
import Foundation
import SceneKit
import Testing
import PhotonzCore
@testable import PhotonzRender

/// The look bar's set (triage, 2026-12-07: judge the look on a furnished
/// room, not an empty box): the sun-through-a-window room with things in
/// it a person would believe, a plank floor, a table under the print with a
/// laptop and a mug on it, a chair, a shelf of books, a rug, a skirting
/// board and a window sill. Built from plain boxes and cylinders, every one
/// a real solid the light lands on, is blocked by and bounces off; the
/// furniture is one mesh, so the tracer meets it through its search
/// structure rather than one box at a time.
enum LitFurnishedRoom {

    /// A small seeded random source, so the room is the same every run.
    struct Seeded {
        var state: UInt64
        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double((state >> 33) & 0xFFFFFF) / Double(0xFFFFFF)
        }
        mutating func between(_ a: Double, _ b: Double) -> Double { a + (b - a) * next() }
    }

    static func material(_ hex: String, roughness: Double, clearcoat: Double = 0, metalness: Double = 0)
        -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        let v = UInt32(hex.dropFirst(), radix: 16) ?? 0
        m.diffuse.contents = CGColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                                     blue: CGFloat(v & 0xFF) / 255, alpha: 1)
        m.roughness.contents = NSNumber(value: roughness)
        m.metalness.contents = NSNumber(value: metalness)
        m.clearCoat.contents = NSNumber(value: clearcoat)
        return m
    }

    static func box(_ size: Vec3, at p: Vec3, _ m: SCNMaterial, chamfer: Double = 0.004,
                    turn: Double = 0, into root: SCNNode) {
        let b = SCNBox(width: size.x, height: size.y, length: size.z, chamferRadius: min(chamfer, size.y / 2.1))
        b.chamferSegmentCount = chamfer > 0.006 ? 3 : 1
        b.materials = [m]
        let node = SCNNode(geometry: b)
        node.simdPosition = SIMD3(Float(p.x), Float(p.y), Float(p.z))
        node.eulerAngles.y = CGFloat(turn * .pi / 180)
        root.addChildNode(node)
    }

    static func cylinder(radius: Double, height: Double, at p: Vec3, _ m: SCNMaterial, into root: SCNNode) {
        let c = SCNCylinder(radius: radius, height: height)
        c.radialSegmentCount = 32
        c.materials = [m]
        let node = SCNNode(geometry: c)
        node.simdPosition = SIMD3(Float(p.x), Float(p.y), Float(p.z))
        root.addChildNode(node)
    }

    /// The furniture, all in the room's own coordinates (metres; the
    /// window's wall stands at x = -2.6, the back wall's face at z = -3.55).
    static func furniture() -> SCNNode {
        let root = SCNNode()
        var rng = Seeded(state: 0x5EED_F00D)

        // A plank floor, laid away from the camera, joints staggered, every
        // board its own tone and polish.
        let tones = ["#8A6A4C", "#7C5D42", "#94735A", "#6F5239", "#86664A", "#7E6248"]
        let env = ProcessInfo.processInfo.environment
        let polish = Double(env["PHOTONZ_FLOOR_COAT"] ?? "") ?? 0.35
        let boards = tones.map { material($0, roughness: 0.42 + (0.35 - polish) * 0.6, clearcoat: polish) }
        let worn = tones.map { material($0, roughness: 0.62 + (0.35 - polish) * 0.4, clearcoat: polish * 0.5) }
        let plank = 0.15, gap = 0.004, near = 4.2, far = -3.55
        var x = -2.5
        while x < 5.4 {
            var z = far + rng.between(-1.4, 0)
            while z < near {
                let length = rng.between(1.2, 2.4)
                let from = max(z, far), to = min(z + length, near)
                if to - from > 0.05 {
                    let pick = Int(rng.next() * Double(tones.count)) % tones.count
                    box(Vec3(plank - gap, 0.02, to - from - gap), at: Vec3(x + plank / 2, 0.01, (from + to) / 2),
                        rng.next() < 0.3 ? worn[pick] : boards[pick], chamfer: 0.0025, into: root)
                }
                z += length
            }
            x += plank
        }

        // Skirting board along the back wall, and a deep sill under the window.
        let paint = material("#E6E0D6", roughness: 0.38, clearcoat: 0.25)
        box(Vec3(8.0, 0.14, 0.022), at: Vec3(1.4, 0.09, -3.54), paint, into: root)
        box(Vec3(0.022, 0.14, 7.6), at: Vec3(-2.5, 0.09, 0.3), paint, into: root)
        box(Vec3(0.24, 0.035, 3.0), at: Vec3(-2.42, 0.985, -0.8), paint, chamfer: 0.008, into: root)

        // A rug in the middle of the floor.
        let rug = material("#6A3F36", roughness: 1)
        box(Vec3(2.4, 0.012, 1.7), at: Vec3(1.1, 0.026, -0.4), rug, chamfer: 0.005, into: root)
        let rugBorder = material("#A89577", roughness: 1)
        box(Vec3(2.28, 0.013, 1.58), at: Vec3(1.1, 0.0265, -0.4), rugBorder, chamfer: 0.004, into: root)
        box(Vec3(2.2, 0.014, 1.5), at: Vec3(1.1, 0.027, -0.4), rug, chamfer: 0.004, into: root)

        // A table under the print, in the low sun's path.
        let walnut = material("#5B3F2C", roughness: 0.34, clearcoat: 0.45)
        let table = Vec3(0.95, 0.76, -2.85)
        box(Vec3(1.6, 0.04, 0.72), at: table, walnut, chamfer: 0.012, into: root)
        for dx in [-0.74, 0.74] {
            for dz in [-0.31, 0.31] {
                box(Vec3(0.05, 0.74, 0.05), at: Vec3(table.x + dx, 0.37, table.z + dz), walnut, chamfer: 0.008,
                    into: root)
            }
        }
        // A mug and a stack of books on it.
        let glaze = material("#EDE9E2", roughness: 0.12, clearcoat: 0.9)
        cylinder(radius: 0.045, height: 0.1, at: Vec3(table.x + 0.48, 0.83, table.z + 0.12), glaze, into: root)
        let coffee = material("#2B1A10", roughness: 0.05, clearcoat: 1)
        cylinder(radius: 0.039, height: 0.002, at: Vec3(table.x + 0.48, 0.865, table.z + 0.12), coffee, into: root)
        var stackY = 0.78
        for (i, hex) in ["#2F4A5C", "#9C8A62", "#6B2E2A"].enumerated() {
            let h = rng.between(0.025, 0.04)
            box(Vec3(0.26 - Double(i) * 0.02, h, 0.19), at: Vec3(table.x - 0.55, stackY + h / 2, table.z + 0.05),
                material(hex, roughness: 0.7), chamfer: 0.004, turn: rng.between(-8, 8), into: root)
            stackY += h
        }

        // A chair pulled out from the table, turned a little.
        let chair = SCNNode()
        let oak = material("#7A5636", roughness: 0.45, clearcoat: 0.3)
        box(Vec3(0.44, 0.035, 0.42), at: Vec3(0, 0.46, 0), oak, chamfer: 0.01, into: chair)
        for dx in [-0.19, 0.19] {
            for dz in [-0.18, 0.18] {
                box(Vec3(0.035, 0.46, 0.035), at: Vec3(dx, 0.23, dz), oak, chamfer: 0.006, into: chair)
            }
            box(Vec3(0.035, 0.46, 0.035), at: Vec3(dx, 0.7, 0.19), oak, chamfer: 0.006, into: chair)
        }
        box(Vec3(0.42, 0.09, 0.025), at: Vec3(0, 0.88, 0.19), oak, chamfer: 0.008, into: chair)
        box(Vec3(0.42, 0.05, 0.02), at: Vec3(0, 0.66, 0.19), oak, chamfer: 0.006, into: chair)
        chair.simdPosition = SIMD3(Float(table.x + 0.2), 0, Float(table.z + 0.78))
        chair.eulerAngles.y = CGFloat(-14 * Double.pi / 180)
        root.addChildNode(chair)

        // A shelf of books against the back wall, right of the table.
        let shelfWood = material("#3E2C20", roughness: 0.5, clearcoat: 0.2)
        let shelf = (x: 3.1, width: 1.1, depth: 0.32, height: 2.0)
        let shelfZ = -3.55 + shelf.depth / 2
        for side in [-1.0, 1.0] {
            box(Vec3(0.03, shelf.height, shelf.depth),
                at: Vec3(shelf.x + side * (shelf.width / 2 - 0.015), shelf.height / 2, shelfZ), shelfWood, into: root)
        }
        let cloth = ["#5A2D2A", "#2E4057", "#6E6A4F", "#8C6E3F", "#3F5A4A", "#B9AE96", "#4B3A52", "#9A4E3A",
                     "#2B2B2B", "#C7B99B", "#5C6F7E"].map { material($0, roughness: 0.75, clearcoat: 0.05) }
        let levels = [0.02, 0.5, 0.98, 1.46, 1.96]
        for (i, y) in levels.enumerated() {
            box(Vec3(shelf.width - 0.06, 0.03, shelf.depth), at: Vec3(shelf.x, y + 0.015, shelfZ), shelfWood,
                into: root)
            guard i < levels.count - 1 else { continue }
            var bx = shelf.x - shelf.width / 2 + 0.05
            let end = shelf.x + shelf.width / 2 - 0.05 - rng.between(0.0, 0.25)
            while bx < end {
                let w = rng.between(0.022, 0.055), h = rng.between(0.2, 0.33), d = rng.between(0.17, 0.24)
                if bx + w > end { break }
                box(Vec3(w, h, d), at: Vec3(bx + w / 2, y + 0.03 + h / 2, -3.55 + 0.02 + d / 2),
                    cloth[Int(rng.next() * Double(cloth.count)) % cloth.count], chamfer: 0.003, into: root)
                bx += w + rng.between(0.0, 0.006)
            }
        }

        // The print's frame: dark wood round a pale mat, hung over the table.
        let frame = material("#231A14", roughness: 0.4, clearcoat: 0.5)
        let mat = material("#ECE7DD", roughness: 0.9)
        let p = printCentre, w = printSize.x + 0.16, h = printSize.y + 0.16
        box(Vec3(w + 0.1, h + 0.1, 0.02), at: Vec3(p.x, p.y, -3.535), frame, chamfer: 0.006, into: root)
        box(Vec3(w, h, 0.02), at: Vec3(p.x, p.y, -3.525), mat, chamfer: 0.001, into: root)
        for (dx, dy, sx, sy) in [(0.0, h / 2 + 0.025, w + 0.1, 0.05), (0.0, -h / 2 - 0.025, w + 0.1, 0.05),
                                 (w / 2 + 0.025, 0.0, 0.05, h), (-w / 2 - 0.025, 0.0, 0.05, h)] {
            box(Vec3(sx, sy, 0.045), at: Vec3(p.x + dx, p.y + dy, -3.52), frame, chamfer: 0.008, into: root)
        }
        return root
    }

    static let printCentre = Vec3(0.95, 1.78, -3.5)
    static let printSize = Vec3(1.25, 0.8, 0.01)

    /// The laptop on the table (the walks' own model file), its screen
    /// showing `picture`.
    static func laptop(showing picture: CGImage?) throws -> LitMesh {
        let here = URL(fileURLWithPath: #filePath)
        let file = here.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Scripts/playtest/fixtures/models/plain-laptop.usdz")
        let mesh = try #require(LitMesh.make(modelData: Data(contentsOf: file), fileExtension: "usdz"))
        return picture.map { mesh.dressed(screens: ["Screen": $0]) } ?? mesh
    }

    /// The meshes the scene names.
    static func meshes(picture: CGImage?) throws -> [String: LitMesh] {
        let root = furniture()
        SCNTransaction.flush()
        let mesh = try #require(LitMesh.make(from: root))
        return ["furniture": mesh, "laptop": try laptop(showing: picture)]
    }

    /// The furniture's bounds in the room, so its mesh (centred on its own
    /// middle) stands where it was built.
    static let furnitureBounds: (centre: Vec3, size: Vec3) = {
        let root = furniture()
        SCNTransaction.flush()
        let (lo, hi) = root.boundingBox
        let a = Vec3(Double(lo.x), Double(lo.y), Double(lo.z)), b = Vec3(Double(hi.x), Double(hi.y), Double(hi.z))
        return ((a + b) * 0.5, b - a)
    }()

    /// The sunlit room, furnished. `sunFrom` points at the sun.
    static func scene(sunFrom: Vec3, seconds: Double = 0, picture: String = "app") -> LitScene {
        var scene = LitStudio.windowScene(sunFrom: sunFrom, seconds: seconds, picture: picture)
        // The bench and the big leaning print give way to the furniture and
        // a framed print on the wall; the floor under the planks goes dark,
        // the colour of the gaps between them.
        let env = ProcessInfo.processInfo.environment
        func n(_ k: String, _ d: Double) -> Double { Double(env[k] ?? "") ?? d }
        scene.solids.removeAll { $0.name == "Bench" || $0.name == "Screenshot" }
        if let floor = scene.solids.firstIndex(where: { $0.name == "Floor" }) {
            scene.solids[floor].material = LitMaterial(colorHex: "#1E1814", roughness: 0.9)
        }
        scene.solids.append(.box(size: printSize, at: printCentre + Vec3(0, 0, 0.005), bevel: 0.001,
                                 material: LitMaterial(colorHex: "#FFFFFF", roughness: 0.25, clearcoat: 0.6),
                                 name: "Print", pictureName: picture))
        let f = furnitureBounds
        scene.solids.append(LitSolid(name: "Furniture", shape: .mesh("furniture", size: f.size), position: f.centre,
                                     material: LitMaterial(colorHex: "#FFFFFF")))
        scene.solids.append(LitSolid(name: "Laptop", shape: .mesh("laptop", size: Vec3(0.34, 0.22, 0.24)),
                                     position: Vec3(0.78, 0.78 + 0.11, -2.82), rotation: Vec3(0, 18, 0),
                                     material: LitMaterial(colorHex: "#B8BBC0", roughness: 0.3, metalness: 0.9)))
        // A lattice window, twelve panes, so its bars cut the sunlight into
        // separate shafts in the air; thinner air and a stronger sun keep
        // the air outside the shafts dark.
        scene.solids.removeAll { $0.name == "Bar" || $0.name == "Bar 2" }
        let barMat = LitMaterial(colorHex: "#CFC6BA", roughness: 0.9)
        let bar = n("PHOTONZ_BAR", 0.14)
        for k in 1...3 {
            let z = -2.2 + 2.8 * Double(k) / 4
            scene.solids.append(.box(size: Vec3(0.11, 2.0, bar), at: Vec3(-2.6, 2.0, z), material: barMat,
                                     name: "Mullion \(k)"))
        }
        for k in 1...2 {
            let y = 1.0 + 2.0 * Double(k) / 3
            scene.solids.append(.box(size: Vec3(0.11, bar, 2.8), at: Vec3(-2.6, y, -0.8), material: barMat,
                                     name: "Transom \(k)"))
        }
        scene.lights[0].intensity = n("PHOTONZ_SUN_I", 70)
        scene.lights[0].size = n("PHOTONZ_SUN_SIZE", 1.2)
        scene.air.density = n("PHOTONZ_AIR", 0.35)
        scene.air.dust = n("PHOTONZ_DUST", 0.07)
        scene.backgroundIntensity = n("PHOTONZ_SKY", 3)
        scene.lens.exposure = n("PHOTONZ_EXPOSURE", -0.6)
        scene.camera = LitCamera(position: Vec3(n("PHOTONZ_CAM_X", 2.1), n("PHOTONZ_CAM_Y", 1.3), n("PHOTONZ_CAM_Z", 1.0)),
                                 target: Vec3(n("PHOTONZ_TGT_X", 0.3), n("PHOTONZ_TGT_Y", 1.0), -2.9),
                                 fieldOfView: n("PHOTONZ_FOV", 50))
        scene.lens.bloom = n("PHOTONZ_BLOOM", scene.lens.bloom)
        scene.air.forwardScatter = n("PHOTONZ_G", scene.air.forwardScatter)
        scene.air.wisps = n("PHOTONZ_WISPS", scene.air.wisps)
        scene.lens.vignette = 0.45
        scene.lens.grain = 0.35
        return scene
    }
}

/// Writes the furnished room out, for the blind look ranking. Off unless
/// `PHOTONZ_LIGHT_DUMP` names a folder.
@Suite("Real light, a furnished room", .serialized,
       .enabled(if: ProcessInfo.processInfo.environment["PHOTONZ_LIGHT_DUMP"] != nil))
struct LightTransportFurnishedRoomTests {

    @Test func still() throws {
        let lt = try #require(LightTransport())
        let size = CGSize(width: 1280, height: 720)
        let picture = LightTransportDumpTests.appPicture()
        let meshes = try LitFurnishedRoom.meshes(picture: picture)
        var pictures: [String: CGImage] = [:]
        if let picture { pictures["app"] = picture }
        let env = ProcessInfo.processInfo.environment
        let sun = Vec3(Double(env["PHOTONZ_SUN_X"] ?? "") ?? -0.78, Double(env["PHOTONZ_SUN_Y"] ?? "") ?? 0.26,
                       Double(env["PHOTONZ_SUN_Z"] ?? "") ?? 0.6)
        let scene = LitFurnishedRoom.scene(sunFrom: sun)
        let frame = try #require(lt.render(scene, size: size, quality: LightTransportDumpTests.quality(),
                                           pictures: pictures, meshes: meshes), "\(lt.lastFailure ?? "")")
        print("[light] furnished: gpu \(Int(frame.gpuMS)) ms, wall \(Int(frame.wallMS)) ms, "
              + "\(meshes["furniture"]?.triangleCount ?? 0) furniture triangles")
        LightTransportDumpTests.write(frame.image, "furnished.png")
    }

    /// The sun moving across the furnished room, frame by frame, into
    /// `<folder>/furnished-sun/f0000.png` (`PHOTONZ_LIGHT_REEL=1`).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PHOTONZ_LIGHT_REEL"] == "1"))
    func reel() throws {
        let lt = try #require(LightTransport())
        let size = CGSize(width: 1280, height: 720)
        let q = LightTransport.Quality(samples: 32, airSteps: 80, bounces: 2, samplesPerPass: 8)
        let picture = LightTransportDumpTests.appPicture()
        let meshes = try LitFurnishedRoom.meshes(picture: picture)
        var pictures: [String: CGImage] = [:]
        if let picture { pictures["app"] = picture }
        let frames = 120, fps = 30.0
        var total = 0.0
        for i in 0..<frames {
            let t = LightTransportDumpTests.ease(Double(i) / Double(frames - 1))
            let sun = Vec3(-0.84 + 0.12 * t, 0.22 + 0.08 * t, 0.42 + 0.3 * t)
            let scene = LitFurnishedRoom.scene(sunFrom: sun, seconds: Double(i) / fps)
            let frame = try #require(lt.render(scene, size: size, quality: q, pictures: pictures, meshes: meshes),
                                     "\(lt.lastFailure ?? "")")
            total += frame.wallMS
            LightTransportDumpTests.write(frame.image, "furnished-sun/f\(String(format: "%04d", i)).png")
        }
        print(String(format: "[light] reel furnished-sun: %d frames, %.0f ms a frame", frames, total / Double(frames)))
    }
}
