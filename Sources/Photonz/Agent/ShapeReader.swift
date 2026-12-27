import Foundation
import Observation
import PhotonzCore

/// Runs the model that reads the shape in pictures (`ShapeModelPlan`),
/// started when clay is to be matched to them, let go a minute after the last
/// one, stopped when Photonz quits. Settings > 3D downloads it.
@MainActor
@Observable
final class ShapeReader {

    static let shared = ShapeReader()

    @ObservationIgnored private var busy = 0
    @ObservationIgnored private var lastUsed = Date()
    @ObservationIgnored private var port = 0
    @ObservationIgnored private var isLoaded = false
    @ObservationIgnored private var starting: Task<Int, Error>?
    @ObservationIgnored private var watch: Task<Void, Never>?
    @ObservationIgnored private let server = AskHelperProcess(name: "shape-model") {
        $0.hasPrefix(AskPictureModelPlan.toolsFolder(in: AskModelServer.folder).resolvingSymlinksInPath().path)
    }

    /// Why it could not read, in words for whoever asked.
    struct Failure: Error { var words: String }

    static var folder: URL { AskModelServer.folder }

    static var script: URL? {
        let url = Bundle.main.bundleURL.appending(path: "Contents/Resources/ShapeModel/server.py")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: On the Mac or not

    static var weightsAreWhole: Bool { ShapeModelPlan.modelFiles.allSatisfy { AskModelDownload.isWhole($0, in: folder) } }
    static var isInstalled: Bool { weightsAreWhole && AskPictureServer.toolsAreInstalled }
    static var downloadBytes: Int64 { ShapeModelPlan.downloadBytes(hasTools: AskPictureServer.toolsAreInstalled) }

    static func download() {
        let item = AskModelDownload.Item(id: ShapeModelPlan.id, name: ShapeModelPlan.name, files: ShapeModelPlan.modelFiles, totalBytes: downloadBytes)
        AskModelDownload.shapes.start(item) {
            // The picture model's tools are the same ones: never built twice at once.
            while AskModelDownload.pictures.settingUp { try await Task.sleep(for: .milliseconds(500)) }
            try await AskPictureServer.installTools()
        }
    }

    /// Its weights, and the tools when the picture model has no use for them.
    static func delete() {
        shared.stop()
        try? FileManager.default.removeItem(at: ShapeModelPlan.modelFolder(in: folder))
        if !AskPictureServer.weightsAreWhole { try? FileManager.default.removeItem(at: AskPictureModelPlan.toolsFolder(in: folder)) }
    }

    // MARK: Reading

    /// Keeps it loaded while `body` has pictures read.
    func reading<T>(_ body: (@escaping ClayWork.Reader) async throws -> T) async throws -> T {
        busy += 1
        defer {
            busy -= 1
            lastUsed = Date()
        }
        guard let url = ShapeModelPlan.base(port: try await ready())?.appending(path: "read") else { throw Failure(words: "the model that reads shapes did not start.") }
        return try await body { rgb in
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = 180
            request.httpBody = Data(rgb)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200, let made = ShapeModelPlan.readings(data, side: ClayReading.side) else {
                throw Failure(words: "the model that reads shapes said \(String(decoding: data.prefix(200), as: UTF8.self)).")
            }
            return made
        }
    }

    private func ready() async throws -> Int {
        if isLoaded, server.isRunning { return port }
        if let starting { return try await AbandonableWait.value(of: starting) }
        let task = Task {
            defer { starting = nil }
            return try await start()
        }
        starting = task
        return try await AbandonableWait.value(of: task)
    }

    private func start() async throws -> Int {
        stop()
        guard Self.isInstalled, let script = Self.script else {
            let size = AskBuiltInModels.sizeWords(Self.downloadBytes)
            throw Failure(words: AskModelDownload.shapes.active
                ? "\(ShapeModelPlan.name) is still downloading; try again when Photonz > Settings > 3D says it is ready."
                : "it needs \(ShapeModelPlan.name), a one-time \(size) download the person starts in Photonz > Settings > 3D. Ask them to; until then stand the pictures up with set_blueprint and sculpt by eye.")
        }
        // A smaller Mac lets idle models go before it loads another.
        let memory = AskLocalModel.memoryGigabytes * AskModels.memoryShare
        if ShapeModelPlan.gigabytes + AskPictureModelPlan.gigabytes > memory, AskPictureServer.shared.busy == 0 { AskPictureServer.shared.stop() }
        if let music = MusicServer.installed, MusicServer.shared.busy == 0, ShapeModelPlan.gigabytes + music.gigabytes > memory { MusicServer.shared.stop() }
        let port = Int.random(in: ShapeModelPlan.ports)
        var environment = ShapeModelPlan.serverEnvironment(in: Self.folder, port: port)
        environment["HOME"] = NSHomeDirectory()
        environment["PATH"] = "/usr/bin:/bin"
        environment["TMPDIR"] = FileManager.default.temporaryDirectory.path
        try server.launch(AskPictureModelPlan.python(in: Self.folder), arguments: AskPictureModelPlan.serverArguments(script: script),
                          environment: environment, pidFolder: Self.folder, note: "starts the shape model on port \(port)")
        self.port = port
        lastUsed = Date()
        let health = ShapeModelPlan.base(port: port)?.appending(path: "health")
        if try await server.waitUntil(seconds: 120, { await AskHelperProcess.answers(health) }) {
            isLoaded = true
            keepWatch()
            return port
        }
        stop()
        throw Failure(words: "the model that reads shapes did not start. Its log is ~/Library/Logs/Photonz.")
    }

    private func keepWatch() {
        watch?.cancel()
        watch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard let self else { return }
                if busy == 0, Date().timeIntervalSince(lastUsed) > ShapeModelPlan.idleSeconds {
                    stop()
                    return
                }
            }
        }
    }

    func stop() {
        watch?.cancel()
        watch = nil
        isLoaded = false
        port = 0
        server.stop(pidFolder: Self.folder)
    }
}
