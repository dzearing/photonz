@testable import PhotonzRender
import Testing

/// Every finished still a suite or a test draws is traced as a film's frame
/// is: 48 samples a pixel in place of a still's 192, the quality a video is
/// exported at.
///
/// Light traced on the graphics chip is most of what the whole run waits for
/// (438 s of it one test at a time, 2026-12-24), and a test that averages a
/// patch's light, compares two colours or finds where a shadow falls reads
/// the same from either. A test about the GRAIN, sharpness or smoothness of a
/// finished still must not wear this: it would be judging a video frame.
struct FilmFrameLight: SuiteTrait, TestTrait, TestScoping {
    var isRecursive: Bool { true }

    func provideScope(for test: Test, testCase: Test.Case?,
                      performing function: @Sendable () async throws -> Void) async throws {
        try await DocumentRenderer.$tracesStillsAsFrames.withValue(true) { try await function() }
    }
}

extension Trait where Self == FilmFrameLight {
    static var filmFrameLight: Self { Self() }
}
