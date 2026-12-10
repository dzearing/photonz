// How much stack drawing one moment takes, in a RELEASE build of PhotonzCore,
// the way the app runs it. Built and run by Scripts/perf/stack-depth.sh.
//
// A background task's thread has 512 KB of stack. A Layer's size is only known
// when the app runs (it holds a UUID), so every Layer a function holds is a
// stack allocation of its own, and a walk over the layer tree that calls itself
// a level at a time pays that per level. A debug build lays frames out
// differently and does not show it, so this is measured in release. Task
// the-app-crashed-in-specialized-collection-map-a, 2026-12-09.
import CoreGraphics
import Darwin
import Foundation
import PhotonzCore

final class Box { let body: () -> Void; init(_ b: @escaping () -> Void) { body = b } }
func used(_ body: @escaping () -> Void) -> Int {
    let size = 16 << 20
    var raw: UnsafeMutableRawPointer?
    _ = posix_memalign(&raw, Int(getpagesize()), size)
    let base = raw!
    memset(base, 0xA5, size)
    var attr = pthread_attr_t()
    pthread_attr_init(&attr)
    pthread_attr_setstack(&attr, base, size)
    let ctx = Unmanaged.passRetained(Box(body)).toOpaque()
    var tid: pthread_t?
    pthread_create(&tid, &attr, { ctx in
        Unmanaged<Box>.fromOpaque(ctx).takeRetainedValue().body()
        return nil
    }, ctx)
    pthread_join(tid!, nil)
    let bytes = base.assumingMemoryBound(to: UInt8.self)
    var i = 0
    while i < size && bytes[i] == 0xA5 { i += 1 }
    free(base)
    return size - i
}

func nested(depth: Int, blur: Bool) -> PhotonzDocument {
    var leaf = Layer(name: "Box", content: .annotation(AnnotationContent(
        shape: .rectangle, strokeWidth: 0, colorHex: "#FFFFFF",
        start: .zero, end: CGPoint(x: 200, y: 200), fillColorHex: "#FFFFFF")),
        frame: CGRect(x: 0, y: 400, width: 200, height: 200))
    leaf.time = LayerTime(inMS: 0, outMS: 4_000)
    leaf.motions = [LayerMotion(property: .position, from: .point(CGPoint(x: 0, y: 400)),
                                to: .point(CGPoint(x: 1600, y: 400)),
                                timing: MotionTiming(startMS: 1_000, durationMS: 500),
                                curve: .linear, repeats: .once)]
    var node = leaf
    for level in 0..<depth {
        node = Layer(name: "G\(level)", content: .group(GroupContent(children: [node])), frame: .zero)
    }
    if blur { node.style.effects.append(.motionBlur(MotionBlurEffect())) }
    node.time = LayerTime(inMS: 0, outMS: 4_000)
    var doc = PhotonzDocument(canvasSize: CGSize(width: 1920, height: 1080))
    doc.layers = [node]
    doc.durationMS = 4_000
    return doc
}

var plainAt: [Int: Int] = [:]
var blurAt: [Int: Int] = [:]
for depth in [1, 2, 4, 8] {
    let plain = nested(depth: depth, blur: false)
    let blurred = nested(depth: depth, blur: true)
    plainAt[depth] = used { _ = plain.drawn(atTimeMS: 1_250) } / 1024
    blurAt[depth] = used { _ = blurred.drawn(atTimeMS: 1_250) } / 1024
    print("A box \(depth) groups deep: \(plainAt[depth]!) KB, under a Motion Blur \(blurAt[depth]!) KB")
}
var doc = PhotonzDocument(canvasSize: CGSize(width: 2880, height: 1800))
doc.durationMS = 8000
let inserted = doc.insertTitle(BuiltInTitle.pill, atTimeMS: 0, motionBlur: true)!
let saved = doc.savedTitlePreset(layerID: inserted.layerID, name: "Wrap check")!
let tile = used { _ = TitlePreset.saved(saved).preview(frame: CGSize(width: 1280, height: 800), width: 320) } / 1024
let plainTile = used { _ = TitlePreset.builtIn(.pill).preview(frame: CGSize(width: 1280, height: 800), width: 320) } / 1024
print("Pill Card's Library tile: \(plainTile) KB, saved with Motion Blur \(tile) KB (a background thread has 512)")

// The bars, set where the code before the fix failed them: the blur cost
// 590 KB over plain at 8 deep and the saved tile took 600 KB.
var failed = false
let blurDeep = blurAt[8]! - plainAt[8]!
if blurDeep > 64 { print("FAIL: Motion Blur adds \(blurDeep) KB at 8 groups deep (bar 64)"); failed = true }
if tile > 448 { print("FAIL: the saved blurred tile takes \(tile) KB (bar 448)"); failed = true }
print(failed ? "Stack depth: FAILED" : "Stack depth: ok")
exit(failed ? 1 : 0)
