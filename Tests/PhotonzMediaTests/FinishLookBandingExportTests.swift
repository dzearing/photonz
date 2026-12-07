import AVFoundation
import CoreGraphics
import Foundation
import PhotonzCore
@testable import PhotonzMedia
import PhotonzRender
import Testing

/// **A look's grain still breaks up a dark gradient once it is a movie**
/// (task `a-finish-pass-for-the-whole-edit-one-look-with-g`): every look is
/// put over Midnight's dark ramp and written to a real 1080p MP4 at the
/// Export sheet's High quality twice, once with the look's grain switched
/// off and once as the look comes, and the bands are measured the way
/// `GrainBandingExportTests` measures them: the tallest run of one blue value
/// down forty columns, the middle frame of the file.
///
/// A look's grade, bloom and vignette all move the ramp, so the plain file
/// to beat is the same look with its grain off, not the bare ramp. The bar
/// is the one grain itself is held to: a quarter off the bands at least, so
/// the grain has not been turned to mush by the encoder.
@Suite("A look's grain survives the exported movie", .serialized)
struct FinishLookBandingExportTests {

    static let folder = TestTone.scratch()
    static let lengthMS = 400

    static func ramp(_ look: FinishLook, grain: Bool) -> PhotonzDocument {
        var document = GrainBandingExportTests.backdrop(grain: false)
        document.durationMS = lengthMS
        document.updateLayer(id: document.layers[0].id) { $0.time = LayerTime(inMS: 0, outMS: lengthMS, sourceInMS: 0) }
        let id = document.addLook(look)
        if !grain, let id {
            document.updateLayer(id: id) { layer in
                for index in layer.style.effects.indices where layer.style.effects[index].kind == .grain {
                    layer.style.effects[index].isOn = false
                }
            }
        }
        return document
    }

    @Test("Under every look, the look's grain takes a quarter or more off the bands at 1080p H.264 High")
    func everyLookKeepsItsGrain() async throws {
        var lines: [String] = []
        var failing: [String] = []
        for look in FinishLook.allCases {
            var heights: [Bool: Int] = [:]
            for grain in [false, true] {
                let drawing = Self.ramp(look, grain: grain)
                let plan = DocumentVideoExport.plan(durationMS: Self.lengthMS, canvasSize: GrainBandingExportTests.canvas,
                                                    format: .mp4, quality: .high, size: .p1080)
                let out = Self.folder.appendingPathComponent("look-\(look.rawValue)-\(grain ? "grain" : "plain").mp4")
                try await DocumentMovieWriter.write(plan: plan, mix: [], soundURLs: [:], to: out) { ms in
                    DocumentRenderer().render(drawing.drawn(atTimeMS: ms), store: ImageStore())
                }
                heights[grain] = try await GrainBandingExportTests.typicalBandHeight(
                    of: out, durationMS: Self.lengthMS, fps: plan.fps).median
            }
            let plain = heights[false] ?? 0, grainy = heights[true] ?? 0
            lines.append("\(look.title): \(plain) rows without its grain, \(grainy) with")
            if grainy * 4 > plain * 3 { failing.append(look.title) }
        }
        print("[banding] 1080p MP4 High, Midnight's ramp under each look, tallest run of one blue value:\n  "
              + lines.joined(separator: "\n  "))
        #expect(failing.isEmpty, "bands survived the grain under \(failing)")
    }
}
