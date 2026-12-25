import Foundation
import Testing

/// Nothing drawn over the model may be placed by SwiftUI or AppKit: those
/// reach the screen on a clock of their own, and what they draw slides off the
/// model as it turns (63 points off in a quick orbit until 2026-12-24). It is
/// drawn by the scene (`ModelerStageOver.swift`, `ModelerMarkLayer`).
///
/// `modeler-surfaces-by-hand-walk` films it; this names the file the day an overlay is
/// written the old way.
@Suite("Modelling view: what is over the model is drawn by the scene")
struct ModelerOverlayGlueTests {
    /// Every file of the modelling view that holds `words`, comments aside.
    static func files(with words: String) throws -> Set<String> {
        let folder = AgentReachSource.root.appendingPathComponent("Sources/Photonz/Modeler")
        let all = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".swift") }
        #expect(all.count > 20)
        return Set(try all.filter { String(try AgentReachSource.code("Sources/Photonz/Modeler/\($0)")).contains(words) })
    }

    @Test("Only the traced picture is asked for as the camera moves")
    func cameraRevision() throws {
        // Read in a view, it draws that view again at every move, frames away
        // from the model. The controller counts it; Display > Rendered asks
        // for a new picture by it and draws nothing.
        #expect(try Self.files(with: "cameraRevision") == ["ModelerController.swift", "ModelerRenderedView.swift"])
    }

    @Test("No view works out where a point of the model is on screen")
    func projected() throws {
        // The names VoiceOver and a walk read, placed once the camera rests,
        // and the brush's readout, which stands still while it is dragged.
        #expect(try Self.files(with: ".project(") == ["ModelingView.swift", "ModelerSculpting.swift"])
    }

    @Test("No AppKit view over the model draws itself")
    func drawn() throws {
        #expect(try Self.files(with: "override func draw(").isEmpty)
        // The 3D view itself, told to draw its next frame.
        #expect(try Self.files(with: "needsDisplay = true") == ["ModelerSceneView.swift"])
    }
}
