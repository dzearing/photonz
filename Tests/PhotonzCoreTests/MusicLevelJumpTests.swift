import CoreGraphics
import Foundation
import PhotonzCore
import Testing

/// The music turned up all at once: a hit faked with the fader.
///
/// The user, 2026-12-04, on the Photonz reel take 1: "The music was good but
/// there were places where i felt like the volume cranked up too abruptly."
/// The generated take was nearly flat at the reveal (3 LU of jump); the edit
/// made its hit by pulling the music's level down 7 dB for a second and
/// slamming it back 9.5 dB in 30 ms (the reel's fix1.mjs). `watch_video` read
/// that as a hit landing, so the agent had every reason to do it. These tests
/// pin the check that names it instead.
@Suite("A hit made by turning the music up is named, a hit the music plays is not")
struct MusicLevelJumpTests {

    static let take = SoundRef(durationMS: 40_000)
    static let drums = SoundRef(durationMS: 40_000)
    static let bass = SoundRef(durationMS: 40_000)
    static let chords = SoundRef(durationMS: 40_000)

    static func music(stems: Bool = true, atMS: Int = 0) -> (PhotonzDocument, UUID) {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 100, height: 100), layers: [])
        let id = doc.addSound(take, name: "Music, take 1", atMS: atMS, stoppingWithThePicture: false)
        if stems {
            doc.updateLayer(id: id) {
                $0.soundStems = [SoundStem(part: .drums, sound: drums), SoundStem(part: .bass, sound: bass),
                                 SoundStem(part: .chords, sound: chords)]
            }
        }
        return (doc, id)
    }

    static func points(_ list: [(Double, Double)]) -> [AudioLevelPoint] {
        list.map { AudioLevelPoint(atMS: Int(($0.0 * 1000).rounded()), gain: AudioLevel.gain(forDecibels: $0.1)) }
    }

    /// Take 1's own moves: the drums and bass out for the second before the
    /// hit (music.mjs), and the music's level dipped and slammed (fix1.mjs).
    static func takeOne() -> PhotonzDocument {
        var (doc, id) = music()
        doc.updateLayer(id: id) {
            $0.setSoundLevel(AudioLevel(gain: AudioLevel.gain(forDecibels: 4.5), points: points([
                (0, -5), (12.5, -1), (13.45, -2), (13.55, -9), (14.47, -9), (14.5, 0.5),
            ])))
            let out = points([(10.47, -90), (10.5, 0), (13.47, 0), (13.5, -90), (14.47, -90), (14.5, 0)])
            $0.setStem(.drums, level: AudioLevel(points: out))
            $0.setStem(.bass, level: AudioLevel(points: out))
        }
        return doc
    }

    @Test("Take 1: the music slammed back up 9.5 dB in 30 ms at the reveal is one jump, at 14.5 s")
    func takeOneIsNamed() throws {
        let jumps = VideoWatch.levelJumps(Self.takeOne().audioMix(), fromMS: 0, toMS: 40_000)
        #expect(jumps.count == 1, "\(jumps)")
        let jump = try #require(jumps.first)
        #expect(abs(jump.atMS - 14_500) <= 50)
        #expect(abs(jump.riseDB - 9.5) < 0.6, "\(jump.riseDB)")
        #expect(jump.overMS <= 100)
    }

    @Test("Parts arriving on the downbeat are the arrangement, not the fader: drums and bass in from silence")
    func stemsArrivingAreNotAJump() {
        var (doc, id) = Self.music()
        doc.updateLayer(id: id) {
            let late = Self.points([(10.47, -90), (10.5, 0)])
            $0.setStem(.drums, level: AudioLevel(points: late))
            $0.setStem(.bass, level: AudioLevel(points: Self.points([(4.0, -12), (4.03, 0)])))
        }
        #expect(VideoWatch.levelJumps(doc.audioMix(), fromMS: 0, toMS: 40_000).isEmpty)
    }

    @Test("A duck coming back up after a voice (8 dB over 300 ms) and a quick fade in are not jumps")
    func duckAndFadeAreNotJumps() {
        var (doc, id) = Self.music(stems: false)
        let duck = SpeechDuck.amountDB, ramp = Double(SpeechDuck.rampMS) / 1000
        doc.updateLayer(id: id) {
            $0.setSoundLevel(AudioLevel(points: Self.points([
                (0, -90), (0.05, 0), (5, 0), (5 + ramp, duck), (9, duck), (9 + ramp, 0),
            ])))
        }
        #expect(VideoWatch.levelJumps(doc.audioMix(), fromMS: 0, toMS: 40_000).isEmpty)
    }

    @Test("A build ridden up slowly (4 dB over 12 s) is not a jump")
    func slowRideIsNotAJump() {
        var (doc, id) = Self.music(stems: false)
        doc.updateLayer(id: id) { $0.setSoundLevel(AudioLevel(points: Self.points([(0, -5), (12.5, -1)]))) }
        #expect(VideoWatch.levelJumps(doc.audioMix(), fromMS: 0, toMS: 40_000).isEmpty)
    }

    @Test("A jump outside the watched stretch is not reported, and the times are the document's")
    func onlyTheStretch() {
        // Laid 2 s into the timeline: the jump is at 8.05 on the document's clock.
        var (doc, id) = Self.music(stems: false, atMS: 2000)
        doc.updateLayer(id: id) {
            $0.setSoundLevel(AudioLevel(points: Self.points([(0, -10), (6.0, -10), (6.05, 0)])))
        }
        #expect(VideoWatch.levelJumps(doc.audioMix(), fromMS: 0, toMS: 7000).isEmpty)
        let jumps = VideoWatch.levelJumps(doc.audioMix(), fromMS: 7000, toMS: 20_000)
        #expect(jumps.count == 1 && abs((jumps.first?.atMS ?? 0) - 8050) <= 20, "\(jumps)")
    }

    @Test("watch_video says the music was turned up, where, and what to do instead")
    func reportSaysIt() {
        var m = AgentWatchTests.measured(faults: false)
        m.levelJumps = [VideoWatch.LevelJump(layerID: UUID(), atMS: 1500, riseDB: 9.5, overMS: 30)]
        let report = VideoWatchReport.make(m).report
        let said = report.problems.joined(separator: "\n")
        #expect(said.contains("turned up 9.5 dB"), "\(said)")
        #expect(said.contains("1.50 s"))
        #expect(said.contains("peakSeconds"))
        #expect(report.sound?.levelJumps.first?.riseDB == 9.5)
        #expect(!VideoWatchReport.make(AgentWatchTests.measured(faults: false)).report.problems
            .joined().contains("turned up"))
    }
}
