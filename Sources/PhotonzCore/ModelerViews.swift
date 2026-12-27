import Foundation

// MARK: - Where the modelling view looks from
//
// The viewport header's View and Projection menus and View ▸ Standard Views
// (`pages/modeler.html`): the six flat views straight along an axis and Iso,
// the three-quarter angle the view opens at; perspective or a flat parallel
// view; the short eased move from one camera to the next; and views a person
// saves by name, kept with the document beside the camera each model was
// last seen through. The app draws what this says.

/// A standard view, as the header lists them.
public enum ModelerStandardView: String, CaseIterable, Codable, Sendable, Hashable {
    case iso, top, front, right, back, left, bottom

    /// The menu row's and the header's words.
    public var title: String {
        switch self {
        case .iso: "Iso"
        case .top: "Top"
        case .front: "Front"
        case .right: "Right"
        case .back: "Back"
        case .left: "Left"
        case .bottom: "Bottom"
        }
    }

    /// The digit it takes with Option Command: Blender's number pad (1 front,
    /// 3 right, 7 top, 0 for Iso), Shift for the opposite side (UX-PATTERNS
    /// §7, the modelling view's keys).
    public var keyDigit: Character {
        switch self {
        case .iso: "0"
        case .front, .back: "1"
        case .right, .left: "3"
        case .top, .bottom: "7"
        }
    }

    /// The opposite side: its digit takes Shift too.
    public var keyShift: Bool { self == .back || self == .left || self == .bottom }

    /// Said when a turn takes the view out of this one and the picture behind
    /// it goes with it.
    public var wayBack: String { "\u{2325}\(keyShift ? "\u{21E7}" : "")\u{2318}\(keyDigit) goes back to \(title)" }

    /// The flat views are parallel, Iso perspective, as the mock picks them.
    public var parallelByDefault: Bool { self != .iso }

    /// Which way the camera faces, about the upright and above level.
    public var angles: (yaw: Double, pitch: Double) {
        switch self {
        case .iso: (ModelerCamera.start.yaw, ModelerCamera.start.pitch)
        case .front: (0, 0)
        case .right: (.pi / 2, 0)
        case .back: (.pi, 0)
        case .left: (-.pi / 2, 0)
        case .top: (0, .pi / 2)
        case .bottom: (0, -.pi / 2)
        }
    }

    /// A view by a name a person or an agent gives: its title or raw name,
    /// any case, or "isometric", "home", "plan".
    public init?(named name: String) {
        let key = name.trimmingCharacters(in: .whitespaces).lowercased()
        switch key {
        case "isometric", "home", "reset": self = .iso
        case "plan": self = .top
        default:
            guard let found = Self.allCases.first(where: { $0.rawValue == key }) else { return nil }
            self = found
        }
    }
}

extension ModelerCamera {

    /// Field of view a person may set, in degrees.
    public static let fieldOfViewRange: ClosedRange<Double> = 10...120

    /// Sets the field of view, held to what a lens can do.
    public mutating func setFieldOfView(_ degrees: Double) {
        let range = Self.fieldOfViewRange
        fieldOfView = degrees.isFinite ? min(max(degrees, range.lowerBound), range.upperBound) : range.lowerBound
    }

    /// This camera turned to look from `view`, at the same target from as
    /// far away, in the view's own projection.
    public func looking(from view: ModelerStandardView) -> ModelerCamera {
        var camera = self
        (camera.yaw, camera.pitch) = view.angles
        camera.parallel = view.parallelByDefault
        return camera
    }

    /// The same, back where `square` stood: the view this one was turned out
    /// of. A turn goes about what was under the pointer, which slides the
    /// target, so Front, a look round and Front again put the model somewhere
    /// else each time.
    public func looking(from view: ModelerStandardView, turnedFrom square: ModelerCamera?) -> ModelerCamera {
        var camera = looking(from: view)
        if let square { (camera.target, camera.distance) = (square.target, square.distance) }
        return camera
    }

    /// The flat view to come back to once this one is left by a turn: this
    /// one when it is flat, else the one kept before. Iso is no place to come
    /// back to: left by a drag it had taken Front's place.
    public func kept(over before: ModelerCamera?) -> ModelerCamera? {
        standardView.map { $0 != .iso } == true ? self : before
    }

    /// The standard view this camera looks from, whichever projection; nil
    /// once it has been orbited off one.
    public var standardView: ModelerStandardView? {
        ModelerStandardView.allCases.first { view in
            let (y, p) = view.angles
            return abs(p - pitch) < 1e-6 && (abs(p) > .pi / 2 - 1e-6 || abs(Self.turn(from: yaw, to: y)) < 1e-6)
        }
    }

    /// Stands where `other` stands, looking the same way, to within a hair.
    public func isAt(_ other: ModelerCamera) -> Bool {
        abs(Self.turn(from: yaw, to: other.yaw)) < 1e-6 && abs(pitch - other.pitch) < 1e-6
            && (target - other.target).length < 1e-6 * max(1, distance)
            && abs(distance - other.distance) < 1e-6 * max(1, distance)
            && parallel == other.parallel && abs(fieldOfView - other.fieldOfView) < 1e-6
    }

    /// The shortest turn from one yaw to another, in -pi...pi.
    static func turn(from a: Double, to b: Double) -> Double {
        var d = (b - a).truncatingRemainder(dividingBy: 2 * .pi)
        if d > .pi { d -= 2 * .pi }
        if d < -.pi { d += 2 * .pi }
        return d
    }

    /// The camera `t` of the way from `a` to `b` (0 is `a`, 1 is `b`): the
    /// target slides, the distance and field of view grow evenly, the turn
    /// goes the short way round, and the projection is `b`'s from the first
    /// frame on (matched in size, so the switch does not jump).
    public static func blend(_ a: ModelerCamera, _ b: ModelerCamera, _ t: Double) -> ModelerCamera {
        if t <= 0 { return a }
        if t >= 1 { return b }
        var c = b
        c.target = a.target.mixed(with: b.target, by: t)
        c.yaw = a.yaw + turn(from: a.yaw, to: b.yaw) * t
        c.pitch = a.pitch + (b.pitch - a.pitch) * t
        c.distance = a.distance > 0 && b.distance > 0
            ? a.distance * pow(b.distance / a.distance, t) : a.distance + (b.distance - a.distance) * t
        c.fieldOfView = a.fieldOfView + (b.fieldOfView - a.fieldOfView) * t
        return c
    }

    /// Eases in and out: slow off the mark and into place.
    public static func ease(_ t: Double) -> Double {
        let x = min(max(t, 0), 1)
        return x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
    }

    /// How long a move to a view takes, in seconds.
    public static let moveSeconds = 0.32
}

/// A view a person saved by name.
public struct ModelerSavedView: Hashable, Codable, Sendable {
    public var name: String
    public var camera: ModelerCamera

    public init(name: String, camera: ModelerCamera) {
        self.name = name
        self.camera = camera
    }
}

/// What one model's views are: the camera each viewport last saw it
/// through, and the views saved for it.
public struct ModelerModelViews: Hashable, Codable, Sendable {
    /// Each viewport's camera, in reading order; nil before it looked.
    public var cameras: [ModelerCamera?]
    public var saved: [ModelerSavedView]
    /// The sculpting tools as they were left, when Done was pressed with them
    /// in hand; nil when it was not (`ModelerDoor.sculpting`).
    public var desk: SculptDesk?

    /// The Iso viewport's camera: the single viewport's before there were four.
    public var camera: ModelerCamera? {
        get { cameras[ModelerViewSettings.mainPane] }
        set { cameras[ModelerViewSettings.mainPane] = newValue }
    }

    public init(camera: ModelerCamera? = nil, saved: [ModelerSavedView] = []) {
        cameras = Array(repeating: nil, count: ModelerViewSettings.paneCount)
        self.saved = saved
        self.camera = camera
    }

    private enum CodingKeys: String, CodingKey { case camera, cameras, saved, desk }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let count = ModelerViewSettings.paneCount
        var read = ((try? c.decodeIfPresent([ModelerCamera?].self, forKey: .cameras)) ?? nil) ?? []
        read = Array(read.prefix(count)) + Array(repeating: nil, count: max(count - read.count, 0))
        cameras = read
        saved = try c.decodeIfPresent([ModelerSavedView].self, forKey: .saved) ?? []
        // A tool this app does not know reads as none kept.
        desk = (try? c.decodeIfPresent(SculptDesk.self, forKey: .desk)) ?? nil
        if camera == nil { camera = try c.decodeIfPresent(ModelerCamera.self, forKey: .camera) }
    }

    /// The Iso viewport's camera where an app from before four viewports
    /// looks for it, and all four when another viewport has one.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(camera, forKey: .camera)
        if cameras.enumerated().contains(where: { $0.offset != ModelerViewSettings.mainPane && $0.element != nil }) {
            try c.encode(cameras, forKey: .cameras)
        }
        try c.encode(saved, forKey: .saved)
        try c.encodeIfPresent(desk, forKey: .desk)
    }
}

extension ModelerViewSettings {

    private func key(_ model: UUID) -> String { model.uuidString }

    /// The camera the active viewport last saw `model` through; nil before it did.
    public func camera(for model: UUID) -> ModelerCamera? { camera(for: model, pane: active) }

    public mutating func setCamera(_ camera: ModelerCamera, for model: UUID) {
        setCamera(camera, for: model, pane: active)
    }

    /// The camera viewport `pane` last saw `model` through.
    public func camera(for model: UUID, pane: Int) -> ModelerCamera? {
        guard let cameras = views[key(model)]?.cameras, cameras.indices.contains(pane) else { return nil }
        return cameras[pane]
    }

    public mutating func setCamera(_ camera: ModelerCamera, for model: UUID, pane: Int) {
        guard (0..<Self.paneCount).contains(pane) else { return }
        views[key(model), default: ModelerModelViews()].cameras[pane] = camera
    }

    /// The sculpting tools `model` was left with; nil when it was left with
    /// any other tool in hand.
    public func sculptDesk(for model: UUID) -> SculptDesk? { views[key(model)]?.desk }

    /// Keeps them, or forgets them with nil. A picture of the person's own
    /// used as a texture stays out of it: pixels never live in the document.
    public mutating func setSculptDesk(_ desk: SculptDesk?, for model: UUID) {
        guard desk != nil || views[key(model)] != nil else { return }
        views[key(model), default: ModelerModelViews()].desk = desk?.withoutPictures
    }

    /// The views saved for `model`, in the order they were saved.
    public func savedViews(for model: UUID) -> [ModelerSavedView] { views[key(model)]?.saved ?? [] }

    /// The same with where the picture of a place is taken from first, as
    /// "Picture", unless a view was saved under that name.
    public func savedViews(for model: UUID, picture: ModelerCamera?) -> [ModelerSavedView] {
        let saved = savedViews(for: model)
        guard let picture, !saved.contains(where: { Self.folded($0.name) == Self.folded(Self.pictureTitle) }) else { return saved }
        return [ModelerSavedView(name: Self.pictureTitle, camera: picture)] + saved
    }

    public static let pictureTitle = "Picture"

    public func savedView(named name: String, for model: UUID, picture: ModelerCamera? = nil) -> ModelerSavedView? {
        let wanted = Self.folded(name)
        return savedViews(for: model, picture: picture).first { Self.folded($0.name) == wanted }
    }

    /// Saves `camera` as `name` for `model`; a name saved before, in any
    /// case, is replaced where it stood. A blank name saves nothing.
    public mutating func saveView(_ name: String, camera: ModelerCamera, for model: UUID) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var entry = views[key(model)] ?? ModelerModelViews()
        let view = ModelerSavedView(name: trimmed, camera: camera)
        if let i = entry.saved.firstIndex(where: { Self.folded($0.name) == Self.folded(trimmed) }) {
            entry.saved[i] = view
        } else {
            entry.saved.append(view)
        }
        views[key(model)] = entry
    }

    /// Takes away the view saved as `name`; false when there was none.
    @discardableResult
    public mutating func removeView(named name: String, for model: UUID) -> Bool {
        guard var entry = views[key(model)],
              let i = entry.saved.firstIndex(where: { Self.folded($0.name) == Self.folded(name) }) else { return false }
        entry.saved.remove(at: i)
        views[key(model)] = entry
        return true
    }

    /// What the header's View pull-down wears for `camera`: the standard
    /// view it looks from, else the saved view it stands at, else Custom.
    public func title(of camera: ModelerCamera, for model: UUID?, picture: ModelerCamera? = nil) -> String {
        if let view = camera.standardView { return view.title }
        if let model, let saved = savedViews(for: model, picture: picture).first(where: { $0.camera.isAt(camera) }) { return saved.name }
        return Self.customTitle
    }

    public static let customTitle = "Custom"

    /// Only what the model's drawing depends on: no cameras, so a moved
    /// camera never draws the model again.
    public var drawing: ModelerViewSettings {
        var copy = self
        copy.views = [:]
        return copy
    }

    private static func folded(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
