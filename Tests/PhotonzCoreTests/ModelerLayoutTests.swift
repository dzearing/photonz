import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// One viewport or four (`ModelerLayout.swift`, `pages/modeler.html`, state
/// Four viewports): Top, Front and Right parallel in Wireframe and Iso in
/// perspective Shaded, each with its own view, display mode and what it
/// shows; the active one is what the header's keys and an agent's commands
/// act on, and the one shown alone. Kept with the document.
@Suite("Modeler layout")
struct ModelerLayoutTests {

    @Test("It opens one viewport; four are Top, Front, Right in Wireframe and Iso Shaded, the Iso one active")
    func defaults() {
        let settings = ModelerViewSettings()
        #expect(settings.layout == .one)
        #expect(settings.panes.count == ModelerViewSettings.paneCount)
        #expect(settings.panes.map(\.view) == [.top, .front, .right, .iso])
        #expect(settings.panes.map(\.display) == [.wireframe, .wireframe, .wireframe, .shaded])
        #expect(settings.active == 3)
        #expect(settings.visiblePanes == [3])
        // The single viewport is the Iso one, drawn Shaded, as before.
        #expect(settings.display == .shaded)
    }

    @Test("The display and Show rows act on the active viewport alone")
    func settingsActOnTheActivePane() {
        var settings = ModelerViewSettings()
        settings.layout = .four
        settings.activate(0)
        settings.display = .xray
        settings.showsGrid = false
        #expect(settings.panes[0].display == .xray && !settings.panes[0].showsGrid)
        #expect(settings.panes[3].display == .shaded && settings.panes[3].showsGrid)
        settings.activate(3)
        #expect(settings.display == .shaded && settings.showsGrid)
        settings.showsEdges = false
        settings.showsAxes = false
        settings.showsGroundShadow = false
        #expect(settings.panes[3] == ModelerPane(view: .iso, display: .shaded, showsEdges: false, showsGrid: true,
                                                  showsAxes: false, showsGroundShadow: false))
        #expect(settings.panes[1] == ModelerPane.defaults[1])
        // Out of range is ignored.
        settings.activate(7)
        #expect(settings.active == 3)
    }

    @Test("Control Option Q splits into four and, from four, shows the active one alone; any one can be shown alone")
    func toggleAndShowAlone() {
        var settings = ModelerViewSettings()
        settings.toggleLayout()
        #expect(settings.layout == .four && settings.active == 3)
        #expect(settings.visiblePanes == [0, 1, 2, 3])
        settings.activate(1)
        settings.toggleLayout()
        #expect(settings.layout == .one && settings.active == 1)
        #expect(settings.visiblePanes == [1])
        settings.toggleLayout()
        #expect(settings.layout == .four && settings.active == 1)
        settings.showAlone(2)
        #expect(settings.layout == .one && settings.active == 2 && settings.visiblePanes == [2])
    }

    @Test("A viewport's camera is kept per model, and one it never looked through starts at its own view")
    func camerasPerPane() throws {
        let house = UUID()
        var settings = ModelerViewSettings()
        var porch = ModelerCamera.start
        porch.orbit(by: 60, 10)
        settings.setCamera(porch, for: house, pane: 3)
        var plan = ModelerCamera.start.looking(from: .top)
        plan.distance = 6
        settings.setCamera(plan, for: house, pane: 0)
        #expect(settings.camera(for: house, pane: 3) == porch)
        #expect(settings.camera(for: house, pane: 0) == plan)
        #expect(settings.camera(for: house, pane: 1) == nil)
        // The active viewport's camera is the one the single view opens at.
        #expect(settings.camera(for: house) == porch)
        settings.activate(0)
        #expect(settings.camera(for: house) == plan)

        // A viewport with no camera yet starts at its view, framing the model.
        let lo = Vec3(-2, 0, -1.5), hi = Vec3(2, 2.5, 1.5)
        let front = settings.startCamera(pane: 1, bounds: (lo, hi))
        #expect(front.standardView == .front && front.parallel)
        let framed = ModelerCamera.framing(lo, hi)
        #expect((front.target - framed.target).length < 1e-9)
        #expect(abs(front.distance - framed.distance) < 1e-9)
        let iso = settings.startCamera(pane: 3, bounds: (lo, hi))
        #expect(iso == framed)
        // An empty model: the starting camera, turned to the view.
        #expect(settings.startCamera(pane: 3, bounds: nil) == .start)
        #expect(settings.startCamera(pane: 0, bounds: nil) == ModelerCamera.start.looking(from: .top))

        let back = try JSONDecoder().decode(ModelerViewSettings.self, from: JSONEncoder().encode(settings))
        #expect(back == settings)
    }

    @Test("Kept with the document; a file from before four viewports reads as one, its settings on the Iso viewport")
    func codable() throws {
        var settings = ModelerViewSettings()
        settings.layout = .four
        settings.activate(1)
        settings.display = .textured
        settings.showsAxes = false
        let back = try JSONDecoder().decode(ModelerViewSettings.self, from: JSONEncoder().encode(settings))
        #expect(back == settings)
        #expect(back.layout == .four && back.active == 1 && back.panes[1].display == .textured)

        // Before the layout: one viewport, its settings and camera the Iso one's.
        let house = UUID()
        let old = Data(#"""
        {"display":"wireframe","showsGrid":false,"views":{"\#(house.uuidString)":{"camera":{"target":{"x":1,"y":0,"z":0},"yaw":0.2,"pitch":0.3,"distance":7}}}}
        """#.utf8)
        let read = try JSONDecoder().decode(ModelerViewSettings.self, from: old)
        #expect(read.layout == .one && read.active == 3)
        #expect(read.panes[3].display == .wireframe && !read.panes[3].showsGrid)
        #expect(read.panes[0] == ModelerPane.defaults[0])
        #expect(read.camera(for: house, pane: 3)?.distance == 7)
        #expect(read.camera(for: house, pane: 0) == nil)

        // An older app reading a new file still finds the active viewport's
        // settings and the Iso viewport's camera where it looked for them.
        settings.setCamera(.start, for: house, pane: 3)
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any]
        #expect(json?["display"] as? String == "textured")
        #expect(json?["showsAxes"] as? Bool == false)
        let model = (json?["views"] as? [String: Any])?[house.uuidString] as? [String: Any]
        #expect(model?["camera"] != nil)

        // A broken pane list reads as the defaults rather than failing.
        let broken = try JSONDecoder().decode(ModelerViewSettings.self,
                                              from: Data(#"{"display":"shaded","panes":[{"view":"top"}],"active":9}"#.utf8))
        #expect(broken.panes.count == 4 && broken.active == 3)
    }

    @Test("How the model is drawn counts each viewport's look but no camera")
    func drawingLeavesCamerasOut() {
        var settings = ModelerViewSettings()
        settings.setCamera(.start, for: UUID(), pane: 2)
        #expect(settings.drawing == ModelerViewSettings())
        settings.layout = .four
        #expect(settings.drawing != ModelerViewSettings())
    }

    @Test("An agent names a viewport by its number in reading order or its place")
    func paneNames() {
        #expect(ModelerViewSettings.pane(named: "1") == 0)
        #expect(ModelerViewSettings.pane(named: "4") == 3)
        #expect(ModelerViewSettings.pane(named: "top left") == 0)
        #expect(ModelerViewSettings.pane(named: "Top-Right") == 1)
        #expect(ModelerViewSettings.pane(named: "bottom left") == 2)
        #expect(ModelerViewSettings.pane(named: "bottom right") == 3)
        #expect(ModelerViewSettings.pane(named: "5") == nil)
        #expect(ModelerViewSettings.pane(named: "middle") == nil)
        #expect(ModelerLayout(named: "quad") == .four)
        #expect(ModelerLayout(named: "Four") == .four)
        #expect(ModelerLayout(named: "single") == .one)
        #expect(ModelerLayout(named: "one") == .one)
        #expect(ModelerLayout(named: "two") == nil)
    }

    @Test("Viewports that draw the model alike share one drawing of it")
    func sharedDrawings() {
        var settings = ModelerViewSettings()
        #expect(settings.drawings.looks == [ModelerPaneLook(display: .shaded, showsEdges: true)])
        #expect(settings.drawings.slot == [3: 0])
        settings.layout = .four
        let four = settings.drawings
        #expect(four.looks == [ModelerPaneLook(display: .wireframe, showsEdges: true),
                               ModelerPaneLook(display: .shaded, showsEdges: true)])
        #expect(four.slot == [0: 0, 1: 0, 2: 0, 3: 1])
        // Show ▸ Edges off changes nothing in Wireframe, which always draws them.
        settings.activate(1)
        settings.showsEdges = false
        #expect(settings.drawings.looks.count == 2)
        settings.display = .shaded
        #expect(settings.drawings.looks.count == 3)
        // Front is the second look met in reading order, Iso the third.
        #expect(settings.drawings.slot[1] == 1 && settings.drawings.slot[3] == 2)
    }
}
