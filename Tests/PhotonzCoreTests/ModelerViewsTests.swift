import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// How the modelling view is pointed at the model (`ModelerViews.swift`): the
/// standard views the viewport header and View offer, perspective or
/// parallel, the short eased move between two cameras, framing the whole
/// model or what is picked, and views saved by name and kept with the
/// document.
@Suite("Modeler views")
struct ModelerViewsTests {

    static let view = CGSize(width: 800, height: 600)

    static func near(_ a: Double, _ b: Double, _ tol: Double = 1e-6) -> Bool { abs(a - b) <= tol }
    static func near(_ a: Vec3, _ b: Vec3, _ tol: Double = 1e-6) -> Bool { (a - b).length <= tol }

    // MARK: Standard views

    @Test("Seven views in the header's order, each on Option Command and Blender's digit, Shift for the opposite")
    func viewsAndKeys() {
        #expect(ModelerStandardView.allCases == [.iso, .top, .front, .right, .back, .left, .bottom])
        #expect(ModelerStandardView.allCases.map(\.title) == ["Iso", "Top", "Front", "Right", "Back", "Left", "Bottom"])
        #expect(ModelerStandardView.allCases.map(\.keyDigit) == ["0", "7", "1", "3", "1", "3", "7"])
        #expect(ModelerStandardView.allCases.map(\.keyShift) == [false, false, false, false, true, true, true])
        // No two views share a key.
        let keys = ModelerStandardView.allCases.map { "\($0.keyDigit)\($0.keyShift)" }
        #expect(Set(keys).count == keys.count)
        // Iso is perspective, the six flat views parallel, as the mock picks them.
        #expect(ModelerStandardView.allCases.filter { !$0.parallelByDefault } == [.iso])
    }

    @Test("An agent may name a view loosely")
    func namedLoosely() {
        #expect(ModelerStandardView(named: "top") == .top)
        #expect(ModelerStandardView(named: " Front ") == .front)
        #expect(ModelerStandardView(named: "ISO") == .iso)
        #expect(ModelerStandardView(named: "isometric") == .iso)
        #expect(ModelerStandardView(named: "home") == .iso)
        #expect(ModelerStandardView(named: "plan") == .top)
        #expect(ModelerStandardView(named: "side") == nil)
    }

    @Test("Each flat view looks straight along its axis, with the ground's up or the back at the top of the view")
    func viewsLookAlongTheirAxes() {
        let start = ModelerCamera.start
        let wanted: [ModelerStandardView: (forward: Vec3, up: Vec3)] = [
            .front: (Vec3(0, 0, -1), Vec3(0, 1, 0)),
            .back: (Vec3(0, 0, 1), Vec3(0, 1, 0)),
            .right: (Vec3(-1, 0, 0), Vec3(0, 1, 0)),
            .left: (Vec3(1, 0, 0), Vec3(0, 1, 0)),
            .top: (Vec3(0, -1, 0), Vec3(0, 0, -1)),
            .bottom: (Vec3(0, 1, 0), Vec3(0, 0, 1)),
        ]
        for (view, axes) in wanted {
            let camera = start.looking(from: view)
            #expect(Self.near(camera.forward, axes.forward, 1e-9), "\(view.title) looks along \(camera.forward)")
            #expect(Self.near(camera.up, axes.up, 1e-9), "\(view.title)'s up is \(camera.up)")
            // Turning to a view keeps what it looks at and how far away.
            #expect(Self.near(camera.target, start.target))
            #expect(Self.near(camera.distance, start.distance))
            #expect(camera.parallel)
            #expect(camera.standardView == view)
        }
        // Iso is the angle the view opens at, in perspective.
        let iso = start.looking(from: .iso)
        #expect(Self.near(iso.yaw, start.yaw) && Self.near(iso.pitch, start.pitch))
        #expect(!iso.parallel)
        #expect(start.standardView == .iso)
        // An orbit away from a view is no standard view.
        var turned = start.looking(from: .front)
        turned.orbit(by: 30, 0)
        #expect(turned.standardView == nil)
        // A whole turn round is still the same view.
        var round = start.looking(from: .right)
        round.yaw += 2 * .pi
        #expect(round.standardView == .right)
    }

    @Test("Straight down, rays and projection still agree, and an orbit tips back off the top")
    func topViewRaysAgree() {
        let camera = ModelerCamera.start.looking(from: .top)
        for parallel in [false, true] {
            var c = camera
            c.parallel = parallel
            for p in [CGPoint(x: 10, y: 20), CGPoint(x: 700, y: 550), CGPoint(x: 400, y: 300)] {
                let ray = c.ray(at: p, in: Self.view)
                guard let back = c.project(ray.point(at: 4.2), in: Self.view) else {
                    Issue.record("a point in front did not project")
                    continue
                }
                #expect(abs(back.x - p.x) < 1e-6 && abs(back.y - p.y) < 1e-6)
            }
        }
        var orbited = camera
        orbited.orbit(by: 0, 10)
        #expect(orbited.pitch <= ModelerCamera.pitchLimit)
    }

    // MARK: Perspective or parallel

    @Test("Parallel rays all run one way, and a point projects back to where its ray came from")
    func parallelRays() {
        var camera = ModelerCamera(target: Vec3(1, 0.5, -2), yaw: 0.7, pitch: 0.4, distance: 10)
        camera.parallel = true
        let a = camera.ray(at: CGPoint(x: 10, y: 20), in: Self.view)
        let b = camera.ray(at: CGPoint(x: 700, y: 500), in: Self.view)
        #expect(Self.near(a.direction, camera.forward))
        #expect(Self.near(b.direction, camera.forward))
        #expect(!Self.near(a.origin, b.origin))
        for p in [CGPoint(x: 10, y: 20), CGPoint(x: 700, y: 550)] {
            for t in [3.0, 9.0, 15.0] {
                guard let back = camera.project(camera.ray(at: p, in: Self.view).point(at: t), in: Self.view) else {
                    Issue.record("a point in front did not project")
                    continue
                }
                #expect(abs(back.x - p.x) < 1e-6 && abs(back.y - p.y) < 1e-6)
            }
        }
    }

    @Test("Switching projection keeps what is at the target's depth the same size on screen, so nothing jumps")
    func projectionSwitchDoesNotJump() {
        let perspective = ModelerCamera(target: Vec3(0, 1, 0), yaw: 0.3, pitch: 0.2, distance: 12)
        var parallel = perspective
        parallel.parallel = true
        // A point on the plane through the target, square to the view.
        let off = perspective.target + perspective.right * 1.7 + perspective.up * 0.9
        guard let a = perspective.project(off, in: Self.view), let b = parallel.project(off, in: Self.view) else {
            Issue.record("did not project")
            return
        }
        #expect(abs(a.x - b.x) < 1e-6 && abs(a.y - b.y) < 1e-6)
    }

    @Test("In Top, parallel, a square floor is square in the picture to the pixel")
    func topParallelSquareIsSquare() {
        var camera = ModelerCamera(target: Vec3(0.3, 1.25, -0.2), yaw: 0.6, pitch: 0.45, distance: 9)
        camera = camera.looking(from: .top)
        let corners = [Vec3(-2, 0, -2), Vec3(2, 0, -2), Vec3(2, 0, 2), Vec3(-2, 0, 2)]
        // A roof 2.5 up over the same square lands on the same pixels.
        let roof = corners.map { $0 + Vec3(0, 2.5, 0) }
        let floor = corners.compactMap { camera.project($0, in: Self.view) }
        let over = roof.compactMap { camera.project($0, in: Self.view) }
        #expect(floor.count == 4 && over.count == 4)
        guard floor.count == 4, over.count == 4 else { return }
        let width = floor.map(\.x).max()! - floor.map(\.x).min()!
        let height = floor.map(\.y).max()! - floor.map(\.y).min()!
        #expect(abs(width - height) < 1)
        for (f, r) in zip(floor, over) { #expect(abs(f.x - r.x) < 1e-6 && abs(f.y - r.y) < 1e-6) }
        // Square-on: the floor's sides run along the view's own sides.
        #expect(abs(floor[0].y - floor[1].y) < 1e-6 && abs(floor[1].x - floor[2].x) < 1e-6)
    }

    @Test("Zoom and pan in parallel keep the point under the pointer still")
    func parallelZoomAndPan() {
        var camera = ModelerCamera.start.looking(from: .front)
        let pointer = CGPoint(x: 620, y: 180)
        let ray = camera.ray(at: pointer, in: Self.view)
        let world = ray.point(at: camera.distance)
        camera.zoom(by: 0.5, toward: pointer, in: Self.view)
        guard let still = camera.project(world, in: Self.view) else {
            Issue.record("left the view")
            return
        }
        #expect(abs(still.x - pointer.x) < 0.5 && abs(still.y - pointer.y) < 0.5)
        guard let before = camera.project(world, in: Self.view) else { return }
        camera.pan(by: 40, 25, in: Self.view)
        guard let after = camera.project(world, in: Self.view) else { return }
        #expect(abs((after.x - before.x) - 40) < 0.5 && abs((after.y - before.y) - 25) < 0.5)
    }

    @Test("A camera saved before parallel existed reads as perspective")
    func oldCameraDecodes() throws {
        let json = #"{"target":{"x":0,"y":0.5,"z":0},"yaw":0.6,"pitch":0.45,"distance":10,"fieldOfView":40}"#
        let camera = try JSONDecoder().decode(ModelerCamera.self, from: Data(json.utf8))
        #expect(!camera.parallel)
        #expect(camera == ModelerCamera.start)
        var round = camera
        round.parallel = true
        let back = try JSONDecoder().decode(ModelerCamera.self, from: JSONEncoder().encode(round))
        #expect(back == round)
    }

    @Test("Field of view is held to what a lens can do")
    func fieldOfViewClamped() {
        var camera = ModelerCamera.start
        camera.setFieldOfView(500)
        #expect(camera.fieldOfView == ModelerCamera.fieldOfViewRange.upperBound)
        camera.setFieldOfView(1)
        #expect(camera.fieldOfView == ModelerCamera.fieldOfViewRange.lowerBound)
        camera.setFieldOfView(.nan)
        #expect(camera.fieldOfView == ModelerCamera.fieldOfViewRange.lowerBound)
    }

    // MARK: The eased move

    @Test("A move between two views starts at one, ends at the other, eases in and out, and turns the short way round")
    func blend() {
        let from = ModelerCamera(target: Vec3(0, 0, 0), yaw: 0.2, pitch: 0.3, distance: 4)
        var to = ModelerCamera(target: Vec3(2, 1, 0), yaw: 2 * .pi - 0.2, pitch: 1.0, distance: 16)
        to.parallel = true
        #expect(ModelerCamera.blend(from, to, 0) == from)
        let end = ModelerCamera.blend(from, to, 1)
        #expect(end == to)
        // Halfway: the short way round is through yaw 0, not through pi.
        let mid = ModelerCamera.blend(from, to, 0.5)
        #expect(Self.near(sin(mid.yaw), 0, 1e-9) && cos(mid.yaw) > 0)
        // Distance grows by the same factor each step, so a zoom out reads even.
        #expect(Self.near(mid.distance, 8, 1e-9))
        #expect(Self.near(mid.target, Vec3(1, 0.5, 0)))
        // Eased: slow at both ends, never past the end.
        #expect(ModelerCamera.ease(0) == 0 && ModelerCamera.ease(1) == 1)
        #expect(ModelerCamera.ease(0.1) < 0.1 && ModelerCamera.ease(0.9) > 0.9)
        var last = 0.0
        for i in 1...20 {
            let e = ModelerCamera.ease(Double(i) / 20)
            #expect(e >= last && e <= 1)
            last = e
        }
        // Each frame of a move is a moved camera: no frame jumps more than a
        // tenth of the whole turn.
        var previous = from
        for i in 1...12 {
            let step = ModelerCamera.blend(from, to, ModelerCamera.ease(Double(i) / 12))
            #expect(abs(step.pitch - previous.pitch) < 0.2)
            previous = step
        }
    }

    // MARK: Framing

    @Test("Frame All sees every corner from where the view already looks, in either projection")
    func frameKeepsTheAngle() {
        let lo = Vec3(-2, 0, -1.5), hi = Vec3(2, 2.5, 1.5)
        for view in ModelerStandardView.allCases {
            for parallel in [false, true] {
                var camera = ModelerCamera(target: Vec3(30, 4, 2), yaw: 0.6, pitch: 0.45, distance: 400)
                    .looking(from: view)
                camera.parallel = parallel
                let framed = camera.framing(lo, hi)
                #expect(Self.near(framed.yaw, camera.yaw) && Self.near(framed.pitch, camera.pitch))
                #expect(framed.parallel == parallel)
                #expect(Self.near(framed.target, (lo + hi) * 0.5))
                for x in [lo.x, hi.x] { for y in [lo.y, hi.y] { for z in [lo.z, hi.z] {
                    guard let p = framed.project(Vec3(x, y, z), in: Self.view) else {
                        Issue.record("a corner is behind the camera in \(view.title)")
                        continue
                    }
                    #expect(p.x > 0 && p.x < Self.view.width && p.y > 0 && p.y < Self.view.height)
                } } }
            }
        }
        // A single point (a picked corner, a tiny edge) is framed at a
        // sensible size, not from a hair's breadth away.
        let point = ModelerCamera.start.framing(Vec3(1, 1, 1), Vec3(1, 1, 1))
        #expect(point.distance > 1)
    }

    // MARK: Saved views, kept with the document

    @Test("Views saved by name are kept per model, a name saved again is replaced, and old files read without any")
    func savedViews() throws {
        let house = UUID(), shed = UUID()
        var settings = ModelerViewSettings()
        #expect(settings.savedViews(for: house).isEmpty)
        #expect(settings.camera(for: house) == nil)
        var porch = ModelerCamera.start
        porch.orbit(by: 80, 20)
        settings.saveView("Porch Corner", camera: porch, for: house)
        settings.saveView("Plan", camera: ModelerCamera.start.looking(from: .top), for: house)
        settings.saveView("  ", camera: porch, for: house)
        #expect(settings.savedViews(for: house).map(\.name) == ["Porch Corner", "Plan"])
        #expect(settings.savedViews(for: shed).isEmpty)
        // The same name again, any case, replaces it where it stood.
        settings.saveView("porch corner", camera: .start, for: house)
        #expect(settings.savedViews(for: house).map(\.name) == ["porch corner", "Plan"])
        #expect(settings.savedView(named: "PORCH CORNER", for: house)?.camera == .start)
        settings.setCamera(porch, for: shed)
        #expect(settings.camera(for: shed) == porch)
        let removed = settings.removeView(named: "plan", for: house)
        let again = settings.removeView(named: "plan", for: house)
        #expect(removed && !again)
        #expect(settings.savedViews(for: house).map(\.name) == ["porch corner"])

        let back = try JSONDecoder().decode(ModelerViewSettings.self, from: JSONEncoder().encode(settings))
        #expect(back == settings)
        let old = try JSONDecoder().decode(ModelerViewSettings.self,
                                           from: Data(#"{"display":"wireframe","showsGrid":false}"#.utf8))
        #expect(old.views.isEmpty && old.display == .wireframe && !old.showsGrid && old.showsGroundShadow)
        // How it is drawn does not count the cameras, so a moved camera
        // never draws the model again.
        #expect(back.drawing == ModelerViewSettings(display: back.display))
    }

    @Test("A place lists where its picture is taken from first, as Picture, until a view is saved under that name")
    func pictureView() {
        let house = UUID()
        var settings = ModelerViewSettings()
        var lens = ModelerCamera.start
        lens.yaw += 0.7
        settings.saveView("Porch", camera: .start, for: house)
        #expect(settings.savedViews(for: house, picture: nil).map(\.name) == ["Porch"])
        #expect(settings.savedViews(for: house, picture: lens).map(\.name) == ["Picture", "Porch"])
        #expect(settings.savedView(named: "picture", for: house, picture: lens)?.camera == lens)
        #expect(settings.savedView(named: "picture", for: house) == nil)
        #expect(settings.title(of: lens, for: house, picture: lens) == "Picture")
        #expect(settings.title(of: lens, for: house) == ModelerViewSettings.customTitle)
        settings.saveView("Picture", camera: .start, for: house)
        #expect(settings.savedViews(for: house, picture: lens).map(\.name) == ["Porch", "Picture"])
        #expect(settings.savedView(named: "Picture", for: house, picture: lens)?.camera == .start)
    }

    @Test("A view's name in the header: the standard view, else a saved view it stands at, else Custom")
    func viewTitle() {
        let house = UUID()
        var settings = ModelerViewSettings()
        var porch = ModelerCamera.start
        porch.orbit(by: 80, 20)
        settings.saveView("Porch Corner", camera: porch, for: house)
        #expect(settings.title(of: .start, for: house) == "Iso")
        #expect(settings.title(of: ModelerCamera.start.looking(from: .left), for: house) == "Left")
        #expect(settings.title(of: porch, for: house) == "Porch Corner")
        var elsewhere = porch
        elsewhere.orbit(by: 5, 0)
        #expect(settings.title(of: elsewhere, for: house) == "Custom")
    }

    // MARK: The pick Frame Selection frames

    @Test("Select's click picks the face or edge under the pointer, a click on nothing clears it, and the pick's box is what Frame Selection frames")
    func pickAndItsBox() throws {
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: Vec3(0, 0, 0), width: 2, height: 2), on: nil),
                      .pushPull(.last, by: 1, newFace: false)])
        var session = ModelerSession(body: body)
        session.setTool(.select)
        let size = Self.view
        // Straight down on the top face's middle.
        session.camera = ModelerCamera(target: Vec3(0, 0.5, 0), yaw: 0, pitch: 0.45, distance: 8).looking(from: .top)
        let middle = CGPoint(x: size.width / 2, y: size.height / 2)
        session.pick(session.camera.ray(at: middle, in: size))
        guard case .face(let face)? = session.picked else {
            Issue.record("no face picked: \(String(describing: session.picked))")
            return
        }
        guard let (lo, hi) = session.pickedBounds() else {
            Issue.record("a picked face has no box")
            return
        }
        #expect(Self.near(lo.y, 1) && Self.near(hi.y, 1))
        #expect(Self.near(hi.x - lo.x, 2, 1e-6))
        // On a corner's edge: the edge, not the face.
        guard let edgeAt = session.camera.project(Vec3(1, 1, 0), in: size) else { return }
        session.pick(session.camera.ray(at: edgeAt, in: size))
        guard case .edge? = session.picked else {
            Issue.record("no edge picked: \(String(describing: session.picked))")
            return
        }
        // Off the model: nothing.
        session.pick(session.camera.ray(at: CGPoint(x: 5, y: 5), in: size))
        #expect(session.picked == nil)
        #expect(session.pickedBounds() == nil)
        // A pick gone from the body (undone) is let go.
        session.pick(session.camera.ray(at: middle, in: size))
        #expect(session.picked == .face(face))
        session.replaceBody(ModelerBody())
        #expect(session.picked == nil)
        // Picking with another tool in hand does nothing.
        var drawing = ModelerSession(body: body)
        drawing.camera = session.camera
        drawing.setTool(.rectangle)
        drawing.pick(drawing.camera.ray(at: middle, in: size))
        #expect(drawing.picked == nil)
    }

    @Test("Turned to look round and sent to a standard view again, the model is where it was")
    func backWhereItWas() throws {
        let front = ModelerCamera(target: Vec3(0, 1, 0), yaw: 0.4, pitch: 0.3, distance: 6).looking(from: .front)
        var turned = front
        turned.orbit(by: 140, 30, about: Vec3(0.9, 1.6, 0.7))
        #expect(turned.standardView == nil && (turned.target - front.target).length > 0.1)
        #expect(turned.looking(from: .front, turnedFrom: front).isAt(front))
        #expect(turned.looking(from: .right, turnedFrom: front).isAt(front.looking(from: .right)))
        #expect(turned.looking(from: .front, turnedFrom: nil).isAt(turned.looking(from: .front)))
    }

    @Test("The way back to a flat view is said in a line that fits")
    func wayBack() {
        #expect(ModelerStandardView.front.wayBack == "\u{2325}\u{2318}1 goes back to Front")
        #expect(ModelerStandardView.left.wayBack == "\u{2325}\u{21E7}\u{2318}3 goes back to Left")
        #expect(ModelerStandardView.allCases.allSatisfy { $0.wayBack.count <= 30 })
    }

    @Test("Zoomed in on a face in Front, Back still has the whole head before the eye, and a flat view is no different for standing back")
    func neverInside() throws {
        let size = CGSize(width: 1200, height: 800), front = ModelerStandardView.front
        var camera = ModelerCamera(target: Vec3(0, 1, 0.9), yaw: 0, pitch: 0, distance: 1.2, parallel: true).looking(from: front)
        let back = camera.looking(from: .back)
        for z in [-1.0, 0, 1] {
            #expect(back.project(Vec3(0.1, 1, z), in: size) != nil, "\(z)")
            // As wide as the zoom says, whatever the depth.
            let seen = try #require(camera.project(Vec3(0.1, 1, z), in: size))
            #expect(abs(seen.x - 600 - 0.1 / camera.halfHeightAtTarget * 400) < 1e-6 && abs(seen.y - 400) < 1e-6)
        }
        // The ray under a point meets what is drawn there, and zooming holds it.
        let at = CGPoint(x: 700, y: 300), ray = camera.ray(at: at, in: size)
        #expect(ray.origin.z > 1.5)
        let on = try #require(ray.hit(ModelerPlane(origin: .zero, normal: Vec3(0, 0, 1)))), p = ray.point(at: on)
        let was = camera.target
        camera.zoom(by: 0.5, toward: at, in: size)
        let now = try #require(camera.project(p, in: size))
        #expect(abs(now.x - at.x) < 1e-6 && abs(now.y - at.y) < 1e-6 && abs(camera.target.z - was.z) < 1e-9 && abs(camera.distance - 0.6) < 1e-9)
        // Centring keeps the zoom, where the eye stood said how near before.
        #expect(camera.centred(on: Vec3(0, 1, -1)).distance == camera.distance)
    }

    @Test("Front, home, a drag round from there and Front again is the Front that was left")
    func keptThroughHome() {
        let front = ModelerCamera(target: Vec3(0.2, 1.1, 0), yaw: 0, pitch: 0, distance: 3, parallel: true)
        var kept: ModelerCamera? = front.kept(over: nil)
        #expect(kept == front)
        // Home frames it afresh, and is left by a drag.
        var home = front.looking(from: .iso)
        (home.target, home.distance) = (Vec3(0, 1, 0), 5)
        kept = home.kept(over: kept)
        home.orbit(by: 40, 20)
        kept = home.kept(over: kept)
        #expect(home.looking(from: .front, turnedFrom: kept).isAt(front))
        #expect(front.looking(from: .right).kept(over: kept) == front.looking(from: .right), "the last flat one")
        #expect(home.kept(over: nil) == nil)
    }
}
