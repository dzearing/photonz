/// The range of addresses a thread's stack occupies, from what pthread says
/// of its top and size, or nothing when those cannot describe a stack.
///
/// The probe's pass sampler reads other threads' stacks within these bounds.
/// A thread on its way out answers `pthread_get_stackaddr_np` with the error
/// code ESRCH (3) in place of an address while its size still reads 512 KB,
/// and subtracting one from the other trapped the probe (2026-11-25 and 26).
public enum ThreadStackBounds {
    /// `top` is the stack's highest address (stacks grow down), `size` its
    /// length. A real top is above its size and 16-byte aligned (the arm64
    /// ABI's stack alignment); anything else has no bounds.
    public static func make(top: UInt64, size: UInt64) -> (low: UInt64, high: UInt64)? {
        guard size > 0, top > size, top & 0xF == 0 else { return nil }
        return (top - size, top)
    }
}
