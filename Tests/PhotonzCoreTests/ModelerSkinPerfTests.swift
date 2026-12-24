import Foundation
@testable import PhotonzCore
import Testing

/// Surfaces' speed while a curve point is dragged: every surface made from
/// the curve is solved again, checked and cut into triangles for each frame,
/// at the coarse detail a drag is drawn at. Read against the CPU ruler
/// (`CPUYardstick`), so a busy machine does not turn it red.
/// Budget from 0.7 to 1.3 ms a frame, read on 2026-12-24 compiled optimised.
@Suite("Surface speed", .serialized)
struct ModelerSkinPerfTests {

    private func frame(_ name: String, _ b: ModelerBody, _ path: Int, _ point: Int) throws -> Double {
        var k = 0
        var last = ModelerBody()
        let ms = CPUYardstick.calibratedMS(rounds: 5) {
            k += 1
            var trial = b
            try? trial.movePathPoint(path, point, by: Vec3(0, 0.002 * Double(k), 0))
            _ = trial.skinMeshes(detail: .coarse)
            last = trial
        }
        #expect(last != b, "nothing moved")
        let full = CPUYardstick.calibratedMS(rounds: 3) {
            k += 1
            var trial = b
            try? trial.movePathPoint(path, point, by: Vec3(0, 0.002 * Double(k), 0))
            _ = trial.skinMeshes(detail: .standard)
            _ = trial.skinSeams()
        }
        print("Surface speed: \(name): drag frame \(String(format: "%.1f", ms)) ms, landing \(String(format: "%.1f", full)) ms")
        return ms
    }

    @Test("A dragged curve point: every surface on it again in a frame")
    func drag() throws {
        var (b, c) = try SkinKit.body(SkinKit.fender)
        try b.addSkin(.init(kind: .edges, curves: c))
        guard case .path(let top) = c[0] else { return }
        let fender = try frame("a fender from four edges", b, top, 1)

        var (d, s) = try SkinKit.body(SkinKit.bonnet)
        try d.addSkin(.init(kind: .loft, curves: s))
        guard case .path(let mid) = s[2] else { return }
        let bonnet = try frame("a bonnet through five sections", d, mid, 0)

        var (r, n) = try SkinKit.body(SkinKit.roof)
        try r.addSkin(.init(kind: .network, curves: n))
        guard case .path(let along) = n[5] else { return }
        let roof = try frame("a roof from seven crossing curves", r, along, 4)
        if PerfGate.isOn { for ms in [fender, bonnet, roof] { #expect(ms < 3.5, "\(ms) ms") } }
    }
}
