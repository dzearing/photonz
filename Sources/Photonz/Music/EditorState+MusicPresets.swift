import Foundation
import PhotonzCore
import PhotonzMedia

/// The ready made music Photonz ships (`Resources/MusicPresets`, made by
/// `Scripts/music-presets/climb.py`): read once, from the app's resources.
enum MusicPresets {

    /// Where the presets' audio and manifest live in the app.
    static var folder: URL? {
        if let override = ProcessInfo.processInfo.environment["PHOTONZ_MUSIC_PRESETS"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        return Bundle.main.resourceURL?.appending(path: "MusicPresets")
    }

    @MainActor static let library: MusicPresetLibrary = {
        guard let folder, let data = try? Data(contentsOf: folder.appending(path: "presets.json")),
              let library = try? JSONDecoder().decode(MusicPresetLibrary.self, from: data) else {
            return MusicPresetLibrary(presets: [])
        }
        // Only presets whose audio is really there.
        return MusicPresetLibrary(made: library.made, model: library.model, presets: library.presets.filter {
            FileManager.default.fileExists(atPath: folder.appending(path: $0.file).path)
        })
    }()

    static func audio(of preset: MusicPreset) -> URL? { folder?.appending(path: preset.file) }

    /// The preset arranged to `seconds` with its moment at `cueAt`, written to
    /// the takes folder (off the main thread). The same fit is written once.
    @MainActor
    static func render(_ preset: MusicPreset, seconds: Double, cueAt: Double?) async -> (URL, MusicPresetFit)? {
        guard let fit = preset.fit(seconds: seconds, cueAt: cueAt), let source = audio(of: preset) else { return nil }
        let folder = MusicServer.takesFolder
        let cue = fit.cueAt.map { String(format: "-cue%.2f", $0) } ?? ""
        let out = folder.appending(path: "preset-\(preset.id)-\(String(format: "%.3f", seconds))\(cue).wav")
        if FileManager.default.fileExists(atPath: out.path) { return (out, fit) }
        let written: Bool = await Task.detached(priority: .userInitiated) {
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try MusicPresetRender.write(fit, from: source, to: out)
                return true
            } catch {
                return false
            }
        }.value
        return written ? (out, fit) : nil
    }

    /// What a preset's Listen plays: a short fit, a few seconds of each part.
    static let auditionSeconds = 15.0
}

extension EditorState {

    /// The presets the Music shelf offers: in a video where Make Music is on.
    var musicPresetShelf: [VideoCatalogMusicPreset] {
        guard canMakeMusic else { return [] }
        return MusicPresets.library.presets.map { VideoCatalogMusicPreset(id: $0.id, name: $0.name, bpm: $0.bpm) }
    }

    /// Puts `preset` under the edit, arranged to `seconds` (the edit's, or
    /// its In to Out range, when nil) with its biggest moment at `peakSeconds`
    /// from where the music starts (nil: a Drop marker, else the end card,
    /// else where it falls in the preset), as one clip on one sound track in
    /// place of the music there now, one undo step. Answers the clip and the fit.
    @discardableResult
    func placeMusicPreset(_ preset: MusicPreset, seconds: Double? = nil,
                          peakSeconds: Double? = nil) async -> (clip: UUID, fit: MusicPresetFit)? {
        guard documentHasTime, document != nil else { return nil }
        let length = seconds ?? max(AgentMusicPresetCall.shortestSeconds, musicDefaultSeconds)
        let cue = preset.cueBar == nil ? nil : (peakSeconds ?? musicAutoPeakSeconds(seconds: length))
        guard let (file, fit) = await MusicPresets.render(preset, seconds: length, cueAt: cue),
              let document else { return nil }
        let start = musicStartMS
        var landed: UUID?
        await asOneUndoStepAwaiting {
            var track: UUID?
            if let old = music.placedClip, document.layer(id: old) != nil {
                track = document.trackID(ofClip: old)
                perform { $0.removeLayers(ids: [old]) }
            }
            let span = start..<max(start + 1, start + Int((length * 1000).rounded()))
            if track == nil { track = self.document?.agentSoundTrack(for: span) }
            landed = await placeTimelineFile(file, atMS: start, onTrack: track, named: "Music, \(preset.name)")
        }
        guard let landed else { return nil }
        MusicServer.keep(file.path)
        music.placedPreset(preset.id, as: landed)
        selectedTrackIDs = self.document?.trackID(ofClip: landed).map { [$0] } ?? []
        return (landed, fit)
    }

    /// The preset under the edit now, nil when none is (an undo takes it away).
    var placedMusicPreset: String? {
        guard let clip = music.placedClip, document?.layer(id: clip) != nil else { return nil }
        return music.placedPresetID
    }
}
