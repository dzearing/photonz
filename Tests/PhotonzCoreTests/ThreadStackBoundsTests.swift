import PhotonzCore
import Testing

/// The stack bounds the probe's pass sampler reads another thread within.
///
/// For a thread on its way out, `pthread_get_stackaddr_np` hands back the
/// error code ESRCH (3) as if it were an address while
/// `pthread_get_stacksize_np` still says 512 KB, and taking one from the other
/// trapped the probe on an arithmetic overflow three times (2026-11-25 and
/// 26, `PassSampler.othersNow`). A standalone churn of short threads read
/// those exact values 4,515 times in 4.4 million reads on 2026-11-28.
@Suite("A thread's stack bounds are taken only when they make sense")
struct ThreadStackBoundsTests {

    @Test("A live thread's stack runs from its top down by its size")
    func liveThread() throws {
        let bounds = try #require(ThreadStackBounds.make(top: 0x1_7000_0000, size: 0x8_0000))
        #expect(bounds.low == 0x1_6FF8_0000)
        #expect(bounds.high == 0x1_7000_0000)
    }

    @Test("A thread on its way out, top read as ESRCH, has no bounds rather than a trap")
    func exitingThreadSaysAnErrorForItsTop() {
        // The very values of the crash: x0 was 0x80000 and the top 0x3.
        #expect(ThreadStackBounds.make(top: 0x3, size: 0x8_0000) == nil)
    }

    @Test("A top below its size, a zero top or a zero size has no bounds")
    func nonsense() {
        #expect(ThreadStackBounds.make(top: 0x4_0000, size: 0x8_0000) == nil)
        #expect(ThreadStackBounds.make(top: 0, size: 0x8_0000) == nil)
        #expect(ThreadStackBounds.make(top: 0x1_7000_0000, size: 0) == nil)
        #expect(ThreadStackBounds.make(top: 0x8_0000, size: 0x8_0000) == nil)
    }

    @Test("A top that is not 16-byte aligned is not a stack top")
    func misalignedTop() {
        #expect(ThreadStackBounds.make(top: 0x1_7000_0003, size: 0x8_0000) == nil)
    }
}
