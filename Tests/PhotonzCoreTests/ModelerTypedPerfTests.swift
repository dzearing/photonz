import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// Typing a size on a model of 24,576 faces
/// (`a-size-you-type-shows-on-the-model-as-you-type-i`): the shape follows
/// every character, but the character itself must cost the main thread next to
/// nothing (a frame is 8 ms at 120 a second), so the model is worked out off
/// it (`typedToWork`). What is worked out must stay quick too: until 2026-12-25
/// the push alone took 18 s, every corner tried against every edge. Read
/// against the CPU ruler (`CPUYardstick`).
@Suite("Typed size speed", .serialized)
struct ModelerTypedPerfTests {

    /// 4,096 blocks of 6 faces, one body, doubled up from one: the kernel
    /// running 4,096 times would take minutes.
    static let body: ModelerBody = {
        var b = ModelerBody()
        try? b.run([.draw(.rectangle(center: Vec3(0, 0, 0), width: 1, height: 1), on: nil), .pushPull(.last, by: 1, newFace: false)])
        for k in 0..<12 {
            var other = b
            let far = 1.5 * Double(1 << (k / 2))
            try? other.transformUnchecked(Set(other.vertices.keys), .move(k % 2 == 0 ? Vec3(far, 0, 0) : Vec3(0, 0, far)))
            b = b.placing(other)
        }
        return b
    }()

    static func ray(_ x: Double, _ z: Double) -> ModelerRay {
        ModelerRay(origin: Vec3(x, 20, z), direction: Vec3(0.01, -1, 0.01).normalized)
    }

    /// `tool` under way on the big model, the pointer a little way off.
    static func start(_ tool: ModelerTool) -> ModelerSession {
        var s = ModelerSession(body: body)
        s.worksTypedAhead = true
        if tool == .rotate { s.pickConnected(ray(0.2, 0.2)) }
        s.setTool(tool)
        let at = CGPoint(x: 9, y: 9)
        func click(_ r: ModelerRay) { s.move(r, at: at); _ = s.press(r, at: at); _ = s.release(r, at: at) }
        click(tool == .bevel ? ray(0, 0.49) : ray(0.2, 0.2))
        if [.protractor, .rotate].contains(tool) { click(ray(0.4, 0.2)) }
        s.move(ray(0.05, 0.05), at: at)
        return s
    }

    @Test("A character typed costs the main thread a sliver of a frame on 24,576 faces, whatever the tool", arguments: [
        ModelerTool.pushPull, .offset, .bevel, .rectangle, .circle, .line, .tape, .protractor, .helix, .move, .rotate, .scale,
    ])
    func aCharacter(_ tool: ModelerTool) throws {
        try #require(Self.body.faces.count == 24_576)
        var s = Self.start(tool)
        try #require(s.draft != nil)
        for ch in "0.25" { _ = s.type(ch) }
        let key = CPUYardstick.calibratedMS {
            for _ in 0..<3 { s.deleteTyped() }
            for ch in ".25" { _ = s.type(ch) }
        } / 6
        #expect(s.typedToWork != nil)
        var worked = s
        let away = CPUYardstick.calibratedMS(rounds: 3) { worked = s.workedTyped() }
        #expect(worked.typedToWork == nil)
        print("[perf] \(tool.rawValue): a character \(key) ms, worked out off the main thread in \(away) ms")
        if PerfGate.isOn {
            #expect(key < 0.5, "a character took \(key) ms of the calibration machine's time")
            // 73 ms for a push, less for the rest (2026-12-25). It was 5
            // seconds: twice the faces must never be four times the wait.
            #expect(away < 400, "the shape took \(away) ms of the calibration machine's time")
        }
    }

    @Test("Cut into triangles for the view, 24,576 faces are quick, every one a surface of its own in order")
    func cutting() {
        var mesh = PrimitiveMesh()
        let spent = CPUYardstick.calibratedMS(rounds: 3) { mesh = Self.body.mesh(detail: .standard) }
        #expect(mesh.surfaceNames == Self.body.faces.keys.sorted().map { "Face\($0)" })
        #expect(mesh.surfaces.allSatisfy { $0.indices.count == 6 })
        print("[perf] 24,576 faces cut in \(spent) ms")
        // About 10 ms; it was 210, each triangle's surface looked for by name
        // through all of them.
        if PerfGate.isOn { #expect(spent < 80, "the cut took \(spent) ms of the calibration machine's time") }
    }
}
