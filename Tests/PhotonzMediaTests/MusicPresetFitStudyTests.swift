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
        // PHOTONZ_PRESET_FIT_ASKS="epic:45:34,fun:30:16.28" adds fits to a real
        // edit's length with the moment on its reveal (a preset under an ad).
        let asks: [(id: String, seconds: Double, cue: Double?)] =
            (ProcessInfo.processInfo.environment["PHOTONZ_PRESET_FIT_ASKS"] ?? "").split(separator: ",").compactMap {
                let f = $0.split(separator: ":").map(String.init)
                guard f.count >= 2, let s = Double(f[1]) else { return nil }
                return (f[0], s, f.count > 2 ? Double(f[2]) : nil)
            }
        for preset in library.presets {
            let mine = asks.filter { $0.id == preset.id }.map { ($0.seconds, $0.cue) }
            for (seconds, cue) in [(15.0, nil), (30.0, nil), (45.0, nil), (60.0, nil)] + mine {
                let fit = try #require(preset.fit(seconds: seconds, cueAt: cue), "\(preset.id) at \(seconds)")
                let name = cue.map { "\(preset.id)-\(Int(seconds))-cue\(String(format: "%.2f", $0)).wav" }
                    ?? "\(preset.id)-\(Int(seconds)).wav"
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
