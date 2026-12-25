import CoreGraphics
import CoreImage
import Foundation
import PhotonzCore
import simd

// MARK: - A model photographed as a place
//
// Under a sun and sky (`SceneLight.daylight`) a modelled solid is a place:
// what its layer shows is a photograph traced from a camera standing in it
// (`ModelContent.placeCamera`), the ground and the sky all round, exposed and
// balanced by a camera that meters (`LitPhoto`). The trace is kept while
// nothing in it changes, so laying a title over it costs nothing.

extension DocumentRenderer {
    /// Set while the playhead moves, so places are traced quickly.
    @TaskLocal static var drawsPlacesMoving = false

    /// How hard a place is traced: every sample for a finished still, enough
    /// to judge it by for a look at work in hand (`looksInPassing`), a
    /// share for a film's frame (its grain holds still from one to the
    /// next), a few on the canvas.
    static func placeQuality(finished: Bool, moving: Bool, still: Bool, look: Bool = false) -> LightTransport.Quality {
        if look { return .placed(samples: 96) }
        if finished { return still ? .place : .placed(samples: 128) }
        return moving ? .placed(samples: 8, bounces: 3, displaces: false) : .placed(samples: 40, bounces: 5, displaces: false)
    }
    /// The longest side a place is traced at on the canvas, still and moving.
    static let placeSide: CGFloat = 1280, placeSideMoving: CGFloat = 640

    /// `layer`'s photograph, as big as `frame` or smaller (the caller fits
    /// it); nil for anything but a solid modelled here under a sun and sky,
    /// or where the graphics chip cannot trace it.
    func placeImage(_ layer: Layer, frame: CGRect, in document: PhotonzDocument, store: ImageStore,
                    contentScale: CGFloat) -> CIImage? {
        guard let light = document.light, light.daylight != nil, let model = layer.model, model.modeled != nil,
              frame.width >= 1, frame.height >= 1 else { return nil }
        let moving = Self.drawsPlacesMoving
        let asked = Self.placeQuality(finished: finishesRealLight, moving: moving, still: forStills && !Self.tracesStillsAsFrames,
                                      look: looksInPassing)
        var size = frame.size
        let most = finishesRealLight ? CGFloat(8192) : moving ? Self.placeSideMoving : Self.placeSide
        let longest = max(size.width, size.height)
        if longest > most { size = CGSize(width: size.width * most / longest, height: size.height * most / longest) }
        size = CGSize(width: max(size.width.rounded(), 8), height: max(size.height.rounded(), 8))
        let quality = finishesRealLight ? asked.shared(over: size) : asked
        // What the pictures on it show is the document's to change.
        let shows = (model.screens ?? []).compactMap { document.layer(id: $0.source) }
        let key = PlaceKey(model: model, light: light.placeLight(moves: model.movesInTheWind), size: size, quality: quality, shows: shows)
        if let kept = PlaceMemo.shared.image(for: key) { return kept }
        guard let (scene, meshes) = placeScene(layer, light: light, in: document, store: store, contentScale: contentScale),
              let traced = RealLightMemo.shared.trace(scene, size: size, quality: quality, finished: finishesRealLight,
                                                      pictures: [:], meshes: meshes)
        else { return nil }
        let image = CIImage(cgImage: traced.image)
        PlaceMemo.shared.keep(image, for: key, reading: PlaceReading(ev: traced.ev ?? 0, kelvin: traced.kelvin ?? 6500))
        return image
    }

    /// The model standing where it was built, on open ground under the sky.
    func placeScene(_ layer: Layer, light: SceneLight, in document: PhotonzDocument, store: ImageStore,
                    contentScale: CGFloat) -> (LitScene, [String: LitMesh])? {
        guard let model = layer.model, let day = light.daylight,
              var mesh = litMesh(for: layer, in: document, store: store, contentScale: contentScale) else { return nil }
        let seconds = Double(light.clockMS) / 1000
        if let plants = model.modeled?.plants, !plants.isEmpty { mesh = mesh.swaying(plants, seconds: seconds) }
        let lit = mesh.lighting(model.modeled?.lamps ?? [:])
        mesh = lit.mesh
        let sheets = Self.faceSheets(of: layer, in: document) { self.facePicture($0, in: document, store: store) }
        let e = mesh.extent, m = mesh.middle
        let size = Vec3(Double(e.x), Double(e.y), Double(e.z)), middle = Vec3(Double(m.x), Double(m.y), Double(m.z))
        guard size.length > 0, size.length.isFinite else { return nil }
        if !sheets.isEmpty {
            let was = layer.model?.frameBeforeDaylight ?? layer.frame
            let perUnit = min(was.width / CGFloat(max(e.x, 1e-6)), was.height / CGFloat(max(e.y, 1e-6)))
            if perUnit > 0, perUnit.isFinite { mesh = mesh.carrying(sheets, unitsPerPoint: Double(1 / perUnit)) }
        }
        let solid = LitSolid(name: Self.placeName, shape: .mesh(Self.placeName, size: size), position: middle,
                             material: LitMaterial(colorHex: model.modeled?.colorHex ?? ModeledSolid.defaultColor))
        let camera = model.placeCamera ?? .place(middle - size * 0.5, middle + size * 0.5)
        var scene = LitScene(camera: camera.photographed,
                             lights: lit.lights.map { $0.moved(by: middle) },
                             solids: [solid] + Self.openGround(round: mesh), air: LitAir(density: 0, dust: 0), ambient: 0)
        scene.daylight = day
        scene.photo = light.photo ?? .standard
        scene.lens = Self.placeLens(for: scene.photo?.look ?? .filmic)
        scene.seconds = seconds
        return (scene, [Self.placeName: mesh])
    }

    /// A clean lens: a bulb glows and a window at noon stays a window, a
    /// thousandth or two of its light spread round it.
    static let placeLens = LitLens(bloom: 0.0012, flare: 0, vignette: 0)
    /// The lens for a look: Filmic is a lens and film, whose corners fall off
    /// a little and whose grain just shows; Neutral adds nothing.
    static func placeLens(for look: LitPhoto.Look) -> LitLens {
        var lens = placeLens
        if look == .filmic {
            lens.vignette = 0.4
            lens.grain = 0.4
        }
        return lens
    }
    static let placeName = "place"
    /// Bare ground: a dry pale earth, a fifth of the light given back.
    static let groundColor = "#827C6C"

    /// The ground out to the horizon, level with the model's own (y 0), open
    /// under whatever of the model is dug below it (a pool, a cellar).
    static func openGround(round mesh: LitMesh) -> [LitSolid] {
        let middle = mesh.middle, far = 3000.0, top = -0.004, deep = 0.4
        var lo = SIMD2<Float>(repeating: .infinity), hi = SIMD2<Float>(repeating: -.infinity)
        for p in mesh.positions where p.y + middle.y < -0.02 {
            let q = SIMD2(p.x + middle.x, p.z + middle.z)
            lo = simd_min(lo, q)
            hi = simd_max(hi, q)
        }
        let earth = LitMaterial(colorHex: groundColor, roughness: 1)
        func slab(_ x0: Double, _ x1: Double, _ z0: Double, _ z1: Double) -> LitSolid? {
            guard x1 - x0 > 1e-4, z1 - z0 > 1e-4 else { return nil }
            return .box(size: Vec3(x1 - x0, deep, z1 - z0), at: Vec3((x0 + x1) / 2, top - deep / 2, (z0 + z1) / 2),
                        bevel: 0, material: earth)
        }
        guard lo.x.isFinite, hi.x > lo.x, hi.y > lo.y else { return [slab(-far, far, -far, far)].compactMap { $0 } }
        // A hair under the model's own edge, so no light leaks between.
        let x0 = Double(lo.x) + 0.002, x1 = Double(hi.x) - 0.002, z0 = Double(lo.y) + 0.002, z1 = Double(hi.y) - 0.002
        return [slab(-far, x0, -far, far), slab(x1, far, -far, far), slab(x0, x1, -far, z0), slab(x0, x1, z1, far)]
            .compactMap { $0 }
    }
}

extension LitLight {
    func moved(by d: Vec3) -> LitLight {
        var l = self
        l.position = position + d
        l.target = target + d
        return l
    }
}

extension SceneLight {
    /// Only what a place is lit and taken by, so nothing else about the
    /// light traces it again.
    func placeLight(moves: Bool) -> SceneLight {
        var only = SceneLight()
        only.daylight = daylight?.bounded
        only.photo = photo?.bounded
        only.clockMS = moves ? clockMS : 0
        return only
    }
}

extension ModelContent {
    /// Whether the time alone changes its picture: plants sway, water runs.
    var movesInTheWind: Bool {
        modeled?.plants.isEmpty == false || worn?.contains { $0.material == .water } == true
    }
}

struct PlaceKey: Hashable {
    let model: ModelContent
    let light: SceneLight
    let size: CGSize
    let quality: LightTransport.Quality
    let shows: [Layer]
}

/// What the camera settled on for a place: its exposure (EV at ISO 100) and
/// what it took as white.
public struct PlaceReading: Hashable, Sendable {
    public var ev: Double
    public var kelvin: Double
}

/// The last few places traced.
final class PlaceMemo: @unchecked Sendable {
    static let shared = PlaceMemo()
    static let most = 6
    private let lock = NSLock()
    private var kept: [(key: PlaceKey, image: CIImage, reading: PlaceReading)] = []

    func image(for key: PlaceKey) -> CIImage? {
        lock.withLock {
            guard let at = kept.firstIndex(where: { $0.key == key }) else { return nil }
            let hit = kept.remove(at: at)
            kept.append(hit)
            return hit.image
        }
    }

    func keep(_ image: CIImage, for key: PlaceKey, reading: PlaceReading) {
        lock.withLock {
            kept.removeAll { $0.key == key }
            kept.append((key, image, reading))
            if kept.count > Self.most { kept.removeFirst() }
        }
    }

    /// The last reading taken of a model as it is.
    func reading(of model: ModelContent) -> PlaceReading? {
        lock.withLock { kept.last { $0.key.model == model }?.reading }
    }
}

extension DocumentRenderer {
    /// What the camera last settled on for the model `id` shows, for its
    /// Exposure row; nil before it was drawn.
    public static func placeReading(of id: UUID, in document: PhotonzDocument) -> PlaceReading? {
        document.layer(id: id)?.model.flatMap { PlaceMemo.shared.reading(of: $0) }
    }
}

// MARK: - The modelling view, rendered

extension DocumentRenderer {
    /// How sharp the modelling view's Rendered picture is, from the first
    /// look while the view settles to the one it rests at.
    public enum ViewSharpness: Int, CaseIterable, Sendable {
        case moving, rough, clear, sharp

        var quality: LightTransport.Quality {
            switch self {
            case .moving: .placed(samples: 8, bounces: 3, displaces: false)
            case .rough: .placed(samples: 16, bounces: 5, displaces: false)
            case .clear: .placed(samples: 64, bounces: 6, displaces: false)
            case .sharp: .placed(samples: 256)
            }
        }
        /// The longest side it is traced at, in pixels.
        var side: CGFloat {
            switch self {
            case .moving: 480
            case .rough: 800
            case .clear, .sharp: 1600
            }
        }
    }

    /// The model `id` shows as its picture will be, seen from `camera`: its
    /// sun, sky and lamps, or under `fallback` where it has no sky of its
    /// own. Nil where it is not a solid modelled here, or once `givesUp`
    /// says the view has moved on.
    public func renderedView(of id: UUID, in document: PhotonzDocument, store: ImageStore, camera: ModelerCamera,
                             size: CGSize, sharpness: ViewSharpness, fallback: Daylight = .standard, atMS ms: Int = 0,
                             givesUp: (@Sendable () -> Bool)? = nil) -> CGImage? {
        RoomyStack.run(for: document) {
            renderedViewWithRoom(of: id, in: document, store: store, camera: camera, size: size,
                                 sharpness: sharpness, fallback: fallback, atMS: ms, givesUp: givesUp)
        }
    }

    /// `renderedView`, once it has room for the document's groups (`RoomyStack`).
    private func renderedViewWithRoom(of id: UUID, in document: PhotonzDocument, store: ImageStore,
                                      camera: ModelerCamera, size: CGSize, sharpness: ViewSharpness,
                                      fallback: Daylight, atMS ms: Int, givesUp: (@Sendable () -> Bool)?) -> CGImage? {
        guard var layer = document.layer(id: id), layer.model?.modeled != nil, size.width >= 8, size.height >= 8 else { return nil }
        layer.model?.placeCamera = camera
        var light = document.light ?? .standard
        light.daylight = document.daylight(atDocumentTimeMS: ms) ?? fallback.bounded
        light.photo = document.light?.photo
        light.clockMS = ms
        var fitted = size
        let longest = max(size.width, size.height)
        if longest > sharpness.side {
            fitted = CGSize(width: size.width * sharpness.side / longest, height: size.height * sharpness.side / longest)
        }
        fitted = CGSize(width: max(fitted.width.rounded(), 8), height: max(fitted.height.rounded(), 8))
        guard let (scene, meshes) = placeScene(layer, light: light, in: document, store: store, contentScale: 1),
              givesUp?() != true else { return nil }
        return RealLightMemo.shared.trace(scene, size: fitted, quality: sharpness.quality, finished: false, pictures: [:],
                                          meshes: meshes, givesUp: givesUp)?.image
    }
}
