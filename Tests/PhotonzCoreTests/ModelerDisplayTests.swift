import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// How the modelling view draws a model (`ModelerDisplay.swift`): the four
/// display modes the viewport header and View offer, what each draws, the
/// settings kept with the document, and X-ray letting an edge behind a face
/// be picked.
@Suite("Modeler display modes")
struct ModelerDisplayTests {

    @Test("Five modes in menu order, each on Control and its own digit")
    func modesAndKeys() {
        #expect(ModelerDisplay.allCases == [.wireframe, .shaded, .textured, .xray, .rendered])
        #expect(ModelerDisplay.allCases.map(\.title) == ["Wireframe", "Shaded", "Textured", "X-ray", "Rendered"])
        #expect(ModelerDisplay.allCases.map(\.keyDigit) == ["1", "2", "3", "4", "5"])
        #expect(Set(ModelerDisplay.allCases.map(\.symbol)).count == 5)
    }

    @Test("An agent may name a mode loosely")
    func namedLoosely() {
        #expect(ModelerDisplay(named: "wireframe") == .wireframe)
        #expect(ModelerDisplay(named: "Wire") == .wireframe)
        #expect(ModelerDisplay(named: " SHADED ") == .shaded)
        #expect(ModelerDisplay(named: "textured") == .textured)
        #expect(ModelerDisplay(named: "x-ray") == .xray)
        #expect(ModelerDisplay(named: "X-ray") == .xray)
        #expect(ModelerDisplay(named: "xray") == .xray)
        #expect(ModelerDisplay(named: "Render") == .rendered)
        #expect(ModelerDisplay(named: "solid") == nil)
    }

    @Test("What each mode draws: faces, see-through faces, hidden edges, materials")
    func whatEachDraws() {
        #expect(!ModelerDisplay.wireframe.drawsFaces)
        #expect(ModelerDisplay.shaded.drawsFaces && ModelerDisplay.textured.drawsFaces && ModelerDisplay.xray.drawsFaces)
        #expect(ModelerDisplay.xray.facesSeeThrough)
        #expect(!ModelerDisplay.shaded.facesSeeThrough && !ModelerDisplay.textured.facesSeeThrough)
        #expect(ModelerDisplay.wireframe.showsHiddenEdges && ModelerDisplay.xray.showsHiddenEdges)
        #expect(!ModelerDisplay.shaded.showsHiddenEdges && !ModelerDisplay.textured.showsHiddenEdges)
        #expect(ModelerDisplay.textured.wearsMaterials)
        #expect(!ModelerDisplay.shaded.wearsMaterials)
        #expect(ModelerDisplay.rendered.isTraced && ModelerDisplay.rendered.wearsMaterials && ModelerDisplay.rendered.drawsFaces)
        #expect(ModelerDisplay.allCases.filter(\.isTraced) == [.rendered])
        // Wireframe and X-ray are nothing but edges where it matters: Show
        // Edges off cannot take them away. Shaded and Textured follow it.
        for mode in ModelerDisplay.allCases {
            #expect(mode.drawsEdges(showEdges: true))
        }
        #expect(ModelerDisplay.wireframe.drawsEdges(showEdges: false))
        #expect(ModelerDisplay.xray.drawsEdges(showEdges: false))
        #expect(!ModelerDisplay.shaded.drawsEdges(showEdges: false))
        #expect(!ModelerDisplay.textured.drawsEdges(showEdges: false))
        // Nothing hides an edge where faces are not solid.
        #expect(ModelerDisplay.wireframe.picksThroughFaces && ModelerDisplay.xray.picksThroughFaces)
        #expect(!ModelerDisplay.shaded.picksThroughFaces && !ModelerDisplay.textured.picksThroughFaces)
    }

    @Test("The view's settings start Shaded with grid, axes and edges shown, and read back what was kept")
    func settingsCodable() throws {
        let standard = ModelerViewSettings()
        #expect(standard.display == .shaded)
        #expect(standard.showsEdges && standard.showsGrid && standard.showsAxes)
        var changed = standard
        changed.display = .xray
        changed.showsEdges = false
        let data = try JSONEncoder().encode(changed)
        #expect(try JSONDecoder().decode(ModelerViewSettings.self, from: data) == changed)
        // A setting written before a later one existed reads with the later
        // one at its default.
        let old = Data(#"{"display":"wireframe"}"#.utf8)
        let read = try JSONDecoder().decode(ModelerViewSettings.self, from: old)
        #expect(read.display == .wireframe && read.showsGrid && read.showsAxes && read.showsEdges)
        // A mode a later app adds reads as Shaded rather than failing the file.
        let future = Data(#"{"display":"matcap"}"#.utf8)
        #expect(try JSONDecoder().decode(ModelerViewSettings.self, from: future).display == .shaded)
    }

    @Test("The document keeps the view's settings, and a document nobody modelled in writes none")
    func keptWithTheDocument() throws {
        let plain = PhotonzDocument(canvasSize: CGSize(width: 100, height: 80))
        let plainData = try JSONEncoder().encode(plain)
        #expect(!String(decoding: plainData, as: UTF8.self).contains("modelerView"))
        #expect(try JSONDecoder().decode(PhotonzDocument.self, from: plainData).modelerView == nil)

        var doc = plain
        doc.modelerView = ModelerViewSettings(display: .textured, showsEdges: false)
        let back = try JSONDecoder().decode(PhotonzDocument.self, from: JSONEncoder().encode(doc))
        #expect(back.modelerView?.display == .textured)
        #expect(back.modelerView?.showsEdges == false)
        #expect(back == doc)
    }

    /// A 2 by 2 floor at the origin pulled up 1.
    static func block() throws -> ModelerBody {
        var body = ModelerBody()
        try body.run([.draw(.rectangle(center: Vec3(0, 0, 0), width: 2, height: 2), on: nil),
                      .pushPull(.last, by: 1, newFace: false)])
        return body
    }

    @Test("In X-ray the eraser finds an edge behind a face; shaded, the face hides it")
    func xrayPicksHiddenEdge() throws {
        var body = try Self.block()
        // A line drawn up the back, looked at from in front of the block
        // through its front face.
        let back = try #require(ModelerTransformTests.face(body, facing: Vec3(0, 0, -1), through: Vec3(0, 0.5, -1)))
        try body.run([.line(.id(back), points: [Vec3(0.8, 0, -1), Vec3(0.8, 1, -1)])])
        let eye = Vec3(0.5, 0.5, 5)
        let ray = ModelerRay(origin: eye, direction: Vec3(0.8, 0.5, -1) - eye)
        var session = ModelerSession(body: body)
        session.setTool(.eraser)
        session.move(ray, at: CGPoint(x: 10, y: 10))
        #expect(session.hoverEdge == nil)

        session.seesThrough = true
        session.move(ray, at: CGPoint(x: 10, y: 10))
        let edge = try #require(session.hoverEdge)
        let points = session.body.points(ofEdge: edge)
        #expect(points.allSatisfy { abs($0.x - 0.8) < 1e-9 && abs($0.z + 1) < 1e-9 })
        // ...and the press erases that one.
        let made = session.press(ray, at: CGPoint(x: 10, y: 10))
        #expect(made?.count == 1)
    }
}

@Suite("Modeler hidden-edge dashes")
struct ModelerDashTests {
    @Test("A run is cut into dashes and gaps of one length, carried round its corners, first dash at its start")
    func dashesAlongARun() {
        // An L: 1 along x, then 1 along z.
        let run = [Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(1, 0, 1)]
        let dashes = ModelerDisplay.dashes([run], length: 0.3)
        // 2 m of edge at 0.3 on, 0.3 off: dashes start at 0, 0.6, 1.2, 1.8.
        let lengths = dashes.map { zip($0, $0.dropFirst()).reduce(0) { $0 + ($1.1 - $1.0).length } }
        #expect(dashes.first?.first == Vec3(0, 0, 0))
        // The dash from 0.6 to 0.9 lies along x; the one from 1.2 lies along z,
        // and the dash at 0.9..1.0 is a gap so none crosses the corner.
        #expect(dashes.count == 4)
        #expect(abs(lengths[0] - 0.3) < 1e-9 && abs(lengths[1] - 0.3) < 1e-9 && abs(lengths[2] - 0.3) < 1e-9)
        #expect(abs(lengths[3] - 0.2) < 1e-9)
        #expect(abs(dashes[2][0].z - 0.2) < 1e-9 && abs(dashes[2][0].x - 1) < 1e-9)
        // Never more than the limit.
        #expect(ModelerDisplay.dashes([run], length: 0.001, limit: 50).count == 50)
        #expect(ModelerDisplay.dashes([[Vec3.zero]], length: 0.1).isEmpty)
    }

    @Test("A dash that runs over a corner bends with it")
    func dashOverACorner() {
        let run = [Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(1, 0, 1)]
        let dashes = ModelerDisplay.dashes([run], length: 0.4)
        // 0.8..1.2 is a dash that turns the corner: one run of three points.
        let corner = dashes.first { $0.count == 3 }
        #expect(corner?[1] == Vec3(1, 0, 0))
    }
}
