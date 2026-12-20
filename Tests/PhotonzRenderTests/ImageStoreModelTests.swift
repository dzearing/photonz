import Darwin
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// A modelled solid leaves one model file behind per undo step. A car of 200
/// parts is 27 MB a step, and 250 steps held 5.9 GB of memory on 2026-12-19.
@Suite("Model files held for undo", .serialized)
struct ImageStoreModelTests {

    static func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return ok == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }

    /// The least `work` grew the process by, in MB, over a few rounds of it.
    /// The reading is the whole process's and other suites run in it: what
    /// `work` holds on to grows every round, what they take does not. It stops
    /// at the first round under `limit`.
    static func growth(under limit: Int, rounds: Int = 5, _ work: (_ round: Int) -> Void) -> Int {
        var least = Int.max
        for round in 0..<rounds where least >= limit {
            let before = footprint()
            work(round)
            least = min(least, (footprint() - before) / 1_048_576)
        }
        return least
    }

    /// Bytes unlike any others: macOS shares the pages of one copied.
    static func file(_ megabytes: Int) -> Data {
        var data = Data(count: megabytes * 1_048_576)
        data.withUnsafeMutableBytes { raw in if let base = raw.baseAddress { arc4random_buf(base, raw.count) } }
        return data
    }

    @Test("A long undo of a big model costs disk, not memory, and every step reads back whole")
    func bigFilesAreNotHeldInMemory() {
        let store = ImageStore()
        var kept: [(ModelRef, Int)] = []
        let grew = Self.growth(under: 100) { _ in
            for _ in 0..<40 {
                let ref = ModelRef(fileExtension: "scn"), data = Self.file(8)
                store.register(model: data, as: ref)
                kept.append((ref, data.hashValue))
            }
        }
        #expect(grew < 100, "320 MB of model files took \(grew) MB of memory")
        for (ref, hash) in kept { #expect(store.modelData(for: ref)?.hashValue == hash) }
        #expect(store.snapshot().modelData(for: kept[3].0)?.hashValue == kept[3].1)
    }

    @Test("A small model file comes back as it was")
    func smallFiles() {
        let store = ImageStore(), ref = ModelRef(fileExtension: "scn"), data = Data([1, 2, 3])
        store.register(model: data, as: ref)
        #expect(store.modelData(for: ref) == data)
    }
}
