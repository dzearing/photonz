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
    /// A MacBook's key caps.
    static let keyCapMaterial = "Key cap"
    /// The polished chamfer round a MacBook's deck and lid.
    static let chamferMaterial = "Chamfer"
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
        let chamfer = chamferMaterial(device.finish)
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
            // The base, lying flat: its outline drawn across x and z, its top
            // edge a polished chamfer.
            let base = SCNNode(geometry: slab(width: w, height: d, depth: t, corner: shape.bodyCorner,
                                              chamfer: 0.7, material: body, edge: chamfer))
            base.eulerAngles.x = -.pi / 2
            base.position = SCNVector3(0, t / 2, 0)
            root.addChildNode(base)
            // The keyboard, its caps standing in a dark well, and the trackpad.
            root.addChildNode(keyboard(width: w, depth: d, top: t, finish: device.finish))
            root.addChildNode(trackpad(width: w, depth: d, top: t, finish: device.finish))
            // The lid, leaning back from the hinge. In its own frame y runs up
            // the lid and z out of its face.
            let lid = SCNNode()
            lid.position = SCNVector3(shape.hinge.x, shape.hinge.y, shape.hinge.z)
            lid.eulerAngles.x = CGFloat(-(shape.lidLean ?? 0) * .pi / 180)
            root.addChildNode(lid)
            let lt = shape.lidThickness
            let shell = SCNNode(geometry: slab(width: w, height: d, depth: lt, corner: shape.bodyCorner,
                                               chamfer: 0.5, material: body, edge: chamfer))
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

    /// `picture` as the device's screen shows it, at the screen's own shape:
    /// filled or fitted by the device's fit (black bars where it is short),
    /// for a surface that cannot move its picture as the drawn screen does
    /// (the real light's mesh of the device). No longer side than
    /// `largestScreenSide`.
    static func screenPicture(_ picture: CGImage, in device: DeviceFrame) -> CGImage? {
        let key = BakedScreens.Key(picture: ObjectIdentifier(picture), kind: device.kind, fit: device.fit)
        if let hit = BakedScreens.shared.picture(for: key) { return hit }
        let made = bakeScreen(picture, in: device)
        if let made { BakedScreens.shared.keep(made, source: picture, for: key) }
        return made
    }

    private static func bakeScreen(_ picture: CGImage, in device: DeviceFrame) -> CGImage? {
        let shape = device.kind.shape
        guard picture.width > 0, picture.height > 0, shape.screenAspect > 0 else { return nil }
        let aspect = Double(picture.width) / Double(picture.height)
        let window = device.fit(pictureAspect: aspect).window(pictureAspect: aspect, screenAspect: shape.screenAspect)
        guard window.scale.x > 0, window.scale.y > 0 else { return nil }
        // As many pixels across the screen as the picture had across what shows.
        var w = max(1, Double(picture.width) * Double(window.scale.x))
        var h = w / shape.screenAspect
        let longest = max(w, h)
        if longest > largestScreenSide {
            w *= largestScreenSide / longest
            h *= largestScreenSide / longest
        }
        let pw = max(1, Int(w.rounded())), ph = max(1, Int(h.rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: pw, height: ph))
        context.interpolationQuality = .high
        // The picture spans the screen from -offset / scale to (1 - offset) /
        // scale each way; the fits are centred, so the flip of Core
        // Graphics' y changes nothing.
        let across = Double(pw) / Double(window.scale.x), down = Double(ph) / Double(window.scale.y)
        let left = -Double(window.offset.x) / Double(window.scale.x) * Double(pw)
        let top = -Double(window.offset.y) / Double(window.scale.y) * Double(ph)
        context.draw(picture, in: CGRect(x: left, y: Double(ph) - top - down, width: across, height: down))
        return context.makeImage()
    }

    /// The longest side a screen's picture is baked at for the real light.
    static let largestScreenSide = 4096.0

    /// The last few screens baked, so a still picture on a device is baked
    /// once rather than on every frame of an edit that plays past it. Each
    /// keeps the picture it was baked from, so its identity is never handed
    /// to another picture while it is kept.
    final class BakedScreens: @unchecked Sendable {
        static let shared = BakedScreens()
        struct Key: Hashable {
            let picture: ObjectIdentifier
            let kind: DeviceKind
            let fit: ScreenFit?
        }
        private let lock = NSLock()
        private var kept: [(key: Key, source: CGImage, baked: CGImage)] = []
        static let most = 8

        func picture(for key: Key) -> CGImage? {
            lock.lock()
            defer { lock.unlock() }
            return kept.first { $0.key == key }?.baked
        }

        func keep(_ baked: CGImage, source: CGImage, for key: Key) {
            lock.lock()
            defer { lock.unlock() }
            kept.removeAll { $0.key == key }
            kept.append((key, source, baked))
            if kept.count > Self.most { kept.removeFirst(kept.count - Self.most) }
        }
    }

    // MARK: Parts

    /// A slab `width` by `height`, `depth` thick along z, centred on the
    /// origin, its corners rounded by `corner` and its edges eased by `chamfer`.
    private static func slab(width: Double, height: Double, depth: Double, corner: Double, chamfer: Double,
                             material: SCNMaterial, edge: SCNMaterial? = nil) -> SCNGeometry {
        let rect = CGRect(x: -width / 2, y: -height / 2, width: width, height: height)
        let path = NSBezierPath(roundedRect: rect, xRadius: CGFloat(corner), yRadius: CGFloat(corner))
        path.flatness = 0.05
        let shape = SCNShape(path: path, extrusionDepth: CGFloat(depth))
        shape.chamferRadius = CGFloat(min(chamfer, depth / 2 - 0.01))
        shape.chamferMode = .both
        // Front, back, sides, then the two chamfers.
        shape.materials = edge.map { [material, material, material, $0, $0] } ?? [material]
        return shape
    }

    /// Anodised aluminium, bead blasted: a neutral silver, or a near black
    /// that still shows its edges. Metal takes its colour from what it
    /// mirrors, so the silver is grey with no tint of its own.
    private static func bodyMaterial(_ finish: DeviceFinish) -> SCNMaterial {
        let m = SCNMaterial()
        m.name = "Aluminium"
        m.lightingModel = .physicallyBased
        switch finish {
        case .light:
            m.diffuse.contents = CGColor(srgbRed: 0.84, green: 0.84, blue: 0.84, alpha: 1)
            m.metalness.contents = 1.0
            m.roughness.contents = 0.52
        case .dark:
            m.diffuse.contents = CGColor(srgbRed: 0.2, green: 0.2, blue: 0.2, alpha: 1)
            m.metalness.contents = 0.85
            m.roughness.contents = 0.4
        }
        return m
    }

    /// The diamond-cut edge: the same metal polished, so it mirrors a light
    /// as a thin bright line where the bead-blasted faces either side of it
    /// only glow.
    private static func chamferMaterial(_ finish: DeviceFinish) -> SCNMaterial {
        let m = SCNMaterial()
        m.name = chamferMaterial
        m.lightingModel = .physicallyBased
        let shade: CGFloat = finish == .light ? 0.95 : 0.55
        m.diffuse.contents = CGColor(srgbRed: shade, green: shade, blue: shade, alpha: 1)
        m.metalness.contents = 1.0
        m.roughness.contents = 0.2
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

    /// A MacBook Pro's keyboard: a dark well near the hinge with the key
    /// caps standing up in it, laid out as the real one is (a function row,
    /// then five rows of keys at 18.2 mm a step, the wide keys at their own
    /// widths, the arrows as an inverted T). Each cap is its own solid with
    /// rounded corners and an eased top edge, so a light catches every cap's
    /// edge and shades the gaps between them.
    private static func keyboard(width: Double, depth: Double, top: Double, finish: DeviceFinish) -> SCNNode {
        let node = SCNNode()
        let pitch = 18.2, gap = 2.3, stepsAcross = 14.5
        let across = stepsAcross * pitch
        let left = -across / 2
        let back = -depth / 2 + keyboardFromHinge
        let functionHeight = pitch * 0.72
        // The four rows under the function row, each key's width in steps
        // from the left: numbers, then tab, caps lock and shift rows.
        let rows: [[Double]] = [
            [1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1.5],
            [1.5, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1],
            [1.8, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1.7],
            [2.3, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 2.2],
        ]
        let well = SCNMaterial()
        well.name = "Keyboard well"
        well.lightingModel = .physicallyBased
        well.diffuse.contents = CGColor(srgbRed: 0.035, green: 0.035, blue: 0.035, alpha: 1)
        well.metalness.contents = 0.5
        well.roughness.contents = 0.5
        let cap = SCNMaterial()
        cap.name = keyCapMaterial
        cap.lightingModel = .physicallyBased
        cap.diffuse.contents = CGColor(srgbRed: 0.045, green: 0.045, blue: 0.045, alpha: 1)
        cap.metalness.contents = 0
        cap.roughness.contents = 0.42
        cap.clearCoat.contents = 0.15

        // The well: a thin dark plate round the keys, a little proud of the deck.
        let margin = 3.0
        let wellDepth = functionHeight + 5 * pitch + 2 * margin
        let plate = SCNNode(geometry: slab(width: across + 2 * margin, height: wellDepth, depth: 0.3,
                                           corner: 3, chamfer: 0.1, material: well))
        plate.eulerAngles.x = -.pi / 2
        plate.position = SCNVector3(0, top + 0.15, back - margin + wellDepth / 2)
        node.addChildNode(plate)

        // One cap shape per size, shared by every cap of that size.
        var shapes: [String: SCNGeometry] = [:]
        let capThickness = 1.0
        func addCap(x: Double, z: Double, w: Double, h: Double) {
            let size = "\(Int((w * 10).rounded()))x\(Int((h * 10).rounded()))"
            let geometry = shapes[size] ?? slab(width: w, height: h, depth: capThickness,
                                                corner: min(2.2, min(w, h) / 3), chamfer: 0.35, material: cap)
            shapes[size] = geometry
            let n = SCNNode(geometry: geometry)
            n.eulerAngles.x = -.pi / 2
            n.position = SCNVector3(x + w / 2, top + 0.3 + capThickness / 2, z + h / 2)
            node.addChildNode(n)
        }
        // The function row: escape, twelve keys and Touch ID, a little shorter.
        let functionWidths = [1.5] + Array(repeating: 1.0, count: 13)
        let functionStep = stepsAcross / functionWidths.reduce(0, +) * pitch
        var x = left
        for steps in functionWidths {
            let w = steps * functionStep
            addCap(x: x + gap / 2, z: back + gap / 2, w: w - gap, h: functionHeight - gap)
            x += w
        }
        // Four rows of letters and numbers.
        for (r, row) in rows.enumerated() {
            let z = back + functionHeight + Double(r) * pitch
            x = left
            for steps in row {
                addCap(x: x + gap / 2, z: z + gap / 2, w: steps * pitch - gap, h: pitch - gap)
                x += steps * pitch
            }
        }
        // The bottom row: fn, control, option, command, the space bar,
        // command, option, then the arrows (up and down share a step).
        let z = back + functionHeight + 4 * pitch
        x = left
        for steps in [1, 1, 1, 1.25, 5, 1.25, 1] as [Double] {
            addCap(x: x + gap / 2, z: z + gap / 2, w: steps * pitch - gap, h: pitch - gap)
            x += steps * pitch
        }
        let half = (pitch - gap - 1) / 2
        addCap(x: x + gap / 2, z: z + gap / 2 + half + 1, w: pitch - gap, h: half)
        x += pitch
        addCap(x: x + gap / 2, z: z + gap / 2, w: pitch - gap, h: half)
        addCap(x: x + gap / 2, z: z + gap / 2 + half + 1, w: pitch - gap, h: half)
        x += pitch
        addCap(x: x + gap / 2, z: z + gap / 2 + half + 1, w: pitch - gap, h: half)
        return node
    }

    /// How far back from the deck's hinge edge the keys begin.
    static let keyboardFromHinge = 11.0

    /// The trackpad: a wide sheet of etched glass the colour of the metal,
    /// flush with the deck and a little smoother than it, its rim a hairline
    /// that catches a light.
    private static func trackpad(width: Double, depth: Double, top: Double, finish: DeviceFinish) -> SCNNode {
        let m = SCNMaterial()
        m.name = "Trackpad"
        m.lightingModel = .physicallyBased
        let shade: CGFloat = finish == .light ? 0.8 : 0.17
        m.diffuse.contents = CGColor(srgbRed: shade, green: shade, blue: shade, alpha: 1)
        m.metalness.contents = 0.6
        m.roughness.contents = 0.4
        let padWidth = 150.0, padDepth = 90.0
        let node = SCNNode(geometry: slab(width: padWidth, height: padDepth, depth: 0.2, corner: 6, chamfer: 0.08,
                                          material: m))
        node.eulerAngles.x = -.pi / 2
        node.position = SCNVector3(0, top + 0.1, depth / 2 - 7 - padDepth / 2)
        return node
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
