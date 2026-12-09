import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// A camera for the whole edit (`a-camera-for-the-whole-edit-drift-push-in-whip-p`):
/// zoom, roll, tip and swing on the one camera, depth of field keyed like its
/// other values, keys a move passes through (Auto Bezier), camera moves in one
/// step, and a fast camera move smeared by its shutter.
@Suite("Camera moves")
struct CameraMovesTests {

    /// Ten seconds of 1920 by 1080 with one card in the middle.
    static func video() -> PhotonzDocument {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 1920, height: 1080))
        doc.layers = [Layer(name: "Card", content: .annotation(AnnotationContent(shape: .rectangle, strokeWidth: 4,
                                                                                  colorHex: "#3366FF")),
                            frame: CGRect(x: 660, y: 340, width: 600, height: 400))]
        doc.durationMS = 10_000
        return doc
    }

    // MARK: Zoom, roll, tip and swing

    @Test("Zoom grows the frame about its middle; standard leaves the canvas alone")
    func zoom() throws {
        let canvas = CGSize(width: 1920, height: 1080)
        #expect(Projection3D(camera: SceneCamera(), canvas: canvas).leavesTheCanvasAlone)
        let zoomed = Projection3D(camera: SceneCamera(zoom: 200), canvas: canvas)
        #expect(!zoomed.leavesTheCanvasAlone)
        let corner = try #require(zoomed.project(Point3D(x: 960 + 100, y: 540 + 50, z: 0)))
        #expect(abs(corner.x - (960 + 200)) < 1e-6 && abs(corner.y - (540 + 100)) < 1e-6)
        #expect(zoomed.unmoved.leavesTheCanvasAlone, "a group's card takes the camera's move once")
        // Flat with no perspective too.
        let flat = Projection3D(camera: SceneCamera(perspective: 0, zoom: 150), canvas: canvas)
        let p = try #require(flat.project(Point3D(x: 1060, y: 540, z: 300)))
        #expect(abs(p.x - 1110) < 1e-6)
    }

    @Test("Roll turns the picture clockwise about its middle")
    func roll() throws {
        let rolled = Projection3D(camera: SceneCamera(roll: 90), canvas: CGSize(width: 1920, height: 1080))
        // A point right of the middle goes below it: clockwise on a y-down screen.
        let p = try #require(rolled.project(Point3D(x: 1060, y: 540, z: 0)))
        #expect(abs(p.x - 960) < 1e-6 && abs(p.y - 640) < 1e-6)
    }

    @Test("Swing round to the right brings the right edge nearer; tip down brings the top nearer")
    func orbitTurns() throws {
        let canvas = CGSize(width: 1920, height: 1080)
        let swung = Projection3D(camera: SceneCamera(swing: 20), canvas: canvas)
        let left = try #require(swung.project(Point3D(x: 0, y: 0, z: 0)))
        let leftLow = try #require(swung.project(Point3D(x: 0, y: 1080, z: 0)))
        let right = try #require(swung.project(Point3D(x: 1920, y: 0, z: 0)))
        let rightLow = try #require(swung.project(Point3D(x: 1920, y: 1080, z: 0)))
        #expect(rightLow.y - right.y > leftLow.y - left.y, "the nearer right edge is drawn taller")
        let tipped = Projection3D(camera: SceneCamera(tip: 20), canvas: canvas)
        let topLeft = try #require(tipped.project(Point3D(x: 0, y: 0, z: 0)))
        let topRight = try #require(tipped.project(Point3D(x: 1920, y: 0, z: 0)))
        let bottomLeft = try #require(tipped.project(Point3D(x: 0, y: 1080, z: 0)))
        let bottomRight = try #require(tipped.project(Point3D(x: 1920, y: 1080, z: 0)))
        #expect(topRight.x - topLeft.x > bottomRight.x - bottomLeft.x, "the nearer top edge is drawn wider")
        // The middle of the frame stays where it is: it is what the camera goes round.
        let middle = try #require(swung.project(Point3D(x: 960, y: 540, z: 0)))
        #expect(abs(middle.x - 960) < 1e-6 && abs(middle.y - 540) < 1e-6)
    }

    @Test("The new values key on the Camera row, write and read back, and an old camera reads as before")
    func newValuesKeyAndRoundTrip() throws {
        var doc = Self.video()
        doc.toggleCameraKey(.cameraZoom, atDocumentTimeMS: 1000)
        doc.setCameraValue(.cameraZoom, 120, atDocumentTimeMS: 3000)
        doc.toggleCameraKey(.cameraRoll, atDocumentTimeMS: 1000)
        doc.setCameraValue(.cameraRoll, 4, atDocumentTimeMS: 3000)
        #expect(doc.cameraValue(.cameraZoom, atDocumentTimeMS: 3000) == 120)
        #expect(doc.cameraKeyMoments.map(\.ms) == [1000, 3000])
        #expect(doc.cameraKeyMoments[1].reading.contains("Camera zoom 120%"))
        let shown = doc.drawn(atTimeMS: 3000)
        #expect(shown.camera?.zoom == 120 && shown.camera?.roll == 4)
        #expect(shown.isSeenInSpace, "a zoomed camera is seen through")
        let data = try JSONEncoder().encode(doc)
        let back = try JSONDecoder().decode(PhotonzDocument.self, from: data)
        #expect(back.camera == doc.camera)
        let old = try JSONDecoder().decode(SceneCamera.self, from: Data(#"{"perspective": 45, "depth": 10}"#.utf8))
        #expect(old.zoom == 100 && old.roll == 0 && old.tip == 0 && old.swing == 0 && old.shutterAngle == nil)
    }

    // MARK: Depth of field, keyed

    @Test("Focus and blur key like the camera's other values, so focus can rack")
    func focusRacks() throws {
        var doc = Self.video()
        doc.toggleCameraKey(.cameraBlur, atDocumentTimeMS: 0)
        doc.setCameraValue(.cameraBlur, 3, atDocumentTimeMS: 0)
        doc.toggleCameraKey(.cameraFocus, atDocumentTimeMS: 1000)
        doc.setCameraValue(.cameraFocus, 300, atDocumentTimeMS: 3000)
        #expect(doc.cameraKeyCount(.cameraFocus) == 2)
        #expect(doc.drawn(atTimeMS: 1000).camera?.focus == CameraFocus(depth: 0, amount: 3))
        #expect(doc.drawn(atTimeMS: 3000).camera?.focus == CameraFocus(depth: 300, amount: 3))
        let between = try #require(doc.drawn(atTimeMS: 2000).camera?.focus)
        #expect(between.depth > 0 && between.depth < 300)
    }

    @Test("set_camera with seconds keys focus and blur, and read_document lists the keys")
    func agentKeysFocus() throws {
        var (doc, _, _) = AgentVideoTests.edit()
        _ = try doc.agentSetCamera(AgentCameraCall(atMS: 1000, focusDepth: 0, focusBlur: 2)).get()
        _ = try doc.agentSetCamera(AgentCameraCall(atMS: 3000, focusDepth: 290)).get()
        #expect(doc.cameraKeyCount(.cameraFocus) == 2)
        #expect(doc.cameraValue(.cameraFocus, atDocumentTimeMS: 3000) == 290)
        let read = try #require(AgentDocumentRead.camera(of: doc, atMS: 3000))
        #expect(read.keyed?.contains { $0.value == "focus" } == true)
        #expect(read.keyed?.contains { $0.value == "blur" } == true)
        #expect(read.focus == 290 && read.blur == 2)
        // Keyed, it cannot be set without a moment.
        guard case .failure(let refused) = doc.agentSetCamera(AgentCameraCall(focusDepth: 10)) else {
            Issue.record("a keyed focus was set without a moment"); return
        }
        #expect(refused.message.contains("keyed"))
    }

    @Test("set_camera's ease reaches the camera's first key, and close keys share one diamond")
    func agentFirstKeyEase() throws {
        var (doc, _, _) = AgentVideoTests.edit()
        _ = try doc.agentSetCamera(AgentCameraCall(atMS: 0, values: [.cameraX: 0], ease: .linear)).get()
        _ = try doc.agentSetCamera(AgentCameraCall(atMS: 2000, values: [.cameraX: 200], ease: .linear)).get()
        // Linear from the first key: a quarter of the way is a quarter of the
        // distance, where the standard ease would still be near the start.
        let quarter = try #require(doc.cameraValue(.cameraX, atDocumentTimeMS: 500))
        #expect(abs(quarter - 50) < 1, "the first key's ease was dropped: \(quarter)")
        // A key 10 ms from another lands on it rather than beside it.
        _ = try doc.agentSetCamera(AgentCameraCall(atMS: 2010, values: [.cameraX: 220])).get()
        #expect(doc.cameraKeyCount(.cameraX) == 2)
    }

    @Test("set_camera asks for zoom, roll, tip, swing, a move, its duration and the shutter")
    func agentAsks() throws {
        func request(_ json: String) throws -> Result<AgentRequest, AgentToolError> {
            AgentTools.request(tool: "set_camera", arguments: try AgentJSON.parse(Data(json.utf8)))
        }
        guard case .setCamera(_, let call) = try request(#"""
            {"seconds": 2, "zoom": 110, "roll": 2, "tip": -5, "swing": 10, "move": "whipLeft", "duration": 0.3, "shutter": 270}
            """#).get() else { Issue.record("not set_camera"); return }
        #expect(call.values == [.cameraZoom: 110, .cameraRoll: 2, .cameraTip: -5, .cameraSwing: 10])
        #expect(call.move == .whipLeft && call.durationMS == 300 && call.shutterAngle == 270)
        guard case .failure = try request(#"{"seconds": 1, "move": "dolly"}"#) else {
            Issue.record("an unknown move was taken"); return
        }
        guard case .failure = try request(#"{"duration": 1}"#) else {
            Issue.record("a duration with no move was taken"); return
        }
        guard case .setCamera(_, let smooth) = try request(#"{"seconds": 1, "x": 5, "ease": "autoBezier"}"#).get() else {
            Issue.record("autoBezier was refused"); return
        }
        #expect(smooth.ease == .autoBezier)
    }

    // MARK: Auto Bezier

    /// A number keyed at `values` one second apart, every key eased `ease`.
    static func keyed(_ values: [Double], ease: KeyEase) -> LayerMotion {
        var motion = LayerMotion.keyed(.cameraX, atMS: 0, value: .number(values[0]), ease: ease)
        for (index, value) in values.enumerated().dropFirst() {
            motion = motion.settingKey(atMS: index * 1000, value: .number(value), ease: ease)
        }
        return motion.easing(key: 0, ease)
    }

    static func number(_ motion: LayerMotion, _ ms: Int) -> Double {
        if case let .number(n) = motion.value(atMS: ms, cycleMS: 10_000) { return n }
        return .nan
    }

    @Test("An Auto Bezier key is passed through without stopping; an eased one stops")
    func autoBezierPassesThrough() {
        let glide = Self.keyed([0, 100, 200], ease: .autoBezier)
        let eased = Self.keyed([0, 100, 200], ease: .easeInAndOut)
        let glideSpeed = Self.number(glide, 1010) - Self.number(glide, 990)
        let easedSpeed = Self.number(eased, 1010) - Self.number(eased, 990)
        #expect(glideSpeed > 1.5, "about the 2 a millisecond-pair the keys either side imply")
        #expect(abs(easedSpeed) < 0.1)
        // Every key is met exactly.
        #expect(Self.number(glide, 0) == 0 && Self.number(glide, 1000) == 100 && Self.number(glide, 2000) == 200)
        // The first and last keys start from rest and settle.
        #expect(Self.number(glide, 10) - Self.number(glide, 0) < 0.2)
    }

    @Test("Auto Bezier never sails past a key the value turns back at")
    func autoBezierNoOvershoot() {
        let peak = Self.keyed([0, 100, 0], ease: .autoBezier)
        let highest = stride(from: 0, through: 2000, by: 5).map { Self.number(peak, $0) }.max() ?? 0
        #expect(highest <= 100 + 1e-9)
    }

    @Test("A drift keyed at a few moments with Auto Bezier never stalls between keys")
    func driftDoesNotStall() {
        // The reel's opening: left, then down, then left, then down, a second apart.
        let xs: [Double] = [0, -30, -30, -60, -60, -90]
        let ys: [Double] = [0, 0, -30, -30, -60, -60]
        func speeds(_ ease: KeyEase) -> [Double] {
            let x = Self.keyed(xs, ease: ease)
            let y = Self.keyed(ys, ease: ease)
            // Frame to frame at 30 a second, away from the first and last key.
            return stride(from: 1000, to: 4000, by: 33).map { ms in
                hypot(Self.number(x, ms + 33) - Self.number(x, ms), Self.number(y, ms + 33) - Self.number(y, ms))
            }
        }
        func stall(_ list: [Double]) -> Double {
            let mean = list.reduce(0, +) / Double(list.count)
            return (list.min() ?? 0) / mean
        }
        #expect(stall(speeds(.easeInAndOut)) < 0.1, "the old way stops dead at every key")
        #expect(stall(speeds(.autoBezier)) >= 0.35, "measured \(stall(speeds(.autoBezier)))")
    }

    // MARK: Moves in one step

    @Test("Drift creeps at a steady speed across a 4 s hold and never steps")
    func drift() throws {
        var doc = Self.video()
        let stretchMade = doc.addCameraMove(.drift, atMS: 2000)
        let stretch = try #require(stretchMade)
        #expect(stretch == 2000...6000)
        // Every frame moves, by the same amount: a creep, not a step.
        let xs = stride(from: 2000, through: 6000, by: 33).map { doc.cameraValue(.cameraX, atDocumentTimeMS: $0) ?? 0 }
        let steps = zip(xs, xs.dropFirst()).map { $1 - $0 }
        #expect(steps.allSatisfy { $0 > 0 })
        #expect((steps.max() ?? 0) - (steps.min() ?? 0) < 0.05)
        // A few pixels a second: 1.5% of 1920 over 4 s is about 7 a second.
        let perSecond = ((xs.last ?? 0) - (xs.first ?? 0)) / 4
        #expect(perSecond >= 3 && perSecond <= 20)
        #expect(doc.cameraValue(.cameraZoom, atDocumentTimeMS: 6000) == 102)
        // Nothing jumps on the way in.
        #expect(doc.cameraValue(.cameraX, atDocumentTimeMS: 0) == 0)
    }

    @Test("Push in brings the camera 15% nearer, eased, and pull out goes back")
    func pushAndPull() throws {
        var doc = Self.video()
let made1 = doc.addCameraMove(.pushIn, atMS: 1000)
        #expect(made1 != nil)
        let eye = doc.projection.eyeDistance
        let depth = try #require(doc.cameraValue(.cameraDepth, atDocumentTimeMS: 2500))
        #expect(abs(eye / (eye - depth) - CameraMove.pushGrowth) < 1e-6)
        #expect(doc.cameraKeysEase(atMS: 1000) == .easeInAndOut)
let made2 = doc.addCameraMove(.pullOut, atMS: 5000)
        #expect(made2 != nil)
        let back = try #require(doc.cameraValue(.cameraDepth, atDocumentTimeMS: 6500))
        #expect(abs((eye - depth) / (eye - back) - 1 / CameraMove.pushGrowth) < 1e-6)
    }

    @Test("A whip lies across its moment, leaves one way, comes back the other, and duplicates no frame")
    func whip() throws {
        var doc = Self.video()
        let stretchMade = doc.addCameraMove(.whipLeft, atMS: 5000)
        let stretch = try #require(stretchMade)
        #expect(stretch == 4875...5125)
        #expect(doc.cameraValue(.cameraX, atDocumentTimeMS: 4875) == 0)
        #expect(doc.cameraValue(.cameraX, atDocumentTimeMS: 5125) == 0)
        #expect((doc.cameraValue(.cameraX, atDocumentTimeMS: 4990) ?? 0) > 400, "the picture has gone left")
        #expect((doc.cameraValue(.cameraX, atDocumentTimeMS: 5010) ?? 0) < -400, "and comes in from the right")
        // At 30 frames a second, from any phase: every frame inside it differs from the one before.
        for phase in stride(from: 0, to: 33, by: 3) {
            let frames = stride(from: 4875 + phase, through: 5125, by: 33).map {
                doc.cameraValue(.cameraX, atDocumentTimeMS: $0) ?? 0
            }
            #expect(zip(frames, frames.dropFirst()).allSatisfy { abs($1 - $0) > 1 }, "phase \(phase): \(frames)")
        }
    }

    @Test("A whip across a cut where the camera changes comes back to the camera the next shot has")
    func whipAcrossACutLandsOnTheNextShotsCamera() throws {
        // Sizzle eval 4 (2026-12-09): a whip laid over a make_reel cut, where
        // the dive leaves the camera slid 235 across and pushed in before the
        // cut and the next beat starts it at rest, came back to the slid
        // camera: the next beat sat 235 off, a black strip down the frame's
        // edge for a second, until the next key eased it home.
        var doc = Self.video()
        var camera = doc.camera ?? .default
        camera.perspective = 50
        doc.camera = camera
        doc.writeCameraKeys(.cameraX, [(3000, 0, .easeInAndOut), (4990, 235, .hold), (5000, 0, .linear), (8000, 0, .linear)])
        doc.writeCameraKeys(.cameraDepth, [(3000, 0, .easeInAndOut), (4990, 380, .hold), (5000, 0, .linear), (8000, 0, .linear)])
        doc.addCameraMove(.whipLeft, atMS: 5000)
        #expect(doc.cameraValue(.cameraX, atDocumentTimeMS: 4875).map { abs($0 - 235) < 40 } == true,
                "it leaves from where the shot before has the camera")
        #expect(doc.cameraValue(.cameraX, atDocumentTimeMS: 5125) == 0, "and lands where the next shot has it")
        #expect(doc.cameraValue(.cameraX, atDocumentTimeMS: 6000) == 0, "and stays there")
        // Each side still goes half the frame it sees.
        let back = try Self.middleOnScreen(doc, 5000)
        let rest = try Self.middleOnScreen(doc, 5125)
        #expect(abs(abs(back.x - rest.x) - 960) < 20, "came in from \(back.x - rest.x) px")
    }

    /// Where the middle of the canvas is on screen at `ms`.
    static func middleOnScreen(_ doc: PhotonzDocument, _ ms: Int) throws -> CGPoint {
        let seen = Projection3D(camera: doc.drawn(atTimeMS: ms).camera, canvas: doc.canvasSize)
        return try #require(seen.project(Point3D(x: 960, y: 540, z: 0)))
    }

    @Test("A whip on a pushed-in or zoomed camera sends the picture half a frame off, never clean out of it")
    func whipReachesHalfTheFrameItSees() throws {
        // The room follows the screen, pass 12 (2026-12-09): a whip with the
        // camera pushed in to 320 threw the laptop out of the frame and left
        // a frame of bare black wall at the cut, which every judge called a
        // flash. Half a frame of the canvas is more than half a frame on
        // screen once the camera is nearer.
        for (depth, zoom) in [(0.0, 100.0), (320.0, 100.0), (600.0, 100.0), (0.0, 180.0)] {
            var doc = Self.video()
            var camera = doc.camera ?? .default
            camera.perspective = 50
            doc.camera = camera
            doc.writeCameraKeys(.cameraDepth, [(0, depth, .linear), (10_000, depth, .linear)])
            doc.writeCameraKeys(.cameraZoom, [(0, zoom, .linear), (10_000, zoom, .linear)])
            doc.addCameraMove(.whipLeft, atMS: 5000)
            let rest = try Self.middleOnScreen(doc, 4875)
            let out = try Self.middleOnScreen(doc, 4999)
            let back = try Self.middleOnScreen(doc, 5000)
            #expect(abs(abs(out.x - rest.x) - 960) < 20, "depth \(depth) zoom \(zoom): went \(out.x - rest.x) px")
            #expect(abs(abs(back.x - rest.x) - 960) < 20, "depth \(depth) zoom \(zoom): came in from \(back.x - rest.x) px")
        }
    }

    @Test("Orbit swings 20 degrees round the middle; shake jolts and comes home")
    func orbitAndShake() throws {
        var doc = Self.video()
let made3 = doc.addCameraMove(.orbit, atMS: 0)
        #expect(made3 != nil)
        #expect(doc.cameraValue(.cameraSwing, atDocumentTimeMS: 4000) == 20)
let made4 = doc.addCameraMove(.shake, atMS: 6000)
        #expect(made4 != nil)
        #expect(doc.cameraValue(.cameraX, atDocumentTimeMS: 6400) == 0)
        #expect(doc.cameraValue(.cameraRoll, atDocumentTimeMS: 6400) == 0)
        let jolts = stride(from: 6000, through: 6400, by: 10).map { abs(doc.cameraValue(.cameraX, atDocumentTimeMS: $0) ?? 0) }
        #expect((jolts.max() ?? 0) > 4, "it moves")
        #expect((jolts.max() ?? 0) < 20, "subtly")
    }

    @Test("A move at the end of the video is kept inside it; a picture with no clock takes none")
    func movesStayInside() throws {
        var doc = Self.video()
        let stretchMade = doc.addCameraMove(.drift, atMS: 9000)
        let stretch = try #require(stretchMade)
        #expect(stretch.upperBound <= 10_000)
        var still = PhotonzDocument(canvasSize: CGSize(width: 800, height: 600))
let made5 = still.addCameraMove(.drift, atMS: 0)
        #expect(made5 == nil)
    }

    @Test("set_camera move writes the keys and reads them back")
    func agentMove() throws {
        var (doc, _, _) = AgentVideoTests.edit()
        _ = try doc.agentSetCamera(AgentCameraCall(atMS: 1000, move: .orbit, durationMS: 2000)).get()
        #expect(doc.cameraValue(.cameraSwing, atDocumentTimeMS: 3000) == 20)
        let read = try #require(AgentDocumentRead.camera(of: doc, atMS: 3000))
        #expect(read.swing == 20)
        #expect(read.keyed?.first { $0.value == "swing" }?.keys.map(\.seconds) == [1, 3])
        guard case .failure(let refused) = doc.agentSetCamera(AgentCameraCall(move: .drift)) else {
            Issue.record("a move with no moment was taken"); return
        }
        #expect(refused.message.contains("seconds"))
    }

    // MARK: Motion blur on the camera

    @Test("A whip smears everything by the camera's shutter, never across its middle; a drift does not")
    func cameraSmears() throws {
        var doc = Self.video()
let made6 = doc.addCameraMove(.whipLeft, atMS: 5000)
        #expect(made6 != nil)
let made7 = doc.addCameraMove(.drift, atMS: 0, durationMS: 4000)
        #expect(made7 != nil)
        let fast = try #require(doc.drawn(atTimeMS: 4960).layers.first?.motionSmear)
        #expect(fast.span > 50, "a whip at speed smears: \(fast.span)")
        #expect(fast.span < 1920 / 2, "and never across the jump at its middle")
        let atMiddle = doc.drawn(atTimeMS: 5000).layers.first?.motionSmear
        #expect((atMiddle?.span ?? 0) < 1920 / 2)
        #expect(doc.drawn(atTimeMS: 2000).layers.first?.motionSmear == nil, "a drift is too slow to smear")
        // The shutter shut, nothing smears.
        doc.camera?.shutterAngle = 0
        #expect(doc.drawn(atTimeMS: 4960).layers.first?.motionSmear == nil)
    }
}

extension CameraMovesTests {
    @Test("A whip's diamond on the Camera row is dragged and deleted whole")
    func whipDiamondMovesWhole() throws {
        var doc = Self.video()
        let made = doc.addCameraMove(.whipLeft, atMS: 5000)
        #expect(made != nil)
        #expect(doc.cameraKeyMoments.map(\.ms) == [4875, 4999, 5125], "the jump's two keys are one diamond")
        let landed = doc.moveCameraKeys(atMS: 4999, toMS: 6000)
        #expect(landed == 6000)
        let keys = try #require(doc.camera?.motions?.first { $0.property == .cameraX }?.keyframes.map(\.atMS))
        #expect(keys == [4875, 6000, 6001, 5125].sorted(), "both keys of the jump travelled, a millisecond apart")
        doc.removeCameraKeys(atMS: 6000)
        let after = try #require(doc.camera?.motions?.first { $0.property == .cameraX }?.keyframes.map(\.atMS))
        #expect(after == [4875, 5125])
    }
}
