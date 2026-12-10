import CoreGraphics
import Foundation
import PhotonzCore

/// The scenes the real-light renderer is measured and filmed on. General
/// sets (a room, cards, a slab, a window in a wall), built from boxes and
/// words like any scene a person would make: nothing here is drawn by hand.
enum LitStudio {

    static let floorDark = LitMaterial(colorHex: "#8C8276", roughness: 0.3, metalness: 0, clearcoat: 0.45)
    static let floorMatte = LitMaterial(colorHex: "#5E554D", roughness: 1, metalness: 0, clearcoat: 0)
    static let wall = LitMaterial(colorHex: "#6A6058", roughness: 0.92)
    static let card = LitMaterial(colorHex: "#D8D2C8", roughness: 0.42, clearcoat: 0.25)

    /// A room: a floor, a back wall, two side walls and a ceiling, closed
    /// enough that a beam has dark air round it and the light it throws
    /// about has somewhere to land.
    static func room(floor: LitMaterial = floorDark, width: Double = 16, depth: Double = 18,
                     back: Double = -4.5) -> [LitSolid] {
        [
            .box(size: Vec3(width, 0.1, depth), at: Vec3(0, -0.05, 0), material: floor, name: "Floor"),
            .box(size: Vec3(width, 7, 0.1), at: Vec3(0, 3.5, back), material: wall, name: "Back wall"),
            .box(size: Vec3(0.1, 7, depth), at: Vec3(-width / 2, 3.5, 0), material: wall, name: "Left wall"),
            .box(size: Vec3(0.1, 7, depth), at: Vec3(width / 2, 3.5, 0), material: wall, name: "Right wall"),
            .box(size: Vec3(width, 0.1, depth), at: Vec3(0, 7, 0), material: wall, name: "Ceiling"),
        ]
    }

    // MARK: A spotlight through dusty air with three cards in the beam

    static let spotPosition = Vec3(-3.9, 3.6, 0.0)
    static let spotAim = Vec3(1.7, -0.2, -1.0)
    static var beam: Vec3 { (spotAim - spotPosition).normalized }
    /// Square to the beam, across the picture: the way the cards are spread.
    static var across: Vec3 { beam.cross(Vec3(0, 0, 1)).normalized }
    /// How far down the beam the cards hang, and how far apart.
    static let cardDistance = 3.0
    static let cardSpacing = 0.42
    static let cardSize = Vec3(0.26, 1.2, 0.03)
    static func cardCentre(_ k: Int) -> Vec3 {
        spotPosition + beam * cardDistance + across * (Double(k - 1) * cardSpacing)
    }
    /// Each card faces the light, turned 35 degrees toward the camera so its
    /// lit face shows; its long side runs into the picture, so the shadow it
    /// leaves in the haze is deep along the camera's line of sight.
    static var cardFront: Vec3 {
        let toLight = -beam
        let flat = (toLight - across * toLight.dot(across)).normalized
        let tilt = 35.0 * .pi / 180
        return (flat * cos(tilt) + Vec3(0, 0, 1) * sin(tilt)).normalized
    }

    static func cards(material: LitMaterial = card) -> [LitSolid] {
        (0..<3).map { k in
            .box(size: cardSize, at: cardCentre(k), bevel: 0.008,
                 rotation: LitSolid.rotation(facing: cardFront, up: across.cross(cardFront)),
                 material: material, name: "Card \(k + 1)")
        }
    }

    static let camera = LitCamera(position: Vec3(0.4, 1.7, 7.2), target: Vec3(0.1, 0.55, -0.8), fieldOfView: 52)

    static func spot(position: Vec3 = spotPosition, aim: Vec3 = spotAim) -> LitLight {
        .spot(at: position, aimedAt: aim, coneAngle: 36, softEdge: 0.3, colorHex: "#FFE6C4",
              intensity: 220, size: 0.06)
    }

    /// The lamp's can: a dark metal housing just behind the light, so the
    /// beam comes out of a fixture rather than out of a point in the air.
    static func housing(for light: LitLight) -> LitSolid {
        let back = -light.direction
        return .box(size: Vec3(0.26, 0.26, 0.34), at: light.position + back * 0.2, bevel: 0.1,
                    rotation: LitSolid.rotation(facing: back, up: Vec3(0, 1, 0)),
                    material: LitMaterial(colorHex: "#2A2826", roughness: 0.35, metalness: 0.8), name: "Lamp")
    }

    /// The light the room throws about, lighting walls and air evenly.
    /// Low: haze lit by it veils the thin shadow sheets the cards leave in
    /// the beam (bar b), so the room stays a dark theatre.
    static let spotFill = 0.004

    /// A spotlight through dusty air with three cards in the beam.
    static func spotScene(light: LitLight = spot(), floor: LitMaterial = floorDark, seconds: Double = 0,
                          density: Double = 0.22, dust: Double = 0.5, cards withCards: Bool = true) -> LitScene {
        LitScene(camera: camera, lights: [light],
                 solids: room(floor: floor, width: 16) + [housing(for: light)] + (withCards ? cards() : []),
                 air: LitAir(density: density, forwardScatter: 0.45, colorHex: "#FFFFFF", dust: dust, wisps: 0.35),
                 lens: LitLens(bloom: 0.3, flare: 0.5, exposure: 1.6),
                 ambient: spotFill, seconds: seconds)
    }

    // MARK: A post and its shadow, for measuring where a shadow falls

    static let post = LitSolid.box(size: Vec3(0.12, 1.6, 0.12), at: Vec3(0, 0.8, 0), material: card, name: "Post")
    static func shadowScene(lightX: Double) -> LitScene {
        LitScene(camera: LitCamera(position: Vec3(0, 4.2, 5.2), target: Vec3(0, 0, -0.3), fieldOfView: 45),
                 lights: [.omni(at: Vec3(lightX, 3.0, 1.2), colorHex: "#FFFFFF", intensity: 40, size: 0.01)],
                 solids: [.box(size: Vec3(14, 0.1, 14), at: Vec3(0, -0.05, 0), material: floorMatte,
                               name: "Floor"), post],
                 air: LitAir(density: 0, dust: 0), lens: LitLens(bloom: 0, flare: 0), ambient: 0.01)
    }

    // MARK: A bevelled slab under a moving bulb

    static let slab = LitSolid.box(size: Vec3(2.4, 0.8, 0.4), at: Vec3(0, 0.4, 0), bevel: 0.09,
                                   material: LitMaterial(colorHex: "#B9B4AC", roughness: 0.22, metalness: 0.85),
                                   name: "Slab")
    static func bevelScene(bulbX: Double, dust: Double = 0.2) -> LitScene {
        LitScene(camera: LitCamera(position: Vec3(0, 1.3, 3.6), target: Vec3(0, 0.45, 0), fieldOfView: 40),
                 lights: [.omni(at: Vec3(bulbX, 1.6, 1.2), colorHex: "#FFF1E0", intensity: 14, size: 0.05)],
                 solids: [.box(size: Vec3(14, 0.1, 14), at: Vec3(0, -0.05, 0), material: floorMatte, name: "Floor"),
                          .box(size: Vec3(14, 7, 0.1), at: Vec3(0, 3.5, -3), material: wall, name: "Wall"),
                          slab],
                 air: LitAir(density: 0.015, dust: dust), lens: LitLens(bloom: 0.3, flare: 0.3), ambient: 0.004)
    }

    // MARK: A bulb past a bevelled word

    static func wordScene(bulbX: Double, seconds: Double = 0) -> LitScene {
        let gold = LitMaterial(colorHex: "#E8C58A", roughness: 0.26, metalness: 1)
        return LitScene(
            camera: LitCamera(position: Vec3(0, 1.25, 4.6), target: Vec3(0, 0.8, 0), fieldOfView: 38),
            lights: [.omni(at: Vec3(bulbX, 1.55, 1.0), colorHex: "#FFE9CF", intensity: 16, size: 0.05)],
            solids: [.box(size: Vec3(14, 0.1, 14), at: Vec3(0, -0.05, 0), material: floorDark, name: "Floor"),
                     .box(size: Vec3(14, 7, 0.1), at: Vec3(0, 3.5, -2.4), material: wall, name: "Wall"),
                     .extrudedText("Photonz", height: 0.95, depth: 0.28, bevel: 0.035, at: Vec3(0, 0.62, 0),
                                   material: gold, name: "Word")],
            air: LitAir(density: 0.03, forwardScatter: 0.4, dust: 0.45, wisps: 0.4),
            lens: LitLens(bloom: 0.35, flare: 0.45, exposure: 0), ambient: 0.003, seconds: seconds)
    }

    // MARK: Sun through a window onto a screenshot

    /// Daylight outside, bright enough to blow the panes out at the room's
    /// exposure the way a camera indoors does; it also fills the room.
    static let skyIntensity = 9.0
    static func windowScene(sunFrom: Vec3, seconds: Double = 0, picture: String = "app") -> LitScene {
        // A wall on the left with a four-paned window cut in it.
        let wallX = -2.6
        let t = 0.18
        let wallMat = LitMaterial(colorHex: "#CFC6BA", roughness: 0.9)
        let winMin = (y: 1.0, z: -2.2), winMax = (y: 3.0, z: 0.6)
        var solids: [LitSolid] = [
            .box(size: Vec3(12, 0.1, 14), at: Vec3(3.4, -0.05, 2.5), material: LitMaterial(colorHex: "#6B5848", roughness: 0.55, clearcoat: 0.15), name: "Floor"),
            .box(size: Vec3(12, 6, 0.1), at: Vec3(1, 3, -3.6), material: wallMat, name: "Back wall"),
            // Wall round the window: below, above, behind and in front.
            .box(size: Vec3(t, winMin.y, 14), at: Vec3(wallX, winMin.y / 2, 2.5), material: wallMat, name: "Sill"),
            .box(size: Vec3(t, 6 - winMax.y, 14), at: Vec3(wallX, (6 + winMax.y) / 2, 2.5), material: wallMat, name: "Head"),
            .box(size: Vec3(t, winMax.y - winMin.y, winMin.z + 4.5), at: Vec3(wallX, (winMin.y + winMax.y) / 2, (winMin.z - 4.5) / 2), material: wallMat, name: "Jamb"),
            .box(size: Vec3(t, winMax.y - winMin.y, 9.5 - winMax.z), at: Vec3(wallX, (winMin.y + winMax.y) / 2, (winMax.z + 9.5) / 2), material: wallMat, name: "Jamb 2"),
            // The wall behind the camera, so the sun only comes in by the window.
            .box(size: Vec3(12, 6, 0.1), at: Vec3(3.4, 3, 9.5), material: wallMat, name: "Front wall"),
            // Glazing bars: a cross.
            .box(size: Vec3(t * 0.6, winMax.y - winMin.y, 0.06), at: Vec3(wallX, (winMin.y + winMax.y) / 2, (winMin.z + winMax.z) / 2), material: wallMat, name: "Bar"),
            .box(size: Vec3(t * 0.6, 0.06, winMax.z - winMin.z), at: Vec3(wallX, (winMin.y + winMax.y) / 2, (winMin.z + winMax.z) / 2), material: wallMat, name: "Bar 2"),
            // Ceiling, so the room is dark but for the window.
            .box(size: Vec3(12, 0.1, 14), at: Vec3(3.4, 4.2, 2.5), material: wallMat, name: "Ceiling"),
        ]
        // A low bench under it, in the sun's path, so the light has
        // something in the room to land on and throw a shadow from.
        solids.append(.box(size: Vec3(1.9, 0.42, 0.55), at: Vec3(1.2, 0.21, -2.9), bevel: 0.02,
                           material: LitMaterial(colorHex: "#8A6A4E", roughness: 0.5, clearcoat: 0.2),
                           name: "Bench"))
        // The screenshot, as a slab leaning on the back wall like a print.
        solids.append(.box(size: Vec3(2.9, 1.853, 0.05), at: Vec3(0.9, 1.45, -3.5), bevel: 0.012,
                           material: LitMaterial(colorHex: "#FFFFFF", roughness: 0.3, clearcoat: 0.7),
                           name: "Screenshot", pictureName: picture))
        return LitScene(
            camera: LitCamera(position: Vec3(1.6, 1.6, 3.6), target: Vec3(0.2, 1.35, -2.4), fieldOfView: 50),
            lights: [.sun(from: sunFrom, colorHex: "#FFE7C2", intensity: 36, angularSize: 1.2)],
            solids: solids,
            air: LitAir(density: 0.5, forwardScatter: 0.55, colorHex: "#FFFFFF", dust: 0.12, wisps: 0.5,
                       room: LitBounds(min: Vec3(wallX + t / 2, 0, -3.5), max: Vec3(9.4, 4.15, 9.4))),
            lens: LitLens(bloom: 0.5, flare: 0.25, exposure: 0.1),
            backgroundHex: "#E4ECF8", backgroundIntensity: skyIntensity, ambient: 0.004, seconds: seconds)
    }

    // MARK: Glass

    /// A dark post standing against a pale wall, and a thick pane of glass
    /// tilted in front of its lower half: the post's straight edge seen
    /// through the pane is shifted sideways.
    static let paneTilt = 45.0
    static let paneThickness = 0.3
    static let paneCamera = LitCamera(position: Vec3(0, 1, 5), target: Vec3(0, 1, 0), fieldOfView: 30)
    static let postHalfWidth = 0.15
    static func paneScene(tilt: Double = paneTilt) -> LitScene {
        let pale = LitMaterial(colorHex: "#E2DDD4", roughness: 0.95)
        let dark = LitMaterial(colorHex: "#26221E", roughness: 0.9)
        return LitScene(
            camera: paneCamera,
            lights: [.omni(at: Vec3(0, 3.4, 0.4), colorHex: "#FFFFFF", intensity: 30, size: 0.2)],
            solids: [.box(size: Vec3(14, 0.1, 14), at: Vec3(0, -0.05, 0), material: floorMatte, name: "Floor"),
                     .box(size: Vec3(14, 7, 0.1), at: Vec3(0, 3.5, -1.2), material: pale, name: "Wall"),
                     .box(size: Vec3(postHalfWidth * 2, 2.6, 0.1), at: Vec3(0, 1.3, -1.1), material: dark,
                          name: "Post"),
                     .box(size: Vec3(1.4, 0.7, paneThickness), at: Vec3(0, 0.6, 1.6),
                          rotation: Vec3(0, tilt, 0), material: .glass(), name: "Pane")],
            air: LitAir(density: 0, dust: 0), lens: LitLens(bloom: 0, flare: 0), ambient: 0.05)
    }

    /// A glass ball on a pale floor, a small spotlight low on its left: the
    /// light it gathers lands as a bright patch in its shadow, down the line
    /// from the light through its middle.
    static let ballRadius = 0.3
    static let ballCentre = Vec3(0, 0.3, 0)
    static let ballCamera = LitCamera(position: Vec3(0.6, 2.6, 3.2), target: Vec3(0.45, 0.1, -0.1), fieldOfView: 38)
    static func ballLight(x: Double) -> LitLight {
        .spot(at: Vec3(x, 1.3, 0.6), aimedAt: ballCentre, coneAngle: 50, softEdge: 0.3, colorHex: "#FFF4E6",
              intensity: 24, size: 0.02)
    }
    static func ballScene(lightX: Double = -2.2, density: Double = 0, dust: Double = 0,
                          seconds: Double = 0) -> LitScene {
        let pale = LitMaterial(colorHex: "#B9B2A8", roughness: 1)
        return LitScene(
            camera: ballCamera, lights: [ballLight(x: lightX)],
            solids: [.box(size: Vec3(14, 0.1, 14), at: Vec3(0, -0.05, 0), material: pale, name: "Floor"),
                     .box(size: Vec3(14, 7, 0.1), at: Vec3(0, 3.5, -2.5), material: wall, name: "Wall"),
                     .box(size: Vec3(ballRadius * 2, ballRadius * 2, ballRadius * 2), at: ballCentre,
                          bevel: ballRadius, material: .glass(), name: "Ball")],
            air: LitAir(density: density, dust: dust), lens: LitLens(bloom: 0, flare: 0), ambient: 0.01,
            seconds: seconds)
    }

    /// The glass reel's set: the ball and a bevelled glass block on a pale
    /// floor, a spot low on the left through dusty air.
    static func glassScene(lightX: Double, lightZ: Double = 0.6, seconds: Double = 0) -> LitScene {
        var scene = ballScene(lightX: lightX, density: 0.1, dust: 0.45, seconds: seconds)
        scene.lights = [.spot(at: Vec3(lightX, 1.4, lightZ), aimedAt: Vec3(0.3, 0.25, -0.3), coneAngle: 56,
                              softEdge: 0.35, colorHex: "#FFF1DC", intensity: 30, size: 0.02)]
        scene.solids.append(.box(size: Vec3(0.46, 0.46, 0.46), at: Vec3(0.75, 0.23, -0.75), bevel: 0.04,
                                 rotation: Vec3(0, 32, 0), material: .glass(colorHex: "#EAF4F8"), name: "Block"))
        scene.camera = LitCamera(position: Vec3(0.9, 2.3, 3.4), target: Vec3(0.55, 0.15, -0.4), fieldOfView: 42)
        scene.air.room = LitBounds(min: Vec3(-6, 0, -2.45), max: Vec3(6, 3.5, 4))
        scene.lens = LitLens(bloom: 0.35, flare: 0.3, exposure: 0.4)
        scene.ambient = 0.012
        return scene
    }
}


// MARK: Material balls

extension LitStudio {
    /// A studio sweep, the way a material is photographed: two spheres and
    /// a rounded cube, real sizes (a 14 cm ball, a 10 cm cube, a 7 cm ball),
    /// on a plain pale floor rising into a wall, under one soft box up on
    /// the left and the room's ambient light.
    static func materialBalls(_ material: LitMaterial, sweepHex: String = "#A9A49C") -> LitScene {
        let sweep = LitMaterial(colorHex: sweepHex, roughness: 0.9)
        let ball = 0.07, small = 0.035, cube = 0.1
        return LitScene(
            camera: LitCamera(position: Vec3(0.02, 0.2, 0.78), target: Vec3(0, 0.06, 0), fieldOfView: 24),
            lights: [.area(at: Vec3(-0.55, 0.65, 0.45), aimedAt: Vec3(0, 0.05, 0), size: 0.45,
                           colorHex: "#FFF6EC", intensity: 2.4)],
            solids: [
                .box(size: Vec3(6, 0.1, 6), at: Vec3(0, -0.05, 0), material: sweep, name: "Floor"),
                .box(size: Vec3(6, 3, 0.1), at: Vec3(0, 1.5, -0.7), material: sweep, name: "Wall"),
                .box(size: Vec3(ball * 2, ball * 2, ball * 2), at: Vec3(-0.12, ball, -0.02), bevel: ball,
                     material: material, name: "Ball"),
                .box(size: Vec3(cube, cube, cube), at: Vec3(0.11, cube / 2, -0.06), bevel: 0.012,
                     rotation: Vec3(0, 32, 0), material: material, name: "Cube"),
                .box(size: Vec3(small * 2, small * 2, small * 2), at: Vec3(0.01, small, 0.13), bevel: small,
                     material: material, name: "Small ball"),
            ],
            air: LitAir(density: 0, dust: 0), lens: LitLens(bloom: 0.08, flare: 0, exposure: 0),
            ambient: 0.035)
    }
}
