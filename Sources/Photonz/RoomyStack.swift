import Foundation

/// Work that walks a document's layer tree off the main thread, run on a
/// thread with as much stack as the main thread has.
///
/// A background task's thread (`Task.detached`, any Dispatch queue) has 512 KB
/// of stack. Drawing one moment of a document walks its layers once a level
/// of nesting, and because a Layer's size is only known when the app runs
/// (it holds a UUID, which Foundation keeps free to change), each level holds
/// tens of kilobytes: measured on 2026-12-09 in a release build, a Pill Card
/// name card's Library tile took 377 KB of the 512 before any motion blur, and
/// 600 KB with it, which is the crash of task
/// `the-app-crashed-in-specialized-collection-map-a`. The main thread has 8 MB;
/// this gives the work the same.
///
/// At most `lanes` run at once, about what the cooperative pool would have run,
/// so a shelf of thirty tiles asking together does not take every core.
enum RoomyStack {

    /// As much as the main thread has.
    static let stackBytes = 8 << 20

    private static let lanes = DispatchSemaphore(value: max(2, ProcessInfo.processInfo.activeProcessorCount / 2))

    /// `work`'s answer, worked out on a thread of its own with `stackBytes` of
    /// stack, at `quality`.
    static func run<T: Sendable>(quality: QualityOfService = .utility,
                                 _ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            let thread = Thread {
                lanes.wait()
                defer { lanes.signal() }
                continuation.resume(returning: work())
            }
            thread.stackSize = stackBytes
            thread.qualityOfService = quality
            thread.name = "Photonz roomy stack"
            thread.start()
        }
    }
}
