import AppKit
import CoreGraphics
import Foundation
import PhotonzCore
import SceneKit

/// Builds a device (`DeviceFrame.swift`) as a SceneKit model from its
/// published measurements: rounded slabs for the body, black glass over the
/// face, a screen that shows the layer's picture, a MacBook's keyboard deck
/// and lid, a display's stand, and a soft contact shadow on the floor under
/// it. Nothing is bought or downloaded; every part is drawn from the numbers
/// in `DeviceShape`, so the screen lands exactly where `DeviceShape` says
/// (`DeviceFrameRenderTests`).
enum DeviceBuilder {

    /// The surface the picture is shown on.
    static let screenMaterial = "Screen"
    /// The black glass round the screen.
    static let glassMaterialName = "Glass"

    struct Built {
        let root: SCNNode
        let screen: SCNMaterial
        let shadow: SCNNode
    }

    static func build(_ device: DeviceFrame, shadow showsShadow: Bool = true) -> Built {
        let shape = device.kind.shape
        let root = SCNNode()
        let body = bodyMaterial(device.finish)
        let glass = glassMaterial()
        let screen = screenSurface()

        func screenNode() -> SCNNode {
            let plane = SCNPlane(width: shape.screenSize.width, height: shape.screenSize.height)
            plane.cornerRadius = CGFloat(shape.screenCorner)
            plane.cornerSegmentCount = 16
            plane.materials = [screen]
            return SCNNode(geometry: plane)
        }

        switch device.kind {
        case .macBookPro:
            let w = shape.bodySize.x, t = shape.bodySize.y, d = shape.bodySize.z
            // The base, lying flat: its outline drawn across x and z.
            let base = SCNNode(geometry: slab(width: w, height: d, depth: t, corner: shape.bodyCorner,
                                              chamfer: 1.6, material: body))
            base.eulerAngles.x = -.pi / 2
            base.position = SCNVector3(0, t / 2, 0)
            root.addChildNode(base)
            // The keyboard and trackpad, printed on the deck.
            if let deck = keyboardDeck(width: w, depth: d, finish: device.finish) {
                let plane = SCNPlane(width: CGFloat(w - 2), height: CGFloat(d - 2))
                plane.cornerRadius = CGFloat(shape.bodyCorner - 1)
                plane.materials = [deck]
                let node = SCNNode(geometry: plane)
                node.eulerAngles.x = -.pi / 2
                node.position = SCNVector3(0, t + 0.05, 0)
                root.addChildNode(node)
            }
            // The lid, leaning back from the hinge. In its own frame y runs up
            // the lid and z out of its face.
            let lid = SCNNode()
            lid.position = SCNVector3(shape.hinge.x, shape.hinge.y, shape.hinge.z)
            lid.eulerAngles.x = CGFloat(-(shape.lidLean ?? 0) * .pi / 180)
            root.addChildNode(lid)
            let lt = shape.lidThickness
            let shell = SCNNode(geometry: slab(width: w, height: d, depth: lt, corner: shape.bodyCorner,
                                               chamfer: 1.2, material: body))
            shell.position = SCNVector3(0, d / 2, -lt / 2)
            lid.addChildNode(shell)
            let face = SCNPlane(width: CGFloat(w - 1.6), height: CGFloat(d - 1.6))
            face.cornerRadius = CGFloat(shape.bodyCorner - 0.8)
            face.materials = [glass]
            let faceNode = SCNNode(geometry: face)
            faceNode.position = SCNVector3(0, d / 2, 0.1)
            lid.addChildNode(faceNode)
            let shown = screenNode()
            shown.position = SCNVector3(0, d - 8 - Double(shape.screenSize.height) / 2, DeviceShape.screenLift)
            lid.addChildNode(shown)

        case .display:
            let w = shape.bodySize.x, h = shape.bodySize.y, t = shape.bodySize.z
            let middleY = shape.standHeight + h / 2
            let panel = SCNNode(geometry: slab(width: w, height: h, depth: t, corner: shape.bodyCorner,
                                               chamfer: 2, material: body))
            panel.position = SCNVector3(0, middleY, -t / 2)
            root.addChildNode(panel)
            let face = SCNPlane(width: CGFloat(w - 3), height: CGFloat(h - 3))
            face.cornerRadius = CGFloat(shape.bodyCorner - 1.5)
            face.materials = [glass]
            let faceNode = SCNNode(geometry: face)
            faceNode.position = SCNVector3(0, middleY, 0.1)
            root.addChildNode(faceNode)
            let shown = screenNode()
            shown.position = SCNVector3(0, middleY, DeviceShape.screenLift)
            root.addChildNode(shown)
            // The stand: an arm behind the panel down to a foot on the floor.
            let back = -t - 12
            let armTop = shape.standHeight + h * 0.55
            let arm = SCNBox(width: 160, height: CGFloat(armTop - 8), length: 8, chamferRadius: 2)
            arm.materials = [body]
            let armNode = SCNNode(geometry: arm)
            armNode.position = SCNVector3(0, 8 + (armTop - 8) / 2, back + 4)
            root.addChildNode(armNode)
            let footBack = back - shape.footDepth * 0.55, footFront = shape.footDepth * 0.25
            let foot = SCNBox(width: 160, height: 8, length: CGFloat(footFront - footBack), chamferRadius: 2.5)
            foot.materials = [body]
            let footNode = SCNNode(geometry: foot)
            footNode.position = SCNVector3(0, 4, (footBack + footFront) / 2)
            root.addChildNode(footNode)

        case .iPhone, .iPad:
            let w = shape.bodySize.x, h = shape.bodySize.y, t = shape.bodySize.z
            let slabNode = SCNNode(geometry: slab(width: w, height: h, depth: t, corner: shape.bodyCorner,
                                                  chamfer: min(1.2, t / 3), material: body))
            root.addChildNode(slabNode)
            let face = SCNPlane(width: CGFloat(w - 1), height: CGFloat(h - 1))
            face.cornerRadius = CGFloat(shape.bodyCorner - 0.5)
            face.materials = [glass]
            let faceNode = SCNNode(geometry: face)
            faceNode.position = SCNVector3(0, 0, t / 2 + 0.1)
            root.addChildNode(faceNode)
            let shown = screenNode()
            shown.position = SCNVector3(0, 0, t / 2 + DeviceShape.screenLift)
            root.addChildNode(shown)
            if device.kind == .iPhone {
                // The island at the top of the screen, as every recent iPhone has.
                let pill = SCNPlane(width: 20.5, height: 6.2)
                pill.cornerRadius = 3.1
                let black = SCNMaterial()
                black.lightingModel = .constant
                black.diffuse.contents = CGColor(gray: 0, alpha: 1)
                pill.materials = [black]
                let island = SCNNode(geometry: pill)
                island.position = SCNVector3(0, Double(shape.screenSize.height) / 2 - 2.9 - 3.1,
                                             t / 2 + DeviceShape.screenLift + 0.05)
                root.addChildNode(island)
            }
        }

        let floor = contactShadow(for: shape)
        floor.isHidden = !showsShadow
        root.addChildNode(floor)
        return Built(root: root, screen: screen, shadow: floor)
    }

    // MARK: Parts

    /// A slab `width` by `height`, `depth` thick along z, centred on the
    /// origin, its corners rounded by `corner` and its edges eased by `chamfer`.
    private static func slab(width: Double, height: Double, depth: Double, corner: Double, chamfer: Double,
                             material: SCNMaterial) -> SCNGeometry {
        let rect = CGRect(x: -width / 2, y: -height / 2, width: width, height: height)
        let path = NSBezierPath(roundedRect: rect, xRadius: CGFloat(corner), yRadius: CGFloat(corner))
        path.flatness = 0.05
        let shape = SCNShape(path: path, extrusionDepth: CGFloat(depth))
        shape.chamferRadius = CGFloat(min(chamfer, depth / 2 - 0.01))
        shape.chamferMode = .both
        shape.materials = [material]
        return shape
    }

    /// Anodised aluminium: silver, or a near black that still shows its edges.
    private static func bodyMaterial(_ finish: DeviceFinish) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        switch finish {
        case .light:
            m.diffuse.contents = CGColor(srgbRed: 0.80, green: 0.81, blue: 0.82, alpha: 1)
            m.metalness.contents = 0.9
            m.roughness.contents = 0.34
        case .dark:
            m.diffuse.contents = CGColor(srgbRed: 0.16, green: 0.16, blue: 0.17, alpha: 1)
            m.metalness.contents = 0.75
            m.roughness.contents = 0.4
        }
        return m
    }

    /// The black glass round the screen.
    private static func glassMaterial() -> SCNMaterial {
        let m = SCNMaterial()
        m.name = glassMaterialName
        m.lightingModel = .physicallyBased
        m.diffuse.contents = CGColor(gray: 0.01, alpha: 1)
        m.metalness.contents = 0
        m.roughness.contents = 0.06
        return m
    }

    /// The screen: it glows with the picture and, like glass, mirrors the
    /// room faintly on top (`sheen`). Lit by nothing else, so the picture
    /// shows at its own colours whatever the scene light does.
    private static func screenSurface() -> SCNMaterial {
        let m = SCNMaterial()
        m.name = screenMaterial
        m.lightingModel = .lambert
        m.diffuse.contents = CGColor(gray: 0, alpha: 1)
        m.ambient.contents = CGColor(gray: 0, alpha: 1)
        m.emission.contents = CGColor(gray: 0, alpha: 1)
        m.emission.intensity = 1
        m.reflective.contents = sheen
        m.reflective.intensity = sheenStrength
        // Glass mirrors more as it is seen more edge on.
        m.fresnelExponent = 0
        // Points of the screen past the picture (fit's bars) are black.
        m.emission.wrapS = .clampToBorder
        m.emission.wrapT = .clampToBorder
        m.emission.borderColor = CGColor(gray: 0, alpha: 1)
        m.emission.mipFilter = .linear
        m.emission.minificationFilter = .linear
        m.emission.magnificationFilter = .linear
        return m
    }

    /// How strongly the screen's glass mirrors the room: faint, a sheen over
    /// the picture, never a mirror.
    static let sheenStrength: CGFloat = 0.15

    /// What the screen's glass mirrors: a dark room with tall soft lights
    /// standing round it every 45 degrees, fading out below the horizon. Fixed
    /// in the room, so as the device turns a light slides across its glass
    /// as it does across a real screen. A tool, not content.
    static let sheen: CGImage? = {
        let width = 1024, height = 512
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let edge = CGColor(gray: 1, alpha: 0), core = CGColor(gray: 1, alpha: 1)
        guard let across = CGGradient(colorsSpace: space, colors: [edge, core, core, edge] as CFArray,
                                      locations: [0, 0.4, 0.6, 1]) else { return nil }
        let lights = 8
        let band = CGFloat(width) / CGFloat(lights) * 0.42
        for k in 0..<lights {
            let middle = CGFloat(width) * (CGFloat(k) + 0.5) / CGFloat(lights)
            context.saveGState()
            // Above the horizon down to a little below it (Core Graphics counts up).
            context.clip(to: CGRect(x: middle - band / 2, y: CGFloat(height) * 0.2,
                                    width: band, height: CGFloat(height) * 0.7))
            context.setAlpha(k % 2 == 0 ? 1 : 0.6)
            context.drawLinearGradient(across, start: CGPoint(x: middle - band / 2, y: 0),
                                       end: CGPoint(x: middle + band / 2, y: 0), options: [])
            context.restoreGState()
        }
        // The lights fade out toward the floor rather than stopping at a line.
        let clear = CGColor(gray: 0, alpha: 0), dark = CGColor(gray: 0, alpha: 1)
        if let fade = CGGradient(colorsSpace: space, colors: [dark, clear] as CFArray, locations: [0, 1]) {
            context.drawLinearGradient(fade, start: CGPoint(x: 0, y: CGFloat(height) * 0.2),
                                       end: CGPoint(x: 0, y: CGFloat(height) * 0.42), options: [.drawsBeforeStartLocation])
        }
        return context.makeImage()
    }()

    /// A soft shadow on the floor under the device: darkest under its middle,
    /// gone past its edges. It lies on the floor, so turning the device
    /// toward or away from the camera grows or shrinks it as a real one does.
    private static func contactShadow(for shape: DeviceShape) -> SCNNode {
        let b = shape.bounds
        let e = shape.extent
        let width = e.x * 1.2
        let depth = max(e.z, e.x * 0.3) * 1.3
        let plane = SCNPlane(width: CGFloat(width), height: CGFloat(depth))
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = shadowPicture
        m.writesToDepthBuffer = false
        // Seen only from above: a device turned to show its underside shows
        // no shadow through the floor.
        m.isDoubleSided = false
        m.blendMode = .alpha
        plane.materials = [m]
        let node = SCNNode(geometry: plane)
        node.eulerAngles.x = -.pi / 2
        node.position = SCNVector3((b.low.x + b.high.x) / 2, b.low.y - 0.3, (b.low.z + b.high.z) / 2)
        node.renderingOrder = -10
        return node
    }

    /// A soft black oval, most of its weight in the middle.
    static let shadowPicture: CGImage? = {
        let size = 256
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let stops: [(CGFloat, CGFloat)] = [(0, 0.62), (0.35, 0.42), (0.7, 0.14), (1, 0)]
        let colours = stops.map { CGColor(gray: 0, alpha: $0.1) } as CFArray
        guard let gradient = CGGradient(colorsSpace: space, colors: colours, locations: stops.map(\.0)) else {
            return nil
        }
        let middle = CGPoint(x: CGFloat(size) / 2, y: CGFloat(size) / 2)
        context.drawRadialGradient(gradient, startCenter: middle, startRadius: 0, endCenter: middle,
                                   endRadius: CGFloat(size) / 2, options: [])
        return context.makeImage()
    }()

    /// A MacBook's deck: a keyboard well near the hinge and a trackpad in
    /// front, drawn on a clear picture laid over the base.
    private static func keyboardDeck(width: Double, depth: Double, finish: DeviceFinish) -> SCNMaterial? {
        let scale = 4.0
        let pw = Int(width * scale), ph = Int(depth * scale)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        // Core Graphics counts up from the bottom; the top of the picture is
        // the back of the deck, by the hinge.
        func rect(_ x: Double, _ yFromBack: Double, _ w: Double, _ h: Double) -> CGRect {
            CGRect(x: x * scale, y: (depth - yFromBack - h) * scale, width: w * scale, height: h * scale)
        }
        let keyColour = CGColor(gray: 0.06, alpha: 1)
        let wellColour = finish == .light ? CGColor(gray: 0.12, alpha: 0.9) : CGColor(gray: 0.03, alpha: 0.9)
        // The well, then six rows of keys in it.
        let wellX = 25.0, wellW = width - 50, wellTop = 12.0, wellH = 104.0
        context.setFillColor(wellColour)
        context.addPath(CGPath(roundedRect: rect(wellX, wellTop, wellW, wellH), cornerWidth: 3 * scale,
                               cornerHeight: 3 * scale, transform: nil))
        context.fillPath()
        context.setFillColor(keyColour)
        let rows = 6, gap = 1.6
        let rowH = (wellH - gap * Double(rows + 1)) / Double(rows)
        for row in 0..<rows {
            let keys = row == 0 ? 16 : row == 5 ? 9 : 14
            let y = wellTop + gap + Double(row) * (rowH + gap)
            let h = row == 0 ? rowH * 0.7 : rowH
            let keyW = (wellW - gap * Double(keys + 1)) / Double(keys)
            for key in 0..<keys {
                let x = wellX + gap + Double(key) * (keyW + gap)
                var w = keyW
                // The space bar takes the middle of the bottom row.
                if row == 5 {
                    let barStart = 3, barKeys = 3
                    if key == barStart { w = keyW * Double(barKeys) + gap * Double(barKeys - 1) }
                    if key > barStart && key < barStart + barKeys { continue }
                }
                context.addPath(CGPath(roundedRect: rect(x, y, w, h), cornerWidth: 1.2 * scale,
                                       cornerHeight: 1.2 * scale, transform: nil))
            }
        }
        context.fillPath()
        // The trackpad: a faint line round a wide glass rectangle.
        let padW = 150.0, padH = 88.0
        let pad = rect((width - padW) / 2, wellTop + wellH + 10, padW, padH)
        context.setStrokeColor(finish == .light ? CGColor(gray: 0.55, alpha: 0.5) : CGColor(gray: 0.0, alpha: 0.6))
        context.setLineWidth(0.6 * scale)
        context.addPath(CGPath(roundedRect: pad, cornerWidth: 4 * scale, cornerHeight: 4 * scale, transform: nil))
        context.strokePath()
        guard let picture = context.makeImage() else { return nil }
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = picture
        m.metalness.contents = 0
        m.roughness.contents = 0.55
        m.transparencyMode = .aOne
        m.blendMode = .alpha
        m.writesToDepthBuffer = false
        return m
    }

    /// The room a device's reflections come from: a dim studio with three
    /// soft boxes round the horizon and a wide one overhead. As the device
    /// turns, its glass and its metal sweep past them, so a reflection
    /// travels across the screen the way it does on a real one. A tool, not
    /// content: every device is lit by the same room.
    static let studio: CGImage? = {
        let width = 1024, height = 512
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // Walls a dim grey, the floor darker. Core Graphics counts up from the bottom.
        context.setFillColor(CGColor(gray: 0.16, alpha: 1))
        context.fill(CGRect(x: 0, y: height / 2, width: width, height: height / 2))
        context.setFillColor(CGColor(gray: 0.07, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height / 2))
        func softbox(x: CGFloat, width w: CGFloat, top: CGFloat, bottom: CGFloat, gray: CGFloat) {
            // `top` and `bottom` as a share of the height from the top row.
            let rect = CGRect(x: CGFloat(width) * x, y: CGFloat(height) * (1 - bottom),
                              width: CGFloat(width) * w, height: CGFloat(height) * (bottom - top))
            let soft = min(rect.width, rect.height) * 0.25
            for step in 0..<8 {
                let inset = soft * CGFloat(step) / 8
                context.setFillColor(CGColor(gray: gray, alpha: 0.18))
                context.addPath(CGPath(roundedRect: rect.insetBy(dx: inset, dy: inset), cornerWidth: soft - inset,
                                       cornerHeight: soft - inset, transform: nil))
                context.fillPath()
            }
        }
        softbox(x: 0.02, width: 0.14, top: 0.16, bottom: 0.44, gray: 1)
        softbox(x: 0.36, width: 0.08, top: 0.10, bottom: 0.46, gray: 1)
        softbox(x: 0.62, width: 0.16, top: 0.20, bottom: 0.42, gray: 1)
        softbox(x: 0.86, width: 0.06, top: 0.08, bottom: 0.47, gray: 0.9)
        softbox(x: 0.0, width: 1.0, top: -0.05, bottom: 0.1, gray: 0.8)
        return context.makeImage()
    }()
}
