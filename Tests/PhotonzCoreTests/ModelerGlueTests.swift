import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// The film that says whether what is drawn over a model moves with it
/// (`ModelerGlue`), on made pictures whose drift is known.
@Suite("Marks over a model, against the model, read off a film")
struct ModelerGlueTests {
    static let width = 400, height = 300

    /// A green block and a mark on it, each at a place of its own.
    static func frame(model: Double, mark: Double, colour: (b: UInt8, g: UInt8, r: UInt8) = (255, 122, 0),
                      cube: Double = 0) -> ModelerGlueFrame {
        var bytes = [UInt8](repeating: 33, count: width * height * 4)
        // Each pixel by how much of it the box covers, as a picture is drawn.
        func fill(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, _ c: (b: UInt8, g: UInt8, r: UInt8)) {
            for y in max(0, Int(y0))...min(height - 1, Int(y1)) {
                for x in max(0, Int(x0))...min(width - 1, Int(x1)) {
                    let a = max(0, min(x1, Double(x) + 1) - max(x0, Double(x))) * max(0, min(y1, Double(y) + 1) - max(y0, Double(y)))
                    let at = (y * width + x) * 4
                    for (k, v) in [c.b, c.g, c.r].enumerated() {
                        bytes[at + k] = UInt8((Double(bytes[at + k]) * (1 - a) + Double(v) * a).rounded())
                    }
                }
            }
        }
        fill(60 + model, 80, 200 + model, 200, (60, 180, 50))
        fill(100 + mark, 90, 104 + mark, 190, colour)
        fill(340 + cube, 20, 360 + cube, 40, (200, 200, 200))
        return bytes.withUnsafeBytes {
            ModelerGlueFrame(bgra: $0, bytesPerRow: width * 4, width: width, height: height,
                             view: CGRect(x: 0, y: 0, width: 320, height: 300), cube: CGRect(x: 330, y: 0, width: 60, height: 60))
        }
    }

    static let steps = (0...30).map { Double($0) * 3 }
    static let track = ModelerGlueTrack(poses: steps.map { frame(model: $0, mark: $0, cube: $0 / 5) })
    static let places = steps.map { CGPoint(x: $0, y: 0) }

    private func gap(_ frame: ModelerGlueFrame, _ mark: ModelerGlueMark = .picks) throws -> Double {
        let m = try #require(Self.track.model(frame)?.value(Self.places)), o = try #require(Self.track.mark(mark, frame)?.value(Self.places))
        return o.x - m.x
    }

    @Test("A mark that moves with the model reads as no gap, between the poses too", arguments: [0.0, 10, 31.5, 44.25, 88])
    func glued(at x: Double) throws {
        let read = try gap(Self.frame(model: x, mark: x))
        #expect(abs(read) < 0.2, "\(read)")
    }

    @Test("A mark ahead of the model or behind it reads as that many points", arguments: [-14.0, -3, -1, 1, 2.5, 9])
    func drifting(by d: Double) throws {
        let read = try gap(Self.frame(model: 40, mark: 40 + d))
        // A mark hides some of the model, which reads a little its way.
        #expect(abs(read - d) < 0.4, "\(read)")
    }

    @Test("The cube is read by its own picture")
    func cube() throws {
        #expect(abs(try gap(Self.frame(model: 40, mark: 40, cube: 8), .cube)) < 0.5)
        #expect(abs(try gap(Self.frame(model: 40, mark: 40, cube: 10), .cube) - 10) < 1)
    }

    @Test("A mark that is not there is not read as glued")
    func missing() {
        #expect(Self.track.mark(.measure, Self.frame(model: 10, mark: 10)) == nil)
        let none = ModelerGlueReading(mark: .measure, gaps: [])
        #expect(!none.holds(within: 1))
        #expect(none.summary.contains("not measured"))
    }

    @Test("With no green model in view nothing is read, rather than the marks accused")
    func unseenModel() {
        let blank = Self.frame(model: 10, mark: 10).withoutModel
        #expect(ModelerGlueTrack(poses: [blank, blank]).model(blank) == nil)
        #expect(Self.track.model(blank) == nil)
    }

    @Test("A mark out of sight in some poses is read in the others")
    func hidden() throws {
        let track = ModelerGlueTrack(poses: Self.steps.map { x in
            Self.frame(model: x, mark: x, colour: x > 60 ? (33, 33, 33) : (255, 122, 0))
        })
        let frame = Self.frame(model: 40, mark: 46)
        let m = try #require(track.model(frame)?.value(Self.places)), o = try #require(track.mark(.picks, frame)?.value(Self.places))
        #expect(abs(o.x - m.x - 6) < 0.4)
    }

    @Test("One frame over is not held")
    func oneFrame() {
        #expect(ModelerGlueReading(mark: .picks, gaps: [0.1, 0.4, 0.99]).holds(within: 1))
        #expect(!ModelerGlueReading(mark: .picks, gaps: [0.1, 1.0, 0.2]).holds(within: 1))
    }

    @Test("A walk asks a gesture which marks must stay glued, how nearly, and at what rate")
    func script() throws {
        func gesture(_ more: String) throws -> PlaytestModelerGesture? {
            let step = "{ \"do\": \"modelerGesture\", \"gesture\": \"scroll\", \"at\": [10, 10], \"by\": [60, 0]\(more) }"
            guard case .modelerGesture(let g) = try PlaytestScript.decode(Data("{ \"steps\": [\(step)] }".utf8)).steps[0] else { return nil }
            return g
        }
        #expect(try gesture("")?.glued == [])
        let asked = try #require(try gesture(", \"glued\": [\"picks\", \"cube\"], \"withinPoints\": 1, \"atHz\": 60"))
        #expect(asked.glued == [.picks, .cube])
        #expect(asked.withinPoints == 1)
        #expect(asked.atHz == 60)
        #expect(throws: (any Error).self) { try gesture(", \"glued\": [\"shoes\"]") }
        #expect(throws: (any Error).self) { try gesture(", \"withinPoints\": 1") }
    }
}

private extension ModelerGlueFrame {
    var withoutModel: Self {
        var frame = self
        frame.model = frame.model.map { _ in 0 }
        return frame
    }
}
