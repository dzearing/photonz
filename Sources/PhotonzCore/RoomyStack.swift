import Darwin
import Foundation

/// Room for the walks down a document's layers.
///
/// Comparing two versions of a document, posing one moment of it, or drawing
/// it calls itself once a level of nesting. A Layer's size is only known when
/// the app runs (it holds a UUID, which Foundation keeps free to change), so
/// each level holds tens of kilobytes of stack: 62 KB to compare, 26 to pose
/// and 22 to draw, measured in an optimised build on 2026-12-25. The main
/// thread has 8 MB of stack and a background task's thread (`Task.detached`,
/// any Dispatch queue) has 512 KB, so nine groups inside each other quit the
/// app, taking unsaved work with it (task
/// `find-out-whether-exporting-a-picture-with-groups`).
///
/// So every way in to such a walk asks for room first. Where the thread it is
/// on has enough, which is every document a few groups deep, the walk runs
/// right there; where it has not, it runs on a thread made big enough for
/// that document and the caller waits for it.
///
/// A task-local value set by the caller is not seen on that other thread, so
/// ask for room outside `withValue`, not inside it.
public enum RoomyStack {

    /// What a walk takes before its first level, and for each level: about
    /// twice the most any walk was measured to take.
    static let baseBytes = 192 << 10
    static let bytesPerLevel = 128 << 10

    /// The nesting to ask for where the groups are not in hand yet: a saved
    /// file about to be read, a title about to be built. 64 MB of address
    /// space, of which only what is touched is ever memory.
    public static let nestingNotKnownYet = 510

    /// How much stack a walk down `nesting` groups is given.
    static func bytes(forNesting nesting: Int) -> Int { baseBytes + max(0, nesting) * bytesPerLevel }

    /// How much stack the calling thread has left.
    static var bytesLeft: Int {
        var mark: UInt8 = 0
        let here = withUnsafeMutablePointer(to: &mark) { UInt(bitPattern: $0) }
        let me = pthread_self()
        let top = UInt(bitPattern: pthread_get_stackaddr_np(me))
        let size = UInt(pthread_get_stacksize_np(me))
        guard here < top, top - here < size else { return 0 }
        return Int(size - (top - here))
    }

    /// `work`'s answer, worked out where a walk down `document`'s layers has
    /// room.
    public static func run<T, E: Error>(for document: PhotonzDocument, _ work: () throws(E) -> T) throws(E) -> T {
        try run(nesting: document.groupNesting, work)
    }

    /// `work`'s answer, worked out where a walk down `nesting` groups has room.
    public static func run<T, E: Error>(nesting: Int, _ work: () throws(E) -> T) throws(E) -> T {
        let needed = bytes(forNesting: nesting)
        guard bytesLeft < needed else { return try work() }
        return try elsewhere(stackBytes: needed, work)
    }

    /// What crosses to the other thread and back. Only one of the two threads
    /// is ever running: the caller waits in `pthread_join`.
    private final class Errand {
        let work: () -> Void
        init(_ work: @escaping () -> Void) { self.work = work }
    }

    /// `work`'s answer, from a thread of its own with `stackBytes` of stack,
    /// at the caller's own quality of service. The stack is address space
    /// until it is touched, so asking for a lot costs nothing.
    private static func elsewhere<T, E: Error>(stackBytes: Int, _ work: () throws(E) -> T) throws(E) -> T {
        var answer: Result<T, E>?
        withoutActuallyEscaping(work) { work in
            withUnsafeMutablePointer(to: &answer) { slot in
                let errand = Errand {
                    do throws(E) { slot.pointee = .success(try work()) } catch { slot.pointee = .failure(error) }
                }
                withExtendedLifetime(errand) {
                    var attributes = pthread_attr_t()
                    pthread_attr_init(&attributes)
                    defer { pthread_attr_destroy(&attributes) }
                    let page = Int(getpagesize())
                    pthread_attr_setstacksize(&attributes, (stackBytes + page - 1) / page * page)
                    pthread_attr_set_qos_class_np(&attributes, qos_class_self(), 0)
                    var thread: pthread_t?
                    let made = pthread_create(&thread, &attributes, { errand in
                        pthread_setname_np("Photonz roomy stack")
                        autoreleasepool { Unmanaged<Errand>.fromOpaque(errand).takeUnretainedValue().work() }
                        return nil
                    }, Unmanaged.passUnretained(errand).toOpaque())
                    if made == 0, let thread { pthread_join(thread, nil) }
                }
            }
        }
        // No thread to be had: the work still has to be done, here.
        guard let answer else { return try work() }
        return try answer.get()
    }
}

extension PhotonzDocument {

    /// How many groups deep the deepest layer sits: nought with no groups.
    ///
    /// A level at a time over the lists rather than a walk that calls itself,
    /// since it is what says how much stack such a walk needs.
    public var groupNesting: Int { Layer.groupNesting(of: layers) }
}

extension Layer {

    /// How many groups deep the deepest of `layers` sits.
    static func groupNesting(of layers: [Layer]) -> Int {
        var level = [layers]
        var depth = 0
        while true {
            var next: [[Layer]] = []
            for list in level {
                for index in list.indices {
                    guard case .group(let group) = list[index].content else { continue }
                    next.append(group.children)
                }
            }
            if next.isEmpty { return depth }
            depth += 1
            level = next
        }
    }
}
