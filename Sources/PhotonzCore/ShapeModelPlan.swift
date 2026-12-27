import Foundation

/// The two networks that read the shape of the thing in a picture, so clay
/// can be matched to it (`ClayReading`, `Scripts/shape-model`): Lotus normal G
/// v1.1 (Apache 2.0) for which way the surface faces, Depth Anything V2 Small
/// (Apache 2.0) for how near it is. They run on MLX behind a loopback port, in
/// the private Python the picture model's tools already are
/// (`AskPictureModelPlan`), so nothing else is installed.
///
/// Settings downloads the weights, pinned files from where they were
/// published. Photonz starts the server when a picture is to be read and lets
/// it go a minute after the last one.
public enum ShapeModelPlan {

    public static let id = "picture-shape"
    public static let name = "Shape Reader"
    public static let blurb = "Reads the shape in pictures, so clay can be matched to them."

    private static func file(_ name: String, _ repo: String, _ path: String, _ revision: String, _ bytes: Int64) -> AskBuiltInModels.File {
        // A literal address: only a typo could make it nil, and the tests read every one.
        let url = URL(string: "https://huggingface.co/\(repo)/resolve/\(revision)/\(path)") ?? URL(fileURLWithPath: "/dev/null")
        return AskBuiltInModels.File(name: "\(id)/\(name)", url: url, bytes: bytes)
    }

    private static let facing = ("jingheya/lotus-normal-g-v1-1", "92b42fd7f5c3f97f09a2af8e96263d87ea899bf1")
    private static let near = ("depth-anything/Depth-Anything-V2-Small-hf", "5426e4f0f36572d16453bbda7a8389317b1bef99")

    public static let modelFiles: [AskBuiltInModels.File] = [
        file("unet/diffusion_pytorch_model.safetensors", facing.0, "unet/diffusion_pytorch_model.safetensors", facing.1, 3_470_357_352),
        file("vae/diffusion_pytorch_model.safetensors", facing.0, "vae/diffusion_pytorch_model.safetensors", facing.1, 167_335_342),
        file("nearness/model.safetensors", near.0, "model.safetensors", near.1, 99_173_660),
    ]

    /// What it brings down, the tools too when they are not there yet.
    public static func downloadBytes(hasTools: Bool) -> Int64 {
        modelFiles.reduce(hasTools ? 0 : AskPictureModelPlan.toolsBytes) { $0 + $1.bytes }
    }

    /// Memory while it reads, in GB (8.3 at its most, 2.2 between pictures,
    /// measured 2026-12-27, M4 Max).
    public static let gigabytes = 9.0

    public static func fits(memoryGigabytes: Double) -> Bool { gigabytes <= memoryGigabytes * AskModels.memoryShare }

    /// A reader nobody has asked for this long is let go.
    public static let idleSeconds: TimeInterval = 60

    public static func modelFolder(in folder: URL) -> URL { folder.appending(path: id) }

    /// Ports away from the chat, picture and music models'.
    public static let ports: ClosedRange<Int> = 20_700...21_499

    public static func base(port: Int) -> URL? { URL(string: "http://127.0.0.1:\(port)") }

    public static func serverEnvironment(in folder: URL, port: Int) -> [String: String] {
        var all = AskPictureModelPlan.serverEnvironment(in: folder, port: port)
        all["PHOTONZ_PICTURE_PORT"] = nil
        all["PHOTONZ_PICTURE_MODEL"] = nil
        all["PHOTONZ_SHAPE_PORT"] = String(port)
        all["PHOTONZ_SHAPE_MODEL"] = modelFolder(in: folder).path
        return all
    }

    /// What the server answers a picture with: which way each pixel faces,
    /// three numbers, then how near each is, one, all 32-bit floats.
    public static func readings(_ bytes: Data, side: Int) -> (facing: [SIMD3<Float>], near: [Float])? {
        let n = side * side
        guard bytes.count == n * 16 else { return nil }
        var all = [Float](repeating: 0, count: n * 4)
        _ = all.withUnsafeMutableBytes { bytes.copyBytes(to: $0) }
        return ((0..<n).map { SIMD3(all[$0 * 3], all[$0 * 3 + 1], all[$0 * 3 + 2]) }, Array(all[(n * 3)...]))
    }
}
