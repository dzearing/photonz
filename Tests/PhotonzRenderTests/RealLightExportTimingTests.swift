import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// Times a saved document's frames the way a video export draws them
/// (`DocumentFrames`: a renderer that finishes real light, drawn at the
/// export's size), stage by stage. Off unless `PHOTONZ_LIGHT_DOC` names a
/// `.photonz` package; `PHOTONZ_LIGHT_AT` lists the seconds (default 2,8,14,20,26),
/// `PHOTONZ_LIGHT_HEIGHT` the export's height (default 720) and
/// `PHOTONZ_LIGHT_DUMP` a folder for the frames; `PHOTONZ_LIGHT_DRAFT=1`
/// draws them as a draft export does, with the canvas's look.
///
///   PHOTONZ_LIGHT_DOC=/tmp/lamp/lamplighter.photonz Scripts/test.sh --filter RealLightExportTimingTests
@Suite("Real light, an export's frames timed", .serialized,
       .enabled(if: ProcessInfo.processInfo.environment["PHOTONZ_LIGHT_DOC"] != nil))
struct RealLightExportTimingTests {

    @Test func framesOfASavedDocument() throws {
        let env = ProcessInfo.processInfo.environment
        let url = URL(fileURLWithPath: env["PHOTONZ_LIGHT_DOC"] ?? "")
        let store = ImageStore()
        let document = try PackageIO.read(from: url, into: store)
        let seconds = (env["PHOTONZ_LIGHT_AT"] ?? "2,8,14,20,26").split(separator: ",").compactMap { Double($0) }
        let height = Double(env["PHOTONZ_LIGHT_HEIGHT"] ?? "720") ?? 720
        let scale = height / document.canvasSize.height
        let renderer = DocumentRenderer()
        renderer.finishesRealLight = env["PHOTONZ_LIGHT_DRAFT"] != "1"
        var totals: [String: Double] = [:]
        for s in seconds {
            let started = CFAbsoluteTimeGetCurrent()
            let shown = document.drawn(atTimeMS: Int(s * 1000))
            let image = try #require(renderer.render(shown, store: store, scale: scale))
            let wall = (CFAbsoluteTimeGetCurrent() - started) * 1000
            let stages = renderer.finishesRealLight ? RealLightMemo.shared.lastFinishedStagesMS : [:]
            for (k, v) in stages { totals[k, default: 0] += v }
            totals["frame", default: 0] += wall
            let line = stages.sorted { $0.key < $1.key }.map { String(format: "%@ %.0f", $0.key, $0.value) }
            print(String(format: "[export-timing] %.2fs %dx%d frame %.0f ms | ", s, image.width, image.height, wall)
                  + line.joined(separator: " · "))
            if let dump = env["PHOTONZ_LIGHT_DUMP"] {
                LightTransportDumpTests.write(image, (dump as NSString).lastPathComponent == "" ? "f.png"
                                              : "export-\(String(format: "%05.2f", s)).png")
            }
        }
        let n = Double(max(seconds.count, 1))
        let mean = totals.sorted { $0.key < $1.key }.map { String(format: "%@ %.0f", $0.key, $0.value / n) }
        print("[export-timing] mean per frame (ms): " + mean.joined(separator: " · "))
    }
}
