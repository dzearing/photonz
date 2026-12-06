import Foundation

/// A short take of a Genre menu entry to hear in the picker before choosing
/// it (the music-and-sound-in-depth task, acceptance 5: "with a short
/// preview to hear before choosing"). Made by the music model on this Mac the
/// first time a person asks for it, from the entry's own words, and kept in a
/// small cache: nothing is stored with the app.
public enum MusicGenrePreview {
    /// Long enough to hear what an entry is, short enough to make in seconds.
    public static let seconds = 10.0
    /// How many previews the cache keeps, newest first (about 1.8 MB each).
    public static let mostKept = 16

    /// What the music model is asked for: one take of the entry's words at
    /// its tempo, no peak and no stems.
    public static func request(for genre: MusicGenre) -> MusicRequest? {
        MusicRequest(prompt: genre.words, seconds: seconds, bpm: genre.bpm, peak: nil, takes: 1, seed: 1, stems: false)
    }

    /// The cached file's name: the entry and a hash of its words, so new
    /// words for an entry make a new preview.
    public static func fileName(for genre: MusicGenre) -> String {
        var h: UInt64 = 14_695_981_039_346_656_037
        for b in genre.words.utf8 {
            h ^= UInt64(b)
            h = h &* 1_099_511_628_211
        }
        return "preview-\(genre.id)-\(String(h, radix: 16)).wav"
    }

    public struct File: Sendable, Equatable {
        public let name: String
        public let modified: Date
        public init(name: String, modified: Date) {
            self.name = name
            self.modified = modified
        }
    }

    /// The previews past `mostKept`, oldest first: what the cache lets go.
    /// Anything not a preview is left alone.
    public static func overflow(_ files: [File]) -> [String] {
        let previews = files.filter { $0.name.hasPrefix("preview-") && $0.name.hasSuffix(".wav") }
            .sorted { $0.modified > $1.modified }
        return previews.dropFirst(mostKept).map(\.name)
    }
}
