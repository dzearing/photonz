import CoreGraphics
import Foundation
import AppKit
import Metal
@testable import PhotonzCore
@testable import PhotonzRender
import SceneKit
import Testing

/// What orbiting a big model costs in the modelling view, in each display
/// mode (`ModelerViewport`, task the-modelling-view-shows-a-model-as-wireframe-sh):
/// a model of about 20,000 faces drawn at a Retina viewport's size with the
/// view's own 4x multisampling, the camera moving round it every frame, as an
/// orbit does. A frame inside 16.7 ms holds 60 fps. And switching the mode
/// builds the new mode's nodes inside one frame, so the next frame shows it.
@Suite("Modelling view: orbiting a 20,000 face model holds 60 fps in each display mode", .serialized)
struct ModelerViewportPerfTests {

    /// 58 by 58 little blocks of different heights, 6 faces each: 20,184
    /// faces, each its own named surface as a modelled body's face is. One
    /// block is modelled and the rest are its triangles and edges copied
    /// along (running the kernel 3,364 times takes minutes in a test).
    static let shape: ModelerViewport.Shape = {
        var block = ModelerBody()
        try? block.run([.draw(.rectangle(center: Vec3(0, 0, 0), width: 0.3, height: 0.3), on: nil),
                        .pushPull(.last, by: 0.3, newFace: false)])
        let one = block.mesh(detail: .standard)
        let oneRuns = block.edgeLines(detail: .standard)
        var mesh = PrimitiveMesh()
        var runs: [[Vec3]] = []
        var face = 0
        for i in 0..<58 {
            for j in 0..<58 {
                let lift = Float(0.5 + Double((i * 7 + j * 3) % 10) * 0.25)
                let shift = SIMD3<Float>(Float(i) * 0.5, 0, Float(j) * 0.5)
                let start = UInt32(mesh.positions.count)
                mesh.positions += one.positions.map { SIMD3($0.x, $0.y * lift, $0.z) + shift }
                mesh.normals += one.normals
                mesh.uvs += one.uvs
                for surface in one.surfaces {
                    mesh.surfaces.append(.init(name: "Face\(face)", indices: surface.indices.map { $0 + start }))
                    face += 1
                }
                let d = Vec3(Double(shift.x), 0, Double(shift.z))
                runs += oneRuns.map { $0.map { Vec3($0.x, $0.y * Double(lift), $0.z) + d } }
            }
        }
        let (lo, hi) = mesh.bounds
        mesh.extent = hi - lo
        return ModelerViewport.Shape(mesh: mesh, runs: runs)
    }()

    static var bounds: (Vec3, Vec3) {
        let (lo, hi) = shape.mesh.bounds
        return (Vec3(Double(lo.x), Double(lo.y), Double(lo.z)), Vec3(Double(hi.x), Double(hi.y), Double(hi.z)))
    }

    /// The scene the view draws: the model as `look` draws it, the view's
    /// three lights, and a camera `step` frames round an orbit.
    final class Stage {
        let scene = SCNScene()
        let camera = SCNNode()
        let renderer: SCNRenderer
        let device: MTLDevice
        let queue: MTLCommandQueue
        let target: MTLTexture
        let resolve: MTLTexture
        let depth: MTLTexture
        let centre: Vec3
        let radius: Double
        var model = SCNNode()

        init?(width: Int, height: Int) {
            guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
            self.device = device
            self.queue = queue
            renderer = SCNRenderer(device: device, options: nil)
            renderer.scene = scene
            let cam = SCNCamera()
            cam.zNear = 0.01
            cam.zFar = 5_000
            cam.fieldOfView = 40
            camera.camera = cam
            scene.rootNode.addChildNode(camera)
            renderer.pointOfView = camera
            for (type, intensity, angles) in [(SCNLight.LightType.ambient, 420.0, SCNVector3Zero),
                                              (.directional, 750, SCNVector3(-0.9, 0.55, 0)),
                                              (.directional, 220, SCNVector3(-0.3, -2.4, 0))] {
                let n = SCNNode()
                n.light = SCNLight()
                n.light?.type = type
                n.light?.intensity = CGFloat(intensity)
                n.eulerAngles = angles
                scene.rootNode.addChildNode(n)
            }
            scene.rootNode.addChildNode(model)
            func texture(_ format: MTLPixelFormat, samples: Int, _ usage: MTLTextureUsage) -> MTLTexture? {
                let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height,
                                                                 mipmapped: false)
                d.textureType = samples > 1 ? .type2DMultisample : .type2D
                d.sampleCount = samples
                d.usage = usage
                d.storageMode = .private
                return device.makeTexture(descriptor: d)
            }
            guard let t = texture(.bgra8Unorm, samples: 4, .renderTarget),
                  let r = texture(.bgra8Unorm, samples: 1, [.renderTarget, .shaderRead]),
                  let z = texture(.depth32Float, samples: 4, .renderTarget) else { return nil }
            let (lo, hi) = ModelerViewportPerfTests.bounds
            target = t
            resolve = r
            depth = z
            centre = (lo + hi) * 0.5
            radius = (hi - lo).length / 2
        }

        func show(_ look: ModelerViewport.Look, distance: Double) -> Int {
            model.removeFromParentNode()
            model = SCNNode()
            let made = ModelerViewport.model(ModelerViewportPerfTests.shape, look: look)
            for node in [made.faces, made.depth, made.edges].compactMap({ $0 }) { model.addChildNode(node) }
            if look.display.showsHiddenEdges,
               let hidden = ModelerViewport.hiddenEdges(made.runs, look: look) {
                model.addChildNode(hidden)
            }
            scene.lightingEnvironment.contents = look.display.wearsMaterials ? ModelRenderer.studio : nil
            scene.rootNode.addChildNode(model)
            return made.triangles
        }

        /// One frame from `step` degrees round the model, drawn and waited for:
        /// how long the GPU spent on it, in milliseconds.
        @discardableResult func draw(_ step: Int, reach: Double = 2.6) -> Double {
            let yaw = Double(step) * 3 * .pi / 180
            let distance = radius * reach
            let eye = centre + Vec3(sin(yaw) * distance * 0.8, distance * 0.55, cos(yaw) * distance * 0.8)
            camera.simdPosition = SIMD3(Float(eye.x), Float(eye.y), Float(eye.z))
            camera.simdLook(at: SIMD3(Float(centre.x), Float(centre.y), Float(centre.z)), up: SIMD3(0, 1, 0),
                            localFront: SIMD3(0, 0, -1))
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = target
            pass.colorAttachments[0].resolveTexture = resolve
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].storeAction = .multisampleResolve
            pass.colorAttachments[0].clearColor = MTLClearColor(red: 0.13, green: 0.13, blue: 0.13, alpha: 1)
            pass.depthAttachment.texture = depth
            pass.depthAttachment.loadAction = .clear
            pass.depthAttachment.storeAction = .dontCare
            guard let buffer = queue.makeCommandBuffer() else { return 0 }
            // The scene as it stands now, not as it was when the last run loop
            // turned: a test never turns one, and drew nothing at all.
            SCNTransaction.flush()
            renderer.render(atTime: CFAbsoluteTimeGetCurrent(),
                            viewport: CGRect(x: 0, y: 0, width: target.width, height: target.height),
                            commandBuffer: buffer, passDescriptor: pass)
            buffer.commit()
            buffer.waitUntilCompleted()
            return (buffer.gpuEndTime - buffer.gpuStartTime) * 1000
        }

        /// The share of the frame last drawn that is not the clear grey, read
        /// back from what was timed: a draw that drew nothing is quick.
        func share() -> Double {
            let row = resolve.width * 4
            guard let out = device.makeBuffer(length: row * resolve.height, options: .storageModeShared),
                  let buffer = queue.makeCommandBuffer(), let blit = buffer.makeBlitCommandEncoder() else { return 0 }
            blit.copy(from: resolve, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
                      sourceSize: MTLSize(width: resolve.width, height: resolve.height, depth: 1),
                      to: out, destinationOffset: 0, destinationBytesPerRow: row, destinationBytesPerImage: row * resolve.height)
            blit.endEncoding()
            buffer.commit()
            buffer.waitUntilCompleted()
            let px = out.contents().bindMemory(to: UInt8.self, capacity: out.length)
            var seen = 0, all = 0
            for i in stride(from: 0, to: out.length, by: 64) {
                all += 1
                if abs(Int(px[i]) - 33) + abs(Int(px[i + 1]) - 33) + abs(Int(px[i + 2]) - 33) > 6 { seen += 1 }
            }
            return Double(seen) / Double(max(all, 1))
        }
    }

    /// The share of `image`'s pixels that differ from the clear grey.
    static func drawnShare(_ image: NSImage) -> Double {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let ctx = CGContext(data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8,
                                  bytesPerRow: cg.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data else { return 0 }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        let px = data.bindMemory(to: UInt8.self, capacity: cg.width * cg.height * 4)
        let bg = (px[0], px[1], px[2])
        var differ = 0
        for i in 0..<(cg.width * cg.height) {
            let r = px[i * 4], g = px[i * 4 + 1], b = px[i * 4 + 2]
            if abs(Int(r) - Int(bg.0)) + abs(Int(g) - Int(bg.1)) + abs(Int(b) - Int(bg.2)) > 12 { differ += 1 }
        }
        return Double(differ) / Double(cg.width * cg.height)
    }

    /// The share of pixels that differ between two pictures of one size.
    static func changedShare(_ a: NSImage, _ b: NSImage) -> Double {
        func pixels(_ image: NSImage) -> (Int, Int, [UInt8])? {
            guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
                  let ctx = CGContext(data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8,
                                      bytesPerRow: cg.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  let data = ctx.data else { return nil }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
            let px = data.bindMemory(to: UInt8.self, capacity: cg.width * cg.height * 4)
            return (cg.width, cg.height, Array(UnsafeBufferPointer(start: px, count: cg.width * cg.height * 4)))
        }
        guard let (w, h, p) = pixels(a), let (w2, h2, q) = pixels(b), w == w2, h == h2 else { return 0 }
        var differ = 0
        for i in 0..<(w * h) {
            let d = abs(Int(p[i * 4]) - Int(q[i * 4])) + abs(Int(p[i * 4 + 1]) - Int(q[i * 4 + 1]))
                + abs(Int(p[i * 4 + 2]) - Int(q[i * 4 + 2]))
            if d > 12 { differ += 1 }
        }
        return Double(differ) / Double(w * h)
    }

    static func ms(_ d: Duration) -> Double {
        Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
    }

    @Test("The model has about 20,000 faces")
    func bigEnough() {
        #expect(Self.shape.mesh.surfaces.count >= 20_000)
    }

    @Test("Orbiting it, 2030 by 1736 pixels at 4x multisampling, every mode draws a frame inside 16.7 ms")
    func orbitHoldsSixtyInEveryMode() throws {
        let cut = ContinuousClock.now
        _ = Self.shape
        print(String(format: "[perf] modelling view: the 20,184 face model made: %.0fms", Self.ms(ContinuousClock.now - cut)))
        let stage = try #require(Stage(width: 2030, height: 1736))
        var lines: [String] = []
        for display in ModelerDisplay.allCases {
            let look = ModelerViewport.Look(display: display, colourHex: ModeledSolid.defaultColor,
                                            dress: ModelerViewport.Dress(worn: [ModelWorn(surface: nil,
                                                                                         material: .rawWood)]),
                                            dark: true)
            // Switching to the mode: what the view does on the key press,
            // before the next frame.
            let began = ContinuousClock.now
            let triangles = stage.show(look, distance: stage.radius * 2.6)
            let switchMS = Self.ms(ContinuousClock.now - began)
            stage.draw(0)
            stage.draw(1)
            var frames: [Double] = []
            // This Mac, 2026-12-13: medians 0.24 to 0.38ms in every mode,
            // debug build; 60 fps is 16.7ms, so the ruler's own slack is far
            // inside it.
            _ = MachineSpeed.checkFrames("Modelling view orbit, \(display.title), 20,184 faces, 2030x1736 4x MSAA",
                                         baselineMS: 0.4, frames: 30) { step in
                let start = ContinuousClock.now
                stage.draw(step + 2)
                frames.append(Self.ms(ContinuousClock.now - start))
            }
            frames.sort()
            // The frames drew the model: a small picture of the last one has
            // plenty of pixels that are not the ground's grey.
            let small = stage.renderer.snapshot(atTime: 0, with: CGSize(width: 406, height: 348), antialiasingMode: .none)
            if let dump = ProcessInfo.processInfo.environment["PHOTONZ_MODELER_PERF_DUMP"],
               let tiff = small.tiffRepresentation {
                try? tiff.write(to: URL(fileURLWithPath: "\(dump)/\(display.rawValue).tiff"))
            }
            let seen = Self.drawnShare(small)
            #expect(seen > 0.05, "\(display.title) drew \(seen) of the picture")
            let median = frames[frames.count / 2], worst = frames[frames.count * 95 / 100]
            lines.append(String(format: "%@: switch %.1fms, frame median %.2fms, 95th %.2fms (%d triangles, %.0f%% of the picture drawn)",
                                display.title, switchMS, median, worst, triangles, seen * 100))
        }
        print("[perf] modelling view, 20,184 faces, 2030x1736 4x MSAA orbit:\n  " + lines.joined(separator: "\n  "))
    }

    @Test("Switching a small house between modes builds the new mode well inside one frame")
    func smallHouseSwitchesAtOnce() throws {
        // The house of the display modes walk: a 4 by 3 block 2.5 high, a 1
        // by 2 doorway pushed 0.4 into its front wall.
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: Vec3(0, 0, 0), width: 4, height: 3), on: nil),
                      .pushPull(.last, by: 2.5, newFace: false)])
        // The view makes Textured's room ready as it opens.
        _ = ModelerRoom.made(for: .studio)
        var worst = 0.0
        for display in ModelerDisplay.allCases {
            let look = ModelerViewport.Look(display: display, colourHex: ModeledSolid.defaultColor, dark: true)
            var times: [Double] = []
            for _ in 0..<5 {
                // A new cut each time: what it throws on the floor is kept
                // with it, and a first switch has to work that out.
                let shape = ModelerViewport.Shape(body)
                let began = ContinuousClock.now
                let made = ModelerViewport.model(shape, look: look)
                if display.showsHiddenEdges { _ = ModelerViewport.hiddenEdges(made.runs, look: look) }
                times.append(Self.ms(ContinuousClock.now - began))
            }
            worst = max(worst, times.sorted()[2])
        }
        print(String(format: "[perf] modelling view, a small house: the slowest mode switch built in %.2fms", worst))
        // This Mac, 2026-12-13: 0.30ms, debug build.
        MachineSpeed.check("Modelling view, a small house's slowest mode switch", medianMS: worst, baselineMS: 0.3)
    }

    /// Four viewports drawing one scene, as the modelling view's four-up
    /// does (`ModelerViewport.Category`): Top, Front and Right parallel in
    /// Wireframe sharing one drawing of the model, Iso in perspective Shaded
    /// with another, each camera drawing only its own. Each viewport is a
    /// quarter of the Retina view at 4x multisampling.
    final class FourUp {
        let scene = SCNScene()
        /// One renderer per viewport, as each viewport is its own SCNView.
        var renderers: [SCNRenderer] = []
        let queue: MTLCommandQueue
        var targets: [(colour: MTLTexture, resolve: MTLTexture, depth: MTLTexture)] = []
        var cameras: [SCNNode] = []
        let centre: Vec3
        let radius: Double
        let width: Int, height: Int
        /// The Iso camera framing the model, worked out once.
        let framed: ModelerCamera

        init?(width: Int, height: Int) {
            guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
            self.queue = queue
            self.width = width
            self.height = height
            let (lo, hi) = ModelerViewportPerfTests.bounds
            centre = (lo + hi) * 0.5
            radius = (hi - lo).length / 2
            framed = ModelerCamera.framing(lo, hi)
            for (type, intensity, angles) in [(SCNLight.LightType.ambient, 420.0, SCNVector3Zero),
                                              (.directional, 750, SCNVector3(-0.9, 0.55, 0)),
                                              (.directional, 220, SCNVector3(-0.3, -2.4, 0))] {
                let n = SCNNode()
                n.light = SCNLight()
                n.light?.type = type
                n.light?.intensity = CGFloat(intensity)
                n.eulerAngles = angles
                if type == .directional, intensity == 750 { n.light?.categoryBitMask = ModelerViewport.Category.castsShadow }
                scene.rootNode.addChildNode(n)
            }
            func texture(_ format: MTLPixelFormat, samples: Int, _ usage: MTLTextureUsage) -> MTLTexture? {
                let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height,
                                                                 mipmapped: false)
                d.textureType = samples > 1 ? .type2DMultisample : .type2D
                d.sampleCount = samples
                d.usage = usage
                d.storageMode = .private
                return device.makeTexture(descriptor: d)
            }
            for _ in 0..<4 {
                guard let t = texture(.bgra8Unorm, samples: 4, .renderTarget),
                      let r = texture(.bgra8Unorm, samples: 1, [.renderTarget, .shaderRead]),
                      let z = texture(.depth32Float, samples: 4, .renderTarget) else { return nil }
                targets.append((t, r, z))
            }
            // The model drawn twice, as the four-up's two looks need it.
            let settings: ModelerViewSettings = {
                var s = ModelerViewSettings()
                s.layout = .four
                return s
            }()
            let drawings = settings.drawings
            var hiddenAdded = false
            for (slot, paneLook) in drawings.looks.enumerated() {
                let look = ModelerViewport.Look(display: paneLook.display, showsEdges: paneLook.showsEdges,
                                                colourHex: ModeledSolid.defaultColor, dark: true)
                let made = ModelerViewport.model(ModelerViewportPerfTests.shape, look: look)
                ModelerViewport.categorize(made, slot: slot)
                for node in [made.faces, made.depth, made.edges].compactMap({ $0 }) { scene.rootNode.addChildNode(node) }
                if look.display.showsHiddenEdges, !hiddenAdded,
                   let hidden = ModelerViewport.hiddenEdges(made.runs, look: look) {
                    ModelerViewport.setCategory(hidden, ModelerViewport.Category.hiddenEdges)
                    scene.rootNode.addChildNode(hidden)
                    hiddenAdded = true
                }
            }
            let bounds = (lo, hi)
            for pane in 0..<4 {
                let node = SCNNode()
                let cam = SCNCamera()
                cam.zNear = 0.01
                cam.zFar = 5_000
                let camera = settings.startCamera(pane: pane, bounds: bounds)
                cam.fieldOfView = camera.fieldOfView
                cam.usesOrthographicProjection = camera.parallel
                cam.orthographicScale = camera.halfHeightAtTarget
                cam.categoryBitMask = ModelerViewport.cameraCategories(slot: drawings.slot[pane] ?? 0,
                                                                       pane: settings.panes[pane], eyeAboveGround: true)
                node.camera = cam
                Self.point(node, camera)
                scene.rootNode.addChildNode(node)
                cameras.append(node)
                let renderer = SCNRenderer(device: device, options: nil)
                renderer.scene = scene
                renderer.pointOfView = node
                renderers.append(renderer)
            }
        }

        static func point(_ node: SCNNode, _ camera: ModelerCamera) {
            node.simdPosition = SIMD3(Float(camera.eye.x), Float(camera.eye.y), Float(camera.eye.z))
            let up = camera.up
            node.simdLook(at: SIMD3(Float(camera.target.x), Float(camera.target.y), Float(camera.target.z)),
                          up: SIMD3(Float(up.x), Float(up.y), Float(up.z)), localFront: SIMD3(0, 0, -1))
        }

        /// One frame of an orbit in the Iso viewport: it turns `step` times
        /// 3 degrees, and all four viewports are drawn, as the shared scene
        /// changing draws them all; waited for.
        /// How long each viewport took on its own, in the last `draw(each:)`.
        var paneMS: [Double] = [0, 0, 0, 0]

        func draw(_ step: Int, each: Bool = false) {
            var camera = framed
            camera.orbit(by: Double(step) * 3 / (ModelerCamera.orbitRate * 180 / .pi), 0)
            Self.point(cameras[3], camera)
            var last: MTLCommandBuffer?
            for pane in 0..<4 {
                let began = ContinuousClock.now
                let pass = MTLRenderPassDescriptor()
                pass.colorAttachments[0].texture = targets[pane].colour
                pass.colorAttachments[0].resolveTexture = targets[pane].resolve
                pass.colorAttachments[0].loadAction = .clear
                pass.colorAttachments[0].storeAction = .multisampleResolve
                pass.colorAttachments[0].clearColor = MTLClearColor(red: 0.13, green: 0.13, blue: 0.13, alpha: 1)
                pass.depthAttachment.texture = targets[pane].depth
                pass.depthAttachment.loadAction = .clear
                pass.depthAttachment.storeAction = .dontCare
                guard let buffer = queue.makeCommandBuffer() else { return }
                // The scene as it stands now (`Stage.draw`).
                SCNTransaction.flush()
                renderers[pane].render(atTime: CFAbsoluteTimeGetCurrent(), viewport: CGRect(x: 0, y: 0, width: width, height: height),
                                commandBuffer: buffer, passDescriptor: pass)
                buffer.commit()
                last = buffer
                if each {
                    buffer.waitUntilCompleted()
                    paneMS[pane] = ModelerViewportPerfTests.ms(ContinuousClock.now - began)
                }
            }
            last?.waitUntilCompleted()
        }

        /// A small picture of what viewport `pane` draws.
        func picture(_ pane: Int) -> NSImage {
            return renderers[pane].snapshot(atTime: 0, with: CGSize(width: 254, height: 217), antialiasingMode: .none)
        }
    }

    @Test("Orbiting it in four viewports, each a quarter of 2030 by 1736 at 4x, draws all four inside 16.7 ms")
    func fourUpOrbitHoldsSixty() throws {
        _ = Self.shape
        let stage = try #require(FourUp(width: 1015, height: 868))
        stage.draw(0)
        stage.draw(1)
        var frames: [Double] = []
        // This Mac, 2026-12-14: see the [perf] line; 60 fps is 16.7ms.
        _ = MachineSpeed.checkFrames("Modelling view four-up orbit, 20,184 faces, four 1015x868 4x MSAA",
                                     baselineMS: 1.2, frames: 30) { step in
            let start = ContinuousClock.now
            stage.draw(step + 2)
            frames.append(Self.ms(ContinuousClock.now - start))
        }
        frames.sort()
        let median = frames[frames.count / 2], worst = frames[frames.count * 95 / 100]
        stage.draw(40, each: true)
        print("[perf] four-up, each viewport on its own: " + stage.paneMS.map { String(format: "%.2fms", $0) }.joined(separator: " "))
        // Each viewport draws its own look: the three flat ones the
        // wireframe, the Iso one the shaded model, and every one of them
        // draws the model (plenty of pixels off the ground's grey).
        var shares: [Double] = []
        for pane in 0..<4 {
            let picture = stage.picture(pane)
            if let dump = ProcessInfo.processInfo.environment["PHOTONZ_MODELER_PERF_DUMP"], let tiff = picture.tiffRepresentation {
                try? tiff.write(to: URL(fileURLWithPath: "\(dump)/four-up-\(pane).tiff"))
            }
            shares.append(Self.drawnShare(picture))
        }
        // The test model is 29 m wide and under 1 m tall, so seen flat from
        // the front or the side it is a thin strip.
        for (pane, share) in shares.enumerated() { #expect(share > 0.005, "viewport \(pane + 1) drew \(share) of its picture") }
        print(String(format: "[perf] modelling view four-up, 20,184 faces, four 1015x868 4x MSAA, orbiting Iso: frame (all four) median %.2fms, 95th %.2fms; drawn %@",
                     median, worst, shares.map { String(format: "%.0f%%", $0 * 100) }.joined(separator: " ")))
    }

    // MARK: Blueprints

    /// A 4K drawing (4096 by 2304) of lines on paper, as a scanned blueprint is.
    static func fourK(_ seed: Int) -> CGImage? {
        let w = 4096, h = 2304
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 0.99, green: 0.99, blue: 0.98, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setStrokeColor(CGColor(red: 0.11, green: 0.16, blue: 0.25, alpha: 1))
        ctx.setLineWidth(6)
        for i in 0..<40 {
            let r = CGFloat(200 + (i * 37 + seed * 11) % 900)
            ctx.strokeEllipse(in: CGRect(x: CGFloat(w / 2) - r * 1.6, y: CGFloat(h / 2) - r / 2, width: r * 3.2, height: r))
        }
        return ctx.makeImage()
    }

    /// Four 4K blueprints in the four-up: one in each of Top, Front and
    /// Right, flat behind the model, and a Back one; all four also standing
    /// in Iso in perspective, the most a viewport can be asked to draw.
    static func addBlueprints(to stage: FourUp) -> [ModelerBlueprint] {
        let (lo, hi) = bounds
        let centre = (lo + hi) * 0.5
        let span = max(hi.x - lo.x, hi.z - lo.z) * 1.2
        var placed: [ModelerBlueprint] = []
        let cameras = (0..<4).map { pane -> ModelerCamera? in
            var settings = ModelerViewSettings()
            settings.layout = .four
            return settings.startCamera(pane: pane, bounds: (lo, hi))
        }
        for (i, view) in [ModelerStandardView.top, .front, .right, .back].enumerated() {
            guard let picture = fourK(i) else { continue }
            let b = ModelerBlueprint(image: ImageRef(pixelSize: CGSize(width: picture.width, height: picture.height)),
                                     name: "4K \(view.title)", view: view, centre: centre,
                                     metresPerPixel: span / Double(picture.width), inPerspective: true)
            for showing in [ModelerBlueprint.Showing.behind, .standing] {
                let mask = ModelerViewport.blueprintCategories(b, as: showing, cameras: cameras)
                guard mask != 0 else { continue }
                let node = ModelerViewport.blueprintNode(b, picture: picture, behind: showing == .behind)
                ModelerViewport.setCategory(node, mask)
                stage.scene.rootNode.addChildNode(node)
            }
            placed.append(b)
        }
        for (pane, node) in stage.cameras.enumerated() {
            node.camera?.categoryBitMask |= ModelerViewport.Category.blueprint(pane)
        }
        return placed
    }

    @Test("Four 4K blueprints add under 1 ms to a four-up orbit frame, and every viewport draws them")
    func fourBlueprintsCostUnderAMillisecond() throws {
        _ = Self.shape
        // Two four-ups, alike but for the blueprints.
        let bare = try #require(FourUp(width: 1015, height: 868)), stage = try #require(FourUp(width: 1015, height: 868))
        for step in 0...1 { bare.draw(step); stage.draw(step) }
        let placed = Self.addBlueprints(to: stage)
        #expect(placed.count == 4)
        // The first frame uploads the four pictures (and makes their
        // mipmaps): a one-off on placing them, read separately.
        let upload = ContinuousClock.now
        stage.draw(2)
        let uploadMS = Self.ms(ContinuousClock.now - upload)
        stage.draw(3)
        // Turn about, a frame of each and which goes first swapped every
        // time, so whatever else the machine takes up is in both. Thirty of
        // one and then thirty of the other read 1.6, 3.7 and 3.7 ms on
        // unchanged code when something started in between (2026-12-22 and
        // 12-25), where alone they read nothing.
        var without: [Double] = [], with: [Double] = []
        func timed(_ four: FourUp, _ step: Int) -> Double {
            let start = ContinuousClock.now
            four.draw(step)
            return Self.ms(ContinuousClock.now - start)
        }
        // This Mac, 2026-12-14: see the [perf] line.
        _ = MachineSpeed.checkFrames("Modelling view four-up orbit, without and with four 4K blueprints",
                                     baselineMS: 2.4, frames: 40) { step in
            if step % 2 == 0 {
                without.append(timed(bare, step + 4)); with.append(timed(stage, step + 4))
            } else {
                with.append(timed(stage, step + 4)); without.append(timed(bare, step + 4))
            }
        }
        let costs = zip(with, without).map { $0 - $1 }.sorted()
        without.sort()
        with.sort()
        bare.draw(100)
        stage.draw(100)
        let before = (0..<4).map { bare.picture($0) }, after = (0..<4).map { stage.picture($0) }
        // Every viewport draws them: a good part of each picture changed.
        for pane in 0..<4 {
            if let dump = ProcessInfo.processInfo.environment["PHOTONZ_MODELER_PERF_DUMP"] {
                try? before[pane].tiffRepresentation?.write(to: URL(fileURLWithPath: "\(dump)/blueprints-\(pane)-without.tiff"))
                try? after[pane].tiffRepresentation?.write(to: URL(fileURLWithPath: "\(dump)/blueprints-\(pane)-with.tiff"))
            }
            let changed = Self.changedShare(before[pane], after[pane])
            #expect(changed > 0.03, "viewport \(pane + 1): \(changed) of its picture changed")
        }
        let cost = costs[costs.count / 2]
        let worst = with[with.count * 95 / 100] - without[without.count * 95 / 100]
        print(String(format: "[perf] modelling view four-up, four 4K blueprints (4096x2304, all four standing in Iso too), orbiting Iso: frame median %.2fms without, %.2fms with, cost %.2fms median, %.2fms at the 95th; first frame after placing them %.1fms",
                     without[without.count / 2], with[with.count / 2], cost, worst, uploadMS))
        // The bar from the task: under 1 ms a frame, the typical round's
        // difference.
        if MachineSpeed.isGating { #expect(cost < 1.0, "four 4K blueprints cost \(cost)ms a frame") }
    }

    // MARK: A big interior wearing patterns

    /// Twenty wavy panels over the 20,000 face model's ground, 160 by 160
    /// squares each: 1,024,000 triangles, each panel its own surface, as an
    /// interior's floors, walls and counters are
    /// (`materials-go-on-any-part-of-a-model-and-lie-on-i`).
    static let interior: ModelerViewport.Shape = {
        var mesh = PrimitiveMesh()
        let (lo, hi) = bounds
        let span = Float(hi.x - lo.x) / 5, deep = Float(hi.z - lo.z) / 4
        let n = 160
        for k in 0..<20 {
            let ox = Float(lo.x) + Float(k % 5) * span, oz = Float(lo.z) + Float(k / 5) * deep
            let start = UInt32(mesh.positions.count)
            for j in 0...n {
                for i in 0...n {
                    let u = Float(i) / Float(n), v = Float(j) / Float(n)
                    let a: Float = u * 9 + Float(k), b: Float = v * 7
                    let y: Float = 0.3 * sin(a) * cos(b)
                    let x: Float = ox + u * span * 0.95, z: Float = oz + v * deep * 0.95
                    mesh.positions.append(SIMD3(x, y, z))
                    let dx: Float = -2.7 / span * cos(a) * cos(b), dz: Float = 2.1 / deep * sin(a) * sin(b)
                    mesh.normals.append(simd_normalize(SIMD3<Float>(dx, 1, dz)))
                    mesh.uvs.append(SIMD2(u, v))
                }
            }
            var indices: [UInt32] = []
            indices.reserveCapacity(n * n * 6)
            for j in 0..<n {
                for i in 0..<n {
                    let a = start + UInt32(j * (n + 1) + i), b = a + 1, c = a + UInt32(n + 1), d = c + 1
                    indices += [a, c, b, b, c, d]
                }
            }
            mesh.surfaces.append(.init(name: "Face\(k)", indices: indices))
        }
        let (blo, bhi) = mesh.bounds
        mesh.extent = bhi - blo
        return ModelerViewport.Shape(mesh: mesh, runs: [])
    }()

    /// Twenty materials, each panel its own, each wearing a pattern made by
    /// code (every kind, at several sizes).
    static var interiorDress: ModelerViewport.Dress {
        let materials = NaturalMaterial.allCases
        let kinds = MaterialPattern.Kind.made
        var worn: [ModelWorn] = []
        for k in 0..<20 {
            let size: Double = 0.05 + 0.03 * Double(k % 5)
            let pattern = MaterialPattern(kind: kinds[k % kinds.count], size: size, colorHex: "#3A2E24",
                                          contrast: 0.7, relief: 0.002, seed: k)
            worn.append(ModelWorn(surface: "Face\(k)", material: materials[k % materials.count], pattern: pattern))
        }
        return ModelerViewport.Dress(worn: worn)
    }

    /// Twenty floors of wood: every species, every way boards are laid.
    static var woodDress: ModelerViewport.Dress {
        let species = WoodSpecies.allCases, layouts = BoardLayout.allCases
        let worn = (0..<20).map { k in
            var pattern = MaterialPattern(kind: .stripes, on: .rawWood)
            pattern.wood = WoodLook(species: species[k % species.count])
            pattern.layout = layouts[k % layouts.count]
            pattern.size = 0.09
            pattern.relief = 0.0004
            pattern.seed = k
            return ModelWorn(surface: "Face\(k)", material: .rawWood, pattern: pattern)
        }
        return ModelerViewport.Dress(worn: worn)
    }

    @Test("A 1,000,000 triangle interior wearing 20 patterned materials orbits inside 16.7 ms in Textured mode")
    func patternedInteriorHoldsSixty() throws {
        // This Mac, 2026-12-21: see the [perf] line, debug build, 2030 by
        // 1736 at 4x multisampling with the panels filling three quarters of
        // the picture; 60 fps is 16.7 ms. It read 0.40 ms until then because
        // the timed frames drew nothing (`Stage.draw`): it was really 43.
        try orbitInterior(wearing: Self.interiorDress, named: "20 patterned materials", baselineMS: 5)
    }

    @Test("A 1,000,000 triangle interior floored in 15 species of wood orbits inside 16.7 ms in Textured mode")
    func woodInteriorHoldsSixty() throws {
        try orbitInterior(wearing: Self.woodDress, named: "20 wood floors", baselineMS: 6)
    }

    /// Twenty of a building's surfaces: paint, stone, tile, brick, concrete
    /// and carpet, each at its real size.
    static var builtDress: ModelerViewport.Dress {
        let all: [BuiltSurface] = [.orangePeel, .knockdown, .skipTrowel, .venetian, .limewash, .stucco, .carrara, .calacatta,
                                   .graniteGrey, .slate, .square, .subway, .hexagon, .large, .brick, .concrete, .boardFormed,
                                   .terrazzo, .cutPile, .loopPile]
        return ModelerViewport.Dress(worn: all.enumerated().map { k, surface in
            var change = MaterialPattern.Change()
            change.surface = surface
            change.seed = k
            return ModelWorn(surface: "Face\(k)", material: surface.under, pattern: change.applied(to: nil))
        })
    }

    @Test("A 1,000,000 triangle interior in 20 of a building's surfaces orbits inside 16.7 ms in Textured mode")
    func builtInteriorHoldsSixty() throws {
        try orbitInterior(wearing: Self.builtDress, named: "20 built surfaces", baselineMS: 8)
    }

    func orbitInterior(wearing dress: ModelerViewport.Dress, named name: String, baselineMS: Double) throws {
        let shape = Self.interior
        #expect(shape.mesh.surfaces.reduce(0) { $0 + $1.indices.count } / 3 >= 1_000_000)
        let stage = try #require(Stage(width: 2030, height: 1736))
        let look = ModelerViewport.Look(display: .textured, colourHex: ModeledSolid.defaultColor,
                                        dress: dress, dark: true)
        stage.model.removeFromParentNode()
        stage.model = SCNNode()
        let made = ModelerViewport.model(shape, look: look)
        for node in [made.faces, made.depth, made.edges].compactMap({ $0 }) { stage.model.addChildNode(node) }
        stage.scene.lightingEnvironment.contents = ModelRenderer.studio
        stage.scene.rootNode.addChildNode(stage.model)
        // Close in, so the patterned panels fill the picture.
        stage.draw(0, reach: 0.9)
        stage.draw(1, reach: 0.9)
        var frames: [Double] = []
        _ = MachineSpeed.checkFrames("Modelling view orbit, Textured, 1,024,000 triangles, \(name)",
                                     baselineMS: baselineMS, frames: 30) { step in
            let start = ContinuousClock.now
            stage.draw(step + 2, reach: 0.9)
            frames.append(Self.ms(ContinuousClock.now - start))
        }
        frames.sort()
        let drawn = stage.share()
        #expect(drawn > 0.6, "the frame that was timed drew \(drawn) of the picture")
        let small = stage.renderer.snapshot(atTime: 0, with: CGSize(width: 406, height: 348), antialiasingMode: .none)
        if let dump = ProcessInfo.processInfo.environment["PHOTONZ_MODELER_PERF_DUMP"],
           let tiff = small.tiffRepresentation {
            try? tiff.write(to: URL(fileURLWithPath: "\(dump)/\(name).tiff"))
        }
        let seen = Self.drawnShare(small)
        #expect(seen > 0.6, "the panels cover \(seen) of the picture")
        print(String(format: "[perf] modelling view, Textured, %d triangles, %@, 2030x1736 4x MSAA orbit: frame median %.2fms, 95th %.2fms",
                     made.triangles, name, frames[frames.count / 2], frames[frames.count * 95 / 100]))
    }
}
