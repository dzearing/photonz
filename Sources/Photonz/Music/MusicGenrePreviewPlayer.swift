import AVFoundation
import Foundation
import Observation
import PhotonzCore

/// Plays a Genre menu entry's preview in the picker (`MusicGenrePreview`):
/// made by the music model the first time it is asked for, then kept in a
/// small cache so a second listen is instant. One plays at a time; asking
/// for the one playing (or being made) stops it.
@MainActor
@Observable
final class MusicGenrePreviewPlayer {

    static let shared = MusicGenrePreviewPlayer()

    /// The entry being made now, and the one playing.
    private(set) var making: String?
    private(set) var playing: String?
    /// The entry whose preview could not be made, for the row to say so.
    private(set) var failed: String?

    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var task: Task<Void, Never>?

    static var folder: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appending(path: "Library/Caches")
        return caches.appending(path: Bundle.main.bundleIdentifier ?? "Photonz").appending(path: "MusicPreviews")
    }

    func isBusy(_ genre: MusicGenre) -> Bool { making == genre.id || playing == genre.id }

    func toggle(_ genre: MusicGenre) {
        if isBusy(genre) {
            stop()
            return
        }
        stop()
        failed = nil
        let file = Self.folder.appending(path: MusicGenrePreview.fileName(for: genre))
        if FileManager.default.fileExists(atPath: file.path) {
            play(file, genre.id)
            return
        }
        guard let request = MusicGenrePreview.request(for: genre) else { return }
        making = genre.id
        task = Task { [weak self] in
            do {
                let made = try await MusicServer.shared.compose(request) { _ in }
                guard let take = made.takes.first else { throw MusicServer.Failure.said("no take") }
                try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
                try? FileManager.default.removeItem(at: file)
                try FileManager.default.copyItem(at: URL(fileURLWithPath: take.path), to: file)
                Self.trim()
                guard let self, !Task.isCancelled, self.making == genre.id else { return }
                self.making = nil
                self.play(file, genre.id)
            } catch {
                guard let self, self.making == genre.id else { return }
                self.making = nil
                if !Task.isCancelled { self.failed = genre.id }
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        player?.stop()
        player = nil
        making = nil
        playing = nil
    }

    private func play(_ file: URL, _ id: String) {
        guard let p = try? AVAudioPlayer(contentsOf: file) else {
            failed = id
            return
        }
        player = p
        p.play()
        playing = id
        let length = p.duration
        // Back to a play button when it rings out.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(length + 0.1))
            guard let self, self.player === p else { return }
            self.player = nil
            self.playing = nil
        }
    }

    /// Holds the cache to `MusicGenrePreview.mostKept` files.
    private static func trim() {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys) else { return }
        let files = urls.map { url in
            MusicGenrePreview.File(name: url.lastPathComponent,
                                   modified: (try? url.resourceValues(forKeys: Set(keys)))?.contentModificationDate ?? .distantPast)
        }
        for name in MusicGenrePreview.overflow(files) {
            try? FileManager.default.removeItem(at: folder.appending(path: name))
        }
    }
}
