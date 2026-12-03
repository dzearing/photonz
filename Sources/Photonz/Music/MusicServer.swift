import Foundation
import Observation
import PhotonzCore

/// Runs the music model's server (`docs/design/music-model.md`): Stable Audio
/// 3 behind a loopback port, set up by Settings > Music the way the picture
/// model is. Started the first time music is asked for, let go after a few
/// idle minutes, stopped when Photonz quits. Nobody runs a script.
@MainActor
@Observable
final class MusicServer {

    static let shared = MusicServer()

    /// Loading the model into memory.
    private(set) var loading = false

    @ObservationIgnored var busy = 0
    @ObservationIgnored var lastUsed = Date()
    @ObservationIgnored private var port = 0
    @ObservationIgnored private var running: String?
    @ObservationIgnored private var answering = false
    @ObservationIgnored private var starting: Task<Int, Error>?
    @ObservationIgnored private var watch: Task<Void, Never>?
    @ObservationIgnored private let server = AskHelperProcess(name: "music-model") {
        $0.hasPrefix(MusicModelPlan.toolsFolder(in: MusicServer.folder).resolvingSymlinksInPath().path)
    }

    enum Failure: Error {
        case notSetUp
        case wouldNotStart
        case cancelled
        case said(String)
    }

    /// Where its weights and tools live: beside Ask's models, one folder for
    /// every build of Photonz on the Mac, so it is downloaded once. A walk
    /// that wants the weights without the tools (`musicToolsMissing`)
    /// points it at a folder of its own.
    static var folder: URL { walkFolder ?? AskModelServer.folder }

    /// Set by a walk's setup only (`PlaytestSetup.musicToolsMissing`).
    static var walkFolder: URL?

    /// Where the takes are kept (`MusicModelPlan.takesFolder`).
    static var takesFolder: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appending(path: "Library/Application Support")
        return MusicModelPlan.takesFolder(support: support)
    }

    /// Names take `path` in the takes folder's kept list: it is under an
    /// edit now, so the folder's limit never removes it.
    static func keep(_ path: String) {
        let list = takesFolder.appending(path: MusicTakesFolder.keptFile)
        let was = (try? String(contentsOf: list, encoding: .utf8)) ?? ""
        // A take's stems are kept with it (`MusicTakesFolder.takeName`).
        let now = MusicTakesFolder.keptList(adding: path, to: was)
        if now != was { try? now.write(to: list, atomically: true, encoding: .utf8) }
    }

    /// Holds the takes folder to its budget (`MusicTakesFolder`): the oldest
    /// takes no edit was given go once it outgrows it.
    static func trimTakes() {
        let folder = takesFolder
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys) else { return }
        let files = urls.compactMap { url -> MusicTakesFolder.File? in
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            return MusicTakesFolder.File(name: url.lastPathComponent, bytes: values.fileSize ?? 0,
                                         modified: values.contentModificationDate ?? Date())
        }
        let kept = MusicTakesFolder.keptNames((try? String(contentsOf: folder.appending(path: MusicTakesFolder.keptFile),
                                                            encoding: .utf8)) ?? "")
        for name in MusicTakesFolder.toRemove(files, kept: kept, now: Date()) {
            try? FileManager.default.removeItem(at: folder.appending(path: name))
        }
    }

    /// The file the server writes its progress to (`server.py`, `say`).
    nonisolated static let progressFile = FileManager.default.temporaryDirectory
        .appending(path: "photonz-music-progress-\(ProcessInfo.processInfo.processIdentifier).txt")

    static var uv: URL? { AskPictureServer.uv }

    static var script: URL? {
        let url = Bundle.main.bundleURL.appending(path: "Contents/Resources/MusicModel/server.py")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// The licence the model ships under, inside the app.
    static var licence: URL? {
        let url = Bundle.main.bundleURL.appending(path: "Contents/Resources/MusicModel/LICENSE-Stability-AI-Community.md")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: On the Mac

    static func weightsAreWhole(_ choice: MusicModelPlan.Choice) -> Bool {
        choice.files.allSatisfy { AskModelDownload.isWhole($0, in: folder) }
    }

    static var toolsAreInstalled: Bool {
        let stamp = try? String(contentsOf: MusicModelPlan.stampFile(in: folder), encoding: .utf8)
        return MusicModelPlan.toolsMatch(stamp: stamp)
            && FileManager.default.isExecutableFile(atPath: MusicModelPlan.python(in: folder).path)
    }

    /// The size set up on this Mac, the better one first, or nil.
    static var installed: MusicModelPlan.Choice? {
        guard toolsAreInstalled else { return nil }
        return MusicModelPlan.choices.first(where: weightsAreWhole)
    }

    static var isInstalled: Bool { installed != nil }

    /// What Settings offers this Mac: the better size it can hold.
    static var offered: MusicModelPlan.Choice? {
        MusicModelPlan.offered(memoryGigabytes: AskLocalModel.memoryGigabytes)
    }

    static func item(_ choice: MusicModelPlan.Choice) -> AskModelDownload.Item {
        AskModelDownload.Item(id: choice.id, name: choice.name, files: choice.files + MusicModelPlan.stems.files,
                              totalBytes: MusicModelPlan.downloadBytes(choice))
    }

    /// The download Settings > Music starts: the weights and the stems'
    /// weights, then the tools and the stems' packages.
    static func download(_ choice: MusicModelPlan.Choice) {
        AskModelDownload.music.start(item(choice)) {
            try await installTools()
            try await installStems()
        }
    }

    // MARK: Stems

    /// Whether takes are split into stems on this Mac: the separation's
    /// weights and packages are both here (`MusicModelPlan.stems`).
    static var stemsAreInstalled: Bool {
        let stamp = try? String(contentsOf: MusicModelPlan.stemsStampFile(in: folder), encoding: .utf8)
        return MusicModelPlan.stemsMatch(stamp: stamp)
            && MusicModelPlan.stems.files.allSatisfy { AskModelDownload.isWhole($0, in: folder) }
    }

    /// Adds the stems' packages to the tools, once.
    static func installStems() async throws {
        let stamp = try? String(contentsOf: MusicModelPlan.stemsStampFile(in: folder), encoding: .utf8)
        if MusicModelPlan.stemsMatch(stamp: stamp) { return }
        guard let uv else { throw Failure.notSetUp }
        let tools = MusicModelPlan.toolsFolder(in: folder)
        var environment = MusicModelPlan.setupEnvironment(in: folder)
        environment["HOME"] = NSHomeDirectory()
        environment["PATH"] = "/usr/bin:/bin"
        environment["TMPDIR"] = FileManager.default.temporaryDirectory.path
        try await AskPictureServer.run(uv, MusicModelPlan.stemsInstallCommand(in: folder), environment: environment,
                                       log: shared.server.logFile)
        try? FileManager.default.removeItem(at: tools.appending(path: "cache"))
        try MusicModelPlan.stemsStamp.write(to: MusicModelPlan.stemsStampFile(in: folder), atomically: true, encoding: .utf8)
    }

    /// A Mac whose music model was set up before stems existed fetches them
    /// (about 170 MB) the first time music is made, in the background, so the
    /// takes after that come in parts. Chose this over a second button in
    /// Settings because the person already asked for the music model, and
    /// stems are part of what it makes now.
    static func fetchStemsIfMissing() {
        guard isInstalled, !stemsAreInstalled, !AskModelDownload.music.active, walkFolder == nil else { return }
        let bytes = MusicModelPlan.stemsBytes
        AskModelDownload.music.start(AskModelDownload.Item(id: MusicModelPlan.stemsFolderName, name: "Music stems",
                                                           files: MusicModelPlan.stems.files, totalBytes: bytes)) {
            try await installStems()
        }
    }

    /// Builds the tools with the `uv` this app ships: Python and exactly the
    /// packages the server imports. Stopping the task stops uv.
    static func installTools() async throws {
        if toolsAreInstalled { return }
        guard let uv else { throw Failure.notSetUp }
        let tools = MusicModelPlan.toolsFolder(in: folder)
        try FileManager.default.createDirectory(at: tools, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: MusicModelPlan.stampFile(in: folder))
        var environment = MusicModelPlan.setupEnvironment(in: folder)
        environment["HOME"] = NSHomeDirectory()
        environment["PATH"] = "/usr/bin:/bin"
        environment["TMPDIR"] = FileManager.default.temporaryDirectory.path
        for arguments in MusicModelPlan.setupCommands(in: folder) {
            try await AskPictureServer.run(uv, arguments, environment: environment, log: shared.server.logFile)
        }
        try? FileManager.default.removeItem(at: tools.appending(path: "cache"))
        try MusicModelPlan.toolsStamp.write(to: MusicModelPlan.stampFile(in: folder), atomically: true, encoding: .utf8)
    }

    /// Takes the music model off the Mac (Settings' Delete): every size's
    /// weights and the tools, stopping the server first. Takes already made
    /// stay, since an edit may be using one.
    static func delete() {
        shared.stop()
        for choice in MusicModelPlan.choices {
            try? FileManager.default.removeItem(at: MusicModelPlan.modelFolder(choice, in: folder))
        }
        try? FileManager.default.removeItem(at: MusicModelPlan.toolsFolder(in: folder))
        try? FileManager.default.removeItem(at: MusicModelPlan.stemsFolder(in: folder))
    }

    // MARK: Running

    var isAnswering: Bool { answering && server.isRunning }

    /// The port of the running server, starting it if need be.
    func ready() async throws -> Int {
        if answering, server.isRunning, running == Self.installed?.id { return port }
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
        guard let choice = Self.installed, let script = Self.script else { throw Failure.notSetUp }
        // A Mac that cannot hold both lets the picture model go first.
        if !MusicModelPlan.holdsBesidePictures(choice, memoryGigabytes: AskLocalModel.memoryGigabytes) {
            AskPictureServer.shared.stop()
        }
        loading = true
        defer { loading = false }
        let port = MusicModelPlan.pickPort()
        try? FileManager.default.createDirectory(at: Self.takesFolder, withIntermediateDirectories: true)
        Self.trimTakes()
        var environment = MusicModelPlan.serverEnvironment(choice, in: Self.folder, port: port)
        environment["HOME"] = NSHomeDirectory()
        environment["PATH"] = "/usr/bin:/bin"
        environment["TMPDIR"] = FileManager.default.temporaryDirectory.path
        environment["PHOTONZ_MUSIC_PROGRESS"] = Self.progressFile.path
        environment["PHOTONZ_MUSIC_OUT"] = Self.takesFolder.path
        try server.launch(MusicModelPlan.python(in: Self.folder), arguments: MusicModelPlan.serverArguments(script: script),
                          environment: environment, pidFolder: Self.folder, note: "starts the music model on port \(port)")
        self.port = port
        running = choice.id
        lastUsed = Date()
        let health = MusicModelPlan.base(port: port)?.appending(path: "health")
        if try await server.waitUntil(seconds: 120, { await Self.answers(health) }) {
            answering = true
            keepWatch()
            return port
        }
        stop()
        throw Failure.wouldNotStart
    }

    private static func answers(_ url: URL?) async -> Bool {
        guard let url else { return false }
        var request = URLRequest(url: url)
        request.timeoutInterval = 1
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let json = try? AgentJSON.parse(data) else { return false }
        return json["ready"]?.boolValue == true
    }

    /// Makes `request`'s takes, telling `progress` which take it is on. A
    /// stopped task asks the server to stop at its next step.
    func compose(_ request: MusicRequest, progress: @escaping @MainActor (MusicProgress) -> Void) async throws -> MusicMade {
        busy += 1
        defer {
            busy -= 1
            lastUsed = Date()
        }
        Self.fetchStemsIfMissing()
        let port = try await ready()
        guard let url = MusicModelPlan.base(port: port)?.appending(path: "compose") else { throw Failure.wouldNotStart }
        if AskPictureServer.shared.isAnswering, let choice = Self.installed,
           !MusicModelPlan.holdsBesidePictures(choice, memoryGigabytes: AskLocalModel.memoryGigabytes) {
            AskPictureServer.shared.stop()
        }
        var asked = URLRequest(url: url)
        asked.httpMethod = "POST"
        // Six takes of the longest music at the slowest: well inside this.
        asked.timeoutInterval = 1800
        asked.setValue("application/json", forHTTPHeaderField: "Content-Type")
        asked.httpBody = try JSONEncoder().encode(request)
        try? Data().write(to: Self.progressFile)
        let watching = Task { @MainActor in
            var last = ""
            while !Task.isCancelled {
                let said = (try? String(contentsOf: Self.progressFile, encoding: .utf8)) ?? ""
                if said != last {
                    last = said
                    if let heard = MusicProgress(said: said) { progress(heard) }
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        defer { watching.cancel() }
        let sent = asked
        let answer: (Data, URLResponse)
        do {
            answer = try await withTaskCancellationHandler {
                try await URLSession.shared.data(for: sent)
            } onCancel: {
                Task { @MainActor in await MusicServer.shared.cancel() }
            }
        } catch {
            // A stopped request ends its URL load with a cancel of its own.
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { throw Failure.cancelled }
            throw error
        }
        if Task.isCancelled { throw Failure.cancelled }
        let status = (answer.1 as? HTTPURLResponse)?.statusCode ?? 0
        if status == 409 { throw Failure.cancelled }
        guard status == 200 else {
            let said = (try? AgentJSON.parse(answer.0))?["error"]?.stringValue ?? "nothing"
            throw Failure.said(said)
        }
        return try JSONDecoder().decode(MusicMade.self, from: answer.0)
    }

    /// Asks the server to stop the take it is making.
    func cancel() async {
        guard answering, let url = MusicModelPlan.base(port: port)?.appending(path: "cancel") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 2
        _ = try? await URLSession.shared.data(for: request)
    }

    /// Lets the server go after a few minutes with nothing asked of it.
    private func keepWatch() {
        watch?.cancel()
        watch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard let self else { return }
                if AskBuiltInServerPlan.isIdle(lastUsed: lastUsed, now: Date(), busy: busy) {
                    stop()
                    return
                }
            }
        }
    }

    /// Stops the server and frees its memory.
    func stop() {
        watch?.cancel()
        watch = nil
        answering = false
        running = nil
        port = 0
        server.stop(pidFolder: Self.folder)
    }
}
