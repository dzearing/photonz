import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// Blueprints in the modelling view (`ModelerBlueprint.swift`): a reference
/// drawing stood in one standard view's plane (top, front, right, back,
/// left, bottom), at a real size set by two points picked on it and the
/// distance typed between them, faded, lockable, kept with the document and
/// never part of the model, its renders or its export.
@Suite("Modeler blueprints")
struct ModelerBlueprintTests {

    static func near(_ a: Double, _ b: Double, _ tol: Double = 1e-9) -> Bool { abs(a - b) <= tol }
    static func near(_ a: Vec3, _ b: Vec3, _ tol: Double = 1e-9) -> Bool { (a - b).length <= tol }
    static func near(_ a: CGPoint, _ b: CGPoint, _ tol: Double = 1e-6) -> Bool {
        abs(Double(a.x - b.x)) <= tol && abs(Double(a.y - b.y)) <= tol
    }

    /// A side drawing 2000 by 900 pixels, as the walk's coupe-side.png.
    static func side(_ view: ModelerStandardView = .right, metresPerPixel: Double = 0.01,
                     centre: Vec3 = Vec3(0, 1, 0)) -> ModelerBlueprint {
        ModelerBlueprint(image: ImageRef(pixelSize: CGSize(width: 2000, height: 900)), name: "coupe-side.png",
                         view: view, centre: centre, metresPerPixel: metresPerPixel)
    }

    // MARK: Standing in its view

    @Test("It stands square to its view: the picture's right and up are the view's right and up")
    func standsSquareToItsView() {
        for view in ModelerStandardView.allCases where view != .iso {
            let frame = ModelerBlueprint.frame(of: view)
            let camera = ModelerCamera.start.looking(from: view)
            #expect(Self.near(frame.right, camera.right, 1e-9), "right of \(view)")
            #expect(Self.near(frame.up, camera.up, 1e-9), "up of \(view)")
            #expect(Self.near(frame.toward, -camera.forward, 1e-9), "toward the eye in \(view)")
        }
    }

    @Test("Its corners sit at its size about its centre, in the view's plane")
    func cornersAtSize() {
        let b = Self.side(.front)
        #expect(Self.near(b.width, 20))
        #expect(Self.near(b.height, 9))
        let c = b.corners
        // Front: right is +x, up is +y.
        #expect(Self.near(c[0], Vec3(-10, 5.5, 0)))   // top left
        #expect(Self.near(c[1], Vec3(10, 5.5, 0)))    // top right
        #expect(Self.near(c[2], Vec3(10, -3.5, 0)))   // bottom right
        #expect(Self.near(c[3], Vec3(-10, -3.5, 0)))  // bottom left
    }

    @Test("A pixel of the picture and the point it stands at read each other back")
    func pixelsAndPointsRoundTrip() {
        for view in ModelerStandardView.allCases where view != .iso {
            let b = Self.side(view, metresPerPixel: 0.0027, centre: Vec3(0.3, 0.8, -0.4))
            let pixel = CGPoint(x: 1455, y: 578)
            let world = b.point(atPixel: pixel)
            #expect(Self.near(b.pixel(at: world), pixel, 1e-6), "\(view)")
        }
        // The top left pixel is the top left corner.
        let b = Self.side(.top)
        #expect(Self.near(b.point(atPixel: .zero), b.corners[0]))
    }

    @Test("A ray finds the pixel it lands on, and misses off the picture")
    func rayHitsPixel() {
        let b = Self.side(.front)
        let onIt = ModelerRay(origin: Vec3(1, 2, 10), direction: Vec3(0, 0, -1))
        let hit = b.hit(onIt)
        #expect(hit.map { Self.near($0, CGPoint(x: 1100, y: 350)) } == true)
        let off = ModelerRay(origin: Vec3(30, 2, 10), direction: Vec3(0, 0, -1))
        #expect(b.hit(off) == nil)
        let away = ModelerRay(origin: Vec3(1, 2, 10), direction: Vec3(0, 0, 1))
        #expect(b.hit(away) == nil)
    }

    // MARK: Real size

    @Test("Two points and the distance typed between them set its size, the first point staying put")
    func twoPointsSetTheSize() throws {
        // The coupe's wheel centres are 909 pixels apart; the wheelbase is 2.45 m.
        let b = Self.side(.right, metresPerPixel: 0.01, centre: Vec3(0, 1, 0))
        let a = CGPoint(x: 545, y: 577), c = CGPoint(x: 1454, y: 577)
        let pinned = b.point(atPixel: a)
        let sized = try #require(b.sized(from: a, to: c, distance: 2.45))
        #expect(Self.near(sized.metresPerPixel, 2.45 / 909, 1e-12))
        #expect(Self.near((sized.point(atPixel: c) - sized.point(atPixel: a)).length, 2.45, 1e-9))
        #expect(Self.near(sized.point(atPixel: a), pinned, 1e-9))
        // Still square to its view, in the same plane.
        #expect(Self.near((sized.centre - pinned).dot(ModelerBlueprint.frame(of: .right).toward), 0, 1e-12))
    }

    @Test("Two points on top of each other, or no distance, set nothing")
    func degenerateSizesRefused() {
        let b = Self.side()
        #expect(b.sized(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 10.0001, y: 10), distance: 2) == nil)
        #expect(b.sized(from: .zero, to: CGPoint(x: 100, y: 0), distance: 0) == nil)
        #expect(b.sized(from: .zero, to: CGPoint(x: 100, y: 0), distance: -1) == nil)
        #expect(b.sized(from: .zero, to: CGPoint(x: 100, y: 0), distance: .nan) == nil)
    }

    @Test("A width typed keeps its middle where it was")
    func widthKeepsTheMiddle() {
        let b = Self.side(.top, centre: Vec3(1, 0, 2))
        let wider = b.withWidth(4.46)
        #expect(Self.near(wider.width, 4.46, 1e-12))
        #expect(Self.near(wider.centre, b.centre))
        #expect(b.withWidth(0).metresPerPixel == b.metresPerPixel)
    }

    // MARK: Turning and flipping

    @Test("A quarter turn clockwise stands it on its side; four turns are none")
    func quarterTurns() {
        var b = Self.side(.top, centre: .zero)
        let f0 = b.frame
        b.turn(clockwise: true)
        // Seen from above, the picture's right now runs down the view.
        #expect(Self.near(b.frame.right, -f0.up))
        #expect(Self.near(b.frame.up, f0.right))
        // Its top left pixel moves to the top right of what is seen.
        #expect(Self.near(b.point(atPixel: .zero), Vec3(4.5, 0, -10), 1e-9))
        for _ in 0..<3 { b.turn(clockwise: true) }
        #expect(Self.near(b.frame.right, f0.right) && Self.near(b.frame.up, f0.up))
        b.turn(clockwise: false)
        #expect(b.quarterTurns == 3)
    }

    @Test("A flip mirrors it across, its pixels reading back")
    func flips() {
        var b = Self.side(.right, centre: Vec3(0, 1, 0))
        let left = b.point(atPixel: CGPoint(x: 0, y: 450))
        b.flipped.toggle()
        #expect(Self.near(b.point(atPixel: CGPoint(x: 2000, y: 450)), left, 1e-9))
        let p = CGPoint(x: 345, y: 210)
        #expect(Self.near(b.pixel(at: b.point(atPixel: p)), p, 1e-6))
        // Turned and flipped, a ray still finds the pixel it lands on.
        b.turn(clockwise: true)
        let ray = ModelerRay(origin: b.point(atPixel: p) + Vec3(5, 0, 0), direction: Vec3(-1, 0, 0))
        #expect(b.hit(ray).map { Self.near($0, p, 1e-6) } == true)
    }

    // MARK: Moving

    @Test("A move slides it in its own plane only")
    func movesInItsPlane() {
        let b = Self.side(.front, centre: Vec3(0, 1, 0))
        let moved = b.moved(by: Vec3(0.5, -0.25, 3))
        #expect(Self.near(moved.centre, Vec3(0.5, 0.75, 0)))
        let top = Self.side(.top, centre: Vec3(0, 0, 0)).moved(by: Vec3(1, 7, -2))
        #expect(Self.near(top.centre, Vec3(1, 0, -2)))
    }

    @Test("A move given in view points under a camera follows the pointer")
    func movesWithThePointer() {
        let b = Self.side(.front, centre: Vec3(0, 1, 0))
        let camera = ModelerCamera.start.looking(from: .front)
        let size = CGSize(width: 800, height: 600)
        let from = CGPoint(x: 400, y: 300), to = CGPoint(x: 460, y: 270)
        let moved = b.dragged(from: from, to: to, camera: camera, in: size)
        // What was under the pointer is under it still.
        let hitBefore = b.hit(camera.ray(at: from, in: size))
        let hitAfter = moved.hit(camera.ray(at: to, in: size))
        #expect(hitBefore != nil && hitAfter != nil)
        if let p = hitBefore, let q = hitAfter { #expect(Self.near(p, q, 1e-6)) }
    }

    @Test("A corner taken hold of sizes it, the far corner staying put and its shape kept", arguments: 0..<4)
    func cornerSizesIt(corner: Int) {
        let b = Self.side(.front, centre: Vec3(0, 1, 0))
        let camera = ModelerCamera.start.looking(from: .front), size = CGSize(width: 800, height: 600)
        let far = b.corners[(corner + 2) % 4], held = b.corners[corner]
        // Half as far again from the far corner, and a little to one side.
        let to = far + (held - far) * 1.5
        guard let p = camera.project(to, in: size) else { return #expect(Bool(false)) }
        let made = b.sized(corner: corner, to: camera.ray(at: p, in: size))
        #expect(Self.near(made.corners[(corner + 2) % 4], far, 1e-6))
        #expect(Self.near(made.corners[corner], to, 1e-6))
        #expect(Self.near(made.width / made.height, b.width / b.height))
    }

    @Test("A corner drawn past the far one leaves it small, never turned over or gone")
    func cornerNeverTurnsItOver() {
        let b = Self.side(.front, centre: Vec3(0, 1, 0))
        let camera = ModelerCamera.start.looking(from: .front), size = CGSize(width: 800, height: 600)
        let far = b.corners[2], beyond = far + (far - b.corners[0]) * 0.5
        guard let p = camera.project(beyond, in: size) else { return #expect(Bool(false)) }
        let made = b.sized(corner: 0, to: camera.ray(at: p, in: size))
        #expect(made.width > 0 && made.width < b.width * 0.06)
        #expect(Self.near(made.corners[2], far, 1e-6))
    }

    @Test("The pointer finds a corner within reach of it, and none in the middle")
    func findsACorner() {
        let b = Self.side(.front, metresPerPixel: 0.001, centre: Vec3(0, 1, 0))
        let camera = ModelerCamera.start.looking(from: .front), size = CGSize(width: 800, height: 600)
        for (i, c) in b.corners.enumerated() {
            guard let p = camera.project(c, in: size) else { continue }
            #expect(b.corner(at: CGPoint(x: p.x + 6, y: p.y - 6), camera: camera, in: size) == i)
        }
        guard let middle = camera.project(b.centre, in: size) else { return #expect(Bool(false)) }
        #expect(b.corner(at: middle, camera: camera, in: size) == nil)
    }

    // MARK: Which viewports show it

    @Test("It shows only in its own view, flat behind the model, and in perspective only when asked")
    func showsInItsView() {
        var b = Self.side(.front)
        let front = ModelerCamera.start.looking(from: .front)
        let top = ModelerCamera.start.looking(from: .top)
        let iso = ModelerCamera.start
        #expect(b.showing(in: front) == .behind)
        #expect(b.showing(in: top) == nil)
        #expect(b.showing(in: iso) == nil)
        b.inPerspective = true
        #expect(b.showing(in: iso) == .standing)
        #expect(b.showing(in: front) == .behind)
        // A parallel view turned off the standard views does not show it.
        var tilted = front
        tilted.orbit(by: 40, 10)
        tilted.parallel = true
        #expect(b.showing(in: tilted) == nil)
        // Its own view in perspective is still its view.
        var frontPerspective = front
        frontPerspective.parallel = false
        #expect(b.showing(in: frontPerspective) == .behind)
    }

    @Test("A click lands on the topmost unlocked blueprint its viewport shows; a locked one never takes it")
    func picksTopmostUnlocked() {
        let camera = ModelerCamera.start.looking(from: .front)
        let size = CGSize(width: 800, height: 600)
        let under = Self.side(.front)
        var over = Self.side(.front)
        over.name = "over"
        let elsewhere = Self.side(.top)
        let ray = camera.ray(at: CGPoint(x: 400, y: 300), in: size)
        #expect(ModelerBlueprint.pick(ray, in: [under, over, elsewhere], camera: camera) == over.id)
        over.locked = true
        #expect(ModelerBlueprint.pick(ray, in: [under, over, elsewhere], camera: camera) == under.id)
        var lockedUnder = under
        lockedUnder.locked = true
        #expect(ModelerBlueprint.pick(ray, in: [lockedUnder, over, elsewhere], camera: camera) == nil)
        // Under a lock, it is still found for a right-click that unlocks it.
        #expect(ModelerBlueprint.pick(ray, in: [lockedUnder, over], camera: camera, takingLocked: true) == over.id)
    }

    // MARK: Placing one

    @Test("A new one stands in the view it was dropped on, fitted inside it, faded and unlocked")
    func placedFitsTheView() {
        let camera = ModelerCamera.start.looking(from: .right)
        let size = CGSize(width: 1000, height: 800)
        let image = ImageRef(pixelSize: CGSize(width: 2000, height: 900))
        let b = ModelerBlueprint.placed(image, name: "coupe-side.png", camera: camera, in: size)
        #expect(b.view == .right)
        #expect(b.opacity == ModelerBlueprint.defaultOpacity)
        #expect(!b.locked)
        #expect(!b.inPerspective)
        // It fits inside the viewport with room round it.
        let visibleHeight = 2 * camera.halfHeightAtTarget
        let visibleWidth = visibleHeight * 1000 / 800
        #expect(b.width <= visibleWidth * 0.9 + 1e-9)
        #expect(b.height <= visibleHeight * 0.9 + 1e-9)
        #expect(b.width >= visibleWidth * 0.7 || b.height >= visibleHeight * 0.7)
        // Its middle is where the view looks, in the plane through the origin.
        #expect(Self.near(b.centre.x, 0))
        #expect(Self.near(b.centre.y, camera.target.y))
    }

    @Test("Dropped on a view that is not a standard one, it goes to the nearest and shows in perspective")
    func placedOnIso() {
        let image = ImageRef(pixelSize: CGSize(width: 1000, height: 500))
        let b = ModelerBlueprint.placed(image, name: "p.png", camera: ModelerCamera.start, in: CGSize(width: 800, height: 600))
        // Iso looks from the front, a little right and above: the front is nearest.
        #expect(b.view == ModelerBlueprint.nearestView(to: ModelerCamera.start))
        #expect(b.view != .iso)
        #expect(b.inPerspective)
        #expect(ModelerBlueprint.nearestView(to: ModelerCamera.start.looking(from: .top)) == .top)
        var lowRight = ModelerCamera.start
        lowRight.yaw = 1.4
        lowRight.pitch = 0.1
        #expect(ModelerBlueprint.nearestView(to: lowRight) == .right)
    }

    @Test("Opacity is held to what can be seen")
    func opacityHeld() {
        var b = Self.side()
        b.setOpacity(0)
        #expect(b.opacity == ModelerBlueprint.opacityRange.lowerBound)
        b.setOpacity(4)
        #expect(b.opacity == 1)
        b.setOpacity(.nan)
        #expect(b.opacity == ModelerBlueprint.defaultOpacity)
    }

    // MARK: Kept with the document

    @Test("Blueprints are kept with the document and read back the same")
    func keptWithTheDocument() throws {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 800, height: 600))
        var b = Self.side(.back, metresPerPixel: 0.0031, centre: Vec3(0.1, 0.6, -2.3))
        b.opacity = 0.35
        b.locked = true
        b.inPerspective = true
        b.quarterTurns = 3
        b.flipped = true
        doc.addBlueprint(b)
        let data = try JSONEncoder().encode(doc)
        let back = try JSONDecoder().decode(PhotonzDocument.self, from: data)
        #expect(back.blueprints == [b])
    }

    @Test("A document with no blueprints writes none, so files from before read the same")
    func noneWritesNothing() throws {
        let doc = PhotonzDocument(canvasSize: CGSize(width: 800, height: 600))
        let json = try #require(String(data: JSONEncoder().encode(doc), encoding: .utf8))
        #expect(!json.contains("blueprints"))
        let back = try JSONDecoder().decode(PhotonzDocument.self, from: Data(json.utf8))
        #expect(back.blueprints.isEmpty)
    }

    @Test("A blueprint written by a later app with fields this one does not know still reads")
    func readsForward() throws {
        let b = Self.side()
        var dict = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(b)) as? [String: Any])
        dict["somethingLater"] = 3
        dict.removeValue(forKey: "opacity")
        dict.removeValue(forKey: "locked")
        let data = try JSONSerialization.data(withJSONObject: dict)
        let back = try JSONDecoder().decode(ModelerBlueprint.self, from: data)
        #expect(back.opacity == ModelerBlueprint.defaultOpacity)
        #expect(!back.locked)
        #expect(back.view == b.view)
    }

    @Test("The document adds, changes and takes away a blueprint by its id")
    func documentEdits() {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 800, height: 600))
        let a = Self.side(.front), b = Self.side(.top)
        doc.addBlueprint(a)
        doc.addBlueprint(b)
        #expect(doc.blueprints.map(\.id) == [a.id, b.id])
        let changed = doc.updateBlueprint(id: a.id) { $0.locked = true }
        #expect(changed)
        #expect(doc.blueprint(id: a.id)?.locked == true)
        let none = doc.updateBlueprint(id: UUID()) { $0.locked = true }
        #expect(!none)
        let removed = doc.removeBlueprint(id: a.id)
        #expect(removed)
        #expect(doc.blueprints.map(\.id) == [b.id])
        let again = doc.removeBlueprint(id: a.id)
        #expect(!again)
    }

    @Test("The modelling view's Show Blueprints is on unless turned off, and kept")
    func showsBlueprintsKept() throws {
        var settings = ModelerViewSettings()
        #expect(settings.showsBlueprints)
        settings.showsBlueprints = false
        let back = try JSONDecoder().decode(ModelerViewSettings.self, from: JSONEncoder().encode(settings))
        #expect(!back.showsBlueprints)
        let old = try JSONDecoder().decode(ModelerViewSettings.self, from: Data("{}".utf8))
        #expect(old.showsBlueprints)
    }
}
