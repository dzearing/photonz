import Foundation
import PhotonzCore
@testable import PhotonzMedia
import Testing

/// How well Photonz hears real music (the beats task, 2026-12-01): songs
/// built out of the Apple Loops on this Mac, in eleven genres and tempos from
/// 80 to 140, two of them changing tempo half way and every one with a quiet
/// intro and a breakdown with no drums.
///
/// The answers are exact rather than marked by ear: each loop's tempo and
/// beat count are written in its own file (the CAF `uuid` chunk), every loop
/// starts on its first beat, and the arrangement says where each section
/// starts. One of the songs is the music the 26 November agent reel laid.
///
/// Runs where the loops are installed (GarageBand's or Logic's), which is
/// every Mac this loop runs on; a machine without them has nothing to build
/// the songs from.
private let appleLoopsInstalled = FileManager.default.fileExists(atPath: "/Library/Audio/Apple Loops/Apple/02 Electro House")

@Suite("Music: the Apple Loops bench", .enabled(if: appleLoopsInstalled))
struct MusicBeatsBenchTests {

    static let folder = "/Library/Audio/Apple Loops/Apple"
    static let rate = MusicListener.sampleRate

    struct Loop {
        let path: String
        let category: String
        let beats: Int
        let bpm: Double
    }

    /// A loop's category, beat count and tempo, read from its own file.
    static func loop(at path: String) -> Loop? {
        guard let data = FileManager.default.contents(atPath: path), data.count > 8 else { return nil }
        let bytes = [UInt8](data)
        func int64(_ at: Int) -> Int64 { (0..<8).reduce(Int64(0)) { $0 << 8 | Int64(bytes[at + $1]) } }
        var index = 8, meta: [String: String] = [:], frames: Int64?, rate = 44_100.0
        while index + 12 <= bytes.count {
            let kind = String(decoding: bytes[index..<(index + 4)], as: UTF8.self)
            let size = Int(int64(index + 4))
            let body = index + 12
            guard size >= 0, body + size <= bytes.count else { break }
            if kind == "desc" { rate = Double(bitPattern: UInt64(bitPattern: int64(body))) }
            if kind == "pakt" { frames = int64(body + 8) }
            if kind == "uuid", size > 20 {
                let words = bytes[(body + 20)..<(body + size)].split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
                for k in stride(from: 0, to: words.count - 1, by: 2) { meta[words[k]] = words[k + 1] }
            }
            index = body + size
        }
        guard let beats = meta["beat count"].flatMap(Int.init), let frames, frames > 0 else { return nil }
        return Loop(path: path, category: meta["category"] ?? "", beats: beats, bpm: Double(beats) * 60 / (Double(frames) / rate))
    }

    static let catalogue: [String: [Loop]] = {
        var out: [String: [Loop]] = [:]
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        for name in names.sorted() {
            let files = ((try? FileManager.default.contentsOfDirectory(atPath: folder + "/" + name)) ?? []).sorted()
            out[name] = files.filter { $0.hasSuffix(".caf") }.compactMap { loop(at: folder + "/" + name + "/" + $0) }
        }
        return out
    }()

    static let melodic = ["Keyboards", "Guitars", "Mixed", "Strings", "Horn/Wind", "Mallets", "Texture/Atmosphere"]

    static func loops(_ folder: String, _ bpm: Double, _ category: String) -> [Loop] {
        if category.contains(":") {
            let parts = category.split(separator: ":")
            return loops(String(parts[0]), bpm, String(parts[1]))
        }
        let pool = (catalogue[folder] ?? []).filter { abs($0.bpm - bpm) < 0.6 && $0.beats % 4 == 0 }
        if category == "M" { return melodic.flatMap { c in pool.filter { $0.category == c } } }
        if category == "M2" { return Array(melodic.flatMap { c in pool.filter { $0.category == c } }.dropFirst()) }
        return pool.filter { $0.category == category }
    }

    struct Part {
        let folder: String
        let bpm: Double
        let sections: [(bars: Int, layers: [(String, Float)])]
    }

    struct Song: Sendable {
        let name: String
        let samples: [Float]
        let beats: [Double]
        let downbeats: [Double]
        let changes: [Double]
    }

    static func samples(_ path: String) async -> [Float] { await MusicListener.samples(url: URL(fileURLWithPath: path)) ?? [] }

    static func build(_ name: String, _ parts: [Part]) async -> Song {
        var mix: [Float] = []
        var beats: [Double] = [], downbeats: [Double] = [], changes: [Double] = []
        var t = 0.0
        var cache: [String: [Float]] = [:]
        for part in parts {
            let bar = 4 * 60 / part.bpm
            for (si, section) in part.sections.enumerated() {
                if t > 0 { changes.append(t) }
                let end = t + Double(section.bars) * bar
                let stop = Int((end * rate).rounded())
                if mix.count < stop { mix += [Float](repeating: 0, count: stop - mix.count) }
                for (category, gain) in section.layers {
                    let choices = loops(part.folder, part.bpm, category)
                    guard !choices.isEmpty else { continue }
                    let loop = choices[(si * 7 + name.count) % choices.count]
                    if cache[loop.path] == nil { cache[loop.path] = await samples(loop.path) }
                    let sound = cache[loop.path] ?? []
                    var b = 0
                    while b < section.bars {
                        let at = Int(((t + Double(b) * bar) * rate).rounded())
                        for i in 0..<sound.count where at + i < stop { mix[at + i] += sound[i] * gain }
                        b += max(1, loop.beats / 4)
                    }
                }
                var k = 0.0
                while t + k * 60 / part.bpm < end - 1e-6 {
                    let beat = t + k * 60 / part.bpm
                    beats.append(beat)
                    if Int(k) % 4 == 0 { downbeats.append(beat) }
                    k += 1
                }
                t = end
            }
        }
        let peak = max(1e-6, mix.map(abs).max() ?? 1)
        return Song(name: name, samples: mix.map { $0 / peak * 0.9 }, beats: beats, downbeats: downbeats, changes: changes)
    }

    /// Eight bars of quiet intro, a build, a drop, a breakdown with no drums,
    /// a second drop and drums alone to finish.
    static func arranged(_ folder: String, _ bpm: Double, drums: String = "Drums") -> Part {
        Part(folder: folder, bpm: bpm, sections: [
            (8, [("M", 0.3)]),
            (8, [("M", 0.6), ("Bass", 0.6), (drums, 0.45)]),
            (16, [("M", 0.9), ("M2", 0.6), ("Bass", 0.9), (drums, 1.0)]),
            (8, [("M2", 0.4)]),
            (8, [("M", 0.9), ("M2", 0.6), ("Bass", 0.9), (drums, 1.0)]),
            (4, [(drums, 0.6)]),
        ])
    }

    static func half(_ folder: String, _ bpm: Double) -> Part {
        Part(folder: folder, bpm: bpm, sections: [(8, [("M", 0.5), ("Bass", 0.6), ("Drums", 0.8)]),
                                                  (8, [("M", 0.8), ("M2", 0.6), ("Bass", 0.9), ("Drums", 1.0)])])
    }

    /// The music the agent laid under the 26 November reel: Mega Anthem
    /// Synth 2 at 0, 7.5 and 15 s, Four Four Beat at 7.5, 11.25 and 15 s.
    static func reelOf26November() async -> Song {
        let synth = await samples(folder + "/02 Electro House/Mega Anthem Synth 2.caf")
        let beat = await samples(folder + "/02 Electro House/Four Four Beat.caf")
        var mix = [Float](repeating: 0, count: Int(22.5 * rate))
        for at in [0.0, 7.5, 15] { let o = Int(at * rate); for i in 0..<synth.count where o + i < mix.count { mix[o + i] += synth[i] } }
        for at in [7.5, 11.25, 15] { let o = Int(at * rate); for i in 0..<beat.count where o + i < mix.count { mix[o + i] += beat[i] } }
        let p = 60 / 128.0
        return Song(name: "26 Nov reel loops (Electro House 128)", samples: mix,
                    beats: stride(from: 0, to: 22.5 - 1e-6, by: p).map { $0 },
                    downbeats: stride(from: 0, to: 22.5 - 1e-6, by: p * 4).map { $0 }, changes: [7.5])
    }

    static func songs() async -> [Song] {
        var out = [await reelOf26November()]
        out.append(await build("Electro House 128", [arranged("02 Electro House", 128)]))
        out.append(await build("Dubstep 140", [arranged("03 Dubstep", 140)]))
        out.append(await build("Hip Hop 80", [arranged("01 Hip Hop", 80)]))
        out.append(await build("Chillwave 100", [arranged("07 Chillwave", 100)]))
        out.append(await build("Chillwave 90", [arranged("07 Chillwave", 90)]))
        out.append(await build("Modern RnB 120", [arranged("04 Modern RnB", 120)]))
        out.append(await build("Indie Disco 120", [arranged("08 Indie Disco", 120, drums: "09 Disco Funk:Drums")]))
        out.append(await build("Disco Funk 116", [arranged("09 Disco Funk", 116)]))
        out.append(await build("Blues Garage 110 with breaks", [Part(folder: "11 Blues Garage", bpm: 110, sections: [
            (8, [("Guitars", 0.35)]),
            (8, [("Guitars", 0.7), ("Bass", 0.7), ("10 Vintage Breaks:Drums", 0.6)]),
            (16, [("Guitars", 0.9), ("Bass", 0.9), ("10 Vintage Breaks:Drums", 1.0)]),
            (4, [("Guitars", 0.5)]),
        ])]))
        out.append(await build("Tempo change: Chillwave 100 into Electro House 128",
                               [half("07 Chillwave", 100), half("02 Electro House", 128)]))
        out.append(await build("Tempo change: Hip Hop 90 into Dubstep 140",
                               [half("01 Hip Hop", 90), half("03 Dubstep", 140)]))
        return out
    }

    struct Row: Sendable {
        let name: String
        let bpm: Double
        let beats: Double
        let extraBeats: Int
        let bars: Double
        let changesFound: Int
        let changes: Int
        let changesSaid: Int
        let wrongChanges: Int
    }

    static func row(_ song: Song) -> Row {
        let analysis = MusicListener.analyse(samples: song.samples)
        let found = analysis.beatsMS.map { Double($0) / 1000 }, bars = analysis.barsMS.map { Double($0) / 1000 }
        let hits = song.beats.filter { b in found.contains { abs($0 - b) <= 0.02 } }.count
        let extra = found.filter { f in !song.beats.contains { abs($0 - f) <= 0.02 } }.count
        let barHits = song.downbeats.filter { b in bars.contains { abs($0 - b) <= 0.02 } }.count
        let starts = analysis.sections.dropFirst().compactMap { bars.indices.contains($0.startBar) ? bars[$0.startBar] : nil }
        let bar = 4 * 60 / (analysis.bpm ?? 120)
        let found2 = song.changes.filter { c in starts.contains { abs($0 - c) <= bar * 1.01 } }.count
        let right = starts.filter { s in song.changes.contains { abs($0 - s) <= bar * 1.01 } }.count
        return Row(name: song.name, bpm: analysis.bpm ?? 0, beats: Double(hits) / Double(song.beats.count),
                   extraBeats: extra, bars: Double(barHits) / Double(song.downbeats.count),
                   changesFound: found2, changes: song.changes.count, changesSaid: starts.count, wrongChanges: starts.count - right)
    }

    @Test("Beats within 20 ms and bars right on at least 90 percent, on at least ten of the twelve songs")
    func bench() async {
        let songs = await Self.songs()
        let rows = await withTaskGroup(of: Row.self) { group in
            for song in songs { group.addTask { Self.row(song) } }
            var out: [Row] = []
            for await row in group { out.append(row) }
            return out.sorted { a, b in
                (songs.firstIndex { $0.name == a.name } ?? 0) < (songs.firstIndex { $0.name == b.name } ?? 0)
            }
        }
        var table = "| Song | Tempo heard | Beats within 20 ms | Extra beats | Bars right | Section changes found | Changes said that are not |\n|---|---|---|---|---|---|---|\n"
        for row in rows {
            table += String(format: "| %@ | %.1f | %.0f%% | %d | %.0f%% | %d of %d | %d of %d |\n", row.name, row.bpm,
                            row.beats * 100, row.extraBeats, row.bars * 100, row.changesFound, row.changes,
                            row.wrongChanges, row.changesSaid)
        }
        print(table)
        if let out = ProcessInfo.processInfo.environment["PHOTONZ_BEATS_TABLE"] {
            try? table.write(toFile: out, atomically: true, encoding: .utf8)
        }
        #expect(rows.count == 12)
        let good = rows.filter { $0.beats >= 0.9 && $0.bars >= 0.9 }
        #expect(good.count >= 10, "\(table)")
        let changes = rows.reduce(0) { $0 + $1.changes }, found = rows.reduce(0) { $0 + $1.changesFound }
        #expect(Double(found) >= Double(changes) * 0.8, "\(found) of \(changes) section changes")
        #expect(rows.reduce(0) { $0 + $1.wrongChanges } <= 2)
    }
}
