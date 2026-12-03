import CoreGraphics
import Foundation
import PhotonzCore
import Testing

/// A pointer for product shots: a big styled arrow that flies in turning in
/// space, presses where it clicks and sends a ring out from the spot
/// (`PointerRig.swift`, task `product-shots-that-look-rendered-ui-as-physical`).
@Suite("A pointer that flies in and presses")
struct PointerRigTests {

    static let canvas = CGSize(width: 1920, height: 1080)

    /// A 10 second video with nothing on it but a backdrop.
    static func video() -> PhotonzDocument {
        var backdrop = Layer(name: "Backdrop",
                             content: .annotation(AnnotationContent(shape: .rectangle, strokeWidth: 0,
                                                                    start: .zero, end: CGPoint(x: 1920, y: 1080),
                                                                    fillColorHex: "#EDE7FF")),
                             frame: CGRect(origin: .zero, size: canvas))
        backdrop.time = LayerTime(inMS: 0, outMS: 10_000)
        var document = PhotonzDocument(canvasSize: canvas, layers: [backdrop])
        document.durationMS = 10_000
        return document
    }

    static let create = PointerRigClick(atMS: 3000, point: CGPoint(x: 1400, y: 640))
    static let field = PointerRigClick(atMS: 5000, point: CGPoint(x: 700, y: 300))

    static func rigged(_ clicks: [PointerRigClick] = [create], look: PointerLook = .glass)
        -> (PhotonzDocument, UUID) {
        var document = video()
        switch document.addPointer(clicks: clicks, look: look) {
        case .success(let id): return (document, id)
        case .failure(let error): Issue.record("refused: \(error.message)"); return (document, UUID())
        }
    }

    /// The pointer as drawn at a moment.
    static func drawn(_ document: PhotonzDocument, _ id: UUID, at ms: Int) -> Layer? {
        document.drawn(atTimeMS: ms).layers.first { $0.id == id }
    }

    /// Where the drawn pointer's tip is: the box's corner plus the tip's place
    /// in the box, grown by any scale the moment has.
    static func tip(_ layer: Layer, rig: PointerRig) -> CGPoint {
        let box = layer.frame.standardized
        let grown = box.height / CGFloat(rig.height)
        let inBox = PointerRig.tipInBox(height: rig.height)
        return CGPoint(x: box.minX + inBox.x * grown, y: box.minY + inBox.y * grown)
    }

    private func near(_ a: CGPoint, _ b: CGPoint, _ slack: CGFloat = 1.5) -> Bool {
        abs(a.x - b.x) <= slack && abs(a.y - b.y) <= slack
    }

    // MARK: - The shape

    @Test func theTipIsAtTheTopOfItsBoxAndTheArrowPointsUpAndLeft() {
        let tip = PointerRig.tipInBox(height: 100)
        let outline = PointerRig.outline(height: 100)
        #expect(abs(tip.y) < 0.01)
        let box = outline.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        #expect(abs(box.height - 100) < 0.5)
        // Narrower than it is tall, and the tip on the left half.
        #expect(box.width < box.height)
        #expect(tip.x < box.width / 2)
    }

    @Test func aNewPointerIsATenthOfTheFrameTall() {
        let (document, id) = Self.rigged()
        let layer = document.layer(id: id)
        #expect(layer?.pointer != nil)
        #expect(abs((layer?.pointer?.height ?? 0) - 108) < 0.5)
        #expect(layer?.name == "Pointer")
    }

    // MARK: - Where it is when

    @Test func itsTipIsOnTheSpotAtTheMomentItClicks() throws {
        let (document, id) = Self.rigged([Self.create, Self.field])
        let rig = try #require(document.layer(id: id)?.pointer)
        for click in [Self.create, Self.field] {
            let pressed = try #require(Self.drawn(document, id, at: click.atMS))
            #expect(near(Self.tip(pressed, rig: rig), click.point),
                    "tip at \(Self.tip(pressed, rig: rig)) for \(click.point)")
            // ...and it is already there a moment before, settled.
            let settled = try #require(Self.drawn(document, id, at: click.atMS - 120))
            #expect(near(Self.tip(settled, rig: rig), click.point, 3))
        }
    }

    @Test func itTravelsBetweenClicksRatherThanJumping() throws {
        let (document, id) = Self.rigged([Self.create, Self.field])
        let rig = try #require(document.layer(id: id)?.pointer)
        let between = try #require(Self.drawn(document, id, at: 4500))
        let tip = Self.tip(between, rig: rig)
        #expect(!near(tip, Self.create.point, 20))
        #expect(!near(tip, Self.field.point, 20))
    }

    @Test func itArrivesTurnedInSpaceAndSettlesFlat() throws {
        let (document, id) = Self.rigged()
        let time = try #require(document.layer(id: id)?.time)
        let arriving = try #require(Self.drawn(document, id, at: time.inMS + 40))
        let settled = try #require(Self.drawn(document, id, at: Self.create.atMS - 120))
        #expect(abs(arriving.turn3D?.rotationY ?? 0) > 15)
        #expect(abs(settled.turn3D?.rotationY ?? 0) < 2)
    }

    @Test func itPressesSmallerLeansInAndItsShadowClosesAtTheClick() throws {
        let (document, id) = Self.rigged()
        let rest = try #require(Self.drawn(document, id, at: Self.create.atMS - 120))
        let pressed = try #require(Self.drawn(document, id, at: Self.create.atMS))
        let after = try #require(Self.drawn(document, id, at: Self.create.atMS + 600))
        #expect(pressed.frame.height < rest.frame.height * 0.92)
        #expect(abs(after.frame.height - rest.frame.height) < 1)
        #expect((pressed.turn3D?.rotationX ?? 0) > 8)
        let restShadow = try #require(rest.style.shadows.first)
        let pressedShadow = try #require(pressed.style.shadows.first)
        #expect(hypot(pressedShadow.offset.width, pressedShadow.offset.height)
                < hypot(restShadow.offset.width, restShadow.offset.height) * 0.5)
    }

    @Test func itFadesInAndOutAtItsEnds() throws {
        let (document, id) = Self.rigged()
        let time = try #require(document.layer(id: id)?.time)
        #expect((Self.drawn(document, id, at: time.inMS)?.style.opacity ?? 1) < 0.1)
        #expect((Self.drawn(document, id, at: Self.create.atMS)?.style.opacity ?? 0) > 0.99)
        #expect(time.inMS < Self.create.atMS - 300)
        #expect(time.outMS > Self.create.atMS + 500)
    }

    // MARK: - The ring

    @Test func aRingSpreadsFromTheSpotUnderThePointerJustAfterTheClick() throws {
        let (document, id) = Self.rigged()
        let shown = document.drawn(atTimeMS: Self.create.atMS + 150).layers
        let index = try #require(shown.firstIndex { $0.id == id })
        let ring = try #require(shown.first { $0.name == "Pointer click" })
        let ringIndex = try #require(shown.firstIndex { $0.name == "Pointer click" })
        #expect(ringIndex < index, "the ring is drawn under the pointer")
        #expect(abs(ring.frame.midX - Self.create.point.x) < 1)
        #expect(abs(ring.frame.midY - Self.create.point.y) < 1)
        #expect(ring.style.opacity > 0.2)
        // Later it has grown and faded.
        let later = try #require(document.drawn(atTimeMS: Self.create.atMS + 400).layers
            .first { $0.name == "Pointer click" })
        #expect(later.frame.width > ring.frame.width)
        #expect(later.style.opacity < ring.style.opacity)
    }

    @Test func aPointerStoodForwardInDepthDrawsItsRingAtTheSameDepth() throws {
        var (document, id) = Self.rigged()
        document.updateLayer(id: id) { $0.turn3D = LayerTurn3D(depth: 140) }
        let ring = try #require(document.drawn(atTimeMS: Self.create.atMS + 150).layers
            .first { $0.name == "Pointer click" })
        #expect(ring.turn3D?.depth == 140, "the ring lands where the pointer's tip is seen, on its plane")
        #expect((ring.turn3D?.rotationX ?? 0) == 0, "it takes the depth, not the pointer's lean")
    }

    @Test func thereIsNoRingBeforeTheClickOrLongAfter() {
        let (document, _) = Self.rigged()
        for ms in [Self.create.atMS - 50, Self.create.atMS + 700] {
            #expect(!document.drawn(atTimeMS: ms).layers.contains { $0.name == "Pointer click" })
        }
    }

    @Test func aPointerWithTheRingOffDrawsNone() throws {
        var (document, id) = Self.rigged()
        try document.setPointer(id) { $0.ripple = false }.get()
        #expect(!document.drawn(atTimeMS: Self.create.atMS + 150).layers.contains { $0.name == "Pointer click" })
    }

    // MARK: - Changing it

    @Test func aClickAddedLaterJoinsInTimeOrderAndTheTimeGrows() throws {
        var (document, id) = Self.rigged([Self.create])
        let before = try #require(document.layer(id: id)?.time)
        let late = PointerRigClick(atMS: 7000, point: CGPoint(x: 300, y: 900))
        try document.addPointerClick(late, to: id).get()
        let rig = try #require(document.layer(id: id)?.pointer)
        #expect(rig.clicks.map(\.atMS) == [3000, 7000])
        let after = try #require(document.layer(id: id)?.time)
        #expect(after.outMS > before.outMS)
        let pressed = try #require(Self.drawn(document, id, at: 7000))
        #expect(near(Self.tip(pressed, rig: rig), late.point))
    }

    @Test func aClickAddedAtTheSameMomentMovesThatClick() throws {
        var (document, id) = Self.rigged([Self.create])
        let moved = PointerRigClick(atMS: 3100, point: CGPoint(x: 500, y: 500))
        try document.addPointerClick(moved, to: id).get()
        #expect(document.layer(id: id)?.pointer?.clicks.map(\.point) == [moved.point])
    }

    @Test func clicksTooCloseTogetherAreRefusedWithAReason() {
        var document = Self.video()
        let result = document.addPointer(clicks: [Self.create,
                                                  PointerRigClick(atMS: 3300, point: CGPoint(x: 10, y: 10))])
        guard case .failure(let error) = result else { Issue.record("two clicks 0.3 s apart were taken"); return }
        #expect(error.message.contains("apart"))
    }

    @Test func aPictureHasNoTimeForAPointerToMoveIn() {
        var picture = PhotonzDocument(canvasSize: Self.canvas, layers: [])
        guard case .failure = picture.addPointer(clicks: [Self.create]) else {
            Issue.record("a pointer was added to a picture"); return
        }
    }

    @Test func changingTheLookKeepsTheClicksAndRepaints() throws {
        var (document, id) = Self.rigged([Self.create, Self.field])
        let glassFill = document.layer(id: id)?.path?.fill
        try document.setPointer(id) { $0.look = .white }.get()
        let layer = try #require(document.layer(id: id))
        #expect(layer.pointer?.look == .white)
        #expect(layer.pointer?.clicks.count == 2)
        #expect(layer.path?.fill != glassFill)
    }

    @Test func changingTheSizeKeepsTheTipOnTheSpot() throws {
        var (document, id) = Self.rigged()
        try document.setPointer(id) { $0.height = 200 }.get()
        let rig = try #require(document.layer(id: id)?.pointer)
        let pressed = try #require(Self.drawn(document, id, at: Self.create.atMS))
        #expect(abs(pressed.frame.height - 200 * PointerRig.pressScale) < 2)
        #expect(near(Self.tip(pressed, rig: rig), Self.create.point))
    }

    @Test func everyLookHasAGradientOrSolidBodyAndAShadow() {
        for look in PointerLook.allCases {
            let (document, id) = Self.rigged(look: look)
            let layer = document.layer(id: id)
            #expect(layer?.path?.fill != nil, "\(look)")
            #expect(layer?.style.shadows.isEmpty == false, "\(look)")
            #expect(!look.title.isEmpty)
        }
    }

    // MARK: - On disk

    @Test func theRigReadsBackAndALayerWithoutOneWritesNothingNew() throws {
        let (document, id) = Self.rigged([Self.create, Self.field])
        let layer = try #require(document.layer(id: id))
        let data = try JSONEncoder().encode(layer)
        let back = try JSONDecoder().decode(Layer.self, from: data)
        #expect(back.pointer == layer.pointer)
        let plain = Layer(name: "Plain", content: .annotation(AnnotationContent(shape: .rectangle, strokeWidth: 1,
                                                                                 start: .zero, end: CGPoint(x: 5, y: 5))),
                          frame: CGRect(x: 0, y: 0, width: 5, height: 5))
        let words = String(decoding: try JSONEncoder().encode(plain), as: UTF8.self)
        #expect(!words.contains("pointer"))
    }

    @Test func aDuplicatedPointerIsStillAPointer() throws {
        let (document, id) = Self.rigged()
        let layer = try #require(document.layer(id: id))
        #expect(layer.duplicated().pointer == layer.pointer)
    }
}

/// A pointer that makes a recording's own clicks (`PointerRig.swift`).
@Suite("A pointer that follows a recording's clicks")
struct PointerFromClicksTests {

    @Test func eachKeptClickBecomesAPointerClickOnTheCanvas() throws {
        // A 2000 x 1000 recording drawn at half size from 0 to 12 s.
        let (document, clipID) = ClickEffectTests.rippling()
        let clicks = document.pointerClicks(fromClip: clipID, recorded: nil)
        #expect(clicks.map(\.atMS) == [2000, 5000])
        #expect(abs(clicks[0].point.x - 750) < 0.5 && abs(clicks[0].point.y - 200) < 0.5)
        #expect(abs(clicks[1].point.x - 200) < 0.5 && abs(clicks[1].point.y - 400) < 0.5)
    }

    @Test func aHiddenClickIsLeftOut() {
        var (document, clipID) = ClickEffectTests.rippling()
        document.setClickHidden(onClip: clipID, clickID: ClickEffectTests.first.id, true)
        #expect(document.pointerClicks(fromClip: clipID, recorded: nil).map(\.atMS) == [5000])
    }

    @Test func thePointerItMakesPressesWhereTheRecordingClicked() throws {
        var (document, clipID) = ClickEffectTests.rippling()
        let id = try document.addPointer(followingClip: clipID, recorded: nil).get()
        let rig = try #require(document.layer(id: id)?.pointer)
        #expect(rig.clicks.count == 2)
        let pressed = try #require(document.drawn(atTimeMS: 2000).layers.first { $0.id == id })
        let tip = PointerRigTests.tip(pressed, rig: rig)
        #expect(abs(tip.x - 750) < 1.5 && abs(tip.y - 200) < 1.5)
    }

    @Test func aClipWithNoClicksSaysSo() {
        var document = ClickEffectTests.document(ClickEffectTests.clip())
        let clip = document.layers[0].id
        guard case .failure(let error) = document.addPointer(followingClip: clip, recorded: nil) else {
            Issue.record("a pointer was made from no clicks"); return
        }
        #expect(error.message.contains("no clicks"))
    }
}
