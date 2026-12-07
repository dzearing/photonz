import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import PhotonzCore
import Testing
import UniformTypeIdentifiers
@testable import PhotonzRender

/// A picture or clip shown inside a device, drawn by the model renderer
/// (`DeviceBuilder.swift`, `device-frames-show-a-recording-inside-a-macbook`).
///
/// The task's measured bar, which a flat picture with a fixed shadow fails:
/// over a three second turn from 0 to 30 degrees the picture's marks stay
/// within a pixel of where the device's screen puts them on every frame, the
/// contact shadow's area changes by at least 15 percent with the tilt, and
/// the glass reflection travels across the screen as the device turns.
@Suite("Devices are drawn with the picture on their screen", .serialized)
struct DeviceFrameRenderTests {

    typealias Pixels = SceneLightRenderTests.Pixels

    static let canvas = CGSize(width: 1600, height: 1000)
    static let context = CIContext()

    /// Where the four marks sit on the picture, as (u, v) from its top left,
    /// and their colours.
    static let marks: [(u: Double, v: Double, colour: (CGFloat, CGFloat, CGFloat))] = [
        (0.2, 0.2, (1, 0, 0)), (0.8, 0.2, (0, 1, 0)), (0.8, 0.8, (0, 0, 1)), (0.2, 0.8, (1, 1, 0)),
    ]

    /// A mid grey picture `width` by `height` with the four coloured marks,
    /// each a square a fortieth of the width across.
    static func marked(width: Int, height: Int, gray: CGFloat = 0.3) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: gray, green: gray, blue: gray, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let side = CGFloat(width) / 40
        for mark in marks {
            context.setFillColor(CGColor(srgbRed: mark.colour.0, green: mark.colour.1, blue: mark.colour.2, alpha: 1))
            // Core Graphics counts up from the bottom.
            let x = CGFloat(mark.u) * CGFloat(width), y = CGFloat(1 - mark.v) * CGFloat(height)
            context.fill(CGRect(x: x - side / 2, y: y - side / 2, width: side, height: side))
        }
        return context.makeImage()!
    }

    static func black(width: Int, height: Int) -> CGImage { marked(width: width, height: height, gray: 0) }

    /// A canvas with only the picture in `kind`, its box `box`, turned `pose`.
    static func document(_ kind: DeviceKind, picture: CGImage, store: ImageStore, box: CGRect,
                         pose: ModelPose, finish: DeviceFinish = .light, fit: ScreenFit? = nil) -> PhotonzDocument {
        var layer = Layer(name: "Recording", content: .image(store.register(picture)), frame: box)
        layer.device = DeviceFrame(kind: kind, finish: finish, fit: fit)
        layer.turn3D = LayerTurn3D(rotationX: pose.rotationX, rotationY: pose.rotationY)
        var doc = PhotonzDocument(canvasSize: canvas, layers: [layer])
        doc.light = SceneLight()
        return doc
    }

    /// A box of the device's own shape, `width` across, in the canvas's middle.
    static func box(_ kind: DeviceKind, width: CGFloat = 800) -> CGRect {
        let height = (width / CGFloat(kind.shape.aspect)).rounded()
        return CGRect(x: ((canvas.width - width) / 2).rounded(), y: ((canvas.height - height) / 2).rounded(),
                      width: width, height: height)
    }

    /// The middle of every mark's pixels, weighted by how strongly each is
    /// that mark's colour, in the order of `marks`; nil for a mark not seen.
    static func centres(in px: Pixels) -> [CGPoint?] {
        var sx = [Double](repeating: 0, count: 4), sy = sx, sw = sx
        px.data.withUnsafeBufferPointer { data in
            for y in 0..<px.height {
                for x in 0..<px.width {
                    let i = (y * px.width + x) * 4
                    guard data[i + 3] > 200 else { continue }
                    let r = Int(data[i]), g = Int(data[i + 1]), b = Int(data[i + 2])
                    // Red, green, blue, yellow: the weakest channel that is on
                    // over the strongest that is off.
                    let strengths = [min(r, 255) - max(g, b), g - max(r, b), b - max(r, g), min(r, g) - b]
                    for k in 0..<4 where strengths[k] > 90 {
                        let w = Double(strengths[k])
                        sx[k] += (Double(x) + 0.5) * w
                        sy[k] += (Double(y) + 0.5) * w
                        sw[k] += w
                    }
                }
            }
        }
        return (0..<4).map { sw[$0] > 0 ? CGPoint(x: sx[$0] / sw[$0], y: sy[$0] / sw[$0]) : nil }
    }

    /// Where the mark at (u, v) on a picture of `pictureAspect` should land:
    /// through the screen's fit window onto the device's screen, placed and
    /// turned as the renderer places the device, seen from the camera.
    static func expected(u: Double, v: Double, kind: DeviceKind, pictureAspect: Double, fit: ScreenFit,
                         box: CGRect, pose: ModelPose, doc: PhotonzDocument) -> CGPoint? {
        let shape = kind.shape
        let window = fit.window(pictureAspect: pictureAspect, screenAspect: shape.screenAspect)
        let su = (u - Double(window.offset.x)) / Double(window.scale.x)
        let sv = (v - Double(window.offset.y)) / Double(window.scale.y)
        let point = shape.place(shape.screenPoint(u: su, v: sv), in: box, pose: pose)
        return ModelView(projection: doc.projection, depth: 0).projectOntoPlane(point)
    }

    static func render(_ doc: PhotonzDocument, _ store: ImageStore) throws -> (Pixels, CGImage) {
        let image = try #require(DocumentRenderer().render(doc, store: store))
        return (Pixels(image), image)
    }

    /// Writes `image` under `PHOTONZ_DEVICE_SHOTS` when it is set, for a person to look at.
    static func keep(_ image: CGImage, _ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["PHOTONZ_DEVICE_SHOTS"] else { return }
        let url = URL(fileURLWithPath: folder).appendingPathComponent(name + ".png")
        try? FileManager.default.createDirectory(at: URL(fileURLWithPath: folder), withIntermediateDirectories: true)
        guard let out = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            return
        }
        CGImageDestinationAddImage(out, image, nil)
        CGImageDestinationFinalize(out)
    }

    @Test("Every device is drawn, its screen showing the picture the right way up", arguments: DeviceKind.allCases)
    func everyDevice(kind: DeviceKind) throws {
        let store = ImageStore()
        let box = Self.box(kind, width: kind == .iPhone ? 300 : 800)
        let picture = Self.marked(width: 1200, height: Int(1200 / kind.shape.screenAspect))
        for finish in DeviceFinish.allCases {
            for pose in [ModelPose(), ModelPose(rotationX: DeviceFrame.standardTip, rotationY: DeviceFrame.standardSwing)] {
                let doc = Self.document(kind, picture: picture, store: store, box: box, pose: pose, finish: finish)
                let (px, image) = try Self.render(doc, store)
                Self.keep(image, "\(kind.rawValue)-\(finish.rawValue)-\(Int(pose.rotationY))")
                let found = Self.centres(in: px)
                for (k, mark) in Self.marks.enumerated() {
                    let seen = try #require(found[k], "\(kind.title): mark \(mark.u),\(mark.v) not seen")
                    let want = try #require(Self.expected(u: mark.u, v: mark.v, kind: kind,
                                                          pictureAspect: kind.shape.screenAspect, fit: .fill,
                                                          box: box, pose: pose, doc: doc))
                    let off = hypot(seen.x - want.x, seen.y - want.y)
                    #expect(off < 1.5, "\(kind.title) \(finish) \(pose): mark \(mark.u),\(mark.v) at \(seen), wanted \(want)")
                }
            }
        }
    }

    @Test("A picture of another shape is fitted, never stretched: fill keeps its middle, fit shows it whole")
    func fitting() throws {
        let store = ImageStore()
        // A 16:9 recording in an upright phone, shown whole.
        let box = Self.box(.iPhone, width: 360)
        let wide = Self.marked(width: 1600, height: 900)
        for fit in ScreenFit.allCases {
            let doc = Self.document(.iPhone, picture: wide, store: store, box: box, pose: ModelPose(), fit: fit)
            let (px, image) = try Self.render(doc, store)
            Self.keep(image, "iphone-fit-\(fit.rawValue)")
            let found = Self.centres(in: px)
            for (k, mark) in Self.marks.enumerated() {
                let want = try #require(Self.expected(u: mark.u, v: mark.v, kind: .iPhone, pictureAspect: 16.0 / 9,
                                                      fit: fit, box: box, pose: ModelPose(), doc: doc))
                let seen = found[k]
                // Fill cuts the marks at 0.2 and 0.8 across off an upright phone.
                if fit == .fill {
                    #expect(seen == nil, "fill: mark \(mark.u),\(mark.v) should be cut away")
                } else {
                    let got = try #require(seen, "fit: mark \(mark.u),\(mark.v) not seen")
                    #expect(hypot(got.x - want.x, got.y - want.y) < 1.5, "fit: \(got) vs \(want)")
                }
            }
        }
    }

    /// The task's bar, part one: a three second turn at 30 frames a second,
    /// swing 0 to 30 and tip 0 to -15, every mark within a pixel of where
    /// the screen puts it on every frame. Returns the worst miss.
    @Test("Over a three second turn the picture stays pinned to the screen on every frame")
    func noSwimming() throws {
        let store = ImageStore()
        let kind = DeviceKind.macBookPro
        let box = Self.box(kind)
        let picture = Self.marked(width: 1512, height: 982)
        var worst = 0.0
        for frame in 0...90 {
            let t = Double(frame) / 90
            let pose = ModelPose(rotationX: -15 * t, rotationY: 30 * t)
            let doc = Self.document(kind, picture: picture, store: store, box: box, pose: pose)
            let (px, image) = try Self.render(doc, store)
            if frame % 30 == 0 { Self.keep(image, "turn-\(frame)") }
            let found = Self.centres(in: px)
            for (k, mark) in Self.marks.enumerated() {
                guard let seen = found[k],
                      let want = Self.expected(u: mark.u, v: mark.v, kind: kind, pictureAspect: 1512.0 / 982,
                                               fit: .fill, box: box, pose: pose, doc: doc) else {
                    Issue.record("frame \(frame): mark \(mark.u),\(mark.v) not seen")
                    continue
                }
                worst = max(worst, hypot(seen.x - want.x, seen.y - want.y))
            }
        }
        print("DEVICE-BAR worst mark miss over the turn: \(String(format: "%.3f", worst)) px")
        #expect(worst <= 1)
    }

    /// Pixels the contact shadow adds round `kind` in `pose`.
    static func shadowArea(_ kind: DeviceKind, pose: ModelPose) throws -> Int {
        let box = Self.box(kind)
        let doc = Self.document(kind, picture: Self.black(width: 64, height: 40), store: ImageStore(), box: box, pose: pose)
        let room = max(box.width, box.height) / 2
        let region = box.insetBy(dx: -room, dy: -room)
        let shot = ModelRenderer.Shot(region: region, box: box, pixelSize: region.size, pose: pose,
                                      view: ModelView(projection: doc.projection, depth: 0), light: SceneLight(),
                                      screens: [:])
        let frame = DeviceFrame(kind: kind)
        let with = try #require(ModelRenderer.shared.drawDevice(layer: UUID(), frame: frame, shot: shot, picture: nil))
        let without = try #require(ModelRenderer.shared.drawDevice(layer: UUID(), frame: frame, shot: shot,
                                                                   picture: nil, shadow: false))
        let a = Pixels(try #require(Self.context.createCGImage(with, from: with.extent)))
        let b = Pixels(try #require(Self.context.createCGImage(without, from: without.extent)))
        var count = 0
        for y in 0..<a.height { for x in 0..<a.width where a.alpha(x, y) > 10 && b.alpha(x, y) <= 10 { count += 1 } }
        return count
    }

    @Test("The contact shadow grows as the device tips toward the camera, as a shadow on a real floor does")
    func shadowFollowsTheTilt() throws {
        for kind in [DeviceKind.macBookPro, .iPhone] {
            let flat = try Self.shadowArea(kind, pose: ModelPose())
            let tipped = try Self.shadowArea(kind, pose: ModelPose(rotationX: -30))
            let change = Double(tipped - flat) / Double(max(flat, 1))
            print("DEVICE-BAR \(kind.title) shadow area: \(flat) px at 0, \(tipped) px at -30 tip, change \(String(format: "%.0f", change * 100)) percent")
            #expect(flat > 0)
            #expect(abs(change) >= 0.15)
        }
    }

    /// Where the light on a black screen is brightest, across the screen
    /// from 0 (its left edge) to 1 (its right), and how bright.
    static func reflection(swing: Double) throws -> (across: Double, level: Double) {
        let store = ImageStore()
        let kind = DeviceKind.iPad
        let box = Self.box(kind)
        let pose = ModelPose(rotationX: -8, rotationY: swing)
        let doc = Self.document(kind, picture: Self.black(width: 1452, height: 1000), store: store, box: box, pose: pose)
        // Only the screen's middle, inside its corners and marks.
        let (px, image) = try Self.render(doc, store)
        Self.keep(image, "reflection-\(Int(swing))")
        var sum = 0.0, weight = 0.0, total = 0.0, count = 0.0
        let shape = kind.shape
        for vStep in 1..<20 {
            for uStep in 1..<40 {
                let u = Double(uStep) / 40, v = Double(vStep) / 20
                // Stay off the marks.
                if Self.marks.contains(where: { abs($0.u - u) < 0.05 && abs($0.v - v) < 0.07 }) { continue }
                guard let at = ModelView(projection: doc.projection, depth: 0)
                    .projectOntoPlane(shape.place(shape.screenPoint(u: u, v: v), in: box, pose: pose)) else { continue }
                let x = Int(at.x), y = Int(at.y)
                guard x >= 0, y >= 0, x < px.width, y < px.height else { continue }
                let i = (y * px.width + x) * 4
                let level = (Double(px.data[i]) + Double(px.data[i + 1]) + Double(px.data[i + 2])) / 3
                sum += u * level * level
                weight += level * level
                total += level
                count += 1
            }
        }
        return (weight > 0 ? sum / weight : 0.5, total / max(count, 1))
    }

    @Test("The glass reflection travels across the screen as the device turns")
    func reflectionTravels() throws {
        var path: [(Double, Double, Double)] = []
        for swing in stride(from: 0.0, through: 30, by: 10) {
            let r = try Self.reflection(swing: swing)
            path.append((swing, r.across, r.level))
        }
        let line = path.map { String(format: "%.0f deg: %.2f across, level %.1f", $0.0, $0.1, $0.2) }.joined(separator: "; ")
        print("DEVICE-BAR reflection: \(line)")
        let travel = abs((path.last?.1 ?? 0) - (path.first?.1 ?? 0))
        #expect(travel >= 0.1, "the reflection moved \(travel) of the screen's width")
        // Faint: glass over a screen, never a mirror.
        #expect(path.allSatisfy { $0.2 > 2 && $0.2 < 90 })
    }

    /// The reel for the task's audit, only when `PHOTONZ_DEVICE_REEL` names a
    /// folder and `PHOTONZ_DEVICE_REEL_PICTURE` a screenshot to show: three
    /// and a half seconds at 30 frames a second of the picture turning on a
    /// pale backdrop, settling like a spring (Ease out back), once as a flat
    /// turned card (`before`, what Photonz could do until now) and once
    /// inside a MacBook Pro (`after`).
    @Test("The audit's reel, when asked for")
    func reel() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let folder = environment["PHOTONZ_DEVICE_REEL"], let path = environment["PHOTONZ_DEVICE_REEL_PICTURE"],
              let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let picture = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return }
        let size = CGSize(width: 1920, height: 1080)
        let store = ImageStore()
        let backdrop: CGImage = {
            let context = CGContext(data: nil, width: 1920, height: 1080, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            let colours = [CGColor(gray: 0.95, alpha: 1), CGColor(gray: 0.84, alpha: 1)] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: colours,
                                      locations: [0, 1])!
            context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 1080), end: .zero, options: [])
            return context.makeImage()!
        }()
        let back = Layer(name: "Backdrop", content: .image(store.register(backdrop)),
                         frame: CGRect(origin: .zero, size: size))
        let shown = store.register(picture)
        let deviceHeight = (860 / DeviceKind.macBookPro.shape.aspect).rounded()
        let deviceBox = CGRect(x: 530, y: ((1080 - deviceHeight) / 2 - 30).rounded(), width: 860, height: deviceHeight)
        let cardWidth: CGFloat = 900
        let cardHeight = (cardWidth * CGFloat(picture.height) / CGFloat(picture.width)).rounded()
        let cardBox = CGRect(x: (1920 - cardWidth) / 2, y: (1080 - cardHeight) / 2, width: cardWidth, height: cardHeight)
        let curve = EasingCurve.easeOutBack
        for (name, inDevice) in [("before", false), ("after", true)] {
            let out = URL(fileURLWithPath: folder).appendingPathComponent(name)
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            for frame in 0..<105 {
                let t = curve.value(at: min(Double(frame) / 90, 1))
                let pose = ModelPose(rotationX: -16 + 8 * t, rotationY: -38 + 50 * t)
                var layer = Layer(name: "Recording", content: .image(shown), frame: inDevice ? deviceBox : cardBox)
                if inDevice { layer.device = DeviceFrame(kind: .macBookPro) }
                // A flat card's tip runs the other way round: its top away is positive.
                layer.turn3D = LayerTurn3D(rotationX: pose.rotationX, rotationY: pose.rotationY)
                var doc = PhotonzDocument(canvasSize: size, layers: [back, layer])
                doc.light = SceneLight()
                let image = try #require(DocumentRenderer().render(doc, store: store))
                guard let file = CGImageDestinationCreateWithURL(
                    out.appendingPathComponent(String(format: "f%03d.png", frame)) as CFURL,
                    UTType.png.identifier as CFString, 1, nil) else { continue }
                CGImageDestinationAddImage(file, image, nil)
                CGImageDestinationFinalize(file)
            }
        }
    }
}
