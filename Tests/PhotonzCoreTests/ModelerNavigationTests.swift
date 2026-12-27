import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// Moving around the modelling view (`ModelerNavigation.swift`): orbiting
/// about the point under the pointer so the model stays in view, centring on a
/// point, the Zoom tool's drag, the view cube's faces, edges and corners, and
/// the one-time card naming the gestures.
@Suite("Modeler navigation")
struct ModelerNavigationTests {

    static let view = CGSize(width: 800, height: 600)

    static func near(_ a: Double, _ b: Double, _ tol: Double = 1e-6) -> Bool { abs(a - b) <= tol }
    static func near(_ a: CGPoint, _ b: CGPoint, _ tol: Double = 1e-6) -> Bool {
        hypot(Double(a.x - b.x), Double(a.y - b.y)) <= tol
    }

    /// A 2 by 2 by 2 box standing on the ground at the origin.
    static func box() throws -> ModelerSession {
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: Vec3(0, 0, 0), width: 2, height: 2), on: nil),
                      .pushPull(.last, by: 2, newFace: false)])
        return ModelerSession(body: body)
    }

    /// The share of the box's eight corners' bounding rectangle that is on
    /// screen: 0 when the model is wholly out of view.
    static func onScreen(_ camera: ModelerCamera, lo: Vec3, hi: Vec3) -> Bool {
        let corners = [lo.x, hi.x].flatMap { x in [lo.y, hi.y].flatMap { y in [lo.z, hi.z].map { Vec3(x, y, $0) } } }
        let points = corners.compactMap { camera.project($0, in: view) }
        guard !points.isEmpty else { return false }
        let box = points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        return box.intersects(CGRect(origin: .zero, size: view))
    }

    // MARK: Orbit about a point

    @Test("Orbiting about a pivot keeps the pivot where it is on screen; about the target it slides away")
    func orbitKeepsThePivot() {
        let camera = ModelerCamera(target: Vec3(0, 0.5, 0), yaw: 0.6, pitch: 0.45, distance: 10)
        let pivot = Vec3(3, 1, 2)
        let before = camera.project(pivot, in: Self.view)
        var about = camera
        about.orbit(by: 120, -40, about: pivot)
        var plain = camera
        plain.orbit(by: 120, -40)
        let kept = about.project(pivot, in: Self.view)
        let slid = plain.project(pivot, in: Self.view)
        #expect(before != nil && kept != nil)
        if let before, let kept { #expect(Self.near(before, kept, 1e-6)) }
        if let before, let slid { #expect(!Self.near(before, slid, 20)) }
        // It turned just as far and stands just as far from its target.
        #expect(Self.near(about.yaw, plain.yaw))
        #expect(Self.near(about.pitch, plain.pitch))
        #expect(Self.near(about.distance, camera.distance))
    }

    @Test("A pivot behind the eye turns about the target instead")
    func pivotBehindTheEye() {
        let camera = ModelerCamera(target: Vec3(0, 0.5, 0), yaw: 0.6, pitch: 0.45, distance: 10)
        var about = camera
        about.orbit(by: 50, 0, about: camera.eye + (camera.eye - camera.target))
        var plain = camera
        plain.orbit(by: 50, 0)
        #expect(about.isAt(plain))
    }

    @Test("Ninety degrees of orbit from three start points keeps the model on screen in every frame; the old orbit about the target lost it")
    func ninetyDegreesKeepsTheModel() throws {
        let session = try Self.box()
        let (lo, hi) = try #require(session.body.framingBounds())
        // A view zoomed in on the box's front right corner, as a person who
        // zoomed toward it with the wheel has: the target is far behind it.
        var start = ModelerCamera.start.framing(lo, hi)
        start.zoom(by: 0.25, toward: start.project(Vec3(1, 1.5, 1), in: Self.view), in: Self.view)
        start.target = start.target + start.forward * 30
        start.distance += 30
        #expect(Self.onScreen(start, lo: lo, hi: hi))
        // Ninety degrees is this many points of drag.
        let drag = (Double.pi / 2) / ModelerCamera.orbitRate
        let starts: [CGPoint] = [CGPoint(x: 400, y: 300), CGPoint(x: 300, y: 250), CGPoint(x: 480, y: 360)]
        var oldLost = 0
        for point in starts {
            let ray = start.ray(at: point, in: Self.view)
            var s = session
            s.camera = start
            let pivot = s.orbitPivot(along: ray)
            #expect(pivot != nil)
            var about = start, plain = start
            for _ in 0..<90 {
                about.orbit(by: drag / 90, 0, about: pivot)
                plain.orbit(by: drag / 90, 0)
                #expect(Self.onScreen(about, lo: lo, hi: hi), "lost the model orbiting from \(point)")
                if !Self.onScreen(plain, lo: lo, hi: hi) { oldLost += 1 }
            }
        }
        // The bar the old orbit fails: it swung the model out of view.
        #expect(oldLost > 0)
    }

    @Test("The pivot is the model under the pointer, else the pick's middle, else the model's middle, else none")
    func pivotChoice() throws {
        var session = try Self.box()
        let camera = ModelerCamera.start
        session.camera = camera
        // On the box: the point there.
        let onBox = camera.project(Vec3(0, 2, 0), in: Self.view) ?? .zero
        let hit = try #require(session.orbitPivot(along: camera.ray(at: onBox, in: Self.view)))
        #expect(Self.near(hit.y, 2, 1e-6))
        // Off the box, nothing picked: the box's middle.
        let sky = CGPoint(x: 10, y: 10)
        let middle = try #require(session.orbitPivot(along: camera.ray(at: sky, in: Self.view)))
        #expect((middle - Vec3(0, 1, 0)).length < 1e-6)
        // Off the box with its top picked: the top's middle.
        let top = try #require(ModelerTransformTests.face(session.body, facing: Vec3(0, 1, 0), through: Vec3(0, 2, 0)))
        session.pickFace(top)
        let picked = try #require(session.orbitPivot(along: camera.ray(at: sky, in: Self.view)))
        #expect((picked - Vec3(0, 2, 0)).length < 1e-6)
        // A sculpt under the pointer: the point on it.
        var soft = ModelerSession(body: ModelerBody())
        var body = ModelerBody()
        try body.run([.sculpt(.skeleton([SculptBall(center: Vec3(0, 1, 0), radius: 0.5)], mirror: false, detail: 0.1, on: nil))])
        soft.replaceBody(body)
        soft.camera = camera
        let ball = camera.project(Vec3(0, 1, 0), in: Self.view) ?? .zero
        let onBall = try #require(soft.orbitPivot(along: camera.ray(at: ball, in: Self.view)))
        #expect(Self.near((onBall - Vec3(0, 1, 0)).length, 0.5, 0.03))
        // A view that knows where its sculpts are drawn is asked, and a miss
        // there is a miss.
        var asked = 0
        let told = soft.orbitPivot(along: camera.ray(at: ball, in: Self.view)) { ray in
            asked += 1
            return body.sculpt(along: ray)?.hit
        }
        #expect(told == onBall && asked == 1)
        let missed = try #require(soft.orbitPivot(along: camera.ray(at: ball, in: Self.view)) { _ in nil })
        #expect((missed - Vec3(0, 1, 0)).length < 0.03, "the middle of the model, not a point on it")
        // No model at all: the camera's own target.
        let empty = ModelerSession(body: ModelerBody())
        #expect(empty.orbitPivot(along: camera.ray(at: sky, in: Self.view)) == nil)
    }

    // MARK: Centre and zoom

    @Test("Centring on a point looks the same way at it from as near, and puts it in the middle of the view")
    func centred() {
        let camera = ModelerCamera(target: Vec3(0, 0.5, 0), yaw: 0.6, pitch: 0.45, distance: 10)
        let point = Vec3(2, 0, -1)
        let c = camera.centred(on: point)
        #expect(Self.near(c.yaw, camera.yaw) && Self.near(c.pitch, camera.pitch))
        #expect(c.target == point)
        let p = c.project(point, in: Self.view) ?? .zero
        #expect(Self.near(p, CGPoint(x: 400, y: 300), 1e-6))
        // The eye moved sideways only: as far in front of it as before.
        #expect(Self.near((point - c.eye).dot(c.forward), (point - camera.eye).dot(camera.forward), 1e-6))
    }

    @Test("The Zoom tool's drag up moves in, down moves out, keeping the point under the pointer")
    func zoomDrag() {
        let camera = ModelerCamera(target: Vec3(0, 0.5, 0), yaw: 0.6, pitch: 0.45, distance: 10)
        let at = CGPoint(x: 500, y: 200)
        let world = camera.ray(at: at, in: Self.view).point(at: 10)
        var closer = camera
        closer.zoomDrag(by: -100, toward: at, in: Self.view)
        var further = camera
        further.zoomDrag(by: 100, toward: at, in: Self.view)
        #expect(closer.distance < camera.distance * 0.7)
        #expect(further.distance > camera.distance * 1.5)
        _ = world
        // What was under the pointer at the target's depth is under it still.
        let along = camera.ray(at: at, in: Self.view)
        let q = along.point(at: camera.distance / along.direction.dot(camera.forward))
        let p = closer.project(q, in: Self.view) ?? .zero
        #expect(Self.near(p, at, 1e-6))
    }

    // MARK: The view cube

    @Test("The cube has twenty six spots: six faces, twelve edges, eight corners, named as a tooltip says them")
    func spots() {
        let all = ModelerViewCube.Spot.all
        #expect(all.count == 26)
        #expect(all.filter { $0.order == 1 }.count == 6)
        #expect(all.filter { $0.order == 2 }.count == 12)
        #expect(all.filter { $0.order == 3 }.count == 8)
        #expect(ModelerViewCube.Spot(1, 1, 1).name == "Top Front Right")
        #expect(ModelerViewCube.Spot(0, 0, 1).name == "Front")
        #expect(ModelerViewCube.Spot(-1, 0, -1).name == "Back Left")
        #expect(all.compactMap(\.standardView).count == 6)
    }

    @Test("At Iso the cube shows Front, Right and Top, furthest first, each label on its own face")
    func facesAtIso() {
        let camera = ModelerCamera.start
        let faces = ModelerViewCube.faces(camera: camera, scale: 20)
        #expect(Set(faces.map(\.label)) == ["Front", "Right", "Top"])
        #expect(faces.map(\.facing) == faces.map(\.facing).sorted())
        for face in faces {
            let centre = CGPoint.zero.applying(face.transform)
            let expected = ModelerViewCube.project(face.spot.direction, camera: camera, scale: 20)
            #expect(Self.near(centre, expected, 1e-9))
        }
        // Straight at the front only the front shows.
        let front = camera.looking(from: .front)
        #expect(ModelerViewCube.faces(camera: front, scale: 20).map(\.label) == ["Front"])
    }

    @Test("A click on every tile of every face it can see lands on that tile's face, edge or corner, from many angles")
    func clicksLandOnTheirSpot() {
        let scale = 24.0
        var checked = 0
        for yaw in stride(from: -3.0, through: 3.0, by: 0.7) {
            for pitch in stride(from: -1.4, through: 1.4, by: 0.35) {
                let camera = ModelerCamera(target: .init(0, 0, 0), yaw: yaw, pitch: pitch, distance: 5)
                for face in ModelerViewCube.faces(camera: camera, scale: scale) where face.facing > 0.25 {
                    for spot in ModelerViewCube.Spot.all {
                        for tile in ModelerViewCube.tiles(of: spot, on: face.spot) {
                            let p = CGPoint(x: tile.midX, y: tile.midY).applying(face.transform)
                            #expect(ModelerViewCube.spot(at: p, camera: camera, scale: scale) == spot,
                                    "yaw \(yaw) pitch \(pitch) face \(face.label) tile of \(spot.name)")
                            checked += 1
                        }
                    }
                }
            }
        }
        #expect(checked > 500)
        // Off the cube is nothing.
        #expect(ModelerViewCube.spot(at: CGPoint(x: 100, y: 100), camera: .start, scale: scale) == nil)
    }

    @Test("Seen straight on, an arrow by each edge leads to the side beyond it; turned, there are none")
    func arrows() {
        let front = ModelerCamera.start.looking(from: .front)
        let all = ModelerViewCube.turns(camera: front, scale: 19, half: 36)
        #expect(Set(all.map(\.spot.name)) == ["Right", "Left", "Top", "Bottom"])
        #expect(ModelerViewCube.turn(at: CGPoint(x: 28, y: 0), camera: front, scale: 19, half: 36)?.spot.name == "Right")
        #expect(ModelerViewCube.turn(at: CGPoint(x: 0, y: -28), camera: front, scale: 19, half: 36)?.spot.name == "Top")
        #expect(ModelerViewCube.turn(at: CGPoint(x: 28, y: 28), camera: front, scale: 19, half: 36) == nil)
        for view in [ModelerStandardView.right, .left, .back, .top, .bottom] {
            #expect(Set(ModelerViewCube.turns(camera: front.looking(from: view), scale: 19, half: 36).map(\.spot)).count == 4, "\(view)")
        }
        #expect(ModelerViewCube.turns(camera: front.looking(from: .iso), scale: 19, half: 36).isEmpty)
    }

    @Test("Each face is cut three by three: one middle, four edge strips and four corners, each tile one spot")
    func tiles() {
        for face in ModelerViewCube.Spot.all where face.order == 1 {
            let all = ModelerViewCube.Spot.all.flatMap { ModelerViewCube.tiles(of: $0, on: face) }
            #expect(all.count == 9)
            #expect(ModelerViewCube.tiles(of: face, on: face).count == 1)
            let area = all.reduce(0.0) { $0 + Double($1.width * $1.height) }
            #expect(Self.near(area, 4, 1e-9))
        }
    }

    @Test("A face goes to its standard view; an edge or a corner looks from between in perspective, from as far")
    func cubeCameras() {
        var from = ModelerCamera.start
        from.target = Vec3(1, 2, 3)
        let front = ModelerViewCube.camera(for: .init(0, 0, 1), from: from)
        #expect(front.standardView == .front && front.parallel)
        let top = ModelerViewCube.camera(for: .init(0, 1, 0), from: from)
        #expect(top.standardView == .top)
        let corner = ModelerViewCube.camera(for: .init(1, 1, 1), from: from)
        #expect(Self.near(corner.yaw, .pi / 4))
        #expect(Self.near(corner.pitch, atan(1 / 2.0.squareRoot())))
        #expect(!corner.parallel)
        #expect(corner.target == from.target && corner.distance == from.distance)
        // Its eye stands out along the corner.
        let out = (corner.eye - corner.target).normalized
        #expect((out - Vec3(1, 1, 1).normalized).length < 1e-9)
        let edge = ModelerViewCube.camera(for: .init(0, 1, 1), from: from)
        #expect(Self.near(edge.yaw, 0) && Self.near(edge.pitch, .pi / 4))
        let backLeft = ModelerViewCube.camera(for: .init(-1, 0, -1), from: from)
        #expect(((backLeft.eye - backLeft.target).normalized - Vec3(-1, 0, -1).normalized).length < 1e-9)
    }

    // MARK: The card

    @Test("The card shows until a move is made or it is closed; the reminder stays until all three are made")
    func hint() throws {
        var hint = ModelerNavigationHint()
        #expect(hint.showsCard)
        #expect(hint.reminder == "Two fingers orbit, \u{21E7} pans, pinch zooms")
        hint.moved(.orbit, with: .mouse)
        #expect(!hint.showsCard)
        #expect(hint.reminder == "Middle drag orbits, \u{21E7} pans, wheel zooms")
        hint.moved(.pan)
        #expect(hint.reminder != nil)
        hint.moved(.zoom)
        #expect(hint.reminder == nil)
        var closed = ModelerNavigationHint()
        closed.dismissed = true
        #expect(!closed.showsCard && closed.reminder != nil)
        // Kept across launches.
        let data = try JSONEncoder().encode(hint)
        #expect(try JSONDecoder().decode(ModelerNavigationHint.self, from: data) == hint)
    }

    @Test("The card's rows are labels and values inside the chrome's budget, and Help's rows name every key")
    func hintRows() {
        for pointer in ModelerPointerKind.allCases {
            let short = ModelerNavigationHint.rows(for: pointer, everything: false)
            #expect(short.map(\.label) == ["Orbit", "Pan", "Zoom"])
            let all = ModelerNavigationHint.rows(for: pointer, everything: true)
            #expect(all.count > short.count)
            for row in short + all {
                #expect(row.label.count <= 30 && row.how.count <= 30, "\(row)")
                #expect(!row.how.contains("."), "a row is a value, not a sentence: \(row)")
            }
            let keys = all.map(\.how).joined(separator: " ")
            for key in ["O", "H", "Z", "\u{21E7}Z", "\u{2318}0", "\u{2303} drag"] { #expect(keys.contains(key)) }
            #expect(ModelerNavigationHint.reminder(for: pointer).count <= 48)
        }
    }

    // MARK: Tools

    @Test("Pan is H and Zoom is Z, SketchUp's keys, kept out of the tool bar with Orbit")
    func tools() {
        #expect(ModelerTool.tool(forLetter: "h") == .pan)
        #expect(ModelerTool.tool(forLetter: "Z") == .zoom)
        #expect(ModelerTool.pan.help == "Pan (H)")
        #expect(ModelerTool.zoom.help == "Zoom (Z)")
        #expect(ModelerTool.allCases.filter(\.movesTheView) == [.orbit, .pan, .zoom])
        #expect(!ModelerSession.sizeCharacters.contains("h"))
        #expect(!ModelerSession.sizeCharacters.contains("z"))
    }
}
