import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// Rebuild on a capture whose page is not one flat colour: a map, a photo
/// behind a web app's panels. The page sweep finds nothing there, because
/// there is no page for anything to sit on, so this pass asks the opposite
/// question: which flat patches of colour are SHAPED like a thing (a pill, a
/// card, a stack of rows), whatever they sit on.
///
/// Full design: `docs/design/separate-into-layers.md`, "Rebuild on a busy page".
@Suite("Flat boxes on a busy page")
struct BusyGroundBoxesTests {

    typealias Scene = BoxSweepTests.Scene

    /// A page that is never the same colour twice: a ramp across and down,
    /// smooth enough that neighbouring pixels chain into one patch of colour
    /// but nowhere near one flat paint.
    static func busyPage(width: Int = 400, height: Int = 300) -> Scene {
        var scene = Scene(width: width, height: height, background: RGBA(r: 0, g: 0, b: 0, a: 1))
        for y in 0..<height {
            for x in 0..<width {
                let u = Double(x) / Double(width), v = Double(y) / Double(height)
                scene.set(x, y, RGBA(r: 0.35 + 0.4 * u, g: 0.55 + 0.3 * v, b: 0.8 - 0.3 * u, a: 1))
            }
        }
        return scene
    }

    static let white = RGBA(r: 1, g: 1, b: 1, a: 1)
    static let ink = RGBA(r: 0.1, g: 0.1, b: 0.1, a: 1)

    static func pill(_ scene: inout Scene, _ rect: CGRect) {
        scene.rounded(rect, radius: rect.height / 2, white, over: RGBA(r: 0.55, g: 0.7, b: 0.6, a: 1))
        // A price on it, which a box carries inside it.
        scene.fill(CGRect(x: rect.minX + 20, y: rect.minY + 12, width: rect.width - 40,
                          height: rect.height - 24), ink)
    }

    static func near(_ a: CGRect, _ b: CGRect, _ slack: CGFloat = 2) -> Bool {
        abs(a.minX - b.minX) <= slack && abs(a.minY - b.minY) <= slack
            && abs(a.maxX - b.maxX) <= slack && abs(a.maxY - b.maxY) <= slack
    }

    @Test func aPillOnAMapComesOutAsOneBoxWithItsWordsInside() {
        var scene = Self.busyPage()
        let rect = CGRect(x: 100, y: 100, width: 100, height: 40)
        Self.pill(&scene, rect)
        let boxes = BusyGroundBoxes.find(in: scene.field, minElement: 10)
        #expect(boxes.count == 1)
        let box = boxes.first
        #expect(box.map { Self.near($0.rect, rect) } == true)
        // The word is a hole in the white paint, and it is inside the box.
        #expect(box?.contains(150, 120) == true)
        // The page beyond the rounded corner is not.
        #expect(box?.contains(Int(rect.minX) + 1, Int(rect.minY) + 1) == false)
    }

    @Test func rowsStackedIntoAPanelComeOutAsOnePanel() {
        var scene = Self.busyPage()
        scene.fill(CGRect(x: 250, y: 60, width: 120, height: 40), RGBA(r: 0.2, g: 0.2, b: 0.2, a: 1))
        scene.fill(CGRect(x: 250, y: 100, width: 120, height: 2), RGBA(r: 0.35, g: 0.35, b: 0.35, a: 1))
        scene.fill(CGRect(x: 250, y: 102, width: 120, height: 48), RGBA(r: 0.12, g: 0.12, b: 0.12, a: 1))
        // A label on the lower row.
        scene.fill(CGRect(x: 262, y: 118, width: 50, height: 12), Self.white)
        let boxes = BusyGroundBoxes.find(in: scene.field, minElement: 10)
        #expect(boxes.count == 1)
        #expect(boxes.first.map { Self.near($0.rect, CGRect(x: 250, y: 60, width: 120, height: 90)) } == true)
        // The seam between the rows travels with the panel.
        #expect(boxes.first?.contains(300, 101) == true)
    }

    @Test func twoPaintsThatInterlockIntoOnePillComeOutAsOne() {
        var scene = Self.busyPage()
        // A blue arrow pointing right into a dark tail: one pill, two paints.
        let blue = RGBA(r: 0.2, g: 0.5, b: 0.8, a: 1), dark = RGBA(r: 0.15, g: 0.2, b: 0.15, a: 1)
        for y in 100..<140 {
            let tip = 170 + (20 - abs(y - 120))
            for x in 100..<260 { scene.set(x, y, x < tip ? blue : dark) }
        }
        let boxes = BusyGroundBoxes.find(in: scene.field, minElement: 10)
        #expect(boxes.count == 1)
        #expect(boxes.first.map { Self.near($0.rect, CGRect(x: 100, y: 100, width: 160, height: 40)) } == true)
    }

    @Test func aPanelDockedAgainstTheEdgeOfTheCaptureStillComesOut() {
        var scene = Self.busyPage()
        let rect = CGRect(x: 330, y: 150, width: 70, height: 100)
        scene.fill(rect, RGBA(r: 0.15, g: 0.15, b: 0.15, a: 1))
        let boxes = BusyGroundBoxes.find(in: scene.field, minElement: 10)
        #expect(boxes.count == 1)
        #expect(boxes.first.map { Self.near($0.rect, rect) } == true)
    }

    @Test func aFlatPatchThatIsNotShapedLikeAThingStaysInThePicture() {
        var scene = Self.busyPage()
        // A lake: one flat colour, but a triangle rather than a card.
        for y in 40..<200 {
            for x in 40..<(40 + (y - 40)) { scene.set(x, y, RGBA(r: 0.8, g: 0.9, b: 0.95, a: 1)) }
        }
        #expect(BusyGroundBoxes.find(in: scene.field, minElement: 10).isEmpty)
    }

    @Test func aSmoothPageAloneHasNothingOnIt() {
        #expect(BusyGroundBoxes.find(in: Self.busyPage().field, minElement: 10).isEmpty)
    }

    @Test func aFrameAroundThePhotoIsNotACardFullOfPhoto() {
        var scene = Self.busyPage()
        // A 3 px outline: flat and rectangular, but nearly all of what it
        // encloses is the page, not paint of its own.
        let rect = CGRect(x: 60, y: 60, width: 150, height: 120)
        scene.fill(rect, Self.white)
        for y in 63..<177 {
            for x in 63..<207 {
                let u = Double(x) / 400, v = Double(y) / 300
                scene.set(x, y, RGBA(r: 0.35 + 0.4 * u, g: 0.55 + 0.3 * v, b: 0.8 - 0.3 * u, a: 1))
            }
        }
        #expect(BusyGroundBoxes.find(in: scene.field, minElement: 10).isEmpty)
    }

    @Test func somethingAlreadyTakenIsNotOfferedAgain() {
        var scene = Self.busyPage()
        let rect = CGRect(x: 100, y: 100, width: 100, height: 40)
        Self.pill(&scene, rect)
        #expect(BusyGroundBoxes.find(in: scene.field, minElement: 10,
                                     avoiding: [rect.insetBy(dx: 10, dy: 5)]).isEmpty)
    }

    @Test func aBoxNeverCutsThroughARunOfWords() {
        var scene = Self.busyPage()
        let rect = CGRect(x: 100, y: 100, width: 100, height: 40)
        Self.pill(&scene, rect)
        // A line of words that runs off the pill onto the map.
        let straddling = CGRect(x: 180, y: 110, width: 60, height: 20)
        let cut = BusyGroundBoxes.find(in: scene.field, minElement: 10, keepingWhole: [straddling])
        #expect(!cut.contains { $0.rect.intersects(straddling) })
        #expect(!cut.contains { Self.near($0.rect, rect) })
        // One that sits wholly on it is carried.
        #expect(BusyGroundBoxes.find(in: scene.field, minElement: 10,
                                     keepingWhole: [CGRect(x: 120, y: 112, width: 60, height: 16)]).count == 1)
        // And so is one whose margin, stepped out round its letters, reaches
        // over the pill's soft edge: the margin is not words.
        #expect(BusyGroundBoxes.find(in: scene.field, minElement: 10,
                                     keepingWhole: [CGRect(x: 112, y: 97, width: 76, height: 46)]).count == 1)
        // An icon above the pill, read as a line, whose margin dips a pixel
        // into the pill's top edge, does not stop it either.
        #expect(BusyGroundBoxes.find(in: scene.field, minElement: 10,
                                     keepingWhole: [CGRect(x: 130, y: 89, width: 40, height: 12)]).count == 1)
    }
}

/// What goes under a box lifted off a busy page: the page around it, carried
/// smoothly across the space, rather than one flat colour that shows as a patch.
@Suite("A smooth fill from the surroundings")
struct MembraneFillTests {

    typealias Scene = BoxSweepTests.Scene

    @Test func aHoleInOneFlatColourIsFilledWithExactlyThatColour() {
        var scene = Scene(width: 60, height: 40, background: RGBA(r: 0.2, g: 0.4, b: 0.6, a: 1))
        scene.fill(CGRect(x: 20, y: 10, width: 20, height: 20), RGBA(r: 1, g: 1, b: 1, a: 1))
        let rect = CGRect(x: 20, y: 10, width: 20, height: 20)
        var bytes = scene.bytes
        let filled = MembraneFill.fill(&bytes, width: 60, height: 40, within: rect,
                                       unknown: [UInt8](repeating: 1, count: 400))
        #expect(filled)
        for y in 10..<30 {
            for x in 20..<40 {
                let i = (y * 60 + x) * 4
                #expect(abs(Int(bytes[i]) - 51) <= 1 && abs(Int(bytes[i + 1]) - 102) <= 1
                        && abs(Int(bytes[i + 2]) - 153) <= 1 && bytes[i + 3] == 255)
            }
        }
    }

    @Test func aHoleInARampCarriesTheRampAcross() {
        var scene = Scene(width: 100, height: 40, background: RGBA(r: 0, g: 0, b: 0, a: 1))
        for y in 0..<40 { for x in 0..<100 { scene.set(x, y, RGBA(r: Double(x) / 99, g: 0.5, b: 0.5, a: 1)) } }
        let truth = scene.bytes
        scene.fill(CGRect(x: 30, y: 10, width: 40, height: 20), RGBA(r: 1, g: 1, b: 1, a: 1))
        var bytes = scene.bytes
        MembraneFill.fill(&bytes, width: 100, height: 40, within: CGRect(x: 30, y: 10, width: 40, height: 20),
                          unknown: [UInt8](repeating: 1, count: 800))
        var worst = 0
        for y in 10..<30 {
            for x in 30..<70 {
                let i = (y * 100 + x) * 4
                worst = max(worst, abs(Int(bytes[i]) - Int(truth[i])))
            }
        }
        #expect(worst <= 6)
    }

    @Test func onlyTheUnknownPixelsChange() {
        var scene = Scene(width: 40, height: 40, background: RGBA(r: 0.3, g: 0.3, b: 0.3, a: 1))
        scene.fill(CGRect(x: 10, y: 10, width: 20, height: 20), RGBA(r: 0.9, g: 0.1, b: 0.1, a: 1))
        var bytes = scene.bytes
        // Only the left half of the red square is unknown.
        var unknown = [UInt8](repeating: 0, count: 400)
        for y in 0..<20 { for x in 0..<10 { unknown[y * 20 + x] = 1 } }
        MembraneFill.fill(&bytes, width: 40, height: 40, within: CGRect(x: 10, y: 10, width: 20, height: 20),
                          unknown: unknown)
        let i = (20 * 40 + 25) * 4
        #expect(bytes[i] == scene.bytes[i] && bytes[i + 1] == scene.bytes[i + 1])
        let j = (0 * 40 + 0) * 4
        #expect(bytes[j] == scene.bytes[j])
    }
}
