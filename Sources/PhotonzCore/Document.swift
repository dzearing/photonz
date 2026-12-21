import CoreGraphics
import Foundation

/// The photonz document: a canvas plus an ordered stack of layers.
/// Index 0 renders at the bottom. Pure value type — all mutation goes
/// through methods so commands/undo can wrap them uniformly.
public struct PhotonzDocument: Hashable, Codable, Sendable {
    /// A merged clip's sound is worked out at the canvas size and pixel scale,
    /// so a write to either starts the worked-out answers again too.
    public var canvasSize: CGSize { didSet { derived = DocumentDerived() } }
    /// Every write starts the worked-out answers again (`DocumentDerived`).
    public var layers: [Layer] { didSet { derived = DocumentDerived() } }
    /// Bitmap pixels per logical point of the source capture (1 for non-Retina,
    /// 2 for a Retina screenshot). Measures divide raw pixel distances by this to
    /// read out in points. Set from the capture's `backingScaleFactor`.
    public var pixelScale: CGFloat { didSet { derived = DocumentDerived() } }
    /// The named colors this document's layers point at
    /// (`docs/design/ui-building.md`, step D8). Styles live in the document
    /// they were made in, the same way components do.
    public var colorStyles: [ColorStyle]
    /// The named text treatments this document's text points at
    /// (`TextStyleLibrary.swift`). The other half of the same shelf: a style is
    /// a named colour or a named way of setting text, and both live in the
    /// document they were made in.
    public var textStyles: [TextStyle]
    /// The named effects this document's layers point at
    /// (`EffectStyles.swift`). The third of the three kinds a style comes in: a
    /// shadow, a glow, a border or a blur somebody tuned once and gave a name
    /// to, kept in the document it was made in like the other two.
    public var effectStyles: [EffectStyle]
    /// The named lines this document's paths point at (`SavedStrokes.swift`).
    public var savedStrokes: [SavedStroke] = []
    /// The guides pinned onto this picture (`CanvasGuide`). They live here
    /// rather than in the app's settings because a guide marking the left
    /// margin of one screenshot means nothing in another: two windows on two
    /// documents each keep their own, and closing and reopening one brings its
    /// guides back with it.
    public var guides: [CanvasGuide]
    /// Where the canvas grid counts from, in document points. Here for the same
    /// reason the guides are: a zero point lined up with the content of one
    /// screenshot is meaningless in the next picture you open. Everything ELSE
    /// about the grid — whether it shows, whether it snaps, its spacing, its
    /// bold rhythm, its cell — is about how you like to work and stays an app
    /// preference in `CanvasGridStore`.
    public var gridOrigin: CGPoint {
        get { storedGridOrigin }
        // A zero point that is not a number is a canvas with nothing drawn on
        // it, so the corner is what an unusable number becomes.
        set { storedGridOrigin = newValue.x.isFinite && newValue.y.isFinite ? newValue : .zero }
    }
    private var storedGridOrigin: CGPoint
    /// How long one lap of the animation is, in milliseconds, or nil while
    /// nobody has said: the far commoner case, where the lap is simply as long
    /// as the last thing to finish (`MotionStrip.swift`).
    ///
    /// It has to be sayable, because a lap that always grew to fit its longest
    /// motion could never have a bar running PAST the point it starts over —
    /// and a bar overrunning the restart is precisely what a lag in something
    /// that loops is. It also means the ruler holds still while a bar is
    /// dragged along it, instead of rescaling under the hand that is dragging.
    public var motionCycleMS: Int?
    /// That this picture is animated by keys on its lap, and whether the lap
    /// repeats, or nil where nobody has pressed Add Key on it
    /// (`PictureKeys.swift`). A document with time ignores it: its clock is
    /// its own.
    public var keyLap: KeyLap?
    /// That this picture's CANVAS was made to be an icon: File, New, Image,
    /// Icon or App Icon said so. It is about the canvas and nothing else, so
    /// the canvas answers what a frame of its size would (`IconCanvas.swift`),
    /// and a screen laid on it is still a screen. It is not a kind of
    /// document, and judging by size instead would give every square PNG
    /// keylines.
    public var madeAsIcon = false
    /// How many units across an icon picture is when that is not the usual 24:
    /// an SVG opened from another grid (`SVGOpening`). Nil on everything else.
    public var iconPictureGrid: CGFloat?
    /// When this drawing's exported SVG plays and whether it follows the
    /// page's colour: what the Export sheet last chose for it, so Copy SVG,
    /// Preview as Web Page and the next export say the same (`SVGPlayback`).
    public var svgPlayback = SVGPlayback.standard
    /// How long this document runs for, in milliseconds, or nil for a document
    /// with no time in it: the far commoner case, and every document anybody
    /// has today (`DocumentTime.swift`).
    ///
    /// It has to be sayable rather than read off the layers, because a
    /// duration that always ended with the last clip could never hold on a
    /// frame after it. A document with a duration is a document with a
    /// timeline; one without is exactly the window everybody has been using.
    public var durationMS: Int? {
        get { storedDurationMS }
        // A document a millisecond long, or none, is not a document with time
        // in it. Nought is how a duration gets cleared.
        set { storedDurationMS = (newValue ?? 0) > 0 ? newValue : nil }
    }
    private var storedDurationMS: Int? { didSet { derived = DocumentDerived() } }
    /// The length File > New Video was given, or nil for every document that
    /// was not started that way (`ChosenVideoLength.swift`). A floor, not a
    /// length: the video runs at least this long however short what is on it
    /// is, and longer when something longer lands.
    public internal(set) var chosenLengthMS: Int?
    /// What the app has read off the pictures in this document, so a separated
    /// run's row says its words the moment the file opens rather than after a
    /// second of background reading (`ReadWords.swift`).
    ///
    /// It is words and the bitmap they came off, never pixels. It is filed
    /// outside history and outside the saved baseline, so reading spends no
    /// undo step and does not make a file look edited; it rides along with the
    /// next save the person makes.
    public var readWords = ReadWords()
    /// The timeline's tracks, top to bottom, once anybody has changed one
    /// (`DocumentTracks.swift`). Empty is every document nobody has, whose
    /// timeline still shows a track per clip, worked out as it is read.
    public var tracks: [DocumentTrack] = [] { didSet { derived = DocumentDerived() } }
    /// The groups tracks have been gathered into.
    public var trackGroups: [DocumentTrackGroup] = []
    /// The recordings and sounds this document has been given, in the order
    /// they came in: the Library's media pool (`DocumentClipMedia.swift`). A
    /// file stays here after its last clip is cut away.
    public var media: [DocumentMediaSource] = []
    /// The markers dropped on the timeline's ruler, earliest first
    /// (`TimelineMarks.swift`).
    public internal(set) var markers: [TimelineMarker] = []
    /// Where the In and Out marks sit on the ruler, where they have been set.
    public internal(set) var markInMS: Int?
    public internal(set) var markOutMS: Int?
    /// How every caption in this document looks, once captions have landed or
    /// somebody has picked a look (`CaptionLook.swift`).
    public var captionLook: CaptionLook?
    /// The sounds the app has already listened to for captions, so opening
    /// the document again never listens again behind somebody's back.
    public internal(set) var captionsListenedTo: [UUID] = []
    /// The ORIGINALS of this document's components: the drawings every
    /// instance is filled from and Edit Original opens, kept here rather than
    /// in `layers` so nothing that draws, exports or picks from the picture
    /// ever meets one (`ComponentLibrary.swift`). Top-level layers, each a
    /// main, in the order the Library lists them. Writing it starts the kept
    /// answers again, since the document's mains are one of them.
    public var componentOriginals: [Layer] = [] { didSet { derived = DocumentDerived() } }
    /// The camera every frame of this document is seen through
    /// (`Space3D.swift`). Nil is the default camera, which leaves a document
    /// nobody has turned in 3D looking exactly as it does, and is every
    /// document written before this existed.
    public var camera: SceneCamera?
    /// The one light the scene is lit by (`SceneLight.swift`): every piece
    /// casts its shadow from it onto what is behind it. Nil is no light, which
    /// is every document written before the light existed.
    public var light: SceneLight?
    /// How the modelling view looks at a model (`ModelerDisplay.swift`): its
    /// display mode and what else it shows. Nil is the view's defaults, and
    /// every document nobody modelled in.
    public var modelerView: ModelerViewSettings?
    /// Reference drawings stood in the modelling view's standard views to
    /// trace over (`ModelerBlueprint.swift`): every solid in the document
    /// sees them, and nothing draws or exports them. Empty is none, and
    /// every document written before they existed.
    public var blueprints: [ModelerBlueprint] = []
    /// What has been worked out from the layers, the tracks and the component
    /// library, kept until one of them changes (`DocumentDerived.swift`). Not content: never compared, hashed
    /// or saved.
    var derived = DocumentDerived()

    /// Where everything wearing a trail or a burst has been, at the moment
    /// being drawn (`SparksEffect.swift`): set only on the copy handed to the
    /// renderer, never kept in the file.
    public var shownSparks: [SparkSource]?

    public init(canvasSize: CGSize, layers: [Layer] = [], pixelScale: CGFloat = 1,
                colorStyles: [ColorStyle] = [], textStyles: [TextStyle] = [],
                effectStyles: [EffectStyle] = [],
                guides: [CanvasGuide] = [], gridOrigin: CGPoint = .zero) {
        self.canvasSize = canvasSize
        self.layers = layers
        self.pixelScale = pixelScale
        self.colorStyles = colorStyles
        self.textStyles = textStyles
        self.effectStyles = effectStyles
        self.guides = guides
        self.storedGridOrigin = gridOrigin.x.isFinite && gridOrigin.y.isFinite ? gridOrigin : .zero
    }

    private enum CodingKeys: String, CodingKey {
        case canvasSize, layers, pixelScale, colorStyles, textStyles, effectStyles, savedStrokes, guides
        case gridOriginX, gridOriginY, motionCycleMS, keyLap, readWords, durationMS
        case tracks, trackGroups, media, markers, markInMS, markOutMS
        case captionLook, captionsListenedTo, componentOriginals, camera, light, madeAsIcon, iconPictureGrid
        case svgPlayback, chosenLengthMS, modelerView, blueprints
    }

    /// A document with no styles in it writes no styles key, so one saved
    /// before styles existed is byte for byte what it was. Guides and the
    /// grid's zero point follow the same rule.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(canvasSize, forKey: .canvasSize)
        try c.encode(layers, forKey: .layers)
        try c.encode(pixelScale, forKey: .pixelScale)
        if !colorStyles.isEmpty { try c.encode(colorStyles, forKey: .colorStyles) }
        if !textStyles.isEmpty { try c.encode(textStyles, forKey: .textStyles) }
        if !effectStyles.isEmpty { try c.encode(effectStyles, forKey: .effectStyles) }
        if !savedStrokes.isEmpty { try c.encode(savedStrokes, forKey: .savedStrokes) }
        if !guides.isEmpty { try c.encode(guides, forKey: .guides) }
        if gridOrigin != .zero {
            try c.encode(gridOrigin.x, forKey: .gridOriginX)
            try c.encode(gridOrigin.y, forKey: .gridOriginY)
        }
        // A lap nobody has written down is not written down: a document whose
        // cycle simply follows its longest motion saves byte for byte as it did
        // before laps could be written down at all.
        if let motionCycleMS { try c.encode(motionCycleMS, forKey: .motionCycleMS) }
        // ...and the same for a picture nobody has keyed.
        try c.encodeIfPresent(keyLap, forKey: .keyLap)
        // A document with no time in it writes no duration, so every picture
        // saved before time existed is byte for byte what it was.
        if let durationMS { try c.encode(durationMS, forKey: .durationMS) }
        // ...and only a video started with New Video says what length it was
        // given.
        try c.encodeIfPresent(chosenLengthMS, forKey: .chosenLengthMS)
        // A document nothing has been read off writes no readings key, so one
        // saved before the app kept its reading is byte for byte what it was.
        if !readWords.isEmpty { try c.encode(readWords, forKey: .readWords) }
        // A timeline nobody has changed a track on writes no tracks, so every
        // recording saved before tracks existed is byte for byte what it was.
        if !tracks.isEmpty { try c.encode(tracks, forKey: .tracks) }
        if !trackGroups.isEmpty { try c.encode(trackGroups, forKey: .trackGroups) }
        // A document given no recording or sound writes no media key, so every
        // file saved before the shelf held them is byte for byte what it was.
        if !media.isEmpty { try c.encode(media, forKey: .media) }
        // Same rule for the ruler's markers and marks.
        if !markers.isEmpty { try c.encode(markers, forKey: .markers) }
        if let markInMS { try c.encode(markInMS, forKey: .markInMS) }
        if let markOutMS { try c.encode(markOutMS, forKey: .markOutMS) }
        // ...and for captions' look and what was listened to.
        if let captionLook { try c.encode(captionLook, forKey: .captionLook) }
        if !captionsListenedTo.isEmpty { try c.encode(captionsListenedTo, forKey: .captionsListenedTo) }
        // A document with no components writes no library, so every file saved
        // before originals left the canvas is byte for byte what it was.
        if !componentOriginals.isEmpty { try c.encode(componentOriginals, forKey: .componentOriginals) }
        // A document nobody set a camera on writes none, so every file saved
        // before the camera existed is byte for byte what it was.
        try c.encodeIfPresent(camera, forKey: .camera)
        // ...and the same for the light.
        try c.encodeIfPresent(light, forKey: .light)
        // ...and for how the modelling view last looked at a model.
        try c.encodeIfPresent(modelerView, forKey: .modelerView)
        // ...and for the blueprints, written only when there are some.
        if !blueprints.isEmpty { try c.encode(blueprints, forKey: .blueprints) }
        // Only a picture made as an icon says so, so every other file is byte
        // for byte what it was.
        if madeAsIcon { try c.encode(madeAsIcon, forKey: .madeAsIcon) }
        try c.encodeIfPresent(iconPictureGrid, forKey: .iconPictureGrid)
        // Only a choice somebody made is written, so every other file is
        // byte for byte what it was.
        if !svgPlayback.isStandard { try c.encode(svgPlayback, forKey: .svgPlayback) }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        canvasSize = try c.decode(CGSize.self, forKey: .canvasSize)
        // A shape saved before the Outline row left Appearance carries its edge
        // as its own stroke. It opens as a Border in the Effects list instead,
        // painting exactly the same pixels (`OutlineRetirement.swift`).
        layers = try c.decode([Layer].self, forKey: .layers).map { $0.retiringItsOutline() }
        // `pixelScale` postdates the format; legacy documents omit it.
        pixelScale = try c.decodeIfPresent(CGFloat.self, forKey: .pixelScale) ?? 1
        // `colorStyles` postdates it too; a document from before has none.
        colorStyles = try c.decodeIfPresent([ColorStyle].self, forKey: .colorStyles) ?? []
        // The named text treatments postdate the named colours; a document
        // written before them has none.
        textStyles = try c.decodeIfPresent([TextStyle].self, forKey: .textStyles) ?? []
        // The named effects postdate both; a document written before them has
        // none.
        effectStyles = try c.decodeIfPresent([EffectStyle].self, forKey: .effectStyles) ?? []
        savedStrokes = try c.decodeIfPresent([SavedStroke].self, forKey: .savedStrokes) ?? []
        // ...and so do the guides and the grid's zero point.
        guides = try c.decodeIfPresent([CanvasGuide].self, forKey: .guides) ?? []
        let x = try c.decodeIfPresent(CGFloat.self, forKey: .gridOriginX) ?? 0
        let y = try c.decodeIfPresent(CGFloat.self, forKey: .gridOriginY) ?? 0
        storedGridOrigin = x.isFinite && y.isFinite ? CGPoint(x: x, y: y) : .zero
        // Nothing written means the lap follows the longest motion, which is
        // what every document written before this did.
        motionCycleMS = try c.decodeIfPresent(Int.self, forKey: .motionCycleMS)
        keyLap = try c.decodeIfPresent(KeyLap.self, forKey: .keyLap)
        // Nothing written means no time in the document, which is what every
        // document written before this did.
        storedDurationMS = try c.decodeIfPresent(Int.self, forKey: .durationMS)
        chosenLengthMS = try c.decodeIfPresent(Int.self, forKey: .chosenLengthMS)
        // Nothing written means nothing has been read off this document's
        // pictures yet, which is what every document written before this did:
        // it is read in the background on open, exactly as it was.
        readWords = try c.decodeIfPresent(ReadWords.self, forKey: .readWords) ?? ReadWords()
        tracks = try c.decodeIfPresent([DocumentTrack].self, forKey: .tracks) ?? []
        trackGroups = try c.decodeIfPresent([DocumentTrackGroup].self, forKey: .trackGroups) ?? []
        media = try c.decodeIfPresent([DocumentMediaSource].self, forKey: .media) ?? []
        markers = try c.decodeIfPresent([TimelineMarker].self, forKey: .markers) ?? []
        markInMS = try c.decodeIfPresent(Int.self, forKey: .markInMS)
        markOutMS = try c.decodeIfPresent(Int.self, forKey: .markOutMS)
        captionLook = try c.decodeIfPresent(CaptionLook.self, forKey: .captionLook)
        captionsListenedTo = try c.decodeIfPresent([UUID].self, forKey: .captionsListenedTo) ?? []
        // Nothing written is a document whose originals, if any, are still on
        // its canvas: the editor moves them here when it opens one
        // (`History.init`, `parkOriginals`).
        componentOriginals = try c.decodeIfPresent([Layer].self, forKey: .componentOriginals)?
            .map { $0.retiringItsOutline() } ?? []
        camera = try c.decodeIfPresent(SceneCamera.self, forKey: .camera)
        light = try c.decodeIfPresent(SceneLight.self, forKey: .light)
        modelerView = try c.decodeIfPresent(ModelerViewSettings.self, forKey: .modelerView)
        blueprints = (try? c.decodeIfPresent([ModelerBlueprint].self, forKey: .blueprints)) ?? []
        madeAsIcon = try c.decodeIfPresent(Bool.self, forKey: .madeAsIcon) ?? false
        iconPictureGrid = try c.decodeIfPresent(CGFloat.self, forKey: .iconPictureGrid)
        svgPlayback = try c.decodeIfPresent(SVGPlayback.self, forKey: .svgPlayback) ?? .standard
        // Captions saved as a plain group of cues open as one Captions layer.
        adoptingCaptionGroups()
        // A zoom written before zooms were aimed at what is seen opens showing
        // what its box showed (`ZoomStage.swift`). Last, once the canvas and
        // the clock it is read against are both in.
        if allLayers.contains(where: { $0.zooms?.contains { $0.aimedAtWhatIsSeen != true } == true }) {
            self = aimingZoomsAtWhatIsSeen()
        }
    }

    /// A new document built around a base image, which becomes the bottom layer.
    /// The background is born locked (Photoshop convention): clicks on it fall
    /// through to the marquee instead of dragging the whole image around.
    /// `pixelScale` carries the capture's backing scale so measures read in points.
    public static func withBaseImage(_ ref: ImageRef, pixelScale: CGFloat = 1) -> PhotonzDocument {
        let layer = Layer(name: "Background", content: .image(ref),
                          frame: CGRect(origin: .zero, size: ref.pixelSize),
                          isLocked: true)
        return PhotonzDocument(canvasSize: ref.pixelSize, layers: [layer], pixelScale: pixelScale)
    }

    // MARK: - Layer access

    /// Every layer in the document, groups and their contents alike, in
    /// draw order with each group listed before what it holds.
    public var allLayers: [Layer] {
        layers.flatMap(\.selfAndDescendants)
    }

    /// Visit every layer in `allLayers` order without building the list. A
    /// question asked once per bar on a long timeline has to be one pass
    /// that copies nothing, or a hundred bars make it a hundred squared.
    public func forEachLayer(_ body: (Layer) throws -> Void) rethrows {
        func walk(_ list: [Layer]) throws {
            for index in list.indices {
                try body(list[index])
                if case .group(let group) = list[index].content { try walk(group.children) }
            }
        }
        try walk(layers)
    }

    /// Whether any layer anywhere in the tree answers yes, stopping at the
    /// first that does: what `allLayers.contains(where:)` says, without
    /// copying every layer out of the document to ask it.
    public func containsLayer(where test: (Layer) -> Bool) -> Bool {
        layers.indices.contains { layers[$0].containsSelfOrDescendant(where: test) }
    }

    /// The ids of `allLayers`, in the same order, without copying a layer:
    /// a caption carries its every word, so a list of 170 of them is a lot to
    /// build just to read their ids.
    public var allLayerIDs: [UUID] {
        var ids: [UUID] = []
        func walk(_ list: [Layer]) {
            for index in list.indices {
                ids.append(list[index].id)
                if case .group(let group) = list[index].content { walk(group.children) }
            }
        }
        walk(layers)
        return ids
    }

    /// Every layer in the document **in the order the layers panel reads them**:
    /// topmost first, with a group's contents directly under it.
    ///
    /// The same walk `panelRows` makes, over the layers rather than over rows,
    /// so any surface that has to agree with the panel about the stack — the
    /// timeline above all — can agree with it by construction
    /// (`LayerCompositing.swift`).
    public var allLayersTopDown: [Layer] {
        var found: [Layer] = []
        func walk(_ list: [Layer]) {
            for layer in list.reversed() {
                found.append(layer)
                if layer.isGroup { walk(layer.children) }
            }
        }
        walk(layers)
        return found
    }

    /// Finds a layer anywhere in the tree, inside groups included. For a
    /// document with no groups this is exactly the flat lookup it always was.
    public func layer(id: UUID) -> Layer? {
        // By index, so each layer walked past is read in place rather than
        // copied out: a caption carries its every word, and every bar on a
        // long timeline asks this several times as it draws.
        func search(_ list: [Layer]) -> Layer? {
            for index in list.indices {
                if list[index].id == id { return list[index] }
                if case .group(let group) = list[index].content, let found = search(group.children) {
                    return found
                }
            }
            return nil
        }
        // ...and then the component library, so an original is found by id the
        // way every model command already finds a layer. The canvas never asks
        // for one: nothing in the picture carries an original's id.
        func originals() -> Layer? { componentOriginals.isEmpty ? nil : search(componentOriginals) }
        // A document asked again and again keeps where each layer is
        // (`DocumentDerived.layerPath`): on the hour-long reference edit the
        // timeline's bars and cuts asked this thousands of times a frame, and
        // the walk was an eighth of the main thread (2026-11-14).
        if let indexed = derived.layerPath(of: id, in: layers) {
            guard let path = indexed else { return originals() }
            return layer(atPath: path)
        }
        return search(layers) ?? originals()
    }

    /// The layer's slot in the TOP-LEVEL stack. Nil for a layer that lives
    /// inside a group — ask for its `path` instead.
    public func index(of id: UUID) -> Int? {
        layers.firstIndex { $0.id == id }
    }

    /// Where a layer sits in the tree: one index per level, outermost first,
    /// so `[1, 0]` is the bottom layer of the second top-level layer's group.
    /// Nil when the id is not in the document.
    public func path(of id: UUID) -> [Int]? {
        // By index, so the layers walked past are read in place, not copied.
        func search(_ list: [Layer], _ prefix: [Int]) -> [Int]? {
            for i in list.indices {
                if list[i].id == id { return prefix + [i] }
                if case .group(let group) = list[i].content, let found = search(group.children, prefix + [i]) {
                    return found
                }
            }
            return nil
        }
        // From the same kept index `layer(id:)` builds: placing a sheet of
        // components asks where each new layer sits, over and over, and the
        // walk was about a tenth of the hold as Ask landed one (2026-11-18).
        if let indexed = derived.layerPath(of: id, in: layers) { return indexed }
        return search(layers, [])
    }

    /// The layer at a tree path, nil if the path does not lead anywhere.
    public func layer(atPath path: [Int]) -> Layer? {
        // Walked in place, so only the layer found is copied.
        func walk(_ list: [Layer], _ depth: Int) -> Layer? {
            let index = path[depth]
            guard list.indices.contains(index) else { return nil }
            if depth == path.count - 1 { return list[index] }
            guard case .group(let group) = list[index].content else { return nil }
            return walk(group.children, depth + 1)
        }
        return path.isEmpty ? nil : walk(layers, 0)
    }

    /// What `body` reads off the top level layer called `id`, without copying
    /// the layer out of the document, or nil when no top level layer is. A
    /// lane of an hour long timeline asks this of every clip on it after
    /// every edit, and a clip is a lot to copy to read one fact off.
    public func readingClip<T>(_ id: UUID, _ body: (Layer) -> T) -> T? {
        guard let index = topLevelIndex[id] else { return nil }
        return layers.withUnsafeBufferPointer { body($0[index]) }
    }

    /// Whether the top level layer called `id` answers yes, without copying it
    /// out of the document.
    public func clip(_ id: UUID, is test: (Layer) -> Bool) -> Bool {
        guard let index = topLevelIndex[id] else { return false }
        return test(layers[index])
    }

    /// Whether a top level layer is called `id`.
    public func hasClip(_ id: UUID) -> Bool { topLevelIndex[id] != nil }

    /// Whether the top level layer called `id` is, all of it, as it is in
    /// `other`: what an edit somewhere else in the document left alone.
    public func clipIsUnchanged(_ id: UUID, since other: PhotonzDocument) -> Bool {
        guard let index = topLevelIndex[id], let was = other.topLevelIndex[id] else { return false }
        return layers.layer(at: index, isTheSameAs: was, in: other.layers)
    }

    /// The group a layer lives in, nil when it sits loose on the canvas.
    public func parentID(of id: UUID) -> UUID? {
        guard let path = path(of: id) else { return libraryParentID(of: id) }
        guard path.count > 1 else { return nil }
        return layer(atPath: Array(path.dropLast()))?.id
    }

    /// Where a layer's own coordinate space starts, in canvas coordinates: the
    /// sum of the origins of every group above it, and `.zero` for a layer
    /// sitting loose on the canvas.
    public func parentOrigin(of id: UUID) -> CGPoint? {
        // An original in the component library, or something inside one, is
        // measured in the library's own space, where each original stands at
        // the top level (`ComponentLibrary.swift`).
        guard let path = path(of: id) else { return libraryParentOrigin(of: id) }
        var origin = CGPoint.zero
        var list = layers
        for index in path.dropLast() {
            guard list.indices.contains(index) else { return nil }
            origin.x += list[index].frame.origin.x
            origin.y += list[index].frame.origin.y
            list = list[index].children
        }
        return origin
    }

    /// A layer's stored frame moved into canvas coordinates. For a top-level
    /// layer this is the frame itself, which is why nothing about a document
    /// without groups changes.
    public func canvasFrame(of id: UUID) -> CGRect? {
        guard let layer = layer(id: id), let origin = parentOrigin(of: id) else { return nil }
        return layer.frame.offsetBy(dx: origin.x, dy: origin.y)
    }

    /// The canvas-space box a layer and everything inside it occupies. Same as
    /// `canvasFrame` for a leaf; for a group it follows the contents.
    public func canvasBounds(of id: UUID) -> CGRect? {
        guard let layer = layer(id: id), let origin = parentOrigin(of: id) else { return nil }
        return layer.localBounds.offsetBy(dx: origin.x, dy: origin.y)
    }

    /// The same box as a person SEES it: for a text layer the words, without
    /// the empty room a measured text box carries on its far edges
    /// (`Layer.withoutSlack`), and for a 3D model the object as it is drawn
    /// (`drawnSolidBox`). What anything lining layers up, drawing chrome
    /// or reporting a size works in, so a label centres on its letters and a
    /// selection's box stops where the last one does.
    public func canvasContentBounds(of id: UUID) -> CGRect? {
        guard let layer = layer(id: id), let box = canvasBounds(of: id) else { return nil }
        if layer.model != nil, let drawn = drawnSolidBox(of: id) { return drawn }
        return layer.withoutSlack(box)
    }

    /// Every layer in canvas coordinates with the groups dissolved away: the
    /// leaves only, bottom-up, each one's frame moved into canvas space and
    /// each one carrying the visibility, lock and opacity of the groups above
    /// it. This is what anything that wants the leaves in canvas coordinates
    /// runs on — the package writer, which collects the images to save. The
    /// renderer walks the tree itself, because a group draws as one thing.
    ///
    /// A document with no groups hands back its own array untouched.
    public var flattenedLayers: [Layer] {
        guard layers.contains(where: \.isGroup) else { return layers }
        var out: [Layer] = []
        func walk(_ list: [Layer], origin: CGPoint, visible: Bool, locked: Bool, opacity: Double) {
            for layer in list {
                let visible = visible && layer.isVisible
                let locked = locked || layer.isLocked
                let opacity = opacity * layer.style.opacity
                if layer.isGroup {
                    walk(layer.children,
                         origin: CGPoint(x: origin.x + layer.frame.origin.x,
                                         y: origin.y + layer.frame.origin.y),
                         visible: visible, locked: locked, opacity: opacity)
                } else {
                    var flat = layer
                    flat.frame = layer.frame.offsetBy(dx: origin.x, dy: origin.y)
                    flat.isVisible = visible
                    flat.isLocked = locked
                    flat.style.opacity = opacity
                    out.append(flat)
                }
            }
        }
        walk(layers, origin: .zero, visible: true, locked: false, opacity: 1)
        return out
    }

    /// Edits the list a layer sits in, handing the callback that list and the
    /// layer's slot in it. A top-level layer takes the same single pass over
    /// the stack it always did, so a document with no groups pays nothing for
    /// them. Returns whether the layer was found.
    @discardableResult
    mutating func withSiblings(of id: UUID, _ mutate: (inout [Layer], Int) -> Void) -> Bool {
        if let index = layers.firstIndex(where: { $0.id == id }) {
            mutate(&layers, index)
            return true
        }
        guard layers.contains(where: \.isGroup), let path = path(of: id), path.count > 1
        else { return false }
        var found = false
        withChildren(atPath: Array(path.dropLast())) { children in
            guard let index = children.firstIndex(where: { $0.id == id }) else { return }
            mutate(&children, index)
            found = true
        }
        return found
    }

    /// Edits the CHILDREN of the group at `path`.
    mutating func withChildren(atPath path: [Int], _ mutate: (inout [Layer]) -> Void) {
        func descend(_ list: inout [Layer], _ path: ArraySlice<Int>) {
            guard let index = path.first, list.indices.contains(index) else { return }
            let rest = path.dropFirst()
            if rest.isEmpty {
                mutate(&list[index].children)
            } else {
                descend(&list[index].children, rest)
            }
        }
        descend(&layers, path[...])
    }

    /// The topmost editable layer under a canvas point. Top-down order;
    /// invisible and locked layers never hit. `zoom` keeps stroke hit slop
    /// constant in screen points.
    ///
    /// `captionPillSize` measures an arrow caption's pill, so a click beside a
    /// label lands on what is under the pointer rather than on the arrow. See
    /// `CaptionPillSizing`.
    public func hitTest(_ point: CGPoint, zoom: CGFloat = 1,
                        captionPillSize: CaptionPillSizing? = nil) -> Layer? {
        hitTestPath(point, zoom: zoom, captionPillSize: captionPillSize)
            .flatMap { layer(atPath: $0) }
    }

    /// The same search, reported as a tree path, so a caller that wants the
    /// GROUP a click landed in rather than the layer itself can walk back up.
    /// A hidden or locked group is skipped whole: nothing inside it can be
    /// picked without unhiding or unlocking it first.
    ///
    /// `throughLocks` answers for what is on screen rather than what can be
    /// edited: Preview tries a page, and a lock only ever meant "not while I
    /// am editing" (`ComponentPreview`).
    public func hitTestPath(_ point: CGPoint, zoom: CGFloat = 1,
                            captionPillSize: CaptionPillSizing? = nil,
                            throughLocks: Bool = false) -> [Int]? {
        // Where anything is seen in space, every layer is clicked where the
        // camera PUT it: the point is carried back onto the layer's own flat
        // plane before anything else is asked (`Space3D.swift`). `offset` is
        // where the stack's own space starts on the canvas, `projection` the
        // camera it is seen through and `inherited` the move a group keeping
        // its contents in space hands down. A document nothing is turned in
        // never reaches any of it.
        let space = isSeenInSpace ? projection : nil
        let pressed = point
        func search(_ list: [Layer], _ point: CGPoint, _ prefix: [Int],
                    order: [Int]? = nil, offset: CGPoint = .zero,
                    projection: Projection3D? = nil, inherited: Affine3D? = nil) -> [Int]? {
            for index in (order ?? Array(list.indices)).reversed() {
                let layer = list[index]
                guard layer.isVisible, throughLocks || !layer.isLocked else { continue }
                // A 3D model is clicked where it is drawn, which is not the
                // box its front is fitted in (`SolidPlacement.swift`).
                if layer.model != nil, let drawn = drawnSolidPoints(of: layer.id) {
                    if SolidPlacement.contains(pressed, in: SolidPlacement.hull(drawn), slop: zoom > 0 ? 2 / zoom : 2) {
                        return prefix + [index]
                    }
                    continue
                }
                var point = point
                var move: Affine3D?
                if let projection {
                    move = Self.joined(layer.spaceAffine(offset: offset), inherited)
                    // A group drawing straight through is not a card: its
                    // children are carried one by one, below.
                    if !(layer.isGroup && layer.drawsStraightThrough),
                       move != nil || !projection.leavesTheCanvasAlone {
                        let box = (layer.isGroup ? layer.localBounds : layer.frame)
                            .offsetBy(dx: offset.x, dy: offset.y)
                        guard let quad = Space3D.quad(of: box, through: move ?? .identity, projection),
                              Space3D.facesViewer(quad) || layer.turn3D?.drawsBackFace != false,
                              let map = Homography(box: box, to: quad),
                              let back = map.inverted?.apply(CGPoint(x: point.x + offset.x,
                                                                      y: point.y + offset.y))
                        else { continue }
                        point = CGPoint(x: back.x - offset.x, y: back.y - offset.y)
                    }
                }
                if let group = layer.group, let projection, layer.drawsStraightThrough {
                    // Its children draw straight onto the canvas, each carried
                    // by the move it hands down; a group keeping them in space
                    // draws the nearest last, so that is the one a click finds.
                    let inner = CGPoint(x: offset.x + layer.frame.origin.x, y: offset.y + layer.frame.origin.y)
                    let local = CGPoint(x: point.x - layer.frame.origin.x, y: point.y - layer.frame.origin.y)
                    let order = layer.keepsItsContentsInSpace
                        ? Self.depthOrder(of: group.children, offset: inner, inherited: move ?? .identity)
                        : nil
                    if let found = search(group.children, local, prefix + [index], order: order,
                                          offset: inner, projection: projection, inherited: move) {
                        return layer.isComponentInstance ? prefix + [index] : found
                    }
                    continue
                }
                if layer.isGroup {
                    // A turned group is clicked where the turn PUT it: the
                    // point steps back into the group's own upright space
                    // before anything inside is asked about it, so the walk
                    // below never has to know the group is on a slant.
                    var point = point
                    if !layer.transform.isIdentity {
                        point = point.applying(
                            layer.transform.affineTransform(around: layer.turnPivot).inverted())
                    }
                    // A container that cuts off what leaves it answers for everything
                    // inside it: what hangs off its edge is not on screen to be hit.
                    if layer.clipsToBounds, !layer.localBounds.contains(point) { continue }
                    let local = CGPoint(x: point.x - layer.frame.origin.x,
                                        y: point.y - layer.frame.origin.y)
                    // Inside a card of its own, what the group holds is seen
                    // through the camera put back where it started: the
                    // card took the camera's move (`Projection3D.unmoved`).
                    if let found = search(layer.children, local, prefix + [index],
                                          offset: CGPoint(x: offset.x + layer.frame.origin.x,
                                                          y: offset.y + layer.frame.origin.y),
                                          projection: projection?.unmoved) {
                        // A copy of a component answers for everything inside
                        // it: its contents belong to its original, so a click
                        // that lands on one of them picks the whole copy.
                        return layer.isComponentInstance ? prefix + [index] : found
                    }
                    // Nothing inside was hit, but a frame is a surface of its
                    // own: its empty room picks the frame itself.
                    if layer.isFrame, layer.localBounds.contains(point) { return prefix + [index] }
                } else if layer.contains(canvasPoint: point, zoom: zoom,
                                         captionPillSize: captionPillSize) {
                    return prefix + [index]
                }
            }
            return nil
        }
        // The top level is searched in the order it is DRAWN, so a click
        // lands on the caption that is on top of a title, not under it
        // (`CaptionsDrawOnTop.swift`).
        return search(layers, point, [], order: Self.drawingIndices(of: layers), projection: space)
    }

    /// The layers a marquee rubber-band captures: every visible, unlocked layer
    /// whose (transformed) bounds sit FULLY INSIDE `rect`, bottom-up. Fully
    /// inside — not intersecting — so sweeping around a cluster never grabs a
    /// long arrow that merely passes through. Locked layers (the background)
    /// and hidden layers never join.
    ///
    /// `context` is the group you have stepped INSIDE, the same one a click
    /// resolves against (`selectionTarget(at:zoom:inside:)`). A band swept
    /// while you are in there picks from that group's own pieces and nothing
    /// above them, so working on the three things inside a button never ends
    /// with two whole layers off the top of the document selected instead.
    /// Nil — or an id that is not a group you can be inside — is the top
    /// level, which is every sweep in a document without groups.
    /// The layers a band drawn while a path is showing its POINTS would pick
    /// up: everything it goes right round, except that path itself.
    ///
    /// A box drawn while a path shows its points means one of two things, and
    /// this is what tells them apart. A box that has gone right round
    /// something ELSE on the canvas is the gesture everybody already knows:
    /// take those layers. A box that has reached nothing but this shape is
    /// about this shape, so it gathers the shape's points — the box thrown
    /// round the WHOLE shape included, which is how all of them are taken at
    /// once.
    ///
    /// Without the exception, a path picked anywhere in the document took
    /// every band on the canvas with it: three shapes could not be swept up
    /// at all once one of them was picked, and the gesture did nothing
    /// visible rather than doing the wrong thing (found through
    /// switch-says-mixed-walk, 2026-09-19).
    public func layerIDs(swept rect: CGRect, besides path: UUID,
                         inside context: UUID? = nil) -> [UUID] {
        layerIDs(fullyInside: rect, inside: context).filter { $0 != path }
    }

    public func layerIDs(fullyInside rect: CGRect, inside context: UUID? = nil) -> [UUID] {
        guard rect.width > 0, rect.height > 0 else { return [] }
        // Out on the canvas, and anywhere there is no level to be inside: a
        // group that has gone, an id that was never a group, or a copy of a
        // component, which is one object whose insides belong to its original.
        guard let context, let group = layer(id: context), group.isOpenableGroup,
              let origin = parentOrigin(of: context) else {
            return layers.filter { sweepCatches($0, in: rect, from: .zero) }.map(\.id)
        }
        // Children are stored against their group's corner, so the band moves
        // into their space rather than every child being moved out of it.
        let corner = CGPoint(x: origin.x + group.frame.origin.x,
                             y: origin.y + group.frame.origin.y)
        let local = rect.offsetBy(dx: -corner.x, dy: -corner.y)
        // A container that cuts off what leaves it answers for what is inside
        // it: what hangs off its edge is not on screen to be swept, the same
        // way it is not there to be clicked.
        let clip = group.clipsToBounds
            ? group.localBounds.offsetBy(dx: -group.frame.origin.x, dy: -group.frame.origin.y)
            : nil
        return group.children.filter { child in
            guard sweepCatches(child, in: local, from: corner) else { return false }
            guard let clip else { return true }
            return clip.intersects(child.isGroup ? child.localBounds : child.frame)
        }.map(\.id)
    }

    /// Whether a band covering `rect` takes `layer` in, with both measured in
    /// the SAME space — the canvas for a top-level layer, its group's corner
    /// for a child, which is `corner` on the canvas.
    private func sweepCatches(_ layer: Layer, in rect: CGRect, from corner: CGPoint) -> Bool {
        guard layer.isVisible, !layer.isLocked else { return false }
        if layer.model != nil, let drawn = drawnSolidBox(of: layer.id) {
            return rect.offsetBy(dx: corner.x, dy: corner.y).contains(drawn)
        }
        // A group is grabbed whole or not at all: sweeping across half a
        // button never pulls its label out of it.
        // The box you can see: a band swept round a label's words catches
        // it, rather than stopping four points short of an edge that is
        // not drawn.
        var bounds = layer.turnBox
        if !layer.transform.isIdentity {
            let corners = layer.transformedCorners
            guard let first = corners.first else { return false }
            bounds = corners.dropFirst().reduce(CGRect(origin: first, size: .zero)) {
                $0.union(CGRect(origin: $1, size: .zero))
            }
        }
        // Turned in space, it is caught where the camera put it, measured in
        // the same space as the band.
        if isSeenInSpace, let quad = drawnQuad(of: layer.id), let origin = parentOrigin(of: layer.id) {
            bounds = Space3D.bounds(of: quad).offsetBy(dx: -origin.x, dy: -origin.y)
        }
        return rect.contains(bounds)
    }

    // MARK: - Layer mutation

    /// Adds a layer to the canvas. A layer arriving under a name the app wrote
    /// itself is numbered if that name is taken (`uniquelyNamed`), so a second
    /// rectangle is called "Rectangle 2" rather than "Rectangle" again.
    public mutating func addLayer(_ layer: Layer, at index: Int? = nil) {
        layers.insert(uniquelyNamed(layer), at: index.map { min(max(0, $0), layers.count) } ?? layers.count)
    }

    /// Puts a layer inside a group, at `index` among the group's own children
    /// (top of the group by default). The layer's frame is read as already
    /// being in the group's space. Returns false when `groupID` is not a group.
    @discardableResult
    public mutating func addLayer(_ layer: Layer, toGroup groupID: UUID, at index: Int? = nil) -> Bool {
        guard let path = path(of: groupID), self.layer(atPath: path)?.isGroup == true,
              !layer.selfAndDescendants.contains(where: { $0.id == groupID }) else { return false }
        let child = uniquelyNamed(layer)
        withChildren(atPath: path) { children in
            children.insert(child, at: index.map { min(max(0, $0), children.count) } ?? children.count)
        }
        return true
    }

    /// Moves a layer into a group (or out to the canvas with `toGroup: nil`),
    /// REWRITING its position so it does not jump: dragging a layer into a
    /// group leaves it exactly where it was on screen. Returns false when the
    /// move is impossible — an unknown id, a target that is not a group, or a
    /// group being dropped inside itself.
    @discardableResult
    public mutating func moveLayer(id: UUID, toGroup groupID: UUID?, at index: Int? = nil) -> Bool {
        guard let layer = layer(id: id), let from = parentOrigin(of: id) else { return false }
        var to = CGPoint.zero
        if let groupID {
            guard let target = self.layer(id: groupID), target.isGroup,
                  // A group dropped inside itself (or inside one of its own
                  // children) would be a loop with no way back out.
                  !layer.selfAndDescendants.contains(where: { $0.id == groupID }),
                  let origin = parentOrigin(of: groupID) else { return false }
            to = CGPoint(x: origin.x + target.frame.origin.x, y: origin.y + target.frame.origin.y)
        }
        guard var moved = removeLayer(id: id) else { return false }
        moved.frame = moved.frame.offsetBy(dx: from.x - to.x, dy: from.y - to.y)
        if let groupID {
            return addLayer(moved, toGroup: groupID, at: index)
        }
        addLayer(moved, at: index)
        return true
    }

    @discardableResult
    public mutating func removeLayer(id: UUID) -> Layer? {
        var removed: Layer?
        let found = withSiblings(of: id) { siblings, index in
            removed = siblings.remove(at: index)
        }
        if !found {
            withLibrarySiblings(of: id) { siblings, index in removed = siblings.remove(at: index) }
        }
        return removed
    }

    /// Removes every layer in `ids` in one mutation, so a batch delete is a
    /// single history step. Reaches inside groups; removing a group takes
    /// everything it holds with it. Unknown ids are ignored.
    public mutating func removeLayers(ids: Set<UUID>) {
        func prune(_ list: inout [Layer]) {
            list.removeAll { ids.contains($0.id) }
            for i in list.indices where list[i].isGroup {
                prune(&list[i].children)
            }
        }
        prune(&layers)
        // An original in the component library goes the same way.
        if !componentOriginals.isEmpty { prune(&componentOriginals) }
    }

    /// Which of `ids` a delete may actually take. A locked layer is left where
    /// it is: the lock is one promise, so it has to hold against every way to
    /// delete (the menu command, the row menu, the key) rather than only the
    /// key. A clip on a locked track, and anything inside it, is held the same
    /// way: the track's lock is a promise too, and a clip picked on the canvas
    /// or in Layers never went past the timeline's own guards. Unknown ids drop
    /// out too, so the count says exactly what would go.
    public func deletableLayerIDs(in ids: Set<UUID>) -> Set<UUID> {
        let onLockedTracks = layerIDsOnLockedTracks()
        return ids.filter { layer(id: $0)?.isLocked == false && !onLockedTracks.contains($0) }
    }

    /// Whether a delete over `ids` would remove anything: false while the only
    /// thing picked is locked, which is when Delete Layer greys out. The row's
    /// enablement and the command read this same answer, so the menu never
    /// offers a delete that would quietly do nothing.
    public func canDeleteLayers(ids: Set<UUID>) -> Bool {
        !deletableLayerIDs(in: ids).isEmpty
    }

    /// Moves a layer to a new slot AMONG ITS OWN SIBLINGS. A child reorders
    /// inside its group and never escapes it.
    public mutating func moveLayer(id: UUID, to newIndex: Int) {
        withSiblings(of: id) { siblings, index in
            let layer = siblings.remove(at: index)
            siblings.insert(layer, at: min(max(0, newIndex), siblings.count))
        }
    }

    /// Edits a layer wherever it lives, inside a group included.
    public mutating func updateLayer(id: UUID, _ mutate: (inout Layer) -> Void) {
        let found = withSiblings(of: id) { siblings, index in
            mutate(&siblings[index])
        }
        // An original lives in the component library, not the picture.
        if !found { withLibrarySiblings(of: id) { siblings, index in mutate(&siblings[index]) } }
    }

    /// Reorders layers from the layers panel, which lists them top-down
    /// (visual index 0 = topmost = last in `layers`). Source offsets and the
    /// destination use SwiftUI `onMove` semantics: the destination indexes the
    /// visual array *before* the moved rows are removed.
    public mutating func moveLayers(visualSources: IndexSet, visualDestination: Int) {
        var visual = Array(layers.reversed())
        let moved = visualSources.compactMap { visual.indices.contains($0) ? visual[$0] : nil }
        guard !moved.isEmpty else { return }
        let movedIDs = Set(moved.map(\.id))
        var destination = visualDestination - visualSources.count { $0 < visualDestination }
        visual.removeAll { movedIDs.contains($0.id) }
        destination = min(max(0, destination), visual.count)
        visual.insert(contentsOf: moved, at: destination)
        layers = visual.reversed()
    }

    /// One step of the Layers menu's arrange commands, applied to a whole
    /// selection at once.
    public enum RestackStep: Sendable, Hashable {
        case toFront, forward, backward, toBack
    }

    /// Moves every unlocked layer in `ids` one arrange step, together: the
    /// selected layers keep their relative order and the gaps between them,
    /// a member that already presses against the top (or the floor) pins the
    /// members behind it in place, and nothing passes the locked Background
    /// at the bottom. Locked members and unknown ids are ignored. Returns
    /// whether the stack changed, so a no-op never costs an undo step.
    @discardableResult
    public mutating func restackLayers(ids: Set<UUID>, _ step: RestackStep) -> Bool {
        // Arrange works inside one list at a time: a selection spanning a group
        // and the canvas restacks in each place, and a child never climbs out
        // of its group by pressing Bring to Front.
        var changed = false
        var lists = Set<[Int]>()
        for id in ids {
            guard let path = path(of: id) else { continue }
            lists.insert(Array(path.dropLast()))
        }
        for list in lists.sorted(by: { $0.count > $1.count }) {
            if list.isEmpty {
                var top = layers
                if Self.restack(&top, ids: ids, step) { layers = top; changed = true }
            } else {
                withChildren(atPath: list) { children in
                    changed = Self.restack(&children, ids: ids, step) || changed
                }
            }
        }
        return changed
    }

    private static func restack(_ layers: inout [Layer], ids: Set<UUID>, _ step: RestackStep) -> Bool {
        let moving = Set(layers.filter { ids.contains($0.id) && !$0.isLocked }.map(\.id))
        guard !moving.isEmpty else { return false }
        let floor = layers.prefix(while: \.isLocked).count
        let before = layers.map(\.id)
        switch step {
        case .toFront:
            let block = layers.filter { moving.contains($0.id) }
            layers.removeAll { moving.contains($0.id) }
            layers.append(contentsOf: block)
        case .toBack:
            let block = layers.filter { moving.contains($0.id) }
            layers.removeAll { moving.contains($0.id) }
            layers.insert(contentsOf: block, at: min(floor, layers.count))
        case .forward:
            // Top down, so a member that just moved up leaves its slot free
            // for the member beneath it, and a pinned member pins the rest.
            for i in stride(from: layers.count - 2, through: 0, by: -1)
            where moving.contains(layers[i].id) && !moving.contains(layers[i + 1].id) {
                layers.swapAt(i, i + 1)
            }
        case .backward:
            for i in layers.indices
            where i > floor && moving.contains(layers[i].id) && !moving.contains(layers[i - 1].id) {
                layers.swapAt(i, i - 1)
            }
        }
        return layers.map(\.id) != before
    }

    /// Duplicates every layer in `ids` in one mutation, each copy directly
    /// above its own original, so a multi-selection duplicates in a single
    /// history step. Returns the copies bottom-up. Unknown ids are ignored.
    @discardableResult
    public mutating func duplicateLayers(ids: Set<UUID>, offsetBy offset: CGPoint = .zero) -> [Layer] {
        var copies: [(copy: UUID, source: String)] = []
        func walk(_ list: inout [Layer]) {
            var result: [Layer] = []
            result.reserveCapacity(list.count)
            for var layer in list {
                if layer.isGroup, !ids.contains(layer.id) {
                    // A group that is not itself being duplicated may still
                    // hold something that is.
                    walk(&layer.children)
                }
                result.append(layer)
                if ids.contains(layer.id) {
                    let copy = layer.duplicated(offsetBy: offset)
                    copies.append((copy.id, layer.name))
                    result.append(copy)
                }
            }
            list = result
        }
        walk(&layers)
        nameDuplicates(copies)
        return copies.compactMap { layer(id: $0.copy) }
    }

    /// ⌥-drag: every layer in `origins` gets a copy directly above it, and it
    /// is the COPY that travels to the given canvas origin while the original
    /// stays exactly where it was. One mutation, so the copy and its move are
    /// one undo step and one ⌘Z puts the picture back as it was.
    ///
    /// A copy is a sibling of what it came from, so one made inside a group or
    /// a screen lands in that same group. A group carries its contents, and an
    /// id inside a group that is itself being copied is ignored: the group
    /// already took it, and copying it again would leave a stray inside the
    /// original. Returns the copies' ids, bottom-up; unknown ids are ignored.
    @discardableResult
    public mutating func duplicateLayers(movingCopiesTo origins: [UUID: CGPoint]) -> [UUID] {
        guard !origins.isEmpty else { return [] }
        var made: [(id: UUID, origin: CGPoint)] = []
        var sources: [(copy: UUID, source: String)] = []
        func walk(_ list: inout [Layer]) {
            var result: [Layer] = []
            result.reserveCapacity(list.count)
            for var layer in list {
                if layer.isGroup, origins[layer.id] == nil { walk(&layer.children) }
                result.append(layer)
                if let origin = origins[layer.id] {
                    let copy = layer.duplicated()
                    made.append((copy.id, origin))
                    sources.append((copy.id, layer.name))
                    result.append(copy)
                }
            }
            list = result
        }
        walk(&layers)
        // Placed after the whole tree is built, because a canvas origin is only
        // knowable once the copy is sitting in its parent.
        for entry in made { moveLayer(id: entry.id, toCanvasOrigin: entry.origin) }
        nameDuplicates(sources)
        return made.map(\.id)
    }

    /// Duplicates a layer directly above the original (panel context menu, ⌘V
    /// of a copied layer reuses `Layer.duplicated`). Returns the copy.
    @discardableResult
    public mutating func duplicateLayer(id: UUID, offsetBy offset: CGPoint = .zero) -> Layer? {
        var copy: (copy: UUID, source: String)?
        withSiblings(of: id) { siblings, index in
            let made = siblings[index].duplicated(offsetBy: offset)
            copy = (made.id, siblings[index].name)
            siblings.insert(made, at: index + 1)
        }
        guard let copy else { return nil }
        nameDuplicates([copy])
        return layer(id: copy.copy)
    }

    // MARK: - Grouping

    /// Wraps a selection in a new group, in one mutation so it is one undo step.
    ///
    /// The group's origin is the top left of what was selected, and each
    /// member's position is rewritten against it once, so nothing moves on
    /// screen. Only layers that share a parent can be wrapped together: the
    /// selected layer nearest the canvas (and topmost, on a tie) decides which
    /// list takes part, and ids elsewhere in the tree are left where they are
    /// rather than being yanked out of their group. Locked layers (the
    /// background) never join. Returns the new group, or nil when nothing
    /// could be grouped.
    @discardableResult
    public mutating func groupLayers(ids: Set<UUID>, name: String = "Group") -> Layer? {
        let paths = ids.compactMap { path(of: $0) }
        guard let anchor = paths.min(by: {
            $0.count != $1.count ? $0.count < $1.count : ($0.last ?? 0) > ($1.last ?? 0)
        }) else { return nil }
        let parent = Array(anchor.dropLast())
        var group: Layer?
        func build(_ list: inout [Layer]) {
            let members = list.filter { ids.contains($0.id) && !$0.isLocked }
            guard !members.isEmpty else { return }
            var union = members[0].localBounds
            for member in members.dropFirst() { union = union.union(member.localBounds) }
            let origin = union.origin
            let slot = list.lastIndex { ids.contains($0.id) && !$0.isLocked } ?? list.count
            let below = list[..<slot].count { ids.contains($0.id) && !$0.isLocked }
            let children = members.map { member -> Layer in
                var child = member
                child.frame = member.frame.offsetBy(dx: -origin.x, dy: -origin.y)
                return child
            }
            let made = Layer(name: name, content: .group(GroupContent(children: children)),
                             frame: CGRect(origin: origin, size: .zero))
            list.removeAll { ids.contains($0.id) && !$0.isLocked }
            list.insert(made, at: min(max(0, slot - below), list.count))
            group = made
        }
        if parent.isEmpty { build(&layers) } else { withChildren(atPath: parent) { build(&$0) } }
        return group
    }

    /// Dissolves a group, putting its children back into their grandparent's
    /// list in the group's own slot with their positions rewritten into that
    /// space, so nothing moves on screen. Returns the freed layers' ids,
    /// bottom-up; empty when `id` is not a group.
    @discardableResult
    public mutating func ungroupLayer(id: UUID) -> [UUID] {
        guard let group = layer(id: id), group.isGroup else { return [] }
        let origin = group.frame.origin
        let freed = group.children.map { child -> Layer in
            var child = child
            child.frame = child.frame.offsetBy(dx: origin.x, dy: origin.y)
            return child
        }
        withSiblings(of: id) { siblings, index in
            siblings.replaceSubrange(index...index, with: freed)
        }
        return freed.map(\.id)
    }

    /// Copies a region of the canvas into a new layer placed directly on top
    /// ("promote selection to layer"). The caller supplies the ImageRef for the
    /// rasterized region (rendering lives outside the core model).
    @discardableResult
    public mutating func promoteRegionToLayer(region: CGRect, rasterized ref: ImageRef, name: String = "Promoted Layer") -> Layer {
        let clamped = Geometry.clampCrop(region, toCanvas: canvasSize)
        let layer = Layer(name: name, content: .image(ref), frame: clamped)
        layers.append(layer)
        return layer
    }

    /// Layer ▸ New Layer via Cut (⇧⌘J): the piece goes on a layer of its OWN
    /// directly over the picture it came out of, and that picture's bitmap is
    /// replaced by `patched` — the same pixels with the space the piece came
    /// from filled in from what was around it.
    ///
    /// One mutation, so ONE undo puts back the piece, the hole and the fill
    /// together. Photoshop's Layer Via Cut leaves a hole; this is the same
    /// command with the hole healed, which is the whole reason it exists.
    ///
    /// The picture KEEPS ITS BOX. Nothing was taken away from it: the space
    /// was filled, so there are no fewer pixels to tighten to. That is what
    /// lets the locked Background stay the size of the picture here without
    /// needing a case of its own, unlike a region delete.
    ///
    /// Directly OVER the picture rather than on top of everything, and in the
    /// picture's OWN sibling space, so a screenshot inside a group cuts inside
    /// that group and an arrow somebody drew over the screenshot stays over
    /// the piece. Nil when `id` is not a picture.
    @discardableResult
    public mutating func cutRegionToLayer(id: UUID, patched: ImageRef,
                                          piece: ImageRef, pieceFrame: CGRect,
                                          name: String) -> Layer? {
        guard let source = layer(id: id), source.imageRef != nil else { return nil }
        let made = Layer(name: name, content: .image(piece), frame: pieceFrame)
        guard withSiblings(of: id, { siblings, index in
            siblings[index].content = .image(patched)
            siblings.insert(made, at: index + 1)
        }) else { return nil }
        return made
    }

    /// One piece Separate into Layers took out of a picture: what came out,
    /// where it sits in the SOURCE LAYER'S OWN sibling space (so a picture
    /// inside a group separates into that group), and what to call it.
    public struct SeparatedPiece: Equatable, Sendable {
        /// What the piece turned out to be.
        public enum Content: Equatable, Sendable {
            /// Pixels, with everything behind them transparent: a run of text,
            /// or a box the app could not read as anything simpler.
            case picture(ImageRef)
            /// A real rounded rectangle, in the layer's own space, that resizes
            /// and repaints like one you drew. A box only ever arrives this way
            /// when the picture SAID so: one flat colour, an edge that is
            /// either plainly there or plainly not, corners rounded the way
            /// they were in the screenshot.
            case shape(fill: RGBA, radii: CornerRadii, borderWidth: CGFloat,
                       borderColor: RGBA?)
        }

        public let frame: CGRect
        public let content: Content
        public let name: String
        /// What the piece's OWN body is called once it has had to become a
        /// group to hold what sat on it — "Fill" under a box that came out as
        /// a real rectangle, "Picture" under one that came out as pixels. The
        /// number stays on the group, so the list reads `Box 1 ▸ Fill, Text 9`
        /// rather than saying Box 1 twice. Unused by a piece that holds
        /// nothing.
        public let bodyName: String
        /// What sat ON this piece: the label on a button, the row on a card.
        /// Each one's frame is in the SAME space as this piece's, and is
        /// rewritten against it when the group is built, so a caller never has
        /// to think in two coordinate spaces at once.
        public let children: [SeparatedPiece]
        /// The shadow this piece was sitting on in the picture, read back off
        /// the pixels so it comes off WITH the piece and the space it came from
        /// is plain page again. Nil when the picture did not say clearly enough
        /// what the shadow was, which leaves the piece flat rather than wearing
        /// a guess (`ShadowRead`).
        public let shadow: ShadowStyle?
        /// Whether the sweep read this piece as a RUN OF TEXT rather than a
        /// box. It comes out as a picture either way — reading the words is a
        /// separate step — but the layer remembers it, so the one gesture that
        /// already means "change these words" can offer to read them
        /// (`Layer.isARunOfText`).
        public let isRunOfText: Bool
        /// The picture of the words this piece is named after: the label inside
        /// a button, the caption to the left of a switch. It goes on whatever
        /// layer wears the piece's name, so a box that became a group to hold
        /// its label is the thing that says the words (`SeparatedBoxNames`).
        /// Nil on a run of text, which wears its own words, and on a box with
        /// nothing beside it, which keeps its number.
        public let labelledBy: ImageRef?

        public init(frame: CGRect, content: Content, name: String,
                    bodyName: String = "Picture", children: [SeparatedPiece] = [],
                    shadow: ShadowStyle? = nil, isRunOfText: Bool = false,
                    labelledBy: ImageRef? = nil) {
            self.frame = frame
            self.content = content
            self.name = name
            self.bodyName = bodyName
            self.children = children
            self.shadow = shadow
            self.isRunOfText = isRunOfText
            self.labelledBy = labelledBy
        }

        public init(frame: CGRect, ref: ImageRef, name: String,
                    bodyName: String = "Picture", children: [SeparatedPiece] = [],
                    shadow: ShadowStyle? = nil, isRunOfText: Bool = false,
                    labelledBy: ImageRef? = nil) {
            self.init(frame: frame, content: .picture(ref), name: name,
                      bodyName: bodyName, children: children, shadow: shadow,
                      isRunOfText: isRunOfText, labelledBy: labelledBy)
        }

        /// This piece and everything inside it.
        public var selfAndDescendants: [SeparatedPiece] {
            [self] + children.flatMap(\.selfAndDescendants)
        }
    }

    /// Separate into Layers, as ONE mutation: the picture's own bitmap becomes
    /// `patched` — the same picture with the space each piece came from filled
    /// in — and the pieces are stacked directly above it, bottom-most first.
    ///
    /// Two things come out of it and not three. There is no repair layer over
    /// an untouched original: the picture is repaired, which is a BAKE, and
    /// which is what was asked for. It stays fully undoable because undo is a
    /// whole-document snapshot and the original bitmap is still in the image
    /// store under its own ref, so one press puts the screenshot back along
    /// with every layer this made. The same reason Rasterize Layer is allowed
    /// to bake. See `docs/design/separate-into-layers.md`.
    ///
    /// A piece that HOLDS something — a button with its label on it, a card
    /// with a row on it — comes out as a group: its own body at the bottom of
    /// it, what sat on it stacked above, and the group's name on the group. So
    /// picking the button up picks its label up too, which is the whole reason
    /// for taking the screenshot apart. A piece that holds nothing is one
    /// layer, exactly as before.
    ///
    /// `gatheredAs` puts every piece inside ONE group of that name instead of
    /// leaving them loose over the picture, so a screenshot that comes apart
    /// into a hundred and forty pieces makes the layers list one row longer
    /// rather than a hundred and forty. Nil leaves them loose, which is what
    /// the command has always done.
    ///
    /// Does nothing to a layer that is not a picture. Returns the PIECES' ids,
    /// in the order they were handed over, gathered or not — so a caller can
    /// still say which piece is which without knowing where they landed.
    @discardableResult
    public mutating func separateIntoLayers(id: UUID, patched: ImageRef,
                                            pieces: [SeparatedPiece],
                                            gatheredAs: String? = nil) -> [UUID] {
        guard let source = layer(id: id), source.imageRef != nil else { return [] }
        func body(_ piece: SeparatedPiece, named name: String, shadowed: Bool) -> Layer {
            var style = LayerStyle()
            if shadowed, let shadow = piece.shadow { style.shadows = [shadow] }
            switch piece.content {
            case .picture(let ref):
                var made = Layer(name: name, content: .image(ref), frame: piece.frame,
                                 style: style)
                // Only the runs. A box that had to become a group to hold its
                // label is the BUTTON, and its body is the fill: neither holds
                // words, and offering to read them would be offering to turn a
                // button into a word.
                if piece.isRunOfText, piece.children.isEmpty { made.isARunOfText = true }
                return made
            case .shape(let fill, let radii, let borderWidth, let borderColor):
                var annotation = AnnotationContent(
                    shape: .rectangle, start: .zero,
                    end: CGPoint(x: piece.frame.width, y: piece.frame.height))
                annotation.strokeWidth = borderColor == nil ? 0 : max(borderWidth, 1)
                annotation.cornerRadii = radii
                annotation.fillColorHex = fill.hexString
                // A box with no edge still carries an ink colour it does not
                // draw, so the inspector has something honest to show if
                // somebody turns one on: its own fill.
                annotation.colorHex = (borderColor ?? fill).hexString
                return Layer(name: name, content: .annotation(annotation),
                             frame: piece.frame, style: style)
            }
        }
        /// One piece as a layer, in the space its own frame was given in.
        func build(_ piece: SeparatedPiece) -> Layer {
            // The shadow goes on the thing a person PICKS. A card with labels
            // on it is a group, one click picks the group, and a shadow hidden
            // on a child called Picture is a shadow nobody can find: the
            // Appearance list would be empty for the card you are looking at.
            // A group casts one shadow from everything inside it, which for a
            // card and its own labels is the card's own outline.
            guard !piece.children.isEmpty else {
                var alone = body(piece, named: piece.name, shadowed: true)
                alone.labelledBy = piece.labelledBy
                return alone
            }
            // Everything inside a group is stored against the group's corner,
            // so one move carries the lot and nothing has to be kept in step.
            let origin = piece.frame.origin
            func against(_ layer: Layer) -> Layer {
                var moved = layer
                moved.frame = layer.frame.offsetBy(dx: -origin.x, dy: -origin.y)
                return moved
            }
            let inside = [against(body(piece, named: piece.bodyName, shadowed: false))]
                + piece.children.map { against(build($0)) }
            var group = Layer(name: piece.name,
                              content: .group(GroupContent(children: inside)),
                              frame: CGRect(origin: origin, size: .zero))
            // The name is on the group, so the words it is named after are too:
            // a button holding its label is one row saying what the button
            // says, with the label indented under it.
            group.labelledBy = piece.labelledBy
            if let shadow = piece.shadow { group.style.shadows = [shadow] }
            return group
        }
        let made = pieces.map(build)
        // Gathered, everything inside is stored against the group's corner,
        // the same way a card's own labels already are, so one move carries
        // the lot and nothing has to be kept in step. The group's corner is
        // the canvas origin rather than the pieces' bounding box, because the
        // box a separation covers IS the picture and a group whose corner
        // wandered would put every piece somewhere else.
        let top: [Layer]
        if let gatheredAs, !made.isEmpty {
            top = [Layer(name: gatheredAs,
                         content: .group(GroupContent(children: made)),
                         frame: CGRect(origin: .zero, size: .zero))]
        } else {
            top = made
        }
        withSiblings(of: id) { siblings, index in
            siblings[index].content = .image(patched)
            siblings.insert(contentsOf: top, at: index + 1)
        }
        return made.map(\.id)
    }

    /// The one-click blur-behind recipe: stacks a blurred full-canvas copy of
    /// the composite, then a sharp copy cropped to `selection` on top — the
    /// selection stays crisp while everything around it blurs. Both layers
    /// share `ref` (one full-canvas rasterization); both stay fully
    /// non-destructive (the blur is a style, the cutout a stored crop).
    @discardableResult
    public mutating func blurBehind(selection: CGRect, rasterized ref: ImageRef,
                                    blurRadius: CGFloat = 16) -> (blur: Layer, focus: Layer) {
        let canvasRect = CGRect(origin: .zero, size: canvasSize)
        var blur = Layer(name: "Blur Behind", content: .image(ref), frame: canvasRect)
        blur.style.blurRadius = blurRadius
        var focus = Layer(name: "Focus", content: .image(ref), frame: canvasRect)
        focus.cropContent(to: Geometry.clampCrop(selection, toCanvas: canvasSize))
        layers.append(blur)
        layers.append(focus)
        return (blur, focus)
    }

    /// Turns a picture of a run of text into WORDS ("Turn into Text").
    ///
    /// The other direction from Rasterize Layer, and the same shape of
    /// mutation: the layer keeps its identity, its name's place in the list,
    /// its stacking slot, its visibility and its lock, and swaps what it is
    /// MADE of. A separated run stops being a bitmap of a label and becomes a
    /// label you can retype.
    ///
    /// The frame comes from the caller because it is not the picture's frame: a
    /// text layer's box holds the ascent above the letters and the descent
    /// below, so the box that puts the words exactly where the picture's ink
    /// was is worked out by setting them once and measuring
    /// (`TextReader.frame(for:placingInkAt:)`).
    ///
    /// The NAME is not set here and does not need to be: a piece of text
    /// nobody has renamed by hand wears its own words in the layers list, so
    /// the row reads `Save Changes` instead of `Text 9` the instant the words
    /// land, and keeps up if they are retyped afterwards
    /// (`Layer.displayName`). A layer somebody has already renamed keeps their
    /// name, for the same reason and by the same rule.
    ///
    /// Does nothing to a layer that is not a picture. Undo puts the picture
    /// back, because undo is a whole-document snapshot and the bitmap is still
    /// in the image store under its own ref.
    public mutating func makeTextEditable(id: UUID, text: TextContent, frame: CGRect) {
        guard layer(id: id)?.imageRef != nil else { return }
        updateLayer(id: id) { layer in
            layer.content = .text(text)
            layer.frame = frame
            layer.crop = nil
            layer.transform = .identity
        }
    }

    /// Bakes a vector layer into pixels ("Rasterize Layer"). The caller renders
    /// the layer WITH all its style effects (blur, shadow, border, corner radius,
    /// opacity) and geometry (crop, transform) into `ref`, covering the padded
    /// on-canvas `frame`, then hands both here. This swaps the layer's content to
    /// the bitmap and resets the now-baked style/crop/transform to their defaults
    /// so nothing is applied twice, while keeping the layer's identity, name,
    /// stacking slot, visibility, and lock. Blend mode is the one exception: it
    /// composites against the layers BELOW, which an isolated bitmap can't bake,
    /// so the layer's effective blend mode is carried onto the image layer (a
    /// rasterized highlight keeps multiplying). Undo restores the vector layer.
    public mutating func rasterizeLayer(id: UUID, rasterized ref: ImageRef, frame: CGRect) {
        updateLayer(id: id) { layer in
            let blend = layer.effectiveBlendMode
            layer.content = .image(ref)
            layer.frame = frame
            layer.crop = nil
            layer.transform = .identity
            layer.style = LayerStyle(blendMode: blend)
        }
    }

    /// Which of the picked rows "Turn Into Picture" would really take, bottom
    /// of the stack first.
    ///
    /// A pick is a set, and a set has no order, so a command that walked it
    /// straight would bake three shapes in whatever order the hash happened to
    /// give — harmless here, where each layer is baked on its own, and still
    /// worth fixing, because the question counts what comes back and a number
    /// that depends on hash order is a number nobody can write a test for.
    ///
    /// Everything picked that CANNOT be turned is simply absent: a picture is
    /// already pixels, a group holds other layers, a measurement re-reads
    /// itself. One picture picked alongside two shapes must not stop the two
    /// shapes turning, which is the rule Turn Into Path already follows.
    public func rasterizableLayers(ids: Set<UUID>) -> [Layer] {
        ids.compactMap { layer(id: $0) }
            .filter(\.isRasterizable)
            .sorted { (path(of: $0.id) ?? []).lexicographicallyPrecedes(path(of: $1.id) ?? []) }
    }

    /// Turns a box, an oval or a line into a path in one step, keeping every
    /// paint, every effect and the layer's own place in the stack
    /// (`ShapeToPath.swift`). Nothing happens on a layer that has no outline to
    /// find, so the command is safe to call twice and safe to call on anything.
    /// A box, an oval or a line becomes a path — and stops calling itself a
    /// box, because it is not one any more.
    ///
    /// The new name is worked out and written in the SAME mutation, so one
    /// undo puts the shape and the name back together: a step that restored
    /// the rectangle and left the row saying Path would be the app disagreeing
    /// with itself. Only a name the app wrote is replaced; a layer somebody
    /// called Card is called Card whatever it is made of
    /// (`LayerNaming.isAutoName`).
    public mutating func turnLayerIntoPath(id: UUID) {
        guard let current = layer(id: id), current.canTurnIntoPath else { return }
        // Words the app named go on being called what they say: "Path 3"
        // is a poor name for a headline.
        let said = LayerNaming.name(fromWords: current.text?.string ?? "")
        let fresh = !LayerNaming.isAutoName(current.name) ? nil
            : said.isEmpty ? freshLayerName(base: PathBuilder.defaultName) : said
        updateLayer(id: id) { layer in
            guard let turned = layer.turnedIntoPath() ?? layer.wordsTurnedIntoPath() else { return }
            layer = turned
            if let fresh { layer.name = fresh }
        }
    }

    // MARK: - Canvas operations

    /// Crops the whole document. Layer frames are re-expressed relative to the
    /// new canvas origin; layers entirely outside the crop are removed.
    public mutating func crop(to rect: CGRect) {
        let r = Geometry.clampCrop(rect, toCanvas: canvasSize)
        canvasSize = r.size
        // Only the top level shifts: a group's children are stored against the
        // group, so moving the group once moves everything inside it.
        layers = layers.compactMap { layer in
            var l = layer
            l.frame.origin.x -= r.origin.x
            l.frame.origin.y -= r.origin.y
            let canvasRect = CGRect(origin: .zero, size: r.size)
            guard l.localBounds.intersects(canvasRect) else { return nil }
            return l
        }
    }

    // Resize Image lives in `CanvasResize.swift`.
}

extension Array where Element == Layer {
    /// Whether the layer at `index` here is, all of it, the layer at `other`
    /// in `list`, read where both stand.
    ///
    /// A layer an edit left alone was copied along with its list, so it is
    /// the same bits in both: the same values and the same storage behind
    /// them. Asked that first, nothing is copied; comparing the two as values
    /// copied each of them out, and after every edit of an hour long timeline
    /// the lane's repaint asked it once a clip and twice a cut: a millisecond
    /// of the pass (2026-11-25). Bits that differ (padding, a layer rebuilt in
    /// new storage) are compared as values.
    func layer(at index: Int, isTheSameAs other: Int, in list: [Layer]) -> Bool {
        withUnsafeBufferPointer { here in
            list.withUnsafeBufferPointer { there in
                guard here.indices.contains(index), there.indices.contains(other) else { return false }
                if let a = here.baseAddress, let b = there.baseAddress,
                   memcmp(a + index, b + other, MemoryLayout<Layer>.size) == 0 {
                    return true
                }
                return here[index] == there[other]
            }
        }
    }
}
