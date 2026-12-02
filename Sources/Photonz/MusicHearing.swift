import Foundation
import PhotonzCore
import PhotonzMedia

/// What Photonz heard in each piece of music: tempo, beats, bars, sections
/// and energy (the beats task, 2026-12-01; `MusicAnalysis`).
///
/// Kept beside the sound the way its waveform is, never in the document. A
/// song is heard once: the answer is written to the caches folder against the
/// file's own stamp (its size, its date and which file it is), so opening the
/// edit again, or laying the same song in another, reads a few kilobytes
/// instead of hearing it again. In memory only the most recent are held, and
/// what goes out of that list is let go.
@MainActor
final class MusicHearing {
    static let shared = MusicHearing()

    /// How many analyses are held in memory at once, a few kilobytes each.
    static let keptInMemory = 32

    private var heard: [UUID: MusicAnalysis] = [:]
    private var order: [UUID] = []
    private var hearing: [UUID: Task<MusicAnalysis?, Never>] = [:]

    static let folder: URL? = {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        else { return nil }
        let bundle = Bundle.main.bundleIdentifier ?? "com.dzearing.photonz"
        return caches.appendingPathComponent(bundle, isDirectory: true)
            .appendingPathComponent("Music heard", isDirectory: true)
    }()

    /// Where the analysis of the file at `url` is kept, as it is on disk now.
    static func keptURL(for url: URL) -> URL? {
        guard let stamp = MediaFileStamp.of(url) else { return nil }
        return folder?.appendingPathComponent(
            "\(stamp.bytes)-\(stamp.modifiedNS)-\(stamp.fileID)-v\(MusicAnalysis.currentVersion).json")
    }

    /// What was heard in this sound, if it has been.
    func known(_ id: UUID) -> MusicAnalysis? { heard[id] }

    /// What is heard in this sound: from memory, from the caches folder, or
    /// heard now off the main thread. Nil where the file has no sound.
    func analysis(for ref: SoundRef) async -> MusicAnalysis? {
        if let known = heard[ref.id] { return known }
        if let running = hearing[ref.id] { return await running.value }
        guard let url = SoundLibrary.shared.url(for: ref) else { return nil }
        let task = Task<MusicAnalysis?, Never> {
            let kept = Self.keptURL(for: url)
            if let kept, let data = try? Data(contentsOf: kept),
               let analysis = try? JSONDecoder().decode(MusicAnalysis.self, from: data),
               analysis.version == MusicAnalysis.currentVersion {
                return analysis
            }
            guard let analysis = await MusicListener.analyse(url: url) else { return nil }
            if let kept, let folder = Self.folder {
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try? JSONEncoder().encode(analysis).write(to: kept, options: .atomic)
            }
            return analysis
        }
        hearing[ref.id] = task
        let analysis = await task.value
        hearing[ref.id] = nil
        if let analysis { remember(analysis, for: ref.id) }
        return analysis
    }

    /// Everything heard in the music of a document: each sound that is only
    /// sound, heard where it has not been yet.
    func analyses(for document: PhotonzDocument) async -> [UUID: MusicAnalysis] {
        var refs: [UUID: SoundRef] = [:]
        for layer in document.allLayers where layer.isSoundOnly {
            if let ref = layer.sound { refs[ref.id] = ref }
        }
        var out: [UUID: MusicAnalysis] = [:]
        for (id, ref) in refs {
            if let analysis = await analysis(for: ref) { out[id] = analysis }
        }
        return out
    }

    private func remember(_ analysis: MusicAnalysis, for id: UUID) {
        heard[id] = analysis
        order.removeAll { $0 == id }
        order.append(id)
        while order.count > Self.keptInMemory {
            heard[order.removeFirst()] = nil
        }
    }
}
