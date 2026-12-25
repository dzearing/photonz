import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// The line a tool is about to draw: one look for every tool, seen on any
/// surface, and its size beside it rather than on it. How it reads over a
/// face is `ModelerPreviewLineTests`' (PhotonzRender).
@Suite("Modelling view: the line about to be drawn")
struct ModelerPreviewMarkTests {
    static let camera = ModelerCamera.start
    static let ground = ModelerPlane(origin: .zero, normal: Vec3(0, 1, 0), u: Vec3(1, 0, 0))

    static func lines(_ marks: [ModelerMark], _ ink: ModelerMark.Ink) -> [[Vec3]] {
        marks.compactMap { if case .line(let run, ink, _, _, _) = $0 { run } else { nil } }
    }

    static func session(_ draft: ModelerDraft, tool: ModelerTool) -> ModelerSession {
        var session = ModelerSession(body: ModelerBody())
        session.setTool(tool)
        session.draft = draft
        return session
    }

    @Test("It is white on a dark edging, wider than an edge, every edging under every line")
    func look() throws {
        let runs = [[Vec3.zero, Vec3(1, 0, 0)], [Vec3(0, 0, 1), Vec3(1, 0, 1)]]
        let marks = ModelerMark.preview(runs)
        #expect(Self.lines(marks, .black) == runs && Self.lines(marks, .white) == runs)
        guard case .line(_, .black, let dark, let outer, _) = marks[0], case .line(_, .white, 1, let inner, _) = marks[2]
        else { return #expect(Bool(false), "\(marks)") }
        #expect(dark >= 0.8 && inner >= 2 && outer - inner >= 2)
        // A line that takes something away is the redline red, edged the same.
        #expect(Self.lines(ModelerMark.preview(runs, ink: .redline), .redline) == runs)
    }

    @Test("A shape that ends where it began is closed, give or take a rounding")
    func closed() {
        let circle = (0...96).map { Vec3(cos(Double($0) / 48 * .pi), 0, sin(Double($0) / 48 * .pi)) }
        #expect(circle.first != circle.last)
        for run in Self.lines(ModelerMark.preview([circle]), .white) { #expect(run.first == run.last && run.count == 97) }
    }

    @Test("Every tool that draws a line draws this one")
    func tools() throws {
        let to = Vec3(1, 0, 1)
        let drafts: [(ModelerTool, ModelerDraft)] = [
            (.line, .line(face: nil, plane: Self.ground, points: [.zero], to: to)),
            (.rectangle, .rectangle(face: nil, plane: Self.ground, from: .zero, to: to)),
            (.circle, .circle(face: nil, plane: Self.ground, centre: .zero, rim: to)),
            (.path, .path(face: nil, normal: nil, points: [.zero], to: to)),
            (.tape, .tape(.point(.zero), to: to)),
            (.protractor, .protractor(plane: Self.ground, centre: .zero, base: Vec3(1, 0, 0), to: to)),
            (.rotate, .rotate(plane: Self.ground, centre: .zero, base: Vec3(1, 0, 0), to: to)),
        ]
        for (tool, draft) in drafts {
            let marks = Self.session(draft, tool: tool).previewMarks(camera: Self.camera)
            #expect(!Self.lines(marks, .white).isEmpty, "\(tool)")
            #expect(Self.lines(marks, .white).count == Self.lines(marks, .black).count, "\(tool)")
            #expect(Self.lines(marks, .redline).isEmpty, "\(tool)")
        }
        #expect(ModelerSession(body: ModelerBody()).previewMarks(camera: Self.camera).isEmpty)
    }

    @Test("What the eraser would take is red")
    func eraser() throws {
        let body = try ModelerSoftenTests.box()
        var session = ModelerSession(body: body)
        session.setTool(.eraser)
        session.hoverEdge = try #require(ModelerSoftenTests.edge(body, Vec3(0, 1, 1), Vec3(1, 1, 1)))
        let marks = session.previewMarks(camera: Self.camera)
        #expect(Self.lines(marks, .redline).count == 1 && Self.lines(marks, .white).isEmpty)
    }

    // MARK: The size beside it

    static let view = CGRect(x: 0, y: 0, width: 1000, height: 700)
    static let tag = CGSize(width: 70, height: 21)

    static func rect(_ offset: CGSize, _ at: CGPoint) -> CGRect {
        CGRect(x: at.x + offset.width - tag.width / 2, y: at.y + offset.height - tag.height / 2, width: tag.width, height: tag.height)
    }

    static func crosses(_ rect: CGRect, _ runs: [[CGPoint]]) -> Bool {
        runs.contains { run in
            zip(run, run.dropFirst()).contains { a, b in
                (0...400).contains { i in
                    let t = Double(i) / 400
                    return rect.contains(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
                }
            }
        }
    }

    static func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> [CGPoint] {
        [CGPoint(x: x, y: y), CGPoint(x: x + w, y: y), CGPoint(x: x + w, y: y + h), CGPoint(x: x, y: y + h), CGPoint(x: x, y: y)]
    }

    @Test("With nothing in the way the size stays where it was asked for")
    func clear() {
        let asked = CGSize(width: 14, height: -16)
        #expect(ModelerTagPlace.offset(Self.tag, at: CGPoint(x: 400, y: 300), asked: asked, clearOf: [], in: Self.view) == asked)
    }

    @Test("The size never lies on the shape, whichever corner is in hand")
    func corners() {
        let shape = Self.box(300, 200, 260, 160)
        for at in shape.dropLast() + [CGPoint(x: 430, y: 200), CGPoint(x: 300, y: 280), CGPoint(x: 560, y: 300), CGPoint(x: 430, y: 356)] {
            let offset = ModelerTagPlace.offset(Self.tag, at: at, asked: CGSize(width: 14, height: -16), clearOf: [shape], in: Self.view)
            let rect = Self.rect(offset, at)
            #expect(!Self.crosses(rect.insetBy(dx: -4, dy: -4), [shape]), "\(at): \(rect)")
            #expect(Self.view.contains(rect))
            // Still beside the pointer.
            #expect(hypot(offset.width, offset.height) < 110, "\(offset)")
        }
    }

    @Test("It keeps clear of the snap hint and of the view's edge")
    func others() {
        let shape = Self.box(300, 2, 696, 160), at = CGPoint(x: 996, y: 2), hint = CGRect(x: 900, y: 30, width: 90, height: 18)
        let offset = ModelerTagPlace.offset(Self.tag, at: at, asked: CGSize(width: 14, height: -16), clearOf: [shape], and: [hint], in: Self.view)
        let rect = Self.rect(offset, at)
        #expect(!Self.crosses(rect, [shape]) && !rect.intersects(hint) && Self.view.contains(rect), "\(rect)")
    }

    @Test("It holds its side while that side is clear, so it does not hop as the shape grows")
    func steady() {
        var was: CGSize?
        var hops = 0
        for i in 0...200 {
            let shape = Self.box(300, 200, 40 + Double(i), 30 + Double(i) * 0.6)
            let at = shape[2]
            let offset = ModelerTagPlace.offset(Self.tag, at: at, asked: CGSize(width: 14, height: -16), clearOf: [shape], in: Self.view, was: was)
            if let was, was != offset { hops += 1 }
            was = offset
        }
        #expect(hops == 0)
    }

    @Test("Somewhere with no clear place it still answers, inside the view")
    func crowded() {
        let web = (0..<100).map { i in [CGPoint(x: Double(i) * 10, y: 0), CGPoint(x: Double(i) * 10, y: 700)] }
        let at = CGPoint(x: 990, y: 690)
        let rect = Self.rect(ModelerTagPlace.offset(Self.tag, at: at, asked: CGSize(width: 14, height: -16), clearOf: web, in: Self.view), at)
        #expect(Self.view.contains(rect), "\(rect)")
    }
}
