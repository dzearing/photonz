import CoreGraphics
import Darwin
import Foundation
import PhotonzCore
import Testing

/// Motion blur through groups inside groups, on a background thread's stack
/// (task `the-app-crashed-in-specialized-collection-map-a`).
///
/// A saved name card keeps the Motion Blur every title gets at Next defaults,
/// and drawing its Library tile on a background task (512 KB of stack) ran out
/// of stack in the smear, three groups deep, eleven times on 2026-12-08. A
/// Layer's size is only known when the app runs (it holds a UUID), so each
/// Layer a function holds is its own stack allocation; the smear held 45 a
/// level. In a release build that was about 65 KB a level and the tile took
/// 600 KB; the fix keeps the levels' own frames to the layer they hand back.
///
/// A debug build, which is what runs here, lays its frames out differently and
/// never showed the cost (the blur took a flat 26 KB before and after), so
/// these pin what can be pinned here: the smear still reaches a part eight
/// groups down, and the blur's stack does not grow with depth. The release
/// numbers are `Scripts/perf/stack-depth.sh`, and the crash itself is
/// `Scripts/playtest/saved-blurred-name-card-tile-walk.json`, which killed the
/// app before the fix.
@Suite("Motion blur through deep groups, on a background thread's stack")
struct MotionSmearStackTests {

    /// A box sliding 1600 points in half a second, `depth` plain groups
    /// down, under one Motion Blur on the outermost when `blur` is set.
    static func nested(depth: Int, blur: Bool) -> (PhotonzDocument, leaf: UUID) {
        var leaf = MotionBlurTests.box(frame: CGRect(x: 0, y: 400, width: 200, height: 200))
        leaf.time = LayerTime(inMS: 0, outMS: 4_000)
        leaf.motions = [LayerMotion(property: .position, from: .point(CGPoint(x: 0, y: 400)),
                                    to: .point(CGPoint(x: 1600, y: 400)),
                                    timing: MotionTiming(startMS: 1_000, durationMS: 500),
                                    curve: .linear, repeats: .once)]
        let id = leaf.id
        var node = leaf
        for level in 0..<depth {
            node = Layer(name: "Group \(level)", content: .group(GroupContent(children: [node])), frame: .zero)
        }
        if blur { node.style.effects.append(.motionBlur(MotionBlurEffect())) }
        node.time = LayerTime(inMS: 0, outMS: 4_000)
        var doc = PhotonzDocument(canvasSize: MotionBlurTests.canvas)
        doc.layers = [node]
        doc.durationMS = 4_000
        return (doc, id)
    }

    @Test("A part eight groups down under one Motion Blur is smeared along its slide")
    func deepPartIsSmeared() throws {
        let (doc, leaf) = Self.nested(depth: 8, blur: true)
        let shown = doc.drawn(atTimeMS: 1_250)
        let smear = try #require(shown.layer(id: leaf)?.motionSmear)
        let step = MotionBlurTests.travel(try #require(smear.samples.last), of: .zero)
        #expect(step.x > 10 && abs(step.y) < 0.01, "\(step)")
        // Without the blur nothing is smeared.
        let (plain, plainLeaf) = Self.nested(depth: 8, blur: false)
        #expect(plain.drawn(atTimeMS: 1_250).layer(id: plainLeaf)?.motionSmear == nil)
    }

    @Test("The blur's share of the stack does not grow with the depth of the groups")
    func blurStackIsFlat() {
        func cost(_ depth: Int) -> Int {
            let (blurred, _) = Self.nested(depth: depth, blur: true)
            let (plain, _) = Self.nested(depth: depth, blur: false)
            return StackHighWater.bytes { _ = blurred.drawn(atTimeMS: 1_250) }
                - StackHighWater.bytes { _ = plain.drawn(atTimeMS: 1_250) }
        }
        let shallow = cost(1)
        let deep = cost(8)
        // Seven levels more may cost a few kilobytes, never a frame's worth a level.
        #expect(deep - shallow < 16 * 1024, "blur over plain: \(shallow / 1024) KB at 1 deep, \(deep / 1024) KB at 8")
    }

    @Test("A saved name card with Motion Blur draws its tile inside a background thread's stack")
    func savedBlurredTileFits() throws {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 2880, height: 1800))
        doc.durationMS = 8_000
        let landed = doc.insertTitle(BuiltInTitle.pill, atTimeMS: 0, motionBlur: true)
        let inserted = try #require(landed)
        let saved = try #require(doc.savedTitlePreset(layerID: inserted.layerID, name: "Wrap check"))
        nonisolated(unsafe) var drawn = false
        let used = StackHighWater.bytes {
            drawn = TitlePreset.saved(saved).preview(frame: CGSize(width: 1280, height: 800), width: 320) != nil
        }
        #expect(drawn)
        #expect(used < 512 * 1024, "\(used / 1024) KB")
    }
}

/// How much stack some work takes, measured by running it on a thread whose
/// stack is filled with a known byte first and finding how far down it was
/// written. The stack is 16 MB so a deep walk cannot run off its end.
enum StackHighWater {

    private final class Work {
        let body: () -> Void
        init(_ body: @escaping () -> Void) { self.body = body }
    }

    static func bytes(_ body: @escaping () -> Void) -> Int {
        let size = 16 << 20
        var raw: UnsafeMutableRawPointer?
        guard posix_memalign(&raw, Int(getpagesize()), size) == 0, let base = raw else { return Int.max }
        defer { free(base) }
        memset(base, 0xA5, size)
        var attributes = pthread_attr_t()
        pthread_attr_init(&attributes)
        defer { pthread_attr_destroy(&attributes) }
        pthread_attr_setstack(&attributes, base, size)
        let context = Unmanaged.passRetained(Work(body)).toOpaque()
        var thread: pthread_t?
        guard pthread_create(&thread, &attributes, { context in
            Unmanaged<Work>.fromOpaque(context).takeRetainedValue().body()
            return nil
        }, context) == 0, let thread else { return Int.max }
        pthread_join(thread, nil)
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        var untouched = 0
        while untouched < size, bytes[untouched] == 0xA5 { untouched += 1 }
        return size - untouched
    }
}
