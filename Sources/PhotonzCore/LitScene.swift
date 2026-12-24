import CoreGraphics
import Foundation

// MARK: - A scene lit by modelled light
//
// The model a real-light render is made from (`LightTransport` in
// PhotonzRender): pieces are solids with materials standing in a room, lights
// are placed in it, the air between them can carry dust, and a camera looks
// at it all. Units are metres, y is up, and the camera's picture is top-left
// origin with y down like every other picture in the app.
//
// Pure value types: nothing here draws. What lives here is what can be worked
// out without a renderer and has to agree with it: where a point lands on
// screen, where a shadow falls, how a cone fades, where the dust is.

/// A point or direction in the scene, in metres.
public struct Vec3: Hashable, Codable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double

    public init(_ x: Double, _ y: Double, _ z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    public static let zero = Vec3(0, 0, 0)

    public static func + (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x + b.x, a.y + b.y, a.z + b.z) }
    public static func - (a: Vec3, b: Vec3) -> Vec3 { Vec3(a.x - b.x, a.y - b.y, a.z - b.z) }
    public static func * (a: Vec3, s: Double) -> Vec3 { Vec3(a.x * s, a.y * s, a.z * s) }
    public static prefix func - (a: Vec3) -> Vec3 { Vec3(-a.x, -a.y, -a.z) }

    public func dot(_ b: Vec3) -> Double { x * b.x + y * b.y + z * b.z }
    /// Part way from this to `b`: none of it at 0, all of it at 1.
    public func mixed(with b: Vec3, by t: Double) -> Vec3 { self * (1 - t) + b * t }
    public func cross(_ b: Vec3) -> Vec3 {
        Vec3(y * b.z - z * b.y, z * b.x - x * b.z, x * b.y - y * b.x)
    }
    public var length: Double { dot(self).squareRoot() }
    /// This direction at length one; the zero vector stays zero.
    public var normalized: Vec3 {
        let l = length
        return l > 0 ? self * (1 / l) : .zero
    }
}

/// A box in the scene, lined up with its axes.
public struct LitBounds: Hashable, Codable, Sendable {
    public var min: Vec3
    public var max: Vec3

    public init(min: Vec3, max: Vec3) {
        self.min = min
        self.max = max
    }

    public var size: Vec3 { max - min }

    public func contains(_ p: Vec3) -> Bool {
        p.x >= min.x && p.x <= max.x && p.y >= min.y && p.y <= max.y && p.z >= min.z && p.z <= max.z
    }
}

/// An endless flat surface: what a shadow lands on when it is predicted.
public struct LitPlane: Hashable, Sendable {
    public var point: Vec3
    public var normal: Vec3

    public init(point: Vec3, normal: Vec3) {
        self.point = point
        self.normal = normal.normalized
    }
}

// MARK: Camera

/// The eye the scene is seen from: where it stands, what it looks at, and how
/// tall a slice of the world fills the frame (the vertical field of view).
public struct LitCamera: Hashable, Codable, Sendable {
    public var position: Vec3
    public var target: Vec3
    /// Degrees from the top of the frame to the bottom.
    public var fieldOfView: Double
    /// How far it rolls about the way it looks, in degrees: positive turns
    /// the picture clockwise on the screen, as `SceneCamera.roll` does. Nil
    /// is level.
    public var roll: Double?
    /// The glass it is seen through, traced: an opening the eye's rays start
    /// across and a plane they all meet on, so what is off that plane blurs
    /// by the thin lens's circle (`CameraLens`). Nil is a pinhole, every
    /// scene before lenses.
    public var optics: LitOptics?

    public init(position: Vec3, target: Vec3, fieldOfView: Double = 40, roll: Double? = nil,
                optics: LitOptics? = nil) {
        self.position = position
        self.target = target
        self.fieldOfView = fieldOfView
        self.roll = roll
        self.optics = optics
    }

    /// The camera's own axes: forward into the scene, right, and up.
    public var basis: (forward: Vec3, right: Vec3, up: Vec3) {
        let forward = (target - position).normalized
        var right = forward.cross(Vec3(0, 1, 0)).normalized
        if right == .zero { right = Vec3(1, 0, 0) }
        let up = right.cross(forward)
        guard let roll, roll != 0, roll.isFinite else { return (forward, right, up) }
        // The camera turns the other way to the picture.
        let a = roll * .pi / 180
        return (forward, right * cos(a) + up * sin(a), up * cos(a) - right * sin(a))
    }

    /// The point in the scene seen at `pixel` (top-left origin, y down) that
    /// lies `forwardDepth` along the camera's forward axis: what a depth read
    /// off the tracer's first hit stands for.
    public func point(atPixel pixel: CGPoint, forwardDepth: Double, in size: CGSize) -> Vec3 {
        let (f, r, u) = basis
        let aspect = Double(size.width / max(size.height, 1))
        let nx = Double(pixel.x / max(size.width, 1)) * 2 - 1
        let ny = 1 - Double(pixel.y / max(size.height, 1)) * 2
        return position + (f + r * (nx * tanHalf * aspect) + u * (ny * tanHalf)) * forwardDepth
    }

    var tanHalf: Double { tan(min(max(fieldOfView, 1), 170) * .pi / 360) }

    /// Where a point lands in a picture of `size` (top-left origin, y down),
    /// or nil when it is behind the camera.
    public func project(_ point: Vec3, in size: CGSize) -> CGPoint? {
        let (f, r, u) = basis
        let d = point - position
        let depth = d.dot(f)
        guard depth > 1e-9 else { return nil }
        let aspect = Double(size.width / max(size.height, 1))
        let nx = d.dot(r) / (depth * tanHalf * aspect)
        let ny = d.dot(u) / (depth * tanHalf)
        return CGPoint(x: (nx + 1) / 2 * Double(size.width), y: (1 - ny) / 2 * Double(size.height))
    }

    /// The direction of the ray from the eye through a pixel position.
    public func ray(through pixel: CGPoint, in size: CGSize) -> Vec3 {
        let (f, r, u) = basis
        let aspect = Double(size.width / max(size.height, 1))
        let nx = Double(pixel.x / max(size.width, 1)) * 2 - 1
        let ny = 1 - Double(pixel.y / max(size.height, 1)) * 2
        return (f + r * (nx * tanHalf * aspect) + u * (ny * tanHalf)).normalized
    }

    /// How far along its forward axis the camera sees a point.
    public func depth(of point: Vec3) -> Double { (point - position).dot(basis.forward) }
}

/// A traced camera's glass (`LitCamera.optics`).
public struct LitOptics: Hashable, Codable, Sendable {
    /// The opening's radius, in metres (`CameraLens.tracedApertureRadius`).
    public var radius: Double
    /// How far ahead the plane held sharp stands, in metres along the way
    /// the camera looks.
    public var focusDistance: Double
    /// Blades closing the opening: 0 round, else a polygon of that many sides.
    public var blades: Int
    /// How far the opening is clipped toward the frame's edge, 0 to 1.
    public var catsEye: Double
    /// Barrel (negative) or pincushion (positive) bending, -1 to 1.
    public var distortion: Double
    /// How far the plane held sharp is tipped, in degrees, and which way on
    /// the screen (0 top to bottom).
    public var tilt: Double
    public var tiltDirection: Double

    public init(radius: Double, focusDistance: Double, blades: Int = 0, catsEye: Double = 0,
                distortion: Double = 0, tilt: Double = 0, tiltDirection: Double = 0) {
        self.radius = radius
        self.focusDistance = focusDistance
        self.blades = blades
        self.catsEye = catsEye
        self.distortion = distortion
        self.tilt = tilt
        self.tiltDirection = tiltDirection
    }

    /// The circle of confusion's diameter, in pixels of a picture `height`
    /// tall seen at `fieldOfView`, of a point `distance` metres ahead.
    public func blurDiameter(atDistance distance: Double, fieldOfView: Double, height: Double) -> Double {
        guard distance > 0, focusDistance > 0 else { return 0 }
        let tanHalf = tan(min(max(fieldOfView, 1), 170) * .pi / 360)
        return 2 * radius * abs(1 / focusDistance - 1 / distance) / (2 * tanHalf) * height
    }
}

// MARK: Lights

/// One light placed in the scene.
public struct LitLight: Hashable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// A cone of light from a point, like a theatre spot or a torch.
        case spot
        /// A bare bulb: light every way from a point.
        case omni
        /// Light from so far away that its rays are parallel.
        case sun
        /// A glowing panel, like a softbox or a lit window: light from a
        /// square face, toward where it is aimed.
        case area
    }

    public var kind: Kind
    /// Where it stands. A sun's is only where its direction comes from.
    public var position: Vec3
    /// What it is aimed at (spot, area) or toward (sun). Unused by an omni.
    public var target: Vec3
    public var colorHex: String
    /// How bright: watts-like for the point lights (falling off with the
    /// square of distance), and the light on a surface square on to a sun.
    public var intensity: Double
    /// How big the light itself is, in metres across. A larger light throws
    /// softer shadows. For a sun it is the angular size, in degrees.
    public var size: Double
    /// The spot's cone, in degrees from one edge to the other.
    public var coneAngle: Double
    /// How much of the cone fades out to its edge, 0 (a hard edge) to 1.
    public var softEdge: Double
    /// An area light over a glowing pane's face (`LitSolid.glowLight`):
    /// its true width and height, lit on both sides, never itself seen or
    /// flaring (the pane is what the eye sees). Nil for a placed light.
    public var panel: LitGlowPanel?
    /// The glowing solid this light stands in for, by name.
    public var glowOf: String?

    public init(kind: Kind, position: Vec3, target: Vec3, colorHex: String = "#FFFFFF",
                intensity: Double = 20, size: Double = 0.1, coneAngle: Double = 30, softEdge: Double = 0.25) {
        self.kind = kind
        self.position = position
        self.target = target
        self.colorHex = colorHex
        self.intensity = intensity
        self.size = size
        self.coneAngle = coneAngle
        self.softEdge = softEdge
    }

    public static func spot(at position: Vec3, aimedAt target: Vec3, coneAngle: Double = 30,
                            softEdge: Double = 0.25, colorHex: String = "#FFFFFF", intensity: Double = 40,
                            size: Double = 0.08) -> LitLight {
        LitLight(kind: .spot, position: position, target: target, colorHex: colorHex, intensity: intensity,
                 size: size, coneAngle: coneAngle, softEdge: softEdge)
    }

    public static func omni(at position: Vec3, colorHex: String = "#FFFFFF", intensity: Double = 20,
                            size: Double = 0.06) -> LitLight {
        LitLight(kind: .omni, position: position, target: position - Vec3(0, 1, 0), colorHex: colorHex,
                 intensity: intensity, size: size)
    }

    /// A sun shining from the direction of `from` toward the middle of the
    /// scene.
    public static func sun(from: Vec3, colorHex: String = "#FFFFFF", intensity: Double = 3,
                           angularSize: Double = 0.5) -> LitLight {
        LitLight(kind: .sun, position: from, target: .zero, colorHex: colorHex, intensity: intensity,
                 size: angularSize)
    }

    public static func area(at position: Vec3, aimedAt target: Vec3, size: Double = 1,
                            colorHex: String = "#FFFFFF", intensity: Double = 30) -> LitLight {
        LitLight(kind: .area, position: position, target: target, colorHex: colorHex, intensity: intensity,
                 size: size)
    }

    /// The way the light shines: from it toward its target.
    public var direction: Vec3 { (target - position).normalized }

    /// Linear-ish 0 to 1 red, green and blue of its colour.
    public var rgb: Vec3 { LitColor.rgb(colorHex) }

    /// The cone's half angle and the half angle where it starts to fade.
    public var coneHalfAngles: (outer: Double, inner: Double) {
        let outer = min(max(coneAngle, 1), 170) / 2
        return (outer, outer * (1 - min(max(softEdge, 0), 1)))
    }

    /// How much of the light reaches a point by its cone alone: 1 inside,
    /// 0 outside, eased between across the soft edge. Every kind but a spot
    /// is 1 everywhere. The renderer works this the same way.
    public func coneFactor(toward point: Vec3) -> Double {
        guard kind == .spot else { return 1 }
        let (outer, inner) = coneHalfAngles
        let cosOuter = cos(outer * .pi / 180), cosInner = cos(inner * .pi / 180)
        let c = (point - position).normalized.dot(direction)
        if c >= cosInner { return 1 }
        if c <= cosOuter { return 0 }
        let t = (c - cosOuter) / max(cosInner - cosOuter, 1e-9)
        return t * t * (3 - 2 * t)
    }

    /// Where the shadow of `point` lands on `plane`, from the middle of this
    /// light: nil when the light cannot throw it there (the point is beyond
    /// the plane from the light, or level with it).
    public func shadow(of point: Vec3, on plane: LitPlane) -> Vec3? {
        let along: Vec3 = kind == .sun ? (target - position).normalized : (point - position).normalized
        let denom = along.dot(plane.normal)
        guard abs(denom) > 1e-12 else { return nil }
        let t = (plane.point - point).dot(plane.normal) / denom
        guard t > 0 else { return nil }
        if kind != .sun {
            // The light has to be on the far side of the point from the plane.
            let lightSide = (position - plane.point).dot(plane.normal)
            let pointSide = (point - plane.point).dot(plane.normal)
            guard lightSide > pointSide else { return nil }
        }
        return point + along * t
    }
}

enum LitColor {
    /// `#RRGGBB` for 0 to 1 red, green and blue.
    static func hex(_ c: Vec3) -> String {
        func byte(_ v: Double) -> Int { Int((min(max(v.isFinite ? v : 0, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(c.x), byte(c.y), byte(c.z))
    }

    /// Whether `hex` is a colour `#RRGGBB` (the hash may be left off).
    static func isHex(_ hex: String) -> Bool {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        return s.count == 6 && UInt32(s, radix: 16) != nil
    }

    /// Light from a colour as it is written, and back.
    static func linear(_ c: Vec3) -> Vec3 {
        func one(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return Vec3(one(c.x), one(c.y), one(c.z))
    }
    static func encoded(_ c: Vec3) -> Vec3 {
        func one(_ v: Double) -> Double { v <= 0.003_130_8 ? max(v, 0) * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055 }
        return Vec3(one(c.x), one(c.y), one(c.z))
    }

    static func rgb(_ hex: String) -> Vec3 {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return Vec3(1, 1, 1) }
        return Vec3(Double((v >> 16) & 0xFF) / 255, Double((v >> 8) & 0xFF) / 255, Double(v & 0xFF) / 255)
    }
}

// MARK: Solids

/// What a solid's surface is made of, in the terms every physically based
/// renderer uses.
public struct LitMaterial: Hashable, Codable, Sendable {
    public var colorHex: String
    /// 0 is a mirror, 1 is chalk.
    public var roughness: Double
    /// 0 is paint, plastic or stone; 1 is bare metal.
    public var metalness: Double
    /// A thin glossy varnish over the surface, 0 to 1.
    public var clearcoat: Double
    /// How much light passes through, as glass does, 0 to 1.
    public var transmission: Double
    /// The layers of a real material beyond these (a metal's measured
    /// constants, grooves, sheen, light under the surface, fine detail):
    /// nil for a plain surface (`NaturalMaterial`).
    public var surface: LitSurface?

    public init(colorHex: String, roughness: Double = 0.5, metalness: Double = 0, clearcoat: Double = 0,
                transmission: Double = 0, surface: LitSurface? = nil) {
        self.colorHex = colorHex
        self.roughness = roughness
        self.metalness = metalness
        self.clearcoat = clearcoat
        self.transmission = transmission
        self.surface = surface
    }

    /// The smoothest a surface is drawn: a perfect mirror has a highlight no
    /// sample would ever find.
    public static let smoothest = 0.03

    public var bounded: LitMaterial {
        var m = self
        m.roughness = min(max(roughness, Self.smoothest), 1)
        m.metalness = min(max(metalness, 0), 1)
        m.clearcoat = min(max(clearcoat, 0), 1)
        m.transmission = min(max(transmission, 0), 1)
        m.surface = surface?.bounded
        return m
    }

    public var rgb: Vec3 { LitColor.rgb(colorHex) }

    /// Clear glass, faintly tinted: light bends through it and is thrown
    /// on in bright patches where it gathers.
    public static func glass(colorHex: String = "#F4F8FA", roughness: Double = smoothest) -> LitMaterial {
        LitMaterial(colorHex: colorHex, roughness: roughness, transmission: 1)
    }

    /// Whether any light passes through it.
    public var isGlass: Bool { bounded.transmission > 0 }
}

// MARK: Glass

/// How light bends at glass, the way the renderer works it: what a test
/// predicts a picture against.
public enum LitGlass {
    /// Window and bottle glass.
    public static let ior = 1.5

    /// The way a ray goes on after crossing from a medium of index `from`
    /// into one of index `into` through a surface facing `normal` (either
    /// side), or nil when it cannot cross and is all reflected.
    public static func refract(_ direction: Vec3, normal: Vec3, from: Double, into: Double) -> Vec3? {
        let d = direction.normalized
        var n = normal.normalized
        var cosi = -d.dot(n)
        if cosi < 0 { n = -n; cosi = -cosi }
        let eta = from / into
        let k = 1 - eta * eta * (1 - cosi * cosi)
        guard k >= 0 else { return nil }
        return (d * eta + n * (eta * cosi - k.squareRoot())).normalized
    }

    /// How much light a smooth surface between the two media reflects at
    /// `cosine` (of the angle from its normal), the rest going through:
    /// 1 when none can cross.
    public static func reflectance(cosine: Double, from: Double, into: Double) -> Double {
        let ci = min(max(abs(cosine), 0), 1)
        let eta = from / into
        let sin2t = eta * eta * (1 - ci * ci)
        guard sin2t < 1 else { return 1 }
        let ct = (1 - sin2t).squareRoot()
        let rs = (eta * ci - ct) / (eta * ci + ct)
        let rp = (ci - eta * ct) / (ci + eta * ct)
        return (rs * rs + rp * rp) / 2
    }

    /// How far sideways a pane `thickness` thick, tilted `tiltDegrees` from
    /// square on to the eye, moves what is seen through it: the ray leaves
    /// parallel to how it came, shifted.
    public static func sidewaysShift(thickness: Double, tiltDegrees: Double, ior: Double = ior) -> Double {
        let i = tiltDegrees * .pi / 180
        let s = sin(i)
        guard abs(s) > 0 else { return 0 }
        return thickness * s * (1 - cos(i) / (ior * ior - s * s).squareRoot())
    }
}

/// One piece of the scene as a real object.
public struct LitSolid: Hashable, Codable, Sendable {
    public enum Shape: Hashable, Codable, Sendable {
        /// A box with its edges rounded over by `bevel` metres: a card, a
        /// slab, a floor or a wall.
        case box(size: Vec3, bevel: Double)
        /// Words standing up in the solid's x-y plane, `height` metres from
        /// the bottom of the line to the top, `depth` thick, edges bevelled.
        case extrudedText(String, fontName: String, height: Double, depth: Double, bevel: Double)
        /// A picture standing in the solid's x-y plane, `width` by `height`
        /// metres and paper thin, cut to its picture: light and the eye pass
        /// wherever the picture is clear, so words throw word-shaped shadows.
        /// Its picture is `pictureName`.
        case cutout(width: Double, height: Double)
        /// A mesh of triangles (an imported model, an extruded layer), by
        /// name in the render's set of meshes, centred on the solid and
        /// scaled evenly to fit `size` metres: a model's own surfaces, lit
        /// and shadowed by its real shape.
        case mesh(String, size: Vec3)
    }

    public var name: String
    public var shape: Shape
    /// Where its middle stands.
    public var position: Vec3
    /// Turns in degrees about x, then y, then z.
    public var rotation: Vec3
    public var material: LitMaterial
    /// A picture laid on its front face (+z), by name in the render's set of
    /// pictures: a screenshot on a card.
    public var pictureName: String?
    /// A cutout card's second picture, by name, laid over the same face:
    /// where it covers, the card shines with its own picture's colours (a
    /// device's screen) and is not lit as paint, only gleaming as glass.
    public var shinePictureName: String?
    /// The light it gives off from within (`LitGlow`): nil for none.
    public var glow: LitGlow?

    public init(name: String = "", shape: Shape, position: Vec3, rotation: Vec3 = .zero,
                material: LitMaterial = LitMaterial(colorHex: "#BBBBBB"), pictureName: String? = nil,
                shinePictureName: String? = nil) {
        self.name = name
        self.shape = shape
        self.position = position
        self.rotation = rotation
        self.material = material
        self.pictureName = pictureName
        self.shinePictureName = shinePictureName
    }

    public static func box(size: Vec3, at position: Vec3, bevel: Double = 0, rotation: Vec3 = .zero,
                           material: LitMaterial = LitMaterial(colorHex: "#BBBBBB"),
                           name: String = "", pictureName: String? = nil) -> LitSolid {
        LitSolid(name: name, shape: .box(size: size, bevel: bevel), position: position, rotation: rotation,
                 material: material, pictureName: pictureName)
    }

    public static func extrudedText(_ text: String, fontName: String = "Helvetica-Bold", height: Double,
                                    depth: Double, bevel: Double, at position: Vec3, rotation: Vec3 = .zero,
                                    material: LitMaterial = LitMaterial(colorHex: "#BBBBBB"),
                                    name: String = "") -> LitSolid {
        LitSolid(name: name, shape: .extrudedText(text, fontName: fontName, height: height, depth: depth,
                                                  bevel: bevel),
                 position: position, rotation: rotation, material: material)
    }

    /// The turn as three rows of a matrix taking the solid's own axes to the
    /// world's: x, then y, then z.
    public var rotationRows: (Vec3, Vec3, Vec3) {
        let (ax, ay, az) = (rotation.x * .pi / 180, rotation.y * .pi / 180, rotation.z * .pi / 180)
        let (cx, sx, cy, sy, cz, sz) = (cos(ax), sin(ax), cos(ay), sin(ay), cos(az), sin(az))
        // R = Rz * Ry * Rx, applied to a column vector.
        return (Vec3(cz * cy, cz * sy * sx - sz * cx, cz * sy * cx + sz * sx),
                Vec3(sz * cy, sz * sy * sx + cz * cx, sz * sy * cx - cz * sx),
                Vec3(-sy, cy * sx, cy * cx))
    }

    /// The turn (degrees about x, then y, then z) that stands a solid with
    /// its front (+z) facing `front` and its top (+y) toward `up`. `up` is
    /// straightened to be square to `front`.
    public static func rotation(facing front: Vec3, up: Vec3) -> Vec3 {
        let n = front.normalized
        var b = (up - n * up.dot(n)).normalized
        if b == .zero { b = abs(n.y) < 0.99 ? (Vec3(0, 1, 0) - n * n.y).normalized : Vec3(0, 0, -1) }
        let a = b.cross(n)
        // Columns of R are where the solid's own x, y and z go: a, b, n.
        let r20 = a.z, r21 = b.z, r22 = n.z, r10 = a.y, r00 = a.x
        let y = asin(min(max(-r20, -1), 1))
        let x: Double, z: Double
        if abs(r20) < 0.999_999 {
            x = atan2(r21, r22)
            z = atan2(r10, r00)
        } else {
            // Gimbal lock: fold the turn into x.
            x = atan2(-b.x * (r20 < 0 ? 1 : -1), b.y)
            z = 0
        }
        return Vec3(x * 180 / .pi, y * 180 / .pi, z * 180 / .pi)
    }

    /// A point of the solid's own frame in the world.
    public func toWorld(_ local: Vec3) -> Vec3 {
        let (r0, r1, r2) = rotationRows
        return Vec3(r0.dot(local), r1.dot(local), r2.dot(local)) + position
    }

    /// A world point in the solid's own frame.
    public func toLocal(_ world: Vec3) -> Vec3 {
        let (r0, r1, r2) = rotationRows
        let d = world - position
        // The transpose undoes a rotation.
        return Vec3(r0.x * d.x + r1.x * d.y + r2.x * d.z,
                    r0.y * d.x + r1.y * d.y + r2.y * d.z,
                    r0.z * d.x + r1.z * d.y + r2.z * d.z)
    }
}

// MARK: Air

/// The air the light travels through: how thick a haze it carries, which
/// way that haze throws light, and how much dust floats in it.
public struct LitAir: Hashable, Codable, Sendable {
    /// How much light the air catches per metre: 0 is clear air, 0.3 a dusty
    /// room, 1 a smoke-filled stage.
    public var density: Double
    /// Which way the haze throws light, -1 back toward the light to 1 on
    /// ahead of it; dust in sunlight is about 0.4, which is why a beam glows
    /// brightest looking toward the light.
    public var forwardScatter: Double
    /// The haze's own colour, #RRGGBB.
    public var colorHex: String
    /// How much dust floats in it, 0 to 1: the motes a beam picks out.
    public var dust: Double
    /// How uneven the haze is, 0 (even) to 1 (drifting wisps).
    public var wisps: Double
    /// The room the haze and dust fill; nil fills everything the scene's
    /// solids reach. A room with a window says where its walls are, so the
    /// window looks out on clear air.
    public var room: LitBounds?

    public init(density: Double = 0.2, forwardScatter: Double = 0.4, colorHex: String = "#FFFFFF",
                dust: Double = 0.3, wisps: Double = 0.35, room: LitBounds? = nil) {
        self.room = room
        self.density = density
        self.forwardScatter = forwardScatter
        self.colorHex = colorHex
        self.dust = dust
        self.wisps = wisps
    }

    /// The most motes a scene holds, however much dust and room.
    public static let mostMotes = 3000

    /// One mote of dust: where it is at the moment asked about, how big
    /// it is in metres, and how much light it catches compared with others.
    public struct Mote: Hashable, Sendable {
        public var position: Vec3
        public var radius: Double
        public var sheen: Double
    }

    /// The dust in `bounds` at a moment: the same motes for the same moment,
    /// every one drifting slowly on its own wandering path, never leaving the
    /// box. More dust is more motes; none is none.
    public func motes(in bounds: LitBounds, atSeconds t: Double) -> [Mote] {
        let amount = min(max(dust, 0), 1)
        guard amount > 0 else { return [] }
        let size = bounds.size
        let volume = max(size.x, 0) * max(size.y, 0) * max(size.z, 0)
        let count = min(Self.mostMotes, Int((amount * volume * 40).rounded()))
        guard count > 0 else { return [] }
        var rng = DustRandom(seed: 0x5EED_D057)
        let wander = 0.25
        var motes: [Mote] = []
        motes.reserveCapacity(count)
        for _ in 0..<count {
            let base = Vec3(rng.unit(), rng.unit(), rng.unit())
            let phase = Vec3(rng.unit(), rng.unit(), rng.unit()) * (2 * .pi)
            let rate = Vec3(0.08 + 0.12 * rng.unit(), 0.05 + 0.08 * rng.unit(), 0.08 + 0.12 * rng.unit())
            // Sizes and shine heavy-tailed: most specks are small and faint,
            // a few are big flakes that catch the light.
            let big = rng.unit()
            let radius = 0.0012 + 0.004 * big * big * big
            let shine = rng.unit()
            let flake = 0.05 + 0.95 * shine * shine * shine * shine
            // A flake tumbles as it drifts, flashing when it faces the light.
            let spin = 0.6 + 1.8 * rng.unit(), spinPhase = rng.unit() * 2 * .pi
            let face = 0.5 + 0.5 * sin(spin * t + spinPhase)
            let sheen = min(1, flake * (0.25 + 1.1 * face * face * face))
            let shrink = Vec3(max(size.x - 2 * wander, 0), max(size.y - 2 * wander, 0),
                              max(size.z - 2 * wander, 0))
            let start = bounds.min + Vec3(min(wander, size.x / 2), min(wander, size.y / 2), min(wander, size.z / 2))
            let home = start + Vec3(base.x * shrink.x, base.y * shrink.y, base.z * shrink.z)
            let reach = Vec3(min(wander, size.x / 2), min(wander, size.y / 2), min(wander, size.z / 2))
            // A slow sinking drift folded into the wander so dust settles and
            // lifts the way it does in a still room.
            let p = home + Vec3(reach.x * sin(rate.x * t + phase.x),
                                reach.y * sin(rate.y * t + phase.y),
                                reach.z * sin(rate.z * t + phase.z))
            motes.append(Mote(position: p, radius: radius, sheen: sheen))
        }
        return motes
    }

    public var rgb: Vec3 { LitColor.rgb(colorHex) }
}

/// A small fixed random sequence, so the dust is the same every time.
struct DustRandom {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
}

// MARK: Lens

/// What the camera's glass does with bright things in view.
public struct LitLens: Hashable, Codable, Sendable {
    /// The glow round anything very bright, 0 to 1.
    public var bloom: Double
    /// Ghosts and a streak from a light the camera can see, 0 to 1.
    public var flare: Double
    /// Brightness of the whole picture, in stops.
    public var exposure: Double
    /// How far the corners fall off, as a real lens's do, 0 (none) to 1.
    public var vignette: Double
    /// A fine film grain over the finished picture, 0 (none) to 1.
    public var grain: Double

    public init(bloom: Double = 0.35, flare: Double = 0.5, exposure: Double = 0,
                vignette: Double = 0, grain: Double = 0) {
        self.bloom = bloom
        self.flare = flare
        self.exposure = exposure
        self.vignette = vignette
        self.grain = grain
    }

    /// Falloff and grain held to 0...1.
    public var bounded: LitLens {
        var lens = self
        lens.vignette = min(max(vignette, 0), 1)
        lens.grain = min(max(grain, 0), 1)
        return lens
    }

    private enum CodingKeys: String, CodingKey { case bloom, flare, exposure, vignette, grain }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bloom = try c.decode(Double.self, forKey: .bloom)
        flare = try c.decode(Double.self, forKey: .flare)
        exposure = try c.decode(Double.self, forKey: .exposure)
        vignette = try c.decodeIfPresent(Double.self, forKey: .vignette) ?? 0
        grain = try c.decodeIfPresent(Double.self, forKey: .grain) ?? 0
    }
}

// MARK: The scene

public struct LitScene: Hashable, Codable, Sendable {
    public var camera: LitCamera
    public var lights: [LitLight]
    public var solids: [LitSolid]
    public var air: LitAir
    public var lens: LitLens
    /// The colour seen where nothing stands, #RRGGBB (outside a window, the
    /// sky; in a closed room, never seen).
    public var backgroundHex: String
    /// How bright that background is.
    public var backgroundIntensity: Double
    /// The light that is everywhere and from nowhere, the room's own bounce
    /// beyond what is traced, 0 upward.
    public var ambient: Double
    /// The moment drawn, in seconds: what moves the dust.
    public var seconds: Double
    /// The light all round the scene (a studio, a sky, a room's window):
    /// seen wherever nothing stands, mirrored in every surface and lighting
    /// them all from every way. Where there is one it takes the place of
    /// `ambient` and of the background. Nil is neither, every scene written
    /// before there were any.
    public var environment: LitEnvironment?
    /// The sun and sky the scene stands under, in real units (`SkyModel`):
    /// it takes the place of `environment`, and the sun and moon join
    /// `lights`. Nil is none.
    public var daylight: Daylight?
    /// The camera's own exposure, white and look, for a scene in real units:
    /// it takes the place of `lens.exposure`. Nil is the fixed exposure and
    /// curve every scene had before.
    public var photo: LitPhoto?
    /// What the sky's light is multiplied by for the camera's exposure: the
    /// renderer's own, worked out as it meters.
    public var skyScale: Double?
    /// The light the camera left to judge takes as white, red, green and
    /// blue: the renderer's own, worked out as it meters.
    public var photoWhite: Vec3?
    /// The sparks in the room at this moment (`SparksEffect.swift`).
    public var sparks: LitSparks?
    /// The set carried on past its built edges, for the eye alone
    /// (`LitBackdrop`). Nil ends the set where its solids do.
    public var backdrop: LitBackdrop?

    public init(camera: LitCamera, lights: [LitLight], solids: [LitSolid], air: LitAir = LitAir(),
                lens: LitLens = LitLens(), backgroundHex: String = "#000000", backgroundIntensity: Double = 0,
                ambient: Double = 0.02, seconds: Double = 0, environment: LitEnvironment? = nil) {
        self.environment = environment
        self.camera = camera
        self.lights = lights
        self.solids = solids
        self.air = air
        self.lens = lens
        self.backgroundHex = backgroundHex
        self.backgroundIntensity = backgroundIntensity
        self.ambient = ambient
        self.seconds = seconds
    }

    /// The background's colour as 0 to 1 red, green and blue.
    public var backgroundRGB: Vec3 { LitColor.rgb(backgroundHex) }
}
