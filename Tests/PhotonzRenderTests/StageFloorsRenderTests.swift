import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// The stage floors watch_video reads (`StageFloors`), checked against the
/// real-light renderer itself: the room they stand up is the renderer's
/// room, and the glass measure tells a clear pane (the user, 2026-12-12:
/// "the glass surfaces are hard to understand because they are clear") from
/// a frosted or glowing one, traced for real at the size watch_video reads.
@Suite("Stage floors against the real light", .serialized, .filmFrameLight)
struct StageFloorsRenderTests {

    /// The width watch_video reads glass at (`AgentWatchWork.glassWidth`).
    static let width = 320

    static func grey(_ image: CGImage, width: Int, height: Int) -> [UInt8] {
        var values = [UInt8](repeating: 0, count: width * height)
        values.withUnsafeMutableBytes { raw in
            let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                    bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                    bitmapInfo: CGImageAlphaInfo.none.rawValue)
            context?.interpolationQuality = .medium
            context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return values
    }

    @Test func theRoomTheFloorsAreReadInIsTheRenderersRoom() throws {
        let store = ImageStore()
        let document = try FrostedGlassLookTests.scene(.frostedGlass, store: store)
        let watch = RealLightStageWatch(traces: false)
        RealLightMemo.shared.letGo()
        _ = try #require(DocumentRenderer.$watchesStage.withValue(watch) {
            DocumentRenderer(forStills: true).render(document, store: store, scale: 0.1)
        })
        let theirs = try #require(watch.last?.scene)
        let ours = try #require(StageFloors.litRoom(of: document)?.scene)
        let floor = { (s: LitScene) in StageFloors.floorTop(of: s) }
        let a = try #require(floor(theirs)), b = try #require(floor(ours))
        #expect(abs(a - b) < 0.005, "floor top: renderer \(a), ours \(b)")
        // Each solid stands where the renderer stands it.
        for layer in document.layers where layer.model != nil {
            let mine = try #require(ours.solids.first { $0.name == layer.id.uuidString })
            let near = theirs.solids.contains { let d = $0.position - mine.position; return d.dot(d) < 0.005 * 0.005 }
            #expect(near, "\(layer.name) at \(mine.position)")
        }
    }

    @Test func aClearPaneDoesNotReadAndAFrostedOrGlowingOneDoes() throws {
        let store = ImageStore()
        let renderer = DocumentRenderer(forStills: true)
        let canvas = SolidPrimitiveRenderTests.canvas
        let height = Int((Double(Self.width) * canvas.height / canvas.width).rounded())
        let size = CGSize(width: Self.width, height: height)
        func read(_ material: NaturalMaterial, glow: Double = 0) throws -> StageFloors.GlassRead {
            var with = try FrostedGlassLookTests.scene(material, store: store)
            let index = try #require(with.layers.firstIndex { $0.name == "Pane" })
            if glow > 0 { with.layers[index].style.effects = [.glow(GlowEffect(colorHex: "#5A8BFF", size: GlowEffect.startingSize, opacity: glow, kind: .inner))] }
            var without = with
            without.layers[index].isVisible = false
            let scale = CGFloat(Self.width) / canvas.width
            RealLightMemo.shared.letGo()
            let a = try #require(renderer.render(with, store: store, scale: scale))
            RealLightMemo.shared.letGo()
            let b = try #require(renderer.render(without, store: store, scale: scale))
            let room = try #require(StageFloors.litRoom(of: with)?.scene)
            let box = try #require(StageFloors.screenBox(of: with.layers[index].id.uuidString, in: room, size: size))
            let inner = box.insetBy(dx: box.width * 0.12, dy: box.height * 0.12)
            let found = try #require(StageFloors.glassRead(with: Self.grey(a, width: Self.width, height: height),
                                              without: Self.grey(b, width: Self.width, height: height),
                                              width: Self.width, height: height, box: inner))
            print("[glass] \(material.rawValue) glow \(glow): \(found) in \(inner)")
            return found
        }
        let clear = try read(.clearGlass)
        let frosted = try read(.frostedGlass)
        let faint = try read(.clearGlass, glow: 0.3)
        let glowing = try read(.clearGlass, glow: 0.9)
        let frostedGlowing = try read(.frostedGlass, glow: 0.7)
        #expect(clear.readsAsNothing, "clear glass: \(clear)")
        #expect(frosted.reads, "frosted glass: \(frosted)")
        #expect(glowing.reads, "clear glass glowing at 90: \(glowing)")
        #expect(frostedGlowing.reads, "frosted glass glowing at 70: \(frostedGlowing)")
        _ = faint
    }
}

extension StageFloorsRenderTests {
    /// The glass measure on saved films, the way watch_video reads them
    /// (`StageFloors.glassLooks`, each pane drawn with and without it at
    /// 320 wide), to calibrate its bar on real reels.
    /// `PHOTONZ_STAGE_FLOORS_DOCS=<a.photonz>@<ms>-<ms>,<ms>-<ms>;<b.photonz>@...`
    @Test func glassOnSavedFilms() throws {
        guard let spec = ProcessInfo.processInfo.environment["PHOTONZ_STAGE_FLOORS_DOCS"] else { return }
        let renderer = DocumentRenderer(forStills: true)
        for entry in spec.split(separator: ";") {
            let parts = entry.split(separator: "@")
            guard parts.count == 2 else { continue }
            let store = ImageStore()
            let document = try PackageIO.read(from: URL(fileURLWithPath: String(parts[0])), into: store)
            let canvas = document.canvasSize
            let scale = CGFloat(Self.width) / canvas.width
            let size = CGSize(width: (canvas.width * scale).rounded(), height: (canvas.height * scale).rounded())
            for span in parts[1].split(separator: ",") {
                let ends = span.split(separator: "-").compactMap { Int($0) }
                guard ends.count == 2 else { continue }
                for looks in StageFloors.glassLooks(in: document, from: ends[0], to: ends[1], size: size) {
                    for look in looks {
                        var without = document
                        for id in look.hide { without.updateLayer(id: id) { $0.isVisible = false } }
                        RealLightMemo.shared.letGo()
                        guard let a = renderer.render(document.drawn(atTimeMS: look.atMS), store: store, scale: scale)
                        else { continue }
                        RealLightMemo.shared.letGo()
                        guard let b = renderer.render(without.drawn(atTimeMS: look.atMS), store: store, scale: scale)
                        else { continue }
                        let w = a.width, h = a.height
                        let box = look.box.applying(CGAffineTransform(scaleX: CGFloat(w) / size.width,
                                                                      y: CGFloat(h) / size.height))
                        guard let read = StageFloors.glassRead(with: Self.grey(a, width: w, height: h),
                                                               without: Self.grey(b, width: w, height: h),
                                                               width: w, height: h,
                                                               box: box.insetBy(dx: box.width * 0.12,
                                                                                dy: box.height * 0.12))
                        else { continue }
                        guard read.judged else {
                            print("[glass-film] \(look.name) at \(look.atMS) ms: not judged, \(read)")
                            continue
                        }
                        print("[glass-film] \(URL(fileURLWithPath: String(parts[0])).lastPathComponent) "
                              + "\(look.name) at \(look.atMS) ms: \(read) reads as nothing \(read.readsAsNothing)")
                        break
                    }
                }
            }
        }
    }
}
