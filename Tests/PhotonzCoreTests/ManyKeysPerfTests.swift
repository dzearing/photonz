import Foundation
@testable import PhotonzCore
import Testing

/// Writing a long run of keys, each with its own curve, in one call: a motion
/// worked out frame by frame (a spring, a flight along a path) laid on one
/// value. Until 2026-12-18 every key re-sorted every key of the motion once
/// for each stretch it has, so 900 keys on one value took over a minute in
/// the app. Read against the CPU ruler (`CPUYardstick`).
@Suite("Many keys speed", .serialized)
struct ManyKeysPerfTests {

    @Test("300 keys with a curve each land on one value in under 400 ms, every stretch on its own curve")
    func manyKeys() throws {
        let part = UUID()
        let curves: [EasingCurve] = [.linear, .easeIn, .easeOut, .easeInOut]
        var keys: [(atMS: Int, value: Double, curve: EasingCurve?)] = []
        for index in 0..<300 { keys.append((atMS: index * 33, value: Double((index * 37) % 101), curve: curves[index % 4])) }
        var made = ModeledSolid(body: ModelRef(fileExtension: "pzsolid"))
        let ms = CPUYardstick.calibratedMS(rounds: 3) {
            made = ModeledSolid(body: ModelRef(fileExtension: "pzsolid"))
            made.settingPartKeys(part, .moveX, keys)
        }
        let motion = try #require(made.partMotion(part, .moveX))
        #expect(motion.keyframes.count == 300)
        for index in 0..<299 { #expect(motion.stretchCurve(index) == curves[index % 4], "stretch \(index)") }
        print("Many keys speed: 300 keys on one value \(String(format: "%.0f", ms)) ms")
        if PerfGate.isOn { #expect(ms < 400, "300 keys \(ms) ms") }
    }

    /// A light carried a frame at a time through a 30 s film: 900 keys on each
    /// of its place, size, turn and opacity.
    private static func film() -> (PhotonzDocument, light: UUID) {
        var light = Layer(name: "Light", content: .annotation(AnnotationContent(shape: .ellipse)),
                          frame: CGRect(x: 100, y: 100, width: 40, height: 40))
        light.motions = [MotionProperty.position, .scale, .rotation, .opacity].map { property in
            func value(_ i: Int) -> MotionValue {
                property == .position ? .point(CGPoint(x: Double(i % 90), y: Double(i % 50))) : .number(Double(20 + i % 60))
            }
            return LayerMotion(property: property, from: value(0), to: value(899),
                               timing: MotionTiming(startMS: 0, durationMS: 899 * 33), curve: .linear, repeats: .once)
                .rebuilt(from: (0..<900).map { MotionStop(atMS: $0 * 33, value: value($0), ease: .linear) })
        }
        light.time = LayerTime(inMS: 0, outMS: 30_000)
        var document = PhotonzDocument(canvasSize: CGSize(width: 1280, height: 720), layers: [light])
        document.durationMS = 30_000
        return (document, light.id)
    }

    /// What one key costs beyond the drawing: the key itself, then everything
    /// the timeline asks of the layer to draw it again. Before 2026-12-21 the
    /// timeline sorted every key of the layer once for each diamond and each
    /// segment, and this read over six seconds.
    @Test("One key on a layer with 3,600, and everything its lanes ask to draw it, in under 60 ms")
    func oneKeyOnThousands() throws {
        let (document, light) = Self.film()
        let position = try #require(document.layer(id: light)?.motions?.first)
        var drawn = 0
        var most = 0
        let ms = CPUYardstick.calibratedMS(rounds: 3) {
            var edited = document
            edited.updateLayer(id: light) { layer in
                layer.motions?[0] = position.settingKey(atMS: 4_013, value: .point(CGPoint(x: 9, y: 9)))
                    .sayingRuns([(4_013, .easeInOut)])
            }
            for lane in edited.keyLanes(layerID: light) {
                let crowd = KeyCrowd(points: lane.keys.map { CGPoint(x: Double($0.documentMS) / 30, y: 9) }, across: 0...1000)
                drawn = crowd.drawn.count
                most = max(most, drawn)
                _ = edited.stretchCurves(layerID: light, motionID: lane.motionID)
            }
            _ = edited.clipKeyMarks(layerID: light).map(\.ease)
        }
        #expect(drawn > KeyCrowd.liveLimit)
        #expect(most <= 1_002, "\(most) keys drawn on a lane 1000 points wide")
        print("Many keys speed: one key on 3,600 \(String(format: "%.0f", ms)) ms")
        if PerfGate.isOn { #expect(ms < 60, "one key \(ms) ms") }
    }

    /// The Camera row of a flight worked out a frame at a time, 900 keys on
    /// each of three values: until 2026-12-21 every diamond read every key of
    /// the row to say how it eases.
    @Test("A camera with 2,700 keys says its diamonds in under 30 ms")
    func cameraOfThousands() {
        var document = PhotonzDocument(canvasSize: CGSize(width: 1280, height: 720))
        document.durationMS = 30_000
        var camera = SceneCamera()
        camera.motions = [MotionProperty.cameraX, .cameraY, .cameraDepth].map { property in
            LayerMotion(property: property, from: .number(0), to: .number(9),
                        timing: MotionTiming(startMS: 0, durationMS: 899 * 33), curve: .linear, repeats: .once)
                .rebuilt(from: (0..<900).map { MotionStop(atMS: $0 * 33, value: .number(Double($0 % 50)), ease: .linear) })
        }
        document.camera = camera
        var moments: [CameraKeyMoment] = []
        let ms = CPUYardstick.calibratedMS(rounds: 3) { moments = document.cameraKeyMoments }
        #expect(moments.count == 900)
        #expect(moments.allSatisfy { $0.ease == .linear })
        print("Many keys speed: 2,700 camera keys \(String(format: "%.0f", ms)) ms")
        if PerfGate.isOn { #expect(ms < 30, "camera row \(ms) ms") }
    }
}
