import CoreGraphics
import Foundation
import Testing
@testable import PhotonzCore

/// add_shot: one beat of a reel from a screenshot in one call
/// (task `a-sizzle-reel-made-in-photonz-itself-not-as-an-h`).
@Suite("A reel's beat in one call")
struct AgentShotTests {

    static let canvas = CGSize(width: 1920, height: 1080)
    static let shot = CGSize(width: 3456, height: 2234)

    /// A 12 second video with one screenshot already on it, as add_clip
    /// lands one: fitted to the frame for five seconds from `atMS`.
    static func video(pictures: Int = 1) -> (PhotonzDocument, [UUID]) {
        var layers: [Layer] = []
        for index in 0..<pictures {
            var picture = Layer(name: "screenshot-\(index + 1)", content: .image(ImageRef(pixelSize: shot)),
                                frame: CGRect(x: 125, y: 0, width: 1671, height: 1080))
            picture.time = LayerTime(inMS: index * 4000, outMS: index * 4000 + 4000)
            layers.append(picture)
        }
        var document = PhotonzDocument(canvasSize: canvas, layers: layers)
        document.durationMS = 12000
        return (document, layers.map(\.id))
    }

    static func call(_ json: String) throws -> AgentShot {
        guard case .addShot(_, let call) = try AgentTools.request(
            tool: "add_shot", arguments: AgentJSON.parse(Data(json.utf8))).get() else {
            throw AgentToolError("not add_shot")
        }
        return call
    }

    // MARK: - The call

    @Test("add_shot is read into a shot: the screenshot, the beat, the focus, the words and the clicks")
    func reads() throws {
        let call = try Self.call("""
            {"path": "/tmp/a.png", "seconds": 4, "lengthSeconds": 4, "focus": {"x": 10, "y": 20, "width": 900, "height": 600},
             "side": "left", "headline": "Every pane", "line": "One list", "clicks": [{"x": 50, "y": 60}, {"x": 70, "y": 80, "seconds": 6.5}]}
            """)
        #expect(call.source == .path("/tmp/a.png"))
        #expect(call.atMS == 4000 && call.lengthMS == 4000)
        #expect(call.focus == CGRect(x: 10, y: 20, width: 900, height: 600))
        #expect(call.side == .left && call.headline == "Every pane" && call.line == "One list")
        #expect(call.clicks == [AgentShotClick(x: 50, y: 60), AgentShotClick(x: 70, y: 80, atMS: 6500)])
        #expect(call.lit)
        #expect(try Self.call(#"{"historyIndex": 2, "seconds": 0, "lengthSeconds": 3}"#).source == .history(index: 2))
        for bad in [
            #"{"seconds": 0, "lengthSeconds": 3}"#,
            #"{"path": "/a.png", "historyIndex": 1, "seconds": 0, "lengthSeconds": 3}"#,
            #"{"path": "/a.png", "seconds": 0, "lengthSeconds": 0.2}"#,
            #"{"path": "/a.png", "seconds": 0, "lengthSeconds": 3, "side": "up"}"#,
            #"{"path": "/a.png", "seconds": 0, "lengthSeconds": 3, "clicks": [{"x": 1, "y": 1, "seconds": 9}]}"#,
            #"{"path": "/a.png", "seconds": 0, "lengthSeconds": 3, "focus": {"x": 1, "y": 1}}"#,
        ] {
            guard case .failure(let error) = AgentTools.request(tool: "add_shot", arguments: try AgentJSON.parse(Data(bad.utf8))) else {
                Issue.record("accepted \(bad)"); continue
            }
            #expect(error.message.hasPrefix("add_shot"))
        }
    }

    @Test("add_shot is on the tool list an agent is handed")
    func listed() {
        #expect(AgentTools.all.contains { $0.name == "add_shot" })
    }

    // MARK: - The layout

    @Test("The screen keeps the focus's shape, fills its side, and leaves the other side to the words")
    func layout() throws {
        let focus = CGRect(x: 0, y: 80, width: 1200, height: 1400)
        let right = ShotLayout.plan(canvas: Self.canvas, pictureSize: Self.shot, focus: focus, side: .right,
                                    headline: "Every window, one list", line: "Rename or close from the sidebar", lit: true)
        #expect(abs(right.box.width / right.box.height - focus.width / focus.height) < 0.01)
        #expect(right.box.minX > Self.canvas.width * 0.35 && right.box.maxX <= Self.canvas.width)
        #expect(right.box.minY >= 0 && right.box.maxY <= Self.canvas.height)
        #expect(right.textOrigin.x + right.textWidth < right.box.minX)
        #expect(right.headlineSize >= 75 && right.lineSize >= 30)
        #expect(right.lineTop > right.textOrigin.y)
        let left = ShotLayout.plan(canvas: Self.canvas, pictureSize: Self.shot, focus: focus, side: .left,
                                   headline: "Every window, one list", line: nil, lit: true)
        #expect(left.box.maxX < Self.canvas.width * 0.65 && left.textOrigin.x > left.box.maxX)
        #expect(left.swing.settle > 0 && right.swing.settle < 0)
        let middle = ShotLayout.plan(canvas: Self.canvas, pictureSize: Self.shot, focus: nil, side: .center,
                                     headline: "Panes side by side", line: nil, lit: false)
        #expect(middle.textAlignment == "center" && middle.textOrigin.y < middle.box.minY)
        #expect(middle.depth == 0 && right.depth > 0)
        // However it is turned and pushed in, the screen stays inside the
        // frame: a wide panel on the left once ran off its near edge.
        for side in ShotSide.allCases where side != .close {
            for focus in [CGRect(x: 300, y: 60, width: 1800, height: 1000), CGRect(x: 0, y: 60, width: 760, height: 1500), nil] {
                let plan = ShotLayout.plan(canvas: Self.canvas, pictureSize: Self.shot, focus: focus, side: side,
                                           headline: "Every pane reports in", line: "Goal and status", lit: true)
                for pose in plan.poses {
                    let seen = try #require(ShotLayout.seenBounds(of: plan.box, turn: pose, canvas: Self.canvas))
                    #expect(CGRect(origin: .zero, size: Self.canvas).contains(seen), "\(side) \(String(describing: focus)): \(seen)")
                }
            }
        }
        // A focus outside the picture falls back to the whole of it.
        let lost = ShotLayout.plan(canvas: Self.canvas, pictureSize: Self.shot, focus: CGRect(x: 9000, y: 0, width: 10, height: 10),
                                   side: .right, headline: nil, line: nil, lit: true)
        #expect(lost.crop == CGRect(origin: .zero, size: Self.shot))
    }

    @Test("A close shot stands big and runs off the frame's bottom edge, under words at the top left it never covers")
    func closeLayout() throws {
        let focus = CGRect(x: 300, y: 60, width: 1800, height: 1000)
        let words = (headline: "Every pane reports in", line: "Goal and status")
        let close = ShotLayout.plan(canvas: Self.canvas, pictureSize: Self.shot, focus: focus, side: .close,
                                    headline: words.headline, line: words.line, lit: true)
        let right = ShotLayout.plan(canvas: Self.canvas, pictureSize: Self.shot, focus: focus, side: .right,
                                    headline: words.headline, line: words.line, lit: true)
        // Big, though kept whole in the frame once settled (it stood 1.4
        // times the side's screen when it ran its bottom off the frame).
        #expect(close.box.width > right.box.width * 1.25)
        #expect(close.textAlignment == "left" && close.textOrigin.x < Self.canvas.width * 0.1)
        #expect(close.textOrigin.y < Self.canvas.height * 0.15)
        #expect(abs(close.box.midX - Self.canvas.width / 2) < Self.canvas.width * 0.08)
        // The words' bottom: the line set under the headline.
        let wordsBottom = close.lineTop + ShotLayout.height(of: words.line, size: close.lineSize, width: close.textWidth, leading: 1.25)
        var bleeds = false
        for focus in [focus, CGRect(x: 0, y: 60, width: 760, height: 1500), nil] {
            let plan = ShotLayout.plan(canvas: Self.canvas, pictureSize: Self.shot, focus: focus, side: .close,
                                       headline: words.headline, line: words.line, lit: true)
            let bottom = plan.lineTop + ShotLayout.height(of: words.line, size: plan.lineSize, width: plan.textWidth, leading: 1.25)
            for pose in plan.poses {
                let seen = try #require(ShotLayout.seenBounds(of: plan.box, turn: pose, canvas: Self.canvas))
                // Never over the words, never off the sides.
                #expect(seen.minY > bottom, "\(String(describing: focus)): \(seen) under words ending \(bottom)")
                #expect(seen.minX >= 0 && seen.maxX <= Self.canvas.width, "\(String(describing: focus)): \(seen)")
                if seen.maxY > Self.canvas.height { bleeds = true }
            }
        }
        #expect(bleeds)
        #expect(wordsBottom < close.box.minY)
        // Settled, the whole focus is in the frame: what the agent framed at
        // its bottom (a headline inside the screenshot) was cut off for the
        // whole beat, and every judge of round 16 named it (2026-12-08).
        // Only the slow push at the end carries it past the bottom edge.
        for focus in [focus, CGRect(x: 600, y: 600, width: 1520, height: 940), nil] {
            let plan = ShotLayout.plan(canvas: Self.canvas, pictureSize: Self.shot, focus: focus, side: .close,
                                       headline: words.headline, line: words.line, lit: true)
            let settled = try #require(ShotLayout.seenBounds(of: plan.box, turn: plan.poses[1], canvas: Self.canvas))
            #expect(settled.maxY <= Self.canvas.height + 2, "\(String(describing: focus)): settled to \(settled.maxY)")
        }
        // It moves through the whole beat: a glide across as it pushes in.
        #expect(close.swing.from != close.swing.end && close.tip.settle > 0)
    }

    @Test("A close shot never stretches its screenshot past its sharp size, and a small focus is not given a close turn")
    func closeStaysSharp() throws {
        // A small dialog, 600 pixels wide: big across the frame it would be
        // drawn at three times its pixels and read soft (the sizzle skill's
        // third eval, 2026-12-08: a code card "soft and upscaled").
        let dialog = CGRect(x: 400, y: 300, width: 600, height: 420)
        let close = ShotLayout.plan(canvas: Self.canvas, pictureSize: Self.shot, focus: dialog, side: .close,
                                    headline: "One card", line: "Every step", lit: true)
        #expect(close.sharpZoom(canvas: Self.canvas) >= 1 / ShotLayout.softestStretch - 0.01,
                "seen \(close.box.width) wide at its end from \(dialog.width) pixels")
        // A big panel, 1800 pixels wide, still stands big.
        let panel = ShotLayout.plan(canvas: Self.canvas, pictureSize: Self.shot, focus: CGRect(x: 300, y: 60, width: 1800, height: 1000),
                                    side: .close, headline: "One card", line: nil, lit: true)
        #expect(panel.box.width > Self.canvas.width * 0.6)
        // Left to choose, the small dialog's close turn stands at the right.
        #expect(ShotLayout.usualSide(number: 3, crop: dialog, canvas: Self.canvas) == .right)
        #expect(ShotLayout.usualSide(number: 3, crop: CGRect(x: 0, y: 0, width: 1800, height: 1000), canvas: Self.canvas) == .close)
        // A retina panel at the side has room to be dived into before it
        // goes soft; the same panel captured at half the pixels has less.
        let side = ShotLayout.plan(canvas: Self.canvas, pictureSize: Self.shot, focus: CGRect(x: 0, y: 0, width: 1800, height: 1200),
                                   side: .right, headline: "A", line: nil, lit: true)
        let half = ShotLayout.plan(canvas: Self.canvas, pictureSize: CGSize(width: 1728, height: 1117),
                                   focus: CGRect(x: 0, y: 0, width: 900, height: 600), side: .right, headline: "A", line: nil, lit: true)
        #expect(side.sharpZoom(canvas: Self.canvas) > 1.4)
        #expect(half.sharpZoom(canvas: Self.canvas) < side.sharpZoom(canvas: Self.canvas) * 0.6)
    }

    @Test("A focus too wide to read is narrowed about its click until its type reads, and a readable one is left alone")
    func narrowsAWholePage() throws {
        // Round 15's private brief: a whole web page (0.71 of a 3456 pixel
        // capture) as the focus stood at about 0.8 frame points a point and
        // every judge called it tiny.
        let page = CGRect(x: 0.145 * 3456, y: 0.205 * 1770, width: 0.71 * 3456, height: 0.795 * 1770)
        let size = CGSize(width: 3456, height: 1770)
        let click = CGPoint(x: 0.639 * 3456, y: 0.312 * 1770)
        let asked = ShotLayout.plan(canvas: Self.canvas, pictureSize: size, focus: page, side: .right,
                                    headline: "Every project, one home", line: "Code on one page", lit: true)
        #expect(asked.shownScale < ShotLayout.readableScale)
        let narrowed = try #require(ShotLayout.readableFocus(canvas: Self.canvas, pictureSize: size, focus: page, side: .right,
                                                             headline: "Every project, one home", line: "Code on one page",
                                                             lit: true, clicks: [click]))
        #expect(page.contains(narrowed) && narrowed.contains(click))
        // It keeps the left edge rows start at, as far as the click allows.
        #expect(abs(narrowed.minX - page.minX) < 1 || narrowed.maxX - click.x <= page.width * 0.04 + 1,
                "\(narrowed) for a click at \(click)")
        let leftClick = CGPoint(x: page.minX + page.width * 0.4, y: page.minY + page.height * 0.3)
        let keepsLeft = try #require(ShotLayout.readableFocus(canvas: Self.canvas, pictureSize: size, focus: page, side: .right,
                                                              headline: nil, line: nil, lit: true, clicks: [leftClick]))
        #expect(abs(keepsLeft.minX - page.minX) < 1)
        #expect(abs(narrowed.width / narrowed.height - page.width / page.height) < 0.01, "keeps the focus's shape")
        #expect(narrowed.width >= page.width * ShotLayout.narrowestShare - 1)
        let shown = ShotLayout.plan(canvas: Self.canvas, pictureSize: size, focus: narrowed, side: .right,
                                    headline: "Every project, one home", line: "Code on one page", lit: true)
        #expect(shown.shownScale >= ShotLayout.readableScale, "shown at \(shown.shownScale)")
        // Presses far apart are all kept, even if the type then reads smaller.
        let apart = [CGPoint(x: page.minX + 40, y: page.minY + 40), CGPoint(x: page.maxX - 40, y: page.midY)]
        let wide = ShotLayout.readableFocus(canvas: Self.canvas, pictureSize: size, focus: page, side: .right,
                                            headline: nil, line: nil, lit: true, clicks: apart)
        if let wide { for point in apart { #expect(wide.contains(point)) } }
        // A panel that already reads is not touched.
        #expect(ShotLayout.readableFocus(canvas: Self.canvas, pictureSize: Self.shot, focus: CGRect(x: 0, y: 80, width: 1200, height: 1400),
                                         side: .right, headline: "Every window, one list", line: nil, lit: true, clicks: []) == nil)

        // Framing it says so, and crops to the narrowed part.
        var (document, ids) = Self.video()
        let (framed, _) = try document.agentFrameShot(
            AgentShot(source: .path("/a.png"), atMS: 0, lengthMS: 4000, focus: nil, side: .right, headline: "All of it"),
            picture: ids[0]).get()
        let crop = try #require(document.layer(id: ids[0])?.crop)
        #expect(crop.width < Self.shot.width && framed.narrowed != nil)
    }

    @Test("A strip asked to stand beside its words is grown taller inside the screenshot, and stands bigger for it")
    func growsAStripBesideWords() throws {
        // Round 17's private brief: 0.585 by 0.33 of a 3456 by 1770 capture,
        // on the left, stood a thin strip in a void.
        let size = CGSize(width: 3456, height: 1770)
        let strip = CGRect(x: 0.3 * 3456, y: 0.41 * 1770, width: 0.585 * 3456, height: 0.33 * 1770)
        let grown = try #require(ShotLayout.grownStrip(pictureSize: size, focus: strip, side: .left))
        #expect(grown.minX == strip.minX && grown.width == strip.width)
        #expect(grown.contains(CGPoint(x: strip.midX, y: strip.midY)) && grown.height > strip.height)
        #expect(CGRect(origin: .zero, size: size).contains(grown))
        let before = ShotLayout.plan(canvas: Self.canvas, pictureSize: size, focus: strip, side: .left,
                                     headline: "Docs beside the code", line: nil, lit: true)
        let after = ShotLayout.plan(canvas: Self.canvas, pictureSize: size, focus: grown, side: .left,
                                    headline: "Docs beside the code", line: nil, lit: true)
        #expect(after.box.height > before.box.height * 1.6, "\(before.box) -> \(after.box)")
        // A strip in the middle, and a panel beside words, are left alone.
        #expect(ShotLayout.grownStrip(pictureSize: size, focus: strip, side: .center) == nil)
        #expect(ShotLayout.grownStrip(pictureSize: size, focus: CGRect(x: 0, y: 0, width: 1200, height: 900), side: .left) == nil)
    }

    @Test("Left to choose, beats take turns right, left and close, and a wide focus stands in the middle")
    func usualSides() {
        let panel = CGRect(x: 0, y: 0, width: 1200, height: 1000)
        #expect((1...6).map { ShotLayout.usualSide(number: $0, crop: panel) } == [.right, .left, .close, .right, .left, .close])
        let strip = CGRect(x: 0, y: 0, width: 2400, height: 700)
        #expect(ShotLayout.usualSide(number: 1, crop: strip) == .center)
        #expect(ShotLayout.usualSide(number: 3, crop: strip) == .center)
        // A tall sidebar run off the frame's bottom loses most of what it
        // shows: its close turn stands at the right instead.
        let sidebar = CGRect(x: 0, y: 0, width: 700, height: 1500)
        #expect(ShotLayout.usualSide(number: 3, crop: sidebar) == .right)
    }

    // MARK: - Framing

    @Test("Framing crops the picture to the focus, rounds it, and keys it arriving and settling turned to the middle")
    func frames() throws {
        var (document, ids) = Self.video()
        let focus = CGRect(x: 0, y: 80, width: 1200, height: 1400)
        let call = AgentShot(source: .path("/a.png"), atMS: 0, lengthMS: 4000, focus: focus,
                             headline: "Every window, one list")
        let (framed, _) = try document.agentFrameShot(call, picture: ids[0]).get()
        let layer = try #require(document.layer(id: ids[0]))
        #expect(layer.crop == focus)
        #expect(layer.frame == framed.box)
        #expect(layer.style.cornerRadius > 0)
        #expect(layer.name == "Shot 1: Every window, one list" && framed.side == "right")
        let keyed = Set((layer.motions ?? []).map(\.property))
        #expect(keyed.isSuperset(of: [.rotationY, .rotationX, .depth]))
        // Turned toward the middle at every moment, more at the start than settled.
        let early = try #require(document.drawn(atTimeMS: 0).layers.first { $0.id == ids[0] }?.turn3D)
        let late = try #require(document.drawn(atTimeMS: 3900).layers.first { $0.id == ids[0] }?.turn3D)
        #expect(early.rotationY < late.rotationY && late.rotationY < 0)
        #expect(early.depth < late.depth)
    }

    @Test("A focus and clicks given as fractions of the screenshot land where the same pixels would")
    func fractions() throws {
        var (inPixels, a) = Self.video()
        var (inFractions, b) = Self.video()
        let w = Self.shot.width, h = Self.shot.height
        let pixels = AgentShot(source: .path("/a.png"), atMS: 0, lengthMS: 4000,
                               focus: CGRect(x: w * 0.25, y: h * 0.1, width: w * 0.5, height: h * 0.6),
                               clicks: [AgentShotClick(x: w * 0.5, y: h * 0.4)])
        var fraction = pixels
        fraction.focus = CGRect(x: 0.25, y: 0.1, width: 0.5, height: 0.6)
        fraction.clicks = [AgentShotClick(x: 0.5, y: 0.4)]
        fraction.fractions = true
        let (one, _) = try inPixels.agentFrameShot(pixels, picture: a[0]).get()
        let (two, _) = try inFractions.agentFrameShot(fraction, picture: b[0]).get()
        #expect(inPixels.layer(id: a[0])?.crop == inFractions.layer(id: b[0])?.crop)
        #expect(one.box == two.box && one.clicks == two.clicks)
        guard case .failure = AgentTools.request(tool: "add_shot", arguments: try AgentJSON.parse(Data(
            #"{"path": "/a.png", "seconds": 0, "lengthSeconds": 3, "units": "fraction", "focus": {"x": 10, "y": 1, "width": 900, "height": 600}}"#.utf8)))
        else { Issue.record("a fraction focus in pixels was accepted"); return }
    }

    @Test("A beat's words are white with a firm shadow over a moving backdrop, and keep a dark ink's own look")
    func wordsReadOverTheBackdrop() throws {
        // The reel-cost eval (2026-12-08): lines in a pale grey with the soft
        // shadow read 3.9 to 4.4:1 over a bright backdrop against watch's
        // 4.5, and every agent spent four or five set_layer calls on them.
        var (document, ids) = Self.video()
        let (_, calls) = try document.agentFrameShot(
            AgentShot(source: .path("/a.png"), atMS: 0, lengthMS: 4000, headline: "One", line: "Two words"), picture: ids[0]).get()
        let words = calls.filter { $0.tool == "add_text" }
        #expect(words.count == 2)
        for call in words {
            #expect(call.arguments["color"]?.stringValue == "#FFFFFF")
            let shadow = try #require(call.shadow?.objectValue)
            #expect((shadow["opacity"]?.doubleValue ?? 0) >= 0.7)
            // What it hands on is a shadow set_layer takes.
            guard case .success = AgentTools.request(tool: "set_layer", arguments: .object(
                ["layer": .string(UUID().uuidString), "shadow": .object(shadow)])) else {
                Issue.record("set_layer refused the shadow"); return
            }
        }
        // Dark words on a light backdrop keep their ink and no dark shadow.
        var (light, more) = Self.video()
        var dark = AgentShot(source: .path("/a.png"), atMS: 0, lengthMS: 4000, headline: "One", line: "Two words")
        dark.textColorHex = "#111111"
        let (_, darkCalls) = try light.agentFrameShot(dark, picture: more[0]).get()
        #expect(darkCalls.filter { $0.tool == "add_text" }.allSatisfy { $0.arguments["color"]?.stringValue == "#111111" && $0.shadow == nil })
    }

    @Test("A beat that starts where the last beat's screen ends goes on that screen's track, never after its words")
    func shotsShareATrack() throws {
        // make_reel, 2026-12-08: beat 4's screenshot landed on the track
        // where beat 3's line ended, so no cut joined the two screens and the
        // dissolve asked for between them went onto the line.
        var doc = PhotonzDocument.emptyVideo(size: Self.canvas, lengthMS: 12_000)
        let screens = doc.addTrack(.video)
        let words = doc.addTrack(.video, at: 0)
        var picture = Layer(name: "Shot 1", content: .image(ImageRef(pixelSize: Self.shot)),
                            frame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        picture.time = LayerTime(inMS: 0, outMS: 4000)
        let pictureLanding = doc.clipLanding(kind: .video, lengthMS: 4000, atMS: 0, over: .onto(screens), edit: .overwrite)
        #expect(doc.land(picture, at: pictureLanding) != nil)
        var line = Layer(name: "Shot 1 line", content: .text(TextContent(string: "Every pane")),
                         frame: CGRect(x: 100, y: 100, width: 800, height: 60))
        line.time = LayerTime(inMS: 0, outMS: 4000)
        let lineLanding = doc.clipLanding(kind: .video, lengthMS: 4000, atMS: 0, over: .onto(words), edit: .overwrite)
        #expect(doc.land(line, at: lineLanding) != nil)
        #expect(doc.agentShotTrack(atMS: 4000) == screens)
        #expect(doc.agentShotTrack(atMS: 4001) == screens, "a millisecond of rounding")
        #expect(doc.agentShotTrack(atMS: 6000) == nil)
        #expect(doc.agentShotTrack(atMS: 0) == nil)
    }

    @Test("Shots take turns right, left and close, and the light is asked for once")
    func takesTurns() throws {
        var (document, ids) = Self.video(pictures: 3)
        let (first, firstCalls) = try document.agentFrameShot(
            AgentShot(source: .path("/a.png"), atMS: 0, lengthMS: 4000, headline: "One"), picture: ids[0]).get()
        #expect(firstCalls.contains { $0.tool == "set_light" })
        document.light = SceneLight()
        let (second, secondCalls) = try document.agentFrameShot(
            AgentShot(source: .path("/b.png"), atMS: 4000, lengthMS: 4000, headline: "Two"), picture: ids[1]).get()
        #expect(first.side == "right" && second.side == "left")
        #expect(second.name.hasPrefix("Shot 2"))
        #expect(!secondCalls.contains { $0.tool == "set_light" })
        let (third, _) = try document.agentFrameShot(
            AgentShot(source: .path("/c.png"), atMS: 8000, lengthMS: 4000, headline: "Three"), picture: ids[2]).get()
        #expect(third.side == "close")
    }

    @Test("Each beat's pointer is its own, so it is gone a moment after its press rather than parked on the words")
    func pointerPerBeat() throws {
        var (document, ids) = Self.video(pictures: 2)
        _ = try document.addPointer(clicks: [PointerRigClick(atMS: 1500, point: CGPoint(x: 900, y: 500))]).get()
        #expect(!document.pointerLayers.isEmpty)
        let (_, calls) = try document.agentFrameShot(
            AgentShot(source: .path("/b.png"), atMS: 4000, lengthMS: 4000, headline: "Two",
                      clicks: [AgentShotClick(x: 1700, y: 900)]), picture: ids[1]).get()
        let pointer = try #require(calls.first { $0.tool == "add_pointer" })
        #expect(pointer.arguments["layer"] == nil, "a new pointer, not the last beat's")
        // A pointer leaves soon after its last release, whatever comes next.
        let rig = try #require(document.pointerLayers.last?.pointer)
        let gone = try #require(rig.span).outMS
        #expect(gone - 1500 <= PointerRig.releaseMS + PointerRig.holdAfterMS)
    }

    @Test("Every call it hands on is one the tools accept")
    func followUpsParse() throws {
        var (document, ids) = Self.video()
        let (_, calls) = try document.agentFrameShot(
            AgentShot(source: .path("/a.png"), atMS: 0, lengthMS: 4000, headline: "Every pane reports in",
                      line: "Goal, prompt and status", clicks: [AgentShotClick(x: 1700, y: 900)]),
            picture: ids[0]).get()
        #expect(calls.map(\.tool) == ["add_text", "add_text", "set_light", "add_pointer"])
        for call in calls {
            guard case .success = AgentTools.request(tool: call.tool, arguments: call.arguments) else {
                Issue.record("\(call.tool) refused \(call.arguments)"); continue
            }
        }
    }

    @Test("A press lands on the spot it names in the screenshot, wherever the turn has carried it then")
    func clicksLandOnTheSpot() throws {
        var (document, ids) = Self.video()
        let focus = CGRect(x: 400, y: 300, width: 1600, height: 1000)
        let spots = [AgentShotClick(x: 600, y: 500), AgentShotClick(x: 1800, y: 1200), AgentShotClick(x: 1000, y: 800, atMS: 600)]
        let (framed, _) = try document.agentFrameShot(
            AgentShot(source: .path("/a.png"), atMS: 0, lengthMS: 4000, focus: focus, clicks: spots), picture: ids[0]).get()
        #expect(framed.clicks.count == 3)
        #expect(framed.clicks[2].seconds == 0.6)
        let projection = document.projection
        for (spot, click) in zip(spots, framed.clicks) {
            let ms = Int((click.seconds * 1000).rounded())
            let drawn = try #require(document.drawn(atTimeMS: ms).layers.first { $0.id == ids[0] })
            let box = drawn.frame
            let onBox = CGPoint(x: box.minX + (spot.x - focus.minX) / focus.width * box.width,
                                y: box.minY + (spot.y - focus.minY) / focus.height * box.height)
            let affine = try #require(drawn.spaceAffine())
            let seen = try #require(projection.project(affine.apply(Point3D(x: onBox.x, y: onBox.y, z: 0))))
            // The pointer stands just in front of the screen: where its tip
            // is put is seen bigger by the same camera.
            let pointerDepth = ShotLayout.plan(canvas: Self.canvas, pictureSize: Self.shot, focus: focus, side: .right,
                                               headline: nil, line: nil, lit: true).depth + ShotLayout.pushBy + 6
            let tip = try #require(projection.project(Point3D(x: click.x, y: click.y, z: pointerDepth)))
            #expect(abs(tip.x - seen.x) < 1.5 && abs(tip.y - seen.y) < 1.5, "at \(click.seconds) s: \(tip) vs \(seen)")
        }
    }

    @Test("A shot is refused off a video, and a click outside the screenshot is named")
    func refusals() throws {
        var (document, ids) = Self.video()
        let outside = AgentShot(source: .path("/a.png"), atMS: 0, lengthMS: 4000, clicks: [AgentShotClick(x: 9000, y: 10)])
        guard case .failure(let error) = document.agentFrameShot(outside, picture: ids[0]) else {
            Issue.record("took a click outside"); return
        }
        #expect(error.message.contains("outside the screenshot"))
        #expect(document.layer(id: ids[0])?.name == "screenshot-1")
        var still = document
        still.durationMS = nil
        still.layers = still.layers.map { var layer = $0; layer.time = nil; return layer }
        guard case .failure = still.agentFrameShot(AgentShot(source: .path("/a.png"), atMS: 0, lengthMS: 4000),
                                                    picture: ids[0]) else {
            Issue.record("framed a shot on a picture"); return
        }
    }
}
