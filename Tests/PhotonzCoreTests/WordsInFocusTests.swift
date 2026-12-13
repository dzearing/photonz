import CoreGraphics
import Foundation
@testable import PhotonzCore
import Testing

/// Words meant to be read are always in focus
/// (`words-meant-to-be-read-are-always-in-focus-lens`): the lens and the
/// camera's smear may soften whatever the viewer should not dwell on, never a
/// line they are reading. The Lamplighter pass 8 final shipped its pane words
/// at 8 to 9 px edges and its closing link at 5.6 px, because the focus was
/// keyed to distances the moving camera never matched under an f/1.2 lens.
@Suite("Words in focus")
struct WordsInFocusTests {

    /// A ten second video under an 85 mm wide open at f/1.2, focused on a
    /// card on the wall (depth 0), with a line of words standing 1200 points
    /// nearer.
    static func wallAndWords(wordsDepth: Double = 1200) -> PhotonzDocument {
        var doc = PhotonzDocument(canvasSize: CGSize(width: 1920, height: 1080))
        var card = Layer(name: "Card", content: .annotation(AnnotationContent(shape: .rectangle, strokeWidth: 4,
                                                                              colorHex: "#3366FF")),
                         frame: CGRect(x: 200, y: 300, width: 600, height: 400))
        card.turn3D = LayerTurn3D(depth: 0)
        var words = Layer(name: "Line", content: .text(TextContent(string: "dzearing.github.io/ghoztty")),
                          frame: CGRect(x: 800, y: 500, width: 320, height: 40))
        words.turn3D = LayerTurn3D(depth: wordsDepth)
        doc.layers = [card, words]
        doc.durationMS = 10_000
        doc.camera = SceneCamera.default.applying(.number(85), for: .cameraFocalLength)
        doc.focusLens(on: card.id, atMS: 0)
        doc.setCameraValue(.cameraAperture, 1.2, atDocumentTimeMS: 0)
        return doc
    }

    /// The blur circle across a 1080 frame of something at `depth` through
    /// the drawn camera.
    static func blur(at depth: Double, in shown: PhotonzDocument) throws -> Double {
        let camera = try #require(shown.camera)
        let n = try #require(camera.aperture)
        let canvas = shown.canvasSize
        return CameraLens.blurDiameter(focalLength: camera.focalLength, aperture: n,
                                       focus: camera.focusDistance(canvas: canvas),
                                       subject: camera.distance(ofDepth: depth, canvas: canvas), frameHeight: 1080,
                                       zoom: max(camera.zoom, SceneCamera.narrowestZoom) / 100)
    }

    @Test("The lens as keyed leaves the words a metre off plainly soft (the bug, reproduced)")
    func theLensAsKeyedBlursTheWords() throws {
        let doc = Self.wallAndWords()
        let raw = try #require(doc.camera?.shown(atMS: 5000, cycleMS: doc.documentDurationMS))
        var unguarded = doc
        unguarded.camera = raw
        let soft = try Self.blur(at: 1200, in: unguarded)
        #expect(soft > PhotonzDocument.readingBlur * 4, "f/1.2 a metre off focus is far past a pixel (\(soft))")
    }

    @Test("A line being read is drawn inside the depth of field")
    func aLineBeingReadIsSharp() throws {
        let shown = Self.wallAndWords().drawn(atTimeMS: 5000)
        #expect(try Self.blur(at: 1200, in: shown) <= PhotonzDocument.readingBlur + 1e-6)
        let read = shown.wordsBeingRead()
        #expect(read.count == 1 && read.first?.weight == 1)
    }

    @Test("Focus moves onto the words rather than stopping the whole picture down")
    func focusMovesOntoTheWords() throws {
        let shown = Self.wallAndWords().drawn(atTimeMS: 5000)
        let camera = try #require(shown.camera)
        let words = camera.distance(ofDepth: 1200, canvas: shown.canvasSize)
        #expect(abs(camera.focusDistance(canvas: shown.canvasSize) - words) < 0.01)
        // The wall a metre behind stays soft: the lens is still wide open.
        #expect(camera.aperture == 1.2)
        #expect(try Self.blur(at: 0, in: shown) > PhotonzDocument.readingBlur * 4)
    }

    @Test("Words marked not to be read keep whatever blur the lens gives them")
    func wordsNotToBeReadMayBlur() throws {
        var doc = Self.wallAndWords()
        doc.layers[1].meantToBeRead = false
        let shown = doc.drawn(atTimeMS: 5000)
        #expect(shown.wordsBeingRead().isEmpty)
        #expect(try Self.blur(at: 1200, in: shown) > PhotonzDocument.readingBlur * 4)
    }

    @Test("A picture marked to be read is held sharp like words")
    func aPictureMarkedToBeRead() throws {
        var doc = Self.wallAndWords()
        doc.layers[1].meantToBeRead = false
        doc.layers[0].turn3D = LayerTurn3D(depth: -360)
        doc.layers[0].meantToBeRead = true
        let shown = doc.drawn(atTimeMS: 5000)
        #expect(try Self.blur(at: -360, in: shown) <= PhotonzDocument.readingBlur + 1e-6)
    }

    @Test("Where no words are read the camera is drawn exactly as keyed")
    func noWordsNoChange() throws {
        var doc = Self.wallAndWords()
        doc.layers.removeLast()
        let shown = doc.drawn(atTimeMS: 5000)
        #expect(shown.camera == doc.camera?.shown(atMS: 5000, cycleMS: doc.documentDurationMS))
    }

    @Test("Words already in focus leave the focus where it was")
    func wordsAlreadySharp() throws {
        var doc = Self.wallAndWords(wordsDepth: 0.5)
        doc.layers[1].frame.origin.x = 1300
        let keyed = try #require(doc.camera?.shown(atMS: 5000, cycleMS: doc.documentDurationMS))
        let shown = doc.drawn(atTimeMS: 5000)
        #expect(shown.camera == keyed)
    }

    @Test("Two lines at different depths are both held sharp, stopping down only as far as that needs")
    func twoLinesBothSharp() throws {
        var doc = Self.wallAndWords()
        var second = doc.layers[1]
        second = Layer(name: "Second", content: second.content, frame: CGRect(x: 800, y: 600, width: 320, height: 40))
        second.turn3D = LayerTurn3D(depth: 900)
        doc.layers.append(second)
        let shown = doc.drawn(atTimeMS: 5000)
        #expect(try Self.blur(at: 1200, in: shown) <= PhotonzDocument.readingBlur + 1e-3)
        #expect(try Self.blur(at: 900, in: shown) <= PhotonzDocument.readingBlur + 1e-3)
        let n = try #require(shown.camera?.aperture)
        #expect(n > 1.2 && n < CameraLens.apertures.upperBound)
    }

    @Test("Words that are on the timeline but off screen do not pull the focus")
    func offScreenWordsDoNotCount() throws {
        var doc = Self.wallAndWords()
        doc.layers[1].frame.origin.x = 4000
        #expect(doc.drawn(atTimeMS: 5000).wordsBeingRead().isEmpty)
    }

    @Test("As words fade in the focus eases onto them, with no jump between frames")
    func focusEasesInWithTheWords() throws {
        var doc = Self.wallAndWords()
        let id = doc.layers[1].id
        doc.updateLayer(id: id) { layer in
            layer.motions = [LayerMotion(property: .opacity, from: .number(0), to: .number(100),
                                         timing: MotionTiming(startMS: 2000, durationMS: 1000),
                                         curve: .easeInOut, repeats: .once)]
        }
        var last: Double?
        var biggest = 0.0, total = 0.0
        var first: Double?
        for ms in stride(from: 1500, through: 3500, by: 33) {
            let camera = try #require(doc.drawn(atTimeMS: ms).camera)
            let focus = camera.focusDistance(canvas: doc.canvasSize)
            if let last { biggest = max(biggest, abs(focus - last)) }
            first = first ?? focus
            last = focus
        }
        total = abs((last ?? 0) - (first ?? 0))
        #expect(total > 0.5, "the focus travels about a metre")
        #expect(biggest < total * 0.15, "no frame carries more than a seventh of the pull (\(biggest) of \(total))")
    }

    @Test("Words shown on a solid's face are read where the face stands")
    func wordsOnAFace() throws {
        var (doc, pane, words) = SolidFaceTests.paneAndWords()
        _ = try doc.agentSetModel(AgentModelScreenCall(layer: pane.id.uuidString, surface: "Front",
                                                       show: words.id.uuidString)).get()
        var wall = Layer(name: "Wall", content: .annotation(AnnotationContent(shape: .rectangle, strokeWidth: 4,
                                                                              colorHex: "#3366FF")),
                         frame: CGRect(x: 900, y: 300, width: 600, height: 400))
        wall.turn3D = LayerTurn3D(depth: -400)
        doc.layers.insert(wall, at: 0)
        doc.durationMS = 10_000
        doc.camera = SceneCamera.default.applying(.number(85), for: .cameraFocalLength)
        doc.focusLens(on: wall.id, atMS: 0)
        doc.setCameraValue(.cameraAperture, 1.2, atDocumentTimeMS: 0)
        let shown = doc.drawn(atTimeMS: 4000)
        let read = shown.wordsBeingRead()
        #expect(read.map(\.id) == [words.id])
        let paneDepth = try #require(shown.focusDepth(of: pane.id))
        #expect(abs((read.first?.depth ?? 0) - paneDepth) < 1e-6)
        #expect(try Self.blur(at: paneDepth, in: shown) <= PhotonzDocument.readingBlur + 1e-6)
    }

    @Test("Typed words count from their first letter, easing in over half a second")
    func typedWordsCountFromTheirFirstLetter() throws {
        var doc = Self.wallAndWords()
        let id = doc.layers[1].id
        let given = doc.setTextReveal(TextReveal(style: .typewriter, unit: .letter, staggerMS: 40,
                                                 startMS: 4000), layerID: id)
        #expect(given)
        doc.updateLayer(id: id) { layer in
            guard case .text(var text) = layer.content else { return }
            text.reveal?.startMS = 4000
            layer.content = .text(text)
        }
        #expect(doc.drawn(atTimeMS: 3900).wordsBeingRead().isEmpty)
        let early = try #require(doc.drawn(atTimeMS: 4100).wordsBeingRead().first)
        #expect(early.weight > 0 && early.weight < 1)
        #expect(doc.drawn(atTimeMS: 4600).wordsBeingRead().first?.weight == 1)
    }

    @Test("The camera's smear is cut to a pixel and a half while words are read")
    func smearIsShortWhileReading() throws {
        var shown = Self.wallAndWords().drawn(atTimeMS: 5000)
        let slide = (0..<16).map { CGAffineTransform(translationX: -CGFloat($0) * 2, y: 0) }
        shown.camera?.frameSmear = MotionSmear(samples: slide, span: 30)
        let kept = shown.keepingWordsSharp()
        let smear = try #require(kept.camera?.frameSmear)
        #expect(smear.span <= PhotonzDocument.readingSmear * 1080 / 1080 + 1e-6)
        let far = try #require(smear.samples.last)
        #expect(abs(far.tx) <= PhotonzDocument.readingSmear + 1e-6)
        // With nothing read, the smear is the camera's own.
        var empty = shown
        empty.layers.removeLast()
        #expect(empty.keepingWordsSharp().camera?.frameSmear?.span == 30)
    }

    @Test("Whether a layer's words are meant to be read is saved only when it is said")
    func codable() throws {
        var layer = Layer(name: "Line", content: .text(TextContent(string: "Read me")),
                          frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        let plain = String(decoding: try JSONEncoder().encode(layer), as: UTF8.self)
        #expect(!plain.contains("meantToBeRead"))
        #expect(layer.readsAsWords)
        layer.meantToBeRead = false
        let back = try JSONDecoder().decode(Layer.self, from: JSONEncoder().encode(layer))
        #expect(back.meantToBeRead == false && !back.readsAsWords)
        let picture = Layer(name: "Card", content: .annotation(AnnotationContent(shape: .rectangle)),
                            frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        #expect(!picture.readsAsWords)
    }
}
