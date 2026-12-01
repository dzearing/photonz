import Foundation
import PhotonzCore
@testable import PhotonzMedia
import Testing

/// Renders every shipped music preset fitted to 15, 30, 45 and 60 s, the way
/// the app does, so `Scripts/music-presets/measure-fits.py` can measure what a
/// person hears under an edit: its loudness, the jump into its moment, its
/// ending and every join. Off unless PHOTONZ_PRESET_FITS names a folder.
@Suite("Music presets: real fits for measuring", .serialized,
       .enabled(if: ProcessInfo.processInfo.environment["PHOTONZ_PRESET_FITS"] != nil))
struct MusicPresetFitStudyTests {

    struct Written: Encodable {
        let preset: String
        let seconds: Double
        let file: String
        let bpm: Double?
        let cueAt: Double?
        let endAt: Double
        let fadeOut: Double
        let joins: [Double]
        /// The second of the source heard just after each join.
        let joinSources: [Double]
        let source: String
        let bars: [Double]
        let sections: [String]
    }

    @Test func everyPresetAtEveryReelLength() throws {
        let out = URL(fileURLWithPath: ProcessInfo.processInfo.environment["PHOTONZ_PRESET_FITS"] ?? "/tmp")
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let folder = repo.appending(path: "Resources/MusicPresets")
        let library = try JSONDecoder().decode(MusicPresetLibrary.self,
                                               from: Data(contentsOf: folder.appending(path: "presets.json")))
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var written: [Written] = []
        for preset in library.presets {
            for seconds in [15.0, 30.0, 45.0, 60.0] {
                let fit = try #require(preset.fit(seconds: seconds, cueAt: nil), "\(preset.id) at \(seconds)")
                let name = "\(preset.id)-\(Int(seconds)).wav"
                try MusicPresetRender.write(fit, from: folder.appending(path: preset.file), to: out.appending(path: name))
                written.append(Written(preset: preset.id, seconds: seconds, file: name, bpm: preset.bpm, cueAt: fit.cueAt,
                                       endAt: fit.endAt, fadeOut: fit.fadeOut, joins: fit.joins,
                                       joinSources: fit.joins.map { fit.source(at: $0) ?? -1 }, source: preset.file,
                                       bars: fit.bars,
                                       sections: fit.sections.map { "\($0.kind)@\(String(format: "%.2f", $0.at))" }))
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(written).write(to: out.appending(path: "fits.json"))
    }
}
