import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// **An MP4 as H.264 or as 10-bit HEVC** (task
/// `export-a-video-in-10-bit-hevc-so-a-dark-gradient`): what the choice means
/// before any file is written. The plan carries it to the writer, a copy of
/// the recording never claims it, and the sheet's weigh is the answer to the
/// codec showing.
@Suite("Video codec choice")
struct VideoCodecTests {

    private let hd = CGSize(width: 1920, height: 1080)

    @Test("H.264 first, then 10-bit HEVC, with the names Final Cut gives them")
    func choices() {
        #expect(VideoCodec.allCases == [.h264, .hevc10])
        #expect(VideoCodec.h264.shortLabel == "H.264")
        #expect(VideoCodec.hevc10.shortLabel == "HEVC 10-bit")
        #expect(VideoCodec.h264.bitsPerChannel == 8)
        #expect(VideoCodec.hevc10.bitsPerChannel == 10)
        // What an agent and the settings say.
        #expect(VideoCodec(rawValue: "hevc") == .hevc10)
        #expect(VideoCodec(rawValue: "h264") == .h264)
    }

    @Test("A plan carries the codec to the writer, H.264 when nobody says")
    func planCarriesIt() {
        let plain = DocumentVideoExport.plan(durationMS: 1000, canvasSize: hd, format: .mp4, quality: .high)
        #expect(plain.codec == .h264)
        let deep = DocumentVideoExport.plan(range: 0..<1000, canvasSize: hd, format: .mp4, quality: .high,
                                            codec: .hevc10)
        #expect(deep.codec == .hevc10)
        // Everything else about the file is the same choice: the same frames,
        // the same pixels, the same budget.
        #expect(deep.size == plain.size)
        #expect(deep.fps == plain.fps)
        #expect(deep.frameCount == plain.frameCount)
        #expect(deep.videoBitsPerSecond == plain.videoBitsPerSecond)
    }

    @Test("A GIF or a HEIC has no video codec to choose, whatever is asked")
    func animatedPicturesIgnoreIt() {
        for format in [RecordingFormat.gif, .heic] {
            let plan = DocumentVideoExport.plan(range: 0..<1000, canvasSize: hd, format: format,
                                                quality: .high, codec: .hevc10)
            #expect(plan.codec == .h264)
        }
    }

    @Test("An untouched recording or an edit of cuts is copied only as H.264: an 8-bit copy is never called 10-bit")
    func copiesAreH264Only() {
        var untouched = RecordingExport.Source(sourceDuration: 10, keptDuration: 10, sourceSize: hd,
                                               fileBytes: 1_000_000, isEdited: false)
        #expect(RecordingExport.copiesVerbatim(format: .mp4, quality: .high, source: untouched))
        #expect(!RecordingExport.copiesVerbatim(format: .mp4, quality: .high, source: untouched, codec: .hevc10))
        untouched.isEdited = true
        untouched.isCutOnly = true
        #expect(RecordingExport.copiesPieces(format: .mp4, quality: .high, source: untouched))
        #expect(!RecordingExport.copiesPieces(format: .mp4, quality: .high, source: untouched, codec: .hevc10))
    }

    @Test("The size line for HEVC is the budget, then what HEVC stretches weighed, never the copy's bytes")
    func sizeLineWeighsHEVC() {
        let source = RecordingExport.Source(sourceDuration: 10, keptDuration: 10, sourceSize: hd,
                                            fileBytes: 1_000_000, isEdited: false)
        // Copied, H.264 says the file on disk to the byte.
        #expect(RecordingExport.weight(format: .mp4, quality: .high, source: source) == .exact(1_000_000))
        // HEVC is drawn, so it is the budget until stretches answer.
        guard case .about = RecordingExport.weight(format: .mp4, quality: .high, source: source, codec: .hevc10)
        else { Issue.record("HEVC should be weighed, not copied"); return }
        // An H.264 weigh is not the answer to HEVC, and the other way about.
        let h264Weigh = RecordingExport.Weighing(format: .mp4, quality: .high, fraction: 1, bytes: 777)
        let hevcWeigh = RecordingExport.Weighing(format: .mp4, quality: .high, codec: .hevc10,
                                                 fraction: 1, bytes: 555)
        #expect(!h264Weigh.answers(format: .mp4, quality: .high, codec: .hevc10))
        #expect(hevcWeigh.answers(format: .mp4, quality: .high, codec: .hevc10))
        #expect(!hevcWeigh.answers(format: .mp4, quality: .high))
        #expect(RecordingExport.weight(format: .mp4, quality: .high, source: source, weighing: hevcWeigh,
                                       codec: .hevc10) == .about(555))
        // The shape line of a drawn HEVC file says its frame rate, as any
        // drawn file does.
        #expect(RecordingExport.shapeLine(format: .mp4, quality: .high, source: source, codec: .hevc10)
                .contains("fps"))
    }
}
