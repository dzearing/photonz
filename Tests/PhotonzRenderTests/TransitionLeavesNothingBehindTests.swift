import CoreGraphics
import Foundation
import PhotonzCore
import PhotonzRender
import Testing

/// **A transition between two framed shots on a backdrop leaves nothing
/// behind** (task `a-transition-carries-every-layer-out-smoothly-no`).
///
/// The user, 2026-11-29, watching an ad made of framed screen shots on a
/// soft backdrop: the incoming shot came in with "a kind of weird hard edge in
/// the middle", and then the half faded outgoing one "completely disappears
/// causing a jarring blink". Reproduced: a cross dissolve and a blur through
/// drew the outgoing shot at FULL opacity under the incoming one for the whole
/// transition, which is right only when the incoming shot covers it. Two framed
/// shots in different places never do, so the outgoing one stood there whole
/// (its edge showing as a hard line through the half faded incoming one) and
/// was taken away on the frame the transition ended.
///
/// The bar is the user's: no frame to frame change during or at the end of a
/// transition more than three times the median change of that transition.
@Suite("A transition between two framed shots leaves nothing behind")
struct TransitionLeavesNothingBehindTests {

    static let canvas = CGSize(width: 240, height: 120)
    static let backdropHex = "#5070A0"
    /// The outgoing shot on the left, the incoming one on the right, with a
    /// sliver of overlap between them, the way the Outlook ad sat its phone
    /// beside its card.
    static let leftBox = CGRect(x: 20, y: 20, width: 110, height: 80)
    static let rightBox = CGRect(x: 120, y: 24, width: 100, height: 72)

    /// A backdrop under everything, a red recording in the left box from 0 to
    /// 4s and a white one butted on in the right box from 4s to 8s.
    static func edit(_ kind: ClipTransitionKind,
                     lengthMS: Int = 1000) throws -> (document: PhotonzDocument, red: MovieRef) {
        let red = MovieRef(pixelSize: CGSize(width: 110, height: 80), durationMS: 6000)
        let white = MovieRef(pixelSize: CGSize(width: 100, height: 72), durationMS: 6000)
        var document = PhotonzDocument.recording(red, name: "red")
        document.canvasSize = canvas
        let first = document.layers[0].id
        document.updateLayer(id: first) {
            $0.time = LayerTime(inMS: 0, outMS: 4000, sourceInMS: 0, sourceLengthMS: 6000)
            $0.frame = leftBox
        }
        let v1 = try #require(document.timelineTracks.first { $0.name == "V1" }?.id)
        var clip = Layer(name: "white", content: .image(white.frameRef(atSourceMS: 1000)),
                         frame: rightBox)
        clip.movie = white
        clip.time = LayerTime(inMS: 0, outMS: 4000, sourceInMS: 1000, sourceLengthMS: 6000)
        let landing = document.clipLanding(kind: .video, lengthMS: 4000, atMS: 4000,
                                           over: .onto(v1), edit: .overwrite)
        let landed = document.land(clip, at: landing)
        let second = try #require(landed)
        document.updateLayer(id: second) { $0.frame = rightBox }
        let put = document.setTransition(ClipTransition(kind: kind, lengthMS: lengthMS),
                                         at: .edit(outgoing: first, incoming: second))
        #expect(put, "\(kind) went on")
        return (document, red)
    }

    static let backdropRef = ImageRef(id: UUID(uuidString: "5AC4D2B0-0000-4000-8000-00000000BD01") ?? UUID(),
                                      pixelSize: canvas)

    /// The frame at `ms`, drawn the way the exporter draws it, with a flat
    /// backdrop laid under it.
    static func frame(_ document: PhotonzDocument, red: MovieRef, atMS ms: Int,
                      space: CompositingSpace = .sRGB) throws -> [UInt8] {
        let store = ImageStore()
        for request in document.movieFrames(atTimeMS: ms) {
            let size = request.movie == red ? leftBox.size : rightBox.size
            let hex = request.movie == red ? "#E02020" : "#F4F4F4"
            store.register(try #require(SolidImage.make(size: size, hex: hex)), as: request.ref)
        }
        store.register(try #require(SolidImage.make(size: canvas, hex: backdropHex)), as: backdropRef)
        var shown = document.drawn(atTimeMS: ms)
        shown.layers.insert(Layer(name: "Backdrop", content: .image(backdropRef),
                                  frame: CGRect(origin: .zero, size: canvas)), at: 0)
        let image = try #require(DocumentRenderer(compositing: space).render(shown, store: store))
        return try bytes(image)
    }

    static func bytes(_ image: CGImage) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(data: &bytes, width: image.width, height: image.height,
                                             bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return bytes
    }

    /// Mean absolute change between two frames, over every colour channel.
    static func change(_ a: [UInt8], _ b: [UInt8]) -> Double {
        var total = 0
        var count = 0
        for index in stride(from: 0, to: min(a.count, b.count), by: 4) {
            for channel in 0..<3 {
                total += abs(Int(a[index + channel]) - Int(b[index + channel]))
                count += 1
            }
        }
        return Double(total) / Double(max(1, count))
    }

    /// Every frame-to-frame change at 30 frames a second, from the frame
    /// before the transition starts to the frame after it ends.
    static func changes(_ kind: ClipTransitionKind, space: CompositingSpace = .sRGB) throws -> [Double] {
        let (document, red) = try edit(kind)
        let cut = try #require(document.transitionCuts().first { $0.cut.transition != nil }).cut
        let drawn = try #require(cut.drawnTransition)
        let start = cut.atMS - drawn.beforeMS
        let end = cut.atMS + drawn.holdMS + drawn.afterMS
        let step = 1000.0 / 30
        var times: [Int] = []
        var t = Double(start) - step
        while t <= Double(end) + step {
            times.append(Int(t.rounded()))
            t += step
        }
        let frames = try times.map { try frame(document, red: red, atMS: $0, space: space) }
        return zip(frames, frames.dropFirst()).map { change($0, $1) }
    }

    static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        return sorted.count % 2 == 1 ? sorted[sorted.count / 2]
            : (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
    }

    static func check(_ kind: ClipTransitionKind, space: CompositingSpace) throws {
        let steps = try Self.changes(kind, space: space)
        let median = Self.median(steps.filter { $0 > 0.05 })
        let worst = steps.max() ?? 0
        #expect(worst <= 3 * median,
                "\(kind) in \(space): worst \(String(format: "%.2f", worst)) against median \(String(format: "%.2f", median)): \(steps.map { String(format: "%.1f", $0) })")
    }

    /// Next mixes colours the way a browser does (`next-web-compositing`, on
    /// by default), and that is what a person running Next sees.
    @Test("No frame of a flat transition changes more than three times its median change, at Next's mixing",
          arguments: [ClipTransitionKind.dissolve, .blurThrough, .dipToBlack, .dipToWhite, .push, .wipe])
    func noBlink(_ kind: ClipTransitionKind) throws {
        try Self.check(kind, space: .sRGB)
    }

    /// Mixed in light (Current), a dip's even ramp is not even to the eye, the
    /// way it never was; the shots that blinked must not blink there either.
    @Test("Nothing blinks out at the end of a transition mixed in light either",
          arguments: [ClipTransitionKind.dissolve, .blurThrough, .push, .wipe])
    func noBlinkInLight(_ kind: ClipTransitionKind) throws {
        try Self.check(kind, space: .linearLight)
    }

    /// The six that turn in depth ease in and out, so the card turns fastest
    /// in the middle and the change there is three to four times the median
    /// by design (measured 2026-11-29). What they must not do is blink: no
    /// single frame jumps past its neighbours, and the last frames of the
    /// turn are the quietest of it.
    @Test("A transition in depth never jumps a frame and lands quietly", arguments: ClipTransitionKind.inDepth)
    func depthLandsQuietly(_ kind: ClipTransitionKind) throws {
        let steps = try Self.changes(kind)
        let median = Self.median(steps.filter { $0 > 0.05 })
        let report = steps.map { String(format: "%.1f", $0) }
        for index in steps.indices {
            let around = steps[max(0, index - 2)...min(steps.count - 1, index + 2)]
            let neighbours = Array(around.prefix(index - max(0, index - 2)))
                + Array(around.suffix(min(steps.count - 1, index + 2) - index))
            #expect(steps[index] <= 3 * Self.median(neighbours) + 1, "\(kind) frame \(index): \(report)")
        }
        #expect(steps.suffix(3).allSatisfy { $0 <= median }, "\(kind) lands: \(report)")
    }

    /// The window draws a playing video through its own path, onto a GPU
    /// surface (`renderInteractiveFrame`); the exporter through `render`.
    /// Across a transition the two must be the same picture.
    @Test("The window and the export draw every frame of a transition alike",
          arguments: [ClipTransitionKind.dissolve, .blurThrough, .dipToBlack, .wipe, .push, .cube])
    func windowMatchesExport(_ kind: ClipTransitionKind) throws {
        let (document, red) = try Self.edit(kind)
        var worst = 0.0
        for ms in stride(from: 3400, through: 4600, by: 100) {
            let store = ImageStore()
            for request in document.movieFrames(atTimeMS: ms) {
                let size = request.movie == red ? Self.leftBox.size : Self.rightBox.size
                let hex = request.movie == red ? "#E02020" : "#F4F4F4"
                store.register(try #require(SolidImage.make(size: size, hex: hex)), as: request.ref)
            }
            store.register(try #require(SolidImage.make(size: Self.canvas, hex: Self.backdropHex)), as: Self.backdropRef)
            var shown = document.drawn(atTimeMS: ms)
            shown.layers.insert(Layer(name: "Backdrop", content: .image(Self.backdropRef),
                                      frame: CGRect(origin: .zero, size: Self.canvas)), at: 0)
            let renderer = DocumentRenderer(compositing: .sRGB)
            let exported = try #require(renderer.render(shown, store: store))
            let played = try #require(renderer.renderInteractive(shown, store: store))
            worst = max(worst, Self.change(try Self.bytes(exported), try Self.bytes(played)))
        }
        #expect(worst < 1, "\(kind): window and export differ by \(worst) at worst")
    }

    @Test("Half way through a dissolve, the outgoing shot is half gone where nothing covers it")
    func theOutgoingShotFades() throws {
        let (document, red) = try Self.edit(.dissolve)
        let at = try Self.frame(document, red: red, atMS: 4000)
        let before = try Self.frame(document, red: red, atMS: 3000)
        // A point in the left box that the right box never reaches.
        let x = 40, y = 60
        let offset = (y * Int(Self.canvas.width) + x) * 4
        // Red at full strength before; half way, the backdrop is showing
        // through it, so red has dropped and blue has risen.
        #expect(before[offset] > 200 && before[offset + 2] < 60)
        #expect(at[offset] < 200, "red \(at[offset]) half way through")
        #expect(at[offset + 2] > 80, "blue \(at[offset + 2]) half way through")
    }

    @Test("Where two full frame shots overlap, a dissolve still shows no backdrop through them")
    func fullFrameShotsStayOpaque() throws {
        let (base, _) = try Self.edit(.dissolve)
        var document = base
        for index in document.layers.indices { document.layers[index].frame = CGRect(origin: .zero, size: Self.canvas) }
        let store = ImageStore()
        let ms = 4000
        for request in document.movieFrames(atTimeMS: ms) {
            store.register(try #require(SolidImage.make(size: Self.canvas, hex: "#FFFFFF")), as: request.ref)
        }
        var shown = document.drawn(atTimeMS: ms)
        shown.layers.insert(Layer(name: "Backdrop", content: .image(Self.backdropRef),
                                  frame: CGRect(origin: .zero, size: Self.canvas)), at: 0)
        store.register(try #require(SolidImage.make(size: Self.canvas, hex: "#000000")), as: Self.backdropRef)
        let image = try #require(DocumentRenderer().render(shown, store: store))
        let pixels = try Self.bytes(image)
        let offset = (60 * Int(Self.canvas.width) + 120) * 4
        // White over white on a black backdrop: white, not grey.
        #expect(pixels[offset] > 245 && pixels[offset + 1] > 245 && pixels[offset + 2] > 245,
                "\(pixels[offset]), \(pixels[offset + 1]), \(pixels[offset + 2])")
    }
}
