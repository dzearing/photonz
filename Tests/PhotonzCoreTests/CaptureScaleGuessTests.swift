import Foundation
import PhotonzCore
import Testing

/// Which scale a page of words was really captured at, when the picture says
/// 1x and might be a Retina capture saved without its resolution.
///
/// Task: take-an-app-s-screen-apart-into-clean-pieces-tha.
@Suite("A page read at 1x that reads clearly better at 2x was a 2x capture")
struct CaptureScaleGuessTests {

    @Test func aRetinaPageSavedAt72DotsReadsAsRetina() {
        // The dashboard capture, measured: 101 of 145 runs read at 1x, 136 at 2x.
        #expect(TextReading.looksLikeRetina(readAt1x: 101, readAt2x: 136, runs: 145))
    }

    @Test func aTieStaysWhatThePictureSaid() {
        // A real 1x page: 20 of 24 either way, its labels 13 points.
        #expect(!TextReading.looksLikeRetina(readAt1x: 20, readAt2x: 20, runs: 24))
    }

    @Test func oneOrTwoMoreIsNotEnoughToOverruleThePicture() {
        #expect(!TextReading.looksLikeRetina(readAt1x: 40, readAt2x: 42, runs: 60))
    }

    @Test func fewerAt2xIsNeverRetina() {
        #expect(!TextReading.looksLikeRetina(readAt1x: 50, readAt2x: 20, runs: 60))
    }

    @Test func aPageWithNothingReadAt1xAndPlentyAt2xIsRetina() {
        #expect(TextReading.looksLikeRetina(readAt1x: 0, readAt2x: 6, runs: 8))
    }

    @Test func readingAsManyEitherWayStaysAt1x() {
        // The Settings capture, a Retina window at 72 dots: 33 of 34 runs
        // either way. Read at 2x it came back worse against the capture, so a
        // tie is no reason to overrule the picture.
        #expect(!TextReading.looksLikeRetina(readAt1x: 33, readAt2x: 33, runs: 34))
    }

    @Test func aSingleRunNeverDecidesAPage() {
        #expect(!TextReading.looksLikeRetina(readAt1x: 0, readAt2x: 1, runs: 1))
    }
}
