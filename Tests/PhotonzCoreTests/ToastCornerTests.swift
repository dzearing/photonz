import CoreGraphics
import Testing
@testable import PhotonzCore

/// The corner toasts: how big, how close to the corner, and how long they
/// stay. The user, 2026-11-23: "can you make the toasts for photonz a bit
/// smaller, a little closer to the corner of the screen, and maybe fade out in
/// half the time? they're rather annoying and stay there too long".
@Suite("ToastCorner")
struct ToastCornerTests {

    /// A Mac with the Dock along the bottom: the usable screen starts above it.
    let dockAtTheBottom = CGRect(x: 0, y: 70, width: 1512, height: 874)
    /// The Dock hidden or on the side: the usable screen reaches the bottom.
    let dockOnTheSide = CGRect(x: 0, y: 0, width: 1440, height: 875)

    @Test func theVisibleEdgeSitsTenPointsFromTheCorner() {
        // Was 24: a 16 point margin plus the 8 points of shadow room.
        #expect(ToastCorner.cornerGap == 10)
        for screen in [dockAtTheBottom, dockOnTheSide] {
            let panel = CGSize(width: 120, height: 110)
            let origin = ToastCorner.slots(for: [panel], in: screen)[0]
            let visible = CGRect(origin: origin, size: panel).insetBy(dx: ToastCorner.shadowRoom,
                                                                      dy: ToastCorner.shadowRoom)
            #expect(screen.maxX - visible.maxX == 10)
            #expect(visible.minY - screen.minY == 10)
        }
    }

    @Test func theShadowStillHasItsRoom() {
        // Closer comes out of the margin, never out of the clear area the
        // shadow and the hover controls draw in, or the shadow is cut off.
        #expect(ToastCorner.shadowRoom == 8)
        #expect(ToastCorner.margin >= 0)
        let origin = ToastCorner.slots(for: [CGSize(width: 100, height: 100)], in: dockOnTheSide)[0]
        #expect(origin.x + 100 <= dockOnTheSide.maxX)
        #expect(origin.y >= dockOnTheSide.minY)
    }

    @Test func aStackGrowsUpwardWithoutOverlapping() {
        let sizes = [CGSize(width: 120, height: 110), CGSize(width: 200, height: 70),
                     CGSize(width: 120, height: 130)]
        let slots = ToastCorner.slots(for: sizes, in: dockAtTheBottom)
        #expect(slots.count == 3)
        var lastTop = -CGFloat.infinity
        for (origin, size) in zip(slots, sizes) {
            let visible = CGRect(origin: origin, size: size).insetBy(dx: ToastCorner.shadowRoom,
                                                                     dy: ToastCorner.shadowRoom)
            // Every toast's right edge lines up with the corner.
            #expect(dockAtTheBottom.maxX - visible.maxX == ToastCorner.cornerGap)
            // And the one under it ends a clear gap below it.
            #expect(visible.minY - lastTop >= 8 || lastTop == -.infinity)
            lastTop = visible.maxY
        }
    }

    @Test func eachToastKindIsAQuarterSmaller() {
        // The capture toast's picture was 128 by 80.
        #expect(ToastCorner.capturePicture == CGSize(width: 96, height: 60))
        // The note toast was 244 wide with 12 of padding, the progress toast 216.
        #expect(ToastCorner.noteWidth == 184)
        #expect(ToastCorner.progressWidth == 162)
        #expect(ToastCorner.notePadding == 9)
        #expect(ToastCorner.noteIcon == 26)
    }

    @Test func aToastIsGoneInHalfTheTime() {
        // Was hold 7 s and fade 3 s: ten seconds on screen.
        #expect(ToastCorner.holdSeconds == 3.5)
        #expect(ToastCorner.fadeSeconds == 1.5)
        #expect(ToastCorner.holdSeconds + ToastCorner.fadeSeconds == 5)
        // A note offering a button is asking for something, so it holds four
        // times as long, as it did before.
        #expect(ToastCorner.holdSeconds(offeringAButton: true, hold: 3.5) == 14)
        #expect(ToastCorner.holdSeconds(offeringAButton: false, hold: 3.5) == 3.5)
    }

    @Test func theExperimentsSlidersStartAtTheNewTiming() {
        #expect(FeatureCatalog.captureToastHoldSeconds == ToastCorner.holdSeconds)
        #expect(FeatureCatalog.captureToastFadeSeconds == ToastCorner.fadeSeconds)
        let flag = FeatureCatalog.flags(for: .next).first { $0.name == FeatureCatalog.captureToastTimingFlag }
        let hold = flag?.parameters.first { $0.name == FeatureCatalog.captureToastHold }
        // Half a second steps, so the slider can land on 3.5.
        #expect(hold?.bounds?.step == 0.5)
    }
}
