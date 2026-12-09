import Foundation

/// The music model Photonz scores an edit with, set up and run by Photonz
/// (`docs/design/music-model.md`): Stable Audio 3 (Stability AI Community
/// License), run by mlx-audio (MIT) on MLX, behind a loopback port.
///
/// Chosen on 2026-11-28 against ACE-Step 1.5 (MIT) on the same six moods at
/// 30 and 60 s (`queue/audits/2026-11-28-music-model-comparison.md`): it fit
/// its own mood in 11 of 12 takes against ACE-Step's 7, made a minute of
/// music in about 3 s, and peaked at about 10 GB against ACE-Step's 35.
///
/// Settings downloads the weights (pinned files, like the picture model's)
/// and builds the tools: a private Python environment made by the `uv`
/// Photonz ships, holding exactly `packages` and nothing of the person's.
/// Photonz then starts the server the first time music is asked for and lets
/// it go after a few idle minutes or when it quits.
public enum MusicModelPlan {

    public struct Choice: Sendable, Equatable, Identifiable {
        /// Stable id, kept in Settings, and the folder its files live in.
        public let id: String
        /// What Settings calls it.
        public let name: String
        public let repo: String
        public let revision: String
        public let files: [AskBuiltInModels.File]
        /// Memory it holds at its peak while it makes a track, in GB.
        public let gigabytes: Double
    }

    private static func file(_ id: String, _ repo: String, _ revision: String, _ path: String, _ bytes: Int64) -> AskBuiltInModels.File {
        // A literal address: only a typo could make it nil, and the tests read every one.
        let url = URL(string: "https://huggingface.co/\(repo)/resolve/\(revision)/\(path)")
            ?? URL(fileURLWithPath: "/dev/null")
        return AskBuiltInModels.File(name: "\(id)/\(path)", url: url, bytes: bytes)
    }

    /// The text encoder both sizes share, with its tokenizer (Gemma Terms of Use).
    private static let textEncoder: [(String, Int64)] = [
        ("t5gemma-b-b-ul2/config.json", 2540),
        ("t5gemma-b-b-ul2/generation_config.json", 156),
        ("t5gemma-b-b-ul2/model.safetensors", 1_183_022_944),
        ("t5gemma-b-b-ul2/special_tokens_map.json", 636),
        ("t5gemma-b-b-ul2/tokenizer_config.json", 46437),
        ("t5gemma-b-b-ul2/tokenizer.json", 34_362_429),
        ("t5gemma-b-b-ul2/tokenizer.model", 4_241_003),
    ]

    private static func choice(id: String, name: String, repo: String, revision: String,
                               files: [(String, Int64)], gigabytes: Double) -> Choice {
        Choice(id: id, name: name, repo: repo, revision: revision,
               files: (files + textEncoder).map { file(id, repo, revision, $0.0, $0.1) },
               gigabytes: gigabytes)
    }

    /// The better of the two: 24 layers, 8 steps, up to 380 s. Peaked at
    /// 9.4 to 10.2 GB on an M4 Max on 2026-11-28; about 3 s a minute of music.
    public static let medium = choice(
        id: "stable-audio-3-medium", name: "Stable Audio 3",
        repo: "mlx-community/stable-audio-3-medium", revision: "834efd1f09288051f1b58e05de705ca298863da8",
        files: [
            ("config.json", 5680),
            ("model_config.json", 5680),
            ("model.safetensors", 4_611_480_840),
            ("LICENSE.md", 11852),
            ("LICENSE_GEMMA.md", 10541),
            ("NOTICE", 1236),
        ],
        gigabytes: 10.5)

    /// For a Mac without room for the medium one: 5.3 GB at its peak, under a
    /// second a minute of music, its takes fitting their mood a little less
    /// often (10 of 12 against 11).
    public static let small = choice(
        id: "stable-audio-3-small-music", name: "Stable Audio 3 Small",
        repo: "mlx-community/stable-audio-3-small-music", revision: "48bf34ca57d6f5a2e37282602066210dc6ff3eac",
        files: [
            ("config.json", 10333),
            ("model_config.json", 10341),
            ("model.safetensors", 2_270_379_240),
            ("model.safetensors.index.json", 62251),
        ],
        gigabytes: 5.5)

    /// Best first.
    public static let choices: [Choice] = [medium, small]

    public static func choice(id: String) -> Choice? { choices.first { $0.id == id } }

    /// The best a Mac can hold (`AskModels.memoryShare`), or nil when neither fits.
    public static func offered(memoryGigabytes: Double) -> Choice? {
        choices.first { $0.gigabytes <= memoryGigabytes * AskModels.memoryShare }
    }

    /// Whether a Mac can hold it and the picture model at once. When it
    /// cannot, Photonz lets the picture model go before it makes music, and
    /// the music model go before it paints.
    public static func holdsBesidePictures(_ choice: Choice, memoryGigabytes: Double) -> Bool {
        choice.gigabytes + AskPictureModelPlan.gigabytes <= memoryGigabytes * AskModels.memoryShare
    }

    /// About what the tools download: Python itself and the packages' wheels
    /// (63 MB of wheels, about 300 MB once unpacked).
    public static let toolsBytes: Int64 = 100_000_000

    public static func downloadBytes(_ choice: Choice) -> Int64 {
        choice.files.reduce(toolsBytes + stemsBytes) { $0 + $1.bytes }
    }

    // MARK: Stems

    /// The separation that splits every take into drums, bass, chords and
    /// pads, and lead and voices (`Scripts/music-model/split.py`): Demucs
    /// (htdemucs, MIT, Meta) ported to MLX by demucs-mlx (MIT), so no Torch.
    /// Measured 2026-12-03 against Demucs on Torch on four genres: the same
    /// leak of other parts into each stem within 0.8 dB, about half a second
    /// a 30 s take, 1.5 GB at its peak, loaded only while it splits.
    public struct Stems: Sendable, Equatable {
        public let repo: String
        public let revision: String
        public let files: [AskBuiltInModels.File]
    }

    public static let stemsFolderName = "music-stems"

    public static let stems: Stems = {
        let repo = "ssmall256/demucs-mlx", revision = "35ecb1a906ec420b1a28069db575ad070d35860e"
        let files: [(String, Int64)] = [("htdemucs.safetensors", 168_005_865), ("htdemucs_config.json", 4215)]
        return Stems(repo: repo, revision: revision,
                     files: files.map { file(stemsFolderName, repo, revision, $0.0, $0.1) })
    }()

    /// Added to the music tools' environment beside `packages`, with a stamp
    /// of their own, so the tools a build from before stems installed stay
    /// whole for it, and a Mac set up before stems fetches only these.
    public static let stemsPackages: [String] = [
        "demucs-mlx==1.6.1", "mlx-audio-io==1.3.24", "mlx-spectro==0.9.10", "packaging==26.4",
    ]

    /// The weights and the packages' wheels (under 1 MB).
    public static var stemsBytes: Int64 { stems.files.reduce(Int64(1_000_000)) { $0 + $1.bytes } }

    public static func stemsFolder(in folder: URL) -> URL { folder.appending(path: stemsFolderName) }
    public static func stemsStampFile(in folder: URL) -> URL { toolsFolder(in: folder).appending(path: "stems-installed.txt") }
    public static var stemsStamp: String { (["stems", pythonVersion] + stemsPackages).joined(separator: "\n") }
    public static func stemsMatch(stamp: String?) -> Bool { stamp == stemsStamp }

    /// The `uv` run that adds the stems' packages to the tools.
    public static func stemsInstallCommand(in folder: URL) -> [String] {
        ["pip", "install", "--python", python(in: folder).path, "--no-deps", "--only-binary", ":all:"] + stemsPackages
    }

    /// What Settings says it is for.
    public static let blurb = "Writes music to fit an edit."

    /// The licence asks every product that uses the model to say this.
    public static let attribution = "Powered by Stability AI"
    public static let licenceName = "Stability AI Community License"

    // MARK: The tools

    public static let pythonVersion = "3.12.11"

    /// Exactly what the server imports, at exact versions, installed without
    /// their declared extras: mlx-audio declares transformers, scipy and the
    /// sound-device packages its speech models use, which this never touches
    /// (measured 2026-11-28: a track made with none of them present, 300 MB
    /// unpacked against 477 MB).
    public static let packages: [String] = [
        "filelock==4.3.2", "h11==0.16.0", "httpcore2==2.16.2", "httpx2==2.16.2", "huggingface-hub==2.5.0",
        "idna==3.20", "mlx==0.32.5", "mlx-audio==0.6.8", "mlx-metal==0.32.5", "numpy==2.5.5",
        "pyyaml==6.0.4", "sentencepiece==0.2.3", "tqdm==4.70.1", "truststore==0.10.5", "typing-extensions==4.16.0",
    ]

    public static func toolsFolder(in folder: URL) -> URL { folder.appending(path: "music-tools") }
    public static func modelFolder(_ choice: Choice, in folder: URL) -> URL { folder.appending(path: choice.id) }
    public static func python(in folder: URL) -> URL { toolsFolder(in: folder).appending(path: "env/bin/python") }

    /// Written once the tools are installed; holds `toolsStamp`.
    public static func stampFile(in folder: URL) -> URL { toolsFolder(in: folder).appending(path: "installed.txt") }

    /// What a finished install wrote: a build whose list differs installs again.
    public static var toolsStamp: String { (["music", pythonVersion] + packages).joined(separator: "\n") }

    public static func toolsMatch(stamp: String?) -> Bool { stamp == toolsStamp }

    /// The arguments of each `uv` run that builds the tools, in order.
    public static func setupCommands(in folder: URL) -> [[String]] {
        let env = toolsFolder(in: folder).appending(path: "env").path
        return [
            ["venv", "--python", pythonVersion, "--clear", env],
            ["pip", "install", "--python", python(in: folder).path, "--no-deps", "--only-binary", ":all:"] + packages,
        ]
    }

    /// `uv`'s environment for those runs: its Python and its cache inside the
    /// tools folder, and nothing read from the person's own setup.
    public static func setupEnvironment(in folder: URL) -> [String: String] {
        let tools = toolsFolder(in: folder).path
        return [
            "UV_PYTHON_INSTALL_DIR": tools + "/python",
            "UV_CACHE_DIR": tools + "/cache",
            "UV_PYTHON_PREFERENCE": "only-managed",
            "UV_NO_CONFIG": "1",
            "UV_NO_PROGRESS": "1",
        ]
    }

    // MARK: The server

    /// Ports Photonz picks from: away from the chat model's
    /// (`AskBuiltInServerPlan.ports`), the picture model's and Ollama's.
    public static let ports: ClosedRange<Int> = 19_700...20_499

    public static func pickPort() -> Int { Int.random(in: ports) }

    public static func base(port: Int) -> URL? { URL(string: "http://127.0.0.1:\(port)") }

    /// The server's environment, offline: everything is already on the Mac,
    /// and Python writes nothing into the app bundle.
    public static func serverEnvironment(_ choice: Choice, in folder: URL, port: Int) -> [String: String] {
        let tools = toolsFolder(in: folder).path
        return [
            "PHOTONZ_MUSIC_PORT": String(port),
            "PHOTONZ_MUSIC_MODEL": modelFolder(choice, in: folder).path,
            // The server splits takes only where these weights and the
            // stems' packages are both on the Mac (`split.available`).
            "PHOTONZ_STEMS_MODEL": stemsFolder(in: folder).path,
            "HF_HUB_OFFLINE": "1",
            "HF_HUB_DISABLE_TELEMETRY": "1",
            "HF_HOME": tools + "/hf",
            "PYTHONPYCACHEPREFIX": tools + "/pycache",
            "PYTHONNOUSERSITE": "1",
        ]
    }

    public static func serverArguments(script: URL) -> [String] { ["-I", script.path] }
}

/// What a person or an agent asks the music model for, tidied into what it
/// can make. Sent to the server as JSON (`Scripts/music-model/server.py`).
public struct MusicRequest: Codable, Sendable, Equatable {
    public let prompt: String
    public let seconds: Double
    /// Beats a minute, or nil to leave it to the model.
    public let bpm: Double?
    /// Seconds from the start where the biggest moment lands, or nil for none.
    public let peak: Double?
    public let takes: Int
    public let seed: Int
    /// False to make the takes with no stems (a preview in the Genre picker:
    /// nothing to split for a taste); nil, left out of the JSON, for the
    /// server's own choice.
    public let stems: Bool?

    public static let shortestSeconds = 1.0
    /// What the model can make in one go (its sample size over its rate).
    public static let longestSeconds = 380.0
    public static let tempos: ClosedRange<Double> = 40...220
    public static let defaultTakes = 3
    public static let mostTakes = 6
    public static let longestPrompt = 500

    public init?(prompt: String, seconds: Double, bpm: Double? = nil, peak: Double? = nil,
                 takes: Int = MusicRequest.defaultTakes, seed: Int = 1, stems: Bool? = nil) {
        let words = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, seconds.isFinite, seconds >= Self.shortestSeconds else { return nil }
        self.prompt = String(words.prefix(Self.longestPrompt))
        let length = min(seconds, Self.longestSeconds)
        self.seconds = length
        self.bpm = bpm.flatMap { Self.tempos.contains($0) ? $0 : nil }
        // A peak needs a second either side of it to be heard as one.
        self.peak = peak.flatMap { $0 >= 1 && $0 <= length - 1 ? $0 : nil }
        self.takes = min(max(takes, 1), Self.mostTakes)
        self.seed = seed
        self.stems = stems
    }

    /// How long the music is when nobody says: the In to Out range when one
    /// is marked (an In alone runs to the end, an Out alone from the start),
    /// the whole edit when not.
    public static func length(documentMS: Int, inMS: Int?, outMS: Int?) -> Double {
        let start = inMS ?? 0
        let end = outMS ?? documentMS
        guard inMS != nil || outMS != nil, end > start else { return Double(documentMS) / 1000 }
        return Double(end - start) / 1000
    }

    /// Where the biggest moment lands, in seconds from where the music
    /// starts: the moment asked for, else the start of the end card.
    public static func peak(askedSeconds: Double?, endCardStartMS: Int?, startMS: Int) -> Double? {
        if let askedSeconds { return askedSeconds }
        guard let endCardStartMS else { return nil }
        return Double(endCardStartMS - startMS) / 1000
    }
}

/// One take the server made, with what it measured on it.
public struct MusicTake: Codable, Sendable, Equatable {
    public let path: String
    public let seed: Int
    /// The length the model was told (a little more than the edit's).
    public let told: Double
    /// Where the peak was put, on the bar line nearest the moment asked for.
    public let peak: Double?
    /// The second after the peak against the 4 s before it, in dB.
    public let jump: Double?
    /// How far the build was mixed under the drop, in dB, when the music alone
    /// did not jump enough.
    public let mixedDb: Double
    /// When the sound falls away for good.
    public let ends: Double
    /// It rang out rather than being cut off mid-note.
    public let realEnding: Bool
    public let endsWithinBeat: Bool
    public let bpm: Double?
    /// Beat times in seconds, for cutting on the beat.
    public let beats: [Double]
    /// Its parts, each a file beside it adding back to it to the sample, by
    /// the server's name for the part (drums, bass, chords, lead): nil where
    /// the Mac cannot split yet (`Scripts/music-model/split.py`).
    public let stems: [String: String]?
    /// The reel plan it was arranged to (open, build, hit, breakdown, lift,
    /// end), on the take's own clock; the first section carries the bar lines
    /// it was laid on. Nil or empty for a take with no peak (`shape.plan`).
    public let plan: [PlanSection]?

    /// One part of the plan, as the server writes it.
    public struct PlanSection: Codable, Sendable, Equatable {
        public let kind: String
        public let start: Double
        public let end: Double
        /// The section the asked moment lands on.
        public let cue: Bool?
        /// Every bar line of the take, on the first section only.
        public let bars: [Double]?
        /// How the ending section ends: "stop", "play" or "hold" on a final
        /// hit that lands, "fade" where the music plays on and fades down.
        public let ring: String?
    }

    /// The take ends fading down rather than on a final hit (its hit would
    /// not have landed on the length it was made for).
    public var endsInFade: Bool { plan?.last(where: { $0.kind == "end" })?.ring == "fade" }

    /// The stems as parts, in the order lanes show them.
    public var stemFiles: [(part: SoundStemPart, path: String)] {
        guard let stems else { return [] }
        return SoundStemPart.allCases.compactMap { part in stems[part.rawValue].map { (part, $0) } }
    }
}

/// What the server answers: every take, best first, and how long it took.
public struct MusicMade: Codable, Sendable, Equatable {
    public let takes: [MusicTake]
    public let seconds: Double
}
