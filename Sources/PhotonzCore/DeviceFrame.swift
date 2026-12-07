import CoreGraphics
import Foundation

// MARK: - A recording shown inside a device
//
// Apple's feature films and tools like Rotato put the app inside a real
// device at a three quarter angle and turn it slowly. Here a picture or a
// clip layer is put INSIDE a device the way a layer is extruded: the layer
// keeps its own content (a clip keeps playing, trimmed and cut as before),
// and `Layer.device` says which device it sits in, its finish and how the
// picture is fitted to the screen. The model renderer draws the device from
// the one camera and the one scene light, with the layer's picture on its
// screen, turned by the layer's own 3D turn, so it is keyed and sprung like
// any other turn.
//
// Every device is drawn by Photonz from the numbers below (published outside
// measurements, in millimetres), never from bought or downloaded art.
//
// Model space, the device's own: millimetres, x right, y UP, z toward the
// viewer, the way a 3D renderer counts. `DeviceShape.place` carries a point
// of it into the document's space exactly as the model renderer poses a
// model (`ModelRenderer.pose`).

/// Which device a layer is shown in.
public enum DeviceKind: String, Hashable, Codable, Sendable, CaseIterable {
    case macBookPro = "macbook-pro"
    case display
    case iPhone = "iphone"
    case iPad = "ipad"

    public var title: String {
        switch self {
        case .macBookPro: "MacBook Pro"
        case .display: "Studio Display"
        case .iPhone: "iPhone"
        case .iPad: "iPad"
        }
    }

    /// The device's shape, in millimetres.
    public var shape: DeviceShape { DeviceShape(kind: self) }
}

/// The colour of the device's body: silver aluminium, or a near black.
public enum DeviceFinish: String, Hashable, Codable, Sendable, CaseIterable {
    case light
    case dark

    public var title: String {
        switch self {
        case .light: "Silver"
        case .dark: "Black"
        }
    }
}

/// How a picture whose shape is not the screen's is fitted to it. Never
/// stretched.
public enum ScreenFit: String, Hashable, Codable, Sendable, CaseIterable {
    /// The screen is filled, the picture's middle kept and its overhang cut.
    case fill
    /// The whole picture is shown, with black bars where it is short.
    case fit

    public var title: String {
        switch self {
        case .fill: "Fill"
        case .fit: "Fit"
        }
    }

    /// Fill unless that would cut away more than a fifth of the picture's
    /// longer way: a 16:9 recording fills a MacBook's screen, and a landscape
    /// recording on an upright phone is shown whole.
    public static func automatic(pictureAspect: Double, screenAspect: Double) -> ScreenFit {
        guard pictureAspect > 0, screenAspect > 0, pictureAspect.isFinite, screenAspect.isFinite else { return .fill }
        let ratio = max(pictureAspect, screenAspect) / min(pictureAspect, screenAspect)
        return ratio <= 1.25 ? .fill : .fit
    }

    /// Which part of the picture each point of the screen shows: a point at
    /// (u, v) across the screen, each 0 to 1 from the top left, shows the
    /// picture at (u * scale.x + offset.x, v * scale.y + offset.y), and a
    /// point outside 0 to 1 is a black bar. Both ways scale alike, so the
    /// picture keeps its shape.
    public func window(pictureAspect: Double, screenAspect: Double) -> (scale: CGPoint, offset: CGPoint) {
        guard pictureAspect > 0, screenAspect > 0, pictureAspect.isFinite, screenAspect.isFinite else {
            return (CGPoint(x: 1, y: 1), .zero)
        }
        let wider = pictureAspect > screenAspect
        switch (self, wider) {
        case (.fill, true):
            let s = screenAspect / pictureAspect
            return (CGPoint(x: s, y: 1), CGPoint(x: (1 - s) / 2, y: 0))
        case (.fill, false):
            let s = pictureAspect / screenAspect
            return (CGPoint(x: 1, y: s), CGPoint(x: 0, y: (1 - s) / 2))
        case (.fit, true):
            let s = pictureAspect / screenAspect
            return (CGPoint(x: 1, y: s), CGPoint(x: 0, y: -(s - 1) / 2))
        case (.fit, false):
            let s = screenAspect / pictureAspect
            return (CGPoint(x: s, y: 1), CGPoint(x: -(s - 1) / 2, y: 0))
        }
    }
}

/// What makes a layer shown inside a device.
public struct DeviceFrame: Hashable, Codable, Sendable {
    public var kind: DeviceKind
    public var finish: DeviceFinish
    /// How the picture fits the screen. Nil chooses for the picture it has
    /// (`ScreenFit.automatic`), so a clip swapped for another of a different
    /// shape is still fitted sensibly.
    public var fit: ScreenFit?

    public init(kind: DeviceKind, finish: DeviceFinish = .light, fit: ScreenFit? = nil) {
        self.kind = kind
        self.finish = finish
        self.fit = fit
    }

    /// The fit a picture of `pictureAspect` gets on this device's screen.
    public func fit(pictureAspect: Double) -> ScreenFit {
        fit ?? .automatic(pictureAspect: pictureAspect, screenAspect: kind.shape.screenAspect)
    }

    /// The tip and swing a device square on to the camera is given when it
    /// is put in one: the three quarter view a product film opens on, looking
    /// a little down on it (its top toward the viewer, so a MacBook shows its
    /// keyboard and the floor under it shows its shadow).
    public static let standardTip: Double = -10
    public static let standardSwing: Double = -20
}

/// A device's shape: the numbers it is built from, in millimetres, in its
/// own space (x right, y up, z toward the viewer).
public struct DeviceShape: Hashable, Sendable {
    public let kind: DeviceKind

    // The body: a slab with rounded corners, `bodySize` wide, high and deep.
    // A MacBook's is its base, lying flat; the others stand up.
    public let bodySize: Point3D
    public let bodyCorner: Double
    /// The screen, as wide and high as this, with corners this round.
    public let screenSize: CGSize
    public let screenCorner: Double
    /// A MacBook's lid: how far it leans back from upright, in degrees, and
    /// how thick it is. Nil for a device that is all one slab.
    public let lidLean: Double?
    public let lidThickness: Double
    /// A display's stand: its height under the panel, the foot's depth.
    public let standHeight: Double
    public let footDepth: Double

    public init(kind: DeviceKind) {
        self.kind = kind
        switch kind {
        case .macBookPro:
            // 14 inch MacBook Pro: 312.6 by 221.2, 15.5 closed. Its screen,
            // 3024 by 1964 pixels, sits 7.5 in from the sides and 8 from the top.
            bodySize = Point3D(x: 312.6, y: 9.5, z: 221.2)
            bodyCorner = 9
            screenSize = CGSize(width: 297.6, height: 193.3)
            screenCorner = 3
            lidLean = 18
            lidThickness = 5.5
            standHeight = 0
            footDepth = 0
        case .display:
            // Studio Display: a 623 by 362 panel 30 deep on a stand, a 27
            // inch 16:9 screen 597 by 336.
            bodySize = Point3D(x: 623, y: 362, z: 30)
            bodyCorner = 8
            screenSize = CGSize(width: 597, height: 335.8)
            screenCorner = 1.5
            lidLean = nil
            lidThickness = 0
            standHeight = 116
            footDepth = 170
        case .iPhone:
            // iPhone Pro: 71.5 by 146.6 by 8.25, the screen 1.9 in from every edge.
            bodySize = Point3D(x: 71.5, y: 146.6, z: 8.25)
            bodyCorner = 11.5
            screenSize = CGSize(width: 67.7, height: 142.8)
            screenCorner = 9.6
            lidLean = nil
            lidThickness = 0
            standHeight = 0
            footDepth = 0
        case .iPad:
            // 11 inch iPad Pro, held landscape: 249.7 by 177.5 by 5.3, its
            // screen 2420 by 1668 pixels, about 9 in from every edge.
            bodySize = Point3D(x: 249.7, y: 177.5, z: 5.3)
            bodyCorner = 14
            screenSize = CGSize(width: 231.4, height: 159.5)
            screenCorner = 10
            lidLean = nil
            lidThickness = 0
            standHeight = 0
            footDepth = 0
        }
    }

    /// The screen's width over its height.
    public var screenAspect: Double { Double(screenSize.width / screenSize.height) }

    /// How far in front of the face the screen's glass lies, so it never
    /// fights the face for the same depth.
    public static let screenLift: Double = 0.25

    /// The MacBook's hinge: the back top edge of the base.
    public var hinge: Point3D { Point3D(x: 0, y: bodySize.y, z: -bodySize.z / 2) }

    /// A MacBook lid's up direction and its face's outward direction.
    public var lidUp: Point3D {
        let lean = (lidLean ?? 0) * .pi / 180
        return Point3D(x: 0, y: cos(lean), z: -sin(lean))
    }

    public var lidOut: Point3D {
        let lean = (lidLean ?? 0) * .pi / 180
        return Point3D(x: 0, y: sin(lean), z: cos(lean))
    }

    /// Where the middle of the screen lies, in model space.
    public var screenCentre: Point3D {
        switch kind {
        case .macBookPro:
            // Up the lid from the hinge: the lid is as tall as the base is
            // deep, and the screen sits 8 from its top.
            let up = Double(bodySize.z) - 8 - Double(screenSize.height) / 2
            return hinge + lidUp * up + lidOut * Self.screenLift
        case .display:
            return Point3D(x: 0, y: standHeight + bodySize.y / 2, z: Self.screenLift)
        case .iPhone, .iPad:
            return Point3D(x: 0, y: 0, z: bodySize.z / 2 + Self.screenLift)
        }
    }

    /// The screen's way across (right) and way down, one long each.
    public var screenAcross: Point3D { Point3D(x: 1, y: 0, z: 0) }
    public var screenDown: Point3D {
        lidLean == nil ? Point3D(x: 0, y: -1, z: 0) : lidUp * -1
    }

    /// The point of the screen at (u, v), each 0 to 1 from its top left.
    public func screenPoint(u: Double, v: Double) -> Point3D {
        screenCentre + screenAcross * ((u - 0.5) * Double(screenSize.width))
            + screenDown * ((v - 0.5) * Double(screenSize.height))
    }

    /// The screen's corners: top left, top right, bottom right, bottom left.
    public var screenCorners: [Point3D] {
        [screenPoint(u: 0, v: 0), screenPoint(u: 1, v: 0), screenPoint(u: 1, v: 1), screenPoint(u: 0, v: 1)]
    }

    /// The smallest box holding the whole device (not its shadow).
    public var bounds: (low: Point3D, high: Point3D) {
        let w = bodySize.x / 2
        switch kind {
        case .macBookPro:
            let up = lidUp * bodySize.z
            let back = lidOut * -lidThickness
            let lidTop = hinge + up
            let lidBackTop = lidTop + back
            let lidBackBottom = hinge + back
            let zs = [bodySize.z / 2, -bodySize.z / 2, lidTop.z, lidBackTop.z, lidBackBottom.z]
            let ys = [0, bodySize.y, lidTop.y, lidBackTop.y, lidBackBottom.y]
            return (Point3D(x: -w, y: ys.min() ?? 0, z: zs.min() ?? 0),
                    Point3D(x: w, y: ys.max() ?? 0, z: zs.max() ?? 0))
        case .display:
            let back = -bodySize.z - 12
            return (Point3D(x: -w, y: 0, z: min(back - footDepth * 0.55, -bodySize.z)),
                    Point3D(x: w, y: standHeight + bodySize.y, z: footDepth * 0.25))
        case .iPhone, .iPad:
            return (Point3D(x: -w, y: -bodySize.y / 2, z: -bodySize.z / 2),
                    Point3D(x: w, y: bodySize.y / 2, z: bodySize.z / 2 + Self.screenLift))
        }
    }

    /// The middle of `bounds` and its size: what the renderer centres the
    /// model on and fits to the layer's box.
    public var middle: Point3D {
        let b = bounds
        return Point3D(x: (b.low.x + b.high.x) / 2, y: (b.low.y + b.high.y) / 2, z: (b.low.z + b.high.z) / 2)
    }

    public var extent: Point3D {
        let b = bounds
        return Point3D(x: b.high.x - b.low.x, y: b.high.y - b.low.y, z: b.high.z - b.low.z)
    }

    /// The device's width over its height, seen front on at rest: the shape
    /// of the box it fits.
    public var aspect: Double { extent.x / extent.y }

    /// Millimetres to the box's units: the device as big as fits `box`
    /// across and down, at rest.
    public func scale(in box: CGRect) -> Double {
        let e = extent
        guard e.x > 0, e.y > 0 else { return 0 }
        return min(Double(box.width) / e.x, Double(box.height) / e.y)
    }

    /// A point of the device (model space) in the document's space (x right,
    /// y down, z toward the viewer), the device fitted in `box` and turned by
    /// `pose` about the box's middle: tip first, then swing, exactly as the
    /// model renderer poses it.
    public func place(_ p: Point3D, in box: CGRect, pose: ModelPose) -> Point3D {
        let s = scale(in: box)
        let m = middle
        // Centred and scaled, y still up.
        let x = (p.x - m.x) * s, y = (p.y - m.y) * s, z = (p.z - m.z) * s
        // Tip: a turn of -tip about x (y up), so a positive tip sends the top away.
        let tip = -pose.rotationX * .pi / 180
        let y1 = y * cos(tip) - z * sin(tip)
        let z1 = y * sin(tip) + z * cos(tip)
        // Swing: a turn of +swing about y, so a positive swing sends the right side away.
        let swing = pose.rotationY * .pi / 180
        let x2 = x * cos(swing) + z1 * sin(swing)
        let z2 = -x * sin(swing) + z1 * cos(swing)
        return Point3D(x: Double(box.midX) + x2, y: Double(box.midY) - y1, z: z2)
    }

    /// The screen's rectangle inside `box`, the device at rest and seen
    /// straight on (no perspective).
    public func screenRect(in box: CGRect) -> CGRect {
        let corners = screenCorners.map { place($0, in: box, pose: ModelPose()) }
        let xs = corners.map(\.x), ys = corners.map(\.y)
        let minX = xs.min() ?? 0, maxX = xs.max() ?? 0, minY = ys.min() ?? 0, maxY = ys.max() ?? 0
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

private func + (a: Point3D, b: Point3D) -> Point3D { Point3D(x: a.x + b.x, y: a.y + b.y, z: a.z + b.z) }
private func * (a: Point3D, s: Double) -> Point3D { Point3D(x: a.x * s, y: a.y * s, z: a.z * s) }

extension Layer {

    /// Whether this layer can be shown inside a device: a picture or a clip,
    /// not a model, a block or anything that is not a picture.
    public var canWearDevice: Bool {
        guard model == nil, extrusion == nil else { return false }
        if case .image = content { return true }
        return false
    }

    /// The device this layer is drawn in, nil where it cannot wear one.
    public var drawnDevice: DeviceFrame? { canWearDevice ? device : nil }

    /// The picture's own width over height, nil where it has none.
    var devicePictureAspect: Double? {
        guard case .image(let ref) = content, ref.pixelSize.width > 0, ref.pixelSize.height > 0 else { return nil }
        return Double(ref.pixelSize.width / ref.pixelSize.height)
    }
}

extension PhotonzDocument {

    /// Shows the picture or clip `id` inside `device`, changes the device it
    /// is in, or takes it out with nil, as one change. False where the layer
    /// cannot wear a device.
    ///
    /// Put in: the device is fitted where the picture was, at most three
    /// fifths of the canvas (turned three quarter and seen in perspective, a
    /// bigger device runs off the frame), square on layers given the three
    /// quarter turn, and a document with no light given the standard one.
    /// Changed: the new device keeps the old one's middle and area, shrunk to
    /// stay inside four fifths of the canvas. Taken out: the picture comes
    /// back where the screen was, its own shape, square on again.
    @discardableResult
    public mutating func putInDevice(_ id: UUID, _ device: DeviceFrame?) -> Bool {
        guard let layer = layer(id: id), layer.canWearDevice else { return false }
        let canvas = canvasSize
        updateLayer(id: id) { layer in
            let old = layer.device
            layer.device = device
            let frame = layer.frame
            let centre = CGPoint(x: frame.midX, y: frame.midY)
            switch (old, device) {
            case (nil, let new?):
                let room = CGSize(width: min(frame.width, canvas.width * Self.deviceShare),
                                  height: min(frame.height, canvas.height * Self.deviceShare))
                layer.frame = Self.box(aspect: new.kind.shape.aspect, inside: room, centre: centre)
                var turn = layer.turn3D ?? LayerTurn3D()
                if abs(turn.rotationX) < 1e-9 && abs(turn.rotationY) < 1e-9 {
                    turn.rotationX = DeviceFrame.standardTip
                    turn.rotationY = DeviceFrame.standardSwing
                    layer.turn3D = turn
                }
            case (let was?, let new?) where was.kind != new.kind:
                let area = Double(frame.width * frame.height)
                let aspect = new.kind.shape.aspect
                var width = (area * aspect).squareRoot()
                // Never bigger than four fifths of the canvas either way.
                width = min(width, Double(canvas.width) * 0.8, Double(canvas.height) * 0.8 * aspect)
                layer.frame = Self.rounded(CGRect(x: Double(centre.x) - width / 2,
                                                  y: Double(centre.y) - width / aspect / 2,
                                                  width: width, height: width / aspect))
            case (let was?, nil):
                let screen = was.kind.shape.screenRect(in: frame)
                let aspect = layer.devicePictureAspect ?? Double(screen.width / max(screen.height, 1))
                let width = Double(screen.width)
                layer.frame = Self.rounded(CGRect(x: Double(screen.midX) - width / 2,
                                                  y: Double(screen.midY) - width / aspect / 2,
                                                  width: width, height: width / aspect))
                // A flat picture still turned three quarter reads as a card
                // left askew: it comes out square on, at its depth.
                if var turn = layer.turn3D {
                    turn.rotationX = 0
                    turn.rotationY = 0
                    layer.turn3D = turn
                }
            default:
                break
            }
        }
        if device != nil, light == nil { light = SceneLight() }
        return true
    }

    /// How much of the canvas a device is put in at, at most, each way.
    public static let deviceShare: CGFloat = 0.6

    /// The biggest box of `aspect` inside `room`, centred on `centre`.
    static func box(aspect: Double, inside room: CGSize, centre: CGPoint) -> CGRect {
        let shape = aspect.isFinite && aspect > 0 ? aspect : 1
        var width = Double(room.width), height = width / shape
        if height > Double(room.height) {
            height = Double(room.height)
            width = height * shape
        }
        return rounded(CGRect(x: Double(centre.x) - width / 2, y: Double(centre.y) - height / 2,
                              width: width, height: height))
    }

    private static func rounded(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX.rounded(), y: rect.minY.rounded(), width: rect.width.rounded(), height: rect.height.rounded())
    }
}
