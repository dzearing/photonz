import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// A guide's card keeps off the clay being worked on (UX-PATTERNS D14): the
/// card of Sculpt a head hid the jaw and the neck it asked a person to size.
@Suite("Tutorials: a card beside clay")
struct TutorialClayCardTests {
    /// The modelling view of a 1440 x 900 window with its panel, and of the
    /// smallest window its bar fits in, both under the view's header.
    private static let views = [CGRect(x: 0, y: 62, width: 1175, height: 838), CGRect(x: 0, y: 62, width: 800, height: 370)]
    private static let heights: [CGFloat] = [118, 133]
    private static let sizes = zip(TutorialClayCard.widths, heights).map { CGSize(width: $0, height: $1) }

    private struct Stage {
        let view: CGRect
        var bar: CGRect { CGRect(x: view.midX - 388, y: view.maxY - 54, width: 776, height: 38) }
        var words: CGRect { CGRect(x: view.midX - 130, y: bar.minY - 40, width: 260, height: 30) }
        var cube: CGRect { CGRect(x: view.maxX - 96, y: view.minY + 10, width: 84, height: 72) }
        func tool(_ i: Int) -> CGRect { CGRect(x: bar.minX + 10 + CGFloat(i) * 88, y: bar.minY + 4, width: 84, height: 30) }
        /// A ball in the view's middle, half its height across, and lumps on it,
        /// each by its place and size in the ball's own radius.
        func clay(_ lumps: [(x: Double, y: Double, r: Double)] = []) throws -> [CGRect] {
            let unit = 0.25 * view.height
            var out: [CGRect] = []
            for (x, y, r) in [(0, 0, 1)] + lumps {
                for k in -20..<20 {
                    let t = (Double(k) + 0.5) / 20, half = (1 - t * t).squareRoot() * r * unit
                    out.append(CGRect(x: view.midX + x * unit - half, y: view.midY + (y + t * r) * unit - r * unit / 40, width: half * 2, height: r * unit / 20))
                }
            }
            return out
        }
        func place(_ anchor: CGRect, _ side: TutorialSide, _ clay: [CGRect], was: CGRect? = nil, more: [CGRect] = []) -> TutorialClayCard.Spot {
            TutorialClayCard.place(by: anchor, side: side, sizes: TutorialClayCardTests.sizes, view: view, bar: bar, clay: clay,
                                   taken: [bar, words, cube] + more, was: was)
        }
    }

    private static let jaw = (x: -0.75, y: 0.75, r: 0.45), neck = (x: 0.15, y: 1.1, r: 0.4)

    @Test("Over a ball, a jaw and a neck it covers nothing, at both ends of the window's size", arguments: views)
    func clearOfTheHead(view: CGRect) throws {
        let stage = Stage(view: view)
        for lumps in [[], [Self.jaw], [Self.jaw, Self.neck]] {
            let clay = try stage.clay(lumps)
            for i in 0..<8 {
                let spot = try stage.place(stage.tool(i), .above, clay), card = spot.placement.frame
                #expect(spot.isClear && TutorialClayCard.distance(card, to: clay) >= TutorialClayCard.air, "tool \(i), \(lumps.count) lumps")
                #expect(view.contains(card) && !card.intersects(stage.bar) && !card.intersects(stage.words) && !card.intersects(stage.cube))
            }
            let spot = try stage.place(stage.cube, .automatic, clay)
            #expect(spot.isClear && !spot.placement.frame.intersects(stage.cube))
        }
    }

    @Test("Where it was put for the jaw it is still clear of the jaw, so a drag never has to send it away")
    func roomToGrow() throws {
        for view in Self.views {
            let stage = Stage(view: view)
            let card = try stage.place(stage.tool(3), .above, stage.clay()).placement.frame
            #expect(TutorialClayCard.distance(card, to: try stage.clay([Self.jaw])) >= TutorialClayCard.near)
            let next = try stage.place(stage.tool(3), .above, stage.clay([Self.jaw]), was: card).placement.frame
            #expect(next == card, "it hopped between two steps")
            #expect(TutorialClayCard.distance(next, to: try stage.clay([Self.jaw, Self.neck])) >= TutorialClayCard.near)
        }
    }

    @Test("Its beak is on its tool when it stands over it, and it has none in a corner")
    func honestBeak() throws {
        let stage = Stage(view: Self.views[0])
        let over = try stage.place(stage.tool(0), .above, [])
        #expect(over.placement.frame.minX + (over.placement.beakOffset ?? 0) == stage.tool(0).midX)
        let corner = try stage.place(stage.tool(4), .above, stage.clay())
        #expect(corner.placement.beakOffset == nil)
    }

    @Test("Narrower only where the wide one has nowhere to go")
    func narrow() throws {
        #expect(try Stage(view: Self.views[0]).place(CGRect(x: 500, y: 850, width: 84, height: 30), .above, Stage(view: Self.views[0]).clay()).size == 0)
        let small = Stage(view: Self.views[1])
        #expect(try small.place(small.tool(3), .above, small.clay([Self.jaw])).size == 1)
    }

    @Test("Clay that fills the view: it covers the least it can and says so")
    func full() throws {
        let stage = Stage(view: Self.views[0])
        let spot = try stage.place(stage.tool(3), .above, [stage.view])
        #expect(!spot.isClear && !spot.placement.frame.intersects(stage.bar))
    }

    @Test("It gives way to an open popover")
    func popover() throws {
        let stage = Stage(view: Self.views[0]), clay = try stage.clay([Self.jaw, Self.neck])
        let grid = CGRect(x: 640, y: 420, width: 400, height: 400)
        let spot = try stage.place(stage.tool(7), .above, clay, more: [grid])
        #expect(!spot.placement.frame.intersects(grid) && spot.isClear)
    }

    @Test("A step about the whole view has a card, off the clay, and so has one in a view with no room at all", arguments: views)
    func alwaysACard(view: CGRect) throws {
        let stage = Stage(view: view), clay = try stage.clay([Self.jaw, Self.neck])
        let spot = stage.place(view, .automatic, clay, was: CGRect(x: 12, y: 90, width: 240, height: 118))
        #expect(spot.isClear && spot.placement.beakOffset == nil && view.contains(spot.placement.frame))
        #expect(!stage.place(view, .automatic, clay, more: [view]).isClear)
        let slit = TutorialClayCard.place(by: stage.tool(3), side: .above, sizes: Self.sizes, view: CGRect(x: 0, y: 0, width: 200, height: 60), bar: nil, clay: [], taken: [])
        #expect(slit.placement.frame.width == 240)
    }

    @Test("The outline is the clay as it is seen: a ball's corners are free, and its edge is where it is drawn")
    func outline() throws {
        let size = CGSize(width: 1000, height: 800)
        let camera = ModelerCamera(target: .zero, yaw: 0.4, pitch: 0.3, distance: 3)
        var out = ClayOutline(in: size)
        out.add(try .ball(at: .zero, radius: 0.5, detail: 0.03), from: camera)
        let rects = out.rects, box = rects.reduce(CGRect.null) { $0.union($1) }
        let middle = try #require(camera.project(.zero, in: size))
        #expect(abs(box.midX - middle.x) < 4 && abs(box.width - box.height) < 24, "\(box)")
        let corner = CGRect(x: box.minX, y: box.minY, width: box.width * 0.12, height: box.height * 0.12)
        #expect(TutorialClayCard.distance(corner, to: rects) > 0)
        #expect(TutorialClayCard.distance(CGRect(x: middle.x, y: middle.y, width: 1, height: 1), to: rects) == 0)
        // A ring as wide as the ball is as wide on screen, and a handle is where it is.
        var hand = ClayOutline(in: size)
        hand.add(ring: .zero, radius: 0.5, from: camera)
        let ring = try #require(hand.rects.first)
        #expect(hand.rects.count == 1 && abs(ring.midX - middle.x) < 0.01 && abs(ring.width - box.width) < 24, "\(ring) \(box)")
    }
}
