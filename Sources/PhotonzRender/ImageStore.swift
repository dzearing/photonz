import CoreGraphics
import CoreVideo
import Foundation
import PhotonzCore

/// Owns the actual bitmaps referenced by `ImageRef`s in documents.
/// Documents stay value-typed; pixels live here exactly once.
public final class ImageStore: @unchecked Sendable {
    private var images: [UUID: CGImage] = [:]
    /// The drawings among them, kept as their own bytes so they are drawn
    /// sharp at any size (`VectorArt`). Each also has a picture in `images`,
    /// at its own size, for everything that reads pixels.
    private var vectors: [UUID: VectorArt] = [:]
    /// Frames of a recording decoded onto a surface the GPU reads directly,
    /// beside the picture made of them (`register(_:as:surface:)`). Each is
    /// kept with the picture it stands for and only answers while that very
    /// picture is still the one held.
    private var surfaces: [UUID: (image: CGImage, buffer: CVPixelBuffer)] = [:]
    /// The 3D model files the document's model layers draw (`ModelLayer.swift`),
    /// as the bytes of the file: a mesh is only read from them while its layer
    /// is being drawn (`ModelRenderer`).
    private var models: [UUID: HeldModel] = [:]

    private enum HeldModel {
        case bytes(Data)
        case promised(ModelPromise)
    }
    private let lock = NSLock()

    public init() {}

    @discardableResult
    public func register(_ image: CGImage) -> ImageRef {
        let ref = ImageRef(pixelSize: CGSize(width: image.width, height: image.height))
        lock.lock()
        images[ref.id] = image
        lock.unlock()
        return ref
    }

    /// Registers a bitmap under an existing ref (package loading, where the
    /// document's refs must keep resolving). New pixels under a drawing's ref
    /// are what it now is, so the drawing behind it is let go.
    public func register(_ image: CGImage, as ref: ImageRef) {
        lock.lock()
        images[ref.id] = image
        vectors[ref.id] = nil
        surfaces[ref.id] = nil
        lock.unlock()
    }

    /// Registers a decoded video frame together with the surface it was
    /// decoded onto, so a render reads the surface straight off the GPU rather
    /// than uploading the picture's bytes again: on a Retina recording that
    /// upload was a third of every exported frame (measured 2026-11-16). The
    /// picture is what everything else reads, and the two hold the same pixels.
    public func register(_ image: CGImage, as ref: ImageRef, surface: CVPixelBuffer) {
        lock.lock()
        images[ref.id] = image
        vectors[ref.id] = nil
        surfaces[ref.id] = (image, surface)
        lock.unlock()
    }

    /// The surface `image` was decoded onto, where it was registered with one
    /// and is still the picture held under `ref`.
    public func surface(for ref: ImageRef, standingFor image: CGImage) -> CVPixelBuffer? {
        lock.lock()
        defer { lock.unlock() }
        guard let held = surfaces[ref.id], held.image === image else { return nil }
        return held.buffer
    }

    /// Keeps a drawing, with a picture of it at its own size beside it. Nil
    /// when the drawing will not draw.
    @discardableResult
    public func register(_ art: VectorArt) -> ImageRef? {
        let size = art.pixelSize
        guard let picture = art.drawn(width: Int(size.width), height: Int(size.height)) else { return nil }
        let ref = ImageRef(pixelSize: size)
        lock.lock()
        images[ref.id] = picture
        vectors[ref.id] = art
        lock.unlock()
        return ref
    }

    /// Keeps `art` as the drawing behind a picture already held under `ref`
    /// (package loading, where the picture is read from the package too).
    public func attach(_ art: VectorArt, to ref: ImageRef) {
        lock.lock()
        vectors[ref.id] = art
        lock.unlock()
    }

    /// The drawing behind a picture, or nil for a picture that is only pixels.
    public func vector(for ref: ImageRef) -> VectorArt? {
        lock.lock()
        defer { lock.unlock() }
        return vectors[ref.id]
    }

    /// Keeps a model file's bytes under its ref. A big one is kept on disk
    /// and read from there: undo holds one for every step of modelling.
    public func register(model data: Data, as ref: ModelRef) {
        let data = data.count > Self.modelBytesInMemory ? Self.onDisk(data) ?? data : data
        lock.lock()
        models[ref.id] = .bytes(data)
        lock.unlock()
    }

    /// Keeps a model file's bytes under its ref before they are made: `make`
    /// runs the first time somebody asks for them, or at once in the
    /// background with `soon`. A brush stroke on a sculpt lands without
    /// waiting for its file to be written; whoever saves, draws or renders
    /// it gets the bytes, waiting for them if they are not ready.
    public func register(model ref: ModelRef, soon: Bool, making make: @escaping @Sendable () -> Data?) {
        let promise = ModelPromise { make().map { $0.count > Self.modelBytesInMemory ? Self.onDisk($0) ?? $0 : $0 } }
        lock.lock()
        models[ref.id] = .promised(promise)
        lock.unlock()
        if soon { Self.making.async { _ = promise.bytes } }
    }

    private static let making = DispatchQueue(label: "photonz.model-bytes", qos: .utility)

    private static let modelBytesInMemory = 1 << 20

    /// The same bytes read from a file with no name: the disk space comes back
    /// by itself when the last to hold them lets go, or Photonz quits. Nil when
    /// the disk will not take them.
    private static func onDisk(_ data: Data) -> Data? {
        var name = Array((NSTemporaryDirectory() + "photonz-model-XXXXXX").utf8CString)
        let file = mkstemp(&name)
        guard file >= 0 else { return nil }
        defer { close(file) }
        unlink(name)
        let size = data.count
        let written = data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return false }
            var done = 0
            while done < size {
                let n = write(file, base + done, size - done)
                guard n > 0 else { return false }
                done += n
            }
            return true
        }
        guard written, let at = mmap(nil, size, PROT_READ, MAP_PRIVATE, file, 0), at != MAP_FAILED else { return nil }
        return Data(bytesNoCopy: at, count: size, deallocator: .unmap)
    }

    /// The bytes of a model file, or nil where the store does not hold it.
    public func modelData(for ref: ModelRef) -> Data? {
        lock.lock()
        let held = models[ref.id]
        lock.unlock()
        return switch held {
        case .bytes(let data): data
        case .promised(let promise): promise.bytes
        case nil: nil
        }
    }

    public func image(for ref: ImageRef) -> CGImage? {
        lock.lock()
        defer { lock.unlock() }
        return images[ref.id]
    }

    /// A store holding exactly the pictures this one holds now, which nothing
    /// done to this one afterwards can change. Cheap: the pictures are shared,
    /// not copied. A render handed one draws what was there when it was asked
    /// for, however many frames of a recording come and go while it waits its
    /// turn (`RenderScheduler.submit(_:store:stamp:)`).
    public func snapshot() -> ImageStore {
        let copy = ImageStore()
        lock.lock()
        copy.images = images
        copy.vectors = vectors
        copy.surfaces = surfaces
        copy.models = models
        lock.unlock()
        return copy
    }

    /// How many pictures are held.
    public var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return images.count
    }

    /// The bytes of picture held, as decoded bitmaps: what a store costs in
    /// memory, for the budget the app is held to (`MemoryBudget`).
    public var pixelBytes: Int {
        lock.lock()
        defer { lock.unlock() }
        return images.values.reduce(0) { $0 + $1.bytesPerRow * $1.height }
    }

    /// Lets go of every picture. For a window that has closed: anything that
    /// still reaches the store after it finds nothing, rather than keeping a
    /// closed document's pixels alive.
    public func removeAll() {
        lock.lock()
        images.removeAll()
        vectors.removeAll()
        surfaces.removeAll()
        models.removeAll()
        lock.unlock()
    }

    public func remove(_ ref: ImageRef) {
        lock.lock()
        images[ref.id] = nil
        vectors[ref.id] = nil
        surfaces[ref.id] = nil
        lock.unlock()
    }
}

/// A model file's bytes, made once, when they are first wanted.
final class ModelPromise: @unchecked Sendable {
    private let lock = NSLock()
    private var make: (@Sendable () -> Data?)?
    private var made: Data?

    init(_ make: @escaping @Sendable () -> Data?) { self.make = make }

    var bytes: Data? {
        lock.lock()
        defer { lock.unlock() }
        if let make {
            made = make()
            self.make = nil
        }
        return made
    }
}
