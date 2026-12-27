import CoreGraphics
import Foundation

// MARK: - Blueprints: reference drawings in the modelling view
//
// A drawing to trace over (the side, top, front and back of a car, a floor
// plan, a product sketch), stood in one standard view's plane: it shows in a
// viewport looking from that view, flat behind everything the view draws,
// and, when asked, standing in its place in a perspective viewport too. Its
// real size is set by picking two points on it and typing the distance
// between them (a car's wheelbase), so what is traced is true to size. It is
// faded by default and can be locked, after which it never takes a click.
//
// Blueprints belong to the document, not to one solid: a car is modelled as
// several solids (body, wheels, mirrors) that all trace the same drawings,
// and the drawings go in before any solid exists. They are drawing aids, so
// they are never part of a model's triangles, its picture on the canvas or
// anything exported. The pixels stay in the image store behind `image`.
//
// Coordinates are the modelling view's: metres, y up, the ground y = 0.

/// A reference picture stood in a standard view.
public struct ModelerBlueprint: Hashable, Codable, Sendable, Identifiable {
    public var id: UUID
    /// The picture, in the image store.
    public var image: ImageRef
    /// What it is called in menus and answers: the file it came from.
    public var name: String
    /// The view it stands in and shows in. Never `.iso`.
    public var view: ModelerStandardView
    /// Where the middle of the picture stands.
    public var centre: Vec3
    /// How big a pixel of the picture is, in metres.
    public var metresPerPixel: Double
    /// How strongly it shows, 0.05 to 1 (`opacityRange`).
    public var opacity: Double
    /// Locked, it never takes a click: drawing and picking go through it.
    public var locked: Bool
    /// Also shown, standing in its place, in perspective viewports.
    public var inPerspective: Bool
    /// Quarter turns clockwise, as seen from its view, 0 to 3: a plan drawn
    /// with the car across the sheet stood the way the side view runs.
    public var quarterTurns: Int = 0
    /// Mirrored across: a drawing of the car's other side.
    public var flipped = false

    /// Faded enough that the model's lines read over it.
    public static let defaultOpacity = 0.5
    public static let opacityRange: ClosedRange<Double> = 0.05...1
    /// How much of a viewport a new one fills, the longer way.
    static let fill = 0.8

    public init(id: UUID = UUID(), image: ImageRef, name: String, view: ModelerStandardView, centre: Vec3,
                metresPerPixel: Double, opacity: Double = Self.defaultOpacity, locked: Bool = false,
                inPerspective: Bool = false) {
        self.id = id
        self.image = image
        self.name = name
        self.view = view == .iso ? .front : view
        self.centre = centre
        self.metresPerPixel = metresPerPixel
        self.opacity = opacity
        self.locked = locked
        self.inPerspective = inPerspective
    }

    private enum CodingKeys: String, CodingKey {
        case id, image, name, view, centre, metresPerPixel, opacity, locked, inPerspective, quarterTurns, flipped
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(image, forKey: .image)
        try c.encode(name, forKey: .name)
        try c.encode(view.rawValue, forKey: .view)
        try c.encode(centre, forKey: .centre)
        try c.encode(metresPerPixel, forKey: .metresPerPixel)
        try c.encode(opacity, forKey: .opacity)
        try c.encode(locked, forKey: .locked)
        try c.encode(inPerspective, forKey: .inPerspective)
        if quarterTurns != 0 { try c.encode(quarterTurns, forKey: .quarterTurns) }
        if flipped { try c.encode(flipped, forKey: .flipped) }
    }

    /// What a later app adds, or an earlier one left out, reads at its default.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        image = try c.decode(ImageRef.self, forKey: .image)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        let said = try c.decodeIfPresent(String.self, forKey: .view).flatMap(ModelerStandardView.init(rawValue:))
        view = said.flatMap { $0 == .iso ? nil : $0 } ?? .front
        centre = try c.decodeIfPresent(Vec3.self, forKey: .centre) ?? .zero
        let scale = try c.decodeIfPresent(Double.self, forKey: .metresPerPixel) ?? 0.001
        metresPerPixel = scale.isFinite && scale > 0 ? scale : 0.001
        opacity = (try c.decodeIfPresent(Double.self, forKey: .opacity)).map(Self.held) ?? Self.defaultOpacity
        locked = try c.decodeIfPresent(Bool.self, forKey: .locked) ?? false
        inPerspective = try c.decodeIfPresent(Bool.self, forKey: .inPerspective) ?? false
        quarterTurns = (((try c.decodeIfPresent(Int.self, forKey: .quarterTurns)) ?? 0) % 4 + 4) % 4
        flipped = try c.decodeIfPresent(Bool.self, forKey: .flipped) ?? false
    }

    // MARK: Its plane

    /// A standard view's plane as a picture stands in it: the view's right
    /// and up, and the way toward the eye.
    public struct Frame: Sendable {
        public var right: Vec3
        public var up: Vec3
        public var toward: Vec3
    }

    public static func frame(of view: ModelerStandardView) -> Frame {
        let camera = ModelerCamera.start.looking(from: view)
        return Frame(right: camera.right, up: camera.up, toward: -camera.forward)
    }

    /// Its own plane: the view's, mirrored when flipped, then turned.
    public var frame: Frame {
        var f = Self.frame(of: view)
        if flipped { f.right = -f.right }
        for _ in 0..<((quarterTurns % 4 + 4) % 4) { (f.right, f.up) = (-f.up, f.right) }
        return f
    }

    /// A quarter turn, clockwise or back, about its middle.
    public mutating func turn(clockwise: Bool) {
        quarterTurns = ((quarterTurns + (clockwise ? 1 : -1)) % 4 + 4) % 4
    }

    public var pixelSize: CGSize { image.pixelSize }
    public var width: Double { Double(pixelSize.width) * metresPerPixel }
    public var height: Double { Double(pixelSize.height) * metresPerPixel }

    /// Where a pixel of the picture stands, from its top left.
    public func point(atPixel p: CGPoint) -> Vec3 {
        let f = frame
        let across = (Double(p.x) - Double(pixelSize.width) / 2) * metresPerPixel
        let up = (Double(pixelSize.height) / 2 - Double(p.y)) * metresPerPixel
        return centre + f.right * across + f.up * up
    }

    /// The pixel a point of its plane is, from its top left (beyond the
    /// picture for a point off it).
    public func pixel(at world: Vec3) -> CGPoint {
        let f = frame
        let d = world - centre
        return CGPoint(x: d.dot(f.right) / metresPerPixel + Double(pixelSize.width) / 2,
                       y: Double(pixelSize.height) / 2 - d.dot(f.up) / metresPerPixel)
    }

    /// Top left, top right, bottom right, bottom left.
    public var corners: [Vec3] {
        let w = Double(pixelSize.width), h = Double(pixelSize.height)
        return [CGPoint(x: 0, y: 0), CGPoint(x: w, y: 0), CGPoint(x: w, y: h), CGPoint(x: 0, y: h)]
            .map { point(atPixel: $0) }
    }

    /// The pixel `ray` lands on; nil when it misses the picture.
    public func hit(_ ray: ModelerRay) -> CGPoint? {
        guard let t = ray.hit(ModelerPlane(origin: centre, normal: frame.toward)) else { return nil }
        let p = pixel(at: ray.point(at: t))
        guard p.x >= 0, p.y >= 0, p.x <= pixelSize.width, p.y <= pixelSize.height else { return nil }
        return p
    }

    // MARK: Changing it

    /// Sized so the pixels `a` and `b` are `distance` metres apart, `a`
    /// staying where it stands; nil for points on top of each other or a
    /// distance that is not one.
    public func sized(from a: CGPoint, to b: CGPoint, distance: Double) -> ModelerBlueprint? {
        let pixels = hypot(Double(b.x - a.x), Double(b.y - a.y))
        guard distance.isFinite, distance > 0, pixels > 0.5 else { return nil }
        let pinned = point(atPixel: a)
        var sized = self
        sized.metresPerPixel = distance / pixels
        sized.centre = sized.centre + (pinned - sized.point(atPixel: a))
        return sized
    }

    /// As wide as `metres` across, its middle where it was.
    public func withWidth(_ metres: Double) -> ModelerBlueprint {
        guard metres.isFinite, metres > 0, pixelSize.width > 0 else { return self }
        var sized = self
        sized.metresPerPixel = metres / Double(pixelSize.width)
        return sized
    }

    /// Slid by `by`, in its own plane only.
    public func moved(by: Vec3) -> ModelerBlueprint {
        let n = frame.toward
        var moved = self
        moved.centre = centre + by - n * by.dot(n)
        return moved
    }

    /// Slid so what was under the pointer at `from` is under it at `to`, in
    /// a viewport of `size` looking through `camera`.
    public func dragged(from: CGPoint, to: CGPoint, camera: ModelerCamera, in size: CGSize) -> ModelerBlueprint {
        let plane = ModelerPlane(origin: centre, normal: frame.toward)
        let a = camera.ray(at: from, in: size), b = camera.ray(at: to, in: size)
        guard let ta = a.hit(plane), let tb = b.hit(plane) else { return self }
        return moved(by: b.point(at: tb) - a.point(at: ta))
    }

    /// How near a corner the pointer has to be to take hold of it, points.
    public static let cornerReach = 14.0

    /// The corner (`corners`' order) near `p` in a viewport of `size` looking
    /// through `camera`.
    public func corner(at p: CGPoint, camera: ModelerCamera, in size: CGSize) -> Int? {
        corners.enumerated().compactMap { i, c -> (Int, Double)? in
            guard let q = camera.project(c, in: size) else { return nil }
            let far = hypot(Double(q.x - p.x), Double(q.y - p.y))
            return far <= Self.cornerReach ? (i, far) : nil
        }.min { $0.1 < $1.1 }?.0
    }

    /// Sized so its corner `corner` goes as far as `ray` takes it, the far
    /// corner staying put and its shape kept.
    public func sized(corner: Int, to ray: ModelerRay) -> ModelerBlueprint {
        let all = corners
        guard all.indices.contains(corner), let t = ray.hit(ModelerPlane(origin: centre, normal: frame.toward)) else { return self }
        let far = all[(corner + 2) % 4], run = all[corner] - far
        guard run.length > 0 else { return self }
        let scale = max(0.05, (ray.point(at: t) - far).dot(run) / run.dot(run))
        guard scale.isFinite else { return self }
        var sized = self
        sized.metresPerPixel *= scale
        sized.centre = far + run * (scale / 2)
        return sized
    }

    /// The corners as they are drawn while it is picked, `lit` the one in hand
    /// or under the pointer.
    public func cornerMarks(lit: Int? = nil) -> [ModelerMark] {
        corners.enumerated().map { i, at in
            .tile(at, half: i == lit ? 6 : 4.5, diamond: false, fill: i == lit ? .accent : .white, rim: .init(i == lit ? .white : .accent, width: 2))
        }
    }

    public mutating func setOpacity(_ value: Double) {
        opacity = Self.held(value)
    }

    static func held(_ value: Double) -> Double {
        guard value.isFinite else { return defaultOpacity }
        return min(max(value, opacityRange.lowerBound), opacityRange.upperBound)
    }

    // MARK: Where it shows

    /// How a viewport shows a blueprint.
    public enum Showing: Hashable, Sendable {
        /// Flat behind everything the view draws: its own view.
        case behind
        /// Standing in its place among the model: a perspective view.
        case standing
    }

    /// How a viewport looking through `camera` shows it; nil when it does not.
    public func showing(in camera: ModelerCamera) -> Showing? {
        if camera.standardView == view { return .behind }
        if inPerspective, !camera.parallel { return .standing }
        return nil
    }

    /// The unlocked blueprint a click along `ray` lands on in a viewport
    /// looking through `camera`, the last drawn (the topmost) first; with
    /// `takingLocked`, locked ones too (a right-click that unlocks one).
    public static func pick(_ ray: ModelerRay, in blueprints: [ModelerBlueprint], camera: ModelerCamera,
                            takingLocked: Bool = false) -> UUID? {
        blueprints.reversed().first { b in
            (takingLocked || !b.locked) && b.showing(in: camera) != nil && b.hit(ray) != nil
        }?.id
    }

    // MARK: Placing one

    /// The flat view nearest the way `camera` looks.
    public static func nearestView(to camera: ModelerCamera) -> ModelerStandardView {
        let toward = -camera.forward
        let flat = ModelerStandardView.allCases.filter { $0 != .iso }
        return flat.max { frame(of: $0).toward.dot(toward) < frame(of: $1).toward.dot(toward) } ?? .front
    }

    /// A new blueprint dropped on a viewport of `size` looking through
    /// `camera`: in the view it looks from (the nearest flat one, shown in
    /// perspective too, for a view that is not flat), fitted inside the
    /// viewport with room round it, its middle where the view looks, in the
    /// plane through the origin.
    public static func placed(_ image: ImageRef, name: String, camera: ModelerCamera,
                              in size: CGSize) -> ModelerBlueprint {
        let standard = camera.standardView.flatMap { $0 == .iso ? nil : $0 }
        let view = standard ?? nearestView(to: camera)
        let visibleHeight = 2 * camera.halfHeightAtTarget
        let visibleWidth = visibleHeight * max(Double(size.width), 1) / max(Double(size.height), 1)
        let pw = max(Double(image.pixelSize.width), 1), ph = max(Double(image.pixelSize.height), 1)
        let scale = fill * min(visibleWidth / pw, visibleHeight / ph)
        let toward = frame(of: view).toward
        let centre = camera.target - toward * camera.target.dot(toward)
        return ModelerBlueprint(image: image, name: name, view: view, centre: centre,
                                metresPerPixel: scale.isFinite && scale > 0 ? scale : 0.001,
                                inPerspective: standard == nil)
    }
}

// MARK: - Kept with the document

extension PhotonzDocument {

    public func blueprint(id: UUID) -> ModelerBlueprint? {
        blueprints.first { $0.id == id }
    }

    public mutating func addBlueprint(_ blueprint: ModelerBlueprint) {
        blueprints.append(blueprint)
    }

    /// Changes the blueprint `id`; false when there is none.
    @discardableResult
    public mutating func updateBlueprint(id: UUID, _ change: (inout ModelerBlueprint) -> Void) -> Bool {
        guard let i = blueprints.firstIndex(where: { $0.id == id }) else { return false }
        change(&blueprints[i])
        return true
    }

    /// Takes the blueprint `id` away; false when there is none.
    @discardableResult
    public mutating func removeBlueprint(id: UUID) -> Bool {
        guard let i = blueprints.firstIndex(where: { $0.id == id }) else { return false }
        blueprints.remove(at: i)
        return true
    }
}
